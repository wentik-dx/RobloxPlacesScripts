-- Dermo Chat: markdown -> Roblox RichText conversion.
local M = {}

local COLOR_LINK = "#70A8FF"
local COLOR_MENTION = "#9CC4FF"
local COLOR_JOIN = "#C4A7FF"
local COLOR_TIME = "#7CE7FF"

local function escapeRich(text)
    return (text:gsub("[&<>\"]", {
        ["&"] = "&amp;",
        ["<"] = "&lt;",
        [">"] = "&gt;",
        ['"'] = "&quot;",
    }))
end

M.escapeRich = escapeRich

local function formatMarkers(text)
    text = text:gsub("%*%*(.-)%*%*", "<b>%1</b>")
    text = text:gsub("__(.-)__", "<u>%1</u>")
    text = text:gsub("~(.-)~", "<s>%1</s>")
    text = text:gsub("%*(.-)%*", "<i>%1</i>")
    return text
end

local function highlightMentions(text)
    return (text:gsub("@([%w_]+)", function(name)
        local low = name:lower()
        if low == "join" then
            return '<font color="' .. COLOR_JOIN .. '"><b>@' .. name .. "</b></font>"
        elseif low == "mytime" then
            return '<font color="' .. COLOR_TIME .. '"><b>@' .. name .. "</b></font>"
        end
        return '<font color="' .. COLOR_MENTION .. '"><b>@' .. name .. "</b></font>"
    end))
end

local function hasBoundaryToken(text, lowerNeedle)
    local low = text:lower()
    local init = 1
    while true do
        local s, e = low:find(lowerNeedle, init, true)
        if not s then
            return false
        end
        local after = low:sub(e + 1, e + 1)
        local before = s > 1 and low:sub(s - 1, s - 1) or ""
        local leftOk = before == "" or not before:match("[%w_]")
        if leftOk and (after == "" or not after:match("[%w_]")) then
            return true
        end
        init = e + 1
    end
end

function M.hasToken(text, token)
    if type(text) ~= "string" then
        return false
    end
    return hasBoundaryToken(text, "@" .. tostring(token):lower())
end

function M.hasMention(text, username)
    if type(text) ~= "string" or type(username) ~= "string" then
        return false
    end
    local name = username:gsub("^@", ""):lower()
    if name == "" then
        return false
    end
    return hasBoundaryToken(text, "@" .. name)
end

function M.stripRich(text)
    if type(text) ~= "string" then
        return ""
    end
    local plain = text:gsub("<[^>]+>", "")
    plain = plain:gsub("&lt;", "<"):gsub("&gt;", ">"):gsub("&quot;", '"'):gsub("&amp;", "&")
    return plain
end

-- Parses markdown and returns:
--   rich       - Roblox RichText string
--   links      - array of { text = visible label, url = https?://... }
--   hasJoin    - message references @join
--   hasMytime  - message references @mytime
function M.parse(text)
    text = tostring(text or "")
    text = text:gsub("\r\n", "\n"):gsub("\r", "\n")
    -- Control bytes are reserved for internal placeholders.
    text = text:gsub("[%z\1-\8\11\12\14-\31\127]", "")

    local tokens = {}
    local links = {}

    local withLinks = text:gsub("%[([^%[%]]+)%]%((https?://[^%s%)]+)%)", function(label, url)
        local formattedLabel = formatMarkers(escapeRich(label))
        tokens[#tokens + 1] = '<font color="' .. COLOR_LINK .. '"><u>' .. formattedLabel .. "</u></font>"
        local plainLabel = label:gsub("%*%*", ""):gsub("__", ""):gsub("~", ""):gsub("%*", "")
        links[#links + 1] = { text = plainLabel, url = url }
        return "\1L" .. tostring(#tokens) .. "\2"
    end)

    local rich = escapeRich(withLinks)
    rich = formatMarkers(rich)
    rich = highlightMentions(rich)
    rich = rich:gsub("\1L(%d+)\2", function(index)
        return tokens[tonumber(index)] or ""
    end)

    return {
        rich = rich,
        links = links,
        hasJoin = M.hasToken(text, "join"),
        hasMytime = M.hasToken(text, "mytime"),
    }
end

return M
