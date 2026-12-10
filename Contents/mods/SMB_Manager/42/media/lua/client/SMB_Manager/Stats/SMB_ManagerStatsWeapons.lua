--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

if type(isServer) == "function" and isServer() then
    return
end

SMBManager = SMBManager or {} -- Shared client namespace for the ModSelector extension.
SMBManager.Stats = SMBManager.Stats or {} -- Telemetry surface of the clock display.

local SMB_WEAPON_TALLY = {} -- Per weapon type: kills, hits and damage taken by zombies.
local SMB_WEAPON_MARKED = {} -- Zombies already struck, mapped to the weapon that struck them.
local SMB_WEAPON_MARKS = 0 -- Marks currently held, so the table cannot grow without bound.
local SMB_WEAPON_MARK_LIMIT = 96 -- Marks kept before the whole set is dropped.
local SMB_WEAPON_NAME_MAX = 8 -- Letters the bottom line can carry, measured against the widest glyphs.
local SMB_WEAPON_UNARMED = "FIST" -- Shown when the kill landed with no weapon in hand.
local SMB_WEAPON_OTHER = "OTHER" -- Bucket of kills no weapon could be credited with, never a weapon.
local SMB_WEAPON_WORDS = {}
SMBManager.Stats.smbResetHooks = SMBManager.Stats.smbResetHooks or {}

local function smbWeaponRow(kind)
    local row = SMB_WEAPON_TALLY[kind]
    if not row then
        row = {kills = 0, hits = 0, damage = 0}
        SMB_WEAPON_TALLY[kind] = row
    end
    return row
end

local function smbWeaponIsPlayer(character)
    if not character or not character.getPlayerNum then
        return false
    end
    local reached, number = pcall(character.getPlayerNum, character)
    return reached and number == 0
end

local function smbWeaponKind(weapon)
    if not weapon or not weapon.getType then
        return SMB_WEAPON_UNARMED
    end
    local reached, kind = pcall(weapon.getType, weapon)
    if not reached or type(kind) ~= "string" or kind == "" then
        return SMB_WEAPON_UNARMED
    end
    return kind
end

local function smbWeaponMark(victim, kind)
    if SMB_WEAPON_MARKS >= SMB_WEAPON_MARK_LIMIT then
        SMB_WEAPON_MARKED = {}
        SMB_WEAPON_MARKS = 0
    end
    if SMB_WEAPON_MARKED[victim] == nil then
        SMB_WEAPON_MARKS = SMB_WEAPON_MARKS + 1
    end
    SMB_WEAPON_MARKED[victim] = kind
end

local function smbWeaponOnHit(wielder, victim, weapon, damage)
    if not smbWeaponIsPlayer(wielder) or not victim then
        return
    end
    local hostile, zombie = pcall(victim.isZombie, victim)
    if not hostile or not zombie then
        return
    end
    local kind = smbWeaponKind(weapon)
    local row = smbWeaponRow(kind)
    row.hits = row.hits + 1
    if type(damage) == "number" and damage > 0 then
        row.damage = row.damage + damage
    end
    smbWeaponMark(victim, kind)
end

local function smbWeaponAccident(zombie)
    local queimou, fogo = pcall(zombie.isOnFire, zombie)
    if queimou and fogo then
        return true
    end
    local caiu, queda = pcall(zombie.isKilledByFall, zombie)
    return caiu and queda == true
end

local function smbWeaponForget(zombie)
    if SMB_WEAPON_MARKED[zombie] == nil then
        return false
    end
    SMB_WEAPON_MARKED[zombie] = nil
    SMB_WEAPON_MARKS = math.max(0, SMB_WEAPON_MARKS - 1)
    return true
end

local function smbWeaponOnDead(zombie)
    if not zombie then
        return
    end
    local kind = SMB_WEAPON_MARKED[zombie]

    if not smbWeaponForget(zombie) then
        return
    end
    if smbWeaponAccident(zombie) then
        return
    end
    local row = smbWeaponRow(kind)
    row.kills = row.kills + 1
end

local function smbWeaponWord(kind)
    local last = kind
    for piece in string.gmatch(kind, "%u%l*") do
        last = piece
    end
    return last
end

local function smbWeaponCandidates(kind)
    local base = string.match(kind, "^[^_]+") or kind
    local pedacos = {}
    for piece in string.gmatch(base, "%u%l*") do
        pedacos[#pedacos + 1] = piece
    end
    local ordem = {}
    for i = #pedacos, 1, -1 do
        ordem[#ordem + 1] = pedacos[i]
    end
    ordem[#ordem + 1] = base
    return ordem
end

local function smbWeaponTranslate(family)
    local cache = SMB_WEAPON_WORDS[family]
    if cache ~= nil then
        return cache or nil
    end
    local resolved = false
    if type(getText) == "function" then

        local key = "UI_SMB_Manager_Weapon_"
            .. string.upper(string.sub(family, 1, 1))
            .. string.lower(string.sub(family, 2))
        local ok, text = pcall(getText, key)

        if ok and type(text) == "string" and text ~= "" and text ~= key then
            local limpo = string.upper(string.gsub(text, "[^%a]", ""))
            if limpo ~= "" and #limpo <= SMB_WEAPON_NAME_MAX then
                resolved = limpo
            end
        end
    end
    SMB_WEAPON_WORDS[family] = resolved
    return resolved or nil
end

local function smbWeaponLabel(kind)
    local traduzida = nil
    for _, candidata in ipairs(smbWeaponCandidates(kind)) do
        traduzida = smbWeaponTranslate(candidata)
        if traduzida then
            break
        end
    end
    if traduzida then

        return traduzida
    end
    local clean = string.upper(string.gsub(kind, "[^%a]", ""))
    if #clean > SMB_WEAPON_NAME_MAX then
        clean = string.upper(string.gsub(smbWeaponWord(kind), "[^%a]", ""))
    end
    if #clean > SMB_WEAPON_NAME_MAX then
        clean = string.sub(clean, 1, SMB_WEAPON_NAME_MAX)
    end
    if clean == "" then
        return SMB_WEAPON_UNARMED
    end
    return clean
end

function SMBManager.Stats.smbWeaponBest(weapons)
    local bestKind = nil
    local best = nil

    local fonte = weapons or SMB_WEAPON_TALLY
    for kind, row in pairs(fonte) do
        local melhor = kind ~= SMB_WEAPON_OTHER and (not best
            or row.kills > best.kills
            or (row.kills == best.kills and row.hits < best.hits)
            or (row.kills == best.kills and row.hits == best.hits
                and kind < bestKind))
        if melhor then
            bestKind = kind
            best = row
        end
    end
    if not best then
        return SMB_WEAPON_UNARMED, 0, 0
    end
    return smbWeaponLabel(bestKind), best.kills, best.hits
end

function SMBManager.Stats.smbWeaponVariety(weapons)
    local total = 0
    for kind in pairs(weapons or SMB_WEAPON_TALLY) do
        if kind ~= SMB_WEAPON_OTHER then
            total = total + 1
        end
    end
    return total
end

function SMBManager.Stats.smbWeaponDelta()
    local out = {}
    for kind, row in pairs(SMB_WEAPON_TALLY) do
        out[kind] = {kills = row.kills, hits = row.hits}
    end
    return out
end

function SMBManager.Stats.smbDeltaClearWeapons()
    SMB_WEAPON_TALLY = {}
end

local function smbWeaponForgetAll()
    SMB_WEAPON_TALLY = {}
    SMB_WEAPON_MARKED = {}
    SMB_WEAPON_MARKS = 0
end

table.insert(SMBManager.Stats.smbResetHooks, smbWeaponForgetAll)

Events.OnWeaponHitCharacter.Add(smbWeaponOnHit)
Events.OnZombieDead.Add(smbWeaponOnDead)
