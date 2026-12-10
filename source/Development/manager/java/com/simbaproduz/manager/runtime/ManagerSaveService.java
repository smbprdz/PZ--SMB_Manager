package com.simbaproduz.manager.runtime;

import java.io.IOException;
import java.io.DataInputStream;
import java.io.InputStream;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.nio.file.attribute.BasicFileAttributes;
import java.nio.file.attribute.FileTime;

import zombie.GameWindow;
import zombie.ZomboidFileSystem;
import zombie.core.Core;
import zombie.iso.IsoWorld;
import zombie.network.GameClient;
import zombie.network.GameServer;

final class ManagerSaveService {

    private static final String[] REQUIRED_FILES = {
            "map_ver.bin", "map_sand.bin", "map.bin"
    };

    private ManagerSaveService() {
    }

    static Path saveCurrent() throws IOException {
        Core core = Core.getInstance();
        String mode = gameModeName(core);
        boolean worldReady = IsoWorld.instance != null
                && IsoWorld.instance.currentCell != null;
        String refusal = saveRefusal(
                Thread.currentThread() == GameWindow.gameThread,
                core.isNoSave(), mode, GameClient.client,
                GameClient.clientSave, GameServer.server,
                GameWindow.isIngameState(), worldReady);
        if (refusal != null) {
            throw new IOException(refusal);
        }
        Path save = ManagerBackupService.requireExistingSave(
                ZomboidFileSystem.instance.getCurrentSaveDir());
        return saveAndVerify(save, () -> GameWindow.save(true));
    }

    static String gameModeName(Object core) {
        if (core == null) {
            return null;
        }
        try {
            Object mode = Core.class.getMethod("getGameMode").invoke(core);
            return mode == null ? null : mode.toString();
        } catch (ReflectiveOperationException | RuntimeException failure) {
            return null;
        }
    }

    static String saveRefusal(boolean correctThread, boolean noSave,
            String mode, boolean client, boolean clientSave, boolean server,
            boolean inGame, boolean worldReady) {
        if (!correctThread) {
            return "save_wrong_thread";
        }
        if (noSave) {
            return "save_disabled";
        }
        if (mode == null || mode.isBlank()) {
            return "save_mode_unknown";
        }
        if ("LastStand".equals(mode) || "Tutorial".equals(mode)) {
            return "save_mode_unsupported";
        }
        if (client || clientSave || server) {
            return "save_not_solo";
        }
        if (!inGame || !worldReady) {
            return "save_world_unavailable";
        }
        return null;
    }

    static Path saveAndVerify(Path save, SaveAction action) throws IOException {
        if (save == null || action == null) {
            throw new IOException("save_request_invalid");
        }
        FileState[] before = states(save);
        action.save();
        FileState[] after = states(save);
        for (int index = 0; index < REQUIRED_FILES.length; index++) {
            FileState current = after[index];
            if (!current.regular() || current.size() <= 0L) {
                throw new IOException("save_artifact_invalid:"
                        + REQUIRED_FILES[index]);
            }
            if ("map.bin".equals(REQUIRED_FILES[index])
                    && !validMapArtifact(save.resolve(REQUIRED_FILES[index]))) {
                throw new IOException("save_artifact_invalid:map.bin");
            }
            FileState previous = before[index];
            if (previous.regular()
                    && current.modified().compareTo(previous.modified()) <= 0) {
                throw new IOException("save_artifact_unchanged:"
                        + REQUIRED_FILES[index]);
            }
        }
        return save;
    }

    private static boolean validMapArtifact(Path artifact) {
        try (InputStream input = Files.newInputStream(artifact);
                DataInputStream data = new DataInputStream(input)) {
            if (Files.size(artifact) < 12L) {
                return false;
            }
            int width = data.readInt();
            int height = data.readInt();
            int maxHeight = data.readInt();
            return width > 0 && height > 0 && maxHeight >= 0
                    && maxHeight <= 1024;
        } catch (IOException failure) {
            return false;
        }
    }

    private static FileState[] states(Path save) throws IOException {
        FileState[] states = new FileState[REQUIRED_FILES.length];
        for (int index = 0; index < REQUIRED_FILES.length; index++) {
            Path file = save.resolve(REQUIRED_FILES[index]);
            if (!Files.exists(file, LinkOption.NOFOLLOW_LINKS)) {
                states[index] = FileState.MISSING;
                continue;
            }
            BasicFileAttributes attrs = Files.readAttributes(file,
                    BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
            states[index] = new FileState(attrs.isRegularFile()
                    && !attrs.isSymbolicLink() && !attrs.isOther(),
                    attrs.size(), attrs.lastModifiedTime());
        }
        return states;
    }

    @FunctionalInterface
    interface SaveAction {
        void save() throws IOException;
    }

    private record FileState(boolean regular, long size, FileTime modified) {
        private static final FileState MISSING =
                new FileState(false, 0L, FileTime.fromMillis(Long.MIN_VALUE));
    }
}
