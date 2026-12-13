--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

if type(isServer) == "function" and isServer() then return end
require "SMB_Manager/SMB_ManagerStorage"
require "ISUI/ISScrollingListBox"
require "ISUI/ISTextEntryBox"
require "ISUI/ISGameSoundVolumeControl"
require "OptionScreens/MainOptions"

SMBManager = SMBManager or {} -- Shared client namespace for the ModSelector extension.

local SMB_MANAGER_AUDIO_LIST_WIDTH = 260 -- Width of the sticky left column, matching the mod options layout.
local SMB_MANAGER_AUDIO_LIST_MAX = 480 -- Widest category rail used on large and ultrawide option panels.
local SMB_MANAGER_AUDIO_LIST_SHARE = 0.28 -- Vanilla-like share reserved for the category rail before its cap.
local SMB_MANAGER_AUDIO_SPACING = 12 -- Gap between the left column and the tree column.
local SMB_MANAGER_AUDIO_TOP = 34 -- Vertical offset of the first widget, matching the mod options layout.
local SMB_MANAGER_AUDIO_SCROLLBAR = 26 -- Right margin kept clear for the page scrollbar.
local SMB_MANAGER_AUDIO_LEFT = 26 -- Left margin mirroring the right one so the columns breathe evenly.
local SMB_MANAGER_AUDIO_FONT_HGT = getTextManager():getFontHeight(UIFont.Small) -- Current small-font height.
local SMB_MANAGER_AUDIO_ROW_HGT = 24 -- Height of one tree row.
local SMB_MANAGER_AUDIO_GAP = 6 -- Vertical rhythm between the left column widgets.
local SMB_MANAGER_AUDIO_ARROW = 14 -- Side of the vanilla expand arrow drawn on a subgroup row.
local SMB_MANAGER_AUDIO_PLAY = 18 -- Side of the preview button drawn on a subgroup row.
local SMB_MANAGER_AUDIO_INDENT = 22 -- Horizontal offset applied to the sounds inside a subgroup.
local SMB_MANAGER_AUDIO_SLIDER = 300 -- Widest volume bar drawn inside a tree row.
local SMB_MANAGER_AUDIO_SLIDER_PAD = 8 -- Horizontal padding of the volume bar, matching the vanilla control.
local SMB_MANAGER_AUDIO_KNOB = 8 -- Width of the volume knob, matching the vanilla control.
local SMB_MANAGER_AUDIO_PERCENT_GAP = 8 -- Distance from the volume bar to its percentage readout.
local SMB_MANAGER_AUDIO_PERCENT_W = 46 -- Column reserved for the percentage readout.
local SMB_MANAGER_AUDIO_MAX_VOLUME = 2 -- Ceiling enforced by GameSound.setUserVolume.
local SMB_MANAGER_AUDIO_UNDRIVEN = {"Aggitation", "Pitch"} -- FMOD parameters the engine preview never sets, so those clips can start silent.
local SMB_MANAGER_AUDIO_MIN_SEARCH = 2 -- Characters required before the search spans every category.
local SMB_MANAGER_AUDIO_STATE_FILE = "SMB_Manager_Audio.ini" -- Remembers the category the operator was last using.
local SMB_MANAGER_AUDIO_SELECTED = nil -- Category restored on the next visit.
local SMB_MANAGER_AUDIO_TREE = {} -- Subgroup tree cached per category.
local SMB_MANAGER_AUDIO_OPEN = {} -- Subgroups the operator left expanded.
local SMB_MANAGER_AUDIO_PROBE = nil -- Whether this build exposes the clip event probe used to grey out mute groups.
local SMB_MANAGER_AUDIO_CLOSED_TEX = getTexture("media/ui/Entity/Icon_ExpandArrow_Closed_48x48.png") -- Vanilla collapsed arrow.
local SMB_MANAGER_AUDIO_OPEN_TEX = getTexture("media/ui/Entity/Icon_ExpandArrow_Open_48x48.png") -- Vanilla expanded arrow.
local SMB_MANAGER_AUDIO_SPEAKER_TEX = getTexture("Icon_Radio_Speaker") -- Vanilla speaker icon used to preview a subgroup.

local function smbAudioFitText(text, font, maxWidth)
    text = tostring(text or "")
    maxWidth = math.max(1, math.floor(maxWidth or 1))
    if getTextManager():MeasureStringX(font, text) <= maxWidth then
        return text
    end
    local suffix = "..."
    local result = ""
    for index = 1, #text do
        local candidate = string.sub(text, 1, index) .. suffix
        if getTextManager():MeasureStringX(font, candidate) > maxWidth then
            break
        end
        result = candidate
    end
    if result ~= "" then
        return result
    end
    return getTextManager():MeasureStringX(font, suffix) <= maxWidth and suffix or ""
end

function SMBManager.smbAudioColumnGeometry(panelWidth)
    panelWidth = math.max(1, math.floor(tonumber(panelWidth) or 1))
    local preferred = math.max(SMB_MANAGER_AUDIO_LIST_WIDTH,
        math.min(SMB_MANAGER_AUDIO_LIST_MAX,
            math.floor(panelWidth * SMB_MANAGER_AUDIO_LIST_SHARE)))
    local usable = math.max(1, panelWidth - SMB_MANAGER_AUDIO_SCROLLBAR)
    local left = math.min(SMB_MANAGER_AUDIO_LEFT,
        math.max(0, usable - 1))
    return SMBManager.Layout.smbAudio(panelWidth, left,
        preferred, SMB_MANAGER_AUDIO_SPACING,
        SMB_MANAGER_AUDIO_SCROLLBAR)
end

function SMBManager.smbAudioPageGeometry(panelWidth, panelHeight)
    panelWidth = math.max(1, math.floor(tonumber(panelWidth) or 1))
    panelHeight = math.max(1, math.floor(tonumber(panelHeight) or 1))
    local usable = math.max(1, panelWidth - SMB_MANAGER_AUDIO_SCROLLBAR)
    local left = math.min(SMB_MANAGER_AUDIO_LEFT,
        math.max(0, usable - 1))
    local leftWidth, contentX, treeWidth =
        SMBManager.smbAudioColumnGeometry(panelWidth)
    local searchHeight = SMB_MANAGER_AUDIO_FONT_HGT + 8
    local labelY = SMB_MANAGER_AUDIO_TOP + searchHeight
        + SMB_MANAGER_AUDIO_GAP * 3
    local wholeY = labelY + SMB_MANAGER_AUDIO_FONT_HGT
        + SMB_MANAGER_AUDIO_GAP
    local listY = wholeY + 20 + SMB_MANAGER_AUDIO_GAP * 3
    local listHeight = math.max(1, panelHeight - listY
        - SMB_MANAGER_AUDIO_TOP)
    return {
        width = panelWidth,
        height = panelHeight,
        usableRight = usable,
        leftX = left,
        leftWidth = leftWidth,
        contentX = contentX,
        treeWidth = treeWidth,
        searchY = SMB_MANAGER_AUDIO_TOP,
        searchHeight = searchHeight,
        labelY = labelY,
        wholeY = wholeY,
        listY = listY,
        listHeight = listHeight
    }
end

local function smbAudioLoadState()
    local reader = SMBManagerStorage.smbReader(SMB_MANAGER_AUDIO_STATE_FILE)
    if not reader then
        return
    end
    local line = reader:readLine()
    while line do
        local selected = string.match(line, "^selected=(.+)$")
        if selected then
            SMB_MANAGER_AUDIO_SELECTED = selected
        end
        line = reader:readLine()
    end
    reader:close()
end

local function smbAudioSaveState()
    local writer = SMBManagerStorage.smbWriter(SMB_MANAGER_AUDIO_STATE_FILE)
    if not writer then
        return
    end
    writer:write("selected=" .. tostring(SMB_MANAGER_AUDIO_SELECTED or "") .. "\r\n")
    writer:close()
end

local function smbAudioHumanize(raw)
    local spaced = string.gsub(raw, "(%l)(%u)", "%1 %2")
    spaced = string.gsub(spaced, "_", " ")
    return spaced
end

local function smbAudioInspect(gameSound)
    local ok, clip = pcall(gameSound.getRandomClip, gameSound)
    if not ok or not clip then
        return nil, false
    end
    local key = nil
    local read, event = pcall(clip.getEvent, clip)
    if read and event then
        local parts = {}
        for piece in string.gmatch(tostring(event), "[^/]+") do
            parts[#parts + 1] = piece
        end
        key = parts[2] or parts[1]
    end
    if SMB_MANAGER_AUDIO_PROBE == false then
        return key, true
    end
    local probed, description = pcall(clip.getEventDescription, clip, false)
    if not probed then
        SMB_MANAGER_AUDIO_PROBE = false
        print("SMB Manager: audio probe unavailable, preview stays optimistic.")
        return key, true
    end
    SMB_MANAGER_AUDIO_PROBE = true
    if description then
        return key, true
    end
    local hasFile, file = pcall(clip.getFile, clip)
    return key, hasFile and file ~= nil
end

local function smbAudioResumeBus()
    getSoundManager():resumeSoundAndMusic()
end

local function smbAudioRequestUnpause()
    GameSounds.soundIsPaused = true
end

local function smbAudioGroupLabel(key)
    return getTextOrNull("UI_SMB_Manager_AudioSub_" .. key) or smbAudioHumanize(key)
end

local function smbAudioBuildTree(category)
    if SMB_MANAGER_AUDIO_TREE[category] then
        return SMB_MANAGER_AUDIO_TREE[category]
    end
    local byKey = {}
    local order = {}
    local sounds = GameSounds.getSoundsInCategory(category)
    for index = 1, sounds:size() do
        local gameSound = sounds:get(index - 1)
        local raw, playable = smbAudioInspect(gameSound)
        local key = raw or "Other"
        local group = byKey[key]
        if not group then
            group = {key = key, label = smbAudioGroupLabel(key), sounds = {}, play = 0, playable = false}
            byKey[key] = group
            order[#order + 1] = group
        end
        group.playable = group.playable or playable
        group.sounds[#group.sounds + 1] = gameSound
    end
    table.sort(order, SMBManager.smbAudioSortGroups)
    SMB_MANAGER_AUDIO_TREE[category] = order
    return order
end

function SMBManager.smbAudioSortGroups(left, right)
    return string.lower(left.label) < string.lower(right.label)
end

function SMBManager.smbAudioSoundLabel(gameSound)
    local name = tostring(gameSound:getName())
    return getTextOrNull("GameSound_" .. name) or smbAudioHumanize(name)
end

function SMBManager.smbAudioMean(sounds)
    if #sounds == 0 then
        return 1
    end
    local total = 0
    for _, gameSound in ipairs(sounds) do
        total = total + gameSound:getUserVolume()
    end
    return total / #sounds
end

function SMBManager.smbAudioScaleGroup(sounds, target)
    local current = SMBManager.smbAudioMean(sounds)
    for _, gameSound in ipairs(sounds) do
        if current <= 0.001 then
            gameSound:setUserVolume(target)
        else
            gameSound:setUserVolume(math.min(SMB_MANAGER_AUDIO_MAX_VOLUME, gameSound:getUserVolume() * target / current))
        end
    end
end

function SMBManager.smbAudioStopPreview(panel)
    if not panel or not panel.smbAudioPlaying then
        return
    end
    GameSounds.stopPreview()
    panel.smbAudioPlaying = nil
end

local function smbAudioCaptureVolumes(panel)
    local volumes = {}
    local seen = {}
    local categories = GameSounds.getCategories()
    for categoryIndex = 1, categories:size() do
        local sounds = GameSounds.getSoundsInCategory(
            categories:get(categoryIndex - 1))
        for soundIndex = 1, sounds:size() do
            local gameSound = sounds:get(soundIndex - 1)
            local name = tostring(gameSound:getName())
            if not seen[name] then
                seen[name] = true
                volumes[#volumes + 1] = {
                    name = name,
                    volume = gameSound:getUserVolume()
                }
            end
        end
    end
    panel.smbAudioOriginalVolumes = volumes
end

function SMBManager.smbAudioCancel(panel)
    if not panel then
        return
    end
    SMBManager.smbAudioStopPreview(panel)
    if not panel.smbAudioDirty then
        return
    end
    for _, entry in ipairs(panel.smbAudioOriginalVolumes or {}) do
        local gameSound = GameSounds.getSound(entry.name)
        if gameSound then
            gameSound:setUserVolume(entry.volume)
        end
    end
    panel.smbAudioDirty = false
end

local function smbAudioNeedsParameter(gameSound)
    for _, name in ipairs(SMB_MANAGER_AUDIO_UNDRIVEN) do
        local ok, count = pcall(gameSound.numClipsUsingParameter, gameSound, false, name)
        if ok and count and count > 0 then
            return true
        end
    end
    return false
end

function SMBManager.smbAudioPlayGroup(panel, group)
    SMBManager.smbAudioStopPreview(panel)
    if #group.sounds == 0 then
        return
    end
    local inMenu = MainScreen and MainScreen.instance and not MainScreen.instance.inGame
    local resumed = false
    if inMenu then
        GameSounds.fix3DListenerPosition(true)
        getSoundManager():StopMusic()
        resumed = pcall(smbAudioResumeBus)
        pcall(smbAudioRequestUnpause)
    end
    local muted = 0
    local driven = 0
    for pass = 1, 2 do
        for attempt = 1, #group.sounds do
            group.play = group.play % #group.sounds + 1
            local gameSound = group.sounds[group.play]
            local skip = gameSound:getUserVolume() <= 0.001
            if skip then
                muted = muted + 1
            elseif pass == 1 and smbAudioNeedsParameter(gameSound) then
                driven = driven + 1
                skip = true
            end
            if not skip then
                GameSounds.previewSound(gameSound:getName())
                if GameSounds.isPreviewPlaying() then
                    panel.smbAudioPlaying = group
                    return
                end
                print("SMB Manager: audio preview silent sound=" .. tostring(gameSound:getName()) .. ".")
            end
        end
        muted = 0
    end
    panel.smbAudioPlaying = nil
    if muted == #group.sounds then
        return
    end
    group.playable = false
    print("SMB Manager: audio preview empty group=" .. tostring(group.key) .. " muted=" .. tostring(muted) .. " driven=" .. tostring(driven) .. ".")
end

function SMBManager.smbAudioRowsFor(panel)
    local query = string.lower(panel.smbAudioSearch:getInternalText() or "")
    local searching = #query >= SMB_MANAGER_AUDIO_MIN_SEARCH
    local rows = {}
    local categories = searching and panel.smbAudioAllCategories or {panel.smbAudioCategory}
    for _, category in ipairs(categories) do
        for _, group in ipairs(smbAudioBuildTree(category)) do
            local visible = group.sounds
            if searching then
                visible = {}
                for _, gameSound in ipairs(group.sounds) do
                    local text = string.lower(SMBManager.smbAudioSoundLabel(gameSound) .. " " .. tostring(gameSound:getName()))
                    if string.find(text, query, 1, true) then
                        visible[#visible + 1] = gameSound
                    end
                end
            end
            if #visible > 0 then
                local open = searching or SMB_MANAGER_AUDIO_OPEN[category .. "/" .. group.key]
                rows[#rows + 1] = {kind = "group", group = group, sounds = visible, category = category, open = open}
                if open then
                    for _, gameSound in ipairs(visible) do
                        rows[#rows + 1] = {kind = "sound", sound = gameSound}
                    end
                end
            end
        end
    end
    return rows, searching
end

function SMBManager.smbAudioRefresh(panel)
    local list = panel.smbAudioTree
    local rows, searching = SMBManager.smbAudioRowsFor(panel)
    local top = list.selected
    list:clear()
    for _, row in ipairs(rows) do
        local item = list:addItem("", row)
        item.height = SMB_MANAGER_AUDIO_ROW_HGT
    end
    list.selected = math.min(top or 1, math.max(1, #rows))
    local groups = 0
    for _, row in ipairs(rows) do
        if row.kind == "group" then
            groups = groups + 1
        end
    end
    local key = searching and "UI_SMB_Manager_AudioFound" or "UI_SMB_Manager_AudioCount"
    panel.smbAudioHeader:setName(getText(key, tostring(groups), tostring(#rows - groups)))
    panel.smbAudioScaling = true
    panel.smbAudioWhole:setVolume(SMBManager.smbAudioMean(panel.smbAudioCategorySounds or {}))
    panel.smbAudioScaling = false
    SMBManager.smbAudioSyncWhole(panel)
end

function SMBManager.smbAudioGeometry(list)
    local width = math.max(1, (list and list:getWidth() or 1)
        - SMB_MANAGER_AUDIO_SCROLLBAR)
    local playX = math.max(0, width - SMB_MANAGER_AUDIO_SPACING
        - SMB_MANAGER_AUDIO_PLAY)
    local reservePercent = width >= 120 and SMB_MANAGER_AUDIO_PERCENT_W or 0
    local availableSlider = playX - SMB_MANAGER_AUDIO_SPACING
        - reservePercent - 8
    local slider = math.max(1, math.min(SMB_MANAGER_AUDIO_SLIDER,
        math.floor(availableSlider)))
    local sliderX = math.max(0, playX - SMB_MANAGER_AUDIO_SPACING
        - reservePercent - slider)
    local showBar = availableSlider >= 24
    local showPercent = reservePercent > 0
    return sliderX, slider, playX, showBar, showPercent
end

function SMBManager.smbAudioDrawBar(list, x, y, width, volume, bright,
        showBar, showPercent)
    if not showBar and not showPercent then
        return
    end
    width = math.max(1, width)
    local inner = width - SMB_MANAGER_AUDIO_SLIDER_PAD * 2
    local fraction = math.min(1, math.max(0, volume)
        / SMB_MANAGER_AUDIO_MAX_VOLUME)
    local shade = bright and 0.38 or 0.30
    if showBar then
        inner = math.max(1, inner)
        list:drawRect(x, y, width, SMB_MANAGER_AUDIO_ROW_HGT - 10, 1, 0, 0, 0)
        list:drawRectBorder(x, y, width, SMB_MANAGER_AUDIO_ROW_HGT - 10, 0.5, 1, 1, 1)
        list:drawRect(x + SMB_MANAGER_AUDIO_SLIDER_PAD, y + 3, inner * fraction, SMB_MANAGER_AUDIO_ROW_HGT - 16, 1, shade, shade, shade)
        list:drawRect(x + SMB_MANAGER_AUDIO_SLIDER_PAD + inner * fraction - SMB_MANAGER_AUDIO_KNOB / 2, y + 1, SMB_MANAGER_AUDIO_KNOB, SMB_MANAGER_AUDIO_ROW_HGT - 12, 1, 0.6, 0.6, 0.6)
    end
    if showPercent then
        local percent = tostring(math.floor(math.max(0, volume) * 100 + 0.5)) .. "%"
        local tint = bright and 1 or 0.8
        list:drawText(percent, x + width + SMB_MANAGER_AUDIO_PERCENT_GAP, y + (SMB_MANAGER_AUDIO_ROW_HGT - 10 - SMB_MANAGER_AUDIO_FONT_HGT) / 2, tint, tint, tint, 1, UIFont.Small)
    end
end

function SMBManager.smbAudioDrawItem(list, y, item, alt)
    if (y + list:getYScroll() + SMB_MANAGER_AUDIO_ROW_HGT < 0) or (y + list:getYScroll() >= list:getHeight()) then
        return y + SMB_MANAGER_AUDIO_ROW_HGT
    end
    local row = item.item
    local sliderX, sliderWidth, _, showBar, showPercent = SMBManager.smbAudioGeometry(list)
    local textY = y + (SMB_MANAGER_AUDIO_ROW_HGT - SMB_MANAGER_AUDIO_FONT_HGT) / 2
    if list.selected == item.index then
        list:drawRect(0, y, list:getWidth(), SMB_MANAGER_AUDIO_ROW_HGT, 0.3, 0.7, 0.35, 0.15)
    end
    if row.kind == "group" then
        local texture = row.open and SMB_MANAGER_AUDIO_OPEN_TEX or SMB_MANAGER_AUDIO_CLOSED_TEX
        list:drawTextureScaled(texture, 8, y + (SMB_MANAGER_AUDIO_ROW_HGT - SMB_MANAGER_AUDIO_ARROW) / 2, SMB_MANAGER_AUDIO_ARROW, SMB_MANAGER_AUDIO_ARROW, 0.85, 1, 1, 1)
        local caption = row.group.label .. "  (" .. tostring(#row.sounds) .. ")"
        local captionX = 8 + SMB_MANAGER_AUDIO_ARROW + 8
        local captionWidth = math.max(1, sliderX - captionX - 4)
        list:drawText(smbAudioFitText(caption, UIFont.Small, captionWidth), captionX, textY, 1, 1, 1, 1, UIFont.Small)
        SMBManager.smbAudioDrawBar(list, sliderX, y + 5, sliderWidth, SMBManager.smbAudioMean(row.sounds), true, showBar, showPercent)
        local _, _, playX = SMBManager.smbAudioGeometry(list)
        local mute = row.group.playable == false
        local speakerAlpha = mute and 0.25 or 0.9
        local speakerTint = mute and 0.5 or 1
        list:drawTextureScaled(SMB_MANAGER_AUDIO_SPEAKER_TEX, playX, y + (SMB_MANAGER_AUDIO_ROW_HGT - SMB_MANAGER_AUDIO_PLAY) / 2, SMB_MANAGER_AUDIO_PLAY, SMB_MANAGER_AUDIO_PLAY, speakerAlpha, speakerTint, speakerTint, speakerTint)
    else
        local captionX = 8 + SMB_MANAGER_AUDIO_ARROW + 8 + SMB_MANAGER_AUDIO_INDENT
        local captionWidth = math.max(1, sliderX - captionX - 4)
        list:drawText(smbAudioFitText(SMBManager.smbAudioSoundLabel(row.sound), UIFont.Small, captionWidth), captionX, textY, 0.75, 0.75, 0.75, 1, UIFont.Small)
        SMBManager.smbAudioDrawBar(list, sliderX, y + 5, sliderWidth, row.sound:getUserVolume(), false, showBar, showPercent)
    end
    return y + SMB_MANAGER_AUDIO_ROW_HGT
end

function SMBManager.smbAudioVolumeAtX(x, sliderX, sliderWidth)
    local inner = math.max(1, sliderWidth - SMB_MANAGER_AUDIO_SLIDER_PAD * 2)
    local fraction = (x - sliderX - SMB_MANAGER_AUDIO_SLIDER_PAD) / inner
    local volume = math.floor(fraction * 40 + 0.5) / 20
    return math.max(0, math.min(SMB_MANAGER_AUDIO_MAX_VOLUME, volume))
end

function SMBManager.smbAudioApplyDrag(list, x, row)
    local sliderX, sliderWidth, _, showBar = SMBManager.smbAudioGeometry(list)
    if not showBar then
        return
    end
    local volume = SMBManager.smbAudioVolumeAtX(x, sliderX, sliderWidth)
    if row.kind == "group" then
        SMBManager.smbAudioScaleGroup(row.sounds, volume)
    else
        row.sound:setUserVolume(volume)
    end
    list.parent.smbAudioDirty = true
end

function SMBManager.smbAudioTreeMouseDown(list, x, y)
    local index = list:rowAt(x, y)
    if index < 1 or index > #list.items then
        return
    end
    list.selected = index
    local row = list.items[index].item
    local sliderX, sliderWidth, playX, showBar = SMBManager.smbAudioGeometry(list)
    if row.kind == "group" and row.group.playable == false and x >= playX and x <= playX + SMB_MANAGER_AUDIO_PLAY then
        return
    end
    if row.kind == "group" and x >= playX and x <= playX + SMB_MANAGER_AUDIO_PLAY then
        getSoundManager():playUISound("UISelectListItem")
        SMBManager.smbAudioPlayGroup(list.parent, row.group)
        return
    end
    if showBar and x >= sliderX and x <= sliderX + sliderWidth then
        list.smbDragRow = row
        SMBManager.smbAudioApplyDrag(list, x, row)
        return
    end
    if row.kind == "group" then
        getSoundManager():playUISound("UISelectListItem")
        local key = row.category .. "/" .. row.group.key
        SMB_MANAGER_AUDIO_OPEN[key] = not SMB_MANAGER_AUDIO_OPEN[key] or nil
        SMBManager.smbAudioRefresh(list.parent)
    end
end

function SMBManager.smbAudioTreeMouseMove(list, dx, dy)
    if list.smbDragRow then
        SMBManager.smbAudioApplyDrag(list, list:getMouseX(), list.smbDragRow)
    end
    ISScrollingListBox.onMouseMove(list, dx, dy)
end

function SMBManager.smbAudioTreeMouseUp(list, x, y)
    list.smbDragRow = nil
    ISScrollingListBox.onMouseUp(list, x, y)
end

function SMBManager.smbAudioTreeMouseUpOutside(list, x, y)
    list.smbDragRow = nil
    ISScrollingListBox.onMouseUpOutside(list, x, y)
end

function SMBManager.smbAudioTreeDoubleClick(list, x, y)
    local index = list:rowAt(x, y)
    if index < 1 or index > #list.items then
        return
    end
    local row = list.items[index].item
    local sliderX, sliderWidth = SMBManager.smbAudioGeometry(list)
    if x < sliderX or x > sliderX + sliderWidth then
        return
    end
    if row.kind == "group" then
        for _, gameSound in ipairs(row.sounds) do
            gameSound:setUserVolume(1)
        end
    else
        row.sound:setUserVolume(1)
    end
    list.smbDragRow = nil
    list.parent.smbAudioDirty = true
end

function SMBManager.smbAudioTreeJoypadDown(list, button, joypadData)
    local item = list.items[list.selected]
    local row = item and item.item or nil
    if row and button == Joypad.AButton and row.kind == "group" then
        local key = row.category .. "/" .. row.group.key
        SMB_MANAGER_AUDIO_OPEN[key] = not SMB_MANAGER_AUDIO_OPEN[key] or nil
        SMBManager.smbAudioRefresh(list.parent)
        return
    end
    local direction = button == Joypad.XButton and -1
        or (button == Joypad.YButton and 1 or 0)
    if row and direction ~= 0 then
        local volume = row.kind == "group"
            and SMBManager.smbAudioMean(row.sounds)
            or row.sound:getUserVolume()
        volume = math.max(0, math.min(SMB_MANAGER_AUDIO_MAX_VOLUME,
            volume + direction * 0.05))
        if row.kind == "group" then
            SMBManager.smbAudioScaleGroup(row.sounds, volume)
        else
            row.sound:setUserVolume(volume)
        end
        list.parent.smbAudioDirty = true
        SMBManager.smbAudioRefresh(list.parent)
        return
    end
    ISScrollingListBox.onJoypadDown(list, button, joypadData)
end

function SMBManager.smbAudioTreeTooltip(list)
    if not list:isMouseOver() or list:isMouseOverScrollBar() then
        return nil
    end
    local index = list:rowAt(list:getMouseX(), list:getMouseY())
    if index < 1 or index > #list.items then
        return nil
    end
    local row = list.items[index].item
    if row.kind ~= "group" then
        return getText("UI_SMB_Manager_AudioSoundTip", tostring(math.floor(row.sound:getUserVolume() * 100 + 0.1)))
    end
    local sample = ""
    for position = 1, math.min(3, #row.sounds) do
        sample = sample .. "\n" .. SMBManager.smbAudioSoundLabel(row.sounds[position])
    end
    local tip = getText("UI_SMB_Manager_AudioGroupTip", row.group.label, tostring(#row.sounds)) .. sample
    if row.group.playable == false then
        tip = tip .. "\n" .. getText("UI_SMB_Manager_AudioMute")
    end
    return tip
end

function SMBManager.smbAudioTreePrerender(list)
    list:setY(list.smbBaseY - list.parent:getYScroll())
    list.tooltip = SMBManager.smbAudioTreeTooltip(list)
    ISScrollingListBox.prerender(list)
end

function SMBManager.smbAudioSyncWhole(panel)
    if not panel.smbAudioWhole or not panel.smbAudioWholeLabel then
        return
    end
    local value = math.floor(panel.smbAudioWhole:getVolume() * 100 + 0.5)
    panel.smbAudioWholeLabel:setName(getText("UI_SMB_Manager_AudioWhole") .. "  (" .. tostring(value) .. "%)")
end

function SMBManager.smbAudioOnWholeChanged(panel, control, volume)
    SMBManager.smbAudioSyncWhole(panel)
    if panel.smbAudioScaling then
        return
    end
    SMBManager.smbAudioScaleGroup(panel.smbAudioCategorySounds or {}, volume)
    panel.smbAudioDirty = true
end

function SMBManager.smbAudioWholeTooltip(control)
    return getText("UI_SMB_Manager_AudioWholeTip", tostring(math.floor(control:getVolume() * 100 + 0.1)))
end

function SMBManager.smbAudioSelectCategory(panel, category)
    panel.smbAudioCategory = category
    local flat = {}
    for _, group in ipairs(smbAudioBuildTree(category)) do
        for _, gameSound in ipairs(group.sounds) do
            flat[#flat + 1] = gameSound
        end
    end
    panel.smbAudioCategorySounds = flat
    SMB_MANAGER_AUDIO_SELECTED = category
    smbAudioSaveState()
end

function SMBManager.smbAudioOnSelectCategory(panel, item)
    if not item or not item.category then
        return
    end
    SMBManager.smbAudioStopPreview(panel)
    SMBManager.smbAudioSelectCategory(panel, item.category)
    panel.smbAudioTree.selected = 1
    panel.smbAudioTree:setYScroll(0)
    SMBManager.smbAudioRefresh(panel)
end

function SMBManager.smbAudioOnSearch(panel)
    SMBManager.smbAudioRefresh(panel)
end

function SMBManager.smbAudioStickyPrerender(widget)
    widget:setY(widget.smbBaseY - widget.parent:getYScroll())
    widget.smbBasePrerender(widget)
end

local function smbAudioSetBounds(widget, x, y, width, height)
    local resized = false
    if widget:getX() ~= x then
        widget:setX(x)
    end
    if widget:getY() ~= y then
        widget:setY(y)
    end
    if width and widget:getWidth() ~= width then
        widget:setWidth(width)
        resized = true
    end
    if height and widget:getHeight() ~= height then
        widget:setHeight(height)
        resized = true
    end
    widget.smbBaseY = y
    if resized and type(widget.recalcSize) == "function" then
        widget:recalcSize()
    end
end

function SMBManager.smbAudioRelayout(panel)
    if not panel.smbAudioSearch or not panel.smbAudioWholeLabel
            or not panel.smbAudioWhole or not panel.smbAudioList
            or not panel.smbAudioHeader or not panel.smbAudioTree then
        return false
    end
    local width = math.max(1, math.floor(panel:getWidth()))
    local height = math.max(1, math.floor(panel:getHeight()))
    if panel.smbAudioLayoutWidth == width
            and panel.smbAudioLayoutHeight == height then
        return false
    end
    local layout = SMBManager.smbAudioPageGeometry(width, height)
    smbAudioSetBounds(panel.smbAudioSearch, layout.leftX,
        layout.searchY, layout.leftWidth, layout.searchHeight)
    smbAudioSetBounds(panel.smbAudioWholeLabel, layout.leftX,
        layout.labelY, nil, SMB_MANAGER_AUDIO_FONT_HGT)
    panel.smbAudioWholeLabel.originalX = layout.leftX
    smbAudioSetBounds(panel.smbAudioWhole, layout.leftX,
        layout.wholeY, layout.leftWidth, 20)
    smbAudioSetBounds(panel.smbAudioList, layout.leftX,
        layout.listY, layout.leftWidth, layout.listHeight)
    smbAudioSetBounds(panel.smbAudioHeader, layout.contentX,
        layout.searchY, nil, SMB_MANAGER_AUDIO_FONT_HGT)
    panel.smbAudioHeader.originalX = layout.contentX
    smbAudioSetBounds(panel.smbAudioTree, layout.contentX,
        layout.listY, layout.treeWidth, layout.listHeight)
    panel:setScrollHeight(height)
    if panel:getYScroll() ~= 0 then
        panel:setYScroll(0)
    end
    panel.smbAudioLayoutWidth = width
    panel.smbAudioLayoutHeight = height
    return true
end

function SMBManager.smbAudioPanelPrerender(panel)
    SMBManager.smbAudioRelayout(panel)
    if not panel.smbAudioReady then
        panel.smbAudioReady = true
        local built, failure = pcall(SMBManager.smbAudioRefresh, panel)
        if not built then
            print("SMB Manager: audio rows failed detail=" .. tostring(failure) .. ".")
        end
    end
    MainOptions.subPanelPreRender(panel)
end

function SMBManager.smbAudioApply(screen, closeAfter)
    local panel = screen.smbAudioPanel
    if panel then
        SMBManager.smbAudioStopPreview(panel)
        if panel.smbAudioDirty then
            GameSounds.saveINI()
            panel.smbAudioDirty = false
            smbAudioCaptureVolumes(panel)
        end
    end
    return SMBManager.smbAudioOriginalApply(screen, closeAfter)
end

function SMBManager.smbAudioClose(screen)
    if screen.smbAudioPanel then
        SMBManager.smbAudioCancel(screen.smbAudioPanel)
    end
    return SMBManager.smbAudioOriginalClose(screen)
end

function SMBManager.smbAudioBuildPage(screen)
    local categories = GameSounds.getCategories()
    if not categories or categories:size() == 0 then
        return
    end
    local panel = screen:addPage(getText("UI_SMB_Manager_AudioTab"))
    screen.smbAudioPanel = panel
    panel.smbAudioSticky = {}
    panel.prerender = SMBManager.smbAudioPanelPrerender
    smbAudioCaptureVolumes(panel)
    local leftWidth, contentX, treeWidth = SMBManager.smbAudioColumnGeometry(
        panel:getWidth())

    local search = ISTextEntryBox:new("", SMB_MANAGER_AUDIO_LEFT,
        SMB_MANAGER_AUDIO_TOP, leftWidth, SMB_MANAGER_AUDIO_FONT_HGT + 8)
    search:initialise()
    search:instantiate()
    search.target = panel
    search.onTextChangeFunction = SMBManager.smbAudioOnSearch
    search:setPlaceholderText(getText("UI_SMB_Manager_AudioSearch"))
    search:setClearButton(true)
    panel:addChild(search)
    panel.smbAudioSearch = search
    search.smbBaseY = SMB_MANAGER_AUDIO_TOP
    search.smbBasePrerender = ISTextEntryBox.prerender
    search.prerender = SMBManager.smbAudioStickyPrerender

    local labelY = search:getBottom() + SMB_MANAGER_AUDIO_GAP * 3
    local wholeLabel = ISLabel:new(SMB_MANAGER_AUDIO_LEFT, labelY, SMB_MANAGER_AUDIO_FONT_HGT, getText("UI_SMB_Manager_AudioWhole"), 1, 1, 1, 1, UIFont.Small, true)
    wholeLabel:initialise()
    panel:addChild(wholeLabel)
    panel.smbAudioWholeLabel = wholeLabel
    wholeLabel.smbBaseY = labelY
    wholeLabel.smbBasePrerender = ISLabel.prerender
    wholeLabel.prerender = SMBManager.smbAudioStickyPrerender

    local wholeY = labelY + SMB_MANAGER_AUDIO_FONT_HGT + SMB_MANAGER_AUDIO_GAP
    local whole = ISGameSoundVolumeControl:new(SMB_MANAGER_AUDIO_LEFT, wholeY,
        leftWidth, 20, panel, SMBManager.smbAudioOnWholeChanged)
    whole:initialise()
    whole.getTooltip = SMBManager.smbAudioWholeTooltip
    panel.smbAudioScaling = true
    whole:setVolume(1)
    panel.smbAudioScaling = false
    panel:addChild(whole)
    panel.smbAudioWhole = whole
    whole.smbBaseY = wholeY
    whole.smbBasePrerender = ISGameSoundVolumeControl.prerender
    whole.prerender = SMBManager.smbAudioStickyPrerender

    local listY = wholeY + 20 + SMB_MANAGER_AUDIO_GAP * 3
    local list = ISScrollingListBox:new(SMB_MANAGER_AUDIO_LEFT, listY,
        leftWidth, math.max(1, panel:getHeight() - listY
            - SMB_MANAGER_AUDIO_TOP))
    list:initialise()
    list:instantiate()
    list.drawBorder = true
    list.font = UIFont.Small
    list.itemheight = SMB_MANAGER_AUDIO_FONT_HGT + 8
    list:setOnMouseDownFunction(panel, SMBManager.smbAudioOnSelectCategory)
    list:setOverrideAButtonFunction(panel,
        SMBManager.smbAudioOnSelectCategory)
    list.stealJoypadFocusFromParent = false
    panel:addChild(list)
    panel.smbAudioList = list
    list.smbBaseY = listY
    list.smbBasePrerender = ISScrollingListBox.prerender
    list.prerender = SMBManager.smbAudioStickyPrerender

    local header = ISLabel:new(contentX, SMB_MANAGER_AUDIO_TOP, SMB_MANAGER_AUDIO_FONT_HGT, "", 0.7, 0.7, 0.7, 1, UIFont.Small, true)
    header:initialise()
    panel:addChild(header)
    panel.smbAudioHeader = header
    header.smbBaseY = SMB_MANAGER_AUDIO_TOP
    header.smbBasePrerender = ISLabel.prerender
    header.prerender = SMBManager.smbAudioStickyPrerender

    local treeY = listY
    local tree = ISScrollingListBox:new(contentX, treeY, treeWidth,
        math.max(1, panel:getHeight() - treeY - SMB_MANAGER_AUDIO_TOP))
    tree:initialise()
    tree:instantiate()
    tree.drawBorder = true
    tree.font = UIFont.Small
    tree.itemheight = SMB_MANAGER_AUDIO_ROW_HGT
    tree.doDrawItem = SMBManager.smbAudioDrawItem
    tree.onMouseDown = SMBManager.smbAudioTreeMouseDown
    tree.onMouseMove = SMBManager.smbAudioTreeMouseMove
    tree.onMouseUp = SMBManager.smbAudioTreeMouseUp
    tree.onMouseUpOutside = SMBManager.smbAudioTreeMouseUpOutside
    tree.onMouseDoubleClick = SMBManager.smbAudioTreeDoubleClick
    tree.onJoypadDown = SMBManager.smbAudioTreeJoypadDown
    tree.stealJoypadFocusFromParent = false
    tree.smbBaseY = treeY
    tree.prerender = SMBManager.smbAudioTreePrerender
    panel:addChild(tree)
    panel.smbAudioTree = tree
    SMBManager.smbAudioRelayout(panel)

    local all = {}
    local restored = 1
    for index = 1, categories:size() do
        local raw = tostring(categories:get(index - 1))
        all[#all + 1] = raw
        local text = getTextOrNull("GameSound_Category_" .. raw) or smbAudioHumanize(raw)
        local item = list:addItem(text, {category = raw})
        item.category = raw
        if raw == SMB_MANAGER_AUDIO_SELECTED then
            restored = index
        end
    end
    panel.smbAudioAllCategories = all
    list.selected = restored
    SMBManager.smbAudioSelectCategory(panel, all[restored])
    panel:insertNewLineOfButtons(search)
    panel:insertNewLineOfButtons(whole)
    panel:insertNewLineOfButtons(list, tree)
end

function SMBManager.smbAudioAddPanel(screen)
    SMBManager.smbAudioOriginalSoundPanel(screen)
    SMBManager.smbAudioEnableEngine()
    local built, failure = pcall(SMBManager.smbAudioBuildPage, screen)
    if not built then
        print("SMB Manager: audio tab skipped detail=" .. tostring(failure) .. ".")
    end
end

function SMBManager.smbAudioEnableEngine()
    if not SystemDisabler or type(SystemDisabler.setEnableAdvancedSoundOptions) ~= "function" then
        print("SMB Manager: advanced sound gate unavailable.")
        return
    end
    if SystemDisabler.getEnableAdvancedSoundOptions() then
        return
    end
    SystemDisabler.setEnableAdvancedSoundOptions(true)
end

function SMBManager.smbAudioEnhance()
    if not MainOptions or MainOptions.smbAudioPatched then
        return
    end
    if type(MainOptions.addSoundPanel) ~= "function" then
        return
    end
    SMBManager.smbAudioOriginalSoundPanel = MainOptions.addSoundPanel
    MainOptions.addSoundPanel = SMBManager.smbAudioAddPanel
    SMBManager.smbAudioOriginalApply = MainOptions.apply
    MainOptions.apply = SMBManager.smbAudioApply
    SMBManager.smbAudioOriginalClose = MainOptions.close
    MainOptions.close = SMBManager.smbAudioClose
    MainOptions.smbAudioPatched = true
end

smbAudioLoadState()
SMBManager.smbAudioEnhance()
