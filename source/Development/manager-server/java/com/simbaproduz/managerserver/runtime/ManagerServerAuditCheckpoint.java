package com.simbaproduz.managerserver.runtime;

import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.channels.FileChannel;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.nio.file.StandardOpenOption;
import java.util.Arrays;
import zombie.Lua.LuaManager;

final class ManagerServerAuditCheckpoint {
    private static final int MAX_BYTES = 4096;
    private static final String DIRECTORY = "SMB_ManagerServer/Audit";
    private static final String TARGET_NAME = "outbox-session.json";
    private static final String TEMP_NAME = "outbox-session.tmp";

    private ManagerServerAuditCheckpoint() {
    }

    static String smbWrite(String content) {
        String root = LuaManager.getLuaCacheDir();
        if (root == null || root.isBlank()) {
            return "error:checkpoint_root_unavailable";
        }
        return smbWriteAt(Path.of(root), content);
    }

    static String smbWriteAt(Path root, String content) {
        byte[] bytes = smbContent(content);
        if (bytes == null) {
            return "error:checkpoint_content_invalid";
        }
        if (root == null) {
            return "error:checkpoint_root_unavailable";
        }
        Path canonicalRoot = root.toAbsolutePath().normalize();
        Path directory = canonicalRoot.resolve(DIRECTORY).normalize();
        Path target = directory.resolve(TARGET_NAME).normalize();
        Path temporary = directory.resolve(TEMP_NAME).normalize();
        if (!directory.startsWith(canonicalRoot)
                || !target.startsWith(directory)
                || !temporary.startsWith(directory)) {
            return "error:checkpoint_path_invalid";
        }
        try {
            Files.createDirectories(directory);
            try (FileChannel channel = FileChannel.open(temporary,
                    StandardOpenOption.CREATE,
                    StandardOpenOption.TRUNCATE_EXISTING,
                    StandardOpenOption.WRITE)) {
                ByteBuffer buffer = ByteBuffer.wrap(bytes);
                while (buffer.hasRemaining()) {
                    channel.write(buffer);
                }
                channel.force(true);
            }
            Files.move(temporary, target, StandardCopyOption.ATOMIC_MOVE,
                    StandardCopyOption.REPLACE_EXISTING);
            byte[] observed = Files.readAllBytes(target);
            if (!Arrays.equals(bytes, observed)) {
                return "error:checkpoint_readback_mismatch";
            }
            return "ok:" + bytes.length;
        } catch (IOException | RuntimeException failure) {
            return "error:checkpoint_write_failed";
        } finally {
            try {
                Files.deleteIfExists(temporary);
            } catch (IOException ignored) {
            }
        }
    }

    private static byte[] smbContent(String content) {
        if (content == null || content.length() > MAX_BYTES
                || content.indexOf('\r') >= 0 || content.indexOf('\n') >= 0
                || !content.startsWith("{") || !content.endsWith("}")) {
            return null;
        }
        byte[] bytes = content.getBytes(StandardCharsets.UTF_8);
        return bytes.length <= MAX_BYTES ? bytes : null;
    }
}
