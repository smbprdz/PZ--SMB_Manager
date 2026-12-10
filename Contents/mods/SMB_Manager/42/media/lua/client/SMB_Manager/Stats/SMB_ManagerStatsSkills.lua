--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

if type(isServer) == "function" and isServer() then
    return
end

SMBManager = SMBManager or {} -- Shared client namespace for the ModSelector extension.
SMBManager.Stats = SMBManager.Stats or {} -- Telemetry surface of the clock display.

local SMB_XP_DELTA = {} -- XP ganho por pericia desde o ultimo commit.
local SMB_XP_LEVELS = {} -- Niveis que subiram no dia, com origem e destino.
local SMB_XP_BASE = nil -- Foto de XP da amostra anterior, a linha de base viva.
local SMB_XP_LEVEL_BASE = nil -- Foto de niveis da amostra anterior.
local SMB_XP_RECENT = nil -- Ultimo ganho, para o visor mostrar em tempo real.
local SMB_XP_RECENT_AT = 0 -- Quando aquele ganho aconteceu.
local SMB_XP_WINDOW = 4000 -- Milissegundos que um ganho fica visivel no relogio.
local SMB_XP_MAX_LEVELS = 32 -- Subidas guardadas por dia, teto de schema.
local SMB_XP_PERKS = {}
local SMB_XP_LOTE = nil
local SMB_XP_NAMES = {}
SMBManager.Stats.smbResetHooks = SMBManager.Stats.smbResetHooks or {}

local function smbXpName(perk)
    if not perk then
        return nil
    end
    local ok, nome = pcall(perk.getId, perk)
    if ok and type(nome) == "string" and nome ~= "" then
        return nome
    end
    ok, nome = pcall(perk.getName, perk)
    if ok and type(nome) == "string" and nome ~= "" then
        return nome
    end
    return nil
end

local function smbXpFracao(nome, ganho)
    local perk = SMB_XP_PERKS[nome]
    if not perk then
        return ganho
    end
    local nivel = (SMB_XP_LEVEL_BASE and SMB_XP_LEVEL_BASE[nome]) or 0
    local ok, limiar = pcall(perk.getXpForLevel, perk, nivel + 1)
    if not ok or type(limiar) ~= "number" or limiar <= 0 then
        return ganho
    end
    return ganho / limiar
end

local function smbXpVarrer(player, ler)
    local out = {}
    if not player or type(PerkFactory) ~= "table" or not PerkFactory.PerkList then
        return out
    end
    local lista = PerkFactory.PerkList
    local total = 0
    local ok, tamanho = pcall(lista.size, lista)
    if ok and type(tamanho) == "number" then
        total = tamanho
    end
    for i = 0, total - 1 do
        local pego, perk = pcall(lista.get, lista, i)
        if pego and perk then
            local nome = smbXpName(perk)
            if nome then

                SMB_XP_PERKS[nome] = perk
                local valor = ler(player, perk)
                if valor then
                    out[nome] = valor
                end
            end
        end
    end
    return out
end

local function smbXpLerXp(player, perk)
    local ok, xp = pcall(player.getXp, player)
    if not ok or not xp then
        return nil
    end
    local lido, valor = pcall(xp.getXP, xp, perk)
    if not lido or type(valor) ~= "number" then
        return nil
    end
    return valor
end

local function smbXpLerNivel(player, perk)
    local ok, nivel = pcall(player.getPerkLevel, player, perk)
    if not ok or type(nivel) ~= "number" then
        return nil
    end
    return nivel
end

function SMBManager.Stats.smbSkillSnapshot(player)
    local todos = smbXpVarrer(player, smbXpLerNivel)
    local out = {}
    for nome, nivel in pairs(todos) do
        if nivel > 0 then
            out[nome] = nivel
        end
    end
    return out
end

function SMBManager.Stats.smbSkillXpSnapshot(player)
    local todos = smbXpVarrer(player, smbXpLerXp)
    local out = {}
    for nome, valor in pairs(todos) do
        if valor > 0 then
            out[nome] = math.floor(valor)
        end
    end
    return out
end

function SMBManager.Stats.smbSkillXpAll(player)
    local todos = smbXpVarrer(player, smbXpLerXp)
    local out = {}
    for nome, valor in pairs(todos) do
        out[nome] = math.floor(valor)
    end
    return out
end

function SMBManager.Stats.smbSkillSeed(stored)
    if SMB_XP_BASE ~= nil then
        return
    end
    if type(stored) == "table" then
        SMB_XP_BASE = {}
        for nome, valor in pairs(stored) do
            SMB_XP_BASE[nome] = valor
        end
    end
end

local function smbXpNiveis(player)
    local agora = smbXpVarrer(player, smbXpLerNivel)
    if SMB_XP_LEVEL_BASE == nil then
        SMB_XP_LEVEL_BASE = agora
        return
    end
    for nome, nivel in pairs(agora) do
        local antes = SMB_XP_LEVEL_BASE[nome] or 0
        if nivel > antes and #SMB_XP_LEVELS < SMB_XP_MAX_LEVELS then
            SMB_XP_LEVELS[#SMB_XP_LEVELS + 1] = {
                perk = nome, de = antes, para = nivel
            }
        end
        SMB_XP_LEVEL_BASE[nome] = nivel
    end
end

function SMBManager.Stats.smbSkillSample(player)
    if not player then
        return
    end
    local agora = SMBManager.Stats.smbSkillXpSnapshot(player)
    if SMB_XP_BASE == nil then
        SMB_XP_BASE = agora
        return
    end

    local lote, melhorFracao = nil, 0
    local maior = nil
    for nome, valor in pairs(agora) do
        local antes = SMB_XP_BASE[nome] or 0
        local ganho = valor - antes
        if ganho > 0 then
            SMB_XP_DELTA[nome] = (SMB_XP_DELTA[nome] or 0) + ganho
            lote = lote or {}
            lote[#lote + 1] = nome
            local fracao = smbXpFracao(nome, ganho)
            if fracao > melhorFracao then
                maior, melhorFracao = nome, fracao
            end
        end
        SMB_XP_BASE[nome] = valor
    end
    local ganhoMaior = maior and (SMB_XP_DELTA[maior] or 0) or 0
    if maior then
        SMB_XP_RECENT = {perk = maior, amount = ganhoMaior}
        SMB_XP_RECENT_AT = getTimestampMs()

        SMB_XP_LOTE = {maior}
        for _, nome in ipairs(lote) do
            if nome ~= maior then
                SMB_XP_LOTE[#SMB_XP_LOTE + 1] = nome
            end
        end
    end
    smbXpNiveis(player)
end

local function smbPerkLimpar(texto)
    local limpo = string.upper(string.gsub(texto, "[^%a ]", ""))
    limpo = string.gsub(limpo, "%s+", " ")
    return (string.gsub(limpo, "^%s*(.-)%s*$", "%1"))
end

function SMBManager.Stats.smbPerkLabel(perk)
    if type(perk) ~= "string" or perk == "" then
        return nil
    end
    local cache = SMB_XP_NAMES[perk]
    if cache ~= nil then
        return cache
    end
    local resolvido = smbPerkLimpar(perk)
    if type(getText) == "function" then
        local chave = "UI_SMB_Manager_Perk_" .. perk
        local ok, texto = pcall(getText, chave)
        if ok and type(texto) == "string" and texto ~= "" and texto ~= chave then
            local limpo = smbPerkLimpar(texto)
            if limpo ~= "" then
                resolvido = limpo
            end
        end
    end
    SMB_XP_NAMES[perk] = resolvido
    return resolvido
end

function SMBManager.Stats.smbXpLote()
    return SMB_XP_LOTE
end

function SMBManager.Stats.smbXpFocus()
    if not SMB_XP_RECENT then
        return nil, 0
    end
    return SMB_XP_RECENT.perk, SMB_XP_DELTA[SMB_XP_RECENT.perk] or 0
end

function SMBManager.Stats.smbXpDelta()
    local out = {}
    for nome, ganho in pairs(SMB_XP_DELTA) do
        out[nome] = math.floor(ganho)
    end
    return out
end

function SMBManager.Stats.smbLevelDelta()
    return SMB_XP_LEVELS
end

function SMBManager.Stats.smbXpRecent()
    if not SMB_XP_RECENT then
        return nil
    end
    if getTimestampMs() - SMB_XP_RECENT_AT > SMB_XP_WINDOW then
        return nil
    end
    return SMB_XP_RECENT.perk, SMB_XP_RECENT.amount
end

function SMBManager.Stats.smbDeltaClearSkills()
    SMB_XP_DELTA = {}
    SMB_XP_LEVELS = {}
end

local function smbXpReset()
    SMB_XP_DELTA = {}
    SMB_XP_LEVELS = {}
    SMB_XP_BASE = nil
    SMB_XP_LEVEL_BASE = nil
    SMB_XP_RECENT = nil
    SMB_XP_LOTE = nil
end

table.insert(SMBManager.Stats.smbResetHooks, smbXpReset)
