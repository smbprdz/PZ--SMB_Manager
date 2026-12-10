package com.simbaproduz.manager.runtime.stats;



































public record SmbClockSnapshot(
        int daysSurvived,
        int hoursSurvived,
        int zombieKills,
        int killsToday,
        int killsBestDay,
        long metresWalked,
        int weightGrams,
        int calories,
        boolean nutritionOn,
        boolean metric,
        String bestWeapon,
        int bestWeaponKills,
        int bestWeaponHits,
        int weaponKinds,
        String xpPerk,
        int xpToday,
        String xpList) {

    
    public static final SmbClockSnapshot EMPTY =
            new SmbClockSnapshot(0, 0, 0, 0, 0, 0L, -1, 0, true, true,
                    "FIST", 0, 0, 0, "", 0, "");

    





    public record Aprendizado(String nome, int xp) {
    }

    











    public java.util.List<Aprendizado> aprendizados() {
        if (xpList == null || xpList.isEmpty()) {
            return java.util.List.of();
        }
        java.util.List<Aprendizado> out = new java.util.ArrayList<>();
        for (String item : xpList.split(",")) {
            int corte = item.lastIndexOf(':');
            if (corte <= 0) {
                continue;
            }
            try {
                out.add(new Aprendizado(item.substring(0, corte),
                        Integer.parseInt(item.substring(corte + 1).trim())));
            } catch (NumberFormatException ignorado) {
                
            }
        }
        return out;
    }

    












    public boolean bodyKnown() {
        return nutritionOn && weightGrams >= 0;
    }

    




    public int killsPerDayTenths() {
        int days = Math.max(1, daysSurvived);
        return (int) Math.min(9999L, (long) zombieKills * 10L / days);
    }

    







    public int hitsPerKillTenths() {
        if (bestWeaponKills <= 0) {
            return 0;
        }
        return (int) Math.min(9999L,
                (long) bestWeaponHits * 10L / bestWeaponKills);
    }
}
