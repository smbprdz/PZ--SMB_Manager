package com.simbaproduz.manager.runtime;

import java.io.IOException;
import java.io.InputStream;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.security.MessageDigest;
import java.util.HexFormat;
import java.util.Set;
import java.util.TimeZone;
import se.krka.kahlua.integration.annotations.LuaMethod;
import zombie.core.Color;
import zombie.network.GameServer;

public final class ManagerEntrada {
    private static final String MODULE_ID = "com.simbaproduz.manager";
    private static final String CLOCK_NOME = "zombie.ui.Clock";
    private static final String CLOCK_RECURSO = "zombie/ui/Clock.class";
    private static final Set<String> CLOCK_AUDITADOS = Set.of(
            "FCEE2809D09CC4B5F8C66B0AC855247441F4F6D4E6DC98D861D3DC042439CEC9",
            "8596A2004C2C5B8965ED15EAA4C08EC318DD44E2623DC095D5635ADE8CB642A0");
    private static boolean iniciada;
    private static volatile boolean ativo;
    private static volatile boolean relogioPronto;
    private static volatile String motivo = "nao_iniciada";
    private static volatile String relogio = "nao_iniciado";
    private static volatile Field alarme;
    private static volatile long quadros;
    private static volatile long cliques;
    private static volatile long digitos;
    private static volatile long falhas;
    private static Boolean ultimoPedido;

    private ManagerEntrada() {
    }

    static synchronized void iniciar() {
        if (iniciada) {
            return;
        }
        iniciada = true;
        try {
            iniciarAgora();
        } catch (Throwable erro) {
            motivo = "entrada_" + erro.getClass().getSimpleName();
            avisar("parou na entrada: " + erro);
        }
    }

    private static void iniciarAgora() {
        if (GameServer.server) {
            motivo = "servidor";
            avisar("servidor: o SMB Manager e do cliente, nada a fazer");
            return;
        }
        ativo = true;
        motivo = "ativo";
        avisar("manager.module.activated moduleId=" + MODULE_ID);
        conferirRelogio();
    }

    private static void conferirRelogio() {
        Class<?> classe;
        try {
            classe = Class.forName(CLOCK_NOME, false, GameServer.class.getClassLoader());
        } catch (ClassNotFoundException | LinkageError erro) {
            recusarRelogio("Clock ausente nesta build");
            return;
        }
        String impressao = impressao(classe);
        if (impressao == null || !CLOCK_AUDITADOS.contains(impressao)) {
            recusarRelogio("hash da classe fora dos auditados");
            return;
        }
        try {
            Method[] metodos = {
                classe.getDeclaredMethod("renderDisplay", boolean.class, Color.class),
                classe.getDeclaredMethod("onMouseDown", double.class, double.class),
                classe.getDeclaredMethod("timeDigits")};
            if (metodos[0].getReturnType() != void.class || metodos[1].getReturnType() != Boolean.class
                    || metodos[2].getReturnType() != int[].class) {
                recusarRelogio("retorno inesperado nos metodos do Clock");
                return;
            }
            Field campo = classe.getDeclaredField("isAlarmRinging");
            if (campo.getType() != boolean.class) {
                recusarRelogio("campo do alarme inesperado");
                return;
            }
            campo.setAccessible(true);
            alarme = campo;
        } catch (ReflectiveOperationException | RuntimeException erro) {
            recusarRelogio("metodo ou campo do Clock ausente (" + erro.getClass().getSimpleName() + ")");
            return;
        }
        relogioPronto = true;
        relogio = "pronto";
        avisar("relogio das estatisticas pronto (Clock conferido, patches do ZombieBuddy)");
    }

    private static String impressao(Class<?> classe) {
        try (InputStream entrada = classe.getClassLoader().getResourceAsStream(CLOCK_RECURSO)) {
            if (entrada == null) {
                return null;
            }
            return HexFormat.of().withUpperCase().formatHex(
                    MessageDigest.getInstance("SHA-256").digest(entrada.readAllBytes()));
        } catch (IOException | java.security.NoSuchAlgorithmException | RuntimeException erro) {
            return null;
        }
    }

    private static void recusarRelogio(String razao) {
        relogio = "recusado: " + razao;
        avisar("manager.clock.patch.declined reason=" + razao);
    }

    static boolean relogioAtivo() {
        return relogioPronto;
    }

    static boolean alarmeTocando(Object clock) {
        Field campo = alarme;
        try {
            return campo != null && campo.getBoolean(clock);
        } catch (IllegalAccessException | RuntimeException erro) {
            return false;
        }
    }

    static void contarQuadro() {
        quadros++;
    }

    static void contarClique() {
        cliques++;
    }

    static void contarDigitos() {
        digitos++;
    }

    static void falhou(Throwable erro) {
        if (falhas++ == 0) {
            avisar("manager.clock.hook.failed " + erro);
        }
    }

    private static void avisar(String texto) {
        System.out.println("[SMB Manager] " + texto);
    }

    @LuaMethod(name = "smbManagerLigar", global = true)
    public static boolean smbManagerLigar(boolean ligado, String origem) {
        synchronized (ManagerEntrada.class) {
            if (!ativo) {
                return false;
            }
            ManagerLuaBridge.setEnabled(ligado);
            if (ultimoPedido == null || ultimoPedido != ligado) {
                avisar("manager.module.gate moduleId=" + MODULE_ID + " enabled=" + ligado + " source="
                        + (origem == null ? "unknown" : origem));
            }
            ultimoPedido = ligado;
            return ManagerLuaBridge.isEnabled() == ligado;
        }
    }

    @LuaMethod(name = "smbManagerLocalUtcOffsetMs", global = true)
    public static double smbManagerLocalUtcOffsetMs(double epochMs) {
        long momento = Double.isNaN(epochMs) || Double.isInfinite(epochMs)
                ? System.currentTimeMillis()
                : (long) epochMs;
        return TimeZone.getDefault().getOffset(momento);
    }

    @LuaMethod(name = "smbManagerEntradaEstado", global = true)
    public static String smbManagerEntradaEstado() {
        return "carregador=ZombieBuddy;ativo=" + ativo + ";motivo=" + motivo + ";ligado="
                + ManagerLuaBridge.isEnabled() + ";relogio=" + relogio + ";quadros=" + quadros
                + ";cliques=" + cliques + ";digitos=" + digitos + ";falhas=" + falhas;
    }
}
