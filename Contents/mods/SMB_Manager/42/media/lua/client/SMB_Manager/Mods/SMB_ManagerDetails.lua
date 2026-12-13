--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

if type(isServer) == "function" and isServer() then return end
require "SMB_Manager/SMB_ManagerStorage"
require "ISUI/ISPanelJoypad"
require "OptionScreens/ModSelector/ModInfoPanel"
require "SMB_Manager/Mods/SMB_ManagerTags"

SMBManager = SMBManager or {} -- Shared client namespace for the ModSelector extension.

local SMB_MANAGER_FONT_HGT_SMALL = getTextManager():getFontHeight(UIFont.Small) -- Vanilla small font metric.
local SMB_MANAGER_FONT_HGT_MEDIUM = getTextManager():getFontHeight(UIFont.Medium) -- Vanilla medium font metric for the update summary.
local SMB_MANAGER_BUTTON_HGT = SMB_MANAGER_FONT_HGT_SMALL + 6 -- Vanilla parameter row height.
local SMB_MANAGER_DETAILS_EMPHASIS_HGT = SMB_MANAGER_FONT_HGT_MEDIUM + 6 -- Height of the prominent content-update row.
local SMB_MANAGER_VSCROLL_WIDTH = 17 -- Vertical ISScrollBar width declared by the B42 UI source.
local SMB_MANAGER_UI_BORDER_SPACING = 10 -- Vanilla parameter spacing.
local SMB_MANAGER_CHANGELOG_MAX_CHARS = 640 -- High compact-row budget; the renderer still clips to the viewport.
local SMB_MANAGER_CHANGELOG_MAX_LINES = 18 -- Full information-panel note budget before the native panel scrolls.
local SMB_MANAGER_WORKSHOP_CACHE_FILE = "SMB_Manager_WorkshopDates.ini" -- Numeric official timestamps persisted between sessions.
local SMB_MANAGER_WORKSHOP_NOTES_CACHE_FILE = "SMB_Manager_WorkshopNotes.ini" -- Steam changelog cache written by the signed Runtime collector.
local SMB_MANAGER_WORKSHOP_NOTES_PTBR_FILE = "SMB_Manager_WorkshopNotes_PTBR.ini" -- Personal PT-BR cache kept outside the public mod.
local SMB_MANAGER_WORKSHOP_NOTES_OBSERVED_AT = 0 -- Last atomic Steam-notes cache generation seen by Lua.
local SMB_MANAGER_WORKSHOP_NOTES_REQUESTED_AT = 0 -- Start of the current asynchronous notes refresh.
local SMB_MANAGER_WORKSHOP_NOTES_POLL_TICKS = 0 -- Low-frequency menu refresh for completed background requests.
local SMB_MANAGER_WORKSHOP_NOTES_PREFETCH_LIMIT = 8 -- Visible recent-update window kept below Steam rate limits.
local SMB_MANAGER_QUERY_STATE = "idle" -- Current state of the one official Workshop request per Lua lifetime.
local SMB_MANAGER_QUERY_STARTED = false -- Prevents duplicate official requests during the same Lua lifetime.
local SMB_MANAGER_QUERY_EXPECTED_COUNT = 0 -- Installed Workshop IDs included in the official request.
local SMB_MANAGER_QUERY_RETURNED_COUNT = 0 -- Official records returned by the current request.
local SMB_MANAGER_QUERY_REFRESH_PENDING = false -- Coalesces one finite refresh requested while the official query is running.
local SMB_MANAGER_WORKSHOP_OBSERVED_AT = 0 -- Local time of the last successful official Steam response.
local SMB_MANAGER_WORKSHOP_SOURCE = "local-steam" -- Provenance of the newest persisted Workshop timestamps.
local SMB_MANAGER_REFRESH_MIN_INTERVAL = 60 -- Seconds enforced between user requested official refreshes.

SMBManager.smbWorkshopTimes = SMBManager.smbWorkshopTimes or {} -- Stable numeric Workshop metadata used by details and sorting.
SMBManager.smbWorkshopNotes = SMBManager.smbWorkshopNotes or {} -- Fresh Steam changelog entries keyed by Workshop ID.

SMBManager.ModDetailsRow = ISPanelJoypad:derive("SMBManagerModDetailsRow") -- Vanilla-style detail row for the existing info panel.

local function smbDetailsTableWidth(element)
    local panel = element and element.parent or nil
    local reference = panel and panel.ZomboidVersion and panel.ZomboidVersion.width or 0
    if reference > 0 then
        return reference
    end
    return math.max(1, element and element.width or 0)
end

local function smbDetailsDrawWidth(element)
    return math.max(1, element and element.width or 0)
end

local function smbDetailsBeginClip(element)
    element:setStencilRect(0, 0, smbDetailsDrawWidth(element), element.height)
end

local function smbDetailsInteractionLayout(param)
    local left = param.borderX + param.padX
    local right = smbDetailsDrawWidth(param) - param.padX
    local x = left
    local y = 2
    local lineHeight = SMB_MANAGER_FONT_HGT_SMALL + 4
    local entries = {}
    for index, value in ipairs(param.modDict or {}) do
        local prefix = index > 1 and ", " or ""
        local text = prefix .. value.id
        local width = getTextManager():MeasureStringX(UIFont.Small, text)
        if x > left and x + width > right then
            x = left
            y = y + lineHeight
            text = value.id
            width = getTextManager():MeasureStringX(UIFont.Small, text)
        end
        local available = math.max(1, right - x)
        if width > available then
            text = getTextManager():WrapText(UIFont.Small, text, available, 1, "...")
            width = getTextManager():MeasureStringX(UIFont.Small, text)
        end
        entries[#entries + 1] = {value = value, text = text, x = x, y = y, width = width}
        x = x + width
    end
    return entries, math.max(SMB_MANAGER_BUTTON_HGT, y + SMB_MANAGER_FONT_HGT_SMALL + 4)
end

local function smbDetailsInteractionHeight(param)
    local _, height = smbDetailsInteractionLayout(param)
    return height
end

function SMBManager.ModDetailsRow:prerender()
    local reference = smbDetailsTableWidth(self)
    if reference > 0 and reference ~= self.width then
        self:setWidth(reference)
    end
    ISPanelJoypad.prerender(self)
end

function SMBManager.ModDetailsRow:render()
    local drawWidth = smbDetailsDrawWidth(self)
    local valueFont = self.smbValueFont or UIFont.Small
    local valueFontHeight = getTextManager():getFontHeight(valueFont)
    local budget = math.max(1, drawWidth - self.borderX - SMB_MANAGER_UI_BORDER_SPACING * 2)
    local maxLines = self.smbValueMaxLines or 1
    if budget ~= self.valueBudget or valueFont ~= self.valueFontCache or maxLines ~= self.valueMaxLinesCache then
        self.valueBudget = budget
        self.valueFontCache = valueFont
        self.valueMaxLinesCache = maxLines
        self.displayValue = getTextManager():WrapText(valueFont, self.value, budget, maxLines, "...")
        self.displayValue = string.gsub(string.gsub(self.displayValue, "\r", ""), "%s+$", "")
    end
    smbDetailsBeginClip(self)
    self:drawRectBorder(0, 0, self.borderX, self.height, self.borderColor.a, self.borderColor.r, self.borderColor.g, self.borderColor.b)
    local labelY = math.floor((self.height - SMB_MANAGER_FONT_HGT_SMALL) / 2)
    local valueY = self.smbValueMaxLines and 3 or math.floor((self.height - valueFontHeight) / 2)
    self:drawText(self.label, self.borderX - SMB_MANAGER_UI_BORDER_SPACING - self.labelWidth, labelY, 0.9, 0.9, 0.9, 0.9, UIFont.Small)
    self:drawText(self.displayValue, self.borderX + SMB_MANAGER_UI_BORDER_SPACING, valueY, self.valueColor.r, self.valueColor.g, self.valueColor.b, 0.9, valueFont)
    self:clearStencilRect()
end

function SMBManager.smbDetailsInteractionPrerender(param)
end

local function smbDetailsDrawInteractionFrame(param, height)
    if param.background then
        param:drawRectStatic(0, 0, param.width, height, param.backgroundColor.a, param.backgroundColor.r, param.backgroundColor.g, param.backgroundColor.b)
        param:drawRectBorderStatic(0, 0, param.width, height, param.borderColor.a, param.borderColor.r, param.borderColor.g, param.borderColor.b)
    end
    param:drawRectBorder(0, 0, param.borderX, height, param.borderColor.a, param.borderColor.r, param.borderColor.g, param.borderColor.b)
    param:drawText(param.name, param.borderX - SMB_MANAGER_UI_BORDER_SPACING - param.labelWidth,
        (SMB_MANAGER_BUTTON_HGT - SMB_MANAGER_FONT_HGT_SMALL) / 2, 0.9, 0.9, 0.9, 0.9, UIFont.Small)
end

local function smbDetailsInteractionWindow(param, entries)
    for _, entry in ipairs(entries) do
        local value = entry.value
        param:drawText(entry.text, entry.x, entry.y, value.color.r, value.color.g, value.color.b, 0.9, UIFont.Small)
        local isHovered = param:isMouseOver() and param:getMouseX() > param.borderX + param.padX
                and param:getMouseX() < entry.x + entry.width
                and param:getMouseY() > entry.y and param:getMouseY() < entry.y + SMB_MANAGER_FONT_HGT_SMALL + 1
        if isHovered and param.pressed and value.available then
            param.parent:updateView(value.modInfo)
        end
    end
    param.pressed = false
end

function SMBManager.smbDetailsInteractionMouseWheel(param, delta)
    return false
end

function SMBManager.smbDetailsInteractionRender(param)
    smbDetailsBeginClip(param)
    local entries, height = smbDetailsInteractionLayout(param)
    smbDetailsDrawInteractionFrame(param, height)
    smbDetailsInteractionWindow(param, entries)
    param:clearStencilRect()
end

function SMBManager.ModDetailsRow:recalcSize()
    ISPanelJoypad.recalcSize(self)
    self.borderX = math.max(self.width / 4.0, self.labelWidth + SMB_MANAGER_UI_BORDER_SPACING * 2)
    self.valueBudget = nil
end

function SMBManager.ModDetailsRow:setValue(value, color)
    self.value = tostring(value or "")
    self.valueColor = color or {r = 0.9, g = 0.9, b = 0.9, a = 0.9}
    self.valueBudget = nil
end

local function smbDetailsRowContentHeight(row, width)
    local maxLines = row.smbValueMaxLines or 1
    if maxLines <= 1 then
        return SMB_MANAGER_BUTTON_HGT
    end
    local budget = math.max(1, width - row.borderX - SMB_MANAGER_UI_BORDER_SPACING * 2)
    local text = getTextManager():WrapText(row.smbValueFont or UIFont.Small,
        row.value or "", budget, maxLines, "...")
    text = string.gsub(string.gsub(text, "\r", ""), "%s+$", "")
    local lines = 1
    for _ in string.gmatch(text, "\n") do
        lines = lines + 1
    end
    return math.max(SMB_MANAGER_BUTTON_HGT,
        lines * (SMB_MANAGER_FONT_HGT_SMALL + 2) + 6)
end

function SMBManager.ModDetailsRow:new(x, y, width, label)
    local o = ISPanelJoypad.new(self, x, y, width, SMB_MANAGER_BUTTON_HGT)
    setmetatable(o, self)
    self.__index = self
    o.label = label
    o.labelWidth = getTextManager():MeasureStringX(UIFont.Small, label)
    o.value = getText("UI_SMB_Manager_NotAvailable")
    o.displayValue = o.value
    o.valueColor = {r = 0.9, g = 0.9, b = 0.9, a = 0.9}
    o.borderX = math.max(width / 4.0, o.labelWidth + SMB_MANAGER_UI_BORDER_SPACING * 2)
    return o
end

local function smbDetailsGetWorkshopID(modInfo)
    local workshopID = modInfo and modInfo:getWorkshopID() or nil
    if not workshopID then
        return ""
    end
    return tostring(workshopID)
end

local function smbWorkshopLoadCache()
    local reader = SMBManagerStorage.smbReader(SMB_MANAGER_WORKSHOP_CACHE_FILE)
    if not reader then
        return
    end
    local line = reader:readLine()
    while line do
        local observedAt = string.match(line, "^observedAt=(%d+)$")
        local source = string.match(line, "^source=([%w%-]+)$")
        local workshopID, timeCreated, timeUpdated = string.match(line, "^(%d+)|(%d+)|(%d+)$")
        if observedAt then
            SMB_MANAGER_WORKSHOP_OBSERVED_AT = tonumber(observedAt) or 0
        elseif source then
            SMB_MANAGER_WORKSHOP_SOURCE = source
        elseif workshopID then
            SMBManager.smbWorkshopTimes[workshopID] = {
                created = tonumber(timeCreated) or 0,
                updated = tonumber(timeUpdated) or 0
            }
        end
        line = reader:readLine()
    end
    reader:close()
end

local function smbWorkshopSaveCache()
    local workshopIDs = {}
    for workshopID, times in pairs(SMBManager.smbWorkshopTimes) do
        if (tonumber(times.created) or 0) > 0 or (tonumber(times.updated) or 0) > 0 then
            workshopIDs[#workshopIDs + 1] = workshopID
        end
    end
    table.sort(workshopIDs)
    local writer = SMBManagerStorage.smbWriter(SMB_MANAGER_WORKSHOP_CACHE_FILE)
    if not writer then
        return false
    end
    writer:write("schema=3\r\n")
    writer:write("observedAt=" .. tostring(math.floor(SMB_MANAGER_WORKSHOP_OBSERVED_AT)) .. "\r\n")
    writer:write("source=" .. tostring(SMB_MANAGER_WORKSHOP_SOURCE) .. "\r\n")
    for _, workshopID in ipairs(workshopIDs) do
        local times = SMBManager.smbWorkshopTimes[workshopID]
        writer:write(workshopID .. "|" .. tostring(math.floor(tonumber(times.created) or 0)) .. "|" .. tostring(math.floor(tonumber(times.updated) or 0)) .. "\r\n")
    end
    writer:close()
    return true
end

local function smbWorkshopNotesLoadCache()
    local cacheFile = SMB_MANAGER_WORKSHOP_NOTES_CACHE_FILE
    local language = ""
    if Translator and Translator.getLanguage then
        local ok, current = pcall(Translator.getLanguage)
        if ok and current and current.name then
            language = tostring(current:name())
        end
    end
    local translated = language == "PTBR"
    if translated then
        local translatedReader = SMBManagerStorage.smbReader(SMB_MANAGER_WORKSHOP_NOTES_PTBR_FILE)
        if translatedReader then
            translatedReader:close()
            cacheFile = SMB_MANAGER_WORKSHOP_NOTES_PTBR_FILE
        end
    end
    local reader = SMBManagerStorage.smbReader(cacheFile)
    if not reader then
        return false
    end
    reader:readLine()
    local observedLine = reader:readLine()
    local observedAt = tonumber(string.match(observedLine or "", "^observedAt=(%d+)$")) or 0
    if observedAt > 0 and observedAt == SMB_MANAGER_WORKSHOP_NOTES_OBSERVED_AT then
        reader:close()
        return false
    end
    local loaded = {}
    local line = observedAt > 0 and reader:readLine() or observedLine
    while line do
        local workshopID, updated, fetchedAt, status, note = string.match(
            line, "^(%d+)|(%d+)|(%d+)|([%a]+)|(.*)$")
        if translated then
            local sourceHash, translatedAt
            workshopID, updated, sourceHash, translatedAt, status, note = string.match(
                line, "^(%d+)|(%d+)|([0-9a-f]+)|(%d+)|([%a]+)|(.*)$")
            if workshopID then
                fetchedAt, status = tonumber(translatedAt) or 0, status == "translated" and "ok" or status
            end
        end
        if workshopID then
            loaded[workshopID] = {
                updated = tonumber(updated) or 0,
                fetchedAt = tonumber(fetchedAt) or 0,
                status = status,
                note = note or ""
            }
        end
        line = reader:readLine()
    end
    reader:close()
    SMBManager.smbWorkshopNotes = loaded
    if observedAt > 0 then
        SMB_MANAGER_WORKSHOP_NOTES_OBSERVED_AT = observedAt
    end
    return true
end

local function smbWorkshopNotesBuildRequest(workshopID, updated)
    if not workshopID or not tostring(workshopID):match("^%d+$")
        or tonumber(updated) == nil or tonumber(updated) <= 0 then
        return ""
    end
    return tostring(workshopID) .. "=" .. tostring(math.floor(tonumber(updated)))
end

local function smbWorkshopNotesSubmit(request)
    if request == "" or type(SMBManager.smbRuntimeWorkshopNotesRefresh) ~= "function" then
        return
    end
    local accepted, ok, payload = pcall(
        SMBManager.smbRuntimeWorkshopNotesRefresh, request)
    if not accepted then
        print("SMB Manager: Workshop notes refresh failed=" .. tostring(ok))
        return
    end
    if not ok then
        print("SMB Manager: Workshop notes refresh unavailable=" .. tostring(payload))
    else
        local queued = tonumber(string.match(tostring(payload or ""),
            "^queued=(%d+)$")) or 0
        if queued > 0 then
            SMB_MANAGER_WORKSHOP_NOTES_REQUESTED_AT = os.time()
        end
    end
end

local function smbWorkshopNotesRequestRefresh()
    local selector = ModSelector and ModSelector.instance or nil
    local panel = selector and selector.modInfoPanel or nil
    local modInfo = panel and panel.modInfo or nil
    local workshopID = smbDetailsGetWorkshopID(modInfo)
    local times = SMBManager.smbWorkshopTimes[workshopID] or nil
    local updated = times and tonumber(times.updated) or 0
    local request = smbWorkshopNotesBuildRequest(workshopID, updated)
    smbWorkshopNotesSubmit(request)
end

local function smbWorkshopNotesPrefetchRecent()
    local candidates = {}
    for workshopID, times in pairs(SMBManager.smbWorkshopTimes or {}) do
        local updated = tonumber(times.updated) or 0
        if workshopID:match("^%d+$") and updated > 0 then
            candidates[#candidates + 1] = {id = workshopID, updated = updated}
        end
    end
    table.sort(candidates, function(left, right)
        if left.updated == right.updated then
            return left.id < right.id
        end
        return left.updated > right.updated
    end)
    local request = {}
    for index = 1, math.min(#candidates, SMB_MANAGER_WORKSHOP_NOTES_PREFETCH_LIMIT) do
        local item = candidates[index]
        request[#request + 1] = smbWorkshopNotesBuildRequest(item.id, item.updated)
    end
    smbWorkshopNotesSubmit(table.concat(request, ";"))
end

function SMBManager.smbWorkshopRequestNotesRefresh()
    smbWorkshopNotesPrefetchRecent()
end

local function smbWorkshopHasCache()
    for _ in pairs(SMBManager.smbWorkshopTimes or {}) do
        return true
    end
    return false
end

local function smbWorkshopGetTimes(workshopID)
    local cached = SMBManager.smbWorkshopTimes[workshopID]
    if cached then
        return tonumber(cached.created) or 0, tonumber(cached.updated) or 0
    end
    return 0, 0
end

local function smbWorkshopReadLiveState(details)
    return details:getState()
end

local function smbWorkshopGetLiveState(workshopID)
    local details = SMBManager.smbWorkshopDetails and SMBManager.smbWorkshopDetails[workshopID] or nil
    if not details then
        return nil
    end
    local ok, state = pcall(smbWorkshopReadLiveState, details)
    if not ok or not state then
        return nil
    end
    return tostring(state)
end

local function smbWorkshopGetUnknownStateText(workshopID)
    if workshopID == "" then
        return getText("UI_SMB_Manager_NotApplicable")
    end
    if SMB_MANAGER_QUERY_STATE == "running" or SMB_MANAGER_QUERY_STATE == "idle" then
        return getText("UI_SMB_Manager_WorkshopLoading")
    end
    return getText("UI_SMB_Manager_NotVerified")
end

local function smbWorkshopGetInstalledText(workshopID, state)
    if state == "Installed" or state == "NeedsUpdate" then
        return getText("UI_SMB_Manager_Yes")
    end
    if state == "NotSubscribed" then
        return getText("UI_SMB_Manager_No")
    end
    if state == "Downloading" then
        return getText("UI_SMB_Manager_Downloading")
    end
    return smbWorkshopGetUnknownStateText(workshopID)
end

local function smbWorkshopGetPendingText(workshopID, state)
    if state == "NeedsUpdate" then
        return getText("UI_SMB_Manager_Yes")
    end
    if state == "Installed" then
        return getText("UI_SMB_Manager_No")
    end
    if state == "Downloading" then
        return getText("UI_SMB_Manager_Downloading")
    end
    if state == "NotSubscribed" or workshopID == "" then
        return getText("UI_SMB_Manager_NotApplicable")
    end
    return smbWorkshopGetUnknownStateText(workshopID)
end

local function smbDetailsFormatWorkshopTime(workshopID, timestamp)
    if workshopID == "" then
        return getText("UI_SMB_Manager_NotAvailable")
    end
    timestamp = tonumber(timestamp) or 0
    if timestamp > 0 then
        return os.date("%Y-%m-%d %H:%M", timestamp)
    end
    if SMB_MANAGER_QUERY_STATE == "running" or SMB_MANAGER_QUERY_STATE == "idle" then
        return getText("UI_SMB_Manager_WorkshopLoading")
    end
    return getText("UI_SMB_Manager_WorkshopUnavailable")
end

local function smbDetailsFormatRelativeWorkshopTime(workshopID, timestamp)
    if workshopID == "" then
        return getText("UI_SMB_Manager_NotAvailable")
    end
    timestamp = tonumber(timestamp) or 0
    if timestamp <= 0 then
        return smbDetailsFormatWorkshopTime(workshopID, timestamp)
    end
    local elapsed = math.max(0, os.time() - timestamp)
    if elapsed < 60 then
        return getText("UI_SMB_Manager_TimeJustNow")
    end
    if elapsed < 60 * 60 then
        local minutes = math.floor(elapsed / 60)
        if minutes == 1 then
            return getText("UI_SMB_Manager_TimeMinuteAgo")
        end
        return getText("UI_SMB_Manager_TimeMinutesAgo", minutes)
    end
    if elapsed < 24 * 60 * 60 then
        local hours = math.floor(elapsed / (60 * 60))
        if hours == 1 then
            return getText("UI_SMB_Manager_TimeHourAgo")
        end
        return getText("UI_SMB_Manager_TimeHoursAgo", hours)
    end
    if elapsed < 30 * 24 * 60 * 60 then
        local days = math.floor(elapsed / (24 * 60 * 60))
        if days == 1 then
            return getText("UI_SMB_Manager_TimeDayAgo")
        end
        return getText("UI_SMB_Manager_TimeDaysAgo", days)
    end
    if elapsed < 365 * 24 * 60 * 60 then
        local months = math.floor(elapsed / (30 * 24 * 60 * 60))
        if months == 1 then
            return getText("UI_SMB_Manager_TimeMonthAgo")
        end
        return getText("UI_SMB_Manager_TimeMonthsAgo", months)
    end
    local years = math.floor(elapsed / (365 * 24 * 60 * 60))
    if years == 1 then
        return getText("UI_SMB_Manager_TimeYearAgo")
    end
    return getText("UI_SMB_Manager_TimeYearsAgo", years)
end

local function smbDetailsTrim(value)
    return string.match(tostring(value or ""), "^%s*(.-)%s*$") or ""
end

local function smbDetailsPlainChangeLine(value)
    local text = tostring(value or "")
    text = string.gsub(text, "<!%-%-[%s%S]-%-%->", "")
    text = string.gsub(text, "%*%*%*(.-)%*%*%*", "%1")
    text = string.gsub(text, "%*%*(.-)%*%*", "%1")
    text = string.gsub(text, "__(.-)__", "%1")
    text = string.gsub(text, "%*(.-)%*", "%1")
    text = string.gsub(text, "_(.-)_", "%1")
    text = string.gsub(text, "~~(.-)~~", "%1")
    text = string.gsub(text, "`(.-)`", "%1")
    text = string.gsub(text, "%[(.-)%]%((.-)%)", "%1")
    text = string.gsub(text, "^[-*+]%s+", "")
    text = string.gsub(text, "%s+", " ")
    return smbDetailsTrim(text)
end

local function smbDetailsReadChangelog(modID, filename)
    if modID == "" or type(getModFileReader) ~= "function" then
        return nil
    end
    local ok, reader = pcall(getModFileReader, modID, filename, false)
    if not ok or not reader then
        return nil
    end
    local lines = {}
    local line = reader:readLine()
    while line do
        lines[#lines + 1] = line
        line = reader:readLine()
    end
    reader:close()
    return lines
end

local function smbDetailsLatestMarkdown(lines)
    local title = nil
    local content = {}
    for _, raw in ipairs(lines or {}) do
        local line = smbDetailsTrim(raw)
        local heading = string.match(line, "^#%s+(.+)$")
        if heading and not title then
            title = smbDetailsPlainChangeLine(heading)
        elseif heading and title then
            break
        elseif title and line ~= "" then
            content[#content + 1] = smbDetailsPlainChangeLine(line)
        end
    end
    if not title and #content == 0 then
        return nil
    end
    local body = table.concat(content, " ")
    if title and body ~= "" then
        return title .. " - " .. body
    end
    return title or body
end

local function smbDetailsLatestText(lines)
    local entries = {}
    local title = nil
    local content = {}
    local inConfig = false
    local function finish()
        if title and title ~= "" and not inConfig then
            local body = table.concat(content, " ")
            entries[#entries + 1] = body ~= "" and (title .. " - " .. body) or title
        end
        title = nil
        content = {}
        inConfig = false
    end
    for _, raw in ipairs(lines or {}) do
        local line = smbDetailsTrim(raw)
        local header = string.match(line, "^%[%s*(.-)%s*%]$")
            or string.match(line, "^###%s*(.-)%s*###$")
        local separator = string.match(line, "^%[%s*%-+%s*%]$")
        if separator then
            finish()
        elseif header then
            if header == "ALERT_CONFIG" then
                finish()
                inConfig = true
            elseif header ~= "------" then
                finish()
                title = smbDetailsPlainChangeLine(header)
            end
        elseif title and not inConfig and line ~= "" then
            content[#content + 1] = smbDetailsPlainChangeLine(line)
        end
    end
    finish()
    return entries[#entries]
end

local function smbDetailsTruncateChangeNote(value)
    local text = smbDetailsPlainChangeLine(value)
    if text == "" then
        return getText("UI_SMB_Manager_NoChangeNotes")
    end
    if #text > SMB_MANAGER_CHANGELOG_MAX_CHARS then
        return string.sub(text, 1, SMB_MANAGER_CHANGELOG_MAX_CHARS - 3) .. "..."
    end
    return text
end

local function smbDetailsGetLocalChangeNote(modInfo)
    local modID = modInfo and modInfo:getId() or ""
    local markdown = smbDetailsReadChangelog(modID, "ChangeLog.md")
    local note = markdown and smbDetailsLatestMarkdown(markdown) or nil
    if not note then
        local text = smbDetailsReadChangelog(modID, "ChangeLog.txt")
        note = text and smbDetailsLatestText(text) or nil
    end
    local full = smbDetailsPlainChangeLine(note)
    return smbDetailsTruncateChangeNote(full), full
end

local function smbDetailsGetChangeNote(modInfo, workshopID, timeUpdated)
    smbWorkshopNotesLoadCache()
    local cached = SMBManager.smbWorkshopNotes[workshopID]
    if cached and tonumber(cached.updated) == tonumber(timeUpdated)
        and cached.status == "ok" and cached.note ~= "" then
        return smbDetailsTruncateChangeNote(cached.note), cached.note
    end
    if cached and tonumber(cached.updated) == tonumber(timeUpdated)
        and cached.status == "rate" then
        return getText("UI_SMB_Manager_WorkshopNotesRateLimited")
    end
    if workshopID ~= "" and tonumber(timeUpdated) > 0
        and SMB_MANAGER_WORKSHOP_NOTES_REQUESTED_AT > 0
        and os.time() - SMB_MANAGER_WORKSHOP_NOTES_REQUESTED_AT < 120 then
        return getText("UI_SMB_Manager_WorkshopNotesLoading")
    end
    return smbDetailsGetLocalChangeNote(modInfo)
end

local function smbWorkshopGetSourceText(workshopID)
    if workshopID == "" then
        return getText("UI_SMB_Manager_NotApplicable")
    end
    return getText("UI_SMB_Manager_WorkshopLocalSteam")
end

local function smbWorkshopGetObservedAtText(workshopID)
    if workshopID == "" then
        return getText("UI_SMB_Manager_NotApplicable")
    end
    if SMB_MANAGER_WORKSHOP_OBSERVED_AT > 0 then
        local observed = os.date("%Y-%m-%d %H:%M", SMB_MANAGER_WORKSHOP_OBSERVED_AT)
        if SMB_MANAGER_QUERY_STATE == "running" then
            return getText("UI_SMB_Manager_WorkshopRefreshingAt", observed)
        end
        if SMB_MANAGER_QUERY_STATE == "cached" then
            return getText("UI_SMB_Manager_WorkshopCachedAt", observed)
        end
        return observed
    end
    if SMB_MANAGER_QUERY_STATE == "running" or SMB_MANAGER_QUERY_STATE == "idle" then
        return getText("UI_SMB_Manager_WorkshopLoading")
    end
    if smbWorkshopHasCache() then
        return getText("UI_SMB_Manager_WorkshopCachePreserved")
    end
    return getText("UI_SMB_Manager_NotVerified")
end

local function smbDetailsDrawFallbackParam(param, value)
    param:drawRectBorder(0, 0, param.borderX, param.height, param.borderColor.a, param.borderColor.r, param.borderColor.g, param.borderColor.b)
    param:drawText(param.name, param.borderX - SMB_MANAGER_UI_BORDER_SPACING - param.labelWidth, 2, 0.9, 0.9, 0.9, 0.9, UIFont.Small)
    param:drawText(value, param.borderX + SMB_MANAGER_UI_BORDER_SPACING, 2, 0.72, 0.72, 0.72, 0.9, UIFont.Small)
end

local function smbDetailsGetLoadOrder(panel, modInfo)
    if not panel.parent or not panel.parent.model then
        return getText("UI_SMB_Manager_NotAvailable")
    end
    local activeMods = panel.parent.model:getActiveMods()
    if not activeMods then
        return getText("UI_SMB_Manager_NotAvailable")
    end
    local mods = activeMods:getMods()
    if not mods then
        return getText("UI_SMB_Manager_NotAvailable")
    end
    local modID = modInfo:getId()
    for index = 0, mods:size() - 1 do
        if mods:get(index) == modID then
            return tostring(index + 1)
        end
    end
    return getText("UI_SMB_Manager_NotInActiveOrder")
end

local function smbDetailsFindModData(panel, modInfo)
    local sortedMods = panel and panel.parent and panel.parent.model and panel.parent.model.sortedMods or nil
    for _, modData in ipairs(sortedMods or {}) do
        if modData.modInfo == modInfo or modData.modId == modInfo:getId() then
            return modData
        end
    end
    return nil
end

function SMBManager.smbWorkshopGetTimeUpdated(modData)
    local workshopID = smbDetailsGetWorkshopID(modData and modData.modInfo)
    local _, timeUpdated = smbWorkshopGetTimes(workshopID)
    return timeUpdated
end

function SMBManager.smbWorkshopGetTimeInstalled(modData)
    local workshopID = smbDetailsGetWorkshopID(modData and modData.modInfo)
    if workshopID == "" then
        return 0
    end
    if modData and modData.smbWorkshopInstallTime ~= nil then
        return modData.smbWorkshopInstallTime
    end
    if type(SMBManager.smbRuntimeWorkshopInstallTimestamp) ~= "function" then
        return 0
    end
    local ok, payload = SMBManager.smbRuntimeWorkshopInstallTimestamp(
        workshopID)
    if not ok then
        return 0
    end
    local timestamp = tonumber(payload) or 0
    if modData then
        modData.smbWorkshopInstallTime = math.max(0, timestamp)
    end
    return math.max(0, timestamp)
end

function SMBManager.smbWorkshopQueryIsRunning()
    return SMB_MANAGER_QUERY_STATE == "running"
end

local function smbWorkshopRefreshCurrentDetails()
    local selector = ModSelector and ModSelector.instance or nil
    if selector and selector.modInfoPanel then
        SMBManager.smbDetailsRefresh(selector.modInfoPanel)
    end
end

local function smbWorkshopRefreshSortedList()
    local selector = ModSelector and ModSelector.instance or nil
    if selector and selector.modListPanel then
        selector.modListPanel:updateView()
    end
    smbWorkshopRefreshCurrentDetails()
end

local function smbWorkshopCollectInstalledIDs()
    local workshopIDs = {}
    local seen = {}
    local steamIDs = getSteamWorkshopItemIDs and getSteamWorkshopItemIDs() or nil
    if steamIDs then
        for index = 1, steamIDs:size() do
            local workshopID = tostring(steamIDs:get(index - 1) or "")
            if workshopID ~= "" and not seen[workshopID] then
                workshopIDs[#workshopIDs + 1] = workshopID
                seen[workshopID] = true
            end
        end
        return workshopIDs
    end
    for _, directory in ipairs(getModDirectoryTable() or {}) do
        local modInfo = getModInfo(directory)
        if modInfo then
            local workshopID = smbDetailsGetWorkshopID(modInfo)
            if workshopID ~= "" and not seen[workshopID] then
                workshopIDs[#workshopIDs + 1] = workshopID
                seen[workshopID] = true
            end
        end
    end
    return workshopIDs
end

local function smbWorkshopBuildRequest(workshopIDs)
    local ids = java.util.ArrayList.new()
    for _, workshopID in ipairs(workshopIDs) do
        ids:add(workshopID)
    end
    return ids
end

local function smbWorkshopStoreResponse(info)
    SMBManager.smbWorkshopDetails = SMBManager.smbWorkshopDetails or {}
    if not info then
        return 0
    end
    local returned = 0
    for index = 1, info:size() do
        local details = info:get(index - 1)
        local workshopID = tostring(details:getIDString())
        SMBManager.smbWorkshopDetails[workshopID] = details
        local cached = SMBManager.smbWorkshopTimes[workshopID] or {created = 0, updated = 0}
        local timeCreated = tonumber(details:getTimeCreated()) or 0
        local timeUpdated = tonumber(details:getTimeUpdated()) or 0
        if timeCreated > 0 and (tonumber(cached.created) or 0) <= 0 then
            cached.created = timeCreated
        end
        if timeUpdated > (tonumber(cached.updated) or 0) then
            cached.updated = timeUpdated
        end
        SMBManager.smbWorkshopTimes[workshopID] = cached
        returned = returned + 1
    end
    return returned
end

function SMBManager.smbDetailsRefresh(panel)
    if not panel or not panel.modInfo or not panel.smbDetailsRows then
        return
    end
    local modInfo = panel.modInfo
    local workshopID = smbDetailsGetWorkshopID(modInfo)
    local modData = smbDetailsFindModData(panel, modInfo)
    local timeCreated, timeUpdated = smbWorkshopGetTimes(workshopID)
    local liveState = smbWorkshopGetLiveState(workshopID)
    if workshopID ~= "" and timeUpdated > 0 then
        smbWorkshopNotesRequestRefresh()
    end
    panel.smbDetailsRows[1]:setValue(smbDetailsFormatWorkshopTime(workshopID, timeCreated))
    panel.smbDetailsRows[2]:setValue(smbWorkshopGetInstalledText(workshopID, liveState))
    panel.smbDetailsRows[3]:setValue(smbDetailsFormatRelativeWorkshopTime(workshopID, timeUpdated))
    local notePreview, fullNote = smbDetailsGetChangeNote(modInfo,
        workshopID, timeUpdated)
    panel.smbDetailsRows[4]:setValue(fullNote ~= nil and fullNote ~= "" and fullNote or notePreview)
    panel.smbDetailsRows[4].smbFullNote = fullNote
    panel.smbDetailsRows[4].smbNoteTitle = modInfo:getName()
    panel.smbDetailsRows[5]:setValue(smbWorkshopGetPendingText(workshopID, liveState))
    panel.smbDetailsRows[6]:setValue(smbWorkshopGetSourceText(workshopID))
    panel.smbDetailsRows[7]:setValue(smbWorkshopGetObservedAtText(workshopID))
    panel.smbDetailsRows[8]:setValue(SMBManager.smbTagsGetDisplayValue(modData))
    panel.smbDetailsRows[9]:setValue(smbDetailsGetLoadOrder(panel, modInfo))
    panel:recalcSize()
end

function SMBManager.smbWorkshopOnQueryFinished(status, info)
    SMBManager.smbWorkshopClearInstallTimes()
    SMB_MANAGER_QUERY_RETURNED_COUNT = 0
    if status == "Completed" then
        SMB_MANAGER_QUERY_RETURNED_COUNT = smbWorkshopStoreResponse(info)
        if SMB_MANAGER_QUERY_RETURNED_COUNT == SMB_MANAGER_QUERY_EXPECTED_COUNT then
            SMB_MANAGER_WORKSHOP_OBSERVED_AT = os.time()
            SMB_MANAGER_QUERY_STATE = "completed"
        else
            SMB_MANAGER_QUERY_STATE = smbWorkshopHasCache() and "cached" or "unavailable"
        end
        smbWorkshopSaveCache()
        smbWorkshopNotesPrefetchRecent()
    else
        SMB_MANAGER_QUERY_STATE = smbWorkshopHasCache() and "cached" or "unavailable"
    end
    if tostring(status) ~= "Completed" then
        print("SMB Manager: Workshop metadata status=" .. tostring(status) .. " expected=" .. tostring(SMB_MANAGER_QUERY_EXPECTED_COUNT) .. " returned=" .. tostring(SMB_MANAGER_QUERY_RETURNED_COUNT) .. " cache=" .. tostring(SMB_MANAGER_QUERY_STATE))
    end
    smbWorkshopRefreshSortedList()
    if SMB_MANAGER_QUERY_REFRESH_PENDING then
        SMB_MANAGER_QUERY_REFRESH_PENDING = false
        SMB_MANAGER_QUERY_STARTED = false
        SMBManager.smbWorkshopEnsureQuery()
    end
end

local function smbWorkshopRunOfficialQuery(request)
    querySteamWorkshopItemDetails(request, SMBManager.smbWorkshopOnQueryFinished, nil)
end

function SMBManager.smbWorkshopEnsureQuery()
    if SMB_MANAGER_QUERY_STARTED then
        return
    end
    SMB_MANAGER_QUERY_STARTED = true
    if not getSteamModeActive() then
        SMB_MANAGER_QUERY_STATE = smbWorkshopHasCache() and "cached" or "unavailable"
        smbWorkshopRefreshSortedList()
        return
    end
    local workshopIDs = smbWorkshopCollectInstalledIDs()
    if #workshopIDs == 0 then
        SMB_MANAGER_QUERY_STATE = smbWorkshopHasCache() and "cached" or "unavailable"
        smbWorkshopRefreshSortedList()
        return
    end
    SMB_MANAGER_QUERY_STATE = "running"
    SMBManager.smbWorkshopDetails = SMBManager.smbWorkshopDetails or {}
    SMB_MANAGER_QUERY_EXPECTED_COUNT = #workshopIDs
    SMB_MANAGER_QUERY_RETURNED_COUNT = 0
    local ok = pcall(smbWorkshopRunOfficialQuery, smbWorkshopBuildRequest(workshopIDs))
    if not ok then
        SMB_MANAGER_QUERY_STATE = smbWorkshopHasCache() and "cached" or "unavailable"
        print("SMB Manager: Workshop metadata status=RequestError expected=" .. tostring(SMB_MANAGER_QUERY_EXPECTED_COUNT) .. " returned=0 cache=" .. tostring(SMB_MANAGER_QUERY_STATE))
        smbWorkshopRefreshSortedList()
    end
end

function SMBManager.smbWorkshopRequestRefresh()
    if SMB_MANAGER_QUERY_STATE == "running" then
        SMB_MANAGER_QUERY_REFRESH_PENDING = true
        return
    end
    if SMB_MANAGER_WORKSHOP_OBSERVED_AT > 0 and os.time() - SMB_MANAGER_WORKSHOP_OBSERVED_AT < SMB_MANAGER_REFRESH_MIN_INTERVAL then
        return
    end
    SMB_MANAGER_QUERY_STARTED = false
    SMBManager.smbWorkshopEnsureQuery()
end

function SMBManager.smbWorkshopOnMainMenuEnter()
    SMBManager.smbWorkshopClearInstallTimes()
    SMBManager.smbWorkshopEnsureQuery()
end

function SMBManager.smbWorkshopOnInventoryReloaded()
    SMBManager.smbWorkshopEnsureQuery()
end

function SMBManager.smbWorkshopOnModsModified()
    SMBManager.smbWorkshopClearInstallTimes()
    if SMB_MANAGER_QUERY_STATE == "running" then
        SMB_MANAGER_QUERY_REFRESH_PENDING = true
        return
    end
    SMB_MANAGER_QUERY_STARTED = false
    SMBManager.smbWorkshopEnsureQuery()
end

function SMBManager.smbWorkshopClearInstallTimes()
    local selector = ModSelector and ModSelector.instance or nil
    local mods = selector and selector.model and selector.model.sortedMods or nil
    for _, modData in ipairs(mods or {}) do
        modData.smbWorkshopInstallTime = nil
    end
end

Events.OnMainMenuEnter.Add(SMBManager.smbWorkshopOnMainMenuEnter)
Events.OnModsModified.Add(SMBManager.smbWorkshopOnModsModified)

local function smbWorkshopNotesOnTick()
    if not ModSelector or not ModSelector.instance or not ModSelector.instance:isReallyVisible() then
        return
    end
    SMB_MANAGER_WORKSHOP_NOTES_POLL_TICKS = SMB_MANAGER_WORKSHOP_NOTES_POLL_TICKS + 1
    if SMB_MANAGER_WORKSHOP_NOTES_POLL_TICKS < 60 then
        return
    end
    SMB_MANAGER_WORKSHOP_NOTES_POLL_TICKS = 0
    if smbWorkshopNotesLoadCache() then
        smbWorkshopRefreshSortedList()
    end
end

Events.OnTick.Add(smbWorkshopNotesOnTick)

function SMBManager.smbDetailsUpdateView(panel, modInfo)
    local selectionChanged = panel.smbDetailsLastModInfo ~= modInfo
    panel.smbOriginalUpdateView(panel, modInfo)
    if selectionChanged then
        panel.smbDetailsLastModInfo = modInfo
        panel:setYScroll(0)
    end
    panel:recalcSize()
    SMBManager.smbDetailsRefresh(panel)
end

function SMBManager.smbDetailsPanelPrerender(panel)
    panel:setStencilRect(0, 0, panel:getWidth(), panel:getHeight())
    panel.smbOriginalPrerender(panel)
end

function SMBManager.smbDetailsPanelRender(panel)
    panel.smbOriginalRender(panel)
    panel:clearStencilRect()
end

function SMBManager.smbDetailsPanelMouseWheel(panel, delta)
    if not panel:isVScrollBarVisible() then
        return panel.smbOriginalOnMouseWheel(panel, delta)
    end
    panel:setYScroll(panel:getYScroll() - delta * SMB_MANAGER_BUTTON_HGT)
    return true
end

function SMBManager.smbDetailsRecalcSize(panel)
    local viewportChanged = panel.smbDetailsViewportWidth ~= panel.width or panel.smbDetailsViewportHeight ~= panel.height
    panel.smbDetailsViewportWidth = panel.width
    panel.smbDetailsViewportHeight = panel.height
    panel.smbOriginalRecalcSize(panel)
    local scrollWidth = panel.vscroll and SMB_MANAGER_VSCROLL_WIDTH or 0
    local contentWidth = math.max(1, panel.width - scrollWidth)
    local detailBorderX = contentWidth / 4.0
    for _, paramName in ipairs(panel.modInfoParams) do
        local param = panel[paramName]
        detailBorderX = math.max(detailBorderX, param.labelWidth + SMB_MANAGER_UI_BORDER_SPACING * 2)
    end
    for _, row in ipairs(panel.smbDetailsRows) do
        detailBorderX = math.max(detailBorderX, row.labelWidth + SMB_MANAGER_UI_BORDER_SPACING * 2)
    end
    for _, paramName in ipairs(panel.modInfoParams) do
        panel[paramName].borderX = detailBorderX
    end
    local rows = panel.smbDetailsRows
    local y = panel.thumbnailPanel:getBottom() - 1
    local function smbDetailsPositionParam(param)
        param:setX(0)
        param:setY(y)
        param:setWidth(contentWidth)
        param:recalcSize()
        param.borderX = detailBorderX
        y = param:getBottom() - 1
    end
    local function smbDetailsPositionRow(row)
        row:setX(0)
        row:setY(y)
        row:setWidth(contentWidth)
        row:recalcSize()
        row.borderX = detailBorderX
        row:setHeight(smbDetailsRowContentHeight(row, contentWidth))
        y = row:getBottom() - 1
    end
    smbDetailsPositionParam(panel.Status)
    smbDetailsPositionRow(rows[3])
    smbDetailsPositionRow(rows[4])
    smbDetailsPositionRow(rows[5])
    smbDetailsPositionRow(rows[9])
    smbDetailsPositionRow(rows[2])
    smbDetailsPositionParam(panel.Version)
    smbDetailsPositionParam(panel.Author)
    smbDetailsPositionRow(rows[8])
    smbDetailsPositionParam(panel.Path)
    smbDetailsPositionParam(panel.Homepage)
    panel.dependenciesPanel.borderX = detailBorderX
    panel.incompatiblePanel.borderX = detailBorderX
    panel.dependenciesPanel:setWidth(contentWidth)
    panel.incompatiblePanel:setWidth(contentWidth)
    panel.dependenciesPanel:setY(y)
    panel.dependenciesPanel:setHeight(smbDetailsInteractionHeight(panel.dependenciesPanel))
    panel.dependenciesPanel:recalcSize()
    panel.incompatiblePanel:setY(panel.dependenciesPanel:getBottom() - 1)
    panel.incompatiblePanel:setHeight(smbDetailsInteractionHeight(panel.incompatiblePanel))
    y = panel.incompatiblePanel:getBottom() - 1
    smbDetailsPositionParam(panel.WorkshopID)
    smbDetailsPositionParam(panel.ModID)
    smbDetailsPositionParam(panel.Source)
    smbDetailsPositionParam(panel.ZomboidVersion)
    smbDetailsPositionRow(rows[1])
    smbDetailsPositionRow(rows[6])
    smbDetailsPositionRow(rows[7])
    panel:setScrollHeight(math.max(panel.height, y + 1))
    panel:updateScrollbars()
    if viewportChanged then
        panel:setYScroll(0)
    end
end

local function smbDetailsDescPosterSize(desc)
    return math.min(200, math.max(120, math.floor(desc.width * 0.32)))
end

function SMBManager.smbDetailsDescRecalcSize(desc)
    desc.smbOriginalRecalcSize(desc)
    local posterSize = smbDetailsDescPosterSize(desc)
    desc.richText:setX(SMB_MANAGER_UI_BORDER_SPACING + 1)
    desc.richText:setY(SMB_MANAGER_UI_BORDER_SPACING + 1)
    desc.richText:setWidth(math.max(1, desc.width - posterSize - SMB_MANAGER_UI_BORDER_SPACING * 2 - 2))
    desc.richText:setHeight(math.max(1, desc.height - SMB_MANAGER_UI_BORDER_SPACING * 2 - 2))
    desc.richText:paginate()
end

function SMBManager.smbDetailsDescRender(desc)
    ISPanelJoypad.render(desc)
    local alpha = desc.tex == Texture.getWhite() and 0.1 or 1.0
    local posterSize = smbDetailsDescPosterSize(desc)
    desc:drawTextureScaled(desc.tex, desc.width - posterSize - SMB_MANAGER_UI_BORDER_SPACING - 1,
        SMB_MANAGER_UI_BORDER_SPACING + 1, posterSize, posterSize, alpha, 1, 1, 1)
end

local function smbDetailsApplyDescLayout(panel)
    local desc = panel and panel.descPanel or nil
    if not desc then
        return
    end
    if not desc.smbOriginalRecalcSize then
        desc.smbOriginalRecalcSize = desc.recalcSize
    end
    desc.recalcSize = SMBManager.smbDetailsDescRecalcSize
    desc.render = SMBManager.smbDetailsDescRender
    desc:recalcSize()
end

function SMBManager.smbDetailsVersionRender(param)
    smbDetailsBeginClip(param)
    local value = param.modInfo and param.modInfo:getModVersion() or ""
    if value == "" then
        smbDetailsDrawFallbackParam(param, getText("UI_SMB_Manager_NotAvailable"))
        param:clearStencilRect()
        return
    end
    param.smbOriginalRender(param)
    param:clearStencilRect()
end

function SMBManager.smbDetailsAuthorRender(param)
    smbDetailsBeginClip(param)
    local value = param.modInfo and param.modInfo:getAuthor() or ""
    if value == "" then
        smbDetailsDrawFallbackParam(param, getText("UI_SMB_Manager_CreatorUnknown"))
        param:clearStencilRect()
        return
    end
    param.smbOriginalRender(param)
    param:clearStencilRect()
end

function SMBManager.smbDetailsHomepageRender(param)
    smbDetailsBeginClip(param)
    local value = param.modInfo and param.modInfo:getUrl() or ""
    if value == "" then
        smbDetailsDrawFallbackParam(param, getText("UI_SMB_Manager_NotAvailable"))
        param:clearStencilRect()
        return
    end
    param.smbOriginalRender(param)
    param:clearStencilRect()
end

function SMBManager.smbDetailsParamRender(param)
    smbDetailsBeginClip(param)
    param.smbOriginalRender(param)
    param:clearStencilRect()
end

local function smbDetailsApplyParamRenderers(panel)
    for _, paramName in ipairs(panel.modInfoParams) do
        local param = panel[paramName]
        if not param.smbOriginalRender then
            param.smbOriginalRender = param.render
        end
        if paramName == "Version" then
            param.render = SMBManager.smbDetailsVersionRender
        elseif paramName == "Author" then
            param.render = SMBManager.smbDetailsAuthorRender
        elseif paramName == "Homepage" then
            param.render = SMBManager.smbDetailsHomepageRender
        else
            param.render = SMBManager.smbDetailsParamRender
        end
    end
end

function SMBManager.smbDetailsPathMouseDown(param)
    if param.source == "Steam" and param.workshopID ~= "" and param.path ~= "" then
        openUrl(param.path)
        param.pressed = false
        return
    end
    param.pressed = true
end

function SMBManager.smbDetailsHomepageMouseDown(param)
    local url = param.modInfo and param.modInfo:getUrl() or ""
    if url ~= "" then
        openUrl(url)
        param.pressed = false
        return
    end
    param.pressed = true
end

function SMBManager.smbDetailsEnhance(panel)
    if not panel then
        return
    end
    if panel.smbManagerDetailsEnhanced then
        panel.updateView = SMBManager.smbDetailsUpdateView
        panel.recalcSize = SMBManager.smbDetailsRecalcSize
        smbDetailsApplyParamRenderers(panel)
        panel.prerender = SMBManager.smbDetailsPanelPrerender
        panel.render = SMBManager.smbDetailsPanelRender
        panel.onMouseWheel = SMBManager.smbDetailsPanelMouseWheel
        for _, param in ipairs({panel.dependenciesPanel, panel.incompatiblePanel}) do
            param.prerender = SMBManager.smbDetailsInteractionPrerender
            param.render = SMBManager.smbDetailsInteractionRender
            param.onMouseWheel = SMBManager.smbDetailsInteractionMouseWheel
            param:removeScrollBars()
        end
        panel.Path.onMouseDown = SMBManager.smbDetailsPathMouseDown
        panel.Homepage.onMouseDown = SMBManager.smbDetailsHomepageMouseDown
        smbDetailsApplyDescLayout(panel)
        panel:recalcSize()
        SMBManager.smbDetailsRefresh(panel)
        return
    end
    panel.smbDetailsRows = {
        SMBManager.ModDetailsRow:new(0, 0, panel.width, getText("UI_SMB_Manager_PublishedAt")),
        SMBManager.ModDetailsRow:new(0, 0, panel.width, getText("UI_SMB_Manager_InstalledOnPC")),
        SMBManager.ModDetailsRow:new(0, 0, panel.width, getText("UI_SMB_Manager_LastKnownWorkshopUpdate")),
        SMBManager.ModDetailsRow:new(0, 0, panel.width, getText("UI_SMB_Manager_ChangeNotes")),
        SMBManager.ModDetailsRow:new(0, 0, panel.width, getText("UI_SMB_Manager_UpdatePending")),
        SMBManager.ModDetailsRow:new(0, 0, panel.width, getText("UI_SMB_Manager_WorkshopDateSource")),
        SMBManager.ModDetailsRow:new(0, 0, panel.width, getText("UI_SMB_Manager_WorkshopObservedAt")),
        SMBManager.ModDetailsRow:new(0, 0, panel.width, getText("UI_SMB_Manager_Tags")),
        SMBManager.ModDetailsRow:new(0, 0, panel.width, getText("UI_SMB_Manager_LoadOrder"))
    }
    panel.smbDetailsRows[3].smbValueFont = UIFont.Medium
    panel.smbDetailsRows[3]:setHeight(SMB_MANAGER_DETAILS_EMPHASIS_HGT)
    panel.smbDetailsRows[4].smbValueMaxLines = SMB_MANAGER_CHANGELOG_MAX_LINES
    for _, row in ipairs(panel.smbDetailsRows) do
        row:initialise()
        row:instantiate()
        panel:addChild(row)
    end
    panel.smbOriginalUpdateView = panel.updateView
    panel.updateView = SMBManager.smbDetailsUpdateView
    panel.smbOriginalPrerender = panel.prerender
    panel.prerender = SMBManager.smbDetailsPanelPrerender
    panel.smbOriginalRender = panel.render
    panel.render = SMBManager.smbDetailsPanelRender
    panel.smbOriginalOnMouseWheel = panel.onMouseWheel
    panel.onMouseWheel = SMBManager.smbDetailsPanelMouseWheel
    panel.smbOriginalRecalcSize = panel.recalcSize
    panel.recalcSize = SMBManager.smbDetailsRecalcSize
    panel.Path.name = getText("UI_SMB_Manager_OfficialLink")
    panel.Path.labelWidth = getTextManager():MeasureStringX(UIFont.Small, panel.Path.name)
    panel.Path.onMouseDown = SMBManager.smbDetailsPathMouseDown
    panel.Homepage.onMouseDown = SMBManager.smbDetailsHomepageMouseDown
    smbDetailsApplyParamRenderers(panel)
    smbDetailsApplyDescLayout(panel)
    for _, param in ipairs({panel.dependenciesPanel, panel.incompatiblePanel}) do
        param.smbOriginalRender = param.render
        param.prerender = SMBManager.smbDetailsInteractionPrerender
        param.render = SMBManager.smbDetailsInteractionRender
        param.onMouseWheel = SMBManager.smbDetailsInteractionMouseWheel
        param:removeScrollBars()
    end
    panel.smbManagerDetailsEnhanced = true
    panel:recalcSize()
    SMBManager.smbDetailsRefresh(panel)
end

smbWorkshopLoadCache()
