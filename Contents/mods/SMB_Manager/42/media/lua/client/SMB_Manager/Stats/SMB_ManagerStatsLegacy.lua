--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

if type(isServer) == "function" and isServer() then
    return
end
require "SMB_Manager/SMB_ManagerStorage"

SMBManager = SMBManager or {} -- Shared client namespace for the Manager.
SMBManager.Stats = SMBManager.Stats or {} -- Statistics product surface.

local SMB_LEGACY_SCHEMA = 1 -- Version of the anonymous import contract.
local SMB_LEGACY_HEADER = "forename,surname,zkills,dailykills,averagekills,dayssurvived,date" -- Recognized character-bound export header.
local SMB_LEGACY_BYTES = 131072 -- Maximum bytes read from one candidate.
local SMB_LEGACY_LINES = 2048 -- Maximum lines read from one candidate.
local SMB_LEGACY_ID_LENGTH = 160 -- Maximum safe filename identity length.
local SMB_LEGACY_WEAPONS = 512 -- Maximum imported weapon entries.
local SMB_LEGACY_ATTEMPTED = {} -- Character identities already inspected this Lua session.
local SMB_LEGACY_PENDING = {} -- Valid candidates waiting for a record commit.
SMBManager.Stats.smbResetHooks = SMBManager.Stats.smbResetHooks or {}

local function smbLegacyInteger(value)
    local number = tonumber(value)
    if not number or number ~= number or number < 0
            or number ~= math.floor(number) then
        return nil
    end
    return number
end

local function smbLegacyText(value)
    return '"' .. string.gsub(tostring(value or ""), '[\\"]', "\\%0") .. '"'
end

local function smbLegacyHash(value)
    local hash = 7
    local text = tostring(value or "")
    for index = 1, #text do
        hash = (hash * 131 + string.byte(text, index)) % 2147483647
    end
    return string.format("%08x", math.floor(hash))
end

function SMBManager.Stats.smbLegacyFingerprints(identity, snapshot)
    local id = tostring(identity or "")
    return {
        link = "legacy-v" .. tostring(SMB_LEGACY_SCHEMA) .. "-"
            .. smbLegacyHash(id),
        snapshot = "legacy-v" .. tostring(SMB_LEGACY_SCHEMA) .. "-"
            .. smbLegacyHash(id .. "\n" .. tostring(snapshot or ""))
    }
end

local function smbLegacyLeap(year)
    return year % 400 == 0 or (year % 4 == 0 and year % 100 ~= 0)
end

local function smbLegacyMonthDays(year, month)
    if month == 2 then
        return smbLegacyLeap(year) and 29 or 28
    end
    if month == 4 or month == 6 or month == 9 or month == 11 then
        return 30
    end
    return 31
end

local function smbLegacyDateParts(calendar)
    local year, month, day = string.match(tostring(calendar or ""),
        "^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
    year, month, day = tonumber(year), tonumber(month), tonumber(day)
    if not year or not month or not day or month < 1 or month > 12
            or day < 1 or day > smbLegacyMonthDays(year, month) then
        return nil
    end
    return year, month, day
end

local function smbLegacyDateShift(calendar, delta)
    local year, month, day = smbLegacyDateParts(calendar)
    delta = tonumber(delta)
    if not year or not delta or delta ~= math.floor(delta)
            or math.abs(delta) > 50000 then
        return nil
    end
    while delta > 0 do
        day = day + 1
        if day > smbLegacyMonthDays(year, month) then
            day = 1
            month = month + 1
            if month > 12 then
                month = 1
                year = year + 1
            end
        end
        delta = delta - 1
    end
    while delta < 0 do
        day = day - 1
        if day < 1 then
            month = month - 1
            if month < 1 then
                month = 12
                year = year - 1
            end
            day = smbLegacyMonthDays(year, month)
        end
        delta = delta + 1
    end
    return string.format("%04d-%02d-%02d", year, month, day)
end

local function smbLegacyName(value)
    return string.lower(string.gsub(tostring(value or ""), "%s", ""))
end

local function smbLegacyCsv(line)
    local a, b, c, d, e, f, g = string.match(tostring(line or ""),
        "^([^,]*),([^,]*),([^,]*),([^,]*),([^,]*),([^,]*),([^,]*)$")
    if not a then
        return nil
    end
    return {a, b, c, d, e, f, g}
end

local function smbLegacyDaySort(a, b)
    return a.day < b.day
end

local function smbLegacyRows(text, context)
    if type(text) ~= "string" or #text == 0 or #text > SMB_LEGACY_BYTES
            or type(context) ~= "table" then
        return nil, "source_size_invalid"
    end
    local lines = {}
    local normalized = string.gsub(text, "\r", "")
    normalized = string.gsub(normalized, "^\239\187\191", "")
    for line in string.gmatch(normalized .. "\n", "([^\n]*)\n") do
        if #line > 1024 then
            return nil, "line_size_invalid"
        end
        if line ~= "" then
            lines[#lines + 1] = line
            if #lines > SMB_LEGACY_LINES then
                return nil, "line_count_invalid"
            end
        end
    end
    if lines[1] ~= SMB_LEGACY_HEADER then
        return nil, "schema_unknown"
    end
    local currentKills = smbLegacyInteger(context.kills)
    local currentDay = smbLegacyInteger(context.survivalDay)
    if not currentKills or not currentDay
            or not smbLegacyDateParts(context.calendar) then
        return nil, "context_invalid"
    end
    local expectedFirst = smbLegacyName(context.forename)
    local expectedLast = smbLegacyName(context.surname)
    local named = false
    local byDay = {}
    for index = 2, #lines do
        local columns = smbLegacyCsv(lines[index])
        if not columns then
            return nil, "row_invalid"
        end
        local first = smbLegacyName(columns[1])
        local last = smbLegacyName(columns[2])
        if first ~= "" or last ~= "" then
            named = true
            if first ~= expectedFirst or last ~= expectedLast then
                return nil, "identity_mismatch"
            end
        end
        local kills = smbLegacyInteger(columns[3])
        local daily = smbLegacyInteger(columns[4])
        local day = smbLegacyInteger(columns[6])
        if not kills or not daily or not day then
            return nil, "row_number_invalid"
        end
        if kills > currentKills then
            return nil, "kills_exceed_vanilla"
        end
        if daily > kills then
            return nil, "daily_exceeds_total"
        end
        if day > currentDay then
            return nil, "day_exceeds_vanilla"
        end
        local previous = byDay[day]
        if not previous then
            byDay[day] = {day = day, kills = kills, daily = daily}
        else
            previous.kills = math.max(previous.kills, kills)
            previous.daily = math.max(previous.daily, daily)
        end
    end
    if not named and context.linked ~= true then
        return nil, "identity_missing"
    end
    local ordered = {}
    for _, row in pairs(byDay) do
        ordered[#ordered + 1] = row
    end
    table.sort(ordered, smbLegacyDaySort)
    if #ordered == 0 then
        return nil, "history_empty"
    end
    local previousKills = nil
    local best = 0
    local maxKills = 0
    local days = {}
    for _, row in ipairs(ordered) do
        if previousKills and row.kills < previousKills then
            return nil, "kills_not_monotonic"
        end
        previousKills = row.kills
        maxKills = math.max(maxKills, row.kills)
        if row.day > 0 then
            local completedDay = row.day - 1
            local calendar = smbLegacyDateShift(context.calendar,
                completedDay - currentDay)
            if not calendar then
                return nil, "calendar_invalid"
            end
            days[#days + 1] = {
                calendar = calendar,
                survivalDay = completedDay,
                kills = row.daily,
                cumulativeKills = row.kills
            }
            best = math.max(best, row.daily)
        end
    end
    return {
        days = days,
        bestDay = best,
        maxKills = maxKills,
        firstCalendar = days[1] and days[1].calendar or nil,
        lastCalendar = days[#days] and days[#days].calendar or nil
    }
end

function SMBManager.Stats.smbLegacyParseText(text, context)
    return smbLegacyRows(text, context)
end

function SMBManager.Stats.smbLegacyNormalizeWeaponKind(value)
    local kind = tostring(value or "")
    if kind == "__UNARMED__" or kind == "Base.BareHands"
            or kind == "BareHands" then
        return "FIST"
    end
    if kind == "__VEHICLE__" then
        return "VEHICLE"
    end
    kind = string.match(kind, "%.([^%.]+)$") or kind
    kind = string.gsub(kind, "[^%w_%-]", "")
    if kind == "" then
        return nil
    end
    return string.sub(kind, 1, 96)
end

local function smbLegacySafeIdentity(value)
    if type(value) ~= "string" or #value < 1 or #value > SMB_LEGACY_ID_LENGTH
            or string.find(value, "..", 1, true)
            or string.find(value, "/", 1, true)
            or string.find(value, "\\", 1, true) then
        return nil
    end
    for index = 1, #value do
        local byte = string.byte(value, index)
        if byte < 32 or byte == 34 or byte == 42 or byte == 58
                or byte == 60 or byte == 62 or byte == 63 or byte == 124 then
            return nil
        end
    end
    return value
end

local function smbLegacyCollectStrings(value, depth, output, seen)
    if type(value) ~= "table" or depth > 2 or seen[value] then
        return
    end
    seen[value] = true
    local count = 0
    for _, child in pairs(value) do
        count = count + 1
        if count > 512 then
            return
        end
        if type(child) == "string" then
            local safe = smbLegacySafeIdentity(child)
            if safe then
                output[safe] = true
            end
        elseif type(child) == "table" then
            smbLegacyCollectStrings(child, depth + 1, output, seen)
        end
    end
end

local function smbLegacyRead(path)
    if not SMBManagerStorage.smbAvailable() then
        return nil
    end
    local opened, reader = pcall(SMBManagerStorage.smbReader, path)
    if not opened or not reader then
        return nil
    end
    local lines = {}
    local bytes = 0
    local valid = true
    for _ = 1, SMB_LEGACY_LINES + 1 do
        local read, line = pcall(reader.readLine, reader)
        if not read then
            valid = false
            break
        end
        if line == nil then
            break
        end
        line = tostring(line)
        bytes = bytes + #line + 1
        if bytes > SMB_LEGACY_BYTES or #lines >= SMB_LEGACY_LINES then
            valid = false
            break
        end
        lines[#lines + 1] = line
    end
    pcall(reader.close, reader)
    if not valid or #lines == 0 then
        return nil
    end
    return table.concat(lines, "\n")
end

local function smbLegacyDescriptor(player)
    if not player or type(player.getDescriptor) ~= "function" then
        return "", ""
    end
    local reached, descriptor = pcall(player.getDescriptor, player)
    if not reached or not descriptor then
        return "", ""
    end
    local first, last = "", ""
    if type(descriptor.getForename) == "function" then
        local ok, value = pcall(descriptor.getForename, descriptor)
        first = ok and tostring(value or "") or ""
    end
    if type(descriptor.getSurname) == "function" then
        local ok, value = pcall(descriptor.getSurname, descriptor)
        last = ok and tostring(value or "") or ""
    end
    return first, last
end

local function smbLegacyCombatTables(value, depth, output, seen)
    if type(value) ~= "table" or depth > 2 or seen[value] then
        return
    end
    seen[value] = true
    if type(value.weapons) == "table" and type(value.categories) == "table" then
        output[#output + 1] = value
    end
    local count = 0
    for _, child in pairs(value) do
        count = count + 1
        if count > 512 then
            return
        end
        if type(child) == "table" then
            smbLegacyCombatTables(child, depth + 1, output, seen)
        end
    end
end

local function smbLegacyNumericMap(value)
    if type(value) ~= "table" then
        return {}, 0, false
    end
    local output = {}
    local total = 0
    local count = 0
    for key, raw in pairs(value) do
        count = count + 1
        if count > SMB_LEGACY_WEAPONS then
            return {}, 0, false
        end
        local number = smbLegacyInteger(raw)
        local kind = SMBManager.Stats.smbLegacyNormalizeWeaponKind(key)
        if not number or not kind then
            return {}, 0, false
        end
        output[kind] = math.max(output[kind] or 0, number)
    end
    for _, number in pairs(output) do
        total = total + number
    end
    return output, total, true
end

local function smbLegacyScalarMetrics(modData, candidate)
    local distance = nil
    local realSeconds = nil
    local count = 0
    for key, raw in pairs(modData or {}) do
        count = count + 1
        if count > 1024 then
            break
        end
        if type(raw) == "number" and raw == raw and raw >= 0 then
            local normalized = string.lower(string.gsub(tostring(key),
                "[^%a]", ""))
            if string.match(normalized, "distancetracker$")
                    or string.match(normalized, "distancemax$") then
                if raw <= 1000000000 then
                    distance = math.max(distance or 0, raw)
                end
            elseif string.match(normalized, "gametimeseconds$") then
                if raw <= 3155760000 then
                    realSeconds = math.max(realSeconds or 0, raw)
                end
            end
        end
    end
    candidate.distanceTotal = distance and math.floor(distance) or nil
    candidate.realSeconds = realSeconds and math.floor(realSeconds) or nil
end

local function smbLegacyCombat(modData, candidate, currentKills)
    local matches = {}
    smbLegacyCombatTables(modData, 0, matches, {})
    if #matches ~= 1 then
        return
    end
    local source = matches[1]
    local weapons, total, valid = smbLegacyNumericMap(source.weapons)
    if not valid or total > currentKills then
        return
    end
    local vehicle = smbLegacyInteger(source.vehicleKills)
    if vehicle then
        weapons.VEHICLE = math.max(weapons.VEHICLE or 0, vehicle)
    end
    local verifiedTotal = 0
    for _, number in pairs(weapons) do
        verifiedTotal = verifiedTotal + number
    end
    if verifiedTotal > currentKills then
        return
    end
    candidate.weapons = {}
    candidate.weaponKills = verifiedTotal
    candidate.weaponKinds = 0
    for kind, kills in pairs(weapons) do
        if kills > 0 then
            candidate.weapons[kind] = {kills = kills, hits = 0}
            candidate.weaponKinds = candidate.weaponKinds + 1
        end
    end
    local broken, brokenTotal, brokenValid = smbLegacyNumericMap(
        source.brokenWeapons)
    candidate.brokenWeapons = brokenValid and broken or {}
    candidate.brokenWeaponsTotal = smbLegacyInteger(
        source.brokenWeaponsTotal) or (brokenValid and brokenTotal or 0)
    local categories, categoryTotal, categoryValid = smbLegacyNumericMap(
        source.categories)
    candidate.categories = categoryValid and categories or {}
    candidate.categoryKills = categoryValid and categoryTotal or 0
    candidate.vehicleKills = vehicle or (weapons.VEHICLE or 0)
end

local function smbLegacyCandidate(player, context)
    if not player or type(player.getModData) ~= "function"
            or type(context) ~= "table" then
        return nil, "player_unavailable"
    end
    local reached, modData = pcall(player.getModData, player)
    if not reached or type(modData) ~= "table" then
        return nil, "moddata_unavailable"
    end
    local ids = {}
    smbLegacyCollectStrings(modData, 0, ids, {})
    local ordered = {}
    for identity in pairs(ids) do
        ordered[#ordered + 1] = identity
    end
    table.sort(ordered)
    local first, last = smbLegacyDescriptor(player)
    local matches = {}
    for _, identity in ipairs(ordered) do
        local text = smbLegacyRead("stats/" .. identity .. ".txt")
        if text then
            local parsed = smbLegacyRows(text, {
                forename = first,
                surname = last,
                kills = context.kills,
                survivalDay = context.survivalDay,
                calendar = context.calendar,
                linked = true
            })
            if parsed then
                local fingerprints = SMBManager.Stats.smbLegacyFingerprints(
                    identity, text)
                parsed.link = fingerprints.link
                parsed.snapshot = fingerprints.snapshot
                parsed.sourceIdentity = identity
                parsed.raw = text
                matches[#matches + 1] = parsed
            end
        end
    end
    if #matches == 0 then
        return nil, "source_not_found"
    end
    if #matches > 1 then
        return nil, "source_ambiguous"
    end
    local candidate = matches[1]
    smbLegacyCombat(modData, candidate, context.kills)
    smbLegacyScalarMetrics(modData, candidate)
    candidate.raw = nil
    candidate.sourceIdentity = nil
    return candidate
end

local function smbLegacyDayJson(day)
    return '{"calendar":' .. smbLegacyText(day.calendar)
        .. ',"survivalDay":' .. tostring(math.floor(day.survivalDay))
        .. ',"clock":"","kills":' .. tostring(math.floor(day.kills))
        .. ',"metres":null,"vehicleMetres":null,"realSeconds":null'
        .. ',"xpByPerk":{},"levelUps":[],"actions":{}}'
end

function SMBManager.Stats.smbLegacyEncodedDays(candidate)
    local encoded = {}
    for _, day in ipairs(candidate and candidate.days or {}) do
        encoded[#encoded + 1] = smbLegacyDayJson(day)
    end
    return encoded
end

function SMBManager.Stats.smbLegacyReceipt(candidate, calendar)
    if type(candidate) ~= "table" or type(candidate.link) ~= "string"
            or type(candidate.snapshot) ~= "string" then
        return nil
    end
    return '{"schemaVersion":' .. tostring(SMB_LEGACY_SCHEMA)
        .. ',"link":' .. smbLegacyText(candidate.link)
        .. ',"snapshot":' .. smbLegacyText(candidate.snapshot)
        .. ',"importedAtCalendar":' .. smbLegacyText(calendar)
        .. ',"days":' .. tostring(#(candidate.days or {}))
        .. ',"weaponKinds":' .. tostring(candidate.weaponKinds or 0)
        .. ',"weaponKills":' .. tostring(candidate.weaponKills or 0)
        .. ',"weaponHitsComplete":false'
        .. ',"distanceTotal":' .. tostring(candidate.distanceTotal or 0)
        .. ',"realSeconds":' .. tostring(candidate.realSeconds or 0)
        .. ',"vehicleKills":' .. tostring(candidate.vehicleKills or 0)
        .. ',"brokenWeapons":' .. tostring(candidate.brokenWeaponsTotal or 0)
        .. '}'
end

function SMBManager.Stats.smbLegacyTry(player, context)
    local character = context and context.character
    if type(character) ~= "string" or character == "" then
        return nil, "character_unavailable"
    end
    local state = SMB_LEGACY_ATTEMPTED[character]
    if state == "done" then
        return SMB_LEGACY_PENDING[character], "already_attempted"
    end
    if type(SMBManager.Stats.smbRecordLegacyReceipt) == "function"
            and SMBManager.Stats.smbRecordLegacyReceipt() then
        SMB_LEGACY_ATTEMPTED[character] = "done"
        return nil, "already_imported"
    end
    local attempts = tonumber(state) or 0
    if attempts >= 3 then
        SMB_LEGACY_ATTEMPTED[character] = "done"
        return nil, "source_not_found"
    end
    SMB_LEGACY_ATTEMPTED[character] = attempts + 1
    local candidate, reason = smbLegacyCandidate(player, context)
    if not candidate then
        if reason ~= "source_not_found" and reason ~= "moddata_unavailable"
                and reason ~= "player_unavailable" then
            SMB_LEGACY_ATTEMPTED[character] = "done"
        end
        return nil, reason
    end
    SMB_LEGACY_PENDING[character] = candidate
    SMB_LEGACY_ATTEMPTED[character] = "done"
    return candidate, "ready"
end

function SMBManager.Stats.smbLegacyPending(character)
    if type(character) == "string" then
        return SMB_LEGACY_PENDING[character]
    end
    for _, candidate in pairs(SMB_LEGACY_PENDING) do
        return candidate
    end
    return nil
end

function SMBManager.Stats.smbLegacyMarkCommitted(character, link)
    local candidate = type(character) == "string"
        and SMB_LEGACY_PENDING[character] or nil
    if candidate and candidate.link == link then
        SMB_LEGACY_PENDING[character] = nil
        return true
    end
    return false
end

local function smbLegacyReset()
    SMB_LEGACY_PENDING = {}
end

table.insert(SMBManager.Stats.smbResetHooks, smbLegacyReset)
