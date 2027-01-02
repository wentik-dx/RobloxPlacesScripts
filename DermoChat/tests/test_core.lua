-- Pure Lua unit tests for Dermo core modules (no Roblox required).
local root = arg[1] or "."
package.path = root .. "/src/?.lua;" .. package.path

local JSON = require("json")
local Markdown = require("markdown")
local Util = require("util")
local Locale = require("locale")
local Icons = require("icons")
local Net = require("net")

local passed = 0
local function check(condition, message)
    if not condition then
        error("FAIL: " .. tostring(message), 2)
    end
    passed = passed + 1
end
local function eq(actual, expected, message)
    if actual ~= expected then
        error("FAIL: " .. tostring(message) .. "\n  expected: " .. tostring(expected) .. "\n  actual:   " .. tostring(actual), 2)
    end
    passed = passed + 1
end

-- JSON -------------------------------------------------------------------------
eq(JSON.encode(true), "true", "json boolean")
eq(JSON.encode(nil), "null", "json nil")
eq(JSON.encode(42), "42", "json number")
eq(JSON.encode("a\n\"b\\"), '"a\\n\\"b\\\\"', "json string escaping")
eq(JSON.encode(JSON.array({ 1, 2, 3 })), "[1,2,3]", "json forced array")
eq(JSON.encode({ b = 1, a = 2 }), '{"a":2,"b":1}', "json object sorted keys")

local decoded = JSON.decode('{"ok":true,"n":12.5,"s":"Привет 😀","a":[1,2,3],"nested":{"x":null}}')
check(decoded.ok == true, "decode bool")
eq(decoded.n, 12.5, "decode number")
eq(decoded.s, "Привет 😀", "decode unicode raw")
eq(#decoded.a, 3, "decode array length")
eq(decoded.a[3], 3, "decode array item")
check(decoded.nested.x == nil, "decode null as nil")

eq(JSON.decode('"\\u041f\\u0440\\u0438\\u0432\\u0435\\u0442"'), "Привет", "decode \\u escape")
eq(JSON.decode('"\\ud83d\\ude00"'), "😀", "decode surrogate pair")
eq(JSON.decode('"\\ud83d"'), "?", "decode lone surrogate safely")
check(not pcall(JSON.decode, "{bad}"), "invalid json throws")
check(not pcall(JSON.decode, "[1,2,]"), "trailing comma throws")
check(not pcall(JSON.decode, '{"a":1} trailing'), "trailing data throws")
local cyclic = {}
cyclic.self = cyclic
check(not pcall(JSON.encode, cyclic), "cyclic table throws")
check(not pcall(JSON.encode, 0 / 0), "nan throws")

local function deepEqual(a, b)
    if type(a) ~= type(b) then
        return false
    end
    if type(a) ~= "table" then
        return a == b
    end
    for k, v in pairs(a) do
        if not deepEqual(v, b[k]) then
            return false
        end
    end
    for k in pairs(b) do
        if a[k] == nil then
            return false
        end
    end
    return true
end
local payload = {
    users = { { id = 1, name = "Алиса", tags = JSON.array({ "a", "b" }) }, { id = 2, name = "Bob", tags = JSON.array({}) } },
    empty = JSON.array({}),
    flag = false,
}
local round = JSON.decode(JSON.encode(payload))
eq(round.users[2].name, "Bob", "roundtrip nested array")
eq(round.users[1].name, "Алиса", "roundtrip cyrillic")
eq(round.flag, false, "roundtrip boolean")
eq(JSON.encode(round.empty), "{}", "empty array limitation documented")
check(deepEqual(JSON.decode('[1,"x",{"k":false}]'), { 1, "x", { k = false } }), "mixed array decode")

-- Markdown ---------------------------------------------------------------------
local md = Markdown.parse("**жирный** *италикс* __ундерлайн__ ~зачеркнуто~")
check(md.rich:find("<b>жирный</b>", 1, true), "markdown bold")
check(md.rich:find("<i>италикс</i>", 1, true), "markdown italic")
check(md.rich:find("<u>ундерлайн</u>", 1, true), "markdown underline")
check(md.rich:find("<s>зачеркнуто</s>", 1, true), "markdown strike")

local escaped = Markdown.parse('<script>alert("x")</script> & **ok**')
check(not escaped.rich:find("<script>", 1, true), "markdown escapes tags")
check(escaped.rich:find("&lt;script&gt;", 1, true), "markdown entity escape")
check(escaped.rich:find("&quot;", 1, true), "markdown quote escape")
check(escaped.rich:find("&amp;", 1, true), "markdown ampersand escape")

local link = Markdown.parse("Смотри [**сайт**](https://example.com/a?b=1&c=2) тут")
eq(#link.links, 1, "link count")
eq(link.links[1].text, "сайт", "link visible label")
eq(link.links[1].url, "https://example.com/a?b=1&c=2", "link url")
check(link.rich:find("<u><b>сайт</b></u>", 1, true), "link label markdown")
check(not link.rich:find("example.com/a?b=1", 1, true), "url not in rich text")

local plainLink = Markdown.parse("[text](http://x.me)")
eq(plainLink.links[1].url, "http://x.me", "http link")
local badLink = Markdown.parse("[text](javascript:alert(1))")
eq(#badLink.links, 0, "javascript link ignored")

local mentions = Markdown.parse("@join и @mytime, привет @Alice_2!")
check(mentions.hasJoin, "join token")
check(mentions.hasMytime, "mytime token")
check(mentions.rich:find("@join</b></font>", 1, true), "join highlighted")
check(mentions.rich:find("@mytime</b></font>", 1, true), "mytime highlighted")
check(mentions.rich:find("@Alice_2</b></font>", 1, true), "mention highlighted")
check(Markdown.hasMention("hi @alice_2", "Alice_2"), "mention case-insensitive")
check(not Markdown.hasMention("hi @alice_22", "Alice_2"), "mention boundary suffix")
check(not Markdown.hasMention("hi @malice_2", "Alice_2"), "mention boundary prefix")
check(not Markdown.hasMention("email a@alice_2.com", "Alice_2"), "mention boundary dot")
check(Markdown.hasToken("@join", "join"), "hasToken exact")
check(Markdown.hasToken("go @join!", "join"), "join token boundary")
check(not Markdown.hasToken("@joiner", "join"), "join token not prefix")
eq(Markdown.stripRich('<font color="#fff"><b>Привет</b></font> &amp; пока'), "Привет & пока", "strip rich")
eq(Markdown.parse("").rich, "", "empty markdown")

-- Util -------------------------------------------------------------------------
eq(Util.trim("  hi \n"), "hi", "trim")
check(Util.startsWith("dm:1:2", "dm:"), "startsWith")
check(Util.endsWith("test.lua", ".lua"), "endsWith")
eq(Util.clamp(5, 1, 3), 3, "clamp high")
eq(Util.clamp(-1, 1, 3), 1, "clamp low")
eq(Util.urlEncode("a b&c=привет"), "a%20b%26c%3D%D0%BF%D1%80%D0%B8%D0%B2%D0%B5%D1%82", "urlEncode")
eq(Util.buildQuery({ b = 2, a = "x y" }), "a=x%20y&b=2", "buildQuery sorted")
eq(Util.formatOffset(180), "UTC+03:00", "formatOffset positive")
eq(Util.formatOffset(-330), "UTC-05:30", "formatOffset negative")
eq(Util.formatDateISO("2024-03-07T12:00:00Z"), "07.03.2024", "formatDateISO")
eq(Util.formatDateISO("bad"), "bad", "formatDateISO passthrough")
eq(Util.formatDateISO(nil), "", "formatDateISO nil")
check(Util.formatTzClock(0):match("^%d%d:%d%d$") ~= nil, "formatTzClock")
check(Util.formatTime(0):match("^%d%d:%d%d$") ~= nil, "formatTime")

Util.env.DermoMemoryConfig = nil
local cfg = Util.loadConfig()
eq(cfg.serverUrl, "https://critically-cultured-skater.cloudpub.ru", "default server")
check(cfg.replaceOriginal == true, "default replaceOriginal")
local saved, mode = Util.saveConfig({ serverUrl = "http://10.0.0.5:9876/", replaceOriginal = false, autoexec = true })
check(saved, "save config works without fs")
eq(mode, "memory", "save config memory mode")
local loaded = Util.loadConfig()
eq(loaded.serverUrl, "http://10.0.0.5:9876", "config strips trailing slash")
check(loaded.replaceOriginal == false, "config persists replaceOriginal")
check(loaded.autoexec == true, "config persists autoexec")
Util.env.DermoMemoryConfig = nil
Util.env.DermoForceServerUrl = nil

-- Locale -----------------------------------------------------------------------
eq(Locale.get(), "en", "locale default is English")
eq(Locale.t("nav_global"), "Global", "English translation")
eq(Locale.t("nav_settings"), "Settings", "English settings label")
check(Locale.t("online_in_dermo", { n = 5 }):find("5", 1, true) ~= nil, "locale interpolation")
eq(Locale.t("missing_key_xyz"), "missing_key_xyz", "missing key falls back to key")
check(Locale.has("card_language") and Locale.has("reply") and Locale.has("delete_message"), "locale has v26.2 keys")
check(not Locale.has("definitely_missing_key"), "locale has() detects missing key")
eq(Locale.next(), "ru", "locale toggles to Russian")
eq(Locale.get(), "ru", "locale get Russian")
eq(Locale.t("nav_global"), "Глобальный", "Russian translation")
check(Locale.t("typing_many", { name = "Bob", n = 2 }):find("Bob", 1, true) ~= nil, "Russian interpolation")
eq(Locale.set("de"), "en", "unsupported language falls back to English")
eq(Locale.errorText("Сообщение не найдено"), "Message not found", "errorText translates server error to English")
Locale.set("ru")
eq(Locale.errorText("Сообщение не найдено"), "Сообщение не найдено", "errorText keeps Russian in Russian mode")
Locale.set("en")
eq(Locale.errorText("В группе может быть не больше 10 друзей"), "A group can have at most 10 friends", "dynamic group error translated")
eq(Locale.errorText("Неизвестная ошибка"), "Неизвестная ошибка", "unknown error passthrough")
Locale.set("en")

-- Icons ------------------------------------------------------------------------
check(type(Icons.assets) == "table", "icon atlas exists")
local iconCount = 0
for _ in pairs(Icons.assets) do
    iconCount = iconCount + 1
end
check(iconCount >= 90, "lucide atlas has 90+ icons")
check(Icons.has("message-square") and Icons.has("send") and Icons.has("settings"), "core icons registered")
check(Icons.url("message-square"):match("^rbxassetid://%d+$") ~= nil, "icon url is rbxassetid://")
local asset = Icons.get("send")
check(asset.id ~= nil and asset.w == 48 and asset.h == 48, "icon sprite rect is 48px")
eq(Icons.get("no-such-icon").id, Icons.get("circle").id, "unknown icon falls back to circle")
Icons.register("unit-test-icon", { id = 12345, x = 0, y = 0, w = 48, h = 48 })
check(Icons.has("unit-test-icon") and Icons.url("unit-test-icon") == "rbxassetid://12345", "icon register works")
Icons.assets["unit-test-icon"] = nil

-- Config language --------------------------------------------------------------
Util.env.DermoMemoryConfig = nil
local defaultCfg = Util.defaultConfig()
eq(defaultCfg.language, "en", "default config language is English")
local enSaved = Util.saveConfig({ language = "ru" })
check(enSaved, "save config with language")
eq(Util.loadConfig().language, "ru", "config persists language ru")
local badLang = Util.saveConfig({ language = "fr" })
check(badLang, "save config with unsupported language")
eq(Util.loadConfig().language, "en", "config normalizes unsupported language to en")
Util.env.DermoMemoryConfig = nil

-- Net autoexec helpers ----------------------------------------------------------
Util.env.DermoAutoexecDir = "/unit/autoexec/"
local dirs = Net.autoexecDirs()
eq(dirs[1], "/unit/autoexec", "autoexec dir override normalized")
local _, missingFsErr = Net.installAutoexec("http://127.0.0.1:1")
check(type(missingFsErr) == "string" and #missingFsErr > 0, "installAutoexec reports missing filesystem")
Util.env.DermoAutoexecDir = nil

-- Theme (with Roblox globals stubbed for pure Lua) -----------------------------
local okTheme = pcall(function()
    Color3 = { fromRGB = function(r, g, b) return { R = r / 255, G = g / 255, B = b / 255 } end }
    Enum = {
        Font = { Gotham = 1, GothamMedium = 2, GothamSemibold = 3, GothamBold = 4, GothamBlack = 5 },
        ApplyStrokeMode = { Border = 1 },
        TextXAlignment = { Left = 1, Center = 2, Right = 3 },
        TextYAlignment = { Top = 1, Center = 2, Bottom = 3 },
        TextTruncate = { None = 1, AtEnd = 2 },
        AutomaticSize = { None = 1, X = 2, Y = 3, XY = 4 },
        ScrollingDirection = { X = 1, Y = 2, XY = 3 },
        FillDirection = { Horizontal = 1, Vertical = 2 },
        SortOrder = { LayoutOrder = 1 },
        ScaleType = { Fit = 1, Crop = 2 },
        HorizontalAlignment = { Left = 1, Center = 2, Right = 3 },
        VerticalAlignment = { Top = 1, Center = 2, Bottom = 3 },
    }
    package.loaded["theme"] = nil
    local Theme = require("theme")
    check(Theme.C.orangeBg ~= nil, "theme orangeBg defined")
    local Color3 = Color3
    local r = math.floor(Theme.C.orangeBg.R * 255 + 0.5)
    local g = math.floor(Theme.C.orangeBg.G * 255 + 0.5)
    local b = math.floor(Theme.C.orangeBg.B * 255 + 0.5)
    eq(string.format("%d,%d,%d", r, g, b), "92,58,28", "ping background color preserved")
    eq(Theme.C.accent.R > 0.4 and Theme.C.accent.B > 0.9, true, "accent color is vivid")
    check(type(Theme.icon) == "function" and type(Theme.iconButton) == "function" and type(Theme.attachIcon) == "function", "theme icon helpers exposed")
    check(type(Theme.gradient) == "function" and type(Theme.badge) == "function" and type(Theme.toggle) == "function", "theme UI helpers exposed")
end)
check(okTheme, "theme module loads with stubbed Roblox globals")
Color3 = nil
Enum = nil

print("test_core: " .. passed .. " checks passed")
