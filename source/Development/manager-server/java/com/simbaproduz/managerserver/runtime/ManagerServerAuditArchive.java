package com.simbaproduz.managerserver.runtime;

import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.channels.FileChannel;
import java.nio.channels.FileLock;
import java.nio.channels.OverlappingFileLockException;
import java.nio.file.DirectoryStream;
import java.nio.file.FileAlreadyExistsException;
import java.nio.file.LinkOption;
import java.nio.file.NoSuchFileException;
import java.nio.file.Path;
import java.nio.file.Files;
import java.nio.file.StandardOpenOption;
import java.nio.file.attribute.BasicFileAttributes;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.TreeMap;
import java.util.concurrent.ThreadLocalRandom;
import java.util.concurrent.locks.ReentrantLock;
import java.util.regex.Pattern;
import org.json.JSONException;
import org.json.JSONObject;
import zombie.Lua.LuaManager;

public final class ManagerServerAuditArchive {
    private static final String MANAGER_DIRECTORY = "SMB_ManagerServer";
    private static final String AUDIT_DIRECTORY = "Audit";
    private static final String ARCHIVE_DIRECTORY = "AuditArchives";
    private static final String RESTORE_DIRECTORY = "AuditRestoreDrills";
    private static final String RESTORED_ARCHIVE_DIRECTORY = "archive";
    private static final String RESTORE_RECEIPT = "restore-receipt.json";
    private static final String LOCK_FILE = ".audit-archive.lock";
    private static final String PAYLOAD_PREFIX = ".payload-";
    private static final String COMMIT_PREFIX = ".commit-";
    private static final String COMMIT_SUFFIX = ".json";
    private static final String ARCHIVE_COMMIT_SCHEMA =
            "smb-manager-server-audit-archive-commit-v1";
    private static final String RESTORE_COMMIT_SCHEMA =
            "smb-manager-server-audit-restore-commit-v1";
    private static final String RESTORE_SCHEMA =
            "smb-manager-server-audit-restore-receipt-v1";
    private static final Pattern ARCHIVE_ID = Pattern.compile(
            "A[0-9]{13}-[0-9A-F]{16}");
    private static final Pattern RESTORE_ID = Pattern.compile(
            "R[0-9]{13}-[0-9A-F]{16}");
    private static final Pattern LEDGER_V1 = Pattern.compile(
            "ledger-day[0-9]+-session[A-Za-z0-9_]+-part[1-9][0-9]*\\.json");
    private static final Pattern LEDGER_V2 = Pattern.compile(
            "ledger-v2-day[0-9]+-session[A-Za-z0-9_]+-part[1-9][0-9]*\\.json");
    private static final Pattern DELIVERY_V2 = Pattern.compile(
            "delivery-v2-day[0-9]+-session[A-Za-z0-9_]+-part[1-9][0-9]*\\.json");
    private static final Set<String> IGNORED_AUDIT_FILES = Set.of(
            "bridge-events.json", "manifest.json", "outbox-session.json",
            "outbox-session.tmp", "health.json");
    private static final ReentrantLock LOCK = new ReentrantLock();

    private ManagerServerAuditArchive() {
    }

    public static String smbCreate() {
        long now = System.currentTimeMillis();
        String archiveId = smbGenerateId('A', now);
        Path root = smbLuaRoot();
        if (root == null) {
            return smbError("create", "archive_root_unavailable");
        }
        return smbCreateAt(root, archiveId, now);
    }

    public static String smbVerify(String archiveId) {
        Path root = smbLuaRoot();
        if (root == null) {
            return smbError("verify", "archive_root_unavailable");
        }
        return smbVerifyAt(root, archiveId);
    }

    public static String smbRestore(String archiveId) {
        if (!smbValidArchiveId(archiveId)) {
            return smbError("restore", "archive_id_invalid");
        }
        long now = System.currentTimeMillis();
        String restoreId = smbGenerateId('R', now);
        Path root = smbLuaRoot();
        if (root == null) {
            return smbError("restore", "archive_root_unavailable");
        }
        return smbRestoreAt(root, archiveId, restoreId, now);
    }

    static String smbCreateAt(Path root, String archiveId) {
        return smbCreateAt(root, archiveId, smbTimestamp(archiveId));
    }

    static String smbCreateAt(Path root, String archiveId,
            long createdAtUtc) {
        return smbCreateAt(root, archiveId, createdAtUtc,
                ManagerServerAuditArchive::smbNoop);
    }

    static String smbCreateAt(Path root, String archiveId,
            long createdAtUtc, SmbCopyObserver observer) {
        if (observer == null) {
            return smbError("create", "archive_observer_invalid");
        }
        if (!LOCK.tryLock()) {
            return smbError("create", "archive_busy");
        }
        try {
            return smbCreateLocked(root, archiveId, createdAtUtc, observer);
        } finally {
            LOCK.unlock();
        }
    }

    static String smbVerifyAt(Path root, String archiveId) {
        if (!LOCK.tryLock()) {
            return smbError("verify", "archive_busy");
        }
        try {
            return smbVerifyLocked(root, archiveId);
        } finally {
            LOCK.unlock();
        }
    }

    static String smbRestoreAt(Path root, String archiveId,
            String restoreId) {
        return smbRestoreAt(root, archiveId, restoreId,
                smbTimestamp(restoreId));
    }

    static String smbRestoreAt(Path root, String archiveId,
            String restoreId, long restoredAtUtc) {
        if (!LOCK.tryLock()) {
            return smbError("restore", "archive_busy");
        }
        try {
            return smbRestoreLocked(root, archiveId, restoreId,
                    restoredAtUtc);
        } finally {
            LOCK.unlock();
        }
    }

    private static String smbCreateLocked(Path root, String archiveId,
            long createdAtUtc, SmbCopyObserver observer) {
        if (!smbValidArchiveId(archiveId)) {
            return smbError("create", "archive_id_invalid");
        }
        if (createdAtUtc < 0L) {
            return smbError("create", "archive_time_invalid");
        }
        try {
            SmbBase base = smbBase(root);
            Path audit = smbExistingDirectory(base.manager(),
                    AUDIT_DIRECTORY, "archive_audit_root_invalid");
            Path archives = smbEnsureDirectory(base.manager(),
                    ARCHIVE_DIRECTORY, "archive_store_invalid");
            try (SmbOperationLock operation = smbAcquireLock(archives)) {
                operation.smbRequireHeld();
                Set<String> initialNames = smbInventoryNames(audit);
                ManagerServerAuditArchiveVerifier.Marker marker =
                        ManagerServerAuditArchiveVerifier.smbReadMarker(audit);
                SmbSource source = smbReadSource(audit, marker);
                if (!initialNames.equals(source.eligibleNames())) {
                    throw new IOException("archive_source_changed");
                }
                ManagerServerAuditArchiveVerifier.ArchiveManifest manifest =
                        ManagerServerAuditArchiveVerifier.smbBuildManifest(
                                archiveId, createdAtUtc, marker,
                                source.payload());
                Path target = smbChild(archives, archiveId + COMMIT_SUFFIX,
                        "archive_target_invalid");
                Path backing = smbChild(archives, COMMIT_PREFIX + archiveId,
                        "archive_commit_backing_invalid");
                Path staging = smbChild(archives, PAYLOAD_PREFIX + archiveId,
                        "archive_payload_invalid");
                smbRequireAbsent(target, "archive_already_exists");
                smbRequireAbsent(backing, "archive_commit_backing_exists");
                smbRequireAbsent(staging, "archive_payload_exists");
                smbCreateDirectory(staging, "archive_payload_create_failed");
                smbWriteArchive(staging, source.payload(), manifest);
                ManagerServerAuditArchiveVerifier.ArchiveManifest staged =
                        ManagerServerAuditArchiveVerifier.smbVerifyArchive(
                                staging, archiveId);
                smbRequireSameManifest(manifest, staged,
                        "archive_staging_readback_mismatch");
                observer.smbAfterCopy();
                ManagerServerAuditArchiveVerifier.Marker observedMarker =
                        ManagerServerAuditArchiveVerifier.smbReadMarker(audit);
                SmbSource observedSource = smbReadSource(audit,
                        observedMarker);
                if (!MessageDigest.isEqual(marker.bytes(),
                        observedMarker.bytes())
                        || !initialNames.equals(
                                observedSource.eligibleNames())
                        || !smbSameFiles(source.payload(),
                                observedSource.payload())) {
                    throw new IOException("archive_source_changed");
                }
                operation.smbRequireHeld();
                byte[] commit = smbArchiveCommit(manifest,
                        staging.getFileName().toString());
                smbPublish(backing, target, commit, "archive_commit");
                ManagerServerAuditArchiveVerifier.ArchiveManifest committed =
                        smbOpenArchive(archives, archiveId).manifest();
                smbRequireSameManifest(manifest, committed,
                        "archive_commit_readback_mismatch");
                return smbSuccess("create", committed, null);
            }
        } catch (IOException failure) {
            return smbError("create", smbReason(failure,
                    "archive_create_failed"));
        } catch (RuntimeException | LinkageError failure) {
            return smbError("create", "archive_create_failed");
        }
    }

    private static String smbVerifyLocked(Path root, String archiveId) {
        if (!smbValidArchiveId(archiveId)) {
            return smbError("verify", "archive_id_invalid");
        }
        try {
            SmbBase base = smbBase(root);
            Path archives = smbExistingDirectory(base.manager(),
                    ARCHIVE_DIRECTORY, "archive_store_invalid");
            try (SmbOperationLock operation = smbAcquireLock(archives)) {
                operation.smbRequireHeld();
                ManagerServerAuditArchiveVerifier.ArchiveManifest manifest =
                        smbOpenArchive(archives, archiveId).manifest();
                return smbSuccess("verify", manifest, null);
            }
        } catch (IOException failure) {
            return smbError("verify", smbReason(failure,
                    "archive_verify_failed"));
        } catch (RuntimeException | LinkageError failure) {
            return smbError("verify", "archive_verify_failed");
        }
    }

    private static String smbRestoreLocked(Path root, String archiveId,
            String restoreId, long restoredAtUtc) {
        if (!smbValidArchiveId(archiveId)) {
            return smbError("restore", "archive_id_invalid");
        }
        if (!smbValidRestoreId(restoreId)) {
            return smbError("restore", "restore_id_invalid");
        }
        if (restoredAtUtc < 0L) {
            return smbError("restore", "restore_time_invalid");
        }
        try {
            SmbBase base = smbBase(root);
            Path archives = smbExistingDirectory(base.manager(),
                    ARCHIVE_DIRECTORY, "archive_store_invalid");
            try (SmbOperationLock operation = smbAcquireLock(archives)) {
                operation.smbRequireHeld();
                SmbPublishedArchive published = smbOpenArchive(archives,
                        archiveId);
                Path sourcePath = published.payload();
                ManagerServerAuditArchiveVerifier.ArchiveManifest manifest =
                        published.manifest();
                Map<String, byte[]> source = smbReadArchive(sourcePath);
                Path restores = smbEnsureDirectory(base.manager(),
                        RESTORE_DIRECTORY, "restore_store_invalid");
                Path target = smbChild(restores,
                        restoreId + COMMIT_SUFFIX,
                        "restore_target_invalid");
                Path backing = smbChild(restores,
                        COMMIT_PREFIX + restoreId,
                        "restore_commit_backing_invalid");
                Path staging = smbChild(restores,
                        PAYLOAD_PREFIX + restoreId,
                        "restore_payload_invalid");
                smbRequireAbsent(target, "restore_already_exists");
                smbRequireAbsent(backing, "restore_commit_backing_exists");
                smbRequireAbsent(staging, "restore_payload_exists");
                smbCreateDirectory(staging,
                        "restore_payload_create_failed");
                Path restoredArchive = smbChild(staging,
                        RESTORED_ARCHIVE_DIRECTORY,
                        "restore_archive_path_invalid");
                smbCreateDirectory(restoredArchive,
                        "restore_archive_create_failed");
                smbWriteFiles(restoredArchive, source);
                ManagerServerAuditArchiveVerifier.ArchiveManifest staged =
                        ManagerServerAuditArchiveVerifier.smbVerifyArchive(
                                restoredArchive, archiveId);
                smbRequireSameManifest(manifest, staged,
                        "restore_archive_readback_mismatch");
                ManagerServerAuditArchiveVerifier.ArchiveManifest observed =
                        ManagerServerAuditArchiveVerifier.smbVerifyArchive(
                                sourcePath, archiveId);
                Map<String, byte[]> observedSource = smbReadArchive(sourcePath);
                smbRequireSameManifest(manifest, observed,
                        "restore_source_changed");
                if (!smbSameFiles(source, observedSource)) {
                    throw new IOException("restore_source_changed");
                }
                byte[] receipt = smbRestoreReceipt(manifest, restoreId,
                        restoredAtUtc, source).getBytes(StandardCharsets.UTF_8);
                Path receiptPath = smbChild(staging, RESTORE_RECEIPT,
                        "restore_receipt_path_invalid");
                smbWriteNew(receiptPath, receipt,
                        "restore_receipt_write_failed");
                smbVerifyRestore(staging, archiveId, manifest, receipt);
                operation.smbRequireHeld();
                byte[] commit = smbRestoreCommit(archiveId, restoreId,
                        manifest, staging.getFileName().toString(), receipt);
                smbPublish(backing, target, commit, "restore_commit");
                Path committedPayload = smbOpenRestore(restores, archiveId,
                        restoreId, manifest, receipt);
                smbVerifyRestore(committedPayload, archiveId, manifest,
                        receipt);
                return smbSuccess("restore", manifest, restoreId);
            }
        } catch (IOException failure) {
            return smbError("restore", smbReason(failure,
                    "archive_restore_failed"));
        } catch (RuntimeException | LinkageError failure) {
            return smbError("restore", "archive_restore_failed");
        }
    }

    private static Path smbLuaRoot() {
        try {
            String value = LuaManager.getLuaCacheDir();
            if (value == null || value.isBlank()) {
                return null;
            }
            return Path.of(value);
        } catch (RuntimeException | LinkageError failure) {
            return null;
        }
    }

    private static SmbBase smbBase(Path root) throws IOException {
        if (root == null) {
            throw new IOException("archive_root_unavailable");
        }
        Path normalized = root.toAbsolutePath().normalize();
        if (!smbPlainDirectory(normalized)) {
            throw new IOException("archive_root_invalid");
        }
        Path manager = smbExistingDirectory(normalized, MANAGER_DIRECTORY,
                "archive_manager_root_invalid");
        return new SmbBase(normalized, manager);
    }

    private static Path smbExistingDirectory(Path parent, String name,
            String error) throws IOException {
        Path child = smbChild(parent, name, error);
        if (!smbPlainDirectory(child)) {
            throw new IOException(error);
        }
        smbRequireContained(parent, child, error);
        return child;
    }

    private static Path smbEnsureDirectory(Path parent, String name,
            String error) throws IOException {
        if (!smbPlainDirectory(parent)) {
            throw new IOException(error);
        }
        Path child = smbChild(parent, name, error);
        if (!smbExists(child)) {
            try {
                Files.createDirectory(child);
            } catch (FileAlreadyExistsException failure) {
                throw new IOException(error, failure);
            }
        }
        if (!smbPlainDirectory(child)) {
            throw new IOException(error);
        }
        smbRequireContained(parent, child, error);
        return child;
    }

    private static void smbCreateDirectory(Path directory, String error)
            throws IOException {
        Path parent = directory.getParent();
        if (parent == null || !smbPlainDirectory(parent)) {
            throw new IOException(error);
        }
        try {
            Files.createDirectory(directory);
        } catch (IOException failure) {
            throw new IOException(error, failure);
        }
        if (!smbPlainDirectory(directory)) {
            throw new IOException(error);
        }
        smbRequireContained(parent, directory, error);
    }

    private static Path smbChild(Path parent, String name, String error)
            throws IOException {
        if (parent == null || name == null || name.isEmpty()
                || Path.of(name).getNameCount() != 1) {
            throw new IOException(error);
        }
        Path normalizedParent = parent.toAbsolutePath().normalize();
        Path child = normalizedParent.resolve(name).normalize();
        if (!child.startsWith(normalizedParent)
                || child.getParent() == null
                || !child.getParent().equals(normalizedParent)) {
            throw new IOException(error);
        }
        return child;
    }

    private static SmbSource smbReadSource(Path audit,
            ManagerServerAuditArchiveVerifier.Marker marker)
            throws IOException {
        if (!smbPlainDirectory(audit) || marker == null) {
            throw new IOException("archive_source_invalid");
        }
        String currentLedger = marker.ledgerFile();
        String currentDelivery = currentLedger.replaceFirst(
                "^ledger-v2-", "delivery-v2-");
        boolean currentLedgerObserved = false;
        boolean currentDeliveryObserved = false;
        Map<String, byte[]> payload = new TreeMap<>();
        Set<String> eligibleNames = new HashSet<>();
        int entries = 0;
        try (DirectoryStream<Path> stream = Files.newDirectoryStream(audit)) {
            for (Path entry : stream) {
                entries++;
                if (entries > ManagerServerAuditArchiveVerifier.MAX_FILES
                        + IGNORED_AUDIT_FILES.size() + 3) {
                    throw new IOException("archive_source_entry_limit");
                }
                String name = entry.getFileName().toString();
                if (smbPlainDirectory(entry)) {
                    if (!"exports".equals(name)) {
                        throw new IOException("archive_source_entry_invalid");
                    }
                    continue;
                }
                if (!smbPlainFile(entry)) {
                    throw new IOException("archive_source_entry_invalid");
                }
                if (name.equals(currentLedger)) {
                    currentLedgerObserved = true;
                    eligibleNames.add(name);
                    continue;
                }
                if (name.equals(currentDelivery)) {
                    currentDeliveryObserved = true;
                    eligibleNames.add(name);
                    continue;
                }
                if (smbEligible(name)) {
                    if (payload.size()
                            >= ManagerServerAuditArchiveVerifier.MAX_FILES) {
                        throw new IOException("archive_file_limit");
                    }
                    payload.put(name, smbReadPlainFile(entry,
                            ManagerServerAuditArchiveVerifier.MAX_FILE_BYTES,
                            "archive_source_file_invalid"));
                    eligibleNames.add(name);
                    continue;
                }
                if (!IGNORED_AUDIT_FILES.contains(name)) {
                    throw new IOException("archive_source_entry_invalid");
                }
            }
        }
        if (marker.lastSequence() >= marker.firstSequence()
                && (!currentLedgerObserved || !currentDeliveryObserved)) {
            throw new IOException("archive_current_files_missing");
        }
        return new SmbSource(Map.copyOf(payload), Set.copyOf(eligibleNames));
    }

    private static Set<String> smbInventoryNames(Path audit)
            throws IOException {
        if (!smbPlainDirectory(audit)) {
            throw new IOException("archive_source_invalid");
        }
        Set<String> names = new HashSet<>();
        Set<String> lower = new HashSet<>();
        try (DirectoryStream<Path> stream = Files.newDirectoryStream(audit)) {
            for (Path entry : stream) {
                String name = entry.getFileName().toString();
                if (smbEligible(name)) {
                    if (!smbPlainFile(entry)
                            || !lower.add(name.toLowerCase(Locale.ROOT))) {
                        throw new IOException("archive_source_entry_invalid");
                    }
                    names.add(name);
                } else if (name.startsWith("ledger")
                        || name.startsWith("delivery")) {
                    throw new IOException("archive_source_entry_invalid");
                }
            }
        }
        if (names.size() > ManagerServerAuditArchiveVerifier.MAX_FILES + 2) {
            throw new IOException("archive_source_entry_limit");
        }
        return Set.copyOf(names);
    }

    private static boolean smbEligible(String name) {
        return name != null && (LEDGER_V1.matcher(name).matches()
                || LEDGER_V2.matcher(name).matches()
                || DELIVERY_V2.matcher(name).matches());
    }

    private static void smbWriteArchive(Path directory,
            Map<String, byte[]> payload,
            ManagerServerAuditArchiveVerifier.ArchiveManifest manifest)
            throws IOException {
        smbWriteFiles(directory, payload);
        byte[] manifestBytes =
                ManagerServerAuditArchiveVerifier.smbManifestBytes(manifest);
        Path manifestPath = smbChild(directory,
                ManagerServerAuditArchiveVerifier.MANIFEST_NAME,
                "archive_manifest_path_invalid");
        smbWriteNew(manifestPath, manifestBytes,
                "archive_manifest_write_failed");
    }

    private static void smbWriteFiles(Path directory,
            Map<String, byte[]> files) throws IOException {
        if (!smbPlainDirectory(directory)) {
            throw new IOException("archive_destination_invalid");
        }
        for (Map.Entry<String, byte[]> entry
                : new TreeMap<>(files).entrySet()) {
            Path destination = smbChild(directory, entry.getKey(),
                    "archive_file_path_invalid");
            smbWriteNew(destination, entry.getValue(),
                    "archive_file_write_failed");
        }
    }

    private static void smbWriteNew(Path target, byte[] bytes, String error)
            throws IOException {
        if (target == null || bytes == null || bytes.length == 0
                || target.getParent() == null
                || !smbPlainDirectory(target.getParent())) {
            throw new IOException(error);
        }
        try (FileChannel channel = FileChannel.open(target,
                StandardOpenOption.CREATE_NEW, StandardOpenOption.WRITE,
                LinkOption.NOFOLLOW_LINKS)) {
            ByteBuffer buffer = ByteBuffer.wrap(bytes);
            while (buffer.hasRemaining()) {
                channel.write(buffer);
            }
            channel.force(true);
        } catch (IOException failure) {
            throw new IOException(error, failure);
        }
        byte[] observed = smbReadPlainFile(target, bytes.length, error);
        if (observed.length != bytes.length
                || !MessageDigest.isEqual(bytes, observed)) {
            throw new IOException(error);
        }
    }

    private static Map<String, byte[]> smbReadArchive(Path archive)
            throws IOException {
        if (!smbPlainDirectory(archive)) {
            throw new IOException("archive_directory_invalid");
        }
        Map<String, byte[]> files = new TreeMap<>();
        Set<String> lower = new HashSet<>();
        long total = 0L;
        try (DirectoryStream<Path> stream = Files.newDirectoryStream(archive)) {
            for (Path entry : stream) {
                if (!smbPlainFile(entry)) {
                    throw new IOException("archive_entry_invalid");
                }
                String name = entry.getFileName().toString();
                if (!lower.add(name.toLowerCase(Locale.ROOT))
                        || files.size()
                        >= ManagerServerAuditArchiveVerifier.MAX_FILES + 1) {
                    throw new IOException("archive_entry_invalid");
                }
                long limit = name.equals(
                        ManagerServerAuditArchiveVerifier.MANIFEST_NAME)
                        ? ManagerServerAuditArchiveVerifier.MAX_MANIFEST_BYTES
                        : ManagerServerAuditArchiveVerifier.MAX_FILE_BYTES;
                byte[] bytes = smbReadPlainFile(entry, limit,
                        "archive_file_invalid");
                if (total > ManagerServerAuditArchiveVerifier.MAX_TOTAL_BYTES
                        + ManagerServerAuditArchiveVerifier.MAX_MANIFEST_BYTES
                        - bytes.length) {
                    throw new IOException("archive_size_limit");
                }
                total += bytes.length;
                files.put(name, bytes);
            }
        }
        return Map.copyOf(files);
    }

    private static byte[] smbReadPlainFile(Path file, long maximum,
            String error) throws IOException {
        if (!smbPlainFile(file)) {
            throw new IOException(error);
        }
        Path parent = file.getParent();
        if (parent == null) {
            throw new IOException(error);
        }
        smbRequireContained(parent, file, error);
        long size = Files.size(file);
        if (size <= 0L || size > maximum || size > Integer.MAX_VALUE) {
            throw new IOException(error);
        }
        ByteBuffer buffer = ByteBuffer.allocate((int) size);
        try (FileChannel channel = FileChannel.open(file,
                StandardOpenOption.READ, LinkOption.NOFOLLOW_LINKS)) {
            while (buffer.hasRemaining()) {
                int read = channel.read(buffer);
                if (read < 0) {
                    throw new IOException(error);
                }
            }
            if (channel.read(ByteBuffer.allocate(1)) >= 0
                    || channel.size() != size) {
                throw new IOException(error);
            }
        } catch (IOException failure) {
            throw new IOException(error, failure);
        }
        return buffer.array();
    }

    private static void smbVerifyRestore(Path root, String archiveId,
            ManagerServerAuditArchiveVerifier.ArchiveManifest expected,
            byte[] receipt) throws IOException {
        if (!smbPlainDirectory(root)) {
            throw new IOException("restore_directory_invalid");
        }
        Path archive = smbChild(root, RESTORED_ARCHIVE_DIRECTORY,
                "restore_archive_path_invalid");
        Path receiptPath = smbChild(root, RESTORE_RECEIPT,
                "restore_receipt_path_invalid");
        List<String> entries = new ArrayList<>();
        try (DirectoryStream<Path> stream = Files.newDirectoryStream(root)) {
            for (Path entry : stream) {
                String name = entry.getFileName().toString();
                if (RESTORED_ARCHIVE_DIRECTORY.equals(name)) {
                    if (!smbPlainDirectory(entry)) {
                        throw new IOException("restore_entry_invalid");
                    }
                } else if (RESTORE_RECEIPT.equals(name)) {
                    if (!smbPlainFile(entry)) {
                        throw new IOException("restore_entry_invalid");
                    }
                } else {
                    throw new IOException("restore_entry_invalid");
                }
                entries.add(name);
            }
        }
        if (!new HashSet<>(entries).equals(Set.of(
                RESTORED_ARCHIVE_DIRECTORY, RESTORE_RECEIPT))) {
            throw new IOException("restore_entry_invalid");
        }
        ManagerServerAuditArchiveVerifier.ArchiveManifest observed =
                ManagerServerAuditArchiveVerifier.smbVerifyArchive(
                        archive, archiveId);
        smbRequireSameManifest(expected, observed,
                "restore_archive_readback_mismatch");
        byte[] observedReceipt = smbReadPlainFile(receiptPath,
                16_384L, "restore_receipt_readback_mismatch");
        if (!MessageDigest.isEqual(receipt, observedReceipt)) {
            throw new IOException("restore_receipt_readback_mismatch");
        }
    }

    private static void smbRequireSameManifest(
            ManagerServerAuditArchiveVerifier.ArchiveManifest expected,
            ManagerServerAuditArchiveVerifier.ArchiveManifest observed,
            String error) throws IOException {
        if (expected == null || observed == null
                || !expected.manifestHash().equals(observed.manifestHash())
                || !MessageDigest.isEqual(
                        ManagerServerAuditArchiveVerifier.smbManifestBytes(
                                expected),
                        ManagerServerAuditArchiveVerifier.smbManifestBytes(
                                observed))) {
            throw new IOException(error);
        }
    }

    private static byte[] smbArchiveCommit(
            ManagerServerAuditArchiveVerifier.ArchiveManifest manifest,
            String payloadDirectory) throws IOException {
        Map<String, Object> value = new TreeMap<>();
        value.put("archiveId", manifest.archiveId());
        value.put("manifestHash", manifest.manifestHash());
        value.put("payloadDirectory", payloadDirectory);
        value.put("schema", ARCHIVE_COMMIT_SCHEMA);
        value.put("status", "committed");
        String unsigned = ManagerServerAuditArchiveVerifier.smbCanonical(
                value);
        value.put("commitHash",
                ManagerServerAuditArchiveVerifier.smbSha256(
                        ("archive_commit_v1|" + unsigned).getBytes(
                                StandardCharsets.UTF_8)));
        return (ManagerServerAuditArchiveVerifier.smbCanonical(value) + "\n")
                .getBytes(StandardCharsets.UTF_8);
    }

    private static byte[] smbRestoreCommit(String archiveId,
            String restoreId,
            ManagerServerAuditArchiveVerifier.ArchiveManifest manifest,
            String payloadDirectory, byte[] receipt) throws IOException {
        Map<String, Object> value = new TreeMap<>();
        value.put("archiveId", archiveId);
        value.put("archiveManifestHash", manifest.manifestHash());
        value.put("payloadDirectory", payloadDirectory);
        value.put("receiptSha256",
                ManagerServerAuditArchiveVerifier.smbSha256(receipt));
        value.put("restoreId", restoreId);
        value.put("schema", RESTORE_COMMIT_SCHEMA);
        value.put("status", "committed");
        String unsigned = ManagerServerAuditArchiveVerifier.smbCanonical(
                value);
        value.put("commitHash",
                ManagerServerAuditArchiveVerifier.smbSha256(
                        ("restore_commit_v1|" + unsigned).getBytes(
                                StandardCharsets.UTF_8)));
        return (ManagerServerAuditArchiveVerifier.smbCanonical(value) + "\n")
                .getBytes(StandardCharsets.UTF_8);
    }

    private static void smbPublish(Path backing, Path target, byte[] content,
            String error) throws IOException {
        smbPublishAt(backing, target, content, error,
                ManagerServerAuditArchive::smbNoop);
    }

    static void smbPublishAt(Path backing, Path target, byte[] content,
            String error, SmbPublishObserver observer) throws IOException {
        if (backing == null || target == null
                || backing.getParent() == null || target.getParent() == null
                || !backing.getParent().equals(target.getParent())
                || !smbPlainDirectory(backing.getParent())
                || observer == null) {
            throw new IOException(error + "_path_invalid");
        }
        smbRequireAbsent(backing, error + "_backing_exists");
        smbRequireAbsent(target, error + "_target_exists");
        smbWriteNew(backing, content, error + "_backing_write_failed");
        observer.smbBeforePublish();
        try {
            Files.createLink(target, backing);
        } catch (FileAlreadyExistsException failure) {
            throw new IOException(error + "_target_exists", failure);
        } catch (UnsupportedOperationException failure) {
            throw new IOException(error + "_hardlink_unsupported", failure);
        } catch (IOException failure) {
            throw new IOException(error + "_publish_failed", failure);
        }
        byte[] observed = smbReadPlainFile(target, content.length,
                error + "_readback_failed");
        if (!MessageDigest.isEqual(content, observed)
                || !Files.isSameFile(backing, target)) {
            throw new IOException(error + "_readback_mismatch");
        }
    }

    private static SmbPublishedArchive smbOpenArchive(Path archives,
            String archiveId) throws IOException {
        Path target = smbChild(archives, archiveId + COMMIT_SUFFIX,
                "archive_target_invalid");
        Path backing = smbChild(archives, COMMIT_PREFIX + archiveId,
                "archive_commit_backing_invalid");
        byte[] targetBytes = smbReadPlainFile(target, 4_096L,
                "archive_commit_invalid");
        byte[] backingBytes = smbReadPlainFile(backing, 4_096L,
                "archive_commit_invalid");
        if (!MessageDigest.isEqual(targetBytes, backingBytes)
                || !Files.isSameFile(target, backing)) {
            throw new IOException("archive_commit_link_invalid");
        }
        JSONObject commit = smbCommit(targetBytes, ARCHIVE_COMMIT_SCHEMA,
                "archive_commit_v1", Set.of("archiveId", "commitHash",
                        "manifestHash", "payloadDirectory", "schema",
                        "status"));
        String payloadName = smbJsonStringValue(commit, "payloadDirectory");
        String manifestHash = smbJsonStringValue(commit, "manifestHash");
        if (!archiveId.equals(smbJsonStringValue(commit, "archiveId"))
                || !(PAYLOAD_PREFIX + archiveId).equals(payloadName)
                || !"committed".equals(smbJsonStringValue(commit, "status"))
                || !manifestHash.matches("[0-9A-F]{64}")) {
            throw new IOException("archive_commit_envelope");
        }
        Path payload = smbExistingDirectory(archives, payloadName,
                "archive_payload_invalid");
        ManagerServerAuditArchiveVerifier.ArchiveManifest manifest =
                ManagerServerAuditArchiveVerifier.smbVerifyArchive(payload,
                        archiveId);
        if (!manifest.manifestHash().equals(manifestHash)) {
            throw new IOException("archive_commit_manifest_mismatch");
        }
        return new SmbPublishedArchive(payload, manifest);
    }

    private static Path smbOpenRestore(Path restores, String archiveId,
            String restoreId,
            ManagerServerAuditArchiveVerifier.ArchiveManifest manifest,
            byte[] receipt) throws IOException {
        Path target = smbChild(restores, restoreId + COMMIT_SUFFIX,
                "restore_target_invalid");
        Path backing = smbChild(restores, COMMIT_PREFIX + restoreId,
                "restore_commit_backing_invalid");
        byte[] targetBytes = smbReadPlainFile(target, 4_096L,
                "restore_commit_invalid");
        byte[] backingBytes = smbReadPlainFile(backing, 4_096L,
                "restore_commit_invalid");
        if (!MessageDigest.isEqual(targetBytes, backingBytes)
                || !Files.isSameFile(target, backing)) {
            throw new IOException("restore_commit_link_invalid");
        }
        JSONObject commit = smbCommit(targetBytes, RESTORE_COMMIT_SCHEMA,
                "restore_commit_v1", Set.of("archiveId",
                        "archiveManifestHash", "commitHash",
                        "payloadDirectory", "receiptSha256", "restoreId",
                        "schema", "status"));
        String payloadName = smbJsonStringValue(commit, "payloadDirectory");
        if (!archiveId.equals(smbJsonStringValue(commit, "archiveId"))
                || !restoreId.equals(smbJsonStringValue(commit, "restoreId"))
                || !(PAYLOAD_PREFIX + restoreId).equals(payloadName)
                || !manifest.manifestHash().equals(smbJsonStringValue(commit,
                        "archiveManifestHash"))
                || !ManagerServerAuditArchiveVerifier.smbSha256(receipt)
                        .equals(smbJsonStringValue(commit, "receiptSha256"))
                || !"committed".equals(smbJsonStringValue(commit,
                        "status"))) {
            throw new IOException("restore_commit_envelope");
        }
        return smbExistingDirectory(restores, payloadName,
                "restore_payload_invalid");
    }

    private static JSONObject smbCommit(byte[] bytes, String schema,
            String hashPrefix, Set<String> keys) throws IOException {
        String text = new String(bytes, StandardCharsets.UTF_8);
        if (!text.endsWith("\n") || text.endsWith("\r\n")
                || text.indexOf('\n') != text.length() - 1) {
            throw new IOException("archive_commit_shape");
        }
        String line = text.substring(0, text.length() - 1);
        try {
            JSONObject value = new JSONObject(line);
            if (!value.keySet().equals(keys)
                    || !ManagerServerAuditArchiveVerifier.smbCanonical(value)
                            .equals(line)
                    || !schema.equals(smbJsonStringValue(value, "schema"))) {
                throw new IOException("archive_commit_noncanonical");
            }
            String hash = smbJsonStringValue(value, "commitHash");
            value.remove("commitHash");
            String expected = ManagerServerAuditArchiveVerifier.smbSha256(
                    (hashPrefix + "|"
                    + ManagerServerAuditArchiveVerifier.smbCanonical(value))
                            .getBytes(StandardCharsets.UTF_8));
            if (!hash.matches("[0-9A-F]{64}") || !hash.equals(expected)) {
                throw new IOException("archive_commit_hash");
            }
            value.put("commitHash", hash);
            return value;
        } catch (JSONException failure) {
            throw new IOException("archive_commit_json", failure);
        }
    }

    private static String smbJsonStringValue(JSONObject value, String key)
            throws IOException {
        try {
            Object item = value.get(key);
            if (!(item instanceof String text) || text.isEmpty()) {
                throw new IOException("archive_commit_envelope");
            }
            return text;
        } catch (JSONException failure) {
            throw new IOException("archive_commit_envelope", failure);
        }
    }

    private static String smbRestoreReceipt(
            ManagerServerAuditArchiveVerifier.ArchiveManifest manifest,
            String restoreId, long restoredAtUtc,
            Map<String, byte[]> archiveFiles) throws IOException {
        byte[] manifestBytes = archiveFiles.get(
                ManagerServerAuditArchiveVerifier.MANIFEST_NAME);
        if (manifestBytes == null) {
            throw new IOException("restore_manifest_missing");
        }
        long total = 0L;
        for (byte[] bytes : archiveFiles.values()) {
            if (bytes == null || total > Long.MAX_VALUE - bytes.length) {
                throw new IOException("restore_size_invalid");
            }
            total += bytes.length;
        }
        return "{\"activated\":false,\"archiveId\":"
                + smbJsonString(manifest.archiveId())
                + ",\"archiveManifestHash\":"
                + smbJsonString(manifest.manifestHash())
                + ",\"archiveManifestSha256\":"
                + smbJsonString(
                        ManagerServerAuditArchiveVerifier.smbSha256(
                                manifestBytes))
                + ",\"archivePath\":\"archive\",\"fileCount\":"
                + archiveFiles.size() + ",\"restoreId\":"
                + smbJsonString(restoreId) + ",\"restoredAtUtc\":"
                + restoredAtUtc + ",\"schema\":"
                + smbJsonString(RESTORE_SCHEMA)
                + ",\"status\":" + smbJsonString(
                        manifest.invalidReceiptLines() > 0
                                ? "verified_with_warnings" : "verified")
                + ",\"totalBytes\":"
                + total + "}";
    }

    private static String smbSuccess(String operation,
            ManagerServerAuditArchiveVerifier.ArchiveManifest manifest,
            String restoreId) {
        StringBuilder result = new StringBuilder(256);
        result.append("{\"archiveId\":")
                .append(smbJsonString(manifest.archiveId()))
                .append(",\"fileCount\":").append(manifest.fileCount())
                .append(",\"manifestHash\":")
                .append(smbJsonString(manifest.manifestHash()))
                .append(",\"operation\":")
                .append(smbJsonString(operation));
        if (restoreId != null) {
            result.append(",\"restoreId\":")
                    .append(smbJsonString(restoreId));
        }
        return result.append(",\"segmentCount\":")
                .append(manifest.segmentCount())
                .append(",\"status\":")
                .append(smbJsonString(manifest.invalidReceiptLines() > 0
                        ? "ok_with_warnings" : "ok"))
                .append(",\"totalBytes\":")
                .append(manifest.totalBytes()).append('}').toString();
    }

    private static String smbError(String operation, String error) {
        return "{\"error\":" + smbJsonString(error)
                + ",\"operation\":" + smbJsonString(operation)
                + ",\"status\":\"error\"}";
    }

    private static String smbJsonString(String value) {
        String text = value == null ? "" : value;
        StringBuilder result = new StringBuilder(text.length() + 2);
        result.append('"');
        for (int index = 0; index < text.length(); index++) {
            char part = text.charAt(index);
            switch (part) {
                case '"' -> result.append("\\\"");
                case '\\' -> result.append("\\\\");
                case '\b' -> result.append("\\b");
                case '\f' -> result.append("\\f");
                case '\n' -> result.append("\\n");
                case '\r' -> result.append("\\r");
                case '\t' -> result.append("\\t");
                default -> {
                    if (part < 32) {
                        result.append(String.format(Locale.ROOT,
                                "\\u%04X", (int) part));
                    } else {
                        result.append(part);
                    }
                }
            }
        }
        return result.append('"').toString();
    }

    private static String smbReason(IOException failure, String fallback) {
        String message = failure.getMessage();
        return message != null && message.matches("[a-z0-9_:.-]{1,96}")
                ? message : fallback;
    }

    private static String smbGenerateId(char prefix, long timestamp) {
        long random = ThreadLocalRandom.current().nextLong();
        return String.format(Locale.ROOT, "%c%013d-%016X", prefix,
                timestamp, random);
    }

    private static long smbTimestamp(String id) {
        if (id == null || id.length() < 14) {
            return -1L;
        }
        try {
            return Long.parseLong(id.substring(1, 14));
        } catch (NumberFormatException failure) {
            return -1L;
        }
    }

    private static void smbNoop() {
    }

    private static boolean smbValidArchiveId(String archiveId) {
        return ManagerServerAuditArchiveVerifier.smbValidArchiveId(archiveId)
                && ARCHIVE_ID.matcher(archiveId).matches();
    }

    private static boolean smbValidRestoreId(String restoreId) {
        return restoreId != null && RESTORE_ID.matcher(restoreId).matches();
    }

    private static void smbRequireAbsent(Path path, String error)
            throws IOException {
        if (smbExists(path)) {
            throw new IOException(error);
        }
    }

    private static boolean smbExists(Path path) throws IOException {
        try {
            Files.readAttributes(path, BasicFileAttributes.class,
                    LinkOption.NOFOLLOW_LINKS);
            return true;
        } catch (NoSuchFileException failure) {
            return false;
        }
    }

    private static boolean smbPlainFile(Path path) {
        try {
            BasicFileAttributes attributes = Files.readAttributes(path,
                    BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
            return attributes.isRegularFile()
                    && !attributes.isSymbolicLink()
                    && !attributes.isOther();
        } catch (IOException | RuntimeException failure) {
            return false;
        }
    }

    private static boolean smbPlainDirectory(Path path) {
        try {
            BasicFileAttributes attributes = Files.readAttributes(path,
                    BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
            return attributes.isDirectory()
                    && !attributes.isSymbolicLink()
                    && !attributes.isOther();
        } catch (IOException | RuntimeException failure) {
            return false;
        }
    }

    private static void smbRequireContained(Path parent, Path child,
            String error) throws IOException {
        if (parent == null || child == null || !smbPlainDirectory(parent)) {
            throw new IOException(error);
        }
        Path realParent = parent.toRealPath();
        Path realChild = child.toRealPath();
        if (realChild.getParent() == null
                || !realChild.getParent().equals(realParent)) {
            throw new IOException(error);
        }
    }

    private static SmbOperationLock smbAcquireLock(Path archiveRoot)
            throws IOException {
        if (!smbPlainDirectory(archiveRoot)) {
            throw new IOException("archive_lock_root_invalid");
        }
        Path path = smbChild(archiveRoot, LOCK_FILE,
                "archive_lock_path_invalid");
        if (smbExists(path) && !smbPlainFile(path)) {
            throw new IOException("archive_lock_invalid");
        }
        FileChannel channel = FileChannel.open(path,
                StandardOpenOption.CREATE, StandardOpenOption.WRITE,
                LinkOption.NOFOLLOW_LINKS);
        try {
            FileLock lock = channel.tryLock();
            if (lock == null) {
                channel.close();
                throw new IOException("archive_busy");
            }
            return new SmbOperationLock(channel, lock);
        } catch (OverlappingFileLockException failure) {
            channel.close();
            throw new IOException("archive_busy", failure);
        } catch (IOException | RuntimeException failure) {
            channel.close();
            throw failure;
        }
    }

    private static boolean smbSameFiles(Map<String, byte[]> left,
            Map<String, byte[]> right) {
        if (left == null || right == null
                || !left.keySet().equals(right.keySet())) {
            return false;
        }
        for (String name : left.keySet()) {
            byte[] first = left.get(name);
            byte[] second = right.get(name);
            if (first == null || second == null
                    || !MessageDigest.isEqual(first, second)) {
                return false;
            }
        }
        return true;
    }

    private record SmbBase(Path root, Path manager) {
    }

    private record SmbSource(Map<String, byte[]> payload,
                             Set<String> eligibleNames) {
    }

    private record SmbPublishedArchive(Path payload,
                                       ManagerServerAuditArchiveVerifier.ArchiveManifest manifest) {
    }

    private record SmbOperationLock(FileChannel channel, FileLock lock)
            implements AutoCloseable {
        void smbRequireHeld() throws IOException {
            if (!channel.isOpen() || !lock.isValid()) {
                throw new IOException("archive_lock_lost");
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

    @FunctionalInterface
    interface SmbCopyObserver {
        void smbAfterCopy() throws IOException;
    }

    @FunctionalInterface
    interface SmbPublishObserver {
        void smbBeforePublish() throws IOException;
    }
}
