--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

if type(isServer) == "function" and isServer() then
    return
end

require "XpSystem/ISUI/ISCharacterScreen"
require "ISUI/ISPostDeathUI"

local SMB_PT_FONT = nil -- Altura da fonte pequena, medida uma vez.
local SMB_PT_VANILLA = nil -- O render original da tela, guardado na instalacao.
local SMB_PT_MORTE = nil -- O `addToUIManager` original da tela da morte.
local SMB_PT_BORDA = 10 -- `UI_BORDER_SPACING` da tela vanilla.

local function smbPlaytimeAltura()
    if not SMB_PT_FONT then
        SMB_PT_FONT = getTextManager():getFontHeight(UIFont.Small)
    end
    return SMB_PT_FONT + 6
end

local function smbPlaytimeTexto(segundos)
    local total = math.floor(tonumber(segundos) or 0)
    local dias = math.floor(total / 86400)
    local horas = math.floor((total % 86400) / 3600)
    local minutos = math.floor((total % 3600) / 60)
    local partes = {}
    if dias > 0 then
        partes[#partes + 1] = dias .. " " .. getText("UI_SMB_Manager_TimeDays")
    end
    if dias > 0 or horas > 0 then
        partes[#partes + 1] = horas .. " " .. getText("UI_SMB_Manager_TimeHours")
    end
    partes[#partes + 1] = minutos .. " " .. getText("UI_SMB_Manager_TimeMinutes")
    return table.concat(partes, ", ")
end

local function smbPlaytimeColuna()
    local fonte = getTextManager()
    local a = fonte:MeasureStringX(UIFont.Small,
        getText("IGUI_char_Favourite_Weapon"))
    local b = fonte:MeasureStringX(UIFont.Small,
        getText("IGUI_char_Zombies_Killed"))
    local c = fonte:MeasureStringX(UIFont.Small,
        getText("IGUI_char_Survived_For"))
    return 20 + math.max(a, math.max(b, c))
end

local function smbPlaytimeLinha(tela)
    local base = tela:getHeight() - smbPlaytimeAltura() - SMB_PT_BORDA
    local relogio = UIManager.getClock()
    local visivel = relogio ~= nil and relogio:isDateVisible()
        and instanceof(tela.char, "IsoPlayer")
    return visivel and (base + smbPlaytimeAltura()) or base
end

local function smbPlaytimeRender(tela)
    SMB_PT_VANILLA(tela)
    if type(SMBManager) ~= "table" or type(SMBManager.Stats) ~= "table" then
        return
    end
    if type(SMBManager.Stats.smbPlaytime) ~= "function" then
        return
    end
    local pessoal = SMBManager.Stats.smbPlaytime()
    local x = smbPlaytimeColuna()
    local z = smbPlaytimeLinha(tela)
    tela:drawTextRight(getText("UI_SMB_Manager_RealTime"), x, z,
        1, 1, 1, 1, UIFont.Small)

    tela:drawText(smbPlaytimeTexto(pessoal), x + SMB_PT_BORDA, z,
        1, 1, 1, 0.5, UIFont.Small)

    tela:setHeightAndParentHeight(tela:getHeight() + smbPlaytimeAltura())
end

local function smbPlaytimeHoras(segundos)
    local total = math.floor(tonumber(segundos) or 0)
    local horas = math.floor(total / 3600)
    local minutos = math.floor((total % 3600) / 60)
    if horas > 0 then
        return horas .. " " .. getText("UI_SMB_Manager_TimeHours") .. ", "
            .. minutos .. " " .. getText("UI_SMB_Manager_TimeMinutes")
    end
    return minutos .. " " .. getText("UI_SMB_Manager_TimeMinutes")
end

local function smbPlaytimeMorte(painel)
    local pronto = type(SMBManager) == "table" and type(SMBManager.Stats) == "table"
        and type(SMBManager.Stats.smbPlaytime) == "function"
    if pronto and type(painel.lines) == "table" and not painel.smbPlaytimeLinha then
        painel.smbPlaytimeLinha = true
        local ok, pessoal = pcall(SMBManager.Stats.smbPlaytime)
        if ok and type(pessoal) == "number" and pessoal > 0 then

            table.insert(painel.lines, 2, getText("UI_SMB_Manager_DeathRealTime",
                smbPlaytimeHoras(pessoal)))
        end
    end
    SMB_PT_MORTE(painel)
end

local function smbPlaytimeInstall()
    if type(ISCharacterScreen) == "table" and not SMB_PT_VANILLA then
        SMB_PT_VANILLA = ISCharacterScreen.render
        ISCharacterScreen.render = smbPlaytimeRender
    end
    if type(ISPostDeathUI) == "table" and not SMB_PT_MORTE then
        SMB_PT_MORTE = ISPostDeathUI.addToUIManager
        ISPostDeathUI.addToUIManager = smbPlaytimeMorte
    end
end

smbPlaytimeInstall()
