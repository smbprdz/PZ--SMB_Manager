--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

SMBManagerServer = SMBManagerServer or {} -- Client live-server namespace.

local SMB_MANAGER_SERVER_JAVA_KEY = "SMB_ManagerServerJava" -- Global mod data key the server fills with the state of its Java part.
local SMB_MANAGER_SERVER_NOTICE_WIDTH = 450 -- Width of the notice, the vanilla save notice one.
local SMB_MANAGER_SERVER_NOTICE_HEIGHT = 120 -- Initial height of the notice; it grows with the text.
local SMB_ManagerServerNoticeShown = false -- The notice appears once per Lua lifecycle.
local SMB_ManagerServerNoticePending = nil -- Text key waiting for the player to be in the world.
local SMB_ManagerServerStateLogged = false -- The not-ready state is logged once per Lua lifecycle.

local function smbManagerServerIsHostButtonGame()
    return type(isClient) == "function" and isClient() and type(isCoopHost) == "function" and isCoopHost()
end

local function smbManagerServerAccessLevel()
    local player = type(getPlayer) == "function" and getPlayer() or nil
    if player == nil or player.getAccessLevel == nil then
        return ""
    end
    return tostring(player:getAccessLevel() or "")
end

local function smbManagerServerIsStaff()
    if type(isAdmin) == "function" and isAdmin() == true then
        return true
    end
    local level = string.lower(smbManagerServerAccessLevel())
    return level ~= "" and level ~= "none"
end

local function smbManagerServerShowNotice(key)
    if SMB_ManagerServerNoticeShown or ISModalRichText == nil then
        return false
    end
    SMB_ManagerServerNoticeShown = true
    local width = SMB_MANAGER_SERVER_NOTICE_WIDTH
    local height = SMB_MANAGER_SERVER_NOTICE_HEIGHT
    local text = " <SIZE:medium> SMB Manager Server <LINE> <SIZE:small> <LINE> " .. getText(key)
    local notice = ISModalRichText:new(
        getCore():getScreenWidth() / 2 - width / 2,
        getCore():getScreenHeight() / 2 - height / 2,
        width, height, text, false, nil, nil, nil, nil)
    notice:initialise()
    notice:addToUIManager()
    notice:setAlwaysOnTop(true)
    print("SMB Manager Server: java part notice shown key=" .. key .. ".")
    return true
end

local function smbManagerServerOnReceiveGlobalModData(key, data)
    if key ~= SMB_MANAGER_SERVER_JAVA_KEY or type(data) ~= "table" then
        return
    end
    if data.ready ~= true and not SMB_ManagerServerStateLogged then
        SMB_ManagerServerStateLogged = true
        print("SMB Manager Server: java part state received reason=" .. tostring(data.reason) .. " staff=" .. tostring(smbManagerServerIsStaff()) .. " access=" .. smbManagerServerAccessLevel() .. ".")
    end
    if data.ready == true then
        return
    end
    if data.reason == "sem_java" and smbManagerServerIsHostButtonGame() then
        SMB_ManagerServerNoticePending = "UI_SMB_ManagerServer_HostNotSupported"
    elseif data.reason ~= "sem_java" and (smbManagerServerIsHostButtonGame() or smbManagerServerIsStaff()) then
        SMB_ManagerServerNoticePending = "UI_SMB_ManagerServer_JavaStopped"
    end
end

local function smbManagerServerOnPlayerUpdate()
    if SMB_ManagerServerNoticePending == nil then
        return
    end
    local pending = SMB_ManagerServerNoticePending
    SMB_ManagerServerNoticePending = nil
    local accepted, detail = pcall(smbManagerServerShowNotice, pending)
    if not accepted then
        print("SMB Manager Server: java part notice failed: " .. tostring(detail))
    end
end

local function smbManagerServerRequestState()
    if SMB_ManagerServerNoticeShown then
        return
    end
    if type(isClient) == "function" and isClient() and type(ModData) == "table" and type(ModData.request) == "function" then
        ModData.request(SMB_MANAGER_SERVER_JAVA_KEY)
    end
end

Events.OnReceiveGlobalModData.Add(smbManagerServerOnReceiveGlobalModData)
Events.OnPlayerUpdate.Add(smbManagerServerOnPlayerUpdate)
Events.OnGameStart.Add(smbManagerServerRequestState)
Events.EveryOneMinute.Add(smbManagerServerRequestState)
