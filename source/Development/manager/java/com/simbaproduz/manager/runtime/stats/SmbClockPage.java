package com.simbaproduz.manager.runtime.stats;

import zombie.core.Color;
import zombie.ui.Clock;














public interface SmbClockPage {

    










    boolean render(Clock clock, boolean ghost, Color colour,
            SmbClockSnapshot values);

    





    default boolean onClick(Clock clock, double x, double y) {
        return true;
    }

    
    String iconName();

    







    String title();
}
