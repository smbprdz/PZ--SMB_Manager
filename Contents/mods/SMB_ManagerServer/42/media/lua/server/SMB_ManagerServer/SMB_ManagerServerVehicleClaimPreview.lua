--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

SMBManagerServerVehicleClaimPreview = SMBManagerServerVehicleClaimPreview or {} -- Read-only vehicle preview service.

function SMBManagerServerVehicleClaimPreview.smbAssetConflict(state, assetKey, ownerRef)
    if type(state) ~= "table" or type(assetKey) ~= "string" then
        return false
    end
    for _, claimId in ipairs(state.claimIds or {}) do
        local claim = state.claims and state.claims[claimId] or nil
        if claim and claim.status == "active" and claim.assetKey == assetKey then
            return true, "asset_already_claimed"
        end
    end
    for _, claimId in ipairs(state.proposalIds or {}) do
        local proposal = state.proposals and state.proposals[claimId] or nil
        if proposal and proposal.status == "proposed" and proposal.assetKey == assetKey then
            if ownerRef and proposal.ownerRef == ownerRef then
                return true, "vehicle_proposal_quota_reached"
            end
            return true, "asset_already_claimed"
        end
    end
    return false, nil
end

function SMBManagerServerVehicleClaimPreview.smbBaseResult(requestId, state, resolved)
    local locator = resolved and resolved.candidate and resolved.candidate.locator or nil
    return {
        schema = SMBManagerServer.PROTOCOL_SCHEMA,
        requestId = requestId,
        ok = true,
        eligible = false,
        revision = type(state) == "table" and tonumber(state.revision) or 0,
        qualificationVersion = SMBManagerServerVehicleClaimPolicy and SMBManagerServerVehicleClaimPolicy.VERSION or nil,
        sqlId = locator and locator.sqlId or nil,
        vehicleScript = locator and locator.script or nil
    }
end

function SMBManagerServerVehicleClaimPreview.smbEvaluate(player, payload)
    local registry = SMBManagerServerClaimsRegistry
    local policy = SMBManagerServerVehicleClaimPolicy
    if type(registry) ~= "table" or type(policy) ~= "table"
        or type(registry.smbReadForPlayer) ~= "function"
        or type(registry.smbResolveLoadedVehicle) ~= "function"
        or type(policy.smbEvaluate) ~= "function" then
        return nil, "vehicle_preview_unavailable"
    end
    local viewOk, view = pcall(registry.smbReadForPlayer, player)
    if not viewOk or type(view) ~= "table" or view.ok == false then
        return nil, viewOk and (view.reason or "registry_read_failed") or "registry_read_failed"
    end
    local resolveOk, resolved, resolveReason = pcall(registry.smbResolveLoadedVehicle, payload.locator)
    if not resolveOk or not resolved then
        return nil, resolveOk and (resolveReason or "vehicle_unavailable") or "vehicle_resolve_failed"
    end
    local state = registry.state
    local result = SMBManagerServerVehicleClaimPreview.smbBaseResult(payload.requestId, state, resolved)
    local ownerRef = type(registry.smbActor) == "function" and registry.smbActor(player) or nil
    if ownerRef and type(policy.smbOwnerUsage) == "function" then
        local active, pending = policy.smbOwnerUsage(state, ownerRef, nil)
        result.activeClaims = active
        result.activeLimit = policy.MAX_ACTIVE_PER_OWNER
        result.pendingProposals = pending
        result.pendingLimit = policy.MAX_PENDING_PER_OWNER
    end
    local conflict, conflictReason = SMBManagerServerVehicleClaimPreview.smbAssetConflict(state, resolved.candidate.key, ownerRef)
    if conflict then
        result.reason = conflictReason
        return result, nil
    end
    local policyOk, qualification, policyReason = pcall(policy.smbEvaluate, player, resolved, state, "preview", nil)
    if not policyOk or type(qualification) ~= "table" then
        result.reason = policyOk and (policyReason or "vehicle_not_eligible") or "vehicle_eligibility_failed"
        return result, nil
    end
    result.eligible = true
    result.reason = nil
    return result, nil
end
