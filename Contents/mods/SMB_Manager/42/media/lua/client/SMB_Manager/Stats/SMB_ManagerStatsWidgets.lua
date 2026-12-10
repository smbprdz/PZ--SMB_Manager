--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

require "ISUI/ISScrollingListBox"

SMBManager = SMBManager or {} -- Shared client namespace for the Manager.
SMBManager.Stats = SMBManager.Stats or {} -- Statistics product surface.

local SMB_WIDGET_SPACING = 10 -- Vanilla options-screen spacing.
local SMB_WIDGET_SMALL = getTextManager():getFontHeight(UIFont.Small) -- Vanilla small font height.
local SMB_WIDGET_ROW = SMB_WIDGET_SMALL * 2 + 20 -- Two text lines and one compact bar.

SMBManager.Stats.AnalysisList = ISScrollingListBox:derive("SMBManagerStatsAnalysisList") -- Shared analytical list widget.

local function smbWidgetFitText(value, font, width)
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

local function smbWidgetColor(row)
    if row and row.tone == "bad" then
        return getCore():getBadHighlitedColor()
    end
    return getCore():getGoodHighlitedColor()
end

function SMBManager.Stats.AnalysisList:smbSetRows(rows)
    self:clear()
    self:setYScroll(0)
    self.smoothScrollTargetY = nil
    self.smoothScrollY = nil
    for _, row in ipairs(rows or {}) do
        self:addItem(row.label or "", row, row.tooltip)
    end
    self.selected = #self.items > 0 and 1 or 0
end

function SMBManager.Stats.AnalysisList:smbDrawRow(y, item)
    item.height = item.height or self.itemheight
    if y + self:getYScroll() + item.height < 0
            or y + self:getYScroll() >= self.height then
        return y + item.height
    end
    if self.selected == item.index then
        self:drawSelection(0, y, self.width, item.height - 1)
    elseif self.mouseoverselected == item.index and self:isMouseOver()
            and not self:isMouseOverScrollBar() then
        self:drawMouseOverHighlight(0, y, self.width, item.height - 1)
    end
    self:drawRectBorder(0, y, self.width, item.height,
        0.5, 0.4, 0.4, 0.4)
    local row = item.item or {}
    local scrollWidth = self:isVScrollBarVisible() and self.vscroll:getWidth() or 0
    local right = self.width - scrollWidth - SMB_WIDGET_SPACING
    local display = tostring(row.display or "")
    local displayWidth = getTextManager():MeasureStringX(UIFont.Small, display)
    local labelWidth = math.max(20,
        right - displayWidth - SMB_WIDGET_SPACING * 2)
    local label = smbWidgetFitText(row.label, UIFont.Small, labelWidth)
    self:drawText(label, SMB_WIDGET_SPACING, y + 5,
        1, 1, 1, 1, UIFont.Small)
    self:drawTextRight(display, right, y + 5,
        1, 1, 1, 1, UIFont.Small)
    local secondary = smbWidgetFitText(row.secondary, UIFont.Small,
        math.max(20, right - SMB_WIDGET_SPACING))
    self:drawText(secondary, SMB_WIDGET_SPACING,
        y + SMB_WIDGET_SMALL + 7, 0.68, 0.68, 0.68, 1, UIFont.Small)
    if row.ratio ~= nil then
        local ratio = math.max(0, math.min(1, tonumber(row.ratio) or 0))
        local barX = SMB_WIDGET_SPACING
        local barY = y + item.height - 7
        local barWidth = math.max(1, right - SMB_WIDGET_SPACING)
        local color = smbWidgetColor(row)
        self:drawRect(barX, barY, barWidth, 3, 0.35, 0.15, 0.15, 0.15)
        if ratio > 0 then
            self:drawRect(barX, barY,
                math.max(1, math.floor(barWidth * ratio)), 3,
                0.85, color:getR(), color:getG(), color:getB())
        elseif row.available then
            self:drawRect(barX, barY, 2, 3,
                0.85, color:getR(), color:getG(), color:getB())
        end
    end
    return y + item.height
end

function SMBManager.Stats.AnalysisList:doDrawItem(y, item, _alt)
    return self:smbDrawRow(y, item)
end

local function smbWidgetAnalysisListNew(class, x, y, width, height)
    local o = ISScrollingListBox.new(class, x, y, width, height)
    o.itemheight = SMB_WIDGET_ROW
    o.font = UIFont.Small
    o.fontHgt = SMB_WIDGET_SMALL
    o.drawBorder = true
    o.backgroundColor = {r = 0, g = 0, b = 0, a = 0.25}
    return o
end

function SMBManager.Stats.AnalysisList:new(x, y, width, height)
    return smbWidgetAnalysisListNew(self, x, y, width, height)
end
