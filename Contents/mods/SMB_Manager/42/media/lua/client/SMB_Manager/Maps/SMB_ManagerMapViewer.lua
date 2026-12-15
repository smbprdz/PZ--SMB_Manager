--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

require "ISUI/ISUIElement"
require "ISUI/ISPanelJoypad"
require "ISUI/ISScrollingListBox"
require "ISUI/ISButton"
require "ISUI/ISModalDialog"
require "ISUI/ISModalRichText"
require "ISUI/Maps/ISMapDefinitions"

SMBManager = SMBManager or {} -- Shared client namespace for the staged spatial map manager.
SMBManager.mapFootprintCache = SMBManager.mapFootprintCache or {} -- Session cache for immutable installed-map footprints.

local SMB_MANAGER_NOTICE_WIDTH = 450 -- Notice width, the one of the vanilla save notice (MainScreen.displayCheckSavefileModal); the text wraps.
local SMB_MANAGER_NOTICE_HEIGHT = 120 -- Initial notice height, the vanilla one; the window grows with the text and stays centered.
local SMB_MANAGER_NOTICE_MARGIN = 40 -- Screen margin the notice never crosses.
local SMB_MANAGER_MAP_UI_BORDER_SPACING = 10 -- Vanilla spacing used throughout the map viewer.
local SMB_MANAGER_MAP_FONT_HGT_SMALL = getTextManager():getFontHeight(UIFont.Small) -- Current vanilla small-font height.
local SMB_MANAGER_MAP_FONT_HGT_MEDIUM = getTextManager():getFontHeight(UIFont.Medium) -- Current vanilla medium-font height.
local SMB_MANAGER_MAP_FONT_HGT_LARGE = getTextManager():getFontHeight(UIFont.Large) -- Current vanilla large-font height.
local SMB_MANAGER_MAP_BUTTON_HGT = SMB_MANAGER_MAP_FONT_HGT_SMALL + 6 -- Vanilla ModSelector button height.
local SMB_MANAGER_MAP_JOYPAD_TEX_SIZE = 32 -- Vanilla joypad-button width allowance.
local SMB_MANAGER_MAP_CATALOG_BUDGET_MS = 4 -- Per-frame budget for installed-map discovery.
local SMB_MANAGER_MAP_CATALOG_OPERATIONS = 2 -- Maximum synchronous discovery operations allowed per frame.
local SMB_MANAGER_MAP_CANVAS = ISUIElement:derive("SMBManagerMapCanvas") -- Vanilla UIWorldMap host used by the viewer.
local SMB_MANAGER_MAP_FOLDER_LIST = ISScrollingListBox:derive("SMBManagerMapFolderList") -- Installed-map list used by the viewer.
local SMB_MANAGER_MAP_VIEWER = ISPanelJoypad:derive("SMBManagerMapViewer") -- Staged full-screen map manager.
SMBManager.MapViewer = SMB_MANAGER_MAP_VIEWER -- Exported viewer class for the SMB Manager client seam.
local SMB_MANAGER_MAP_TICK_TEXTURE = getTexture("media/ui/inventoryPanes/Tickbox_Tick.png") -- Vanilla checkbox texture for staged map activation.

local function smbMapText(key, fallback)
    return getTextOrNull(key) or fallback
end

local function smbMapFitText(text, font, maxWidth)
    local value = tostring(text or "")
    maxWidth = math.max(1, math.floor(tonumber(maxWidth) or 1))
    if getTextManager():MeasureStringX(font, value) <= maxWidth then
        return value
    end
    local suffix = "..."
    while #value > 0 and getTextManager():MeasureStringX(font, value .. suffix) > maxWidth do
        value = string.sub(value, 1, #value - 1)
    end
    if value ~= "" then
        return value .. suffix
    end

    return ""
end

local function smbMapReadJavaList(values)
    local result = {}
    if not values then
        return result
    end
    for index = 0, values:size() - 1 do
        table.insert(result, tostring(values:get(index)))
    end
    return result
end

local function smbMapCopyJavaList(values)
    return smbMapReadJavaList(values)
end

local function smbMapWriteJavaList(values, desired)
    values:clear()
    for _, value in ipairs(desired or {}) do
        values:add(value)
    end
end

local function smbMapSameSequence(left, right)
    if #left ~= #right then
        return false
    end
    for index, value in ipairs(left) do
        if right[index] ~= value then
            return false
        end
    end
    return true
end

local function smbMapListFiles(modID, mapFolder)
    return listFilesInModDirectory(modID, "media/maps/" .. mapFolder)
end

local function smbMapSortCells(a, b)
    if a.y == b.y then
        return a.x < b.x
    end
    return a.y < b.y
end

local function smbMapSortRunCells(a, b)
    if a.y == b.y then
        return a.x < b.x
    end
    return a.y < b.y
end

local function smbMapBuildCellRuns(cells)
    local ordered = {}
    for _, cell in ipairs(cells or {}) do
        ordered[#ordered + 1] = { x = cell.x, y = cell.y, status = cell.status }
    end
    table.sort(ordered, smbMapSortRunCells)
    local runs = {}
    for _, cell in ipairs(ordered) do
        local run = runs[#runs]
        if run and run.y == cell.y and run.status == cell.status and run.maxX + 1 == cell.x then
            run.maxX = cell.x
        else
            runs[#runs + 1] = { minX = cell.x, maxX = cell.x, y = cell.y, status = cell.status }
        end
    end
    return runs
end

local function smbMapGetFolders(modID)
    return getMapFoldersForMod(modID)
end

local function smbMapSortRecords(a, b)
    local mapA = string.lower(a.mapFolder)
    local mapB = string.lower(b.mapFolder)
    if mapA == mapB then
        return string.lower(a.modID) < string.lower(b.modID)
    end
    return mapA < mapB
end

local function smbMapLoadKentucky(canvas)
    local directory = "media/maps/Muldraugh, KY"
    local worldPath = directory .. "/worldmap.xml"
    if fileExists(worldPath) then
        canvas.mapAPI:addData(worldPath)
    end
    canvas.mapAPI:endDirectoryData()
    canvas.mapAPI:addImages(directory)
end

local function smbMapInitializeCanvasStyle(canvas)
    canvas.mapAPI:setBoundsFromData()
    local styleAPI = canvas.mapAPI:getStyleAPI()
    canvas.mapAPI:setBackgroundRGBA(219 / 255, 215 / 255, 192 / 255, 1.0)
    canvas.mapAPI:setBoolean("ImagePyramid", true)
    styleAPI:clear()
    local pyramidLayer = styleAPI:newPyramidLayer("pyramid")
    pyramidLayer:setPyramidFileName("pyramid.zip")
    pyramidLayer:addFill(0.0, 255.0, 255.0, 255.0, 255.0)
    MapUtils.initDefaultTextLayersV3(canvas)
    MapUtils.overlayPaper(canvas)
    canvas.mapAPI:setBoolean("CellGrid", true)
    canvas.mapAPI:resetView()
end

local function smbMapScanFolder(modID, mapFolder)
    local cacheKey = tostring(modID) .. "\0" .. tostring(mapFolder)
    local cached = SMBManager.mapFootprintCache[cacheKey]
    if cached then
        return cached
    end
    local cells = {}
    local seen = {}
    local result = {
        cells = cells,
        hasWorldMap = false,
        worldMapFiles = {},
        scanAvailable = type(listFilesInModDirectory) == "function",
        minX = nil,
        minY = nil,
        maxX = nil,
        maxY = nil,
    }

    if not result.scanAvailable then
        return result
    end

    local ok, files = pcall(smbMapListFiles, modID, mapFolder)
    if not ok or not files then
        result.scanAvailable = false
        return result
    end

    for index = 0, files:size() - 1 do
        local fileName = tostring(files:get(index))
        local baseName = fileName:match("([^/\\]+)$") or fileName
        if baseName == "worldmap.xml" or baseName == "worldmap.xml.bin" then
            result.hasWorldMap = true
            result.worldMapFiles[#result.worldMapFiles + 1] = fileName
        end

        local xText, yText = baseName:match("^world_(%-?%d+)_(%-?%d+)%.lotpack$")
        if xText and yText then
            local cellX = tonumber(xText)
            local cellY = tonumber(yText)
            local key = tostring(cellX) .. ":" .. tostring(cellY)
            if not seen[key] then
                seen[key] = true
                cells[#cells + 1] = { x = cellX, y = cellY }
                result.minX = result.minX and math.min(result.minX, cellX) or cellX
                result.minY = result.minY and math.min(result.minY, cellY) or cellY
                result.maxX = result.maxX and math.max(result.maxX, cellX) or cellX
                result.maxY = result.maxY and math.max(result.maxY, cellY) or cellY
            end
        end
    end

    table.sort(cells, smbMapSortCells)
    SMBManager.mapFootprintCache[cacheKey] = result
    return result
end

local function smbMapEnsureRecordFootprint(record)
    if not record or record.footprintScanned then
        return
    end
    local footprint = smbMapScanFolder(record.modID, record.mapFolder)
    record.cells = footprint.cells
    record.cellCount = #footprint.cells
    record.hasFootprint = #footprint.cells > 0
    record.hasWorldMap = footprint.hasWorldMap
    record.worldMapFiles = footprint.worldMapFiles
    record.scanAvailable = footprint.scanAvailable
    record.minX = footprint.minX
    record.minY = footprint.minY
    record.maxX = footprint.maxX
    record.maxY = footprint.maxY
    record.cellSet = {}
    for _, cell in ipairs(record.cells) do
        record.cellSet[tostring(cell.x) .. ":" .. tostring(cell.y)] = true
    end
    record.footprintScanned = true
end

local function smbMapCollectModRows(selector)
    local rows = {}
    if selector and selector.model and selector.model.sortedMods then
        for _, modData in ipairs(selector.model.sortedMods) do
            if modData.modInfo then
                rows[#rows + 1] = {
                    modID = tostring(modData.modId or modData.modInfo:getId()),
                    modName = tostring(modData.name or modData.modInfo:getName()),
                    modInfo = modData.modInfo,
                }
            end
        end
        return rows
    end

    for _, directory in ipairs(getModDirectoryTable()) do
        local modInfo = getModInfo(directory)
        if modInfo then
            rows[#rows + 1] = {
                modID = tostring(modInfo:getId()),
                modName = tostring(modInfo:getName()),
                modInfo = modInfo,
            }
        end
    end
    return rows
end

local function smbMapCreateCatalogJob(selector)
    return {
        rows = smbMapCollectModRows(selector),
        rowIndex = 1,
        pending = {},
        pendingIndex = 1,
        seen = {},
        activeMods = selector and selector.model and selector.model:getActiveMods() or nil,
        available = type(getMapFoldersForMod) == "function",
        complete = type(getMapFoldersForMod) ~= "function",
    }
end

local function smbMapCreateRecord(job, candidate)
    local modRow = candidate.modRow
    local mapFolder = candidate.mapFolder
    local uniqueKey = modRow.modID .. "\0" .. mapFolder
    if job.seen[uniqueKey] then
        return nil
    end
    job.seen[uniqueKey] = true
    local ownerActive = job.activeMods and job.activeMods:isModActive(modRow.modID) or false
    local record = {
        key = uniqueKey,
        mapFolder = mapFolder,
        modID = modRow.modID,
        modName = modRow.modName,
        modInfo = modRow.modInfo,
        ownerActive = ownerActive,
        cells = {},
        cellCount = 0,
        hasFootprint = false,
        hasWorldMap = false,
        worldMapFiles = {},
        scanAvailable = type(listFilesInModDirectory) == "function",
        footprintScanned = false,
        minX = nil,
        minY = nil,
        maxX = nil,
        maxY = nil,
    }
    smbMapEnsureRecordFootprint(record)
    return record.hasFootprint and record or nil
end

local function smbMapCatalogNext(job)
    if job.complete then
        return nil
    end
    local candidate = job.pending[job.pendingIndex]
    if candidate then
        job.pendingIndex = job.pendingIndex + 1
        return smbMapCreateRecord(job, candidate)
    end
    job.pending = {}
    job.pendingIndex = 1
    local modRow = job.rows[job.rowIndex]
    if not modRow then
        job.complete = true
        return nil
    end
    job.rowIndex = job.rowIndex + 1
    local ok, mapFolders = pcall(smbMapGetFolders, modRow.modID)
    if ok and mapFolders then
        for index = 0, mapFolders:size() - 1 do
            job.pending[#job.pending + 1] = {
                modRow = modRow,
                mapFolder = tostring(mapFolders:get(index)),
            }
        end
    end
    return false
end

local function smbMapRecordIntersectsBounds(record, minCellX, minCellY, maxCellX, maxCellY)
    if not record or not record.hasFootprint then
        return false
    end
    return record.maxX >= minCellX and record.minX <= maxCellX and
        record.maxY >= minCellY and record.minY <= maxCellY
end

local function smbMapFilterSpatialCatalog(records, minCellX, minCellY, maxCellX, maxCellY)
    local filtered = {}
    for _, record in ipairs(records or {}) do
        local intersectsKentucky = smbMapRecordIntersectsBounds(
            record,
            minCellX,
            minCellY,
            maxCellX,
            maxCellY
        )
        if record.hasFootprint and intersectsKentucky then
            filtered[#filtered + 1] = record
        end
    end
    table.sort(filtered, smbMapSortRecords)
    return filtered
end

local function smbMapReadCanvasBounds(canvas)
    return canvas.mapAPI:getMinXInSquares(),
        canvas.mapAPI:getMinYInSquares(),
        canvas.mapAPI:getMaxXInSquares(),
        canvas.mapAPI:getMaxYInSquares()
end

local function smbMapReadActiveIds(model)
    return smbMapReadJavaList(model:getActiveMods():getMods())
end

local function smbMapCountSet(values)
    local count = 0
    for _, _ in pairs(values) do
        count = count + 1
    end
    return count
end

local function smbMapSortedKeys(values)
    local result = {}
    for key, _ in pairs(values or {}) do
        table.insert(result, key)
    end
    table.sort(result)
    return result
end

local function smbMapDisableWithDependents(model, id, desired, visited)
    if visited[id] then
        return
    end
    visited[id] = true
    desired[id] = nil
    local requirement = model.requirements and model.requirements[id] or nil
    for dependentId, _ in pairs(requirement and requirement.neededFor or {}) do
        if desired[dependentId] then
            smbMapDisableWithDependents(model, dependentId, desired, visited)
        end
    end
end

local function smbMapEnableWithRequirements(model, id, desired, appended, visiting, visited)
    if visited[id] then
        desired[id] = true
        return nil
    end
    if visiting[id] then
        return { kind = "cycle", id = id }
    end
    local modData = model.mods and model.mods[id] or nil
    if not modData or not modData.modInfo then
        return { kind = "missing", id = id }
    end
    if not modData.modInfo:isAvailable() then
        return { kind = "unavailable", id = id }
    end

    visiting[id] = true
    for _, requiredId in ipairs(smbMapReadJavaList(modData.modInfo:getRequire())) do
        local problem = smbMapEnableWithRequirements(model, requiredId, desired, appended, visiting, visited)
        if problem then
            return problem
        end
    end
    visiting[id] = nil
    visited[id] = true
    if not desired[id] then
        table.insert(appended, id)
    end
    desired[id] = true
    return nil
end

local function smbMapFindIncompatible(model, desired)
    for _, id in ipairs(smbMapSortedKeys(desired)) do
        for _, incompatibleId in ipairs(smbMapSortedKeys(model.incompatibles and model.incompatibles[id] or {})) do
            if desired[incompatibleId] then
                return { kind = "incompatible", id = id, otherId = incompatibleId }
            end
        end
    end
    return nil
end

local function smbMapBuildActivationPlan(viewer)
    local model = viewer.selector and viewer.selector.model or nil
    if not model then
        return { ok = false, kind = "model" }
    end

    local currentIds = smbMapReadActiveIds(model)
    local current = {}
    local desired = {}
    for _, id in ipairs(currentIds) do
        current[id] = true
        desired[id] = true
    end

    local disabledOwners = {}
    for _, id in ipairs(smbMapSortedKeys(viewer.originalOwners)) do
        local originalActive = viewer.originalOwners[id]
        if originalActive and not viewer.stagedOwners[id] then
            disabledOwners[id] = true
            smbMapDisableWithDependents(model, id, desired, {})
        end
    end

    local appended = {}
    local visited = {}
    for _, id in ipairs(smbMapSortedKeys(viewer.stagedOwners)) do
        local stagedActive = viewer.stagedOwners[id]
        if stagedActive and not desired[id] then
            local problem = smbMapEnableWithRequirements(model, id, desired, appended, {}, visited)
            if problem then
                problem.ok = false
                problem.desired = desired
                return problem
            end
        end
    end

    for id, _ in pairs(disabledOwners) do
        if desired[id] then
            return { ok = false, kind = "requiredDisabled", id = id, desired = desired }
        end
    end

    local incompatible = smbMapFindIncompatible(model, desired)
    if incompatible then
        incompatible.ok = false
        incompatible.desired = desired
        return incompatible
    end

    local candidate = {}
    for _, id in ipairs(currentIds) do
        if desired[id] then
            table.insert(candidate, id)
        end
    end
    for _, id in ipairs(appended) do
        if desired[id] then
            local alreadyAdded = false
            for _, candidateId in ipairs(candidate) do
                if candidateId == id then
                    alreadyAdded = true
                    break
                end
            end
            if not alreadyAdded then
                table.insert(candidate, id)
            end
        end
    end

    local solution = SMBManager.smbOrderSolveIds and SMBManager.smbOrderSolveIds(model, candidate) or nil
    if not solution or not solution.ok then
        return { ok = false, kind = "order", problem = solution, desired = desired }
    end

    local survivingCurrent = {}
    local survivingSolved = {}
    for _, id in ipairs(currentIds) do
        if desired[id] then
            table.insert(survivingCurrent, id)
        end
    end
    for _, id in ipairs(solution.ids) do
        if current[id] and desired[id] then
            table.insert(survivingSolved, id)
        end
    end
    if not smbMapSameSequence(survivingCurrent, survivingSolved) then
        return { ok = false, kind = "existingOrder", desired = desired }
    end

    local added = 0
    local removed = 0
    local addedIds = {}
    local removedIds = {}
    for id, _ in pairs(desired) do
        if not current[id] then
            added = added + 1
        end
    end
    for _, id in ipairs(solution.ids) do
        if not current[id] then
            table.insert(addedIds, id)
        end
    end
    for _, id in ipairs(currentIds) do
        if not desired[id] then
            removed = removed + 1
            table.insert(removedIds, id)
        end
    end
    local currentMaps = smbMapCopyJavaList(model:getActiveMods():getMapOrder())
    local removeFolders = {}
    local desiredFolders = {}
    local newFolders = {}
    for _, record in ipairs(viewer.records) do
        if desired[record.modID] then
            desiredFolders[record.mapFolder] = true
            if not current[record.modID] then
                newFolders[record.mapFolder] = true
            end
        elseif current[record.modID] then
            removeFolders[record.mapFolder] = true
        end
    end
    local targetMaps = {}
    local presentMaps = {}
    for _, mapFolder in ipairs(currentMaps) do
        if not removeFolders[mapFolder] or desiredFolders[mapFolder] then
            table.insert(targetMaps, mapFolder)
            presentMaps[mapFolder] = true
        end
    end
    for _, record in ipairs(viewer.records) do
        if newFolders[record.mapFolder] and not presentMaps[record.mapFolder] then
            table.insert(targetMaps, record.mapFolder)
            presentMaps[record.mapFolder] = true
        end
    end

    return {
        ok = true,
        ids = solution.ids,
        maps = targetMaps,
        desired = desired,
        added = added,
        removed = removed,
        addedIds = addedIds,
        removedIds = removedIds,
        currentCount = smbMapCountSet(current),
        desiredCount = smbMapCountSet(desired),
    }
end

local function smbMapRestoreActiveState(model, modIds, mapOrder)
    local activeMods = model:getActiveMods()
    smbMapWriteJavaList(activeMods:getMods(), modIds)
    smbMapWriteJavaList(activeMods:getMapOrder(), mapOrder)
    model:refreshMods()
    return smbMapSameSequence(modIds, smbMapCopyJavaList(activeMods:getMods())) and
        smbMapSameSequence(mapOrder, smbMapCopyJavaList(activeMods:getMapOrder()))
end

function SMB_MANAGER_MAP_CANVAS:instantiate()
    self.javaObject = UIWorldMap.new(self)
    self.mapAPI = self.javaObject:getAPIv3()
    self.mapAPI:setBoolean("ClampBaseZoomToPoint5", false)
    self.mapAPI:setBoolean("DebugInfo", false)
    self.mapAPI:setBoolean("ImagePyramid", true)
    self.mapAPI:setBoolean("InfiniteZoom", true)
    self.mapAPI:setBoolean("Isometric", false)
    self.mapAPI:setBoolean("CellGrid", true)
    self.javaObject:setX(self.x)
    self.javaObject:setY(self.y)
    self.javaObject:setWidth(self.width)
    self.javaObject:setHeight(self.height)
    self.javaObject:setAnchorLeft(self.anchorLeft)
    self.javaObject:setAnchorRight(self.anchorRight)
    self.javaObject:setAnchorTop(self.anchorTop)
    self.javaObject:setAnchorBottom(self.anchorBottom)

    local ok, loadError = pcall(smbMapLoadKentucky, self)
    if not ok then
        self.loadError = tostring(loadError)
    end
end

function SMB_MANAGER_MAP_CANVAS:prerender()
    ISUIElement.prerender(self)
    if self.ready or self.loadError or not self.mapAPI then
        return
    end
    if self.mapAPI:getDataCount() > 0 and self.mapAPI:isDataLoaded() then
        local ok, styleError = pcall(smbMapInitializeCanvasStyle, self)
        if ok then
            self.ready = true
            if self.parent and self.parent.smbOnMapCanvasReady then
                self.parent:smbOnMapCanvasReady()
            end
        else
            self.loadError = tostring(styleError)
        end
    end
end

function SMB_MANAGER_MAP_CANVAS:renderCellRange(minCellX, maxCellX, cellY, fillR, fillG, fillB, fillA, borderR, borderG, borderB)
    local cellSize = self.cellSize
    local worldX1 = minCellX * cellSize
    local worldY1 = cellY * cellSize
    local worldX2 = (maxCellX + 1) * cellSize
    local worldY2 = (cellY + 1) * cellSize
    local uiX1 = self.mapAPI:worldToUIX(worldX1, worldY1)
    local uiY1 = self.mapAPI:worldToUIY(worldX1, worldY1)
    local uiX2 = self.mapAPI:worldToUIX(worldX2, worldY1)
    local uiY2 = self.mapAPI:worldToUIY(worldX2, worldY1)
    local uiX3 = self.mapAPI:worldToUIX(worldX2, worldY2)
    local uiY3 = self.mapAPI:worldToUIY(worldX2, worldY2)
    local uiX4 = self.mapAPI:worldToUIX(worldX1, worldY2)
    local uiY4 = self.mapAPI:worldToUIY(worldX1, worldY2)
    local left = math.min(uiX1, uiX2, uiX3, uiX4)
    local top = math.min(uiY1, uiY2, uiY3, uiY4)
    local right = math.max(uiX1, uiX2, uiX3, uiX4)
    local bottom = math.max(uiY1, uiY2, uiY3, uiY4)

    if right >= 0 and bottom >= 0 and left <= self.width and top <= self.height then
        local clippedLeft = math.max(0, left)
        local clippedTop = math.max(0, top)
        local clippedRight = math.min(self.width, right)
        local clippedBottom = math.min(self.height, bottom)
        local width = math.max(1, clippedRight - clippedLeft)
        local height = math.max(1, clippedBottom - clippedTop)
        self:drawRect(clippedLeft, clippedTop, width, height, fillA, fillR, fillG, fillB)
        local cellCount = maxCellX - minCellX + 1
        local screenCellWidth = (right - left) / cellCount
        if screenCellWidth >= 3 and bottom - top >= 3 then
            for index = 0, cellCount - 1 do
                local cellLeft = left + screenCellWidth * index
                local cellRight = left + screenCellWidth * (index + 1)
                local borderLeft = math.max(0, cellLeft)
                local borderTop = math.max(0, top)
                local borderRight = math.min(self.width, cellRight)
                local borderBottom = math.min(self.height, bottom)
                if borderRight >= 0 and borderBottom >= 0 and borderLeft <= self.width and borderTop <= self.height then
                    self:drawRectBorder(
                        borderLeft,
                        borderTop,
                        math.max(1, borderRight - borderLeft),
                        math.max(1, borderBottom - borderTop),
                        0.9,
                        borderR,
                        borderG,
                        borderB
                    )
                end
            end
        else
            self:drawRectBorder(clippedLeft, clippedTop, width, height, 0.9, borderR, borderG, borderB)
        end
    end
end

function SMB_MANAGER_MAP_CANVAS:renderCell(cellX, cellY, fillR, fillG, fillB, fillA, borderR, borderG, borderB)
    self:renderCellRange(cellX, cellX, cellY, fillR, fillG, fillB, fillA, borderR, borderG, borderB)
end

function SMB_MANAGER_MAP_CANVAS:rebuildSelectedRuns()
    local cells = {}
    local record = self.selectedRecord
    if record and record.hasFootprint then
        for _, cell in ipairs(record.cells) do
            local key = tostring(cell.x) .. ":" .. tostring(cell.y)
            local entry = self.cellIndex and self.cellIndex[key] or nil
            local status
            if record.stagedActive then
                status = entry and #entry.records > 1 and "selectedOverlap" or "selected"
            else
                status = entry and "previewOverlap" or "preview"
            end
            cells[#cells + 1] = { x = cell.x, y = cell.y, status = status }
        end
    end
    self.selectedRuns = smbMapBuildCellRuns(cells)
end

function SMB_MANAGER_MAP_CANVAS:renderStagedFootprints()
    if not self.ready then
        return
    end

    for _, run in ipairs(self.cellRuns or {}) do
        if run.status == "overlap" then
            self:renderCellRange(run.minX, run.maxX, run.y, 0.75, 0.08, 0.08, 0.38, 1.0, 0.3, 0.2)
        else
            self:renderCellRange(run.minX, run.maxX, run.y, 0.05, 0.65, 0.2, 0.24, 0.25, 0.9, 0.55)
        end
    end

    for _, run in ipairs(self.selectedRuns or {}) do
        if run.status == "selectedOverlap" then
            self:renderCellRange(run.minX, run.maxX, run.y, 0.75, 0.08, 0.08, 0.55, 1.0, 0.3, 0.2)
        elseif run.status == "selected" then
            self:renderCellRange(run.minX, run.maxX, run.y, 0.1, 0.9, 0.3, 0.42, 0.65, 1.0, 0.75)
        elseif run.status == "previewOverlap" then
            self:renderCellRange(run.minX, run.maxX, run.y, 0.8, 0.08, 0.05, 0.48, 1.0, 0.35, 0.2)
        else
            self:renderCellRange(run.minX, run.maxX, run.y, 1.0, 0.62, 0.08, 0.30, 1.0, 0.78, 0.2)
        end
    end
end

function SMB_MANAGER_MAP_CANVAS:updateHoverCell()
    self.hoverCell = nil
    if not self.ready or not self:isMouseOver() then
        return
    end
    local mouseX = self:getMouseX()
    local mouseY = self:getMouseY()
    if mouseX < 0 or mouseY < 0 or mouseX > self.width or mouseY > self.height then
        return
    end
    local cellX = math.floor(self.mapAPI:uiToWorldX(mouseX, mouseY) / self.cellSize)
    local cellY = math.floor(self.mapAPI:uiToWorldY(mouseX, mouseY) / self.cellSize)
    local key = tostring(cellX) .. ":" .. tostring(cellY)
    local records = {}
    local seen = {}
    local entry = self.cellIndex and self.cellIndex[key] or nil
    for _, record in ipairs(entry and entry.records or {}) do
        table.insert(records, record)
        seen[record.key] = true
    end
    local selected = self.selectedRecord
    if selected and not selected.stagedActive and selected.cellSet and selected.cellSet[key] and not seen[selected.key] then
        table.insert(records, selected)
    end
    if #records > 0 then
        self.hoverCell = { x = cellX, y = cellY, records = records }
    end
end

function SMB_MANAGER_MAP_CANVAS:renderHoverTooltip()
    local hover = self.hoverCell
    if not hover then
        return
    end
    local lines = {
        smbMapText("UI_SMB_Manager_MapViewer_Cell", "Cell") .. " " .. tostring(hover.x) .. ", " .. tostring(hover.y)
    }
    local maxRecords = 5
    local maxLineWidth = math.max(80, self.width - SMB_MANAGER_MAP_UI_BORDER_SPACING * 4)
    for index, record in ipairs(hover.records) do
        if index > maxRecords then
            table.insert(lines, smbMapText("UI_SMB_Manager_MapViewer_MoreMaps", "Other maps") .. ": " .. tostring(#hover.records - maxRecords))
            break
        end
        table.insert(lines, smbMapFitText(record.mapFolder .. " | " .. record.modName, UIFont.Small, maxLineWidth))
    end
    if #hover.records > 1 then
        table.insert(lines, smbMapText("UI_SMB_Manager_MapViewer_Overlap", "Overlapping map cell detected"))
    end

    local tooltipWidth = 0
    for _, line in ipairs(lines) do
        tooltipWidth = math.max(tooltipWidth, getTextManager():MeasureStringX(UIFont.Small, line))
    end
    tooltipWidth = tooltipWidth + SMB_MANAGER_MAP_UI_BORDER_SPACING * 2
    tooltipWidth = math.min(self.width - 4, tooltipWidth)
    local tooltipHeight = #lines * (SMB_MANAGER_MAP_FONT_HGT_SMALL + 2) + SMB_MANAGER_MAP_UI_BORDER_SPACING * 2
    local x = math.min(self.width - tooltipWidth - 2, self:getMouseX() + 16)
    local y = math.min(self.height - tooltipHeight - 2, self:getMouseY() + 16)
    x = math.max(2, x)
    y = math.max(2, y)
    self:drawRect(x, y, tooltipWidth, tooltipHeight, 0.92, 0, 0, 0)
    self:drawRectBorder(x, y, tooltipWidth, tooltipHeight, 0.8, 1, 1, 1)
    local textY = y + SMB_MANAGER_MAP_UI_BORDER_SPACING
    for index, line in ipairs(lines) do
        local red, green, blue = 0.9, 0.9, 0.9
        if index == #lines and #hover.records > 1 then
            red, green, blue = 1.0, 0.35, 0.2
        end
        self:drawText(line, x + SMB_MANAGER_MAP_UI_BORDER_SPACING, textY, red, green, blue, 1, UIFont.Small)
        textY = textY + SMB_MANAGER_MAP_FONT_HGT_SMALL + 2
    end
end

function SMB_MANAGER_MAP_CANVAS:render()
    ISUIElement.render(self)
    self:updateHoverCell()
    self:renderStagedFootprints()
    self:drawRectBorder(0, 0, self.width, self.height, 0.6, 1, 1, 1)

    if not self.ready then
        local message = self.loadError and
            smbMapText("UI_SMB_Manager_MapViewer_LoadError", "The vanilla map could not be loaded.") or
            smbMapText("UI_SMB_Manager_MapViewer_Loading", "Loading the Kentucky map...")
        self:drawRect(0, 0, self.width, self.height, 0.55, 0, 0, 0)
        self:drawTextCentre(message, self.width / 2, self.height / 2 - SMB_MANAGER_MAP_FONT_HGT_SMALL / 2, 1, 1, 1, 1, UIFont.Small)
    end
    self:renderHoverTooltip()
end

function SMB_MANAGER_MAP_CANVAS:setSelectedRecord(record)
    self.selectedRecord = record
    self:rebuildSelectedRuns()
end

function SMB_MANAGER_MAP_CANVAS:setCellIndex(cellIndex)
    self.cellIndex = cellIndex or {}
    local cells = {}
    for _, entry in pairs(self.cellIndex) do
        cells[#cells + 1] = {
            x = entry.x,
            y = entry.y,
            status = #entry.records > 1 and "overlap" or "active",
        }
    end
    self.cellRuns = smbMapBuildCellRuns(cells)
    self:rebuildSelectedRuns()
end

function SMB_MANAGER_MAP_CANVAS:focusRecord(record)
    if not self.ready or not record or not record.hasFootprint then
        return
    end
    local centerX = ((record.minX + record.maxX + 1) * self.cellSize) / 2
    local centerY = ((record.minY + record.maxY + 1) * self.cellSize) / 2
    self.mapAPI:centerOn(centerX, centerY)
end

function SMB_MANAGER_MAP_CANVAS:onMouseDown(x, y)
    if not self.ready then
        return true
    end
    self.dragging = true
    self.dragStartX = x
    self.dragStartY = y
    self.dragStartCX = self.mapAPI:getCenterWorldX()
    self.dragStartCY = self.mapAPI:getCenterWorldY()
    self.dragStartZoomF = self.mapAPI:getZoomF()
    self.dragStartWorldX = self.mapAPI:uiToWorldX(x, y)
    self.dragStartWorldY = self.mapAPI:uiToWorldY(x, y)
    self.dragMoved = false
    return true
end

function SMB_MANAGER_MAP_CANVAS:onMouseMove(dx, dy)
    if self.dragging then
        local mouseX = self:getMouseX()
        local mouseY = self:getMouseY()
        if math.abs(mouseX - self.dragStartX) > 4 or math.abs(mouseY - self.dragStartY) > 4 then
            self.dragMoved = true
        end
        local worldX = self.mapAPI:uiToWorldX(mouseX, mouseY, self.dragStartZoomF, self.dragStartCX, self.dragStartCY)
        local worldY = self.mapAPI:uiToWorldY(mouseX, mouseY, self.dragStartZoomF, self.dragStartCX, self.dragStartCY)
        self.mapAPI:centerOn(self.dragStartCX + self.dragStartWorldX - worldX, self.dragStartCY + self.dragStartWorldY - worldY)
    end
    return true
end

function SMB_MANAGER_MAP_CANVAS:onMouseMoveOutside(dx, dy)
    return self:onMouseMove(dx, dy)
end

function SMB_MANAGER_MAP_CANVAS:onMouseUp(x, y)
    local selectCell = self.dragging and not self.dragMoved
    self.dragging = false
    if selectCell then
        self:smbSelectRecordAt(x, y)
    end
    return true
end

function SMB_MANAGER_MAP_CANVAS:onMouseUpOutside(x, y)
    self.dragging = false
    return true
end

function SMB_MANAGER_MAP_CANVAS:onMouseDoubleClick(x, y)
    if self.ready then
        self.mapAPI:resetView()
    end
    return true
end

function SMB_MANAGER_MAP_CANVAS:onMouseWheel(delta)
    if self.ready then
        self.mapAPI:zoomAt(self:getMouseX(), self:getMouseY(), delta)
    end
    return true
end

function SMB_MANAGER_MAP_CANVAS:smbSelectRecordAt(x, y)
    if not self.ready or not self.parent or not self.parent.smbSelectRecordFromCanvas then
        return
    end
    local cellX = math.floor(self.mapAPI:uiToWorldX(x, y) / self.cellSize)
    local cellY = math.floor(self.mapAPI:uiToWorldY(x, y) / self.cellSize)
    local key = tostring(cellX) .. ":" .. tostring(cellY)
    local entry = self.cellIndex and self.cellIndex[key] or nil
    local records = entry and entry.records or nil
    if not records or #records == 0 then
        local selected = self.selectedRecord
        if selected and selected.cellSet and selected.cellSet[key] then
            self.parent:smbSelectRecordFromCanvas(selected)
        end
        return
    end
    local targetIndex = 1
    local selected = self.parent.selectedRecord
    if selected and #records > 1 then
        for index, record in ipairs(records) do
            if record.key == selected.key then
                targetIndex = index % #records + 1
                break
            end
        end
    end
    self.parent:smbSelectRecordFromCanvas(records[targetIndex])
end

function SMB_MANAGER_MAP_CANVAS:new(x, y, width, height)
    local o = ISUIElement.new(self, x, y, width, height)
    o.anchorLeft = true
    o.anchorRight = true
    o.anchorTop = true
    o.anchorBottom = true
    o.cellSize = getCellSizeInSquares()
    o.ready = false
    o.loadError = nil
    o.selectedRecord = nil
    o.cellIndex = {}
    o.cellRuns = {}
    o.selectedRuns = {}
    o.hoverCell = nil
    o.dragMoved = false
    return o
end

function SMB_MANAGER_MAP_FOLDER_LIST:doDrawItem(y, item, alt)
    if y + self:getYScroll() + item.height < 0 or y + self:getYScroll() >= self.height then
        return y + item.height
    end
    local record = item.item
    local selected = self.selected == item.index
    if selected then
        self:drawRect(0, y, self.width, item.height - 1, 0.3, 0.7, 0.35, 0.15)
    elseif self.mouseoverselected == item.index and self:isMouseOver() then
        self:drawRect(0, y, self.width, item.height - 1, 0.18, 0.7, 0.7, 0.7)
    end
    self:drawRectBorder(0, y, self.width, item.height, 0.35, 1, 1, 1)

    local markerR, markerG, markerB = 0.55, 0.55, 0.55
    local titleR, titleG, titleB = 0.82, 0.82, 0.82
    if record.implicitActive then
        markerR, markerG, markerB = 0.95, 0.72, 0.2
        titleR, titleG, titleB = 0.95, 0.82, 0.35
    elseif record.stagedActive then
        markerR, markerG, markerB = 0.1, 0.9, 0.1
        titleR, titleG, titleB = 0.1, 0.9, 0.1
    elseif record.hasFootprint then
        markerR, markerG, markerB = 0.9, 0.65, 0.2
    end

    local tickSize = math.max(16, math.min(SMB_MANAGER_MAP_BUTTON_HGT - 4, item.height - 8))
    local tickY = y + math.floor((item.height - tickSize) / 2)
    self:drawRectBorder(7, tickY, tickSize, tickSize, 0.65, 1, 1, 1)
    if record.stagedActive and SMB_MANAGER_MAP_TICK_TEXTURE then
        self:drawTextureScaledAspect(SMB_MANAGER_MAP_TICK_TEXTURE, 7, tickY, tickSize, tickSize, 1, 0.1, 1.0, 0.1)
    end
    local markerX = 7 + tickSize + 7
    local textX = markerX + 11
    local textWidth = math.max(40, self.width - textX - 18)
    self:drawRect(markerX, y + 5, 4, item.height - 10, 0.9, markerR, markerG, markerB)
    self:drawText(smbMapFitText(record.mapFolder, UIFont.Small, textWidth), textX, y + 3, titleR, titleG, titleB, 1, UIFont.Small)
    self:drawText(smbMapFitText(record.modName, UIFont.Small, textWidth), textX, y + 4 + SMB_MANAGER_MAP_FONT_HGT_SMALL, 0.62, 0.62, 0.62, 1, UIFont.Small)
    return y + item.height
end

function SMB_MANAGER_MAP_FOLDER_LIST:onMouseDown(x, y)
    if #self.items == 0 then
        return
    end
    local row = self:rowAt(x, y)
    ISScrollingListBox.onMouseDown(self, x, y)
    local tickSize = math.max(16, math.min(SMB_MANAGER_MAP_BUTTON_HGT - 4, self.itemheight - 8))
    if row >= 1 and row <= #self.items and x <= 7 + tickSize + 7 and self.viewer then
        self.viewer:smbToggleRecord(self.items[row].item)
    end
end

function SMB_MANAGER_MAP_FOLDER_LIST:new(x, y, width, height)
    local o = ISScrollingListBox.new(self, x, y, width, height)
    o.backgroundColor = { r = 0, g = 0, b = 0, a = 0.3 }
    o.borderColor = { r = 1, g = 1, b = 1, a = 0.2 }
    o.drawBorder = true
    o.itemheight = SMB_MANAGER_MAP_FONT_HGT_SMALL * 2 + 9
    o.font = UIFont.Small
    return o
end

local function smbMapButtonWidth(text)
    return SMB_MANAGER_MAP_JOYPAD_TEX_SIZE + SMB_MANAGER_MAP_UI_BORDER_SPACING * 2 + getTextManager():MeasureStringX(UIFont.Small, text)
end

local function smbMapCompactButtonWidth(text)
    return SMB_MANAGER_MAP_UI_BORDER_SPACING * 2 + getTextManager():MeasureStringX(UIFont.Small, text)
end

local function smbMapModName(model, id)
    local data = model and model.mods and model.mods[id] or nil
    return data and data.name or id
end

local function smbMapAffectedNames(model, ids)
    local names = {}
    local limit = 5
    for index, id in ipairs(ids or {}) do
        if index > limit then
            table.insert(names, "+" .. tostring(#ids - limit))
            break
        end
        table.insert(names, smbMapModName(model, id))
    end
    return table.concat(names, "\n")
end

local function smbMapProblemText(viewer, problem)
    local model = viewer.selector and viewer.selector.model or nil
    if problem.kind == "missing" then
        return getText("UI_SMB_Manager_MapViewer_ProblemMissing", smbMapModName(model, problem.id))
    end
    if problem.kind == "unavailable" then
        return getText("UI_SMB_Manager_MapViewer_ProblemUnavailable", smbMapModName(model, problem.id))
    end
    if problem.kind == "requiredDisabled" then
        return getText("UI_SMB_Manager_MapViewer_ProblemRequiredDisabled", smbMapModName(model, problem.id))
    end
    if problem.kind == "incompatible" then
        return getText(
            "UI_SMB_Manager_MapViewer_ProblemIncompatible",
            smbMapModName(model, problem.id),
            smbMapModName(model, problem.otherId)
        )
    end
    if problem.kind == "cycle" then
        return getText("UI_SMB_Manager_MapViewer_ProblemCycle", smbMapModName(model, problem.id))
    end
    if problem.kind == "existingOrder" then
        return getText("UI_SMB_Manager_MapViewer_ProblemExistingOrder")
    end
    return getText("UI_SMB_Manager_MapViewer_ProblemOrder")
end

function SMBManager.smbNoticeWindow(text)
    local screenWidth = getCore():getScreenWidth()
    local width = math.min(SMB_MANAGER_NOTICE_WIDTH, math.max(1, screenWidth - SMB_MANAGER_NOTICE_MARGIN))
    local rich = " " .. string.gsub(tostring(text), "\n", " <LINE> ")
    local notice = ISModalRichText:new(
        screenWidth / 2 - width / 2,
        getCore():getScreenHeight() / 2 - SMB_MANAGER_NOTICE_HEIGHT / 2,
        width, SMB_MANAGER_NOTICE_HEIGHT, rich, false)
    notice:initialise()
    notice:addToUIManager()
    notice:setAlwaysOnTop(true)
    return notice
end

local function smbMapShowModal(viewer, text, yesno, callback)
    if not yesno then
        local notice = SMBManager.smbNoticeWindow(text)
        notice:setCapture(true)
        notice:bringToTop()
        if viewer.returnJoyfocus then
            notice.prevFocus = viewer
            viewer.returnJoyfocus.focus = notice
            updateJoypadFocus(viewer.returnJoyfocus)
        end
        return
    end
    local screenWidth = math.max(1, getCore():getScreenWidth())
    local screenHeight = math.max(1, getCore():getScreenHeight())
    local width = math.min(460, math.max(1, screenWidth - 20))
    local height = math.min(170, math.max(1, screenHeight - 20))
    local modal = ISModalDialog:new(
        (screenWidth - width) / 2,
        (screenHeight - height) / 2,
        width,
        height,
        text,
        yesno,
        viewer,
        callback
    )
    modal:initialise()
    modal:setX(math.max(0, (getCore():getScreenWidth() - modal:getWidth()) / 2))
    modal:setY(math.max(0, (getCore():getScreenHeight() - modal:getHeight()) / 2))
    modal:setCapture(true)
    modal:setAlwaysOnTop(true)
    modal:addToUIManager()
    modal:bringToTop()
    if viewer.returnJoyfocus then
        modal.prevFocus = viewer
        viewer.returnJoyfocus.focus = modal
        updateJoypadFocus(viewer.returnJoyfocus)
    end
end

local function smbMapApplyTransaction(viewer, plan)
    local model = viewer.selector.model
    local activeMods = model:getActiveMods()
    smbMapWriteJavaList(activeMods:getMods(), plan.ids)
    smbMapWriteJavaList(activeMods:getMapOrder(), plan.maps)
    model:refreshMods()
    if not smbMapSameSequence(plan.ids, smbMapCopyJavaList(activeMods:getMods())) then
        error("SMB Manager map activation verification failed")
    end
    if not smbMapSameSequence(plan.maps, smbMapCopyJavaList(activeMods:getMapOrder())) then
        error("SMB Manager map-order verification failed")
    end
end

function SMB_MANAGER_MAP_VIEWER:smbHasChanges()
    for id, originalActive in pairs(self.originalOwners) do
        if self.stagedOwners[id] ~= originalActive then
            return true
        end
    end
    return false
end

function SMB_MANAGER_MAP_VIEWER:smbRebuildMapList()
    if not self.mapList then
        return
    end
    local selectedKey = self.selectedRecord and self.selectedRecord.key or nil
    self.mapList:clear()
    local selectedIndex = 0
    for index, record in ipairs(self.records) do
        self.mapList:addItem(record.mapFolder, record)
        if record.key == selectedKey then
            selectedIndex = index
        end
    end
    if selectedIndex == 0 and #self.mapList.items > 0 then
        selectedIndex = 1
    end
    self.mapList.selected = selectedIndex
    if selectedIndex > 0 then
        self:onMapSelected(self.mapList.items[selectedIndex].item, true)
    else
        self.selectedRecord = nil
        if self.mapCanvas then
            self.mapCanvas:setSelectedRecord(nil)
        end
    end
end

function SMB_MANAGER_MAP_VIEWER:smbFinishCatalog()
    table.sort(self.allRecords, smbMapSortRecords)
    if self.catalogBounds then
        self.records = smbMapFilterSpatialCatalog(
            self.allRecords,
            self.catalogBounds.minX,
            self.catalogBounds.minY,
            self.catalogBounds.maxX,
            self.catalogBounds.maxY
        )
    else
        self.records = {}
    end
    self.catalogLoading = false
    self:smbRebuildMapList()
    self:smbRefreshOverlays()
    self:recalcLayout()
end

function SMB_MANAGER_MAP_VIEWER:smbAdvanceCatalog()
    local job = self.catalogJob
    if not self.catalogLoading or not job then
        return
    end
    local startedAt = getTimestampMs()
    local operations = 0
    repeat
        operations = operations + 1
        local record = smbMapCatalogNext(job)
        if record then
            self.allRecords[#self.allRecords + 1] = record
            if self.originalOwners[record.modID] == nil then
                self.originalOwners[record.modID] = record.ownerActive == true
                self.stagedOwners[record.modID] = record.ownerActive == true
            end
            record.stagedActive = record.ownerActive == true
            record.overlapCellCount = 0
        end
    until job.complete or operations >= SMB_MANAGER_MAP_CATALOG_OPERATIONS or getTimestampMs() - startedAt >= SMB_MANAGER_MAP_CATALOG_BUDGET_MS
    if job.complete then
        self:smbFinishCatalog()
    end
end

function SMB_MANAGER_MAP_VIEWER:smbOnMapCanvasReady()
    if self.catalogBounds or not self.mapCanvas or not self.mapCanvas.mapAPI then
        return
    end
    local cellSize = self.mapCanvas.cellSize
    local ok, minX, minY, maxX, maxY = pcall(smbMapReadCanvasBounds, self.mapCanvas)
    if not ok then
        return
    end
    local minCellX = math.floor(minX / cellSize)
    local minCellY = math.floor(minY / cellSize)
    local maxCellX = math.floor(maxX / cellSize)
    local maxCellY = math.floor(maxY / cellSize)
    self.catalogBounds = {
        minX = minCellX,
        minY = minCellY,
        maxX = maxCellX,
        maxY = maxCellY,
    }
    self.spatialCatalogFiltered = true
    if not self.catalogLoading then
        self:smbFinishCatalog()
    end
end

function SMB_MANAGER_MAP_VIEWER:smbSetAllVisible(active)
    local owners = {}
    for _, record in ipairs(self.records) do
        owners[record.modID] = true
    end
    for modID, _ in pairs(owners) do
        self.stagedOwners[modID] = active == true
    end
    getSoundManager():playUISound("UIToggleTickBox")
    self:smbRefreshOverlays()
end

function SMB_MANAGER_MAP_VIEWER:smbSelectOriginalVisible()
    local owners = {}
    local changed = false
    for _, record in ipairs(self.records) do
        owners[record.modID] = true
    end
    for modID, _ in pairs(owners) do
        local originalActive = self.originalOwners[modID] == true
        if self.stagedOwners[modID] ~= originalActive then
            self.stagedOwners[modID] = originalActive
            changed = true
        end
    end
    if changed then
        getSoundManager():playUISound("UIToggleTickBox")
        self:smbRefreshOverlays()
    end
end

function SMB_MANAGER_MAP_VIEWER:smbUpdateButtons()
    if self.catalogLoading then
        if self.applyButton then
            self.applyButton:setEnable(false)
        end
        if self.selectAllButton then
            self.selectAllButton:setEnable(false)
        end
        if self.selectActiveButton then
            self.selectActiveButton:setEnable(false)
        end
        if self.clearAllButton then
            self.clearAllButton:setEnable(false)
        end
        return
    end
    if self.applyButton then
        self.applyButton:setEnable(self:smbHasChanges() and self.previewPlan and self.previewPlan.ok)
    end
    local owners = {}
    local canSelectAll = false
    local canClearAll = false
    local canSelectOriginal = false
    for _, record in ipairs(self.records) do
        owners[record.modID] = true
    end
    for modID, _ in pairs(owners) do
        local stagedActive = self.stagedOwners[modID] == true
        canSelectAll = canSelectAll or not stagedActive
        canClearAll = canClearAll or stagedActive
        canSelectOriginal = canSelectOriginal or stagedActive ~= (self.originalOwners[modID] == true)
    end
    if self.selectAllButton then
        self.selectAllButton:setEnable(canSelectAll)
    end
    if self.selectActiveButton then
        self.selectActiveButton:setEnable(canSelectOriginal)
    end
    if self.clearAllButton then
        self.clearAllButton:setEnable(canClearAll)
    end
end

function SMB_MANAGER_MAP_VIEWER:smbRefreshOverlays()
    local cellIndex = {}
    local plan = smbMapBuildActivationPlan(self)
    local effectiveOwners = plan.desired or {}
    self.previewPlan = plan
    for _, record in ipairs(self.records) do
        record.explicitActive = self.stagedOwners[record.modID] == true
        record.stagedActive = effectiveOwners[record.modID] == true
        record.implicitActive = record.stagedActive and not record.explicitActive
        record.overlapCellCount = 0
        if record.stagedActive then
            smbMapEnsureRecordFootprint(record)
            for _, cell in ipairs(record.cells) do
                local key = tostring(cell.x) .. ":" .. tostring(cell.y)
                local entry = cellIndex[key]
                if not entry then
                    entry = { x = cell.x, y = cell.y, records = {} }
                    cellIndex[key] = entry
                end
                table.insert(entry.records, record)
            end
        end
    end
    for _, entry in pairs(cellIndex) do
        if #entry.records > 1 then
            for _, record in ipairs(entry.records) do
                record.overlapCellCount = record.overlapCellCount + 1
            end
        end
    end
    self.cellIndex = cellIndex
    if self.mapCanvas then
        self.mapCanvas:setCellIndex(cellIndex)
    end
    self:smbUpdateButtons()
end

function SMB_MANAGER_MAP_VIEWER:smbToggleRecord(record)
    if not record then
        return
    end
    if record.implicitActive then
        smbMapShowModal(self, getText("UI_SMB_Manager_MapViewer_RequiredAutomaticallyHelp"), false, nil)
        return
    end
    local nextActive = not self.stagedOwners[record.modID]
    self.stagedOwners[record.modID] = nextActive
    getSoundManager():playUISound("UIToggleTickBox")
    self:smbRefreshOverlays()
end

function SMB_MANAGER_MAP_VIEWER:onMapToggleJoypad(record)
    self:smbToggleRecord(record)
end

function SMB_MANAGER_MAP_VIEWER:createChildren()
    self.mapCanvas = SMB_MANAGER_MAP_CANVAS:new(0, 0, 1, 1)
    self.mapCanvas:initialise()
    self.mapCanvas:instantiate()
    self:addChild(self.mapCanvas)

    self.mapList = SMB_MANAGER_MAP_FOLDER_LIST:new(0, 0, 1, 1)
    self.mapList:initialise()
    self.mapList:instantiate()
    self.mapList.viewer = self
    self.mapList:setOnMouseDownFunction(self, SMB_MANAGER_MAP_VIEWER.onMapSelected)
    self.mapList:setOverrideAButtonFunction(self, SMB_MANAGER_MAP_VIEWER.onMapToggleJoypad)
    self:addChild(self.mapList)
    for _, record in ipairs(self.records) do
        self.mapList:addItem(record.mapFolder, record)
    end

    local backText = getText("UI_btn_back")
    self.backButton = ISButton:new(0, 0, smbMapButtonWidth(backText), SMB_MANAGER_MAP_BUTTON_HGT, backText, self, SMB_MANAGER_MAP_VIEWER.onButton)
    self.backButton.internal = "BACK"
    self.backButton:initialise()
    self.backButton:instantiate()
    self.backButton:enableCancelColor()
    self.backButton:setFont(UIFont.Small)
    self.backButton.smbNaturalWidth = self.backButton.width
    self.backButton:ignoreWidthChange()
    self.backButton:ignoreHeightChange()
    self:addChild(self.backButton)

    local selectAllText = getText("UI_SMB_Manager_MapViewer_SelectAll")
    self.selectAllButton = ISButton:new(0, 0, smbMapCompactButtonWidth(selectAllText), SMB_MANAGER_MAP_BUTTON_HGT, selectAllText, self, SMB_MANAGER_MAP_VIEWER.onButton)
    self.selectAllButton.internal = "SELECT_ALL"
    self.selectAllButton:initialise()
    self.selectAllButton:instantiate()
    self.selectAllButton:setFont(UIFont.Small)
    self.selectAllButton.smbNaturalWidth = self.selectAllButton.width
    self.selectAllButton:ignoreWidthChange()
    self.selectAllButton:ignoreHeightChange()
    self:addChild(self.selectAllButton)

    local selectActiveText = getText("UI_SMB_Manager_MapViewer_SelectActive")
    self.selectActiveButton = ISButton:new(0, 0, smbMapCompactButtonWidth(selectActiveText), SMB_MANAGER_MAP_BUTTON_HGT, selectActiveText, self, SMB_MANAGER_MAP_VIEWER.onButton)
    self.selectActiveButton.internal = "SELECT_ACTIVE"
    self.selectActiveButton:initialise()
    self.selectActiveButton:instantiate()
    self.selectActiveButton:setFont(UIFont.Small)
    self.selectActiveButton.smbNaturalWidth = self.selectActiveButton.width
    self.selectActiveButton:ignoreWidthChange()
    self.selectActiveButton:ignoreHeightChange()
    self:addChild(self.selectActiveButton)

    local clearAllText = getText("UI_SMB_Manager_MapViewer_ClearAll")
    self.clearAllButton = ISButton:new(0, 0, smbMapCompactButtonWidth(clearAllText), SMB_MANAGER_MAP_BUTTON_HGT, clearAllText, self, SMB_MANAGER_MAP_VIEWER.onButton)
    self.clearAllButton.internal = "CLEAR_ALL"
    self.clearAllButton:initialise()
    self.clearAllButton:instantiate()
    self.clearAllButton:setFont(UIFont.Small)
    self.clearAllButton.smbNaturalWidth = self.clearAllButton.width
    self.clearAllButton:ignoreWidthChange()
    self.clearAllButton:ignoreHeightChange()
    self:addChild(self.clearAllButton)

    local applyText = getText("UI_SMB_Manager_MapViewer_ApplySelection")
    self.applyButton = ISButton:new(0, 0, smbMapButtonWidth(applyText), SMB_MANAGER_MAP_BUTTON_HGT, applyText, self, SMB_MANAGER_MAP_VIEWER.onButton)
    self.applyButton.internal = "APPLY"
    self.applyButton:initialise()
    self.applyButton:instantiate()
    self.applyButton:enableAcceptColor()
    self.applyButton:setFont(UIFont.Small)
    self.applyButton.smbNaturalWidth = self.applyButton.width
    self.applyButton:ignoreWidthChange()
    self.applyButton:ignoreHeightChange()
    self:addChild(self.applyButton)
    self:clearJoypadButtonsList()
    self:insertNewLineOfButtons(self.mapList)
    self:insertNewLineOfButtons(self.selectAllButton, self.selectActiveButton, self.clearAllButton)
    self:insertNewLineOfButtons(self.backButton, self.applyButton)
    self.joypadIndexY = 1
    self.joypadIndex = 1
    self.joypadButtons = self.joypadButtonsY[1]

    self:recalcLayout()
    if self.catalogLoading then
        self:smbUpdateButtons()
    else
        self:smbRefreshOverlays()
    end
    if #self.mapList.items > 0 then
        self.mapList.selected = 1
        self:onMapSelected(self.mapList.items[1].item)
    end
end

function SMB_MANAGER_MAP_VIEWER:recalcLayout()
    local screenWidth = getCore():getScreenWidth()
    local screenHeight = getCore():getScreenHeight()
    if self.width ~= screenWidth then
        self:setWidth(screenWidth)
    end
    if self.height ~= screenHeight then
        self:setHeight(screenHeight)
    end

    local naturalBulkWidths = {
        self.selectAllButton.smbNaturalWidth or self.selectAllButton.width,
        self.selectActiveButton.smbNaturalWidth or self.selectActiveButton.width,
        self.clearAllButton.smbNaturalWidth or self.clearAllButton.width
    }
    local layout = SMBManager.Layout.smbMap(self.width, self.height,
        SMB_MANAGER_MAP_UI_BORDER_SPACING, SMB_MANAGER_MAP_FONT_HGT_LARGE,
        SMB_MANAGER_MAP_FONT_HGT_MEDIUM, SMB_MANAGER_MAP_FONT_HGT_SMALL,
        SMB_MANAGER_MAP_BUTTON_HGT, self.mapList.itemheight,
        naturalBulkWidths, SMB_MANAGER_MAP_UI_BORDER_SPACING)
    local sectionTop = layout.sectionTop
    local bulkTop = layout.bulkTop
    local childTop = layout.childTop
    local footerTop = layout.footerTop
    local instructionTop = layout.instructionTop
    local contentBottom = layout.contentBottom
    local rightWidth = layout.rightWidth
    local mapWidth = layout.mapWidth
    local contentHeight = layout.contentHeight
    local rightX = layout.rightX

    self.sectionTop = sectionTop
    self.bulkTop = bulkTop
    self.rightX = rightX
    self.rightWidth = rightWidth
    self.mapCanvas:setX(SMB_MANAGER_MAP_UI_BORDER_SPACING)
    self.mapCanvas:setY(childTop)
    self.mapCanvas:setWidth(mapWidth)
    self.mapCanvas:setHeight(contentHeight)

    local listHeight = layout.listHeight
    self.mapList:setX(rightX)
    self.mapList:setY(childTop)
    self.mapList:setWidth(rightWidth)
    self.mapList:setHeight(listHeight)
    self.mapList:setScrollHeight(#self.mapList.items * self.mapList.itemheight)
    if self.mapList.vscroll then
        self.mapList.vscroll:setX(rightWidth - self.mapList.vscroll:getWidth())
        self.mapList.vscroll:setHeight(listHeight)
    end

    self.detailsX = rightX
    self.detailsY = childTop + listHeight + SMB_MANAGER_MAP_UI_BORDER_SPACING
    self.detailsWidth = rightWidth
    self.detailsHeight = math.max(1, contentBottom - self.detailsY)
    self.footerTop = footerTop
    self.instructionTop = instructionTop
    self.showInstruction = layout.showInstruction
    local footerButtonWidth = math.max(1, math.floor((self.width
        - SMB_MANAGER_MAP_UI_BORDER_SPACING * 3) / 2))
    self.backButton:setWidth(math.min(self.backButton.smbNaturalWidth,
        footerButtonWidth))
    self.applyButton:setWidth(math.min(self.applyButton.smbNaturalWidth,
        footerButtonWidth))
    self.backButton:setX(SMB_MANAGER_MAP_UI_BORDER_SPACING)
    self.backButton:setY(footerTop)
    self.applyButton:setX(self.width - SMB_MANAGER_MAP_UI_BORDER_SPACING - self.applyButton.width)
    self.applyButton:setY(footerTop)
    local bulkButtons = {self.selectAllButton, self.selectActiveButton, self.clearAllButton}
    for _, button in ipairs(bulkButtons) do
        button:setVisible(layout.showBulk)
    end
    for rowIndex, row in ipairs(layout.bulkRows or {}) do
        local rowX = layout.bulkX
            + math.max(0, math.floor((layout.bulkWidth - row.width) / 2))
        local rowY = bulkTop + (rowIndex - 1) * (SMB_MANAGER_MAP_BUTTON_HGT + layout.bulkGap)
        for _, item in ipairs(row.items) do
            local button = bulkButtons[item.index]
            button:setWidth(item.width)
            button:setX(rowX)
            button:setY(rowY)
            rowX = rowX + item.width + layout.bulkGap
        end
    end
end

function SMB_MANAGER_MAP_VIEWER:prerender()
    self:smbAdvanceCatalog()
    local screenWidth = getCore():getScreenWidth()
    local screenHeight = getCore():getScreenHeight()
    if self.width ~= screenWidth or self.height ~= screenHeight then
        self:recalcLayout()
    end

    self:drawRect(0, 0, self.width, self.height, 0.92, 0, 0, 0)
    ISPanelJoypad.prerender(self)
    self:drawTextCentre(getText("UI_SMB_Manager_MapsButton"), self.width / 2, SMB_MANAGER_MAP_UI_BORDER_SPACING, 1, 1, 1, 1, UIFont.Large)
    local kentuckyText = smbMapText("UI_SMB_Manager_MapViewer_Kentucky", "Kentucky")
    self:drawText(kentuckyText, SMB_MANAGER_MAP_UI_BORDER_SPACING, self.sectionTop, 1, 1, 1, 1, UIFont.Medium)
    local legendText = getText("UI_SMB_Manager_MapViewer_Legend")
    local kentuckyWidth = getTextManager():MeasureStringX(UIFont.Medium, kentuckyText)
    local legendAvailable = self.mapCanvas.width - kentuckyWidth - SMB_MANAGER_MAP_UI_BORDER_SPACING * 3
    if legendAvailable >= 60 then
        self:drawText(
            smbMapFitText(legendText, UIFont.Small, legendAvailable),
            SMB_MANAGER_MAP_UI_BORDER_SPACING * 2 + kentuckyWidth,
            self.sectionTop + math.max(0, math.floor((SMB_MANAGER_MAP_FONT_HGT_MEDIUM - SMB_MANAGER_MAP_FONT_HGT_SMALL) / 2)),
            0.75, 0.75, 0.75, 1,
            UIFont.Small
        )
    end

    local selectedCount = 0
    for _, record in ipairs(self.records) do
        if record.stagedActive then
            selectedCount = selectedCount + 1
        end
    end
    local listTitle
    if self.catalogLoading and self.catalogJob then
        listTitle = getText(
            "UI_SMB_Manager_MapViewer_CatalogLoading",
            math.min(self.catalogJob.rowIndex - 1, #self.catalogJob.rows),
            #self.catalogJob.rows
        )
    else
        listTitle = getText("UI_SMB_Manager_MapViewer_SelectedCount", selectedCount, #self.records)
    end
    self:drawText(smbMapFitText(listTitle, UIFont.Medium, self.rightWidth), self.rightX, self.sectionTop, 1, 1, 1, 1, UIFont.Medium)
    local detailsWidth = math.max(1, self.detailsWidth)
    local detailsHeight = math.max(1, self.detailsHeight)
    self:drawRect(self.detailsX, self.detailsY, detailsWidth, detailsHeight, 0.3, 0, 0, 0)
    self:drawRectBorder(self.detailsX, self.detailsY, detailsWidth, detailsHeight, 0.35, 1, 1, 1)
    if detailsWidth > 2 and detailsHeight > 2 then
        self:setStencilRect(self.detailsX + 1, self.detailsY + 1, detailsWidth - 2, detailsHeight - 2)
        self:renderDetails()
        self:clearStencilRect()
    end

    if self.showInstruction then
        local instruction = smbMapText(
            "UI_SMB_Manager_MapViewer_Instructions",
            "Select a row to preview it. Use the checkbox or Space to enable it."
        )
        instruction = smbMapFitText(instruction, UIFont.Small,
            self.width - SMB_MANAGER_MAP_UI_BORDER_SPACING * 2)
        self:drawTextCentre(instruction, self.width / 2,
            self.instructionTop, 0.75, 0.75, 0.75, 1, UIFont.Small)
    end
end

function SMB_MANAGER_MAP_VIEWER:render()
    ISPanelJoypad.render(self)
    if not self.catalogLoading or not self.catalogJob then
        return
    end
    local total = math.max(1, #self.catalogJob.rows)
    local completed = math.min(self.catalogJob.rowIndex - 1, total)
    local dots = string.rep(".", math.floor(getTimestampMs() / 350) % 4)
    local loadingText = getText("UI_SMB_Manager_MapViewer_CatalogLoading", completed, total) .. dots
    local loadingY = self.mapList.y + math.floor((self.mapList.height - SMB_MANAGER_MAP_FONT_HGT_MEDIUM) / 2) - SMB_MANAGER_MAP_BUTTON_HGT
    self:drawTextCentre(loadingText, self.rightX + self.rightWidth / 2, loadingY, 1, 1, 1, 1, UIFont.Medium)
    local progressWidth = math.min(math.max(1, self.rightWidth - 12),
        math.max(40, math.floor(self.rightWidth * 0.62)))
    local progressX = self.rightX + math.floor((self.rightWidth - progressWidth) / 2)
    local progressY = loadingY + SMB_MANAGER_MAP_FONT_HGT_MEDIUM + SMB_MANAGER_MAP_UI_BORDER_SPACING
    local fillWidth = math.max(0, math.min(progressWidth,
        math.floor(progressWidth * completed / total)))
    self:drawRect(progressX, progressY, progressWidth, 6, 0.8, 0.05, 0.05, 0.05)
    self:drawRect(progressX, progressY, fillWidth, 6, 0.9, 0.35, 0.55, 0.35)
    self:drawRectBorder(progressX, progressY, progressWidth, 6, 0.7, 1, 1, 1)
end

local function smbMapDrawDetailLine(viewer, text, x, y, red, green, blue, font, width)
    local lineFont = font or UIFont.Small
    local lineHeight = getTextManager():getFontHeight(lineFont) + 5
    if y + lineHeight > viewer.detailsY + viewer.detailsHeight - SMB_MANAGER_MAP_UI_BORDER_SPACING then
        return y, false
    end
    viewer:drawText(smbMapFitText(text, lineFont, width), x, y, red, green, blue, 1, lineFont)
    return y + lineHeight, true
end

local function smbMapGetOverlapNames(viewer, record)
    local names = {}
    local seen = {}
    for key, _ in pairs(record and record.cellSet or {}) do
        local entry = viewer.cellIndex and viewer.cellIndex[key] or nil
        for _, other in ipairs(entry and entry.records or {}) do
            if other ~= record and not seen[other.key] then
                seen[other.key] = true
                names[#names + 1] = other.mapFolder .. " | " .. other.modName
            end
        end
    end
    table.sort(names)
    return names
end

function SMB_MANAGER_MAP_VIEWER:renderDetails()
    local x = self.detailsX + SMB_MANAGER_MAP_UI_BORDER_SPACING
    local y = self.detailsY + SMB_MANAGER_MAP_UI_BORDER_SPACING
    local record = self.selectedRecord
    local detailTextWidth = self.detailsWidth - SMB_MANAGER_MAP_UI_BORDER_SPACING * 2
    if not record then
        smbMapDrawDetailLine(self, smbMapText("UI_SMB_Manager_MapViewer_NoSelection", "Select a map to inspect."), x, y, 0.8, 0.8, 0.8, UIFont.Small, detailTextWidth)
        return
    end

    y = smbMapDrawDetailLine(self, record.mapFolder, x, y, 1, 1, 1, UIFont.Medium, detailTextWidth)
    y = y + math.floor(SMB_MANAGER_MAP_UI_BORDER_SPACING / 2)
    y = smbMapDrawDetailLine(self, smbMapText("UI_SMB_Manager_MapViewer_Owner", "Mod") .. ": " .. record.modName, x, y, 0.8, 0.8, 0.8, UIFont.Small, detailTextWidth)

    local activeState = record.stagedActive and
        smbMapText("UI_SMB_Manager_MapViewer_SelectedForLoad", "selected for loading") or
        smbMapText("UI_SMB_Manager_MapViewer_NotSelectedForLoad", "not selected")
    if record.implicitActive then
        activeState = getText("UI_SMB_Manager_MapViewer_RequiredAutomatically")
    end
    y = smbMapDrawDetailLine(self, smbMapText("UI_SMB_Manager_MapViewer_State", "State") .. ": " .. activeState, x, y, 0.75, 0.75, 0.75, UIFont.Small, detailTextWidth)

    local overlapCount = record.overlapCellCount or 0
    if not record.stagedActive and record.cellSet then
        overlapCount = 0
        for key, _ in pairs(record.cellSet) do
            if self.cellIndex and self.cellIndex[key] then
                overlapCount = overlapCount + 1
            end
        end
    end
    if overlapCount > 0 then
        y = smbMapDrawDetailLine(self, getText("UI_SMB_Manager_MapViewer_OverlapCount", overlapCount), x, y, 1.0, 0.35, 0.2, UIFont.Small, detailTextWidth)
        local overlapNames = smbMapGetOverlapNames(self, record)
        for index, overlapName in ipairs(overlapNames) do
            if index > 2 then
                break
            end
            y = smbMapDrawDetailLine(self, "! " .. overlapName, x, y, 1.0, 0.55, 0.3, UIFont.Small, detailTextWidth)
        end
        y = smbMapDrawDetailLine(self, getText("UI_SMB_Manager_MapViewer_OverlapUnknown"), x, y, 0.85, 0.75, 0.55, UIFont.Small, detailTextWidth)
    end

    y = y + math.floor(SMB_MANAGER_MAP_UI_BORDER_SPACING / 2)
    y = smbMapDrawDetailLine(self, "Mod ID: " .. record.modID, x, y, 0.8, 0.8, 0.8, UIFont.Small, detailTextWidth)

    if record.hasFootprint then
        local bounds = tostring(record.cellCount) .. " | X " .. tostring(record.minX) .. "-" .. tostring(record.maxX) .. " | Y " .. tostring(record.minY) .. "-" .. tostring(record.maxY)
        y = smbMapDrawDetailLine(self, smbMapText("UI_SMB_Manager_MapViewer_Cells", "Cells") .. ": " .. bounds, x, y, 0.9, 0.9, 0.9, UIFont.Small, detailTextWidth)
    elseif not record.scanAvailable then
        y = smbMapDrawDetailLine(self, getText("UI_SMB_Manager_MapViewer_ScanUnavailable"), x, y, 1.0, 0.45, 0.25, UIFont.Small, detailTextWidth)
    else
        y = smbMapDrawDetailLine(self, smbMapText("UI_SMB_Manager_MapViewer_NoFootprint", "No detectable world_*.lotpack footprint."), x, y, 1.0, 0.65, 0.2, UIFont.Small, detailTextWidth)
    end

    local worldMapState = record.hasWorldMap and
        smbMapText("UI_SMB_Manager_MapViewer_Available", "available") or
        smbMapText("UI_SMB_Manager_MapViewer_NotFound", "not found")
    y = smbMapDrawDetailLine(self, "worldmap.xml: " .. worldMapState, x, y, 0.75, 0.75, 0.75, UIFont.Small, detailTextWidth)

    local ownerFolderCount = 0
    for _, otherRecord in ipairs(self.records) do
        if otherRecord.modID == record.modID then
            ownerFolderCount = ownerFolderCount + 1
        end
    end
    if ownerFolderCount > 1 then
        y = smbMapDrawDetailLine(self, getText("UI_SMB_Manager_MapViewer_OwnerGroup", ownerFolderCount), x, y, 0.9, 0.75, 0.25, UIFont.Small, detailTextWidth)
    end

    y = y + math.floor(SMB_MANAGER_MAP_UI_BORDER_SPACING / 2)
    smbMapDrawDetailLine(self, smbMapText("UI_SMB_Manager_MapViewer_Staged", "Changes remain staged until Apply selection."), x, y, 0.65, 0.65, 0.65, UIFont.Small, detailTextWidth)
end

function SMB_MANAGER_MAP_VIEWER:onMapSelected(record, preserveCanvasPosition)
    smbMapEnsureRecordFootprint(record)
    self.selectedRecord = record
    if self.mapCanvas then
        self.mapCanvas:setSelectedRecord(record)
        if not preserveCanvasPosition then
            self.mapCanvas:focusRecord(record)
        end
    end
    self:smbUpdateButtons()
end

function SMB_MANAGER_MAP_VIEWER:smbSelectRecordFromCanvas(record)
    if not record or not self.mapList then
        return
    end
    for index, item in ipairs(self.mapList.items) do
        if item.item and item.item.key == record.key then
            self.mapList.selected = index
            self.mapList:ensureVisible(index)
            self:onMapSelected(record, true)
            return
        end
    end
end

function SMB_MANAGER_MAP_VIEWER:selectRelative(delta)
    if #self.mapList.items == 0 then
        return
    end
    local selected = self.mapList.selected
    if selected < 1 then
        selected = 1
    else
        selected = math.max(1, math.min(#self.mapList.items, selected + delta))
    end
    self.mapList.selected = selected
    self.mapList:ensureVisible(selected)
    self:onMapSelected(self.mapList.items[selected].item)
end

function SMB_MANAGER_MAP_VIEWER:onButton(button)
    if button.internal == "BACK" then
        self:close()
        return
    end
    if button.internal == "SELECT_ALL" then
        self:smbSetAllVisible(true)
        return
    end
    if button.internal == "SELECT_ACTIVE" then
        self:smbSelectOriginalVisible()
        return
    end
    if button.internal == "CLEAR_ALL" then
        self:smbSetAllVisible(false)
        return
    end
    if button.internal == "APPLY" then
        self:smbRequestApply()
    end
end

function SMB_MANAGER_MAP_VIEWER:closeImmediate()
    self:setCapture(false)
    self:setVisible(false)
    self:removeFromUIManager()
    if SMBManager.mapViewer == self then
        SMBManager.mapViewer = nil
    end
    if self.selector then
        self.selector:setVisible(true, self.returnJoyfocus)
    end
end

function SMB_MANAGER_MAP_VIEWER:close()
    if self:smbHasChanges() then
        smbMapShowModal(self, getText("UI_SMB_Manager_MapViewer_DiscardConfirm"), true, SMBManager.smbMapsConfirmDiscard)
        return
    end
    self:closeImmediate()
end

function SMB_MANAGER_MAP_VIEWER:smbRequestApply()
    if not self:smbHasChanges() then
        return
    end
    local plan = smbMapBuildActivationPlan(self)
    if not plan.ok then
        smbMapShowModal(self, smbMapProblemText(self, plan), false, nil)
        return
    end
    local message = getText("UI_SMB_Manager_MapViewer_ApplyConfirm", plan.added, plan.removed)
    local model = self.selector and self.selector.model or nil
    if #plan.addedIds > 0 then
        message = message .. "\n" .. getText("UI_SMB_Manager_MapViewer_WillEnable", smbMapAffectedNames(model, plan.addedIds))
    end
    if #plan.removedIds > 0 then
        message = message .. "\n" .. getText("UI_SMB_Manager_MapViewer_WillDisable", smbMapAffectedNames(model, plan.removedIds))
    end
    smbMapShowModal(self, message, true, SMBManager.smbMapsConfirmApply)
end

function SMB_MANAGER_MAP_VIEWER:smbApplyStaged()
    local plan = smbMapBuildActivationPlan(self)
    if not plan.ok then
        smbMapShowModal(self, smbMapProblemText(self, plan), false, nil)
        return
    end

    local model = self.selector.model
    local activeMods = model:getActiveMods()
    local previousMods = smbMapCopyJavaList(activeMods:getMods())
    local previousMaps = smbMapCopyJavaList(activeMods:getMapOrder())
    local succeeded = pcall(smbMapApplyTransaction, self, plan)
    if not succeeded then
        local restoreOk, restored = pcall(smbMapRestoreActiveState, model, previousMods, previousMaps)
        local message = restoreOk and restored and
            getText("UI_SMB_Manager_MapViewer_ApplyFailed") or
            getText("UI_SMB_Manager_MapViewer_RestoreFailed")
        smbMapShowModal(self, message, false, nil)
        return
    end

    self:closeImmediate()
    local notice = SMBManager.smbNoticeWindow(getText("UI_SMB_Manager_MapViewer_MainAcceptRequired"))
    notice:setCapture(true)
    notice:bringToTop()
end

function SMBManager.smbMapsConfirmApply(viewer, button)
    if button.internal == "YES" then
        viewer:smbApplyStaged()
    end
end

function SMBManager.smbMapsConfirmDiscard(viewer, button)
    if button.internal == "YES" then
        viewer:closeImmediate()
    end
end

function SMB_MANAGER_MAP_VIEWER:isKeyConsumed(key)
    return key == Keyboard.KEY_ESCAPE or key == Keyboard.KEY_UP or key == Keyboard.KEY_DOWN or key == Keyboard.KEY_SPACE
end

function SMB_MANAGER_MAP_VIEWER:onKeyRelease(key)
    if key == Keyboard.KEY_ESCAPE then
        self:close()
        return
    end
    if key == Keyboard.KEY_UP then
        self:selectRelative(-1)
        return
    end
    if key == Keyboard.KEY_DOWN then
        self:selectRelative(1)
        return
    end
    if key == Keyboard.KEY_SPACE then
        self:smbToggleRecord(self.selectedRecord)
        return
    end
end

function SMB_MANAGER_MAP_VIEWER:onGainJoypadFocus(joypadData)
    ISPanelJoypad.onGainJoypadFocus(self, joypadData)
    self:setJoypadFocus(self.mapList, joypadData)
    self:setISButtonForB(self.backButton)
end

function SMB_MANAGER_MAP_VIEWER:onLoseJoypadFocus(joypadData)
    self:clearISButtons()
    ISPanelJoypad.onLoseJoypadFocus(self, joypadData)
end

function SMB_MANAGER_MAP_VIEWER:onJoypadDown(button, joypadData)
    if button == Joypad.BButton then
        self:close()
        return
    end
    if button == Joypad.LBumper then
        if self.mapCanvas and self.mapCanvas.ready then
            self.mapCanvas.mapAPI:zoomAt(self.mapCanvas.width / 2, self.mapCanvas.height / 2, 1)
        end
        return
    end
    if button == Joypad.RBumper then
        if self.mapCanvas and self.mapCanvas.ready then
            self.mapCanvas.mapAPI:zoomAt(self.mapCanvas.width / 2, self.mapCanvas.height / 2, -1)
        end
        return
    end
    ISPanelJoypad.onJoypadDown(self, button, joypadData)
end

function SMB_MANAGER_MAP_VIEWER:onJoypadDirUp(joypadData)
    self:selectRelative(-1)
end

function SMB_MANAGER_MAP_VIEWER:onJoypadDirDown(joypadData)
    self:selectRelative(1)
end

function SMB_MANAGER_MAP_VIEWER:new(x, y, width, height, selector, records, catalogAvailable, catalogJob)
    local o = ISPanelJoypad.new(self, x, y, width, height)
    o.background = true
    o.backgroundColor = { r = 0, g = 0, b = 0, a = 0.92 }
    o.borderColor = { r = 1, g = 1, b = 1, a = 0.2 }
    o.selector = selector
    o.returnJoyfocus = selector and selector.joyfocus or nil
    o.records = {}
    o.allRecords = records or {}
    o.spatialCatalogFiltered = false
    o.catalogAvailable = catalogAvailable
    o.catalogJob = catalogJob
    o.catalogLoading = catalogJob and not catalogJob.complete or false
    o.catalogBounds = nil
    o.selectedRecord = nil
    o.originalOwners = {}
    o.stagedOwners = {}
    o.cellIndex = {}
    for _, record in ipairs(o.allRecords) do
        o.originalOwners[record.modID] = record.ownerActive == true
        o.stagedOwners[record.modID] = record.ownerActive == true
        record.stagedActive = record.ownerActive == true
        record.overlapCellCount = 0
    end
    o:setWantKeyEvents(true)
    return o
end

function SMBManager.smbMapsOpen(selector)
    selector = selector or (ModSelector and ModSelector.instance)
    if not selector then
        return nil
    end
    if SMBManager.mapViewer and SMBManager.mapViewer:getIsVisible() then
        return SMBManager.mapViewer
    end

    local catalogJob = smbMapCreateCatalogJob(selector)
    local catalogRecords = {}
    local viewer = SMB_MANAGER_MAP_VIEWER:new(
        0,
        0,
        getCore():getScreenWidth(),
        getCore():getScreenHeight(),
        selector,
        catalogRecords,
        catalogJob.available,
        catalogJob
    )
    viewer:initialise()
    viewer:instantiate()
    selector:setVisible(false)
    viewer:setCapture(true)
    viewer:addToUIManager()
    viewer:setAlwaysOnTop(true)
    SMBManager.mapViewer = viewer

    if viewer.returnJoyfocus then
        viewer.returnJoyfocus.focus = viewer
        updateJoypadFocus(viewer.returnJoyfocus)
    end
    return viewer
end
