--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

require "ISUI/ISPanel"

SMBManager = SMBManager or {} -- Shared client namespace for the Manager.
SMBManager.Stats = SMBManager.Stats or {} -- Statistics product surface.

local SMB_CHART_SPACING = 10 -- Vanilla options-screen spacing.
local SMB_CHART_SMALL = getTextManager():getFontHeight(UIFont.Small) -- Vanilla small font height.
local SMB_CHART_MEDIUM = getTextManager():getFontHeight(UIFont.Medium) -- Vanilla medium font height.
local SMB_CHART_GRID = 4 -- Horizontal guides shown in the plot.
local SMB_CHART_BAR_MAX = 28 -- Prevent sparse periods from becoming giant blocks.
local SMB_CHART_MARKER = 5 -- Line and state marker diameter.
local SMB_CHART_LABEL_STEP = 105 -- Minimum horizontal room for one axis label.
local SMB_CARD_HEIGHT = SMB_CHART_SMALL + SMB_CHART_MEDIUM + 20 -- One lifetime card.

local SMB_CHART_LINE_METRICS = { -- Continuous metrics rendered as lines.
    walk = true,
    vehicle = true,
    realtime = true,
}

SMBManager.Stats.MetricCards = ISPanel:derive("SMBManagerStatsMetricCards") -- Shared vanilla-style metric cards.
SMBManager.Stats.Chart = ISPanel:derive("SMBManagerStatsChart") -- Shared bounded history chart.

local function smbChartNumber(value)
    local number = tonumber(value) or 0
    if math.abs(number) >= 1000000 then
        return string.format("%.1fM", number / 1000000)
    end
    if math.abs(number) >= 1000 then
        return string.format("%.1fk", number / 1000)
    end
    if math.floor(number) ~= number then
        return string.format("%.1f", number)
    end
    return tostring(math.floor(number))
end

local function smbChartDuration(value)
    local total = math.max(0, math.floor(tonumber(value) or 0))
    local hours = math.floor(total / 3600)
    local minutes = math.floor((total % 3600) / 60)
    if hours > 0 then
        return hours .. "h " .. minutes .. "m"
    end
    if minutes > 0 then
        return minutes .. "m"
    end
    return total .. "s"
end

local function smbChartFitText(value, font, width)
    local fitted = tostring(value or "")
    if width <= 0 or getTextManager():MeasureStringX(font, fitted) <= width then
        return fitted
    end
    while #fitted > 1
            and getTextManager():MeasureStringX(font, fitted .. "...") > width do
        fitted = string.sub(fitted, 1, #fitted - 1)
    end
    return fitted .. "..."
end

local function smbChartDate(calendar, detailed)
    local year, month, day = string.match(tostring(calendar or ""),
        "^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
    if not year then
        return tostring(calendar or "")
    end
    if detailed then
        return getText("UI_SMB_Manager_StatsDateLong", day, month, year)
    end
    return getText("UI_SMB_Manager_StatsDateShort", day, month)
end

local function smbChartCardColumns(width)
    return tonumber(width) and width >= 420 and 4 or 2
end

function SMBManager.Stats.MetricCards:smbSetCards(cards)
    self.cards = cards or {}
end

function SMBManager.Stats.MetricCards:smbPreferredHeight(width)
    local columns = smbChartCardColumns(width or self.width)
    local rows = math.max(1, math.ceil(#self.cards / columns))
    return rows * SMB_CARD_HEIGHT + (rows - 1) * SMB_CHART_SPACING
end

function SMBManager.Stats.MetricCards:smbPrerender()
    ISPanel.prerender(self)
    local columns = smbChartCardColumns(self.width)
    local rows = math.max(1, math.ceil(#self.cards / columns))
    local gap = SMB_CHART_SPACING
    local cardWidth = math.max(1,
        math.floor((self.width - gap * (columns - 1)) / columns))
    local cardHeight = math.max(1,
        math.floor((self.height - gap * (rows - 1)) / rows))
    local good = getCore():getGoodHighlitedColor()
    local bad = getCore():getBadHighlitedColor()
    for index, card in ipairs(self.cards) do
        local column = (index - 1) % columns
        local row = math.floor((index - 1) / columns)
        local x = column * (cardWidth + gap)
        local y = row * (cardHeight + gap)
        local width = column == columns - 1 and self.width - x or cardWidth
        self:drawRect(x, y, width, cardHeight, 0.28, 0, 0, 0)
        self:drawRectBorder(x, y, width, cardHeight, 0.65, 0.45, 0.45, 0.45)
        local accent = card.available == false
            and {r = 0.45, g = 0.45, b = 0.45}
            or card.tone == "bad"
            and {r = bad:getR(), g = bad:getG(), b = bad:getB()}
            or {r = good:getR(), g = good:getG(), b = good:getB()}
        self:drawRect(x, y, 3, cardHeight, 0.9,
            accent.r, accent.g, accent.b)
        local label = smbChartFitText(card.label, UIFont.Small, width - 16)
        local value = smbChartFitText(card.value, UIFont.Medium, width - 16)
        local textAlpha = card.available == false and 0.55 or 1
        self:drawText(label, x + 9, y + 6,
            0.7, 0.7, 0.7, textAlpha, UIFont.Small)
        self:drawText(value, x + 9, y + SMB_CHART_SMALL + 9,
            1, 1, 1, textAlpha, UIFont.Medium)
    end
end

function SMBManager.Stats.MetricCards:prerender()
    self:smbPrerender()
end

local function smbMetricCardsNew(class, x, y, width, height)
    local o = ISPanel.new(class, x, y, width, height)
    o.background = false
    o.cards = {}
    return o
end

function SMBManager.Stats.MetricCards:new(x, y, width, height)
    return smbMetricCardsNew(self, x, y, width, height)
end

function SMBManager.Stats.Chart:smbFormatValue(value)
    if self.metric == "realtime" then
        return smbChartDuration(value)
    end
    if self.metric == "walk" or self.metric == "vehicle" then
        if (tonumber(value) or 0) >= 1000 then
            return smbChartNumber((tonumber(value) or 0) / 1000) .. " km"
        end
        return smbChartNumber(value) .. " m"
    end
    return smbChartNumber(value)
end

function SMBManager.Stats.Chart:smbSetData(buckets, summary, metric)
    self.buckets = buckets or {}
    self.summary = summary or {}
    self.metric = metric or "kills"
    self.hovered = nil
    self.maximum = 0
    for _, bucket in ipairs(self.buckets) do
        if bucket.available and bucket.value ~= nil then
            self.maximum = math.max(self.maximum, tonumber(bucket.value) or 0)
        end
    end
end

function SMBManager.Stats.Chart:smbHoveredBucket()
    if not self:isMouseOver() or #self.buckets == 0 then
        return nil
    end
    local left = 48
    local right = self.width - SMB_CHART_SPACING
    local width = math.max(1, right - left)
    local mouse = self:getMouseX()
    if mouse < left or mouse > right then
        return nil
    end
    local index = math.floor((mouse - left) * #self.buckets / width) + 1
    return math.max(1, math.min(#self.buckets, index))
end

function SMBManager.Stats.Chart:smbMouseMove()
    self.hovered = self:smbHoveredBucket()
end

function SMBManager.Stats.Chart:onMouseMove(_dx, _dy)
    self:smbMouseMove()
end

function SMBManager.Stats.Chart:smbMouseMoveOutside()
    self.hovered = nil
end

function SMBManager.Stats.Chart:onMouseMoveOutside(_dx, _dy)
    self:smbMouseMoveOutside()
end

function SMBManager.Stats.Chart:smbBucketLabel(bucket, detailed)
    if not bucket then
        return ""
    end
    local fromDay = math.floor(tonumber(bucket.fromDay) or 0) + 1
    local toDay = math.floor(tonumber(bucket.toDay) or fromDay - 1) + 1
    local first = smbChartDate(bucket.firstCalendar, detailed)
    local last = smbChartDate(bucket.lastCalendar, detailed)
    if fromDay == toDay then
        if first ~= "" then
            local key = detailed and "UI_SMB_Manager_StatsHoverDayDate"
                or "UI_SMB_Manager_StatsAxisDayDate"
            return getText(key, fromDay, first)
        end
        return getText("UI_SMB_Manager_StatsAxisDay", fromDay)
    end
    if detailed and first ~= "" and last ~= "" then
        return getText("UI_SMB_Manager_StatsHoverDaysDates",
            fromDay, toDay, first, last)
    end
    return getText("UI_SMB_Manager_StatsAxisDays", fromDay, toDay)
end

function SMBManager.Stats.Chart:smbDrawLegend(top)
    local good = getCore():getGoodHighlitedColor()
    local x = 48
    local size = math.max(5, SMB_CHART_SMALL - 4)
    local entries = {
        {key = "UI_SMB_Manager_StatsLegendRecorded", kind = "recorded"},
        {key = "UI_SMB_Manager_StatsLegendMissing", kind = "missing"},
        {key = "UI_SMB_Manager_StatsLegendCurrent", kind = "current"},
    }
    for _, entry in ipairs(entries) do
        local y = top + math.floor((SMB_CHART_SMALL - size) / 2)
        if entry.kind == "recorded" then
            self:drawRect(x, y, size, size, 0.8,
                good:getR(), good:getG(), good:getB())
        elseif entry.kind == "missing" then
            self:drawRectBorder(x, y, size, size, 0.8, 0.55, 0.55, 0.55)
        else
            self:drawRectBorder(x, y, size, size, 0.95, 1, 1, 1)
        end
        x = x + size + 4
        local label = getText(entry.key)
        self:drawText(label, x, top, 0.75, 0.75, 0.75, 1, UIFont.Small)
        x = x + getTextManager():MeasureStringX(UIFont.Small, label)
            + SMB_CHART_SPACING + 4
    end
end

function SMBManager.Stats.Chart:smbDrawGrid(left, right, top, bottom)
    local plotHeight = math.max(1, bottom - top)
    for line = 0, SMB_CHART_GRID do
        local ratio = line / SMB_CHART_GRID
        local y = bottom - math.floor(plotHeight * ratio)
        self:drawLine2(left, y, right, y, 0.25, 0.7, 0.7, 0.7)
        self:drawTextRight(smbChartNumber(self.maximum * ratio),
            left - 5, y - math.floor(SMB_CHART_SMALL / 2),
            0.7, 0.7, 0.7, 1, UIFont.Small)
    end
end

function SMBManager.Stats.Chart:smbDrawCurrent(bucket, x, top, width, height)
    if bucket.current then
        self:drawRectBorder(x, top, width, height, 0.8, 1, 1, 1)
    end
end

function SMBManager.Stats.Chart:smbDrawMissing(bucket, x, bottom, width)
    local marker = math.max(3, math.min(SMB_CHART_MARKER, width))
    local markerX = x + math.floor((width - marker) / 2)
    if bucket.recorded == 0 then
        self:drawRectBorder(markerX, bottom - marker, marker, marker,
            0.9, 0.55, 0.55, 0.55)
    elseif not bucket.available then
        self:drawRectBorder(markerX, bottom - marker, marker, marker,
            0.9, 0.8, 0.65, 0.35)
    end
end

function SMBManager.Stats.Chart:smbDrawBars(left, top, bottom, plotWidth)
    local good = getCore():getGoodHighlitedColor()
    local plotHeight = math.max(1, bottom - top)
    local slot = plotWidth / #self.buckets
    for index, bucket in ipairs(self.buckets) do
        local slotX = left + math.floor((index - 1) * slot)
        local slotWidth = math.max(1,
            math.floor(left + index * slot) - slotX)
        local barWidth = math.max(1, math.min(SMB_CHART_BAR_MAX,
            math.floor(slotWidth * 0.72)))
        local x = slotX + math.floor((slotWidth - barWidth) / 2)
        if bucket.available and bucket.value ~= nil then
            local ratio = self.maximum > 0
                and (tonumber(bucket.value) or 0) / self.maximum or 0
            local barHeight = math.floor(plotHeight * ratio)
            if (tonumber(bucket.value) or 0) == 0 then
                self:drawRect(x, bottom - 2, barWidth, 2, 0.85,
                    good:getR(), good:getG(), good:getB())
            else
                self:drawRect(x, bottom - math.max(1, barHeight),
                    barWidth, math.max(1, barHeight),
                    self.hovered == index and 0.95 or 0.72,
                    good:getR(), good:getG(), good:getB())
            end
        else
            self:smbDrawMissing(bucket, slotX, bottom, slotWidth)
        end
        self:smbDrawCurrent(bucket, slotX, top, slotWidth, plotHeight)
    end
end

function SMBManager.Stats.Chart:smbDrawLine(left, top, bottom, plotWidth)
    local good = getCore():getGoodHighlitedColor()
    local plotHeight = math.max(1, bottom - top)
    local slot = plotWidth / #self.buckets
    local previousX = nil
    local previousY = nil
    local previousIndex = nil
    for index, bucket in ipairs(self.buckets) do
        local slotX = left + math.floor((index - 1) * slot)
        local slotWidth = math.max(1,
            math.floor(left + index * slot) - slotX)
        local x = slotX + math.floor(slotWidth / 2)
        if bucket.available and bucket.value ~= nil then
            local ratio = self.maximum > 0
                and (tonumber(bucket.value) or 0) / self.maximum or 0
            local y = bottom - math.floor(plotHeight * ratio)
            if previousIndex == index - 1 then
                self:drawLine2(previousX, previousY, x, y,
                    0.8, good:getR(), good:getG(), good:getB())
            end
            local marker = SMB_CHART_MARKER
            self:drawRect(x - math.floor(marker / 2),
                y - math.floor(marker / 2), marker, marker,
                self.hovered == index and 1 or 0.85,
                good:getR(), good:getG(), good:getB())
            previousX = x
            previousY = y
            previousIndex = index
        else
            self:smbDrawMissing(bucket, slotX, bottom, slotWidth)
            previousX = nil
            previousY = nil
            previousIndex = nil
        end
        self:smbDrawCurrent(bucket, slotX, top, slotWidth, plotHeight)
    end
end

function SMBManager.Stats.Chart:smbDrawAxisLabels(left, right, bottom)
    local plotWidth = math.max(1, right - left)
    local labelCount = math.max(2, math.floor(plotWidth / SMB_CHART_LABEL_STEP))
    local every = math.max(1, math.ceil(#self.buckets / labelCount))
    local slot = plotWidth / #self.buckets
    for index, bucket in ipairs(self.buckets) do
        if index == 1 or index == #self.buckets or (index - 1) % every == 0 then
            local centre = left + (index - 0.5) * slot
            local label = self:smbBucketLabel(bucket, false)
            local width = math.max(30, math.floor(slot * every) - 4)
            label = smbChartFitText(label, UIFont.Small, width)
            local textWidth = getTextManager():MeasureStringX(UIFont.Small, label)
            local x = math.max(left, math.min(right - textWidth,
                math.floor(centre - textWidth / 2)))
            self:drawText(label, x, bottom + 4,
                0.7, 0.7, 0.7, 1, UIFont.Small)
        end
    end
end

function SMBManager.Stats.Chart:smbPrerender()
    ISPanel.prerender(self)
    self:drawRectBorder(0, 0, self.width, self.height, 0.7, 0.5, 0.5, 0.5)
    local left = 48
    local right = self.width - SMB_CHART_SPACING
    local top = SMB_CHART_SMALL + SMB_CHART_SPACING * 2
    local bottom = self.height - SMB_CHART_SMALL - SMB_CHART_SPACING
    local plotWidth = math.max(1, right - left)
    if self.hovered and self.buckets[self.hovered] then
        local bucket = self.buckets[self.hovered]
        local value = bucket.available and self:smbFormatValue(bucket.value)
            or getText("UI_SMB_Manager_NotAvailable")
        local hover = self:smbBucketLabel(bucket, true) .. ": " .. value
        self:drawText(smbChartFitText(hover, UIFont.Small,
            self.width - left - SMB_CHART_SPACING), left,
            SMB_CHART_SPACING, 1, 1, 1, 1, UIFont.Small)
    else
        self:smbDrawLegend(SMB_CHART_SPACING)
    end
    self:smbDrawGrid(left, right, top, bottom)
    if #self.buckets == 0 then
        self:drawTextCentre(getText("UI_SMB_Manager_StatsSeriesEmpty"),
            self.width / 2, self.height / 2 - SMB_CHART_SMALL / 2,
            0.7, 0.7, 0.7, 1, UIFont.Small)
        return
    end
    if SMB_CHART_LINE_METRICS[self.metric] then
        self:smbDrawLine(left, top, bottom, plotWidth)
    else
        self:smbDrawBars(left, top, bottom, plotWidth)
    end
    if self.hovered and self.buckets[self.hovered] then
        local slot = plotWidth / #self.buckets
        local x = left + math.floor((self.hovered - 1) * slot)
        local width = math.max(1, math.floor(slot))
        self:drawRectBorder(x, top, width, bottom - top,
            0.65, 1, 1, 1)
    end
    self:smbDrawAxisLabels(left, right, bottom)
end

function SMBManager.Stats.Chart:prerender()
    self:smbPrerender()
end

local function smbChartNew(class, x, y, width, height)
    local o = ISPanel.new(class, x, y, width, height)
    o.background = true
    o.backgroundColor = {r = 0, g = 0, b = 0, a = 0.25}
    o.borderColor = {r = 0.5, g = 0.5, b = 0.5, a = 0.7}
    o.buckets = {}
    o.summary = {}
    o.metric = "kills"
    o.maximum = 0
    return o
end

function SMBManager.Stats.Chart:new(x, y, width, height)
    return smbChartNew(self, x, y, width, height)
end
