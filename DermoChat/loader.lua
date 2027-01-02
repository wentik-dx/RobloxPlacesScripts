-- Dermo Chat loader for Roblox executors.
-- Uses the published CloudPub tunnel to server.py (port 9876) by default.
-- Server override: getgenv().DermoServerUrl = "https://..."
local LOADER_URL = "https://raw.githubusercontent.com/wentik-dx/RobloxPlacesScripts/main/DermoChat/loader.lua"
local CHAT_URL = "https://raw.githubusercontent.com/wentik-dx/RobloxPlacesScripts/main/DermoChat/chat.lua"
local SERVER_URL = "https://critically-cultured-skater.cloudpub.ru"

local function getenv()
    return (type(getgenv) == "function" and getgenv()) or _G
end

local env = getenv()
env.DermoLoaderUrl = LOADER_URL
if type(env.DermoChatUrl) ~= "string" or env.DermoChatUrl == "" then
    env.DermoChatUrl = CHAT_URL
end
if env.DermoServerUrl == nil then
    env.DermoServerUrl = SERVER_URL
end
env.DermoLoaderServer = SERVER_URL

local function sleep(seconds)
    if type(task) == "table" and type(task.wait) == "function" then
        pcall(task.wait, seconds)
    elseif type(wait) == "function" then
        pcall(wait, seconds)
    end
end

local function getRequestFn()
    if type(syn) == "table" and type(syn.request) == "function" then return syn.request end
    if type(http) == "table" and type(http.request) == "function" then return http.request end
    if type(http_request) == "function" then return http_request end
    if type(fluxus) == "table" and type(fluxus.request) == "function" then return fluxus.request end
    if type(request) == "function" then return request end
    return nil
end

local function fetchOnce(url)
    local req = getRequestFn()
    if req then
        local ok, res = pcall(req, {
            Url = url,
            Method = "GET",
            Headers = { ["Cache-Control"] = "no-cache" },
        })
        if ok and type(res) == "table" then
            local body = res.Body or res.body
            local status = tonumber(res.StatusCode or res.Status or 200) or 200
            if type(body) == "string" and #body > 0 and status >= 200 and status < 300 then
                return body
            end
        end
    end
    local attempts = {
        function()
            if type(game) == "table" and type(game.HttpGetAsync) == "function" then
                return game:HttpGetAsync(url, true)
            end
        end,
        function()
            if type(game) == "table" and type(game.HttpGet) == "function" then
                return game:HttpGet(url, true)
            end
        end,
        function()
            if type(game) == "table" and type(game.HttpGet) == "function" then
                return game:HttpGet(url)
            end
        end,
    }
    local lastErr = "HttpGet unavailable"
    for _, fn in ipairs(attempts) do
        local ok, body = pcall(fn)
        if ok and type(body) == "string" and #body > 0 then
            return body
        end
        if not ok then
            lastErr = tostring(body)
        end
    end
    return nil, lastErr
end

local function fetchText(url)
    local lastErr = "no response"
    for attempt = 1, 3 do
        local body, err = fetchOnce(url)
        if body then
            return body
        end
        lastErr = err or lastErr
        if attempt < 3 then
            sleep(0.8 * attempt)
        end
    end
    return nil, lastErr
end

local function isGameLoaded()
    if type(game) == "table" and type(game.IsLoaded) == "function" then
        local ok, loaded = pcall(game.IsLoaded, game)
        if ok and loaded == false then
            return false
        end
    end
    return true
end

for _ = 1, 20 do
    if isGameLoaded() then
        break
    end
    sleep(0.25)
end

print("[Dermo] Loading chat.lua...")
local source, fetchErr = fetchText(env.DermoChatUrl or CHAT_URL)
if not source then
    warn("[Dermo] Failed to download chat.lua: " .. tostring(fetchErr))
    return
end

local chunk, compileErr = loadstring(source, "DermoChat")
if not chunk then
    warn("[Dermo] chat.lua compile error: " .. tostring(compileErr))
    return
end
local ok, runErr = pcall(chunk)
if not ok then
    warn("[Dermo] Dermo Chat runtime error: " .. tostring(runErr))
end
