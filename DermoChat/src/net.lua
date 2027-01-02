-- Dermo Chat: HTTP transport, API client and autoexec helper.
local JSON = require("json")
local Util = require("util")
local Locale = require("locale")

local M = {}

local DEFAULT_CHAT_URL = "https://raw.githubusercontent.com/wentik-dx/RobloxPlacesScripts/main/DermoChat/chat.lua"
local LOADER_URL = "https://raw.githubusercontent.com/wentik-dx/RobloxPlacesScripts/main/DermoChat/loader.lua"
local DEFAULT_BASE_URL = "https://critically-cultured-skater.cloudpub.ru"
local baseUrl = DEFAULT_BASE_URL
local token = nil

function M.setBase(url)
    baseUrl = tostring(url or ""):gsub("/+$", "")
    if baseUrl == "" then
        baseUrl = DEFAULT_BASE_URL
    end
end

function M.getBase()
    return baseUrl
end

function M.setToken(value)
    if type(value) == "string" and value ~= "" then
        token = value
    else
        token = nil
    end
end

function M.getToken()
    return token
end

function M.chatUrl()
    if type(Util.env.DermoChatUrl) == "string" and Util.env.DermoChatUrl ~= "" then
        return Util.env.DermoChatUrl
    end
    return DEFAULT_CHAT_URL
end

function M.loaderUrl()
    if type(Util.env.DermoLoaderUrl) == "string" and Util.env.DermoLoaderUrl ~= "" then
        return Util.env.DermoLoaderUrl
    end
    return LOADER_URL
end

local function detectRequestFn()
    if type(request) == "function" then
        return request
    end
    if type(http_request) == "function" then
        return http_request
    end
    if type(syn) == "table" and type(syn.request) == "function" then
        return syn.request
    end
    if type(http) == "table" and type(http.request) == "function" then
        return http.request
    end
    if type(fluxus) == "table" and type(fluxus.request) == "function" then
        return fluxus.request
    end
    return nil
end

local function withTokenQuery(url, method)
    if not token or token == "" then
        return url
    end
    local sep = url:find("?", 1, true) and "&" or "?"
    return url .. sep .. "token=" .. Util.urlEncode(token)
end

local function gameHttpGet(url)
    local body, err
    local ok = pcall(function()
        if type(game.HttpGetAsync) == "function" then
            body = game:HttpGetAsync(url, true)
        else
            body = game:HttpGet(url, true)
        end
    end)
    if ok and type(body) == "string" then
        return body
    end
    ok, err = pcall(function()
        body = game:HttpGet(url)
    end)
    if ok and type(body) == "string" then
        return body
    end
    return nil, tostring(err or body or "HttpGet failed")
end

local function gameHttpPost(url, payload)
    local body, err
    if type(game.HttpPost) == "function" then
        local ok, res = pcall(function()
            return game:HttpPost(url, payload, "application/json")
        end)
        if ok and type(res) == "string" then
            return res
        end
        err = res
    end
    if type(game.HttpPostAsync) == "function" then
        local ok, res = pcall(function()
            if type(Enum) == "table" and Enum.HttpContentType then
                return game:HttpPostAsync(url, payload, Enum.HttpContentType.ApplicationJson)
            end
            return game:HttpPostAsync(url, payload, "application/json")
        end)
        if ok and type(res) == "string" then
            return res
        end
        err = res or err
    end
    return nil, tostring(err or "HttpPost unavailable")
end

-- Returns response body (string), HTTP status, error.
local function rawRequest(method, url, headers, body)
    local reqFn = detectRequestFn()
    if reqFn then
        local options = {
            Url = url,
            Method = method,
            Headers = headers,
        }
        if body ~= nil then
            options.Body = body
        end
        local ok, res = pcall(reqFn, options)
        if ok then
            if type(res) == "string" and res ~= "" then
                return res, 200
            elseif type(res) == "table" then
                local resBody = res.Body
                if resBody == nil then
                    resBody = res.body
                end
                local status = tonumber(res.StatusCode or res.Status or res.StatusCode) or 0
                if type(resBody) == "table" then
                    return resBody, status ~= 0 and status or 200
                elseif type(resBody) == "string" and resBody ~= "" then
                    return resBody, status ~= 0 and status or 200
                elseif res.Success == false or (status ~= 0 and status >= 400) then
                    return nil, status, tostring(res.StatusMessage or res.Error or "request failed")
                end
            end
        end
    end
    local fallbackUrl = withTokenQuery(url, method)
    if method == "GET" then
        local text, err = gameHttpGet(fallbackUrl)
        if text then
            return text, 200
        end
        return nil, 0, err
    elseif method == "POST" then
        local text, err = gameHttpPost(fallbackUrl, body or "{}")
        if text then
            return text, 200
        end
        return nil, 0, err
    end
    return nil, 0, Locale.t("net_no_connection")
end

-- Performs an API call. Returns data, errorMessage, status.
function M.request(method, path, body, query)
    if not Util.startsWith(path, "/") then
        path = "/" .. path
    end
    local url = baseUrl .. path
    local queryString = Util.buildQuery(query)
    if queryString ~= "" then
        url = url .. "?" .. queryString
    end
    local headers = {
        ["Accept"] = "application/json",
        ["Content-Type"] = "application/json",
    }
    if token then
        headers["X-Dermo-Token"] = token
    end
    local payload = nil
    if body ~= nil then
        local ok, encoded = pcall(JSON.encode, body)
        if not ok then
            return nil, Locale.t("net_encode_error") .. ": " .. tostring(encoded), 0
        end
        payload = encoded
    end
    local raw, status, reqErr = rawRequest(method, url, headers, payload)
    if raw == nil then
        return nil, Locale.errorText(reqErr or Locale.t("net_no_connection")), status or 0
    end
    local data
    if type(raw) == "table" then
        data = raw
    else
        local ok, decoded = pcall(JSON.decode, raw)
        if not ok or type(decoded) ~= "table" then
            return nil, Locale.t("net_bad_response"), status or 200
        end
        data = decoded
    end
    if status and (status < 200 or status >= 300) then
        return nil, Locale.errorText(data.error or ("HTTP " .. tostring(status))), status, data
    end
    if data.ok == false then
        return nil, Locale.errorText(data.error or Locale.t("net_server_error")), status or 200, data
    end
    return data, nil, status or 200
end

function M.get(path, query)
    return M.request("GET", path, nil, query)
end

function M.post(path, body)
    return M.request("POST", path, body or {})
end

-- Typed API helpers -----------------------------------------------------------
function M.join(info)
    return M.post("/api/join", info)
end

function M.leave()
    return M.post("/api/leave", {})
end

function M.bootstrap()
    return M.get("/api/bootstrap")
end

function M.poll(since, placeId, jobId, tz)
    return M.get("/api/poll", {
        since = since or 0,
        placeId = placeId or 0,
        jobId = jobId or "",
        tz = tz or 0,
    })
end

function M.history(channel, limit, before)
    return M.get("/api/history", { channel = channel, limit = limit or 50, before = before })
end

function M.sendMessage(channel, text, replyTo)
    local body = { channel = channel, text = text }
    if replyTo then
        body.replyTo = replyTo
    end
    return M.post("/api/messages", body)
end

function M.editMessage(messageId, text)
    return M.post("/api/messages/edit", { messageId = messageId, text = text })
end

function M.deleteMessage(messageId)
    return M.post("/api/messages/delete", { messageId = messageId })
end

function M.react(messageId, emoji)
    return M.post("/api/messages/react", { messageId = messageId, emoji = emoji })
end

function M.getMessage(messageId)
    return M.get("/api/message", { messageId = messageId })
end

function M.searchMessages(channel, query, limit)
    return M.get("/api/search", { channel = channel, q = query, limit = limit or 30 })
end

function M.sendTyping(channel)
    return M.post("/api/typing", { channel = channel })
end

function M.markPingsRead(channel)
    if channel then
        return M.post("/api/pings/read", { channel = channel })
    end
    return M.post("/api/pings/read", {})
end

function M.addFriendByName(name)
    return M.post("/api/friends/add", { name = name })
end

function M.addFriendById(userId)
    return M.post("/api/friends/add", { userId = userId })
end

function M.removeFriend(userId)
    return M.post("/api/friends/remove", { userId = userId })
end

function M.createGroup(name, memberIds)
    return M.post("/api/groups/create", { name = name, memberIds = memberIds or {} })
end

function M.updateGroup(groupId, name, memberIds)
    return M.post("/api/groups/update", { groupId = groupId, name = name, memberIds = memberIds or {} })
end

function M.leaveGroup(groupId)
    return M.post("/api/groups/leave", { groupId = groupId })
end

function M.profile(userId)
    return M.get("/api/profile", { userId = userId })
end

function M.gameInfo(placeId)
    return M.get("/api/gameinfo", { placeId = placeId })
end

-- Autoexec --------------------------------------------------------------------
local function autoexecStub(chatUrl, serverUrl, loaderUrl)
    return table.concat({
        "-- Dermo Chat autoexec file (generated by chat.lua).",
        "-- Starts automatically with the executor; safe to re-run.",
        "local CHAT_URL = " .. string.format("%q", chatUrl),
        "local LOADER_URL = " .. string.format("%q", loaderUrl or LOADER_URL),
        "local SERVER_URL = " .. string.format("%q", serverUrl),
        "local function getEnv()",
        "    if type(getgenv) == \"function\" then",
        "        local ok, value = pcall(getgenv)",
        "        if ok and type(value) == \"table\" then return value end",
        "    end",
        "    return _G",
        "end",
        "local env = getEnv()",
        "env.DermoChatUrl = CHAT_URL",
        "env.DermoLoaderUrl = LOADER_URL",
        "env.DermoServerUrl = SERVER_URL",
        "local function sleep(seconds)",
        "    if type(task) == \"table\" and type(task.wait) == \"function\" then",
        "        pcall(task.wait, seconds)",
        "    elseif type(wait) == \"function\" then",
        "        pcall(wait, seconds)",
        "    end",
        "end",
        "local function fetchOnce(url)",
        "    local req = (type(request) == \"function\" and request)",
        "        or (type(http_request) == \"function\" and http_request)",
        "        or (type(syn) == \"table\" and syn.request)",
        "        or (type(http) == \"table\" and http.request)",
        "        or (type(fluxus) == \"table\" and fluxus.request)",
        "    if req then",
        "        local ok, res = pcall(req, { Url = url, Method = \"GET\", Headers = { [\"Cache-Control\"] = \"no-cache\" } })",
        "        if ok and type(res) == \"table\" then",
        "            local body = res.Body or res.body",
        "            local status = tonumber(res.StatusCode or res.Status or 200) or 200",
        "            if type(body) == \"string\" and body ~= \"\" and status >= 200 and status < 300 then return body end",
        "        end",
        "    end",
        "    local ok, body = pcall(function()",
        "        if type(game.HttpGetAsync) == \"function\" then return game:HttpGetAsync(url, true) end",
        "        return game:HttpGet(url, true)",
        "    end)",
        "    if ok and type(body) == \"string\" and body ~= \"\" then return body end",
        "    ok, body = pcall(function() return game:HttpGet(url) end)",
        "    if ok and type(body) == \"string\" and body ~= \"\" then return body end",
        "    return nil",
        "end",
        "local function fetchText(url)",
        "    for attempt = 1, 3 do",
        "        local body = fetchOnce(url)",
        "        if body then return body end",
        "        if attempt < 3 then sleep(0.8 * attempt) end",
        "    end",
        "    return nil",
        "end",
        "-- Wait briefly until the game is loaded so HttpGet works reliably.",
        "if type(game) == \"table\" and type(game.IsLoaded) == \"function\" then",
        "    for _ = 1, 20 do",
        "        local ok, loaded = pcall(game.IsLoaded, game)",
        "        if not ok or loaded ~= false then break end",
        "        sleep(0.25)",
        "    end",
        "end",
        "local source = fetchText(CHAT_URL)",
        "if source then",
        "    local chunk, err = loadstring(source, \"DermoChat\")",
        "    if not chunk then",
        "        warn(\"[Dermo] autoexec compile error: \" .. tostring(err))",
        "        source = nil",
        "    elseif pcall(chunk) then",
        "        return",
        "    end",
        "end",
        "-- Fallback: load through the GitHub loader (it also sets URLs and tries mirrors).",
        "local loader = fetchOnce(LOADER_URL)",
        "if loader then",
        "    local chunk, err = loadstring(loader, \"DermoLoader\")",
        "    if chunk then",
        "        local ok, runErr = pcall(chunk)",
        "        if ok then return end",
        "        warn(\"[Dermo] autoexec loader error: \" .. tostring(runErr))",
        "    else",
        "        warn(\"[Dermo] autoexec loader compile error: \" .. tostring(err))",
        "    end",
        "end",
        "warn(\"[Dermo] autoexec: cannot download chat.lua from \" .. tostring(CHAT_URL))",
        "",
    }, "\n")
end

local function autoexecDirs()
    local dirs = {}
    local seen = {}
    local function add(dir)
        if type(dir) == "string" and dir ~= "" then
            dir = dir:gsub("[/\\]+$", "")
            if dir ~= "" and not seen[dir] then
                seen[dir] = true
                dirs[#dirs + 1] = dir
            end
        end
    end
    add(Util.env.DermoAutoexecDir)
    add(Util.env.AutoexecDir)
    add(Util.env.autoexecDir)
    local ws = Util.getWorkspaceDir()
    if ws then
        add(ws .. "/autoexec")
        add(ws .. "/Autoexec")
        local parent = ws:match("^(.*)[/\\][^/\\]+$")
        if parent and ws:lower():match("[/\\]workspace$") then
            add(parent .. "/autoexec")
            add(parent .. "/Autoexec")
        end
    end
    add("autoexec")
    add("Autoexec")
    return dirs
end

function M.autoexecDirs()
    return autoexecDirs()
end

function M.installAutoexec(serverUrl)
    if type(writefile) ~= "function" then
        return nil, Locale.t("autoexec_no_fs")
    end
    local stub = autoexecStub(M.chatUrl(), serverUrl or baseUrl, M.loaderUrl())
    local lastErr = Locale.t("autoexec_write_failed")
    for _, dir in ipairs(autoexecDirs()) do
        local path = dir .. "/DermoChat.lua"
        local ok, err = Util.fileWrite(path, stub)
        if ok then
            local back = Util.fileRead(path)
            if back == nil or back == stub then
                return path
            end
            lastErr = Locale.t("autoexec_verify_failed")
        else
            lastErr = err or lastErr
        end
    end
    return nil, lastErr
end

function M.removeAutoexec(configPath)
    if type(delfile) ~= "function" then
        return false, Locale.t("autoexec_no_delfs")
    end
    local paths = {}
    if type(configPath) == "string" and configPath ~= "" then
        paths[#paths + 1] = configPath
    end
    for _, dir in ipairs(autoexecDirs()) do
        local path = dir .. "/DermoChat.lua"
        local duplicate = false
        for _, existing in ipairs(paths) do
            if existing == path then
                duplicate = true
                break
            end
        end
        if not duplicate then
            paths[#paths + 1] = path
        end
    end
    local removedAny = false
    for _, path in ipairs(paths) do
        if Util.fileExists(path) then
            local ok, err = Util.fileDelete(path)
            if not ok then
                return false, tostring(err or ("failed to delete " .. path))
            end
            removedAny = true
        end
    end
    return true, removedAny and "removed" or "notfound"
end

return M
