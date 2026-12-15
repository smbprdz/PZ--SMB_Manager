--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

require "SMB_Manager/SMB_ManagerStorage"
SMBManager = SMBManager or {} -- Shared client namespace for the ModSelector extension.

local SMB_MANAGER_GATE_SOURCE = "SMB_Manager-client" -- Provenance recorded by the Java activation gate.
local SMB_MANAGER_RESTORE_MARK_FILE = "SMB_Manager_RestorePending.ini" -- Save being restored; left behind only when the game closes in the middle of a restore.
local SMB_MANAGER_CLOCK_CHECK_DELAY_MS = 20000 -- Time with the clock on screen before the clock patch must have acted.
local SMB_MANAGER_CLOCK_CHECK_FRAMES = 300 -- Frames drawn with the clock on screen before the clock patch is judged.
local SMB_MANAGER_CLOCK_NOTICE_WIDTH = 450 -- Width of the clock notice, the vanilla save notice one.
local SMB_MANAGER_CLOCK_NOTICE_HEIGHT = 120 -- Initial height of the clock notice; it grows with the text.
local SMB_ManagerClockNoticeShown = false -- The clock notice appears once per Lua lifecycle.
local SMB_ManagerClockCheckArmed = false -- The game started and the clock patch is judged once in this world.
local SMB_ManagerClockCheckAt = nil -- Timestamp after which the clock patch is checked, set when the clock is first on screen.
local SMB_ManagerClockFrames = 0 -- Frames drawn with the clock on screen since the check started.
local SMB_ManagerClockDrawsAtStart = nil -- Clock draw count read from the Java part when the check started.

local function smbRuntimeCall(name, ...)
    if type(_G[name]) ~= "function" then
        return false, "runtime_unavailable"
    end
    local accepted, result = pcall(_G[name], ...)
    if not accepted then
        return false, "runtime_call_failed"
    end
    if type(result) ~= "string" then
        return false, "runtime_result_invalid"
    end
    local status, payload = string.match(result, "^(%a+):?(.*)$")
    if status ~= "ok" and status ~= "empty" then
        return false, payload ~= "" and payload or status
    end
    return true, payload
end

function SMBManager.smbRuntimeInvoke(name, ...)
    return smbRuntimeCall(name, ...)
end

function SMBManager.smbRuntimeAvailable()
    return type(smbManagerLigar) == "function"
        and type(smbManagerBackupStatus) == "function"
        and type(smbManagerBackupCreate) == "function"
        and type(smbManagerBackupList) == "function"
        and type(smbManagerBackupRestore) == "function"
        and type(smbManagerSaveGameVerified) == "function"
end

function SMBManager.smbRuntimeIdentityAvailable()
    return type(smbManagerWorldIdentity) == "function"
        and type(smbManagerWorldIdentityAdopt) == "function"
        and type(smbManagerWorldIdentityStatus) == "function"
end

function SMBManager.smbRuntimeCharacterIdentityAvailable()
    return type(smbManagerCharacterIdentity) == "function"
end

function SMBManager.smbRuntimeCheckpointAvailable()
    return type(smbManagerStatsCheckpointCreate) == "function"
        and type(smbManagerStatsCheckpointStatus) == "function"
        and type(smbManagerStatsCheckpointRestore) == "function"
end

function SMBManager.smbRuntimeCoordinatedAvailable()
    return type(smbManagerBackupCreateCoordinatedAuto) == "function"
        and type(smbManagerBackupRestoreCoordinated) == "function"
end

function SMBManager.smbRuntimeStatsPairAvailable()
    return type(smbManagerStatsPairState) == "function"
        and type(smbManagerStatsPairLive) == "function"
end

function SMBManager.smbRuntimeBackupReady()
    if not SMBManager.smbRuntimeAvailable() then
        return false
    end
    local accepted, status = pcall(smbManagerBackupStatus)
    return accepted and status == "ready"
end

function SMBManager.smbRuntimeSetEnabled(enabled)
    if type(smbManagerLigar) ~= "function" then
        return false
    end
    local accepted, current = pcall(smbManagerLigar, enabled, SMB_MANAGER_GATE_SOURCE)
    if not accepted then
        print("SMB Manager: runtime gate error=" .. tostring(current) .. ".")
        return false
    end
    return current == enabled
end

function SMBManager.smbRuntimeBackupCreateAbsolute(absoluteSaveDir)
    if not absoluteSaveDir or absoluteSaveDir == "" then
        return false, "save_path_empty"
    end
    return smbRuntimeCall("smbManagerBackupCreate", absoluteSaveDir)
end

function SMBManager.smbRuntimeBackupCreateCoordinated(absoluteSaveDir, mode,
                                                      worldId, branchId,
                                                      characterIdsCsv)
    if not absoluteSaveDir or absoluteSaveDir == "" then
        return false, "save_path_empty"
    end
    if not mode or mode == "" or not worldId or worldId == ""
        or not branchId or branchId == "" or not characterIdsCsv
        or characterIdsCsv == "" then
        return false, "stats_scope_empty"
    end
    if type(smbManagerBackupCreateCoordinated) ~= "function" then
        return false, "runtime_checkpoint_unavailable"
    end
    return smbRuntimeCall("smbManagerBackupCreateCoordinated", absoluteSaveDir,
        mode, worldId, branchId, characterIdsCsv)
end

function SMBManager.smbRuntimeBackupCreateCoordinatedAuto(absoluteSaveDir)
    if not absoluteSaveDir or absoluteSaveDir == "" then
        return false, "save_path_empty"
    end
    if type(smbManagerBackupCreateCoordinatedAuto) ~= "function" then
        local ok, payload = SMBManager.smbRuntimeBackupCreateAbsolute(
            absoluteSaveDir)
        return ok, ok and tostring(payload) .. "|stats_stale" or payload
    end
    return smbRuntimeCall("smbManagerBackupCreateCoordinatedAuto",
        absoluteSaveDir)
end

function SMBManager.smbRuntimeWorldIdentity(absoluteSaveDir, mode, gameBuild,
                                             modSetHash, sandboxHash,
                                             authority)
    if not absoluteSaveDir or absoluteSaveDir == "" then
        return false, "save_path_empty"
    end
    return smbRuntimeCall("smbManagerWorldIdentity", absoluteSaveDir,
        mode or "solo", gameBuild or "", modSetHash or "", sandboxHash or "",
        authority or "local")
end

function SMBManager.smbRuntimeWorldIdentityAdopt(absoluteSaveDir,
                                                  preferredWorldId, mode,
                                                  gameBuild, modSetHash,
                                                  sandboxHash, authority)
    if not absoluteSaveDir or absoluteSaveDir == "" then
        return false, "save_path_empty"
    end
    if not preferredWorldId or preferredWorldId == "" then
        return false, "preferred_world_empty"
    end
    return smbRuntimeCall("smbManagerWorldIdentityAdopt", absoluteSaveDir,
        preferredWorldId, mode or "solo", gameBuild or "", modSetHash or "",
        sandboxHash or "", authority or "local")
end

function SMBManager.smbRuntimeWorldIdentityStatus(absoluteSaveDir)
    if not absoluteSaveDir or absoluteSaveDir == "" then
        return false, "save_path_empty"
    end
    return smbRuntimeCall("smbManagerWorldIdentityStatus", absoluteSaveDir)
end

function SMBManager.smbRuntimeCharacterIdentity(absoluteSaveDir, worldId,
        branchId, fingerprint, hours, preferredCharacterId)
    if not SMBManager.smbRuntimeCharacterIdentityAvailable() then
        return false, "runtime_character_identity_unavailable"
    end
    return smbRuntimeCall("smbManagerCharacterIdentity", absoluteSaveDir,
        worldId, branchId, fingerprint, tonumber(hours) or 0,
        preferredCharacterId or "")
end

function SMBManager.smbRuntimeStatsPairState(absoluteSaveDir)
    if not SMBManager.smbRuntimeStatsPairAvailable() then
        return false, "runtime_pair_state_unavailable"
    end
    return smbRuntimeCall("smbManagerStatsPairState", absoluteSaveDir)
end

function SMBManager.smbRuntimeStatsPairLive(absoluteSaveDir)
    if not SMBManager.smbRuntimeStatsPairAvailable() then
        return false, "runtime_pair_state_unavailable"
    end
    return smbRuntimeCall("smbManagerStatsPairLive", absoluteSaveDir)
end

function SMBManager.smbRuntimeStatsCheckpointCreate(stamp, mode, worldId,
                                                      branchId,
                                                      characterIdsCsv)
    if not SMBManager.smbRuntimeCheckpointAvailable() then
        return false, "runtime_checkpoint_unavailable"
    end
    return smbRuntimeCall("smbManagerStatsCheckpointCreate", stamp, mode,
        worldId, branchId, characterIdsCsv)
end

function SMBManager.smbRuntimeStatsCheckpointStatus(stamp, mode, worldId,
                                                      branchId,
                                                      characterIdsCsv)
    if not SMBManager.smbRuntimeCheckpointAvailable() then
        return false, "runtime_checkpoint_unavailable"
    end
    return smbRuntimeCall("smbManagerStatsCheckpointStatus", stamp, mode,
        worldId, branchId, characterIdsCsv)
end

function SMBManager.smbRuntimeStatsCheckpointRestore(stamp, mode, worldId,
                                                      branchId,
                                                      characterIdsCsv)
    if not SMBManager.smbRuntimeCheckpointAvailable() then
        return false, "runtime_checkpoint_unavailable"
    end
    return smbRuntimeCall("smbManagerStatsCheckpointRestore", stamp, mode,
        worldId, branchId, characterIdsCsv)
end

function SMBManager.smbRuntimeSaveGameVerified()
    if not SMBManager.smbRuntimeAvailable() then
        return false, "runtime_unavailable"
    end
    return smbRuntimeCall("smbManagerSaveGameVerified")
end

function SMBManager.smbRuntimeWorkshopInstallTimestamp(workshopID)
    if not workshopID or not tostring(workshopID):match("^%d+$") then
        return false, "workshop_id_invalid"
    end
    return smbRuntimeCall("smbManagerWorkshopInstallTimestamp",
        tostring(workshopID))
end

function SMBManager.smbRuntimeWorkshopNotesRefresh(requests)
    if not requests or requests == "" then
        return false, "workshop_notes_request_empty"
    end
    if type(smbManagerWorkshopNotesRefresh) ~= "function" then
        return false, "runtime_workshop_notes_unavailable"
    end
    return smbRuntimeCall("smbManagerWorkshopNotesRefresh", requests)
end

function SMBManager.smbRuntimeBackupCreate(saveFolder)
    if not saveFolder or saveFolder == "" then
        return false, "save_folder_empty"
    end
    return SMBManager.smbRuntimeBackupCreateCoordinatedAuto(
        getAbsoluteSaveFolderName(saveFolder))
end

function SMBManager.smbRuntimeBackupList(saveFolder)
    local ok, payload = smbRuntimeCall("smbManagerBackupList", getAbsoluteSaveFolderName(saveFolder))
    if not ok then
        return false, payload
    end
    local stamps = {}
    for stamp in string.gmatch(payload, "[^|]+") do
        stamps[#stamps + 1] = stamp
    end
    return true, stamps
end

local function smbRuntimeSaveKey(saveFolder)
    local normal = string.gsub(tostring(saveFolder or ""), "\\", "/")
    local mode, name = string.match(normal, "([^/]+)/([^/]+)/*$")
    if not mode then
        return nil
    end
    return mode .. "/" .. name
end

function SMBManager.smbRestoreMarkRead()
    local reader = SMBManagerStorage.smbReader(SMB_MANAGER_RESTORE_MARK_FILE)
    if not reader then
        return nil
    end
    local line = reader:readLine()
    reader:close()
    if line == nil or line == "" then
        return nil
    end
    return line
end

local function smbRuntimeRestoreMarkWrite(text)
    local writer = SMBManagerStorage.smbWriter(SMB_MANAGER_RESTORE_MARK_FILE)
    if not writer then
        return false
    end
    writer:write(text)
    writer:close()
    return true
end

local function smbRuntimeRestoreMarkBegin(saveFolder)
    local key = smbRuntimeSaveKey(saveFolder)
    if not key or not smbRuntimeRestoreMarkWrite(key) then
        return false
    end
    return SMBManager.smbRestoreMarkRead() == key
end

function SMBManager.smbRestoreMarkMatches(gameMode, saveName)
    local mark = SMBManager.smbRestoreMarkRead()
    return mark ~= nil and mark == smbRuntimeSaveKey(tostring(gameMode) .. "/" .. tostring(saveName))
end

function SMBManager.smbRestoreMarkClear()
    if SMBManager.smbRestoreMarkRead() == nil then
        return true
    end
    return smbRuntimeRestoreMarkWrite("")
end

function SMBManager.smbRuntimeBackupRestore(saveFolder, stamp)
    if not smbRuntimeRestoreMarkBegin(saveFolder) then
        return false, "restore_mark_unavailable"
    end
    local ok, payload = smbRuntimeCall("smbManagerBackupRestore", getAbsoluteSaveFolderName(saveFolder), stamp)
    smbRuntimeRestoreMarkWrite("")
    return ok, payload
end

function SMBManager.smbRuntimeBackupRestoreCoordinated(saveFolder, stamp)
    if not saveFolder or saveFolder == "" then
        return false, "save_folder_empty"
    end
    if type(smbManagerBackupRestoreCoordinated) ~= "function" then
        local ok, payload = SMBManager.smbRuntimeBackupRestore(saveFolder,
            stamp)
        return ok, ok and tostring(payload) .. "|stats_stale" or payload
    end
    if not smbRuntimeRestoreMarkBegin(saveFolder) then
        return false, "restore_mark_unavailable"
    end
    local ok, payload = smbRuntimeCall("smbManagerBackupRestoreCoordinated",
        getAbsoluteSaveFolderName(saveFolder), stamp)
    smbRuntimeRestoreMarkWrite("")
    return ok, payload
end

local function smbManagerRuntimeOnMainMenuEnter()
    if not SMBManager.smbRuntimeAvailable() then
        return
    end
    local enabled = SMBManager.smbRuntimeSetEnabled(true)
    if enabled and type(SMBManager.smbWorkshopRequestNotesRefresh) == "function" then
        SMBManager.smbWorkshopRequestNotesRefresh()
    end
end

local function smbManagerRuntimeStateField(name)
    if type(smbManagerEntradaEstado) ~= "function" then
        return nil
    end
    local accepted, state = pcall(smbManagerEntradaEstado)
    if not accepted or type(state) ~= "string" then
        return nil
    end
    return string.match(state, name .. "=([^;]*)")
end

local function smbManagerRuntimeShowNotice(text)
    if SMB_ManagerClockNoticeShown or ISModalRichText == nil then
        return false
    end
    SMB_ManagerClockNoticeShown = true
    local width = SMB_MANAGER_CLOCK_NOTICE_WIDTH
    local height = SMB_MANAGER_CLOCK_NOTICE_HEIGHT
    local rich = " <SIZE:medium> SMB Manager <LINE> <SIZE:small> <LINE> " .. text
    local notice = ISModalRichText:new(
        getCore():getScreenWidth() / 2 - width / 2,
        getCore():getScreenHeight() / 2 - height / 2,
        width, height, rich, false, nil, nil, nil, nil)
    notice:initialise()
    notice:addToUIManager()
    notice:setAlwaysOnTop(true)
    print("SMB Manager: clock notice shown.")
    return true
end

local function smbManagerRuntimeCheckClockAtMenu()
    local clock = smbManagerRuntimeStateField("relogio")
    if clock == nil or clock == "pronto" then
        return
    end
    smbManagerRuntimeShowNotice(getText("UI_SMB_Manager_ClockOff", clock))
end

local function smbManagerRuntimeClockVisible()
    if type(UIManager) ~= "table" or type(UIManager.getClock) ~= "function" then
        return false
    end
    local reached, clock = pcall(UIManager.getClock)
    if not reached or clock == nil or type(clock.isVisible) ~= "function" then
        return false
    end
    local seen, visible = pcall(clock.isVisible, clock)
    return seen and visible == true
end

local function smbManagerRuntimeClockFrameDrawn()
    if SMB_ManagerClockCheckAt ~= nil and smbManagerRuntimeClockVisible() then
        SMB_ManagerClockFrames = SMB_ManagerClockFrames + 1
    end
end

local function smbManagerRuntimeClockCheckStop()
    SMB_ManagerClockCheckArmed = false
    SMB_ManagerClockCheckAt = nil
    Events.OnPostUIDraw.Remove(smbManagerRuntimeClockFrameDrawn)
end

local function smbManagerRuntimeOnGameStart()
    if type(getTimestampMs) ~= "function" then
        return
    end
    SMB_ManagerClockCheckArmed = true
    SMB_ManagerClockCheckAt = nil
    SMB_ManagerClockFrames = 0
    SMB_ManagerClockDrawsAtStart = nil
    Events.OnPostUIDraw.Add(smbManagerRuntimeClockFrameDrawn)
end

local function smbManagerRuntimeOnPlayerUpdate()
    if not SMB_ManagerClockCheckArmed then
        return
    end
    if SMB_ManagerClockCheckAt == nil then
        if not smbManagerRuntimeClockVisible() then
            return
        end
        SMB_ManagerClockDrawsAtStart = smbManagerRuntimeStateField("quadros")
        if smbManagerRuntimeStateField("relogio") ~= "pronto" or SMB_ManagerClockDrawsAtStart == nil then
            smbManagerRuntimeClockCheckStop()
            return
        end
        SMB_ManagerClockCheckAt = getTimestampMs() + SMB_MANAGER_CLOCK_CHECK_DELAY_MS
        return
    end
    if getTimestampMs() < SMB_ManagerClockCheckAt or SMB_ManagerClockFrames < SMB_MANAGER_CLOCK_CHECK_FRAMES then
        return
    end
    local drawsAtStart = SMB_ManagerClockDrawsAtStart
    smbManagerRuntimeClockCheckStop()
    if smbManagerRuntimeStateField("relogio") == "pronto" and smbManagerRuntimeStateField("quadros") == drawsAtStart then
        smbManagerRuntimeShowNotice(getText("UI_SMB_Manager_ClockStalled"))
    end
end

local function smbManagerRuntimeOnMainMenuEnterNotice()
    local accepted, detail = pcall(smbManagerRuntimeCheckClockAtMenu)
    if not accepted then
        print("SMB Manager: clock notice failed: " .. tostring(detail))
    end
end

Events.OnMainMenuEnter.Add(smbManagerRuntimeOnMainMenuEnter)
Events.OnMainMenuEnter.Add(smbManagerRuntimeOnMainMenuEnterNotice)
Events.OnGameStart.Add(smbManagerRuntimeOnGameStart)
Events.OnPlayerUpdate.Add(smbManagerRuntimeOnPlayerUpdate)
