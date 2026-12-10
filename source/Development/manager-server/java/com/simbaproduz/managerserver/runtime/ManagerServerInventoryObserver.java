package com.simbaproduz.managerserver.runtime;

import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.util.ArrayDeque;
import java.util.Iterator;
import java.util.Locale;
import java.util.UUID;

public final class ManagerServerInventoryObserver {
    private static final int MAX_QUEUE = 512;
    private static final int MAX_FIELD = 192;
    private static final Object LOCK = new Object();
    private static final String SESSION_ID = UUID.randomUUID().toString()
            .replace("-", "").substring(0, 16);
    private static final ArrayDeque<Event> QUEUE = new ArrayDeque<>();
    private static final ThreadLocal<ArrayDeque<Pending>> PENDING =
            ThreadLocal.withInitial(ArrayDeque::new);
    private static long sequence;
    private static long dropped;
    private static long correlationSequence;
    private static Gap pendingGap;
    private static Event pendingEvent;

    private ManagerServerInventoryObserver() {
    }

    public static void smbTransactionEnter(Object transaction, Object entry) {
        try {
            Pending pending = smbTransactionPending(transaction, entry);
            smbPush(pending == null ? Pending.smbIgnored("transaction") : pending);
            if (pending != null) {
                smbEnqueue(pending, "requested", "unknown", "server_method");
            }
        } catch (RuntimeException | LinkageError ignored) {
            smbPush(Pending.smbIgnored("transaction"));
        }
    }

    public static void smbTransactionExit(boolean result, Object transaction,
            Object entry) {
        try {
            Pending pending = smbPop("transaction");
            if (pending == null || pending.ignored()) {
                return;
            }
            smbEnqueue(pending, result ? "completed" : "terminal",
                    result ? "postcondition_true" : "rejected",
                    "postcondition");
        } catch (RuntimeException | LinkageError ignored) {
        }
    }

    public static void smbTradePacketEnter(Object packet, Object connection) {
        try {
            Pending pending = smbTradePending(packet, connection);
            smbPush(pending == null ? Pending.smbIgnored("trade") : pending);
            if (pending != null) {
                smbEnqueue(pending, "requested", "unknown",
                        pending.actorBound()
                                ? "server_packet"
                                : "server_packet_unbound");
            }
        } catch (RuntimeException | LinkageError ignored) {
            smbPush(Pending.smbIgnored("trade"));
        }
    }

    public static void smbTradePacketExit(Object packet, Object connection) {
        try {
            Pending pending = smbPop("trade");
            if (pending == null || pending.ignored()) {
                return;
            }
            smbEnqueue(pending, "returned", "return_observed",
                    pending.actorBound()
                            ? "server_call_returned"
                            : "server_call_returned_unbound");
        } catch (RuntimeException | LinkageError ignored) {
        }
    }

    static String[] smbCurrentFinalizationContext() {
        for (Pending pending : PENDING.get()) {
            if (pending.source().equals("trade")
                    && pending.action().equals("trade_state")
                    && pending.detail().equals("finalization_requested")
                    && !pending.ignored()) {
                return new String[] {pending.correlation(),
                        pending.actorBound()
                                ? "packet_bound"
                                : "packet_unbound"};
            }
        }
        return null;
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

    private static Pending smbTransactionPending(Object transaction,
            Object entry) {
        Object source = smbObjectField(entry, "sourceId");
        Object destination = smbObjectField(entry, "destinationId");
        String sourceType = smbContainerType(source);
        String destinationType = smbContainerType(destination);
        if (smbMoveableCallback(sourceType, destinationType)) {
            return null;
        }
        int itemId = smbInteger(smbObjectField(entry, "itemId"), -1);
        Object player = smbPlayerFromId(
                smbPlayerField(transaction, "player", "playerId"));
        Object item = smbTransactionItem(source, itemId);
        String extra = smbText(smbObjectField(transaction, "extra"), "");
        String action = extra.isEmpty()
                ? "inventory_transfer" : "inventory_replace";
        return new Pending("transaction", action, smbPlayerName(player), "",
                 smbItemType(item), Integer.toString(itemId), sourceType,
                 destinationType, "source:" + smbContainerLocator(source)
                         + ";destination:" + smbContainerLocator(destination),
                 smbNextCorrelation("transaction"), true,
                 false);
    }

    private static Pending smbTradePending(Object packet, Object connection) {
        if (packet == null) {
            return null;
        }
        String simple = packet.getClass().getSimpleName();
        Object actor = smbPlayerFromId(
                smbPlayerField(packet, "sender", "playerA"));
        BoundActor boundActor = smbConnectionActor(connection, actor);
        Object counterparty = smbPlayerFromId(
                smbPlayerField(packet, "destination", "playerB"));
        String action;
        String itemType = "";
        String itemId = "";
        String detail = "";
        if (simple.equals("TradingUIAddItemPacket")) {
            action = "trade_item_add";
            Object item = smbObjectField(packet, "item");
            itemType = smbItemType(item);
            itemId = Integer.toString(smbItemId(item,
                    smbInteger(smbObjectField(packet, "itemId"), -1)));
        } else if (simple.equals("TradingUIRemoveItemPacket")) {
            action = "trade_item_remove";
            itemId = Integer.toString(
                    smbInteger(smbObjectField(packet, "itemId"), -1));
        } else if (simple.equals("TradingUIUpdateStatePacket")) {
            action = "trade_state";
            detail = smbTradeState(smbObjectField(packet, "state"));
        } else {
            return null;
        }
        return new Pending("trade", action, boundActor.username(),
                smbPlayerName(counterparty), itemType, itemId, "", "", detail,
                smbNextCorrelation("trade"), boundActor.bound(), false);
    }

    private static BoundActor smbConnectionActor(Object connection,
            Object claimedActor) {
        String claimedName = smbPlayerName(claimedActor);
        if (connection == null) {
            return new BoundActor(claimedName, false);
        }
        int count = smbInteger(smbInvoke(connection, "getMaxPlayers"), 4);
        count = Math.max(4, Math.min(16, count));
        for (int index = 0; index < count; index++) {
            Object candidate = smbInvoke(connection, "getPlayerAt",
                    new Class<?>[] {int.class}, index);
            if (candidate == claimedActor && claimedActor != null) {
                return new BoundActor(claimedName, true);
            }
        }
        String transportName = smbText(
                smbInvoke(connection, "getUserName"), "unknown_actor");
        return new BoundActor(transportName, false);
    }

    private static boolean smbMoveableCallback(String source,
            String destination) {
        return source.equals("IsoObject") || destination.equals("IsoObject")
                || source.equals("PlayerInventory")
                && destination.equals("Floor");
    }

    private static Object smbTransactionItem(Object source, int itemId) {
        Object container = smbInvoke(source, "getContainer");
        if (container != null && itemId >= 0) {
            Object item = smbInvoke(container, "getItemWithID",
                    new Class<?>[] {int.class}, itemId);
            if (item != null) {
                return item;
            }
        }
        if (itemId == -1) {
            return smbInvoke(smbInvoke(source, "getObject"), "getItem");
        }
        return null;
    }

    private static String smbContainerType(Object containerId) {
        return smbText(smbObjectField(containerId, "containerType"), "Unknown");
    }

    private static String smbContainerLocator(Object containerId) {
        String kind = smbContainerType(containerId);
        if (kind.equals("PlayerInventory") || kind.equals("InventoryContainer")
                || kind.equals("Unknown") || kind.equals("Undefined")) return "none";
        Object x = smbObjectField(containerId, "x");
        Object y = smbObjectField(containerId, "y");
        Object z = smbObjectField(containerId, "z");
        if (!(x instanceof Number) || !(y instanceof Number)
                || !(z instanceof Number)) return "unresolved";
        return smbInteger(x, 0) + "," + smbInteger(y, 0) + "," + smbInteger(z, 0)
                + "," + smbInteger(smbObjectField(containerId, "index"), -1)
                + "," + smbInteger(smbObjectField(containerId, "containerIndex"), -1)
                + "," + smbInteger(smbObjectField(containerId, "vid"), -1)
                + "," + smbInteger(smbObjectField(containerId, "worldItemId"), -1);
    }

    private static Object smbPlayerFromId(Object playerId) {
        return smbInvoke(playerId, "getPlayer");
    }

    static String smbPlayerName(Object player) {
        return smbText(smbInvoke(player, "getUsername"), "unknown_actor");
    }

    static String smbItemType(Object item) {
        return smbText(smbInvoke(item, "getFullType"), "unknown_item");
    }

    static int smbItemId(Object item, int fallback) {
        Object value = smbInvoke(item, "getID");
        return value == null ? fallback : smbInteger(value, fallback);
    }

    private static String smbTradeState(Object value) {
        String state = smbText(value, "unknown").toLowerCase(Locale.ROOT);
        return switch (state) {
            case "windowswasclosed", "windowwasclosed" -> "window_closed";
            case "dealwassealed" -> "deal_sealed";
            case "dealwasunsealed" -> "deal_unsealed";
            case "dealwasfinalized" -> "finalization_requested";
            default -> "unknown";
        };
    }

    private static void smbPush(Pending pending) {
        ArrayDeque<Pending> stack = PENDING.get();
        Iterator<Pending> iterator = stack.iterator();
        while (iterator.hasNext()) {
            Pending stale = iterator.next();
            if (stale.source().equals(pending.source())) {
                iterator.remove();
                if (!stale.ignored()) {
                    synchronized (LOCK) {
                        dropped++;
                    }
                }
                break;
            }
        }
        if (stack.size() >= 32) {
            Pending evicted = stack.removeLast();
            if (!evicted.ignored()) {
                synchronized (LOCK) {
                    dropped++;
                }
            }
        }
        stack.push(pending);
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
            String outcome, String quality) {
        smbEnqueueEvent(pending.source(), pending.action(), phase,
                pending.actor(), pending.counterparty(), pending.itemType(),
                pending.itemId(), pending.sourceType(),
                pending.destinationType(), pending.detail(), outcome, quality,
                pending.correlation(), "", "", "observer");
    }

    static void smbEnqueueFinalization(String action, String phase,
            String actor, String counterparty, String itemType, String itemId,
            String sourceType, String destinationType, String detail,
            String outcome, String quality, String correlation,
            String itemCountA, String itemCountB, String correlationQuality) {
        smbEnqueueEvent("trade_finalizer", action, phase, actor, counterparty,
                itemType, itemId, sourceType, destinationType, detail, outcome,
                quality, correlation, itemCountA, itemCountB,
                correlationQuality);
    }

    static String smbNewFinalizationCorrelation() {
        return smbNextCorrelation("finalization");
    }

    static void smbRecordDropped(long count) {
        if (count <= 0) {
            return;
        }
        synchronized (LOCK) {
            dropped += count;
        }
    }

    private static void smbEnqueueEvent(String source, String action,
            String phase, String actor, String counterparty, String itemType,
            String itemId, String sourceType, String destinationType,
            String detail, String outcome, String quality, String correlation,
            String itemCountA, String itemCountB, String correlationQuality) {
        synchronized (LOCK) {
            sequence++;
            if (QUEUE.size() >= MAX_QUEUE) {
                dropped++;
                return;
            }
            QUEUE.addLast(new Event(source, action, phase, actor, counterparty,
                    itemType, itemId, sourceType, destinationType, detail,
                    outcome, quality, correlation, sequence, itemCountA,
                    itemCountB, correlationQuality));
        }
    }

    private static String smbNextCorrelation(String source) {
        synchronized (LOCK) {
            correlationSequence++;
            return "inventory-" + SESSION_ID + "-"
                    + smbText(source, "event") + "-" + correlationSequence;
        }
    }

    static Object smbObjectField(Object value, String name) {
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

    static Object smbPlayerField(Object value, String current,
            String legacy) {
        Object field = smbObjectField(value, current);
        return field != null ? field : smbObjectField(value, legacy);
    }

    static Object smbInvoke(Object value, String name) {
        return smbInvoke(value, name, new Class<?>[0]);
    }

    static Object smbInvoke(Object value, String name,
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

    static int smbInteger(Object value, int fallback) {
        if (value instanceof Number number) {
            return number.intValue();
        }
        try {
            return Integer.parseInt(String.valueOf(value));
        } catch (RuntimeException failure) {
            return fallback;
        }
    }

    static String smbText(Object value, String fallback) {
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
        return "schema=2|source=" + smbText(event.source(), "unknown")
                + "|action=" + smbText(event.action(), "unknown")
                + "|phase=" + smbText(event.phase(), "unknown")
                + "|actor=" + smbText(event.actor(), "unknown")
                + "|counterparty=" + smbText(event.counterparty(), "")
                + "|itemType=" + smbText(event.itemType(), "")
                + "|itemId=" + smbText(event.itemId(), "")
                + "|sourceType=" + smbText(event.sourceType(), "")
                + "|destinationType=" + smbText(event.destinationType(), "")
                + "|detail=" + smbText(event.detail(), "")
                + "|outcome=" + smbText(event.outcome(), "unknown")
                + "|quality=" + smbText(event.quality(), "unknown")
                + "|correlation=" + smbText(event.correlation(), "unknown")
                + "|sequence=" + event.sequence()
                + "|itemCountA=" + smbText(event.itemCountA(), "")
                + "|itemCountB=" + smbText(event.itemCountB(), "")
                + "|correlationQuality="
                + smbText(event.correlationQuality(), "observer");
    }

    private static String smbGapLine(Gap gap) {
        return "schema=2|source=observer|action=inventory_runtime_gap"
                + "|phase=observed|actor=|counterparty=|itemType=|itemId="
                + "|sourceType=|destinationType=|detail="
                + gap.droppedCount() + "|outcome=incomplete|quality=incomplete"
                + "|correlation=" + gap.correlation() + "|sequence=0"
                + "|itemCountA=|itemCountB=|correlationQuality=generated";
    }

    private record Pending(String source, String action, String actor,
            String counterparty, String itemType, String itemId,
            String sourceType, String destinationType, String detail,
            String correlation, boolean actorBound, boolean ignored) {
        static Pending smbIgnored(String source) {
            return new Pending(source, "", "", "", "", "", "", "", "",
                    "", true, true);
        }
    }

    private record BoundActor(String username, boolean bound) {
    }

    private record Event(String source, String action, String phase,
            String actor, String counterparty, String itemType, String itemId,
            String sourceType, String destinationType, String detail,
            String outcome, String quality, String correlation, long sequence,
            String itemCountA, String itemCountB,
            String correlationQuality) {
    }

    private record Gap(String correlation, long droppedCount) {
    }
}
