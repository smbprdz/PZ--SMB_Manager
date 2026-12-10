package com.simbaproduz.managerserver.runtime;

import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.nio.charset.StandardCharsets;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Locale;
import java.util.UUID;

public final class ManagerServerVehicleUsageObserver {
    private static final int MAX_QUEUE = 512;
    private static final int MAX_FIELD = 192;
    private static final int MAX_IDENTITY_CHARS = 48;
    private static final int MAX_SEAT = 63;
    private static final Object LOCK = new Object();
    private static final char[] HEX = "0123456789ABCDEF".toCharArray();
    private static final String SESSION_ID = UUID.randomUUID().toString()
            .replace("-", "").substring(0, 16);
    private static final ArrayDeque<Event> QUEUE = new ArrayDeque<>();
    private static final ThreadLocal<Snapshot> ACTIVE = new ThreadLocal<>();
    private static long sequence;
    private static long dropped;
    private static long correlationSequence;
    private static Gap pendingGap;
    private static Event pendingEvent;

    private ManagerServerVehicleUsageObserver() {
    }

    public static void smbEnterBegin(Object packet, Object connection) {
        smbBegin(packet, connection, "vehicle_enter_packet", "vehicle_enter");
    }

    public static void smbEnterEnd(Object packet, Object connection) {
        smbEnd(packet, "vehicle_enter", false);
    }

    public static void smbEnterAbort(Object packet, Object connection) {
        smbEnd(packet, "vehicle_enter", true);
    }

    public static void smbExitBegin(Object packet, Object connection) {
        smbBegin(packet, connection, "vehicle_exit_packet", "vehicle_exit");
    }

    public static void smbExitEnd(Object packet, Object connection) {
        smbEnd(packet, "vehicle_exit", false);
    }

    public static void smbExitAbort(Object packet, Object connection) {
        smbEnd(packet, "vehicle_exit", true);
    }

    public static void smbSwitchBegin(Object packet, Object connection) {
        smbBegin(packet, connection, "vehicle_switch_packet",
                "vehicle_switch_seat");
    }

    public static void smbSwitchEnd(Object packet, Object connection) {
        smbEnd(packet, "vehicle_switch_seat", false);
    }

    public static void smbSwitchAbort(Object packet, Object connection) {
        smbEnd(packet, "vehicle_switch_seat", true);
    }

    static String smbPoll() {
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
            return pendingEvent == null ? "" : smbLine(pendingEvent);
        }
    }

    static boolean smbAck(String correlation) {
        synchronized (LOCK) {
            String expected = smbText(correlation, "");
            if (pendingGap != null
                    && pendingGap.correlation().equals(expected)) {
                long acknowledged = pendingGap.droppedCount();
                pendingGap = null;
                dropped = Math.max(0L, dropped - acknowledged);
                return true;
            }
            if (pendingEvent != null
                    && pendingEvent.correlation().equals(expected)) {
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
                    + "|sequence=" + sequence;
        }
    }

    private static void smbBegin(Object packet, Object connection,
            String source, String action) {
        try {
            Snapshot stale = ACTIVE.get();
            if (stale != null) {
                ACTIVE.remove();
                smbDropped(1);
            }
            Object player = smbInvoke(
                    smbPlayerField(packet, "player", "playerId"),
                    "getPlayer");
            Object vehicle = smbInvoke(smbObjectField(packet, "vehicleId"),
                    "getVehicle");
            Actor actor = smbConnectionActor(connection, player);
            Integer beforeSeat = smbVehicleSeat(vehicle, player);
            int seatFrom = action.equals("vehicle_enter")
                    ? smbSeatValue(beforeSeat) : smbInteger(
                            smbObjectField(packet, "seatFrom"), -2);
            int seatTo = action.equals("vehicle_exit") ? -1 : smbInteger(
                    smbObjectField(packet, "seatTo"), -2);
            int observedSeat = action.equals("vehicle_exit")
                    ? seatFrom : seatTo;
            String targetBefore = smbOccupantState(vehicle, observedSeat,
                    player);
            VehicleInfo info = smbVehicleInfo(vehicle);
            Snapshot snapshot = new Snapshot(packet, source, action, actor,
                    player, vehicle, info, seatFrom, seatTo, beforeSeat,
                    targetBefore, smbNextCorrelation(action));
            ACTIVE.set(snapshot);
            smbEnqueue(snapshot, "requested", smbSeatValue(beforeSeat), -2,
                    targetBefore, "not_observed", "unknown",
                    "server_packet");
        } catch (RuntimeException | LinkageError ignored) {
            ACTIVE.remove();
            smbDropped(1);
        }
    }

    private static void smbEnd(Object packet, String expectedAction,
            boolean exceptional) {
        try {
            Snapshot snapshot = ACTIVE.get();
            ACTIVE.remove();
            if (snapshot == null || snapshot.packet() != packet
                    || !snapshot.action().equals(expectedAction)) {
                smbDropped(1);
                return;
            }
            smbEvaluate(snapshot, exceptional);
        } catch (RuntimeException | LinkageError ignored) {
            ACTIVE.remove();
            smbDropped(1);
        }
    }

    private static void smbEvaluate(Snapshot snapshot, boolean exceptional) {
        Integer afterSeat = smbVehicleSeat(snapshot.vehicle(),
                snapshot.player());
        int observedSeat = snapshot.action().equals("vehicle_exit")
                ? snapshot.seatFrom() : snapshot.seatTo();
        String targetAfter = smbOccupantState(snapshot.vehicle(), observedSeat,
                snapshot.player());
        int before = smbSeatValue(snapshot.beforeSeat());
        int after = smbSeatValue(afterSeat);
        if (snapshot.player() == null || snapshot.vehicle() == null
                || snapshot.beforeSeat() == null || afterSeat == null
                || snapshot.targetBefore().equals("unresolved")
                || targetAfter.equals("unresolved")) {
            smbEnqueue(snapshot, "terminal", before, after,
                    snapshot.targetBefore(), targetAfter, "incomplete",
                    "incomplete");
            return;
        }
        Outcome outcome = switch (snapshot.action()) {
            case "vehicle_enter" -> smbEnterOutcome(snapshot, after,
                    targetAfter);
            case "vehicle_exit" -> smbExitOutcome(snapshot, after,
                    targetAfter);
            case "vehicle_switch_seat" -> smbSwitchOutcome(snapshot, after,
                    targetAfter);
            default -> new Outcome(false, "incomplete", "incomplete");
        };
        if (!outcome.completed() && exceptional
                && outcome.value().equals("not_applied")) {
            outcome = new Outcome(false, "incomplete", "incomplete");
        } else if (outcome.completed() && exceptional) {
            outcome = new Outcome(true, outcome.value(),
                    "postcondition_after_exception");
        }
        smbEnqueue(snapshot, outcome.completed() ? "completed" : "terminal",
                before, after, snapshot.targetBefore(), targetAfter,
                outcome.value(), outcome.quality());
    }

    private static Outcome smbEnterOutcome(Snapshot snapshot, int after,
            String targetAfter) {
        int before = snapshot.beforeSeat();
        int target = snapshot.seatTo();
        if (!smbValidSeat(target)) {
            return new Outcome(false, "precondition_invalid", "precondition");
        }
        if (before == target && snapshot.targetBefore().equals("actor")) {
            if (after == target && targetAfter.equals("actor")) {
                return new Outcome(false, "already_present", "precondition");
            }
            return new Outcome(false, "incomplete", "incomplete");
        }
        if (!snapshot.targetBefore().equals("empty")) {
            return new Outcome(false, "precondition_invalid", "precondition");
        }
        if (after == target && targetAfter.equals("actor")) {
            return new Outcome(true, "postcondition_true", "postcondition");
        }
        return new Outcome(false, "not_applied", "postcondition");
    }

    private static Outcome smbExitOutcome(Snapshot snapshot, int after,
            String targetAfter) {
        int before = snapshot.beforeSeat();
        int source = snapshot.seatFrom();
        if (!smbValidSeat(source) || before != source
                || !snapshot.targetBefore().equals("actor")) {
            return new Outcome(false, "precondition_invalid", "precondition");
        }
        if (after == -1 && !targetAfter.equals("actor")) {
            return new Outcome(true, "postcondition_true", "postcondition");
        }
        return new Outcome(false, "not_applied", "postcondition");
    }

    private static Outcome smbSwitchOutcome(Snapshot snapshot, int after,
            String targetAfter) {
        int before = snapshot.beforeSeat();
        int source = snapshot.seatFrom();
        int target = snapshot.seatTo();
        if (!smbValidSeat(source) || !smbValidSeat(target)
                || before != source) {
            return new Outcome(false, "precondition_invalid", "precondition");
        }
        if (source == target && targetAfter.equals("actor")) {
            return new Outcome(false, "already_present", "precondition");
        }
        if (!snapshot.targetBefore().equals("empty")) {
            return new Outcome(false, "precondition_invalid", "precondition");
        }
        if (after == target && targetAfter.equals("actor")) {
            return new Outcome(true, "postcondition_true", "postcondition");
        }
        return new Outcome(false, "not_applied", "postcondition");
    }

    private static Actor smbConnectionActor(Object connection,
            Object claimed) {
        if (connection == null) {
            return new Actor(smbPlayerName(claimed),
                    "action_player_unbound");
        }
        int count = smbInteger(smbInvoke(connection, "getMaxPlayers"), 4);
        count = Math.max(4, Math.min(16, count));
        ArrayList<Object> players = new ArrayList<>();
        boolean claimedFound = false;
        for (int index = 0; index < count; index++) {
            Object player = smbInvoke(connection, "getPlayerAt",
                    new Class<?>[] {int.class}, index);
            if (player != null) {
                players.add(player);
                claimedFound = claimedFound || player == claimed;
            }
        }
        if (claimedFound) {
            return new Actor(smbPlayerName(claimed), "connection_player");
        }
        String transport = smbIdentityValue(smbInvoke(connection,
                "getUserName"), "unknown_actor");
        return new Actor(transport, players.size() > 1
                ? "connection_multi_player" : "connection_transport");
    }

    private static Integer smbVehicleSeat(Object vehicle, Object player) {
        Object value = smbInvokeCompatible(vehicle, "getSeat", player);
        return value instanceof Number number ? number.intValue() : null;
    }

    private static String smbOccupantState(Object vehicle, int seat,
            Object player) {
        if (vehicle == null || !smbValidSeat(seat)) {
            return "unresolved";
        }
        Invocation invocation = smbInvokeResult(vehicle, "getCharacter",
                new Class<?>[] {int.class}, seat);
        if (!invocation.invoked()) {
            return "unresolved";
        }
        if (invocation.value() == null) {
            return "empty";
        }
        return invocation.value() == player ? "actor" : "other";
    }

    private static VehicleInfo smbVehicleInfo(Object vehicle) {
        return new VehicleInfo(
                smbInteger(smbInvoke(vehicle, "getSqlId"), -1),
                smbInteger(smbInvoke(vehicle, "getId"), -1),
                smbText(smbInvoke(vehicle, "getScriptName"), "unknown"),
                smbDecimal(smbInvoke(vehicle, "getX")),
                smbDecimal(smbInvoke(vehicle, "getY")),
                smbDecimal(smbInvoke(vehicle, "getZ")));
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

    private static Object smbPlayerField(Object value, String current,
            String legacy) {
        Object field = smbObjectField(value, current);
        return field != null ? field : smbObjectField(value, legacy);
    }

    private static Object smbInvoke(Object value, String name) {
        return smbInvoke(value, name, new Class<?>[0]);
    }

    private static Object smbInvoke(Object value, String name,
            Class<?>[] parameterTypes, Object... arguments) {
        return smbInvokeResult(value, name, parameterTypes, arguments).value();
    }

    private static Invocation smbInvokeResult(Object value, String name,
            Class<?>[] parameterTypes, Object... arguments) {
        if (value == null) {
            return new Invocation(false, null);
        }
        try {
            Method method = value.getClass().getMethod(name, parameterTypes);
            return new Invocation(true, method.invoke(value, arguments));
        } catch (ReflectiveOperationException | SecurityException failure) {
            return new Invocation(false, null);
        }
    }

    private static Object smbInvokeCompatible(Object value, String name,
            Object argument) {
        if (value == null || argument == null) {
            return null;
        }
        try {
            for (Method method : value.getClass().getMethods()) {
                Class<?>[] parameters = method.getParameterTypes();
                if (method.getName().equals(name) && parameters.length == 1
                        && parameters[0].isAssignableFrom(
                                argument.getClass())) {
                    return method.invoke(value, argument);
                }
            }
        } catch (ReflectiveOperationException | SecurityException failure) {
            return null;
        }
        return null;
    }

    private static int smbInteger(Object value, int fallback) {
        if (value instanceof Number number) {
            return number.intValue();
        }
        try {
            return Integer.parseInt(String.valueOf(value));
        } catch (RuntimeException failure) {
            return fallback;
        }
    }

    private static String smbDecimal(Object value) {
        if (!(value instanceof Number number)) {
            return "";
        }
        double decimal = number.doubleValue();
        return Double.isFinite(decimal) ? Double.toString(decimal) : "";
    }

    private static int smbSeatValue(Integer value) {
        return value == null ? -2 : value;
    }

    private static boolean smbValidSeat(int value) {
        return value >= 0 && value <= MAX_SEAT;
    }

    private static String smbPlayerName(Object player) {
        return smbIdentityValue(smbInvoke(player, "getUsername"),
                "unknown_actor");
    }

    private static String smbIdentityValue(Object value, String fallback) {
        if (value == null) {
            return fallback;
        }
        String text = String.valueOf(value).trim();
        if (text.isEmpty() || text.length() > MAX_IDENTITY_CHARS) {
            return fallback;
        }
        return text;
    }

    private static String smbIdentityText(String value) {
        byte[] bytes = String.valueOf(value == null ? "unknown_actor" : value)
                .getBytes(StandardCharsets.UTF_8);
        StringBuilder encoded = new StringBuilder(bytes.length * 2);
        for (byte valueByte : bytes) {
            int current = valueByte & 0xff;
            encoded.append(HEX[current >>> 4]);
            encoded.append(HEX[current & 0x0f]);
        }
        return encoded.toString();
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

    private static String smbNextCorrelation(String source) {
        synchronized (LOCK) {
            correlationSequence++;
            return "vehicle-" + SESSION_ID + "-" + source + "-"
                    + correlationSequence;
        }
    }

    private static void smbDropped(long count) {
        synchronized (LOCK) {
            dropped += Math.max(0L, count);
        }
    }

    private static void smbEnqueue(Snapshot snapshot, String phase,
            int beforeSeat, int afterSeat, String targetBefore,
            String targetAfter, String outcome, String quality) {
        VehicleInfo info = snapshot.info();
        smbEnqueue(new Event(snapshot.source(), snapshot.action(), phase,
                snapshot.actor().username(), snapshot.actor().binding(),
                info.sqlId(), info.vehicleId(), info.scriptName(), info.x(),
                info.y(), info.z(), snapshot.seatFrom(), snapshot.seatTo(),
                beforeSeat, afterSeat, targetBefore, targetAfter, 0, outcome,
                quality, snapshot.correlation(), 0));
    }

    private static void smbEnqueue(Event event) {
        synchronized (LOCK) {
            sequence++;
            if (QUEUE.size() >= MAX_QUEUE) {
                dropped++;
                return;
            }
            QUEUE.addLast(new Event(event.source(), event.action(),
                    event.phase(), event.actor(), event.actorBinding(),
                    event.sqlId(), event.vehicleId(), event.scriptName(),
                    event.x(), event.y(), event.z(), event.seatFrom(),
                    event.seatTo(), event.beforeSeat(), event.afterSeat(),
                    event.targetBefore(), event.targetAfter(),
                    event.droppedCount(), event.outcome(), event.quality(),
                    event.correlation(), sequence));
        }
    }

    private static String smbLine(Event event) {
        return "schema=1|source=" + smbText(event.source(), "unknown")
                + "|action=" + smbText(event.action(), "unknown")
                + "|phase=" + smbText(event.phase(), "unknown")
                + "|actor=" + smbIdentityText(event.actor())
                + "|actorEncoding=utf8_hex|actorBinding="
                + smbText(event.actorBinding(), "unknown")
                + "|sqlId=" + event.sqlId()
                + "|vehicleId=" + event.vehicleId()
                + "|scriptName=" + smbText(event.scriptName(), "unknown")
                + "|x=" + event.x() + "|y=" + event.y() + "|z=" + event.z()
                + "|seatFrom=" + event.seatFrom()
                + "|seatTo=" + event.seatTo()
                + "|beforeSeat=" + event.beforeSeat()
                + "|afterSeat=" + event.afterSeat()
                + "|targetBefore=" + smbText(event.targetBefore(), "unresolved")
                + "|targetAfter=" + smbText(event.targetAfter(), "unresolved")
                + "|droppedCount=" + event.droppedCount()
                + "|outcome=" + smbText(event.outcome(), "unknown")
                + "|quality=" + smbText(event.quality(), "unknown")
                + "|correlation=" + smbText(event.correlation(), "unknown")
                + "|sequence=" + event.sequence();
    }

    private static String smbGapLine(Gap gap) {
        return "schema=1|source=observer|action=vehicle_usage_gap"
                + "|phase=observed|actor=|actorEncoding=utf8_hex"
                + "|actorBinding=none|sqlId=-1|vehicleId=-1|scriptName="
                + "|x=|y=|z=|seatFrom=-2|seatTo=-2|beforeSeat=-2"
                + "|afterSeat=-2|targetBefore=not_observed"
                + "|targetAfter=not_observed|droppedCount="
                + gap.droppedCount() + "|outcome=incomplete"
                + "|quality=incomplete|correlation=" + gap.correlation()
                + "|sequence=0";
    }

    private record Actor(String username, String binding) {
    }

    private record VehicleInfo(int sqlId, int vehicleId, String scriptName,
            String x, String y, String z) {
    }

    private record Snapshot(Object packet, String source, String action,
            Actor actor, Object player, Object vehicle, VehicleInfo info,
            int seatFrom, int seatTo, Integer beforeSeat,
            String targetBefore, String correlation) {
    }

    private record Outcome(boolean completed, String value, String quality) {
    }

    private record Invocation(boolean invoked, Object value) {
    }

    private record Event(String source, String action, String phase,
            String actor, String actorBinding, int sqlId, int vehicleId,
            String scriptName, String x, String y, String z, int seatFrom,
            int seatTo, int beforeSeat, int afterSeat, String targetBefore,
            String targetAfter, long droppedCount, String outcome,
            String quality, String correlation, long sequence) {
    }

    private record Gap(String correlation, long droppedCount) {
    }
}
