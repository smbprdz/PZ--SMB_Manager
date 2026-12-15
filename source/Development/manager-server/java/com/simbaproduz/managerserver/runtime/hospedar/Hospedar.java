package com.simbaproduz.managerserver.runtime.hospedar;

import java.io.IOException;
import java.lang.management.ManagementFactory;
import java.nio.ByteBuffer;
import java.nio.charset.CharacterCodingException;
import java.nio.charset.Charset;
import java.nio.charset.CharsetEncoder;
import java.nio.charset.CodingErrorAction;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;

public final class Hospedar {
    public static final String TRAVA = "smb.zombiebuddy.hospedar";
    public static final int VERSAO = 1;
    public static final String MOD = "SMB_ManagerServer";
    public static final List<String> MODS_SMB = List.of("SMB_Tattoo", "SMB_GORE", "SMB_PED", "SMB_ManagerServer");
    static final String EU = MOD + " v" + VERSAO;
    static final String DESLIGADA = "off";
    static final List<String> AMBIENTE = List.of("JAVA_TOOL_OPTIONS", "_JAVA_OPTIONS", "JDK_JAVA_OPTIONS");
    static final List<String> REPASSA = List.of("allow_unsigned_mods", "verbosity");
    static final List<String> ZB_COOP = List.of("me.zed_0xff.zombie_buddy.CoopServerLaunch",
            "me.zed_0xff.zombie_buddy.CoopServerJvmArguments");
    static final String PASTA = "smb-hospedar-zb";
    static final String APROVACOES = "mod_approvals.json";
    static final int LIMITE = 1900;
    static final long TAMANHO_MAXIMO = 4L * 1024 * 1024;
    static final int PROFUNDIDADE = 32;
    private static final Object NULO = new Object();
    private static final String PREFIXO = "[SMB Host button] ";

    private Hospedar() {
    }

    public record Resultado(String valor, String linha) {
    }

    record Copia(List<String> entradas, Set<String> ids) {
    }

    private record Objeto(Map<String, Object> campos, int inicio, int fim) {
    }

    private record Numero(String texto) {
    }

    public static String candidatar() {
        try {
            Object dono = System.getProperties().compute(TRAVA, (chave, atual) -> atual == null
                    || (!DESLIGADA.equalsIgnoreCase(String.valueOf(atual).trim()) && versao(String.valueOf(atual)) < VERSAO)
                    ? EU : atual);
            String linha = EU.equals(dono) ? EU + " carries ZombieBuddy into the server of the Host button"
                    : DESLIGADA.equalsIgnoreCase(String.valueOf(dono).trim())
                    ? EU + ": the Host button bridge is turned off by the launch option -D" + TRAVA + "=" + DESLIGADA
                    : EU + " leaves the Host button to " + dono;
            avisar(linha);
            return linha;
        } catch (Throwable erro) {
            String linha = EU + " could not join the Host button bridge (" + erro.getClass().getSimpleName() + ")";
            avisar(linha);
            return linha;
        }
    }

    public static String coletor(String original) {
        try {
            Resultado resultado = agir(original, System.getProperty(TRAVA),
                    ManagementFactory.getRuntimeMXBean().getInputArguments(), System.getenv(), zombieBuddyLevaSozinho(),
                    Path.of(System.getProperty("java.io.tmpdir")), ProcessHandle.current().pid(), nativo(),
                    Path.of(System.getProperty("user.home")));
            if (resultado.linha() != null) {
                avisar(resultado.linha());
            }
            return resultado.valor();
        } catch (Throwable erro) {
            avisar(EU + ": hosted server command left as the game built it (" + erro.getClass().getSimpleName() + ")");
            return original;
        }
    }

    public static Resultado agir(String original, Object dono, List<String> doCliente, Map<String, String> ambiente,
            boolean zbLevaSozinho, Path temporaria, long pid, Charset charset, Path casa) {
        if (!EU.equals(dono)) {
            return new Resultado(original, null);
        }
        return decidir(original, doCliente, ambiente, zbLevaSozinho, temporaria, pid, charset, casa);
    }

    static Resultado decidir(String original, List<String> doCliente, Map<String, String> ambiente,
            boolean zbLevaSozinho, Path temporaria, long pid, Charset charset, Path casa) {
        if (zbLevaSozinho) {
            return nada(original, "ZombieBuddy carries itself into the hosted server");
        }
        for (String nome : AMBIENTE) {
            String valor = ambiente == null ? null : ambiente.get(nome);
            if (valor != null && !valor.isBlank()) {
                for (String parte : valor.trim().split("\\s+")) {
                    if (agente(parte) != null) {
                        return nada(original, "the hosted server inherits ZombieBuddy from " + nome);
                    }
                }
            }
        }
        String[] doJogo = null;
        for (String argumento : doCliente == null ? List.<String>of() : doCliente) {
            doJogo = agente(argumento);
            if (doJogo != null) {
                break;
            }
        }
        if (doJogo == null) {
            return nada(original, "this game was not started with ZombieBuddy on its Java command line");
        }
        if (original != null && original.startsWith("@")) {
            return nada(original, "the collector option is already an argument file");
        }
        Map<String, String> opcoesDoJogo = opcoes(doJogo[1]);
        String configurada = opcoesDoJogo.getOrDefault("config_dir", "").trim();
        Path arquivoDoJogador = (configurada.isEmpty() ? casa.resolve(".zombie_buddy") : Path.of(configurada))
                .resolve(APROVACOES);
        if (!Files.isRegularFile(arquivoDoJogador)) {
            return nada(original, "no ZombieBuddy approvals file at " + arquivoDoJogador);
        }
        Copia copia;
        try {
            copia = copiar(ler(arquivoDoJogador), MODS_SMB);
        } catch (IOException erro) {
            return nada(original, "could not read the ZombieBuddy approvals " + arquivoDoJogador + " ("
                    + erro.getClass().getSimpleName() + ")");
        } catch (IllegalArgumentException erro) {
            return nada(original, "the ZombieBuddy approvals " + arquivoDoJogador
                    + " are not in the expected format 2 (" + erro.getMessage() + ")");
        }
        if (copia.entradas().isEmpty()) {
            return nada(original, "no SMB Java mod is approved in " + arquivoDoJogador);
        }
        Path pasta = temporaria.resolve(PASTA);
        Path arquivo = pasta.resolve(pid + ".args");
        String opcoes = opcoesDoFilho(opcoesDoJogo, pasta);
        String agente = doJogo[0] + "=" + opcoes;
        CharsetEncoder codificador = charset.newEncoder();
        if (pasta.toString().indexOf(',') >= 0 || pasta.toString().indexOf('=') >= 0
                || opcoes.getBytes(charset).length > LIMITE || !codificador.canEncode(agente)
                || (original != null && !codificador.canEncode(original)) || !codificador.canEncode(arquivo.toString())) {
            return nada(original, "the ZombieBuddy options for the hosted server cannot be passed safely");
        }
        List<String> linhas = new ArrayList<>();
        linhas.add(aspas(agente));
        if (original != null) {
            linhas.add(aspas(original));
        }
        try {
            Files.createDirectories(pasta);
            gravar(pasta.resolve(APROVACOES), json(copia.entradas()).getBytes(StandardCharsets.UTF_8));
            gravar(arquivo, String.join(System.lineSeparator(), linhas).concat(System.lineSeparator()).getBytes(charset));
            arquivo.toFile().deleteOnExit();
        } catch (IOException | RuntimeException erro) {
            return nada(original, "could not write " + pasta + " (" + erro.getClass().getSimpleName() + ")");
        }
        return new Resultado("@" + arquivo, EU + ": added " + agente + " to the hosted server through " + arquivo
                + (original == null ? "" : ", keeping " + original) + "; it carries " + copia.entradas().size()
                + " approved SMB Java mod jar(s) " + copia.ids() + ", other Java mods stay off there");
    }

    private static Resultado nada(String original, String motivo) {
        return new Resultado(original, EU + ": " + motivo + "; the hosted server starts as the game built it");
    }

    static String[] agente(String argumento) {
        if (argumento == null) {
            return null;
        }
        String texto = argumento.trim();
        String baixo = texto.toLowerCase(Locale.ROOT);
        String resto;
        if (baixo.startsWith("-agentlib:")) {
            resto = texto.substring("-agentlib:".length());
            int igual = resto.indexOf('=');
            String nome = igual < 0 ? resto : resto.substring(0, igual);
            return nome.equalsIgnoreCase("zbNative") ? dividir(texto, "-agentlib:".length() + nome.length()) : null;
        }
        if (baixo.startsWith("-agentpath:")) {
            resto = texto.substring("-agentpath:".length());
            int igual = resto.indexOf('=');
            String caminho = igual < 0 ? resto : resto.substring(0, igual);
            return arquivo(caminho).toLowerCase(Locale.ROOT).startsWith("zbnative")
                    ? dividir(texto, "-agentpath:".length() + caminho.length()) : null;
        }
        if (baixo.startsWith("-javaagent:")) {
            resto = texto.substring("-javaagent:".length());
            int igual = resto.indexOf('=');
            String caminho = igual < 0 ? resto : resto.substring(0, igual);
            return arquivo(caminho).equalsIgnoreCase("ZombieBuddy.jar")
                    ? dividir(texto, "-javaagent:".length() + caminho.length()) : null;
        }
        return null;
    }

    private static String[] dividir(String texto, int fim) {
        String opcoes = fim < texto.length() && texto.charAt(fim) == '=' ? texto.substring(fim + 1) : "";
        return new String[] {texto.substring(0, fim), opcoes};
    }

    private static String arquivo(String caminho) {
        int barra = Math.max(caminho.lastIndexOf('/'), caminho.lastIndexOf('\\'));
        return caminho.substring(barra + 1);
    }

    static Map<String, String> opcoes(String doJogo) {
        Map<String, String> lidas = new LinkedHashMap<>();
        for (String parte : doJogo == null || doJogo.isEmpty() ? new String[0] : doJogo.split(",")) {
            String[] chaveValor = parte.split("=", 2);
            lidas.put(chaveValor[0].toLowerCase(Locale.ROOT), chaveValor.length > 1 ? chaveValor[1] : "");
        }
        return lidas;
    }

    static String opcoesDoFilho(Map<String, String> doJogo, Path pasta) {
        List<String> saida = new ArrayList<>();
        for (Map.Entry<String, String> par : doJogo.entrySet()) {
            if (REPASSA.contains(par.getKey())) {
                saida.add(par.getKey() + "=" + par.getValue());
            }
        }
        saida.add("config_dir=" + pasta);
        saida.add("policy=deny-new");
        return String.join(",", saida);
    }

    public static String aspas(String argumento) {
        return "\"" + argumento.replace("\\", "\\\\").replace("\"", "\\\"") + "\"";
    }

    static String ler(Path arquivo) throws IOException {
        if (Files.size(arquivo) > TAMANHO_MAXIMO) {
            throw new IllegalArgumentException("file too large");
        }
        try {
            String texto = StandardCharsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT)
                    .onUnmappableCharacter(CodingErrorAction.REPORT).decode(ByteBuffer.wrap(Files.readAllBytes(arquivo)))
                    .toString();
            return texto.startsWith("﻿") ? texto.substring(1) : texto;
        } catch (CharacterCodingException erro) {
            throw new IllegalArgumentException("not UTF-8");
        }
    }

    static Copia copiar(String texto, List<String> ids) {
        Leitor leitor = new Leitor(texto);
        Object raiz = leitor.ler(0);
        leitor.espacos();
        if (leitor.pos != texto.length()) {
            throw new IllegalArgumentException("text after the end");
        }
        if (!(raiz instanceof Objeto objeto)) {
            throw new IllegalArgumentException("the root is not an object");
        }
        if (!(objeto.campos().get("formatVersion") instanceof Numero versao) || !versao.texto().equals("2")) {
            throw new IllegalArgumentException("formatVersion is not 2");
        }
        if (!(objeto.campos().get("mods") instanceof List<?> lista)) {
            throw new IllegalArgumentException("mods is not a list");
        }
        List<String> entradas = new ArrayList<>();
        Set<String> achados = new LinkedHashSet<>();
        for (Object item : lista) {
            if (!(item instanceof Objeto entrada)) {
                throw new IllegalArgumentException("an entry of mods is not an object");
            }
            Object id = entrada.campos().get("id");
            Object hash = entrada.campos().get("jar_hash");
            Object decisao = entrada.campos().get("decision");
            if (!(id instanceof String) || !(hash instanceof String) || !((String) hash).matches("[0-9a-fA-F]{64}")
                    || !(decisao instanceof Boolean)) {
                throw new IllegalArgumentException("an entry of mods has no id, jar_hash or decision");
            }
            if (ids.contains(id) && Boolean.TRUE.equals(decisao)) {
                entradas.add(texto.substring(entrada.inicio(), entrada.fim()));
                achados.add((String) id);
            }
        }
        return new Copia(entradas, achados);
    }

    static String json(List<String> entradas) {
        StringBuilder saida = new StringBuilder("{\n  \"formatVersion\": 2,\n  \"mods\": [");
        for (int i = 0; i < entradas.size(); i++) {
            saida.append(i == 0 ? "\n    " : ",\n    ").append(entradas.get(i));
        }
        return saida.append(entradas.isEmpty() ? "]\n}\n" : "\n  ]\n}\n").toString();
    }

    private static void gravar(Path destino, byte[] bytes) throws IOException {
        Path novo = destino.resolveSibling(destino.getFileName() + ".novo");
        Files.write(novo, bytes);
        Files.move(novo, destino, StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE);
    }

    static int versao(String dono) {
        int marca = dono.lastIndexOf(" v");
        try {
            return marca < 0 ? 0 : Integer.parseInt(dono.substring(marca + 2).trim());
        } catch (NumberFormatException erro) {
            return 0;
        }
    }

    private static boolean zombieBuddyLevaSozinho() {
        for (String nome : ZB_COOP) {
            try {
                Class.forName(nome, false, ClassLoader.getSystemClassLoader());
                return true;
            } catch (ClassNotFoundException | LinkageError erro) {
                continue;
            }
        }
        return false;
    }

    private static Charset nativo() {
        String nome = System.getProperty("sun.jnu.encoding", System.getProperty("native.encoding"));
        try {
            return nome == null ? Charset.defaultCharset() : Charset.forName(nome);
        } catch (RuntimeException erro) {
            return Charset.defaultCharset();
        }
    }

    static void avisar(String texto) {
        System.out.println(PREFIXO + texto);
    }

    private static final class Leitor {
        private final String texto;
        private int pos;

        Leitor(String texto) {
            this.texto = texto;
        }

        void espacos() {
            while (pos < texto.length() && " \t\r\n".indexOf(texto.charAt(pos)) >= 0) {
                pos++;
            }
        }

        Object ler(int profundidade) {
            if (profundidade > PROFUNDIDADE) {
                throw new IllegalArgumentException("nested too deep");
            }
            espacos();
            if (pos >= texto.length()) {
                throw new IllegalArgumentException("unexpected end");
            }
            char letra = texto.charAt(pos);
            if (letra == '{') {
                return objeto(profundidade);
            }
            if (letra == '[') {
                return lista(profundidade);
            }
            if (letra == '"') {
                return cadeia();
            }
            if (letra == 't') {
                return literal("true", Boolean.TRUE);
            }
            if (letra == 'f') {
                return literal("false", Boolean.FALSE);
            }
            if (letra == 'n') {
                return literal("null", NULO);
            }
            return numero();
        }

        private Objeto objeto(int profundidade) {
            int inicio = pos;
            pos++;
            Map<String, Object> campos = new LinkedHashMap<>();
            espacos();
            if (pos < texto.length() && texto.charAt(pos) == '}') {
                pos++;
                return new Objeto(campos, inicio, pos);
            }
            while (true) {
                espacos();
                if (pos >= texto.length() || texto.charAt(pos) != '"') {
                    throw new IllegalArgumentException("a key is not a string at " + pos);
                }
                String chave = cadeia();
                espacos();
                esperar(':');
                Object valor = ler(profundidade + 1);
                if (campos.containsKey(chave)) {
                    throw new IllegalArgumentException("repeated key " + chave);
                }
                campos.put(chave, valor);
                espacos();
                if (pos < texto.length() && texto.charAt(pos) == ',') {
                    pos++;
                    continue;
                }
                esperar('}');
                return new Objeto(campos, inicio, pos);
            }
        }

        private List<Object> lista(int profundidade) {
            pos++;
            List<Object> itens = new ArrayList<>();
            espacos();
            if (pos < texto.length() && texto.charAt(pos) == ']') {
                pos++;
                return itens;
            }
            while (true) {
                itens.add(ler(profundidade + 1));
                espacos();
                if (pos < texto.length() && texto.charAt(pos) == ',') {
                    pos++;
                    continue;
                }
                esperar(']');
                return itens;
            }
        }

        private String cadeia() {
            pos++;
            StringBuilder saida = new StringBuilder();
            while (pos < texto.length()) {
                char letra = texto.charAt(pos++);
                if (letra == '"') {
                    return saida.toString();
                }
                if (letra < 0x20) {
                    throw new IllegalArgumentException("control character in a string");
                }
                if (letra != '\\') {
                    saida.append(letra);
                    continue;
                }
                if (pos >= texto.length()) {
                    break;
                }
                char escape = texto.charAt(pos++);
                switch (escape) {
                    case '"', '\\', '/' -> saida.append(escape);
                    case 'b' -> saida.append('\b');
                    case 'f' -> saida.append('\f');
                    case 'n' -> saida.append('\n');
                    case 'r' -> saida.append('\r');
                    case 't' -> saida.append('\t');
                    case 'u' -> {
                        if (pos + 4 > texto.length() || !texto.substring(pos, pos + 4).matches("[0-9a-fA-F]{4}")) {
                            throw new IllegalArgumentException("bad unicode escape");
                        }
                        saida.append((char) Integer.parseInt(texto.substring(pos, pos + 4), 16));
                        pos += 4;
                    }
                    default -> throw new IllegalArgumentException("bad escape");
                }
            }
            throw new IllegalArgumentException("unterminated string");
        }

        private Object literal(String palavra, Object valor) {
            if (!texto.startsWith(palavra, pos)) {
                throw new IllegalArgumentException("unexpected text at " + pos);
            }
            pos += palavra.length();
            return valor;
        }

        private Numero numero() {
            int inicio = pos;
            if (pos < texto.length() && texto.charAt(pos) == '-') {
                pos++;
            }
            int digitos = pos;
            while (pos < texto.length() && Character.isDigit(texto.charAt(pos)) && texto.charAt(pos) < 0x80) {
                pos++;
            }
            if (pos == digitos || (texto.charAt(digitos) == '0' && pos - digitos > 1)) {
                throw new IllegalArgumentException("bad number at " + inicio);
            }
            if (pos < texto.length() && texto.charAt(pos) == '.') {
                pos++;
                int fracao = pos;
                while (pos < texto.length() && texto.charAt(pos) >= '0' && texto.charAt(pos) <= '9') {
                    pos++;
                }
                if (pos == fracao) {
                    throw new IllegalArgumentException("bad number at " + inicio);
                }
            }
            if (pos < texto.length() && (texto.charAt(pos) == 'e' || texto.charAt(pos) == 'E')) {
                pos++;
                if (pos < texto.length() && (texto.charAt(pos) == '+' || texto.charAt(pos) == '-')) {
                    pos++;
                }
                int expoente = pos;
                while (pos < texto.length() && texto.charAt(pos) >= '0' && texto.charAt(pos) <= '9') {
                    pos++;
                }
                if (pos == expoente) {
                    throw new IllegalArgumentException("bad number at " + inicio);
                }
            }
            return new Numero(texto.substring(inicio, pos));
        }

        private void esperar(char letra) {
            if (pos >= texto.length() || texto.charAt(pos) != letra) {
                throw new IllegalArgumentException("expected " + letra + " at " + pos);
            }
            pos++;
        }
    }
}
