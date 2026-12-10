--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

require "ISUI/ISButton"
require "ISUI/ISContextMenu"
require "ISUI/ISModalDialog"
require "ISUI/ISTextBox"
require "ISUI/ISTextEntryBox"
require "OptionScreens/ModSelector/ModLoadOrderPanel"
require "OptionScreens/ModSelector/ModOrderListBox"
require "SMB_Manager/Mods/SMB_ManagerTags"

SMBManager = SMBManager or {} -- Shared client namespace for the compact load-order extension.

local SMB_MANAGER_ORDER_PROBLEM_LIMIT = 8 -- Maximum number of diagnostics shown in one vanilla modal.
local SMB_MANAGER_ORDER_GROUP_LIBRARY = 1 -- Frameworks and libraries open the conventional load order.
local SMB_MANAGER_ORDER_GROUP_CONTENT = 2 -- Gameplay content holds the middle band of the load order.
local SMB_MANAGER_ORDER_GROUP_MAP = 3 -- Playable map mods close the conventional load order.
local SMB_MANAGER_ORDER_GROUP_LIBRARY_TAG = "Framework" -- Official Workshop tag that marks a library.
local SMB_MANAGER_ORDER_GROUP_CACHE = {} -- Session cache of the group rank keyed by mod id.
local SMB_MANAGER_ORDER_CONTEXT = nil -- Standalone main-menu-safe context menu instance.
local SMB_MANAGER_ORDER_CONTEXT_SLIDE = 10 -- Matches the B42.20.2 ISContextMenu cursor slide.
local SMB_MANAGER_ORDER_EXACT_PENDING = nil -- Row waiting for its dialog, opened one frame after the context menu dies.
local SMB_MANAGER_ORDER_NUMBER_GAP = 38 -- Column reserved for the load position between the icon and the mod name.
local SMB_MANAGER_ORDER_NUMBER_PAD = 10 -- Gap between the position number and the mod name.
local SMB_MANAGER_ORDER_HINT_TOP = 24 -- Baseline of the hint line under the dialog title.
local SMB_MANAGER_ORDER_LAYOUT_MARGIN = 20 -- Safe inner margin for narrow resolutions.

local function smbOrderReadJavaList(javaList)
    local values = {}
    if not javaList then
        return values
    end
    for index = 0, javaList:size() - 1 do
        local value = javaList:get(index)
        if value and value ~= "" then
            values[#values + 1] = tostring(value)
        end
    end
    return values
end

local function smbOrderReadItemIds(items)
    local ids = {}
    for _, wrapper in ipairs(items or {}) do
        local id = wrapper and wrapper.item and wrapper.item.modId or nil
        if id then
            ids[#ids + 1] = tostring(id)
        end
    end
    return ids
end

local function smbOrderReadActiveIds(model)
    local ids = {}
    local activeMods = model and model:getActiveMods() or nil
    local mods = activeMods and activeMods:getMods() or nil
    if not mods then
        return ids
    end
    for index = 0, mods:size() - 1 do
        ids[#ids + 1] = tostring(mods:get(index))
    end
    return ids
end

local function smbOrderWriteActiveIds(model, ids)
    local activeMods = model and model:getActiveMods() or nil
    local mods = activeMods and activeMods:getMods() or nil
    if not mods then
        return false
    end
    mods:clear()
    for _, id in ipairs(ids) do
        mods:add(id)
    end
    return true
end

local function smbOrderSameSequence(left, right)
    if #left ~= #right then
        return false
    end
    for index, id in ipairs(left) do
        if tostring(right[index]) ~= tostring(id) then
            return false
        end
    end
    return true
end

local function smbOrderValidatePermutation(items, expectedIds)
    if #items ~= #expectedIds then
        return false
    end
    local expected = {}
    for _, rawId in ipairs(expectedIds) do
        local id = rawId and tostring(rawId) or nil
        if not id or expected[id] then
            return false
        end
        expected[id] = true
    end
    local observed = {}
    for _, wrapper in ipairs(items) do
        local rawId = wrapper and wrapper.item and wrapper.item.modId or nil
        local id = rawId and tostring(rawId) or nil
        if not id or observed[id] or not expected[id] then
            return false
        end
        observed[id] = true
    end
    for id, _ in pairs(expected) do
        if not observed[id] then
            return false
        end
    end
    return true
end

local function smbOrderHasMapFolders(modId)
    if type(getMapFoldersForMod) ~= "function" then
        return false
    end
    local listed, folders = pcall(getMapFoldersForMod, modId)
    if not listed or not folders or type(folders.size) ~= "function" then
        return false
    end
    local sized, count = pcall(folders.size, folders)
    return sized and type(count) == "number" and count > 0
end

local function smbOrderIsLibrary(modInfo)
    if not modInfo or type(SMBManager.smbTagsGetForMod) ~= "function" then
        return false
    end
    local read, tags = pcall(SMBManager.smbTagsGetForMod, {modInfo = modInfo})
    if not read or type(tags) ~= "table" then
        return false
    end
    for _, tag in ipairs(tags) do
        if tag == SMB_MANAGER_ORDER_GROUP_LIBRARY_TAG then
            return true
        end
    end
    return false
end

local function smbOrderGroupRank(modId, modInfo)
    local cached = SMB_MANAGER_ORDER_GROUP_CACHE[modId]
    if cached then
        return cached
    end
    local rank = SMB_MANAGER_ORDER_GROUP_CONTENT
    if smbOrderIsLibrary(modInfo) then
        rank = SMB_MANAGER_ORDER_GROUP_LIBRARY
    elseif smbOrderHasMapFolders(modId) then
        rank = SMB_MANAGER_ORDER_GROUP_MAP
    end
    SMB_MANAGER_ORDER_GROUP_CACHE[modId] = rank
    return rank
end

local function smbOrderQueueInsert(queue, id, indexById, rankById)
    local targetRank = rankById[id]
    local targetIndex = indexById[id]
    for index, queuedId in ipairs(queue) do
        local queuedRank = rankById[queuedId]
        if targetRank < queuedRank or (targetRank == queuedRank and targetIndex < indexById[queuedId]) then
            table.insert(queue, index, id)
            return
        end
    end
    queue[#queue + 1] = id
end

local function smbOrderAddEdge(adjacency, indegree, edgeSet, fromId, toId)
    if not edgeSet[fromId][toId] then
        edgeSet[fromId][toId] = true
        adjacency[fromId][#adjacency[fromId] + 1] = toId
        indegree[toId] = indegree[toId] + 1
        return true
    end
    return false
end

local function smbOrderFindCycleVisit(id, adjacency, state, stack, stackIndex)
    state[id] = 1
    stack[#stack + 1] = id
    stackIndex[id] = #stack
    for _, nextId in ipairs(adjacency[id]) do
        if state[nextId] == nil then
            local cycle = smbOrderFindCycleVisit(nextId, adjacency, state, stack, stackIndex)
            if cycle then
                return cycle
            end
        elseif state[nextId] == 1 then
            local cycle = {}
            for index = stackIndex[nextId], #stack do
                cycle[#cycle + 1] = stack[index]
            end
            cycle[#cycle + 1] = nextId
            return cycle
        end
    end
    state[id] = 2
    stackIndex[id] = nil
    table.remove(stack)
    return nil
end

local function smbOrderFindCycle(ids, adjacency)
    local state = {}
    local stack = {}
    local stackIndex = {}
    for _, id in ipairs(ids) do
        if state[id] == nil then
            local cycle = smbOrderFindCycleVisit(id, adjacency, state, stack, stackIndex)
            if cycle then
                return cycle
            end
        end
    end
    return {}
end

local function smbOrderBuildGraph(items)
    local ids = {}
    local itemById = {}
    local indexById = {}
    local duplicates = {}
    for index, wrapper in ipairs(items or {}) do
        local rawId = wrapper and wrapper.item and wrapper.item.modId or nil
        local id = rawId and tostring(rawId) or nil
        if not id or itemById[id] then
            duplicates[#duplicates + 1] = id or "?"
        else
            ids[#ids + 1] = id
            itemById[id] = wrapper
            indexById[id] = index
        end
    end
    if #duplicates > 0 or #ids ~= #(items or {}) then
        return nil, {ok = false, kind = "permutation", entries = duplicates}
    end
    local adjacency = {}
    local indegree = {}
    local edgeSet = {}
    local rankById = {}
    for _, id in ipairs(ids) do
        adjacency[id] = {}
        indegree[id] = 0
        edgeSet[id] = {}
        rankById[id] = smbOrderGroupRank(id, itemById[id].item.modInfo)
    end
    local missing = {}
    local edgeCount = 0
    for _, id in ipairs(ids) do
        local modInfo = itemById[id].item.modInfo
        if modInfo then
            for _, requiredId in ipairs(smbOrderReadJavaList(modInfo:getRequire())) do
                if itemById[requiredId] then
                    if smbOrderAddEdge(adjacency, indegree, edgeSet, requiredId, id) then
                        edgeCount = edgeCount + 1
                    end
                else
                    missing[#missing + 1] = {modId = id, requiredId = requiredId}
                end
            end
            for _, afterId in ipairs(smbOrderReadJavaList(modInfo:getLoadAfter())) do
                if itemById[afterId] then
                    if smbOrderAddEdge(adjacency, indegree, edgeSet, afterId, id) then
                        edgeCount = edgeCount + 1
                    end
                end
            end
            for _, beforeId in ipairs(smbOrderReadJavaList(modInfo:getLoadBefore())) do
                if itemById[beforeId] then
                    if smbOrderAddEdge(adjacency, indegree, edgeSet, id, beforeId) then
                        edgeCount = edgeCount + 1
                    end
                end
            end
        end
    end
    if #missing > 0 then
        return nil, {ok = false, kind = "missing", entries = missing}
    end
    return {
        ids = ids,
        itemById = itemById,
        indexById = indexById,
        rankById = rankById,
        adjacency = adjacency,
        indegree = indegree,
        edgeCount = edgeCount
    }, nil
end

local function smbOrderSolveItems(items)
    local graph, problem = smbOrderBuildGraph(items)
    if not graph then
        return problem
    end
    local queue = {}
    for _, id in ipairs(graph.ids) do
        if graph.indegree[id] == 0 then
            smbOrderQueueInsert(queue, id, graph.indexById, graph.rankById)
        end
    end
    local result = {}
    while #queue > 0 do
        local id = table.remove(queue, 1)
        result[#result + 1] = id
        for _, nextId in ipairs(graph.adjacency[id]) do
            graph.indegree[nextId] = graph.indegree[nextId] - 1
            if graph.indegree[nextId] == 0 then
                smbOrderQueueInsert(queue, nextId, graph.indexById, graph.rankById)
            end
        end
    end
    if #result ~= #graph.ids then
        return {ok = false, kind = "cycle", entries = smbOrderFindCycle(graph.ids, graph.adjacency)}
    end
    return {ok = true, ids = result, itemById = graph.itemById, rankById = graph.rankById, edgeCount = graph.edgeCount}
end

local function smbOrderCountRank(solution, rank)
    local total = 0
    for _, id in ipairs(solution.ids or {}) do
        if (solution.rankById or {})[id] == rank then
            total = total + 1
        end
    end
    return total
end

local function smbOrderGetName(panel, id)
    if panel and panel.getModName then
        return panel:getModName(id)
    end
    return id
end

local function smbOrderProblemText(panel, problem)
    local lines = {}
    if problem.kind == "missing" then
        lines[#lines + 1] = getText("UI_SMB_Manager_OrderMissingTitle")
        for index, entry in ipairs(problem.entries or {}) do
            if index > SMB_MANAGER_ORDER_PROBLEM_LIMIT then
                lines[#lines + 1] = getText("UI_SMB_Manager_OrderMoreProblems")
                break
            end
            lines[#lines + 1] = smbOrderGetName(panel, entry.modId)
            lines[#lines + 1] = "  -> " .. smbOrderGetName(panel, entry.requiredId)
        end
    elseif problem.kind == "cycle" then
        lines[#lines + 1] = getText("UI_SMB_Manager_OrderCycleTitle")
        for index, id in ipairs(problem.entries or {}) do
            if index > SMB_MANAGER_ORDER_PROBLEM_LIMIT then
                lines[#lines + 1] = getText("UI_SMB_Manager_OrderMoreProblems")
                break
            end
            lines[#lines + 1] = smbOrderGetName(panel, id)
        end
    elseif problem.kind == "requiredOrder" then
        lines[#lines + 1] = getText("UI_SMB_Manager_OrderRequiredTitle")
        lines[#lines + 1] = smbOrderGetName(panel, problem.modId)
        lines[#lines + 1] = "  -> " .. smbOrderGetName(panel, problem.relatedId)
    elseif problem.kind == "declaredOrder" then
        lines[#lines + 1] = getText("UI_SMB_Manager_OrderDeclaredTitle")
        lines[#lines + 1] = smbOrderGetName(panel, problem.modId)
        lines[#lines + 1] = "  -> " .. smbOrderGetName(panel, problem.relatedId)
    elseif problem.kind == "write" then
        lines[#lines + 1] = getText("UI_SMB_Manager_OrderWriteTitle")
    elseif problem.kind == "restore" then
        lines[#lines + 1] = getText("UI_SMB_Manager_OrderRestoreTitle")
    else
        lines[#lines + 1] = getText("UI_SMB_Manager_OrderPermutationTitle")
    end
    lines[#lines + 1] = getText("UI_SMB_Manager_OrderNoChanges")
    return table.concat(lines, "\n")
end

local function smbOrderShowProblem(panel, problem)
    local screenWidth = math.max(1, getCore():getScreenWidth())
    local screenHeight = math.max(1, getCore():getScreenHeight())
    local width = math.min(420, math.max(1, screenWidth - 20))
    local height = math.min(160, math.max(1, screenHeight - 20))
    local modal = ISModalDialog:new(
        (screenWidth - width) / 2,
        (screenHeight - height) / 2,
        width,
        height,
        smbOrderProblemText(panel, problem),
        false,
        panel,
        nil
    )
    modal:initialise()
    modal:addToUIManager()
    modal:bringToTop()
end

local function smbOrderApplyPreview(panel, solution)
    local expectedIds = smbOrderReadItemIds(panel.modList.items)
    local selectedWrapper = panel.modList.items[panel.modList.selected]
    local selectedId = selectedWrapper and selectedWrapper.item and tostring(selectedWrapper.item.modId) or nil
    local newItems = {}
    for index, id in ipairs(solution.ids) do
        local wrapper = solution.itemById[id]
        if not wrapper then
            return false
        end
        newItems[index] = wrapper
    end
    if not smbOrderValidatePermutation(newItems, expectedIds) then
        return false
    end
    panel.modList.items = newItems
    panel.modList.selected = math.min(math.max(panel.modList.selected, 1), #newItems)
    for index, wrapper in ipairs(newItems) do
        wrapper.index = index
        if selectedId and tostring(wrapper.item.modId) == selectedId then
            panel.modList.selected = index
        end
    end
    panel.modList:ensureVisible(panel.modList.selected)
    panel.modList:updateModsColor()
    return true
end

local function smbOrderValidatePositions(items)
    local indexById = {}
    for index, wrapper in ipairs(items) do
        indexById[tostring(wrapper.item.modId)] = index
    end
    for index, wrapper in ipairs(items) do
        local modId = tostring(wrapper.item.modId)
        local modInfo = wrapper.item.modInfo
        if modInfo then
            for _, requiredId in ipairs(smbOrderReadJavaList(modInfo:getRequire())) do
                if not indexById[requiredId] then
                    return {ok = false, kind = "missing", entries = {{modId = modId, requiredId = requiredId}}}
                end
                if indexById[requiredId] > index then
                    return {ok = false, kind = "requiredOrder", modId = modId, relatedId = requiredId}
                end
            end
            for _, afterId in ipairs(smbOrderReadJavaList(modInfo:getLoadAfter())) do
                if indexById[afterId] and indexById[afterId] > index then
                    return {ok = false, kind = "declaredOrder", modId = modId, relatedId = afterId}
                end
            end
            for _, beforeId in ipairs(smbOrderReadJavaList(modInfo:getLoadBefore())) do
                if indexById[beforeId] and indexById[beforeId] < index then
                    return {ok = false, kind = "declaredOrder", modId = modId, relatedId = beforeId}
                end
            end
        end
    end
    return {ok = true}
end

local function smbOrderAcceptPreview(panel)
    if not smbOrderValidatePermutation(panel.modList.items, panel.defaultOrder or {}) then
        print("SMB Manager: load-order accept status=blocked reason=permutation")
        smbOrderShowProblem(panel, {kind = "permutation"})
        return false
    end
    local solution = smbOrderSolveItems(panel.modList.items)
    if not solution.ok then
        print("SMB Manager: load-order accept status=blocked reason=" .. tostring(solution.kind))
        smbOrderShowProblem(panel, solution)
        return false
    end
    local positions = smbOrderValidatePositions(panel.modList.items)
    if not positions.ok then
        print("SMB Manager: load-order accept status=blocked reason=" .. tostring(positions.kind))
        smbOrderShowProblem(panel, positions)
        return false
    end
    local desiredIds = smbOrderReadItemIds(panel.modList.items)
    local previousIds = smbOrderReadActiveIds(panel.model)
    local succeeded = pcall(panel.model.correctAndSaveModOrder, panel.model, desiredIds)
    if not succeeded or not smbOrderSameSequence(desiredIds, smbOrderReadActiveIds(panel.model)) then
        local restored = pcall(panel.model.correctAndSaveModOrder, panel.model, previousIds)
        local restoredExactly = restored and smbOrderSameSequence(previousIds, smbOrderReadActiveIds(panel.model))
        if not restoredExactly then
            restoredExactly = smbOrderWriteActiveIds(panel.model, previousIds)
                and smbOrderSameSequence(previousIds, smbOrderReadActiveIds(panel.model))
        end
        print("SMB Manager: load-order accept status=failed count=" .. tostring(#desiredIds)
            .. " rollback=" .. tostring(restoredExactly))
        smbOrderShowProblem(panel, {kind = restoredExactly and "write" or "restore"})
        return false
    end
    return true
end

local function smbOrderDestroyContext()
    if not SMB_MANAGER_ORDER_CONTEXT then
        return
    end
    SMB_MANAGER_ORDER_CONTEXT:hideAndChildren()
    SMB_MANAGER_ORDER_CONTEXT:setVisible(false)
    SMB_MANAGER_ORDER_CONTEXT:removeFromUIManager()
    SMB_MANAGER_ORDER_CONTEXT = nil
end

local function smbOrderClosePanel(panel)
    smbOrderDestroyContext()
    panel:setVisible(false)
    panel:removeFromUIManager()
    if ModSelector and ModSelector.instance then
        ModSelector.instance:setVisible(true, panel.joyfocus)
    end
end

local function smbOrderNormalizeQuery(value)
    local text = string.lower(tostring(value or ""))
    text = string.gsub(text, "^%s+", "")
    text = string.gsub(text, "%s+$", "")
    return text
end

local function smbOrderEntryText(entry)
    if not entry then
        return ""
    end
    if entry.getInternalText then
        return entry:getInternalText()
    end
    return entry:getText()
end

local function smbOrderItemMatches(wrapper, query)
    if query == "" then
        return true
    end
    local item = wrapper and wrapper.item or nil
    local name = item and string.lower(tostring(item.name or "")) or ""
    local modId = item and string.lower(tostring(item.modId or "")) or ""
    return string.find(name, query, 1, true) ~= nil or string.find(modId, query, 1, true) ~= nil
end

local function smbOrderSelectMatch(panel, direction, reset)
    local list = panel and panel.modList or nil
    if not list or #list.items == 0 then
        return false
    end
    local query = smbOrderNormalizeQuery(smbOrderEntryText(panel.smbManagerSearchEntry))
    if query == "" then
        list.smbManagerSearchHighlightId = nil
        return false
    end
    local start = reset and (direction > 0 and 0 or #list.items + 1) or list.selected
    if not start or start < 1 or start > #list.items then
        start = direction > 0 and 0 or #list.items + 1
    end
    for offset = 1, #list.items do
        local index = ((start - 1 + direction * offset) % #list.items) + 1
        if smbOrderItemMatches(list.items[index], query) then
            list.selected = index
            list.smbManagerSearchHighlightId = tostring(list.items[index].item.modId)
            list:ensureVisible(index)
            return true
        end
    end
    list.smbManagerSearchHighlightId = nil
    return false
end

local function smbOrderMoveSelection(panel, direction)
    local list = panel and panel.modList or nil
    if not list or #list.items == 0 then
        return false
    end
    local selected = math.min(math.max(list.selected or 1, 1),
        #list.items)
    selected = math.min(math.max(selected + direction, 1), #list.items)
    list.selected = selected
    list.smbManagerSearchHighlightId = nil
    list:ensureVisible(selected)
    return true
end

local function smbOrderMoveItem(list, row, destination)
    if not list or row < 1 or row > #list.items then
        return false
    end
    destination = math.min(math.max(destination, 1), #list.items)
    if destination == row then
        list.selected = row
        list:ensureVisible(row)
        return false
    end
    local previousItems = {}
    local previousIds = smbOrderReadItemIds(list.items)
    for index, item in ipairs(list.items) do
        previousItems[index] = item
    end
    local wrapper = table.remove(list.items, row)
    table.insert(list.items, destination, wrapper)
    if list.items[destination] ~= wrapper or not smbOrderValidatePermutation(list.items, previousIds) then
        list.items = previousItems
        list.selected = row
        list:ensureVisible(row)
        list:updateModsColor()
        return false
    end
    for index, item in ipairs(list.items) do
        item.index = index
    end
    list.selected = destination
    list:ensureVisible(destination)
    list:updateModsColor()
    return true
end

function SMBManager.smbOrderContextTopmostMenuWithMouse(context, x, y)
    if not context or not context:isVisible() then
        return nil
    end
    if x >= context:getX()
        and x < context:getRight()
        and y >= context:getY()
        and y < context:getBottom() then
        return context
    end
    return nil
end

local function smbOrderNewContext(x, y)
    smbOrderDestroyContext()
    local context = ISContextMenu:new(x, y, 1, 1)
    context:initialise()
    context:instantiate()
    context:setFontFromOption()
    context.parent = nil
    context.player = 0
    context.forceVisible = true
    context.visibleCheck = true
    context.requestX = x
    context.requestY = y
    context:setSlideGoalX(x + 20, x)
    context:setSlideGoalY(y - SMB_MANAGER_ORDER_CONTEXT_SLIDE, y)
    context:setForceCursorVisible(true)
    context:setAlwaysOnTop(true)
    context.topmostMenuWithMouse = SMBManager.smbOrderContextTopmostMenuWithMouse
    context:addToUIManager()
    context:setVisible(true)
    context:bringToTop()
    SMB_MANAGER_ORDER_CONTEXT = context
    return context
end

function SMBManager.smbOrderAutoSort(panel)
    local previousIds = smbOrderReadItemIds(panel.modList.items)
    local solution = smbOrderSolveItems(panel.modList.items)
    if not solution.ok then
        print("SMB Manager: automatic order status=blocked reason=" .. tostring(solution.kind))
        smbOrderShowProblem(panel, solution)
        return false
    end
    if not smbOrderApplyPreview(panel, solution) then
        smbOrderShowProblem(panel, {kind = "permutation"})
        return false
    end
    local moved = 0
    for index, id in ipairs(solution.ids) do
        if previousIds[index] ~= id then
            moved = moved + 1
        end
    end
    return true
end

function SMBManager.smbOrderSearchTextChanged(entry)
    local panel = entry and entry.smbManagerPanel or nil
    if panel then
        smbOrderSelectMatch(panel, 1, true)
    end
end

function SMBManager.smbOrderSearchCommand(entry)
    local panel = entry and entry.smbManagerPanel or nil
    if panel then
        smbOrderSelectMatch(panel, 1, false)
    end
end

function SMBManager.smbOrderSearchButton(panel, button)
    local direction = button and button.internal == "SEARCH_PREVIOUS" and -1 or 1
    smbOrderSelectMatch(panel, direction, false)
end

local function smbOrderNewFooterButton(panel, x, title, internal)
    local buttonHeight = math.max(25, getTextManager():getFontHeight(UIFont.Small) + 6)
    local button = ISButton:new(x, panel.height - buttonHeight - 8, 100, buttonHeight, title, panel, SMBManager.smbOrderPanelOnOptionMouseDown)
    button.internal = internal
    button:initialise()
    button:instantiate()
    button:setAnchorLeft(internal == "BACK")
    button:setAnchorRight(internal ~= "BACK")
    button:setAnchorTop(false)
    button:setAnchorBottom(true)
    button.borderColor = {r = 1, g = 1, b = 1, a = 0.1}
    button:setFont(UIFont.Small)
    button.smbNaturalWidth = button.width
    button:ignoreWidthChange()
    button:ignoreHeightChange()
    panel:addChild(button)
    return button
end

function SMBManager.smbOrderPanelRecalcLayout(panel)
    if not panel or not panel.modList then
        return
    end
    local buttonHeight = math.max(25,
        getTextManager():getFontHeight(UIFont.Small) + 6)
    local layout = SMBManager.Layout.smbOrder(panel.width, panel.height,
        SMB_MANAGER_ORDER_LAYOUT_MARGIN, 8, buttonHeight, 100)
    panel.modList:setX(layout.listX)
    panel.modList:setY(layout.listY)
    panel.modList:setWidth(layout.listWidth)
    panel.modList:setHeight(layout.listHeight)

    panel.smbManagerSearchEntry:setX(layout.listX)
    panel.smbManagerSearchEntry:setY(layout.searchY)
    panel.smbManagerSearchEntry:setWidth(layout.searchWidth)
    panel.smbManagerSearchPrevious:setX(layout.previousX)
    panel.smbManagerSearchPrevious:setY(layout.searchY)
    panel.smbManagerSearchNext:setX(layout.nextX)
    panel.smbManagerSearchNext:setY(layout.searchY)

    local buttons = {panel.backButton, panel.autoButton, panel.acceptButton}
    for rowIndex, row in ipairs(layout.footerRows or {}) do
        local rowX = layout.margin
            + math.max(0, math.floor((layout.listWidth - row.width) / 2))
        local rowY = layout.footerTop
            + (rowIndex - 1) * (layout.buttonHeight + layout.gap)
        for _, item in ipairs(row.items) do
            local button = buttons[item.index]
            if button then
                if button.setAnchorLeft then button:setAnchorLeft(false) end
                if button.setAnchorRight then button:setAnchorRight(false) end
                if button.setAnchorTop then button:setAnchorTop(true) end
                if button.setAnchorBottom then button:setAnchorBottom(false) end
                button:setWidth(item.width)
                button:setX(rowX)
                button:setY(rowY)
            end
            rowX = rowX + item.width + layout.gap
        end
    end
    panel.smbManagerLayout = layout
end

function SMBManager.smbOrderPanelCreateChildren(panel)
    local buttonHeight = math.max(25, getTextManager():getFontHeight(UIFont.Small) + 6)
    local gap = 8
    local listX = SMB_MANAGER_ORDER_LAYOUT_MARGIN
    local listY = 80
    local listWidth = math.max(1, panel.width - listX * 2)
    local listHeight = math.max(1, panel.height - listY - 60)

    panel.modList = ModSelector.ModOrderListBox:new(listX, listY, listWidth, listHeight)
    panel.modList:initialise()
    panel.modList:instantiate()
    panel:addChild(panel.modList)

    panel.backButton = smbOrderNewFooterButton(panel, listX, getText("UI_btn_back"), "BACK")
    panel.acceptButton = smbOrderNewFooterButton(panel, panel.width - 116, getText("UI_btn_accept"), "ACCEPT")
    panel.acceptButton:setX(panel.width - listX - panel.acceptButton.width)
    panel.autoButton = smbOrderNewFooterButton(panel, panel.acceptButton.x - 116, getText("UI_SMB_Manager_OrderOrganize"), "AUTO")
    panel.autoButton:setX(panel.acceptButton.x - 8 - panel.autoButton.width)
    panel.autoButton:setTooltip(getText("UI_SMB_Manager_OrderOrganizeTooltip"))

    local searchY = panel.modList:getY() - buttonHeight - 12
    local entryWidth = math.max(1, panel.modList:getWidth()
        - buttonHeight * 2 - gap * 2)
    panel.smbManagerSearchEntry = ISTextEntryBox:new("", panel.modList:getX(), searchY, entryWidth, buttonHeight)
    panel.smbManagerSearchEntry:initialise()
    panel.smbManagerSearchEntry:instantiate()
    panel.smbManagerSearchEntry:setFont(UIFont.Small)
    panel.smbManagerSearchEntry:setClearButton(true)
    panel.smbManagerSearchEntry:setPlaceholderText(getText("UI_SMB_Manager_OrderSearchPlaceholder"))
    panel.smbManagerSearchEntry.smbManagerPanel = panel
    panel.smbManagerSearchEntry.onTextChange = SMBManager.smbOrderSearchTextChanged
    panel.smbManagerSearchEntry.onCommandEntered = SMBManager.smbOrderSearchCommand
    panel:addChild(panel.smbManagerSearchEntry)

    local previousX = panel.smbManagerSearchEntry:getRight() + gap
    panel.smbManagerSearchPrevious = ISButton:new(previousX, searchY, buttonHeight, buttonHeight, "^", panel, SMBManager.smbOrderSearchButton)
    panel.smbManagerSearchPrevious.internal = "SEARCH_PREVIOUS"
    panel.smbManagerSearchPrevious:initialise()
    panel.smbManagerSearchPrevious:instantiate()
    panel.smbManagerSearchPrevious:setFont(UIFont.Small)
    panel:addChild(panel.smbManagerSearchPrevious)

    panel.smbManagerSearchNext = ISButton:new(panel.smbManagerSearchPrevious:getRight() + gap, searchY, buttonHeight, buttonHeight, "v", panel, SMBManager.smbOrderSearchButton)
    panel.smbManagerSearchNext.internal = "SEARCH_NEXT"
    panel.smbManagerSearchNext:initialise()
    panel.smbManagerSearchNext:instantiate()
    panel.smbManagerSearchNext:setFont(UIFont.Small)
    panel:addChild(panel.smbManagerSearchNext)
    SMBManager.smbOrderPanelRecalcLayout(panel)
    panel:setWantKeyEvents(true)
end

function SMBManager.smbOrderPanelGetTooltip(panel, modInfo)
    if not modInfo then
        return nil
    end
    local text = getText("UI_modselector_orderFor") .. " '" .. modInfo:getName() .. "':\n"
    local afterList = modInfo:getLoadAfter()
    if afterList then
        for index = 0, afterList:size() - 1 do
            text = text .. panel:getModName(afterList:get(index)) .. "\n"
        end
    end
    local requiredList = modInfo:getRequire()
    if requiredList then
        for index = 0, requiredList:size() - 1 do
            text = text .. panel:getModName(requiredList:get(index)) .. "\n"
        end
    end
    text = text .. modInfo:getName() .. "\n"
    local beforeList = modInfo:getLoadBefore()
    if beforeList then
        for index = 0, beforeList:size() - 1 do
            text = text .. panel:getModName(beforeList:get(index)) .. "\n"
        end
    end
    if not afterList and not requiredList and not beforeList then
        return nil
    end
    return text
end

function SMBManager.smbOrderPanelInstantiate(panel)
    ISPanelJoypad.instantiate(panel)
    panel.modList:clear()
    panel.defaultOrder = {}
    local activeMods = panel.model and panel.model:getActiveMods() or nil
    local modArray = activeMods and activeMods:getMods() or nil
    if modArray then
        for index = 0, modArray:size() - 1 do
            local modId = tostring(modArray:get(index))
            local source = panel.model.mods and panel.model.mods[modId] or nil
            local modData = {
                name = source and source.name or modId,
                icon = source and source.icon or "",
                modId = modId,
                modInfo = source and source.modInfo or nil
            }
            local item = panel.modList:addItem("", modData)
            item.color = {r = 0.9, g = 0.9, b = 0.9}
            item.tooltip = panel:getTooltip(modData.modInfo)
            panel.defaultOrder[#panel.defaultOrder + 1] = modId
        end
    end
    panel.modList:updateModsColor()
    panel.modList.selected = #panel.modList.items > 0 and 1 or -1
end

function SMBManager.smbOrderPanelRender(panel)
    if not panel.smbManagerLayout
        or panel.smbManagerLayout.width ~= panel.width
        or panel.smbManagerLayout.height ~= panel.height then
        SMBManager.smbOrderPanelRecalcLayout(panel)
    end
    ISPanelJoypad.render(panel)
    if not panel.modList or not panel.modList.dragItem then
        return
    end
    local mouseY = panel:getMouseY()
    local difference = 0
    if mouseY < panel.modList:getY() then
        difference = mouseY - panel.modList:getY()
    elseif mouseY > panel.modList:getBottom() then
        difference = mouseY - panel.modList:getBottom()
    end
    if difference ~= 0 then
        panel.modList:setYScroll(panel.modList:getYScroll() - difference * 0.02 * UIManager.getMillisSinceLastRender())
    end
end

function SMBManager.smbOrderPanelOnMouseUpOutside(panel, x, y)
    return ISPanelJoypad.onMouseUpOutside(panel, x, y)
end

function SMBManager.smbOrderPanelOnOptionMouseDown(panel, button, x, y)
    if button.internal == "AUTO" then
        SMBManager.smbOrderAutoSort(panel)
        return
    end
    if button.internal == "ACCEPT" then
        if smbOrderAcceptPreview(panel) then
            smbOrderClosePanel(panel)
        end
        return
    end
    return panel.smbManagerOriginalOnOptionMouseDown(panel, button, x, y)
end

function SMBManager.smbOrderPanelAcceptChanges(panel, button)
    if button.internal == "YES" then
        panel:setVisible(true)
        if not smbOrderAcceptPreview(panel) then
            return
        end
    end
    smbOrderClosePanel(panel)
end

function SMBManager.smbOrderPanelIsKeyConsumed(panel, key)
    if key == Keyboard.KEY_UP or key == Keyboard.KEY_DOWN or key == Keyboard.KEY_ESCAPE
            or key == Keyboard.KEY_LSHIFT or key == Keyboard.KEY_RSHIFT then
        return true
    end
    if panel.smbManagerOriginalIsKeyConsumed then
        return panel.smbManagerOriginalIsKeyConsumed(panel, key)
    end
    return false
end

function SMBManager.smbOrderPanelOnKeyRelease(panel, key)
    if key == Keyboard.KEY_LSHIFT or key == Keyboard.KEY_RSHIFT then
        return
    end
    if key == Keyboard.KEY_ESCAPE and panel:isReallyVisible() then
        panel.backButton:forceClick()
        return
    end
    if panel.smbManagerOriginalOnKeyRelease then
        return panel.smbManagerOriginalOnKeyRelease(panel, key)
    end
end

local function smbOrderSetJoypadChild(panel, child, joypadData)
    if not child then
        return false
    end
    local current = panel.children[panel.joypadIndex]
    if current and current ~= child then
        current:setJoypadFocused(false, joypadData)
    end
    panel.joypadIndex = child.ID
    child:setJoypadFocused(true, joypadData)
    return true
end

local function smbOrderJoypadChildren(panel)
    return {
        panel.smbManagerSearchEntry,
        panel.smbManagerSearchPrevious,
        panel.smbManagerSearchNext,
        panel.autoButton,
        panel.acceptButton
    }
end

local function smbOrderMoveJoypadFocus(panel, direction, joypadData)
    local children = smbOrderJoypadChildren(panel)
    local currentIndex = 1
    for index, child in ipairs(children) do
        if child and child.ID == panel.joypadIndex then
            currentIndex = index
            break
        end
    end
    local nextIndex = math.min(math.max(currentIndex + direction, 1), #children)
    return smbOrderSetJoypadChild(panel, children[nextIndex], joypadData)
end

function SMBManager.smbOrderPanelOnJoypadDown(panel, button, joypadData)
    local child = panel.children[panel.joypadIndex]
    if child == panel.smbManagerSearchEntry and (button == Joypad.AButton or button == Joypad.XButton) then
        child:onJoypadDown(button, joypadData)
        return
    end
    return panel.smbManagerOriginalOnJoypadDown(panel, button, joypadData)
end

function SMBManager.smbOrderPanelOnJoypadDirLeft(panel, joypadData)
    smbOrderMoveJoypadFocus(panel, -1, joypadData)
end

function SMBManager.smbOrderPanelOnJoypadDirRight(panel, joypadData)
    smbOrderMoveJoypadFocus(panel, 1, joypadData)
end

function SMBManager.smbOrderPanelOnKeyPress(panel, key)
    if key == Keyboard.KEY_LSHIFT or key == Keyboard.KEY_RSHIFT then
        return
    end
    if key == Keyboard.KEY_UP then
        if smbOrderNormalizeQuery(smbOrderEntryText(
                panel.smbManagerSearchEntry)) ~= "" then
            smbOrderSelectMatch(panel, -1, false)
            return
        end
        smbOrderMoveSelection(panel, -1)
        return
    end
    if key == Keyboard.KEY_DOWN then
        if smbOrderNormalizeQuery(smbOrderEntryText(
                panel.smbManagerSearchEntry)) ~= "" then
            smbOrderSelectMatch(panel, 1, false)
            return
        end
        smbOrderMoveSelection(panel, 1)
        return
    end
    if panel.smbManagerOriginalOnKeyPress then
        return panel.smbManagerOriginalOnKeyPress(panel, key)
    end
end

function SMBManager.smbOrderPanelOnKeyRepeat(panel, key)
    if key == Keyboard.KEY_LSHIFT or key == Keyboard.KEY_RSHIFT then
        return
    end
    if key == Keyboard.KEY_UP then
        if smbOrderNormalizeQuery(smbOrderEntryText(
                panel.smbManagerSearchEntry)) ~= "" then
            smbOrderSelectMatch(panel, -1, false)
            return
        end
        smbOrderMoveSelection(panel, -1)
        return
    end
    if key == Keyboard.KEY_DOWN then
        if smbOrderNormalizeQuery(smbOrderEntryText(
                panel.smbManagerSearchEntry)) ~= "" then
            smbOrderSelectMatch(panel, 1, false)
            return
        end
        smbOrderMoveSelection(panel, 1)
        return
    end
    if panel.smbManagerOriginalOnKeyRepeat then
        return panel.smbManagerOriginalOnKeyRepeat(panel, key)
    end
end

function SMBManager.smbOrderMoveFromMenu(list, row, action)
    smbOrderDestroyContext()
    local wrapper = list and list.items and list.items[row] or nil
    local modId = wrapper and wrapper.item and wrapper.item.modId or "?"
    local destination = row
    if action == "top" then
        destination = 1
    elseif action == "up" then
        destination = row - 1
    elseif action == "down" then
        destination = row + 1
    elseif action == "bottom" then
        destination = #list.items
    end
    local moved = smbOrderMoveItem(list, row, destination)
end

function SMBManager.smbOrderExactPositionAccepted(list, button, row)
    local entry = button and button.parent and button.parent.entry or nil
    local raw = entry and entry:getText() or nil
    if list then
        list.smbOrderExactModal = nil
    end
    if not button or button.internal ~= "OK" then
        return
    end
    local destination = raw and tonumber(raw) or nil
    if not destination then
        return
    end
    destination = math.floor(destination)
    if destination == 0 then
        local wrapper = list and list.items and list.items[row] or nil
        local modId = wrapper and wrapper.item and wrapper.item.modId or nil
        local defaultOrder = list and list.parent and list.parent.defaultOrder or nil
        local defaultRow = nil
        for index, id in ipairs(defaultOrder or {}) do
            if tostring(id) == tostring(modId) then
                defaultRow = index
            end
        end
        if not defaultRow then
            return
        end
        local restored = smbOrderMoveItem(list, row, defaultRow)
        return
    end
    local wrapper = list and list.items and list.items[row] or nil
    local modId = wrapper and wrapper.item and wrapper.item.modId or "?"
    local target = math.floor(destination)
    local moved = smbOrderMoveItem(list, row, target)
end

function SMBManager.smbOrderExactPrerender(modal)
    modal.smbOrderOriginalPrerender(modal)
    modal:drawTextCentre(getText("UI_SMB_Manager_OrderSetPositionHint"), modal.width / 2, SMB_MANAGER_ORDER_HINT_TOP, 0.62, 0.62, 0.62, 1, UIFont.Small)
end

local function smbOrderOpenExactModal(list, row)
    local screenWidth = math.max(1, getCore():getScreenWidth())
    local screenHeight = math.max(1, getCore():getScreenHeight())
    local width = math.min(300, math.max(1, screenWidth - 20))
    local height = math.min(140, math.max(1, screenHeight - 20))
    local modal = ISTextBox:new(
        (screenWidth - width) / 2,
        (screenHeight - height) / 2,
        width,
        height,
        getText("UI_SMB_Manager_OrderSetPositionPrompt"),
        tostring(row),
        list,
        SMBManager.smbOrderExactPositionAccepted,
        nil,
        row
    )
    modal:initialise()
    modal:setAlwaysOnTop(true)
    modal:addToUIManager()
    modal:bringToTop()
    modal.smbOrderOriginalPrerender = modal.prerender
    modal.prerender = SMBManager.smbOrderExactPrerender
    if modal.entry then
        modal.entry:setOnlyNumbers(true)
    end
    list.smbOrderExactModal = modal
end

local function smbOrderExactDeferredOpen()
    local pending = SMB_MANAGER_ORDER_EXACT_PENDING
    if not pending then
        return
    end
    SMB_MANAGER_ORDER_EXACT_PENDING = nil
    if not pending.list then
        return
    end
    smbOrderOpenExactModal(pending.list, pending.row)
end

Events.OnPreUIDraw.Add(smbOrderExactDeferredOpen)

function SMBManager.smbOrderPromptExactPosition(list, row)
    smbOrderDestroyContext()
    if list.smbOrderExactModal then
        list.smbOrderExactModal:setVisible(false)
        list.smbOrderExactModal:removeFromUIManager()
        list.smbOrderExactModal = nil
    end
    if SMB_MANAGER_ORDER_EXACT_PENDING then
        return
    end
    SMB_MANAGER_ORDER_EXACT_PENDING = {list = list, row = row}
end

function SMBManager.smbOrderListOnRightMouseUp(list, x, y)
    if #list.items == 0 then
        return false
    end
    local row = list:rowAt(x, y)
    if row < 1 or row > #list.items then
        return false
    end
    list.selected = row
    list:ensureVisible(row)
    local mouseX = getMouseX()
    local mouseY = getMouseY()
    local context = smbOrderNewContext(mouseX, mouseY)
    local moveTop = context:addOption(getText("UI_SMB_Manager_OrderMoveTop"), list, SMBManager.smbOrderMoveFromMenu, row, "top")
    local moveUp = context:addOption(getText("UI_SMB_Manager_OrderMoveUp"), list, SMBManager.smbOrderMoveFromMenu, row, "up")
    local moveDown = context:addOption(getText("UI_SMB_Manager_OrderMoveDown"), list, SMBManager.smbOrderMoveFromMenu, row, "down")
    local moveBottom = context:addOption(getText("UI_SMB_Manager_OrderMoveBottom"), list, SMBManager.smbOrderMoveFromMenu, row, "bottom")
    context:addOption(getText("UI_SMB_Manager_OrderSetPosition"), list, SMBManager.smbOrderPromptExactPosition, row)
    moveTop.notAvailable = row == 1
    moveUp.notAvailable = row == 1
    moveDown.notAvailable = row == #list.items
    moveBottom.notAvailable = row == #list.items
    context.requestX = mouseX
    context.requestY = mouseY
    context:setSlideGoalX(mouseX + 20, mouseX)
    context:setSlideGoalY(mouseY - SMB_MANAGER_ORDER_CONTEXT_SLIDE, mouseY)
    context:bringToTop()
    local wrapper = list.items[row]
    local modId = wrapper and wrapper.item and wrapper.item.modId or "?"
    return true
end

function SMBManager.smbOrderListUpdateModsColor(list)
    local indexes = {}
    for index, wrapper in ipairs(list.items) do
        indexes[tostring(wrapper.item.modId)] = index
    end
    local allValid = true
    for index, wrapper in ipairs(list.items) do
        local valid = true
        local hardFailure = false
        local modInfo = wrapper.item.modInfo
        if not modInfo then
            valid = false
            hardFailure = true
        else
            for _, requiredId in ipairs(smbOrderReadJavaList(modInfo:getRequire())) do
                if not indexes[requiredId] or indexes[requiredId] > index then
                    valid = false
                    hardFailure = true
                    break
                end
            end
            if valid then
                for _, afterId in ipairs(smbOrderReadJavaList(modInfo:getLoadAfter())) do
                    if indexes[afterId] and indexes[afterId] > index then
                        valid = false
                        break
                    end
                end
            end
            if valid then
                for _, beforeId in ipairs(smbOrderReadJavaList(modInfo:getLoadBefore())) do
                    if indexes[beforeId] and indexes[beforeId] < index then
                        valid = false
                        break
                    end
                end
            end
        end
        if valid then
            wrapper.color = {r = 0.10, g = 0.62, b = 0.08}
        elseif hardFailure then
            wrapper.color = {r = 1, g = 0, b = 0}
        else
            wrapper.color = {r = 0.98, g = 0.66, b = 0.06}
        end
        wrapper.tooltip = list.parent:getTooltip(modInfo)
        allValid = allValid and valid
    end
    if list.parent.acceptButton then
        list.parent.acceptButton.enable = allValid
    end
end

function SMBManager.smbOrderListOnMouseDown(list, x, y)
    if #list.items == 0 then
        return
    end
    local row = list:rowAt(x, y)
    local playSound = true
    if row > #list.items then
        row = #list.items
        playSound = false
    elseif row < 1 then
        row = 1
        playSound = false
    end
    list.selected = row
    list.smbManagerSearchHighlightId = nil
    if playSound then
        getSoundManager():playUISound("UISelectListItem")
    end
    if list.mouseOverDragIcon then
        list.dragItem = list.items[row]
    end
end

function SMBManager.smbOrderListOnMouseUp(list, x, y)
    ISScrollingListBox.onMouseUp(list, x, y)
    if list.dragItem then
        local row = list:rowAt(x, y)
        if row >= 1 and row <= #list.items then
            local reordered = {}
            for index, wrapper in ipairs(list.items) do
                if index == row then
                    reordered[#reordered + 1] = list.dragItem
                end
                if wrapper ~= list.dragItem then
                    reordered[#reordered + 1] = wrapper
                end
            end
            list.items = reordered
        else
            local totalHeight = #list.items * list.dragItem.height
            if row == -1 and y > totalHeight and y < totalHeight + 100 then
                local reordered = {}
                for _, wrapper in ipairs(list.items) do
                    if wrapper ~= list.dragItem then
                        reordered[#reordered + 1] = wrapper
                    end
                end
                reordered[#reordered + 1] = list.dragItem
                list.items = reordered
            end
        end
        list:updateModsColor()
    end
    list.dragItem = nil
end

function SMBManager.smbOrderListOnMouseUpOutside(list, x, y)
    ISScrollingListBox.onMouseUpOutside(list, x, y)
    list.dragItem = nil
end

function SMBManager.smbOrderListDoDrawItem(list, y, item, alt)
    local mouseOver = list.mouseoverselected == item.index
    local itemId = item.item and tostring(item.item.modId) or nil
    if itemId and list.smbManagerSearchHighlightId == itemId then
        list:drawRect(0, y, list:getWidth(), item.height - 1, 0.55, 0.48, 0.08, 0.48)
    end
    if list.parent.joyfocus and list.selected == item.index then
        list:drawRect(0, y, list:getWidth(), item.height - 1, 0.3, 0.7, 0.35, 0.15)
    end
    if list.dragItem == item then
        list:drawRect(0, y, list:getWidth(), item.height - 1, 0.3, 0.7, 0.35, 0.15)
    end
    list:drawRectBorder(0, y, list:getWidth(), item.height, 0.5, list.borderColor.r, list.borderColor.g, list.borderColor.b)
    local shift = (item.height - list.boxSize) / 2
    list:drawTexture(list.dragTexture, shift, shift + y, 1, 1, 1, 1)
    if mouseOver
        and list:getMouseX() > shift
        and list:getMouseX() < list.boxSize + shift
        and list:getMouseY() > shift + y
        and list:getMouseY() < shift + y + list.boxSize then
        list.mouseOverDragIcon = item
    end
    if item.item.icon and item.item.icon ~= "" then
        list:drawTextureScaled(getTexture(item.item.icon), item.height + 8, y + (item.height - 28) / 2, 28, 28, 1, 1, 1, 1)
    else
        list:drawTextureScaled(Texture.getWhite(), item.height + 8, y + (item.height - 28) / 2, 28, 28, 0.1, 1, 1, 1)
    end
    local textY = list.itemPadY or (item.height - list.fontHgt) / 2
    local position = tostring(item.index)
    local positionRight = item.height + 50 + SMB_MANAGER_ORDER_NUMBER_GAP - SMB_MANAGER_ORDER_NUMBER_PAD
    list:drawText(position, positionRight - getTextManager():MeasureStringX(list.font, position), y + textY, 0.5, 0.5, 0.5, 0.9, list.font)
    list:drawText(item.item.name, item.height + 50 + SMB_MANAGER_ORDER_NUMBER_GAP, y + textY, item.color.r, item.color.g, item.color.b, 0.9, list.font)
    return y + item.height
end

function SMBManager.smbOrderSolveIds(model, ids)
    local wrappers = {}
    for _, rawId in ipairs(ids or {}) do
        local id = tostring(rawId)
        local data = model and model.mods and model.mods[id] or nil
        if not data then
            return {ok = false, kind = "permutation", entries = {id}}
        end
        wrappers[#wrappers + 1] = {item = {modId = id, modInfo = data.modInfo}}
    end
    local solution = smbOrderSolveItems(wrappers)
    if solution.ok then
        solution.itemById = nil
    end
    return solution
end

function SMBManager.smbOrderQuickAccept(selector)
    local model = selector and selector.model or nil
    local acceptButton = selector and selector.acceptButton or nil
    if not model or not acceptButton then
        return false
    end

    local previousIds = smbOrderReadActiveIds(model)
    local solution = SMBManager.smbOrderSolveIds(model, previousIds)
    if not solution or not solution.ok then
        print("SMB Manager: quick automatic order status=blocked reason=" .. tostring(solution and solution.kind or "unknown"))
        smbOrderShowProblem(selector, solution or {kind = "permutation"})
        return false
    end

    local wrappers = {}
    for _, id in ipairs(solution.ids) do
        local data = model.mods and model.mods[id] or nil
        wrappers[#wrappers + 1] = {item = {modId = id, modInfo = data and data.modInfo or nil}}
    end
    if not smbOrderValidatePermutation(wrappers, previousIds) then
        smbOrderShowProblem(selector, {kind = "permutation"})
        return false
    end
    local positions = smbOrderValidatePositions(wrappers)
    if not positions.ok then
        smbOrderShowProblem(selector, positions)
        return false
    end

    local written = smbOrderWriteActiveIds(model, solution.ids)
        and smbOrderSameSequence(solution.ids, smbOrderReadActiveIds(model))
    if not written then
        local restored = smbOrderWriteActiveIds(model, previousIds)
            and smbOrderSameSequence(previousIds, smbOrderReadActiveIds(model))
        print("SMB Manager: quick automatic order status=failed rollback=" .. tostring(restored))
        smbOrderShowProblem(selector, {kind = restored and "write" or "restore"})
        return false
    end

    acceptButton:forceClick()
    return true
end

local function smbOrderBuildVanillaPanel(selector)
    local screenWidth = math.max(1, getCore():getScreenWidth())
    local screenHeight = math.max(1, getCore():getScreenHeight())
    local width = math.min(math.max(1, screenWidth - 16),
        math.max(320, selector.width * 0.4))
    local height = math.min(math.max(1, screenHeight - 16),
        math.max(300, selector.height * 0.9))
    local panel = ModSelector.ModLoadOrderPanel:new(
        (getCore():getScreenWidth() - width) / 2,
        (getCore():getScreenHeight() - height) / 2,
        width,
        height,
        selector.model
    )
    panel:initialise()
    panel:instantiate()
    return panel
end

local function smbOrderShowVanillaPanel(selector, panel)
    selector:setVisible(false)
    panel:addToUIManager()
    panel:setAlwaysOnTop(true)
    panel:bringToTop()
    if selector.joyfocus then
        selector.joyfocus.focus = panel
        updateJoypadFocus(selector.joyfocus)
    end
end

local function smbOrderCleanupFailedPanel(panel)
    if not panel then
        return
    end
    panel:setVisible(false)
    panel:removeFromUIManager()
end

local function smbOrderRestoreSelector(selector)
    selector:setVisible(true, selector.joyfocus)
    selector:bringToTop()
end

function SMBManager.smbOrderOpenVanilla(selector)
    if not selector or not selector.model or not ModSelector or not ModSelector.ModLoadOrderPanel then
        return false
    end
    SMBManager.smbOrderEnhance()
    local built, panelOrError = pcall(smbOrderBuildVanillaPanel, selector)
    if not built then
        print("SMB Manager: load-order panel build failed: " .. tostring(panelOrError))
        smbOrderRestoreSelector(selector)
        return false
    end
    local panel = panelOrError
    local shown, showError = pcall(smbOrderShowVanillaPanel, selector, panel)
    if not shown then
        pcall(smbOrderCleanupFailedPanel, panel)
        smbOrderRestoreSelector(selector)
        print("SMB Manager: load-order panel display failed: " .. tostring(showError))
        return false
    end
    return true
end

function SMBManager.smbOrderEnhance()
    if not ModSelector or not ModSelector.ModLoadOrderPanel or not ModSelector.ModOrderListBox then
        return
    end
    local panelClass = ModSelector.ModLoadOrderPanel
    local listClass = ModSelector.ModOrderListBox

    panelClass.smbManagerOriginalOnAccept = panelClass.smbManagerOriginalOnAccept or panelClass.onAccept
    panelClass.smbManagerOriginalOnOptionMouseDown = panelClass.smbManagerOriginalOnOptionMouseDown or panelClass.onOptionMouseDown
    panelClass.smbManagerOriginalIsKeyConsumed = panelClass.smbManagerOriginalIsKeyConsumed or panelClass.isKeyConsumed
    panelClass.smbManagerOriginalOnKeyPress = panelClass.smbManagerOriginalOnKeyPress or panelClass.onKeyPress
    panelClass.smbManagerOriginalOnKeyRepeat = panelClass.smbManagerOriginalOnKeyRepeat or panelClass.onKeyRepeat
    panelClass.smbManagerOriginalOnKeyRelease = panelClass.smbManagerOriginalOnKeyRelease or panelClass.onKeyRelease
    panelClass.smbManagerOriginalOnJoypadDown = panelClass.smbManagerOriginalOnJoypadDown or panelClass.onJoypadDown
    panelClass.smbManagerOriginalOnJoypadDirLeft = panelClass.smbManagerOriginalOnJoypadDirLeft or panelClass.onJoypadDirLeft
    panelClass.smbManagerOriginalOnJoypadDirRight = panelClass.smbManagerOriginalOnJoypadDirRight or panelClass.onJoypadDirRight
    panelClass.createChildren = SMBManager.smbOrderPanelCreateChildren
    panelClass.instantiate = SMBManager.smbOrderPanelInstantiate
    panelClass.getTooltip = SMBManager.smbOrderPanelGetTooltip
    panelClass.render = SMBManager.smbOrderPanelRender
    panelClass.onMouseUpOutside = SMBManager.smbOrderPanelOnMouseUpOutside
    panelClass.autoSort = SMBManager.smbOrderAutoSort
    panelClass.onOptionMouseDown = SMBManager.smbOrderPanelOnOptionMouseDown
    panelClass.acceptChanges = SMBManager.smbOrderPanelAcceptChanges
    panelClass.isKeyConsumed = SMBManager.smbOrderPanelIsKeyConsumed
    panelClass.onKeyPress = SMBManager.smbOrderPanelOnKeyPress
    panelClass.onKeyRepeat = SMBManager.smbOrderPanelOnKeyRepeat
    panelClass.onKeyRelease = SMBManager.smbOrderPanelOnKeyRelease
    panelClass.onJoypadDown = SMBManager.smbOrderPanelOnJoypadDown
    panelClass.onJoypadDirLeft = SMBManager.smbOrderPanelOnJoypadDirLeft
    panelClass.onJoypadDirRight = SMBManager.smbOrderPanelOnJoypadDirRight
    panelClass.smbManagerOrderPatchVersion = 6

    listClass.updateModsColor = SMBManager.smbOrderListUpdateModsColor
    listClass.onMouseDown = SMBManager.smbOrderListOnMouseDown
    listClass.onMouseUp = SMBManager.smbOrderListOnMouseUp
    listClass.onMouseUpOutside = SMBManager.smbOrderListOnMouseUpOutside
    listClass.doDrawItem = SMBManager.smbOrderListDoDrawItem
    listClass.onRightMouseUp = SMBManager.smbOrderListOnRightMouseUp
    listClass.smbManagerOrderPatchVersion = 6
end
