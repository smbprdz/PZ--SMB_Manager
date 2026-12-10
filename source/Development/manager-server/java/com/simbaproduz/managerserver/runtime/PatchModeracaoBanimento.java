package com.simbaproduz.managerserver.runtime;

import me.zed_0xff.zombie_buddy.Patch;

@Patch(className = "zombie.network.packets.BanUnbanUserActionPacket", methodName = "processServer")
public final class PatchModeracaoBanimento {
    private PatchModeracaoBanimento() {
    }

    @Patch.OnEnter
    public static void entrar(@Patch.This Object pacote, @Patch.Argument(1) Object conexao) {
        ManagerServerGanchos.moderacaoPacoteEntrar(pacote, conexao);
    }

    @Patch.OnExit
    public static void sair(@Patch.This Object pacote, @Patch.Argument(1) Object conexao) {
        ManagerServerGanchos.moderacaoPacoteSair(pacote, conexao);
    }
}
