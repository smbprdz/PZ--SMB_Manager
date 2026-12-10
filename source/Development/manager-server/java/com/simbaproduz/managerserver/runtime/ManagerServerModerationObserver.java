package com.simbaproduz.managerserver.runtime;

import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.util.ArrayDeque;
import java.util.Iterator;
import java.util.Locale;
import java.util.Set;
import java.util.UUID;

public final class ManagerServerModerationObserver {
    private static final int MAX_QUEUE = 512;
    private static final int MAX_OUTCOMES = 128;
    private static final int MAX_OUTCOME_CHECKS = 4;
    private static final long OUTCOME_SWEEP_MS = 1000L;
    private static final int MAX_FIELD = 128;
    private static final Set<String> ADMIN_COMMAND_USER_FIRST = Set.of(
            "AddItemCommand", "AddKeyCommand", "AddXPCommand",
            "AddUserToWhiteListCommand", "DebugPlayerCommand",
            "GodModePlayerCommand", "InvisiblePlayerCommand", "LightningCommand",
            "NoClipCommand", "RemoveMapSymbolsForUserCommand", "TeleportCommand",
            "TeleportPlayerCommand", "TeleportToCommand", "ThunderCommand",
            "VoiceBanCommand");
    private static final Set<String> ADMIN_COMMAND_ARGS_ALLOWED = Set.of(
            "AddItemCommand", "AddKeyCommand", "AddXPCommand", "ChopperCommand",
            "GodModeCommand", "GodModePlayerCommand", "HelpCommand",
            "InvisibleCommand", "InvisiblePlayerCommand", "ListCommand",
            "LogCommand", "NoClipCommand", "ReleaseSafehouseCommand",
            "ReloadLuaCommand", "RemoveCommand", "RemoveItemCommand",
            "RemoveZombiesCommand", "SetTimeSpeedCommand", "StartRainCommand",
            "StartStormCommand", "StatisticsCommand", "TeleportToCommand",
            "VoiceBanCommand", "WorldGeneratorCommand");
    private static final Object LOCK = new Object();
    private static final String SESSION_ID = UUID.randomUUID().toString()
            .replace("-", "").substring(0, 16);
    private static final ArrayDeque<Event> QUEUE = new ArrayDeque<>();
    private static final ArrayDeque<Pending> OUTCOMES = new ArrayDeque<>();
    private static final ThreadLocal<ArrayDeque<Pending>> PENDING =
            ThreadLocal.withInitial(ArrayDeque::new);
    private static long sequence;
    private static long dropped;
    private static long correlationSequence;
    private static long lastOutcomeSweepMs;
    private static Gap pendingGap;
    private static Event pendingEvent;

    private ManagerServerModerationObserver() {
    }

    public static void smbCommandObjectEnter(Object commandObject) {
        try {
            String action = smbCommandAction(commandObject);
            if (action.isEmpty()) {
                smbPush(new Pending("command", "", "", "", "", "", null));
                return;
            }
            Object connection = smbObjectField(commandObject, "connection");
            String actor = connection == null ? "server:console_rcon"
                    : smbText(smbObjectField(commandObject, "username"),
                            smbConnectionUser(connection));
            if (action.equals("admin_command")) {
                String className = commandObject.getClass().getSimpleName();
                String adminTarget = ADMIN_COMMAND_USER_FIRST.contains(className)
                        ? smbRedactTarget(smbCommandArgument(commandObject, 0))
                        : "";
                String adminDetail = smbAdminCommandDetail(className,
                        commandObject);
                Pending adminPending = new Pending("command", action, actor,
                        adminTarget, adminDetail, smbNextCorrelation("command"),
                        null);
                smbPush(smbStackCopy(adminPending));
                smbEnqueue(adminPending, "requested", "unknown");
                return;
            }
            String rawTarget = smbCommandArgument(commandObject, 0);
            String target = smbRedactTarget(rawTarget);
            String rawDetail = smbCommandArgument(commandObject, 1);
            String expected = smbCommandExpected(commandObject, rawDetail);
            String detail = action.equals("set_access_level")
                    ? smbRoleDetail(expected) : smbReasonDetail(rawDetail);
            Pending pending = new Pending("command", action, actor, target,
                    detail, smbNextCorrelation("command"),
                    ManagerServerModerationOutcome.smbCapture(action,
                            rawTarget, expected, System.currentTimeMillis()));
            smbPush(smbStackCopy(pending));
            smbTrackOutcome(pending);
            smbEnqueue(pending, "requested", "unknown");
        } catch (RuntimeException | LinkageError ignored) {
        }
    }

    public static void smbCommandObjectExit(Object result, Object commandObject) {
        try {
            Pending pending = smbPop("command");
            if (pending != null) {
                smbMarkOutcomeReturned(pending.correlation());
                smbEnqueue(pending, "returned", smbResultClass(result));
            }
        } catch (RuntimeException | LinkageError ignored) {
        }
    }

    public static void smbPacketEnter(Object packet, Object connection) {
        try {
            String action = smbPacketAction(packet);
            if (action.isEmpty()) {
                smbPush(new Pending("packet", "", "", "", "", "", null));
                return;
            }
            String argument = smbPacketField(packet, "argument");
            String rawTarget = smbPacketField(packet, "username");
            String detail = action.equals("set_access_level")
                    ? smbRoleDetail(argument) : smbReasonDetail(argument);
            Pending pending = new Pending("packet", action,
                    smbConnectionUser(connection),
                    smbRedactTarget(rawTarget),
                    detail,
                    smbNextCorrelation("packet"),
                    ManagerServerModerationOutcome.smbCapture(action,
                            rawTarget, argument, System.currentTimeMillis()));
            smbPush(smbStackCopy(pending));
            smbTrackOutcome(pending);
            smbEnqueue(pending, "requested", "unknown");
        } catch (RuntimeException | LinkageError ignored) {
        }
    }

    public static void smbPacketExit(Object packet, Object connection) {
        try {
            Pending pending = smbPop("packet");
            if (pending != null) {
                smbMarkOutcomeReturned(pending.correlation());
                smbEnqueue(pending, "returned", "void_observed");
            }
        } catch (RuntimeException | LinkageError ignored) {
        }
    }

    static String smbPoll() {
        long now = System.currentTimeMillis();
        if (now - lastOutcomeSweepMs >= OUTCOME_SWEEP_MS
                || now < lastOutcomeSweepMs) {
            lastOutcomeSweepMs = now;
            smbAdvanceOutcomes(now);
        }
        synchronized (LOCK) {
            if (pendingGap != null) {
                return smbGapLine(pendingGap);
            }
            if (pendingEvent != null) {
                return smbLine(pendingEvent);
            }
            if (dropped > 0) {
                pendingGap = new Gap(smbNextCorrelation("gap"), dropped);
                return smbGapLine(pendingGap);
            }
            pendingEvent = QUEUE.pollFirst();
            if (pendingEvent == null) {
                return "";
            }
            return smbLine(pendingEvent);
        }
    }

    static boolean smbAck(String correlation) {
        synchronized (LOCK) {
            if (pendingGap != null
                    && pendingGap.correlation().equals(
                            smbText(correlation, ""))) {
                long acknowledged = pendingGap.droppedCount();
                pendingGap = null;
                dropped = Math.max(0L, dropped - acknowledged);
                return true;
            }
            if (pendingEvent != null
                    && pendingEvent.correlation().equals(smbText(correlation, ""))) {
                pendingEvent = null;
                return true;
            }
            return false;
        }
    }

    static String smbStatus() {
        synchronized (LOCK) {
            return "ready=1|queued=" + QUEUE.size() + "|dropped=" + dropped
                    + "|gapPending=" + (pendingGap == null ? 0 : 1)
                    + "|eventPending=" + (pendingEvent == null ? 0 : 1)
                    + "|outcomes=" + OUTCOMES.size()
                    + "|sequence=" + sequence;
        }
    }

    private static void smbPush(Pending pending) {
        ArrayDeque<Pending> stack = PENDING.get();
        if (stack.size() >= 32) {
            stack.removeLast();
            synchronized (LOCK) {
                dropped++;
            }
        }
        stack.push(pending);
    }

    private static void smbTrackOutcome(Pending pending) {
        if (pending == null || pending.probe() == null) {
            return;
        }
        synchronized (LOCK) {
            if (OUTCOMES.size() >= MAX_OUTCOMES) {
                OUTCOMES.removeFirst();
                dropped++;
            }
            OUTCOMES.addLast(pending);
        }
    }

    private static Pending smbStackCopy(Pending pending) {
        return new Pending(pending.source(), pending.action(), pending.actor(),
                pending.target(), pending.detail(), pending.correlation(), null);
    }

    private static void smbMarkOutcomeReturned(String correlation) {
        synchronized (LOCK) {
            for (Pending pending : OUTCOMES) {
                if (pending.correlation().equals(correlation)
                        && pending.probe() != null) {
                    pending.probe().smbMarkReturned();
                    return;
                }
            }
        }
    }

    static void smbAdvanceOutcomes(long now) {
        synchronized (LOCK) {
            Iterator<Pending> iterator = OUTCOMES.iterator();
            int checked = 0;
            while (iterator.hasNext() && checked < MAX_OUTCOME_CHECKS) {
                if (QUEUE.size() >= MAX_QUEUE) {
                    break;
                }
                Pending pending = iterator.next();
                String outcome = ManagerServerModerationOutcome.smbEvaluate(
                        pending.probe(), now);
                if (outcome != null) {
                    String phase = outcome.equals("completed")
                            ? "completed" : "terminal";
                    smbEnqueue(pending, phase, outcome);
                    iterator.remove();
                }
                checked++;
            }
        }
    }

    private static Pending smbPop(String source) {
        ArrayDeque<Pending> stack = PENDING.get();
        Pending found = null;
        ArrayDeque<Pending> held = new ArrayDeque<>();
        while (!stack.isEmpty()) {
            Pending candidate = stack.pop();
            if (candidate.source().equals(source)) {
                found = candidate;
                break;
            }
            held.push(candidate);
        }
        while (!held.isEmpty()) {
            stack.push(held.pop());
        }
        return found;
    }

    private static void smbEnqueue(Pending pending, String phase,
            String outcome) {
        if (pending == null || pending.action().isEmpty()) {
            return;
        }
        synchronized (LOCK) {
            sequence++;
            if (QUEUE.size() >= MAX_QUEUE) {
                dropped++;
                return;
            }
            QUEUE.addLast(new Event(pending.source(), pending.action(), phase,
                    pending.actor(), pending.target(), pending.detail(), outcome,
                    pending.correlation(), sequence));
        }
    }

    private static String smbNextCorrelation(String source) {
        synchronized (LOCK) {
            correlationSequence++;
            return "moderation-" + SESSION_ID + "-"
                    + smbText(source, "event") + "-" + correlationSequence;
        }
    }

    private static String smbCommandAction(Object commandObject) {
        if (commandObject == null) {
            return "";
        }
        return switch (commandObject.getClass().getSimpleName()) {
            case "BanUserCommand" -> "ban_user";
            case "UnbanUserCommand" -> "unban_user";
            case "KickUserCommand" -> "kick_user";
            case "BanIPCommand" -> "ban_ip";
            case "UnbanIPCommand" -> "unban_ip";
            case "BanSteamIDCommand" -> "ban_steamid";
            case "UnbanSteamIDCommand" -> "unban_steamid";
            case "SetAccessLevelCommand", "GrantAdminCommand",
                    "RemoveAdminCommand" -> "set_access_level";
            default -> "admin_command";
        };
    }

    private static String smbCommandArgument(Object commandObject, int index) {
        Object raw = smbObjectField(commandObject, "commandArgs");
        if (!(raw instanceof Object[] arguments)
                || index < 0 || index >= arguments.length) {
            return "";
        }
        return smbText(arguments[index], "");
    }

    private static String smbCommandExpected(Object commandObject,
            String fallback) {
        String name = commandObject == null ? ""
                : commandObject.getClass().getSimpleName();
        if (name.equals("GrantAdminCommand")) {
            return "admin";
        }
        if (name.equals("RemoveAdminCommand")) {
            return "none";
        }
        return fallback;
    }

    private static String smbAdminCommandDetail(String className,
            Object commandObject) {
        String detail = switch (className) {
            case "AddUserCommand", "SetPasswordCommand",
                    "AddSteamIDCommand", "RemoveSteamIDCommand" -> className;
            case "ChangeOptionCommand" -> {
                String optionName = smbCommandArgument(commandObject, 0);
                yield smbOptionNameSafe(optionName)
                        ? className + " " + optionName : className;
            }
            case "ServerMessageCommand" -> className + " len="
                    + smbCommandArgument(commandObject, 0).length();
            default -> {
                if (!ADMIN_COMMAND_ARGS_ALLOWED.contains(className)) {
                    yield className;
                }
                int count = smbCommandArgsCount(commandObject);
                int start = ADMIN_COMMAND_USER_FIRST.contains(className) ? 1 : 0;
                StringBuilder builder = new StringBuilder(className);
                for (int index = start; index < count; index++) {
                    builder.append(' ')
                            .append(smbCommandArgument(commandObject, index));
                }
                yield builder.toString();
            }
        };
        return smbSanitizeAdminDetail(detail);
    }

    private static int smbCommandArgsCount(Object commandObject) {
        Object raw = smbObjectField(commandObject, "commandArgs");
        return raw instanceof Object[] arguments ? arguments.length : 0;
    }

    private static boolean smbOptionNameSafe(String optionName) {
        String lower = smbText(optionName, "").toLowerCase(Locale.ROOT);
        return !lower.contains("password") && !lower.contains("token")
                && !lower.contains("secret") && !lower.contains("key")
                && !lower.contains("webhook") && !lower.contains("cookie");
    }

    private static String smbSanitizeAdminDetail(String value) {
        String text = value == null ? "" : value.replaceAll("\\p{Cntrl}", "");
        text = text.replaceAll("[0-9]{15,}", "redacted_numeric");
        return text.length() <= 128 ? text : text.substring(0, 128);
    }

    private static String smbPacketAction(Object packet) {
        String action = smbPacketField(packet, "action");
        String lower = action.toLowerCase(Locale.ROOT);
        if (lower.contains("kick")) {
            return "kick_user";
        }
        if (lower.contains("ban") && lower.contains("steam")) {
            return lower.contains("un") ? "unban_steamid" : "ban_steamid";
        }
        if (lower.contains("ban") && lower.contains("ip")) {
            return lower.contains("un") ? "unban_ip" : "ban_ip";
        }
        if (lower.contains("ban")) {
            return lower.contains("un") ? "unban_user" : "ban_user";
        }
        if (lower.contains("setrole")) {
            return "set_access_level";
        }
        return "";
    }

    private static String smbPacketField(Object packet, String name) {
        return smbText(smbObjectField(packet, name), "");
    }

    private static Object smbObjectField(Object value, String name) {
        if (value == null) {
            return null;
        }
        Class<?> type = value.getClass();
        while (type != null) {
            try {
                Field field = type.getDeclaredField(name);
                field.setAccessible(true);
                return field.get(value);
            } catch (NoSuchFieldException failure) {
                type = type.getSuperclass();
            } catch (ReflectiveOperationException | SecurityException failure) {
                return null;
            }
        }
        return null;
    }

    private static String smbConnectionUser(Object connection) {
        if (connection == null) {
            return "server_console";
        }
        try {
            Method getter = connection.getClass().getMethod("getUserName");
            return smbText(getter.invoke(connection), "unknown_actor");
        } catch (ReflectiveOperationException | SecurityException failure) {
            return "unknown_actor";
        }
    }

    private static String smbResultClass(Object result) {
        if (result == null) {
            return "null_return";
        }
        return "return_observed";
    }

    private static String smbRedactTarget(String value) {
        String text = smbText(value, "");
        if (text.matches("[0-9]{15,}")) {
            return "redacted_numeric_target";
        }
        if (text.matches("[0-9a-fA-F:.-]{7,}")) {
            return "redacted_network_target";
        }
        return text;
    }

    private static String smbReasonDetail(String value) {
        String text = smbText(value, "");
        return text.isEmpty() ? "" : "reason_present";
    }

    private static String smbRoleDetail(String value) {
        String text = smbText(value, "").toLowerCase(Locale.ROOT);
        if (text.matches("[a-z][a-z0-9_-]{0,31}")) {
            return text;
        }
        return text.isEmpty() ? "" : "role_redacted";
    }

    private static String smbText(Object value, String fallback) {
        if (value == null) {
            return fallback;
        }
        String text = String.valueOf(value).replace('|', '_')
                .replace('=', '_').replace('\r', '_').replace('\n', '_')
                .replace('\t', '_').trim();
        if (text.isEmpty()) {
            return fallback;
        }
        return text.length() <= MAX_FIELD ? text : text.substring(0, MAX_FIELD);
    }

    private static String smbLine(Event event) {
        return "schema=1|source=" + smbText(event.source(), "unknown")
                + "|action=" + smbText(event.action(), "unknown") + "|phase="
                + smbText(event.phase(), "unknown") + "|actor="
                + smbText(event.actor(), "unknown") + "|target="
                + smbText(event.target(), "") + "|detail="
                + smbText(event.detail(), "") + "|outcome="
                + smbText(event.outcome(), "unknown") + "|correlation="
                + smbText(event.correlation(), "unknown") + "|sequence="
                + event.sequence();
    }

    private static String smbGapLine(Gap gap) {
        return "schema=1|source=observer|action=moderation_sensor_gap|phase=observed"
                + "|actor=|target=|detail=" + gap.droppedCount()
                + "|outcome=incomplete|correlation=" + gap.correlation()
                + "|sequence=0";
    }

    private record Pending(String source, String action, String actor,
            String target, String detail, String correlation,
            ManagerServerModerationOutcome.Probe probe) {
    }

    private record Event(String source, String action, String phase,
            String actor, String target, String detail, String outcome,
            String correlation, long sequence) {
    }

    private record Gap(String correlation, long droppedCount) {
    }
}
