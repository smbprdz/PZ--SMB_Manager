package com.simbaproduz.manager.runtime;

import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.channels.FileChannel;
import java.nio.charset.StandardCharsets;
import java.nio.file.AccessDeniedException;
import java.nio.file.AtomicMoveNotSupportedException;
import java.nio.file.FileVisitResult;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.NoSuchFileException;
import java.nio.file.Path;
import java.nio.file.SimpleFileVisitor;
import java.nio.file.StandardCopyOption;
import java.nio.file.StandardOpenOption;
import java.nio.file.attribute.BasicFileAttributes;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.time.Instant;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Base64;
import java.util.Comparator;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.ThreadLocalRandom;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

import zombie.ZomboidFileSystem;

public final class ManagerIncidentEvidenceService {

    static final int CONTRACT_VERSION = 1;
    static final String SCHEMA_VERSION = "smb.manager.incident-evidence.v1";
    static final String LOG_ROOT_NAME = "SMB_ErrorLOG";
    static final String LEDGER_NAME = "incident-v1";
    static final String SESSIONS_NAME = "sessions";
    static final String EVENTS_NAME = "events";
    static final String SESSION_NAME = "session.json";
    static final int MAX_REFRESH_BYTES = 2 * 1024 * 1024;
    static final long QUIESCENT_BLOCK_NANOS = 750_000_000L;
    static final int MAX_RETAINED_SESSIONS = 32;
    static final long MAX_RETAINED_EVENTS = 4096L;
    static final long MAX_RETAINED_BYTES = 32L * 1024L * 1024L;
    private static final long MAX_SESSION_BYTES = 128 * 1024L;
    private static final long MAX_EVENT_BYTES = 4 * 1024 * 1024L;
    private static final String RETENTION_NAME = ".retention.partial";
    private static final String RETENTION_COMMITTED = "committed";
    private static final Object LOCK = new Object();
    private static final Pattern GAME_BANNER = Pattern.compile(
            "^LOG\\s*:\\s*General\\b.*?>\\s*version=(\\S+)\\s+(\\S+)");
    static final int MAX_EVENTS_PER_FINGERPRINT = 20;
    private static final int MAX_TRACKED_FINGERPRINTS = 4096;
    private static final RetentionLimits DEFAULT_RETENTION =
            new RetentionLimits(MAX_RETAINED_SESSIONS, MAX_RETAINED_EVENTS,
                    MAX_RETAINED_BYTES);
    private static RetentionLimits retentionLimits = DEFAULT_RETENTION;
    private static SessionState current;
    private static final String WORKER_NAME = "SMB-ManagerDiagnostics";
    private static final long CLOSE_WAIT_MILLIS = 2000L;
    private static final Object BACKGROUND_LOCK = new Object();
    private static volatile Background background;
    private static volatile boolean stopping;
    private static boolean closeHookInstalled;

    private ManagerIncidentEvidenceService() {
    }

    static String contract() {
        return "ok|contract=" + CONTRACT_VERSION + "|schema=" + SCHEMA_VERSION;
    }

    static String refresh(String absoluteRoot) throws IOException {
        Cycle cycle = advance(absoluteRoot, null);
        return cycle.render(cycle.fresh());
    }

    static String poll(String absoluteRoot) throws IOException {
        Path root = plannedRoot(absoluteRoot);
        List<String> folders = modFolders();
        synchronized (BACKGROUND_LOCK) {
            return backgroundFor(absoluteRoot, root).poll(folders);
        }
    }

    static String scanStart(String absoluteRoot, String environment,
            String labels) throws IOException {
        Path root = plannedRoot(absoluteRoot);
        List<String> folders = modFolders();
        synchronized (BACKGROUND_LOCK) {
            return backgroundFor(absoluteRoot, root).scanStart(absoluteRoot,
                    environment, labels, folders);
        }
    }

    static String scanState(String ticket) throws IOException {
        return requireBackground().scanState(ticketOf(ticket));
    }

    static String scanResult(String ticket) throws IOException {
        return requireBackground().scanResult(ticketOf(ticket));
    }

    static String scanRows(String ticket) throws IOException {
        return requireBackground().scanRows(ticketOf(ticket));
    }

    private static Path plannedRoot(String absoluteRoot) throws IOException {
        if (absoluteRoot == null || absoluteRoot.isBlank()) {
            throw new IOException("root_path_empty");
        }
        return Path.of(absoluteRoot).toAbsolutePath().normalize();
    }

    private static List<String> modFolders() {
        List<String> folders = new ArrayList<>();
        try {
            ZomboidFileSystem.instance.getAllModFolders(folders);
        } catch (Throwable failure) {
            return List.of();
        }
        return folders;
    }

    private static long ticketOf(String ticket) throws IOException {
        try {
            long value = Long.parseLong(ticket == null ? "" : ticket.trim());
            if (value > 0L) {
                return value;
            }
        } catch (NumberFormatException failure) {
            throw new IOException("diagnostics_scan_ticket_invalid");
        }
        throw new IOException("diagnostics_scan_ticket_invalid");
    }

    private static Background requireBackground() throws IOException {
        Background worker = background;
        if (worker == null) {
            throw new IOException("diagnostics_scan_unknown");
        }
        return worker;
    }

    private static Background backgroundFor(String absoluteRoot, Path root) {
        Background worker = background;
        if (worker != null && worker.root.equals(root)) {
            return worker;
        }
        if (worker != null) {
            worker.close();
        }
        Background started = new Background(root, absoluteRoot,
                plannedSessionId());
        installCloseHook();
        started.start();
        background = started;
        return started;
    }

    private static String plannedSessionId() {
        ThreadLocalRandom random = ThreadLocalRandom.current();
        long most = (random.nextLong() & ~0xF000L) | 0x4000L;
        long least = (random.nextLong() & 0x3FFFFFFFFFFFFFFFL)
                | 0x8000000000000000L;
        return new UUID(most, least).toString();
    }

    private static void checkStopping() throws IOException {
        if (stopping) {
            throw new IOException("incident_closing");
        }
    }

    private static void installCloseHook() {
        if (closeHookInstalled) {
            return;
        }
        try {
            Runtime.getRuntime().addShutdownHook(new Thread(() -> {
                stopping = true;
                Background worker = background;
                if (worker != null) {
                    worker.closeAndWait(CLOSE_WAIT_MILLIS);
                }
            }, WORKER_NAME + "-close"));
            closeHookInstalled = true;
        } catch (IllegalStateException | SecurityException ignored) {
            closeHookInstalled = true;
        }
    }

    private static Cycle advance(String absoluteRoot, String preferredSession)
            throws IOException {
        Path root = requireRoot(absoluteRoot);
        synchronized (LOCK) {
            Path console = root.resolve("console.txt");
            try {
                return advanceLocked(root, console, preferredSession);
            } catch (NoSuchFileException | AccessDeniedException failure) {
                if (Files.isRegularFile(console, LinkOption.NOFOLLOW_LINKS)) {
                    throw failure;
                }
                throw new IOException("console_not_found", failure);
            }
        }
    }

    private static Cycle advanceLocked(Path root, Path console,
            String preferredSession) throws IOException {
        SessionState state = ensureSession(root, preferredSession);
        if (!Files.isRegularFile(console, LinkOption.NOFOLLOW_LINKS)) {
            throw new IOException("console_not_found");
        }
        String fileKey = fileKey(console);
        long size = Files.size(console);
        if (size < state.cursor || !sameKey(state.fileKey, fileKey)) {
            finishTail(state);
            persistSession(state);
            closeChannel(state);
            state = openSession(root, console, fileKey,
                    UUID.randomUUID().toString());
            current = state;
            size = Files.size(console);
        }
        long writtenBefore = state.written;
        long available = size - state.cursor;
        int readSize = (int) Math.min(Math.max(0L, available),
                MAX_REFRESH_BYTES);
        SessionSnapshot snapshot = new SessionSnapshot(state);
        try {
            ensureRetentionReady(state);
            boolean changed = false;
            if (readSize > 0) {
                byte[] bytes = read(state, state.cursor, readSize);
                accept(state, bytes);
                state.cursor += bytes.length;
                state.lastInputAtNanos = System.nanoTime();
                changed = true;
            } else if ((state.block != null || state.pending.length > 0)
                    && state.lastInputAtNanos > 0L
                    && System.nanoTime() - state.lastInputAtNanos
                            >= QUIESCENT_BLOCK_NANOS) {
                finishTail(state);
                changed = true;
            }
            if (changed) {
                persistSession(state);
            }
        } catch (IOException | RuntimeException failure) {
            snapshot.restore(state);
            state.ledgerReady = false;
            throw failure;
        }
        return new Cycle(state.id, value(state.build),
                value(state.revision), state.written,
                state.written - writtenBefore, state.cursor,
                state.pending.length, state.block != null,
                available > readSize, state.truncated);
    }

    static String list(String absoluteRoot, String sessionId)
            throws IOException {
        Path root = requireRoot(absoluteRoot);
        Path session = locateSession(root, sessionId);
        Path events = session.resolve(EVENTS_NAME);
        if (!Files.isDirectory(events, LinkOption.NOFOLLOW_LINKS)) {
            return "ok|contract=" + CONTRACT_VERSION + "|count=0";
        }
        List<String> names = new ArrayList<>();
        try (var stream = Files.list(events)) {
            stream.filter(path -> Files.isRegularFile(path,
                            LinkOption.NOFOLLOW_LINKS))
                    .filter(path -> path.getFileName().toString()
                            .endsWith(".json"))
                    .sorted()
                    .forEach(path -> {
                        try {
                            validateEvent(path, sessionId);
                            names.add(path.getFileName().toString());
                        } catch (IOException failure) {
                            throw new EvidenceListingFailure(failure);
                        }
                    });
        } catch (EvidenceListingFailure failure) {
            throw failure.cause;
        }
        StringBuilder result = new StringBuilder("ok|contract=")
                .append(CONTRACT_VERSION).append("|count=")
                .append(names.size());
        for (String name : names) {
            result.append("\n").append(name);
        }
        return result.toString();
    }

    






    static String plainByGroup(String absoluteRoot, String sessionId,
            String group, String vocabulary, String context)
            throws IOException {
        return reportByGroup(absoluteRoot, sessionId, group, vocabulary,
                context, false);
    }

    static String shortByGroup(String absoluteRoot, String sessionId,
            String group, String vocabulary, String context)
            throws IOException {
        return reportByGroup(absoluteRoot, sessionId, group, vocabulary,
                context, true);
    }

    private static String reportByGroup(String absoluteRoot, String sessionId,
            String group, String vocabulary, String context, boolean brief)
            throws IOException {
        Path root = requireRoot(absoluteRoot);
        Path events = locateSession(root, sessionId).resolve(EVENTS_NAME);
        if (group == null || group.isBlank()
                || !Files.isDirectory(events, LinkOption.NOFOLLOW_LINKS)) {
            return "";
        }
        List<Path> found = new ArrayList<>();
        try (var stream = Files.list(events)) {
            stream.filter(path -> path.getFileName().toString()
                            .endsWith(".json"))
                    .filter(path -> Files.isRegularFile(path,
                            LinkOption.NOFOLLOW_LINKS))
                    .sorted()
                    .forEach(path -> {
                        try {
                            validateEvent(path, sessionId);
                            found.add(path);
                        } catch (IOException failure) {
                            throw new EvidenceListingFailure(failure);
                        }
                    });
        } catch (EvidenceListingFailure failure) {
            throw failure.cause;
        }
        
        
        
        
        
        String needle = "\"group\": \"" + escape(group) + "\"";
        String first = null;
        List<String> callers = new ArrayList<>();
        int seen = 0;
        for (Path path : found) {
            String json = Files.readString(path, StandardCharsets.UTF_8);
            if (!json.contains(needle)) {
                continue;
            }
            seen++;
            if (first == null) {
                first = json;
            }
            for (String caller : ManagerIncidentReport.array(json, "callers")) {
                if (!callers.contains(caller)) {
                    callers.add(caller);
                }
            }
        }
        if (first == null) {
            return "";
        }
        StringBuilder merged = new StringBuilder(value(context));
        if (merged.length() > 0 && merged.charAt(merged.length() - 1) != '\n') {
            merged.append('\n');
        }
        merged.append("occurrences=").append(seen).append('\n');
        if (!callers.isEmpty()) {
            merged.append("group.callers=").append(String.join(", ", callers))
                    .append('\n');
        }
        return brief ? ManagerIncidentReport.shortReport(first,
                merged.toString())
                : ManagerIncidentReport.plain(first, vocabulary,
                merged.toString());
    }

    static String read(String absoluteRoot, String sessionId, String evidenceId)
            throws IOException {
        Path root = requireRoot(absoluteRoot);
        Path session = locateSession(root, sessionId);
        if (evidenceId == null || !evidenceId.matches(
                "ev_[0-9a-f-]{36}_[0-9]{6}_[0-9a-f]{16}\\.json")) {
            throw new IOException("evidence_id_invalid");
        }
        Path evidence = session.resolve(EVENTS_NAME).resolve(evidenceId)
                .normalize();
        Path home = session.resolve(EVENTS_NAME).toAbsolutePath().normalize();
        if (!evidence.startsWith(home)
                || !Files.isRegularFile(evidence, LinkOption.NOFOLLOW_LINKS)) {
            throw new IOException("evidence_not_found");
        }
        validateEvent(evidence, sessionId);
        return Files.readString(evidence, StandardCharsets.UTF_8);
    }

    static void resetForTest() {
        closeBackgroundForTest();
        synchronized (LOCK) {
            closeChannel(current);
            current = null;
            retentionLimits = DEFAULT_RETENTION;
        }
    }

    static void setRetentionLimitsForTest(int sessions, long events,
            long bytes) {
        if (sessions < 1 || events < 1 || bytes < 1) {
            throw new IllegalArgumentException("retention_limit_invalid");
        }
        closeBackgroundForTest();
        synchronized (LOCK) {
            closeChannel(current);
            current = null;
            retentionLimits = new RetentionLimits(sessions, events, bytes);
        }
    }

    static void closeBackgroundForTest() {
        synchronized (BACKGROUND_LOCK) {
            Background worker = background;
            background = null;
            if (worker != null) {
                worker.closeAndWait(CLOSE_WAIT_MILLIS);
            }
        }
    }

    private static Path requireRoot(String absoluteRoot) throws IOException {
        if (absoluteRoot == null || absoluteRoot.isBlank()) {
            throw new IOException("root_path_empty");
        }
        Path root = Path.of(absoluteRoot).toAbsolutePath().normalize();
        if (!Files.isDirectory(root, LinkOption.NOFOLLOW_LINKS)) {
            throw new IOException("root_not_a_directory");
        }
        return root;
    }

    private static SessionState ensureSession(Path root,
            String preferredSession) throws IOException {
        Path console = root.resolve("console.txt");
        if (current == null || !current.root.equals(root)) {
            SessionState opened = openSession(root, console,
                    Files.isRegularFile(console, LinkOption.NOFOLLOW_LINKS)
                            ? fileKey(console) : "",
                    preferredSession == null ? UUID.randomUUID().toString()
                            : preferredSession);
            closeChannel(current);
            current = opened;
        }
        return current;
    }

    private static SessionState openSession(Path root, Path console,
            String fileKey, String id) throws IOException {
        Path sessions = ensureLedgerSessions(root);
        Path home = sessions.resolve(id);
        Files.createDirectory(home);
        Files.createDirectory(home.resolve(EVENTS_NAME));
        SessionState state = new SessionState(id, root, console, home, fileKey);
        try {
            persistSession(state);
            ensureRetentionReady(state);
            return state;
        } catch (IOException | RuntimeException failure) {
            try {
                deleteTreeNoFollow(home);
            } catch (IOException cleanup) {
                failure.addSuppressed(cleanup);
            }
            throw failure;
        }
    }

    private static Path ensureLedgerSessions(Path root) throws IOException {
        Path errorLog = ensurePlainDirectory(root.resolve(LOG_ROOT_NAME));
        Path ledger = ensurePlainDirectory(errorLog.resolve(LEDGER_NAME));
        return ensurePlainDirectory(ledger.resolve(SESSIONS_NAME));
    }

    private static Path ensurePlainDirectory(Path path) throws IOException {
        if (!Files.exists(path, LinkOption.NOFOLLOW_LINKS)) {
            Files.createDirectory(path);
        }
        BasicFileAttributes attributes = Files.readAttributes(path,
                BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
        if (!attributes.isDirectory() || attributes.isSymbolicLink()) {
            throw new IOException("incident_retention_reparse_refused");
        }
        return path;
    }

    private static boolean plainDirectory(Path path) throws IOException {
        if (!Files.exists(path, LinkOption.NOFOLLOW_LINKS)) {
            return false;
        }
        BasicFileAttributes attributes = Files.readAttributes(path,
                BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
        return attributes.isDirectory() && !attributes.isSymbolicLink();
    }

    private static boolean plainFile(Path path) throws IOException {
        if (!Files.exists(path, LinkOption.NOFOLLOW_LINKS)) {
            return false;
        }
        BasicFileAttributes attributes = Files.readAttributes(path,
                BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
        return attributes.isRegularFile() && !attributes.isSymbolicLink();
    }

    private static void ensureRetentionReady(SessionState state)
            throws IOException {
        if (!state.ledgerReady) {
            enforceRetention(state, 0L, 0L);
        }
    }

    private static boolean reserveRetention(SessionState state,
            long additionalEvents, long additionalBytes) throws IOException {
        ensureRetentionReady(state);
        if (state.truncated) {
            return false;
        }
        if (state.ledgerSessions <= retentionLimits.sessions
                && safeAdd(state.ledgerEvents, additionalEvents)
                        <= retentionLimits.events
                && safeAdd(state.ledgerBytes, additionalBytes)
                        <= retentionLimits.bytes) {
            return true;
        }
        enforceRetention(state, additionalEvents, additionalBytes);
        return !state.truncated;
    }

    private static void enforceRetention(SessionState state,
            long additionalEvents, long additionalBytes) throws IOException {
        Path sessions = ensureLedgerSessions(state.root);
        Path ledger = sessions.getParent();
        recoverRetention(ledger, sessions);
        LedgerUsage usage = inspectLedger(sessions);
        long projectedSessions = usage.sessions.size();
        long projectedEvents = safeAdd(usage.events, additionalEvents);
        long projectedBytes = safeAdd(usage.bytes, additionalBytes);
        List<SessionUsage> candidates = new ArrayList<>();
        for (SessionUsage session : usage.sessions) {
            if (!session.home.equals(state.home)) {
                candidates.add(session);
            }
        }
        candidates.sort(Comparator.comparingLong(
                (SessionUsage session) -> session.modified)
                .thenComparing(session -> session.id));
        List<SessionUsage> removals = new ArrayList<>();
        for (SessionUsage candidate : candidates) {
            if (withinRetention(projectedSessions, projectedEvents,
                    projectedBytes)) {
                break;
            }
            removals.add(candidate);
            projectedSessions--;
            projectedEvents -= candidate.events;
            projectedBytes -= candidate.bytes;
        }
        boolean fits = withinRetention(projectedSessions, projectedEvents,
                projectedBytes);
        commitRetention(ledger, sessions, removals);
        long removedEvents = 0L;
        long removedBytes = 0L;
        for (SessionUsage removal : removals) {
            removedEvents = safeAdd(removedEvents, removal.events);
            removedBytes = safeAdd(removedBytes, removal.bytes);
        }
        state.ledgerSessions = usage.sessions.size() - removals.size();
        state.ledgerEvents = Math.max(0L, usage.events - removedEvents);
        state.ledgerBytes = Math.max(0L, usage.bytes - removedBytes);
        state.ledgerReady = true;
        if (!fits) {
            state.truncated = true;
        }
    }

    private static boolean withinRetention(long sessions, long events,
            long bytes) {
        return sessions <= retentionLimits.sessions
                && events <= retentionLimits.events
                && bytes <= retentionLimits.bytes;
    }

    private static long safeAdd(long left, long right) {
        if (left < 0L || right < 0L || Long.MAX_VALUE - left < right) {
            return Long.MAX_VALUE;
        }
        return left + right;
    }

    private static LedgerUsage inspectLedger(Path sessions)
            throws IOException {
        List<SessionUsage> found = new ArrayList<>();
        long events = 0L;
        long bytes = 0L;
        try (var stream = Files.list(sessions)) {
            for (Path path : stream.toList()) {
                checkStopping();
                String id = path.getFileName().toString();
                if (!id.matches("[0-9a-f-]{36}") || !plainDirectory(path)) {
                    throw new IOException("incident_retention_ledger_invalid");
                }
                SessionUsage usage = inspectSession(path, id);
                found.add(usage);
                events = safeAdd(events, usage.events);
                bytes = safeAdd(bytes, usage.bytes);
            }
        }
        return new LedgerUsage(found, events, bytes);
    }

    private static SessionUsage inspectSession(Path session, String sessionId)
            throws IOException {
        validateSession(session, sessionId);
        Path metadata = session.resolve(SESSION_NAME);
        Path events = session.resolve(EVENTS_NAME);
        cleanupStaleSessionPartial(metadata);
        try (var stream = Files.list(session)) {
            for (Path path : stream.toList()) {
                String name = path.getFileName().toString();
                if (!name.equals(SESSION_NAME) && !name.equals(EVENTS_NAME)) {
                    throw new IOException("incident_retention_session_invalid");
                }
            }
        }
        long count = 0L;
        long bytes = Files.size(metadata);
        String prefix = "ev_" + sessionId + "_";
        try (var stream = Files.list(events)) {
            for (Path event : stream.toList()) {
                checkStopping();
                String name = event.getFileName().toString();
                if (!name.startsWith(prefix) || !name.matches(
                        "ev_[0-9a-f-]{36}_[0-9]{6}_[0-9a-f]{16}\\.json")) {
                    throw new IOException("incident_retention_event_invalid");
                }
                validateEvent(event, sessionId);
                count++;
                bytes = safeAdd(bytes, Files.size(event));
            }
        }
        long modified = Files.getLastModifiedTime(metadata,
                LinkOption.NOFOLLOW_LINKS).toMillis();
        return new SessionUsage(sessionId, session, count, bytes, modified);
    }

    private static void cleanupStaleSessionPartial(Path metadata)
            throws IOException {
        Path staged = metadata.resolveSibling(metadata.getFileName() + ".partial");
        if (!Files.exists(staged, LinkOption.NOFOLLOW_LINKS)) {
            return;
        }
        if (!plainFile(staged) || !plainFile(metadata)) {
            throw new IOException("incident_retention_session_invalid");
        }
        Files.delete(staged);
    }

    private static void commitRetention(Path ledger, Path sessions,
            List<SessionUsage> removals) throws IOException {
        if (removals.isEmpty()) {
            return;
        }
        Path transaction = ledger.resolve(RETENTION_NAME);
        if (Files.exists(transaction, LinkOption.NOFOLLOW_LINKS)) {
            throw new IOException("incident_retention_pending");
        }
        Files.createDirectory(transaction);
        boolean committed = false;
        try {
            for (SessionUsage removal : removals) {
                moveNoReplace(removal.home,
                        transaction.resolve(removal.home.getFileName()));
            }
            writeAtomically(transaction.resolve(RETENTION_COMMITTED),
                    RETENTION_COMMITTED + "\n");
            committed = true;
            cleanupCommittedRetention(transaction);
        } catch (IOException failure) {
            if (!committed) {
                try {
                    rollbackRetention(transaction, sessions);
                } catch (IOException rollback) {
                    failure.addSuppressed(rollback);
                }
            }
            throw new IOException("incident_retention_failed", failure);
        }
    }

    private static void recoverRetention(Path ledger, Path sessions)
            throws IOException {
        Path transaction = ledger.resolve(RETENTION_NAME);
        if (!Files.exists(transaction, LinkOption.NOFOLLOW_LINKS)) {
            return;
        }
        if (!plainDirectory(transaction)) {
            throw new IOException("incident_retention_reparse_refused");
        }
        Path marker = transaction.resolve(RETENTION_COMMITTED);
        if (Files.exists(marker, LinkOption.NOFOLLOW_LINKS)) {
            if (!plainFile(marker) || !Files.readString(marker,
                    StandardCharsets.UTF_8).equals(RETENTION_COMMITTED + "\n")) {
                throw new IOException("incident_retention_transaction_invalid");
            }
            cleanupCommittedRetention(transaction);
        } else {
            rollbackRetention(transaction, sessions);
        }
    }

    private static void rollbackRetention(Path transaction, Path sessions)
            throws IOException {
        if (!Files.exists(transaction, LinkOption.NOFOLLOW_LINKS)) {
            return;
        }
        List<Path> entries;
        try (var stream = Files.list(transaction)) {
            entries = stream.sorted().toList();
        }
        for (Path entry : entries) {
            String name = entry.getFileName().toString();
            if (name.equals(RETENTION_COMMITTED + ".partial")) {
                if (!plainFile(entry)) {
                    throw new IOException(
                            "incident_retention_transaction_invalid");
                }
                Files.delete(entry);
                continue;
            }
            if (!name.matches("[0-9a-f-]{36}")
                    || !plainDirectory(entry)) {
                throw new IOException("incident_retention_transaction_invalid");
            }
            inspectSession(entry, name);
            Path target = sessions.resolve(name);
            if (Files.exists(target, LinkOption.NOFOLLOW_LINKS)) {
                throw new IOException("incident_retention_recovery_conflict");
            }
            moveNoReplace(entry, target);
        }
        if (!directoryEmpty(transaction)) {
            throw new IOException("incident_retention_transaction_invalid");
        }
        Files.delete(transaction);
    }

    private static void cleanupCommittedRetention(Path transaction)
            throws IOException {
        List<Path> entries;
        try (var stream = Files.list(transaction)) {
            entries = stream.sorted().toList();
        }
        for (Path entry : entries) {
            String name = entry.getFileName().toString();
            if (name.equals(RETENTION_COMMITTED)
                    || name.equals(RETENTION_COMMITTED + ".partial")) {
                if (!plainFile(entry)) {
                    throw new IOException(
                            "incident_retention_transaction_invalid");
                }
                continue;
            }
            if (!name.matches("[0-9a-f-]{36}")
                    || !plainDirectory(entry)) {
                throw new IOException("incident_retention_transaction_invalid");
            }
            deleteTreeNoFollow(entry);
        }
        Files.deleteIfExists(transaction.resolve(
                RETENTION_COMMITTED + ".partial"));
        Files.deleteIfExists(transaction.resolve(RETENTION_COMMITTED));
        if (!directoryEmpty(transaction)) {
            throw new IOException("incident_retention_transaction_invalid");
        }
        Files.delete(transaction);
    }

    private static void moveNoReplace(Path source, Path target)
            throws IOException {
        try {
            Files.move(source, target, StandardCopyOption.ATOMIC_MOVE);
        } catch (AtomicMoveNotSupportedException unsupported) {
            Files.move(source, target);
        }
    }

    private static boolean directoryEmpty(Path directory) throws IOException {
        try (var stream = Files.list(directory)) {
            return stream.findAny().isEmpty();
        }
    }

    private static void deleteTreeNoFollow(Path root) throws IOException {
        if (!Files.exists(root, LinkOption.NOFOLLOW_LINKS)) {
            return;
        }
        Files.walkFileTree(root, new SimpleFileVisitor<Path>() {
            @Override
            public FileVisitResult preVisitDirectory(Path directory,
                    BasicFileAttributes attributes) throws IOException {
                if (!attributes.isDirectory() || attributes.isSymbolicLink()) {
                    throw new IOException(
                            "incident_retention_reparse_refused");
                }
                return FileVisitResult.CONTINUE;
            }

            @Override
            public FileVisitResult visitFile(Path file,
                    BasicFileAttributes attributes) throws IOException {
                if (!attributes.isRegularFile() || attributes.isSymbolicLink()) {
                    throw new IOException(
                            "incident_retention_reparse_refused");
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

    private static Path locateSession(Path root, String sessionId)
            throws IOException {
        if (sessionId == null || !sessionId.matches("[0-9a-f-]{36}")) {
            throw new IOException("session_id_invalid");
        }
        Path session = root.resolve(LOG_ROOT_NAME).resolve(LEDGER_NAME)
                .resolve(SESSIONS_NAME).resolve(sessionId).normalize();
        Path sessions = root.resolve(LOG_ROOT_NAME).resolve(LEDGER_NAME)
                .resolve(SESSIONS_NAME).toAbsolutePath().normalize();
        if (!session.startsWith(sessions)
                || !Files.isDirectory(session, LinkOption.NOFOLLOW_LINKS)) {
            throw new IOException("session_not_found");
        }
        validateSession(session, sessionId);
        return session;
    }

    private static void validateSession(Path session, String sessionId)
            throws IOException {
        Path metadata = session.resolve(SESSION_NAME);
        Path events = session.resolve(EVENTS_NAME);
        if (!Files.isRegularFile(metadata, LinkOption.NOFOLLOW_LINKS)
                || Files.size(metadata) > MAX_SESSION_BYTES
                || !Files.isDirectory(events, LinkOption.NOFOLLOW_LINKS)) {
            throw new IOException("session_corrupt");
        }
        String json = Files.readString(metadata, StandardCharsets.UTF_8);
        if (!json.contains("\"schema_version\": \"" + SCHEMA_VERSION
                + "\"")
                || !json.contains("\"session_id\": \"" + sessionId
                        + "\"")
                || !json.contains("\"cursor_byte\":")
                || !json.contains("\"evidence_count\":")
                || !json.contains("\"pending_base64\": \"")) {
            throw new IOException("session_corrupt");
        }
        String pendingPrefix = "\"pending_base64\": \"";
        int pending = json.indexOf(pendingPrefix);
        int start = pending < 0 ? -1 : pending + pendingPrefix.length();
        int end = start < 0 ? -1 : json.indexOf('"', start);
        if (start < 0 || end < start) {
            throw new IOException("session_corrupt");
        }
        try {
            Base64.getDecoder().decode(json.substring(start, end));
        } catch (IllegalArgumentException failure) {
            throw new IOException("session_corrupt", failure);
        }
    }

    private static void validateEvent(Path event, String sessionId)
            throws IOException {
        if (!Files.isRegularFile(event, LinkOption.NOFOLLOW_LINKS)
                || Files.size(event) > MAX_EVENT_BYTES) {
            throw new IOException("evidence_event_corrupt");
        }
        String json = Files.readString(event, StandardCharsets.UTF_8);
        if (!json.contains("\"schema_version\": \"" + SCHEMA_VERSION
                + "\"")
                || !json.contains("\"session_id\": \"" + sessionId
                        + "\"")
                || !json.contains("\"evidence_id\": \"")
                || !json.contains("\"raw_lines\": [")) {
            throw new IOException("evidence_event_corrupt");
        }
    }

    private static final class EvidenceListingFailure
            extends RuntimeException {
        private static final long serialVersionUID = 1L;
        private final IOException cause;

        private EvidenceListingFailure(IOException cause) {
            this.cause = cause;
        }
    }

    private static String fileKey(Path path) throws IOException {
        BasicFileAttributes attributes = Files.readAttributes(path,
                BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
        Object key = attributes.fileKey();
        return key == null ? "" : key.toString();
    }

    private static boolean sameKey(String left, String right) {
        return left == null || right == null || left.isEmpty() || right.isEmpty()
                || left.equals(right);
    }

    private static byte[] read(SessionState state, long offset, int requested)
            throws IOException {
        ByteBuffer buffer = ByteBuffer.allocate(requested);
        try {
            if (state.channel == null || !state.channel.isOpen()) {
                state.channel = FileChannel.open(state.console,
                        StandardOpenOption.READ);
            }
            long position = offset;
            while (buffer.hasRemaining()) {
                int count = state.channel.read(buffer, position);
                if (count <= 0) {
                    break;
                }
                position += count;
            }
        } catch (IOException | RuntimeException failure) {
            closeChannel(state);
            throw failure;
        }
        return Arrays.copyOf(buffer.array(), buffer.position());
    }

    private static void closeChannel(SessionState state) {
        if (state == null || state.channel == null) {
            return;
        }
        try {
            state.channel.close();
        } catch (IOException ignored) {
        }
        state.channel = null;
    }

    private static void accept(SessionState state, byte[] incoming)
            throws IOException {
        byte[] merged = new byte[state.pending.length + incoming.length];
        System.arraycopy(state.pending, 0, merged, 0, state.pending.length);
        System.arraycopy(incoming, 0, merged, state.pending.length,
                incoming.length);
        int start = 0;
        for (int index = 0; index < merged.length; index++) {
            if (merged[index] != '\n') {
                continue;
            }
            int end = index;
            if (end > start && merged[end - 1] == '\r') {
                end--;
            }
            String line = new String(merged, start, end - start,
                    StandardCharsets.UTF_8);
            acceptLine(state, line);
            state.line++;
            start = index + 1;
        }
        state.pending = Arrays.copyOfRange(merged, start, merged.length);
    }

    private static void finishTail(SessionState state) throws IOException {
        if (state.pending.length > 0) {
            String line = new String(state.pending, StandardCharsets.UTF_8);
            state.pending = new byte[0];
            acceptLine(state, line);
            state.line++;
        }
        if (state.block != null) {
            writeEvidence(state);
        }
    }

    private static void acceptLine(SessionState state, String line)
            throws IOException {
        checkStopping();
        captureBuild(state, line);
        String loaded = ManagerDiagnosticsService.loadedModId(line);
        if (!loaded.isEmpty()) {
            state.lastLoad = loaded;
            state.lastLoadLine = state.line + 1;
        }
        boolean error = startsRecord(line, "ERROR");
        boolean opens = error
                || ManagerDiagnosticsService.opensAsModWarning(line);
        boolean boundary = startsRecord(line, "LOG")
                || startsRecord(line, "WARN")
                || (error && !continuesLuaFailure(state.started, line));
        if (state.block != null && boundary) {
            writeEvidence(state);
        }
        if (state.block == null && opens) {
            state.block = new ArrayList<>();
            state.started = line;
            state.startLine = state.line + 1;
            state.blockLoad = ManagerDiagnosticsService.startsModBlock(line)
                    && ManagerDiagnosticsService.lookbackReaches(
                            state.lastLoadLine, state.startLine)
                    ? state.lastLoad : "";
        }
        if (state.block != null) {
            state.block.add(line);
            if (state.block.size() >= 400) {
                writeEvidence(state);
            }
        }
    }

    private static boolean startsRecord(String line, String marker) {
        return line.startsWith(marker) && line.length() > marker.length();
    }

    private static boolean continuesLuaFailure(String started, String line) {
        return started != null && started.contains("dumping Lua stack trace")
                && line.contains("Exception thrown");
    }

    







    private static void captureBuild(SessionState state, String line) {
        if (!state.build.isEmpty()) {
            return;
        }
        Matcher banner = GAME_BANNER.matcher(line);
        if (banner.find()) {
            state.build = banner.group(1);
            state.revision = banner.group(2);
        }
    }

    






    private static String interpretation(String block,
            ManagerDiagnosticOwnerResolver.Owner loadOwner) {
        ManagerDiagnosticOwnerResolver.Owner owner =
                ManagerDiagnosticsService.resolveOwner(block, loadOwner);
        String[] blame = ManagerDiagnosticsService.attribute(block, owner);
        ManagerDiagnosticsService.Forensic forensic =
                ManagerDiagnosticsService.forensic(block, blame, owner);
        List<String> callers = new ArrayList<>();
        String caller = ManagerDiagnosticsService.requireSource(block);
        if (!caller.isEmpty()) {
            callers.add(caller);
        }
        return "  \"origin\": \"" + escape(blame[0]) + "\",\n"
                + "  \"mod\": \"" + escape(blame[1]) + "\",\n"
                + "  \"passers_by\": \"" + escape(blame[2]) + "\",\n"
                + "  \"workshop_id\": \"" + escape(blame[3]) + "\",\n"
                + "  \"signature\": \"" + escape(forensic.signature()) + "\",\n"
                + "  \"impact\": \"" + escape(forensic.impact()) + "\",\n"
                + "  \"confidence\": \"" + escape(forensic.confidence()) + "\",\n"
                + "  \"recommended_action\": \""
                + escape(forensic.action()) + "\",\n"
                + "  \"subsystem\": \"" + escape(forensic.subsystem()) + "\",\n"
                + "  \"primary_file\": \"" + escape(forensic.file()) + "\",\n"
                + "  \"primary_line\": " + forensic.line() + ",\n"
                + "  \"primary_symbol\": \"" + escape(forensic.symbol()) + "\",\n"
                + "  \"attribution_reason\": \""
                + escape(forensic.ownerReason()) + "\",\n"
                + "  \"group\": \"" + escape(
                        ManagerDiagnosticsService.groupKey(block, blame))
                + "\",\n"
                + "  \"recovery\": \"" + escape(
                        ManagerDiagnosticsService.recovery(block)) + "\",\n"
                + "  \"needs\": \"" + escape(
                        ManagerDiagnosticsService.requireTarget(block))
                + "\",\n"
                + "  \"callers\": " + jsonArray(callers) + ",\n"
                + "  \"summary\": \"" + escape(
                        ManagerDiagnosticsService.firstMeaningfulLine(block))
                + "\",\n";
    }

    private static void writeEvidence(SessionState state) throws IOException {
        checkStopping();
        if (state.block == null || state.block.isEmpty()) {
            state.block = null;
            state.started = "";
            return;
        }
        String original = String.join("\n", state.block);
        if (ManagerDiagnosticsService.isLuaDebugScaffolding(original)) {
            state.block = null;
            state.started = "";
            return;
        }
        Redaction redacted = redact(original);
        ManagerDiagnosticOwnerResolver.Owner loadOwner =
                ManagerDiagnosticsService.loadLineOwner(redacted.value,
                        state.blockLoad);
        String fingerprint = ManagerDiagnosticsService.fingerprint(
                redacted.value, loadOwner);
        int seenBefore = state.perFingerprint.getOrDefault(fingerprint, 0);
        boolean unseen = !state.perFingerprint.containsKey(fingerprint);
        if (state.truncated || seenBefore >= MAX_EVENTS_PER_FINGERPRINT
                || (unseen && state.perFingerprint.size()
                        >= MAX_TRACKED_FINGERPRINTS)) {
            suppress(state);
            return;
        }
        state.sequence++;
        String hash = sha256(original);
        String name = String.format(Locale.ROOT, "ev_%s_%06d_%s.json",
                state.id, state.sequence, hash.substring(0, 16));
        Path target = state.home.resolve(EVENTS_NAME).resolve(name);
        String json = "{\n"
                + "  \"schema_version\": \"" + SCHEMA_VERSION + "\",\n"
                + "  \"evidence_id\": \"" + name + "\",\n"
                + "  \"session_id\": \"" + state.id + "\",\n"
                + "  \"sequence\": " + state.sequence + ",\n"
                + "  \"kind\": \"console_block\",\n"
                + "  \"logger_level\": \"" + escape(level(state.started)) + "\",\n"
                + "  \"source_locator\": \"%ZOMBOID%/console.txt#line:"
                + state.startLine + "-" + state.line + "\",\n"
                + "  \"captured_at\": \"" + Instant.now() + "\",\n"
                + "  \"source_timestamp\": null,\n"
                + "  \"game_build\": \"" + escape(value(state.build)) + "\",\n"
                + "  \"game_revision\": \"" + escape(value(state.revision)) + "\",\n"
                + "  \"source_sha256\": \"" + hash + "\",\n"
                + "  \"redacted_sha256\": \"" + sha256(redacted.value) + "\",\n"
                + "  \"redactions\": " + jsonArray(redacted.kinds) + ",\n"
                + interpretation(redacted.value, loadOwner)
                + "  \"raw_lines\": " + jsonArray(Arrays.asList(
                redacted.value.split("\\n", -1))) + "\n"
                + "}\n";
        long bytes = json.getBytes(StandardCharsets.UTF_8).length;
        if (!reserveRetention(state, 1L, bytes)) {
            state.sequence--;
            suppress(state);
            return;
        }
        writeAtomically(target, json);
        state.perFingerprint.put(fingerprint, seenBefore + 1);
        state.written++;
        state.ledgerEvents = safeAdd(state.ledgerEvents, 1L);
        state.ledgerBytes = safeAdd(state.ledgerBytes, bytes);
        state.block = null;
        state.started = "";
        state.blockLoad = "";
    }

    private static void suppress(SessionState state) {
        state.suppressed++;
        state.block = null;
        state.started = "";
        state.blockLoad = "";
    }

    private static String level(String line) {
        if (startsRecord(line, "WARN")) {
            return "WARN";
        }
        if (startsRecord(line, "ERROR")) {
            return "ERROR";
        }
        return "UNKNOWN";
    }

    private static Redaction redact(String original) {
        Set<String> kinds = new LinkedHashSet<>();
        String value = ManagerDiagnosticsService.redact(original, kinds);
        return new Redaction(value, kinds);
    }

    private static String sha256(String text) throws IOException {
        try {
            byte[] bytes = MessageDigest.getInstance("SHA-256")
                    .digest(text.getBytes(StandardCharsets.UTF_8));
            StringBuilder result = new StringBuilder(bytes.length * 2);
            for (byte value : bytes) {
                result.append(String.format(Locale.ROOT, "%02x", value));
            }
            return result.toString();
        } catch (NoSuchAlgorithmException failure) {
            throw new IOException("sha256_unavailable", failure);
        }
    }

    private static void persistSession(SessionState state) throws IOException {
        String json = "{\n"
                + "  \"schema_version\": \"" + SCHEMA_VERSION + "\",\n"
                + "  \"session_id\": \"" + state.id + "\",\n"
                + "  \"created_at\": \"" + state.createdAt + "\",\n"
                + "  \"console_locator\": \"%ZOMBOID%/console.txt\",\n"
                + "  \"console_file_key\": \"" + escape(value(state.fileKey)) + "\",\n"
                + "  \"cursor_byte\": " + state.cursor + ",\n"
                + "  \"line_number\": " + state.line + ",\n"
                + "  \"game_build\": \"" + escape(value(state.build)) + "\",\n"
                + "  \"game_revision\": \"" + escape(value(state.revision)) + "\",\n"
                + "  \"evidence_count\": " + state.sequence + ",\n"
                + "  \"suppressed_events\": " + state.suppressed + ",\n"
                + "  \"truncated\": " + state.truncated + ",\n"
                + "  \"pending_base64\": \"" + Base64.getEncoder()
                .encodeToString(state.pending) + "\"\n"
                + "}\n";
        writeAtomically(state.home.resolve(SESSION_NAME), json);
    }

    private static void writeAtomically(Path target, String content)
            throws IOException {
        Path staged = target.resolveSibling(target.getFileName() + ".partial");
        Files.writeString(staged, content, StandardCharsets.UTF_8);
        try {
            Files.move(staged, target, StandardCopyOption.REPLACE_EXISTING,
                    StandardCopyOption.ATOMIC_MOVE);
        } catch (AtomicMoveNotSupportedException ignored) {
            Files.move(staged, target, StandardCopyOption.REPLACE_EXISTING);
        }
    }

    private static String jsonArray(Iterable<String> values) {
        StringBuilder result = new StringBuilder("[");
        boolean first = true;
        for (String value : values) {
            if (!first) {
                result.append(',');
            }
            result.append('"').append(escape(value)).append('"');
            first = false;
        }
        return result.append(']').toString();
    }

    private static String escape(String text) {
        StringBuilder result = new StringBuilder();
        for (int index = 0; index < text.length(); index++) {
            char current = text.charAt(index);
            switch (current) {
                case '\\' -> result.append("\\\\");
                case '"' -> result.append("\\\"");
                case '\n' -> result.append("\\n");
                case '\r' -> result.append("\\r");
                case '\t' -> result.append("\\t");
                default -> {
                    if (current < 0x20) {
                        result.append(String.format(Locale.ROOT, "\\u%04x",
                                (int) current));
                    } else {
                        result.append(current);
                    }
                }
            }
        }
        return result.toString();
    }

    private static String value(String text) {
        return text == null || text.isBlank() ? "unknown" : text;
    }

    private static final class SessionState {
        private final String id;
        private final Path root;
        private final Path console;
        private final Path home;
        private final Instant createdAt;
        private String fileKey;
        private long cursor;
        private long line;
        private long sequence;
        private long written;
        private String build = "";
        private String revision = "";
        private byte[] pending = new byte[0];
        private List<String> block;
        private String started = "";
        private long startLine;
        private long lastInputAtNanos;
        private boolean ledgerReady;
        private long ledgerSessions;
        private long ledgerEvents;
        private long ledgerBytes;
        private boolean truncated;
        private long suppressed;
        private String lastLoad = "";
        private long lastLoadLine;
        private String blockLoad = "";
        private FileChannel channel;
        private final Map<String, Integer> perFingerprint =
                new LinkedHashMap<>();

        private SessionState(String id, Path root, Path console, Path home,
                String fileKey) {
            this.id = id;
            this.root = root;
            this.console = console;
            this.home = home;
            this.fileKey = fileKey;
            this.createdAt = Instant.now();
        }
    }

    private record Redaction(String value, Set<String> kinds) {
    }

    private record RetentionLimits(int sessions, long events, long bytes) {
    }

    private record LedgerUsage(List<SessionUsage> sessions, long events,
            long bytes) {
    }

    private record SessionUsage(String id, Path home, long events, long bytes,
            long modified) {
    }

    private record Cycle(String session, String build, String revision,
            long written, long fresh, long cursor, int pending, boolean open,
            boolean partial, boolean truncated) {

        private String render(long reported) {
            return "ok|contract=" + CONTRACT_VERSION
                    + "|session=" + session
                    + "|build=" + build
                    + "|revision=" + revision
                    + "|new=" + reported
                    + "|cursor=" + cursor
                    + "|pending=" + pending
                    + "|open=" + open
                    + "|partial=" + partial
                    + "|truncated=" + truncated;
        }
    }

    private record TailOutcome(Cycle cycle, boolean failed, String failure) {
    }

    private record ScanRequest(long ticket, String absoluteRoot,
            String environment, String labels, List<String> folders) {
    }

    private record ScanOutcome(long ticket, String result, String rows,
            String coveredSession, long coveredWritten) {
    }

    private static final class Background implements Runnable {
        private final Path root;
        private final String absoluteRoot;
        private final Object signal = new Object();
        private String plannedSession;
        private boolean tailRequested;
        private List<String> tailFolders = List.of();
        private TailOutcome tail;
        private ScanRequest scanQueued;
        private long scanRunning;
        private ScanOutcome scanDone;
        private long lastTicket;
        private boolean closing;
        private String reportedSession;
        private long reportedWritten;
        private Thread thread;

        private Background(Path root, String absoluteRoot,
                String plannedSession) {
            this.root = root;
            this.absoluteRoot = absoluteRoot;
            this.plannedSession = plannedSession;
            this.tail = new TailOutcome(new Cycle(plannedSession, "unknown",
                    "unknown", 0L, 0L, 0L, 0, false, true, false), false,
                    null);
            this.reportedSession = plannedSession;
        }

        private void start() {
            Thread worker = new Thread(this, WORKER_NAME);
            worker.setDaemon(true);
            thread = worker;
            worker.start();
        }

        private String poll(List<String> folders) throws IOException {
            TailOutcome seen;
            ScanOutcome covered;
            synchronized (signal) {
                tailFolders = folders;
                tailRequested = true;
                signal.notifyAll();
                seen = tail;
                covered = scanDone;
            }
            if (seen.failed()) {
                throw new IOException(seen.failure());
            }
            Cycle cycle = seen.cycle();
            long base = cycle.session().equals(reportedSession)
                    ? reportedWritten : 0L;
            if (covered != null
                    && cycle.session().equals(covered.coveredSession())) {
                base = Math.max(base, covered.coveredWritten());
            }
            long fresh = Math.max(0L, cycle.written() - base);
            reportedSession = cycle.session();
            reportedWritten = Math.max(base, cycle.written());
            return cycle.render(fresh);
        }

        private String scanStart(String requestRoot, String environment,
                String labels, List<String> folders) {
            synchronized (signal) {
                lastTicket++;
                scanQueued = new ScanRequest(lastTicket, requestRoot,
                        environment, labels, folders);
                signal.notifyAll();
                return Long.toString(lastTicket);
            }
        }

        private String scanState(long ticket) throws IOException {
            synchronized (signal) {
                if (scanDone != null && scanDone.ticket() == ticket) {
                    return "done";
                }
                if (scanRunning == ticket || (scanQueued != null
                        && scanQueued.ticket() == ticket)) {
                    return "running";
                }
            }
            throw new IOException("diagnostics_scan_unknown");
        }

        private String scanResult(long ticket) throws IOException {
            return finished(ticket).result();
        }

        private String scanRows(long ticket) throws IOException {
            String rows = finished(ticket).rows();
            return rows == null ? "error:diagnostics_scan_unlisted" : rows;
        }

        private ScanOutcome finished(long ticket) throws IOException {
            synchronized (signal) {
                if (scanDone != null && scanDone.ticket() == ticket) {
                    return scanDone;
                }
            }
            throw new IOException("diagnostics_scan_unknown");
        }

        private void close() {
            synchronized (signal) {
                closing = true;
                signal.notifyAll();
            }
        }

        private void closeAndWait(long millis) {
            close();
            Thread worker = thread;
            if (worker == null || worker == Thread.currentThread()) {
                return;
            }
            try {
                worker.join(millis);
            } catch (InterruptedException interrupted) {
                Thread.currentThread().interrupt();
            }
        }

        @Override
        public void run() {
            while (true) {
                boolean doTail;
                List<String> folders;
                ScanRequest scan = null;
                String preferred;
                Cycle seen;
                synchronized (signal) {
                    while (!closing && !tailRequested && scanQueued == null) {
                        try {
                            signal.wait();
                        } catch (InterruptedException interrupted) {
                            return;
                        }
                    }
                    if (closing) {
                        return;
                    }
                    doTail = tailRequested;
                    tailRequested = false;
                    folders = tailFolders;
                    preferred = plannedSession;
                    seen = tail.cycle();
                    if (!doTail) {
                        scan = scanQueued;
                        scanQueued = null;
                        scanRunning = scan.ticket();
                    }
                }
                if (doTail) {
                    TailOutcome outcome = runTail(folders, preferred);
                    synchronized (signal) {
                        plannedSession = null;
                        tail = outcome;
                    }
                    continue;
                }
                ScanOutcome outcome = runScan(scan, seen);
                synchronized (signal) {
                    scanDone = outcome;
                    scanRunning = 0L;
                }
            }
        }

        private TailOutcome runTail(List<String> folders, String preferred) {
            ManagerDiagnosticsService.useModFolders(folders);
            try {
                return new TailOutcome(advance(absoluteRoot, preferred),
                        false, null);
            } catch (Throwable failure) {
                TailOutcome previous;
                synchronized (signal) {
                    previous = tail;
                }
                return new TailOutcome(previous.cycle(), true,
                        failure.getMessage());
            } finally {
                ManagerDiagnosticsService.useModFolders(null);
            }
        }

        private ScanOutcome runScan(ScanRequest request, Cycle covered) {
            ManagerDiagnosticsService.useModFolders(request.folders());
            try {
                String result;
                try {
                    Path scanRoot = ManagerDiagnosticsService
                            .requireZomboidRoot(request.absoluteRoot());
                    result = "ok:" + ManagerDiagnosticsService.scan(scanRoot,
                            request.environment(), request.labels());
                } catch (Throwable failure) {
                    result = "error:" + failure.getMessage();
                }
                String rows = null;
                if (result.startsWith("ok:")) {
                    try {
                        Path listRoot = ManagerDiagnosticsService
                                .requireZomboidRoot(request.absoluteRoot());
                        rows = "ok:" + ManagerDiagnosticsService
                                .listSummary(listRoot);
                    } catch (Throwable failure) {
                        rows = "error:" + failure.getMessage();
                    }
                }
                return new ScanOutcome(request.ticket(), result, rows,
                        covered.session(), covered.written());
            } finally {
                ManagerDiagnosticsService.useModFolders(null);
            }
        }
    }

    private static final class SessionSnapshot {
        private final long cursor;
        private final long line;
        private final long sequence;
        private final long written;
        private final String build;
        private final String revision;
        private final byte[] pending;
        private final List<String> block;
        private final String started;
        private final long startLine;
        private final long lastInputAtNanos;
        private final boolean ledgerReady;
        private final long ledgerSessions;
        private final long ledgerEvents;
        private final long ledgerBytes;
        private final boolean truncated;
        private final long suppressed;
        private final String lastLoad;
        private final long lastLoadLine;
        private final String blockLoad;
        private final Map<String, Integer> perFingerprint;

        private SessionSnapshot(SessionState state) {
            cursor = state.cursor;
            line = state.line;
            sequence = state.sequence;
            written = state.written;
            build = state.build;
            revision = state.revision;
            pending = state.pending.clone();
            block = state.block == null ? null : new ArrayList<>(state.block);
            started = state.started;
            startLine = state.startLine;
            lastInputAtNanos = state.lastInputAtNanos;
            ledgerReady = state.ledgerReady;
            ledgerSessions = state.ledgerSessions;
            ledgerEvents = state.ledgerEvents;
            ledgerBytes = state.ledgerBytes;
            truncated = state.truncated;
            suppressed = state.suppressed;
            lastLoad = state.lastLoad;
            lastLoadLine = state.lastLoadLine;
            blockLoad = state.blockLoad;
            perFingerprint = new LinkedHashMap<>(state.perFingerprint);
        }

        private void restore(SessionState state) {
            state.cursor = cursor;
            state.line = line;
            state.sequence = sequence;
            state.written = written;
            state.build = build;
            state.revision = revision;
            state.pending = pending.clone();
            state.block = block == null ? null : new ArrayList<>(block);
            state.started = started;
            state.startLine = startLine;
            state.lastInputAtNanos = lastInputAtNanos;
            state.ledgerReady = ledgerReady;
            state.ledgerSessions = ledgerSessions;
            state.ledgerEvents = ledgerEvents;
            state.ledgerBytes = ledgerBytes;
            state.truncated = truncated;
            state.suppressed = suppressed;
            state.lastLoad = lastLoad;
            state.lastLoadLine = lastLoadLine;
            state.blockLoad = blockLoad;
            state.perFingerprint.clear();
            state.perFingerprint.putAll(perFingerprint);
        }
    }
}
