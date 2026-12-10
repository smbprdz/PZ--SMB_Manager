package com.simbaproduz.manager.runtime.stats;















public final class SmbClockSnapshotParser {

    private SmbClockSnapshotParser() {
    }

    public static SmbClockSnapshot parse(String blob) {
        if (blob == null || blob.isBlank()) {
            return SmbClockSnapshot.EMPTY;
        }
        int days = 0;
        int hours = 0;
        int kills = 0;
        int killsToday = 0;
        int killsBest = 0;
        long metres = 0L;
        
        
        
        int weight = -1;
        int calories = 0;
        boolean nutritionOn = true;
        boolean metric = true;
        String weapon = "FIST";
        int weaponKills = 0;
        int weaponHits = 0;
        int weaponKinds = 0;
        String xpPerk = "";
        int xpToday = 0;
        String xpList = "";
        for (String part : blob.split("\\|")) {
            int split = part.indexOf('=');
            if (split <= 0) {
                continue;
            }
            String key = part.substring(0, split).trim();
            String value = part.substring(split + 1).trim();
            switch (key) {
                case "days" -> days = (int) number(value, days);
                case "hours" -> hours = (int) number(value, hours);
                case "kills" -> kills = (int) number(value, kills);
                case "killsToday" -> killsToday = (int) number(value, killsToday);
                case "killsBest" -> killsBest = (int) number(value, killsBest);
                case "metres" -> metres = number(value, metres);
                case "weightGrams" -> weight = (int) number(value, weight);
                case "calories" -> calories = (int) number(value, calories);
                case "nutritionOn" -> nutritionOn = !"0".equals(value);
                case "metric" -> metric = !"0".equals(value);
                case "weapon" -> weapon = letters(value, weapon);
                case "weaponKills" -> weaponKills = (int) number(value, weaponKills);
                case "weaponHits" -> weaponHits = (int) number(value, weaponHits);
                case "weaponKinds" -> weaponKinds = (int) number(value, weaponKinds);
                case "xpPerk" -> xpPerk = letters(value, xpPerk);
                case "xpToday" -> xpToday = (int) number(value, xpToday);
                
                
                
                case "xpList" -> xpList = value;
                default -> {
                    
                    
                }
            }
        }
        return new SmbClockSnapshot(days, hours, kills, killsToday, killsBest,
                metres, weight, calories, nutritionOn, metric, weapon,
                weaponKills,
                weaponHits, weaponKinds, xpPerk, xpToday, xpList);
    }

    







    private static String letters(String value, String fallback) {
        StringBuilder clean = new StringBuilder();
        for (int i = 0; i < value.length() && clean.length() < 8; i++) {
            char c = Character.toUpperCase(value.charAt(i));
            if (c >= 'A' && c <= 'Z') {
                clean.append(c);
            }
        }
        return clean.isEmpty() ? fallback : clean.toString();
    }

    private static long number(String value, long fallback) {
        try {
            
            
            int dot = value.indexOf('.');
            return Long.parseLong(dot < 0 ? value : value.substring(0, dot));
        } catch (RuntimeException ignored) {
            return fallback;
        }
    }
}
