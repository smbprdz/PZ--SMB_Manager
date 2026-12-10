package com.simbaproduz.manager.runtime;

import java.io.IOException;
import java.io.DataInputStream;
import java.io.InputStream;
import java.nio.channels.FileChannel;
import java.nio.channels.FileLock;
import java.nio.channels.OverlappingFileLockException;
import java.nio.charset.StandardCharsets;
import java.nio.file.AtomicMoveNotSupportedException;
import java.nio.file.FileAlreadyExistsException;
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
import java.time.Instant;
import java.time.ZoneOffset;
import java.time.ZonedDateTime;
import java.time.format.DateTimeFormatter;
import java.util.ArrayList;
import java.util.Base64;
import java.util.Comparator;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

public final class ManagerBackupService {

    static final String SNAPSHOT_ROOT_NAME = "Saves SMB";
    private static final String PARTIAL_SUFFIX = ".partial";
    private static final String TRANSACTION_ROOT_NAME = ".transactions";
    private static final String TRANSACTION_STAGING = "staging";
    private static final String TRANSACTION_PREVIOUS = "previous";
    private static final String TRANSACTION_PHASE = "phase";
    private static final String TRANSACTION_SOURCE = "source";
    private static final String PHASE_PREPARED = "prepared";
    private static final String PHASE_LIVE_MOVED = "live-moved";
    private static final String PHASE_COMMITTED = "committed";
    private static final String LOCK_FILE_NAME = ".manager-backup.lock";
    private static final String SNAPSHOT_MANIFEST =
            ".smb-manager-snapshot.manifest";
    private static final int SNAPSHOT_MANIFEST_SCHEMA = 1;
    private static final long MAX_MANIFEST_BYTES = 64L * 1024L * 1024L;
    private static final int MAX_SNAPSHOTS = 8;
    private static final int MAX_STAMP_ATTEMPTS = 10_000;
    private static final long MAX_TOTAL_BYTES = 6L * 1024L * 1024L * 1024L;
    private static final int MAX_ENTRIES = 200_000;
    private static final String[] REQUIRED_SAVE_FILES = {
            "map_ver.bin", "map_sand.bin", "map.bin"
    };
    private static final DateTimeFormatter STAMP =
            DateTimeFormatter.ofPattern("yyyyMMdd'T'HHmmss'Z'");
    private static final Pattern SNAPSHOT_NAME = Pattern.compile(
            "([0-9]{8}T[0-9]{6}Z)(?:-([0-9]{2,4}))?");
    private static final Object MUTEX = new Object();

    private ManagerBackupService() {
    }

    static Path saveRoot() {
        return Path.of(zombie.ZomboidFileSystem.instance.getSaveDir())
                .toAbsolutePath().normalize();
    }

    static Path requireExistingSave(String absoluteSaveDir) throws IOException {
        return requireExistingSave(absoluteSaveDir, saveRoot());
    }

    static Path requireExistingSave(String absoluteSaveDir, Path allowedRoot)
            throws IOException {
        if (absoluteSaveDir == null || absoluteSaveDir.isBlank()) {
            throw new IOException("save_path_empty");
        }
        if (allowedRoot == null) {
            throw new IOException("save_root_empty");
        }
        Path root = allowedRoot.toAbsolutePath().normalize();
        if (!plainDirectory(root)) {
            throw new IOException("save_root_invalid");
        }
        Path save = Path.of(absoluteSaveDir).toAbsolutePath().normalize();
        if (!save.startsWith(root)) {
            throw new IOException("save_escapes_root");
        }
        Path relative = root.relativize(save);
        if (relative.getNameCount() != 2
                || invalidComponent(relative.getName(0).toString())
                || invalidComponent(relative.getName(1).toString())) {
            throw new IOException("save_shape_invalid");
        }
        if (!plainDirectory(save.getParent()) || !plainDirectory(save)) {
            throw new IOException("save_not_a_plain_directory");
        }
        Path realRoot = root.toRealPath(LinkOption.NOFOLLOW_LINKS);
        Path realMode = save.getParent().toRealPath(LinkOption.NOFOLLOW_LINKS);
        Path realSave = save.toRealPath(LinkOption.NOFOLLOW_LINKS);
        if (!realMode.startsWith(realRoot) || !realSave.startsWith(realRoot)) {
            throw new IOException("save_reparse_escapes_root");
        }
        return save;
    }

    private static boolean invalidComponent(String value) {
        return value == null || value.isBlank() || value.equals(".")
                || value.equals("..") || value.contains("/")
                || value.contains("\\");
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

    static Path snapshotHome(Path save) {
        Path mode = save.getParent();
        Path savesRoot = mode.getParent();
        Path zomboidRoot = savesRoot.getParent();
        Path base = zomboidRoot == null
                ? savesRoot.resolveSibling(SNAPSHOT_ROOT_NAME)
                : zomboidRoot.resolve(SNAPSHOT_ROOT_NAME);
        return base.resolve(mode.getFileName().toString())
                .resolve(save.getFileName().toString());
    }

    private static Path snapshotBase(Path save) {
        return snapshotHome(save).getParent().getParent();
    }

    private static Path requireSnapshotBase(Path save, boolean create)
            throws IOException {
        Path savesRoot = save.getParent().getParent();
        Path zomboidRoot = savesRoot.getParent();
        if (!plainDirectory(zomboidRoot)) {
            throw new IOException("snapshot_parent_invalid");
        }
        Path base = zomboidRoot.resolve(SNAPSHOT_ROOT_NAME)
                .toAbsolutePath().normalize();
        if (!Files.exists(base, LinkOption.NOFOLLOW_LINKS)) {
            if (!create) {
                throw new IOException("snapshot_root_missing");
            }
            try {
                Files.createDirectory(base);
            } catch (FileAlreadyExistsException ignoredRace) {
                
                
            }
        }
        if (!plainDirectory(base)) {
            throw new IOException("snapshot_root_invalid");
        }
        Path realParent = zomboidRoot.toRealPath(LinkOption.NOFOLLOW_LINKS);
        Path realBase = base.toRealPath(LinkOption.NOFOLLOW_LINKS);
        if (!realBase.startsWith(realParent)) {
            throw new IOException("snapshot_root_escapes_parent");
        }
        return base;
    }

    private static Path requireSnapshotHome(Path save, boolean create)
            throws IOException {
        Path base = requireSnapshotBase(save, create);
        Path mode = requirePlainChild(base,
                save.getParent().getFileName().toString(), create);
        return requirePlainChild(mode, save.getFileName().toString(), create);
    }

    private static Path requirePlainChild(Path parent, String name,
            boolean create) throws IOException {
        if (invalidComponent(name) || !plainDirectory(parent)) {
            throw new IOException("snapshot_component_invalid");
        }
        Path child = parent.resolve(name).toAbsolutePath().normalize();
        if (!child.startsWith(parent.toAbsolutePath().normalize())) {
            throw new IOException("snapshot_component_escapes_parent");
        }
        if (!Files.exists(child, LinkOption.NOFOLLOW_LINKS)) {
            if (!create) {
                throw new IOException("snapshot_component_missing");
            }
            try {
                Files.createDirectory(child);
            } catch (FileAlreadyExistsException ignoredRace) {
                
            }
        }
        if (!plainDirectory(child)) {
            throw new IOException("snapshot_component_not_plain");
        }
        Path realParent = parent.toRealPath(LinkOption.NOFOLLOW_LINKS);
        Path realChild = child.toRealPath(LinkOption.NOFOLLOW_LINKS);
        if (!realChild.startsWith(realParent)) {
            throw new IOException("snapshot_component_reparse_escape");
        }
        return child;
    }

    static Path transactionHome(Path save) {
        return snapshotBase(save).resolve(TRANSACTION_ROOT_NAME)
                .resolve(save.getParent().getFileName().toString())
                .resolve(save.getFileName().toString());
    }

    private static Path requireTransactionHome(Path save, boolean create)
            throws IOException {
        Path base = requireSnapshotBase(save, create);
        Path transactions = requirePlainChild(base, TRANSACTION_ROOT_NAME,
                create);
        Path mode = requirePlainChild(transactions,
                save.getParent().getFileName().toString(), create);
        return requirePlainChild(mode, save.getFileName().toString(), create);
    }

    static String newStamp() {
        return ZonedDateTime.now(ZoneOffset.UTC).format(STAMP);
    }

    private static boolean validSnapshotName(String name) {
        return name != null && SNAPSHOT_NAME.matcher(name).matches();
    }

    private static int compareSnapshots(Path left, Path right) {
        SnapshotOrder a = snapshotOrder(left.getFileName().toString());
        SnapshotOrder b = snapshotOrder(right.getFileName().toString());
        int timestamp = a.timestamp().compareTo(b.timestamp());
        return timestamp != 0 ? timestamp
                : Integer.compare(a.sequence(), b.sequence());
    }

    private static SnapshotOrder snapshotOrder(String name) {
        Matcher matcher = SNAPSHOT_NAME.matcher(name);
        if (!matcher.matches()) {
            return new SnapshotOrder(name, Integer.MAX_VALUE);
        }
        return new SnapshotOrder(matcher.group(1), matcher.group(2) == null
                ? 0 : Integer.parseInt(matcher.group(2)));
    }

    static List<Path> listSnapshots(Path home) throws IOException {
        List<Path> found = new ArrayList<>();
        if (!plainDirectory(home)) {
            return found;
        }
        try (var stream = Files.list(home)) {
            stream.filter(ManagerBackupService::plainDirectory)
                    .filter(p -> validSnapshotName(
                            p.getFileName().toString()))
                    .sorted(ManagerBackupService::compareSnapshots)
                    .forEach(found::add);
        }
        return found;
    }

    static List<Path> listSnapshotsForSave(Path save) throws IOException {
        return listSnapshots(requireSnapshotHome(save, false));
    }

    static Path validatedSnapshotHome(Path save) throws IOException {
        Path home = snapshotHome(save);
        if (!Files.exists(home, LinkOption.NOFOLLOW_LINKS)) {
            return home;
        }
        return requireSnapshotHome(save, false);
    }

    static long copyTree(Path source, Path destination) throws IOException {
        return copyTree(source, destination, () -> {
        });
    }

    static long copyTree(Path source, Path destination,
            CopyObserver observer) throws IOException {
        return copyTreeDetailed(source, destination, observer).bytes();
    }

    private static CopyResult copyTreeDetailed(Path source, Path destination,
            CopyObserver observer) throws IOException {
        if (!plainDirectory(source)) {
            throw new IOException("snapshot_source_invalid");
        }
        List<TreeEntry> before = inventoryTree(source, true);
        long[] counters = new long[] {0L, 0L};
        List<FileDigest> digests = new ArrayList<>();
        Files.createDirectories(destination);
        Files.walkFileTree(source, new SimpleFileVisitor<Path>() {
            @Override
            public FileVisitResult preVisitDirectory(Path dir,
                    BasicFileAttributes attrs) throws IOException {
                if (attrs.isSymbolicLink() || attrs.isOther()) {
                    throw new IOException("snapshot_unsupported_entry");
                }
                Files.createDirectories(destination.resolve(
                        source.relativize(dir)));
                return FileVisitResult.CONTINUE;
            }

            @Override
            public FileVisitResult visitFile(Path file,
                    BasicFileAttributes attrs) throws IOException {
                if (!attrs.isRegularFile() || attrs.isSymbolicLink()
                        || attrs.isOther()) {
                    throw new IOException("snapshot_unsupported_entry");
                }
                counters[0]++;
                counters[1] += attrs.size();
                if (counters[0] > MAX_ENTRIES) {
                    throw new IOException("snapshot_entry_limit");
                }
                if (counters[1] > MAX_TOTAL_BYTES) {
                    throw new IOException("snapshot_size_limit");
                }
                Path target = destination.resolve(source.relativize(file));
                Files.copy(file, target, StandardCopyOption.REPLACE_EXISTING,
                        StandardCopyOption.COPY_ATTRIBUTES);
                String sourceDigest = sha256(file);
                String targetDigest = sha256(target);
                if (!sourceDigest.equals(targetDigest)) {
                    throw new IOException("snapshot_verify_failed");
                }
                digests.add(new FileDigest(source.relativize(file).toString()
                        .replace('\\', '/'), attrs.size(), targetDigest));
                BasicFileAttributes after = Files.readAttributes(file,
                        BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
                if (!after.isRegularFile() || after.size() != attrs.size()
                        || !after.lastModifiedTime().equals(
                                attrs.lastModifiedTime())) {
                    throw new IOException("snapshot_source_changed");
                }
                return FileVisitResult.CONTINUE;
            }
        });
        observer.afterCopy();
        List<TreeEntry> after = inventoryTree(source, true);
        if (!before.equals(after)) {
            throw new IOException("snapshot_source_changed");
        }
        List<TreeEntry> copied = inventoryTree(destination, false);
        if (!structure(before).equals(copied)) {
            throw new IOException("snapshot_structure_mismatch");
        }
        digests.sort(Comparator.comparing(FileDigest::relative));
        return new CopyResult(counters[1], digests);
    }

    private static List<TreeEntry> inventoryTree(Path root,
            boolean includeModified) throws IOException {
        if (!plainDirectory(root)) {
            throw new IOException("snapshot_tree_invalid");
        }
        List<TreeEntry> entries = new ArrayList<>();
        long[] counters = new long[] {0L, 0L};
        Files.walkFileTree(root, new SimpleFileVisitor<Path>() {
            @Override
            public FileVisitResult preVisitDirectory(Path directory,
                    BasicFileAttributes attrs) throws IOException {
                if (attrs.isSymbolicLink() || attrs.isOther()) {
                    throw new IOException("snapshot_unsupported_entry");
                }
                if (!directory.equals(root)) {
                    entries.add(new TreeEntry(root.relativize(directory)
                            .toString(), true, 0L, 0L));
                }
                return FileVisitResult.CONTINUE;
            }

            @Override
            public FileVisitResult visitFile(Path file,
                    BasicFileAttributes attrs) throws IOException {
                if (!attrs.isRegularFile() || attrs.isSymbolicLink()
                        || attrs.isOther()) {
                    throw new IOException("snapshot_unsupported_entry");
                }
                counters[0]++;
                counters[1] += attrs.size();
                if (counters[0] > MAX_ENTRIES) {
                    throw new IOException("snapshot_entry_limit");
                }
                if (counters[1] > MAX_TOTAL_BYTES) {
                    throw new IOException("snapshot_size_limit");
                }
                entries.add(new TreeEntry(root.relativize(file).toString(),
                        false, attrs.size(), includeModified
                                ? attrs.lastModifiedTime().toMillis() : 0L));
                return FileVisitResult.CONTINUE;
            }
        });
        entries.sort(Comparator.comparing(TreeEntry::relative));
        return entries;
    }

    private static List<TreeEntry> structure(List<TreeEntry> source) {
        List<TreeEntry> result = new ArrayList<>(source.size());
        for (TreeEntry entry : source) {
            result.add(new TreeEntry(entry.relative(), entry.directory(),
                    entry.size(), 0L));
        }
        return result;
    }

    static void deleteTree(Path root) throws IOException {
        if (!Files.exists(root, LinkOption.NOFOLLOW_LINKS)) {
            return;
        }
        BasicFileAttributes rootAttributes = Files.readAttributes(root,
                BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
        if (rootAttributes.isSymbolicLink() || rootAttributes.isOther()) {
            throw new IOException("delete_reparse_refused");
        }
        Files.walkFileTree(root, new SimpleFileVisitor<Path>() {
            @Override
            public FileVisitResult preVisitDirectory(Path directory,
                    BasicFileAttributes attrs) throws IOException {
                if (attrs.isSymbolicLink() || attrs.isOther()) {
                    throw new IOException("delete_reparse_refused");
                }
                return FileVisitResult.CONTINUE;
            }

            @Override
            public FileVisitResult visitFile(Path file,
                    BasicFileAttributes attrs) throws IOException {
                if (attrs.isSymbolicLink() || attrs.isOther()) {
                    throw new IOException("delete_reparse_refused");
                }
                Files.deleteIfExists(file);
                return FileVisitResult.CONTINUE;
            }

            @Override
            public FileVisitResult postVisitDirectory(Path dir,
                    IOException failure) throws IOException {
                if (failure != null) {
                    throw failure;
                }
                Files.deleteIfExists(dir);
                return FileVisitResult.CONTINUE;
            }
        });
    }

    private static void cleanupPartials(Path home) throws IOException {
        if (!plainDirectory(home)) {
            return;
        }
        try (var stream = Files.list(home)) {
            for (Path path : (Iterable<Path>) stream::iterator) {
                if (path.getFileName().toString().endsWith(PARTIAL_SUFFIX)
                        && Files.exists(path, LinkOption.NOFOLLOW_LINKS)) {
                    if (!plainDirectory(path)) {
                        throw new IOException("partial_reparse_refused");
                    }
                    Path realHome = home.toRealPath(LinkOption.NOFOLLOW_LINKS);
                    Path realPartial = path.toRealPath(LinkOption.NOFOLLOW_LINKS);
                    if (!realPartial.startsWith(realHome)) {
                        throw new IOException("partial_reparse_escapes_root");
                    }
                    deleteTree(path);
                }
            }
        }
    }

    static void rotate(Path home) throws IOException {
        rotate(home, null);
    }

    static void rotate(Path home, Path protectedSnapshot) throws IOException {
        List<Path> snapshots = listSnapshots(home);
        Path protectedPath = protectedSnapshot == null ? null
                : protectedSnapshot.toAbsolutePath().normalize();
        while (snapshots.size() > MAX_SNAPSHOTS) {
            Path candidate = null;
            for (Path snapshot : snapshots) {
                if (protectedPath == null || !snapshot.toAbsolutePath()
                        .normalize().equals(protectedPath)) {
                    candidate = snapshot;
                    break;
                }
            }
            if (candidate == null) {
                throw new IOException("snapshot_retention_blocked");
            }
            deleteTree(candidate);
            snapshots.remove(candidate);
        }
    }

    private static SnapshotPaths allocateSnapshotPaths(Path home)
            throws IOException {
        return allocateSnapshotPaths(home, newStamp());
    }

    static SnapshotPaths allocateSnapshotPaths(Path home, String base)
            throws IOException {
        if (!validSnapshotName(base) || base.contains("-")) {
            throw new IOException("snapshot_base_invalid");
        }
        int start = 0;
        try (var children = Files.list(home)) {
            for (Path child : (Iterable<Path>) children::iterator) {
                String name = child.getFileName().toString();
                String committed = name.endsWith(PARTIAL_SUFFIX)
                        ? name.substring(0, name.length()
                        - PARTIAL_SUFFIX.length()) : name;
                SnapshotOrder order = snapshotOrder(committed);
                if (order.timestamp().equals(base)) {
                    start = Math.max(start, order.sequence() + 1);
                }
            }
        }
        for (int index = start; index < MAX_STAMP_ATTEMPTS; index++) {
            String name = index == 0 ? base
                    : base + String.format("-%04d", index);
            Path committed = home.resolve(name);
            Path staged = home.resolve(name + PARTIAL_SUFFIX);
            if (!Files.exists(committed, LinkOption.NOFOLLOW_LINKS)
                    && !Files.exists(staged, LinkOption.NOFOLLOW_LINKS)) {
                return new SnapshotPaths(staged, committed);
            }
        }
        throw new IOException("snapshot_stamp_exhausted");
    }

    static Path create(Path save) throws IOException {
        return createWithStatus(save).snapshot();
    }

    




    static SnapshotResult createWithStatus(Path save) throws IOException {
        synchronized (MUTEX) {
            Path base = requireSnapshotBase(save, true);
            try (OperationLock operation = acquireLock(base)) {
                operation.requireHeld();
                recoverTransaction(save);
                return createLocked(save, true);
            }
        }
    }

    private static SnapshotResult createLocked(Path save, boolean rotateAfter)
            throws IOException {
        save = requireExistingSave(save.toString());
        Path home = requireSnapshotHome(save, true);
        cleanupPartials(home);
        SnapshotPaths paths = allocateSnapshotPaths(home);
        boolean committed = false;
        try {
            if (Files.exists(save.resolve(SNAPSHOT_MANIFEST),
                    LinkOption.NOFOLLOW_LINKS)) {
                throw new IOException("snapshot_reserved_file_present");
            }
            CopyResult copied = copyTreeDetailed(save, paths.staged(), () -> {
            });
            writeSnapshotManifest(paths.staged(), copied);
            verifySnapshotManifest(paths.staged(),
                    paths.staged().resolve(SNAPSHOT_MANIFEST));
            atomicMove(paths.staged(), paths.committed());
            committed = true;
            IOException retentionFailure = null;
            if (rotateAfter) {
                try {
                    rotate(home, paths.committed());
                } catch (IOException failure) {
                    retentionFailure = failure;
                }
            }
            return new SnapshotResult(paths.committed(), retentionFailure);
        } catch (IOException failure) {
            if (!committed) {
                deleteTree(paths.staged());
            }
            throw failure;
        }
    }

    static Path resolveSnapshot(Path save, String stamp) throws IOException {
        if (!validSnapshotName(stamp)) {
            throw new IOException("stamp_invalid");
        }
        Path home = requireSnapshotHome(save, false).toAbsolutePath()
                .normalize();
        Path candidate = home.resolve(stamp).toAbsolutePath().normalize();
        if (!candidate.startsWith(home)) {
            throw new IOException("stamp_escapes_root");
        }
        if (!plainDirectory(candidate)) {
            throw new IOException("snapshot_not_found");
        }
        Path realHome = home.toRealPath(LinkOption.NOFOLLOW_LINKS);
        Path realCandidate = candidate.toRealPath(LinkOption.NOFOLLOW_LINKS);
        if (!realCandidate.startsWith(realHome)) {
            throw new IOException("snapshot_reparse_escapes_root");
        }
        return candidate;
    }

    static Path restore(Path save, String stamp) throws IOException {
        return restore(save, stamp, ManagerBackupService::atomicMove,
                ignored -> {
                });
    }

    static Path restore(Path save, String stamp, AtomicMover mover)
            throws IOException {
        return restore(save, stamp, mover, ignored -> {
        });
    }

    static Path restore(Path save, String stamp,
            RestorePreparedObserver observer) throws IOException {
        return restore(save, stamp, ManagerBackupService::atomicMove, observer);
    }

    static Path restore(Path save, String stamp, AtomicMover mover,
            RestorePreparedObserver observer) throws IOException {
        if (observer == null) {
            throw new IOException("restore_observer_missing");
        }
        synchronized (MUTEX) {
            Path base = requireSnapshotBase(save, false);
            try (OperationLock operation = acquireLock(base)) {
                operation.requireHeld();
                recoverTransaction(save);
                save = requireExistingSave(save.toString());
                Path snapshot = resolveSnapshot(save, stamp);
                requireRestorableSnapshot(snapshot);
                Path transaction = requireTransactionHome(save, true);
                Path staging = transaction.resolve(TRANSACTION_STAGING);
                Path previous = transaction.resolve(TRANSACTION_PREVIOUS);
                deleteTree(transaction);
                transaction = requireTransactionHome(save, true);
                staging = transaction.resolve(TRANSACTION_STAGING);
                previous = transaction.resolve(TRANSACTION_PREVIOUS);
                Path safety = null;
                boolean liveMoved = false;
                try {
                    copyTree(snapshot, staging);
                    Files.deleteIfExists(staging.resolve(SNAPSHOT_MANIFEST));
                    safety = createLocked(save, false).snapshot();
                    observer.prepared(safety);
                    writeMarker(transaction, TRANSACTION_SOURCE, stamp);
                    writePhase(transaction, PHASE_PREPARED);
                    mover.move(save, previous);
                    liveMoved = true;
                    writePhase(transaction, PHASE_LIVE_MOVED);
                    mover.move(staging, save);
                    writePhase(transaction, PHASE_COMMITTED);
                } catch (IOException failure) {
                    boolean recovered = !liveMoved;
                    if (liveMoved) {
                        try {
                            if (Files.exists(save,
                                    LinkOption.NOFOLLOW_LINKS)) {
                                deleteTree(save);
                            }
                            if (!plainDirectory(previous)) {
                                throw new IOException(
                                        "restore_previous_missing");
                            }
                            mover.move(previous, save);
                            recovered = true;
                        } catch (IOException rollbackFailure) {
                            failure.addSuppressed(rollbackFailure);
                        }
                    }
                    if (recovered) {
                        deleteTree(transaction);
                        if (safety != null) {
                            deleteTree(safety);
                        }
                    } else {
                        throw new IOException("restore_rollback_failed",
                                failure);
                    }
                    throw failure;
                }
                try {
                    deleteTree(previous);
                    deleteTree(transaction);
                    rotate(snapshotHome(save), snapshot);
                } catch (IOException ignoredCleanup) {
                    recoverTransaction(save);
                }
                return safety;
            }
        }
    }

    static void recoverAll() throws IOException {
        recoverAll(saveRoot());
    }

    static void requireNoPendingRestore() throws IOException {
        Path transactions = saveRoot().getParent().resolve(SNAPSHOT_ROOT_NAME)
                .resolve(TRANSACTION_ROOT_NAME);
        if (!Files.exists(transactions, LinkOption.NOFOLLOW_LINKS)) return;
        if (!plainDirectory(transactions)) throw new IOException("transaction_root_invalid");
        try (var modes = Files.list(transactions)) {
            for (Path mode : modes.toList()) {
                if (!plainDirectory(mode)) throw new IOException("transaction_reparse_refused");
                try (var saves = Files.list(mode)) {
                    for (Path transaction : saves.toList()) {
                        if (!plainDirectory(transaction) || !directoryEmpty(transaction)) {
                            throw new IOException("restore_recovery_requires_main_menu");
                        }
                    }
                }
            }
        }
    }

    static void recoverAll(Path allowedRoot) throws IOException {
        synchronized (MUTEX) {
            Path root = allowedRoot.toAbsolutePath().normalize();
            Path base = root.getParent().resolve(SNAPSHOT_ROOT_NAME);
            if (!Files.exists(base, LinkOption.NOFOLLOW_LINKS)) {
                return;
            }
            if (!plainDirectory(base)) {
                throw new IOException("snapshot_root_invalid");
            }
            try (OperationLock operation = acquireLock(base)) {
                operation.requireHeld();
                Path transactionRoot = base.resolve(TRANSACTION_ROOT_NAME);
                if (Files.exists(transactionRoot, LinkOption.NOFOLLOW_LINKS)
                        && !plainDirectory(transactionRoot)) {
                    throw new IOException("transaction_root_invalid");
                }
                if (plainDirectory(transactionRoot)) {
                    try (var modes = Files.list(transactionRoot)) {
                        for (Path mode : (Iterable<Path>) modes::iterator) {
                            if (!plainDirectory(mode) || invalidComponent(
                                    mode.getFileName().toString())) {
                                continue;
                            }
                            try (var saves = Files.list(mode)) {
                                for (Path transaction :
                                        (Iterable<Path>) saves::iterator) {
                                    if (!plainDirectory(transaction)
                                            || invalidComponent(transaction
                                                    .getFileName().toString())) {
                                        continue;
                                    }
                                    Path save = root.resolve(mode.getFileName())
                                            .resolve(transaction.getFileName())
                                            .normalize();
                                    if (save.startsWith(root)) {
                                        recoverTransaction(save);
                                    }
                                }
                            }
                        }
                    }
                    cleanupEmptyTransactions(transactionRoot);
                }
                cleanupAllPartials(base);
            }
        }
    }

    private static void recoverTransaction(Path save) throws IOException {
        Path expected = transactionHome(save);
        if (!Files.exists(expected, LinkOption.NOFOLLOW_LINKS)) {
            return;
        }
        Path transaction = requireTransactionHome(save, false);
        Path previous = transaction.resolve(TRANSACTION_PREVIOUS);
        Path staging = transaction.resolve(TRANSACTION_STAGING);
        String phase = readPhase(transaction);
        String sourceStamp = readMarker(transaction, TRANSACTION_SOURCE);
        boolean liveExists = Files.isDirectory(save,
                LinkOption.NOFOLLOW_LINKS);
        boolean previousExists = plainDirectory(previous);
        boolean committed = PHASE_COMMITTED.equals(phase) && liveExists
                && validSnapshotName(sourceStamp)
                && matchesSnapshot(save, sourceStamp);
        if (previousExists && !committed) {
            if (Files.exists(save, LinkOption.NOFOLLOW_LINKS)) {
                deleteTree(save);
            }
            atomicMove(previous, save);
            liveExists = true;
            previousExists = false;
        } else if (!liveExists && previousExists) {
            atomicMove(previous, save);
            liveExists = true;
            previousExists = false;
        }
        if (!liveExists) {
            throw new IOException("restore_recovery_live_missing");
        }
        if (previousExists && Files.exists(previous,
                LinkOption.NOFOLLOW_LINKS)) {
            deleteTree(previous);
        }
        if (Files.exists(staging, LinkOption.NOFOLLOW_LINKS)) {
            deleteTree(staging);
        }
        deleteTree(transaction);
    }

    private static void writePhase(Path transaction, String value)
            throws IOException {
        writeMarker(transaction, TRANSACTION_PHASE, value);
    }

    private static void writeMarker(Path transaction, String name, String value)
            throws IOException {
        Path target = transaction.resolve(name);
        Path staged = transaction.resolve(name + ".writing");
        byte[] bytes = value.getBytes(StandardCharsets.UTF_8);
        Files.write(staged, bytes, StandardOpenOption.CREATE,
                StandardOpenOption.TRUNCATE_EXISTING,
                StandardOpenOption.WRITE);
        try (FileChannel channel = FileChannel.open(staged,
                StandardOpenOption.WRITE)) {
            channel.force(true);
        }
        Files.move(staged, target, StandardCopyOption.ATOMIC_MOVE,
                StandardCopyOption.REPLACE_EXISTING);
    }

    private static String readPhase(Path transaction) {
        return readMarker(transaction, TRANSACTION_PHASE);
    }

    private static String readMarker(Path transaction, String name) {
        Path target = transaction.resolve(name);
        try {
            if (!Files.isRegularFile(target, LinkOption.NOFOLLOW_LINKS)
                    || Files.size(target) > 32L) {
                return "";
            }
            return Files.readString(target, StandardCharsets.UTF_8).trim();
        } catch (IOException failure) {
            return "";
        }
    }

    private static boolean matchesSnapshot(Path save, String stamp) {
        try {
            Path snapshot = resolveSnapshot(save, stamp);
            List<TreeEntry> liveEntries = inventoryTree(save, false);
            List<TreeEntry> snapshotEntries = inventoryTree(snapshot, false);
            snapshotEntries.removeIf(entry -> !entry.directory()
                    && SNAPSHOT_MANIFEST.equals(entry.relative()));
            if (!liveEntries.equals(snapshotEntries)) {
                return false;
            }
            for (TreeEntry entry : liveEntries) {
                if (!entry.directory() && Files.mismatch(
                        save.resolve(entry.relative()),
                        snapshot.resolve(entry.relative())) != -1L) {
                    return false;
                }
            }
            return true;
        } catch (IOException failure) {
            return false;
        }
    }

    static void requireRestorableSnapshot(Path snapshot)
            throws IOException {
        for (String name : REQUIRED_SAVE_FILES) {
            Path artifact = snapshot.resolve(name);
            BasicFileAttributes attrs;
            try {
                attrs = Files.readAttributes(artifact,
                        BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
            } catch (IOException failure) {
                throw new IOException("snapshot_artifact_missing:" + name,
                        failure);
            }
            if (!attrs.isRegularFile() || attrs.isSymbolicLink()
                    || attrs.isOther() || attrs.size() <= 0L) {
                throw new IOException("snapshot_artifact_invalid:" + name);
            }
            if ("map.bin".equals(name) && !validMapArtifact(artifact)) {
                throw new IOException("snapshot_artifact_invalid:" + name);
            }
        }
        Path manifest = snapshot.resolve(SNAPSHOT_MANIFEST);
        if (Files.exists(manifest, LinkOption.NOFOLLOW_LINKS)) {
            verifySnapshotManifest(snapshot, manifest);
        }
    }

    private static boolean validMapArtifact(Path artifact) {
        try (InputStream input = Files.newInputStream(artifact);
                DataInputStream data = new DataInputStream(input)) {
            if (Files.size(artifact) < 12L) {
                return false;
            }
            int width = data.readInt();
            int height = data.readInt();
            int maxHeight = data.readInt();
            return width > 0 && height > 0 && maxHeight >= 0
                    && maxHeight <= 1024;
        } catch (IOException failure) {
            return false;
        }
    }

    private static void writeSnapshotManifest(Path snapshot,
            CopyResult copied) throws IOException {
        ManagerWorldIdentityService.Identity identity =
                ManagerWorldIdentityService.read(snapshot);
        String worldId = identity == null ? "" : identity.worldId();
        String branchId = identity == null ? "" : identity.branchId();
        StringBuilder manifest = new StringBuilder();
        manifest.append("schema=").append(SNAPSHOT_MANIFEST_SCHEMA)
                .append('\n').append("createdAt=")
                .append(Instant.now()).append('\n').append("gameBuild=")
                .append(gameBuild()).append('\n').append("worldId=")
                .append(worldId).append('\n').append("branchId=")
                .append(branchId).append('\n').append("entries=")
                .append(copied.files().size()).append('\n');
        Base64.Encoder encoder = Base64.getUrlEncoder().withoutPadding();
        for (FileDigest file : copied.files()) {
            if (SNAPSHOT_MANIFEST.equals(file.relative())) {
                throw new IOException("snapshot_reserved_file_present");
            }
            String encoded = encoder.encodeToString(file.relative()
                    .getBytes(StandardCharsets.UTF_8));
            manifest.append("file=").append(file.sha256()).append('|')
                    .append(file.bytes()).append('|').append(encoded)
                    .append('\n');
        }
        byte[] bytes = manifest.toString().getBytes(StandardCharsets.UTF_8);
        if (bytes.length > MAX_MANIFEST_BYTES) {
            throw new IOException("snapshot_manifest_too_large");
        }
        Path target = snapshot.resolve(SNAPSHOT_MANIFEST);
        Files.write(target, bytes, StandardOpenOption.CREATE_NEW,
                StandardOpenOption.WRITE);
        try (FileChannel channel = FileChannel.open(target,
                StandardOpenOption.WRITE)) {
            channel.force(true);
        }
    }

    private static void verifySnapshotManifest(Path snapshot, Path manifest)
            throws IOException {
        BasicFileAttributes manifestAttrs = Files.readAttributes(manifest,
                BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
        if (!manifestAttrs.isRegularFile() || manifestAttrs.isSymbolicLink()
                || manifestAttrs.isOther() || manifestAttrs.size() <= 0L
                || manifestAttrs.size() > MAX_MANIFEST_BYTES) {
            throw new IOException("snapshot_manifest_invalid");
        }
        List<String> lines = Files.readAllLines(manifest,
                StandardCharsets.UTF_8);
        Map<String, String> headers = new LinkedHashMap<>();
        Map<String, FileDigest> expected = new LinkedHashMap<>();
        Base64.Decoder decoder = Base64.getUrlDecoder();
        for (String line : lines) {
            if (line.startsWith("file=")) {
                String[] fields = line.substring(5).split("\\|", -1);
                if (fields.length != 3 || !fields[0].matches("[0-9a-f]{64}")) {
                    throw new IOException("snapshot_manifest_invalid");
                }
                long bytes;
                String relative;
                try {
                    bytes = Long.parseLong(fields[1]);
                    relative = new String(decoder.decode(fields[2]),
                            StandardCharsets.UTF_8).replace('\\', '/');
                } catch (IllegalArgumentException failure) {
                    throw new IOException("snapshot_manifest_invalid", failure);
                }
                if (bytes < 0L || relative.isBlank()
                        || SNAPSHOT_MANIFEST.equals(relative)
                        || expected.containsKey(relative)) {
                    throw new IOException("snapshot_manifest_invalid");
                }
                expected.put(relative, new FileDigest(relative, bytes,
                        fields[0]));
                if (expected.size() > MAX_ENTRIES) {
                    throw new IOException("snapshot_manifest_entry_limit");
                }
                continue;
            }
            int split = line.indexOf('=');
            if (split < 1 || headers.put(line.substring(0, split),
                    line.substring(split + 1)) != null) {
                throw new IOException("snapshot_manifest_invalid");
            }
        }
        int schema;
        int declared;
        try {
            schema = Integer.parseInt(headers.getOrDefault("schema", ""));
            declared = Integer.parseInt(headers.getOrDefault("entries", ""));
            Instant.parse(headers.getOrDefault("createdAt", ""));
        } catch (RuntimeException failure) {
            throw new IOException("snapshot_manifest_invalid", failure);
        }
        if (schema != SNAPSHOT_MANIFEST_SCHEMA || declared != expected.size()
                || !headers.keySet().equals(Set.of("schema", "createdAt",
                "gameBuild", "worldId", "branchId", "entries"))) {
            throw new IOException("snapshot_manifest_invalid");
        }
        ManagerWorldIdentityService.Identity identity =
                ManagerWorldIdentityService.read(snapshot);
        String manifestWorld = headers.get("worldId");
        String manifestBranch = headers.get("branchId");
        if (identity == null ? !manifestWorld.isEmpty()
                || !manifestBranch.isEmpty()
                : !identity.worldId().equals(manifestWorld)
                || !identity.branchId().equals(manifestBranch)) {
            throw new IOException("snapshot_manifest_identity_mismatch");
        }
        Set<String> actual = new LinkedHashSet<>();
        Files.walkFileTree(snapshot, new SimpleFileVisitor<Path>() {
            @Override
            public FileVisitResult preVisitDirectory(Path directory,
                    BasicFileAttributes attrs) throws IOException {
                if (attrs.isSymbolicLink() || attrs.isOther()) {
                    throw new IOException("snapshot_unsupported_entry");
                }
                return FileVisitResult.CONTINUE;
            }

            @Override
            public FileVisitResult visitFile(Path file,
                    BasicFileAttributes attrs) throws IOException {
                String relative = snapshot.relativize(file).toString()
                        .replace('\\', '/');
                if (!SNAPSHOT_MANIFEST.equals(relative)) {
                    actual.add(relative);
                }
                return FileVisitResult.CONTINUE;
            }
        });
        if (!actual.equals(expected.keySet())) {
            throw new IOException("snapshot_manifest_file_set_mismatch");
        }
        for (FileDigest file : expected.values()) {
            Path target = snapshot.resolve(file.relative()).normalize();
            if (!target.startsWith(snapshot.toAbsolutePath().normalize())
                    || !Files.isRegularFile(target, LinkOption.NOFOLLOW_LINKS)
                    || Files.size(target) != file.bytes()
                    || !sha256(target).equals(file.sha256())) {
                throw new IOException("snapshot_digest_mismatch:"
                        + file.relative());
            }
        }
    }

    private static String gameBuild() {
        try {
            String version = zombie.core.Core.getInstance().getVersion();
            return version == null ? "unknown" : version.replace('\r', ' ')
                    .replace('\n', ' ');
        } catch (Throwable ignored) {
            return "unknown";
        }
    }

    private static String sha256(Path file) throws IOException {
        try {
            MessageDigest digest = MessageDigest.getInstance("SHA-256");
            try (InputStream input = Files.newInputStream(file)) {
                byte[] buffer = new byte[64 * 1024];
                int read;
                while ((read = input.read(buffer)) >= 0) {
                    if (read > 0) {
                        digest.update(buffer, 0, read);
                    }
                }
            }
            StringBuilder value = new StringBuilder(64);
            for (byte part : digest.digest()) {
                value.append(String.format("%02x", part & 0xff));
            }
            return value.toString();
        } catch (NoSuchAlgorithmException impossible) {
            throw new IllegalStateException(impossible);
        }
    }

    private static void cleanupAllPartials(Path base) throws IOException {
        try (var modes = Files.list(base)) {
            for (Path mode : (Iterable<Path>) modes::iterator) {
                String modeName = mode.getFileName().toString();
                if (modeName.startsWith(".") || !plainDirectory(mode)) {
                    continue;
                }
                try (var homes = Files.list(mode)) {
                    for (Path home : (Iterable<Path>) homes::iterator) {
                        if (plainDirectory(home)) {
                            cleanupPartials(home);
                        }
                    }
                }
            }
        }
    }

    private static void cleanupEmptyTransactions(Path transactionRoot)
            throws IOException {
        if (!plainDirectory(transactionRoot)) {
            return;
        }
        try (var modes = Files.list(transactionRoot)) {
            for (Path mode : (Iterable<Path>) modes::iterator) {
                if (!plainDirectory(mode)) {
                    throw new IOException("transaction_reparse_refused");
                }
                try (var saves = Files.list(mode)) {
                    for (Path save : (Iterable<Path>) saves::iterator) {
                        if (!plainDirectory(save)) {
                            throw new IOException(
                                    "transaction_reparse_refused");
                        }
                        if (directoryEmpty(save)) {
                            Files.deleteIfExists(save);
                        }
                    }
                }
                if (directoryEmpty(mode)) {
                    Files.deleteIfExists(mode);
                }
            }
        }
        if (directoryEmpty(transactionRoot)) {
            Files.deleteIfExists(transactionRoot);
        }
    }

    private static boolean directoryEmpty(Path directory) throws IOException {
        try (var children = Files.list(directory)) {
            return children.findAny().isEmpty();
        }
    }

    private static void atomicMove(Path source, Path target)
            throws IOException {
        try {
            Files.move(source, target, StandardCopyOption.ATOMIC_MOVE);
        } catch (AtomicMoveNotSupportedException failure) {
            throw new IOException("atomic_move_unsupported", failure);
        }
    }

    private static OperationLock acquireLock(Path base) throws IOException {
        Files.createDirectories(base);
        Path lockPath = base.resolve(LOCK_FILE_NAME);
        if (Files.exists(lockPath, LinkOption.NOFOLLOW_LINKS)) {
            BasicFileAttributes attrs = Files.readAttributes(lockPath,
                    BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
            if (!attrs.isRegularFile() || attrs.isSymbolicLink()
                    || attrs.isOther()) {
                throw new IOException("lock_reparse_refused");
            }
        }
        FileChannel channel = FileChannel.open(lockPath,
                StandardOpenOption.CREATE, StandardOpenOption.WRITE,
                LinkOption.NOFOLLOW_LINKS);
        try {
            FileLock lock = channel.tryLock();
            if (lock == null) {
                channel.close();
                throw new IOException("backup_busy");
            }
            return new OperationLock(channel, lock);
        } catch (OverlappingFileLockException failure) {
            channel.close();
            throw new IOException("backup_busy", failure);
        } catch (IOException | RuntimeException failure) {
            channel.close();
            throw failure;
        }
    }

    @FunctionalInterface
    interface AtomicMover {
        void move(Path source, Path target) throws IOException;
    }

    @FunctionalInterface
    interface RestorePreparedObserver {
        void prepared(Path safetySnapshot) throws IOException;
    }

    @FunctionalInterface
    interface CopyObserver {
        void afterCopy() throws IOException;
    }

    record SnapshotPaths(Path staged, Path committed) {
    }

    record SnapshotResult(Path snapshot, IOException retentionFailure) {

        boolean retentionPending() {
            return retentionFailure != null;
        }
    }

    private record CopyResult(long bytes, List<FileDigest> files) {
        CopyResult {
            files = List.copyOf(files);
        }
    }

    private record FileDigest(String relative, long bytes, String sha256) {
    }

    private record TreeEntry(String relative, boolean directory, long size,
                             long modifiedMillis) {
    }

    private record SnapshotOrder(String timestamp, int sequence) {
    }

    private record OperationLock(FileChannel channel, FileLock lock)
            implements AutoCloseable {
        void requireHeld() throws IOException {
            if (!channel.isOpen() || !lock.isValid()) {
                throw new IOException("backup_lock_lost");
            }
        }

        @Override
        public void close() throws IOException {
            try {
                lock.release();
            } finally {
                channel.close();
            }
        }
    }
}
