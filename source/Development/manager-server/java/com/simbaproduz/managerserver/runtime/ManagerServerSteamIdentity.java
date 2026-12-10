package com.simbaproduz.managerserver.runtime;

import java.lang.reflect.Method;
import zombie.core.znet.SteamUtils;

final class ManagerServerSteamIdentity {

    private static final String STEAM_ID_PATTERN = "[0-9]{17}";

    private ManagerServerSteamIdentity() {
    }

    static String smbResolve(Object player) {
        if (player == null) {
            return "error:player_missing";
        }
        try {
            Method getter = smbGetter(player.getClass());
            Object raw = getter.invoke(player);
            if (!(raw instanceof Number number)) {
                return "error:steam_id_unavailable";
            }
            long value = number.longValue();
            if (value <= 0L) {
                return "error:steam_id_unavailable";
            }
            String text = SteamUtils.convertSteamIDToString(value);
            if (text == null || !text.matches(STEAM_ID_PATTERN)
                    || !SteamUtils.isValidSteamID(text)) {
                return "error:steam_id_invalid";
            }
            return "ok:" + text;
        } catch (ReflectiveOperationException | SecurityException failure) {
            return "error:steam_id_unavailable";
        }
    }

    private static Method smbGetter(Class<?> type)
            throws NoSuchMethodException {
        Method getter = type.getMethod("getSteamID");
        Class<?> result = getter.getReturnType();
        if (getter.getParameterCount() != 0
                || (result != Long.TYPE && result != Long.class)) {
            throw new NoSuchMethodException("steam_id_contract");
        }
        return getter;
    }
}
