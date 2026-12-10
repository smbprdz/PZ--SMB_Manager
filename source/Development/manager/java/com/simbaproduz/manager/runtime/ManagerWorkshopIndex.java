package com.simbaproduz.manager.runtime;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStreamReader;
import java.nio.channels.Channels;
import java.nio.channels.SeekableByteChannel;
import java.nio.charset.CodingErrorAction;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.OpenOption;
import java.nio.file.Path;
import java.nio.file.StandardOpenOption;
import java.nio.file.attribute.BasicFileAttributes;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.regex.Pattern;
import java.util.stream.Stream;


final class ManagerWorkshopIndex {

    private static final int MAX_ROOT_ENTRIES = 20_000;
    private static final int MAX_MOD_FOLDERS_PER_ITEM = 2_048;
    private static final int MAX_BUILD_FOLDERS_PER_MOD = 64;
    private static final int MAX_VISITED_ENTRIES = 100_000;
    private static final int MAX_DISCOVERED_IDS = 20_000;
    private static final int MAX_REQUESTED_IDS = 4_096;
    private static final int MAX_ID_CHARS = 256;
    private static final int MAX_REQUEST_CHARS = 512 * 1024;
    private static final int MAX_ANSWER_CHARS = 512 * 1024;
    private static final int MAX_MOD_INFO_LINES = 4_096;
    private static final int MAX_MOD_INFO_LINE_CHARS = 4_096;
    private static final long MAX_MOD_INFO_BYTES = 1024L * 1024L;
    private static final Pattern ITEM_NUMBER = Pattern.compile("[0-9]{1,20}");

    private ManagerWorkshopIndex() {
    }

    static String resolve(String contentRoot, String modIds) throws Exception {
        LinkedHashSet<String> wanted = requestedIds(modIds);
        Map<String, String> resolved = new LinkedHashMap<>();
        ScanBudget budget = new ScanBudget();
        boolean scanned = false;
        Path subscribedRoot = defaultRoot();
        if (pathExists(subscribedRoot)) {
            scanSubscribedRoot(requireContentRoot(contentRoot,
                    subscribedRoot), wanted, resolved, budget);
            scanned = true;
        } else if (contentRoot != null && !contentRoot.isBlank()) {
            throw new IOException("content_root_not_found");
        }
        for (Path authorRoot : defaultAuthorRoots()) {
            if (!pathExists(authorRoot)) {
                continue;
            }
            requirePlainDirectory(authorRoot, "author_workshop_root_invalid");
            scanAuthorRoot(authorRoot, wanted, resolved, budget);
            scanned = true;
        }
        if (!scanned) {
            throw new IOException("content_root_not_found");
        }
        return answer(wanted, resolved);
    }

    static String resolve(String contentRoot, String modIds, Path allowedRoot)
            throws Exception {
        Path root = requireContentRoot(contentRoot, allowedRoot);
        LinkedHashSet<String> wanted = requestedIds(modIds);
        Map<String, String> resolved = new LinkedHashMap<>();
        ScanBudget budget = new ScanBudget();
        scanSubscribedRoot(root, wanted, resolved, budget);
        return answer(wanted, resolved);
    }

    static String resolveAuthorPackages(Path packageRoot, String modIds)
            throws Exception {
        requirePlainDirectory(packageRoot, "author_workshop_root_invalid");
        LinkedHashSet<String> wanted = requestedIds(modIds);
        Map<String, String> resolved = new LinkedHashMap<>();
        scanAuthorRoot(packageRoot, wanted, resolved, new ScanBudget());
        return answer(wanted, resolved);
    }

    private static void scanSubscribedRoot(Path root,
            LinkedHashSet<String> wanted, Map<String, String> resolved,
            ScanBudget budget) throws IOException {
        for (Path item : numericItems(root)) {
            String number = item.getFileName().toString();
            for (String found : idsUnder(item, budget)) {
                record(found, number, wanted, resolved);
            }
        }
    }

    private static void scanAuthorRoot(Path root,
            LinkedHashSet<String> wanted, Map<String, String> resolved,
            ScanBudget budget) throws IOException {
        for (Path packageFolder : boundedList(root, MAX_ROOT_ENTRIES,
                "author_workshop_root_too_large")) {
            budget.visitPath();
            BasicFileAttributes attrs = Files.readAttributes(packageFolder,
                    BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
            if (attrs.isSymbolicLink() || attrs.isOther()) {
                throw new IOException("author_workshop_reparse_refused");
            }
            if (!attrs.isDirectory()) {
                continue;
            }
            String number = readWorkshopItemNumber(
                    packageFolder.resolve("workshop.txt"));
            if (number == null) {
                continue;
            }
            for (String found : idsUnderAuthorPackage(packageFolder,
                    budget)) {
                record(found, number, wanted, resolved);
            }
        }
    }

    private static void record(String found, String number,
            LinkedHashSet<String> wanted, Map<String, String> resolved)
            throws IOException {
        if (!wanted.contains(found)) {
            return;
        }
        String previous = resolved.putIfAbsent(found, number);
        if (previous != null && !previous.equals(number)) {
            throw new IOException("workshop_mod_id_ambiguous:" + found);
        }
    }

    private static String answer(LinkedHashSet<String> wanted,
            Map<String, String> resolved) throws IOException {
        StringBuilder answer = new StringBuilder();
        for (String id : wanted) {
            String item = resolved.get(id);
            if (item == null) {
                continue;
            }
            if (answer.length() > 0) {
                answer.append(';');
            }
            answer.append(id).append('=').append(item);
            if (answer.length() > MAX_ANSWER_CHARS) {
                throw new IOException("workshop_index_answer_too_large");
            }
        }
        return answer.toString();
    }

    private static Path requireContentRoot(String supplied, Path allowedRoot)
            throws IOException {
        if (allowedRoot == null) {
            throw new IOException("content_root_not_found");
        }
        Path allowed = allowedRoot.toAbsolutePath().normalize();
        Path requested = supplied == null || supplied.isBlank()
                ? allowed
                : Path.of(supplied).toAbsolutePath().normalize();
        if (!requested.equals(allowed)) {
            throw new IOException("content_root_outside_workshop");
        }
        requirePlainDirectory(allowed, "content_root_invalid");
        Path allowedReal = allowed.toRealPath(LinkOption.NOFOLLOW_LINKS);
        Path requestedReal = requested.toRealPath(LinkOption.NOFOLLOW_LINKS);
        if (!allowedReal.equals(requestedReal)) {
            throw new IOException("content_root_reparse_changed");
        }
        return allowed;
    }

    private static LinkedHashSet<String> requestedIds(String modIds) {
        if (modIds == null || modIds.isBlank()
                || modIds.length() > MAX_REQUEST_CHARS) {
            throw new IllegalArgumentException("mod_ids_invalid");
        }
        LinkedHashSet<String> wanted = new LinkedHashSet<>();
        for (String piece : modIds.split(";", -1)) {
            String value = piece.trim();
            if (value.isEmpty()) {
                continue;
            }
            if (!protocolSafeId(value)) {
                throw new IllegalArgumentException("mod_id_invalid");
            }
            wanted.add(value);
            if (wanted.size() > MAX_REQUESTED_IDS) {
                throw new IllegalArgumentException("too_many_mod_ids");
            }
        }
        if (wanted.isEmpty()) {
            throw new IllegalArgumentException("no_mod_id_asked");
        }
        return wanted;
    }

    private static List<Path> numericItems(Path root) throws IOException {
        List<Path> entries;
        try (Stream<Path> listed = Files.list(root)) {
            entries = listed.limit(MAX_ROOT_ENTRIES + 1L).toList();
        }
        if (entries.size() > MAX_ROOT_ENTRIES) {
            throw new IOException("workshop_root_too_large");
        }
        List<Path> items = new ArrayList<>();
        for (Path entry : entries) {
            String name = entry.getFileName().toString();
            if (!ITEM_NUMBER.matcher(name).matches()) {
                continue;
            }
            requirePlainDirectory(entry, "workshop_item_reparse_refused");
            items.add(entry);
        }
        items.sort(Comparator.comparing(path -> path.getFileName().toString()));
        return items;
    }

    private static List<String> idsUnder(Path item, ScanBudget budget)
            throws IOException {
        Path mods = item.resolve("mods");
        if (!Files.exists(mods, LinkOption.NOFOLLOW_LINKS)
                && !Files.isSymbolicLink(mods)) {
            return List.of();
        }
        return idsUnderModsFolder(mods, budget);
    }

    private static List<String> idsUnderAuthorPackage(Path packageFolder,
            ScanBudget budget) throws IOException {
        LinkedHashSet<String> found = new LinkedHashSet<>();
        List<Path> candidates = List.of(
                packageFolder.resolve("Contents").resolve("mods"),
                packageFolder.resolve("mods"));
        for (Path mods : candidates) {
            if (!Files.exists(mods, LinkOption.NOFOLLOW_LINKS)
                    && !Files.isSymbolicLink(mods)) {
                continue;
            }
            found.addAll(idsUnderModsFolder(mods, budget));
        }
        return new ArrayList<>(found);
    }

    private static List<String> idsUnderModsFolder(Path mods,
            ScanBudget budget) throws IOException {
        LinkedHashSet<String> found = new LinkedHashSet<>();
        requirePlainDirectory(mods, "workshop_reparse_refused");
        for (Path mod : boundedList(mods, MAX_MOD_FOLDERS_PER_ITEM,
                "workshop_item_too_large")) {
            budget.visitPath();
            BasicFileAttributes attrs = Files.readAttributes(mod,
                    BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
            if (attrs.isSymbolicLink() || attrs.isOther()) {
                throw new IOException("workshop_reparse_refused");
            }
            if (!attrs.isDirectory()) {
                continue;
            }
            collectIds(mod.resolve("mod.info"), found, budget);
            for (Path build : boundedList(mod,
                    MAX_BUILD_FOLDERS_PER_MOD,
                    "workshop_mod_folder_too_large")) {
                budget.visitPath();
                BasicFileAttributes buildAttrs = Files.readAttributes(build,
                        BasicFileAttributes.class,
                        LinkOption.NOFOLLOW_LINKS);
                if (buildAttrs.isSymbolicLink() || buildAttrs.isOther()) {
                    throw new IOException("workshop_reparse_refused");
                }
                if (buildAttrs.isDirectory()) {
                    collectIds(build.resolve("mod.info"), found, budget);
                }
            }
        }
        return new ArrayList<>(found);
    }

    private static String readWorkshopItemNumber(Path file)
            throws IOException {
        if (!Files.exists(file, LinkOption.NOFOLLOW_LINKS)
                && !Files.isSymbolicLink(file)) {
            return null;
        }
        BasicFileAttributes attrs = Files.readAttributes(file,
                BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
        if (!attrs.isRegularFile() || attrs.isSymbolicLink()
                || attrs.isOther() || attrs.size() <= 0
                || attrs.size() > MAX_MOD_INFO_BYTES) {
            throw new IOException("author_workshop_metadata_invalid");
        }
        String number = null;
        Set<OpenOption> options = Set.of(StandardOpenOption.READ,
                LinkOption.NOFOLLOW_LINKS);
        try (SeekableByteChannel channel = Files.newByteChannel(file, options);
                BufferedReader reader = new BufferedReader(new InputStreamReader(
                        Channels.newInputStream(channel), StandardCharsets.UTF_8.newDecoder()
                                .onMalformedInput(CodingErrorAction.REPLACE)
                                .onUnmappableCharacter(CodingErrorAction.REPLACE)))) {
            String line;
            int count = 0;
            while ((line = reader.readLine()) != null) {
                if (++count > MAX_MOD_INFO_LINES
                        || line.length() > MAX_MOD_INFO_LINE_CHARS) {
                    throw new IOException("author_workshop_metadata_too_large");
                }
                String trimmed = line.trim();
                if (!trimmed.isEmpty() && trimmed.charAt(0) == '\ufeff') {
                    trimmed = trimmed.substring(1).trim();
                }
                int separator = trimmed.indexOf('=');
                if (separator <= 0) {
                    continue;
                }
                String key = trimmed.substring(0, separator).trim()
                        .toLowerCase(java.util.Locale.ROOT);
                if (!key.equals("id") && !key.equals("publishedfileid")) {
                    continue;
                }
                String candidate = trimmed.substring(separator + 1).trim();
                if (!ITEM_NUMBER.matcher(candidate).matches()) {
                    throw new IOException("author_workshop_item_id_invalid");
                }
                if (number != null && !number.equals(candidate)) {
                    throw new IOException("author_workshop_item_id_ambiguous");
                }
                number = candidate;
            }
        }
        return number;
    }

    private static List<Path> boundedList(Path folder, int maximum,
            String error) throws IOException {
        List<Path> entries;
        try (Stream<Path> listed = Files.list(folder)) {
            entries = new ArrayList<>(listed.limit(maximum + 1L).toList());
        }
        if (entries.size() > maximum) {
            throw new IOException(error);
        }
        entries.sort(Comparator.comparing(path ->
                path.getFileName().toString()));
        return entries;
    }

    private static void collectIds(Path candidate,
            LinkedHashSet<String> found, ScanBudget budget)
            throws IOException {
        if (!Files.exists(candidate, LinkOption.NOFOLLOW_LINKS)
                && !Files.isSymbolicLink(candidate)) {
            return;
        }
        budget.visitPath();
        BasicFileAttributes attrs = Files.readAttributes(candidate,
                BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
        if (!attrs.isRegularFile() || attrs.isSymbolicLink()
                || attrs.isOther() || attrs.size() <= 0
                || attrs.size() > MAX_MOD_INFO_BYTES) {
            throw new IOException("workshop_mod_info_invalid");
        }
        for (String id : readIds(candidate)) {
            if (found.add(id)) {
                budget.discoverId();
            }
        }
    }

    private static List<String> readIds(Path file) throws IOException {
        List<String> ids = new ArrayList<>();
        Set<OpenOption> options = Set.of(StandardOpenOption.READ,
                LinkOption.NOFOLLOW_LINKS);
        try (SeekableByteChannel channel = Files.newByteChannel(file, options);
                BufferedReader reader = new BufferedReader(new InputStreamReader(
                        Channels.newInputStream(channel), StandardCharsets.UTF_8.newDecoder()
                                .onMalformedInput(CodingErrorAction.REPLACE)
                                .onUnmappableCharacter(CodingErrorAction.REPLACE)))) {
            if (channel.size() <= 0 || channel.size() > MAX_MOD_INFO_BYTES) {
                throw new IOException("workshop_mod_info_invalid");
            }
            String line;
            int count = 0;
            while ((line = reader.readLine()) != null) {
                if (++count > MAX_MOD_INFO_LINES
                        || line.length() > MAX_MOD_INFO_LINE_CHARS) {
                    throw new IOException("workshop_mod_info_too_large");
                }
                String trimmed = line.trim();
                if (!trimmed.startsWith("id=")) {
                    continue;
                }
                String value = trimmed.substring(3).trim();
                if (protocolSafeId(value) && !ids.contains(value)) {
                    ids.add(value);
                }
            }
        }
        return ids;
    }

    private static boolean protocolSafeId(String value) {
        if (value == null || value.isEmpty() || value.length() > MAX_ID_CHARS
                || value.indexOf(';') >= 0 || value.indexOf('=') >= 0) {
            return false;
        }
        for (int index = 0; index < value.length(); index++) {
            char part = value.charAt(index);
            if (part < 0x20 || part == 0x7f) {
                return false;
            }
        }
        return true;
    }

    private static void requirePlainDirectory(Path path, String error)
            throws IOException {
        BasicFileAttributes attrs = Files.readAttributes(path,
                BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
        if (!attrs.isDirectory() || attrs.isSymbolicLink() || attrs.isOther()) {
            throw new IOException(error);
        }
    }

    private static Path defaultRoot() {
        Path here = Path.of(System.getProperty("user.dir", "."))
                .toAbsolutePath().normalize();
        Path common = here.getParent();
        Path steamapps = common == null ? null : common.getParent();
        if (steamapps == null) {
            return null;
        }
        return steamapps.resolve("workshop").resolve("content")
                .resolve("108600");
    }

    private static List<Path> defaultAuthorRoots() {
        Path home = Path.of(System.getProperty("user.home", "."))
                .toAbsolutePath().normalize();
        return List.of(home.resolve("Zomboid").resolve("Workshop"),
                home.resolve("Zomboid_B42_Unstable").resolve("Workshop"));
    }

    private static boolean pathExists(Path path) {
        return path != null && (Files.exists(path, LinkOption.NOFOLLOW_LINKS)
                || Files.isSymbolicLink(path));
    }

    private static final class ScanBudget {
        private int visited;
        private int discovered;

        void visitPath() throws IOException {
            if (++visited > MAX_VISITED_ENTRIES) {
                throw new IOException("workshop_scan_too_large");
            }
        }

        void discoverId() throws IOException {
            if (++discovered > MAX_DISCOVERED_IDS) {
                throw new IOException("workshop_index_too_large");
            }
        }
    }
}
