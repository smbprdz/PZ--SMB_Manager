--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

SMBManager = SMBManager or {} -- Shared client namespace for the ModSelector extension.

local SMB_MANAGER_UI_BORDER_SPACING = 10 -- Vanilla spacing used by ModListBox rows.
local SMB_MANAGER_FONT_HGT_SMALL = getTextManager():getFontHeight(UIFont.Small) -- Vanilla small font metric.
local SMB_MANAGER_BUTTON_HGT = SMB_MANAGER_FONT_HGT_SMALL + 6 -- Vanilla row control height.
local SMB_MANAGER_AUTHOR_FONT = UIFont.NewSmall -- Compact official font used for the secondary author column.
local SMB_MANAGER_AUTHOR_FONT_HGT = getTextManager():getFontHeight(SMB_MANAGER_AUTHOR_FONT) -- Compact author font metric.
local SMB_MANAGER_STAR_INSET = 26 -- Additional breathing room between the favorite star and the row edge.
local SMB_MANAGER_GHC = getCore():getGoodHighlitedColor() -- Vanilla positive highlight color.
local SMB_MANAGER_BHC = getCore():getBadHighlitedColor() -- Vanilla negative highlight color.



function SMBManager.smbListViewFitTitle(modData, font, budget)
    local title = modData.name or ""
    local width = math.max(1, math.floor(budget))
    if modData.smbManagerDisplayTitleSource ~= title or modData.smbManagerDisplayTitleWidth ~= width then
        modData.smbManagerDisplayTitleSource = title
        modData.smbManagerDisplayTitleWidth = width
        modData.smbManagerDisplayTitle = getTextManager():WrapText(font, title, width, 1, "...")
    end
    return modData.smbManagerDisplayTitle
end

function SMBManager.smbListViewDrawItem(list, y, item, alt)
    local height = SMB_MANAGER_UI_BORDER_SPACING * 2 + SMB_MANAGER_BUTTON_HGT + 2
    if y + list:getYScroll() + height < 0 or y + list:getYScroll() >= list.height then
        return y + height
    end
    local isMouseOver = list.mouseoverselected == item.index
    item.tooltip = nil
    if list.selected == item.index then
        list:drawRect(0, y, list:getWidth(), height, 0.3, 0.7, 0.35, 0.15)
        if list.parent.joyfocus ~= nil and list.parent.joypadListFocus then
            list:drawTextureScaled(list.joypadStarButtonTex, list:getWidth() - 88, y + 8, 24, 24, 1, 1, 1, 1)
        end
    end
    list:drawRectBorder(0, y, list:getWidth(), height, 0.5, list.borderColor.r, list.borderColor.g, list.borderColor.b)
    list:drawRectBorder(height - 1, y, 1, height, 0.5, list.borderColor.r, list.borderColor.g, list.borderColor.b)

    local shift = (height - list.boxSize) / 2
    list:drawRectBorder(shift, shift + y, list.boxSize, list.boxSize, list.borderColor.a, list.borderColor.r, list.borderColor.g, list.borderColor.b)
    if isMouseOver and list:getMouseX() > shift and list:getMouseX() < list.boxSize + shift and list:getMouseY() > shift + y and list:getMouseY() < shift + y + list.boxSize then
        list.mouseOverTickBox = item
    end
    if item.item.isActive then
        list:drawTextureScaled(list.tickTexture, shift + 2, shift + 2 + y, list.boxSize - 4, list.boxSize - 4, 1, SMB_MANAGER_GHC:getR(), SMB_MANAGER_GHC:getG(), SMB_MANAGER_GHC:getB())
    elseif not item.item.isAvailable then
        list:drawTextureScaled(list.cantTexture, shift + 2, shift + 2 + y, list.boxSize - 4, list.boxSize - 4, 1, SMB_MANAGER_BHC:getR(), SMB_MANAGER_BHC:getG(), SMB_MANAGER_BHC:getB())
    end

    local iconX = height + SMB_MANAGER_UI_BORDER_SPACING
    local iconY = y + (height - SMB_MANAGER_BUTTON_HGT) / 2
    if item.item.icon ~= "" then
        if item.item.smbManagerIconPath ~= item.item.icon then
            item.item.smbManagerIconPath = item.item.icon
            item.item.smbManagerIconTexture = getTexture(item.item.icon)
        end
        list:drawTextureScaled(item.item.smbManagerIconTexture, iconX, iconY, SMB_MANAGER_BUTTON_HGT, SMB_MANAGER_BUTTON_HGT, 1, 1, 1, 1)
    else
        list:drawTextureScaled(Texture.getWhite(), iconX, iconY, SMB_MANAGER_BUTTON_HGT, SMB_MANAGER_BUTTON_HGT, 0.1, 1, 1, 1)
    end

    local nameLeft = height * 2
    local starLeft = list:getWidth() - SMB_MANAGER_UI_BORDER_SPACING - SMB_MANAGER_BUTTON_HGT - SMB_MANAGER_STAR_INSET - 1
    local starTop = y + (height - SMB_MANAGER_BUTTON_HGT) / 2
    local starTexture = item.item.favorite and list.starSetTexture or list.starUnsetTexture
    list:drawTextureScaled(starTexture, starLeft, starTop, SMB_MANAGER_BUTTON_HGT, SMB_MANAGER_BUTTON_HGT, 1, 1, 1, 1)
    if isMouseOver and list:getMouseX() > starLeft and list:getMouseX() < starLeft + SMB_MANAGER_BUTTON_HGT and list:getMouseY() > starTop and list:getMouseY() < starTop + SMB_MANAGER_BUTTON_HGT then
        list.mouseOverFavoriteButton = item
    end

    local author = item.item.smbManagerAuthorText
    if not author then
        author = string.upper(SMBManager.smbCatalogGetAuthorLabel(item.item))
        item.item.smbManagerAuthorText = author
        item.item.smbManagerAuthorWidth = getTextManager():MeasureStringX(SMB_MANAGER_AUTHOR_FONT, author)
    end
    local authorRight = starLeft - SMB_MANAGER_UI_BORDER_SPACING
    if not item.item.smbManagerNameWidth then
        item.item.smbManagerNameWidth = getTextManager():MeasureStringX(list.font, item.item.name or "")
    end
    local nameWidth = item.item.smbManagerNameWidth
    local authorWidth = item.item.smbManagerAuthorWidth
    local authorLeft = authorRight - authorWidth
    local nameRight = starLeft - SMB_MANAGER_UI_BORDER_SPACING
    if authorLeft > nameLeft + nameWidth + SMB_MANAGER_UI_BORDER_SPACING then
        nameRight = authorLeft - SMB_MANAGER_UI_BORDER_SPACING
        local textY = y + (height - SMB_MANAGER_AUTHOR_FONT_HGT) / 2
        list:drawTextRight(author, authorRight, textY, 0.64, 0.64, 0.64, 0.9, SMB_MANAGER_AUTHOR_FONT)
    end
    local nameY = y + (height - list.fontHgt) / 2
    local nameBudget = math.max(0, nameRight - nameLeft)
    if nameBudget > 0 then
        local displayName = SMBManager.smbListViewFitTitle(item.item, list.font, nameBudget)
        if item.item.isAvailable then
            if item.item.isActive then
                list:drawText(displayName, nameLeft, nameY, SMB_MANAGER_GHC:getR(), SMB_MANAGER_GHC:getG(), SMB_MANAGER_GHC:getB(), 0.9, list.font)
            elseif not item.item.isIncompatible then
                list:drawText(displayName, nameLeft, nameY, 0.9, 0.9, 0.9, 0.9, list.font)
            else
                list:drawText(displayName, nameLeft, nameY, 0.9, 0.45, 0.0, 0.9, list.font)
                item.tooltip = getText("UI_modselector_incompatibleWith")
                for value in pairs(item.item.incompatibleWith) do
                    item.tooltip = item.tooltip .. "\n" .. value
                end
            end
        else
            list:drawText(displayName, nameLeft, nameY, SMB_MANAGER_BHC:getR(), SMB_MANAGER_BHC:getG(), SMB_MANAGER_BHC:getB(), 0.9, list.font)
        end
    end
    return y + height
end

function SMBManager.smbListViewEnhance(list)
    if not list then
        return
    end
    if not list.smbManagerListEnhanced then
        list.smbOriginalDoDrawItem = list.doDrawItem
        list.smbManagerListEnhanced = true
    end
    list.doDrawItem = SMBManager.smbListViewDrawItem
end
