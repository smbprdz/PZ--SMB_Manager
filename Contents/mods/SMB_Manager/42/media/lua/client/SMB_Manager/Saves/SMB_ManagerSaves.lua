--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

require "ISUI/ISButton"
require "ISUI/ISLabel"
require "ISUI/ISModalDialog"
require "OptionScreens/LoadGameScreen"
require "SMB_Manager/SMB_ManagerRuntime"

SMBManager = SMBManager or {} -- Shared client namespace for the ModSelector extension.

local SMB_MANAGER_UI_BORDER_SPACING = 10 -- Vanilla spacing used by the load screen footer.
local SMB_MANAGER_FONT_HGT_SMALL = getTextManager():getFontHeight(UIFont.Small) -- Vanilla small font metric.
local SMB_MANAGER_BUTTON_HGT = SMB_MANAGER_FONT_HGT_SMALL + 6 -- Vanilla footer button height.
local SMB_MANAGER_JOYPAD_TEX_SIZE = 32 -- Vanilla joypad glyph reserve used by the load screen footer.
local SMB_MANAGER_BUTTON_PADDING = SMB_MANAGER_JOYPAD_TEX_SIZE + SMB_MANAGER_UI_BORDER_SPACING * 2 -- Vanilla footer button padding.
local SMB_MANAGER_BOX_SIZE = 14 -- Checkbox side used on each save row.
local SMB_MANAGER_BOX_LEFT = 8 -- Left margin of the checkbox inside the row.
local SMB_MANAGER_BOX_HIT_PAD = 6 -- Extra click tolerance around the drawn checkbox.
local SMB_MANAGER_ROW_TEXT_X = 40 -- Text column, shifted from the vanilla 20 to clear the checkbox.
local SMB_MANAGER_FONT_HGT_NEWLARGE = getTextManager():getFontHeight(UIFont.NewLarge) -- Metric of the save name font.
local SMB_MANAGER_FONT_HGT_NEWSMALL = getTextManager():getFontHeight(UIFont.NewSmall) -- Metric of the game mode font.
local SMB_MANAGER_DEAD_INSET = 24 -- Vanilla inset of the dead-character marker from the row right edge.
local SMB_MANAGER_MODE_INSET = 30 -- Right inset of the game mode when the row has no dead marker.
local SMB_MANAGER_MODE_INSET_DEAD = 70 -- Right inset of the game mode when the dead marker occupies the edge.
local SMB_MANAGER_TICK_TEXTURE = getTexture("media/ui/inventoryPanes/Tickbox_Tick.png") -- Vanilla checkbox tick.
local SMB_MANAGER_GHC = getCore():getGoodHighlitedColor() -- Vanilla positive highlight color.
local SMB_MANAGER_PROMPT_MAX_NAMES = 12 -- Save names listed before the prompt summarizes the remainder.
local SMB_MANAGER_CONTINUE_SAVE = nil -- Vanilla load entry used after persistence recovery.

local function smbSavesRefuse(text)
    local width, height, lines = 460, 160, nil
    if type(SMBManager.smbModalMeasure) == "function" then
        width, height, lines = SMBManager.smbModalMeasure(text)
    end
    local modal = ISModalDialog:new(math.floor((getCore():getScreenWidth() - width) / 2),
        math.floor((getCore():getScreenHeight() - height) / 2), width, height, text, false, nil, nil)
    modal:initialise()
    if lines and type(SMBManager.smbModalPrerenderCentered) == "function" then
        modal.smbWrappedLines = lines
        modal.prerender = SMBManager.smbModalPrerenderCentered
    end
    modal:addToUIManager()
    modal:setAlwaysOnTop(true)
end

local function smbSavesContinueAfterRecovery(gameMode, saveName)
    local called, status = false, "runtime_unavailable"
    if type(smbManagerBackupStatus) == "function" then
        called, status = pcall(smbManagerBackupStatus)
    end
    if called and status == "ready" then
        SMBManager.smbRestoreMarkClear()
        return SMB_MANAGER_CONTINUE_SAVE(gameMode, saveName)
    end
    if called and type(status) == "string" and string.sub(status, 1, 6) == "error:" then
        smbSavesRefuse(getText("UI_SMB_Manager_SavesRecoveryBlocked", status))
        return
    end
    if SMBManager.smbRestoreMarkMatches(gameMode, saveName) then
        print("SMB Manager: save refused, restore interrupted save=" .. tostring(gameMode) .. "/" .. tostring(saveName) .. ".")
        smbSavesRefuse(getText("UI_SMB_Manager_SavesRestoreInterrupted"))
        return
    end
    print("SMB Manager: save opened without the recovery check reason=" .. tostring(status) .. ".")
    return SMB_MANAGER_CONTINUE_SAVE(gameMode, saveName)
end

local function smbSavesInstallRecoveryGuard()
    if SMB_MANAGER_CONTINUE_SAVE or not MainScreen
            or type(MainScreen.continueLatestSave) ~= "function" then return end
    SMB_MANAGER_CONTINUE_SAVE = MainScreen.continueLatestSave
    MainScreen.continueLatestSave = smbSavesContinueAfterRecovery
end

Events.OnMainMenuEnter.Add(smbSavesInstallRecoveryGuard)

function SMBManager.smbSavesPositionNotice(screen)
    local label = screen and screen.smbSavesNoticeLabel
    if not label or not screen.backButton then
        return
    end
    label:setX(0)
    label:setY(screen.backButton.y - SMB_MANAGER_FONT_HGT_SMALL - 5)
    label:setWidth(screen:getWidth())
    label:setHeight(SMB_MANAGER_FONT_HGT_SMALL + 4)
end

function SMBManager.smbSavesSetNotice(screen, text, failed)
    if not screen then
        return
    end
    if not screen.smbSavesNoticeLabel then
        local label = ISLabel:new(0, 0, SMB_MANAGER_FONT_HGT_SMALL + 4,
            "", 1, 1, 1, 1, UIFont.Small, true)
        label:initialise()
        label:setAnchorLeft(true)
        label:setAnchorRight(true)
        label:setAnchorTop(false)
        label:setAnchorBottom(true)
        screen:addChild(label)
        screen.smbSavesNoticeLabel = label
    end
    local label = screen.smbSavesNoticeLabel
    label:setName(text or "")
    label.textColor = failed == "warning"
        and {r = 0.9, g = 0.75, b = 0.3, a = 1}
        or failed and {r = 1, g = 0.35, b = 0.35, a = 1}
        or {r = 0.45, g = 0.9, b = 0.45, a = 1}
    label:setVisible(text ~= nil and text ~= "")
    SMBManager.smbSavesPositionNotice(screen)
end

local function smbSavesGetState(screen)
    screen.smbSavesSelected = screen.smbSavesSelected or {}
    return screen.smbSavesSelected
end

local function smbSavesIsSelected(screen, item)
    return smbSavesGetState(screen)[item.text] == true
end

local function smbSavesCount(screen)
    local count = 0
    for _ in pairs(smbSavesGetState(screen)) do
        count = count + 1
    end
    return count
end

local function smbSavesSetSelected(screen, item, selected)
    local state = smbSavesGetState(screen)
    state[item.text] = selected and true or nil
end

function SMBManager.smbSavesDrawItem(list, y, item, alt)
    local screen = list.parent
    if SMBManager.smbCopiesIsCopyRow(item) then
        return SMBManager.smbCopiesDrawRow(list, y, item)
    end
    local height = item.height or list.itemheight
    local isMouseOver = list.mouseoverselected == item.index and not list:isMouseOverScrollBar()
    if list.selected == item.index then
        list:drawRect(0, y, list:getWidth(), list.itemheight - 1, 0.3, 0.7, 0.35, 0.15)
    elseif isMouseOver then
        list:drawRect(1, y + 1, list:getWidth() - 2, height - 2, 0.95, 0.05, 0.05, 0.05)
    end
    local mode = getTextOrNull("IGUI_Gametime_" .. item.item.gameMode)
    if not mode then
        mode = item.item.gameMode
    end
    mode = string.upper(mode)
    local modeInset = item.item.playerAlive and SMB_MANAGER_MODE_INSET or SMB_MANAGER_MODE_INSET_DEAD
    local modeX = list:getWidth() - modeInset - getTextManager():MeasureStringX(UIFont.NewSmall, mode)
    list:drawText(mode, modeX, y + (list.itemheight - SMB_MANAGER_FONT_HGT_NEWSMALL) / 2, 0.58, 0.58, 0.58, 0.9, UIFont.NewSmall)
    list:drawText(item.item.saveName, SMB_MANAGER_ROW_TEXT_X, y + (list.itemheight - SMB_MANAGER_FONT_HGT_NEWLARGE) / 2, 0.9, 0.9, 0.9, 0.9, UIFont.NewLarge)
    list:drawRectBorder(0, y, list:getWidth(), list.itemheight - 1, 0.5, list.borderColor.r, list.borderColor.g, list.borderColor.b)
    if not item.item.playerAlive and screen.deadTexture then
        local tex = screen.deadTexture
        list:drawTexture(tex, list:getWidth() - SMB_MANAGER_DEAD_INSET - tex:getWidthOrig(), y + (list.itemheight - tex:getHeightOrig()) / 2, 1, 1, 1, 1)
    end
    list.itemheightoverride[item.text] = list.itemheight
    local endY = y + list.itemheightoverride[item.text]
    local boxX = SMB_MANAGER_BOX_LEFT
    local boxY = y + (height - SMB_MANAGER_BOX_SIZE) / 2
    local selected = smbSavesIsSelected(screen, item)
    list:drawRectBorder(boxX, boxY, SMB_MANAGER_BOX_SIZE, SMB_MANAGER_BOX_SIZE, list.borderColor.a, list.borderColor.r, list.borderColor.g, list.borderColor.b)
    if selected then
        list:drawTextureScaled(SMB_MANAGER_TICK_TEXTURE, boxX + 2, boxY + 2, SMB_MANAGER_BOX_SIZE - 4, SMB_MANAGER_BOX_SIZE - 4, 1, SMB_MANAGER_GHC:getR(), SMB_MANAGER_GHC:getG(), SMB_MANAGER_GHC:getB())
    end
    local mouseX = list:getMouseX()
    local mouseY = list:getMouseY()
    if list.mouseoverselected == item.index and mouseX >= boxX - SMB_MANAGER_BOX_HIT_PAD and mouseX <= boxX + SMB_MANAGER_BOX_SIZE + SMB_MANAGER_BOX_HIT_PAD and mouseY >= boxY - SMB_MANAGER_BOX_HIT_PAD and mouseY <= boxY + SMB_MANAGER_BOX_SIZE + SMB_MANAGER_BOX_HIT_PAD then
        list.smbSavesMouseOverBox = item
    end
    return endY
end

local function smbSavesApplyRange(screen, list, item)
    local anchor = screen.smbSavesRangeAnchor
    if not anchor then
        return false
    end
    local first, last = nil, nil
    for index, candidate in ipairs(list.items) do
        if candidate.text == anchor then
            first = index
        end
        if candidate == item then
            last = index
        end
    end
    if not first or not last then
        return false
    end
    if first > last then
        first, last = last, first
    end
    for index = first, last do
        if not SMBManager.smbCopiesIsCopyRow(list.items[index]) then
            smbSavesSetSelected(screen, list.items[index], true)
        end
    end
    return true
end

function SMBManager.smbSavesListMouseDown(list, x, y)
    local hovered = list.smbSavesMouseOverBox
    list.smbSavesMouseOverBox = nil
    if not hovered or SMBManager.smbCopiesIsCopyRow(hovered) then
        local result = SMBManager.smbSavesOriginalListMouseDown(list, x, y)
        SMBManager.smbCopiesSyncButtons(list.parent)
        return result
    end
    local screen = list.parent
    if isKeyDown(Keyboard.KEY_LSHIFT) or isKeyDown(Keyboard.KEY_RSHIFT) then
        if smbSavesApplyRange(screen, list, hovered) then
            SMBManager.smbSavesRefreshFooter(screen)
            return
        end
    end
    local nextValue = not smbSavesIsSelected(screen, hovered)
    smbSavesSetSelected(screen, hovered, nextValue)
    screen.smbSavesRangeAnchor = nextValue and hovered.text or nil
    SMBManager.smbSavesRefreshFooter(screen)
end

local function smbSavesAllSelected(screen)
    local items = screen.listbox and screen.listbox.items or {}
    local foundSave = false
    for _, item in ipairs(items) do
        if not SMBManager.smbCopiesIsCopyRow(item) then
            foundSave = true
            if not smbSavesIsSelected(screen, item) then
                return false
            end
        end
    end
    return foundSave
end

function SMBManager.smbSavesRefreshFooter(screen)
    if not screen.smbSavesToggleButton then
        return
    end
    if smbSavesAllSelected(screen) then
        screen.smbSavesToggleButton:setTitle(getText("UI_SMB_Manager_SavesClearAll"))
    else
        screen.smbSavesToggleButton:setTitle(getText("UI_SMB_Manager_SavesSelectAll"))
    end
    if SMBManager.smbCopiesSyncButtons then
        SMBManager.smbCopiesSyncButtons(screen)
    end
end

local function smbSavesMeasurePrompt(text)
    return SMBManager.smbModalMeasure(text)
end

local function smbSavesCollectSelected(screen)
    local selected = {}
    for _, item in ipairs(screen.listbox.items or {}) do
        if smbSavesIsSelected(screen, item) and not SMBManager.smbCopiesIsCopyRow(item) then
            selected[#selected + 1] = {folder = item.text, name = item.item and item.item.saveName or item.text}
        end
    end
    return selected
end

local function smbSavesBuildPrompt(selected)
    local lines = {getText("UI_SMB_Manager_SavesDeletePrompt", tostring(#selected)), ""}
    for index = 1, math.min(#selected, SMB_MANAGER_PROMPT_MAX_NAMES) do
        lines[#lines + 1] = selected[index].name
    end
    if #selected > SMB_MANAGER_PROMPT_MAX_NAMES then
        lines[#lines + 1] = getText("UI_SMB_Manager_SavesDeleteMore", tostring(#selected - SMB_MANAGER_PROMPT_MAX_NAMES))
    end
    lines[#lines + 1] = ""
    lines[#lines + 1] = getText("UI_SMB_Manager_SavesDeleteIrreversible")
    return table.concat(lines, "\n")
end

function SMBManager.smbSavesOnDeleteConfirm(screen, button)
    if not button or button.internal ~= "YES" then
        screen:setVisible(true, screen.joyfocus)
        return
    end
    local selected = smbSavesCollectSelected(screen)
    local failed = 0
    for _, entry in ipairs(selected) do
        deleteSave(entry.folder)
        local stillThere = false
        for _, folder in ipairs(getFullSaveDirectoryTable() or {}) do
            if folder == entry.folder then
                stillThere = true
                break
            end
        end
        if stillThere then
            failed = failed + 1
        end
    end
    screen.smbSavesSelected = {}
    screen.smbSavesRangeAnchor = nil
    print("SMB Manager: saves deleted requested=" .. tostring(#selected)
        .. " failed=" .. tostring(failed) .. ".")
    SMBManager.smbSavesSetNotice(screen,
        failed == 0
            and getText("UI_SMB_Manager_SavesDeleteDone", tostring(#selected))
            or getText("UI_SMB_Manager_SavesDeleteFailed", tostring(failed)),
        failed > 0)
    screen:setSaveGamesList()
    SMBManager.smbSavesRefreshFooter(screen)
    if not screen:hasChoices() then
        screen:setVisible(false)
        MainScreen.instance.loadOption:setVisible(false)
        MainScreen.instance.latestSaveOption:setVisible(false)
        MainScreen.instance.soloScreen:setVisible(true, screen.joyfocus)
        return
    end
    screen.listbox.selected = 1
    screen.listbox.joypadListIndex = 1
    screen:setVisible(true, screen.joyfocus)
end

local function smbSavesShowDeletePrompt(screen)
    local selected = smbSavesCollectSelected(screen)
    if #selected == 0 then
        return
    end
    local text = smbSavesBuildPrompt(selected)
    local width, height, lines = smbSavesMeasurePrompt(text)
    screen:setVisible(false)
    local modal = ISModalDialog:new(
        math.floor((getCore():getScreenWidth() - width) / 2),
        math.floor((getCore():getScreenHeight() - height) / 2),
        width,
        height,
        text,
        true,
        screen,
        SMBManager.smbSavesOnDeleteConfirm
    )
    modal:initialise()
    modal.smbWrappedLines = lines
    modal.prerender = SMBManager.smbModalPrerenderCentered
    modal:addToUIManager()
    modal:setCapture(true)
    modal:bringToTop()
    if screen.joyfocus then
        screen.joyfocus.focus = modal
        updateJoypadFocus(screen.joyfocus)
    end
end

local function smbSavesRunBackup(screen)
    local targets = smbSavesCollectSelected(screen)
    if #targets == 0 then
        local current = screen.listbox.items[screen.listbox.selected]
        if not current or SMBManager.smbCopiesIsCopyRow(current) then
            return
        end
        targets = {{folder = current.text, name = current.item and current.item.saveName or current.text}}
    end
    local created = 0
    local failure = nil
    local retentionPending = false
    local statsStale = false
    for _, entry in ipairs(targets) do
        local ok, payload = SMBManager.smbRuntimeBackupCreate(entry.folder)
        if ok then
            created = created + 1
            if type(payload) == "string"
                    and string.find(payload, "retention=pending", 1, true) then
                retentionPending = true
            end
            if type(payload) == "string"
                    and string.find(payload, "stats_stale", 1, true) then
                statsStale = true
            end
        else
            failure = failure or payload
        end
    end
    print("SMB Manager: saves backup requested=" .. tostring(#targets) .. " created=" .. tostring(created) .. " failure=" .. tostring(failure) .. ".")
    SMBManager.smbSavesSetNotice(screen,
        getText(failure and "UI_SMB_Manager_SavesBackupFailed"
            or statsStale and "UI_SMB_Manager_SavesBackupStatsStale"
            or retentionPending and "UI_SMB_Manager_SavesBackupRetentionPending"
            or "UI_SMB_Manager_SavesBackupDone", tostring(created)),
        failure ~= nil and true
            or (statsStale or retentionPending) and "warning" or false)
    screen:setSaveGamesList()
end

function SMBManager.smbSavesOnFooterClick(screen, button)
    if button.internal == "SMB_SAVES_BACKUP" then
        smbSavesRunBackup(screen)
        return
    end
    if button.internal ~= "SMB_SAVES_TOGGLE" then
        return
    end
    if smbSavesAllSelected(screen) then
        screen.smbSavesSelected = {}
    else
        for _, item in ipairs(screen.listbox.items or {}) do
            if not SMBManager.smbCopiesIsCopyRow(item) then
                smbSavesSetSelected(screen, item, true)
            end
        end
    end
    screen.smbSavesRangeAnchor = nil
    SMBManager.smbSavesRefreshFooter(screen)
end

function SMBManager.smbSavesOnOptionMouseDown(screen, button, x, y)
    if button.internal == "DELETE" and smbSavesCount(screen) > 0 then
        if #smbSavesCollectSelected(screen) > 1 then
            SMBManager.smbSavesSetNotice(screen,
                getText("UI_SMB_Manager_SavesDeleteOneAtATime"), "warning")
            return
        end
        if screen.modal then
            screen.modal:setVisible(false)
            screen.modal = nil
        end
        smbSavesShowDeletePrompt(screen)
        return
    end
    if button.internal == "DELETE"
            and SMBManager.smbCopiesSelectedRow(screen) then
        return
    end
    return screen.smbSavesOriginalDeleteClick(screen, button, x, y)
end

local function smbSavesAddButton(screen, internal, label, anchorX, tooltip)
    local width = SMB_MANAGER_BUTTON_PADDING + getTextManager():MeasureStringX(UIFont.Small, label)
    local button = ISButton:new(anchorX, screen.backButton.y, width, SMB_MANAGER_BUTTON_HGT, label, screen, SMBManager.smbSavesOnFooterClick)
    button.internal = internal
    button:initialise()
    button:instantiate()
    button:setFont(UIFont.Small)
    button:setAnchorLeft(true)
    button:setAnchorTop(false)
    button:setAnchorBottom(true)
    button.borderColor = {r = 1, g = 1, b = 1, a = 0.1}
    button:ignoreWidthChange()
    button:ignoreHeightChange()
    if tooltip then
        button:setTooltip(tooltip)
    end
    screen:addChild(button)
    return button
end

function SMBManager.smbSavesOnPlayClick(screen, button, x, y)
    if SMBManager.smbCopiesRestoreSelected(screen) then
        return
    end
    return screen.smbSavesOriginalPlayClick(screen, button, x, y)
end

function SMBManager.smbSavesSetList(screen)
    local previous = screen.listbox.items[screen.listbox.selected]
    local previousText = previous and previous.text or nil
    local previousParent = SMBManager.smbCopiesIsCopyRow(previous)
        and previous.item.smbCopyOf or nil
    SMBManager.smbSavesOriginalSetList(screen)
    local available = {}
    for _, item in ipairs(screen.listbox.items or {}) do
        if not SMBManager.smbCopiesIsCopyRow(item) then
            available[item.text] = true
        end
    end
    for folder in pairs(smbSavesGetState(screen)) do
        if not available[folder] then
            screen.smbSavesSelected[folder] = nil
        end
    end
    SMBManager.smbCopiesRefreshCache(screen)
    SMBManager.smbCopiesInject(screen)
    if previousText then
        local selected = nil
        local parent = nil
        for index, item in ipairs(screen.listbox.items or {}) do
            if item.text == previousText then
                selected = index
                break
            end
            if previousParent and item.text == previousParent then
                parent = index
            end
        end
        selected = selected or parent
        if selected then
            screen.listbox.selected = selected
            screen.listbox.joypadListIndex = selected
        end
    end
    SMBManager.smbCopiesSyncButtons(screen)
    SMBManager.smbSavesPositionNotice(screen)
end

function SMBManager.smbSavesDisableButtons(screen)
    local originalDisableButtons = SMBManager.smbSavesOriginalDisableButtons
    if type(originalDisableButtons) == "function" then
        originalDisableButtons(screen)
    end
    local syncButtons = SMBManager.smbCopiesSyncButtons
    if type(syncButtons) == "function" then
        syncButtons(screen)
    end
end

function SMBManager.smbSavesEnhance(screen)
    if not screen or screen.smbSavesEnhanced or not screen.backButton or not screen.listbox then
        return
    end
    screen.smbSavesSelected = {}
    screen.smbSavesToggleButton = smbSavesAddButton(screen, "SMB_SAVES_TOGGLE", getText("UI_SMB_Manager_SavesSelectAll"), screen.backButton:getRight() + SMB_MANAGER_UI_BORDER_SPACING, getText("UI_SMB_Manager_SavesSelectTooltip"))
    if SMBManager.smbRuntimeBackupReady and SMBManager.smbRuntimeBackupReady() then
        screen.smbSavesBackupButton = smbSavesAddButton(screen, "SMB_SAVES_BACKUP", getText("UI_SMB_Manager_SavesBackup"), screen.smbSavesToggleButton:getRight() + SMB_MANAGER_UI_BORDER_SPACING, getText("UI_SMB_Manager_SavesBackupTooltip"))
    end
    screen.listbox.doDrawItem = SMBManager.smbSavesDrawItem
    SMBManager.smbSavesOriginalListMouseDown = SMBManager.smbSavesOriginalListMouseDown or screen.listbox.onMouseDown
    screen.listbox.onMouseDown = SMBManager.smbSavesListMouseDown
    if screen.deleteButton then
        screen.smbSavesOriginalDeleteClick = screen.deleteButton.onclick
        screen.deleteButton.onclick = SMBManager.smbSavesOnOptionMouseDown
    end
    if screen.playButton then
        screen.smbSavesOriginalPlayClick = screen.playButton.onclick
        screen.playButton.onclick = SMBManager.smbSavesOnPlayClick
    end
    SMBManager.smbSavesOriginalSetList = SMBManager.smbSavesOriginalSetList or LoadGameScreen.setSaveGamesList
    LoadGameScreen.setSaveGamesList = SMBManager.smbSavesSetList
    SMBManager.smbSavesOriginalDisableButtons = SMBManager.smbSavesOriginalDisableButtons or LoadGameScreen.disableBtn
    LoadGameScreen.disableBtn = SMBManager.smbSavesDisableButtons
    screen.smbSavesEnhanced = true
    SMBManager.smbSavesSetNotice(screen, nil, false)
    SMBManager.smbSavesRefreshFooter(screen)
end
