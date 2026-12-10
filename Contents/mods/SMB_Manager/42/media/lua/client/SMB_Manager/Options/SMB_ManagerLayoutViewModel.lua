--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

SMBManager = SMBManager or {} -- Shared client namespace for the ModSelector extension.
SMBManager.Layout = SMBManager.Layout or {} -- Pure responsive geometry helpers.

local function smbLayoutRowSort(left, right)
    return left.top < right.top
end

function SMBManager.Layout.smbRows(entries, tolerance)
    local rows = {}
    for _, entry in ipairs(entries or {}) do
        if not entry.header then
            local row = nil
            for _, candidate in ipairs(rows) do
                if math.abs(entry.y - candidate.top) <= tolerance then
                    row = candidate
                    break
                end
            end
            if not row then
                row = {top = entry.y, entries = {}}
                rows[#rows + 1] = row
            end
            if entry.y < row.top then
                row.top = entry.y
            end
            row.entries[#row.entries + 1] = entry
        end
    end
    table.sort(rows, smbLayoutRowSort)
    return rows
end

function SMBManager.Layout.smbTabPadding(panelWidth, labelWidths, gap,
        minimumPadding, maximumPadding)
    panelWidth = math.max(1, math.floor(tonumber(panelWidth) or 1))
    gap = math.max(0, math.floor(tonumber(gap) or 0))
    minimumPadding = math.max(0,
        math.floor(tonumber(minimumPadding) or 0))
    maximumPadding = math.max(minimumPadding,
        math.floor(tonumber(maximumPadding) or minimumPadding))
    local count = #(labelWidths or {})
    if count == 0 then
        return maximumPadding, 0, false
    end
    local labels = 0
    for _, rawWidth in ipairs(labelWidths) do
        labels = labels + math.max(0, math.floor(tonumber(rawWidth) or 0))
    end
    local gaps = math.max(0, count - 1) * gap
    local budget = panelWidth - 2 - gaps - labels
    local padding = math.floor(budget / count)
    padding = math.max(minimumPadding, math.min(maximumPadding, padding))
    local total = labels + gaps + padding * count
    return padding, total, total > panelWidth - 2
end

function SMBManager.Layout.smbModOptions(panelWidth, listWidth, spacing,
        scrollbar, minimumWidth)
    panelWidth = math.max(1, math.floor(tonumber(panelWidth) or 1))
    scrollbar = math.max(0, math.floor(tonumber(scrollbar) or 0))
    minimumWidth = math.max(1, math.floor(tonumber(minimumWidth) or 1))
    spacing = math.max(8, math.min(tonumber(spacing) or 8,
        math.floor(panelWidth * 0.02)))
    local usable = math.max(1, panelWidth - scrollbar)
    local minimumList = math.min(120, usable)
    local requestedList = math.min(tonumber(listWidth) or 1,
        math.max(170, math.floor(panelWidth * 0.30)))
    local available = math.max(1, usable - spacing * 2)

    local safeMinimum = math.min(minimumWidth,
        math.max(1, available - minimumList))
    listWidth = math.max(1, math.min(requestedList,
        math.max(1, available - safeMinimum)))
    if listWidth < minimumList and available >= minimumList then
        listWidth = minimumList
        safeMinimum = math.max(1, available - listWidth)
    end
    local contentLeft = math.min(math.max(0, usable - 1),
        listWidth + spacing * 2)
    safeMinimum = math.max(1, math.min(safeMinimum, usable - contentLeft))
    return listWidth, contentLeft, usable, spacing, safeMinimum
end

function SMBManager.Layout.smbModOptionsViewport(panelWidth, panelHeight,
        listWidth, spacing, scrollbar, minimumContentWidth, topInset,
        bottomInset)
    panelWidth = math.max(1, math.floor(tonumber(panelWidth) or 1))
    panelHeight = math.max(1, math.floor(tonumber(panelHeight) or 1))
    spacing = math.max(4, math.floor(tonumber(spacing) or 4))
    scrollbar = math.max(0, math.floor(tonumber(scrollbar) or 0))
    minimumContentWidth = math.max(1,
        math.floor(tonumber(minimumContentWidth) or 1))
    topInset = math.max(0, math.floor(tonumber(topInset) or 0))
    bottomInset = math.max(0, math.floor(tonumber(bottomInset) or 0))
    topInset = math.min(topInset, math.max(0, panelHeight - 1))
    bottomInset = math.min(bottomInset,
        math.max(0, panelHeight - topInset - 1))
    local viewportHeight = math.max(1,
        panelHeight - topInset - bottomInset)
    local horizontalBudget = math.max(1, panelWidth - spacing * 2)
    local preferredList = math.max(1,
        math.floor(tonumber(listWidth) or 1))
    local minimumList = math.min(180,
        math.max(1, math.floor(horizontalBudget * 0.28)))
    local contentMinimum = math.min(minimumContentWidth,
        math.max(1, horizontalBudget - spacing - minimumList))
    local maximumList = math.max(1,
        horizontalBudget - spacing - contentMinimum)
    local resolvedList = math.min(preferredList, maximumList)
    if horizontalBudget >= minimumList + spacing + contentMinimum then
        resolvedList = math.max(minimumList, resolvedList)
    else
        resolvedList = math.max(1,
            math.floor((horizontalBudget - spacing) * 0.34))
    end
    resolvedList = math.min(resolvedList,
        math.max(1, horizontalBudget - spacing - 1))
    local listX = spacing
    local contentX = listX + resolvedList + spacing
    local contentWidth = math.max(1,
        panelWidth - contentX - spacing)
    local contentUsable = math.max(1, contentWidth - scrollbar)
    return {
        panelWidth = panelWidth,
        panelHeight = panelHeight,
        top = topInset,
        bottom = bottomInset,
        viewportHeight = viewportHeight,
        listX = listX,
        listY = topInset,
        listWidth = resolvedList,
        listHeight = viewportHeight,
        contentX = contentX,
        contentY = topInset,
        contentWidth = contentWidth,
        contentHeight = viewportHeight,
        contentUsable = contentUsable,
        scrollbar = scrollbar,
        spacing = spacing
    }
end

function SMBManager.Layout.smbModOptionsColumns(viewportWidth, labelWidth,
        controlWidth, gap, scrollbar, minimumControlWidth)
    viewportWidth = math.max(1,
        math.floor(tonumber(viewportWidth) or 1))
    labelWidth = math.max(0, math.floor(tonumber(labelWidth) or 0))
    controlWidth = math.max(1,
        math.floor(tonumber(controlWidth) or 1))
    gap = math.max(0, math.floor(tonumber(gap) or 0))
    scrollbar = math.max(0, math.floor(tonumber(scrollbar) or 0))
    minimumControlWidth = math.max(1,
        math.floor(tonumber(minimumControlWidth) or 1))
    local usable = math.max(1, viewportWidth - scrollbar)
    local effectiveGap = labelWidth > 0 and math.min(gap,
        math.max(0, usable - 1)) or 0
    local minimumControl = math.min(minimumControlWidth,
        math.max(1, usable - effectiveGap))
    local desiredControl = math.min(controlWidth,
        math.max(1, usable - effectiveGap))
    local desiredBlock = labelWidth + effectiveGap + desiredControl
    local labelBudget = labelWidth
    local resolvedControl = desiredControl
    local blockX = 0
    if desiredBlock <= usable then
        blockX = math.floor((usable - desiredBlock) / 2)
    else
        labelBudget = math.min(labelWidth,
            math.max(0, usable - effectiveGap - minimumControl))
        resolvedControl = math.max(1,
            usable - effectiveGap - labelBudget)
    end
    local labelRight = blockX + labelBudget
    local controlX = labelRight + effectiveGap
    resolvedControl = math.min(resolvedControl,
        math.max(1, usable - controlX))
    return {
        usable = usable,
        blockX = blockX,
        labelWidth = labelWidth,
        labelBudget = labelBudget,
        labelRight = labelRight,
        labelX = labelRight - labelWidth,
        gap = effectiveGap,
        controlX = controlX,
        controlWidth = resolvedControl,
        blockWidth = labelBudget + effectiveGap + resolvedControl
    }
end

function SMBManager.Layout.smbModOptionsScroll(viewportHeight, contentBottom,
        bottomPadding)
    viewportHeight = math.max(1,
        math.floor(tonumber(viewportHeight) or 1))
    contentBottom = math.max(0,
        math.floor(tonumber(contentBottom) or 0))
    bottomPadding = math.max(0,
        math.floor(tonumber(bottomPadding) or 0))
    local scrollHeight = math.max(viewportHeight,
        contentBottom + bottomPadding)
    return scrollHeight, math.max(0, scrollHeight - viewportHeight)
end

function SMBManager.Layout.smbRectanglesOverlap(left, right, tolerance)
    tolerance = math.max(0, tonumber(tolerance) or 0)
    if not left or not right then
        return false
    end
    local leftRight = (tonumber(left.x) or 0) + (tonumber(left.width) or 0)
    local rightRight = (tonumber(right.x) or 0) + (tonumber(right.width) or 0)
    local leftBottom = (tonumber(left.y) or 0) + (tonumber(left.height) or 0)
    local rightBottom = (tonumber(right.y) or 0) + (tonumber(right.height) or 0)
    return (tonumber(left.x) or 0) < rightRight - tolerance
        and (tonumber(right.x) or 0) < leftRight - tolerance
        and (tonumber(left.y) or 0) < rightBottom - tolerance
        and (tonumber(right.y) or 0) < leftBottom - tolerance
end

function SMBManager.Layout.smbOptionGeometryAudit(rectangles, width, height,
        tolerance)
    width = math.max(1, tonumber(width) or 1)
    height = math.max(1, tonumber(height) or 1)
    tolerance = math.max(0, tonumber(tolerance) or 0)
    local overlapCount = 0
    local overflowCount = 0
    local visible = {}
    for _, rectangle in ipairs(rectangles or {}) do
        if rectangle and rectangle.ignore ~= true then
            local x = tonumber(rectangle.x) or 0
            local y = tonumber(rectangle.y) or 0
            local rectangleWidth = math.max(0, tonumber(rectangle.width) or 0)
            local rectangleHeight = math.max(0, tonumber(rectangle.height) or 0)
            local normalized = {
                x = x,
                y = y,
                width = rectangleWidth,
                height = rectangleHeight
            }
            if x < -tolerance or y < -tolerance
                    or x + rectangleWidth > width + tolerance
                    or y + rectangleHeight > height + tolerance then
                overflowCount = overflowCount + 1
            end
            visible[#visible + 1] = normalized
        end
    end
    for leftIndex = 1, #visible do
        for rightIndex = leftIndex + 1, #visible do
            if SMBManager.Layout.smbRectanglesOverlap(visible[leftIndex],
                    visible[rightIndex], tolerance) then
                overlapCount = overlapCount + 1
            end
        end
    end
    return {
        valid = overlapCount == 0 and overflowCount == 0,
        overlap = overlapCount > 0,
        overflow = overflowCount > 0,
        overlapCount = overlapCount,
        overflowCount = overflowCount
    }
end

function SMBManager.Layout.smbAudio(panelWidth, leftMargin, listWidth, spacing,
        scrollbar)
    panelWidth = math.max(1, math.floor(tonumber(panelWidth) or 1))
    leftMargin = math.max(0, math.floor(tonumber(leftMargin) or 0))
    scrollbar = math.max(0, math.floor(tonumber(scrollbar) or 0))
    spacing = math.max(8, math.min(tonumber(spacing) or 8,
        math.floor(panelWidth * 0.02)))
    local usable = math.max(1, panelWidth - scrollbar)
    leftMargin = math.min(leftMargin, math.max(0, usable - 1))
    local minimumList = math.min(120, math.max(1, usable - leftMargin))
    local available = math.max(1, usable - leftMargin - spacing * 2)
    local requestedList = math.min(tonumber(listWidth) or 1,
        math.max(170, math.floor(panelWidth * 0.30)))

    local minimumTree = math.min(170,
        math.max(1, available - minimumList))
    listWidth = math.max(1, math.min(requestedList,
        math.max(1, available - minimumTree)))
    if listWidth < minimumList and available >= minimumList then
        listWidth = minimumList
        minimumTree = math.max(1, available - listWidth)
    end
    local contentX = math.min(math.max(0, usable - 1),
        leftMargin + listWidth + spacing * 2)
    local treeWidth = math.max(1, usable - contentX)
    return listWidth, contentX, treeWidth
end

function SMBManager.Layout.smbFlowRows(containerWidth, itemWidths, gap)
    containerWidth = math.max(1, math.floor(tonumber(containerWidth) or 1))
    gap = math.max(0, math.floor(tonumber(gap) or 0))
    local rows = {}
    local row = nil
    for index, rawWidth in ipairs(itemWidths or {}) do
        local width = math.max(1, math.min(containerWidth,
            math.floor(tonumber(rawWidth) or 1)))
        if not row or (#row.items > 0 and row.width + gap + width > containerWidth) then
            row = {width = 0, items = {}}
            rows[#rows + 1] = row
        end
        if #row.items > 0 then
            row.width = row.width + gap
        end
        row.items[#row.items + 1] = {index = index, width = width}
        row.width = row.width + width
    end
    return rows
end

function SMBManager.Layout.smbOrder(panelWidth, panelHeight, margin, gap,
        buttonHeight, footerButtonWidth)
    panelWidth = math.max(1, math.floor(tonumber(panelWidth) or 1))
    panelHeight = math.max(1, math.floor(tonumber(panelHeight) or 1))
    margin = math.max(0, math.floor(tonumber(margin) or 8))
    margin = math.min(margin, math.max(0,
        math.floor((panelWidth - 1) / 2)))
    gap = math.max(4, math.floor(tonumber(gap) or 4))
    buttonHeight = math.max(1, math.floor(tonumber(buttonHeight) or 1))
    footerButtonWidth = math.max(1, math.floor(tonumber(footerButtonWidth) or 1))
    local usable = math.max(1, panelWidth - margin * 2)
    local searchY = math.max(1, 80 - buttonHeight - 12)
    local searchWidth = math.max(1, usable - (buttonHeight * 2 + gap * 2))
    local footerRows = SMBManager.Layout.smbFlowRows(usable,
        {footerButtonWidth, footerButtonWidth, footerButtonWidth}, gap)
    local footerHeight = #footerRows * buttonHeight
        + math.max(0, #footerRows - 1) * gap
    local minimumFooterTop = searchY + buttonHeight + gap
    local maximumFooterTop = math.max(1, panelHeight - footerHeight - margin)
    local footerTop = maximumFooterTop
    if footerTop < minimumFooterTop then
        footerTop = math.max(1, maximumFooterTop)
    end
    local listY = 80
    local listHeight = math.max(1, footerTop - listY - gap)
    return {
        width = panelWidth,
        height = panelHeight,
        margin = margin,
        gap = gap,
        listX = margin,
        listY = listY,
        listWidth = usable,
        listHeight = listHeight,
        searchY = searchY,
        searchWidth = searchWidth,
        previousX = margin + searchWidth + gap,
        nextX = margin + searchWidth + gap + buttonHeight + gap,
        footerTop = footerTop,
        footerRows = footerRows,
        footerHeight = footerHeight,
        buttonWidth = footerButtonWidth,
        buttonHeight = buttonHeight
    }
end

function SMBManager.Layout.smbMap(width, height, spacing, fontLarge, fontMedium,
        fontSmall, buttonHeight, itemHeight, bulkWidths, bulkGap)
    width = math.max(1, math.floor(tonumber(width) or 1))
    height = math.max(1, math.floor(tonumber(height) or 1))
    spacing = math.max(1, math.floor(tonumber(spacing) or 1))
    buttonHeight = math.max(1, math.floor(tonumber(buttonHeight) or 1))
    itemHeight = math.max(1, math.floor(tonumber(itemHeight) or 1))
    bulkGap = math.max(1, math.floor(tonumber(bulkGap) or 5))
    local titleBottom = spacing * 2 + fontLarge
    local sectionTop = titleBottom + spacing
    local sectionHeaderHeight = math.max(fontMedium, buttonHeight)
    local bulkTop = sectionTop + sectionHeaderHeight + 5
    local availableWidth = math.max(1, width - spacing * 3)
    local rightWidth = math.floor(availableWidth * 0.34)
    rightWidth = math.max(220, rightWidth)
    rightWidth = math.min(rightWidth, math.max(1, availableWidth - 120))
    local mapWidth = math.max(1, availableWidth - rightWidth)
    local rightX = spacing * 2 + mapWidth
    local bulkX = rightX
    local bulkWidth = rightWidth
    local resolvedBulkWidths = bulkWidths or {}
    if width <= 480 or height <= 240 then
        bulkX = math.min(spacing, math.max(0, width - 1))
        bulkWidth = math.max(1, width - bulkX - spacing)
        local maximum = math.max(1,
            math.floor((bulkWidth - bulkGap) / 2))
        resolvedBulkWidths = {}
        for index, rawWidth in ipairs(bulkWidths or {}) do
            resolvedBulkWidths[index] = math.min(
                math.max(1, tonumber(rawWidth) or 1), maximum)
        end
    end
    local bulkRows = SMBManager.Layout.smbFlowRows(bulkWidth,
        resolvedBulkWidths, bulkGap)
    local bulkHeight = math.max(buttonHeight,
        #bulkRows * buttonHeight + math.max(0, #bulkRows - 1) * bulkGap)
    local footerTop = math.max(1, height - buttonHeight - spacing)
    local showBulk = bulkTop + bulkHeight + 2 < footerTop
    if not showBulk then
        bulkRows = {}
        bulkHeight = 0
    end
    local childTop = bulkTop + bulkHeight + (showBulk and 2 or 0)
    childTop = math.min(childTop, math.max(1, footerTop - 1))
    local instructionTop = footerTop - fontSmall - 5
    local contentBottom = instructionTop - spacing
    local showInstruction = contentBottom > childTop
    if not showInstruction then
        instructionTop = footerTop
        contentBottom = math.max(childTop + 1, footerTop - 2)
    end
    contentBottom = math.min(math.max(childTop + 1, contentBottom),
        math.max(childTop + 1, footerTop - 1))
    local contentHeight = math.max(1, contentBottom - childTop)
    local detailTarget = fontMedium + (fontSmall + 5) * 10 + spacing * 3
    local minListHeight = math.max(1, itemHeight * 4)
    local listHeight = math.min(math.floor(contentHeight * 0.60),
        math.max(minListHeight, contentHeight - detailTarget - spacing))
    listHeight = math.max(1, math.min(listHeight,
        math.max(1, contentHeight - spacing - 1)))
    return {
        sectionTop = sectionTop,
        bulkTop = bulkTop,
        bulkRows = bulkRows,
        bulkHeight = bulkHeight,
        bulkGap = bulkGap,
        bulkX = bulkX,
        bulkWidth = bulkWidth,
        showBulk = showBulk,
        childTop = childTop,
        footerTop = footerTop,
        instructionTop = instructionTop,
        showInstruction = showInstruction,
        contentBottom = contentBottom,
        rightX = rightX,
        rightWidth = rightWidth,
        mapWidth = mapWidth,
        contentHeight = contentHeight,
        listHeight = listHeight
    }
end
