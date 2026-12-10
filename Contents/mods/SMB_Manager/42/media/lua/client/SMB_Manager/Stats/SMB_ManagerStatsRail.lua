--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

require "ISUI/ISPanel"

if type(isServer) == "function" and isServer() then
    return
end

SMBManager = SMBManager or {} -- Shared client namespace for the ModSelector extension.
SMBManager.Stats = SMBManager.Stats or {} -- Telemetry surface of the clock display.

local SMB_RAIL_PAGES = 6 -- Pages the buttons walk through, matching SmbClockPages.
local SMB_RAIL_VANILLA = -1 -- Page index that hands the display back to the clock.
local SMB_RAIL_GAP = 0 -- Touching the clock body, proved in T03 across seven resolutions.
local SMB_RAIL_LARGE = {width = 12, height = 18, top = 8, bottom = 36, sink = 4, bevel = 2, rounded = 3} -- Metrics against the 156x62 body.
local SMB_RAIL_SMALL = {width = 8, height = 10, top = 4, bottom = 18, sink = 3, bevel = 1, rounded = 2} -- Metrics against the 81x32 body.
local SMB_RAIL_TOP = {r = 0.36, g = 0.38, b = 0.40, a = 1} -- Lit top of the body, where the light falls.
local SMB_RAIL_FACE = {r = 0.24, g = 0.25, b = 0.26, a = 1} -- Middle of the body.
local SMB_RAIL_FOOT = {r = 0.17, g = 0.18, b = 0.19, a = 1} -- Shaded bottom, still clear of the recess.
local SMB_RAIL_EDGE = {r = 0.46, g = 0.48, b = 0.50, a = 1} -- Outer face of the button, the part that travels.
local SMB_RAIL = nil -- Single rail owned by this file.
local SMB_RAIL_LAST_X = nil -- Last clock x seen, the cheap change detector.
local SMB_RAIL_LAST_Y = nil -- Last clock y seen.
local SMB_RAIL_BOX = nil -- Clock geometry, re-read only when it moved.
local SMB_RAIL_SHOWN_AT = 0 -- Quando a pagina corrente foi aberta, em milissegundos.
local SMB_RAIL_EXIT_MS = 8000 -- Parada a partir da qual o botao de baixo sai direto.

SMBManager.Stats.Rail = ISPanel:derive("SMBManagerStatsRail") -- Sibling of the Clock, never a child.

local function smbRailSlot(metrics, y)
    return {x = 0, y = y, w = metrics.width, h = metrics.height,
        sink = metrics.sink, bevel = metrics.bevel, rounded = metrics.rounded}
end

function SMBManager.Stats.Rail:smbAnchor(box)
    local metrics = box.w >= 120 and SMB_RAIL_LARGE or SMB_RAIL_SMALL
    local x = box.x - metrics.width - SMB_RAIL_GAP
    if self.x == x and self.y == box.y and self.width == metrics.width then

        return
    end
    self.smbTop = smbRailSlot(metrics, metrics.top)
    self.smbBottom = smbRailSlot(metrics, metrics.bottom)
    self:setX(x)
    self:setY(box.y)
    self:setWidth(metrics.width)
    self:setHeight(box.h)
end

local function smbRailButton(panel, slot, held)
    local rounded = slot.rounded
    local eaten = held and slot.sink or 0
    local x = slot.x + eaten
    local w = slot.w - eaten
    local third = math.floor(slot.h / 3)
    local bands = {
        {0, third, SMB_RAIL_TOP},
        {third, third * 2, SMB_RAIL_FACE},
        {third * 2, slot.h, SMB_RAIL_FOOT}
    }
    for _, band in ipairs(bands) do
        local first = math.max(band[1], rounded)
        local after = math.min(band[2], slot.h - rounded)
        local tone = band[3]
        if after > first then
            panel:drawRect(x, slot.y + first, w, after - first,
                tone.a, tone.r, tone.g, tone.b)
        end
    end

    for step = 0, rounded - 1 do
        local bite = rounded - step
        panel:drawRect(x + bite, slot.y + step, w - bite, 1,
            SMB_RAIL_TOP.a, SMB_RAIL_TOP.r, SMB_RAIL_TOP.g, SMB_RAIL_TOP.b)
        panel:drawRect(x + bite, slot.y + slot.h - 1 - step, w - bite, 1,
            SMB_RAIL_FOOT.a, SMB_RAIL_FOOT.r, SMB_RAIL_FOOT.g, SMB_RAIL_FOOT.b)
    end
    panel:drawRect(x, slot.y + rounded, slot.bevel, slot.h - rounded * 2,
        SMB_RAIL_EDGE.a, SMB_RAIL_EDGE.r, SMB_RAIL_EDGE.g, SMB_RAIL_EDGE.b)
    panel:drawRect(x + rounded, slot.y, w - rounded, 1,
        SMB_RAIL_EDGE.a, SMB_RAIL_EDGE.r, SMB_RAIL_EDGE.g, SMB_RAIL_EDGE.b)
    panel:drawRect(x + rounded, slot.y + slot.h - 1, w - rounded, 1,
        SMB_RAIL_EDGE.a, SMB_RAIL_EDGE.r, SMB_RAIL_EDGE.g, SMB_RAIL_EDGE.b)
end

function SMBManager.Stats.Rail:render()
    if self.smbTop then
        smbRailButton(self, self.smbTop, self.smbHeld == "top")
    end
    if self.smbBottom then
        smbRailButton(self, self.smbBottom, self.smbHeld == "bottom")
    end
end

local function smbRailInside(slot, x, y)
    return slot ~= nil and x >= slot.x and x < slot.x + slot.w
        and y >= slot.y and y < slot.y + slot.h
end

local function smbRailSelect(index)
    if type(SMBManager.smbRuntimeInvoke) ~= "function" then
        return
    end

    SMB_RAIL_SHOWN_AT = getTimestampMs()
    SMBManager.smbRuntimeInvoke("smbManagerStatsPage", index)
end

local function smbRailDwelt()
    return SMB_RAIL_SHOWN_AT > 0
        and (getTimestampMs() - SMB_RAIL_SHOWN_AT) >= SMB_RAIL_EXIT_MS
end

function SMBManager.Stats.Rail:onMouseDown(x, y)
    local atual = self.smbPage or SMB_RAIL_VANILLA
    if smbRailInside(self.smbTop, x, y) then
        self.smbHeld = "top"
        self.smbPage = atual + 1
    elseif smbRailInside(self.smbBottom, x, y) then
        self.smbHeld = "bottom"
        if atual ~= SMB_RAIL_VANILLA and smbRailDwelt() then
            self.smbPage = SMB_RAIL_VANILLA
        else
            self.smbPage = atual - 1
        end
    else
        return true
    end

    if self.smbPage >= SMB_RAIL_PAGES or self.smbPage < SMB_RAIL_VANILLA then
        self.smbPage = SMB_RAIL_VANILLA
    end
    smbRailSelect(self.smbPage)
    return true
end

function SMBManager.Stats.Rail:onMouseUp(x, y)
    self.smbHeld = nil
    return true
end

function SMBManager.Stats.Rail:onMouseUpOutside(x, y)
    self.smbHeld = nil
    return true
end

local function smbRailGeometry(clock)
    local x = clock:getX()
    local y = clock:getY()
    if SMB_RAIL_BOX and x == SMB_RAIL_LAST_X and y == SMB_RAIL_LAST_Y then
        return SMB_RAIL_BOX
    end
    SMB_RAIL_LAST_X = x
    SMB_RAIL_LAST_Y = y
    SMB_RAIL_BOX = {x = x, y = y, w = clock:getWidth(), h = clock:getHeight()}
    return SMB_RAIL_BOX
end

local function smbRailOnScreen(box)
    if box.screenW == nil then
        box.screenW = getCore():getScreenWidth()
        box.screenH = getCore():getScreenHeight()
    end
    return box.x >= 0 and box.y >= 0
        and box.x + box.w <= box.screenW
        and box.y + box.h <= box.screenH
end

local function smbRailFollow()
    local rail = SMB_RAIL
    if not rail then
        return
    end
    local clock = UIManager.getClock()
    local box = clock ~= nil and clock:isVisible() and clock:isDateVisible()
        and smbRailGeometry(clock) or nil
    local shown = box ~= nil and smbRailOnScreen(box)
    if shown then
        rail:smbAnchor(box)
    elseif rail.smbPage ~= SMB_RAIL_VANILLA then

        rail.smbPage = SMB_RAIL_VANILLA
        smbRailSelect(SMB_RAIL_VANILLA)
    end
    if rail:isVisible() ~= shown then
        rail:setVisible(shown)
    end
end

local function smbRailAttach()
    if SMB_RAIL then
        return
    end
    SMB_RAIL_BOX = nil
    local rail = SMBManager.Stats.Rail:new(0, 0, 1, 1)
    rail:initialise()
    rail:instantiate()
    rail.backgroundColor.a = 0
    rail.borderColor.a = 0
    rail.smbPage = SMB_RAIL_VANILLA
    rail:addToUIManager()
    SMB_RAIL = rail
end

Events.OnGameStart.Add(smbRailAttach)
Events.OnPostUIDraw.Add(smbRailFollow)
