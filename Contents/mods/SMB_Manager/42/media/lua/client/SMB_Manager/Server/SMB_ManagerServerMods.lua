--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

require "ISUI/ISButton"
require "OptionScreens/ServerSettingsScreen"

SMBManager = SMBManager or {} -- Shared client namespace for the ModSelector extension.

local SMB_MANAGER_SERVER_ACTIVE_SET = "default" -- ActiveMods set the player curates on the solo mods screen.
local SMB_MANAGER_SERVER_SPACING = 10 -- Vanilla spacing around the action.
local SMB_MANAGER_SERVER_FONT_HGT = getTextManager():getFontHeight(UIFont.Small) -- Current small-font height.
local SMB_MANAGER_SERVER_BUTTON_HGT = math.max(SMB_MANAGER_SERVER_FONT_HGT + 6, 25) -- Vanilla button height on this screen.
local SMB_MANAGER_SERVER_PAGE_DEPTH = 6 -- How far up the parent chain the owning page is searched for.
local SMB_MANAGER_SERVER_TREE_DEPTH = 8 -- How deep the screen tree is walked to locate the vanilla mods panel.
local SMB_MANAGER_SERVER_PANEL_TYPE = "ServerSettingsScreenModsPanel" -- Vanilla mods panel inside an existing profile.
local SMB_MANAGER_SERVER_WINDOW_TYPE = "Page3.ChooseModsWindow" -- Vanilla mod picker shown while creating a profile.
local SMB_MANAGER_SERVER_BASE_MAP = "Muldraugh, KY" -- Base map the vanilla maps panel always offers, kept last by convention.
local SMB_MANAGER_SERVER_RESOLVE_BRIDGE = "smbManagerResolveWorkshopIds" -- Runtime entry point that reads the installed content folder.
local SMB_MANAGER_SERVER_PROTECTED_MODS = {SMB_ManagerServer = true, SMB_Runtime = true} -- Existing server siblings preserved during profile import.

local function smbServerModsActiveIDs()
    if type(ActiveMods) ~= "table" or type(ActiveMods.getById) ~= "function" then
        return nil
    end
    local reached, set = pcall(ActiveMods.getById, SMB_MANAGER_SERVER_ACTIVE_SET)
    if not reached or not set then
        return nil
    end
    local listed, mods = pcall(set.getMods, set)
    if not listed or not mods then
        return nil
    end
    local sized, count = pcall(mods.size, mods)
    if not sized then
        return nil
    end
    local ids = {}
    for index = 1, count do
        local read, modID = pcall(mods.get, mods, index - 1)
        if read and modID and tostring(modID) ~= "" then
            ids[#ids + 1] = tostring(modID)
        end
    end
    return ids
end

local function smbServerModsWorkshopIndex()
    local index = {}
    local listed, directories = pcall(getModDirectoryTable)
    if not listed or type(directories) ~= "table" then
        return index
    end
    for _, directory in ipairs(directories) do
        local read, info = pcall(getModInfo, directory)
        if read and info then
            local named, modID = pcall(info.getId, info)
            local asked, workshopID = pcall(info.getWorkshopID, info)
            local text = asked and workshopID and tostring(workshopID) or ""
            if named and modID and text ~= "" and text ~= "0" then
                index[tostring(modID)] = text
            end
        end
    end
    return index
end

local function smbServerModsAskRuntime(index, ids)
    local missing = {}
    for _, modID in ipairs(ids) do
        if not index[modID] then
            missing[#missing + 1] = modID
        end
    end
    if #missing == 0 or not SMBManager.smbRuntimeInvoke then
        return 0
    end
    local answered, payload = SMBManager.smbRuntimeInvoke(
        SMB_MANAGER_SERVER_RESOLVE_BRIDGE, "", table.concat(missing, ";"))
    if not answered or not payload then
        print("SMB Manager: workshop resolver unavailable detail=" .. tostring(payload) .. ".")
        return 0
    end
    local added = 0
    for pair in string.gmatch(tostring(payload), "[^;]+") do
        local modID, number = string.match(pair, "^(.-)=(%d+)$")
        if modID and number and not index[modID] then
            index[modID] = number
            added = added + 1
        end
    end
    return added
end

local function smbServerModsWorkshopIDs(ids)
    local index = smbServerModsWorkshopIndex()
    smbServerModsAskRuntime(index, ids)
    local ordered = {}
    local seen = {}
    local eligible = {}
    local seenMods = {}
    local orphans = {}
    for _, modID in ipairs(ids) do
        local text = ""
        local found, info = pcall(getModInfoByID, modID)
        if found and info then
            local asked, workshopID = pcall(info.getWorkshopID, info)
            text = asked and workshopID and tostring(workshopID) or ""
        end
        if text == "" or text == "0" then
            text = index[modID] or ""
        end
        if text ~= "" and text ~= "0" then
            if not seen[text] then
                seen[text] = true
                ordered[#ordered + 1] = text
            end
            if not seenMods[modID] then
                seenMods[modID] = true
                eligible[#eligible + 1] = modID
            end
        else
            orphans[#orphans + 1] = modID
        end
    end
    return ordered, orphans, eligible
end

local function smbServerModsMapState(ids)
    local ordered = {}
    local seen = {}
    local spawnRegions = {}
    local seenSpawn = {}
    for _, modID in ipairs(ids) do
        local listed, folders = pcall(getMapFoldersForMod, modID)
        if listed and folders and type(folders.size) == "function" then
            local sized, count = pcall(folders.size, folders)
            if sized then
                for index = 1, count do
                    local read, folder = pcall(folders.get, folders, index - 1)
                    local text = read and folder and tostring(folder) or ""
                    if text ~= "" and text ~= SMB_MANAGER_SERVER_BASE_MAP and not seen[text] then
                        seen[text] = true
                        ordered[#ordered + 1] = text
                    end
                    if text ~= "" and type(spawnpointsExistsForMod) == "function" then
                        local checked, exists = pcall(spawnpointsExistsForMod, modID, text)
                        if checked and exists and not seenSpawn[text] then
                            seenSpawn[text] = true
                            spawnRegions[#spawnRegions + 1] = {
                                name = text,
                                file = "media/maps/" .. text .. "/spawnpoints.lua"
                            }
                        end
                    end
                end
            end
        end
    end
    ordered[#ordered + 1] = SMB_MANAGER_SERVER_BASE_MAP
    return ordered, spawnRegions
end

local function smbServerModsReadSpawnRegions(settings)
    local counted, count = pcall(settings.getNumSpawnRegions, settings)
    if not counted or type(count) ~= "number" then
        return nil
    end
    local rows = {}
    for index = 1, count do
        local named, name = pcall(settings.getSpawnRegionName, settings, index - 1)
        local filed, file = pcall(settings.getSpawnRegionFile, settings, index - 1)
        if not named or not filed then
            return nil
        end
        rows[#rows + 1] = {name = tostring(name or ""), file = tostring(file or "")}
    end
    return rows
end

local function smbServerModsSameSpawnRegions(left, right)
    if not left or not right or #left ~= #right then
        return false
    end
    for index, row in ipairs(left) do
        if row.name ~= right[index].name or row.file ~= right[index].file then
            return false
        end
    end
    return true
end

local function smbServerModsMergeSpawnRegions(previous, additions, blocked)
    local merged = {}
    local seen = {}
    for _, row in ipairs(previous) do
        if row.file == "" or not blocked[row.file] then
            merged[#merged + 1] = {name = row.name, file = row.file}
        end
        if row.file ~= "" and not blocked[row.file] then
            seen[row.file] = true
        end
    end
    for _, row in ipairs(additions) do
        if row.file ~= "" and not seen[row.file] then
            seen[row.file] = true
            merged[#merged + 1] = {name = row.name, file = row.file}
        end
    end
    return merged
end

local function smbServerModsWriteSpawnRegions(settings, rows)
    local cleared = pcall(settings.clearSpawnRegions, settings)
    if not cleared then
        return false
    end
    for _, row in ipairs(rows) do
        local added = pcall(settings.addSpawnRegion, settings, row.name, row.file)
        if not added then
            return false
        end
    end
    local observed = smbServerModsReadSpawnRegions(settings)
    return smbServerModsSameSpawnRegions(rows, observed)
end

local function smbServerModsFindPage(panel)
    local node = panel
    for _ = 1, SMB_MANAGER_SERVER_PAGE_DEPTH do
        if not node then
            return nil
        end
        if type(node.customui) == "table" then
            return node
        end
        node = node.parent
    end
    return nil
end

local function smbServerModsOption(settings, name)
    local options = settings:getServerOptions()
    if not options then
        return nil
    end
    local found, option = pcall(options.getOptionByName, options, name)
    if not found or not option then
        return nil
    end
    return option
end

local function smbServerModsPreserveConfiguredSiblings(settings, ids)
    local found, option = pcall(smbServerModsOption, settings, "Mods")
    if not found or not option then
        return nil
    end
    local read, previous = pcall(option.getValueAsString, option)
    if not read or type(previous) ~= "string" then
        return nil
    end
    local protected = {}
    local kept = {}
    local seen = {}
    for _, modID in ipairs(ids) do
        seen[modID] = true
    end
    for modID in string.gmatch(tostring(previous), "[^;]+") do
        if SMB_MANAGER_SERVER_PROTECTED_MODS[modID] then
            protected[modID] = true
            if not seen[modID] then
                seen[modID] = true
                ids[#ids + 1] = modID
                kept[#kept + 1] = modID
            end
        end
    end
    return ids, protected, kept
end

local function smbServerModsFill(host, ids)
    host.listbox:clear()
    for _, modID in ipairs(ids) do
        local added = pcall(host.addModToList, host, modID)
        if not added then
            return false
        end
    end
    local restored = {}
    for _, row in ipairs(host.listbox.items or {}) do
        local modID = row.item and row.item.modID or nil
        if modID then
            restored[#restored + 1] = tostring(modID)
        end
    end
    if #restored ~= #ids then
        return false
    end
    for index, modID in ipairs(ids) do
        if restored[index] ~= modID then
            return false
        end
    end
    return true
end

local function smbServerModsPanelIDs(panel)
    local ids = {}
    for _, row in ipairs(panel.listbox and panel.listbox.items or {}) do
        local modID = row.item and row.item.modID or nil
        if modID then
            ids[#ids + 1] = tostring(modID)
        end
    end
    return ids
end

local function smbServerModsSameSequence(left, right)
    if #left ~= #right then
        return false
    end
    for index, value in ipairs(left) do
        if right[index] ~= value then
            return false
        end
    end
    return true
end

local function smbServerModsBuildTransaction(settings, values, spawnRegions, blocked)
    local previousSpawn = smbServerModsReadSpawnRegions(settings)
    if not previousSpawn then
        return nil
    end
    local nextSpawn = smbServerModsMergeSpawnRegions(previousSpawn, spawnRegions,
        blocked or {})
    local transaction = {
        rows = {},
        applied = 0,
        spawnPrevious = previousSpawn,
        spawnNext = nextSpawn,
        spawnChanged = not smbServerModsSameSpawnRegions(previousSpawn, nextSpawn),
        spawnApplied = false
    }
    for _, name in ipairs({"Mods", "WorkshopItems", "Map"}) do
        local option = smbServerModsOption(settings, name)
        if not option then
            return nil
        end
        local read, previous = pcall(option.getValueAsString, option)
        local valid, accepted = pcall(option.isValidString, option,
            values[name])
        if not read or not valid or accepted ~= true then
            return nil
        end
        transaction.rows[#transaction.rows + 1] = {
            option = option,
            previous = tostring(previous or ""),
            next = values[name]
        }
    end
    return transaction
end

local function smbServerModsRollbackTransaction(transaction)
    local restored = true
    if transaction.spawnApplied then
        if not smbServerModsWriteSpawnRegions(transaction.settings,
                transaction.spawnPrevious) then
            restored = false
        end
        transaction.spawnApplied = false
    end
    for index = transaction.applied, 1, -1 do
        local row = transaction.rows[index]
        local written = pcall(row.option.parse, row.option, row.previous)
        local read, current = pcall(row.option.getValueAsString, row.option)
        if not written or not read or tostring(current or "") ~= row.previous then
            restored = false
        end
    end
    transaction.applied = 0
    return restored
end

local function smbServerModsCommitTransaction(transaction)
    for index, row in ipairs(transaction.rows) do
        transaction.applied = index
        local written = pcall(row.option.parse, row.option, row.next)
        local read, current = pcall(row.option.getValueAsString, row.option)
        if not written or not read or tostring(current or "") ~= row.next then
            smbServerModsRollbackTransaction(transaction)
            return false
        end
    end
    if transaction.spawnChanged then
        transaction.spawnApplied = true
        if not smbServerModsWriteSpawnRegions(transaction.settings,
                transaction.spawnNext) then
            smbServerModsRollbackTransaction(transaction)
            return false
        end
    end
    return true
end

local function smbServerModsRefreshPage(page, settings)
    for _, sibling in ipairs(page.customui or {}) do
        if type(sibling.setSettings) == "function" then
            local refreshed = pcall(sibling.setSettings, sibling, settings)
            if not refreshed then
                return false
            end
        end
    end
    return true
end

function SMBManager.smbServerModsApply(panel)
    local ids = smbServerModsActiveIDs()
    if not ids or #ids == 0 then
        SMBManager.smbServerModsMessage(panel, getText("UI_SMB_Manager_ServerModsEmpty"), false)
        return
    end
    local settings = panel.settings
    if not settings then
        SMBManager.smbServerModsMessage(panel, getText("UI_SMB_Manager_ServerModsFailed"), false)
        return
    end
    local protected, kept
    ids, protected, kept = smbServerModsPreserveConfiguredSiblings(settings, ids)
    if not ids then
        SMBManager.smbServerModsMessage(panel, getText("UI_SMB_Manager_ServerModsFailed"), false)
        return
    end
    local workshopIDs, orphans, eligibleIDs = smbServerModsWorkshopIDs(ids)
    for _, modID in ipairs(orphans) do
        if protected[modID] then
            SMBManager.smbServerModsMessage(panel,
                getText("UI_SMB_Manager_ServerModsProtectedMissing", modID), false)
            return
        end
    end
    local workshopValue = table.concat(workshopIDs, ";")
    local _, allSpawnRegions = smbServerModsMapState(ids)
    local mapFolders, spawnRegions = smbServerModsMapState(eligibleIDs)
    local allowedSpawn = {}
    for _, row in ipairs(spawnRegions) do
        allowedSpawn[row.file] = true
    end
    local blockedSpawn = {}
    for _, row in ipairs(allSpawnRegions) do
        if row.file ~= "" and not allowedSpawn[row.file] then
            blockedSpawn[row.file] = true
        end
    end
    local transaction = smbServerModsBuildTransaction(settings, {
        Mods = table.concat(eligibleIDs, ";"),
        WorkshopItems = workshopValue,
        Map = table.concat(mapFolders, ";")
    }, spawnRegions, blockedSpawn)
    if transaction then
        transaction.settings = settings
    end
    if not transaction or not smbServerModsCommitTransaction(transaction) then
        SMBManager.smbServerModsMessage(panel, getText("UI_SMB_Manager_ServerModsFailed"), false)
        return
    end
    local previousPanel = smbServerModsPanelIDs(panel)
    if not smbServerModsFill(panel, eligibleIDs) then
        local optionsRestored = smbServerModsRollbackTransaction(transaction)
        local panelRestored = smbServerModsFill(panel, previousPanel)
        print("SMB Manager: server mods rollback options=" .. tostring(optionsRestored) .. " panel=" .. tostring(panelRestored) .. ".")
        SMBManager.smbServerModsMessage(panel,
            getText("UI_SMB_Manager_ServerModsFailed"), false)
        return
    end
    local page = panel.Type ~= SMB_MANAGER_SERVER_WINDOW_TYPE and smbServerModsFindPage(panel) or nil
    local pageReady = not page or (smbServerModsRefreshPage(page, settings)
        and smbServerModsSameSequence(eligibleIDs, smbServerModsPanelIDs(panel)))
    if not pageReady then
        local optionsRestored = smbServerModsRollbackTransaction(transaction)
        local panelRestored = smbServerModsFill(panel, previousPanel)
        local pageRestored = smbServerModsRefreshPage(page, settings)
        print("SMB Manager: server mods page rollback options=" .. tostring(optionsRestored) .. " panel=" .. tostring(panelRestored) .. " page=" .. tostring(pageRestored) .. ".")
        SMBManager.smbServerModsMessage(panel,
            getText("UI_SMB_Manager_ServerModsFailed"), false)
        return
    end
    print("SMB Manager: server mods imported active=" .. tostring(#ids) .. " mods=" .. tostring(#eligibleIDs) .. " workshop=" .. tostring(#workshopIDs) .. " maps=" .. tostring(#mapFolders) .. " spawns=" .. tostring(#spawnRegions) .. " excluded=" .. tostring(#orphans) .. ".")
    local report = getText("UI_SMB_Manager_ServerModsDone", tostring(#eligibleIDs), tostring(#workshopIDs), tostring(#mapFolders), tostring(#spawnRegions))
    if #kept > 0 then
        report = report .. "\n\n" .. getText("UI_SMB_Manager_ServerModsProtectedKept", table.concat(kept, ", "))
    end
    if #orphans > 0 then
        print("SMB Manager: server mods unresolved=" .. table.concat(orphans, ",") .. ".")
        report = report .. "\n\n" .. getText("UI_SMB_Manager_ServerModsOrphans", tostring(#orphans), table.concat(orphans, ", "))
    end
    SMBManager.smbServerModsMessage(panel, report, false)
end

function SMBManager.smbServerModsMessage(panel, text, confirmation)
    local width, height, lines = SMBManager.smbModalMeasure(text)
    local callback = confirmation and SMBManager.smbServerModsConfirmed or nil
    local modal = ISModalDialog:new(
        math.floor((getCore():getScreenWidth() - width) / 2),
        math.floor((getCore():getScreenHeight() - height) / 2),
        width,
        height,
        text,
        confirmation == true,
        panel,
        callback
    )
    modal:initialise()
    modal.smbWrappedLines = lines
    modal.prerender = SMBManager.smbModalPrerenderCentered
    modal:setAlwaysOnTop(true)
    modal:addToUIManager()
    modal:bringToTop()
end

function SMBManager.smbServerModsConfirmed(panel, button)
    if button.internal ~= "YES" then
        return
    end
    SMBManager.smbServerModsApply(panel)
end

function SMBManager.smbServerModsPressed(panel)
    getSoundManager():playUISound("UIActivateMainMenuItem")
    if panel.listbox and #panel.listbox.items > 0 then
        SMBManager.smbServerModsMessage(panel, getText("UI_SMB_Manager_ServerModsConfirm", tostring(#panel.listbox.items)), true)
        return
    end
    SMBManager.smbServerModsApply(panel)
end

local function smbServerModsPersistNew(window)
    local settings = window and window.settings or nil
    if not settings or type(settings.getName) ~= "function"
            or type(settings.saveFiles) ~= "function"
            or type(getServerSettingsManager) ~= "function" then
        return false
    end
    local named, name = pcall(settings.getName, settings)
    if not named or type(name) ~= "string" or name == "" then
        return false
    end
    local reached, manager = pcall(getServerSettingsManager)
    if not reached or not manager or type(manager.isValidNewName) ~= "function" then
        return false
    end
    local checked, unsaved = pcall(manager.isValidNewName, manager, name)
    if not checked or unsaved ~= true then
        return false
    end
    local reached, result = pcall(settings.saveFiles, settings)
    local saved = reached and result == true
    print("SMB Manager: server profile persisted before reset name=" .. name .. " saved=" .. tostring(saved) .. ".")
    return saved
end

function SMBManager.smbServerModsNext(window, button)
    smbServerModsPersistNew(window)
    return window.smbServerModsOriginalNext(window, button)
end

local function smbServerModsGuardNext(panel)
    if panel.Type ~= SMB_MANAGER_SERVER_WINDOW_TYPE or panel.smbServerModsOriginalNext
            or not panel.buttonAccept or type(panel.buttonAccept.onclick) ~= "function" then
        return
    end
    panel.smbServerModsOriginalNext = panel.buttonAccept.onclick
    panel.buttonAccept.onclick = SMBManager.smbServerModsNext
end

function SMBManager.smbServerModsInject(panel)
    smbServerModsGuardNext(panel)
    if panel.smbServerModsButton or not panel.listbox then
        return
    end
    local text = getText("UI_SMB_Manager_ServerModsImport")
    local width = getTextManager():MeasureStringX(UIFont.Small, text) + SMB_MANAGER_SERVER_SPACING * 4
    local button = ISButton:new(
        math.floor(panel.listbox:getX() + (panel.listbox:getWidth() - width) / 2),
        panel.listbox:getBottom() + SMB_MANAGER_SERVER_SPACING,
        width,
        SMB_MANAGER_SERVER_BUTTON_HGT,
        text,
        panel,
        SMBManager.smbServerModsPressed
    )
    button.internal = "SMB_SERVER_MODS_IMPORT"
    button:initialise()
    button:instantiate()
    button:setFont(UIFont.Small)
    button.borderColor = {r = 1, g = 1, b = 1, a = 0.1}
    button:setTooltip(getText("UI_SMB_Manager_ServerModsTooltip"))
    panel:addChild(button)
    panel.smbServerModsButton = button
end

function SMBManager.smbServerModsCollect(node, depth, found)
    if not node or depth > SMB_MANAGER_SERVER_TREE_DEPTH then
        return
    end
    if node.Type == SMB_MANAGER_SERVER_PANEL_TYPE or node.Type == SMB_MANAGER_SERVER_WINDOW_TYPE then
        if node.listbox and type(node.addModToList) == "function" then
            found[#found + 1] = node
        end
    end
    local children = node.childrenInOrder or node.children
    if type(children) ~= "table" then
        return
    end
    for _, child in pairs(children) do
        SMBManager.smbServerModsCollect(child, depth + 1, found)
    end
end

function SMBManager.smbServerModsPrerender(screen)
    local found = {}
    local walked = pcall(SMBManager.smbServerModsCollect, screen, 0, found)
    if walked then
        for _, host in ipairs(found) do
            if not host.smbServerModsButton then
                local built, failure = pcall(SMBManager.smbServerModsInject, host)
                if not built then
                    print("SMB Manager: server mods button failed detail=" .. tostring(failure) .. ".")
                end
            end
        end
    end
    screen.smbServerModsBasePrerender(screen)
end

function SMBManager.smbServerModsAboutToShow(screen)
    SMBManager.smbServerModsOriginalAboutToShow(screen)
    if not screen.smbServerModsBasePrerender then
        screen.smbServerModsBasePrerender = screen.prerender or ISPanelJoypad.prerender
        screen.prerender = SMBManager.smbServerModsPrerender
    end
end

function SMBManager.smbServerModsEnhance()
    if not ServerSettingsScreen or ServerSettingsScreen.smbServerModsPatched then
        return
    end
    if type(ServerSettingsScreen.aboutToShow) ~= "function" then
        return
    end
    SMBManager.smbServerModsOriginalAboutToShow = ServerSettingsScreen.aboutToShow
    ServerSettingsScreen.aboutToShow = SMBManager.smbServerModsAboutToShow
    ServerSettingsScreen.smbServerModsPatched = true
end

SMBManager.smbServerModsEnhance()
