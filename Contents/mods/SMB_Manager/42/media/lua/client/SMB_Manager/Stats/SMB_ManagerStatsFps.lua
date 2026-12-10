--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

if isServer() then return end

require "ISUI/ISEquippedItem"

SMBManager = SMBManager or {} -- Shared client namespace.
SMBManager.Stats = SMBManager.Stats or {} -- State read by the digital clock.

local SMB_FPS_RENDER = ISEquippedItem.renderFPS -- Vanilla updates its text after drawing it.
local SMB_FPS_DRAWING = false -- True until every widget has drawn the same text.
local SMB_FPS_PENDING = nil -- The first equipped widget to request the next sample.
local SMB_FPS_TEXT = nil -- Last vanilla text parsed for the clock.
local SMB_FPS_VALUE = nil -- Numeric prefix of that text.

local function smbFpsOverlayVisible()
    if not ISFPS or not ISFPS.start then return false end
    for i = 0, getNumActivePlayers() - 1 do
        local data = getPlayerData(i)
        local equipped = data and data.equipped
        if equipped and equipped.invBtn and equipped:isVisible() then return true end
    end
    return false
end

local function smbFpsBeginDraw()
    SMB_FPS_DRAWING = smbFpsOverlayVisible()
    SMB_FPS_PENDING = nil
    local text = SMB_FPS_DRAWING and ISEquippedItem.text or nil
    if text ~= SMB_FPS_TEXT then
        SMB_FPS_TEXT = text
        SMB_FPS_VALUE = type(text) == "string" and tonumber(text:match("^FPS:%s*(%d+)")) or nil
    end
    SMBManager.Stats.overlayFPSDrawn = SMB_FPS_VALUE
end

local function smbFpsRender(self)
    if SMB_FPS_DRAWING then
        SMB_FPS_PENDING = SMB_FPS_PENDING or self
        return
    end
    SMB_FPS_RENDER(self)
end

local function smbFpsEndDraw()
    local equipped = SMB_FPS_PENDING
    SMB_FPS_PENDING = nil
    SMB_FPS_DRAWING = false
    SMBManager.Stats.overlayFPSDrawn = nil
    if equipped then SMB_FPS_RENDER(equipped) end
end

ISEquippedItem.renderFPS = smbFpsRender
Events.OnPreUIDraw.Add(smbFpsBeginDraw)
Events.OnPostUIDraw.Add(smbFpsEndDraw)
