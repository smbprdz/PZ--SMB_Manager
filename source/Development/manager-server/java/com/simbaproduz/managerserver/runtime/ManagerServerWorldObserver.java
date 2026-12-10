package com.simbaproduz.managerserver.runtime;

import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.nio.charset.StandardCharsets;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.IdentityHashMap;
import java.util.Iterator;
import java.util.List;
import java.util.Locale;
import java.util.UUID;
import zombie.iso.IsoCell;
import zombie.iso.IsoWorld;

public final class ManagerServerWorldObserver {
    private static final int MAX_QUEUE = 512;
    private static final int MAX_FIELD = 192;
    private static final int MAX_IDENTITY_CHARS = 48;
    private static final int MAX_SQUARE_OBJECTS = 128;
    private static final int MAX_CONTEXTS = 256;
    private static final char[] HEX = "0123456789ABCDEF".toCharArray();
    private static final Object LOCK = new Object();
    private static final String SESSION_ID = UUID.randomUUID().toString()
            .replace("-", "").substring(0, 16);
    private static final ArrayDeque<Event> QUEUE = new ArrayDeque<>();
    private static final IdentityHashMap<Object, BuildContext> CONTEXTS =
            new IdentityHashMap<>();
    private static final ArrayDeque<Object> CONTEXT_ORDER = new ArrayDeque<>();
    private static final ThreadLocal<BuildContext> BUILD_PACKET =
            new ThreadLocal<>();
    private static final ThreadLocal<Boolean> BUILD_PACKET_SKIPPED =
            new ThreadLocal<>();
    private static final ThreadLocal<BuildSnapshot> BUILD_PERFORM =
            new ThreadLocal<>();
    private static final ThreadLocal<SledgeSnapshot> SLEDGE =
            new ThreadLocal<>();
    private static long sequence;
    private static long dropped;
    private static long correlationSequence;
    private static Gap pendingGap;
    private static Event pendingEvent;

    private ManagerServerWorldObserver() {
    }

    public static void smbBuildPacketEnter(Object packet, Object connection) {
        try {
            BUILD_PACKET_SKIPPED.remove();
            BuildContext stale = BUILD_PACKET.get();
            if (stale != null) {
                BUILD_PACKET.remove();
                smbDropped(1);
            }
            String state = smbText(smbObjectField(packet, "state"), "unknown")
                    .toLowerCase(Locale.ROOT);
            if (!state.equals("request")) {
                BUILD_PACKET_SKIPPED.set(Boolean.TRUE);
                return;
            }
            BuildContext context = smbBuildContext(packet, connection);
            BUILD_PACKET.set(context);
            smbEnqueue("build_packet", "build_action", "requested", context,
                    "", "", "-1", "0", "0", "unknown",
                    "server_packet");
        } catch (RuntimeException | LinkageError ignored) {
            BUILD_PACKET.remove();
            BUILD_PACKET_SKIPPED.remove();
            smbDropped(1);
        }
    }

    public static void smbBuildPacketExit(Object packet, Object connection) {
        try {
            boolean skipped = Boolean.TRUE.equals(BUILD_PACKET_SKIPPED.get());
            BUILD_PACKET_SKIPPED.remove();
            if (skipped) {
                return;
            }
            BuildContext context = BUILD_PACKET.get();
            BUILD_PACKET.remove();
            if (context == null) {
                smbDropped(1);
                return;
            }
            String state = smbText(smbObjectField(packet, "state"), "unknown")
                    .toLowerCase(Locale.ROOT);
            if (state.equals("accept")) {
                smbBind(packet, context);
                smbEnqueue("build_packet", "build_action", "accepted",
                        context, "", "", "-1", "0", "0",
                        "queue_accepted", "server_state");
            } else if (state.equals("reject")) {
                smbEnqueue("build_packet", "build_action", "terminal",
                        context, "", "", "-1", "0", "0", "rejected",
                        "server_state");
            } else {
                smbEnqueue("build_packet", "build_action", "terminal",
                        context, "", "", "-1", "0", "0", "incomplete",
                        "incomplete");
            }
        } catch (RuntimeException | LinkageError ignored) {
            BUILD_PACKET.remove();
            BUILD_PACKET_SKIPPED.remove();
            smbDropped(1);
        }
    }

    public static void smbBuildPacketAbort(Object packet, Object connection) {
        smbBuildPacketExit(packet, connection);
    }

    public static void smbBuildPerformEnter(Object action) {
        try {
            BuildSnapshot stale = BUILD_PERFORM.get();
            if (stale != null) {
                BUILD_PERFORM.remove();
                smbUnbind(stale.action());
                smbDropped(stale.eventBudget());
            }
            BuildContext context = smbContext(action);
            Object square = smbObjectField(action, "square");
            if (square == null) {
                square = smbWorldSquare(context.x(), context.y(), context.z());
            }
            SquareSnapshot before = smbSquareSnapshot(square);
            BUILD_PERFORM.set(new BuildSnapshot(action, context, square,
                    before));
        } catch (RuntimeException | LinkageError ignored) {
            BUILD_PERFORM.remove();
            smbDropped(1);
        }
    }

    public static void smbBuildPerformExit(boolean returned, Object action) {
        try {
            BuildSnapshot snapshot = BUILD_PERFORM.get();
            BUILD_PERFORM.remove();
            smbUnbind(action);
            if (snapshot == null || snapshot.action() != action) {
                smbDropped(snapshot == null ? 1 : snapshot.eventBudget());
                return;
            }
            smbEvaluateBuild(snapshot, returned);
        } catch (RuntimeException | LinkageError ignored) {
            BUILD_PERFORM.remove();
            smbUnbind(action);
            smbDropped(1);
        }
    }

    public static void smbBuildPerformAbort(Object action) {
        try {
            BuildSnapshot snapshot = BUILD_PERFORM.get();
            BUILD_PERFORM.remove();
            smbUnbind(action);
            if (snapshot == null || snapshot.action() != action) {
                smbDropped(snapshot == null ? 1 : snapshot.eventBudget());
                return;
            }
            smbEvaluateBuild(snapshot, null);
        } catch (RuntimeException | LinkageError ignored) {
            BUILD_PERFORM.remove();
            smbUnbind(action);
            smbDropped(1);
        }
    }

    public static void smbSledgeEnter(Object packet, Object connection) {
        try {
            SledgeSnapshot stale = SLEDGE.get();
            if (stale != null) {
                SLEDGE.remove();
                smbDropped(1);
            }
            Object locator = smbObjectField(packet, "packet");
            if (locator == null) {
                locator = packet;
            }
            int x = smbInteger(smbObjectField(locator, "x"), 0);
            int y = smbInteger(smbObjectField(locator, "y"), 0);
            int z = smbInteger(smbObjectField(locator, "z"), 0);
            int index = smbInteger(smbObjectField(locator, "index"), -1);
            Object square = smbWorldSquare(x, y, z);
            Object target = smbObjectAt(square, index);
            smbSledgeEnterResolved(packet, connection, square, target,
                    x, y, z, index);
        } catch (RuntimeException | LinkageError ignored) {
            SLEDGE.remove();
            smbDropped(1);
        }
    }

    static void smbSledgeEnterResolved(Object packet, Object connection,
            Object square, Object target, int x, int y, int z, int index) {
        SledgeSnapshot stale = SLEDGE.get();
        if (stale != null) {
            SLEDGE.remove();
            smbDropped(1);
        }
        Actor actor = smbConnectionActor(connection, null, false);
        ObjectInfo info = smbObjectInfo(target);
        String correlation = smbNextCorrelation("sledge");
        SledgeSnapshot snapshot = new SledgeSnapshot(packet, actor, square,
                target, x, y, z, index, info, correlation);
        SLEDGE.set(snapshot);
        smbEnqueue("sledgehammer_packet", "sledgehammer_destroy",
                "requested", snapshot.smbContext(), info.objectClass(),
                info.spriteName(), Integer.toString(index), "0", "0",
                "unknown", "server_packet");
    }

    public static void smbSledgeExit(Object packet, Object connection) {
        try {
            SledgeSnapshot snapshot = SLEDGE.get();
            SLEDGE.remove();
            if (snapshot == null || snapshot.packet() != packet) {
                smbDropped(1);
                return;
            }
            if (snapshot.target() == null || snapshot.square() == null) {
                smbEnqueue("sledgehammer_packet", "sledgehammer_destroy",
                        "terminal", snapshot.smbContext(),
                        snapshot.info().objectClass(),
                        snapshot.info().spriteName(),
                        Integer.toString(snapshot.index()), "0", "0",
                        "incomplete", "incomplete");
                return;
            }
            Boolean present = smbContainsIdentity(snapshot.square(),
                    snapshot.target());
            if (present == null) {
                smbEnqueue("sledgehammer_packet", "sledgehammer_destroy",
                        "terminal", snapshot.smbContext(),
                        snapshot.info().objectClass(),
                        snapshot.info().spriteName(),
                        Integer.toString(snapshot.index()), "0", "0",
                        "incomplete", "incomplete");
                return;
            }
            smbEnqueue("sledgehammer_packet", "sledgehammer_destroy",
                    present ? "terminal" : "completed", snapshot.smbContext(),
                    snapshot.info().objectClass(),
                    snapshot.info().spriteName(),
                    Integer.toString(snapshot.index()), "0",
                    present ? "0" : "1",
                    present ? "not_applied" : "postcondition_true",
                    "postcondition");
        } catch (RuntimeException | LinkageError ignored) {
            SLEDGE.remove();
            smbDropped(1);
        }
    }

    public static void smbSledgeAbort(Object packet, Object connection) {
        smbSledgeExit(packet, connection);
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

    private static void smbEvaluateBuild(BuildSnapshot snapshot,
            Boolean returned) {
        SquareSnapshot after = smbSquareSnapshot(snapshot.square());
        BuildContext context = snapshot.context();
        if (!snapshot.before().resolved() || !after.resolved()
                || snapshot.before().truncated() || after.truncated()) {
            smbEnqueue("build_action", "build_action", "terminal", context,
                    "", "", "-1", "0", "0", "incomplete",
                    "incomplete");
            return;
        }
        ArrayList<Object> added = smbDifference(after.objects(),
                snapshot.before().objects());
        ArrayList<Object> removed = smbDifference(snapshot.before().objects(),
                after.objects());
        for (Object object : added) {
            ObjectInfo info = smbObjectInfo(object);
            smbEnqueue("build_action", "build_object_added", "completed",
                    context, info.objectClass(), info.spriteName(),
                    Integer.toString(info.objectIndex()), "1", "0",
                    "postcondition_true", "postcondition_target_square");
        }
        String outcome;
        String phase;
        String quality;
        if (!added.isEmpty()) {
            phase = "completed";
            outcome = "postcondition_true";
            quality = "postcondition_target_square";
        } else if (!removed.isEmpty()) {
            phase = "terminal";
            outcome = "postcondition_ambiguous";
            quality = "postcondition_ambiguous";
        } else if (returned == null) {
            phase = "terminal";
            outcome = "incomplete";
            quality = "incomplete";
        } else {
            phase = "terminal";
            outcome = "not_applied";
            quality = "postcondition_target_square";
        }
        smbEnqueue("build_action", "build_action", phase, context, "", "",
                "-1", Integer.toString(added.size()),
                Integer.toString(removed.size()), outcome, quality);
    }

    private static BuildContext smbBuildContext(Object action,
            Object connection) {
        Object playerId = smbPlayerField(action, "player", "playerId");
        Object claimed = smbInvoke(playerId, "getPlayer");
        Actor actor = smbConnectionActor(connection, claimed, true);
        return new BuildContext(actor.username(), actor.binding(),
                smbInteger(smbObjectField(action, "x"), 0),
                smbInteger(smbObjectField(action, "y"), 0),
                smbInteger(smbObjectField(action, "z"), 0),
                smbText(smbObjectField(action, "objectType"), "unknown"),
                smbText(smbObjectField(action, "spriteName"), "unknown"),
                smbNextCorrelation("build"));
    }

    private static BuildContext smbContext(Object action) {
        synchronized (LOCK) {
            BuildContext context = CONTEXTS.get(action);
            if (context != null) {
                return context;
            }
        }
        Object player = smbInvoke(
                smbPlayerField(action, "player", "playerId"), "getPlayer");
        return new BuildContext(smbPlayerName(player), "action_player_unbound",
                smbInteger(smbObjectField(action, "x"), 0),
                smbInteger(smbObjectField(action, "y"), 0),
                smbInteger(smbObjectField(action, "z"), 0),
                smbText(smbObjectField(action, "objectType"), "unknown"),
                smbText(smbObjectField(action, "spriteName"), "unknown"),
                smbNextCorrelation("build"));
    }

    private static void smbBind(Object action, BuildContext context) {
        synchronized (LOCK) {
            while (CONTEXTS.size() >= MAX_CONTEXTS
                    && !CONTEXT_ORDER.isEmpty()) {
                Object oldest = CONTEXT_ORDER.removeFirst();
                if (CONTEXTS.remove(oldest) != null) {
                    dropped++;
                }
            }
            CONTEXTS.put(action, context);
            CONTEXT_ORDER.addLast(action);
        }
    }

    private static void smbUnbind(Object action) {
        synchronized (LOCK) {
            CONTEXTS.remove(action);
            Iterator<Object> iterator = CONTEXT_ORDER.iterator();
            while (iterator.hasNext()) {
                if (iterator.next() == action) {
                    iterator.remove();
                    break;
                }
            }
        }
    }

    private static Actor smbConnectionActor(Object connection,
            Object claimed, boolean requireClaim) {
        if (connection == null) {
            return new Actor(smbPlayerName(claimed),
                    requireClaim ? "action_player_unbound"
                            : "connection_transport");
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
        if (requireClaim && claimedFound) {
            return new Actor(smbPlayerName(claimed), "connection_player");
        }
        if (!requireClaim && players.size() == 1) {
            return new Actor(smbPlayerName(players.getFirst()),
                    "connection_single_player");
        }
        String transport = smbIdentityValue(smbInvoke(connection, "getUserName"),
                "unknown_actor");
        return new Actor(transport, players.size() > 1
                ? "connection_multi_player" : "connection_transport");
    }

    private static Object smbWorldSquare(int x, int y, int z) {
        try {
            IsoWorld world = IsoWorld.instance;
            IsoCell cell = world == null ? null : world.getCell();
            return cell == null ? null : cell.getGridSquare(x, y, z);
        } catch (RuntimeException | LinkageError ignored) {
            return null;
        }
    }

    private static Object smbObjectAt(Object square, int index) {
        List<?> objects = smbList(smbInvoke(square, "getObjects"));
        if (objects == null || index < 0 || index >= objects.size()) {
            return null;
        }
        return objects.get(index);
    }

    private static SquareSnapshot smbSquareSnapshot(Object square) {
        List<?> objects = smbList(smbInvoke(square, "getObjects"));
        if (objects == null) {
            return new SquareSnapshot(List.of(), false, false);
        }
        ArrayList<Object> values = new ArrayList<>();
        synchronized (objects) {
            int limit = Math.min(objects.size(), MAX_SQUARE_OBJECTS);
            for (int index = 0; index < limit; index++) {
                values.add(objects.get(index));
            }
            return new SquareSnapshot(List.copyOf(values), true,
                    objects.size() > limit);
        }
    }

    private static ArrayList<Object> smbDifference(List<Object> left,
            List<Object> right) {
        IdentityHashMap<Object, Boolean> excluded = new IdentityHashMap<>();
        for (Object value : right) {
            excluded.put(value, Boolean.TRUE);
        }
        ArrayList<Object> result = new ArrayList<>();
        for (Object value : left) {
            if (!excluded.containsKey(value)) {
                result.add(value);
            }
        }
        return result;
    }

    private static Boolean smbContainsIdentity(Object square, Object expected) {
        List<?> objects = smbList(smbInvoke(square, "getObjects"));
        if (objects == null) {
            return null;
        }
        synchronized (objects) {
            for (Object object : objects) {
                if (object == expected) {
                    return true;
                }
            }
        }
        return false;
    }

    private static ObjectInfo smbObjectInfo(Object object) {
        if (object == null) {
            return new ObjectInfo("unknown_object", "unknown", -1);
        }
        return new ObjectInfo(smbText(object.getClass().getSimpleName(),
                "unknown_object"), smbText(smbInvoke(object, "getSpriteName"),
                "unknown"), smbInteger(smbInvoke(object, "getObjectIndex"),
                -1));
    }

    private static String smbPlayerName(Object player) {
        return smbIdentityValue(smbInvoke(player, "getUsername"),
                "unknown_actor");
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
        if (value == null) {
            return null;
        }
        try {
            Method method = value.getClass().getMethod(name, parameterTypes);
            return method.invoke(value, arguments);
        } catch (ReflectiveOperationException | SecurityException failure) {
            return null;
        }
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

    private static List<?> smbList(Object value) {
        return value instanceof List<?> list ? list : null;
    }

    private static String smbNextCorrelation(String source) {
        synchronized (LOCK) {
            correlationSequence++;
            return "world-" + SESSION_ID + "-" + source + "-"
                    + correlationSequence;
        }
    }

    private static void smbDropped(long count) {
        synchronized (LOCK) {
            dropped += Math.max(0, count);
        }
    }

    private static void smbEnqueue(String source, String action, String phase,
            BuildContext context, String objectClass, String actualSprite,
            String objectIndex, String addedCount, String removedCount,
            String outcome, String quality) {
        synchronized (LOCK) {
            sequence++;
            if (QUEUE.size() >= MAX_QUEUE) {
                dropped++;
                return;
            }
            QUEUE.addLast(new Event(source, action, phase, context.actor(),
                    context.actorBinding(), Integer.toString(context.x()),
                    Integer.toString(context.y()), Integer.toString(context.z()),
                    context.objectType(), context.spriteName(), objectClass,
                    actualSprite, objectIndex, addedCount, removedCount, outcome,
                    quality, context.correlation(), sequence));
        }
    }

    private static String smbLine(Event event) {
        return "schema=1|source=" + smbText(event.source(), "unknown")
                + "|action=" + smbText(event.action(), "unknown")
                + "|phase=" + smbText(event.phase(), "unknown")
                + "|actor=" + smbIdentityText(event.actor())
                + "|actorEncoding=utf8_hex"
                + "|actorBinding=" + smbText(event.actorBinding(), "unknown")
                + "|x=" + event.x() + "|y=" + event.y() + "|z=" + event.z()
                + "|objectType=" + smbText(event.objectType(), "unknown")
                + "|spriteName=" + smbText(event.spriteName(), "unknown")
                + "|objectClass=" + smbText(event.objectClass(), "")
                + "|actualSprite=" + smbText(event.actualSprite(), "")
                + "|objectIndex=" + smbText(event.objectIndex(), "-1")
                + "|addedCount=" + smbText(event.addedCount(), "0")
                + "|removedCount=" + smbText(event.removedCount(), "0")
                + "|outcome=" + smbText(event.outcome(), "unknown")
                + "|quality=" + smbText(event.quality(), "unknown")
                + "|correlation=" + smbText(event.correlation(), "unknown")
                + "|sequence=" + event.sequence();
    }

    private static String smbGapLine(Gap gap) {
        return "schema=1|source=observer|action=world_build_gap"
                + "|phase=observed|actor=|actorEncoding=utf8_hex"
                + "|actorBinding=none|x=0|y=0|z=0"
                + "|objectType=|spriteName=|objectClass=|actualSprite="
                + "|objectIndex=-1|addedCount=0|removedCount="
                + gap.droppedCount() + "|outcome=incomplete|quality=incomplete"
                + "|correlation=" + gap.correlation() + "|sequence=0";
    }

    private record Actor(String username, String binding) {
    }

    private record BuildContext(String actor, String actorBinding, int x, int y,
            int z, String objectType, String spriteName, String correlation) {
    }

    private record SquareSnapshot(List<Object> objects, boolean resolved,
            boolean truncated) {
    }

    private record BuildSnapshot(Object action, BuildContext context,
            Object square, SquareSnapshot before) {
        int eventBudget() {
            return 1;
        }
    }

    private record ObjectInfo(String objectClass, String spriteName,
            int objectIndex) {
    }

    private record SledgeSnapshot(Object packet, Actor actor, Object square,
            Object target, int x, int y, int z, int index, ObjectInfo info,
            String correlation) {
        BuildContext smbContext() {
            return new BuildContext(actor.username(), actor.binding(), x, y, z,
                    info.objectClass(), info.spriteName(), correlation);
        }
    }

    private record Event(String source, String action, String phase,
            String actor, String actorBinding, String x, String y, String z,
            String objectType, String spriteName, String objectClass,
            String actualSprite, String objectIndex, String addedCount,
            String removedCount, String outcome, String quality,
            String correlation, long sequence) {
    }

    private record Gap(String correlation, long droppedCount) {
    }
}
