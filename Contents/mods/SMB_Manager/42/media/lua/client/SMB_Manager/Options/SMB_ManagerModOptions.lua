--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

if type(isServer) == "function" and isServer() then return end
require "SMB_Manager/SMB_ManagerStorage"
require "ISUI/ISPanelJoypad"
require "ISUI/ISScrollingListBox"
require "OptionScreens/MainOptions"

SMBManager = SMBManager or {} -- Shared client namespace for the ModSelector extension.

local SMB_MANAGER_MODOPT_LIST_WIDTH = 260 -- Preferred width of the mod list column.
local SMB_MANAGER_MODOPT_SPACING = 12 -- Gap used around and between the two viewports.
local SMB_MANAGER_MODOPT_TOP = 10 -- Top inset kept clear below the tab strip.
local SMB_MANAGER_MODOPT_BOTTOM = 12 -- Bottom inset that keeps the options footer unobstructed.
local SMB_MANAGER_MODOPT_INNER = 8 -- Inner padding inside the option viewport.
local SMB_MANAGER_MODOPT_STATE_FILE = "SMB_Manager_ModOptions.ini" -- Remembers the selected mod.
local SMB_MANAGER_MODOPT_SCROLLBAR = 17 -- Vanilla vertical scrollbar reservation.
local SMB_MANAGER_MODOPT_MIN_WIDTH = 180 -- Minimum useful width for an interactive control.
local SMB_MANAGER_MODOPT_MIN_CONTENT = 360 -- Preferred minimum width of the option viewport.
local SMB_MANAGER_MODOPT_CONTROL_GAP = 14 -- Gap between a label and its control.
local SMB_MANAGER_MODOPT_ROW_GAP = 10 -- Vertical rhythm between option rows.
local SMB_MANAGER_MODOPT_ROW_TOLERANCE = 6 -- Distance under which controls share a row.
local SMB_MANAGER_MODOPT_GEOMETRY_TOLERANCE = 1 -- Pixel tolerance for native geometry checks.
local SMB_MANAGER_MODOPT_CUSTOM_COLUMN_SPREAD = 32 -- Minimum horizontal spread for a custom column row.
local SMB_MANAGER_MODOPT_SELECTED = nil -- Name of the mod currently selected.

local function smbModOptionsLoadSelection()
    local reader = SMBManagerStorage.smbReader(SMB_MANAGER_MODOPT_STATE_FILE)
    if not reader then
        return
    end
    local line = reader:readLine()
    while line do
        local name = string.match(line, "^selected=(.+)$")
        if name then
            SMB_MANAGER_MODOPT_SELECTED = name
        end
        line = reader:readLine()
    end
    reader:close()
end

local function smbModOptionsSaveSelection()
    local writer = SMBManagerStorage.smbWriter(SMB_MANAGER_MODOPT_STATE_FILE)
    if not writer then
        return
    end
    writer:write("selected=" .. tostring(SMB_MANAGER_MODOPT_SELECTED or "") .. "\r\n")
    writer:close()
end

local function smbModOptionsCopyArray(source)
    local copy = {}
    for index, value in ipairs(source or {}) do
        copy[index] = value
    end
    return copy
end

local function smbModOptionsSetAnchors(element, top, bottom, left, right)
    element:setAnchorTop(top == true)
    element:setAnchorBottom(bottom == true)
    element:setAnchorLeft(left == true)
    element:setAnchorRight(right == true)
end

local function smbModOptionsCaptureElement(element, stateByElement)
    local state = {
        element = element,
        x = element:getX(),
        y = element:getY(),
        width = element:getWidth(),
        height = element:getHeight(),
        anchorTop = element.anchorTop,
        anchorBottom = element.anchorBottom,
        anchorLeft = element.anchorLeft,
        anchorRight = element.anchorRight,
        visible = element:getIsVisible(),
        hasOriginalX = element.originalX ~= nil,
        originalX = element.originalX,
        onclick = element.onclick,
        children = {}
    }
    stateByElement[element] = state
    for _, child in ipairs(element.childrenInOrder or {}) do
        state.children[#state.children + 1] =
            smbModOptionsCaptureElement(child, stateByElement)
    end
    return state
end

local function smbModOptionsResolvedAxis(position, size, anchorNear,
        anchorFar, delta)
    local resolvedPosition = position
    local resolvedSize = size
    if anchorFar and not anchorNear then
        resolvedPosition = resolvedPosition + delta
    elseif anchorFar and anchorNear then
        resolvedSize = math.max(1, resolvedSize + delta)
    end
    return resolvedPosition, resolvedSize
end

local function smbModOptionsRestoreElement(state, parentDeltaWidth,
        parentDeltaHeight)
    local element = state.element
    local x, width = smbModOptionsResolvedAxis(state.x, state.width,
        state.anchorLeft, state.anchorRight, parentDeltaWidth)
    local y, height = smbModOptionsResolvedAxis(state.y, state.height,
        state.anchorTop, state.anchorBottom, parentDeltaHeight)
    element:setX(x)
    element:setY(y)
    element:setWidth(width)
    element:setHeight(height)
    smbModOptionsSetAnchors(element, state.anchorTop, state.anchorBottom,
        state.anchorLeft, state.anchorRight)
    if state.hasOriginalX then
        local originalX = state.originalX
        if state.anchorRight and not state.anchorLeft then
            originalX = originalX + parentDeltaWidth
        end
        element.originalX = originalX
    else
        element.originalX = nil
    end
    element.onclick = state.onclick
    for _, childState in ipairs(state.children) do
        smbModOptionsRestoreElement(childState,
            width - state.width, height - state.height)
    end
    if type(element.paginate) == "function" then
        element:paginate()
        element:setHeight(height)
    end
    element:setVisible(state.visible)
end

local function smbModOptionsCapturePanel(panel)
    local stateByElement = {}
    local roots = {}
    local childrenOrder = smbModOptionsCopyArray(panel.childrenInOrder)
    for _, child in ipairs(childrenOrder) do
        roots[#roots + 1] = smbModOptionsCaptureElement(child,
            stateByElement)
    end
    return {
        panelWidth = panel:getWidth(),
        panelHeight = panel:getHeight(),
        scrollHeight = panel:getScrollHeight(),
        yScroll = panel:getYScroll(),
        onMouseWheel = panel.onMouseWheel,
        ensureVisible = panel.ensureVisible,
        childrenOrder = childrenOrder,
        roots = roots,
        stateByElement = stateByElement,
        joypadButtons = panel.joypadButtons,
        joypadButtonsY = panel.joypadButtonsY,
        allJoypadButtons = panel.allJoypadButtons,
        joypadIndex = panel.joypadIndex,
        joypadIndexY = panel.joypadIndexY
    }
end

local function smbModOptionsRestorePanelElements(panel, snapshot)
    local deltaWidth = panel:getWidth() - snapshot.panelWidth
    local deltaHeight = panel:getHeight() - snapshot.panelHeight
    for _, state in ipairs(snapshot.roots) do
        smbModOptionsRestoreElement(state, deltaWidth, deltaHeight)
    end
end

local function smbModOptionsIsLabel(element)
    return element.Type == "ISLabel" and element.left ~= true
end

local function smbModOptionsIsSeparator(element)
    return element.Type == "HorizontalLine"
end

local function smbModOptionsIsTextBlock(element)
    return element.Type == "ISRichTextPanel"
        or (element.Type == "ISLabel" and element.left == true)
end

local function smbModOptionsResizeSliderChildren(element)
    for _, child in ipairs(element.childrenInOrder or {}) do
        if child.Type == "ISSliderPanel" or child.isSliderPanel then
            child:setWidth(math.max(1, element:getWidth() - child:getX()))
            smbModOptionsSetAnchors(child, true, false, true, false)
        end
    end
end

local function smbModOptionsFocusedEntry(element)
    if element.Type == "ISTextEntryBox" and element.isFocused
            and element:isFocused() then
        return true
    end
    for _, child in ipairs(element.childrenInOrder or {}) do
        if smbModOptionsFocusedEntry(child) then
            return true
        end
    end
    return false
end

function SMBManager.smbModOptionsByName(left, right)
    return string.lower(left.name) < string.lower(right.name)
end

function SMBManager.smbModOptionsByTop(left, right)
    return left.top < right.top
end

function SMBManager.smbModOptionsBuildRows(group)
    return SMBManager.Layout.smbRows(group.entries,
        SMB_MANAGER_MODOPT_ROW_TOLERANCE)
end

function SMBManager.smbModOptionsViewport(panel)
    return SMBManager.Layout.smbModOptionsViewport(panel:getWidth(),
        panel:getHeight(), SMB_MANAGER_MODOPT_LIST_WIDTH,
        SMB_MANAGER_MODOPT_SPACING, SMB_MANAGER_MODOPT_SCROLLBAR,
        SMB_MANAGER_MODOPT_MIN_CONTENT, SMB_MANAGER_MODOPT_TOP,
        SMB_MANAGER_MODOPT_BOTTOM)
end

local function smbModOptionsResolveName(text, position)
    local name = text and string.match(tostring(text), "^%s*(.-)%s*$") or ""
    if name ~= "" then
        return name
    end
    local source = PZAPI and PZAPI.ModOptions and PZAPI.ModOptions.Data
        and PZAPI.ModOptions.Data[position] or nil
    if source then
        local fallback = source.name
            and string.match(tostring(source.name), "^%s*(.-)%s*$") or ""
        if fallback ~= "" then
            return fallback
        end
        if source.modOptionsID and tostring(source.modOptionsID) ~= "" then
            return tostring(source.modOptionsID)
        end
    end
    return getText("UI_SMB_Manager_ModOptionsUnnamed")
end

local function smbModOptionsSafePercent(value)
    if type(value) ~= "string" or not string.find(value, "%", 1, true) then
        return value, false
    end
    local parts = {}
    local index = 1
    while index <= #value do
        local character = string.sub(value, index, index)
        if character == "%" then
            parts[#parts + 1] = "%%"
            if string.sub(value, index + 1, index + 1) == "%" then
                index = index + 2
            else
                index = index + 1
            end
        else
            parts[#parts + 1] = character
            index = index + 1
        end
    end
    return table.concat(parts), true
end

local function smbModOptionsProtectField(patches, owner, field, label)
    if type(owner) ~= "table" then
        return
    end
    local safe, changed = smbModOptionsSafePercent(owner[field])
    if changed then
        patches[#patches + 1] = {owner = owner, field = field,
            value = owner[field], label = label}
        owner[field] = safe
    end
end

function SMBManager.smbModOptionsProtectData()
    local patches = {}
    local data = PZAPI and PZAPI.ModOptions and PZAPI.ModOptions.Data or {}
    for _, options in ipairs(data) do
        local panel = tostring(options.modOptionsID or "unknown")
        smbModOptionsProtectField(patches, options, "name", panel .. ":name")
        for _, option in ipairs(options.data or {}) do
            local control = panel .. ":" .. tostring(option.id or option.type)
            smbModOptionsProtectField(patches, option, "name",
                control .. ":name")
            smbModOptionsProtectField(patches, option, "tooltip",
                control .. ":tooltip")
            for index, value in ipairs(option.values or {}) do
                smbModOptionsProtectField(patches, value, "name",
                    control .. ":value" .. tostring(index))
            end
        end
    end
    return patches
end

function SMBManager.smbModOptionsRestoreData(patches)
    for _, patch in ipairs(patches or {}) do
        patch.owner[patch.field] = patch.value
    end
end

function SMBManager.smbModOptionsCaptureLine(screen, y, text)
    local boundaries = screen.smbModOptionsBoundaries
    if boundaries then
        local position = #boundaries + 1
        boundaries[position] = {
            name = smbModOptionsResolveName(text, position),
            startIndex = #(screen.mainPanel.childrenInOrder or {}) + 1
        }
    end
    return SMBManager.smbModOptionsOriginalLine(screen, y, text)
end

local function smbModOptionsBuildGroups(panel, boundaries)
    local children = panel.childrenInOrder or {}
    local groups = {}
    for index, boundary in ipairs(boundaries) do
        local nextBoundary = boundaries[index + 1]
        local stop = nextBoundary and nextBoundary.startIndex - 1 or #children
        local entries = {}
        local top = nil
        for position = boundary.startIndex, stop do
            local element = children[position]
            if element then
                local y = element:getY()
                entries[#entries + 1] = {element = element, y = y}
                if not top or y < top then
                    top = y
                end
            end
        end
        if #entries > 0 then
            entries[1].header = true
            if entries[2] then
                entries[2].header = true
            end
            groups[#groups + 1] = {
                name = boundary.name,
                entries = entries,
                top = top or 0
            }
        end
    end
    table.sort(groups, SMBManager.smbModOptionsByName)
    return groups
end

function SMBManager.smbModOptionsInstall(screen, panel, boundaries)
    local groups = smbModOptionsBuildGroups(panel, boundaries)
    if #groups == 0 then
        return
    end
    panel.smbModOptionGroups = groups
    panel.smbModOptionsScreen = screen
    screen.smbModOptionsPanel = panel
end

function SMBManager.smbModOptionsAddPanel(screen)
    local boundaries = {}
    screen.smbModOptionsBoundaries = boundaries
    SMBManager.smbModOptionsOriginalLine = screen.addHorizontalLine
    screen.addHorizontalLine = SMBManager.smbModOptionsCaptureLine
    local protected = SMBManager.smbModOptionsProtectData()
    local accepted, failure = pcall(
        SMBManager.smbModOptionsOriginalAddPanel, screen)
    SMBManager.smbModOptionsRestoreData(protected)
    screen.addHorizontalLine = SMBManager.smbModOptionsOriginalLine
    screen.smbModOptionsBoundaries = nil
    if not accepted then
        screen.smbModOptionsBuildFailure = tostring(failure)
        print("SMB Manager: mod options rebuild aborted detail="
            .. tostring(failure) .. ".")
        return
    end
    local installed, problem = pcall(SMBManager.smbModOptionsInstall,
        screen, screen.mainPanel, boundaries)
    if not installed then
        print("SMB Manager: mod options metadata skipped detail="
            .. tostring(problem) .. ".")
    end
end

function SMBManager.smbModOptionsContentWheel(content, delta)
    content:setYScroll(content:getYScroll() - delta * 40)
    return true
end

function SMBManager.smbModOptionsPanelWheel(panel, delta)
    local content = panel.smbModOptionsContent
    if content then
        return SMBManager.smbModOptionsContentWheel(content, delta)
    end
    return true
end

local function smbModOptionsEnsureControlVisible(content, child)
    local y = child:getAbsoluteY() - content:getAbsoluteY()
        - content:getYScroll()
    local margin = 24
    if margin + child:getHeight() + margin > content:getHeight() then
        content:setYScroll(-y)
    elseif y - margin < -content:getYScroll() then
        content:setYScroll(-y + margin)
    elseif y + child:getHeight() + margin
            > -content:getYScroll() + content:getHeight() then
        content:setYScroll(-(y + child:getHeight() + margin
            - content:getHeight()))
    end
end

function SMBManager.smbModOptionsEnsureVisible(panel)
    local content = panel.smbModOptionsContent
    local list = panel.smbModOptionList
    local focused = panel.getJoypadFocus and panel:getJoypadFocus() or nil
    if not focused then
        return
    end
    if focused == list then
        list:ensureVisible(list.selected or 1)
        return
    end
    if content and content:isDescendant(focused) then
        smbModOptionsEnsureControlVisible(content, focused)
    end
end

function SMBManager.smbModOptionsColorPick(screen, button)
    local picker = button.colorPicker
    if not picker then
        return
    end
    local x = button:getAbsoluteX() - screen:getAbsoluteX()
    local y = button:getAbsoluteY() - screen:getAbsoluteY()
        + button:getHeight() + 1
    if y + picker:getHeight() > screen:getHeight() then
        y = y - button:getHeight() - picker:getHeight() - 1
    end
    x = math.max(0, math.min(x, screen:getWidth() - picker:getWidth()))
    y = math.max(0, math.min(y, screen:getHeight() - picker:getHeight()))
    picker:setX(x)
    picker:setY(y)
    picker.pickedFunc = MainOptions.pickedModColor
    picker.pickedTarget = button
    local color = button.backgroundColor
    picker:setInitialColor(ColorInfo.new(color.r, color.g, color.b, 1))
    screen:addChild(picker)
    picker:setCapture(true)
    picker:setVisible(true)
    picker:bringToTop()
    local joypadData = JoypadState.getMainMenuJoypad()
    if joypadData then
        joypadData.focus = picker
    end
end

local function smbModOptionsRefreshJoypad(panel)
    local snapshot = panel.smbModOptionsSnapshot
    local list = panel.smbModOptionList
    if not snapshot or not list then
        return
    end
    local focused = panel.getJoypadFocus and panel:getJoypadFocus() or nil
    local joypadData = panel.joyfocus
    local inserted = false
    panel:clearJoypadButtonsList()
    for _, sourceRow in ipairs(snapshot.joypadButtonsY or {}) do
        local row = {}
        for _, element in ipairs(sourceRow) do
            if element and element:getIsVisible() then
                row[#row + 1] = element
            end
        end
        if #row > 0 then
            if not inserted then
                table.insert(row, 1, list)
                inserted = true
            end
            panel:insertNewListOfButtons(row)
        end
    end
    if not inserted then
        panel:insertNewLineOfButtons(list)
    end
    if joypadData then
        if focused and focused:getIsVisible()
                and panel:setJoypadFocus(focused, joypadData) then
            return
        end
        panel:setJoypadFocus(list, joypadData)
    end
end

local function smbModOptionsMeasureGroup(group)
    local maximumLabel = 0
    local maximumControl = SMB_MANAGER_MODOPT_MIN_WIDTH
    for _, entry in ipairs(group.entries) do
        if not entry.header then
            local element = entry.element
            local state = entry.state
            if smbModOptionsIsLabel(element) then
                maximumLabel = math.max(maximumLabel, state.width)
            elseif not smbModOptionsIsSeparator(element)
                    and not smbModOptionsIsTextBlock(element) then
                maximumControl = math.max(maximumControl, state.width)
            end
        end
    end
    return maximumLabel, maximumControl
end

local function smbModOptionsEntryX(entry)
    if entry and entry.element then
        return entry.element:getX()
    end
    return 0
end

local function smbModOptionsEntryVisible(entry)
    return entry and entry.state and entry.state.visible ~= false
end

local function smbModOptionsEntryByX(left, right)
    local leftX = smbModOptionsEntryX(left)
    local rightX = smbModOptionsEntryX(right)
    if leftX == rightX then
        return tostring(left.element.Type or "")
            < tostring(right.element.Type or "")
    end
    return leftX < rightX
end

local function smbModOptionsRowParts(row)
    local labels = {}
    local controls = {}
    local blocks = {}
    for _, entry in ipairs(row.entries or {}) do
        if smbModOptionsEntryVisible(entry) then
            if smbModOptionsIsLabel(entry.element) then
                labels[#labels + 1] = entry
            elseif smbModOptionsIsSeparator(entry.element)
                    or smbModOptionsIsTextBlock(entry.element) then
                blocks[#blocks + 1] = entry
            else
                controls[#controls + 1] = entry
            end
        end
    end
    table.sort(labels, smbModOptionsEntryByX)
    table.sort(controls, smbModOptionsEntryByX)
    table.sort(blocks, smbModOptionsEntryByX)
    return labels, controls, blocks
end

local function smbModOptionsHasCustomColumns(group)
    for _, row in ipairs(group.rows or {}) do
        local visible = {}
        for _, entry in ipairs(row.entries or {}) do
            if smbModOptionsEntryVisible(entry) then
                visible[#visible + 1] = entry
            end
        end
        if #visible >= 4 then
            table.sort(visible, smbModOptionsEntryByX)
            local firstX = smbModOptionsEntryX(visible[1])
            local lastX = smbModOptionsEntryX(visible[#visible])
            if lastX - firstX >= SMB_MANAGER_MODOPT_CUSTOM_COLUMN_SPREAD then
                return true
            end
        end
        local labels, controls = smbModOptionsRowParts(row)
        if #labels >= 2 and #controls >= 2 then
            local firstX = smbModOptionsEntryX(labels[1])
            local lastX = smbModOptionsEntryX(controls[#controls])
            if lastX - firstX >= SMB_MANAGER_MODOPT_CUSTOM_COLUMN_SPREAD then
                return true
            end
        end
    end
    return false
end

local function smbModOptionsNativeGeometry(group)
    local rectangles = {}
    local minimumX = math.huge
    local minimumY = math.huge
    local maximumX = -math.huge
    local maximumY = -math.huge
    for _, entry in ipairs(group.entries or {}) do
        if not entry.header and smbModOptionsEntryVisible(entry)
                and not smbModOptionsIsSeparator(entry.element) then
            local element = entry.element
            local width = math.max(0, element:getWidth())
            local height = math.max(0, element:getHeight())
            if width > 0 and height > 0 then
                local x = element:getX()
                local y = element:getY()
                rectangles[#rectangles + 1] = {
                    x = x,
                    y = y,
                    width = width,
                    height = height
                }
                minimumX = math.min(minimumX, x)
                minimumY = math.min(minimumY, y)
                maximumX = math.max(maximumX, x + width)
                maximumY = math.max(maximumY, y + height)
            end
        end
    end
    if #rectangles == 0 then
        return nil, "sem_controles"
    end
    for _, rectangle in ipairs(rectangles) do
        rectangle.x = rectangle.x - minimumX
        rectangle.y = rectangle.y - minimumY
    end
    local width = math.max(1, maximumX - minimumX)
    local height = math.max(1, maximumY - minimumY)
    local audit = SMBManager.Layout.smbOptionGeometryAudit(rectangles,
        width, height, SMB_MANAGER_MODOPT_GEOMETRY_TOLERANCE)
    return {
        minimumX = minimumX,
        minimumY = minimumY,
        maximumX = maximumX,
        maximumY = maximumY,
        width = width,
        height = height,
        contentBottom = maximumY,
        audit = audit
    }, nil
end

local function smbModOptionsApplyScroll(content, frame, contentBottom,
        resetScroll)
    local scrollHeight, scrollRange = SMBManager.Layout.smbModOptionsScroll(
        frame.contentHeight, contentBottom, SMB_MANAGER_MODOPT_INNER)
    local previousScroll = content:getYScroll()
    content:setScrollHeight(scrollHeight)
    if resetScroll then
        content:setYScroll(0)
    else
        content:setYScroll(math.max(-scrollRange,
            math.min(0, previousScroll)))
    end
end

local function smbModOptionsReportLayoutMode(group, mode, reason)
    if group.layoutMode == mode and group.layoutReason == reason then
        return
    end
    group.layoutMode = mode
    group.layoutReason = reason
end

local function smbModOptionsPlaceNativeGroup(group, usable, contentHeight)
    local geometry, reason = smbModOptionsNativeGeometry(group)
    if not geometry then
        return false, reason
    end
    if not geometry.audit.valid then
        if geometry.audit.overlap then
            return false, "colisao_nativa"
        end
        return false, "geometria_invalida"
    end
    if geometry.width > usable then
        return false, "largura_insuficiente"
    end
    local inner = SMB_MANAGER_MODOPT_INNER
    local offsetX = inner - geometry.minimumX
    local offsetY = inner - geometry.minimumY
    if contentHeight and geometry.maximumY + offsetY > contentHeight
            and geometry.height > math.max(1, contentHeight - inner * 2) then
        return false, "altura_insuficiente"
    end
    for _, entry in ipairs(group.entries or {}) do
        if not entry.header then
            local element = entry.element
            element:setX(element:getX() + offsetX)
            element:setY(element:getY() + offsetY)
        end
    end
    local placed = smbModOptionsNativeGeometry(group)
    return true, "geometria_nativa", placed
end

local function smbModOptionsPairLabelsControls(labels, controls)
    local pairs = {}
    local used = {}
    for _, label in ipairs(labels or {}) do
        local labelX = smbModOptionsEntryX(label)
        local labelRight = labelX + label.element:getWidth()
        local selected = nil
        local selectedDistance = math.huge
        for index, control in ipairs(controls or {}) do
            if not used[index] then
                local controlX = smbModOptionsEntryX(control)
                local distance = math.abs(controlX - labelRight)
                if controlX >= labelX then
                    distance = distance - 100000
                end
                if distance < selectedDistance then
                    selected = index
                    selectedDistance = distance
                end
            end
        end
        if selected then
            used[selected] = true
            pairs[#pairs + 1] = {
                label = label,
                control = controls[selected]
            }
        else
            pairs[#pairs + 1] = {label = label}
        end
    end
    for index, control in ipairs(controls or {}) do
        if not used[index] then
            pairs[#pairs + 1] = {control = control}
        end
    end
    return pairs
end

local function smbModOptionsPlaceStackLabel(label, x, y)
    local element = label.element
    element:setX(x)
    element:setY(y)
    element.originalX = x + element:getWidth()
    smbModOptionsSetAnchors(element, true, false, true, false)
    if type(element.paginate) == "function" then
        element:paginate()
    end
    return element:getHeight()
end

local function smbModOptionsPlaceStackControl(control, x, y, usable)
    local element = control.element
    local state = control.state
    element:setX(x)
    element:setY(y)
    element:setWidth(math.min(state.width, math.max(1, usable)))
    smbModOptionsSetAnchors(element, true, false, true, false)
    smbModOptionsResizeSliderChildren(element)
    if element.colorPicker then
        element.onclick = SMBManager.smbModOptionsColorPick
    end
    if type(element.paginate) == "function" then
        element:paginate()
    end
    return element:getHeight()
end

local function smbModOptionsPlaceStackPair(pair, cursor, usable)
    local label = pair.label
    local control = pair.control
    local inner = SMB_MANAGER_MODOPT_INNER
    if label and control then
        local labelElement = label.element
        local labelWidth = labelElement:getWidth()
        local controlWidth = math.min(control.state.width, math.max(1, usable))
        local inlineWidth = labelWidth + SMB_MANAGER_MODOPT_CONTROL_GAP
            + controlWidth
        if inlineWidth <= usable then
            local blockX = math.floor((usable - inlineWidth) / 2)
            local labelX = inner + blockX
            local controlX = labelX + labelWidth
                + SMB_MANAGER_MODOPT_CONTROL_GAP
            local labelHeight = smbModOptionsPlaceStackLabel(label,
                labelX, cursor)
            local controlHeight = smbModOptionsPlaceStackControl(control,
                controlX, cursor, usable - blockX - labelWidth
                - SMB_MANAGER_MODOPT_CONTROL_GAP)
            return math.max(labelHeight, controlHeight)
        end
        local labelHeight = smbModOptionsPlaceStackLabel(label, inner, cursor)
        local controlHeight = smbModOptionsPlaceStackControl(control, inner,
            cursor + labelHeight + SMB_MANAGER_MODOPT_CONTROL_GAP, usable)
        return labelHeight + SMB_MANAGER_MODOPT_CONTROL_GAP + controlHeight
    end
    if label then
        return smbModOptionsPlaceStackLabel(label, inner, cursor)
    end
    if control then
        return smbModOptionsPlaceStackControl(control, inner, cursor, usable)
    end
    return 1
end

local function smbModOptionsPlaceStackBlock(entry, cursor, usable)
    local element = entry.element
    local inner = SMB_MANAGER_MODOPT_INNER
    element:setX(inner)
    element:setY(cursor)
    if smbModOptionsIsSeparator(element) then
        element:setWidth(usable)
    elseif element.Type == "ISRichTextPanel" then
        element:setWidth(usable)
    end
    smbModOptionsSetAnchors(element, true, false, true, false)
    if type(element.paginate) == "function" then
        element:paginate()
    end
    return element:getHeight()
end

local function smbModOptionsStackGroup(panel, group, resetScroll)
    local content = panel.smbModOptionsContent
    local frame = panel.smbModOptionsFrame
    local usable = math.max(1, frame.contentUsable
        - SMB_MANAGER_MODOPT_INNER * 2)
    local cursor = SMB_MANAGER_MODOPT_INNER
    for _, row in ipairs(group.rows or {}) do
        local labels, controls, blocks = smbModOptionsRowParts(row)
        for _, block in ipairs(blocks) do
            local height = smbModOptionsPlaceStackBlock(block, cursor, usable)
            cursor = cursor + height + SMB_MANAGER_MODOPT_ROW_GAP
        end
        local pairs = smbModOptionsPairLabelsControls(labels, controls)
        for _, pair in ipairs(pairs) do
            local height = smbModOptionsPlaceStackPair(pair, cursor, usable)
            cursor = cursor + height + SMB_MANAGER_MODOPT_ROW_GAP
        end
    end
    local contentBottom = math.max(SMB_MANAGER_MODOPT_INNER,
        cursor - SMB_MANAGER_MODOPT_ROW_GAP)
    smbModOptionsApplyScroll(content, frame, contentBottom, resetScroll)
end

local function smbModOptionsPlaceElement(entry, row, cursor, inner,
        usable, columns, stackRow, labelHeight)
    local element = entry.element
    local state = entry.state
    local rowOffset = entry.y - row.top
    local y = cursor + rowOffset
    local rightLabel = smbModOptionsIsLabel(element)
    local separator = smbModOptionsIsSeparator(element)
    local textBlock = smbModOptionsIsTextBlock(element)
    if rightLabel then
        if stackRow then
            element:setX(inner)
            element.originalX = inner + element:getWidth()
        else
            element:setX(inner + columns.labelRight - element:getWidth())
            element.originalX = inner + columns.labelRight
        end
    elseif separator then
        element:setX(inner)
        element:setWidth(usable)
    elseif textBlock then
        element:setX(inner + columns.blockX)
        if element.Type == "ISRichTextPanel" then
            element:setWidth(math.max(1, usable - columns.blockX))
        end
    else
        local controlX = stackRow and inner or inner + columns.controlX
        local available = stackRow and usable or columns.controlWidth
        element:setX(controlX)
        element:setWidth(math.min(state.width, math.max(1, available)))
        if stackRow then
            y = y + labelHeight + SMB_MANAGER_MODOPT_CONTROL_GAP
        end
        smbModOptionsResizeSliderChildren(element)
    end
    element:setY(y)
    smbModOptionsSetAnchors(element, true, false, true, false)
    if element.colorPicker then
        element.onclick = SMBManager.smbModOptionsColorPick
    end
    if type(element.paginate) == "function" then
        element:paginate()
    end
    return element:getY() - cursor + element:getHeight()
end

local function smbModOptionsLayoutGroup(panel, group, resetScroll)
    local content = panel.smbModOptionsContent
    local frame = panel.smbModOptionsFrame
    local snapshot = panel.smbModOptionsSnapshot
    local deltaWidth = panel:getWidth() - snapshot.panelWidth
    local deltaHeight = panel:getHeight() - snapshot.panelHeight
    for _, entry in ipairs(group.entries) do
        entry.state = snapshot.stateByElement[entry.element]
        smbModOptionsRestoreElement(entry.state, deltaWidth, deltaHeight)
        entry.y = entry.element:getY()
    end
    group.rows = SMBManager.smbModOptionsBuildRows(group)
    local customColumns = smbModOptionsHasCustomColumns(group)
    local columnWidth = math.max(1,
        frame.contentWidth - SMB_MANAGER_MODOPT_INNER * 2)
    local measuredLabel, measuredControl = smbModOptionsMeasureGroup(group)
    local columns = SMBManager.Layout.smbModOptionsColumns(columnWidth,
        measuredLabel, measuredControl, SMB_MANAGER_MODOPT_CONTROL_GAP,
        SMB_MANAGER_MODOPT_SCROLLBAR, SMB_MANAGER_MODOPT_MIN_WIDTH)
    local usable = columns.usable
    if customColumns then
        local native, nativeReason, nativeGeometry =
            smbModOptionsPlaceNativeGroup(group, usable, frame.contentHeight)
        if native then
            local contentBottom = nativeGeometry
                and nativeGeometry.maximumY or SMB_MANAGER_MODOPT_INNER
            smbModOptionsApplyScroll(content, frame, contentBottom, resetScroll)
            smbModOptionsReportLayoutMode(group, "native", nativeReason)
            return
        end
        smbModOptionsStackGroup(panel, group, resetScroll)
        smbModOptionsReportLayoutMode(group, "stacked", nativeReason)
        return
    end
    local maximumLabel, maximumControl = measuredLabel, measuredControl
    columns = SMBManager.Layout.smbModOptionsColumns(columnWidth,
        maximumLabel, maximumControl, SMB_MANAGER_MODOPT_CONTROL_GAP,
        SMB_MANAGER_MODOPT_SCROLLBAR, SMB_MANAGER_MODOPT_MIN_WIDTH)
    usable = columns.usable
    smbModOptionsReportLayoutMode(group, "responsive", "coluna_unica")
    local cursor = SMB_MANAGER_MODOPT_INNER
    for _, row in ipairs(group.rows) do
        local hasLabel = false
        local hasControl = false
        local labelHeight = 0
        for _, entry in ipairs(row.entries) do
            if smbModOptionsIsLabel(entry.element) then
                hasLabel = true
                labelHeight = math.max(labelHeight,
                    entry.state.height + entry.y - row.top)
            elseif not smbModOptionsIsSeparator(entry.element)
                    and not smbModOptionsIsTextBlock(entry.element) then
                hasControl = true
            end
        end
        local stackRow = hasLabel and hasControl
            and columns.labelBudget < maximumLabel
        local rowHeight = 1
        for _, entry in ipairs(row.entries) do
            rowHeight = math.max(rowHeight,
                smbModOptionsPlaceElement(entry, row, cursor,
                    SMB_MANAGER_MODOPT_INNER, usable, columns, stackRow,
                    labelHeight))
        end
        cursor = cursor + rowHeight + SMB_MANAGER_MODOPT_ROW_GAP
    end
    local contentBottom = math.max(SMB_MANAGER_MODOPT_INNER,
        cursor - SMB_MANAGER_MODOPT_ROW_GAP)
    local scrollHeight, scrollRange = SMBManager.Layout.smbModOptionsScroll(
        frame.contentHeight, contentBottom, SMB_MANAGER_MODOPT_INNER)
    local previousScroll = content:getYScroll()
    content:setScrollHeight(scrollHeight)
    if resetScroll then
        content:setYScroll(0)
    else
        content:setYScroll(math.max(-scrollRange,
            math.min(0, previousScroll)))
    end
end

function SMBManager.smbModOptionsShow(panel, groupIndex, resetScroll)
    local groups = panel.smbModOptionGroups
    if not panel.smbModOptionsActive or not groups or not groups[groupIndex] then
        return
    end
    smbModOptionsLayoutGroup(panel, groups[groupIndex], resetScroll)
    for index, group in ipairs(groups) do
        local visible = index == groupIndex
        for _, entry in ipairs(group.entries) do
            local originalVisible = entry.state and entry.state.visible ~= false
            entry.element:setVisible(visible and not entry.header
                and originalVisible)
        end
    end
    panel.smbModOptionList.selected = groupIndex
    if SMB_MANAGER_MODOPT_SELECTED ~= groups[groupIndex].name then
        SMB_MANAGER_MODOPT_SELECTED = groups[groupIndex].name
        smbModOptionsSaveSelection()
    end
    smbModOptionsRefreshJoypad(panel)
end

function SMBManager.smbModOptionsOnSelect(panel, item)
    if not item or not item.groupIndex then
        return
    end
    SMBManager.smbModOptionsShow(panel, item.groupIndex, true)
end

local function smbModOptionsSetFrame(element, x, y, width, height)
    element:setX(x)
    element:setY(y)
    element:setWidth(width)
    element:setHeight(height)
    smbModOptionsSetAnchors(element, true, false, true, false)
end

function SMBManager.smbModOptionsRelayout(panel, resetScroll)
    if not panel.smbModOptionsActive then
        return
    end
    local frame = SMBManager.smbModOptionsViewport(panel)
    panel.smbModOptionsFrame = frame
    smbModOptionsSetFrame(panel.smbModOptionList, frame.listX,
        frame.listY, frame.listWidth, frame.listHeight)
    smbModOptionsSetFrame(panel.smbModOptionsContent, frame.contentX,
        frame.contentY, frame.contentWidth, frame.contentHeight)
    local scrollbar = panel.smbModOptionsContent.vscroll
    if scrollbar then
        smbModOptionsSetFrame(scrollbar, frame.contentWidth - 16, 0,
            17, frame.contentHeight)
        scrollbar:setAnchorLeft(false)
        scrollbar:setAnchorRight(true)
        scrollbar:setAnchorBottom(true)
    end
    panel:setScrollHeight(panel:getHeight())
    panel:setYScroll(0)
    if panel.vscroll then
        panel.vscroll:setVisible(false)
    end
    local selected = math.min(math.max(
        panel.smbModOptionList.selected or 1, 1),
        #panel.smbModOptionGroups)
    SMBManager.smbModOptionsShow(panel, selected, resetScroll)
end

local function smbModOptionsCreateList(panel, frame)
    local list = ISScrollingListBox:new(frame.listX, frame.listY,
        frame.listWidth, frame.listHeight)
    list:initialise()
    list:instantiate()
    list.drawBorder = true
    list.font = UIFont.Small
    list.itemheight = getTextManager():getFontHeight(UIFont.Small) + 10
    list:setOnMouseDownFunction(panel, SMBManager.smbModOptionsOnSelect)
    list:setOverrideAButtonFunction(panel, SMBManager.smbModOptionsOnSelect)
    list.stealJoypadFocusFromParent = false
    smbModOptionsSetAnchors(list, true, false, true, false)
    panel:addChild(list)
    return list
end

local function smbModOptionsCreateContent(panel, frame)
    local content = ISPanelJoypad:new(frame.contentX, frame.contentY,
        frame.contentWidth, frame.contentHeight)
    content:initialise()
    content:instantiate()
    content:noBackground()
    content.borderColor = {r = 0, g = 0, b = 0, a = 0}
    content:setScrollChildren(true)
    content.onMouseWheel = SMBManager.smbModOptionsContentWheel
    content.prerender = MainOptions.subPanelPreRender
    content.render = MainOptions.subPanelRender
    smbModOptionsSetAnchors(content, true, false, true, false)
    panel:addChild(content)
    return content
end

function SMBManager.smbModOptionsActivate(panel)
    if panel.smbModOptionsActive or panel.smbModOptionsDisabled
            or not panel.smbModOptionGroups then
        return
    end
    local snapshot = smbModOptionsCapturePanel(panel)
    panel.smbModOptionsSnapshot = snapshot
    panel.smbModOptionsActive = true
    local frame = SMBManager.smbModOptionsViewport(panel)
    local list = smbModOptionsCreateList(panel, frame)
    local content = smbModOptionsCreateContent(panel, frame)
    panel.smbModOptionList = list
    panel.smbModOptionsContent = content
    panel.smbModOptionsFrame = frame
    local restored = 1
    for index, group in ipairs(panel.smbModOptionGroups) do
        local item = list:addItem(group.name, {groupIndex = index})
        item.groupIndex = index
        if group.name == SMB_MANAGER_MODOPT_SELECTED then
            restored = index
        end
        for _, entry in ipairs(group.entries) do
            entry.state = snapshot.stateByElement[entry.element]
            content:addChild(entry.element)
        end
    end
    content:addScrollBars()
    panel.onMouseWheel = SMBManager.smbModOptionsPanelWheel
    panel.ensureVisible = SMBManager.smbModOptionsEnsureVisible
    list.selected = restored
    SMBManager.smbModOptionsRelayout(panel, true)
end

function SMBManager.smbModOptionsRestore(panel)
    if not panel or not panel.smbModOptionsActive then
        return
    end
    local snapshot = panel.smbModOptionsSnapshot
    local list = panel.smbModOptionList
    local content = panel.smbModOptionsContent
    if list and list.parent then
        list:detachFromParent()
    end
    for _, child in ipairs(snapshot.childrenOrder) do
        if child.parent then
            child:detachFromParent()
        end
    end
    if content and content.parent then
        content:detachFromParent()
    end
    for _, child in ipairs(snapshot.childrenOrder) do
        panel:addChild(child)
    end
    smbModOptionsRestorePanelElements(panel, snapshot)
    panel.onMouseWheel = snapshot.onMouseWheel
    panel.ensureVisible = snapshot.ensureVisible
    panel.joypadButtons = snapshot.joypadButtons
    panel.joypadButtonsY = snapshot.joypadButtonsY
    panel.allJoypadButtons = snapshot.allJoypadButtons
    panel.joypadIndex = snapshot.joypadIndex
    panel.joypadIndexY = snapshot.joypadIndexY
    panel:setScrollHeight(snapshot.scrollHeight)
    panel:setYScroll(snapshot.yScroll)
    for _, group in ipairs(panel.smbModOptionGroups or {}) do
        for _, entry in ipairs(group.entries) do
            entry.state = nil
        end
    end
    panel.smbModOptionsActive = false
    panel.smbModOptionsSnapshot = nil
    panel.smbModOptionList = nil
    panel.smbModOptionsContent = nil
    panel.smbModOptionsFrame = nil
end

local function smbModOptionsActivePanel(screen)
    if not screen or not screen.tabs then
        return nil
    end
    local view = screen.tabs.getActiveView and screen.tabs:getActiveView()
        or (screen.tabs.activeView and screen.tabs.activeView.view)
    if view == screen.smbModOptionsPanel then
        return view
    end
    return nil
end

function SMBManager.smbModOptionsSync(screen)
    local panel = screen and screen.smbModOptionsPanel or nil
    if not panel or panel.smbModOptionsDisabled then
        return
    end
    local active = smbModOptionsActivePanel(screen)
    local accepted, failure
    if active then
        if panel.smbModOptionsActive then
            accepted, failure = pcall(SMBManager.smbModOptionsRelayout,
                panel, false)
        else
            accepted, failure = pcall(SMBManager.smbModOptionsActivate,
                panel)
        end
    else
        accepted, failure = pcall(SMBManager.smbModOptionsRestore, panel)
    end
    if not accepted then
        panel.smbModOptionsDisabled = true
        pcall(SMBManager.smbModOptionsRestore, panel)
        print("SMB Manager: mod options responsive disabled detail="
            .. tostring(failure) .. ".")
    end
end

function SMBManager.smbModOptionsOnTabsActivateView(screen, tabs)
    local result = SMBManager.smbModOptionsOriginalTabsActivateView(
        screen, tabs)
    SMBManager.smbModOptionsSync(screen)
    return result
end

function SMBManager.smbModOptionsDoLayout(screen)
    local result = SMBManager.smbModOptionsOriginalDoLayout(screen)
    SMBManager.smbModOptionsSync(screen)
    return result
end

function SMBManager.smbModOptionsToUI(screen)
    local result = SMBManager.smbModOptionsOriginalToUI(screen)
    SMBManager.smbModOptionsSync(screen)
    return result
end

function SMBManager.smbModOptionsClose(screen)
    local panel = screen and screen.smbModOptionsPanel or nil
    if panel then
        local restored, failure = pcall(
            SMBManager.smbModOptionsRestore, panel)
        if not restored then
            print("SMB Manager: mod options restore failed detail="
                .. tostring(failure) .. ".")
        end
    end
    return SMBManager.smbModOptionsOriginalClose(screen)
end

local function smbModOptionsActiveList()
    if not MainOptions or not MainOptions.instance
            or not MainOptions.instance:getIsVisible() then
        return nil
    end
    if UIManager.isModalVisible() then
        return nil
    end
    local panel = smbModOptionsActivePanel(MainOptions.instance)
    if not panel or not panel.smbModOptionsActive
            or not panel.smbModOptionList then
        return nil
    end
    if ISComboBox and ISComboBox.SharedPopup
            and ISComboBox.SharedPopup.javaObject
            and UIManager.getUI():contains(
                ISComboBox.SharedPopup.javaObject) then
        return nil
    end
    for _, group in ipairs(panel.smbModOptionGroups or {}) do
        for _, entry in ipairs(group.entries) do
            if entry.element:getIsVisible()
                    and smbModOptionsFocusedEntry(entry.element) then
                return nil
            end
        end
    end
    return panel.smbModOptionList, panel
end

local function smbModOptionsStep(list, panel, delta)
    local total = #list.items
    if total == 0 then
        return
    end
    local target = math.min(math.max((list.selected or 1) + delta, 1),
        total)
    if target == list.selected then
        return
    end
    list.selected = target
    list:ensureVisible(target)
    SMBManager.smbModOptionsShow(panel, target, true)
end

local function smbModOptionsOnKeyStartPressed(key)
    local list, panel = smbModOptionsActiveList()
    if not list then
        return
    end
    if key == Keyboard.KEY_UP then
        smbModOptionsStep(list, panel, -1)
    elseif key == Keyboard.KEY_DOWN then
        smbModOptionsStep(list, panel, 1)
    end
end

function SMBManager.smbModOptionsEnhance()
    if not MainOptions or MainOptions.smbModOptionsPatched then
        return
    end
    if type(MainOptions.addModOptionsPanel) ~= "function" then
        return
    end
    SMBManager.smbModOptionsOriginalAddPanel =
        MainOptions.addModOptionsPanel
    MainOptions.addModOptionsPanel = SMBManager.smbModOptionsAddPanel
    if type(MainOptions.onTabsActivateView) == "function" then
        SMBManager.smbModOptionsOriginalTabsActivateView =
            MainOptions.onTabsActivateView
        MainOptions.onTabsActivateView =
            SMBManager.smbModOptionsOnTabsActivateView
    end
    if type(MainOptions.doLayout) == "function" then
        SMBManager.smbModOptionsOriginalDoLayout = MainOptions.doLayout
        MainOptions.doLayout = SMBManager.smbModOptionsDoLayout
    end
    if type(MainOptions.toUI) == "function" then
        SMBManager.smbModOptionsOriginalToUI = MainOptions.toUI
        MainOptions.toUI = SMBManager.smbModOptionsToUI
    end
    if type(MainOptions.close) == "function" then
        SMBManager.smbModOptionsOriginalClose = MainOptions.close
        MainOptions.close = SMBManager.smbModOptionsClose
    end
    MainOptions.smbModOptionsPatched = true
end

smbModOptionsLoadSelection()
SMBManager.smbModOptionsEnhance()
Events.OnKeyStartPressed.Add(smbModOptionsOnKeyStartPressed)
