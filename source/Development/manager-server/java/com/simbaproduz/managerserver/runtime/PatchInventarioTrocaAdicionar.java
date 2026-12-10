package com.simbaproduz.managerserver.runtime;

import me.zed_0xff.zombie_buddy.Patch;

@Patch(className = "zombie.network.packets.TradingUIAddItemPacket", methodName = "processServer")
public final class PatchInventarioTrocaAdicionar {
    private PatchInventarioTrocaAdicionar() {
    }

    @Patch.OnEnter
    public static void entrar(@Patch.This Object pacote, @Patch.Argument(1) Object conexao) {
        ManagerServerGanchos.trocaPacoteEntrar(pacote, conexao);
    }

    @Patch.OnExit
    public static void sair(@Patch.This Object pacote, @Patch.Argument(1) Object conexao) {
        ManagerServerGanchos.trocaPacoteSair(pacote, conexao);
    }
}
