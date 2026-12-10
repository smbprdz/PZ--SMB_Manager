--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

SMBManagerServerItemGrant = SMBManagerServerItemGrant or {} -- Server execution of the vanilla item creation path.

local G = SMBManagerServerItemGrant -- Server-only namespace.
G.SCHEMA = 1 -- Wire schema for the grant result.
G.MAX_COUNT = 100 -- Same ceiling the vanilla item list already imposes on one Add X.
local SMB_MANAGER_GRANT_MAX_TYPE = 96 -- Ceiling for a full item type.

function G.smbType(value)
    if type(value) ~= "string" then
        return nil
    end
    local trimmed = string.gsub(value, "^%s*(.-)%s*$", "%1")
    if #trimmed < 3 or #trimmed > SMB_MANAGER_GRANT_MAX_TYPE then
        return nil
    end
    if string.find(trimmed, '"', 1, true) or string.find(trimmed, "\n", 1, true)
        or string.find(trimmed, "|", 1, true) or string.find(trimmed, "\\", 1, true) then
        return nil
    end
    if string.match(trimmed, "^[%w_]+%.[%w_]+$") == nil then
        return nil
    end
    return trimmed
end

function G.smbCount(value)
    local count = tonumber(value)
    if not count or count ~= math.floor(count) or count < 1 or count > G.MAX_COUNT then
        return nil
    end
    return count
end

local function inventoryOf(player)
    if player == nil or type(player.getInventory) ~= "function" then
        return nil
    end
    local ok, inventory = pcall(function() return player:getInventory() end)
    if not ok or inventory == nil or type(inventory.AddItem) ~= "function" then
        return nil
    end
    return inventory
end

local function addOne(inventory, fullType)
    local ok, item = pcall(function() return inventory:AddItem(fullType) end)
    if not ok then
        return nil, "creation_failed"
    end
    if item == nil then
        return nil, "item_type_unknown"
    end
    if type(inventory.contains) == "function" then
        local checked, present = pcall(function() return inventory:contains(item) end)
        if not checked or present ~= true then
            return nil, "post_condition_unmet"
        end
    else
        return nil, "post_condition_unreadable"
    end
    if type(sendAddItemToContainer) == "function" then
        pcall(sendAddItemToContainer, inventory, item)
    end
    return item, nil
end

function G.smbGrant(player, fullType, count)
    local wanted = G.smbCount(count)
    local resolved = G.smbType(fullType)
    if resolved == nil then
        return {schema = G.SCHEMA, outcome = "failed", granted = 0, requested = 0,
            reason = "item_type_invalid", authority = "server.vanilla_inventory_add"}
    end
    if wanted == nil then
        return {schema = G.SCHEMA, outcome = "failed", granted = 0, requested = 0,
            reason = "count_invalid", itemFullType = resolved, authority = "server.vanilla_inventory_add"}
    end
    local inventory = inventoryOf(player)
    if inventory == nil then
        return {schema = G.SCHEMA, outcome = "failed", granted = 0, requested = wanted,
            reason = "inventory_unavailable", itemFullType = resolved, authority = "server.vanilla_inventory_add"}
    end
    local granted, reason = 0, nil
    for _ = 1, wanted do
        local item, failure = addOne(inventory, resolved)
        if item == nil then
            reason = failure
            break
        end
        granted = granted + 1
    end
    local outcome = "failed"
    if granted >= wanted then
        outcome = "completed"
        reason = nil
    elseif granted > 0 then
        outcome = "partial"
    end
    return {schema = G.SCHEMA, outcome = outcome, granted = granted, requested = wanted,
        reason = reason, itemFullType = resolved, authority = "server.vanilla_inventory_add"}
end
