package com.simbaproduz.managerserver.runtime;

import com.simbaproduz.managerserver.runtime.diagnostics.ManagerServerDiagnostics;
import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.lang.reflect.Method;
import java.net.URI;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.InvalidPathException;
import java.nio.file.Path;
import java.security.CodeSource;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.ArrayList;
import java.util.HexFormat;
import java.util.List;
import java.util.Set;
import java.util.TreeSet;
import se.krka.kahlua.integration.annotations.LuaMethod;
import zombie.Lua.LuaManager;
import zombie.network.GameServer;

public final class ManagerServerEntrada {

    private static final String MODULE_ID =
            "com.simbaproduz.managerserver";
    private static final String JAR_DO_JOGO = "projectzomboid.jar";
    private static final int MAX_INPUT_BYTES = 1_048_576;
    private static final String PACOTE_PACOTES = "zombie.network.packets.";
    private static final String TIPO_PACOTE = "zombie.network.PacketTypes$PacketType";
    private static final String TIPO_CONEXAO = "zombie.core.raknet.UdpConnection";
    private static final String[] PROCESSAR = {TIPO_PACOTE, TIPO_CONEXAO};
    private static final String[] SEM_PARAMETROS = {};
    private static final Alvo[] ALVOS = {
            new Alvo("moderacao", "zombie.commands.CommandBase", "Execute", SEM_PARAMETROS),
            new Alvo("moderacao", PACOTE_PACOTES + "BanUnbanUserActionPacket", "processServer", PROCESSAR),
            new Alvo("moderacao", PACOTE_PACOTES + "NetworkUserActionPacket", "processServer", PROCESSAR),
            new Alvo("inventario", "zombie.core.Transaction", "updateItem",
                    new String[] {"zombie.core.Transaction$TransactionEntry"}),
            new Alvo("inventario", PACOTE_PACOTES + "TradingUIAddItemPacket", "processServer", PROCESSAR),
            new Alvo("inventario", PACOTE_PACOTES + "TradingUIRemoveItemPacket", "processServer", PROCESSAR),
            new Alvo("inventario", PACOTE_PACOTES + "TradingUIUpdateStatePacket", "processServer", PROCESSAR),
            new Alvo("inventario", "zombie.core.TradingManager", "finishTrading",
                    new String[] {"zombie.characters.IsoPlayer"}),
            new Alvo("inventario", "zombie.core.TradingManager", "update", SEM_PARAMETROS),
            new Alvo("mundo", "zombie.core.BuildAction", "perform", SEM_PARAMETROS),
            new Alvo("mundo", PACOTE_PACOTES + "BuildActionPacket", "processServer", PROCESSAR),
            new Alvo("mundo", PACOTE_PACOTES + "SledgehammerDestroyPacket", "processServer", PROCESSAR),
            new Alvo("veiculo", PACOTE_PACOTES + "vehicle.VehicleEnterPacket", "processServer", PROCESSAR),
            new Alvo("veiculo", PACOTE_PACOTES + "vehicle.VehicleExitPacket", "processServer", PROCESSAR),
            new Alvo("veiculo", PACOTE_PACOTES + "vehicle.VehicleSwitchSeatPacket", "processServer", PROCESSAR)};
    private static final long ESPERA_BATIMENTO_NS = 90_000_000_000L;

    private static boolean iniciada;
    private static volatile boolean active;
    private static volatile boolean compatible;
    private static volatile boolean enabled;
    private static volatile boolean moderationTransformReady;
    private static volatile boolean inventoryTransformReady;
    private static volatile boolean worldTransformReady;
    private static volatile boolean vehicleTransformReady;
    private static volatile long inicioNs;
    private static volatile boolean avisouParado;
    private static volatile String motivo = "nao_iniciada";
    private static volatile String jogo = "";
    private static Boolean ultimoPedido;
    private static final ManagerServerQuitRequest quitRequest = new ManagerServerQuitRequest();
    private static final ManagerServerSaveRequest saveRequest = new ManagerServerSaveRequest();

    private ManagerServerEntrada() {
    }

    static synchronized void iniciar() {
        if (iniciada) {
            return;
        }
        iniciada = true;
        try {
            iniciarAgora();
        } catch (Throwable erro) {
            motivo = "entrada_" + erro.getClass().getSimpleName();
            avisar("parou na entrada: " + erro);
        }
    }

    /**
     * The Manager Server turns on by what the game has, not by the number of
     * the build: each group (moderation, inventory, world, vehicle) acts when
     * every game method its patches use is there with the same parameters, and
     * the watchdog then checks that the patches really act. The fingerprint of
     * the game JAR only goes to the log.
     */
    private static void iniciarAgora() {
        if (!GameServer.server) {
            motivo = "cliente";
            return;
        }
        Path jar = localizarJarDoJogo();
        jogo = impressaoDoJogo(jar);
        int grupos = conferirAlvos(jar);
        compatible = grupos > 0;
        if (!compatible) {
            motivo = "manager_server_game_profile_mismatch";
            avisar("parado: nenhum grupo tem todos os metodos que os patches usam nesta build do jogo");
            return;
        }
        active = true;
        enabled = false;
        motivo = "ativo";
    }

    private static String impressaoDoJogo(Path jar) {
        if (jar == null) {
            avisar("jar do jogo nao encontrado (so informacao)");
            return "desconhecido";
        }
        try {
            return sha256(jar);
        } catch (IOException | NoSuchAlgorithmException | RuntimeException erro) {
            avisar("nao li o jar do jogo " + jar + " (" + erro.getClass().getSimpleName() + "; so informacao)");
            return "desconhecido";
        }
    }

    private static int conferirAlvos(Path jar) {
        ClassLoader jogoCarregador = GameServer.class.getClassLoader();
        Set<String> faltando = new TreeSet<>();
        Set<String> grupos = new TreeSet<>();
        for (Alvo alvo : ALVOS) {
            grupos.add(alvo.grupo());
            if (!alvo.conferir(jogoCarregador)) {
                faltando.add(alvo.grupo());
                avisar("alvo ausente nesta build: " + alvo.descricao());
            }
        }
        moderationTransformReady = !faltando.contains("moderacao");
        inventoryTransformReady = !faltando.contains("inventario");
        worldTransformReady = !faltando.contains("mundo");
        vehicleTransformReady = !faltando.contains("veiculo");
        avisar("manager-server.module.activated moduleId=" + MODULE_ID + "; patches do ZombieBuddy; alvos conferidos: "
                + (ALVOS.length - contarFaltas()) + " de " + ALVOS.length + "; grupos com falta: "
                + (faltando.isEmpty() ? "nenhum" : faltando) + "; jar do jogo " + jar + " (" + jogo + ")");
        grupos.removeAll(faltando);
        return grupos.size();
    }

    private static int contarFaltas() {
        int faltas = 0;
        for (Alvo alvo : ALVOS) {
            if (!alvo.conferido()) {
                faltas++;
            }
        }
        return faltas;
    }

    static boolean moderacaoPronta() {
        return active && compatible && moderationTransformReady;
    }

    static boolean inventarioPronto() {
        return active && compatible && inventoryTransformReady;
    }

    static boolean mundoPronto() {
        return active && compatible && worldTransformReady;
    }

    static boolean veiculoPronto() {
        return active && compatible && vehicleTransformReady;
    }

    private static void vigiar() {
        if (!active || !compatible || inicioNs == 0) {
            return;
        }
        long batimentos = ManagerServerGanchos.batimentos();
        if (avisouParado) {
            if (batimentos > 0 && "patches_parados".equals(motivo)) {
                motivo = "ativo";
                avisar("os patches do ZombieBuddy voltaram a agir: " + batimentos + " batimentos");
            }
            return;
        }
        if (System.nanoTime() - inicioNs < ESPERA_BATIMENTO_NS || batimentos > 0) {
            return;
        }
        avisouParado = true;
        motivo = "patches_parados";
        avisar("os patches do ZombieBuddy nao estao agindo: nenhum batimento em 90 segundos de servidor no ar");
    }

    private static Path localizarJarDoJogo() {
        List<Path> candidatos = new ArrayList<>();
        try {
            CodeSource origem = GameServer.class.getProtectionDomain().getCodeSource();
            if (origem != null && origem.getLocation() != null) {
                URI endereco = origem.getLocation().toURI();
                candidatos.add(Path.of(endereco));
            }
        } catch (Exception erro) {
            candidatos.clear();
        }
        for (String item : System.getProperty("java.class.path", "").split(File.pathSeparator)) {
            Path caminho = caminho(item);
            if (caminho != null) {
                candidatos.add(caminho);
            }
        }
        candidatos.add(caminho(System.getProperty("user.dir", ".") + File.separator + JAR_DO_JOGO));
        for (Path candidato : candidatos) {
            if (candidato == null || candidato.getFileName() == null
                    || !candidato.getFileName().toString().equalsIgnoreCase(JAR_DO_JOGO)) {
                continue;
            }
            Path normal = candidato.toAbsolutePath().normalize();
            if (Files.isRegularFile(normal)) {
                return normal;
            }
        }
        return null;
    }

    private static Path caminho(String texto) {
        if (texto == null || texto.isBlank()) {
            return null;
        }
        try {
            return Path.of(texto.trim());
        } catch (InvalidPathException erro) {
            return null;
        }
    }

    private static String sha256(Path arquivo) throws IOException, NoSuchAlgorithmException {
        MessageDigest digest = MessageDigest.getInstance("SHA-256");
        byte[] buffer = new byte[64 * 1024];
        try (InputStream entrada = Files.newInputStream(arquivo)) {
            int lidos;
            while ((lidos = entrada.read(buffer)) >= 0) {
                digest.update(buffer, 0, lidos);
            }
        }
        return HexFormat.of().withUpperCase().formatHex(digest.digest());
    }

    private static void avisar(String texto) {
        System.out.println("[SMB Manager Server] " + texto);
    }

    private static boolean smbIsEnabled() {
        vigiar();
        return active && enabled;
    }

    @LuaMethod(name = "smbManagerServerLigar", global = true)
    public static boolean smbManagerServerLigar(boolean ligado, String origem) {
        synchronized (ManagerServerEntrada.class) {
            if (!active) {
                return false;
            }
            enabled = ligado;
            if (ligado && inicioNs == 0) {
                inicioNs = System.nanoTime();
                avisar("servidor no ar: o vigia dos patches conta 90 segundos a partir de agora; batimentos ate aqui "
                        + ManagerServerGanchos.batimentos());
            }
            if (ultimoPedido == null || ultimoPedido != ligado) {
                avisar("manager-server.module.gate moduleId=" + MODULE_ID + " enabled=" + ligado + " source="
                        + (origem == null ? "unknown" : origem));
            }
            ultimoPedido = ligado;
            return enabled == ligado;
        }
    }

    @LuaMethod(name = "smbManagerServerEntradaEstado", global = true)
    public static String smbManagerServerEntradaEstado() {
        vigiar();
        return "carregador=ZombieBuddy;ativo=" + active + ";compativel=" + compatible + ";ligado=" + enabled
                + ";motivo=" + motivo
                + ";moderacao=" + moderationTransformReady + ";inventario=" + inventoryTransformReady
                + ";mundo=" + worldTransformReady + ";veiculo=" + vehicleTransformReady + ";jogo=" + jogo
                + ";batimentos=" + ManagerServerGanchos.batimentos() + ";agiu=" + ManagerServerGanchos.resumo();
    }

    @LuaMethod(name = "smbManagerServerAuditSha256", global = true)
    public static String smbManagerServerAuditSha256(String input) {
        if (!active) {
            return "error:inactive";
        }
        if (input == null) {
            return "error:input_missing";
        }
        if (input.length() > MAX_INPUT_BYTES) {
            return "error:input_too_large";
        }
        byte[] bytes = input.getBytes(StandardCharsets.UTF_8);
        if (bytes.length > MAX_INPUT_BYTES) {
            return "error:input_too_large";
        }
        String digest;
        try {
            digest = HexFormat.of().withUpperCase().formatHex(
                    MessageDigest.getInstance("SHA-256").digest(bytes));
        } catch (NoSuchAlgorithmException | RuntimeException | LinkageError failure) {
            return "error:sha256_failed";
        }
        if (!digest.matches("[0-9A-F]{64}")) {
            return "error:sha256_invalid";
        }
        return digest;
    }

    @LuaMethod(name = "smbManagerServerRequestQuit", global = true)
    public static String smbManagerServerRequestQuit() {
        return quitRequest.smbRequest(smbIsEnabled());
    }

    @LuaMethod(name = "smbManagerServerRequestSave", global = true)
    public static String smbManagerServerRequestSave() {
        return saveRequest.smbRequest(smbIsEnabled());
    }

    @LuaMethod(name = "smbManagerServerSaveStamp", global = true)
    public static String smbManagerServerSaveStamp() {
        return saveRequest.smbStamp(smbIsEnabled());
    }

    @LuaMethod(name = "smbManagerServerAuditCheckpoint", global = true)
    public static String smbManagerServerAuditCheckpoint(String content) {
        if (!active) {
            return "error:inactive";
        }
        return ManagerServerAuditCheckpoint.smbWrite(content);
    }

    @LuaMethod(name = "smbManagerServerAuditWrite", global = true)
    public static String smbManagerServerAuditWrite(String path, String content, boolean append) {
        if (!active) {
            return "error:inactive";
        }
        return ManagerServerAuditWriter.smbWrite(path, content, append);
    }

    @LuaMethod(name = "smbManagerServerAuditFiles", global = true)
    public static ArrayList<String> smbManagerServerAuditFiles() {
        if (!active) {
            return null;
        }
        return ManagerServerStorage.smbAuditFiles();
    }

    @LuaMethod(name = "smbManagerServerAuditArchiveCreate", global = true)
    public static String smbManagerServerAuditArchiveCreate() {
        if (!smbIsEnabled()) {
            return "{\"error\":\"inactive\",\"operation\":\"create\",\"status\":\"error\"}";
        }
        return ManagerServerAuditArchive.smbCreate();
    }

    @LuaMethod(name = "smbManagerServerAuditArchiveVerify", global = true)
    public static String smbManagerServerAuditArchiveVerify(String archiveId) {
        if (!smbIsEnabled()) {
            return "{\"error\":\"inactive\",\"operation\":\"verify\",\"status\":\"error\"}";
        }
        return ManagerServerAuditArchive.smbVerify(archiveId);
    }

    @LuaMethod(name = "smbManagerServerAuditRestoreDrill", global = true)
    public static String smbManagerServerAuditRestoreDrill(String archiveId) {
        if (!smbIsEnabled()) {
            return "{\"error\":\"inactive\",\"operation\":\"restore\",\"status\":\"error\"}";
        }
        return ManagerServerAuditArchive.smbRestore(archiveId);
    }

    @LuaMethod(name = "smbManagerServerAuditRetentionStart", global = true)
    public static String smbManagerServerAuditRetentionStart(boolean dryRun) {
        if (!smbIsEnabled()) {
            return "error:inactive";
        }
        return ManagerServerAuditRetention.smbStart(dryRun);
    }

    @LuaMethod(name = "smbManagerServerAuditRetentionStatus", global = true)
    public static String smbManagerServerAuditRetentionStatus() {
        if (!smbIsEnabled()) {
            return "{\"state\":\"failed\",\"error\":\"inactive\"}";
        }
        return ManagerServerAuditRetention.smbStatus();
    }

    private static String smbServerRoot() {
        Path cache = Path.of(LuaManager.getLuaCacheDir()).toAbsolutePath().normalize();
        Path root = cache.getParent();
        return (root == null ? cache : root).toString();
    }

    @LuaMethod(name = "smbManagerServerErrorsRefresh", global = true)
    public static String smbManagerServerErrorsRefresh() {
        if (!smbIsEnabled()) {
            return "error:inactive";
        }
        try {
            return "ok:" + ManagerServerDiagnostics.refresh(smbServerRoot());
        } catch (Throwable failure) {
            return "error:" + failure.getMessage();
        }
    }

    @LuaMethod(name = "smbManagerServerErrorsScan", global = true)
    public static String smbManagerServerErrorsScan(String environment, String labels) {
        if (!smbIsEnabled()) {
            return "error:inactive";
        }
        try {
            return "ok:" + ManagerServerDiagnostics.scan(smbServerRoot(), environment, labels);
        } catch (Throwable failure) {
            return "error:" + failure.getMessage();
        }
    }

    @LuaMethod(name = "smbManagerServerErrorsList", global = true)
    public static String smbManagerServerErrorsList() {
        if (!smbIsEnabled()) {
            return "error:inactive";
        }
        try {
            return "ok:" + ManagerServerDiagnostics.list(smbServerRoot());
        } catch (Throwable failure) {
            return "error:" + failure.getMessage();
        }
    }

    @LuaMethod(name = "smbManagerServerErrorsRead", global = true)
    public static String smbManagerServerErrorsRead(String name) {
        if (!smbIsEnabled()) {
            return "error:inactive";
        }
        try {
            return "ok:" + ManagerServerDiagnostics.read(smbServerRoot(), name);
        } catch (Throwable failure) {
            return "error:" + failure.getMessage();
        }
    }

    @LuaMethod(name = "smbManagerServerErrorsPlain", global = true)
    public static String smbManagerServerErrorsPlain(String session, String group, String labels, String context) {
        if (!smbIsEnabled()) {
            return "error:inactive";
        }
        try {
            String plain = ManagerServerDiagnostics.plain(smbServerRoot(), session, group, labels, context);
            return plain.isEmpty() ? "empty:" : "ok:" + plain;
        } catch (Throwable failure) {
            return "error:" + failure.getMessage();
        }
    }

    @LuaMethod(name = "smbManagerServerErrorsShort", global = true)
    public static String smbManagerServerErrorsShort(String session, String group, String labels, String context) {
        if (!smbIsEnabled()) {
            return "error:inactive";
        }
        try {
            String brief = ManagerServerDiagnostics.brief(smbServerRoot(), session, group, labels, context);
            return brief.isEmpty() ? "empty:" : "ok:" + brief;
        } catch (Throwable failure) {
            return "error:" + failure.getMessage();
        }
    }

    @LuaMethod(name = "smbManagerServerSteamId", global = true)
    public static String smbManagerServerSteamId(Object player) {
        if (!smbIsEnabled()) {
            return "error:inactive";
        }
        return ManagerServerSteamIdentity.smbResolve(player);
    }

    @LuaMethod(name = "smbManagerServerQueueVehicleUpdate", global = true)
    public static String smbManagerServerQueueVehicleUpdate(Object vehicle) {
        if (!smbIsEnabled()) {
            return "error:inactive";
        }
        return ManagerServerVehiclePersistence.smbQueue(vehicle);
    }

    @LuaMethod(name = "smbManagerServerModerationPoll", global = true)
    public static String smbManagerServerModerationPoll() {
        if (!smbIsEnabled() || !moderationTransformReady) {
            return "error:inactive";
        }
        return ManagerServerModerationObserver.smbPoll();
    }

    @LuaMethod(name = "smbManagerServerModerationStatus", global = true)
    public static String smbManagerServerModerationStatus() {
        if (!smbIsEnabled() || !moderationTransformReady) {
            return "ready=0";
        }
        return ManagerServerModerationObserver.smbStatus();
    }

    @LuaMethod(name = "smbManagerServerModerationAck", global = true)
    public static boolean smbManagerServerModerationAck(String correlation) {
        if (!smbIsEnabled() || !moderationTransformReady) {
            return false;
        }
        return ManagerServerModerationObserver.smbAck(correlation);
    }

    @LuaMethod(name = "smbManagerServerInventoryPoll", global = true)
    public static String smbManagerServerInventoryPoll() {
        if (!smbIsEnabled() || !inventoryTransformReady) {
            return "error:inactive";
        }
        return ManagerServerInventoryObserver.smbPoll();
    }

    @LuaMethod(name = "smbManagerServerInventoryStatus", global = true)
    public static String smbManagerServerInventoryStatus() {
        if (!smbIsEnabled() || !inventoryTransformReady) {
            return "ready=0";
        }
        return ManagerServerInventoryObserver.smbStatus();
    }

    @LuaMethod(name = "smbManagerServerInventoryAck", global = true)
    public static boolean smbManagerServerInventoryAck(String correlation) {
        if (!smbIsEnabled() || !inventoryTransformReady) {
            return false;
        }
        return ManagerServerInventoryObserver.smbAck(correlation);
    }

    @LuaMethod(name = "smbManagerServerWorldPoll", global = true)
    public static String smbManagerServerWorldPoll() {
        if (!smbIsEnabled() || !worldTransformReady) {
            return "error:inactive";
        }
        return ManagerServerWorldObserver.smbPoll();
    }

    @LuaMethod(name = "smbManagerServerWorldStatus", global = true)
    public static String smbManagerServerWorldStatus() {
        if (!smbIsEnabled() || !worldTransformReady) {
            return "ready=0";
        }
        return ManagerServerWorldObserver.smbStatus();
    }

    @LuaMethod(name = "smbManagerServerWorldAck", global = true)
    public static boolean smbManagerServerWorldAck(String correlation) {
        if (!smbIsEnabled() || !worldTransformReady) {
            return false;
        }
        return ManagerServerWorldObserver.smbAck(correlation);
    }

    @LuaMethod(name = "smbManagerServerVehicleUsagePoll", global = true)
    public static String smbManagerServerVehicleUsagePoll() {
        if (!smbIsEnabled() || !vehicleTransformReady) {
            return "error:inactive";
        }
        return ManagerServerVehicleUsageObserver.smbPoll();
    }

    @LuaMethod(name = "smbManagerServerVehicleUsageStatus", global = true)
    public static String smbManagerServerVehicleUsageStatus() {
        if (!smbIsEnabled() || !vehicleTransformReady) {
            return "ready=0";
        }
        return ManagerServerVehicleUsageObserver.smbStatus();
    }

    @LuaMethod(name = "smbManagerServerVehicleUsageAck", global = true)
    public static boolean smbManagerServerVehicleUsageAck(String correlation) {
        if (!smbIsEnabled() || !vehicleTransformReady) {
            return false;
        }
        return ManagerServerVehicleUsageObserver.smbAck(correlation);
    }

    private record Alvo(String grupo, String classe, String metodo, String[] parametros, boolean[] resultado) {
        Alvo(String grupo, String classe, String metodo, String[] parametros) {
            this(grupo, classe, metodo, parametros, new boolean[1]);
        }

        boolean conferir(ClassLoader carregador) {
            try {
                Class<?> alvo = Class.forName(classe, false, carregador);
                for (Method candidato : alvo.getDeclaredMethods()) {
                    if (candidato.getName().equals(metodo) && parametrosIguais(candidato.getParameterTypes())) {
                        resultado[0] = true;
                        return true;
                    }
                }
            } catch (ClassNotFoundException | LinkageError erro) {
                return false;
            }
            return false;
        }

        boolean conferido() {
            return resultado[0];
        }

        String descricao() {
            return classe + "." + metodo;
        }

        private boolean parametrosIguais(Class<?>[] tipos) {
            if (tipos.length != parametros.length) {
                return false;
            }
            for (int indice = 0; indice < tipos.length; indice++) {
                if (!tipos[indice].getName().equals(parametros[indice])) {
                    return false;
                }
            }
            return true;
        }
    }
}
