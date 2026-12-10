--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

SMBManager = SMBManager or {} -- Shared client namespace for vanilla range activation.

local function smbRangeShiftIsDown()
    return isKeyDown(Keyboard.KEY_LSHIFT) or isKeyDown(Keyboard.KEY_RSHIFT)
end

local function smbRangeFindVisibleRow(list, modId)
    for index, wrapper in ipairs(list.items or {}) do
        if wrapper.item and tostring(wrapper.item.modId) == tostring(modId) then
            return index
        end
    end
    return nil
end

local function smbRangeIsTickClick(list, row)
    local wrapper = list.items and list.items[row] or nil
    return wrapper and list.mouseOverTickBox == wrapper
end

local function smbRangeRememberAnchor(list, row)
    local wrapper = list.items and list.items[row] or nil
    local modData = wrapper and wrapper.item or nil
    if not modData then
        return
    end
    if modData.modInfo and modData.modInfo:getId() == "ModTemplate" then
        list.smbManagerRangeAnchorId = nil
        list.smbManagerRangeAnchorState = nil
        return
    end
    list.smbManagerRangeAnchorId = tostring(modData.modId)
    list.smbManagerRangeAnchorState = modData.isActive == true
end

local function smbRangeApply(list, firstRow, lastRow, activate)
    local changed = 0
    local first = math.min(firstRow, lastRow)
    local last = math.max(firstRow, lastRow)
    for index = first, last do
        local wrapper = list.items[index]
        local modData = wrapper and wrapper.item or nil
        if modData and modData.modInfo
                and modData.modInfo:getId() ~= "ModTemplate"
                and modData.isActive ~= activate then
            list.model:forceActivateMods(modData.modInfo, activate)
            if modData.isActive == activate then
                changed = changed + 1
            end
        end
    end
    return changed
end

function SMBManager.smbRangeOnMouseDown(list, x, y)
    local row = list:rowAt(x, y)
    if row < 1 or row > #(list.items or {}) or not smbRangeIsTickClick(list, row) then
        return list.smbManagerOriginalOnMouseDown(list, x, y)
    end

    if not smbRangeShiftIsDown() then
        local result = list.smbManagerOriginalOnMouseDown(list, x, y)
        smbRangeRememberAnchor(list, row)
        return result
    end

    local anchorRow = smbRangeFindVisibleRow(list, list.smbManagerRangeAnchorId)
    if not anchorRow or list.smbManagerRangeAnchorState == nil then
        local result = list.smbManagerOriginalOnMouseDown(list, x, y)
        smbRangeRememberAnchor(list, row)
        return result
    end

    getSoundManager():playUISound("UISelectListItem")
    list.selected = row
    local targetId = tostring(list.items[row].item.modId)
    local changed = smbRangeApply(list, anchorRow, row, list.smbManagerRangeAnchorState)
    local panel = list.parent
    if panel and panel.updateView then
        panel:updateView()
        local selectedRow = smbRangeFindVisibleRow(list, targetId)
        if selectedRow then
            list.selected = selectedRow
            list:ensureVisible(selectedRow)
        end
    end
end

function SMBManager.smbRangeEnhance(list)
    if not list or list.smbManagerRangeEnhanced then
        return
    end
    list.smbManagerOriginalOnMouseDown = list.onMouseDown
    list.onMouseDown = SMBManager.smbRangeOnMouseDown
    list.smbManagerRangeEnhanced = true
end
