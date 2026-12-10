package com.simbaproduz.manager.runtime;

import me.zed_0xff.zombie_buddy.Patch;

@Patch(className = "zombie.ui.Clock", methodName = "timeDigits")
public final class RelogioPatchDigitos {
    private RelogioPatchDigitos() {
    }

    @Patch.OnExit
    public static void sair(@Patch.Return int[] valores) {
        RelogioGanchos.ler(valores);
    }
}
