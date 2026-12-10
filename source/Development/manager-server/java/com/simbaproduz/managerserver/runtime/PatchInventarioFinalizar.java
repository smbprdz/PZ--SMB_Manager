package com.simbaproduz.managerserver.runtime;

import me.zed_0xff.zombie_buddy.Patch;

@Patch(className = "zombie.core.TradingManager", methodName = "finishTrading")
public final class PatchInventarioFinalizar {
    private PatchInventarioFinalizar() {
    }

    @Patch.OnEnter
    public static void entrar(@Patch.This Object gerente) {
        ManagerServerGanchos.trocaFinalizarEntrar(gerente);
    }

    @Patch.OnExit
    public static void sair(@Patch.This Object gerente, @Patch.Argument(0) Object jogador) {
        ManagerServerGanchos.trocaFinalizarSair(gerente, jogador);
    }
}
