package com.simbaproduz.manager.runtime.stats;

import java.util.HashMap;
import java.util.Map;
import java.util.function.IntSupplier;

import se.krka.kahlua.vm.KahluaTable;
import zombie.Lua.LuaManager;
import zombie.Lua.LuaManager.GlobalObject;
import zombie.core.Color;
import zombie.ui.Clock;





















public final class SmbClockHook {

    





    private static volatile SmbClockPage page;

    




    private static volatile SmbClockSnapshot snapshot;

    private SmbClockHook() {
    }

    









    public static boolean smbRenderDisplay(Clock clock, boolean ghost,
            Color colour) {
        
        
        
        
        if (!ghost && colour != null) {
            faceColour = colour;
        }
        SmbClockPage current = page;
        
        
        
        
        
        
        
        
        
        if (!ghost && current == null) {
            smbFpsDraw(clock);
        }
        SmbClockSnapshot values = snapshot;
        if (current == null || values == null || clock == null) {
            return false;
        }
        try {
            return current.render(clock, ghost, colour, values);
        } catch (Throwable failure) {
            
            
            
            
            smbClearStats();
            return false;
        }
    }

    




    public static boolean smbMouseGate(Clock clock, double x, double y) {
        SmbClockPage current = page;
        if (current == null || clock == null) {
            return false;
        }
        try {
            return current.onClick(clock, x, y);
        } catch (Throwable failure) {
            smbClearStats();
            return false;
        }
    }

    







    public static void smbClearStats() {
        page = null;
    }

    
    public static boolean smbIsActive() {
        return page != null;
    }

    







    private static final long SPLASH_MS = 1000L;

    private static volatile long shownAt;

    
    public static void smbSetPage(SmbClockPage next) {
        page = next;
        shownAt = System.currentTimeMillis();
    }

    
    static boolean smbAnnouncing() {
        return System.currentTimeMillis() - shownAt < SPLASH_MS;
    }

    
    public static void smbPublish(SmbClockSnapshot values) {
        snapshot = values;
    }

    

















    public static void smbTimeDigits(int[] digits) {
        if (digits == null || digits.length < 4) {
            return;
        }
        try {
            float time = zombie.GameTime.getInstance().getTimeOfDay();
            if (zombie.network.GameClient.client
                    && zombie.network.GameClient.fastForward) {
                time = zombie.GameTime.getInstance().serverTimeOfDay;
            }
            digits[3] = smbMinuteUnits(time);
        } catch (Throwable failure) {
            
            
            digits[3] = 0;
        }
    }

    










    static int smbMinuteUnits(float time) {
        float fracao = time - (int) time;
        if (fracao < 0.0f) {
            fracao += 1.0f;
        }
        int minutos = (int) (fracao * 60.0f);
        if (minutos > 59) {
            minutos = 59;
        }
        return minutos % 10;
    }

    











    private static volatile Map<String, String> words = Map.of();

    
    public static void smbPublishWords(String blob) {
        if (blob == null || blob.isEmpty()) {
            return;
        }
        Map<String, String> novo = new HashMap<>();
        for (String linha : blob.split("\n")) {
            int corte = linha.indexOf('=');
            if (corte <= 0) {
                continue;
            }
            String chave = linha.substring(0, corte).trim();
            String texto = linha.substring(corte + 1).trim();
            if (!chave.isEmpty() && !texto.isEmpty()) {
                novo.put(chave, texto);
            }
        }
        words = Map.copyOf(novo);
    }

    






    static String smbWord(String key, String fallback) {
        String texto = words.get(key);
        return texto != null && !texto.isEmpty() ? texto : fallback;
    }

    
    private static volatile long cicloAt;
    private static volatile String cicloUltimo = "";

    
    
    
    
    
    
    
    
    
    
    
    
    private static final long JANELA_PADRAO = 2500L;

    
    
    
    
    private static final long JANELA_MIN = 1000L;
    private static final long JANELA_MAX = 4000L;

    
    private static volatile long cicloJanela = JANELA_PADRAO;

    











    static int smbCicloIndice(String chave, int total) {
        if (total <= 0) {
            return 0;
        }
        long agora = System.currentTimeMillis();
        
        
        
        
        
        
        
        
        
        
        
        
        if (chave != null && !chave.equals(cicloUltimo)) {
            
            
            if (cicloAt != 0L) {
                cicloJanela = agora - cicloAt;
            }
            cicloUltimo = chave;
            cicloAt = agora;
            return 0;
        }
        if (cicloAt == 0L) {
            cicloAt = agora;
        }
        
        
        
        
        
        
        
        
        
        long janela = Math.max(JANELA_MIN, Math.min(JANELA_MAX, cicloJanela));
        long passo = Math.max(1L, janela / total);
        long indice = (agora - cicloAt) / passo;
        return indice >= total ? 0 : (int) indice;
    }

    
    private static volatile Color faceColour;

    













    public static void smbFpsDraw(Clock clock) {
        Color colour = faceColour;
        if (clock == null || colour == null) {
            return;
        }
        try {
            SmbClockCanvas canvas = new SmbClockCanvas(clock, colour);
            if (!canvas.isLarge()) {
                return;
            }
            int valor = smbFps();
            if (valor > 0) {
                canvas.tinyRight(SmbClockCanvas.BOTTOM_CELLS - 1, valor, 3);
            }
        } catch (Throwable failure) {
        }
    }

    private static final GlobalObject VANILLA_GLOBALS = new GlobalObject();
    private static final IntSupplier VANILLA_FPS = () -> VANILLA_GLOBALS.getAverageFSP().intValue();
    private static long fpsSecond = Long.MIN_VALUE;
    private static int fps;

    public static int smbFps() {
        return smbFps(smbOverlayFps(LuaManager.env), GlobalObject.getTimestamp(), VANILLA_FPS);
    }

    private static Number smbOverlayFps(KahluaTable env) {
        if (env != null && env.rawget("SMBManager") instanceof KahluaTable manager
                && manager.rawget("Stats") instanceof KahluaTable stats
                && stats.rawget("overlayFPSDrawn") instanceof Number displayed) {
            return displayed;
        }
        return null;
    }

    private static int smbFps(Number displayed, long second, IntSupplier readFps) {
        if (displayed != null) {
            return displayed.intValue();
        }
        return smbFps(second, readFps);
    }

    private static int smbFps(long second, IntSupplier readFps) {
        if (fpsSecond != second) {
            fps = readFps.getAsInt();
            fpsSecond = second;
        }
        return fps;
    }
}
