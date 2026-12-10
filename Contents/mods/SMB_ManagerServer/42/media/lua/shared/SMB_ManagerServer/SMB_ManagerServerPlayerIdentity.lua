--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

SMBManagerServerPlayerIdentity = SMBManagerServerPlayerIdentity or {} -- Shared opaque player identity contract.
SMBManagerServerPlayerIdentity.SCHEMA = 1 -- Identity contract schema.
SMBManagerServerPlayerIdentity.MARKER_KEY = "SMB_ManagerServerCharacterRef" -- Namespaced character marker.
SMBManagerServerPlayerIdentity.MAX_SOURCE = 192 -- Maximum normalized source length.
SMBManagerServerPlayerIdentity.MAX_LABEL = 64 -- Maximum display label length.
SMBManagerServerPlayerIdentity.MAX_SLOT = 3 -- Maximum vanilla server character slot.
SMBManagerServerPlayerIdentity.REF_HEX_LENGTH = 32 -- Opaque digest length.

local function smbPlayerIdentityTrim(value)
    local text = tostring(value or "")
    text = string.gsub(text, "^%s+", "")
    text = string.gsub(text, "%s+$", "")
    return text
end

local function smbPlayerIdentityXor32(left, right)
    local result = 0
    local bit = 1
    local a = math.floor(left or 0)
    local b = math.floor(right or 0)
    for _ = 1, 32 do
        if math.fmod(a, 2) ~= math.fmod(b, 2) then
            result = result + bit
        end
        a = math.floor(a / 2)
        b = math.floor(b / 2)
        bit = bit * 2
    end
    return result
end

local function smbPlayerIdentityHash32(value, seed)
    local hash = tonumber(seed) or 2166136261
    local modulus = 4294967296
    local text = tostring(value or "")
    for index = 1, #text do
        hash = smbPlayerIdentityXor32(hash, string.byte(text, index) or 0)
        hash = math.fmod(hash * 16777619, modulus)
    end
    local digits = "0123456789ABCDEF"
    local output = ""
    for _ = 1, 8 do
        local remainder = math.fmod(hash, 16)
        output = string.sub(digits, remainder + 1, remainder + 1) .. output
        hash = math.floor(hash / 16)
    end
    return output
end

local function smbPlayerIdentityUtf8Prefix(value, maximum)
    local text = tostring(value or "")
    if #text <= maximum then
        return text
    end
    local cut = maximum
    while cut > 0 do
        local nextByte = string.byte(text, cut + 1)
        if not nextByte or nextByte < 128 or nextByte > 191 then
            break
        end
        cut = cut - 1
    end
    return string.sub(text, 1, cut)
end

function SMBManagerServerPlayerIdentity.smbDigest(value)
    local text = tostring(value or "")
    return smbPlayerIdentityHash32("A|" .. text, 2166136261)
        .. smbPlayerIdentityHash32("B|" .. text, 2246822519)
        .. smbPlayerIdentityHash32("C|" .. text, 3266489917)
        .. smbPlayerIdentityHash32("D|" .. text, 668265263)
end

function SMBManagerServerPlayerIdentity.smbNormalizeSource(value, foldCase)
    if value == nil then
        return nil
    end
    local text = smbPlayerIdentityTrim(value)
    if text == "" or #text > SMBManagerServerPlayerIdentity.MAX_SOURCE or string.find(text, "[%c]", 1) then
        return nil
    end
    if foldCase == true then
        text = string.lower(text)
    end
    return text
end

function SMBManagerServerPlayerIdentity.smbSanitizeLabel(value)
    local text = smbPlayerIdentityTrim(value)
    text = string.gsub(text, "[%c]", " ")
    text = string.gsub(text, "%s+", " ")
    text = smbPlayerIdentityTrim(text)
    if text == "" then
        return "Sem nome"
    end
    if #text > SMBManagerServerPlayerIdentity.MAX_LABEL then
        text = smbPlayerIdentityUtf8Prefix(text, SMBManagerServerPlayerIdentity.MAX_LABEL)
    end
    return text
end

function SMBManagerServerPlayerIdentity.smbValidSalt(value)
    return type(value) == "string"
        and #value >= 16
        and #value <= SMBManagerServerPlayerIdentity.MAX_SOURCE
        and string.find(value, "[%c]", 1) == nil
end

function SMBManagerServerPlayerIdentity.smbOpaqueRef(kind, salt, value)
    if type(kind) ~= "string" or string.match(kind, "^[a-z][a-z0-9_]*$") == nil then
        return nil
    end
    if not SMBManagerServerPlayerIdentity.smbValidSalt(salt) then
        return nil
    end
    local source = SMBManagerServerPlayerIdentity.smbNormalizeSource(value, false)
    if not source then
        return nil
    end
    return kind .. "_" .. SMBManagerServerPlayerIdentity.smbDigest(kind .. "|" .. salt .. "|" .. source)
end

function SMBManagerServerPlayerIdentity.smbValidRef(value, kind)
    if type(value) ~= "string" or type(kind) ~= "string" then
        return false
    end
    local prefix = kind .. "_"
    if string.sub(value, 1, #prefix) ~= prefix or #value ~= #prefix + SMBManagerServerPlayerIdentity.REF_HEX_LENGTH then
        return false
    end
    return string.match(string.sub(value, #prefix + 1), "^[0-9A-F]+$") ~= nil
end

function SMBManagerServerPlayerIdentity.smbValidCharacterRef(value)
    return SMBManagerServerPlayerIdentity.smbValidRef(value, "chr")
end

function SMBManagerServerPlayerIdentity.smbNewCharacterRef(salt, nonce)
    return SMBManagerServerPlayerIdentity.smbOpaqueRef("chr", salt, nonce)
end

function SMBManagerServerPlayerIdentity.smbBuildObservation(salt, steamId, username, worldName, slot, label)
    if not SMBManagerServerPlayerIdentity.smbValidSalt(salt) then
        return nil, "salt_invalid"
    end
    local loginSource = SMBManagerServerPlayerIdentity.smbNormalizeSource(username, false)
    local worldSource = SMBManagerServerPlayerIdentity.smbNormalizeSource(worldName, false)
    local slotNumber = tonumber(slot)
    if not loginSource then
        return nil, "login_invalid"
    end
    if not worldSource then
        return nil, "world_invalid"
    end
    if not slotNumber or slotNumber ~= math.floor(slotNumber) or slotNumber < 0 or slotNumber > SMBManagerServerPlayerIdentity.MAX_SLOT then
        return nil, "slot_invalid"
    end
    local steamSource = SMBManagerServerPlayerIdentity.smbNormalizeSource(steamId, false)
    if steamSource and string.match(steamSource, "^%d+$") == nil then
        steamSource = nil
    end
    local accountStrength = steamSource and "steam" or "login_fallback"
    local accountSource = steamSource and ("steam|" .. steamSource) or ("login|" .. loginSource)
    local accountRef = SMBManagerServerPlayerIdentity.smbOpaqueRef("acct", salt, accountSource)
    local loginRef = SMBManagerServerPlayerIdentity.smbOpaqueRef("login", salt, loginSource)
    local worldRef = SMBManagerServerPlayerIdentity.smbOpaqueRef("world", salt, worldSource)
    local slotRef = SMBManagerServerPlayerIdentity.smbOpaqueRef("slot", salt, accountRef .. "|" .. loginRef .. "|" .. worldRef .. "|" .. tostring(slotNumber))
    if not accountRef or not loginRef or not worldRef or not slotRef then
        return nil, "identity_unavailable"
    end
    return {
        schema = SMBManagerServerPlayerIdentity.SCHEMA,
        accountRef = accountRef,
        accountStrength = accountStrength,
        loginRef = loginRef,
        worldRef = worldRef,
        slotRef = slotRef,
        slot = slotNumber,
        label = SMBManagerServerPlayerIdentity.smbSanitizeLabel(label)
    }, nil
end
