--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

require "ISUI/ISButton"
require "ISUI/ISModalDialog"

SMBManager = SMBManager or {} -- Shared client namespace for the guarded Reset Lua action.

local SMB_MANAGER_RESET_SPACING = 10 -- Vanilla spacing around the action.
local SMB_MANAGER_RESET_FONT_HGT = getTextManager():getFontHeight(UIFont.Small) -- Current small-font height.
local SMB_MANAGER_RESET_BUTTON_HGT = SMB_MANAGER_RESET_FONT_HGT + 6 -- Vanilla ModSelector button height.
local SMB_MANAGER_RESET_TEXT_TOP = 20 -- Vanilla ISModalDialog text baseline offset.
local SMB_MANAGER_RESET_TEXT_PADDING = 30 -- Horizontal breathing room around the widest dialog line.
local SMB_MANAGER_RESET_BUTTON_BAND = 60 -- Vertical room reserved for the vanilla dialog buttons.
local SMB_MANAGER_RESET_MIN_WIDTH = 320 -- Lower bound that keeps the vanilla button row comfortable.

local function smbResetReadJavaList(values)
    local result = {}
    if not values then
        return result
    end
    for index = 0, values:size() - 1 do
        result[#result + 1] = tostring(values:get(index))
    end
    return result
end

local function smbResetSameSequence(left, right)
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

local function smbResetCaptureBaseline(selector)
    local model = selector and selector.model or nil
    local activeMods = model and model:getActiveMods() or nil
    if not activeMods then
        return nil
    end
    return {
        mods = smbResetReadJavaList(activeMods:getMods()),
        maps = smbResetReadJavaList(activeMods:getMapOrder()),
    }
end

local function smbResetSupportsContext(selector)
    local model = selector and selector.model or nil
    return model and not model.isServerSettingsMods and not model.loadGameFolder and not model.isNewGame
end

function SMBManager.smbResetRefreshBaseline(selector)
    local supported = smbResetSupportsContext(selector)
    if selector and selector.smbResetLuaButton then
        selector.smbResetLuaButton:setVisible(supported)
        selector.smbResetLuaButton.enable = supported
    end
    if not supported then
        if selector then
            selector.smbResetBaseline = nil
        end
        return
    end
    selector.smbResetBaseline = smbResetCaptureBaseline(selector)
end

local function smbResetHasPendingChanges(selector)
    local model = selector and selector.model or nil
    local activeMods = model and model:getActiveMods() or nil
    local baseline = selector and selector.smbResetBaseline or nil
    if not model or not activeMods or not baseline then
        return true
    end
    for _, modData in pairs(model.mods or {}) do
        if modData.isActive ~= modData.defaultActive then
            return true
        end
        if (model.favs[modData.modId] == true) ~= (modData.defaultFav == true) then
            return true
        end
    end
    return not smbResetSameSequence(baseline.mods, smbResetReadJavaList(activeMods:getMods())) or
        not smbResetSameSequence(baseline.maps, smbResetReadJavaList(activeMods:getMapOrder()))
end

local function smbResetFocusModal(selector, modal)
    modal:setAlwaysOnTop(true)
    modal:addToUIManager()
    modal:bringToTop()
    if selector and selector.joyfocus then
        modal.prevFocus = selector
        selector.joyfocus.focus = modal
        updateJoypadFocus(selector.joyfocus)
    end
end

local function smbResetConfirmCallback(selector, button)
    if not selector or not button or button.internal ~= "YES" then
        return
    end
    selector:setVisible(false)
    getCore():ResetLua("default", "Force")
end

function SMBManager.smbModalPrerenderCentered(modal)
    modal:drawRect(0, 0, modal.width, modal.height, modal.backgroundColor.a, modal.backgroundColor.r, modal.backgroundColor.g, modal.backgroundColor.b)
    modal:drawRectBorder(0, 0, modal.width, modal.height, modal.borderColor.a, modal.borderColor.r, modal.borderColor.g, modal.borderColor.b)
    local lineY = SMB_MANAGER_RESET_TEXT_TOP
    local lines = modal.smbWrappedLines
        or SMBManager.smbModalWrap(tostring(modal.text),
            math.max(1, modal.width - SMB_MANAGER_RESET_TEXT_PADDING * 2))
    for _, line in ipairs(lines) do
        modal:drawTextCentre(line, modal.width / 2, lineY, 1, 1, 1, 1, UIFont.Small)
        lineY = lineY + SMB_MANAGER_RESET_FONT_HGT
    end
end

local function smbModalUtf8End(text, index)
    local first = string.byte(text, index) or 0
    local size = 1
    if first >= 240 then
        size = 4
    elseif first >= 224 then
        size = 3
    elseif first >= 192 then
        size = 2
    end
    return math.min(#text, index + size - 1)
end

local function smbModalSplitToken(token, maximumWidth, lines)
    local current = ""
    local index = 1
    while index <= #token do
        local finish = smbModalUtf8End(token, index)
        local part = string.sub(token, index, finish)
        local candidate = current .. part
        if current ~= "" and getTextManager():MeasureStringX(
                UIFont.Small, candidate) > maximumWidth then
            lines[#lines + 1] = current
            current = part
        else
            current = candidate
        end
        index = finish + 1
    end
    return current
end

local function smbModalClampLines(lines, maximumLines)
    if #lines <= maximumLines then
        return lines
    end
    local visible = {}
    if maximumLines <= 1 then
        visible[1] = "..."
        return visible
    end
    local last = #lines
    while last > 1 and lines[last] == "" do
        last = last - 1
    end
    if maximumLines == 2 then
        visible[1] = lines[1]
        visible[2] = lines[last]
        return visible
    end
    for index = 1, maximumLines - 2 do
        visible[#visible + 1] = lines[index]
    end
    visible[#visible + 1] = "..."
    visible[#visible + 1] = lines[last]
    return visible
end

function SMBManager.smbModalWrap(text, maximumWidth)
    local normalized = tostring(text or "")
    normalized = string.gsub(normalized, "<br%s*/>", "\n")
    normalized = string.gsub(normalized, "<br%s*>", "\n")
    maximumWidth = math.max(1, maximumWidth or 1)
    local lines = {}
    for raw in string.gmatch(normalized .. "\n", "(.-)\n") do
        if raw == "" then
            lines[#lines + 1] = ""
        else
            local current = ""
            for word in string.gmatch(raw, "%S+") do
                local candidate = current == "" and word
                    or current .. " " .. word
                if getTextManager():MeasureStringX(
                        UIFont.Small, candidate) <= maximumWidth then
                    current = candidate
                else
                    if current ~= "" then
                        lines[#lines + 1] = current
                        current = ""
                    end
                    if getTextManager():MeasureStringX(
                            UIFont.Small, word) > maximumWidth then
                        current = smbModalSplitToken(word, maximumWidth, lines)
                    else
                        current = word
                    end
                end
            end
            lines[#lines + 1] = current
        end
    end
    return lines
end

function SMBManager.smbModalMeasure(text)
    local screenWidth = math.max(1, getCore():getScreenWidth())
    local screenHeight = math.max(1, getCore():getScreenHeight())
    local maximumWidth = math.max(1, screenWidth - 20)
    local minimumWidth = math.min(SMB_MANAGER_RESET_MIN_WIDTH, maximumWidth)
    local textWidth = math.max(1,
        maximumWidth - SMB_MANAGER_RESET_TEXT_PADDING * 2)
    local lines = SMBManager.smbModalWrap(text, textWidth)
    local maximumHeight = math.max(1, screenHeight - 20)
    local maximumLines = math.max(1, math.floor((maximumHeight
        - SMB_MANAGER_RESET_TEXT_TOP - SMB_MANAGER_RESET_BUTTON_BAND)
        / SMB_MANAGER_RESET_FONT_HGT))
    lines = smbModalClampLines(lines, maximumLines)
    local widest = minimumWidth
    for _, line in ipairs(lines) do
        local lineWidth = getTextManager():MeasureStringX(UIFont.Small, line)
            + SMB_MANAGER_RESET_TEXT_PADDING * 2
        if lineWidth > widest then
            widest = lineWidth
        end
    end
    local height = SMB_MANAGER_RESET_TEXT_TOP
        + #lines * SMB_MANAGER_RESET_FONT_HGT
        + SMB_MANAGER_RESET_BUTTON_BAND
    return math.floor(math.min(widest, maximumWidth)),
        math.floor(math.min(height, maximumHeight)), lines
end

local function smbResetShowMessage(selector, text, confirmation)
    local width, height, lines = SMBManager.smbModalMeasure(text)
    local callback = confirmation and smbResetConfirmCallback or nil
    local modal = ISModalDialog:new(
        math.floor((getCore():getScreenWidth() - width) / 2),
        math.floor((getCore():getScreenHeight() - height) / 2),
        width,
        height,
        text,
        confirmation == true,
        selector,
        callback
    )
    modal:initialise()
    modal.smbWrappedLines = lines
    modal.prerender = SMBManager.smbModalPrerenderCentered
    smbResetFocusModal(selector, modal)
end

local function smbResetPressed(selector)
    if SMBManager.smbWorkshopQueryIsRunning and SMBManager.smbWorkshopQueryIsRunning() then
        smbResetShowMessage(selector, getText("UI_SMB_Manager_WorkshopOperationPending"), false)
        return
    end
    if smbResetHasPendingChanges(selector) then
        smbResetShowMessage(selector, getText("UI_SMB_Manager_ResetLuaPending"), false)
        return
    end
    smbResetShowMessage(selector, getText("UI_SMB_Manager_ResetLuaConfirm"), true)
end

local function smbResetRemoveFromJoypad(selector, button)
    for _, row in ipairs(selector.joypadButtonsY or {}) do
        for index = #row, 1, -1 do
            if row[index] == button then
                table.remove(row, index)
            end
        end
    end
    for index = #(selector.allJoypadButtons or {}), 1, -1 do
        if selector.allJoypadButtons[index] == button then
            table.remove(selector.allJoypadButtons, index)
        end
    end
end

local function smbResetAttachToJoypad(selector)
    local button = selector.smbResetLuaButton
    if not button or not selector.helpButton then
        return
    end
    smbResetRemoveFromJoypad(selector, button)
    for _, row in ipairs(selector.joypadButtonsY or {}) do
        for index, candidate in ipairs(row) do
            if candidate == selector.helpButton then
                table.insert(row, index, button)
                selector.allJoypadButtons[#selector.allJoypadButtons + 1] = button
                return
            end
        end
    end
end

function SMBManager.smbResetPosition(selector)
    local button = selector and selector.smbResetLuaButton or nil
    local helpButton = selector and selector.helpButton or nil
    if not button or not helpButton then
        return
    end
    button:setX(helpButton:getX() - button:getWidth() - SMB_MANAGER_RESET_SPACING)
    button:setY(helpButton:getY())
    smbResetAttachToJoypad(selector)
end

function SMBManager.smbResetEnhance(selector)
    if not selector or not selector.helpButton then
        return
    end
    if not selector.smbResetLuaButton then
        local text = getText("UI_ResetLua")
        local width = getTextManager():MeasureStringX(UIFont.Small, text) + SMB_MANAGER_RESET_SPACING * 2
        local button = ISButton:new(0, 0, width, SMB_MANAGER_RESET_BUTTON_HGT, text, selector, smbResetPressed)
        button.internal = "SMB_RESET_LUA"
        button:initialise()
        button:instantiate()
        button:setFont(UIFont.Small)
        button:ignoreWidthChange()
        button:ignoreHeightChange()
        button.borderColor = {r = 0.2, g = 0.8, b = 1.0, a = 1.0}
        button.textColor = {r = 0.2, g = 0.8, b = 1.0, a = 1.0}
        button:setBackgroundColorMouseOverRGBA(0.2, 0.8, 1.0, 0.25)
        button:setAnchorLeft(false)
        button:setAnchorRight(true)
        button:setAnchorTop(true)
        button:setAnchorBottom(false)
        button:setTooltip(getText("UI_SMB_Manager_ResetLuaTooltip"))
        selector:addChild(button)
        selector.smbResetLuaButton = button
    end
    local supported = smbResetSupportsContext(selector)
    selector.smbResetLuaButton:setVisible(supported)
    selector.smbResetLuaButton.enable = supported
    if supported and not selector.smbResetBaseline then
        SMBManager.smbResetRefreshBaseline(selector)
    end
    SMBManager.smbResetPosition(selector)
end
