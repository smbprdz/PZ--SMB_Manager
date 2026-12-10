package com.simbaproduz.managerserver.runtime;

import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.channels.FileChannel;
import java.nio.channels.FileLock;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.nio.file.StandardOpenOption;
import java.nio.file.attribute.BasicFileAttributes;
import java.util.Arrays;
import java.util.HashSet;
import java.util.Set;
import java.util.regex.Pattern;
import zombie.Lua.LuaManager;

final class ManagerServerAuditWriter {
    private static final String PREFIX = "SMB_ManagerServer/Audit/";
    private static final int MAX_BYTES = 1024 * 1024;
    private static final Pattern APPEND = Pattern.compile(
            "(?:ledger-v2-day[0-9]+-session[A-Za-z0-9]+-part[0-9]+"
            + "|delivery-v2-day[0-9]+-session[A-Za-z0-9]+-part[0-9]+"
            + "|manifest|bridge-events|health)\\.json");
    private static final Pattern EXPORT = Pattern.compile(
            "exports/(?:export-session[A-Za-z0-9]+-[0-9]+-[0-9]+-[0-9]+"
            + "|subject-(?:account|login|character|asset)-[0-9A-Fa-f]+-[0-9]+-[0-9]+-[0-9]+)\\.json");
    private static final Set<Path> UNCERTAIN = new HashSet<>();
    private static final IO FILE_IO = new IO() { };

    private ManagerServerAuditWriter() { }

    static String smbWrite(String relative, String content, boolean append) {
        String root = LuaManager.getLuaCacheDir();
        if (root == null || root.isBlank()) return "error:audit_write_root_unavailable";
        return smbWriteAt(Path.of(root), relative, content, append);
    }

    static String smbWriteAt(Path root, String relative, String content, boolean append) {
        return smbWriteAt(root, relative, content, append, FILE_IO);
    }

    static synchronized String smbWriteAt(Path root, String relative, String content,
            boolean append, IO io) {
        if (root == null || relative == null || !relative.startsWith(PREFIX)
                || relative.length() > 240 || relative.contains("\\") || relative.contains("..")
                || !(append ? APPEND : EXPORT).matcher(relative.substring(PREFIX.length())).matches()) {
            return "error:audit_write_path_invalid";
        }
        if (content == null || content.isEmpty() || content.length() > MAX_BYTES || io == null) {
            return "error:audit_write_content_invalid";
        }
        byte[] bytes = content.getBytes(StandardCharsets.UTF_8);
        if (bytes.length > MAX_BYTES) return "error:audit_write_content_invalid";
        Path base = root.toAbsolutePath().normalize();
        Path target = base.resolve(relative).normalize();
        if (!target.startsWith(base)) return "error:audit_write_path_invalid";
        if (UNCERTAIN.contains(target)) return "error:audit_write_uncertain";
        try {
            smbDirectory(base, false);
            Path directory = base.resolve("SMB_ManagerServer");
            smbDirectory(directory, true);
            directory = directory.resolve("Audit");
            smbDirectory(directory, true);
            if (!append) smbDirectory(directory.resolve("exports"), true);
            if (Files.exists(target, LinkOption.NOFOLLOW_LINKS)) smbFile(target);
            return append ? smbAppend(target, bytes, io) : smbFresh(target, bytes, io);
        } catch (IOException | RuntimeException failure) {
            return "error:audit_write_failed";
        }
    }

    private static void smbDirectory(Path path, boolean create) throws IOException {
        if (create && !Files.exists(path, LinkOption.NOFOLLOW_LINKS)) Files.createDirectory(path);
        BasicFileAttributes attrs = Files.readAttributes(path, BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
        if (!attrs.isDirectory() || attrs.isSymbolicLink() || attrs.isOther()) throw new IOException("unsafe_directory");
    }

    private static void smbFile(Path path) throws IOException {
        BasicFileAttributes attrs = Files.readAttributes(path, BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
        if (!attrs.isRegularFile() || attrs.isSymbolicLink() || attrs.isOther()) throw new IOException("unsafe_file");
    }

    private static String smbAppend(Path target, byte[] bytes, IO io) {
        FileChannel channel = null;
        FileLock lock = null;
        long start = -1;
        boolean mutation = false;
        String result = "error:audit_write_failed";
        try {
            channel = FileChannel.open(target, StandardOpenOption.CREATE,
                    StandardOpenOption.READ, StandardOpenOption.WRITE, LinkOption.NOFOLLOW_LINKS);
            lock = channel.tryLock();
            if (lock == null) return "error:audit_write_busy";
            start = channel.size();
            channel.position(start);
            mutation = true;
            smbWriteAll(channel, bytes, io);
            io.force(channel);
            smbVerify(channel, start, bytes, io);
            result = "ok:" + bytes.length;
        } catch (IOException | RuntimeException failure) {
            if (mutation) {
                try {
                    if (channel == null || !channel.isOpen() || lock == null || !lock.isValid()) {
                        throw new IOException("rollback_lock_lost");
                    }
                    io.truncate(channel, start);
                    io.force(channel);
                    if (channel.size() != start) throw new IOException("rollback_size_mismatch");
                } catch (IOException | RuntimeException rollback) {
                    UNCERTAIN.add(target);
                    result = "error:audit_write_uncertain";
                }
            }
        } finally {
            try {
                if (lock != null && lock.isValid()) lock.release();
            } catch (IOException | RuntimeException closeFailure) {
                if (mutation) UNCERTAIN.add(target);
                result = "error:audit_write_uncertain";
            }
            try {
                if (channel != null) io.close(channel);
            } catch (IOException | RuntimeException closeFailure) {
                if (mutation) UNCERTAIN.add(target);
                result = "error:audit_write_uncertain";
            }
        }
        return result;
    }

    private static String smbFresh(Path target, byte[] bytes, IO io) throws IOException {
        Path staged = Files.createTempFile(target.getParent(), ".audit-export-", ".tmp");
        try {
            try (FileChannel channel = FileChannel.open(staged, StandardOpenOption.READ,
                    StandardOpenOption.WRITE, LinkOption.NOFOLLOW_LINKS)) {
                smbWriteAll(channel, bytes, io);
                io.force(channel);
                smbVerify(channel, 0, bytes, io);
            }
            io.move(staged, target);
            try (FileChannel channel = FileChannel.open(target, StandardOpenOption.READ, LinkOption.NOFOLLOW_LINKS)) {
                smbVerify(channel, 0, bytes, io);
            }
            return "ok:" + bytes.length;
        } finally {
            Files.deleteIfExists(staged);
        }
    }

    private static void smbWriteAll(FileChannel channel, byte[] bytes, IO io) throws IOException {
        ByteBuffer buffer = ByteBuffer.wrap(bytes);
        while (buffer.hasRemaining()) {
            if (io.write(channel, buffer) <= 0) throw new IOException("write_stalled");
        }
    }

    private static void smbVerify(FileChannel channel, long start, byte[] bytes, IO io) throws IOException {
        if (channel.size() != start + bytes.length) throw new IOException("size_mismatch");
        ByteBuffer observed = ByteBuffer.allocate(bytes.length);
        channel.position(start);
        while (observed.hasRemaining()) {
            if (io.read(channel, observed) <= 0) throw new IOException("readback_incomplete");
        }
        if (!Arrays.equals(bytes, observed.array())) throw new IOException("readback_mismatch");
    }

    interface IO {
        default int write(FileChannel channel, ByteBuffer buffer) throws IOException { return channel.write(buffer); }
        default int read(FileChannel channel, ByteBuffer buffer) throws IOException { return channel.read(buffer); }
        default void force(FileChannel channel) throws IOException { channel.force(true); }
        default void truncate(FileChannel channel, long size) throws IOException { channel.truncate(size); }
        default void move(Path from, Path to) throws IOException {
            Files.move(from, to, StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
        }
        default void close(FileChannel channel) throws IOException { channel.close(); }
    }
}
