-- Dermo Chat: small JSON encoder/decoder (no external dependencies).
local M = {}

local ARRAY_MT = { __jsontype = "array" }
local NULL = {}

function M.array(t)
    return setmetatable(t or {}, ARRAY_MT)
end

local ESCAPES = {
    ["\""] = "\\\"",
    ["\\"] = "\\\\",
    ["\b"] = "\\b",
    ["\f"] = "\\f",
    ["\n"] = "\\n",
    ["\r"] = "\\r",
    ["\t"] = "\\t",
}

local function escapeString(s)
    s = s:gsub('[%z\1-\31\\"]', function(ch)
        local mapped = ESCAPES[ch]
        if mapped then
            return mapped
        end
        return string.format("\\u%04x", string.byte(ch))
    end)
    return '"' .. s .. '"'
end

local function isArray(t)
    local mt = getmetatable(t)
    if mt == ARRAY_MT then
        return true
    end
    local count = 0
    for k in pairs(t) do
        if type(k) ~= "number" or k < 1 or k % 1 ~= 0 then
            return false
        end
        count = count + 1
    end
    if count == 0 then
        return false
    end
    for i = 1, count do
        if t[i] == nil then
            return false
        end
    end
    return true
end

local function encodeValue(v, seen, depth)
    if depth > 64 then
        error("json: too deeply nested")
    end
    local tv = type(v)
    if v == nil then
        return "null"
    elseif tv == "boolean" then
        return v and "true" or "false"
    elseif tv == "number" then
        if v ~= v or v == math.huge or v == -math.huge then
            error("json: cannot encode non-finite number")
        end
        if v == 0 then
            v = 0
        end
        return tostring(v)
    elseif tv == "string" then
        return escapeString(v)
    elseif tv ~= "table" then
        error("json: cannot encode " .. tv)
    end
    if seen[v] then
        error("json: circular reference")
    end
    seen[v] = true
    local out = {}
    if isArray(v) then
        for i = 1, #v do
            out[i] = encodeValue(v[i], seen, depth + 1)
        end
        seen[v] = nil
        return "[" .. table.concat(out, ",") .. "]"
    end
    local keys = {}
    for k in pairs(v) do
        local tk = type(k)
        if tk ~= "string" and tk ~= "number" then
            seen[v] = nil
            error("json: invalid object key type " .. tk)
        end
        keys[#keys + 1] = k
    end
    table.sort(keys, function(a, b)
        return tostring(a) < tostring(b)
    end)
    for i = 1, #keys do
        local k = keys[i]
        local val = v[k]
        if val ~= nil then
            out[#out + 1] = escapeString(tostring(k)) .. ":" .. encodeValue(val, seen, depth + 1)
        end
    end
    seen[v] = nil
    return "{" .. table.concat(out, ",") .. "}"
end

function M.encode(value)
    return encodeValue(value, {}, 0)
end

local function decodeError(pos, message)
    error("json: " .. message .. " at byte " .. tostring(pos), 0)
end

local function utf8Char(cp)
    if cp < 0x80 then
        return string.char(cp)
    elseif cp < 0x800 then
        return string.char(0xC0 + math.floor(cp / 0x40), 0x80 + (cp % 0x40))
    elseif cp >= 0xD800 and cp <= 0xDFFF then
        -- Lone UTF-16 surrogates are not valid Unicode scalar values.
        return "?"
    elseif cp < 0x10000 then
        return string.char(
            0xE0 + math.floor(cp / 0x1000),
            0x80 + (math.floor(cp / 0x40) % 0x40),
            0x80 + (cp % 0x40)
        )
    elseif cp <= 0x10FFFF then
        return string.char(
            0xF0 + math.floor(cp / 0x40000),
            0x80 + (math.floor(cp / 0x1000) % 0x40),
            0x80 + (math.floor(cp / 0x40) % 0x40),
            0x80 + (cp % 0x40)
        )
    end
    return "?"
end

function M.decode(str)
    if type(str) ~= "string" then
        error("json: expected string", 0)
    end
    local s = str
    local len = #s
    local pos = 1

    local function skipSpace()
        while pos <= len do
            local b = string.byte(s, pos)
            if b == 32 or b == 9 or b == 10 or b == 13 then
                pos = pos + 1
            else
                break
            end
        end
    end

    local parseValue

    local function parseString()
        if string.byte(s, pos) ~= 34 then
            decodeError(pos, "expected string")
        end
        pos = pos + 1
        local chunks = {}
        local start = pos
        while pos <= len do
            local b = string.byte(s, pos)
            if b == 34 then
                if pos > start then
                    chunks[#chunks + 1] = s:sub(start, pos - 1)
                end
                pos = pos + 1
                return table.concat(chunks)
            elseif b == 92 then
                if pos > start then
                    chunks[#chunks + 1] = s:sub(start, pos - 1)
                end
                pos = pos + 1
                local esc = s:sub(pos, pos)
                local map = { ['"'] = '"', ["\\"] = "\\", ["/"] = "/", b = "\b", f = "\f", n = "\n", r = "\r", t = "\t" }
                if map[esc] then
                    chunks[#chunks + 1] = map[esc]
                    pos = pos + 1
                elseif esc == "u" then
                    local hex = s:sub(pos + 1, pos + 4)
                    if #hex ~= 4 or not hex:match("^[0-9a-fA-F]+$") then
                        decodeError(pos, "invalid unicode escape")
                    end
                    local cp = tonumber(hex, 16)
                    pos = pos + 5
                    if cp >= 0xD800 and cp <= 0xDBFF and s:sub(pos, pos + 1) == "\\u" then
                        local lowHex = s:sub(pos + 2, pos + 5)
                        local low = tonumber(lowHex, 16)
                        if low and low >= 0xDC00 and low <= 0xDFFF then
                            cp = 0x10000 + (cp - 0xD800) * 0x400 + (low - 0xDC00)
                            pos = pos + 6
                        end
                    end
                    chunks[#chunks + 1] = utf8Char(cp)
                else
                    decodeError(pos, "invalid escape")
                end
                start = pos
            elseif b < 32 then
                decodeError(pos, "control character in string")
            else
                pos = pos + 1
            end
        end
        decodeError(pos, "unterminated string")
    end

    local function parseNumber()
        local start = pos
        if string.byte(s, pos) == 45 then
            pos = pos + 1
        end
        local digitsStart = pos
        while pos <= len do
            local b = string.byte(s, pos)
            if b >= 48 and b <= 57 then
                pos = pos + 1
            else
                break
            end
        end
        if pos == digitsStart then
            decodeError(start, "invalid number")
        end
        if string.byte(s, pos) == 46 then
            pos = pos + 1
            local fracStart = pos
            while pos <= len do
                local b = string.byte(s, pos)
                if b >= 48 and b <= 57 then
                    pos = pos + 1
                else
                    break
                end
            end
            if pos == fracStart then
                decodeError(start, "invalid number")
            end
        end
        local e = string.byte(s, pos)
        if e == 101 or e == 69 then
            pos = pos + 1
            local sign = string.byte(s, pos)
            if sign == 43 or sign == 45 then
                pos = pos + 1
            end
            local expStart = pos
            while pos <= len do
                local b = string.byte(s, pos)
                if b >= 48 and b <= 57 then
                    pos = pos + 1
                else
                    break
                end
            end
            if pos == expStart then
                decodeError(start, "invalid number")
            end
        end
        local num = tonumber(s:sub(start, pos - 1))
        if num == nil then
            decodeError(start, "invalid number")
        end
        return num
    end

    local function parseArray(depth)
        pos = pos + 1
        local arr = {}
        skipSpace()
        if string.byte(s, pos) == 93 then
            pos = pos + 1
            return arr
        end
        local index = 0
        while true do
            skipSpace()
            local value = parseValue(depth + 1)
            index = index + 1
            if value ~= NULL then
                arr[index] = value
            end
            skipSpace()
            local b = string.byte(s, pos)
            if b == 44 then
                pos = pos + 1
            elseif b == 93 then
                pos = pos + 1
                return arr
            else
                decodeError(pos, "expected ',' or ']'")
            end
        end
    end

    local function parseObject(depth)
        pos = pos + 1
        local obj = {}
        skipSpace()
        if string.byte(s, pos) == 125 then
            pos = pos + 1
            return obj
        end
        while true do
            skipSpace()
            local key = parseString()
            skipSpace()
            if string.byte(s, pos) ~= 58 then
                decodeError(pos, "expected ':'")
            end
            pos = pos + 1
            skipSpace()
            local value = parseValue(depth + 1)
            if value ~= NULL then
                obj[key] = value
            end
            skipSpace()
            local b = string.byte(s, pos)
            if b == 44 then
                pos = pos + 1
            elseif b == 125 then
                pos = pos + 1
                return obj
            else
                decodeError(pos, "expected ',' or '}'")
            end
        end
    end

    parseValue = function(depth)
        if depth > 100 then
            decodeError(pos, "too deeply nested")
        end
        skipSpace()
        if pos > len then
            decodeError(pos, "unexpected end of input")
        end
        local b = string.byte(s, pos)
        if b == 34 then
            return parseString()
        elseif b == 123 then
            return parseObject(depth)
        elseif b == 91 then
            return parseArray(depth)
        elseif b == 45 or (b >= 48 and b <= 57) then
            return parseNumber()
        elseif s:sub(pos, pos + 3) == "true" then
            pos = pos + 4
            return true
        elseif s:sub(pos, pos + 4) == "false" then
            pos = pos + 5
            return false
        elseif s:sub(pos, pos + 3) == "null" then
            pos = pos + 4
            return NULL
        end
        decodeError(pos, "unexpected character")
    end

    local result = parseValue(0)
    skipSpace()
    if pos <= len then
        decodeError(pos, "trailing data")
    end
    if result == NULL then
        return nil
    end
    return result
end

return M
