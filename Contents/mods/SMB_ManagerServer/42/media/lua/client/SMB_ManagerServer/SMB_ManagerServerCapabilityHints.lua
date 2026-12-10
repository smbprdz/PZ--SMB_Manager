--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

SMBManagerServerCapabilityHints = SMBManagerServerCapabilityHints or {} -- Says why a button is unavailable and who can grant it.

local H = SMBManagerServerCapabilityHints -- Client-side namespace.
local SMB_MANAGER_HINT_MAX_ROLES = 6 -- Roles named in one hint before it summarizes.
local VANILLA = { -- Each vanilla admin button and the capability its own updateButtons reads.
    CHECKSTATS = {"CanSeePlayersStats"},
    ITEMLIST = {"AddItem"},
    SEEOPTIONS = {"SeePublicServerOptions"},
    NONPVPZONE = {"CanSetupNonPVPZone"},
    SEEFACTIONS = {"FactionCheat"},
    SEEROLES = {"RolesRead"},
    SEEUSERS = {"SeeNetworkUsers"},
    SEESAFEHOUSES = {"CanSetupSafehouses"},
    SAFEZONE = {"CanSetupSafehouses"},
    SEETICKETS = {"AnswerTickets"},
    MINISCOREBOARD = {"SeePlayersConnected"},
    SANDBOX = {"SandboxOptions"},
    CLIMATE = {"ClimateManager"},
    STATISTICS = {"GetStatistic"},
    PVPLOGTOOL = {"PVPLogTool"},
    ZONE_EDITOR = {"CanSetupSafehouses", "CanSetupNonPVPZone"}
}
local SMB = { -- Each SMB button and the SMB capability the server checks for it.
    SMB_HISTORY = "player_history",
    SMB_ACTIONS = "player_history",
    SMB_RADAR = "player_history",
    SMB_EVENTS = "announce",
    SMB_LIVE = "audit_read",
    SMB_STAFF = "staff_manage",
    SMB_DETAILS = "audit_read"
}

local function text(key, ...)
    if type(getText) ~= "function" then
        return key
    end
    local ok, value = pcall(getText, key, ...)
    return ok and value or key
end

function H.smbGranters(name)
    local capability = Capability and Capability[name] or nil
    if capability == nil or type(getRoles) ~= "function" then
        return nil
    end
    local ok, found = pcall(function()
        local roles = getRoles()
        local names = {}
        for index = 0, roles:size() - 1 do
            local role = roles:get(index)
            if role:hasCapability(capability) then
                names[#names + 1] = role:getName()
            end
        end
        return names
    end)
    if not ok or type(found) ~= "table" or #found < 1 then
        return nil
    end
    return found
end

function H.smbJoin(names)
    if type(names) ~= "table" or #names < 1 then
        return nil
    end
    local joined = names[1]
    for index = 2, #names do
        if index > SMB_MANAGER_HINT_MAX_ROLES then
            return joined .. ", ..."
        end
        joined = joined .. ", " .. names[index]
    end
    return joined
end

function H.smbVanillaHint(internal)
    local wanted = VANILLA[internal]
    if wanted == nil then
        return nil
    end
    local missing = {}
    for index = 1, #wanted do
        missing[#missing + 1] = wanted[index]
    end
    local named = H.smbJoin(missing)
    local granters = nil
    for index = 1, #wanted do
        granters = granters or H.smbGranters(wanted[index])
    end
    local roles = H.smbJoin(granters)
    if roles == nil then
        return text("UI_SMB_ManagerServer_HintMissingCapability", named)
    end
    return text("UI_SMB_ManagerServer_HintMissingCapabilityRoles", named, roles)
end

function H.smbServerAnswered()
    if type(SMBManagerServer) ~= "table" or type(SMBManagerServer.smbGetSnapshot) ~= "function" then
        return false
    end
    local ok, snapshot = pcall(SMBManagerServer.smbGetSnapshot)
    return ok and type(snapshot) == "table" and snapshot.ok == true
        and type(snapshot.capabilities) == "table"
end

function H.smbSmbHint(internal)
    local capability = SMB[internal]
    if capability == nil then
        return nil
    end
    if not H.smbServerAnswered() then
        return text("UI_SMB_ManagerServer_HintServerSilent", capability)
    end
    return text("UI_SMB_ManagerServer_HintMissingSmbCapability", capability)
end

function H.smbDescribe(button)
    if type(button) ~= "table" or type(button.internal) ~= "string" then
        return nil
    end
    if button.enable ~= false then
        return nil
    end
    return H.smbVanillaHint(button.internal) or H.smbSmbHint(button.internal)
end

function H.smbApply(panel)
    if type(panel) ~= "table" or type(panel.getChildren) ~= "function" then
        return 0
    end
    local ok, children = pcall(function() return panel:getChildren() end)
    if not ok or children == nil then
        return 0
    end
    local explained = 0
    for _, child in pairs(children) do
        if type(child) == "table" and type(child.internal) == "string" then
            local hint = H.smbDescribe(child)
            if hint ~= nil then
                if child.smbManagerServerOriginalTooltip == nil then
                    child.smbManagerServerOriginalTooltip = child.tooltip or false
                end
                child.tooltip = hint
                explained = explained + 1
            elseif child.smbManagerServerOriginalTooltip ~= nil then
                child.tooltip = child.smbManagerServerOriginalTooltip ~= false
                    and child.smbManagerServerOriginalTooltip or nil
                child.smbManagerServerOriginalTooltip = nil
            end
        end
    end
    return explained
end
