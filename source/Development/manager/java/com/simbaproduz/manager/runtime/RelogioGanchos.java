package com.simbaproduz.manager.runtime;

import com.simbaproduz.manager.runtime.stats.SmbClockHook;
import zombie.core.Color;
import zombie.ui.Clock;

public final class RelogioGanchos {
    private static boolean cliquePulado;

    private RelogioGanchos() {
    }

    public static boolean desenhar(Clock relogio, boolean fantasma, Color cor) {
        if (!ManagerEntrada.relogioAtivo()) {
            return false;
        }
        try {
            ManagerEntrada.contarQuadro();
            if (ManagerEntrada.alarmeTocando(relogio)) {
                SmbClockHook.smbClearStats();
                return false;
            }
            return SmbClockHook.smbRenderDisplay(relogio, fantasma, cor);
        } catch (Throwable erro) {
            ManagerEntrada.falhou(erro);
            return false;
        }
    }

    public static boolean clicar(Clock relogio, double x, double y) {
        cliquePulado = false;
        if (!ManagerEntrada.relogioAtivo()) {
            return false;
        }
        try {
            ManagerEntrada.contarClique();
            if (ManagerEntrada.alarmeTocando(relogio)) {
                SmbClockHook.smbClearStats();
                return false;
            }
            cliquePulado = SmbClockHook.smbMouseGate(relogio, x, y);
            return cliquePulado;
        } catch (Throwable erro) {
            ManagerEntrada.falhou(erro);
            return false;
        }
    }

    public static Boolean resultadoDoClique(Boolean original) {
        if (!cliquePulado) {
            return original;
        }
        cliquePulado = false;
        return Boolean.TRUE;
    }

    public static void ler(int[] valores) {
        if (!ManagerEntrada.relogioAtivo()) {
            return;
        }
        try {
            ManagerEntrada.contarDigitos();
            SmbClockHook.smbTimeDigits(valores);
        } catch (Throwable erro) {
            ManagerEntrada.falhou(erro);
        }
    }
}
