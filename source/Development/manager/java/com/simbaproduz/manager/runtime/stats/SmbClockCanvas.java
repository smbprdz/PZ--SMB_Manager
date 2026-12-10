package com.simbaproduz.manager.runtime.stats;

import java.text.Normalizer;
import java.util.Locale;
import zombie.core.Color;
import zombie.core.textures.Texture;
import zombie.ui.Clock;















final class SmbClockCanvas {

    private static final String ASSETS = "media/ui/ClockAssets/";
    private static final String OURS = "media/ui/SMBStatsClock/";
    private static final int ORIGIN = 3;

    
    private static final int[] LARGE_TOP = {18, 34, 20};
    private static final int[] LARGE_BOTTOM = {9, 17, 10};
    
    private static final int[] SMALL_TOP = {9, 17, 10};
    private static final int[] SMALL_BOTTOM = {4, 7, 5};

    
    
    
    
    
    
    static final int TOP_CELLS = 7;
    static final int BOTTOM_CELLS = 15;

    private final Clock clock;
    private final Color colour;
    private final boolean large;

    SmbClockCanvas(Clock clock, Color colour) {
        this.clock = clock;
        this.colour = colour;
        
        
        
        
        this.large = clock.getWidth().doubleValue() >= 120.0;
    }

    private String sizeWord(boolean topLine) {
        if (large) {
            return topLine ? "Large" : "Medium";
        }
        return topLine ? "Medium" : "Small";
    }

    private int[] metrics(boolean topLine) {
        if (large) {
            return topLine ? LARGE_TOP : LARGE_BOTTOM;
        }
        return topLine ? SMALL_TOP : SMALL_BOTTOM;
    }

    












    private static final int TOP_LABEL_PAD = 4;

    
    private int letterHeight(boolean topLine) {
        return large ? 8 : 4;
    }

    private int lineY(boolean topLine) {
        if (topLine) {
            return ORIGIN;
        }
        
        
        return ORIGIN + metrics(true)[1] + ORIGIN;
    }

    











    void number(boolean topLine, int cell, int width, long value) {
        int[] m = metrics(topLine);
        long limit = 1L;
        for (int i = 0; i < width; i++) {
            limit *= 10L;
        }
        long shown = Math.max(0L, Math.min(value, limit - 1L));
        int x = ORIGIN + cell * m[2];
        int y = lineY(topLine);
        for (int i = width - 1; i >= 0; i--) {
            int digit = (int) (shown % 10L);
            shown /= 10L;
            glyph("ClockDigits" + sizeWord(topLine) + digit,
                    x + i * m[2], y);
        }
    }

    








    void decimal(boolean topLine, int cell, int whole, long tenths) {
        int[] m = metrics(topLine);
        if (large && topLine) {
            
            
            number(topLine, cell, whole, tenths / 10);
            return;
        }
        number(topLine, cell, whole, tenths / 10);
        int x = ORIGIN + (cell + whole) * m[2];
        int y = lineY(topLine);
        Texture dot = glyph("ClockDigits" + sizeWord(topLine) + "Dot", x, y);
        int step = dot == null ? 2 : dot.getWidth() + 1;
        glyph("ClockDigits" + sizeWord(topLine) + (int) (tenths % 10),
                x + step, y);
    }

    
















    void signed(boolean topLine, int cell, int width, long value) {
        String size = sizeWord(topLine);
        if (value >= 0 || "Large".equals(size)) {
            number(topLine, cell, width, Math.abs(value));
            return;
        }
        int[] m = metrics(topLine);
        glyph("ClockDigits" + size + "Minus", ORIGIN + cell * m[2],
                lineY(topLine));
        number(topLine, cell + 1, width - 1, -value);
    }

    
    boolean isLarge() {
        return large;
    }

    















    void tinyRight(int lastCell, long value, int maxDigits) {
        long total = Math.max(0L, value);
        int digitos = 1;
        for (long resto = total / 10L; resto > 0L && digitos < maxDigits;
                resto /= 10L) {
            digitos++;
        }
        Texture amostra = Texture.getSharedTexture(ASSETS + "ClockDigits"
                + "Small0.png");
        if (amostra == null) {
            return;
        }
        int passo = amostra.getWidth() + 1;
        int[] m = metrics(false);
        int campo = digitos * m[2] - 1;
        int pequeno = digitos * passo - 1;
        int x = ORIGIN + (lastCell - digitos + 1) * m[2] + (campo - pequeno) / 2;
        int y = lineY(false) + (m[1] - amostra.getHeight()) / 2;
        long shown = total;
        for (int i = digitos - 1; i >= 0; i--) {
            glyph("ClockDigitsSmall" + (int) (shown % 10L), x + i * passo, y);
            shown /= 10L;
        }
    }

    
    void ghostNumber(boolean topLine, int cell, int width) {
        int[] m = metrics(topLine);
        int x = ORIGIN + cell * m[2];
        int y = lineY(topLine);
        for (int i = 0; i < width; i++) {
            glyph("ClockDigits" + sizeWord(topLine) + "8", x + i * m[2], y);
        }
    }

    













    static String clockText(String text) {
        if (text == null) {
            return "";
        }
        return Normalizer.normalize(text, Normalizer.Form.NFD)
                .replaceAll("\\p{M}", "").toUpperCase(Locale.ROOT);
    }

    void label(boolean topLine, int cell, String text) {
        text = clockText(text);
        int[] m = metrics(topLine);
        int x = ORIGIN + cell * m[2] + (topLine ? TOP_LABEL_PAD : 0);
        
        
        
        
        
        int y = lineY(topLine) + m[1] - letterHeight(topLine);
        for (int i = 0; i < text.length(); i++) {
            char c = text.charAt(i);
            if (c == ' ') {
                x += large ? 3 : 2;
                continue;
            }
            
            
            
            
            
            
            
            
            
            
            
            Texture t = glyph(OURS + "SMBClockLetters"
                    + (large ? "Large" : "Medium") + c, x, y);
            x += (t == null ? 0 : t.getWidth()) + 1;
        }
    }

    















    void labelFit(boolean topLine, int cell, String text, int untilCell) {
        text = clockText(text);
        int[] m = metrics(topLine);
        int x = ORIGIN + cell * m[2];
        
        
        int limit = ORIGIN + untilCell * m[2] - (large ? 4 : 2);
        int y = lineY(topLine) + m[1] - letterHeight(topLine);
        for (int i = 0; i < text.length(); i++) {
            char c = text.charAt(i);
            if (c == ' ') {
                x += large ? 3 : 2;
                continue;
            }
            String name = OURS + "SMBClockLetters"
                    + (large ? "Large" : "Medium") + c;
            Texture t = Texture.getSharedTexture(name + ".png");
            int width = t == null ? 0 : t.getWidth();
            if (x + width > limit) {
                return;
            }
            glyph(name, x, y);
            x += width + 1;
        }
    }

    








    void splash(String name, String title) {
        title = clockText(title);
        int w = large ? 30 : 19;
        int h = large ? 29 : 15;
        int gap = large ? 8 : 4;
        
        
        
        
        
        
        int textWidth = measure(title);
        int total = w + gap + textWidth;
        int left = (clock.getWidth().intValue() - total) / 2;
        int y = (clock.getHeight().intValue() - h) / 2;
        glyph(OURS + "SMBClockIcon" + (large ? "Large" : "Medium") + "-" + name,
                left, y);
        int textX = left + w + gap;
        int textY = (clock.getHeight().intValue() - (large ? 8 : 4)) / 2;
        for (int i = 0; i < title.length(); i++) {
            char c = title.charAt(i);
            if (c == ' ') {
                textX += large ? 3 : 2;
                continue;
            }
            Texture glyph = glyph(OURS + "SMBClockLetters"
                    + (large ? "Large" : "Medium") + c, textX, textY);
            textX += (glyph == null ? 0 : glyph.getWidth()) + 1;
        }
    }

    
    private int measure(String title) {
        title = clockText(title);
        int total = 0;
        for (int i = 0; i < title.length(); i++) {
            char c = title.charAt(i);
            if (c == ' ') {
                total += large ? 3 : 2;
                continue;
            }
            Texture glyph = Texture.getSharedTexture(OURS + "SMBClockLetters"
                    + (large ? "Large" : "Medium") + c + ".png");
            total += (glyph == null ? 0 : glyph.getWidth()) + 1;
        }
        return Math.max(0, total - 1);
    }

    private Texture glyph(String name, int x, int y) {
        
        
        
        
        
        
        
        
        String path = (name.startsWith(OURS) ? name : ASSETS + name) + ".png";
        Texture texture = Texture.getSharedTexture(path);
        if (texture == null) {
            
            
            
            return null;
        }
        clock.DrawTextureCol(texture, x, y, colour);
        return texture;
    }
}
