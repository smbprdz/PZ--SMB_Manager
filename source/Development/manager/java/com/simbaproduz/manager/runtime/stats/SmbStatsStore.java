package com.simbaproduz.manager.runtime.stats;

import java.io.IOException;
import java.nio.channels.FileChannel;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.nio.file.StandardOpenOption;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.UUID;
import java.util.stream.Stream;















public final class SmbStatsStore {

    
    private static final String ROOT = "SMB_Stats";

    




    private static final String KEY = "[A-Za-z0-9/_-]{1,180}";

    private SmbStatsStore() {
    }

    







    public static String smbNewId() {
        return UUID.randomUUID().toString();
    }

    
    private static Path smbRoot() {
        
        
        
        
        
        String home = zombie.ZomboidFileSystem.instance.getCacheDir();
        return Path.of(home, ROOT);
    }

    






    public static Path smbRootPath() {
        return smbRoot().toAbsolutePath().normalize();
    }

    private static Path smbResolve(String key) {
        if (key == null || !key.matches(KEY)) {
            return null;
        }
        Path root = smbRoot();
        Path target = root.resolve(key + ".json").normalize();
        
        
        
        return target.startsWith(root) ? target : null;
    }

    












    public static boolean smbWrite(String key, String json) {
        Path target = smbResolve(key);
        if (target == null || json == null || !smbLooksLikeRecord(json)) {
            return false;
        }
        Path temporary = null;
        try {
            Files.createDirectories(target.getParent());
            temporary = target.resolveSibling(
                    target.getFileName() + ".writing");
            byte[] bytes = json.getBytes(StandardCharsets.UTF_8);
            Files.write(temporary, bytes,
                    StandardOpenOption.CREATE,
                    StandardOpenOption.TRUNCATE_EXISTING,
                    StandardOpenOption.WRITE);
            try (FileChannel channel = FileChannel.open(temporary,
                    StandardOpenOption.WRITE)) {
                channel.force(true);
            }
            
            
            
            
            if (!java.util.Arrays.equals(Files.readAllBytes(temporary), bytes)) {
                Files.deleteIfExists(temporary);
                return false;
            }
            Files.move(temporary, target, StandardCopyOption.ATOMIC_MOVE,
                    StandardCopyOption.REPLACE_EXISTING);
            return true;
        } catch (IOException | RuntimeException failure) {
            
            
            
            if (temporary != null) {
                try {
                    Files.deleteIfExists(temporary);
                } catch (IOException ignored) {
                    
                }
            }
            return false;
        }
    }

    
    public static String smbRead(String key) {
        Path target = smbResolve(key);
        if (target == null || !Files.isRegularFile(target)) {
            return null;
        }
        try {
            
            
            
            if (Files.size(target) > 4L * 1024L * 1024L) {
                return null;
            }
            return Files.readString(target, StandardCharsets.UTF_8);
        } catch (IOException failure) {
            return null;
        }
    }

    



















    public static List<String> smbList(String prefix) {
        Path root = smbRoot();
        Path base = root;
        if (prefix != null && !prefix.isEmpty()) {
            if (!prefix.matches(KEY)) {
                return List.of();
            }
            base = root.resolve(prefix).normalize();
            if (!base.startsWith(root)) {
                return List.of();
            }
        }
        if (!Files.isDirectory(base)) {
            return List.of();
        }
        List<String> chaves = new ArrayList<>();
        try (Stream<Path> caminhos = Files.walk(base, LIST_DEPTH)) {
            for (Path achado : (Iterable<Path>) caminhos::iterator) {
                if (chaves.size() >= LIST_MAX) {
                    break;
                }
                if (!Files.isRegularFile(achado, LinkOption.NOFOLLOW_LINKS)) {
                    continue;
                }
                Path relativePath = root.relativize(achado);
                boolean checkpoint = false;
                for (Path component : relativePath) {
                    String name = component.toString();
                    if (name.equals("checkpoints")
                            || name.equals(".checkpoints")
                            || name.equals(".restore-safety")) {
                        checkpoint = true;
                        break;
                    }
                }
                if (checkpoint) {
                    continue;
                }
                String nome = achado.getFileName().toString();
                if (!nome.endsWith(".json")) {
                    continue;
                }
                String chave = relativePath.toString()
                        .replace('\\', '/');
                chave = chave.substring(0, chave.length() - ".json".length());
                
                
                
                if (chave.matches(KEY)) {
                    chaves.add(chave);
                }
            }
        } catch (IOException failure) {
            return List.of();
        }
        Collections.sort(chaves);
        return chaves;
    }

    
    private static final int LIST_MAX = 512;

    
    private static final int LIST_DEPTH = 8;

    









    static boolean smbLooksLikeRecord(String json) {
        String trimmed = json.trim();
        if (!trimmed.startsWith("{") || !trimmed.endsWith("}")
                || !trimmed.contains("\"schemaVersion\"")) {
            return false;
        }
        int depth = 0;
        boolean inString = false;
        boolean escaped = false;
        for (int i = 0; i < trimmed.length(); i++) {
            char c = trimmed.charAt(i);
            if (inString) {
                if (escaped) {
                    escaped = false;
                } else if (c == '\\') {
                    escaped = true;
                } else if (c == '"') {
                    inString = false;
                }
                continue;
            }
            if (c == '"') {
                inString = true;
            } else if (c == '{' || c == '[') {
                depth++;
            } else if (c == '}' || c == ']') {
                depth--;
                if (depth < 0) {
                    return false;
                }
            }
        }
        return depth == 0 && !inString;
    }
}
