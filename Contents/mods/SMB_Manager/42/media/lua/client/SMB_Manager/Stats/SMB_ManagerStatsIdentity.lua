--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

SMBManager = SMBManager or {} -- Shared client namespace for the ModSelector extension.
SMBManager.Stats = SMBManager.Stats or {} -- Telemetry surface of the clock display.

local SMB_ID_CATALOG = "catalog" -- Chave do catalogo dentro do cofre.
local SMB_ID_SCHEMA = 2 -- Versao gravada, que tambem fecha a janela de migracao.
local SMB_ID_RECORD_INDEX_VERSION = 1 -- Indice read-model separado da identidade.
local SMB_ID_WORLD = nil -- Identidade do mundo nesta sessao, uma vez resolvida.
local SMB_ID_CHARACTER = nil -- Identidade do personagem nesta sessao.
local SMB_ID_BRANCH = nil -- Ramo temporal do save, pareado ao backup de stats.
local SMB_ID_MODE = nil -- Contexto do save (solo/multiplayer), congelado.
local SMB_ID_SAVE_PATH = nil -- Caminho absoluto validado pelo Runtime.
local SMB_ID_MUNDO = nil -- Chave de mundo com que a resolucao aconteceu, congelada.
local SMB_ID_DIGITAL = nil -- Digital de personagem com que a resolucao aconteceu, congelada.
local SMB_ID_DONE = false -- Se a resolucao ja aconteceu nesta sessao.
local SMB_ID_PAIR_STATE = nil -- Estado live, paired ou stats_stale do save atual.
local SMB_ID_PAIR_CHECK_AT = 0 -- Ultima leitura do estado pareado.
local SMB_ID_ROTULO_VIDA = ""
local SMB_ID_ROTULO_MUNDO = ""
local SMB_ID_TOTAL = 0
local SMB_ID_TOTAL_SINCE = ""
local SMB_ID_HORA_VISTA = nil
local SMB_ID_HORA_TRAVA = nil
SMBManager.Stats.smbResetHooks = SMBManager.Stats.smbResetHooks or {}

local function smbIdHash(texto)
    local h = 5381
    for i = 1, #texto do
        h = (h * 33 + string.byte(texto, i)) % 4294967296
    end
    return string.format("%08x", h)
end

local function smbIdText(valor)
    return (type(valor) == "string" and valor ~= "") and valor or ""
end

local function smbIdCall(alvo, metodo, ...)
    if not alvo or type(metodo) ~= "function" then
        return nil
    end
    local ok, valor = pcall(metodo, alvo, ...)
    return ok and valor or nil
end

local function smbIdGlobal(nome)
    if type(_G[nome]) ~= "function" then
        return nil
    end
    local ok, valor = pcall(_G[nome])
    return ok and valor or nil
end

local function smbIdWorldKey()
    local cliente = smbIdGlobal("isClient") == true
    if cliente then
        local endereco = smbIdText(smbIdGlobal("getServerAddress"))
        local porta = tostring(smbIdGlobal("getServerPort") or "")
        local nome = smbIdText(smbIdGlobal("getServerName"))
        return "mp-" .. smbIdHash(endereco .. ":" .. porta .. ":" .. nome)
    end
    local mundo = smbIdGlobal("getWorld")
    local pasta = smbIdCall(mundo, mundo and mundo.getWorld)
    return "sp-" .. smbIdHash(smbIdText(pasta))
end

local function smbIdNames(player)
    local desc = smbIdCall(player, player.getDescriptor)
    local nome = smbIdText(smbIdCall(desc, desc and desc.getForename))
    local sobrenome = smbIdText(smbIdCall(desc, desc and desc.getSurname))
    if nome == "" and sobrenome == "" then
        return nil, nil
    end
    return nome, sobrenome
end

local function smbIdRotuloMundo()
    if smbIdGlobal("isClient") == true then
        return smbIdText(smbIdGlobal("getServerName"))
    end
    local mundo = smbIdGlobal("getWorld")
    return smbIdText(smbIdCall(mundo, mundo and mundo.getWorld))
end

function SMBManager.Stats.smbIdentityLabels()
    return SMB_ID_ROTULO_VIDA, SMB_ID_ROTULO_MUNDO
end

local function smbIdFingerprint(nome, sobrenome)
    return smbIdHash(nome .. "\1" .. sobrenome)
end

local function smbIdLegacyFingerprint(nome, sobrenome)
    local conta = smbIdText(smbIdGlobal("getOnlineUsername"))
    return smbIdHash(conta .. "\1" .. nome .. "\1" .. sobrenome)
end

local function smbIdMint()
    if type(SMBManager.smbRuntimeInvoke) ~= "function" then
        return nil
    end
    local ok, valor = SMBManager.smbRuntimeInvoke("smbManagerStatsIdentity")
    if not ok or type(valor) ~= "string" or #valor < 8 then
        return nil
    end
    return valor
end

local function smbIdCurrentSavePath()
    if type(getCurrentSaveName) ~= "function" then
        return nil
    end
    local ok, raw = pcall(getCurrentSaveName)
    if not ok or type(raw) ~= "string" or raw == "" then
        return nil
    end
    if string.match(raw, "^[A-Za-z]:[\\/]")
            or string.sub(raw, 1, 1) == "\\"
            or string.sub(raw, 1, 1) == "/" then
        return raw
    end
    if type(getAbsoluteSaveFolderName) == "function" then
        local converted, absolute = pcall(getAbsoluteSaveFolderName, raw)
        if converted and type(absolute) == "string" and absolute ~= "" then
            return absolute
        end
    end
    return nil
end

local function smbIdGameBuild()
    if type(getCore) ~= "function" then
        return "42.20.4"
    end
    local ok, core = pcall(getCore)
    if not ok or not core or type(core.getVersion) ~= "function" then
        return "42.20.4"
    end
    local read, version = pcall(core.getVersion, core)
    return read and type(version) == "string" and version ~= ""
        and (string.match(version, "^(%d+%.%d+%.%d+)") or version)
        or "42.20.4"
end

local function smbIdMode()
    return smbIdGlobal("isClient") == true and "multiplayer" or "solo"
end

local function smbIdParseMarker(payload)
    if type(payload) ~= "string" then
        return nil
    end
    local world, branch, mode, folder = string.match(payload,
        "^([0-9a-f%-]+)|([0-9a-f%-]+)|([^|]+)|(.+)$")
    if not world or not branch or not mode or not folder then
        return nil
    end
    return {worldId = world, branchId = branch, mode = mode,
        saveFolder = folder}
end

local function smbIdResolveCharacter(marker, fingerprint, hours,
        preferredCharacterId)
    if not marker or type(SMBManager.smbRuntimeCharacterIdentityAvailable)
            ~= "function"
            or not SMBManager.smbRuntimeCharacterIdentityAvailable() then
        return nil, false
    end
    local ok, payload = SMBManager.smbRuntimeCharacterIdentity(
        marker.savePath, marker.worldId, marker.branchId, fingerprint, hours,
        preferredCharacterId or "")
    if not ok or type(payload) ~= "string" then
        return nil, true
    end
    local character = string.match(payload,
        "^([0-9a-f%-]+)|%d+|[%d%.]+$")
    return character, true
end

local function smbIdEnsureMarker(savePath, preferredWorldId)
    if not savePath or type(SMBManager.smbRuntimeIdentityAvailable) ~= "function"
            or not SMBManager.smbRuntimeIdentityAvailable() then
        return nil
    end
    local mode = smbIdMode()
    local build = smbIdGameBuild()
    local authority = "lua"
    local ok, payload
    if preferredWorldId and preferredWorldId ~= "" then
        ok, payload = SMBManager.smbRuntimeWorldIdentityAdopt(savePath,
            preferredWorldId, mode, build, "", "", authority)
    else
        ok, payload = SMBManager.smbRuntimeWorldIdentity(savePath, mode,
            build, "", "", authority)
    end
    if not ok then
        return nil
    end
    local marker = smbIdParseMarker(payload)
    if not marker then
        return nil
    end
    marker.savePath = savePath
    marker.mode = mode
    return marker
end

local function smbIdReadPairState(savePath)
    if not savePath or type(SMBManager.smbRuntimeStatsPairAvailable)
            ~= "function" or not SMBManager.smbRuntimeStatsPairAvailable() then
        return nil
    end
    local ok, payload = SMBManager.smbRuntimeStatsPairState(savePath)
    if not ok or type(payload) ~= "string" then
        return nil
    end
    return string.match(payload, "^([^|]+)")
end

local function smbIdReadCatalog()
    if type(SMBManager.smbRuntimeInvoke) ~= "function" then
        return nil
    end
    local ok, texto = SMBManager.smbRuntimeInvoke("smbManagerStatsRead",
        SMB_ID_CATALOG)
    if not ok then
        return nil
    end
    return type(texto) == "string" and texto or ""
end

local function smbIdEntry(entrada)
    return {
        worldId = string.match(entrada, '"worldId":"([%w%-]+)"'),
        characterId = string.match(entrada, '"characterId":"([%w%-]+)"'),
        branchId = string.match(entrada, '"branchId":"([%w%-]+)"'),
        fingerprint = string.match(entrada,
            '"fingerprint":"([0-9a-f]+)"'),
        lastHours = tonumber(string.match(entrada, '"lastHours":(%d+)')) or 0
    }
end

local function smbIdFind(texto, mundo, digital)
    if not texto or texto == "" or not digital then
        return nil
    end
    local alvo = '"key":"' .. mundo .. "/" .. digital .. '"'
    for entrada in string.gmatch(texto, "{[^{}]-}") do
        if string.find(entrada, alvo, 1, true) then
            local achado = smbIdEntry(entrada)
            if achado.worldId and achado.characterId then
                return achado
            end
        end
    end
    return nil
end

local function smbIdFindWorld(texto, worldId, digital, branchId)
    if not texto or texto == "" or not worldId or not digital then
        return nil
    end
    local suffix = "/" .. digital .. '"'
    local best = nil
    for entrada in string.gmatch(texto, "{[^{}]-}") do
        local achado = smbIdEntry(entrada)
        local chave = string.match(entrada, '"key":"([^"]+)"')
        local branchMatches = not achado.branchId or not branchId
            or achado.branchId == branchId
        local fingerprintMatches = achado.fingerprint == digital
            or chave and string.sub(chave, -#suffix) == suffix
        if achado.worldId == worldId and chave
                and fingerprintMatches and branchMatches
                and (not best or achado.lastHours > best.lastHours) then
            best = achado
        end
    end
    return best
end

local function smbIdMigrate(texto, mundo)
    if not string.find(texto, '"schemaVersion":' .. tostring(SMB_ID_SCHEMA - 1),
            1, true) then
        return nil
    end
    local alvo = '"key":"' .. mundo .. "/"
    local unico = nil
    for entrada in string.gmatch(texto, "{[^{}]-}") do
        if string.find(entrada, alvo, 1, true) then
            local achado = smbIdEntry(entrada)
            if not achado.worldId or not achado.characterId then
                return nil
            end
            if unico and unico.characterId ~= achado.characterId then
                return nil
            end
            if not unico or achado.lastHours > unico.lastHours then
                unico = achado
            end
        end
    end
    return unico
end

local function smbIdReadTotal(texto)
    SMB_ID_TOTAL = tonumber(string.match(texto or "", '"totalReal":(%d+)')) or 0
    SMB_ID_TOTAL_SINCE =
        string.match(texto or "", '"totalSince":"([%d%-]+)"') or ""
end

local function smbIdEntriesBlock(texto)
    return string.match(texto or "", '"entries"%s*:%s*(%[.-%])') or "[]"
end

local function smbIdRecordIndexRead(texto)
    local bloco = string.match(texto or "",
        '"recordIndex"%s*:%s*(%[.-%])') or "[]"
    local indice = {}
    for entrada in string.gmatch(bloco, "{[^{}]-}") do
        local chave = string.match(entrada, '"key":"([^"]+)"')
        local mundo = string.match(entrada,
            '"worldId"%s*:%s*"([%w%-]+)"')
        local personagem = string.match(entrada,
            '"characterId"%s*:%s*"([%w%-]+)"')
        local branch = string.match(entrada,
            '"branchId"%s*:%s*"([%w%-]+)"')
        local horas = tonumber(string.match(entrada,
            '"lastHours"%s*:%s*(%-?%d+)')) or 0
        if chave and chave ~= "" and mundo and personagem then
            indice[chave] = '{"key":"' .. chave
                .. '","worldId":"' .. mundo
                .. '","characterId":"' .. personagem .. '"'
                .. (branch and ',"branchId":"' .. branch .. '"' or "")
                .. ',"lastHours":' .. string.format("%d", math.max(0, horas))
                .. '}'
        end
    end
    return indice
end

local function smbIdRecordIndexScan(indice)
    if type(SMBManager.Stats.smbRecordList) ~= "function"
            or type(SMBManager.smbRuntimeInvoke) ~= "function" then
        return indice, 0
    end
    local totalReal = 0
    local chaves = SMBManager.Stats.smbRecordList("")
    for _, chave in ipairs(chaves) do
        local ok, json = SMBManager.smbRuntimeInvoke("smbManagerStatsRead",
            chave)
        if ok and type(json) == "string" and json ~= "" then
            local mundo = string.match(json,
                '"worldId"%s*:%s*"([%w%-]+)"')
            local personagem = string.match(json,
                '"characterId"%s*:%s*"([%w%-]+)"')
            local branch = string.match(json,
                '"branchId"%s*:%s*"([%w%-]+)"')
            local horas = tonumber(string.match(json,
                '"survivalHours"%s*:%s*{%s*"value"%s*:%s*(%-?%d+)')) or 0
            local real = tonumber(string.match(json,
                '"realSeconds"%s*:%s*{%s*"value"%s*:%s*(%-?%d+)')) or 0
            if mundo and personagem then
                totalReal = totalReal + math.max(0, real)
                indice[chave] = '{"key":"' .. chave
                    .. '","worldId":"' .. mundo
                    .. '","characterId":"' .. personagem .. '"'
                    .. (branch and ',"branchId":"' .. branch .. '"' or '')
                    .. ',"lastHours":' .. string.format("%d", math.max(0, horas))
                    .. '}'
            end
        end
    end
    return indice, totalReal
end

function SMBManager.Stats.smbPlaytimeTotal()
    return SMB_ID_TOTAL, SMB_ID_TOTAL_SINCE
end

local function smbIdWrite(texto, mundo, digital, worldId, characterId, horas,
        realDelta, hoje)
    local catalogKey = SMB_ID_BRANCH and worldId .. "/" .. SMB_ID_BRANCH
        .. "/" .. characterId or mundo .. "/" .. digital
    local alvo = '"key":"' .. catalogKey .. '"'
    local guardadas = {}
    for entrada in string.gmatch(smbIdEntriesBlock(texto), "{[^{}]-}") do
        local mesmaChave = string.find(entrada, alvo, 1, true) ~= nil
        local existente = smbIdEntry(entrada)
        local mesmaVida = existente.worldId == worldId
            and existente.characterId == characterId
            and (not existente.branchId or not SMB_ID_BRANCH
                or existente.branchId == SMB_ID_BRANCH)
        if not mesmaChave and not mesmaVida then
            guardadas[#guardadas + 1] = entrada
        end
    end
    guardadas[#guardadas + 1] = "{" .. alvo
        .. ',"worldId":"' .. worldId .. '"'
        .. ',"characterId":"' .. characterId .. '"'
        .. (SMB_ID_BRANCH and ',"branchId":"' .. SMB_ID_BRANCH .. '"' or "")
        .. ',"fingerprint":"' .. digital .. '"'
        .. ',"lastHours":' .. string.format("%d", math.floor(horas)) .. "}"

    smbIdReadTotal(texto)
    if SMB_ID_TOTAL_SINCE == "" and type(hoje) == "string" and hoje ~= "" then
        SMB_ID_TOTAL_SINCE = hoje
    end
    local indice, totalReal = smbIdRecordIndexScan(
        smbIdRecordIndexRead(texto))
    SMB_ID_TOTAL = math.max(SMB_ID_TOTAL, math.floor(totalReal or 0))
    local chavesIndice = {}
    for chave in pairs(indice) do
        chavesIndice[#chavesIndice + 1] = chave
    end
    table.sort(chavesIndice)
    local linhasIndice = {}
    for _, chave in ipairs(chavesIndice) do
        linhasIndice[#linhasIndice + 1] = indice[chave]
    end
    local json = '{"schemaVersion":' .. tostring(SMB_ID_SCHEMA)
        .. ',"totalReal":' .. string.format("%d", SMB_ID_TOTAL)
        .. ',"totalSince":"' .. SMB_ID_TOTAL_SINCE .. '"'
        .. ',"entries":[' .. table.concat(guardadas, ",") .. "]"
        .. ',"recordIndexVersion":' .. tostring(SMB_ID_RECORD_INDEX_VERSION)
        .. ',"recordIndex":[' .. table.concat(linhasIndice, ",") .. "]}"
    local ok = SMBManager.smbRuntimeInvoke("smbManagerStatsWrite",
        SMB_ID_CATALOG, json)
    return ok == true
end

local function smbIdHoraEstavel(hours)
    local antes = SMB_ID_HORA_VISTA
    SMB_ID_HORA_VISTA = hours
    return antes ~= nil and hours >= antes
end

function SMBManager.Stats.smbIdentity(player, hours)
    if SMB_ID_DONE then

        if SMB_ID_HORA_TRAVA and hours < SMB_ID_HORA_TRAVA - 0.01 then
            if type(SMBManager.Stats.smbForget) == "function" then
                SMBManager.Stats.smbForget()
            end
            SMB_ID_DONE = false
            SMB_ID_WORLD, SMB_ID_CHARACTER = nil, nil
            SMB_ID_MUNDO, SMB_ID_DIGITAL = nil, nil
            SMB_ID_HORA_VISTA = hours
            SMB_ID_HORA_TRAVA = nil
            return nil, nil
        end
        SMB_ID_HORA_TRAVA = math.max(SMB_ID_HORA_TRAVA or hours, hours)
        return SMB_ID_WORLD, SMB_ID_CHARACTER
    end
    if not smbIdHoraEstavel(hours) then
        return nil, nil
    end
    if not player then
        return nil, nil
    end
    local nome, sobrenome = smbIdNames(player)
    if not nome then

        return nil, nil
    end
    local texto = smbIdReadCatalog()

    smbIdReadTotal(texto)
    if texto == nil then

        return nil, nil
    end

    local mundo = smbIdWorldKey()
    local digital = smbIdFingerprint(nome, sobrenome)
    local legacyDigital = smbIdLegacyFingerprint(nome, sobrenome)
    local achado = smbIdFind(texto, mundo, digital)
        or smbIdFind(texto, mundo, legacyDigital)
        or smbIdMigrate(texto, mundo)
    local savePath = smbIdCurrentSavePath()
    local legacyWorld = achado and not achado.branchId
        and hours >= achado.lastHours
        and achado.worldId or nil
    local marker = smbIdEnsureMarker(savePath, legacyWorld)
    if marker then
        if not achado or achado.worldId ~= marker.worldId
                or achado.branchId and achado.branchId ~= marker.branchId then
            achado = smbIdFindWorld(texto, marker.worldId, digital,
                marker.branchId)
                or smbIdFindWorld(texto, marker.worldId, legacyDigital,
                    marker.branchId)
        end
        SMB_ID_WORLD = marker.worldId
        SMB_ID_BRANCH = marker.branchId
        SMB_ID_MODE = marker.mode
        SMB_ID_SAVE_PATH = marker.savePath
        SMB_ID_PAIR_STATE = smbIdReadPairState(marker.savePath)
    end

    if not marker and savePath then
        marker = smbIdEnsureMarker(savePath, SMB_ID_WORLD)
        if marker then
            SMB_ID_WORLD = marker.worldId
            SMB_ID_BRANCH = marker.branchId
            SMB_ID_MODE = marker.mode
            SMB_ID_SAVE_PATH = marker.savePath
            SMB_ID_PAIR_STATE = smbIdReadPairState(marker.savePath)
        end
    end

    local preferredCharacter = achado and not achado.branchId
        and hours >= achado.lastHours
        and achado.characterId or nil
    local resolvedCharacter, characterSupported = smbIdResolveCharacter(
        marker, digital, hours, preferredCharacter)
    if characterSupported then
        if not resolvedCharacter then
            return nil, nil
        end
        SMB_ID_CHARACTER = resolvedCharacter
    elseif achado and hours >= achado.lastHours then
        SMB_ID_WORLD = SMB_ID_WORLD or achado.worldId
        SMB_ID_CHARACTER = achado.characterId
    else
        local mundoNovo = SMB_ID_WORLD or (achado and achado.worldId)
            or smbIdMint()
        local vidaNova = smbIdMint()
        if not mundoNovo or not vidaNova then
            return nil, nil
        end
        SMB_ID_WORLD = mundoNovo
        SMB_ID_CHARACTER = vidaNova
    end

    SMB_ID_MUNDO = mundo
    SMB_ID_DIGITAL = digital

    SMB_ID_ROTULO_VIDA = (nome .. " " .. sobrenome):gsub("^%s*(.-)%s*$", "%1")
    SMB_ID_ROTULO_MUNDO = smbIdRotuloMundo()

    SMB_ID_HORA_TRAVA = hours
    smbIdWrite(texto, mundo, digital, SMB_ID_WORLD, SMB_ID_CHARACTER, hours)
    SMB_ID_DONE = true
    return SMB_ID_WORLD, SMB_ID_CHARACTER
end

function SMBManager.Stats.smbIdentityTouch(hours, realDelta, hoje)
    if not SMB_ID_DONE then
        return false
    end
    local texto = smbIdReadCatalog()
    if texto == nil then
        return false
    end
    return smbIdWrite(texto, SMB_ID_MUNDO, SMB_ID_DIGITAL,
        SMB_ID_WORLD, SMB_ID_CHARACTER, hours, realDelta, hoje)
end

function SMBManager.Stats.smbIdentityCurrent()
    return SMB_ID_WORLD, SMB_ID_CHARACTER, SMB_ID_BRANCH, SMB_ID_MODE,
        SMB_ID_SAVE_PATH
end

function SMBManager.Stats.smbPairState(force)
    local now = type(getTimestampMs) == "function" and getTimestampMs() or 0
    local savePath = SMB_ID_SAVE_PATH or smbIdCurrentSavePath()
    if force == true or SMB_ID_PAIR_STATE == nil
            or now - SMB_ID_PAIR_CHECK_AT >= 1000 then
        SMB_ID_PAIR_CHECK_AT = now
        SMB_ID_PAIR_STATE = smbIdReadPairState(savePath)
    end
    return SMB_ID_PAIR_STATE or "unknown"
end

function SMBManager.Stats.smbPairStateSet(state)
    SMB_ID_PAIR_STATE = state
    SMB_ID_PAIR_CHECK_AT = type(getTimestampMs) == "function"
        and getTimestampMs() or 0
end

function SMBManager.Stats.smbRecordKey()
    if not SMB_ID_WORLD or not SMB_ID_CHARACTER or not SMB_ID_MUNDO then
        return nil
    end
    local raiz = string.sub(SMB_ID_MUNDO, 1, 3) == "mp-" and "servers" or "solo"
    if SMB_ID_BRANCH then
        return raiz .. "/" .. SMB_ID_WORLD .. "/branches/" .. SMB_ID_BRANCH
            .. "/characters/" .. SMB_ID_CHARACTER
    end
    return raiz .. "/" .. SMB_ID_WORLD .. "/characters/" .. SMB_ID_CHARACTER
end

function SMBManager.Stats.smbRecordLegacyKey()
    if not SMB_ID_WORLD or not SMB_ID_CHARACTER or not SMB_ID_MUNDO then
        return nil
    end
    local raiz = string.sub(SMB_ID_MUNDO, 1, 3) == "mp-" and "servers" or "solo"
    return raiz .. "/" .. SMB_ID_WORLD .. "/characters/" .. SMB_ID_CHARACTER
end

local function smbIdReset()
    SMB_ID_DONE = false
    SMB_ID_WORLD = nil
    SMB_ID_CHARACTER = nil
    SMB_ID_BRANCH = nil
    SMB_ID_MODE = nil
    SMB_ID_SAVE_PATH = nil
    SMB_ID_MUNDO = nil
    SMB_ID_DIGITAL = nil
    SMB_ID_PAIR_STATE = nil
    SMB_ID_PAIR_CHECK_AT = 0
end

table.insert(SMBManager.Stats.smbResetHooks, smbIdReset)
