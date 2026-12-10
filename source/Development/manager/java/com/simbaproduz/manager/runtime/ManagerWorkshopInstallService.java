package com.simbaproduz.manager.runtime;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.nio.file.attribute.BasicFileAttributes;
import zombie.core.znet.SteamWorkshop;

final class ManagerWorkshopInstallService {

    private ManagerWorkshopInstallService() {
    }

    static long timestamp(long workshopId) throws IOException {
        if (workshopId <= 0L) {
            throw new IOException("workshop_id_invalid");
        }
        String folder;
        try {
            folder = SteamWorkshop.instance.GetItemInstallFolder(workshopId);
        } catch (Throwable failure) {
            throw new IOException("workshop_install_folder_unavailable",
                    failure);
        }
        if (folder == null || folder.isBlank()) {
            throw new IOException("workshop_install_folder_unavailable");
        }
        return timestamp(Path.of(folder));
    }

    static long timestamp(Path folder) throws IOException {
        if (folder == null) {
            throw new IOException("workshop_install_folder_invalid");
        }
        Path normalized = folder.toAbsolutePath().normalize();
        BasicFileAttributes attributes = Files.readAttributes(normalized,
                BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
        if (!attributes.isDirectory() || attributes.isSymbolicLink()) {
            throw new IOException("workshop_install_folder_invalid");
        }
        long seconds = attributes.creationTime().toMillis() / 1000L;
        if (seconds <= 0L) {
            throw new IOException("workshop_install_time_unavailable");
        }
        return seconds;
    }
}
