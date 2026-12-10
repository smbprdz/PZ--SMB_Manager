--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

SMBManager = SMBManager or {} -- Shared client namespace for the ModSelector extension.

local SMB_MANAGER_PROBE_PREFIX = "SMB Manager: server probe " -- Prefix every probe line carries in console.txt.
local SMB_MANAGER_PROBE_NAME = "SMB_Probe_Temp" -- Candidate name that is only validated, never created.
local SMB_MANAGER_PROBE_MAX_LIST = 12 -- Cap on profile names printed so the log stays readable.
local SMB_MANAGER_PROBE_DONE = false -- Guards the probe so it reports once per session.

local function smbProbeLine(text)
    print(SMB_MANAGER_PROBE_PREFIX .. text)
end

local function smbProbeManager()
    if type(getServerSettingsManager) ~= "function" then
        return nil
    end
    local reached, manager = pcall(getServerSettingsManager)
    if not reached or not manager then
        return nil
    end
    return manager
end

local function smbProbeAsk(owner, method, label, ...)
    if not owner or type(owner[method]) ~= "function" then
        smbProbeLine(label .. "=unavailable")
        return nil
    end
    local answered, value = pcall(owner[method], owner, ...)
    if not answered then
        smbProbeLine(label .. "=failed detail=" .. tostring(value))
        return nil
    end
    smbProbeLine(label .. "=" .. tostring(value))
    return value
end

local function smbProbeSuffixes(manager)
    local list = smbProbeAsk(manager, "getSuffixes", "suffixes")
    if not list or type(list.size) ~= "function" then
        return
    end
    local sized, count = pcall(list.size, list)
    if not sized then
        return
    end
    for index = 1, count do
        local read, suffix = pcall(list.get, list, index - 1)
        smbProbeLine("suffix[" .. tostring(index) .. "]=" .. tostring(read and suffix or "failed"))
    end
end

local function smbProbeProfiles(manager, count)
    if not count or count <= 0 then
        return nil
    end
    local first = nil
    for index = 1, math.min(count, SMB_MANAGER_PROBE_MAX_LIST) do
        local found, settings = pcall(manager.getSettingsByIndex, manager, index - 1)
        if not found or not settings then
            smbProbeLine("profile[" .. tostring(index) .. "]=failed")
        else
            smbProbeLine("profile[" .. tostring(index) .. "]=loaded")
            first = first or settings
        end
    end
    if count > SMB_MANAGER_PROBE_MAX_LIST then
        smbProbeLine("profile_list_truncated_at=" .. tostring(SMB_MANAGER_PROBE_MAX_LIST))
    end
    return first
end

local function smbProbeOptionTrees(settings)
    if not settings then
        return
    end
    smbProbeAsk(settings, "loadFiles", "load_files")
    local reached, options = pcall(settings.getServerOptions, settings)
    if reached and options then
        smbProbeAsk(options, "getNumOptions", "server_option_count")
    else
        smbProbeLine("server_option_count=unavailable")
    end
    local opened, sandbox = pcall(settings.getSandboxOptions, settings)
    if opened and sandbox then
        smbProbeAsk(sandbox, "getNumOptions", "sandbox_option_count")
    else
        smbProbeLine("sandbox_option_count=unavailable")
    end
    smbProbeAsk(settings, "isValid", "profile_valid")
    smbProbeAsk(settings, "getErrorMsg", "profile_error")
    smbProbeAsk(settings, "getNumSpawnRegions", "spawn_region_count")
end

function SMBManager.smbServerProbeRun()
    if SMB_MANAGER_PROBE_DONE then
        return
    end
    SMB_MANAGER_PROBE_DONE = true
    local manager = smbProbeManager()
    if not manager then
        smbProbeLine("manager=unavailable")
        return
    end
    smbProbeLine("manager=ok")
    local folderRead, folder = pcall(manager.getSettingsFolder, manager)
    smbProbeLine("settings_folder="
        .. tostring(folderRead and folder and "available" or "unavailable"))
    smbProbeAsk(manager, "readAllSettings", "read_all_settings")
    local count = smbProbeAsk(manager, "getSettingsCount", "settings_count")
    smbProbeSuffixes(manager)
    local first = smbProbeProfiles(manager, count)
    smbProbeOptionTrees(first)
    smbProbeAsk(manager, "isValidNewName", "valid_new_name", SMB_MANAGER_PROBE_NAME)
    smbProbeLine("done")
end
