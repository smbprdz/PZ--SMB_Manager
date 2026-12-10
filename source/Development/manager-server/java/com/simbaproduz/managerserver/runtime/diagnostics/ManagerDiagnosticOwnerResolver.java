package com.simbaproduz.managerserver.runtime.diagnostics;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.nio.file.attribute.BasicFileAttributes;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.List;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

import zombie.ZomboidFileSystem;

final class ManagerDiagnosticOwnerResolver {

    private static final Pattern TILEDEF_ERROR = Pattern.compile(
            "tiledef=([^\\s]+)\\s+(\\d+)\\s+file number must be from"
            + "\\s+(\\d+)\\s+to\\s+(\\d+)", Pattern.CASE_INSENSITIVE);
    private static final Pattern TILEDEF_LINE = Pattern.compile(
            "^\\s*tiledef\\s*=\\s*([^\\s]+)\\s+(\\d+)\\s*$",
            Pattern.CASE_INSENSITIVE);
    private static final Pattern WORKSHOP_PATH = Pattern.compile(
            "[\\\\/]content[\\\\/]108600[\\\\/](\\d+)"
            + "[\\\\/]mods[\\\\/]", Pattern.CASE_INSENSITIVE);
    private static final int MAX_FOLDERS = 4096;
    private static final int MAX_INFO_FILES = 32;
    private static final int MAX_INFO_LINES = 4096;
    private static final long MAX_INFO_BYTES = 1024L * 1024L;

    private ManagerDiagnosticOwnerResolver() {
    }

    static Owner resolve(String block) {
        List<String> folders = new ArrayList<>();
        try {
            ZomboidFileSystem.instance.getAllModFolders(folders);
        } catch (Throwable failure) {
            return null;
        }
        return resolve(block, folders);
    }

    static Owner resolve(String block, List<String> folders) {
        Matcher error = TILEDEF_ERROR.matcher(block == null ? "" : block);
        if (!error.find() || folders == null || folders.isEmpty()) {
            return null;
        }
        String tile = error.group(1);
        int number = integer(error.group(2));
        int minimum = integer(error.group(3));
        int maximum = integer(error.group(4));
        List<Owner> found = new ArrayList<>();
        int count = Math.min(MAX_FOLDERS, folders.size());
        for (int index = 0; index < count && found.size() < 2; index++) {
            String raw = folders.get(index);
            if (raw == null || raw.isBlank()) {
                continue;
            }
            Path folder;
            try {
                folder = Path.of(raw).toAbsolutePath().normalize();
                BasicFileAttributes attributes = Files.readAttributes(folder,
                        BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
                if (!attributes.isDirectory() || attributes.isSymbolicLink()) {
                    continue;
                }
            } catch (IOException | RuntimeException failure) {
                continue;
            }
            for (Path info : infoFiles(folder)) {
                Owner owner = read(info, folder, tile, number, minimum,
                        maximum);
                if (owner != null) {
                    found.add(owner);
                    break;
                }
            }
        }
        return found.size() == 1 ? found.get(0) : null;
    }

    private static List<Path> infoFiles(Path folder) {
        List<Path> files = new ArrayList<>();
        files.add(folder.resolve("mod.info"));
        files.add(folder.resolve("common").resolve("mod.info"));
        try (var children = Files.list(folder)) {
            children.filter(path -> plainDirectory(path)
                            && path.getFileName().toString().startsWith("42"))
                    .sorted(Comparator.comparing(Path::toString))
                    .limit(MAX_INFO_FILES - files.size())
                    .map(path -> path.resolve("mod.info"))
                    .forEach(files::add);
        } catch (IOException failure) {
            return files;
        }
        return files;
    }

    private static Owner read(Path info, Path folder, String tile, int number,
            int minimum, int maximum) {
        try {
            BasicFileAttributes attributes = Files.readAttributes(info,
                    BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
            if (!attributes.isRegularFile() || attributes.isSymbolicLink()
                    || attributes.size() > MAX_INFO_BYTES) {
                return null;
            }
            List<String> lines = Files.readAllLines(info,
                    StandardCharsets.UTF_8);
            if (lines.size() > MAX_INFO_LINES) {
                return null;
            }
            String name = "";
            String modId = "";
            for (int index = 0; index < lines.size(); index++) {
                String line = lines.get(index);
                if (line.startsWith("name=")) {
                    name = line.substring(5).trim();
                } else if (line.startsWith("id=")) {
                    modId = line.substring(3).trim();
                }
                Matcher declared = TILEDEF_LINE.matcher(line);
                if (declared.matches()
                        && declared.group(1).equalsIgnoreCase(tile)
                        && integer(declared.group(2)) == number) {
                    String display = !name.isBlank() ? name
                            : !modId.isBlank() ? modId
                            : folder.getFileName().toString();
                    String relative = folder.relativize(info).toString()
                            .replace('\\', '/');
                    Matcher workshop = WORKSHOP_PATH.matcher(
                            folder.toString());
                    String workshopId = workshop.find()
                            ? workshop.group(1) : "";
                    return new Owner(display, modId, workshopId,
                            folder.getFileName() + "/" + relative,
                            index + 1, tile, number, minimum, maximum);
                }
            }
        } catch (IOException | RuntimeException failure) {
            return null;
        }
        return null;
    }

    private static boolean plainDirectory(Path path) {
        try {
            BasicFileAttributes attributes = Files.readAttributes(path,
                    BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
            return attributes.isDirectory() && !attributes.isSymbolicLink();
        } catch (IOException failure) {
            return false;
        }
    }

    private static int integer(String value) {
        try {
            return Integer.parseInt(value);
        } catch (NumberFormatException failure) {
            return -1;
        }
    }

    record Owner(String display, String modId, String workshopId, String file,
            int line, String tile, int number, int minimum, int maximum) {

        static Owner loadLine(String modId) {
            return new Owner(modId, modId, "", "", 0, "", 0, 0, 0);
        }

        boolean fromLoadLine() {
            return tile.isEmpty() && file.isEmpty();
        }
    }
}
