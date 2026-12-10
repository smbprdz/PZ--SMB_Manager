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
import java.time.Instant;
import java.time.format.DateTimeParseException;
import java.util.List;
import java.util.regex.Matcher;
import java.util.regex.Pattern;


public final class ManagerStatsPairStateService {

    public static final String STATE_FILE = ".smb-manager-stats-state.json";
    public static final String LIVE = "live";
    public static final String PAIRED = "paired";
    public static final String STALE = "stats_stale";
    private static final int SCHEMA_VERSION = 1;
    private static final long MAX_BYTES = 64L * 1024L;
    private static final Pattern ID = Pattern.compile(
            "[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}");
    private static final Pattern STAMP = Pattern.compile(
            "[0-9]{8}T[0-9]{6}Z(?:-[0-9]{2,4})?");
    private static final Pattern JSON_STRING = Pattern.compile(
            "\\\"([^\\\"]+)\\\"\\s*:\\s*\\\"((?:\\\\.|[^\\\"\\\\])*)\\\"");
    private static final Pattern JSON_NUMBER = Pattern.compile(
            "\\\"([^\\\"]+)\\\"\\s*:\\s*(-?[0-9]+)");

    private ManagerStatsPairStateService() {
    }

    public record State(int schemaVersion, String state, String worldId,
                        String branchId, String stamp, String updatedAt) {
        public State {
            boolean known = LIVE.equals(state) || PAIRED.equals(state)
                    || STALE.equals(state);
            boolean ids = validId(worldId) && validId(branchId);
            boolean legacyStale = STALE.equals(state)
                    && (worldId == null || worldId.isBlank())
                    && (branchId == null || branchId.isBlank());
            if (schemaVersion != SCHEMA_VERSION || !known
                    || (!ids && !legacyStale)
                    || ((PAIRED.equals(state) || STALE.equals(state))
                    && (stamp == null || !STAMP.matcher(stamp).matches()))
                    || (LIVE.equals(state) && stamp != null
                    && !stamp.isBlank())) {
                throw new IllegalArgumentException("stats_pair_state_invalid");
            }
            try {
                Instant.parse(updatedAt);
            } catch (DateTimeParseException | NullPointerException failure) {
                throw new IllegalArgumentException("stats_pair_time_invalid",
                        failure);
            }
            worldId = worldId == null ? "" : worldId;
            branchId = branchId == null ? "" : branchId;
            stamp = stamp == null ? "" : stamp;
        }
    }

    public static State read(Path save) throws IOException {
        Path root = requireSave(save);
        Path file = root.resolve(STATE_FILE);
        if (!Files.exists(file, LinkOption.NOFOLLOW_LINKS)) {
            return null;
        }
        BasicFileAttributes attrs = Files.readAttributes(file,
                BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
        if (!attrs.isRegularFile() || attrs.isSymbolicLink() || attrs.isOther()
                || attrs.size() > MAX_BYTES) {
            throw new IOException("stats_pair_state_file_invalid");
        }
        return parse(Files.readString(file, StandardCharsets.UTF_8));
    }

    public static State mark(Path save, String state, String stamp)
            throws IOException {
        Path root = requireSave(save);
        ManagerWorldIdentityService.Identity identity =
                ManagerWorldIdentityService.read(root);
        if (identity == null) {
            throw new IOException("stats_pair_world_identity_missing");
        }
        return writeState(root, state, identity.worldId(),
                identity.branchId(), stamp);
    }

    public static State markLegacyStale(Path save, String stamp)
            throws IOException {
        return writeState(requireSave(save), STALE, "", "", stamp);
    }

    public static State markLive(Path save) throws IOException {
        Path root = requireSave(save);
        ManagerWorldIdentityService.Identity identity =
                ManagerWorldIdentityService.read(root);
        if (identity == null) {
            throw new IOException("stats_pair_world_identity_missing");
        }
        State current = read(root);
        if (current != null && LIVE.equals(current.state())
                && identity.worldId().equals(current.worldId())
                && identity.branchId().equals(current.branchId())) {
            return current;
        }
        return writeState(root, LIVE, identity.worldId(), identity.branchId(),
                "");
    }

    private static State writeState(Path root, String state, String worldId,
            String branchId, String stamp) throws IOException {
        State value;
        try {
            value = new State(SCHEMA_VERSION, state, worldId, branchId,
                    stamp, Instant.now().toString());
        } catch (IllegalArgumentException failure) {
            throw new IOException("stats_pair_state_invalid", failure);
        }
        Path target = root.resolve(STATE_FILE);
        if (Files.exists(target, LinkOption.NOFOLLOW_LINKS)) {
            BasicFileAttributes attrs = Files.readAttributes(target,
                    BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
            if (!attrs.isRegularFile() || attrs.isSymbolicLink()
                    || attrs.isOther()) {
                throw new IOException("stats_pair_state_file_invalid");
            }
        }
        Path temporary = Files.createTempFile(root, ".smb-stats-state-",
                ".writing");
        try {
            Files.writeString(temporary, serialize(value),
                    StandardCharsets.UTF_8, StandardOpenOption.TRUNCATE_EXISTING,
                    StandardOpenOption.WRITE);
            try (FileChannel channel = FileChannel.open(temporary,
                    StandardOpenOption.WRITE)) {
                channel.force(true);
            }
            try {
                Files.move(temporary, target, StandardCopyOption.ATOMIC_MOVE,
                        StandardCopyOption.REPLACE_EXISTING);
            } catch (AtomicMoveNotSupportedException failure) {
                throw new IOException("stats_pair_atomic_move_unsupported",
                        failure);
            }
        } finally {
            Files.deleteIfExists(temporary);
        }
        return value;
    }

    private static Path requireSave(Path save) throws IOException {
        if (save == null) {
            throw new IOException("stats_pair_save_missing");
        }
        Path root = save.toAbsolutePath().normalize();
        BasicFileAttributes attrs = Files.readAttributes(root,
                BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
        if (!attrs.isDirectory() || attrs.isSymbolicLink() || attrs.isOther()) {
            throw new IOException("stats_pair_save_not_plain");
        }
        return root;
    }

    private static State parse(String json) throws IOException {
        if (json == null || json.length() > MAX_BYTES
                || !json.trim().startsWith("{")
                || !json.trim().endsWith("}")) {
            throw new IOException("stats_pair_state_invalid");
        }
        for (String key : List.of("state", "worldId", "branchId", "stamp",
                "updatedAt")) {
            if (count(JSON_STRING, json, key) != 1) {
                throw new IOException("stats_pair_state_duplicate:" + key);
            }
        }
        if (count(JSON_NUMBER, json, "schemaVersion") != 1) {
            throw new IOException("stats_pair_state_duplicate:schemaVersion");
        }
        try {
            return new State(Integer.parseInt(number(json, "schemaVersion")),
                    field(json, "state"), field(json, "worldId"),
                    field(json, "branchId"), field(json, "stamp"),
                    field(json, "updatedAt"));
        } catch (IllegalArgumentException failure) {
            throw new IOException("stats_pair_state_invalid", failure);
        }
    }

    private static int count(Pattern pattern, String json, String key) {
        Matcher matcher = pattern.matcher(json);
        int found = 0;
        while (matcher.find()) {
            if (matcher.group(1).equals(key)) {
                found++;
            }
        }
        return found;
    }

    private static String field(String json, String key) throws IOException {
        Matcher matcher = JSON_STRING.matcher(json);
        while (matcher.find()) {
            if (matcher.group(1).equals(key)) {
                return matcher.group(2);
            }
        }
        throw new IOException("stats_pair_state_field_missing:" + key);
    }

    private static String number(String json, String key) throws IOException {
        Matcher matcher = JSON_NUMBER.matcher(json);
        while (matcher.find()) {
            if (matcher.group(1).equals(key)) {
                return matcher.group(2);
            }
        }
        throw new IOException("stats_pair_state_field_missing:" + key);
    }

    private static String serialize(State state) {
        return "{\"schemaVersion\":" + state.schemaVersion()
                + ",\"state\":\"" + state.state()
                + "\",\"worldId\":\"" + state.worldId()
                + "\",\"branchId\":\"" + state.branchId()
                + "\",\"stamp\":\"" + state.stamp()
                + "\",\"updatedAt\":\"" + state.updatedAt()
                + "\"}\n";
    }

    private static boolean validId(String value) {
        return value != null && ID.matcher(value).matches();
    }
}
