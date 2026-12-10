package com.simbaproduz.manager.runtime;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.time.ZoneOffset;
import java.time.ZonedDateTime;
import java.time.format.DateTimeFormatter;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.Locale;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;
import java.util.zip.ZipOutputStream;













public final class ManagerDiagnosticsService {

    static final String CONSOLE_NAME = "console.txt";
    static final String LOG_ROOT_NAME = "SMB_ErrorLOG";
    static final String ARCHIVE_DIR_NAME = "arquivo";
    static final String LATEST_NAME = "latest.md";
    static final String SEEN_NAME = "seen.index";
    static final String SESSION_NAME = "session.index";
    static final String SUMMARY_NAME = "summary.index";
    private static final String ROW_SEPARATOR = "\t";
    private static final java.util.regex.Pattern WORKSHOP_PATH =
            java.util.regex.Pattern.compile(
                    "[\\\\/]content[\\\\/]108600[\\\\/](\\d+)"
                    + "[\\\\/]mods[\\\\/]([^\\\\/]+)[\\\\/]");
    private static final java.util.regex.Pattern LOCAL_MOD_PATH =
            java.util.regex.Pattern.compile(
                    "[\\\\/]Workshop[\\\\/][^\\\\/]+[\\\\/]Contents"
                    + "[\\\\/]mods[\\\\/]([^\\\\/]+)[\\\\/]");
    private static final java.util.regex.Pattern SECRET_VALUE =
            java.util.regex.Pattern.compile(
                    "(?i)(\\b(?:password|passwd|token|secret|client[_-]?secret|"
                    + "private[_-]?key|api[_-]?key|rconpassword|"
                    + "adminpassword|discordtoken)\\b\\s*[=:]\\s*)"
                    + "([^\\s,;]+)");
    private static final java.util.regex.Pattern SECRET_QUERY =
            java.util.regex.Pattern.compile(
                    "(?i)([?&](?:token|key|password|api[_-]?key)=)"
                    + "([^&\\s]+)");
    private static final java.util.regex.Pattern PROFILE_PATH =
            java.util.regex.Pattern.compile(
                    "(?i)([A-Za-z]:[\\\\/]{1,2}Users[\\\\/]{1,2})"
                    + "([^\\\\/\\r\\n:*?\"<>|]+)([\\\\/])");
    private static final java.util.regex.Pattern STEAM_ID =
            java.util.regex.Pattern.compile("\\b7656119\\d{10}\\b");
    private static final java.util.regex.Pattern IPV4_ADDRESS =
            java.util.regex.Pattern.compile(
                    "(?<![\\w.])(?:(?:25[0-5]|2[0-4]\\d|1\\d\\d|[1-9]?\\d)\\.)"
                    + "{3}(?:25[0-5]|2[0-4]\\d|1\\d\\d|[1-9]?\\d)"
                    + "(?!\\d|\\.\\d)");
    private static final java.util.regex.Pattern EMAIL_ADDRESS =
            java.util.regex.Pattern.compile(
                    "[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\\.[A-Za-z0-9-]+)*"
                    + "\\.[A-Za-z]{2,}");
    private static final java.util.regex.Pattern OBJECT_ADDRESS =
            java.util.regex.Pattern.compile("@[0-9a-fA-F]{4,}\\b");
    private static final java.util.regex.Pattern LOAD_LINE =
            java.util.regex.Pattern.compile(
                    "^LOG\\s*:\\s*Mod\\b[^>]*>\\s*loading\\s+(\\S+)\\s*$");
    private static final int LOAD_LOOKBACK_LINES = 200;
    private static final int MAX_ARCHIVES = 12;
    private static final java.util.regex.Pattern ARCHIVE_NAME =
            java.util.regex.Pattern.compile("\\d{4}-\\d{2}\\.zip");
    private static final String PROBE_FRAME =
            "AdvancedAnimator.searchFolders";
    private static final String PROBE_EXCEPTION =
            "java.nio.file.NoSuchFileException";
    private static final String PROBE_IDENTITY =
            "smb:optional-media-probe";
    private static final String PROBE_ORIGIN =
            "zombie.core.skinnedmodel.advancedanimation.AdvancedAnimator";
    private static final java.util.regex.Pattern MOD_FRAME_ANY =
            java.util.regex.Pattern.compile("Lua\\(\\(MOD:([^)]+)\\)\\)");
    private static final java.util.regex.Pattern LUA_MOD_FRAME =
            java.util.regex.Pattern.compile(
                    "Lua\\(\\(MOD:([^)]*)\\)\\)\\."
                    + "([A-Za-z0-9_$:.<>-]+)\\(([^()\\r\\n]+\\.lua):"
                    + "(\\d+)\\)");
    private static final java.util.regex.Pattern LUA_VANILLA_FRAME =
            java.util.regex.Pattern.compile(
                    "Lua\\(Vanilla\\)\\."
                    + "([A-Za-z0-9_$:.<>-]+)\\(([^()\\r\\n]+\\.lua):"
                    + "(\\d+)\\)");
    private static final java.util.regex.Pattern REQUIRE_TARGET =
            java.util.regex.Pattern.compile(
                    "require\\s*\\(\\s*[\\\"]([^\\\"]+)[\\\"]\\s*\\)");
    private static final java.util.regex.Pattern REQUIRE_SOURCE =
            java.util.regex.Pattern.compile(
                    "Lua\\(\\(MOD:[^)]+\\)\\)\\.([^>\\s]+)");
    private static final String FAILED_MARKER = " failed";
    private static final String TRANSLATION_EXCEPTION =
            "java.util.UnknownFormatConversionException";
    private static final String TRANSLATION_FRAME =
            "zombie.core.Translator.reportMissingArgumentsFromPastAbuse";
    private static final java.util.regex.Pattern TRANSLATION_CONVERSION =
            java.util.regex.Pattern.compile("Conversion = '(.)'");
    private static final java.util.regex.Pattern TILEDEF_RANGE =
            java.util.regex.Pattern.compile(
                    "tiledef=([^\\s]+)\\s+(\\d+)\\s+file number must be from"
                    + "\\s+(\\d+)\\s+to\\s+(\\d+)",
                    java.util.regex.Pattern.CASE_INSENSITIVE);
    private static final java.util.regex.Pattern EMITTER_FRAME =
            java.util.regex.Pattern.compile(
                    "(?:\\bat |>)\\s*([A-Za-z][A-Za-z0-9_$]*(?:\\.[A-Za-z0-9_$]+)*)\\s*>");
    private static final String CONTAINER_FRAME = "FluidContainerScript.load";
    private static final String CONTAINER_MARKER = "Sanitizing container name";
    private static final java.util.regex.Pattern CONTAINER_NAME =
            java.util.regex.Pattern.compile(
                    "Sanitizing container name '([^']+)'");
    private static final String TOKEN_OPEN = "<!-- smb ";
    private static final String TOKEN_CLOSE = " -->";
    private static final String ENGINE_PACKAGE = "zombie.";
    private static final String ENGINE_LOG_PACKAGE = "zombie.debug.";
    private static final String VANILLA_FRAME = "Lua(Vanilla)";
    private static final String MOD_FRAME_PREFIX = "Lua((MOD:";
    private static final String LUA_DUMP_MARKER = "dumping Lua stack trace";
    private static final String THROWN_MARKER = "Exception thrown";
    private static final String ENGINE_FALLBACK = "falling back";
    private static final String ENGINE_MISSING_CALLBACK = "no such function";
    private static final String ENGINE_MISSING_BONE = "could not find bone index";
    private static final String ENGINE_FONT_PAGE =
            "angelcodefont failed to load page";
    private static final String ENGINE_MANNEQUIN_ZONE =
            "mannequin zone missing properties";
    private static final String ENGINE_THUMP_SOUND =
            "missing thumpsound for breakable object";
    private static final String ENGINE_TILE_PROPERTY =
            "property name not found";
    private static final String ENGINE_TILE_PROPERTY_SOURCE =
            "tilepropertyaliasmap";
    private static final String ENGINE_MISSING_PROPERTIES = "missing properties";
    private static final String ENGINE_DUPLICATE_ROOM =
            "duplicate roomdef.metaid";
    private static final String PARTIAL_SUFFIX = ".partial";
    private static final String INCIDENT_SUFFIX = ".md";
    private static final java.util.regex.Pattern HASH_INDEX_ENTRY =
            java.util.regex.Pattern.compile("[0-9a-f]{12}");
    private static final int MAX_LOOSE = 20;
    private static final int MAX_BLOCK_LINES = 400;
    private static final int MAX_SEEN = 4000;
    private static final ThreadLocal<List<String>> MOD_FOLDERS =
            new ThreadLocal<>();
    private static final long MAX_CONSOLE_BYTES = 256L * 1024L * 1024L;
    private static final long MAX_INDEX_BYTES = 64L * 1024L;
    private static final long MAX_INCIDENT_BYTES = 2L * 1024L * 1024L;
    private static final int MAX_ENVIRONMENT_CHARS = 256 * 1024;
    private static final int MAX_LABEL_CHARS = 64 * 1024;
    private static final int MAX_TOKEN_SCAN_LINES = 64;
    private static final DateTimeFormatter STAMP =
            DateTimeFormatter.ofPattern("yyyyMMdd'T'HHmmss'Z'");
    private static final DateTimeFormatter MONTH =
            DateTimeFormatter.ofPattern("yyyy-MM");
    private static final DateTimeFormatter READABLE =
            DateTimeFormatter.ofPattern("yyyy-MM-dd HH:mm:ss");

    private ManagerDiagnosticsService() {
    }

    static Path requireZomboidRoot(String absoluteRoot) throws IOException {
        if (absoluteRoot == null || absoluteRoot.isBlank()) {
            throw new IOException("root_path_empty");
        }
        Path root = Path.of(absoluteRoot).toAbsolutePath().normalize();
        if (!Files.isDirectory(root, LinkOption.NOFOLLOW_LINKS)) {
            throw new IOException("root_not_a_directory");
        }
        return root;
    }

    static Path logHome(Path root) {
        return root.resolve(LOG_ROOT_NAME);
    }

    private static boolean plainDirectory(Path path) {
        try {
            var attrs = Files.readAttributes(path,
                    java.nio.file.attribute.BasicFileAttributes.class,
                    LinkOption.NOFOLLOW_LINKS);
            return attrs.isDirectory() && !attrs.isSymbolicLink()
                    && !attrs.isOther();
        } catch (IOException failure) {
            return false;
        }
    }

    private static Path requireLogHome(Path root, boolean create)
            throws IOException {
        Path normalizedRoot = requireZomboidRoot(root.toString());
        Path home = logHome(normalizedRoot).toAbsolutePath().normalize();
        if (!Files.exists(home, LinkOption.NOFOLLOW_LINKS)) {
            if (!create) {
                throw new IOException("diagnostics_home_missing");
            }
            try {
                Files.createDirectory(home);
            } catch (java.nio.file.FileAlreadyExistsException ignoredRace) {
                
            }
        }
        if (!plainDirectory(home)) {
            throw new IOException("diagnostics_home_invalid");
        }
        Path realRoot = normalizedRoot.toRealPath(LinkOption.NOFOLLOW_LINKS);
        Path realHome = home.toRealPath(LinkOption.NOFOLLOW_LINKS);
        if (!realHome.startsWith(realRoot)) {
            throw new IOException("diagnostics_home_escapes_root");
        }
        return home;
    }

    




    static String redact(String line) {
        return redact(line, null);
    }

    static String redact(String line, Set<String> kinds) {
        String home = System.getProperty("user.home");
        String redacted = line;
        if (home != null && !home.isBlank()) {
            String replaced = redacted.replace(home, "%USERPROFILE%");
            replaced = replaced.replace(home.replace('\\', '/'),
                    "%USERPROFILE%");
            if (!replaced.equals(redacted) && kinds != null) {
                kinds.add("user_home");
            }
            redacted = replaced;
        }
        redacted = mask(PROFILE_PATH, redacted, "$1<user>$3", kinds,
                "user_profile_path");
        redacted = mask(STEAM_ID, redacted, "<steamid>", kinds, "steam_id");
        redacted = mask(IPV4_ADDRESS, redacted, "<ip>", kinds, "ipv4");
        redacted = mask(EMAIL_ADDRESS, redacted, "<email>", kinds, "email");
        redacted = mask(SECRET_VALUE, redacted, "$1<redacted>", kinds,
                "key_value");
        redacted = mask(SECRET_QUERY, redacted, "$1<redacted>", kinds,
                "query_parameter");
        return redacted;
    }

    private static String mask(java.util.regex.Pattern pattern, String text,
            String replacement, Set<String> kinds, String kind) {
        java.util.regex.Matcher found = pattern.matcher(text);
        if (!found.find()) {
            return text;
        }
        if (kinds != null) {
            kinds.add(kind);
        }
        return found.replaceAll(replacement);
    }

    private static boolean startsRecord(String line, String marker) {
        return line.startsWith(marker) && line.length() > marker.length();
    }

    






    private static boolean continuesLuaFailure(String started, String line) {
        return started.contains(LUA_DUMP_MARKER)
                && line.contains(THROWN_MARKER);
    }

    static List<String> collectBlocks(List<String> lines) {
        BlockCollector collector = new BlockCollector();
        for (String line : lines) {
            collector.accept(line);
        }
        return collector.finish();
    }

    static boolean isLuaDebugScaffolding(String block) {
        if (block == null || block.isBlank()) {
            return false;
        }
        int newline = block.indexOf('\n');
        String first = newline < 0 ? block : block.substring(0, newline);
        if (!first.contains("KahluaThread.flushErrorMessage")) {
            return false;
        }
        if (first.contains("-------------------------------------------------------------")) {
            return true;
        }
        return first.contains(LUA_DUMP_MARKER)
                && block.contains("STACK TRACE")
                && block.contains("Lua((MOD:")
                && !block.contains(THROWN_MARKER);
    }

    private static List<Captured> collectCaptured(Path console)
            throws IOException {
        BlockCollector collector = new BlockCollector();
        try (BufferedReader reader = Files.newBufferedReader(console,
                StandardCharsets.UTF_8)) {
            String line;
            while ((line = reader.readLine()) != null) {
                collector.accept(line);
            }
        }
        collector.finish();
        return collector.captured;
    }

    record Captured(String block, String loadId) {
    }

    static String loadedModId(String line) {
        if (line == null) {
            return "";
        }
        java.util.regex.Matcher found = LOAD_LINE.matcher(line);
        return found.find() ? found.group(1) : "";
    }

    static boolean lookbackReaches(long loadLine, long blockLine) {
        return loadLine > 0L && blockLine > loadLine
                && blockLine - loadLine <= LOAD_LOOKBACK_LINES;
    }

    static boolean opensAsModWarning(String line) {
        return startsRecord(line, "WARN") && line.contains(MOD_FRAME_PREFIX)
                && line.contains(FAILED_MARKER);
    }

    static boolean startsModBlock(String line) {
        return line != null && line.startsWith("ERROR: Mod");
    }

    private static final class BlockCollector {
        private final List<String> blocks = new ArrayList<>();
        private final List<Captured> captured = new ArrayList<>();
        private StringBuilder current;
        private String started = "";
        private String currentLoad = "";
        private String lastLoad = "";
        private long lastLoadLine;
        private long lineNumber;
        private int used;

        private void close() {
            blocks.add(current.toString());
            captured.add(new Captured(current.toString(), currentLoad));
            current = null;
            currentLoad = "";
        }

        private void accept(String raw) {
            lineNumber++;
            String line = redact(raw);
            boolean isError = startsRecord(line, "ERROR");
            boolean opens = isError || opensAsModWarning(line);
            boolean breaks = startsRecord(line, "LOG")
                    || startsRecord(line, "WARN")
                    || used >= MAX_BLOCK_LINES
                    || (isError && !continuesLuaFailure(started, line));
            if (current != null && breaks) {
                close();
            }
            String loaded = loadedModId(line);
            if (!loaded.isEmpty()) {
                lastLoad = loaded;
                lastLoadLine = lineNumber;
            }
            if (current == null) {
                if (!opens) {
                    return;
                }
                current = new StringBuilder();
                started = line;
                used = 0;
                currentLoad = startsModBlock(line)
                        && lookbackReaches(lastLoadLine, lineNumber)
                        ? lastLoad : "";
            }
            current.append(line).append('\n');
            used++;
        }

        private List<String> finish() {
            if (current != null) {
                close();
            }
            return blocks;
        }
    }

    static ManagerDiagnosticOwnerResolver.Owner loadLineOwner(String block,
            String loadId) {
        if (loadId == null || loadId.isEmpty() || block == null
                || !"unknownmod".equals(attribute(block)[0])) {
            return null;
        }
        return ManagerDiagnosticOwnerResolver.Owner.loadLine(loadId);
    }

    static ManagerDiagnosticOwnerResolver.Owner resolveOwner(String block,
            ManagerDiagnosticOwnerResolver.Owner loadOwner) {
        List<String> folders = MOD_FOLDERS.get();
        ManagerDiagnosticOwnerResolver.Owner declared = folders == null
                ? ManagerDiagnosticOwnerResolver.resolve(block)
                : ManagerDiagnosticOwnerResolver.resolve(block, folders);
        return declared != null ? declared : loadOwner;
    }

    static void useModFolders(List<String> folders) {
        if (folders == null) {
            MOD_FOLDERS.remove();
        } else {
            MOD_FOLDERS.set(folders);
        }
    }

    







    static String normalizeIdentity(String block) {
        if (isOptionalMediaProbe(block)) {
            return PROBE_IDENTITY;
        }
        String safe = block == null ? "" : block;
        String signature = signatureOf(safe);
        if (signature.startsWith("lua.")) {
            String[] blame = attribute(safe);
            LuaFrame frame = primaryLuaFrame(safe);
            String location = frame == null ? "" : frame.owner() + "|"
                    + frame.file() + ":" + frame.line() + "|"
                    + frame.symbol();
            return "lua|" + signature + "|" + blame[0] + "|"
                    + blame[1] + "|" + location + "|"
                    + normalizeVolatile(firstMeaningfulLine(safe));
        }
        return normalizeVolatile(safe.replaceAll(
                "(?<=[\\\\/])[^\\\\/\\s]+\\.[A-Za-z0-9]{1,6}\\b",
                "<file>"));
    }

    private static String normalizeVolatile(String value) {
        return value.replaceAll("\\bf:\\d+\\b", "f:<n>")
                .replaceAll("\\s+st:[\\d,]+\\b", "")
                .replaceAll("0x[0-9a-fA-F]+", "0x<addr>")
                .replaceAll(OBJECT_ADDRESS.pattern(), "@<addr>");
    }

    









    static boolean isOptionalMediaProbe(String block) {
        return block.contains(PROBE_EXCEPTION) && block.contains(PROBE_FRAME);
    }

    


















    static boolean isModDependencyWarning(String block) {
        return block.startsWith("WARN")
                && block.contains(MOD_FRAME_PREFIX)
                && block.contains(FAILED_MARKER);
    }

    static String requireTarget(String block) {
        java.util.regex.Matcher found = REQUIRE_TARGET.matcher(block);
        return found.find() ? found.group(1) : "";
    }

    






    static boolean isContainerNameSanitised(String block) {
        return block.contains(CONTAINER_FRAME)
                && block.contains(CONTAINER_MARKER);
    }

    static String sanitisedName(String block) {
        java.util.regex.Matcher found = CONTAINER_NAME.matcher(block);
        return found.find() ? found.group(1) : "";
    }

    static boolean isTranslationFormatAbuse(String block) {
        return block.contains(TRANSLATION_EXCEPTION)
                && block.contains(TRANSLATION_FRAME);
    }

    static String translationConversion(String block) {
        java.util.regex.Matcher found = TRANSLATION_CONVERSION.matcher(block);
        return found.find() ? found.group(1) : "";
    }

    static String[] tileDefRange(String block) {
        java.util.regex.Matcher found = TILEDEF_RANGE.matcher(
                block == null ? "" : block);
        if (!found.find()) {
            return new String[0];
        }
        return new String[] {found.group(1), found.group(2), found.group(3),
                found.group(4)};
    }

    static String[] attribute(String block,
            ManagerDiagnosticOwnerResolver.Owner owner) {
        if (owner == null) {
            return attribute(block);
        }
        return new String[] {"mod", owner.display(), "",
                owner.workshopId()};
    }

    static String requireSource(String block) {
        java.util.regex.Matcher found = REQUIRE_SOURCE.matcher(block);
        return found.find() ? found.group(1) : "";
    }

    static String modFrameOwner(String block) {
        java.util.regex.Matcher found = MOD_FRAME_ANY.matcher(block);
        return found.find() ? found.group(1).trim() : "";
    }

    static record Forensic(String signature, String impact, String confidence,
            String action, String subsystem, String file, int line,
            String symbol, String ownerReason) {
    }

    private record LuaFrame(String owner, String file, int line,
            String symbol, boolean mod) {
    }

    static Forensic forensic(String block) {
        String safe = block == null ? "" : block;
        return forensic(safe, attribute(safe), null);
    }

    static Forensic forensic(String block, String[] blame,
            ManagerDiagnosticOwnerResolver.Owner owner) {
        String safe = block == null ? "" : block;
        LuaFrame frame = primaryLuaFrame(safe);
        String signature = forensicSignature(safe, blame);
        String recovery = recovery(safe);
        boolean loaded = owner != null && owner.fromLoadLine();
        boolean declared = owner != null && !loaded;
        String reason = owner == null ? ownerReason(blame, frame)
                : loaded ? "preceding_load_line"
                : "unique_tiledef_declaration";
        String subsystem = forensicSubsystem(signature, safe, blame);
        String action = !declared
                ? forensicAction(signature, safe, blame, frame)
                : "fix_tiledef";
        String confidence = loaded ? "medium"
                : declared ? "high"
                : forensicConfidence(signature, safe, blame, frame);
        String impact = forensicImpact(signature, recovery);
        return new Forensic(signature, impact, confidence, action, subsystem,
                declared ? owner.file() : frame == null ? "" : frame.file(),
                declared ? owner.line() : frame == null ? 0 : frame.line(),
                declared ? "tiledef"
                        : frame == null ? "" : frame.symbol(), reason);
    }

    static boolean isHarmlessGameLine(String signature) {
        return switch (signature == null ? "" : signature) {
            case "engine.font-page", "container.sanitised",
                 "media.optional-probe", "engine.fallback",
                 "engine.mannequin-zone", "engine.duplicate-room-meta",
                 "engine.thump-sound", "engine.tile-property-alias" -> true;
            default -> false;
        };
    }

    private static LuaFrame primaryLuaFrame(String block) {
        java.util.regex.Matcher mod = LUA_MOD_FRAME.matcher(block);
        boolean hasMod = mod.find();
        java.util.regex.Matcher vanilla = LUA_VANILLA_FRAME.matcher(block);
        boolean hasVanilla = vanilla.find();
        if (hasMod && (!hasVanilla || mod.start() < vanilla.start())) {
            return luaFrame(mod.group(1), mod.group(2), mod.group(3),
                    mod.group(4), true);
        }
        if (hasVanilla) {
            return luaFrame("Vanilla", vanilla.group(1), vanilla.group(2),
                    vanilla.group(3), false);
        }
        if (hasMod) {
            return luaFrame(mod.group(1), mod.group(2), mod.group(3),
                    mod.group(4), true);
        }
        return null;
    }

    private static LuaFrame luaFrame(String owner, String symbol,
            String file, String line, boolean mod) {
        try {
            return new LuaFrame(owner.trim(), file.trim(),
                    Integer.parseInt(line), symbol.trim(), mod);
        } catch (NumberFormatException ignored) {
            return null;
        }
    }

    private static String forensicSignature(String block, String[] blame) {
        String signature = signatureOf(block);
        if (!signature.isEmpty()) {
            return signature;
        }
        if ("mod".equals(blame[0]) || "unknownmod".equals(blame[0])) {
            return "mod.unknown";
        }
        if ("engine".equals(blame[0])) {
            return "engine.unknown";
        }
        return "unknown";
    }

    private static String forensicImpact(String signature, String recovery) {
        if (isHarmlessGameLine(signature)
                && !signature.equals("engine.duplicate-room-meta")) {
            return "info";
        }
        return switch (recovery) {
            case "aborted" -> "high";
            case "continued" -> "medium";
            case "repaired" -> "info";
            default -> "medium";
        };
    }

    private static String forensicConfidence(String signature, String block,
            String[] blame, LuaFrame frame) {
        if (frame != null && frame.mod()) {
            return "high";
        }
        if (isHarmlessGameLine(signature)) {
            return "high";
        }
        if (signature.startsWith("media.")
                || signature.startsWith("translation.")
                || signature.startsWith("container.")) {
            return "high";
        }
        if (signature.startsWith("engine.")) {
            return frame != null ? "high" : "low";
        }
        if ("unknownmod".equals(blame[0])
                || "unknown".equals(signature)
                || "mod.unknown".equals(signature)) {
            return "low";
        }
        if (workshopFromPath(block) != null || frame != null) {
            return "medium";
        }
        return "medium";
    }

    private static String forensicAction(String signature, String block,
            String[] blame, LuaFrame frame) {
        if (!requireTarget(block).isEmpty()) {
            return "check_dependency";
        }
        return switch (signature) {
            case "lua.call-nil", "lua.call-non-function",
                 "lua.index-non-table", "lua.concat" ->
                    frame != null && frame.mod()
                            ? "inspect_mod_frame" : "collect_context";
            case "translation.format" -> "inspect_translation";
            case "container.sanitised", "media.optional-probe" -> "none";
            case "mod.tiledef-range" -> "identify_mod";
            case "mod.unnamed" -> "identify_mod";
            case "engine.fallback", "engine.font-page",
                 "engine.mannequin-zone", "engine.duplicate-room-meta",
                 "engine.thump-sound", "engine.tile-property-alias" ->
                    "none";
            case "engine.missing-callback", "engine.missing-bone",
                 "engine.missing-properties" -> "identify_mod";
            case "engine.passers-by", "engine.alone", "engine.unknown" ->
                    recovery(block).equals("aborted")
                            ? "verify_game" : "collect_context";
            case "mod.unknown" -> frame != null && frame.mod()
                    ? "inspect_mod_frame" : "identify_mod";
            default -> "mod".equals(blame[0])
                    ? (frame != null && frame.mod()
                            ? "inspect_mod_frame" : "identify_mod")
                    : "collect_context";
        };
    }

    private static String forensicSubsystem(String signature, String block,
            String[] blame) {
        if (signature.startsWith("lua.") || !requireTarget(block).isEmpty()) {
            return "lua";
        }
        if (signature.startsWith("translation.")) {
            return "translation";
        }
        if (signature.startsWith("container.")) {
            return "script";
        }
        if (signature.startsWith("media.")) {
            return "animation";
        }
        if (signature.equals("engine.missing-bone")) {
            return "animation";
        }
        if (signature.equals("engine.missing-properties")
                || signature.equals("engine.mannequin-zone")
                || signature.equals("engine.duplicate-room-meta")
                || signature.equals("engine.thump-sound")
                || signature.equals("engine.tile-property-alias")) {
            return "world";
        }
        if (signature.equals("engine.font-page")) {
            return "ui";
        }
        if (signature.equals("engine.fallback")) {
            return "script";
        }
        if (signature.equals("engine.missing-callback")) {
            return "script";
        }
        if ("mod".equals(blame[0]) || "unknownmod".equals(blame[0])) {
            return "mod";
        }
        String origin = engineOrigin(block);
        if (origin.startsWith("zombie.network")) {
            return "network";
        }
        if (origin.startsWith("zombie.ui")) {
            return "ui";
        }
        if (origin.startsWith("zombie.characters")) {
            return "character";
        }
        if (origin.startsWith("zombie.iso")) {
            return "world";
        }
        if (origin.startsWith("zombie.core.skinnedmodel")) {
            return "animation";
        }
        return "engine";
    }

    private static String ownerReason(String[] blame, LuaFrame frame) {
        if (frame != null && frame.mod()) {
            return "primary_mod_frame";
        }
        if (frame != null) {
            return "vanilla_frame";
        }
        if ("mod".equals(blame[0]) && !blame[3].isEmpty()) {
            return "workshop_path";
        }
        if ("mod".equals(blame[0])) {
            return "mod_frame_without_location";
        }
        if ("unknownmod".equals(blame[0])) {
            return "mod_name_not_in_record";
        }
        if ("engine".equals(blame[0]) && !blame[1].isEmpty()) {
            return "engine_frame";
        }
        return "insufficient_attribution";
    }

    static String fingerprint(String block) throws IOException {
        return fingerprint(block, null);
    }

    static String fingerprint(String block,
            ManagerDiagnosticOwnerResolver.Owner loadOwner)
            throws IOException {
        try {
            MessageDigest digest = MessageDigest.getInstance("SHA-256");
            String identity = normalizeIdentity(block);
            if (loadOwner != null && loadOwner.fromLoadLine()) {
                identity = identity + "|owner:" + loadOwner.modId();
            }
            byte[] hash = digest.digest(
                    identity.getBytes(StandardCharsets.UTF_8));
            StringBuilder text = new StringBuilder();
            for (int index = 0; index < 6; index++) {
                text.append(String.format("%02x", hash[index]));
            }
            return text.toString();
        } catch (NoSuchAlgorithmException failure) {
            throw new IOException("digest_unavailable");
        }
    }

    



    private static String thrownDetail(String block) {
        String[] lines = block.split("\n");
        for (int index = 0; index < lines.length - 1; index++) {
            if (!lines[index].contains(THROWN_MARKER)) {
                continue;
            }
            String detail = lines[index + 1].trim();
            if (!detail.isEmpty()) {
                return detail;
            }
        }
        return null;
    }

    



    static String firstMeaningfulLine(String block) {
        String thrown = thrownDetail(block);
        if (thrown != null) {
            return thrown;
        }
        for (String line : block.split("\n")) {
            String trimmed = line.trim();
            if (trimmed.isEmpty() || trimmed.startsWith("-")
                    || trimmed.equals("STACK TRACE")) {
                continue;
            }
            int cut = trimmed.indexOf('>');
            if (cut >= 0 && cut + 1 < trimmed.length()) {
                trimmed = trimmed.substring(cut + 1).trim();
            }
            return trimmed.isEmpty() ? "unknown" : trimmed;
        }
        return "unknown";
    }

    




    static String frameOwner(String line) {
        String trimmed = line.trim();
        if (!trimmed.startsWith("Lua(")) {
            return null;
        }
        if (trimmed.startsWith(VANILLA_FRAME)) {
            return "";
        }
        if (trimmed.startsWith(MOD_FRAME_PREFIX)) {
            int end = trimmed.indexOf("))", MOD_FRAME_PREFIX.length());
            if (end > MOD_FRAME_PREFIX.length()) {
                return trimmed.substring(MOD_FRAME_PREFIX.length(), end).trim();
            }
        }
        return null;
    }

    





    static String engineOrigin(String block) {
        for (String line : block.split("\n")) {
            String trimmed = line.trim();
            if (!trimmed.startsWith(ENGINE_PACKAGE)
                    || trimmed.startsWith(ENGINE_LOG_PACKAGE)) {
                continue;
            }
            int cut = trimmed.indexOf('(');
            String frame = cut > 0 ? trimmed.substring(0, cut) : trimmed;
            int method = frame.lastIndexOf('.');
            return method > 0 ? frame.substring(0, method) : frame;
        }
        return "";
    }

    








    static String[] workshopFromPath(String block) {
        java.util.regex.Matcher found = WORKSHOP_PATH.matcher(block);
        if (found.find()) {
            return new String[] {found.group(2), found.group(1)};
        }
        java.util.regex.Matcher local = LOCAL_MOD_PATH.matcher(block);
        if (local.find()) {
            return new String[] {local.group(1), ""};
        }
        return null;
    }

    






    static String groupKey(String block, String[] blame) {
        if (isContainerNameSanitised(block)) {
            
            
            
            
            return "container:" + groupSummary(block);
        }
        if (isTranslationFormatAbuse(block)) {
            
            
            String conversion = translationConversion(block);
            return "translation:" + (conversion.isEmpty()
                    ? groupSummary(block) : flatten(conversion));
        }
        if (isOptionalMediaProbe(block)) {
            return "probe";
        }
        String lowerBlock = block.toLowerCase(Locale.ROOT);
        if (lowerBlock.contains(ENGINE_THUMP_SOUND)) {
            return "engine:thump-sound";
        }
        if (lowerBlock.contains(ENGINE_TILE_PROPERTY)
                && lowerBlock.contains(ENGINE_TILE_PROPERTY_SOURCE)) {
            return "engine:tile-property-alias";
        }
        String emitter = emitterFrame(block);
        if (!emitter.isEmpty()) {
            if (blame[0].equals("mod") && !blame[1].isEmpty()) {
                String target = requireTarget(block);
                if (!target.isEmpty()) {
                    return "mod:" + blame[1] + ":" + target;
                }
                String signature = signatureOf(block);
                return "mod:" + blame[1] + ":"
                        + (signature.isEmpty() ? emitter : signature)
                        + ":" + groupSummary(block);
            }
            
            
            
            
            
            return blame[0] + ":" + emitter + ":" + groupSummary(block);
        }
        if (blame[0].equals("mod") && !blame[1].isEmpty()) {
            String target = requireTarget(block);
            if (!target.isEmpty()) {
                return "mod:" + blame[1] + ":" + target;
            }
            String signature = signatureOf(block);
            return "mod:" + blame[1] + ":"
                    + (signature.isEmpty() ? "unknown" : signature)
                    + ":" + groupSummary(block);
        }
        if (blame[0].equals("engine") && !blame[1].isEmpty()) {
            return "engine:" + blame[1] + ":" + groupSummary(block);
        }
        if (blame[0].equals("unknownmod")) {
            
            
            
            return "mod.unnamed:" + groupSummary(block);
        }
        return blame[0] + ":" + groupSummary(block);
    }

    






    private static String groupSummary(String block) {
        String summary = normalizeIdentity(firstMeaningfulLine(block));
        summary = flatten(summary);
        if (summary.isEmpty()) {
            return "unknown";
        }
        
        
        return summary.length() > 180 ? summary.substring(0, 180) : summary;
    }

    





    static String emitterFrame(String block) {
        int stop = block.indexOf('\n');
        String first = stop < 0 ? block : block.substring(0, stop);
        java.util.regex.Matcher found = EMITTER_FRAME.matcher(first);
        return found.find() ? found.group(1) : "";
    }

    






    static String signatureOf(String block) {
        if (TILEDEF_RANGE.matcher(block).find()) {
            return "mod.tiledef-range";
        }
        if (isTranslationFormatAbuse(block)) {
            return "translation.format";
        }
        if (isContainerNameSanitised(block)) {
            return "container.sanitised";
        }
        if (isOptionalMediaProbe(block)) {
            return "media.optional-probe";
        }
        
        
        
        
        
        if (block.contains("Object tried to call nil")
                || block.contains("tried to call nil")) {
            return "lua.call-nil";
        }
        if (block.contains("tried to call a non-function")) {
            return "lua.call-non-function";
        }
        if (block.contains("attempted index of non-table")
                || block.contains("attempted index:")) {
            return "lua.index-non-table";
        }
        if (block.contains("__concat not defined for operands")) {
            return "lua.concat";
        }
        String[] blame = attribute(block);
        if (blame[0].equals("engine")) {
            String lower = block.toLowerCase(Locale.ROOT);
            if (lower.contains(ENGINE_FONT_PAGE)) {
                return "engine.font-page";
            }
            if (lower.contains(ENGINE_MANNEQUIN_ZONE)) {
                return "engine.mannequin-zone";
            }
            if (lower.contains(ENGINE_THUMP_SOUND)) {
                return "engine.thump-sound";
            }
            if (lower.contains(ENGINE_TILE_PROPERTY)
                    && lower.contains(ENGINE_TILE_PROPERTY_SOURCE)) {
                return "engine.tile-property-alias";
            }
            if (lower.contains(ENGINE_FALLBACK)) {
                return "engine.fallback";
            }
            if (lower.contains(ENGINE_MISSING_CALLBACK)) {
                return "engine.missing-callback";
            }
            if (lower.contains(ENGINE_MISSING_BONE)) {
                return "engine.missing-bone";
            }
            if (lower.contains(ENGINE_MISSING_PROPERTIES)) {
                return "engine.missing-properties";
            }
            if (lower.contains(ENGINE_DUPLICATE_ROOM)) {
                return "engine.duplicate-room-meta";
            }
        }
        if (blame[0].equals("unknownmod")) {
            return "mod.unnamed";
        }
        if (blame[0].equals("engine") && !blame[2].isEmpty()) {
            return "engine.passers-by";
        }
        if (blame[0].equals("engine")) {
            return "engine.alone";
        }
        return "";
    }

    static String[] attribute(String block) {
        if (isOptionalMediaProbe(block)) {
            return new String[] {"engine", PROBE_ORIGIN, "", ""};
        }
        if (isModDependencyWarning(block)) {
            String owner = modFrameOwner(block);
            if (!owner.isEmpty()) {
                return new String[] {"mod", owner, "", ""};
            }
        }
        String innermost = null;
        Set<String> involved = new LinkedHashSet<>();
        for (String line : block.split("\n")) {
            String owner = frameOwner(line);
            if (owner == null) {
                continue;
            }
            if (innermost == null) {
                innermost = owner;
            }
            if (!owner.isEmpty()) {
                involved.add(owner);
            }
        }
        String kind;
        String detail;
        String workshop = "";
        String[] signed = workshopFromPath(block);
        if (innermost != null && !innermost.isEmpty()) {
            kind = "mod";
            detail = innermost;
        } else if (signed != null) {
            kind = "mod";
            detail = signed[0];
            workshop = signed[1];
        } else if (innermost == null && block.startsWith("ERROR: Mod")) {
            kind = "unknownmod";
            detail = "";
        } else {
            kind = "engine";
            detail = engineOrigin(block);
        }
        if (workshop.isEmpty() && signed != null) {
            workshop = signed[1];
        }
        
        
        
        
        if (kind.equals("mod")) {
            involved.remove(detail);
        }
        return new String[] {kind, detail,
                involved.isEmpty() ? "" : String.join(", ", involved),
                workshop};
    }

    


















    static String recovery(String block) {
        String signature = signatureOf(block);
        String answer = switch (signature) {
            case "container.sanitised", "translation.format",
                 "media.optional-probe" -> "repaired";
            
            
            
            
            case "mod.unnamed", "mod.tiledef-range" -> "aborted";
            case "lua.call-nil", "lua.call-non-function",
                 "lua.index-non-table", "lua.concat" -> "aborted";
            case "engine.passers-by" -> engineRecovery(block);
            case "engine.fallback" -> "repaired";
            case "engine.font-page", "engine.mannequin-zone",
                 "engine.duplicate-room-meta", "engine.thump-sound",
                 "engine.tile-property-alias" -> "continued";
            case "engine.missing-callback" -> "aborted";
            case "engine.alone", "engine.missing-bone",
                 "engine.missing-properties" -> engineRecovery(block);
            default -> "unknown";
        };
        
        
        
        
        
        if (answer.equals("unknown") && block.contains(THROWN_MARKER)) {
            return "aborted";
        }
        return answer;
    }

    private static String engineRecovery(String block) {
        String lower = block == null ? "" : block.toLowerCase(Locale.ROOT);
        if (lower.contains(ENGINE_FALLBACK)) {
            return "repaired";
        }
        if (block != null && block.contains(THROWN_MARKER)) {
            return "aborted";
        }
        if (lower.contains(ENGINE_MISSING_CALLBACK)
                || lower.contains(" abandoned")
                || lower.contains(" failed")) {
            return "aborted";
        }
        return "unknown";
    }

    static boolean originIsMod(String block) {
        return attribute(block)[0].equals("mod");
    }

    static Set<String> readSeen(Path home) throws IOException {
        Set<String> seen = new LinkedHashSet<>();
        Path index = home.resolve(SEEN_NAME);
        if (!Files.isRegularFile(index, LinkOption.NOFOLLOW_LINKS)) {
            return seen;
        }
        if (Files.size(index) > MAX_INDEX_BYTES) {
            throw new IOException("diagnostics_seen_too_large");
        }
        List<String> lines = Files.readAllLines(index, StandardCharsets.UTF_8);
        if (lines.size() > MAX_SEEN) {
            throw new IOException("diagnostics_seen_too_many");
        }
        for (String line : lines) {
            String trimmed = line.trim();
            if (!trimmed.isEmpty()) {
                if (!HASH_INDEX_ENTRY.matcher(trimmed).matches()) {
                    throw new IOException("diagnostics_seen_invalid");
                }
                seen.add(trimmed);
            }
        }
        return seen;
    }

    static void writeSeen(Path home, Set<String> seen) throws IOException {
        List<String> ordered = new ArrayList<>(seen);
        int excess = ordered.size() - MAX_SEEN;
        if (excess > 0) {
            ordered = ordered.subList(excess, ordered.size());
        }
        Path index = home.resolve(SEEN_NAME);
        Path staged = home.resolve(SEEN_NAME + PARTIAL_SUFFIX);
        Files.write(staged, ordered, StandardCharsets.UTF_8);
        Files.move(staged, index, StandardCopyOption.REPLACE_EXISTING,
                StandardCopyOption.ATOMIC_MOVE);
    }

    private static void writeSession(Path home, Set<String> session)
            throws IOException {
        if (session.size() > MAX_SEEN) {
            throw new IOException("diagnostics_session_too_many");
        }
        Path target = home.resolve(SESSION_NAME);
        Path staged = home.resolve(SESSION_NAME + PARTIAL_SUFFIX);
        Files.writeString(staged, String.join("\n", session) + "\n",
                StandardCharsets.UTF_8);
        if (Files.size(staged) > MAX_INDEX_BYTES) {
            Files.deleteIfExists(staged);
            throw new IOException("diagnostics_session_too_large");
        }
        Files.move(staged, target, StandardCopyOption.REPLACE_EXISTING,
                StandardCopyOption.ATOMIC_MOVE);
    }

    





    static String readTokens(Path incident) {
        try {
            if (!Files.isRegularFile(incident, LinkOption.NOFOLLOW_LINKS)
                    || Files.size(incident) > MAX_INCIDENT_BYTES) {
                return "";
            }
            int scanned = 0;
            for (String line : Files.readAllLines(incident,
                    StandardCharsets.UTF_8)) {
                if (++scanned > MAX_TOKEN_SCAN_LINES) {
                    return "";
                }
                int open = line.indexOf(TOKEN_OPEN);
                int close = open < 0 ? -1 : line.indexOf(TOKEN_CLOSE, open);
                if (close > open) {
                    return line.substring(open + TOKEN_OPEN.length(), close);
                }
            }
        } catch (IOException ignored) {
            return "";
        }
        return "";
    }

    





    private static String flatten(String value) {
        return value.replace(ROW_SEPARATOR, " ").replace("|", " ")
                .replace(">", " ").replace("<", " ")
                .replace("\n", " ").trim();
    }

    





    private static int recoveryRank(String tokens) {
        if (tokens.contains("recovery=aborted")) {
            return 0;
        }
        if (tokens.contains("recovery=continued")) {
            return 1;
        }
        if (tokens.contains("recovery=unknown")) {
            return 2;
        }
        return 3;
    }

    






    static Set<String> readSession(Path home) throws IOException {
        Set<String> current = new LinkedHashSet<>();
        Path index = home.resolve(SESSION_NAME);
        if (!Files.isRegularFile(index, LinkOption.NOFOLLOW_LINKS)) {
            return current;
        }
        if (Files.size(index) > MAX_INDEX_BYTES) {
            throw new IOException("diagnostics_session_too_large");
        }
        List<String> lines = Files.readAllLines(index, StandardCharsets.UTF_8);
        if (lines.size() > MAX_SEEN) {
            throw new IOException("diagnostics_session_too_many");
        }
        for (String line : lines) {
            String trimmed = line.trim();
            if (!trimmed.isEmpty()) {
                if (!HASH_INDEX_ENTRY.matcher(trimmed).matches()) {
                    
                    
                    
                    
                    throw new IOException("diagnostics_session_invalid");
                }
                current.add(trimmed);
            }
        }
        return current;
    }

    



    static synchronized String listSummary(Path root) throws IOException {
        Path home = requireLogHome(root, false);
        Set<String> session = readSession(home);
        List<Path> incidents = listIncidents(home);
        boolean sessionWasScanned = Files.isRegularFile(
                home.resolve(SESSION_NAME), LinkOption.NOFOLLOW_LINKS);
        if (sessionWasScanned) {
            List<Path> scoped = new ArrayList<>();
            for (Path incident : incidents) {
                String name = incident.getFileName().toString();
                for (String hash : session) {
                    if (name.contains(hash)) {
                        scoped.add(incident);
                        break;
                    }
                }
            }
            incidents = scoped;
        }
        List<String[]> rows = new ArrayList<>();
        for (int index = incidents.size() - 1; index >= 0; index--) {
            Path incident = incidents.get(index);
            String tokens = readTokens(incident);
            if (!hasTokenContract(tokens)) {
                throw new IOException("diagnostics_incident_invalid");
            }
            rows.add(new String[] {incident.getFileName().toString(),
                    tokens});
        }
        rows.sort(Comparator.comparingInt(row -> recoveryRank(row[1])));
        StringBuilder text = new StringBuilder();
        for (String[] row : rows) {
            if (text.length() > 0) {
                text.append('\n');
            }
            text.append(row[0]).append(ROW_SEPARATOR).append(row[1]);
        }
        return text.toString();
    }

    private static boolean hasTokenContract(String tokens) {
        if (tokens == null || tokens.isBlank()) {
            return false;
        }
        return tokens.contains("recovery=") && tokens.contains("origin=")
                && tokens.contains("group=") && tokens.contains("summary=");
    }

    static List<Path> listIncidents(Path home) throws IOException {
        List<Path> found = new ArrayList<>();
        if (!Files.isDirectory(home, LinkOption.NOFOLLOW_LINKS)) {
            return found;
        }
        try (var stream = Files.list(home)) {
            stream.filter(p -> Files.isRegularFile(p,
                            LinkOption.NOFOLLOW_LINKS))
                    .filter(p -> p.getFileName().toString()
                            .endsWith(INCIDENT_SUFFIX))
                    .filter(p -> !p.getFileName().toString()
                            .equals(LATEST_NAME))
                    .sorted(Comparator.comparing(
                            p -> p.getFileName().toString()))
                    .forEach(found::add);
        }
        return found;
    }

    



    static String readableStamp(String stamp) {
        if (stamp.length() < 16) {
            return stamp;
        }
        return stamp.substring(0, 4) + "-" + stamp.substring(4, 6) + "-"
                + stamp.substring(6, 8) + " " + stamp.substring(9, 11) + ":"
                + stamp.substring(11, 13) + ":" + stamp.substring(13, 15)
                + " UTC";
    }

    static Path locate(Path home, String hash) throws IOException {
        for (Path incident : listIncidents(home)) {
            if (incident.getFileName().toString()
                    .endsWith("-" + hash + INCIDENT_SUFFIX)) {
                return incident;
            }
        }
        return null;
    }

    private static String readQuietly(Path incident) {
        try {
            if (!Files.isRegularFile(incident, LinkOption.NOFOLLOW_LINKS)
                    || Files.size(incident) > MAX_INCIDENT_BYTES) {
                return null;
            }
            return Files.readString(incident, StandardCharsets.UTF_8);
        } catch (IOException ignored) {
            return null;
        }
    }

    





    static Map<String, String> parseLabels(String labels) {
        Map<String, String> map = new LinkedHashMap<>();
        if (labels == null || labels.isBlank()) {
            return map;
        }
        for (String line : labels.split("\n")) {
            int split = line.indexOf('=');
            if (split > 0 && split + 1 <= line.length()) {
                map.put(line.substring(0, split).trim(),
                        line.substring(split + 1).trim());
            }
        }
        return map;
    }

    private static String label(Map<String, String> labels, String key,
            String fallback) {
        String value = labels.get(key);
        return value != null && !value.isEmpty() ? value : fallback;
    }

    private static String cell(String value) {
        return value.replace("|", "\\|");
    }

    private static String originText(Map<String, String> labels,
            String[] blame) {
        if (blame[0].equals("mod")) {
            return blame[1];
        }
        if (blame[0].equals("unknownmod")) {
            return label(labels, "origin.unknownmod",
                    "Mod not identified by the stack");
        }
        String engine = label(labels, "origin.engine", "Engine");
        return blame[1].isEmpty() ? engine : engine + " - " + blame[1];
    }

    static String renderIncident(String stamp, String hash, String block,
            int occurrences, String environment, String labelSource,
            Set<String> callers) {
        return renderIncident(stamp, hash, block, occurrences, environment,
                labelSource, callers, null);
    }

    static String renderIncident(String stamp, String hash, String block,
            int occurrences, String environment, String labelSource,
            Set<String> callers,
            ManagerDiagnosticOwnerResolver.Owner owner) {
        Map<String, String> labels = parseLabels(labelSource);
        String[] blame = attribute(block, owner);
        String level = recovery(block);
        Forensic forensic = forensic(block, blame, owner);
        String required = requireTarget(block);
        String callerText = callers == null ? "" : String.join(", ", callers);
        StringBuilder text = new StringBuilder();
        text.append("# ").append(label(labels, "incident", "Incident"))
                .append(' ').append(hash).append("\n\n");
        text.append(TOKEN_OPEN).append("recovery=").append(level)
                .append("|origin=").append(blame[0])
                .append("|detail=").append(flatten(blame[1]))
                .append("|workshop=").append(blame[3])
                .append("|group=").append(flatten(groupKey(block, blame)))
                .append("|missing=").append(flatten(required))
                .append("|callers=").append(flatten(callerText))
                .append("|involved=").append(flatten(blame[2]))
                .append("|times=").append(occurrences)
                .append("|signature=").append(flatten(forensic.signature()))
                .append("|impact=").append(flatten(forensic.impact()))
                .append("|confidence=").append(flatten(forensic.confidence()))
                .append("|action=").append(flatten(forensic.action()))
                .append("|subsystem=").append(flatten(forensic.subsystem()))
                .append("|file=").append(flatten(forensic.file()))
                .append("|line=").append(forensic.line())
                .append("|symbol=").append(flatten(forensic.symbol()))
                .append("|ownerReason=").append(flatten(
                        forensic.ownerReason()))
                
                
                
                
                
                
                
                .append("|summary=").append(flatten(
                        firstMeaningfulLine(block)))
                .append(TOKEN_CLOSE).append("\n\n");
        text.append("| ").append(label(labels, "field", "Field")).append(" | ")
                .append(label(labels, "value", "Value")).append(" |\n");
        text.append("| --- | --- |\n");
        text.append("| ").append(label(labels, "when", "When")).append(" | ")
                .append(readableStamp(stamp)).append(" |\n");
        text.append("| ").append(label(labels, "recovery",
                        "What the game did"))
                .append(" | ")
                .append(label(labels, "recovery." + level, level))
                .append(" |\n");
        text.append("| ").append(label(labels, "origin", "Origin"))
                .append(" | ").append(cell(originText(labels, blame)))
                .append(" |\n");
        text.append("| ").append(label(labels, "involved", "Involved"))
                .append(" | ")
                .append(cell(blame[2].isEmpty()
                        ? label(labels, "involved.none", "none") : blame[2]))
                .append(" |\n");
        text.append("| ").append(label(labels, "occurrences", "Occurrences"))
                .append(" | ").append(occurrences).append(' ')
                .append(label(labels, "session", "this session"))
                .append(" |\n");
        text.append("| ").append(label(labels, "identity", "Identity"))
                .append(" | ").append(hash).append(" |\n");
        text.append("| ").append(label(labels, "summary", "Summary"))
                .append(" | ").append(cell(firstMeaningfulLine(block)))
                .append(" |\n");
        String reading = diagnosis(block, blame, labels, callers);
        if (!reading.isEmpty()) {
            text.append("\n## ")
                    .append(label(labels, "diagnosis", "Diagnosis"))
                    .append("\n\n").append(reading).append('\n');
        }
        text.append("\n## ").append(label(labels, "trace", "Trace"))
                .append("\n\n```text\n");
        text.append(block);
        if (!block.endsWith("\n")) {
            text.append('\n');
        }
        text.append("```\n");
        if (environment != null && !environment.isBlank()) {
            String safeEnvironment = redact(environment);
            text.append("\n## ")
                    .append(label(labels, "environment", "Environment"))
                    .append("\n\n```text\n");
            text.append(safeEnvironment);
            if (!safeEnvironment.endsWith("\n")) {
                text.append('\n');
            }
            text.append("```\n");
        }
        return text.toString();
    }

    





    private static String fact(Map<String, String> labels, String key,
            String value) {
        return label(labels, key, key) + ": " + value + "\n";
    }

    










    static String diagnosis(String block, String[] blame,
            Map<String, String> labels, Set<String> callers) {
        String[] tileDef = tileDefRange(block);
        if (tileDef.length == 4) {
            String key = blame[0].equals("mod")
                    ? "diagnosis.tiledef.resolved"
                    : "diagnosis.tiledef.unknown";
            String fallback = blame[0].equals("mod")
                    ? "An installed mod declares a tile file number outside the"
                    + " range accepted by this build. The exact owner was found"
                    + " by matching the declaration in its mod.info. The game"
                    + " stopped reading that file at this line; this does not"
                    + " mean the current save was damaged."
                    : "An installed mod declares a tile file number outside the"
                    + " range accepted by this build. The game stopped reading"
                    + " that mod.info at this line, but the console did not name"
                    + " the owner and no unique declaration was found.";
            return label(labels, key, fallback) + "\n\n"
                    + fact(labels, "fact.name", tileDef[0])
                    + fact(labels, "fact.number", tileDef[1])
                    + fact(labels, "fact.allowed",
                            tileDef[2] + " - " + tileDef[3]);
        }
        String required = requireTarget(block);
        if (!required.isEmpty()) {
            String reading = label(labels, "diagnosis.require",
                    "A Lua file requested another Lua file with require, but "
                    + "the requested path was not available in the active Lua "
                    + "roots. The call returned no module, so the next use of "
                    + "that value may fail. The trace identifies the caller; "
                    + "this report does not assume whether the cause is a "
                    + "missing dependency, a load-order problem, or a typo.");
            StringBuilder text = new StringBuilder(reading);
            text.append("\n\n").append(fact(labels, "fact.missing",
                    required));
            if (callers != null && !callers.isEmpty()) {
                text.append(fact(labels, "fact.caller",
                        String.join(", ", callers)));
            }
            return text.toString();
        }
        if (isTranslationFormatAbuse(block)) {
            String conversion = translationConversion(block);
            return label(labels, "diagnosis.translation",
                    "The game formatted a translated line and could not parse "
                    + "a per cent sequence inside it. The engine logs the "
                    + "failure, then repairs the line by escaping the stray "
                    + "character and formatting it again, so the text still "
                    + "renders and nothing is broken on screen. The log does "
                    + "not name the translation key, and the mods in the "
                    + "stack are the ones whose getText call passed through, "
                    + "not necessarily the owner of the line.")
                    + "\n\n"
                    + fact(labels, "fact.conversion",
                            conversion.isEmpty() ? "?" : conversion);
        }
        if (isContainerNameSanitised(block)) {
            String name = sanitisedName(block);
            return label(labels, "diagnosis.container",
                    "A fluid container was declared with a space in its name. "
                    + "The game rewrites the name while loading the script and "
                    + "keeps going, so the item works normally. The line is "
                    + "printed as an error but nothing is wrong.")
                    + (name.isEmpty() ? ""
                            : "\n\n" + fact(labels, "fact.name", name));
        }
        if (isOptionalMediaProbe(block)) {
            return label(labels, "diagnosis.probe",
                    "The engine looks for optional animation folders in every "
                    + "mod and logs an exception when they are absent. "
                    + "Nothing is wrong.");
        }
        String engineSignature = signatureOf(block);
        if (engineSignature.equals("engine.fallback")) {
            return label(labels, "diagnosis.engine.fallback",
                    "The game could not use the preferred definition and chose "
                    + "a documented fallback instead. This record is evidence "
                    + "of that choice, not a sign that anything broke.");
        }
        if (engineSignature.equals("engine.font-page")) {
            return label(labels, "diagnosis.engine.fontpage",
                    "The game looked for an optional font image that is not "
                    + "present in this version and kept the font it already "
                    + "had. The text on screen is not affected.");
        }
        if (engineSignature.equals("engine.mannequin-zone")) {
            return label(labels, "diagnosis.engine.mannequin",
                    "The base game map declares a mannequin zone without "
                    + "settings, and the game ignores that zone. No mod is "
                    + "involved.");
        }
        if (engineSignature.equals("engine.thump-sound")) {
            return label(labels, "diagnosis.engine.thumpsound",
                    "A base game fence tile has no impact sound assigned. The "
                    + "fence still works; hitting it just uses the default "
                    + "sound. No mod is involved.");
        }
        if (engineSignature.equals("engine.tile-property-alias")) {
            return label(labels, "diagnosis.engine.tileproperty",
                    "While building its table of tile properties, the game "
                    + "looked up a property name that this version does not "
                    + "define and used the default value. No mod is involved.");
        }
        if (engineSignature.equals("engine.missing-callback")) {
            return label(labels, "diagnosis.engine.missingcallback",
                    "The game tried to call a callback that was not available. "
                    + "The console did not identify the mod that declared it, "
                    + "so match the callback name against the active map and "
                    + "object scripts before blaming a mod.");
        }
        if (engineSignature.equals("engine.missing-bone")) {
            return label(labels, "diagnosis.engine.missingbone",
                    "The animation system could not resolve a bone name in an "
                    + "asset. The owner is not present in this stack, so inspect "
                    + "the active model or animation mod and reproduce once "
                    + "before changing the load order.");
        }
        if (engineSignature.equals("engine.missing-properties")) {
            return label(labels, "diagnosis.engine.missingproperties",
                    "A world object or zone entry was missing properties expected "
                    + "by the game. The log does not identify its owner; compare "
                    + "the map or object definitions in the active mods.");
        }
        if (engineSignature.equals("engine.duplicate-room-meta")) {
            return label(labels, "diagnosis.engine.duplicateroom",
                    "Two map rooms use the same code and the game merges them. "
                    + "This is harmless in the base game. With map mods active "
                    + "it can also come from overlapping map data, so compare "
                    + "the map order and the coordinates in the trace only if "
                    + "something looks wrong in the world.");
        }
        if (engineSignature.equals("mod.unnamed") && blame[0].equals("mod")) {
            return label(labels, "diagnosis.unnamed.named",
                    "The game reported a problem while reading a mod's "
                    + "information file and did not name the mod. The mod "
                    + "shown is the one from the nearest preceding loading "
                    + "line of the console, so treat the name as likely and "
                    + "not proven.");
        }
        if (blame[0].equals("engine")
                && recovery(block).equals("unknown")) {
            return label(labels, "diagnosis.engine.uncertain",
                    "The log reports an engine-side message but does not state "
                    + "whether the operation continued or stopped. The original "
                    + "trace is preserved so this record is not turned into a "
                    + "false accusation.");
        }
        if (blame[0].equals("engine") && !blame[2].isEmpty()) {
            return label(labels, "diagnosis.engine.involved",
                    "The failure happened in game code. The mods listed below "
                    + "only appear in the call stack because they passed "
                    + "through; none of them failed. The pause screen marks "
                    + "every mod in the stack in red without that "
                    + "distinction, which is why more mods look broken there "
                    + "than here.")
                    + "\n\n" + fact(labels, "fact.passedthrough", blame[2]);
        }
        if (blame[0].equals("engine")) {
            return label(labels, "diagnosis.engine",
                    "The failure happened in game code, with no mod in the "
                    + "call stack.");
        }
        if (blame[0].equals("unknownmod")) {
            return label(labels, "diagnosis.unknownmod",
                    "The game reported a mod problem without naming the mod. "
                    + "The name is printed on a separate line and is not part "
                    + "of this record.");
        }
        String signature = signatureOf(block);
        if (signature.equals("lua.call-nil")) {
            return label(labels, "diagnosis.lua.callnil",
                    "The Lua VM tried to call a nil value. The trace shows the "
                    + "mod frame and line, but the console cannot distinguish a "
                    + "misspelled symbol, load-order issue, or API that is not "
                    + "available in this build. Inspect that exact frame first.");
        }
        if (signature.equals("lua.call-non-function")) {
            return label(labels, "diagnosis.lua.callnonfunction",
                    "The Lua VM tried to call a value that is not a function. "
                    + "Use the exact mod frame and line in the trace to inspect "
                    + "the value that was overwritten or returned.");
        }
        if (signature.equals("lua.index-non-table")) {
            return label(labels, "diagnosis.lua.indextable",
                    "The Lua VM indexed a value that is not a table. The trace "
                    + "is the authority for the failing line; the report does not "
                    + "infer which assignment produced the value.");
        }
        if (signature.equals("lua.concat")) {
            return label(labels, "diagnosis.lua.concat",
                    "The Lua VM could not concatenate the values at the reported "
                    + "line. Inspect the exact frame for a missing or unexpected "
                    + "value rather than changing unrelated mods.");
        }
        Forensic forensic = forensic(block);
        String generic = label(labels, "diagnosis.unknown",
                "The game reported an error, but this signature is not in the "
                + "known catalogue yet. The report preserved the original "
                + "message and stack, so the next step is to inspect the "
                + "recorded frame and verify whether the game continued or "
                + "abandoned the operation. No mod is blamed without an "
                + "attribution frame.");
        return generic + "\n\n" + fact(labels, "fact.signature",
                forensic.signature()) + fact(labels, "fact.action",
                        forensic.action());
    }

    




    static void archive(Path home, List<Path> retiring) throws IOException {
        if (retiring.isEmpty()) {
            return;
        }
        Path archiveDir = home.resolve(ARCHIVE_DIR_NAME);
        Files.createDirectories(archiveDir);
        String month = ZonedDateTime.now(ZoneOffset.UTC).format(MONTH);
        String stampedMonth = retiring.get(0).getFileName().toString();
        if (stampedMonth.length() >= 6) {
            month = stampedMonth.substring(0, 4) + "-"
                    + stampedMonth.substring(4, 6);
        }
        Path target = archiveDir.resolve(month + ".zip");
        Path staged = archiveDir.resolve(month + ".zip" + PARTIAL_SUFFIX);
        Files.deleteIfExists(staged);
        Set<String> written = new LinkedHashSet<>();
        try (OutputStream raw = Files.newOutputStream(staged);
                ZipOutputStream zip = new ZipOutputStream(raw)) {
            if (Files.isRegularFile(target, LinkOption.NOFOLLOW_LINKS)) {
                try (ZipFile existing = new ZipFile(target.toFile())) {
                    var entries = existing.entries();
                    while (entries.hasMoreElements()) {
                        ZipEntry entry = entries.nextElement();
                        if (entry.isDirectory()
                                || !written.add(entry.getName())) {
                            continue;
                        }
                        zip.putNextEntry(new ZipEntry(entry.getName()));
                        try (InputStream source =
                                existing.getInputStream(entry)) {
                            source.transferTo(zip);
                        }
                        zip.closeEntry();
                    }
                }
            }
            for (Path incident : retiring) {
                String name = incident.getFileName().toString();
                if (!written.add(name)) {
                    continue;
                }
                zip.putNextEntry(new ZipEntry(name));
                zip.write(Files.readAllBytes(incident));
                zip.closeEntry();
            }
        } catch (IOException failure) {
            Files.deleteIfExists(staged);
            throw failure;
        }
        Files.move(staged, target, StandardCopyOption.REPLACE_EXISTING,
                StandardCopyOption.ATOMIC_MOVE);
        for (Path incident : retiring) {
            Files.deleteIfExists(incident);
        }
        pruneArchives(archiveDir);
    }

    static void pruneArchives(Path archiveDir) throws IOException {
        List<Path> zips = new ArrayList<>();
        try (var stream = Files.list(archiveDir)) {
            stream.filter(path -> Files.isRegularFile(path,
                            LinkOption.NOFOLLOW_LINKS))
                    .filter(path -> ARCHIVE_NAME.matcher(
                            path.getFileName().toString()).matches())
                    .sorted(Comparator.comparing(
                            path -> path.getFileName().toString()))
                    .forEach(zips::add);
        }
        for (int index = 0; index < zips.size() - MAX_ARCHIVES; index++) {
            Files.deleteIfExists(zips.get(index));
        }
    }

    static void rotate(Path home, Set<String> session) throws IOException {
        List<Path> incidents = listIncidents(home);
        int excess = incidents.size() - MAX_LOOSE;
        if (excess <= 0) {
            return;
        }
        List<Path> retiring = new ArrayList<>();
        for (Path incident : incidents) {
            String name = incident.getFileName().toString();
            int separator = name.lastIndexOf('-');
            String hash = name.substring(separator + 1,
                    name.length() - INCIDENT_SUFFIX.length());
            if (!session.contains(hash)) {
                retiring.add(incident);
                if (retiring.size() == excess) {
                    break;
                }
            }
        }
        archive(home, retiring);
    }

    





    static synchronized String scan(Path root, String environment,
            String labels) throws IOException {
        Path console = root.resolve(CONSOLE_NAME);
        if (!Files.isRegularFile(console, LinkOption.NOFOLLOW_LINKS)) {
            throw new IOException("console_not_found");
        }
        if (Files.size(console) > MAX_CONSOLE_BYTES) {
            throw new IOException("console_too_large");
        }
        if (environment != null
                && environment.length() > MAX_ENVIRONMENT_CHARS) {
            throw new IOException("diagnostics_environment_too_large");
        }
        if (labels != null && labels.length() > MAX_LABEL_CHARS) {
            throw new IOException("diagnostics_labels_too_large");
        }
        Path home = requireLogHome(root, true);
        Files.createDirectories(home);
        Map<String, String> distinct = new LinkedHashMap<>();
        Map<String, Integer> occurrences = new LinkedHashMap<>();
        Map<String, Set<String>> callers = new LinkedHashMap<>();
        Map<String, ManagerDiagnosticOwnerResolver.Owner> owners =
                new LinkedHashMap<>();
        for (Captured captured : collectCaptured(console)) {
            String block = captured.block();
            if (isLuaDebugScaffolding(block)) {
                continue;
            }
            ManagerDiagnosticOwnerResolver.Owner loadOwner =
                    loadLineOwner(block, captured.loadId());
            String hash = fingerprint(block, loadOwner);
            if (!distinct.containsKey(hash) && distinct.size() >= MAX_SEEN) {
                throw new IOException("diagnostics_too_many_incidents");
            }
            distinct.putIfAbsent(hash, block);
            if (!owners.containsKey(hash)) {
                owners.put(hash, resolveOwner(block, loadOwner));
            }
            occurrences.merge(hash, 1, Integer::sum);
            String source = requireSource(block);
            if (!source.isEmpty()) {
                callers.computeIfAbsent(hash,
                        key -> new LinkedHashSet<>()).add(source);
            }
        }
        Set<String> seen = readSeen(home);
        Map<String, String> labelMap = parseLabels(labels);
        int written = 0;
        int urgent = 0;
        int explained = 0;
        for (var entry : distinct.entrySet()) {
            String hash = entry.getKey();
            ManagerDiagnosticOwnerResolver.Owner owner = owners.get(hash);
            String[] blame = attribute(entry.getValue(), owner);
            boolean fresh = seen.add(hash);
            Path incident = locate(home, hash);
            String stamp = incident == null
                    ? ZonedDateTime.now(ZoneOffset.UTC).format(STAMP)
                    : incident.getFileName().toString().substring(0,
                            incident.getFileName().toString().indexOf('-'));
            if (incident == null) {
                incident = home.resolve(stamp + "-" + hash + INCIDENT_SUFFIX);
            }
            if (recovery(entry.getValue()).equals("aborted")) {
                urgent++;
            }
            if (!diagnosis(entry.getValue(), blame, labelMap,
                    callers.get(hash)).isEmpty()) {
                explained++;
            }
            String rendered = renderIncident(stamp, hash, entry.getValue(),
                    occurrences.get(hash), environment, labels,
                    callers.get(hash), owner);
            if (!fresh && rendered.equals(readQuietly(incident))) {
                continue;
            }
            Path staged = home.resolve(
                    incident.getFileName() + PARTIAL_SUFFIX);
            Files.writeString(staged, rendered, StandardCharsets.UTF_8);
            Files.move(staged, incident, StandardCopyOption.REPLACE_EXISTING,
                    StandardCopyOption.ATOMIC_MOVE);
            if (fresh) {
                written++;
            }
        }
        writeSeen(home, seen);
        rotate(home, distinct.keySet());
        List<Path> remaining = listIncidents(home);
        if (!remaining.isEmpty()) {
            Files.copy(remaining.get(remaining.size() - 1),
                    home.resolve(LATEST_NAME),
                    StandardCopyOption.REPLACE_EXISTING);
        }
        writeSession(home, distinct.keySet());
        return written + "|" + listIncidents(home).size() + "|" + urgent
                + "|" + explained + "|" + distinct.size();
    }

    static String read(Path root, String name) throws IOException {
        if (name == null || name.isBlank()) {
            throw new IOException("incident_name_empty");
        }
        Path home = requireLogHome(root, false);
        Path candidate = home.resolve(name).toAbsolutePath().normalize();
        if (!candidate.startsWith(home.toAbsolutePath().normalize())) {
            throw new IOException("incident_escapes_root");
        }
        if (!Files.isRegularFile(candidate, LinkOption.NOFOLLOW_LINKS)) {
            throw new IOException("incident_not_found");
        }
        if (Files.size(candidate) > MAX_INCIDENT_BYTES) {
            throw new IOException("incident_too_large");
        }
        return Files.readString(candidate, StandardCharsets.UTF_8);
    }
}
