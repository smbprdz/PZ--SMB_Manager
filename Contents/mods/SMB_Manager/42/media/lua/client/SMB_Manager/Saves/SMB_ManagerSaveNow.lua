--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

if type(isServer) == "function" and isServer() then return end
require "ISUI/ISLabel"
require "SMB_Manager/SMB_ManagerRuntime"

SMBManager = SMBManager or {} -- Shared client namespace for the ModSelector extension.

local SMB_MANAGER_LABEL_HGT = getTextManager():getFontHeight(UIFont.Large) + 8 * 2 -- Vanilla main menu entry height.
local SMB_MANAGER_RESULT_HOLD = 4000 -- Milliseconds the result stays on the entry before it returns to idle.
local SMB_MANAGER_STATE = nil -- Current step of the deferred save so the menu can repaint before it blocks.
local SMB_MANAGER_LABEL = nil -- Entry currently showing the save state.
local SMB_MANAGER_RESULT_AT = 0 -- Timestamp of the last finished save.
local SMB_MANAGER_BUSY = false -- Reentrancy guard: the vanilla save repaints the UI while it runs.

local function smbSaveNowIsMultiplayer()
    if type(isClient) ~= "function" then
        return false
    end
    local reached, client = pcall(isClient)
    return reached and client == true
end

local function smbSaveNowCurrentFolder()
    if type(getCurrentSaveName) ~= "function" then
        return ""
    end
    local accepted, folder = pcall(getCurrentSaveName)
    if not accepted or type(folder) ~= "string" then
        return ""
    end
    return folder
end

local function smbSaveNowSetText(key, r, g, b)
    if not SMB_MANAGER_LABEL then
        return
    end
    SMB_MANAGER_LABEL.name = getText(key)
    SMB_MANAGER_LABEL.r = r
    SMB_MANAGER_LABEL.g = g
    SMB_MANAGER_LABEL.b = b
end

local function smbSaveNowCapture(statsCommitted)
    if not SMBManager.smbRuntimeBackupReady or not SMBManager.smbRuntimeBackupReady() then
        return false, "runtime_unavailable"
    end
    local folder = smbSaveNowCurrentFolder()
    if folder == "" then
        return false, "save_folder_unavailable"
    end
    local startedAt = getTimestampMs()
    local ok, payload
    if statsCommitted
            and type(SMBManager.smbRuntimeBackupCreateCoordinatedAuto)
            == "function" then
        ok, payload = SMBManager.smbRuntimeBackupCreateCoordinatedAuto(folder)
    else
        ok, payload = SMBManager.smbRuntimeBackupCreateAbsolute(folder)
        if ok then
            payload = tostring(payload) .. "|stats_stale"
        end
    end
    print("SMB Manager: session snapshot ok=" .. tostring(ok) .. " detail=" .. tostring(payload) .. " ms=" .. tostring(getTimestampMs() - startedAt) .. ".")
    return ok, payload
end

local function smbSaveNowRun()
    local saved, saveFailure = SMBManager.smbRuntimeSaveGameVerified()
    if not saved then
        print("SMB Manager: manual save failed detail=" .. tostring(saveFailure) .. ".")
        smbSaveNowSetText("UI_SMB_Manager_SaveFailed", 0.9, 0.35, 0.35)
        return
    end
    local statsCommitted = false
    if SMBManager.Stats
            and type(SMBManager.Stats.smbCommitManual) == "function" then
        statsCommitted = SMBManager.Stats.smbCommitManual() == true
    end
    local copied, copyFailure = smbSaveNowCapture(statsCommitted)
    if copied then
        if string.find(tostring(copyFailure), "stats_stale", 1, true) then
            smbSaveNowSetText("UI_SMB_Manager_SaveDoneStatsStale",
                0.9, 0.75, 0.3)
        elseif string.find(tostring(copyFailure), "retention=pending", 1,
                true) then
            smbSaveNowSetText("UI_SMB_Manager_SaveDoneRetentionPending",
                0.9, 0.75, 0.3)
        else
            smbSaveNowSetText("UI_SMB_Manager_SaveDone", 0.45, 0.9, 0.45)
        end
    else
        print("SMB Manager: verified save but snapshot failed detail=" .. tostring(copyFailure) .. ".")
        smbSaveNowSetText("UI_SMB_Manager_SaveNoCopy", 0.9, 0.85, 0.45)
    end
end

local function smbSaveNowTick()
    if SMB_MANAGER_BUSY then
        return
    end
    if SMB_MANAGER_STATE == "pending" then
        SMB_MANAGER_STATE = "running"
        return
    end
    if SMB_MANAGER_STATE == "running" then
        if not MainScreen or not MainScreen.instance
                or not MainScreen.instance.inGame then
            SMB_MANAGER_STATE = nil
            smbSaveNowSetText("UI_SMB_Manager_SaveFailed", 0.9, 0.35, 0.35)
            Events.OnPreUIDraw.Remove(smbSaveNowTick)
            return
        end
        SMB_MANAGER_BUSY = true
        SMB_MANAGER_STATE = "result"
        local accepted, failure = pcall(smbSaveNowRun)
        SMB_MANAGER_RESULT_AT = getTimestampMs()
        SMB_MANAGER_BUSY = false
        if not accepted then
            print("SMB Manager: manual save aborted detail=" .. tostring(failure) .. ".")
            smbSaveNowSetText("UI_SMB_Manager_SaveFailed", 0.9, 0.35, 0.35)
        end
        return
    end
    if SMB_MANAGER_STATE == "result"
            and getTimestampMs() - SMB_MANAGER_RESULT_AT >= SMB_MANAGER_RESULT_HOLD then
        smbSaveNowSetText("UI_SMB_Manager_SaveNow", 1, 1, 1)
        SMB_MANAGER_STATE = nil
        Events.OnPreUIDraw.Remove(smbSaveNowTick)
    end
end

local function smbSaveNowPressed()
    if SMB_MANAGER_STATE == "pending" or SMB_MANAGER_STATE == "running" then
        return
    end
    getSoundManager():playUISound("UIActivateMainMenuItem")
    if SMB_MANAGER_STATE ~= "result" then
        Events.OnPreUIDraw.Add(smbSaveNowTick)
    end
    smbSaveNowSetText("UI_SMB_Manager_Saving", 0.9, 0.9, 0.6)
    SMB_MANAGER_STATE = "pending"
end

local function smbSaveNowShiftBelow(screen, anchorY, amount)
    for _, child in pairs(screen.bottomPanel:getChildren()) do
        if child.Type == "ISLabel" and child:getY() >= anchorY then
            child:setY(child:getY() + amount)
        end
    end
    screen.bottomPanel:setHeight(screen.bottomPanel:getHeight() + amount)
end

function SMBManager.smbSaveNowEnhance(screen)
    if not screen or not screen.inGame or screen.smbSaveNowLabel then
        return
    end
    if smbSaveNowIsMultiplayer() then
        return
    end
    if not screen.bottomPanel or not screen.exitOption then
        return
    end
    if not SMBManager.smbRuntimeAvailable()
            or type(SMBManager.smbRuntimeSaveGameVerified) ~= "function" then
        return
    end
    local anchorY = screen.exitOption:getY()
    local label = ISLabel:new(screen.exitOption:getX(), anchorY, SMB_MANAGER_LABEL_HGT, getText("UI_SMB_Manager_SaveNow"), 1, 1, 1, 1, UIFont.Large, true)
    label.internal = "SMB_SAVE_NOW"
    label:initialise()
    smbSaveNowShiftBelow(screen, anchorY, SMB_MANAGER_LABEL_HGT)
    screen.bottomPanel:addChild(label)
    label:setWidth(screen.exitOption:getWidth())
    label:setWantMouseEvents(true)
    label.onMouseDown = smbSaveNowPressed
    label.fade = UITransition.new()
    label.fade:setFadeIn(false)
    label.prerender = MainScreen.prerenderBottomPanelLabel
    screen.smbSaveNowLabel = label
    SMB_MANAGER_LABEL = label
    SMB_MANAGER_STATE = nil
end

local function smbSaveNowOnGameStart()
    if MainScreen and MainScreen.instance then
        SMBManager.smbSaveNowEnhance(MainScreen.instance)
    end
end

Events.OnGameStart.Add(smbSaveNowOnGameStart)
