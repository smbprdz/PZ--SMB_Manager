package com.simbaproduz.managerserver.runtime;

import me.zed_0xff.zombie_buddy.Patch;

@Patch(className = "zombie.core.Transaction", methodName = "updateItem")
public final class PatchInventarioTransacao {
    private PatchInventarioTransacao() {
    }

    @Patch.OnEnter
    public static void entrar(@Patch.This Object transacao, @Patch.Argument(0) Object entrada) {
        ManagerServerGanchos.transacaoEntrar(transacao, entrada);
    }

    @Patch.OnExit
    public static void sair(@Patch.This Object transacao, @Patch.Argument(0) Object entrada,
            @Patch.Return boolean resultado) {
        ManagerServerGanchos.transacaoSair(resultado, transacao, entrada);
    }
}
