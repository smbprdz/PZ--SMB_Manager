package com.simbaproduz.managerserver.runtime;

import java.io.IOException;
import java.lang.reflect.Method;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.nio.file.attribute.BasicFileAttributes;
import java.util.ArrayList;
import java.util.List;
import java.util.stream.Stream;
import zombie.Lua.LuaManager;
import zombie.ZomboidFileSystem;

final class ManagerServerStorage {
    private static final String STORAGE_ID = "smb_managerserver";
    private static final String MANAGER_DIRECTORY = "SMB_ManagerServer";
    private static final String[] MOVED = {"Audit", "AuditArchives"};
    private static final String MARKER = "SMB_ManagerServer/migracao-4223/auditoria.feito.txt";
    private static final int MAX_FILES = 100_000;

    private static Path chosen;
    private static boolean decided;

    private ManagerServerStorage() {
    }

    static synchronized Path smbRoot() {
        if (decided) {
            return chosen;
        }
        decided = true;
        Path legacy = smbLegacyRoot();
        Path modern = smbModernRoot();
        if (modern == null) {
            chosen = legacy;
            return chosen;
        }
        String result = smbMigrateAt(legacy, modern);
        if (result.startsWith("ok:")) {
            chosen = modern;
            if (!result.equals("ok:0")) {
                System.out.println("SMB Manager Server: audit moved to the mod storage of Build 42.23 files="
                        + result.substring(3) + ".");
            }
        } else {
            chosen = legacy;
            System.out.println("SMB Manager Server: audit stays in the Lua folder this session (" + result + ").");
        }
        return chosen;
    }

    static ArrayList<String> smbAuditFiles() {
        ArrayList<String> names = new ArrayList<>();
        Path root = smbRoot();
        if (root == null) {
            return null;
        }
        Path directory = root.resolve(MANAGER_DIRECTORY).resolve("Audit");
        if (!Files.isDirectory(directory, LinkOption.NOFOLLOW_LINKS)) {
            return names;
        }
        try (Stream<Path> entries = Files.list(directory)) {
            entries.filter(path -> Files.isRegularFile(path, LinkOption.NOFOLLOW_LINKS))
                    .map(path -> path.getFileName().toString())
                    .sorted()
                    .forEach(names::add);
        } catch (IOException | RuntimeException failure) {
            return null;
        }
        return names;
    }

    static String smbMigrateAt(Path legacy, Path modern) {
        if (modern == null) {
            return "error:storage_root_unavailable";
        }
        Path base = modern.toAbsolutePath().normalize();
        try {
            Files.createDirectories(base);
            if (!smbPlainDirectory(base)) {
                return "error:storage_root_unsafe";
            }
            if (Files.exists(base.resolve(MARKER), LinkOption.NOFOLLOW_LINKS)) {
                return "ok:0";
            }
        } catch (IOException | RuntimeException failure) {
            return "error:storage_root_failed";
        }
        List<Path> copied = new ArrayList<>();
        int count = 0;
        try {
            if (legacy != null) {
                Path old = legacy.toAbsolutePath().normalize();
                for (String name : MOVED) {
                    Path source = old.resolve(MANAGER_DIRECTORY).resolve(name);
                    if (!Files.isDirectory(source, LinkOption.NOFOLLOW_LINKS)) {
                        continue;
                    }
                    List<Path> files;
                    try (Stream<Path> walk = Files.walk(source)) {
                        files = walk.filter(path -> Files.isRegularFile(path, LinkOption.NOFOLLOW_LINKS))
                                .limit(MAX_FILES + 1L).toList();
                    }
                    if (files.size() > MAX_FILES) {
                        throw new IOException("too_many_files");
                    }
                    for (Path file : files) {
                        Path relative = old.relativize(file);
                        Path target = base.resolve(relative).normalize();
                        if (!target.startsWith(base)) {
                            throw new IOException("path_outside_storage");
                        }
                        smbCopy(file, target);
                        copied.add(target);
                        count++;
                    }
                }
            }
            Path marker = base.resolve(MARKER);
            Files.createDirectories(marker.getParent());
            Files.writeString(marker, count + "\r\n", StandardCharsets.UTF_8);
            return "ok:" + count;
        } catch (IOException | RuntimeException failure) {
            for (Path target : copied) {
                try {
                    Files.deleteIfExists(target);
                } catch (IOException ignored) {
                }
            }
            return "error:audit_migration_failed";
        }
    }

    private static void smbCopy(Path source, Path target) throws IOException {
        Files.createDirectories(target.getParent());
        Path temporary = target.resolveSibling(target.getFileName() + ".migrando");
        try {
            Files.copy(source, temporary, StandardCopyOption.REPLACE_EXISTING);
            try {
                Files.move(temporary, target, StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
            } catch (IOException atomicFailure) {
                Files.move(temporary, target, StandardCopyOption.REPLACE_EXISTING);
            }
        } finally {
            Files.deleteIfExists(temporary);
        }
    }

    private static boolean smbPlainDirectory(Path path) throws IOException {
        BasicFileAttributes attrs = Files.readAttributes(path, BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
        return attrs.isDirectory() && !attrs.isSymbolicLink() && !attrs.isOther();
    }

    private static Path smbLegacyRoot() {
        try {
            String value = LuaManager.getLuaCacheDir();
            return value == null || value.isBlank() ? null : Path.of(value);
        } catch (RuntimeException | LinkageError failure) {
            return null;
        }
    }

    private static Path smbModernRoot() {
        try {
            Method storage = ZomboidFileSystem.class.getMethod("getModStorageDir", String.class);
            Object folder = storage.invoke(ZomboidFileSystem.instance, STORAGE_ID);
            return folder instanceof String text && !text.isBlank() ? Path.of(text) : null;
        } catch (ReflectiveOperationException | RuntimeException | LinkageError absent) {
            return null;
        }
    }
}
