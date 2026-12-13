--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

require "SMB_ManagerServer/SMB_ManagerServerStorage"

SMBManagerServerStatsAuthority = SMBManagerServerStatsAuthority or {} -- The dedicated server measures every statistic shown as fact.
local SMB_AUTH = SMBManagerServerStatsAuthority -- Module table.
SMB_AUTH.byRef = SMB_AUTH.byRef or {} -- Live measurement state per character reference.
SMB_AUTH.byPlayer = SMB_AUTH.byPlayer or {} -- Character reference of each online player object.
SMB_AUTH.nextTry = SMB_AUTH.nextTry or {} -- Earliest next identity lookup per unresolved player object.
SMB_AUTH.marks = SMB_AUTH.marks or {} -- Zombies struck recently, mapped to the wielder and weapon.
SMB_AUTH.markCount = SMB_AUTH.markCount or 0 -- Marks currently held.
SMB_AUTH.lastSweepMs = SMB_AUTH.lastSweepMs or 0 -- Last disconnect sweep.
SMB_AUTH.errors = SMB_AUTH.errors or 0 -- Guarded tick failures, never printed.
SMB_AUTH.registered = SMB_AUTH.registered or false -- Event hooks installed once.

local SMB_AUTH_MODULE = "SMB_ManagerServerStats" -- Command module shared with the owner client.
local SMB_AUTH_SCHEMA = 2 -- Snapshot schema.
local SMB_AUTH_DIRECTORY = "SMB_ManagerServer/Stats" -- Private storage below Zomboid/Lua.
local SMB_AUTH_PUSH_MS = 10000 -- Regular push cadence to the owner.
local SMB_AUTH_BURST_MS = 1000 -- Fastest push after a kill, an injury change or a death.
local SMB_AUTH_FLUSH_MS = 60000 -- Persist cadence while dirty.
local SMB_AUTH_RESOLVE_MS = 5000 -- Identity recheck cadence per online player.
local SMB_AUTH_RETRY_MS = 1000 -- Identity retry cadence while unresolved.
local SMB_AUTH_SWEEP_MS = 1000 -- Disconnect sweep cadence.
local SMB_AUTH_INJURY_MS = 250 -- Injury signature cadence.
local SMB_AUTH_WEAPON_WINDOW_MS = 10000 -- A kill credits the last wielder only inside this window.
local SMB_AUTH_MARK_LIMIT = 128 -- Zombie marks kept at once.
local SMB_AUTH_WEAPON_LIMIT = 32 -- Weapon kinds kept per character.
local SMB_AUTH_LINE_MAX = 16384 -- Longest persisted line accepted.
local SMB_AUTH_XP_LIST_MAX = 6 -- Skills named in the published xp list.
local SMB_AUTH_NAME_MAX = 8 -- Letters of a published weapon name.
local SMB_AUTH_UNARMED = "FIST" -- Weapon name before any blow landed.
local SMB_AUTH_FIELDS = {"days", "hours", "kills", "killsToday", "killsBest", "metres", "vehicleMetres", "realSeconds", "weapon", "weaponKills", "weaponHits", "weaponKinds", "health", "weightGrams", "calories", "infected", "bitten", "scratched", "xpPerk", "xpToday", "xpList"} -- Staff view rows.
local SMB_AUTH_EXTRAS = {"since", "at", "hrs", "hp", "inf", "bit", "scr", "wg", "cal"} -- Numeric keys persisted beside the meter.

local function smbAuthorityNumber(target, method, fallback)
    if target == nil or type(method) ~= "function" then
        return fallback
    end
    local reached, value = pcall(method, target)
    if reached and type(value) == "number" and value == value then
        return value
    end
    return fallback
end

local function smbAuthorityInt(value)
    if type(value) ~= "number" or value ~= value then
        return "0"
    end
    return string.format("%d", math.floor(value))
end

local function smbAuthorityNewLast()
    return {kills = 0, hours = 0, health = -1, infected = 0, bitten = -1, scratched = -1, weightGrams = -1, calories = -1, at = 0}
end

local function smbAuthorityNutritionOn()
    if SMB_AUTH.nutritionOn ~= nil then
        return SMB_AUTH.nutritionOn
    end
    local reached, options = pcall(getSandboxOptions)
    local found, option = false, nil
    if reached and options then
        found, option = pcall(options.getOptionByName, options, "Nutrition")
    end
    if found and option then
        local read, value = pcall(option.getValue, option)
        SMB_AUTH.nutritionOn = read and value == true
    else
        SMB_AUTH.nutritionOn = true
    end
    return SMB_AUTH.nutritionOn
end

local function smbAuthorityBody(player)
    local reached, body = pcall(player.getBodyDamage, player)
    if reached and body then
        return body
    end
    return nil
end

local function smbAuthorityPerkName(perk)
    if not perk then
        return nil
    end
    local reached, name = pcall(perk.getId, perk)
    if reached and type(name) == "string" and name ~= "" then
        return name
    end
    reached, name = pcall(perk.getName, perk)
    if reached and type(name) == "string" and name ~= "" then
        return name
    end
    return nil
end

local function smbAuthorityPerkXp(player)
    local out = {}
    if not player or type(PerkFactory) ~= "table" or not PerkFactory.PerkList then
        return out
    end
    local list = PerkFactory.PerkList
    local sized, total = pcall(list.size, list)
    if not sized or type(total) ~= "number" then
        return out
    end
    local reached, xp = pcall(player.getXp, player)
    if not reached or not xp then
        return out
    end
    for index = 0, total - 1 do
        local got, perk = pcall(list.get, list, index)
        local name = got and smbAuthorityPerkName(perk) or nil
        if name and string.match(name, "^[%w]+$") then
            local read, value = pcall(xp.getXP, xp, perk)
            if read and type(value) == "number" and value == value then
                out[name] = math.floor(value)
            end
        end
    end
    return out
end

local function smbAuthorityWeaponLabel(kind)
    local clean = string.upper(string.gsub(kind, "[^%a]", ""))
    if #clean > SMB_AUTH_NAME_MAX then
        local last = kind
        for piece in string.gmatch(kind, "%u%l*") do
            last = piece
        end
        clean = string.upper(string.gsub(last, "[^%a]", ""))
    end
    if #clean > SMB_AUTH_NAME_MAX then
        clean = string.sub(clean, 1, SMB_AUTH_NAME_MAX)
    end
    if clean == "" then
        return SMB_AUTH_UNARMED
    end
    return clean
end

local function smbAuthorityWeaponBest(weapons)
    local bestKind, best = nil, nil
    local kinds = 0
    for kind, row in pairs(weapons) do
        kinds = kinds + 1
        if not best or row.kills > best.kills
                or (row.kills == best.kills and row.hits < best.hits)
                or (row.kills == best.kills and row.hits == best.hits and kind < bestKind) then
            bestKind, best = kind, row
        end
    end
    if not best then
        return SMB_AUTH_UNARMED, 0, 0, 0
    end
    return smbAuthorityWeaponLabel(bestKind), best.kills, best.hits, kinds
end

local function smbAuthorityCompose(state, weapons, last)
    local meterApi = SMBManager.StatsMeter
    local xpTotal, xpFocus, _, xpRows = meterApi.smbMeterXpSummary(state)
    local baseline = state.dayStartKills or last.kills
    local today = math.max(0, (state.lastKills or baseline) - baseline)
    local parts = {}
    for _, row in ipairs(xpRows) do
        if #parts >= SMB_AUTH_XP_LIST_MAX then
            break
        end
        parts[#parts + 1] = row.perk .. ":" .. smbAuthorityInt(row.xp)
    end
    local weapon, weaponKills, weaponHits, weaponKinds = smbAuthorityWeaponBest(weapons)
    return {
        metres = math.floor(state.foot), vehicleMetres = math.floor(state.vehicle),
        realSeconds = math.floor(state.played), kills = last.kills,
        killsToday = today, killsBest = math.max(state.bestDayKills or 0, today),
        hours = last.hours, health = last.health, infected = last.infected == 1,
        bitten = last.bitten, scratched = last.scratched,
        weightGrams = last.weightGrams, calories = last.calories,
        xpToday = math.floor(xpTotal), xpPerk = xpFocus or "", xpList = table.concat(parts, ","),
        weapon = weapon, weaponKills = weaponKills, weaponHits = weaponHits, weaponKinds = weaponKinds
    }
end

local function smbAuthorityEncode(entry)
    local last = entry.last
    local values = {
        since = entry.since, at = last.at, hrs = last.hours * 1000, hp = last.health,
        inf = last.infected, bit = last.bitten, scr = last.scratched,
        wg = last.weightGrams, cal = last.calories
    }
    local parts = {"seq=" .. smbAuthorityInt(entry.seq), SMBManager.StatsMeter.smbMeterSerialize(entry.meter)}
    for _, key in ipairs(SMB_AUTH_EXTRAS) do
        parts[#parts + 1] = key .. "=" .. smbAuthorityInt(values[key])
    end
    local names = {}
    for kind in pairs(entry.weapons) do
        names[#names + 1] = kind
    end
    table.sort(names)
    local rows = {}
    for _, kind in ipairs(names) do
        local row = entry.weapons[kind]
        rows[#rows + 1] = kind .. ":" .. smbAuthorityInt(row.kills) .. ":" .. smbAuthorityInt(row.hits)
    end
    parts[#parts + 1] = "weapons=" .. table.concat(rows, ",")
    parts[#parts + 1] = "end=1"
    return table.concat(parts, "|")
end

local function smbAuthorityDecode(text)
    if type(text) ~= "string" or #text > SMB_AUTH_LINE_MAX then
        return nil
    end
    local body, weaponText = string.match(text, "^(.-)|weapons=([%w_:,]*)|end=1$")
    if not body then
        return nil
    end
    local seq = tonumber(string.match(body, "^seq=(%d+)|"))
    local meterText = string.match(body, "^seq=%d+|(.*)$")
    if not seq or not meterText then
        return nil
    end
    local state = SMBManager.StatsMeter.smbMeterParse(meterText)
    if not state then
        return nil
    end
    local extras = {}
    for key, value in string.gmatch(body, "|([%a]+)=(%-?%d+)") do
        extras[key] = tonumber(value)
    end
    for _, key in ipairs(SMB_AUTH_EXTRAS) do
        if extras[key] == nil then
            return nil
        end
    end
    local weapons = {}
    for kind, kills, hits in string.gmatch(weaponText, "([%w_]+):(%d+):(%d+)") do
        weapons[kind] = {kills = tonumber(kills), hits = tonumber(hits)}
    end
    local last = {
        kills = state.lastKills or 0, hours = extras.hrs / 1000, health = extras.hp,
        infected = extras.inf, bitten = extras.bit, scratched = extras.scr,
        weightGrams = extras.wg, calories = extras.cal, at = extras.at
    }
    return {seq = seq, meter = state, weapons = weapons, last = last, since = extras.since}
end

local function smbAuthorityReadFile(path)
    if not SMBManagerServerStorage.smbAvailable() then
        return nil
    end
    local reached, reader = pcall(SMBManagerServerStorage.smbReader, path)
    if not reached or not reader then
        return nil
    end
    local read, line = pcall(reader.readLine, reader)
    pcall(reader.close, reader)
    if read and type(line) == "string" then
        return line
    end
    return nil
end

local function smbAuthorityLoad(ref)
    local best = nil
    for _, suffix in ipairs({".a.txt", ".b.txt"}) do
        local decoded = smbAuthorityDecode(smbAuthorityReadFile(SMB_AUTH_DIRECTORY .. "/" .. ref .. suffix))
        if decoded and (best == nil or decoded.seq > best.seq) then
            best = decoded
        end
    end
    return best
end

local function smbAuthorityWrite(entry, now)
    if not SMBManagerServerStorage.smbAvailable() then
        return false
    end
    local seq = entry.seq + 1
    local path = SMB_AUTH_DIRECTORY .. "/" .. entry.ref .. (seq % 2 == 1 and ".a.txt" or ".b.txt")
    local previous = entry.seq
    entry.seq = seq
    local line = smbAuthorityEncode(entry)
    local reached, writer = pcall(SMBManagerServerStorage.smbWriter, path, false)
    if not reached or not writer then
        entry.seq = previous
        return false
    end
    local wrote, result = pcall(writer.write, writer, line .. "\r\n")
    pcall(writer.close, writer)
    if not wrote or result == false then
        return false
    end
    entry.flushedAt = now
    entry.dirty = false
    return true
end

function SMB_AUTH.smbOnClientCommand(module, command, player, payload)
    return false
end

local function smbAuthorityRead(entry, player, now)
    local last = entry.last
    last.kills = math.floor(smbAuthorityNumber(player, player.getZombieKills, last.kills))
    last.hours = smbAuthorityNumber(player, player.getHoursSurvived, last.hours)
    local body = smbAuthorityBody(player)
    if body then
        last.health = math.floor(smbAuthorityNumber(body, body.getOverallBodyHealth, last.health))
        local reached, infected = pcall(body.isInfected, body)
        if reached then
            last.infected = infected == true and 1 or 0
        end
        last.bitten = math.floor(smbAuthorityNumber(body, body.getNumPartsBitten, last.bitten))
        last.scratched = math.floor(smbAuthorityNumber(body, body.getNumPartsScratched, last.scratched))
    end
    if smbAuthorityNutritionOn() then
        local fed, nutrition = pcall(player.getNutrition, player)
        if fed and nutrition then
            last.weightGrams = math.floor(smbAuthorityNumber(nutrition, nutrition.getWeight, 0) * 1000)
            last.calories = math.floor(smbAuthorityNumber(nutrition, nutrition.getCalories, 0))
        end
    else
        last.weightGrams, last.calories = -1, -1
    end
    last.at = now
    local meterApi = SMBManager.StatsMeter
    local dayKey = meterApi.smbMeterDayKey(last.hours)
    meterApi.smbMeterDayRoll(entry.meter, dayKey, last.kills)
    for name, value in pairs(smbAuthorityPerkXp(player)) do
        meterApi.smbMeterXpDay(entry.meter, dayKey, name, value)
    end
    entry.dirty = true
end

local function smbAuthoritySnapshot(entry, player, now)
    smbAuthorityRead(entry, player, now)
    local snapshot = smbAuthorityCompose(entry.meter, entry.weapons, entry.last)
    snapshot.source = "server"
    snapshot.measuredAtUtc = now
    snapshot.schema = SMB_AUTH_SCHEMA
    return snapshot
end

local function smbAuthorityPush(entry, player, now)
    local snapshot = smbAuthoritySnapshot(entry, player, now)
    entry.lastPushMs = now
    entry.burst = false
    pcall(sendServerCommand, player, SMB_AUTH_MODULE, "self", snapshot)
end

local function smbAuthorityFlush(entry, player, now)
    if player then
        pcall(smbAuthorityRead, entry, player, now)
    end
    return smbAuthorityWrite(entry, now)
end

local function smbAuthorityRelease(player)
    local ref = SMB_AUTH.byPlayer[player]
    SMB_AUTH.byPlayer[player] = nil
    SMB_AUTH.nextTry[player] = nil
    local entry = ref and SMB_AUTH.byRef[ref] or nil
    if entry and entry.player == player then
        smbAuthorityFlush(entry, player, getTimestampMs())
        SMB_AUTH.byRef[ref] = nil
    end
end

local function smbAuthorityInjury(player)
    local body = smbAuthorityBody(player)
    if not body then
        return ""
    end
    local reached, infected = pcall(body.isInfected, body)
    return tostring(smbAuthorityNumber(body, body.getNumPartsBitten, -1)) .. "|"
        .. tostring(smbAuthorityNumber(body, body.getNumPartsScratched, -1)) .. "|"
        .. tostring(reached and infected == true)
end

local function smbAuthorityOpen(player, ref, now)
    local entry = SMB_AUTH.byRef[ref]
    if entry then
        entry.player = player
        SMBManager.StatsMeter.smbMeterRebase(entry.meter)
        return entry
    end
    local loaded = smbAuthorityLoad(ref)
    entry = {
        ref = ref, player = player, weapons = {}, seq = 0, dirty = false,
        meter = SMBManager.StatsMeter.smbMeterNew(), since = now, last = smbAuthorityNewLast(),
        flushedAt = now, lastPushMs = 0, burst = false, resolveAt = 0,
        watchKills = smbAuthorityNumber(player, player.getZombieKills, 0),
        injuryAt = now, injurySig = smbAuthorityInjury(player)
    }
    if loaded then
        entry.meter, entry.weapons, entry.seq, entry.since = loaded.meter, loaded.weapons, loaded.seq, loaded.since
        entry.last = loaded.last
        SMBManager.StatsMeter.smbMeterRebase(entry.meter)
    end
    SMB_AUTH.byRef[ref] = entry
    return entry
end

local function smbAuthorityCurrentRef(player)
    if type(SMBManagerServerAdminEvents) ~= "table" or type(SMBManagerServerAdminEvents.smbCurrentRecord) ~= "function" then
        return nil
    end
    local reached, record = pcall(SMBManagerServerAdminEvents.smbCurrentRecord, player)
    if reached and type(record) == "table" and SMBManagerServerPlayerIdentity.smbValidCharacterRef(record.characterRef) then
        return record.characterRef
    end
    return nil
end

local function smbAuthorityEntryFor(player, now)
    local ref = SMB_AUTH.byPlayer[player]
    local entry = ref and SMB_AUTH.byRef[ref] or nil
    if entry and now < entry.resolveAt then
        return entry
    end
    if not entry and now < (SMB_AUTH.nextTry[player] or 0) then
        return nil
    end
    local deadOk, dead = pcall(player.isDead, player)
    if deadOk and dead == true then
        return entry
    end
    local current = smbAuthorityCurrentRef(player)
    if not current then
        SMB_AUTH.nextTry[player] = now + SMB_AUTH_RETRY_MS
        if entry then
            entry.resolveAt = now + SMB_AUTH_RETRY_MS
        end
        return entry
    end
    if entry and entry.ref ~= current then
        smbAuthorityRelease(player)
        entry = nil
    end
    if not entry then
        entry = smbAuthorityOpen(player, current, now)
        SMB_AUTH.byPlayer[player] = current
        SMB_AUTH.nextTry[player] = nil
    end
    entry.resolveAt = now + SMB_AUTH_RESOLVE_MS
    return entry
end

local function smbAuthoritySample(entry, player, now, paused)
    local alive = true
    local deadOk, dead = pcall(player.isDead, player)
    if deadOk and dead == true then
        alive = false
    end
    local vehicle = nil
    if type(player.getVehicle) == "function" then
        local reached, found = pcall(player.getVehicle, player)
        if reached then
            vehicle = found
        end
    end
    local vehicleX, vehicleY = nil, nil
    if vehicle then
        vehicleX = smbAuthorityNumber(vehicle, vehicle.getX, nil)
        vehicleY = smbAuthorityNumber(vehicle, vehicle.getY, nil)
    end
    local counted = SMBManager.StatsMeter.smbMeterSample(entry.meter, now,
        smbAuthorityNumber(player, player.getX, nil), smbAuthorityNumber(player, player.getY, nil),
        vehicleX, vehicleY, paused, alive, vehicle)
    if counted then
        entry.dirty = true
    end
end

local function smbAuthorityCadence(entry, player, now)
    local kills = smbAuthorityNumber(player, player.getZombieKills, entry.watchKills)
    if kills ~= entry.watchKills then
        entry.watchKills = kills
        entry.burst = true
    end
    if now - entry.injuryAt >= SMB_AUTH_INJURY_MS then
        entry.injuryAt = now
        local signature = smbAuthorityInjury(player)
        if signature ~= entry.injurySig then
            entry.injurySig = signature
            entry.burst = true
        end
    end
    local due = now - entry.lastPushMs >= SMB_AUTH_PUSH_MS
    if entry.burst and now - entry.lastPushMs >= SMB_AUTH_BURST_MS then
        due = true
    end
    if due then
        smbAuthorityPush(entry, player, now)
    end
    if entry.dirty and now - entry.flushedAt >= SMB_AUTH_FLUSH_MS then
        smbAuthorityFlush(entry, player, now)
    end
end

local function smbAuthorityTickPlayer(player, now, paused)
    local entry = smbAuthorityEntryFor(player, now)
    if not entry then
        return
    end
    smbAuthoritySample(entry, player, now, paused)
    local deadOk, dead = pcall(player.isDead, player)
    if deadOk and dead == true then
        return
    end
    smbAuthorityCadence(entry, player, now)
end

local function smbAuthoritySweep(online, now)
    local gone = {}
    for player in pairs(SMB_AUTH.byPlayer) do
        if not online[player] then
            gone[#gone + 1] = player
        end
    end
    for _, player in ipairs(gone) do
        smbAuthorityRelease(player)
    end
    local stale = {}
    for player in pairs(SMB_AUTH.nextTry) do
        if not online[player] then
            stale[#stale + 1] = player
        end
    end
    for _, player in ipairs(stale) do
        SMB_AUTH.nextTry[player] = nil
    end
    SMB_AUTH.lastSweepMs = now
end

function SMB_AUTH.smbTick()
    if type(isServer) ~= "function" or not isServer() or type(getOnlinePlayers) ~= "function"
            or type(SMBManager) ~= "table" or type(SMBManager.StatsMeter) ~= "table" then
        return
    end
    local now = getTimestampMs()
    local paused = false
    if type(isGamePaused) == "function" then
        local reached, value = pcall(isGamePaused)
        paused = reached and value == true
    end
    local players = getOnlinePlayers()
    if not players then
        return
    end
    local sweeping = now - SMB_AUTH.lastSweepMs >= SMB_AUTH_SWEEP_MS
    local online = {}
    for index = 0, players:size() - 1 do
        local player = players:get(index)
        if player then
            online[player] = true
            local reached = pcall(smbAuthorityTickPlayer, player, now, paused)
            if not reached then
                SMB_AUTH.errors = SMB_AUTH.errors + 1
            end
        end
    end
    if sweeping then
        smbAuthoritySweep(online, now)
    end
end

local function smbAuthorityWeaponKind(weapon)
    if not weapon or type(weapon.getType) ~= "function" then
        return SMB_AUTH_UNARMED
    end
    local reached, kind = pcall(weapon.getType, weapon)
    if not reached or type(kind) ~= "string" or kind == "" then
        return SMB_AUTH_UNARMED
    end
    kind = string.gsub(kind, "[^%w_]", "_")
    return string.sub(kind, 1, 40)
end

local function smbAuthorityWeaponRow(entry, kind)
    local row = entry.weapons[kind]
    if row then
        return row
    end
    local count = 0
    for _ in pairs(entry.weapons) do
        count = count + 1
    end
    if count >= SMB_AUTH_WEAPON_LIMIT then
        return nil
    end
    row = {kills = 0, hits = 0}
    entry.weapons[kind] = row
    return row
end

local function smbAuthorityMark(victim, ref, kind, now)
    if SMB_AUTH.marks[victim] == nil then
        if SMB_AUTH.markCount >= SMB_AUTH_MARK_LIMIT then
            local kept, count = {}, 0
            for zombie, mark in pairs(SMB_AUTH.marks) do
                if now - mark.at <= SMB_AUTH_WEAPON_WINDOW_MS then
                    kept[zombie] = mark
                    count = count + 1
                end
            end
            if count >= SMB_AUTH_MARK_LIMIT then
                kept, count = {}, 0
            end
            SMB_AUTH.marks, SMB_AUTH.markCount = kept, count
        end
        SMB_AUTH.markCount = SMB_AUTH.markCount + 1
    end
    SMB_AUTH.marks[victim] = {ref = ref, kind = kind, at = now}
end

function SMB_AUTH.smbOnWeaponHit(wielder, victim, weapon, damage)
    local ref = wielder and SMB_AUTH.byPlayer[wielder] or nil
    local entry = ref and SMB_AUTH.byRef[ref] or nil
    if not entry or not victim then
        return
    end
    local reached, zombie = pcall(victim.isZombie, victim)
    if not reached or zombie ~= true then
        return
    end
    local kind = smbAuthorityWeaponKind(weapon)
    local row = smbAuthorityWeaponRow(entry, kind)
    if row then
        row.hits = row.hits + 1
        entry.dirty = true
    end
    smbAuthorityMark(victim, ref, kind, getTimestampMs())
end

function SMB_AUTH.smbOnZombieDead(zombie)
    local mark = zombie and SMB_AUTH.marks[zombie] or nil
    if not mark then
        return
    end
    SMB_AUTH.marks[zombie] = nil
    SMB_AUTH.markCount = math.max(0, SMB_AUTH.markCount - 1)
    if getTimestampMs() - mark.at > SMB_AUTH_WEAPON_WINDOW_MS then
        return
    end
    local entry = SMB_AUTH.byRef[mark.ref]
    if not entry then
        return
    end
    local burned, fire = pcall(zombie.isOnFire, zombie)
    local fell, fall = pcall(zombie.isKilledByFall, zombie)
    if (burned and fire == true) or (fell and fall == true) then
        return
    end
    local named, attacker = pcall(zombie.getAttackedBy, zombie)
    if named and attacker ~= nil and attacker ~= entry.player then
        return
    end
    local row = smbAuthorityWeaponRow(entry, mark.kind)
    if row then
        row.kills = row.kills + 1
        entry.dirty = true
    end
end

function SMB_AUTH.smbOnPlayerDeath(player)
    local ref = player and SMB_AUTH.byPlayer[player] or nil
    local entry = ref and SMB_AUTH.byRef[ref] or nil
    if not entry then
        return
    end
    pcall(smbAuthorityPush, entry, player, getTimestampMs())
    smbAuthorityRelease(player)
end

function SMB_AUTH.smbOnSave()
    local now = getTimestampMs()
    for _, entry in pairs(SMB_AUTH.byRef) do
        smbAuthorityFlush(entry, entry.player, now)
    end
end

function SMB_AUTH.smbQuery(ref)
    if type(SMBManager) ~= "table" or type(SMBManager.StatsMeter) ~= "table"
            or not SMBManagerServerPlayerIdentity.smbValidCharacterRef(ref) then
        return {ok = false, reason = "stats_character_invalid"}
    end
    local now = getTimestampMs()
    local entry = SMB_AUTH.byRef[ref]
    local snapshot, since, measuredAt, online = nil, nil, nil, false
    if entry then
        local deadOk, dead = pcall(entry.player.isDead, entry.player)
        if deadOk and dead ~= true then
            pcall(smbAuthorityRead, entry, entry.player, now)
        end
        snapshot = smbAuthorityCompose(entry.meter, entry.weapons, entry.last)
        since, measuredAt, online = entry.since, entry.last.at, true
    else
        local loaded = smbAuthorityLoad(ref)
        if not loaded then
            return {ok = false, reason = "stats_not_measured_yet"}
        end
        snapshot = smbAuthorityCompose(loaded.meter, loaded.weapons, loaded.last)
        since, measuredAt = loaded.since, loaded.last.at
    end
    snapshot.days = math.floor(snapshot.hours / 24)
    snapshot.hours = math.floor(snapshot.hours % 24)
    snapshot.infected = snapshot.infected and 1 or 0
    local events = {}
    for _, key in ipairs(SMB_AUTH_FIELDS) do
        local value = snapshot[key]
        if value ~= nil then
            events[#events + 1] = {sequence = #events + 1, action = "stats_snapshot", metric = key, value = value,
                timestampUtc = measuredAt, sinceUtc = since, ageMs = math.max(0, now - measuredAt), online = online,
                characterRef = ref, scope = "stats", relation = "target",
                authorityQuality = "server_measured", detail = tostring(value), result = "measured"}
        end
    end
    return {ok = true, events = events, count = #events, hasMore = false, characterRef = ref}
end

function SMB_AUTH.smbRegister()
    if SMB_AUTH.registered == true or type(isServer) ~= "function" or not isServer() or type(Events) ~= "table" then
        return
    end
    SMB_AUTH.registered = true
    local hooks = {
        {"OnTick", SMB_AUTH.smbTick}, {"OnWeaponHitCharacter", SMB_AUTH.smbOnWeaponHit},
        {"OnZombieDead", SMB_AUTH.smbOnZombieDead}, {"OnPlayerDeath", SMB_AUTH.smbOnPlayerDeath},
        {"OnCharacterDeath", SMB_AUTH.smbOnPlayerDeath}, {"OnSave", SMB_AUTH.smbOnSave},
        {"OnClientCommand", SMB_AUTH.smbOnClientCommand}
    }
    for _, hook in ipairs(hooks) do
        local event = Events[hook[1]]
        if event and type(event.Add) == "function" then
            event.Add(hook[2])
        end
    end
end

SMB_AUTH.smbRegister()
