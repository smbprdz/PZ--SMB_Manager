--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

require "ISUI/ISPanelJoypad"
require "ISUI/ISScrollingListBox"
require "ISUI/ISLabel"
require "ISUI/ISComboBox"
require "ISUI/ISButton"
require "SMB_Manager/Stats/SMB_ManagerStatsViewModel"
require "SMB_Manager/Stats/SMB_ManagerStatsHistory"
require "SMB_Manager/Stats/SMB_ManagerStatsChart"
require "SMB_Manager/Stats/SMB_ManagerStatsWidgets"

SMBManager = SMBManager or {} -- Shared client namespace for the Manager.
SMBManager.Stats = SMBManager.Stats or {} -- Statistics product surface.

local SMB_DASH_SPACING = 10 -- Vanilla options-screen spacing.
local SMB_DASH_SMALL = getTextManager():getFontHeight(UIFont.Small) -- Vanilla small font height.
local SMB_DASH_MEDIUM = getTextManager():getFontHeight(UIFont.Medium) -- Vanilla medium font height.
local SMB_DASH_ROW = SMB_DASH_MEDIUM + SMB_DASH_SMALL + 14 -- Two-line life row.
local SMB_DASH_WEAPON_ROW = SMB_DASH_SMALL * 2 + 16 -- Weapon label, numbers and proportion bar.
local SMB_DASH_SESSION_PAGE = 20 -- Maximum session files read for one visible page.
local SMB_DASH_VIEW = SMBManager.Stats.ViewModel -- Pure record interpretation.
local SMB_DASH_SURVIVAL_DEFAULT = "last:30" -- Initial period of the survival chart.
local SMB_DASH_FILTER_ORANGE = {r = 0.9, g = 0.45, b = 0.0} -- Vanilla selection accent.

local SMB_DASH_OVERVIEW_MODES = { -- Analytical views available in Overview.
    {data = "life", key = "UI_SMB_Manager_StatsOverviewModeLife"},
    {data = "pace", key = "UI_SMB_Manager_StatsOverviewModePace"},
    {data = "world", key = "UI_SMB_Manager_StatsOverviewModeWorld"},
}

local SMB_DASH_COMBAT_METRICS = { -- Denominators available in Combat.
    {data = "kills", key = "UI_SMB_Manager_StatsMetricShortKills"},
    {data = "hits", key = "UI_SMB_Manager_StatsCombatMetricHits"},
    {data = "efficiency", key = "UI_SMB_Manager_StatsCombatMetricEfficiency"},
}

local SMB_DASH_COMBAT_SCOPES = { -- Weapon subsets available in Combat.
    {data = "all", key = "UI_SMB_Manager_StatsCombatScopeAll"},
    {data = "credited", key = "UI_SMB_Manager_StatsCombatScopeCredited"},
    {data = "no_kills", key = "UI_SMB_Manager_StatsCombatScopeNoKills"},
}

local SMB_DASH_PROGRESS_MODES = { -- Analytical views available in Progression.
    {data = "level", key = "UI_SMB_Manager_StatsProgressModeLevel"},
    {data = "total_xp", key = "UI_SMB_Manager_StatsProgressModeTotalXp"},
    {data = "today_xp", key = "UI_SMB_Manager_StatsProgressModeTodayXp"},
    {data = "history", key = "UI_SMB_Manager_StatsProgressModeHistory"},
}

local SMB_DASH_PROGRESS_METRICS = { -- Historical metrics available in Progression.
    {data = "xp", key = "UI_SMB_Manager_StatsProgressMetricXp"},
    {data = "levelups", key = "UI_SMB_Manager_StatsProgressMetricLevelUps"},
}

local SMB_DASH_BODY_MODES = { -- Snapshot views available in Body.
    {data = "state", key = "UI_SMB_Manager_StatsBodyModeState"},
    {data = "injuries", key = "UI_SMB_Manager_StatsBodyModeInjuries"},
    {data = "nutrition", key = "UI_SMB_Manager_StatsBodyModeNutrition"},
}

local SMB_DASH_ACTIVITY_MODES = { -- Current and historical Activity views.
    {data = "today", key = "UI_SMB_Manager_StatsActivityModeToday"},
    {data = "actions", key = "UI_SMB_Manager_StatsActivityModeActions"},
    {data = "levelups", key = "UI_SMB_Manager_StatsActivityModeLevelUps"},
}

local SMB_DASH_SESSION_METRICS = { -- Comparable values available per session.
    {data = "duration", key = "UI_SMB_Manager_StatsSessionMetricDuration"},
    {data = "kills", key = "UI_SMB_Manager_StatsSessionMetricKills"},
    {data = "walk", key = "UI_SMB_Manager_StatsSessionMetricWalk"},
    {data = "vehicle", key = "UI_SMB_Manager_StatsSessionMetricVehicle"},
}

local SMB_DASH_SESSION_SCOPES = { -- Session states available as filters.
    {data = "all", key = "UI_SMB_Manager_StatsSessionScopeAll"},
    {data = "open", key = "UI_SMB_Manager_StatsSessionScopeOpen"},
    {data = "closed", key = "UI_SMB_Manager_StatsSessionScopeClosed"},
    {data = "death", key = "UI_SMB_Manager_StatsSessionScopeDeath"},
}

local SMB_DASH_SURVIVAL_PERIODS = { -- Shared game-day periods for timelines.
    {data = "last:7", key = "UI_SMB_Manager_StatsPeriodShort7"},
    {data = "last:30", key = "UI_SMB_Manager_StatsPeriodShort30"},
    {data = "last:180", key = "UI_SMB_Manager_StatsPeriodShort180"},
    {data = "last:365", key = "UI_SMB_Manager_StatsPeriodShort365"},
    {data = "year", key = "UI_SMB_Manager_StatsPeriodShortYear"},
    {data = "lifetime", key = "UI_SMB_Manager_StatsPeriodShortLifetime"},
}

local SMB_DASH_SURVIVAL_METRICS = { -- Metrics available in Survival.
    {data = "kills", key = "UI_SMB_Manager_StatsMetricShortKills"},
    {data = "walk", key = "UI_SMB_Manager_StatsMetricShortWalk"},
    {data = "vehicle", key = "UI_SMB_Manager_StatsMetricShortVehicle"},
    {data = "realtime", key = "UI_SMB_Manager_StatsMetricShortRealTime"},
    {data = "xp", key = "UI_SMB_Manager_StatsMetricShortXp"},
}

SMBManager.Stats.Dashboard = ISPanelJoypad:derive("SMBManagerStatsDashboard") -- Dense statistics dashboard inside vanilla options.

local function smbDashMetric(json, name)
    local value = string.match(json or "",
        '"' .. name .. '"%s*:%s*{[^}]-"value"%s*:%s*(%-?%d+)')
    return tonumber(value), value ~= nil
end

local function smbDashAvailable(value, available)
    if not available or value == nil then
        return getText("UI_SMB_Manager_NotAvailable")
    end
    return tostring(value)
end

local function smbDashUnit(value, singularKey, pluralKey)
    return tonumber(value) == 1 and getText(singularKey)
        or getText(pluralKey)
end

local function smbDashGameDuration(hours, available)
    if not available or tonumber(hours) == nil then
        return getText("UI_SMB_Manager_NotAvailable")
    end
    local total = math.max(0, math.floor(tonumber(hours)))
    return getText("UI_SMB_Manager_StatsSurvivalDuration",
        math.floor(total / 24), total % 24)
end

local function smbDashCompactTime(seconds, available)
    if not available or tonumber(seconds) == nil then
        return getText("UI_SMB_Manager_NotAvailable")
    end
    local total = math.max(0, math.floor(tonumber(seconds)))
    local hours = math.floor(total / 3600)
    local minutes = math.floor((total % 3600) / 60)
    if hours > 0 then
        return tostring(hours) .. "h " .. tostring(minutes) .. "m"
    end
    if minutes > 0 then
        return tostring(minutes) .. "m " .. tostring(total % 60) .. "s"
    end
    return tostring(total) .. "s"
end

local function smbDashDistance(metres, available)
    if not available or tonumber(metres) == nil then
        return getText("UI_SMB_Manager_NotAvailable")
    end
    local value = math.max(0, tonumber(metres))
    if value >= 1000 then
        return string.format("%.1f km", value / 1000)
    end
    return tostring(math.floor(value)) .. " m"
end

local function smbDashDate(calendar)
    local year, month, day = string.match(tostring(calendar or ""),
        "^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
    if not year then
        return getText("UI_SMB_Manager_NotAvailable")
    end
    return getText("UI_SMB_Manager_StatsDateLong", day, month, year)
end

local function smbDashPercent(value, available)
    if not available or tonumber(value) == nil then
        return getText("UI_SMB_Manager_NotAvailable")
    end
    return string.format("%.1f%%", tonumber(value))
end

local function smbDashArea(squareMetres, available)
    if not available or tonumber(squareMetres) == nil then
        return getText("UI_SMB_Manager_NotAvailable")
    end
    local value = math.max(0, tonumber(squareMetres))
    if value >= 1000000 then
        return string.format("%.2f km2", value / 1000000)
    end
    return tostring(math.floor(value)) .. " m2"
end

local function smbDashState(state)
    if state == "alive" then
        return getText("UI_SMB_Manager_StatsAlive")
    end
    if state == "dead" then
        return getText("UI_SMB_Manager_StatsDead")
    end
    return getText("UI_SMB_Manager_NotAvailable")
end

local function smbDashYesNo(value, available)
    if not available or value == nil then
        return getText("UI_SMB_Manager_NotAvailable")
    end
    return value and getText("UI_Yes") or getText("UI_No")
end

local function smbDashTrackedSource(calendar)
    if not calendar then
        return getText("UI_SMB_Manager_NotAvailable")
    end
    return getText("UI_SMB_Manager_StatsSourceTrackedSince",
        smbDashDate(calendar))
end

local function smbDashLifeName(life)
    if life.nome and life.nome ~= "" then
        return life.nome
    end
    return string.sub(life.characterId or "?", 1, 8)
end

local function smbDashMode(life)
    return life.raiz == "servers" and getText("UI_SMB_Manager_StatsServer")
        or getText("UI_SMB_Manager_StatsSolo")
end

local function smbDashLocalizedWeaponName(kind)
    local raw = tostring(kind or "")
    local normalized = string.lower(string.gsub(raw, "[^%a]", ""))
    if normalized == "fist" or normalized == "hands"
            or normalized == "barehands" then
        return getText("UI_SMB_Manager_Weapon_Hands")
    end
    if type(getItemNameFromFullType) == "function" and raw ~= "" then
        local candidates = {}
        if string.find(raw, ".", 1, true) then
            candidates[1] = raw
        else
            candidates[1] = "Base." .. raw
        end
        for _, candidate in ipairs(candidates) do
            local ok, value = pcall(getItemNameFromFullType, candidate)
            if ok and value and tostring(value) ~= ""
                    and tostring(value) ~= candidate
                    and tostring(value) ~= raw then
                return tostring(value)
            end
        end
    end
    return nil
end

local function smbDashWeaponName(kind)
    local localized = smbDashLocalizedWeaponName(kind)
    if localized then
        return localized
    end
    local name = tostring(kind or getText("UI_SMB_Manager_NotAvailable"))
    name = string.gsub(name, "^.-%.", "")
    name = string.gsub(name, "_", " ")
    name = string.gsub(name, "(%l)(%u)", "%1 %2")
    name = string.gsub(name, "(%a)(%d+)", "%1 %2")
    return name
end

local function smbDashFitText(text, font, width)
    local fitted = tostring(text or "")
    if width <= 0 or getTextManager():MeasureStringX(font, fitted) <= width then
        return fitted
    end
    while #fitted > 1
            and getTextManager():MeasureStringX(font, fitted .. "...") > width do
        fitted = string.sub(fitted, 1, #fitted - 1)
    end
    return fitted .. "..."
end

local function smbDashLifeDraw(list, y, item)
    return list.smbDashboard:smbDrawLife(y, item)
end

local function smbDashWeaponDraw(list, y, item)
    return list.smbDashboard:smbDrawWeapon(y, item)
end

local function smbDashPrettyName(value)
    local name = tostring(value or "")
    name = string.gsub(name, "_", " ")
    name = string.gsub(name, "(%l)(%u)", "%1 %2")
    return name
end

local function smbDashPerkName(value)
    if type(SMBManager.Stats.smbPerkLabel) == "function" then
        local label = SMBManager.Stats.smbPerkLabel(value)
        if label and label ~= "" then
            return label
        end
    end
    return smbDashPrettyName(value)
end

local function smbDashActionName(value)
    local name = tostring(value or "")
    name = string.gsub(name, "^.-%.", "")
    name = string.gsub(name, "^IS", "")
    return smbDashPrettyName(name)
end

local function smbDashDecimal(value)
    if tonumber(value) == nil then
        return getText("UI_SMB_Manager_NotAvailable")
    end
    return string.format("%.1f", tonumber(value))
end

local function smbDashHistoryYears(json)
    return SMB_DASH_VIEW.smbHistoryYears(json)
end

local function smbDashSectionLabel(key)
    return getText("UI_SMB_Manager_StatsSection_" .. key)
end

local function smbDashSeriesValue(value, metric)
    if tonumber(value) == nil then
        return getText("UI_SMB_Manager_NotAvailable")
    end
    if metric == "realtime" then
        return smbDashCompactTime(value, true)
    end
    if metric == "walk" or metric == "vehicle" then
        return smbDashDistance(value, true)
    end
    local number = tonumber(value)
    if math.floor(number) == number then
        return tostring(math.floor(number))
    end
    return smbDashDecimal(number)
end

local function smbDashMetricLabel(metric)
    local suffix = metric == "walk" and "Walk"
        or metric == "vehicle" and "Vehicle"
        or metric == "realtime" and "RealTime"
        or metric == "xp" and "Xp" or "Kills"
    return getText("UI_SMB_Manager_StatsMetric" .. suffix)
end

local function smbDashCombatScopeLabel(scope)
    if scope == "credited" then
        return getText("UI_SMB_Manager_StatsCombatScopeCredited")
    end
    if scope == "no_kills" then
        return getText("UI_SMB_Manager_StatsCombatScopeNoKills")
    end
    return getText("UI_SMB_Manager_StatsCombatScopeAll")
end

local function smbDashProgressMetricLabel(metric)
    if metric == "levelups" then
        return getText("UI_SMB_Manager_StatsProgressMetricLevelUps")
    end
    return getText("UI_SMB_Manager_StatsProgressMetricXp")
end

local function smbDashActivityMetricLabel(metric)
    if metric == "levelups" then
        return getText("UI_SMB_Manager_StatsActivityModeLevelUps")
    end
    return getText("UI_SMB_Manager_StatsActivityModeActions")
end

local function smbDashSessionState(state)
    if state == "open" then
        return getText("UI_SMB_Manager_StatsSessionStateOpen")
    end
    if state == "closed" then
        return getText("UI_SMB_Manager_StatsSessionStateClosed")
    end
    if state == "death" then
        return getText("UI_SMB_Manager_StatsSessionStateDeath")
    end
    return getText("UI_SMB_Manager_NotAvailable")
end

local function smbDashSessionReason(reason)
    if reason == "superseded" then
        return getText("UI_SMB_Manager_StatsSessionReasonSuperseded")
    end
    if reason == "death" then
        return getText("UI_SMB_Manager_StatsSessionStateDeath")
    end
    if reason and reason ~= "" then
        return smbDashPrettyName(reason)
    end
    return nil
end

local function smbDashSessionScope(scope)
    if scope == "open" then
        return getText("UI_SMB_Manager_StatsSessionScopeOpen")
    end
    if scope == "closed" then
        return getText("UI_SMB_Manager_StatsSessionScopeClosed")
    end
    if scope == "death" then
        return getText("UI_SMB_Manager_StatsSessionScopeDeath")
    end
    return getText("UI_SMB_Manager_StatsSessionScopeAll")
end

local function smbDashHistoryStatus(summary)
    local first = smbDashDate(summary.firstCalendar)
    local last = smbDashDate(summary.lastCalendar)
    if (summary.periodDays or 0) == 0 then
        return getText("UI_SMB_Manager_StatsSeriesEmpty")
    end
    if (summary.invalid or 0) > 0 then
        return getText("UI_SMB_Manager_StatsHistoryInconsistent",
            summary.invalid, first, last)
    end
    if (summary.missing or 0) > 0 then
        return getText("UI_SMB_Manager_StatsHistoryPartial",
            summary.recorded or 0, summary.periodDays or 0, first, last)
    end
    return getText("UI_SMB_Manager_StatsHistoryComplete",
        summary.recorded or 0, first, last)
end

local function smbDashSetSegmentSelected(button, selected)
    if selected then
        button.smbSelected = true
        if button.setBackgroundRGBA then
            button:setBackgroundRGBA(SMB_DASH_FILTER_ORANGE.r,
                SMB_DASH_FILTER_ORANGE.g, SMB_DASH_FILTER_ORANGE.b, 0.25)
        end
        if button.setBackgroundColorMouseOverRGBA then
            button:setBackgroundColorMouseOverRGBA(SMB_DASH_FILTER_ORANGE.r,
                SMB_DASH_FILTER_ORANGE.g, SMB_DASH_FILTER_ORANGE.b, 0.50)
        end
        if button.setBorderRGBA then
            button:setBorderRGBA(SMB_DASH_FILTER_ORANGE.r,
                SMB_DASH_FILTER_ORANGE.g, SMB_DASH_FILTER_ORANGE.b, 1.0)
        end
    else
        button.smbSelected = false
        button:restoreDefaultColors()
    end
end

local function smbDashSegmentButton(parent, descriptor, callback)
    local button = ISButton:new(0, 0, 80, SMB_DASH_SMALL + 6,
        getText(descriptor.key), parent, callback)
    button:initialise()
    button:instantiate()
    button.smbData = descriptor.data
    parent:addChild(button)
    return button
end

local function smbDashLayoutButtons(buttons, x, y, width, height, columns)
    local count = #buttons
    local actualColumns = math.max(1, math.min(count, columns or count))
    local rows = math.max(1, math.ceil(count / actualColumns))
    local gap = 4
    for index, button in ipairs(buttons) do
        local row = math.floor((index - 1) / actualColumns)
        local rowStart = row * actualColumns + 1
        local rowCount = math.min(actualColumns, count - rowStart + 1)
        local column = index - rowStart
        local buttonWidth = math.max(1,
            math.floor((width - gap * (rowCount - 1)) / rowCount))
        local buttonX = x + column * (buttonWidth + gap)
        button:setX(buttonX)
        button:setY(y + row * (height + gap))
        button:setWidth(column == rowCount - 1
            and x + width - buttonX or buttonWidth)
        button:setHeight(height)
    end
    return rows * height + (rows - 1) * gap
end

function SMBManager.Stats.Dashboard:smbDrawLife(y, item)
    if not item.height then
        item.height = SMB_DASH_ROW
    end
    if y + self.lifeList:getYScroll() + item.height < 0
            or y + self.lifeList:getYScroll() >= self.lifeList.height then
        return y + item.height
    end
    if self.lifeList.selected == item.index then
        self.lifeList:drawSelection(0, y, self.lifeList.width, item.height - 1)
    elseif self.lifeList.mouseoverselected == item.index
            and self.lifeList:isMouseOver() then
        self.lifeList:drawMouseOverHighlight(0, y,
            self.lifeList.width, item.height - 1)
    end
    self.lifeList:drawRectBorder(0, y, self.lifeList.width, item.height,
        0.5, 0.4, 0.4, 0.4)
    local life = item.item
    self.lifeList:drawText(smbDashLifeName(life), SMB_DASH_SPACING,
        y + 5, 1, 1, 1, 1, UIFont.Medium)
    local killsAvailable = life.metrics and life.metrics.kills
        and life.metrics.kills.available
    local kills = smbDashAvailable(life.kills, killsAvailable)
    local meta = smbDashMode(life) .. "  " .. kills
        .. " " .. getText("UI_SMB_Manager_StatsKills")
    self.lifeList:drawText(meta, SMB_DASH_SPACING,
        y + SMB_DASH_MEDIUM + 7, 0.7, 0.7, 0.7, 1, UIFont.Small)
    return y + item.height
end

function SMBManager.Stats.Dashboard:smbDrawWeapon(y, item)
    if not item.height then
        item.height = SMB_DASH_WEAPON_ROW
    end
    if y + self.weaponList:getYScroll() + item.height < 0
            or y + self.weaponList:getYScroll() >= self.weaponList.height then
        return y + item.height
    end
    if self.weaponList.selected == item.index then
        self.weaponList:drawSelection(0, y, self.weaponList.width,
            item.height - 1)
    elseif self.weaponList.mouseoverselected == item.index
            and self.weaponList:isMouseOver() then
        self.weaponList:drawMouseOverHighlight(0, y,
            self.weaponList.width, item.height - 1)
    end
    self.weaponList:drawRectBorder(0, y, self.weaponList.width, item.height,
        0.5, 0.4, 0.4, 0.4)
    local weapon = item.item
    local metric = self.weaponMetric or "kills"
    local total = metric == "hits" and (self.weaponHitsTotal or 0)
        or self.weaponKillsTotal or 0
    local shareAvailable = false
    local share = 0
    if metric == "hits" then
        shareAvailable = self.weaponHitsAvailable and total > 0
            and weapon.hits ~= nil
        share = shareAvailable and weapon.hits / total or 0
    elseif metric == "efficiency" then
        shareAvailable = self.weaponEfficiencyAvailable
            and weapon.kills ~= nil and weapon.hits ~= nil
            and weapon.hits > 0
        share = shareAvailable and weapon.kills / weapon.hits or 0
    else
        shareAvailable = self.weaponKillsAvailable and total > 0
            and weapon.kills ~= nil
        share = shareAvailable and weapon.kills / total or 0
    end
    local percent = shareAvailable and math.floor(share * 100 + 0.5)
        or getText("UI_SMB_Manager_NotAvailable")
    local numbers = nil
    if metric == "hits" then
        numbers = getText("UI_SMB_Manager_StatsWeaponRowHits",
            smbDashAvailable(weapon.hits, weapon.hits ~= nil),
            smbDashUnit(weapon.hits,
                "UI_SMB_Manager_StatsUnitHitSingular",
                "UI_SMB_Manager_StatsUnitHitPlural"),
            smbDashAvailable(weapon.kills, weapon.kills ~= nil),
            smbDashUnit(weapon.kills,
                "UI_SMB_Manager_StatsUnitKillSingular",
                "UI_SMB_Manager_StatsUnitKillPlural"), percent)
    elseif metric == "efficiency" then
        numbers = getText("UI_SMB_Manager_StatsWeaponRowEfficiency",
            smbDashAvailable(weapon.kills, weapon.kills ~= nil),
            smbDashUnit(weapon.kills,
                "UI_SMB_Manager_StatsUnitKillSingular",
                "UI_SMB_Manager_StatsUnitKillPlural"),
            smbDashAvailable(weapon.hits, weapon.hits ~= nil),
            smbDashUnit(weapon.hits,
                "UI_SMB_Manager_StatsUnitHitSingular",
                "UI_SMB_Manager_StatsUnitHitPlural"), percent)
    else
        numbers = getText("UI_SMB_Manager_StatsWeaponRow",
            smbDashAvailable(weapon.kills, weapon.kills ~= nil),
            smbDashUnit(weapon.kills,
                "UI_SMB_Manager_StatsUnitKillSingular",
                "UI_SMB_Manager_StatsUnitKillPlural"),
            smbDashAvailable(weapon.hits, weapon.hits ~= nil),
            smbDashUnit(weapon.hits,
                "UI_SMB_Manager_StatsUnitHitSingular",
                "UI_SMB_Manager_StatsUnitHitPlural"), percent)
    end
    local scrollWidth = self.weaponList:isVScrollBarVisible()
        and self.weaponList.vscroll:getWidth() or 0
    local contentRight = self.weaponList.width - scrollWidth
    local numbersWidth = getTextManager():MeasureStringX(UIFont.Small, numbers)
    local nameWidth = math.max(20,
        contentRight - numbersWidth - SMB_DASH_SPACING * 3)
    local name = smbDashFitText(smbDashWeaponName(weapon.kind),
        UIFont.Small, nameWidth)
    self.weaponList:drawText(name, SMB_DASH_SPACING, y + 4,
        1, 1, 1, 1, UIFont.Small)
    self.weaponList:drawTextRight(numbers,
        contentRight - SMB_DASH_SPACING, y + 4,
        0.75, 0.75, 0.75, 1, UIFont.Small)
    local barX = SMB_DASH_SPACING
    local barY = y + SMB_DASH_SMALL + 9
    local barWidth = math.max(1,
        contentRight - SMB_DASH_SPACING * 2)
    local barHeight = math.max(4, math.floor(SMB_DASH_SMALL * 0.4))
    self.weaponList:drawRect(barX, barY, barWidth, barHeight,
        0.35, 0.15, 0.15, 0.15)
    if share > 0 then
        local good = getCore():getGoodHighlitedColor()
        self.weaponList:drawRect(barX, barY,
            math.max(1, math.floor(barWidth * math.min(1, share))), barHeight,
            0.85, good:getR(), good:getG(), good:getB())
    end
    self.weaponList:drawRectBorder(barX, barY, barWidth, barHeight,
        0.65, 0.45, 0.45, 0.45)
    return y + item.height
end

function SMBManager.Stats.Dashboard:smbOverviewRows(model)
    local game = getText("UI_SMB_Manager_StatsSourceGameLifetime")
    local snapshot = getText("UI_SMB_Manager_StatsSourceCurrentSnapshot")
    local recorded = getText("UI_SMB_Manager_StatsSourceRecordedData")
    local sessions = getText("UI_SMB_Manager_StatsSourceSessionLedger")
    local tracking = smbDashTrackedSource(model.trackingSince)
    if self.overviewMode == "pace" then
        local bestShare = model.bestDay.available and model.kills.available
            and model.kills.value > 0
            and model.bestDay.value * 100 / model.kills.value or nil
        local footShare = model.vehicleShare and 100 - model.vehicleShare or nil
        return {
            {
                label = getText("UI_SMB_Manager_StatsOverviewKillsPerGameHour"),
                display = smbDashDecimal(model.killsPerGameHour),
                secondary = game,
                available = model.killsPerGameHour ~= nil,
            },
            {
                label = getText("UI_SMB_Manager_StatsOverviewWalkPerRealHour"),
                display = smbDashDistance(model.metresPerRealHour,
                    model.metresPerRealHour ~= nil),
                secondary = tracking,
                available = model.metresPerRealHour ~= nil,
            },
            {
                label = getText("UI_SMB_Manager_StatsOverviewFootShare"),
                display = smbDashPercent(footShare, footShare ~= nil),
                secondary = tracking,
                ratio = footShare and footShare / 100 or nil,
                available = footShare ~= nil,
            },
            {
                label = getText("UI_SMB_Manager_StatsOverviewVehicleShare"),
                display = smbDashPercent(model.vehicleShare,
                    model.vehicleShare ~= nil),
                secondary = tracking,
                ratio = model.vehicleShare and model.vehicleShare / 100 or nil,
                available = model.vehicleShare ~= nil,
            },
            {
                label = getText("UI_SMB_Manager_StatsOverviewBestDayShare"),
                display = smbDashPercent(bestShare, bestShare ~= nil),
                secondary = game,
                ratio = bestShare and bestShare / 100 or nil,
                available = bestShare ~= nil,
            },
        }
    end
    if self.overviewMode == "world" then
        local footRatio = model.vehicleShare and 1 - model.vehicleShare / 100
            or nil
        return {
            {
                label = getText("UI_SMB_Manager_StatsOverviewExplored"),
                display = smbDashArea(model.exploredSquareMetres,
                    model.exploredSquareMetres ~= nil),
                secondary = snapshot,
                ratio = model.exploredPercent
                    and model.exploredPercent / 100 or nil,
                available = model.exploredSquareMetres ~= nil,
            },
            {
                label = getText("UI_SMB_Manager_StatsOverviewExploredShare"),
                display = smbDashPercent(model.exploredPercent,
                    model.exploredPercent ~= nil),
                secondary = snapshot,
                ratio = model.exploredPercent
                    and model.exploredPercent / 100 or nil,
                available = model.exploredPercent ~= nil,
            },
            {
                label = getText("UI_SMB_Manager_StatsWalked"),
                display = smbDashDistance(model.metres.value,
                    model.metres.available),
                secondary = smbDashTrackedSource(model.metres.sinceCalendar),
                ratio = footRatio,
                available = model.metres.available,
            },
            {
                label = getText("UI_SMB_Manager_StatsVehicle"),
                display = smbDashDistance(model.vehicle.value,
                    model.vehicle.available),
                secondary = smbDashTrackedSource(model.vehicle.sinceCalendar),
                ratio = model.vehicleShare and model.vehicleShare / 100 or nil,
                available = model.vehicle.available,
            },
            {
                label = getText("UI_SMB_Manager_StatsOverviewSessions"),
                display = smbDashAvailable(model.sessions,
                    model.sessionsAvailable),
                secondary = sessions,
                available = model.sessionsAvailable,
            },
            {
                label = getText("UI_SMB_Manager_StatsOverviewHistoryYears"),
                display = smbDashAvailable(model.historyYears,
                    model.historyYearsAvailable),
                secondary = recorded,
                available = model.historyYearsAvailable,
            },
        }
    end
    return {
        {
            label = getText("UI_SMB_Manager_StatsOverviewState"),
            display = smbDashState(model.state),
            secondary = snapshot,
            available = model.state ~= "unknown",
        },
        {
            label = getText("UI_SMB_Manager_StatsOverviewStarted"),
            display = smbDashDate(model.createdCalendar),
            secondary = game,
            available = model.createdCalendar ~= nil,
        },
        {
            label = getText("UI_SMB_Manager_StatsOverviewLastRecord"),
            display = smbDashDate(model.currentCalendar),
            secondary = snapshot,
            available = model.currentCalendar ~= nil,
        },
        {
            label = getText("UI_SMB_Manager_StatsOverviewBestDay"),
            display = smbDashAvailable(model.bestDay.value,
                model.bestDay.available),
            secondary = game,
            ratio = model.bestDay.available and model.kills.available
                and model.kills.value > 0
                and model.bestDay.value / model.kills.value or nil,
            available = model.bestDay.available,
        },
        {
            label = getText("UI_SMB_Manager_StatsOverviewWeapons"),
            display = smbDashAvailable(model.weaponKinds,
                model.weaponKindsAvailable),
            secondary = recorded,
            available = model.weaponKindsAvailable,
        },
        {
            label = getText("UI_SMB_Manager_StatsOverviewSkills"),
            display = smbDashAvailable(model.skillKinds,
                model.skillKindsAvailable),
            secondary = recorded,
            available = model.skillKindsAvailable,
        },
    }
end

function SMBManager.Stats.Dashboard:smbRefreshOverview()
    if self.sectionMode ~= "overview" or not self.selectedLife then
        return
    end
    local sessionCount = self.selectedSessions
        and #self.selectedSessions or nil
    local model = SMB_DASH_VIEW.smbOverview(self.selectedJson or "", {
        sessions = sessionCount,
        sessionsAvailable = self.selectedSessionsAvailable,
    })
    self.overviewModel = model
    self.overviewCards:smbSetCards({
        {
            label = getText("UI_SMB_Manager_StatsOverviewState"),
            value = smbDashState(model.state),
            available = model.state ~= "unknown",
        },
        {
            label = getText("UI_SMB_Manager_StatsSurvival"),
            value = smbDashGameDuration(model.survival.value,
                model.survival.available),
            available = model.survival.available,
        },
        {
            label = getText("UI_SMB_Manager_StatsKills"),
            value = smbDashAvailable(model.kills.value, model.kills.available),
            available = model.kills.available,
        },
        {
            label = getText("UI_SMB_Manager_StatsRealTime"),
            value = smbDashCompactTime(model.realtime.value,
                model.realtime.available),
            available = model.realtime.available,
        },
    })
    for _, button in ipairs(self.overviewModeButtons) do
        smbDashSetSegmentSelected(button, button.smbData == self.overviewMode)
    end
    local date = smbDashDate(model.currentCalendar)
    self.overviewStatus:setNameWithoutMoving(smbDashFitText(getText(
        "UI_SMB_Manager_StatsOverviewContext", smbDashMode(self.selectedLife),
        smbDashState(model.state), date), UIFont.Small,
        self.overviewStatus.width))
    self.overviewList:smbSetRows(self:smbOverviewRows(model))
end

function SMBManager.Stats.Dashboard:smbOverviewModePressed(button)
    self.overviewMode = button and button.smbData or "life"
    self:smbRefreshOverview()
end

function SMBManager.Stats.Dashboard:smbRefreshCombat(json)
    local model = SMB_DASH_VIEW.smbCombat(json or self.selectedJson or "",
        self.weaponMetric, self.weaponScope)
    self.combatModel = model
    self.weaponList:clear()
    self.weaponList:setYScroll(0)
    self.weaponList.smoothScrollTargetY = nil
    self.weaponList.smoothScrollY = nil
    self.weaponKillsTotal = model.attributedKills or 0
    self.weaponHitsTotal = model.totalHits or 0
    self.weaponKillsAvailable = model.attributedKillsAvailable
    self.weaponHitsAvailable = model.totalHitsAvailable
    self.weaponEfficiencyAvailable = model.hitCoverageComplete
    for _, weapon in ipairs(model.weapons) do
        self.weaponList:addItem(weapon.kind, weapon)
    end
    self.weaponList.selected = #model.weapons > 0 and 1 or 0
    self.combatCards:smbSetCards({
        {
            label = getText("UI_SMB_Manager_StatsCombatAttributed"),
            value = smbDashAvailable(model.attributedKills,
                model.attributedKillsAvailable),
            available = model.attributedKillsAvailable,
        },
        {
            label = getText("UI_SMB_Manager_StatsCombatGameKills"),
            value = smbDashAvailable(model.gameKills.value,
                model.gameKills.available),
            available = model.gameKills.available,
        },
        {
            label = getText(model.hitCoverageComplete
                and "UI_SMB_Manager_StatsCombatHits"
                or "UI_SMB_Manager_StatsCombatHitsSinceSMB"),
            value = smbDashAvailable(model.totalHits,
                model.totalHitsAvailable),
            available = model.totalHitsAvailable,
        },
        {
            label = getText("UI_SMB_Manager_StatsCombatEfficiency"),
            value = smbDashPercent(model.efficiency,
                model.efficiency ~= nil),
            available = model.efficiency ~= nil,
        },
    })
    for _, button in ipairs(self.weaponMetricButtons) do
        smbDashSetSegmentSelected(button, button.smbData == self.weaponMetric)
    end
    for _, button in ipairs(self.weaponScopeButtons) do
        smbDashSetSegmentSelected(button, button.smbData == self.weaponScope)
    end
    if model.attributionInconsistent then
        self.weaponSummary:setNameWithoutMoving(getText(
            "UI_SMB_Manager_StatsCombatInconsistent",
            smbDashAvailable(model.attributedKills,
                model.attributedKillsAvailable),
            smbDashAvailable(model.gameKills.value,
                model.gameKills.available)))
    elseif model.sourceDisagreement then
        self.weaponSummary:setNameWithoutMoving(getText(
            "UI_SMB_Manager_StatsCombatReconciled",
            smbDashAvailable(model.reconciledKills,
                model.reconciledKills ~= nil),
            smbDashAvailable(model.vanillaKills,
                model.vanillaKills ~= nil)))
    elseif model.legacyImported and not model.hitCoverageComplete then
        self.weaponSummary:setNameWithoutMoving(getText(
            "UI_SMB_Manager_StatsCombatImportedSummary",
            model.legacy and model.legacy.days or 0))
    elseif model.available and (model.weaponKinds or 0) > 0 then
        self.weaponSummary:setNameWithoutMoving(getText(
            "UI_SMB_Manager_StatsCombatSummary", #model.weapons,
            model.weaponKinds, smbDashCombatScopeLabel(self.weaponScope),
            smbDashPercent(model.coverage, model.coverage ~= nil)))
    elseif model.available then
        self.weaponSummary:setNameWithoutMoving(getText(
            "UI_SMB_Manager_StatsWeaponsEmpty"))
    else
        self.weaponSummary:setNameWithoutMoving(getText(
            "UI_SMB_Manager_StatsWeaponsUnavailable"))
    end
end

function SMBManager.Stats.Dashboard:smbFillWeapons(json)
    self:smbRefreshCombat(json)
end

function SMBManager.Stats.Dashboard:smbWeaponMetricPressed(button)
    self.weaponMetric = button and button.smbData or "kills"
    self:smbRefreshCombat()
end

function SMBManager.Stats.Dashboard:smbWeaponScopePressed(button)
    self.weaponScope = button and button.smbData or "all"
    self:smbRefreshCombat()
end

function SMBManager.Stats.Dashboard:smbFillProgressPeriods()
    local previous = self.progressPeriod or SMB_DASH_SURVIVAL_DEFAULT
    local previousYear = string.match(previous, "^year:(%d%d%d%d)$")
    self.progressYearCombo:clear()
    local years = smbDashHistoryYears(self.selectedJson or "")
    for _, year in ipairs(years) do
        self.progressYearCombo:addOptionWithData(year, year)
    end
    self.progressYearCombo.selected = math.max(1, #years)
    if previousYear then
        for index = 1, self.progressYearCombo:getOptionCount() do
            if self.progressYearCombo:getOptionData(index) == previousYear then
                self.progressYearCombo.selected = index
            end
        end
    end
    self.progressYearCombo:setEnabled(#years > 0)
    if previousYear and #years == 0 then
        self.progressPeriod = SMB_DASH_SURVIVAL_DEFAULT
    elseif previousYear then
        local selectedYear = self.progressYearCombo:getOptionData(
            self.progressYearCombo.selected)
        self.progressPeriod = "year:" .. tostring(selectedYear)
    else
        self.progressPeriod = previous
    end
end

function SMBManager.Stats.Dashboard:smbUpdateProgressVisibility()
    local progress = self.sectionMode == "progress"
    local history = progress and self.progressMode == "history"
    local periodMode = string.match(self.progressPeriod or "", "^year:")
        and "year" or self.progressPeriod
    local hasYears = self.progressYearCombo:getOptionCount() > 0
    for _, button in ipairs(self.progressModeButtons) do
        button:setVisible(progress)
        smbDashSetSegmentSelected(button, button.smbData == self.progressMode)
    end
    for _, button in ipairs(self.progressPeriodButtons) do
        button:setVisible(history)
        smbDashSetSegmentSelected(button, button.smbData == periodMode)
        if button.smbData == "year" then
            button:setEnable(hasYears)
        end
    end
    for _, button in ipairs(self.progressMetricButtons) do
        button:setVisible(history)
        smbDashSetSegmentSelected(button,
            button.smbData == self.progressMetric)
    end
    self.progressYearCombo:setVisible(history and periodMode == "year"
        and hasYears)
    self.progressCards:setVisible(progress)
    self.progressSummary:setVisible(progress)
    self.progressStatus:setVisible(progress)
    self.progressList:setVisible(progress and not history)
    self.progressChart:setVisible(history)
end

function SMBManager.Stats.Dashboard:smbProgressRows(model)
    local source = getText("UI_SMB_Manager_StatsProgressSourceLevels")
    if self.progressMode == "total_xp" then
        source = getText("UI_SMB_Manager_StatsProgressSourceTotalXp")
    elseif self.progressMode == "today_xp" then
        source = getText("UI_SMB_Manager_StatsProgressSourceTodayXp")
    end
    local rows = {}
    for _, entry in ipairs(model.rows or {}) do
        rows[#rows + 1] = {
            label = smbDashPerkName(entry.key),
            display = tostring(entry.value),
            secondary = source,
            ratio = model.rowMaximum and model.rowMaximum > 0
                and entry.value / model.rowMaximum or 0,
            available = true,
        }
    end
    return rows
end

function SMBManager.Stats.Dashboard:smbSetProgressCards(model)
    self.progressCards:smbSetCards({
        {
            label = getText("UI_SMB_Manager_StatsProgressCardSkills"),
            value = smbDashAvailable(model.levelCount,
                model.levelsAvailable),
            available = model.levelsAvailable,
        },
        {
            label = getText("UI_SMB_Manager_StatsProgressCardHighest"),
            value = smbDashAvailable(model.highestLevel,
                model.levelsAvailable),
            available = model.levelsAvailable,
        },
        {
            label = getText("UI_SMB_Manager_StatsProgressCardTotalXp"),
            value = smbDashAvailable(model.totalXp, model.xpAvailable),
            available = model.xpAvailable,
        },
        {
            label = getText("UI_SMB_Manager_StatsProgressCardLevelUpsToday"),
            value = smbDashAvailable(model.todayLevelUps,
                model.levelUpsAvailable),
            available = model.levelUpsAvailable,
        },
    })
end

function SMBManager.Stats.Dashboard:smbRefreshProgressHistory()
    local state = SMBManager.Stats.smbHistoryState()
    if not state or state.recordKey ~= self.selectedLife.key then
        self.progressSummary:setNameWithoutMoving("")
        self.progressStatus:setNameWithoutMoving(getText(
            "UI_SMB_Manager_StatsProjectionUnavailable"))
        self.progressChart:smbSetData({}, {}, self.progressMetric)
        return
    end
    if state.status == "building" then
        self.progressSummary:setNameWithoutMoving("")
        self.progressStatus:setNameWithoutMoving(getText(
            "UI_SMB_Manager_StatsProjectionBuilding",
            state.completed or 0, state.total or 0))
        self.progressChart:smbSetData({}, {}, self.progressMetric)
        return
    end
    if state.status ~= "ready" then
        self.progressSummary:setNameWithoutMoving("")
        self.progressStatus:setNameWithoutMoving(getText(
            "UI_SMB_Manager_StatsProjectionUnavailable"))
        self.progressChart:smbSetData({}, {}, self.progressMetric)
        return
    end
    local maxBuckets = math.max(16,
        math.floor(math.max(64, self.progressChart.width) / 4))
    local buckets, summary = SMBManager.Stats.smbHistorySeries(state.days,
        self.progressPeriod, self.progressMetric, maxBuckets)
    self.progressChart:smbSetData(buckets, summary, self.progressMetric)
    local headline = smbDashProgressMetricLabel(self.progressMetric) .. ": "
        .. getText("UI_SMB_Manager_StatsSeriesHeadline",
            smbDashSeriesValue(summary.total, self.progressMetric),
            smbDashSeriesValue(summary.average, self.progressMetric),
            smbDashSeriesValue(summary.best, self.progressMetric))
    self.progressSummary:setNameWithoutMoving(smbDashFitText(headline,
        UIFont.Small, self.progressSummary.width))
    self.progressStatus:setNameWithoutMoving(smbDashFitText(
        smbDashHistoryStatus(summary), UIFont.Small,
        self.progressStatus.width))
end

function SMBManager.Stats.Dashboard:smbRefreshProgress()
    if self.sectionMode ~= "progress" or not self.selectedLife then
        return
    end
    local model = SMB_DASH_VIEW.smbProgress(self.selectedJson or "",
        self.progressMode)
    self.progressModel = model
    self:smbSetProgressCards(model)
    self:smbUpdateProgressVisibility()
    if self.progressMode == "history" then
        self.progressList:smbSetRows({})
        self:smbRefreshProgressHistory()
        return
    end
    self.progressChart:smbSetData({}, {}, self.progressMetric)
    self.progressList:smbSetRows(self:smbProgressRows(model))
    if not model.rowsAvailable then
        self.progressSummary:setNameWithoutMoving(getText(
            "UI_SMB_Manager_StatsProgressUnavailable"))
        self.progressStatus:setNameWithoutMoving("")
    elseif #model.rows == 0 then
        self.progressSummary:setNameWithoutMoving(getText(
            "UI_SMB_Manager_StatsProgressEmpty"))
        self.progressStatus:setNameWithoutMoving("")
    else
        self.progressSummary:setNameWithoutMoving(getText(
            "UI_SMB_Manager_StatsProgressRankingSummary",
            #model.rows, model.rowMaximum or 0))
        self.progressStatus:setNameWithoutMoving(getText(
            "UI_SMB_Manager_StatsProgressRelativeBars"))
    end
end

function SMBManager.Stats.Dashboard:smbStartProgressHistory()
    self:smbFillProgressPeriods()
    SMBManager.Stats.smbHistoryRequest(self.selectedLife.key,
        self.selectedJson or "")
    self:smbUpdateProgressVisibility()
    self:smbRefreshProgress()
end

function SMBManager.Stats.Dashboard:smbProgressModePressed(button)
    self.progressMode = button and button.smbData or "level"
    if self.progressMode == "history" then
        self:smbStartProgressHistory()
    else
        self:smbUpdateProgressVisibility()
        self:smbRefreshProgress()
    end
    self:smbRebuildJoypadRows()
    self:smbLayout()
end

function SMBManager.Stats.Dashboard:smbProgressPeriodPressed(button)
    local period = button and button.smbData or SMB_DASH_SURVIVAL_DEFAULT
    if period == "year" then
        local year = self.progressYearCombo:getOptionData(
            self.progressYearCombo.selected)
        if not year then
            return
        end
        self.progressPeriod = "year:" .. tostring(year)
    else
        self.progressPeriod = period
    end
    self:smbUpdateProgressVisibility()
    self:smbRebuildJoypadRows()
    self:smbLayout()
end

function SMBManager.Stats.Dashboard:smbProgressYearChanged(_combo)
    local year = self.progressYearCombo:getOptionData(
        self.progressYearCombo.selected)
    if year then
        self.progressPeriod = "year:" .. tostring(year)
    end
    self:smbRefreshProgressHistory()
end

function SMBManager.Stats.Dashboard:smbProgressMetricPressed(button)
    self.progressMetric = button and button.smbData or "xp"
    self:smbUpdateProgressVisibility()
    self:smbRefreshProgressHistory()
end

function SMBManager.Stats.Dashboard:smbBodyRows(model)
    local snapshot = getText("UI_SMB_Manager_StatsSourceCurrentSnapshot")
    if self.bodyMode == "injuries" then
        return {
            {
                label = getText("UI_SMB_Manager_StatsInfected"),
                display = smbDashYesNo(model.infected,
                    model.infectedAvailable),
                secondary = snapshot,
                tone = model.infected and "bad" or nil,
                available = model.infectedAvailable,
            },
            {
                label = getText("UI_SMB_Manager_StatsBodyBites"),
                display = smbDashAvailable(model.bitten,
                    model.bittenAvailable),
                secondary = snapshot,
                tone = model.bitten and model.bitten > 0 and "bad" or nil,
                available = model.bittenAvailable,
            },
            {
                label = getText("UI_SMB_Manager_StatsBodyScratches"),
                display = smbDashAvailable(model.scratched,
                    model.scratchedAvailable),
                secondary = snapshot,
                tone = model.scratched and model.scratched > 0 and "bad" or nil,
                available = model.scratchedAvailable,
            },
            {
                label = getText("UI_SMB_Manager_StatsBodyTotalWounds"),
                display = smbDashAvailable(model.totalWounds,
                    model.totalWounds ~= nil),
                secondary = snapshot,
                tone = model.totalWounds and model.totalWounds > 0
                    and "bad" or nil,
                available = model.totalWounds ~= nil,
            },
            {
                label = getText("UI_SMB_Manager_StatsHealth"),
                display = smbDashPercent(model.health, model.healthAvailable),
                secondary = snapshot,
                ratio = model.healthAvailable and model.health / 100 or nil,
                available = model.healthAvailable,
            },
        }
    end
    if self.bodyMode == "nutrition" then
        return {
            {
                label = getText("UI_SMB_Manager_StatsBodyNutritionEnabled"),
                display = smbDashYesNo(model.nutritionOn,
                    model.nutritionAvailable),
                secondary = snapshot,
                available = model.nutritionAvailable,
            },
            {
                label = getText("UI_SMB_Manager_StatsWeight"),
                display = model.weightAvailable
                    and string.format("%.1f kg", model.weightKg)
                    or getText("UI_SMB_Manager_NotAvailable"),
                secondary = snapshot,
                available = model.weightAvailable,
            },
            {
                label = getText("UI_SMB_Manager_StatsCalories"),
                display = smbDashAvailable(model.calories,
                    model.caloriesAvailable),
                secondary = snapshot,
                available = model.caloriesAvailable,
            },
            {
                label = getText("UI_SMB_Manager_StatsHealth"),
                display = smbDashPercent(model.health, model.healthAvailable),
                secondary = snapshot,
                ratio = model.healthAvailable and model.health / 100 or nil,
                available = model.healthAvailable,
            },
        }
    end
    return {
        {
            label = getText("UI_SMB_Manager_StatsHealth"),
            display = smbDashPercent(model.health, model.healthAvailable),
            secondary = snapshot,
            ratio = model.healthAvailable and model.health / 100 or nil,
            available = model.healthAvailable,
        },
        {
            label = getText("UI_SMB_Manager_StatsOverviewState"),
            display = smbDashState(model.state),
            secondary = snapshot,
            available = model.state ~= "unknown",
        },
        {
            label = getText("UI_SMB_Manager_StatsBodySeated"),
            display = smbDashYesNo(model.seated, model.seatedAvailable),
            secondary = snapshot,
            available = model.seatedAvailable,
        },
        {
            label = getText("UI_SMB_Manager_StatsBodyCurrentDay"),
            display = smbDashDate(model.calendar),
            secondary = model.clock or snapshot,
            available = model.calendar ~= nil,
        },
    }
end

function SMBManager.Stats.Dashboard:smbRefreshBody()
    if self.sectionMode ~= "body" or not self.selectedLife then
        return
    end
    local model = SMB_DASH_VIEW.smbBody(self.selectedJson or "")
    self.bodyModel = model
    self.bodyCards:smbSetCards({
        {
            label = getText("UI_SMB_Manager_StatsHealth"),
            value = smbDashPercent(model.health, model.healthAvailable),
            available = model.healthAvailable,
        },
        {
            label = getText("UI_SMB_Manager_StatsWeight"),
            value = model.weightAvailable
                and string.format("%.1f kg", model.weightKg)
                or getText("UI_SMB_Manager_NotAvailable"),
            available = model.weightAvailable,
        },
        {
            label = getText("UI_SMB_Manager_StatsCalories"),
            value = smbDashAvailable(model.calories,
                model.caloriesAvailable),
            available = model.caloriesAvailable,
        },
        {
            label = getText("UI_SMB_Manager_StatsInfected"),
            value = smbDashYesNo(model.infected, model.infectedAvailable),
            available = model.infectedAvailable,
            tone = model.infected and "bad" or nil,
        },
    })
    for _, button in ipairs(self.bodyModeButtons) do
        smbDashSetSegmentSelected(button, button.smbData == self.bodyMode)
    end
    self.bodyList:smbSetRows(self:smbBodyRows(model))
    local bodyAvailable = model.healthAvailable or model.infectedAvailable
        or model.bittenAvailable or model.scratchedAvailable
        or model.nutritionAvailable
    local status = bodyAvailable and getText(
        "UI_SMB_Manager_StatsBodySnapshot", smbDashDate(model.calendar),
        model.clock or getText("UI_SMB_Manager_NotAvailable"))
        or getText("UI_SMB_Manager_StatsBodyUnavailable")
    self.bodyStatus:setNameWithoutMoving(smbDashFitText(status,
        UIFont.Small, self.bodyStatus.width))
end

function SMBManager.Stats.Dashboard:smbBodyModePressed(button)
    self.bodyMode = button and button.smbData or "state"
    self:smbRefreshBody()
end

function SMBManager.Stats.Dashboard:smbFillActivityPeriods()
    local previous = self.activityPeriod or SMB_DASH_SURVIVAL_DEFAULT
    local previousYear = string.match(previous, "^year:(%d%d%d%d)$")
    self.activityYearCombo:clear()
    local years = smbDashHistoryYears(self.selectedJson or "")
    for _, year in ipairs(years) do
        self.activityYearCombo:addOptionWithData(year, year)
    end
    self.activityYearCombo.selected = math.max(1, #years)
    if previousYear then
        for index = 1, self.activityYearCombo:getOptionCount() do
            if self.activityYearCombo:getOptionData(index) == previousYear then
                self.activityYearCombo.selected = index
            end
        end
    end
    self.activityYearCombo:setEnabled(#years > 0)
    if previousYear and #years == 0 then
        self.activityPeriod = SMB_DASH_SURVIVAL_DEFAULT
    elseif previousYear then
        local selectedYear = self.activityYearCombo:getOptionData(
            self.activityYearCombo.selected)
        self.activityPeriod = "year:" .. tostring(selectedYear)
    else
        self.activityPeriod = previous
    end
end

function SMBManager.Stats.Dashboard:smbUpdateActivityVisibility()
    local activity = self.sectionMode == "activity"
    local history = activity and self.activityMode ~= "today"
    local periodMode = string.match(self.activityPeriod or "", "^year:")
        and "year" or self.activityPeriod
    local hasYears = self.activityYearCombo:getOptionCount() > 0
    for _, button in ipairs(self.activityModeButtons) do
        button:setVisible(activity)
        smbDashSetSegmentSelected(button, button.smbData == self.activityMode)
    end
    for _, button in ipairs(self.activityPeriodButtons) do
        button:setVisible(history)
        smbDashSetSegmentSelected(button, button.smbData == periodMode)
        if button.smbData == "year" then
            button:setEnable(hasYears)
        end
    end
    self.activityYearCombo:setVisible(history and periodMode == "year"
        and hasYears)
    self.activityCards:setVisible(activity)
    self.activitySummary:setVisible(activity)
    self.activityStatus:setVisible(activity)
    self.activityList:setVisible(activity and not history)
    self.activityChart:setVisible(history)
end

function SMBManager.Stats.Dashboard:smbActivityRows(model)
    local rows = {}
    local source = getText("UI_SMB_Manager_StatsActivitySourceToday")
    for _, entry in ipairs(model.actions or {}) do
        rows[#rows + 1] = {
            label = smbDashActionName(entry.key),
            display = tostring(entry.value),
            secondary = source,
            ratio = model.actionMaximum and model.actionMaximum > 0
                and entry.value / model.actionMaximum or 0,
            available = true,
        }
    end
    return rows
end

function SMBManager.Stats.Dashboard:smbSetActivityCards(model)
    local day = model.survivalDay ~= nil and getText(
        "UI_SMB_Manager_StatsAxisDay", math.floor(model.survivalDay) + 1)
        or getText("UI_SMB_Manager_NotAvailable")
    self.activityCards:smbSetCards({
        {
            label = getText("UI_SMB_Manager_StatsActivityCardActions"),
            value = smbDashAvailable(model.actionCount,
                model.actionsAvailable),
            available = model.actionsAvailable,
        },
        {
            label = getText("UI_SMB_Manager_StatsActivityCardTypes"),
            value = smbDashAvailable(model.actionTypes,
                model.actionsAvailable),
            available = model.actionsAvailable,
        },
        {
            label = getText("UI_SMB_Manager_StatsActivityCardLevelUps"),
            value = smbDashAvailable(model.levelUps,
                model.levelUpsAvailable),
            available = model.levelUpsAvailable,
        },
        {
            label = getText("UI_SMB_Manager_StatsActivityCardDay"),
            value = day,
            available = model.survivalDay ~= nil,
        },
    })
end

function SMBManager.Stats.Dashboard:smbRefreshActivityHistory()
    local state = SMBManager.Stats.smbHistoryState()
    if not state or state.recordKey ~= self.selectedLife.key then
        self.activitySummary:setNameWithoutMoving("")
        self.activityStatus:setNameWithoutMoving(getText(
            "UI_SMB_Manager_StatsProjectionUnavailable"))
        self.activityChart:smbSetData({}, {}, self.activityMode)
        return
    end
    if state.status == "building" then
        self.activitySummary:setNameWithoutMoving("")
        self.activityStatus:setNameWithoutMoving(getText(
            "UI_SMB_Manager_StatsProjectionBuilding",
            state.completed or 0, state.total or 0))
        self.activityChart:smbSetData({}, {}, self.activityMode)
        return
    end
    if state.status ~= "ready" then
        self.activitySummary:setNameWithoutMoving("")
        self.activityStatus:setNameWithoutMoving(getText(
            "UI_SMB_Manager_StatsProjectionUnavailable"))
        self.activityChart:smbSetData({}, {}, self.activityMode)
        return
    end
    local maxBuckets = math.max(16,
        math.floor(math.max(64, self.activityChart.width) / 4))
    local buckets, summary = SMBManager.Stats.smbHistorySeries(state.days,
        self.activityPeriod, self.activityMode, maxBuckets)
    self.activityChart:smbSetData(buckets, summary, self.activityMode)
    local headline = smbDashActivityMetricLabel(self.activityMode) .. ": "
        .. getText("UI_SMB_Manager_StatsSeriesHeadline",
            smbDashSeriesValue(summary.total, self.activityMode),
            smbDashSeriesValue(summary.average, self.activityMode),
            smbDashSeriesValue(summary.best, self.activityMode))
    self.activitySummary:setNameWithoutMoving(smbDashFitText(headline,
        UIFont.Small, self.activitySummary.width))
    self.activityStatus:setNameWithoutMoving(smbDashFitText(
        smbDashHistoryStatus(summary), UIFont.Small,
        self.activityStatus.width))
end

function SMBManager.Stats.Dashboard:smbRefreshActivity()
    if self.sectionMode ~= "activity" or not self.selectedLife then
        return
    end
    local model = SMB_DASH_VIEW.smbActivity(self.selectedJson or "")
    self.activityModel = model
    self:smbSetActivityCards(model)
    self:smbUpdateActivityVisibility()
    if self.activityMode ~= "today" then
        self.activityList:smbSetRows({})
        self:smbRefreshActivityHistory()
        return
    end
    self.activityChart:smbSetData({}, {}, "actions")
    self.activityList:smbSetRows(self:smbActivityRows(model))
    if not model.actionsAvailable then
        self.activitySummary:setNameWithoutMoving(getText(
            "UI_SMB_Manager_StatsActivityUnavailable"))
        self.activityStatus:setNameWithoutMoving("")
    elseif #model.actions == 0 then
        self.activitySummary:setNameWithoutMoving(getText(
            "UI_SMB_Manager_StatsActivityEmpty"))
        self.activityStatus:setNameWithoutMoving(getText(
            "UI_SMB_Manager_StatsActivitySourceToday"))
    else
        self.activitySummary:setNameWithoutMoving(getText(
            "UI_SMB_Manager_StatsActivitySummary",
            model.actionCount, model.actionTypes))
        self.activityStatus:setNameWithoutMoving(getText(
            "UI_SMB_Manager_StatsActivitySourceToday"))
    end
end

function SMBManager.Stats.Dashboard:smbStartActivityHistory()
    self:smbFillActivityPeriods()
    SMBManager.Stats.smbHistoryRequest(self.selectedLife.key,
        self.selectedJson or "")
    self:smbUpdateActivityVisibility()
    self:smbRefreshActivity()
end

function SMBManager.Stats.Dashboard:smbActivityModePressed(button)
    self.activityMode = button and button.smbData or "today"
    if self.activityMode == "today" then
        self:smbUpdateActivityVisibility()
        self:smbRefreshActivity()
    else
        self:smbStartActivityHistory()
    end
    self:smbRebuildJoypadRows()
    self:smbLayout()
end

function SMBManager.Stats.Dashboard:smbActivityPeriodPressed(button)
    local period = button and button.smbData or SMB_DASH_SURVIVAL_DEFAULT
    if period == "year" then
        local year = self.activityYearCombo:getOptionData(
            self.activityYearCombo.selected)
        if not year then
            return
        end
        self.activityPeriod = "year:" .. tostring(year)
    else
        self.activityPeriod = period
    end
    self:smbUpdateActivityVisibility()
    self:smbRebuildJoypadRows()
    self:smbLayout()
end

function SMBManager.Stats.Dashboard:smbActivityYearChanged(_combo)
    local year = self.activityYearCombo:getOptionData(
        self.activityYearCombo.selected)
    if year then
        self.activityPeriod = "year:" .. tostring(year)
    end
    self:smbRefreshActivityHistory()
end

function SMBManager.Stats.Dashboard:smbLoadSessions()
    if not self.selectedLife or self.sessionCacheKey == self.selectedLife.key then
        return
    end
    self.sessionCacheKey = self.selectedLife.key
    self.sessionEntries = {}
    if not self.selectedSessionsAvailable then
        return
    end
    local keys = self.selectedSessions or {}
    local first = math.max(1, #keys - SMB_DASH_SESSION_PAGE + 1)
    for index = #keys, first, -1 do
        local key = keys[index]
        self.sessionEntries[#self.sessionEntries + 1] = {
            key = key,
            json = SMBManager.Stats.smbSessionRead(key) or "",
        }
    end
end

function SMBManager.Stats.Dashboard:smbSessionDisplay(row)
    if not row.metricAvailable then
        return getText("UI_SMB_Manager_NotAvailable")
    end
    if self.sessionMetric == "duration" then
        return smbDashCompactTime(row.metricValue, true)
    end
    if self.sessionMetric == "walk" or self.sessionMetric == "vehicle" then
        return smbDashDistance(row.metricValue, true)
    end
    return tostring(math.floor(row.metricValue))
end

function SMBManager.Stats.Dashboard:smbSessionRows(model)
    local rows = {}
    for index, session in ipairs(model.rows or {}) do
        local reason = smbDashSessionReason(session.closeReason)
        local secondary = smbDashSessionState(session.state)
        if session.dateCorrected then
            secondary = secondary .. " | " .. getText(
                "UI_SMB_Manager_StatsSessionDateCorrected")
        end
        if reason then
            secondary = secondary .. " | " .. reason
        end
        rows[#rows + 1] = {
            label = getText("UI_SMB_Manager_StatsSessionLabel", index,
                smbDashDate(session.calendar)),
            display = self:smbSessionDisplay(session),
            secondary = secondary,
            ratio = session.metricAvailable and model.rowMaximum > 0
                and session.metricValue / model.rowMaximum or 0,
            available = session.metricAvailable,
            tone = session.state == "death" and "bad" or nil,
        }
    end
    return rows
end

function SMBManager.Stats.Dashboard:smbRefreshSessions()
    if self.sectionMode ~= "sessions" or not self.selectedLife then
        return
    end
    if self.sessionCacheKey ~= self.selectedLife.key then
        self.sessionCards:smbSetCards({})
        self.sessionTimeline:smbSetRows({})
        self.sessionSummary:setNameWithoutMoving("")
        self.sessionStatus:setNameWithoutMoving(getText(
            "UI_SMB_Manager_StatsSessionsUnavailable"))
        return
    end
    local model = SMB_DASH_VIEW.smbSessions(self.sessionEntries or {},
        self.sessionMetric, self.sessionScope)
    self.sessionModel = model
    local movementAvailable = model.totalMetresAvailable
        and model.totalVehicleAvailable
    local movement = movementAvailable
        and model.totalMetres + model.totalVehicle or nil
    self.sessionCards:smbSetCards({
        {
            label = getText("UI_SMB_Manager_StatsSessionCardLedger"),
            value = smbDashAvailable(self.selectedSessions
                and #self.selectedSessions or nil,
                self.selectedSessionsAvailable),
            available = self.selectedSessionsAvailable,
        },
        {
            label = getText("UI_SMB_Manager_StatsSessionCardLoadedTime"),
            value = smbDashCompactTime(model.totalRealtime,
                model.totalRealtimeAvailable),
            available = model.totalRealtimeAvailable,
        },
        {
            label = getText("UI_SMB_Manager_StatsSessionCardLoadedKills"),
            value = smbDashAvailable(model.totalKills,
                model.totalKillsAvailable),
            available = model.totalKillsAvailable,
        },
        {
            label = getText("UI_SMB_Manager_StatsSessionCardLoadedMovement"),
            value = smbDashDistance(movement, movementAvailable),
            available = movementAvailable,
        },
    })
    for _, button in ipairs(self.sessionMetricButtons) do
        smbDashSetSegmentSelected(button, button.smbData == self.sessionMetric)
    end
    for _, button in ipairs(self.sessionScopeButtons) do
        smbDashSetSegmentSelected(button, button.smbData == self.sessionScope)
    end
    self.sessionTimeline:smbSetRows(self:smbSessionRows(model))
    self.sessionSummary:setNameWithoutMoving(getText(
        "UI_SMB_Manager_StatsSessionSummary", model.shown, model.loaded,
        smbDashSessionScope(self.sessionScope)))
    local total = self.selectedSessions and #self.selectedSessions or 0
    local status = nil
    if not self.selectedSessionsAvailable then
        status = getText("UI_SMB_Manager_StatsSessionsUnavailable")
    elseif total == 0 then
        status = getText("UI_SMB_Manager_StatsSessionsEmpty")
    elseif total > model.loaded then
        status = getText("UI_SMB_Manager_StatsSessionWindow",
            model.loaded, total)
    else
        status = getText("UI_SMB_Manager_StatsSessionWindowComplete", total)
    end
    self.sessionStatus:setNameWithoutMoving(smbDashFitText(status,
        UIFont.Small, self.sessionStatus.width))
end

function SMBManager.Stats.Dashboard:smbSessionMetricPressed(button)
    self.sessionMetric = button and button.smbData or "duration"
    self:smbRefreshSessions()
end

function SMBManager.Stats.Dashboard:smbSessionScopePressed(button)
    self.sessionScope = button and button.smbData or "all"
    self:smbRefreshSessions()
end

function SMBManager.Stats.Dashboard:smbFillSurvivalPeriods()
    local previous = self.survivalPeriod or SMB_DASH_SURVIVAL_DEFAULT
    local previousYear = string.match(previous, "^year:(%d%d%d%d)$")
    self.survivalYearCombo:clear()
    local years = smbDashHistoryYears(self.selectedJson or "")
    for _, year in ipairs(years) do
        self.survivalYearCombo:addOptionWithData(year, year)
    end
    self.survivalYearCombo.selected = math.max(1, #years)
    if previousYear then
        for index = 1, self.survivalYearCombo:getOptionCount() do
            if self.survivalYearCombo:getOptionData(index) == previousYear then
                self.survivalYearCombo.selected = index
            end
        end
    end
    self.survivalYearCombo:setEnabled(#years > 0)
    if previousYear and #years == 0 then
        self.survivalPeriod = SMB_DASH_SURVIVAL_DEFAULT
    elseif previousYear then
        local selectedYear = self.survivalYearCombo:getOptionData(
            self.survivalYearCombo.selected)
        self.survivalPeriod = "year:" .. tostring(selectedYear)
    else
        self.survivalPeriod = previous
    end
    self:smbUpdateSurvivalControls()
end

function SMBManager.Stats.Dashboard:smbUpdateSurvivalControls()
    local periodMode = string.match(self.survivalPeriod or "", "^year:")
        and "year" or self.survivalPeriod
    local hasYears = self.survivalYearCombo:getOptionCount() > 0
    for _, button in ipairs(self.survivalPeriodButtons) do
        smbDashSetSegmentSelected(button, button.smbData == periodMode)
        if button.smbData == "year" then
            button:setEnable(hasYears)
        end
    end
    for _, button in ipairs(self.survivalMetricButtons) do
        smbDashSetSegmentSelected(button,
            button.smbData == self.survivalMetric)
    end
    self.survivalYearCombo:setVisible(self.sectionMode == "survival"
        and periodMode == "year" and hasYears)
end

function SMBManager.Stats.Dashboard:smbSetSurvivalCards()
    local json = self.selectedJson or ""
    local hours, hasHours = smbDashMetric(json, "survivalHours")
    local kills, hasKills = smbDashMetric(json, "kills")
    local metres, hasMetres = smbDashMetric(json, "metres")
    local real, hasReal = smbDashMetric(json, "realSeconds")
    self.survivalCards:smbSetCards({
        {
            label = getText("UI_SMB_Manager_StatsSurvival"),
            value = smbDashGameDuration(hours, hasHours),
            available = hasHours,
        },
        {
            label = getText("UI_SMB_Manager_StatsKills"),
            value = smbDashAvailable(kills, hasKills),
            available = hasKills,
        },
        {
            label = getText("UI_SMB_Manager_StatsWalked"),
            value = smbDashDistance(metres, hasMetres),
            available = hasMetres,
        },
        {
            label = getText("UI_SMB_Manager_StatsRealTime"),
            value = smbDashCompactTime(real, hasReal),
            available = hasReal,
        },
    })
end

function SMBManager.Stats.Dashboard:smbRefreshSurvival()
    if self.sectionMode ~= "survival" or not self.selectedLife then
        return
    end
    self:smbSetSurvivalCards()
    local state = SMBManager.Stats.smbHistoryState()
    if not state or state.recordKey ~= self.selectedLife.key then
        self.survivalStatus:setNameWithoutMoving(getText(
            "UI_SMB_Manager_StatsProjectionUnavailable"))
        self.survivalSummary:setNameWithoutMoving("")
        self.survivalChart:smbSetData({}, {}, self.survivalMetric)
        return
    end
    if state.status == "building" then
        self.survivalStatus:setNameWithoutMoving(getText(
            "UI_SMB_Manager_StatsProjectionBuilding",
            state.completed or 0, state.total or 0))
        self.survivalSummary:setNameWithoutMoving("")
        self.survivalChart:smbSetData({}, {}, self.survivalMetric)
        return
    end
    if state.status ~= "ready" then
        self.survivalStatus:setNameWithoutMoving(getText(
            "UI_SMB_Manager_StatsProjectionUnavailable"))
        self.survivalSummary:setNameWithoutMoving("")
        self.survivalChart:smbSetData({}, {}, self.survivalMetric)
        return
    end
    local maxBuckets = math.max(16,
        math.floor(math.max(64, self.survivalChart.width) / 4))
    local buckets, summary = SMBManager.Stats.smbHistorySeries(state.days,
        self.survivalPeriod, self.survivalMetric, maxBuckets)
    self.survivalChart:smbSetData(buckets, summary, self.survivalMetric)
    local headline = smbDashMetricLabel(self.survivalMetric) .. ": "
        .. getText("UI_SMB_Manager_StatsSeriesHeadline",
            smbDashSeriesValue(summary.total, self.survivalMetric),
            smbDashSeriesValue(summary.average, self.survivalMetric),
            smbDashSeriesValue(summary.best, self.survivalMetric))
    self.survivalSummary:setNameWithoutMoving(smbDashFitText(headline,
        UIFont.Small, self.survivalSummary.width))
    local status = smbDashHistoryStatus(summary)
    self.survivalStatus:setNameWithoutMoving(smbDashFitText(status,
        UIFont.Small, self.survivalStatus.width))
end

function SMBManager.Stats.Dashboard:smbStartSurvival()
    if not self.selectedLife or not self.selectedJson then
        return
    end
    self:smbFillSurvivalPeriods()
    SMBManager.Stats.smbHistoryRequest(self.selectedLife.key,
        self.selectedJson)
    self:smbRefreshSurvival()
end

function SMBManager.Stats.Dashboard:smbSurvivalPeriodPressed(button)
    local period = button and button.smbData or SMB_DASH_SURVIVAL_DEFAULT
    if period == "year" then
        local year = self.survivalYearCombo:getOptionData(
            self.survivalYearCombo.selected)
        if not year then
            return
        end
        self.survivalPeriod = "year:" .. tostring(year)
    else
        self.survivalPeriod = period
    end
    self:smbUpdateSurvivalControls()
    self:smbRebuildJoypadRows()
    self:smbLayout()
end

function SMBManager.Stats.Dashboard:smbSurvivalYearChanged(_combo)
    local year = self.survivalYearCombo:getOptionData(
        self.survivalYearCombo.selected)
    if year then
        self.survivalPeriod = "year:" .. tostring(year)
    end
    self:smbUpdateSurvivalControls()
    self:smbRefreshSurvival()
end

function SMBManager.Stats.Dashboard:smbSurvivalMetricPressed(button)
    self.survivalMetric = button and button.smbData or "kills"
    self:smbUpdateSurvivalControls()
    self:smbRefreshSurvival()
end

function SMBManager.Stats.Dashboard:smbRebuildJoypadRows()
    self:clearJoypadButtonsList()
    self:insertNewLineOfButtons(self.lifeList)
    self:insertNewLineOfButtons(self.sectionCombo)
    if self.sectionMode == "overview" then
        self:insertNewLineOfButtons(self.overviewModeButtons[1],
            self.overviewModeButtons[2], self.overviewModeButtons[3])
        self:insertNewLineOfButtons(self.overviewList)
    elseif self.sectionMode == "combat" then
        self:insertNewLineOfButtons(self.weaponMetricButtons[1],
            self.weaponMetricButtons[2], self.weaponMetricButtons[3])
        self:insertNewLineOfButtons(self.weaponScopeButtons[1],
            self.weaponScopeButtons[2], self.weaponScopeButtons[3])
        self:insertNewLineOfButtons(self.weaponList)
    elseif self.sectionMode == "progress" then
        self:insertNewLineOfButtons(self.progressModeButtons[1],
            self.progressModeButtons[2], self.progressModeButtons[3],
            self.progressModeButtons[4])
        if self.progressMode == "history" then
            self:insertNewLineOfButtons(self.progressPeriodButtons[1],
                self.progressPeriodButtons[2], self.progressPeriodButtons[3],
                self.progressPeriodButtons[4], self.progressPeriodButtons[5],
                self.progressPeriodButtons[6])
            if self.progressYearCombo:isVisible() then
                self:insertNewLineOfButtons(self.progressYearCombo)
            end
            self:insertNewLineOfButtons(self.progressMetricButtons[1],
                self.progressMetricButtons[2])
        else
            self:insertNewLineOfButtons(self.progressList)
        end
    elseif self.sectionMode == "body" then
        self:insertNewLineOfButtons(self.bodyModeButtons[1],
            self.bodyModeButtons[2], self.bodyModeButtons[3])
        self:insertNewLineOfButtons(self.bodyList)
    elseif self.sectionMode == "activity" then
        self:insertNewLineOfButtons(self.activityModeButtons[1],
            self.activityModeButtons[2], self.activityModeButtons[3])
        if self.activityMode == "today" then
            self:insertNewLineOfButtons(self.activityList)
        else
            self:insertNewLineOfButtons(self.activityPeriodButtons[1],
                self.activityPeriodButtons[2], self.activityPeriodButtons[3],
                self.activityPeriodButtons[4], self.activityPeriodButtons[5],
                self.activityPeriodButtons[6])
            if self.activityYearCombo:isVisible() then
                self:insertNewLineOfButtons(self.activityYearCombo)
            end
        end
    elseif self.sectionMode == "sessions" then
        self:insertNewLineOfButtons(self.sessionMetricButtons[1],
            self.sessionMetricButtons[2], self.sessionMetricButtons[3],
            self.sessionMetricButtons[4])
        self:insertNewLineOfButtons(self.sessionScopeButtons[1],
            self.sessionScopeButtons[2], self.sessionScopeButtons[3],
            self.sessionScopeButtons[4])
        self:insertNewLineOfButtons(self.sessionTimeline)
    elseif self.sectionMode == "survival" then
        self:insertNewLineOfButtons(self.survivalPeriodButtons[1],
            self.survivalPeriodButtons[2], self.survivalPeriodButtons[3],
            self.survivalPeriodButtons[4], self.survivalPeriodButtons[5],
            self.survivalPeriodButtons[6])
        if self.survivalYearCombo:isVisible() then
            self:insertNewLineOfButtons(self.survivalYearCombo)
        end
        self:insertNewLineOfButtons(self.survivalMetricButtons[1],
            self.survivalMetricButtons[2], self.survivalMetricButtons[3],
            self.survivalMetricButtons[4], self.survivalMetricButtons[5])
    end
    self.joypadIndexY = 1
    self.joypadIndex = 1
    self.joypadButtons = self.joypadButtonsY[1]
end

function SMBManager.Stats.Dashboard:smbSectionChanged(_combo)
    self.sectionMode = self.sectionCombo:getOptionData(
        self.sectionCombo.selected) or "overview"
    local overview = self.sectionMode == "overview"
    local combat = self.sectionMode == "combat"
    local progress = self.sectionMode == "progress"
    local body = self.sectionMode == "body"
    local activity = self.sectionMode == "activity"
    local sessions = self.sectionMode == "sessions"
    local survival = self.sectionMode == "survival"
    for _, button in ipairs(self.overviewModeButtons) do
        button:setVisible(overview)
    end
    self.overviewCards:setVisible(overview)
    self.overviewStatus:setVisible(overview)
    self.overviewList:setVisible(overview)
    for _, button in ipairs(self.weaponMetricButtons) do
        button:setVisible(combat)
    end
    for _, button in ipairs(self.weaponScopeButtons) do
        button:setVisible(combat)
    end
    self.combatCards:setVisible(combat)
    self.weaponSummary:setVisible(combat)
    self.weaponList:setVisible(combat)
    self:smbUpdateProgressVisibility()
    for _, button in ipairs(self.bodyModeButtons) do
        button:setVisible(body)
    end
    self.bodyCards:setVisible(body)
    self.bodyStatus:setVisible(body)
    self.bodyList:setVisible(body)
    self:smbUpdateActivityVisibility()
    for _, button in ipairs(self.sessionMetricButtons) do
        button:setVisible(sessions)
    end
    for _, button in ipairs(self.sessionScopeButtons) do
        button:setVisible(sessions)
    end
    self.sessionCards:setVisible(sessions)
    self.sessionSummary:setVisible(sessions)
    self.sessionStatus:setVisible(sessions)
    self.sessionTimeline:setVisible(sessions)
    for _, button in ipairs(self.survivalPeriodButtons) do
        button:setVisible(survival)
    end
    for _, button in ipairs(self.survivalMetricButtons) do
        button:setVisible(survival)
    end
    self.survivalYearCombo:setVisible(false)
    self.survivalCards:setVisible(survival)
    self.survivalSummary:setVisible(survival)
    self.survivalStatus:setVisible(survival)
    self.survivalChart:setVisible(survival)
    if overview then
        self:smbRefreshOverview()
    elseif progress then
        if self.progressMode == "history" then
            self:smbStartProgressHistory()
        else
            self:smbRefreshProgress()
        end
    elseif body then
        self:smbRefreshBody()
    elseif activity then
        if self.activityMode == "today" then
            self:smbRefreshActivity()
        else
            self:smbStartActivityHistory()
        end
    elseif sessions then
        self:smbLoadSessions()
        self:smbRefreshSessions()
    elseif survival then
        self:smbStartSurvival()
        self:smbUpdateSurvivalControls()
    end
    self:smbRebuildJoypadRows()
    self:smbLayout()
end

function SMBManager.Stats.Dashboard:smbSelectLife(life)
    self.selectedLife = life
    self.selectedJson = SMBManager.Stats.smbRecordRead(life.key) or ""
    self.selectedSessions, self.selectedSessionsAvailable =
        SMBManager.Stats.smbSessionList(life.characterId, life.branchId)
    self.sessionCacheKey = nil
    self.sessionEntries = {}
    self:smbFillWeapons(self.selectedJson)
    if self.sectionMode == "overview" then
        self:smbRefreshOverview()
    elseif self.sectionMode == "progress" then
        if self.progressMode == "history" then
            self:smbStartProgressHistory()
        else
            self:smbRefreshProgress()
        end
    elseif self.sectionMode == "body" then
        self:smbRefreshBody()
    elseif self.sectionMode == "activity" then
        if self.activityMode == "today" then
            self:smbRefreshActivity()
        else
            self:smbStartActivityHistory()
        end
    elseif self.sectionMode == "sessions" then
        self:smbLoadSessions()
        self:smbRefreshSessions()
    elseif self.sectionMode == "survival" then
        self:smbStartSurvival()
    end
end

function SMBManager.Stats.Dashboard:smbLayout()
    local width = self.width
    local height = self.height
    local listWidth = math.max(220, math.floor(width * 0.34))
    if width < 700 then
        listWidth = math.max(180, math.floor(width * 0.45))
    end
    self.lifeList:setX(0)
    self.lifeList:setY(0)
    self.lifeList:setWidth(listWidth)
    self.lifeList:setHeight(height)
    local rightX = listWidth + SMB_DASH_SPACING
    local rightWidth = math.max(100, width - rightX)
    local comboHeight = SMB_DASH_MEDIUM + 8
    local metricHeight = SMB_DASH_SMALL + 6
    local comboMetricHeight = SMB_DASH_SMALL + 8
    self.sectionCombo:setX(rightX)
    self.sectionCombo:setY(0)
    self.sectionCombo:setWidth(rightWidth)
    self.sectionCombo:setHeight(comboHeight)
    local overviewY = comboHeight + 4
    local overviewModeHeight = smbDashLayoutButtons(self.overviewModeButtons,
        rightX, overviewY, rightWidth, metricHeight, 3)
    overviewY = overviewY + overviewModeHeight + SMB_DASH_SPACING
    local overviewCardsHeight = self.overviewCards:smbPreferredHeight(rightWidth)
    self.overviewCards:setX(rightX)
    self.overviewCards:setY(overviewY)
    self.overviewCards:setWidth(rightWidth)
    self.overviewCards:setHeight(overviewCardsHeight)
    overviewY = overviewY + overviewCardsHeight + 6
    self.overviewStatus:setX(rightX)
    self.overviewStatus:setY(overviewY)
    self.overviewStatus:setWidth(rightWidth)
    overviewY = overviewY + SMB_DASH_SMALL + 6
    self.overviewList:setX(rightX)
    self.overviewList:setY(overviewY)
    self.overviewList:setWidth(rightWidth)
    self.overviewList:setHeight(math.max(40, height - overviewY))
    local combatY = comboHeight + 4
    combatY = combatY + smbDashLayoutButtons(self.weaponMetricButtons,
        rightX, combatY, rightWidth, metricHeight, 3) + 4
    combatY = combatY + smbDashLayoutButtons(self.weaponScopeButtons,
        rightX, combatY, rightWidth, metricHeight, 3) + SMB_DASH_SPACING
    local combatCardsHeight = self.combatCards:smbPreferredHeight(rightWidth)
    self.combatCards:setX(rightX)
    self.combatCards:setY(combatY)
    self.combatCards:setWidth(rightWidth)
    self.combatCards:setHeight(combatCardsHeight)
    combatY = combatY + combatCardsHeight + 6
    self.weaponSummary:setX(rightX)
    self.weaponSummary:setY(combatY)
    self.weaponSummary:setWidth(rightWidth)
    combatY = combatY + SMB_DASH_SMALL + 6
    self.weaponList:setX(rightX)
    self.weaponList:setY(combatY)
    self.weaponList:setWidth(rightWidth)
    self.weaponList:setHeight(math.max(40, height - combatY))
    local progressY = comboHeight + 4
    local progressModeColumns = rightWidth >= 360 and 4 or 2
    progressY = progressY + smbDashLayoutButtons(self.progressModeButtons,
        rightX, progressY, rightWidth, metricHeight,
        progressModeColumns) + 4
    if self.progressMode == "history" then
        local progressPeriodColumns = rightWidth >= 420 and 6 or 3
        progressY = progressY + smbDashLayoutButtons(
            self.progressPeriodButtons, rightX, progressY, rightWidth,
            metricHeight, progressPeriodColumns) + 4
        if self.progressYearCombo:isVisible() then
            self.progressYearCombo:setX(rightX)
            self.progressYearCombo:setY(progressY)
            self.progressYearCombo:setWidth(math.min(180, rightWidth))
            self.progressYearCombo:setHeight(comboMetricHeight)
            progressY = progressY + comboMetricHeight + 4
        end
        progressY = progressY + smbDashLayoutButtons(
            self.progressMetricButtons, rightX, progressY, rightWidth,
            metricHeight, 2) + SMB_DASH_SPACING
    else
        for _, button in ipairs(self.progressPeriodButtons) do
            button:setX(rightX)
            button:setY(progressY)
        end
        self.progressYearCombo:setX(rightX)
        self.progressYearCombo:setY(progressY)
        for _, button in ipairs(self.progressMetricButtons) do
            button:setX(rightX)
            button:setY(progressY)
        end
        progressY = progressY + SMB_DASH_SPACING
    end
    local progressCardsHeight = self.progressCards:smbPreferredHeight(rightWidth)
    self.progressCards:setX(rightX)
    self.progressCards:setY(progressY)
    self.progressCards:setWidth(rightWidth)
    self.progressCards:setHeight(progressCardsHeight)
    progressY = progressY + progressCardsHeight + 6
    self.progressSummary:setX(rightX)
    self.progressSummary:setY(progressY)
    self.progressSummary:setWidth(rightWidth)
    progressY = progressY + SMB_DASH_SMALL + 3
    self.progressStatus:setX(rightX)
    self.progressStatus:setY(progressY)
    self.progressStatus:setWidth(rightWidth)
    progressY = progressY + SMB_DASH_SMALL + 6
    self.progressList:setX(rightX)
    self.progressList:setY(progressY)
    self.progressList:setWidth(rightWidth)
    self.progressList:setHeight(math.max(40, height - progressY))
    self.progressChart:setX(rightX)
    self.progressChart:setY(progressY)
    self.progressChart:setWidth(rightWidth)
    self.progressChart:setHeight(math.max(40, height - progressY))
    local bodyY = comboHeight + 4
    bodyY = bodyY + smbDashLayoutButtons(self.bodyModeButtons,
        rightX, bodyY, rightWidth, metricHeight, 3) + SMB_DASH_SPACING
    local bodyCardsHeight = self.bodyCards:smbPreferredHeight(rightWidth)
    self.bodyCards:setX(rightX)
    self.bodyCards:setY(bodyY)
    self.bodyCards:setWidth(rightWidth)
    self.bodyCards:setHeight(bodyCardsHeight)
    bodyY = bodyY + bodyCardsHeight + 6
    self.bodyStatus:setX(rightX)
    self.bodyStatus:setY(bodyY)
    self.bodyStatus:setWidth(rightWidth)
    bodyY = bodyY + SMB_DASH_SMALL + 6
    self.bodyList:setX(rightX)
    self.bodyList:setY(bodyY)
    self.bodyList:setWidth(rightWidth)
    self.bodyList:setHeight(math.max(40, height - bodyY))
    local activityY = comboHeight + 4
    activityY = activityY + smbDashLayoutButtons(self.activityModeButtons,
        rightX, activityY, rightWidth, metricHeight, 3) + 4
    if self.activityMode ~= "today" then
        local activityPeriodColumns = rightWidth >= 420 and 6 or 3
        activityY = activityY + smbDashLayoutButtons(
            self.activityPeriodButtons, rightX, activityY, rightWidth,
            metricHeight, activityPeriodColumns) + 4
        if self.activityYearCombo:isVisible() then
            self.activityYearCombo:setX(rightX)
            self.activityYearCombo:setY(activityY)
            self.activityYearCombo:setWidth(math.min(180, rightWidth))
            self.activityYearCombo:setHeight(comboMetricHeight)
            activityY = activityY + comboMetricHeight + 4
        end
    else
        for _, button in ipairs(self.activityPeriodButtons) do
            button:setX(rightX)
            button:setY(activityY)
        end
        self.activityYearCombo:setX(rightX)
        self.activityYearCombo:setY(activityY)
    end
    activityY = activityY + SMB_DASH_SPACING
    local activityCardsHeight = self.activityCards:smbPreferredHeight(rightWidth)
    self.activityCards:setX(rightX)
    self.activityCards:setY(activityY)
    self.activityCards:setWidth(rightWidth)
    self.activityCards:setHeight(activityCardsHeight)
    activityY = activityY + activityCardsHeight + 6
    self.activitySummary:setX(rightX)
    self.activitySummary:setY(activityY)
    self.activitySummary:setWidth(rightWidth)
    activityY = activityY + SMB_DASH_SMALL + 3
    self.activityStatus:setX(rightX)
    self.activityStatus:setY(activityY)
    self.activityStatus:setWidth(rightWidth)
    activityY = activityY + SMB_DASH_SMALL + 6
    self.activityList:setX(rightX)
    self.activityList:setY(activityY)
    self.activityList:setWidth(rightWidth)
    self.activityList:setHeight(math.max(40, height - activityY))
    self.activityChart:setX(rightX)
    self.activityChart:setY(activityY)
    self.activityChart:setWidth(rightWidth)
    self.activityChart:setHeight(math.max(40, height - activityY))
    local sessionY = comboHeight + 4
    local sessionMetricColumns = rightWidth >= 360 and 4 or 2
    sessionY = sessionY + smbDashLayoutButtons(self.sessionMetricButtons,
        rightX, sessionY, rightWidth, metricHeight,
        sessionMetricColumns) + 4
    local sessionScopeColumns = rightWidth >= 360 and 4 or 2
    sessionY = sessionY + smbDashLayoutButtons(self.sessionScopeButtons,
        rightX, sessionY, rightWidth, metricHeight,
        sessionScopeColumns) + SMB_DASH_SPACING
    local sessionCardsHeight = self.sessionCards:smbPreferredHeight(rightWidth)
    self.sessionCards:setX(rightX)
    self.sessionCards:setY(sessionY)
    self.sessionCards:setWidth(rightWidth)
    self.sessionCards:setHeight(sessionCardsHeight)
    sessionY = sessionY + sessionCardsHeight + 6
    self.sessionSummary:setX(rightX)
    self.sessionSummary:setY(sessionY)
    self.sessionSummary:setWidth(rightWidth)
    sessionY = sessionY + SMB_DASH_SMALL + 3
    self.sessionStatus:setX(rightX)
    self.sessionStatus:setY(sessionY)
    self.sessionStatus:setWidth(rightWidth)
    sessionY = sessionY + SMB_DASH_SMALL + 6
    self.sessionTimeline:setX(rightX)
    self.sessionTimeline:setY(sessionY)
    self.sessionTimeline:setWidth(rightWidth)
    self.sessionTimeline:setHeight(math.max(40, height - sessionY))
    local survivalY = comboHeight + 4
    local periodColumns = rightWidth >= 420 and 6 or 3
    local periodHeight = smbDashLayoutButtons(self.survivalPeriodButtons,
        rightX, survivalY, rightWidth, metricHeight, periodColumns)
    survivalY = survivalY + periodHeight + 4
    if self.survivalYearCombo:isVisible() then
        self.survivalYearCombo:setX(rightX)
        self.survivalYearCombo:setY(survivalY)
        self.survivalYearCombo:setWidth(math.min(180, rightWidth))
        self.survivalYearCombo:setHeight(comboMetricHeight)
        survivalY = survivalY + comboMetricHeight + 4
    end
    local metricColumns = rightWidth >= 360 and 5
        or rightWidth >= 240 and 3 or 2
    local metricsHeight = smbDashLayoutButtons(self.survivalMetricButtons,
        rightX, survivalY, rightWidth, metricHeight, metricColumns)
    survivalY = survivalY + metricsHeight + SMB_DASH_SPACING
    local cardsHeight = self.survivalCards:smbPreferredHeight(rightWidth)
    self.survivalCards:setX(rightX)
    self.survivalCards:setY(survivalY)
    self.survivalCards:setWidth(rightWidth)
    self.survivalCards:setHeight(cardsHeight)
    local survivalSummaryY = survivalY + cardsHeight + 6
    self.survivalSummary:setX(rightX)
    self.survivalSummary:setY(survivalSummaryY)
    self.survivalSummary:setWidth(rightWidth)
    self.survivalStatus:setX(rightX)
    self.survivalStatus:setY(survivalSummaryY + SMB_DASH_SMALL + 3)
    self.survivalStatus:setWidth(rightWidth)
    local chartY = survivalSummaryY + SMB_DASH_SMALL * 2 + 10
    self.survivalChart:setX(rightX)
    self.survivalChart:setY(chartY)
    self.survivalChart:setWidth(rightWidth)
    self.survivalChart:setHeight(math.max(40, height - chartY))
    self.smbLayoutWidth = width
    self.smbLayoutHeight = height
    if self.sectionMode == "overview" then
        self:smbRefreshOverview()
    elseif self.sectionMode == "progress" then
        self:smbRefreshProgress()
    elseif self.sectionMode == "body" then
        self:smbRefreshBody()
    elseif self.sectionMode == "activity" then
        self:smbRefreshActivity()
    elseif self.sectionMode == "sessions" then
        self:smbRefreshSessions()
    elseif self.sectionMode == "survival" then
        self:smbRefreshSurvival()
    end
end

function SMBManager.Stats.Dashboard:createChildren()
    self.lifeList = ISScrollingListBox:new(0, 0, 220, self.height)
    self.lifeList:initialise()
    self.lifeList:instantiate()
    self.lifeList.itemheight = SMB_DASH_ROW
    self.lifeList.drawBorder = true
    self.lifeList.joypadParent = self
    self.lifeList:setOnMouseDownFunction(self, self.smbSelectLife)
    self.lifeList.smbDashboard = self
    self.lifeList.doDrawItem = smbDashLifeDraw
    self:addChild(self.lifeList)
    self:insertNewLineOfButtons(self.lifeList)

    self.sectionCombo = ISComboBox:new(230, 0, self.width - 230,
        SMB_DASH_MEDIUM + 8, self, self.smbSectionChanged)
    self.sectionCombo:initialise()
    self.sectionCombo:instantiate()
    local sections = {"overview", "combat", "progress", "survival",
        "body", "activity", "sessions"}
    for _, section in ipairs(sections) do
        self.sectionCombo:addOptionWithData(smbDashSectionLabel(
            section:gsub("^%l", string.upper)), section)
    end
    self.sectionCombo.selected = 1
    self:addChild(self.sectionCombo)
    self:insertNewLineOfButtons(self.sectionCombo)

    self.overviewModeButtons = {}
    for _, descriptor in ipairs(SMB_DASH_OVERVIEW_MODES) do
        self.overviewModeButtons[#self.overviewModeButtons + 1] =
            smbDashSegmentButton(self, descriptor,
                self.smbOverviewModePressed)
    end

    self.overviewCards = SMBManager.Stats.MetricCards:new(230, 0,
        self.width - 230, 100)
    self.overviewCards:initialise()
    self.overviewCards:instantiate()
    self:addChild(self.overviewCards)

    self.overviewStatus = ISLabel:new(230, 0, SMB_DASH_SMALL, "",
        0.7, 0.7, 0.7, 1, UIFont.Small, true)
    self.overviewStatus:initialise()
    self.overviewStatus:instantiate()
    self:addChild(self.overviewStatus)

    self.overviewList = SMBManager.Stats.AnalysisList:new(230, 0,
        self.width - 230, 100)
    self.overviewList:initialise()
    self.overviewList:instantiate()
    self.overviewList.joypadParent = self
    self:addChild(self.overviewList)

    self.weaponMetricButtons = {}
    for _, descriptor in ipairs(SMB_DASH_COMBAT_METRICS) do
        self.weaponMetricButtons[#self.weaponMetricButtons + 1] =
            smbDashSegmentButton(self, descriptor,
                self.smbWeaponMetricPressed)
    end

    self.weaponScopeButtons = {}
    for _, descriptor in ipairs(SMB_DASH_COMBAT_SCOPES) do
        self.weaponScopeButtons[#self.weaponScopeButtons + 1] =
            smbDashSegmentButton(self, descriptor,
                self.smbWeaponScopePressed)
    end

    self.combatCards = SMBManager.Stats.MetricCards:new(230, 0,
        self.width - 230, 100)
    self.combatCards:initialise()
    self.combatCards:instantiate()
    self:addChild(self.combatCards)

    self.weaponSummary = ISLabel:new(230, 0, SMB_DASH_SMALL, "",
        0.7, 0.7, 0.7, 1, UIFont.Small, true)
    self.weaponSummary:initialise()
    self.weaponSummary:instantiate()
    self:addChild(self.weaponSummary)

    self.weaponList = ISScrollingListBox:new(230, 0,
        self.width - 230, 100)
    self.weaponList:initialise()
    self.weaponList:instantiate()
    self.weaponList.itemheight = SMB_DASH_WEAPON_ROW
    self.weaponList.drawBorder = true
    self.weaponList.joypadParent = self
    self.weaponList.smbDashboard = self
    self.weaponList.doDrawItem = smbDashWeaponDraw
    self:addChild(self.weaponList)
    self:insertNewLineOfButtons(self.weaponList)

    self.progressModeButtons = {}
    for _, descriptor in ipairs(SMB_DASH_PROGRESS_MODES) do
        self.progressModeButtons[#self.progressModeButtons + 1] =
            smbDashSegmentButton(self, descriptor,
                self.smbProgressModePressed)
    end

    self.progressPeriodButtons = {}
    for _, descriptor in ipairs(SMB_DASH_SURVIVAL_PERIODS) do
        self.progressPeriodButtons[#self.progressPeriodButtons + 1] =
            smbDashSegmentButton(self, descriptor,
                self.smbProgressPeriodPressed)
    end

    self.progressYearCombo = ISComboBox:new(230, 0, 160,
        SMB_DASH_SMALL + 8, self, self.smbProgressYearChanged)
    self.progressYearCombo:initialise()
    self.progressYearCombo:instantiate()
    self:addChild(self.progressYearCombo)

    self.progressMetricButtons = {}
    for _, descriptor in ipairs(SMB_DASH_PROGRESS_METRICS) do
        self.progressMetricButtons[#self.progressMetricButtons + 1] =
            smbDashSegmentButton(self, descriptor,
                self.smbProgressMetricPressed)
    end

    self.progressCards = SMBManager.Stats.MetricCards:new(230, 0,
        self.width - 230, 100)
    self.progressCards:initialise()
    self.progressCards:instantiate()
    self:addChild(self.progressCards)

    self.progressSummary = ISLabel:new(230, 0, SMB_DASH_SMALL, "",
        1, 1, 1, 1, UIFont.Small, true)
    self.progressSummary:initialise()
    self.progressSummary:instantiate()
    self:addChild(self.progressSummary)

    self.progressStatus = ISLabel:new(230, 0, SMB_DASH_SMALL, "",
        0.7, 0.7, 0.7, 1, UIFont.Small, true)
    self.progressStatus:initialise()
    self.progressStatus:instantiate()
    self:addChild(self.progressStatus)

    self.progressList = SMBManager.Stats.AnalysisList:new(230, 0,
        self.width - 230, 100)
    self.progressList:initialise()
    self.progressList:instantiate()
    self.progressList.joypadParent = self
    self:addChild(self.progressList)

    self.progressChart = SMBManager.Stats.Chart:new(230, 0,
        self.width - 230, 100)
    self.progressChart:initialise()
    self.progressChart:instantiate()
    self:addChild(self.progressChart)

    self.bodyModeButtons = {}
    for _, descriptor in ipairs(SMB_DASH_BODY_MODES) do
        self.bodyModeButtons[#self.bodyModeButtons + 1] =
            smbDashSegmentButton(self, descriptor,
                self.smbBodyModePressed)
    end

    self.bodyCards = SMBManager.Stats.MetricCards:new(230, 0,
        self.width - 230, 100)
    self.bodyCards:initialise()
    self.bodyCards:instantiate()
    self:addChild(self.bodyCards)

    self.bodyStatus = ISLabel:new(230, 0, SMB_DASH_SMALL, "",
        0.7, 0.7, 0.7, 1, UIFont.Small, true)
    self.bodyStatus:initialise()
    self.bodyStatus:instantiate()
    self:addChild(self.bodyStatus)

    self.bodyList = SMBManager.Stats.AnalysisList:new(230, 0,
        self.width - 230, 100)
    self.bodyList:initialise()
    self.bodyList:instantiate()
    self.bodyList.joypadParent = self
    self:addChild(self.bodyList)

    self.activityModeButtons = {}
    for _, descriptor in ipairs(SMB_DASH_ACTIVITY_MODES) do
        self.activityModeButtons[#self.activityModeButtons + 1] =
            smbDashSegmentButton(self, descriptor,
                self.smbActivityModePressed)
    end

    self.activityPeriodButtons = {}
    for _, descriptor in ipairs(SMB_DASH_SURVIVAL_PERIODS) do
        self.activityPeriodButtons[#self.activityPeriodButtons + 1] =
            smbDashSegmentButton(self, descriptor,
                self.smbActivityPeriodPressed)
    end

    self.activityYearCombo = ISComboBox:new(230, 0, 160,
        SMB_DASH_SMALL + 8, self, self.smbActivityYearChanged)
    self.activityYearCombo:initialise()
    self.activityYearCombo:instantiate()
    self:addChild(self.activityYearCombo)

    self.activityCards = SMBManager.Stats.MetricCards:new(230, 0,
        self.width - 230, 100)
    self.activityCards:initialise()
    self.activityCards:instantiate()
    self:addChild(self.activityCards)

    self.activitySummary = ISLabel:new(230, 0, SMB_DASH_SMALL, "",
        1, 1, 1, 1, UIFont.Small, true)
    self.activitySummary:initialise()
    self.activitySummary:instantiate()
    self:addChild(self.activitySummary)

    self.activityStatus = ISLabel:new(230, 0, SMB_DASH_SMALL, "",
        0.7, 0.7, 0.7, 1, UIFont.Small, true)
    self.activityStatus:initialise()
    self.activityStatus:instantiate()
    self:addChild(self.activityStatus)

    self.activityList = SMBManager.Stats.AnalysisList:new(230, 0,
        self.width - 230, 100)
    self.activityList:initialise()
    self.activityList:instantiate()
    self.activityList.joypadParent = self
    self:addChild(self.activityList)

    self.activityChart = SMBManager.Stats.Chart:new(230, 0,
        self.width - 230, 100)
    self.activityChart:initialise()
    self.activityChart:instantiate()
    self:addChild(self.activityChart)

    self.sessionMetricButtons = {}
    for _, descriptor in ipairs(SMB_DASH_SESSION_METRICS) do
        self.sessionMetricButtons[#self.sessionMetricButtons + 1] =
            smbDashSegmentButton(self, descriptor,
                self.smbSessionMetricPressed)
    end

    self.sessionScopeButtons = {}
    for _, descriptor in ipairs(SMB_DASH_SESSION_SCOPES) do
        self.sessionScopeButtons[#self.sessionScopeButtons + 1] =
            smbDashSegmentButton(self, descriptor,
                self.smbSessionScopePressed)
    end

    self.sessionCards = SMBManager.Stats.MetricCards:new(230, 0,
        self.width - 230, 100)
    self.sessionCards:initialise()
    self.sessionCards:instantiate()
    self:addChild(self.sessionCards)

    self.sessionSummary = ISLabel:new(230, 0, SMB_DASH_SMALL, "",
        1, 1, 1, 1, UIFont.Small, true)
    self.sessionSummary:initialise()
    self.sessionSummary:instantiate()
    self:addChild(self.sessionSummary)

    self.sessionStatus = ISLabel:new(230, 0, SMB_DASH_SMALL, "",
        0.7, 0.7, 0.7, 1, UIFont.Small, true)
    self.sessionStatus:initialise()
    self.sessionStatus:instantiate()
    self:addChild(self.sessionStatus)

    self.sessionTimeline = SMBManager.Stats.AnalysisList:new(230, 0,
        self.width - 230, 100)
    self.sessionTimeline:initialise()
    self.sessionTimeline:instantiate()
    self.sessionTimeline.joypadParent = self
    self:addChild(self.sessionTimeline)

    self.survivalPeriodButtons = {}
    for _, descriptor in ipairs(SMB_DASH_SURVIVAL_PERIODS) do
        self.survivalPeriodButtons[#self.survivalPeriodButtons + 1] =
            smbDashSegmentButton(self, descriptor,
                self.smbSurvivalPeriodPressed)
    end

    self.survivalYearCombo = ISComboBox:new(230, 0, 160,
        SMB_DASH_SMALL + 8, self, self.smbSurvivalYearChanged)
    self.survivalYearCombo:initialise()
    self.survivalYearCombo:instantiate()
    self:addChild(self.survivalYearCombo)

    self.survivalMetricButtons = {}
    for _, descriptor in ipairs(SMB_DASH_SURVIVAL_METRICS) do
        self.survivalMetricButtons[#self.survivalMetricButtons + 1] =
            smbDashSegmentButton(self, descriptor,
                self.smbSurvivalMetricPressed)
    end

    self.survivalCards = SMBManager.Stats.MetricCards:new(230, 0,
        self.width - 230, 100)
    self.survivalCards:initialise()
    self.survivalCards:instantiate()
    self:addChild(self.survivalCards)

    self.survivalSummary = ISLabel:new(230, 0, SMB_DASH_SMALL, "",
        1, 1, 1, 1, UIFont.Small, true)
    self.survivalSummary:initialise()
    self.survivalSummary:instantiate()
    self:addChild(self.survivalSummary)

    self.survivalStatus = ISLabel:new(230, 0, SMB_DASH_SMALL, "",
        0.7, 0.7, 0.7, 1, UIFont.Small, true)
    self.survivalStatus:initialise()
    self.survivalStatus:instantiate()
    self:addChild(self.survivalStatus)

    self.survivalChart = SMBManager.Stats.Chart:new(230, 0,
        self.width - 230, 100)
    self.survivalChart:initialise()
    self.survivalChart:instantiate()
    self:addChild(self.survivalChart)

    self:smbSectionChanged(self.sectionCombo)
    self:smbFillLives(self.lives)
    self:smbLayout()
end

function SMBManager.Stats.Dashboard:smbFillLives(lives)
    self.lives = lives or {}
    self.lifeList:clear()
    for _, life in ipairs(self.lives) do
        self.lifeList:addItem(smbDashLifeName(life), life)
    end
    self.lifeList.selected = #self.lifeList.items > 0 and 1 or 0
    if self.lifeList.items[1] then
        self:smbSelectLife(self.lifeList.items[1].item)
    else
        self.overviewCards:smbSetCards({})
        self.overviewList:smbSetRows({})
        self.overviewStatus:setNameWithoutMoving(getText(
            "UI_SMB_Manager_StatsEmpty"))
        self:smbFillWeapons("")
    end
end

function SMBManager.Stats.Dashboard:onJoypadDownInParent(button, joypadData)
    if button == Joypad.AButton then
        joypadData.focus = self
        return true
    end
    return false
end

function SMBManager.Stats.Dashboard:onGainJoypadFocus(joypadData)
    ISUIElement.onGainJoypadFocus(self, joypadData)
    if self:getJoypadFocus() then
        self:restoreJoypadFocus(joypadData)
    else
        self:setJoypadFocusTopLeft(joypadData)
    end
end

function SMBManager.Stats.Dashboard:onLoseJoypadFocus(joypadData)
    self:clearJoypadFocus(joypadData)
    ISUIElement.onLoseJoypadFocus(self, joypadData)
end

function SMBManager.Stats.Dashboard:onJoypadDown(button, joypadData)
    local child = self:getJoypadFocus()
    if button == Joypad.BButton and self.joypadParent
            and not (child and child.isCombobox and child.expanded) then
        self:clearJoypadFocus(joypadData)
        joypadData.focus = self.joypadParent
        updateJoypadFocus(joypadData)
        return
    end
    ISPanelJoypad.onJoypadDown(self, button, joypadData)
end

function SMBManager.Stats.Dashboard:prerender()
    if self.smbPairWarning and type(SMBManager.Stats.smbPairState)
            == "function" then
        self.smbPairWarning:setVisible(
            SMBManager.Stats.smbPairState(false) == "stats_stale")
    end
    if #self.lifeList.items == 0 and self.lifeProvider
            and getTimestampMs() - self.smbRefreshAt >= 1000 then
        self.smbRefreshAt = getTimestampMs()
        local lives = self.lifeProvider()
        if lives and #lives > 0 then
            self:smbFillLives(lives)
        end
    end
    if self.smbLayoutWidth ~= self.width or self.smbLayoutHeight ~= self.height then
        self:smbLayout()
    end
    local historySection = self.sectionMode == "survival"
        or self.sectionMode == "progress" and self.progressMode == "history"
        or self.sectionMode == "activity" and self.activityMode ~= "today"
    if historySection then
        local state = SMBManager.Stats.smbHistoryState()
        if state and state.status == "building" then
            local before = tostring(state.status) .. ":"
                .. tostring(state.completed or 0)
            SMBManager.Stats.smbHistoryStep()
            state = SMBManager.Stats.smbHistoryState()
            local after = state and tostring(state.status) .. ":"
                .. tostring(state.completed or 0) or ""
            if before ~= after then
                if self.sectionMode == "progress" then
                    self:smbRefreshProgressHistory()
                elseif self.sectionMode == "activity" then
                    self:smbRefreshActivityHistory()
                else
                    self:smbRefreshSurvival()
                end
            end
        end
    end
    ISPanelJoypad.prerender(self)
end

function SMBManager.Stats.Dashboard:new(x, y, width, height, lives, provider)
    local o = ISPanelJoypad.new(self, x, y, width, height)
    o.background = false
    o.lives = lives or {}
    o.lifeProvider = provider
    o.smbRefreshAt = 0
    o.sectionMode = "overview"
    o.overviewMode = "life"
    o.weaponMetric = "kills"
    o.weaponScope = "all"
    o.progressMode = "level"
    o.progressMetric = "xp"
    o.progressPeriod = SMB_DASH_SURVIVAL_DEFAULT
    o.bodyMode = "state"
    o.activityMode = "today"
    o.activityPeriod = SMB_DASH_SURVIVAL_DEFAULT
    o.sessionMetric = "duration"
    o.sessionScope = "all"
    o.sessionEntries = {}
    o.survivalMetric = "kills"
    o.survivalPeriod = SMB_DASH_SURVIVAL_DEFAULT
    return o
end
