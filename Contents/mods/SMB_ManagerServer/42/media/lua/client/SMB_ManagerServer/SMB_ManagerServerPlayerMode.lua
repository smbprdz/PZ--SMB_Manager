--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

SMBManagerServerPlayerMode = SMBManagerServerPlayerMode or {} -- Hides the administrative furniture without touching authority.

local M = SMBManagerServerPlayerMode -- Client-side namespace.
M.ADMIN = "admin" -- The debug menu is visible.
M.PLAYER = "player" -- The debug menu is hidden.
local SMB_MANAGER_MODE_OPTION = "UI.HideDebugContextMenuOptions" -- The game's own switch, read by ISContextMenu.addDebugOption.

local function debugOptions()
    if type(getDebugOptions) ~= "function" then
        return nil
    end
    local ok, options = pcall(getDebugOptions)
    if not ok or options == nil or type(options.getBoolean) ~= "function"
        or type(options.setBoolean) ~= "function" then
        return nil
    end
    return options
end

local function smbGameVersion()
    if type(getCore) ~= "function" then
        return nil
    end
    local core = getCore()
    if core == nil or type(core.getVersionNumber) ~= "function" then
        return nil
    end
    return core:getVersionNumber()
end

local function smbCanSetAdminTag(version)
    if type(version) ~= "string" then
        return false
    end
    local minor = tonumber(version:match("^42%.(%d+)%.") or version:match("^42%.(%d+)$"))
    return minor ~= nil and minor >= 20 and minor <= 22
end

local function localPlayer()
    if type(getPlayer) ~= "function" then
        return nil
    end
    local ok, player = pcall(getPlayer)
    if not ok or player == nil then
        return nil
    end
    return player
end

function M.smbAvailable()
    return debugOptions() ~= nil
end

function M.smbCurrent()
    local options = debugOptions()
    if options == nil then
        return M.ADMIN
    end
    local ok, hidden = pcall(function() return options:getBoolean(SMB_MANAGER_MODE_OPTION) end)
    if ok and hidden == true then
        return M.PLAYER
    end
    return M.ADMIN
end

function M.smbTagVisible()
    local player = localPlayer()
    if player == nil or type(player.isShowAdminTag) ~= "function" then
        return nil
    end
    local ok, visible = pcall(function() return player:isShowAdminTag() end)
    if not ok then
        return nil
    end
    return visible == true
end

function M.smbApply(mode)
    if mode ~= M.ADMIN and mode ~= M.PLAYER then
        return false, "mode_invalid"
    end
    local options = debugOptions()
    if options == nil then
        return false, "debug_options_unavailable"
    end
    local hide = mode == M.PLAYER
    local ok = pcall(function() options:setBoolean(SMB_MANAGER_MODE_OPTION, hide) end)
    if not ok then
        return false, "debug_options_refused"
    end
    local version = smbGameVersion()
    if version == "42.22.2" and type(options.save) == "function" then
        options:save()
    end
    if smbCanSetAdminTag(version) then
        local player = localPlayer()
        if player ~= nil and type(player.setShowAdminTag) == "function" then
            local applied = pcall(function() player:setShowAdminTag(not hide) end)
            if applied and type(sendPlayerExtraInfo) == "function" then
                pcall(sendPlayerExtraInfo, player)
            end
        end
    end
    return true, mode
end

function M.smbToggle()
    if M.smbCurrent() == M.PLAYER then
        return M.smbApply(M.ADMIN)
    end
    return M.smbApply(M.PLAYER)
end

function M.smbLabelKey()
    if M.smbCurrent() == M.PLAYER then
        return "UI_SMB_ManagerServer_ModePlayer"
    end
    return "UI_SMB_ManagerServer_ModeAdmin"
end

function M.smbTooltipKey()
    local playerMode = M.smbCurrent() == M.PLAYER
    if smbCanSetAdminTag(smbGameVersion()) then
        return playerMode and "UI_SMB_ManagerServer_ModePlayerTooltip" or "UI_SMB_ManagerServer_ModeAdminTooltip"
    end
    return playerMode and "UI_SMB_ManagerServer_ModePlayerDebugTooltip" or "UI_SMB_ManagerServer_ModeAdminDebugTooltip"
end
