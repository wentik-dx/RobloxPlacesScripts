-- Pure Lua unit tests for Dermo core modules (no Roblox required).
local root = arg[1] or "."
package.path = root .. "/src/?.lua;" .. package.path

local JSON = require("json")
local Markdown = require("markdown")
local Util = require("util")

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

print("test_core: " .. passed .. " checks passed")
