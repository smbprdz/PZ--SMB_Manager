package com.simbaproduz.manager.runtime;

import java.io.IOException;
import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.lang.reflect.Method;
import java.net.HttpURLConnection;
import java.net.URI;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.nio.file.StandardOpenOption;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

final class ManagerWorkshopNotesService {

    private static final int MAX_REQUEST_CHARS = 512 * 1024;
    private static final int MAX_REQUESTS = 4_096;
    private static final int MAX_PAGE_BYTES = 4 * 1024 * 1024;
    private static final int MAX_NOTE_CHARS = 4_096;
    private static final long RETRY_EMPTY_SECONDS = 1_800L;
    private static final long RETRY_ERROR_SECONDS = 15L;
    private static final long RETRY_RATE_SECONDS = 120L;
    private static final long REQUEST_SPACING_MILLIS = 150L;
    private static final String SCHEMA = "schema=1";
    private static final String CACHE_NAME = "SMB_Manager_WorkshopNotes.ini";
    private static final String STORAGE_ID = "smb_manager";
    private static final Pattern REQUEST = Pattern.compile(
            "^([0-9]{1,20})=([0-9]{1,20})$");
    private static final Pattern ENTRY = Pattern.compile(
            "(?is)<div\\s+class=\\\"detailBox[^>]*changeLogCtn[^>]*>");
    private static final Pattern HEADLINE = Pattern.compile(
            "(?is)<div\\s+class=\\\"changelog\\s+headline\\\"[^>]*>");
    private static final Pattern PARAGRAPH = Pattern.compile(
            "(?is)<p\\b[^>]*>");
    private static final Pattern TAG = Pattern.compile("(?is)<[^>]+>");
    private static final Pattern ENTITY = Pattern.compile(
            "&#(x?)([0-9A-Fa-f]+);");
    private static final Object CACHE_LOCK = new Object();
    private static final Map<String, Entry> CACHE = new ConcurrentHashMap<>();
    private static final Map<String, Boolean> IN_FLIGHT = new ConcurrentHashMap<>();
    private static final ExecutorService EXECUTOR = Executors.newSingleThreadExecutor(
            runnable -> {
                Thread thread = new Thread(runnable, "SMB-WorkshopNotes");
                thread.setDaemon(true);
                return thread;
            });
    private static volatile boolean loaded;

    private ManagerWorkshopNotesService() {
    }

    static String request(String encodedRequests) throws IOException {
        List<RequestItem> requested = parseRequests(encodedRequests);
        loadCache();
        int queued = 0;
        long now = epochSeconds();
        for (RequestItem item : requested) {
            Entry cached = CACHE.get(item.id());
            if (cached != null && cached.updated() == item.updated()) {
                long retryAfter = "rate".equals(cached.status())
                        ? RETRY_RATE_SECONDS
                        : "error".equals(cached.status())
                        ? RETRY_ERROR_SECONDS : RETRY_EMPTY_SECONDS;
                if ("ok".equals(cached.status())
                        || now - cached.fetchedAt() < retryAfter) {
                    continue;
                }
            }
            String key = item.id() + "=" + item.updated();
            if (IN_FLIGHT.putIfAbsent(key, Boolean.TRUE) == null) {
                queued++;
                EXECUTOR.execute(() -> fetchOne(item, key));
            }
        }
        return "queued=" + queued;
    }

    static String parseLatestForTest(String html) {
        return parseLatest(html);
    }

    static String renderCacheForTest(Map<String, Entry> entries) {
        return renderCache(entries);
    }

    private static List<RequestItem> parseRequests(String encoded)
            throws IOException {
        if (encoded == null || encoded.isBlank()
                || encoded.length() > MAX_REQUEST_CHARS) {
            throw new IOException("workshop_notes_request_invalid");
        }
        List<RequestItem> items = new ArrayList<>();
        for (String raw : encoded.split(";", -1)) {
            String value = raw.trim();
            if (value.isEmpty()) {
                continue;
            }
            Matcher matcher = REQUEST.matcher(value);
            if (!matcher.matches()) {
                throw new IOException("workshop_notes_request_invalid");
            }
            long updated;
            try {
                updated = Long.parseLong(matcher.group(2));
            } catch (NumberFormatException failure) {
                throw new IOException("workshop_notes_timestamp_invalid",
                        failure);
            }
            if (updated <= 0L) {
                continue;
            }
            items.add(new RequestItem(matcher.group(1), updated));
            if (items.size() > MAX_REQUESTS) {
                throw new IOException("too_many_workshop_notes_requests");
            }
        }
        if (items.isEmpty()) {
            throw new IOException("no_workshop_notes_request");
        }
        return items;
    }

    private static void fetchOne(RequestItem item, String flightKey) {
        try {
            Entry next;
            try {
                String note = fetchPage(item.id());
                next = new Entry(item.id(), item.updated(), epochSeconds(),
                        note == null ? "empty" : "ok", note == null ? "" : note);
            } catch (Exception failure) {
                String message = failure.getMessage();
                String status = message != null && message.endsWith("_429")
                        ? "rate" : "error";
                next = new Entry(item.id(), item.updated(), epochSeconds(),
                        status, "");
            }
            try {
                synchronized (CACHE_LOCK) {
                    loadCacheLocked();
                    CACHE.put(item.id(), next);
                    writeCacheLocked();
                }
            } catch (IOException ignored) {
                return;
            }
            sleepSpacing();
        } finally {
            IN_FLIGHT.remove(flightKey);
        }
    }

    private static String fetchPage(String workshopID) throws Exception {
        URL url = URI.create(
                "https://steamcommunity.com/sharedfiles/filedetails/changelog/"
                        + workshopID).toURL();
        HttpURLConnection connection = (HttpURLConnection) url.openConnection();
        connection.setConnectTimeout(8_000);
        connection.setReadTimeout(12_000);
        connection.setInstanceFollowRedirects(true);
        connection.setRequestProperty("User-Agent",
                "SMB Manager Workshop Notes/1.0");
        connection.setRequestProperty("Accept",
                "text/html,application/xhtml+xml");
        try {
            int status = connection.getResponseCode();
            if (status != 200) {
                throw new IOException("steam_changelog_http_" + status);
            }
            try (InputStream input = connection.getInputStream();
                    ByteArrayOutputStream output = new ByteArrayOutputStream()) {
                byte[] buffer = new byte[16 * 1024];
                int read;
                int total = 0;
                while ((read = input.read(buffer)) >= 0) {
                    total += read;
                    if (total > MAX_PAGE_BYTES) {
                        throw new IOException("steam_changelog_too_large");
                    }
                    output.write(buffer, 0, read);
                }
                if (total == 0) {
                    return null;
                }
                return parseLatest(new String(output.toByteArray(),
                        StandardCharsets.UTF_8));
            }
        } finally {
            connection.disconnect();
        }
    }

    private static String parseLatest(String html) {
        if (html == null || html.isBlank()) {
            return null;
        }
        Matcher entry = ENTRY.matcher(html);
        if (!entry.find()) {
            return null;
        }
        int start = entry.end();
        Matcher headline = HEADLINE.matcher(html);
        if (!headline.find(start)) {
            return null;
        }
        int headlineEnd = html.indexOf("</div>", headline.end());
        if (headlineEnd < 0) {
            return null;
        }
        Matcher paragraph = PARAGRAPH.matcher(html);
        if (!paragraph.find(headlineEnd + 6)) {
            return null;
        }
        int paragraphEnd = html.indexOf("</p>", paragraph.end());
        if (paragraphEnd < 0) {
            return null;
        }
        String title = cleanHtml(html.substring(headline.end(), headlineEnd));
        String body = cleanHtml(html.substring(paragraph.end(), paragraphEnd));
        if (title.isEmpty() && body.isEmpty()) {
            return null;
        }
        if (title.isEmpty()) {
            return safeNote(body);
        }
        if (body.isEmpty()) {
            return safeNote(title);
        }
        return safeNote(title + " - " + body);
    }

    private static String cleanHtml(String html) {
        String text = html.replaceAll("(?i)<br\\s*/?>", " ")
                .replaceAll("(?i)</div>", " ")
                .replaceAll("(?i)</p>", " ");
        text = TAG.matcher(text).replaceAll(" ");
        text = decodeEntities(text).replace('\u00a0', ' ')
                .replace('|', ' ')
                .replace('\r', ' ').replace('\n', ' ');
        return text.replaceAll("\\s+", " ").trim();
    }

    private static String decodeEntities(String value) {
        String text = value.replace("&amp;", "&").replace("&lt;", "<")
                .replace("&gt;", ">").replace("&quot;", "\"")
                .replace("&#39;", "'").replace("&nbsp;", " ");
        Matcher matcher = ENTITY.matcher(text);
        StringBuffer decoded = new StringBuffer();
        while (matcher.find()) {
            try {
                int radix = matcher.group(1).isEmpty() ? 10 : 16;
                int code = Integer.parseInt(matcher.group(2), radix);
                matcher.appendReplacement(decoded,
                        Matcher.quoteReplacement(String.valueOf((char) code)));
            } catch (NumberFormatException failure) {
                matcher.appendReplacement(decoded,
                        Matcher.quoteReplacement(matcher.group(0)));
            }
        }
        matcher.appendTail(decoded);
        return decoded.toString();
    }

    private static String safeNote(String value) {
        String note = value == null ? "" : value.replace('|', ' ')
                .replace('\r', ' ').replace('\n', ' ')
                .replaceAll("\\s+", " ").trim();
        if (note.length() > MAX_NOTE_CHARS) {
            return note.substring(0, MAX_NOTE_CHARS - 3) + "...";
        }
        return note;
    }

    private static void loadCache() throws IOException {
        synchronized (CACHE_LOCK) {
            loadCacheLocked();
        }
    }

    private static void loadCacheLocked() throws IOException {
        if (loaded) {
            return;
        }
        loaded = true;
        Path path = cachePath();
        if (!Files.exists(path, LinkOption.NOFOLLOW_LINKS)) {
            Path legacy = legacyCachePath();
            if (legacy.equals(path) || !Files.exists(legacy, LinkOption.NOFOLLOW_LINKS)) {
                return;
            }
            path = legacy;
        }
        if (Files.isSymbolicLink(path) || !Files.isRegularFile(path,
                LinkOption.NOFOLLOW_LINKS)) {
            throw new IOException("workshop_notes_cache_invalid");
        }
        for (String line : Files.readAllLines(path, StandardCharsets.UTF_8)) {
            String[] parts = line.split("\\|", 5);
            if (parts.length != 5 || !parts[0].matches("[0-9]{1,20}")) {
                continue;
            }
            try {
                CACHE.put(parts[0], new Entry(parts[0],
                        Long.parseLong(parts[1]), Long.parseLong(parts[2]),
                        parts[3], safeNote(parts[4])));
            } catch (NumberFormatException ignored) {
                continue;
            }
        }
    }

    private static void writeCacheLocked() throws IOException {
        Path path = cachePath();
        Path parent = path.getParent();
        if (parent == null) {
            throw new IOException("workshop_notes_cache_parent_missing");
        }
        Files.createDirectories(parent);
        if (Files.exists(path, LinkOption.NOFOLLOW_LINKS)
                && (Files.isSymbolicLink(path)
                || !Files.isRegularFile(path, LinkOption.NOFOLLOW_LINKS))) {
            throw new IOException("workshop_notes_cache_invalid");
        }
        Path temp = path.resolveSibling(path.getFileName() + ".tmp");
        Files.writeString(temp, renderCache(CACHE), StandardCharsets.UTF_8,
                StandardOpenOption.CREATE, StandardOpenOption.TRUNCATE_EXISTING,
                StandardOpenOption.WRITE);
        try {
            Files.move(temp, path, StandardCopyOption.ATOMIC_MOVE,
                    StandardCopyOption.REPLACE_EXISTING);
        } catch (IOException atomicFailure) {
            Files.move(temp, path, StandardCopyOption.REPLACE_EXISTING);
        }
    }

    private static String renderCache(Map<String, Entry> entries) {
        StringBuilder output = new StringBuilder(SCHEMA).append('\n')
                .append("observedAt=").append(epochSeconds()).append('\n');
        entries.values().stream().sorted(Comparator.comparing(Entry::id))
                .forEach(entry -> output.append(entry.id()).append('|')
                        .append(entry.updated()).append('|')
                        .append(entry.fetchedAt()).append('|')
                        .append(entry.status()).append('|')
                        .append(safeNote(entry.note())).append('\n'));
        return output.toString();
    }

    private static Path cachePath() {
        Path modern = modernCachePath();
        return modern != null ? modern : legacyCachePath();
    }

    private static Path legacyCachePath() {
        String home = zombie.ZomboidFileSystem.instance.getCacheDir();
        return Path.of(home).resolve("Lua").resolve(CACHE_NAME);
    }

    private static Path modernCachePath() {
        try {
            Method storage = zombie.ZomboidFileSystem.class.getMethod("getModStorageDir", String.class);
            Object folder = storage.invoke(zombie.ZomboidFileSystem.instance, STORAGE_ID);
            if (folder instanceof String text && !text.isBlank()) {
                return Path.of(text).resolve(CACHE_NAME);
            }
            return null;
        } catch (ReflectiveOperationException | RuntimeException | LinkageError absent) {
            return null;
        }
    }

    private static long epochSeconds() {
        return System.currentTimeMillis() / 1_000L;
    }

    private static void sleepSpacing() {
        try {
            Thread.sleep(REQUEST_SPACING_MILLIS);
        } catch (InterruptedException interrupted) {
            Thread.currentThread().interrupt();
        }
    }

    record RequestItem(String id, long updated) {
    }

    record Entry(String id, long updated, long fetchedAt, String status,
                 String note) {
    }
}
