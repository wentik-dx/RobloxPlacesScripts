-- Dermo Chat: colors, fonts and small GUI construction helpers.
local Util = require("util")

local Theme = {}

Theme.C = {
    bg = Color3.fromRGB(20, 21, 26),
    sidebar = Color3.fromRGB(25, 27, 33),
    panel = Color3.fromRGB(30, 32, 39),
    panel2 = Color3.fromRGB(39, 42, 52),
    input = Color3.fromRGB(23, 25, 31),
    hover = Color3.fromRGB(47, 51, 63),
    border = Color3.fromRGB(52, 56, 68),
    text = Color3.fromRGB(238, 240, 246),
    muted = Color3.fromRGB(148, 155, 170),
    faint = Color3.fromRGB(100, 106, 120),
    accent = Color3.fromRGB(88, 126, 255),
    accent2 = Color3.fromRGB(126, 92, 255),
    accentDim = Color3.fromRGB(52, 63, 110),
    green = Color3.fromRGB(74, 222, 128),
    cyan = Color3.fromRGB(124, 231, 255),
    orange = Color3.fromRGB(255, 156, 56),
    orangeBg = Color3.fromRGB(92, 58, 28),
    orangeBgHover = Color3.fromRGB(108, 68, 32),
    red = Color3.fromRGB(239, 68, 68),
    redDim = Color3.fromRGB(88, 35, 39),
    link = Color3.fromRGB(112, 168, 255),
    white = Color3.fromRGB(255, 255, 255),
}

Theme.F = {
    regular = Enum.Font.Gotham,
    semibold = Enum.Font.GothamSemibold,
    bold = Enum.Font.GothamBold,
    black = Enum.Font.GothamBlack,
}

local function merge(defaults, overrides)
    local out = {}
    for k, v in pairs(defaults) do
        out[k] = v
    end
    if overrides then
        for k, v in pairs(overrides) do
            out[k] = v
        end
    end
    return out
end

Theme.merge = merge

function Theme.create(className, props, parent)
    local inst = Instance.new(className)
    if props then
        for k, v in pairs(props) do
            inst[k] = v
        end
    end
    if parent then
        inst.Parent = parent
    end
    return inst
end

function Theme.corner(inst, radius)
    local c = Instance.new("UICorner")
    c.CornerRadius = UDim.new(0, radius or 8)
    c.Parent = inst
    return c
end

function Theme.stroke(inst, color, thickness, transparency)
    local s = Instance.new("UIStroke")
    s.Color = color or Theme.C.border
    s.Thickness = thickness or 1
    s.Transparency = transparency or 0
    s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
    s.Parent = inst
    return s
end

function Theme.pad(inst, top, right, bottom, left)
    if right == nil then
        right = top
    end
    if bottom == nil then
        bottom = top
    end
    if left == nil then
        left = right
    end
    local p = Instance.new("UIPadding")
    p.PaddingTop = UDim.new(0, top)
    p.PaddingRight = UDim.new(0, right)
    p.PaddingBottom = UDim.new(0, bottom)
    p.PaddingLeft = UDim.new(0, left)
    p.Parent = inst
    return p
end

function Theme.label(parent, text, props)
    local defaults = {
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        Text = text or "",
        Font = Theme.F.regular,
        TextColor3 = Theme.C.text,
        TextSize = 14,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextYAlignment = Enum.TextYAlignment.Center,
        RichText = false,
        TextWrapped = false,
        TextTruncate = Enum.TextTruncate.None,
        ClipsDescendants = false,
    }
    return Theme.create("TextLabel", merge(defaults, props), parent)
end

function Theme.button(parent, text, props, radius)
    local defaults = {
        BackgroundColor3 = Theme.C.panel2,
        BackgroundTransparency = 0,
        BorderSizePixel = 0,
        AutoButtonColor = false,
        Text = text or "",
        Font = Theme.F.semibold,
        TextColor3 = Theme.C.text,
        TextSize = 14,
        TextWrapped = false,
        TextTruncate = Enum.TextTruncate.None,
        TextXAlignment = Enum.TextXAlignment.Center,
        TextYAlignment = Enum.TextYAlignment.Center,
        ClipsDescendants = true,
        Active = true,
    }
    local btn = Theme.create("TextButton", merge(defaults, props), parent)
    if radius ~= false then
        Theme.corner(btn, radius or 8)
    end
    return btn
end

function Theme.textbox(parent, placeholder, props)
    local defaults = {
        BackgroundColor3 = Theme.C.input,
        BackgroundTransparency = 0,
        BorderSizePixel = 0,
        ClearTextOnFocus = false,
        Font = Theme.F.regular,
        Text = "",
        PlaceholderText = placeholder or "",
        PlaceholderColor3 = Theme.C.muted,
        TextColor3 = Theme.C.text,
        TextSize = 14,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextYAlignment = Enum.TextYAlignment.Center,
        ClipsDescendants = true,
        MultiLine = false,
        TextEditable = true,
        Active = true,
    }
    local box = Theme.create("TextBox", merge(defaults, props), parent)
    Theme.corner(box, 8)
    Theme.pad(box, 0, 10, 0, 10)
    return box
end

function Theme.rounded(parent, props, radius)
    local frame = Theme.create("Frame", merge({
        BackgroundColor3 = Theme.C.panel2,
        BorderSizePixel = 0,
    }, props), parent)
    if radius ~= false then
        Theme.corner(frame, radius or 8)
    end
    return frame
end

function Theme.divider(parent, props)
    return Theme.create("Frame", merge({
        BackgroundColor3 = Theme.C.border,
        BorderSizePixel = 0,
        Size = UDim2.new(1, 0, 0, 1),
    }, props), parent)
end

function Theme.hover(button, normalColor, hoverColor)
    button.BackgroundColor3 = normalColor
    button.MouseEnter:Connect(function()
        button.BackgroundColor3 = hoverColor
    end)
    button.MouseLeave:Connect(function()
        button.BackgroundColor3 = normalColor
    end)
end

function Theme.clear(container)
    for _, child in ipairs(container:GetChildren()) do
        child:Destroy()
    end
end

function Theme.badge(parent, props)
    local frame = Theme.create("Frame", merge({
        BackgroundColor3 = Theme.C.red,
        BorderSizePixel = 0,
        Size = UDim2.new(0, 18, 0, 18),
        AnchorPoint = Vector2.new(1, 0.5),
        Visible = false,
        ZIndex = 5,
    }, props), parent)
    Theme.corner(frame, 9)
    local label = Theme.label(frame, "", {
        Size = UDim2.new(1, 0, 1, 0),
        Font = Theme.F.bold,
        TextSize = 11,
        TextColor3 = Theme.C.white,
        TextXAlignment = Enum.TextXAlignment.Center,
        ZIndex = 6,
    })
    return { frame = frame, label = label }
end

function Theme.setBadge(badge, count, color, dotOnly)
    if not badge then
        return
    end
    count = tonumber(count) or 0
    if count <= 0 then
        badge.frame.Visible = false
        return
    end
    badge.frame.BackgroundColor3 = color or Theme.C.red
    if dotOnly then
        badge.frame.Size = UDim2.new(0, 10, 0, 10)
        badge.label.Visible = false
    else
        local text = count > 99 and "99+" or tostring(count)
        local width = math.max(18, 9 + #text * 7)
        badge.frame.Size = UDim2.new(0, width, 0, 18)
        badge.label.Visible = true
        badge.label.Text = text
    end
    badge.frame.Visible = true
end

function Theme.toggle(parent, value, onChange)
    local state = value == true
    local track = Theme.button(parent, "", {
        Size = UDim2.new(0, 40, 0, 22),
        BackgroundColor3 = state and Theme.C.accent or Theme.C.border,
    }, 11)
    local knob = Theme.create("Frame", {
        AnchorPoint = Vector2.new(0, 0.5),
        Size = UDim2.new(0, 16, 0, 16),
        BackgroundColor3 = Theme.C.white,
        BorderSizePixel = 0,
        ZIndex = 3,
    }, track)
    Theme.corner(knob, 8)

    local toggle = { frame = track }
    local function render()
        track.BackgroundColor3 = state and Theme.C.accent or Theme.C.border
        if state then
            knob.Position = UDim2.new(1, -20, 0.5, 0)
        else
            knob.Position = UDim2.new(0, 4, 0.5, 0)
        end
    end

    track.MouseButton1Click:Connect(function()
        state = not state
        render()
        if onChange then
            onChange(state)
        end
    end)

    function toggle:set(v)
        state = v == true
        render()
    end

    function toggle:get()
        return state
    end

    render()
    return toggle
end

-- Avatar helpers --------------------------------------------------------------
local thumbCache = {}
local thumbWaiters = {}

function Theme.getThumbnailAsync(userId, callback)
    userId = tonumber(userId)
    if not userId then
        callback(nil)
        return
    end
    local cached = thumbCache[userId]
    if cached ~= nil then
        callback(cached or nil)
        return
    end
    local waiters = thumbWaiters[userId]
    if waiters then
        waiters[#waiters + 1] = callback
        return
    end
    waiters = { callback }
    thumbWaiters[userId] = waiters
    Util.spawn(function()
        local url = nil
        local ok, result = pcall(function()
            return game:GetService("Players"):GetUserThumbnailAsync(
                userId,
                Enum.ThumbnailType.HeadShot,
                Enum.ThumbnailSize.Size100x100
            )
        end)
        if ok and type(result) == "string" and result ~= "" then
            url = result
        end
        thumbCache[userId] = url or false
        local list = thumbWaiters[userId] or {}
        thumbWaiters[userId] = nil
        for _, cb in ipairs(list) do
            pcall(cb, url)
        end
    end)
end

function Theme.applyAvatarImage(element, fallbackLabel, userId, imageUrl, guard)
    if type(imageUrl) == "string" and imageUrl ~= "" then
        if guard and not guard() then
            return
        end
        element.Image = imageUrl
        if fallbackLabel then
            fallbackLabel.Visible = false
        end
        return
    end
    Theme.getThumbnailAsync(userId, function(url)
        if element.Parent and url and (not guard or guard()) then
            element.Image = url
            if fallbackLabel then
                fallbackLabel.Visible = false
            end
        end
    end)
end

local AVATAR_BG = {
    Color3.fromRGB(72, 91, 180),
    Color3.fromRGB(112, 78, 174),
    Color3.fromRGB(45, 128, 132),
    Color3.fromRGB(156, 88, 62),
    Color3.fromRGB(82, 126, 84),
    Color3.fromRGB(154, 76, 118),
}

function Theme.avatar(parent, user, size, onClick, props)
    user = user or {}
    local userId = tonumber(user.id or user.userId) or 0
    local display = tostring(user.displayName or user.username or "?")
    local initial = display ~= "" and display:sub(1, 1):upper() or "?"
    local className = onClick and "ImageButton" or "ImageLabel"
    local defaults = {
        Size = UDim2.new(0, size, 0, size),
        BackgroundColor3 = AVATAR_BG[(math.abs(userId) % #AVATAR_BG) + 1],
        BackgroundTransparency = 0,
        BorderSizePixel = 0,
        Image = "",
        ClipsDescendants = true,
        Active = onClick ~= nil,
    }
    if onClick then
        defaults.AutoButtonColor = false
    end
    local element = Theme.create(className, merge(defaults, props), parent)
    Theme.corner(element, math.floor(size / 2))
    local fallback = Theme.label(element, initial, {
        Size = UDim2.new(1, 0, 1, 0),
        Font = Theme.F.bold,
        TextSize = math.max(10, math.floor(size * 0.42)),
        TextColor3 = Theme.C.white,
        TextXAlignment = Enum.TextXAlignment.Center,
        Active = false,
    })
    if onClick then
        element.MouseButton1Click:Connect(function()
            onClick(user)
        end)
    end
    Theme.applyAvatarImage(element, fallback, userId, user.avatarUrl)
    return element, fallback
end

return Theme
