package com.simbaproduz.managerserver.runtime;

import java.lang.reflect.Field;

import zombie.network.GameServer;
import zombie.network.ServerMap;

final class ManagerServerSaveRequest {
    static final String STAMP_FIELD = "saveStartTime";

    String smbRequest(boolean enabled) {
        ServerMap map = ServerMap.instance;
        boolean mainThread = Thread.currentThread() == GameServer.mainThread;
        return smbDispatch(enabled, mainThread, map == null ? null : map::QueueSaveAll);
    }

    String smbDispatch(boolean enabled, boolean mainThread, Runnable enqueue) {
        if (!enabled) return "error:inactive";
        if (!mainThread) return "error:server_thread_required";
        if (enqueue == null) return "error:server_map_unavailable";
        try {
            enqueue.run();
            return "ok:save_queued";
        } catch (RuntimeException failure) {
            return "error:save_request_failed";
        }
    }

    String smbStamp(boolean enabled) {
        if (!enabled) return "error:inactive";
        return smbReadStamp(ServerMap.instance);
    }

    static String smbReadStamp(Object map) {
        if (map == null) return "error:server_map_unavailable";
        try {
            Field field = map.getClass().getDeclaredField(STAMP_FIELD);
            if (field.getType() != long.class) return "error:save_stamp_unavailable";
            field.setAccessible(true);
            return "ok:" + field.getLong(map);
        } catch (ReflectiveOperationException | RuntimeException failure) {
            return "error:save_stamp_unavailable";
        }
    }
}
