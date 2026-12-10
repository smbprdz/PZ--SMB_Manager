--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

require "ISUI/ISModalDialog"
require "OptionScreens/LoadGameScreen"
require "SMB_Manager/SMB_ManagerRuntime"

SMBManager = SMBManager or {} -- Shared client namespace for the ModSelector extension.

local SMB_MANAGER_FONT_HGT_SMALL = getTextManager():getFontHeight(UIFont.Small) -- Vanilla small font metric.
local SMB_MANAGER_COPY_ROW_HGT = SMB_MANAGER_FONT_HGT_SMALL + 10 -- Height of a copy row, shorter than a save row.
local SMB_MANAGER_COPY_TEXT_X = 58 -- Text column of a copy row, indented under its save.
local SMB_MANAGER_COPY_MARK_X = 44 -- Column of the branch mark that ties the copy to its save.
local SMB_MANAGER_COPY_CACHE = {} -- Stamps per save folder, refreshed only when the save list is rebuilt.

local function smbCopiesFormatStamp(stamp)
    local year, month, day, hour, minute = string.match(stamp,
        "^(%d%d%d%d)(%d%d)(%d%d)T(%d%d)(%d%d)%d%dZ")
    if not year then
        return stamp
    end
    return day .. "/" .. month .. " " .. hour .. ":" .. minute
end

function SMBManager.smbCopiesIsCopyRow(item)
    return item ~= nil and item.item ~= nil and item.item.smbCopyOf ~= nil
end

function SMBManager.smbCopiesSelectedRow(screen)
    local item = screen.listbox and screen.listbox.items[screen.listbox.selected] or nil
    if SMBManager.smbCopiesIsCopyRow(item) then
        return item
    end
    return nil
end

function SMBManager.smbCopiesRefreshCache(screen)
    SMB_MANAGER_COPY_CACHE = {}
    if not SMBManager.smbRuntimeBackupReady or not SMBManager.smbRuntimeBackupReady() then
        return
    end
    for _, item in ipairs(screen.listbox.items or {}) do
        if not SMBManager.smbCopiesIsCopyRow(item) then
            local ok, stamps = SMBManager.smbRuntimeBackupList(item.text)
            SMB_MANAGER_COPY_CACHE[item.text] = ok and stamps or {}
        end
    end
end

function SMBManager.smbCopiesInject(screen)
    local source = screen.listbox.items or {}
    local rebuilt = {}
    for _, item in ipairs(source) do
        if not SMBManager.smbCopiesIsCopyRow(item) then
            rebuilt[#rebuilt + 1] = item
            for _, stamp in ipairs(SMB_MANAGER_COPY_CACHE[item.text] or {}) do
                rebuilt[#rebuilt + 1] = {
                    text = item.text .. "\31" .. stamp,
                    item = {
                        smbCopyOf = item.text,
                        smbStamp = stamp,
                        saveName = item.item.saveName,
                        gameMode = item.item.gameMode,
                        playerAlive = item.item.playerAlive,
                        activeMods = item.item.activeMods,
                        mapName = item.item.mapName,
                        players = item.item.players,
                        lastPlayed = item.item.lastPlayed,
                        worldVersion = item.item.worldVersion
                    },
                    height = SMB_MANAGER_COPY_ROW_HGT
                }
            end
        end
    end
    screen.listbox.items = rebuilt
    for index, item in ipairs(rebuilt) do
        item.index = index
    end
    if screen.listbox.selected > #rebuilt then
        screen.listbox.selected = #rebuilt > 0 and 1 or -1
    end
end

function SMBManager.smbCopiesDrawRow(list, y, item)
    local height = item.height or SMB_MANAGER_COPY_ROW_HGT
    if list.selected == item.index then
        list:drawRect(0, y, list:getWidth(), height - 1, 0.3, 0.35, 0.5, 0.75)
    elseif list.mouseoverselected == item.index and not list:isMouseOverScrollBar() then
        list:drawRect(1, y + 1, list:getWidth() - 2, height - 2, 0.6, 0.08, 0.08, 0.08)
    end
    list:drawText("|_", SMB_MANAGER_COPY_MARK_X, y + 2, 0.45, 0.55, 0.7, 0.9, UIFont.Small)
    list:drawText(getText("UI_SMB_Manager_CopyRow", smbCopiesFormatStamp(item.item.smbStamp)), SMB_MANAGER_COPY_TEXT_X, y + 4, 0.62, 0.74, 0.9, 0.9, UIFont.Small)
    list:drawRectBorder(0, y, list:getWidth(), height - 1, 0.35, list.borderColor.r, list.borderColor.g, list.borderColor.b)
    list.itemheightoverride[item.text] = height
    return y + height
end

local function smbCopiesMeasure(text)
    return SMBManager.smbModalMeasure(text)
end

function SMBManager.smbCopiesOnRestoreConfirm(screen, button)
    if not button or button.internal ~= "YES" then
        screen.smbCopiesPending = nil
        screen:setVisible(true, screen.joyfocus)
        return
    end
    local pending = screen.smbCopiesPending
    screen.smbCopiesPending = nil
    if not pending then
        screen:setVisible(true, screen.joyfocus)
        return
    end
    local ok, payload = SMBManager.smbRuntimeBackupRestoreCoordinated(
        pending.folder, pending.stamp)
    print("SMB Manager: copy restore ok=" .. tostring(ok) .. " detail=" .. tostring(payload) .. " stamp=" .. tostring(pending.stamp) .. ".")
    if ok then
        if SMBManager.smbSavesSetNotice then
            local stale = string.find(tostring(payload), "stats_stale", 1,
                true) ~= nil
            SMBManager.smbSavesSetNotice(screen,
                getText(stale and "UI_SMB_Manager_SavesRestoreDoneStatsStale"
                    or "UI_SMB_Manager_SavesRestoreDone"),
                stale and "warning" or false)
        end
        screen:setSaveGamesList()
    elseif SMBManager.smbSavesSetNotice then
        SMBManager.smbSavesSetNotice(screen,
            getText("UI_SMB_Manager_SavesRestoreFailed", tostring(payload)),
            true)
    end
    screen:setVisible(true, screen.joyfocus)
end

function SMBManager.smbCopiesRestoreSelected(screen)
    local item = SMBManager.smbCopiesSelectedRow(screen)
    if not item then
        return false
    end
    screen.smbCopiesPending = {folder = item.item.smbCopyOf, stamp = item.item.smbStamp}
    local text = getText("UI_SMB_Manager_CopyRestorePrompt", item.item.saveName, smbCopiesFormatStamp(item.item.smbStamp))
    local width, height, lines = smbCopiesMeasure(text)
    screen:setVisible(false)
    local modal = ISModalDialog:new(
        math.floor((getCore():getScreenWidth() - width) / 2),
        math.floor((getCore():getScreenHeight() - height) / 2),
        width, height, text, true, screen, SMBManager.smbCopiesOnRestoreConfirm)
    modal:initialise()
    modal.smbWrappedLines = lines
    modal.prerender = SMBManager.smbModalPrerenderCentered
    modal:addToUIManager()
    modal:setCapture(true)
    modal:bringToTop()
    return true
end

function SMBManager.smbCopiesSyncButtons(screen)
    if not screen.playButton then
        return
    end
    local isCopy = SMBManager.smbCopiesSelectedRow(screen) ~= nil
    local hasSelectedSaves = false
    for _ in pairs(screen.smbSavesSelected or {}) do
        hasSelectedSaves = true
        break
    end
    if isCopy then
        screen.playButton:setTitle(getText("UI_SMB_Manager_CopyRestore"))
        screen.playButton:setEnable(true)
    else
        screen.playButton:setTitle(getText("UI_btn_play"))
    end
    if screen.deleteButton then
        screen.deleteButton:setEnable(not isCopy or hasSelectedSaves)
    end
    if screen.configButton then
        screen.configButton:setEnable(not isCopy)
    end
    if screen.smbSavesBackupButton then
        screen.smbSavesBackupButton:setEnable(not isCopy or hasSelectedSaves)
    end
end
