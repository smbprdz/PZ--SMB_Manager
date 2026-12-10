package com.simbaproduz.managerserver.runtime;

import me.zed_0xff.zombie_buddy.Patch;

@Patch(className = "zombie.core.BuildAction", methodName = "perform")
public final class PatchMundoConstruir {
    private PatchMundoConstruir() {
    }

    @Patch.OnEnter
    public static void entrar(@Patch.This Object acao) {
        ManagerServerGanchos.mundoConstruirEntrar(acao);
    }

    @Patch.OnExit(onThrowable = Throwable.class)
    public static void sair(@Patch.This Object acao, @Patch.Return boolean resultado,
            @Patch.Thrown Throwable erro) {
        ManagerServerGanchos.mundoConstruirSair(resultado, acao, erro);
    }
}
