package com.simbaproduz.manager.runtime;

import me.zed_0xff.zombie_buddy.Patch;
import zombie.core.Color;
import zombie.ui.Clock;

@Patch(className = "zombie.ui.Clock", methodName = "renderDisplay")
public final class RelogioPatchDesenho {
    private RelogioPatchDesenho() {
    }

    @Patch.OnEnter(skipOn = true)
    public static boolean entrar(@Patch.This Clock relogio, @Patch.Argument(0) boolean fantasma,
            @Patch.Argument(1) Color cor) {
        return RelogioGanchos.desenhar(relogio, fantasma, cor);
    }
}
