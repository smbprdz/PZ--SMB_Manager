package com.simbaproduz.managerserver.runtime.diagnostics;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import static java.util.Map.entry;
import java.util.regex.Matcher;
import java.util.regex.Pattern;















public final class ManagerIncidentReport {

    private static final Pattern FIELD = Pattern.compile(
            "\"(\\w+)\"\\s*:\\s*\"([^\"\\\\]*+(?:\\\\.[^\"\\\\]*+)*+)\"");
    private static final Pattern ARRAY = Pattern.compile(
            "\"(\\w+)\"\\s*:\\s*\\[(.*?)\\]", Pattern.DOTALL);
    private static final Pattern NUMBER = Pattern.compile(
            "\"(\\w+)\"\\s*:\\s*(\\d+)");
    private static final Pattern ITEM = Pattern.compile(
            "\"([^\"\\\\]*+(?:\\\\.[^\"\\\\]*+)*+)\"");
    private static final Map<String, String> FALLBACK = Map.ofEntries(
            entry("translation.format", "The game formatted a translated line and"
            + " could not parse a per cent sequence inside it. It logs the"
            + " failure, repairs the line and formats it again, so the text"
            + " still renders and nothing is broken on screen."),
            entry("container.sanitised", "A fluid container was declared with a space"
            + " in its name. The game rewrites the name while loading and keeps"
            + " going, so the item works normally."),
            entry("media.optional-probe", "The engine looks for optional animation"
            + " folders in every mod and logs an exception when they are"
            + " absent. Nothing is wrong."),
            entry("engine.passers-by", "The failure happened in game code. The mods"
            + " listed only appear in the call stack because the call passed"
            + " through them; none of them is the cause."),
            entry("engine.alone", "The failure happened in game code, with no mod in"
            + " the call stack."),
            entry("engine.uncertain", "The log reports an engine-side message but"
            + " does not state whether the operation continued or stopped. The"
            + " original trace is preserved instead of assigning blame without"
            + " evidence."),
            entry("engine.fallback", "The game selected a fallback definition after"
            + " the preferred one was unavailable. This is a recorded recovery,"
            + " not a sign that anything broke."),
            entry("engine.missing-callback", "The game tried to call a callback that"
            + " was not available. The log does not identify the mod that declared"
            + " it."),
            entry("engine.missing-bone", "The animation system could not resolve a"
            + " bone name in an asset. The log does not identify its owner."),
            entry("engine.font-page", "The game looked for an optional font image"
            + " that is not present in this version and kept the font it already"
            + " had. The text on screen is not affected."),
            entry("engine.mannequin-zone", "The base game map declares a mannequin"
            + " zone without settings, and the game ignores that zone. No mod is"
            + " involved."),
            entry("engine.thump-sound", "A base game fence tile has no impact sound"
            + " assigned. The fence still works; hitting it just uses the default"
            + " sound. No mod is involved."),
            entry("engine.tile-property-alias", "While building its table of tile"
            + " properties, the game looked up a property name that this version"
            + " does not define and used the default value. No mod is involved."),
            entry("engine.missing-properties", "A world object or zone entry was"
            + " missing properties expected by the game. The log does not identify"
            + " its owner."),
            entry("engine.duplicate-room-meta", "Two map rooms use the same code and"
            + " the game merges them. This is harmless in the base game. With map"
            + " mods active it can also come from overlapping map data, so compare"
            + " the map order only if something looks wrong in the world."),
            entry("mod.unnamed", "A mod's own information file could not be read"
            + " past this line. The game stops reading that file here and"
            + " returns nothing for it, so anything the mod declared after"
            + " this point does not exist as far as the game is concerned. The"
            + " message names the offending entry but not the mod, which is"
            + " printed on a line of its own."),
            entry("mod.tiledef-range", "An installed mod declares a tile file"
            + " number outside the range accepted by this build. The game"
            + " stops reading that mod.info at this line. This does not mean"
            + " the current save was damaged."),
            entry("lua.call-nil", "Something was called that does not exist. The"
            + " name is spelled in the message: either it was never defined,"
            + " the file defining it did not load, or it belongs to a mod or"
            + " build that is not present. The call stopped here."),
            entry("lua.call-non-function", "A value that is not a function was"
            + " called. The name exists but holds something else, so the call"
            + " stopped here."),
            entry("lua.index-non-table", "A field was read from a value that is not"
            + " a table. Usually the value is nil because whatever was meant"
            + " to produce it returned nothing. The read stopped here."),
            entry("lua.concat", "Two values were joined with .. and one of them is"
            + " neither text nor a number, most often nil. The join stopped"
            + " here."));
    private static final Map<String, String> EXPLANATION = Map.ofEntries(
            entry("translation.format", "diagnosis.translation"),
            entry("container.sanitised", "diagnosis.container"),
            entry("media.optional-probe", "diagnosis.probe"),
            entry("engine.passers-by", "diagnosis.engine.involved"),
            entry("engine.alone", "diagnosis.engine"),
            entry("engine.fallback", "diagnosis.engine.fallback"),
            entry("engine.font-page", "diagnosis.engine.fontpage"),
            entry("engine.mannequin-zone", "diagnosis.engine.mannequin"),
            entry("engine.thump-sound", "diagnosis.engine.thumpsound"),
            entry("engine.tile-property-alias", "diagnosis.engine.tileproperty"),
            entry("engine.missing-callback", "diagnosis.engine.missingcallback"),
            entry("engine.missing-bone", "diagnosis.engine.missingbone"),
            entry("engine.missing-properties", "diagnosis.engine.missingproperties"),
            entry("engine.duplicate-room-meta", "diagnosis.engine.duplicateroom"),
            entry("mod.unnamed", "diagnosis.unknownmod"),
            entry("mod.tiledef-range", "diagnosis.tiledef.resolved"),
            entry("lua.call-nil", "diagnosis.lua.callnil"),
            entry("lua.call-non-function", "diagnosis.lua.callnonfunction"),
            entry("lua.index-non-table", "diagnosis.lua.indextable"),
            entry("lua.concat", "diagnosis.lua.concat"));

    private ManagerIncidentReport() {
    }

    static Map<String, String> fields(String json) {
        Map<String, String> values = new LinkedHashMap<>();
        Matcher found = FIELD.matcher(json);
        while (found.find()) {
            values.put(found.group(1), unescape(found.group(2)));
        }
        Matcher number = NUMBER.matcher(json);
        while (number.find()) {
            values.putIfAbsent(number.group(1), number.group(2));
        }
        return values;
    }

    static List<String> array(String json, String key) {
        List<String> items = new ArrayList<>();
        Matcher found = ARRAY.matcher(json);
        while (found.find()) {
            if (!found.group(1).equals(key)) {
                continue;
            }
            Matcher item = ITEM.matcher(found.group(2));
            while (item.find()) {
                items.add(unescape(item.group(1)));
            }
            return items;
        }
        return items;
    }

    private static String unescape(String text) {
        return text.replace("\\n", "\n").replace("\\t", "\t")
                .replace("\\r", "").replace("\\\"", "\"")
                .replace("\\\\", "\\");
    }

    private static String label(Map<String, String> labels, String key,
            String fallback) {
        String value = labels == null ? null : labels.get(key);
        return value == null || value.isBlank() ? fallback : value;
    }

    




    static List<String> modFrames(List<String> raw, String mod) {
        List<String> frames = new ArrayList<>();
        if (mod == null || mod.isEmpty()) {
            return frames;
        }
        Pattern owned = Pattern.compile(
                Pattern.quote("Lua((MOD:" + mod + "))") + "\\.([^\\s(>]+)"
                + "(?:\\(([^)]*)\\))?");
        for (String line : raw) {
            Matcher found = owned.matcher(line);
            while (found.find()) {
                String where = found.group(2) == null || found.group(2).isEmpty()
                        ? found.group(1) : found.group(2) + "  " + found.group(1);
                if (!frames.contains(where)) {
                    frames.add(where);
                }
            }
        }
        List<String> unique = new ArrayList<>();
        for (String frame : frames) {
            boolean bare = frame.indexOf("  ") < 0;
            boolean covered = false;
            if (bare) {
                for (String other : frames) {
                    if (other.endsWith("  " + frame)) {
                        covered = true;
                        break;
                    }
                }
            }
            if (!covered) {
                unique.add(frame);
            }
        }
        return unique;
    }

    private static void block(StringBuilder text, String heading,
            List<String> body) {
        boolean any = false;
        for (String line : body) {
            if (line != null && !line.isBlank()) {
                any = true;
                break;
            }
        }
        if (!any) {
            return;
        }
        text.append(heading).append('\n');
        for (String line : body) {
            if (line != null && !line.isBlank()) {
                text.append("  ").append(line).append('\n');
            }
        }
        text.append('\n');
    }

    






    static String phase(List<String> raw, Map<String, String> labels) {
        Map<String, String> known = new LinkedHashMap<>();
        known.put("IngameState", label(labels, "phase.ingame", "while playing"));
        known.put("GameLoadingState",
                label(labels, "phase.loading", "while loading the world"));
        known.put("LoadingQueueState",
                label(labels, "phase.loading", "while loading the world"));
        known.put("MainScreenState",
                label(labels, "phase.menu", "at the main menu"));
        known.put("TISLogoState", label(labels, "phase.boot", "during startup"));
        for (String line : raw) {
            for (Map.Entry<String, String> state : known.entrySet()) {
                if (line.contains("gameStates." + state.getKey())) {
                    return state.getValue();
                }
            }
        }
        return "";
    }

    








    static List<String> trimTrace(List<String> raw, Map<String, String> labels) {
        List<String> kept = new ArrayList<>();
        int run = 0;
        List<String> held = new ArrayList<>();
        for (String line : raw) {
            String bare = line.strip();
            boolean plumbing = bare.startsWith("java.") || bare.startsWith("jdk.")
                    || bare.startsWith("sun.") || bare.startsWith("zombie.")
                    || bare.startsWith("se.krka.") || bare.startsWith("org.");
            if (!plumbing) {
                flush(kept, held, run, labels);
                run = 0;
                held.clear();
                kept.add(line);
                continue;
            }
            run++;
            if (held.size() < 3) {
                held.add(line);
            }
        }
        flush(kept, held, run, labels);
        return kept;
    }

    private static void flush(List<String> kept, List<String> held, int run,
            Map<String, String> labels) {
        kept.addAll(held);
        if (run > held.size()) {
            kept.add("    ... " + (run - held.size()) + " "
                    + label(labels, "plain.trace.omitted",
                    "more engine frames, see the console lines above"));
        }
    }

    private static void row(StringBuilder text, String field, String value) {
        if (value != null && !value.isBlank()) {
            text.append(String.format(java.util.Locale.ROOT, "%-14s%s\n",
                    field, value));
        }
    }

    private static String join(String left, String right) {
        if (left.isBlank()) {
            return right;
        }
        return right.isBlank() ? left : left + ", " + right;
    }

    












    static String modVersion(Map<String, String> context, String mod) {
        String declared = context.getOrDefault("mod.version." + mod,
                context.getOrDefault("mod.modversion." + mod, ""));
        if (!declared.isBlank()) {
            return declared.trim();
        }
        String info = context.getOrDefault("mod.info." + mod, "");
        if (info.isBlank()) {
            return "";
        }
        try {
            Path file = Path.of(info.trim());
            if (!file.getFileName().toString().equals("mod.info")
                    || !Files.isRegularFile(file, LinkOption.NOFOLLOW_LINKS)
                    || Files.size(file) > 1024L * 1024L) {
                return "";
            }
            String version = "";
            for (String line : Files.readAllLines(file,
                    StandardCharsets.UTF_8)) {
                String bare = line.strip();
                if (bare.startsWith("modversion=")
                        && !bare.substring(11).isBlank()) {
                    return bare.substring(11).strip();
                }
                if (bare.startsWith("version=") && version.isEmpty()) {
                    version = bare.substring(8).strip();
                }
            }
            return version;
        } catch (IOException | RuntimeException failure) {
            return "";
        }
    }

    private static String plainSignature(String signature) {
        return switch (signature) {
            case "lua.call-nil" -> "called a function that does not exist";
            case "lua.call-non-function" ->
                    "called a value that is not a function";
            case "lua.index-non-table" -> "read a field of an empty value";
            case "lua.concat" -> "joined text with an empty value";
            case "mod.unknown" -> "error not in the known catalogue";
            case "mod.unnamed" -> "unreadable mod information file";
            case "mod.tiledef-range" -> "tile file number out of range";
            case "translation.format" -> "translation text format problem";
            case "" -> "unclassified error";
            default -> signature;
        };
    }

    static final int SHORT_LIMIT = 900;
    private static final int SHORT_MESSAGE_LIMIT = 200;

    public static String shortReport(String json, String contextSource) {
        Map<String, String> context =
                ManagerDiagnosticsService.parseLabels(contextSource);
        Map<String, String> event = fields(json);
        List<String> raw = array(json, "raw_lines");
        String mod = event.getOrDefault("mod", "");
        String origin = event.getOrDefault("origin", "");
        String workshop = context.getOrDefault("mod.workshop." + mod,
                event.getOrDefault("workshop_id", ""));
        String modLine;
        if (!mod.isEmpty() && (origin.equals("mod")
                || origin.equals("unknownmod"))) {
            String version = modVersion(context, mod);
            modLine = "Mod: " + mod + " "
                    + (version.isEmpty() ? "version not declared" : version)
                    + " (" + (workshop.isEmpty() ? "local"
                            : "Workshop " + workshop) + ")";
        } else if (origin.equals("unknownmod")) {
            modLine = "Mod: not identified by the game";
        } else {
            modLine = "Mod: none, this is a game line";
        }
        String signature = event.getOrDefault("signature", "");
        String file = event.getOrDefault("primary_file", "");
        String where = "";
        if (!file.isBlank()) {
            where = ", " + file;
            if (!event.getOrDefault("primary_line", "0").equals("0")) {
                where += ":" + event.get("primary_line");
            }
            if (!event.getOrDefault("primary_symbol", "").isBlank()) {
                where += " in " + event.get("primary_symbol");
            }
        }
        String errorLine = "Error: " + plainSignature(signature) + where;
        String times = context.getOrDefault("occurrences", "1");
        if (times.isBlank()) {
            times = "1";
        }
        String phase = phase(raw, null);
        String happened = "Happened: " + times + " time"
                + (times.equals("1") ? "" : "s") + " this session"
                + (phase.isEmpty() ? "" : ", " + phase);
        String mode = context.getOrDefault("game.mode", "");
        String gameLine = "Game: Project Zomboid "
                + event.getOrDefault("game_build", "?")
                + (mode.isEmpty() ? "" : ", " + mode);
        String message = event.getOrDefault("summary", "").replace('\n', ' ')
                .strip();
        List<String> fixed = List.of("[SMB Manager error report]", modLine,
                errorLine, happened, gameLine);
        int room = message.length();
        if (room > SHORT_MESSAGE_LIMIT) {
            room = SHORT_MESSAGE_LIMIT;
        }
        while (true) {
            String shown = message.length() > room
                    ? message.substring(0, Math.max(0, room - 3)) + "..."
                    : message;
            StringBuilder text = new StringBuilder();
            for (int index = 0; index < fixed.size(); index++) {
                text.append(fixed.get(index)).append('\n');
                if (index == 2 && !shown.isEmpty()) {
                    text.append("Message: ").append(shown).append('\n');
                }
            }
            if (text.length() <= SHORT_LIMIT || room <= 0) {
                if (text.length() <= SHORT_LIMIT) {
                    return text.toString();
                }
                return fitLines(fixed);
            }
            room = Math.max(0, room - Math.max(10, text.length()
                    - SHORT_LIMIT));
            if (room < 4) {
                room = 0;
            }
        }
    }

    private static String fitLines(List<String> lines) {
        StringBuilder text = new StringBuilder();
        for (String line : lines) {
            if (text.length() + line.length() + 1 > SHORT_LIMIT) {
                break;
            }
            text.append(line).append('\n');
        }
        return text.toString();
    }

    public static String plain(String json, String labelSource,
            String contextSource) {
        Map<String, String> labels =
                ManagerDiagnosticsService.parseLabels(labelSource);
        Map<String, String> context =
                ManagerDiagnosticsService.parseLabels(contextSource);
        Map<String, String> event = fields(json);
        List<String> raw = array(json, "raw_lines");
        String mod = event.getOrDefault("mod", "");
        String origin = event.getOrDefault("origin", "");
        StringBuilder text = new StringBuilder();
        text.append(label(labels, "plain.title",
                "Error report - generated by SMB Manager")).append("\n\n");

        
        
        
        
        String recovery = event.getOrDefault("recovery", "");
        String signatureKey = event.getOrDefault("signature", "");
        boolean harmless = ManagerDiagnosticsService
                .isHarmlessGameLine(signatureKey)
                && !event.getOrDefault("impact", "").equals("medium");
        boolean probablyHarmless = ManagerDiagnosticsService
                .isHarmlessGameLine(signatureKey) && !harmless;
        String stamp = event.getOrDefault("captured_at", "");
        if (origin.equals("mod") && !mod.isEmpty()) {
            String version = modVersion(context, mod);
            if (version.isEmpty()) {
                version = label(labels, "plain.version.none",
                        "version not declared");
            }
            
            
            
            
            String workshop = context.getOrDefault("mod.workshop." + mod,
                    event.getOrDefault("workshop_id", ""));
            row(text, label(labels, "plain.field.mod", "MOD"),
                    join(mod + (version.isEmpty() ? "" : " " + version),
                            workshop.isEmpty() ? "" : "Workshop " + workshop));
        } else if (!recovery.equals("repaired") && !recovery.equals("unknown")
                && !origin.equals("unknownmod") && !harmless
                && !probablyHarmless) {
            row(text, label(labels, "plain.field.failedin", "FAILED IN"),
                    join(mod, label(labels, "plain.gamecode", "game code")));
        }
        
        
        
        
        
        boolean repaired = recovery.equals("repaired");
        boolean passers = !event.getOrDefault("passers_by", "").isEmpty();
        String verdict;
        if (harmless) {
            verdict = label(labels, "plain.blame.harmless", "HARMLESS GAME"
                    + " LINE. Nothing to fix.");
        } else if (probablyHarmless) {
            verdict = label(labels, "plain.blame.harmless.maybe", "GAME LINE,"
                    + " probably harmless. With map mods active, overlapping map"
                    + " data can also cause it; check the map order only if the"
                    + " world looks wrong.");
        } else if (origin.equals("mod") && !mod.isEmpty()) {
            
            
            
            
            verdict = passers
                    ? label(labels, "plain.blame.mod.passers", "This mod is"
                            + " where the failure happened. Other mods appear"
                            + " in the call stack only because the call passed"
                            + " through them.")
                    : label(labels, "plain.blame.mod", "This mod failed. No"
                            + " other mod appears in the call stack.");
        } else if (origin.equals("unknownmod")) {
            
            
            
            
            
            verdict = label(labels, "plain.blame.unknownmod", "A mod handed"
                    + " the game something it could not read, and the game"
                    + " stopped reading that mod. The console does not name"
                    + " which mod it was.");
        } else if (repaired) {
            verdict = label(labels, "plain.blame.repaired", "The game fixed"
                    + " something it was given and carried on. The console does"
                    + " not say which mod declared it.");
        } else if (recovery.equals("unknown")) {
            verdict = label(labels, "plain.blame.uncertain", "The log does not"
                    + " prove whether the game or a mod owns this problem. The"
                    + " original trace is preserved so the next step can be based"
                    + " on evidence.");
        } else {
            verdict = label(labels, "plain.blame.alone", "The game itself"
                    + " failed.");
        }
        
        
        
        
        if (passers && !origin.equals("mod") && !harmless) {
            verdict = verdict + " " + label(labels, "plain.blame.passers",
                    "The mods named only appear in the call stack because the"
                    + " call passed through them; none of them is the cause.");
        }
        row(text, label(labels, "plain.field.verdict", "VERDICT"), verdict);
        row(text, label(labels, "plain.field.time", "TIME (UTC)"), stamp);
        
        
        
        
        row(text, label(labels, "plain.field.result", "RESULT"),
                harmless ? label(labels, "plain.result.harmless",
                        "The game carried on normally.")
                : switch (event.getOrDefault("recovery", "")) {
                    case "repaired" -> label(labels, "recovery.repaired",
                            "The game repaired this by itself and carried on."
                            + " Nothing broke for the player.");
                    case "continued" -> label(labels, "recovery.continued",
                            "The game carried on without the value it asked"
                            + " for. Whether the player notices depends on"
                            + " where that value is used.");
                    case "aborted" -> label(labels, "recovery.aborted",
                            "The call was abandoned at this point. Whatever it"
                            + " was doing did not finish.");
                    default -> "";
                });
        String when = phase(raw, labels);
        String times = context.getOrDefault("occurrences", "");
        if (!times.isBlank() && !times.equals("1")) {
            when = join(when, times + " "
                    + label(labels, "plain.times", "times this session"));
        }
        row(text, label(labels, "plain.field.when", "WHEN"), when);
        text.append('\n');

        block(text, label(labels, "plain.what", "WHAT HAPPENED"),
                List.of(event.getOrDefault("summary", "")));

        List<String> where = modFrames(raw, mod);
        if (where.isEmpty() && !event.getOrDefault("primary_file", "")
                .isBlank()) {
            String location = event.get("primary_file");
            if (!event.getOrDefault("primary_line", "0").equals("0")) {
                location += ":" + event.get("primary_line");
            }
            if (!event.getOrDefault("primary_symbol", "").isBlank()) {
                location += "  " + event.get("primary_symbol");
            }
            where.add(location);
        }
        String heading = label(labels, "plain.where", "WHERE IN YOUR CODE");
        if (where.isEmpty()) {
            for (String passer : event.getOrDefault("passers_by", "")
                    .split(",")) {
                for (String frame : modFrames(raw, passer.trim())) {
                    where.add(passer.trim() + "  ->  " + frame);
                }
            }
            heading = label(labels, "plain.where.passers",
                    "WHERE THE CALL PASSED THROUGH");
        }
        if (origin.equals("mod") && !mod.isEmpty() && passers) {
            where.add(label(labels, "plain.stack.also", "Also in the stack")
                    + ": " + event.get("passers_by"));
        }
        block(text, heading, where);

        String signature = event.getOrDefault("signature", "");
        List<String> meaning = new ArrayList<>();
        String key = EXPLANATION.get(signature);
        String fallback = FALLBACK.getOrDefault(signature, "");
        if (signature.equals("engine.alone")
                && recovery.equals("unknown")) {
            key = "diagnosis.engine.uncertain";
            fallback = FALLBACK.get("engine.uncertain");
        }
        if (key != null) {
            meaning.add(label(labels, key, fallback));
        } else {
            meaning.add("This error shape is not catalogued yet. The original"
                    + " message and trace were preserved, so start with the"
                    + " first file, function and line named above instead of"
                    + " disabling unrelated mods.");
        }
        String action = event.getOrDefault("recommended_action", "");
        if (action.equals("inspect_mod_frame")) {
            meaning.add("Send this report to the named mod author. If you"
                    + " develop the mod, inspect the first owned frame.");
        } else if (action.equals("check_dependency")) {
            meaning.add("Check the requested Lua file, its dependency and its"
                    + " load order before changing anything else.");
        } else if (action.equals("verify_game")) {
            meaning.add("Reproduce once without mods. If it still happens,"
                    + " verify the game files and report it with this trace.");
        } else if (action.equals("identify_mod")) {
            meaning.add("The game omitted a reliable owner. Match the named"
                    + " file or declaration against the active mod list.");
        } else if (action.equals("fix_tiledef")) {
            meaning.add("Update the Workshop item first. If it is already"
                    + " current, send this report to its author or unsubscribe"
                    + " when you do not use it. Do not replace the number at"
                    + " random because it identifies the tile file slot.");
        }
        List<String> callers = new ArrayList<>();
        String grouped = context.getOrDefault("group.callers", "");
        if (grouped.isBlank()) {
            callers.addAll(array(json, "callers"));
        } else {
            for (String caller : grouped.split(",")) {
                callers.add(caller.trim());
            }
        }
        
        
        
        
        
        callers.removeIf(caller -> where.stream().anyMatch(seen -> {
            Matcher spot = Pattern.compile("([\\w.\\-/]+\\.lua(?::\\d+)?)")
                    .matcher(caller);
            return spot.find() && seen.contains(spot.group(1));
        }));
        if (!callers.isEmpty()) {
            meaning.add(label(labels, "fact.caller", "Called from") + ": "
                    + String.join(", ", callers));
        }
        block(text, label(labels, "plain.meaning", "WHAT THIS MEANS"), meaning);

        block(text, label(labels, "plain.repro", "TO REPRODUCE"), List.of(
                "Project Zomboid " + event.getOrDefault("game_build", "?")
                        + " " + event.getOrDefault("game_revision", ""),
                join(context.getOrDefault("game.mode", ""),
                        context.getOrDefault("game.language", "").isBlank() ? ""
                                : label(labels, "plain.language", "language")
                                + " " + context.get("game.language")),
                context.getOrDefault("mods.active", "").isBlank() ? ""
                        : context.get("mods.active") + " "
                        + label(labels, "plain.modcount", "mods active")));

        block(text, label(labels, "plain.gaps", "WHAT THIS REPORT DOES NOT"
                + " CARRY"), List.of(
                label(labels, "plain.gap.console", "The surrounding console"
                        + " lines. They are at " )
                        + event.getOrDefault("source_locator", "")
                        + label(labels, "plain.gap.console.tail",
                        " on the reporter's computer."),
                label(labels, "plain.gap.rest", "The save, the settings and the"
                        + " full mod list were left out on purpose. Ask the"
                        + " reporter if you need them.")));

        block(text, label(labels, "plain.trace", "TRACE"),
                trimTrace(raw, labels));
        return text.toString();
    }
}
