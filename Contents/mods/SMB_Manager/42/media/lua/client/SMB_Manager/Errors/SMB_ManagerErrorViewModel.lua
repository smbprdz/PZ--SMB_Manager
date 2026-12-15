--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

SMBManager = SMBManager or {} -- Shared client namespace for the ModSelector extension.
SMBManager.ErrorView = SMBManager.ErrorView or {} -- Pure incident-list projection.
SMBManager.ErrorView.CATALOGUE = {["engine.font-page"] = "FontPage", ["container.sanitised"] = "Container", ["media.optional-probe"] = "Probe", ["engine.fallback"] = "Fallback", ["engine.mannequin-zone"] = "Mannequin", ["engine.duplicate-room-meta"] = "DuplicateRoom", ["engine.thump-sound"] = "ThumpSound", ["engine.tile-property-alias"] = "TileProperty"} -- Harmless game lines, keyed by signature.

SMBManager.ErrorView.SIGNATURES = {["lua.call-nil"] = "CallNil", ["lua.call-non-function"] = "CallNonFunction", ["lua.index-non-table"] = "Index", ["lua.concat"] = "Concat", ["mod.tiledef-range"] = "TileDef", ["translation.format"] = "Translation"} -- Plain-language suffix per Lua or mod signature.

function SMBManager.ErrorView.smbNormalize(rows)
    local normalized = {}
    if type(rows) ~= "table" then
        return normalized
    end
    local scalarFields = {"group", "origin", "detail", "workshop",
        "missing", "callers", "involved", "summary", "signature",
        "impact", "confidence", "action", "subsystem", "file", "line",
        "symbol", "ownerReason"}
    for _, row in ipairs(rows) do
        if type(row) == "table" and type(row.name) == "string"
                and row.name ~= "" and type(row.recovery) == "string"
                and row.recovery ~= "" then
            local copy = {name = row.name, recovery = row.recovery}
            for _, field in ipairs(scalarFields) do
                if type(row[field]) == "string" then
                    copy[field] = row[field]
                end
            end
            local times = math.floor(tonumber(row.times) or 1)
            copy.repeats = math.max(1, math.min(times, 1000000000))
            copy.times = tostring(copy.repeats)
            normalized[#normalized + 1] = copy
        end
    end
    return normalized
end

function SMBManager.ErrorView.smbGroup(rows)
    local grouped = {}
    local seen = {}
    for _, row in ipairs(SMBManager.ErrorView.smbNormalize(rows)) do
        local key = row.group
        if not key or key == "" then
            key = row.name
        end
        local first = seen[key]
        if first then
            first.repeats = first.repeats + row.repeats
            first.times = tostring(first.repeats)
            first.members[#first.members + 1] = row.name
        else
            row.members = {row.name}
            seen[key] = row
            grouped[#grouped + 1] = row
        end
    end
    return grouped
end

function SMBManager.ErrorView.smbCatalogueKey(row)
    if type(row) ~= "table" or type(row.signature) ~= "string" then
        return nil
    end
    return SMBManager.ErrorView.CATALOGUE[row.signature]
end

function SMBManager.ErrorView.smbNeedsYou(row)
    if type(row) ~= "table" then
        return false
    end
    if row.origin == "mod" or row.origin == "unknownmod" then
        return row.recovery ~= "repaired"
    end
    return row.origin == "engine" and row.recovery == "aborted"
        and SMBManager.ErrorView.smbCatalogueKey(row) == nil
end

function SMBManager.ErrorView.smbHarmless(row)
    return SMBManager.ErrorView.smbCatalogueKey(row) ~= nil
        and not SMBManager.ErrorView.smbNeedsYou(row)
end

function SMBManager.ErrorView.smbHarmlessGroups(rows)
    local merged = {}
    local seen = {}
    for _, row in ipairs(rows or {}) do
        if SMBManager.ErrorView.smbHarmless(row) then
            local first = seen[row.signature]
            if first then
                first.repeats = first.repeats + (row.repeats or 1)
                first.times = tostring(first.repeats)
                for _, member in ipairs(row.members or {row.name}) do
                    first.members[#first.members + 1] = member
                end
            else
                local copy = {}
                for key, value in pairs(row) do
                    copy[key] = value
                end
                copy.members = {}
                for _, member in ipairs(row.members or {row.name}) do
                    copy.members[#copy.members + 1] = member
                end
                seen[row.signature] = copy
                merged[#merged + 1] = copy
            end
        end
    end
    return merged
end

function SMBManager.ErrorView.smbCounts(rows)
    local counts = {needs = 0, mods = 0, game = 0, harmless = 0,
        listable = 0}
    for _, row in ipairs(rows or {}) do
        if not SMBManager.ErrorView.smbHarmless(row) then
            counts.listable = counts.listable + 1
        end
        if SMBManager.ErrorView.smbNeedsYou(row) then
            counts.needs = counts.needs + 1
            if row.origin == "engine" then
                counts.game = counts.game + 1
            else
                counts.mods = counts.mods + 1
            end
        end
    end
    counts.harmless = #SMBManager.ErrorView.smbHarmlessGroups(rows)
    return counts
end

function SMBManager.ErrorView.smbFilter(rows, filter)
    local result = {}
    filter = filter or "needs"
    for _, row in ipairs(rows or {}) do
        local matches = not SMBManager.ErrorView.smbHarmless(row)
            and (filter == "all"
            or (filter == "needs" and SMBManager.ErrorView.smbNeedsYou(row))
            or (filter == "mod" and (row.origin == "mod"
                or row.origin == "unknownmod"))
            or (filter == "engine" and row.origin == "engine")
            or (filter == "repeated" and (row.repeats or 1) > 1))
        if matches then
            result[#result + 1] = row
        end
    end
    return result
end

function SMBManager.ErrorView.smbStep(rows, index, delta)
    local total = #(rows or {})
    if total < 2 or not index then
        return nil
    end
    local target = index + delta
    if target < 1 then
        target = total
    elseif target > total then
        target = 1
    end
    return target
end

function SMBManager.ErrorView.smbShortFallback(text, limit)
    text = type(text) == "string" and text or ""
    limit = tonumber(limit) or 900
    text = string.gsub(text, "\r\n", "\n")
    if #text <= limit then
        return text
    end
    local cut = string.sub(text, 1, limit)
    if string.sub(text, limit + 1, limit + 1) == "\n" then
        return cut
    end
    for position = #cut, 2, -1 do
        if string.sub(cut, position, position) == "\n" then
            return string.sub(cut, 1, position - 1)
        end
    end
    return cut
end

local function smbViewLabel(suffix)
    return getText("UI_SMB_Manager_" .. suffix)
end

local function smbViewText(value)
    if type(value) == "string" then
        return value
    end
    if type(value) == "number" or type(value) == "boolean" then
        return tostring(value)
    end
    return ""
end

function SMBManager.ErrorView.smbPlainWords(summary, limit)
    local text = smbViewText(summary)
    text = string.gsub(text, "[\r\n\t]+", " ")
    text = string.gsub(text, "^%s*[%w%.%$_]+Exception:?%s*", "")
    text = string.gsub(text, "%s+", " ")
    text = string.match(text, "^%s*(.-)%s*$") or ""
    limit = tonumber(limit) or 60
    if #text > limit then
        local cut = string.sub(text, 1, limit - 3)
        local whole = string.match(cut, "^(.*%S)%s+%S*$")
        text = (whole or cut) .. "..."
    end
    return text
end

function SMBManager.ErrorView.smbSignatureSuffix(row)
    if type(row.missing) == "string" and row.missing ~= "" then
        return "Require"
    end
    return SMBManager.ErrorView.SIGNATURES[row.signature or ""] or "Unknown"
end

function SMBManager.ErrorView.smbStatusLabel(row)
    if SMBManager.ErrorView.smbNeedsYou(row) then
        return smbViewLabel("ErrorRowNeeds")
    end
    if row.recovery == "aborted" then
        return smbViewLabel("ErrorRecoveryAborted")
    end
    if row.recovery == "continued" then
        return smbViewLabel("ErrorRecoveryContinued")
    end
    if row.recovery == "repaired" then
        return smbViewLabel("ErrorRecoveryRepaired")
    end
    return smbViewLabel("ErrorRecoveryUnknown")
end

function SMBManager.ErrorView.smbRowTitle(row)
    local view = SMBManager.ErrorView
    local tally = ""
    if (row.repeats or 1) > 1 then
        tally = " " .. getText("UI_SMB_Manager_ErrorRowTimes",
            tostring(row.repeats))
    end
    local catalogue = view.smbCatalogueKey(row)
    if catalogue and view.smbHarmless(row) then
        return smbViewLabel("ErrorRow" .. catalogue) .. tally
    end
    local suffix = view.smbSignatureSuffix(row)
    if row.origin == "mod" and smbViewText(row.detail) ~= "" then
        local file = smbViewText(row.file)
        local line = math.floor(tonumber(row.line) or 0)
        if file ~= "" and line > 0 then
            return getText("UI_SMB_Manager_ErrorRowMod", row.detail, file,
                tostring(line)) .. tally
        end
        if file ~= "" then
            return getText("UI_SMB_Manager_ErrorRowModFile", row.detail,
                file) .. tally
        end
        return getText("UI_SMB_Manager_ErrorRowModBare", row.detail,
            smbViewLabel("ErrorTitle" .. suffix)) .. tally
    end
    if row.origin == "unknownmod" then
        return getText("UI_SMB_Manager_ErrorRowUnknownMod",
            smbViewLabel("ErrorTitle" .. suffix)) .. tally
    end
    local words = view.smbPlainWords(row.summary, 60)
    if words == "" then
        return smbViewLabel("ErrorRowGameBare") .. tally
    end
    return getText("UI_SMB_Manager_ErrorRowGame", words) .. tally
end

function SMBManager.ErrorView.smbClusters(rows)
    local view = SMBManager.ErrorView
    local clusters = {}
    local seen = {}
    local position = {}
    for index, row in ipairs(rows or {}) do
        position[row] = index
        local title = view.smbRowTitle(setmetatable({repeats = 1},
            {__index = row}))
        local key = view.smbStatusLabel(row) .. "\n" .. title
        local cluster = seen[key]
        if not cluster then
            cluster = {key = key, title = title, rows = {}, repeats = 0,
                needs = view.smbNeedsYou(row), order = index}
            seen[key] = cluster
            clusters[#clusters + 1] = cluster
        end
        cluster.rows[#cluster.rows + 1] = row
        cluster.repeats = cluster.repeats + (row.repeats or 1)
    end
    table.sort(clusters, function(left, right)
        if left.needs ~= right.needs then
            return left.needs
        end
        if left.repeats ~= right.repeats then
            return left.repeats > right.repeats
        end
        return left.order < right.order
    end)
    for _, cluster in ipairs(clusters) do
        table.sort(cluster.rows, function(left, right)
            local a, b = left.repeats or 1, right.repeats or 1
            if a ~= b then
                return a > b
            end
            return position[left] < position[right]
        end)
    end
    return clusters
end

function SMBManager.ErrorView.smbRowParts(row)
    local title = SMBManager.ErrorView.smbRowTitle(setmetatable({repeats = 1},
        {__index = row}))
    local separator = string.match(getText("UI_SMB_Manager_ErrorRowModBare",
        "\1", "\2"), "\1(.-)\2") or ""
    if separator == "" then
        return title, ""
    end
    local detail = smbViewText(row.detail)
    if row.origin == "mod" and detail ~= ""
            and string.sub(title, 1, #detail + #separator)
                == detail .. separator then
        return detail, string.sub(title, #detail + #separator + 1)
    end
    return title, ""
end

function SMBManager.ErrorView.smbCaseLabel(row)
    local missing = smbViewText(row.missing)
    if missing ~= "" then
        local caller = string.match(smbViewText(row.callers), "^%s*([^,]-)%s*,")
            or string.match(smbViewText(row.callers), "^%s*(.-)%s*$") or ""
        return missing, caller ~= ""
            and getText("UI_SMB_Manager_ErrorRequestedBy", caller) or ""
    end
    local words = SMBManager.ErrorView.smbPlainWords(row.summary, 60)
    if words == "" then
        return smbViewLabel("ErrorRowGameBare"), ""
    end
    return words, ""
end

local function smbViewModWhat(info, suffix)
    local file = smbViewText(info.file)
    local line = math.floor(tonumber(info.line) or 0)
    local base
    if file ~= "" and line > 0 then
        base = getText("UI_SMB_Manager_ErrorWhatMod", info.detail, file,
            tostring(line))
    elseif file ~= "" then
        base = getText("UI_SMB_Manager_ErrorWhatModFile", info.detail, file)
    else
        base = getText("UI_SMB_Manager_ErrorWhatModBare", info.detail)
    end
    return base .. " " .. smbViewLabel("ErrorWhat" .. suffix)
end

local function smbViewModAffect(info, repeats)
    if info.recovery == "repaired" then
        return smbViewLabel("ErrorAffectRepaired")
    end
    if repeats >= 5 then
        return smbViewLabel("ErrorAffectRepeated")
    end
    if info.recovery == "aborted" then
        return smbViewLabel("ErrorAffectAborted")
    end
    if info.recovery == "unknown" then
        return smbViewLabel("ErrorAffectUnknown")
    end
    return smbViewLabel("ErrorAffectContinued")
end

function SMBManager.ErrorView.smbSections(info, options)
    local view = SMBManager.ErrorView
    options = options or {}
    local suffix = view.smbSignatureSuffix(info)
    local catalogue = view.smbCatalogueKey(info)
    local repeats = tonumber(info.repeats) or tonumber(info.times) or 1
    local needs = view.smbNeedsYou(info)
    if catalogue and view.smbHarmless(info) then
        local affect = smbViewLabel("ErrorAffectHarmless")
        if catalogue == "DuplicateRoom" and info.impact == "medium" then
            affect = smbViewLabel("ErrorAffectDuplicateMap")
        end
        return smbViewLabel("ErrorWhat" .. catalogue), affect,
            smbViewLabel("ErrorDoHarmless")
    end
    if info.origin == "mod" and smbViewText(info.detail) ~= "" then
        local act = smbViewLabel("ErrorDoNothingYet")
        if needs then
            act = smbViewLabel("ErrorDoModStep1") .. "\n"
                .. smbViewLabel(options.simba and "ErrorDoModStep2Ticket"
                    or options.workshop and "ErrorDoModStep2"
                    or "ErrorDoModStep2Local") .. "\n"
                .. smbViewLabel("ErrorDoModStep3")
        end
        return smbViewModWhat(info, suffix), smbViewModAffect(info, repeats),
            act
    end
    if info.origin == "unknownmod" then
        local affect = smbViewLabel("ErrorAffectUnknownMod")
        local act = smbViewLabel("ErrorDoUnknownMod")
        if info.recovery == "repaired" then
            affect = smbViewLabel("ErrorAffectRepaired")
            act = smbViewLabel("ErrorDoNothingYet")
        end
        return smbViewLabel("ErrorWhatUnknownMod") .. " "
            .. smbViewLabel("ErrorWhat" .. suffix), affect, act
    end
    local words = view.smbPlainWords(info.summary, 120)
    local what = words == "" and smbViewLabel("ErrorWhatEngineBare")
        or getText("UI_SMB_Manager_ErrorWhatEngine", words)
    if not needs then
        return what, smbViewLabel("ErrorAffectEngineOk"),
            smbViewLabel("ErrorDoNothingYet")
    end
    local act = smbViewLabel("ErrorDoEngine")
    local involved = smbViewText(info.involved)
    if involved ~= "" then
        act = act .. "\n" .. getText("UI_SMB_Manager_ErrorDoInvolved",
            (string.gsub(involved, ",%s*", ", ")))
    end
    return what, smbViewLabel("ErrorAffectEngine"), act
end

function SMBManager.ErrorView.smbReportNames(row)
    local names = {}
    if type(row) ~= "table" then
        return names
    end
    if row.origin == "mod" and type(row.detail) == "string"
            and row.detail ~= "" then
        names[#names + 1] = row.detail
    end
    if type(row.involved) == "string" then
        for name in string.gmatch(row.involved, "[^,]+") do
            local trimmed = string.match(name, "^%s*(.-)%s*$")
            if trimmed ~= "" and #names < 8 then
                names[#names + 1] = trimmed
            end
        end
    end
    return names
end
