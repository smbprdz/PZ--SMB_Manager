package com.simbaproduz.managerserver.runtime;

import me.zed_0xff.zombie_buddy.Patch;

@Patch(className = "zombie.network.packets.vehicle.VehicleSwitchSeatPacket", methodName = "processServer")
public final class PatchVeiculoTrocar {
    private PatchVeiculoTrocar() {
    }

    @Patch.OnEnter
    public static void entrar(@Patch.This Object pacote, @Patch.Argument(1) Object conexao) {
        ManagerServerGanchos.veiculoTrocarInicio(pacote, conexao);
    }

    @Patch.OnExit(onThrowable = Throwable.class)
    public static void sair(@Patch.This Object pacote, @Patch.Argument(1) Object conexao,
            @Patch.Thrown Throwable erro) {
        ManagerServerGanchos.veiculoTrocarFim(pacote, conexao, erro);
    }
}
