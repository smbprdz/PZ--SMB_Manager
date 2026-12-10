package com.simbaproduz.manager.runtime;

import java.io.IOException;
import java.nio.channels.FileChannel;
import java.nio.charset.StandardCharsets;
import java.nio.file.AtomicMoveNotSupportedException;
import java.nio.file.FileVisitResult;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.nio.file.SimpleFileVisitor;
import java.nio.file.StandardCopyOption;
import java.nio.file.StandardOpenOption;
import java.nio.file.attribute.BasicFileAttributes;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
















public final class ManagerStatsCheckpointService {

    public static final int SCHEMA_VERSION = 1;
    public static final String CATALOG_FILE = "catalog.json";
    public static final String RECORDS_DIR = "records";
    public static final String CATALOG_ENTRIES_FILE = "catalog-entries.json";
    public static final String CATALOG_INDEX_FILE = "catalog-index.json";

    private static final String RESTORE_PLAN_FILE = "restore-plan.txt";
    private static final String RESTORE_PHASE_FILE = "restore-phase.txt";
    private static final String RESTORE_PREVIOUS_DIR = "previous";
    private static final String RESTORE_PHASE_PREPARED = "prepared";
    private static final String RESTORE_PHASE_COMMITTED = "committed";

    private static final long MAX_RECORD_BYTES = 4L * 1024L * 1024L;
    private static final long MAX_CATALOG_BYTES = 16L * 1024L * 1024L;
    private static final int MAX_ENTRIES = 50_000;
    private static final Pattern ID = Pattern.compile(
            "[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}");
    private static final Pattern KEY = Pattern.compile(
            "[A-Za-z0-9/_-]{1,180}");
    private static final Pattern STAMP = Pattern.compile(
            "[0-9]{8}T[0-9]{6}Z(?:-[0-9]{2,4})?");
    private static final Pattern STRING_FIELD = Pattern.compile(
            "\\\"([^\\\"]+)\\\"\\s*:\\s*\\\"((?:\\\\.|[^\\\"\\\\])*)\\\"");

    private ManagerStatsCheckpointService() {
    }

    
    public record Scope(String worldId, String branchId,
                       Set<String> characterIds, boolean allCharacters) {
        public Scope {
            requireId(worldId, "stats_world_id_invalid");
            requireId(branchId, "stats_branch_id_invalid");
            Set<String> copy = new LinkedHashSet<>();
            if (characterIds != null) {
                for (String id : characterIds) {
                    requireId(id, "stats_character_id_invalid");
                    copy.add(id);
                }
            }
            if (!allCharacters && copy.isEmpty()) {
                throw new IllegalArgumentException(
                        "stats_character_scope_empty");
            }
            characterIds = Set.copyOf(copy);
        }

        public static Scope characters(String worldId, String branchId,
                String... ids) {
            Set<String> characters = new LinkedHashSet<>();
            if (ids != null) {
                Collections.addAll(characters, ids);
            }
            return new Scope(worldId, branchId, characters, false);
        }

        public static Scope world(String worldId, String branchId) {
            return new Scope(worldId, branchId, Set.of(), true);
        }

        boolean includesCharacter(String characterId) {
            return allCharacters || characterIds.contains(characterId);
        }
    }

    
    public record Entry(String key, String characterId, long bytes,
                        String sha256) {
        public Entry {
            if (key == null || !KEY.matcher(key).matches()
                    || characterId == null || !ID.matcher(characterId).matches()
                    || bytes < 0 || sha256 == null
                    || !sha256.matches("[0-9a-f]{64}")) {
                throw new IllegalArgumentException("stats_entry_invalid");
            }
        }
    }

    
    public record Selection(List<Entry> entries, List<String> rejectedKeys,
                            boolean branchComplete) {
        public Selection {
            entries = List.copyOf(entries);
            rejectedKeys = List.copyOf(rejectedKeys);
        }

        public boolean usable() {
            return rejectedKeys.isEmpty();
        }
    }

    
    public record Checkpoint(Path path, String stamp, Scope scope,
                             List<Entry> entries, boolean branchComplete,
                             int catalogEntries, int catalogIndexEntries) {
        public Checkpoint {
            entries = List.copyOf(entries);
        }

        public boolean statsStale() {
            return !branchComplete || entries.isEmpty();
        }
    }

    
    @FunctionalInterface
    public interface FailureInjector {
        void beforeApply(String key, int operation) throws IOException;
    }

    public static final FailureInjector NO_FAILURE = (key, operation) -> {
    };

    
    public record RestoreResult(boolean committed, boolean rolledBack,
                                boolean statsStale, String reason,
                                List<String> changedKeys) {
        public RestoreResult {
            changedKeys = List.copyOf(changedKeys);
        }
    }

    
    public static Selection select(Path vault, Scope scope) throws IOException {
        Path root = requireDirectory(vault, "stats_vault_invalid");
        Objects.requireNonNull(scope, "scope");
        List<Entry> entries = new ArrayList<>();
        List<String> rejected = new ArrayList<>();
        boolean[] branchComplete = {true};
        Files.walkFileTree(root, new SimpleFileVisitor<Path>() {
            @Override
            public FileVisitResult preVisitDirectory(Path directory,
                    BasicFileAttributes attrs) throws IOException {
                if (attrs.isSymbolicLink() || attrs.isOther()) {
                    throw new IOException("stats_reparse_refused");
                }
                if (!directory.equals(root) && skippedDirectory(root,
                        directory)) {
                    return FileVisitResult.SKIP_SUBTREE;
                }
                return FileVisitResult.CONTINUE;
            }

            @Override
            public FileVisitResult visitFile(Path file,
                    BasicFileAttributes attrs) throws IOException {
                if (attrs.isSymbolicLink() || attrs.isOther()) {
                    throw new IOException("stats_reparse_refused");
                }
                if (!attrs.isRegularFile()
                        || !file.getFileName().toString().endsWith(".json")) {
                    return FileVisitResult.CONTINUE;
                }
                String key = root.relativize(file).toString()
                        .replace('\\', '/');
                key = key.substring(0, key.length() - ".json".length());
                if (!KEY.matcher(key).matches()
                        || key.equals("catalog")
                        || key.contains("/.")) {
                    return FileVisitResult.CONTINUE;
                }
                if (attrs.size() > MAX_RECORD_BYTES) {
                    if (keyLooksScoped(key, scope)) {
                        rejected.add(key + ":too_large");
                    }
                    return FileVisitResult.CONTINUE;
                }
                String json = Files.readString(file, StandardCharsets.UTF_8);
                String world = stringField(json, "worldId");
                String character = stringField(json, "characterId");
                boolean keyLooksSelected = keyLooksScoped(key, scope)
                        || (scope.worldId().equals(world)
                                && (character == null
                                || scope.includesCharacter(character)));
                if (!scope.worldId().equals(world)
                        || character == null
                        || !scope.includesCharacter(character)) {
                    if (keyLooksSelected && !looksLikeRecord(json)) {
                        rejected.add(key);
                    }
                    return FileVisitResult.CONTINUE;
                }
                if (!looksLikeRecord(json)) {
                    rejected.add(key);
                    return FileVisitResult.CONTINUE;
                }
                String branch = stringField(json, "branchId");
                if (branch == null || branch.isBlank()) {
                    branchComplete[0] = false;
                } else if (!scope.branchId().equals(branch)) {
                    
                    
                    
                    return FileVisitResult.CONTINUE;
                }
                entries.add(new Entry(key, character, attrs.size(),
                        sha256(Files.readAllBytes(file))));
                if (entries.size() > MAX_ENTRIES) {
                    throw new IOException("stats_entry_limit");
                }
                return FileVisitResult.CONTINUE;
            }
        });
        entries.sort(Comparator.comparing(Entry::key));
        Collections.sort(rejected);
        return new Selection(entries, rejected, branchComplete[0]);
    }

    private static boolean keyLooksScoped(String key, Scope scope) {
        String[] components = key.split("/");
        if (components.length > 1 && (components[0].equals("solo")
                || components[0].equals("servers"))
                && ID.matcher(components[1]).matches()) {
            return components[1].equals(scope.worldId());
        }
        if (key.contains(scope.worldId()) || key.contains(scope.branchId())) {
            return true;
        }
        for (String character : scope.characterIds()) {
            if (key.contains(character)) {
                return true;
            }
        }
        return false;
    }

    



    public static Checkpoint create(Path vault, Path checkpointHome,
            String stamp, Scope scope) throws IOException {
        requireStamp(stamp);
        Path root = requireDirectory(vault, "stats_vault_invalid");
        Path home = requireCheckpointHome(checkpointHome);
        
        
        
        
        if (home.startsWith(root)) {
            Path relative = root.relativize(home);
            boolean dedicated = false;
            for (Path component : relative) {
                if (component.toString().equals("checkpoints")
                        || component.toString().equals(".checkpoints")) {
                    dedicated = true;
                    break;
                }
            }
            if (!dedicated) {
                throw new IOException("stats_checkpoint_inside_vault");
            }
        }
        Selection selection = select(root, scope);
        if (!selection.usable()) {
            throw new IOException("stats_selection_rejected:" +
                    String.join(",", selection.rejectedKeys()));
        }
        CatalogFragment catalog = readCatalogFragment(root.resolve(CATALOG_FILE),
                scope);
        Path staged = home.resolve(stamp + ".partial");
        Path committed = home.resolve(stamp);
        if (Files.exists(staged, LinkOption.NOFOLLOW_LINKS)
                || Files.exists(committed, LinkOption.NOFOLLOW_LINKS)) {
            throw new IOException("stats_checkpoint_exists");
        }
        Files.createDirectories(staged.resolve(RECORDS_DIR));
        try {
            for (Entry entry : selection.entries()) {
                Path source = root.resolve(entry.key() + ".json")
                        .toAbsolutePath().normalize();
                Path target = staged.resolve(RECORDS_DIR)
                        .resolve(entry.key() + ".json").toAbsolutePath()
                        .normalize();
                if (!target.startsWith(staged.resolve(RECORDS_DIR)
                        .toAbsolutePath().normalize())) {
                    throw new IOException("stats_key_escapes_checkpoint");
                }
                Files.createDirectories(target.getParent());
                Files.copy(source, target, StandardCopyOption.COPY_ATTRIBUTES);
                if (Files.mismatch(source, target) != -1L
                        || !entry.sha256().equals(
                                sha256(Files.readAllBytes(target)))) {
                    throw new IOException("stats_checkpoint_verify_failed:" +
                            entry.key());
                }
            }
            writeAtomic(staged.resolve(CATALOG_ENTRIES_FILE),
                    catalog.entriesJson().getBytes(StandardCharsets.UTF_8));
            writeAtomic(staged.resolve(CATALOG_INDEX_FILE),
                    catalog.indexJson().getBytes(StandardCharsets.UTF_8));
            writeAtomic(staged.resolve("manifest.json"),
                    manifest(stamp, scope, selection, catalog)
                            .getBytes(StandardCharsets.UTF_8));
            atomicMove(staged, committed);
            forceDirectory(home);
        } catch (IOException failure) {
            deleteTree(staged);
            throw failure;
        }
        return new Checkpoint(committed, stamp, scope, selection.entries(),
                selection.branchComplete(), catalog.entries().size(),
                catalog.index().size());
    }

    
    public static Checkpoint read(Path checkpoint) throws IOException {
        Path path = requireDirectory(checkpoint, "stats_checkpoint_invalid");
        String manifest = readBounded(path.resolve("manifest.json"),
                MAX_RECORD_BYTES);
        int schema = parseInt(manifest, "schemaVersion");
        if (schema != SCHEMA_VERSION) {
            throw new IOException("stats_checkpoint_schema_unsupported");
        }
        String world = stringField(manifest, "worldId");
        String branch = stringField(manifest, "branchId");
        boolean allCharacters = Boolean.parseBoolean(
                stringOrNumber(manifest, "allCharacters", "false"));
        Set<String> characters = parseStringSet(arrayValue(manifest,
                "characterIds"));
        final Scope scope;
        try {
            scope = new Scope(world, branch, characters, allCharacters);
        } catch (IllegalArgumentException failure) {
            throw new IOException("stats_checkpoint_scope_invalid", failure);
        }
        return read(path, scope);
    }

    
    public static Checkpoint read(Path checkpoint, Scope expected)
            throws IOException {
        Path path = requireDirectory(checkpoint, "stats_checkpoint_invalid");
        String manifest = readBounded(path.resolve("manifest.json"),
                MAX_RECORD_BYTES);
        int schema = parseInt(manifest, "schemaVersion");
        if (schema != SCHEMA_VERSION) {
            throw new IOException("stats_checkpoint_schema_unsupported");
        }
        String stamp = stringField(manifest, "stamp");
        requireStamp(stamp);
        String world = stringField(manifest, "worldId");
        String branch = stringField(manifest, "branchId");
        if (!expected.worldId().equals(world)
                || !expected.branchId().equals(branch)) {
            throw new IOException("stats_checkpoint_scope_mismatch");
        }
        boolean complete = Boolean.parseBoolean(
                stringOrNumber(manifest, "branchComplete", "false"));
        List<Entry> entries = parseEntries(manifest);
        for (Entry entry : entries) {
            if (!expected.includesCharacter(entry.characterId())) {
                throw new IOException("stats_checkpoint_scope_mismatch:" +
                        entry.key());
            }
            Path record = path.resolve(RECORDS_DIR)
                    .resolve(entry.key() + ".json").normalize();
            if (!record.startsWith(path.resolve(RECORDS_DIR).normalize())
                    || !Files.isRegularFile(record, LinkOption.NOFOLLOW_LINKS)
                    || Files.size(record) != entry.bytes()
                    || !entry.sha256().equals(sha256(Files.readAllBytes(record)))) {
                throw new IOException("stats_checkpoint_record_invalid:" +
                        entry.key());
            }
            String recordJson = Files.readString(record,
                    StandardCharsets.UTF_8);
            if (!expected.worldId().equals(stringField(recordJson, "worldId"))
                    || !entry.characterId().equals(
                            stringField(recordJson, "characterId"))) {
                throw new IOException("stats_checkpoint_identity_mismatch:" +
                        entry.key());
            }
            String recordBranch = stringField(recordJson, "branchId");
            if (complete && (recordBranch == null
                    || !expected.branchId().equals(recordBranch))) {
                throw new IOException("stats_checkpoint_branch_mismatch:" +
                        entry.key());
            }
        }
        CatalogFragment catalog = readCatalogFragment(path.resolve(
                CATALOG_ENTRIES_FILE), path.resolve(CATALOG_INDEX_FILE));
        validateCatalogFragment(catalog, expected);
        return new Checkpoint(path, stamp, expected, entries, complete,
                catalog.entries().size(), catalog.index().size());
    }

    




    public static RestoreResult restore(Path vault, Path checkpoint,
            Scope expected) throws IOException {
        return restore(vault, checkpoint, expected, NO_FAILURE);
    }

    public static RestoreResult restore(Path vault, Path checkpoint,
            Scope expected, FailureInjector injector) throws IOException {
        Objects.requireNonNull(injector, "injector");
        Path root = requireDirectory(vault, "stats_vault_invalid");
        Checkpoint source = read(checkpoint, expected);
        if (source.statsStale()) {
            return new RestoreResult(false, false, true, "stats_stale", List.of());
        }
        Selection live = select(root, expected);
        if (!live.usable() || !live.branchComplete() || live.entries().isEmpty()) {
            return new RestoreResult(false, false, true, "stats_stale", List.of());
        }
        Path transactionHome = checkpoint.toAbsolutePath().normalize()
                .resolveSibling(checkpoint.getFileName() + ".restore.partial");
        recoverInterruptedRestore(root, transactionHome);
        Files.createDirectories(transactionHome.resolve(RESTORE_PREVIOUS_DIR));
        Set<String> targetKeys = new LinkedHashSet<>();
        for (Entry entry : source.entries()) {
            targetKeys.add(entry.key());
        }
        for (Entry entry : live.entries()) {
            targetKeys.add(entry.key());
        }
        targetKeys.add(CATALOG_FILE.substring(0, CATALOG_FILE.length() - 5));
        List<String> changed = new ArrayList<>();
        writeRestorePlan(root, transactionHome, targetKeys);
        writeAtomic(transactionHome.resolve(RESTORE_PHASE_FILE),
                (RESTORE_PHASE_PREPARED + "\n").getBytes(StandardCharsets.UTF_8));
        try {
            int operation = 0;
            for (String key : targetKeys) {
                injector.beforeApply(key, operation++);
                Path target = restoreTarget(root, key);
                Path previous = transactionHome.resolve("previous")
                        .resolve(key + ".json").normalize();
                if (!target.startsWith(root) || !previous.startsWith(
                        transactionHome.resolve("previous").normalize())) {
                    throw new IOException("stats_restore_key_escape");
                }
                if (Files.exists(target, LinkOption.NOFOLLOW_LINKS)) {
                    if (!Files.isRegularFile(target, LinkOption.NOFOLLOW_LINKS)) {
                        throw new IOException("stats_restore_target_invalid:" +
                                key);
                    }
                    Files.createDirectories(previous.getParent());
                    atomicMove(target, previous);
                }
                if (!key.equals("catalog")) {
                    Entry entry = find(source.entries(), key);
                    if (entry != null) {
                        Path sourceFile = checkpoint.resolve(RECORDS_DIR)
                                .resolve(key + ".json");
                        copyAtomic(sourceFile, target);
                        changed.add(key);
                    }
                } else {
                    CatalogFragment fragment = readCatalogFragment(
                            checkpoint.resolve(CATALOG_ENTRIES_FILE),
                            checkpoint.resolve(CATALOG_INDEX_FILE));
                    String current = Files.exists(previous,
                            LinkOption.NOFOLLOW_LINKS)
                                    ? Files.readString(previous,
                                            StandardCharsets.UTF_8) : "{}";
                    String merged = mergeCatalog(current, fragment, expected);
                    writeAtomic(target, merged.getBytes(StandardCharsets.UTF_8));
                    changed.add(key);
                }
            }
            writeAtomic(transactionHome.resolve(RESTORE_PHASE_FILE),
                    (RESTORE_PHASE_COMMITTED + "\n").getBytes(
                            StandardCharsets.UTF_8));
        } catch (IOException failure) {
            try {
                recoverInterruptedRestore(root, transactionHome);
                return new RestoreResult(false, true, false,
                        "rolled_back:" + failure.getMessage(), changed);
            } catch (IOException rollbackFailure) {
                failure.addSuppressed(rollbackFailure);
                throw new IOException("stats_restore_rollback_failed", failure);
            }
        }
        try {
            deleteTree(transactionHome);
            return new RestoreResult(true, false, false, "ok", changed);
        } catch (IOException cleanupFailure) {
            
            
            
            return new RestoreResult(true, false, false,
                    "ok_cleanup_pending", changed);
        }
    }

    private static void writeRestorePlan(Path root, Path transaction,
            Set<String> targetKeys) throws IOException {
        StringBuilder plan = new StringBuilder();
        for (String key : targetKeys) {
            Path target = restoreTarget(root, key);
            if (Files.exists(target, LinkOption.NOFOLLOW_LINKS)
                    && !Files.isRegularFile(target, LinkOption.NOFOLLOW_LINKS)) {
                throw new IOException("stats_restore_target_invalid:" + key);
            }
            plan.append(Files.exists(target, LinkOption.NOFOLLOW_LINKS)
                    ? '1' : '0').append('|').append(key).append('\n');
        }
        writeAtomic(transaction.resolve(RESTORE_PLAN_FILE),
                plan.toString().getBytes(StandardCharsets.UTF_8));
    }

    static void recoverInterruptedRestore(Path root, Path transaction)
            throws IOException {
        if (!Files.exists(transaction, LinkOption.NOFOLLOW_LINKS)) {
            return;
        }
        Path phaseFile = transaction.resolve(RESTORE_PHASE_FILE);
        String phase = Files.isRegularFile(phaseFile, LinkOption.NOFOLLOW_LINKS)
                ? readBounded(phaseFile, 128).trim() : "";
        if (RESTORE_PHASE_COMMITTED.equals(phase)) {
            deleteTree(transaction);
            return;
        }
        Path planFile = transaction.resolve(RESTORE_PLAN_FILE);
        if (!Files.isRegularFile(planFile, LinkOption.NOFOLLOW_LINKS)) {
            throw new IOException("stats_restore_journal_invalid");
        }
        String plan = readBounded(planFile, MAX_RECORD_BYTES);
        for (String line : plan.split("\\R")) {
            if (line.isBlank()) {
                continue;
            }
            int separator = line.indexOf('|');
            if (separator != 1 || (line.charAt(0) != '0'
                    && line.charAt(0) != '1')) {
                throw new IOException("stats_restore_journal_invalid");
            }
            boolean existed = line.charAt(0) == '1';
            String key = line.substring(2);
            if (!KEY.matcher(key).matches() && !key.equals("catalog")) {
                throw new IOException("stats_restore_journal_invalid");
            }
            Path target = restoreTarget(root, key);
            Path previous = transaction.resolve(RESTORE_PREVIOUS_DIR)
                    .resolve(key + ".json").normalize();
            if (!previous.startsWith(transaction.resolve(
                    RESTORE_PREVIOUS_DIR).normalize())) {
                throw new IOException("stats_restore_journal_escape");
            }
            if (existed && Files.isRegularFile(previous,
                    LinkOption.NOFOLLOW_LINKS)) {
                if (Files.exists(target, LinkOption.NOFOLLOW_LINKS)) {
                    if (!Files.isRegularFile(target,
                            LinkOption.NOFOLLOW_LINKS)) {
                        throw new IOException("stats_restore_target_invalid:" +
                                key);
                    }
                    Files.delete(target);
                }
                Files.createDirectories(target.getParent());
                atomicMove(previous, target);
            } else if (!existed && Files.exists(target,
                    LinkOption.NOFOLLOW_LINKS)) {
                if (!Files.isRegularFile(target, LinkOption.NOFOLLOW_LINKS)) {
                    throw new IOException("stats_restore_target_invalid:" + key);
                }
                Files.delete(target);
            }
        }
        deleteTree(transaction);
    }

    private static Path restoreTarget(Path root, String key) throws IOException {
        Path target = key.equals("catalog") ? root.resolve(CATALOG_FILE)
                : root.resolve(key + ".json").normalize();
        if (!target.startsWith(root)) {
            throw new IOException("stats_restore_key_escape");
        }
        return target;
    }

    private static Entry find(List<Entry> entries, String key) {
        for (Entry entry : entries) {
            if (entry.key().equals(key)) {
                return entry;
            }
        }
        return null;
    }

    private static String manifest(String stamp, Scope scope, Selection selection,
            CatalogFragment catalog) {
        StringBuilder chars = new StringBuilder("[");
        List<String> ordered = new ArrayList<>(scope.characterIds());
        Collections.sort(ordered);
        for (String id : ordered) {
            if (chars.length() > 1) {
                chars.append(',');
            }
            chars.append('"').append(id).append('"');
        }
        chars.append(']');
        StringBuilder entries = new StringBuilder("[");
        for (Entry entry : selection.entries()) {
            if (entries.length() > 1) {
                entries.append(',');
            }
            entries.append("{\"key\":\"").append(entry.key())
                    .append("\",\"characterId\":\"")
                    .append(entry.characterId()).append("\",\"bytes\":")
                    .append(entry.bytes()).append(",\"sha256\":\"")
                    .append(entry.sha256()).append("\"}");
        }
        entries.append(']');
        return "{\"schemaVersion\":1,\"stamp\":\"" + stamp
                + "\",\"worldId\":\"" + scope.worldId()
                + "\",\"branchId\":\"" + scope.branchId()
                + "\",\"allCharacters\":" + scope.allCharacters()
                + ",\"characterIds\":" + chars
                + ",\"branchComplete\":" + selection.branchComplete()
                + ",\"catalogPolicy\":\"merge-selected\""
                + ",\"entries\":" + entries
                + ",\"catalogEntries\":" + catalog.entries().size()
                + ",\"catalogIndexEntries\":" + catalog.index().size()
                + "}\n";
    }

    private static CatalogFragment readCatalogFragment(Path catalog, Scope scope)
            throws IOException {
        if (!Files.exists(catalog, LinkOption.NOFOLLOW_LINKS)) {
            return new CatalogFragment(List.of(), List.of());
        }
        String json = readBounded(catalog, MAX_CATALOG_BYTES);
        return readCatalogFragment(json, scope);
    }

    private static CatalogFragment readCatalogFragment(String json, Scope scope)
            throws IOException {
        List<String> entries = filterObjects(arrayValue(json, "entries"), scope);
        List<String> index = filterObjects(arrayValue(json, "recordIndex"), scope);
        return new CatalogFragment(entries, index);
    }

    private static CatalogFragment readCatalogFragment(Path entries,
            Path index) throws IOException {
        String entriesJson = readBounded(entries, MAX_CATALOG_BYTES);
        String indexJson = readBounded(index, MAX_CATALOG_BYTES);
        return new CatalogFragment(parseObjects(entriesJson),
                parseObjects(indexJson));
    }

    private static String mergeCatalog(String current, CatalogFragment fragment,
            Scope scope) throws IOException {
        String base = current == null || current.isBlank() ?
                "{\"schemaVersion\":2,\"entries\":[],\"recordIndex\":[]}" : current;
        String oldEntries = arrayValue(base, "entries");
        String oldIndex = arrayValue(base, "recordIndex");
        List<String> keepEntries = filterObjectsExcept(oldEntries, scope);
        List<String> keepIndex = filterObjectsExcept(oldIndex, scope);
        keepEntries.addAll(fragment.entries());
        keepIndex.addAll(fragment.index());
        String merged = replaceArray(base, "entries", toArray(keepEntries));
        return replaceArray(merged, "recordIndex", toArray(keepIndex));
    }

    private static List<String> filterObjects(String array, Scope scope) {
        List<String> result = new ArrayList<>();
        for (String object : parseObjects(array)) {
            String world = stringField(object, "worldId");
            String character = stringField(object, "characterId");
            String branch = stringField(object, "branchId");
            if (scope.worldId().equals(world) && character != null
                    && scope.includesCharacter(character)
                    && (branch == null || branch.isBlank()
                            || scope.branchId().equals(branch))) {
                result.add(object);
            }
        }
        return result;
    }

    private static List<String> filterObjectsExcept(String array, Scope scope) {
        List<String> result = new ArrayList<>();
        for (String object : parseObjects(array)) {
            String world = stringField(object, "worldId");
            String character = stringField(object, "characterId");
            String branch = stringField(object, "branchId");
            if (!(scope.worldId().equals(world) && character != null
                    && scope.includesCharacter(character)
                    && (branch == null || branch.isBlank()
                            || scope.branchId().equals(branch)))) {
                result.add(object);
            }
        }
        return result;
    }

    private static String arrayValue(String json, String key) {
        if (json == null) {
            return "[]";
        }
        String marker = "\"" + key + "\"";
        int start = json.indexOf(marker);
        if (start < 0) {
            return "[]";
        }
        int colon = json.indexOf(':', start + marker.length());
        if (colon < 0) {
            return "[]";
        }
        int open = colon + 1;
        while (open < json.length() && Character.isWhitespace(json.charAt(open))) {
            open++;
        }
        if (open >= json.length() || json.charAt(open) != '[') {
            return "[]";
        }
        int close = matching(json, open, '[', ']');
        return close < 0 ? "[]" : json.substring(open, close + 1);
    }

    private static String replaceArray(String json, String key, String value)
            throws IOException {
        String marker = "\"" + key + "\"";
        int start = json.indexOf(marker);
        if (start < 0) {
            int close = json.lastIndexOf('}');
            if (close < 0) {
                throw new IOException("stats_catalog_invalid");
            }
            return json.substring(0, close) + (close > 1 ? "," : "")
                    + marker + ":" + value + json.substring(close);
        }
        int colon = json.indexOf(':', start + marker.length());
        int open = colon + 1;
        while (open < json.length() && Character.isWhitespace(json.charAt(open))) {
            open++;
        }
        int close = matching(json, open, '[', ']');
        if (colon < 0 || close < 0) {
            throw new IOException("stats_catalog_invalid");
        }
        return json.substring(0, open) + value + json.substring(close + 1);
    }

    private static List<String> parseObjects(String array) {
        if (array == null || array.isBlank()) {
            return List.of();
        }
        List<String> objects = new ArrayList<>();
        for (int index = 0; index < array.length(); index++) {
            if (array.charAt(index) != '{') {
                continue;
            }
            int close = matching(array, index, '{', '}');
            if (close < 0) {
                return List.of();
            }
            objects.add(array.substring(index, close + 1));
            index = close;
        }
        return objects;
    }

    private static Set<String> parseStringSet(String array) throws IOException {
        if (array == null || array.isBlank()) {
            return Set.of();
        }
        String trimmed = array.trim();
        if (!trimmed.startsWith("[") || !trimmed.endsWith("]")) {
            throw new IOException("stats_manifest_character_ids_invalid");
        }
        Set<String> result = new LinkedHashSet<>();
        Matcher matcher = Pattern.compile(
                "\\\"((?:\\\\.|[^\\\"\\\\])*)\\\"").matcher(trimmed);
        int consumed = 1;
        while (matcher.find()) {
            String between = trimmed.substring(consumed, matcher.start()).trim();
            if (!between.isEmpty() && !between.equals(",")) {
                throw new IOException("stats_manifest_character_ids_invalid");
            }
            String value = unescape(matcher.group(1));
            if (!ID.matcher(value).matches() || !result.add(value)) {
                throw new IOException("stats_manifest_character_ids_invalid");
            }
            consumed = matcher.end();
        }
        String tail = trimmed.substring(consumed, trimmed.length() - 1).trim();
        if (!tail.isEmpty()) {
            throw new IOException("stats_manifest_character_ids_invalid");
        }
        return Set.copyOf(result);
    }

    private static int matching(String text, int open, char left, char right) {
        int depth = 0;
        boolean quoted = false;
        boolean escaped = false;
        for (int index = open; index < text.length(); index++) {
            char current = text.charAt(index);
            if (quoted) {
                if (escaped) {
                    escaped = false;
                } else if (current == '\\') {
                    escaped = true;
                } else if (current == '"') {
                    quoted = false;
                }
                continue;
            }
            if (current == '"') {
                quoted = true;
            } else if (current == left) {
                depth++;
            } else if (current == right && --depth == 0) {
                return index;
            }
        }
        return -1;
    }

    private static String toArray(List<String> objects) {
        return "[" + String.join(",", objects) + "]";
    }

    private static String stringField(String json, String key) {
        if (json == null) {
            return null;
        }
        Matcher matcher = STRING_FIELD.matcher(json);
        while (matcher.find()) {
            if (matcher.group(1).equals(key)) {
                return unescape(matcher.group(2));
            }
        }
        return null;
    }

    private static String stringOrNumber(String json, String key,
            String fallback) {
        String string = stringField(json, key);
        if (string != null) {
            return string;
        }
        String marker = "\"" + key + "\"";
        int start = json.indexOf(marker);
        if (start < 0) {
            return fallback;
        }
        int colon = json.indexOf(':', start + marker.length());
        if (colon < 0) {
            return fallback;
        }
        int end = colon + 1;
        while (end < json.length() && " \t\r\n".indexOf(json.charAt(end)) >= 0) {
            end++;
        }
        int stop = end;
        while (stop < json.length() && Character.isLetterOrDigit(
                json.charAt(stop))) {
            stop++;
        }
        return end < stop ? json.substring(end, stop) : fallback;
    }

    private static int parseInt(String json, String key) throws IOException {
        String value = stringOrNumber(json, key, "");
        try {
            return Integer.parseInt(value);
        } catch (NumberFormatException failure) {
            throw new IOException("stats_manifest_number_invalid:" + key,
                    failure);
        }
    }

    private static List<Entry> parseEntries(String manifest) throws IOException {
        String array = arrayValue(manifest, "entries");
        List<Entry> result = new ArrayList<>();
        Set<String> keys = new HashSet<>();
        for (String object : parseObjects(array)) {
            String key = stringField(object, "key");
            String character = stringField(object, "characterId");
            long bytes;
            try {
                bytes = Long.parseLong(stringOrNumber(object, "bytes", "-1"));
            } catch (NumberFormatException failure) {
                throw new IOException("stats_manifest_entry_invalid", failure);
            }
            String digest = stringField(object, "sha256");
            try {
                Entry entry = new Entry(key, character, bytes, digest);
                if (!keys.add(entry.key())) {
                    throw new IOException("stats_manifest_duplicate_key:" +
                            entry.key());
                }
                result.add(entry);
            } catch (IllegalArgumentException failure) {
                throw new IOException("stats_manifest_entry_invalid", failure);
            }
        }
        result.sort(Comparator.comparing(Entry::key));
        return result;
    }

    private static void validateCatalogFragment(CatalogFragment catalog,
            Scope scope) throws IOException {
        for (String object : catalog.entries()) {
            validateCatalogObject(object, scope);
        }
        for (String object : catalog.index()) {
            validateCatalogObject(object, scope);
        }
    }

    private static void validateCatalogObject(String object, Scope scope)
            throws IOException {
        String world = stringField(object, "worldId");
        String character = stringField(object, "characterId");
        String branch = stringField(object, "branchId");
        if (!scope.worldId().equals(world) || character == null
                || !scope.includesCharacter(character)
                || (branch != null && !branch.isBlank()
                        && !scope.branchId().equals(branch))) {
            throw new IOException("stats_catalog_scope_mismatch");
        }
    }

    private static boolean looksLikeRecord(String json) {
        if (json == null || !json.trim().startsWith("{")
                || !json.trim().endsWith("}")
                || !json.contains("\"schemaVersion\"")) {
            return false;
        }
        int depth = 0;
        boolean quoted = false;
        boolean escaped = false;
        for (int index = 0; index < json.length(); index++) {
            char current = json.charAt(index);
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
        return depth == 0 && !quoted;
    }

    private static Path requireDirectory(Path path, String error)
            throws IOException {
        if (path == null) {
            throw new IOException(error);
        }
        Path normalized = path.toAbsolutePath().normalize();
        BasicFileAttributes attrs;
        try {
            attrs = Files.readAttributes(normalized, BasicFileAttributes.class,
                    LinkOption.NOFOLLOW_LINKS);
        } catch (IOException failure) {
            throw new IOException(error, failure);
        }
        if (!attrs.isDirectory() || attrs.isSymbolicLink() || attrs.isOther()) {
            throw new IOException(error);
        }
        return normalized;
    }

    private static Path requireCheckpointHome(Path path) throws IOException {
        if (path == null) {
            throw new IOException("stats_checkpoint_home_invalid");
        }
        Path normalized = path.toAbsolutePath().normalize();
        if (Files.exists(normalized, LinkOption.NOFOLLOW_LINKS)) {
            return requireDirectory(normalized, "stats_checkpoint_home_invalid");
        }
        Path parent = normalized.getParent();
        if (parent == null) {
            throw new IOException("stats_checkpoint_home_invalid");
        }
        Files.createDirectories(normalized);
        return requireDirectory(normalized, "stats_checkpoint_home_invalid");
    }

    private static boolean skippedDirectory(Path root, Path directory) {
        String relative = root.relativize(directory).toString().replace('\\', '/');
        String[] components = relative.split("/");
        for (String component : components) {
            if (component.equals(".checkpoints")
                    || component.equals("checkpoints")) {
                return true;
            }
        }
        return relative.equals("viewer") || relative.equals("exports");
    }

    private static String readBounded(Path path, long max) throws IOException {
        if (!Files.isRegularFile(path, LinkOption.NOFOLLOW_LINKS)
                || Files.size(path) > max) {
            throw new IOException("stats_file_invalid");
        }
        return Files.readString(path, StandardCharsets.UTF_8);
    }

    private static void requireStamp(String stamp) throws IOException {
        if (stamp == null || !STAMP.matcher(stamp).matches()) {
            throw new IOException("stats_stamp_invalid");
        }
    }

    private static void requireId(String id, String error) {
        if (id == null || !ID.matcher(id).matches()) {
            throw new IllegalArgumentException(error);
        }
    }

    private static String unescape(String value) {
        if (value == null) {
            return null;
        }
        return value.replace("\\\"", "\"").replace("\\\\", "\\")
                .replace("\\n", "\n").replace("\\r", "\r");
    }

    private static String sha256(byte[] bytes) {
        try {
            MessageDigest digest = MessageDigest.getInstance("SHA-256");
            byte[] hash = digest.digest(bytes);
            StringBuilder result = new StringBuilder(hash.length * 2);
            for (byte value : hash) {
                result.append(String.format("%02x", value & 0xff));
            }
            return result.toString();
        } catch (NoSuchAlgorithmException impossible) {
            throw new IllegalStateException(impossible);
        }
    }

    private static void writeAtomic(Path target, byte[] bytes) throws IOException {
        Files.createDirectories(target.getParent());
        Path temp = Files.createTempFile(target.getParent(), ".smb-stats-",
                ".writing");
        try {
            Files.write(temp, bytes, StandardOpenOption.TRUNCATE_EXISTING,
                    StandardOpenOption.WRITE);
            try (FileChannel channel = FileChannel.open(temp,
                    StandardOpenOption.WRITE)) {
                channel.force(true);
            }
            atomicMove(temp, target);
        } finally {
            Files.deleteIfExists(temp);
        }
    }

    private static void copyAtomic(Path source, Path target) throws IOException {
        Files.createDirectories(target.getParent());
        Path temp = Files.createTempFile(target.getParent(), ".smb-stats-",
                ".writing");
        try {
            Files.copy(source, temp, StandardCopyOption.REPLACE_EXISTING,
                    StandardCopyOption.COPY_ATTRIBUTES);
            if (Files.mismatch(source, temp) != -1L) {
                throw new IOException("stats_copy_verify_failed");
            }
            atomicMove(temp, target);
        } finally {
            Files.deleteIfExists(temp);
        }
    }

    private static void atomicMove(Path source, Path target) throws IOException {
        try {
            Files.move(source, target, StandardCopyOption.ATOMIC_MOVE,
                    StandardCopyOption.REPLACE_EXISTING);
        } catch (AtomicMoveNotSupportedException failure) {
            throw new IOException("stats_atomic_move_unsupported", failure);
        }
    }

    private static void forceDirectory(Path directory) {
        try (FileChannel channel = FileChannel.open(directory,
                StandardOpenOption.READ)) {
            channel.force(true);
        } catch (IOException | RuntimeException ignored) {
            
        }
    }

    private static void deleteTree(Path root) throws IOException {
        if (root == null || !Files.exists(root, LinkOption.NOFOLLOW_LINKS)) {
            return;
        }
        BasicFileAttributes attrs = Files.readAttributes(root,
                BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
        if (attrs.isSymbolicLink() || attrs.isOther()) {
            throw new IOException("stats_delete_reparse_refused");
        }
        Files.walkFileTree(root, new SimpleFileVisitor<Path>() {
            @Override
            public FileVisitResult preVisitDirectory(Path directory,
                    BasicFileAttributes attributes) throws IOException {
                if (attributes.isSymbolicLink() || attributes.isOther()) {
                    throw new IOException("stats_delete_reparse_refused");
                }
                return FileVisitResult.CONTINUE;
            }

            @Override
            public FileVisitResult visitFile(Path file,
                    BasicFileAttributes attributes) throws IOException {
                if (attributes.isSymbolicLink() || attributes.isOther()) {
                    throw new IOException("stats_delete_reparse_refused");
                }
                Files.deleteIfExists(file);
                return FileVisitResult.CONTINUE;
            }

            @Override
            public FileVisitResult postVisitDirectory(Path directory,
                    IOException failure) throws IOException {
                if (failure != null) {
                    throw failure;
                }
                Files.deleteIfExists(directory);
                return FileVisitResult.CONTINUE;
            }
        });
    }

    private record CatalogFragment(List<String> entries, List<String> index) {
        CatalogFragment {
            entries = List.copyOf(entries);
            index = List.copyOf(index);
        }

        String entriesJson() {
            return toArray(entries);
        }

        String indexJson() {
            return toArray(index);
        }
    }
}
