package com.simbaproduz.managerserver.runtime;

import me.zed_0xff.zombie_buddy.Patch;

@Patch(className = "zombie.commands.CommandBase", methodName = "Execute")
public final class PatchModeracaoComando {
    private PatchModeracaoComando() {
    }

    @Patch.OnEnter
    public static void entrar(@Patch.This Object comando) {
        ManagerServerGanchos.comandoEntrar(comando);
    }

    @Patch.OnExit
    public static void sair(@Patch.This Object comando, @Patch.Return String resultado) {
        ManagerServerGanchos.comandoSair(resultado, comando);
    }
}
