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
import java.util.List;
import java.util.Locale;
import java.util.UUID;
import java.util.regex.Matcher;
import java.util.regex.Pattern;


public final class ManagerCharacterIdentityService {

    public static final String MARKER_FILE = ".smb-manager-character.json";
    public static final int SCHEMA_VERSION = 1;
    private static final long MAX_MARKER_BYTES = 64L * 1024L;
    private static final long MAX_STATS_RECORD_BYTES = 4L * 1024L * 1024L;
    private static final double NEW_LIFE_EPSILON = 0.01D;
    private static final double WRITE_STEP_HOURS = 1.0D;
    private static final Pattern ID = Pattern.compile(
            "[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}");
    private static final Pattern FINGERPRINT = Pattern.compile(
            "[0-9a-f]{8,64}");
    private static final Pattern JSON_STRING = Pattern.compile(
            "\\\"([^\\\"]+)\\\"\\s*:\\s*\\\"((?:\\\\.|[^\\\"\\\\])*)\\\"");
    private static final Pattern JSON_NUMBER = Pattern.compile(
            "\\\"([^\\\"]+)\\\"\\s*:\\s*(-?[0-9]+(?:\\.[0-9]+)?)");

    private ManagerCharacterIdentityService() {
    }

    public record Identity(int schemaVersion, String worldId, String branchId,
                           String characterId, String fingerprint,
                           double lastHours, int generation,
                           String createdAt, String updatedAt) {
        public Identity {
            if (schemaVersion != SCHEMA_VERSION || !validId(worldId)
                    || !validId(branchId) || !validId(characterId)
                    || fingerprint == null
                    || !FINGERPRINT.matcher(fingerprint).matches()
                    || !Double.isFinite(lastHours) || lastHours < 0.0D
                    || lastHours > 1_000_000_000D || generation < 1) {
                throw new IllegalArgumentException("character_identity_invalid");
            }
            requireInstant(createdAt);
            requireInstant(updatedAt);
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
            throw new IOException("character_marker_invalid");
        }
        return parse(Files.readString(marker, StandardCharsets.UTF_8));
    }

    public static Identity resolve(Path save, String worldId, String branchId,
            String fingerprint, double hours, String preferredCharacterId)
            throws IOException {
        return resolve(save, worldId, branchId, fingerprint, hours,
                preferredCharacterId, Clock.systemUTC());
    }

    static Identity resolve(Path save, String worldId, String branchId,
            String fingerprint, double hours, String preferredCharacterId,
            Clock clock) throws IOException {
        Path root = requireSave(save);
        if (!validId(worldId) || !validId(branchId) || fingerprint == null
                || !FINGERPRINT.matcher(fingerprint).matches()
                || !Double.isFinite(hours) || hours < 0.0D
                || hours > 1_000_000_000D) {
            throw new IOException("character_request_invalid");
        }
        ManagerWorldIdentityService.Identity world =
                ManagerWorldIdentityService.read(root);
        if (world == null || !world.worldId().equals(worldId)
                || !world.branchId().equals(branchId)) {
            throw new IOException("character_world_mismatch");
        }
        if (preferredCharacterId != null && !preferredCharacterId.isBlank()
                && !validId(preferredCharacterId)) {
            throw new IOException("character_preferred_id_invalid");
        }
        String now = Instant.now(clock).toString();
        Identity current = read(root);
        if (current == null) {
            String character = preferredCharacterId == null
                    || preferredCharacterId.isBlank()
                    ? UUID.randomUUID().toString() : preferredCharacterId;
            Identity created = new Identity(SCHEMA_VERSION, worldId, branchId,
                    character, fingerprint, hours, 1, now, now);
            write(root, created);
            return created;
        }
        if (!current.worldId().equals(worldId)
                || !current.branchId().equals(branchId)) {
            throw new IOException("character_marker_line_mismatch");
        }
        boolean newLife = !current.fingerprint().equals(fingerprint)
                || hours + NEW_LIFE_EPSILON < current.lastHours()
                || statsRecordHasDeath(current);
        if (newLife) {
            Identity created = new Identity(SCHEMA_VERSION, worldId, branchId,
                    UUID.randomUUID().toString(), fingerprint, hours,
                    current.generation() + 1, now, now);
            write(root, created);
            return created;
        }
        double seen = Math.max(hours, current.lastHours());
        if (seen - current.lastHours() >= WRITE_STEP_HOURS) {
            Identity updated = new Identity(SCHEMA_VERSION, worldId, branchId,
                    current.characterId(), fingerprint, seen,
                    current.generation(), current.createdAt(), now);
            write(root, updated);
            return updated;
        }
        return current;
    }

    private static Path requireSave(Path save) throws IOException {
        if (save == null) {
            throw new IOException("character_save_missing");
        }
        Path root = save.toAbsolutePath().normalize();
        BasicFileAttributes attrs;
        try {
            attrs = Files.readAttributes(root, BasicFileAttributes.class,
                    LinkOption.NOFOLLOW_LINKS);
        } catch (IOException failure) {
            throw new IOException("character_save_missing", failure);
        }
        if (!attrs.isDirectory() || attrs.isSymbolicLink() || attrs.isOther()) {
            throw new IOException("character_save_not_plain");
        }
        return root;
    }

    private static boolean statsRecordHasDeath(Identity current) {
        String home = System.getProperty("user.home", "");
        if (home.isBlank()) {
            return false;
        }
        Path base = Path.of(home).resolve("Zomboid").resolve("SMB_Stats");
        List<Path> candidates = List.of(
                base.resolve("servers").resolve(current.worldId())
                        .resolve("branches").resolve(current.branchId())
                        .resolve("characters").resolve(current.characterId()
                                + ".json"),
                base.resolve("servers").resolve(current.worldId())
                        .resolve("characters").resolve(current.characterId()
                                + ".json"),
                base.resolve("solo").resolve(current.worldId())
                        .resolve("characters").resolve(current.characterId()
                                + ".json"));
        for (Path candidate : candidates) {
            try {
                if (!Files.exists(candidate, LinkOption.NOFOLLOW_LINKS)) {
                    continue;
                }
                BasicFileAttributes attrs = Files.readAttributes(candidate,
                        BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
                if (!attrs.isRegularFile() || attrs.isSymbolicLink()
                        || attrs.isOther() || attrs.size() <= 0
                        || attrs.size() > MAX_STATS_RECORD_BYTES) {
                    continue;
                }
                String json = Files.readString(candidate,
                        StandardCharsets.UTF_8);
                return Pattern.compile("\\\"death\\\"\\s*:\\s*\\{")
                        .matcher(json).find();
            } catch (IOException | RuntimeException ignored) {
                return false;
            }
        }
        return false;
    }

    private static void write(Path root, Identity identity) throws IOException {
        Path marker = root.resolve(MARKER_FILE);
        if (Files.exists(marker, LinkOption.NOFOLLOW_LINKS)) {
            BasicFileAttributes attrs = Files.readAttributes(marker,
                    BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
            if (!attrs.isRegularFile() || attrs.isSymbolicLink()
                    || attrs.isOther()) {
                throw new IOException("character_marker_invalid");
            }
        }
        Path temporary = Files.createTempFile(root,
                ".smb-manager-character-", ".writing");
        try {
            Files.writeString(temporary, serialize(identity),
                    StandardCharsets.UTF_8, StandardOpenOption.TRUNCATE_EXISTING,
                    StandardOpenOption.WRITE);
            try (FileChannel channel = FileChannel.open(temporary,
                    StandardOpenOption.WRITE)) {
                channel.force(true);
            }
            try {
                Files.move(temporary, marker, StandardCopyOption.ATOMIC_MOVE,
                        StandardCopyOption.REPLACE_EXISTING);
            } catch (AtomicMoveNotSupportedException failure) {
                throw new IOException("character_atomic_move_unsupported",
                        failure);
            }
        } finally {
            Files.deleteIfExists(temporary);
        }
    }

    private static Identity parse(String json) throws IOException {
        if (json == null || json.length() > MAX_MARKER_BYTES
                || !json.trim().startsWith("{")
                || !json.trim().endsWith("}")) {
            throw new IOException("character_marker_invalid");
        }
        for (String key : List.of("worldId", "branchId", "characterId",
                "fingerprint", "createdAt", "updatedAt")) {
            if (count(JSON_STRING, json, key) != 1) {
                throw new IOException("character_marker_duplicate_field:" + key);
            }
        }
        for (String key : List.of("schemaVersion", "lastHours",
                "generation")) {
            if (count(JSON_NUMBER, json, key) != 1) {
                throw new IOException("character_marker_duplicate_field:" + key);
            }
        }
        try {
            return new Identity(Integer.parseInt(number(json, "schemaVersion")),
                    field(json, "worldId"), field(json, "branchId"),
                    field(json, "characterId"), field(json, "fingerprint"),
                    Double.parseDouble(number(json, "lastHours")),
                    Integer.parseInt(number(json, "generation")),
                    field(json, "createdAt"), field(json, "updatedAt"));
        } catch (IllegalArgumentException failure) {
            throw new IOException("character_marker_invalid", failure);
        }
    }

    private static int count(Pattern pattern, String json, String key) {
        Matcher matcher = pattern.matcher(json);
        int count = 0;
        while (matcher.find()) {
            if (matcher.group(1).equals(key)) {
                count++;
            }
        }
        return count;
    }

    private static String field(String json, String key) throws IOException {
        Matcher matcher = JSON_STRING.matcher(json);
        while (matcher.find()) {
            if (matcher.group(1).equals(key)) {
                return unescape(matcher.group(2));
            }
        }
        throw new IOException("character_marker_field_missing:" + key);
    }

    private static String number(String json, String key) throws IOException {
        Matcher matcher = JSON_NUMBER.matcher(json);
        while (matcher.find()) {
            if (matcher.group(1).equals(key)) {
                return matcher.group(2);
            }
        }
        throw new IOException("character_marker_field_missing:" + key);
    }

    private static String serialize(Identity identity) {
        return "{\"schemaVersion\":" + identity.schemaVersion()
                + ",\"worldId\":\"" + identity.worldId()
                + "\",\"branchId\":\"" + identity.branchId()
                + "\",\"characterId\":\"" + identity.characterId()
                + "\",\"fingerprint\":\"" + identity.fingerprint()
                + "\",\"lastHours\":" + String.format(Locale.ROOT,
                        "%.6f", identity.lastHours())
                + ",\"generation\":" + identity.generation()
                + ",\"createdAt\":\"" + identity.createdAt()
                + "\",\"updatedAt\":\"" + identity.updatedAt()
                + "\"}\n";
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
                    default -> throw new IOException("character_escape_invalid");
                }
                escaped = false;
            } else if (current == '\\') {
                escaped = true;
            } else {
                result.append(current);
            }
        }
        if (escaped) {
            throw new IOException("character_escape_invalid");
        }
        return result.toString();
    }

    private static boolean validId(String value) {
        return value != null && ID.matcher(value).matches();
    }

    private static void requireInstant(String value) {
        try {
            Instant.parse(value);
        } catch (DateTimeParseException | NullPointerException failure) {
            throw new IllegalArgumentException("character_time_invalid",
                    failure);
        }
    }
}
