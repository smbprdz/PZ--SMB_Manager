package com.simbaproduz.manager.runtime;

import java.io.IOException;
import java.nio.channels.FileChannel;
import java.nio.charset.StandardCharsets;
import java.nio.file.AtomicMoveNotSupportedException;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.nio.file.StandardOpenOption;
import java.nio.file.attribute.BasicFileAttributes;
import java.time.Clock;
import java.time.Instant;
import java.time.format.DateTimeParseException;
import java.util.ArrayList;
import java.util.Collection;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.UUID;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
















public final class ManagerWorldIdentityService {

    
    public static final String MARKER_FILE = ".smb-manager-world.json";

    
    public static final int SCHEMA_VERSION = 1;

    private static final long MAX_MARKER_BYTES = 64L * 1024L;
    private static final Pattern ID = Pattern.compile(
            "[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}");
    private static final Pattern JSON_STRING = Pattern.compile(
            "\\\"([^\\\"]+)\\\"\\s*:\\s*\\\"((?:\\\\.|[^\\\"\\\\])*)\\\"");
    private static final Pattern JSON_NUMBER = Pattern.compile(
            "\\\"([^\\\"]+)\\\"\\s*:\\s*(-?\\d+)");

    private ManagerWorldIdentityService() {
    }

    
    public record Hints(String mode, String gameBuild, String modSetHash,
                        String sandboxHash, String authority) {
        public Hints {
            mode = cleanLabel(mode, "solo");
            gameBuild = cleanOptional(gameBuild);
            modSetHash = cleanOptional(modSetHash);
            sandboxHash = cleanOptional(sandboxHash);
            authority = cleanLabel(authority, "local");
            if (!mode.matches("[A-Za-z][A-Za-z0-9_-]{0,31}")) {
                throw new IllegalArgumentException("identity_mode_invalid");
            }
            if (!authority.matches("[A-Za-z][A-Za-z0-9_.:-]{0,63}")) {
                throw new IllegalArgumentException("identity_authority_invalid");
            }
        }

        public static Hints local(String mode, String gameBuild) {
            return new Hints(mode, gameBuild, "", "", "local");
        }
    }

    
    public record Identity(int schemaVersion, String worldId, String branchId,
                           String mode, String saveFolder, String createdAt,
                           String lastSeen, String gameBuild, String modSetHash,
                           String sandboxHash, String authority) {
        public Identity {
            if (schemaVersion != SCHEMA_VERSION || !validId(worldId)
                    || !validId(branchId)) {
                throw new IllegalArgumentException("identity_id_invalid");
            }
            requireLabel(mode, "identity_mode_invalid");
            requireLabel(saveFolder, "identity_save_folder_invalid");
            requireInstant(createdAt, "identity_created_at_invalid");
            requireInstant(lastSeen, "identity_last_seen_invalid");
            requireOptional(gameBuild, "identity_build_invalid");
            requireOptional(modSetHash, "identity_modset_invalid");
            requireOptional(sandboxHash, "identity_sandbox_invalid");
            requireLabel(authority, "identity_authority_invalid");
        }

        public String lineKey() {
            return worldId + "/" + branchId;
        }

        public Identity withContext(String folder, Hints hints, String seen) {
            return new Identity(schemaVersion, worldId, branchId, hints.mode(),
                    folder, createdAt, seen, hints.gameBuild(),
                    hints.modSetHash(), hints.sandboxHash(), hints.authority());
        }

        public Identity fork(String folder, Hints hints, String created) {
            return new Identity(SCHEMA_VERSION, worldId, UUID.randomUUID()
                    .toString(), hints.mode(), folder, created, created,
                    hints.gameBuild(), hints.modSetHash(), hints.sandboxHash(),
                    hints.authority());
        }
    }

    
    public record Duplicate(String lineKey, List<Identity> identities) {
        public Duplicate {
            identities = List.copyOf(identities);
        }
    }

    
    public static Identity read(Path save) throws IOException {
        Path root = requireSave(save);
        Path marker = root.resolve(MARKER_FILE);
        if (!Files.exists(marker, LinkOption.NOFOLLOW_LINKS)) {
            return null;
        }
        BasicFileAttributes attrs = Files.readAttributes(marker,
                BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
        if (!attrs.isRegularFile() || attrs.isSymbolicLink() || attrs.isOther()
                || attrs.size() > MAX_MARKER_BYTES) {
            throw new IOException("identity_marker_invalid");
        }
        Path realRoot = root.toRealPath(LinkOption.NOFOLLOW_LINKS);
        Path realMarker = marker.toRealPath(LinkOption.NOFOLLOW_LINKS);
        if (!realMarker.startsWith(realRoot)) {
            throw new IOException("identity_marker_escapes_save");
        }
        String json;
        try {
            json = Files.readString(marker, StandardCharsets.UTF_8);
        } catch (IOException failure) {
            throw new IOException("identity_marker_unreadable", failure);
        }
        return parse(json);
    }

    
    public static Identity ensure(Path save, Hints hints) throws IOException {
        return ensure(save, hints, Clock.systemUTC());
    }

    
    public static Identity ensure(Path save, Hints hints, Clock clock)
            throws IOException {
        Objects.requireNonNull(hints, "hints");
        Objects.requireNonNull(clock, "clock");
        Path root = requireSave(save);
        String now = Instant.now(clock).toString();
        Identity current = read(root);
        if (current == null) {
            Identity fresh = new Identity(SCHEMA_VERSION, UUID.randomUUID()
                    .toString(), UUID.randomUUID().toString(), hints.mode(),
                    root.getFileName().toString(), now, now,
                    hints.gameBuild(), hints.modSetHash(), hints.sandboxHash(),
                    hints.authority());
            write(root, fresh);
            return fresh;
        }
        String folder = root.getFileName().toString();
        Identity updated = current;
        if (!folder.equals(current.saveFolder())
                || !hints.mode().equals(current.mode())
                || !hints.gameBuild().equals(current.gameBuild())
                || !hints.modSetHash().equals(current.modSetHash())
                || !hints.sandboxHash().equals(current.sandboxHash())
                || !hints.authority().equals(current.authority())) {
            updated = current.withContext(folder, hints, now);
            write(root, updated);
        }
        return updated;
    }

    









    public static Identity adopt(Path save, String preferredWorldId,
            Hints hints) throws IOException {
        return adopt(save, preferredWorldId, hints, Clock.systemUTC());
    }

    
    public static Identity adopt(Path save, String preferredWorldId,
            Hints hints, Clock clock) throws IOException {
        Objects.requireNonNull(hints, "hints");
        Objects.requireNonNull(clock, "clock");
        if (!validId(preferredWorldId)) {
            throw new IOException("identity_preferred_world_invalid");
        }
        Path root = requireSave(save);
        Identity current = read(root);
        if (current != null) {
            return ensure(root, hints, clock);
        }
        String now = Instant.now(clock).toString();
        Identity adopted = new Identity(SCHEMA_VERSION, preferredWorldId,
                UUID.randomUUID().toString(), hints.mode(),
                root.getFileName().toString(), now, now, hints.gameBuild(),
                hints.modSetHash(), hints.sandboxHash(), hints.authority());
        write(root, adopted);
        return adopted;
    }

    
    public static Identity touch(Path save, Clock clock) throws IOException {
        Objects.requireNonNull(clock, "clock");
        Path root = requireSave(save);
        Identity current = read(root);
        if (current == null) {
            throw new IOException("identity_marker_missing");
        }
        Identity updated = new Identity(current.schemaVersion(),
                current.worldId(), current.branchId(), current.mode(),
                root.getFileName().toString(), current.createdAt(),
                Instant.now(clock).toString(), current.gameBuild(),
                current.modSetHash(), current.sandboxHash(), current.authority());
        write(root, updated);
        return updated;
    }

    



    public static Identity fork(Path destination, Identity source, Hints hints)
            throws IOException {
        return fork(destination, source, hints, Clock.systemUTC());
    }

    public static Identity fork(Path destination, Identity source, Hints hints,
            Clock clock) throws IOException {
        Objects.requireNonNull(source, "source");
        Objects.requireNonNull(hints, "hints");
        Objects.requireNonNull(clock, "clock");
        Path root = requireSave(destination);
        Identity existing = read(root);
        if (existing != null && !existing.worldId().equals(source.worldId())) {
            throw new IOException("identity_fork_world_mismatch");
        }
        Identity forked = source.fork(root.getFileName().toString(), hints,
                Instant.now(clock).toString());
        write(root, forked);
        return forked;
    }

    
    public static List<Duplicate> duplicates(Collection<Identity> identities) {
        Map<String, List<Identity>> grouped = new LinkedHashMap<>();
        Collection<Identity> input = identities == null ? List.of() : identities;
        for (Identity identity : input) {
            if (identity != null) {
                grouped.computeIfAbsent(identity.lineKey(), ignored ->
                        new ArrayList<>()).add(identity);
            }
        }
        List<Duplicate> result = new ArrayList<>();
        for (Map.Entry<String, List<Identity>> entry : grouped.entrySet()) {
            if (entry.getValue().size() > 1) {
                result.add(new Duplicate(entry.getKey(), entry.getValue()));
            }
        }
        result.sort((left, right) -> left.lineKey().compareTo(right.lineKey()));
        return List.copyOf(result);
    }

    
    public static boolean sameLine(Identity left, Identity right) {
        return left != null && right != null
                && left.worldId().equals(right.worldId())
                && left.branchId().equals(right.branchId());
    }

    
    public static Path marker(Path save) {
        return save.toAbsolutePath().normalize().resolve(MARKER_FILE);
    }

    private static Path requireSave(Path save) throws IOException {
        if (save == null) {
            throw new IOException("identity_save_missing");
        }
        Path root = save.toAbsolutePath().normalize();
        BasicFileAttributes attrs;
        try {
            attrs = Files.readAttributes(root, BasicFileAttributes.class,
                    LinkOption.NOFOLLOW_LINKS);
        } catch (IOException failure) {
            throw new IOException("identity_save_missing", failure);
        }
        if (!attrs.isDirectory() || attrs.isSymbolicLink() || attrs.isOther()) {
            throw new IOException("identity_save_not_plain");
        }
        Path real = root.toRealPath(LinkOption.NOFOLLOW_LINKS);
        if (!real.equals(root.toRealPath(LinkOption.NOFOLLOW_LINKS))) {
            throw new IOException("identity_save_reparse_changed");
        }
        return root;
    }

    private static void write(Path root, Identity identity) throws IOException {
        Path marker = root.resolve(MARKER_FILE);
        if (Files.exists(marker, LinkOption.NOFOLLOW_LINKS)) {
            BasicFileAttributes attrs = Files.readAttributes(marker,
                    BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
            if (!attrs.isRegularFile() || attrs.isSymbolicLink()
                    || attrs.isOther()) {
                throw new IOException("identity_marker_invalid");
            }
        }
        byte[] bytes = serialize(identity).getBytes(StandardCharsets.UTF_8);
        Path temporary = Files.createTempFile(root, ".smb-manager-world-",
                ".writing");
        try {
            Files.write(temporary, bytes, StandardOpenOption.TRUNCATE_EXISTING,
                    StandardOpenOption.WRITE);
            try (FileChannel channel = FileChannel.open(temporary,
                    StandardOpenOption.WRITE)) {
                channel.force(true);
            }
            try {
                Files.move(temporary, marker, StandardCopyOption.ATOMIC_MOVE,
                        StandardCopyOption.REPLACE_EXISTING);
            } catch (AtomicMoveNotSupportedException failure) {
                throw new IOException("identity_atomic_move_unsupported",
                        failure);
            }
            forceDirectory(root);
        } finally {
            Files.deleteIfExists(temporary);
        }
    }

    private static void forceDirectory(Path directory) {
        
        
        try (FileChannel channel = FileChannel.open(directory,
                StandardOpenOption.READ)) {
            channel.force(true);
        } catch (IOException | RuntimeException ignored) {
            
        }
    }

    private static Identity parse(String json) throws IOException {
        if (json == null || json.length() > MAX_MARKER_BYTES) {
            throw new IOException("identity_marker_invalid");
        }
        if (!looksLikeObject(json)) {
            throw new IOException("identity_marker_invalid");
        }
        try {
            int schema = Integer.parseInt(number(json, "schemaVersion"));
            Identity identity = new Identity(schema, field(json, "worldId"),
                    field(json, "branchId"), field(json, "mode"),
                    field(json, "saveFolder"), field(json, "createdAt"),
                    field(json, "lastSeen"), field(json, "gameBuild"),
                    field(json, "modSetHash"), field(json, "sandboxHash"),
                    field(json, "authority"));
            
            
            for (String key : List.of("worldId", "branchId", "mode",
                    "saveFolder", "createdAt", "lastSeen", "gameBuild",
                    "modSetHash", "sandboxHash", "authority")) {
                if (countStringKeys(json, key) != 1) {
                    throw new IOException("identity_marker_duplicate_field:" +
                            key);
                }
            }
            return identity;
        } catch (IllegalArgumentException failure) {
            throw new IOException("identity_marker_invalid", failure);
        }
    }

    private static String field(String json, String key) throws IOException {
        Matcher matcher = JSON_STRING.matcher(json);
        while (matcher.find()) {
            if (matcher.group(1).equals(key)) {
                return unescape(matcher.group(2));
            }
        }
        throw new IOException("identity_marker_field_missing:" + key);
    }

    private static String number(String json, String key) throws IOException {
        Matcher matcher = JSON_NUMBER.matcher(json);
        while (matcher.find()) {
            if (matcher.group(1).equals(key)) {
                return matcher.group(2);
            }
        }
        throw new IOException("identity_marker_field_missing:" + key);
    }

    private static int countStringKeys(String json, String key) {
        Matcher matcher = JSON_STRING.matcher(json);
        int count = 0;
        while (matcher.find()) {
            if (matcher.group(1).equals(key)) {
                count++;
            }
        }
        return count;
    }

    private static String serialize(Identity identity) {
        return "{\"schemaVersion\":" + identity.schemaVersion()
                + ",\"worldId\":\"" + escape(identity.worldId())
                + "\",\"branchId\":\"" + escape(identity.branchId())
                + "\",\"mode\":\"" + escape(identity.mode())
                + "\",\"saveFolder\":\"" + escape(identity.saveFolder())
                + "\",\"createdAt\":\"" + escape(identity.createdAt())
                + "\",\"lastSeen\":\"" + escape(identity.lastSeen())
                + "\",\"gameBuild\":\"" + escape(identity.gameBuild())
                + "\",\"modSetHash\":\"" + escape(identity.modSetHash())
                + "\",\"sandboxHash\":\"" + escape(identity.sandboxHash())
                + "\",\"authority\":\"" + escape(identity.authority())
                + "\"}\n";
    }

    private static String escape(String value) {
        return value.replace("\\", "\\\\").replace("\"", "\\\"")
                .replace("\r", "\\r").replace("\n", "\\n");
    }

    private static String unescape(String value) throws IOException {
        StringBuilder result = new StringBuilder(value.length());
        boolean escaped = false;
        for (int index = 0; index < value.length(); index++) {
            char current = value.charAt(index);
            if (escaped) {
                switch (current) {
                    case '\\' -> result.append('\\');
                    case '"' -> result.append('"');
                    case 'r' -> result.append('\r');
                    case 'n' -> result.append('\n');
                    case '/' -> result.append('/');
                    default -> throw new IOException("identity_escape_invalid");
                }
                escaped = false;
            } else if (current == '\\') {
                escaped = true;
            } else {
                result.append(current);
            }
        }
        if (escaped) {
            throw new IOException("identity_escape_invalid");
        }
        return result.toString();
    }

    private static boolean looksLikeObject(String json) {
        String text = json.trim();
        if (!text.startsWith("{") || !text.endsWith("}")) {
            return false;
        }
        int depth = 0;
        boolean quoted = false;
        boolean escaped = false;
        for (int index = 0; index < text.length(); index++) {
            char current = text.charAt(index);
            if (quoted) {
                if (escaped) {
                    escaped = false;
                } else if (current == '\\') {
                    escaped = true;
                } else if (current == '"') {
                    quoted = false;
                }
            } else if (current == '"') {
                quoted = true;
            } else if (current == '{' || current == '[') {
                depth++;
            } else if (current == '}' || current == ']') {
                depth--;
                if (depth < 0) {
                    return false;
                }
            }
        }
        return depth == 0 && !quoted && !escaped;
    }

    private static boolean validId(String value) {
        return value != null && ID.matcher(value).matches();
    }

    private static String cleanLabel(String value, String fallback) {
        return value == null || value.isBlank() ? fallback : value;
    }

    private static String cleanOptional(String value) {
        return value == null ? "" : value;
    }

    private static void requireLabel(String value, String error) {
        if (value == null || value.isBlank() || value.length() > 128
                || value.indexOf('/') >= 0 || value.indexOf('\\') >= 0
                || value.indexOf('\u0000') >= 0) {
            throw new IllegalArgumentException(error);
        }
    }

    private static void requireOptional(String value, String error) {
        if (value == null || value.length() > 256
                || value.indexOf('\u0000') >= 0) {
            throw new IllegalArgumentException(error);
        }
    }

    private static void requireInstant(String value, String error) {
        try {
            Instant.parse(value);
        } catch (DateTimeParseException | NullPointerException failure) {
            throw new IllegalArgumentException(error, failure);
        }
    }
}
