--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

SMBManagerServerItemSpawn = SMBManagerServerItemSpawn or {} -- Routes the vanilla item list through server authorization.

local S = SMBManagerServerItemSpawn -- Client-side namespace.
S.MAX_COUNT = 100 -- Same ceiling the vanilla Add X already imposes.
local SMB_MANAGER_SPAWN_MAX_QUEUE = 16 -- Bound on batches waiting for the server.
local batch = nil -- Clicks accumulated inside the current frame.
local queue = {} -- Batches waiting to be asked, one request in flight at a time.
local inFlight = nil -- The chunk currently awaiting a server answer.
local patchedClass = nil -- The item list class this module has already patched.

SMB_MANAGER_SERVER_ITEM_LIST_ORIGINAL_ADD = SMB_MANAGER_SERVER_ITEM_LIST_ORIGINAL_ADD or nil -- Vanilla addItem, preserved.

local function text(key, ...)
    if type(getText) ~= "function" then
        return key
    end
    local ok, value = pcall(getText, key, ...)
    return ok and value or key
end

local function tell(message)
    local player = type(getPlayer) == "function" and getPlayer() or nil
    if player == nil or type(HaloTextHelper) ~= "table" or type(HaloTextHelper.addText) ~= "function" then
        return false
    end
    local ok = pcall(HaloTextHelper.addText, player, message)
    return ok == true
end

local function describe(list, item)
    local ok, target, fullType = pcall(function()
        local index = list.viewer.playerSelect.selected - 1
        local holder = getSpecificPlayer(index)
        if holder == nil or holder:isDead() then
            return nil, nil
        end
        return holder:getUsername(), luautils.trim(item:getFullName())
    end)
    if not ok or type(target) ~= "string" or type(fullType) ~= "string" or fullType == "" then
        return nil, nil
    end
    return target, fullType
end

function S.smbAvailable()
    return type(isClient) == "function" and isClient() == true
        and type(SMBManagerServer) == "table"
        and type(SMBManagerServer.smbRequestPlayerAction) == "function"
end

function S.smbAccumulate(list, item)
    if not S.smbAvailable() then
        return false
    end
    local target, fullType = describe(list, item)
    if target == nil then
        return false
    end
    if batch ~= nil and (batch.target ~= target or batch.fullType ~= fullType) then
        if #queue >= SMB_MANAGER_SPAWN_MAX_QUEUE then
            return false
        end
        queue[#queue + 1] = batch
        batch = nil
    end
    if batch == nil then
        batch = {target = target, fullType = fullType, count = 0}
    end
    batch.count = batch.count + 1
    return true
end

function S.smbFlush()
    if batch ~= nil then
        if #queue >= SMB_MANAGER_SPAWN_MAX_QUEUE then
            batch = nil
            tell(text("UI_SMB_ManagerServer_SpawnBusy"))
            return false
        end
        queue[#queue + 1] = batch
        batch = nil
    end
    if inFlight ~= nil or #queue < 1 then
        return false
    end
    local head = queue[1]
    local chunk = head.count
    if chunk > S.MAX_COUNT then
        chunk = S.MAX_COUNT
    end
    head.count = head.count - chunk
    if head.count < 1 then
        table.remove(queue, 1)
    end
    local requested = SMBManagerServer.smbRequestPlayerAction("spawn_item", head.target,
        {itemFullType = head.fullType, count = chunk})
    if not requested then
        tell(text("UI_SMB_ManagerServer_SpawnUnavailable"))
        return false
    end
    inFlight = {target = head.target, fullType = head.fullType, count = chunk}
    return true
end

function S.smbPending()
    return #queue + (batch ~= nil and 1 or 0) + (inFlight ~= nil and 1 or 0)
end

function S.smbReset()
    batch, queue, inFlight = nil, {}, nil
end

function smbManagerServerItemSpawnOnGrant(payload)
    if type(payload) ~= "table" or payload.action ~= "spawn_item" then
        return false
    end
    local chunk = inFlight
    inFlight = nil
    if chunk == nil then
        return false
    end
    local granted = tonumber(payload.granted) or 0
    local requested = tonumber(payload.requested) or chunk.count
    if payload.outcome == "completed" then
        tell(text("UI_SMB_ManagerServer_SpawnGranted", tostring(granted), chunk.fullType, chunk.target))
    elseif payload.outcome == "partial" then
        tell(text("UI_SMB_ManagerServer_SpawnPartial", tostring(granted), tostring(requested),
            chunk.fullType, tostring(payload.reason or "unknown")))
    else
        queue = {}
        tell(text("UI_SMB_ManagerServer_SpawnFailed", chunk.fullType, tostring(payload.reason or "unknown")))
    end
    return true
end

function smbManagerServerItemSpawnOnRefused(reason)
    local chunk = inFlight
    inFlight = nil
    if chunk == nil then
        return false
    end
    queue = {}
    tell(text("UI_SMB_ManagerServer_SpawnRefused", chunk.fullType, tostring(reason or "unknown")))
    return true
end

function smbManagerServerItemSpawnAddItem(list, item)
    if S.smbAccumulate(list, item) then
        return
    end
    if type(SMB_MANAGER_SERVER_ITEM_LIST_ORIGINAL_ADD) == "function" then
        return SMB_MANAGER_SERVER_ITEM_LIST_ORIGINAL_ADD(list, item)
    end
end

function S.smbEnsurePatch()
    if type(ISItemsListTable) ~= "table" then
        return false
    end
    if patchedClass == ISItemsListTable then
        return true
    end
    if ISItemsListTable.addItem ~= smbManagerServerItemSpawnAddItem then
        SMB_MANAGER_SERVER_ITEM_LIST_ORIGINAL_ADD = ISItemsListTable.addItem
    end
    ISItemsListTable.addItem = smbManagerServerItemSpawnAddItem
    patchedClass = ISItemsListTable
    return true
end

function S.smbTick()
    S.smbEnsurePatch()
    S.smbFlush()
end

if type(isClient) == "function" and isClient() and Events and Events.OnTick and Events.OnTick.Add then
    Events.OnTick.Add(S.smbTick)
end
