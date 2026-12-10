package com.simbaproduz.manager.runtime;

import me.zed_0xff.zombie_buddy.Patch;
import zombie.ui.Clock;

@Patch(className = "zombie.ui.Clock", methodName = "onMouseDown")
public final class RelogioPatchClique {
    private RelogioPatchClique() {
    }

    @Patch.OnEnter(skipOn = true)
    public static boolean entrar(@Patch.This Clock relogio, @Patch.Argument(0) double x,
            @Patch.Argument(1) double y) {
        return RelogioGanchos.clicar(relogio, x, y);
    }

    @Patch.OnExit
    public static void sair(@Patch.Return(readOnly = false) Boolean retorno) {
        retorno = RelogioGanchos.resultadoDoClique(retorno);
    }
}
