-- Dermo Chat loader for Roblox executors.
-- По умолчанию используется опубликованный CloudPub-туннель к server.py (порт 9876).
-- Адрес можно переопределить до запуска: getgenv().DermoServerUrl = "https://..."
local LOADER_URL = "https://raw.githubusercontent.com/wentik-dx/RobloxPlacesScripts/main/DermoChat/loader.lua"
local CHAT_URL = "https://raw.githubusercontent.com/wentik-dx/RobloxPlacesScripts/main/DermoChat/chat.lua"
local SERVER_URL = "https://critically-cultured-skater.cloudpub.ru"

local function getenv()
    return (type(getgenv) == "function" and getgenv()) or _G
end

local env = getenv()
env.DermoLoaderUrl = LOADER_URL
env.DermoChatUrl = CHAT_URL
if env.DermoServerUrl == nil then
    env.DermoServerUrl = SERVER_URL
end
env.DermoLoaderServer = SERVER_URL

local function getRequestFn()
    if type(syn) == "table" and type(syn.request) == "function" then return syn.request end
    if type(http) == "table" and type(http.request) == "function" then return http.request end
    if type(http_request) == "function" then return http_request end
    if type(fluxus) == "table" and type(fluxus.request) == "function" then return fluxus.request end
    if type(request) == "function" then return request end
    return nil
end

local function fetchText(url)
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
            if body and status >= 200 and status < 300 then
                return body
            end
        end
    end
    local ok, body = pcall(function()
        if type(game.HttpGetAsync) == "function" then
            return game:HttpGetAsync(url, true)
        end
        return game:HttpGet(url, true)
    end)
    if ok and type(body) == "string" and #body > 0 then
        return body
    end
    return nil, tostring(body)
end

print("[Dermo] Загрузка chat.lua...")
local source, fetchErr = fetchText(CHAT_URL)
if not source then
    warn("[Dermo] Не удалось загрузить chat.lua: " .. tostring(fetchErr))
    return
end

local chunk, compileErr = loadstring(source, "DermoChat")
if not chunk then
    warn("[Dermo] Ошибка компиляции chat.lua: " .. tostring(compileErr))
    return
end
local ok, runErr = pcall(chunk)
if not ok then
    warn("[Dermo] Ошибка запуска Dermo Chat: " .. tostring(runErr))
end
