--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

SMBManager = SMBManager or {} -- Shared client namespace for the Manager.
SMBManager.Stats = SMBManager.Stats or {} -- Statistics product surface.

local SMB_HISTORY_SCHEMA = 1 -- Version of the annual derived projection.
local SMB_HISTORY_FRAME_MS = 3 -- Milliseconds granted to projection work per frame.
local SMB_HISTORY_FRAME_LIMIT = 16 -- Maximum shard reads attempted in one frame.
local SMB_HISTORY_JOB = nil -- Projection job for the life currently inspected.

local function smbHistoryText(value)
    return '"' .. string.gsub(tostring(value or ""), '[\\"]', "\\%0") .. '"'
end

local function smbHistoryInteger(value)
    if tonumber(value) == nil then
        return "null"
    end
    return tostring(math.floor(tonumber(value)))
end

local function smbHistoryNumber(json, name)
    return tonumber(string.match(json or "",
        '"' .. name .. '"%s*:%s*(%-?%d+)'))
end

local function smbHistoryObject(json, name)
    return string.match(json or "", '"' .. name .. '"%s*:%s*({.-})')
end

local function smbHistoryArray(json, name)
    return string.match(json or "", '"' .. name .. '"%s*:%s*(%[.-%])')
end

local function smbHistoryObjectSum(json, name)
    local body = smbHistoryObject(json, name)
    if not body then
        return nil
    end
    local total = 0
    for value in string.gmatch(body, ':%s*(%-?%d+)') do
        total = total + (tonumber(value) or 0)
    end
    return total
end

local function smbHistoryArrayCount(json, name, field)
    local body = smbHistoryArray(json, name)
    if not body then
        return nil
    end
    local count = 0
    for _ in string.gmatch(body, '"' .. field .. '"%s*:') do
        count = count + 1
    end
    return count
end

local function smbHistoryDaySort(a, b)
    local aDay = tonumber(a.survivalDay)
    local bDay = tonumber(b.survivalDay)
    if aDay ~= nil and bDay ~= nil and aDay ~= bDay then
        return aDay < bDay
    end
    if aDay ~= nil and bDay == nil then
        return true
    end
    if aDay == nil and bDay ~= nil then
        return false
    end
    return tostring(a.calendar or "") < tostring(b.calendar or "")
end

local function smbHistoryDayKey(day)
    local survivalDay = tonumber(day and day.survivalDay)
    return tostring(day and day.calendar or "") .. "|"
        .. (survivalDay and tostring(math.floor(survivalDay)) or "")
end

local function smbHistorySortDays(days)
    local count = #days
    local sorted = true
    for index = 2, count do
        if smbHistoryDaySort(days[index], days[index - 1]) then
            sorted = false
            break
        end
    end
    if sorted then
        return days
    end
    local source = days
    local target = {}
    local width = 1
    while width < count do
        for first = 1, count, width * 2 do
            local middle = math.min(first + width, count + 1)
            local last = math.min(first + width * 2 - 1, count)
            local left = first
            local right = middle
            for index = first, last do
                if left < middle and (right > last
                        or not smbHistoryDaySort(source[right], source[left])) then
                    target[index] = source[left]
                    left = left + 1
                else
                    target[index] = source[right]
                    right = right + 1
                end
            end
        end
        source, target = target, source
        width = width * 2
    end
    return source
end

local function smbHistoryDeduplicate(days)
    local byDay = {}
    for _, day in ipairs(days or {}) do
        if day.calendar and day.calendar ~= "" then
            byDay[smbHistoryDayKey(day)] = day
        end
    end
    local out = {}
    for _, day in pairs(byDay) do
        out[#out + 1] = day
    end
    return smbHistorySortDays(out)
end

local function smbHistoryTimeline(days)
    local candidates = {}
    local invalid = 0
    for _, day in ipairs(days or {}) do
        local survivalDay = tonumber(day and day.survivalDay)
        if day and type(day.calendar) == "string"
                and string.match(day.calendar, "^%d%d%d%d%-%d%d%-%d%d$")
                and survivalDay ~= nil and survivalDay >= 0 then
            candidates[#candidates + 1] = day
        else
            invalid = invalid + 1
        end
    end
    candidates = smbHistorySortDays(candidates)
    local ordered = {}
    local previousKey = nil
    for _, day in ipairs(candidates) do
        local key = tostring(math.floor(tonumber(day.survivalDay)))
        local previous = ordered[#ordered]
        if key ~= previousKey then
            ordered[#ordered + 1] = day
            previousKey = key
        elseif previous.calendar == day.calendar then
            if day.current or not previous.current then
                ordered[#ordered] = day
            end
        else
            invalid = invalid + 1
            if previous.current and not day.current then
                ordered[#ordered] = day
            end
        end
    end
    local timeline = {}
    local lastCalendar = nil
    for _, day in ipairs(ordered) do
        if lastCalendar and day.calendar < lastCalendar then
            invalid = invalid + 1
        else
            timeline[#timeline + 1] = day
            lastCalendar = day.calendar
        end
    end
    return timeline, invalid
end

function SMBManager.Stats.smbHistoryDay(raw)
    local body = string.match(raw or "",
        '"day"%s*:%s*({.*})%s*}%s*$') or raw or ""
    local calendar = string.match(body, '"calendar"%s*:%s*"([^\"]+)"')
    if not calendar then
        return nil
    end
    return {
        calendar = calendar,
        survivalDay = smbHistoryNumber(body, "survivalDay"),
        kills = smbHistoryNumber(body, "kills"),
        metres = smbHistoryNumber(body, "metres"),
        vehicleMetres = smbHistoryNumber(body, "vehicleMetres"),
        realSeconds = smbHistoryNumber(body, "realSeconds"),
        xp = smbHistoryObjectSum(body, "xpByPerk"),
        levelUps = smbHistoryArrayCount(body, "levelUps", "perk"),
        actions = smbHistoryObjectSum(body, "actions"),
    }
end

local function smbHistoryEncodeDay(day)
    return '{"calendar":' .. smbHistoryText(day.calendar)
        .. ',"survivalDay":' .. smbHistoryInteger(day.survivalDay)
        .. ',"kills":' .. smbHistoryInteger(day.kills)
        .. ',"metres":' .. smbHistoryInteger(day.metres)
        .. ',"vehicleMetres":' .. smbHistoryInteger(day.vehicleMetres)
        .. ',"realSeconds":' .. smbHistoryInteger(day.realSeconds)
        .. ',"xp":' .. smbHistoryInteger(day.xp)
        .. ',"levelUps":' .. smbHistoryInteger(day.levelUps)
        .. ',"actions":' .. smbHistoryInteger(day.actions) .. '}'
end

function SMBManager.Stats.smbHistoryRollupEncode(characterId, worldId,
        branchId, year, sourceCount, days)
    if days == nil and type(sourceCount) == "table" then
        days = sourceCount
        sourceCount = year
        year = branchId
        branchId = nil
    end
    local ordered = smbHistoryDeduplicate(days)
    local encoded = {}
    for _, day in ipairs(ordered) do
        encoded[#encoded + 1] = smbHistoryEncodeDay(day)
    end
    local first = ordered[1] and ordered[1].calendar or ""
    local last = ordered[#ordered] and ordered[#ordered].calendar or ""
    return '{"schemaVersion":' .. tostring(SMB_HISTORY_SCHEMA)
        .. ',"projection":"annual-daily"'
        .. ',"characterId":' .. smbHistoryText(characterId)
        .. ',"worldId":' .. smbHistoryText(worldId)
        .. (branchId and ',"branchId":' .. smbHistoryText(branchId) or "")
        .. ',"year":' .. smbHistoryText(year)
        .. ',"sourceCount":' .. tostring(math.max(0,
            math.floor(tonumber(sourceCount) or #ordered)))
        .. ',"firstCalendar":' .. smbHistoryText(first)
        .. ',"lastCalendar":' .. smbHistoryText(last)
        .. ',"days":[' .. table.concat(encoded, ",") .. ']}'
end

function SMBManager.Stats.smbHistoryRollupDecode(json)
    if type(json) ~= "string" or not string.find(json,
            '"projection"%s*:%s*"annual%-daily"') then
        return nil
    end
    local body = string.match(json, '"days"%s*:%s*(%[.-%])')
    if not body then
        return nil
    end
    local days = {}
    for raw in string.gmatch(body, '({.-})') do
        local calendar = string.match(raw, '"calendar"%s*:%s*"([^\"]+)"')
        if calendar then
            days[#days + 1] = {
                calendar = calendar,
                survivalDay = smbHistoryNumber(raw, "survivalDay"),
                kills = smbHistoryNumber(raw, "kills"),
                metres = smbHistoryNumber(raw, "metres"),
                vehicleMetres = smbHistoryNumber(raw, "vehicleMetres"),
                realSeconds = smbHistoryNumber(raw, "realSeconds"),
                xp = smbHistoryNumber(raw, "xp"),
                levelUps = smbHistoryNumber(raw, "levelUps"),
                actions = smbHistoryNumber(raw, "actions"),
            }
        end
    end
    return {
        characterId = string.match(json,
            '"characterId"%s*:%s*"([^\"]+)"'),
        worldId = string.match(json, '"worldId"%s*:%s*"([^\"]+)"'),
        branchId = string.match(json, '"branchId"%s*:%s*"([^\"]+)"'),
        year = string.match(json, '"year"%s*:%s*"([^\"]+)"'),
        sourceCount = smbHistoryNumber(json, "sourceCount") or 0,
        firstCalendar = string.match(json,
            '"firstCalendar"%s*:%s*"([^\"]*)"') or "",
        lastCalendar = string.match(json,
            '"lastCalendar"%s*:%s*"([^\"]*)"') or "",
        days = smbHistoryDeduplicate(days),
    }
end

local function smbHistoryRollupKey(characterId, year, branchId)
    if type(characterId) ~= "string" or characterId == ""
            or type(year) ~= "string" or not string.match(year, "^%d%d%d%d$") then
        return nil
    end
    return branchId and "rollups/" .. branchId .. "/" .. characterId
        .. "/" .. year or "rollups/" .. characterId .. "/" .. year
end

local function smbHistoryRuntimeRead(key)
    if type(SMBManager.smbRuntimeInvoke) ~= "function" or not key then
        return nil, false
    end
    local ok, json = SMBManager.smbRuntimeInvoke("smbManagerStatsRead", key)
    return ok and type(json) == "string" and json or nil, ok == true
end

local function smbHistoryRuntimeWrite(key, json)
    if type(SMBManager.smbRuntimeInvoke) ~= "function" or not key then
        return false
    end
    local ok = SMBManager.smbRuntimeInvoke("smbManagerStatsWrite", key, json)
    return ok == true
end

local function smbHistoryRuntimeList(prefix)
    if type(SMBManager.smbRuntimeInvoke) ~= "function" then
        return {}, false
    end
    local ok, text = SMBManager.smbRuntimeInvoke("smbManagerStatsList", prefix)
    if not ok or type(text) ~= "string" then
        return {}, false
    end
    local keys = {}
    for key in string.gmatch(text, "[^\n]+") do
        keys[#keys + 1] = key
    end
    table.sort(keys)
    return keys, true
end

local function smbHistoryKeyCalendar(key)
    return string.match(key or "", "(%d%d%d%d%-%d%d%-%d%d)") or ""
end

function SMBManager.Stats.smbHistoryMergeDays(characterId, worldId, branchId,
        rawDays)
    if rawDays == nil and type(branchId) == "table" then
        rawDays = branchId
        branchId = nil
    end
    local grouped = {}
    for _, raw in ipairs(rawDays or {}) do
        local day = SMBManager.Stats.smbHistoryDay(raw)
        local year = day and string.match(day.calendar, "^(%d%d%d%d)") or nil
        if not day or not year then
            return false
        end
        grouped[year] = grouped[year] or {}
        grouped[year][#grouped[year] + 1] = day
    end
    for year, additions in pairs(grouped) do
        local key = smbHistoryRollupKey(characterId, year, branchId)
        local existing = smbHistoryRuntimeRead(key)
        local decoded = SMBManager.Stats.smbHistoryRollupDecode(existing or "")
        local days = decoded and decoded.days or {}
        for _, day in ipairs(additions) do
            days[#days + 1] = day
        end
        days = smbHistoryDeduplicate(days)
        local json = SMBManager.Stats.smbHistoryRollupEncode(characterId,
            worldId, branchId, year, #days, days)
        if not smbHistoryRuntimeWrite(key, json) then
            return false
        end
    end
    return true
end

local function smbHistoryRecordYears(json)
    local years = {}
    local found = {}
    local body = string.match(json or "", '"historyYears"%s*:%s*(%[.-%])')
        or "[]"
    for year in string.gmatch(body, '"(%d%d%d%d)"') do
        found[year] = true
    end
    local current = string.match(json or "",
        '"currentDay"%s*:%s*{[^}]-"calendar"%s*:%s*"(%d%d%d%d)%-')
    if current then
        found[current] = true
    end
    for year in pairs(found) do
        years[#years + 1] = year
    end
    table.sort(years)
    return years
end

local function smbHistoryAppend(target, source)
    for _, value in ipairs(source or {}) do
        target[#target + 1] = value
    end
end

local function smbHistoryJobFinish()
    if not SMB_HISTORY_JOB then
        return
    end
    if SMB_HISTORY_JOB.currentDay then
        SMB_HISTORY_JOB.days[#SMB_HISTORY_JOB.days + 1]
            = SMB_HISTORY_JOB.currentDay
    end
    SMB_HISTORY_JOB.days = smbHistoryDeduplicate(SMB_HISTORY_JOB.days)
    SMB_HISTORY_JOB.status = "ready"
    SMB_HISTORY_JOB.completed = SMB_HISTORY_JOB.total
end

function SMBManager.Stats.smbHistoryRequest(recordKey, json)
    local characterId = string.match(json or "",
        '"characterId"%s*:%s*"([^\"]+)"')
    local worldId = string.match(json or "",
        '"worldId"%s*:%s*"([^\"]+)"') or ""
    local branchId = string.match(json or "",
        '"branchId"%s*:%s*"([^\"]+)"')
    if not characterId then
        SMB_HISTORY_JOB = {status = "unavailable", days = {}, total = 0,
            completed = 0, recordKey = recordKey}
        return false
    end
    local currentRaw = string.match(json or "",
        '"currentDay"%s*:%s*({.*})%s*,%s*"recentDays"')
    local currentDay = SMBManager.Stats.smbHistoryDay(currentRaw)
    if currentDay then
        currentDay.current = true
    end
    local job = {
        status = "building",
        recordKey = recordKey,
        characterId = characterId,
        worldId = worldId,
        branchId = branchId,
        currentDay = currentDay,
        days = {},
        tasks = {},
        taskIndex = 1,
        completed = 0,
        total = 0,
    }
    for _, year in ipairs(smbHistoryRecordYears(json)) do
        local prefix = branchId and "history/" .. branchId .. "/"
            .. characterId .. "/" .. year .. "/" or "history/"
            .. characterId .. "/" .. year .. "/"
        local keys, listed = smbHistoryRuntimeList(prefix)
        if listed and branchId and #keys == 0 then
            keys, listed = smbHistoryRuntimeList("history/" .. characterId
                .. "/" .. year .. "/")
        end
        if not listed then
            job.status = "unavailable"
            SMB_HISTORY_JOB = job
            return false
        end
        local first = smbHistoryKeyCalendar(keys[1])
        local last = smbHistoryKeyCalendar(keys[#keys])
        local rollupJson = smbHistoryRuntimeRead(
            smbHistoryRollupKey(characterId, year, branchId))
        if not rollupJson and branchId then
            rollupJson = smbHistoryRuntimeRead(
                smbHistoryRollupKey(characterId, year))
        end
        local rollup = SMBManager.Stats.smbHistoryRollupDecode(rollupJson or "")
        job.total = job.total + #keys
        if #keys == 0 then
        elseif rollup and rollup.sourceCount == #keys
                and rollup.firstCalendar == first
                and rollup.lastCalendar == last then
            smbHistoryAppend(job.days, rollup.days)
            job.completed = job.completed + #keys
        else
            job.tasks[#job.tasks + 1] = {
                year = year,
                keys = keys,
                index = 1,
                days = {},
                firstCalendar = first,
                lastCalendar = last,
            }
        end
    end
    SMB_HISTORY_JOB = job
    if #job.tasks == 0 then
        smbHistoryJobFinish()
    end
    return true
end

local function smbHistoryTaskFinish(job, task)
    local key = smbHistoryRollupKey(job.characterId, task.year, job.branchId)
    local days = smbHistoryDeduplicate(task.days)
    local json = SMBManager.Stats.smbHistoryRollupEncode(job.characterId,
        job.worldId, job.branchId, task.year, #task.keys, days)
    if not smbHistoryRuntimeWrite(key, json) then
        job.status = "unavailable"
        return false
    end
    smbHistoryAppend(job.days, days)
    job.taskIndex = job.taskIndex + 1
    return true
end

function SMBManager.Stats.smbHistoryStep()
    local job = SMB_HISTORY_JOB
    if not job or job.status ~= "building" then
        return job and job.status or "idle"
    end
    local started = getTimestampMs()
    local operations = 0
    while operations < SMB_HISTORY_FRAME_LIMIT do
        local task = job.tasks[job.taskIndex]
        if not task then
            smbHistoryJobFinish()
            break
        end
        local key = task.keys[task.index]
        if not key then
            if not smbHistoryTaskFinish(job, task) then
                break
            end
        else
            local raw, read = smbHistoryRuntimeRead(key)
            local day = read and SMBManager.Stats.smbHistoryDay(raw) or nil
            if not day then
                job.status = "unavailable"
                break
            end
            task.days[#task.days + 1] = day
            task.index = task.index + 1
            job.completed = job.completed + 1
            operations = operations + 1
        end
        if operations > 0 and getTimestampMs() - started >= SMB_HISTORY_FRAME_MS then
            break
        end
    end
    return job.status
end

function SMBManager.Stats.smbHistoryState()
    return SMB_HISTORY_JOB
end

local function smbHistoryMetric(day, metric)
    if metric == "walk" then
        return day.metres
    end
    if metric == "vehicle" then
        return day.vehicleMetres
    end
    if metric == "realtime" then
        return day.realSeconds
    end
    if metric == "levelups" then
        return day.levelUps
    end
    if metric == "actions" then
        return day.actions
    end
    if metric == "xp" then
        return day.xp
    end
    return day.kills
end

local function smbHistoryPeriodAccept(day, period, maximum)
    local count = tonumber(string.match(period or "", "^last:(%d+)$"))
    if count then
        return day.survivalDay ~= nil
            and day.survivalDay >= math.max(0, maximum - count + 1)
    end
    local year = string.match(period or "", "^year:(%d%d%d%d)$")
    if year then
        return string.sub(day.calendar or "", 1, 4) == year
    end
    return period == "lifetime"
end

function SMBManager.Stats.smbHistorySeries(days, period, metric, maxBuckets)
    local timeline, invalid = smbHistoryTimeline(days)
    local maximum = 0
    for _, day in ipairs(timeline) do
        maximum = math.max(maximum, tonumber(day.survivalDay) or 0)
    end
    local selected = {}
    for _, day in ipairs(timeline) do
        if smbHistoryPeriodAccept(day, period, maximum) then
            selected[#selected + 1] = day
        end
    end
    local minimum = nil
    local upper = nil
    for _, day in ipairs(selected) do
        if day.survivalDay ~= nil then
            minimum = math.min(minimum or day.survivalDay, day.survivalDay)
            upper = math.max(upper or day.survivalDay, day.survivalDay)
        end
    end
    local count = tonumber(string.match(period or "", "^last:(%d+)$"))
    if count and #timeline > 0 then
        minimum = math.max(0, maximum - count + 1)
        upper = maximum
    end
    local span = minimum and upper and math.max(1, upper - minimum + 1) or 0
    local limit = math.max(1, math.floor(tonumber(maxBuckets) or 120))
    local step = span > 0 and math.max(1, math.ceil(span / limit)) or 1
    local bucketCount = span > 0 and math.ceil(span / step) or 0
    local buckets = {}
    for index = 1, bucketCount do
        local fromDay = minimum + (index - 1) * step
        buckets[index] = {
            fromDay = fromDay,
            toDay = math.min(upper, fromDay + step - 1),
            value = nil,
            available = false,
            recorded = 0,
            missing = 0,
            current = false,
        }
    end
    local total = 0
    local available = 0
    local best = nil
    for _, day in ipairs(selected) do
        local value = smbHistoryMetric(day, metric)
        if day.survivalDay ~= nil and bucketCount > 0 then
            local index = math.floor((day.survivalDay - minimum) / step) + 1
            local bucket = buckets[index]
            if bucket then
                bucket.recorded = bucket.recorded + 1
                bucket.current = bucket.current or day.current == true
                bucket.firstCalendar = bucket.firstCalendar or day.calendar
                bucket.lastCalendar = day.calendar
                if value ~= nil then
                    bucket.value = (bucket.value or 0) + value
                    bucket.available = true
                end
            end
        end
        if value ~= nil then
            total = total + value
            available = available + 1
            best = math.max(best or value, value)
        end
    end
    for _, bucket in ipairs(buckets) do
        local bucketDays = bucket.toDay - bucket.fromDay + 1
        bucket.missing = math.max(0, bucketDays - bucket.recorded)
    end
    local missing = math.max(0, span - #selected)
    return buckets, {
        recorded = #selected,
        available = available,
        periodDays = span,
        total = available > 0 and total or nil,
        average = available > 0 and total / available or nil,
        best = best,
        missing = missing,
        invalid = invalid,
        complete = span > 0 and missing == 0 and invalid == 0,
        coverage = span > 0 and math.min(100,
            math.floor(#selected * 100 / span + 0.5)) or nil,
        metricCoverage = span > 0 and math.min(100,
            math.floor(available * 100 / span + 0.5)) or nil,
        firstCalendar = selected[1] and selected[1].calendar or nil,
        lastCalendar = selected[#selected] and selected[#selected].calendar or nil,
    }
end
