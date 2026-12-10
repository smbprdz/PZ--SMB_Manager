package com.simbaproduz.managerserver.runtime;

import java.io.IOException;
import java.math.BigDecimal;
import java.nio.ByteBuffer;
import java.nio.charset.CharacterCodingException;
import java.nio.charset.CodingErrorAction;
import java.nio.charset.StandardCharsets;
import java.nio.file.DirectoryStream;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.nio.file.attribute.BasicFileAttributes;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.ArrayList;
import java.util.Collection;
import java.util.Comparator;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.TreeMap;
import java.util.TreeSet;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

final class ManagerServerAuditArchiveVerifier {
    static final String MANIFEST_NAME = "archive-manifest.json";
    static final String MANIFEST_SCHEMA =
            "smb-manager-server-audit-archive-v1";
    static final long MAX_FILE_BYTES = 262_144L;
    static final long MAX_TOTAL_BYTES = 64L * 1024L * 1024L;
    static final int MAX_FILES = 256;
    static final long MAX_MANIFEST_BYTES = 2L * 1024L * 1024L;
    private static final Pattern ARCHIVE_ID = Pattern.compile(
            "A[0-9]{13}-[0-9A-F]{16}");
    private static final Pattern LEDGER_V1 = Pattern.compile(
            "ledger-day([0-9]+)-session([A-Za-z0-9_]+)-part([1-9][0-9]*)\\.json");
    private static final Pattern LEDGER_V2 = Pattern.compile(
            "ledger-v2-day([0-9]+)-session([A-Za-z0-9_]+)-part([1-9][0-9]*)\\.json");
    private static final Pattern DELIVERY_V2 = Pattern.compile(
            "delivery-v2-day([0-9]+)-session([A-Za-z0-9_]+)-part([1-9][0-9]*)\\.json");
    private static final Pattern EVENT_ID = Pattern.compile(
            "([A-Za-z0-9_]+)-([1-9][0-9]*)");
    private static final Pattern HASH8 = Pattern.compile("[0-9A-F]{8}");
    private static final Pattern HASH64 = Pattern.compile("[0-9A-F]{64}");
    private static final Pattern STEAM_ID = Pattern.compile(
            "(?<![0-9])[0-9]{17}(?![0-9])");
    private static final Pattern IPV4 = Pattern.compile(
            "(?<![0-9])(?:[0-9]{1,3}\\.){3}[0-9]{1,3}(?![0-9])");
    private static final Pattern IPV6 = Pattern.compile(
            "(?i)(?:[0-9a-f]{0,4}:){2,}[0-9a-f]{0,4}");
    private static final Set<String> DELIVERY_MODES = Set.of(
            "live", "replay_at_least_once");
    private static final List<String> SENSITIVE_FRAGMENTS = List.of(
            "password", "passwd", "token", "secret", "steamid",
            "ipaddress", "remoteip", "clientip", "hostip", "ipv4",
            "ipv6", "creditcard", "cardnumber", "webhook", "apikey",
            "authorization", "bearer", "privatekey", "sessioncookie",
            "cookie", "credential");

    private ManagerServerAuditArchiveVerifier() {
    }

    static boolean smbValidArchiveId(String value) {
        return value != null && ARCHIVE_ID.matcher(value).matches();
    }

    static Marker smbReadMarker(Path auditRoot) throws IOException {
        byte[] bytes = smbReadPlainFile(auditRoot.resolve(
                "outbox-session.json"), 4_096L);
        String text = smbUtf8(bytes);
        if (text.indexOf('\r') >= 0 || text.indexOf('\n') >= 0) {
            throw new IOException("archive_marker_shape");
        }
        JSONObject value = smbObject(text, "archive_marker_json");
        if (!smbCanonical(value).equals(text)) {
            throw new IOException("archive_marker_noncanonical");
        }
        Set<String> keys = Set.of("schema", "type", "sessionId",
                "ledgerFile", "part", "firstSequence", "startPrevHash",
                "lastSequence", "lastEventHash", "markerHash");
        if (!value.keySet().equals(keys)
                || smbLong(value, "schema") != 1L
                || !"outbox_session".equals(smbString(value, "type"))) {
            throw new IOException("archive_marker_envelope");
        }
        String session = smbString(value, "sessionId");
        String ledger = smbString(value, "ledgerFile");
        LedgerName name = smbLedgerName(ledger);
        int part = smbInt(value, "part");
        long first = smbLong(value, "firstSequence");
        long last = smbLong(value, "lastSequence");
        String startHash = smbString(value, "startPrevHash");
        String lastHash = smbString(value, "lastEventHash");
        String markerHash = smbString(value, "markerHash");
        if (name == null || name.schema() != 2 || !session.matches(
                "[0-9A-F]{8}") || !name.sessionId().equals(session)
                || name.part() != part || first < 1L
                || last < first - 1L || !smbHash(startHash, true, 2)
                || !smbHash(lastHash, true, 2)
                || last == first - 1L && !lastHash.equals(startHash)
                || !HASH64.matcher(markerHash).matches()) {
            throw new IOException("archive_marker_envelope");
        }
        value.remove("markerHash");
        String expected = smbSha256(("outbox_session|"
                + smbCanonical(value)).getBytes(StandardCharsets.UTF_8));
        if (!expected.equals(markerHash)) {
            throw new IOException("archive_marker_hash");
        }
        return new Marker(ledger, session, part, first, startHash, last,
                lastHash, markerHash, smbSha256(bytes), bytes.clone());
    }

    static ArchiveManifest smbBuildManifest(String archiveId,
            long createdAtUtc, Marker marker, Map<String, byte[]> payload)
            throws IOException {
        if (!smbValidArchiveId(archiveId) || createdAtUtc < 0L
                || marker == null || payload == null) {
            throw new IOException("archive_context_invalid");
        }
        smbValidateMarkerRecord(marker);
        if (payload.size() > MAX_FILES) {
            throw new IOException("archive_file_limit");
        }
        Map<String, byte[]> ledgers = new TreeMap<>();
        Map<String, byte[]> deliveries = new TreeMap<>();
        Set<String> lower = new HashSet<>();
        long suppliedBytes = 0L;
        for (Map.Entry<String, byte[]> entry : payload.entrySet()) {
            String name = entry.getKey();
            byte[] bytes = entry.getValue();
            if (name == null || bytes == null || bytes.length == 0
                    || bytes.length > MAX_FILE_BYTES
                    || !lower.add(name.toLowerCase(Locale.ROOT))) {
                throw new IOException("archive_payload_invalid");
            }
            suppliedBytes = smbAdd(suppliedBytes, bytes.length,
                    MAX_TOTAL_BYTES, "archive_size_limit");
            if (smbLedgerName(name) != null) {
                if (name.equals(marker.ledgerFile())) {
                    throw new IOException("archive_current_included");
                }
                ledgers.put(name, bytes.clone());
            } else if (smbDeliveryName(name) != null) {
                if (name.equals(smbDeliveryFor(marker.ledgerFile()))) {
                    throw new IOException("archive_current_included");
                }
                deliveries.put(name, bytes.clone());
            } else {
                throw new IOException("archive_payload_name");
            }
        }
        if (ledgers.isEmpty()) {
            throw new IOException("archive_empty");
        }
        List<RawSegment> raw = new ArrayList<>();
        for (Map.Entry<String, byte[]> entry : ledgers.entrySet()) {
            LedgerName name = smbLedgerName(entry.getKey());
            List<String> lines = smbLines(entry.getValue(), false,
                    "archive_ledger_shape");
            if (lines.isEmpty()) {
                throw new IOException("archive_ledger_empty");
            }
            List<Event> events = new ArrayList<>();
            for (String line : lines) {
                events.add(smbEvent(line, name));
            }
            raw.add(new RawSegment(name, entry.getValue(), lines.size(),
                    List.copyOf(events)));
        }
        raw.sort(Comparator.comparing((RawSegment value) ->
                value.name().sessionId()).thenComparingInt(value ->
                value.name().part()));
        Map<String, List<RawSegment>> sessions = new LinkedHashMap<>();
        for (RawSegment segment : raw) {
            sessions.computeIfAbsent(segment.name().sessionId(), ignored ->
                    new ArrayList<>()).add(segment);
        }
        List<Segment> segments = new ArrayList<>();
        TreeSet<String> builds = new TreeSet<>();
        TreeSet<String> modsets = new TreeSet<>();
        Event highWater = null;
        long totalBytes = 0L;
        long totalLines = 0L;
        int fileCount = 0;
        int invalidReceiptLines = 0;
        int duplicateReceiptLines = 0;
        for (Map.Entry<String, List<RawSegment>> sessionEntry
                : sessions.entrySet()) {
            List<RawSegment> sessionSegments = sessionEntry.getValue();
            int schema = sessionSegments.get(0).name().schema();
            int expectedPart = 1;
            long expectedSequence = 1L;
            String expectedHash = "GENESIS";
            for (RawSegment rawSegment : sessionSegments) {
                LedgerName name = rawSegment.name();
                if (name.schema() != schema || name.part() != expectedPart) {
                    throw new IOException("archive_chain_part");
                }
                List<Event> events = rawSegment.events();
                for (Event event : events) {
                    if (event.sequence() != expectedSequence
                            || !event.prevHash().equals(expectedHash)) {
                        throw new IOException("archive_chain_event");
                    }
                    expectedSequence++;
                    expectedHash = event.eventHash();
                    builds.add(event.build());
                    modsets.add(event.modsetHash());
                    if (highWater == null || smbAfter(event, highWater)) {
                        highWater = event;
                    }
                }
                Delivery delivery = null;
                if (schema == 2) {
                    String deliveryName = smbDeliveryFor(name.file());
                    byte[] deliveryBytes = deliveries.remove(deliveryName);
                    if (deliveryBytes == null) {
                        throw new IOException("archive_delivery_missing");
                    }
                    delivery = smbDelivery(deliveryName, deliveryBytes,
                            name.file(), events);
                    invalidReceiptLines += delivery.invalidLines();
                    duplicateReceiptLines += delivery.duplicateLines();
                    totalBytes = smbAdd(totalBytes, deliveryBytes.length,
                            MAX_TOTAL_BYTES, "archive_size_limit");
                    totalLines = smbAdd(totalLines, delivery.lines(),
                            Long.MAX_VALUE, "archive_line_limit");
                    fileCount++;
                }
                Event first = events.get(0);
                Event last = events.get(events.size() - 1);
                segments.add(new Segment(name.file(), schema,
                        schema == 2 ? "sha256" : "fnv1a32",
                        smbSha256(rawSegment.bytes()), rawSegment.bytes().length,
                        rawSegment.lines(), name.sessionId(), name.part(),
                        first.sequence(), last.sequence(), first.prevHash(),
                        last.eventHash(), delivery));
                totalBytes = smbAdd(totalBytes, rawSegment.bytes().length,
                        MAX_TOTAL_BYTES, "archive_size_limit");
                totalLines = smbAdd(totalLines, rawSegment.lines(),
                        Long.MAX_VALUE, "archive_line_limit");
                fileCount++;
                expectedPart++;
            }
            if (sessionEntry.getKey().equals(marker.sessionId())) {
                if (expectedPart != marker.part()
                        || expectedSequence != marker.firstSequence()
                        || !expectedHash.equals(marker.startPrevHash())) {
                    throw new IOException("archive_current_boundary");
                }
            }
        }
        if (marker.part() > 1
                && !sessions.containsKey(marker.sessionId())) {
            throw new IOException("archive_current_history_missing");
        }
        if (!deliveries.isEmpty()) {
            throw new IOException("archive_delivery_orphan");
        }
        if (highWater == null || fileCount != payload.size()) {
            throw new IOException("archive_payload_mismatch");
        }
        ArchiveManifest unsigned = new ArchiveManifest(archiveId,
                createdAtUtc, marker, List.copyOf(segments), highWater,
                List.copyOf(builds), List.copyOf(modsets), segments.size(),
                fileCount, totalBytes, totalLines, invalidReceiptLines,
                duplicateReceiptLines, null);
        String hash = smbSha256(("archive_manifest_v1|"
                + smbCanonical(smbManifestMap(unsigned, false))).getBytes(
                        StandardCharsets.UTF_8));
        return new ArchiveManifest(archiveId, createdAtUtc, marker,
                unsigned.segments(), highWater, unsigned.gameBuilds(),
                unsigned.modsetHashes(), unsigned.segmentCount(), fileCount,
                totalBytes, totalLines, invalidReceiptLines,
                duplicateReceiptLines, hash);
    }

    static ArchiveManifest smbVerifyArchive(Path archive, String expectedId)
            throws IOException {
        if (archive == null || !smbPlainDirectory(archive)
                || !smbValidArchiveId(expectedId)) {
            throw new IOException("archive_directory_invalid");
        }
        Map<String, byte[]> payload = new TreeMap<>();
        byte[] manifestBytes = null;
        int count = 0;
        long bytes = 0L;
        try (DirectoryStream<Path> stream = Files.newDirectoryStream(archive)) {
            for (Path child : stream) {
                count++;
                if (count > MAX_FILES + 1 || !smbPlainFile(child)) {
                    throw new IOException("archive_entry_invalid");
                }
                String name = child.getFileName().toString();
                long limit = name.equals(MANIFEST_NAME)
                        ? MAX_MANIFEST_BYTES : MAX_FILE_BYTES;
                byte[] content = smbReadPlainFile(child, limit);
                bytes = smbAdd(bytes, content.length,
                        MAX_TOTAL_BYTES + MAX_MANIFEST_BYTES,
                        "archive_size_limit");
                if (name.equals(MANIFEST_NAME)) {
                    if (manifestBytes != null) {
                        throw new IOException("archive_manifest_duplicate");
                    }
                    manifestBytes = content;
                } else {
                    payload.put(name, content);
                }
            }
        }
        if (manifestBytes == null) {
            throw new IOException("archive_manifest_missing");
        }
        String manifestText = smbUtf8(manifestBytes);
        if (!manifestText.endsWith("\n") || manifestText.endsWith("\r\n")
                || manifestText.indexOf('\n') != manifestText.length() - 1) {
            throw new IOException("archive_manifest_shape");
        }
        String line = manifestText.substring(0, manifestText.length() - 1);
        JSONObject object = smbObject(line, "archive_manifest_json");
        if (!smbCanonical(object).equals(line)
                || !MANIFEST_SCHEMA.equals(smbString(object, "schema"))
                || !expectedId.equals(smbString(object, "archiveId"))) {
            throw new IOException("archive_manifest_noncanonical");
        }
        String manifestHash = smbString(object, "manifestHash");
        if (!HASH64.matcher(manifestHash).matches()) {
            throw new IOException("archive_manifest_hash");
        }
        object.remove("manifestHash");
        String expectedHash = smbSha256(("archive_manifest_v1|"
                + smbCanonical(object)).getBytes(StandardCharsets.UTF_8));
        if (!expectedHash.equals(manifestHash)) {
            throw new IOException("archive_manifest_hash");
        }
        long createdAt = smbLong(object, "createdAtUtc");
        JSONObject selection = smbObject(object, "selection");
        JSONObject rpo = smbObject(selection, "rpo");
        Marker marker = new Marker(
                smbString(selection, "currentLedgerExcluded"),
                smbString(rpo, "sessionId"), smbInt(rpo, "part"),
                smbLong(rpo, "firstSequence"),
                smbString(rpo, "startPrevHash"),
                smbLong(rpo, "lastAcknowledgedSequence"),
                smbString(rpo, "lastAcknowledgedEventHash"),
                smbString(rpo, "checkpointMarkerHash"),
                smbString(selection, "outboxMarkerSha256"), new byte[0]);
        ArchiveManifest rebuilt = smbBuildManifest(expectedId, createdAt,
                marker, payload);
        if (!MessageDigest.isEqual(manifestBytes,
                smbManifestBytes(rebuilt))) {
            throw new IOException("archive_manifest_mismatch");
        }
        return rebuilt;
    }

    static byte[] smbManifestBytes(ArchiveManifest manifest)
            throws IOException {
        if (manifest == null || manifest.manifestHash() == null) {
            throw new IOException("archive_manifest_unavailable");
        }
        return (smbCanonical(smbManifestMap(manifest, true)) + "\n")
                .getBytes(StandardCharsets.UTF_8);
    }

    static List<String> smbPayloadNames(ArchiveManifest manifest) {
        List<String> names = new ArrayList<>();
        for (Segment segment : manifest.segments()) {
            names.add(segment.ledgerFile());
            if (segment.delivery() != null) {
                names.add(segment.delivery().file());
            }
        }
        names.sort(String::compareTo);
        return List.copyOf(names);
    }

    static String smbSha256(byte[] bytes) {
        try {
            byte[] value = MessageDigest.getInstance("SHA-256").digest(bytes);
            StringBuilder text = new StringBuilder(64);
            for (byte part : value) {
                text.append(String.format(Locale.ROOT, "%02X",
                        part & 0xff));
            }
            return text.toString();
        } catch (NoSuchAlgorithmException impossible) {
            throw new IllegalStateException(impossible);
        }
    }

    private static Delivery smbDelivery(String deliveryName, byte[] bytes,
            String ledgerFile, List<Event> events) throws IOException {
        DeliveryName name = smbDeliveryName(deliveryName);
        if (name == null) {
            throw new IOException("archive_delivery_name");
        }
        Set<String> expected = new HashSet<>();
        for (Event event : events) {
            expected.add(smbReceiptKey(event.eventId(), event.eventHash()));
        }
        Map<String, String> receipts = new HashMap<>();
        int invalid = 0;
        int duplicates = 0;
        List<String> lines = smbLines(bytes, true,
                "archive_delivery_shape");
        for (String line : lines) {
            if (line.isEmpty()) {
                continue;
            }
            Receipt receipt;
            try {
                receipt = smbReceipt(line, ledgerFile, name.sessionId());
            } catch (IOException failure) {
                if (!smbSafeReceiptFragment(line)) {
                    throw new IOException("archive_delivery_invalid",
                            failure);
                }
                invalid++;
                continue;
            }
            String key = smbReceiptKey(receipt.eventId(),
                    receipt.eventHash());
            if (!expected.contains(key)) {
                throw new IOException("archive_delivery_extra");
            }
            String previous = receipts.putIfAbsent(key,
                    receipt.receiptHash());
            if (previous != null && !previous.equals(receipt.receiptHash())) {
                throw new IOException("archive_delivery_conflict");
            }
            if (previous != null) {
                duplicates++;
            }
        }
        if (receipts.size() != expected.size()
                || !receipts.keySet().equals(expected)) {
            throw new IOException("archive_delivery_incomplete");
        }
        return new Delivery(deliveryName, smbSha256(bytes), bytes.length,
                lines.size(), receipts.size(), invalid, duplicates);
    }

    private static Receipt smbReceipt(String line, String ledgerFile,
            String session) throws IOException {
        if (line == null || line.isEmpty()) {
            throw new IOException("archive_receipt_empty");
        }
        JSONObject value = smbObject(line, "archive_receipt_json");
        Set<String> keys = Set.of("schema", "type", "sessionId",
                "eventId", "sequence", "eventHash", "ledgerFile",
                "deliveryMode", "receiptHash");
        if (!value.keySet().equals(keys)
                || !smbCanonical(value).equals(line)
                || smbLong(value, "schema") != 1L
                || !"bridge_delivery".equals(smbString(value, "type"))
                || !session.equals(smbString(value, "sessionId"))
                || !ledgerFile.equals(smbString(value, "ledgerFile"))) {
            throw new IOException("archive_receipt_envelope");
        }
        String eventId = smbString(value, "eventId");
        String eventHash = smbString(value, "eventHash");
        String receiptHash = smbString(value, "receiptHash");
        long sequence = smbLong(value, "sequence");
        Matcher eventMatcher = EVENT_ID.matcher(eventId);
        if (!eventMatcher.matches() || !eventMatcher.group(1).equals(session)
                || !Long.toString(sequence).equals(eventMatcher.group(2))
                || !HASH64.matcher(eventHash).matches()
                || !HASH64.matcher(receiptHash).matches()
                || !DELIVERY_MODES.contains(smbString(value,
                        "deliveryMode"))) {
            throw new IOException("archive_receipt_envelope");
        }
        value.remove("receiptHash");
        String expected = smbSha256((eventHash + "|"
                + smbCanonical(value)).getBytes(StandardCharsets.UTF_8));
        if (!expected.equals(receiptHash)) {
            throw new IOException("archive_receipt_hash");
        }
        return new Receipt(eventId, eventHash, receiptHash);
    }

    private static Event smbEvent(String line, LedgerName name)
            throws IOException {
        JSONObject value = smbObject(line, "archive_event_json");
        if (!smbCanonical(value).equals(line) || smbSensitiveEvent(value)) {
            throw new IOException("archive_event_noncanonical");
        }
        int schema = smbInt(value, "schema");
        long sequence = smbLong(value, "sequence");
        long timestamp = smbLong(value, "timestampUtc");
        String eventId = smbString(value, "eventId");
        String previous = smbString(value, "prevHash");
        String eventHash = smbString(value, "eventHash");
        String algorithm = value.optString("hashAlgorithm", "");
        String category = smbString(value, "category");
        String action = smbString(value, "action");
        String result = smbString(value, "result");
        Matcher eventMatcher = EVENT_ID.matcher(eventId);
        if (!eventMatcher.matches()
                || !eventMatcher.group(1).equals(name.sessionId())
                || !Long.toString(sequence).equals(eventMatcher.group(2))
                || schema != name.schema() || sequence < 1L
                || timestamp < 0L || category.isEmpty() || action.isEmpty()
                || result.isEmpty()
                || value.has("hashAlgorithm")
                && !(value.get("hashAlgorithm") instanceof String)
                || schema == 2 && (!value.has("sessionId")
                || !name.sessionId().equals(smbString(value, "sessionId")))
                || schema == 1 && value.has("sessionId")
                && !name.sessionId().equals(smbString(value, "sessionId"))) {
            throw new IOException("archive_event_envelope");
        }
        if (schema == 1 && !(algorithm.isEmpty()
                || algorithm.equals("fnv1a32"))
                || schema == 2 && !algorithm.equals("sha256")
                || !smbHash(previous, true, schema)
                || !smbHash(eventHash, false, schema)) {
            throw new IOException("archive_event_algorithm");
        }
        value.remove("eventHash");
        String unsigned = smbCanonical(value);
        String expected = schema == 2
                ? smbSha256((previous + "|" + unsigned).getBytes(
                        StandardCharsets.UTF_8))
                : smbKahluaFnv(previous + "|" + unsigned);
        if (!expected.equals(eventHash)) {
            throw new IOException("archive_event_hash");
        }
        return new Event(name.file(), schema, name.sessionId(), sequence,
                timestamp, eventId, previous, eventHash,
                value.optString("build", "unknown"),
                value.optString("modsetHash", "unavailable"));
    }

    static String smbKahluaFnv(String value) {
        double hash = 2_166_136_261d;
        double modulus = 4_294_967_296d;
        for (int index = 0; index < value.length(); index++) {
            long left = (long) Math.floor(hash);
            long xor = (left ^ value.charAt(index)) & 0xffffffffL;
            hash = (xor * 16_777_619d) % modulus;
        }
        long number = (long) Math.floor(hash);
        return String.format(Locale.ROOT, "%08X", number);
    }

    private static boolean smbAfter(Event left, Event right) {
        int time = Long.compare(left.timestampUtc(), right.timestampUtc());
        if (time != 0) {
            return time > 0;
        }
        int session = left.sessionId().compareTo(right.sessionId());
        if (session != 0) {
            return session > 0;
        }
        int sequence = Long.compare(left.sequence(), right.sequence());
        if (sequence != 0) {
            return sequence > 0;
        }
        int event = left.eventId().compareTo(right.eventId());
        if (event != 0) {
            return event > 0;
        }
        int hash = left.eventHash().compareTo(right.eventHash());
        return hash != 0 ? hash > 0
                : left.ledgerFile().compareTo(right.ledgerFile()) > 0;
    }

    private static Map<String, Object> smbManifestMap(
            ArchiveManifest manifest, boolean includeHash) {
        Map<String, Object> root = new LinkedHashMap<>();
        root.put("archiveId", manifest.archiveId());
        root.put("createdAtUtc", manifest.createdAtUtc());
        if (includeHash) {
            root.put("manifestHash", manifest.manifestHash());
        }
        root.put("integrityStatus", manifest.invalidReceiptLines() > 0
                ? "complete_with_warnings" : "complete");
        root.put("schema", MANIFEST_SCHEMA);
        Map<String, Object> selection = new LinkedHashMap<>();
        selection.put("currentLedgerExcluded",
                manifest.marker().ledgerFile());
        Map<String, Object> highWater = new LinkedHashMap<>();
        highWater.put("eventHash", manifest.highWater().eventHash());
        highWater.put("eventId", manifest.highWater().eventId());
        highWater.put("ledgerFile", manifest.highWater().ledgerFile());
        highWater.put("sequence", manifest.highWater().sequence());
        highWater.put("sessionId", manifest.highWater().sessionId());
        highWater.put("timestampUtc", manifest.highWater().timestampUtc());
        selection.put("highWater", highWater);
        selection.put("outboxMarkerSha256",
                manifest.marker().physicalSha256());
        selection.put("policy", "closed_segments_only");
        Map<String, Object> rpo = new LinkedHashMap<>();
        rpo.put("acknowledgedEventCount", Math.max(0L,
                manifest.marker().lastSequence()
                        - manifest.marker().firstSequence() + 1L));
        rpo.put("checkpointMarkerHash", manifest.marker().markerHash());
        rpo.put("firstSequence", manifest.marker().firstSequence());
        rpo.put("inMemoryEventsKnown", false);
        rpo.put("includesInMemoryEvents", false);
        rpo.put("lastAcknowledgedEventHash",
                manifest.marker().lastEventHash());
        rpo.put("lastAcknowledgedSequence",
                manifest.marker().lastSequence());
        rpo.put("openLedger", manifest.marker().ledgerFile());
        rpo.put("part", manifest.marker().part());
        rpo.put("policy", "open_segment_excluded");
        rpo.put("sessionId", manifest.marker().sessionId());
        rpo.put("startPrevHash", manifest.marker().startPrevHash());
        selection.put("rpo", rpo);
        root.put("selection", selection);
        List<Object> segmentValues = new ArrayList<>();
        for (Segment segment : manifest.segments()) {
            Map<String, Object> value = new LinkedHashMap<>();
            value.put("algorithm", segment.algorithm());
            value.put("bytes", segment.bytes());
            if (segment.delivery() == null) {
                value.put("delivery", null);
            } else {
                Delivery delivery = segment.delivery();
                Map<String, Object> delivered = new LinkedHashMap<>();
                delivered.put("bytes", delivery.bytes());
                delivered.put("duplicateLines", delivery.duplicateLines());
                delivered.put("file", delivery.file());
                delivered.put("invalidLines", delivery.invalidLines());
                delivered.put("lines", delivery.lines());
                delivered.put("sha256", delivery.sha256());
                delivered.put("validReceipts", delivery.validReceipts());
                value.put("delivery", delivered);
            }
            value.put("endEventHash", segment.endEventHash());
            value.put("firstSequence", segment.firstSequence());
            value.put("lastSequence", segment.lastSequence());
            value.put("ledgerFile", segment.ledgerFile());
            value.put("lines", segment.lines());
            value.put("part", segment.part());
            value.put("schema", segment.schema());
            value.put("sessionId", segment.sessionId());
            value.put("sha256", segment.sha256());
            value.put("startPrevHash", segment.startPrevHash());
            segmentValues.add(value);
        }
        root.put("segments", segmentValues);
        Map<String, Object> source = new LinkedHashMap<>();
        source.put("auditRoot", "SMB_ManagerServer/Audit");
        source.put("gameBuilds", manifest.gameBuilds());
        source.put("modsetHashes", manifest.modsetHashes());
        root.put("source", source);
        Map<String, Object> totals = new LinkedHashMap<>();
        totals.put("bytes", manifest.totalBytes());
        totals.put("duplicateReceiptLines",
                manifest.duplicateReceiptLines());
        totals.put("fileCount", manifest.fileCount());
        totals.put("invalidReceiptLines", manifest.invalidReceiptLines());
        totals.put("lines", manifest.totalLines());
        totals.put("segmentCount", manifest.segmentCount());
        root.put("totals", totals);
        return root;
    }

    static String smbCanonical(Object value) throws IOException {
        if (value == null || value == JSONObject.NULL) {
            return "null";
        }
        if (value instanceof String text) {
            return smbJsonString(text);
        }
        if (value instanceof Boolean bool) {
            return bool ? "true" : "false";
        }
        if (value instanceof Number number) {
            try {
                return JSONObject.numberToString(number);
            } catch (JSONException failure) {
                throw new IOException("archive_json_number", failure);
            }
        }
        if (value instanceof JSONObject object) {
            List<String> keys = new ArrayList<>(object.keySet());
            keys.sort(String::compareTo);
            StringBuilder result = new StringBuilder("{");
            for (int index = 0; index < keys.size(); index++) {
                if (index > 0) {
                    result.append(',');
                }
                String key = keys.get(index);
                result.append(smbJsonString(key)).append(':')
                        .append(smbCanonical(object.get(key)));
            }
            return result.append('}').toString();
        }
        if (value instanceof JSONArray array) {
            StringBuilder result = new StringBuilder("[");
            for (int index = 0; index < array.length(); index++) {
                if (index > 0) {
                    result.append(',');
                }
                result.append(smbCanonical(array.get(index)));
            }
            return result.append(']').toString();
        }
        if (value instanceof Map<?, ?> map) {
            List<String> keys = new ArrayList<>();
            Map<String, Object> values = new HashMap<>();
            for (Map.Entry<?, ?> entry : map.entrySet()) {
                String key = String.valueOf(entry.getKey());
                keys.add(key);
                values.put(key, entry.getValue());
            }
            keys.sort(String::compareTo);
            StringBuilder result = new StringBuilder("{");
            for (int index = 0; index < keys.size(); index++) {
                if (index > 0) {
                    result.append(',');
                }
                String key = keys.get(index);
                result.append(smbJsonString(key)).append(':')
                        .append(smbCanonical(values.get(key)));
            }
            return result.append('}').toString();
        }
        if (value instanceof Collection<?> collection) {
            return smbCanonical(new JSONArray(collection));
        }
        throw new IOException("archive_json_type");
    }

    private static String smbJsonString(String value) {
        StringBuilder result = new StringBuilder(value.length() + 2);
        result.append('"');
        for (int index = 0; index < value.length(); index++) {
            char part = value.charAt(index);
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

    private static JSONObject smbObject(String text, String error)
            throws IOException {
        try {
            return new JSONObject(text);
        } catch (JSONException failure) {
            throw new IOException(error, failure);
        }
    }

    private static JSONObject smbObject(JSONObject parent, String key)
            throws IOException {
        try {
            return parent.getJSONObject(key);
        } catch (JSONException failure) {
            throw new IOException("archive_manifest_envelope", failure);
        }
    }

    private static String smbString(JSONObject value, String key)
            throws IOException {
        try {
            Object item = value.get(key);
            if (!(item instanceof String text) || text.isEmpty()) {
                throw new IOException("archive_json_string:" + key);
            }
            return text;
        } catch (JSONException failure) {
            throw new IOException("archive_json_string:" + key, failure);
        }
    }

    private static long smbLong(JSONObject value, String key)
            throws IOException {
        try {
            Number number = value.getNumber(key);
            return new BigDecimal(number.toString()).longValueExact();
        } catch (JSONException | ArithmeticException failure) {
            throw new IOException("archive_json_integer:" + key, failure);
        }
    }

    private static int smbInt(JSONObject value, String key)
            throws IOException {
        long number = smbLong(value, key);
        if (number < Integer.MIN_VALUE || number > Integer.MAX_VALUE) {
            throw new IOException("archive_json_integer:" + key);
        }
        return (int) number;
    }

    private static boolean smbSensitiveEvent(JSONObject event) {
        Object rawSchema = event.opt("schema");
        int schema = Integer.valueOf(1).equals(rawSchema) ? 1
                : Integer.valueOf(2).equals(rawSchema) ? 2 : 0;
        for (String key : event.keySet()) {
            Object value = event.get(key);
            if ((schema == 1 || schema == 2) && value instanceof String text
                    && ((key.equals("eventHash") && smbHash(text, false, schema))
                    || (key.equals("prevHash") && smbHash(text, true, schema)))) {
                continue;
            }
            if (smbSensitive(value, key)) {
                return true;
            }
        }
        return false;
    }

    private static boolean smbSensitive(Object value, String key) {
        if (key != null) {
            String compact = key.toLowerCase(Locale.ROOT).replaceAll(
                    "[^a-z0-9]", "");
            if (compact.equals("ip") && !"[REDACTED]".equals(value)) {
                return true;
            }
            for (String fragment : SENSITIVE_FRAGMENTS) {
                if (compact.contains(fragment)
                        && !"[REDACTED]".equals(value)) {
                    return true;
                }
            }
        }
        if (value instanceof String text) {
            return !"[REDACTED]".equals(text)
                    && (STEAM_ID.matcher(text).find()
                    || IPV4.matcher(text).find()
                    || IPV6.matcher(text).find());
        }
        if (value instanceof JSONObject object) {
            for (String child : object.keySet()) {
                if (smbSensitive(object.get(child), child)) {
                    return true;
                }
            }
        }
        if (value instanceof JSONArray array) {
            for (int index = 0; index < array.length(); index++) {
                if (smbSensitive(array.get(index), null)) {
                    return true;
                }
            }
        }
        return false;
    }

    private static boolean smbSafeReceiptFragment(String line) {
        if (line == null || line.isEmpty() || line.length() > 4_096
                || !line.matches("[{}\\[\\]\\\":,._A-Za-z0-9-]+")) {
            return false;
        }
        try {
            new JSONObject(line);
            return false;
        } catch (JSONException expected) {
        }
        String compact = line.toLowerCase(Locale.ROOT).replaceAll(
                "[^a-z0-9]", "");
        for (String fragment : SENSITIVE_FRAGMENTS) {
            if (compact.contains(fragment)) {
                return false;
            }
        }
        return !STEAM_ID.matcher(line).find()
                && !IPV4.matcher(line).find()
                && !IPV6.matcher(line).find();
    }

    private static LedgerName smbLedgerName(String value) {
        try {
            Matcher v2 = LEDGER_V2.matcher(String.valueOf(value));
            if (v2.matches()) {
                return new LedgerName(value, 2, v2.group(2),
                        Integer.parseInt(v2.group(3)));
            }
            Matcher v1 = LEDGER_V1.matcher(String.valueOf(value));
            if (v1.matches()) {
                return new LedgerName(value, 1, v1.group(2),
                        Integer.parseInt(v1.group(3)));
            }
        } catch (NumberFormatException failure) {
            return null;
        }
        return null;
    }

    private static DeliveryName smbDeliveryName(String value) {
        Matcher matcher = DELIVERY_V2.matcher(String.valueOf(value));
        if (!matcher.matches()) {
            return null;
        }
        try {
            return new DeliveryName(value, matcher.group(2),
                    Integer.parseInt(matcher.group(3)));
        } catch (NumberFormatException failure) {
            return null;
        }
    }

    private static String smbDeliveryFor(String ledger) throws IOException {
        LedgerName name = smbLedgerName(ledger);
        if (name == null || name.schema() != 2) {
            return null;
        }
        return ledger.replaceFirst("^ledger-v2-", "delivery-v2-");
    }

    private static boolean smbHash(String value, boolean genesis,
            int schema) {
        if (genesis && "GENESIS".equals(value)) {
            return true;
        }
        return value != null && (schema == 2
                ? HASH64.matcher(value).matches()
                : HASH8.matcher(value).matches());
    }

    private static String smbReceiptKey(String eventId, String eventHash) {
        return eventId + "|" + eventHash;
    }

    private static List<String> smbLines(byte[] bytes, boolean allowEmpty,
            String error) throws IOException {
        String text = smbUtf8(bytes);
        String stripped = text.replace("\r\n", "");
        if (!text.endsWith("\r\n") || stripped.indexOf('\n') >= 0
                || stripped.indexOf('\r') >= 0) {
            throw new IOException(error);
        }
        String body = text.substring(0, text.length() - 2);
        String[] values = body.split("\\r\\n", -1);
        List<String> result = new ArrayList<>(List.of(values));
        if (!allowEmpty && result.stream().anyMatch(String::isEmpty)) {
            throw new IOException(error);
        }
        return result;
    }

    private static String smbUtf8(byte[] bytes) throws IOException {
        try {
            return StandardCharsets.UTF_8.newDecoder()
                    .onMalformedInput(CodingErrorAction.REPORT)
                    .onUnmappableCharacter(CodingErrorAction.REPORT)
                    .decode(ByteBuffer.wrap(bytes)).toString();
        } catch (CharacterCodingException failure) {
            throw new IOException("archive_utf8_invalid", failure);
        }
    }

    private static byte[] smbReadPlainFile(Path file, long maximum)
            throws IOException {
        if (!smbPlainFile(file)) {
            throw new IOException("archive_file_invalid");
        }
        BasicFileAttributes before = Files.readAttributes(file,
                BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
        long size = before.size();
        if (size <= 0L || size > maximum) {
            throw new IOException("archive_file_size");
        }
        ByteBuffer buffer = ByteBuffer.allocate((int) size);
        try (var channel = java.nio.channels.FileChannel.open(file,
                java.nio.file.StandardOpenOption.READ,
                LinkOption.NOFOLLOW_LINKS)) {
            while (buffer.hasRemaining()) {
                if (channel.read(buffer) < 0) {
                    throw new IOException("archive_file_changed");
                }
            }
            if (channel.read(ByteBuffer.allocate(1)) >= 0
                    || channel.size() != size) {
                throw new IOException("archive_file_changed");
            }
        }
        BasicFileAttributes after = Files.readAttributes(file,
                BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
        if (!after.isRegularFile() || after.isSymbolicLink()
                || after.isOther() || after.size() != size
                || !after.lastModifiedTime().equals(before.lastModifiedTime())
                || before.fileKey() != null && after.fileKey() != null
                && !Objects.equals(before.fileKey(), after.fileKey())) {
            throw new IOException("archive_file_changed");
        }
        return buffer.array();
    }

    private static boolean smbPlainFile(Path path) {
        try {
            BasicFileAttributes attrs = Files.readAttributes(path,
                    BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
            return attrs.isRegularFile() && !attrs.isSymbolicLink()
                    && !attrs.isOther();
        } catch (IOException failure) {
            return false;
        }
    }

    private static boolean smbPlainDirectory(Path path) {
        try {
            BasicFileAttributes attrs = Files.readAttributes(path,
                    BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
            return attrs.isDirectory() && !attrs.isSymbolicLink()
                    && !attrs.isOther();
        } catch (IOException failure) {
            return false;
        }
    }

    private static long smbAdd(long current, long added, long maximum,
            String error) throws IOException {
        if (added < 0L || current > maximum - added) {
            throw new IOException(error);
        }
        return current + added;
    }

    private static void smbValidateMarkerRecord(Marker marker)
            throws IOException {
        LedgerName name = smbLedgerName(marker.ledgerFile());
        if (name == null || name.schema() != 2
                || !marker.sessionId().matches("[0-9A-F]{8}")
                || !name.sessionId().equals(marker.sessionId())
                || name.part() != marker.part() || marker.firstSequence() < 1L
                || marker.lastSequence() < marker.firstSequence() - 1L
                || !smbHash(marker.startPrevHash(), true, 2)
                || !smbHash(marker.lastEventHash(), true, 2)
                || marker.lastSequence() == marker.firstSequence() - 1L
                && !marker.lastEventHash().equals(marker.startPrevHash())
                || !HASH64.matcher(marker.markerHash()).matches()
                || !HASH64.matcher(marker.physicalSha256()).matches()) {
            throw new IOException("archive_marker_envelope");
        }
    }

    record Marker(String ledgerFile, String sessionId, int part,
                  long firstSequence, String startPrevHash, long lastSequence,
                  String lastEventHash, String markerHash,
                  String physicalSha256, byte[] bytes) {
        Marker {
            bytes = bytes.clone();
        }

        @Override
        public byte[] bytes() {
            return bytes.clone();
        }
    }

    record ArchiveManifest(String archiveId, long createdAtUtc, Marker marker,
                           List<Segment> segments, Event highWater,
                           List<String> gameBuilds,
                           List<String> modsetHashes, int segmentCount,
                           int fileCount, long totalBytes, long totalLines,
                           int invalidReceiptLines,
                           int duplicateReceiptLines, String manifestHash) {
    }

    record Segment(String ledgerFile, int schema, String algorithm,
                   String sha256, long bytes, int lines, String sessionId,
                   int part, long firstSequence, long lastSequence,
                   String startPrevHash, String endEventHash,
                   Delivery delivery) {
    }

    record Delivery(String file, String sha256, long bytes, int lines,
                    int validReceipts, int invalidLines,
                    int duplicateLines) {
    }

    private record LedgerName(String file, int schema, String sessionId,
                              int part) {
    }

    private record DeliveryName(String file, String sessionId, int part) {
    }

    private record RawSegment(LedgerName name, byte[] bytes, int lines,
                              List<Event> events) {
    }

    record Event(String ledgerFile, int schema, String sessionId,
                 long sequence, long timestampUtc, String eventId,
                 String prevHash, String eventHash, String build,
                 String modsetHash) {
    }

    private record Receipt(String eventId, String eventHash,
                           String receiptHash) {
    }
}
