--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

if type(isServer) == "function" and isServer() then return end
local SMB_MANAGER_SERVER_PAGE = "SMB_ManagerServer" -- Option prefix of the single SMB sandbox category; vanilla renames the page to its translated title.
local SMB_MANAGER_SERVER_GROUPS = { -- Internal presentation groups for the vanilla renderer.
    {prefix = "PlayersCommand", title = "Administration"},
    {prefix = "PlayersOffline24", title = "Administration"},
    {prefix = "SetHours", title = "Administration"},
    {prefix = "GetHours", title = "Administration"},
    {prefix = "PresenceJoinNoticeEnabled", title = "Announcements"},
    {prefix = "PresenceJoinNoticeTemplate", title = "Announcements"},
    {prefix = "PresenceLeaveNoticeEnabled", title = "Announcements"},
    {prefix = "PresenceLeaveNoticeTemplate", title = "Announcements"},
    {prefix = "EnableModWatch", title = "WorkshopMonitoring"},
    {prefix = "WorkshopPollingIntervalMinutes", title = "WorkshopMonitoring"},
    {prefix = "WorkshopAutoRestart", title = "WorkshopMonitoring"},
    {prefix = "RestartDelayMinutes", title = "WorkshopMonitoring"},
    {prefix = "GuardVehicleCommands", title = "Protection"},
    {prefix = "GuardPlayerCommands", title = "Protection"},
    {prefix = "GuardWorldCommands", title = "Protection"}
}

local function smbManagerServerGroupForSetting(name)
    local suffix = string.match(tostring(name or ""), "^SMB_ManagerServer%.(.+)$")
    if not suffix then
        return nil
    end
    for _, group in ipairs(SMB_MANAGER_SERVER_GROUPS) do
        if suffix == group.prefix then
            return group.title
        end
    end
    return nil
end

local function smbManagerServerIsOwnPage(page)
    local first = type(page) == "table" and type(page.settings) == "table" and page.settings[1]
    return type(first) == "table"
        and string.sub(tostring(first.name), 1, #SMB_MANAGER_SERVER_PAGE + 1) == SMB_MANAGER_SERVER_PAGE .. "."
end

local function smbManagerServerDecorateSettingsTable(pages)
    if type(pages) ~= "table" then
        return pages
    end
    for _, page in ipairs(pages) do
        if smbManagerServerIsOwnPage(page) then
            local previous = nil
            for _, setting in ipairs(page.settings) do
                local group = smbManagerServerGroupForSetting(setting and setting.name)
                if group and group ~= previous then
                    setting.title = "SMB_ManagerServer_" .. group
                    previous = group
                end
            end
        end
    end
    return pages
end

local function smbManagerServerInstallSandboxGroups()
    if type(ServerSettingsScreen) ~= "table" or type(ServerSettingsScreen.getSandboxSettingsTable) ~= "function" then
        return false
    end
    if ServerSettingsScreen.smbManagerServerSandboxGroupsInstalled then
        return true
    end
    local original = ServerSettingsScreen.getSandboxSettingsTable
    ServerSettingsScreen.getSandboxSettingsTable = function(...)
        return smbManagerServerDecorateSettingsTable(original(...))
    end
    ServerSettingsScreen.smbManagerServerSandboxGroupsInstalled = true
    return true
end

smbManagerServerInstallSandboxGroups()

local function smbManagerServerSandboxGroupsOnMainMenuEnter()
    smbManagerServerInstallSandboxGroups()
end

Events.OnMainMenuEnter.Add(smbManagerServerSandboxGroupsOnMainMenuEnter)

local function smbManagerServerSandboxGroupsRetry()
    if smbManagerServerInstallSandboxGroups() then
        Events.OnTick.Remove(smbManagerServerSandboxGroupsRetry)
    end
end

Events.OnTick.Add(smbManagerServerSandboxGroupsRetry)
