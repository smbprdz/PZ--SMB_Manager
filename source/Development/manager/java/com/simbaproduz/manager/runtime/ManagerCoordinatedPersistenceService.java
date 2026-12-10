package com.simbaproduz.manager.runtime;

import java.io.IOException;
import java.nio.channels.FileChannel;
import java.nio.channels.FileLock;
import java.nio.channels.OverlappingFileLockException;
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
import java.util.ArrayList;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.regex.Pattern;












public final class ManagerCoordinatedPersistenceService {

    private static final String JOURNAL_SUFFIX = ".paired-restore.journal";
    private static final String SAFETY_HOME = ".restore-safety";
    private static final String LOCK_FILE = ".paired-operation.lock";
    private static final String PHASE_PREPARED = "prepared";
    private static final String PHASE_WORLD = "world-restored";
    private static final String PHASE_COMMITTED = "committed";
    private static final long MAX_JOURNAL_BYTES = 64L * 1024L;
    private static final Pattern STAMP = Pattern.compile(
            "[0-9]{8}T[0-9]{6}Z(?:-[0-9]{2,4})?");
    private static final Pattern ID = Pattern.compile(
            "[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}");
    private static final Object MUTEX = new Object();
    private static final int MAX_RECOVERY_SAVES = 4096;

    private ManagerCoordinatedPersistenceService() {
    }

    static void recoverAll(Path savesRoot, Path vault, boolean worldLoaded) throws IOException {
        List<Path> saves = recoverySaves(savesRoot);
        for (Path save : saves) {
            recoverForSave(save, vault, worldLoaded, saves);
        }
    }

    static void recoverForSave(Path save, Path vault, boolean worldLoaded, List<Path> saves) throws IOException {
        Set<Path> homes = new java.util.LinkedHashSet<>();
        addCheckpointHome(homes, vault, ManagerWorldIdentityService.read(save));
        Path snapshots = ManagerBackupService.validatedSnapshotHome(save);
        for (Path snapshot : ManagerBackupService.listSnapshots(snapshots)) {
            addCheckpointHome(homes, vault, ManagerWorldIdentityService.read(snapshot));
        }
        for (Path home : homes) {
            if (!Files.exists(home, LinkOption.NOFOLLOW_LINKS)) continue;
            requireRecoveryDirectory(home);
            List<Path> journals;
            try (var children = Files.list(home)) {
                journals = children.filter(p -> p.getFileName().toString().endsWith(JOURNAL_SUFFIX)).sorted().toList();
            }
            if (journals.size() > 1) throw new IOException("paired_multiple_pending_restores");
            for (Path path : journals) {
                String name = path.getFileName().toString();
                String stamp = name.substring(0, name.length() - JOURNAL_SUFFIX.length());
                requireStamp(stamp);
                Journal journal = readJournal(path);
                List<Path> owners = new ArrayList<>();
                for (Path candidate : saves) {
                    Path candidateHome = ManagerBackupService.validatedSnapshotHome(candidate);
                    Path target = candidateHome.resolve(stamp);
                    Path safety = candidateHome.resolve(journal.worldSafetyStamp());
                    if (Files.exists(target, LinkOption.NOFOLLOW_LINKS) && Files.exists(safety, LinkOption.NOFOLLOW_LINKS)) {
                        ManagerWorldIdentityService.Identity identity = ManagerWorldIdentityService.read(
                                ManagerBackupService.resolveSnapshot(candidate, stamp));
                        if (identity != null && identity.worldId().equals(journal.scope().worldId())
                                && identity.branchId().equals(journal.scope().branchId())) owners.add(candidate);
                    }
                }
                if (owners.size() != 1) throw new IOException("paired_recovery_owner_ambiguous");
                if (!owners.get(0).equals(save)) continue;
                if (worldLoaded) throw new IOException("paired_recovery_requires_main_menu");
                recoverIfNeeded(save, vault, home, stamp);
            }
        }
    }

    private static void addCheckpointHome(Set<Path> homes, Path vault,
            ManagerWorldIdentityService.Identity identity) throws IOException {
        if (identity == null) return;
        Path tree = vault.resolve("solo".equalsIgnoreCase(identity.mode()) ? "solo" : "servers");
        Path world = tree.resolve(identity.worldId());
        Path branch = world.resolve("branches").resolve(identity.branchId());
        for (Path directory : List.of(vault, tree, world, world.resolve("branches"), branch)) {
            if (Files.exists(directory, LinkOption.NOFOLLOW_LINKS)) requireRecoveryDirectory(directory);
        }
        homes.add(branch.resolve("checkpoints"));
        homes.add(world.resolve("checkpoints"));
    }

    private static void requireRecoveryDirectory(Path path) throws IOException {
        BasicFileAttributes attrs = Files.readAttributes(path, BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
        if (!attrs.isDirectory() || attrs.isSymbolicLink() || attrs.isOther()) throw new IOException("paired_recovery_directory_invalid");
    }

    private static List<Path> recoverySaves(Path root) throws IOException {
        List<Path> saves = new ArrayList<>();
        if (!Files.exists(root, LinkOption.NOFOLLOW_LINKS)) return saves;
        requireRecoveryDirectory(root);
        try (var modes = Files.list(root)) {
            for (Path mode : modes.toList()) {
                if (!Files.isDirectory(mode, LinkOption.NOFOLLOW_LINKS)) continue;
                requireRecoveryDirectory(mode);
                try (var worlds = Files.list(mode)) {
                    for (Path save : worlds.toList()) {
                        if (!Files.isDirectory(save, LinkOption.NOFOLLOW_LINKS)) continue;
                        saves.add(ManagerBackupService.requireExistingSave(save.toString(), root));
                        if (saves.size() > MAX_RECOVERY_SAVES) throw new IOException("paired_recovery_save_limit");
                    }
                }
            }
        }
        return saves;
    }

    public record CreateResult(Path snapshot, boolean statsPaired,
                               boolean statsStale,
                               boolean retentionPending, String reason,
                               int statsEntries) {
    }

    public record RestoreResult(boolean worldRestored, boolean statsPaired,
                                boolean statsStale, boolean rolledBack,
                                String safetyStamp, String reason) {
    }

    public static CreateResult create(Path save, Path vault,
            Path checkpointHome, ManagerStatsCheckpointService.Scope scope)
            throws IOException {
        synchronized (MUTEX) {
            try (PairLock operation = acquirePairLock(checkpointHome)) {
                operation.requireHeld();
                return createLocked(save, vault, checkpointHome, scope);
            }
        }
    }

    private static CreateResult createLocked(Path save, Path vault,
            Path checkpointHome, ManagerStatsCheckpointService.Scope scope)
            throws IOException {
        Objects.requireNonNull(scope, "scope");
        ManagerWorldIdentityService.Identity identity =
                ManagerWorldIdentityService.read(save);
        requireIdentity(identity, scope);
        ManagerBackupService.SnapshotResult snapshotResult =
                ManagerBackupService.createWithStatus(save);
        Path snapshot = snapshotResult.snapshot();
        ManagerWorldIdentityService.Identity copied =
                ManagerWorldIdentityService.read(snapshot);
        requireIdentity(copied, scope);
        try {
            ManagerStatsCheckpointService.Checkpoint checkpoint =
                    ManagerStatsCheckpointService.create(vault, checkpointHome,
                            snapshot.getFileName().toString(), scope);
            boolean stale = checkpoint.statsStale();
            boolean cleanupPending = snapshotResult.retentionPending();
            try {
                pruneUnpairedCheckpoints(save, checkpointHome);
            } catch (IOException cleanupFailure) {
                cleanupPending = true;
            }
            return new CreateResult(snapshot, !stale, stale,
                    cleanupPending, stale ? "stats_stale"
                            : cleanupPending ? "checkpoint_cleanup_pending"
                            : "ok",
                    checkpoint.entries().size());
        } catch (IOException failure) {
            return new CreateResult(snapshot, false, true,
                    snapshotResult.retentionPending(),
                    safeReason(failure), 0);
        }
    }

    public static RestoreResult restore(Path save, String stamp, Path vault,
            Path checkpointHome) throws IOException {
        return restore(save, stamp, vault, checkpointHome,
                ManagerStatsCheckpointService.NO_FAILURE);
    }

    static RestoreResult restore(Path save, String stamp, Path vault,
            Path checkpointHome,
            ManagerStatsCheckpointService.FailureInjector injector)
            throws IOException {
        synchronized (MUTEX) {
            try (PairLock operation = acquirePairLock(checkpointHome)) {
                operation.requireHeld();
                return restoreLocked(save, stamp, vault, checkpointHome,
                        injector);
            }
        }
    }

    private static RestoreResult restoreLocked(Path save, String stamp,
            Path vault, Path checkpointHome,
            ManagerStatsCheckpointService.FailureInjector injector)
            throws IOException {
        requireStamp(stamp);
        Objects.requireNonNull(injector, "injector");
        Path snapshot = ManagerBackupService.resolveSnapshot(save, stamp);
        ManagerWorldIdentityService.Identity snapshotIdentity =
                ManagerWorldIdentityService.read(snapshot);
        Path checkpoint = checkpointHome.resolve(stamp).toAbsolutePath()
                .normalize();
        Path journal = journalPath(checkpointHome, stamp);
        recoverIfNeededLocked(save, vault, checkpointHome, stamp);

        if (snapshotIdentity == null || !Files.exists(checkpoint,
                LinkOption.NOFOLLOW_LINKS)) {
            return restoreStale(save, stamp, snapshotIdentity);
        }

        ManagerStatsCheckpointService.Checkpoint target =
                ManagerStatsCheckpointService.read(checkpoint);
        requireIdentity(snapshotIdentity, target.scope());
        if (target.statsStale()) {
            return restoreStale(save, stamp, snapshotIdentity);
        }

        Path safetyHome = safetyHome(checkpointHome, stamp);
        discardTree(safetyHome);
        Files.createDirectories(safetyHome);
        ManagerStatsCheckpointService.Checkpoint statsSafety =
                ManagerStatsCheckpointService.create(vault, safetyHome, stamp,
                        target.scope());
        if (statsSafety.statsStale()) {
            discardTree(safetyHome);
            return new RestoreResult(false, false, true, false, "",
                    "stats_stale");
        }

        final Path[] worldSafety = {null};
        try {
            ManagerBackupService.restore(save, stamp, safety -> {
                        worldSafety[0] = safety;
                        writeJournal(journal, PHASE_PREPARED,
                                safety.getFileName().toString(), target.scope());
                    });
            if (worldSafety[0] == null) {
                throw new IOException("paired_world_safety_missing");
            }
            writeJournal(journal, PHASE_WORLD,
                    worldSafety[0].getFileName().toString(), target.scope());
        } catch (IOException failure) {
            if (failure.getMessage() == null || !failure.getMessage().contains(
                    "restore_rollback_failed")) {
                Files.deleteIfExists(journal);
                discardTree(safetyHome);
            }
            throw failure;
        }

        try {
            ManagerStatsCheckpointService.RestoreResult stats =
                    ManagerStatsCheckpointService.restore(vault, checkpoint,
                            target.scope(), injector);
            if (!stats.committed()) {
                RestoreResult recovered = recoverIfNeededLocked(save, vault,
                        checkpointHome, stamp);
                return new RestoreResult(false, false, stats.statsStale(), true,
                        recovered.safetyStamp(), stats.reason());
            }
            ManagerStatsPairStateService.mark(save,
                    ManagerStatsPairStateService.PAIRED, stamp);
            writeJournal(journal, PHASE_COMMITTED,
                    worldSafety[0].getFileName().toString(), target.scope());
            cleanupCommitted(journal, safetyHome);
            return new RestoreResult(true, true, false, false,
                    worldSafety[0].getFileName().toString(), stats.reason());
        } catch (IOException failure) {
            try {
                RestoreResult recovered = recoverIfNeededLocked(save, vault,
                        checkpointHome, stamp);
                return new RestoreResult(false, false, false, true,
                        recovered.safetyStamp(), "rolled_back:"
                                + safeReason(failure));
            } catch (IOException recoveryFailure) {
                failure.addSuppressed(recoveryFailure);
                throw new IOException("paired_restore_rollback_failed", failure);
            }
        }
    }

    private static RestoreResult restoreStale(Path save, String stamp,
            ManagerWorldIdentityService.Identity snapshotIdentity)
            throws IOException {
        Path safety = ManagerBackupService.restore(save, stamp);
        try {
            if (snapshotIdentity == null) {
                ManagerStatsPairStateService.markLegacyStale(save, stamp);
            } else {
                ManagerStatsPairStateService.mark(save,
                        ManagerStatsPairStateService.STALE, stamp);
            }
            return new RestoreResult(true, false, true, false,
                    safety.getFileName().toString(), "stats_stale");
        } catch (IOException failure) {
            try {
                ManagerBackupService.restore(save,
                        safety.getFileName().toString());
            } catch (IOException rollbackFailure) {
                failure.addSuppressed(rollbackFailure);
                throw new IOException("paired_stale_state_rollback_failed",
                        failure);
            }
            throw new IOException("paired_stale_state_write_failed", failure);
        }
    }

    static RestoreResult recoverIfNeeded(Path save, Path vault,
            Path checkpointHome, String stamp) throws IOException {
        synchronized (MUTEX) {
            try (PairLock operation = acquirePairLock(checkpointHome)) {
                operation.requireHeld();
                return recoverIfNeededLocked(save, vault, checkpointHome,
                        stamp);
            }
        }
    }

    private static RestoreResult recoverIfNeededLocked(Path save, Path vault,
            Path checkpointHome, String stamp) throws IOException {
        Path journal = journalPath(checkpointHome, stamp);
        if (!Files.exists(journal, LinkOption.NOFOLLOW_LINKS)) {
            Path orphan = safetyHome(checkpointHome, stamp);
            if (Files.exists(orphan, LinkOption.NOFOLLOW_LINKS)) {
                discardTree(orphan);
            }
            return new RestoreResult(false, false, false, false, "", "clean");
        }
        Journal state = readJournal(journal);
        Path safetyHome = safetyHome(checkpointHome, stamp);
        if (PHASE_COMMITTED.equals(state.phase())) {
            cleanupCommitted(journal, safetyHome);
            return new RestoreResult(true, true, false, false,
                    state.worldSafetyStamp(), "cleanup_recovered");
        }
        Path statsSafety = safetyHome.resolve(stamp);
        Path worldSafety = ManagerBackupService.resolveSnapshot(save, state.worldSafetyStamp());
        ManagerBackupService.requireRestorableSnapshot(worldSafety);
        ManagerWorldIdentityService.Identity current = ManagerWorldIdentityService.read(save);
        ManagerWorldIdentityService.Identity previous = ManagerWorldIdentityService.read(worldSafety);
        boolean targetIdentity = current != null && current.worldId().equals(state.scope().worldId())
                && current.branchId().equals(state.scope().branchId());
        boolean previousIdentity = current != null && previous != null
                && current.worldId().equals(previous.worldId()) && current.branchId().equals(previous.branchId());
        if (!targetIdentity && !previousIdentity) throw new IOException("paired_recovery_live_identity_changed");
        ManagerStatsCheckpointService.recoverInterruptedRestore(vault.toAbsolutePath().normalize(),
                checkpointHome.resolve(stamp + ".restore.partial").toAbsolutePath().normalize());
        ManagerStatsCheckpointService.RestoreResult stats =
                ManagerStatsCheckpointService.restore(vault, statsSafety,
                        state.scope());
        if (!stats.committed()) {
            throw new IOException("paired_stats_safety_restore_failed:"
                    + stats.reason());
        }
        ManagerBackupService.restore(save, state.worldSafetyStamp());
        Files.deleteIfExists(journal);
        discardTree(safetyHome);
        return new RestoreResult(false, false, false, true,
                state.worldSafetyStamp(), "recovered_previous_pair");
    }

    private static void requireIdentity(
            ManagerWorldIdentityService.Identity identity,
            ManagerStatsCheckpointService.Scope scope) throws IOException {
        if (identity == null || !identity.worldId().equals(scope.worldId())
                || !identity.branchId().equals(scope.branchId())) {
            throw new IOException("paired_identity_mismatch");
        }
    }

    private static Path journalPath(Path checkpointHome, String stamp)
            throws IOException {
        requireStamp(stamp);
        Path home = checkpointHome.toAbsolutePath().normalize();
        Path journal = home.resolve(stamp + JOURNAL_SUFFIX).normalize();
        if (!journal.startsWith(home)) {
            throw new IOException("paired_journal_escape");
        }
        return journal;
    }

    private static Path safetyHome(Path checkpointHome, String stamp)
            throws IOException {
        requireStamp(stamp);
        Path home = checkpointHome.toAbsolutePath().normalize();
        Path safety = home.resolve(SAFETY_HOME).resolve(stamp).normalize();
        if (!safety.startsWith(home.resolve(SAFETY_HOME).normalize())) {
            throw new IOException("paired_safety_escape");
        }
        return safety;
    }

    private static void writeJournal(Path journal, String phase,
            String worldSafetyStamp,
            ManagerStatsCheckpointService.Scope scope) throws IOException {
        requireStamp(worldSafetyStamp);
        List<String> characters = new ArrayList<>(scope.characterIds());
        Collections.sort(characters);
        String text = "schema=1\nphase=" + phase + "\nworldSafety="
                + worldSafetyStamp + "\nworldId=" + scope.worldId()
                + "\nbranchId=" + scope.branchId() + "\nallCharacters="
                + scope.allCharacters() + "\ncharacterIds="
                + String.join(",", characters) + "\n";
        writeAtomic(journal, text.getBytes(StandardCharsets.UTF_8));
    }

    private static Journal readJournal(Path journal) throws IOException {
        if (!Files.isRegularFile(journal, LinkOption.NOFOLLOW_LINKS)
                || Files.size(journal) > MAX_JOURNAL_BYTES) {
            throw new IOException("paired_journal_invalid");
        }
        Map<String, String> values = new LinkedHashMap<>();
        for (String line : Files.readString(journal, StandardCharsets.UTF_8)
                .split("\\R")) {
            if (line.isBlank()) {
                continue;
            }
            int separator = line.indexOf('=');
            if (separator < 1 || values.put(line.substring(0, separator),
                    line.substring(separator + 1)) != null) {
                throw new IOException("paired_journal_invalid");
            }
        }
        if (!"1".equals(values.get("schema"))) {
            throw new IOException("paired_journal_invalid");
        }
        String phase = values.get("phase");
        if (!PHASE_PREPARED.equals(phase) && !PHASE_WORLD.equals(phase)
                && !PHASE_COMMITTED.equals(phase)) {
            throw new IOException("paired_journal_invalid");
        }
        String safety = values.get("worldSafety");
        requireStamp(safety);
        String world = values.get("worldId");
        String branch = values.get("branchId");
        if (world == null || !ID.matcher(world).matches() || branch == null
                || !ID.matcher(branch).matches()) {
            throw new IOException("paired_journal_invalid");
        }
        Set<String> characters = values.getOrDefault("characterIds", "")
                .isBlank() ? Set.of() : Set.of(values.get("characterIds")
                        .split(","));
        boolean all = Boolean.parseBoolean(values.getOrDefault(
                "allCharacters", "false"));
        final ManagerStatsCheckpointService.Scope scope;
        try {
            scope = new ManagerStatsCheckpointService.Scope(world, branch,
                    characters, all);
        } catch (IllegalArgumentException failure) {
            throw new IOException("paired_journal_invalid", failure);
        }
        return new Journal(phase, safety, scope);
    }

    private static void cleanupCommitted(Path journal, Path safetyHome)
            throws IOException {
        Files.deleteIfExists(journal);
        discardTree(safetyHome);
    }

    private static void pruneUnpairedCheckpoints(Path save,
            Path checkpointHome) throws IOException {
        if (!Files.isDirectory(checkpointHome, LinkOption.NOFOLLOW_LINKS)) {
            return;
        }
        Set<String> retained = new java.util.LinkedHashSet<>();
        for (Path snapshot : ManagerBackupService.listSnapshotsForSave(save)) {
            retained.add(snapshot.getFileName().toString());
        }
        try (var children = Files.list(checkpointHome)) {
            for (Path child : (Iterable<Path>) children::iterator) {
                String name = child.getFileName().toString();
                if (!STAMP.matcher(name).matches()) {
                    continue;
                }
                BasicFileAttributes attrs = Files.readAttributes(child,
                        BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
                if (!attrs.isDirectory() || attrs.isSymbolicLink()
                        || attrs.isOther()) {
                    throw new IOException("paired_checkpoint_cleanup_refused");
                }
                if (!retained.contains(name)) {
                    discardTree(child);
                }
            }
        }
    }

    private static void writeAtomic(Path target, byte[] bytes)
            throws IOException {
        Files.createDirectories(target.getParent());
        Path temporary = Files.createTempFile(target.getParent(),
                ".smb-paired-", ".writing");
        try {
            Files.write(temporary, bytes, StandardOpenOption.TRUNCATE_EXISTING,
                    StandardOpenOption.WRITE);
            try (FileChannel channel = FileChannel.open(temporary,
                    StandardOpenOption.WRITE)) {
                channel.force(true);
            }
            try {
                Files.move(temporary, target, StandardCopyOption.ATOMIC_MOVE,
                        StandardCopyOption.REPLACE_EXISTING);
            } catch (AtomicMoveNotSupportedException failure) {
                throw new IOException("paired_atomic_move_unsupported", failure);
            }
        } finally {
            Files.deleteIfExists(temporary);
        }
    }

    private static void discardTree(Path root) throws IOException {
        if (root == null || !Files.exists(root, LinkOption.NOFOLLOW_LINKS)) {
            return;
        }
        BasicFileAttributes rootAttrs = Files.readAttributes(root,
                BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
        if (!rootAttrs.isDirectory() || rootAttrs.isSymbolicLink()
                || rootAttrs.isOther()) {
            throw new IOException("paired_cleanup_reparse_refused");
        }
        Files.walkFileTree(root, new SimpleFileVisitor<Path>() {
            @Override
            public FileVisitResult preVisitDirectory(Path directory,
                    BasicFileAttributes attrs) throws IOException {
                if (attrs.isSymbolicLink() || attrs.isOther()) {
                    throw new IOException("paired_cleanup_reparse_refused");
                }
                return FileVisitResult.CONTINUE;
            }

            @Override
            public FileVisitResult visitFile(Path file,
                    BasicFileAttributes attrs) throws IOException {
                if (attrs.isSymbolicLink() || attrs.isOther()) {
                    throw new IOException("paired_cleanup_reparse_refused");
                }
                Files.delete(file);
                return FileVisitResult.CONTINUE;
            }

            @Override
            public FileVisitResult postVisitDirectory(Path directory,
                    IOException failure) throws IOException {
                if (failure != null) {
                    throw failure;
                }
                Files.delete(directory);
                return FileVisitResult.CONTINUE;
            }
        });
    }

    private static void requireStamp(String stamp) throws IOException {
        if (stamp == null || !STAMP.matcher(stamp).matches()) {
            throw new IOException("paired_stamp_invalid");
        }
    }

    private static PairLock acquirePairLock(Path checkpointHome)
            throws IOException {
        if (checkpointHome == null) {
            throw new IOException("paired_lock_home_missing");
        }
        Path home = checkpointHome.toAbsolutePath().normalize();
        Files.createDirectories(home);
        BasicFileAttributes homeAttrs = Files.readAttributes(home,
                BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
        if (!homeAttrs.isDirectory() || homeAttrs.isSymbolicLink()
                || homeAttrs.isOther()) {
            throw new IOException("paired_lock_home_invalid");
        }
        Path lockPath = home.resolve(LOCK_FILE);
        if (Files.exists(lockPath, LinkOption.NOFOLLOW_LINKS)) {
            BasicFileAttributes attrs = Files.readAttributes(lockPath,
                    BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
            if (!attrs.isRegularFile() || attrs.isSymbolicLink()
                    || attrs.isOther()) {
                throw new IOException("paired_lock_invalid");
            }
        }
        FileChannel channel = FileChannel.open(lockPath,
                StandardOpenOption.CREATE, StandardOpenOption.WRITE,
                LinkOption.NOFOLLOW_LINKS);
        try {
            FileLock lock = channel.tryLock();
            if (lock == null) {
                channel.close();
                throw new IOException("paired_operation_busy");
            }
            return new PairLock(channel, lock);
        } catch (OverlappingFileLockException failure) {
            channel.close();
            throw new IOException("paired_operation_busy", failure);
        } catch (IOException | RuntimeException failure) {
            channel.close();
            throw failure;
        }
    }

    private static String safeReason(Throwable failure) {
        String reason = failure == null ? null : failure.getMessage();
        return reason == null || reason.isBlank() ? "unknown" : reason
                .replace('|', '/').replace('\r', ' ').replace('\n', ' ');
    }

    private record Journal(String phase, String worldSafetyStamp,
                           ManagerStatsCheckpointService.Scope scope) {
    }

    private record PairLock(FileChannel channel, FileLock lock)
            implements AutoCloseable {
        void requireHeld() throws IOException {
            if (!channel.isOpen() || !lock.isValid()) {
                throw new IOException("paired_lock_lost");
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
