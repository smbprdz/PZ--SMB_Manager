--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

SMBManagerServerVehicleClaimPolicy = SMBManagerServerVehicleClaimPolicy or {} -- Server-only vehicle eligibility policy.
SMBManagerServerVehicleClaimPolicy.VERSION = 1 -- Live qualification contract version.
SMBManagerServerVehicleClaimPolicy.MAX_ACTIVE_PER_OWNER = 1 -- Conservative active vehicle quota.
SMBManagerServerVehicleClaimPolicy.MAX_PENDING_PER_OWNER = 1 -- Conservative pending proposal quota.

function SMBManagerServerVehicleClaimPolicy.smbReadPlayerValue(player, method)
    if not player or type(player[method]) ~= "function" then
        return nil, false
    end
    local ok, value = pcall(player[method], player)
    return ok and value or nil, ok
end

function SMBManagerServerVehicleClaimPolicy.smbReadVehicleValue(vehicle, method, argument)
    if not vehicle or type(vehicle[method]) ~= "function" then
        return nil, false
    end
    local ok, value = nil, nil
    if argument == nil then
        ok, value = pcall(vehicle[method], vehicle)
    else
        ok, value = pcall(vehicle[method], vehicle, argument)
    end
    return ok and value or nil, ok
end

function SMBManagerServerVehicleClaimPolicy.smbOwnerUsage(state, ownerRef, excludedProposalId)
    local active = 0
    local pending = 0
    for _, claimId in ipairs(type(state) == "table" and state.claimIds or {}) do
        local claim = state.claims and state.claims[claimId] or nil
        if claim and claim.status == "active" and claim.ownerRef == ownerRef then
            active = active + 1
        end
    end
    for _, claimId in ipairs(type(state) == "table" and state.proposalIds or {}) do
        local proposal = state.proposals and state.proposals[claimId] or nil
        if claimId ~= excludedProposalId and proposal and proposal.status == "proposed" and proposal.ownerRef == ownerRef then
            pending = pending + 1
        end
    end
    return active, pending
end

function SMBManagerServerVehicleClaimPolicy.smbEvaluate(player, resolved, state, action, proposalId)
    if type(resolved) ~= "table" or not resolved.vehicle or type(resolved.candidate) ~= "table"
        or type(resolved.fingerprint) ~= "string" or resolved.fingerprint == "" then
        return nil, "vehicle_resolution_invalid"
    end
    local registry = SMBManagerServerClaimsRegistry
    if type(registry) ~= "table" or type(registry.smbActor) ~= "function"
        or type(registry.smbReadVehicleMarker) ~= "function" then
        return nil, "registry_unavailable"
    end
    local ownerRef = registry.smbActor(player)
    if type(ownerRef) ~= "string" or ownerRef == "" then
        return nil, "strong_identity_required"
    end
    local dead, deadRead = SMBManagerServerVehicleClaimPolicy.smbReadPlayerValue(player, "isDead")
    if not deadRead then
        return nil, "player_life_unavailable"
    end
    if dead == true then
        return nil, "player_dead"
    end
    local currentVehicle, vehicleRead = SMBManagerServerVehicleClaimPolicy.smbReadPlayerValue(player, "getVehicle")
    if not vehicleRead or not currentVehicle then
        return nil, "player_vehicle_required"
    end
    if currentVehicle ~= resolved.vehicle then
        return nil, "player_vehicle_mismatch"
    end
    local driver, driverRead = SMBManagerServerVehicleClaimPolicy.smbReadVehicleValue(resolved.vehicle, "isDriver", player)
    if not driverRead then
        return nil, "vehicle_driver_unavailable"
    end
    if driver ~= true then
        return nil, "vehicle_driver_required"
    end
    local stopped, stoppedRead = SMBManagerServerVehicleClaimPolicy.smbReadVehicleValue(resolved.vehicle, "isStopped")
    if not stoppedRead then
        return nil, "vehicle_motion_unavailable"
    end
    if stopped ~= true then
        return nil, "vehicle_must_be_stopped"
    end
    local marker, markerReason = registry.smbReadVehicleMarker(resolved.vehicle)
    if markerReason then
        return nil, markerReason
    end
    if marker then
        return nil, "vehicle_marker_conflict"
    end
    local active, pending = SMBManagerServerVehicleClaimPolicy.smbOwnerUsage(state, ownerRef, proposalId)
    if active >= SMBManagerServerVehicleClaimPolicy.MAX_ACTIVE_PER_OWNER then
        return nil, "vehicle_claim_quota_reached"
    end
    if (action == "propose" or action == "preview") and pending >= SMBManagerServerVehicleClaimPolicy.MAX_PENDING_PER_OWNER then
        return nil, "vehicle_proposal_quota_reached"
    end
    return {
        version = SMBManagerServerVehicleClaimPolicy.VERSION,
        ownerRef = ownerRef,
        assetKey = resolved.candidate.key,
        sqlId = resolved.candidate.locator and resolved.candidate.locator.sqlId or nil,
        fingerprint = resolved.fingerprint,
        revision = type(state) == "table" and tonumber(state.revision) or nil,
        action = action
    }, nil
end
