-- Dermo Chat: environment, filesystem, config, time and small helpers.
local JSON = require("json")

local M = {}

local DEFAULT_SERVER = "https://critically-cultured-skater.cloudpub.ru"
local activeConfigPath = nil

function M.getEnv()
    if type(getgenv) == "function" then
        local ok, value = pcall(getgenv)
        if ok and type(value) == "table" then
            return value
        end
    end
    return _G
end

M.env = M.getEnv()

function M.trim(s)
    if type(s) ~= "string" then
        return ""
    end
    return (s:match("^%s*(.-)%s*$")) or ""
end

function M.startsWith(s, prefix)
    return type(s) == "string" and type(prefix) == "string" and s:sub(1, #prefix) == prefix
end

function M.endsWith(s, suffix)
    return type(s) == "string" and type(suffix) == "string" and #s >= #suffix and s:sub(-#suffix) == suffix
end

function M.clamp(v, lo, hi)
    if v < lo then
        return lo
    elseif v > hi then
        return hi
    end
    return v
end

function M.nowMs()
    return os.time() * 1000
end

function M.urlEncode(text)
    return (tostring(text):gsub("([^%w%-_%.~])", function(ch)
        return string.format("%%%02X", string.byte(ch))
    end))
end

function M.buildQuery(query)
    if type(query) ~= "table" then
        return ""
    end
    local keys = {}
    for k, v in pairs(query) do
        if v ~= nil then
            keys[#keys + 1] = k
        end
    end
    table.sort(keys, function(a, b)
        return tostring(a) < tostring(b)
    end)
    local parts = {}
    for i = 1, #keys do
        local k = keys[i]
        parts[#parts + 1] = M.urlEncode(k) .. "=" .. M.urlEncode(query[k])
    end
    return table.concat(parts, "&")
end

function M.tzOffsetMinutes()
    local now = os.time()
    local localTable = os.date("*t", now)
    local utcTable = os.date("!*t", now)
    local diff = os.time(localTable) - os.time(utcTable)
    if diff >= 0 then
        return math.floor(diff / 60 + 0.5)
    end
    return math.ceil(diff / 60 - 0.5)
end

function M.formatOffset(tz)
    tz = tonumber(tz) or 0
    local sign = "+"
    if tz < 0 then
        sign = "-"
        tz = -tz
    end
    return string.format("UTC%s%02d:%02d", sign, math.floor(tz / 60), tz % 60)
end

function M.formatTime(ms)
    local seconds = math.floor((tonumber(ms) or 0) / 1000)
    return os.date("%H:%M", seconds)
end

function M.formatTzClock(tz)
    local seconds = os.time() + (tonumber(tz) or 0) * 60
    return os.date("!%H:%M", seconds)
end

function M.formatDateISO(iso)
    if type(iso) ~= "string" or iso == "" then
        return ""
    end
    local y, m, d = iso:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)")
    if y then
        return d .. "." .. m .. "." .. y
    end
    return iso
end

function M.wait(seconds)
    if type(task) == "table" and type(task.wait) == "function" then
        return task.wait(seconds)
    end
    if type(wait) == "function" then
        return wait(seconds)
    end
    return 0
end

function M.spawn(fn, ...)
    if type(task) == "table" and type(task.spawn) == "function" then
        return task.spawn(fn, ...)
    end
    if type(spawn) == "function" then
        return spawn(fn, ...)
    end
    local co = coroutine.create(fn)
    local ok, err = coroutine.resume(co, ...)
    if not ok then
        warn("[Dermo] " .. tostring(err))
    end
    return co
end

function M.defer(fn, ...)
    if type(task) == "table" and type(task.defer) == "function" then
        return task.defer(fn, ...)
    end
    return M.spawn(fn, ...)
end

-- Executor filesystem ---------------------------------------------------------
function M.getWorkspaceDir()
    if type(getworkspace) == "function" then
        local ok, value = pcall(getworkspace)
        if ok and type(value) == "string" and value ~= "" then
            return value:gsub("[/\\]+$", "")
        end
    end
    return nil
end

function M.fsAvailable()
    return type(readfile) == "function" and type(writefile) == "function"
end

function M.ensureDir(path)
    if type(makefolder) ~= "function" or type(path) ~= "string" or path == "" then
        return
    end
    local isAbs = path:sub(1, 1) == "/"
    local acc = nil
    for part in path:gmatch("[^/\\]+") do
        if acc == nil then
            acc = isAbs and ("/" .. part) or part
        else
            acc = acc .. "/" .. part
        end
        if type(isfolder) == "function" then
            local ok, exists = pcall(isfolder, acc)
            if not (ok and exists) then
                pcall(makefolder, acc)
            end
        else
            pcall(makefolder, acc)
        end
    end
end

local function parentDir(path)
    return path:match("^(.*)[/\\][^/\\]+$")
end

function M.fileRead(path)
    if type(readfile) ~= "function" then
        return nil, "filesystem unavailable"
    end
    local ok, data = pcall(readfile, path)
    if ok and type(data) == "string" then
        return data
    end
    return nil, tostring(data)
end

function M.fileWrite(path, content)
    if type(writefile) ~= "function" then
        return false, "filesystem unavailable"
    end
    local dir = parentDir(path)
    if dir then
        M.ensureDir(dir)
    end
    local ok, err = pcall(writefile, path, content)
    if not ok then
        return false, tostring(err)
    end
    return true
end

function M.fileDelete(path)
    if type(delfile) ~= "function" or type(path) ~= "string" or path == "" then
        return false
    end
    local ok, err = pcall(delfile, path)
    return ok, err
end

function M.fileExists(path)
    if type(isfile) == "function" then
        local ok, res = pcall(isfile, path)
        if ok then
            return res == true
        end
    end
    return M.fileRead(path) ~= nil
end

function M.setClipboard(text)
    text = tostring(text or "")
    for _, name in ipairs({ "setclipboard", "toclipboard", "setrbxclipboard" }) do
        local fn = rawget(_G, name)
        if type(fn) ~= "function" and type(M.env) == "table" then
            fn = M.env[name]
        end
        if type(fn) == "function" then
            local ok = pcall(fn, text)
            if ok then
                return true
            end
        end
    end
    return false
end

function M.openExternal(url)
    if type(url) ~= "string" or not (url:match("^https?://") or url:match("^HTTPS?://")) then
        return false, false
    end
    for _, name in ipairs({ "openbrowser", "openurl" }) do
        local fn = rawget(_G, name)
        if type(fn) ~= "function" and type(M.env) == "table" then
            fn = M.env[name]
        end
        if type(fn) == "function" then
            local ok = pcall(fn, url)
            if ok then
                return true, false
            end
        end
    end
    local ok, res = pcall(function()
        return game:GetService("GuiService"):OpenBrowserWindow(url)
    end)
    if ok and res ~= false then
        return true, false
    end
    if M.setClipboard(url) then
        return false, true
    end
    return false, false
end

-- Config ----------------------------------------------------------------------
function M.configPaths()
    local out = {}
    local seen = {}
    local function add(path)
        if type(path) == "string" and path ~= "" and not seen[path] then
            seen[path] = true
            out[#out + 1] = path
        end
    end
    if type(M.env.DermoConfigPath) == "string" then
        add(M.env.DermoConfigPath)
    end
    local ws = M.getWorkspaceDir()
    if ws then
        add(ws .. "/Dermo/config.json")
    end
    add("Dermo/config.json")
    add("Dermo_config.json")
    return out
end

local function cleanConfig(cfg)
    local language = tostring(cfg.language or "en"):lower()
    if language ~= "ru" then
        language = "en"
    end
    return {
        serverUrl = type(cfg.serverUrl) == "string" and cfg.serverUrl or DEFAULT_SERVER,
        replaceOriginal = cfg.replaceOriginal ~= false,
        autoexec = cfg.autoexec == true,
        autoexecPath = type(cfg.autoexecPath) == "string" and cfg.autoexecPath or "",
        language = language,
    }
end

function M.defaultConfig()
    local cfg = {
        serverUrl = DEFAULT_SERVER,
        replaceOriginal = true,
        autoexec = false,
        autoexecPath = "",
        language = "en",
    }
    if type(M.env.DermoServerUrl) == "string" and M.env.DermoServerUrl ~= "" then
        cfg.serverUrl = M.env.DermoServerUrl
    end
    return cfg
end

function M.loadConfig()
    local cfg = M.defaultConfig()
    local loadedFromFile = false
    if type(M.env.DermoMemoryConfig) == "table" then
        local mem = cleanConfig(M.env.DermoMemoryConfig)
        for k, v in pairs(mem) do
            cfg[k] = v
        end
        loadedFromFile = true
    end
    if M.fsAvailable() then
        for _, path in ipairs(M.configPaths()) do
            local raw = M.fileRead(path)
            if raw and raw ~= "" then
                local ok, data = pcall(JSON.decode, raw)
                if ok and type(data) == "table" then
                    local parsed = cleanConfig(data)
                    for k, v in pairs(parsed) do
                        cfg[k] = v
                    end
                    activeConfigPath = path
                    loadedFromFile = true
                    break
                end
            end
        end
    end
    if type(M.env.DermoForceServerUrl) == "string" and M.env.DermoForceServerUrl ~= "" then
        cfg.serverUrl = M.env.DermoForceServerUrl
    end
    if not loadedFromFile or type(cfg.serverUrl) ~= "string" or cfg.serverUrl == "" then
        cfg.serverUrl = M.defaultConfig().serverUrl
    end
    cfg.serverUrl = cfg.serverUrl:gsub("/+$", "")
    M.env.DermoMemoryConfig = cleanConfig(cfg)
    return cfg
end

function M.saveConfig(cfg)
    local clean = cleanConfig(cfg)
    M.env.DermoMemoryConfig = clean
    if not M.fsAvailable() then
        return true, "memory"
    end
    local encoded = JSON.encode(clean)
    local candidates = {}
    if activeConfigPath then
        candidates[#candidates + 1] = activeConfigPath
    end
    for _, path in ipairs(M.configPaths()) do
        local duplicate = false
        for _, existing in ipairs(candidates) do
            if existing == path then
                duplicate = true
                break
            end
        end
        if not duplicate then
            candidates[#candidates + 1] = path
        end
    end
    local lastErr = "unknown error"
    for _, path in ipairs(candidates) do
        local ok, err = M.fileWrite(path, encoded)
        if ok then
            activeConfigPath = path
            return true, path
        end
        lastErr = err or lastErr
    end
    return false, lastErr
end

function M.configPath()
    return activeConfigPath
end

return M
