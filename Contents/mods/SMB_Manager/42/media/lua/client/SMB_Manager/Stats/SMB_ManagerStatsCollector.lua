--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

if type(isServer) == "function" and isServer() then
    return
end

require "SMB_Manager/Stats/SMB_ManagerStatsMeter"
require "SMB_Manager/Stats/SMB_ManagerStatsLegacy"

SMBManager = SMBManager or {} -- Shared client namespace for the ModSelector extension.
SMBManager.Stats = SMBManager.Stats or {} -- Telemetry surface of the clock display.

local SMB_STATS_METERS = {} -- Meter state per local player slot, slot 0 is the recorded one.
local SMB_STATS_BASE = {foot = 0, vehicle = 0, played = 0} -- Meter values already inside the stored record.
local SMB_STATS_METER_SEEDED = false -- Whether meter 0 already merged with the stored record.
local SMB_STATS_XP_LIST_MAX = 6 -- Perks named in the published xp list.
local SMB_STATS_LAST_BLOB = nil -- Last published reading, to skip identical publishes.
local SMB_STATS_UNARMED = "FIST" -- Weapon name published before any blow has landed.
local SMB_STATS_SEEN_ID = nil -- Character identity last seen, the only reset signal.
local SMB_STATS_VEHICLE_SEATED = nil -- Estado vanilla atual do assento.
local SMB_STATS_WORLD_AGE = nil -- Idade do mundo, separada da vida do personagem.
local SMB_STATS_DEATH = nil -- Contexto da morte do personagem, quando ocorreu.
local SMB_STATS_MORTO = false -- Se a morte deste personagem ja foi gravada.
local SMB_STATS_NUTRITION = nil -- Se a opcao de Sandbox esta ligada, lida uma vez.
local SMB_STATS_SEEDED = false -- Whether the stored record already seeded the counters.
local SMB_STATS_SESSION_ID = nil -- UUID-like session key generated once per Lua session.
local SMB_STATS_SESSION_CHARACTER = nil -- Character identity owning the session file.
local SMB_STATS_SESSION_WORLD = nil -- World identity owning the session file.
local SMB_STATS_SESSION_BRANCH = nil -- Save branch owning the session file.
local SMB_STATS_SESSION_START = nil -- Calendar of the first resolved sample.
local SMB_STATS_SESSION_LAST = nil -- Calendar of the last successful commit.
local SMB_STATS_SESSION_BASE_KILLS = nil -- Lifetime kills at session start.
local SMB_STATS_SESSION_REAL = 0 -- Committed real seconds in this session.
local SMB_STATS_SESSION_METRES = 0 -- Committed walking metres in this session.
local SMB_STATS_SESSION_VEHICLE = 0 -- Committed vehicle metres in this session.
local SMB_STATS_SESSION_KILLS = 0 -- Lifetime kills credited during this session.
local SMB_STATS_SESSION_DIRTY = false -- Session file still needs a successful write.
local SMB_STATS_SESSION_CLOSED = false -- True after a proven normal end.
local SMB_STATS_LAST_INGAME = nil -- Last MainScreen inGame state observed.
local SMB_STATS_COMMIT = nil -- Forward declaration for normal session closure.
SMBManager.Stats.smbResetHooks = SMBManager.Stats.smbResetHooks or {} -- Files that keep per character state.
local SMB_STATS_WORDS_SENT = false

local function smbStatsChanged(characterId)
    if type(characterId) ~= "string" then

        return false
    end
    local before = SMB_STATS_SEEN_ID
    SMB_STATS_SEEN_ID = characterId
    return before ~= nil and before ~= characterId
end

function SMBManager.Stats.smbForget()
    if type(SMBManager.Stats.smbRecordForget) == "function" then
        SMBManager.Stats.smbRecordForget()
    end
    SMB_STATS_SEEDED = false
    SMB_STATS_SEEN_ID = nil
    SMB_STATS_METERS = {}
    SMB_STATS_BASE = {foot = 0, vehicle = 0, played = 0}
    SMB_STATS_METER_SEEDED = false
    SMB_STATS_VEHICLE_SEATED = nil
    SMB_STATS_WORLD_AGE = nil
    SMB_STATS_DEATH = nil
    SMB_STATS_NUTRITION = nil
    SMB_STATS_LAST_BLOB = nil
    SMB_STATS_SESSION_ID = nil
    SMB_STATS_SESSION_CHARACTER = nil
    SMB_STATS_SESSION_WORLD = nil
    SMB_STATS_SESSION_BRANCH = nil
    SMB_STATS_SESSION_START = nil
    SMB_STATS_SESSION_LAST = nil
    SMB_STATS_SESSION_BASE_KILLS = nil
    SMB_STATS_SESSION_REAL = 0
    SMB_STATS_SESSION_METRES = 0
    SMB_STATS_SESSION_VEHICLE = 0
    SMB_STATS_SESSION_KILLS = 0
    SMB_STATS_SESSION_DIRTY = false
    SMB_STATS_SESSION_CLOSED = false
    SMB_STATS_LAST_INGAME = nil
    for _, hook in ipairs(SMBManager.Stats.smbResetHooks) do
        pcall(hook)
    end
end

local function smbStatsPlayer()
    if type(getSpecificPlayer) ~= "function" then
        return nil
    end
    local reached, player = pcall(getSpecificPlayer, 0)
    if not reached or not player or player:isDead() then
        return nil
    end
    return player
end

local function smbStatsPlayerIncludingDead()
    if type(getSpecificPlayer) ~= "function" then
        return nil
    end
    local reached, player = pcall(getSpecificPlayer, 0)
    return reached and player or nil
end

local function smbStatsNumber(owner, reader, fallback)
    if not owner or not reader then
        return fallback
    end
    local reached, value = pcall(reader, owner)
    if not reached or type(value) ~= "number" then
        return fallback
    end
    return value
end

local function smbStatsJogando()
    local pausado = false
    local ok, resposta = pcall(isGamePaused)
    if ok and resposta == true then
        pausado = true
    end
    if pausado then
        return false
    end
    if type(MainScreen) ~= "table" or not MainScreen.instance then

        return true
    end
    if MainScreen.instance.inGame == false then
        return false
    end
    local visivel, aberto = pcall(MainScreen.instance.getIsVisible,
        MainScreen.instance)
    return not (visivel and aberto == true)
end

local function smbStatsAuthorityValues()
    local provider = SMBManager.Stats.smbAuthority
    if type(provider) ~= "table" then
        return nil
    end
    if type(provider.smbValues) == "function" then
        local reached, values = pcall(provider.smbValues, provider)
        if reached and type(values) == "table" then
            return values
        end
        return nil
    end
    return provider
end

SMBManager.Stats.smbAuthorityValues = smbStatsAuthorityValues

local function smbStatsPick(authority, name, kind, fallback)
    if authority and type(authority[name]) == kind then
        return authority[name]
    end
    return fallback
end

local function smbStatsMeter(slot)
    local meter = SMB_STATS_METERS[slot]
    if not meter then
        meter = SMBManager.StatsMeter.smbMeterNew()
        SMB_STATS_METERS[slot] = meter
    end
    return meter
end

local function smbStatsSampleSlot(slot, now, paused)
    local reached, player = pcall(getSpecificPlayer, slot)
    if not reached or not player then
        return
    end
    local alive = true
    local deadOk, dead = pcall(player.isDead, player)
    if deadOk and dead == true then
        alive = false
    end
    local vehicle = nil
    if type(player.getVehicle) == "function" then
        local vehicleOk, found = pcall(player.getVehicle, player)
        if vehicleOk then
            vehicle = found
        end
    end
    local vehicleX, vehicleY = nil, nil
    if vehicle then
        vehicleX = smbStatsNumber(vehicle, vehicle.getX, nil)
        vehicleY = smbStatsNumber(vehicle, vehicle.getY, nil)
    end
    SMBManager.StatsMeter.smbMeterSample(smbStatsMeter(slot), now,
        smbStatsNumber(player, player.getX, nil),
        smbStatsNumber(player, player.getY, nil),
        vehicleX, vehicleY, paused, alive, vehicle)
end

local function smbStatsOnTickEvenPaused()
    if type(getSpecificPlayer) ~= "function"
            or type(getTimestampMs) ~= "function"
            or smbStatsAuthorityValues() then
        return
    end
    local now = getTimestampMs()
    local paused = not smbStatsJogando()
    local count = 1
    if type(getNumActivePlayers) == "function" then
        local counted, active = pcall(getNumActivePlayers)
        if counted and type(active) == "number" and active > 1 then
            count = math.floor(active)
        end
    end
    for slot = 0, count - 1 do
        pcall(smbStatsSampleSlot, slot, now, paused)
    end
end

local function smbStatsSeedMeter()
    local stored = SMBManager.Stats.smbRecordStored
        and SMBManager.Stats.smbRecordStored() or nil
    if not stored then
        return
    end
    local parsed = stored.meterRaw
        and SMBManager.StatsMeter.smbMeterParse(stored.meterRaw) or nil
    local before = smbStatsMeter(0)
    local seeded = parsed or SMBManager.StatsMeter.smbMeterNew()
    seeded.foot = math.max(seeded.foot, stored.metres) + before.foot
    seeded.vehicle = math.max(seeded.vehicle, stored.vehicleMetres)
        + before.vehicle
    seeded.played = math.max(seeded.played, stored.realSeconds) + before.played
    seeded.samples = seeded.samples + before.samples
    seeded.teleports = seeded.teleports + before.teleports
    if not parsed or seeded.dayKey == nil then
        seeded.dayKey = before.dayKey
        seeded.dayStartKills = before.dayStartKills
        seeded.lastKills = before.lastKills
        seeded.xpDayKey = before.xpDayKey
        seeded.xpStart = before.xpStart
        seeded.xpNow = before.xpNow
        seeded.bestDayKills = before.bestDayKills
    end
    seeded.bestDayKills = math.max(seeded.bestDayKills or 0,
        stored.killsBestDay)
    seeded.lastX = before.lastX
    seeded.lastY = before.lastY
    seeded.lastVehicleX = before.lastVehicleX
    seeded.lastVehicleY = before.lastVehicleY
    seeded.lastAt = before.lastAt
    seeded.inVehicle = before.inVehicle
    seeded.lastVehicleId = before.lastVehicleId
    SMB_STATS_METERS[0] = seeded
    SMB_STATS_BASE = {foot = stored.metres, vehicle = stored.vehicleMetres,
        played = stored.realSeconds}
    SMB_STATS_METER_SEEDED = true
end

local function smbStatsOpen()
    local authority = smbStatsAuthorityValues()
    if authority then
        local stored = SMBManager.Stats.smbRecordStored
            and SMBManager.Stats.smbRecordStored() or nil
        local function smbStatsAhead(name, base)
            return math.max(0, math.floor(smbStatsPick(authority, name,
                "number", base)) - base)
        end
        return {
            metres = smbStatsAhead("metres", stored and stored.metres or 0),
            vehicle = smbStatsAhead("vehicleMetres",
                stored and stored.vehicleMetres or 0),
            real = smbStatsAhead("realSeconds",
                stored and stored.realSeconds or 0)
        }
    end
    local meter = smbStatsMeter(0)
    return {
        metres = math.max(0, math.floor(meter.foot) - SMB_STATS_BASE.foot),
        vehicle = math.max(0,
            math.floor(meter.vehicle) - SMB_STATS_BASE.vehicle),
        real = math.max(0, math.floor(meter.played) - SMB_STATS_BASE.played)
    }
end

local function smbStatsMetric()
    local reached, core = pcall(getCore)
    if not reached or not core then
        return true
    end
    local named, format = pcall(core.getOptionMeasurementFormat, core)
    return not (named and format == "Imperial")
end

local function smbStatsSessionEnsure(world, character, hours, kills)
    if type(character) ~= "string" or type(world) ~= "string" then
        return
    end
    if SMB_STATS_SESSION_ID and SMB_STATS_SESSION_CHARACTER == character
            and not SMB_STATS_SESSION_CLOSED then
        return
    end
    local branch = nil
    if type(SMBManager.Stats.smbIdentityCurrent) == "function" then
        local _, _, currentBranch = SMBManager.Stats.smbIdentityCurrent()
        branch = currentBranch
    end
    if type(SMBManager.smbRuntimeInvoke) == "function" then
        local sessionPrefix = branch and "sessions/" .. branch .. "/"
            .. character .. "/" or "sessions/" .. character .. "/"
        local listed, texto = SMBManager.smbRuntimeInvoke("smbManagerStatsList",
            sessionPrefix)
        if listed and type(texto) == "string" then
            local anteriores = {}
            for chave in string.gmatch(texto, "[^\n]+") do
                anteriores[#anteriores + 1] = chave
            end
            table.sort(anteriores)
            local anterior = anteriores[#anteriores]
            if anterior then
                local lido, antigo = SMBManager.smbRuntimeInvoke(
                    "smbManagerStatsRead", anterior)
                if lido and type(antigo) == "string"
                        and string.find(antigo, '"closed":false', 1, true)
                        and (not branch or string.find(antigo,
                            '"branchId":"' .. branch .. '"', 1, true)) then
                    local reconciliado = string.gsub(antigo,
                        ',"closed":false,"closeReason":null',
                        ',"closed":true,"closeReason":"superseded"', 1)
                    SMBManager.smbRuntimeInvoke("smbManagerStatsWrite",
                        anterior, reconciliado)
                end
            end
        end
    end
    local stamp = type(getTimestampMs) == "function" and getTimestampMs() or 0
    local short = string.sub(character, 1, 8)
    SMB_STATS_SESSION_ID = "session-" .. tostring(math.floor(stamp)) .. "-" .. short
    SMB_STATS_SESSION_CHARACTER = character
    SMB_STATS_SESSION_WORLD = world
    SMB_STATS_SESSION_BRANCH = branch
    SMB_STATS_SESSION_START = nil
    SMB_STATS_SESSION_LAST = nil
    SMB_STATS_SESSION_BASE_KILLS = nil
    SMB_STATS_SESSION_REAL = 0
    SMB_STATS_SESSION_METRES = 0
    SMB_STATS_SESSION_VEHICLE = 0
    SMB_STATS_SESSION_KILLS = 0
    SMB_STATS_SESSION_DIRTY = true
    SMB_STATS_SESSION_CLOSED = false
    if type(SMBManager.Stats.smbRecordDayKeys) == "function" then
        local keys = SMBManager.Stats.smbRecordDayKeys(math.floor(hours / 24))
        SMB_STATS_SESSION_START = keys and keys.calendar or nil
    end
    SMB_STATS_SESSION_BASE_KILLS = kills
end

local function smbStatsSessionWrite(delta, values, keys, closed, closeReason)
    if not SMB_STATS_SESSION_ID or not SMB_STATS_SESSION_CHARACTER
            or not SMB_STATS_SESSION_WORLD or not keys
            or type(SMBManager.smbRuntimeInvoke) ~= "function" then
        return false
    end
    SMB_STATS_SESSION_REAL = SMB_STATS_SESSION_REAL + (delta.realSeconds or 0)
    SMB_STATS_SESSION_METRES = SMB_STATS_SESSION_METRES + (delta.metres or 0)
    SMB_STATS_SESSION_VEHICLE = SMB_STATS_SESSION_VEHICLE
        + (delta.vehicleMetres or 0)
    if SMB_STATS_SESSION_BASE_KILLS == nil then
        SMB_STATS_SESSION_BASE_KILLS = values.kills or 0
    end
    SMB_STATS_SESSION_KILLS = math.max(0,
        (values.kills or 0) - SMB_STATS_SESSION_BASE_KILLS)
    if keys.calendar and (not SMB_STATS_SESSION_START
            or keys.calendar < SMB_STATS_SESSION_START) then
        SMB_STATS_SESSION_START = keys.calendar
    end
    SMB_STATS_SESSION_LAST = keys.calendar
    local death = delta.death and delta.death or "null"
    local json = '{"schemaVersion":1,"sessionId":"' .. SMB_STATS_SESSION_ID
        .. '","characterId":"' .. SMB_STATS_SESSION_CHARACTER
        .. '","worldId":"' .. SMB_STATS_SESSION_WORLD
        .. (SMB_STATS_SESSION_BRANCH and '","branchId":"'
            .. SMB_STATS_SESSION_BRANCH or "")
        .. '","startedAtCalendar":"' .. (SMB_STATS_SESSION_START or "")
        .. '","lastCommitCalendar":"' .. SMB_STATS_SESSION_LAST
        .. '","realSeconds":' .. tostring(SMB_STATS_SESSION_REAL)
        .. ',"metres":' .. tostring(SMB_STATS_SESSION_METRES)
        .. ',"vehicleMetres":' .. tostring(SMB_STATS_SESSION_VEHICLE)
        .. ',"kills":' .. tostring(SMB_STATS_SESSION_KILLS)
        .. ',"death":' .. death
        .. ',"closed":' .. (closed and "true" or "false")
        .. ',"closeReason":' .. (closed and '"' .. (closeReason or "")
            .. '"' or "null") .. "}"
    local ok = SMBManager.smbRuntimeInvoke("smbManagerStatsWrite",
        "sessions/" .. (SMB_STATS_SESSION_BRANCH
            and SMB_STATS_SESSION_BRANCH .. "/" or "")
            .. SMB_STATS_SESSION_CHARACTER .. "/"
            .. SMB_STATS_SESSION_ID, json)
    SMB_STATS_SESSION_DIRTY = not ok
    if ok and closed then
        SMB_STATS_SESSION_CLOSED = true
    end
    return ok
end

local function smbStatsSessionClose(reason)
    if not SMB_STATS_SESSION_ID or SMB_STATS_SESSION_CLOSED then
        return
    end
    local player = smbStatsPlayer()
    if player then
        SMB_STATS_COMMIT()
    end
    local keys = SMBManager.Stats.smbDeltaKeys
    if keys then
        smbStatsSessionWrite({realSeconds = 0, metres = 0,
            vehicleMetres = 0, death = nil},
            SMBManager.Stats.smbLastValues or {kills = SMB_STATS_SESSION_BASE_KILLS or 0},
            keys, true, reason)
    end
end

local function smbStatsLifecycleWatch()
    if type(MainScreen) ~= "table" or not MainScreen.instance then
        return
    end
    local current = MainScreen.instance.inGame == true
    if SMB_STATS_LAST_INGAME == true and not current then
        smbStatsSessionClose("menu")
    end
    SMB_STATS_LAST_INGAME = current
end

local function smbStatsRemember(player, hours, kills)
    if type(SMBManager.Stats.smbIdentity) ~= "function" then
        return
    end
    local world, character = SMBManager.Stats.smbIdentity(player, hours)
    if not world or not character then
        return
    end

    if smbStatsChanged(character) then
        SMBManager.Stats.smbForget()
        SMB_STATS_SEEN_ID = character
    end

    local keys = SMBManager.Stats.smbRecordDayKeys(math.floor(hours / 24))
    if not SMB_STATS_SEEDED then
        SMB_STATS_SEEDED = true
        SMBManager.Stats.smbRecordResume()
    end
    if not SMB_STATS_METER_SEEDED then
        smbStatsSeedMeter()
    end
    if keys and type(SMBManager.Stats.smbLegacyTry) == "function"
            and type(SMBManager.Stats.smbRecordApplyLegacy) == "function" then
        local candidate = SMBManager.Stats.smbLegacyTry(player, {
            character = character,
            kills = kills,
            survivalDay = math.floor(hours / 24),
            calendar = keys.calendar
        })
        if candidate then
            SMBManager.Stats.smbRecordApplyLegacy(candidate)
        end
    end
    SMBManager.Stats.smbDeltaKeys = keys
    SMBManager.Stats.smbDeltaWorld = world
    SMBManager.Stats.smbDeltaCharacter = character
    smbStatsSessionEnsure(world, character, hours, kills)
end

function SMBManager.Stats.smbExploredRead()
    if type(SMBManager.smbRuntimeInvoke) ~= "function" then
        return nil
    end
    local ok, valor = SMBManager.smbRuntimeInvoke("smbManagerStatsExplored")
    if not ok or type(valor) ~= "string" then
        return nil
    end
    local pisadas, possiveis = string.match(valor, "^(%d+)/(%d+)$")
    if not pisadas then
        return nil
    end
    return {units = tonumber(pisadas), total = tonumber(possiveis)}
end

function SMBManager.Stats.smbDelta(values, completo)
    local open = smbStatsOpen()
    local meter = SMB_STATS_METER_SEEDED and SMB_STATS_METERS[0] or nil
    return {
        metres = open.metres,
        vehicleMetres = open.vehicle,
        vehicleSeated = SMB_STATS_VEHICLE_SEATED,
        realSeconds = open.real,
        worldAgeDays = SMB_STATS_WORLD_AGE,
        death = SMB_STATS_DEATH,
        killsBestDay = meter and meter.bestDayKills or 0,
        meter = meter and SMBManager.StatsMeter.smbMeterSerialize(meter) or nil,
        killsToday = values and values.killsToday or 0,
        kills = values and values.kills or 0,
        survivalHours = values and values.hours or 0,
        weapons = type(SMBManager.Stats.smbWeaponDelta) == "function"
            and SMBManager.Stats.smbWeaponDelta() or {},
        xpByPerk = type(SMBManager.Stats.smbXpDelta) == "function"
            and SMBManager.Stats.smbXpDelta() or {},
        levelUps = type(SMBManager.Stats.smbLevelDelta) == "function"
            and SMBManager.Stats.smbLevelDelta() or {},
        actions = type(SMBManager.Stats.smbActionDelta) == "function"
            and SMBManager.Stats.smbActionDelta() or {},

        skills = (completo
            and type(SMBManager.Stats.smbSkillSnapshot) == "function")
            and SMBManager.Stats.smbSkillSnapshot(smbStatsPlayer()) or nil,
        skillsXp = (completo
            and type(SMBManager.Stats.smbSkillXpSnapshot) == "function")
            and SMBManager.Stats.smbSkillXpSnapshot(smbStatsPlayer()) or nil,
        explored = completo and SMBManager.Stats.smbExploredRead() or nil,
        body = SMBManager.Stats.smbBodyBlock
    }
end

function SMBManager.Stats.smbDeltaClear()
    local open = smbStatsOpen()
    SMB_STATS_BASE.foot = SMB_STATS_BASE.foot + open.metres
    SMB_STATS_BASE.vehicle = SMB_STATS_BASE.vehicle + open.vehicle
    SMB_STATS_BASE.played = SMB_STATS_BASE.played + open.real
    if type(SMBManager.Stats.smbDeltaClearWeapons) == "function" then
        SMBManager.Stats.smbDeltaClearWeapons()
    end
    if type(SMBManager.Stats.smbDeltaClearSkills) == "function" then
        SMBManager.Stats.smbDeltaClearSkills()
    end
    if type(SMBManager.Stats.smbDeltaClearActions) == "function" then
        SMBManager.Stats.smbDeltaClearActions()
    end
end

local function smbStatsXpText(rows)
    local parts = {}
    for _, row in ipairs(rows or {}) do
        if #parts >= SMB_STATS_XP_LIST_MAX then
            break
        end
        local name = type(SMBManager.Stats.smbPerkLabel) == "function"
            and SMBManager.Stats.smbPerkLabel(row.perk) or nil
        if name and name ~= "" then
            parts[#parts + 1] = name .. ":" .. string.format("%d", row.xp)
        end
    end
    return table.concat(parts, ",")
end

function SMBManager.Stats.smbCollect()
    local player = smbStatsPlayer()
    if not player then
        return nil
    end
    local authority = smbStatsAuthorityValues()

    local hours = smbStatsNumber(player, player.getHoursSurvived, 0)
    local kills = smbStatsNumber(player, player.getZombieKills, 0)
    if type(player.isSeatedInVehicle) == "function" then
        local seatedOk, seatedValue = pcall(player.isSeatedInVehicle, player)
        if seatedOk then
            SMB_STATS_VEHICLE_SEATED = seatedValue == true
        end
    end
    local ageOk, ageTime = false, nil
    if type(getGameTime) == "function" then
        ageOk, ageTime = pcall(getGameTime)
    end
    if ageOk and ageTime and type(ageTime.getWorldAgeDaysSinceBegin) == "function" then
        local ageRead, age = pcall(ageTime.getWorldAgeDaysSinceBegin, ageTime)
        SMB_STATS_WORLD_AGE = ageRead and type(age) == "number"
            and math.floor(age) or SMB_STATS_WORLD_AGE
    end

    if SMB_STATS_NUTRITION == nil then
        local ok, opcoes = pcall(getSandboxOptions)
        local achou, opcao = false, nil
        if ok and opcoes then
            achou, opcao = pcall(opcoes.getOptionByName, opcoes, "Nutrition")
        end
        if achou and opcao then
            local lido, valor = pcall(opcao.getValue, opcao)
            SMB_STATS_NUTRITION = lido and valor == true
        else
            SMB_STATS_NUTRITION = true
        end
    end

    local weightGrams = -1
    local calories = -1
    if SMB_STATS_NUTRITION then
        local fed, nutrition = pcall(player.getNutrition, player)
        if fed and nutrition then
            weightGrams = math.floor(
                smbStatsNumber(nutrition, nutrition.getWeight, 0) * 1000)
            calories = math.floor(
                smbStatsNumber(nutrition, nutrition.getCalories, 0))
        end
    end

    local health, infected, bitten, scratched = -1, false, -1, -1
    local temCorpo, corpo = pcall(player.getBodyDamage, player)
    if temCorpo and corpo then
        health = math.floor(smbStatsNumber(corpo, corpo.getOverallBodyHealth, -1))
        local ok, doente = pcall(corpo.isInfected, corpo)
        infected = ok and doente == true
        bitten = math.floor(smbStatsNumber(corpo, corpo.getNumPartsBitten, -1))
        scratched = math.floor(smbStatsNumber(corpo, corpo.getNumPartsScratched, -1))
    end

    smbStatsRemember(player, hours, kills)
    if SMB_STATS_SESSION_BASE_KILLS == nil then
        SMB_STATS_SESSION_BASE_KILLS = kills
    end

    if type(SMBManager.Stats.smbSkillSample) == "function" then
        SMBManager.Stats.smbSkillSample(player)
    end

    local meter = smbStatsMeter(0)
    local dayKey = SMBManager.StatsMeter.smbMeterDayKey(hours)
    local today = 0
    if SMB_STATS_METER_SEEDED then
        today = SMBManager.StatsMeter.smbMeterDayRoll(meter, dayKey, kills)
    end
    if SMB_STATS_METER_SEEDED
            and type(SMBManager.Stats.smbSkillXpAll) == "function" then
        for perk, value in pairs(SMBManager.Stats.smbSkillXpAll(player)) do
            SMBManager.StatsMeter.smbMeterXpDay(meter, dayKey, perk, value)
        end
    end
    local xpTotal, xpFocus, _, xpRows = SMBManager.StatsMeter.smbMeterXpSummary(meter)

    local total = nil
    if type(SMBManager.Stats.smbRecordTotals) == "function" then
        total = SMBManager.Stats.smbRecordTotals(SMBManager.Stats.smbDelta({
            kills = kills, hours = hours, killsToday = today
        }))
    end
    local open = smbStatsOpen()
    local armas = total and total.weapons or nil

    local killsShown = smbStatsPick(authority, "kills", "number", kills)
    local todayShown = smbStatsPick(authority, "killsToday", "number", today)
    local bestShown = smbStatsPick(authority, "killsBest", "number",
        total and total.killsBestDay or meter.bestDayKills or 0)
    local hoursShown = smbStatsPick(authority, "hours", "number", hours)
    local metresShown = smbStatsPick(authority, "metres", "number",
        total and total.metres or open.metres)
    local vehicleShown = smbStatsPick(authority, "vehicleMetres", "number",
        total and total.vehicleMetres or open.vehicle)
    local realShown = smbStatsPick(authority, "realSeconds", "number",
        total and total.realSeconds or open.real)
    weightGrams = smbStatsPick(authority, "weightGrams", "number", weightGrams)
    calories = smbStatsPick(authority, "calories", "number", calories)
    health = smbStatsPick(authority, "health", "number", health)
    infected = smbStatsPick(authority, "infected", "boolean", infected)
    bitten = smbStatsPick(authority, "bitten", "number", bitten)
    scratched = smbStatsPick(authority, "scratched", "number", scratched)

    local weapon = SMB_STATS_UNARMED
    local weaponKills = 0
    local weaponHits = 0
    if type(SMBManager.Stats.smbWeaponBest) == "function" then
        weapon, weaponKills, weaponHits = SMBManager.Stats.smbWeaponBest(armas)
    end
    local weaponKinds = 0
    if type(SMBManager.Stats.smbWeaponVariety) == "function" then
        weaponKinds = SMBManager.Stats.smbWeaponVariety(armas)
    end
    weapon = smbStatsPick(authority, "weapon", "string", weapon)
    weaponKills = smbStatsPick(authority, "weaponKills", "number", weaponKills)
    weaponHits = smbStatsPick(authority, "weaponHits", "number", weaponHits)
    weaponKinds = smbStatsPick(authority, "weaponKinds", "number", weaponKinds)

    SMBManager.Stats.smbBodyBlock = '{"health":' .. tostring(health)
        .. ',"infected":' .. (infected and "true" or "false")
        .. ',"bitten":' .. tostring(bitten)
        .. ',"scratched":' .. tostring(scratched)
        .. ',"weightGrams":' .. tostring(weightGrams)
        .. ',"calories":' .. tostring(calories)
        .. ',"nutritionOn":' .. (SMB_STATS_NUTRITION and "true" or "false") .. "}"

    local focoNome = ""
    if xpFocus and type(SMBManager.Stats.smbPerkLabel) == "function" then
        focoNome = SMBManager.Stats.smbPerkLabel(xpFocus) or ""
    end
    focoNome = smbStatsPick(authority, "xpPerk", "string", focoNome)
    local xpShown = smbStatsPick(authority, "xpToday", "number", xpTotal)
    local listaXp = smbStatsPick(authority, "xpList", "string",
        smbStatsXpText(xpRows))

    SMBManager.Stats.smbLastValues = {
        kills = killsShown, killsToday = todayShown, killsBest = bestShown,
        hours = math.floor(hoursShown), metres = metresShown,
        vehicleMetres = vehicleShown, realSeconds = realShown,
        weaponKills = weaponKills, weaponKinds = weaponKinds
    }

    return table.concat({
        "days=" .. tostring(math.floor(hoursShown / 24)),
        "hours=" .. tostring(math.floor(hoursShown % 24)),
        "kills=" .. tostring(killsShown),
        "killsToday=" .. tostring(todayShown),
        "killsBest=" .. tostring(bestShown),
        "metres=" .. tostring(metresShown),
        "weightGrams=" .. tostring(weightGrams),
        "calories=" .. tostring(calories),
        "nutritionOn=" .. (SMB_STATS_NUTRITION and "1" or "0"),
        "health=" .. tostring(health),
        "infected=" .. (infected and "1" or "0"),
        "bitten=" .. tostring(bitten),
        "scratched=" .. tostring(scratched),
        "vehicleMetres=" .. tostring(math.floor(vehicleShown)),
        "realSeconds=" .. tostring(math.floor(realShown)),
        "metric=" .. (smbStatsMetric() and "1" or "0"),
        "weapon=" .. weapon,
        "weaponKills=" .. tostring(weaponKills),
        "weaponHits=" .. tostring(weaponHits),
        "weaponKinds=" .. tostring(weaponKinds),
        "xpPerk=" .. focoNome,
        "xpToday=" .. tostring(math.floor(xpShown)),
        "xpList=" .. listaXp
    }, "|")
end

function SMBManager.Stats.smbPublish()
    if type(SMBManager.smbRuntimeInvoke) ~= "function" then
        return false
    end
    local blob = SMBManager.Stats.smbCollect()
    if not blob or blob == SMB_STATS_LAST_BLOB then
        return false
    end

    local ok = SMBManager.smbRuntimeInvoke("smbManagerStatsPublish", blob)
    if ok then
        SMB_STATS_LAST_BLOB = blob
    end
    return ok
end

function SMBManager.Stats.smbRecordLiveSnapshot()
    if not SMB_STATS_SEEN_ID or not SMBManager.Stats.smbLastValues
            or type(SMBManager.Stats.smbRecordTotals) ~= "function" then
        return nil
    end
    local delta = SMBManager.Stats.smbDelta(
        SMBManager.Stats.smbLastValues, false)
    local total = SMBManager.Stats.smbRecordTotals(delta)
    if not total then
        return nil
    end
    return {
        state = "persisted_plus_open_delta",
        delta = delta,
        total = total
    }
end

local function smbStatsCommitNow()
    if type(SMBManager.Stats.smbRecordCommit) ~= "function" then
        return false
    end

    local delta = SMBManager.Stats.smbDelta(
        SMBManager.Stats.smbLastValues, true)
    local ganhoReal = delta.realSeconds
    local sessionValues = SMBManager.Stats.smbLastValues or {}
    local committed = SMBManager.Stats.smbRecordCommit(
        delta, SMBManager.Stats.smbDeltaKeys,
        SMBManager.Stats.smbDeltaWorld,
        SMBManager.Stats.smbDeltaCharacter)
    if not committed then
        return false
    end
    local sessionCommitted = smbStatsSessionWrite(delta,
        sessionValues, SMBManager.Stats.smbDeltaKeys,
        delta.death ~= nil, delta.death ~= nil and "death" or nil)

    local identityCommitted = false
    if type(SMBManager.Stats.smbIdentityTouch) == "function" then
        local v = SMBManager.Stats.smbLastValues
        local hoje = type(SMBManager.Stats.smbRecordToday) == "function"
            and SMBManager.Stats.smbRecordToday() or ""
        identityCommitted = SMBManager.Stats.smbIdentityTouch(
            v and v.hours or 0, ganhoReal, hoje) == true
    end
    local pairCommitted = true
    if identityCommitted
            and type(SMBManager.smbRuntimeStatsPairAvailable) == "function"
            and SMBManager.smbRuntimeStatsPairAvailable()
            and type(SMBManager.Stats.smbIdentityCurrent) == "function" then
        local _, _, _, _, savePath = SMBManager.Stats.smbIdentityCurrent()
        pairCommitted = savePath ~= nil
            and SMBManager.smbRuntimeStatsPairLive(savePath) == true
        if pairCommitted and type(SMBManager.Stats.smbPairStateSet)
                == "function" then
            SMBManager.Stats.smbPairStateSet("live")
        end
    end
    return sessionCommitted == true and identityCommitted and pairCommitted
end

SMB_STATS_COMMIT = smbStatsCommitNow

function SMBManager.Stats.smbPlaytime()
    local sessao = smbStatsOpen().real
    local pessoal = sessao
    if type(SMBManager.Stats.smbRecordOpenReal) == "function" then
        pessoal = pessoal + SMBManager.Stats.smbRecordOpenReal()
    end
    local total, desde = 0, ""
    if type(SMBManager.Stats.smbPlaytimeTotal) == "function" then
        total, desde = SMBManager.Stats.smbPlaytimeTotal()
    end
    return pessoal, total + sessao, desde
end

local function smbStatsOnNewDay()

    SMB_STATS_COMMIT()
end

local function smbStatsWords()
    if SMB_STATS_WORDS_SENT
            or type(SMBManager.smbRuntimeInvoke) ~= "function"
            or type(getText) ~= "function" then
        return
    end
    local chaves = {
        {"walk", "ClockWalk"}, {"kill", "ClockKill"},
        {"kills", "ClockKills"}, {"day", "ClockDay"},
        {"days", "ClockDays"}, {"body", "ClockBody"},
        {"weapon", "ClockWeapon"}, {"hit", "ClockHit"},
        {"avg", "ClockAvg"}, {"max", "ClockMax"}, {"mo", "ClockMo"},
        {"cal", "ClockCal"}, {"h", "ClockH"},
        {"xp", "ClockXp"}, {"kxp", "ClockKxp"}
    }
    local linhas = {}
    for _, par in ipairs(chaves) do
        local nome = "UI_SMB_Manager_" .. par[2]
        local ok, texto = pcall(getText, nome)
        if ok and type(texto) == "string" and texto ~= "" and texto ~= nome then
            linhas[#linhas + 1] = par[1] .. "=" .. texto
        end
    end
    if #linhas > 0 then
        local ok = SMBManager.smbRuntimeInvoke("smbManagerStatsWords",
            table.concat(linhas, "\n"))
        SMB_STATS_WORDS_SENT = ok == true
    end
end

local function smbStatsOnTick()
    smbStatsWords()
    SMBManager.Stats.smbPublish()
    local character = SMBManager.Stats.smbDeltaCharacter
    if type(SMB_STATS_COMMIT) == "function" and character
            and type(SMBManager.Stats.smbLegacyPending) == "function"
            and SMBManager.Stats.smbLegacyPending(character) then
        SMB_STATS_COMMIT()
    end
end

local function smbStatsDeathSnapshot(player)
    if not player or type(getGameTime) ~= "function" then
        return nil
    end
    local ok, time = pcall(getGameTime)
    if not ok or not time then
        return nil
    end
    local hours = smbStatsNumber(player, player.getHoursSurvived, 0)
    local keys = SMBManager.Stats.smbRecordDayKeys(math.floor(hours / 24))
    if not keys then
        return nil
    end
    return '{"calendar":"' .. keys.calendar .. '"'
        .. ',"survivalDay":' .. tostring(keys.survivalDay)
        .. ',"hours":' .. tostring(math.floor(hours))
        .. ',"clock":"' .. (keys.clock or "") .. '"}'
end

function SMBManager.Stats.smbCommitManual()
    if type(SMB_STATS_COMMIT) ~= "function" then
        return false
    end
    local ok, committed = pcall(SMB_STATS_COMMIT)
    return ok and committed == true
end

local function smbStatsOnDeath(personagem)
    if SMB_STATS_MORTO then
        return
    end
    local player = smbStatsPlayerIncludingDead()
    if not player or not personagem or personagem ~= player then
        return
    end

    SMB_STATS_MORTO = true
    SMB_STATS_DEATH = smbStatsDeathSnapshot(player)
    SMB_STATS_COMMIT()
end

local function smbStatsOnCreate()
    SMB_STATS_MORTO = false
    smbStatsOnTick()
end

local function smbStatsOnDisconnect()
    smbStatsSessionClose("disconnect")
end

local function smbStatsOnMainMenuEnter()
    smbStatsSessionClose("menu")
end

Events.OnTickEvenPaused.Add(smbStatsOnTickEvenPaused)
Events.EveryOneMinute.Add(smbStatsOnTick)
Events.EveryDays.Add(smbStatsOnNewDay)
Events.OnCreatePlayer.Add(smbStatsOnCreate)
Events.OnGameStart.Add(smbStatsOnCreate)

Events.OnPostSave.Add(SMB_STATS_COMMIT)
Events.OnPlayerDeath.Add(smbStatsOnDeath)
Events.OnCharacterDeath.Add(smbStatsOnDeath)
Events.OnDisconnect.Add(smbStatsOnDisconnect)
Events.OnMainMenuEnter.Add(smbStatsOnMainMenuEnter)
Events.OnPreUIDraw.Add(smbStatsLifecycleWatch)
