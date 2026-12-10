package com.simbaproduz.manager.runtime.stats;

import java.lang.reflect.Field;



















public final class SmbStatsMap {

    
    private static final int BIT_VISITED = 1;

    
    private static final int UNITS_PER_BYTE = 4;

    
    static final int SQUARE_METRES_PER_UNIT = 32 * 32;

    private SmbStatsMap() {
    }

    







    public static String smbExplored() {
        byte[] visited = smbVisitedArray();
        if (visited == null || visited.length == 0) {
            return null;
        }
        long pisadas = smbContarBytes(visited);
        long possiveis = (long) visited.length * UNITS_PER_BYTE;
        return pisadas + "/" + possiveis;
    }

    







    static long smbContarBytes(byte[] visited) {
        long pisadas = 0L;
        for (byte b : visited) {
            int valor = b & 0xFF;
            for (int i = 0; i < UNITS_PER_BYTE; i++) {
                if (((valor >> (i * 2)) & BIT_VISITED) != 0) {
                    pisadas++;
                }
            }
        }
        return pisadas;
    }

    








    private static byte[] smbVisitedArray() {
        try {
            Object mapa = zombie.worldMap.WorldMapVisited.getInstance();
            if (mapa == null) {
                return null;
            }
            Field campo = zombie.worldMap.WorldMapVisited.class
                    .getDeclaredField("visited");
            campo.setAccessible(true);
            Object valor = campo.get(mapa);
            return valor instanceof byte[] bytes ? bytes : null;
        } catch (ReflectiveOperationException | RuntimeException failure) {
            return null;
        }
    }
}
