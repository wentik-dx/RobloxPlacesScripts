-- Minimal Roblox + executor mock for headless Dermo client tests (Lua 5.4).
-- Not a full Roblox implementation: covers the API surface used by chat.lua.
local M = {}

local JSON = dofile("src/json.lua")
M.JSON = JSON

-- Virtual scheduler ------------------------------------------------------------
local Scheduler = {
    now = 0,
    threads = {},
    errors = {},
}

local function removeDeadThreads()
    for i = #Scheduler.threads, 1, -1 do
        if Scheduler.threads[i].dead then
            table.remove(Scheduler.threads, i)
        end
    end
end

local function resumeThread(thread)
    thread.running = true
    local ok, result
    if not thread.started then
        thread.started = true
        ok, result = coroutine.resume(thread.co, table.unpack(thread.args))
    else
        ok, result = coroutine.resume(thread.co)
    end
    thread.running = false
    if not ok then
        error("[mock task] " .. tostring(result), 0)
    end
    if coroutine.status(thread.co) == "dead" then
        thread.dead = true
    else
        thread.wake = Scheduler.now + (tonumber(result) or 0)
    end
end

local task = {}
function task.spawn(fn, ...)
    assert(type(fn) == "function", "task.spawn expects function")
    local co = coroutine.create(fn)
    local thread = {
        co = co,
        wake = Scheduler.now,
        args = { ... },
        dead = false,
    }
    Scheduler.threads[#Scheduler.threads + 1] = thread
    return co
end
function task.defer(fn, ...)
    return task.spawn(fn, ...)
end
function task.wait(seconds)
    return coroutine.yield(math.max(0, tonumber(seconds) or 0))
end
function task.delay(seconds, fn, ...)
    local args = { ... }
    return task.spawn(function()
        task.wait(seconds)
        fn(table.unpack(args))
    end)
end

function Scheduler.runFor(duration)
    local target = Scheduler.now + (tonumber(duration) or 0)
    while true do
        removeDeadThreads()
        local ready = nil
        local nextWake = nil
        for _, thread in ipairs(Scheduler.threads) do
            if not thread.dead then
                if thread.wake <= Scheduler.now then
                    if not ready or thread.wake < ready.wake then
                        ready = thread
                    end
                end
                if not nextWake or thread.wake < nextWake then
                    nextWake = thread.wake
                end
            end
        end
        if ready then
            resumeThread(ready)
        elseif nextWake and nextWake <= target then
            Scheduler.now = math.max(Scheduler.now, nextWake)
        else
            break
        end
    end
    Scheduler.now = math.max(Scheduler.now, target)
end
M.scheduler = Scheduler
M.runFor = function(seconds)
    Scheduler.runFor(seconds)
end

-- Datatypes --------------------------------------------------------------------
local function newVector2(x, y)
    local v = { X = x or 0, Y = y or 0 }
    return setmetatable(v, {
        __add = function(a, b) return newVector2(a.X + b.X, a.Y + b.Y) end,
        __sub = function(a, b) return newVector2(a.X - b.X, a.Y - b.Y) end,
        __eq = function(a, b) return a.X == b.X and a.Y == b.Y end,
        __tostring = function(a) return string.format("(%.1f, %.1f)", a.X, a.Y) end,
    })
end
local Vector2 = { new = newVector2 }

local function newUDim(scale, offset)
    return { Scale = scale or 0, Offset = offset or 0 }
end
local function newUDim2(xs, xo, ys, yo)
    return { X = newUDim(xs, xo), Y = newUDim(ys, yo) }
end
local UDim = { new = newUDim }
local UDim2 = {
    new = newUDim2,
    fromOffset = function(x, y) return newUDim2(0, x, 0, y) end,
    fromScale = function(x, y) return newUDim2(x, 0, y, 0) end,
}

local Color3MT = {
    __tostring = function(c)
        return string.format("#%02X%02X%02X", math.floor(c.R * 255 + 0.5), math.floor(c.G * 255 + 0.5), math.floor(c.B * 255 + 0.5))
    end,
    __eq = function(a, b) return a.R == b.R and a.G == b.G and a.B == b.B end,
}
local Color3 = {}
function Color3.new(r, g, b)
    return setmetatable({ R = r or 0, G = g or 0, B = b or 0 }, Color3MT)
end
function Color3.fromRGB(r, g, b)
    return Color3.new((r or 0) / 255, (g or 0) / 255, (b or 0) / 255)
end
function Color3.fromHSV(h, s, v)
    local i = math.floor((h or 0) * 6)
    local f = (h or 0) * 6 - i
    local p, q, t = (v or 0) * (1 - (s or 0)), (v or 0) * (1 - f * (s or 0)), (v or 0) * (1 - (1 - f) * (s or 0))
    local m = i % 6
    if m == 0 then return Color3.new(v, t, p)
    elseif m == 1 then return Color3.new(q, v, p)
    elseif m == 2 then return Color3.new(p, v, t)
    elseif m == 3 then return Color3.new(p, q, v)
    elseif m == 4 then return Color3.new(t, p, v)
    else return Color3.new(v, p, q) end
end

local enumCache = {}
local Enum = setmetatable({}, {
    __index = function(_, enumName)
        return setmetatable({}, {
            __index = function(_, item)
                local key = enumName .. "." .. item
                if not enumCache[key] then
                    enumCache[key] = { Name = item, EnumType = enumName, Value = 0 }
                end
                return enumCache[key]
            end,
        })
    end,
})
M.Enum = Enum
M.UDim2 = UDim2
M.UDim = UDim
M.Vector2 = Vector2
M.Color3 = Color3

-- Signals / instances ----------------------------------------------------------
local EVENT_NAMES = {
    MouseButton1Click = true,
    MouseButton2Click = true,
    MouseButton1Down = true,
    MouseButton1Up = true,
    MouseEnter = true,
    MouseLeave = true,
    FocusLost = true,
    FocusGained = true,
    InputBegan = true,
    InputChanged = true,
    InputEnded = true,
    Changed = true,
    ChildAdded = true,
    ChildRemoved = true,
    Destroying = true,
    AncestryChanged = true,
}

local EventMT = {}
EventMT.__index = EventMT
function EventMT:Connect(callback)
    assert(type(callback) == "function", "Connect expects a function")
    local connection = { Connected = true, callback = callback }
    self.handlers[#self.handlers + 1] = connection
    return connection
end
function EventMT:Once(callback)
    local connection
    connection = self:Connect(function(...)
        connection.Connected = false
        callback(...)
    end)
    return connection
end
function EventMT:_fire(...)
    local snapshot = {}
    for i, connection in ipairs(self.handlers) do
        snapshot[i] = connection
    end
    for _, connection in ipairs(snapshot) do
        if connection.Connected then
            connection.callback(...)
        end
    end
end
local function newEvent(name)
    return setmetatable({ name = name, handlers = {} }, EventMT)
end

local GUI_CLASSES = {
    Frame = true,
    ScrollingFrame = true,
    TextLabel = true,
    TextButton = true,
    TextBox = true,
    ImageLabel = true,
    ImageButton = true,
    CanvasGroup = true,
    ViewportFrame = true,
    VideoFrame = true,
    BillboardGui = true,
    SurfaceGui = true,
}
local TEXT_CLASSES = { TextLabel = true, TextButton = true, TextBox = true }
local BUTTON_CLASSES = { TextButton = true, ImageButton = true }

local InstanceMethods = {}

local function isA(self, className)
    local cls = rawget(self, "_class")
    if className == "Instance" then
        return true
    end
    if cls == className then
        return true
    end
    if className == "GuiObject" or className == "GuiBase2d" then
        return GUI_CLASSES[cls] == true
    end
    if className == "TextButton" and cls == "ImageButton" then
        return true
    end
    if className == "TextLabel" and cls == "ImageLabel" then
        return true
    end
    return false
end
InstanceMethods.IsA = function(self, className)
    return isA(self, className)
end
InstanceMethods.GetChildren = function(self)
    local out = {}
    for i, child in ipairs(rawget(self, "_children")) do
        out[i] = child
    end
    return out
end
InstanceMethods.GetDescendants = function(self)
    local out = {}
    local function walk(node)
        for _, child in ipairs(rawget(node, "_children")) do
            out[#out + 1] = child
            walk(child)
        end
    end
    walk(self)
    return out
end
InstanceMethods.FindFirstChild = function(self, name, recursive)
    for _, child in ipairs(rawget(self, "_children")) do
        if child.Name == name then
            return child
        end
    end
    if recursive then
        for _, child in ipairs(rawget(self, "_children")) do
            local found = InstanceMethods.FindFirstChild(child, name, true)
            if found then
                return found
            end
        end
    end
    return nil
end
InstanceMethods.CaptureFocus = function(self)
    rawset(self, "_focused", true)
end
InstanceMethods.ReleaseFocus = function(self)
    rawset(self, "_focused", false)
end
InstanceMethods.WaitForChild = function(self, name)
    local found = InstanceMethods.FindFirstChild(self, name)
    if not found then
        error("WaitForChild timed out: " .. tostring(name), 0)
    end
    return found
end
InstanceMethods.Destroy = function(self)
    local function destroyNode(node)
        if rawget(node, "_destroyed") then
            return
        end
        for _, child in ipairs(InstanceMethods.GetChildren(node)) do
            destroyNode(child)
        end
        local parent = rawget(node, "_parent")
        if parent then
            local children = rawget(parent, "_children")
            for i = #children, 1, -1 do
                if children[i] == node then
                    table.remove(children, i)
                end
            end
        end
        rawset(node, "_parent", nil)
        rawset(node, "_destroyed", true)
    end
    destroyNode(self)
end
InstanceMethods.GetFullName = function(self)
    local parts = {}
    local node = self
    while node do
        if node.Name and node.Name ~= "" then
            table.insert(parts, 1, node.Name)
        end
        node = rawget(node, "_parent")
    end
    return table.concat(parts, ".")
end

local function getEvent(self, name)
    local events = rawget(self, "_events")
    local event = events[name]
    if not event then
        event = newEvent(name)
        events[name] = event
    end
    return event
end

local function fireProperty(self, prop, value)
    local events = rawget(self, "_events")
    if not events then
        return
    end
    local event = events["__prop_" .. prop]
    if event then
        event:_fire(value)
    end
    local changed = events.Changed
    if changed then
        changed:_fire(prop)
    end
end

local function attachChild(parent, child)
    local children = rawget(parent, "_children")
    for _, existing in ipairs(children) do
        if existing == child then
            return
        end
    end
    children[#children + 1] = child
    parent:_fireChildAdded(child)
end

local function detachChild(parent, child)
    local children = rawget(parent, "_children")
    for i = #children, 1, -1 do
        if children[i] == child then
            table.remove(children, i)
            break
        end
    end
end

local function setParent(self, newParent)
    local oldParent = rawget(self, "_parent")
    if oldParent == newParent then
        return
    end
    if oldParent then
        detachChild(oldParent, self)
    end
    rawset(self, "_parent", newParent)
    if newParent then
        attachChild(newParent, self)
    end
    fireProperty(self, "Parent", newParent)
end

local InstanceMT = {}
InstanceMT.__index = function(self, key)
    if key == "ClassName" then
        return rawget(self, "_class")
    elseif key == "Name" then
        return rawget(self, "_props").Name
    elseif key == "Parent" then
        return rawget(self, "_parent")
    end
    local custom = rawget(self, "_methods")
    if custom and custom[key] ~= nil then
        return custom[key]
    end
    local method = InstanceMethods[key]
    if method then
        return method
    end
    if EVENT_NAMES[key] then
        return getEvent(self, key)
    end
    local props = rawget(self, "_props")
    if props[key] ~= nil then
        return props[key]
    end
    if key == "GetPropertyChangedSignal" then
        return function(_, prop)
            return getEvent(self, "__prop_" .. tostring(prop))
        end
    end
    if key == "_fireChildAdded" then
        return function(inst, child)
            local events = rawget(inst, "_events")
            local ev = events and events.ChildAdded
            if ev then
                ev:_fire(child)
            end
        end
    end
    return nil
end
InstanceMT.__newindex = function(self, key, value)
    if key == "Parent" then
        setParent(self, value)
        return
    end
    local props = rawget(self, "_props")
    props[key] = value
    fireProperty(self, key, value)
end
InstanceMT.__tostring = function(self)
    return rawget(self, "_class") .. "(" .. tostring(rawget(self, "_props").Name) .. ")"
end

local function createInstance(className)
    local props = {}
    local instance = setmetatable({
        _class = className,
        _props = props,
        _children = {},
        _events = {},
        _parent = nil,
        _destroyed = false,
        _methods = {},
    }, InstanceMT)
    props.Name = className
    if GUI_CLASSES[className] then
        props.Visible = true
        props.Position = newUDim2(0, 0, 0, 0)
        props.Size = newUDim2(0, 0, 0, 0)
        props.AbsoluteSize = newVector2(600, 400)
        props.AbsoluteWindowSize = newVector2(600, 400)
        props.AbsoluteContentSize = newVector2(0, 0)
        props.CanvasPosition = newVector2(0, 0)
        props.CanvasSize = newUDim2(0, 0, 0, 0)
        props.BackgroundTransparency = 0
        props.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
        props.BorderSizePixel = 1
        props.ZIndex = 1
        props.LayoutOrder = 0
        props.Rotation = 0
    end
    if TEXT_CLASSES[className] then
        props.Text = ""
        props.Font = Enum.Font.Gotham
        props.TextSize = 14
        props.TextColor3 = Color3.fromRGB(0, 0, 0)
        props.RichText = false
        props.TextWrapped = false
        props.TextEditable = true
        props.TextTruncate = Enum.TextTruncate.None
        props.TextXAlignment = Enum.TextXAlignment.Left
        props.TextYAlignment = Enum.TextYAlignment.Center
        props.AutoButtonColor = BUTTON_CLASSES[className] == true
        props.Active = true
    end
    if className == "TextBox" then
        props.ClearTextOnFocus = false
        props.PlaceholderText = ""
        props.PlaceholderColor3 = Color3.fromRGB(120, 120, 120)
        props.MultiLine = false
    end
    if className == "UIListLayout" or className == "UIGridLayout" then
        props.AbsoluteContentSize = newVector2(0, 0)
    end
    if className == "UIScale" then
        props.Scale = 1
    end
    return instance
end

M.Instance = { new = createInstance }
M.fire = function(instance, eventName, ...)
    local event = getEvent(instance, eventName)
    event:_fire(...)
end
M.fireEvent = M.fire

local Instance = M.Instance

-- HTTP bridge ------------------------------------------------------------------
local function shellQuote(value)
    return "'" .. tostring(value):gsub("'", "'\\''") .. "'"
end

M.httpDir = os.getenv("DERMO_MOCK_HTTP_DIR") or "/data/data/com.termux/files/usr/tmp/opencode/dermo_mock_http"
M.requests = {}
function M.request(options)
    options = options or {}
    local req = {
        method = options.Method or "GET",
        url = options.Url,
        headers = options.Headers or {},
        body = options.Body,
    }
    os.execute("mkdir -p " .. shellQuote(M.httpDir))
    local reqPath = M.httpDir .. "/req.json"
    local respPath = M.httpDir .. "/resp.json"
    local f = assert(io.open(reqPath, "w"))
    f:write(JSON.encode(req))
    f:close()
    os.remove(respPath)
    local ok, how, code = os.execute("python3 tests/http_bridge.py " .. shellQuote(M.httpDir))
    if not ok or (tonumber(code) or 0) ~= 0 then
        return { Success = false, StatusCode = 0, Body = "", StatusMessage = "http bridge failed: " .. tostring(how) .. " " .. tostring(code) }
    end
    local rf = io.open(respPath, "r")
    if not rf then
        return { Success = false, StatusCode = 0, Body = "", StatusMessage = "http bridge produced no response" }
    end
    local raw = rf:read("*a")
    rf:close()
    local response = JSON.decode(raw)
    M.requests[#M.requests + 1] = {
        method = req.method,
        url = req.url,
        status = response.StatusCode,
        body = req.body,
    }
    return response
end

function M.rawHttp(method, url, headers, body)
    return M.request({ Method = method, Url = url, Headers = headers or {}, Body = body })
end

-- Install ----------------------------------------------------------------------
function M.install(opts)
    opts = opts or {}
    Scheduler.now = 0
    Scheduler.threads = {}
    Scheduler.errors = {}
    M.requests = {}
    M.files = {}
    M.folders = {}
    M.coreGuiEnabledCalls = {}
    M.teleports = {}
    M.openedUrls = {}
    M.clipboard = nil
    M.httpRequests = {}

    local env = _G
    env.DermoApp = nil
    env.DermoForceServerUrl = opts.serverUrl or "http://127.0.0.1:9876"
    env.DermoMemoryConfig = {
        serverUrl = opts.serverUrl or "http://127.0.0.1:9876",
        replaceOriginal = true,
        autoexec = false,
        autoexecPath = "",
    }
    env.DermoWorkspace = nil

    env.task = task
    env.wait = task.wait
    env.spawn = task.spawn
    env.warn = function(...)
        local parts = {}
        for i = 1, select("#", ...) do
            parts[#parts + 1] = tostring(select(i, ...))
        end
        io.stderr:write(table.concat(parts, " ") .. "\n")
    end
    env.getgenv = function() return env end
    env.Instance = Instance
    env.UDim2 = UDim2
    env.UDim = UDim
    env.Vector2 = Vector2
    env.Color3 = Color3
    env.Enum = Enum
    env.typeof = function(value) return type(value) end
    env.request = M.request
    env.http_request = M.request

    env.writefile = function(path, content)
        M.files[path] = tostring(content)
    end
    env.readfile = function(path)
        local data = M.files[path]
        if data == nil then
            error("file not found: " .. tostring(path), 0)
        end
        return data
    end
    env.isfile = function(path)
        return M.files[path] ~= nil
    end
    env.delfile = function(path)
        if M.files[path] == nil then
            error("file not found: " .. tostring(path), 0)
        end
        M.files[path] = nil
    end
    env.makefolder = function(path)
        M.folders[path] = true
    end
    env.isfolder = function(path)
        if M.folders[path] then
            return true
        end
        if path:sub(-11) == "mockworkspace" then
            return true
        end
        return false
    end
    env.getworkspace = function() return "mockworkspace" end
    env.setclipboard = function(text) M.clipboard = tostring(text) end
    env.openbrowser = function(url)
        M.openedUrls[#M.openedUrls + 1] = tostring(url)
    end

    local services = {}
    local function makeService(className)
        local service = Instance.new(className)
        service.Name = className
        services[className] = service
        return service
    end

    local coreGui = makeService("CoreGui")
    M.coreGui = coreGui
    M.chatWindow = Instance.new("Frame")
    M.chatWindow.Name = "ChatWindow"
    M.chatWindow.Visible = true
    M.chatWindow.Parent = coreGui
    M.chatButton = Instance.new("ImageButton")
    M.chatButton.Name = "ChatButton"
    M.chatButton.Visible = true
    M.chatButton.Parent = coreGui

    local starterGui = makeService("StarterGui")
    starterGui._methods.SetCoreGuiEnabled = function(_, coreGuiType, enabled)
        M.coreGuiEnabledCalls[#M.coreGuiEnabledCalls + 1] = {
            type = coreGuiType,
            enabled = enabled == true,
        }
    end
    M.starterGui = starterGui

    local textChatService = makeService("TextChatService")
    M.textChatConfig = Instance.new("ChatWindowConfiguration")
    M.textChatConfig.Enabled = true
    textChatService.ChatWindowConfiguration = M.textChatConfig

    local players = makeService("Players")
    local player = Instance.new("Player")
    player.UserId = tonumber(opts.userId) or 1001
    player.Name = opts.username or "Alice"
    player.DisplayName = opts.displayName or "Алиса"
    local playerGui = Instance.new("PlayerGui")
    playerGui.Name = "PlayerGui"
    playerGui.Parent = player
    players.LocalPlayer = player
    M.player = player

    local userInputService = makeService("UserInputService")
    userInputService._methods.GetMouseLocation = function()
        return newVector2(360, 240)
    end
    M.userInputService = userInputService

    local teleportService = makeService("TeleportService")
    teleportService._methods.Teleport = function(_, placeId, teleportPlayer)
        M.teleports[#M.teleports + 1] = {
            method = "Teleport",
            placeId = placeId,
            player = teleportPlayer,
        }
    end
    teleportService._methods.TeleportToPlaceInstance = function(_, placeId, jobId, teleportPlayer)
        M.teleports[#M.teleports + 1] = {
            method = "TeleportToPlaceInstance",
            placeId = placeId,
            jobId = jobId,
            player = teleportPlayer,
        }
    end
    M.teleportService = teleportService

    local guiService = makeService("GuiService")
    guiService._methods.OpenBrowserWindow = function(_, url)
        M.openedUrls[#M.openedUrls + 1] = tostring(url)
        return true
    end
    M.guiService = guiService

    local workspaceObj = Instance.new("Workspace")
    workspaceObj.Name = "Workspace"
    local camera = Instance.new("Camera")
    camera.Name = "Camera"
    camera.ViewportSize = newVector2(1280, 720)
    camera.Parent = workspaceObj
    workspaceObj.CurrentCamera = camera
    services.Workspace = workspaceObj
    M.workspace = workspaceObj
    M.camera = camera

    local gameObj = {
        PlaceId = tonumber(opts.placeId) or 10,
        JobId = opts.jobId or "job-client",
        _services = services,
        HttpGetAsync = function() error("game HTTP disabled in mock", 0) end,
    }
    function gameObj:GetService(name)
        local service = self._services[name]
        if not service then
            error("Unknown service: " .. tostring(name), 0)
        end
        return service
    end
    M.game = gameObj
    M.services = services
    env.game = gameObj
    env.workspace = workspaceObj
    env.gethui = function() return coreGui end

    return M
end

return M
