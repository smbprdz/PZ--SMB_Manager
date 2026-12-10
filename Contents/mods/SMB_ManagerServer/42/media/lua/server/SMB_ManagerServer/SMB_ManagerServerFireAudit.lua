--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

SMBManagerServerFireAudit = SMBManagerServerFireAudit or {} -- Server-owned fire observations.
local SMB_FIRE = SMBManagerServerFireAudit -- Leaf fire sensor.
SMB_FIRE.state = SMB_FIRE.state or {registered=false, pending={}, seen=setmetatable({}, {__mode="k"}), hooks={}, sequence=0, dropped=0,
    burning={}, burningOrder={}, burningHead=1, burningTail=0, burningCount=0,
    incidents={}, incidentOrder={}, incidentCounter=0, lastIncidentSweepMs=nil,
    toggles={}, toggleOrder={}, toggleHead=1, toggleTail=0, toggleCount=0,
    stoveSnapshot={}, stoveLateRegistered=false, toggleStoveInstalled=false,
    outOfScope=0, spreadSuppressed=0, incidentsOpen=0} -- Bounded pending observations, base-scope registries and dedup.
local SMB_FIRE_ACTIONS = { -- Confirmed B42.20.4 ignition seams.
    {"ISLightFromPetrol","complete"}, {"ISLightFromLiterature","complete"},
    {"ISLightFromKindle","updateKindling"}, {"ISBBQLightFromPetrol","complete"},
    {"ISBBQLightFromLiterature","complete"}, {"ISBBQLightFromKindle","animEvent"}
}
local SMB_FIRE_BURNING_MAX = 1024 -- Bounded burning-square registry; oldest dropped first.
local SMB_FIRE_BURNING_TTL_MS = 600000 -- 10 minutes; entries older than this no longer count as a live neighbour.
local SMB_FIRE_INCIDENT_CLOSE_MS = 120000 -- 120s with no new tile closes an open incident.
local SMB_FIRE_INCIDENT_MAX_OPEN = 64 -- Bounded open incidents; the oldest closes first past this.
local SMB_FIRE_NEARBY_MAX = 6 -- Up to 6 nearest online players reported as evidence, never an accusation.
local SMB_FIRE_NEARBY_RADIUS = 30 -- Tile radius (any z) for nearby-player evidence.
local SMB_FIRE_APPLIANCE_WINDOW_MS = 10800000 -- 3 hours; appliance toggle/load attribution window.
local SMB_FIRE_TOGGLE_MAX = 256 -- Bounded appliance-toggle registry; oldest dropped first.
local SMB_FIRE_NEIGHBOR_OFFSETS = {{-1,-1},{0,-1},{1,-1},{-1,0},{1,0},{-1,1},{0,1},{1,1}} -- 8 same-z neighbours.

local function smbFirePosition(square)
    return {x=square:getX(),y=square:getY(),z=square:getZ()}
end

local function smbFireNowMs()
    local ok,value=pcall(getTimestampMs)
    if ok and type(value)=="number" and value==value and value>=0 then return value end
    return nil
end

local function smbFireSquareKey(x,y,z)
    return tostring(x)..":"..tostring(y)..":"..tostring(z)
end

local function smbFireBaseAtSquare(square,character)
    if type(SMBManagerServerAccessAudit)~="table" or type(SMBManagerServerAccessAudit.smbBaseAtSquare)~="function" then
        return {inSafehouse=false}
    end
    local ok,base=pcall(SMBManagerServerAccessAudit.smbBaseAtSquare,square,character)
    if not ok or type(base)~="table" then return {inSafehouse=false} end
    return base
end

local function smbFireEmit(action, row)
    local subject=row.subject
    local state=SMB_FIRE.state
    state.sequence=state.sequence+1
    return SMBManagerServerAudit.smbEmit("world",action,subject and subject.characterRef,{
        adminSchema=1,eventKind="world.fire",sensorId="world.fire",phase="observed",
        authority="vanilla.server",authorityQuality="server_postcondition",
        actorAccountRef=subject and subject.accountRef,actorLoginRef=subject and subject.loginRef,
        actorCharacterRef=subject and subject.characterRef,actorSlotRef=subject and subject.slotRef,
        actorAccountStrength=subject and subject.accountStrength,
        identityQuality=subject and "resolved" or "unresolved",
        actorBinding=subject and "server_action_character" or "none",
        position=row.position,positionQuality="server_target_square",objectType=row.objectType,
        source=row.source,detail=row.detail,outcome=row.outcome or "fire_present",
        outcomeQuality="server_postcondition",fireOrigin=row.origin or "unidentified",
        objectsAtIgnition=row.objects,coverage="ignition_and_new_fire_only",
        damageAttribution="not_observed",droppedCount=row.dropped,
        inSafehouse=row.inSafehouse,actorAllowed=row.actorAllowed,targetAccountRef=row.targetAccountRef,
        incidentId=row.incidentId,spreadFromOutside=row.spreadFromOutside,
        nearbyPlayers=row.nearbyPlayers,probableCause=row.probableCause
    },{result="observed",reason=row.outcome or "fire_present",
        correlationId=tostring(SMBManagerServerAudit.smbStatus().sessionId).."-fire-"..state.sequence,
        target=row.targetAccountRef,
        sensitivity="internal",retentionClass="operational_30d"})
end

local function smbFireEmitSummary(incident)
    local state=SMB_FIRE.state
    state.sequence=state.sequence+1
    return SMBManagerServerAudit.smbEmit("world","fire_spread_summary",nil,{
        adminSchema=1,eventKind="world.fire",sensorId="world.fire",phase="observed",
        authority="vanilla.server",authorityQuality="server_postcondition",
        incidentId=incident.incidentId,
        position={x=incident.originX,y=incident.originY,z=incident.originZ},
        tilesBurned=incident.tiles,
        boundingBox={minX=incident.minX,minY=incident.minY,maxX=incident.maxX,maxY=incident.maxY,z=incident.originZ},
        durationMs=(incident.lastMs~=nil and incident.startMs~=nil) and (incident.lastMs-incident.startMs) or nil,
        targetAccountRef=incident.targetAccountRef,inSafehouse=true
    },{result="observed",reason="fire_spread_summary",
        correlationId=tostring(SMBManagerServerAudit.smbStatus().sessionId).."-fire-"..state.sequence,
        target=incident.targetAccountRef,
        sensitivity="internal",retentionClass="operational_30d"})
end

local function smbFireIncidentClose(incident)
    local state=SMB_FIRE.state
    state.incidents[incident.incidentId]=nil
    if incident.spreadTiles>0 then
        local ok=pcall(smbFireEmitSummary,incident)
        if not ok then state.dropped=state.dropped+1 end
    end
end

local function smbFireIncidentEvictOldest()
    local state=SMB_FIRE.state
    local oldestId=table.remove(state.incidentOrder,1)
    local incident=oldestId~=nil and state.incidents[oldestId] or nil
    if incident~=nil then
        smbFireIncidentClose(incident)
    end
end

local function smbFireIncidentCreate(x,y,z,now)
    local state=SMB_FIRE.state
    state.incidentCounter=state.incidentCounter+1
    local id="fire-incident-"..tostring(state.incidentCounter)
    local incident={incidentId=id,originX=x,originY=y,originZ=z,tiles=1,spreadTiles=0,
        minX=x,maxX=x,minY=y,maxY=y,lastMs=now,startMs=now}
    while #state.incidentOrder>=SMB_FIRE_INCIDENT_MAX_OPEN do
        smbFireIncidentEvictOldest()
    end
    state.incidents[id]=incident
    state.incidentOrder[#state.incidentOrder+1]=id
    return incident
end

local function smbFireIncidentAddTile(incident,x,y,now)
    incident.tiles=incident.tiles+1
    incident.spreadTiles=incident.spreadTiles+1
    if now~=nil then incident.lastMs=now end
    if x<incident.minX then incident.minX=x end
    if x>incident.maxX then incident.maxX=x end
    if y<incident.minY then incident.minY=y end
    if y>incident.maxY then incident.maxY=y end
end

local function smbFireIncidentSweep(now)
    local state=SMB_FIRE.state
    local toClose={}
    for id,incident in pairs(state.incidents) do
        if incident.lastMs==nil or now-incident.lastMs>=SMB_FIRE_INCIDENT_CLOSE_MS then
            toClose[#toClose+1]=id
        end
    end
    for index=1,#toClose do
        local incident=state.incidents[toClose[index]]
        if incident~=nil then
            for orderIndex=1,#state.incidentOrder do
                if state.incidentOrder[orderIndex]==incident.incidentId then
                    table.remove(state.incidentOrder,orderIndex)
                    break
                end
            end
            smbFireIncidentClose(incident)
        end
    end
end

local function smbFireBurningInsert(key,incidentId,now)
    local state=SMB_FIRE.state
    if state.burning[key]==nil then
        state.burningTail=state.burningTail+1
        state.burningOrder[state.burningTail]=key
        state.burningCount=state.burningCount+1
    end
    state.burning[key]={atMs=now,incidentId=incidentId}
    while state.burningCount>SMB_FIRE_BURNING_MAX and state.burningHead<=state.burningTail do
        local oldest=state.burningOrder[state.burningHead]
        state.burningOrder[state.burningHead]=nil
        state.burningHead=state.burningHead+1
        if oldest~=nil and state.burning[oldest]~=nil then
            state.burning[oldest]=nil
            state.burningCount=state.burningCount-1
        end
    end
end

local function smbFireNeighborMatch(x,y,z,now)
    local state=SMB_FIRE.state
    for index=1,#SMB_FIRE_NEIGHBOR_OFFSETS do
        local offset=SMB_FIRE_NEIGHBOR_OFFSETS[index]
        local entry=state.burning[smbFireSquareKey(x+offset[1],y+offset[2],z)]
        if entry~=nil and (now==nil or now-entry.atMs<=SMB_FIRE_BURNING_TTL_MS) then
            return entry
        end
    end
    local aboveEntry=state.burning[smbFireSquareKey(x,y,z+1)]
    if aboveEntry~=nil and (now==nil or now-aboveEntry.atMs<=SMB_FIRE_BURNING_TTL_MS) then
        return aboveEntry
    end
    local belowEntry=state.burning[smbFireSquareKey(x,y,z-1)]
    if belowEntry~=nil and (now==nil or now-belowEntry.atMs<=SMB_FIRE_BURNING_TTL_MS) then
        return belowEntry
    end
    return nil
end

local function smbFireNeighborHasFire(neighborSquare)
    if neighborSquare==nil then return false end
    local okBurning,burning=pcall(neighborSquare.hasFireObject,neighborSquare)
    if okBurning and burning==true then return true end
    local okObjects,objects=pcall(neighborSquare.getObjects,neighborSquare)
    if not okObjects or objects==nil then return false end
    local okSize,size=pcall(objects.size,objects)
    size=okSize and tonumber(size) or 0
    for i=0,math.min(size,16)-1 do
        local okObject,object=pcall(objects.get,objects,i)
        if okObject and object~=nil and instanceof(object,"IsoFire") then
            return true
        end
    end
    return false
end

local function smbFireOutsideNeighborScan(x,y,z)
    if type(getCell)~="function" then return false end
    local okCell,cell=pcall(getCell)
    if not okCell or cell==nil then return false end
    for index=1,#SMB_FIRE_NEIGHBOR_OFFSETS do
        local offset=SMB_FIRE_NEIGHBOR_OFFSETS[index]
        local nx,ny=x+offset[1],y+offset[2]
        local okSquare,neighborSquare=pcall(cell.getGridSquare,cell,nx,ny,z)
        if okSquare and smbFireNeighborHasFire(neighborSquare) and SMB_FIRE.state.burning[smbFireSquareKey(nx,ny,z)]==nil then
            return true
        end
    end
    return false
end

local function smbFireDistance(ax,ay,bx,by)
    local dx,dy=ax-bx,ay-by
    return math.sqrt(dx*dx+dy*dy)
end

local function smbFireNearbyPlayers(x,y)
    local players=type(getOnlinePlayers)=="function" and getOnlinePlayers() or nil
    if not players or not players.size or not players.get then return {} end
    local okSize,size=pcall(players.size,players)
    size=math.min(okSize and tonumber(size) or 0,128)
    local candidates={}
    for index=0,size-1 do
        local okPlayer,player=pcall(players.get,players,index)
        if okPlayer and player then
            local okX,px=pcall(player.getX,player)
            local okY,py=pcall(player.getY,player)
            if okX and okY then
                local distance=smbFireDistance(x,y,px,py)
                if distance<=SMB_FIRE_NEARBY_RADIUS then
                    local okRecord,record=pcall(SMBManagerServerAdminEvents.smbCurrentRecord,player)
                    local okSubject,subject=false,nil
                    if okRecord and record then okSubject,subject=pcall(SMBManagerServerAdminEvents.smbSubjectFromRecord,record) end
                    if okSubject and subject then
                        candidates[#candidates+1]={accountRef=subject.accountRef,characterRef=subject.characterRef,
                            distance=math.floor(distance*10+0.5)/10}
                    end
                end
            end
        end
    end
    for i=2,#candidates do
        local entry=candidates[i]
        local j=i-1
        while j>=1 and candidates[j].distance>entry.distance do
            candidates[j+1]=candidates[j]
            j=j-1
        end
        candidates[j+1]=entry
    end
    local nearby={}
    for i=1,math.min(#candidates,SMB_FIRE_NEARBY_MAX) do
        nearby[i]=candidates[i]
    end
    return nearby
end

local function smbFireToggleLookup(x,y,z,now)
    local entry=SMB_FIRE.state.toggles[smbFireSquareKey(x,y,z)]
    if entry==nil or entry.activated~=true then return nil end
    if now~=nil and entry.atMs~=nil and now-entry.atMs>SMB_FIRE_APPLIANCE_WINDOW_MS then return nil end
    return entry
end

local function smbFireRecentPut(x,y,z)
    if type(SMBManagerServerInventoryRuntime)~="table" or type(SMBManagerServerInventoryRuntime.smbRecentPut)~="function" then
        return nil
    end
    local ok,result=pcall(SMBManagerServerInventoryRuntime.smbRecentPut,x,y,z)
    if ok and type(result)=="table" then return result end
    return nil
end

local function smbFireProbableCause(contextMatches,x,y,z,now)
    if contextMatches then
        return {kind="ignition_action",quality="server_action_character"}
    end
    local toggle=smbFireToggleLookup(x,y,z,now)
    local put=smbFireRecentPut(x,y,z)
    if toggle==nil and put==nil then
        return {kind="unknown"}
    end
    local cause={kind="appliance",quality="probable"}
    if toggle~=nil then
        cause.toggledByAccountRef=toggle.accountRef
        cause.toggledByCharacterRef=toggle.characterRef
        cause.toggledAgoMs=(now~=nil and toggle.atMs~=nil) and (now-toggle.atMs) or nil
    end
    if put~=nil then
        cause.loadedByAccountRef=put.actorAccountRef
        cause.loadedByCharacterRef=put.actorCharacterRef
        cause.loadedAgoMs=(now~=nil and put.atUtcMs~=nil) and (now-put.atUtcMs) or nil
        cause.loadedItemTypes=put.itemTypes
    end
    return cause
end

local function smbFireSnapshot(action)
    local object,square,lit
    if action.campfire then
        object=SCampfireSystem.instance:getLuaObjectAt(action.campfire.x,action.campfire.y,action.campfire.z)
        local iso=object and object:getIsoObject()
        square=iso and iso:getSquare()
        lit=object and object.isLit
    elseif action.bbq then
        object=action.bbq;square=object:getSquare();lit=object:isLit()
    end
    if not object or not square then return nil end
    local base=smbFireBaseAtSquare(square,action.character)
    if base.inSafehouse~=true then return nil end
    local record=SMBManagerServerAdminEvents.smbCurrentRecord(action.character)
    return {object=object,campfire=action.campfire~=nil,wasLit=lit==true,square=square,base=base,
        position=smbFirePosition(square),objectType=action.campfire and "campfire" or object:getObjectName(),
        subject=record and SMBManagerServerAdminEvents.smbSubjectFromRecord(record),origin="vanilla_ignition_action"}
end

local function smbFireFinish(row, name)
    if not row or row.wasLit then return end
    local lit
    if row.campfire then lit=row.object.isLit else lit=row.object:isLit() end
    if lit==true then
        row.source=name;row.detail=name
        row.inSafehouse=true
        row.actorAllowed=row.base and row.base.actorAllowed
        row.targetAccountRef=row.base and SMBManagerServerAccessAudit.smbBaseOwnerRef(row.base)
        smbFireEmit("fire_ignited",row)
    end
end

local function smbFireWrap(original, name)
    local function smbFireAction(action,...)
        local snapOk,row=pcall(smbFireSnapshot,action)
        if not snapOk then row=nil end
        local previous=SMB_FIRE.state.context
        SMB_FIRE.state.context=row
        local ok,result=pcall(original,action,...)
        SMB_FIRE.state.context=previous
        local recorded=pcall(smbFireFinish,row,name)
        if not recorded then SMB_FIRE.state.dropped=SMB_FIRE.state.dropped+1 end
        if not ok then error(result) end
        return result
    end
    return smbFireAction
end

function SMB_FIRE.smbOnNewFire(fire)
    if not isServer() or not fire or SMB_FIRE.state.seen[fire] then return end
    SMB_FIRE.state.seen[fire]=true
    local square=fire:getSquare()
    if not square then return end
    local base=smbFireBaseAtSquare(square,nil)
    if base.inSafehouse~=true then
        SMB_FIRE.state.outOfScope=(SMB_FIRE.state.outOfScope or 0)+1
        return
    end
    local okX,x=pcall(square.getX,square)
    local okY,y=pcall(square.getY,square)
    local okZ,z=pcall(square.getZ,square)
    if not(okX and okY and okZ) then return end
    x,y,z=math.floor(x),math.floor(y),math.floor(z)
    local now=smbFireNowMs()
    local state=SMB_FIRE.state
    local key=smbFireSquareKey(x,y,z)
    local neighbor=smbFireNeighborMatch(x,y,z,now)
    if neighbor~=nil then
        local incident=state.incidents[neighbor.incidentId]
        if incident~=nil then smbFireIncidentAddTile(incident,x,y,now) end
        smbFireBurningInsert(key,neighbor.incidentId,now)
        state.spreadSuppressed=(state.spreadSuppressed or 0)+1
        return
    end
    if #state.pending>=128 then state.dropped=state.dropped+1;return end
    local context=state.context
    local contextMatches=context~=nil and context.position.x==x and context.position.y==y and context.position.z==z
    local subject=contextMatches and context.subject or nil
    local origin=contextMatches and context.origin or nil
    local actorAllowed=nil
    if contextMatches and context.base then
        actorAllowed=context.base.actorAllowed
    end
    local targetAccountRef=SMBManagerServerAccessAudit.smbBaseOwnerRef(base)
    local incident=smbFireIncidentCreate(x,y,z,now)
    incident.subject=subject
    incident.targetAccountRef=targetAccountRef
    smbFireBurningInsert(key,incident.incidentId,now)
    state.incidentsOpen=0
    for _ in pairs(state.incidents) do state.incidentsOpen=state.incidentsOpen+1 end
    local okScan,spreadFromOutside=pcall(smbFireOutsideNeighborScan,x,y,z)
    if not okScan then spreadFromOutside=false end
    local okCause,probableCause=pcall(smbFireProbableCause,contextMatches,x,y,z,now)
    if not okCause then probableCause={kind="unknown"} end
    local okNearby,nearbyPlayers=pcall(smbFireNearbyPlayers,x,y)
    if not okNearby then nearbyPlayers={} end
    local row={fire=fire,square=square,position={x=x,y=y,z=z},objectType="IsoFire",source="OnNewFire",
        subject=subject,origin=origin,incidentId=incident.incidentId,targetAccountRef=targetAccountRef,
        inSafehouse=true,actorAllowed=actorAllowed,spreadFromOutside=spreadFromOutside,
        probableCause=probableCause,nearbyPlayers=nearbyPlayers}
    local sprites={}
    for i=0,math.min(square:getObjects():size(),8)-1 do
        local object=square:getObjects():get(i)
        local sprite=object:getSprite()
        if sprite and sprite:getName() then sprites[#sprites+1]=sprite:getName() end
    end
    row.objects=table.concat(sprites,",")
    row.detail="origin="..tostring(row.origin or "unidentified")
    state.pending[#state.pending+1]=row
end

function SMB_FIRE.smbTick()
    if not isServer() then return end
    for _=1,math.min(#SMB_FIRE.state.pending,16) do
        local row=table.remove(SMB_FIRE.state.pending,1)
        if row.square:getObjects():contains(row.fire) and row.fire:getObjectIndex()>=0 then
            local ok,accepted=pcall(smbFireEmit,"fire_started",row)
            if not ok or not accepted then SMB_FIRE.state.dropped=SMB_FIRE.state.dropped+1 end
        end
    end
    if SMB_FIRE.state.dropped>0 then
        local count=SMB_FIRE.state.dropped
        local ok,emitted=pcall(smbFireEmit,"fire_observation_gap",{source="OnNewFire",outcome="queue_limit",dropped=count})
        if ok and emitted then SMB_FIRE.state.dropped=0 end
    end
    local now=smbFireNowMs()
    local state=SMB_FIRE.state
    if now~=nil and (state.lastIncidentSweepMs==nil or now-state.lastIncidentSweepMs>=1000) then
        state.lastIncidentSweepMs=now
        pcall(smbFireIncidentSweep,now)
        state.incidentsOpen=0
        for _ in pairs(state.incidents) do state.incidentsOpen=state.incidentsOpen+1 end
    end
end

function SMB_FIRE.smbObserveFire(fire)
    local ok=pcall(SMB_FIRE.smbOnNewFire,fire)
    if not ok then SMB_FIRE.state.dropped=SMB_FIRE.state.dropped+1 end
end

local function smbStovePositionKey(square)
    local okX,x=pcall(square.getX,square)
    local okY,y=pcall(square.getY,square)
    local okZ,z=pcall(square.getZ,square)
    if not(okX and okY and okZ) then return nil,nil,nil,nil end
    x,y,z=math.floor(x),math.floor(y),math.floor(z)
    return smbFireSquareKey(x,y,z),x,y,z
end

local function smbStoveActivated(object)
    local ok,value=pcall(object.Activated,object)
    return ok and value==true
end

local function smbFireToggleRecord(key,accountRef,characterRef,activated,now)
    local state=SMB_FIRE.state
    if state.toggles[key]==nil then
        state.toggleTail=state.toggleTail+1
        state.toggleOrder[state.toggleTail]=key
        state.toggleCount=state.toggleCount+1
    end
    state.toggles[key]={atMs=now,accountRef=accountRef,characterRef=characterRef,activated=activated}
    while state.toggleCount>SMB_FIRE_TOGGLE_MAX and state.toggleHead<=state.toggleTail do
        local oldest=state.toggleOrder[state.toggleHead]
        state.toggleOrder[state.toggleHead]=nil
        state.toggleHead=state.toggleHead+1
        if oldest~=nil and state.toggles[oldest]~=nil then
            state.toggles[oldest]=nil
            state.toggleCount=state.toggleCount-1
        end
    end
end

local function smbStoveRecordAndMaybeEmit(object,square,base,character,activatedAfter,via,timer,maxTemperature)
    local now=smbFireNowMs()
    local key,x,y,z=smbStovePositionKey(square)
    if key==nil then return end
    local record=SMBManagerServerAdminEvents.smbCurrentRecord(character)
    local subject=record and SMBManagerServerAdminEvents.smbSubjectFromRecord(record)
    smbFireToggleRecord(key,subject and subject.accountRef,subject and subject.characterRef,activatedAfter,now)
    if base.actorAllowed==true then return end
    local targetAccountRef=SMBManagerServerAccessAudit.smbBaseOwnerRef(base)
    local okMicrowave,isMicrowave=pcall(object.isMicrowave,object)
    local applianceType=(okMicrowave and isMicrowave==true) and "microwave" or "stove"
    SMB_FIRE.state.sequence=SMB_FIRE.state.sequence+1
    SMBManagerServerAudit.smbEmit("world","appliance_toggled",subject and subject.characterRef,{
        adminSchema=1,eventKind="world.appliance",sensorId="world.fire",
        actorAccountRef=subject and subject.accountRef,actorLoginRef=subject and subject.loginRef,
        actorCharacterRef=subject and subject.characterRef,actorSlotRef=subject and subject.slotRef,
        applianceType=applianceType,activatedAfter=activatedAfter,via=via,timer=timer,maxTemperature=maxTemperature,
        position={x=x,y=y,z=z},inSafehouse=true,actorAllowed=base.actorAllowed,targetAccountRef=targetAccountRef,
        coverage="base_appliance_toggle"
    },{target=targetAccountRef,result="observed",reason=activatedAfter and "turned_on" or "turned_off",
        correlationId=tostring(SMBManagerServerAudit.smbStatus().sessionId).."-fire-"..SMB_FIRE.state.sequence,
        sensitivity="internal",retentionClass="operational_30d"})
end

local function smbToggleStoveComplete(action)
    local state=SMB_FIRE.state
    local original=state.toggleStoveOriginal
    local object=action and action.object
    local square=nil
    if object~=nil and type(object.getSquare)=="function" then
        local okSquare,value=pcall(object.getSquare,object)
        square=okSquare and value or nil
    end
    if type(SMBManagerServerGuardWorld)=="table" and type(SMBManagerServerGuardWorld.smbStoveDistanceBlocked)=="function" then
        local okBlocked,blocked=pcall(SMBManagerServerGuardWorld.smbStoveDistanceBlocked,action and action.character,square)
        if okBlocked and blocked==true then
            return
        end
    end
    local okBase,base=pcall(SMBManagerServerAccessAudit.smbBaseAtSquare,square,action and action.character)
    if not okBase or type(base)~="table" or base.inSafehouse~=true then
        return original(action)
    end
    local activatedBefore=object~=nil and smbStoveActivated(object)
    local ok,result=pcall(original,action)
    local activatedAfter=object~=nil and smbStoveActivated(object)
    if object~=nil and activatedBefore~=activatedAfter then
        pcall(smbStoveRecordAndMaybeEmit,object,square,base,action.character,activatedAfter,"timed_action",nil,nil)
    end
    if not ok then error(result) end
    return result
end

local function smbFireStoveSquare(x,y,z)
    if type(getCell)~="function" then return nil end
    local okCell,cell=pcall(getCell)
    if not okCell or cell==nil then return nil end
    local okSquare,square=pcall(cell.getGridSquare,cell,x,y,z)
    if not okSquare then return nil end
    return square
end

function SMB_FIRE.smbStoveEarlyHook(module,command,player,args)
    if module~="stove" or command~="setOvenParamsAndToggle" then return end
    local safeArgs=type(args)=="table" and args or {}
    local x,y,z=tonumber(safeArgs.x),tonumber(safeArgs.y),tonumber(safeArgs.z)
    if x==nil or y==nil or z==nil then return end
    x,y,z=math.floor(x),math.floor(y),math.floor(z)
    local square=smbFireStoveSquare(x,y,z)
    if square==nil then return end
    local okObjects,objects=pcall(square.getObjects,square)
    if not okObjects or objects==nil then return end
    local okSize,size=pcall(objects.size,objects)
    size=okSize and tonumber(size) or 0
    local entries={}
    for i=0,math.min(size,32)-1 do
        local okObject,object=pcall(objects.get,objects,i)
        if okObject and object~=nil and instanceof(object,"IsoStove") then
            entries[#entries+1]={object=object,activated=smbStoveActivated(object)}
        end
    end
    SMB_FIRE.state.stoveSnapshot[smbFireSquareKey(x,y,z)]={square=square,entries=entries,
        timer=tonumber(safeArgs.timer),maxTemperature=tonumber(safeArgs.maxTemperature)}
end

function SMB_FIRE.smbStoveLateHook(module,command,player,args)
    if module~="stove" or command~="setOvenParamsAndToggle" then return end
    local safeArgs=type(args)=="table" and args or {}
    local x,y,z=tonumber(safeArgs.x),tonumber(safeArgs.y),tonumber(safeArgs.z)
    if x==nil or y==nil or z==nil then return end
    x,y,z=math.floor(x),math.floor(y),math.floor(z)
    local key=smbFireSquareKey(x,y,z)
    local snapshot=SMB_FIRE.state.stoveSnapshot[key]
    SMB_FIRE.state.stoveSnapshot[key]=nil
    if snapshot==nil then return end
    local okBase,base=pcall(SMBManagerServerAccessAudit.smbBaseAtSquare,snapshot.square,player)
    if not okBase or type(base)~="table" or base.inSafehouse~=true then return end
    for index=1,#snapshot.entries do
        local entry=snapshot.entries[index]
        local activatedAfter=smbStoveActivated(entry.object)
        if activatedAfter~=entry.activated then
            pcall(smbStoveRecordAndMaybeEmit,entry.object,snapshot.square,base,player,activatedAfter,
                "oven_settings_command",snapshot.timer,snapshot.maxTemperature)
        end
    end
end

local function smbFireRegisterStoveAction()
    local state=SMB_FIRE.state
    if state.toggleStoveInstalled then return true end
    if type(ISToggleStoveAction)~="table" or type(ISToggleStoveAction.complete)~="function" then return false end
    state.toggleStoveOriginal=ISToggleStoveAction.complete
    ISToggleStoveAction.complete=smbToggleStoveComplete
    state.toggleStoveInstalled=true
    return true
end

local function smbFireRegisterStoveEarlyHook()
    if type(SMBManagerServerGuardEarly)~="table" then return false end
    SMBManagerServerGuardEarly.worldHooks=SMBManagerServerGuardEarly.worldHooks or {}
    local hooks=SMBManagerServerGuardEarly.worldHooks.stove
    if hooks==nil then
        hooks={}
        SMBManagerServerGuardEarly.worldHooks.stove=hooks
    end
    for index=1,#hooks do
        if hooks[index]==SMB_FIRE.smbStoveEarlyHook then return true end
    end
    table.insert(hooks,SMB_FIRE.smbStoveEarlyHook)
    return true
end

local function smbFireRegisterStoveLateHook()
    local state=SMB_FIRE.state
    if state.stoveLateRegistered then return true end
    if not Events or not Events.OnClientCommand or type(Events.OnClientCommand.Add)~="function" then return false end
    Events.OnClientCommand.Add(SMB_FIRE.smbStoveLateHook)
    state.stoveLateRegistered=true
    return true
end

function SMB_FIRE.smbRegister()
    if not isServer() then return false end
    for _,entry in ipairs(SMB_FIRE_ACTIONS) do
        local class=_G[entry[1]]
        local key=entry[1].."."..entry[2]
        if type(class)=="table" and type(class[entry[2]])=="function" and not SMB_FIRE.state.hooks[key] then
            local wrapper=smbFireWrap(class[entry[2]],key)
            class[entry[2]]=wrapper;SMB_FIRE.state.hooks[key]=wrapper
        end
    end
    smbFireRegisterStoveAction()
    smbFireRegisterStoveEarlyHook()
    smbFireRegisterStoveLateHook()
    if not SMB_FIRE.state.registered and Events.OnNewFire and Events.OnTick then
        Events.OnNewFire.Add(SMB_FIRE.smbObserveFire)
        Events.OnTick.Add(SMB_FIRE.smbTick)
        SMB_FIRE.state.registered=true
    end
    return SMB_FIRE.state.registered
end

if isServer() and Events.OnServerStarted then Events.OnServerStarted.Add(SMB_FIRE.smbRegister) end
