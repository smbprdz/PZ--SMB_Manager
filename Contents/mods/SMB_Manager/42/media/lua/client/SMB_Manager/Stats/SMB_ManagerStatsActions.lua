--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

require "TimedActions/ISBaseTimedAction"

if type(isServer) == "function" and isServer() then
    return
end

SMBManager = SMBManager or {} -- Shared client namespace for the ModSelector extension.
SMBManager.Stats = SMBManager.Stats or {} -- Telemetry surface of the clock display.

local SMB_ACT_DELTA = {} -- Acoes concluidas desde o ultimo commit, por tipo.
local SMB_ACT_KINDS = 0 -- Tipos distintos ja anotados neste balde.
local SMB_ACT_MAX = 64 -- Tipos distintos por balde, teto de schema.
local SMB_ACT_ORIGINAL = nil -- O perform vanilla, preservado e sempre chamado.
local SMB_ACT_PLAYER = nil -- O jogador local, guardado para comparar por identidade.
SMBManager.Stats.smbResetHooks = SMBManager.Stats.smbResetHooks or {}

local function smbActObserve(action)

    local tipo = action.Type
    if type(tipo) ~= "string" then
        return
    end
    local visto = SMB_ACT_DELTA[tipo]
    if visto == nil then

        if SMB_ACT_KINDS >= SMB_ACT_MAX then
            SMB_ACT_DELTA.OTHER = (SMB_ACT_DELTA.OTHER or 0) + 1
            return
        end
        SMB_ACT_KINDS = SMB_ACT_KINDS + 1
        visto = 0
    end
    SMB_ACT_DELTA[tipo] = visto + 1
end

local function smbActOwnsPlayer(character)
    if character == SMB_ACT_PLAYER then
        return true
    end
    if not character or type(character.getPlayerNum) ~= "function" then
        return false
    end
    local reached, number = pcall(character.getPlayerNum, character)
    return reached and number == 0
end

local function smbActInstall()
    if SMB_ACT_ORIGINAL then
        return
    end
    SMB_ACT_ORIGINAL = ISBaseTimedAction.perform
    function ISBaseTimedAction:perform()
        SMB_ACT_ORIGINAL(self)

        if smbActOwnsPlayer(self.character) then
            smbActObserve(self)
        end
    end
end

local function smbActRemember()
    local ok, jogador = pcall(getSpecificPlayer, 0)
    SMB_ACT_PLAYER = (ok and jogador) or nil
end

function SMBManager.Stats.smbActionDelta()
    local out = {}
    for tipo, quantas in pairs(SMB_ACT_DELTA) do
        out[tipo] = quantas
    end
    return out
end

function SMBManager.Stats.smbDeltaClearActions()
    SMB_ACT_DELTA = {}
    SMB_ACT_KINDS = 0
end

local function smbActReset()
    SMB_ACT_DELTA = {}
    SMB_ACT_KINDS = 0
    SMB_ACT_PLAYER = nil
end

SMBManager.Stats.smbActionRemember = smbActRemember

table.insert(SMBManager.Stats.smbResetHooks, smbActReset)

Events.OnCreatePlayer.Add(smbActRemember)
Events.OnGameStart.Add(smbActRemember)

smbActInstall()
