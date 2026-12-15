package com.simbaproduz.managerserver.runtime;

import com.simbaproduz.managerserver.runtime.hospedar.Hospedar;
import zombie.network.GameServer;

public final class Main {
    private Main() {
    }

    public static void main(String[] args) {
        if (!GameServer.server) {
            Hospedar.candidatar();
        }
        ManagerServerEntrada.iniciar();
    }
}
