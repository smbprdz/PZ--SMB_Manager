package com.simbaproduz.managerserver.runtime;

import zombie.vehicles.BaseVehicle;
import zombie.vehicles.VehiclesDB2;

final class ManagerServerVehiclePersistence {

    private ManagerServerVehiclePersistence() {
    }

    static String smbQueue(Object rawVehicle) {
        if (!(rawVehicle instanceof BaseVehicle vehicle)) {
            return "error:vehicle_invalid";
        }
        if (vehicle.getSqlId() <= 0) {
            return "error:vehicle_identity_unavailable";
        }
        try {
            VehiclesDB2.instance.updateVehicle(vehicle);
            return "ok:queued";
        } catch (RuntimeException | LinkageError failure) {
            return "error:vehicle_update_failed";
        }
    }
}
