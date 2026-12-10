package com.simbaproduz.manager.runtime.stats;

import java.util.List;

import zombie.core.Color;
import zombie.ui.Clock;















public final class SmbClockPages {

    private SmbClockPages() {
    }

    public static List<SmbClockPage> all() {
        return List.of(new Days(), new Kills(), new Distance(), new Body(),
                new Weapon(), new Xp());
    }

    private abstract static class Base implements SmbClockPage {
        @Override
        public boolean render(Clock clock, boolean ghost, Color colour,
                SmbClockSnapshot values) {
            SmbClockCanvas canvas = new SmbClockCanvas(clock, colour);
            if (SmbClockHook.smbAnnouncing()) {
                
                
                
                
                if (!ghost) {
                    canvas.splash(iconName(), title());
                }
                return true;
            }
            if (ghost) {
                backdrop(canvas);
            } else {
                content(canvas, values);
            }
            return true;
        }

        abstract void backdrop(SmbClockCanvas canvas);

        abstract void content(SmbClockCanvas canvas, SmbClockSnapshot values);
    }

    
    private static final class Days extends Base {
        @Override
        public String iconName() {
            return "days-a";
        }

        @Override
        public String title() {
            return SmbClockHook.smbWord("days", "DAYS");
        }

        @Override
        void backdrop(SmbClockCanvas canvas) {
            canvas.ghostNumber(true, 1, 5);
            canvas.ghostNumber(false, 3, 3);
            canvas.ghostNumber(false, 11, 2);
        }

        @Override
        void content(SmbClockCanvas canvas, SmbClockSnapshot values) {
            canvas.number(true, 1, 5, values.daysSurvived());
            
            
            
            
            
            canvas.label(false, 0, SmbClockHook.smbWord("mo", "MO"));
            canvas.number(false, 3, 3, values.daysSurvived() / 30);
            canvas.label(false, 8, SmbClockHook.smbWord("h", "H"));
            canvas.number(false, 11, 2, values.hoursSurvived());
        }
    }

    
    private static final class Kills extends Base {
        @Override
        public String iconName() {
            return "kills-a";
        }

        @Override
        public String title() {
            return SmbClockHook.smbWord("kills", "KILLS");
        }

        @Override
        void backdrop(SmbClockCanvas canvas) {
            canvas.ghostNumber(true, 0, 6);
            canvas.ghostNumber(false, 3, 4);
            canvas.ghostNumber(false, 11, 4);
        }

        @Override
        void content(SmbClockCanvas canvas, SmbClockSnapshot values) {
            canvas.number(true, 0, 6, values.zombieKills());
            canvas.label(false, 0, SmbClockHook.smbWord("avg", "AVG"));
            
            
            
            
            
            canvas.decimal(false, 3, 3, values.killsPerDayTenths());
            canvas.label(false, 8, SmbClockHook.smbWord("max", "MAX"));
            canvas.number(false, 11, 4, values.killsBestDay());
        }
    }

    
    private static final class Distance extends Base {
        @Override
        public String iconName() {
            return "steps-a";
        }

        @Override
        public String title() {
            return SmbClockHook.smbWord("walk", "WALK");
        }

        @Override
        void backdrop(SmbClockCanvas canvas) {
            canvas.ghostNumber(true, 0, 5);
            canvas.ghostNumber(false, 4, 5);
        }

        @Override
        void content(SmbClockCanvas canvas, SmbClockSnapshot values) {
            long metres = values.metresWalked();
            long shown = values.metric() ? metres : metres * 100L / 91L;
            String unit = values.metric() ? "M" : "YD";
            if (shown >= 100000L) {
                shown /= 1000L;
                unit = values.metric() ? "KM" : "MI";
            }
            canvas.number(true, 0, 5, shown);
            canvas.label(true, 5, unit);
            canvas.label(false, 0, SmbClockHook.smbWord("day", "DAY"));
            canvas.number(false, 4, 5,
                    shown / Math.max(1, values.daysSurvived()));
            canvas.label(false, 10, unit);
        }
    }

    








    private static final class Weapon extends Base {
        @Override
        public String iconName() {
            return "guns-a";
        }

        @Override
        public String title() {
            return SmbClockHook.smbWord("weapon", "WEAPON");
        }

        @Override
        void backdrop(SmbClockCanvas canvas) {
            canvas.ghostNumber(true, 0, 5);
            canvas.ghostNumber(false, 11, 4);
        }

        @Override
        void content(SmbClockCanvas canvas, SmbClockSnapshot values) {
            
            
            
            
            
            
            canvas.number(true, 0, 5, values.bestWeaponKills());
            canvas.label(true, 5, SmbClockHook.smbWord("kill", "KILL"));
            
            
            
            
            
            canvas.labelFit(false, 0, values.bestWeapon(), 7);
            canvas.label(false, 7, SmbClockHook.smbWord("hit", "HIT"));
            canvas.number(false, 11, 4, values.bestWeaponHits());
        }
    }

    
    private static final class Body extends Base {
        @Override
        public String iconName() {
            return "body-a";
        }

        @Override
        public String title() {
            return SmbClockHook.smbWord("body", "BODY");
        }

        @Override
        void backdrop(SmbClockCanvas canvas) {
            canvas.ghostNumber(true, 1, 4);
            canvas.ghostNumber(false, 4, 5);
        }

        @Override
        void content(SmbClockCanvas canvas, SmbClockSnapshot values) {
            
            
            canvas.label(true, 5, values.metric() ? "KG" : "LB");
            canvas.label(false, 0, SmbClockHook.smbWord("cal", "CAL"));
            if (!values.bodyKnown()) {
                
                
                
                
                
                return;
            }
            
            
            canvas.number(true, 1, 4, values.weightGrams() / 1000L);
            
            
            
            
            
            canvas.signed(false, 4, 5, values.calories());
        }
    }

    
















    private static final class Xp extends Base {
        @Override
        public String iconName() {
            return "xp-a";
        }

        @Override
        public String title() {
            return SmbClockHook.smbWord("xp", "XP");
        }

        @Override
        void backdrop(SmbClockCanvas canvas) {
            canvas.ghostNumber(true, 0, 6);
        }

        @Override
        void content(SmbClockCanvas canvas, SmbClockSnapshot values) {
            
            
            
            
            
            
            
            
            
            
            
            
            
            
            
            
            
            
            
            
            
            java.util.List<SmbClockSnapshot.Aprendizado> dia = values.aprendizados();
            String nome = values.xpPerk();
            long xp = values.xpToday();
            
            
            int i = SmbClockHook.smbCicloIndice(values.xpList(), dia.size());
            if (i >= 0 && i < dia.size()) {
                nome = dia.get(i).nome();
                xp = dia.get(i).xp();
            }
            String unidade = SmbClockHook.smbWord("xp", "XP");
            if (xp >= 1000000L) {
                xp /= 1000L;
                unidade = SmbClockHook.smbWord("kxp", "KXP");
            }
            canvas.number(true, 0, 6, xp);
            canvas.label(true, 6, unidade);
            
            
            canvas.labelFit(false, 0, nome, SmbClockCanvas.BOTTOM_CELLS);
        }
    }
}
