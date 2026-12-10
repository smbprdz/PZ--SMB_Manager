--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

SMBManager = SMBManager or {} -- Shared namespace of the Manager extension.
SMBManager.StatsMeter = SMBManager.StatsMeter or {} -- One measuring code for solo play and the dedicated server.

local SMB_METER = SMBManager.StatsMeter -- Module table, filled below.
local SMB_METER_VERSION = 1 -- Version written first in every serialised line.
local SMB_METER_MAX_HITCH = 1.0 -- Most real seconds one sample may add to played time.
local SMB_METER_TELEPORT = 50 -- Tiles in one sample above which a step is a teleport.
local SMB_METER_SCALE = 1000 -- Fixed point factor of serialised distances and seconds.
local SMB_METER_SCALED = {"foot", "vehicle", "played"} -- Serialised fields stored times SCALE.
local SMB_METER_PLAIN = {"samples", "teleports", "dayKey", "dayStartKills", "bestDayKills", "lastKills", "xpDayKey"} -- Serialised whole numbers.

local function smbMeterIsNumber(value)
    return type(value) == "number" and value == value
        and value > -1e15 and value < 1e15
end

local function smbMeterRound(value)
    return math.floor(value + 0.5)
end

local function smbMeterSortedNames(map)
    local names = {}
    for name in pairs(map) do
        names[#names + 1] = name
    end
    table.sort(names)
    return names
end

local function smbMeterXpOrder(a, b)
    if a.xp ~= b.xp then
        return a.xp > b.xp
    end
    return a.perk < b.perk
end

function SMB_METER.smbMeterNew()
    return {
        foot = 0, vehicle = 0, played = 0, samples = 0, teleports = 0,
        lastX = nil, lastY = nil, lastVehicleX = nil, lastVehicleY = nil,
        lastAt = nil, inVehicle = false, lastVehicleId = nil,
        dayKey = nil, dayStartKills = nil, bestDayKills = 0, lastKills = nil,
        xpDayKey = nil, xpStart = {}, xpNow = {}
    }
end

function SMB_METER.smbMeterRebase(state)
    if type(state) ~= "table" then
        return
    end
    state.lastX = nil
    state.lastY = nil
    state.lastVehicleX = nil
    state.lastVehicleY = nil
    state.lastAt = nil
    state.inVehicle = false
    state.lastVehicleId = nil
end

function SMB_METER.smbMeterSample(state, nowMs, x, y, vehicleX, vehicleY,
        paused, alive, vehicleId)
    if type(state) ~= "table" or not smbMeterIsNumber(nowMs) then
        return false
    end
    local previous = state.lastAt
    state.lastAt = nowMs
    local inVehicle = smbMeterIsNumber(vehicleX) and smbMeterIsNumber(vehicleY)
    local onFoot = smbMeterIsNumber(x) and smbMeterIsNumber(y)
    local counting = not paused and alive and true or false
    local switched = inVehicle ~= (state.inVehicle == true)
        or (inVehicle and state.lastVehicleId ~= vehicleId)
    local step = nil
    if counting and previous and not switched then
        if inVehicle then
            if state.lastVehicleX ~= nil and state.lastVehicleY ~= nil then
                local dx = vehicleX - state.lastVehicleX
                local dy = vehicleY - state.lastVehicleY
                step = math.sqrt(dx * dx + dy * dy)
            end
        elseif onFoot and state.lastX ~= nil and state.lastY ~= nil then
            local dx = x - state.lastX
            local dy = y - state.lastY
            step = math.sqrt(dx * dx + dy * dy)
        end
    end
    state.lastX = onFoot and x or nil
    state.lastY = onFoot and y or nil
    state.lastVehicleX = inVehicle and vehicleX or nil
    state.lastVehicleY = inVehicle and vehicleY or nil
    state.inVehicle = inVehicle
    state.lastVehicleId = inVehicle and vehicleId or nil
    if not counting then
        return false
    end
    state.samples = state.samples + 1
    if previous then
        local seconds = (nowMs - previous) / 1000
        if seconds > 0 then
            state.played = state.played + math.min(seconds, SMB_METER_MAX_HITCH)
        end
    end
    if step then
        if step > SMB_METER_TELEPORT then
            state.teleports = state.teleports + 1
        elseif inVehicle then
            state.vehicle = state.vehicle + step
        else
            state.foot = state.foot + step
        end
    end
    return true
end

function SMB_METER.smbMeterDayKey(hoursSurvived)
    if not smbMeterIsNumber(hoursSurvived) or hoursSurvived < 0 then
        return 0
    end
    return math.floor(hoursSurvived / 24)
end

function SMB_METER.smbMeterDayRoll(state, dayKey, kills)
    if type(state) ~= "table" or not smbMeterIsNumber(dayKey)
            or not smbMeterIsNumber(kills) then
        return 0, type(state) == "table" and state.bestDayKills or 0
    end
    state.bestDayKills = state.bestDayKills or 0
    if state.dayKey == nil or state.dayStartKills == nil then
        state.dayKey = dayKey
        state.dayStartKills = kills
    elseif dayKey ~= state.dayKey then
        local closing = (state.lastKills or state.dayStartKills)
            - state.dayStartKills
        if closing > state.bestDayKills then
            state.bestDayKills = closing
        end
        local carried = state.lastKills
        if dayKey < state.dayKey or carried == nil or carried > kills then
            carried = kills
        end
        state.dayKey = dayKey
        state.dayStartKills = carried
    end
    if kills < state.dayStartKills then
        state.dayStartKills = kills
    end
    state.lastKills = kills
    local today = kills - state.dayStartKills
    if today > state.bestDayKills then
        state.bestDayKills = today
    end
    return today, state.bestDayKills
end

function SMB_METER.smbMeterXpSummary(state)
    local total, focusPerk, focusGain = 0, nil, 0
    local list = {}
    if type(state) ~= "table" or type(state.xpNow) ~= "table"
            or type(state.xpStart) ~= "table" then
        return total, focusPerk, focusGain, list
    end
    for _, name in ipairs(smbMeterSortedNames(state.xpNow)) do
        local gain = math.max(0, state.xpNow[name]
            - (state.xpStart[name] or state.xpNow[name]))
        if gain > 0 then
            total = total + gain
            list[#list + 1] = {perk = name, xp = gain}
        end
    end
    table.sort(list, smbMeterXpOrder)
    if list[1] then
        focusPerk, focusGain = list[1].perk, list[1].xp
    end
    return total, focusPerk, focusGain, list
end

function SMB_METER.smbMeterXpDay(state, dayKey, perkName, xpNow)
    if type(state) ~= "table" or not smbMeterIsNumber(dayKey)
            or type(perkName) ~= "string" or perkName == ""
            or not smbMeterIsNumber(xpNow) then
        return SMB_METER.smbMeterXpSummary(state)
    end
    state.xpStart = state.xpStart or {}
    state.xpNow = state.xpNow or {}
    if state.xpDayKey ~= dayKey then
        if state.xpDayKey ~= nil then
            local start = {}
            for name, value in pairs(state.xpNow) do
                start[name] = value
            end
            state.xpStart = start
        end
        state.xpDayKey = dayKey
    end
    if state.xpStart[perkName] == nil then
        state.xpStart[perkName] = xpNow
    end
    state.xpNow[perkName] = xpNow
    return SMB_METER.smbMeterXpSummary(state)
end

function SMB_METER.smbMeterSerialize(state)
    if type(state) ~= "table" then
        return nil
    end
    local parts = {"v=" .. tostring(SMB_METER_VERSION)}
    for _, name in ipairs(SMB_METER_SCALED) do
        local value = tonumber(state[name]) or 0
        parts[#parts + 1] = name .. "="
            .. string.format("%d", smbMeterRound(value * SMB_METER_SCALE))
    end
    for _, name in ipairs(SMB_METER_PLAIN) do
        local value = state[name]
        if smbMeterIsNumber(value) then
            parts[#parts + 1] = name .. "="
                .. string.format("%d", math.floor(value))
        end
    end
    for _, prefix in ipairs({"xpStart", "xpNow"}) do
        local map = state[prefix]
        if type(map) == "table" then
            for _, name in ipairs(smbMeterSortedNames(map)) do
                if type(name) == "string" and string.match(name, "^[%w]+$")
                        and smbMeterIsNumber(map[name]) then
                    parts[#parts + 1] = (prefix == "xpStart" and "xs_" or "xn_")
                        .. name .. "=" .. string.format("%d",
                            math.floor(map[name]))
                end
            end
        end
    end
    return table.concat(parts, "|")
end

function SMB_METER.smbMeterParse(text)
    if type(text) ~= "string" or text == "" then
        return nil
    end
    local state = SMB_METER.smbMeterNew()
    local scaled, plain = {}, {}
    for _, name in ipairs(SMB_METER_SCALED) do
        scaled[name] = true
    end
    for _, name in ipairs(SMB_METER_PLAIN) do
        plain[name] = true
    end
    local version = nil
    for piece in string.gmatch(text, "[^|]+") do
        local key, raw = string.match(piece, "^([%w_]+)=(.*)$")
        if not key or not string.match(raw, "^%-?%d+$") then
            return nil
        end
        local value = tonumber(raw)
        if not smbMeterIsNumber(value) then
            return nil
        end
        if key == "v" then
            version = value
        elseif scaled[key] then
            if value < 0 then
                return nil
            end
            state[key] = value / SMB_METER_SCALE
        elseif plain[key] then
            if value < 0 then
                return nil
            end
            state[key] = value
        elseif string.match(key, "^xs_[%w]+$") then
            state.xpStart[string.sub(key, 4)] = value
        elseif string.match(key, "^xn_[%w]+$") then
            state.xpNow[string.sub(key, 4)] = value
        end
    end
    if version ~= SMB_METER_VERSION then
        return nil
    end
    return state
end
