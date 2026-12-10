package com.simbaproduz.managerserver.runtime;

import java.sql.SQLException;
import java.util.ArrayList;
import java.util.Locale;
import zombie.characters.IsoPlayer;
import zombie.characters.Role;
import zombie.characters.Roles;
import zombie.network.DBBannedIP;
import zombie.network.DBBannedSteamID;
import zombie.network.GameServer;
import zombie.network.ServerWorldDatabase;

final class ManagerServerModerationOutcome {
    static final long TIMEOUT_MS = 10000L;

    private ManagerServerModerationOutcome() {
    }

    static Probe smbCapture(String action, String rawTarget,
            String expected, long now) {
        String normalizedAction = smbText(action);
        String normalizedTarget = smbText(rawTarget);
        String normalizedExpected = smbText(expected);
        if (normalizedAction.isEmpty() || normalizedTarget.isEmpty()) {
            return null;
        }
        Snapshot before = smbRead(normalizedAction, normalizedTarget,
                normalizedExpected);
        return new Probe(normalizedAction, normalizedTarget,
                normalizedExpected, now + TIMEOUT_MS, before);
    }

    static String smbEvaluate(Probe probe, long now) {
        if (probe == null) {
            return null;
        }
        Snapshot current = smbRead(probe.action, probe.rawTarget,
                probe.expected);
        if (probe.returned && probe.before.available
                && !probe.before.desired && current.available
                && current.desired) {
            return "completed";
        }
        if (now >= probe.deadline) {
            return "unknown";
        }
        return null;
    }

    static String smbEvaluateSnapshots(boolean returned, boolean beforeAvailable,
            boolean beforeDesired, boolean afterAvailable,
            boolean afterDesired, boolean timedOut) {
        if (returned && beforeAvailable && !beforeDesired
                && afterAvailable && afterDesired) {
            return "completed";
        }
        return timedOut ? "unknown" : null;
    }

    private static Snapshot smbRead(String action, String rawTarget,
            String expected) {
        try {
            return switch (action) {
                case "kick_user" -> smbKick(rawTarget);
                case "ban_user" -> smbUserBan(rawTarget, true);
                case "unban_user" -> smbUserBan(rawTarget, false);
                case "ban_ip" -> smbIpBan(rawTarget, true);
                case "unban_ip" -> smbIpBan(rawTarget, false);
                case "ban_steamid" -> smbSteamBan(rawTarget, true);
                case "unban_steamid" -> smbSteamBan(rawTarget, false);
                case "set_access_level" -> smbRole(rawTarget, expected);
                default -> new Snapshot(false, false);
            };
        } catch (RuntimeException | LinkageError | SQLException failure) {
            return new Snapshot(false, false);
        }
    }

    private static Snapshot smbKick(String username) {
        IsoPlayer player = GameServer.getPlayerByUserName(username);
        return new Snapshot(true, player == null);
    }

    private static Snapshot smbUserBan(String username, boolean desired)
            throws SQLException {
        ServerWorldDatabase database = ServerWorldDatabase.instance;
        if (database == null) {
            return new Snapshot(false, false);
        }
        Role observed = database.getUserRoleNameByUsername(username);
        Role expected = desired ? Roles.getDefaultForBanned()
                : Roles.getDefaultForUser();
        if (observed == null || expected == null) {
            return new Snapshot(false, false);
        }
        return new Snapshot(true, observed.getId() == expected.getId());
    }

    private static Snapshot smbIpBan(String target, boolean desired)
            throws SQLException {
        ServerWorldDatabase database = ServerWorldDatabase.instance;
        if (database == null) {
            return new Snapshot(false, false);
        }
        ArrayList<DBBannedIP> rows = database.getBannedIPs();
        boolean present = false;
        for (DBBannedIP row : rows) {
            if (row != null && (target.equals(row.getIp())
                    || target.equals(row.getUsername()))) {
                present = true;
                break;
            }
        }
        return new Snapshot(true, desired == present);
    }

    private static Snapshot smbSteamBan(String steamId, boolean desired)
            throws SQLException {
        ServerWorldDatabase database = ServerWorldDatabase.instance;
        if (database == null) {
            return new Snapshot(false, false);
        }
        ArrayList<DBBannedSteamID> rows = database.getBannedSteamIDs();
        boolean present = false;
        for (DBBannedSteamID row : rows) {
            if (row != null && steamId.equals(row.getSteamID())) {
                present = true;
                break;
            }
        }
        return new Snapshot(true, desired == present);
    }

    private static Snapshot smbRole(String username, String roleName)
            throws SQLException {
        ServerWorldDatabase database = ServerWorldDatabase.instance;
        if (database == null) {
            return new Snapshot(false, false);
        }
        Role expected = smbExpectedRole(roleName);
        Role observed = database.getUserRoleNameByUsername(username);
        if (expected == null || observed == null) {
            return new Snapshot(false, false);
        }
        return new Snapshot(true, expected.getId() == observed.getId());
    }

    private static Role smbExpectedRole(String roleName) {
        String value = smbText(roleName).toLowerCase(Locale.ROOT);
        if (value.isEmpty() || value.equals("none")) {
            return Roles.getDefaultForUser();
        }
        return Roles.getRole(value);
    }

    private static String smbText(String value) {
        if (value == null) {
            return "";
        }
        String text = value.trim();
        return text.length() <= 128 ? text : text.substring(0, 128);
    }

    static final class Probe {
        private final String action;
        private final String rawTarget;
        private final String expected;
        private final long deadline;
        private final Snapshot before;
        private boolean returned;

        private Probe(String action, String rawTarget, String expected,
                long deadline, Snapshot before) {
            this.action = action;
            this.rawTarget = rawTarget;
            this.expected = expected;
            this.deadline = deadline;
            this.before = before;
        }

        void smbMarkReturned() {
            returned = true;
        }
    }

    private record Snapshot(boolean available, boolean desired) {
    }
}
