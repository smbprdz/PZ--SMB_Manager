--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

require "SMB_Manager/SMB_ManagerStorage"
SMBManager = SMBManager or {} -- Shared client namespace for the ModSelector extension.

local SMB_MANAGER_TEST_TRIGGER = "SMB_Manager_SelfTest.ini" -- Presence of this file in Lua enables the run.
local SMB_MANAGER_TEST_TAG = "SMB SELFTEST" -- Prefix every result line carries in console.txt.
local SMB_MANAGER_TEST_PASSED = 0 -- Checks that met their expectation.
local SMB_MANAGER_TEST_FAILED = 0 -- Checks that did not.
local SMB_MANAGER_TEST_DONE = false -- Guards the run so it reports once per session.

local function smbTestLine(name, ok, detail)
    if ok then
        SMB_MANAGER_TEST_PASSED = SMB_MANAGER_TEST_PASSED + 1
    else
        SMB_MANAGER_TEST_FAILED = SMB_MANAGER_TEST_FAILED + 1
    end
    print(SMB_MANAGER_TEST_TAG .. " | " .. (ok and "PASS" or "FAIL") .. " | " .. name
        .. " | " .. tostring(detail))
end

local function smbTestRuntimeBridges()
    local names = {"smbManagerBackupStatus", "smbManagerBackupCreate", "smbManagerBackupList",
        "smbManagerBackupRestore", "smbManagerBackupHome", "smbManagerDeploySettings",
        "smbManagerPreviewSettings", "smbManagerRestartServer", "smbManagerResolveWorkshopIds",
        "smbManagerWorkshopInstallTimestamp", "smbManagerWorkshopNotesRefresh"}
    local missing = {}
    for _, name in ipairs(names) do
        if type(_G[name]) ~= "function" then
            missing[#missing + 1] = name
        end
    end
    smbTestLine("runtime bridges", #missing == 0,
        #missing == 0 and (#names .. " presentes") or ("ausentes: " .. table.concat(missing, ",")))
end

local function smbTestIncidentEvidence()
    local names = {"smbManagerIncidentContract", "smbManagerIncidentRefresh",
        "smbManagerIncidentList", "smbManagerIncidentRead"}
    local missing = {}
    for _, name in ipairs(names) do
        if type(_G[name]) ~= "function" then
            missing[#missing + 1] = name
        end
    end
    if #missing > 0 then
        smbTestLine("incident evidence bridge", false,
            "ausentes: " .. table.concat(missing, ","))
        return
    end
    local contracted, contract = pcall(smbManagerIncidentContract)
    local root = type(getMyDocumentFolder) == "function" and getMyDocumentFolder() or nil
    local refreshed, result = false, nil
    if root then
        refreshed, result = pcall(smbManagerIncidentRefresh, root)
    end
    local valid = contracted and type(contract) == "string"
        and string.find(contract, "contract=1", 1, true)
        and refreshed and type(result) == "string"
        and string.find(result, "contract=1", 1, true)
    smbTestLine("incident evidence bridge", valid,
        valid and tostring(result) or ("contract=" .. tostring(contract)
            .. " refresh=" .. tostring(result)))
end

local function smbTestServerApi()
    if type(getServerSettingsManager) ~= "function" then
        smbTestLine("server settings api", false, "getServerSettingsManager ausente")
        return
    end
    local ok, manager = pcall(getServerSettingsManager)
    if not ok or not manager then
        smbTestLine("server settings api", false, "manager nao respondeu")
        return
    end
    local counted, count = pcall(manager.getSettingsCount, manager)
    smbTestLine("server settings api", counted and count ~= nil, "perfis=" .. tostring(count))
    if not counted or not count or count < 1 then
        return
    end
    local got, settings = pcall(manager.getSettingsByIndex, manager, 0)
    if not got or not settings then
        smbTestLine("perfil carrega", false, "indice 0 vazio")
        return
    end
    local loaded = pcall(settings.loadFiles, settings)
    local reached, options = pcall(settings.getServerOptions, settings)
    local total = nil
    if reached and options then
        local asked, value = pcall(options.getNumOptions, options)
        total = asked and value or nil
    end
    smbTestLine("perfil carrega", loaded and total ~= nil and total > 0,
        "loadFiles=" .. tostring(loaded) .. " opcoes=" .. tostring(total))
    local regions = pcall(settings.getNumSpawnRegions, settings)
    smbTestLine("spawn regions apos load", regions, "sem NullPointer")
end

local function smbTestWorkshopResolution()
    if type(ActiveMods) ~= "table" then
        smbTestLine("resolucao de item", false, "ActiveMods ausente")
        return
    end
    local ok, set = pcall(ActiveMods.getById, "default")
    if not ok or not set then
        smbTestLine("resolucao de item", false, "lista ativa ausente")
        return
    end
    local listed, mods = pcall(set.getMods, set)
    local sized, count = false, 0
    if listed and mods then
        sized, count = pcall(mods.size, mods)
    end
    if not sized then
        smbTestLine("resolucao de item", false, "nao consegui contar")
        return
    end
    local ids = {}
    for index = 1, count do
        local read, modID = pcall(mods.get, mods, index - 1)
        if read and modID then
            ids[#ids + 1] = tostring(modID)
        end
    end
    local unresolved = {}
    for _, modID in ipairs(ids) do
        local text = ""
        local found, info = pcall(getModInfoByID, modID)
        if found and info then
            local asked, workshopID = pcall(info.getWorkshopID, info)
            text = asked and workshopID and tostring(workshopID) or ""
        end
        if text == "" or text == "0" then
            unresolved[#unresolved + 1] = modID
        end
    end
    smbTestLine("lista ativa lida", #ids > 0, "mods=" .. tostring(#ids))
    smbTestLine("mods sem numero direto", true, "restam para o fallback: " .. tostring(#unresolved))
    if #unresolved > 0 and type(smbManagerResolveWorkshopIds) == "function" then
        local answered, payload = pcall(smbManagerResolveWorkshopIds, "", table.concat(unresolved, ";"))
        local recovered = 0
        if answered and type(payload) == "string" then
            for _ in string.gmatch(payload, "=%d+") do
                recovered = recovered + 1
            end
        end
        smbTestLine("fallback do runtime", answered, "recuperou " .. tostring(recovered)
            .. " de " .. tostring(#unresolved))
    end
end

local function smbTestMissingMods()
    local names = {"smbMissingCount", "smbMissingBuild", "smbMissingOpen",
        "smbMissingPrune", "smbMissingEnhance", "smbMissingReportText"}
    local absent = {}
    for _, name in ipairs(names) do
        if type(SMBManager[name]) ~= "function" then
            absent[#absent + 1] = name
        end
    end
    if #absent > 0 then
        smbTestLine("mods ausentes: funcoes", false,
            "ausentes: " .. table.concat(absent, ","))
        return
    end
    smbTestLine("mods ausentes: funcoes", true, #names .. " presentes")
    local patched = ModListPresets ~= nil and ModListPresets.smbMissingPatched == true
    smbTestLine("mods ausentes: guarda do preset", patched,
        "ModListPresets.onSavePreset protegido=" .. tostring(patched))
    local selector = ModSelector and ModSelector.instance or nil
    if not selector or not selector.model then
        smbTestLine("mods ausentes: varredura", false, "seletor de mods ausente")
        return
    end
    local scanned, records, authored = pcall(SMBManager.smbMissingBuild, selector)
    if not scanned or type(records) ~= "table" then
        smbTestLine("mods ausentes: varredura", false, tostring(records))
        return
    end
    local resolved = 0
    local absentCount = 0
    for _, record in ipairs(records) do
        if record.workshopId ~= "" then
            resolved = resolved + 1
        end
        if record.kind == "absent" then
            absentCount = absentCount + 1
        end
    end
    smbTestLine("mods ausentes: varredura", true,
        "ausentes=" .. tostring(#records) .. " seus=" .. tostring(authored)
            .. " nao instalados=" .. tostring(absentCount)
            .. " com numero de item=" .. tostring(resolved))
end

local function smbTestTranslations()
    local names = {"Sort", "SortUpdated", "Search", "Filter", "State", "Creator",
        "MapsButton", "OrderOrganize", "ServerModsImport", "SendButton", "SendWorking",
        "AudioTab", "AudioWhole", "ModConfig", "Help1", "Help9",
        "MissingTitle", "MissingPrune", "MissingWorkshopUnknown"}
    local missing = {}
    for _, name in ipairs(names) do
        local key = "UI_SMB_Manager_" .. name
        local value = getTextOrNull(key)
        if not value or value == "" then
            missing[#missing + 1] = name
        end
    end
    smbTestLine("chaves de traducao", #missing == 0,
        #missing == 0 and (#names .. " conferidas") or ("faltando: " .. table.concat(missing, ",")))
end

local function smbTestAudio()
    if type(GameSounds) ~= "table" and type(GameSounds) ~= "userdata" then
        smbTestLine("audio", false, "GameSounds ausente")
        return
    end
    local ok, categories = pcall(GameSounds.getCategories)
    local count = 0
    if ok and categories then
        local sized, value = pcall(categories.size, categories)
        count = sized and value or 0
    end
    smbTestLine("categorias de audio", count > 0, "categorias=" .. tostring(count))
    local gated = type(SystemDisabler) == "table"
        and type(SystemDisabler.getEnableAdvancedSoundOptions) == "function"
        and SystemDisabler.getEnableAdvancedSoundOptions()
    smbTestLine("volume por som ativo", gated == true, "gate=" .. tostring(gated))
end

local function smbTestHelpers()
    local ok = type(SMBManager.smbModalMeasure) == "function"
    local width, height = nil, nil
    if ok then
        local measured, w, h = pcall(SMBManager.smbModalMeasure, "linha um\nlinha dois")
        ok = measured and w ~= nil and h ~= nil
        width, height = w, h
    end
    smbTestLine("medidor de modal", ok, "largura=" .. tostring(width) .. " altura=" .. tostring(height))
    local names = {"smbServerModsApply", "smbSendPerform", "smbSendPreviewText",
        "smbAudioRefresh", "smbHelpText", "smbConfigEnhance"}
    local absent = {}
    for _, name in ipairs(names) do
        if type(SMBManager[name]) ~= "function" then
            absent[#absent + 1] = name
        end
    end
    smbTestLine("funcoes publicas", #absent == 0,
        #absent == 0 and (#names .. " presentes") or ("ausentes: " .. table.concat(absent, ",")))
end

local function smbTestHelpContent()
    local ok = type(SMBManager.smbHelpText) == "function"
    local text = ""
    if ok then
        local built, value = pcall(SMBManager.smbHelpText)
        ok = built and type(value) == "string"
        text = built and value or ""
    end
    local sections = 0
    for _ in string.gmatch(text, "<H2>") do
        sections = sections + 1
    end
    smbTestLine("texto da ajuda", ok and sections >= 8,
        "secoes=" .. tostring(sections) .. " tamanho=" .. tostring(#text))
end

function SMBManager.smbSelfTestRun()
    if SMB_MANAGER_TEST_DONE then
        return
    end
    SMB_MANAGER_TEST_DONE = true
    print(SMB_MANAGER_TEST_TAG .. " | inicio")
    smbTestRuntimeBridges()
    smbTestIncidentEvidence()
    smbTestServerApi()
    smbTestWorkshopResolution()
    smbTestMissingMods()
    smbTestTranslations()
    smbTestAudio()
    smbTestHelpers()
    smbTestHelpContent()
    print(SMB_MANAGER_TEST_TAG .. " | fim | passou=" .. tostring(SMB_MANAGER_TEST_PASSED)
        .. " falhou=" .. tostring(SMB_MANAGER_TEST_FAILED))
end

local function smbSelfTestOnMainMenuEnter()
    local reader = SMBManagerStorage.smbReader(SMB_MANAGER_TEST_TRIGGER)
    if not reader then
        return
    end
    reader:close()
    local ran, failure = pcall(SMBManager.smbSelfTestRun)
    if not ran then
        print(SMB_MANAGER_TEST_TAG .. " | FAIL | harness | " .. tostring(failure))
    end
end

Events.OnMainMenuEnter.Add(smbSelfTestOnMainMenuEnter)
