--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

require "SMB_ManagerServer/SMB_ManagerServerPlayerIdentity"

SMBManagerServerStorage = SMBManagerServerStorage or {} -- One door to the Manager Server files: the mod storage when the game has it, the Lua folder before it.
local SMB_MANAGER_SERVER_STORAGE_ID = "SMB_ManagerServer" -- Mod id that owns the storage.
local SMB_MANAGER_SERVER_STORAGE_MIGRATION = "SMB_ManagerServer/migracao-4223/" -- Markers and guards of the Build 42.23 storage migration.
local SMB_MANAGER_SERVER_STORAGE_CHECKED = {} -- Files already checked in this session.

local function smbStorageOpen()
    if type(getModStorage) ~= "function" then
        return nil, false
    end
    local ok, store = pcall(getModStorage, SMB_MANAGER_SERVER_STORAGE_ID)
    if ok and store then
        return store, true
    end
    return nil, true
end

function SMBManagerServerStorage.smbAvailable()
    return type(getModStorage) == "function" or type(getFileReader) == "function"
end

function SMBManagerServerStorage.smbModern()
    local _, modern = smbStorageOpen()
    return modern
end

function SMBManagerServerStorage.smbReader(path)
    local store, modern = smbStorageOpen()
    if not modern then
        return getFileReader(path, false)
    end
    if not store then
        return nil
    end
    return store:reader(path)
end

function SMBManagerServerStorage.smbWriter(path, append)
    local store, modern = smbStorageOpen()
    if not modern then
        return getFileWriter(path, true, append == true)
    end
    if not store then
        return nil
    end
    if append == true then
        return store:appender(path)
    end
    return store:writer(path)
end

function SMBManagerServerStorage.smbExists(path)
    local store, modern = smbStorageOpen()
    if not modern then
        return cacheFileExists(path)
    end
    if not store then
        return nil
    end
    return store:exists(path)
end

function SMBManagerServerStorage.smbList(directory)
    local store, modern = smbStorageOpen()
    if not modern then
        return listFilesInZomboidLuaDirectory(directory)
    end
    if not store then
        return nil
    end
    return store:list(directory)
end

local function smbStorageMigrationRead(store, path)
    local opened, reader = pcall(store.reader, store, path)
    if not opened then
        return nil, true
    end
    if not reader then
        return nil, false
    end
    local lines = {}
    while true do
        local lineOk, line = pcall(reader.readLine, reader)
        if not lineOk then
            pcall(reader.close, reader)
            return nil, true
        end
        if not line then
            break
        end
        lines[#lines + 1] = line
    end
    pcall(reader.close, reader)
    return lines, false
end

local function smbStorageMigrationText(lines, format)
    if format == "lf" then
        return table.concat(lines, "\n")
    end
    local parts = {}
    for index = 1, #lines do
        parts[#parts + 1] = lines[index] .. "\r\n"
    end
    return table.concat(parts)
end

local function smbStorageMigrationWrite(store, path, text)
    local opened, writer = pcall(store.writer, store, path)
    if not opened or not writer then
        return false
    end
    local written, result = pcall(writer.write, writer, text)
    pcall(writer.close, writer)
    return written and result ~= false
end

function SMBManagerServerStorage.smbMigrate(path, joins, format)
    if type(path) ~= "string" or SMB_MANAGER_SERVER_STORAGE_CHECKED[path] then
        return nil
    end
    SMB_MANAGER_SERVER_STORAGE_CHECKED[path] = true
    local store = smbStorageOpen()
    if not store then
        return nil
    end
    local base = SMB_MANAGER_SERVER_STORAGE_MIGRATION .. SMBManagerServerPlayerIdentity.smbDigest(path) .. "-" .. string.gsub(string.match(path, "([^/]+)$") or "x", "[^%w%.%-]", "_")
    local marker = base .. ".feito.txt"
    local guard = base .. ".guarda.txt"
    local checked, done = pcall(store.exists, store, marker)
    if not checked then
        return nil
    end
    if done == true then
        pcall(store.delete, store, guard)
        return nil
    end
    local current, failed = smbStorageMigrationRead(store, guard)
    if failed then
        return nil
    end
    if not current then
        current, failed = smbStorageMigrationRead(store, path)
        if failed then
            return nil
        end
        current = current or {}
    end
    local currentText = smbStorageMigrationText(current, format)
    if not smbStorageMigrationWrite(store, guard, currentText) then
        return nil
    end
    local deleted, existedNew = pcall(store.delete, store, path)
    if not deleted then
        return nil
    end
    local old
    old, failed = smbStorageMigrationRead(store, path)
    if failed then
        if existedNew == true then
            smbStorageMigrationWrite(store, path, currentText)
        end
        return nil
    end
    old = old or {}
    local oldText = smbStorageMigrationText(old, format)
    local finalText = currentText
    local finalCount = #current
    if joins and string.sub(currentText, 1, #oldText) ~= oldText then
        finalText = oldText .. currentText
        finalCount = #old + #current
    end
    if finalText ~= "" and not smbStorageMigrationWrite(store, path, finalText) then
        smbStorageMigrationWrite(store, path, currentText)
        return nil
    end
    smbStorageMigrationWrite(store, marker, tostring(#old) .. " " .. tostring(#current) .. " " .. tostring(finalCount) .. "\r\n")
    pcall(store.delete, store, guard)
    if #old > 0 or #current > 0 then
        print("SMB Manager Server: storage moved to Build 42.23 file=" .. base .. " old=" .. tostring(#old)
            .. " new=" .. tostring(existedNew == true and #current or 0) .. " final=" .. tostring(finalCount) .. ".")
    end
    return existedNew == true
end
