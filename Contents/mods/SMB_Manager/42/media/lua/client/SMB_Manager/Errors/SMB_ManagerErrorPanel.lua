--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

if type(isServer) == "function" and isServer() then return end
require "ISUI/ISPanel"
require "ISUI/ISPanelJoypad"
require "ISUI/ISButton"
require "ISUI/ISComboBox"
require "ISUI/ISLabel"
require "ISUI/ISRichTextPanel"

SMBManager = SMBManager or {} -- Shared client namespace for the ModSelector extension.

local SMB_MANAGER_ERROR_FONT_MEDIUM = getTextManager():getFontHeight(UIFont.Medium) -- Vanilla medium font metric used by the missed mods list.
local SMB_MANAGER_ERROR_ROW_HGT = SMB_MANAGER_ERROR_FONT_MEDIUM + 6 -- Row height the vanilla missed mods list uses.
local SMB_MANAGER_ERROR_ROW_GAP = 5 -- Gap the vanilla missed mods list keeps between rows.
local SMB_MANAGER_ERROR_ROW_INSET = 25 -- Left inset the vanilla missed mods list uses.
local SMB_MANAGER_ERROR_TOP = 68 -- Title plus the compact list filter band.
local SMB_MANAGER_ERROR_BUTTON_W = 100 -- Footer button width in the vanilla missed mods window.
local SMB_MANAGER_ERROR_BUTTON_BASE = 30 -- Footer button height in the vanilla missed mods window.
local SMB_MANAGER_ERROR_BUTTON_H = math.max(SMB_MANAGER_ERROR_BUTTON_BASE, getTextManager():getFontHeight(UIFont.Small) + 6) -- Footer button height, or the vanilla BUTTON_HGT of a taller font.
local SMB_MANAGER_ERROR_BUTTON_PAD = 20 -- Text padding of a vanilla ISTextBox button, UI_BORDER_SPACING on each side.
local SMB_MANAGER_ERROR_BUTTON_GAP = 10 -- Vanilla parameter spacing between footer buttons.
local SMB_MANAGER_ERROR_BOTTOM = 60 + SMB_MANAGER_ERROR_BUTTON_H -- Footer band of the vanilla missed mods window, 50 above and 10 below its button.
local SMB_MANAGER_ERROR_BADGE_SIZE = getTextManager():getFontHeight(UIFont.Small) + 6 -- Exactly the BUTTON_HGT the MainScreen gives its own footer buttons.
local SMB_MANAGER_ERROR_BADGE_MARGIN = 4 -- Gap kept between the indicator and the right screen edge.
local SMB_MANAGER_ERROR_BADGE_LIFT = getTextManager():getFontHeight(UIFont.Small) + 40 -- Same bottom offset the MainScreen gives its own footer row.
local SMB_MANAGER_ERROR_IDLE = {r = 0.55, g = 0.55, b = 0.55, a = 1} -- Dimmed glyph while the mouse is away.
local SMB_MANAGER_ERROR_ICON = "media/ui/foraging/questionMark.png" -- Vanilla glyph referenced by path.
local SMB_MANAGER_ERROR_DISC = "media/ui/circle.png" -- Vanilla disc that carries the count in place of the glyph.
local SMB_MANAGER_ERROR_DISC_RING = {r = 0.71, g = 0.69, b = 0.69, a = 1} -- Rim colour sampled from the vanilla glyph.
local SMB_MANAGER_ERROR_DISC_FILL = {r = 0.16, g = 0.16, b = 0.16, a = 1} -- Face colour sampled from the vanilla glyph.
local SMB_MANAGER_ERROR_QUIET = {r = 0.4, g = 0.4, b = 0.4, a = 1} -- Default panel border colour of the game.
local SMB_MANAGER_ERROR_ALERT = {r = 1, g = 0, b = 0, a = 1} -- Colour the MainScreen uses on its report button.
local SMB_MANAGER_ERROR_LIT = {r = 1, g = 1, b = 1, a = 1} -- Text colour the MainScreen pairs with that border.
local SMB_MANAGER_ERROR_TONE = {repaired = {r = 0.45, g = 0.78, b = 0.45, a = 1}, unknown = {r = 0.7, g = 0.7, b = 0.7, a = 1}, continued = {r = 1, g = 0.82, b = 0.32, a = 1}, aborted = {r = 1, g = 0.35, b = 0.35, a = 1}} -- Tone per what the game did, not per an impact the console never states.
local SMB_MANAGER_ERROR_MUTED = {r = 0.45, g = 0.45, b = 0.45, a = 1} -- Tone for a row with nothing to open.
local SMB_MANAGER_ERROR_FONT_SMALL = getTextManager():getFontHeight(UIFont.Small) -- Vanilla small font metric used by the status column.
local SMB_MANAGER_ERROR_PANEL_WIDTH = 720 -- Popup width before clamping to the screen.
local SMB_MANAGER_ERROR_PANEL_HEIGHT = 560 -- Popup height before clamping to the screen.
local SMB_MANAGER_ERROR_MIN_WIDTH = 220 -- Smallest usable popup on a tiny window.
local SMB_MANAGER_ERROR_MIN_HEIGHT = 190 -- Keeps footer and one row visible.
local SMB_MANAGER_ERROR_DETAIL_WIDTH = 640 -- Narrowest popup that fits the four detail buttons.
local SMB_MANAGER_ERROR_WIDE_BUTTON = 150 -- Footer button width for the long copy labels.
local SMB_MANAGER_ERROR_TECH_W = 240 -- Narrowest technical details toggle.
local SMB_MANAGER_ERROR_TECH_BASE = 22 -- Technical details toggle height at the normal font.
local SMB_MANAGER_ERROR_TECH_H = math.max(SMB_MANAGER_ERROR_TECH_BASE, getTextManager():getFontHeight(UIFont.Small) + 6) -- Technical details toggle height, grown with the font like a vanilla button.
local SMB_MANAGER_ERROR_TECH_BAND = SMB_MANAGER_ERROR_TECH_H + 8 -- Height of the technical details toggle band above the copy note.
local SMB_MANAGER_ERROR_NOTE_BASE = 16 -- Line pitch of the copy note at the normal font.
local SMB_MANAGER_ERROR_NOTE_LINE = math.max(SMB_MANAGER_ERROR_NOTE_BASE, getTextManager():getFontHeight(UIFont.Small)) -- Line pitch of the copy note, never below the font height.
local SMB_MANAGER_ERROR_COPY_RESET_MS = 3000 -- How long a copy button keeps saying it copied.
local SMB_MANAGER_ERROR_SHORT_LIMIT = 900 -- Character cap of the Steam comment report.

SMBManager.smbErrorRows = {} -- Rows the player sees in the main list, after the view filter.
SMBManager.smbErrorAllRows = {} -- Grouped rows before the active view filter.
SMBManager.smbErrorHarmless = {} -- Harmless game lines merged per signature, shown in the collapsed section.
SMBManager.smbErrorCounts = {needs = 0, mods = 0, game = 0, harmless = 0, listable = 0} -- Tally behind the badge and its tooltip.
SMBManager.smbErrorHarmlessOpen = false -- True while the harmless section is expanded.
SMBManager.smbErrorClusterOpen = {} -- Groups of same-title cases the player expanded, by group key.
SMBManager.smbErrorTechnicalOpen = false -- True while the technical details section of the detail pane is expanded.
SMBManager.smbErrorFilter = "needs" -- Current list scope: needs, all, mod, engine or repeated.
SMBManager.smbErrorLoadError = nil -- Explicit failure state; never masquerades as an empty list.
SMBManager.smbErrorLoading = false -- Set while the bridge refreshes the ledger.
SMBManager.smbErrorAlert = false -- True while at least one row needs the player.

SMBManager.smbErrorInMenu = true -- True while the main menu owns the screen, where the indicator matches the footer buttons.
SMBManager.ErrorList = ISPanelJoypad:derive("SMBManagerErrorList") -- Scrollable incident list, shaped like the vanilla missed mods list.
SMBManager.ErrorPanel = ISPanelJoypad:derive("SMBManagerErrorPanel") -- Centred window modelled on the vanilla missed mods window.
local SMB_ERROR_VANILLA_BOTTOM_PANEL = type(MainScreen) == "table"
    and MainScreen.setBottomPanelVisible or nil

local function smbErrorLabel(suffix)
    return getText("UI_SMB_Manager_" .. suffix)
end

local function smbErrorSafeText(value, fallback)
    if type(value) == "string" then
        return value
    end
    if type(value) == "number" or type(value) == "boolean" then
        return tostring(value)
    end
    if type(fallback) == "string" then
        return fallback
    end
    return ""
end

local function smbErrorMarkupText(value)
    local text = smbErrorSafeText(value, "")
    local safe = {}
    for index = 1, #text do
        local character = string.sub(text, index, index)
        if character == "<" then
            character = "("
        elseif character == ">" then
            character = ")"
        elseif character == "\r" or character == "\n" then
            character = " "
        end
        safe[#safe + 1] = character
    end
    return table.concat(safe)
end

local function smbErrorRichLines(value)
    local text = smbErrorSafeText(value, "")
    local safe = {}
    local newline = false
    for index = 1, #text do
        local character = string.sub(text, index, index)
        if character == "\r" or character == "\n" then
            if not newline then
                safe[#safe + 1] = " <LINE> "
                newline = true
            end
        else
            if character == "<" then
                character = "("
            elseif character == ">" then
                character = ")"
            end
            safe[#safe + 1] = character
            newline = false
        end
    end
    return table.concat(safe)
end

local function smbErrorInset(width)
    width = tonumber(width) or SMB_MANAGER_ERROR_PANEL_WIDTH
    return math.max(10, math.min(SMB_MANAGER_ERROR_ROW_INSET,
        math.floor(width * 0.04)))
end

local function smbErrorButtonNeed(title, copies)
    local manager = getTextManager()
    local need = manager:MeasureStringX(UIFont.Small, smbErrorSafeText(title, ""))
    if copies then
        need = math.max(need, manager:MeasureStringX(UIFont.Small,
            smbErrorLabel("ErrorCopied")))
    end
    return math.max(SMB_MANAGER_ERROR_BUTTON_W,
        need + SMB_MANAGER_ERROR_BUTTON_PAD)
end

local function smbErrorFooterRows(width, buttons)
    width = math.max(1, tonumber(width) or SMB_MANAGER_ERROR_PANEL_WIDTH)
    local count = math.max(1, #buttons)
    local gap = math.min(SMB_MANAGER_ERROR_BUTTON_GAP,
        math.max(3, math.floor(width * 0.02)))
    local room = math.max(1, width - 20)
    local even = math.max(64, math.min(SMB_MANAGER_ERROR_WIDE_BUTTON,
        math.floor((room - (count - 1) * gap) / count)))
    local needs = {}
    local wide = (count - 1) * gap
    for index, button in ipairs(buttons) do
        needs[index] = smbErrorButtonNeed(button.smbTitle or button.title,
            button.smbKind ~= nil)
        wide = wide + math.max(needs[index], even)
    end
    local rows, row, used = {}, {}, 0
    for index, button in ipairs(buttons) do
        local size = math.min(room, wide <= room
            and math.max(needs[index], even) or needs[index])
        if #row > 0 and used + gap + size > room then
            rows[#rows + 1] = row
            row, used = {}, 0
        end
        used = used + (#row > 0 and gap or 0) + size
        row[#row + 1] = {button = button, width = size}
    end
    rows[#rows + 1] = row
    return rows, gap
end

local function smbErrorFooterNeed(footer)
    local total = SMB_MANAGER_ERROR_ROW_INSET * 2
        + (#footer - 1) * SMB_MANAGER_ERROR_BUTTON_GAP
    for _, item in ipairs(footer) do
        total = total + smbErrorButtonNeed(item.title, item.copies)
    end
    return total
end

local function smbErrorFooterWidth()
    return math.max(smbErrorFooterNeed({{title = smbErrorLabel("ErrorFolder")},
            {title = getText("UI_Ok")}}),
        smbErrorFooterNeed({{title = smbErrorLabel("ErrorBack")},
            {title = smbErrorLabel("ErrorCopy"), copies = true},
            {title = smbErrorLabel("ErrorCopyFull"), copies = true},
            {title = smbErrorLabel("ErrorReport")}}))
end

local function smbErrorTechWidth(width)
    local manager = getTextManager()
    local label = smbErrorLabel("ErrorTechnical")
    local need = math.max(manager:MeasureStringX(UIFont.Small, "+ " .. label),
        manager:MeasureStringX(UIFont.Small, "- " .. label))
        + SMB_MANAGER_ERROR_BUTTON_PAD
    return math.min(math.max(SMB_MANAGER_ERROR_TECH_W, need),
        math.max(1, width - smbErrorInset(width) * 2))
end

local function smbErrorEscape(text)
    local escaped = {}
    local source = tostring(text)
    local magic = {['^'] = true, ['$'] = true, ['('] = true, [')'] = true,
        ['%'] = true, ['.'] = true, ['['] = true, [']'] = true,
        ['*'] = true, ['+'] = true, ['-'] = true, ['?'] = true}
    for index = 1, #source do
        local character = string.sub(source, index, index)
        escaped[#escaped + 1] = magic[character]
            and ("%" .. character) or character
    end
    return table.concat(escaped)
end

local function smbErrorField(report, suffix)
    report = smbErrorSafeText(report, "")
    local value = string.match(report,
        "|%s*" .. smbErrorEscape(smbErrorLabel(suffix)) .. "%s*|%s*(.-)%s*|")
    return value or ""
end

local function smbErrorSection(report, suffix)
    report = smbErrorSafeText(report, "")
    local body = string.match(report, "## "
        .. smbErrorEscape(smbErrorLabel(suffix)) .. "%s*\n+```text\n(.-)```")
    if not body and suffix == "ErrorTrace" then
        body = string.match(report,
            "\n## [^\n]+%s*\n+```text\n(.-)```")
    end
    return body or ""
end

local function smbErrorFit(text, available)
    if type(text) ~= "string" then
        text = smbErrorLabel("ErrorVerdictUnknown")
    end
    available = math.max(24, tonumber(available) or 24)
    local manager = getTextManager()
    if manager:MeasureStringX(UIFont.Medium, text) <= available then
        return text
    end
    local head, tail = 0, 0
    while head + tail < #text do
        local growHead = head <= tail and 1 or 0
        local nextHead = head + growHead
        local nextTail = tail + 1 - growHead
        local candidate = string.sub(text, 1, nextHead) .. "..."
            .. string.sub(text, #text - nextTail + 1)
        if manager:MeasureStringX(UIFont.Medium, candidate) > available then
            break
        end
        head, tail = nextHead, nextTail
    end
    return string.sub(text, 1, head) .. "..."
        .. string.sub(text, #text - tail + 1)
end

local function smbErrorFitEnd(text, available, font)
    local manager = getTextManager()
    if manager:MeasureStringX(font, text) <= available then
        return text
    end
    local kept = ""
    for word in string.gmatch(text, "%S+") do
        local candidate = kept == "" and word or (kept .. " " .. word)
        if manager:MeasureStringX(font, candidate .. "...") > available then
            break
        end
        kept = candidate
    end
    return kept ~= "" and (kept .. "...") or ""
end

local function smbErrorPlaceParts(button, lead, note, room, whole)
    local manager = getTextManager()
    if button.smbCount then
        room = room - manager:MeasureStringX(UIFont.Small, button.smbCount) - 10
    end
    if manager:MeasureStringX(UIFont.Medium, lead) > room then
        button.smbMessage = smbErrorFitEnd(lead, room, UIFont.Medium)
        return
    end
    button.smbMessage = lead
    if note == "" then
        return
    end
    local left = room - manager:MeasureStringX(UIFont.Medium, lead) - 8
    if whole then
        if manager:MeasureStringX(UIFont.Small, note) <= left then
            button.smbNote = note
        end
        return
    end
    local fitted = smbErrorFitEnd(note, left, UIFont.Small)
    if fitted ~= "" then
        button.smbNote = fitted
    end
end

local function smbErrorNow()
    if type(getTimestampMs) == "function" then
        local reached, value = pcall(getTimestampMs)
        if reached and tonumber(value) then
            return tonumber(value)
        end
    end
    return math.floor(os.time() * 1000)
end

local function smbErrorWrap(text, available, font)
    local manager = getTextManager()
    local lines = {}
    local current = ""
    for word in string.gmatch(smbErrorSafeText(text, ""), "%S+") do
        local candidate = current == "" and word or (current .. " " .. word)
        if current ~= "" and manager:MeasureStringX(font, candidate)
                > available then
            lines[#lines + 1] = current
            current = word
        else
            current = candidate
        end
    end
    if current ~= "" then
        lines[#lines + 1] = current
    end
    return lines
end

local function smbErrorDisplayRows()
    local display = {}
    for _, cluster in ipairs(SMBManager.ErrorView.smbClusters(
            SMBManager.smbErrorRows)) do
        if #cluster.rows == 1 then
            display[#display + 1] = {row = cluster.rows[1]}
        else
            local open = SMBManager.smbErrorClusterOpen[cluster.key] == true
            display[#display + 1] = {cluster = cluster, open = open}
            if open then
                for _, row in ipairs(cluster.rows) do
                    display[#display + 1] = {row = row, case = true}
                end
            end
        end
    end
    if #SMBManager.smbErrorHarmless > 0 then
        display[#display + 1] = {header = true}
        if SMBManager.smbErrorHarmlessOpen then
            for _, row in ipairs(SMBManager.smbErrorHarmless) do
                display[#display + 1] = {row = row}
            end
        end
    end
    return display
end

local function smbErrorListContent()
    local lift = #SMBManager.smbErrorRows == 0
        and #SMBManager.smbErrorHarmless > 0 and SMB_MANAGER_ERROR_ROW_HGT or 0
    return math.max(SMB_MANAGER_ERROR_ROW_HGT, 20 + lift
        + #smbErrorDisplayRows()
        * (SMB_MANAGER_ERROR_ROW_HGT + SMB_MANAGER_ERROR_ROW_GAP))
end

local function smbErrorStatusColumn(width)
    local column = 0
    for _, entry in ipairs(smbErrorDisplayRows()) do
        local row = entry.row or (entry.cluster and entry.cluster.rows[1])
        if row and not entry.case then
            column = math.max(column, getTextManager():MeasureStringX(
                UIFont.Small, string.upper(
                    SMBManager.ErrorView.smbStatusLabel(row))))
        end
    end
    return column + smbErrorInset(width) * 2
end

local function smbErrorHarmlessTitle()
    return (SMBManager.smbErrorHarmlessOpen and "- " or "+ ")
        .. getText("UI_SMB_Manager_ErrorHarmlessSection",
            tostring(#SMBManager.smbErrorHarmless))
end

local function smbErrorTokens(report)
    local tokens = {}
    report = smbErrorSafeText(report, "")
    local source = string.match(report, "<!%-%- smb (.-) %-%->") or ""
    local position = 1
    while position <= #source do
        local boundary = string.find(source, "|", position, true)
        local item = string.sub(source, position,
            boundary and boundary - 1 or #source)
        local equals = string.find(item, "=", 1, true)
        if equals and equals > 1 then
            local key = string.sub(item, 1, equals - 1)
            if string.match(key, "^%w+$") then
                tokens[key] = string.sub(item, equals + 1)
            end
        end
        if not boundary then
            break
        end
        position = boundary + 1
    end
    return tokens
end

local function smbErrorWorkshopId(tokens)
    if tokens.workshop and tokens.workshop ~= "" then
        return tokens.workshop
    end
    if tokens.origin ~= "mod" or not tokens.detail or tokens.detail == "" then
        return nil
    end
    if type(SMBManager.smbDiagnosticsWorkshopByName) ~= "function" then
        return nil
    end
    local reached, named = pcall(SMBManager.smbDiagnosticsWorkshopByName)
    if not reached or type(named) ~= "table" then
        return nil
    end
    return named[tokens.detail]
end

local function smbErrorIsSimba(tokens)
    if tokens.origin ~= "mod" or not tokens.detail or tokens.detail == "" then
        return false
    end
    if type(SMBManager.smbDiagnosticsIsSimbaMod) ~= "function" then
        return false
    end
    local reached, simba = pcall(SMBManager.smbDiagnosticsIsSimbaMod, tokens.detail)
    return reached and simba == true
end

local function smbErrorImpactLabel(value)
    if value == "high" then
        return smbErrorLabel("ErrorImpactHigh")
    end
    if value == "info" then
        return smbErrorLabel("ErrorImpactInfo")
    end
    return smbErrorLabel("ErrorImpactMedium")
end

local function smbErrorConfidenceLabel(value)
    if value == "high" then
        return smbErrorLabel("ErrorConfidenceHigh")
    end
    if value == "low" then
        return smbErrorLabel("ErrorConfidenceLow")
    end
    return smbErrorLabel("ErrorConfidenceMedium")
end

local function smbErrorSubsystemLabel(value)
    local known = {lua = "Lua", translation = "Translation", script = "Script",
        animation = "Animation", mod = "Mod", network = "Network",
        ui = "UI", character = "Character", world = "World",
        engine = "Engine"}
    local suffix = known[value] or "Engine"
    return smbErrorLabel("ErrorSubsystem" .. suffix)
end

local function smbErrorActionLabel(value, simba)
    local known = {inspect_mod_frame = "InspectModFrame",
        check_dependency = "CheckDependency",
        inspect_translation = "InspectTranslation", none = "None",
        identify_mod = "IdentifyMod", verify_game = "VerifyGame",
        collect_context = "CollectContext", fix_tiledef = "FixTileDef"}
    local suffix = known[value] or "CollectContext"
    if simba and (suffix == "InspectModFrame" or suffix == "FixTileDef") then
        suffix = suffix .. "Ticket"
    end
    return smbErrorLabel("ErrorAction" .. suffix)
end

local function smbErrorPrimaryFrame(tokens)
    if not tokens.file or tokens.file == "" then
        return ""
    end
    local frame = tokens.file
    if tonumber(tokens.line) and tonumber(tokens.line) > 0 then
        frame = frame .. ":" .. tostring(math.floor(tonumber(tokens.line)))
    end
    if tokens.symbol and tokens.symbol ~= "" then
        frame = frame .. " (" .. tokens.symbol .. ")"
    end
    return smbErrorMarkupText(frame)
end

local function smbErrorProse(report, suffix)
    report = smbErrorSafeText(report, "")
    local body = string.match(report, "## "
        .. smbErrorEscape(smbErrorLabel(suffix)) .. "%s*\n+(.-)\n##")
    if not body and suffix == "ErrorDiagnosis" then
        local candidate = string.match(report, "\n## [^\n]+%s*\n+(.-)\n##")
        if candidate and not string.match(candidate, "^%s*```text") then
            body = candidate
        end
    end
    if not body then
        return ""
    end
    body = string.match(body, "^%s*(.-)%s*$") or ""
    return smbErrorRichLines(body)
end

local function smbErrorTechnical(report, tokens)
    local text = "<LINE> <H2> " .. smbErrorLabel("ErrorDetails")
        .. " <LINE> <TEXT> "
    for _, suffix in ipairs({"ErrorRecovery", "ErrorOrigin", "ErrorInvolved",
            "ErrorWhen", "ErrorOccurrences"}) do
        text = text .. smbErrorLabel(suffix) .. ": "
            .. smbErrorMarkupText(smbErrorField(report, suffix)) .. " <LINE> "
    end
    if tokens.impact and tokens.impact ~= "" then
        text = text .. smbErrorLabel("ErrorImpact") .. ": "
            .. smbErrorImpactLabel(tokens.impact) .. " <LINE> "
    end
    if tokens.confidence and tokens.confidence ~= "" then
        text = text .. smbErrorLabel("ErrorConfidence") .. ": "
            .. smbErrorConfidenceLabel(tokens.confidence) .. " <LINE> "
    end
    if tokens.subsystem and tokens.subsystem ~= "" then
        text = text .. smbErrorLabel("ErrorSubsystem") .. ": "
            .. smbErrorSubsystemLabel(tokens.subsystem) .. " <LINE> "
    end
    local frame = smbErrorPrimaryFrame(tokens)
    if frame ~= "" then
        text = text .. smbErrorLabel("ErrorPrimaryFrame") .. ": "
            .. frame .. " <LINE> "
    end
    if tokens.missing and tokens.missing ~= "" then
        text = text .. smbErrorLabel("ErrorTarget") .. ": "
            .. smbErrorMarkupText(tokens.missing) .. " <LINE> "
    end
    if tokens.callers and tokens.callers ~= "" then
        text = text .. smbErrorLabel("ErrorCallers") .. ": "
            .. smbErrorMarkupText(tokens.callers) .. " <LINE> "
    end
    if tokens.workshop and tokens.workshop ~= "" then
        text = text .. smbErrorLabel("ErrorWorkshop") .. ": "
            .. smbErrorMarkupText(tokens.workshop) .. " <LINE> "
    end
    local reading = smbErrorProse(report, "ErrorDiagnosis")
    if reading ~= "" then
        text = text .. "<LINE> <H2> " .. smbErrorLabel("ErrorDiagnosis")
            .. " <LINE> <TEXT> " .. reading .. " <LINE> <LINE> "
    end
    text = text .. "<H2> " .. smbErrorLabel("ErrorAction")
        .. " <LINE> <TEXT> " .. smbErrorActionLabel(tokens.action, smbErrorIsSimba(tokens))
        .. " <LINE> <LINE> "
    text = text .. "<LINE> <H2> " .. smbErrorLabel("ErrorTrace")
        .. " <LINE> <TEXT> "
        .. smbErrorRichLines(smbErrorSection(report, "ErrorTrace"))
    return text
end

local function smbErrorInfo(report, row)
    local info = smbErrorTokens(report)
    if type(row) == "table" then
        for key, value in pairs(row) do
            if info[key] == nil and (type(value) == "string"
                    or type(value) == "number") then
                info[key] = value
            end
        end
        info.repeats = row.repeats
    end
    info.repeats = tonumber(info.repeats) or tonumber(info.times) or 1
    info.recovery = info.recovery or ""
    return info
end

local function smbErrorRich(report, row, technical)
    report = smbErrorSafeText(report, "")
    local info = smbErrorInfo(report, row)
    local what, affect, act = SMBManager.ErrorView.smbSections(info,
        {workshop = smbErrorWorkshopId(info), simba = smbErrorIsSimba(info)})
    local text = "<CENTRE> <H1> "
        .. smbErrorMarkupText(SMBManager.ErrorView.smbRowTitle(info))
        .. " <LINE> <LINE> "
    text = text .. "<LEFT> <H2> " .. smbErrorLabel("ErrorWhatHappened")
        .. " <LINE> <TEXT> " .. smbErrorRichLines(what) .. " <LINE> <LINE> "
    text = text .. "<H2> " .. smbErrorLabel("ErrorQAffect")
        .. " <LINE> <TEXT> " .. smbErrorRichLines(affect) .. " <LINE> <LINE> "
    text = text .. "<H2> " .. smbErrorLabel("ErrorQDo")
        .. " <LINE> <TEXT> " .. smbErrorRichLines(act) .. " <LINE> "
    if technical then
        text = text .. smbErrorTechnical(report, info)
    end
    return text
end

function SMBManager.smbErrorBadgeTone()
    local badge = SMBManager.smbErrorBadge
    if not badge then
        return
    end
    local alert = SMBManager.smbErrorAlert
        or SMBManager.smbDiagnosticsFailure or SMBManager.smbErrorLoadError
    badge.borderColor = alert and SMB_MANAGER_ERROR_ALERT
        or SMB_MANAGER_ERROR_QUIET
    badge.textureColor = alert and SMB_MANAGER_ERROR_LIT
        or SMB_MANAGER_ERROR_QUIET
end

function SMBManager.smbErrorBadgePrerender(badge)
    local alert = SMBManager.smbErrorAlert
        or SMBManager.smbDiagnosticsFailure or SMBManager.smbErrorLoadError
    badge.textureColor = (badge:isMouseOver() or alert)
        and SMB_MANAGER_ERROR_LIT or SMB_MANAGER_ERROR_IDLE
    ISButton.prerender(badge)
end

function SMBManager.smbErrorBadgeRender(badge)
    local number = SMBManager.smbErrorCounts and SMBManager.smbErrorCounts.needs or 0
    if number <= 0 then
        ISButton.render(badge)
        return
    end
    local glyph = badge.image
    badge.image = nil
    ISButton.render(badge)
    badge.image = glyph
    local disc = getTexture(SMB_MANAGER_ERROR_DISC)
    local side = badge.forcedWidthImage
    local ring, fill = SMB_MANAGER_ERROR_DISC_RING, SMB_MANAGER_ERROR_DISC_FILL
    badge:drawTextureScaledAspect(disc, (badge.width - side) / 2,
        (badge.height - side) / 2, side, side, ring.a, ring.r, ring.g, ring.b)
    badge:drawTextureScaledAspect(disc, (badge.width - side) / 2 + 1,
        (badge.height - side) / 2 + 1, side - 2, side - 2, fill.a, fill.r,
        fill.g, fill.b)
    local text = tostring(number)
    local manager = getTextManager()
    badge:drawTextCentre(text, badge.width / 2,
        (badge.height - manager:getFontHeight(UIFont.Small)) / 2
            - manager:CentreStringYOffset(UIFont.Small, text),
        1, 1, 1, 1, UIFont.Small)
end

function SMBManager.smbErrorBadgeClick(target, button)
    SMBManager.smbErrorOpen()
end

function SMBManager.ErrorList:onRowMouseDown(button)
    for index, rowButton in ipairs(self.smbRows or {}) do
        if rowButton == button then
            self.selected = index
            break
        end
    end
    self:smbActivate(button)
end

function SMBManager.ErrorList:smbActivate(button)
    if not button then
        return
    end
    if button.smbHeader then
        self.parent:smbToggleHarmless()
        return
    end
    if button.smbCluster then
        self.parent:smbToggleCluster(button.smbCluster)
        return
    end
    self.parent:showDetail(button.internal)
end

function SMBManager.ErrorList:onJoypadDirUp(joypadData)
    if #self.smbRows == 0 then
        return
    end
    self.selected = math.max(1, (self.selected or 1) - 1)
    self:setYScroll(math.min(0, -((self.selected - 1)
        * (SMB_MANAGER_ERROR_ROW_HGT + SMB_MANAGER_ERROR_ROW_GAP))))
end

function SMBManager.ErrorList:onJoypadDirDown(joypadData)
    if #self.smbRows == 0 then
        return
    end
    self.selected = math.min(#self.smbRows, (self.selected or 1) + 1)
    local bottom = self.selected
        * (SMB_MANAGER_ERROR_ROW_HGT + SMB_MANAGER_ERROR_ROW_GAP)
    if bottom + self:getYScroll() > self.height then
        self:setYScroll(self.height - bottom)
    end
end

function SMBManager.ErrorList:onJoypadDown(button, joypadData)
    if button == Joypad.AButton and self.smbRows[self.selected or 1] then
        self:smbActivate(self.smbRows[self.selected or 1])
        return
    end
    ISPanelJoypad.onJoypadDown(self, button, joypadData)
end

function SMBManager.ErrorList:onMouseWheel(del)
    if self:getScrollHeight() <= self:getScrollAreaHeight() then
        return false
    end
    self:setYScroll(self:getYScroll() - del * 40)
    return true
end

function SMBManager.ErrorList:prerender()
    ISPanelJoypad.prerender(self)
    self:setStencilRect(0, 0, self.width, self.height)
end

function SMBManager.ErrorList:render()
    ISPanelJoypad.render(self)
    if SMBManager.smbErrorLoading then
        self:drawTextCentre(smbErrorLabel("ErrorLoading"), self.width / 2,
            SMB_MANAGER_ERROR_ROW_GAP, 0.7, 0.7, 0.7, 1, UIFont.Medium)
        self:clearStencilRect()
        self:repaintStencilRect(0, 0, self.width, self.height)
        return
    end
    local failure = SMBManager.smbDiagnosticsFailure or SMBManager.smbErrorLoadError
    if failure then
        self:drawTextCentre(smbErrorLabel("ErrorLoadFailed") .. ": "
            .. tostring(failure), self.width / 2,
            SMB_MANAGER_ERROR_ROW_GAP, 0.95, 0.35, 0.35, 1, UIFont.Medium)
        self:clearStencilRect()
        self:repaintStencilRect(0, 0, self.width, self.height)
        return
    end
    if #SMBManager.smbErrorRows == 0 then
        local empty = SMBManager.smbDiagnosticsPending
            and smbErrorLabel("ErrorLoading")
            or SMBManager.smbErrorFilter == "needs"
            and smbErrorLabel("ErrorNoneNeeds")
            or SMBManager.smbErrorFilter ~= "all"
            and smbErrorLabel("ErrorFilterNone")
            or smbErrorLabel("ErrorNone")
        self:drawTextCentre(empty, self.width / 2,
            SMB_MANAGER_ERROR_ROW_GAP, 0.7, 0.7, 0.7, 1, UIFont.Medium)
        if #(self.smbRows or {}) == 0 then
            self:clearStencilRect()
            self:repaintStencilRect(0, 0, self.width, self.height)
            return
        end
    end
    local offset = self:getYScroll()
    local inset = smbErrorInset(self.width)
    local lift = (SMB_MANAGER_ERROR_ROW_HGT
        - SMB_MANAGER_ERROR_FONT_MEDIUM) / 2
    local badge = (SMB_MANAGER_ERROR_ROW_HGT
        - SMB_MANAGER_ERROR_FONT_SMALL) / 2
    for _, child in ipairs(self.smbRows or {}) do
        local seen = child.y + offset
        if seen + SMB_MANAGER_ERROR_ROW_HGT >= 0 and seen < self.height then
            if self.joypadFocused
                    and self.smbRows[self.selected or 1] == child then
                self:drawRect(child.x, child.y, child.width,
                    SMB_MANAGER_ERROR_ROW_HGT, 0.3, 0.7, 0.35, 0.15)
            end
            if child.smbHeader then
                self:drawText(child.smbMessage, child.x + inset,
                    child.y + lift, 0.7, 0.7, 0.7, 1, UIFont.Medium)
            else
                local tone = child.smbTone
                self:drawText(child.smbStatus,
                    child.x + inset, child.y + badge,
                    tone.r, tone.g, tone.b, tone.a, UIFont.Small)
                local text = child.smbOpens and 1 or SMB_MANAGER_ERROR_MUTED.r
                self:drawText(child.smbMessage, child.x + child.smbColumn,
                    child.y + lift, text, text, text, 1, UIFont.Medium)
                local muted = SMB_MANAGER_ERROR_TONE.unknown
                if child.smbNote then
                    self:drawText(child.smbNote, child.x + child.smbColumn
                        + getTextManager():MeasureStringX(UIFont.Medium,
                            child.smbMessage) + 8, child.y + badge,
                        muted.r, muted.g, muted.b, muted.a, UIFont.Small)
                end
                if child.smbCount then
                    self:drawTextRight(child.smbCount, child.x + child.width
                        - inset, child.y + badge,
                        muted.r, muted.g, muted.b, muted.a, UIFont.Small)
                end
            end
        end
    end
    self:clearStencilRect()
    self:repaintStencilRect(0, 0, self.width, self.height)
end

function SMBManager.ErrorList:createChildren()
    local y = 10
    local display = smbErrorDisplayRows()
    if #SMBManager.smbErrorRows == 0 and #display > 0 then
        y = y + SMB_MANAGER_ERROR_ROW_HGT
    end
    local inset = smbErrorInset(self.width)
    local column = smbErrorStatusColumn(self.width)
    self.smbRows = {}
    for _, entry in ipairs(display) do
        local width = math.max(1, self.width - inset * 2)
        local row = entry.row
        local opens = entry.header or entry.cluster
            or (SMBManager.smbDiagnosticsRead(row.name) and true or false)
        local button = ISButton:new(inset, y,
            width, SMB_MANAGER_ERROR_ROW_HGT, "",
            self, SMBManager.ErrorList.onRowMouseDown)
        button.smbOpens = opens and true or false
        if entry.cluster then
            local cluster = entry.cluster
            local first = cluster.rows[1]
            button.smbCluster = cluster.key
            button.internal = "\n" .. cluster.key
            button.smbStatus = string.upper(
                SMBManager.ErrorView.smbStatusLabel(first))
            button.smbCount = getText("UI_SMB_Manager_ErrorGroupCases",
                tostring(#cluster.rows)) .. " "
                .. getText("UI_SMB_Manager_ErrorRowTimes",
                    tostring(cluster.repeats))
            local lead, kind = SMBManager.ErrorView.smbRowParts(first)
            smbErrorPlaceParts(button, (entry.open and "- " or "+ ") .. lead,
                kind, width - column - 20, false)
            button:setTooltip(cluster.title .. "\n" .. button.smbCount)
            button.smbTone = SMB_MANAGER_ERROR_TONE[first.recovery]
                or SMB_MANAGER_ERROR_TONE.unknown
            button.smbColumn = column
        elseif entry.case then
            local title = SMBManager.ErrorView.smbRowTitle(row)
            local raw = smbErrorSafeText(row.summary, "")
            local label, note = SMBManager.ErrorView.smbCaseLabel(row)
            button.internal = row.name
            button.smbStatus = ""
            if (row.repeats or 1) > 1 then
                button.smbCount = getText("UI_SMB_Manager_ErrorRowTimes",
                    tostring(row.repeats))
            end
            smbErrorPlaceParts(button, label, note,
                width - column - inset - 20, true)
            button:setTooltip(raw ~= "" and (title .. "\n" .. raw) or title)
            button.smbTone = opens and (SMB_MANAGER_ERROR_TONE[row.recovery]
                or SMB_MANAGER_ERROR_TONE.unknown) or SMB_MANAGER_ERROR_MUTED
            button.smbColumn = column + inset
        elseif entry.header then
            button.smbHeader = true
            button.smbMessage = smbErrorFit(smbErrorHarmlessTitle(), width - 20)
            button:setTooltip(smbErrorLabel("ErrorHarmlessTooltip"))
            button.smbTone = SMB_MANAGER_ERROR_MUTED
            button.smbColumn = inset
        else
            local title = SMBManager.ErrorView.smbRowTitle(row)
            local raw = smbErrorSafeText(row.summary, "")
            button.internal = row.name
            button.smbStatus = string.upper(
                SMBManager.ErrorView.smbStatusLabel(row))
            if (row.repeats or 1) > 1 then
                button.smbCount = getText("UI_SMB_Manager_ErrorRowTimes",
                    tostring(row.repeats))
            end
            local lead, kind = SMBManager.ErrorView.smbRowParts(row)
            smbErrorPlaceParts(button, lead, kind, width - column - 20, false)
            button:setTooltip(raw ~= "" and (title .. "\n" .. raw) or title)
            button.smbTone = opens and (SMB_MANAGER_ERROR_TONE[row.recovery]
                or SMB_MANAGER_ERROR_TONE.unknown) or SMB_MANAGER_ERROR_MUTED
            button.smbColumn = column
        end
        self.smbRows[#self.smbRows + 1] = button
        button:initialise()
        button:instantiate()
        button:setEnable(opens and true or false)
        self:addChild(button)
        y = y + SMB_MANAGER_ERROR_ROW_HGT + SMB_MANAGER_ERROR_ROW_GAP
    end
    self:setScrollHeight(y)
    self.selected = math.min(math.max(self.selected or 1, 1),
        math.max(1, #self.smbRows))
end
function SMBManager.ErrorList:new(x, y, width, height)
    local o = ISPanelJoypad.new(self, x, y, width, height)
    setmetatable(o, self)
    self.__index = self
    o.borderColor.a = 0
    o.backgroundColor = {r = 0, g = 0, b = 0, a = 0}
    o.selected = 1
    o.stealJoypadFocusFromParent = false
    return o
end

function SMBManager.ErrorPanel:smbResetCopied()
    local now = nil
    for _, button in ipairs({self.copyButton, self.copyFullButton,
            self.reportButton}) do
        if button and button.smbCopiedAt then
            now = now or smbErrorNow()
            if now - button.smbCopiedAt >= SMB_MANAGER_ERROR_COPY_RESET_MS then
                button.smbCopiedAt = nil
                button:setTitle(button.smbTitle or "")
            end
        end
    end
end

function SMBManager.ErrorPanel:smbNavRows()
    local nav = {}
    for _, cluster in ipairs(SMBManager.ErrorView.smbClusters(
            SMBManager.smbErrorRows)) do
        for _, row in ipairs(cluster.rows) do
            nav[#nav + 1] = row
        end
    end
    if SMBManager.smbErrorHarmlessOpen then
        for _, row in ipairs(SMBManager.smbErrorHarmless) do
            nav[#nav + 1] = row
        end
    end
    return nav
end

function SMBManager.ErrorPanel:prerender()
    ISPanelJoypad.prerender(self)
    if self.detail:isVisible() and self.joyfocus then
        local axisY = getJoypadAimingAxisY(self.joyfocus.id)
        if math.abs(axisY) > 0.75 then
            self.detail:setYScroll(self.detail:getYScroll()
                - axisY * 20)
        end
    end
    self:drawTextCentre(smbErrorLabel("ErrorsTitle"), self.width / 2, 5,
        1, 1, 1, 1, UIFont.Large)
    self:smbResetCopied()
    if self.detail:isVisible() and self.noteLines then
        local y = self.noteY or 0
        for _, line in ipairs(self.noteLines) do
            self:drawText(line, smbErrorInset(self.width), y, 0.7, 0.7, 0.7,
                1, UIFont.Small)
            y = y + SMB_MANAGER_ERROR_NOTE_LINE
        end
    end
    if not self.index or not self.detail:isVisible()
            or not self.prevButton:isVisible() then
        return
    end
    self:drawTextRight(self.index .. "/" .. #self:smbNavRows(),
        self.prevButton.x - 8, 7 + (SMB_MANAGER_ERROR_TOP - 14
            - SMB_MANAGER_ERROR_FONT_SMALL) / 2, 0.7, 0.7, 0.7, 1,
        UIFont.Small)
end

function SMBManager.ErrorPanel:onFilterChanged(combo)
    local filter = combo:getOptionData(combo.selected) or "needs"
    SMBManager.smbErrorSetFilter(filter)
end

function SMBManager.ErrorPanel:updateFilterSummary()
    if not self.filterSummary then
        return
    end
    self.filterSummary:setName(SMBManager.smbDiagnosticsPending
        and smbErrorLabel("ErrorLoading") or getText(
        "UI_SMB_Manager_ErrorFilterSummary",
        tostring(#SMBManager.smbErrorRows),
        tostring(SMBManager.smbErrorCounts.listable or 0)))
    if self.smbSummaryX then
        self.filterSummary:setX(self.smbSummaryX)
    end
end

function SMBManager.ErrorPanel:smbPlaceFooter(buttons)
    if #buttons == 0 then
        return
    end
    local rows, gap = smbErrorFooterRows(self.width, buttons)
    self.smbFooterRows = rows
    self.smbFooterExtra = (#rows - 1)
        * (SMB_MANAGER_ERROR_BUTTON_H + SMB_MANAGER_ERROR_BUTTON_GAP)
    for _, row in ipairs(rows) do
        local total = (#row - 1) * gap
        for _, cell in ipairs(row) do
            total = total + cell.width
        end
        local x = (self.width - total) / 2
        for _, cell in ipairs(row) do
            cell.button:setWidth(cell.width)
            cell.button:setX(x)
            x = x + cell.width + gap
        end
    end
end

function SMBManager.ErrorPanel:smbBottom()
    return SMB_MANAGER_ERROR_BOTTOM + (self.smbFooterExtra or 0)
end

function SMBManager.ErrorPanel:smbDetailFooter()
    local buttons = {self.backButton, self.copyButton, self.copyFullButton}
    if self.reportButton:isVisible() then
        buttons[#buttons + 1] = self.reportButton
    end
    return buttons
end

function SMBManager.ErrorPanel:smbRefreshJoypad()
    self:clearJoypadButtonsList()
    self:clearISButtonB()
    if self.list:isVisible() then
        self:insertNewLineOfButtons(self.filterBox)
        self:insertNewLineOfButtons(self.list)
        if self.folderButton:isVisible() then
            self:insertNewLineOfButtons(self.folderButton, self.okButton)
        else
            self:insertNewLineOfButtons(self.okButton)
        end
    else
        if self.prevButton:isVisible() then
            self:insertNewLineOfButtons(self.prevButton, self.nextButton)
        end
        self:insertNewLineOfButtons(self.techButton)
        local footer = self:smbDetailFooter()
        self:insertNewLineOfButtons(unpack(footer))
    end
    if self.joyfocus then
        local target = self.list:isVisible() and self.list
            or self.backButton
        self:setJoypadFocus(target, self.joyfocus)
    end
end

function SMBManager.ErrorPanel:smbAddButton(label, action)
    local button = ISButton:new(0, self.height - 10 - SMB_MANAGER_ERROR_BUTTON_H,
        SMB_MANAGER_ERROR_BUTTON_W, SMB_MANAGER_ERROR_BUTTON_H, label, self,
        action)
    button.smbTitle = label
    button:initialise()
    button:instantiate()
    self:addChild(button)
    return button
end

function SMBManager.ErrorPanel:smbFit(height, extra, grow)
    local screenHeight = math.max(SMB_MANAGER_ERROR_MIN_HEIGHT,
        getCore():getScreenHeight() - 40)
    local ceiling = SMB_MANAGER_ERROR_PANEL_HEIGHT
        + self:smbBottom() - SMB_MANAGER_ERROR_BOTTOM
        + SMB_MANAGER_ERROR_BUTTON_H - SMB_MANAGER_ERROR_BUTTON_BASE
        + (grow or 0)
    height = math.max(SMB_MANAGER_ERROR_MIN_HEIGHT,
        math.min(height, ceiling, screenHeight))
    if self.height ~= height then
        self:setHeight(height)
    end
    self:setY((getCore():getScreenHeight() - height) / 2)
    for _, button in ipairs({self.okButton, self.folderButton,
            self.copyButton, self.copyFullButton, self.reportButton,
            self.backButton}) do
        button:setY(height - 10 - SMB_MANAGER_ERROR_BUTTON_H)
    end
    local rows = self.smbFooterRows or {}
    for index, row in ipairs(rows) do
        local y = height - 10
            - (#rows - index + 1) * SMB_MANAGER_ERROR_BUTTON_H
            - (#rows - index) * SMB_MANAGER_ERROR_BUTTON_GAP
        for _, cell in ipairs(row) do
            cell.button:setY(y)
        end
    end
    return height - SMB_MANAGER_ERROR_TOP - self:smbBottom()
        - (extra or 0)
end

function SMBManager.ErrorPanel:smbListContent()
    return smbErrorListContent()
end

function SMBManager.ErrorPanel:smbListHeight()
    return SMB_MANAGER_ERROR_TOP + self:smbListContent()
        + self:smbBottom()
end

function SMBManager.ErrorPanel:showList()
    self.report = ""
    self.index = nil
    self.group = nil
    self.noteLines = nil
    local shows = type(isDesktopOpenSupported) == "function"
        and isDesktopOpenSupported()
    self:smbPlaceFooter(shows and {self.folderButton, self.okButton}
        or {self.okButton})
    local inner = self:smbFit(self:smbListHeight())
    self.detail:setVisible(false)
    self.techButton:setVisible(false)
    self.list:setVisible(true)
    self.filterBox:setVisible(true)
    self.filterSummary:setVisible(true)
    self.list:setHeight(inner)
    self.list:setScrollHeight(self:smbListContent())
    self.list:setYScroll(self.listScroll or 0)
    self.okButton:setVisible(true)
    self.folderButton:setVisible(shows)
    self.copyButton:setVisible(false)
    self.copyFullButton:setVisible(false)
    self.reportButton:setVisible(false)
    self.backButton:setVisible(false)
    self.prevButton:setVisible(false)
    self.nextButton:setVisible(false)
    self:updateFilterSummary()
    self:smbRefreshJoypad()
end

function SMBManager.ErrorPanel:smbToggleCluster(key)
    SMBManager.smbErrorClusterOpen[key] =
        not SMBManager.smbErrorClusterOpen[key] or nil
    self.listScroll = self.list:getYScroll()
    self:smbResize(true)
    self:showList()
end

function SMBManager.ErrorPanel:smbToggleHarmless()
    SMBManager.smbErrorHarmlessOpen = not SMBManager.smbErrorHarmlessOpen
    self.listScroll = self.list:getYScroll()
    self:smbResize(true)
    self:showList()
end

function SMBManager.ErrorPanel:onTechnical(button)
    SMBManager.smbErrorTechnicalOpen = not SMBManager.smbErrorTechnicalOpen
    self:smbRenderDetail(self.detailOk)
    self:smbRefreshJoypad()
end
function SMBManager.ErrorPanel:onFolder(button)
    local root = SMBManager.smbDiagnosticsLogRoot
        and SMBManager.smbDiagnosticsLogRoot()
    if not root then
        return
    end
    local opened = false
    if type(isDesktopOpenSupported) == "function"
            and isDesktopOpenSupported() then
        opened = pcall(showFolderInDesktop, root)
    elseif type(openUrl) == "function" then
        opened = pcall(openUrl, root)
    end
    if not opened then
        self:smbShowFolderPath(root)
    end
end

function SMBManager.ErrorPanel:smbShowFolderPath(root)
    local text = getText("UI_SMB_Manager_ErrorFolderPath", tostring(root))
    if luautils and luautils.okModal then
        luautils.okModal(text, true, 520, 150)
    else
        print("SMB Manager: " .. text)
    end
end

function SMBManager.ErrorPanel:smbIndexOf(name)
    for position, row in ipairs(self:smbNavRows()) do
        if row.name == name then
            return position, row
        end
    end
    for position, row in ipairs(SMBManager.smbErrorHarmless) do
        if row.name == name then
            return nil, row
        end
    end
    return nil, nil
end

function SMBManager.ErrorPanel:smbStep(delta)
    local nav = self:smbNavRows()
    local target = SMBManager.ErrorView.smbStep(nav, self.index, delta)
    if not target then
        return
    end
    self:showDetail(nav[target].name)
end

function SMBManager.ErrorPanel:onPrev(button)
    self:smbStep(-1)
end

function SMBManager.ErrorPanel:onNext(button)
    self:smbStep(1)
end

function SMBManager.ErrorPanel:smbRenderDetail(ok)
    self.detailOk = ok
    local inset = smbErrorInset(self.width)
    local tokens = ok and smbErrorInfo(self.report, self.group) or {}
    local workshopID = ok and smbErrorWorkshopId(tokens) or nil
    self.reportButton:setVisible(workshopID ~= nil and not smbErrorIsSimba(tokens))
    self:smbPlaceFooter(self:smbDetailFooter())
    self.detail:setText(ok and smbErrorRich(self.report, self.group,
        SMBManager.smbErrorTechnicalOpen)
        or ("<CENTRE> <TEXT> " .. smbErrorSafeText(self.report, "")))
    self.detail:paginate()
    local lines = {}
    if ok then
        lines = smbErrorWrap(smbErrorLabel("ErrorCopyNote"),
            self.width - inset * 2, UIFont.Small)
    end
    self.noteLines = lines
    local band = SMB_MANAGER_ERROR_TECH_BAND
        + #lines * SMB_MANAGER_ERROR_NOTE_LINE
    local inner = self:smbFit(SMB_MANAGER_ERROR_TOP
        + self.detail:getScrollHeight() + SMB_MANAGER_ERROR_ROW_GAP
        + self:smbBottom() + band, band,
        SMB_MANAGER_ERROR_TECH_H - SMB_MANAGER_ERROR_TECH_BASE
        + #lines * (SMB_MANAGER_ERROR_NOTE_LINE - SMB_MANAGER_ERROR_NOTE_BASE))
    self.detail:setHeight(inner)
    self.detail:paginate()
    self.detail:setYScroll(0)
    self.techButton:setVisible(ok and true or false)
    self.techButton:setWidth(smbErrorTechWidth(self.width))
    self.techButton:setX(inset)
    self.techButton:setY(SMB_MANAGER_ERROR_TOP + inner + 2)
    self.techButton:setTitle((SMBManager.smbErrorTechnicalOpen and "- " or "+ ")
        .. smbErrorLabel("ErrorTechnical"))
    self.noteY = SMB_MANAGER_ERROR_TOP + inner + SMB_MANAGER_ERROR_TECH_BAND
end

function SMBManager.ErrorPanel:showDetail(name)
    if self.list:isVisible() then
        self.listScroll = self.list:getYScroll()
    end
    self.index, self.group = self:smbIndexOf(name)
    local ok, report = SMBManager.smbDiagnosticsRead(name)
    if ok and type(report) ~= "string" then
        ok, report = false, "invalid_error_report"
    elseif not ok then
        report = smbErrorSafeText(report, "invalid_error_report")
    end
    self.report = report
    self.list:setVisible(false)
    self.detail:setVisible(true)
    self.filterBox:setVisible(false)
    self.filterSummary:setVisible(false)
    self.okButton:setVisible(false)
    self.folderButton:setVisible(false)
    self.copyButton:setVisible(true)
    self.copyFullButton:setVisible(true)
    self.backButton:setVisible(true)
    self:smbRenderDetail(ok)
    local many = #self:smbNavRows() > 1 and self.index ~= nil
    self.prevButton:setVisible(many)
    self.nextButton:setVisible(many)
    self.prevButton:bringToTop()
    self.nextButton:bringToTop()
    for _, button in ipairs({self.copyButton, self.copyFullButton,
            self.reportButton}) do
        button.smbCopiedAt = nil
        button:setTitle(button.smbTitle)
    end
    self.copyButton:setEnable(ok)
    self.copyFullButton:setEnable(ok)
    self.reportButton:setEnable(ok)
    self:smbRefreshJoypad()
end

function SMBManager.ErrorPanel:smbClipboardText(kind)
    local row = self.group
    local usable = row and not SMBManager.smbDiagnosticsPending
        and not SMBManager.smbDiagnosticsFailure
    local names = SMBManager.ErrorView.smbReportNames(row)
    if usable and kind == "short"
            and type(SMBManager.smbDiagnosticsShort) == "function" then
        local ok, short = SMBManager.smbDiagnosticsShort(row.group, names)
        if ok and type(short) == "string" and short ~= ""
                and not string.find(short, "^error:") then
            return SMBManager.ErrorView.smbShortFallback(short,
                SMB_MANAGER_ERROR_SHORT_LIMIT)
        end
    end
    local full = nil
    if usable and type(SMBManager.smbDiagnosticsPlain) == "function" then
        local ok, plain = SMBManager.smbDiagnosticsPlain(row.group, names)
        if ok and type(plain) == "string" and plain ~= ""
                and not string.find(plain, "^error:") then
            full = plain
        end
    end
    full = full or smbErrorSafeText(self.report, "")
    if kind == "short" then
        return SMBManager.ErrorView.smbShortFallback(full,
            SMB_MANAGER_ERROR_SHORT_LIMIT)
    end
    return full
end

function SMBManager.ErrorPanel:onCopy(button)
    local text = self:smbClipboardText(button and button.smbKind)
    if not text or text == "" or not Clipboard then
        return
    end
    local copied = pcall(Clipboard.setClipboard, text)
    button.smbCopiedAt = copied and smbErrorNow() or nil
    button:setTitle(copied and smbErrorLabel("ErrorCopied")
        or (button.smbTitle or smbErrorLabel("ErrorCopy")))
end

function SMBManager.ErrorPanel:onReport(button)
    self:onCopy(self.copyButton)
    local workshopID = smbErrorWorkshopId(smbErrorInfo(self.report, self.group))
    if workshopID and type(activateSteamOverlayToWorkshopItem) == "function" then
        pcall(activateSteamOverlayToWorkshopItem, workshopID)
    end
end

function SMBManager.ErrorPanel:onBack(button)
    self:showList()
end
function SMBManager.ErrorPanel:onClose(button)
    local joypadData = self.joyfocus
    local previous = self.prevFocus
    self:setCapture(false)
    self:setVisible(false)
    self:removeFromUIManager()
    SMBManager.smbErrorWindow = nil
    if joypadData and previous then
        joypadData.focus = previous
        updateJoypadFocus(joypadData)
    end
end

function SMBManager.ErrorPanel:isKeyConsumed(key)
    return key == Keyboard.KEY_ESCAPE or key == Keyboard.KEY_RETURN
        or key == Keyboard.KEY_UP or key == Keyboard.KEY_DOWN
end

function SMBManager.ErrorPanel:onKeyRelease(key)
    if key == Keyboard.KEY_ESCAPE then
        if self.detail:isVisible() then
            self:showList()
        else
            self:onClose(nil)
        end
        return
    end
    if not self.list:isVisible() then
        return
    end
    if key == Keyboard.KEY_UP then
        self.list:onJoypadDirUp(nil)
    elseif key == Keyboard.KEY_DOWN then
        self.list:onJoypadDirDown(nil)
    elseif key == Keyboard.KEY_RETURN
            and self.list.smbRows[self.list.selected or 1] then
        self:showDetail(
            self.list.smbRows[self.list.selected or 1].internal)
    end
end

function SMBManager.ErrorPanel:onGainJoypadFocus(joypadData)
    ISPanelJoypad.onGainJoypadFocus(self, joypadData)
    self:smbRefreshJoypad()
end

function SMBManager.ErrorPanel:onLoseJoypadFocus(joypadData)
    self:clearISButtons()
    ISPanelJoypad.onLoseJoypadFocus(self, joypadData)
end

function SMBManager.ErrorPanel:onMouseDownOutside(x, y)
    if x >= 0 and y >= 0 and x <= self.width and y <= self.height then
        return
    end
    self:onClose(nil)
end

function SMBManager.ErrorPanel:createChildren()
    local inset = smbErrorInset(self.width)
    local inner = math.max(1, self.height - SMB_MANAGER_ERROR_BOTTOM)
    self.list = SMBManager.ErrorList:new(0, SMB_MANAGER_ERROR_TOP, self.width,
        inner)
    self.list:initialise()
    self.list:instantiate()

    self.list:addScrollBars()
    self.list:setScrollChildren(true)
    self.list.vscroll.doSetStencil = false
    self:addChild(self.list)
    local filterWidth = math.min(180, math.max(112, self.width - 112))
    self.filterBox = ISComboBox:new(inset, 32, filterWidth, 24, self,
        SMBManager.ErrorPanel.onFilterChanged)
    self.filterBox:initialise()
    self.filterBox:instantiate()
    self.filterBox:addOptionWithData(
        smbErrorLabel("ErrorFilterNeeds"), "needs")
    self.filterBox:addOptionWithData(
        smbErrorLabel("ErrorFilterAll"), "all")
    self.filterBox:addOptionWithData(
        smbErrorLabel("ErrorFilterMods"), "mod")
    self.filterBox:addOptionWithData(
        smbErrorLabel("ErrorFilterEngine"), "engine")
    self.filterBox:addOptionWithData(
        smbErrorLabel("ErrorFilterRepeated"), "repeated")
    self.filterBox:selectData(SMBManager.smbErrorFilter or "needs")
    self:addChild(self.filterBox)
    local filterGap = 10
    local summaryX = inset + filterWidth + filterGap
    self.smbSummaryX = summaryX
    self.filterSummary = ISLabel:new(summaryX, 37, 20, "", 0.7, 0.7, 0.7, 1,
        UIFont.Small, false)
    self.filterSummary:initialise()
    self.filterSummary:setWidth(math.max(1, self.width - summaryX - inset))
    self:addChild(self.filterSummary)
    self.detail = ISRichTextPanel:new(inset,
        SMB_MANAGER_ERROR_TOP, math.max(1, self.width - inset * 2),
        inner)
    self.detail.background = false
    self.detail.autosetheight = false
    self.detail.clip = true
    self.detail.marginRight = self.detail.marginLeft
    self:addChild(self.detail)
    self.detail:addScrollBars()
    local step = math.max(24, SMB_MANAGER_ERROR_TOP - 14)
    self.nextButton = ISButton:new(self.width - inset
        - step, 7, step, step, ">", self, self.onNext)
    self.prevButton = ISButton:new(self.nextButton.x - step - 4, 7, step, step,
        "<", self, self.onPrev)
    for _, button in ipairs({self.prevButton, self.nextButton}) do
        button:initialise()
        button:instantiate()
        button:setFont(UIFont.Small)
        self:addChild(button)
    end
    self.techButton = ISButton:new(inset, SMB_MANAGER_ERROR_TOP,
        smbErrorTechWidth(self.width), SMB_MANAGER_ERROR_TECH_H,
        smbErrorLabel("ErrorTechnical"), self, self.onTechnical)
    self.techButton:initialise()
    self.techButton:instantiate()
    self:addChild(self.techButton)
    self.folderButton = self:smbAddButton(smbErrorLabel("ErrorFolder"),
        self.onFolder)
    self.okButton = self:smbAddButton(getText("UI_Ok"), self.onClose)
    self.backButton = self:smbAddButton(smbErrorLabel("ErrorBack"),
        self.onBack)
    self.backButton.borderColor = {r = 1, g = 0, b = 0, a = 1}
    self.backButton.textColor = {r = 1, g = 1, b = 1, a = 1}
    self.copyButton = self:smbAddButton(smbErrorLabel("ErrorCopy"),
        self.onCopy)
    self.copyButton.smbKind = "short"
    self.copyFullButton = self:smbAddButton(
        smbErrorLabel("ErrorCopyFull"), self.onCopy)
    self.copyFullButton.smbKind = "full"
    self.reportButton = self:smbAddButton(smbErrorLabel("ErrorReport"),
        self.onReport)
    self.copyButton:setTooltip(smbErrorLabel("ErrorCopyTooltip"))
    self.copyFullButton:setTooltip(smbErrorLabel("ErrorCopyFullTooltip"))
    self.reportButton:setTooltip(smbErrorLabel("ErrorReportTooltip"))
    self.folderButton:setTooltip(smbErrorLabel("ErrorFolderTooltip"))
    self:showList()
end

local function smbErrorListWidth()
    local widest = math.max(getTextManager():MeasureStringX(UIFont.Medium,
        smbErrorLabel("ErrorNoneNeeds")), getTextManager():MeasureStringX(
        UIFont.Medium, smbErrorHarmlessTitle()))
    for _, entry in ipairs(smbErrorDisplayRows()) do
        if entry.row then
            widest = math.max(widest, getTextManager():MeasureStringX(
                UIFont.Medium, SMBManager.ErrorView.smbRowTitle(entry.row)))
        end
    end
    local inset = smbErrorInset(SMB_MANAGER_ERROR_PANEL_WIDTH)
    local list = widest + smbErrorStatusColumn(SMB_MANAGER_ERROR_PANEL_WIDTH)
        + 20 + inset * 2
    return math.max(SMB_MANAGER_ERROR_DETAIL_WIDTH, list)
end

function SMBManager.ErrorPanel:new()
    local screenWidth = math.max(SMB_MANAGER_ERROR_MIN_WIDTH,
        getCore():getScreenWidth() - 20)
    local width = math.max(SMB_MANAGER_ERROR_MIN_WIDTH,
        math.min(math.max(math.min(smbErrorListWidth(),
            SMB_MANAGER_ERROR_PANEL_WIDTH), smbErrorFooterWidth()),
            screenWidth))
    local content = smbErrorListContent()
    local height = math.max(SMB_MANAGER_ERROR_MIN_HEIGHT, math.min(
        SMB_MANAGER_ERROR_TOP + content + SMB_MANAGER_ERROR_BOTTOM,
        SMB_MANAGER_ERROR_PANEL_HEIGHT,
        math.max(SMB_MANAGER_ERROR_MIN_HEIGHT,
            getCore():getScreenHeight() - 40)))
    local o = ISPanelJoypad.new(self,
        (getCore():getScreenWidth() - width) / 2,
        (getCore():getScreenHeight() - height) / 2, width, height)
    setmetatable(o, self)
    self.__index = self
    o.backgroundColor.a = 0.9
    o.report = ""
    o:setWantKeyEvents(true)
    return o
end

function SMBManager.ErrorPanel:smbResize(rebuildRows)
    if not self.list or not self.detail then
        return
    end
    local screenWidth = math.max(SMB_MANAGER_ERROR_MIN_WIDTH,
        getCore():getScreenWidth())
    local width = math.max(SMB_MANAGER_ERROR_MIN_WIDTH,
        math.min(math.max(math.min(smbErrorListWidth(),
            SMB_MANAGER_ERROR_PANEL_WIDTH), smbErrorFooterWidth()),
            math.max(SMB_MANAGER_ERROR_MIN_WIDTH, screenWidth - 20)))
    local listVisible = self.list:isVisible()
    local listScroll = self.list:getYScroll()
    local detailScroll = self.detail:getYScroll()
    local widthChanged = self.width ~= width
    self:setWidth(width)
    self:setX((screenWidth - width) / 2)
    local inset = smbErrorInset(width)
    self.list:setX(0)
    self.list:setWidth(width)
    if widthChanged or rebuildRows then
        for _, child in ipairs(self.list.smbRows or {}) do
            self.list:removeChild(child)
        end
        self.list:createChildren()
    end
    local filterWidth = math.min(180, math.max(112, width - 112))
    self.filterBox:setX(inset)
    self.filterBox:setWidth(filterWidth)
    local summaryX = inset + filterWidth + 10
    self.smbSummaryX = summaryX
    self.filterSummary:setX(summaryX)
    self.filterSummary:setWidth(math.max(1, width - summaryX - inset))
    self.detail:setX(inset)
    self.detail:setWidth(math.max(1, width - inset * 2))
    self.detail:paginate()
    local step = math.max(24, SMB_MANAGER_ERROR_TOP - 14)
    self.nextButton:setX(width - inset - step)
    self.nextButton:setWidth(step)
    self.prevButton:setX(self.nextButton.x - step - 4)
    self.prevButton:setWidth(step)
    if listVisible then
        local shows = self.folderButton:isVisible()
        self:smbPlaceFooter(shows and {self.folderButton, self.okButton}
            or {self.okButton})
        local inner = self:smbFit(self:smbListHeight())
        self.list:setHeight(inner)
        self.list:setScrollHeight(self:smbListContent())
        self.list:setYScroll(listScroll)
    else
        self:smbRenderDetail(self.detailOk)
        self.detail:setYScroll(detailScroll)
    end
    self:setX((getCore():getScreenWidth() - self.width) / 2)
    self:smbRefreshJoypad()
end
local function smbErrorRowIsListable(row)
    return row.recovery ~= nil and row.recovery ~= ""
end

local function smbErrorViewState()
    local panel = SMBManager.smbErrorWindow
    if not panel or not panel.list or not panel.detail then
        return nil
    end
    local selected = panel.list.smbRows
        and panel.list.smbRows[panel.list.selected or 1]
    return {
        detail = panel.detail:isVisible(),
        name = panel.group and panel.group.name or nil,
        selected = selected and selected.internal or nil,
        listScroll = panel.list:getYScroll(),
        detailScroll = panel.detail:getYScroll()
    }
end

local function smbErrorRestoreView(state)
    local panel = SMBManager.smbErrorWindow
    if not state or not panel or not panel.list or not panel.detail then
        return
    end
    if state.detail and state.name and panel:smbIndexOf(state.name) then
        panel:showDetail(state.name)
        panel.detail:setYScroll(state.detailScroll or 0)
        return
    end
    panel:showList()
    panel:smbResize(true)
    local selected = 1
    for index, button in ipairs(panel.list.smbRows or {}) do
        if button.internal == state.selected then
            selected = index
            break
        end
    end
    panel.list.selected = selected
    panel.list:setYScroll(state.listScroll or 0)
end

function SMBManager.smbErrorRefreshRows(preserveView)
    local state = preserveView and smbErrorViewState() or nil
    local ok, rows = SMBManager.smbDiagnosticsList()
    if ok and type(rows) ~= "table" then
        ok, rows = false, "invalid_error_rows"
    end
    if ok then
        SMBManager.smbErrorLoadError = nil
    else
        SMBManager.smbErrorLoadError = smbErrorSafeText(rows,
            "invalid_error_rows")
    end
    SMBManager.smbErrorAllRows = {}
    SMBManager.smbErrorRows = {}
    SMBManager.smbErrorHarmless = {}
    SMBManager.smbErrorCounts = {needs = 0, mods = 0, game = 0, harmless = 0,
        listable = 0}
    SMBManager.smbErrorAlert = false
    if not ok then
        return 0
    end
    SMBManager.smbErrorAllRows = SMBManager.ErrorView.smbGroup(rows)
    SMBManager.smbErrorCounts = SMBManager.ErrorView.smbCounts(
        SMBManager.smbErrorAllRows)
    SMBManager.smbErrorHarmless = SMBManager.ErrorView.smbHarmlessGroups(
        SMBManager.smbErrorAllRows)
    SMBManager.smbErrorAlert = SMBManager.smbErrorCounts.needs > 0
    SMBManager.smbErrorApplyFilter(state ~= nil)
    smbErrorRestoreView(state)
    return #SMBManager.smbErrorRows
end

function SMBManager.smbErrorApplyFilter(skipPanel)
    local filter = SMBManager.smbErrorFilter or "needs"
    SMBManager.smbErrorRows = SMBManager.ErrorView.smbFilter(
        SMBManager.smbErrorAllRows, filter)
    if not skipPanel and SMBManager.smbErrorWindow
            and SMBManager.smbErrorWindow.list then
        local panel = SMBManager.smbErrorWindow
        panel:showList()
        panel:smbResize(true)
    end
    return #SMBManager.smbErrorRows
end

function SMBManager.smbErrorSetFilter(filter)
    local allowed = {needs = true, all = true, mod = true, engine = true,
        repeated = true}
    if not allowed[filter] then
        filter = "needs"
    end
    SMBManager.smbErrorFilter = filter
    return SMBManager.smbErrorApplyFilter()
end

function SMBManager.smbErrorOpen()
    if SMBManager.smbErrorWindow then
        SMBManager.smbErrorWindow:onClose(nil)
    end
    SMBManager.smbErrorLoading = true
    local panel = SMBManager.ErrorPanel:new()
    panel:initialise()
    panel:instantiate()
    panel:setCapture(true)
    panel:setAlwaysOnTop(true)
    panel:addToUIManager()
    panel:bringToTop()
    SMBManager.smbErrorWindow = panel
    local refreshed = false
    if type(SMBManager.smbDiagnosticsRefresh) == "function" then
        local reached, result, reason = pcall(SMBManager.smbDiagnosticsRefresh)
        refreshed = reached and result == true
        if not refreshed then
            SMBManager.smbErrorLoadError = smbErrorSafeText(reached and reason or result,
                "diagnostics_refresh_failed")
        end
    else
        SMBManager.smbErrorRefreshRows()
    end
    SMBManager.smbErrorLoading = false
    if refreshed then
        SMBManager.smbErrorBadgeTone()
        SMBManager.smbErrorBadgeTooltip()
    end
    panel:showList()
    local joypadData = JoypadState.getMainMenuJoypad()
    if joypadData then
        panel.prevFocus = joypadData.focus
        joypadData.focus = panel
        updateJoypadFocus(joypadData)
    end
end

local function smbErrorBadgeAnchor()
    if type(MainScreen) ~= "table" or not MainScreen.instance then
        return nil
    end
    local button = MainScreen.instance.reportBug
    if not button or not button:isVisible() then
        return nil
    end
    if not button.x or not button.width then
        return nil
    end
    return button
end

function SMBManager.smbErrorBadgePosition()
    local badge = SMBManager.smbErrorBadge
    if not badge then
        return
    end
    local anchor = smbErrorBadgeAnchor()
    if anchor then
        local edge = anchor.x + anchor.width
        local gap = getCore():getScreenWidth() - edge
        badge:setHeight(anchor.height)
        badge:setWidth(anchor.height)
        badge:setX(edge + math.max(SMB_MANAGER_ERROR_BADGE_MARGIN,
            math.floor((gap - anchor.height) / 2)))
        badge:setY(anchor.y)
        return
    end
    badge:setHeight(SMB_MANAGER_ERROR_BADGE_SIZE)
    badge:setWidth(SMB_MANAGER_ERROR_BADGE_SIZE)
    badge:setX(getCore():getScreenWidth() - badge.width
        - SMB_MANAGER_ERROR_BADGE_MARGIN)
    badge:setY(getCore():getScreenHeight() - SMB_MANAGER_ERROR_BADGE_LIFT)
end

function SMBManager.smbErrorBadgeTooltip()
    local badge = SMBManager.smbErrorBadge
    if not badge then
        return
    end
    local failure = SMBManager.smbDiagnosticsFailure or SMBManager.smbErrorLoadError
    if failure then
        badge:setTooltip(smbErrorLabel("ErrorsTitle") .. ": "
            .. smbErrorLabel("ErrorLoadFailed") .. " ("
            .. tostring(failure) .. ")")
        return
    end
    if SMBManager.smbDiagnosticsPending then
        badge:setTooltip(smbErrorLabel("ErrorLoading"))
        return
    end
    local counts = SMBManager.smbErrorCounts or {}
    local lines = {smbErrorLabel("ErrorsTitle"),
        getText("UI_SMB_Manager_ErrorTipNeeds", tostring(counts.needs or 0)),
        getText("UI_SMB_Manager_ErrorTipIdentified", tostring(counts.mods or 0)),
        getText("UI_SMB_Manager_ErrorTipEngine", tostring(counts.game or 0)),
        getText("UI_SMB_Manager_ErrorTipHarmless",
            tostring(counts.harmless or 0))}
    badge:setTooltip(table.concat(lines, "\n"))
end

function SMBManager.smbErrorReportHint()
    local anchor = type(MainScreen) == "table" and MainScreen.instance
        and MainScreen.instance.reportBug
    if not anchor or type(anchor.setTooltip) ~= "function" then
        return
    end
    local active = 0
    if type(SMBManager.smbDiagnosticsActiveIds) == "function" then
        local reached, ids = pcall(SMBManager.smbDiagnosticsActiveIds)
        active = reached and ids and #ids or 0
    end
    if active > 0 then
        anchor:setTooltip(getText("UI_SMB_Manager_ReportBugModded",
            tostring(active)))
    else
        anchor:setTooltip(smbErrorLabel("ReportBugVanilla"))
    end
end

function SMBManager.smbErrorBadgeEnsure()
    if SMBManager.smbErrorBadge then
        SMBManager.smbErrorBadge:removeFromUIManager()
        SMBManager.smbErrorBadge:addToUIManager()
        SMBManager.smbErrorBadge:setVisible(true)
        SMBManager.smbErrorBadgePosition()
        SMBManager.smbErrorBadgeTone()
        SMBManager.smbErrorBadgeTooltip()
        SMBManager.smbErrorReportHint()
        return
    end
    local badge = ISButton:new(0, 0, SMB_MANAGER_ERROR_BADGE_SIZE,
        SMB_MANAGER_ERROR_BADGE_SIZE, "", SMBManager,
        SMBManager.smbErrorBadgeClick)
    badge:initialise()
    badge:instantiate()
    badge:setImage(getTexture(SMB_MANAGER_ERROR_ICON))
    badge.forcedWidthImage = SMB_MANAGER_ERROR_BADGE_SIZE - 8
    badge.forcedHeightImage = SMB_MANAGER_ERROR_BADGE_SIZE - 8
    badge.backgroundColor = {r = 0, g = 0, b = 0, a = 0.35}
    badge.prerender = SMBManager.smbErrorBadgePrerender
    badge.render = SMBManager.smbErrorBadgeRender
    badge:setAlwaysOnTop(true)
    badge:addToUIManager()
    SMBManager.smbErrorBadge = badge
    SMBManager.smbErrorBadgePosition()
    SMBManager.smbErrorBadgeTone()
    SMBManager.smbErrorBadgeTooltip()
    SMBManager.smbErrorReportHint()
end

local function smbErrorOnMainMenuEnter()
    SMBManager.smbErrorInMenu = true
    SMBManager.smbErrorBadgeEnsure()
end

local function smbErrorOnGameStart()
    SMBManager.smbErrorInMenu = false
    SMBManager.smbErrorBadgeEnsure()
end

local function smbErrorOnCreatePlayer()
    SMBManager.smbErrorInMenu = false
    SMBManager.smbErrorBadgeEnsure()
end

local function smbErrorOnResolutionChange()
    SMBManager.smbErrorBadgePosition()
    local panel = SMBManager.smbErrorWindow
    if panel and type(panel.smbResize) == "function" then
        panel:smbResize()
    end
end

if SMB_ERROR_VANILLA_BOTTOM_PANEL then
    function MainScreen:setBottomPanelVisible(visible)
        SMB_ERROR_VANILLA_BOTTOM_PANEL(self, visible)
        if not SMBManager.smbErrorBadge then
            return
        end
        if SMBManager.smbErrorInMenu then
            SMBManager.smbErrorBadge:setVisible(visible)
        end
        if visible then
            SMBManager.smbErrorBadgePosition()
        end
    end
end

Events.OnMainMenuEnter.Add(smbErrorOnMainMenuEnter)
Events.OnGameStart.Add(smbErrorOnGameStart)
Events.OnCreatePlayer.Add(smbErrorOnCreatePlayer)
Events.OnResolutionChange.Add(smbErrorOnResolutionChange)
