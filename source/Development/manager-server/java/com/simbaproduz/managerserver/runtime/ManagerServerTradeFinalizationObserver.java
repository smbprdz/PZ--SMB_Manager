package com.simbaproduz.managerserver.runtime;

import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.IdentityHashMap;
import java.util.Iterator;
import java.util.List;

public final class ManagerServerTradeFinalizationObserver {
    private static final int MAX_ITEMS_PER_SIDE = 128;
    private static final int MAX_CORRELATIONS = 128;
    private static final Object LOCK = new Object();
    private static final IdentityHashMap<Object, Correlation> CORRELATIONS =
            new IdentityHashMap<>();
    private static final ArrayDeque<Object> CORRELATION_ORDER =
            new ArrayDeque<>();
    private static final ThreadLocal<ArrayList<TradeSnapshot>> PENDING =
            ThreadLocal.withInitial(ArrayList::new);

    private ManagerServerTradeFinalizationObserver() {
    }

    public static void smbQueued(Object manager, Object trade, Object player) {
        try {
            if (trade == null || !smbContainsTrade(manager, trade)
                    || !smbTradeHasPlayer(trade, player)) {
                ManagerServerInventoryObserver.smbRecordDropped(1);
                return;
            }
            String[] context = ManagerServerInventoryObserver
                    .smbCurrentFinalizationContext();
            if (context != null && context.length == 2) {
                smbBind(trade, new Correlation(context[0], context[1]));
            }
        } catch (RuntimeException | LinkageError ignored) {
            ManagerServerInventoryObserver.smbRecordDropped(1);
        }
    }

    public static void smbUpdateEnter(Object manager) {
        try {
            smbDiscardPending();
        } catch (RuntimeException | LinkageError ignored) {
            PENDING.remove();
            ManagerServerInventoryObserver.smbRecordDropped(1);
        }
    }

    public static void smbSnapshotAll(Object manager) {
        List<Object> trades = smbCopy(ManagerServerInventoryObserver
                .smbObjectField(manager, "finalisingTradings"));
        for (Object trade : trades) {
            smbTradeEnter(manager, trade);
        }
    }

    public static void smbUpdateExit(Object manager) {
        ArrayList<TradeSnapshot> snapshots = new ArrayList<>(PENDING.get());
        if (snapshots.isEmpty()) {
            return;
        }
        List<?> finalised = smbList(ManagerServerInventoryObserver
                .smbObjectField(manager, "finalisedTradings"));
        for (TradeSnapshot snapshot : snapshots) {
            if (smbContainsIdentity(finalised, snapshot.trade())) {
                smbTradeExit(manager, snapshot.trade());
            } else {
                PENDING.get().remove(snapshot);
                smbUnbind(snapshot.trade());
                ManagerServerInventoryObserver.smbRecordDropped(
                        snapshot.eventBudget());
            }
        }
    }

    public static int smbFinalisingCount(Object manager) {
        List<?> finalising = smbList(ManagerServerInventoryObserver
                .smbObjectField(manager, "finalisingTradings"));
        if (finalising == null) {
            return -1;
        }
        synchronized (finalising) {
            return finalising.size();
        }
    }

    public static Object smbFinalisingAddedSince(Object manager, int before) {
        List<?> finalising = smbList(ManagerServerInventoryObserver
                .smbObjectField(manager, "finalisingTradings"));
        if (finalising == null) {
            return null;
        }
        synchronized (finalising) {
            return finalising.size() > before && !finalising.isEmpty()
                    ? finalising.get(finalising.size() - 1) : null;
        }
    }

    public static void smbTradeEnter(Object manager, Object trade) {
        try {
            TradeSnapshot snapshot = smbSnapshotTrade(manager, trade);
            if (snapshot == null) {
                ManagerServerInventoryObserver.smbRecordDropped(1);
                return;
            }
            PENDING.get().add(snapshot);
        } catch (RuntimeException | LinkageError ignored) {
            ManagerServerInventoryObserver.smbRecordDropped(1);
        }
    }

    public static void smbTradeExit(Object manager, Object trade) {
        try {
            TradeSnapshot snapshot = smbTakePending(trade);
            if (snapshot == null) {
                smbUnbind(trade);
                ManagerServerInventoryObserver.smbRecordDropped(1);
                return;
            }
            smbEmitTrade(snapshot);
            smbUnbind(trade);
        } catch (RuntimeException | LinkageError ignored) {
            smbUnbind(trade);
            ManagerServerInventoryObserver.smbRecordDropped(1);
        }
    }

    private static TradeSnapshot smbTakePending(Object trade) {
        ArrayList<TradeSnapshot> pending = PENDING.get();
        for (int index = 0; index < pending.size(); index++) {
            if (pending.get(index).trade() == trade) {
                return pending.remove(index);
            }
        }
        return null;
    }

    private static void smbDiscardPending() {
        ArrayList<TradeSnapshot> stale = new ArrayList<>(PENDING.get());
        PENDING.get().clear();
        for (TradeSnapshot snapshot : stale) {
            smbUnbind(snapshot.trade());
            ManagerServerInventoryObserver.smbRecordDropped(
                    snapshot.eventBudget());
        }
    }

    private static List<Object> smbCopy(Object raw) {
        List<?> list = smbList(raw);
        if (list == null) {
            return List.of();
        }
        synchronized (list) {
            return new ArrayList<>(list);
        }
    }

    private static boolean smbContainsIdentity(List<?> list, Object expected) {
        if (list == null) {
            return false;
        }
        synchronized (list) {
            for (Object candidate : list) {
                if (candidate == expected) {
                    return true;
                }
            }
        }
        return false;
    }

    private static TradeSnapshot smbSnapshotTrade(Object manager,
            Object trade) {
        if (trade == null || !smbContainsTrade(manager, trade)) {
            return null;
        }
        Object playerA = ManagerServerInventoryObserver.smbObjectField(
                trade, "playerA");
        Object playerB = ManagerServerInventoryObserver.smbObjectField(
                trade, "playerB");
        Object inventoryA = ManagerServerInventoryObserver.smbInvoke(
                playerA, "getInventory");
        Object inventoryB = ManagerServerInventoryObserver.smbInvoke(
                playerB, "getInventory");
        ItemListSnapshot offeredA = smbItems(
                ManagerServerInventoryObserver.smbObjectField(
                        trade, "playerAItems"), inventoryA, inventoryB,
                "a_to_b");
        ItemListSnapshot offeredB = smbItems(
                ManagerServerInventoryObserver.smbObjectField(
                        trade, "playerBItems"), inventoryB, inventoryA,
                "b_to_a");
        ArrayList<ItemDraft> drafts = new ArrayList<>(
                offeredA.items().size() + offeredB.items().size());
        drafts.addAll(offeredA.items());
        drafts.addAll(offeredB.items());
        IdentityHashMap<Object, Integer> occurrences = new IdentityHashMap<>();
        for (ItemDraft draft : drafts) {
            occurrences.put(draft.item(),
                    occurrences.getOrDefault(draft.item(), 0) + 1);
        }
        ArrayList<ItemSnapshot> items = new ArrayList<>(drafts.size());
        for (ItemDraft draft : drafts) {
            items.add(new ItemSnapshot(draft.item(), draft.source(),
                    draft.destination(), draft.itemType(), draft.itemId(),
                    draft.direction(), draft.sourceBefore(),
                    draft.destinationBefore(), occurrences.get(draft.item())));
        }
        long omitted = Math.max(0, offeredA.count() - offeredA.items().size())
                + Math.max(0, offeredB.count() - offeredB.items().size());
        if (omitted > 0) {
            ManagerServerInventoryObserver.smbRecordDropped(omitted);
        }
        return new TradeSnapshot(trade,
                ManagerServerInventoryObserver.smbPlayerName(playerA),
                ManagerServerInventoryObserver.smbPlayerName(playerB),
                List.copyOf(items), offeredA.count(), offeredB.count(),
                offeredA.truncated() || offeredB.truncated(),
                smbEnsureCorrelation(trade));
    }

    private static ItemListSnapshot smbItems(Object rawItems, Object source,
            Object destination, String direction) {
        List<?> items = smbList(rawItems);
        if (items == null) {
            return new ItemListSnapshot(List.of(), 0, true);
        }
        ArrayList<ItemDraft> snapshots = new ArrayList<>();
        int count;
        synchronized (items) {
            count = items.size();
            int limit = Math.min(count, MAX_ITEMS_PER_SIDE);
            for (int index = 0; index < limit; index++) {
                Object item = items.get(index);
                snapshots.add(new ItemDraft(item, source, destination,
                        ManagerServerInventoryObserver.smbItemType(item),
                        ManagerServerInventoryObserver.smbItemId(item, -1),
                        direction, smbContainsItem(source, item),
                        smbContainsItem(destination, item)));
            }
        }
        return new ItemListSnapshot(List.copyOf(snapshots), count,
                count > MAX_ITEMS_PER_SIDE);
    }

    private static void smbEmitTrade(TradeSnapshot trade) {
        int moved = 0;
        int retained = 0;
        int ambiguous = 0;
        int unresolved = 0;
        for (ItemSnapshot item : trade.items()) {
            ItemState state = smbItemState(item);
            if (state == ItemState.MOVED) {
                moved++;
            } else if (state == ItemState.RETAINED) {
                retained++;
            } else if (state == ItemState.UNRESOLVED) {
                unresolved++;
            } else {
                ambiguous++;
            }
            smbEmitItem(trade, item, state);
        }
        String phase;
        String outcome;
        String quality;
        String detail;
        int total = trade.itemCountA() + trade.itemCountB();
        if (trade.truncated() || unresolved > 0) {
            phase = "terminal";
            outcome = "incomplete";
            quality = "incomplete";
            detail = trade.truncated()
                    ? "snapshot_truncated" : "snapshot_unresolved";
        } else if (total == 0) {
            phase = "completed";
            outcome = "no_items";
            quality = "postcondition";
            detail = "empty_trade";
        } else if (moved == total && ambiguous == 0) {
            phase = "completed";
            outcome = "postcondition_true";
            quality = "postcondition";
            detail = "all_moved";
        } else if (retained == total && ambiguous == 0) {
            phase = "terminal";
            outcome = "not_applied";
            quality = "postcondition";
            detail = "none_moved";
        } else {
            phase = "terminal";
            outcome = "postcondition_ambiguous";
            quality = "postcondition_ambiguous";
            detail = "mixed_state";
        }
        ManagerServerInventoryObserver.smbEnqueueFinalization(
                "trade_finalization", phase, trade.playerA(), trade.playerB(),
                "", "", "", "", detail, outcome, quality,
                trade.correlation().value(),
                Integer.toString(trade.itemCountA()),
                Integer.toString(trade.itemCountB()),
                trade.correlation().quality());
    }

    private static void smbEmitItem(TradeSnapshot trade, ItemSnapshot item,
            ItemState state) {
        String actor = item.direction().equals("a_to_b")
                ? trade.playerA() : trade.playerB();
        String counterparty = item.direction().equals("a_to_b")
                ? trade.playerB() : trade.playerA();
        String phase = state == ItemState.MOVED ? "completed" : "terminal";
        String outcome = switch (state) {
            case MOVED -> "postcondition_true";
            case RETAINED -> "not_applied";
            case DUPLICATED -> "duplicated";
            case MISSING -> "missing";
            case PRECONDITION_INVALID -> "precondition_invalid";
            case UNRESOLVED -> "incomplete";
        };
        String quality = switch (state) {
            case MOVED, RETAINED -> "postcondition";
            case DUPLICATED, MISSING, PRECONDITION_INVALID ->
                "postcondition_ambiguous";
            case UNRESOLVED -> "incomplete";
        };
        ManagerServerInventoryObserver.smbEnqueueFinalization(
                "trade_item_transfer", phase, actor, counterparty,
                item.itemType(), Integer.toString(item.itemId()),
                "PlayerInventory", "PlayerInventory", item.direction(),
                outcome, quality, trade.correlation().value(), "", "",
                trade.correlation().quality());
    }

    private static ItemState smbItemState(ItemSnapshot item) {
        if (item.offerOccurrences() != 1) {
            return ItemState.DUPLICATED;
        }
        if (item.sourceBefore() == null || item.destinationBefore() == null) {
            return ItemState.UNRESOLVED;
        }
        if (!item.sourceBefore() || item.destinationBefore()) {
            return ItemState.PRECONDITION_INVALID;
        }
        Boolean sourceHas = smbContainsItem(item.source(), item.item());
        Boolean destinationHas = smbContainsItem(
                item.destination(), item.item());
        if (sourceHas == null || destinationHas == null) {
            return ItemState.UNRESOLVED;
        }
        if (!sourceHas && destinationHas) {
            return ItemState.MOVED;
        }
        if (sourceHas && !destinationHas) {
            return ItemState.RETAINED;
        }
        return sourceHas ? ItemState.DUPLICATED : ItemState.MISSING;
    }

    private static Boolean smbContainsItem(Object inventory, Object item) {
        List<?> items = smbList(ManagerServerInventoryObserver.smbInvoke(
                inventory, "getItems"));
        if (items == null || item == null) {
            return null;
        }
        synchronized (items) {
            for (Object candidate : items) {
                if (candidate == item) {
                    return true;
                }
            }
        }
        return false;
    }

    private static boolean smbTradeHasPlayer(Object trade, Object player) {
        return player != null && (ManagerServerInventoryObserver.smbObjectField(
                trade, "playerA") == player
                || ManagerServerInventoryObserver.smbObjectField(
                        trade, "playerB") == player);
    }

    private static boolean smbContainsTrade(Object manager, Object expected) {
        List<?> finalising = smbList(ManagerServerInventoryObserver
                .smbObjectField(manager, "finalisingTradings"));
        if (finalising == null) {
            return false;
        }
        synchronized (finalising) {
            for (Object trade : finalising) {
                if (trade == expected) {
                    return true;
                }
            }
        }
        return false;
    }

    private static Correlation smbEnsureCorrelation(Object trade) {
        synchronized (LOCK) {
            Correlation current = CORRELATIONS.get(trade);
            if (current != null) {
                return current;
            }
            Correlation generated = new Correlation(
                    ManagerServerInventoryObserver
                            .smbNewFinalizationCorrelation(), "generated");
            smbBindLocked(trade, generated);
            return generated;
        }
    }

    private static void smbBind(Object trade, Correlation correlation) {
        synchronized (LOCK) {
            if (!CORRELATIONS.containsKey(trade)) {
                smbBindLocked(trade, correlation);
            }
        }
    }

    private static void smbBindLocked(Object trade, Correlation correlation) {
        while (CORRELATIONS.size() >= MAX_CORRELATIONS
                && !CORRELATION_ORDER.isEmpty()) {
            Object oldest = CORRELATION_ORDER.removeFirst();
            if (CORRELATIONS.remove(oldest) != null) {
                ManagerServerInventoryObserver.smbRecordDropped(1);
            }
        }
        CORRELATIONS.put(trade, correlation);
        CORRELATION_ORDER.addLast(trade);
    }

    private static void smbUnbind(Object trade) {
        synchronized (LOCK) {
            CORRELATIONS.remove(trade);
            Iterator<Object> iterator = CORRELATION_ORDER.iterator();
            while (iterator.hasNext()) {
                if (iterator.next() == trade) {
                    iterator.remove();
                    break;
                }
            }
        }
    }

    private static List<?> smbList(Object value) {
        return value instanceof List<?> list ? list : null;
    }

    private enum ItemState {
        MOVED, RETAINED, DUPLICATED, MISSING, PRECONDITION_INVALID, UNRESOLVED
    }

    private record Correlation(String value, String quality) {
    }

    private record ItemDraft(Object item, Object source, Object destination,
            String itemType, int itemId, String direction,
            Boolean sourceBefore, Boolean destinationBefore) {
    }

    private record ItemSnapshot(Object item, Object source, Object destination,
            String itemType, int itemId, String direction,
            Boolean sourceBefore, Boolean destinationBefore,
            int offerOccurrences) {
    }

    private record ItemListSnapshot(List<ItemDraft> items, int count,
            boolean truncated) {
    }

    private record TradeSnapshot(Object trade, String playerA, String playerB,
            List<ItemSnapshot> items, int itemCountA, int itemCountB,
            boolean truncated, Correlation correlation) {
        int eventBudget() {
            return items.size() + 1;
        }
    }
}
