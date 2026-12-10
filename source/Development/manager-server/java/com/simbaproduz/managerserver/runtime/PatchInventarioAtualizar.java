package com.simbaproduz.managerserver.runtime;

import me.zed_0xff.zombie_buddy.Patch;

@Patch(className = "zombie.core.TradingManager", methodName = "update")
public final class PatchInventarioAtualizar {
    private PatchInventarioAtualizar() {
    }

    @Patch.OnEnter
    public static void entrar(@Patch.This Object gerente) {
        ManagerServerGanchos.trocaAtualizarEntrar(gerente);
    }

    @Patch.OnExit
    public static void sair(@Patch.This Object gerente) {
        ManagerServerGanchos.trocaAtualizarSair(gerente);
    }
}
