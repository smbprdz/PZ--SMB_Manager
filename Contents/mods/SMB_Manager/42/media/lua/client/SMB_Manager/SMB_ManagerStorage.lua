--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

SMBManagerStorage = SMBManagerStorage or {} -- One door to the Manager files: the mod storage when the game has it, the Lua folder before it.
local SMB_MANAGER_STORAGE_ID = "SMB_Manager" -- Mod id that owns the storage.
local SMB_MANAGER_STORAGE_MARK = "SMB_Manager/migracao-4223.feito.txt" -- Written once the files of the Lua folder were copied in.
local SMB_MANAGER_STORAGE_OWN = {"SMB_Manager_Destination.ini", "SMB_Manager_Audio.ini", "SMB_Manager_ModOptions.ini", "SMB_Manager_WorkshopDates.ini"} -- Files this mod writes and keeps between sessions.
local SMB_MANAGER_STORAGE_MAX_LINES = 65536 -- A longer file stays where it is and keeps being read from the Lua folder.
local SMB_MANAGER_STORAGE_CHECKED = false -- The copy was tried in this session.

local function smbStorageOpen()
    if type(getModStorage) ~= "function" then
        return nil, false
    end
    local ok, store = pcall(getModStorage, SMB_MANAGER_STORAGE_ID)
    if ok and store then
        return store, true
    end
    return nil, true
end

local function smbStorageLines(store, name)
    local reader = store:reader(name)
    if not reader then
        return nil
    end
    local lines = {}
    local line = reader:readLine()
    while line do
        if #lines >= SMB_MANAGER_STORAGE_MAX_LINES then
            reader:close()
            return nil
        end
        lines[#lines + 1] = line
        line = reader:readLine()
    end
    reader:close()
    return lines
end

local function smbStorageCopy(store, name)
    local lines = smbStorageLines(store, name)
    if not lines then
        return false
    end
    local writer = store:writer(name)
    if not writer then
        return false
    end
    for _, line in ipairs(lines) do
        writer:write(line .. "\r\n")
    end
    writer:close()
    return true
end

local function smbStorageMigrate(store)
    if SMB_MANAGER_STORAGE_CHECKED then
        return
    end
    SMB_MANAGER_STORAGE_CHECKED = true
    local ok, result = pcall(function()
        if store:exists(SMB_MANAGER_STORAGE_MARK) then
            return nil
        end
        local copied = 0
        for _, name in ipairs(SMB_MANAGER_STORAGE_OWN) do
            if smbStorageCopy(store, name) then
                copied = copied + 1
            end
        end
        local mark = store:writer(SMB_MANAGER_STORAGE_MARK)
        if mark then
            mark:write(tostring(copied) .. "\r\n")
            mark:close()
        end
        return copied
    end)
    if ok and result ~= nil then
        print("SMB Manager: files moved to the mod storage of Build 42.23 copied=" .. tostring(result) .. ".")
    elseif not ok then
        print("SMB Manager: the files stay in the Lua folder this session (" .. tostring(result) .. ").")
    end
end

function SMBManagerStorage.smbAvailable()
    return type(getModStorage) == "function" or type(getFileReader) == "function"
end

function SMBManagerStorage.smbModern()
    local _, modern = smbStorageOpen()
    return modern
end

function SMBManagerStorage.smbReader(name)
    local store, modern = smbStorageOpen()
    if not modern then
        return getFileReader(name, false)
    end
    if not store then
        return nil
    end
    smbStorageMigrate(store)
    return store:reader(name)
end

function SMBManagerStorage.smbWriter(name, append)
    local store, modern = smbStorageOpen()
    if not modern then
        return getFileWriter(name, true, append == true)
    end
    if not store then
        return nil
    end
    smbStorageMigrate(store)
    if append == true then
        return store:appender(name)
    end
    return store:writer(name)
end
