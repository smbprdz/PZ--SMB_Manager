--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

if type(isServer) == "function" and isServer() then return end
require "SMB_Manager/SMB_ManagerStorage"
require "ISUI/ISButton"
require "ISUI/ISTextEntryBox"
require "ISUI/ISPanelJoypad"
require "ISUI/ISRichTextPanel"
require "OptionScreens/ServerSettingsScreen"
require "SMB_Manager/Server/SMB_ManagerServerViewModel"

SMBManager = SMBManager or {} -- Shared client namespace for the ModSelector extension.

local SMB_MANAGER_SEND_FILE = "SMB_Manager_Destination.ini" -- Per machine destination, never shipped with the mod.
local SMB_MANAGER_SEND_BRIDGE = "smbManagerDeploySettings" -- Runtime entry point that performs the transfer.
local SMB_MANAGER_SEND_SPACING = 10 -- Same gap the vanilla action column uses between its buttons.
local SMB_MANAGER_SEND_FONT_HGT = getTextManager():getFontHeight(UIFont.Small) -- Current small-font height.
local SMB_MANAGER_SEND_FIELDS = {"label", "host", "user", "port", "path", "restart"} -- Order the form renders and persists.
local SMB_MANAGER_SEND_LIMITS = {label = 128, host = 253, user = 64, port = 5, path = 512, restart = 4096} -- Maximum bytes accepted from the local destination file.
local SMB_MANAGER_SEND_RESTART_BRIDGE = "smbManagerRestartServer" -- Runtime entry point that runs the declared restart command.
local SMB_MANAGER_SEND_PREVIEW_BRIDGE = "smbManagerPreviewSettings" -- Runtime entry point that reports what a send would replace.
local SMB_MANAGER_SEND_DEFAULT_PORT = "22" -- Standard SSH port offered when the operator leaves it blank.
local SMB_MANAGER_SEND_DESTINATION = nil -- Destination loaded from disk, nil when none is configured.
local SMB_MANAGER_SEND_PAGE_TYPE = "Page1" -- Vanilla profile list page that owns the action column.
local SMB_MANAGER_SEND_PENDING = nil -- Page waiting for the deferred transfer, so the button can repaint first.
local SMB_MANAGER_SEND_DELAY = 0 -- Frames still owed before the transfer, so the repainted button is actually drawn.
local SMB_MANAGER_SEND_TREE_DEPTH = 8 -- How deep the screen tree is walked to locate that page.

local function smbSendValidDestination(destination)
    if type(destination) ~= "table" then
        return false
    end
    for _, key in ipairs(SMB_MANAGER_SEND_FIELDS) do
        local value = tostring(destination[key] or "")
        if #value > SMB_MANAGER_SEND_LIMITS[key]
                or string.find(value, "[%z\1-\31\127]") then
            return false
        end
    end
    return destination.host ~= "" and destination.user ~= ""
        and destination.path ~= ""
end

local function smbSendLoad()
    local reader = SMBManagerStorage.smbReader(SMB_MANAGER_SEND_FILE)
    if not reader then
        return
    end
    local found = {}
    local invalid = false
    local count = 0
    local line = reader:readLine()
    while line do
        count = count + 1
        if count > 16 or #line > 8192 then
            invalid = true
            break
        end
        local key, value = string.match(line, "^([a-z]+)=(.*)$")
        if key and SMB_MANAGER_SEND_LIMITS[key] and found[key] == nil then
            found[key] = value
        elseif line ~= "" then
            invalid = true
            break
        end
        line = reader:readLine()
    end
    reader:close()
    if not invalid and smbSendValidDestination(found) then
        SMB_MANAGER_SEND_DESTINATION = found
    end
end

local function smbSendStore(destination)
    if not smbSendValidDestination(destination) then
        return false
    end
    local writer = SMBManagerStorage.smbWriter(SMB_MANAGER_SEND_FILE)
    if not writer then
        return false
    end
    for _, key in ipairs(SMB_MANAGER_SEND_FIELDS) do
        writer:write(key .. "=" .. tostring(destination[key] or "") .. "\r\n")
    end
    writer:close()
    SMB_MANAGER_SEND_DESTINATION = destination
    return true
end

local function smbSendDescribe(destination)
    local description = tostring(destination.user or "") .. "@"
        .. tostring(destination.host or "")
        .. ":" .. tostring(destination.path or "")
    if destination.label and destination.label ~= "" then
        description = tostring(destination.label) .. " (" .. description .. ")"
    end
    if #description > 96 then
        return string.sub(description, 1, 93) .. "..."
    end
    return description
end

function SMBManager.smbSendMessage(owner, text, callback)
    local width, height, lines = SMBManager.smbModalMeasure(text)
    local modal = ISModalDialog:new(
        math.floor((getCore():getScreenWidth() - width) / 2),
        math.floor((getCore():getScreenHeight() - height) / 2),
        width, height, text, false, owner, callback
    )
    modal:initialise()
    modal.smbWrappedLines = lines
    modal.prerender = SMBManager.smbModalPrerenderCentered
    modal:setAlwaysOnTop(true)
    modal:addToUIManager()
    modal:bringToTop()
end

function SMBManager.smbSendPerform(page)
    local destination = SMB_MANAGER_SEND_DESTINATION
    if not destination then
        return
    end
    local profile = page.smbSendPreviewProfile
        or SMBManager.smbSendSelectedProfile(page)
    page.smbSendPreviewProfile = nil
    if not profile then
        SMBManager.smbSendMessage(page, getText("UI_SMB_Manager_SendNoProfile"))
        return
    end
    local reached, manager = pcall(getServerSettingsManager)
    local asked, folder = false, nil
    if reached and manager then
        asked, folder = pcall(manager.getSettingsFolder, manager)
    end
    if not asked or not folder then
        SMBManager.smbSendMessage(page, getText("UI_SMB_Manager_SendFailed", "settings_folder"))
        return
    end
    local sent, payload = SMBManager.smbRuntimeInvoke(
        SMB_MANAGER_SEND_BRIDGE,
        tostring(folder),
        profile,
        tostring(destination.host or ""),
        tostring(destination.user or ""),
        tostring(destination.port or SMB_MANAGER_SEND_DEFAULT_PORT),
        tostring(destination.path or "")
    )
    if not sent and payload == "runtime_unavailable" then
        SMBManager.smbSendMessage(page, getText("UI_SMB_Manager_SendNoRuntime"))
        print("SMB Manager: send bridge missing name=" .. SMB_MANAGER_SEND_BRIDGE .. ".")
        return
    end
    if not sent then
        SMBManager.smbSendMessage(page, getText("UI_SMB_Manager_SendFailed", tostring(payload)))
        print("SMB Manager: send failed detail=" .. tostring(payload) .. ".")
        return
    end
    print("SMB Manager: send done profile=" .. profile .. " detail=" .. tostring(payload) .. ".")
    local command = destination.restart
    if not command or command == "" then
        SMBManager.smbSendMessage(page, getText("UI_SMB_Manager_SendDone", profile, tostring(payload)), SMBManager.smbSendLeave)
        return
    end
    local restarted, detail = SMBManager.smbRuntimeInvoke(
        SMB_MANAGER_SEND_RESTART_BRIDGE,
        tostring(destination.host or ""), tostring(destination.user or ""),
        tostring(destination.port or SMB_MANAGER_SEND_DEFAULT_PORT), tostring(command)
    )
    if not restarted then
        print("SMB Manager: send ok but restart failed detail=" .. tostring(detail) .. ".")
        SMBManager.smbSendMessage(page, getText("UI_SMB_Manager_SendDoneNoRestart", profile, tostring(payload), tostring(detail)), SMBManager.smbSendLeave)
        return
    end
    print("SMB Manager: send and restart done profile=" .. profile .. ".")
    SMBManager.smbSendMessage(page, getText("UI_SMB_Manager_SendDoneRestarted", profile, tostring(payload)), SMBManager.smbSendLeave)
end

function SMBManager.smbSendConfirmed(page, button)
    if not button or button.internal ~= "YES" then
        page.smbSendPreviewProfile = nil
        return
    end
    if page.smbSendButton then
        page.smbSendButton:setTitle(getText("UI_SMB_Manager_SendWorking"))
        page.smbSendButton.enable = false
    end
    SMB_MANAGER_SEND_PENDING = page
    SMB_MANAGER_SEND_DELAY = 2
end

function SMBManager.smbSendTick()
    local page = SMB_MANAGER_SEND_PENDING
    if not page then
        return
    end
    if SMB_MANAGER_SEND_DELAY > 0 then
        SMB_MANAGER_SEND_DELAY = SMB_MANAGER_SEND_DELAY - 1
        return
    end
    SMB_MANAGER_SEND_PENDING = nil
    local ran, failure = pcall(SMBManager.smbSendPerform, page)
    if page.smbSendButton then
        page.smbSendButton:setTitle(getText("UI_SMB_Manager_SendButton"))
        page.smbSendButton.enable = true
    end
    if not ran then
        print("SMB Manager: send tick failed detail=" .. tostring(failure) .. ".")
        SMBManager.smbSendMessage(page,
            getText("UI_SMB_Manager_SendFailed", tostring(failure)))
    end
end

function SMBManager.smbSendLeave(page, button)
    if type(page.onButtonBack) == "function" then
        pcall(page.onButtonBack, page)
    end
    local screen = MainScreen and MainScreen.instance or nil
    if not screen or not screen.multiplayer then
        return
    end
    pcall(SMBManager.smbSendOpenMultiplayer, screen)
end

function SMBManager.smbSendOpenMultiplayer(screen)
    for _, child in pairs(screen.childrenInOrder or screen.children or {}) do
        if child ~= screen.multiplayer and child ~= screen.bottomPanel
                and type(child.setVisible) == "function" then
            pcall(child.setVisible, child, false)
        end
    end
    screen:setVisible(true)
    screen.bottomPanel:setVisible(false)
    screen.multiplayer:setVisible(true)
    screen.multiplayer:requestServerList()
end

function SMBManager.smbSendSelectedProfile(page)
    local item = page.listbox and page.listbox.items[page.listbox.selected] or nil
    if not item then
        return nil
    end
    if item.item and type(item.item.getName) == "function" then
        local named, name = pcall(item.item.getName, item.item)
        if named and name then
            return tostring(name)
        end
    end
    return item.text and tostring(item.text) or nil
end

function SMBManager.smbSendFormSave(form)
    local destination = {}
    for _, key in ipairs(SMB_MANAGER_SEND_FIELDS) do
        destination[key] = form.smbEntries[key]:getInternalText()
    end
    if destination.port == "" then
        destination.port = SMB_MANAGER_SEND_DEFAULT_PORT
    end
    if destination.host == "" or destination.user == ""
            or destination.path == "" then
        SMBManager.smbSendMessage(form,
            getText("UI_SMB_Manager_SendFormIncomplete"))
        return
    end
    if not smbSendValidDestination(destination) then
        SMBManager.smbSendMessage(form,
            getText("UI_SMB_Manager_SendFormInvalid"))
        return
    end
    if not smbSendStore(destination) then
        SMBManager.smbSendMessage(form, getText("UI_SMB_Manager_SendFailed", "write"))
        return
    end
    form:setVisible(false)
    form:removeFromUIManager()
    if form.smbOwnerPage then
        SMBManager.smbSendPreviewPressed(form.smbOwnerPage)
    end
end

function SMBManager.smbSendFormCancel(form)
    form:setVisible(false)
    form:removeFromUIManager()
end

function SMBManager.smbSendOpenForm(page)
    local layout = SMBManager.ServerView.smbFormLayout(
        getCore():getScreenWidth(), getCore():getScreenHeight(),
        SMB_MANAGER_SEND_FONT_HGT, #SMB_MANAGER_SEND_FIELDS)
    local width = layout.width
    local height = layout.height
    local form = ISPanelJoypad:new(
        math.floor((getCore():getScreenWidth() - width) / 2),
        math.floor((getCore():getScreenHeight() - height) / 2),
        width, height
    )
    form:initialise()
    form:instantiate()
    form.backgroundColor = {r = 0, g = 0, b = 0, a = 0.9}
    form.borderColor = {r = 1, g = 1, b = 1, a = 0.2}
    form.smbEntries = {}
    form.smbOwnerPage = page

    local title = ISLabel:new(layout.padding, layout.padding,
        SMB_MANAGER_SEND_FONT_HGT,
        getText("UI_SMB_Manager_SendFormTitle"), 1, 1, 1, 1, UIFont.Medium, true)
    title:initialise()
    form:addChild(title)

    local body = ISPanelJoypad:new(layout.padding, layout.bodyY,
        layout.bodyWidth, layout.bodyHeight)
    body:initialise()
    body:instantiate()
    body.background = false
    body.borderColor = {r = 1, g = 1, b = 1, a = 0}
    body:setScrollChildren(true)
    body:addScrollBars()
    form:addChild(body)
    form.smbBody = body

    local intro = ISRichTextPanel:new(0, 0,
        math.max(1, layout.bodyWidth - 17), 100)
    intro.background = false
    intro.autosetheight = true
    intro:initialise()
    body:addChild(intro)
    intro:setText(getText("UI_SMB_Manager_SendFormIntro"))
    intro:paginate()

    local cursor = intro:getHeight() + layout.gap
    local stored = SMB_MANAGER_SEND_DESTINATION or {}
    for _, key in ipairs(SMB_MANAGER_SEND_FIELDS) do
        local caption = ISLabel:new(0, cursor + 4,
            SMB_MANAGER_SEND_FONT_HGT,
            getText("UI_SMB_Manager_SendField_" .. key), 1, 1, 1, 1, UIFont.Small, true)
        caption:initialise()
        body:addChild(caption)
        local entry = ISTextEntryBox:new("", layout.fieldX,
            cursor + layout.entryOffset,
            layout.fieldWidth, layout.rowHeight)
        entry:initialise()
        entry:instantiate()
        entry:setText(tostring(stored[key] or (key == "port" and SMB_MANAGER_SEND_DEFAULT_PORT or "")))
        entry:setTooltip(getText("UI_SMB_Manager_SendHelp_" .. key))
        body:addChild(entry)
        form.smbEntries[key] = entry
        cursor = cursor + layout.fieldStride
    end
    body:setScrollHeight(math.max(1, cursor - layout.gap))

    local buttonY = height - layout.padding - layout.buttonHeight
    local cancel = ISButton:new(layout.padding, buttonY,
        layout.buttonWidth, layout.buttonHeight,
        getText("UI_btn_cancel"), form, SMBManager.smbSendFormCancel)
    cancel.internal = "CANCEL"
    cancel:initialise()
    cancel:enableCancelColor()
    form:addChild(cancel)

    local save = ISButton:new(width - layout.padding - layout.buttonWidth,
        buttonY, layout.buttonWidth, layout.buttonHeight,
        getText("UI_btn_save"), form, SMBManager.smbSendFormSave)
    save.internal = "SAVE"
    save:initialise()
    form:addChild(save)

    form:setAlwaysOnTop(true)
    form:addToUIManager()
    form:bringToTop()
end

function SMBManager.smbSendPressed(page)
    getSoundManager():playUISound("UIActivateMainMenuItem")
    SMBManager.smbSendOpenForm(page)
end

function SMBManager.smbSendPreviewPressed(page)
    if not SMB_MANAGER_SEND_DESTINATION then
        return
    end
    local profile = SMBManager.smbSendSelectedProfile(page)
    if not profile then
        SMBManager.smbSendMessage(page, getText("UI_SMB_Manager_SendNoProfile"))
        return
    end
    local text, previewFailure = SMBManager.smbSendPreviewText(profile)
    if not text then
        SMBManager.smbSendMessage(page,
            getText("UI_SMB_Manager_SendPreviewFailed",
                tostring(previewFailure or "preview_unavailable")))
        return
    end
    page.smbSendPreviewProfile = profile
    local width, height, lines = SMBManager.smbModalMeasure(text)
    local modal = ISModalDialog:new(
        math.floor((getCore():getScreenWidth() - width) / 2),
        math.floor((getCore():getScreenHeight() - height) / 2),
        width, height, text, true, page, SMBManager.smbSendConfirmed
    )
    modal:initialise()
    modal.smbWrappedLines = lines
    modal.prerender = SMBManager.smbModalPrerenderCentered
    modal:setAlwaysOnTop(true)
    modal:addToUIManager()
    modal:setCapture(true)
    modal:bringToTop()
end

function SMBManager.smbSendPreviewText(profile)
    local destination = SMB_MANAGER_SEND_DESTINATION
    if not destination then
        return nil, "destination_unavailable"
    end
    local target = smbSendDescribe(destination)
    local reached, manager = pcall(getServerSettingsManager)
    local asked, folder = false, nil
    if reached and manager then
        asked, folder = pcall(manager.getSettingsFolder, manager)
    end
    if not asked or not folder then
        return nil, "settings_folder_unavailable"
    end
    local read, payload = SMBManager.smbRuntimeInvoke(
        SMB_MANAGER_SEND_PREVIEW_BRIDGE,
        tostring(folder), profile,
        tostring(destination.host or ""), tostring(destination.user or ""),
        tostring(destination.port or SMB_MANAGER_SEND_DEFAULT_PORT),
        tostring(destination.path or "")
    )
    if not read then
        print("SMB Manager: preview unavailable detail=" .. tostring(payload) .. ".")
        return nil, payload
    end
    local decision = SMBManager.ServerView.smbClassify(read, payload)
    if not decision.allowed then
        return nil, decision.reason
    end
    if decision.verdict == "new" then
        return getText("UI_SMB_Manager_SendConfirmNew", profile, target)
            .. SMBManager.smbSendRestartNotice()
    end
    if decision.verdict == "danger" then
        print("SMB Manager: preview danger losing=" .. decision.losing .. ".")
        return getText("UI_SMB_Manager_SendConfirmDanger", profile, target,
            tostring(decision.changed), decision.losing)
            .. "\n\n" .. getText("UI_SMB_Manager_SendOverlayNotice")
            .. SMBManager.smbSendRestartNotice()
    end
    local base = getText("UI_SMB_Manager_SendConfirmSafe", profile, target,
        tostring(decision.changed))
    return base .. "\n\n" .. getText("UI_SMB_Manager_SendOverlayNotice")
        .. SMBManager.smbSendRestartNotice()
end

function SMBManager.smbSendRestartNotice()
    local destination = SMB_MANAGER_SEND_DESTINATION
    if not destination or not destination.restart or destination.restart == "" then
        return ""
    end
    return "\n\n" .. getText("UI_SMB_Manager_SendWillRestart")
end

function SMBManager.smbSendInject(page)
    if page.smbSendButton or page.smbSendFailed or not page.buttonDelete then
        return
    end
    local anchor = page.buttonDelete
    local button = ISButton:new(
        anchor:getX(),
        anchor:getBottom() + SMB_MANAGER_SEND_SPACING,
        anchor:getWidth(),
        anchor:getHeight(),
        getText("UI_SMB_Manager_SendButton"),
        page,
        SMBManager.smbSendPressed
    )
    button.internal = "SMB_SERVER_SEND"
    button:initialise()
    button:setAnchorLeft(true)
    button:setAnchorTop(false)
    button:setAnchorBottom(false)
    button.borderColor = {r = 1, g = 1, b = 1, a = 0.2}
    button:setFont(UIFont.Medium)
    button:setTooltip(getText("UI_SMB_Manager_SendTooltip"))
    page:addChild(button)
    page.smbSendButton = button
    if type(page.insertNewLineOfButtons) == "function" then
        pcall(page.insertNewLineOfButtons, page, button)
    end
end

function SMBManager.smbSendPosition(page)
    local button = page and page.smbSendButton or nil
    local anchor = page and page.buttonDelete or nil
    if not button or not anchor then
        return
    end
    button:setX(anchor:getX())
    button:setY(anchor:getBottom() + SMB_MANAGER_SEND_SPACING)
    button:setWidth(anchor:getWidth())
    button:setHeight(anchor:getHeight())
end

function SMBManager.smbSendCollect(node, depth, found)
    if not node or depth > SMB_MANAGER_SEND_TREE_DEPTH then
        return
    end
    if node.Type == SMB_MANAGER_SEND_PAGE_TYPE and node.buttonDelete and node.listbox then
        found[#found + 1] = node
    end
    local children = node.childrenInOrder or node.children
    if type(children) ~= "table" then
        return
    end
    for _, child in pairs(children) do
        SMBManager.smbSendCollect(child, depth + 1, found)
    end
end

function SMBManager.smbSendPrerender(screen)
    local found = {}
    local walked = pcall(SMBManager.smbSendCollect, screen, 0, found)
    if walked then
        for _, page in ipairs(found) do
            local built, failure = pcall(SMBManager.smbSendInject, page)
            if not built then
                page.smbSendFailed = true
                print("SMB Manager: send button failed detail=" .. tostring(failure) .. ".")
            else
                SMBManager.smbSendPosition(page)
            end
        end
    end
    screen.smbSendBasePrerender(screen)
end

function SMBManager.smbSendAboutToShow(screen)
    SMBManager.smbSendOriginalAboutToShow(screen)
    if not screen.smbSendBasePrerender then
        screen.smbSendBasePrerender = screen.prerender or ISPanelJoypad.prerender
        screen.prerender = SMBManager.smbSendPrerender
    end
end

function SMBManager.smbSendEnhance()
    if not ServerSettingsScreen or ServerSettingsScreen.smbSendPatched then
        return
    end
    if type(ServerSettingsScreen.aboutToShow) ~= "function" then
        return
    end
    SMBManager.smbSendOriginalAboutToShow = ServerSettingsScreen.aboutToShow
    ServerSettingsScreen.aboutToShow = SMBManager.smbSendAboutToShow
    ServerSettingsScreen.smbSendPatched = true
end

smbSendLoad()
SMBManager.smbSendEnhance()
Events.OnPreUIDraw.Add(SMBManager.smbSendTick)
