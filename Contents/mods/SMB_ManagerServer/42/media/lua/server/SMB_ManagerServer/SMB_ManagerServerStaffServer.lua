--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

require "SMB_ManagerServer/SMB_ManagerServerPlayerHistory"
require "SMB_ManagerServer/SMB_ManagerServerAudit"
SMBManagerServerStaffServer = {} -- Policy A, one persistent authority domain; no client-owned authority.
local S = SMBManagerServerStaffServer -- Server-only namespace.
S.STORE = "SMB_ManagerServer/Staff/authority-store.txt" -- Persistent authority created only by an explicit first-admin request.
S.HEADER = "SMB_STAFF_AUTHORITY_V1" -- Empty provisioned authority store header.
local names = {"audit_read","audit_export","announce","save_world","quit_world","player_history","staff_manage"} -- Existing handler permissions plus actual staff management.
local vanilla = {audit_read="ReadUserLog",audit_export="WorkWithUserlog",announce="DisplayServerMessage",save_world="SaveWorld",quit_world="QuitWorld",player_history="ReadUserLog",staff_manage="RolesWrite"} -- Vanilla ceiling.
local store, sessionByPlayer, sequence, lastClock = nil, {}, 0, nil -- Ephemeral sessions never serialized.
local LABEL_SCAN_MAX = 20000 -- Declared ceiling; directory never scans files, only resolved history already in memory.
local failed = nil -- Sticky fail-closed storage error until restart/explicit local repair.

local function hash(value)
    if type(smbManagerServerAuditSha256)~="function" then return nil end
    local ok,v=pcall(smbManagerServerAuditSha256,value)
    return ok and type(v)=="string" and #v==64 and string.match(v,"^[0-9A-F]+$") and v or nil
end
local function ref(value,prefix)
    return SMBManagerServerPlayerIdentity.smbValidRef(value,prefix)
end
local function num(v)
    local n=tonumber(v)
    return n and n>=1 and n<=2147483647 and n==math.floor(n) and n or nil
end
local function parts(value,separator)
    local out={}
    for item in string.gmatch(value,"[^"..separator.."]+") do out[#out+1]=item end
    return out
end
local function hasEntries(values)
    for _ in pairs(values or {}) do return true end
    return false
end
local function migrate(path)
    local history=SMBManagerServerPlayerHistory
    if type(history)=="table" and type(history.smbMigrate4223)=="function" then history.smbMigrate4223(path,true,"lf") end
end
local function read(path,max)
    migrate(path)
    local ok,text=pcall(function()
        local r=getFileReader(path,false)
        if not r then return nil end
        local rows,bytes={},0
        while true do
            local line=r:readLine()
            if not line then break end
            bytes=bytes+#line+1
            if bytes>max then r:close();error("staff_store_limit") end
            rows[#rows+1]=line
        end
        r:close();return table.concat(rows,"\n")
    end)
    return ok and text or nil
end
local function append(text)
    migrate(S.STORE)
    return pcall(function()
        local w=getFileWriter(S.STORE,true,true)
        if not w then error("staff_write_unavailable") end
        w:write(text);w:close()
    end)
end
local function encode(g)
    return table.concat({g.staffRef,g.identityStrength,g.scope,g.worldRef,g.accountRef,g.loginRef,g.role,tostring(g.roleRevision),g.bits,tostring(g.epoch),g.revoked and "1" or "0"},",")
end
local function snapshot(grants)
    local ids,rows={},{}
    for id in pairs(grants) do ids[#ids+1]=id end
    table.sort(ids)
    for _,id in ipairs(ids) do rows[#rows+1]=encode(grants[id]) end
    return #rows>0 and table.concat(rows,";") or "EMPTY"
end
local function principalId(g)
    local digest=hash(table.concat({"staff_v1",g.scope,g.worldRef,g.identityStrength,g.accountRef,g.loginRef},"|"))
    return digest and "staff_"..string.sub(digest,1,32) or nil
end
local function decode(text)
    local grants,count={},0
    if text=="EMPTY" then return grants end
    for _,row in ipairs(parts(text,";")) do
        local f=parts(row,",")
        if #f~=11 then return nil end
        local g={staffRef=f[1],identityStrength=f[2],scope=f[3],worldRef=f[4],accountRef=f[5],loginRef=f[6],role=f[7],roleRevision=num(f[8]),bits=f[9],epoch=num(f[10]),revoked=f[11]=="1"}
        if not ref(g.staffRef,"staff") or (g.identityStrength~="steam" and g.identityStrength~="login_fallback")
            or not string.match(g.scope,"^server_[0-9A-F]+$") or #g.scope~=39 or not ref(g.worldRef,"world")
            or not ref(g.accountRef,"acct") or not ref(g.loginRef,"login") or not string.match(g.role,"^[a-z_]+$") or #g.role>32
            or not g.roleRevision or not g.epoch or #g.bits~=7 or not string.match(g.bits,"^[01]+$")
            or (f[11]~="0" and f[11]~="1") or grants[g.staffRef] or principalId(g)~=g.staffRef then return nil end
        grants[g.staffRef]=g;count=count+1
        if count>128 then return nil end
    end
    return snapshot(grants)==text and grants or nil
end
local function smbStoreExists()
    if type(cacheFileExists)~="function" then return nil end
    migrate(S.STORE)
    local ok,exists=pcall(cacheFileExists,S.STORE)
    if ok and type(exists)=="boolean" then return exists end
    return nil
end
local function load()
    if failed then return false,failed end
    local text=read(S.STORE,262144)
    if not text then
        if not store and smbStoreExists()==false then return false,"authority_store_absent" end
        failed="authority_store_unavailable";return false,failed
    end
    if store then
        if store.text~=text then failed="authority_store_changed";return false,failed end
        return true
    end
    local rows=parts(text,"\n")
    if rows[1]~=S.HEADER or table.concat(rows,"\n")~=text or (#rows-1)%2~=0 then failed="authority_store_invalid";return false,failed end
    local state={revision=0,head="GENESIS",consumed=false,grants={},text=text}
    for i=2,#rows,2 do
        local p=parts(rows[i],"|")
        if #p~=6 or p[1]~="prepare" or tonumber(p[2])~=state.revision+1 or p[3]~=state.head or p[4]~="1"
            or hash(table.concat({p[2],p[3],p[4],p[5]},"|"))~=p[6] or rows[i+1]~="commit|"..p[2].."|"..p[6] then failed="authority_store_invalid";return false,failed end
        local grants=decode(p[5]);if not grants then failed="authority_store_invalid";return false,failed end
        state.revision=tonumber(p[2]);state.head=p[6];state.grants=grants;state.consumed=true
    end
    store=state;return true
end
local function clock()
    local ok,n=pcall(getTimestampMs)
    if not ok or type(n)~="number" or n~=n or n<0 or n>9007199254740000 or (lastClock and n<lastClock) then return nil end
    lastClock=n;return n
end
local function bits(values)
    if type(values)~="table" then return nil end
    local known={};for _,name in ipairs(names) do known[name]=true end
    for k,v in pairs(values) do if not known[k] or type(v)~="boolean" then return nil end end
    local out={};for _,name in ipairs(names) do out[#out+1]=values[name]==true and "1" or "0" end
    return table.concat(out)
end
local function permitted(g,cap)
    for i,name in ipairs(names) do if name==cap then return string.sub(g.bits,i,i)=="1" end end
    return false
end
local function ceiling(player,cap)
    local c=Capability and Capability[vanilla[cap]] or nil
    if not c or not player or not player.getRole then return false end
    local ok,allowed=pcall(function() local r=player:getRole();return r and r:hasCapability(c)==true end)
    return ok and allowed==true
end
local function labelIndex()
    local labels,best,resolution={},{},"complete"
    local ok=pcall(function()
        local state=SMBManagerServerPlayerHistory.state
        local characters=type(state)=="table" and state.characters or nil
        if type(characters)~="table" then resolution="unavailable";return end
        local scanned=0
        for _,record in pairs(characters) do
            scanned=scanned+1
            if scanned>LABEL_SCAN_MAX then resolution="capped";break end
            if type(record)=="table" and type(record.label)=="string" and #record.label>0 then
                local rank=tonumber(record.lastSequence) or 0
                for _,key in ipairs({record.accountRef,record.loginRef}) do
                    if type(key)=="string" and (best[key]==nil or rank>=best[key]) then best[key]=rank;labels[key]=record.label end
                end
            end
        end
    end)
    if not ok then return {},"unavailable" end
    return labels,resolution
end
function S.smbPrincipal(player)
    if not player or type(getSteamModeActive)~="function" then return nil,"identity_unavailable" end
    local ok,mode=pcall(getSteamModeActive)
    if not ok or type(mode)~="boolean" then return nil,"steam_mode_unavailable" end
    local observed,record=pcall(SMBManagerServerPlayerHistory.smbResolvePlayer,player)
    if not observed or type(record)~="table" then return nil,"identity_unresolved" end
    local state=SMBManagerServerPlayerHistory.state
    if not state.healthy or not state.storageResolved then return nil,"identity_store_unavailable" end
    if (mode and record.accountStrength~="steam") or (not mode and record.accountStrength~="login_fallback" and record.accountStrength~="steam") then return nil,"identity_strength_unavailable" end
    local binding=record.accountStrength=="steam" and "steam" or "login_fallback"
    if binding=="login_fallback" and mode~=false then return nil,"fallback_not_allowed" end
    local unique,count,listed=pcall(function()
        local players=getOnlinePlayers();local matches,found=0,false
        for i=0,players:size()-1 do local p=players:get(i);if p==player then found=true end;if p:getUsername()==player:getUsername() then matches=matches+1 end end
        return matches,found
    end)
    if not unique or count~=1 or not listed then return nil,"identity_ambiguous" end
    local g={identityStrength=binding,scope=state.serverScopeRef,worldRef=record.worldRef,accountRef=record.accountRef,loginRef=record.loginRef}
    if not ref(g.accountRef,"acct") or not ref(g.loginRef,"login") or not ref(g.worldRef,"world")
        or type(g.scope)~="string" or #g.scope~=39 or not string.match(g.scope,"^server_[0-9A-F]+$") then return nil,"identity_scope_invalid" end
    g.staffRef=principalId(g)
    if not g.staffRef then return nil,"hash_unavailable" end
    return g,nil
end
local function audit(action,g,s,cap,allow,reason,payload,extra)
    local requestHash=hash("request|"..tostring(payload and payload.requestId or action))
    local correlationHash=hash("correlation|"..tostring(payload and (payload.correlationId or payload.requestId) or action))
    if not requestHash or not correlationHash then return false end
    local row={staffRef=g and g.staffRef or "unknown",staffSessionRef=s and s.ref or "unknown",identityStrength=g and g.identityStrength or "unknown",
        role=g and g.role or "none",roleRevision=g and g.roleRevision or 0,epoch=g and g.epoch or 0,
        capability=vanilla[cap] and cap or "unknown",decision=allow and "allow" or "deny",reason=reason,
        requestRef="req_"..string.sub(requestHash,1,32),correlationRef="corr_"..string.sub(correlationHash,1,32)}
    for k,v in pairs(extra or {}) do row[k]=v end
    local ok,accepted=pcall(SMBManagerServerAudit.smbEmit,"administration",action,g and g.accountRef or nil,row,{requestId=row.requestRef,target=row.targetAccountRef,correlationId=row.correlationRef,result=allow and "allowed" or "denied",reason=reason})
    if not ok or accepted~=true then return false end
    local flushed,value=pcall(SMBManagerServer.smbFlushAuditCritical)
    return flushed and value==true
end
local function commit(grants,action,g,s,payload,target)
    local loaded=load();if not loaded then return false,failed end
    local body=snapshot(grants);if not decode(body) then return false,"grant_invalid" end
    local rev=store.revision+1;local data=table.concat({tostring(rev),store.head,"1",body},"|");local h=hash(data)
    if not h then return false,"hash_unavailable" end
    local prepare="prepare|"..data.."|"..h
    local pending=store.text.."\n"..prepare
    if #pending>260000 or not append("\n"..prepare) or read(S.STORE,262144)~=pending then failed="authority_write_unconfirmed";return false,failed end
    if not audit(action,g,s,"staff_manage",true,"authority_prepared",payload,{authorityRevision=rev,authorityDigest=h,targetStaffRef=target and target.staffRef or g.staffRef,targetAccountRef=target and target.accountRef or g.accountRef,targetRole=target and target.role or g.role,targetEpoch=target and target.epoch or g.epoch}) then failed="authority_audit_unconfirmed";return false,failed end
    local complete=pending.."\ncommit|"..rev.."|"..h
    if not append("\ncommit|"..rev.."|"..h) or read(S.STORE,262144)~=complete then failed="authority_commit_unconfirmed";return false,failed end
    store={revision=rev,head=h,consumed=true,grants=grants,text=complete}
    return true
end
function S.smbBootstrapReady(player)
    if type(isServer)~="function" or isServer()~=true then return false,"server_required" end
    local g,reason=S.smbPrincipal(player);if not g then return false,reason end
    if not ceiling(player,"staff_manage") then return false,"vanilla_capability_denied",g end
    local loaded,why=load()
    if not loaded and why~="authority_store_absent" then return false,why,g end
    if loaded then
        local scopeGrant=false
        for _,held in pairs(store.grants) do
            if held.scope==g.scope then
                scopeGrant=true
                if held.worldRef==g.worldRef then return false,"bootstrap_consumed",g end
            end
        end
        if not scopeGrant and (store.consumed or store.revision~=0 or store.head~="GENESIS" or hasEntries(store.grants)) then
            return false,"authority_scope_unprovisioned",g
        end
    end
    return true,"authority_bootstrap_required",g
end
local function smbBootstrapDenied(g,reason,payload)
    if not audit("staff_bootstrap",g,nil,"staff_manage",false,reason,payload) then return false,"audit_unavailable" end
    return false,reason
end
function S.smbBootstrap(player,payload)
    local valid,reason=SMBManagerServer.smbValidStaffBootstrapRequest(payload)
    if not valid then return smbBootstrapDenied(nil,reason,nil) end
    local ready,why,g=S.smbBootstrapReady(player)
    if not ready then return smbBootstrapDenied(g,why,payload) end
    if not audit("staff_bootstrap_requested",g,nil,"staff_manage",true,"first_admin_confirmed",payload) then return false,"audit_unavailable" end
    if not store then
        if smbStoreExists()~=false or not append(S.HEADER) or read(S.STORE,262144)~=S.HEADER then
            failed="authority_write_unconfirmed"
            return smbBootstrapDenied(g,failed,payload)
        end
    end
    g.role="owner";g.roleRevision=1;g.epoch=1;g.bits="1111111";g.revoked=false
    local hadExisting=store and hasEntries(store.grants) or false
    local grants={}
    if store and type(store.grants)=="table" then
        for staffRef,held in pairs(store.grants) do grants[staffRef]=held end
    end
    grants[g.staffRef]=g
    local action=hadExisting and "staff_bootstrap_new_world" or "staff_bootstrap"
    local committed,commitReason=commit(grants,action,g,nil,payload)
    if not committed then return smbBootstrapDenied(g,commitReason,payload) end
    return true,"authority_committed"
end
local function session(player,g)
    local n=clock();if not n then return nil,"clock_unavailable" end
    local s=sessionByPlayer[player]
    if s then
        if s.staffRef~=g.staffRef then return nil,"identity_rebinding_required" end
        if s.closed then return nil,"session_closed" end
        if n>=s.expires then return nil,"staff_session_expired" end
        if s.epoch~=g.epoch or s.roleRevision~=g.roleRevision then sessionByPlayer[player]=nil;s=nil
        else return s end
    end
    if type(getRandomUUID)~="function" then return nil,"session_id_unavailable" end
    sequence=sequence+1;local h=hash(getRandomUUID().."|"..g.staffRef.."|"..sequence)
    if not h then return nil,"session_id_unavailable" end
    s={ref="staffsess_"..string.sub(h,1,32),staffRef=g.staffRef,epoch=g.epoch,roleRevision=g.roleRevision,expires=n+3600000}
    sessionByPlayer[player]=s;return s
end
function S.smbAuthorize(player,cap,payload,ticket,material)
    if SMBManagerServer.smbHostCapabilityAllows(payload) then return true,"internal_host",nil end
    local loaded,reason=load();local g,s
    if loaded then
        local identity,why=S.smbPrincipal(player)
        reason=why
        if identity then
            g=store.grants[identity.staffRef]
            if failed then reason=failed
            elseif not g then reason="staff_grant_absent"
            elseif g.revoked then reason="staff_revoked"
            elseif not permitted(g,cap) then reason="staff_capability_denied"
            else s,reason=session(player,g)
                if s and ticket and (ticket.ref~=s.ref or ticket.epoch~=s.epoch or ticket.roleRevision~=s.roleRevision) then reason="authority_ticket_stale"
                elseif s and not ceiling(player,cap) then reason="vanilla_capability_denied"
                elseif s then reason="effective_capability_granted" end
            end
            g=g or identity
        end
    end
    local allowed=reason=="effective_capability_granted"
    if material and not audit("staff_decision",g,s,cap,allowed,reason or "authority_unavailable",payload) then return false,"audit_unavailable" end
    return allowed,reason or "authority_unavailable",s
end
function S.smbTicket(player)
    local s=sessionByPlayer[player];return s and {ref=s.ref,epoch=s.epoch,roleRevision=s.roleRevision} or nil
end
function S.smbDisconnect(player)
    local s=sessionByPlayer[player];if s then s.closed=true end
end
function S.smbCapability(command,payload)
    if command=="audit_request" then return payload and (payload.mode=="export" or payload.mode=="subject_export") and "audit_export" or "audit_read" end
    if command=="player_history_request" then return payload and payload.mode=="export" and "audit_export" or "player_history" end
    if command=="errors_request" then return "audit_read" end
    if command=="world_lookup_request" then return "player_history" end
    if command=="system_message_request" then return "announce" end
    if command=="operation_request" then local op=payload and payload.operation;return op=="announce" and "announce" or op=="save" and "save_world" or (op=="shutdown" or op=="restart") and "quit_world" or nil end
    if command=="staff_manage" then return "staff_manage" end
    return nil
end
function S.smbManage(player,payload)
    local allow,reason,s=S.smbAuthorize(player,"staff_manage",payload,nil,true)
    if not allow or reason=="internal_host" then return false,reason end
    if type(payload)~="table" or payload.schema~=1 or type(payload.requestId)~="string" or #payload.requestId<1 or #payload.requestId>96 then return false,"request_invalid" end
    local valid={schema=true,requestId=true,action=true,target=true,role=true,capabilities=true,expectedEpoch=true,correlationId=true}
    for k in pairs(payload) do if not valid[k] then return false,"request_field_invalid" end end
    if not ref(payload.target,"staff") then return false,"target_invalid" end
    if payload.target==s.staffRef and (payload.action~="update" or type(payload.capabilities)~="table" or payload.capabilities.staff_manage~=true) then
        audit("staff_decision",store.grants[s.staffRef],s,"staff_manage",false,"self_authority_reduction_forbidden",payload,{targetStaffRef=payload.target})
        return false,"self_authority_reduction_forbidden"
    end
    local target=store.grants[payload.target]
    if payload.action=="grant" and target then return false,"grant_exists" end
    if payload.action=="grant" and not target then
        local ok,found=pcall(function()
            local players=getOnlinePlayers();local result
            for i=0,players:size()-1 do local id=S.smbPrincipal(players:get(i));if id and id.staffRef==payload.target then if result then return nil end;result=id end end
            return result
        end)
        target=ok and found or nil
    end
    if not target then return false,"target_unresolved" end
    if payload.expectedEpoch~=(target.epoch or 0) then return false,"epoch_conflict" end
    if payload.action~="grant" and payload.action~="update" and payload.action~="revoke" then return false,"action_invalid" end
    local updated={};for k,v in pairs(target) do updated[k]=v end
    if payload.action=="revoke" then updated.revoked=true
    else
        if type(payload.role)~="string" or #payload.role>32 or not string.match(payload.role,"^[a-z_]+$") then return false,"role_invalid" end
        updated.bits=bits(payload.capabilities);if not updated.bits then return false,"capabilities_invalid" end
        updated.role=payload.role;updated.revoked=false
    end
    updated.epoch=(target.epoch or 0)+1;updated.roleRevision=(target.roleRevision or 0)+1
    local grants={};for k,v in pairs(store.grants) do grants[k]=v end;grants[updated.staffRef]=updated
    local actor=store.grants[s.staffRef]
    local committed,why=commit(grants,"staff_"..payload.action,actor,s,payload,updated)
    return committed,why or "authority_committed"
end

function S.smbDirectory(player)
    local allow,reason,s=S.smbAuthorize(player,"staff_manage",{requestId="staff_directory"},nil,true)
    if not allow or reason=="internal_host" then return nil,reason end
    local online={}
    local resolved=pcall(function()
        local players=getOnlinePlayers()
        for i=0,players:size()-1 do
            local p=players:get(i);local id=S.smbPrincipal(p)
            if id then online[id.staffRef]=p:getUsername() end
        end
    end)
    if not resolved then return nil,"directory_identity_unavailable" end
    local labels,resolution=labelIndex()
    local ids={};for id in pairs(store.grants) do ids[#ids+1]=id end
    table.sort(ids)
    local rows={}
    for _,id in ipairs(ids) do
        local g=store.grants[id]
        local caps={}
        for i,name in ipairs(names) do caps[name]=string.sub(g.bits,i,i)=="1" end
        rows[#rows+1]={staffRef=id,role=g.role,capabilities=caps,epoch=g.epoch,roleRevision=g.roleRevision,
            revoked=g.revoked,identityStrength=g.identityStrength,label=online[id] or labels[g.accountRef] or labels[g.loginRef],
            online=online[id]~=nil,isSelf=id==s.staffRef}
    end
    local candidates={}
    for id,username in pairs(online) do
        if not store.grants[id] then candidates[#candidates+1]={staffRef=id,label=username} end
    end
    local n=clock()
    return {schema=1,capabilityNames=names,grants=rows,candidates=candidates,labelResolution=resolution,
        authorityRevision=store.revision,session={ref=s.ref,expiresInMs=n and (s.expires-n) or nil}},nil
end

function S.smbOperationDecision(state)
    local payload={requestId=state.requestId,correlationId=state.correlationId,hostCapability=state.hostCapability}
    if SMBManagerServer.smbHostCapabilityAllows(payload) then return true end
    local cap=state.operation=="save" and "save_world" or "quit_world"
    if not state.staffTicket then
        audit("staff_decision",nil,nil,cap,false,"authority_ticket_missing",payload)
        return false
    end
    local allowed=S.smbAuthorize(state.requester,cap,payload,state.staffTicket,true)
    return allowed==true
end
