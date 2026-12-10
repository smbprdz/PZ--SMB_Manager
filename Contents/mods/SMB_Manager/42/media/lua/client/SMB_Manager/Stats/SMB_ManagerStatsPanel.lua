--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

if type(isServer) == "function" and isServer() then
    return
end

require "OptionScreens/MainOptions"
require "ISUI/ISLabel"
require "SMB_Manager/Options/SMB_ManagerLayoutViewModel"
require "SMB_Manager/Stats/SMB_ManagerStatsDashboard"

local SMB_SP_VANILLA = nil -- O `create` original da tela de opcoes.
local SMB_SP_ADD_PAGE = nil -- O `addPage` vanilla preservado para reflow responsivo.
local SMB_SP_PAGINA = nil -- A pagina que a aba desenha, criada uma vez por tela.
local SMB_SP_VIDAS = nil -- As vidas lidas do cofre, em cache enquanto a aba vive.
local SMB_SP_BORDA = 10 -- `UI_BORDER_SPACING` da tela vanilla.
local SMB_SP_TENTADO = 0
local SMB_SP_DITO = false
local SMB_SP_HISTORY_ATTACHED = false
local SMB_SP_HISTORY_ATTEMPTS = 0
local SMB_SP_WARNING_HGT = getTextManager():getFontHeight(UIFont.Small) + 8

local function smbPanelFitTabs(tela)
    local tabs = tela and tela.tabs or nil
    if not tabs or not tabs.viewList or not SMBManager.Layout
            or type(SMBManager.Layout.smbTabPadding) ~= "function" then
        return
    end
    local widths = {}
    for _, view in ipairs(tabs.viewList) do
        widths[#widths + 1] = getTextManager():MeasureStringX(
            UIFont.Small, tostring(view.name or ""))
    end
    local padding, _, overflow = SMBManager.Layout.smbTabPadding(
        tabs:getWidth(), widths, 1, 8, 40)
    tabs.tabPadX = padding
    tabs.maxLength = 0
    for index, view in ipairs(tabs.viewList) do
        view.tabWidth = widths[index] + padding
        tabs.maxLength = math.max(tabs.maxLength, view.tabWidth)
    end
    if not overflow then
        tabs.scrollX = 0
        tabs.smoothScrollX = 0
        tabs.smoothScrollTargetX = nil
    elseif type(tabs.getActiveViewIndex) == "function"
            and type(tabs.ensureVisible) == "function" then
        tabs:ensureVisible(tabs:getActiveViewIndex())
    end
end

local function smbPanelAddPage(tela, name)
    local pagina = SMB_SP_ADD_PAGE(tela, name)
    smbPanelFitTabs(tela)
    return pagina
end

local function smbPanelPagina(tela)
    if type(tela.addPage) ~= "function" then
        return nil
    end
    return tela:addPage(getText("UI_SMB_Manager_StatsTab"))
end

local function smbPanelTempo(segundos)
    local total = math.floor(tonumber(segundos) or 0)
    local dias = math.floor(total / 86400)
    local horas = math.floor((total % 86400) / 3600)
    local minutos = math.floor((total % 3600) / 60)
    if dias > 0 then
        return dias .. " " .. getText("UI_SMB_Manager_TimeDays") .. ", "
            .. horas .. " " .. getText("UI_SMB_Manager_TimeHours")
    end
    if horas > 0 then
        return horas .. " " .. getText("UI_SMB_Manager_TimeHours") .. ", "
            .. minutos .. " " .. getText("UI_SMB_Manager_TimeMinutes")
    end
    return minutos .. " " .. getText("UI_SMB_Manager_TimeMinutes")
end

local function smbPanelMetric(vida, nome)
    local metricas = vida.metrics or {}
    local metrica = metricas[nome]
    if metrica and not metrica.available then
        return getText("UI_SMB_Manager_NotAvailable")
    end
    return tostring(vida[nome] or 0)
end

local function smbPanelLifeSort(a, b)
    return (a.realSeconds or -1) > (b.realSeconds or -1)
end

local function smbPanelVidas()
    if SMB_SP_VIDAS and #SMB_SP_VIDAS > 0 then
        return SMB_SP_VIDAS
    end
    local agora = getTimestampMs()
    if SMB_SP_VIDAS and agora - SMB_SP_TENTADO < 1000 then
        return SMB_SP_VIDAS
    end
    SMB_SP_TENTADO = agora
    SMB_SP_VIDAS = {}

    if not SMB_SP_DITO then
        SMB_SP_DITO = true
        local existe = type(_G["smbManagerStatsList"]) == "function"
        local ok, bruto = false, ""
        if type(SMBManager.smbRuntimeInvoke) == "function" then
            ok, bruto = SMBManager.smbRuntimeInvoke("smbManagerStatsList", "")
        end
    end
    if type(SMBManager) ~= "table" or type(SMBManager.Stats) ~= "table"
            or type(SMBManager.Stats.smbRecordList) ~= "function" then
        return SMB_SP_VIDAS
    end
    for _, chave in ipairs(SMBManager.Stats.smbRecordList("")) do
        local resumo = SMBManager.Stats.smbRecordSummary(chave)
        if resumo then
            SMB_SP_VIDAS[#SMB_SP_VIDAS + 1] = resumo
        end
    end

    table.sort(SMB_SP_VIDAS, smbPanelLifeSort)
    return SMB_SP_VIDAS
end

local function smbPanelRender(pagina)
    local fonte = getTextManager()
    local altura = fonte:getFontHeight(UIFont.Small) + 6
    local y = SMB_SP_BORDA
    local vidas = smbPanelVidas()
    if #vidas == 0 then
        pagina:drawText(getText("UI_SMB_Manager_StatsEmpty"),
            SMB_SP_BORDA, y, 1, 1, 1, 0.5, UIFont.Small)
        return
    end
    pagina:drawText(getText("UI_SMB_Manager_StatsLives") .. " " .. #vidas,
        SMB_SP_BORDA, y, 1, 1, 1, 1, UIFont.Small)
    y = y + altura + SMB_SP_BORDA
    for _, vida in ipairs(vidas) do

        local modo = vida.raiz == "servers"
            and getText("UI_SMB_Manager_StatsServer")
            or getText("UI_SMB_Manager_StatsSolo")

        local quem = vida.nome ~= "" and vida.nome
            or string.sub(vida.characterId or "?", 1, 8)
        local onde = vida.mundo ~= "" and vida.mundo or modo
        local titulo = quem .. "  " .. onde
        pagina:drawText(titulo, SMB_SP_BORDA, y, 1, 1, 1, 1, UIFont.Small)
        local linha = smbPanelMetric(vida, "kills") .. " "
            .. getText("UI_SMB_Manager_ClockKill")
            .. "   " .. smbPanelMetric(vida, "survivalHours") .. " "
            .. getText("UI_SMB_Manager_ClockH")
            .. "   " .. (vida.metrics and vida.metrics.realSeconds
                and vida.metrics.realSeconds.available
                and smbPanelTempo(vida.realSeconds)
                or getText("UI_SMB_Manager_NotAvailable"))
        pagina:drawText(linha, SMB_SP_BORDA + 160, y, 1, 1, 1, 0.5, UIFont.Small)
        y = y + altura
    end
end

local function smbPanelCreate(tela)
    SMB_SP_VANILLA(tela)

    SMB_SP_VIDAS = nil
    local pagina = smbPanelPagina(tela)
    if not pagina then
        return
    end
    SMB_SP_PAGINA = pagina
    local warning = ISLabel:new(SMB_SP_BORDA, SMB_SP_BORDA,
        SMB_SP_WARNING_HGT, getText("UI_SMB_Manager_StatsStaleWarning"),
        0.9, 0.75, 0.3, 1, UIFont.Small, true)
    warning:initialise()
    warning:instantiate()
    warning:setVisible(false)
    warning:setAnchorLeft(true)
    warning:setAnchorRight(true)
    pagina:addChild(warning)
    local dashboard = SMBManager.Stats.Dashboard:new(SMB_SP_BORDA,
        SMB_SP_BORDA + SMB_SP_WARNING_HGT,
        pagina:getWidth() - SMB_SP_BORDA * 2,
        pagina:getHeight() - SMB_SP_BORDA * 2 - SMB_SP_WARNING_HGT,
        smbPanelVidas(), smbPanelVidas)
    dashboard:initialise()
    dashboard:instantiate()
    dashboard:setAnchorLeft(true)
    dashboard:setAnchorRight(true)
    dashboard:setAnchorTop(true)
    dashboard:setAnchorBottom(true)
    dashboard.joypadParent = pagina
    dashboard.smbPairWarning = warning
    pagina:addChild(dashboard)
    pagina:insertNewLineOfButtons(dashboard)
    pagina:setScrollHeight(pagina:getHeight())
end

local function smbPanelInstall()
    if SMB_SP_VANILLA or type(MainOptions) ~= "table" then
        return
    end
    if type(MainOptions.create) ~= "function" then
        return
    end
    SMB_SP_VANILLA = MainOptions.create
    MainOptions.create = smbPanelCreate
    if not SMB_SP_ADD_PAGE and type(MainOptions.addPage) == "function" then
        SMB_SP_ADD_PAGE = MainOptions.addPage
        MainOptions.addPage = smbPanelAddPage
    end
end

local function smbPanelHistoryMigrationRetry()
    SMB_SP_HISTORY_ATTEMPTS = SMB_SP_HISTORY_ATTEMPTS + 1
    local pronto = false
    if SMBManager.Stats
            and type(SMBManager.Stats.smbHistoryMigrateAll) == "function" then
        local reached, ok = pcall(SMBManager.Stats.smbHistoryMigrateAll)
        if not reached then
            print("SMB Manager: history migration stopped detail="
                .. tostring(ok) .. ".")
            Events.OnPreUIDraw.Remove(smbPanelHistoryMigrationRetry)
            SMB_SP_HISTORY_ATTACHED = false
            SMB_SP_HISTORY_ATTEMPTS = 0
            return
        end
        pronto = ok == true
    end
    if pronto or SMB_SP_HISTORY_ATTEMPTS >= 120 then
        Events.OnPreUIDraw.Remove(smbPanelHistoryMigrationRetry)
        SMB_SP_HISTORY_ATTACHED = false
        SMB_SP_HISTORY_ATTEMPTS = 0
    end
end

local function smbPanelScheduleHistoryMigration()
    if SMB_SP_HISTORY_ATTACHED then
        return
    end
    SMB_SP_HISTORY_ATTACHED = true
    SMB_SP_HISTORY_ATTEMPTS = 0
    Events.OnPreUIDraw.Add(smbPanelHistoryMigrationRetry)
end

smbPanelInstall()
Events.OnMainMenuEnter.Add(smbPanelScheduleHistoryMigration)
