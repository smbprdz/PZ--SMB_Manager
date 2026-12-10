--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

require "ISUI/ISButton"
require "ISUI/ISPanelJoypad"
require "ISUI/ISScrollingListBox"
require "ISUI/ISModalDialog"
require "OptionScreens/ModSelector/ModListPresets"
require "SMB_Manager/Saves/SMB_ManagerReset"

SMBManager = SMBManager or {} -- Shared client namespace for the ModSelector extension.

local SMB_MANAGER_MISSING_SPACING = 10 -- Vanilla ModSelector spacing.
local SMB_MANAGER_MISSING_FONT_HGT_SMALL = getTextManager():getFontHeight(UIFont.Small) -- Vanilla small font metric.
local SMB_MANAGER_MISSING_FONT_HGT_MEDIUM = getTextManager():getFontHeight(UIFont.Medium) -- Vanilla medium font metric.
local SMB_MANAGER_MISSING_FONT_HGT_LARGE = getTextManager():getFontHeight(UIFont.Large) -- Vanilla large font metric used by the window title.
local SMB_MANAGER_MISSING_BUTTON_HGT = SMB_MANAGER_MISSING_FONT_HGT_SMALL + 6 -- Vanilla ModSelector button height.
local SMB_MANAGER_MISSING_JOYPAD_TEX_SIZE = 32 -- Vanilla joypad-button width allowance.
local SMB_MANAGER_MISSING_WINDOW_WIDTH = 780 -- Preferred window width before the screen clamps it.
local SMB_MANAGER_MISSING_WINDOW_HEIGHT = 640 -- Preferred window height before the screen clamps it.
local SMB_MANAGER_MISSING_RESOLVE_BRIDGE = "smbManagerResolveWorkshopIds" -- Runtime entry point that reads the subscribed and the authored Workshop roots.
local SMB_MANAGER_MISSING_ITEM_URL = "https://steamcommunity.com/sharedfiles/filedetails/?id=" -- Vanilla Workshop item address.
local SMB_MANAGER_MISSING_AUTHORED = {"smb", "simba"} -- Lower-case identity prefixes reserved by this author.
local SMB_MANAGER_MISSING_MARKERS = {authored = {0.95, 0.72, 0.20}, foreign = {0.95, 0.35, 0.25}} -- Row marker colors per origin.
local SMB_MANAGER_MISSING_TITLE_ASKED = "" -- Workshop item numbers already asked of Steam during this Lua lifetime.
local SMB_MANAGER_MISSING_TITLE_STATE = "idle" -- State of the single title request this module may have running.
local SMB_MANAGER_MISSING_COUNT_KEY = -1 -- Active-list size that produced the cached button count.
local SMB_MANAGER_MISSING_COUNT = 0 -- Cached number of active entries that do not resolve to an installed mod.

SMBManager.smbMissingTitles = SMBManager.smbMissingTitles or {} -- Workshop titles recovered from Steam, keyed by item number.

local SMB_MANAGER_MISSING_LIST = ISScrollingListBox:derive("SMBManagerMissingList") -- Row list used by the missing-mods window.
local SMB_MANAGER_MISSING_WINDOW = ISPanelJoypad:derive("SMBManagerMissingWindow") -- Missing-mods window built on the vanilla missing-mods pattern.

local function smbMissingFitText(text, font, maxWidth)
    local value = tostring(text or "")
    maxWidth = math.max(1, math.floor(tonumber(maxWidth) or 1))
    if getTextManager():MeasureStringX(font, value) <= maxWidth then
        return value
    end
    while #value > 0 and getTextManager():MeasureStringX(font, value .. "...") > maxWidth do
        value = string.sub(value, 1, #value - 1)
    end
    if value == "" then
        return ""
    end
    return value .. "..."
end

local function smbMissingButtonWidth(text)
    return SMB_MANAGER_MISSING_JOYPAD_TEX_SIZE + SMB_MANAGER_MISSING_SPACING * 2
        + getTextManager():MeasureStringX(UIFont.Small, text)
end

local function smbMissingReadList(values)
    local result = {}
    if not values then
        return result
    end
    for index = 0, values:size() - 1 do
        result[#result + 1] = tostring(values:get(index))
    end
    return result
end

local function smbMissingModelActiveMods(model)
    if not model or type(model.getActiveMods) ~= "function" then
        return nil
    end
    local reached, activeMods = pcall(model.getActiveMods, model)
    if not reached then
        return nil
    end
    return activeMods
end

local function smbMissingModelList(model)
    local activeMods = smbMissingModelActiveMods(model)
    if not activeMods then
        return nil
    end
    local listed, mods = pcall(activeMods.getMods, activeMods)
    if not listed or not mods then
        return nil
    end
    return mods
end

local function smbMissingActiveMods(selector)
    return smbMissingModelActiveMods(selector and selector.model or nil)
end

local function smbMissingActiveList(selector)
    return smbMissingModelList(selector and selector.model or nil)
end

local function smbMissingIsAuthored(modId)
    local lowered = string.lower(tostring(modId or ""))
    for _, prefix in ipairs(SMB_MANAGER_MISSING_AUTHORED) do
        if string.sub(lowered, 1, #prefix) == prefix then
            return true
        end
    end
    return false
end

local function smbMissingModInfo(modId)
    if type(getModInfoByID) ~= "function" then
        return nil
    end
    local found, modInfo = pcall(getModInfoByID, modId)
    if not found then
        return nil
    end
    return modInfo
end

local function smbMissingKind(modInfo)
    if not modInfo then
        return "absent"
    end
    local asked, available = pcall(modInfo.isAvailable, modInfo)
    if asked and available == false then
        return "unavailable"
    end
    return ""
end

local function smbMissingWorkshopIdOf(modInfo)
    if not modInfo then
        return ""
    end
    local asked, workshopId = pcall(modInfo.getWorkshopID, modInfo)
    local text = asked and workshopId and tostring(workshopId) or ""
    if text == "0" then
        return ""
    end
    return text
end

local function smbMissingTextOf(modInfo, reader)
    if not modInfo or not reader then
        return ""
    end
    local asked, value = pcall(reader, modInfo)
    if not asked or not value then
        return ""
    end
    return tostring(value)
end

function SMBManager.smbMissingInvalidate()
    SMB_MANAGER_MISSING_COUNT_KEY = -1
end

function SMBManager.smbMissingCount(selector)
    local mods = smbMissingActiveList(selector)
    if not mods or type(getModInfoByID) ~= "function" then
        return 0
    end
    local sized, size = pcall(mods.size, mods)
    if not sized then
        return 0
    end
    if size == SMB_MANAGER_MISSING_COUNT_KEY then
        return SMB_MANAGER_MISSING_COUNT
    end
    local total = 0
    for _, modId in ipairs(smbMissingReadList(mods)) do
        if smbMissingKind(smbMissingModInfo(modId)) ~= "" then
            total = total + 1
        end
    end
    SMB_MANAGER_MISSING_COUNT_KEY = size
    SMB_MANAGER_MISSING_COUNT = total
    return total
end

local function smbMissingAskRuntime(records)
    local wanted = {}
    for _, record in ipairs(records) do
        if record.workshopId == "" then
            wanted[#wanted + 1] = record.modId
        end
    end
    if #wanted == 0 or type(SMBManager.smbRuntimeInvoke) ~= "function" then
        return 0
    end
    local answered, payload = SMBManager.smbRuntimeInvoke(
        SMB_MANAGER_MISSING_RESOLVE_BRIDGE, "", table.concat(wanted, ";"))
    if not answered or not payload then
        print("SMB Manager: missing mods resolver unavailable detail=" .. tostring(payload) .. ".")
        return 0
    end
    local index = {}
    for pair in string.gmatch(tostring(payload), "[^;]+") do
        local modId, number = string.match(pair, "^(.-)=(%d+)$")
        if modId and number then
            index[modId] = number
        end
    end
    local recovered = 0
    for _, record in ipairs(records) do
        if record.workshopId == "" and index[record.modId] then
            record.workshopId = index[record.modId]
            record.source = "runtime"
            recovered = recovered + 1
        end
    end
    return recovered
end

local function smbMissingApplyTitles(records)
    for _, record in ipairs(records or {}) do
        if record.workshopId ~= "" then
            record.link = SMB_MANAGER_MISSING_ITEM_URL .. record.workshopId
            local cached = SMBManager.smbMissingTitles[record.workshopId]
            if record.title == "" and cached and cached ~= "" then
                record.title = cached
                record.source = "steam"
            end
        end
    end
end

function SMBManager.smbMissingOnTitles(status, info)
    SMB_MANAGER_MISSING_TITLE_STATE = status == "Completed" and "completed" or "unavailable"
    if status ~= "Completed" then
        SMB_MANAGER_MISSING_TITLE_ASKED = ""
    end
    local stored = 0
    if status == "Completed" and info then
        for index = 1, info:size() do
            local details = info:get(index - 1)
            local named, title = pcall(details.getTitle, details)
            if named and title and tostring(title) ~= "" then
                SMBManager.smbMissingTitles[tostring(details:getIDString())] = tostring(title)
                stored = stored + 1
            end
        end
    end
    if tostring(status) ~= "Completed" then
        print("SMB Manager: missing mods titles status=" .. tostring(status) .. " stored=" .. tostring(stored) .. ".")
    end
    local window = SMBManager.missingWindow
    if window then
        smbMissingApplyTitles(window.records)
    end
end

local function smbMissingRunTitleQuery(request)
    querySteamWorkshopItemDetails(request, SMBManager.smbMissingOnTitles, nil)
end

local function smbMissingRequestTitles(records)
    if type(getSteamModeActive) ~= "function" or not getSteamModeActive() then
        return false
    end
    if SMBManager.smbWorkshopQueryIsRunning and SMBManager.smbWorkshopQueryIsRunning() then
        return false
    end
    if SMB_MANAGER_MISSING_TITLE_STATE == "running" then
        return false
    end
    local wanted = {}
    for _, record in ipairs(records) do
        if record.workshopId ~= "" and record.title == "" then
            wanted[#wanted + 1] = record.workshopId
        end
    end
    table.sort(wanted)
    local signature = table.concat(wanted, ";")
    if signature == "" or signature == SMB_MANAGER_MISSING_TITLE_ASKED then
        return false
    end
    local request = java.util.ArrayList.new()
    for _, workshopId in ipairs(wanted) do
        request:add(workshopId)
    end
    SMB_MANAGER_MISSING_TITLE_ASKED = signature
    SMB_MANAGER_MISSING_TITLE_STATE = "running"
    local started = pcall(smbMissingRunTitleQuery, request)
    if not started then
        SMB_MANAGER_MISSING_TITLE_STATE = "unavailable"
        print("SMB Manager: missing mods title request refused count=" .. tostring(#wanted) .. ".")
        return false
    end
    return true
end

local function smbMissingSortRecords(left, right)
    if left.origin ~= right.origin then
        return left.origin == "authored"
    end
    return string.lower(left.modId) < string.lower(right.modId)
end

local function smbMissingRecord(modId, modInfo, kind)
    local origin = "foreign"
    if smbMissingIsAuthored(modId) then
        origin = "authored"
    end
    local reader = nil
    if modInfo then
        reader = modInfo.getName
    end
    local record = {
        modId = modId,
        kind = kind,
        origin = origin,
        workshopId = smbMissingWorkshopIdOf(modInfo),
        title = smbMissingTextOf(modInfo, reader),
        author = "",
        link = "",
        source = "none"
    }
    if modInfo then
        record.author = smbMissingTextOf(modInfo, modInfo.getAuthor)
        record.source = "modinfo"
    end
    return record
end

function SMBManager.smbMissingBuild(selector)
    local records = {}
    local authored = 0
    local mods = nil
    if type(getModInfoByID) == "function" then
        mods = smbMissingActiveList(selector)
    end
    for _, modId in ipairs(smbMissingReadList(mods)) do
        local modInfo = smbMissingModInfo(modId)
        local kind = smbMissingKind(modInfo)
        if kind ~= "" then
            local record = smbMissingRecord(modId, modInfo, kind)
            if record.origin == "authored" then
                authored = authored + 1
            end
            records[#records + 1] = record
        end
    end
    table.sort(records, smbMissingSortRecords)
    local recovered = smbMissingAskRuntime(records)
    smbMissingApplyTitles(records)
    smbMissingRequestTitles(records)
    if #records > 0 then
        print("SMB Manager: missing mods scan total=" .. tostring(#records) .. " authored=" .. tostring(authored) .. " resolved=" .. tostring(recovered) .. ".")
    end
    return records, authored
end

local function smbMissingOriginText(record)
    if record.origin == "authored" then
        return getText("UI_SMB_Manager_MissingOriginAuthored")
    end
    return getText("UI_SMB_Manager_MissingOriginForeign")
end

local function smbMissingKindText(record)
    if record.kind == "unavailable" then
        return getText("UI_SMB_Manager_MissingKindUnavailable")
    end
    return getText("UI_SMB_Manager_MissingKindAbsent")
end

local function smbMissingTitleText(record)
    if record.title ~= "" and record.author ~= "" then
        return getText("UI_SMB_Manager_MissingTitleWithAuthor", record.title, record.author)
    end
    if record.title ~= "" then
        return record.title
    end
    if record.workshopId ~= "" and SMB_MANAGER_MISSING_TITLE_STATE == "running" then
        return getText("UI_SMB_Manager_MissingTitlePending")
    end
    if record.workshopId ~= "" then
        return getText("UI_SMB_Manager_MissingTitleNotReturned")
    end
    return getText("UI_SMB_Manager_MissingTitleUnknown")
end

local function smbMissingWorkshopText(record)
    if record.workshopId == "" then
        return getText("UI_SMB_Manager_MissingWorkshopUnknown")
    end
    return getText("UI_SMB_Manager_MissingWorkshopLine", record.workshopId, record.link)
end

function SMBManager.smbMissingReportText(records)
    local lines = {}
    for _, record in ipairs(records or {}) do
        lines[#lines + 1] = record.modId
        lines[#lines + 1] = "  " .. smbMissingOriginText(record) .. " | " .. smbMissingKindText(record)
        lines[#lines + 1] = "  " .. smbMissingTitleText(record)
        lines[#lines + 1] = "  " .. smbMissingWorkshopText(record)
    end
    return table.concat(lines, "\n")
end

function SMB_MANAGER_MISSING_LIST:doDrawItem(y, item, alt)
    if y + self:getYScroll() + item.height < 0 or y + self:getYScroll() >= self.height then
        return y + item.height
    end
    local record = item.item
    if self.selected == item.index then
        self:drawRect(0, y, self.width, item.height - 1, 0.3, 0.7, 0.35, 0.15)
    elseif self.mouseoverselected == item.index and self:isMouseOver() then
        self:drawRect(0, y, self.width, item.height - 1, 0.18, 0.7, 0.7, 0.7)
    end
    self:drawRectBorder(0, y, self.width, item.height, 0.35, 1, 1, 1)
    local marker = SMB_MANAGER_MISSING_MARKERS[record.origin] or SMB_MANAGER_MISSING_MARKERS.foreign
    local textX = 22
    local textWidth = math.max(40, self.width - textX - 18)
    self:drawRect(7, y + 5, 4, item.height - 10, 0.9, marker[1], marker[2], marker[3])
    self:drawText(smbMissingFitText(record.modId, UIFont.Small, textWidth), textX, y + 3,
        marker[1], marker[2], marker[3], 1, UIFont.Small)
    self:drawText(smbMissingFitText(smbMissingTitleText(record), UIFont.Small, textWidth), textX,
        y + 4 + SMB_MANAGER_MISSING_FONT_HGT_SMALL, 0.82, 0.82, 0.82, 1, UIFont.Small)
    self:drawText(smbMissingFitText(smbMissingWorkshopText(record), UIFont.Small, textWidth), textX,
        y + 5 + SMB_MANAGER_MISSING_FONT_HGT_SMALL * 2, 0.62, 0.62, 0.62, 1, UIFont.Small)
    return y + item.height
end

function SMB_MANAGER_MISSING_LIST:new(x, y, width, height)
    local o = ISScrollingListBox.new(self, x, y, width, height)
    o.backgroundColor = {r = 0, g = 0, b = 0, a = 0.3}
    o.borderColor = {r = 1, g = 1, b = 1, a = 0.2}
    o.drawBorder = true
    o.itemheight = SMB_MANAGER_MISSING_FONT_HGT_SMALL * 3 + 10
    o.font = UIFont.Small
    return o
end

local function smbMissingShowModal(window, text, confirmation, callback)
    local width, height, lines = SMBManager.smbModalMeasure(text)
    local modal = ISModalDialog:new(
        math.floor((getCore():getScreenWidth() - width) / 2),
        math.floor((getCore():getScreenHeight() - height) / 2),
        width,
        height,
        text,
        confirmation == true,
        window,
        callback
    )
    modal:initialise()
    modal.smbWrappedLines = lines
    modal.prerender = SMBManager.smbModalPrerenderCentered
    modal:setAlwaysOnTop(true)
    modal:addToUIManager()
    modal:bringToTop()
    if window and window.returnJoyfocus then
        modal.prevFocus = window
        window.returnJoyfocus.focus = modal
        updateJoypadFocus(window.returnJoyfocus)
    end
end

local function smbMissingOpenLink(record)
    if not record or record.workshopId == "" then
        return false
    end
    if type(getSteamModeActive) == "function" and getSteamModeActive()
        and type(activateSteamOverlayToWorkshopItem) == "function" then
        local overlaid = pcall(activateSteamOverlayToWorkshopItem, record.workshopId)
        if overlaid then
            return true
        end
    end
    local opened = pcall(openUrl, record.link)
    return opened
end

local function smbMissingDeactivate(activeMods, modId)
    activeMods:setModActive(modId, false)
end

local function smbMissingCheckMissing(activeMods)
    activeMods:checkMissingMods()
end

function SMBManager.smbMissingPrune(selector, records)
    local activeMods = smbMissingActiveMods(selector)
    local mods = smbMissingActiveList(selector)
    if not activeMods or not mods then
        return 0
    end
    local targets = {}
    local before = #smbMissingReadList(mods)
    for _, record in ipairs(records or {}) do
        if record.kind == "absent" then
            targets[record.modId] = true
            pcall(smbMissingDeactivate, activeMods, record.modId)
        end
    end
    local direct = #smbMissingReadList(mods)
    local remaining = 0
    for _, modId in ipairs(smbMissingReadList(mods)) do
        if targets[modId] then
            remaining = remaining + 1
        end
    end
    if remaining > 0 then
        pcall(smbMissingCheckMissing, activeMods)
    end
    local after = #smbMissingReadList(mods)
    local model = selector and selector.model or nil
    if model and type(model.refreshMods) == "function" then
        pcall(model.refreshMods, model)
    end
    SMB_MANAGER_MISSING_COUNT_KEY = -1
    print("SMB Manager: missing mods pruned before=" .. tostring(before) .. " direct=" .. tostring(before - direct) .. " fallback=" .. tostring(remaining) .. " after=" .. tostring(after) .. ".")
    return before - after
end

function SMBManager.smbMissingConfirmPrune(window, button)
    if not button or button.internal ~= "YES" then
        return
    end
    local removed = SMBManager.smbMissingPrune(window.selector, window.records)
    if removed <= 0 then
        smbMissingShowModal(window, getText("UI_SMB_Manager_MissingPruneNone"), false, nil)
        return
    end
    window:smbReload()
    smbMissingShowModal(window,
        getText("UI_SMB_Manager_MissingPruneDone", tostring(removed)), false, nil)
end

function SMB_MANAGER_MISSING_WINDOW:smbSelectedRecord()
    local row = self.list.items[self.list.selected]
    if not row then
        return nil
    end
    return row.item
end

function SMB_MANAGER_MISSING_WINDOW:smbUpdateButtons()
    local record = self:smbSelectedRecord()
    local hasLink = record ~= nil and record.workshopId ~= ""
    self.linkButton.enable = hasLink
    if hasLink then
        self.linkButton:setTooltip(getText("UI_SMB_Manager_MissingOpenLinkTooltip"))
    else
        self.linkButton:setTooltip(getText("UI_SMB_Manager_MissingLinkUnavailable"))
    end
    self.pruneButton.enable = self.absent > 0
    self.copyButton.enable = #self.records > 0
end

function SMB_MANAGER_MISSING_WINDOW:smbReload()
    local records, authored = SMBManager.smbMissingBuild(self.selector)
    local absent = 0
    for _, record in ipairs(records) do
        if record.kind == "absent" then
            absent = absent + 1
        end
    end
    self.records = records
    self.authored = authored
    self.absent = absent
    self.list:clear()
    for _, record in ipairs(records) do
        self.list:addItem(record.modId, record)
    end
    if #self.list.items > 0 then
        self.list.selected = 1
    else
        self.list.selected = -1
    end
    self.smbSelectedIndex = self.list.selected
    self:smbUpdateButtons()
end

function SMB_MANAGER_MISSING_WINDOW:onRowSelected(record)
    self.smbSelectedIndex = self.list.selected
    self:smbUpdateButtons()
end

function SMB_MANAGER_MISSING_WINDOW:closeImmediate()
    self:setCapture(false)
    self:setVisible(false)
    self:removeFromUIManager()
    if SMBManager.missingWindow == self then
        SMBManager.missingWindow = nil
    end
    if self.selector then
        self.selector:setVisible(true, self.returnJoyfocus)
    end
end

function SMB_MANAGER_MISSING_WINDOW:smbCopyReport()
    local report = SMBManager.smbMissingReportText(self.records)
    local copied = pcall(Clipboard.setClipboard, report)
    if copied then
        smbMissingShowModal(self, getText("UI_SMB_Manager_MissingCopied"), false, nil)
        return
    end
    smbMissingShowModal(self, getText("UI_SMB_Manager_MissingCopyFailed"), false, nil)
end

function SMB_MANAGER_MISSING_WINDOW:onButton(button)
    if button.internal == "BACK" then
        self:closeImmediate()
        return
    end
    if button.internal == "SMB_MISSING_LINK" then
        if not smbMissingOpenLink(self:smbSelectedRecord()) then
            smbMissingShowModal(self, getText("UI_SMB_Manager_MissingLinkUnavailable"), false, nil)
        end
        return
    end
    if button.internal == "SMB_MISSING_COPY" then
        self:smbCopyReport()
        return
    end
    if button.internal == "SMB_MISSING_PRUNE" then
        smbMissingShowModal(self,
            getText("UI_SMB_Manager_MissingPruneConfirm", tostring(self.absent)),
            true, SMBManager.smbMissingConfirmPrune)
    end
end

function SMB_MANAGER_MISSING_WINDOW:recalcLayout()
    local width = math.min(SMB_MANAGER_MISSING_WINDOW_WIDTH,
        math.max(360, getCore():getScreenWidth() - SMB_MANAGER_MISSING_SPACING * 2))
    local height = math.min(SMB_MANAGER_MISSING_WINDOW_HEIGHT,
        math.max(240, getCore():getScreenHeight() - SMB_MANAGER_MISSING_SPACING * 2))
    self:setWidth(width)
    self:setHeight(height)
    self:setX(math.floor((getCore():getScreenWidth() - width) / 2))
    self:setY(math.floor((getCore():getScreenHeight() - height) / 2))
    self.headerTop = SMB_MANAGER_MISSING_SPACING * 2 + SMB_MANAGER_MISSING_FONT_HGT_LARGE
    self.hintTop = self.headerTop + SMB_MANAGER_MISSING_FONT_HGT_MEDIUM + 4
    local listTop = self.hintTop + SMB_MANAGER_MISSING_FONT_HGT_SMALL * 2 + SMB_MANAGER_MISSING_SPACING
    local footerTop = height - SMB_MANAGER_MISSING_BUTTON_HGT - SMB_MANAGER_MISSING_SPACING
    self.list:setX(SMB_MANAGER_MISSING_SPACING)
    self.list:setY(listTop)
    self.list:setWidth(math.max(1, width - SMB_MANAGER_MISSING_SPACING * 2))
    self.list:setHeight(math.max(SMB_MANAGER_MISSING_BUTTON_HGT,
        footerTop - listTop - SMB_MANAGER_MISSING_SPACING))
    self.backButton:setX(SMB_MANAGER_MISSING_SPACING)
    self.backButton:setY(footerTop)
    self.pruneButton:setX(math.max(SMB_MANAGER_MISSING_SPACING,
        width - SMB_MANAGER_MISSING_SPACING - self.pruneButton:getWidth()))
    self.pruneButton:setY(footerTop)
    self.copyButton:setX(math.max(SMB_MANAGER_MISSING_SPACING,
        self.pruneButton:getX() - SMB_MANAGER_MISSING_SPACING - self.copyButton:getWidth()))
    self.copyButton:setY(footerTop)
    self.linkButton:setX(math.max(SMB_MANAGER_MISSING_SPACING,
        self.copyButton:getX() - SMB_MANAGER_MISSING_SPACING - self.linkButton:getWidth()))
    self.linkButton:setY(footerTop)
end

function SMB_MANAGER_MISSING_WINDOW:smbAddButton(internal, text, accent)
    local button = ISButton:new(0, 0, smbMissingButtonWidth(text),
        SMB_MANAGER_MISSING_BUTTON_HGT, text, self, SMB_MANAGER_MISSING_WINDOW.onButton)
    button.internal = internal
    button:initialise()
    button:instantiate()
    button:setFont(UIFont.Small)
    button:ignoreWidthChange()
    button:ignoreHeightChange()
    if accent then
        button.borderColor = {r = 1.0, g = 0.35, b = 0.25, a = 1.0}
        button.textColor = {r = 1.0, g = 0.55, b = 0.45, a = 1.0}
        button:setBackgroundColorMouseOverRGBA(1.0, 0.35, 0.25, 0.25)
    else
        button.borderColor = {r = 1, g = 1, b = 1, a = 0.1}
    end
    self:addChild(button)
    return button
end

function SMB_MANAGER_MISSING_WINDOW:createChildren()
    self.list = SMB_MANAGER_MISSING_LIST:new(0, 0, 1, 1)
    self.list:initialise()
    self.list:instantiate()
    self.list:setOnMouseDownFunction(self, SMB_MANAGER_MISSING_WINDOW.onRowSelected)
    self:addChild(self.list)
    self.backButton = self:smbAddButton("BACK", getText("UI_btn_back"), false)
    self.backButton:enableCancelColor()
    self.linkButton = self:smbAddButton("SMB_MISSING_LINK",
        getText("UI_SMB_Manager_MissingOpenLink"), false)
    self.copyButton = self:smbAddButton("SMB_MISSING_COPY",
        getText("UI_SMB_Manager_MissingCopyList"), false)
    self.copyButton:setTooltip(getText("UI_SMB_Manager_MissingCopyTooltip"))
    self.pruneButton = self:smbAddButton("SMB_MISSING_PRUNE",
        getText("UI_SMB_Manager_MissingPrune"), true)
    self.pruneButton:setTooltip(getText("UI_SMB_Manager_MissingPruneTooltip"))
    self:clearJoypadButtonsList()
    self:insertNewLineOfButtons(self.list)
    self:insertNewLineOfButtons(self.backButton, self.linkButton, self.copyButton, self.pruneButton)
    self.joypadIndexY = 1
    self.joypadIndex = 1
    self.joypadButtons = self.joypadButtonsY[1]
    self:recalcLayout()
    self:smbReload()
end

function SMB_MANAGER_MISSING_WINDOW:prerender()
    if self.smbScreenWidth ~= getCore():getScreenWidth()
        or self.smbScreenHeight ~= getCore():getScreenHeight() then
        self.smbScreenWidth = getCore():getScreenWidth()
        self.smbScreenHeight = getCore():getScreenHeight()
        self:recalcLayout()
    end
    if self.smbSelectedIndex ~= self.list.selected then
        self.smbSelectedIndex = self.list.selected
        self:smbUpdateButtons()
    end
    ISPanelJoypad.prerender(self)
    self:drawTextCentre(getText("UI_SMB_Manager_MissingTitle"), self.width / 2,
        SMB_MANAGER_MISSING_SPACING, 1, 1, 1, 1, UIFont.Large)
    local budget = math.max(40, self.width - SMB_MANAGER_MISSING_SPACING * 2)
    local summary = getText("UI_SMB_Manager_MissingSummary", tostring(#self.records),
        tostring(self.authored), tostring(#self.records - self.authored))
    self:drawText(smbMissingFitText(summary, UIFont.Medium, budget),
        SMB_MANAGER_MISSING_SPACING, self.headerTop, 1, 1, 1, 1, UIFont.Medium)
    self:drawText(smbMissingFitText(getText("UI_SMB_Manager_MissingHintAuthored"), UIFont.Small, budget),
        SMB_MANAGER_MISSING_SPACING, self.hintTop, 0.75, 0.75, 0.75, 1, UIFont.Small)
    self:drawText(smbMissingFitText(getText("UI_SMB_Manager_MissingHintWrite"), UIFont.Small, budget),
        SMB_MANAGER_MISSING_SPACING, self.hintTop + SMB_MANAGER_MISSING_FONT_HGT_SMALL,
        0.75, 0.75, 0.75, 1, UIFont.Small)
end

function SMB_MANAGER_MISSING_WINDOW:render()
    ISPanelJoypad.render(self)
    self:renderJoypadFocus()
end

function SMB_MANAGER_MISSING_WINDOW:isKeyConsumed(key)
    return key == Keyboard.KEY_ESCAPE
end

function SMB_MANAGER_MISSING_WINDOW:onKeyRelease(key)
    if key == Keyboard.KEY_ESCAPE then
        self:closeImmediate()
    end
end

function SMB_MANAGER_MISSING_WINDOW:onGainJoypadFocus(joypadData)
    ISPanelJoypad.onGainJoypadFocus(self, joypadData)
    self:setJoypadFocus(self.list, joypadData)
    self:setISButtonForB(self.backButton)
end

function SMB_MANAGER_MISSING_WINDOW:onLoseJoypadFocus(joypadData)
    self:clearISButtons()
    ISPanelJoypad.onLoseJoypadFocus(self, joypadData)
end

function SMB_MANAGER_MISSING_WINDOW:onJoypadDown(button, joypadData)
    if button == Joypad.BButton then
        self:closeImmediate()
        return
    end
    ISPanelJoypad.onJoypadDown(self, button, joypadData)
end

function SMB_MANAGER_MISSING_WINDOW:new(x, y, width, height, selector)
    local o = ISPanelJoypad.new(self, x, y, width, height)
    o.background = true
    o.backgroundColor = {r = 0, g = 0, b = 0, a = 0.92}
    o.borderColor = {r = 1, g = 1, b = 1, a = 0.2}
    o.selector = selector
    o.returnJoyfocus = selector and selector.joyfocus or nil
    o.records = {}
    o.authored = 0
    o.absent = 0
    o.smbSelectedIndex = -1
    o:setWantKeyEvents(true)
    return o
end

function SMBManager.smbMissingOpen(selector)
    selector = selector or (ModSelector and ModSelector.instance)
    if not selector then
        return nil
    end
    if SMBManager.missingWindow and SMBManager.missingWindow:getIsVisible() then
        return SMBManager.missingWindow
    end
    local window = SMB_MANAGER_MISSING_WINDOW:new(0, 0,
        SMB_MANAGER_MISSING_WINDOW_WIDTH, SMB_MANAGER_MISSING_WINDOW_HEIGHT, selector)
    window:initialise()
    window:instantiate()
    selector:setVisible(false)
    window:setCapture(true)
    window:addToUIManager()
    window:setAlwaysOnTop(true)
    SMBManager.missingWindow = window
    if window.returnJoyfocus then
        window.returnJoyfocus.focus = window
        updateJoypadFocus(window.returnJoyfocus)
    end
    return window
end

local function smbMissingPressed(selector)
    getSoundManager():playUISound("UIActivateMainMenuItem")
    SMBManager.smbMissingOpen(selector)
end

local function smbMissingRemoveFromJoypad(selector, button)
    for _, row in ipairs(selector.joypadButtonsY or {}) do
        for index = #row, 1, -1 do
            if row[index] == button then
                table.remove(row, index)
            end
        end
    end
    for index = #(selector.allJoypadButtons or {}), 1, -1 do
        if selector.allJoypadButtons[index] == button then
            table.remove(selector.allJoypadButtons, index)
        end
    end
end

local function smbMissingAttachToJoypad(selector, anchor)
    local button = selector.smbMissingButton
    if not button or not anchor then
        return
    end
    smbMissingRemoveFromJoypad(selector, button)
    if not button:isVisible() then
        return
    end
    for _, row in ipairs(selector.joypadButtonsY or {}) do
        for index, candidate in ipairs(row) do
            if candidate == anchor then
                table.insert(row, index, button)
                selector.allJoypadButtons[#selector.allJoypadButtons + 1] = button
                return
            end
        end
    end
end

function SMBManager.smbMissingPosition(selector)
    local button = selector and selector.smbMissingButton or nil
    local helpButton = selector and selector.helpButton or nil
    if not button or not helpButton then
        return
    end
    local anchor = helpButton
    local reset = selector.smbResetLuaButton
    if reset and reset:isVisible() then
        anchor = reset
    end
    button:setX(anchor:getX() - button:getWidth() - SMB_MANAGER_MISSING_SPACING)
    button:setY(helpButton:getY())
    smbMissingAttachToJoypad(selector, anchor)
end

function SMBManager.smbMissingEnhance(selector)
    if not selector or not selector.helpButton then
        return
    end
    local total = SMBManager.smbMissingCount(selector)
    local label = getText("UI_SMB_Manager_MissingButton", tostring(total))
    if not selector.smbMissingButton then
        local button = ISButton:new(0, 0,
            getTextManager():MeasureStringX(UIFont.Small, label) + SMB_MANAGER_MISSING_SPACING * 2,
            SMB_MANAGER_MISSING_BUTTON_HGT, label, selector, smbMissingPressed)
        button.internal = "SMB_MISSING"
        button:initialise()
        button:instantiate()
        button:setFont(UIFont.Small)
        button:ignoreWidthChange()
        button:ignoreHeightChange()
        button.borderColor = {r = 1.0, g = 0.35, b = 0.25, a = 1.0}
        button.textColor = {r = 1.0, g = 0.55, b = 0.45, a = 1.0}
        button:setBackgroundColorMouseOverRGBA(1.0, 0.35, 0.25, 0.25)
        button:setAnchorLeft(false)
        button:setAnchorRight(true)
        button:setAnchorTop(true)
        button:setAnchorBottom(false)
        button:setTooltip(getText("UI_SMB_Manager_MissingTooltip"))
        selector:addChild(button)
        selector.smbMissingButton = button
    end
    if selector.smbMissingButton:getTitle() ~= label then
        selector.smbMissingButton:setTitle(label)
        selector.smbMissingButton:setWidthToTitle(
            getTextManager():MeasureStringX(UIFont.Small, label) + SMB_MANAGER_MISSING_SPACING * 2)
    end
    selector.smbMissingButton:setVisible(total > 0)
    selector.smbMissingButton.enable = total > 0
    SMBManager.smbMissingPosition(selector)
end

local function smbMissingPlaceholderWorkshopId(placeholder)
    return ""
end

local function smbMissingPlaceholderRequire(placeholder)
    return nil
end

local function smbMissingInjectPlaceholders(model)
    local injected = {}
    if not model or type(model.mods) ~= "table" then
        return injected
    end
    local mods = smbMissingModelList(model)
    for _, modId in ipairs(smbMissingReadList(mods)) do
        if not model.mods[modId] then
            model.mods[modId] = {
                modId = modId,
                modInfo = {
                    getWorkshopID = smbMissingPlaceholderWorkshopId,
                    getRequire = smbMissingPlaceholderRequire
                }
            }
            injected[#injected + 1] = modId
        end
    end
    return injected
end

local function smbMissingRemovePlaceholders(model, injected)
    if not model or type(model.mods) ~= "table" then
        return
    end
    for _, modId in ipairs(injected or {}) do
        model.mods[modId] = nil
    end
end

local function smbMissingSameSet(left, right)
    if #left ~= #right then
        return false
    end
    local seen = {}
    for _, value in ipairs(left) do
        seen[value] = true
    end
    for _, value in ipairs(right) do
        if not seen[value] then
            return false
        end
    end
    return true
end

local function smbMissingSameOrder(left, right)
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

local function smbMissingRestoreOrder(mods, previous)
    mods:clear()
    for _, modId in ipairs(previous) do
        mods:add(modId)
    end
end

function SMBManager.smbMissingPresetsSave(presets, button)
    local model = presets and presets.model or nil
    local mods = smbMissingModelList(model)
    local previous = smbMissingReadList(mods)
    local injected = smbMissingInjectPlaceholders(model)
    local saved, failure = pcall(presets.smbMissingOriginalSave, presets, button)
    smbMissingRemovePlaceholders(model, injected)
    if not saved then
        print("SMB Manager: preset save failed detail=" .. tostring(failure) .. ".")
        return
    end
    local current = smbMissingReadList(mods)
    local restored = false
    if mods and smbMissingSameSet(previous, current)
        and not smbMissingSameOrder(previous, current) then
        restored = pcall(smbMissingRestoreOrder, mods, previous)
    end
    if #injected > 0 or restored then
        print("SMB Manager: preset saved unresolved=" .. tostring(#injected)
            .. " orderRestored=" .. tostring(restored)
            .. " ids=" .. table.concat(injected, ",") .. ".")
    end
end

function SMBManager.smbMissingEnhancePresets()
    if not ModListPresets or ModListPresets.smbMissingPatched then
        return false
    end
    if type(ModListPresets.onSavePreset) ~= "function" then
        return false
    end
    ModListPresets.smbMissingOriginalSave = ModListPresets.onSavePreset
    ModListPresets.onSavePreset = SMBManager.smbMissingPresetsSave
    ModListPresets.smbMissingPatched = true
    return true
end

SMBManager.smbMissingEnhancePresets()
