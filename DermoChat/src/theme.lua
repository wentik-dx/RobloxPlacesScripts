-- Dermo Chat: colors, fonts, icons and small GUI construction helpers.
local Util = require("util")
local Icons = require("icons")

local Theme = {}

Theme.C = {
    bg = Color3.fromRGB(11, 13, 20),
    bg2 = Color3.fromRGB(15, 17, 27),
    sidebar = Color3.fromRGB(16, 18, 28),
    sidebarHi = Color3.fromRGB(23, 26, 40),
    panel = Color3.fromRGB(22, 24, 36),
    panel2 = Color3.fromRGB(31, 34, 50),
    panelHi = Color3.fromRGB(38, 42, 62),
    input = Color3.fromRGB(15, 17, 27),
    hover = Color3.fromRGB(44, 49, 72),
    border = Color3.fromRGB(46, 51, 74),
    borderHi = Color3.fromRGB(76, 85, 128),
    text = Color3.fromRGB(240, 242, 250),
    muted = Color3.fromRGB(152, 160, 184),
    faint = Color3.fromRGB(96, 104, 132),
    accent = Color3.fromRGB(108, 124, 255),
    accent2 = Color3.fromRGB(176, 92, 255),
    accent3 = Color3.fromRGB(56, 189, 248),
    accentDim = Color3.fromRGB(43, 48, 96),
    accentDim2 = Color3.fromRGB(62, 44, 108),
    green = Color3.fromRGB(52, 211, 153),
    greenDim = Color3.fromRGB(22, 74, 58),
    cyan = Color3.fromRGB(86, 208, 255),
    orange = Color3.fromRGB(255, 156, 56),
    orangeBg = Color3.fromRGB(92, 58, 28),
    orangeBgHover = Color3.fromRGB(108, 68, 32),
    red = Color3.fromRGB(248, 113, 113),
    redDim = Color3.fromRGB(88, 34, 44),
    link = Color3.fromRGB(128, 180, 255),
    purple = Color3.fromRGB(196, 167, 255),
    white = Color3.fromRGB(255, 255, 255),
    glass = Color3.fromRGB(255, 255, 255),
}

Theme.F = {
    regular = Enum.Font.Gotham,
    medium = Enum.Font.GothamMedium,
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
            if v ~= nil then
                inst[k] = v
            end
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

function Theme.gradient(inst, c1, c2, rotation)
    if type(ColorSequence) ~= "table" or type(ColorSequence.new) ~= "function" then
        return nil
    end
    local g = Instance.new("UIGradient")
    g.Color = ColorSequence.new(c1, c2)
    g.Rotation = rotation or 90
    g.Parent = inst
    return g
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

function Theme.card(parent, props, radius)
    local frame = Theme.rounded(parent, merge({
        BackgroundColor3 = Theme.C.panel,
    }, props), radius or 14)
    Theme.stroke(frame, Theme.C.border, 1)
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

-- Icons ------------------------------------------------------------------------
-- All icons come from the 48px Lucide Roblox sprite atlas (see icons.lua).
function Theme.icon(parent, name, props, size)
    local opts = props or {}
    local px = tonumber(size or opts.IconSize or 18) or 18
    return Icons.create(parent, name, opts, px)
end

function Theme.applyIcon(imageLabel, name)
    return Icons.apply(imageLabel, name)
end

-- Creates a square transparent-ish icon button with a centered Lucide icon.
function Theme.iconButton(parent, iconName, props, onClick, opts)
    opts = opts or {}
    local defaults = {
        BackgroundColor3 = Theme.C.panel2,
        BackgroundTransparency = 0,
        BorderSizePixel = 0,
        AutoButtonColor = false,
        Text = "",
        Size = UDim2.new(0, 34, 0, 34),
        ZIndex = 5,
    }
    local btn = Theme.create("TextButton", merge(defaults, props or {}), parent)
    Theme.corner(btn, opts.radius or 9)
    local icon = Theme.icon(btn, iconName, {
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.new(0.5, 0, 0.5, 0),
        ImageColor3 = opts.iconColor or Theme.C.text,
        ZIndex = (tonumber(btn.ZIndex) or 1) + 1,
    }, opts.iconSize or 18)
    if opts.hoverColor then
        btn.MouseEnter:Connect(function()
            btn.BackgroundColor3 = opts.hoverColor
        end)
        btn.MouseLeave:Connect(function()
            btn.BackgroundColor3 = props and props.BackgroundColor3 or Theme.C.panel2
        end)
    end
    if onClick then
        btn.MouseButton1Click:Connect(onClick)
    end
    return btn, icon
end

-- Adds an icon inside an existing TextButton without changing its Text.
function Theme.attachIcon(btn, iconName, opts)
    opts = opts or {}
    local size = opts.size or 14
    local offset = opts.offset or 8
    local pos
    if opts.side == "right" then
        pos = UDim2.new(1, -(offset + size / 2), 0.5, 0)
    else
        pos = UDim2.new(0, offset + size / 2, 0.5, 0)
    end
    return Theme.icon(btn, iconName, {
        Name = "Icon",
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = pos,
        ImageColor3 = opts.color or Theme.C.text,
        ZIndex = (tonumber(btn.ZIndex) or 1) + 1,
    }, size)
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
        Size = UDim2.new(0, 42, 0, 24),
        BackgroundColor3 = state and Theme.C.accent or Theme.C.border,
    }, 12)
    local knob = Theme.create("Frame", {
        AnchorPoint = Vector2.new(0, 0.5),
        Size = UDim2.new(0, 18, 0, 18),
        BackgroundColor3 = Theme.C.white,
        BorderSizePixel = 0,
        ZIndex = 3,
    }, track)
    Theme.corner(knob, 9)

    local toggle = { frame = track }
    local function render()
        track.BackgroundColor3 = state and Theme.C.accent or Theme.C.border
        if state then
            knob.Position = UDim2.new(1, -21, 0.5, 0)
        else
            knob.Position = UDim2.new(0, 3, 0.5, 0)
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
    Color3.fromRGB(84, 96, 210),
    Color3.fromRGB(132, 86, 214),
    Color3.fromRGB(44, 150, 158),
    Color3.fromRGB(186, 96, 68),
    Color3.fromRGB(74, 142, 88),
    Color3.fromRGB(178, 80, 132),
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
