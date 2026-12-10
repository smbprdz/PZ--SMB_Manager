--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

require "SMB_Manager/Stats/SMB_ManagerStatsHistory"
require "SMB_Manager/Stats/SMB_ManagerStatsLegacy"

SMBManager = SMBManager or {} -- Shared client namespace for the ModSelector extension.
SMBManager.Stats = SMBManager.Stats or {} -- Telemetry surface of the clock display.

local SMB_REC_SCHEMA = 2 -- Schema version written into every record.
local SMB_REC_DAYS = 366 -- Closed day buckets kept, then the oldest leaves.
local SMB_REC_HISTORY_VERSION = 1 -- Lifetime daily history shard contract.
local SMB_REC_WEAPONS = 256 -- Weapon keys kept, then the rest aggregate into OTHER.
local SMB_REC_STORED = nil -- Last state read from disk, which is the authority.
local SMB_REC_SEALED = false -- Commits refused because the disk state is unknown.
local SMB_REC_READ = false -- Whether the stored record was already looked for.
local SMB_REC_LEGACY_PENDING = nil -- Valid anonymous import waiting for commit.
local SMB_REC_ZERO = {
    metres = 0, vehicleMetres = 0, realSeconds = 0,
    killsBestDay = 0, kills = 0, survivalHours = 0
}

local function smbRecText(value)
    return '"' .. string.gsub(tostring(value), '[\\"]', "\\%0") .. '"'
end

local function smbRecInt(value)
    return string.format("%d", math.floor(tonumber(value) or 0))
end

local function smbRecNumericEntries(text)
    local out = {}
    for pair in string.gmatch(text or "", '"[^"]+"%s*:%s*%-?%d+') do
        local name = string.match(pair, '^"([^"]+)"')
        local value = tonumber(string.match(pair, ':%s*(%-?%d+)'))
        if name and value then
            out[name] = value
        end
    end
    return out
end

local function smbRecNumber(json, path, fallback)
    local found = string.match(json,
        '"' .. path .. '"%s*:%s*{[^}]-"value"%s*:%s*(-?%d+)')
    return tonumber(found) or fallback
end

local function smbRecMetric(json, path)
    local found = string.match(json,
        '"' .. path .. '"%s*:%s*{[^}]-"value"%s*:%s*(-?%d+)')
    return {value = tonumber(found), available = found ~= nil}
end

local function smbRecSince(json, path)
    return string.match(json or "", '"' .. path
        .. '"%s*:%s*{.-"since"%s*:%s*({.-})')
end

local function smbRecXpEntrySort(a, b)
    if a.xp ~= b.xp then
        return a.xp > b.xp
    end
    return a.perk < b.perk
end

local function smbRecEmpty()
    local out = {weapons = {}, days = {}, sinceMetres = nil,
        sinceVehicle = nil, sinceReal = nil, sinceBest = nil,
        vanillaKills = nil, attributedKills = nil, unattributedKills = nil,
        reconciliation = nil, legacyRaw = nil, legacyLink = nil}
    for campo, valor in pairs(SMB_REC_ZERO) do
        out[campo] = valor
    end
    return out
end

local function smbRecWeapons(json)
    local out = {}
    local block = string.match(json, '"weapons"%s*:%s*(%[.-%])')
    if not block then
        return out
    end

    for row in string.gmatch(block, "{[^{}]-}") do
        local kind = string.match(row, '"kind":"([^"]+)"')
        local kills = tonumber(string.match(row,
            '"kills"%s*:%s*(%-?%d+)'))
        local hits = tonumber(string.match(row,
            '"hits"%s*:%s*(%-?%d+)'))
        if kind then
            out[kind] = {kills = kills or 0, hits = hits or 0}
        end
    end
    return out
end

local function smbRecCombatNumber(json, name)
    return tonumber(string.match(json or "", '"' .. name
        .. '"%s*:%s*(%d+)'))
end

local function smbRecWeaponKills(weapons)
    local total = 0
    for _, row in pairs(weapons or {}) do
        total = total + math.max(0, math.floor(tonumber(row.kills) or 0))
    end
    return total
end

local function smbRecDaysFromJson(json)
    local days = {}
    local lista = string.match(json or "", '"recentDays"%s*:%s*(%[.*%])%s*}%s*$')
    if not lista then
        return days
    end
    for bloco in string.gmatch(lista, "{.-}}") do
        days[#days + 1] = bloco
    end
    if #days == 0 then
        for bloco in string.gmatch(lista, "{[^{}]-}") do
            days[#days + 1] = bloco
        end
    end
    return days
end

local function smbRecLoad()
    local key = SMBManager.Stats.smbRecordKey()
    if not key or type(SMBManager.smbRuntimeInvoke) ~= "function" then
        return nil
    end
    local ok, json = SMBManager.smbRuntimeInvoke("smbManagerStatsRead", key)
    if not ok then
        SMB_REC_SEALED = true
        return nil
    end
    if type(json) ~= "string" or json == "" then
        local legacy = type(SMBManager.Stats.smbRecordLegacyKey) == "function"
            and SMBManager.Stats.smbRecordLegacyKey() or nil
        if legacy and legacy ~= key then
            ok, json = SMBManager.smbRuntimeInvoke("smbManagerStatsRead",
                legacy)
            if not ok then
                SMB_REC_SEALED = true
                return nil
            end
        end
        if type(json) ~= "string" or json == "" then
            return smbRecEmpty()
        end
    end

    local days = smbRecDaysFromJson(json)
    local aberto = string.match(json, '"currentDay"%s*:%s*({.*})%s*,%s*"recentDays"')
    local lido = smbRecEmpty()
    lido.weapons = smbRecWeapons(json)
    lido.days = days
    lido.openDay = aberto
    local legacyRaw = string.match(json,
        '"legacyImport"%s*:%s*({[^{}]*})')
    return {
        metres = smbRecNumber(json, "metres", 0),
        vehicleMetres = smbRecNumber(json, "vehicleMetres", 0),
        realSeconds = smbRecNumber(json, "realSeconds", 0),
        killsBestDay = smbRecNumber(json, "killsBestDay", 0),
        kills = smbRecNumber(json, "kills", 0),
        survivalHours = smbRecNumber(json, "survivalHours", 0),
        weapons = smbRecWeapons(json),
        vanillaKills = smbRecCombatNumber(json, "vanillaKills"),
        attributedKills = smbRecCombatNumber(json, "attributedKills"),
        unattributedKills = smbRecCombatNumber(json, "unattributedKills"),
        reconciliation = string.match(json,
            '"reconciliation"%s*:%s*"([^"]*)"'),
        days = days,
        openDay = aberto,

        labelCharacter = string.match(json,
            '"label"%s*:%s*{%s*"character"%s*:%s*"([^"]*)"') or "",
        labelWorld = string.match(json,
            '"label"%s*:%s*{[^}]-"world"%s*:%s*"([^"]*)"') or "",
        openCalendar = aberto and string.match(aberto, '"calendar":"([%d%-]+)"') or nil,
        openKills = aberto and tonumber(string.match(aberto, '"kills":(%d+)')) or 0,
        openMetres = aberto and tonumber(string.match(aberto, '"metres":(%d+)')) or 0,
        openVehicle = aberto and tonumber(string.match(aberto, '"vehicleMetres":(%d+)')) or 0,
        openReal = aberto and tonumber(string.match(aberto, '"realSeconds":(%d+)')) or 0,
        openXp = aberto and string.match(aberto, '"xpByPerk"%s*:%s*({.-})') or nil,
        openLevels = aberto and string.match(aberto, '"levelUps"%s*:%s*(%[.-%])') or nil,
        openActions = aberto and string.match(aberto, '"actions"%s*:%s*({.-})') or nil,

        skillsXp = string.match(json, '"skillsXp"%s*:%s*({.-})'),
        skills = string.match(json, '"skills"%s*:%s*({.-})'),
        sinceMetres = smbRecSince(json, "metres"),
        sinceVehicle = smbRecSince(json, "vehicleMetres"),
        sinceReal = smbRecSince(json, "realSeconds"),
        sinceBest = smbRecSince(json, "killsBestDay"),
        world = string.match(json, '"world"%s*:%s*({.-})'),
        body = string.match(json, '"body"%s*:%s*({.-})'),
        vehicle = string.match(json, '"vehicle"%s*:%s*({.-})'),
        death = string.match(json, '"death"%s*:%s*({.-})'),
        historyYears = string.match(json,
            '"historyYears"%s*:%s*(%[.-%])') or "[]",
        historyMigrated = string.find(json,
            '"historyMigrated"%s*:%s*true') ~= nil,
        meterRaw = string.match(json, '"meter"%s*:%s*"([%w_=|]*)"'),
        legacyRaw = legacyRaw,
        legacyLink = legacyRaw and string.match(legacyRaw,
            '"link"%s*:%s*"([^"]+)"') or nil
    }
end

function SMBManager.Stats.smbRecordResume()
    if SMB_REC_READ then
        return SMB_REC_STORED
    end
    local lido = smbRecLoad()
    if lido == nil then

        return nil
    end
    SMB_REC_READ = true
    SMB_REC_STORED = lido

    if type(SMBManager.Stats.smbSkillSeed) == "function" then
        local base = smbRecNumericEntries(lido.skillsXp)
        SMBManager.Stats.smbSkillSeed(base)
    end
    return SMB_REC_STORED
end

function SMBManager.Stats.smbRecordLegacyReceipt()
    local stored = SMBManager.Stats.smbRecordResume()
    return stored and stored.legacyLink or nil
end

function SMBManager.Stats.smbRecordApplyLegacy(candidate)
    if type(candidate) ~= "table" or type(candidate.link) ~= "string"
            or candidate.link == "" or type(candidate.snapshot) ~= "string"
            or candidate.snapshot == "" then
        return false
    end
    local stored = SMBManager.Stats.smbRecordResume()
    if not stored or stored.legacyLink or SMB_REC_LEGACY_PENDING then
        return false
    end
    SMB_REC_LEGACY_PENDING = candidate
    return true
end

function SMBManager.Stats.smbRecordTotals(delta)
    local stored = SMBManager.Stats.smbRecordResume()
    if not stored then
        return nil
    end
    local weapons = {}
    for kind, row in pairs(stored.weapons) do
        weapons[kind] = {kills = row.kills, hits = row.hits}
    end
    for kind, row in pairs(delta.weapons or {}) do
        local into = weapons[kind] or {kills = 0, hits = 0}
        into.kills = into.kills + (row.kills or 0)
        into.hits = into.hits + (row.hits or 0)
        weapons[kind] = into
    end
    for kind, row in pairs(SMB_REC_LEGACY_PENDING
            and SMB_REC_LEGACY_PENDING.weapons or {}) do
        local into = weapons[kind] or {kills = 0, hits = 0}
        into.kills = math.max(into.kills, tonumber(row.kills) or 0)
        weapons[kind] = into
    end
    local vanillaKills = math.max(stored.vanillaKills or stored.kills or 0,
        delta.kills or 0)
    local weaponData = false
    for _ in pairs(weapons) do
        weaponData = true
        break
    end
    local attributedBefore = smbRecWeaponKills(weapons)
    local attributedKills = attributedBefore
    local unattributedKills = 0
    local reconciliation = weaponData and "exact" or "unavailable"
    if weaponData and attributedKills < vanillaKills then
        local other = weapons.OTHER or {kills = 0, hits = 0}
        other.kills = other.kills + vanillaKills - attributedKills
        weapons.OTHER = other
        unattributedKills = other.kills
        attributedKills = vanillaKills
        reconciliation = "other_bucket"
    elseif weaponData and attributedKills > vanillaKills then
        reconciliation = "weapon_evidence"
    elseif weaponData and weapons.OTHER then
        unattributedKills = weapons.OTHER.kills
    end
    local realSeconds = stored.realSeconds + (delta.realSeconds or 0)
    if SMB_REC_LEGACY_PENDING and SMB_REC_LEGACY_PENDING.realSeconds then
        realSeconds = math.max(realSeconds,
            SMB_REC_LEGACY_PENDING.realSeconds)
    end
    return {
        metres = stored.metres + (delta.metres or 0),
        vehicleMetres = stored.vehicleMetres + (delta.vehicleMetres or 0),
        realSeconds = realSeconds,
        killsBestDay = math.max(stored.killsBestDay,
            delta.killsBestDay or 0,
            SMB_REC_LEGACY_PENDING and SMB_REC_LEGACY_PENDING.bestDay or 0),
        kills = math.max(vanillaKills, attributedKills),
        vanillaKills = vanillaKills,
        attributedKills = weaponData and attributedKills or nil,
        unattributedKills = weaponData and unattributedKills or nil,
        reconciliation = reconciliation,
        survivalHours = math.max(stored.survivalHours, delta.survivalHours or 0),
        weapons = weapons
    }
end

function SMBManager.Stats.smbRecordDayKeys(survivalDay)
    local reached, time = pcall(getGameTime)
    if not reached or not time then
        return nil
    end
    return {
        calendar = string.format("%04d-%02d-%02d", time:getYear(),
            time:getMonth() + 1, time:getDay() + 1),
        survivalDay = survivalDay,
        clock = string.format("%02d:%02d", time:getHour(), time:getMinutes())
    }
end

local function smbRecDayIdentity(raw)
    local calendar = string.match(raw or "",
        '"calendar"%s*:%s*"(%d%d%d%d%-%d%d%-%d%d)"')
    local survival = string.match(raw or "",
        '"survivalDay"%s*:%s*(%-?%d+)')
    return calendar and survival and calendar .. "|" .. survival or nil
end

local function smbRecDayList(stored, fechado, imported)
    local days = {}
    local seen = {}
    local function smbRecAddDay(raw, replace)
        local identity = smbRecDayIdentity(raw)
        if not identity then
            return
        end
        if seen[identity] and not replace then
            return
        end
        if seen[identity] and replace then
            days[seen[identity]] = raw
            return
        end
        days[#days + 1] = raw
        seen[identity] = #days
    end
    for _, bloco in ipairs(imported or {}) do
        smbRecAddDay(bloco, false)
    end
    for _, bloco in ipairs(stored.days) do
        smbRecAddDay(bloco, true)
    end
    if fechado then
        smbRecAddDay(fechado, true)
    end
    while #days > SMB_REC_DAYS do
        table.remove(days, 1)
    end
    return "[" .. table.concat(days, ",") .. "]", days
end

local function smbRecXpBlock(stored, delta)
    local somado = smbRecNumericEntries(stored)
    for nome, ganho in pairs(delta or {}) do
        somado[nome] = (somado[nome] or 0) + math.floor(ganho)
    end
    local partes = {}
    for nome, ganho in pairs(somado) do
        if ganho > 0 then
            partes[#partes + 1] = smbRecText(nome) .. ":" .. smbRecInt(ganho)
        end
    end
    return "{" .. table.concat(partes, ",") .. "}"
end

local function smbRecCountBlock(stored, delta)
    local somado = smbRecNumericEntries(stored)
    for nome, quantas in pairs(delta or {}) do
        somado[nome] = (somado[nome] or 0) + math.floor(quantas)
    end
    local partes = {}
    for nome, quantas in pairs(somado) do
        if quantas > 0 then
            partes[#partes + 1] = smbRecText(nome) .. ":" .. smbRecInt(quantas)
        end
    end
    return "{" .. table.concat(partes, ",") .. "}"
end

local function smbRecLevelBlock(stored, delta)
    local partes = {}
    for bloco in string.gmatch(stored or "", "{[^{}]-}") do
        partes[#partes + 1] = bloco
    end
    for _, sub in ipairs(delta or {}) do
        if #partes < 32 then
            partes[#partes + 1] = '{"perk":' .. smbRecText(sub.perk)
                .. ',"de":' .. smbRecInt(sub["de"])
                .. ',"para":' .. smbRecInt(sub["para"]) .. "}"
        end
    end
    return "[" .. table.concat(partes, ",") .. "]"
end

local function smbRecFoto(guardada, nova)
    if type(nova) == "table" then
        for _ in pairs(nova) do
            return smbRecCountBlock(nil, nova)
        end
    end
    return guardada or "{}"
end

local function smbRecFotoXp(guardada, foto, ganho)
    if type(foto) == "table" then
        for _ in pairs(foto) do
            return smbRecCountBlock(nil, foto)
        end
    end
    if type(ganho) == "table" then
        for _ in pairs(ganho) do
            return smbRecXpBlock(guardada, ganho)
        end
    end
    return guardada or "{}"
end

local function smbRecDayBucket(keys, kills, metres, xp, levels, acoes, carro, tempo)
    return '{"calendar":' .. smbRecText(keys.calendar)
        .. ',"survivalDay":' .. smbRecInt(keys.survivalDay)
        .. ',"clock":' .. smbRecText(keys.clock or "")
        .. ',"kills":' .. smbRecInt(kills)
        .. ',"metres":' .. smbRecInt(metres)
        .. ',"vehicleMetres":' .. smbRecInt(carro)
        .. ',"realSeconds":' .. smbRecInt(tempo)
        .. ',"xpByPerk":' .. xp
        .. ',"levelUps":' .. levels
        .. ',"actions":' .. acoes .. "}"
end

local function smbRecHistoryKey(character, branch, calendar, survivalDay)
    local ano = string.match(calendar or "", "^(%d%d%d%d)")
    local dia = string.match(calendar or "", "^(%d%d%d%d%-%d%d%-%d%d)$")
    local sobrevivencia = tonumber(survivalDay)
    if not ano or not dia or type(character) ~= "string"
            or character == "" or not sobrevivencia or sobrevivencia < 0 then
        return nil, nil
    end
    local prefix = branch and "history/" .. branch .. "/" .. character
        or "history/" .. character
    return prefix .. "/" .. ano .. "/" .. dia
        .. "-d" .. tostring(math.floor(sobrevivencia)), ano
end

local function smbRecHistoryYears(stored, days)
    local anos = {}
    for ano in string.gmatch(stored or "[]", "%d%d%d%d") do
        anos[ano] = true
    end
    for _, dia in ipairs(days or {}) do
        local ano = string.match(dia, '"calendar":"(%d%d%d%d)%-%d%d%-%d%d"')
        if ano then
            anos[ano] = true
        end
    end
    local ordenados = {}
    for ano in pairs(anos) do
        ordenados[#ordenados + 1] = ano
    end
    table.sort(ordenados)
    local linhas = {}
    for _, ano in ipairs(ordenados) do
        linhas[#linhas + 1] = smbRecText(ano)
    end
    return "[" .. table.concat(linhas, ",") .. "]"
end

local function smbRecHistoryFlush(character, world, branch, days)
    if #days == 0 then
        return true
    end
    if type(SMBManager.smbRuntimeInvoke) ~= "function" then
        return false
    end
    for _, dia in ipairs(days) do
        local calendario = string.match(dia,
            '"calendar":"(%d%d%d%d%-%d%d%-%d%d)"')
        local sobrevivencia = tonumber(string.match(dia,
            '"survivalDay":(%-?%d+)'))
        local chave = smbRecHistoryKey(character, branch, calendario,
            sobrevivencia)
        if not chave then
            return false
        end
        local json = '{"schemaVersion":' .. tostring(SMB_REC_HISTORY_VERSION)
            .. ',"characterId":' .. smbRecText(character)
            .. ',"worldId":' .. smbRecText(world)
            .. (branch and ',"branchId":' .. smbRecText(branch) or "")
            .. ',"day":' .. dia .. "}"
        local ok = SMBManager.smbRuntimeInvoke("smbManagerStatsWrite",
            chave, json)
        if not ok then
            return false
        end
    end
    return true
end

local function smbRecLegacyHistoryFlush(character, world, branch, days)
    if #days == 0 then
        return true, {}
    end
    if type(SMBManager.smbRuntimeInvoke) ~= "function" then
        return false, {}
    end
    local written = {}
    for _, day in ipairs(days) do
        local calendar = string.match(day,
            '"calendar":"(%d%d%d%d%-%d%d%-%d%d)"')
        local survival = tonumber(string.match(day,
            '"survivalDay":(%-?%d+)'))
        local key = smbRecHistoryKey(character, branch, calendar, survival)
        if not key then
            return false, written
        end
        local read, current = SMBManager.smbRuntimeInvoke(
            "smbManagerStatsRead", key)
        if not read then
            return false, written
        end
        if type(current) ~= "string" or current == "" then
            local json = '{"schemaVersion":'
                .. tostring(SMB_REC_HISTORY_VERSION)
                .. ',"characterId":' .. smbRecText(character)
                .. ',"worldId":' .. smbRecText(world)
                .. (branch and ',"branchId":' .. smbRecText(branch) or "")
                .. ',"day":' .. day .. "}"
            local ok = SMBManager.smbRuntimeInvoke("smbManagerStatsWrite",
                key, json)
            if not ok then
                return false, written
            end
            written[#written + 1] = day
        end
    end
    return true, written
end

local function smbRecWeaponList(weapons)
    local out = {}
    local count = 0
    local rest = {kills = 0, hits = 0}
    for kind, row in pairs(weapons) do
        if count < SMB_REC_WEAPONS then
            out[#out + 1] = '{"kind":' .. smbRecText(kind)
                .. ',"kills":' .. smbRecInt(row.kills)
                .. ',"hits":' .. smbRecInt(row.hits) .. "}"
            count = count + 1
        else
            rest.kills = rest.kills + row.kills
            rest.hits = rest.hits + row.hits
        end
    end
    if rest.kills > 0 or rest.hits > 0 then
        out[#out + 1] = '{"kind":"OTHER","kills":' .. smbRecInt(rest.kills)
            .. ',"hits":' .. smbRecInt(rest.hits) .. "}"
    end
    return "[" .. table.concat(out, ",") .. "]"
end

local function smbRecOpenDay(stored, keys, delta)
    local mesmoDia = stored.openCalendar == keys.calendar
    local fechado = nil
    local kills, metres, xp, levels, acoes, carro, tempo
    if mesmoDia then
        kills, metres = stored.openKills, stored.openMetres
        xp, levels, acoes = stored.openXp, stored.openLevels, stored.openActions
        carro, tempo = stored.openVehicle, stored.openReal
    else
        if stored.openDay and stored.openCalendar then
            fechado = stored.openDay
        end
        kills, metres, carro, tempo = 0, 0, 0, 0
    end
    local aberto = smbRecDayBucket(keys,
        kills + (delta.killsDay or 0),
        metres + (delta.metres or 0),
        smbRecXpBlock(xp, delta.xpByPerk),
        smbRecLevelBlock(levels, delta.levelUps),
        smbRecCountBlock(acoes, delta.actions),
        carro + (delta.vehicleMetres or 0),
        tempo + (delta.realSeconds or 0))
    return aberto, fechado
end

function SMBManager.Stats.smbRecordCommit(delta, keys, world, character)
    if SMB_REC_SEALED or not delta or not keys or not world or not character then
        return false
    end

    SMB_REC_READ = false
    local stored = SMBManager.Stats.smbRecordResume()
    if not stored then
        return false
    end
    local total = SMBManager.Stats.smbRecordTotals(delta)
    if not total then
        return false
    end
    if stored.legacyLink then
        SMB_REC_LEGACY_PENDING = nil
    elseif not SMB_REC_LEGACY_PENDING
            and type(SMBManager.Stats.smbLegacyPending) == "function" then
        SMB_REC_LEGACY_PENDING = SMBManager.Stats.smbLegacyPending(character)
        total = SMBManager.Stats.smbRecordTotals(delta)
        if not total then
            return false
        end
    end
    local branch = nil
    if type(SMBManager.Stats.smbIdentityCurrent) == "function" then
        local _, _, currentBranch = SMBManager.Stats.smbIdentityCurrent()
        branch = currentBranch
    end

    local sinceDefault = stored.sinceMetres or stored.sinceVehicle
        or stored.sinceReal or stored.sinceBest
        or ('{"calendar":' .. smbRecText(keys.calendar) .. ',"survivalDay":'
            .. smbRecInt(keys.survivalDay) .. "}")
    local sinceMetres = stored.sinceMetres or sinceDefault
    local sinceVehicle = stored.sinceVehicle or sinceDefault
    local sinceReal = stored.sinceReal or sinceDefault
    local sinceBest = stored.sinceBest or sinceDefault
    if SMB_REC_LEGACY_PENDING and SMB_REC_LEGACY_PENDING.firstCalendar then
        local importedSince = '{"calendar":'
            .. smbRecText(SMB_REC_LEGACY_PENDING.firstCalendar)
            .. ',"survivalDay":0}'
        if SMB_REC_LEGACY_PENDING.realSeconds
                and SMB_REC_LEGACY_PENDING.realSeconds > 0
                and not stored.sinceReal then
            sinceReal = importedSince
        end
        if SMB_REC_LEGACY_PENDING.bestDay
                and SMB_REC_LEGACY_PENDING.bestDay > 0
                and not stored.sinceBest then
            sinceBest = importedSince
        end
    end

    local killsBaseline = stored.kills or 0
    if SMB_REC_LEGACY_PENDING and not stored.sinceMetres
            and not stored.sinceVehicle and not stored.sinceReal
            and not stored.sinceBest
            and not stored.openDay and #(stored.days or {}) == 0 then
        killsBaseline = total.kills or killsBaseline
    end
    delta.killsDay = math.max(0, (total.kills or 0) - killsBaseline)
    local abertoAgora, fechado = smbRecOpenDay(stored, keys, delta)

    local imported = {}
    if SMB_REC_LEGACY_PENDING
            and type(SMBManager.Stats.smbLegacyEncodedDays) == "function" then
        imported = SMBManager.Stats.smbLegacyEncodedDays(
            SMB_REC_LEGACY_PENDING)
    end
    local importedOk, importedWritten = smbRecLegacyHistoryFlush(character,
        world, branch, imported)
    if not importedOk then
        return false
    end
    if #importedWritten > 0
            and not SMBManager.Stats.smbHistoryMergeDays(character, world,
                branch, importedWritten) then
        return false
    end

    local historico = {}
    if not stored.historyMigrated then
        for _, dia in ipairs(stored.days or {}) do
            historico[#historico + 1] = dia
        end
    end
    if fechado then
        historico[#historico + 1] = fechado
    end
    if not smbRecHistoryFlush(character, world, branch, historico) then
        return false
    end
    if not SMBManager.Stats.smbHistoryMergeDays(character, world, branch,
            historico) then
        return false
    end
    local historyInput = {}
    for _, day in ipairs(imported) do
        historyInput[#historyInput + 1] = day
    end
    for _, day in ipairs(historico) do
        historyInput[#historyInput + 1] = day
    end
    local historyYears = smbRecHistoryYears(stored.historyYears, historyInput)
    local recentJson, recentDays = smbRecDayList(stored, fechado, imported)

    local idadeMundo = delta.worldAgeDays
    if idadeMundo == nil and stored.world then
        idadeMundo = tonumber(string.match(stored.world,
            '"worldAgeDays"%s*:%s*(%-?%d+)'))
    end
    local explorado = "null"
    if delta.explored and delta.explored.units then
        explorado = '{"exploredUnits":' .. smbRecInt(delta.explored.units)
            .. ',"totalUnits":' .. smbRecInt(delta.explored.total)
            .. ',"squareMetresPerUnit":1024'
            .. (idadeMundo and ',"worldAgeDays":' .. smbRecInt(idadeMundo)
                or "") .. "}"
    elseif idadeMundo ~= nil then
        explorado = '{"worldAgeDays":' .. smbRecInt(idadeMundo) .. "}"
    elseif stored.world then
        explorado = stored.world
    end

    local corpo = "null"
    if delta.body then
        corpo = delta.body
    elseif stored.body then
        corpo = stored.body
    end

    local veiculo = "null"
    if delta.vehicleSeated ~= nil then
        veiculo = '{"seated":' .. (delta.vehicleSeated and "true" or "false")
            .. "}"
    elseif stored.vehicle then
        veiculo = stored.vehicle
    end

    local function smbRecMeasured(value, unit, since)
        return '{"value":' .. smbRecInt(value) .. ',"unit":' .. smbRecText(unit)
            .. ',"since":' .. since .. "}"
    end
    local function smbRecVanilla(value, unit)
        return '{"value":' .. smbRecInt(value) .. ',"unit":' .. smbRecText(unit)
            .. "}"
    end

    local rotuloVida, rotuloMundo = "", ""
    if type(SMBManager.Stats.smbIdentityLabels) == "function" then
        rotuloVida, rotuloMundo = SMBManager.Stats.smbIdentityLabels()
    end
    local gravadoVida = SMB_REC_STORED and SMB_REC_STORED.labelCharacter or ""
    local gravadoMundo = SMB_REC_STORED and SMB_REC_STORED.labelWorld or ""
    if rotuloVida == "" then
        rotuloVida = gravadoVida
    end
    if rotuloMundo == "" then
        rotuloMundo = gravadoMundo
    end

    local legacy = stored.legacyRaw or "null"
    if SMB_REC_LEGACY_PENDING
            and type(SMBManager.Stats.smbLegacyReceipt) == "function" then
        legacy = SMBManager.Stats.smbLegacyReceipt(SMB_REC_LEGACY_PENDING,
            keys.calendar) or "null"
    end

    local meterText = type(delta.meter) == "string" and delta.meter
        or stored.meterRaw
    local combat = '{"weapons":' .. smbRecWeaponList(total.weapons)
        .. ',"vanillaKills":' .. smbRecInt(total.vanillaKills)
        .. ',"attributedKills":' .. smbRecInt(total.attributedKills)
        .. ',"unattributedKills":' .. smbRecInt(total.unattributedKills)
        .. ',"reconciliation":' .. smbRecText(total.reconciliation or "unavailable")
        .. "}"
    local json = '{"schemaVersion":' .. smbRecInt(SMB_REC_SCHEMA)
        .. ',"identity":{"characterId":' .. smbRecText(character)
        .. ',"worldId":' .. smbRecText(world)
        .. (branch and ',"branchId":' .. smbRecText(branch) or "")
        .. ',"gameBuild":"42.20.4"'
        .. ',"createdAtCalendar":' .. smbRecText(keys.calendar)
        .. ',"createdAtSurvivalDay":' .. smbRecInt(keys.survivalDay) .. "}"

        .. ',"label":{"character":' .. smbRecText(rotuloVida)
        .. ',"world":' .. smbRecText(rotuloMundo) .. "}"
        .. ',"lifetime":{"kills":' .. smbRecVanilla(total.kills, "zumbi")
        .. ',"survivalHours":' .. smbRecVanilla(total.survivalHours, "hora")
        .. ',"metres":' .. smbRecMeasured(total.metres, "metro", sinceMetres)
        .. ',"vehicleMetres":' .. smbRecMeasured(total.vehicleMetres, "metro",
            sinceVehicle)
        .. ',"realSeconds":' .. smbRecMeasured(total.realSeconds, "segundo real",
            sinceReal) .. "}"
        .. ',"records":{"killsBestDay":'
        .. smbRecMeasured(total.killsBestDay, "zumbi", sinceBest) .. "}"
        .. ',"combat":' .. combat

        .. ',"skills":' .. smbRecFoto(stored.skills, delta.skills)
        .. ',"skillsXp":' .. smbRecFotoXp(stored.skillsXp,
            delta.skillsXp, delta.xpByPerk)
        .. ',"world":' .. explorado
        .. ',"body":' .. corpo
        .. ',"vehicle":' .. veiculo
        .. ',"death":' .. (delta.death or stored.death or "null")
        .. ',"legacyImport":' .. legacy
        .. (meterText and ',"meter":' .. smbRecText(meterText) or "")
        .. ',"currentDay":' .. abertoAgora
        .. ',"recentDays":' .. recentJson
        .. ',"historyVersion":' .. tostring(SMB_REC_HISTORY_VERSION)
        .. ',"historyMigrated":true'
        .. ',"historyYears":' .. historyYears .. "}"

    local ok = SMBManager.smbRuntimeInvoke("smbManagerStatsWrite",
        SMBManager.Stats.smbRecordKey(), json)
    if ok then

        local committedLink = SMB_REC_LEGACY_PENDING
            and SMB_REC_LEGACY_PENDING.link or stored.legacyLink
        total.days = recentDays
        total.sinceMetres = sinceMetres
        total.sinceVehicle = sinceVehicle
        total.sinceReal = sinceReal
        total.sinceBest = sinceBest
        total.legacyRaw = legacy ~= "null" and legacy or nil
        total.legacyLink = committedLink
        total.meterRaw = meterText
        SMB_REC_STORED = total
        SMB_REC_READ = true
        if SMB_REC_LEGACY_PENDING
                and type(SMBManager.Stats.smbLegacyMarkCommitted) == "function" then
            SMBManager.Stats.smbLegacyMarkCommitted(character,
                SMB_REC_LEGACY_PENDING.link)
        end
        SMB_REC_LEGACY_PENDING = nil
        if type(SMBManager.Stats.smbDeltaClear) == "function" then
            SMBManager.Stats.smbDeltaClear()
        end
    end
    return ok
end

function SMBManager.Stats.smbRecordList(prefixo)
    if type(SMBManager.smbRuntimeInvoke) ~= "function" then
        return {}
    end
    local ok, texto = SMBManager.smbRuntimeInvoke("smbManagerStatsList",
        prefixo or "")
    if not ok or type(texto) ~= "string" or texto == "" then
        return {}
    end
    local chaves = {}
    local branched = {}
    for chave in string.gmatch(texto, "[^\n]+") do
        local raiz, mundo, personagem = string.match(chave,
            "^([^/]+)/([^/]+)/branches/[^/]+/characters/([^/]+)$")
        if raiz and mundo and personagem then
            branched[raiz .. "/" .. mundo .. "/characters/" .. personagem] = true
        end
    end
    for chave in string.gmatch(texto, "[^\n]+") do

        if string.find(chave, "/characters/", 1, true)
                and (string.find(chave, "/branches/", 1, true)
                    or not branched[chave]) then
            chaves[#chaves + 1] = chave
        end
    end
    return chaves
end

function SMBManager.Stats.smbHistoryYears(chave)
    if type(SMBManager.smbRuntimeInvoke) ~= "function" then
        return {}
    end
    local ok, json = SMBManager.smbRuntimeInvoke("smbManagerStatsRead", chave)
    if not ok or type(json) ~= "string" then
        return {}
    end
    local bloco = string.match(json, '"historyYears"%s*:%s*(%[.-%])')
        or "[]"
    local anos = {}
    for ano in string.gmatch(bloco, '"(%d%d%d%d)"') do
        anos[#anos + 1] = ano
    end
    table.sort(anos)
    return anos
end

function SMBManager.Stats.smbHistoryList(characterId, ano, branchId)
    if type(SMBManager.smbRuntimeInvoke) ~= "function"
            or type(characterId) ~= "string" or type(ano) ~= "string" then
        return {}, false
    end
    local prefix = branchId and "history/" .. branchId .. "/" .. characterId
        .. "/" .. ano .. "/" or "history/" .. characterId .. "/" .. ano .. "/"
    local ok, texto = SMBManager.smbRuntimeInvoke("smbManagerStatsList",
        prefix)
    if ok and branchId and (not texto or texto == "") then
        ok, texto = SMBManager.smbRuntimeInvoke("smbManagerStatsList",
            "history/" .. characterId .. "/" .. ano .. "/")
    end
    if not ok or type(texto) ~= "string" then
        return {}, false
    end
    local chaves = {}
    for chave in string.gmatch(texto, "[^\n]+") do
        chaves[#chaves + 1] = chave
    end
    table.sort(chaves)
    return chaves, true
end

function SMBManager.Stats.smbHistoryRead(chave)
    if type(SMBManager.smbRuntimeInvoke) ~= "function" then
        return nil
    end
    local ok, json = SMBManager.smbRuntimeInvoke("smbManagerStatsRead", chave)
    return ok and type(json) == "string" and json or nil
end

function SMBManager.Stats.smbSessionList(characterId, branchId)
    if type(SMBManager.smbRuntimeInvoke) ~= "function"
            or type(characterId) ~= "string" then
        return {}, false
    end
    local prefix = branchId and "sessions/" .. branchId .. "/" .. characterId
        .. "/" or "sessions/" .. characterId .. "/"
    local ok, texto = SMBManager.smbRuntimeInvoke("smbManagerStatsList",
        prefix)
    if ok and branchId and (not texto or texto == "") then
        ok, texto = SMBManager.smbRuntimeInvoke("smbManagerStatsList",
            "sessions/" .. characterId .. "/")
    end
    if not ok or type(texto) ~= "string" then
        return {}, false
    end
    local chaves = {}
    for chave in string.gmatch(texto, "[^\n]+") do
        chaves[#chaves + 1] = chave
    end
    table.sort(chaves)
    return chaves, true
end

function SMBManager.Stats.smbSessionRead(chave)
    return SMBManager.Stats.smbHistoryRead(chave)
end

function SMBManager.Stats.smbHistoryMigrateAll()
    if type(SMBManager.smbRuntimeInvoke) ~= "function" then
        return false, 0
    end
    local listed, bruto = SMBManager.smbRuntimeInvoke("smbManagerStatsList", "")
    if not listed or type(bruto) ~= "string" then
        return false, 0
    end
    local chaves = {}
    local branched = {}
    for chave in string.gmatch(bruto, "[^\n]+") do
        local raiz, mundo, personagem = string.match(chave,
            "^([^/]+)/([^/]+)/branches/[^/]+/characters/([^/]+)$")
        if raiz and mundo and personagem then
            branched[raiz .. "/" .. mundo .. "/characters/" .. personagem] = true
        end
    end
    for chave in string.gmatch(bruto, "[^\n]+") do
        if string.find(chave, "/characters/", 1, true)
                and (string.find(chave, "/branches/", 1, true)
                    or not branched[chave]) then
            chaves[#chaves + 1] = chave
        end
    end
    if #chaves == 0 then
        return true, 0
    end
    local migradas = 0
    for _, chave in ipairs(chaves) do
        local ok, json = SMBManager.smbRuntimeInvoke("smbManagerStatsRead",
            chave)
        if not ok or type(json) ~= "string" or json == "" then
            return false, migradas
        end
        if not string.find(json, '"historyMigrated"%s*:%s*true') then
            local personagem = string.match(json,
                '"characterId"%s*:%s*"([%w%-]+)"')
            local mundo = string.match(json,
                '"worldId"%s*:%s*"([%w%-]+)"')
            local branch = string.match(json,
                '"branchId"%s*:%s*"([%w%-]+)"')
            local dias = smbRecDaysFromJson(json)
            if not personagem or not mundo
                    or not smbRecHistoryFlush(personagem, mundo, branch, dias) then
                return false, migradas
            end
            local anos = smbRecHistoryYears(
                string.match(json, '"historyYears"%s*:%s*(%[.-%])') or "[]",
                dias)
            local corpo = string.match(json, "^(.-)}%s*$")
            if not corpo then
                return false, migradas
            end
            local atualizado = corpo
                .. ',"historyVersion":' .. tostring(SMB_REC_HISTORY_VERSION)
                .. ',"historyMigrated":true,"historyYears":' .. anos .. "}"
            local gravou = SMBManager.smbRuntimeInvoke("smbManagerStatsWrite",
                chave, atualizado)
            if not gravou then
                return false, migradas
            end
            migradas = migradas + 1
        end
    end
    return true, migradas
end

function SMBManager.Stats.smbRecordSummary(chave)
    if type(SMBManager.smbRuntimeInvoke) ~= "function" then
        return nil
    end
    local ok, json = SMBManager.smbRuntimeInvoke("smbManagerStatsRead", chave)
    if not ok or type(json) ~= "string" or json == "" then
        return nil
    end
    local kills = smbRecMetric(json, "kills")
    local survivalHours = smbRecMetric(json, "survivalHours")
    local metres = smbRecMetric(json, "metres")
    local realSeconds = smbRecMetric(json, "realSeconds")
    local live = nil
    if type(SMBManager.Stats.smbRecordKey) == "function"
            and type(SMBManager.Stats.smbRecordLiveSnapshot) == "function"
            and SMBManager.Stats.smbRecordKey() == chave then
        live = SMBManager.Stats.smbRecordLiveSnapshot()
    end
    return {
        key = chave,
        raiz = string.match(chave, "^([^/]+)") or "",
        characterId = string.match(json, '"characterId"%s*:%s*"([%w%-]+)"'),
        branchId = string.match(json, '"branchId"%s*:%s*"([%w%-]+)"'),
        nome = string.match(json,
            '"label"%s*:%s*{%s*"character"%s*:%s*"([^"]*)"') or "",
        mundo = string.match(json,
            '"label"%s*:%s*{[^}]-"world"%s*:%s*"([^"]*)"') or "",
        criadoEm = string.match(json, '"createdAtCalendar"%s*:%s*"([%d%-]+)"'),
        kills = kills.value or 0,
        horas = survivalHours.value or 0,
        metros = metres.value or 0,
        realSeconds = realSeconds.value or 0,
        metrics = {
            kills = kills,
            survivalHours = survivalHours,
            metres = metres,
            realSeconds = realSeconds
        },
        snapshotState = live and live.state or "persisted",
        live = live
    }
end

function SMBManager.Stats.smbRecordRead(chave)
    if type(SMBManager.smbRuntimeInvoke) ~= "function" then
        return nil
    end
    local ok, json = SMBManager.smbRuntimeInvoke("smbManagerStatsRead", chave)
    return ok and type(json) == "string" and json or nil
end

function SMBManager.Stats.smbRecordOpenReal()
    if not SMB_REC_STORED then
        return 0
    end
    return SMB_REC_STORED.realSeconds or 0
end

function SMBManager.Stats.smbRecordStored()
    local stored = SMBManager.Stats.smbRecordResume()
    if not stored then
        return nil
    end
    return {
        metres = stored.metres or 0,
        vehicleMetres = stored.vehicleMetres or 0,
        realSeconds = stored.realSeconds or 0,
        killsBestDay = stored.killsBestDay or 0,
        kills = stored.kills or 0,
        meterRaw = stored.meterRaw
    }
end

function SMBManager.Stats.smbRecordToday()
    return SMB_REC_STORED and SMB_REC_STORED.openCalendar or ""
end

function SMBManager.Stats.smbRecordOpenXp(perk)
    if type(perk) ~= "string" or not SMB_REC_STORED then
        return 0
    end
    local bloco = SMB_REC_STORED.openXp
    if type(bloco) ~= "string" then
        return 0
    end
    for nome, ganho in pairs(smbRecNumericEntries(bloco)) do
        if nome == perk then
            return ganho
        end
    end
    return 0
end

function SMBManager.Stats.smbRecordDayXp(delta)
    local somado = SMB_REC_STORED
        and smbRecNumericEntries(SMB_REC_STORED.openXp) or {}
    for nome, ganho in pairs(delta or {}) do
        somado[nome] = (somado[nome] or 0) + math.floor(ganho)
    end
    local lista = {}
    for nome, valor in pairs(somado) do
        if valor > 0 then
            lista[#lista + 1] = {perk = nome, xp = valor}
        end
    end
    table.sort(lista, smbRecXpEntrySort)
    return lista
end

function SMBManager.Stats.smbRecordTopXp()
    if not SMB_REC_STORED or type(SMB_REC_STORED.openXp) ~= "string" then
        return nil, 0
    end
    local melhor, maior = nil, 0
    for nome, valor in pairs(smbRecNumericEntries(SMB_REC_STORED.openXp)) do
        if valor > maior then
            melhor, maior = nome, valor
        end
    end
    return melhor, maior
end

function SMBManager.Stats.smbRecordForget()
    SMB_REC_STORED = nil
    SMB_REC_SEALED = false
    SMB_REC_READ = false
    SMB_REC_LEGACY_PENDING = nil
end
