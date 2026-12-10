--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

require "OptionScreens/ModSelector/ISModsHelpPanel"

SMBManager = SMBManager or {} -- Shared client namespace for the ModSelector extension.

local SMB_MANAGER_HELP_SECTIONS = 9 -- Number of help sections written for this screen.

function SMBManager.smbHelpText()
    local text = ""
    for index = 1, SMB_MANAGER_HELP_SECTIONS do
        text = text .. getText("UI_SMB_Manager_Help" .. index)
    end
    return text
end

function SMBManager.smbHelpCreateChildren(panel)
    SMBManager.smbHelpOriginalCreate(panel)
    if not panel.richText then
        return
    end
    panel.richText:setText(SMBManager.smbHelpText())
    panel.richText:paginate()
end

function SMBManager.smbHelpEnhance()
    if not ISModsHelpPanel or ISModsHelpPanel.smbHelpPatched then
        return
    end
    if type(ISModsHelpPanel.createChildren) ~= "function" then
        return
    end
    SMBManager.smbHelpOriginalCreate = ISModsHelpPanel.createChildren
    ISModsHelpPanel.createChildren = SMBManager.smbHelpCreateChildren
    ISModsHelpPanel.smbHelpPatched = true
end

SMBManager.smbHelpEnhance()
