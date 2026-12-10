package com.simbaproduz.manager.runtime;

import com.simbaproduz.manager.runtime.stats.SmbClockHook;
import com.simbaproduz.manager.runtime.stats.SmbClockPage;
import com.simbaproduz.manager.runtime.stats.SmbClockPages;
import com.simbaproduz.manager.runtime.stats.SmbClockSnapshotParser;
import com.simbaproduz.manager.runtime.stats.SmbStatsMap;
import com.simbaproduz.manager.runtime.stats.SmbStatsStore;

import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Set;
import se.krka.kahlua.integration.annotations.LuaMethod;
import se.krka.kahlua.integration.expose.LuaJavaClassExposer;






public final class ManagerLuaBridge {

    private static final ManagerLuaBridge SURFACE = new ManagerLuaBridge();
    private static final Object INSTALL_LOCK = new Object();
    private static LuaJavaClassExposer installedExposer;
    private static volatile boolean enabled;

    private ManagerLuaBridge() {
    }

    static void install(Object rawExposer) {
        if (!(rawExposer instanceof LuaJavaClassExposer exposer)) {
            throw new IllegalArgumentException(
                    "SMB Manager Lua exposer type mismatch");
        }
        synchronized (INSTALL_LOCK) {
            if (installedExposer == exposer) {
                return;
            }
            exposer.exposeGlobalFunctions(SURFACE);
            installedExposer = exposer;
        }
    }

    static void setEnabled(boolean value) {
        enabled = value;
    }

    static boolean isEnabled() {
        return enabled;
    }

    @LuaMethod(name = "smbManagerResolveWorkshopIds", global = true)
    public String smbManagerResolveWorkshopIds(String contentRoot,
                                               String modIds) {
        if (!enabled) {
            return "error:inactive";
        }
        try {
            return "ok:" + ManagerWorkshopIndex.resolve(contentRoot, modIds);
        } catch (Throwable failure) {
            return "error:" + failure.getMessage();
        }
    }

    @LuaMethod(name = "smbManagerPreviewSettings", global = true)
    public String smbManagerPreviewSettings(String settingsFolder,
                                            String profile,
                                            String host,
                                            String user,
                                            String port,
                                            String remotePath) {
        if (!enabled) {
            return "error:inactive";
        }
        try {
            return "ok:" + ManagerDeployService.preview(settingsFolder,
                    profile, host, user, port, remotePath);
        } catch (Throwable failure) {
            return "error:" + failure.getMessage();
        }
    }

    @LuaMethod(name = "smbManagerRestartServer", global = true)
    public String smbManagerRestartServer(String host,
                                          String user,
                                          String port,
                                          String command) {
        if (!enabled) {
            return "error:inactive";
        }
        try {
            return "ok:" + ManagerDeployService.restart(host, user, port,
                    command);
        } catch (Throwable failure) {
            return "error:" + failure.getMessage();
        }
    }

    @LuaMethod(name = "smbManagerDeploySettings", global = true)
    public String smbManagerDeploySettings(String settingsFolder,
                                           String profile,
                                           String host,
                                           String user,
                                           String port,
                                           String remotePath) {
        if (!enabled) {
            return "error:inactive";
        }
        try {
            String summary = ManagerDeployService.deploy(settingsFolder,
                    profile, host, user, port, remotePath);
            return "ok:" + summary;
        } catch (Throwable failure) {
            return "error:" + failure.getMessage();
        }
    }

    @LuaMethod(name = "smbManagerDiagnosticsScan", global = true)
    public String smbManagerDiagnosticsScan(String zomboidRoot,
                                             String environment,
                                             String labels) {
        if (!enabled) {
            return "error:inactive";
        }
        try {
            Path root = ManagerDiagnosticsService.requireZomboidRoot(
                    zomboidRoot);
            return "ok:" + ManagerDiagnosticsService.scan(root,
                    environment, labels);
        } catch (Throwable failure) {
            return "error:" + failure.getMessage();
        }
    }

    @LuaMethod(name = "smbManagerDiagnosticsList", global = true)
    public String smbManagerDiagnosticsList(String zomboidRoot) {
        if (!enabled) {
            return "error:inactive";
        }
        try {
            Path root = ManagerDiagnosticsService.requireZomboidRoot(
                    zomboidRoot);
            return "ok:" + ManagerDiagnosticsService.listSummary(root);
        } catch (Throwable failure) {
            return "error:" + failure.getMessage();
        }
    }

    @LuaMethod(name = "smbManagerDiagnosticsRead", global = true)
    public String smbManagerDiagnosticsRead(String zomboidRoot, String name) {
        if (!enabled) {
            return "error:inactive";
        }
        try {
            Path root = ManagerDiagnosticsService.requireZomboidRoot(
                    zomboidRoot);
            return "ok:" + ManagerDiagnosticsService.read(root, name);
        } catch (Throwable failure) {
            return "error:" + failure.getMessage();
        }
    }

    @LuaMethod(name = "smbManagerIncidentContract", global = true)
    public String smbManagerIncidentContract() {
        return ManagerIncidentEvidenceService.contract();
    }

    @LuaMethod(name = "smbManagerIncidentRefresh", global = true)
    public String smbManagerIncidentRefresh(String zomboidRoot) {
        if (!enabled) {
            return "error:inactive";
        }
        try {
            return "ok:" + ManagerIncidentEvidenceService.poll(zomboidRoot);
        } catch (Throwable failure) {
            return "error:" + failure.getMessage();
        }
    }

    @LuaMethod(name = "smbManagerDiagnosticsScanStart", global = true)
    public String smbManagerDiagnosticsScanStart(String zomboidRoot,
                                                 String environment,
                                                 String labels) {
        if (!enabled) {
            return "error:inactive";
        }
        try {
            return "ok:" + ManagerIncidentEvidenceService.scanStart(
                    zomboidRoot, environment, labels);
        } catch (Throwable failure) {
            return "error:" + failure.getMessage();
        }
    }

    @LuaMethod(name = "smbManagerDiagnosticsScanState", global = true)
    public String smbManagerDiagnosticsScanState(String ticket) {
        if (!enabled) {
            return "error:inactive";
        }
        try {
            return "ok:" + ManagerIncidentEvidenceService.scanState(ticket);
        } catch (Throwable failure) {
            return "error:" + failure.getMessage();
        }
    }

    @LuaMethod(name = "smbManagerDiagnosticsScanResult", global = true)
    public String smbManagerDiagnosticsScanResult(String ticket) {
        if (!enabled) {
            return "error:inactive";
        }
        try {
            return ManagerIncidentEvidenceService.scanResult(ticket);
        } catch (Throwable failure) {
            return "error:" + failure.getMessage();
        }
    }

    @LuaMethod(name = "smbManagerDiagnosticsScanRows", global = true)
    public String smbManagerDiagnosticsScanRows(String ticket) {
        if (!enabled) {
            return "error:inactive";
        }
        try {
            return ManagerIncidentEvidenceService.scanRows(ticket);
        } catch (Throwable failure) {
            return "error:" + failure.getMessage();
        }
    }

    @LuaMethod(name = "smbManagerIncidentList", global = true)
    public String smbManagerIncidentList(String zomboidRoot,
                                         String sessionId) {
        if (!enabled) {
            return "error:inactive";
        }
        try {
            return ManagerIncidentEvidenceService.list(zomboidRoot, sessionId);
        } catch (Throwable failure) {
            return "error:" + failure.getMessage();
        }
    }

    







    @LuaMethod(name = "smbManagerStatsWords", global = true)
    public String smbManagerStatsWords(String blob) {
        if (!enabled) {
            return "error:inactive";
        }
        try {
            SmbClockHook.smbPublishWords(blob);
            return "ok:";
        } catch (Throwable failure) {
            return "error:" + failure.getMessage();
        }
    }

    @LuaMethod(name = "smbManagerWorkshopInstallTimestamp", global = true)
    public String smbManagerWorkshopInstallTimestamp(String workshopId) {
        if (!enabled) {
            return "error:inactive";
        }
        if (workshopId == null || !workshopId.matches("[0-9]{1,20}")) {
            return "error:workshop_id_invalid";
        }
        try {
            long id = Long.parseLong(workshopId);
            return "ok:" + ManagerWorkshopInstallService.timestamp(id);
        } catch (Throwable failure) {
            return "error:" + safeMessage(failure);
        }
    }

    @LuaMethod(name = "smbManagerWorkshopNotesRefresh", global = true)
    public String smbManagerWorkshopNotesRefresh(String requests) {
        if (!enabled) {
            return "error:inactive";
        }
        try {
            return "ok:" + ManagerWorkshopNotesService.request(requests);
        } catch (Throwable failure) {
            return "error:" + safeMessage(failure);
        }
    }

    





    @LuaMethod(name = "smbManagerStatsPublish", global = true)
    public String smbManagerStatsPublish(String values) {
        if (!enabled) {
            return "error:inactive";
        }
        try {
            SmbClockHook.smbPublish(SmbClockSnapshotParser.parse(values));
            return "ok:";
        } catch (Throwable failure) {
            return "error:" + failure.getMessage();
        }
    }

    





    @LuaMethod(name = "smbManagerStatsPage", global = true)
    public String smbManagerStatsPage(int index) {
        if (!enabled) {
            return "error:inactive";
        }
        try {
            java.util.List<SmbClockPage> pages = SmbClockPages.all();
            SmbClockHook.smbSetPage(index >= 0 && index < pages.size()
                    ? pages.get(index) : null);
            return "ok:" + (SmbClockHook.smbIsActive() ? "1" : "0");
        } catch (Throwable failure) {
            return "error:" + failure.getMessage();
        }
    }

    







    @LuaMethod(name = "smbManagerStatsIdentity", global = true)
    public String smbManagerStatsIdentity() {
        if (!enabled) {
            return "error:inactive";
        }
        try {
            return "ok:" + SmbStatsStore.smbNewId();
        } catch (Throwable failure) {
            return "error:" + failure.getMessage();
        }
    }

    






    @LuaMethod(name = "smbManagerStatsWrite", global = true)
    public String smbManagerStatsWrite(String key, String json) {
        if (!enabled) {
            return "error:inactive";
        }
        try {
            smbRequireCurrentPairSettled();
            return SmbStatsStore.smbWrite(key, json)
                    ? "ok:" : "error:write_refused";
        } catch (Throwable failure) {
            return "error:" + failure.getMessage();
        }
    }

    












    @LuaMethod(name = "smbManagerStatsList", global = true)
    public String smbManagerStatsList(String prefix) {
        if (!enabled) {
            return "error:inactive";
        }
        try {
            java.util.List<String> chaves = SmbStatsStore.smbList(prefix);
            return chaves.isEmpty()
                    ? "empty:" : "ok:" + String.join("\n", chaves);
        } catch (Throwable failure) {
            return "error:" + failure.getMessage();
        }
    }

    
    @LuaMethod(name = "smbManagerStatsRead", global = true)
    public String smbManagerStatsRead(String key) {
        if (!enabled) {
            return "error:inactive";
        }
        try {
            String found = SmbStatsStore.smbRead(key);
            return found == null ? "empty:" : "ok:" + found;
        } catch (Throwable failure) {
            return "error:" + failure.getMessage();
        }
    }

    







    @LuaMethod(name = "smbManagerStatsExplored", global = true)
    public String smbManagerStatsExplored() {
        if (!enabled) {
            return "error:inactive";
        }
        try {
            String medido = SmbStatsMap.smbExplored();
            return medido == null ? "empty:" : "ok:" + medido;
        } catch (Throwable failure) {
            return "error:" + failure.getMessage();
        }
    }

    @LuaMethod(name = "smbManagerIncidentPlain", global = true)
    public String smbManagerIncidentPlain(String zomboidRoot, String sessionId,
                                          String group, String vocabulary,
                                          String context) {
        if (!enabled) {
            return "error:inactive";
        }
        try {
            String plain = ManagerIncidentEvidenceService.plainByGroup(
                    zomboidRoot, sessionId, group, vocabulary, context);
            
            
            
            
            return plain.isEmpty() ? "empty:" : "ok:" + plain;
        } catch (Throwable failure) {
            return "error:" + failure.getMessage();
        }
    }

    @LuaMethod(name = "smbManagerIncidentShort", global = true)
    public String smbManagerIncidentShort(String zomboidRoot, String sessionId,
                                          String group, String labels,
                                          String context) {
        if (!enabled) {
            return "error:inactive";
        }
        try {
            String brief = ManagerIncidentEvidenceService.shortByGroup(
                    zomboidRoot, sessionId, group, labels, context);
            return brief.isEmpty() ? "empty:" : "ok:" + brief;
        } catch (Throwable failure) {
            return "error:" + failure.getMessage();
        }
    }

    @LuaMethod(name = "smbManagerIncidentRead", global = true)
    public String smbManagerIncidentRead(String zomboidRoot,
                                         String sessionId,
                                         String evidenceId) {
        if (!enabled) {
            return "error:inactive";
        }
        try {
            return ManagerIncidentEvidenceService.read(zomboidRoot, sessionId,
                    evidenceId);
        } catch (Throwable failure) {
            return "error:" + failure.getMessage();
        }
    }

    @LuaMethod(name = "smbManagerBackupStatus", global = true)
    public String smbManagerBackupStatus() {
        if (!enabled) {
            return "inactive";
        }
        try {
            smbRecoverPersistence();
            return "ready";
        } catch (Throwable failure) {
            return "error:" + failure.getMessage();
        }
    }

    






    @LuaMethod(name = "smbManagerWorldIdentity", global = true)
    public String smbManagerWorldIdentity(String absoluteSaveDir, String mode,
            String gameBuild, String modSetHash, String sandboxHash,
            String authority) {
        if (!enabled) {
            return "error:inactive";
        }
        try {
            smbRequireCurrentPairSettled();
            Path save = ManagerBackupService.requireExistingSave(
                    absoluteSaveDir);
            ManagerWorldIdentityService.Identity identity =
                    ManagerWorldIdentityService.ensure(save,
                            new ManagerWorldIdentityService.Hints(mode,
                                    gameBuild, modSetHash, sandboxHash,
                                    authority));
            return "ok:" + identity.worldId() + "|" + identity.branchId()
                    + "|" + identity.mode() + "|" + identity.saveFolder();
        } catch (Throwable failure) {
            return "error:" + failure.getMessage();
        }
    }

    




    @LuaMethod(name = "smbManagerWorldIdentityAdopt", global = true)
    public String smbManagerWorldIdentityAdopt(String absoluteSaveDir,
            String preferredWorldId, String mode, String gameBuild,
            String modSetHash, String sandboxHash, String authority) {
        if (!enabled) {
            return "error:inactive";
        }
        try {
            Path save = ManagerBackupService.requireExistingSave(
                    absoluteSaveDir);
            ManagerWorldIdentityService.Identity identity =
                    ManagerWorldIdentityService.adopt(save,
                            preferredWorldId,
                            new ManagerWorldIdentityService.Hints(mode,
                                    gameBuild, modSetHash, sandboxHash,
                                    authority));
            return "ok:" + identity.worldId() + "|" + identity.branchId()
                    + "|" + identity.mode() + "|" + identity.saveFolder();
        } catch (Throwable failure) {
            return "error:" + failure.getMessage();
        }
    }

    @LuaMethod(name = "smbManagerWorldIdentityStatus", global = true)
    public String smbManagerWorldIdentityStatus(String absoluteSaveDir) {
        if (!enabled) {
            return "error:inactive";
        }
        try {
            Path save = ManagerBackupService.requireExistingSave(
                    absoluteSaveDir);
            ManagerWorldIdentityService.Identity identity =
                    ManagerWorldIdentityService.read(save);
            if (identity == null) {
                return "empty:";
            }
            return "ok:" + identity.worldId() + "|" + identity.branchId()
                    + "|" + identity.mode() + "|" + identity.saveFolder();
        } catch (Throwable failure) {
            return "error:" + failure.getMessage();
        }
    }

    @LuaMethod(name = "smbManagerCharacterIdentity", global = true)
    public String smbManagerCharacterIdentity(String absoluteSaveDir,
            String worldId, String branchId, String fingerprint,
            double hours, String preferredCharacterId) {
        if (!enabled) {
            return "error:inactive";
        }
        try {
            Path save = ManagerBackupService.requireExistingSave(
                    absoluteSaveDir);
            ManagerCharacterIdentityService.Identity identity =
                    ManagerCharacterIdentityService.resolve(save, worldId,
                            branchId, fingerprint, hours,
                            preferredCharacterId);
            return "ok:" + identity.characterId() + "|"
                    + identity.generation() + "|" + identity.lastHours();
        } catch (Throwable failure) {
            return "error:" + safeMessage(failure);
        }
    }

    @LuaMethod(name = "smbManagerStatsPairState", global = true)
    public String smbManagerStatsPairState(String absoluteSaveDir) {
        if (!enabled) {
            return "error:inactive";
        }
        try {
            Path save = ManagerBackupService.requireExistingSave(
                    absoluteSaveDir);
            ManagerStatsPairStateService.State state =
                    ManagerStatsPairStateService.read(save);
            if (state == null) {
                return "empty:";
            }
            return "ok:" + state.state() + "|" + state.stamp() + "|"
                    + state.worldId() + "|" + state.branchId();
        } catch (Throwable failure) {
            return "error:" + safeMessage(failure);
        }
    }

    @LuaMethod(name = "smbManagerStatsPairLive", global = true)
    public String smbManagerStatsPairLive(String absoluteSaveDir) {
        if (!enabled) {
            return "error:inactive";
        }
        try {
            smbRequireCurrentPairSettled();
            Path save = ManagerBackupService.requireExistingSave(
                    absoluteSaveDir);
            ManagerStatsPairStateService.State state =
                    ManagerStatsPairStateService.markLive(save);
            return "ok:" + state.state();
        } catch (Throwable failure) {
            return "error:" + safeMessage(failure);
        }
    }

    



    public String smbManagerStatsCheckpointCreate(String stamp, String mode,
            String worldId, String branchId, String characterIdsCsv) {
        if (!enabled) {
            return "error:inactive";
        }
        try {
            ManagerStatsCheckpointService.Scope scope = checkpointScope(mode,
                    worldId, branchId, characterIdsCsv);
            ManagerStatsCheckpointService.Checkpoint checkpoint =
                    ManagerStatsCheckpointService.create(
                            SmbStatsStore.smbRootPath(),
                            checkpointHome(mode, worldId, branchId), stamp,
                            scope);
            return "ok:" + stamp + "|"
                    + (checkpoint.statsStale() ? "stats_stale"
                            : "stats_paired")
                    + "|" + checkpoint.entries().size();
        } catch (Throwable failure) {
            return "error:" + failure.getMessage();
        }
    }

    public String smbManagerStatsCheckpointStatus(String stamp, String mode,
            String worldId, String branchId, String characterIdsCsv) {
        if (!enabled) {
            return "error:inactive";
        }
        try {
            ManagerStatsCheckpointService.Scope scope = checkpointScope(mode,
                    worldId, branchId, characterIdsCsv);
            Path checkpoint = checkpointHome(mode, worldId, branchId)
                    .resolve(stamp);
            ManagerStatsCheckpointService.Checkpoint found =
                    ManagerStatsCheckpointService.read(checkpoint, scope);
            return "ok:" + (found.statsStale() ? "stats_stale"
                    : "stats_paired") + "|" + found.entries().size();
        } catch (java.nio.file.NoSuchFileException missing) {
            return "empty:";
        } catch (Throwable failure) {
            
            
            
            if (failure instanceof java.io.IOException
                    && (failure.getMessage() == null
                    || failure.getMessage().contains("not_found")
                    || failure.getMessage().contains("missing"))) {
                return "empty:";
            }
            return "error:" + failure.getMessage();
        }
    }

    




    public String smbManagerStatsCheckpointRestore(String stamp, String mode,
            String worldId, String branchId, String characterIdsCsv) {
        if (!enabled) {
            return "error:inactive";
        }
        try {
            ManagerStatsCheckpointService.Scope scope = checkpointScope(mode,
                    worldId, branchId, characterIdsCsv);
            Path checkpoint = checkpointHome(mode, worldId, branchId)
                    .resolve(stamp);
            ManagerStatsCheckpointService.RestoreResult result =
                    ManagerStatsCheckpointService.restore(
                            SmbStatsStore.smbRootPath(), checkpoint, scope);
            if (result.committed()) {
                return "ok:restored|" + result.changedKeys().size();
            }
            if (result.statsStale()) {
                return "ok:stats_stale";
            }
            return "error:" + result.reason();
        } catch (Throwable failure) {
            return "error:" + failure.getMessage();
        }
    }

    




    public String smbManagerBackupCreateCoordinated(String absoluteSaveDir,
            String mode, String worldId, String branchId,
            String characterIdsCsv) {
        if (!enabled) {
            return "error:inactive";
        }
        try {
            ManagerStatsCheckpointService.Scope scope = checkpointScope(mode,
                    worldId, branchId, characterIdsCsv);
            smbRecoverPersistence();
            Path save = ManagerBackupService.requireExistingSave(
                    absoluteSaveDir);
            ManagerCoordinatedPersistenceService.CreateResult created =
                    ManagerCoordinatedPersistenceService.create(save,
                            SmbStatsStore.smbRootPath(),
                            checkpointHome(mode, worldId, branchId), scope);
            String result = "ok:" + created.snapshot().getFileName() + "|"
                    + (created.statsPaired() ? "stats_paired"
                            : "stats_stale") + "|entries="
                    + created.statsEntries();
            if (created.statsStale() && created.reason() != null
                    && !created.reason().isBlank()) {
                result += "|reason=" + created.reason();
            }
            if (created.retentionPending()) {
                result += "|retention=pending";
            }
            return result;
        } catch (Throwable failure) {
            return "error:" + failure.getMessage();
        }
    }

    @LuaMethod(name = "smbManagerBackupCreateCoordinatedAuto", global = true)
    public String smbManagerBackupCreateCoordinatedAuto(
            String absoluteSaveDir) {
        if (!enabled) {
            return "error:inactive";
        }
        try {
            smbRecoverPersistence();
            Path save = ManagerBackupService.requireExistingSave(
                    absoluteSaveDir);
            ManagerWorldIdentityService.Identity identity =
                    ManagerWorldIdentityService.read(save);
            if (identity == null) {
                ManagerBackupService.SnapshotResult snapshot =
                        ManagerBackupService.createWithStatus(save);
                String legacy = "ok:" + snapshot.snapshot().getFileName()
                        + "|stats_stale|entries=0|reason=identity_missing";
                if (snapshot.retentionPending()) {
                    legacy += "|retention=pending";
                }
                return legacy;
            }
            ManagerStatsCheckpointService.Scope scope =
                    ManagerStatsCheckpointService.Scope.world(
                            identity.worldId(), identity.branchId());
            ManagerCoordinatedPersistenceService.CreateResult created =
                    ManagerCoordinatedPersistenceService.create(save,
                            SmbStatsStore.smbRootPath(), checkpointHome(
                                    identity.mode(), identity.worldId(),
                                    identity.branchId()), scope);
            String result = "ok:" + created.snapshot().getFileName() + "|"
                    + (created.statsPaired() ? "stats_paired"
                            : "stats_stale") + "|entries="
                    + created.statsEntries();
            if (created.statsStale() && created.reason() != null
                    && !created.reason().isBlank()) {
                result += "|reason=" + safeMessage(
                        new java.io.IOException(created.reason()));
            }
            if (created.retentionPending()) {
                result += "|retention=pending";
            }
            return result;
        } catch (Throwable failure) {
            return "error:" + safeMessage(failure);
        }
    }

    




    @LuaMethod(name = "smbManagerBackupRestoreCoordinated", global = true)
    public String smbManagerBackupRestoreCoordinated(String absoluteSaveDir,
            String stamp) {
        if (!enabled) {
            return "error:inactive";
        }
        try {
            if (smbWorldLoaded()) throw new java.io.IOException("restore_requires_main_menu");
            smbRecoverPersistence();
            Path save = ManagerBackupService.requireExistingSave(
                    absoluteSaveDir);
            Path snapshot = ManagerBackupService.resolveSnapshot(save, stamp);
            ManagerWorldIdentityService.Identity identity =
                    ManagerWorldIdentityService.read(snapshot);
            Path home = identity == null
                    ? SmbStatsStore.smbRootPath().resolve("legacy-checkpoints")
                    : checkpointHome(identity.mode(), identity.worldId(),
                            identity.branchId());
            ManagerCoordinatedPersistenceService.RestoreResult restored =
                    ManagerCoordinatedPersistenceService.restore(save, stamp,
                            SmbStatsStore.smbRootPath(), home);
            if (restored.rolledBack()) {
                return "error:rolled_back|" + safeMessage(
                        new java.io.IOException(restored.reason()));
            }
            return "ok:" + restored.safetyStamp() + "|"
                    + (restored.statsPaired() ? "stats_paired"
                            : "stats_stale");
        } catch (Throwable failure) {
            return "error:" + safeMessage(failure);
        }
    }

    @LuaMethod(name = "smbManagerSaveGameVerified", global = true)
    public String smbManagerSaveGameVerified() {
        if (!enabled) {
            return "error:inactive";
        }
        try {
            smbRequireCurrentPairSettled();
            Path save = ManagerSaveService.saveCurrent();
            return "ok:saved";
        } catch (Throwable failure) {
            return "error:" + failure.getMessage();
        }
    }

    @LuaMethod(name = "smbManagerBackupCreate", global = true)
    public String smbManagerBackupCreate(String absoluteSaveDir) {
        if (!enabled) {
            return "error:inactive";
        }
        try {
            smbRecoverPersistence();
            Path save = ManagerBackupService.requireExistingSave(
                    absoluteSaveDir);
            ManagerBackupService.SnapshotResult created =
                    ManagerBackupService.createWithStatus(save);
            String result = "ok:" + created.snapshot().getFileName();
            if (created.retentionPending()) {
                result += "|retention=pending";
            }
            return result;
        } catch (Throwable failure) {
            return "error:" + failure.getMessage();
        }
    }

    @LuaMethod(name = "smbManagerBackupList", global = true)
    public String smbManagerBackupList(String absoluteSaveDir) {
        if (!enabled) {
            return "error:inactive";
        }
        try {
            smbRecoverPersistence();
            Path save = ManagerBackupService.requireExistingSave(
                    absoluteSaveDir);
            List<Path> snapshots = ManagerBackupService.listSnapshotsForSave(
                    save);
            StringBuilder builder = new StringBuilder("ok:");
            for (int index = snapshots.size() - 1; index >= 0; index--) {
                if (builder.length() > 3) {
                    builder.append('|');
                }
                builder.append(snapshots.get(index).getFileName());
            }
            return builder.toString();
        } catch (Throwable failure) {
            return "error:" + failure.getMessage();
        }
    }

    @LuaMethod(name = "smbManagerBackupRestore", global = true)
    public String smbManagerBackupRestore(String absoluteSaveDir,
            String stamp) {
        if (!enabled) {
            return "error:inactive";
        }
        try {
            if (smbWorldLoaded()) throw new java.io.IOException("restore_requires_main_menu");
            smbRecoverPersistence();
            Path save = ManagerBackupService.requireExistingSave(
                    absoluteSaveDir);
            Path safety = ManagerBackupService.restore(save, stamp);
            return "ok:" + safety.getFileName();
        } catch (Throwable failure) {
            return "error:" + failure.getMessage();
        }
    }

    @LuaMethod(name = "smbManagerBackupHome", global = true)
    public String smbManagerBackupHome(String absoluteSaveDir) {
        if (!enabled) {
            return "error:inactive";
        }
        try {
            smbRecoverPersistence();
            Path save = ManagerBackupService.requireExistingSave(
                    absoluteSaveDir);
            Path home = ManagerBackupService.validatedSnapshotHome(save);
            return (Files.isDirectory(home, LinkOption.NOFOLLOW_LINKS)
                    ? "ok:" : "empty:") + home;
        } catch (Throwable failure) {
            return "error:" + failure.getMessage();
        }
    }

    private static ManagerStatsCheckpointService.Scope checkpointScope(
            String mode, String worldId, String branchId,
            String characterIdsCsv) throws java.io.IOException {
        Set<String> characters = new LinkedHashSet<>();
        if (characterIdsCsv != null && !characterIdsCsv.isBlank()) {
            for (String raw : characterIdsCsv.split(",")) {
                String id = raw.trim();
                if (!id.isEmpty()) {
                    characters.add(id);
                }
            }
        }
        try {
            
            
            return new ManagerStatsCheckpointService.Scope(worldId, branchId,
                    characters, false);
        } catch (IllegalArgumentException failure) {
            throw new java.io.IOException("stats_scope_invalid", failure);
        }
    }

    private static void smbRecoverPersistence() throws java.io.IOException {
        boolean loaded = smbWorldLoaded();
        if (loaded) ManagerBackupService.requireNoPendingRestore();
        else ManagerBackupService.recoverAll();
        ManagerCoordinatedPersistenceService.recoverAll(ManagerBackupService.saveRoot(),
                SmbStatsStore.smbRootPath(), loaded);
    }

    private static boolean smbWorldLoaded() {
        return zombie.GameWindow.isIngameState() || zombie.network.GameClient.client
                || zombie.network.GameServer.server;
    }

    private static void smbRequireCurrentPairSettled() throws java.io.IOException {
        if (!zombie.GameWindow.isIngameState()) return;
        ManagerBackupService.requireNoPendingRestore();
        String current = zombie.ZomboidFileSystem.instance.getCurrentSaveDir();
        Path save = ManagerBackupService.requireExistingSave(current);
        ManagerCoordinatedPersistenceService.recoverForSave(save, SmbStatsStore.smbRootPath(), true,
                java.util.List.of(save));
    }

    private static Path checkpointHome(String mode, String worldId,
            String branchId)
            throws java.io.IOException {
        if (worldId == null || !worldId.matches(
                "[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}")) {
            throw new java.io.IOException("stats_world_id_invalid");
        }
        if (branchId == null || !branchId.matches(
                "[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}")) {
            throw new java.io.IOException("stats_branch_id_invalid");
        }
        String tree = "solo".equalsIgnoreCase(mode) ? "solo" : "servers";
        return SmbStatsStore.smbRootPath().resolve(tree).resolve(worldId)
                .resolve("branches").resolve(branchId).resolve("checkpoints");
    }

    private static String safeMessage(Throwable failure) {
        String message = failure == null ? "unknown" : failure.getMessage();
        if (message == null || message.isBlank()) {
            return "unknown";
        }
        return message.replace('|', '/').replace('\r', ' ')
                .replace('\n', ' ');
    }
}
