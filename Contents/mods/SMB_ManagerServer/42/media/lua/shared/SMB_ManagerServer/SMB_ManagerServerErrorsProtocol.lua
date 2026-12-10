--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

SMBManagerServer = SMBManagerServer or {} -- Shared namespace of the Manager Server.
SMBManagerServer.ERRORS_REQUEST = "errors_request" -- Staff read of the dedicated server's own error log.
SMBManagerServer.ERRORS_RESPONSE = "errors_response" -- Reply to the staff read of the server error log.
SMBManagerServer.ERRORS_SCHEMA = 1 -- Schema of the server error log request and reply.
SMBManagerServer.ERRORS_PAGE_BYTES = 12288 -- Largest text carried by one reply.
SMBManagerServer.ERRORS_MAX_PAGE = 999 -- Highest list page a request may ask for.

local function smbErrorsProtocolText(value, limit)
    return type(value) == "string" and value ~= "" and #value <= limit and not string.find(value, "[%c]")
end

function SMBManagerServer.smbValidErrorsRequest(payload)
    if type(payload) ~= "table" then
        return false, "invalid_payload"
    end
    local allowed = {schema = true, requestId = true, mode = true, page = true, name = true, group = true, kind = true, session = true}
    for key in pairs(payload) do
        if not allowed[key] then
            return false, "unexpected_field"
        end
    end
    if payload.schema ~= SMBManagerServer.ERRORS_SCHEMA or not smbErrorsProtocolText(payload.requestId, 96) then
        return false, "invalid_request"
    end
    if payload.mode == "list" then
        local page = payload.page
        if page ~= nil and (type(page) ~= "number" or page ~= math.floor(page) or page < 1 or page > SMBManagerServer.ERRORS_MAX_PAGE) then
            return false, "invalid_page"
        end
        return true, nil
    end
    if payload.mode == "detail" then
        if not smbErrorsProtocolText(payload.name, 160) or not string.match(payload.name, "^[%w%-_%.]+%.md$") then
            return false, "invalid_name"
        end
        return true, nil
    end
    if payload.mode == "copy" then
        if payload.kind ~= "short" and payload.kind ~= "full" then
            return false, "invalid_kind"
        end
        if not smbErrorsProtocolText(payload.group, 512) or not smbErrorsProtocolText(payload.session, 96) then
            return false, "invalid_group"
        end
        return true, nil
    end
    return false, "invalid_mode"
end

function SMBManagerServer.smbErrorsPayload(requestId, mode, ok, reason, extra)
    local payload = {schema = SMBManagerServer.ERRORS_SCHEMA, requestId = requestId, mode = mode, ok = ok == true, reason = reason}
    if type(extra) == "table" then
        for key, value in pairs(extra) do
            payload[key] = value
        end
    end
    return payload
end
