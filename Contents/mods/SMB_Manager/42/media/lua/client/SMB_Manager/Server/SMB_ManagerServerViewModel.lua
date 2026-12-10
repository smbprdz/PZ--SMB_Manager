--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

SMBManager = SMBManager or {} -- Shared client namespace for the ModSelector extension.
SMBManager.ServerView = SMBManager.ServerView or {} -- Pure projection of the remote preview contract.

local SMB_MANAGER_SERVER_MAX_PREVIEW_CHANGES = 1000000 -- Upper bound for a valid preview counter.
local SMB_MANAGER_SERVER_CRITICAL = {Password = true, RCONPassword = true, ServerPlayerID = true, RCONPort = true, DefaultPort = true, PublicName = true, MaxPlayers = true} -- Critical fields the Java preview may report.

local function smbServerViewReason(payload)
    local reason = tostring(payload or "preview_unavailable")
    reason = string.gsub(reason, "[%z\1-\31\127]", " ")
    if #reason > 160 then
        reason = string.sub(reason, 1, 157) .. "..."
    end
    return reason
end

local function smbServerViewDangerFields(losing)
    local fields = {}
    for field in string.gmatch(losing or "", "[^,]+") do
        local clean = string.match(field, "^%s*(.-)%s*$")
        if not clean or not SMB_MANAGER_SERVER_CRITICAL[clean] then
            return nil
        end
        fields[#fields + 1] = clean
    end
    if #fields == 0 or table.concat(fields, ", ") ~= losing then
        return nil
    end
    return fields
end

function SMBManager.ServerView.smbClassify(read, payload)
    if read ~= true or type(payload) ~= "string" then
        return {allowed = false, reason = smbServerViewReason(payload)}
    end
    if #payload > 512 then
        return {allowed = false, reason = "preview_contract_too_large"}
    end
    if payload == "new:remote_missing" then
        return {allowed = true, verdict = "new", changed = "0", losing = ""}
    end
    local verdict, changed, losing = string.match(payload,
        "^(%a+):(%d+)|(.*)$")
    if verdict ~= "safe" and verdict ~= "danger" then
        return {allowed = false, reason = "preview_contract_invalid"}
    end
    local number = tonumber(changed)
    if not number or number < 0 or number > SMB_MANAGER_SERVER_MAX_PREVIEW_CHANGES then
        return {allowed = false, reason = "preview_count_invalid"}
    end
    if verdict == "safe" and losing ~= "" then
        return {allowed = false, reason = "preview_safe_has_fields"}
    end
    if verdict == "danger" and not smbServerViewDangerFields(losing) then
        return {allowed = false, reason = "preview_danger_missing_fields"}
    end
    return {
        allowed = true,
        verdict = verdict,
        changed = changed,
        losing = losing or ""
    }
end

function SMBManager.ServerView.smbFormLayout(screenWidth, screenHeight,
        fontHeight, fieldCount)
    local viewportWidth = math.max(1, tonumber(screenWidth) or 1)
    local viewportHeight = math.max(1, tonumber(screenHeight) or 1)
    local rowHeight = math.max(1, (tonumber(fontHeight) or 1) + 8)
    local gap = 8
    local buttonHeight = math.max((tonumber(fontHeight) or 1) + 6, 25)
    local width = math.min(502, math.max(1, viewportWidth - 20))
    local helpRows = 5
    local desiredHeight = 48 + rowHeight * ((tonumber(fieldCount) or 0) + helpRows + 2)
        + gap * (tonumber(fieldCount) or 0) + buttonHeight
    local height = math.min(desiredHeight,
        math.max(1, viewportHeight - 20))
    local padding = math.max(0, math.min(16,
        math.floor(math.max(0, width - 1) / 4)))
    local titleBand = padding * 2 + rowHeight
    local buttonBand = padding * 2 + buttonHeight
    local bodyWidth = math.max(1, width - padding * 2)
    local bodyHeight = math.max(1, height - titleBand - buttonBand)
    local usableWidth = math.max(1, bodyWidth - 17)
    local stacked = usableWidth < 360
    local labelWidth = stacked and usableWidth or math.min(150,
        math.max(1, math.floor(usableWidth * 0.36)))
    local fieldWidth = stacked and usableWidth
        or math.max(1, usableWidth - labelWidth)
    local entryOffset = stacked and ((tonumber(fontHeight) or 1) + 4) or 0
    local fieldStride = rowHeight + gap + entryOffset
    local contentHeight = math.max(1,
        (tonumber(fieldCount) or 0) * fieldStride - gap)
    local buttonWidth = math.min(110,
        math.max(1, math.floor((width - padding * 3) / 2)))
    return {
        width = width,
        height = height,
        padding = padding,
        rowHeight = rowHeight,
        gap = gap,
        buttonHeight = buttonHeight,
        buttonWidth = buttonWidth,
        bodyY = titleBand,
        bodyWidth = bodyWidth,
        bodyHeight = bodyHeight,
        stacked = stacked,
        labelWidth = labelWidth,
        fieldWidth = fieldWidth,
        fieldX = stacked and 0 or labelWidth,
        entryOffset = entryOffset,
        fieldStride = fieldStride,
        contentHeight = contentHeight
    }
end
