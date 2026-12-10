--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

SMBManagerServerEventRunner = {} -- Walks an authorized event through its blocks, one vanilla command at a time.

local R = SMBManagerServerEventRunner -- Client-only namespace.
local SMB_MANAGER_RUNNER_MAX_BLOCKS = 12 -- Mirror of the server ceiling; a longer payload is refused.

R.token = nil
R.blocks = nil
R.index = 0
R.executed = 0
R.resumeAtMs = nil
R.name = nil
R.state = nil

function smbManagerServerEventRunnerClock()
    if type(getTimestampMs) ~= "function" then
        return nil
    end
    local ok, value = pcall(getTimestampMs)
    if not ok or type(value) ~= "number" or value ~= value or value < 0 then
        return nil
    end
    return value
end

function smbManagerServerEventRunnerCommand(block)
    if type(block) ~= "table" or type(block.command) ~= "string" or block.command == "" then
        return nil
    end
    if block.command == "servermsg" then
        if type(block.text) ~= "string" or block.text == "" then
            return nil
        end
        return '/servermsg "' .. block.text .. '"'
    end
    if block.command == "createhorde" then
        local count = tonumber(block.count)
        if not count then
            return nil
        end
        return "/createhorde " .. tostring(count)
    end
    return "/" .. block.command
end

function smbManagerServerEventRunnerReport(phase, failedBlock)
    if type(SMBManagerServer) ~= "table" or type(SMBManagerServer.smbSendEventLifecycle) ~= "function" then
        return false
    end
    return SMBManagerServer.smbSendEventLifecycle(R.token, phase, R.executed, failedBlock)
end

function smbManagerServerEventRunnerStop(phase, failedBlock)
    if R.token == nil then
        return false
    end
    smbManagerServerEventRunnerReport(phase, failedBlock)
    if type(smbManagerServerEventPanelOnRunnerResult) == "function" then
        smbManagerServerEventPanelOnRunnerResult(R.token, phase)
    end
    R.state = phase
    R.token = nil
    R.blocks = nil
    R.index = 0
    R.resumeAtMs = nil
    return true
end

function smbManagerServerEventRunnerOnGrant(payload)
    if type(payload) ~= "table" or payload.phase ~= "running" then
        return false
    end
    if type(payload.token) ~= "string" or type(payload.blocks) ~= "table" then
        return false
    end
    if #payload.blocks < 1 or #payload.blocks > SMB_MANAGER_RUNNER_MAX_BLOCKS then
        return false
    end
    if R.token ~= nil then
        return false
    end
    R.token = payload.token
    R.blocks = payload.blocks
    R.name = payload.name
    R.index = 0
    R.executed = 0
    R.resumeAtMs = nil
    R.state = "running"
    return true
end

function smbManagerServerEventRunnerStep()
    if R.token == nil or type(R.blocks) ~= "table" then
        return
    end
    local now = smbManagerServerEventRunnerClock()
    if R.resumeAtMs ~= nil then
        if now == nil or now < R.resumeAtMs then
            return
        end
        R.resumeAtMs = nil
    end
    R.index = R.index + 1
    local block = R.blocks[R.index]
    if block == nil then
        smbManagerServerEventRunnerStop("finished")
        return
    end
    if block.kind == "pause" then
        local seconds = tonumber(block.seconds)
        if not seconds or now == nil then
            smbManagerServerEventRunnerStop("failed", R.index)
            return
        end
        R.resumeAtMs = now + seconds * 1000
        R.executed = R.executed + 1
        return
    end
    local command = smbManagerServerEventRunnerCommand(block)
    if command == nil or type(SendCommandToServer) ~= "function" then
        smbManagerServerEventRunnerStop("failed", R.index)
        return
    end
    local ok = pcall(SendCommandToServer, command)
    if not ok then
        smbManagerServerEventRunnerStop("failed", R.index)
        return
    end
    R.executed = R.executed + 1
end

function smbManagerServerEventRunnerCancel()
    if R.token == nil then
        return false
    end
    if type(SMBManagerServer) == "table" and type(SMBManagerServer.smbRequestEventCancel) == "function" then
        SMBManagerServer.smbRequestEventCancel(R.token)
    end
    R.state = "cancelled"
    R.token = nil
    R.blocks = nil
    R.index = 0
    R.resumeAtMs = nil
    return true
end

function smbManagerServerEventRunnerIsRunning()
    return R.token ~= nil
end

function smbManagerServerEventRunnerOnTick()
    if R.token ~= nil then
        smbManagerServerEventRunnerStep()
    end
end

if type(isServer) == "function" and isServer() then
    return
end

Events.OnTick.Add(smbManagerServerEventRunnerOnTick)
