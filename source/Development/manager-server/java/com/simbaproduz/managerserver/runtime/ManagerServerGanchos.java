package com.simbaproduz.managerserver.runtime;

import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.atomic.AtomicLong;

public final class ManagerServerGanchos {
    private static final AtomicLong BATIMENTOS = new AtomicLong();
    private static final AtomicLong MODERACAO = new AtomicLong();
    private static final AtomicLong INVENTARIO = new AtomicLong();
    private static final AtomicLong MUNDO = new AtomicLong();
    private static final AtomicLong VEICULO = new AtomicLong();
    private static final AtomicLong FALHAS = new AtomicLong();
    private static final ThreadLocal<int[]> TAMANHO_ANTES = ThreadLocal.withInitial(() -> new int[] {-1});

    private ManagerServerGanchos() {
    }

    public static long batimentos() {
        return BATIMENTOS.get();
    }

    public static String resumo() {
        return "moderacao:" + MODERACAO.get() + ",inventario:" + INVENTARIO.get() + ",mundo:" + MUNDO.get()
                + ",veiculo:" + VEICULO.get() + ",falhas:" + FALHAS.get();
    }

    private static void falhou(Throwable erro) {
        if (FALHAS.getAndIncrement() == 0) {
            System.out.println("[SMB Manager Server] gancho com falha (o jogo segue): " + erro);
        }
    }

    public static void comandoEntrar(Object comando) {
        if (!ManagerServerEntrada.moderacaoPronta()) {
            return;
        }
        try {
            MODERACAO.incrementAndGet();
            ManagerServerModerationObserver.smbCommandObjectEnter(comando);
        } catch (Throwable erro) {
            falhou(erro);
        }
    }

    public static void comandoSair(Object resultado, Object comando) {
        if (!ManagerServerEntrada.moderacaoPronta()) {
            return;
        }
        try {
            ManagerServerModerationObserver.smbCommandObjectExit(resultado, comando);
        } catch (Throwable erro) {
            falhou(erro);
        }
    }

    public static void moderacaoPacoteEntrar(Object pacote, Object conexao) {
        if (!ManagerServerEntrada.moderacaoPronta()) {
            return;
        }
        try {
            MODERACAO.incrementAndGet();
            ManagerServerModerationObserver.smbPacketEnter(pacote, conexao);
        } catch (Throwable erro) {
            falhou(erro);
        }
    }

    public static void moderacaoPacoteSair(Object pacote, Object conexao) {
        if (!ManagerServerEntrada.moderacaoPronta()) {
            return;
        }
        try {
            ManagerServerModerationObserver.smbPacketExit(pacote, conexao);
        } catch (Throwable erro) {
            falhou(erro);
        }
    }

    public static void transacaoEntrar(Object transacao, Object entrada) {
        if (!ManagerServerEntrada.inventarioPronto()) {
            return;
        }
        try {
            INVENTARIO.incrementAndGet();
            ManagerServerInventoryObserver.smbTransactionEnter(transacao, entrada);
        } catch (Throwable erro) {
            falhou(erro);
        }
    }

    public static void transacaoSair(boolean resultado, Object transacao, Object entrada) {
        if (!ManagerServerEntrada.inventarioPronto()) {
            return;
        }
        try {
            ManagerServerInventoryObserver.smbTransactionExit(resultado, transacao, entrada);
        } catch (Throwable erro) {
            falhou(erro);
        }
    }

    public static void trocaPacoteEntrar(Object pacote, Object conexao) {
        if (!ManagerServerEntrada.inventarioPronto()) {
            return;
        }
        try {
            INVENTARIO.incrementAndGet();
            ManagerServerInventoryObserver.smbTradePacketEnter(pacote, conexao);
        } catch (Throwable erro) {
            falhou(erro);
        }
    }

    public static void trocaPacoteSair(Object pacote, Object conexao) {
        if (!ManagerServerEntrada.inventarioPronto()) {
            return;
        }
        try {
            ManagerServerInventoryObserver.smbTradePacketExit(pacote, conexao);
        } catch (Throwable erro) {
            falhou(erro);
        }
    }

    public static void trocaFinalizarEntrar(Object gerente) {
        if (!ManagerServerEntrada.inventarioPronto()) {
            return;
        }
        try {
            TAMANHO_ANTES.get()[0] = ManagerServerTradeFinalizationObserver.smbFinalisingCount(gerente);
        } catch (Throwable erro) {
            TAMANHO_ANTES.get()[0] = -1;
            falhou(erro);
        }
    }

    public static void trocaFinalizarSair(Object gerente, Object jogador) {
        if (!ManagerServerEntrada.inventarioPronto()) {
            return;
        }
        try {
            int antes = TAMANHO_ANTES.get()[0];
            TAMANHO_ANTES.get()[0] = -1;
            if (antes < 0) {
                return;
            }
            Object nova = ManagerServerTradeFinalizationObserver.smbFinalisingAddedSince(gerente, antes);
            if (nova != null) {
                ManagerServerTradeFinalizationObserver.smbQueued(gerente, nova, jogador);
            }
        } catch (Throwable erro) {
            falhou(erro);
        }
    }

    public static void trocaAtualizarEntrar(Object gerente) {
        if (!ManagerServerEntrada.inventarioPronto()) {
            return;
        }
        BATIMENTOS.incrementAndGet();
        try {
            ManagerServerTradeFinalizationObserver.smbUpdateEnter(gerente);
            ManagerServerTradeFinalizationObserver.smbSnapshotAll(gerente);
        } catch (Throwable erro) {
            falhou(erro);
        }
    }

    public static void trocaAtualizarSair(Object gerente) {
        if (!ManagerServerEntrada.inventarioPronto()) {
            return;
        }
        try {
            ManagerServerTradeFinalizationObserver.smbUpdateExit(gerente);
        } catch (Throwable erro) {
            falhou(erro);
        }
    }

    public static void mundoConstruirEntrar(Object acao) {
        if (!ManagerServerEntrada.mundoPronto()) {
            return;
        }
        try {
            MUNDO.incrementAndGet();
            ManagerServerWorldObserver.smbBuildPerformEnter(acao);
        } catch (Throwable erro) {
            falhou(erro);
        }
    }

    public static void mundoConstruirSair(boolean resultado, Object acao, Throwable erro) {
        if (!ManagerServerEntrada.mundoPronto()) {
            return;
        }
        try {
            if (erro == null) {
                ManagerServerWorldObserver.smbBuildPerformExit(resultado, acao);
            } else {
                ManagerServerWorldObserver.smbBuildPerformAbort(acao);
            }
        } catch (Throwable falha) {
            falhou(falha);
        }
    }

    public static void construcaoPacoteEntrar(Object pacote, Object conexao) {
        if (!ManagerServerEntrada.mundoPronto()) {
            return;
        }
        try {
            MUNDO.incrementAndGet();
            ManagerServerWorldObserver.smbBuildPacketEnter(pacote, conexao);
        } catch (Throwable erro) {
            falhou(erro);
        }
    }

    public static void construcaoPacoteSair(Object pacote, Object conexao, Throwable erro) {
        if (!ManagerServerEntrada.mundoPronto()) {
            return;
        }
        try {
            if (erro == null) {
                ManagerServerWorldObserver.smbBuildPacketExit(pacote, conexao);
            } else {
                ManagerServerWorldObserver.smbBuildPacketAbort(pacote, conexao);
            }
        } catch (Throwable falha) {
            falhou(falha);
        }
    }

    public static void marretaEntrar(Object pacote, Object conexao) {
        if (!ManagerServerEntrada.mundoPronto()) {
            return;
        }
        try {
            MUNDO.incrementAndGet();
            ManagerServerWorldObserver.smbSledgeEnter(pacote, conexao);
        } catch (Throwable erro) {
            falhou(erro);
        }
    }

    public static void marretaSair(Object pacote, Object conexao, Throwable erro) {
        if (!ManagerServerEntrada.mundoPronto()) {
            return;
        }
        try {
            if (erro == null) {
                ManagerServerWorldObserver.smbSledgeExit(pacote, conexao);
            } else {
                ManagerServerWorldObserver.smbSledgeAbort(pacote, conexao);
            }
        } catch (Throwable falha) {
            falhou(falha);
        }
    }

    public static void veiculoEntrarInicio(Object pacote, Object conexao) {
        if (!ManagerServerEntrada.veiculoPronto()) {
            return;
        }
        try {
            VEICULO.incrementAndGet();
            ManagerServerVehicleUsageObserver.smbEnterBegin(pacote, conexao);
        } catch (Throwable erro) {
            falhou(erro);
        }
    }

    public static void veiculoEntrarFim(Object pacote, Object conexao, Throwable erro) {
        if (!ManagerServerEntrada.veiculoPronto()) {
            return;
        }
        try {
            if (erro == null) {
                ManagerServerVehicleUsageObserver.smbEnterEnd(pacote, conexao);
            } else {
                ManagerServerVehicleUsageObserver.smbEnterAbort(pacote, conexao);
            }
        } catch (Throwable falha) {
            falhou(falha);
        }
    }

    public static void veiculoSairInicio(Object pacote, Object conexao) {
        if (!ManagerServerEntrada.veiculoPronto()) {
            return;
        }
        try {
            VEICULO.incrementAndGet();
            ManagerServerVehicleUsageObserver.smbExitBegin(pacote, conexao);
        } catch (Throwable erro) {
            falhou(erro);
        }
    }

    public static void veiculoSairFim(Object pacote, Object conexao, Throwable erro) {
        if (!ManagerServerEntrada.veiculoPronto()) {
            return;
        }
        try {
            if (erro == null) {
                ManagerServerVehicleUsageObserver.smbExitEnd(pacote, conexao);
            } else {
                ManagerServerVehicleUsageObserver.smbExitAbort(pacote, conexao);
            }
        } catch (Throwable falha) {
            falhou(falha);
        }
    }

    public static void veiculoTrocarInicio(Object pacote, Object conexao) {
        if (!ManagerServerEntrada.veiculoPronto()) {
            return;
        }
        try {
            VEICULO.incrementAndGet();
            ManagerServerVehicleUsageObserver.smbSwitchBegin(pacote, conexao);
        } catch (Throwable erro) {
            falhou(erro);
        }
    }

    public static void veiculoTrocarFim(Object pacote, Object conexao, Throwable erro) {
        if (!ManagerServerEntrada.veiculoPronto()) {
            return;
        }
        try {
            if (erro == null) {
                ManagerServerVehicleUsageObserver.smbSwitchEnd(pacote, conexao);
            } else {
                ManagerServerVehicleUsageObserver.smbSwitchAbort(pacote, conexao);
            }
        } catch (Throwable falha) {
            falhou(falha);
        }
    }
}
