package com.simbaproduz.managerserver.runtime;

import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.channels.FileChannel;
import java.nio.charset.StandardCharsets;
import java.nio.file.DirectoryStream;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.nio.file.StandardOpenOption;
import java.nio.file.attribute.BasicFileAttributes;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.time.Instant;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.ZonedDateTime;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.HashSet;
import java.util.HexFormat;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.TreeMap;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import java.util.zip.Deflater;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;
import java.util.zip.ZipOutputStream;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;
import zombie.Lua.LuaManager;

final class ManagerServerAuditRetention {
    static final String SCHEMA = "smb-manager-server-audit-monthly-v1";
    static final int HOT_DAYS = 90;
    static final int KEEP_MONTHS = 12;
    static final long ROTATE_BYTES = 8L * 1024L * 1024L;
    private static final String MANIFEST_ENTRY = "MANIFEST.json";
    private static final long MAX_MANIFEST_BYTES = 8L * 1024L * 1024L;
    private static final long DAY_MILLIS = 86_400_000L;
    private static final long MAX_DAY = 10_000_000L;
    private static final String MANAGER_DIRECTORY = "SMB_ManagerServer";
    private static final String AUDIT_DIRECTORY = "Audit";
    private static final String ARCHIVE_DIRECTORY = "AuditArchives";
    private static final String EXPORT_DIRECTORY = "exports";
    private static final String STAGING_PREFIX = ".monthly-staging-";
    private static final Pattern LEDGER_V2 = Pattern.compile(
            "ledger-v2-day([0-9]{1,7})-session([A-Za-z0-9_]+)-part[1-9][0-9]*\\.json");
    private static final Pattern LEDGER_V1 = Pattern.compile(
            "ledger-day([0-9]{1,7})-session([A-Za-z0-9_]+)-part[1-9][0-9]*\\.json");
    private static final Pattern DELIVERY_V2 = Pattern.compile(
            "delivery-v2-day([0-9]{1,7})-session([A-Za-z0-9_]+)-part[1-9][0-9]*\\.json");
    private static final Pattern BRIDGE_SEGMENT = Pattern.compile(
            "bridge-events-day([0-9]{1,7})-[1-9][0-9]{0,5}\\.json");
    private static final Pattern MANIFEST_SEGMENT = Pattern.compile(
            "manifest-day([0-9]{1,7})-[1-9][0-9]{0,5}\\.json");
    private static final Pattern EXPORT_NAME = Pattern.compile(
            "[A-Za-z0-9][A-Za-z0-9._-]{0,120}\\.(?:json|txt)");
    private static final Pattern MONTHLY = Pattern.compile(
            "monthly-([0-9]{4})-(0[1-9]|1[0-2])(?:-part([2-9]|[1-9][0-9]+))?\\.zip");
    private static final Object JOB = new Object();
    private static final IO FILE_IO = new IO() { };
    private static boolean running;
    private static Thread worker;
    private static volatile String lastStatus = new Report(false, 0L).smbJson("idle");

    private ManagerServerAuditRetention() { }

    interface IO {
        default void staged(Path staged) throws IOException { }
        default void afterPublish(Path published) throws IOException { }
        default void beforeDelete(Path file) throws IOException { }
        default void move(Path from, Path to) throws IOException {
            Files.move(from, to, StandardCopyOption.ATOMIC_MOVE);
        }
        default void delete(Path file) throws IOException { Files.delete(file); }
    }

    record Item(String name, Path path, String kind, long day, String session, long size) { }

    record Entry(String name, long size, String sha256, String kind, long day, String session) { }

    record Named(String name, long size) { }

    static final class Report {
        final boolean dryRun;
        final long startedAt;
        long finishedAt;
        String state = "running";
        String error = "";
        String month = "";
        int monthsRemaining;
        final List<String> archivesWritten = new ArrayList<>();
        final List<Long> archiveSizes = new ArrayList<>();
        final List<String> archiveHashes = new ArrayList<>();
        int filesArchived;
        long bytesArchived;
        int filesDeleted;
        long bytesDeleted;
        int archivesExpired;
        long archivesExpiredBytes;
        int exportsDeleted;
        long exportsBytesDeleted;
        int rotated;
        long rotatedBytes;
        int skippedChanged;

        Report(boolean dryRun, long startedAt) {
            this.dryRun = dryRun;
            this.startedAt = startedAt;
        }

        String smbJson(String forcedState) {
            StringBuilder text = new StringBuilder(512);
            text.append("{\"state\":").append(smbQuote(forcedState == null ? state : forcedState));
            text.append(",\"dryRun\":").append(dryRun);
            text.append(",\"startedAtUtc\":").append(smbQuote(smbInstant(startedAt)));
            text.append(",\"finishedAtUtc\":").append(smbQuote(finishedAt == 0L ? "" : smbInstant(finishedAt)));
            text.append(",\"month\":").append(smbQuote(month));
            text.append(",\"monthsRemaining\":").append(monthsRemaining);
            text.append(",\"archivesWritten\":[");
            for (int index = 0; index < archivesWritten.size(); index++) {
                if (index > 0) text.append(',');
                text.append("{\"name\":").append(smbQuote(archivesWritten.get(index)))
                        .append(",\"size\":").append(archiveSizes.get(index))
                        .append(",\"sha256\":").append(smbQuote(archiveHashes.get(index))).append('}');
            }
            text.append("],\"filesArchived\":").append(filesArchived);
            text.append(",\"bytesArchived\":").append(bytesArchived);
            text.append(",\"filesDeleted\":").append(filesDeleted);
            text.append(",\"bytesDeleted\":").append(bytesDeleted);
            text.append(",\"archivesExpired\":").append(archivesExpired);
            text.append(",\"archivesExpiredBytes\":").append(archivesExpiredBytes);
            text.append(",\"exportsDeleted\":").append(exportsDeleted);
            text.append(",\"exportsBytesDeleted\":").append(exportsBytesDeleted);
            text.append(",\"rotated\":").append(rotated);
            text.append(",\"rotatedBytes\":").append(rotatedBytes);
            text.append(",\"skippedChanged\":").append(skippedChanged);
            text.append(",\"error\":").append(smbQuote(error)).append('}');
            return text.toString();
        }

        void smbFail(String reason) {
            error = reason;
            state = "failed";
        }
    }

    static final class Plan {
        String month = "";
        final List<Item> monthItems = new ArrayList<>();
        int monthsRemaining;
        final List<Named> expiredArchives = new ArrayList<>();
        final List<Named> expiredExports = new ArrayList<>();
        final List<Named> staging = new ArrayList<>();
    }

    static String smbStart(boolean dryRun) {
        String root = LuaManager.getLuaCacheDir();
        if (root == null || root.isBlank()) return "error:retention_root_unavailable";
        return smbStartAt(Path.of(root), dryRun, System.currentTimeMillis(), FILE_IO);
    }

    static String smbStatus() {
        return lastStatus;
    }

    static String smbStartAt(Path root, boolean dryRun, long now, IO io) {
        if (root == null || io == null) return "error:retention_root_unavailable";
        Report report;
        synchronized (JOB) {
            if (running) return "busy";
            running = true;
            report = new Report(dryRun, now);
            lastStatus = report.smbJson("running");
        }
        try {
            Path base = root.toAbsolutePath().normalize();
            Path audit = smbAuditDirectory(base);
            smbSession(audit);
            smbRotateAt(base, dryRun, now, report);
        } catch (IOException | RuntimeException failure) {
            report.smbFail(smbReason(failure));
            report.finishedAt = System.currentTimeMillis();
            synchronized (JOB) {
                running = false;
                lastStatus = report.smbJson(null);
            }
            return "error:" + report.error;
        }
        Path base = root.toAbsolutePath().normalize();
        Report job = report;
        Thread thread = new Thread(() -> smbBackground(base, job, now, io), "smb-audit-retention");
        thread.setDaemon(true);
        synchronized (JOB) {
            worker = thread;
            thread.start();
        }
        return "started";
    }

    static void smbAwait(long timeoutMillis) throws InterruptedException {
        Thread thread;
        synchronized (JOB) {
            thread = worker;
        }
        if (thread != null) thread.join(timeoutMillis);
    }

    private static void smbBackground(Path base, Report report, long now, IO io) {
        try {
            smbRetainAt(base, report.dryRun, now, io, report);
        } catch (RuntimeException | Error failure) {
            report.smbFail("retention_unexpected_failure");
        } finally {
            report.finishedAt = System.currentTimeMillis();
            if (!"failed".equals(report.state)) report.state = "done";
            synchronized (JOB) {
                running = false;
                lastStatus = report.smbJson(null);
            }
        }
    }

    static Report smbRunAt(Path root, boolean dryRun, long now, IO io) {
        Report report = new Report(dryRun, now);
        Path base = root.toAbsolutePath().normalize();
        try {
            smbSession(smbAuditDirectory(base));
            smbRotateAt(base, dryRun, now, report);
            smbRetainAt(base, dryRun, now, io, report);
        } catch (IOException | RuntimeException failure) {
            report.smbFail(smbReason(failure));
        }
        report.finishedAt = now;
        if (!"failed".equals(report.state)) report.state = "done";
        return report;
    }

    static void smbRotateAt(Path base, boolean dryRun, long now, Report report) throws IOException {
        Path audit = smbAuditDirectory(base);
        long today = Math.floorDiv(now, DAY_MILLIS);
        synchronized (ManagerServerAuditWriter.class) {
            for (String stem : new String[] {"bridge-events", "manifest"}) {
                Path file = audit.resolve(stem + ".json");
                if (!smbPlainFile(file)) continue;
                long size = Files.size(file);
                if (size <= ROTATE_BYTES) continue;
                report.rotated++;
                report.rotatedBytes += size;
                if (dryRun) continue;
                Path target = null;
                for (int number = 1; number < 1_000_000 && target == null; number++) {
                    Path candidate = audit.resolve(stem + "-day" + today + "-" + number + ".json");
                    if (!Files.exists(candidate, LinkOption.NOFOLLOW_LINKS)) target = candidate;
                }
                if (target == null) throw new IOException("retention_rotation_names_exhausted");
                Files.move(file, target, StandardCopyOption.ATOMIC_MOVE);
            }
        }
    }

    static void smbRetainAt(Path base, boolean dryRun, long now, IO io, Report report) {
        Plan plan;
        try {
            Path audit = smbAuditDirectory(base);
            String session = smbSession(audit);
            plan = smbPlan(base, audit, session, now);
        } catch (IOException | RuntimeException failure) {
            report.smbFail(smbReason(failure));
            return;
        }
        report.month = plan.month;
        report.monthsRemaining = plan.monthsRemaining;
        try {
            smbExpire(base, plan, dryRun, io, report);
            smbExports(base, plan, dryRun, io, report);
            if (!plan.monthItems.isEmpty()) smbArchiveMonth(base, plan, dryRun, now, io, report);
        } catch (IOException | RuntimeException failure) {
            report.smbFail(smbReason(failure));
        }
    }

    static Plan smbPlan(Path base, Path audit, String session, long now) throws IOException {
        long today = Math.floorDiv(now, DAY_MILLIS);
        Plan plan = new Plan();
        TreeMap<String, List<Item>> months = new TreeMap<>();
        try (DirectoryStream<Path> stream = Files.newDirectoryStream(audit)) {
            for (Path path : stream) {
                Item item = smbClassify(path);
                if (item == null || !smbPlainFile(path)) continue;
                if (item.session().equals(session) || item.day() >= today - HOT_DAYS) continue;
                months.computeIfAbsent(smbMonth(item.day()), ignored -> new ArrayList<>()).add(item);
            }
        }
        if (!months.isEmpty()) {
            plan.month = months.firstKey();
            plan.monthsRemaining = months.size() - 1;
            List<Item> chosen = months.firstEntry().getValue();
            chosen.sort(Comparator.comparing(Item::name));
            plan.monthItems.addAll(chosen);
        }
        Path exports = audit.resolve(EXPORT_DIRECTORY);
        if (smbPlainDirectory(exports)) {
            long limit = smbMonthsAgo(now, KEEP_MONTHS);
            try (DirectoryStream<Path> stream = Files.newDirectoryStream(exports)) {
                for (Path path : stream) {
                    String name = path.getFileName().toString();
                    if (!EXPORT_NAME.matcher(name).matches() || !smbPlainFile(path)) continue;
                    if (name.contains("session" + session)) continue;
                    BasicFileAttributes attrs = Files.readAttributes(path, BasicFileAttributes.class,
                            LinkOption.NOFOLLOW_LINKS);
                    if (attrs.lastModifiedTime().toMillis() < limit) plan.expiredExports.add(new Named(name, attrs.size()));
                }
            }
            plan.expiredExports.sort(Comparator.comparing(Named::name));
        }
        Path archives = base.resolve(MANAGER_DIRECTORY).resolve(ARCHIVE_DIRECTORY);
        if (smbPlainDirectory(archives)) {
            int current = smbMonthIndex(now);
            try (DirectoryStream<Path> stream = Files.newDirectoryStream(archives)) {
                for (Path path : stream) {
                    String name = path.getFileName().toString();
                    Matcher matcher = MONTHLY.matcher(name);
                    if (matcher.matches() && smbPlainFile(path)) {
                        int index = Integer.parseInt(matcher.group(1)) * 12 + Integer.parseInt(matcher.group(2)) - 1;
                        if (current - index > KEEP_MONTHS) plan.expiredArchives.add(new Named(name, Files.size(path)));
                    } else if (name.startsWith(STAGING_PREFIX) && name.endsWith(".tmp") && smbPlainFile(path)) {
                        plan.staging.add(new Named(name, Files.size(path)));
                    }
                }
            }
            plan.expiredArchives.sort(Comparator.comparing(Named::name));
        }
        return plan;
    }

    private static Item smbClassify(Path path) {
        String name = path.getFileName().toString();
        String[] kinds = {"ledger", "ledger", "delivery", "bridge-events", "manifest"};
        Pattern[] patterns = {LEDGER_V2, LEDGER_V1, DELIVERY_V2, BRIDGE_SEGMENT, MANIFEST_SEGMENT};
        for (int index = 0; index < patterns.length; index++) {
            Matcher matcher = patterns[index].matcher(name);
            if (!matcher.matches()) continue;
            long day = Long.parseLong(matcher.group(1));
            if (day > MAX_DAY) return null;
            String session = matcher.groupCount() >= 2 ? matcher.group(2) : "";
            try {
                return new Item(name, path, kinds[index], day, session, Files.size(path));
            } catch (IOException failure) {
                return null;
            }
        }
        return null;
    }

    private static void smbExpire(Path base, Plan plan, boolean dryRun, IO io, Report report) throws IOException {
        Path archives = base.resolve(MANAGER_DIRECTORY).resolve(ARCHIVE_DIRECTORY);
        for (Named named : plan.expiredArchives) {
            report.archivesExpired++;
            report.archivesExpiredBytes += named.size();
            if (!dryRun) io.delete(archives.resolve(named.name()));
        }
        if (dryRun) return;
        for (Named named : plan.staging) io.delete(archives.resolve(named.name()));
    }

    private static void smbExports(Path base, Plan plan, boolean dryRun, IO io, Report report) throws IOException {
        Path exports = smbAuditDirectory(base).resolve(EXPORT_DIRECTORY);
        for (Named named : plan.expiredExports) {
            report.exportsDeleted++;
            report.exportsBytesDeleted += named.size();
            if (!dryRun) io.delete(exports.resolve(named.name()));
        }
    }

    private static void smbArchiveMonth(Path base, Plan plan, boolean dryRun, long now, IO io,
            Report report) throws IOException {
        Path audit = smbAuditDirectory(base);
        Path archives = base.resolve(MANAGER_DIRECTORY).resolve(ARCHIVE_DIRECTORY);
        long total = 0L;
        for (Item item : plan.monthItems) total += item.size();
        if (dryRun) {
            report.filesArchived = plan.monthItems.size();
            report.bytesArchived = total;
            report.filesDeleted = plan.monthItems.size();
            report.bytesDeleted = total;
            report.archivesWritten.add(smbNextName(archives, plan.month));
            report.archiveSizes.add(0L);
            report.archiveHashes.add("");
            return;
        }
        smbEnsureArchives(base);
        Map<String, Entry> hashed = new TreeMap<>();
        for (Item item : plan.monthItems) {
            hashed.put(item.name(), smbEntry(item));
        }
        Map<String, Entry> covered = new TreeMap<>();
        Map<String, Entry> pending = new TreeMap<>(hashed);
        for (Path existing : smbMonthly(archives, plan.month)) {
            Map<String, Entry> content;
            try {
                content = smbReadZip(existing, null);
            } catch (IOException damaged) {
                continue;
            }
            for (Entry entry : hashed.values()) {
                Entry stored = content.get(entry.name());
                if (stored != null && stored.size() == entry.size() && stored.sha256().equals(entry.sha256())) {
                    covered.put(entry.name(), entry);
                    pending.remove(entry.name());
                }
            }
        }
        if (!pending.isEmpty()) {
            Path published = smbWriteMonthly(archives, plan, pending, audit, now, io, report);
            for (Entry entry : pending.values()) covered.put(entry.name(), entry);
            io.afterPublish(published);
        }
        for (Entry entry : covered.values()) {
            Path original = audit.resolve(entry.name());
            io.beforeDelete(original);
            if (!smbSame(original, entry)) {
                report.skippedChanged++;
                continue;
            }
            io.delete(original);
            report.filesDeleted++;
            report.bytesDeleted += entry.size();
        }
    }

    private static Path smbWriteMonthly(Path archives, Plan plan, Map<String, Entry> entries, Path audit,
            long now, IO io, Report report) throws IOException {
        byte[] manifest = smbManifest(plan.month, now, entries);
        Path staged = Files.createTempFile(archives, STAGING_PREFIX, ".tmp");
        try {
            try (OutputStream out = Files.newOutputStream(staged, StandardOpenOption.WRITE,
                    StandardOpenOption.TRUNCATE_EXISTING, LinkOption.NOFOLLOW_LINKS);
                    ZipOutputStream zip = new ZipOutputStream(out, StandardCharsets.UTF_8)) {
                zip.setLevel(Deflater.DEFAULT_COMPRESSION);
                smbPut(zip, MANIFEST_ENTRY, manifest);
                for (Entry entry : entries.values()) {
                    ZipEntry zipEntry = new ZipEntry(entry.name());
                    zipEntry.setTimeLocal(LocalDateTime.of(1980, 1, 1, 0, 0));
                    zip.putNextEntry(zipEntry);
                    Item item = null;
                    for (Item candidate : plan.monthItems) if (candidate.name().equals(entry.name())) item = candidate;
                    if (item == null || !smbCopyChecked(item.path(), zip, entry)) {
                        report.skippedChanged++;
                        throw new IOException("retention_file_changed");
                    }
                    zip.closeEntry();
                }
            }
            try (FileChannel channel = FileChannel.open(staged, StandardOpenOption.WRITE)) {
                channel.force(true);
            }
            io.staged(staged);
            smbVerifyZip(staged, entries, manifest);
            Path target = archives.resolve(smbNextName(archives, plan.month));
            if (Files.exists(target, LinkOption.NOFOLLOW_LINKS)) throw new IOException("retention_archive_exists");
            io.move(staged, target);
            smbVerifyZip(target, entries, manifest);
            report.archivesWritten.add(target.getFileName().toString());
            report.archiveSizes.add(Files.size(target));
            report.archiveHashes.add(smbSha256(target));
            report.filesArchived += entries.size();
            for (Entry entry : entries.values()) report.bytesArchived += entry.size();
            return target;
        } finally {
            Files.deleteIfExists(staged);
        }
    }

    private static void smbPut(ZipOutputStream zip, String name, byte[] bytes) throws IOException {
        ZipEntry entry = new ZipEntry(name);
        entry.setTimeLocal(LocalDateTime.of(1980, 1, 1, 0, 0));
        zip.putNextEntry(entry);
        zip.write(bytes);
        zip.closeEntry();
    }

    private static boolean smbCopyChecked(Path source, OutputStream target, Entry expected) throws IOException {
        if (!smbPlainFile(source)) return false;
        MessageDigest digest = smbDigest();
        long total = 0L;
        byte[] buffer = new byte[65_536];
        try (InputStream in = Files.newInputStream(source, LinkOption.NOFOLLOW_LINKS)) {
            int read;
            while ((read = in.read(buffer)) > 0) {
                total += read;
                if (total > expected.size()) return false;
                digest.update(buffer, 0, read);
                target.write(buffer, 0, read);
            }
        }
        return total == expected.size() && HexFormat.of().withUpperCase().formatHex(digest.digest())
                .equals(expected.sha256());
    }

    private static byte[] smbManifest(String month, long now, Map<String, Entry> entries) {
        StringBuilder text = new StringBuilder(256 + entries.size() * 220);
        text.append("{\"schema\":").append(smbQuote(SCHEMA));
        text.append(",\"month\":").append(smbQuote(month));
        text.append(",\"createdAtUtc\":").append(smbQuote(smbInstant(now)));
        text.append(",\"files\":[");
        boolean first = true;
        for (Entry entry : entries.values()) {
            if (!first) text.append(',');
            first = false;
            text.append("{\"name\":").append(smbQuote(entry.name()))
                    .append(",\"size\":").append(entry.size())
                    .append(",\"sha256\":").append(smbQuote(entry.sha256()))
                    .append(",\"kind\":").append(smbQuote(entry.kind()))
                    .append(",\"day\":").append(entry.day())
                    .append(",\"session\":").append(smbQuote(entry.session())).append('}');
        }
        text.append("]}");
        return text.toString().getBytes(StandardCharsets.UTF_8);
    }

    private static void smbVerifyZip(Path zip, Map<String, Entry> expected, byte[] manifest) throws IOException {
        Map<String, Entry> content;
        try {
            content = smbReadZip(zip, manifest);
        } catch (IOException damaged) {
            throw new IOException("retention_zip_verify_failed", damaged);
        }
        if (content.size() != expected.size()) throw new IOException("retention_zip_verify_failed");
        for (Entry entry : expected.values()) {
            Entry stored = content.get(entry.name());
            if (stored == null || stored.size() != entry.size() || !stored.sha256().equals(entry.sha256())) {
                throw new IOException("retention_zip_verify_failed");
            }
        }
    }

    static Map<String, Entry> smbReadZip(Path path, byte[] expectedManifest) throws IOException {
        if (!smbPlainFile(path)) throw new IOException("retention_zip_unsafe");
        Map<String, Entry> declared = new TreeMap<>();
        try (ZipFile zip = new ZipFile(path.toFile())) {
            ZipEntry manifestEntry = zip.getEntry(MANIFEST_ENTRY);
            if (manifestEntry == null || manifestEntry.getSize() < 0 || manifestEntry.getSize() > MAX_MANIFEST_BYTES) {
                throw new IOException("retention_zip_verify_failed");
            }
            byte[] manifest;
            try (InputStream in = zip.getInputStream(manifestEntry)) {
                manifest = in.readNBytes((int) MAX_MANIFEST_BYTES + 1);
            }
            if (manifest.length > MAX_MANIFEST_BYTES
                    || expectedManifest != null && !java.util.Arrays.equals(manifest, expectedManifest)) {
                throw new IOException("retention_zip_verify_failed");
            }
            JSONObject root = new JSONObject(new String(manifest, StandardCharsets.UTF_8));
            JSONArray files = root.getJSONArray("files");
            if (!SCHEMA.equals(root.getString("schema"))) throw new IOException("retention_zip_verify_failed");
            for (int index = 0; index < files.length(); index++) {
                JSONObject file = files.getJSONObject(index);
                Entry entry = new Entry(file.getString("name"), file.getLong("size"), file.getString("sha256"),
                        file.getString("kind"), file.getLong("day"), file.getString("session"));
                if (declared.put(entry.name(), entry) != null || MANIFEST_ENTRY.equals(entry.name())) {
                    throw new IOException("retention_zip_verify_failed");
                }
            }
            Set<String> seen = new HashSet<>();
            java.util.Enumeration<? extends ZipEntry> all = zip.entries();
            while (all.hasMoreElements()) {
                ZipEntry zipEntry = all.nextElement();
                String name = zipEntry.getName();
                if (!seen.add(name)) throw new IOException("retention_zip_verify_failed");
                if (MANIFEST_ENTRY.equals(name)) continue;
                Entry entry = declared.get(name);
                if (entry == null || zipEntry.isDirectory()) throw new IOException("retention_zip_verify_failed");
                MessageDigest digest = smbDigest();
                long total = 0L;
                byte[] buffer = new byte[65_536];
                try (InputStream in = zip.getInputStream(zipEntry)) {
                    int read;
                    while ((read = in.read(buffer)) > 0) {
                        total += read;
                        if (total > entry.size()) throw new IOException("retention_zip_verify_failed");
                        digest.update(buffer, 0, read);
                    }
                }
                if (total != entry.size() || !HexFormat.of().withUpperCase().formatHex(digest.digest())
                        .equals(entry.sha256())) {
                    throw new IOException("retention_zip_verify_failed");
                }
            }
            if (seen.size() != declared.size() + 1) throw new IOException("retention_zip_verify_failed");
        } catch (JSONException | IllegalArgumentException failure) {
            throw new IOException("retention_zip_verify_failed", failure);
        }
        return declared;
    }

    private static List<Path> smbMonthly(Path archives, String month) throws IOException {
        List<Path> found = new ArrayList<>();
        try (DirectoryStream<Path> stream = Files.newDirectoryStream(archives)) {
            for (Path path : stream) {
                Matcher matcher = MONTHLY.matcher(path.getFileName().toString());
                if (matcher.matches() && (matcher.group(1) + "-" + matcher.group(2)).equals(month)
                        && smbPlainFile(path)) found.add(path);
            }
        }
        found.sort(Comparator.comparing(path -> path.getFileName().toString()));
        return found;
    }

    private static String smbNextName(Path archives, String month) throws IOException {
        int highest = 0;
        if (smbPlainDirectory(archives)) {
            for (Path path : smbMonthly(archives, month)) {
                Matcher matcher = MONTHLY.matcher(path.getFileName().toString());
                if (matcher.matches()) highest = Math.max(highest, matcher.group(3) == null ? 1 : Integer.parseInt(matcher.group(3)));
            }
        }
        if (highest == 0) return "monthly-" + month + ".zip";
        if (highest == Integer.MAX_VALUE) throw new IOException("retention_archive_names_exhausted");
        return "monthly-" + month + "-part" + (highest + 1) + ".zip";
    }

    private static Entry smbEntry(Item item) throws IOException {
        if (!smbPlainFile(item.path())) throw new IOException("retention_file_changed");
        MessageDigest digest = smbDigest();
        long total = 0L;
        byte[] buffer = new byte[65_536];
        try (InputStream in = Files.newInputStream(item.path(), LinkOption.NOFOLLOW_LINKS)) {
            int read;
            while ((read = in.read(buffer)) > 0) {
                total += read;
                digest.update(buffer, 0, read);
            }
        }
        return new Entry(item.name(), total, HexFormat.of().withUpperCase().formatHex(digest.digest()),
                item.kind(), item.day(), item.session());
    }

    private static boolean smbSame(Path path, Entry entry) {
        try {
            if (!smbPlainFile(path) || Files.size(path) != entry.size()) return false;
            return smbSha256(path).equals(entry.sha256());
        } catch (IOException failure) {
            return false;
        }
    }

    private static String smbSha256(Path path) throws IOException {
        MessageDigest digest = smbDigest();
        byte[] buffer = new byte[65_536];
        try (InputStream in = Files.newInputStream(path, LinkOption.NOFOLLOW_LINKS)) {
            int read;
            while ((read = in.read(buffer)) > 0) digest.update(buffer, 0, read);
        }
        return HexFormat.of().withUpperCase().formatHex(digest.digest());
    }

    private static MessageDigest smbDigest() {
        try {
            return MessageDigest.getInstance("SHA-256");
        } catch (NoSuchAlgorithmException impossible) {
            throw new IllegalStateException(impossible);
        }
    }

    private static String smbSession(Path audit) throws IOException {
        try {
            return ManagerServerAuditArchiveVerifier.smbReadMarker(audit).sessionId();
        } catch (IOException | RuntimeException failure) {
            throw new IOException("retention_marker_invalid", failure);
        }
    }

    private static Path smbAuditDirectory(Path base) throws IOException {
        Path manager = base.resolve(MANAGER_DIRECTORY);
        Path audit = manager.resolve(AUDIT_DIRECTORY);
        if (!smbPlainDirectory(base) || !smbPlainDirectory(manager) || !smbPlainDirectory(audit)) {
            throw new IOException("retention_root_invalid");
        }
        return audit;
    }

    private static void smbEnsureArchives(Path base) throws IOException {
        Path archives = base.resolve(MANAGER_DIRECTORY).resolve(ARCHIVE_DIRECTORY);
        if (!Files.exists(archives, LinkOption.NOFOLLOW_LINKS)) Files.createDirectory(archives);
        if (!smbPlainDirectory(archives)) throw new IOException("retention_archive_store_invalid");
    }

    private static boolean smbPlainFile(Path path) {
        try {
            BasicFileAttributes attrs = Files.readAttributes(path, BasicFileAttributes.class,
                    LinkOption.NOFOLLOW_LINKS);
            return attrs.isRegularFile() && !attrs.isSymbolicLink() && !attrs.isOther();
        } catch (IOException | RuntimeException failure) {
            return false;
        }
    }

    private static boolean smbPlainDirectory(Path path) {
        try {
            BasicFileAttributes attrs = Files.readAttributes(path, BasicFileAttributes.class,
                    LinkOption.NOFOLLOW_LINKS);
            return attrs.isDirectory() && !attrs.isSymbolicLink() && !attrs.isOther();
        } catch (IOException | RuntimeException failure) {
            return false;
        }
    }

    private static String smbMonth(long day) {
        LocalDate date = LocalDate.ofEpochDay(day);
        return String.format(java.util.Locale.ROOT, "%04d-%02d", date.getYear(), date.getMonthValue());
    }

    private static int smbMonthIndex(long now) {
        LocalDate date = Instant.ofEpochMilli(now).atZone(ZoneOffset.UTC).toLocalDate();
        return date.getYear() * 12 + date.getMonthValue() - 1;
    }

    private static long smbMonthsAgo(long now, int months) {
        ZonedDateTime moment = Instant.ofEpochMilli(now).atZone(ZoneOffset.UTC);
        return moment.minusMonths(months).toInstant().toEpochMilli();
    }

    private static String smbInstant(long millis) {
        return Instant.ofEpochMilli(millis).toString();
    }

    private static String smbReason(Exception failure) {
        String message = failure.getMessage();
        if (message != null && message.matches("retention_[a-z_]+")) return message;
        return "retention_io_failed";
    }

    static String smbQuote(String value) {
        StringBuilder text = new StringBuilder(value.length() + 2).append('"');
        for (int index = 0; index < value.length(); index++) {
            char part = value.charAt(index);
            if (part == '"' || part == '\\') text.append('\\').append(part);
            else if (part < 0x20 || part > 0x7e) text.append(String.format(java.util.Locale.ROOT, "\\u%04x", (int) part));
            else text.append(part);
        }
        return text.append('"').toString();
    }
}
