--[[
    DoorsClient v26.1.0 — локальный клиент для твоего DOORS-плейса.
    Установка: StarterPlayer > StarterPlayerScripts > LocalScript "DoorsClient",
    содержимое файла GAME/ClientLua/DoorsClient.local.lua.

    Всё работает локально: без RemoteEvent-эксплойтов и серверных читов.
    Сервер может откатывать позицию/скорость в обычных играх — в своём плейсе работает как надо.

    Управление:
    RightShift — меню | F6 — AutoSafe вкл/выкл | F7 — список команд | F10 — всё выключить
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UIS = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local StarterGui = game:GetService("StarterGui")
local Lighting = game:GetService("Lighting")
local SoundService = game:GetService("SoundService")
local Workspace = workspace

local LP = Players.LocalPlayer
local CAMERA = Workspace.CurrentCamera

local VERSION = "26.1.0"

local C = {}
C.__index = C

local COLORS = {
    Bg = Color3.fromRGB(10, 10, 14),
    Bg2 = Color3.fromRGB(18, 18, 24),
    Bg3 = Color3.fromRGB(28, 28, 36),
    Line = Color3.fromRGB(48, 48, 60),
    Text = Color3.fromRGB(240, 240, 245),
    Muted = Color3.fromRGB(150, 150, 165),
    Accent = Color3.fromRGB(255, 70, 70),
    Accent2 = Color3.fromRGB(255, 170, 60),
    Good = Color3.fromRGB(90, 230, 130),
    Bad = Color3.fromRGB(255, 80, 90),
}

local CATEGORIES = {
    { Id = "Cheats",   Name = "Читы",      Icon = "✦", Color = Color3.fromRGB(255, 80, 90) },
    { Id = "Auto",     Name = "Автоматика", Icon = "⟳", Color = Color3.fromRGB(120, 200, 255) },
    { Id = "Visuals",  Name = "Визуал",    Icon = "◈", Color = Color3.fromRGB(190, 120, 255) },
    { Id = "Entities", Name = "Сущности",  Icon = "☠", Color = Color3.fromRGB(255, 130, 60) },
    { Id = "UI",       Name = "Интерфейс", Icon = "▣", Color = Color3.fromRGB(120, 255, 190) },
    { Id = "Audio",    Name = "Аудио",     Icon = "♫", Color = Color3.fromRGB(255, 210, 90) },
    { Id = "Utility",  Name = "Утилиты",   Icon = "⚙", Color = Color3.fromRGB(170, 170, 190) },
}

local STATE = {
    Modules = {}, Ordered = {}, Enabled = {}, Values = {}, Flags = {},
    Connections = {}, UI = {}, Effects = {}, Objects = {}, HUD = {},
    CommandMap = {}, Logs = {},
    Category = "All", Search = "", Selected = nil,
    MenuOpen = true, Mini = false, Loading = true,
    Progress = 0, Stage = 1, FPS = 0, Frames = 0, Acc = 0, Time = 0,
    Accent = COLORS.Accent, Theme = "dark",
    Walkspeed = 16, BaseWalk = 16, AutoSafe = false,
    Safe = { Active = false, Saved = nil, Spot = nil, Platform = nil, Mode = "auto", Distance = 120 },
    PlayerParts = {},
}

-- ======================= УТИЛИТЫ =======================
local function clearTable(t)
    for k in pairs(t) do t[k] = nil end
end

local function safe(fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok then warn("[DoorsClient] " .. tostring(err)) end
    return ok
end

local function split(str, sep)
    local out = {}
    sep = sep or " "
    local start = 1
    while true do
        local s, e = string.find(str, sep, start, true)
        if not s then table.insert(out, string.sub(str, start)) break end
        table.insert(out, string.sub(str, start, s - 1))
        start = e + 1
    end
    return out
end

local function trim(s) return string.gsub(s, "^%s*(.-)%s*$", "%1") end
local function lower(s) return string.lower(tostring(s)) end
local function fmt(n) return string.format("%.1f", n or 0) end
local function isMatch(name, words)
    name = lower(name)
    for _, w in ipairs(words) do if string.find(name, w, 1, true) then return true end end
    return false
end

local function log(text)
    table.insert(STATE.Logs, 1, os.date("[%H:%M:%S] ") .. tostring(text))
    if #STATE.Logs > 60 then table.remove(STATE.Logs) end
    if STATE.UI.Log and STATE.UI.Log.Visible then C:RefreshLog() end
end

local function notify(text, color)
    safe(function()
        StarterGui:SetCore("SendNotification", {
            Title = "DoorsClient " .. VERSION, Text = tostring(text), Duration = 2,
        })
    end)
    log(text)
    if color and STATE.UI.Toast then
        local t = STATE.UI.Toast
        t.Text = tostring(text)
        t.BackgroundColor3 = color
        t.Visible = true
        t.BackgroundTransparency = 0
        if t._tw then t._tw:Cancel() end
        t._tw = TweenService:Create(t, TweenInfo.new(2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
            { BackgroundTransparency = 1 })
        t._tw:Play()
    end
end

local function corner(obj, r)
    local c = Instance.new("UICorner")
    c.CornerRadius = UDim.new(0, r or 8)
    c.Parent = obj
    return c
end

local function stroke(obj, color, trans, thick)
    local s = Instance.new("UIStroke")
    s.Color = color or STATE.Accent
    s.Transparency = trans or 0.6
    s.Thickness = thick or 1
    s.Parent = obj
    return s
end

local function ui(parent, class, props)
    local o = Instance.new(class)
    for k, v in pairs(props or {}) do o[k] = v end
    o.Parent = parent
    return o
end

local function label(parent, text, size, color, props)
    local p = { Text = text, TextSize = size or 13, TextColor3 = color or COLORS.Text,
        Font = Enum.Font.Gotham, BackgroundTransparency = 1,
        TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Center,
        RichText = true }
    if props then for k, v in pairs(props) do p[k] = v end end
    return ui(parent, "TextLabel", p)
end

local function button(parent, text, size, props)
    local p = { Text = text, TextSize = size or 13, Font = Enum.Font.Gotham,
        TextColor3 = COLORS.Text, BackgroundColor3 = COLORS.Bg3, BorderSizePixel = 0 }
    if props then for k, v in pairs(props) do p[k] = v end end
    local b = ui(parent, "TextButton", p)
    corner(b, 6)
    return b
end

local function trackConn(key, conn)
    if STATE.Connections[key] then pcall(function() STATE.Connections[key]:Disconnect() end) end
    STATE.Connections[key] = conn
end

local function getChar()
    local ch = LP.Character
    return ch
end

local function getHRP()
    local ch = getChar()
    return ch and ch:FindFirstChild("HumanoidRootPart")
end

local function getHum()
    local ch = getChar()
    return ch and ch:FindFirstChildOfClass("Humanoid")
end

-- ======================= ЗАГРУЗОЧНЫЙ ЭКРАН =======================
local LOAD_STAGES = {
    "Инициализация ядра...",
    "Загрузка модулей...",
    "Сканирование сущностей...",
    "Сборка интерфейса...",
    "Почти готово...",
}

function C:BuildLoading()
    local pg = LP:WaitForChild("PlayerGui")
    local old = pg:FindFirstChild("DoorsClientLoading")
    if old then old:Destroy() end

    local g = ui(pg, "ScreenGui", { Name = "DoorsClientLoading", IgnoreGuiInset = true,
        ZIndexBehavior = Enum.ZIndexBehavior.Sibling })
    ui(g, "Frame", { Size = UDim2.new(1, 0, 1, 0), BackgroundColor3 = COLORS.Bg, BorderSizePixel = 0 })

    -- сетка в стиле майнкрафт-клиентов
    local grid = ui(g, "Frame", { Size = UDim2.new(1, 0, 1, 0), BackgroundTransparency = 1 })
    for x = 0, 19 do
        for y = 0, 11 do
            local shade = ((x + y) % 2 == 0) and 0.055 or 0.075
            ui(grid, "Frame", {
                Size = UDim2.new(0.05, 0, 1 / 12, 0),
                Position = UDim2.new(x * 0.05, 0, y / 12, 0),
                BackgroundColor3 = Color3.fromRGB(255, 255, 255),
                BackgroundTransparency = 1 - shade, BorderSizePixel = 0,
            })
        end
    end

    local box = ui(g, "Frame", { Size = UDim2.new(0, 540, 0, 250),
        Position = UDim2.new(0.5, -270, 0.5, -125), BackgroundColor3 = COLORS.Bg2, BorderSizePixel = 0 })
    corner(box, 4); stroke(box, COLORS.Accent, 0.5, 2)

    local title = label(box, "DOORS <font color=\"#ff4646\">CLIENT</font>", 42, COLORS.Text,
        { Size = UDim2.new(1, 0, 0, 60), Position = UDim2.new(0, 0, 0, 26),
          X = Enum.TextXAlignment.Center, Font = Enum.Font.GothamBlack })
    local sub = label(box, "v" .. VERSION .. "  //  local dev build", 13, COLORS.Muted,
        { Size = UDim2.new(1, 0, 0, 24), Position = UDim2.new(0, 0, 0, 90),
          X = Enum.TextXAlignment.Center, Font = Enum.Font.GothamMono })

    local barBg = ui(box, "Frame", { Size = UDim2.new(1, -60, 0, 18),
        Position = UDim2.new(0, 30, 0, 145), BackgroundColor3 = COLORS.Bg3, BorderSizePixel = 0 })
    corner(barBg, 3)
    local bar = ui(barBg, "Frame", { Size = UDim2.new(0, 0, 1, 0),
        BackgroundColor3 = COLORS.Accent, BorderSizePixel = 0 })
    corner(bar, 3)
    local pct = label(box, "0%", 12, COLORS.Text, { Size = UDim2.new(1, -60, 0, 20),
        Position = UDim2.new(0, 30, 0, 168), X = Enum.TextXAlignment.Right, Font = Enum.Font.GothamMono })
    local stage = label(box, LOAD_STAGES[1], 13, COLORS.Muted,
        { Size = UDim2.new(1, -60, 0, 24), Position = UDim2.new(0, 30, 0, 196),
          X = Enum.TextXAlignment.Center, Font = Enum.Font.GothamMono })

    STATE.UI.Loading = g
    STATE.UI.LoadBar = bar
    STATE.UI.LoadPct = pct
    STATE.UI.LoadStage = stage
    STATE.UI.LoadTitle = title

    local pulse = 0
    trackConn("loading_pulse", RunService.Heartbeat:Connect(function(dt)
        pulse = pulse + dt * 4
        title.TextTransparency = 0.06 * math.sin(pulse)
    end))
end

function C:UpdateLoading(dt)
    if not STATE.Loading then return end
    STATE.Progress = math.min(1, STATE.Progress + dt * 0.28)
    local p = STATE.Progress
    if STATE.UI.LoadBar then STATE.UI.LoadBar.Size = UDim2.new(p, 0, 1, 0) end
    if STATE.UI.LoadPct then STATE.UI.LoadPct.Text = math.floor(p * 100) .. "%" end
    local idx = math.min(#LOAD_STAGES, math.floor(p * #LOAD_STAGES) + 1)
    if idx ~= STATE.Stage then
        STATE.Stage = idx
        if STATE.UI.LoadStage then STATE.UI.LoadStage.Text = LOAD_STAGES[idx] end
    end
    if p >= 1 then
        STATE.Loading = false
        local g = STATE.UI.Loading
        safe(function()
            local tw = TweenService:Create(g, TweenInfo.new(0.45, Enum.EasingStyle.Quad), { })
            tw:Play()
            tw.Completed:Wait()
        end)
        if g then g:Destroy() end
        if STATE.Connections.loading_pulse then
            pcall(function() STATE.Connections.loading_pulse:Disconnect() end)
            STATE.Connections.loading_pulse = nil
        end
        C:BuildUI()
        C:BuildModuleButtons()
        notify("DoorsClient " .. VERSION .. " готов. RightShift — меню, F7 — команды.")
    end
end

-- ======================= ОСНОВНОЙ UI =======================
function C:BuildUI()
    local pg = LP:WaitForChild("PlayerGui")
    local old = pg:FindFirstChild("DoorsClientGui")
    if old then old:Destroy() end

    local g = ui(pg, "ScreenGui", { Name = "DoorsClientGui", ResetOnSpawn = false,
        IgnoreGuiInset = true, ZIndexBehavior = Enum.ZIndexBehavior.Sibling })
    STATE.UI.Gui = g

    local main = ui(g, "Frame", { Name = "Main", Size = UDim2.new(0, 980, 0, 600),
        Position = UDim2.new(0.5, -490, 0.5, -300), BackgroundColor3 = COLORS.Bg,
        BorderSizePixel = 0, Visible = STATE.MenuOpen })
    corner(main, 10); stroke(main, STATE.Accent, 0.55, 2)
    STATE.UI.Main = main

    -- верхняя панель
    local top = ui(main, "Frame", { Size = UDim2.new(1, 0, 0, 48),
        BackgroundColor3 = COLORS.Bg2, BorderSizePixel = 0 })
    corner(top, 10)
    label(top, "<b>DOORS</b> <font color=\"#ff4646\">CLIENT</font>  <font color=\"#8b8b99\">v" .. VERSION .. "</font>",
        20, COLORS.Text, { Size = UDim2.new(0, 420, 1, 0), Position = UDim2.new(0, 16, 0, 0),
          Font = Enum.Font.GothamBlack })
    local stat = label(top, "", 12, COLORS.Muted,
        { Size = UDim2.new(1, -520, 1, 0), Position = UDim2.new(0, 430, 0, 0),
          X = Enum.TextXAlignment.Right, Font = Enum.Font.GothamMono })
    STATE.UI.Status = stat

    local miniBtn = button(top, "—", 16, { Size = UDim2.new(0, 32, 0, 30),
        Position = UDim2.new(1, -78, 0, 9) })
    miniBtn.MouseButton1Click:Connect(function() C:ToggleMini() end)
    local closeBtn = button(top, "×", 18, { Size = UDim2.new(0, 32, 0, 30),
        Position = UDim2.new(1, -40, 0, 9), BackgroundColor3 = Color3.fromRGB(70, 30, 34) })
    closeBtn.MouseButton1Click:Connect(function() C:SetMenuOpen(false) end)

    local body = ui(main, "Frame", { Size = UDim2.new(1, -16, 1, -112),
        Position = UDim2.new(0, 8, 0, 56), BackgroundTransparency = 1 })

    -- сайдбар
    local side = ui(body, "Frame", { Size = UDim2.new(0, 186, 1, 0),
        BackgroundColor3 = COLORS.Bg2, BorderSizePixel = 0 })
    corner(side, 8)
    label(side, "КАТЕГОРИИ", 12, COLORS.Muted, { Size = UDim2.new(1, -20, 0, 26),
        Position = UDim2.new(0, 10, 0, 8), Font = Enum.Font.GothamBold })
    local search = ui(side, "TextBox", { Size = UDim2.new(1, -20, 0, 32),
        Position = UDim2.new(0, 10, 0, 38), BackgroundColor3 = COLORS.Bg3,
        TextColor3 = COLORS.Text, PlaceholderColor3 = COLORS.Muted,
        PlaceholderText = "Поиск модуля...", Text = "", Font = Enum.Font.Gotham,
        TextSize = 12, BorderSizePixel = 0, ClearTextOnFocus = false })
    corner(search, 6)
    search:GetPropertyChangedSignal("Text"):Connect(function()
        STATE.Search = lower(search.Text)
        C:BuildModuleButtons()
    end)
    STATE.UI.Search = search

    local nav = ui(side, "Frame", { Size = UDim2.new(1, -12, 1, -92),
        Position = UDim2.new(0, 6, 0, 80), BackgroundTransparency = 1 })
    local navLayout = ui(nav, "UIListLayout", { Padding = UDim.new(0, 4),
        SortOrder = Enum.SortOrder.LayoutOrder })
    STATE.UI.Nav = nav

    -- список модулей
    local listWrap = ui(body, "Frame", { Size = UDim2.new(1, -446, 1, 0),
        Position = UDim2.new(0, 194, 0, 0), BackgroundColor3 = COLORS.Bg2, BorderSizePixel = 0 })
    corner(listWrap, 8)
    local list = ui(listWrap, "ScrollingFrame", { Size = UDim2.new(1, -8, 1, -8),
        Position = UDim2.new(0, 4, 0, 4), BackgroundTransparency = 1,
        ScrollBarThickness = 5, ScrollBarImageColor3 = STATE.Accent,
        AutomaticCanvasSize = Enum.AutomaticSize.Y, CanvasSize = UDim2.new(0, 0, 0, 0) })
    STATE.UI.List = list

    -- правая панель
    local right = ui(body, "Frame", { Size = UDim2.new(0, 240, 1, 0),
        Position = UDim2.new(1, -240, 0, 0), BackgroundColor3 = COLORS.Bg2, BorderSizePixel = 0 })
    corner(right, 8)
    local infoTitle = label(right, "Информация", 15, COLORS.Text,
        { Size = UDim2.new(1, -20, 0, 30), Position = UDim2.new(0, 10, 0, 8),
          Font = Enum.Font.GothamBold })
    STATE.UI.InfoTitle = infoTitle
    local info = label(right, "Выбери модуль из списка.\n\nКоманды:\nWalkspeed <число>\nAutoSafe <on/off/locker/void>",
        12, COLORS.Muted, { Size = UDim2.new(1, -20, 0, 120), Position = UDim2.new(0, 10, 0, 40),
          TextYAlignment = Enum.TextYAlignment.Top, TextWrapped = true })
    STATE.UI.Info = info
    local cfgFrame = ui(right, "Frame", { Size = UDim2.new(1, -20, 1, -190),
        Position = UDim2.new(0, 10, 0, 168), BackgroundColor3 = COLORS.Bg3, BorderSizePixel = 0 })
    corner(cfgFrame, 6)
    STATE.UI.Config = cfgFrame

    -- командная строка
    local cmdBar = ui(main, "Frame", { Size = UDim2.new(1, -16, 0, 38),
        Position = UDim2.new(0, 8, 1, -46), BackgroundColor3 = COLORS.Bg2, BorderSizePixel = 0 })
    corner(cmdBar, 6)
    local prompt = label(cmdBar, ">", 16, STATE.Accent, { Size = UDim2.new(0, 24, 1, 0),
        Position = UDim2.new(0, 10, 0, 0), Font = Enum.Font.GothamBlack })
    local input = ui(cmdBar, "TextBox", { Size = UDim2.new(1, -130, 1, -6),
        Position = UDim2.new(0, 32, 0, 3), BackgroundTransparency = 1,
        TextColor3 = COLORS.Text, PlaceholderColor3 = COLORS.Muted,
        PlaceholderText = "Команда: Walkspeed 50  |  AutoSafe locker  |  help",
        Font = Enum.Font.GothamMono, TextSize = 12, ClearTextOnFocus = false })
    local send = button(cmdBar, "ENTER", 11, { Size = UDim2.new(0, 82, 0, 28),
        Position = UDim2.new(1, -88, 0, 5), BackgroundColor3 = STATE.Accent })
    local function submit()
        local txt = trim(input.Text)
        if txt == "" then return end
        input.Text = ""
        C:RunCommand(txt)
    end
    send.MouseButton1Click:Connect(submit)
    input.FocusLost:Connect(function(enter) if enter then submit() end end)
    STATE.UI.CmdInput = input

    -- HUD
    local hud = ui(g, "Frame", { Name = "HUD", Size = UDim2.new(0, 300, 0, 86),
        Position = UDim2.new(0, 14, 0, 14), BackgroundColor3 = COLORS.Bg2,
        BackgroundTransparency = 0.25, BorderSizePixel = 0 })
    corner(hud, 6); stroke(hud, STATE.Accent, 0.7, 1)
    local hudText = label(hud, "", 12, COLORS.Text, { Size = UDim2.new(1, -16, 1, -10),
        Position = UDim2.new(0, 8, 0, 5), Font = Enum.Font.GothamMono,
        TextYAlignment = Enum.TextYAlignment.Top, TextWrapped = true })
    STATE.UI.Hud = hud
    STATE.UI.HudText = hudText

    local toast = ui(g, "TextLabel", { Size = UDim2.new(0, 460, 0, 42),
        Position = UDim2.new(0.5, -230, 0, 76), BackgroundColor3 = COLORS.Good,
        BackgroundTransparency = 1, TextColor3 = Color3.fromRGB(10, 10, 10),
        Font = Enum.Font.GothamBold, TextSize = 13, Text = "", Visible = true, BorderSizePixel = 0,
        ZIndex = 20 })
    corner(toast, 6)
    STATE.UI.Toast = toast

    -- перетаскивание
    local dragging, startPos, startInput
    top.InputBegan:Connect(function(inp)
        if inp.UserInputType == Enum.UserInputType.MouseButton1 or inp.UserInputType == Enum.UserInputType.Touch then
            dragging = true
            startInput = inp.Position
            startPos = main.Position
        end
    end)
    top.InputEnded:Connect(function(inp)
        if inp.UserInputType == Enum.UserInputType.MouseButton1 or inp.UserInputType == Enum.UserInputType.Touch then
            dragging = false
        end
    end)
    trackConn("drag", UIS.InputChanged:Connect(function(inp)
        if dragging and (inp.UserInputType == Enum.UserInputType.MouseMovement or inp.UserInputType == Enum.UserInputType.Touch) then
            local d = inp.Position - startInput
            main.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X,
                startPos.Y.Scale, startPos.Y.Offset + d.Y)
        end
    end))

    C:BuildNav()
    C:RefreshStatus()
end

function C:BuildNav()
    local nav = STATE.UI.Nav
    if not nav then return end
    nav:ClearAllChildren()
    local function navBtn(id, name, icon, color)
        local b = button(nav, icon .. "  " .. name, 13,
            { Size = UDim2.new(1, 0, 0, 36), BackgroundColor3 = (STATE.Category == id) and COLORS.Bg3 or COLORS.Bg,
              TextColor3 = (STATE.Category == id) and color or COLORS.Muted,
              X = Enum.TextXAlignment.Left })
        local pad = ui(b, "UIPadding", { PaddingLeft = UDim.new(0, 12) })
        b.MouseButton1Click:Connect(function()
            STATE.Category = id
            C:BuildNav()
            C:BuildModuleButtons()
        end)
    end
    navBtn("All", "Все модули", "▤", COLORS.Text)
    for _, cat in ipairs(CATEGORIES) do navBtn(cat.Id, cat.Name, cat.Icon, cat.Color) end
end

function C:ToggleMini()
    STATE.Mini = not STATE.Mini
    if STATE.UI.Main then
        local size = STATE.Mini and UDim2.new(0, 980, 0, 48) or UDim2.new(0, 980, 0, 600)
        TweenService:Create(STATE.UI.Main, TweenInfo.new(0.22), { Size = size }):Play()
    end
end

function C:SetMenuOpen(open)
    STATE.MenuOpen = open
    if STATE.UI.Main then STATE.UI.Main.Visible = open end
end

function C:RefreshStatus()
    if not STATE.UI.Status then return end
    local on = 0
    for _, v in pairs(STATE.Enabled) do if v then on = on + 1 end end
    STATE.UI.Status.Text = "FPS " .. math.floor(STATE.FPS) .. "   МОДУЛЕЙ " .. on .. "/" .. #STATE.Ordered ..
        "   SPEED " .. fmt(STATE.Walkspeed) .. "   SAFE " .. (STATE.Safe.Active and "ON" or "OFF")
    if STATE.UI.HudText then
        local hrp = getHRP()
        local threat = C:FindThreat(9999)
        local dist = "-"
        if hrp and threat then dist = math.floor((hrp.Position - threat.Position).Magnitude) .. "s" end
        STATE.UI.HudText.Text =
            "<b>DOORS CLIENT</b> <font color=\"#ff4646\">v" .. VERSION .. "</font>\n" ..
            "SPEED " .. fmt(STATE.Walkspeed) .. "   FPS " .. math.floor(STATE.FPS) .. "\n" ..
            "SAFE " .. (STATE.Safe.Active and "<font color=\"#5aff82\">ACTIVE</font>" or "off") ..
            "   ENT " .. dist .. "\n" ..
            "MODULES " .. on .. "/" .. #STATE.Ordered .. "   " .. STATE.Theme:upper()
    end
end

-- ======================= СПИСОК МОДУЛЕЙ =======================
function C:RefreshModuleButton(id)
    local def = STATE.Modules[id]
    local btn = def and def._button
    if not btn then return end
    local on = STATE.Enabled[id] == true
    btn.BackgroundColor3 = on and Color3.fromRGB(42, 70, 52) or COLORS.Bg
    local s = btn:FindFirstChildOfClass("UIStroke")
    if not s then s = stroke(btn, COLORS.Line, 0.8, 1) end
    s.Color = on and COLORS.Good or COLORS.Line
    s.Transparency = on and 0.35 or 0.8
    local dot = btn:FindFirstChild("Dot")
    if dot then dot.BackgroundColor3 = on and COLORS.Good or COLORS.Line end
    local txt = btn:FindFirstChild("Label")
    if txt then txt.Text = (on and "● " or "○ ") .. def.Name end
end

function C:BuildModuleButtons()
    local list = STATE.UI.List
    if not list then return end
    list:ClearAllChildren()
    ui(list, "UIListLayout", { Padding = UDim.new(0, 3), SortOrder = Enum.SortOrder.LayoutOrder })
    ui(list, "UIPadding", { PaddingLeft = UDim.new(0, 5), PaddingRight = UDim.new(0, 5),
        PaddingTop = UDim.new(0, 5), PaddingBottom = UDim.new(0, 5) })

    local order = 0
    for _, id in ipairs(STATE.Ordered) do
        local def = STATE.Modules[id]
        if (STATE.Category == "All" or def.Category == STATE.Category) and
           (STATE.Search == "" or string.find(lower(def.Name .. " " .. id .. " " .. def.Description), STATE.Search, 1, true)) then
            order = order + 1
            local b = button(list, "", 12, { Size = UDim2.new(1, 0, 0, 34),
                BackgroundColor3 = COLORS.Bg, LayoutOrder = order, X = Enum.TextXAlignment.Left })
            local dot = ui(b, "Frame", { Name = "Dot", Size = UDim2.new(0, 8, 0, 8),
                Position = UDim2.new(0, 10, 0.5, -4), BackgroundColor3 = COLORS.Line, BorderSizePixel = 0 })
            corner(dot, 4)
            local lbl = label(b, "", 12, COLORS.Text, { Name = "Label",
                Size = UDim2.new(1, -70, 1, 0), Position = UDim2.new(0, 26, 0, 0) })
            local cmd = label(b, def.Command and ("/" .. def.Command) or "", 10, COLORS.Muted,
                { Size = UDim2.new(0, 66, 1, 0), Position = UDim2.new(1, -70, 0, 0),
                  X = Enum.TextXAlignment.Right, Font = Enum.Font.GothamMono })
            b.MouseButton1Click:Connect(function()
                def:Toggle()
                C:SelectModule(id)
            end)
            b.MouseButton2Click:Connect(function() C:SelectModule(id) end)
            def._button = b
            C:RefreshModuleButton(id)
        end
    end
    C:RefreshStatus()
end

function C:SelectModule(id)
    local def = STATE.Modules[id]
    if not def then return end
    STATE.Selected = id
    if STATE.UI.InfoTitle then
        STATE.UI.InfoTitle.Text = def.Name .. "  <font color=\"#8b8b99\">[" .. def.Category .. "]</font>"
    end
    if STATE.UI.Info then
        STATE.UI.Info.Text = def.Description .. "\n\nКоманда: " .. (def.Command or "—") ..
            "\nСостояние: " .. (def.Enabled and "<font color=\"#5aff82\">ВКЛ</font>" or "ВЫКЛ")
    end
    C:BuildConfig(def)
end

function C:BuildConfig(def)
    local f = STATE.UI.Config
    if not f then return end
    f:ClearAllChildren()
    local y = 8
    local function hint(text)
        label(f, text, 11, COLORS.Muted, { Size = UDim2.new(1, -16, 0, 18),
            Position = UDim2.new(0, 8, 0, y), TextWrapped = true })
        y = y + 24
    end

    if def.arg then
        hint(def.argLabel or "Значение:")
        local box = ui(f, "TextBox", { Size = UDim2.new(1, -16, 0, 30),
            Position = UDim2.new(0, 8, 0, y), BackgroundColor3 = COLORS.Bg,
            TextColor3 = COLORS.Text, Text = tostring(STATE.Values[def.Id] or def.arg),
            Font = Enum.Font.GothamMono, TextSize = 12, BorderSizePixel = 0 })
        corner(box, 4)
        y = y + 38
        local set = button(f, "ПРИМЕНИТЬ", 11, { Size = UDim2.new(1, -16, 0, 28),
            Position = UDim2.new(0, 8, 0, y), BackgroundColor3 = STATE.Accent })
        y = y + 34
        set.MouseButton1Click:Connect(function()
            local v = trim(box.Text)
            if def.argType == "number" then
                local n = tonumber(v)
                if not n then hint("Нужен номер") return end
                STATE.Values[def.Id] = n
            else
                STATE.Values[def.Id] = v
            end
            if not def.Enabled then def:Toggle(true) end
            C:RefreshStatus()
            notify(def.Name .. " = " .. tostring(STATE.Values[def.Id]))
        end)
    end

    if def.options then
        hint(def.optionLabel or "Режим:")
        for _, opt in ipairs(def.options) do
            local b = button(f, opt, 11, { Size = UDim2.new(1, -16, 0, 26),
                Position = UDim2.new(0, 8, 0, y),
                BackgroundColor3 = (STATE.Values[def.Id] == opt) and STATE.Accent or COLORS.Bg })
            y = y + 30
            b.MouseButton1Click:Connect(function()
                STATE.Values[def.Id] = opt
                if not def.Enabled then def:Toggle(true) end
                C:BuildConfig(def)
                notify(def.Name .. ": " .. opt)
            end)
        end
    end

    local t = button(f, def.Enabled and "ВЫКЛЮЧИТЬ" or "ВКЛЮЧИТЬ", 12,
        { Size = UDim2.new(1, -16, 0, 32), Position = UDim2.new(0, 8, 0, y),
          BackgroundColor3 = def.Enabled and COLORS.Bg3 or STATE.Accent })
    t.MouseButton1Click:Connect(function()
        def:Toggle()
        C:SelectModule(id)
    end)
end

function C:RefreshLog()
    local l = STATE.UI.Log
    if not l then return end
    l.Text = table.concat(STATE.Logs, "\n")
end

-- ======================= СИСТЕМА МОДУЛЕЙ =======================
function C:RegisterModule(def)
    def.Category = def.Category or "Utility"
    def.Enabled = false
    def._button = nil

    function def:Toggle(on)
        if on == nil then on = not self.Enabled end
        if on == self.Enabled then return end
        self.Enabled = on
        STATE.Enabled[self.Id] = on
        if self.Group and on then
            for _, other in ipairs(STATE.Ordered) do
                local od = STATE.Modules[other]
                if od ~= self and od.Group == self.Group and od.Enabled then od:Toggle(false) end
            end
        end
        if on then
            if self.OnEnable then safe(self.OnEnable, self) end
        else
            local obj = STATE.Objects[self.Id]
            if obj then
                if typeof and typeof(obj) == "Instance" then
                    pcall(function() obj:Destroy() end)
                elseif type(obj) == "table" then
                    for _, x in ipairs(obj) do pcall(function() x:Destroy() end) end
                end
                STATE.Objects[self.Id] = nil
            end
            if self.OnDisable then safe(self.OnDisable, self) end
            if self.Id == "autosafe" then C:UnhidePlayer() end
        end
        if self.Action then STATE.Flags[self.Action] = on end
        if self.Kind == "flag" then STATE.Flags[self.Id] = on end
        C:RefreshModuleButton(self.Id)
        C:RefreshStatus()
        if self.Id == STATE.Selected then C:SelectModule(self.Id) end
    end

    STATE.Modules[def.Id] = def
    table.insert(STATE.Ordered, def.Id)
    if def.Command then
        STATE.CommandMap[lower(def.Command)] = def.Id
        for _, a in ipairs(def.Aliases or {}) do STATE.CommandMap[lower(a)] = def.Id end
    end
    if def.Value ~= nil then STATE.Values[def.Id] = def.Value end
    return def
end

local function m(id, name, cat, desc, opts)
    opts = opts or {}
    return C:RegisterModule({
        Id = id, Name = name, Category = cat, Description = desc,
        Command = opts.cmd, Aliases = opts.aliases, Value = opts.value,
        Arg = opts.arg, ArgType = opts.argType, ArgLabel = opts.argLabel,
        Options = opts.options, OptionLabel = opts.optionLabel,
        Kind = opts.kind, Action = opts.action, Group = opts.group,
        Params = opts.params, OnEnable = opts.on, OnDisable = opts.off,
    })
end

local THREAT_WORDS = { "seek", "rush", "ambush", "screech", "flicker", "figure", "bob", "ghost",
    "monster", "entity", "enemy", "hunter", "stalker", "demon", "hazard", "fnaf", "jumpscare" }
local LOCKER_WORDS = { "locker", "closet", "wardrobe", "hide", "hiding", "cupboard", "shell", "safe", "cabinet" }

-- ======================= ФАБРИКИ ДЛЯ МОДУЛЕЙ =======================
local function enableFX(self)
    local p = self.Params or {}
    local e = Lighting:FindFirstChild("DC_" .. self.Id)
    if not e then
        e = Instance.new(p.class or "BloomEffect")
        e.Name = "DC_" .. self.Id
        e.Parent = Lighting
    end
    for k, v in pairs(p.props or {}) do
        pcall(function() e[k] = v end)
    end
    STATE.Effects[self.Id] = e
end

local function disableFX(self)
    local e = Lighting:FindFirstChild("DC_" .. self.Id)
    if e then e:Destroy() end
    STATE.Effects[self.Id] = nil
end

local function enableTint(self)
    local p = self.Params or {}
    local pg = LP:WaitForChild("PlayerGui")
    local g = pg:FindFirstChild("DoorsClientTint")
    if not g then
        g = Instance.new("ScreenGui")
        g.Name = "DoorsClientTint"
        g.IgnoreGuiInset = true
        g.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
        g.Parent = pg
    end
    local f = Instance.new("Frame")
    f.Name = "DC_" .. self.Id
    f.Size = UDim2.new(1, 0, 1, 0)
    f.BackgroundColor3 = p.color or Color3.new(0, 0, 0)
    f.BackgroundTransparency = p.trans or 0.85
    f.BorderSizePixel = 0
    f.Parent = g
end

local function disableTint(self)
    local pg = LP:FindFirstChildOfClass("PlayerGui")
    local g = pg and pg:FindFirstChild("DoorsClientTint")
    local f = g and g:FindFirstChild("DC_" .. self.Id)
    if f then f:Destroy() end
end

local function enableFov(self)
    if CAMERA then CAMERA.FieldOfView = tonumber(self.Params and self.Params.fov or 70) end
end

local function disableFov(self)
    if CAMERA then CAMERA.FieldOfView = 70 end
end

local function enableTrail(self)
    local hrp = getHRP()
    if not hrp then return end
    local col = self.Params and self.Params.color or COLORS.Accent
    local a0 = Instance.new("Attachment")
    a0.Name = "DC_A0_" .. self.Id
    a0.Position = Vector3.new(-0.6, 0, 0)
    a0.Parent = hrp
    local a1 = Instance.new("Attachment")
    a1.Name = "DC_A1_" .. self.Id
    a1.Position = Vector3.new(0.6, 0, 0)
    a1.Parent = hrp
    local t = Instance.new("Trail")
    t.Name = "DC_" .. self.Id
    t.Attachment0 = a0
    t.Attachment1 = a1
    t.Color = ColorSequence.new(col)
    t.LightEmission = 0.55
    t.Transparency = NumberSequence.new(0.35)
    t.Lifetime = 1.4
    t.Parent = hrp
    STATE.Objects[self.Id] = { a0, a1, t }
end

local function disableTrail(self)
    local o = STATE.Objects[self.Id]
    if o then
        for _, x in ipairs(o) do pcall(function() x:Destroy() end) end
        STATE.Objects[self.Id] = nil
    end
end

local function findByWord(word)
    for _, o in ipairs(Workspace:GetDescendants()) do
        if o:IsA("BasePart") and word and string.find(lower(o.Name), lower(word), 1, true) then
            return o.Parent or o
        end
    end
    return nil
end

local function enableHL(self)
    local p = self.Params or {}
    local target = nil
    if p.word then target = findByWord(p.word) end
    if not target then target = (p.target == "entities") and C:FindThreat(9999) or getChar() end
    if not target then return end
    if target:IsA("BasePart") then target = target.Parent end
    local col = p.color or COLORS.Accent
    local h = Instance.new("Highlight")
    h.Name = "DC_" .. self.Id
    h.FillColor = col
    h.OutlineColor = col
    h.FillTransparency = 0.7
    h.Adornee = target
    h.Parent = target
    STATE.Objects[self.Id] = h
end

local function disableHL(self)
    local h = STATE.Objects[self.Id]
    if h then h:Destroy(); STATE.Objects[self.Id] = nil end
end

local function enableParticle(self)
    local hrp = getHRP()
    if not hrp then return end
    local p = self.Params or {}
    local a = Instance.new("Attachment")
    a.Name = "DC_A_" .. self.Id
    a.Parent = hrp
    local e = Instance.new("ParticleEmitter")
    e.Name = "DC_" .. self.Id
    e.Parent = a
    e.Rate = p.rate or 12
    e.Lifetime = NumberRange.new(p.life or 0.8, (p.life or 0.8) * 1.6)
    e.Speed = NumberRange.new(p.speed or 3, (p.speed or 3) * 2)
    e.Size = NumberSequence.new(p.size or 0.4)
    e.Color = ColorSequence.new(p.color or COLORS.Accent)
    e.SpreadAngle = Vector2.new(40, 40)
    STATE.Objects[self.Id] = { a, e }
end

local function disableParticle(self)
    local o = STATE.Objects[self.Id]
    if o then
        for _, x in ipairs(o) do pcall(function() x:Destroy() end) end
        STATE.Objects[self.Id] = nil
    end
end

local HUD_STATS = {
    fps = function() return math.floor(STATE.FPS) end,
    speed = function() return fmt(STATE.Walkspeed) end,
    position = function()
        local hrp = getHRP()
        return hrp and (math.floor(hrp.Position.X) .. ", " .. math.floor(hrp.Position.Y) .. ", " .. math.floor(hrp.Position.Z)) or "-"
    end,
    modules = function() return #STATE.Ordered end,
    time = function() return math.floor(STATE.Time) .. "s" end,
    safe = function() return STATE.Safe.Active and "ACTIVE" or "off" end,
    threat = function()
        local t = C:FindThreat(9999)
        local hrp = getHRP()
        if not t then return "-" end
        return t.Name .. " " .. (hrp and math.floor((hrp.Position - t.Position).Magnitude) or 0) .. "s"
    end,
    mode = function()
        for _, id in ipairs(STATE.Ordered) do
            local d = STATE.Modules[id]
            if d and d.Enabled and d.Kind == "flag" then return d.Name end
        end
        return "off"
    end,
    ping = function() return math.floor((1 / math.max(STATE.FPS, 1)) * 1000) .. "ms" end,
    health = function() local h = getHum(); return h and math.floor(h.Health) or "-" end,
    entity_count = function()
        local n = 0
        for _, o in ipairs(Workspace:GetDescendants()) do
            if o:IsA("BasePart") and isMatch(o.Name, THREAT_WORDS) then n = n + 1 end
        end
        return n
    end,
    parts = function() return #Workspace:GetDescendants() end,
    players = function() return #Players:GetPlayers() end,
    lastlog = function() return STATE.Logs[1] or "-" end,
}

local function enableWidget(self)
    local p = self.Params or {}
    local pg = LP:WaitForChild("PlayerGui")
    local g = pg:FindFirstChild("DoorsClientWidgets")
    if not g then
        g = Instance.new("ScreenGui")
        g.Name = "DoorsClientWidgets"
        g.IgnoreGuiInset = true
        g.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
        g.Parent = pg
    end
    local l = label(g, "", 12, p.color or COLORS.Text, {
        Size = UDim2.new(0, 300, 0, 20),
        Position = UDim2.new(0, 14, 0, 108 + (p.row or 0) * 20),
        Font = Enum.Font.GothamMono,
    })
    STATE.Objects[self.Id] = l
end

local function disableWidget(self)
    local l = STATE.Objects[self.Id]
    if l then l:Destroy(); STATE.Objects[self.Id] = nil end
end

function C:UpdateWidgets()
    for _, id in ipairs(STATE.Ordered) do
        local d = STATE.Modules[id]
        if d and d.Enabled and d.Kind == "hud" then
            local l = STATE.Objects[id]
            local p = d.Params or {}
            local fn = HUD_STATS[p.stat]
            if l and fn then l.Text = (p.prefix or "") .. tostring(fn()) end
        end
    end
end

local function enableJump(self)
    local h = getHum()
    local power = tonumber(STATE.Values[self.Id] or (self.Params and self.Params.power) or 50)
    if h then h.JumpPower = power end
end

local function disableJump()
    local h = getHum()
    if h then h.JumpPower = 50 end
end

local function applyConfig(self)
    local p = self.Params or {}
    if p.theme then STATE.Theme = p.theme end
    if p.volume ~= nil then pcall(function() SoundService.MasterVolume = p.volume end) end
    if p.scale and STATE.UI.Main then
        STATE.UI.Main.Size = UDim2.new(0, 980 * p.scale, 0, 600 * p.scale)
    end
    if p.trans and STATE.UI.Main then STATE.UI.Main.BackgroundTransparency = p.trans end
    if p.accent then
        STATE.Accent = p.accent
        if STATE.UI.Main then stroke(STATE.UI.Main, STATE.Accent, 0.5, 2) end
    end
end

local function resetConfig(self)
    local p = self.Params or {}
    if p.scale and STATE.UI.Main then STATE.UI.Main.Size = UDim2.new(0, 980, 0, 600) end
    if p.trans and STATE.UI.Main then STATE.UI.Main.BackgroundTransparency = 0 end
end

m("walkspeed", "Walkspeed", "Cheats", "Скорость персонажа. Команда: Walkspeed <число>.", {cmd="walkspeed", aliases={"ws", "speed", "setws"}, value=16, arg=true, argType="number", argLabel="Скорость:", kind="speed", action="walkspeed"})
m("autosafe", "AutoSafe", "Cheats", "Прячется в шкаф или за картой, когда рядом монстр. Команда: AutoSafe <on/off/locker/void>.", {cmd="autosafe", aliases={"safe", "hide"}, value="auto", options={"auto", "locker", "void", "off"}, optionLabel="Режим укрытия:", kind="safe", action="autosafe"})
m("jump_power", "Jump Power", "Cheats", "Сила прыжка.", {cmd="jump", value=50, arg=true, argType="number", argLabel="Сила прыжка:", kind="jump", group="jump", params={power=50}, on=enableJump, off=disableJump})
m("fly", "Fly", "Cheats", "Полёт: Space вверх, Ctrl вниз.", {cmd="fly", kind="flag", action="fly"})
m("noclip", "Noclip", "Cheats", "Проход сквозь стены (локально).", {cmd="noclip", kind="flag", action="noclip"})
m("ghost", "Ghost", "Cheats", "Полупрозрачность и noclip.", {kind="flag", action="ghost"})
m("super_jump", "Super Jump", "Cheats", "Прыжок на 200.", {kind="jump", group="jump", params={power=200}, on=enableJump, off=disableJump})
m("infinite_jump", "Infinite Jump", "Cheats", "Прыжок в воздухе.", {kind="flag", action="infinite_jump"})
m("fast_fall", "Fast Fall", "Cheats", "Мгновенное падение вниз.", {kind="flag", action="fast_fall"})
m("no_fall", "No Fall Damage", "Cheats", "Обнуление скорости падения.", {kind="flag", action="no_fall"})
m("anti_knockback", "Anti Knockback", "Cheats", "Защита от отбрасывания.", {kind="flag", action="anti_kb"})
m("auto_heal", "Auto Heal", "Cheats", "Медленное восстановление HP.", {kind="flag", action="heal"})
m("godmode", "Godmode", "Cheats", "HP держится на максимуме.", {kind="flag", action="god"})
m("sprint", "Sprint", "Cheats", "Ускорение при движении.", {kind="flag", action="sprint"})
m("bunny_hop", "Bunny Hop", "Cheats", "Прыжок при движении.", {kind="flag", action="bhop"})
m("phase_walk", "Phase Walk", "Cheats", "Фазовый проход сквозь стены.", {kind="flag", action="noclip"})
m("wall_climb", "Wall Climb", "Cheats", "Движение вверх как полёт.", {kind="flag", action="fly"})
m("dash", "Dash", "Cheats", "Рывок вперёд.", {kind="act", on=function() local h=getHRP(); if h then h.Velocity=h.CFrame.LookVector*140+Vector3.new(0,45,0) end end})
m("teleport_spawn", "Teleport Spawn", "Cheats", "Телепорт на спавн.", {kind="act", on=function() local h=getHRP(); for _,o in ipairs(workspace:GetDescendants()) do if o:IsA('BasePart') and (string.find(string.lower(o.Name),'spawn') or o:IsA('SpawnLocation')) then h.CFrame=o.CFrame+Vector3.new(0,3,0) break end end end})
m("teleport_locker", "Teleport Locker", "Cheats", "Телепорт к ближайшему шкафу.", {kind="act", on=function() local h=getHRP(); local s=C:FindLocker(); if h and s then h.CFrame=s.CFrame+Vector3.new(0,2,0) end end})
m("save_position", "Save Position", "Cheats", "Сохраняет текущую позицию.", {kind="act", on=function() local h=getHRP(); if h then STATE.SavedPos=h.CFrame; notify('Позиция сохранена') end end})
m("load_position", "Load Position", "Cheats", "Возвращает к сохранённой позиции.", {kind="act", on=function() local h=getHRP(); if h and STATE.SavedPos then h.CFrame=STATE.SavedPos end end})
m("air_walk", "Air Walk", "Cheats", "Создаёт платформу под ногами.", {kind="act", on=function() local h=getHRP(); if h then local p=Instance.new('Part'); p.Size=Vector3.new(8,1,8); p.CFrame=h.CFrame-Vector3.new(0,3,0); p.Anchored=true; p.Transparency=0.9; p.Parent=workspace; table.insert(STATE.Objects.airwalk or {}, p) end end})
m("freeze", "Freeze", "Cheats", "Заморозка на месте.", {kind="act", on=function() local h=getHum(); if h then h.WalkSpeed=0 end end})
m("slow_motion", "Slow Motion", "Cheats", "Скорость 4 — замедление.", {value=4, kind="speed", action="slow", group="speed"})
m("speed_x2", "Speed x2", "Cheats", "Скорость 32.", {value=32, kind="speed", group="speed"})
m("speed_x3", "Speed x3", "Cheats", "Скорость 48.", {value=48, kind="speed", group="speed"})
m("speed_x5", "Speed x5", "Cheats", "Скорость 80.", {value=80, kind="speed", group="speed"})
m("super_speed", "Super Speed", "Cheats", "Скорость 150.", {value=150, kind="speed", group="speed"})
m("reverse_speed", "Reverse Speed", "Cheats", "Скорость 25.", {value=25, kind="speed", group="speed"})
m("auto_jump", "Auto Jump", "Auto", "Прыжок при приземлении.", {kind="flag", action="authp"})
m("auto_sprint", "Auto Sprint", "Auto", "Спринт при движении.", {kind="flag", action="sprint"})
m("auto_walk", "Auto Walk", "Auto", "Движение вперёд.", {kind="flag", action="walk"})
m("auto_turn", "Auto Turn", "Auto", "Камера поворачивается к монстру.", {kind="flag", action="turn"})
m("auto_hide", "Auto Hide", "Auto", "Укрытие при приближении монстра.", {kind="flag", action="autohide"})
m("auto_interact", "Auto Interact", "Auto", "Авто-взаимодействие с ProximityPrompt.", {kind="flag", action="interact"})
m("auto_click", "Auto Click", "Auto", "Автоклик мышью.", {kind="flag", action="click"})
m("auto_aim", "Auto Aim", "Auto", "Наводит камеру на монстра.", {kind="flag", action="aim"})
m("auto_escape", "Auto Escape", "Auto", "Убегает от монстра.", {kind="flag", action="avoid"})
m("auto_panic", "Auto Panic", "Auto", "Паническое ускорение рядом с монстром.", {kind="flag", action="panic"})
m("auto_light", "Auto Light", "Auto", "Фонарь на персонаже.", {kind="flag", action="light"})
m("auto_track", "Auto Track", "Auto", "Запоминает имя ближайшего монстра.", {kind="flag", action="track"})
m("auto_afk", "Auto AFK", "Auto", "Лёгкие прыжки, чтобы не выкинуло.", {kind="flag", action="afk"})
m("auto_radar", "Auto Radar", "Auto", "Радар монстров в HUD.", {kind="hud", params={stat="threat", row=0, prefix=""}, on=enableWidget, off=disableWidget})
m("auto_compass", "Auto Compass", "Auto", "Координаты в HUD.", {kind="hud", params={stat="position", row=1, prefix=""}, on=enableWidget, off=disableWidget})
m("auto_notify", "Auto Notify", "Auto", "Уведомления о монстрах.", {kind="flag", action="notify"})
m("auto_ping", "Auto Ping", "Auto", "Пинг-уведомления о появлении.", {kind="flag", action="ping"})
m("auto_freeze_mobs", "Auto Freeze Mob", "Auto", "Заморозка монстров.", {kind="flag", action="freeze_mobs"})
m("auto_slow_mobs", "Auto Slow Mob", "Auto", "Замедление монстров.", {kind="flag", action="slow_mobs"})
m("auto_blind_mobs", "Auto Blind Mob", "Auto", "Монстры становятся невидимыми.", {kind="flag", action="blind_mobs"})
m("auto_lock_doors", "Auto Lock Doors", "Auto", "Закрывает двери локально.", {kind="flag", action="lock_doors"})
m("auto_scan_doors", "Door Scanner", "Auto", "Подсветка дверей.", {kind="hl", group="hl", params={color=Color3.fromRGB(120,200,255), word="door"}, on=enableHL, off=disableHL})
m("auto_open_all", "Open All Doors", "Auto", "Активирует все Prompts дверей.", {kind="act", on=function() for _,o in ipairs(workspace:GetDescendants()) do if o:IsA('ProximityPrompt') and o.Enabled then pcall(function() fireproximityprompt(o) end) end end end})
m("auto_close_all", "Close All Doors", "Auto", "Снимает локальную заморозку дверей.", {kind="act", on=function() for _,o in ipairs(workspace:GetDescendants()) do if o:IsA('BasePart') and string.find(string.lower(o.Name),'door') then o.Anchored=false end end end})
m("auto_revive", "Auto Revive", "Auto", "Восстановление HP.", {kind="flag", action="heal"})
m("auto_respawn", "Auto Respawn", "Auto", "Возвращение на спавн и лечение.", {kind="act", on=function() local h=getHum(); if h then h.Health=h.MaxHealth end; local r=getHRP(); if r then r.CFrame=CFrame.new(0,5,0) end end})
m("auto_route", "Auto Route", "Auto", "Метка пути к шкафу.", {kind="flag", action="route"})
m("auto_clean", "Auto Clean", "Auto", "Удаляет временные объекты клиента.", {kind="act", on=function() for _,o in ipairs(workspace:GetDescendants()) do if string.find(o.Name,'DoorsClient_') then pcall(function() o:Destroy() end) end end end})
m("auto_hide_void", "Safe: Void", "Auto", "AutoSafe в режим «за картой».", {kind="config", params={}, on=function() STATE.Values.autosafe='void'; local d=STATE.Modules.autosafe; if d and not d.Enabled then d:Toggle(true) end end, off=resetConfig})
m("auto_hide_locker", "Safe: Locker", "Auto", "AutoSafe в режим «шкаф».", {kind="config", params={}, on=function() STATE.Values.autosafe='locker'; local d=STATE.Modules.autosafe; if d and not d.Enabled then d:Toggle(true) end end, off=resetConfig})
m("self_glow", "Self Glow", "Visuals", "Подсветка персонажа.", {kind="hl", group="hl", params={color=Color3.fromRGB(255,70,70), target="self"}, on=enableHL, off=disableHL})
m("entity_glow", "Entity Glow", "Visuals", "Подсветка монстров.", {kind="hl", group="hl_entity", params={color=Color3.fromRGB(255,120,60), target="entities"}, on=enableHL, off=disableHL})
m("door_glow", "Door Glow", "Visuals", "Подсветка дверей.", {kind="hl", group="hl_obj", params={color=Color3.fromRGB(120,200,255), word="door"}, on=enableHL, off=disableHL})
m("locker_glow", "Locker Glow", "Visuals", "Подсветка шкафов.", {kind="hl", group="hl_obj", params={color=Color3.fromRGB(90,230,130), word="locker"}, on=enableHL, off=disableHL})
m("trail_red", "Trail Red", "Visuals", "След за персонажем: Trail Red.", {kind="trail", group="trail", params={color=Color3.fromRGB(255,60,60)}, on=enableTrail, off=disableTrail})
m("trail_orange", "Trail Orange", "Visuals", "След за персонажем: Trail Orange.", {kind="trail", group="trail", params={color=Color3.fromRGB(255,150,50)}, on=enableTrail, off=disableTrail})
m("trail_yellow", "Trail Yellow", "Visuals", "След за персонажем: Trail Yellow.", {kind="trail", group="trail", params={color=Color3.fromRGB(255,230,70)}, on=enableTrail, off=disableTrail})
m("trail_green", "Trail Green", "Visuals", "След за персонажем: Trail Green.", {kind="trail", group="trail", params={color=Color3.fromRGB(90,240,120)}, on=enableTrail, off=disableTrail})
m("trail_cyan", "Trail Cyan", "Visuals", "След за персонажем: Trail Cyan.", {kind="trail", group="trail", params={color=Color3.fromRGB(80,230,240)}, on=enableTrail, off=disableTrail})
m("trail_blue", "Trail Blue", "Visuals", "След за персонажем: Trail Blue.", {kind="trail", group="trail", params={color=Color3.fromRGB(80,130,255)}, on=enableTrail, off=disableTrail})
m("trail_purple", "Trail Purple", "Visuals", "След за персонажем: Trail Purple.", {kind="trail", group="trail", params={color=Color3.fromRGB(180,90,255)}, on=enableTrail, off=disableTrail})
m("trail_white", "Trail White", "Visuals", "След за персонажем: Trail White.", {kind="trail", group="trail", params={color=Color3.fromRGB(245,245,255)}, on=enableTrail, off=disableTrail})
m("fov_60", "FOV 60", "Visuals", "Поле зрения 60 градусов.", {kind="fov", group="fov", params={fov=60}, on=enableFov, off=disableFov})
m("fov_65", "FOV 65", "Visuals", "Поле зрения 65 градусов.", {kind="fov", group="fov", params={fov=65}, on=enableFov, off=disableFov})
m("fov_70", "FOV 70", "Visuals", "Поле зрения 70 градусов.", {kind="fov", group="fov", params={fov=70}, on=enableFov, off=disableFov})
m("fov_75", "FOV 75", "Visuals", "Поле зрения 75 градусов.", {kind="fov", group="fov", params={fov=75}, on=enableFov, off=disableFov})
m("fov_80", "FOV 80", "Visuals", "Поле зрения 80 градусов.", {kind="fov", group="fov", params={fov=80}, on=enableFov, off=disableFov})
m("fov_85", "FOV 85", "Visuals", "Поле зрения 85 градусов.", {kind="fov", group="fov", params={fov=85}, on=enableFov, off=disableFov})
m("fov_90", "FOV 90", "Visuals", "Поле зрения 90 градусов.", {kind="fov", group="fov", params={fov=90}, on=enableFov, off=disableFov})
m("fov_100", "FOV 100", "Visuals", "Поле зрения 100 градусов.", {kind="fov", group="fov", params={fov=100}, on=enableFov, off=disableFov})
m("fov_110", "FOV 110", "Visuals", "Поле зрения 110 градусов.", {kind="fov", group="fov", params={fov=110}, on=enableFov, off=disableFov})
m("fov_120", "FOV 120", "Visuals", "Поле зрения 120 градусов.", {kind="fov", group="fov", params={fov=120}, on=enableFov, off=disableFov})
m("vis_bloom", "Bloom", "Visuals", "Мягкое свечение сцены.", {kind="fx", params={class="BloomEffect", props={Intensity=0.45, Threshold=1.1}}, on=enableFX, off=disableFX})
m("vis_colorfx", "Color Correction", "Visuals", "Цветокоррекция для контраста.", {kind="fx", params={class="ColorCorrectionEffect", props={Saturation=0.18, Contrast=0.1}}, on=enableFX, off=disableFX})
m("vis_sunrays", "Sun Rays", "Visuals", "Лучи света.", {kind="fx", params={class="SunRaysEffect", props={Intensity=0.25}}, on=enableFX, off=disableFX})
m("vis_dof", "Depth of Field", "Visuals", "Размытие дальнего плана.", {kind="fx", params={class="DepthOfFieldEffect", props={FarIntensity=0.3, FocusDistance=55}}, on=enableFX, off=disableFX})
m("vis_night", "Night Mode", "Visuals", "Ночная атмосфера.", {kind="fx", params={class="ColorCorrectionEffect", props={Brightness=-0.12, TintColor=Color3.fromRGB(60,80,140)}}, on=enableFX, off=disableFX})
m("vis_warm", "Warm Light", "Visuals", "Тёплый свет.", {kind="fx", params={class="ColorCorrectionEffect", props={TintColor=Color3.fromRGB(255,220,180), Saturation=0.08}}, on=enableFX, off=disableFX})
m("tint_red", "Tint Red", "Visuals", "Цветной фильтр экрана: Tint Red.", {kind="tint", group="tint", params={color=Color3.fromRGB(255,40,40), trans=0.88}, on=enableTint, off=disableTint})
m("tint_purple", "Tint Purple", "Visuals", "Цветной фильтр экрана: Tint Purple.", {kind="tint", group="tint", params={color=Color3.fromRGB(140,60,255), trans=0.88}, on=enableTint, off=disableTint})
m("tint_green", "Tint Green", "Visuals", "Цветной фильтр экрана: Tint Green.", {kind="tint", group="tint", params={color=Color3.fromRGB(50,255,120), trans=0.9}, on=enableTint, off=disableTint})
m("tint_blue", "Tint Blue", "Visuals", "Цветной фильтр экрана: Tint Blue.", {kind="tint", group="tint", params={color=Color3.fromRGB(60,120,255), trans=0.88}, on=enableTint, off=disableTint})
m("tint_amber", "Tint Amber", "Visuals", "Цветной фильтр экрана: Tint Amber.", {kind="tint", group="tint", params={color=Color3.fromRGB(255,180,60), trans=0.9}, on=enableTint, off=disableTint})
m("tint_white", "Tint White", "Visuals", "Цветной фильтр экрана: Tint White.", {kind="tint", group="tint", params={color=Color3.fromRGB(255,255,255), trans=0.9}, on=enableTint, off=disableTint})
m("tint_black", "Tint Black", "Visuals", "Цветной фильтр экрана: Tint Black.", {kind="tint", group="tint", params={color=Color3.fromRGB(0,0,0), trans=0.72}, on=enableTint, off=disableTint})
m("entity_radar", "Entity Radar", "Entities", "Радар сущностей.", {kind="hud", params={stat="threat", row=0, prefix=""}, on=enableWidget, off=disableWidget})
m("entity_esp", "Entity ESP", "Entities", "Хайлайт ближайшего монстра.", {kind="hl", group="hl_entity", params={color=Color3.fromRGB(255,100,60), target="entities"}, on=enableHL, off=disableHL})
m("entity_names", "Entity Names", "Entities", "Имена над монстрами.", {kind="flag", action="names"})
m("entity_health", "Entity Health", "Entities", "Полосы HP монстров.", {kind="flag", action="entity_health"})
m("entity_distance", "Entity Distance", "Entities", "Дистанция до монстра.", {kind="hud", params={stat="threat", row=1, prefix=""}, on=enableWidget, off=disableWidget})
m("entity_alert", "Entity Alert", "Entities", "Тревога при приближении.", {kind="flag", action="alert"})
m("entity_pulse", "Entity Pulse", "Entities", "Пульсация HUD рядом с монстром.", {kind="flag", action="heartbeat"})
m("entity_trail", "Entity Trail", "Entities", "След за монстром.", {kind="flag", action="entity_trail"})
m("entity_freeze", "Entity Freeze", "Entities", "Заморозка монстров.", {kind="flag", action="freeze_mobs"})
m("entity_slow", "Entity Slow", "Entities", "Замедление монстров.", {kind="flag", action="slow_mobs"})
m("entity_invisible", "Entity Invisible", "Entities", "Скрытие монстров.", {kind="flag", action="blind_mobs"})
m("entity_seek", "Highlight Seek", "Entities", "Подсветка Seek.", {kind="hl", group="hl_entity", params={color=Color3.fromRGB(255,70,70), word="seek"}, on=enableHL, off=disableHL})
m("entity_rush", "Highlight Rush", "Entities", "Подсветка Rush.", {kind="hl", group="hl_entity", params={color=Color3.fromRGB(255,180,60), word="rush"}, on=enableHL, off=disableHL})
m("entity_ambush", "Highlight Ambush", "Entities", "Подсветка Ambush.", {kind="hl", group="hl_entity", params={color=Color3.fromRGB(180,80,255), word="ambush"}, on=enableHL, off=disableHL})
m("entity_screech", "Highlight Screech", "Entities", "Подсветка Screech.", {kind="hl", group="hl_entity", params={color=Color3.fromRGB(80,240,200), word="screech"}, on=enableHL, off=disableHL})
m("entity_figure", "Highlight Figure", "Entities", "Подсветка Figure.", {kind="hl", group="hl_entity", params={color=Color3.fromRGB(120,160,255), word="figure"}, on=enableHL, off=disableHL})
m("entity_marker", "Entity Marker", "Entities", "Маркер над монстром.", {kind="flag", action="marker"})
m("entity_path", "Entity Path", "Entities", "Линия к монстру.", {kind="flag", action="path"})
m("entity_count", "Entity Count", "Entities", "Количество сущностей.", {kind="hud", params={stat="entity_count", row=2, prefix=""}, on=enableWidget, off=disableWidget})
m("entity_nearest", "Entity Nearest", "Entities", "Ближайший монстр.", {kind="hud", params={stat="threat", row=3, prefix=""}, on=enableWidget, off=disableWidget})
m("entity_avoid", "Entity Avoid", "Entities", "Уклонение от монстра.", {kind="flag", action="avoid"})
m("entity_panic", "Entity Panic", "Entities", "Ускорение при угрозе.", {kind="flag", action="panic"})
m("entity_lock", "Entity Lock", "Entities", "Закрепление ближайшего монстра.", {kind="flag", action="lock"})
m("entity_blind", "Entity Blind", "Entities", "Ослепление монстров.", {kind="flag", action="blind_mobs"})
m("entity_cam", "Entity Camera", "Entities", "Камера следит за монстром.", {kind="flag", action="turn"})
m("entity_whitelist", "Whitelist", "Entities", "Белый список сущностей.", {value="seek", arg=true, argLabel="Имя:", kind="config", params={}, on=function() STATE.Values.entity_whitelist=STATE.Values.entity_whitelist or 'seek' end, off=resetConfig})
m("entity_blacklist", "Blacklist", "Entities", "Чёрный список сущностей.", {value="", arg=true, argLabel="Имя:", kind="config", params={}, on=function() end, off=resetConfig})
m("entity_alert_radius", "Alert Radius", "Entities", "Радиус тревоги.", {value=120, arg=true, argType="number", argLabel="Радиус:", kind="config", on=applyConfig, off=resetConfig})
m("entity_reset", "Entity Reset", "Entities", "Сброс состояние монстров.", {kind="act", on=function() for _,o in ipairs(workspace:GetDescendants()) do if o:IsA('BasePart') and string.find(string.lower(o.Name),'seek') then o.Anchored=false; o.Transparency=0 end end end})
m("entity_info", "Entity Info", "Entities", "Информация о монстре.", {kind="hud", params={stat="threat", row=4, prefix=""}, on=enableWidget, off=disableWidget})
m("theme_dark", "Theme Dark", "UI", "Тёмная тема.", {kind="config", params={theme="dark", accent=Color3.fromRGB(255,70,70)}, on=applyConfig, off=resetConfig})
m("theme_blood", "Theme Blood", "UI", "Кровавая тема.", {kind="config", params={theme="blood", accent=Color3.fromRGB(200,20,30)}, on=applyConfig, off=resetConfig})
m("theme_neon", "Theme Neon", "UI", "Неоновая тема.", {kind="config", params={theme="neon", accent=Color3.fromRGB(60,255,200)}, on=applyConfig, off=resetConfig})
m("theme_matrix", "Theme Matrix", "UI", "Матричная тема.", {kind="config", params={theme="matrix", accent=Color3.fromRGB(60,255,90)}, on=applyConfig, off=resetConfig})
m("theme_mc", "Theme Minecraft", "UI", "Тема в стиле майнкрафт-клиента.", {kind="config", params={theme="mc", accent=Color3.fromRGB(190,180,130)}, on=applyConfig, off=resetConfig})
m("ui_blur", "UI Blur", "UI", "Размытие фона меню.", {kind="fx", params={class="BlurEffect", props={Size=0}}, on=enableFX, off=disableFX})
m("ui_scanlines", "Scanlines", "UI", "Ретро-линии поверх экрана.", {kind="tint", group="tint", params={color=Color3.fromRGB(200,200,210), trans=0.87}, on=enableTint, off=disableTint})
m("ui_vignette", "Vignette", "UI", "Затемнение экрана.", {kind="tint", group="tint", params={color=Color3.fromRGB(0,0,0), trans=0.55}, on=enableTint, off=disableTint})
m("ui_crosshair", "Crosshair", "UI", "Прицел в центре экрана.", {kind="flag", action="crosshair"})
m("ui_fps", "FPS Counter", "UI", "Счётчик FPS.", {kind="hud", params={stat="fps", row=0, prefix=""}, on=enableWidget, off=disableWidget})
m("ui_speed", "Speed Counter", "UI", "Текущая скорость.", {kind="hud", params={stat="speed", row=1, prefix=""}, on=enableWidget, off=disableWidget})
m("ui_pos", "Position", "UI", "Координаты персонажа.", {kind="hud", params={stat="position", row=2, prefix=""}, on=enableWidget, off=disableWidget})
m("ui_clock", "Uptime", "UI", "Время работы.", {kind="hud", params={stat="time", row=3, prefix=""}, on=enableWidget, off=disableWidget})
m("ui_mods", "Module Counter", "UI", "Количество активных модулей.", {kind="hud", params={stat="modules", row=4, prefix=""}, on=enableWidget, off=disableWidget})
m("ui_minimap", "Minimap", "UI", "Мини-карта монстров.", {kind="flag", action="minimap"})
m("ui_notifications", "Notifications", "UI", "Включить уведомления.", {value=true, kind="config", params={}, on=applyConfig, off=resetConfig})
m("ui_sounds", "UI Sounds", "UI", "Звуковая обратная связь интерфейса.", {kind="flag", action="ui_sounds"})
m("ui_compact", "Compact UI", "UI", "Компактный размер окна.", {kind="config", params={scale=0.8}, on=applyConfig, off=resetConfig})
m("ui_transparent", "Transparent UI", "UI", "Полупрозрачное окно.", {kind="config", params={trans=0.35}, on=applyConfig, off=resetConfig})
m("ui_rainbow", "Rainbow UI", "UI", "Радужная подсветка интерфейса.", {kind="flag", action="rainbow"})
m("ui_glow", "Glow UI", "UI", "Пульсация обводки интерфейса.", {kind="flag", action="ui_glow"})
m("ui_hide_hint", "Hide Hints", "UI", "Скрыть подсказки.", {value=true, kind="config", params={}, on=applyConfig, off=resetConfig})
m("ui_show_keys", "Hotkeys", "UI", "Активный хоткей-модуль.", {kind="hud", params={stat="mode", row=5, prefix=""}, on=enableWidget, off=disableWidget})
m("ui_log", "Event Log", "UI", "Последнее событие.", {kind="hud", params={stat="lastlog", row=6, prefix=""}, on=enableWidget, off=disableWidget})
m("ui_cmdbar", "Command Bar", "UI", "Показать строку команд.", {value=true, kind="config", params={}, on=applyConfig, off=resetConfig})
m("ui_lock", "Lock Window", "UI", "Запрет перетаскивания окна.", {value=true, kind="config", params={}, on=applyConfig, off=resetConfig})
m("ui_scale_small", "Scale 75%", "UI", "Масштаб окна 75%.", {kind="config", params={scale=0.75}, on=applyConfig, off=resetConfig})
m("ui_scale_medium", "Scale 100%", "UI", "Масштаб окна 100%.", {kind="config", params={scale=1}, on=applyConfig, off=resetConfig})
m("ui_scale_large", "Scale 125%", "UI", "Масштаб окна 125%.", {kind="config", params={scale=1.25}, on=applyConfig, off=resetConfig})
m("ui_fullscreen", "Wide UI", "UI", "Широкое окно 150%.", {kind="config", params={scale=1.5}, on=applyConfig, off=resetConfig})
m("audio_master", "Master Volume", "Audio", "Общая громкость 100%.", {kind="config", params={volume=1}, on=applyConfig, off=resetConfig})
m("audio_mute", "Mute", "Audio", "Полное отключение звука.", {kind="config", params={volume=0}, on=applyConfig, off=resetConfig})
m("audio_volume_25", "Volume 25%", "Audio", "Громкость 25%.", {kind="config", params={volume=0.25}, on=applyConfig, off=resetConfig})
m("audio_volume_50", "Volume 50%", "Audio", "Громкость 50%.", {kind="config", params={volume=0.5}, on=applyConfig, off=resetConfig})
m("audio_volume_75", "Volume 75%", "Audio", "Громкость 75%.", {kind="config", params={volume=0.75}, on=applyConfig, off=resetConfig})
m("audio_volume_100", "Volume 100%", "Audio", "Громкость 100%.", {kind="config", params={volume=1}, on=applyConfig, off=resetConfig})
m("audio_reverb", "Reverb", "Audio", "Эхо-эффект окружения.", {kind="flag", action="spatial"})
m("audio_click", "Click SFX", "Audio", "Звуковая реакция интерфейса.", {kind="flag", action="click"})
m("audio_notify", "Notify SFX", "Audio", "Звук уведомлений.", {kind="flag", action="notify"})
m("audio_ambient", "Ambient FX", "Audio", "Атмосферный свет/звук.", {kind="flag", action="ambient"})
m("audio_beat", "Beat FX", "Audio", "Пульсация под ритм.", {kind="flag", action="beat"})
m("audio_wave", "Waveform", "Audio", "Визуальный эквалайзер.", {kind="flag", action="wave"})
m("audio_step", "Step FX", "Audio", "Реакция на шаги.", {kind="flag", action="step"})
m("audio_heartbeat", "Heartbeat FX", "Audio", "Сердцебиение рядом с монстром.", {kind="flag", action="heartbeat"})
m("audio_alarm", "Alarm FX", "Audio", "Тревожный экран.", {kind="flag", action="alarm"})
m("audio_radio", "Radio Mode", "Audio", "Режим радио.", {value="off", arg=true, argLabel="Канал:", kind="config", params={}, on=function() end, off=resetConfig})
m("audio_music_on", "Music On", "Audio", "Визуализатор музыки.", {kind="flag", action="beat"})
m("audio_music_off", "Music Off", "Audio", "Выключение визуализатора.", {kind="act", on=function() local d=STATE.Modules.audio_music_on; if d and d.Enabled then d:Toggle(false) end end})
m("audio_pitch_low", "Pitch Low", "Audio", "Низкий тон.", {value=0.5, kind="config", params={}, on=applyConfig, off=resetConfig})
m("audio_pitch_normal", "Pitch Normal", "Audio", "Обычный тон.", {value=1, kind="config", params={}, on=applyConfig, off=resetConfig})
m("audio_pitch_high", "Pitch High", "Audio", "Высокий тон.", {value=1.5, kind="config", params={}, on=applyConfig, off=resetConfig})
m("audio_spatial", "Spatial Sound", "Audio", "Пространственный звук.", {kind="flag", action="spatial"})
m("audio_listener", "Listener Follow", "Audio", "Слушатель следует за камерой.", {kind="flag", action="listener"})
m("audio_eq", "Frame Time", "Audio", "Время кадра.", {kind="hud", params={stat="ping", row=7, prefix=""}, on=enableWidget, off=disableWidget})
m("audio_sfx_pack", "SFX Pack", "Audio", "Набор эффектов.", {value="default", arg=true, argLabel="Пак:", kind="config", params={}, on=function() end, off=resetConfig})
m("util_uptime", "Uptime", "Utility", "Время работы клиента.", {kind="hud", params={stat="time", row=0, prefix=""}, on=enableWidget, off=disableWidget})
m("util_position", "Coordinates", "Utility", "Координаты.", {kind="hud", params={stat="position", row=1, prefix=""}, on=enableWidget, off=disableWidget})
m("util_speedometer", "Speedometer", "Utility", "Скорость.", {kind="hud", params={stat="speed", row=2, prefix=""}, on=enableWidget, off=disableWidget})
m("util_parts", "Part Counter", "Utility", "Количество объектов.", {kind="hud", params={stat="parts", row=3, prefix=""}, on=enableWidget, off=disableWidget})
m("util_players", "Player Counter", "Utility", "Игроки в сервере.", {kind="hud", params={stat="players", row=4, prefix=""}, on=enableWidget, off=disableWidget})
m("util_entity_count", "Entity Counter", "Utility", "Монстры в мире.", {kind="hud", params={stat="entity_count", row=5, prefix=""}, on=enableWidget, off=disableWidget})
m("util_hotkeys", "Active Hotkey", "Utility", "Активный модуль.", {kind="hud", params={stat="mode", row=6, prefix=""}, on=enableWidget, off=disableWidget})
m("util_help", "Help", "Utility", "Список команд в уведомлении.", {kind="act", on=function() notify('Walkspeed <число> | AutoSafe <on/off/locker/void> | help | list | find <имя> | reset') end})
m("util_reset", "Reset All", "Utility", "Сброс всех модулей.", {kind="act", on=function() C:DisableAll(); C:ResetSpeed(); C:UnhidePlayer() end})
m("util_disable_all", "Disable All", "Utility", "Выключить все модули.", {kind="act", on=function() C:DisableAll() end})
m("util_enable_all", "Enable All", "Utility", "Включить все модули.", {kind="act", on=function() for _,id in ipairs(STATE.Ordered) do local d=STATE.Modules[id]; if d and not d.Enabled then d:Toggle(true) end end end})
m("util_export", "Export Config", "Utility", "Вывод конфигурации в Output.", {kind="act", on=function() local t={}; for k,v in pairs(STATE.Values) do t[#t+1]=k..'='..tostring(v) end; print('[DoorsClient] CONFIG: '..table.concat(t,' | ')) end})
m("util_import", "Import Config", "Utility", "Импорт строки из командной строки.", {kind="act", on=function() local txt=STATE.UI.CmdInput and STATE.UI.CmdInput.Text or ''; for _,pair in ipairs(split(txt,' ')) do local k,v=string.match(pair,'([%w_]+)=(%S+)'); if k and v then STATE.Values[k]=tonumber(v) or v end end; notify('Конфиг импортирован') end})
m("util_log", "Log Viewer", "Utility", "Журнал событий.", {kind="hud", params={stat="lastlog", row=7, prefix=""}, on=enableWidget, off=disableWidget})
m("util_clear_log", "Clear Log", "Utility", "Очистка журнала.", {kind="act", on=function() clearTable(STATE.Logs); C:RefreshLog() end})
m("util_cleanup", "Cleanup", "Utility", "Удаление всех временных объектов.", {kind="act", on=function() for _,o in ipairs(workspace:GetDescendants()) do if string.find(o.Name,'DoorsClient_') then pcall(function() o:Destroy() end) end end end})
m("util_ping", "Frame Ping", "Utility", "Время кадра.", {kind="hud", params={stat="ping", row=8, prefix=""}, on=enableWidget, off=disableWidget})
m("util_debug", "Debug Mode", "Utility", "Подробные ошибки в Output.", {kind="flag", action="debug"})
m("util_save", "Save State", "Utility", "Сохраняет состояние модулей в памяти.", {kind="act", on=function() STATE.SavedState={}; for id,on in pairs(STATE.Enabled) do STATE.SavedState[id]=on end; notify('Состояние сохранено') end})
m("util_load", "Load State", "Utility", "Восстанавливает состояние модулей.", {kind="act", on=function() if STATE.SavedState then for id,on in pairs(STATE.SavedState) do local d=STATE.Modules[id]; if d and d.Enabled~=on then d:Toggle(on) end end end end})

-- ======================= КОМАНДЫ =======================
function C:RunCommand(raw)
    local parts = split(trim(raw), " ")
    local cmd = lower(parts[1])
    local arg = parts[2]
    log("> " .. raw)

    if cmd == "help" or cmd == "?" or cmd == "f7" then
        notify("Команды: Walkspeed <число>, AutoSafe <on/off/locker/void>, help, list, find <имя>, on/off <id>, reset")
        return
    elseif cmd == "list" then
        notify("Модулей: " .. #STATE.Ordered .. " в 7 категориях. Ищи через поиск в меню.")
        return
    elseif cmd == "find" then
        if not arg then notify("find <часть имени>") return end
        STATE.Search = lower(arg)
        STATE.Category = "All"
        if STATE.UI.Search then STATE.UI.Search.Text = arg end
        C:BuildNav(); C:BuildModuleButtons()
        notify("Найдено по запросу: " .. arg)
        return
    elseif cmd == "reset" or cmd == "disable" then
        if cmd == "disable" and arg then
            local id = lower(arg)
            local def = STATE.Modules[id] or STATE.Modules[STATE.CommandMap[id] or ""]
            if def then def:Toggle(false); notify(def.Name .. " выключен") else notify("Модуль не найден: " .. arg) end
            return
        end
        C:DisableAll()
        notify("Все модули выключены")
        return
    elseif cmd == "on" and arg then
        local id = STATE.CommandMap[lower(arg)] or lower(arg)
        local def = STATE.Modules[id]
        if def then def:Toggle(true); C:SelectModule(def.Id); notify(def.Name .. " включён") end
        return
    end

    local id = STATE.CommandMap[cmd]
    local def = STATE.Modules[id or ""]
    if not def then notify("Неизвестная команда: " .. tostring(parts[1]) .. " (help — список)") return end

    if arg then
        local a = lower(arg)
        if a == "off" or a == "false" or a == "0" or a == "no" then
            def:Toggle(false)
            STATE.Values[def.Id] = "off"
            notify(def.Name .. " выключен")
            return
        end
        if a == "on" or a == "true" or a == "1" or a == "yes" then
            STATE.Values[def.Id] = def.Value or true
        elseif def.Options then
            for _, opt in ipairs(def.Options) do
                if lower(opt) == a then STATE.Values[def.Id] = opt end
            end
        elseif def.ArgType == "number" then
            local n = tonumber(arg)
            if n then STATE.Values[def.Id] = n else notify("Нужен номер") return end
        else
            STATE.Values[def.Id] = arg
        end
    end

    if not def.Enabled then def:Toggle(true) end
    C:SelectModule(def.Id)
    if STATE.UI.CmdInput then STATE.UI.CmdInput.Text = "" end
    notify(def.Name .. (arg and (" = " .. tostring(STATE.Values[def.Id] or arg)) or " включён"))
end

function C:DisableAll()
    for _, id in ipairs(STATE.Ordered) do
        local d = STATE.Modules[id]
        if d and d.Enabled then d:Toggle(false) end
    end
end

-- ======================= ФИЧИ: WALKSPEED / AUTOSAFE =======================
function C:FindThreat(maxDist)
    local hrp = getHRP()
    if not hrp then return nil end
    local best, bestDist = nil, maxDist
    for _, obj in ipairs(Workspace:GetDescendants()) do
        if obj:IsA("BasePart") and isMatch(obj.Name, THREAT_WORDS) then
            local d = (hrp.Position - obj.Position).Magnitude
            if d < bestDist then best, bestDist = obj, d end
        end
    end
    return best
end

function C:FindLocker()
    local hrp = getHRP()
    if not hrp then return nil end
    local best, bestDist = nil, math.huge
    for _, obj in ipairs(Workspace:GetDescendants()) do
        if obj:IsA("BasePart") and isMatch(obj.Name, LOCKER_WORDS) then
            local d = (hrp.Position - obj.Position).Magnitude
            if d < bestDist then best, bestDist = obj, d end
        end
    end
    return best
end

function C:EnsureSafePlatform()
    if STATE.Safe.Platform and STATE.Safe.Platform.Parent then return STATE.Safe.Platform end
    local p = Instance.new("Part")
    p.Name = "DoorsClient_SafePlatform"
    p.Size = Vector3.new(60, 2, 60)
    p.CFrame = CFrame.new(0, -400, 0)
    p.Anchored = true
    p.CanCollide = true
    p.Transparency = 1
    p.Parent = Workspace
    STATE.Safe.Platform = p
    return p
end

function C:HidePlayer()
    local hrp = getHRP()
    if not hrp or STATE.Safe.Active then return end
    local mode = STATE.Values.autosafe or STATE.Safe.Mode
    STATE.Safe.Saved = { CFrame = hrp.CFrame, Anchored = hrp.Anchored }
    local spot = nil
    if mode ~= "void" then spot = C:FindLocker() end
    if spot then
        hrp.CFrame = spot.CFrame + Vector3.new(0, 1.5, 0)
        STATE.Safe.Spot = spot
    else
        local plat = C:EnsureSafePlatform()
        hrp.CFrame = plat.CFrame + Vector3.new(0, 3, 0)
        STATE.Safe.Spot = nil
    end
    hrp.Anchored = true
    STATE.Safe.Active = true
    notify("AutoSafe: укрытие " .. (spot and "в шкафу" or "за картой"))
end

function C:UnhidePlayer()
    if not STATE.Safe.Active then return end
    local hrp = getHRP()
    local saved = STATE.Safe.Saved
    if hrp and saved then
        hrp.CFrame = saved.CFrame
        hrp.Anchored = saved.Anchored
    end
    STATE.Safe.Active = false
    STATE.Safe.Saved = nil
    STATE.Safe.Spot = nil
    notify("AutoSafe: выход из укрытия")
end

function C:UpdateWalkSpeed(dt)
    local hum = getHum()
    if not hum then return end
    local target = STATE.BaseWalk
    for _, id in ipairs(STATE.Ordered) do
        local d = STATE.Modules[id]
        if d and d.Enabled and d.Kind == "speed" then
            target = tonumber(STATE.Values[id] or d.Value) or STATE.BaseWalk
        end
    end
    STATE.Walkspeed = target
    if hum.WalkSpeed ~= target then hum.WalkSpeed = target end
end

function C:UpdateAutoSafe()
    local def = STATE.Modules.autosafe
    if not def or not def.Enabled then
        if STATE.Safe.Active then C:UnhidePlayer() end
        return
    end
    local dist = tonumber(STATE.Values.autosafe_distance) or STATE.Safe.Distance
    local threat = C:FindThreat(dist)
    if threat and not STATE.Safe.Active then C:HidePlayer()
    elseif not threat and STATE.Safe.Active then C:UnhidePlayer() end
end

function C:ResetSpeed()
    local hum = getHum()
    if hum then hum.WalkSpeed = STATE.BaseWalk end
end

-- ======================= ПОВЕДЕНИЯ ФЛАГОВ =======================
local BEHAVIOR = {}

BEHAVIOR.fly = function(dt)
    local hrp = getHRP()
    if not hrp then return end
    local v = hrp.Velocity
    local up = UIS:IsKeyDown(Enum.KeyCode.Space) and 60 or (UIS:IsKeyDown(Enum.KeyCode.LeftControl) and -60 or 0)
    hrp.Velocity = Vector3.new(v.X, up, v.Z)
end

BEHAVIOR.noclip = function()
    local ch = getChar()
    if ch then
        for _, p in ipairs(ch:GetDescendants()) do
            if p:IsA("BasePart") then
                if STATE.PlayerParts[p] == nil then STATE.PlayerParts[p] = p.CanCollide end
                p.CanCollide = false
            end
        end
    end
end

BEHAVIOR.ghost = function()
    BEHAVIOR.noclip()
    local ch = getChar()
    if ch then
        for _, p in ipairs(ch:GetDescendants()) do
            if p:IsA("BasePart") and p.Name ~= "HumanoidRootPart" then p.Transparency = 0.75 end
        end
    end
end

BEHAVIOR.infinite_jump = function()
    local hum = getHum()
    if hum then hum.JumpPower = 120 end
end

BEHAVIOR.fast_fall = function()
    local hrp = getHRP()
    if hrp and hrp.Velocity.Y < 0 then hrp.Velocity = Vector3.new(hrp.Velocity.X, -180, hrp.Velocity.Z) end
end

BEHAVIOR.no_fall = function()
    local hum, hrp = getHum(), getHRP()
    if hum and hrp and hum.FloorMaterial == Enum.Material.Air and hrp.Velocity.Y < -10 then
        hrp.Velocity = Vector3.new(hrp.Velocity.X, 0, hrp.Velocity.Z)
    end
end

BEHAVIOR.anti_kb = function()
    local hrp = getHRP()
    if hrp then STATE._lastVel = hrp.Velocity end
end

BEHAVIOR.heal = function()
    local hum = getHum()
    if hum and hum.Health < hum.MaxHealth then hum.Health = math.min(hum.MaxHealth, hum.Health + 1.5) end
end

BEHAVIOR.god = function()
    local hum = getHum()
    if hum and hum.Health < hum.MaxHealth then hum.Health = hum.MaxHealth end
end

BEHAVIOR.authp = function()
    local hum = getHum()
    if hum and hum.FloorMaterial ~= Enum.Material.Air then hum:ChangeState(Enum.HumanoidStateType.Jumping) end
end

BEHAVIOR.bhop = function()
    local hum = getHum()
    if hum and hum.MoveDirection.Magnitude > 0.1 and hum.FloorMaterial ~= Enum.Material.Air then
        hum:ChangeState(Enum.HumanoidStateType.Jumping)
    end
end

BEHAVIOR.sprint = function()
    local hum = getHum()
    if hum and hum.MoveDirection.Magnitude > 0.1 then hum.WalkSpeed = math.max(hum.WalkSpeed, STATE.Walkspeed * 1.7) end
end

BEHAVIOR.panic = function()
    local hrp = getHRP()
    local threat = C:FindThreat(60)
    if hrp and threat then
        local hum = getHum()
        if hum then hum.WalkSpeed = STATE.Walkspeed * 2.2 end
    end
end

BEHAVIOR.avoid = function()
    local hrp = getHRP()
    local threat = C:FindThreat(50)
    if hrp and threat then
        local dir = (hrp.Position - threat.Position).Unit
        hrp.CFrame = hrp.CFrame + dir * 1.6
    end
end

BEHAVIOR.aim = function()
    local hrp = getHRP()
    local threat = C:FindThreat(150)
    if hrp and threat and CAMERA then CAMERA.CFrame = CFrame.new(CAMERA.CFrame.Position, threat.Position) end
end

BEHAVIOR.turn = BEHAVIOR.aim

BEHAVIOR.interact = function()
    for _, p in ipairs(Workspace:GetDescendants()) do
        if p:IsA("ProximityPrompt") and p.Enabled then
            local root = p.Parent and p.Parent:FindFirstChild("HumanoidRootPart")
            local pos = p.Parent and p.Parent:IsA("BasePart") and p.Parent.Position or (root and root.Position)
            local hrp = getHRP()
            if pos and hrp and (hrp.Position - pos).Magnitude < p.MaxActivationDistance then
                safe(function() fireproximityprompt(p) end)
            end
        end
    end
end

BEHAVIOR.afk = function()
    if math.floor(STATE.Time * 2) % 8 == 0 then
        local hum = getHum()
        if hum and hum.FloorMaterial ~= Enum.Material.Air then hum:ChangeState(Enum.HumanoidStateType.Jumping) end
    end
end

BEHAVIOR.light = function()
    if STATE.Objects.flashlight and STATE.Objects.flashlight.Parent then return end
    local hrp = getHRP()
    if not hrp then return end
    local l = Instance.new("PointLight")
    l.Name = "DoorsClient_Light"
    l.Range = 45
    l.Brightness = 2.2
    l.Color = Color3.fromRGB(255, 240, 200)
    l.Parent = hrp
    STATE.Objects.flashlight = l
end

BEHAVIOR.freeze_mobs = function()
    for _, o in ipairs(Workspace:GetDescendants()) do
        if o:IsA("BasePart") and isMatch(o.Name, THREAT_WORDS) then
            if o.Anchored == false then o.Anchored = true; STATE.PlayerParts[o] = false end
        end
    end
end

BEHAVIOR.slow_mobs = function()
    for _, o in ipairs(Workspace:GetDescendants()) do
        if o:IsA("Humanoid") and isMatch(o.Parent and o.Parent.Name or "", THREAT_WORDS) then
            o.WalkSpeed = 2
        end
    end
end

BEHAVIOR.blind_mobs = function()
    for _, o in ipairs(Workspace:GetDescendants()) do
        if o:IsA("BasePart") and isMatch(o.Name, THREAT_WORDS) then o.Transparency = 1 end
    end
end

BEHAVIOR.beat = function()
    local v = 0.35 + 0.25 * math.sin(STATE.Time * 8)
    if STATE.UI.Hud then STATE.UI.Hud.BackgroundTransparency = v end
end

BEHAVIOR.heartbeat = function()
    local threat = C:FindThreat(80)
    if threat and STATE.UI.Hud then
        STATE.UI.Hud.BackgroundTransparency = 0.15 + 0.35 * math.abs(math.sin(STATE.Time * 10))
        STATE.UI.Hud.BackgroundColor3 = Color3.fromRGB(90, 15, 20)
    end
end

BEHAVIOR.alarm = function()
    if STATE.UI.Toast then
        local threat = C:FindThreat(70)
        if threat then STATE.UI.Toast.Text = "⚠ ОПАСНОСТЬ РЯДОМ"; STATE.UI.Toast.Visible = true end
    end
end

BEHAVIOR.step = function()
    local hum = getHum()
    if hum and hum.MoveDirection.Magnitude > 0.1 and math.floor(STATE.Time * 6) % 2 == 0 then
        if STATE.UI.Hud then STATE.UI.Hud.BackgroundTransparency = 0.1 end
    end
end

BEHAVIOR.rainbow = function()
    local h = (STATE.Time * 0.15) % 1
    STATE.Accent = Color3.fromHSV(h, 0.8, 1)
    if STATE.UI.Main then stroke(STATE.UI.Main, STATE.Accent, 0.5, 2) end
end

BEHAVIOR.ui_glow = function()
    if STATE.UI.Main then
        for _, s in ipairs(STATE.UI.Main:GetDescendants()) do
            if s:IsA("UIStroke") then s.Transparency = 0.3 + 0.25 * math.sin(STATE.Time * 5) end
        end
    end
end

BEHAVIOR.debug = function()
    STATE._debug = true
end

BEHAVIOR.listener = function()
    if CAMERA and SoundService.Listener then
        SoundService.Listener.CFrame = CAMERA.CFrame
    end
end

BEHAVIOR.spatial = function()
    pcall(function() SoundService.AmbientReverb = Enum.ReverbType.Cave end)
end

BEHAVIOR.track = function()
    local t = C:FindThreat(9999)
    if t then STATE._tracked = t.Name end
end

BEHAVIOR.ui_sounds = function()
    if STATE.UI.CmdInput and STATE.UI.CmdInput:Focused() then
        STATE.UI.CmdInput.BackgroundTransparency = 0.05 + 0.05 * math.sin(STATE.Time * 6)
    end
end

BEHAVIOR.trail_follow = function()
    -- трейлы создаются в OnEnable; тут обновляем цвет по радуге при включённом rainbow
end

local lastNotice = 0
local lastAlert = 0

BEHAVIOR.walk = function()
    local hum = getHum()
    if hum then hum:Move(Vector3.new(0, 0, -1), false) end
end

BEHAVIOR.autohide = function()
    local t = C:FindThreat(80)
    if t and not STATE.Safe.Active then C:HidePlayer() end
end

BEHAVIOR.click = function()
    if math.floor(STATE.Time * 2) % 3 == 0 then pcall(function() mouse1click() end) end
end

BEHAVIOR.notify = function()
    if STATE.Time - lastNotice > 3 then
        local t = C:FindThreat(120)
        if t then lastNotice = STATE.Time; notify("⚠ " .. tostring(t.Name) .. " рядом") end
    end
end
BEHAVIOR.ping = BEHAVIOR.notify

BEHAVIOR.lock_doors = function()
    for _, o in ipairs(Workspace:GetDescendants()) do
        if o:IsA("BasePart") and isMatch(o.Name, { "door" }) and not o.Anchored then o.Anchored = true end
    end
end

BEHAVIOR.route = function(dt, self)
    local spot = C:FindLocker()
    if not spot then return end
    local hrp = getHRP()
    if not hrp then return end
    local key = self and self.Id or "route"
    local p = STATE.Objects[key]
    if not p or not p.Parent then
        p = Instance.new("Part")
        p.Name = "DoorsClient_Route"
        p.Size = Vector3.new(1, 4, 1)
        p.Anchored = true
        p.CanCollide = false
        p.Material = Enum.Material.Neon
        p.Color = Color3.fromRGB(90, 230, 130)
        p.Parent = Workspace
        STATE.Objects[key] = p
    end
    p.Position = spot.Position + Vector3.new(0, 2, 0)
end

local function threatAdornee()
    local t = C:FindThreat(9999)
    if not t then return nil end
    local model = t.Parent
    if model and model:IsA("Model") then
        local root = model:FindFirstChild("HumanoidRootPart") or t
        return model, root
    end
    return t, t
end

BEHAVIOR.names = function(dt, self)
    local ad, root = threatAdornee()
    if not root then return end
    local key = self and self.Id or "names"
    local b = STATE.Objects[key]
    if not b or b.Adornee ~= root then
        if b then pcall(function() b:Destroy() end) end
        b = Instance.new("BillboardGui")
        b.Name = "DoorsClient_Name"
        b.Size = UDim2.new(0, 180, 0, 28)
        b.AlwaysOnTop = true
        local l = Instance.new("TextLabel")
        l.Size = UDim2.new(1, 0, 1, 0)
        l.BackgroundTransparency = 1
        l.Text = ad.Name
        l.TextColor3 = Color3.fromRGB(255, 130, 80)
        l.Font = Enum.Font.GothamBold
        l.TextSize = 14
        l.Parent = b
        b.Adornee = root
        b.Parent = root
        STATE.Objects[key] = b
    end
end

BEHAVIOR.entity_health = function(dt, self)
    local ad, root = threatAdornee()
    if not root then return end
    local key = self and self.Id or "ehp"
    local b = STATE.Objects[key]
    if not b or b.Adornee ~= root then
        if b then pcall(function() b:Destroy() end) end
        b = Instance.new("BillboardGui")
        b.Size = UDim2.new(0, 140, 0, 14)
        b.AlwaysOnTop = true
        local bg = Instance.new("Frame")
        bg.Size = UDim2.new(1, 0, 1, 0)
        bg.BackgroundColor3 = Color3.fromRGB(40, 40, 40)
        bg.BorderSizePixel = 0
        bg.Parent = b
        local fill = Instance.new("Frame")
        fill.Name = "Fill"
        fill.Size = UDim2.new(1, 0, 1, 0)
        fill.BackgroundColor3 = Color3.fromRGB(255, 80, 90)
        fill.BorderSizePixel = 0
        fill.Parent = bg
        b.Adornee = root
        b.Parent = root
        STATE.Objects[key] = b
    end
    local hum = ad:FindFirstChildOfClass("Humanoid") or ad.Parent and ad.Parent:FindFirstChildOfClass("Humanoid")
    local fill = b:FindFirstChild("Fill")
    if hum and fill then fill.Size = UDim2.new(math.clamp(hum.Health / math.max(hum.MaxHealth, 1), 0, 1), 0, 1, 0) end
end

BEHAVIOR.alert = function()
    if STATE.Time - lastAlert > 4 then
        local radius = tonumber(STATE.Values.entity_alert_radius) or 100
        local t = C:FindThreat(radius)
        if t then lastAlert = STATE.Time; notify("☠ " .. tostring(t.Name) .. " — ОПАСНО") end
    end
end

BEHAVIOR.entity_trail = function(dt, self)
    local _, root = threatAdornee()
    if not root then return end
    local key = self and self.Id or "etrail"
    local t = STATE.Objects[key]
    if not t or t.Parent ~= root then
        if t then pcall(function() t:Destroy() end) end
        local a0 = Instance.new("Attachment")
        a0.Parent = root
        local a1 = Instance.new("Attachment")
        a1.Position = Vector3.new(0, 1, 0)
        a1.Parent = root
        t = Instance.new("Trail")
        t.Attachment0 = a0
        t.Attachment1 = a1
        t.Color = ColorSequence.new(Color3.fromRGB(255, 90, 60))
        t.Lifetime = 0.8
        t.Parent = root
        STATE.Objects[key] = t
    end
end

BEHAVIOR.marker = function(dt, self)
    local _, root = threatAdornee()
    if not root then return end
    local key = self and self.Id or "marker"
    local p = STATE.Objects[key]
    if not p or not p.Parent then
        p = Instance.new("Part")
        p.Name = "DoorsClient_Marker"
        p.Shape = Enum.PartType.Ball
        p.Size = Vector3.new(1, 1, 1)
        p.Anchored = true
        p.CanCollide = false
        p.Material = Enum.Material.Neon
        p.Color = Color3.fromRGB(255, 120, 60)
        p.Parent = Workspace
        STATE.Objects[key] = p
    end
    p.Position = root.Position + Vector3.new(0, 3, 0)
end

BEHAVIOR.path = function(dt, self)
    local _, root = threatAdornee()
    local hrp = getHRP()
    if not root or not hrp then return end
    local key = self and self.Id or "path"
    local p = STATE.Objects[key]
    if not p or not p.Parent then
        p = Instance.new("Part")
        p.Name = "DoorsClient_Path"
        p.Size = Vector3.new(0.15, 0.15, 1)
        p.Anchored = true
        p.CanCollide = false
        p.Material = Enum.Material.Neon
        p.Transparency = 0.4
        p.Color = Color3.fromRGB(255, 160, 60)
        p.Parent = Workspace
        STATE.Objects[key] = p
    end
    local diff = root.Position - hrp.Position
    p.CFrame = CFrame.new(hrp.Position + diff / 2, root.Position)
    p.Size = Vector3.new(0.15, 0.15, math.max(diff.Magnitude, 0.1))
end

BEHAVIOR.lock = function(dt, self)
    local _, root = threatAdornee()
    if root and root:IsA("BasePart") then root.Anchored = true end
end

BEHAVIOR.crosshair = function(dt, self)
    local key = self and self.Id or "crosshair"
    if STATE.Objects[key] then return end
    local pg = LP:WaitForChild("PlayerGui")
    local g = Instance.new("ScreenGui")
    g.Name = "DoorsClient_Crosshair"
    g.IgnoreGuiInset = true
    g.Parent = pg
    for i = 1, 4 do
        local f = Instance.new("Frame")
        f.Size = UDim2.new(0, i <= 2 and 8 or 2, 0, i <= 2 and 2 or 8)
        f.Position = UDim2.new(0.5, i == 1 and -14 or (i == 2 and 6 or -1),
            0.5, i == 3 and -14 or (i == 4 and 6 or -1))
        f.BackgroundColor3 = STATE.Accent
        f.BorderSizePixel = 0
        f.Parent = g
    end
    STATE.Objects[key] = g
end

BEHAVIOR.minimap = function(dt, self)
    local key = self and self.Id or "minimap"
    local g = STATE.Objects[key]
    if not g or not g.Parent then
        local pg = LP:WaitForChild("PlayerGui")
        g = Instance.new("Frame")
        g.Name = "DoorsClient_Minimap"
        g.Size = UDim2.new(0, 150, 0, 150)
        g.Position = UDim2.new(1, -164, 0, 14)
        g.BackgroundColor3 = Color3.fromRGB(10, 10, 14)
        g.BackgroundTransparency = 0.35
        g.BorderSizePixel = 0
        g.Parent = pg
        corner(g, 8)
        STATE.Objects[key] = g
    end
    for _, c in ipairs(g:GetChildren()) do
        if c:IsA("Frame") then c:Destroy() end
    end
    local hrp = getHRP()
    if not hrp then return end
    for _, o in ipairs(Workspace:GetDescendants()) do
        if o:IsA("BasePart") and isMatch(o.Name, THREAT_WORDS) then
            local diff = o.Position - hrp.Position
            local dot = Instance.new("Frame")
            dot.Size = UDim2.new(0, 7, 0, 7)
            dot.Position = UDim2.new(0, math.clamp(75 + diff.X * 0.6, 3, 140), 0, math.clamp(75 - diff.Z * 0.6, 3, 140))
            dot.BackgroundColor3 = Color3.fromRGB(255, 90, 70)
            dot.BorderSizePixel = 0
            dot.Parent = g
        end
    end
end

BEHAVIOR.ambient = function()
    local key = "ambient_light"
    local l = STATE.Objects[key]
    if not l or not l.Parent then
        l = Instance.new("PointLight")
        l.Name = "DoorsClient_Ambient"
        l.Range = 80
        l.Brightness = 0.8
        l.Parent = CAMERA or Workspace
        STATE.Objects[key] = l
    end
    l.Color = Color3.fromHSV((STATE.Time * 0.05) % 1, 0.5, 1)
end

BEHAVIOR.wave = function(dt, self)
    local key = self and self.Id or "wave"
    local g = STATE.Objects[key]
    if not g or not g.Parent then
        local pg = LP:WaitForChild("PlayerGui")
        g = Instance.new("Frame")
        g.Name = "DoorsClient_Wave"
        g.Size = UDim2.new(0, 300, 0, 40)
        g.Position = UDim2.new(0.5, -150, 1, -60)
        g.BackgroundTransparency = 1
        g.Parent = pg
        STATE.Objects[key] = g
    end
    local bars = g:GetChildren()
    if #bars < 24 then
        for i = 1, 24 do
            local f = Instance.new("Frame")
            f.Size = UDim2.new(0, 9, 0, 4)
            f.Position = UDim2.new(0, (i - 1) * 12.5, 1, -4)
            f.BackgroundColor3 = STATE.Accent
            f.BorderSizePixel = 0
            f.Parent = g
        end
    end
    for i, f in ipairs(g:GetChildren()) do
        if f:IsA("Frame") then
            f.Size = UDim2.new(0, 9, 0, 4 + math.abs(math.sin(STATE.Time * 6 + i * 0.4)) * 28)
        end
    end
end

function C:RunBehaviors(dt)
    for _, id in ipairs(STATE.Ordered) do
        local d = STATE.Modules[id]
        if d and d.Enabled then
            local action = d.Action or (d.Kind == "flag" and d.Id or nil)
            local fn = action and BEHAVIOR[action]
            if fn then safe(fn, dt, d) end
        end
    end
end

-- ======================= ЗАПУСК =======================
function C:Start()
    C:BuildLoading()
    C:BuildHUD()

    trackConn("input", UIS.InputBegan:Connect(function(inp, gp)
        if gp then return end
        if inp.KeyCode == Enum.KeyCode.RightShift then
            C:SetMenuOpen(not STATE.MenuOpen)
        elseif inp.KeyCode == Enum.KeyCode.F6 then
            local d = STATE.Modules.autosafe
            if d then d:Toggle(not d.Enabled) end
        elseif inp.KeyCode == Enum.KeyCode.F7 then
            if STATE.UI.CmdInput then STATE.UI.CmdInput:CaptureFocus() end
        elseif inp.KeyCode == Enum.KeyCode.F10 then
            C:DisableAll()
            C:ResetSpeed()
            C:UnhidePlayer()
            notify("F10: все модули выключены")
        end
    end))

    local hum = getHum()
    if hum then STATE.BaseWalk = hum.WalkSpeed end

    trackConn("heartbeat", RunService.Heartbeat:Connect(function(dt)
        STATE.Time = STATE.Time + dt
        STATE.Frames = STATE.Frames + 1
        STATE.Acc = STATE.Acc + dt
        if STATE.Acc >= 0.5 then
            STATE.FPS = STATE.Frames / STATE.Acc
            STATE.Frames = 0
            STATE.Acc = 0
        end

        C:UpdateLoading(dt)
        if not STATE.Loading then
            C:UpdateWalkSpeed(dt)
            C:UpdateAutoSafe()
            C:RunBehaviors(dt)
            C:UpdateWidgets()
        end
        if math.floor(STATE.Time * 5) % 3 == 0 then C:RefreshStatus() end
    end))
end

function C:BuildHUD()
    -- HUD создаётся вместе с основным UI; здесь только страховка на случай раннего вызова
    if not STATE.UI.Hud and STATE.UI.Gui then C:BuildUI() end
end

function C:Destroy()
    for _, conn in pairs(STATE.Connections) do pcall(function() conn:Disconnect() end) end
    clearTable(STATE.Connections)
    C:DisableAll()
    C:UnhidePlayer()
    C:ResetSpeed()
    if STATE.UI.Gui then STATE.UI.Gui:Destroy() end
    if STATE.UI.Loading then STATE.UI.Loading:Destroy() end
    if STATE.Safe.Platform then STATE.Safe.Platform:Destroy() end
end

C._state = STATE
if shared then shared.DoorsClient = C end

C:Start()
return C
