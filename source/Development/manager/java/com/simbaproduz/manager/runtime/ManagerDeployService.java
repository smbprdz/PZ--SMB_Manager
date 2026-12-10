package com.simbaproduz.manager.runtime;

import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.channels.SeekableByteChannel;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.OpenOption;
import java.nio.file.Path;
import java.nio.file.StandardOpenOption;
import java.nio.file.attribute.BasicFileAttributes;
import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Iterator;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicLong;
import java.util.regex.Pattern;


final class ManagerDeployService {

    private static final String[] SUFFIXES = {
            ".ini",
            "_SandboxVars.lua",
            "_spawnpoints.lua",
            "_spawnregions.lua",
            "_zombies.ini"
    };
    private static final String[] CRITICAL = {
            "Password", "RCONPassword", "ServerPlayerID", "RCONPort",
            "DefaultPort", "PublicName", "MaxPlayers"
    };
    private static final long TIMEOUT_SECONDS = 45L;
    private static final long MAX_PROFILE_FILE_BYTES = 16L * 1024L * 1024L;
    private static final int MAX_OUTPUT_LINES = 2_048;
    private static final int MAX_OUTPUT_CHARS = 512 * 1024;
    private static final int MAX_RESTART_CHARS = 4_096;
    private static final int MAX_PREVIEW_TICKETS = 64;
    private static final long PREVIEW_TICKET_NANOS =
            TimeUnit.MINUTES.toNanos(5L);
    private static final String CONNECT_TIMEOUT = "ConnectTimeout=8";
    private static final String MISSING_MARKER =
            "SMB_MANAGER_REMOTE_FILE_MISSING_V1";
    private static final String PENDING_MARKER =
            "SMB_MANAGER_REMOTE_TRANSACTION_PENDING_V1";
    private static final String RECOVERED_MARKER =
            "SMB_MANAGER_REMOTE_TRANSACTION_RECOVERED_V1";
    private static final String COMMITTED_MARKER =
            "SMB_MANAGER_REMOTE_TRANSACTION_COMMITTED_V1";
    private static final String HASH_MARKER =
            "SMB_MANAGER_REMOTE_HASH_V1";
    private static final String STALE_MARKER =
            "SMB_MANAGER_REMOTE_STATE_CHANGED_V1";
    private static final Pattern PROFILE = Pattern.compile(
            "[A-Za-z0-9_-]{1,128}");
    private static final Pattern HOST = Pattern.compile(
            "[A-Za-z0-9.-]{1,253}");
    private static final Pattern USER = Pattern.compile(
            "[A-Za-z_][A-Za-z0-9._-]{0,63}");
    private static final Pattern REMOTE_PATH = Pattern.compile(
            "[A-Za-z0-9_./~+\\-]{1,512}");
    private static final Pattern SHA256 = Pattern.compile("[0-9a-f]{64}");
    private static final CommandRunner SYSTEM_RUNNER =
            ManagerDeployService::runProcess;
    private static final Object PREVIEW_LOCK = new Object();
    private static final LinkedHashMap<PreviewKey, PreviewTicket>
            PREVIEW_TICKETS = new LinkedHashMap<>();

    private ManagerDeployService() {
    }

    static String deploy(String settingsFolder, String profile, String host,
            String user, String port, String remotePath) throws Exception {
        return deploy(settingsFolder, profile, host, user, port, remotePath,
                expectedSettingsFolder(), SYSTEM_RUNNER);
    }

    static String deploy(String settingsFolder, String profile, String host,
            String user, String port, String remotePath, Path allowedFolder,
            CommandRunner runner) throws Exception {
        Objects.requireNonNull(runner, "runner");
        validateProfile(profile);
        Endpoint endpoint = endpoint(host, user, port);
        String target = sanitizeRemotePath(remotePath);
        Path folder = requireSettingsFolder(settingsFolder, allowedFolder);
        List<Path> present = collectProfile(folder, profile);
        PreviewKey previewKey = new PreviewKey(folder, profile, endpoint,
                target);
        PreviewTicket preview = consumePreview(previewKey);
        Map<String, String> localHashes = localHashes(present);
        if (!sameHashes(preview.localHashes(), localHashes)) {
            throw new IOException("preview_stale_local");
        }
        Map<String, RemoteState> remoteNow = remoteStates(present, endpoint,
                target, runner);
        if (!preview.remoteStates().equals(remoteNow)) {
            throw new IOException("preview_stale_remote");
        }
        String stageName = ".smb-manager-stage-" + profile + "-"
                + UUID.randomUUID().toString().replace("-", "");
        String stage = target + "/" + stageName;
        boolean stageCreated = false;
        boolean commitStarted = false;
        boolean previousStageRecovered = false;
        try {
            Result prepared = runner.run(ssh(endpoint,
                    prepareCommand(target, stage)));
            requireBounded(prepared, "remote_preflight");
            if (prepared.code() == 73
                    || prepared.output().contains(PENDING_MARKER)) {
                throw new IOException("remote_transaction_pending");
            }
            requireSuccess(prepared, "remote_staging");
            previousStageRecovered = prepared.output().contains(
                    RECOVERED_MARKER);
            stageCreated = true;
            for (Path file : present) {
                Result copied = runner.run(scp(endpoint, file,
                        stage + "/" + file.getFileName()));
                requireBounded(copied, "scp");
                requireSuccess(copied,
                        "scp_failed_on_" + file.getFileName());
            }
            verify(present, localHashes, endpoint, stage, runner, "staged");
            commitStarted = true;
            Result committed = runner.run(ssh(endpoint,
                    commitCommand(target, stage, present, localHashes,
                            preview.remoteStates())));
            requireBounded(committed, "remote_commit");
            requireSuccess(committed, "remote_commit");
            String commitMarker = markerLine(committed.output(),
                    COMMITTED_MARKER);
            if (commitMarker == null) {
                throw new IOException("remote_commit_unconfirmed");
            }
            String summary = present.size()
                    + " files sent and committed by verified transaction";
            if (previousStageRecovered) {
                summary += "; previous remote staging recovered";
            }
            if ((COMMITTED_MARKER + "|cleanup=pending").equals(commitMarker)) {
                return summary + "; remote cleanup pending";
            }
            if (!COMMITTED_MARKER.equals(commitMarker)) {
                throw new IOException("remote_commit_contract_invalid");
            }
            return summary;
        } catch (Exception failure) {
            if (stageCreated && !commitStarted) {
                cleanupStage(endpoint, stage, runner);
            }
            throw failure;
        }
    }

    static String preview(String settingsFolder, String profile, String host,
            String user, String port, String remotePath) throws Exception {
        return preview(settingsFolder, profile, host, user, port, remotePath,
                expectedSettingsFolder(), SYSTEM_RUNNER);
    }

    static String preview(String settingsFolder, String profile, String host,
            String user, String port, String remotePath, Path allowedFolder,
            CommandRunner runner) throws Exception {
        Objects.requireNonNull(runner, "runner");
        validateProfile(profile);
        Endpoint endpoint = endpoint(host, user, port);
        String target = sanitizeRemotePath(remotePath);
        Path folder = requireSettingsFolder(settingsFolder, allowedFolder);
        List<Path> present = collectProfile(folder, profile);
        PreviewKey previewKey = new PreviewKey(folder, profile, endpoint,
                target);
        forgetPreview(previewKey);
        Path local = requireProfileFile(folder, profile + ".ini");
        Map<String, String> hashes = localHashes(present);
        Map<String, RemoteState> remoteStates = remoteStates(present,
                endpoint, target, runner);
        RemoteState remoteIni = remoteStates.get(profile + ".ini");
        if (remoteIni == null) {
            throw new IOException("remote_preview_ini_unaccounted");
        }
        List<String> remoteLines = List.of();
        if (remoteIni.present()) {
            Result remote = runner.run(ssh(endpoint,
                    previewCommand(target, profile + ".ini")));
            requireBounded(remote, "remote_preview");
            requireSuccess(remote, "remote_preview");
            remoteLines = remote.output();
        }
        Map<String, String> there = parse(remoteLines);
        Map<String, String> here = parse(Files.readAllLines(local));
        Set<String> keys = new LinkedHashSet<>(there.keySet());
        keys.addAll(here.keySet());
        int changed = 0;
        for (String key : keys) {
            if (!Objects.equals(there.get(key), here.get(key))) {
                changed++;
            }
        }
        boolean allMissing = true;
        for (Path file : present) {
            String name = file.getFileName().toString();
            RemoteState state = remoteStates.get(name);
            if (state == null) {
                throw new IOException("remote_preview_file_unaccounted:" + name);
            }
            allMissing &= !state.present();
            if (!name.equals(profile + ".ini")
                    && (!state.present()
                    || !MessageDigest.isEqual(
                            hashes.get(name).getBytes(java.nio.charset.StandardCharsets.US_ASCII),
                            state.sha256().getBytes(java.nio.charset.StandardCharsets.US_ASCII)))) {
                changed++;
            }
        }
        StringBuilder losing = new StringBuilder();
        for (String key : CRITICAL) {
            String remoteValue = there.get(key);
            String localValue = here.get(key);
            if (remoteValue != null && !remoteValue.isBlank()
                    && (localValue == null || localValue.isBlank())) {
                if (losing.length() > 0) {
                    losing.append(", ");
                }
                losing.append(key);
            }
        }
        rememberPreview(previewKey,
                new PreviewTicket(hashes, remoteStates,
                        System.nanoTime() + PREVIEW_TICKET_NANOS));
        if (allMissing) {
            return "new:remote_missing";
        }
        if (losing.length() > 0) {
            return "danger:" + changed + "|" + losing;
        }
        return "safe:" + changed + "|";
    }

    static String restart(String host, String user, String port,
            String command) throws Exception {
        return restart(host, user, port, command, SYSTEM_RUNNER);
    }

    static String restart(String host, String user, String port,
            String command, CommandRunner runner) throws Exception {
        Objects.requireNonNull(runner, "runner");
        Endpoint endpoint = endpoint(host, user, port);
        Result result = runner.run(ssh(endpoint, validateRestart(command)));
        requireBounded(result, "restart_command");
        requireSuccess(result, "restart_command");
        return "restart command accepted by the server";
    }

    private static Path expectedSettingsFolder() {
        return Path.of(zombie.network.ServerSettingsManager.instance
                .getSettingsFolder()).toAbsolutePath().normalize();
    }

    static Path requireSettingsFolder(String supplied, Path allowed)
            throws IOException {
        if (supplied == null || supplied.isBlank() || allowed == null) {
            throw new IOException("settings_folder_invalid");
        }
        Path expected = allowed.toAbsolutePath().normalize();
        Path folder = Path.of(supplied).toAbsolutePath().normalize();
        if (!folder.equals(expected) || !plainDirectory(expected)) {
            throw new IOException("settings_folder_outside_vanilla");
        }
        Path real = expected.toRealPath(LinkOption.NOFOLLOW_LINKS);
        if (!real.equals(folder.toRealPath(LinkOption.NOFOLLOW_LINKS))) {
            throw new IOException("settings_folder_reparse_changed");
        }
        return folder;
    }

    private static List<Path> collectProfile(Path folder, String profile)
            throws IOException {
        List<Path> present = new ArrayList<>();
        boolean ini = false;
        for (String suffix : SUFFIXES) {
            String name = profile + suffix;
            Path candidate = folder.resolve(name).normalize();
            if (!candidate.startsWith(folder)) {
                throw new IOException("profile_path_escape");
            }
            if (!Files.exists(candidate, LinkOption.NOFOLLOW_LINKS)) {
                continue;
            }
            requireProfileFile(folder, name);
            present.add(candidate);
            if (suffix.equals(".ini")) {
                ini = true;
            }
        }
        if (!ini) {
            throw new IOException("local_" + profile + ".ini_missing");
        }
        return List.copyOf(present);
    }

    private static Path requireProfileFile(Path folder, String name)
            throws IOException {
        Path file = folder.resolve(name).normalize();
        if (!file.startsWith(folder)) {
            throw new IOException("profile_path_escape");
        }
        BasicFileAttributes attrs = Files.readAttributes(file,
                BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
        if (!attrs.isRegularFile() || attrs.isSymbolicLink()
                || attrs.isOther() || attrs.size() <= 0
                || attrs.size() > MAX_PROFILE_FILE_BYTES) {
            throw new IOException("profile_file_invalid:" + name);
        }
        return file;
    }

    private static boolean plainDirectory(Path path) {
        try {
            BasicFileAttributes attrs = Files.readAttributes(path,
                    BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
            return attrs.isDirectory() && !attrs.isSymbolicLink()
                    && !attrs.isOther();
        } catch (IOException failure) {
            return false;
        }
    }

    private static Endpoint endpoint(String host, String user, String port) {
        String safeHost = host == null ? "" : host.trim();
        String safeUser = user == null ? "" : user.trim();
        if (!HOST.matcher(safeHost).matches() || safeHost.startsWith("-")
                || safeHost.endsWith("-") || safeHost.contains("..")) {
            throw new IllegalArgumentException("host_invalid");
        }
        if (!USER.matcher(safeUser).matches()) {
            throw new IllegalArgumentException("user_invalid");
        }
        return new Endpoint(safeHost, safeUser, parsePort(port));
    }

    private static void validateProfile(String profile) {
        if (profile == null || !PROFILE.matcher(profile).matches()) {
            throw new IllegalArgumentException("profile_invalid");
        }
    }

    private static int parsePort(String port) {
        if (port == null || port.isBlank()) {
            return 22;
        }
        int parsed;
        try {
            parsed = Integer.parseInt(port.trim());
        } catch (NumberFormatException failure) {
            throw new IllegalArgumentException("port_invalid", failure);
        }
        if (parsed < 1 || parsed > 65535) {
            throw new IllegalArgumentException("port_out_of_range");
        }
        return parsed;
    }

    static String sanitizeRemotePath(String remotePath) {
        if (remotePath == null) {
            throw new IllegalArgumentException("remote_folder_empty");
        }
        String path = remotePath.trim();
        while (path.length() > 1 && path.endsWith("/")) {
            path = path.substring(0, path.length() - 1);
        }
        if (!REMOTE_PATH.matcher(path).matches() || path.equals("/")
                || !(path.startsWith("/") || path.startsWith("~/"))
                || path.contains("..") || path.contains("//")
                || path.indexOf('\r') >= 0 || path.indexOf('\n') >= 0
                || path.indexOf('\0') >= 0) {
            throw new IllegalArgumentException("remote_folder_unsafe");
        }
        return path;
    }

    static String validateRestart(String command) {
        if (command == null || command.isBlank()) {
            throw new IllegalArgumentException("restart_command_empty");
        }
        String value = command.trim();
        if (value.length() > MAX_RESTART_CHARS || value.indexOf('\r') >= 0
                || value.indexOf('\n') >= 0 || value.indexOf('\0') >= 0) {
            throw new IllegalArgumentException("restart_command_invalid");
        }
        return value;
    }

    private static String prepareCommand(String target, String stage) {
        return "set -eu; target=" + shellPath(target) + "; stage="
                + shellPath(stage) + "; test -d \"$target\"; "
                + "test ! -L \"$target\"; "
                + "recovered=0; "
                + "for pending in \"$target\"/.smb-manager-stage-*; do "
                + "if [ ! -e \"$pending\" ] && [ ! -L \"$pending\" ]; "
                + "then continue; fi; "
                + "if [ -L \"$pending\" ] || [ ! -d \"$pending\" ]; then "
                + "printf '" + PENDING_MARKER + "\\n'; exit 73; fi; "
                + "if [ -f \"$pending/.committed\" ] "
                + "&& [ ! -L \"$pending/.committed\" ]; then "
                + "rm -rf -- \"$pending\"; recovered=1; "
                + "elif [ -e \"$pending/.previous\" ] "
                + "|| [ -L \"$pending/.previous\" ]; then "
                + "printf '" + PENDING_MARKER + "\\n'; exit 73; "
                + "elif [ -n \"$(find \"$pending\" -maxdepth 0 "
                + "-mmin +1 -print -quit)\" ]; then "
                + "rm -rf -- \"$pending\"; recovered=1; "
                + "else printf '" + PENDING_MARKER
                + "\\n'; exit 73; fi; done; "
                + "if [ \"$recovered\" -eq 1 ]; then printf '"
                + RECOVERED_MARKER + "\\n'; fi; "
                + "mkdir -- \"$stage\"; : > \"$stage/.started\"";
    }

    private static String previewCommand(String target, String name) {
        return "set -eu; target=" + shellPath(target)
                + "; test -d \"$target\"; test ! -L \"$target\"; "
                + "file=\"$target/" + name + "\""
                + "; if [ -L \"$file\" ] || [ ! -f \"$file\" ]; "
                + "then exit 74; fi; cat -- \"$file\"";
    }

    private static String hashCommand(String target, List<Path> files) {
        StringBuilder script = new StringBuilder("set -eu; target=")
                .append(shellPath(target))
                .append("; test -d \"$target\"; test ! -L \"$target\"; ");
        for (Path file : files) {
            String name = file.getFileName().toString();
            script.append("file=\"$target/").append(name).append("\"; ")
                    .append("if [ -L \"$file\" ] || { [ -e \"$file\" ] ")
                    .append("&& [ ! -f \"$file\" ]; }; then exit 74; ")
                    .append("elif [ -f \"$file\" ]; then ")
                    .append("hash=$(sha256sum -- \"$file\"); ")
                    .append("hash=${hash%% *}; printf '")
                    .append(HASH_MARKER).append('|').append(name)
                    .append("|%s\\n' \"$hash\"; else printf '")
                    .append(HASH_MARKER).append('|').append(name).append('|')
                    .append(MISSING_MARKER).append("\\n'; fi; ");
        }
        return script.toString();
    }

    private static String commitCommand(String target, String stage,
            List<Path> files, Map<String, String> localHashes,
            Map<String, RemoteState> expectedRemote) throws Exception {
        StringBuilder script = new StringBuilder();
        script.append("set -eu; target=").append(shellPath(target))
                .append("; stage=").append(shellPath(stage))
                .append("; backup=\"$stage/.previous\"; ")
                .append("rollback() { trap - 0 1 2 15; status=0; ");
        for (Path file : files) {
            String name = file.getFileName().toString();
            script.append("if [ -e \"$target/").append(name)
                    .append("\" ] && [ ! -e \"$stage/").append(name)
                    .append("\" ]; then mv -- \"$target/").append(name)
                    .append("\" \"$stage/").append(name)
                    .append("\" || status=1; fi; ")
                    .append("if [ -e \"$backup/").append(name)
                    .append("\" ]; then mv -- \"$backup/").append(name)
                    .append("\" \"$target/").append(name)
                    .append("\" || status=1; fi; ");
        }
        script.append("if [ \"$status\" -eq 0 ]; then rm -rf -- \"$stage\"; fi; ")
                .append("return \"$status\"; }; trap 'rollback' 0 1 2 15; ");
        script.append("mkdir -- \"$backup\"; ");
        for (Path file : files) {
            String name = file.getFileName().toString();
            RemoteState state = expectedRemote.get(name);
            if (state == null) {
                throw new IOException("preview_remote_file_unaccounted:" + name);
            }
            if (state.present()) {
                script.append("if [ -L \"$target/").append(name)
                        .append("\" ] || [ ! -f \"$target/").append(name)
                        .append("\" ]; then printf '").append(STALE_MARKER)
                        .append("\\n'; exit 75; fi; ")
                        .append("printf '%s  %s\\n' ")
                        .append(shellQuote(state.sha256()))
                        .append(" \"$target/").append(name)
                        .append("\" | sha256sum -c - >/dev/null || { printf '")
                        .append(STALE_MARKER).append("\\n'; exit 75; }; ");
            } else {
                script.append("if [ -e \"$target/").append(name)
                        .append("\" ] || [ -L \"$target/").append(name)
                        .append("\" ]; then printf '").append(STALE_MARKER)
                        .append("\\n'; exit 75; fi; ");
            }
        }
        for (Path file : files) {
            String name = file.getFileName().toString();
            script.append("if [ -L \"$target/").append(name)
                    .append("\" ] || { [ -e \"$target/").append(name)
                    .append("\" ] && [ ! -f \"$target/").append(name)
                    .append("\" ]; }; then exit 74; fi; ")
                    .append("if [ -e \"$target/").append(name)
                    .append("\" ]; then mv -- \"$target/").append(name)
                    .append("\" \"$backup/").append(name)
                    .append("\"; fi; ");
        }
        for (Path file : files) {
            String name = file.getFileName().toString();
            script.append("mv -- \"$stage/").append(name)
                    .append("\" \"$target/").append(name).append("\"; ");
        }
        for (Path file : files) {
            String name = file.getFileName().toString();
            script.append("printf '%s  %s\\n' ")
                    .append(shellQuote(localHashes.get(name)))
                    .append(" \"$target/").append(name)
                    .append("\" | sha256sum -c - >/dev/null; ");
        }
        script.append(": > \"$stage/.committed\"; trap - 0 1 2 15; ")
                .append("if rm -rf -- \"$backup\" \"$stage\"; then printf '")
                .append(COMMITTED_MARKER).append("\\n'; else printf '")
                .append(COMMITTED_MARKER)
                .append("|cleanup=pending\\n'; fi");
        return script.toString();
    }

    private static String markerLine(List<String> output, String marker) {
        String found = null;
        for (String line : output) {
            if (!line.equals(marker) && !line.startsWith(marker + "|")) {
                continue;
            }
            if (found != null) {
                return null;
            }
            found = line;
        }
        return found;
    }

    private static Map<String, String> localHashes(List<Path> files)
            throws Exception {
        Map<String, String> hashes = new LinkedHashMap<>();
        for (Path file : files) {
            String name = file.getFileName().toString();
            hashes.put(name, sha256(file));
        }
        return Map.copyOf(hashes);
    }

    private static Map<String, RemoteState> remoteStates(List<Path> files,
            Endpoint endpoint, String target, CommandRunner runner)
            throws Exception {
        Result result = runner.run(ssh(endpoint, hashCommand(target, files)));
        requireBounded(result, "remote_preview_hash");
        requireSuccess(result, "remote_preview_hash");
        Set<String> expected = new LinkedHashSet<>();
        for (Path file : files) {
            expected.add(file.getFileName().toString());
        }
        Map<String, RemoteState> states = new LinkedHashMap<>();
        String prefix = HASH_MARKER + "|";
        for (String line : result.output()) {
            if (!line.startsWith(prefix)) {
                continue;
            }
            String body = line.substring(prefix.length());
            int split = body.indexOf('|');
            if (split <= 0 || split == body.length() - 1) {
                throw new IOException("remote_hash_contract_invalid");
            }
            String name = body.substring(0, split);
            String value = body.substring(split + 1);
            if (!expected.contains(name) || states.containsKey(name)) {
                throw new IOException("remote_hash_contract_invalid");
            }
            if (MISSING_MARKER.equals(value)) {
                states.put(name, new RemoteState(false, ""));
            } else if (SHA256.matcher(value).matches()) {
                states.put(name, new RemoteState(true, value));
            } else {
                throw new IOException("remote_hash_contract_invalid");
            }
        }
        if (states.size() != expected.size()) {
            throw new IOException("remote_hash_incomplete:" + states.size()
                    + "/" + expected.size());
        }
        return Map.copyOf(states);
    }

    private static boolean sameHashes(Map<String, String> left,
            Map<String, String> right) {
        if (!left.keySet().equals(right.keySet())) {
            return false;
        }
        for (String name : left.keySet()) {
            if (!Objects.equals(left.get(name), right.get(name))) {
                return false;
            }
        }
        return true;
    }

    private static void forgetPreview(PreviewKey key) {
        synchronized (PREVIEW_LOCK) {
            PREVIEW_TICKETS.remove(key);
        }
    }

    private static void rememberPreview(PreviewKey key, PreviewTicket ticket) {
        synchronized (PREVIEW_LOCK) {
            purgeExpiredPreviews(System.nanoTime());
            PREVIEW_TICKETS.remove(key);
            PREVIEW_TICKETS.put(key, ticket);
            while (PREVIEW_TICKETS.size() > MAX_PREVIEW_TICKETS) {
                Iterator<PreviewKey> keys = PREVIEW_TICKETS.keySet().iterator();
                keys.next();
                keys.remove();
            }
        }
    }

    private static PreviewTicket consumePreview(PreviewKey key)
            throws IOException {
        synchronized (PREVIEW_LOCK) {
            long now = System.nanoTime();
            purgeExpiredPreviews(now);
            PreviewTicket ticket = PREVIEW_TICKETS.remove(key);
            if (ticket == null || now - ticket.expiresAtNanos() >= 0) {
                throw new IOException("preview_required_or_expired");
            }
            return ticket;
        }
    }

    private static void purgeExpiredPreviews(long now) {
        Iterator<Map.Entry<PreviewKey, PreviewTicket>> iterator =
                PREVIEW_TICKETS.entrySet().iterator();
        while (iterator.hasNext()) {
            PreviewTicket ticket = iterator.next().getValue();
            if (now - ticket.expiresAtNanos() >= 0) {
                iterator.remove();
            }
        }
    }

    private static void verify(List<Path> present,
            Map<String, String> localHashes, Endpoint endpoint,
            String directory, CommandRunner runner, String phase)
            throws Exception {
        StringBuilder command = new StringBuilder("sha256sum --");
        for (Path file : present) {
            command.append(' ').append(shellPath(directory + "/"
                    + file.getFileName()));
        }
        Result remote = runner.run(ssh(endpoint, command.toString()));
        requireBounded(remote, "remote_" + phase + "_hash");
        requireSuccess(remote, "remote_" + phase + "_hash");
        int matched = 0;
        for (Path file : present) {
            String hash = localHashes.get(file.getFileName().toString());
            if (hash == null) {
                throw new IOException("local_hash_unaccounted");
            }
            String suffix = "/" + file.getFileName();
            for (String line : remote.output()) {
                if (line.startsWith(hash + "  ") && line.endsWith(suffix)) {
                    matched++;
                    break;
                }
            }
        }
        if (matched != present.size()) {
            throw new IOException("hash_mismatch:" + matched + "/"
                    + present.size());
        }
    }

    private static List<String> ssh(Endpoint endpoint, String remoteCommand) {
        List<String> command = sshBase(endpoint);
        command.add(endpoint.target());
        command.add(remoteCommand);
        return command;
    }

    private static List<String> scp(Endpoint endpoint, Path source,
            String destination) {
        List<String> command = new ArrayList<>();
        command.add("scp");
        command.add("-P");
        command.add(Integer.toString(endpoint.port()));
        command.add("-B");
        command.add("-o");
        command.add("BatchMode=yes");
        command.add("-o");
        command.add(CONNECT_TIMEOUT);
        command.add(source.toString());
        command.add(endpoint.target() + ":" + destination);
        return command;
    }

    private static List<String> sshBase(Endpoint endpoint) {
        List<String> command = new ArrayList<>();
        command.add("ssh");
        command.add("-p");
        command.add(Integer.toString(endpoint.port()));
        command.add("-o");
        command.add("BatchMode=yes");
        command.add("-o");
        command.add(CONNECT_TIMEOUT);
        return command;
    }

    private static String shellPath(String path) {
        if (path.startsWith("~/")) {
            return "\"$HOME\"/" + shellQuote(path.substring(2));
        }
        return shellQuote(path);
    }

    private static String shellQuote(String value) {
        return "'" + value.replace("'", "'\"'\"'") + "'";
    }

    private static void cleanupStage(Endpoint endpoint, String stage,
            CommandRunner runner) {
        try {
            runner.run(ssh(endpoint, "rm -rf -- " + shellPath(stage)));
        } catch (Exception ignored) {
            
        }
    }

    private static Map<String, String> parse(List<String> lines) {
        Map<String, String> values = new LinkedHashMap<>();
        for (String line : lines) {
            int split = line.indexOf('=');
            if (split > 0 && !line.startsWith("#")) {
                values.put(line.substring(0, split).trim(),
                        line.substring(split + 1).trim());
            }
        }
        return values;
    }

    private static void requireBounded(Result result, String operation)
            throws IOException {
        if (result.truncated()) {
            throw new IOException(operation + "_output_too_large");
        }
    }

    private static void requireSuccess(Result result, String operation)
            throws IOException {
        if (result.code() != 0) {
            throw new IOException(operation + "_failed_exit_" + result.code()
                    + ":" + result.firstLine());
        }
    }

    private static Result runProcess(List<String> command) throws Exception {
        ProcessBuilder builder = new ProcessBuilder(command);
        builder.redirectErrorStream(true);
        Process process = builder.start();
        List<String> output = Collections.synchronizedList(new ArrayList<>());
        AtomicBoolean truncated = new AtomicBoolean(false);
        AtomicLong characters = new AtomicLong();
        Thread pump = new Thread(() -> {
            try (var reader = process.inputReader()) {
                String line;
                while ((line = reader.readLine()) != null) {
                    long total = characters.addAndGet(line.length());
                    if (output.size() < MAX_OUTPUT_LINES
                            && total <= MAX_OUTPUT_CHARS) {
                        output.add(line);
                    } else {
                        truncated.set(true);
                    }
                }
            } catch (IOException ignored) {
                
            }
        }, "smb-manager-deploy-pump");
        pump.setDaemon(true);
        pump.start();
        if (!process.waitFor(TIMEOUT_SECONDS, TimeUnit.SECONDS)) {
            process.destroyForcibly();
            pump.join(1_000L);
            throw new IOException("timed_out_after_" + TIMEOUT_SECONDS + "s");
        }
        pump.join(2_000L);
        if (pump.isAlive()) {
            throw new IOException("output_pump_incomplete");
        }
        return new Result(process.exitValue(), new ArrayList<>(output),
                truncated.get());
    }

    private static String sha256(Path file) throws Exception {
        MessageDigest digest = MessageDigest.getInstance("SHA-256");
        Set<OpenOption> options = Set.of(StandardOpenOption.READ,
                LinkOption.NOFOLLOW_LINKS);
        try (SeekableByteChannel channel = Files.newByteChannel(file, options)) {
            long size = channel.size();
            if (size <= 0 || size > MAX_PROFILE_FILE_BYTES) {
                throw new IOException("profile_file_changed");
            }
            ByteBuffer buffer = ByteBuffer.allocate(16 * 1024);
            while (channel.read(buffer) >= 0) {
                buffer.flip();
                digest.update(buffer);
                buffer.clear();
            }
        }
        byte[] hash = digest.digest();
        StringBuilder text = new StringBuilder(hash.length * 2);
        for (byte value : hash) {
            text.append(Character.forDigit((value >> 4) & 0xF, 16));
            text.append(Character.forDigit(value & 0xF, 16));
        }
        return text.toString();
    }

    @FunctionalInterface
    interface CommandRunner {
        Result run(List<String> command) throws Exception;
    }

    record Result(int code, List<String> output, boolean truncated) {
        Result {
            output = List.copyOf(output == null ? List.of() : output);
        }

        String firstLine() {
            if (output.isEmpty()) {
                return "no_output";
            }
            String line = output.get(0).replace('\r', ' ')
                    .replace('\n', ' ').replace('\0', ' ');
            return line.length() > 240 ? line.substring(0, 240) : line;
        }
    }

    private record Endpoint(String host, String user, int port) {
        String target() {
            return user + "@" + host;
        }
    }

    private record PreviewKey(Path folder, String profile, Endpoint endpoint,
            String remotePath) {
    }

    private record PreviewTicket(Map<String, String> localHashes,
            Map<String, RemoteState> remoteStates, long expiresAtNanos) {
        PreviewTicket {
            localHashes = Map.copyOf(localHashes);
            remoteStates = Map.copyOf(remoteStates);
        }
    }

    private record RemoteState(boolean present, String sha256) {
        RemoteState {
            sha256 = sha256 == null ? "" : sha256;
            if (present != SHA256.matcher(sha256).matches()) {
                throw new IllegalArgumentException("remote_state_invalid");
            }
        }
    }
}
