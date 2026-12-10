package com.simbaproduz.managerserver.runtime;

import zombie.network.GameServer;
import zombie.network.ServerMap;

final class ManagerServerQuitRequest {
    private boolean requested;

    synchronized String smbRequest(boolean enabled) {
        ServerMap map = ServerMap.instance;
        boolean mainThread = Thread.currentThread() == GameServer.mainThread;
        return smbDispatch(enabled, mainThread, map == null ? null : map::QueueQuit);
    }

    synchronized String smbDispatch(boolean enabled, boolean mainThread, Runnable enqueue) {
        if (!enabled) return "error:inactive";
        if (!mainThread) return "error:server_thread_required";
        if (enqueue == null) return "error:server_map_unavailable";
        if (requested) return "ok:already_requested";
        try {
            enqueue.run();
            requested = true;
            return "ok:quit_requested";
        } catch (RuntimeException failure) {
            return "error:quit_request_failed";
        }
    }
}
