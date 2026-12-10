--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

SMBManagerServerStatsClient = SMBManagerServerStatsClient or {lastSent=0,receivedAt=0} -- Owner side of the server measured statistics.
local SMB_STATS_CLIENT = SMBManagerServerStatsClient -- Client scope.
local SMB_STATS_CLIENT_MODULE = "SMB_ManagerServerStats" -- Command module shared with the server.
local SMB_STATS_CLIENT_STALE_MS = 30000 -- Age after which the last server snapshot is marked stale.
local SMB_STATS_CLIENT_NUMBERS = {"metres","vehicleMetres","realSeconds","kills","killsToday","killsBest","hours","health","bitten","scratched","weightGrams","calories","xpToday","weaponKills","weaponHits","weaponKinds"} -- Numeric snapshot keys.
local SMB_STATS_CLIENT_TEXTS = {"weapon","xpPerk","xpList"} -- Bounded text snapshot keys.

local function smbStatsClientText(value)
    return type(value)=="string" and #value<=512 and not string.find(value,"[%c<>]")
end

local function smbStatsClientLabel(name)
    if type(SMBManager)=="table" and type(SMBManager.Stats)=="table" and type(SMBManager.Stats.smbPerkLabel)=="function" then
        local reached,label=pcall(SMBManager.Stats.smbPerkLabel,name)
        if reached and type(label)=="string" and label~="" then return label end
    end
    return name
end

function SMB_STATS_CLIENT.smbAccept(args)
    if type(args)~="table" or args.schema~=2 or args.source~="server" or type(args.infected)~="boolean" then return false end
    local snapshot={infected=args.infected}
    for _,key in ipairs(SMB_STATS_CLIENT_NUMBERS) do
        local value=args[key]
        if type(value)~="number" or value~=value or math.abs(value)>1000000000000 then return false end
        snapshot[key]=value
    end
    for _,key in ipairs(SMB_STATS_CLIENT_TEXTS) do
        if not smbStatsClientText(args[key]) then return false end
        snapshot[key]=args[key]
    end
    SMB_STATS_CLIENT.snapshot=snapshot
    SMB_STATS_CLIENT.receivedAt=getTimestampMs()
    return true
end

function SMB_STATS_CLIENT.smbValues()
    local snapshot=SMB_STATS_CLIENT.snapshot
    if not snapshot then return nil end
    local values={}
    for key,value in pairs(snapshot) do values[key]=value end
    values.source="server"
    values.receivedAtMs=SMB_STATS_CLIENT.receivedAt
    values.stale=getTimestampMs()-SMB_STATS_CLIENT.receivedAt>SMB_STATS_CLIENT_STALE_MS
    values.xpPerk=values.xpPerk~="" and smbStatsClientLabel(values.xpPerk) or ""
    local parts={}
    for name,amount in string.gmatch(values.xpList,"([^,:]+):(%d+)") do parts[#parts+1]=smbStatsClientLabel(name)..":"..amount end
    values.xpList=table.concat(parts,",")
    return values
end

function SMB_STATS_CLIENT.smbInstall()
    if not SMB_STATS_CLIENT.snapshot or type(SMBManager)~="table" or type(SMBManager.Stats)~="table" then return end
    if not SMB_STATS_CLIENT.provider then
        SMB_STATS_CLIENT.provider={smbValues=function() return SMBManagerServerStatsClient.smbValues() end}
    end
    if SMBManager.Stats.smbAuthority~=SMB_STATS_CLIENT.provider then SMBManager.Stats.smbAuthority=SMB_STATS_CLIENT.provider end
end

function SMB_STATS_CLIENT.smbClear()
    SMB_STATS_CLIENT.snapshot=nil
    SMB_STATS_CLIENT.receivedAt=0
    SMB_STATS_CLIENT.lastSent=0
    if SMB_STATS_CLIENT.provider and type(SMBManager)=="table" and type(SMBManager.Stats)=="table" and SMBManager.Stats.smbAuthority==SMB_STATS_CLIENT.provider then
        SMBManager.Stats.smbAuthority=nil
    end
end

function SMB_STATS_CLIENT.smbOnServerCommand(module,command,args)
    if module~=SMB_STATS_CLIENT_MODULE or command~="self" then return end
    if SMB_STATS_CLIENT.smbAccept(args) then SMB_STATS_CLIENT.smbInstall() end
end

function SMB_STATS_CLIENT.smbTick()
    if not isClient() then return end
    if SMB_STATS_CLIENT.snapshot then
        SMB_STATS_CLIENT.smbInstall()
        return
    end
    local now=getTimestampMs()
    if now-SMB_STATS_CLIENT.lastSent<30000 then return end
    local player=getPlayer()
    if not player or player:isDead() then return end
    if not SMBManager or not SMBManager.Stats or type(SMBManager.Stats.smbCollect)~="function" then return end
    SMB_STATS_CLIENT.lastSent=now
    local ok,blob=pcall(SMBManager.Stats.smbCollect)
    if not ok or type(blob)~="string" or #blob>4096 then return end
    sendClientCommand(player,SMB_STATS_CLIENT_MODULE,"report",{schema=1,blob=blob})
end

if isClient() then
    local hooks={{"OnTick",SMB_STATS_CLIENT.smbTick},{"OnServerCommand",SMB_STATS_CLIENT.smbOnServerCommand},{"OnDisconnect",SMB_STATS_CLIENT.smbClear},{"OnMainMenuEnter",SMB_STATS_CLIENT.smbClear}}
    for _,hook in ipairs(hooks) do
        local event=Events and Events[hook[1]] or nil
        if event and type(event.Add)=="function" then event.Add(hook[2]) end
    end
end
