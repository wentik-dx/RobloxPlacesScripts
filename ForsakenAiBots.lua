local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local LocalPlayer = Players.LocalPlayer
assert(RunService:IsClient() and LocalPlayer, "Forsaken Autopilot must run on the client.")

local env = _G
if type(getgenv) == "function" then
    local ok, value = pcall(getgenv)
    if ok and type(value) == "table" then env = value end
end
if env.ForsakenAutopilot and type(env.ForsakenAutopilot.Destroy) == "function" then
    pcall(function() env.ForsakenAutopilot:Destroy() end)
end

local Bot = {Enabled = false, Destroyed = false, State = "DISABLED", LastNotice = "Ready. Enable when a round starts."}
env.ForsakenAutopilot = Bot
local Settings = {
    AutoServerHop = false,
    AutoReconnect = true,
    ServerHopMinutes = 30,
    AutoLowPlayerHop = false,
    LowPlayerHopThreshold = 1,
    PrioritizeSupports = true,
    AutoJaneQuests = false,
    AutoSwitchMaxSurvivor = false,
    AutoSwitchMaxKiller = false,
    AutoLowestSurvivor = false,
    AutoLowestKiller = false,
    BaseSurvivor = "",
    BaseKiller = "",
    NextSurvivor = "",
    NextKiller = "",
    AutoCandy = false,
    AutoPumpkins = false,
    FocusHalloweenTiers = false,
    AutoHalloweenGeneralQuests = false,
    GraffitiMinSpacing = 45,
    FunnyEmotes = false,
    AutoHookKeys = true,
    CandyRadius = 28,
    KillerCandyRadius = 10,
    PumpkinRadius = 14,
    Objectives = true,
    Abilities = true,
    CharacterCombos = true,
    DodgeAttacks = true,
    Items = true,
    AssistAllies = true,
    AssistMinHealth = 0.6,
    AssistMinStaminaMargin = 15,
    AssistWindow = 5,
    AssistRest = 10,
    AssistGuardTime = 18,
    AvoidKiller = true,
    RequireThreat = true,
    Jump = true,
    AllowDrops = true,
    MaxDropHeight = 80,
    EmergencySprint = true,
    Reserve = 25,
    Resume = 42,
    KillerReserve = 5,
    KillerResume = 95,
    VeeronicaReserve = 40,
    VeeronicaResume = 50,
    EmergencyDistance = 12,
    LongSprintDistance = 40,
    DetectionDistance = 62,
    ContactDistance = 18,
    RoamMinDistance = 50,
    RoamMaxDistance = 100,
    BackupMinDistance = 100,
    BackupMaxDistance = 150,
    CornerReactionTime = 0.75,
    SafeDistance = 80,
    FleeMultiplier = 1.5,
    MinFleeTime = 6,
    Language = "en",
    LobbyIdle = false,
    Difficulty = "bro",
    Preset = "default",
    SprintBias = 1,
    Aggression = 0.65,
    PredictStrength = 0.75,
    DodgeSkill = 0.8,
    ResourceCare = 0.85,
    CamoEmoteChance = 0.35,
    EmotionMode = "normal",
    KontraEnabled = true,
    NoWaste = true,
    MinHealHP = 0.45,
    ItemReserve = 1,
    ReactionScale = 1.0,
    DashboardEnabled = true,
    StartupMenuEnabled = true,
}
Bot.Settings = Settings
local connections = {}
local function connect(signal, callback)
    local c = signal:Connect(callback)
    table.insert(connections, c)
    return c
end
local function notify(message)
    Bot.LastNotice = tostring(message):lower()
end

local Input = {held = {}, backends = {}, virtual = nil, manager = nil}
pcall(function() Input.virtual = UserInputService:CreateVirtualInput() end)
pcall(function() Input.manager = game:GetService("VirtualInputManager") end)
function Input:SetKey(key, down)
    if self.held[key] == down then return true end
    local function send(backend)
        if backend == "virtual" then
            self.virtual:SendKey(down, key, false)
        elseif backend == "manager" then
            self.manager:SendKeyEvent(down, key, false, game)
        elseif backend == "host" then
            local special = {LeftShift = 0xA0, RightShift = 0xA1, LeftControl = 0xA2, RightControl = 0xA3, LeftAlt = 0xA4, RightAlt = 0xA5, Space = 0x20, Return = 0x0D}
            local code = special[key.Name]
            if not code and #key.Name == 1 then code = string.byte(key.Name:upper()) end
            local f = tonumber(key.Name:match("^F(%d+)$"))
            if not code and f and f >= 1 and f <= 24 then code = 0x6F + f end
            assert(code, "Unsupported host input key")
            if down then keypress(code) else keyrelease(code) end
        end
    end
    local backend = self.backends[key]
    if backend then
        local ok = pcall(send, backend)
        if ok then self.held[key] = down; return true end
    end
    local available = {}
    if self.virtual then table.insert(available, "virtual") end
    if self.manager then table.insert(available, "manager") end
    if type(keypress) == "function" and type(keyrelease) == "function" then table.insert(available, "host") end
    for _, candidate in ipairs(available) do
        if pcall(send, candidate) then
            self.backends[key], self.held[key] = candidate, down
            return true
        end
    end
    return false
end
function Input:ReleaseAll()
    for key, down in pairs(self.held) do
        if down then self:SetKey(key, false) end
    end
end

local ctx = {
    player = LocalPlayer, settings = Settings, input = Input,
    ReplicatedStorage = ReplicatedStorage, notify = notify,
}
ctx.face = function(targetRoot, duration)
    if Bot.Enabled and Bot.Movement and Bot.Movement.Face then Bot.Movement:Face(targetRoot, duration) end
end
ctx.getMovement = function() return Bot.Movement end
ctx.cameraAim = function(target, duration)
    if Bot.Enabled and Bot.Movement and Bot.Movement.AimCamera then Bot.Movement:AimCamera(target, duration) end
end
ctx.attackFace = function(target, duration, predictor, options)
    if Bot.Enabled and Bot.Movement then return Bot.Movement:LockAim(target, duration, predictor, options) end
end
ctx.clearAttackFace = function()
    if Bot.Movement then Bot.Movement:ClearAttackAim() end
end

do
    local clicks = setmetatable({}, {__mode = "k"})
    local promptAction
    local keyOwners = {}
    ctx.setInteractionKey = function(key, down, owner)
        if down then
            if keyOwners[key] ~= owner and Input.held[key] then Input:SetKey(key, false) end
            if not Input:SetKey(key, true) then return false end
            keyOwners[key] = owner
            return true
        end
        if keyOwners[key] ~= owner then return false end
        keyOwners[key] = nil
        return Input:SetKey(key, false)
    end
    local function guiVisible(object)
        if not object or not object.Parent then return false end
        local cursor = object
        while cursor and cursor ~= game do
            if cursor:IsA("GuiObject") and not cursor.Visible then return false end
            if cursor:IsA("LayerCollector") and not cursor.Enabled then return false end
            cursor = cursor.Parent
        end
        return object.AbsoluteSize.X > 1 and object.AbsoluteSize.Y > 1
    end
    ctx.clickButton = function(button)
        if not Bot.Enabled or Bot.Destroyed or not button or not button:IsA("GuiButton") or not guiVisible(button) then return false end
        if button:GetAttribute("Disabled") == true or button:GetAttribute("Locked") == true then return false end
        local available, interactable = pcall(function() return button.Interactable end)
        if available and interactable == false then return false end
        if os.clock() < (clicks[button] or 0) then return false end
        clicks[button] = os.clock() + 0.65
        if type(getconnections) == "function" then
            for _, signal in ipairs({button.Activated, button.MouseButton1Click}) do
                local ok, listeners = pcall(getconnections, signal)
                if ok and type(listeners) == "table" then
                    local callbacks = {}
                    for _, listener in ipairs(listeners) do
                        local inspected, callback = pcall(function()
                            if listener.Enabled == false then return nil end
                            if type(listener.Function) == "function" then return listener.Function end
                            if type(listener.Fire) == "function" then return function() listener:Fire() end end
                        end)
                        if inspected and callback then table.insert(callbacks, callback) end
                    end
                    if #callbacks > 0 then
                        for _, callback in ipairs(callbacks) do
                            task.spawn(function()
                                if Bot.Enabled and not Bot.Destroyed and button.Parent then pcall(callback) end
                            end)
                        end
                        return true
                    end
                end
            end
        end
        local point = button.AbsolutePosition + button.AbsoluteSize * 0.5
        local collector = button:FindFirstAncestorWhichIsA("ScreenGui")
        if collector and not collector.IgnoreGuiInset then
            local ok, inset = pcall(function() return game:GetService("GuiService"):GetGuiInset() end)
            if ok then point += inset end
        end
        local camera = workspace.CurrentCamera
        if not camera or point.X < 0 or point.Y < 0 or point.X >= camera.ViewportSize.X or point.Y >= camera.ViewportSize.Y then return false end
        local playerGui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
        local ok, objects = pcall(function() return playerGui:GetGuiObjectsAtPosition(point.X, point.Y) end)
        if ok then
            for _, object in ipairs(objects) do
                if object == button or object:IsDescendantOf(button) then break end
                if object:IsA("GuiButton") or object.Active then return false end
            end
        end
        if Input.virtual then
            local pressed = pcall(function()
                Input.virtual:SendMousePosition(point)
                Input.virtual:SendMouseButton(point, Enum.UserInputType.MouseButton1, true)
            end)
            if pressed then
                task.delay(0.08, function() pcall(function() Input.virtual:SendMouseButton(point, Enum.UserInputType.MouseButton1, false) end) end)
                return true
            end
        end
        if Input.manager then
            local pressed = pcall(function() Input.manager:SendMouseButtonEvent(point.X, point.Y, 0, true, game, 0) end)
            if pressed then
                task.delay(0.08, function() pcall(function() Input.manager:SendMouseButtonEvent(point.X, point.Y, 0, false, game, 0) end) end)
                return true
            end
        end
        return false
    end
    local function promptPoint(prompt)
        local object = prompt and prompt.Parent
        if not object then return nil end
        if object:IsA("Attachment") then return object.WorldPosition end
        if object:IsA("BasePart") then return object.Position end
        if object:IsA("Model") then return object:GetPivot().Position end
        return nil
    end
    ctx.releaseInteraction = function(expectedPrompt)
        local action = promptAction
        if expectedPrompt and (not action or action.prompt ~= expectedPrompt) then return end
        promptAction = nil
        if not action then return end
        if action.key then ctx.setInteractionKey(action.key, false, action)
        else pcall(function() action.prompt:InputHoldEnd() end) end
        if action.focus and ctx.releasePickupFocus then ctx.releasePickupFocus(action.focus) end
    end
    ctx.interactPrompt = function(prompt, sense)
        if not Bot.Enabled or Bot.Destroyed or not prompt or not prompt:IsA("ProximityPrompt") or not prompt.Enabled then return false end
        if not sense or not sense.root or sense.character ~= LocalPlayer.Character or sense.humanoid.Health <= 0 then return false end
        local point = promptPoint(prompt)
        local limit = math.max(0, prompt.MaxActivationDistance - 0.4)
        if not point or (point - sense.root.Position).Magnitude > limit then return false end
        if prompt.RequiresLineOfSight then
            local params = RaycastParams.new()
            params.FilterType = Enum.RaycastFilterType.Exclude
            params.RespectCanCollide = true
            params.FilterDescendantsInstances = {sense.character, prompt.Parent}
            if workspace:Raycast(sense.root.Position, point - sense.root.Position, params) then return false end
        end
        local pickupRoot
        local actionText = tostring(prompt.ActionText):lower()
        if actionText:find("collect", 1, true) or actionText:find("pick", 1, true) then
            local parent = prompt.Parent
            pickupRoot = parent:IsA("Attachment") and parent.Parent or parent
            if pickupRoot:IsA("Model") then pickupRoot = pickupRoot.PrimaryPart end
            if pickupRoot and pickupRoot:IsA("BasePart") and ctx.focusPickup then
                ctx.focusPickup(pickupRoot)
                if ctx.pickupVisible and not ctx.pickupVisible(pickupRoot) then return false end
            else pickupRoot = nil end
        end
        if promptAction then return promptAction.prompt == prompt end
        local action = {prompt = prompt, character = sense.character, root = sense.root, focus = pickupRoot}
        local accepted = pcall(function() prompt:InputHoldBegin() end)
        if not accepted then
            local key = prompt.KeyboardKeyCode
            if key == Enum.KeyCode.Unknown then key = Enum.KeyCode.F end
            if not ctx.setInteractionKey(key, true, action) then return false end
            action.key = key
        end
        promptAction = action
        task.spawn(function()
            local finish = os.clock() + math.max(0.12, prompt.HoldDuration + 0.08)
            repeat
                task.wait(0.05)
                local currentPoint = prompt.Parent and promptPoint(prompt)
                if promptAction ~= action then return end
                if not Bot.Enabled or Bot.Destroyed or LocalPlayer.Character ~= action.character or not action.root.Parent
                    or not prompt.Enabled or not currentPoint or (currentPoint - action.root.Position).Magnitude > prompt.MaxActivationDistance then break end
            until os.clock() >= finish
            if promptAction == action then ctx.releaseInteraction() end
        end)
        return true
    end
    ctx.getProgression = function() return Bot.Progression end
    ctx.isEnabled = function() return Bot.Enabled and not Bot.Destroyed end
end

do
    local function rootValid(root)
        return typeof(root) == "Instance" and root:IsA("BasePart") and root.Parent ~= nil
            and root:IsDescendantOf(workspace)
    end
    ctx.focusPickup = function(root)
        local movement = Bot.Movement
        if not Bot.Enabled or Bot.Destroyed or not movement or not rootValid(root) then return false end
        movement.pickupCameraTarget = root
        movement.pickupCameraUntil = os.clock() + 0.55
        return true
    end
    ctx.releasePickupFocus = function(expectedRoot)
        local movement = Bot.Movement
        if not movement or expectedRoot and movement.pickupCameraTarget ~= expectedRoot then return end
        movement.pickupCameraTarget, movement.pickupCameraUntil = nil, nil
    end
    ctx.pickupVisible = function(root)
        if not Bot.Enabled or Bot.Destroyed or not rootValid(root) then return false end
        local camera = workspace.CurrentCamera
        if not camera then return false end
        local point, onScreen = camera:WorldToViewportPoint(root.Position)
        if not onScreen or point.Z <= 0 then return false end
        local params = RaycastParams.new()
        params.FilterType = Enum.RaycastFilterType.Exclude
        params.RespectCanCollide = true
        local excluded = {root}
        if LocalPlayer.Character then table.insert(excluded, LocalPlayer.Character) end
        params.FilterDescendantsInstances = excluded
        local delta = root.Position - camera.CFrame.Position
        if delta.Magnitude < 0.1 then return true end
        local hit = workspace:Raycast(camera.CFrame.Position, delta, params)
        if not hit then return true end
        local model = root.Parent
        if (model:IsA("Model") or model:IsA("Tool")) and model.Name ~= "Map" then
            return hit.Instance:IsDescendantOf(model)
        end
        return hit.Instance == root
    end
end

ctx.env = env
ctx.placeId = game.PlaceId
ctx.getBot = function() return Bot end
ctx.sourceCachePath = "cakemix_macro_" .. tostring(game.PlaceId) .. "_halloween.lua"
ctx.sourceCacheToken = "cakemix_packed_baa7503c5dff48003dc5dd7aab9ed6554026c47aac44a367026e62ca0e207150"
ctx.preferencesPath = "cakemix_macro/settings_" .. tostring(game.PlaceId) .. "_" .. tostring(LocalPlayer.UserId) .. "_halloween.json"
local function createPreferences(ctx)
    local adapter = {}
    local settings = ctx.settings
    local environment = ctx.env or _G
    if not ctx.env and type(getgenv) == "function" then
        local ok, value = pcall(getgenv)
        if ok and type(value) == "table" then environment = value end
    end
    local function capability(name, fallback)
        local value = type(environment) == "table" and environment[name]
        return type(value) == "function" and value or type(fallback) == "function" and fallback or nil
    end
    local read, write = capability("readfile", readfile), capability("writefile", writefile)
    local exists, mkdir = capability("isfile", isfile), capability("makefolder", makefolder)
    local folderExists = capability("isfolder", isfolder)
    local http = ctx.http
    if not http then pcall(function() http = game:GetService("HttpService") end) end
    local place = tonumber(ctx.placeId) or game.PlaceId
    local user = ctx.player and ctx.player.UserId or 0
    local path = ctx.preferencesPath or ("cakemix_macro/settings_%s_%s.json"):format(tostring(place), tostring(user))
    local backupPath = path .. ".backup"
    local bounds = {
        AssistMinHealth = {0, 1}, AssistMinStaminaMargin = {0, 100}, AssistWindow = {0.1, 60},
        AssistRest = {0, 300}, AssistGuardTime = {0, 300}, MaxDropHeight = {0, 200},
        Reserve = {5, 65}, Resume = {0, 100}, KillerReserve = {5, 65}, KillerResume = {90, 100},
        VeeronicaReserve = {0, 100}, VeeronicaResume = {0, 100}, GraffitiMinSpacing = {15, 120}, EmergencyDistance = {0, 200},
        LongSprintDistance = {0, 500}, DetectionDistance = {0, 500}, ContactDistance = {0, 200},
        RoamMinDistance = {0, 2000}, RoamMaxDistance = {0, 2000}, BackupMinDistance = {0, 2000},
        BackupMaxDistance = {0, 2000}, CornerReactionTime = {0.05, 5}, SafeDistance = {5, 1000},
        FleeMultiplier = {0.1, 10}, MinFleeTime = {0, 120}, CandyRadius = {1, 100},
        KillerCandyRadius = {1, 30}, PumpkinRadius = {1, 40}, ServerHopMinutes = {10, 60}, LowPlayerHopThreshold = {1, 3},
        SprintBias = {0.25, 3}, Aggression = {0, 1}, PredictStrength = {0, 1},
        DodgeSkill = {0, 1}, ResourceCare = {0, 1}, CamoEmoteChance = {0, 1},
        MinHealHP = {0, 1}, ItemReserve = {0, 10}, ReactionScale = {0.25, 2},
    }
    local function copy(value, depth)
        if type(value) ~= "table" then return value end
        if (depth or 0) >= 6 then return nil end
        local result = {}
        for key, child in pairs(value) do
            if type(key) == "string" or type(key) == "number" then result[key] = copy(child, (depth or 0) + 1) end
        end
        return result
    end
    local defaults = copy(settings)
    local function validate(value, default, key, depth)
        local kind = type(default)
        if kind == "number" then
            if type(value) ~= "number" or value ~= value or math.abs(value) == math.huge then return default end
            local range = bounds[key]
            value = math.clamp(value, range and range[1] or -1000000, range and range[2] or 1000000)
            if key == "ServerHopMinutes" or key == "LowPlayerHopThreshold" then value = math.floor(value + 0.5) end
            return value
        elseif kind == "boolean" then
            if type(value) == "boolean" then return value end
            return default
        elseif kind == "string" then
            return type(value) == "string" and #value <= 128 and not value:find("%z") and value or default
        elseif kind == "table" and depth < 6 then
            local result = {}
            for childKey, child in pairs(default) do
                local saved
                if type(value) == "table" then saved = value[childKey] end
                result[childKey] = validate(saved, child, childKey, depth + 1)
            end
            return result
        end
        return nil
    end
    local function snapshot(values)
        local result = {}
        for key, default in pairs(defaults) do
            local saved
            if type(values) == "table" then saved = values[key] end
            result[key] = validate(saved, default, key, 0)
        end
        if result.Resume and result.Reserve then result.Resume = math.max(result.Resume, math.min(100, result.Reserve + 1)) end
        if result.KillerResume and result.KillerReserve then result.KillerResume = math.max(result.KillerResume, result.KillerReserve + 1) end
        if result.VeeronicaResume and result.VeeronicaReserve then result.VeeronicaResume = math.max(result.VeeronicaResume, math.min(100, result.VeeronicaReserve + 1)) end
        if result.RoamMinDistance and result.RoamMaxDistance then result.RoamMaxDistance = math.max(result.RoamMinDistance, result.RoamMaxDistance) end
        if result.BackupMinDistance and result.BackupMaxDistance then result.BackupMaxDistance = math.max(result.BackupMinDistance, result.BackupMaxDistance) end
        return result
    end
    local function same(a, b)
        if type(a) ~= type(b) then return false end
        if type(a) ~= "table" then return a == b end
        for key, value in pairs(a) do if not same(value, b[key]) then return false end end
        for key in pairs(b) do if a[key] == nil then return false end end
        return true
    end
    local destroyed, loaded, blocked, needsRepair = false, false, false, false
    local status, lastSaved, lastSeen, dirtyAt, firstDirty, nextCheck, retryAt = "", nil, nil, nil, nil, 0, 0
    local function available()
        if not http or type(http.JSONDecode) ~= "function" or type(http.JSONEncode) ~= "function" then return false, "settings json is unavailable" end
        if not read or not write then return false, "saving is unavailable in this executor" end
        return true
    end
    local function decode(text)
        if type(text) ~= "string" or #text > 131072 then return nil end
        local ok, data = pcall(http.JSONDecode, http, text)
        if not ok or type(data) ~= "table" then return nil end
        local version = data.Version or data.version
        if version ~= nil and (type(version) ~= "number" or version < 0 or version % 1 ~= 0) then return nil end
        if version and version > 2 then return nil, "newer" end
        if data.PlaceId ~= nil and data.PlaceId ~= place or data.UserId ~= nil and data.UserId ~= user then return nil, "other" end
        local values = data.Settings or data.settings or data
        if type(values) ~= "table" then return nil end
        if values.AutoServerHop == nil and type(values.ServerHopEnabled) == "boolean" then
            values = copy(values)
            values.AutoServerHop = values.ServerHopEnabled
        end
        return snapshot(values)
    end
    local function readPath(file)
        if exists then
            local ok, present = pcall(exists, file)
            if not ok or not present then return nil, "missing" end
        end
        local ok, content = pcall(read, file)
        if not ok then return nil, "missing" end
        local values, reason = decode(content)
        return values, reason or (values and "valid" or "invalid")
    end
    function adapter:Load()
        if loaded or destroyed then return loaded end
        loaded = true
        local ok, reason = available()
        if not ok then
            status = reason
            if not read or not http or type(http.JSONDecode) ~= "function" then lastSeen = snapshot(settings); return false end
        end
        local values, state = readPath(path)
        if state == "newer" or state == "other" then
            blocked = true
            status = state == "newer" and "saved settings use a newer version" or "saved settings belong to another player or place"
        elseif not values then
            local backup = readPath(backupPath)
            values = backup
            needsRepair = backup ~= nil
            if state == "invalid" then status = backup and "recovered saved settings" or "invalid saved settings were reset" end
        end
        if values then
            for key, value in pairs(values) do settings[key] = copy(value) end
            lastSaved = copy(values)
        end
        lastSeen = snapshot(settings)
        if (not lastSaved or needsRepair) and not blocked then dirtyAt, firstDirty = os.clock(), os.clock() end
        return values ~= nil
    end
    local function prepareFolder()
        local directory = path:match("^(.*)/[^/]+$")
        if not directory or directory == "" then return true end
        if folderExists then
            local ok, present = pcall(folderExists, directory)
            if ok and present then return true end
        end
        if not mkdir then return true end
        local ok = pcall(mkdir, directory)
        if not ok and folderExists then
            local checked, present = pcall(folderExists, directory)
            return checked and present
        end
        return ok
    end
    function adapter:SaveNow()
        if destroyed or blocked then return false end
        if not loaded then self:Load() end
        if blocked then return false end
        local ok, reason = available()
        if not ok then status = reason; return false end
        local values = snapshot(settings)
        if lastSaved and same(values, lastSaved) and not needsRepair then return true end
        local encoded, text = pcall(http.JSONEncode, http, {Version = 2, PlaceId = place, UserId = user, Settings = values})
        if not encoded or type(text) ~= "string" or #text > 131072 then status = "settings could not be encoded"; retryAt = os.clock() + 10; return false end
        if not prepareFolder() then status = "settings folder could not be created"; retryAt = os.clock() + 10; return false end
        local saved, result = pcall(write, path, text)
        local checked, content = false, nil
        if saved and result ~= false then checked, content = pcall(read, path) end
        if not saved or result == false or not checked or content ~= text then status = "settings could not be saved"; retryAt = os.clock() + 10; return false end
        pcall(write, backupPath, text)
        needsRepair = false
        lastSaved, lastSeen, dirtyAt, firstDirty, status = copy(values), copy(values), nil, nil, ""
        return true
    end
    function adapter:Tick()
        if destroyed then return end
        if not loaded then self:Load() end
        local now = os.clock()
        if now < nextCheck then return end
        nextCheck = now + 0.35
        local values = snapshot(settings)
        if not lastSeen or not same(values, lastSeen) then
            lastSeen, dirtyAt, firstDirty = values, now, firstDirty or now
        end
        if dirtyAt and now >= retryAt and (now - dirtyAt >= 0.9 or now - firstDirty >= 5) then self:SaveNow() end
    end
    function adapter:GetStatus()
        if not loaded then self:Load() end
        return status
    end
    function adapter:GetSnapshot()
        return snapshot(settings)
    end
    function adapter:GetPath()
        return path
    end
    function adapter:Destroy()
        if destroyed then return end
        self:SaveNow()
        destroyed = true
    end
    return adapter
end

local function createDisconnectMonitor(ctx)
    local monitor = {}
    local gui, core = ctx.guiService, ctx.coreGui
    if not gui then pcall(function() gui = game:GetService("GuiService") end) end
    if not core then pcall(function() core = game:GetService("CoreGui") end) end
    local allowed = {
        DisconnectConnectionLost = true,
        DisconnectTimeout = true,
        DisconnectRaknetErrors = true,
        NoStreamData = true,
        ConnectionAttemptFailed = true,
    }
    local byCode, links = {}, {}
    pcall(function()
        for _, item in ipairs(Enum.ConnectionError:GetEnumItems()) do byCode[item.Value] = item.Name end
    end)
    local stopped, nextScan, state, reason, accessible = false, 0, "clear", "", false
    local function errorName(value)
        if type(value) == "number" then return byCode[value], value end
        local ok, name, code = pcall(function() return value.Name, value.Value end)
        if ok and type(name) == "string" then return name, code end
        if type(value) == "string" then return value:match("([^%.]+)$") end
        return nil
    end
    local function classify(name, text)
        text = type(text) == "string" and text:lower() or ""
        for _, word in ipairs({"kicked", "banned", "moderation", "unexpected client", "security", "unauthorized",
            "unauthorised", "not authorized", "not authorised", "permission", "different device", "another device",
            "account launched", "parental", "age verification", "age check", "restricted", "exploit", "cheating"}) do
            if text:find(word, 1, true) then return "blocked", "this disconnect needs manual attention" end
        end
        if name and name ~= "OK" and name ~= "Unknown" then
            if allowed[name] then return "recover", "connection lost or timed out" end
            if name:sub(1, 8) == "Teleport" then return "clear", "" end
            return "blocked", "this disconnect is not an ordinary connection failure"
        end
        if text:find("teleport failed", 1, true) or text:find("teleport failure", 1, true) then return "clear", "" end
        local code = tonumber(text:match("error%s*code%s*:%s*(%d+)"))
        if code then
            local codeName = byCode[code]
            if codeName and allowed[codeName] then return "recover", "connection lost or timed out" end
            return "blocked", "unrecognized disconnect code; reconnect manually"
        end
        for _, phrase in ipairs({"lost connection to the game server", "connection to the server was lost",
            "connection timed out", "server has shut down", "server has shutdown", "check your internet connection"}) do
            if text:find(phrase, 1, true) then return "recover", "connection lost or server closed" end
        end
        if text ~= "" then return "blocked", "unrecognized disconnect; reconnect manually" end
        return "clear", ""
    end
    local function visible(object)
        local node = object
        while node and node ~= core do
            if node:IsA("GuiObject") and not node.Visible then return false end
            if node:IsA("ScreenGui") and not node.Enabled then return false end
            node = node.Parent
        end
        return object.Parent ~= nil
    end
    local function promptText()
        if not core then return "", false end
        local ok, text = pcall(function()
            local root = core:FindFirstChild("RobloxPromptGui")
            if not root then return "" end
            for index, object in ipairs(root:GetDescendants()) do
                if index > 400 then break end
                if object.Name == "ErrorPrompt" and object:IsA("GuiObject") and visible(object) then
                    local parts = {}
                    for childIndex, child in ipairs(object:GetDescendants()) do
                        if childIndex > 100 then break end
                        if child:IsA("TextLabel") and visible(child) then
                            parts[#parts + 1] = tostring(child.Text):sub(1, 2048)
                        end
                    end
                    return table.concat(parts, " ")
                end
            end
            return ""
        end)
        return ok and text or "", ok
    end
    function monitor:Read(force)
        if stopped then return "unavailable", "disconnect detection stopped" end
        if not force and os.clock() < nextScan then return state, reason end
        nextScan = os.clock() + 1
        local name, value, readable = nil, nil, false
        if gui then
            local ok, result = pcall(function() return gui:GetErrorCode() end)
            if ok then
                name, value = errorName(result)
                readable = name ~= nil or type(value) == "number"
            end
        end
        local text, promptReadable = promptText()
        accessible = readable or promptReadable
        if text == "" and name and name ~= "OK" and name ~= "Unknown" and gui then
            local ok, message = pcall(function() return gui:GetErrorMessage() end)
            if ok and type(message) == "string" then text = message:sub(1, 4096) end
        end
        if readable and value and value ~= 0 and not name then
            state, reason = "blocked", "unrecognized disconnect code; reconnect manually"
        elseif accessible then
            state, reason = classify(name, text)
        else
            state, reason = "unavailable", "disconnect detection is unavailable in this executor"
        end
        return state, reason
    end
    if gui then
        for _, name in ipairs({"UiMessageChanged", "ErrorMessageChanged"}) do
            pcall(function()
                links[#links + 1] = gui[name]:Connect(function() nextScan = 0 end)
            end)
        end
    end
    function monitor:Destroy()
        stopped = true
        for _, link in ipairs(links) do pcall(function() link:Disconnect() end) end
        links = {}
    end
    return monitor
end

local function createServerHop(ctx)
    local adapter = {}
    local disconnectMonitor = createDisconnectMonitor(ctx)
    local disconnected, recoveryThread, externalTeleportUntil = false, nil, 0
    local recovery = {active = false, halted = false, blocked = false, attempts = 0,
        nextAt = nil, started = 0, resume = nil, observed = ctx.settings.AutoReconnect, message = ""}
    local settings, player = ctx.settings, ctx.player
    local world = ctx.world or workspace
    local replicated = ctx.ReplicatedStorage or game:GetService("ReplicatedStorage")
    local players = ctx.players or game:GetService("Players")
    local environment = ctx.env or _G
    if not ctx.env and type(getgenv) == "function" then
        local ok, value = pcall(getgenv)
        if ok and type(value) == "table" then environment = value end
    end
    local function capability(name, fallback)
        local value = type(environment) == "table" and environment[name]
        return type(value) == "function" and value or type(fallback) == "function" and fallback or nil
    end
    local function variant(name, field, fallback)
        local container = type(environment) == "table" and environment[name] or fallback
        return type(container) == "table" and type(container[field]) == "function" and container[field] or nil
    end
    local read, write = capability("readfile", readfile), capability("writefile", writefile)
    local exists, compile = capability("isfile", isfile), capability("loadstring", loadstring)
    local queue = capability("queue_on_teleport", queue_on_teleport) or capability("queueonteleport", queueonteleport)
        or variant("syn", "queue_on_teleport", syn) or variant("fluxus", "queue_on_teleport", fluxus)
        or variant("syn", "queueonteleport", syn) or variant("fluxus", "queueonteleport", fluxus)
    local request = capability("request", request) or capability("http_request", http_request)
        or variant("syn", "request", syn) or variant("http", "request", http)
    local json, teleport = ctx.http, ctx.teleportService
    if not json then pcall(function() json = game:GetService("HttpService") end) end
    if not teleport then pcall(function() teleport = game:GetService("TeleportService") end) end
    local httpGet
    pcall(function() if type(game.HttpGet) == "function" then httpGet = game.HttpGet end end)
    local place, job = tonumber(ctx.placeId) or game.PlaceId, tostring(game.JobId)
    local path, sourceToken = ctx.sourceCachePath, ctx.sourceCacheToken
    local handoffPath = type(path) == "string" and path .. ".handoff.json" or nil
    local nonce = job .. ":" .. tostring(os.time()) .. ":" .. tostring(os.clock()) .. ":" .. tostring(math.random(1, 1000000000))
    local destroyed, queued, operation, sequence = false, false, nil, 0
    local status, statusUntil, reloadIssue, nextDue, observedAuto, observedMinutes = "", 0, "", nil, false, nil
    local automaticAttempts, lastManual, cooldown, links, visited = 0, -math.huge, 0, {}, {[job] = math.huge}
    local function interval()
        local minutes = tonumber(settings.ServerHopMinutes)
        if not minutes or minutes ~= minutes or math.abs(minutes) == math.huge then minutes = 30 end
        return math.floor(math.clamp(minutes, 10, 60) + 0.5)
    end
    local observedLow, observedLimit, lowSince, lowReady = false, nil, nil, false
    local timerPending, nextAttempt, nextTick = false, 0, 0
    local safeSince, safeIdentity, previousHumanoid = nil, nil, nil
    local lastCount = nil
    local function playerLimit()
        local value = tonumber(settings.LowPlayerHopThreshold)
        if not value or value ~= value or math.abs(value) == math.huge then value = 1 end
        return math.floor(math.clamp(value, 1, 3) + 0.5)
    end
    local function population()
        local ok, list = pcall(players.GetPlayers, players)
        if not ok or type(list) ~= "table" then return nil end
        local count, present = 0, false
        for _, member in ipairs(list) do
            count = count + 1
            if member == player then present = true end
        end
        return present and count or nil
    end
    local function updateTriggers(now)
        local automatic, minutes = settings.AutoServerHop == true, interval()
        local low, limit = settings.AutoLowPlayerHop == true, playerLimit()
        settings.ServerHopMinutes, settings.LowPlayerHopThreshold = minutes, limit
        if automatic ~= observedAuto or minutes ~= observedMinutes then
            observedAuto, observedMinutes = automatic, minutes
            nextDue, timerPending = automatic and now + minutes * 60 or nil, false
            nextAttempt, automaticAttempts = 0, 0
        end
        if low ~= observedLow or limit ~= observedLimit then
            observedLow, observedLimit = low, limit
            lowSince, lowReady = nil, false
            nextAttempt, automaticAttempts = 0, 0
        end
        if automatic and nextDue and now >= nextDue then timerPending = true end
        if not automatic then timerPending, nextDue = false, nil end
        lastCount = low and population() or nil
        if low and lastCount and lastCount <= limit then
            lowSince = lowSince or now
            lowReady = now - lowSince >= 3
        else
            lowSince, lowReady = nil, false
        end
    end
    local function automaticReason()
        if timerPending and settings.AutoServerHop == true then return "timer ended" end
        if lowReady and settings.AutoLowPlayerHop == true then return "low player count" end
        return nil
    end
    local function rawSafety()
        local character = player and player.Character
        local humanoid = character and character:FindFirstChildOfClass("Humanoid")
        if humanoid then previousHumanoid = humanoid end
        if humanoid and humanoid.Health <= 0 then return true, "dead", character end
        if not character and previousHumanoid and previousHumanoid.Health <= 0 then
            return true, "dead", previousHumanoid
        end
        local actors = world:FindFirstChild("Players")
        if character and character.Parent and actors then
            for _, role in ipairs({"Survivors", "Killers"}) do
                local folder = actors:FindFirstChild(role)
                if folder and character:IsDescendantOf(folder) then return false, "in round" end
            end
            local spectating = actors:FindFirstChild("Spectating")
            if spectating and character:IsDescendantOf(spectating) then
                return true, "lobby", character
            end
        end
        local bot = ctx.getBot and ctx.getBot()
        local ability = bot and bot.Ability
        if character and ability and type(ability.GetActor) == "function" then
            local ok, actor = pcall(ability.GetActor, ability)
            if ok and actor and actor.Rig == character
                and (actor.ActorType == "Survivor" or actor.ActorType == "Killer") then
                return false, "in round"
            end
        end
        local timer = replicated:FindFirstChild("RoundTimer")
        if timer and timer:IsA("StringValue") then
            local phase = tostring(timer.Value):lower():gsub("^%s+", ""):gsub("%s+$", "")
            if phase == "round begins in:" or phase == "waiting for more players." then
                return true, "lobby", character or timer
            end
        end
        return false, "waiting for round state"
    end
    local function safeToLeave(now)
        local ok, safe, reason, identity = pcall(rawSafety)
        if not ok or not safe then safeSince, safeIdentity = nil, nil; return false end
        if reason == "dead" then return true end
        if safeIdentity ~= identity then safeIdentity, safeSince = identity, now end
        safeSince = safeSince or now
        return now - safeSince >= 0.75
    end
    local function preferences()
        if ctx.getPreferences then return ctx.getPreferences() end
        local bot = ctx.getBot and ctx.getBot()
        return bot and bot.Preferences
    end
    local function enabled()
        if ctx.isEnabled then
            local ok, value = pcall(ctx.isEnabled)
            return ok and value == true
        end
        local bot = ctx.getBot and ctx.getBot()
        return bot and bot.Enabled == true or false
    end
    local function cacheReady()
        if not queue then return false, "auto reload needs a teleport queue" end
        if not read or not write or not compile then return false, "auto reload needs file and loadstring support" end
        if not json or type(json.JSONDecode) ~= "function" or type(json.JSONEncode) ~= "function" then return false, "auto reload needs json support" end
        if type(path) ~= "string" or path == "" or type(sourceToken) ~= "string" or sourceToken == "" then return false, "auto reload source is unavailable" end
        if exists then
            local ok, present = pcall(exists, path)
            if not ok or not present then return false, "auto reload source was not saved" end
        end
        local ok, source = pcall(read, path)
        if not ok or type(source) ~= "string" or #source > 4194304 or not source:find(sourceToken, 1, true) then
            return false, "auto reload source does not match this script"
        end
        return true
    end
    local function saveHandoff(active)
        if destroyed and active then return false end
        if not write or not read or not handoffPath or not json then return false end
        local data = {Version = 1, PlaceId = place, UserId = player and player.UserId or 0,
            SourceToken = sourceToken, OriginJobId = job, Nonce = nonce, Active = active == true,
            Resume = active == true and ((recovery.active and recovery.resume == true) or (not recovery.active and enabled())),
            Reconnect = recovery.active == true, CreatedAt = os.time()}
        local ok, text = pcall(json.JSONEncode, json, data)
        if not ok or type(text) ~= "string" then return false end
        local saved, result = pcall(write, handoffPath, text)
        if not saved or result == false then return false end
        local checked, content = pcall(read, handoffPath)
        return checked and content == text
    end
    local function revoke()
        if not read or not write or not json or not handoffPath then return end
        local ok, content = pcall(read, handoffPath)
        if not ok or type(content) ~= "string" or #content > 8192 then return end
        local decoded, data = pcall(json.JSONDecode, json, content)
        if decoded and type(data) == "table" and data.Nonce == nonce then saveHandoff(false) end
    end
    local function stopRecovery(message)
        if recovery.halted and not recovery.active and recovery.message == message and not operation then return end
        recovery.active, recovery.halted, recovery.message = false, true, message
        recovery.nextAt = nil
        if operation and (operation.recovery or operation.phase == "search") then
            operation = nil
            sequence = sequence + 1
        end
        revoke()
    end
    local function recoveryFailed(message)
        recovery.message = message
        if recovery.attempts >= 8 or os.clock() - recovery.started >= 600 then
            stopRecovery("reconnect stopped after repeated failures; reconnect manually")
            return
        end
        recovery.nextAt = os.clock() + math.min(120, 5 * 2 ^ math.min(recovery.attempts, 5))
    end
    local function updateRecovery(now, force)
        local state, message = disconnectMonitor:Read(force)
        if state == "blocked" then
            disconnected = true
            recovery.blocked = true
            stopRecovery(message)
        elseif state == "recover" then
            if not disconnected then
                disconnected = true
                recovery.resume = enabled()
                local bot = ctx.getBot and ctx.getBot()
                if bot then
                    if bot.Movement then pcall(function() bot.Movement:Stop() end) end
                    if ctx.input then pcall(function() ctx.input:ReleaseAll() end) end
                    if ctx.releaseInteraction then pcall(ctx.releaseInteraction) end
                end
                if operation and operation.phase == "search" then
                    operation = nil
                    sequence = sequence + 1
                    revoke()
                end
            end
            if not recovery.blocked and not recovery.halted and not recovery.active
                and settings.AutoReconnect == true then
                recovery.active, recovery.started, recovery.attempts = true, now, 0
                recovery.nextAt, recovery.message = now + 5, "disconnected; reconnect queued"
            end
        elseif state == "unavailable" and not disconnected then
            recovery.message = message
        elseif not disconnected then
            recovery.message = ""
        end
        if settings.AutoReconnect ~= recovery.observed then
            local wasEnabled = recovery.observed
            recovery.observed = settings.AutoReconnect
            if settings.AutoReconnect ~= true then
                if recovery.active then stopRecovery("automatic reconnect is off") end
            elseif wasEnabled == false and not recovery.blocked then
                recovery.halted = false
                if disconnected then
                    recovery.active, recovery.started, recovery.attempts = true, now, 0
                    recovery.nextAt, recovery.message = now + 5, "disconnected; reconnect queued"
                end
            end
        end
        if recovery.active and (now - recovery.started >= 600 or recovery.attempts >= 8 and not operation) then
            stopRecovery("reconnect stopped after repeated failures; reconnect manually")
        end
        return disconnected
    end
    local function loader()
        return ("local expectedPlace, sourcePath, handoffPath, sourceToken = %s, %q, %q, %q\n"):format(tostring(place), path, handoffPath, sourceToken) .. [=[
if game.PlaceId ~= expectedPlace then return end
if not game:IsLoaded() then game.Loaded:Wait() end
if game.PlaceId ~= expectedPlace then return end
local environment = _G
if type(getgenv) == "function" then
    local ok, value = pcall(getgenv)
    if ok and type(value) == "table" then environment = value end
end
local read = type(environment.readfile) == "function" and environment.readfile or readfile
local write = type(environment.writefile) == "function" and environment.writefile or writefile
local compile = type(environment.loadstring) == "function" and environment.loadstring or loadstring
if type(read) ~= "function" or type(write) ~= "function" or type(compile) ~= "function" then return end
local json = game:GetService("HttpService")
local ok, text = pcall(read, handoffPath)
if not ok or type(text) ~= "string" or #text > 8192 then return end
local decoded, data = pcall(json.JSONDecode, json, text)
if not decoded or type(data) ~= "table" or data.Version ~= 1 or data.Active ~= true
    or data.PlaceId ~= expectedPlace or data.SourceToken ~= sourceToken or type(data.Nonce) ~= "string"
    or (data.OriginJobId == game.JobId and data.Reconnect ~= true) or type(data.CreatedAt) ~= "number"
    or os.time() - data.CreatedAt < 0 or os.time() - data.CreatedAt > 600 then return end
local players = game:GetService("Players")
local player = players.LocalPlayer
local waitUntil = os.clock() + 30
while not player and os.clock() < waitUntil do
    task.wait(0.1)
    player = players.LocalPlayer
end
if not player or player.UserId ~= data.UserId then return end
local marker = "CakeMixLoadedTeleport_" .. data.Nonce
if environment[marker] then return end
local readOk, source = pcall(read, sourcePath)
if not readOk or type(source) ~= "string" or #source > 4194304 or not source:find(sourceToken, 1, true) then return end
local compiled, chunk = pcall(compile, source, "cakemix_macro")
if not compiled or type(chunk) ~= "function" then return end
environment[marker] = true
data.Active = false
local encoded, consumed = pcall(json.JSONEncode, json, data)
if encoded then pcall(write, handoffPath, consumed) end
local ran = pcall(chunk)
if ran and data.Resume == true then
    local bot = environment.ForsakenAutopilot
    if bot and not bot.Destroyed and type(bot.SetEnabled) == "function" then pcall(bot.SetEnabled, bot, true) end
end
]=]
    end
    local function prepareReload()
        if destroyed then return false end
        local ready, issue = cacheReady()
        if destroyed then return false end
        if not ready then reloadIssue = issue; return false end
        if not saveHandoff(true) then reloadIssue = "auto reload handoff could not be saved"; return false end
        if destroyed then revoke(); return false end
        if not queued then
            local ok, result = pcall(queue, loader())
            if not ok or result == false then
                revoke()
                reloadIssue = "teleport queue failed"
                return false
            end
            queued = true
        end
        if destroyed then revoke(); return false end
        reloadIssue = ""
        return true
    end
    local function valid(current)
        return not destroyed and operation == current and current.token == sequence and game.PlaceId == place
    end
    local function cancelSearch(current)
        if not valid(current) then return end
        operation = nil
        sequence = sequence + 1
        status, statusUntil = "", 0
        revoke()
    end
    local function guard(current)
        if not valid(current) then return false end
        updateRecovery(os.clock(), true)
        if current.recovery then
            if recovery.active and not recovery.blocked and settings.AutoReconnect == true then return true end
            cancelSearch(current)
            return false
        end
        if disconnected then cancelSearch(current); return false end
        if current.manual then return true end
        local now = os.clock()
        updateTriggers(now)
        if not automaticReason() or not safeToLeave(now) then
            cancelSearch(current)
            return false
        end
        return true
    end
    local function finish(current, message)
        if not valid(current) then return end
        operation = nil
        sequence = sequence + 1
        status, statusUntil = message, os.clock() + 12
        queued = false
        cooldown = os.clock() + 15
        revoke()
        if current.recovery then
            recoveryFailed(message)
        elseif current.manual then
            automaticAttempts = 0
            nextAttempt = os.clock() + 30
        else
            nextAttempt = os.clock() + math.min(300, 30 * 2 ^ math.min(math.max(0, automaticAttempts - 1), 4))
        end
    end
    local function fetch(url)
        local content
        if request then
            local ok, response = pcall(request, {Url = url, Method = "GET", Timeout = 10})
            if ok and type(response) == "table" then
                local code = tonumber(response.StatusCode or response.Status)
                if code and (code < 200 or code >= 300) then
                    return nil, code == 429 and "server list is busy; try again shortly" or "server list request failed"
                end
                if response.Success == false then return nil, "server list request failed" end
                content = response.Body or response.body
            elseif ok and type(response) == "string" then content = response end
        end
        if type(content) ~= "string" and httpGet then
            local ok, result = pcall(httpGet, game, url)
            if ok then content = result end
        end
        if type(content) ~= "string" or #content > 1048576 then return nil, "server list could not be loaded" end
        local ok, data = pcall(json.JSONDecode, json, content)
        if not ok or type(data) ~= "table" or type(data.data) ~= "table" then return nil, "server list response was invalid" end
        return data
    end
    local function encodeCursor(value)
        return value:gsub("([^%w%-_%.~])", function(character) return ("%%%02X"):format(string.byte(character)) end)
    end
    local function chooseServer(current)
        local cursor, seen = nil, {}
        for _ = 1, 4 do
            if not guard(current) then return nil end
            local order = settings.AutoLowPlayerHop == true and "Desc" or "Asc"
            local url = ("https://games.roblox.com/v1/games/%s/servers/Public?sortOrder=%s&limit=100&excludeFullGames=true"):format(tostring(place), order)
            if cursor then url = url .. "&cursor=" .. encodeCursor(cursor) end
            local data, issue = fetch(url)
            if not guard(current) then return nil end
            if not data then return nil, issue end
            local candidates, now = {}, os.clock()
            local minimum = not current.recovery and settings.AutoLowPlayerHop == true and playerLimit() or 0
            for index, server in ipairs(data.data) do
                if index > 100 then break end
                if type(server) == "table" then
                    local id, playing, maximum = server.id, server.playing, server.maxPlayers
                    if type(id) == "string" and #id > 0 and #id <= 128 and id:match("^[%w%-]+$") and id ~= job
                        and type(playing) == "number" and playing >= minimum and playing % 1 == 0
                        and type(maximum) == "number" and maximum > playing and maximum < math.huge
                        and (not visited[id] or visited[id] <= now) then
                        candidates[#candidates + 1] = server
                    end
                end
            end
            if #candidates > 0 then
                table.sort(candidates, function(a, b)
                    if order == "Desc" then return a.playing > b.playing end
                    return a.playing < b.playing
                end)
                return candidates[math.random(1, math.min(6, #candidates))]
            end
            cursor = data.nextPageCursor
            if type(cursor) ~= "string" or cursor == "" or #cursor > 2048 or seen[cursor] then break end
            seen[cursor] = true
        end
        return nil, settings.AutoLowPlayerHop == true
            and "no different open server above the player limit was found"
            or "no different open server was found"
    end
    function adapter:Hop(manual, recovering)
        recovering = recovering == true
        manual = manual ~= false and not recovering
        if destroyed or operation or game.PlaceId ~= place then return false end
        local now = os.clock()
        updateRecovery(now, true)
        if recovering then
            if not recovery.active or recovery.blocked or settings.AutoReconnect ~= true then return false end
        elseif disconnected then
            status = "disconnected; use the reconnect option or reconnect manually"
            return false
        end
        updateTriggers(now)
        if not manual and not recovering and (not automaticReason() or not safeToLeave(now) or now < nextAttempt) then return false end
        if now < cooldown or manual and now - lastManual < 15 then return false end
        local function unavailable(message)
            status, statusUntil = message, now + 12
            if recovering then recoveryFailed(message)
            elseif not manual then nextAttempt = now + 60 end
            return false
        end
        local canChoose, canMatchmake = false, false
        pcall(function() canChoose = teleport and type(teleport.TeleportToPlaceInstance) == "function" end)
        pcall(function() canMatchmake = teleport and type(teleport.Teleport) == "function" end)
        if not canChoose and not (recovering and canMatchmake) then return unavailable("server hopping is unavailable") end
        local canList = json and type(json.JSONDecode) == "function" and (request or httpGet) and canChoose
        if not canList and not (recovering and canMatchmake) then
            return unavailable("server lookup is unavailable in this executor")
        end
        local ready, issue = cacheReady()
        reloadIssue = ready and "" or issue
        if not manual and not recovering and not ready then return unavailable(issue) end
        if destroyed then return false end
        if recovering then
            recovery.attempts = recovery.attempts + 1
            recovery.nextAt = nil
        elseif manual then lastManual, automaticAttempts = now, 0
        else automaticAttempts = automaticAttempts + 1 end
        sequence = sequence + 1
        local current = {token = sequence, manual = manual, recovery = recovering, phase = "search", started = now}
        operation = current
        status, statusUntil = ready and "finding another server" or "finding another server; " .. tostring(issue), 0
        local function run()
            if not guard(current) then return end
            local server, reason
            if canList then server, reason = chooseServer(current) end
            if not guard(current) then return end
            if not server and not (current.recovery and canMatchmake) then
                finish(current, reason or "server search was stopped")
                return
            end
            local prefs = preferences()
            if prefs and prefs.SaveNow then
                local ok, saved = pcall(prefs.SaveNow, prefs)
                if not current.manual and not current.recovery and (not ok or saved == false) then
                    finish(current, "settings could not be saved; hop paused")
                    return
                end
            end
            if not guard(current) then return end
            local reload = prepareReload()
            if not guard(current) then return end
            if not current.manual and not current.recovery and not reload then finish(current, reloadIssue); return end
            if not current.recovery and settings.AutoLowPlayerHop == true and server.playing < playerLimit() then
                finish(current, "player limit changed; finding a more populated server")
                return
            end
            local id = server and server.id
            current.serverId, current.phase, current.started = id, "teleport", os.clock()
            if id then visited[id] = os.clock() + 1800 end
            local message = id and "joining another server" or "reconnecting through roblox matchmaking"
            status = reload and message .. "; macro will reload" or message .. "; " .. reloadIssue
            local ok
            if id then ok = pcall(teleport.TeleportToPlaceInstance, teleport, place, id, player)
            else ok = pcall(teleport.Teleport, teleport, place, player) end
            if not ok and valid(current) then finish(current, "teleport failed; reconnect will retry when enabled") end
        end
        if task and task.spawn then
            task.spawn(function()
                local ok = pcall(run)
                if not ok then finish(current, "server hop could not finish") end
            end)
        else
            local ok = pcall(run)
            if not ok then finish(current, "server hop could not finish") end
        end
        return true
    end
    function adapter:Request()
        return self:Hop(true)
    end
    function adapter:Tick()
        if destroyed then return end
        local now = os.clock()
        if now < nextTick then return end
        nextTick = now + 0.25
        updateRecovery(now, false)
        if disconnected then
            if operation and operation.phase == "search" and not guard(operation) then return end
            if operation and now - operation.started > (operation.phase == "search" and 22 or 40) then
                finish(operation, "reconnect attempt timed out")
            end
            if recovery.active and not operation and recovery.nextAt and now >= recovery.nextAt
                and now >= cooldown and now >= externalTeleportUntil then
                self:Hop(false, true)
            end
            return
        end
        if now < externalTeleportUntil then return end
        updateTriggers(now)
        local safe = safeToLeave(now)
        if operation and operation.phase == "search" and not guard(operation) then return end
        if operation and now - operation.started > (operation.phase == "search" and 22 or 35) then
            finish(operation, operation.phase == "search" and "server search timed out" or "teleport did not finish")
        end
        if not operation and automaticReason() and safe and now >= nextAttempt and now >= cooldown then
            self:Hop(false)
        end
    end
    function adapter:KeepAliveAfterDisconnect()
        if destroyed then return false end
        updateRecovery(os.clock(), true)
        return settings.AutoReconnect == true and recovery.active and not recovery.blocked
    end
    function adapter:IsDisconnected()
        return disconnected
    end
    function adapter:GetReconnectStatus()
        if destroyed then return "reconnect stopped" end
        if settings.AutoReconnect ~= true then return "automatic reconnect is off" end
        if recovery.blocked or recovery.halted then return recovery.message end
        if recovery.active then
            if operation then return "reconnecting: attempt " .. tostring(recovery.attempts) .. " of 8" end
            local remaining = math.max(0, math.ceil(math.max(recovery.nextAt or 0, cooldown, externalTeleportUntil) - os.clock()))
            return "disconnected; retry in " .. tostring(remaining) .. "s (" .. tostring(recovery.attempts) .. "/8)"
        end
        return recovery.message ~= "" and recovery.message or "rejoin after disconnect is on"
    end
    function adapter:GetRemaining()
        if destroyed or settings.AutoServerHop ~= true or not nextDue then return nil end
        return math.max(0, math.ceil(nextDue - os.clock()))
    end
    function adapter:GetPlayerCount()
        return population()
    end
    function adapter:GetStatus()
        if destroyed then return "server hopping stopped" end
        local now = os.clock()
        if operation then return status end
        if disconnected then return self:GetReconnectStatus() end
        if statusUntil > now and status ~= "" then return status end
        local reason = automaticReason()
        if reason and not safeToLeave(now) then
            return reason .. "; waiting until you die or the round ends"
        end
        if reason and nextAttempt > now then
            local suffix = reloadIssue ~= "" and "; " .. reloadIssue or ""
            return reason .. "; retry in " .. tostring(math.ceil(nextAttempt - now)) .. "s" .. suffix
        end
        if reloadIssue ~= "" then return reloadIssue end
        if reason then return reason .. "; ready to hop" end
        if settings.AutoLowPlayerHop == true and lowSince and not lowReady then return "checking low player count" end
        return (settings.AutoServerHop == true or settings.AutoLowPlayerHop == true)
            and "auto server hop is on" or "auto server hop is off"
    end
    local function attach(signal, callback)
        if signal then
            local ok, link = pcall(signal.Connect, signal, callback)
            if ok and link then links[#links + 1] = link end
        end
    end
    if teleport then attach(teleport.TeleportInitFailed, function(who, result, _, destination, options)
        if destroyed or who ~= player or tonumber(destination) ~= place or not operation or operation.phase ~= "teleport" then return end
        local serverId
        pcall(function() serverId = options and options.ServerInstanceId end)
        if serverId and serverId ~= "" and serverId ~= operation.serverId then return end
        local kind = tostring(result):match("([^%.]+)$")
        if operation.recovery and (kind == "Unauthorized" or kind == "GameNotFound") then
            recovery.blocked = true
            stopRecovery("reconnect was denied or the game is unavailable; reconnect manually")
            return
        end
        externalTeleportUntil = 0
        finish(operation, "teleport failed; try another server")
    end) end
    if player then attach(player.OnTeleport, function(state, destination)
        if destroyed then return end
        if tonumber(destination) ~= place then
            externalTeleportUntil = math.huge
            recovery.active, recovery.halted = false, true
            sequence += 1
            operation = nil
            revoke()
            return
        end
        local name = tostring(state):match("([^%.]+)$")
        if name == "Failed" then
            externalTeleportUntil = 0
            if operation then finish(operation, "teleport failed; try another server")
            else
                queued = false
                revoke()
                status, statusUntil = "teleport failed; try another server", os.clock() + 12
            end
            return
        end
        if name ~= "RequestedFromServer" and name ~= "Started" and name ~= "WaitingForServer" and name ~= "InProgress" then return end
        if not operation then externalTeleportUntil = os.clock() + 45 end
        if operation and operation.phase == "search" then
            externalTeleportUntil = os.clock() + 45
            sequence += 1
            operation = nil
        end
        local prefs = preferences()
        if prefs and prefs.SaveNow then pcall(prefs.SaveNow, prefs) end
        local ready = prepareReload()
        status, statusUntil = ready and "teleporting; macro will reload" or reloadIssue, 0
        if operation then operation.phase = "teleport" end
    end) end
    function adapter:Destroy()
        if destroyed then return end
        destroyed = true
        disconnectMonitor:Destroy()
        if recoveryThread and recoveryThread ~= coroutine.running() and task.cancel then pcall(task.cancel, recoveryThread) end
        recovery.active = false
        sequence += 1
        operation, nextDue, timerPending, lowReady = nil, nil, false, false
        for _, link in ipairs(links) do link:Disconnect() end
        links = {}
        revoke()
    end
    local ready, issue = cacheReady()
    reloadIssue = ready and "" or issue
    adapter:Tick()
    if task and task.spawn then
        recoveryThread = task.spawn(function()
            while not destroyed do
                pcall(adapter.Tick, adapter)
                task.wait(1)
            end
        end)
    end
    return adapter
end

local function createKillerDoors(ctx)
    local adapter = {}
    local world = ctx.world or workspace
    local player = ctx.player or game:GetService("Players").LocalPlayer
    local physics = game:GetService("PhysicsService")
    local destroyed, map, character, group = false, nil, nil, nil
    local owned, watched, links = {}, {}, {}
    local queue, queued, head, nextReview = {}, {}, 1, 0
    local function disconnect(list)
        for _, connection in ipairs(list or {}) do connection:Disconnect() end
    end
    local function current()
        if destroyed or ctx.isEnabled and not ctx.isEnabled() then return nil end
        local rig = player.Character
        local actors = world:FindFirstChild("Players")
        local killers = actors and actors:FindFirstChild("Killers")
        if not rig or not killers or not rig:IsDescendantOf(killers) then return nil end
        local humanoid = rig:FindFirstChildOfClass("Humanoid")
        local root = rig.PrimaryPart or rig:FindFirstChild("HumanoidRootPart")
        if not humanoid or humanoid.Health <= 0 or not root or not root:IsA("BasePart") then return nil end
        local collision = root.CollisionGroup
        if type(collision) ~= "string" or collision == "" or collision == "Default" or collision == "None" then return nil end
        return rig, collision
    end
    local function remove(part)
        local modifier = owned[part]
        if modifier then owned[part] = nil; modifier:Destroy() end
    end
    local function clear()
        for part in pairs(owned) do remove(part) end
    end
    local function enqueue(object, recursive)
        if destroyed or not object then return end
        local old = queued[object]
        if old then old.recursive = old.recursive or recursive; return end
        local job = {object = object, recursive = recursive == true}
        queued[object] = job
        queue[#queue + 1] = job
    end
    local function inMap(object)
        return map and object and (object == map or object:IsDescendantOf(map))
    end
    local function namedDoor(part)
        local object = part
        while object and object ~= map do
            local name = tostring(object.Name):lower():gsub("[^%w]", "")
            if name:find("killerdoor", 1, true) or name:find("killerwall", 1, true) then return true end
            object = object.Parent
        end
        return false
    end
    local function collides(a, b)
        local ok, result = pcall(physics.CollisionGroupsAreCollidable, physics, a, b)
        if ok then return result end
        return nil
    end
    local function allowed(part)
        if not group or not inMap(part) or not part:IsA("BasePart") or not part.CanCollide then return false end
        local collision = part.CollisionGroup
        if collision ~= "Killers" and not namedDoor(part) then return false end
        return collides(group, collision) == false and collides("Default", collision) == true and collides("Survivors", collision) == true
    end
    local function watch(part)
        if watched[part] then return end
        local list = {}
        watched[part] = list
        for _, property in ipairs({"CollisionGroup", "CanCollide", "Name"}) do
            list[#list + 1] = part:GetPropertyChangedSignal(property):Connect(function() enqueue(part, false) end)
        end
        list[#list + 1] = part.AncestryChanged:Connect(function() enqueue(part, false) end)
        list[#list + 1] = part.ChildAdded:Connect(function(child)
            if child:IsA("PathfindingModifier") and child ~= owned[part] then enqueue(part, false) end
        end)
        list[#list + 1] = part.ChildRemoved:Connect(function(child)
            if child:IsA("PathfindingModifier") then enqueue(part, false) end
        end)
    end
    local function classify(part)
        if not part:IsA("BasePart") then return end
        if not inMap(part) then
            remove(part)
            disconnect(watched[part])
            watched[part] = nil
            return
        end
        if part.CollisionGroup == "Killers" or namedDoor(part) then watch(part) end
        if not allowed(part) then remove(part); return end
        for _, child in ipairs(part:GetChildren()) do
            if child:IsA("PathfindingModifier") and child ~= owned[part] then remove(part); return end
        end
        if owned[part] and owned[part].Parent == part then return end
        remove(part)
        local modifier
        local ok = pcall(function()
            modifier = Instance.new("PathfindingModifier")
            modifier.Name, modifier.Label, modifier.PassThrough = "ForsakenMacroDoorPath", "ForsakenMacroKillerDoor", true
            owned[part] = modifier
            modifier.Parent = part
        end)
        if not ok then
            owned[part] = nil
            if modifier then modifier:Destroy() end
        end
    end
    local function bind(nextMap)
        clear()
        disconnect(links)
        for _, list in pairs(watched) do disconnect(list) end
        map, links, watched = nextMap, {}, {}
        queue, queued, head = {}, {}, 1
        if not map then return end
        links[#links + 1] = map.DescendantAdded:Connect(function(object) enqueue(object, true) end)
        links[#links + 1] = map.DescendantRemoving:Connect(function(object)
            remove(object)
            enqueue(object, true)
        end)
        enqueue(map, true)
    end
    function adapter:Update()
        if destroyed then return nil end
        local nextCharacter, nextGroup = current()
        if nextCharacter ~= character or nextGroup ~= group then
            clear()
            character, group = nextCharacter, nextGroup
            enqueue(map, true)
        end
        local nextMap = world:FindFirstChild("Map")
        if nextMap ~= map then bind(nextMap) end
        local started, count = os.clock(), 0
        while head <= #queue and count < 512 and os.clock() - started < 0.003 do
            local job = queue[head]
            queue[head], head = false, head + 1
            queued[job.object] = nil
            classify(job.object)
            if job.recursive then for _, child in ipairs(job.object:GetChildren()) do enqueue(child, true) end end
            count += 1
        end
        if head > #queue then queue, queued, head = {}, {}, 1 end
        if os.clock() >= nextReview then
            nextReview = os.clock() + 0.5
            for part in pairs(watched) do classify(part) end
        end
        return group
    end
    function adapter:Configure(params, rig)
        local liveCharacter, liveGroup = current()
        local selected = liveCharacter == rig and liveGroup or "Default"
        params.CollisionGroup = "Default"
        if selected ~= "Default" then pcall(function() params.CollisionGroup = selected end) end
        return params
    end
    function adapter:Reset()
        clear()
        character, group, nextReview = nil, nil, 0
        queue, queued, head = {}, {}, 1
        enqueue(map, true)
    end
    function adapter:Destroy()
        if destroyed then return end
        destroyed = true
        clear()
        disconnect(links)
        for _, list in pairs(watched) do disconnect(list) end
        links, watched, queue, queued = {}, {}, {}, {}
        character, group, map = nil, nil, nil
        if ctx.killerDoors == self then ctx.killerDoors = nil end
    end
    ctx.killerDoors = adapter
    adapter:Update()
    return adapter
end

Bot.Preferences = createPreferences(ctx)
Bot.Preferences:Load()

ctx.questChoices = function() return Bot.Seasonal and Bot.Seasonal:QuestChoices() or {} end
ctx.getSeasonal = function() return Bot.Seasonal end

local function findPath(root, parts)
    local cursor = root
    for _, name in ipairs(parts) do
        cursor = cursor and cursor:FindFirstChild(name)
    end
    return cursor
end
local function flat(v) return Vector3.new(v.X, 0, v.Z) end
local function unit(v, fallback)
    return v.Magnitude > 0.01 and v.Unit or (fallback or Vector3.new(1, 0, 0))
end
local function body(model)
    if not model or not model:IsA("Model") then return nil end
    local h = model:FindFirstChildOfClass("Humanoid")
    local r = model:FindFirstChild("HumanoidRootPart") or model.PrimaryPart
    if h and r and h.Health > 0 and model.Parent then return r, h end
end

local ray = RaycastParams.new()
ray.FilterType = Enum.RaycastFilterType.Exclude
ray.RespectCanCollide = true
local function filters(character)
    local result = {character}
    local folder = workspace:FindFirstChild("Players")
    if folder then table.insert(result, folder) end
    return result
end
local function visible(a, b, character)
    ray.FilterDescendantsInstances = filters(character)
    if ctx.killerDoors then ctx.killerDoors:Configure(ray, character) else ray.CollisionGroup = "Default" end
    local offset = b - a
    return workspace:Raycast(a + Vector3.new(0, 1, 0), offset, ray) == nil
end
local function ground(point, character)
    ray.FilterDescendantsInstances = filters(character)
    if ctx.killerDoors then ctx.killerDoors:Configure(ray, character) else ray.CollisionGroup = "Default" end
    local dropHeight = Settings.AllowDrops and math.clamp(tonumber(Settings.MaxDropHeight) or 40, 10, 80) or 20
    local hit = workspace:Raycast(point + Vector3.new(0, 12, 0), Vector3.new(0, -(dropHeight + 16), 0), ray)
    if hit and hit.Normal.Y >= 0.5 then
        local root, humanoid = body(character)
        local standHeight = root and humanoid and (humanoid.HipHeight + root.Size.Y * 0.5) or 2.5
        if humanoid and humanoid.RigType == Enum.HumanoidRigType.R6 then
            local leg = character:FindFirstChild("Left Leg") or character:FindFirstChild("Right Leg")
            if leg and leg:IsA("BasePart") then standHeight += leg.Size.Y end
        end
        local position = hit.Position + Vector3.new(0, standHeight, 0)
        if point.Y - position.Y <= dropHeight then return position end
    end
end

local Movement = (function()

local Movement = {}
Movement.__index = Movement

local ZERO = Vector3.zero
local UP = Vector3.yAxis
local function flat(v)
    return Vector3.new(v.X, 0, v.Z)
end
local function unit(v)
    local f = flat(v)
    return f.Magnitude > 0.001 and f.Unit or ZERO
end
local function find(parent, ...)
    for _, name in ipairs({...}) do
        parent = parent and parent:FindFirstChild(name)
    end
    return parent
end

function Movement.new(ctx)
    local self = setmetatable({}, Movement)
    self.ctx = ctx
    self.player = ctx.player or game:GetService("Players").LocalPlayer
    self.settings = ctx.settings or {}
    self.workspace = game:GetService("Workspace")
    self.pathfinding = game:GetService("PathfindingService")
    self.runService = game:GetService("RunService")
    self.options = {}
    self.sense = {}
    self.direction = ZERO
    self.route = nil
    self.routeIndex = 1
    self.revision = 0
    self.nextPlan = 0
    self.nextRay = 0
    self.nextJump = 0
    self.goalReached = false
    self.status = "Idle"
    self.pathStatus = "Idle"
    self.recovering = false
    self.lastProgress = os.clock()
    self.lastStamina = nil
    self.bindName = "ForsakenBotMovement_" .. tostring(math.random(100000, 999999))
    local sprintModule = find(game:GetService("ReplicatedStorage"), "Systems", "Character", "Game", "Sprinting")
    if sprintModule then
        local ok, result = pcall(require, sprintModule)
        if ok and type(result) == "table" then
            self.sprint = result
        end
    end
    local shiftModule = find(game:GetService("ReplicatedStorage"), "Systems", "Player", "Game", "SmoothShiftLock")
    if shiftModule then
        local ok, result = pcall(require, shiftModule)
        if ok and type(result) == "table" then self.shiftlock = result end
    end
    self.runService:BindToRenderStep(self.bindName, Enum.RenderPriority.Input.Value + 2, function(dt)
        self:_step(math.min(dt, 0.1))
    end)
    self.cameraBindName, self.aimBindName = self.bindName .. "_Camera", self.bindName .. "_Aim"
    local cameraPriority = Enum.RenderPriority.Camera and Enum.RenderPriority.Camera.Value or 200
    local lastPriority = Enum.RenderPriority.Last and Enum.RenderPriority.Last.Value or 2000

    self.runService:BindToRenderStep(self.cameraBindName, cameraPriority + 1, function(dt)
        self:_cameraStep(os.clock(), math.min(dt, 0.1))
    end)
    self.runService:BindToRenderStep(self.aimBindName, lastPriority + 1, function(dt)
        self:_attackAimStep(math.min(dt, 0.1))
    end)
    return self
end

function Movement:_controls()
    if self.controls then return self.controls end
    local module = find(self.player, "PlayerScripts", "PlayerModule")
    if module then
        local ok, result = pcall(require, module)
        if ok and type(result.GetControls) == "function" then
            self.controls = result:GetControls()
        end
    end
    return self.controls
end

function Movement:_takeControl()
    if self.ownsMovement then return end
    self.ownsMovement = true
    local controls = self:_controls()
    if controls then
        self.previousControlEnabled = controls.controlsEnabled ~= false
        controls:Disable()
    end
    self:_suspendShiftLock()
end

function Movement:_releaseControl()
    if not self.ownsMovement then return end
    self.ownsMovement = false
    if self.controls and self.previousControlEnabled then
        self.controls:Enable()
    end
    self.previousControlEnabled = nil
    self:_restoreShiftLock()
end

function Movement:_suspendShiftLock()
    local shiftlock = self.shiftlock
    if not shiftlock or type(shiftlock.Enabled) ~= "boolean" or not shiftlock._shiftlockMaid
        or type(shiftlock.ToggleShiftLock) ~= "function" then return end
    if self.previousShiftLockEnabled == nil then self.previousShiftLockEnabled = shiftlock.Enabled end
    if shiftlock.Enabled then

        pcall(shiftlock.ToggleShiftLock, shiftlock, false)
    end
end

function Movement:_restoreShiftLock()
    local shiftlock = self.shiftlock
    local previous = self.previousShiftLockEnabled
    if previous ~= nil and shiftlock and type(shiftlock.Enabled) == "boolean" and shiftlock._shiftlockMaid
        and type(shiftlock.ToggleShiftLock) == "function" and shiftlock.Enabled ~= previous then
        pcall(shiftlock.ToggleShiftLock, shiftlock, previous)
    end
    self.previousShiftLockEnabled = nil
end

function Movement:_installSprintFallback()
    local sprint = self.sprint
    if not sprint or self.sprintWrapper then return end
    if type(sprint.IsSprintKeyHeld) ~= "function" then return end
    self.originalSprintQuery = sprint.IsSprintKeyHeld
    local original = self.originalSprintQuery
    self.sprintWrapper = function(module)

        if self.ownsMovement and not self.destroyed then
            return self.sprintHeld == true
        end
        return original(module)
    end
    sprint.IsSprintKeyHeld = self.sprintWrapper
    self.sprintMode = "Game sprint input adapter"
end

function Movement:_restoreSprintFallback()
    if self.sprint and self.sprintWrapper and self.sprint.IsSprintKeyHeld == self.sprintWrapper then
        self.sprint.IsSprintKeyHeld = self.originalSprintQuery
    end
    self.sprintWrapper = nil
    self.originalSprintQuery = nil
end

function Movement:_setSprint(want)
    want = want == true
    if self.sprintHeld == want then return end
    self.sprintHeld = want
    local input = self.ctx.input
    local ok, accepted = false, false
    if input and type(input.SetKey) == "function" then
        ok, accepted = pcall(input.SetKey, input, Enum.KeyCode.LeftShift, want)
    end
    if ok and accepted == true then
        self.sprintMode = "Hold LeftShift"
    elseif want then
        self:_installSprintFallback()
    end

end

function Movement:GetStamina()
    local sprint = self.sprint
    if sprint and type(sprint.Stamina) == "number" then
        self.lastStamina = sprint.Stamina
        return sprint.Stamina, sprint.MaxStamina or 100
    end
    local sense = self.sense
    if type(sense.stamina) == "number" then return sense.stamina, 100 end
    return nil, nil
end

function Movement:_sprintPolicy(moving, now)
    local role = self.sense.role == "Killer" and "Killer" or "Survivor"
    if self.staminaRole ~= role then
        self.staminaRole = role
        self.recovering, self.paceRecovery = false, false
        self.emergencyUntil = nil
    end
    local sprint = self.sprint
    local requested = self.options.sprint
    if self.evasion or self.evasionContext then requested = true end
    if requested == nil then
        local root = self.character and self.character:FindFirstChild("HumanoidRootPart")
        local distance = root and self.goal and flat(self.goal - root.Position).Magnitude or 0
        local bias = tonumber(self.settings.SprintBias) or tonumber(Settings.SprintBias)
            or (type(Bot.Coef) == "function" and tonumber(Bot.Coef("sprintBias"))) or 1
        if bias <= 0 then bias = 1 end
        local threshold = (tonumber(self.settings.LongSprintDistance) or 40) / math.max(bias, 0.25)
        local danger = (tonumber(self.sense.killerDistance) or math.huge) < (tonumber(self.settings.DetectionDistance) or 62)
        requested = self.options.mode == "flee" or self.options.mode == "chase" or self.options.mode == "travel"
            or distance > math.max(6, threshold)
            or (moving and danger)
            or (moving and role == "Killer" and distance > 8)
            or (moving and distance > 8)
    end
    if requested == nil then requested = moving end
    local value, maximum = self:GetStamina()
    if not value then
        if moving and requested ~= false and not self.sense.noSprint then self:_setSprint(true) else self:_setSprint(false) end
        return
    end
    maximum = math.max(1, tonumber(maximum) or 100)
    local reserve, resume = self:_reservePolicy()
    local loss = sprint and tonumber(sprint.StaminaLoss) or 10
    local stopAt = math.min(maximum - 0.5, reserve + math.max(1.5, loss * 0.18))
    if role == "Killer" and value <= stopAt then self.recovering = true end
    if self.recovering and value >= resume then self.recovering = false end
    local blockedByGame = sprint and sprint.CanSprint == false and sprint.BindsEnabled == false
    if self.sense.noSprint or not moving or requested == false or blockedByGame then
        self:_setSprint(false)
        return
    end
    if role == "Killer" and self.recovering then self:_setSprint(false); return end
    if sprint and sprint.StaminaLossDisabled and value > (sprint.MinStamina or 0) then
        self:_setSprint(true)
        return
    end
    local dangerDistance = tonumber(self.settings.EmergencyDistance) or 12
    local killerDistance = tonumber(self.sense.killerDistance) or math.huge
    local emergency = role ~= "Killer" and (self.options.emergency == true or (self.evasion and self.evasion.emergency))
        and killerDistance < dangerDistance and (self.sense.fleeing == true or self.sense.underAttack == true)
    if emergency and value > math.max(2, loss * 0.2) then self.emergencyUntil = now + 0.8 end
    if role ~= "Killer" and (emergency or (self.emergencyUntil or 0) > now) and value > 2 then
        self.paceRecovery = false
        self:_setSprint(true)
        return
    end
    if role ~= "Killer" then
        local running = self.sense.killerSprinting
        local canPace = self.sense.killerVisible and killerDistance > dangerDistance + 3 and killerDistance < 85
            and not self.sense.incomingAttack and not self.sense.damaged and not self.evasion
        if running == true and self.paceRecovery then
            self.paceRecovery = false
            if value > stopAt + 1 then self.recovering = false end
        elseif running == false and canPace and value <= math.min(maximum, reserve + 12) then
            self.paceRecovery, self.recovering = true, true
        end
        if self.paceRecovery then
            if value >= resume or not canPace or running == true then
                self.paceRecovery = false
            else
                self:_setSprint(false)
                return
            end
        end
    end
    if self.sprintHeld then
        if value <= stopAt then self.recovering = true; self:_setSprint(false) end
    elseif value >= (self.recovering and resume or stopAt + 2) then
        self.recovering = false
        self:_setSprint(true)
    end
end

function Movement:_reservePolicy()
    local _, maximum = self:GetStamina()
    maximum = math.max(1, tonumber(maximum) or 100)
    local reserve, resume
    if self.sense.role == "Killer" then
        reserve = tonumber(self.settings.KillerReserve) or 5
        resume = maximum * math.clamp(tonumber(self.settings.KillerResume) or 95, 90, 100) / 100
    elseif self.sense.actor and self.sense.actor.ActorName == "Veeronica" then
        if self.sense.actor.State and self.sense.actor.State.isSkating then return 0, 0 end
        reserve = tonumber(self.settings.VeeronicaReserve) or 40
        resume = tonumber(self.settings.VeeronicaResume) or 50
    else
        reserve = tonumber(self.settings.Reserve) or 25
        resume = tonumber(self.settings.Resume) or 42
    end
    reserve = math.clamp(reserve, 0, math.max(0, maximum - 6))
    return reserve, math.min(maximum, math.max(reserve + 6, resume))
end

function Movement:_clearRoute()
    if self.blockedConnection then self.blockedConnection:Disconnect() end
    self.blockedConnection = nil
    if self.path then self.path:Destroy() end
    self.route = nil
    self.routeIndex = 1
    self.path = nil
    self.routeCommitted = false
    self.committedGoal = nil
    self.routeBlocked = false
end

function Movement:SetGoal(position, options)
    if self.destroyed or typeof(position) ~= "Vector3" then return end
    options = options or {}
    local previousMode = self.options.mode
    if self.routeCommitted and (previousMode ~= options.mode or not self.committedGoal
        or (position - self.committedGoal).Magnitude > 3) then
        self.routeCommitted = false
        self.committedGoal = nil
        self.forcePlan, self.nextPlan, self.nextRay = true, 0, 0
    end
    if not self.goal or (position - self.goal).Magnitude > 2 then
        self.goalReached = false
    end
    self.goal = position
    self.options = options
    if previousMode ~= options.mode then
        self.evasion, self.evasionContext, self.finishedEvasion = nil, nil, nil
        self.drop = nil
        self.airDirection = nil
        self.revision += 1
        self:_clearRoute()
        self.nextPlan = 0
        self.nextRay = 0
    end
    self:_takeControl()
end

function Movement:AimCamera(target, duration)
    self.cameraTarget, self.cameraUntil = target, os.clock() + math.clamp(tonumber(duration) or 0.3, 0.05, 1.5)
end

function Movement:SetEvasion(plan)
    if self.destroyed then return end
    if plan and typeof(plan.goal) == "Vector3" then
        if plan == self.finishedEvasion then return end
        if type(plan.expires) ~= "number" or plan.expires <= os.clock() then return end
        local character = self.player.Character
        local root = character and character:FindFirstChild("HumanoidRootPart")
        if not root then return end
        local context = self.evasionContext
        if not context or context.character ~= character then
            context = {character = character, origin = root.Position, trail = {root.Position},
                route = self.route, routeIndex = self.routeIndex, goal = self.goal,
                temporary = not self.ownsMovement, phase = "dodge"}
            self.evasionContext = context

            self.revision += 1
        end
        context.phase, context.plan = "dodge", plan
        self.evasion = plan
        self:_takeControl()
    else
        self.evasion = nil
        if self.evasionContext then self:_beginEvasionRejoin(os.clock())
        else self.finishedEvasion = nil end
    end
end

function Movement:_recordEvasionPoint(root)
    local context = self.evasionContext
    if not context then return end
    local last = context.trail[#context.trail]
    if not last or (root.Position - last).Magnitude >= 1.25 then
        table.insert(context.trail, root.Position)
        if #context.trail > 32 then table.remove(context.trail, 2) end
    end
end

function Movement:_beginEvasionRejoin(now)
    local context = self.evasionContext
    if not context or context.phase == "rejoin" then return end
    self.finishedEvasion = context.plan
    self.evasion = nil
    context.phase, context.returnIndex, context.untilTime = "rejoin", #context.trail, now + 3
end

function Movement:_finishEvasion(humanoid)
    local context = self.evasionContext
    self.evasion, self.evasionContext = nil, nil
    if context and context.temporary and not self.goal then
        self.direction = ZERO
        humanoid:Move(ZERO, false)
        self:_setSprint(false)
        self:_restoreSprintFallback()
        self:_releaseControl()
        self.status = "Idle"
    end
end

function Movement:_joinAfterEvasion(root, params)
    local route = self.route
    if not route then
        return self.goal and self:_clearLine(root.Position, self.goal, params) or false
    end
    if self.plannedGoal and self.goal and (self.plannedGoal - self.goal).Magnitude > 7 then return false end
    local context = self.evasionContext
    local startIndex = context and context.route == route and math.max(self.routeIndex, context.routeIndex) or self.routeIndex
    local best, bestDistance
    for index = startIndex, #route do

        if index > startIndex and route[index - 1].Action == Enum.PathWaypointAction.Jump then break end
        local point = route[index].Position
        local d = (point - root.Position).Magnitude
        if (not bestDistance or d < bestDistance) and self:_clearLine(root.Position, point, params) then
            best, bestDistance = index, d
        end
    end
    if best then self.routeIndex = best; return true end
    return false
end

function Movement:_writeEvasion(root, humanoid, point, params, now, dt, returning)
    local desired = unit(point - root.Position)
    local blend = self.direction:Lerp(desired, 1 - math.exp(-18 * dt))
    self.direction = blend.Magnitude > 0.05 and blend.Unit or desired
    if self.direction:Dot(desired) < 0.1 or not self:_clearLine(root.Position,
        root.Position + self.direction * math.max(1.5, humanoid.WalkSpeed * dt * 2), params) then
        self.direction = desired
    end
    humanoid:Move(self.direction, false)
    self:_sprintPolicy(true, now)
    self.goalReached = false
    self.status = returning and "Rejoining retained route" or "Dodging / " .. tostring(self.evasion and self.evasion.label or "attack")
end

function Movement:_evasionStep(root, humanoid, params, now, dt, airborne)
    local context = self.evasionContext
    if not context then return false end
    local plan = self.evasion
    if context.phase == "dodge" then
        self:_recordEvasionPoint(root)
        if not plan or now >= plan.expires or not self:_clearLine(root.Position, plan.goal, params)
            or flat(plan.goal - root.Position).Magnitude <= 1 then
            self:_beginEvasionRejoin(now)
        elseif not airborne and not self.drop then
            self:_writeEvasion(root, humanoid, plan.goal, params, now, dt, false)
            return true
        end
    end
    if context.phase ~= "rejoin" or self.drop then return false end
    if not self.goal then self:_finishEvasion(humanoid); return true end
    if airborne then return false end
    if self:_joinAfterEvasion(root, params) then
        self:_finishEvasion(humanoid)
        self.nextRay = 0
        return false
    end
    local index = context.returnIndex
    while index >= 1 and (context.trail[index] - root.Position).Magnitude < 1.4 do index -= 1 end
    context.returnIndex = index
    if now < context.untilTime then
        for candidate = index, 1, -1 do
            local point = context.trail[candidate]
            if self:_clearLine(root.Position, point, params) then
                context.returnIndex = candidate
                self:_writeEvasion(root, humanoid, point, params, now, dt, true)
                return true
            end
        end
    end

    self:_finishEvasion(humanoid)
    self:_clearRoute()
    self.forcePlan, self.nextPlan, self.nextRay = true, 0, 0
    self.routeFailure = "Dodge rejoin obstructed; finding a new route"
    return false
end

function Movement:_cameraStep(now, dt)
    if self.destroyed then return end
    local point
    if self.pickupCameraTarget and self.pickupCameraTarget.Parent and now < (self.pickupCameraUntil or 0) then
        point = self.pickupCameraTarget.Position
    elseif self.attackAim then

        point = self:_attackPoint(self.attackAim)
        if not point then return end
    else
        if not self.cameraTarget then return end
        if now >= (self.cameraUntil or 0) then self.cameraTarget = nil; return end
        local target = self.cameraTarget
        point = typeof(target) == "Vector3" and target or target.Parent and target.Position
    end
    local camera = self.workspace.CurrentCamera
    if not camera or not point or (point - camera.CFrame.Position).Magnitude < 0.1 then return end

    local options = self.attackAim and self.attackAim.options
    local pickup = self.pickupCameraTarget and self.pickupCameraTarget.Parent and now < (self.pickupCameraUntil or 0)
    if options and options.exactCamera and not pickup then
        local origin = options.aimOrigin
        local delta = point - (origin and origin.Parent and origin.Position or camera.CFrame.Position)
        if delta.Magnitude > 0.01 then
            camera.CFrame = CFrame.lookAt(camera.CFrame.Position, camera.CFrame.Position + delta.Unit)
        end
    else
        camera.CFrame = camera.CFrame:Lerp(CFrame.lookAt(camera.CFrame.Position, point), 1 - math.exp(-22 * dt))
    end
end

function Movement:FollowRoute(goal, metadata, options)
    if self.destroyed or typeof(goal) ~= "Vector3" or type(metadata) ~= "table" or type(metadata.route) ~= "table" then return false end
    local character = self.player.Character
    local root = character and character:FindFirstChild("HumanoidRootPart")
    local humanoid = character and character:FindFirstChildOfClass("Humanoid")
    if not root or not humanoid or humanoid.Health <= 0 or #metadata.route < 2 or #metadata.route > 160 then return false end
    if metadata.character and metadata.character ~= character then return false end
    local route = {}
    for index, point in ipairs(metadata.route) do
        if typeof(point) ~= "Vector3" or point.X ~= point.X or point.Y ~= point.Y or point.Z ~= point.Z
            or point.Magnitude > 1000000 then return false end
        local rawAction = metadata.actions and metadata.actions[index]
        local jumping = rawAction == Enum.PathWaypointAction.Jump or rawAction == "Jump"
        if jumping and (self.settings.Jump == false or not humanoid:GetStateEnabled(Enum.HumanoidStateType.Jumping)
            or (humanoid.UseJumpPower and humanoid.JumpPower <= 0)
            or (not humanoid.UseJumpPower and humanoid.JumpHeight <= 0)) then return false end
        table.insert(route, {Position = point, Action = jumping and Enum.PathWaypointAction.Jump or Enum.PathWaypointAction.Walk})
    end
    if (route[#route].Position - goal).Magnitude > 12 then return false end
    local nextIndex = 1
    while nextIndex < #route and flat(route[nextIndex].Position - root.Position).Magnitude < 2
        and math.abs(route[nextIndex].Position.Y - root.Position.Y) < 2.25
        and route[nextIndex].Action ~= Enum.PathWaypointAction.Jump do
        nextIndex += 1
    end

    local params = self:_rayParams(character)
    local joined = self:_clearLine(root.Position, route[nextIndex].Position, params)
    if not joined and (route[1].Position - root.Position).Magnitude <= 4 then

        joined = self.workspace:Raycast(root.Position, route[nextIndex].Position - root.Position, params) == nil
    end
    local closest = joined and flat(route[nextIndex].Position - root.Position).Magnitude or math.huge
    for index = nextIndex + 1, #route do
        if route[index - 1].Action == Enum.PathWaypointAction.Jump then
            local takeoff, landing = route[index - 1].Position, route[index].Position
            local jumpDirection = unit(landing - takeoff)
            local beyondLanding = flat(root.Position - landing)
            local along = beyondLanding:Dot(jumpDirection)
            local lateral = (beyondLanding - jumpDirection * along).Magnitude
            local alreadyLanded = jumpDirection.Magnitude > 0.1 and along >= -0.5 and lateral < 4
                and math.abs(root.Position.Y - landing.Y) < 2.5
                and humanoid.FloorMaterial ~= Enum.Material.Air
            if not alreadyLanded then break end
        end
        local point = route[index].Position
        local d = flat(point - root.Position).Magnitude
        if d < closest and self:_clearLine(root.Position, point, params) then
            closest, nextIndex, joined = d, index, true
        end
    end
    if not joined then return false end
    self:SetGoal(goal, options or {mode = metadata.kind == "escape" and "flee" or "travel", sprint = true})
    self.revision += 1 
    self:_clearRoute()
    self.character = character
    self.route, self.routeIndex = route, nextIndex
    self.routeCommitted, self.committedGoal = true, goal
    self.plannedGoal, self.lastPlan = goal, os.clock()
    self.pathStatus, self.direct = "Following validated escape route", false
    self.lastRouteAdopted, self.lastProgress = os.clock(), os.clock()
    self.lastPosition = root.Position
    self.progressDistance, self.framePosition = 0, root.Position
    self.localStep, self.routeFailure = nil, nil
    if humanoid.FloorMaterial == Enum.Material.Air and route[nextIndex].Action == Enum.PathWaypointAction.Jump then
        self.routeJumpUntil = os.clock() + 1.5
    end
    self.goalReached = false
    return true
end

function Movement:Update(_, sense)
    self.sense = sense or self.sense
end

function Movement:Reached()
    return self.goalReached
end

function Movement:Face(target, duration)
    if self.destroyed then return false end
    local kind = typeof(target)
    if kind ~= "Vector3" and (kind ~= "Instance" or not target:IsA("BasePart")) then return false end
    self.faceTarget = target
    self.faceUntil = os.clock() + math.clamp(tonumber(duration) or 0.25, 0.05, 1)
    self.faceCharacter = self.player.Character
    return true
end

function Movement:LockAim(target, duration, predictor, options)
    if self.destroyed then return false end
    local kind = typeof(target)
    if kind ~= "Vector3" and (kind ~= "Instance" or not target:IsA("BasePart")) then return false end
    local previous = self.attackAim
    if not options and previous and previous.predictor == predictor then options = previous.options end
    self.attackAim = {target = target, character = self.player.Character,
        expires = os.clock() + math.clamp(tonumber(duration) or 0.4, 0.05, 15),
        predictor = type(predictor) == "function" and predictor or nil, options = options}

    if not previous or previous.target ~= target or previous.character ~= self.player.Character
        or options and previous.predictor ~= predictor then
        self:_attackAimStep(0, true)
        if options and options.exactCamera then self:_cameraStep(os.clock(), 0) end
    end
    return self.attackAim ~= nil
end

function Movement:_restoreAttackFacing(force)
    if self.attackFacingHumanoid and not force and self.sense.movementLocked then return end
    local humanoid, saved = self.attackFacingHumanoid, self.attackSavedAutoRotate
    if humanoid and saved ~= nil then
        pcall(function() if humanoid.AutoRotate == false then humanoid.AutoRotate = saved end end)
    end
    self.attackFacingHumanoid, self.attackSavedAutoRotate = nil, nil
    if not self.ownsMovement then self:_restoreShiftLock() end
end

function Movement:ClearAttackAim()
    self.attackAim = nil
    self:_restoreAttackFacing(false)
end

function Movement:_attackPoint(aim)
    if not aim or aim.character ~= self.player.Character or os.clock() >= aim.expires then return nil end
    local ownHumanoid = aim.character and aim.character:FindFirstChildOfClass("Humanoid")
    if not ownHumanoid or ownHumanoid.Health <= 0 then return nil end
    local target, point = aim.target
    if typeof(target) == "Vector3" then point = target
    elseif target.Parent then
        local targetHumanoid = target.Parent:FindFirstChildOfClass("Humanoid")
        if targetHumanoid and targetHumanoid.Health <= 0 then return nil end
        point = target.Position
    else return nil end
    if aim.predictor then
        local ok, predicted = pcall(aim.predictor)
        if not ok or typeof(predicted) ~= "Vector3" then return nil end
        point = predicted
    end
    if point.X ~= point.X or point.Y ~= point.Y or point.Z ~= point.Z
        or math.abs(point.X) == math.huge or math.abs(point.Y) == math.huge or math.abs(point.Z) == math.huge then return nil end
    return point
end

function Movement:_attackAimStep(dt, immediate)
    if self.destroyed then return end
    local aim, character = self.attackAim, self.player.Character
    local humanoid = character and character:FindFirstChildOfClass("Humanoid")
    local root = character and character:FindFirstChild("HumanoidRootPart")
    if self.attackFacingHumanoid and self.attackFacingHumanoid ~= humanoid then self:_restoreAttackFacing(true) end
    if not humanoid or not root or humanoid.Health <= 0 or (aim and aim.character ~= character) then
        self.attackAim = nil
        self:_restoreAttackFacing(true)
        return
    end
    if not aim then self:_restoreAttackFacing(false); return end
    local point = self:_attackPoint(aim)
    if not point then self:ClearAttackAim(); return end
    local options = aim.options
    if options and options.nativeSkateRig == character and self.sense.actor and self.sense.actor.State and self.sense.actor.State.isSkating then
        self:_restoreAttackFacing(true)
        return
    end
    if options and options.nativeTurnRig == character and character:GetAttribute("VoidRushState") == "Dashing" then
        self:_restoreAttackFacing(true)
        return
    end
    if root.Anchored or humanoid.PlatformStand or character:GetAttribute("Ragdolling") then return end
    local delta = flat(point - root.Position)
    if delta.Magnitude < 0.05 then return end
    if self.attackFacingHumanoid ~= humanoid then
        self:_restoreAttackFacing(true)
        local previous = humanoid.AutoRotate
        if self.facingHumanoid == humanoid then
            previous = self.savedAutoRotate
            self.facingHumanoid, self.savedAutoRotate = nil, nil
            self.faceTarget, self.faceUntil, self.faceCharacter = nil, nil, nil
        else self:_restoreFacing() end
        self.attackFacingHumanoid, self.attackSavedAutoRotate = humanoid, previous
    end
    self:_suspendShiftLock()

    if humanoid.AutoRotate == true then self.attackSavedAutoRotate = true end
    humanoid.AutoRotate = false
    local desired = CFrame.lookAt(root.Position, root.Position + delta.Unit)
    root.CFrame = (immediate or options and options.exactCamera) and desired or root.CFrame:Lerp(desired, 1 - math.exp(-40 * dt))
end

function Movement:_restoreFacing()
    local humanoid = self.facingHumanoid
    if humanoid and self.savedAutoRotate ~= nil then
        
        pcall(function()
            if humanoid.AutoRotate == false then humanoid.AutoRotate = self.savedAutoRotate end
        end)
    end
    self.facingHumanoid, self.savedAutoRotate = nil, nil
    self.faceTarget, self.faceUntil, self.faceCharacter = nil, nil, nil
end

function Movement:_faceStep(root, humanoid, now, dt)
    if self.attackAim or self.attackFacingHumanoid then return end

    if self.sense.movementLocked then return end
    if not self.faceTarget or now >= (self.faceUntil or 0) then
        if self.facingHumanoid then self:_restoreFacing() end
        return
    end
    if root.Anchored then return end
    local target = self.faceTarget
    local position
    if typeof(target) == "Vector3" then
        position = target
    elseif target.Parent then
        position = target.Position
    end
    if not position then self:_restoreFacing(); return end
    local delta = flat(position - root.Position)
    if delta.Magnitude < 0.05 then return end
    if self.facingHumanoid ~= humanoid then
        
        local untilTime, requestedCharacter = self.faceUntil, self.faceCharacter
        self:_restoreFacing()
        self.faceTarget, self.faceUntil, self.faceCharacter = target, untilTime, requestedCharacter
        self.facingHumanoid = humanoid
        self.savedAutoRotate = humanoid.AutoRotate
    end
    humanoid.AutoRotate = false
    local desired = CFrame.lookAt(root.Position, root.Position + delta.Unit)
    root.CFrame = root.CFrame:Lerp(desired, 1 - math.exp(-20 * dt))
end

function Movement:_rayParams(character)
    local params = RaycastParams.new()
    params.FilterType = Enum.RaycastFilterType.Exclude
    local ignore = { character }
    local actors = self.workspace:FindFirstChild("Players")
    if actors then table.insert(ignore, actors) end
    
    for _, player in ipairs(game:GetService("Players"):GetPlayers()) do
        if player.Character and player.Character ~= character then
            table.insert(ignore, player.Character)
        end
    end
    params.FilterDescendantsInstances = ignore
    params.RespectCanCollide = true
    if self.ctx.killerDoors then self.ctx.killerDoors:Configure(params, character) end
    return params
end

function Movement:_supported(position, params)
    local hit = self.workspace:Raycast(position + UP * 2, -UP * 9, params)
    return hit ~= nil and hit.Normal.Y >= 0.35
end

function Movement:_standHeight(root, humanoid)
    local height = humanoid.HipHeight + root.Size.Y * 0.5
    local character = humanoid.Parent or root.Parent or self.character or self.player.Character
    local rigTypes = Enum.HumanoidRigType
    local r6 = rigTypes and humanoid.RigType == rigTypes.R6
    local r15 = rigTypes and humanoid.RigType == rigTypes.R15
    if character and not r15 then
        local leg = character:FindFirstChild("Left Leg") or character:FindFirstChild("Right Leg")
        if r6 or leg then height += leg and leg.Size.Y or 2 end
    end
    return math.max(1, height)
end

function Movement:_safeSurface(hit)
    if not hit or not hit.Position or not hit.Normal or hit.Normal.Y < 0.55 then return false end
    local fallen = tonumber(self.workspace.FallenPartsDestroyHeight) or -500
    if hit.Position.Y <= fallen + 10 then return false end
    local object = hit.Instance
    self.surfaceCache = self.surfaceCache or setmetatable({}, {__mode = "k"})
    local time = os.clock()
    local cached = object and self.surfaceCache[object]
    if cached and time < cached.expires then return cached.safe end
    local original = object
    local function result(safe)
        if original then self.surfaceCache[original] = {safe = safe, expires = time + 0.8} end
        return safe
    end
    for _ = 1, 6 do
        if not object then break end
        local name = string.lower(object.Name or "")
        for _, token in ipairs({"killbrick", "killfloor", "killplane", "killzone", "deathfloor", "deathplane", "deathzone", "lava", "voidfloor"}) do
            if string.find(name, token, 1, true) then return result(false) end
        end
        if type(object.GetAttribute) == "function" then
            for _, attribute in ipairs({"KillOnTouch", "Lethal", "KillBrick", "InstantKill", "Deadly", "KillsPlayers"}) do
                if object:GetAttribute(attribute) == true then return result(false) end
            end
        end
        object = object.Parent
    end
    return result(true)
end

function Movement:_rootGoal(position, root, humanoid, params)
    local height = self:_standHeight(root, humanoid)
    local hit = self.workspace:Raycast(position + UP * 2, -UP * (height + 6), params)
    return self:_safeSurface(hit) and hit.Position + UP * height or position
end

function Movement:_bodyClear(a, b, direction, height, bodyHeight, radius, params)
    if (b - a).Magnitude < 0.05 then return true end
    local side = direction:Cross(UP) * radius
    for _, offset in ipairs({ZERO, side, -side}) do
        for _, y in ipairs({-height + 0.35, 0, bodyHeight - height - 0.2}) do
            if self.workspace:Raycast(a + offset + UP * y, b - a, params) then return false end
        end
    end
    return true
end

function Movement:_dropCandidate(root, humanoid, destination, params, now)
    if self.settings.AllowDrops == false or humanoid.FloorMaterial == Enum.Material.Air then return nil end
    local mode = self.options.mode
    if mode ~= "chase" and mode ~= "flee" and self.options.sprint ~= true then return nil end
    if destination.Y >= root.Position.Y - 2.8 then return nil end
    local height = self:_standHeight(root, humanoid)
    local bodyHeight = math.max(height + root.Size.Y * 0.5 + 0.75, 4)
    local maxDrop = math.clamp(tonumber(self.settings.MaxDropHeight) or 40, 3, 80)
    local radius = math.clamp(math.max(root.Size.X, root.Size.Z) * 0.5 + 0.35, 1.25, 3)
    local floor = self.workspace:Raycast(root.Position + UP * 2, -UP * (height + 6), params)
    if not self:_safeSurface(floor) then return nil end
    local startY = floor.Position.Y
    local displacement = flat(destination - root.Position)
    local heading = unit(displacement)
    local sameColumn = displacement.Magnitude < 1
    if sameColumn then
        heading = self.direction.Magnitude > 0.1 and self.direction or unit(flat(root.CFrame.LookVector))
    end
    if heading.Magnitude < 0.1 then return nil end
    local angles = sameColumn and {0, 45, -45, 90, -90, 180} or {0, 20, -20}
    local speed = math.clamp(math.max(humanoid.WalkSpeed, self.sprint and self.sprint.CurrentSprintSpeed or 0), 6, 40)
    local gravity = math.max(1, tonumber(self.workspace.Gravity) or 196.2)
    local desiredRange = math.clamp(displacement.Magnitude, 18, 32)
    local bestCandidate, bestScore
    for _, degrees in ipairs(angles) do
        local angle = math.rad(degrees)
        local direction = Vector3.new(heading.X * math.cos(angle) - heading.Z * math.sin(angle), 0,
            heading.X * math.sin(angle) + heading.Z * math.cos(angle))
        local side = direction:Cross(UP) * radius
        local profile, rejected, edgeDistance, neededDistance = {}, false, nil, desiredRange
        local previousY = startY
        for distance = 0, 64, 2 do
            local center = root.Position + direction * distance
            local low, high, centerHit = math.huge, -math.huge, nil
            for index, offset in ipairs({ZERO, side, -side}) do
                local top = Vector3.new(center.X, startY + 2, center.Z) + offset
                local hit = self.workspace:Raycast(top, -UP * (maxDrop + 4), params)
                if not self:_safeSurface(hit) then rejected = true; break end
                if index == 1 then centerHit = hit end
                low, high = math.min(low, hit.Position.Y), math.max(high, hit.Position.Y)
            end
            if rejected or high - low > 1.75 or high > previousY + 1.25
                or startY - low > maxDrop or high > startY + 0.75 then rejected = true; break end
            local floorY = centerHit.Position.Y
            local point = Vector3.new(center.X, floorY + height, center.Z)
            table.insert(profile, {position = point, distance = distance, floorY = floorY})
            if startY - floorY >= 3 then
                edgeDistance = edgeDistance or distance
                local flight = math.sqrt(2 * (startY - floorY) / gravity)
                neededDistance = math.max(neededDistance, edgeDistance + speed * flight + radius * 2 + 2)
            end
            previousY = floorY
            if edgeDistance and distance >= neededDistance then break end
        end
        local last = profile[#profile]
        if not rejected and edgeDistance and last and last.distance >= neededDistance
            and last.floorY + height >= destination.Y - 3.5 then
            local landing = last.position

            local highEnd = Vector3.new(landing.X, root.Position.Y, landing.Z)
            local clear = self:_bodyClear(root.Position, highEnd, direction, height, bodyHeight, radius, params)
            local previous = profile[1]
            for _, point in ipairs(profile) do
                if not clear then break end
                if point.distance >= edgeDistance + radius + 0.5 then
                    local highPoint = Vector3.new(point.position.X, root.Position.Y, point.position.Z)
                    clear = self:_bodyClear(highPoint, point.position, direction, height, bodyHeight, radius, params)
                end
                if clear and previous and math.abs(previous.floorY - point.floorY) < 1.75 then
                    clear = self:_bodyClear(previous.position, point.position, direction, height, bodyHeight, radius, params)
                end
                previous = point
            end
            if clear then
                local candidate = {landing = landing, direction = direction, startY = root.Position.Y,
                    started = now, expires = now + math.clamp(last.distance / speed + math.sqrt(2 * maxDrop / gravity) + 1, 2, 6),
                    leftGround = false, descended = false}
                if not sameColumn then return candidate end
                local score = edgeDistance + last.distance * 0.05 + (1 - direction:Dot(heading)) * 1.5
                if not bestScore or score < bestScore then bestCandidate, bestScore = candidate, score end
            end
        end
    end
    return bestCandidate
end

function Movement:_advanceDrop(root, humanoid, now)
    local drop = self.drop
    if not drop then return nil end
    local airborne = humanoid.FloorMaterial == Enum.Material.Air
    drop.leftGround = drop.leftGround or airborne
    drop.descended = drop.descended or root.Position.Y < drop.startY - 1.8
    if (drop.descended and not airborne and (drop.leftGround or root.Position.Y < drop.startY - 3)) or now > drop.expires then
        if airborne then self.airDirection = drop.direction end
        self.drop = nil
        self.forcePlan, self.nextPlan, self.nextRay = true, 0, 0
        self:_clearRoute()
        return nil
    end
    self.pathStatus = airborne and "Dropping toward landing" or "Running off ledge"
    local remaining = flat(drop.landing - root.Position):Dot(drop.direction)
    return remaining > 2 and drop.landing or root.Position + drop.direction * 6
end

function Movement:_clearLine(from, to, params)
    local delta = to - from
    local planar = flat(delta)
    if math.abs(delta.Y) > 5 then return false end
    if planar.Magnitude < 0.5 then return math.abs(delta.Y) < 1.5 end
    local side = unit(planar):Cross(UP) * 1.25
    for _, offset in ipairs({ZERO, side, -side}) do
        local start = from + offset
        if self.workspace:Raycast(start, delta, params) then return false end
    end
    
    local samples = math.clamp(math.ceil(planar.Magnitude / 7), 1, 12)
    for i = 1, samples do
        if not self:_supported(from:Lerp(to, i / samples), params) then return false end
    end
    return true
end

function Movement:_plan(root, humanoid, now)
    if self.drop or self.routeCommitted or humanoid.FloorMaterial == Enum.Material.Air then return end
    if self.planning or not self.goal or now < self.nextPlan then return end
    local mode = self.options.mode
    local interval = mode == "chase" and 0.65 or (mode == "flee" and 1.0 or 1.5)
    local moved = not self.plannedGoal or (self.plannedGoal - self.goal).Magnitude > (mode == "chase" and 5 or 7)

    local dynamic = mode == "chase" or mode == "assist" or mode == "combo"
    local expired = dynamic and now - (self.lastPlan or 0) > (mode == "chase" and 1.5 or 3)
    if not self.forcePlan and self.route and not moved and not expired then return end
    self.forcePlan = false
    self.planning = true
    self.nextPlan = now + interval
    local goal = self.goal
    local start = root.Position
    local revision = self.revision
    local character = self.character
    local radius = math.clamp(math.max(root.Size.X, root.Size.Z) * 0.5 + 0.5, 1.5, 3)
    local agentHeight = math.clamp(self:_standHeight(root, humanoid) + root.Size.Y * 0.5 + 1, 4, 10)
    local jumpEnabled = self.settings.Jump ~= false and humanoid:GetStateEnabled(Enum.HumanoidStateType.Jumping)
        and ((humanoid.UseJumpPower and humanoid.JumpPower > 0) or (not humanoid.UseJumpPower and humanoid.JumpHeight > 0))
    local path = self.pathfinding:CreatePath({AgentRadius = radius, AgentHeight = agentHeight,
        AgentCanJump = jumpEnabled, AgentCanClimb = true, WaypointSpacing = 4})
    self.pathStatus = "Computing"
    task.spawn(function()
        local ok = pcall(path.ComputeAsync, path, start, goal)
        self.planning = false
        if self.destroyed or revision ~= self.revision or character ~= self.character or not self.goal then path:Destroy(); return end
        if (self.goal - goal).Magnitude > 20 then
            self.forcePlan = true
            self.nextPlan = 0
            path:Destroy()
            return
        end
        if ok and path.Status == Enum.PathStatus.Success then
            local route = {}
            local routeParams = self:_rayParams(character)
            for _, waypoint in ipairs(path:GetWaypoints()) do
                table.insert(route, {Position = self:_rootGoal(waypoint.Position, root, humanoid, routeParams),
                    Action = waypoint.Action, Label = waypoint.Label})
            end
            if #route >= 2 then
                self:_clearRoute()
                self.route = route
                self.path = path
                self.plannedGoal = goal
                self.lastPlan = os.clock()
                self.pathStatus = "Following"
                
                local closestIndex, closestDistance = 2, math.huge
                local params = self:_rayParams(character)
                for i = 2, math.min(#route, 8) do
                    local d = flat(route[i].Position - root.Position).Magnitude
                    if route[i].Action == Enum.PathWaypointAction.Jump then break end
                    if d < closestDistance and self:_clearLine(root.Position, route[i].Position, params) then
                        closestIndex, closestDistance = i, d
                    end
                end
                self.routeIndex = closestIndex
                self.blockedConnection = path.Blocked:Connect(function(index)
                    if index >= self.routeIndex then
                        self.routeBlocked = true
                        self.forcePlan = true
                        self.nextPlan = math.min(self.nextPlan, os.clock() + 0.15)
                    end
                end)
            else
                self.pathStatus = "Empty route; retrying"
                self.forcePlan = true
                path:Destroy()
            end
        else
            self.pathStatus = "No route; retrying"
            self.forcePlan = true
            path:Destroy()
        end
    end)
end

function Movement:_localCorridor(root, goal, params, now)
    local old = self.localStep
    if old and now < old.expires and flat(old.point - root.Position).Magnitude > 2
        and self:_clearLine(root.Position, old.point, params) then return old.point end
    local toward = unit(goal - root.Position)
    if toward.Magnitude < 0.1 then toward = unit(root.CFrame.LookVector) end
    local best, bestScore
    for _, degrees in ipairs({0, 35, -35, 70, -70, 110, -110, 150, -150, 180}) do
        local angle = math.rad(degrees)
        local heading = Vector3.new(toward.X * math.cos(angle) - toward.Z * math.sin(angle), 0,
            toward.X * math.sin(angle) + toward.Z * math.cos(angle))
        local point = root.Position + heading * 8
        if self:_clearLine(root.Position, point, params) then
            local score = heading:Dot(toward) * 5 + heading:Dot(self.direction) * 3
            if not bestScore or score > bestScore then best, bestScore = point, score end
        end
    end
    self.localStep = best and {point = best, expires = now + 0.7} or nil
    if best then self.pathStatus = "Following local exit while planning" end
    return best
end

function Movement:_jump(humanoid, now)
    if self.settings.Jump == false then return end
    if now < self.nextJump or humanoid.FloorMaterial == Enum.Material.Air then return end
    if not humanoid:GetStateEnabled(Enum.HumanoidStateType.Jumping) then return end
    if (humanoid.UseJumpPower and humanoid.JumpPower <= 0) or (not humanoid.UseJumpPower and humanoid.JumpHeight <= 0) then return end
    humanoid.Jump = true
    self.nextJump = now + 1.05
end

function Movement:_step(dt)
    if self.destroyed then return end
    if (not self.goal or not self.ownsMovement) and not self.evasionContext
        and not self.faceTarget and not self.facingHumanoid and not self.cameraTarget then return end
    local now = os.clock()
    local character = self.player.Character
    local humanoid = character and character:FindFirstChildOfClass("Humanoid")
    local root = character and character:FindFirstChild("HumanoidRootPart")
    if not humanoid or not root or humanoid.Health <= 0 then
        local temporaryEvasion = self.evasionContext and self.evasionContext.temporary and not self.goal
        self.cameraTarget, self.cameraUntil = nil, nil
    self.pickupCameraTarget, self.pickupCameraUntil = nil, nil
        self.evasion, self.evasionContext, self.finishedEvasion = nil, nil, nil
        self.drop, self.airDirection, self.wasAirborne = nil, nil, nil
        self.recovering, self.emergencyUntil, self.staminaRole, self.paceRecovery = false, nil, nil, false
        if self.character then
            self.character = nil
            self.revision += 1
            self:_clearRoute()
        end
        self:_restoreFacing()
        self:_setSprint(false)
        if temporaryEvasion then self:_restoreSprintFallback(); self:_releaseControl() end
        self.direction = ZERO
        self.status = "Waiting for character"
        return
    end
    if self.character ~= character then
        local faceTarget, faceUntil, faceCharacter = self.faceTarget, self.faceUntil, self.faceCharacter
        self:_restoreFacing()
        if faceCharacter == character then
            self.faceTarget, self.faceUntil, self.faceCharacter = faceTarget, faceUntil, faceCharacter
        end
        self.character = character
        if self.evasionContext and self.evasionContext.character ~= character then
            self:_finishEvasion(humanoid)
            self.finishedEvasion = nil
        end
        self.drop, self.airDirection, self.wasAirborne = nil, nil, nil
        self.recovering, self.emergencyUntil, self.staminaRole, self.paceRecovery = false, nil, nil, false
        self.revision += 1
        self:_clearRoute()
        self.nextPlan, self.nextRay = 0, 0
        self.lastPosition = root.Position
        self.framePosition = root.Position
        self.lastProgress = now
    end
    if self.framePosition then
        local displacement = (root.Position - self.framePosition).Magnitude
        if displacement > math.max(35, (humanoid.WalkSpeed or 16) * dt * 5) then

            self.revision += 1
            self:_clearRoute()
            self.evasion, self.evasionContext, self.finishedEvasion = nil, nil, nil
            self.drop, self.airDirection, self.wasAirborne, self.hazardRoute = nil, nil, nil, nil
            self.direct, self.forcePlan, self.nextPlan, self.nextRay = false, true, 0, 0
            self.localStep, self.direction = nil, ZERO
            self.lastPosition, self.lastProgress = root.Position, now
        end
        self.progressDistance = (self.progressDistance or 0) + flat(root.Position - self.framePosition).Magnitude
    end
    self.framePosition = root.Position
    if not self.lastPosition or flat(root.Position - self.lastPosition).Magnitude > 1 then
        self.lastPosition, self.lastProgress = root.Position, now
    end
    local jumpSetting = self.settings.Jump ~= false
    if self.lastJumpSetting ~= jumpSetting then
        if self.lastJumpSetting ~= nil then
            self.revision += 1
            self:_clearRoute()
            self.nextPlan = 0
        end
        self.lastJumpSetting = jumpSetting
    end
    local nativeActor = self.sense.actor
    local nativeSkate = nativeActor and nativeActor.ActorName == "Veeronica" and nativeActor.Rig == character
        and nativeActor.State and nativeActor.State.isSkating
    if self.sense.movementLocked or nativeSkate then

        if not nativeSkate then self:_setSprint(false) end
        if self.drop then self.drop.expires += dt end
        self.lastProgress = now
        self.status = "Ability controls movement"
        return
    end
    if self.ownsMovement then self:_suspendShiftLock() end
    self:_faceStep(root, humanoid, now, dt)
    if not self.ownsMovement or (not self.goal and not self.evasionContext) then return end
    local committedPosition = self:_advanceDrop(root, humanoid, now)
    local airborne = humanoid.FloorMaterial == Enum.Material.Air
    if airborne then
        if not self.wasAirborne then
            local airborneGoal = self.goal or (self.evasion and self.evasion.goal) or root.Position
            self.airDirection = self.drop and self.drop.direction or (self.direction.Magnitude > 0.1 and self.direction or unit(airborneGoal - root.Position))
            if not self.drop and not self.routeCommitted then
                self.revision += 1
                self:_clearRoute()
            end
        end
    elseif self.wasAirborne then
        self.airDirection = nil
        self.forcePlan, self.nextPlan, self.nextRay = true, 0, 0
    end
    self.wasAirborne = airborne
    if not self.goal and self.evasionContext and (self.evasionContext.phase == "rejoin"
        or not self.evasion or now >= self.evasion.expires) then
        self:_beginEvasionRejoin(now)
        self:_finishEvasion(humanoid)
        return
    end
    if root.Anchored or character:GetAttribute("Ragdolling") or humanoid.WalkSpeed <= 0.1 then
        humanoid:Move(ZERO, false)
        self:_setSprint(false)
        self.direction = ZERO
        self.lastProgress = now
        self.status = "Movement locked by game"
        return
    end
    local params = self:_rayParams(character)
    if self:_evasionStep(root, humanoid, params, now, dt, airborne) then return end
    if not self.goal then return end
    local destination = self:_rootGoal(self.goal, root, humanoid, params)
    local goalDelta = destination - root.Position
    local arrival = tonumber(self.options.arrival) or 3
    local finalRouteLeg = not self.routeCommitted or (self.route and self.routeIndex >= #self.route)
    if not self.drop and not airborne and finalRouteLeg and flat(goalDelta).Magnitude <= arrival
        and math.abs(goalDelta.Y) < 2.25 and self:_clearLine(root.Position, destination, params) then
        self.routeCommitted, self.committedGoal = false, nil
        self.goalReached = true
        self.direction = ZERO
        humanoid:Move(ZERO, false)
        self:_setSprint(false)
        self.status = "Arrived"
        self.lastProgress = now
        return
    end
    self.goalReached = false
    if not self.drop and not airborne and not self.routeCommitted and now >= self.nextRay then
        self.direct = flat(goalDelta).Magnitude < 80 and self:_clearLine(root.Position, destination, params)
        self.nextRay = now + 0.18
        if not self.direct and now >= (self.nextDropScan or 0) then
            self.nextDropScan = now + 0.45
            local candidate = self:_dropCandidate(root, humanoid, destination, params, now)
            if candidate then
                self.drop = candidate
                self.revision += 1
                self:_clearRoute()
                self.airDirection = candidate.direction
                committedPosition = self:_advanceDrop(root, humanoid, now)
            end
        end
    end
    if not self.direct and not self.drop and not airborne then self:_plan(root, humanoid, now) end
    local nextPosition = nil
    if committedPosition then
        nextPosition = committedPosition
    elseif airborne then
        if self.routeCommitted and (self.routeJumpUntil or 0) > now and self.route then
            local waypoint = self.route[self.routeIndex]
            if waypoint and waypoint.Action == Enum.PathWaypointAction.Jump and self.route[self.routeIndex + 1] then
                self.routeIndex += 1
                waypoint = self.route[self.routeIndex]
            end
            nextPosition = waypoint and waypoint.Position
            self.pathStatus = "Following planned jump landing"
        end
        if not nextPosition then
            local heading = self.airDirection or self.direction
            nextPosition = root.Position + heading * 8
            self.pathStatus = "Maintaining airborne direction"
        end
    elseif self.direct then
        nextPosition = destination
        self.pathStatus = "Direct corridor"
    elseif self.route then
        local waypoint = self.route[self.routeIndex]
        local reach = math.max(2.5, humanoid.WalkSpeed * dt * 1.5)
        local function reachDistance(index)
            if not self.routeCommitted then return reach end
            local previous, current, following = self.route[index - 1], self.route[index], self.route[index + 1]
            if previous and current and following then
                local incoming, outgoing = unit(current.Position - previous.Position), unit(following.Position - current.Position)
                if incoming:Dot(outgoing) < 0.8 then return math.max(0.85, humanoid.WalkSpeed * dt * 1.25) end
            end
            return math.min(reach, 1.75)
        end
        while waypoint and flat(waypoint.Position - root.Position).Magnitude < reachDistance(self.routeIndex)
            and math.abs(waypoint.Position.Y - root.Position.Y) < 2.5
            and (not self.routeCommitted or self.workspace:Raycast(root.Position, waypoint.Position - root.Position, params) == nil) do
            if waypoint.Action == Enum.PathWaypointAction.Jump then
                self:_jump(humanoid, now)
                self.routeJumpUntil = now + 1.5
            end
            self.routeIndex += 1
            waypoint = self.route[self.routeIndex]
        end
        if waypoint then
            nextPosition = waypoint.Position
            if waypoint.Action == Enum.PathWaypointAction.Jump and flat(waypoint.Position - root.Position).Magnitude < 7 then
                self:_jump(humanoid, now)
                self.routeJumpUntil = now + 1.5
            end
        else
            self.routeCommitted, self.committedGoal = false, nil
            self.route = nil
            self.forcePlan = true
            self.nextPlan = 0
        end
    end
    if not nextPosition then

        local ahead = root.Position + self.direction * 5
        if self.direction.Magnitude > 0.1 and self:_clearLine(root.Position, ahead, params) then
            nextPosition = ahead
        elseif self:_clearLine(root.Position, root.Position + unit(goalDelta) * 4, params) then
            nextPosition = root.Position + unit(goalDelta) * 4
        elseif not airborne then
            nextPosition = self:_localCorridor(root, destination, params, now)
        end
    end
    if nextPosition and not airborne and not self.drop and self._hazardWaypoint then
        nextPosition = self:_hazardWaypoint(root, humanoid, nextPosition, params, now)
    end
    local desired = nextPosition and unit(nextPosition - root.Position) or ZERO
    if desired.Magnitude > 0.1 then
        if not self.lastPosition or flat(root.Position - self.lastPosition).Magnitude > 1 then
            self.lastPosition = root.Position
            self.lastProgress = now
        elseif not airborne and not self.drop and now - self.lastProgress > 1.1
            and now - (self.lastRecovery or 0) > 0.9 then
            self:_jump(humanoid, now)
            self.forcePlan = true
            self.nextPlan = 0
            self.lastRecovery = now
            self.pathStatus = "Recovering from obstacle"
            if self.routeCommitted and now - self.lastProgress > 2.4 then
                self.routeCommitted, self.committedGoal = false, nil
                self.routeFailure = "Validated route blocked; requesting replacement"
            end
        end
        if airborne or self.drop then self.lastProgress = now end

        local alpha = 1 - math.exp(-12 * dt)
        local blend = self.direction:Lerp(desired, alpha)
        self.direction = blend.Magnitude > 0.05 and blend.Unit or desired
        
        if self.direction:Dot(desired) < 0.1 then self.direction = desired end
        if self.HazardPenalty and self:HazardPenalty(root.Position,
            root.Position + self.direction * math.max(2, humanoid.WalkSpeed * dt * 2)) > 0 then
            
            self.direction = desired
        end
        if self.routeCommitted and not airborne and not self:_clearLine(root.Position,
            root.Position + self.direction * math.max(1.5, humanoid.WalkSpeed * dt * 2), params) then
            self.direction = desired
        end
    else
        self.direction = ZERO
    end
    humanoid:Move(self.direction, false)
    self:_sprintPolicy(self.direction.Magnitude > 0.1, now)
    self.status = self.options.mode == "flee" and "Escaping" or (self.options.mode == "chase" and "Pursuing" or "Travelling")
end

function Movement:GetDiagnostics()
    local stamina, maximum = self:GetStamina()
    local reserve, resume = self:_reservePolicy()
    local stalledFor = self.ownsMovement and self.goal and math.max(0, os.clock() - (self.lastProgress or os.clock())) or 0
    return {status = self.status, path = self.pathStatus, sprinting = self.sprintHeld == true,
        sprintMode = self.sprintMode, stamina = stamina, maxStamina = maximum,
        recovering = self.recovering, reached = self.goalReached, reserve = reserve, resume = resume,
        dropping = self.drop ~= nil, stalledFor = stalledFor, routeIndex = self.routeIndex,
        routeCount = self.route and #self.route or 0, routeCommitted = self.routeCommitted == true,
        blocked = self.routeBlocked == true or stalledFor > 1.1, routeFailure = self.routeFailure,
        noRoute = self.goal ~= nil and not self.route and not self.direct and not self.drop,
        progressDistance = self.progressDistance or 0}
end

function Movement:Stop()
    self.evasion, self.evasionContext, self.finishedEvasion = nil, nil, nil
    self.cameraTarget, self.cameraUntil = nil, nil
    self.pickupCameraTarget, self.pickupCameraUntil = nil, nil
    self.attackAim = nil
    self:_restoreAttackFacing(true)
    self:_restoreFacing()
    self.goal = nil
    self.drop, self.airDirection, self.wasAirborne = nil, nil, nil
    self.recovering, self.emergencyUntil, self.staminaRole, self.paceRecovery = false, nil, nil, false
    self.nextDropScan = 0
    self.localStep, self.routeFailure, self.lastRecovery = nil, nil, nil
    self.hazardRoute, self.nextHazardPlan = nil, nil
    self.routeJumpUntil = nil
    self.framePosition, self.progressDistance = nil, 0
    self.revision += 1
    self.direction = ZERO
    self.goalReached = false
    self:_clearRoute()
    self:_setSprint(false)
    self:_restoreSprintFallback()
    local character = self.player.Character
    local humanoid = character and character:FindFirstChildOfClass("Humanoid")
    if humanoid and self.ownsMovement then humanoid:Move(ZERO, false) end
    self:_releaseControl()
    self.status, self.pathStatus = "Idle", "Idle"
    self.lastPosition = nil
    self.lastProgress = os.clock()
    self.nextPlan = 0
end

function Movement:Destroy()
    if self.destroyed then return end
    self:Stop()
    self.destroyed = true
    self.runService:UnbindFromRenderStep(self.bindName)
    self.runService:UnbindFromRenderStep(self.cameraBindName)
    self.runService:UnbindFromRenderStep(self.aimBindName)
end

return Movement

end)()

local function installHazardNavigation(Movement)
    local UP = Vector3.new(0, 1, 0)
    local function flat(v) return Vector3.new(v.X, 0, v.Z) end
    local function center(h)
        if h.model and not h.model.Parent then return nil end
        return h.root and h.root.Parent and h.root.Position or h.position
    end
    function Movement:HazardPenalty(from, to, hazards)
        local cost, first, nearest = 0, nil, math.huge
        for _, h in ipairs(hazards or self.sense.hazards or {}) do
            local p = center(h)
            if h.avoid ~= false and p and math.abs(p.Y - from.Y) < (h.height or 8) then
                local delta = flat(to - from)
                local r = math.max(1, tonumber(h.radius) or 4) + 1.6
                local start, finish = flat(from - p).Magnitude, flat(to - p).Magnitude
                local t = delta:Dot(delta) > 0.001 and math.clamp(flat(p - from):Dot(delta) / delta:Dot(delta), 0, 1) or 0
                local d = flat(from + delta * t - p).Magnitude
                
                local exiting = start < r and finish > start + 0.5 and d >= start - 0.2
                if d < r and not exiting then
                    cost += (r - d + 1) * (h.dynamic and 90 or 60)
                    if start < nearest then first, nearest = h, start end
                end
            end
        end
        return cost, first
    end

    function Movement:_hazardWaypoint(root, humanoid, destination, params, now)
        local hazards = self.sense.hazards or {}
        local cost, hazard = self:HazardPenalty(root.Position, destination, hazards)
        if cost <= 0 then self.hazardRoute = nil; return destination end
        local retained = self.hazardRoute
        if retained then
            local p = center(retained.hazard)
            if now > retained.expires or not p or flat(p - retained.center).Magnitude > 4
                or flat(destination - retained.destination).Magnitude > 24 then
                self.hazardRoute = nil
                self.nextHazardPlan = 0
            else
                while retained.points[retained.index] and flat(retained.points[retained.index] - root.Position).Magnitude < 1.5 do
                    retained.index += 1
                end
                local point = retained.points[retained.index]
                if point and self:HazardPenalty(root.Position, point, hazards) == 0
                    and self:_clearLine(root.Position, point, params) then return point end
                self.hazardRoute = nil
                self.nextHazardPlan = 0
            end
        end
        if not hazard or now < (self.nextHazardPlan or 0) then return destination end
        self.nextHazardPlan = now + 0.35
        local origin, p = root.Position, center(hazard)
        if not p or flat(p - origin).Magnitude > 55 then return destination end
        local radius = (math.max(1, tonumber(hazard.radius) or 4) + 1.6) * 1.25 + 1
        local height = self:_standHeight(root, humanoid)
        local nodes = {origin, destination}
        local angle = math.atan2(origin.Z - p.Z, origin.X - p.X)
        for i = 0, 7 do
            local theta = angle + i * math.pi / 4
            local probe = Vector3.new(p.X + math.cos(theta) * radius, origin.Y, p.Z + math.sin(theta) * radius)
            local hit = self.workspace:Raycast(probe + UP * 3, -UP * (height + 7), params)
            if self:_safeSurface(hit) then
                local point = hit.Position + UP * height
                if math.abs(point.Y - origin.Y) < 3 then nodes[i + 3] = point end
            end
        end
        local dist, previous, visited, edges = {[1] = 0}, {}, {}, {}
        local function edge(a, b)
            if not nodes[a] or not nodes[b] then return false end
            local key = math.min(a, b) * 20 + math.max(a, b)
            if edges[key] ~= nil then return edges[key] end
            local safe = self:HazardPenalty(nodes[a], nodes[b], hazards) == 0
                and self:_clearLine(nodes[a], nodes[b], params)
            edges[key] = safe
            return safe
        end

        for _ = 1, 10 do
            local current, best
            for i = 1, 10 do if nodes[i] and not visited[i] and dist[i] and (not best or dist[i] < best) then current, best = i, dist[i] end end
            if not current or current == 2 then break end
            visited[current] = true
            for nextIndex = 1, 10 do
                local adjacent = current <= 2 or nextIndex <= 2 or math.abs(current - nextIndex) == 1 or math.abs(current - nextIndex) == 7
                if adjacent and not visited[nextIndex] and edge(current, nextIndex) then
                    local length = (nodes[nextIndex] - nodes[current]).Magnitude
                    local candidate = best + length
                    if not dist[nextIndex] or candidate < dist[nextIndex] then dist[nextIndex], previous[nextIndex] = candidate, current end
                end
            end
        end
        if dist[2] then
            local points, index = {}, previous[2]
            while index and index ~= 1 do table.insert(points, 1, nodes[index]); index = previous[index] end
            if #points > 0 then
                self.hazardRoute = {points = points, index = 1, hazard = hazard, center = p, destination = destination,
                    expires = now + math.clamp(dist[2] / math.max(humanoid.WalkSpeed or 12, 6) + 2, 3, 9)}
                self.pathStatus = "Going around " .. tostring(hazard.kind or "hazard")
                return points[1]
            end
        end

        return destination
    end
end

installHazardNavigation(Movement)

local Ability = (function()

local Ability = {}
Ability.__index = Ability

local function loadModule(root, path)
    local node = root
    for word in string.gmatch(path, "[^/]+") do
        node = node and node:FindFirstChild(word)
    end
    if not node or not node:IsA("ModuleScript") then return nil end
    local ok, result = pcall(require, node)
    return ok and type(result) == "table" and result or nil
end

local function rootOf(model)
    return model and (model:FindFirstChild("HumanoidRootPart") or model.PrimaryPart)
end

local function horizontal(v)
    return Vector3.new(v.X, 0, v.Z)
end

local function value(config, key, fallback)
    local v = config and config[key]
    return type(v) == "number" and v or fallback
end

local function nested(config, group, key, fallback)
    local t = config and config[group]
    return type(t) == "table" and value(t, key, fallback) or fallback
end

local function isAlive(model)
    local hum = model and model:FindFirstChildOfClass("Humanoid")
    return hum and hum.Health > 0 and rootOf(model) ~= nil
end

function Ability.new(ctx)
    local self = setmetatable({}, Ability)
    self.ctx = ctx
    self.player = ctx.player or game:GetService("Players").LocalPlayer
    self.rs = ctx.ReplicatedStorage or game:GetService("ReplicatedStorage")
    self.actors = ctx.actors or loadModule(self.rs, "Modules/Gameplay/Actors")
    self.network = ctx.network or loadModule(self.rs, "Modules/Network/Network")
    self.sprinting = loadModule(self.rs, "Systems/Character/Game/Sprinting")
    self.statuses = loadModule(self.rs, "Modules/Gameplay/Statuses")
    self.lastAttempt = {}
    self.held = {}
    self.nextAction = 0
    self.actionSerial = 0
    self.sequence = nil
    self.nativeControlUntil = 0
    self.inputReleases = {}
    self.aimUntil = 0
    self.destroyed = false
    self.animCache = setmetatable({}, {__mode = "k"})
    self:InstallTargeting()
    return self
end

function Ability:GetActor(model)
    if not self.actors or not self.actors.CurrentActors then return nil end
    if not model then
        return self.actors.CurrentActors[self.player] or self.actors.CurrentActors[self.player.Character]
    end
    local actors = self.actors.CurrentActors
    if actors[model] then return actors[model] end
    for _, actor in pairs(actors) do
        if actor.Rig == model then return actor end
    end
    return nil
end

function Ability:Abilities(actor)
    local list = {}
    for name, def in pairs(actor and actor.Behavior and actor.Behavior.Abilities or {}) do list[name] = def end
    for name, def in pairs(actor and actor.CustomBehavior and actor.CustomBehavior.Abilities or {}) do list[name] = def end
    return list
end

function Ability:LOS(a, b)
    if not a or not b then return false end
    local params = RaycastParams.new()
    params.FilterType = Enum.RaycastFilterType.Exclude
    params.FilterDescendantsInstances = {a.Parent, b.Parent}
    params.RespectCanCollide = true
    params.IgnoreWater = true
    local hit = workspace:Raycast(a.Position, b.Position - a.Position, params)
    return hit == nil
end

function Ability:HasStatus(model, status)
    if model and model:GetAttribute(status) then return true end
    if self.statuses and self.statuses.PlayerHasStatus then
        local subject = game:GetService("Players"):GetPlayerFromCharacter(model)
        if subject then
            local ok, result = pcall(self.statuses.PlayerHasStatus, self.statuses, subject, status)
            return ok and result ~= nil and result ~= false
        end
    end
    return false
end

function Ability:Ready(actor, name, now)
    local d = self:Abilities(actor)[name]
    local confirmedParry = actor.ActorName == "Guest1337" and name == "Punch" and self:GetDefenseState(actor.Rig).parry
    if not d or (d.Disabled and not confirmedParry) or actor.AbilitiesDisabled == true then return false end
    if actor.DisabledAbilities and actor.DisabledAbilities[name] and not confirmedParry then return false end
    local char = actor.Rig
    if not char or char:GetAttribute("AbilitiesDisabled") or char:GetAttribute("Ragdolling")
        or char:GetAttribute("Stunned") or self:HasStatus(char, "Helpless") then return false end

    if confirmedParry then return now >= (self.lastAttempt[name] or 0) + 0.15 end
    local combo = self.noliCombo
    if name == "VoidRush" and combo and combo.actor == actor and not combo.sent
        and now >= combo.readyAt and now <= combo.expires then
        return now >= (self.lastAttempt[name] or 0) + 0.25
    end
    local charges = d.CurrentCharges
    if charges == nil and type(d.Charges) == "number" then charges = d.Charges end
    if type(charges) == "number" and charges <= 0
        and not (d.ChargesOptional or d.ChargesDisabled or workspace:GetAttribute("ChargesDisabled")) then return false end
    local cd = actor.Cooldowns and actor.Cooldowns[name]
    if type(cd) == "table" then
        if type(cd.Duration) == "number" and (cd.TimePast or 0) < cd.Duration then return false end
        local branch = cd[d.UsingCooldown or "Default"]
        if type(branch) == "table" and type(branch[1]) == "number"
            and branch[1] > workspace:GetServerTimeNow() then return false end
    end

    return now >= (self.lastAttempt[name] or 0) + 0.25
end

function Ability:InstallTargeting()
    local mouse = loadModule(self.rs, "Systems/Player/Miscellaneous/GetPlayerMousePosition")
    if not mouse or self.ctx.enableTargeting == false then return end
    self.mouse = mouse
    self.originalMouse = mouse.GetMousePos
    self.originalCamera = mouse.GetCameraCFrame
    local function getPoint()
        if self.destroyed then return nil end
        local cast = self.faceCast
        if cast and cast.managedPrediction and cast.predictor then return cast.predictor() end
        if os.clock() > self.aimUntil then return nil end
        if self.aimPosition then return self.aimPosition end
        local target = self.aimRoot
        local own = rootOf(self.player.Character)
        if not target or not target.Parent or not own then return nil end
        local windup = math.max(0, (self.aimWindup or 0) - (os.clock() - (self.aimBegan or os.clock())))
        return self:Predict(target, self.projectileSpeed or 150, windup, self.aimGravity)
    end
    self.mouseWrapper = function(module, ...)
        local point = getPoint()
        if point then return point end
        return self.originalMouse(module, ...)
    end
    self.cameraWrapper = function(module, ...)
        local point = getPoint()
        local camera = workspace.CurrentCamera
        if point and camera and (point - camera.CFrame.Position).Magnitude > 0.01 then
            return CFrame.lookAt(camera.CFrame.Position, point)
        end
        return self.originalCamera(module, ...)
    end
    if type(self.originalMouse) == "function" then mouse.GetMousePos = self.mouseWrapper end
    if type(self.originalCamera) == "function" then mouse.GetCameraCFrame = self.cameraWrapper end
end

function Ability:Predict(target, speed, windup, gravity)
    local own = rootOf(self.player.Character)
    if not own or not target then return nil end
    local velocity = target.AssemblyLinearVelocity or Vector3.new(0, 0, 0)
    local delay = math.max(0, windup or 0)
    local relative = target.Position + velocity * delay - own.Position
    local s = math.max(1, speed or 150)
    local a, b, c = velocity:Dot(velocity) - s * s, 2 * relative:Dot(velocity), relative:Dot(relative)
    local travel = relative.Magnitude / s
    if math.abs(a) < 0.0001 then
        if b < -0.0001 then travel = -c / b end
    else
        local discriminant = b * b - 4 * a * c
        if discriminant >= 0 then
            local t1, t2 = (-b - math.sqrt(discriminant)) / (2 * a), (-b + math.sqrt(discriminant)) / (2 * a)
            if t1 > 0 and t2 > 0 then travel = math.min(t1, t2)
            elseif t1 > 0 then travel = t1 elseif t2 > 0 then travel = t2 end
        end
    end
    travel = math.clamp(travel, 0, 2.2)
    return target.Position + velocity * math.clamp(delay + travel, 0, 2.2)
        + Vector3.new(0, math.max(0, gravity or 0) * travel * travel / 2, 0)
end

function Ability:Windup(actor, ability)
    local cfg = actor.Config or {}
    if actor.ActorName == "Chance" and ability == "Shoot" then return 0.9 end
    if (actor.ActorName == "JohnDoe" or actor.ActorName == "!JohnDoe_MARCH") and ability == "CorruptEnergy" then return 1.917 end
    if ability == "VoidRush" then return value(cfg, "VoidRushChargeLength", 1) end
    if ability == "DemonicPursuit" then return cfg.PursuitHold and cfg.PursuitHold.Max or 1.25 end
    if ability == "InfernalCry" then return value(cfg, "CryWindup", 0.7) end
    if ability == "Punch" and actor.ActorName == "Guest1337" and self:GetDefenseState(actor.Rig).parry then
        return value(cfg, "ParryWindupTime", 0.4)
    end

    if actor.ActorName == "1x1x1x1" then
        if ability == "MassInfection" then return value(cfg, "MassInfectionWindup", 1.7) end
        if ability == "Entanglement" then return value(cfg, "EntanglementWindup", 0.75) end
    end
    return value(cfg, ability .. "Windup", value(cfg, ability .. "WindupTime", nested(cfg, ability, "Windup", 0.1)))
end

function Ability:TravelSpeed(actor, ability, fallback)
    local cfg = actor.Config or {}
    if ability == "CorruptEnergy" and (actor.ActorName == "JohnDoe" or actor.ActorName == "!JohnDoe_MARCH") then
        return value(cfg, "DistanceBetweenSpikes", 4) / math.max(0.005, value(cfg, "DelayBetweenSpikeSummons", 0.045))
    end
    local aliases = {VoidRush = "VoidRushDashSpeed", Charge = "ChargingSpeed",
        Entanglement = "EntanglementSpeed", MassInfection = "MassInfectionShockwaveSpeed"}
    return value(cfg, aliases[ability] or ability .. "Speed",
        value(cfg, ability .. "ProjectileSpeed", nested(cfg, ability, "ProjectileSpeed", fallback or 150)))
end

function Ability:Aim(target, seconds, speed, windup, gravity)
    if not target then return end
    self.aimPosition = nil
    self.aimRoot = target
    self.aimUntil = os.clock() + (seconds or 1.5)
    self.projectileSpeed = speed or 150
    self.aimWindup = windup or 0
    self.aimBegan, self.aimGravity = os.clock(), gravity or 0
    if self.ctx.aim then pcall(self.ctx.aim, target, seconds or 1.5) end
end

function Ability:AimPoint(point, seconds)
    self.aimRoot, self.aimPosition = nil, point
    self.aimUntil = os.clock() + (seconds or 0.6)
    if self.ctx.face then pcall(self.ctx.face, point, math.min(seconds or 0.6, 1)) end
end

function Ability:_ClearAttackFacing()
    if self.faceCast and self.ctx.clearAttackFace then pcall(self.ctx.clearAttackFace) end
    self.faceCast = nil
end

function Ability:_TrackAttack(target, seconds, speed, windup, gravity)
    if not target or not target.Parent or not isAlive(target.Parent) then self:_ClearAttackFacing(); return end
    local now = os.clock()
    local face = {target = target, character = self.player.Character, untilTime = now + seconds,
        speed = speed or 150, windup = windup or 0, gravity = gravity or 0, began = now}

    face.predictor = function()
        if self.destroyed or self.faceCast ~= face or self.player.Character ~= face.character
            or os.clock() >= face.untilTime or not target.Parent or not isAlive(target.Parent) then return nil end
        local remainingWindup = math.max(0, face.windup - (os.clock() - face.began))
        return self:Predict(target, face.speed, remainingWindup, face.gravity)
    end
    self.faceCast = face
    if self.ctx.attackFace then
        pcall(self.ctx.attackFace, target, seconds, face.predictor)
    elseif self.ctx.face then
        local predicted = face.predictor()
        if predicted then pcall(self.ctx.face, predicted, math.min(seconds, 1)) end
    end
end

function Ability:_TrackAttackPoint(point, seconds)
    local face = {target = point, character = self.player.Character, untilTime = os.clock() + seconds}
    face.predictor = function()
        if self.destroyed or self.faceCast ~= face or self.player.Character ~= face.character
            or os.clock() >= face.untilTime then return nil end
        return point
    end
    self.faceCast = face
    if self.ctx.attackFace then pcall(self.ctx.attackFace, point, seconds, face.predictor)
    elseif self.ctx.face then pcall(self.ctx.face, point, math.min(seconds, 1)) end
end

function Ability:Use(actor, name, sense, target, hold, minInterval, speed)
    local now = sense.now or os.clock()
    if not self.network or not self:Ready(actor, name, now) then return false end
    if minInterval and now < (self.lastAttempt[name] or 0) + minInterval then return false end
    local d = self:Abilities(actor)[name]
    self.lastAttempt[name] = now
    speed = self:TravelSpeed(actor, name, speed)
    local windup = self:Windup(actor, name)
    local gravity = name == "Crystal" and nested(actor.Config, "Crystal", "ProjectileArc", 40) or 0
    if name == "Crystal" then windup += hold or 0 end
    local facingTime
    if target then
        self:Aim(target, math.max((hold or 0) + 1, windup + 0.6, 2.5), speed, windup, gravity)
        facingTime = name == "Shoot" and 1.25 or math.min(3, windup + (hold or 0) + 0.45)
        if name == "VoidRush" then facingTime = value(actor.Config, "VoidRushChargeLength", 1) + value(actor.Config, "VoidRushDashLength", 3.5) + 0.5 end
        if name == "DemonicPursuit" then facingTime = (hold or 1.25) + value(actor.Config, "PursuitLength", 0.8) + 0.6 end
        if name == "Charge" then facingTime = value(actor.Config, "ChargingDuration", 1.5) + 0.3 end
        if name == "WalkspeedOverride" then facingTime = value(actor.Config, "WalkspeedOverrideDuration", 2.5) + windup end
        if name == "CorruptEnergy" and (actor.ActorName == "JohnDoe" or actor.ActorName == "!JohnDoe_MARCH") then
            facingTime = math.max(3.6, windup + value(actor.Config, "SpikeAmount", 31) * value(actor.Config, "DelayBetweenSpikeSummons", 0.045) + 0.3)
        end
        self:_TrackAttack(target, facingTime, speed, windup, gravity)
    end
    local payload
    if type(d.ClientCallback) == "function" then
        local ok, result = pcall(d.ClientCallback, actor)
        if not ok or result == false then
            if target then self:_ClearAttackFacing() end
            return false
        end
        payload = result
    end
    actor.HeldAbilities = actor.HeldAbilities or {}
    actor.HeldAbilities[name] = true
    self.held[name] = {actor = actor, releaseAt = now + (hold or 0.15)}
    local ok, err = pcall(self.network.FireServerConnection, self.network,
        "UseActorAbility", "REMOTE_EVENT", name, payload)
    if not ok then
        actor.HeldAbilities[name] = nil
        self.held[name] = nil
        self.lastError = tostring(err)
        if target then self:_ClearAttackFacing() end
        return false
    end
    self.nextAction = now + math.max(hold or 0, 0.25)

    if name == "VoidRush" then self.nextAction = now + 0.25 end
    self.lastAction = name
    self.actionSerial += 1
    self.lastActionRecord = {serial = self.actionSerial, name = name, time = now,
        assisting = sense.assisting == true, targetRoot = target}
    if actor.ActorName == "Guest1337" and name == "Block" then
        self.guestBlockUntil = now + value(actor.Config, "BlockDuration", 1) + 0.1
    end
    if actor.ActorName == "Veeronica" and name == "Sk8" then self.skateOwned = actor end
    if name == "CorruptEnergy" and target and (actor.ActorName == "JohnDoe" or actor.ActorName == "!JohnDoe_MARCH") then
        self.corruptSteerUntil = now + facingTime
        self.nextAction = math.max(self.nextAction, self.corruptSteerUntil)
    end
    if target and (name == "Charge" or name == "WalkspeedOverride") then
        self.nativeControlUntil = math.max(self.nativeControlUntil, now + facingTime)
    end
    return true
end

function Ability:MovementLocked()
    local actor = self:GetActor()
    local char = actor and actor.Rig
    if not char then return false end
    if os.clock() < (self.nativeControlUntil or 0) then return true end
    if char.PrimaryPart and char.PrimaryPart.Anchored then return true end
    if self.sprinting and self.sprinting.isSpeedLocked then return true end
    local rush = char:GetAttribute("VoidRushState")
    if rush == "Charging" or rush == "Dashing" then return true end
    local pursuit = char:GetAttribute("PursuitState")
    if pursuit and pursuit ~= "Idle" and pursuit ~= "None" and pursuit ~= "Cancelled" then return true end
    if actor.State and (actor.State.isSkating or actor.State.IsCrystalEquipped) then return true end
    if actor.State and (actor.State.InFlight or (actor.State.DescentStoppers and next(actor.State.DescentStoppers))) then return true end
    if actor.State and (actor.State.GrabAimingSequence or actor.State.GrabbedRoot) then return true end
    
    if actor.Behavior and actor.Behavior.Observing and actor.Behavior.Generators ~= nil then return true end
    return false
end

local meleeWords = {"slash", "stab", "attack", "tag", "behead", "gashing", "carving", "bite", "punch", "grab", "claw"}
local rangedWords = {"corrupt", "massinfection", "entanglement", "nova", "bats", "uppercut", "spire", "sow", "blossom", "fire", "dismantle"}
local dashWords = {"voidrush", "demonicpursuit", "walkspeedoverride", "charge", "lunge", "dash"}
local function containsAny(name, words)
    name = string.lower(tostring(name)):gsub("[^%w]", "")
    for _, word in ipairs(words) do if string.find(name, word, 1, true) then return true end end
    return false
end

function Ability:Threat(killerModel)
    local killer = self:GetActor(killerModel)
    local own = rootOf(self.player.Character)
    local other = rootOf(killerModel)
    if not own or not other or not killer then return false, nil, 0 end
    local delta = horizontal(own.Position - other.Position)
    local distance = delta.Magnitude
    if distance < 0.1 then return true, "Contact", 10 end
    local facing = horizontal(other.CFrame.LookVector):Dot(delta.Unit)
    if facing < 0.3 or not self:LOS(other, own) then return false, nil, 0 end
    local map = self.animCache[killer]
    if not map then
        map = {}
        local function add(t, prefix, depth)
            if depth > 3 then return end
            for k, v in pairs(t or {}) do
                local name = prefix .. tostring(k)
                if type(v) == "string" and v:match("%d%d%d+") then
                    local range
                    if containsAny(name, dashWords) then range = 95
                    elseif containsAny(name, rangedWords) then range = 100
                    elseif containsAny(name, meleeWords) then range = 13 end
                    if range then map[v:match("%d+")] = {name, range} end
                elseif type(v) == "table" then add(v, name, depth + 1) end
            end
        end
        add(killer.Config and killer.Config.Animations, "", 0)
        self.animCache[killer] = map
    end
    local hum = killerModel:FindFirstChildOfClass("Humanoid")
    local animator = hum and hum:FindFirstChildOfClass("Animator")
    if animator then
        for _, track in ipairs(animator:GetPlayingAnimationTracks()) do
            local animation = track.Animation
            local info = animation and map[animation.AnimationId:match("%d+")]
            if info and track.IsPlaying and track.WeightCurrent > 0.05 and distance <= info[2] then
                return true, info[1], info[2]
            end
        end
    end
    for _, key in ipairs({"VoidRushState", "PursuitState"}) do
        local state = killerModel:GetAttribute(key)
        if state and (state == "Dashing" or state == "Charging" or state == "Rushing") and distance < 95 then
            return true, key, 95
        end
    end
    return false, nil, 0
end

function Ability:Teammate(actor, origin, maxDistance, injured)
    local best, bestD
    for _, candidate in pairs(self.actors and self.actors.CurrentActors or {}) do
        if candidate ~= actor and candidate.ActorType == "Survivor" and isAlive(candidate.Rig) then
            local root = rootOf(candidate.Rig)
            local hum = candidate.Rig:FindFirstChildOfClass("Humanoid")
            local d = (root.Position - origin.Position).Magnitude
            if d <= maxDistance and (not injured or hum.Health <= hum.MaxHealth - 12)
                and (not bestD or d < bestD) and self:LOS(origin, root) then best, bestD = root, d end
        end
    end
    return best, bestD
end

function Ability:GetLastAction()
    return self.lastActionRecord
end

function Ability:GetDefenseState(model)
    local actor = self:GetActor(model)
    local result = {blocking = false, parry = false}
    if not actor or actor.ActorName ~= "Guest1337" or not model then return result end
    local punch = self:Abilities(actor).Punch
    result.parry = actor.Blocked == true or (punch and punch.Icon == "rbxassetid://76339130778616") or false
    result.blocking = actor.Blocking == true or model:GetAttribute("Blocking") == true
    local block = actor.Animations and actor.Animations.Block
    if block and block.IsPlaying then result.blocking = true end
    local humanoid = model:FindFirstChildOfClass("Humanoid")
    local animator = humanoid and humanoid:FindFirstChildOfClass("Animator")
    local blockId = actor.Config and actor.Config.Animations and actor.Config.Animations.Block
    if animator and type(blockId) == "string" then
        for _, track in ipairs(animator:GetPlayingAnimationTracks()) do
            if track.IsPlaying and track.Animation and track.Animation.AnimationId == blockId and track.WeightCurrent > 0.05 then
                result.blocking = true
            end
        end
    end
    return result
end

function Ability:IsBlocking(model)
    return self:GetDefenseState(model).blocking
end

function Ability:_GuestIncoming(sense)
    local target, own = sense.killerRoot, sense.root
    if not target or not own or not self:LOS(own, target) then return false end
    local delta = horizontal(own.Position - target.Position)
    local distance = delta.Magnitude
    if distance < 0.1 then return true end
    local attack = sense.incomingAttack or (sense.killerModel and self:Threat(sense.killerModel))
    if attack and distance <= 20 then return true end
    local facing = horizontal(target.CFrame.LookVector):Dot(delta.Unit)
    if facing < 0.25 then return false end
    local closing = horizontal(target.AssemblyLinearVelocity or Vector3.new(0, 0, 0)):Dot(delta.Unit)

    return closing > 2 and distance <= math.clamp(9 + closing * 0.4, 12, 19)
end

function Ability:_UpdateNoli(sense, actor)
    if actor.ActorName ~= "Noli" and actor.ActorName ~= "#NoliRacing" then self.noliCombo = nil; return false end
    local now, cfg = sense.now or os.clock(), actor.Config or {}
    local state = actor.Rig:GetAttribute("VoidRushState")
    local active = state == "Charging" or state == "Dashing"
    if self.noliWasRushing and not active then
        if actor.HeldAbilities then actor.HeldAbilities.VoidRush = nil end
        self.held.VoidRush = nil
        self:_ClearAttackFacing()
    end
    self.noliWasRushing = active
    local ui = actor.Behavior and actor.Behavior.VoidRushUI
    local text = ui and ui.Text and ui.Text.Text
    local hitText = cfg.VoidRushStopMessages and cfg.VoidRushStopMessages.Hit
    local hit = ui and not ui.Dead and hitText and text == hitText
    if hit and (self.noliHitUI ~= ui or self.noliHitCounter ~= ui.Counter) then
        self.noliHitUI, self.noliHitCounter = ui, ui.Counter
        local endlag = value(cfg, "VoidRushHitEndlag", 0.85)
        self.noliCombo = {actor = actor, ui = ui, counter = ui.Counter,
            readyAt = now + endlag, expires = now + endlag + value(cfg, "VoidRushComboWindow", 2)}
    end
    local combo = self.noliCombo
    if combo and (combo.actor ~= actor or not hit or ui ~= combo.ui or ui.Counter ~= combo.counter or now > combo.expires) then
        self.noliCombo = nil; combo = nil
    end
    if not combo then return false end
    if combo.sent then return now - combo.sent < 0.4 end
    if now < combo.readyAt or active then return true end
    local target = sense.targetRoot
    if not sense.evading and target and isAlive(target.Parent) and not self:IsBlocking(target.Parent)
        and (target.Position - sense.root.Position).Magnitude < 120 and self:LOS(sense.root, target) then
        local hold = value(cfg, "VoidRushChargeLength", 1) + value(cfg, "VoidRushDashLength", 3.5) + 0.3
        if self:Use(actor, "VoidRush", sense, target, hold) then combo.sent = now end
    end
    return true
end

function Ability:GetGraffiti(actor)
    local list, seen = {}, {}
    for object, visual in pairs(actor and actor.SprayVisuals or {}) do
        local paint = visual.Root or object
        if paint and paint.Parent and not seen[paint] and (not visual.Owner or visual.Owner == self.player)
            and (not paint.GetAttribute or paint:GetAttribute("Destroyed") ~= true) then
            seen[paint] = true
            local point = paint.GetPivot and paint:GetPivot().Position or paint.Position or (rootOf(paint) and rootOf(paint).Position)
            local complete = not paint.GetAttribute or paint:GetAttribute("Completed") == true
                or (paint:GetAttribute("Progression") or 0) >= 100
            table.insert(list, {model = paint, point = point, complete = complete})
        end
    end
    return list
end

function Ability:_GraffitiEscape(sense, actor)
    local now = sense.now or os.clock()
    local state = actor.State or {}
    if state.isSkating or state.InZone or state.ClosestSpray or not sense.killerRoot
        or sense.evading or sense.selfCornered or (sense.killerDistance or math.huge) > 65
        or not (sense.fleeing or sense.underAttack or sense.damaged or sense.killerDistance < 30)
        or not self:Ready(actor, "Sk8", now) then self.graffitiEscape = nil; return nil end
    local route = self.graffitiEscape
    if route and (now >= route.expires or not route.source.Parent or route.source:GetAttribute("Destroyed")
        or horizontal(route.goal - sense.root.Position).Magnitude < 4) then self.graffitiEscape = nil; route = nil end
    if not route and now >= (self.nextGraffitiEscape or 0) then
        local movement = self.ctx.getMovement and self.ctx.getMovement()
        if not movement or not movement._clearLine then return nil end
        local params, best, scoreBest = movement:_rayParams(sense.character)
        local entries = self:GetGraffiti(actor)
        local candidates = {}
        for _, entry in ipairs(entries) do
            if entry.complete and entry.point then table.insert(candidates, {point = entry.point, source = entry.model}) end
        end
        if #candidates >= 3 then
            local center = (candidates[1].point + candidates[2].point + candidates[3].point) * (1 / 3)
            table.insert(candidates, 1, {point = center, source = candidates[1].source})
        end
        for _, candidate in ipairs(candidates) do
            local delta = horizontal(candidate.point - sense.root.Position)
            local distance = delta.Magnitude
            if distance > 6 and distance < 100 then
                local point = candidate.point - delta.Unit * math.min(8, distance * 0.25)
                local floor = workspace:Raycast(point + Vector3.new(0, 8, 0), Vector3.new(0, -20, 0), params)
                if floor and floor.Normal.Y > 0.5 then
                    point = floor.Position + Vector3.new(0, movement:_standHeight(sense.root, sense.humanoid), 0)
                    local leg = horizontal(point - sense.root.Position)
                    local toKiller = horizontal(sense.killerRoot.Position - sense.root.Position)
                    local fraction = leg.Magnitude > 0 and math.clamp(toKiller:Dot(leg) / leg:Dot(leg), 0, 1) or 0
                    local clearance = (toKiller - leg * fraction).Magnitude
                    if clearance >= 12 and (point - sense.killerRoot.Position).Magnitude >= 20
                        and movement:_clearLine(sense.root.Position, point, params) then
                        local score = (point - sense.killerRoot.Position).Magnitude - distance * 0.6
                        if not scoreBest or score > scoreBest then best, scoreBest = {goal = point, source = candidate.source}, score end
                    end
                end
            end
        end
        if best then
            best.expires = now + 8
            self.graffitiEscape, self.nextGraffitiEscape = best, now + 18
            route = best
        end
    end
    if route then return {kind = "escapeZone", priority = 90, goal = route.goal, sprint = true, arrival = 3,
        label = "ESCAPING TO GRAFFITI", expires = route.expires} end
end

function Ability:_NormalInput(actor, suffix, ...)
    if not self.network or not actor or not actor.Player then return false end
    return pcall(self.network.FireServerConnection, self.network, actor.Player.Name .. suffix, "REMOTE_EVENT", ...)
end

function Ability:_StatePress(actor, ability, sense)

    local valid = actor.ActorName == "Azure" and actor.State
        and ((ability == "Slash" and (actor.State.GrabAimingSequence or actor.State.GrabbedRoot))
            or (ability == "Grab" and actor.State.GrabAimingSequence))
        or actor.ActorName == "Noli" and ability == "Observant" and actor.Behavior and actor.Behavior.Observing
    if not valid or not self.network or not self:Abilities(actor)[ability] then return false end
    local now = sense.now or os.clock()
    if now < (self.statePressAt or 0) + 0.35 then return false end
    self.statePressAt = now
    actor.HeldAbilities = actor.HeldAbilities or {}
    actor.HeldAbilities[ability] = true
    self.held[ability] = {actor = actor, releaseAt = now + 0.15}
    local ok = pcall(self.network.FireServerConnection, self.network, "UseActorAbility", "REMOTE_EVENT", ability, nil)
    if ok then
        self.actionSerial += 1
        self.lastAction = ability
        self.lastActionRecord = {serial = self.actionSerial, name = ability, time = now, stateTransition = true}
    end
    return ok
end

function Ability:_SprayInput(actor, state)
    if not actor.State or actor.State.SprayState == nil or actor.State.SprayState == state then return false end
    
    actor.State.SprayState, actor.State.LastSprayState = state, state
    local behavior = actor.CustomBehavior and actor.CustomBehavior.OnSprayStateChanged and actor.CustomBehavior or actor.Behavior
    if behavior and behavior.OnSprayStateChanged then pcall(behavior.OnSprayStateChanged, behavior, actor, state) end
    return self:_NormalInput(actor, "UpdateSprayInput", state)
end

function Ability:_FindWall(sense, maximum)
    local params = RaycastParams.new()
    params.FilterType, params.RespectCanCollide = Enum.RaycastFilterType.Exclude, true
    local players = workspace:FindFirstChild("Players")
    params.FilterDescendantsInstances = players and {sense.character, players} or {sense.character}
    local root, best = sense.root
    for index = 0, 11 do
        local angle = index * math.pi / 6
        local ray = Vector3.new(math.cos(angle), 0, math.sin(angle))
        local hit = workspace:Raycast(root.Position, ray * maximum, params)
        if hit and math.abs(hit.Normal.Y) < 0.25 and hit.Instance and hit.Instance.CanCollide then
            local d = (hit.Position - root.Position).Magnitude
            if d > 2 and (not best or d < best.distance) then
                local stand = hit.Position + hit.Normal * 4
                local floor = workspace:Raycast(stand + Vector3.new(0, 3, 0), Vector3.new(0, -10, 0), params)
                if floor and floor.Normal.Y >= 0.5 then
                    best = {position = hit.Position, normal = hit.Normal, goal = Vector3.new(stand.X, root.Position.Y, stand.Z), distance = d}
                end
            end
        end
    end
    return best
end

function Ability:_Danger(sense)
    local humanoid = sense.humanoid
    return sense.evading == true or sense.selfCornered == true or sense.incomingAttack == true
        or sense.underAttack == true or sense.damaged == true
        or (humanoid and humanoid.Health < humanoid.MaxHealth * 0.38)
end

function Ability:_PlanSequence(sense)
    local actor = self:GetActor()
    if not actor or not sense.root or not sense.humanoid then return nil end
    local now = sense.now or os.clock()
    local sequence = self.sequence
    local enabled = not self.ctx.settings or self.ctx.settings.CharacterCombos ~= false
    if sequence and (not enabled or sequence.actor ~= actor or now > sequence.expires or self:_Danger(sense)
        or (sequence.target and (not sequence.target.Parent or not isAlive(sequence.target.Parent)))) then
        sequence.cancelled = true
        return sequence
    end
    if sequence then return sequence end
    if not enabled then return nil end
    local target = sense.killerRoot
    local distance = target and (target.Position - sense.root.Position).Magnitude or math.huge
    if actor.ActorName == "TwoTime" and target and distance >= 9 and distance <= 55
        and not self:_Danger(sense) and (sense.stamina or 100) >= 30
        and self:Ready(actor, "Dagger", now) and (actor.Rig:GetAttribute("Crouching") or self:Ready(actor, "Crouch", now)) then
        self.sequence = {kind = "TwoTime", actor = actor, target = target, began = now, expires = now + 8,
            phase = actor.Rig:GetAttribute("Crouching") and "approach" or "crouch", crouchedAt = now}
    elseif actor.ActorName == "Taph" and distance > 70 and not self:_Danger(sense)
        and now >= (self.nextTripwire or 0) and self:Ready(actor, "Tripwire", now) then
        local forward = horizontal(sense.root.CFrame.LookVector)
        local side = Vector3.new(-forward.Z, 0, forward.X)
        local goal = sense.root.Position + side * 10
        local params = RaycastParams.new()
        params.FilterType, params.RespectCanCollide = Enum.RaycastFilterType.Exclude, true
        params.FilterDescendantsInstances = {sense.character}
        local support = workspace:Raycast(goal + Vector3.new(0, 3, 0), Vector3.new(0, -10, 0), params)
        if support and support.Normal.Y >= 0.5 and not workspace:Raycast(sense.root.Position, goal - sense.root.Position, params) then
            self.sequence = {kind = "Tripwire", actor = actor, phase = "start", goal = goal,
                began = now, expires = now + 8}
        end
    elseif actor.ActorName == "Veeronica" and not self:_Danger(sense) and distance > 70
        and self:Ready(actor, "Vandalism", now) and now >= (self.nextGraffiti or 0)
        and #self:GetGraffiti(actor) < 3
        and not (actor.State and (actor.State.isSkating or actor.State.SprayState)) then
        local wall = self:_FindWall(sense, 22)
        if wall then self.sequence = {kind = "Graffiti", actor = actor, wall = wall,
            phase = "approach", began = now, expires = now + 12, activeBefore = actor.ActiveSprays} end
    end
    return self.sequence
end

function Ability:GetTacticalIntent(sense)
    local actor = self:GetActor()
    if actor and actor.ActorName == "Guest1337" and sense.killerRoot and sense.root
        and self:GetDefenseState(actor.Rig).parry and self:Ready(actor, "Punch", sense.now or os.clock())
        and (sense.killerRoot.Position - sense.root.Position).Magnitude <= 10.5
        and self:LOS(sense.root, sense.killerRoot) then
        return {kind = "hold", hold = true, faceTarget = sense.killerRoot, cameraTarget = sense.killerRoot,
            label = "PARRY COUNTERATTACK", priority = 100, expires = (sense.now or os.clock()) + 0.4}
    end
    if actor and actor.ActorName == "Guest1337" and self:_GuestIncoming(sense)
        and self:Ready(actor, "Block", sense.now or os.clock()) then
        return {kind = "hold", hold = true, faceTarget = sense.killerRoot, cameraTarget = sense.killerRoot,
            label = "BLOCKING INCOMING ATTACK", priority = 100, expires = (sense.now or os.clock()) + 0.35}
    end
    if actor and actor.ActorName == "Guest1337" and sense.killerRoot and sense.root
        and not sense.damaged and (sense.now or os.clock()) < (self.guestBlockUntil or 0)
        and (sense.killerRoot.Position - sense.root.Position).Magnitude <= 20
        and self:LOS(sense.root, sense.killerRoot) then
        return {kind = "hold", hold = true, faceTarget = sense.killerRoot, cameraTarget = sense.killerRoot,
            label = "HOLDING BLOCK FOR PARRY", priority = 100, expires = self.guestBlockUntil}
    end
    if actor and actor.ActorName == "Veeronica" and (not self.ctx.settings or self.ctx.settings.CharacterCombos ~= false) then
        local escape = self:_GraffitiEscape(sense, actor)
        if escape then return escape end
    end
    local sequence = self:_PlanSequence(sense)
    if sequence and not sequence.cancelled then
        if sequence.kind == "TwoTime" then
            local target = sequence.target
            if not target or not target.Parent then return nil end
            local behind = target.Position - horizontal(target.CFrame.LookVector).Unit * 5
            return {kind = "approach", goal = behind, faceTarget = target, sprint = true, arrival = 2.5,
                hold = sequence.phase == "crouch" or sequence.phase == "waiting",
                label = sequence.phase == "crouch" and "CROUCHING FOR LUNGE" or "CROUCHED BACKSTAB APPROACH",
                priority = 50, expires = sequence.expires}
        elseif sequence.kind == "Graffiti" then
            return {kind = "placement", goal = sequence.wall.goal, faceTarget = sequence.wall.position,
                hold = sequence.phase == "spraying" or sequence.phase == "equipping",
                sprint = false, arrival = 1.5, label = "PAINTING GRAFFITI", priority = 30, expires = sequence.expires}
        elseif sequence.kind == "Tripwire" then
            return {kind = "placement", goal = sequence.phase == "move" and sequence.goal or sense.root.Position,
                sprint = false, arrival = 1.5, label = "PLACING TWO-POINT TRIPWIRE", priority = 25, expires = sequence.expires}
        end
    end
    if actor and actor.ActorName == "Veeronica" and actor.State and actor.State.isSkating then
        local point = self:_VeerSteer(sense, actor)
        if point then return {kind = "approach", goal = point, cameraTarget = point, sprint = true, arrival = 2,
            label = self.veerLabel or "skating", priority = 95, expires = (sense.now or os.clock()) + 0.5} end
    end
    if actor and actor.ActorName == "Azure" and actor.State and actor.State.GrabAimingSequence and sense.targetRoot then
        return {kind = "hold", hold = true, faceTarget = sense.targetRoot, cameraTarget = sense.targetRoot,
            label = "AIMING ENSTRANGLE", priority = 65, expires = (sense.now or os.clock()) + 0.5}
    end
    if actor and actor.ActorName == "Builderman" and actor.CarryingBuilding then
        if not self.carryGoal then
            local ally = self:Teammate(actor, sense.root, 60, true)
            self.carryGoal = ally and ally.Position or sense.root.Position + horizontal(sense.root.CFrame.LookVector) * 12
        end
        return {kind = "placement", goal = self.carryGoal, sprint = false, arrival = 2,
            label = "RELOCATING BUILDING", priority = 25, expires = (sense.now or os.clock()) + 0.5}
    else self.carryGoal = nil end
    if actor and actor.ActorType == "Killer" and sense.targetRoot and self:IsBlocking(sense.targetModel) then
        local target = sense.targetRoot
        local side = Vector3.new(-target.CFrame.LookVector.Z, 0, target.CFrame.LookVector.X)
        return {kind = "approach", goal = target.Position + side * 7 - horizontal(target.CFrame.LookVector) * 4,
            faceTarget = target, sprint = true, arrival = 2, label = "WAITING OUT GUEST BLOCK", priority = 60,
            expires = (sense.now or os.clock()) + 0.5}
    end
    return nil
end

Ability.GetCombatIntent = Ability.GetTacticalIntent

function Ability:_UpdateSequence(sense, actor, own)
    local sequence = self:_PlanSequence(sense)
    if not sequence then return false end
    local now, cfg = sense.now or os.clock(), actor.Config or {}
    if sequence.cancelled then
        if sequence.actor ~= actor then
            
            self.sequence = nil
            return false
        end
        local cleaned = true
        if sequence.kind == "Graffiti" then
            self:_SprayInput(actor, "Idle")
            if actor.State and actor.State.SprayState then cleaned = self:Use(actor, "Vandalism", sense)
            elseif sequence.equippedAt and now - sequence.equippedAt < 2 then cleaned = false end
        end
        if sequence.kind == "Tripwire" and actor.Rig:GetAttribute("TripwireOrigin") then
            cleaned = self:Use(actor, "Tripwire", sense)
        end
        if sequence.kind == "TwoTime" and sequence.ownedCrouch then
            if actor.Rig:GetAttribute("Crouching") then cleaned = self:Use(actor, "Crouch", sense)
            elseif sequence.phase == "waiting" and now - sequence.requestedAt < 2 then cleaned = false end
        end

        if not cleaned then return true end
        self.sequence = nil
        self.nextGraffiti = now + 12
        return false
    end
    if sequence.kind == "TwoTime" then
        local target = sequence.target
        if not target or not target.Parent then self.sequence = nil; return false end
        if sequence.phase == "crouch" then
            if self:Use(actor, "Crouch", sense) then
                sequence.phase, sequence.ownedCrouch, sequence.requestedAt = "waiting", true, now
            end
        elseif sequence.phase == "waiting" then
            if actor.Rig:GetAttribute("Crouching") then sequence.phase, sequence.crouchedAt = "approach", now
            elseif now - sequence.requestedAt > 1.8 then self.sequence = nil end
        elseif sequence.phase == "approach" then
            if not actor.Rig:GetAttribute("Crouching") then self.sequence = nil; return false end
            local distance = (target.Position - own.Position).Magnitude
            local elapsed = now - sequence.crouchedAt
            local toward = horizontal(target.Position - own.Position)
            local behind = distance > 0.1 and horizontal(own.Position - target.Position).Unit:Dot(horizontal(target.CFrame.LookVector)) < -0.25
            local charged = elapsed >= math.min(value(cfg, "DaggerCrouchStunChargeTime", 3), 3)
            if distance <= 22 and self:LOS(own, target) and (behind or charged or distance < 9) then
                self:Aim(target, 1.5, value(cfg, "DaggerLungeForce", 110), value(cfg, "DaggerWindup", 0.3))
                if toward.Magnitude > 0.05 and horizontal(own.CFrame.LookVector):Dot(toward.Unit) < 0.65 then
                    if self.ctx.face then pcall(self.ctx.face, target, 0.5) end
                elseif self:Use(actor, "Dagger", sense, target, nil, nil, value(cfg, "DaggerLungeForce", 110)) then
                    self.nativeControlUntil, self.sequence = now + 1.2, nil
                end
            end
        end
        return true
    end
    if sequence.kind == "Tripwire" then
        if sequence.phase == "start" then
            if self:Use(actor, "Tripwire", sense) then sequence.phase, sequence.requestedAt = "waiting", now end
        elseif sequence.phase == "waiting" then
            if actor.Rig:GetAttribute("TripwireOrigin") then sequence.phase = "move"
            elseif now - sequence.requestedAt > 2 then self.sequence = nil; self.nextTripwire = now + 10 end
        elseif sequence.phase == "move" then
            if not actor.Rig:GetAttribute("TripwireOrigin") then self.sequence = nil; self.nextTripwire = now + 25
            elseif horizontal(own.Position - sequence.goal).Magnitude < 2
                and now - sequence.requestedAt >= value(cfg, "TripwireCooldownWhilePlacing", 2.5)
                and self:Use(actor, "Tripwire", sense) then
                self.sequence, self.nextTripwire = nil, now + value(cfg, "TripwireCooldown", 25)
            end
        end
        return true
    end
    if sequence.kind == "Graffiti" then
        local wall = sequence.wall
        self:AimPoint(wall.position, 0.7)
        if sequence.phase == "approach" and horizontal(own.Position - wall.goal).Magnitude <= 2 then
            if self:Use(actor, "Vandalism", sense) then sequence.phase, sequence.equippedAt = "equipping", now end
        elseif sequence.phase == "equipping" then
            if actor.State and actor.State.SprayState and now - sequence.equippedAt >= value(cfg, "VandalismSprayWait", 0.35) then
                self:_SprayInput(actor, "Spraying")
                sequence.phase, sequence.sprayAt = "spraying", now
            elseif now - sequence.equippedAt > 2 then self.sequence = nil; self.nextGraffiti = now + 12 end
        elseif sequence.phase == "spraying" then
            local completed = false
            for model, visual in pairs(actor.SprayVisuals or {}) do
                local paint = visual.Root or model
                if paint and paint.GetAttribute then
                    local part = rootOf(paint)
                    if part and (part.Position - wall.position).Magnitude < 10 then
                        completed = paint:GetAttribute("Completed") == true or (paint:GetAttribute("Progression") or 0) >= 100
                        if completed then break end
                    end
                end
            end
            if completed or now - sequence.sprayAt >= value(cfg, "VandalismSprayTime", 5) + 3 then
                self:_SprayInput(actor, "Idle")
                self:Use(actor, "Vandalism", sense)
                self.lastGraffitiCompleted = completed
                self.sequence, self.nextGraffiti = nil, now + value(cfg, "VandalismPostCooldown", 12)
            elseif not actor.State or not actor.State.SprayState then self.sequence = nil; self.nextGraffiti = now + 10 end
        end
        return true
    end
    return false
end

function Ability:_NativeControls(actor)
    if self.nativeControls then return self.nativeControls end
    local scripts = self.player.FindFirstChild and self.player:FindFirstChild("PlayerScripts")
    local module = scripts and loadModule(scripts, "PlayerModule")
    if module and module.GetControls then
        local ok, controls = pcall(module.GetControls, module)
        if ok and controls and type(controls.GetMoveVector) == "function" then self.nativeControls = controls end
    end
    return self.nativeControls
end

function Ability:_RestoreNativeInput()
    if self.nativeControls and self.moveVectorWrapper and self.nativeControls.GetMoveVector == self.moveVectorWrapper then
        self.nativeControls.GetMoveVector = self.originalMoveVector
    end
    self.moveVectorWrapper, self.originalMoveVector = nil, nil
end

function Ability:_UpdateNative(sense, actor)
    local now = sense.now or os.clock()
    if actor.ActorType == "Survivor" and (self:_Danger(sense) or (sense.killerDistance or math.huge) < 35) then
        for _, ability in ipairs({"Pray", "Crystal"}) do
            if self.held[ability] then
                if actor.HeldAbilities then actor.HeldAbilities[ability] = nil end
                self.held[ability] = nil
            end
        end
    end
    for key, releaseAt in pairs(self.inputReleases) do
        if now >= releaseAt then
            if self.ctx.input and self.ctx.input.SetKey then pcall(self.ctx.input.SetKey, self.ctx.input, key, false) end
            self.inputReleases[key] = nil
        end
    end
    if actor.ActorName == "Azure" and actor.State and actor.State.GrabbedRoot
        and self.azureHeldRoot ~= actor.State.GrabbedRoot then

        self:_ClearAttackFacing()
    end
    local face = self.faceCast
    local predicted = face and face.predictor and face.predictor()
    if predicted and not actor.Rig:GetAttribute("Ragdolling") then
        if self.ctx.attackFace then pcall(self.ctx.attackFace, face.target, math.min(0.4, face.untilTime - now), face.predictor)
        elseif self.ctx.face and not self:MovementLocked() then pcall(self.ctx.face, predicted, 0.4) end
        if predicted and self.ctx.cameraAim then pcall(self.ctx.cameraAim, predicted, 0.4) end
    else self:_ClearAttackFacing() end
    if actor.Behavior and actor.Behavior.Observing and actor.Behavior.Generators ~= nil then
        local target = sense.targetRoot
        local best, bestDistance
        for generator, info in pairs(actor.Behavior.Generators or {}) do
            local object = info.Instance or generator
            if object and object.Parent and object.GetPivot then
                local point = object:GetPivot().Position
                if (point - sense.root.Position).Magnitude >= value(actor.Config, "ObservantMinDistance", 50) then
                    local d = target and (point - target.Position).Magnitude or (point - sense.root.Position).Magnitude
                    if not bestDistance or d < bestDistance then best, bestDistance = object, d end
                end
            end
        end
        if best and now >= (self.nextObservantChoice or 0) then
            
            self:_NormalInput(actor, "ObservantTeleport", best)
            self.nextObservantChoice = now + 1.5
        elseif not best and now >= (self.nextObservantChoice or 0) then
            self:_StatePress(actor, "Observant", sense)
            self.nextObservantChoice = now + 1.5
        end
    end
    if actor.ActorName == "Azure" and actor.State then
        if actor.State.GrabAimingSequence then
            self.azureGrabBegan = self.azureGrabBegan or now
            if sense.targetRoot then
                self:Aim(sense.targetRoot, 0.6, nested(actor.Config, "Grab", "HookSpeed", 270))
                self:_TrackAttack(sense.targetRoot, 0.6, nested(actor.Config, "Grab", "HookSpeed", 270),
                    math.max(0, nested(actor.Config, "Grab", "Windup", 1) - (now - self.azureGrabBegan)))
                if self.ctx.cameraAim then pcall(self.ctx.cameraAim, sense.targetRoot, 0.5) end
                if now - self.azureGrabBegan >= nested(actor.Config, "Grab", "Windup", 1) + 0.1
                    and now >= (self.azureNextThrow or 0) and not self:IsBlocking(sense.targetModel) then
                    if self:LOS(sense.root, sense.targetRoot) and (sense.targetRoot.Position - sense.root.Position).Magnitude <= nested(actor.Config, "Grab", "HookRange", 60) then
                        if self:_StatePress(actor, "Slash", sense) then self.azureNextThrow = now + 1 end
                    elseif now - self.azureGrabBegan > 3 then self:_StatePress(actor, "Grab", sense) end
                end
            elseif now - self.azureGrabBegan > 3 then self:_StatePress(actor, "Grab", sense) end
        else self.azureGrabBegan = nil end
        if actor.State.GrabbedRoot then
            if self.azureHeldRoot ~= actor.State.GrabbedRoot then
                self.azureHeldRoot, self.azureHeldAt = actor.State.GrabbedRoot, now
                self.azureThrowPoint = sense.root.Position + horizontal(sense.root.CFrame.LookVector) * 35 + Vector3.new(0, 5, 0)
            end
            local point = self.azureThrowPoint
            self:_TrackAttackPoint(point, 0.6)
            self:AimPoint(point, 0.6)
            if self.ctx.cameraAim then pcall(self.ctx.cameraAim, point, 0.4) end
            if now - self.azureHeldAt >= 0.5 and now >= (self.azureNextThrow or 0) then
                if self:_StatePress(actor, "Slash", sense) then self.azureNextThrow = now + 1 end
            end
        else self.azureHeldAt, self.azureHeldRoot, self.azureThrowPoint = nil, nil, nil end
    end
    if self._EventAirborne and self:_EventAirborne(sense, actor) then return end
    if actor.State and actor.State.InFlight and (actor.ActorName == "Nosferatu" or actor.ActorName == "#Nosferatwo") then
        self.flightBegan = self.flightBegan or now
        local flightAimReady = sense.targetRoot and self:_TrackFlightAttack(sense, actor, now)
        if now - self.flightBegan >= 1.15 and not self.flightExitRequested then
            actor.HeldAbilities = actor.HeldAbilities or {}
            local dive = flightAimReady and not self:IsBlocking(sense.targetModel)
            local key = dive and "Slash" or "Ascent"
            actor.HeldAbilities[key] = true
            self.held[key] = {actor = actor, releaseAt = now + 0.6}
            self.flightExitRequested, self.nativeControlUntil = true, now + 2
            self.flightAimReleaseAt = dive and now + nested(actor.Config, "AscentBite", "Windup", 0.6) or nil
        end
    else self.flightBegan, self.flightExitRequested, self.flightAimReleaseAt = nil, nil, nil end
    local skating = actor.ActorName == "Veeronica" and actor.State and actor.State.isSkating
    if not skating then self.stoppingSkate = nil; self:_RestoreNativeInput(); return end
    if self.ctx.settings and self.ctx.settings.CharacterCombos == false then

        self:_RestoreNativeInput()
        self.nativeSteerGoal = nil
        for key in pairs(self.inputReleases) do
            if self.ctx.input and self.ctx.input.SetKey then pcall(self.ctx.input.SetKey, self.ctx.input, key, false) end
            self.inputReleases[key] = nil
        end
        if self.skateOwned == actor and not self.stoppingSkate then
            actor.HeldAbilities = actor.HeldAbilities or {}
            actor.HeldAbilities.Sk8 = true
            self.stoppingSkate = true
        end
        return
    end
    local root = sense.root
    self.veerSense = sense
    self.nativeSteerGoal = self:_VeerSteer(sense, actor)
    local controls = self:_NativeControls(actor)
    if controls and not self.moveVectorWrapper then
        self.originalMoveVector = controls.GetMoveVector
        local original = self.originalMoveVector
        self.moveVectorWrapper = function(module, ...)
            if not self.destroyed and actor.State and actor.State.isSkating and self.nativeSteerGoal and workspace.CurrentCamera then
                local currentRoot = rootOf(actor.Rig)
                if not currentRoot then return Vector3.zero end
                local point = self:_VeerSteer(self.veerSense or sense, actor)
                if point then self.nativeSteerGoal = point end
                local delta = horizontal(self.nativeSteerGoal - currentRoot.Position)
                if delta.Magnitude > 0.01 then return workspace.CurrentCamera.CFrame:VectorToObjectSpace(delta.Unit) end
            end
            return original(module, ...)
        end
        controls.GetMoveVector = self.moveVectorWrapper
    end
    if self.ctx.cameraAim and self.nativeSteerGoal then pcall(self.ctx.cameraAim, self.nativeSteerGoal, 0.4) end
    self:_VeerPulseTrick(sense, actor)

end

function Ability:GetAssistIntent(sense, previous)
    local actor = self:GetActor()
    local own, now = sense.root, sense.now or os.clock()
    if not actor or actor.ActorType ~= "Survivor" or not own or now < self.nextAction then return nil end
    local cfg, name = actor.Config or {}, actor.ActorName
    local profiles = {}
    local function add(ability, kind, range, need, gap, options)
        if not self:Ready(actor, ability, now) or now < (self.lastAttempt[ability] or -math.huge) + (gap or 0) then return end
        local p = options or {}
        p.ability, p.kind, p.range, p.need, p.gap = ability, kind, range, need, gap
        table.insert(profiles, p)
    end
    if name == "Elliot" then
        add("ThrowPizza", "support", 30, "injured", 30, {speed = value(cfg, "PizzaThrowForce", 60), face = true})
    elseif name == "Dusekkar" then

        add("SpawnProtection", "support", value(cfg, "SpawnProtectionEffectMaxDistance", 95), "pressured", 30, {screenTarget = true})
        add("PlasmaBeam", "support", value(cfg, "PlasmaBeamHitboxRange", 75), "either", nil, {speed = 200, face = true})
    elseif name == "Helperbot" then
        local pulseRadii = cfg.SonicPulse and cfg.SonicPulse.Radius
        local inspireRadii = cfg.Inspiration and cfg.Inspiration.Radius
        add("Pulse", "support", math.max(5, (type(pulseRadii) == "table" and pulseRadii[1] or 30) - 2), "either", 35, {area = true})
        add("Inspiration", "support", math.max(5, (type(inspireRadii) == "table" and inspireRadii[1] or 14) - 2), "pressured", 40, {area = true})
    elseif name == "Builderman" then

        add("Dispenser", "support", math.max(5, value(cfg, "DispenserHealingRadius", 16) - 4), "injured", 90,
            {minDistance = 55, preferredDistance = 65, building = true, face = true})
        add("Sentry", "support", 24, "pressured", 90,
            {minDistance = 55, preferredDistance = 65, building = true, face = true})
    elseif name == "Shedletsky" then
        add("Slash", "counterattack", 10.5, "pressured")
    elseif name == "Guest1337" then
        add("Punch", "counterattack", 9.5, "pressured")
        if sense.incomingAttack or (sense.killerModel and self:Threat(sense.killerModel)) then
            add("Block", "counterattack", 14, "pressured", nil, {canCounterIncoming = true})
        end
    elseif name == "TwoTime" then
        add("Dagger", "counterattack", actor.Rig:GetAttribute("Crouching") and 22 or 8, "pressured")
    elseif name == "JaneDoe" then
        add("Axe", "counterattack", 9, "pressured")
    elseif name == "Chance" then
        local shoot = self:Abilities(actor).Shoot
        if shoot and (shoot.CurrentCharges or 0) >= 2 then
            add("Shoot", "counterattack", math.min(value(cfg, "ShootHitboxRange", 90), 65), "pressured", nil,
                {minDistance = 20, preferredDistance = 38, speed = 500})
        end
    end
    if #profiles == 0 then return nil end
    local allies, seen = {}, {}
    local function include(model)
        if model and model ~= actor.Rig and model.Parent and not seen[model] and isAlive(model) then
            seen[model] = true
            table.insert(allies, model)
        end
    end
    for _, model in ipairs(sense.survivors or {}) do include(model) end
    for _, other in pairs(self.actors and self.actors.CurrentActors or {}) do
        if other.ActorType == "Survivor" then include(other.Rig) end
    end
    local killers = sense.killers or (sense.killerModel and {sense.killerModel} or {})
    local best, bestScore
    for _, ally in ipairs(allies) do
        local allyRoot = rootOf(ally)
        local hum = ally:FindFirstChildOfClass("Humanoid")
        local distance = (allyRoot.Position - own.Position).Magnitude
        if distance <= 80 then
            local injured = hum.MaxHealth - hum.Health >= 12
            local pressureKiller, pressureRoot, pressureDistance
            for _, killer in ipairs(killers) do
                local kr = rootOf(killer)
                if killer ~= ally and isAlive(killer) and kr then
                    local delta = horizontal(allyRoot.Position - kr.Position)
                    local kd = delta.Magnitude
                    local facing = kd < 0.1 or horizontal(kr.CFrame.LookVector):Dot(delta.Unit) > 0.15
                    local closing = kd > 0.1 and horizontal(kr.AssemblyLinearVelocity):Dot(delta.Unit) > 2
                    if kd < 38 and (facing or closing or kd < 14) and self:LOS(kr, allyRoot)
                        and (not pressureDistance or kd < pressureDistance) then
                        pressureKiller, pressureRoot, pressureDistance = killer, kr, kd
                    end
                end
            end
            for index, p in ipairs(profiles) do
                local needed = p.need == "injured" and injured or p.need == "pressured" and pressureRoot ~= nil
                    or p.need == "either" and (injured or pressureRoot ~= nil)
                local kr, km = pressureRoot or sense.killerRoot, pressureKiller or sense.killerModel
                local attackInReach = p.kind ~= "counterattack" or (kr and (kr.Position - own.Position).Magnitude <= 72)
                local stable = not previous or (previous.allyModel == ally and previous.ability == p.ability
                    and (p.kind ~= "counterattack" or previous.killerModel == km))
                if needed and attackInReach and stable and (not p.screenTarget or self:CanShield(allyRoot, cfg)) then
                    local score = (pressureRoot and 45 or 0) + (injured and 25 or 0) - distance * 0.4 - index * 3
                    if not bestScore or score > bestScore then
                        best = table.clone(p)
                        best.allyRoot, best.allyModel, best.killerRoot, best.killerModel = allyRoot, ally, kr, km
                        best.minDistance = p.minDistance or (p.kind == "support" and 20 or 3)
                        best.preferredDistance = p.preferredDistance or (p.kind == "support" and 36 or math.max(4, p.range - 2))
                        best.castSerial = self.actionSerial
                        bestScore = score
                    end
                end
            end
        end
    end
    return best
end

function Ability:CanShield(target, cfg)
    local camera = workspace.CurrentCamera
    if not camera or not target then return false end
    local ok, result = pcall(function()
        local point, onScreen = camera:WorldToViewportPoint(target.Position)
        if not onScreen then return false end
        local cursor = game:GetService("UserInputService"):GetMouseLocation()
        local radius = camera.ViewportSize.Y * value(cfg, "SpawnProtectionScaleRadius", 0.4)
        return (Vector2.new(point.X, point.Y) - cursor - Vector2.new(0, radius / 100)).Magnitude <= radius / 2
    end)
    return ok and result == true
end

function Ability:PerformAssist(sense, actor, own)
    local intent = sense.assistIntent
    if not intent or not isAlive(intent.allyModel) or not self:Ready(actor, intent.ability, sense.now) then return nil end
    local target = intent.kind == "counterattack" and intent.killerRoot or intent.allyRoot
    if not target or not target.Parent or (target.Position - own.Position).Magnitude > intent.range
        or not self:LOS(own, target) then return nil end
    if intent.kind == "counterattack" and self:IsBlocking(target.Parent) then return nil end
    
    if intent.kind == "support" and (sense.killerDistance or math.huge) < intent.minDistance then return nil end
    if intent.screenTarget and not self:CanShield(target, actor.Config) then return nil end
    if intent.kind == "counterattack" or intent.face then
        self:Aim(target, 2.5, intent.speed)
        local direction = horizontal(target.Position - own.Position)
        if direction.Magnitude > 0.1 and horizontal(own.CFrame.LookVector):Dot(direction.Unit) < 0.55 then
            if self.ctx.face then pcall(self.ctx.face, target, 0.65) end
            return nil
        end
    end
    if self:Use(actor, intent.ability, sense, target, nil, intent.gap, intent.speed) then return self.lastAction end
    return nil
end

function Ability:Update(sense)
    if self.destroyed then return nil end
    local now = sense.now or os.clock()
    for name, held in pairs(self.held) do
        if now >= held.releaseAt then
            if held.actor.HeldAbilities then held.actor.HeldAbilities[name] = nil end
            self.held[name] = nil
        end
    end
    local actor = self:GetActor()
    local own = sense.root or rootOf(actor and actor.Rig)
    local hum = sense.humanoid or (actor and actor.Rig and actor.Rig:FindFirstChildOfClass("Humanoid"))
    if not actor or not own or not hum or hum.Health <= 0 then self:_ClearAttackFacing(); return nil end
    self:_UpdateNative(sense, actor)
    if self._VeerTryBattery and self:_VeerTryBattery(sense, actor) then return self.lastAction end
    if self:_UpdateNoli(sense, actor) then return self.lastActionRecord and self.lastActionRecord.time == now and self.lastAction or nil end
    if self:_UpdatePace(sense, actor) then return self.lastAction end
    if actor.ActorName == "Guest1337" and sense.killerRoot and self:GetDefenseState(actor.Rig).parry then
        if not self.guestParryUsed and (sense.killerRoot.Position - own.Position).Magnitude <= 12
            and self:LOS(own, sense.killerRoot) and self:Use(actor, "Punch", sense, sense.killerRoot) then
            self.guestParryUsed = true
            return self.lastAction
        end
    else self.guestParryUsed = nil end
    local pending = self.sequence and self:_PlanSequence(sense)
    if pending and pending.cancelled and self:_UpdateSequence(sense, actor, own) then return nil end
    if now < self.nextAction then return nil end
    if self:_UpdateSequence(sense, actor, own) then return self.lastActionRecord and self.lastActionRecord.time == now and self.lastAction or nil end
    if self:MovementLocked() then return nil end

    if sense.evading and actor.ActorName ~= "Guest1337" then return nil end
    if self._EventAct and self:_EventAct(sense, actor) then return self.lastAction end
    if not sense.evading and sense.assisting and sense.assistIntent then

        return self:PerformAssist(sense, actor, own)
    end
    local cfg = actor.Config or {}
    local name = actor.ActorName
    local isKiller = actor.ActorType and actor.ActorType:find("Killer") ~= nil
    local target = isKiller and sense.targetRoot or sense.killerRoot
    local distance = target and (target.Position - own.Position).Magnitude or math.huge
    local visible = target and self:LOS(own, target)
    local hp = hum.Health / math.max(hum.MaxHealth, 1)
    local fleeing = sense.fleeing == true
    local safe = distance > 65 and not fleeing
    local function use(ability, aimRoot, hold, gap, speed)
        return self:Use(actor, ability, sense, aimRoot, hold, gap, speed)
    end
    local function attack(ability, range, hold, gap, speed)
        if not self:Ready(actor, ability, now) then return false end
        if not target or distance > range or not visible then return false end
        if self:IsBlocking(target.Parent) then return false end
        self:Aim(target, 2.5, speed)
        local direction = horizontal(target.Position - own.Position)
        if direction.Magnitude > 0.1 and horizontal(own.CFrame.LookVector):Dot(direction.Unit) < 0.55 then
            if self.ctx.face then pcall(self.ctx.face, target, 0.65) end
            return false
        end
        return use(ability, target, hold, gap, speed)
    end
    if isKiller and sense.structureTarget then
        local structure = sense.structureTarget
        local objectRoot = structure.targetRoot or structure.root
        if objectRoot and objectRoot.Parent and (objectRoot.Position - own.Position).Magnitude <= 7.1 and self:LOS(own, objectRoot) then
            for ability, definition in pairs(self:Abilities(actor)) do
                if definition.KeybindType == "MainAbility" and containsAny(ability, meleeWords) and self:Ready(actor, ability, now) then

                    self:AimPoint(objectRoot.Position, 0.7)
                    self:_TrackAttackPoint(objectRoot.Position, self:Windup(actor, ability) + 0.4)
                    if use(ability, nil, ability == "Carving Slash" and 0.3 or nil) then return self.lastAction end
                end
            end
        end
        return nil
    end
    local function sowBulb()
        if not target or distance > 65 or not self:Ready(actor, "Sow", now) then return false end
        local toward = horizontal(target.Position - own.Position)
        if toward.Magnitude < 0.1 then return false end
        local reach = nested(cfg, "Sow", "Range", 12)
        local p = own.Position + toward.Unit * math.max(3, reach - 1)
        local params = RaycastParams.new()
        params.FilterType, params.RespectCanCollide = Enum.RaycastFilterType.Exclude, true
        params.FilterDescendantsInstances = {actor.Rig, target.Parent}
        local floor = workspace:Raycast(p + Vector3.new(0, 2, 0), Vector3.new(0, -10, 0), params)
        if not floor or floor.Normal.Y < 0.5 then return false end
        self:AimPoint(floor.Position, 1.4)
        if self.ctx.cameraAim then pcall(self.ctx.cameraAim, floor.Position, 1) end
        return use("Sow", nil, nil, 10)
    end
    local acted = false
    if isKiller then
        if target and self:IsBlocking(target.Parent) then return nil end
        
        for ability, def in pairs(self:Abilities(actor)) do
            if def.KeybindType == "MainAbility" and containsAny(ability, meleeWords) then
                if attack(ability, self:_PrimaryRange(actor), ability == "Carving Slash" and 0.3 or nil) then acted = true break end
            end
        end
        if not acted and target then
            if name == "Slasher" or name == "SlasherSwift" or name == "Jason" or name == "!Slasher_FRIDAY" then
                acted = attack("Behead", 9) or attack("GashingWound", 6.5)
                    or self:_TryStartPace(sense, actor)
            elseif name == "c00lkidd" or name == "Irisc00lkiddOverhaul" then
                acted = attack("CorruptNature", 110, nil, nil, value(cfg, "CorruptNatureSpeed", 100))
                    or (distance > 18 and distance < 90 and visible and use("WalkspeedOverride", target, 0.3))
                    or (distance > 20 and use("PizzaDelivery", target, nil, 15))
            elseif name == "JohnDoe" or name == "!JohnDoe_MARCH" then
                acted = attack("CorruptEnergy", 60) or (distance < 50 and distance > 13 and use("DigitalFootprint", target, nil, 18))
                    or (distance > 75 and use("404Error", nil, nil, 20))
            elseif name == "1x1x1x1" then
                acted = attack("Entanglement", 100, nil, nil, value(cfg, "EntanglementProjectileSpeed", 125))
                    or attack("MassInfection", 80) or (distance > 35 and use("UnstableEye", nil, nil, 20))
                    or (distance > 15 and use("RejuvenateTheRotten", nil, nil, 30))
            elseif name == "Noli" or name == "#NoliRacing" then
                acted = attack("Nova", 100, nil, nil, value(cfg, "NovaProjectileSpeed", 80))
                    or (distance > 22 and distance < 100 and visible
                        and use("VoidRush", target, value(cfg, "VoidRushChargeLength", 1) + value(cfg, "VoidRushDashLength", 3.5) + 0.3))
                    or (distance > 80 and use("Observant", nil, nil, 25))
            elseif name == "Sixer" or name == "#SixerHunt" then
                local hold = cfg.PursuitHold and cfg.PursuitHold.Max or 1.25
                acted = attack("InfernalCry", 32) or (distance > 20 and distance < 100 and visible
                    and use("DemonicPursuit", target, hold)) or (distance > 35 and use("BloodHunt", nil, nil, 30))
            elseif name == "Azure" then
                local golems = actor.State and actor.State.Golems
                local hasGolem = type(golems) == "table" and next(golems) ~= nil
                local controlling = actor.State and actor.State.ControllingGolem
                local oblation = actor.Rig:GetAttribute("Oblation") or 0
                acted = (not controlling and distance > 18 and (hasGolem or oblation >= nested(cfg, "Oblation", "Max", 15))
                        and use("Unravel", nil, nil, hasGolem and nested(cfg, "Golem", "TransferCooldown", 2.5) or 12))
                    or (controlling and attack("Sow", nested(cfg, "GolemShockwave", "Radius", 17)))
                    or (not controlling and attack("Grab", nested(cfg, "Grab", "HookRange", 60), nil, nil, nested(cfg, "Grab", "HookSpeed", 270)))
                    or (not controlling and sowBulb()) or attack("Blossom", 35)
            elseif name == "Nosferatu" or name == "#Nosferatwo" then
                local ascent = self:Abilities(actor).Ascent
                local ascentCharged = ascent and (ascent.CurrentCharges == nil or ascent.CurrentCharges > 0)
                acted = attack("Uppercut", nested(cfg, "Uppercut", "WeakDistance", 24))
                    or attack("Spire", 35) or attack("Bats", 90, nil, nil, nested(cfg, "Bats", "ProjectileSpeed", 30))
                    or (distance > 30 and distance < 85 and ascentCharged and use("Ascent", target, nil, 25))
            elseif name == "ShedletskyFunny" then
                acted = attack("Lunge", 28) or attack("Launch", 25) or attack("DinnerBlast", 100, nil, nil, 250)
            elseif name == "!Brimstone" then
                acted = attack("Fire", 22) or attack("BURN", 15) or attack("Ashes", 65)
                    or (distance > 18 and distance < 70 and attack("Dash", 70))
            elseif name == "!SukunaKiller" then
                acted = attack("Cleave", 12) or attack("Dismantle", 90) or attack("MalShrine", 35, nil, 190)
            elseif name == "!Cat" then
                acted = attack("ColtPython", value(cfg, "ShootHitboxRange", 90), nil, nil, 500)
            elseif name == "!Horse" then
                acted = attack("WalkspeedOverride", 100)
            elseif name == "!Fog" then
                acted = distance > 15 and use("Vanish", nil, nil, 20)
            elseif name == "!DoppelgangerShedletsky" then
                acted = (hp < 0.7 and distance > 45 and use("FriedChicken", nil, nil, 45))
                    or (distance > 25 and use("Vanish", nil, nil, 20))
            else

                acted = false
            end
        end
    else
        if name == "Noob" or name == "!NoobTheWorld" then
            local colaOk = fleeing and distance > 15 and distance < 55 and (sense.underAttack or sense.incomingAttack or sense.damaged or distance < 35)
            if Settings and Settings.NoWaste == false then colaOk = fleeing and distance > 15 and distance < 65 end
            acted = (colaOk and use("BloxyCola", nil, nil, 35))
                or (fleeing and hp < 0.45 and distance < 18 and use("SlateskinPotion", nil, nil, 35))
                or (fleeing and hp < 0.7 and distance > 25 and distance < 60 and use("Ghostburger", nil, nil, 30))
                or (name == "!NoobTheWorld" and fleeing and distance < 25 and use("Timestop", nil, nil, 20))
        elseif name == "Shedletsky" then
            acted = attack("Slash", 10.5) or (safe and hp < 0.72 and use("FriedChicken", nil, nil, 60))
        elseif name == "007n7" then
            local inject = self:Abilities(actor).Inject
            local mode = inject and string.lower(inject.FlavorText or "") or ""
            acted = (distance > 35 and inject and not mode:find("pathfind", 1, true) and use("Inject", nil, nil, 2))
                or (fleeing and distance < 55 and use("Clone", nil, nil, 25))
                or (fleeing and distance > 80 and use("c00lgui", nil, nil, 50))
        elseif name == "Guest1337" then
            local incoming = self:_GuestIncoming(sense)
            local parry = self:GetDefenseState(actor.Rig).parry
            acted = (parry and not self.guestParryUsed and attack("Punch", 12))
                or (incoming and distance <= 20 and use("Block", nil, nil, value(cfg, "BlockDuration", 1) + 0.3))
                or (not parry and not sense.evading and (not self.guestBlockUntil or now > self.guestBlockUntil) and attack("Punch", 9.5))
                or (not sense.evading and fleeing and distance > 10 and distance < 24 and attack("Charge", 24))
        elseif name == "Chance" then
            local shoot = self:Abilities(actor).Shoot
            local charges = shoot and (shoot.CurrentCharges or 0) or 0
            acted = (charges >= 2 and attack("Shoot", math.min(value(cfg, "ShootHitboxRange", 90), 65), nil, nil, 500))
                or (safe and hp < 0.45 and use("Reroll", nil, nil, 20))
                or (safe and self:HasStatus(actor.Rig, "Weakness") and use("HatFix", nil, nil, 50))
                or (distance > 35 and charges < 3 and use("CoinFlip", nil, nil, 2.2))
        elseif name == "TwoTime" then
            acted = (safe and hp < 0.75 and actor.isCompletedWithBlood and use("Pray", nil, math.min(10, value(cfg, "PrayFullConversionTime", 10)), 15))
                or attack("Dagger", 8)
                or (safe and not actor.Rig:GetAttribute("RitualOrigin") and use("Ritual", nil, nil, 60))
        elseif name == "Taph" then
            
            acted = (safe and use("SubspaceTripmine", nil, nil, 45))
        elseif name == "Builderman" then
            
            local carrying = actor.CarryingBuilding
            local highlight = actor.CarryableBuildingHighlight
            local building = highlight and highlight.Adornee
            local bh = building and building:FindFirstChildOfClass("Humanoid")
            acted = (carrying ~= nil and safe and self.carryGoal and horizontal(own.Position - self.carryGoal).Magnitude < 3 and use("Move", nil, nil, 2))
                or (safe and bh and bh.Health < bh.MaxHealth * 0.5 and use("Move", nil, nil, 8))
                or (not carrying and safe and use("Sentry", nil, nil, 90))
                or (not carrying and safe and hp <= 0.8 and use("Dispenser", nil, nil, 90))
        elseif name == "Elliot" then
            local teammate = self:Teammate(actor, own, 30, true)
            acted = (fleeing and use("RushHour", nil, nil, 25))
                or (teammate ~= nil and not fleeing and use("ThrowPizza", teammate, nil, 30, value(cfg, "PizzaThrowForce", 60)))
        elseif name == "Dusekkar" then
            local teammate = self:Teammate(actor, own, value(cfg, "SpawnProtectionEffectMaxDistance", 95), false)
            acted = (teammate ~= nil and distance < 60 and not fleeing and self:CanShield(teammate, cfg) and use("SpawnProtection", teammate, nil, 30))
                or attack("PlasmaBeam", value(cfg, "PlasmaBeamHitboxRange", 75), nil, nil, 200)
        elseif name == "Helperbot" then
            local teammate = self:Teammate(actor, own, 30, true)
            acted = ((distance < 32 or teammate ~= nil) and use("Pulse", nil, nil, 35))
                or (safe and self:Teammate(actor, own, 28, false) ~= nil and use("Inspiration", nil, nil, 40))
        elseif name == "JaneDoe" then
            local fraction = math.clamp(distance / 120, 0.3, 0.8)
            local crystalHold = nested(cfg, "Crystal", "ChannelTime", 0.2) + nested(cfg, "Crystal", "MaxChargeTime", 2) * fraction + 0.1
            local crystalSpeed = nested(cfg, "Crystal", "MinSpeed", 35)
                + (nested(cfg, "Crystal", "MaxSpeed", 250) - nested(cfg, "Crystal", "MinSpeed", 35)) * fraction
            acted = attack("Axe", 9)
                or (distance > 22 and distance < 90 and visible and not self:_Danger(sense)
                    and not (actor.State and actor.State.KillerCrystalDisabled)
                    and use("Crystal", target, crystalHold, nil, crystalSpeed))
        elseif name == "Veeronica" then
            acted = self:_VeerTryBattery(sense, actor) or self:_VeerAction(sense, actor)
        elseif name == "#MArtist" then
            acted = attack("SuperDeathKillCombo", 12) or attack("Combo", 10) or attack("QuickAttack", 8)
        elseif name == "#SWATOfficer" then
            acted = fleeing and attack("Flashbang", 35)
        elseif name == "1xFunny" then
            acted = attack("Entanglement", 75) or (distance > 35 and use("UnstableEye", nil, nil, 25))
        elseif name == "JohnDoeFunny" then
            acted = attack("CorruptEnergy", 65, 1.5) or (fleeing and distance < 50 and use("DigitalFootprint", nil, nil, 28))
        elseif name == "c00lkiddFunny" then
            acted = (fleeing and use("WalkspeedOverride", target, nil, 2))
                or (distance < 65 and use("PizzaDelivery", target, nil, 10))
                or (safe and actor.State and next(actor.State.ActiveRobots or {}) and use("c00lgui", nil, nil, 30))
        end
    end
    return acted and self.lastAction or nil
end

function Ability:Maintain(sense)

    local now = sense.now or os.clock()
    self:_ClearAttackFacing()
    for name, held in pairs(self.held) do
        if held.actor.HeldAbilities then held.actor.HeldAbilities[name] = nil end
        self.held[name] = nil
    end
    for key in pairs(self.inputReleases) do
        if self.ctx.input and self.ctx.input.SetKey then pcall(self.ctx.input.SetKey, self.ctx.input, key, false) end
        self.inputReleases[key] = nil
    end
    self:_RestoreNativeInput()
    self.nativeSteerGoal = nil
    local actor = self:GetActor()
    if self.sequence then
        self.sequence.cancelled = true
        if actor then self:_UpdateSequence(sense, actor, sense.root)
        else self.sequence = nil end
    end
    if self.skateOwned == actor and actor and actor.State and actor.State.isSkating and not self.stoppingSkate then
        actor.HeldAbilities = actor.HeldAbilities or {}
        actor.HeldAbilities.Sk8 = true
        self.stoppingSkate = true
    end
    if now >= self.aimUntil then self.aimRoot, self.aimPosition, self.faceCast = nil, nil, nil end
end

function Ability:Reset()
    self:_ClearAttackFacing()
    local sequence = self.sequence
    local sameActor = sequence and sequence.actor == self:GetActor()
    if sameActor and sequence.kind == "Graffiti" then
        self:_SprayInput(sequence.actor, "Idle")
        if sequence.actor.State and sequence.actor.State.SprayState then self:Use(sequence.actor, "Vandalism", {now = os.clock()}) end
    end
    if sameActor and sequence.ownedCrouch and sequence.actor.Rig:GetAttribute("Crouching") then
        self:Use(sequence.actor, "Crouch", {now = os.clock()})
    end
    for key in pairs(self.inputReleases) do
        if self.ctx.input and self.ctx.input.SetKey then pcall(self.ctx.input.SetKey, self.ctx.input, key, false) end
    end
    table.clear(self.inputReleases)
    self:_RestoreNativeInput()
    for name, held in pairs(self.held) do
        if held.actor.HeldAbilities then held.actor.HeldAbilities[name] = nil end
    end
    table.clear(self.held)
    local skatingActor = self.skateOwned
    if skatingActor and skatingActor.State and skatingActor.State.isSkating then
        
        skatingActor.HeldAbilities = skatingActor.HeldAbilities or {}
        skatingActor.HeldAbilities.Sk8 = true
    end
    self.skateOwned = nil
    table.clear(self.lastAttempt)
    self.aimRoot = nil
    self.aimPosition, self.faceCast, self.sequence = nil, nil, nil
    self.nativeControlUntil, self.stoppingSkate = 0, nil
    self.noliCombo, self.noliHitUI, self.noliHitCounter, self.noliWasRushing = nil, nil, nil, nil
    self.guestParryUsed, self.corruptSteerUntil, self.graffitiEscape, self.nextGraffitiEscape = nil, nil, nil, nil
    self.azureHeldAt, self.azureHeldRoot, self.azureThrowPoint = nil, nil, nil
    self.aimUntil = 0
    self.nextAction = 0
end

function Ability:Destroy()
    self:Reset()
    self.destroyed = true
    if self.mouse then
        if self.mouse.GetMousePos == self.mouseWrapper then self.mouse.GetMousePos = self.originalMouse end
        if self.mouse.GetCameraCFrame == self.cameraWrapper then self.mouse.GetCameraCFrame = self.originalCamera end
    end
end

do
    local original = {
        Use = Ability.Use,
        Track = Ability._TrackAttack,
        Clear = Ability._ClearAttackFacing,
        Speed = Ability.TravelSpeed,
        Windup = Ability.Windup,
        Reset = Ability.Reset
    }
    local up = Vector3.new(0, 1, 0)
    local zero = Vector3.new(0, 0, 0)
    local function finite(n)
        return type(n) == "number" and n == n and math.abs(n) < math.huge
    end
    local function valid(v)
        return typeof(v) == "Vector3" and finite(v.X) and finite(v.Y) and finite(v.Z)
    end
    local function direction(v, fallback)
        return valid(v) and v.Magnitude > 0.001 and v.Unit or fallback or Vector3.new(0, 0, -1)
    end
    local function isSlasher(actor)
        local name = actor and actor.ActorName
        return name == "Slasher" or name == "SlasherSwift" or name == "Jason" or name == "!Slasher_FRIDAY"
    end
    local function isNoli(actor)
        return actor and (actor.ActorName == "Noli" or actor.ActorName == "#NoliRacing")
    end
    local function intercept(relative, velocity, speed, limit)
        if not valid(relative) or not valid(velocity) or not finite(speed) or speed <= 0 then return nil end
        local a = velocity:Dot(velocity) - speed * speed
        local b = 2 * relative:Dot(velocity)
        local c = relative:Dot(relative)
        if c < 0.0001 then return 0 end
        local time
        if math.abs(a) < 0.0001 then
            if b < -0.0001 then time = -c / b end
        else
            local discriminant = b * b - 4 * a * c
            if discriminant >= 0 then
                local square = math.sqrt(discriminant)
                local first, second = (-b - square) / (2 * a), (-b + square) / (2 * a)
                if first >= 0 and second >= 0 then time = math.min(first, second)
                elseif first >= 0 then time = first
                elseif second >= 0 then time = second end
            end
        end
        if not finite(time) or time < 0 or time > limit then return nil end
        return time
    end
    Ability._InterceptTime = intercept

    function Ability:_PredictionParams(actor, target, collisionGroup)
        local params = RaycastParams.new()
        params.FilterType = Enum.RaycastFilterType.Exclude
        params.RespectCanCollide = true
        params.IgnoreWater = true
        local ignore = {}
        if actor and actor.Rig then ignore[#ignore + 1] = actor.Rig end
        if target and target.Parent then ignore[#ignore + 1] = target.Parent end
        local actors = workspace:FindFirstChild("Players")
        if actors then ignore[#ignore + 1] = actors end
        params.FilterDescendantsInstances = ignore
        if type(collisionGroup) == "string" and collisionGroup ~= "" then
            pcall(function() params.CollisionGroup = collisionGroup end)
        end
        return params
    end

    function Ability:_AimCast(from, to, radius, params)
        local delta = to - from
        if delta.Magnitude < 0.01 then return nil, true end
        if radius and radius > 0 then
            local ok, hit = pcall(function() return workspace:Spherecast(from, radius, delta, params) end)
            if ok then return hit, true end
        end
        local ok, hit = pcall(function() return workspace:Raycast(from, delta, params) end)
        return hit, ok
    end

    function Ability:_DashCast(from, to, root, params)
        local delta = to - from
        if delta.Magnitude < 0.01 then return nil, true end
        local size = Vector3.new(math.max(2, root.Size.X + 0.45), math.max(2, root.Size.Y + 0.6), math.max(1, root.Size.Z + 0.35))
        local ok, hit = pcall(function()
            return workspace:Blockcast(CFrame.lookAt(from, from + direction(horizontal(delta))), size, delta, params)
        end)
        if ok then return hit, true end
        local side = direction(horizontal(delta)):Cross(up) * (size.X * 0.5)
        local nearest
        for _, offset in ipairs({zero, side, -side, up * 0.8, -up * 0.8}) do
            local result, accepted = self:_AimCast(from + offset, to + offset, 0, params)
            if not accepted then return nil, false end
            if result and (not nearest or result.Distance < nearest.Distance) then nearest = result end
        end
        return nearest, true
    end

    function Ability:_TargetVelocity(target)
        self.predictionSamples = self.predictionSamples or setmetatable({}, {__mode = "k"})
        local now, position = os.clock(), target.Position
        local sample = self.predictionSamples[target]
        local reported = target.AssemblyLinearVelocity
        if not valid(reported) then reported = zero end
        local humanoid = target.Parent and target.Parent:FindFirstChildOfClass("Humanoid")
        local speedLimit = math.max(70, humanoid and humanoid.WalkSpeed * 3 or 70)
        speedLimit = math.min(speedLimit, 220)
        if reported.Magnitude > speedLimit then reported = reported.Unit * speedLimit end
        if sample and now - sample.at >= 0.075 then
            local elapsed = now - sample.at
            local delta = position - sample.position
            local measured = elapsed <= 0.4 and delta.Magnitude <= math.max(12, speedLimit * elapsed * 1.5)
                and delta / elapsed or reported
            if not valid(measured) or measured.Magnitude > speedLimit then measured = reported end
            local nextVelocity
            if reported.Magnitude < 0.75 then
                nextVelocity = measured.Magnitude > 1.5 and measured or zero
            elseif measured.Magnitude < 0.25 then
                nextVelocity = now - (sample.lastChange or sample.at) >= 0.18 and zero or reported
            else
                nextVelocity = reported:Lerp(measured, 0.35)
            end
            if sample.velocity and nextVelocity.Magnitude > 1
                and sample.velocity:Dot(nextVelocity) > 0 then
                nextVelocity = sample.velocity:Lerp(nextVelocity, 0.75)
            end
            sample = {at = now, position = position, velocity = nextVelocity,
                lastChange = delta.Magnitude > 0.1 and now or sample.lastChange or now}
            self.predictionSamples[target] = sample
        elseif not sample then
            sample = {at = now, position = position, velocity = reported, lastChange = now}
            self.predictionSamples[target] = sample
        end
        local velocity = sample.velocity
        if reported.Magnitude < 0.25 and now - (sample.lastChange or now) > 0.2 then velocity = zero end
        if humanoid and humanoid.FloorMaterial ~= Enum.Material.Air then velocity = horizontal(velocity) end
        return valid(velocity) and velocity or zero
    end

    function Ability:_ShotProfile(actor, name, hold)
        local cfg, who = actor.Config or {}, actor.ActorName
        local p = {name = name, windup = original.Windup(self, actor, name), radius = 0.45, maximumTime = 4}
        if who == "c00lkidd" or who == "Irisc00lkiddOverhaul" then
            if name == "CorruptNature" then
                local ricochet = actor.CorruptNatureRicochet == true and cfg.CorruptNatureRicochet
                p.speed = ricochet and value(ricochet, "Speed", 45) or value(cfg, "CorruptNatureSpeed", value(cfg, "CorruptNatureProjectileSpeed", 100))
                p.maximumTime = ricochet and value(ricochet, "Lifetime", 4) or value(cfg, "CorruptNatureLifetime", 4)
            elseif name == "WalkspeedOverride" then
                p.speed = value(cfg, "WalkspeedOverrideSpeed", 90)
                p.windup = value(cfg, "WalkspeedOverrideWindup", 0.5)
                p.maximumTime = value(cfg, "WalkspeedOverrideDuration", 1.34)
                p.dash, p.flat = true, true
            else return nil end
        elseif who == "1x1x1x1" then
            if name == "Entanglement" then
                p.speed = value(cfg, "EntanglementSpeed", value(cfg, "EntanglementProjectileSpeed", 150))
                p.maximumTime = value(cfg, "EntanglementLifetime", 1)
            elseif name == "MassInfection" then
                p.speed = value(cfg, "MassInfectionShockwaveSpeed", 125)
                p.maximumTime = value(cfg, "MassInfectionShockwaveLifetime", 1.5)
            else return nil end
        elseif who == "Nosferatu" or who == "#Nosferatwo" then
            if name == "Bats" or name == "Uppercut" then
                local section = cfg[name]
                if type(section) ~= "table" or not finite(section.ProjectileSpeed) then return nil end
                p.speed = section.ProjectileSpeed
                p.windup = value(section, "Windup", p.windup)
                p.maximumTime = value(section, "ProjectileLifetime", value(section, "Lifetime", 5))
            elseif name == "Spire" and type(cfg.Spire) == "table" then
                p.speed = value(cfg.Spire, "Speed", 15)
                p.windup = value(cfg.Spire, "Windup", 0.75)
                p.pointDelay = value(cfg.Spire, "Delay", 0.55)
                p.dash, p.flat, p.shortDash = true, true, true
            elseif name == "AscentBite" and type(cfg.AscentBite) == "table" then
                p.speed = value(cfg.AscentBite, "Speed", 100)
                p.windup = value(cfg.AscentBite, "Windup", 0.6)
                p.dash, p.maximumTime = true, 1.5
            else return nil end
        elseif who == "Sixer" or who == "#SixerHunt" or who == "Guest666" then
            if name ~= "DemonicPursuit" then return nil end
            local maximumHold = cfg.PursuitHold and cfg.PursuitHold.Max or 1.25
            local charge = math.clamp(tonumber(hold) or maximumHold, 0, maximumHold)
            p.speed = (value(cfg, "PursuitBaseSpeed", 9) + (value(cfg, "PursuitMaxSpeed", 17)
                - value(cfg, "PursuitBaseSpeed", 9)) * charge / math.max(0.01, maximumHold)) * value(cfg, "Speed", 8)
            p.windup, p.maximumTime = charge, value(cfg, "PursuitLength", 0.8)
            p.dash, p.flat = true, true
        else return nil end
        if not finite(p.speed) or p.speed <= 0 then return nil end
        p.windup = math.clamp(tonumber(p.windup) or 0, 0, 5)
        p.maximumTime = math.clamp(tonumber(p.maximumTime) or 4, 0.05, 6)
        return p
    end

    function Ability:_PredictShot(actor, target, profile, remainingWindup)
        local own = actor and rootOf(actor.Rig)
        if not own or not target or not target.Parent or not isAlive(target.Parent) then return nil end
        local origin, position = own.Position, target.Position
        if not valid(origin) or not valid(position) then return nil end
        if profile.flat and math.abs(position.Y - origin.Y) > 4.5 then return nil end
        local velocity = self:_TargetVelocity(target)
        if profile.flat then velocity = horizontal(velocity) end
        local delay = math.clamp(tonumber(remainingWindup) or profile.windup or 0, 0, 5)
        local travel = profile.pointDelay or intercept(position + velocity * delay - origin, velocity, profile.speed, profile.maximumTime)
        if not travel then return nil end
        local total = delay + travel
        local predicted = position + velocity * total
        local motionParams = self:_PredictionParams(actor, target, target.CollisionGroup)
        local hit, checked = self:_AimCast(position, predicted, 1.1, motionParams)
        if not checked then return nil end
        if hit and velocity.Magnitude > 0.01 then
            local stopDistance = math.max(0, hit.Distance - 0.25)
            local stopped = position + velocity.Unit * stopDistance
            local arrival = (stopped - origin).Magnitude / profile.speed
            if not profile.pointDelay and arrival > profile.maximumTime then return nil end
            if delay + arrival >= stopDistance / velocity.Magnitude then predicted = stopped
            else predicted = position + velocity * (delay + arrival) end
        end
        if profile.flat then predicted = Vector3.new(predicted.X, origin.Y, predicted.Z) end
        local group = profile.dash and own.CollisionGroup or "Default"
        local params = self:_PredictionParams(actor, target, group)
        local endpoint = predicted
        if profile.shortDash then
            endpoint = origin + direction(horizontal(predicted - origin)) * math.min((predicted - origin).Magnitude, profile.speed * 0.65)
        end
        local obstruction, clear
        if profile.dash then obstruction, clear = self:_DashCast(origin, endpoint, own, params)
        else obstruction, clear = self:_AimCast(origin, endpoint, profile.radius, params) end
        if not clear or obstruction then return nil end
        return predicted
    end

    function Ability:_PaceActive(actor)
        return isSlasher(actor) and (actor.State and actor.State.isEnraged == true or actor.Enraged == true
            or actor.Rig and actor.Rig:GetAttribute("Enraged") == true) or false
    end

    function Ability:_PrimaryRange(actor)
        return self:_PaceActive(actor) and 10 or 7.1
    end

    function Ability:_PaceCanStart(sense, actor)
        if not isSlasher(actor) or self:_PaceActive(actor) or sense.evading or sense.structureTarget then return false end
        if self:MovementLocked() or not sense.targetRoot or not sense.targetRoot.Parent then return false end
        if os.clock() < (self.paceRequestedAt or -math.huge) + 2 then return false end
        local movement = self.ctx.getMovement and self.ctx.getMovement()
        local stamina = movement and movement:GetStamina() or self.sprinting and self.sprinting.Stamina or sense.stamina
        local reserve = tonumber(self.ctx.settings and self.ctx.settings.KillerReserve) or 5
        if movement and movement._reservePolicy then reserve = movement:_reservePolicy() end
        local loss = self.sprinting and tonumber(self.sprinting.StaminaLoss) or 10
        local stopAt = reserve + math.max(1.5, loss * 0.18)
        return finite(stamina) and stamina <= stopAt
    end

    function Ability:_TryStartPace(sense, actor)
        if not self:_PaceCanStart(sense, actor) then return false end
        return self:Use(actor, "RagingPace", sense, nil)
    end

    function Ability:_UpdatePace(sense, actor)
        if not self:_PaceActive(actor) then self.paceState = nil; return false end
        local now = sense.now or os.clock()
        local state = self.paceState
        if not state or state.actor ~= actor then
            state = {actor = actor, began = now, nextExit = now, attempts = 0}
            self.paceState = state
        end
        if now < self.nextAction or actor.Rig:GetAttribute("Stunned") or actor.Rig:GetAttribute("Ragdolling") then return false end
        local target = sense.targetRoot
        local distance = target and (target.Position - sense.root.Position).Magnitude or math.huge
        local close = target and distance <= 10 and self:LOS(sense.root, target)
        local sprint = self.sprinting
        local stamina = sprint and sprint.Stamina or sense.stamina
        local maximum = sprint and sprint.MaxStamina or (actor.Config and actor.Config.MaxStamina) or 100
        local cap = sprint and sprint.StaminaCap
        if finite(cap) and cap > 0 then maximum = math.min(maximum, cap) end
        local full = finite(stamina) and finite(maximum) and stamina >= maximum - 0.5 and now - state.began >= 1
        if close and not self:IsBlocking(target.Parent) and not state.struck then
            local params = self:_PredictionParams(actor, target, sense.root.CollisionGroup)
            local obstruction, checked = self:_DashCast(sense.root.Position, target.Position, sense.root, params)
            if checked and not obstruction then
                for name, definition in pairs(self:Abilities(actor)) do
                    if definition.KeybindType == "MainAbility" and self:Ready(actor, name, now) then
                        if self:Use(actor, name, sense, target) then
                            state.struck, state.nextExit = true, now + math.max(0.3, self:Windup(actor, name) + 0.1)
                            return true
                        end
                    end
                end
            end
        end
        if not (close or full) or now < state.nextExit or state.attempts >= 3 then return false end
        local input = self.ctx.input
        if not input or type(input.SetKey) ~= "function" then return false end
        local key = Enum.KeyCode.R
        local ok, accepted = pcall(input.SetKey, input, key, true)
        state.nextExit = now + 0.85
        if not ok or accepted ~= true then return false end
        state.attempts = state.attempts + 1
        self.inputReleases[key] = now + 0.08
        self.nextAction = math.max(self.nextAction, now + 0.2)
        return true
    end

    function Ability:_NoliLaunchClear(actor, target, point)
        local root = rootOf(actor.Rig)
        if not root or not point then return false end
        local delta = horizontal(point - root.Position)
        if delta.Magnitude < 0.1 then return false end
        local speed = value(actor.Config, "VoidRushDashSpeed", 60)
        local length = math.min(delta.Magnitude, math.max(12, speed * 0.3))
        local params = self:_PredictionParams(actor, target, root.CollisionGroup)
        local hit, checked = self:_DashCast(root.Position, root.Position + delta.Unit * length, root, params)
        return checked and not hit
    end

    function Ability:_NoliSteer(actor, target, point, face)
        local root = rootOf(actor.Rig)
        if not root then return nil end
        local now = os.clock()
        local current = direction(horizontal(root.AssemblyLinearVelocity), direction(horizontal(root.CFrame.LookVector)))
        if face.rushReleased then return root.Position + current * 30 end
        if face.steerAt and now < face.steerAt and face.steerPoint then return face.steerPoint end
        face.steerAt = now + 0.045
        face.dashStarted = face.dashStarted or now
        local cfg = actor.Config or {}
        local speed = math.max(value(cfg, "VoidRushDashSpeed", 60), horizontal(root.AssemblyLinearVelocity).Magnitude)
        speed = math.clamp(speed, 1, 250)
        local desired = direction(horizontal(point - root.Position), current)
        local params = self:_PredictionParams(actor, target, root.CollisionGroup)
        local elapsed = now - face.dashStarted
        local initial = math.max(0.01, value(cfg, "VoidRushInitialTurnDuration", 1.5))
        local multiplier = value(cfg, "VoidRushInitialTurnMult", 6.6)
        local turnRate = value(cfg, "VoidRushTurnSpeed", 1)
        local function simulate(heading)
            local position, moving, distance = root.Position, current, 0
            for index = 1, 14 do
                local alpha = math.clamp((initial - elapsed - (index - 1) * 0.05) / initial, 0, 1)
                local rate = turnRate * (1 + multiplier * (1 - math.cos(alpha * math.pi * 0.5)))
                local change = heading - moving
                if change.Magnitude > 0.001 then
                    moving = direction(moving + change.Unit * math.min(change.Magnitude, rate * 0.05), moving)
                end
                local nextPosition = position + moving * speed * 0.05
                local hit, checked = self:_DashCast(position, nextPosition, root, params)
                if not checked then return 0, position end
                if hit then return distance + math.max(0, hit.Distance - 0.3), position end
                distance = distance + (nextPosition - position).Magnitude
                position = nextPosition
            end
            return distance, position
        end
        local directClearance = simulate(desired)
        if directClearance >= speed * 0.7 - 0.1 and now >= (face.sideUntil or 0) then
            face.steerPoint = point
            return point
        end
        local candidates = {desired, current}
        local movement = self.ctx.getMovement and self.ctx.getMovement()
        if movement and movement.route then
            local waypoint = movement.route[movement.routeIndex or 1]
            if waypoint and valid(waypoint.Position) then
                local toward = horizontal(waypoint.Position - root.Position)
                if toward.Magnitude > 4 and toward.Magnitude < 50 then candidates[#candidates + 1] = toward.Unit end
            end
        end
        for _, angle in ipairs({20, -20, 40, -40, 65, -65, 85, -85}) do
            local radians = math.rad(angle)
            candidates[#candidates + 1] = Vector3.new(current.X * math.cos(radians) - current.Z * math.sin(radians), 0,
                current.X * math.sin(radians) + current.Z * math.cos(radians))
        end
        local best, bestScore, bestClearance, bestSide
        for _, heading in ipairs(candidates) do
            local clearance, endpoint = simulate(heading)
            local cross = current.X * heading.Z - current.Z * heading.X
            local side = math.abs(cross) < 0.03 and 0 or cross > 0 and 1 or -1
            local progress = (point - root.Position).Magnitude - (point - endpoint).Magnitude
            local score = clearance * 4 + progress * 1.8 + heading:Dot(desired) * 7
            if face.steerSide and now < (face.sideUntil or 0) and side ~= 0 then
                score = score + (side == face.steerSide and 7 or -9)
            end
            if not bestScore or score > bestScore then
                best, bestScore, bestClearance, bestSide = heading, score, clearance, side
            end
        end
        local stoppingDistance = math.max(8, speed * 0.18 + root.Size.X)
        if not best or bestClearance < stoppingDistance then
            if actor.HeldAbilities then actor.HeldAbilities.VoidRush = nil end
            self.held.VoidRush = nil
            face.rushReleased = true
            face.steerPoint = root.Position + current * 30
            return face.steerPoint
        end
        if bestSide ~= 0 and bestSide ~= face.steerSide then
            face.steerSide, face.sideUntil = bestSide, now + 0.35
        end
        face.steerPoint = root.Position + best * 40
        return face.steerPoint
    end

    function Ability:TravelSpeed(actor, name, fallback)
        local pending = self.pendingPredictedCast
        if pending and pending.actor == actor and pending.name == name and pending.profile then return pending.profile.speed end
        return original.Speed(self, actor, name, fallback)
    end

    function Ability:Windup(actor, name)
        local pending = self.pendingPredictedCast
        if pending and pending.actor == actor and pending.name == name and pending.profile then return pending.profile.windup end
        return original.Windup(self, actor, name)
    end

    function Ability:_TrackAttack(target, seconds, speed, windup, gravity)
        local pending = self.pendingPredictedCast
        if not pending or pending.target ~= target then return original.Track(self, target, seconds, speed, windup, gravity) end
        local actor, profile, now = pending.actor, pending.profile, os.clock()
        local face = {target = target, character = self.player.Character, actor = actor, name = pending.name,
            untilTime = now + seconds, speed = speed or 150, windup = windup or 0, began = now,
            managedPrediction = true, profile = profile, noli = pending.noli == true}
        face.options = {exactCamera = true, aimOrigin = rootOf(actor.Rig), nativeTurnRig = face.noli and actor.Rig or nil}
        face.predictor = function()
            local clock = os.clock()
            if self.destroyed or self.faceCast ~= face or self.player.Character ~= face.character
                or clock >= face.untilTime or not target.Parent or not isAlive(target.Parent) then return nil end
            if face.cachedAt and clock - face.cachedAt < 0.008 then return face.cachedPoint end
            face.cachedAt = clock
            local remaining = math.max(0, face.windup - (clock - face.began))
            local result
            if face.noli then
                result = self:Predict(target, face.speed, remaining, gravity)
                local state = actor.Rig:GetAttribute("VoidRushState")
                if face.wasDashing and state ~= "Dashing" then result = nil
                elseif state == "Dashing" and result then
                    face.wasDashing = true
                    result = self:_NoliSteer(actor, target, result, face)
                elseif state == "Charging" and result and not self:_NoliLaunchClear(actor, target, result) then
                    if actor.HeldAbilities then actor.HeldAbilities.VoidRush = nil end
                    self.held.VoidRush = nil
                end
            else
                result = self:_PredictShot(actor, target, profile, remaining)
            end
            face.cachedPoint = result
            return result
        end
        self.faceCast = face
        local predicted = face.predictor()
        if not predicted then self:_ClearAttackFacing(); return end
        if self.ctx.attackFace then pcall(self.ctx.attackFace, target, seconds, face.predictor, face.options) end
        if self.ctx.cameraAim then pcall(self.ctx.cameraAim, predicted, seconds) end
    end

    function Ability:Use(actor, name, sense, target, hold, minInterval, speed)
        local now = sense.now or os.clock()
        if name == "RagingPace" and isSlasher(actor) and not self:_PaceCanStart(sense, actor) then return false end
        local existing = self.faceCast
        if existing and existing.managedPrediction and not existing.noli and now < (existing.protectUntil or 0) then return false end
        local profile = target and self:_ShotProfile(actor, name, hold)
        local rush = target and isNoli(actor) and name == "VoidRush"
        if profile or rush then
            if not self.network or not self:Ready(actor, name, now) then return false end
            if minInterval and now < (self.lastAttempt[name] or 0) + minInterval then return false end
            local predicted = profile and self:_PredictShot(actor, target, profile, profile.windup)
                or rush and self:Predict(target, original.Speed(self, actor, name, speed), original.Windup(self, actor, name))
            if not predicted or rush and not self:_NoliLaunchClear(actor, target, predicted) then return false end
            self.pendingPredictedCast = {actor = actor, target = target, name = name, profile = profile, noli = rush}
        end
        local result = original.Use(self, actor, name, sense, target, hold, minInterval, speed)
        self.pendingPredictedCast = nil
        if result and name == "RagingPace" then self.paceRequestedAt = now end
        if result and profile then
            self.nextAction = math.max(self.nextAction, now + profile.windup + 0.12)
            local face = self.faceCast
            if face and face.profile == profile then face.protectUntil = now + profile.windup + 0.12 end
        end
        return result
    end

    function Ability:_TrackFlightAttack(sense, actor, now)
        local target = sense.targetRoot
        local profile = target and self:_ShotProfile(actor, "AscentBite")
        if not profile then return false end
        if self.flightExitRequested and self.flightAimReleaseAt then
            profile.windup = math.max(0, self.flightAimReleaseAt - now)
        else
            profile.windup = profile.windup + math.max(0, 1.15 - (now - (self.flightBegan or now)))
        end
        local point = self:_PredictShot(actor, target, profile, profile.windup)
        if not point then return false end
        self.pendingPredictedCast = {actor = actor, target = target, name = "AscentBite", profile = profile}
        self:_TrackAttack(target, math.max(0.7, profile.windup + 0.5), profile.speed, profile.windup, 0)
        self.pendingPredictedCast = nil
        return true
    end

    function Ability:_ClearAttackFacing()
        local managed = self.faceCast and self.faceCast.managedPrediction
        original.Clear(self)
        if managed then
            self.aimRoot, self.aimPosition, self.aimUntil = nil, nil, 0
        end
    end

    function Ability:Reset()
        original.Reset(self)
        self.pendingPredictedCast, self.predictionSamples, self.paceState, self.paceRequestedAt = nil, nil, nil, nil
        self.flightAimReleaseAt = nil
    end
end

return Ability

end)()

local function solveFlow(size, pairs, cancelled, budget)
    if cancelled() then return nil, "Flow search cancelled" end
    if type(size) ~= "number" or size < 2 or size > 12 then
        return nil, "Unsupported Flow grid size"
    end
    local count = size * size
    local neighbors, endpoints, occupied, done, paths = {}, {}, {}, {}, {}
    local pairCount = 0
    for cell = 1, count do
        local row, col = math.floor((cell - 1) / size) + 1, (cell - 1) % size + 1
        local list = {}
        if row > 1 then table.insert(list, cell - size) end
        if col > 1 then table.insert(list, cell - 1) end
        if row < size then table.insert(list, cell + size) end
        if col < size then table.insert(list, cell + 1) end
        neighbors[cell] = list
    end
    for color, pair in pairs do
        if type(pair) ~= "table" or #pair ~= 2 then return nil, "Invalid Flow pair" end
        for _, cell in pair do
            if type(cell) ~= "number" or cell % 1 ~= 0 or cell < 1 or cell > count
                or endpoints[cell] ~= nil then
                return nil, "Invalid or overlapping Flow endpoints"
            end
            endpoints[cell] = color
        end
        pairCount += 1
    end
    if pairCount == 0 then return nil, "Flow board is not ready" end

    local deadline = os.clock() + (budget or 8)
    local nodes, expired = 0, false
    local function checkBudget()
        nodes += 1
        if nodes == 1 or nodes % 600 == 0 then
            task.wait()
            expired = cancelled() or os.clock() > deadline or nodes > 1000000
        end
        return not expired
    end
    local function passable(cell, color, start, goal)
        return cell == start or cell == goal
            or (occupied[cell] == nil and endpoints[cell] == nil)
    end

    local function distances(color, start, goal)
        local distance = {[goal] = 0}
        local queue, first = {goal}, 1
        while first <= #queue do
            local cell = queue[first]
            first += 1
            for _, nextCell in neighbors[cell] do
                if distance[nextCell] == nil and passable(nextCell, color, start, goal) then
                    distance[nextCell] = distance[cell] + 1
                    table.insert(queue, nextCell)
                end
            end
        end
        return distance, #queue
    end
    local connectNext
    connectNext = function(remaining)
        if remaining == 0 then return true end
        if not checkBudget() then return false end
        local selected, bestScore
        for color, pair in pairs do
            if not done[color] then
                local distance, area = distances(color, pair[1], pair[2])
                if distance[pair[1]] == nil then return false end
                local exits = 0
                for _, cell in neighbors[pair[1]] do
                    if passable(cell, color, pair[1], pair[2]) then exits += 1 end
                end
                local score = exits * 1000 + area - distance[pair[1]]
                if bestScore == nil or score < bestScore then selected, bestScore = color, score end
            end
        end
        local pair = pairs[selected]
        local start, goal = pair[1], pair[2]
        local path = {start}
        occupied[start] = selected
        local walk
        walk = function(head)
            if not checkBudget() then return false end
            if head == goal then
                done[selected], paths[selected] = true, table.clone(path)
                if connectNext(remaining - 1) then return true end
                done[selected], paths[selected] = nil, nil
                return false
            end
            local distance = distances(selected, head, goal)
            if distance[head] == nil then return false end
            
            for color, other in pairs do
                if color ~= selected and not done[color] then
                    local reach = distances(color, other[1], other[2])
                    if reach[other[1]] == nil then return false end
                end
            end
            local choices = {}
            for _, cell in neighbors[head] do
                if occupied[cell] == nil and (endpoints[cell] == nil or cell == goal)
                    and distance[cell] ~= nil then table.insert(choices, cell) end
            end
            table.sort(choices, function(a, b)
                if distance[a] == distance[b] then return a < b end
                return distance[a] < distance[b]
            end)
            for _, cell in choices do
                occupied[cell] = selected
                table.insert(path, cell)
                if walk(cell) then return true end
                path[#path] = nil
                occupied[cell] = nil
                if expired then return false end
            end
            return false
        end
        if walk(start) then return true end
        occupied[start] = nil
        return false
    end
    if connectNext(pairCount) then return paths end
    return nil, expired and "Flow search timed out; will retry" or "No non-overlapping Flow solution found"
end

local function generatorWait(seconds, cancelled)
    local finish = os.clock() + seconds
    repeat
        if cancelled() then return false end
        task.wait(math.min(0.035, math.max(0.01, finish - os.clock())))
    until os.clock() >= finish
    return not cancelled()
end

local function drawConnectPuzzle(session, cancelled)
    local input, renderer = session.__input, session.__renderer
    local board = input and input.Board
    if not board or not renderer then return false, "Connect UI is not ready" end
    for index in ipairs(board.Blobs) do
        if cancelled() then return false, "Cancelled" end
        if not board:GetLink(index) then
            local mate = board:GetMate(index)
            if not mate or mate == index or board:GetColor(index) ~= board:GetColor(mate) then
                return false, "Connect board has an unmatched square"
            end
            local from = renderer:ScreenCenter(index)
            local target = renderer:ScreenCenter(mate)
            input:__begin(index, from)
            if input.Dragging ~= index then return false, "Connect drag did not begin" end
            for step = 1, 10 do
                if cancelled() then return false, "Cancelled" end
                from = renderer:ScreenCenter(index)
                target = renderer:ScreenCenter(mate)
                input:__drag(from:Lerp(target, step / 10))
                if not generatorWait(0.035, cancelled) then return false, "Cancelled" end
            end
            input:__release(renderer:ScreenCenter(mate))
            if not board:GetLink(index) then return false, "Connect square did not attach" end
            if board:IsSolved() then return true, "Connect submitted; waiting for server" end
            if not generatorWait(0.1, cancelled) then return false, "Cancelled" end
        end
    end
    return board:IsSolved(), "Connect submitted; waiting for server"
end

local function turnGearPuzzle(session, cancelled)
    if session.__spunAt then return true, "Gear turned; waiting for server" end
    local input, renderer = session.__input, session.__renderer
    if not input or not renderer then return false, "Gear UI is not ready" end

    if not generatorWait(1.15, cancelled) then return false, "Cancelled" end
    local presentationDeadline = os.clock() + 3
    while renderer.__flight do
        if cancelled() or os.clock() > presentationDeadline then return false, "Gear presentation did not finish" end
        task.wait(0.035)
    end
    local turns = session.Network.Properties:Get("Turns")
    turns = type(turns) == "number" and math.clamp(turns, 1, 30) or 6
    local steps = math.ceil(turns * 24)
    for step = 0, steps + 24 do
        if cancelled() then return false, "Cancelled" end
        if session.__spunAt then return true, "Gear turned; waiting for server" end
        local center = renderer:GetCenter()
        local size = renderer.CenterGear and renderer.CenterGear.AbsoluteSize
        local radius = math.clamp(size and size.X * 0.35 or 48, 24, 90)
        local angle = math.rad(step * 15)

        input:__onPointer(center + Vector2.new(math.cos(angle), math.sin(angle)) * radius)
        if not generatorWait(0.03, cancelled) then return false, "Cancelled" end
    end
    return session.__spunAt ~= nil, "Gear did not accept a full clockwise turn sequence"
end

local function pressLockPuzzle(session, cancelled)
    local input = session.__input
    local board = session.__renderer and session.__renderer.Board
    if not input or not board then return false, "Lock UI is not ready" end
    local config = board.Config
    if type(config.Speed) ~= "number" or config.Speed <= 0 then return false, "Lock speed is unavailable" end
    local duration = math.clamp((tonumber(config.Hits) or 5) * 360 / config.Speed + 8, 12, 90)
    local finish = os.clock() + duration
    while not board:IsBroken() do
        if cancelled() then return false, "Cancelled" end
        if os.clock() > finish then return false, "Lock timing search timed out" end
        local now = workspace:GetServerTimeNow()
        if now >= config.StartTime then
            local angle = board:AngleAt(now)
            local difference = (angle - board.State.Target + 180) % 360 - 180
            local innerWindow = math.max(2, (tonumber(config.TargetSize) or 12) * 0.3)
            if math.abs(difference) <= innerWindow and board:IsOnTarget(angle) then

                input:__press()
                if not board:IsBroken() and not generatorWait(0.06, cancelled) then return false, "Cancelled" end
            end
        end
        task.wait(0.01)
    end
    return true, "Lock submitted; waiting for server"
end

local function createGenerators(ctx)
    local rs = game:GetService("ReplicatedStorage")
    local player = ctx.player or game:GetService("Players").LocalPlayer
    local binderClass, flowBoard
    local puzzleClasses = {}
    local errorText
    local adapter = {Available = false, Status = "Loading generator modules"}
    local epoch, activeModel, workerSession = 0, nil, nil
    local retryAt, enterAt, enterStartedAt, solving, destroyed = 0, 0, 0, false, false
    local unavailableUntil = setmetatable({}, {__mode = "k"})
    local puzzleFailures = setmetatable({}, {__mode = "k"})
    local activeBinder
    local function getRoot(value)
        if typeof(value) ~= "Instance" then
            return type(value) == "table" and (value.root or value.Root) or nil
        end
        if value:IsA("BasePart") then return value end
        return value:FindFirstChild("HumanoidRootPart") or value.PrimaryPart
    end
    local function binder(model)
        return binderClass and model and binderClass:FromInstance(model)
    end
    local function puzzleKind(model)
        local puzzle = model:GetAttribute("Puzzle")
        if puzzle == nil or puzzle == "" then return "Flow" end
        if type(puzzle) ~= "string" then return nil end
        puzzle = string.lower(puzzle)
        for _, kind in ipairs({"Flow", "Connect", "Gear", "Lock"}) do
            if string.find(puzzle, string.lower(kind), 1, true) then return kind end
        end
        return nil
    end
    local function property(bound, key, fallback)
        if not bound then return fallback end
        local success, value = pcall(function() return bound.Network.Properties:Get(key) end)
        if success and value ~= nil then return value end
        return fallback
    end
    local function complete(bound)
        if property(bound, "Completed", false) == true then return true end

        local counter, maximum = property(bound, "Counter", nil), property(bound, "MaxCounter", nil)
        return type(counter) == "number" and type(maximum) == "number" and maximum > 0 and counter >= maximum
    end
    local function gearCount()
        local ok, value = pcall(function() return player:GetAttribute("Gears") end)
        return ok and type(value) == "number" and math.max(0, value) or 0
    end
    local function occupiedByMe(bound)
        for _, userId in property(bound, "Occupants", {}) do
            if userId == player.UserId then return true end
        end
        return bound and bound.__sitting ~= nil or false
    end
    local function runningPuzzle()

        for _, kind in ipairs({"Flow", "Connect", "Gear", "Lock"}) do
            for key, value in pairs(puzzleClasses[kind] or {}) do
                if tostring(key) == "MinigameKey(Running)" and type(value) == "table" then
                    for _, session in pairs(value) do
                        local input = session.__input
                        if input and not input.Ended and property(session, "FixerUserId", 0) == player.UserId then
                            return session, kind
                        end
                    end
                end
            end
        end
        return nil
    end
    local function promptFor(model, bound)
        local main = model:FindFirstChild("Main")
        return bound and bound.__prompt or main and main:FindFirstChildOfClass("ProximityPrompt"), main
    end
    local function clearApproach(character, model, from, goal)
        local delta = goal - from
        if delta.Magnitude < 0.05 then return true end
        local params = RaycastParams.new()
        params.FilterType, params.RespectCanCollide = Enum.RaycastFilterType.Exclude, true
        local exclusions = {}
        if character then table.insert(exclusions, character) end
        local actors = workspace:FindFirstChild("Players")
        if actors then table.insert(exclusions, actors) end
        local positions = model:FindFirstChild("Positions")
        if positions then table.insert(exclusions, positions) end
        params.FilterDescendantsInstances = exclusions

        return workspace:Raycast(from, delta, params) == nil
    end
    local function seatGoal(model)
        local root = getRoot(player.Character)
        local bound, best, bestDistance = binder(model), nil, math.huge
        local occupants = property(bound, "Occupants", {})
        local positions = model:FindFirstChild("Positions")
        if positions then
            for _, position in positions:GetChildren() do
                if position:IsA("BasePart") and (occupants[position.Name] == nil
                    or occupants[position.Name] == 0 or occupants[position.Name] == player.UserId) then
                    local distance = root and (root.Position - position.Position).Magnitude or 0
                    if distance < bestDistance then best, bestDistance = position.Position, distance end
                end
            end
        end
        return best 
    end
    local function canEnter(model, bound, character, root, goal)
        local prompt, main = promptFor(model, bound)
        if not prompt or not main then return false, "Waiting for generator prompt" end
        if prompt.Enabled == false or (tonumber(prompt.MaxActivationDistance) or 0) <= 0 then
            return false, "Generator prompt unavailable"
        end
        local delta = root.Position - goal
        if math.sqrt(delta.X * delta.X + delta.Z * delta.Z) > 2.25 or math.abs(delta.Y) > 2.5 then
            return false, "Approaching generator work position"
        end
        if (root.Position - main.Position).Magnitude > math.max(0, prompt.MaxActivationDistance - 0.1) then
            return false, "Approaching generator prompt"
        end
        if not clearApproach(character, model, root.Position, goal) then return false, "Approaching clear generator side" end
        return true
    end
    function adapter:GetStatus(model)
        if destroyed then return "Stopped" end
        if not self.Available then return "Loading" end
        if not model or not model.Parent or not model:IsDescendantOf(workspace) then return "Missing" end
        local bound = binder(model)
        if not bound then return "Waiting for binder" end
        if complete(bound) then return "Complete" end
        local kind = puzzleKind(model)
        if not kind or not puzzleClasses[kind] then return "Unsupported puzzle" end
        if (unavailableUntil[model] or 0) > os.clock() then return "Retry delay" end
        if kind == "Gear" and gearCount() < 1 then return "Needs gear" end
        if occupiedByMe(bound) then return "Repairing" end
        local prompt = promptFor(model, bound)
        if not prompt then return "Waiting for generator prompt" end
        if prompt.Enabled == false or (tonumber(prompt.MaxActivationDistance) or 0) <= 0 then return "Generator prompt unavailable" end
        if not seatGoal(model) then return "Occupied" end
        return "Available"
    end
    function adapter:Find(root, killers)
        if destroyed or not self.Available then return nil end
        local position = typeof(root) == "Vector3" and root or root and root.Position
        if not position then return nil end
        local best, bestScore = nil, math.huge
        for model, bound in pairs(binderClass:GetAll()) do
            if self:IsAvailable(model) then
                local goal = self:GetGoal(model)
                if goal then
                    local score = (position - goal).Magnitude
                    for _, killer in killers or {} do
                        local threat = getRoot(killer)
                        if threat then
                            local distance = (threat.Position - goal).Magnitude
                            score += math.max(0, 80 - distance) * 3
                            if distance < 25 then score += 500 end
                        end
                    end
                    if score < bestScore then best, bestScore = model, score end
                end
            end
        end
        
        return best
    end
    function adapter:IsBusy()
        if not activeModel or not self:IsAvailable(activeModel) then
            if activeModel or activeBinder then self:Cancel() end
            return false
        end
        return solving or occupiedByMe(activeBinder)
    end
    function adapter:IsAvailable(model)
        local status = self:GetStatus(model)
        return status == "Available" or status == "Repairing"
    end
    function adapter:GetGoal(model)
        return self:IsAvailable(model) and seatGoal(model) or nil
    end
    function adapter:NeedsGear()
        if destroyed or not self.Available or gearCount() > 0 or not puzzleClasses.Gear then return false end
        for model, bound in pairs(binderClass:GetAll()) do
            if model.Parent and model:IsDescendantOf(workspace) and puzzleKind(model) == "Gear" and not complete(bound) then return true end
        end
        return false
    end
    function adapter:Cancel()
        epoch += 1
        solving, workerSession = false, nil
        if activeBinder and (occupiedByMe(activeBinder) or enterStartedAt > 0) then
            pcall(function()
                if activeBinder.__sitting then
                    activeBinder:__leave()
                else
                    
                    activeBinder.Network:FireServer("Leave")
                end
            end)
        end
        activeBinder, activeModel = nil, nil
        enterAt, enterStartedAt, retryAt = 0, 0, 0
    end
    function adapter:Update(sense, model)
        if destroyed or not self.Available then return false, errorText or self.Status end
        local status = self:GetStatus(model)
        if status ~= "Available" and status ~= "Repairing" then
            self:Cancel()
            return false, status == "Complete" and "Generator complete" or status
        end
        if activeModel ~= model then self:Cancel(); activeModel = model end
        activeBinder = binder(model)
        if not activeBinder then return false, "Waiting for generator binder" end
        if complete(activeBinder) then
            self:Cancel()
            return false, "Generator complete"
        end
        local root = sense and (sense.root or sense.Root) or getRoot(player.Character)
        if not root then return false, "Waiting for character" end
        if not occupiedByMe(activeBinder) then
            if enterStartedAt > 0 and os.clock() - enterStartedAt >= 7 then
                unavailableUntil[model] = os.clock() + 15
                self:Cancel()
                self.Status = "Generator entry timed out; choosing another route"
                return false, self.Status
            end
            local goal = self:GetGoal(model)
            if not goal then return false, "Generator sides occupied" end
            local nearby, reason = canEnter(model, activeBinder, sense and sense.character or player.Character, root, goal)
            if not nearby then
                if enterStartedAt > 0 then self:Cancel() end
                return false, reason
            end
            if os.clock() >= enterAt then

                local success, failure = pcall(function() activeBinder.Network:FireServer("Enter") end)
                if not success then
                    unavailableUntil[model] = os.clock() + 15
                    self:Cancel()
                    self.Status = "Generator entry unavailable: " .. tostring(failure)
                    return false, self.Status
                end
                if enterStartedAt == 0 then enterStartedAt = os.clock() end
                enterAt = os.clock() + 2
            end

            return false, "Waiting for generator entry"
        end
        enterStartedAt = 0
        local session, kind = runningPuzzle()
        if session and session ~= workerSession and os.clock() >= retryAt then
            workerSession, solving = session, true
            local token = epoch
            local function cancelled()
                return destroyed or token ~= epoch or not model.Parent
                    or complete(activeBinder)
                    or not occupiedByMe(activeBinder) or session.__input.Ended
            end
            task.spawn(function()
                local puzzleFailed = false
                local success, err = pcall(function()
                    local input = session.__input
                    if kind == "Connect" then
                        self.Status = "Dragging matching connector squares"
                        local solved, message = drawConnectPuzzle(session, cancelled)
                        puzzleFailed = not solved and not cancelled()
                        if not cancelled() then self.Status = message end
                        return
                    elseif kind == "Gear" then
                        self.Status = "Turning repair gear clockwise"
                        local solved, message = turnGearPuzzle(session, cancelled)
                        puzzleFailed = not solved and not cancelled()
                        if not cancelled() then self.Status = message end
                        return
                    elseif kind == "Lock" then
                        self.Status = "Timing lock target presses"
                        local solved, message = pressLockPuzzle(session, cancelled)
                        puzzleFailed = not solved and not cancelled()
                        if not cancelled() then self.Status = message end
                        return
                    end
                    local board = input.Board
                    self.Status = "Solving Flow puzzle"
                    local paths, failure = solveFlow(board.Size, board.Pairs, cancelled, 8)
                    if cancelled() then return end
                    if not paths then self.Status = failure; puzzleFailed = true; return end
                    local valid, why = flowBoard.Validate(board.Size, board.Pairs, paths)
                    if not valid then self.Status = "Flow validation failed: " .. tostring(why); puzzleFailed = true; return end

                    for color, path in pairs(paths) do
                        if cancelled() then return end
                        input:__begin(path[1])
                        for index = 2, #path do
                            if cancelled() then return end
                            input:__step(path[index])
                            task.wait(0.035)
                        end
                        input:__release()
                        task.wait(0.08)
                    end
                    self.Status = "Flow submitted; waiting for server"
                end)
                if token == epoch then
                    solving = false
                    retryAt = os.clock() + (success and 3 or 5)
                    if not success then self.Status = "Generator puzzle: " .. tostring(err) end
                    if not success or puzzleFailed then
                        puzzleFailures[model] = (puzzleFailures[model] or 0) + 1
                        if puzzleFailures[model] >= 2 then
                            local failure = self.Status
                            unavailableUntil[model] = os.clock() + 15
                            self:Cancel()
                            self.Status = "Puzzle unavailable; trying another generator: " .. tostring(failure)
                            return
                        end
                    else puzzleFailures[model] = nil end
                    if session.__input and not session.__input.Ended then workerSession = nil end
                end
            end)
        end
        if session then return true, self.Status end
        return true, "Repairing generator / waiting for puzzle"
    end
    function adapter:Destroy()
        self:Cancel()
        destroyed = true
    end

    task.spawn(function()
        local success, reason = pcall(function()
            binderClass = require(rs.Systems.Player.Game.Generators.GeneratorClientBinder)
            local group = rs.Systems.Player.Game.Minigames
            for _, kind in ipairs({"Flow", "Connect", "Gear", "Lock"}) do
                local found, module = pcall(function() return group[kind .. "ClientMinigame"] end)
                if found and module then
                    local loaded, class = pcall(require, module)
                    if loaded and type(class) == "table" then puzzleClasses[kind] = class end
                end
            end
            local loaded, board = pcall(function() return require(rs.Modules.Minigames.FlowBoard) end)
            if loaded then flowBoard = board end
            if not flowBoard then puzzleClasses.Flow = nil end
            if not next(puzzleClasses) then error("No compatible client minigames loaded") end
        end)
        if destroyed then return end
        if success then
            adapter.Available, adapter.Status = true, "Ready"
        else
            errorText = "Generator adapter unavailable: " .. tostring(reason)
            adapter.Status = errorText
        end
    end)
    task.delay(12, function()
        if not destroyed and not adapter.Available and not errorText then
            adapter.Status = "Generator modules still loading; check game initialization"
        end
    end)
    return adapter
end

local function createDestinationPlanner(ctx)
    local planner = {generation = 0, busy = false, workerRunning = false, destroyed = false}
    local player = ctx.player or game:GetService("Players").LocalPlayer
    local settings = ctx.settings or {}
    local world = game:GetService("Workspace")
    local pathfinding = game:GetService("PathfindingService")
    local UP, ZERO = Vector3.yAxis, Vector3.zero
    local function flat(v) return Vector3.new(v.X, 0, v.Z) end
    local function direction(v, fallback)
        local f = flat(v)
        return f.Magnitude > 0.01 and f.Unit or (fallback or Vector3.new(1, 0, 0))
    end
    local function distance(a, b) return (a - b).Magnitude end

    function planner:IsBusy()
        return self.busy and not self.destroyed
    end

    function planner:Cancel()
        self.generation += 1
        self.request = nil
        self.busy = false

    end

    function planner:Destroy()
        self:Cancel()
        self.destroyed = true
    end

    function planner:_current(request)
        if self.destroyed or self.request ~= request or self.generation ~= request.generation then return false end
        if player.Character ~= request.character or request.humanoid.Health <= 0 then return false end
        local parent = request.character.Parent
        local name = parent and parent.Name or ""
        local role = name:find("Killer") and "Killer" or (name:find("Survivor") and "Survivor" or nil)
        if role and role ~= request.role then return false end
        if request.isCurrent then
            local ok, current = pcall(request.isCurrent)
            if not ok or current == false then return false end
        end
        return true
    end

    local function ground(request, point)

        local hit = world:Raycast(point + UP * 2, -UP * (request.maxDrop + 10), request.params)
        if not hit then hit = world:Raycast(point + UP * 24, -UP * (request.maxDrop + 32), request.params) end
        if not request.movement:_safeSurface(hit) then return nil end
        local floor = hit.Position
        local rootPoint = floor + UP * request.height
        local actualDistance = distance(rootPoint, request.origin)
        if actualDistance < request.minimum or actualDistance > request.maximum then return nil end
        for _, old in ipairs(request.urgent and {} or request.avoidGoals) do
            if typeof(old) == "Vector3" and flat(old - rootPoint).Magnitude < 22 then return nil end
        end
        
        local side = Vector3.new(request.radius, 0, 0)
        local front = Vector3.new(0, 0, request.radius)
        for _, offset in ipairs({ZERO, side, -side, front, -front}) do
            local support = world:Raycast(rootPoint + offset + UP * 1, -UP * (request.height + 3), request.params)
            if not request.movement:_safeSurface(support) or math.abs(support.Position.Y - floor.Y) > 1.5 then return nil end
            local low = floor + offset + UP * 0.3
            if world:Raycast(low, UP * (request.bodyHeight - 0.3), request.params) then return nil end
        end
        return rootPoint
    end

    function planner:_candidates(request)
        local away = request.kind == "roam" and request.heading
            or request.killer and direction(request.origin - request.killer.Position) or direction(request.root.CFrame.LookVector)
        local baseAngle = math.atan2(away.Z, away.X)
        local factors = request.urgent and {0.16, 0.5, 0.84} or {0.5, 0.7, 0.3, 0.5}
        local angleCount = request.urgent and 32 or 16
        local radiusCount = request.urgent and #factors or 1
        local candidates = {}
        for index = 0, angleCount - 1 do
            if not self:_current(request) then break end
            local angle = baseAngle + index * math.pi * 2 / angleCount
            for radialIndex = 1, radiusCount do

                local sampleAngle = angle + (request.urgent and (radialIndex - 1) * math.pi * 2 / angleCount / radiusCount or 0)
                local heading = Vector3.new(math.cos(sampleAngle), 0, math.sin(sampleAngle))
                local factor = request.urgent and factors[radialIndex] or factors[index % 4 + 1]
                local radius = request.minimum + (request.maximum - request.minimum) * factor
                local point = ground(request, request.origin + heading * radius)
                if point then
                    local separation = request.killer and distance(point, request.killer.Position) or radius
                    local score = request.kind == "escape" and separation * 0.5
                        + heading:Dot(away) * (request.allowKillerPass and 2 or 12)
                        or heading:Dot(request.heading) * 35 + math.random() * 8

                    for _, old in ipairs(request.avoidGoals) do
                        if typeof(old) == "Vector3" and flat(old - point).Magnitude < 22 then score -= 90 end
                    end
                    table.insert(candidates, {point = point, score = score, sector = math.floor(index / (angleCount / 4)) + 1})
                end
            end
        end
        table.sort(candidates, function(a, b) return a.score > b.score end)

        local ordered, selected = {}, {}
        local sectors = request.urgent and {1, 3, 2, 4} or {1, 2, 3, 4}
        for _, sector in ipairs(sectors) do
            for _, candidate in ipairs(candidates) do
                if candidate.sector == sector then
                    table.insert(ordered, candidate)
                    selected[candidate] = true
                    break
                end
            end
        end
        if request.urgent then

            local left = true
            while left do
                left = false
                for _, sector in ipairs(sectors) do
                    for _, candidate in ipairs(candidates) do
                        if candidate.sector == sector and not selected[candidate] then
                            table.insert(ordered, candidate)
                            selected[candidate], left = true, true
                            break
                        end
                    end
                end
            end
        else
            for _, candidate in ipairs(candidates) do
                if not selected[candidate] then table.insert(ordered, candidate) end
            end
        end
        return ordered, #candidates
    end

    local function closestDistance(a, b, point)
        local delta = b - a
        local lengthSquared = delta:Dot(delta)
        local t = lengthSquared > 0.001 and math.clamp((point - a):Dot(delta) / lengthSquared, 0, 1) or 0
        return distance(a + delta * t, point)
    end

    function planner:_validateRoute(request, raw, candidate)
        if #raw < 2 or #raw > 160 then return nil end
        local route, actions, total, risk, minimum, early = {}, {}, 0, 0, math.huge, nil
        local hazardRisk = 0
        local killerPosition = request.killer and request.killer.Parent and request.killer.Position or nil

        local previous, previousAction = candidate.start or request.origin, Enum.PathWaypointAction.Walk
        for _, waypoint in ipairs(raw) do
            if waypoint.Action == Enum.PathWaypointAction.Jump and not request.allowJump then return nil end

            local support = world:Raycast(waypoint.Position + UP, -UP * (request.height + 4), request.params)
            if not request.movement:_safeSurface(support) then return nil end
            local point = support.Position + UP * request.height
            if math.abs(point.Y - waypoint.Position.Y) > request.height + 2 then return nil end
            if point.Y - previous.Y > request.maxJumpRise then return nil end
            if previous.Y - point.Y > request.maxDrop then return nil end
            local delta = point - previous
            local segmentLength = delta.Magnitude
            if segmentLength > 0.05 then
                if request.movement.HazardPenalty then
                    hazardRisk += request.movement:HazardPenalty(previous, point, request.hazards)
                end
                local jumpSegment = waypoint.Action == Enum.PathWaypointAction.Jump or previousAction == Enum.PathWaypointAction.Jump
                if not jumpSegment and not request.urgent then
                    if not request.movement:_bodyClear(previous, point, direction(delta), request.height,
                        request.bodyHeight, request.radius, request.params) then return nil end
                elseif jumpSegment then

                    for _, endpoint in ipairs({previous, point}) do
                        local overhead = request.urgent and math.max(0.5, request.bodyHeight - request.height - 0.1)
                            or request.bodyHeight - request.height + 1
                        if world:Raycast(endpoint, UP * overhead, request.params) then return nil end
                    end
                elseif delta.Y >= -2.5 then

                    local samples = math.clamp(math.ceil(segmentLength / 4), 1, 24)
                    for step = 1, samples do
                        local probe = previous:Lerp(point, step / samples)
                        local floorHit = world:Raycast(probe + UP, -UP * (request.height + 3), request.params)
                        if not request.movement:_safeSurface(floorHit) then return nil end
                        if math.abs(floorHit.Position.Y + request.height - probe.Y) > 2.5 then return nil end
                    end
                end
                if killerPosition then
                    minimum = math.min(minimum, closestDistance(previous, point, killerPosition))
                    local steps = math.clamp(math.ceil(segmentLength / 4), 1, 12)
                    for step = 1, steps do
                        local p = previous:Lerp(point, step / steps)
                        local near = math.max(0, 24 - distance(p, killerPosition))
                        local earlyWeight = total + segmentLength * step / steps < 30 and 2 or 0.7
                        risk += near * near * earlyWeight * math.min(4, segmentLength / steps)
                    end
                end
                if not early and total + segmentLength >= 12 then early = previous:Lerp(point, (12 - total) / segmentLength) end
                total += segmentLength
                if total > request.maximum * 6 then return nil end
            end
            table.insert(route, point)
            table.insert(actions, waypoint.Action or Enum.PathWaypointAction.Walk)
            previous, previousAction = point, waypoint.Action
        end
        local final = route[#route]
        if distance(final, candidate.point) > 7 then return nil end
        local finalDistance = distance(final, request.origin)
        local liveDistance = distance(final, request.root.Position)
        if finalDistance < request.minimum - 0.05 or finalDistance > request.maximum + 0.05
            or (not request.urgent and (liveDistance < request.minimum * 0.45 or liveDistance > request.maximum + 35)) then return nil end
        for _, old in ipairs(request.urgent and {} or request.avoidGoals) do
            if typeof(old) == "Vector3" and flat(old - final).Magnitude < 22 then return nil end
        end
        local score = candidate.score - total * 0.13
        local initialGain = 0
        if killerPosition then
            if request.kind == "escape" then
                local liveAway = direction(request.root.Position - killerPosition)
                score = distance(final, killerPosition) * 0.5
                    + direction(final - request.root.Position):Dot(liveAway) * (request.allowKillerPass and 2 or 12) - total * 0.13
            end
            early = early or final
            initialGain = distance(early, killerPosition) - distance(request.root.Position, killerPosition)
            score += initialGain * (request.allowKillerPass and 1.5 or 7)
                + math.min(minimum, 60) * (request.allowKillerPass and 0.2 or 1.5)
                - risk * (request.allowKillerPass and 0.006 or 0.06)
        end
        score -= hazardRisk * 0.4
        return {goal = final, score = score, length = total, minSeparation = minimum,
            initialGain = initialGain, route = route, actions = actions, routeOrigin = candidate.start or request.origin}
    end

    function planner:_search(request)
        local candidates, count = self:_candidates(request)
        local metadata = {status = "No reachable destination", kind = request.kind, origin = request.origin,
            minDistance = request.minimum, maxDistance = request.maximum, candidates = count, paths = 0,
            urgent = request.urgent, allowKillerPass = request.allowKillerPass, character = request.character}
        local function ready(best)
            metadata.status, metadata.length = "Ready", best.length
            metadata.minSeparation, metadata.initialGain = best.minSeparation, best.initialGain
            metadata.route, metadata.actions = best.route, best.actions
            metadata.routeOrigin, metadata.score = best.routeOrigin, best.score
            return best.goal, metadata
        end
        local checked = {}
        for index, candidate in ipairs(candidates) do
            if index > (request.urgent and 12 or 6) or not self:_current(request) then break end
            if os.clock() - request.started > (request.urgent and 4.5 or 5.5) then metadata.status = "Planning budget reached"; break end
            if (settings.Jump ~= false) ~= request.jumpSetting then metadata.status = "Settings changed"; break end
            local path = pathfinding:CreatePath({AgentRadius = request.radius, AgentHeight = request.bodyHeight,
                AgentCanJump = request.allowJump, AgentCanClimb = true, WaypointSpacing = 5})
            metadata.paths += 1
            candidate.start = request.root.Position
            local ok = pcall(path.ComputeAsync, path, candidate.start, candidate.point)
            local firstValid
            if self:_current(request) and ok and path.Status == Enum.PathStatus.Success then
                local raw = path:GetWaypoints()
                local valid = self:_validateRoute(request, raw, candidate)
                if valid then
                    if request.urgent then firstValid = valid
                    else table.insert(checked, {raw = raw, candidate = candidate}) end
                end
            end
            pcall(function() path:Destroy() end)
            if not self:_current(request) then break end

            if firstValid and (settings.Jump ~= false) == request.jumpSetting then return ready(firstValid) end
        end
        local best
        if self:_current(request) and (settings.Jump ~= false) == request.jumpSetting then

            for _, result in ipairs(checked) do
                local valid = self:_validateRoute(request, result.raw, result.candidate)
                if valid and (not best or valid.score > best.score) then best = valid end
            end
        end
        if best and self:_current(request) then
            local liveDistance = distance(best.goal, request.root.Position)
            if request.urgent or (liveDistance >= request.minimum * 0.45 and liveDistance <= request.maximum + 35) then return ready(best) end
            metadata.status = "Origin moved; retry"
        end
        return nil, metadata
    end

    function planner:_work()
        while not self.destroyed and self.request do
            local request = self.request
            local ok, goal, metadata = pcall(self._search, self, request)
            local publish = self:_current(request)
            if self.request == request then self.request, self.busy = nil, false end
            if publish then
                if not ok then
                    metadata, goal = {status = "Planner unavailable: " .. tostring(goal), kind = request.kind,
                        origin = request.origin, minDistance = request.minimum, maxDistance = request.maximum}, nil
                end
                local delivered, err = pcall(request.callback, goal, metadata)
                if not delivered and ctx.notify then ctx.notify("Destination callback: " .. tostring(err)) end
            end
        end
        self.workerRunning = false
    end

    function planner:Request(sense, options, callback)
        if self.destroyed or self.busy or type(callback) ~= "function" then return false end
        if not sense or not sense.character or not sense.root or not sense.humanoid or sense.humanoid.Health <= 0 then return false end
        if player.Character ~= sense.character then return false end
        local movement = ctx.getMovement and ctx.getMovement()
        if not movement or type(movement._rayParams) ~= "function" or type(movement._standHeight) ~= "function" then return false end
        options = options or {}
        local kind = options.kind == "escape" and "escape" or "roam"
        local minimum = math.clamp(tonumber(options.minDistance) or (kind == "escape" and 100 or 50), 10, 300)
        local maximum = math.clamp(tonumber(options.maxDistance) or (kind == "escape" and 150 or 100), minimum + 5, 400)
        local allowJump = settings.Jump ~= false and sense.humanoid:GetStateEnabled(Enum.HumanoidStateType.Jumping)
            and ((sense.humanoid.UseJumpPower and sense.humanoid.JumpPower > 0)
                or (not sense.humanoid.UseJumpPower and sense.humanoid.JumpHeight > 0))
        self.generation += 1
        local height = movement:_standHeight(sense.root, sense.humanoid)
        local request = {generation = self.generation, callback = callback, isCurrent = options.isCurrent,
            kind = kind, minimum = minimum, maximum = maximum, origin = sense.root.Position,
            heading = direction(options.heading or sense.root.AssemblyLinearVelocity, direction(sense.root.CFrame.LookVector)),
            urgent = kind == "escape" and options.urgent == true,
            allowKillerPass = kind == "escape" and options.allowKillerPass == true,
            character = sense.character, root = sense.root, humanoid = sense.humanoid, role = sense.role,
            movement = movement, params = movement:_rayParams(sense.character), height = height,
            bodyHeight = math.clamp(height + sense.root.Size.Y * 0.5 + 1, 4, 10),
            radius = math.clamp(math.max(sense.root.Size.X, sense.root.Size.Z) * 0.5 + 0.4, 1.5, 3),
            maxDrop = math.clamp(tonumber(settings.MaxDropHeight) or 40, 3, 80),
            maxJumpRise = allowJump and math.max(2, (sense.humanoid.UseJumpPower
                and sense.humanoid.JumpPower ^ 2 / (2 * math.max(1, world.Gravity or 196.2))
                or sense.humanoid.JumpHeight) + 0.75) or 2,
            allowJump = allowJump, jumpSetting = settings.Jump ~= false, avoidGoals = table.clone(options.avoidGoals or {}),
            killer = sense.killerRoot, hazards = sense.hazards or {}, started = os.clock()}
        self.request, self.busy = request, true
        if not self.workerRunning then
            self.workerRunning = true
            task.spawn(function() self:_work() end)
        end
        return true
    end
    return planner
end

local function createAssistController(ctx)
    local helper = {}
    local settings = ctx.settings or {}
    local active, restUntil, destroyed = nil, 0, false
    local UP = Vector3.yAxis
    local function flat(v) return Vector3.new(v.X, 0, v.Z) end
    local function unit(v) return v.Magnitude > 0.01 and v.Unit or Vector3.new(1, 0, 0) end
    local function alive(model)
        local h = model and model.Parent and model:FindFirstChildOfClass("Humanoid")
        return h and h.Health > 0 and (model:FindFirstChild("HumanoidRootPart") or model.PrimaryPart)
    end
    local function restTime() return math.clamp(tonumber(settings.AssistRest) or 10, 8, 15) end
    local function finish(now)
        if active then restUntil = math.max(restUntil, now + restTime()) end
        active = nil
    end
    local function serial(ability) return ability.actionSerial or ability.castSerial or 0 end
    local function spacing(s, intent, point)
        local nearest, seen = math.huge, {}
        for _, killer in ipairs(s.killers or {}) do
            local root = alive(killer)
            if root then nearest, seen[root] = math.min(nearest, flat(point - root.Position).Magnitude), true end
        end
        local function include(root)
            if root and root.Parent and not seen[root] then nearest = math.min(nearest, flat(point - root.Position).Magnitude) end
        end
        include(intent.killerRoot)
        include(s.killerRoot)
        return nearest
    end
    local function usefulCover(s, intent, ability)
        local allyRoot = alive(intent.allyModel)
        local killerModel = intent.killerModel or (intent.killerRoot and intent.killerRoot.Parent)
        local killerRoot = alive(killerModel)
        if not allyRoot or not killerRoot or not killerRoot.Parent then return false end
        if flat(allyRoot.Position - s.root.Position).Magnitude > 85 then return false end
        local delta = flat(allyRoot.Position - killerRoot.Position)
        if delta.Magnitude > 55 then return false end
        local h = intent.allyModel:FindFirstChildOfClass("Humanoid")
        local injured = (h.MaxHealth or 100) - h.Health >= 12
        local toward = unit(delta)
        local facing = flat(killerRoot.CFrame.LookVector):Dot(toward) > 0.15
        local closing = flat(killerRoot.AssemblyLinearVelocity):Dot(toward) > 2
        local visible = not ability.LOS or ability:LOS(killerRoot, allyRoot)
        local pressured = visible and delta.Magnitude < 38 and (facing or closing or delta.Magnitude < 14)
        return injured or pressured
    end

    local function goalFor(s, intent, passive)
        local movement = ctx.getMovement and ctx.getMovement()
        if not movement then return nil end
        local params = movement:_rayParams(s.character)
        local height = movement:_standHeight(s.root, s.humanoid)
        local target = not passive and intent.kind == "counterattack" and intent.killerRoot or intent.allyRoot
        if not target or not target.Parent then return nil end
        local desired = passive and 30 or (intent.preferredDistance or 30)
        local minimum = passive and 20 or (intent.minDistance or 20)
        local range = passive and 32 or intent.range
        if type(range) ~= "number" or range < 1 then return nil end
        local anchor = target.Position
        local away = unit(flat(s.root.Position - anchor))
        if (passive or intent.kind == "support") and intent.killerRoot then away = unit(flat(anchor - intent.killerRoot.Position)) end
        local best, scoreBest
        local function consider(point, current)
            if not current then
                local hit = workspace:Raycast(point + UP * 8, -UP * 24, params)
                if not movement:_safeSurface(hit) then return end
                point = hit.Position + UP * height
                local feet = point - UP * height + UP * 0.3
                if workspace:Raycast(feet, UP * (height + s.root.Size.Y * 0.5 + 0.5), params) then return end
            end
            local distance = (point - anchor).Magnitude
            if distance > range - (passive and 0 or 0.5) then return end
            local kd = spacing(s, intent, point)
            if kd < minimum or (passive and kd > 42) then return end
            local sight = movement:_clearLine(point, anchor, params)
            if not passive and not sight then return end
            local travel = flat(point - s.root.Position).Magnitude
            local corridor = movement:_clearLine(s.root.Position, point, params)
            local score = -travel * 0.8 - (corridor and 0 or 35)
            if passive then
                score -= math.abs(kd - desired) * 2 + math.abs(distance - 16) * 0.35
                if not sight then score -= 8 end
            elseif intent.kind == "support" then score += math.min(kd, desired) * 1.5
            else
                score -= math.abs(distance - desired) * 2
                score -= math.max(0, unit(flat(point - anchor)):Dot(flat(target.CFrame.LookVector))) * 9
            end
            if current then score += 8 end
            if active and active.goal then score -= math.min(flat(point - active.goal).Magnitude, 25) * 0.3 end
            if not scoreBest or score > scoreBest then best, scoreBest = point, score end
        end
        if s.humanoid.FloorMaterial ~= Enum.Material.Air then consider(s.root.Position, true) end
        local radii = passive and {12, 18, 24, 30}
            or {intent.kind == "support" and math.min(range * 0.65, 24) or desired}
        for _, radius in ipairs(radii) do
            for _, degrees in ipairs({0, 35, -35, 70, -70, 110, -110, 180}) do
                local angle = math.rad(degrees)
                local heading = Vector3.new(away.X * math.cos(angle) - away.Z * math.sin(angle), 0,
                    away.X * math.sin(angle) + away.Z * math.cos(angle))
                consider(anchor + heading * radius)
            end
        end
        return best
    end

    local function enterCover(s, ability)
        if not active or not usefulCover(s, active.intent, ability) then return false end
        local now = s.now or os.clock()
        local deadline = active.guardUntil or now + math.clamp(tonumber(settings.AssistGuardTime) or 18, 6, 25)
        if now >= deadline then return false end
        local goal = goalFor(s, active.intent, true)
        if not goal then return false end
        active.phase, active.passive, active.kind = "escort", true, "escort"
        active.guardUntil, active.expires, active.goal = deadline, deadline, goal
        active.nextGoal, active.nextReady, active.coverBegan = now + 0.7, now + 0.7, now
        active.castSerial = serial(ability)
        active.label, active.arrival = "COVER / " .. active.intent.allyModel.Name, 3
        restUntil = math.max(restUntil, now + restTime())
        return true
    end

    function helper:Update(s, ability)
        local now = s.now or os.clock()
        if destroyed then return nil end
        local h, root, character = s.humanoid, s.root, s.character
        local allowed = settings.AssistAllies ~= false and settings.Abilities ~= false
            and s.role == "Survivor" and h and root and character and character.Parent
            and ability and ability.GetAssistIntent
        if not allowed then finish(now); return nil end
        if active and active.character ~= character then finish(now); return nil end
        local danger = h.Health / math.max(h.MaxHealth or 100, 1) < (settings.AssistMinHealth or 0.6)
            or type(s.stamina) ~= "number" or s.stamina < (settings.Reserve or 25) + (settings.AssistMinStaminaMargin or 15)
            or s.damaged or s.incomingAttack or s.underAttack or s.selfCornered
            or character:GetAttribute("Ragdolling") or character:GetAttribute("Stunned")
        if danger then
            finish(now)
            if s.damaged then restUntil = math.max(restUntil, now + restTime()) end
            return nil
        end
        if active and not alive(active.intent.allyModel) then finish(now); return nil end

        local temporarilyLocked = h.FloorMaterial == Enum.Material.Air or s.movementLocked or root.Anchored
        if not active and temporarilyLocked then return nil end

        if active and active.phase == "approach" then
            local used = serial(ability) ~= active.castSerial
            local intent = not used and ability:GetAssistIntent(s, active.intent) or nil
            if used or now >= active.expires or not intent then
                if not enterCover(s, ability) then finish(now); return nil end
            else active.intent = intent end
        end
        if active and active.phase == "escort" then
            if now >= active.guardUntil or not usefulCover(s, active.intent, ability) then finish(now); return nil end

            if now - active.coverBegan > 2.5 and spacing(s, active.intent, root.Position) < 12 then finish(now); return nil end
            if not temporarilyLocked and now >= restUntil and now >= active.nextReady then
                active.nextReady = now + 0.7
                local ready = ability:GetAssistIntent(s, active.intent)
                if ready and ready.allyModel == active.intent.allyModel then
                    local goal = goalFor(s, ready, false)
                    if goal then
                        active.phase, active.passive, active.kind = "approach", false, ready.kind
                        active.intent, active.goal = ready, goal
                        active.castSerial, active.nextGoal = serial(ability), now + 0.7
                        active.expires = math.min(active.guardUntil, now + math.clamp(settings.AssistWindow or 5, 1, 8))
                        active.label, active.arrival = ready.ability .. " / " .. ready.allyModel.Name,
                            ready.kind == "counterattack" and 1 or 2
                    end
                end
            end
            if active.phase == "escort" then
                if temporarilyLocked or now < active.nextGoal then return active end
                local goal = goalFor(s, active.intent, true)
                if not goal then finish(now); return nil end
                active.goal, active.nextGoal = goal, now + 0.7
                return active
            end
        end
        if active then
            if temporarilyLocked or now < active.nextGoal then return active end
        elseif now < restUntil then return nil end
        local intent = active and active.intent or ability:GetAssistIntent(s)
        if not intent or not alive(intent.allyModel)
            or (s.killerDistance or math.huge) < (intent.minDistance or 20) then finish(now); return nil end
        local goal = goalFor(s, intent, false)
        if not goal then finish(now); return nil end
        if not active then
            active = {phase = "approach", passive = false, started = now,
                expires = now + math.clamp(settings.AssistWindow or 5, 1, 8),
                character = character, castSerial = serial(ability)}
        end
        active.goal, active.nextGoal, active.intent = goal, now + 0.7, intent
        active.kind, active.label = intent.kind, intent.ability .. " / " .. intent.allyModel.Name
        active.arrival = intent.kind == "counterattack" and 1 or 2
        return active
    end
    function helper:Reset() active, restUntil = nil, 0 end
    function helper:Destroy() self:Reset(); destroyed = true end
    return helper
end

local function createCombatNavigation(ctx)
    local combat = {animations = setmetatable({}, {__mode = "k"})}
    local settings = ctx.settings or {}
    local active, nextStep, lastSide, destroyed = nil, 0, 1, false
    local UP = Vector3.new(0, 1, 0)
    local function flat(v) return Vector3.new(v.X, 0, v.Z) end
    local function unit(v)
        local f = flat(v)
        return f.Magnitude > 0.001 and f.Unit or Vector3.new(1, 0, 0)
    end
    local function rootOf(model)
        return model and model.Parent and (model:FindFirstChild("HumanoidRootPart") or model.PrimaryPart)
    end
    local function alive(model)
        local h = model and model:FindFirstChildOfClass("Humanoid")
        return h and h.Health > 0
    end
    local function includes(text, list)
        for _, word in ipairs(list) do if text:find(word, 1, true) then return true end end
        return false
    end
    local ranged = {"aimgun", "gunfire", "shoot", "staffshot", "plasmabeam", "corruptnature", "corruptenergy",
        "entanglement", "massinfection", "nova", "bats", "uppercut", "fireball", "dismantle", "sow", "blossom", "spire"}
    local melee = {"slash", "stab", "punch", "axe", "hatchet", "dagger", "behead", "gashing", "carving", "claw", "bite", "grab", "tag", "attack"}
    local dash = {"voidrush", "demonicpursuit", "walkspeedoverride", "charge", "lunge"}
    local function number(config, key, fallback)
        return type(config[key]) == "number" and config[key] or fallback
    end
    local function describe(key, config)
        local n = key:lower():gsub("[^%w]", "")
        if n:match("idle$") or n:match("walk$") or n:match("run$")
            or includes(n, {"fail", "explode", "victim", "execution", "end", "hitreact", "blockbroken"}) then return nil end
        if n == "block" then return {kind = "block", range = 12, duration = number(config, "BlockDuration", 1) + 0.2, name = key} end
        local kind = includes(n, ranged) and "ranged" or includes(n, dash) and "dash" or includes(n, melee) and "melee"
        if not kind then return nil end
        local windup = number(config, key .. "WindupTime", number(config, key .. "Windup", 0.55))
        if n == "aimgun" or n == "gunfire" then windup = 0.95 end
        local range = kind == "ranged" and number(config, "ShootHitboxRange", 100) or kind == "dash" and 45 or 12
        return {kind = kind, range = range, duration = kind == "dash" and 2.5 or windup + 0.45, name = key}
    end
    function combat:_animationMap(actor)
        if self.animations[actor] then return self.animations[actor] end
        local map, config = {}, actor.Config or {}
        local function walk(t, prefix, depth)
            if depth > 3 then return end
            for name, value in pairs(t or {}) do
                if type(value) == "string" then
                    local id = value:match("%d%d%d+")
                    local info = describe(prefix .. tostring(name), config)
                    if id and info then map[id] = info end
                elseif type(value) == "table" then walk(value, prefix .. tostring(name), depth + 1) end
            end
        end
        walk(config.Animations, "", 0)
        self.animations[actor] = map
        return map
    end
    function combat:_actorThreat(s, ability, model)
        local root = rootOf(model)
        if not root or model == s.character or not alive(model) then return nil end
        local delta = flat(s.root.Position - root.Position)
        local distance = delta.Magnitude
        if distance > 120 then return nil end
        local actor = ability:GetActor(model)
        if not actor or not ability:LOS(root, s.root) then return nil end
        local facing = unit(root.CFrame.LookVector):Dot(unit(delta))
        local hum = model:FindFirstChildOfClass("Humanoid")
        local animator = hum and hum:FindFirstChildOfClass("Animator")
        local best
        if animator then
            local map = self:_animationMap(actor)
            for _, track in ipairs(animator:GetPlayingAnimationTracks()) do
                local id = track.Animation and track.Animation.AnimationId:match("%d+")
                local info = id and map[id]
                if info and track.IsPlaying and (track.WeightCurrent or 1) > 0.05
                    and (track.TimePosition or 0) <= info.duration and distance <= info.range then
                    if info.kind == "block" then
                        if s.role == "Killer" then s.enemyBlocking = s.targetModel == model or s.enemyBlocking end
                        if s.role == "Killer" and distance < 10 then
                            best = {kind = "block", root = root, position = root.Position, direction = unit(root.CFrame.LookVector),
                                model = model, range = 12, urgency = 1, name = "Waiting out block", token = track}
                        end
                    elseif facing > (info.kind == "ranged" and 0.65 or 0.1) then
                        best = {kind = info.kind, root = root, position = root.Position, direction = unit(root.CFrame.LookVector),
                            model = model, range = info.range, urgency = info.kind == "ranged" and 5 or 4,
                            name = info.name, token = track}
                        break
                    end
                end
            end
        end
        
        for _, key in ipairs({"VoidRushState", "PursuitState", "DemonicPursuitState"}) do
            local state = model:GetAttribute(key)
            if (state == "Dashing" or state == "Charging" or state == "Rushing") and facing > 0.3 and distance < 65 then
                return {kind = "dash", root = root, position = root.Position, direction = unit(root.CFrame.LookVector),
                    model = model, range = 45, urgency = 5, name = key, token = model}
            end
        end
        if best then return best end

        if s.role == "Survivor" and distance < 13 and facing > 0.25
            and flat(root.AssemblyLinearVelocity):Dot(unit(delta)) > 2 then
            return {kind = "close", root = root, position = root.Position, direction = unit(root.CFrame.LookVector),
                model = model, range = 12, urgency = 2, name = "Close pursuit", token = model}
        end
        return nil
    end
    function combat:_projectileThreat(s)
        local best
        for id, projectile in pairs(self.projectiles and self.projectiles.Projectiles or {}) do
            local model = projectile.Model
            if projectile.Running and model and model.Parent then
                local position = model:GetPivot().Position
                local velocity = projectile.CurrentVelocity or projectile.InitialVelocity
                if typeof(velocity) == "Vector3" and (position - s.root.Position).Magnitude < 140 then
                    local relative = velocity - s.root.AssemblyLinearVelocity
                    local delta = s.root.Position - position
                    local speed2 = relative:Dot(relative)
                    local t = speed2 > 1 and delta:Dot(relative) / speed2 or -1
                    if t > 0 and t < 0.9 then
                        local miss = position + relative * t + UP * (0.5 * (projectile.Gravity or 0) * t * t) - s.root.Position
                        if flat(miss).Magnitude < 5.5 and math.abs(miss.Y) < 5 then
                            local urgency = 8 + (0.9 - t) * 4
                            if not best or urgency > best.urgency then
                                best = {kind = "projectile", position = position, direction = unit(velocity),
                                    range = 6, urgency = urgency, name = "Incoming projectile", token = id, impact = t}
                            end
                        end
                    end
                end
            end
        end
        return best
    end
    function combat:_goal(s, threat)
        local movement = ctx.getMovement and ctx.getMovement()
        if not movement then return nil end
        local params = movement:_rayParams(s.character)
        local height = movement:_standHeight(s.root, s.humanoid)
        local away = unit(s.root.Position - threat.position)
        local side = unit(threat.direction:Cross(UP))
        local travel = unit(movement.direction or s.root.CFrame.LookVector)
        local best, scoreBest
        for _, length in ipairs({10, 7, 4}) do
            for _, weights in ipairs({{1, 0.3}, {-1, 0.3}, {1, 0.8}, {-1, 0.8}, {0, 1}}) do
                local direction = unit(side * weights[1] + away * weights[2])
                local point = s.root.Position + direction * length
                local hit = workspace:Raycast(point + UP * 2, -UP * (height + 5), params)
                if movement:_safeSurface(hit) then
                    point = hit.Position + UP * height
                    if math.abs(point.Y - s.root.Position.Y) < 3 and movement:_clearLine(s.root.Position, point, params)
                        and (not movement.HazardPenalty or movement:HazardPenalty(s.root.Position, point, s.hazards) == 0) then
                        local delta = flat(point - threat.position)
                        local separation = delta.Magnitude
                        local offLine = (delta - threat.direction * delta:Dot(threat.direction)).Magnitude
                        local rangedThreat = threat.kind == "ranged" or threat.kind == "projectile" or threat.kind == "dash"
                        local score = (rangedThreat and offLine * 4 or separation * 2)
                            + direction:Dot(travel) * 5 + (weights[1] == lastSide and 0 or 2) + length * 0.15
                        if s.role == "Survivor" and not rangedThreat then score += math.abs(direction:Dot(side)) * 12 end
                        if threat.kind == "block" then score = -math.abs(separation - 13) * 4 + direction:Dot(away) * 3 end
                        if not scoreBest or score > scoreBest then best, scoreBest = point, score end
                    end
                end
            end
        end
        if best then lastSide = unit(best - s.root.Position):Dot(side) >= 0 and 1 or -1 end
        return best
    end
    function combat:Update(s, ability)
        if destroyed or settings.DodgeAttacks == false or not ability or not ability.GetActor
            or not s.root or not s.humanoid then active = nil; return nil end
        local now = s.now or os.clock()
        local best
        for _, model in ipairs(s.role == "Killer" and (s.survivors or {}) or (s.killers or {})) do
            local threat = self:_actorThreat(s, ability, model)
            if threat and (not best or threat.urgency > best.urgency) then best = threat end
        end
        local projectile = self:_projectileThreat(s)
        if projectile and (not best or projectile.urgency > best.urgency) then best = projectile end
        s.combatThreat = best
        if best and best.kind ~= "block" then s.incomingAttack = best.kind ~= "close"; s.underAttack = true end
        if s.movementLocked or s.root.Anchored or s.humanoid.FloorMaterial == Enum.Material.Air
            or s.character:GetAttribute("Ragdolling") then active = nil; return nil end
        if active and now < active.expires then

            if not best or best.token == active.token or best.urgency <= active.urgency then return active end
        end
        active = nil
        if not best or now < nextStep then return nil end
        local goal = self:_goal(s, best)
        if not goal then return nil end 
        local duration = best.kind == "projectile" and 0.55 or best.kind == "block" and 0.45 or 0.65
        active = {goal = goal, expires = now + duration, token = best.token, urgency = best.urgency,
            kind = best.kind, label = best.name, emergency = s.role ~= "Killer"}
        nextStep = now + duration + 0.12
        return active
    end
    function combat:Reset()
        active, nextStep, lastSide = nil, 0, 1
    end
    function combat:Destroy()
        self:Reset()
        destroyed = true
    end

    task.spawn(function()
        local ok, module = pcall(function()
            return require(game:GetService("ReplicatedStorage").Systems.Player.Game.ProjectileReplication)
        end)
        if ok and type(module) == "table" and not destroyed then combat.projectiles = module end
    end)
    return combat
end

local function createItems(ctx)
    local player = ctx.player or game:GetService("Players").LocalPlayer
    local rs = ctx.ReplicatedStorage or game:GetService("ReplicatedStorage")
    local world = game:GetService("Workspace")
    local collection = game:GetService("CollectionService")
    local settings = ctx.settings or {}
    local adapter = {Available = true, Status = "Ready"}
    local network, gearBinder
    local configs = {
        Medkit = {HealTime = 7, HealAmount = 80},
        BloxyCola = {DrinkTime = 4, SpeedDuration = 10},
    }
    local active, approach, heldPrompt, heldKey, holdBackend
    local focusedRoot
    local destroyed, nextScan = false, 0
    local cached = {}
    local retry = setmetatable({}, {__mode = "k"})
    local itemRetry = {Medkit = 0, BloxyCola = 0}
    local function now() return os.clock() end
    local function attr(object, name, fallback)
        local ok, value = pcall(function() return object:GetAttribute(name) end)
        if ok and value ~= nil then return value end
        return fallback
    end
    local function gears() return tonumber(attr(player, "Gears", 0)) or 0 end
    local function rootOf(model)
        if not model then return nil end
        if model:IsA("BasePart") then return model end
        local root = model:FindFirstChild("ItemRoot", true) or model:FindFirstChild("Root")
            or model:FindFirstChild("HumanoidRootPart") or model:IsA("Model") and model.PrimaryPart
        return root and root:IsA("BasePart") and root or nil
    end
    local function inventory(character)
        local result, count, names = {}, 0, {}
        local parents = {}
        local backpack = player:FindFirstChildOfClass("Backpack")
        if backpack then table.insert(parents, backpack) end
        if character then table.insert(parents, character) end
        for _, parent in ipairs(parents) do
            if parent then
                for _, tool in ipairs(parent:GetChildren()) do
                    if tool:IsA("Tool") then
                        count += 1
                        names[tool.Name] = true
                        if tool.Name == "Medkit" or tool.Name == "BloxyCola" then result[tool.Name] = tool end
                    end
                end
            end
        end
        return result, count, names
    end
    local function allowed(sense)
        if type(ctx.isEnabled) == "function" then
            local ok, enabled = pcall(ctx.isEnabled)
            if not ok or enabled ~= true then return false end
        end
        return not destroyed and settings.Items ~= false and sense and sense.role == "Survivor"
            and sense.character == player.Character and sense.root and sense.humanoid
            and sense.humanoid.Health > 0
    end
    local function emergency(sense, usingKind)
        if not allowed(sense) or sense.damaged or sense.underAttack or sense.incomingAttack
            or sense.movementLocked or sense.root.Anchored then return true end
        if attr(sense.character, "NoItems", false) or attr(sense.character, "UsingItemsDisabled", false) then return true end
        local minimum = usingKind == "Medkit" and 35 or 24
        if (tonumber(sense.killerDistance) or math.huge) < minimum then return true end
        return usingKind == "Medkit" and sense.fleeing == true
    end
    local function los(sense, target)
        local delta = target.Position - sense.root.Position
        local params = RaycastParams.new()
        params.FilterType, params.RespectCanCollide = Enum.RaycastFilterType.Exclude, true
        params.FilterDescendantsInstances = {sense.character, target.Parent}
        local actors = world:FindFirstChild("Players")
        if actors then table.insert(params.FilterDescendantsInstances, actors) end
        return world:Raycast(sense.root.Position, delta, params) == nil
    end
    local function releasePrompt()
        if holdBackend == "prompt" and heldPrompt then pcall(function() heldPrompt:InputHoldEnd() end) end
        if holdBackend == "key" and heldKey and ctx.input then pcall(ctx.input.SetKey, ctx.input, heldKey, false) end
        heldPrompt, heldKey, holdBackend = nil, nil, nil
    end
    local function releaseFocus()
        if focusedRoot and ctx.releasePickupFocus then ctx.releasePickupFocus(focusedRoot) end
        focusedRoot = nil
    end
    local function focus(root)
        if focusedRoot ~= root then releaseFocus(); focusedRoot = root end
        if ctx.focusPickup then ctx.focusPickup(root) end
    end
    local function unequip(tool, character)
        if tool and tool.Parent == character then
            if network and type(network.FireServerConnection) == "function" then
                pcall(network.FireServerConnection, network, "UpdateItemParent", "REMOTE_EVENT", tool)
            else
                local humanoid = character and character:FindFirstChildOfClass("Humanoid")
                if humanoid then pcall(humanoid.UnequipTools, humanoid) end
            end
        end
    end
    function adapter:Cancel(reason)
        releasePrompt()
        releaseFocus()
        local previous = active
        active, approach = nil, nil
        if previous and previous.kind == "use" then unequip(previous.target, previous.character) end
        if reason then self.Status = reason end
    end
    function adapter:IsBusy() return not destroyed and active ~= nil end
    function adapter:GetStatus() return self.Status end
    function adapter:Skip(intent, seconds)
        if intent and intent.target then retry[intent.target] = now() + (tonumber(seconds) or 12) end
        if active and intent and active.target == intent.target then self:Cancel("Trying another pickup")
        elseif approach and intent and approach.intent.target == intent.target then approach = nil; releaseFocus() end
    end
    local function refresh()
        if now() < nextScan then return end
        nextScan = now() + 1.25
        cached = {}
        local seen = {}
        local function add(object, kind)
            if seen[object] or not object.Parent or not object:IsDescendantOf(world) then return end
            local root = rootOf(object)
            local prompt = object:FindFirstChildWhichIsA("ProximityPrompt", true)
            if root and prompt and prompt.Enabled and prompt.MaxActivationDistance > 0 then
                seen[object] = true
                table.insert(cached, {target = object, itemKind = kind, root = root, prompt = prompt})
            end
        end
        for _, object in ipairs(collection:GetTagged("ItemEntity")) do
            if object.Name == "Medkit" or object.Name == "BloxyCola" then add(object, object.Name) end
        end
        if gearBinder and type(gearBinder.GetAll) == "function" then
            for spawner in pairs(gearBinder:GetAll()) do
                if spawner.Parent and spawner:IsDescendantOf(world) then
                    for _, child in ipairs(spawner:GetChildren()) do if child.Name == "Gear" then add(child, "Gear") end end
                end
            end
        end

        if not gearBinder then
            local map = world:FindFirstChild("Map")
            map = map and map:FindFirstChild("Ingame")
            local queue = map and {{map, 0}} or {}
            local index = 1
            while index <= #queue and index <= 1200 do
                local object, depth = queue[index][1], queue[index][2]
                index += 1
                if object.Name == "Gear" and object:IsA("Model") then add(object, "Gear")
                elseif depth < 3 then
                    for _, child in ipairs(object:GetChildren()) do
                        if child:IsA("Folder") or child:IsA("Model") then table.insert(queue, {child, depth + 1}) end
                    end
                end
            end
        end
    end
    function adapter:GetIntent(sense, options)
        options = options or {}
        if not allowed(sense) then self:Cancel("Items inactive"); return nil end
        if active then
            if active.character ~= sense.character then self:Cancel("Character changed"); return nil end
            local damaged = sense.humanoid.Health < active.lastHealth - 0.05
            local overheal = tonumber(attr(sense.humanoid, "Overheal", 0)) or 0
            local lostOverheal = active.itemKind == "Medkit" and overheal + 5 < active.lastOverheal
            if emergency(sense, active.itemKind) or damaged or lostOverheal then
                if active.kind == "use" then itemRetry[active.itemKind] = now() + 8 end
                self:Cancel("Item use cancelled by danger or damage")
                return nil
            end
            active.lastHealth, active.lastOverheal = sense.humanoid.Health, overheal
            return active
        end
        if emergency(sense) then approach = nil; releaseFocus(); return nil end
        local owned, count, names = inventory(sense.character)
        local actorName = sense.actor and sense.actor.ActorName or sense.character.Name
        local ratio = sense.humanoid.Health / math.max(1, sense.humanoid.MaxHealth)
        local medkit = owned.Medkit
        local minHealHp = tonumber(settings.MinHealHP) or 0.45
        if settings.NoWaste == false then minHealHp = 0.8 end
        if medkit and actorName ~= "Veeronica" and not sense.fleeing and ratio <= minHealHp
            and (tonumber(sense.killerDistance) or math.huge) >= 65 and now() >= itemRetry.Medkit then
            if not (Bot.Imba and type(Bot.Imba.ShouldUseHeal) == "function") or select(1, Bot.Imba:ShouldUseHeal({hp=ratio,danger=sense.underAttack or sense.incomingAttack or sense.damaged,sense=sense})) ~= false then
                approach = nil
                releaseFocus()
                return {kind = "use", itemKind = "Medkit", target = medkit, holdMovement = true,
                    windup = tonumber(configs.Medkit.HealTime) or 7, status = "Using medkit"}
            end
        end
        local cola = owned.BloxyCola
        local killerDistance = tonumber(sense.killerDistance) or math.huge
        local colaNeed = sense.fleeing == true and killerDistance >= 18 and killerDistance <= 70 and (sense.underAttack or sense.incomingAttack or sense.damaged or killerDistance < 45)
        if settings.NoWaste == false then colaNeed = (sense.fleeing or options.wantSpeed == true) and killerDistance >= 45 and killerDistance <= 100 end
        if cola and colaNeed and now() >= itemRetry.BloxyCola then
            local allow = true
            if Bot.Imba and type(Bot.Imba.ShouldUseItem) == "function" then
                local okA, why = Bot.Imba:ShouldUseItem("BloxyCola", {hp=ratio,danger=sense.underAttack or sense.incomingAttack or sense.damaged,sense=sense})
                allow = okA ~= false
            end
            if allow then
                approach = nil
                releaseFocus()
                return {kind = "use", itemKind = "BloxyCola", target = cola, holdMovement = false,
                    windup = tonumber(configs.BloxyCola.DrinkTime) or 4, status = "Drinking Bloxy Cola"}
            end
        end
        refresh()
        local needGear = options.needGear == true and gears() < 1
        if approach then
            local intent = approach.intent
            local target, kind = intent.target, intent.itemKind
            local needed = (kind == "Gear" and needGear) or (kind ~= "Gear" and count < 2 and not names[kind])
            if not target.Parent or not target:IsDescendantOf(world) or not intent.prompt.Enabled
                or intent.prompt.MaxActivationDistance <= 0 or not needed then approach = nil; releaseFocus()
            else
                if (sense.root.Position - approach.lastPosition).Magnitude >= 3 then
                    approach.lastPosition, approach.lastProgress = sense.root.Position, now()
                end
                if now() - approach.started > 20 or now() - approach.lastProgress > 4 then
                    self:Skip(intent, 12)
                else return intent end
            end
        end
        local best, bestScore
        for _, candidate in ipairs(cached) do
            local object, kind = candidate.target, candidate.itemKind
            if object.Parent and candidate.prompt.Enabled and (retry[object] or 0) <= now()
                and ((kind == "Gear" and needGear) or (kind ~= "Gear" and count < 2 and not names[kind]
                    and (kind ~= "Medkit" or actorName ~= "Veeronica"))) then
                local distance = (candidate.root.Position - sense.root.Position).Magnitude
                if distance <= (tonumber(settings.ItemSearchDistance) or 180) then
                    local priority = kind == "Gear" and 90 or (kind == "Medkit" and (1 - ratio) * 70 or 12)
                    local score = priority - distance * 0.45
                    if not bestScore or score > bestScore then best, bestScore = candidate, score end
                end
            end
        end
        if best then
            local intent = {kind = "pickup", itemKind = best.itemKind, target = best.target, prompt = best.prompt,
                goal = best.root.Position, holdMovement = false, status = "Collecting " .. best.itemKind}
            approach = {intent = intent, started = now(), lastProgress = now(), lastPosition = sense.root.Position}
            return intent
        end
        releaseFocus()
        return nil
    end
    function adapter:Update(sense, intent)
        if not allowed(sense) then self:Cancel("Items inactive"); return false, self.Status end
        intent = active or intent
        if not intent then return false, self.Status end
        if active and active.character ~= sense.character then self:Cancel("Character changed"); return false, self.Status end
        if emergency(sense, intent.itemKind) then self:Cancel("Item interrupted by danger"); return false, self.Status end
        if active and (sense.humanoid.Health < active.lastHealth - 0.05
            or (active.itemKind == "Medkit" and (tonumber(attr(sense.humanoid, "Overheal", 0)) or 0) + 5 < active.lastOverheal)) then
            itemRetry[active.itemKind] = now() + 8
            self:Cancel("Item cancelled by damage")
            return false, self.Status
        end
        if active then active.lastHealth = sense.humanoid.Health end
        if intent.kind == "pickup" then
            local prompt, object = intent.prompt, intent.target
            local _, _, names = inventory(sense.character)
            if active and (not object.Parent or not object:IsDescendantOf(world) or not prompt.Enabled
                or (intent.itemKind == "Gear" and gears() > active.gearsBefore)
                or (intent.itemKind ~= "Gear" and names[intent.itemKind])) then
                releasePrompt(); releaseFocus()
                retry[object] = now() + 10
                active, approach = nil, nil
                self.Status, nextScan = "Pickup finished", 0
                return false, self.Status, true
            end
            if not object.Parent or not object:IsDescendantOf(world) or not prompt.Parent
                or not prompt.Enabled or prompt.MaxActivationDistance <= 0 then
                self:Cancel("Pickup unavailable"); return false, self.Status, true
            end
            local targetRoot = rootOf(object)
            if not targetRoot then self:Cancel("Pickup disappeared"); return false, self.Status, true end
            focus(targetRoot)
            intent.goal = targetRoot.Position
            local distance = (targetRoot.Position - sense.root.Position).Magnitude
            if active and (distance > prompt.MaxActivationDistance
                or holdBackend and ((prompt.RequiresLineOfSight and not los(sense, targetRoot))
                    or ctx.pickupVisible and not ctx.pickupVisible(targetRoot))) then
                retry[object] = now() + 4
                self:Cancel("Pickup left reach or view; trying another item")
                return false, self.Status, true
            end
            if not active then
                if distance > math.max(0, prompt.MaxActivationDistance - 1.25) then return false, intent.status end
                if prompt.RequiresLineOfSight and not los(sense, targetRoot) then return false, "Approaching pickup line of sight" end
                if ctx.pickupVisible and not ctx.pickupVisible(targetRoot) then return false, "Facing pickup" end
                active = intent
                approach = nil
                active.character, active.started, active.gearsBefore = sense.character, now(), gears()
                active.lastHealth, active.lastOverheal = sense.humanoid.Health, tonumber(attr(sense.humanoid, "Overheal", 0)) or 0
                active.holdMovement = true
                local ok = pcall(function() prompt:InputHoldBegin() end)
                if ok then heldPrompt, holdBackend = prompt, "prompt"
                elseif ctx.input and type(ctx.input.SetKey) == "function" then
                    local key = prompt.KeyboardKeyCode or Enum.KeyCode.F
                    local accepted, value = pcall(ctx.input.SetKey, ctx.input, key, true)
                    if not accepted or value ~= true then
                        retry[object] = now() + 12
                        active = nil
                        releaseFocus()
                        return false, "Pickup input unavailable", true
                    end
                    heldKey, holdBackend = key, "key"
                else
                    retry[object] = now() + 12
                    active = nil
                    releaseFocus()
                    return false, "Pickup input unavailable", true
                end
            end
            if now() - active.started >= math.max(0.12, prompt.HoldDuration + 0.06) then releasePrompt() end
            if now() - active.started > math.max(3, prompt.HoldDuration + 2) then
                retry[object] = now() + 12
                self:Cancel("Pickup timed out; trying another item")
                return false, self.Status, true
            end
            self.Status = "Picking up " .. intent.itemKind
            return true, self.Status
        end
        local tool = intent.target
        if not active then
            if not tool or not tool.Parent or tool.Enabled == false then return false, "Item unavailable" end
            active = intent
            approach = nil
            active.character, active.requested, active.stage = sense.character, now(), "equipping"
            active.lastHealth, active.lastOverheal = sense.humanoid.Health, tonumber(attr(sense.humanoid, "Overheal", 0)) or 0
            if tool.Parent ~= sense.character then
                local ok = false
                if network and type(network.FireServerConnection) == "function" then
                    ok = pcall(network.FireServerConnection, network, "UpdateItemParent", "REMOTE_EVENT", tool)
                elseif sense.humanoid.EquipTool then ok = pcall(sense.humanoid.EquipTool, sense.humanoid, tool) end
                if not ok then
                    itemRetry[intent.itemKind] = now() + 5
                    active = nil
                    return false, "Item equip unavailable"
                end
            end
        end
        if not tool.Parent then
            active = nil; self.Status = intent.itemKind .. " consumed"; nextScan = 0
            return false, self.Status
        end
        if active.stage == "equipping" then
            if tool.Parent == sense.character then
                local ok, failure = pcall(function() tool:Activate() end)
                if not ok then
                    itemRetry[intent.itemKind] = now() + 5
                    self:Cancel("Activation unavailable: " .. tostring(failure))
                    return false, self.Status
                end
                active.stage, active.started = "using", now()
                active.finish = now() + intent.windup
                itemRetry[intent.itemKind] = active.finish + 4
            elseif now() - active.requested > 2.5 then
                itemRetry[intent.itemKind] = now() + 5
                self:Cancel("Item equip timed out"); return false, self.Status
            end
        elseif now() > active.finish + 1.5 then
            self:Cancel("Item windup ended; waiting for server consumption")
            return false, self.Status
        end
        self.Status = intent.status
        return true, self.Status
    end
    function adapter:Destroy() self:Cancel(); destroyed = true; self.Available = false end
    task.spawn(function()
        local ok, value = pcall(function() return require(rs.Modules.Network.Network) end)
        if ok then network = value end
        local loaded, binder = pcall(function() return require(rs.Systems.Player.Game.Spawners.GearClientBinder) end)
        if loaded then gearBinder = binder end
        for _, kind in ipairs({"Medkit", "BloxyCola"}) do
            local success, config = pcall(function() return require(rs.Assets.Items[kind].Config) end)
            if success and type(config) == "table" then configs[kind] = config end
        end
    end)
    return adapter
end

local function createWorldTactics(ctx)
    local adapter = {}
    local world = ctx.workspace or workspace
    local settings = ctx.settings or {}
    local collection = ctx.collectionService
    if not collection then pcall(function() collection = game:GetService("CollectionService") end) end
    local objects, scanAt, active, destroyed = {}, 0, nil, false
    local retry = setmetatable({}, {__mode = "k"})
    local episodeCharacter, episodeRole
    local UP = Vector3.new(0, 1, 0)
    local function flat(v) return Vector3.new(v.X, 0, v.Z) end
    local function unit(v, fallback)
        local f = flat(v)
        return f.Magnitude > 0.001 and f.Unit or fallback or Vector3.new(1, 0, 0)
    end
    local function attr(object, key, fallback)
        local result = object and object.GetAttribute and object:GetAttribute(key)
        return result == nil and fallback or result
    end
    local function rootOf(object)
        if not object or not object.Parent then return nil end
        if object:IsA("BasePart") then return object end
        return object.PrimaryPart or object:FindFirstChild("HumanoidRootPart") or object:FindFirstChild("Root")
            or object:FindFirstChild("RootPart") or object:FindFirstChildWhichIsA("BasePart", true)
    end
    local function humanoidOf(object)
        return object and object.FindFirstChildOfClass and object:FindFirstChildOfClass("Humanoid")
    end
    local function intact(object)
        if not object or not object.Parent or attr(object, "Destroyed") or attr(object, "Consumed") then return false end
        local hum = humanoidOf(object)
        return not hum or hum.Health > 0
    end
    local function number(value, fallback) return type(value) == "number" and value or fallback end
    local function indexed(value, level, fallback)
        return type(value) == "table" and number(value[level], number(value[1], fallback)) or number(value, fallback)
    end
    local function actorFor(ability, model)
        return ability and ability.GetActor and ability:GetActor(model)
    end
    local function pulseTrack(actor, model)
        local direct = actor.Animations and actor.Animations.Pulse
        if direct and direct.IsPlaying then return direct end
        local config = actor.Config or {}
        local id = config.Animations and config.Animations.Pulse
        id = type(id) == "string" and id:match("%d+") or nil
        local hum = humanoidOf(model)
        local animator = id and hum and hum:FindFirstChildOfClass("Animator")
        if animator then
            for _, track in ipairs(animator:GetPlayingAnimationTracks()) do
                if track.IsPlaying and track.Animation and track.Animation.AnimationId:match("%d+") == id then return track end
            end
        end
        return nil
    end
    local function visible(s, root)
        local params = RaycastParams.new()
        params.FilterType, params.RespectCanCollide = Enum.RaycastFilterType.Exclude, true
        params.FilterDescendantsInstances = {s.character, root.Parent, world:FindFirstChild("Players")}
        return world:Raycast(s.root.Position, root.Position - s.root.Position, params) == nil
    end
    local function ground(s, point)
        local movement = ctx.getMovement and ctx.getMovement()
        if not movement then return nil end
        local params = movement:_rayParams(s.character)
        local hit = world:Raycast(point + UP * 7, -UP * 18, params)
        if not movement:_safeSurface(hit) then return nil end
        local goal = hit.Position + UP * movement:_standHeight(s.root, s.humanoid)
        if math.abs(goal.Y - point.Y) > 9 then return nil end
        return goal
    end
    local function scan(s)
        local found, seen = {}, {}
        local function add(object)
            if object and object.Parent and not seen[object] and (object:IsA("Model") or object:IsA("BasePart")) then
                seen[object] = true; table.insert(found, object)
            end
        end
        local function children(folder, depth)
            if not folder or depth < 0 then return end
            for _, object in ipairs(folder:GetChildren()) do
                add(object)

                if object:IsA("Folder") then children(object, depth - 1) end
            end
        end
        local map = world:FindFirstChild("Map")
        children(map and map:FindFirstChild("Ingame"), 2)
        local playerFolder = world:FindFirstChild("Players")
        if playerFolder then
            for _, folder in ipairs(playerFolder:GetChildren()) do
                if folder.Name ~= "Survivors" and folder.Name ~= "Killers" and folder.Name ~= "Spectating" then children(folder, 1) end
            end
        end
        if collection and collection.GetTagged then
            for _, object in ipairs(collection:GetTagged("SurvivorConstruct")) do add(object) end
        end
        objects, scanAt = found, s.now + 0.6
    end
    local function profiles(s, ability)
        local p = {names = {}, minionNames = {}, pulse = {}, actors = {}}
        local function register(template, kind, data)
            if template and template.Name then p.names[template.Name] = {kind = kind, data = data} end
        end
        local function minion(template, kind, radius, config)
            if not template then return end
            local data = {kind = kind, radius = radius, config = config}
            if template:IsA("Folder") then
                for _, child in ipairs(template:GetChildren()) do if child:IsA("Model") then p.minionNames[child.Name] = data end end
            else p.minionNames[template.Name] = data end
        end
        for _, list in ipairs({s.killers or {}, s.survivors or {}}) do
            for _, model in ipairs(list) do
                p.actors[model] = true
                local actor = actorFor(ability, model)
                if actor then
                    local name, config = actor.ActorName, actor.Config or {}
                    local instances = config.Instances or {}
                    if name == "Azure" then
                        register(instances.GroundBulbModel, "azureBulb", config.ConstructConfigs and config.ConstructConfigs.GroundBulb)
                        register(instances.VineModel, "azureVine", config.ConstructConfigs and config.ConstructConfigs.Vine)
                    elseif name == "JohnDoe" or name == "!JohnDoe_MARCH" then register(instances.Shadow, "footprint", config)
                    elseif name == "c00lkidd" or name == "Irisc00lkiddOverhaul" then
                        minion(instances.PizzaDeliveryRig or config.PizzaDeliveryRig, "deliveryMinion", number(config.PizzaDeliveryGuyAttackRadius, 6) + 5, config)
                    elseif name == "1x1x1x1" then
                        minion(instances.ZombieTemplate, "zombie", number(config.ZombieAttackRange, 5) + 5, config)
                    elseif name == "Builderman" then p.builder = config
                    elseif name == "Taph" then p.taph = config
                    elseif name == "Elliot" then register(instances.CustomPizza, "pizza", config)
                    elseif name == "Helperbot" then
                        local pulse = pulseTrack(actor, model)
                        if pulse and pulse.IsPlaying then
                            local cfg = config.SonicPulse or {}
                            local level = actor.State and actor.State.ChargeLevels and actor.State.ChargeLevels.Pulse or 1
                            local radius = indexed(cfg.Radius, level, 30)
                            local untilEmit = number(cfg.Windup, 2) + 0.6 - number(pulse.TimePosition, 0)
                            if untilEmit > 0 then table.insert(p.pulse, {model = model, root = rootOf(model), kind = "pulse", radius = radius,
                                duration = untilEmit, config = cfg}) end
                        end
                    end
                end
            end
        end
        return p
    end
    local function classify(object, p)
        local name = object.Name
        if p.actors[object] or not intact(object) then return nil end
        if attr(object, "Fake") or attr(object, "Hallucination") or name:lower():find("fake", 1, true) then return nil end
        if name == "BuildermanSentry" then return "sentry" end
        if name == "BuildermanDispenser" then return "dispenser" end
        if name:find("TaphTripwire", 1, true) and humanoidOf(object) then return "tripwire" end
        if attr(object, "TripmineId") ~= nil then return "tripmine" end
        local match = p.names[name]
        if match then return match.kind, match.data end
        if name == "GroundBulbModel" then return "azureBulb" end
        if name == "VineModel" then return "azureVine" end
        if name == "Shadow" or name == "DigitalFootprint" then

            if object:IsA("BasePart") and object:FindFirstChild("Number") then return "footprint" end
        end
        local minion = p.minionNames[name]
        if humanoidOf(object) and attr(object, "Team") ~= "Survivors" and (minion or attr(object, "Team") == "Killers") then
            return minion and minion.kind or "killerMinion", minion
        end
        if name == "Pizza" and object:IsA("BasePart") and object.CollisionGroup == "Items"
            and not object:FindFirstChild("PizzaJoint") then return "pizza" end
        return nil
    end
    local function targetRoot(object, kind, s)
        local result = rootOf(object)
        if kind == "tripwire" then
            for _, key in ipairs({"Hook1", "Hook2"}) do
                local hook = object:FindFirstChild(key)
                if hook and hook:IsA("BasePart") and (not result or (hook.Position - s.root.Position).Magnitude < (result.Position - s.root.Position).Magnitude) then
                    result = hook
                end
            end
        end
        return result
    end
    local function hazardRisk(point, hazards)
        local score = 0
        for _, h in ipairs(hazards) do
            local d = flat(point - h.position).Magnitude
            if math.abs(point.Y - h.position.Y) < 9 and d < h.radius + 3 then
                score += (h.radius + 3 - d) * (h.walkOnly and 1 or 8)
            end
        end
        return score
    end
    local function escape(s, minion, hazards)
        if active and active.intent.kind == "hazardEscape" and s.now < active.untilTime
            and (active.intent.goal - s.root.Position).Magnitude > 3 then return active.intent end
        local movement = ctx.getMovement and ctx.getMovement()
        if not movement then return nil end
        local params = movement:_rayParams(s.character)
        local away = unit(s.root.Position - minion.position)
        local best, bestScore
        for _, radius in ipairs({28, 20, 12}) do
            for _, degrees in ipairs({0, 35, -35, 70, -70, 110, -110, 150, -150, 180}) do
                local a = math.rad(degrees)
                local direction = Vector3.new(away.X * math.cos(a) - away.Z * math.sin(a), 0, away.X * math.sin(a) + away.Z * math.cos(a))
                local goal = ground(s, s.root.Position + direction * radius)
                if goal and movement:_clearLine(s.root.Position, goal, params) then
                    local score = flat(goal - minion.position).Magnitude * 3 - hazardRisk(goal, hazards)
                    if s.killerRoot then score += math.min((goal - s.killerRoot.Position).Magnitude, 80) end
                    if not bestScore or score > bestScore then best, bestScore = goal, score end
                end
            end
        end
        if not best then return nil end
        local intent = {kind = "hazardEscape", goal = best, sprint = true, arrival = 2,
            targetModel = minion.model, targetRoot = minion.root, label = "AVOIDING MINION", priority = 85}
        active = {intent = intent, untilTime = s.now + 1.1}
        return intent
    end
    local function destination(s, entry)
        local root = entry.root
        if not root or not root.Parent then return nil end
        if entry.kind == "pizza" then return ground(s, root.Position) end
        local offset = (entry.kind == "dispenser" or entry.kind == "pulse")
            and math.max(3, entry.radius - 3) or 4.5
        return ground(s, root.Position + unit(s.root.Position - root.Position) * offset)
    end
    local function intentFor(s, entry, kind)
        local goal = destination(s, entry)
        if not goal then return nil end
        local distance = (entry.root.Position - s.root.Position).Magnitude
        local hold = kind == "heal" and entry.kind ~= "pizza" and distance <= entry.radius - 1 and visible(s, entry.root)
        return {kind = kind, goal = hold and s.root.Position or goal, targetRoot = entry.root, targetModel = entry.model,
            source = entry.kind, holdMovement = hold, sprint = distance > 20, arrival = entry.kind == "pizza" and 0.6 or 1.2,
            label = kind == "destroy" and "CLEARING " .. entry.kind:upper() or entry.kind == "pizza" and "COLLECTING PIZZA"
                or entry.kind == "pulse" and "SEEKING HEALING PULSE" or "HEALING AT DISPENSER",
            priority = kind == "destroy" and 40 or 35}
    end
    function adapter:Update(s, ability)
        local result = {hazards = {}, noSprint = false, quietAbilities = false}
        if destroyed or not s.root or not s.humanoid or s.humanoid.Health <= 0 then self:Reset(); return result end
        if episodeCharacter ~= s.character or episodeRole ~= s.role then
            self:Reset(); episodeCharacter, episodeRole = s.character, s.role
        end
        if s.now >= scanAt then scan(s) end
        local p = profiles(s, ability)
        local heals, destructibles, byModel, minion, minionDistance = {}, {}, {}, nil, math.huge
        for _, object in ipairs(objects) do
            local kind, data = classify(object, p)
            local root = kind and targetRoot(object, kind, s)
            if root then
                local distance = (root.Position - s.root.Position).Magnitude
                if distance < 180 then
                    local entry = {kind = kind, model = object, root = root, radius = 0, distance = distance}
                    byModel[object] = entry
                    if s.role == "Survivor" then
                        if kind == "azureBulb" or kind == "azureVine" or kind == "footprint" or kind:find("Minion") or kind == "deliveryMinion" or kind == "zombie" then
                            local isPlant = kind == "azureBulb" or kind == "azureVine"
                            local dynamic = kind:find("Minion") ~= nil or kind == "deliveryMinion" or kind == "zombie"
                            local radius = isPlant and number(data and data.Radius, kind == "azureBulb" and 30 or 20)
                                or dynamic and number(data and data.radius, 11)
                                or math.max(4, root.Size and math.max(root.Size.X, root.Size.Z) * 0.5 + 2 or 6)
                            local hazard = {kind = kind, model = object, root = root, position = root.Position, radius = radius,
                                avoid = true, walkOnly = isPlant, dynamic = dynamic, soft = false}
                            table.insert(result.hazards, hazard)
                            if isPlant and distance <= radius + 3 and (s.killerDistance or math.huge) > 24 then
                                result.noSprint, result.quietAbilities = true, true
                            end
                            if dynamic and distance < minionDistance and distance < 23 and visible(s, root) then minion, minionDistance = hazard, distance end
                        elseif kind == "dispenser" and attr(object, "Constructed") == true and not attr(object, "Disabled") and not attr(object, "Carrying") then
                            entry.radius = number(attr(object, "EffectRadiusSize"), number(p.builder and p.builder.DispenserHealingRadius, 16)) * 0.5
                            entry.healable = true
                            table.insert(heals, entry)
                        elseif kind == "pizza" then entry.radius, entry.healable = 1, true; table.insert(heals, entry) end
                    elseif s.role == "Killer" then
                        if kind == "tripmine" then
                            table.insert(result.hazards, {kind = kind, model = object, root = root, position = root.Position,
                                radius = number(p.taph and p.taph.SubspaceRange, 19) * 0.5 + 2, avoid = true, soft = true})
                        elseif kind == "sentry" or kind == "dispenser" or kind == "tripwire" then
                            if humanoidOf(object) and not attr(object, "Carrying") then entry.destructible = true; table.insert(destructibles, entry) end
                        end
                    end
                end
            end
        end
        local continuingHeal = active and active.intent.kind == "heal" and s.humanoid.Health < s.humanoid.MaxHealth - 1
        local canHeal = s.role == "Survivor" and (s.humanoid.Health <= s.humanoid.MaxHealth * 0.8 or continuingHeal)
            and not (s.actor and s.actor.ActorName == "Veeronica") and not attr(s.humanoid, "Clanker")
            and not s.incomingAttack and not s.underAttack and not s.damaged and not s.evading
            and (s.killerDistance or math.huge) > 45 and not minion
        if canHeal then
            for _, entry in ipairs(p.pulse) do
                if entry.root and entry.root.Parent and intact(entry.model) then
                    entry.distance = (entry.root.Position - s.root.Position).Magnitude
                    local enterTime = math.max(0, entry.distance - entry.radius + 3) / math.max(s.humanoid.WalkSpeed or 12, 6)
                    if entry.distance < entry.radius + 20 and enterTime < entry.duration and visible(s, entry.root) then
                        entry.healable = true
                        byModel[entry.model] = entry; table.insert(heals, entry)
                    end
                end
            end
        end
        if minion and not s.movementLocked then
            result.minionThreat = minion
            result.intent = escape(s, minion, result.hazards)
            return result
        end
        if active and active.intent.kind == "hazardEscape" then active = nil end
        if active then
            local entry = byModel[active.intent.targetModel]
            local kind = active.intent.kind
            local valid = entry and intact(entry.model) and (kind == "heal" and canHeal and entry.healable or kind == "destroy" and entry.destructible)
                and not s.movementLocked and not s.evading and not s.incomingAttack
            if kind == "destroy" and (s.targetDistance or math.huge) < 8 then valid = false end
            if valid then
                local progress = (s.root.Position - active.lastPosition).Magnitude >= 3
                local health = kind == "heal" and s.humanoid.Health or humanoidOf(entry.model).Health
                if progress or (kind == "heal" and health > active.lastHealth + 0.1) or (kind == "destroy" and health < active.lastHealth - 0.1) then
                    active.lastProgress, active.lastPosition, active.lastHealth = s.now, s.root.Position, health
                end
                if s.now - active.lastProgress > (kind == "heal" and 6 or 5) or s.now - active.started > 60 then
                    retry[entry.model] = s.now + 12; valid = false
                end
            end
            if valid then
                local intent = intentFor(s, entry, kind)
                if intent then active.intent = intent; result.intent = intent; return result end
            end
            active = nil
        end
        if s.movementLocked or s.evading or s.incomingAttack then return result end
        local candidates, intentKind = canHeal and heals or {}, "heal"
        if s.role == "Killer" and (s.targetDistance or math.huge) >= 8 then candidates, intentKind = destructibles, "destroy" end
        local best, bestScore
        for _, entry in ipairs(candidates) do
            local limit = intentKind == "destroy" and ((s.targetDistance or math.huge) < 25 and 10 or 18) or 100
            local danger = s.role == "Survivor" and s.killerRoot and (entry.root.Position - s.killerRoot.Position).Magnitude < 32
            if entry.distance <= limit and not danger and (retry[entry.model] or 0) <= s.now
                and (intentKind ~= "destroy" or visible(s, entry.root)) then
                local score = entry.distance + hazardRisk(entry.root.Position, result.hazards)
                if entry.kind == "pulse" then score -= 18 elseif entry.kind == "pizza" then score -= 12 end
                if not bestScore or score < bestScore then best, bestScore = entry, score end
            end
        end
        if best then
            local intent = intentFor(s, best, intentKind)
            if intent then
                active = {intent = intent, started = s.now, lastProgress = s.now, lastPosition = s.root.Position,
                    lastHealth = intentKind == "heal" and s.humanoid.Health or humanoidOf(best.model).Health}
                result.intent = intent
            end
        end
        return result
    end
    function adapter:Reset()
        objects, scanAt, active = {}, 0, nil
        retry = setmetatable({}, {__mode = "k"})
        episodeCharacter, episodeRole = nil, nil
    end
    function adapter:Destroy() self:Reset(); destroyed = true end
    return adapter
end

local function createProgression(ctx)
    local player = ctx.player or game:GetService("Players").LocalPlayer
    local rs = ctx.rs or game:GetService("ReplicatedStorage")
    local settings = ctx.settings or {}
    local adapter = {}
    local roster = {
        Survivor = {
            Noob = "Noob", Elliot = "Elliot", JaneDoe = "Jane Doe", Veeronica = "Veeronica",
            Guest1337 = "Guest 1337", Shedletsky = "Shedletsky", Builderman = "Builderman", ["007n7"] = "007n7",
            TwoTime = "Two Time", Dusekkar = "Dusekkar", Taph = "Taph", Helperbot = "Helperbot", Chance = "Chance",
        },
        Killer = {
            ["1x1x1x1"] = "1x1x1x1", Sixer = "Guest 666", Nosferatu = "Nosferatu", c00lkidd = "c00lkidd",
            Slasher = "Slasher", Azure = "Azure", JohnDoe = "John Doe",
        },
    }
    local destroyed = false
    local network
    local actors
    local generation = 0
    local enabledBefore = false
    local baseCharacters = {}
    local moduleCache = setmetatable({}, {__mode = "k"})
    local catalog = {Survivor = {}, Killer = {}}
    local catalogAt = 0
    local pending = {}
    local nextTargets = {}
    local questTargets = {}
    local failedEquips = {}
    local equipStatus = ""
    local janeStatus = ""
    local janeState
    local janeStateAt = 0
    local janeReadAt = 0
    local janeRequest
    local janeReadFailures = 0
    local janeDialog
    local janePromptAt = 0
    local janeClickAt = 0
    local documentScanAt = 0
    local documents = {}
    local documentTarget
    local documentBackoff = setmetatable({}, {__mode = "k"})
    local activePrompt
    local lastRole
    local lastCharacter
    local tasks = {}
    local promptCooldown = setmetatable({}, {__mode = "k"})
    local affirmative = {
        ["do you need help with it?"] = true,
        ["sure"] = true,
        ["yes"] = true,
        ["i'll find it."] = true,
        ["i'll be back."] = true,
    }

    local function path(root, ...)
        for _, name in ipairs({...}) do
            root = root and root:FindFirstChild(name)
        end
        return root
    end

    local function run(fn)
        local thread
        thread = task.defer(function()
            pcall(fn)
            if thread then tasks[thread] = nil end
        end)
        tasks[thread] = true
        return thread
    end

    local function load(module)
        if not module or not module:IsA("ModuleScript") then return nil end
        local value = moduleCache[module]
        if value == nil then
            moduleCache[module] = false
            run(function()
                local ok, result = pcall(require, module)
                if not destroyed then moduleCache[module] = ok and type(result) == "table" and result or false end
            end)
        end
        return type(value) == "table" and value or nil
    end

    local function data()
        return player:FindFirstChild("PlayerData")
    end

    local function readValue(value)
        if value and value:IsA("ValueBase") then
            local ok, result = pcall(function() return value.Value end)
            if ok then return result end
        end
        return nil
    end

    local function enabled()
        if destroyed or type(ctx.isEnabled) ~= "function" then return false end
        local ok, value = pcall(ctx.isEnabled)
        return ok and value == true
    end

    local function liveRole()
        local character = player.Character
        if not character or not character.Parent or not character:IsDescendantOf(workspace) then return nil end
        local humanoid = character:FindFirstChildOfClass("Humanoid")
        if not humanoid or humanoid.Health <= 0 then return nil end
        local parent = character.Parent
        while parent and parent ~= workspace do
            if parent.Name == "Killers" then return "Killer" end
            if parent.Name == "Survivors" then return "Survivor" end
            if parent.Name == "Spectating" then return "Lobby" end
            parent = parent.Parent
        end
        local current = actors and actors.CurrentActors
        local actor = current and (current[player] or current[character])
        if actor and actor.Rig == character then
            if actor.ActorType == "Killer" or actor.ActorType == "Survivor" then return actor.ActorType end
        end
        return "Lobby"
    end

    local function releasePrompt()
        local prompt = activePrompt
        activePrompt = nil
        if prompt and ctx.releaseInteraction then pcall(ctx.releaseInteraction, prompt) end
    end

    local function cancelRead()
        local request = janeRequest
        janeRequest = nil
        if request and request.thread then
            tasks[request.thread] = nil
            pcall(task.cancel, request.thread)
        end
    end

    local function clean(text)
        return tostring(text or ""):gsub("<[^>]+>", ""):gsub("’", "'"):gsub("^%s+", ""):gsub("%s+$", ""):lower()
    end

    local function visible(object)
        if not object or not object.Parent then return false end
        local node = object
        while node and node ~= player do
            if node:IsA("GuiObject") and not node.Visible then return false end
            if node:IsA("ScreenGui") and not node.Enabled then return false end
            node = node.Parent
        end
        return true
    end

    local function buttonReady(button)
        if not button or not button:IsA("GuiButton") or not visible(button) then return false end
        local ok, value = pcall(function() return button.Interactable end)
        return not ok or value ~= false
    end

    function adapter:GetEquipped(role)
        return readValue(path(data(), "Equipped", role))
    end

    function adapter:GetBase(role)
        local allowed = roster[role]
        if not allowed then return nil end
        local selected = settings["Base" .. role]
        if type(selected) == "string" and allowed[selected] then return selected end
        local base = baseCharacters[role]
        return base and allowed[base] and base or nil
    end

    local function refreshCatalog()
        local now = os.clock()
        if now < catalogAt then return end
        catalogAt = now + 1
        for _, role in ipairs({"Survivor", "Killer"}) do
            local allowed = roster[role]
            for _, kind in ipairs({"Base", "Next"}) do
                local setting = kind .. role
                local value = settings[setting]
                if value ~= nil and value ~= "" and value ~= "auto" and not (kind == "Next" and value == "none")
                    and not allowed[value] then settings[setting] = "" end
            end
            local assets = path(rs, "Assets", role .. "s")
            local purchased = path(data(), "Purchased", role .. "s")
            local equipped = adapter:GetEquipped(role)
            if baseCharacters[role] == nil and type(equipped) == "string" and equipped ~= ""
                and allowed[equipped]
                and purchased and purchased:FindFirstChild(equipped) then baseCharacters[role] = equipped end
            local rows = {}
            if assets then
                for _, asset in ipairs(assets:GetChildren()) do
                    local configModule = allowed[asset.Name] and asset:FindFirstChild("Config")
                    if configModule and configModule:IsA("ModuleScript") then
                        local config = load(configModule) or {}
                        local entry = purchased and purchased:FindFirstChild(asset.Name)
                        local xp = tonumber(readValue(entry))
                        local level = xp and xp >= 0 and math.floor((math.sqrt(xp * 20 + 11225) - 95) / 10) or nil
                        rows[#rows + 1] = {
                            Id = asset.Name,
                            Name = config.DisplayName or allowed[asset.Name],
                            Level = level,
                            Icon = config.SquareRenderImage or config.RenderImage or "rbxassetid://13373279056",
                            Owned = entry ~= nil,
                            Equipped = equipped == asset.Name,
                            Class = config.Class,
                            Asset = asset,
                            Exclusive = config.Exclusive == true,
                        }
                    end
                end
            end
            table.sort(rows, function(a, b)
                if a.Name == b.Name then return a.Id < b.Id end
                return string.lower(a.Name) < string.lower(b.Name)
            end)
            catalog[role] = rows
        end
    end

    function adapter:GetCatalog(role)
        refreshCatalog()
        return catalog[role] or {}
    end

    local function findEntry(role, id)
        if not roster[role] or not roster[role][id] then return nil end
        for _, row in ipairs(adapter:GetCatalog(role)) do
            if row.Id == id then return row end
        end
    end

    local function choose(role)
        local rows = adapter:GetCatalog(role)
        local choices = {}
        if ctx.questChoices then
            local ok, result = pcall(ctx.questChoices)
            if ok and type(result) == "table" then choices = result end
        end
        local retained = questTargets[role]
        local chosen, priority = nil, -math.huge
        for _, quest in ipairs(choices) do
            if quest.Role == role then
                local row = findEntry(role, quest.Id)
                if row and row.Owned then
                    local candidate = {Id = row.Id, Key = quest.Key or row.Id}
                    candidate.Priority = tonumber(quest.Priority) or 0
                    if candidate.Priority > priority then
                        chosen = candidate
                        priority = candidate.Priority
                    elseif candidate.Priority == priority and retained and retained.Id == candidate.Id
                        and retained.Key == candidate.Key then
                        chosen = candidate
                    end
                end
            end
        end
        questTargets[role] = chosen
        if chosen then return chosen.Id, "event quest" end
        local currentId = adapter:GetEquipped(role)
        local current = currentId and findEntry(role, currentId)
        local lowest
        local owned, known, unfinished = 0, 0, 0
        for _, row in ipairs(rows) do
            if row.Owned then
                owned += 1
                if row.Level ~= nil then
                    known += 1
                    if row.Level < 100 then
                        unfinished += 1
                        if not lowest or row.Level < lowest.Level
                            or row.Level == lowest.Level and row.Id == currentId then lowest = row end
                    end
                end
            end
        end
        local switch = settings["AutoSwitchMax" .. role] == true
        local lowMode = settings["AutoLowest" .. role] == true
        local pinned = nextTargets[role]
        if pinned then
            local row = findEntry(role, pinned.Id)
            if switch and settings["Next" .. role] == pinned.Id and row and row.Owned
                and row.Level and row.Level < 100 then return row.Id, "selected next character" end
            nextTargets[role] = nil
        end
        if not switch and not lowMode then return nil end
        if current and current.Level and current.Level >= 100 and switch then
            local nextId = settings["Next" .. role]
            if nextId == "none" and not lowMode and lowest then return nil end
            local nextRow = findEntry(role, nextId)
            if nextRow and nextRow.Owned and nextRow.Level and nextRow.Level < 100 then
                nextTargets[role] = {Id = nextRow.Id}
                return nextRow.Id, "next character"
            end
            if lowest then return lowest.Id, "level 100 reached" end
        end
        if lowMode and lowest then return lowest.Id, "lowest level" end
        if owned > 0 and known == owned and unfinished == 0 then
            local base = findEntry(role, adapter:GetBase(role))
            if base and base.Owned then return base.Id, "all owned characters are maxed" end
        end
    end

    local function equip(role, id, reason, now)
        local function deny(why)
            if role == "Survivor" and type(Bot.SurvivorSwitchDenied) == "function" then
                Bot.SurvivorSwitchDenied(why)
            end
        end
        if not id or not roster[role] or not roster[role][id] then deny("unknown id"); pending[role] = nil; return end
        local current = adapter:GetEquipped(role)
        if current == id then
            if pending[role] then equipStatus = "equipped " .. string.lower(tostring(id)) end
            pending[role] = nil
            return
        end
        local entry = findEntry(role, id)
        if not entry or not entry.Owned or not entry.Asset or not entry.Asset.Parent then deny("not owned or asset missing"); return end
        local key = role .. "/" .. id
        if failedEquips[key] and now < failedEquips[key] then deny("cooldown"); return end
        local request = pending[role]
        if not request or request.id ~= id then request = {id = id, tries = 0, at = 0}; pending[role] = request end
        if now < request.at then deny("cooldown"); return end
        if request.tries >= 3 then
            deny("equip not confirmed")
            equipStatus = "equip not confirmed: " .. string.lower(tostring(id))
            failedEquips[key] = now + 60
            pending[role] = nil
            return
        end
        if not network then deny("waiting for character network"); equipStatus = "waiting for character network"; return end
        request.tries += 1
        request.at = now + 4
        equipStatus = "equipping " .. string.lower(entry.Name) .. " (" .. reason .. ")"
        local revision = generation
        local character = player.Character
        run(function()
            if not enabled() or generation ~= revision or pending[role] ~= request
                or player.Character ~= character or lastRole ~= "Lobby" or liveRole() ~= "Lobby"
                or workspace:GetAttribute("ForcedServerGamemode") == "Randomizer"
                or not entry.Asset.Parent then deny("stale equip request"); return end
            local wanted = choose(role)
            if wanted ~= id then deny("equip target changed"); return end
            local stillOwned = path(data(), "Purchased", role .. "s", id)
            if not stillOwned then deny("not owned"); return end
            network:FireServerConnection("EquipState", "REMOTE_EVENT", entry.Asset, true)
        end)
    end

    local function readJane(now)
        if janeRequest and now >= janeRequest.expires then
            cancelRead()
            janeReadFailures += 1
            janeReadAt = now + math.min(60, 5 * janeReadFailures)
            janeStatus = "jane quest progress timed out; retrying"
        end
        if not enabled() or settings.AutoJaneQuests ~= true or janeRequest or now < janeReadAt or not network then return end
        local request = {expires = now + 10, revision = generation}
        janeRequest = request
        janeReadAt = now + 8
        request.thread = run(function()
            if not enabled() or settings.AutoJaneQuests ~= true or janeRequest ~= request
                or generation ~= request.revision then return end
            local ok, result = pcall(network.FireServerConnection, network, "JaneGetStoryProgress", "REMOTE_FUNCTION")
            if not enabled() or janeRequest ~= request or generation ~= request.revision then return end
            janeRequest = nil
            if ok and type(result) == "table" and type(result.Documents) == "table" then
                janeState = result
                janeStateAt = os.clock()
                janeReadFailures = 0
            else
                janeReadFailures += 1
                janeReadAt = os.clock() + math.min(60, 10 * janeReadFailures)
                janeStatus = "jane quest progress is unavailable"
            end
        end)
    end

    local function promptPosition(prompt)
        local parent = prompt and prompt.Parent
        if not parent then return nil end
        if parent:IsA("Attachment") then return parent.WorldPosition, parent.Parent end
        if parent:IsA("BasePart") then return parent.Position, parent end
        if parent:IsA("Model") then return parent:GetPivot().Position, parent.PrimaryPart end
    end

    local function interact(prompt, s, now)
        if not enabled() or s.allowQuestMovement ~= true or s.character ~= player.Character then return false end
        if not prompt or not prompt.Enabled or not prompt:IsDescendantOf(workspace) then return false end
        local position = promptPosition(prompt)
        if not position or not s.root or (position - s.root.Position).Magnitude > prompt.MaxActivationDistance - 0.25 then return false end
        if now < (promptCooldown[prompt] or 0) or not ctx.interactPrompt then return false end
        promptCooldown[prompt] = now + math.max(1.5, prompt.HoldDuration + 0.75)
        local ok, result = pcall(ctx.interactPrompt, prompt, s)
        if ok and result ~= false then activePrompt = prompt end
        return ok and result ~= false
    end

    local function janeNPC()
        local npc = path(workspace, "Map", "Lobby", "NPCs", "Survivor", "Jane Doe")
        if not npc then
            local npcs = path(workspace, "Map", "Lobby", "NPCs")
            npc = npcs and npcs:FindFirstChild("Jane Doe", true)
        end
        if not npc then npc = path(rs, "CulledLobbyNPCs", "Jane Doe") end
        if not npc then return nil end
        local root = npc:FindFirstChild("HumanoidRootPart") or npc.PrimaryPart
        local prompt = root and root:FindFirstChildOfClass("ProximityPrompt")
        return npc, root, prompt
    end

    local function advanceDialog(s, now)
        if not enabled() or s.allowQuestMovement ~= true or s.character ~= player.Character or liveRole() ~= "Lobby" then return false end
        local gui = player:FindFirstChildOfClass("PlayerGui")
        local dialog = gui and gui:FindFirstChild("Dialog")
        local main = dialog and dialog:FindFirstChild("DialogMain")
        if not main or not visible(main) then
            if janeDialog then
                janeDialog = nil
                janeReadAt = 0
                janePromptAt = now + 4
                readJane(now)
            end
            return false
        end
        local label = path(main, "NameFrame", "Label")
        if not label or clean(label.Text) ~= "jane doe" then return false end
        janeDialog = main
        janeStatus = "talking to jane doe"
        if now < janeClickAt or not ctx.clickButton then return true end
        local responses = path(dialog, "UserResponseMain", "Responses")
        if responses and visible(responses) then
            local leave
            for _, button in ipairs(responses:GetChildren()) do
                if button:IsA("TextButton") and buttonReady(button) then
                    local text = clean(button.Text)
                    if affirmative[text] then
                        janeClickAt = now + 0.65
                        pcall(ctx.clickButton, button)
                        return true
                    end
                    if text == "leave" or text == "goodbye for now." then leave = button end
                end
            end
            if leave then
                janeClickAt = now + 0.65
                pcall(ctx.clickButton, leave)
                return true
            end
            janeStatus = "waiting for a recognized jane response"
            return true
        end
        local continueButton = main:FindFirstChild("ContinueButton")
        if buttonReady(continueButton) then
            janeClickAt = now + 0.5
            pcall(ctx.clickButton, continueButton)
        end
        return true
    end

    local function safeForDocument(s)
        return s and s.role == "Survivor" and s.character == player.Character and s.root and s.humanoid
            and s.humanoid.Health > 0 and not s.movementLocked and not s.damaged and not s.evading
            and not s.incomingAttack and not s.underAttack and (s.killerDistance or math.huge) >= 45
    end

    local function isDocumentPrompt(prompt)
        if not prompt or not prompt:IsA("ProximityPrompt") or not prompt.Enabled or prompt.ActionText ~= "Collect"
            or (prompt.ObjectText ~= "Document" and prompt.ObjectText ~= "Ring") then return false end
        local part = prompt.Parent
        if not part or not part:IsA("BasePart") or part.Parent ~= workspace then return false end
        local template = path(rs, "Systems", "Player", "Game", "JaneClient", prompt.ObjectText, "Model")
        if template and template:IsA("MeshPart") and part:IsA("MeshPart") then
            return template.MeshId == part.MeshId
        end
        local active = janeState and janeState.ActiveData
        return active and active.Character and not active.IsCompleted and part.Name == "Model" or false
    end

    local function rejectDocument(prompt, now)
        local previous = documentBackoff[prompt]
        local attempts = (previous and previous.attempts or 0) + 1
        documentBackoff[prompt] = {attempts = attempts, expires = now + math.min(180, 40 * attempts)}
        documentTarget = nil
        releasePrompt()
        janeStatus = "jane collectible blocked; trying another route later"
    end

    local function collectDocument(s, now)
        if s.allowQuestMovement ~= true or not safeForDocument(s) or liveRole() ~= "Survivor" then return nil end
        if now >= documentScanAt then
            documentScanAt = now + 1.5
            documents = {}
            for _, child in ipairs(workspace:GetChildren()) do
                if child:IsA("BasePart") then
                    for _, prompt in ipairs(child:GetChildren()) do
                        if isDocumentPrompt(prompt) then documents[#documents + 1] = prompt end
                    end
                end
            end
        end
        local nearest, bestRoot, bestPosition, best = nil, nil, nil, math.huge
        if documentTarget and not isDocumentPrompt(documentTarget.prompt) then
            documentTarget = nil
            janeReadAt = 0
            releasePrompt()
        end
        for _, prompt in ipairs(documents) do
            local backoff = documentBackoff[prompt]
            if isDocumentPrompt(prompt) and (not backoff or now >= backoff.expires) then
                local position, root = promptPosition(prompt)
                local distance = position and (position - s.root.Position).Magnitude or math.huge
                if documentTarget and prompt == documentTarget.prompt then
                    nearest, bestRoot, bestPosition, best = prompt, root, position, distance
                    break
                elseif distance < best then
                    nearest, bestRoot, bestPosition, best = prompt, root, position, distance
                end
            end
        end
        if not nearest then
            janeStatus = "waiting for a jane collectible"
            return nil
        end
        if not documentTarget or documentTarget.prompt ~= nearest then
            releasePrompt()
            documentTarget = {prompt = nearest, elapsed = 0, stalled = 0, updated = now,
                position = s.root.Position, distance = best,
                budget = math.clamp(best / math.max(8, s.humanoid.WalkSpeed) * 3 + 15, 30, 120)}
        end
        local target = documentTarget
        local elapsed = now - target.updated
        target.updated = now
        if elapsed >= 0 and elapsed <= 1.5 then
            target.elapsed += elapsed
            target.stalled += elapsed
        end
        if best < target.distance - 1.5 or (s.root.Position - target.position).Magnitude > 3 then
            target.distance = math.min(target.distance, best)
            target.position = s.root.Position
            target.stalled = 0
        end
        if target.stalled >= 9 or target.elapsed >= target.budget then
            rejectDocument(nearest, now)
            return nil
        end
        janeStatus = "collecting jane's " .. string.lower(nearest.ObjectText)
        interact(nearest, s, now)
        return {kind = "document", goal = bestPosition, targetModel = bestRoot, targetRoot = bestRoot,
            arrival = math.max(2, math.min(5, nearest.MaxActivationDistance - 2)), sprint = best > 30,
            prompt = nearest, label = janeStatus}
    end

    function adapter:Observe(s)
        if destroyed then return end
        refreshCatalog()
        network = network or load(path(rs, "Modules", "Network", "Network"))
        actors = actors or load(path(rs, "Modules", "Gameplay", "Actors"))
        if not enabled() then
            if enabledBefore then self:Reset() end
            enabledBefore = false
            return
        end
        enabledBefore = true
        local now = os.clock()
        local role = s and s.role or liveRole()
        local character = player.Character
        if role ~= lastRole or character ~= lastCharacter then
            generation += 1
            lastRole = role
            lastCharacter = character
            janeReadAt = 0
            pending = {}
            failedEquips = {}
            documentTarget = nil
            documentBackoff = setmetatable({}, {__mode = "k"})
            documentScanAt = 0
            cancelRead()
            releasePrompt()
        end
        if activePrompt and (not activePrompt.Parent or not activePrompt.Enabled
            or settings.AutoJaneQuests ~= true or s and s.role == "Survivor" and not safeForDocument(s)) then
            releasePrompt()
        end
        if settings.AutoJaneQuests == true then
            readJane(now)
        else
            cancelRead()
            janeDialog = nil
            janeStatus = ""
            documentTarget = nil
        end
    end

    function adapter:Update(s)
        self:Observe(s)
        if not enabled() or not s or s.character ~= player.Character or not s.root or not s.humanoid
            or not s.root.Parent or s.humanoid.Health <= 0 then return nil end
        local now = os.clock()
        if s.role == "Lobby" and liveRole() == "Lobby" and workspace:GetAttribute("ForcedServerGamemode") ~= "Randomizer" then
            for _, role in ipairs({"Survivor", "Killer"}) do
                local id, reason = choose(role)
                equip(role, id, reason, now)
            end
        end
        if settings.AutoJaneQuests ~= true or s.allowQuestMovement ~= true then return nil end
        if s.role == "Lobby" and liveRole() == "Lobby" then
            if advanceDialog(s, now) then
                return {kind = "jane", goal = s.root.Position, arrival = 4, sprint = false, label = janeStatus}
            end
            if not janeState or now - janeStateAt > 45 then janeStatus = "checking jane's quest progress"; return nil end
            local active = janeState.ActiveData
            if active and active.Character and not active.IsCompleted then
                janeStatus = "jane quest active: " .. string.lower(tostring(active.Character))
                return nil
            end
            if not (active and active.Character) and not janeState.NextCharacter then
                janeStatus = "all jane quests completed"
                return nil
            end
            local npc, root, prompt = janeNPC()
            if not npc or not root then janeStatus = "waiting for jane doe to load"; return nil end
            janeStatus = "returning to jane doe"
            if now >= janePromptAt and prompt and interact(prompt, s, now) then
                janePromptAt = now + 4
            end
            return {kind = "jane", goal = root.Position, targetModel = npc, targetRoot = root,
                arrival = math.max(2, math.min(5, (prompt and prompt.MaxActivationDistance or 8) - 2)),
                sprint = true, prompt = prompt, label = janeStatus}
        end
        if s.role == "Survivor" then return collectDocument(s, now) end
    end

    function adapter:GetStatus()
        local parts = {}
        if equipStatus ~= "" then parts[#parts + 1] = equipStatus end
        if janeStatus ~= "" then parts[#parts + 1] = janeStatus end
        return table.concat(parts, " | ")
    end

    function adapter:Reset()
        generation += 1
        cancelRead()
        releasePrompt()
        pending = {}
        failedEquips = {}
        questTargets = {}
        janeDialog = nil
        lastRole = nil
        lastCharacter = nil
        enabledBefore = false
        janeReadAt = 0
        janePromptAt = 0
        janeClickAt = 0
        documentScanAt = 0
        documents = {}
        documentTarget = nil
        documentBackoff = setmetatable({}, {__mode = "k"})
        equipStatus = ""
        janeStatus = ""
    end

    function adapter:Destroy()
        if destroyed then return end
        destroyed = true
        self:Reset()
        for thread in pairs(tasks) do pcall(task.cancel, thread) end
        table.clear(tasks)
        table.clear(moduleCache)
    end

    refreshCatalog()
    network = load(path(rs, "Modules", "Network", "Network"))
    actors = load(path(rs, "Modules", "Gameplay", "Actors"))
    return adapter
end

local HalloweenQuestRules = (function()
    local rules = {}
    rules.Characters = {
        Noob = {"Survivor", "noob"}, Elliot = {"Survivor", "elliot"}, JaneDoe = {"Survivor", "jane doe"},
        Veeronica = {"Survivor", "veeronica"}, Guest1337 = {"Survivor", "guest 1337"},
        Shedletsky = {"Survivor", "shedletsky"}, Builderman = {"Survivor", "builderman"},
        ["007n7"] = {"Survivor", "007n7"}, TwoTime = {"Survivor", "two time"},
        Dusekkar = {"Survivor", "dusekkar"}, Taph = {"Survivor", "taph"},
        Helperbot = {"Survivor", "helperbot"}, Chance = {"Survivor", "chance"},
        ["1x1x1x1"] = {"Killer", "1x1x1x1"}, Sixer = {"Killer", "guest 666"},
        Nosferatu = {"Killer", "nosferatu"}, c00lkidd = {"Killer", "c00lkidd"},
        Slasher = {"Killer", "slasher"}, Azure = {"Killer", "azure"}, JohnDoe = {"Killer", "john doe"},
    }
    rules.Portraits = {
        SugarRushSprint = "Noob", AWorldsProtector = "Shedletsky", FunnyTaste = "Elliot",
        NoBrainsNoProblem = "Slasher", BloodyGamble = "Chance", StuckPlacingBadFurniture = "Builderman",
        DoomsDelivery = "c00lkidd", CrossingTheBeams = "Dusekkar", FrontlineResolve = "Guest1337",
        SurpriseFromTheUndead = "Nosferatu", Skittering = "Veeronica", SilentAssassin = "Chance",
        Overcharged = "JaneDoe", Energized = "JohnDoe", Forcefield = "Dusekkar", CheeseTrap = "Taph",
        Jumpscare = "Sixer", Clear = "JaneDoe", Supercharged = "Dusekkar", Entwined = "Taph", ReapersRush = "1x1x1x1",
    }
    rules.Abilities = {
        Noob = {{"BloxyCola", "bloxy cola", "cola"}, {"SlateskinPotion", "slateskin"}, {"Ghostburger", "ghostburger", "ghost burger"}},
        Elliot = {{"ThrowPizza", "pizza"}, {"RushHour", "rush hour"}},
        JaneDoe = {{"Crystal", "crystal", "purified", "resonance"}, {"Axe", "axe"}},
        Veeronica = {{"Vandalism", "graffiti", "vandalism"}, {"ActivateBattery", "battery"}, {"Sk8", "skate", "bump", "phase", "trick"}},
        Guest1337 = {{"Block", "block"}, {"Punch", "punch", "parry"}, {"Charge", "charge"}},
        Shedletsky = {{"Slash", "slash", "stun"}, {"FriedChicken", "fried chicken", "chicken"}},
        Builderman = {{"Sentry", "sentry", "sentries"}, {"Dispenser", "dispenser"}, {"HatFix", "hat fix", "repair building"}},
        ["007n7"] = {{"Clone", "clone"}, {"c00lgui", "c00lgui", "teleport"}, {"Inject", "inject"}},
        TwoTime = {{"Dagger", "dagger", "stab"}, {"Ritual", "ritual", "revive", "revival", "resurrect"}, {"Pray", "pray", "prayer"}, {"Crouch", "crouch"}},
        Dusekkar = {{"SpawnProtection", "spawn protection", "forcefield", "force field", "shield"}, {"PlasmaBeam", "plasma beam", "beam", "overheal"}},
        Taph = {{"SubspaceTripmine", "subspace", "tripmine", "mine"}, {"Tripwire", "tripwire", "trip wire"}},
        Helperbot = {{"Pulse", "sonic pulse", "pulse"}, {"Inspiration", "inspiration", "inspire"}},
        Chance = {{"Reroll", "reroll", "maximum health", "max health", "max hp"}, {"Shoot", "one shot", "shoot", "gun", "flintlock"}, {"HatFix", "hat fix"}, {"CoinFlip", "coin flip", "heads"}},
        Slasher = {{"Behead", "behead"}, {"GashingWound", "gashing wound"}, {"RagingPace", "raging pace"}, {"Slash", "slash"}},
        c00lkidd = {{"WalkspeedOverride", "walkspeed override", "walk speed override"}, {"CorruptNature", "corrupt nature"}, {"PizzaDelivery", "pizza delivery", "delivery"}},
        ["1x1x1x1"] = {{"MassInfection", "mass infection"}, {"Entanglement", "entanglement"}, {"RejuvenateTheRotten", "rejuvenate", "zombie"}, {"UnstableEye", "unstable eye"}},
        JohnDoe = {{"CorruptEnergy", "corrupt energy", "spike"}, {"DigitalFootprint", "digital footprint"}, {"404Error", "404 error"}},
        Nosferatu = {{"Uppercut", "immobilizing rend", "uppercut", "bloodbath"}, {"Bats", "bats", "bat swarm", "hunter's feast", "hunters feast"}, {"Spire", "spire"}, {"Ascent", "ascent", "dive"}},
        Sixer = {{"DemonicPursuit", "demonic pursuit", "leap"}, {"InfernalCry", "infernal cry"}, {"BloodHunt", "blood hunt"}},
        Azure = {{"Grab", "enstrangle", "grab"}, {"Sow", "sow", "bulb"}, {"Blossom", "blossom"}, {"Unravel", "unravel", "golem"}},
    }
    rules.PortraitOrder = {
        "SugarRushSprint", "AWorldsProtector", "FunnyTaste", "NoBrainsNoProblem", "BloodyGamble",
        "StuckPlacingBadFurniture", "DoomsDelivery", "CrossingTheBeams", "FrontlineResolve",
        "SurpriseFromTheUndead", "Skittering", "SilentAssassin", "Overcharged", "Energized",
        "Forcefield", "CheeseTrap", "Jumpscare", "Clear", "Supercharged", "Entwined", "ReapersRush",
    }
    rules.PortraitProfiles = {
        SugarRushSprint = {Id = "Noob", Role = "Survivor", Action = "cola_chase", Ability = "BloxyCola", Chase = true},
        AWorldsProtector = {Id = "Shedletsky", Role = "Survivor", Action = "protect_stun", Ability = "Slash", AllyChased = true},
        FunnyTaste = {Id = "Elliot", Role = "Survivor", Action = "pizza", Ability = "ThrowPizza", Ally = true, NeedInjured = true, HealthBelow = 0.5},
        NoBrainsNoProblem = {Id = "Slasher", Role = "Killer", Action = "ability", Ability = "Behead", Finisher = true},
        BloodyGamble = {Id = "Chance", Role = "Survivor", Action = "reroll", Ability = "Reroll"},
        StuckPlacingBadFurniture = {Id = "Builderman", Role = "Survivor", Action = "sentry", Ability = "Sentry", SentryAge = 16},
        DoomsDelivery = {Id = "c00lkidd", Role = "Killer", Action = "ability", Ability = "WalkspeedOverride", Finisher = true, AllowBurn = true},
        CrossingTheBeams = {Id = "Dusekkar", Role = "Survivor", Action = "beam_pair", Ability = "PlasmaBeam", Ally = true},
        FrontlineResolve = {Id = "Guest1337", Role = "Survivor", Action = "block", Ability = "Block", OverhealFromBlock = true},
        SurpriseFromTheUndead = {Id = "Nosferatu", Role = "Killer", Action = "feast_followup", Ability = "Bats", DifferentTargetWindow = 10},
        Skittering = {Id = "Veeronica", Role = "Survivor", Action = "phase", Ability = "Sk8", KeepSkatingAfterPhase = true},
        SilentAssassin = {Id = "Chance", Role = "Survivor", Action = "ability", Ability = "Shoot", MinDistance = 30},
        Overcharged = {Id = "JaneDoe", Role = "Survivor", Action = "crystal", Ability = "Crystal", FullCharge = true},
        Energized = {Id = "JohnDoe", Role = "Killer", Action = "john_speed", Ability = "CorruptEnergy", SpeedSources = {CorruptEnergy = true, DigitalFootprint = true}},
        Forcefield = {Id = "Dusekkar", Role = "Survivor", Action = "shield", Ability = "SpawnProtection", Ally = true, AllyChased = true},
        CheeseTrap = {Id = "Taph", Role = "Survivor", Action = "subspace_trip", Ability = "Tripwire", RequiredStatus = "Subspaced"},
        Jumpscare = {Id = "Sixer", Role = "Killer", Action = "ability", Ability = "DemonicPursuit", MinDistance = 30},
        Clear = {Id = "JaneDoe", Role = "Survivor", Action = "crystal", Ability = "Crystal", Ally = true, AllyChased = true, RequireAllyHit = true},
        Supercharged = {Id = "Dusekkar", Role = "Survivor", Action = "beam", Ability = "PlasmaBeam", Ally = true, NeedInjured = false, GrantSpeed = true},
        Entwined = {Id = "Taph", Role = "Survivor", Action = "wire_cluster", Ability = "Tripwire", PreparedWires = 3, TriggerWindow = 20},
        ReapersRush = {Id = false, PreferredId = "JohnDoe", Role = "Killer", Action = "speed_kills", Ability = false, RequireSpeed = true, Finisher = true},
    }
    rules.PortraitText = {
        "as noob run 200 total studs in a chase while under the effects of bloxy cola",
        "as shedletsky stun the killer 5 times while they chase someone else",
        "as elliot pizza heal 5 survivors below 50 hp",
        "as slasher kill 6 survivors with behead",
        "as chance increase your maximum hp with reroll by 120 total hp",
        "as builderman deal 55 total damage with sentries placed within the last 16s",
        "as c00lkidd kill 5 survivors with walkspeed override or its burn",
        "as dusekkar hit a survivor and the killer with one plasma beam 3 times",
        "gain 40 overheal hp from blocking killer attacks",
        "as nosferatu hit a different survivor within 10s of a hunter s feast hit 3 times",
        "as veeronica keep sk8ing for 24s total after phasing through the killer",
        "stun the killer from 30 studs away 3 times",
        "as jane doe hit the killer with 10 fully charged crystal pitches",
        "as john doe gain 45s of speed from corrupt energy and footprints",
        "as dusekkar block 180 damage with spawn protection",
        "as taph trip the killer 4 times while they re subspaced",
        "as guest 666 land 4 demonic pursuits from 30 studs away",
        "as jane doe have 3 survivors take a hit while purified by you",
        "as dusekkar speed up survivors with plasma beam for 24s total",
        "as taph have the killer trip or break 3 of your tripwires within 20s",
        "as any killer kill 4 survivors while you have speed",
    }
    function rules.ExactPortrait(description, metadata, info)
        local key = type(info) == "table" and info.AssignedQuest
        if key and rules.PortraitProfiles[key] then return key, rules.PortraitProfiles[key] end
        local tier, item = tonumber(metadata and metadata.Tier), tonumber(metadata and metadata.Item)
        if tier and item and tier % 1 == 0 and item % 1 == 0 and tier >= 1 and tier <= 3 and item >= 1 and item <= 7 then
            key = rules.PortraitOrder[(tier - 1) * 7 + item]
            return key, rules.PortraitProfiles[key]
        end
        local cleaned = rules.Normalize(description)
        for index, text in ipairs(rules.PortraitText) do
            if cleaned == rules.Normalize(text) then
                key = rules.PortraitOrder[index]
                return key, rules.PortraitProfiles[key]
            end
        end
        if rules.Has(description, "as any killer") and rules.Has(description, "while you have speed") then
            return "ReapersRush", rules.PortraitProfiles.ReapersRush
        end
        return nil
    end

    function rules.Clean(text)
        return tostring(text or ""):gsub("<[^>]*>", ""):gsub("&amp;", "&"):gsub("’", "'"):lower()
    end
    function rules.Normalize(text)
        return " " .. rules.Clean(text):gsub("[^%w]", " "):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "") .. " "
    end
    function rules.Has(text, term)
        return rules.Normalize(text):find(rules.Normalize(term), 1, true) ~= nil
    end
    function rules.Character(id)
        local norm = rules.Normalize(id)
        for key, entry in pairs(rules.Characters) do
            if norm == rules.Normalize(key) or norm == rules.Normalize(entry[2]) then return key, entry[1] end
        end
        return nil
    end
    function rules.Describe(description, metadata, info)
        local text, norm = rules.Clean(description), rules.Normalize(description)
        local function has(term) return norm:find(rules.Normalize(term), 1, true) ~= nil end
        local function any(...)
            for _, term in ipairs({...}) do if has(term) then return true end end
            return false
        end
        metadata = type(metadata) == "table" and metadata or {}
        info = type(info) == "table" and info or {}
        local id = rules.Portraits[info.AssignedQuest]
        if not id then
            id = rules.Character(metadata.ActorName or metadata.CharacterName or metadata.Character or metadata.Actor)
        end
        if not id then
            for key, entry in pairs(rules.Characters) do
                for _, name in ipairs({entry[2], key}) do
                    if has("as " .. name) or has("as a " .. name) or has("playing " .. name)
                        or has("play " .. name) or has(name .. " s") then id = key; break end
                end
                if id then break end
            end
        end
        local role = id and rules.Characters[id][1] or nil
        if not role then
            local rawRole = tostring(metadata.ActorType or metadata.Role or info.SkinType or ""):lower()
            if rawRole == "killer" or any("as killer", "as a killer") then role = "Killer"
            elseif rawRole == "survivor" or any("as survivor", "as a survivor") then role = "Survivor" end
        end
        if not id and not role then
            local inferred = any("pizza", "rush hour") and "Elliot"
                or any("plasma beam", "forcefield", "spawn protection") and "Dusekkar"
                or any("sentry", "dispenser") and "Builderman"
                or any("tripwire", "tripmine", "subspace") and "Taph"
                or any("graffiti", "skateboard", "broadcast") and "Veeronica"
                or any("reroll", "coin flip") and "Chance"
                or any("bloxy cola") and "Noob"
            if inferred then id, role = inferred, "Survivor" end
        end
        local plan = {Id = id, Role = role, Description = tostring(description or ""), Action = "unknown"}
        plan.Chase = any("chased", "chase", "chasing", "pursued", "pursuit")
        plan.AllyChased = plan.Chase and any("another survivor", "other survivor", "teammate", "ally", "allies", "someone else")
        plan.Behind = any("behind", "backstab", "backstabs", "backstabbing")
        plan.Finisher = any("kill", "kills", "eliminate", "eliminations", "elimination", "finish off", "defeat")
        plan.SameRound = any("same match", "one match", "single match", "same round", "one round", "single round")
        plan.Airborne = any("airborne", "from above", "midair", "mid air")
        plan.FullCharge = any("fully charged", "full charge", "maximum charge", "max charge")
        plan.Ally = any("teammate", "teammates", "ally", "allies", "other survivors", "another survivor")
        plan.NeedInjured = any("heal", "healing", "heals", "restore health") and not any("overheal", "maximum health", "max health", "max hp")
        local percent = text:match("below%s+(%d+)%s*%%") or text:match("under%s+(%d+)%s*%%")
            or text:match("less than%s+(%d+)%s*%%") or text:match("(%d+)%s*%%%s+health or less")
        if percent then plan.HealthBelow = math.max(0, math.min(1, tonumber(percent) / 100))
        elseif any("half health", "half hp") then plan.HealthBelow = 0.5 end
        local distance = text:match("at least%s+(%d+)%s+studs") or text:match("over%s+(%d+)%s+studs away")
            or text:match("from%s+(%d+)%+?%s+studs away")
        if distance then plan.MinDistance = tonumber(distance) end
        local remaining = text:match("less than%s+(%d+)%s+seconds?%s+remain") or text:match("under%s+(%d+)%s+seconds?%s+remain")
        if remaining then plan.RemainingMax = tonumber(remaining) end
        local early = text:match("within the first%s+(%d+)%s+seconds") or text:match("in the first%s+(%d+)%s+seconds")
        if early then plan.EarlySeconds = tonumber(early) end
        for victim, entry in pairs(rules.Characters) do
            if victim ~= id and (has("against " .. entry[2]) or has("eliminate " .. entry[2]) or has("kill " .. entry[2])) then
                plan.Victim = victim
            end
        end
        for _, spec in ipairs(rules.Abilities[id] or {}) do
            for i = 2, #spec do
                if has(spec[i]) then plan.Ability = spec[1]; break end
            end
            if plan.Ability then break end
        end
        if id == "Veeronica" then
            if any("bump", "bumps", "bumping", "bumper", "collide") then plan.Action, plan.Ability = "bump", "Sk8"
            elseif any("phase", "phases", "phasing") then plan.Action, plan.Ability = "phase", "Sk8"
            elseif any("trick", "tricks", "wall trick", "mobile") then plan.Action, plan.Ability = "tricks", "Sk8"
            elseif any("graffiti", "vandalism", "spray") then plan.Action, plan.Ability = "graffiti", "Vandalism" end
        end
        if plan.Action == "unknown" then
            if plan.Ability == "ThrowPizza" then plan.Action = "pizza"
            elseif plan.Ability == "Reroll" then plan.Action = "reroll"
            elseif plan.Ability == "PlasmaBeam" then
                plan.Action = (any("both", "same beam", "single beam", "one plasma beam") and any("survivor", "survivors", "ally", "teammate") and any("killer", "killers")) and "beam_pair" or "beam"
                plan.Ally = plan.Ally or (any("survivor", "survivors", "overheal", "boost") and not any("killer", "killers"))
            elseif plan.Ability == "SpawnProtection" then plan.Action, plan.Ally = "shield", true
            elseif plan.Ability == "Sentry" then plan.Action = "sentry"
            elseif plan.Ability == "Dispenser" then plan.Action, plan.Ally = "dispenser", true
            elseif plan.Ability == "Crystal" then
                plan.Action = "crystal"
                plan.Ally = plan.Ally or any("purified", "purify") or (any("survivor", "survivors") and not any("killer", "killers"))
            elseif plan.Ability == "Block" or plan.Ability == "Punch" then
                plan.Action = any("parry", "parries") and "parry" or plan.Ability == "Block" and "block" or "attack"
            elseif plan.Ability == "Tripwire" then plan.Action = "tripwire"
            elseif plan.Ability == "SubspaceTripmine" then plan.Action = "tripmine"
            elseif plan.Ability == "BloxyCola" and plan.Chase then plan.Action = "cola_chase"
            elseif plan.Ability and plan.AllyChased and any("stun", "stuns", "stunning") then plan.Action = "protect_stun"
            elseif plan.Ability then plan.Action = "ability"
            elseif any("generator", "generators", "puzzle", "puzzles", "repair") then plan.Action = "generators"
            elseif any("pumpkin", "pumpkins") then plan.Action = "pumpkins"
            elseif any("candy", "candies") then plan.Action = "candy"
            elseif any("item", "items", "medkit", "medkits", "gear", "gears") then plan.Action = "items"
            elseif any("survive", "win", "wins", "round", "rounds", "match", "matches", "kill", "kills", "damage", "walk", "run", "sprint", "distance", "studs") then plan.Action = "normal" end
        end
        if not id and plan.Action == "normal" and plan.Finisher then plan.Role = role or "Killer" end
        local portraitKey, exact = rules.ExactPortrait(description, metadata, info)
        if exact then
            for key, value in pairs(exact) do
                if value == false then plan[key] = nil else plan[key] = value end
            end
            plan.PortraitKey = portraitKey
        end
        plan.Recognized = plan.Action ~= "unknown" and text ~= "" and not text:find("???", 1, true)
        return plan
    end
    function rules.CategoryEnabled(settings, category)
        return category == "Portrait" and settings.FocusHalloweenTiers == true
            or category == "General" and settings.AutoHalloweenGeneralQuests == true
    end
    function rules.Incomplete(quest, objective)
        if type(quest) ~= "table" or type(objective) ~= "table" or quest.Completed == true
            or quest.Status == "Completed" or quest.Status == "Skipped" or quest.Status == "Locked"
            or quest.Status == "Expired" or quest.Status == "Failed" or quest.Status == "Claimed" or quest.Active == false then return false end
        local goal, progress = tonumber(objective.Target), tonumber(objective.Current)
        return goal ~= nil and goal > 0 and goal < math.huge and (progress or 0) < goal
    end
    return rules
end)()


do
    local rules = HalloweenQuestRules
    local function flat(v) return Vector3.new(v.X, 0, v.Z) end
    local function unit(v, fallback) return v.Magnitude > 0.001 and v.Unit or fallback or Vector3.new(1, 0, 0) end
    local function body(model)
        if not model or not model.Parent then return nil end
        local h = model:FindFirstChildOfClass("Humanoid")
        local r = model:FindFirstChild("HumanoidRootPart") or model.PrimaryPart
        if r and h and h.Health > 0 then return r, h end
    end
    local function actorId(actor) return actor and rules.Character(actor.ActorName) end
    local function charges(ability)
        return math.max(0, tonumber(ability and (ability.CurrentCharges or ability.Charges)) or 0)
    end
    local function field(cfg, name, suffix, fallback)
        local group = cfg and cfg[name]
        local value = cfg and cfg[name .. suffix] or type(group) == "table" and group[suffix]
        return type(value) == "number" and value or fallback
    end
    local function currentTask(self, s)
        local seasonal = self.ctx.getSeasonal and self.ctx.getSeasonal()
        if not seasonal or type(seasonal.GetQuestTasks) ~= "function" then return nil end
        local id = actorId(s.actor or self:GetActor())
        local best
        for _, quest in ipairs(seasonal:GetQuestTasks()) do
            if (not quest.Role or quest.Role == s.role) and (not quest.Id or quest.Id == id) then
                if not best or quest.Priority > best.Priority
                    or quest.Priority == best.Priority and self.eventTask and quest.Key == self.eventTask.Key then best = quest end
            end
        end
        return best
    end
    function Ability:_QuestStatus(quest, message)
        local seasonal = self.ctx.getSeasonal and self.ctx.getSeasonal()
        if not seasonal or not seasonal.SetQuestStatus then return end
        if not quest then seasonal:SetQuestStatus(message or ""); return end
        seasonal:SetQuestStatus(string.lower(quest.Category .. " | " .. quest.Description)
            .. " (" .. tostring(quest.Current) .. "/" .. tostring(quest.Target) .. ")\n" .. tostring(message or ""))
    end
    function Ability:_QuestDamage(actor, ability)
        local cfg = actor.Config or {}
        if ability == "Behead" and self._PaceActive and self:_PaceActive(actor) then return tonumber(cfg.EnragedBeheadDamage) end
        return field(cfg, ability, "Damage", nil)
    end
    function Ability:PrepareEventSense(s)
        self.eventSense = s
        local quest = currentTask(self, s)
        if not quest or not self.eventTask or self.eventTask.Key ~= quest.Key then
            self.eventPlan, self.eventShield, self.eventAllowedCast = nil, nil, nil
        end
        self.eventTask = quest
        if not quest then
            self:_QuestStatus(nil, "")
            return
        end
        if not quest.Recognized then
            self:_QuestStatus(quest, "requirement not recognized; normal play continues")
            return
        end
        self:_QuestStatus(quest, "looking for a valid quest opportunity")
        if s.role ~= "Killer" or not s.root or not s.actor or (not quest.Victim and not quest.Finisher) then return end
        local damage = quest.Ability and self:_QuestDamage(s.actor, quest.Ability)
        local best, bestRoot, bestDistance, bestScore
        for _, model in ipairs(s.survivors or {}) do
            local r, h = body(model)
            local other = r and self:GetActor(model)
            if r and (not quest.Victim or actorId(other) == quest.Victim) then
                local distance = (r.Position - s.root.Position).Magnitude
                if distance <= 120 and self:LOS(s.root, r) then
                    local score = distance + math.min(h.Health, 150) * 0.08 - (damage and h.Health <= damage and 20 or 0)
                    if not bestScore or score < bestScore then best, bestRoot, bestDistance, bestScore = model, r, distance, score end
                end
            end
        end
        if best then s.targetModel, s.targetRoot, s.targetDistance = best, bestRoot, bestDistance end
    end
    function Ability:_QuestTiming(quest, s)
        if quest.RemainingMax then
            local timer = self.rs:FindFirstChild("RoundTimer")
            local remaining = timer and tonumber(timer:GetAttribute("TimeLeft"))
            if not remaining or remaining > quest.RemainingMax then return false, "waiting for the required round time" end
        end
        if quest.EarlySeconds then
            local seasonal = self.ctx.getSeasonal and self.ctx.getSeasonal()
            local age = seasonal and seasonal.GetRoundAge and seasonal:GetRoundAge()
            if not age then return false, "waiting for a round start to confirm this timing condition" end
            if age > quest.EarlySeconds then return false, "the early-round window ended; trying next round" end
        end
        return true
    end
    function Ability:_QuestChasing(killerRoot, survivorRoot)
        if not killerRoot or not survivorRoot or not self:LOS(killerRoot, survivorRoot) then return false end
        local delta = flat(survivorRoot.Position - killerRoot.Position)
        if delta.Magnitude < 0.1 or delta.Magnitude > 48 then return false end
        local heading = delta.Unit
        return flat(killerRoot.CFrame.LookVector):Dot(heading) > 0.35
            and flat(killerRoot.AssemblyLinearVelocity):Dot(heading) > 1.5
    end
    function Ability:_QuestAlly(s, quest, maxDistance, requirePressure)
        local best, scoreBest
        for _, model in ipairs(s.survivors or {}) do
            if model ~= s.character then
                local r, h = body(model)
                local other = r and self:GetActor(model)
                if r and (not quest.NeedInjured or h.Health < h.MaxHealth - 0.1) and (not quest.HealthBelow or h.Health / math.max(1, h.MaxHealth) < quest.HealthBelow)
                    and (quest.Action ~= "pizza" or (not other or other.ActorName ~= "Veeronica") and h.Health < h.MaxHealth - 1) then
                    local distance = (r.Position - s.root.Position).Magnitude
                    local pressured = self:_QuestChasing(s.killerRoot, r)
                    if distance <= maxDistance and (not requirePressure or pressured) then
                        local score = distance + h.Health / math.max(1, h.MaxHealth) * 12 - (pressured and 15 or 0)
                        if not scoreBest or score < scoreBest then best, scoreBest = r, score end
                    end
                end
            end
        end
        return best
    end
    function Ability:_QuestGround(s, point)
        local movement = self.ctx.getMovement and self.ctx.getMovement()
        if not movement then return nil end
        local params = movement:_rayParams(s.character)
        local hit = workspace:Raycast(point + Vector3.new(0, 3, 0), Vector3.new(0, -14, 0), params)
        if not movement:_safeSurface(hit) then return nil end
        local grounded = hit.Position + Vector3.new(0, movement:_standHeight(s.root, s.humanoid), 0)
        if math.abs(grounded.Y - s.root.Position.Y) > 5 then return nil end
        if not movement:_clearLine(s.root.Position, grounded, params) then return nil end
        return grounded
    end
    function Ability:_QuestMouse(target)
        if not target or not target.Parent then return false end
        if self.ctx.cameraAim then self.ctx.cameraAim(target, 0.4) end
        local camera = workspace.CurrentCamera
        if not camera then return false end
        local point, visible = camera:WorldToViewportPoint(target.Position)
        if not visible or point.Z <= 0 then return false end
        local position = Vector2.new(point.X, point.Y)
        local input = self.ctx.input
        if input and input.virtual then pcall(function() input.virtual:SendMousePosition(position) end)
        elseif input and input.manager then pcall(function() input.manager:SendMouseMoveEvent(position.X, position.Y, game) end) end
        return self:CanShield(target, (self:GetActor() or {}).Config or {})
    end
    function Ability:_QuestBeamPair(s, actor)
        if not s.killerRoot then return nil end
        local cfg, own = actor.Config or {}, s.root.Position
        local reach = tonumber(cfg.PlasmaBeamHitboxRange) or 75
        local thickness = math.max(0.75, (tonumber(cfg.PlasmaBeamHitboxSize) or 2.5) * 0.5)
        local killer = s.killerRoot
        local kp = self:Predict(killer, 200, 0.35) or killer.Position
        local best
        for _, model in ipairs(s.survivors or {}) do
            if model ~= s.character then
                local ally = body(model)
                if ally and (ally.Position - own).Magnitude < reach then
                    local ap = self:Predict(ally, 200, 0.35) or ally.Position
                    local far = (kp - own).Magnitude > (ap - own).Magnitude and kp or ap
                    local axis = unit(far - own)
                    local da, dk = (ap - own):Dot(axis), (kp - own):Dot(axis)
                    local aligned = da > 1 and dk > 1 and da < reach and dk < reach
                        and ((ap - own) - axis * da).Magnitude <= thickness
                        and ((kp - own) - axis * dk).Magnitude <= thickness
                    if aligned and self:LOS(s.root, ally) and self:LOS(s.root, killer) then
                        return {target = killer, ally = ally, point = far, ready = true}
                    end
                    local gap = flat(ap - kp)
                    if gap.Magnitude > 4 and gap.Magnitude < reach - 12 then
                        local candidate = ap + gap.Unit * 12
                        if (candidate - kp).Magnitude >= 22 and (candidate - own).Magnitude <= 45 then
                            local ground = self:_QuestGround(s, candidate)
                            if ground and (not best or (ground - own).Magnitude < (best.goal - own).Magnitude) then
                                best = {target = killer, ally = ally, goal = ground, ready = false}
                            end
                        end
                    end
                end
            end
        end
        return best
    end
    function Ability:_QuestPlan(s, actor)
        local quest = self.eventTask
        if not quest or not quest.Recognized or s.role == "Lobby" or not s.root or not s.humanoid then return nil end
        local settings = self.ctx.settings or {}
        if not rules.CategoryEnabled(settings, quest.Category) then return nil end
        local timed, reason = self:_QuestTiming(quest, s)
        if not timed then self:_QuestStatus(quest, reason); return nil end
        local plan = {task = quest, actor = actor, time = s.now or os.clock(), ability = quest.Ability, ready = false}
        local dangerous = s.evading or s.incomingAttack or s.damaged or s.selfCornered
            or s.humanoid.Health / math.max(1, s.humanoid.MaxHealth) < 0.38
        local distance = s.role == "Killer" and s.targetDistance or s.killerDistance
        distance = distance or math.huge
        local function approach(point, range, label, priority)
            if not point or dangerous or s.movementLocked then return end
            local goal = self:_QuestGround(s, point)
            if goal then plan.intent = {kind = "approach", goal = goal, sprint = (goal - s.root.Position).Magnitude > 15,
                arrival = range or 2, priority = priority or 88, label = label or "halloween quest positioning", expires = plan.time + 0.4} end
        end
        local action, cfg = quest.Action, actor.Config or {}
        if action == "cola_chase" then
            plan.ready = self:_QuestChasing(s.killerRoot, s.root) and distance >= 14 and not s.incomingAttack
        elseif action == "pizza" or action == "shield" or action == "beam" and quest.Ally or action == "crystal" and quest.Ally
            or quest.Ability == "Pulse" or quest.Ability == "Inspiration" then
            local pressure = quest.AllyChased or action == "shield" and rules.Has(quest.Description, "damage")
            local ally = self:_QuestAlly(s, quest, 125, pressure)
            plan.target = ally
            if ally and not dangerous then
                local range = action == "pizza" and 18 or action == "shield" and (cfg.SpawnProtectionEffectMaxDistance or 95)
                    or action == "beam" and (cfg.PlasmaBeamHitboxRange or 75) or 35
                if quest.Ability == "Pulse" or quest.Ability == "Inspiration" then
                    local data = cfg[quest.Ability == "Pulse" and "SonicPulse" or "Inspiration"] or {}
                    range = type(data.Radius) == "table" and tonumber(data.Radius[1]) or tonumber(data.Radius) or 14
                    range = math.max(3, range - 2)
                end
                local near = (ally.Position - s.root.Position).Magnitude
                plan.ready = near <= range and self:LOS(s.root, ally) and distance > (action == "shield" and 16 or 24)
                if action == "shield" and plan.ready then plan.ready = self:_QuestMouse(ally) end
                if action == "crystal" then
                    local crystal = cfg.Crystal or {}
                    plan.hold = (crystal.ChannelTime or 0.2) + (quest.FullCharge and (crystal.MaxChargeTime or 2) or 0.8) + 0.1
                end
                if not plan.ready and distance > 30 and near > range * 0.85 then
                    local offset = unit(flat(s.root.Position - ally.Position)) * math.min(10, range * 0.5)
                    approach(ally.Position + offset, 2, "approaching quest teammate")
                end
            end
        elseif action == "beam_pair" then
            if not dangerous and distance > 18 then
                local pair = self:_QuestBeamPair(s, actor)
                if pair then
                    plan.target, plan.point, plan.ready = pair.target, pair.point, pair.ready
                    if pair.goal then approach(pair.goal, 1, "lining up survivor and killer for one beam") end
                end
            end
        elseif action == "reroll" then
            if not dangerous and distance > 45 then
                local ability = self:Abilities(actor).Reroll
                plan.ability = charges(ability) >= 3 and "Reroll" or "CoinFlip"
                plan.ready = true
            end
        elseif action == "protect_stun" then
            local ally = self:_QuestAlly(s, quest, 65, true)
            local killer = s.killerRoot
            if ally and killer and not dangerous and not self:_QuestChasing(killer, s.root) then
                plan.target = killer
                plan.ready = distance <= 10.5 and self:LOS(s.root, killer)
                if not plan.ready and distance <= 50 and self:Ready(actor, quest.Ability, plan.time) then
                    local direction = unit(flat(ally.Position - killer.Position))
                    approach(killer.Position - direction * 8, 1.5, "protecting a chased teammate")
                end
            end
        elseif action == "sentry" or action == "dispenser" then
            local existing = actor.Buildings and actor.Buildings[plan.ability]
            local built = existing and existing.Parent and existing:FindFirstChildOfClass("Humanoid")
            plan.ready = not dangerous and distance > 55 and not (built and built.Health > 0)
                and plan.time >= (self.eventConstructionUntil or 0) and actor.CanPlace ~= false
            if existing and existing.Parent then self:_QuestStatus(quest, "keeping the existing building active") end
        elseif action == "tripmine" then
            plan.ready = not dangerous and distance > 60
        elseif action == "tripwire" or action == "graffiti" or action == "bump" or action == "phase" or action == "tricks" then
            plan.native = true
        elseif action == "block" or action == "parry" then
            plan.native = true
        elseif plan.ability then
            local target = s.role == "Killer" and s.targetRoot or s.killerRoot
            local aim = {Slash = 10.5, Behead = 9, GashingWound = 6.5, Dagger = 8, Axe = 9, Punch = 10,
                Charge = 20, Shoot = math.min(80, cfg.ShootHitboxRange or 90), PlasmaBeam = cfg.PlasmaBeamHitboxRange or 75,
                Crystal = 90, CorruptNature = 110, WalkspeedOverride = 75, Entanglement = 110, MassInfection = 80,
                CorruptEnergy = 60, DigitalFootprint = 35, Bats = 90, Uppercut = 25, Spire = 35,
                DemonicPursuit = 90, InfernalCry = 30, Grab = 55, Sow = 55, Blossom = 35}
            local range = aim[plan.ability]
            local selfish = {FriedChicken = true, ActivateBattery = true, Ghostburger = true, SlateskinPotion = true,
                BloxyCola = true, Clone = true, c00lgui = true, CoinFlip = true, HatFix = true, Ritual = true, Pray = true,
                RejuvenateTheRotten = true, UnstableEye = true, ["404Error"] = true, PizzaDelivery = true, Unravel = true, BloodHunt = true}
            if range and target and self:LOS(s.root, target) then
                plan.target = target
                plan.ready = distance <= range and not self:IsBlocking(target.Parent)
                if quest.Victim and actorId(self:GetActor(target.Parent)) ~= quest.Victim then plan.ready = false end
                if quest.MinDistance and distance < quest.MinDistance + 3 then
                    plan.ready = false
                    if not dangerous then
                        approach(target.Position + unit(flat(s.root.Position - target.Position)) * (quest.MinDistance + 9), 2, "keeping quest attack distance", 92)
                    end
                end
                if quest.Behind then
                    local delta = flat(s.root.Position - target.Position)
                    plan.ready = plan.ready and delta.Magnitude > 0.1 and delta.Unit:Dot(unit(flat(target.CFrame.LookVector))) < -0.3
                    if not plan.ready and not dangerous and distance < 35 then
                        approach(target.Position - unit(flat(target.CFrame.LookVector)) * 6, 1, "lining up a backstab")
                    end
                end
                if plan.ability == "Shoot" and charges(self:Abilities(actor).Shoot) < 3 then
                    plan.target, plan.ability, plan.ready = nil, "CoinFlip", not dangerous and distance > 35
                elseif plan.ability == "DemonicPursuit" then
                    plan.hold = cfg.PursuitHold and cfg.PursuitHold.Max or 1.25
                elseif plan.ability == "Crystal" then
                    plan.hold = field(cfg, "Crystal", "MaxChargeTime", 2) + field(cfg, "Crystal", "ChannelTime", 0.2) + 0.1
                end
                if quest.Airborne and s.humanoid.FloorMaterial ~= Enum.Material.Air then
                    plan.ready = false
                    if actor.ActorName == "Nosferatu" and distance > 25 and distance < 85
                        and not (actor.State and actor.State.InFlight) then plan.ability, plan.ready = "Ascent", true end
                end
                if s.role == "Survivor" and dangerous and plan.ability ~= "Punch" and plan.ability ~= "Slash" and plan.ability ~= "Axe" then plan.ready = false end
            elseif plan.ability == "Ascent" and actor.ActorName == "Nosferatu" then
                plan.target, plan.ready = target, target ~= nil and distance > 25 and distance < 85 and self:LOS(s.root, target)
            elseif selfish[plan.ability] then
                plan.ready = not dangerous and (s.role == "Killer" or distance > 55)
                if plan.ability == "HatFix" and actor.ActorName == "Chance" then
                    local count = charges(self:Abilities(actor).HatFix)
                    plan.ability = count >= 3 and "HatFix" or "CoinFlip"
                elseif plan.ability == "Pray" then plan.hold = math.min(10, tonumber(cfg.PrayFullConversionTime) or 10) end
            end
        end
        if self.eventShield and plan.time < self.eventShield.expires and not dangerous and self.eventShield.target.Parent then
            self:_QuestMouse(self.eventShield.target)
            plan.ready = false
            plan.shieldActive = true
        else self.eventShield = nil end
        self.eventPlan = plan
        return plan
    end
    local oldTactical = Ability.GetTacticalIntent
    function Ability:GetTacticalIntent(s)
        local native = oldTactical(self, s)
        if native and (native.priority or 0) >= 100 then return native end
        local actor = s.actor or self:GetActor()
        if actor and actor.ActorName == "Veeronica" and self._VeerIntent then
            local intent = self:_VeerIntent(s, actor)
            if intent then return intent end
        end
        local plan = actor and self:_QuestPlan(s, actor)
        return plan and plan.intent or native
    end
    Ability.GetCombatIntent = Ability.GetTacticalIntent
    function Ability:_EventAct(s, actor)
        local plan = self.eventPlan
        if not plan or plan.time ~= (s.now or os.clock()) then plan = self:_QuestPlan(s, actor) end
        if not plan or not plan.task or plan.native then return false end
        local quest = plan.task
        if plan.shieldActive then return true end
        if not plan.ready or not plan.ability then
            if quest.Action ~= "sentry" and quest.Action ~= "dispenser" then
                self:_QuestStatus(quest, quest.Action == "unknown" and "requirement not recognized; normal play continues" or "waiting for the required target or condition")
            end
            return false
        end
        if not self:Ready(actor, plan.ability, s.now or os.clock()) then return false end
        if plan.point then
            self:AimPoint(plan.point, 0.75)
            self:_TrackAttackPoint(plan.point, 0.75)
            if self.ctx.cameraAim then self.ctx.cameraAim(plan.point, 0.75) end
        end
        self.eventAllowedCast = plan
        local aimTarget = plan.target
        if plan.point then aimTarget = nil end
        local ok, accepted = pcall(self.Use, self, actor, plan.ability, s, aimTarget, plan.hold)
        self.eventAllowedCast = nil
        if not ok or not accepted then return false end
        if plan.point then self.nextAction = math.max(self.nextAction or 0, os.clock() + 0.75) end
        if quest.Action == "shield" then self.eventShield = {target = plan.target, expires = os.clock() + (actor.Config.SpawnProtectionMaxDuration or 3.5)} end
        if quest.Action == "sentry" or quest.Action == "dispenser" then self.eventConstructionUntil = os.clock() + field(actor.Config, plan.ability, "ConstructionDuration", 6) + 1 end
        self:_QuestStatus(quest, "used " .. plan.ability:lower() .. "; waiting for server progress")
        return true
    end
    function Ability:_EventAirborne(s, actor)
        local quest = self.eventTask
        if not quest or not quest.Airborne or actor.ActorName ~= "Nosferatu"
            or not HalloweenQuestRules.CategoryEnabled(self.ctx.settings or {}, quest.Category)
            or not actor.State or not actor.State.InFlight
            or (quest.Ability ~= "Uppercut" and quest.Ability ~= "Spire" and quest.Ability ~= "Bats") then return false end
        local now = s.now or os.clock()
        self.flightBegan = self.flightBegan or now
        if now - self.flightBegan < 0.5 or now < (self.nextAction or 0) or not s.targetRoot then return true end
        if self:Ready(actor, quest.Ability, now) and self:LOS(s.root, s.targetRoot) then
            self.eventAllowedCast = {task = quest}
            local ok, accepted = pcall(self.Use, self, actor, quest.Ability, s, s.targetRoot)
            self.eventAllowedCast = nil
            if ok and accepted then self:_QuestStatus(quest, "used the airborne ability; waiting for server progress") end
        end
        return true
    end
    local oldUse = Ability.Use
    function Ability:Use(actor, name, sense, target, hold, gap, speed)
        local quest = self.eventTask
        local active = quest and rules.CategoryEnabled(self.ctx.settings or {}, quest.Category)
        if active and quest.Recognized and not self.eventAllowedCast and actorId(actor) == actorId((sense or {}).actor or actor) then
            local emergency = sense and (sense.incomingAttack or sense.damaged or sense.humanoid and sense.humanoid.Health < sense.humanoid.MaxHealth * 0.35)
            local control = {pizza = true, beam_pair = true, shield = true, protect_stun = true, cola_chase = true, crystal = true,
                sentry = true, dispenser = true, reroll = true}
            if control[quest.Action] and name == quest.Ability and not emergency then return false end
            if quest.Action == "reroll" and (name == "Shoot" or name == "HatFix") and not emergency then return false end
            if quest.Finisher and quest.Ability and name ~= quest.Ability and target and sense and sense.role == "Killer" and not emergency then
                local _, h = body(target.Parent)
                local damage = self:_QuestDamage(actor, quest.Ability)
                local main = self:Abilities(actor)[name]
                if h and damage and h.Health <= damage and main and main.KeybindType == "MainAbility" then return false end
            end
            if name == quest.Ability and target and not emergency then
                if quest.Victim and actorId(self:GetActor(target.Parent)) ~= quest.Victim then return false end
                if quest.MinDistance and sense and sense.root and (target.Position - sense.root.Position).Magnitude < quest.MinDistance then return false end
            end
            if quest.Behind and name == quest.Ability and target and not emergency then
                local delta = flat(sense.root.Position - target.Position)
                if delta.Magnitude < 0.1 or delta.Unit:Dot(unit(flat(target.CFrame.LookVector))) >= -0.3 then return false end
            end
        end
        return oldUse(self, actor, name, sense, target, hold, gap, speed)
    end
    local oldSequence = Ability._PlanSequence
    function Ability:_PlanSequence(s)
        local quest = self.eventTask
        if not self.sequence and quest and rules.CategoryEnabled(self.ctx.settings or {}, quest.Category) then
            local actor = s.actor or self:GetActor()
            if actor and actor.ActorName == "Taph" and quest.Ability and quest.Ability ~= "Tripwire" then return nil end
        end
        return oldSequence(self, s)
    end
    local oldReset = Ability.Reset
    function Ability:Reset()
        oldReset(self)
        self.eventTask, self.eventSense, self.eventPlan, self.eventAllowedCast, self.eventShield, self.eventConstructionUntil = nil, nil, nil, nil, nil, nil
    end
end


do
    local function flat(v) return Vector3.new(v.X, 0, v.Z) end
    local function unit(v, fallback) return v.Magnitude > 0.001 and v.Unit or fallback or Vector3.new(1, 0, 0) end
    local function rotate(v, angle)
        return Vector3.new(v.X * math.cos(angle) - v.Z * math.sin(angle), 0, v.X * math.sin(angle) + v.Z * math.cos(angle))
    end
    local function liveRoot(actor)
        return actor and actor.Rig and actor.Rig.Parent and (actor.Rig:FindFirstChild("HumanoidRootPart") or actor.Rig.PrimaryPart)
    end
    function Ability:_VeerModes(actor)
        local modes = {phase = 1, bumper = 2, mobile = 3}
        for index, entry in ipairs(actor.Config and actor.Config.BroadcastTypeData or {}) do
            local name = tostring(entry.Name or ""):lower()
            if name:find("phase", 1, true) then modes.phase = index
            elseif name:find("bump", 1, true) then modes.bumper = index
            elseif name:find("mobile", 1, true) then modes.mobile = index end
        end
        return modes
    end
    function Ability:_VeerBumpReady(actor, now)
        local record = actor.Meta and actor.Meta.LastBumperGlobal
        if type(record) == "table" then
            local began, duration = tonumber(record[1]), tonumber(record[2])
            if began and duration and now - began < duration then return false end
        end
        return true
    end
    function Ability:_VeerQuest(s)
        local quest = self.eventTask
        if quest and HalloweenQuestRules.CategoryEnabled(self.ctx.settings or {}, quest.Category)
            and (quest.Action == "bump" or quest.Action == "phase" or quest.Action == "tricks") then return quest end
        return nil
    end
    function Ability:_VeerChooseMode(s, actor)
        local modes, quest = self:_VeerModes(actor), self:_VeerQuest(s)
        local now = s.now or os.clock()
        if quest then
            if quest.Action == "bump" and self:_VeerBumpReady(actor, now) then return modes.bumper end
            if quest.Action == "phase" then return modes.phase end
            if quest.Action == "tricks" then return modes.mobile end
        end
        local root = s.root
        local distance = s.killerDistance or math.huge
        if root and s.killerRoot and distance < 30 and self:LOS(root, s.killerRoot) then
            local toward = unit(flat(s.killerRoot.Position - root.Position))
            local movement = self.ctx.getMovement and self.ctx.getMovement()
            local route = movement and movement.goal and unit(flat(movement.goal - root.Position)) or -toward
            if route:Dot(toward) > 0.35 then return modes.phase end
            if distance > 11 and distance < 24 and not s.incomingAttack and not s.damaged
                and s.humanoid.Health >= s.humanoid.MaxHealth * 0.6 and self:_VeerBumpReady(actor, now)
                and unit(flat(root.CFrame.LookVector)):Dot(toward) > 0.65 then return modes.bumper end
        end
        return modes.mobile
    end
    function Ability:_VeerWantsSkate(s, actor)
        if self.ctx.settings and self.ctx.settings.CharacterCombos == false then return false end
        if not s.root or not s.humanoid or s.humanoid.Health <= 0 then return false end
        local quest = self:_VeerQuest(s)
        if s.fleeing then return true end
        if not quest or s.damaged or s.incomingAttack or s.humanoid.Health < s.humanoid.MaxHealth * 0.4 then return false end
        if quest.Action == "tricks" then return true end
        if not s.killerRoot or (s.killerDistance or math.huge) > 55 or (s.killerDistance or 0) < 8 or not self:LOS(s.root, s.killerRoot) then return false end
        return quest.Action ~= "bump" or self:_VeerBumpReady(actor, s.now or os.clock())
    end
    function Ability:_VeerWallGoal(s, actor)
        if (s.killerDistance or math.huge) < 30 or s.incomingAttack then return nil end
        local now = os.clock()
        if now >= (self.veerWallAt or 0) then
            self.veerWallAt = now + 0.65
            self.veerWall = self:_FindWall(s, 18)
        end
        local wall = self.veerWall
        if not wall then return nil end
        local normal = unit(flat(wall.normal))
        local tangent = normal:Cross(Vector3.new(0, 1, 0))
        if tangent:Dot(unit(flat(s.root.CFrame.LookVector))) < 0 then tangent = -tangent end
        return self:_QuestGround(s, wall.position + normal * 2.7 + tangent * 14)
    end
    function Ability:_VeerInitialGoal(s, actor, mode)
        local modes, root = self:_VeerModes(actor), s.root
        local target = s.killerRoot
        local quest = self:_VeerQuest(s)
        if mode == modes.mobile and quest and quest.Action == "tricks" then
            local wallGoal = self:_VeerWallGoal(s, actor)
            if wallGoal then return wallGoal end
        end
        if target and target.Parent and (mode == modes.bumper or mode == modes.phase) and (s.killerDistance or math.huge) < 60 then
            local delta = flat(target.Position - root.Position)
            if delta.Magnitude > 0.1 then
                local speed = math.max(18, s.humanoid.WalkSpeed or 12, flat(root.AssemblyLinearVelocity).Magnitude)
                local point = target.Position + flat(target.AssemblyLinearVelocity) * math.min(0.6, delta.Magnitude / speed)
                return Vector3.new(point.X, root.Position.Y, point.Z) + unit(flat(point - root.Position)) * 12
            end
        end
        local movement = self.ctx.getMovement and self.ctx.getMovement()
        if movement and movement.route and movement.route[movement.routeIndex] then
            local point = movement.route[movement.routeIndex].Position
            if flat(point - root.Position).Magnitude > 6 then return point end
        end
        if movement and movement.goal and flat(movement.goal - root.Position).Magnitude > 8 then return movement.goal end
        local away = target and flat(root.Position - target.Position) or flat(root.CFrame.LookVector)
        return root.Position + unit(away, unit(flat(root.CFrame.LookVector))) * 35
    end
    function Ability:_VeerSelectChannel(s, actor, wanted)
        local now, current = s.now or os.clock(), actor.Meta and actor.Meta.CurrentChannel
        if current == wanted then self.veerChannelPending = nil; return true end
        if actor.State and actor.State.isSkating then return false end
        local pending = self.veerChannelPending
        if pending and pending.actor == actor and pending.channel == current and now < pending.untilTime then return false end
        if now < (self.nextVeerChannel or 0) or not self:Ready(actor, "Broadcast", now) then return false end
        if self:Use(actor, "Broadcast", s, nil, nil, 0.65) then
            self.veerChannelPending = {actor = actor, channel = current, untilTime = now + 1.5}
            self.nextVeerChannel = now + 0.65
        end
        return false
    end
    function Ability:_VeerIntent(s, actor)
        if self.ctx.settings and self.ctx.settings.CharacterCombos == false then return nil end
        if actor.State and actor.State.isSkating then
            local point = self:_VeerSteer(s, actor)
            if point then return {kind = "approach", goal = point, cameraTarget = point, sprint = true,
                arrival = 2, label = self.veerLabel or "skating", priority = 95, expires = (s.now or os.clock()) + 0.5} end
            return nil
        end
        self.veerRide, self.veerSteerCacheAt = nil, 0
        if not self:_VeerWantsSkate(s, actor) then return nil end
        local inZone = actor.State and (actor.State.InZone or actor.State.ClosestSpray)
        if inZone then
            local mode = self:_VeerChooseMode(s, actor)
            local goal = self:_VeerInitialGoal(s, actor, mode)
            if goal then return {kind = "hold", hold = true, goal = s.root.Position, faceTarget = goal, cameraTarget = goal, sprint = false,
                arrival = 1, label = "preparing broadcast / skate", priority = 95, expires = (s.now or os.clock()) + 0.5} end
        end
        local best, score
        for _, spray in ipairs(self:GetGraffiti(actor)) do
            if spray.complete and spray.point then
                local delta = flat(s.root.Position - spray.point)
                local point = spray.point + unit(delta) * 5
                if (point - s.root.Position).Magnitude < 100 and (not s.killerRoot or (point - s.killerRoot.Position).Magnitude > 18) then
                    local ground = self:_QuestGround(s, point)
                    local d = ground and (ground - s.root.Position).Magnitude
                    if d and (not score or d < score) then best, score = ground, d end
                end
            end
        end
        if best then return {kind = "approach", goal = best, sprint = true, arrival = 2,
            label = "returning to graffiti to start the right skate mode", priority = 90, expires = (s.now or os.clock()) + 0.5} end
        return nil
    end
    function Ability:_VeerAction(s, actor)
        if not self:_VeerWantsSkate(s, actor) or actor.State and actor.State.isSkating then return false end
        if not actor.State or not (actor.State.InZone or actor.State.ClosestSpray) then return false end
        local stamina = tonumber(s.stamina) or (self.sprinting and tonumber(self.sprinting.Stamina)) or 0
        if stamina < (s.fleeing and 12 or 35) or not self:_NativeControls(actor) then return false end
        local mode = self:_VeerChooseMode(s, actor)
        if not self:_VeerSelectChannel(s, actor, mode) then
            self.veerLabel = "waiting for broadcast channel confirmation"
            return true
        end
        local goal = self:_VeerInitialGoal(s, actor, mode)
        if not goal then return false end
        local direction = unit(flat(goal - s.root.Position))
        local params = self:_PredictionParams(actor, s.killerRoot)
        local hit, valid = self:_DashCast(s.root.Position, s.root.Position + direction * 7, s.root, params)
        if not valid or hit then return false end
        if self.ctx.face then self.ctx.face(s.root.Position + direction * 15, 0.4) end
        if self.ctx.cameraAim then self.ctx.cameraAim(s.root.Position + direction * 25, 0.4) end
        if unit(flat(s.root.CFrame.LookVector)):Dot(direction) < 0.8 then return true end
        if not self:Ready(actor, "Sk8", s.now or os.clock()) then return false end
        if self:Use(actor, "Sk8", s, nil, nil, 1) then
            self.veerLaunch = {actor = actor, mode = mode, at = os.clock()}
            self.veerRide = nil
            self.nativeSteerGoal = goal
            return true
        end
        return false
    end
    function Ability:_VeerStop(actor, now)
        if self.stoppingSkate or not actor.State or not actor.State.isSkating then return end
        local ride = self.veerRide
        if ride and now - ride.started < 0.65 then return end
        actor.HeldAbilities = actor.HeldAbilities or {}
        actor.HeldAbilities.Sk8 = true
        self.stoppingSkate = true
    end
    function Ability:_VeerArc(s, actor, desired, now, params, maximumDistance)
        local root, humanoid, cfg = s.root, s.humanoid, actor.Config or {}
        local velocity = flat(root.AssemblyLinearVelocity)
        local heading = unit(velocity, unit(flat(root.CFrame.LookVector)))
        local speed = math.max(14, velocity.Magnitude, humanoid.WalkSpeed or 12)
        local ride, modes = self.veerRide, self:_VeerModes(actor)
        local rate = tonumber(cfg.Sk8TurnControl) or 0.65
        local airborne = humanoid.FloorMaterial == Enum.Material.Air
        if airborne and ride and ride.lastTrickAt and now - ride.lastTrickAt < 3 then
            rate = rate + (tonumber(cfg.Sk8TrickTurnControl) or 50)
        elseif ride and ride.mode == modes.mobile and ride.landedAt then
            local duration = math.max(0.1, tonumber(cfg[actor.State.InZone and "Sk8TonyChargedTurnDuration" or "Sk8TonyTurnDuration"]) or 2)
            rate = rate + (tonumber(cfg.Sk8TrickTurnControl) or 50) * math.clamp(1 - (now - ride.landedAt) / duration, 0, 1)
        end
        local point, traveled = root.Position, 0
        local movement = self.ctx.getMovement and self.ctx.getMovement()
        local step, horizon = 0.06, math.clamp(0.65 + speed / 140, 0.75, 1.05)
        local limit = math.max(0.1, maximumDistance or speed * horizon)
        for i = 1, math.min(32, math.ceil(limit / (speed * step))) do
            local dt = math.min(step, (limit - traveled) / speed)
            if dt <= 0 then break end
            local angle = math.atan2(heading.X * desired.Z - heading.Z * desired.X, heading:Dot(desired))
            heading = rotate(heading, math.clamp(angle, -rate * dt, rate * dt))
            local nextPoint = point + heading * speed * dt
            local hit, valid = self:_DashCast(point, nextPoint, root, params)
            if not valid then return false, traveled, point end
            if hit then return false, traveled + math.max(0, (hit.Distance or 0) - 0.3), point end
            if not airborne and (i % 2 == 0 or traveled + speed * dt >= limit - 0.01)
                and movement and not movement:_supported(nextPoint, params) then return false, traveled, point end
            traveled, point = traveled + speed * dt, nextPoint
        end
        return traveled >= limit - 0.05, traveled, point
    end
    function Ability:_VeerSteer(s, actor)
        local root = liveRoot(actor)
        if not s or not root or not s.humanoid or s.humanoid.Health <= 0 or not actor.Meta or not actor.Config then return nil end
        if self.destroyed or actor.Rig ~= self.player.Character or not actor.State or not actor.State.isSkating then return nil end
        local now = os.clock()
        s.root = root
        if self.veerSteerCacheAt and now < self.veerSteerCacheAt and self.nativeSteerGoal then return self.nativeSteerGoal end
        self.veerSteerCacheAt = now + 0.06
        local modes, ride = self:_VeerModes(actor), self:_VeerRideState(s, actor)
        local stamp = type(actor.Meta.LastBumperGlobal) == "table" and actor.Meta.LastBumperGlobal[1] or nil
        if not ride.contactFinished and (stamp ~= ride.bumpStamp or (tonumber(actor.Meta.Sk8AbilityUses) or 0) > ride.phaseUses) then
            ride.contactFinished, ride.contactFinishedAt = true, now
            ride.exitDirection = unit(flat(root.AssemblyLinearVelocity), unit(flat(root.CFrame.LookVector)))
        end
        local target = s.killerRoot
        local distance = target and target.Parent and (target.Position - root.Position).Magnitude or math.huge
        local facing = unit(flat(root.AssemblyLinearVelocity), unit(flat(root.CFrame.LookVector)))
        local contact = not ride.contactFinished and target and target.Parent and distance < 60 and self:LOS(root, target)
            and ((ride.mode == modes.bumper and self:_VeerBumpReady(actor, now))
                or (ride.mode == modes.phase and (tonumber(actor.Meta.Sk8AbilityUses) or 0) < (tonumber(actor.Config.Sk8PhaseUses) or 1)))
        if contact and distance < 20 and unit(flat(target.Position - root.Position)):Dot(facing) < -0.25 and now - ride.started > 0.7 then
            ride.contactFinished, contact = true, false
        end
        local phaseExit = ride.mode == modes.phase and ride.contactFinishedAt
            and now - ride.contactFinishedAt < (tonumber(actor.Config.Sk8PhaseTime) or 0.5) + 0.2
        local goal
        if contact then goal = self:_VeerInitialGoal(s, actor, ride.mode)
        elseif phaseExit then goal = root.Position + ride.exitDirection * 30
        else
            local away = target and target.Parent and flat(root.Position - target.Position) or facing
            goal = root.Position + unit(away, facing) * 35
        end
        goal = goal or root.Position + facing * 35
        local desired = unit(flat(goal - root.Position), facing)
        local params = self:_PredictionParams(actor, target, root.CollisionGroup)
        local best, bestScore, partial, partialScore, partialDistance = nil, nil, nil, nil, 0
        local candidates = {desired, facing}
        for _, degrees in ipairs({20, -20, 40, -40, 70, -70, 100, -100, 140, -140, 180}) do
            candidates[#candidates + 1] = rotate(desired, math.rad(degrees))
        end
        for _, candidate in ipairs(candidates) do
            local clear, traveled, endpoint = self:_VeerArc(s, actor, candidate, now, params)
            local score = candidate:Dot(desired) * (contact and 14 or 8) + candidate:Dot(facing) * 4
            if target and target.Parent and not contact and endpoint then
                score = score + math.clamp((endpoint - target.Position).Magnitude - distance, -30, 30) * 0.12
            end
            if ride.lastDirection then score = score + candidate:Dot(ride.lastDirection) * 1.5 end
            if clear then
                if not bestScore or score > bestScore then best, bestScore = candidate, score end
            else
                local shorter = traveled * 5 + score
                if not partialScore or shorter > partialScore then partial, partialScore, partialDistance = candidate, shorter, traveled end
            end
        end
        local trickRoute
        if not contact and not phaseExit then
            local wall = self:_VeerTrickWall(s, actor, desired, now, params)
            if wall then
                local stamina = tonumber(self.sprinting and self.sprinting.Stamina) or tonumber(s.stamina) or 50
                local maximum = math.max(1, tonumber(self.sprinting and self.sprinting.MaxStamina) or 100)
                local score = wall.score + 9 + (1 - math.clamp(stamina / maximum, 0, 1)) * 13
                if not bestScore or score > bestScore then best, bestScore, trickRoute = wall.heading, score, true end
            end
        end
        if not best then
            best = partial or facing
            self.veerLabel = "skating / turning around obstacle"
            ride.partialClearance = partialDistance
        else
            self.veerLabel = trickRoute and "skating / lining up a stamina trick"
                or ride.mode == modes.bumper and (contact and "bumper / intercepting killer" or "bumper / skating")
                or ride.mode == modes.phase and (contact and "phase / passing through killer" or "phase / skating")
                or "skating / using remaining stamina"
        end
        ride.lastDirection = best
        self.nativeSteerGoal = root.Position + best * 30
        if self.ctx.cameraAim then self.ctx.cameraAim(self.nativeSteerGoal, 0.25) end
        return self.nativeSteerGoal
    end
    local oldReset = Ability.Reset
    function Ability:Reset()
        oldReset(self)
        self.veerRide, self.veerLaunch, self.veerSense, self.veerChannelPending, self.nextVeerChannel, self.veerSteerCacheAt, self.veerLabel = nil, nil, nil, nil, nil, nil, nil
        self.veerWall, self.veerWallAt = nil, nil
    end
end


do
    local rules = HalloweenQuestRules
    local UP = Vector3.new(0, 1, 0)
    local function flat(v) return Vector3.new(v.X, 0, v.Z) end
    local function unit(v, fallback) return v.Magnitude > 0.001 and v.Unit or fallback or Vector3.new(1, 0, 0) end
    local function alive(model)
        if not model or not model.Parent then return nil end
        local h = model:FindFirstChildOfClass("Humanoid")
        local r = model:FindFirstChild("HumanoidRootPart") or model.PrimaryPart
        if r and h and h.Health > 0 then return r, h end
    end
    local function active(self)
        local q = self.eventTask
        return q and q.Recognized and rules.CategoryEnabled(self.ctx.settings or {}, q.Category) and q or nil
    end
    local function unsafe(s)
        return s.damaged or s.incomingAttack or s.evading or s.selfCornered
            or not s.humanoid or s.humanoid.Health < s.humanoid.MaxHealth * 0.38
    end
    function Ability:_ExactQuestState(actor)
        if not self.exactQuest or self.exactQuest.character ~= actor.Rig then
            self.exactQuest = {character = actor.Rig, wires = {}, wireCount = tonumber(actor.CurrentTripwireCount) or 0,
                lastHealth = setmetatable({}, {__mode = "k"}), lastStatus = setmetatable({}, {__mode = "k"})}
        end
        return self.exactQuest
    end
    function Ability:_QuestHasSpeed(actor)
        return actor and actor.Rig and self:HasStatus(actor.Rig, "Speed") == true
    end
    function Ability:_QuestIntent(plan, s, point, label, arrival, priority)
        if unsafe(s) or s.movementLocked or not point then return false end
        local grounded = self:_QuestGround(s, point)
        if not grounded then return false end
        plan.intent = {kind = "approach", goal = grounded, sprint = (grounded - s.root.Position).Magnitude > 12,
            arrival = arrival or 1.5, priority = priority or 92, label = label, expires = (s.now or os.clock()) + 0.4}
        return true
    end
    function Ability:_ObserveExactQuests(s, actor)
        local state, now = self:_ExactQuestState(actor), s.now or os.clock()
        if now >= (state.nextWireScan or 0) and actor.ActorName == "Taph" then
            state.nextWireScan = now + 0.8
            local map = workspace:FindFirstChild("Map")
            local ingame = map and map:FindFirstChild("Ingame")
            local found, known = {}, {}
            for _, row in ipairs(state.wires) do if row.object then known[row.object] = row end end
            for _, object in ipairs(ingame and ingame:GetChildren() or {}) do
                if object:IsA("Model") and object.Name:find("TaphTripwire", 1, true) and not object:GetAttribute("Destroyed") then
                    local owner = object:GetAttribute("OwnerName")
                    local ours = owner == self.player.Name or object:GetAttribute("OwnerUserId") == self.player.UserId
                    local a, b = object:FindFirstChild("Hook1"), object:FindFirstChild("Hook2")
                    local center = a and b and (a.Position + b.Position) * 0.5
                    local pendingWire = state.pendingWire
                    if not ours and center and pendingWire and (center - pendingWire.center).Magnitude <= 4 then ours = true end
                    if center and (ours or known[object]) then
                        found[#found + 1] = {object = object, start = a.Position, goal = b.Position, center = center,
                            at = known[object] and known[object].at or now}
                    end
                end
            end
            if #found > 0 then
                table.sort(found, function(a,b) return a.at < b.at end)
                state.wires = found
            else
                for i = #state.wires, 1, -1 do
                    local row = state.wires[i]
                    if row.object and (not row.object.Parent or row.object:GetAttribute("Destroyed")) then table.remove(state.wires, i) end
                end
            end
        end
        local pending = state.feastPending
        if pending then
            local _, h = alive(pending.target)
            if not h or now > pending.deadline then state.feastPending = nil
            elseif now > pending.at + 0.04 then
                local creatures = self:HasStatus(pending.target, "Creatures")
                if creatures and not pending.creatures then
                    state.feastTarget, state.feastUntil = pending.target, now + 10
                    state.feastPending = nil
                end
            end
        end
        if state.feastUntil and now >= state.feastUntil then state.feastUntil, state.feastTarget = nil, nil end
        local building = actor.Buildings and actor.Buildings.Sentry
        if building and building.Parent and not building:GetAttribute("Destroyed") then
            if not state.sentry or state.sentry.object ~= building then
                local ourNew = state.sentryRequest and building ~= state.sentryRequest.previous
                    and now - state.sentryRequest.at < (tonumber(actor.Config.SentryConstructionDuration) or 6) + 5
                state.sentry = {object = building, born = ourNew and now or nil}
            end
        else state.sentry = nil end
        local count = math.max(0, tonumber(actor.CurrentTripwireCount) or 0)
        if count > state.wireCount and state.pendingWire then
            local duplicate = false
            for _, row in ipairs(state.wires) do
                if (row.center - state.pendingWire.center).Magnitude <= 4 then duplicate = true; break end
            end
            if not duplicate then state.wires[#state.wires + 1] = state.pendingWire end
            state.pendingWire = nil
            if #state.wires > 3 then table.remove(state.wires, 1) end
            state.layoutIndex = (state.layoutIndex or 0) + 1
        elseif count < state.wireCount then
            if state.wireCount >= 3 then state.clusterBegan = state.clusterBegan or now end
            local unidentified = false
            for _, row in ipairs(state.wires) do if not row.object then unidentified = true end end
            if unidentified then
                state.wires = {}
                state.nextWireScan = 0
            end
        end
        if count == 0 and state.wireCount > 0 then
            state.wires, state.layout, state.layoutIndex, state.clusterBegan = {}, nil, 0, nil
        end
        state.wireCount = count
        if state.pendingWire and now - state.pendingWire.at > 5 then state.pendingWire = nil end
        if state.clusterBegan and now - state.clusterBegan > 20 then state.clusterBegan = nil end
    end
    local previousPrepare = Ability.PrepareEventSense
    function Ability:PrepareEventSense(s)
        previousPrepare(self, s)
        local actor = s.actor or self:GetActor()
        if not actor or not s.root then return end
        self:_ObserveExactQuests(s, actor)
        local quest = active(self)
        if not quest then return end
        local state = self:_ExactQuestState(actor)
        if quest.Action == "feast_followup" and state.feastUntil and state.feastTarget then
            local chosen, root, distance, score
            for _, model in ipairs(s.survivors or {}) do
                local r, h = alive(model)
                if r and model ~= state.feastTarget then
                    local d = (r.Position - s.root.Position).Magnitude
                    local rank = d + (self:LOS(s.root, r) and 0 or 35)
                    if d < 125 and (not score or rank < score) then chosen, root, distance, score = model, r, d, rank end
                end
            end
            s.targetModel, s.targetRoot, s.targetDistance = chosen, root, distance or math.huge
            self:_QuestStatus(quest, chosen and "feast hit observed; switching to a different survivor within 10 seconds"
                or "waiting for a different survivor during the 10-second window")
        end
    end
    local previousAlly = Ability._QuestAlly
    function Ability:_QuestAlly(s, quest, maxDistance, requirePressure)
        if not quest.RequireAllyHit and not quest.GrantSpeed then return previousAlly(self, s, quest, maxDistance, requirePressure) end
        local best, score
        for _, model in ipairs(s.survivors or {}) do
            if model ~= s.character then
                local root, h = alive(model)
                if root and (root.Position - s.root.Position).Magnitude <= maxDistance then
                    local eligible = true
                    if quest.RequireAllyHit then
                        eligible = not self:HasStatus(model, "Purified") and s.killerRoot
                            and self:_QuestChasing(s.killerRoot, root)
                            and (root.Position - s.killerRoot.Position).Magnitude < 26
                    elseif quest.GrantSpeed then eligible = not self:HasStatus(model, "Speed") end
                    if eligible then
                        local rank = (root.Position - s.root.Position).Magnitude
                        if quest.RequireAllyHit then rank = rank + (root.Position - s.killerRoot.Position).Magnitude end
                        if not score or rank < score then best, score = root, rank end
                    end
                end
            end
        end
        return best
    end
    function Ability:_QuestWireSetup(s, actor)
        local state, cfg = self:_ExactQuestState(actor), actor.Config or {}
        if state.layout then return state.layout end
        if unsafe(s) or (s.killerDistance or math.huge) < 50 then return nil end
        local away = s.killerRoot and unit(flat(s.root.Position - s.killerRoot.Position)) or unit(flat(s.root.CFrame.LookVector))
        local side = away:Cross(UP)
        local spacing = math.max(10, (tonumber(cfg.TripwireDistanceBetweenTripwires) or 8) + 2)
        local base = s.root.Position + away * 3
        local rows = {}
        for index = 1, 3 do
            local center = base + away * ((index - 1) * spacing)
            local start = self:_QuestGround(s, center - side * 4.75)
            local finish = self:_QuestGround(s, center + side * 4.75)
            if not start or not finish then return nil end
            rows[index] = {start = start, goal = finish, center = (start + finish) * 0.5}
        end
        state.layout = {rows = rows, axis = away, at = s.now or os.clock()}
        state.layoutIndex = 0
        return state.layout
    end
    function Ability:_QuestFreeWireRow(state, layout)
        for _, row in ipairs(layout.rows) do
            local occupied = false
            for _, wire in ipairs(state.wires) do
                if (wire.center - row.center).Magnitude < 8 then occupied = true; break end
            end
            if not occupied then return row end
        end
        return nil
    end
    function Ability:_QuestWirePlan(s, actor, plan)
        local quest, now = plan.task, plan.time
        local state, cfg = self:_ExactQuestState(actor), actor.Config or {}
        local count = math.max(0, tonumber(actor.CurrentTripwireCount) or 0)
        local layout = self:_QuestWireSetup(s, actor)
        if not layout then self:_QuestStatus(quest, "looking for enough clear ground to prepare tripwires"); return plan end
        local required = quest.PreparedWires or 1
        local first = state.wires[1]
        local last = state.wires[#state.wires]
        if count >= required and (not first or not last) then
            self:_QuestStatus(quest, "waiting to locate your existing tripwires before leading the killer")
            return plan
        end
        if count < required and not state.clusterBegan then
            local row = self:_QuestFreeWireRow(state, layout)
            if not row then
                state.layout = nil
                self:_QuestStatus(quest, "choosing new clear ground for the replacement wire")
                return plan
            end
            if count >= 3 then return plan end
            if not self.sequence and not unsafe(s) and (s.killerDistance or math.huge) > 40
                and self:Ready(actor, "Tripwire", now) and now >= (self.nextTripwire or 0) then
                if (row.start - s.root.Position).Magnitude > 2 then
                    self:_QuestIntent(plan, s, row.start, "preparing tripwire " .. tostring(count + 1) .. "/" .. tostring(required), 1.25)
                else plan.native = true end
            end
            self:_QuestStatus(quest, "preparing wires before the killer triggers them; the 20-second window is not a placement timer")
            return plan
        end
        if not first or not last then
            self:_QuestStatus(quest, "locating the remaining wires; normal escape stays active")
            return plan
        end
        local killer = s.killerRoot
        if quest.Action == "subspace_trip" and count > 0 and killer and not unsafe(s) then
            local center = first.center
            local minePoint = center - layout.axis * 8
            local mineAge = state.mineAt and now - state.mineAt or math.huge
            local armedOrPending = mineAge < (tonumber(cfg.SubspaceLifetime) or 50)
            local subspaced = self:HasStatus(killer.Parent, "Subspaced")
            if not subspaced and not armedOrPending and self:Ready(actor, "SubspaceTripmine", now) then
                local stand = minePoint + layout.axis * math.max(24, (tonumber(cfg.SubspaceRange) or 19) + 5)
                if (s.root.Position - stand).Magnitude > 3 then
                    self:_QuestIntent(plan, s, stand, "setting up a mine before the tripwire", 1.5)
                elseif (killer.Position - minePoint).Magnitude >= 35 and self:LOS(s.root, killer) then
                    plan.ability, plan.point, plan.ready = "SubspaceTripmine", minePoint, true
                    self:_QuestStatus(quest, "arming a mine ahead of the wire; avoiding the mine's own blast")
                end
                return plan
            end
            self:_QuestStatus(quest, subspaced and "killer is subspaced; leading it across a prepared tripwire"
                or "waiting for the mine to apply subspaced before the wire is crossed")
        end
        if killer and not unsafe(s) and (s.killerDistance or math.huge) > 12 then
            local lure = last.center + layout.axis * 9
            if (lure - killer.Position).Magnitude > 14 then
                self:_QuestIntent(plan, s, lure, quest.Action == "wire_cluster" and "leading the killer across the three prepared wires"
                    or "leading the subspaced killer over a wire", 1.5, 94)
            end
        end
        if quest.Action == "wire_cluster" then
            self:_QuestStatus(quest, state.clusterBegan and "first wire lost; keeping the remaining wires in the same 20-second window"
                or "three wires prepared; waiting for the killer to trip or break them")
        end
        return plan
    end
    local previousSequence = Ability._PlanSequence
    function Ability:_PlanSequence(s)
        local quest, actor = active(self), s.actor or self:GetActor()
        local custom = quest and actor and actor.ActorName == "Taph" and (quest.Action == "wire_cluster" or quest.Action == "subspace_trip")
        if not custom or self.sequence then return previousSequence(self, s) end
        local state, now = self:_ExactQuestState(actor), s.now or os.clock()
        local count = tonumber(actor.CurrentTripwireCount) or 0
        local need = quest.PreparedWires or 1
        if count >= need or state.clusterBegan or unsafe(s) or (s.killerDistance or math.huge) < 40
            or now < (self.nextTripwire or 0) or not self:Ready(actor, "Tripwire", now) then return nil end
        local layout = self:_QuestWireSetup(s, actor)
        local row = layout and self:_QuestFreeWireRow(state, layout)
        if not row or (row.start - s.root.Position).Magnitude > 2 then return nil end
        self.sequence = {kind = "Tripwire", actor = actor, phase = "start", goal = row.goal, began = now,
            expires = now + 10, questRow = row}
        return self.sequence
    end
    local previousPlan = Ability._QuestPlan
    function Ability:_QuestPlan(s, actor)
        local quest = active(self)
        if not quest or not s.root or not s.humanoid or s.role == "Lobby" then return previousPlan(self, s, actor) end
        local now, cfg = s.now or os.clock(), actor.Config or {}
        local state = self:_ExactQuestState(actor)
        local special = quest.Action == "feast_followup" or quest.Action == "john_speed" or quest.Action == "speed_kills"
            or quest.Action == "wire_cluster" or quest.Action == "subspace_trip" or quest.Action == "sentry" and quest.SentryAge
        if not special then
            local plan = previousPlan(self, s, actor)
            if plan and quest.Finisher and quest.Ability and plan.ability == quest.Ability and plan.target then
                local _, h = alive(plan.target.Parent)
                local damage = self:_QuestDamage(actor, quest.Ability)
                if h and damage and h.Health > damage then
                    plan.ready = false
                    self:_QuestStatus(quest, "softening the target before the required finishing ability")
                end
            end
            if plan and quest.FullCharge and plan.ability == "Crystal" then
                local crystal = cfg.Crystal or {}
                plan.hold = (tonumber(crystal.ChannelTime) or 0.2) + (tonumber(crystal.MaxChargeTime) or 2) + 0.35
                if (s.killerDistance or math.huge) < 45 then
                    plan.ready = false
                    if s.killerRoot then
                        self:_QuestIntent(plan, s, s.killerRoot.Position + unit(flat(s.root.Position - s.killerRoot.Position)) * 52,
                            "making room for a fully charged crystal", 2)
                    end
                end
            end
            return plan
        end
        local plan = {task = quest, actor = actor, time = now, ability = quest.Ability, ready = false}
        self.eventPlan = plan
        local distance = tonumber(s.targetDistance) or math.huge
        local target = s.targetRoot
        if quest.Action == "feast_followup" then
            if state.feastUntil and now < state.feastUntil then
                plan.native = true
                return plan
            end
            if state.feastPending then
                self:_QuestStatus(quest, "waiting for the feast hit, not just the cast")
                return plan
            end
            local count = 0
            for _, model in ipairs(s.survivors or {}) do if alive(model) then count = count + 1 end end
            plan.target = target
            plan.ready = count >= 2 and target and distance <= 85 and self:LOS(s.root, target)
                and not self:HasStatus(target.Parent, "Creatures") and not self:IsBlocking(target.Parent)
            if count < 2 then self:_QuestStatus(quest, "this objective needs two different living survivors") end
        elseif quest.Action == "wire_cluster" or quest.Action == "subspace_trip" then
            return self:_QuestWirePlan(s, actor, plan)
        elseif quest.Action == "sentry" then
            local sentry = state.sentry
            local building = sentry and sentry.object
            local recent = sentry and sentry.born and now - sentry.born < quest.SentryAge
            if recent and building.Parent then
                local root = building.PrimaryPart or building:FindFirstChildWhichIsA("BasePart", true)
                if root and s.killerRoot and not unsafe(s) then
                    local away = unit(flat(root.Position - s.killerRoot.Position))
                    local radius = math.max(10, (tonumber(cfg.SentryDamageRadius) or 100) * 0.5)
                    local point = root.Position + away * math.min(14, radius - 3)
                    if (point - s.killerRoot.Position).Magnitude > 16 then self:_QuestIntent(plan, s, point, "bringing the chase into the new sentry's range", 2) end
                end
                self:_QuestStatus(quest, "using the sentry's first 16 seconds after placement")
                return plan
            end
            local lastActive = building and building.Parent and tonumber(building:GetAttribute("LastActiveTime"))
            if lastActive and workspace:GetServerTimeNow() - lastActive < 10 then
                self:_QuestStatus(quest, "sentry is older than 16 seconds; waiting for its normal redeploy lock")
                return plan
            end
            local kd = s.killerDistance or math.huge
            local ally = self:_QuestAlly(s, quest, 100, true)
            local canBuild = not unsafe(s) and kd > 42 and (kd > 100 or ally and not self:_QuestChasing(s.killerRoot, s.root))
            local construction = tonumber(cfg.SentryConstructionDuration) or 6
            plan.ready = canBuild and not actor.CarryingBuilding and now >= (self.eventConstructionUntil or 0)
                and now - (state.sentryRequest and state.sentryRequest.at or -math.huge) >= construction + 2
            if not plan.ready then self:_QuestStatus(quest, "finding a safe place to deploy a fresh sentry near a chase") end
        elseif quest.Action == "john_speed" or quest.Action == "speed_kills" then
            local boosted = self:_QuestHasSpeed(actor)
            if quest.Action == "speed_kills" and boosted then plan.native = true; return plan end
            if actor.ActorName == "JohnDoe" then
                local chosen = target
                if quest.Action == "speed_kills" then
                    local h
                    if chosen then local r, found = alive(chosen.Parent); h = found end
                    local damage = tonumber(cfg.CorruptEnergyDamage) or 11
                    if h and h.Health <= damage then
                        chosen = nil
                        for _, model in ipairs(s.survivors or {}) do
                            local r, candidateH = alive(model)
                            if r and candidateH.Health > damage and (r.Position - s.root.Position).Magnitude < 60 and self:LOS(s.root, r) then chosen = r; break end
                        end
                    end
                end
                local range = chosen and (chosen.Position - s.root.Position).Magnitude or math.huge
                if chosen and range >= 8 and range <= 60 and self:LOS(s.root, chosen) and self:Ready(actor, "CorruptEnergy", now) then
                    plan.ability, plan.target, plan.ready = "CorruptEnergy", chosen, true
                elseif target and distance > 12 and distance < 60 and self:Ready(actor, "DigitalFootprint", now) then
                    local velocity = flat(target.AssemblyLinearVelocity)
                    local delta = flat(s.root.Position - target.Position)
                    local closing = velocity.Magnitude > 1 and velocity.Unit:Dot(unit(delta)) > 0.55
                    local projected = velocity.Magnitude > 1 and (delta - velocity.Unit * delta:Dot(velocity.Unit)).Magnitude or math.huge
                    if closing and projected < 8 then plan.ability, plan.target, plan.ready = "DigitalFootprint", nil, true end
                end
                self:_QuestStatus(quest, boosted and "speed status is active; keeping pressure on survivors"
                    or "seeking a spike hit or a triggered footprint for the actual speed status")
            else
                plan.native = true
                self:_QuestStatus(quest, "any killer qualifies; the speed status, not ordinary sprinting, is required")
            end
        end
        return plan
    end
    local previousEvent = Ability._EventAct
    function Ability:_EventAct(s, actor)
        local before = self.eventPlan
        local ok = previousEvent(self, s, actor)
        if not ok then return false end
        local plan = self.eventPlan or before
        local quest = plan and plan.task
        if not quest then return true end
        local state, now = self:_ExactQuestState(actor), s.now or os.clock()
        if plan.ability == "Sentry" and quest.SentryAge then
            state.sentryRequest = {at = now, previous = actor.Buildings and actor.Buildings.Sentry}
        elseif plan.ability == "SubspaceTripmine" and quest.Action == "subspace_trip" then state.mineAt = now end
        return true
    end
    local previousUse = Ability.Use
    function Ability:Use(actor, name, s, target, hold, gap, speed)
        local quest = active(self)
        local state = quest and self:_ExactQuestState(actor)
        local now = s and s.now or os.clock()
        local emergency = s and (s.incomingAttack or s.damaged or s.humanoid and s.humanoid.Health < s.humanoid.MaxHealth * 0.35)
        if quest and s then
            if quest.Action == "feast_followup" then
                if name == "Bats" and not self.eventAllowedCast then return false end
                if state.feastUntil and now < state.feastUntil and target and target.Parent == state.feastTarget then return false end
                if state.feastUntil and name == "Ascent" then return false end
            elseif quest.Action == "sentry" and quest.SentryAge and name == "Sentry" and not self.eventAllowedCast then return false
            elseif quest.Action == "subspace_trip" and name == "SubspaceTripmine" and not self.eventAllowedCast then return false
            elseif quest.Action == "wire_cluster" and name == "SubspaceTripmine" and not emergency then return false
            elseif quest.Action == "john_speed" and (name == "CorruptEnergy" or name == "DigitalFootprint") and not self.eventAllowedCast then return false end
            if quest.Action == "speed_kills" and not self:_QuestHasSpeed(actor) and target then
                local def = self:Abilities(actor)[name]
                local _, h = alive(target.Parent)
                local damage = self:_QuestDamage(actor, name)
                if def and def.KeybindType == "MainAbility" and h and h.Health <= math.max(30, damage or 0)
                    and actor.ActorName == "JohnDoe" then return false end
            end
            if quest.Finisher and quest.Ability and name ~= quest.Ability and target and s.role == "Killer" then
                local _, h = alive(target.Parent)
                local damage = self:_QuestDamage(actor, quest.Ability)
                if h and damage and h.Health <= damage and not emergency then return false end
            end
            if quest.MinDistance and name == quest.Ability and target and s.root then
                local d = (target.Position - s.root.Position).Magnitude
                if d < quest.MinDistance + 3 then return false end
                if name == "Shoot" or name == "DemonicPursuit" then
                    local windup = name == "DemonicPursuit" and (actor.Config.PursuitHold and actor.Config.PursuitHold.Max or 1.25)
                        or self:Windup(actor, name)
                    local predicted = target.Position + flat(target.AssemblyLinearVelocity) * windup
                    if (predicted - s.root.Position).Magnitude < quest.MinDistance + 2 then return false end
                end
            end
            if quest.FullCharge and name == "Crystal" then
                local cfg = actor.Config.Crystal or {}
                hold = (tonumber(cfg.ChannelTime) or 0.2) + (tonumber(cfg.MaxChargeTime) or 2) + 0.35
                speed = tonumber(cfg.MaxSpeed) or 250
            end
        end
        local previousCount = tonumber(actor.CurrentTripwireCount) or 0
        local origin = actor.Rig and actor.Rig:GetAttribute("TripwireOrigin")
        local accepted = previousUse(self, actor, name, s, target, hold, gap, speed)
        if accepted and quest then
            if quest.Action == "feast_followup" and name == "Bats" and target then
                local _, h = alive(target.Parent)
                local cfg = actor.Config.Bats or {}
                local travel = (target.Position - s.root.Position).Magnitude / math.max(1, tonumber(cfg.ProjectileSpeed) or 30)
                state.feastPending = {target = target.Parent, health = h and h.Health, creatures = self:HasStatus(target.Parent, "Creatures"),
                    at = now, deadline = now + travel + (tonumber(cfg.Windup) or 0.23) + 1.25}
            elseif name == "Tripwire" and origin and (quest.Action == "wire_cluster" or quest.Action == "subspace_trip") then
                local sequence = self.sequence
                local row = sequence and sequence.questRow
                if row then state.pendingWire = {start = row.start, goal = row.goal, center = row.center, at = now, countBefore = previousCount} end
            elseif name == "Crystal" and quest.FullCharge then
                state.charging = {actor = actor, at = now, target = target, deadline = now + (hold or 2.5) + 3}
            end
        end
        return accepted
    end
    local previousUpdate = Ability.Update
    function Ability:Update(s)
        local state, quest = self.exactQuest, active(self)
        local charge = state and state.charging
        if charge then
            local actor, now = charge.actor, s.now or os.clock()
            local held = self.held and self.held.Crystal
            if not quest or not quest.FullCharge or actor.Rig ~= s.character or now > charge.deadline
                or s.humanoid.Health <= 0 or actor.Rig:GetAttribute("Ragdolling") then state.charging = nil
            elseif held and actor.State then
                if actor.State.CrystalFullChargeTime then held.releaseAt = now; state.charging = nil
                else
                    held.releaseAt = now + 0.22
                    if self.faceCast then self.faceCast.untilTime = math.max(self.faceCast.untilTime, now + 0.65) end
                    self.aimUntil = math.max(self.aimUntil or 0, now + 0.65)
                end
            end
        end
        return previousUpdate(self, s)
    end
    local previousReset = Ability.Reset
    function Ability:Reset()
        previousReset(self)
        self.exactQuest = nil
    end
end


local function createSeasonal(ctx)
    local player = ctx.player or game:GetService("Players").LocalPlayer
    local rs = ctx.ReplicatedStorage or ctx.rs or game:GetService("ReplicatedStorage")
    local http = game:GetService("HttpService")
    local world = ctx.world or workspace
    local settings = ctx.settings or {}
    local adapter = {}
    local destroyed, refreshAt, scanAt, modulesAt = false, 0, 0, 0
    local choices, modules, loading, tasks, candidates = {}, {}, {}, {}, {}
    local retry = setmetatable({}, {__mode = "k"})
    local spent = setmetatable({}, {__mode = "k"})
    local candyConnections, watchAt = {}, 0
    local focusRoot, observeCandy, yieldCollection
    local failures, claimRetry = {}, {}
    local pending, target, approachAt, pressAt, heldUntil, openedByUs, navAt, ownPromptUntil, ownPrompt
    local lastCharacter, lastRole, menuSession
    local status, lastFocus, stateSignature = "", false, ""
    local eventName = "2026_FORSAKENWEEN"
    local questTasks, questStatus = {}, ""
    local eventAllowed, roundStarted, observedLobby, lastActorName = true, nil, false, nil
    local function collectionEnabled(kind)
        if not eventAllowed then return false end
        if kind == "candy" and settings.AutoCandy or kind == "pumpkin" and settings.AutoPumpkins then return true end
        for _, quest in ipairs(questTasks) do
            if HalloweenQuestRules.CategoryEnabled(settings, quest.Category)
                and (not quest.Role or quest.Role == lastRole) and (not quest.Id or quest.Id == lastActorName)
                and (kind == "candy" and quest.Action == "candy" or kind == "pumpkin" and quest.Action == "pumpkins") then return true end
        end
        return false
    end
    local function path(object, ...)
        for _, name in ipairs({...}) do
            object = object and object:FindFirstChild(name)
            if not object then return nil end
        end
        return object
    end
    local function plain(text)
        return tostring(text or ""):gsub("<[^>]*>", ""):gsub("&amp;", "&")
    end
    local function normalize(text)
        return (" " .. string.lower(plain(text)):gsub("[^%w]", " "):gsub("%s+", " ") .. " ")
    end
    local function value(object)
        if object and object:IsA("ValueBase") then return object.Value end
        return nil
    end
    local function decode(object)
        local raw = value(object)
        if type(raw) ~= "string" then return {} end
        local ok, result = pcall(http.JSONDecode, http, raw)
        return ok and type(result) == "table" and result or {}
    end
    local function eventState()
        local folder = path(player, "PlayerData", "EventCurrency", eventName)
        local purchases, cleared, owned = decode(path(folder, "Purchases")), decode(path(folder, "PortraitQuests")), {}
        for _, item in pairs(purchases) do
            if type(item) == "table" and tonumber(item.Tier) and tonumber(item.Item) then
                owned[tostring(item.Tier) .. ":" .. tostring(item.Item)] = true
            end
        end
        return {Folder = folder, Candy = tonumber(value(path(folder, "Candy"))) or 0, Owned = owned, PortraitQuests = cleared}
    end
    local function requireLater(key, object)
        if modules[key] or loading[key] or not object or not object:IsA("ModuleScript") then return end
        loading[key] = true
        local thread
        thread = task.defer(function()
            local ok, result = pcall(require, object)
            if not destroyed and ok and type(result) == "table" then modules[key] = result end
            loading[key] = nil
            if thread then tasks[thread] = nil end
        end)
        tasks[thread] = true
    end
    local function loadModules()
        if os.clock() < modulesAt then return end
        modulesAt = os.clock() + 15
        local ui = path(rs, "Events", eventName .. "_Client", "UI")
        requireLater("progression", path(rs, "Assets", "EventStorage", eventName, "Logic", "Progression"))
        requireLater("config", path(rs, "Assets", "EventStorage", eventName, "Meta", "EventConfig"))
        requireLater("quests", path(rs, "Systems", "Player", "QuestClient"))
        if collectionEnabled("candy") then requireLater("candyBinder", path(rs, "Systems", "Player", "Game", "Spawners", "C00lCandyClientBinder")) end
        requireLater("questData", path(ui, "QuestData"))
        requireLater("ui", ui)
        requireLater("scroller", path(ui, "Scroller"))
        requireLater("panel", path(ui, "Panel"))
    end
    local function visible(object)
        if not object or not object:IsA("GuiObject") or object.AbsoluteSize.X <= 0 or object.AbsoluteSize.Y <= 0 then return false end
        local current = object
        while current do
            if current:IsA("GuiObject") and not current.Visible then return false end
            if current:IsA("LayerCollector") and not current.Enabled then return false end
            current = current.Parent
        end
        return true
    end
    local function dialogueVisible()
        return visible(path(player, "PlayerGui", "Dialog", "DialogMain"))
    end
    local function uiParts()
        local gui = path(player, "PlayerGui", "HalloweenEventUI")
        local content = path(gui, "Root", "DetailsPanel", "Content")
        return gui, content, path(content, "TierPart")
    end
    local function textOf(object)
        if not object then return "" end
        local line = object:FindFirstChild("Line")
        if line and line:IsA("TextLabel") then return plain(line.Text) end
        if object:IsA("TextLabel") or object:IsA("TextButton") then return plain(object.Text) end
        return ""
    end
    local function countComplete(object)
        local count = object and object:FindFirstChild("Count", true)
        local current, total = textOf(count):gsub(",", ""):match("(%d+)%s*/%s*(%d+)")
        return current ~= nil and tonumber(total) > 0 and tonumber(current) >= tonumber(total)
    end
    local function rowChoices(description, key, priority, result, seen)
        local progression = ctx.getProgression and ctx.getProgression()
        if not progression or type(progression.GetCatalog) ~= "function" then return end
        local text = normalize(description)
        for _, role in ipairs({"Survivor", "Killer"}) do
            local ok, rows = pcall(progression.GetCatalog, progression, role)
            if ok and type(rows) == "table" then
                for _, row in ipairs(rows) do
                    local name, id = normalize(row.Name), normalize(row.Id)
                    local match = text:find(name, 1, true) or text:find(id, 1, true)
                    if not match then
                        local spaced = tostring(row.Id):gsub("(%l)(%u)", "%1 %2"):gsub("(%a)(%d)", "%1 %2")
                        match = text:find(normalize(spaced), 1, true)
                    end
                    local identity = tostring(key) .. ":" .. role .. ":" .. tostring(row.Id)
                    if match and row.Owned and not seen[identity] then
                        seen[identity] = true
                        result[#result + 1] = {Role = role, Id = row.Id, Key = tostring(key), Priority = priority}
                    end
                end
            end
        end
    end
    local function questComplete(quest)
        if quest.Completed == true or quest.Status == "Completed" or quest.Status == "Skipped" then return true end
        local objectives = quest.Objectives
        if type(objectives) ~= "table" or #objectives == 0 then return false end
        for _, objective in ipairs(objectives) do
            if not tonumber(objective.Target) or tonumber(objective.Target) <= 0 or (tonumber(objective.Current) or 0) < tonumber(objective.Target) then return false end
        end
        return true
    end
    local function refreshChoices()
        local result, seen, records, readCategories = {}, {}, {}, {}
        local function portraitInfo(quest)
            local meta = type(quest.Metadata) == "table" and quest.Metadata or {}
            local progression = modules.progression
            if progression and type(progression.GetPortrait) == "function" and tonumber(meta.Tier) and tonumber(meta.Item) then
                local ok, info = pcall(progression.GetPortrait, tonumber(meta.Tier), tonumber(meta.Item))
                if ok and type(info) == "table" then return info.Info or info end
            end
            local name = tostring(quest.Name or "")
            if HalloweenQuestRules.Portraits[name] then return {AssignedQuest = name} end
            return {}
        end
        local function add(category, quest, objective, index, info)
            if not HalloweenQuestRules.CategoryEnabled(settings, category) or not HalloweenQuestRules.Incomplete(quest, objective) then return end
            if type(objective.Description) ~= "string" or objective.Description == "" or objective.Description:find("???", 1, true) then return end
            local record = HalloweenQuestRules.Describe(objective.Description, quest.Metadata, info)
            record.Category, record.Priority = category, category == "Portrait" and 2 or 1
            record.Key = category .. ":" .. tostring(quest.Id or quest.Name or objective.Description) .. ":" .. tostring(index)
            record.Current, record.Target = tonumber(objective.Current) or 0, tonumber(objective.Target)
            record.LiveQuest, record.LiveObjective = quest, objective
            records[#records + 1] = record
            local selection = record.Id or record.PreferredId
            if selection and record.Role and not seen[record.Key] then
                seen[record.Key] = true
                result[#result + 1] = {Role = record.Role, Id = selection, Key = record.Key, Priority = record.Priority}
            end
        end
        local quests = modules.quests
        if quests and type(quests.IsReady) == "function" and type(quests.Query) == "function" then
            local ok, ready = pcall(quests.IsReady, quests)
            if ok and ready then
                for _, category in ipairs({"Portrait", "General"}) do
                    if HalloweenQuestRules.CategoryEnabled(settings, category) then
                        local success, list = pcall(quests.Query, quests, {Source = eventName, Category = category})
                        if success and type(list) == "table" then
                            readCategories[category] = true
                            for _, quest in pairs(list) do
                                if type(quest) == "table" and not questComplete(quest) then
                                    local info = category == "Portrait" and portraitInfo(quest) or {}
                                    for i, objective in ipairs(quest.Objectives or {}) do add(category, quest, objective, i, info) end
                                end
                            end
                        end
                    end
                end
            end
        end
        local _, content, tier = uiParts()
        if not readCategories.Portrait and settings.FocusHalloweenTiers then
            local state = eventState()
            local progression = modules.progression
            local ok, current = false, nil
            if progression and type(progression.GetCurrentPortrait) == "function" then
                ok, current = pcall(progression.GetCurrentPortrait, state)
            end
            if ok and current and modules.questData and type(modules.questData.Get) == "function" then
                local index = (tonumber(current.Tier) - 1) * 7 + tonumber(current.Item)
                local fetched, row = pcall(modules.questData.Get, modules.questData, "Portrait", index)
                if fetched and type(row) == "table" and row.Status == "InProgress" and row.Title ~= "Portrait quest" then
                    add("Portrait", {Id = current.Key, Metadata = {Tier = current.Tier, Item = current.Item}},
                        {Description = row.Title, Current = row.Progress, Target = row.Goal}, 1, current.Info)
                end
            end
            if #records == 0 and tier and visible(tier) and not countComplete(tier) then
                local text = textOf(path(tier, "PortraitCard", "Body", "Feature", "Side", "QuestText"))
                local count = textOf(tier:FindFirstChild("Count", true)):gsub(",", "")
                local progress, goal = count:match("(%d+)%s*/%s*(%d+)")
                if text ~= "" and goal and tonumber(goal) > 0 then
                    add("Portrait", {Id = "ui:" .. text}, {Description = text, Current = tonumber(progress), Target = tonumber(goal)}, 1, ok and current and current.Info or {})
                end
            end
        end
        if not readCategories.General and settings.AutoHalloweenGeneralQuests then
            local list = path(content, "GeneralPart", "GeneralZone", "GeneralList") or path(content, "GeneralZone", "GeneralList")
            if list then
                for _, row in ipairs(list:GetChildren()) do
                    if row:IsA("Frame") and row.Name:match("^Quest%d+$") and visible(row) and not countComplete(row) then
                        local text = textOf(row:FindFirstChild("Text"))
                        local count = textOf(row:FindFirstChild("Count", true)):gsub(",", "")
                        local progress, goal = count:match("(%d+)%s*/%s*(%d+)")
                        if text ~= "" and goal then
                            add("General", {Id = "ui:" .. row.Name .. ":" .. text}, {Description = text, Current = tonumber(progress), Target = tonumber(goal)}, 1, {})
                        end
                    end
                end
            end
        end
        table.sort(records, function(a, b)
            if a.Priority ~= b.Priority then return a.Priority > b.Priority end
            return a.Key < b.Key
        end)
        choices, questTasks = result, records
    end
    local function closeOwnedUi()
        navAt, menuSession = nil, nil
        if not openedByUs then return end
        openedByUs = false
        local ui = modules.ui
        if ui then
            local close = ui.CloseNow or ui.Close
            if type(close) == "function" then pcall(close, ui) end
        end
    end
    local function release()
        if heldUntil then
            if ctx.setInteractionKey then pcall(ctx.setInteractionKey, Enum.KeyCode.F, false, adapter)
            elseif ctx.input then pcall(ctx.input.SetKey, ctx.input, Enum.KeyCode.F, false) end
        end
        heldUntil = nil
        if ownPrompt and ctx.releaseInteraction then pcall(ctx.releaseInteraction, ownPrompt) end
        ownPromptUntil, ownPrompt = nil, nil
    end
    local function clearTarget()
        release()
        if focusRoot and ctx.releasePickupFocus then pcall(ctx.releasePickupFocus, focusRoot) end
        focusRoot = nil
        target, approachAt, pressAt = nil, nil, nil
    end
    local function activeEvent()
        local config = modules.config
        if config and tonumber(config.EndTime) and os.time() >= config.EndTime then return false end
        if config and tonumber(config.StartTime) and os.time() < config.StartTime then return false end
        return true
    end
    local function getPortraits()
        local progression = modules.progression
        if not progression or type(progression.GetPortraits) ~= "function" then return nil end
        local ok, result = pcall(progression.GetPortraits)
        return ok and type(result) == "table" and result or nil
    end
    local function priceOf(button)
        if not button then return nil end
        for _, object in ipairs(button:GetDescendants()) do
            if object:IsA("TextLabel") then
                local text = plain(object.Text):gsub(",", ""):gsub("%s", "")
                if text:match("^%d+$") then return tonumber(text) end
            end
        end
    end
    local function tickClaims(s, state)
        local now = os.clock()
        if not s or s.role ~= "Lobby" then closeOwnedUi() end
        if pending then
            if state.Owned[pending.key] then
                failures[pending.key], claimRetry[pending.key], pending = nil, nil, nil
                menuSession = nil
                navAt = now + 0.7
                status = "tier claimed"
            elseif now - pending.at > 9 then
                local key = pending.key
                failures[key] = (failures[key] or 0) + 1
                claimRetry[key] = now + math.min(90, 12 * failures[key])
                pending = nil
                closeOwnedUi()
                status = "waiting for tier claim confirmation"
                return
            else
                status = state.Candy < pending.candy and "waiting for the purchased tier to update" or "waiting for tier claim confirmation"
                return
            end
        end
        if not s or s.role ~= "Lobby" then closeOwnedUi(); return end
        if menuSession and now - menuSession.started >= 15 then
            claimRetry[menuSession.key] = now + 30
            closeOwnedUi()
            status = "halloween menu did not respond; retrying later"
            return
        end
        local list = getPortraits()
        if not list or #list == 0 or not state.Folder then status = "waiting for event data"; closeOwnedUi(); return end
        local candidate, index
        for i, portrait in ipairs(list) do
            local key = portrait.Key or tostring(portrait.Tier) .. ":" .. tostring(portrait.Item)
            if not state.Owned[key] then candidate, index = portrait, i; break end
        end
        if not candidate then status = "all halloween tiers claimed"; closeOwnedUi(); return end
        local key = candidate.Key or tostring(candidate.Tier) .. ":" .. tostring(candidate.Item)
        local info = candidate.Info or {}
        local cleared = not info.AssignedQuest or state.PortraitQuests[key] == "Completed" or state.PortraitQuests[key] == "Skipped"
        if not cleared then status = "working on halloween tier " .. tostring(index); closeOwnedUi(); return end
        local cost = tonumber(info.Price)
        if not cost or state.Candy < cost then status = "saving candy for tier " .. tostring(index); closeOwnedUi(); return end
        if now < (claimRetry[key] or 0) or now < (navAt or 0) then return end
        if not menuSession or menuSession.key ~= key then menuSession = {key = key, started = now} end
        local gui, _, tier = uiParts()
        local ui, scroller, panel = modules.ui, modules.scroller, modules.panel
        if not gui or not gui.Enabled then
            if ui and type(ui.Open) == "function" then
                openedByUs = true
                local ok = pcall(ui.Open, ui)
                if ok then
                    navAt = now + 2
                    status = "opening halloween tiers"
                else
                    claimRetry[key] = now + 30
                    closeOwnedUi()
                    status = "halloween menu unavailable; retrying later"
                end
            else
                claimRetry[key] = now + 30
                closeOwnedUi()
                status = "open the halloween menu to claim tiers"
            end
            return
        end
        local shown = panel and tonumber(panel.__shown)
        if not shown and plain(textOf(path(tier, "Title", "Name"))) == plain(info.Name) then shown = index end
        if shown ~= index then
            if scroller and type(scroller.GoTo) == "function" then
                local ok = pcall(scroller.GoTo, scroller, index)
                if ok and panel and type(panel.SetFolded) == "function" then ok = pcall(panel.SetFolded, panel, false) end
                if ok then
                    navAt = now + 1.25
                    status = "selecting halloween tier " .. tostring(index)
                else
                    claimRetry[key] = now + 30
                    closeOwnedUi()
                    status = "tier navigation unavailable; retrying later"
                end
            else
                claimRetry[key] = now + 30
                closeOwnedUi()
                status = "select halloween tier " .. tostring(index)
            end
            return
        end
        local buy = path(tier, "Bottom", "Main", "Buy")
        local displayedCost = priceOf(buy)
        if not buy or not buy:IsA("GuiButton") or not visible(buy) or displayedCost ~= cost or state.Candy < displayedCost then
            status = "waiting for the tier buy button"
            return
        end
        if ctx.clickButton then
            local ok, accepted = pcall(ctx.clickButton, buy)
            if ok and accepted then
                pending = {key = key, at = now, candy = state.Candy}
                status = "claiming halloween tier " .. tostring(index)
            else
                claimRetry[key] = now + 5
                closeOwnedUi()
                status = "tier click unavailable"
            end
        end
    end
    function adapter:Tick(s)
        if destroyed then return end
        local now = os.clock()
        if ctx.isEnabled and not ctx.isEnabled() then clearTarget(); closeOwnedUi(); return end
        lastActorName = s and s.actor and HalloweenQuestRules.Character(s.actor.ActorName) or nil
        if s and s.role == "Lobby" then observedLobby, roundStarted = true, nil end
        if s and s.role ~= "Lobby" and lastRole == "Lobby" and observedLobby then roundStarted = now end
        if not s or s.character ~= lastCharacter or s.role ~= lastRole then
            clearTarget()
            candidates, scanAt, yieldCollection = {}, 0, false
            lastCharacter, lastRole = s and s.character, s and s.role
        end
        if not s or s.role ~= "Lobby" then closeOwnedUi() end
        if observeCandy then observeCandy(s, now) end
        if s and (s.damaged or s.underAttack or s.incomingAttack or s.fleeing or s.movementLocked) then clearTarget() end
        if ownPromptUntil and (not s or s.character ~= player.Character or s.damaged or s.underAttack or s.incomingAttack or s.fleeing or s.movementLocked) then release() end
        if ownPromptUntil and now >= ownPromptUntil then ownPromptUntil, ownPrompt = nil, nil end
        if collectionEnabled("candy") or collectionEnabled("pumpkin") then loadModules() end
        if heldUntil and (now >= heldUntil or not s or s.character ~= player.Character or s.damaged or s.underAttack or s.incomingAttack or s.fleeing) then release() end
        if not collectionEnabled("candy") and not collectionEnabled("pumpkin") then clearTarget() end
        if not settings.FocusHalloweenTiers and not settings.AutoHalloweenGeneralQuests then
            if lastFocus then choices, questTasks, pending, questStatus = {}, {}, nil, ""; closeOwnedUi() end
            lastFocus = false
            return
        end
        lastFocus = true
        loadModules()
        eventAllowed = activeEvent()
        if not eventAllowed then choices, questTasks, questStatus = {}, {}, "halloween event ended"; status = questStatus; closeOwnedUi(); clearTarget(); return end
        if now < refreshAt then return end
        refreshAt = now + 0.75
        refreshChoices()
        local state = eventState()
        local signature = tostring(state.Candy) .. ":" .. tostring(value(path(state.Folder, "Purchases")))
        if signature ~= stateSignature then stateSignature = signature; failures = {} end
        if dialogueVisible() then
            closeOwnedUi()
            status = "waiting for dialogue"
            return
        end
        if settings.FocusHalloweenTiers then tickClaims(s, state)
        else pending = nil; closeOwnedUi(); status = "general halloween quests enabled" end
    end
    local function rootOf(object)
        if not object then return nil end
        if object:IsA("BasePart") then return object end
        return object:FindFirstChild("Root") or object.PrimaryPart or object:FindFirstChildWhichIsA("BasePart", true)
    end
    local function lineOfSight(s, root, model)
        local params = RaycastParams.new()
        params.FilterType = Enum.RaycastFilterType.Exclude
        params.RespectCanCollide = true
        params.FilterDescendantsInstances = {s.character, model}
        local hit = world:Raycast(s.root.Position, root.Position - s.root.Position, params)
        return not hit
    end
    local function canCollect(s)
        if destroyed or not s or not s.root or not s.humanoid or s.humanoid.Health <= 0 or s.character ~= player.Character then return false end
        if ctx.isEnabled and not ctx.isEnabled() then return false end
        if s.role ~= "Survivor" and s.role ~= "Killer" then return false end
        if s.movementLocked or s.root.Anchored or s.damaged or s.underAttack or s.incomingAttack or s.fleeing or s.healing or s.generatorBusy or s.itemUsing then return false end
        if s.role == "Survivor" and (tonumber(s.killerDistance) or math.huge) < 34 then return false end
        if s.role == "Killer" and s.targetRoot and s.targetRoot.Parent then
            local distance = (s.targetRoot.Position - s.root.Position).Magnitude
            if distance < 24 or distance <= 120 and lineOfSight(s, s.targetRoot, s.targetModel or s.targetRoot.Parent) then return false end
        end
        return activeEvent()
    end
    local function candyState(model, root)
        local state = {prompts = {}, parts = {}, promptCount = 0, enabledCount = 0, partCount = 0, visibleCount = 0}
        if not model or not model.Parent or not root or not root.Parent then state.missing = true; return state end
        for _, object in ipairs(model:GetDescendants()) do
            if object:IsA("ProximityPrompt") then
                state.promptCount += 1
                state.prompts[object] = object.Enabled
                if object.Enabled then state.enabledCount += 1 end
            elseif object ~= root and object:IsA("BasePart") then
                state.partCount += 1
                local alpha = 1 - (1 - (tonumber(object.Transparency) or 0)) * (1 - (tonumber(object.LocalTransparencyModifier) or 0))
                if alpha < 0.96 then state.visibleCount += 1; state.parts[object] = true end
            end
        end
        state.inactive = state.promptCount > 0 and state.enabledCount == 0 or state.partCount > 0 and state.visibleCount == 0
        return state
    end
    local function baseOf(model)
        local ok, base = pcall(function() return model:GetAttribute("Base") end)
        return ok and base or nil
    end
    local function candyReady(candidate)
        local current = candyState(candidate.model, candidate.root)
        if current.missing then return false, current end
        local blocked = spent[candidate.model]
        if blocked then
            if current.inactive then blocked.inactive = true; return false, current end
            local base = baseOf(candidate.model)
            if blocked.inactive or candidate.root ~= blocked.root or candidate.model.Parent ~= blocked.parent
                or base ~= nil and blocked.base ~= nil and base ~= blocked.base then
                spent[candidate.model], retry[candidate.model] = nil, nil
            else return false, current end
        end
        return not current.inactive, current
    end
    local function finishCandy(entry, reason)
        if target ~= entry then return end
        local state = candyState(entry.model, entry.root)
        spent[entry.model] = {root = entry.root, parent = entry.model.Parent, base = baseOf(entry.model), inactive = state.inactive or state.missing}
        retry[entry.model] = os.clock() + 0.2
        clearTarget()
        scanAt, yieldCollection = 0, true
        status = reason == "unavailable" and "candy no longer available" or "candy collected"
    end
    local function currencyValue()
        local currency = path(player, "PlayerData", "EventCurrency", eventName, "Candy")
        return currency, tonumber(value(currency))
    end
    observeCandy = function(s, now)
        local entry = target
        if not entry or entry.kind ~= "candy" then return false end
        local state = candyState(entry.model, entry.root)
        local initial = entry.initial
        if state.missing or entry.model.Parent ~= entry.parent or state.inactive or initial and initial.visibleCount > 0 and state.visibleCount == 0
            or initial and initial.promptCount > 0 and state.promptCount == 0 then
            finishCandy(entry, entry.attemptAt and "collected" or "unavailable")
            return true
        end
        local prompt = entry.attemptedPrompt
        if prompt and (not prompt.Parent or not prompt.Enabled) then finishCandy(entry, "collected"); return true end
        if entry.attemptAt and now - entry.attemptAt <= 2.5 and s and s.character == entry.character and s.root
            and (entry.root.Position - s.root.Position).Magnitude <= 6 then
            local currency, amount = currencyValue()
            if currency and currency == entry.currency and amount and entry.currencyBefore and amount > entry.currencyBefore then
                finishCandy(entry, "collected")
                return true
            end
        end
        return false
    end
    local function watchCandy(folder)
        if not folder or os.clock() < watchAt then return end
        watchAt = os.clock() + 1
        local binder = modules.candyBinder
        if not binder or type(binder.FromInstance) ~= "function" then return end
        local ok, bound = pcall(binder.FromInstance, binder, folder)
        if not ok or not bound then return end
        local previous = candyConnections[folder]
        if previous and previous.bound == bound then return end
        if previous then pcall(function() previous.connection:Disconnect() end); candyConnections[folder] = nil end
        local connected, connection = pcall(function()
            return bound.Network.OnClientEvent:Connect(function(action, position, collector)
                local entry = target
                if destroyed or action ~= "Collected" or collector ~= player or typeof(position) ~= "Vector3"
                    or not entry or entry.kind ~= "candy" or entry.model.Parent ~= folder or not entry.attemptAt
                    or os.clock() - entry.attemptAt > 2.5 or not entry.root.Parent then return end
                if (position - entry.root.Position).Magnitude <= 2 then finishCandy(entry, "collected") end
            end)
        end)
        if connected and connection then candyConnections[folder] = {bound = bound, connection = connection} end
    end
    local function scan()
        if os.clock() < scanAt then return end
        scanAt = os.clock() + 1.5
        candidates = {}
        local ingame = path(world, "Map", "Ingame")
        local map = ingame and (ingame:FindFirstChild("Map") or ingame)
        if not map then return end
        local candyFolder = map:FindFirstChild("CurrencySpawns", true)
        local pumpkinFolder = map:FindFirstChild("PUMPKINS_SPAWNERS", true)
        watchCandy(candyFolder)
        for folder, connection in pairs(candyConnections) do
            if folder ~= candyFolder then pcall(function() connection.connection:Disconnect() end); candyConnections[folder] = nil end
        end
        for _, entry in ipairs({{folder = candyFolder, name = "C00lCandy", kind = "candy"}, {folder = pumpkinFolder, name = "Pumpkin", kind = "pumpkin"}}) do
            if entry.folder then
                for _, model in ipairs(entry.folder:GetChildren()) do
                    local root = model:IsA("Model") and model.Name == entry.name and rootOf(model)
                    if root and root:IsA("BasePart") then candidates[#candidates + 1] = {kind = entry.kind, model = model, root = root} end
                end
            end
        end
    end
    local function stopAttempt(entry, now)
        retry[entry.model] = now + 8
        clearTarget()
        status = "pickup unavailable; moving on"
    end
    function adapter:Update(s)
        if not canCollect(s) then clearTarget(); return nil end
        local now = os.clock()
        if observeCandy(s, now) or yieldCollection then yieldCollection = false; return nil end
        if target and (not target.model.Parent or not target.root.Parent) then clearTarget(); scanAt = 0; return nil end
        if target and target.kind ~= "candy" and now - approachAt > 14 then retry[target.model] = now + 20; clearTarget(); return nil end
        if target and ((target.kind == "candy" and not collectionEnabled("candy")) or (target.kind == "pumpkin" and (not collectionEnabled("pumpkin") or s.role ~= "Killer"))) then clearTarget() end
        if not target then
            scan()
            local best, bestDistance, initial
            for _, candidate in ipairs(candidates) do
                local enabled = candidate.kind == "candy" and collectionEnabled("candy") or candidate.kind == "pumpkin" and collectionEnabled("pumpkin") and s.role == "Killer"
                if enabled and candidate.model.Parent and candidate.root.Parent and now >= (retry[candidate.model] or 0) then
                    local ready, snapshot = true, nil
                    if candidate.kind == "candy" then ready, snapshot = candyReady(candidate) end
                    local radius = candidate.kind == "pumpkin" and (settings.PumpkinRadius or 14) or s.role == "Killer" and (settings.KillerCandyRadius or 10) or (settings.CandyRadius or 28)
                    local distance = (candidate.root.Position - s.root.Position).Magnitude
                    if ready and distance <= radius and (not bestDistance or distance < bestDistance) and lineOfSight(s, candidate.root, candidate.model) then
                        best, bestDistance, initial = candidate, distance, snapshot
                    end
                end
            end
            if best then
                target = {kind = best.kind, model = best.model, root = best.root, parent = best.model.Parent, initial = initial, character = s.character,
                    attempts = 0, bestDistance = bestDistance, progressAt = now}
                approachAt = now
            end
        end
        local entry = target
        if not entry then return nil end
        local distance = (entry.root.Position - s.root.Position).Magnitude
        local arrival = entry.kind == "candy" and 3 or 4
        if entry.kind == "candy" then
            watchCandy(entry.model.Parent)
            if distance < entry.bestDistance - 0.75 then entry.bestDistance, entry.progressAt = distance, now end
            if distance > 4.5 and (now - approachAt > 8 or now - entry.progressAt > 2.5) then stopAttempt(entry, now); return nil end
            local focused = true
            if ctx.focusPickup then
                local ok, accepted = pcall(ctx.focusPickup, entry.root)
                focused = ok and accepted ~= false
                if focused then focusRoot = entry.root end
            end
            local onScreen = lineOfSight(s, entry.root, entry.model)
            if ctx.pickupVisible then local ok, result = pcall(ctx.pickupVisible, entry.root); onScreen = ok and result == true and onScreen end
            if not focused or not onScreen then release() end
            if distance <= 4.5 then
                entry.nearAt = entry.nearAt or now
                if now - entry.nearAt > 2.8 or entry.attempts >= 2 and now >= (entry.nextAttemptAt or 0) then stopAttempt(entry, now); return nil end
                if focused and onScreen and now >= (entry.nextAttemptAt or 0) and entry.attempts < 2 then
                    local prompt, fallbackPrompt
                    for _, object in ipairs(entry.model:GetDescendants()) do
                        if object:IsA("ProximityPrompt") and object.Enabled then
                            fallbackPrompt = fallbackPrompt or object
                            if object.MaxActivationDistance > 0 then prompt = object; break end
                        end
                    end
                    local currency, amount = currencyValue()
                    entry.currency, entry.currencyBefore, entry.attemptAt = currency, amount, now
                    entry.attemptedPrompt = prompt or fallbackPrompt
                    local started = false
                    if prompt and ctx.interactPrompt then
                        local ok, accepted = pcall(ctx.interactPrompt, prompt, s)
                        started = ok and accepted == true
                        if started then ownPrompt, ownPromptUntil = prompt, now + math.max(0.12, prompt.HoldDuration + 0.12) end
                    end
                    if not started then
                        local ok, accepted
                        if ctx.setInteractionKey then ok, accepted = pcall(ctx.setInteractionKey, Enum.KeyCode.F, true, adapter)
                        elseif ctx.input and type(ctx.input.SetKey) == "function" then ok, accepted = pcall(ctx.input.SetKey, ctx.input, Enum.KeyCode.F, true) end
                        if ok and accepted then heldUntil, started = now + 0.62, true end
                    end
                    if target ~= entry then release(); yieldCollection = false; return nil end
                    if started then entry.attempts += 1 else entry.attemptAt, entry.currencyBefore = nil, nil end
                    entry.nextAttemptAt, pressAt = now + 1.2, now
                end
            else
                entry.nearAt = nil
            end
        end
        return {kind = entry.kind, goal = entry.root.Position, targetModel = entry.model, targetRoot = entry.root, arrival = arrival, sprint = false,
            label = entry.kind == "candy" and "collecting candy" or "smashing pumpkin"}
    end
    function adapter:QuestChoices()
        return (settings.FocusHalloweenTiers or settings.AutoHalloweenGeneralQuests) and choices or {}
    end
    function adapter:GetQuestTasks()
        if destroyed or not eventAllowed or ctx.isEnabled and not ctx.isEnabled() then return {} end
        local selected = {}
        for _, quest in ipairs(questTasks) do
            if HalloweenQuestRules.CategoryEnabled(settings, quest.Category)
                and (not quest.LiveObjective or HalloweenQuestRules.Incomplete(quest.LiveQuest, quest.LiveObjective)) then selected[#selected + 1] = quest end
        end
        return selected
    end
    function adapter:GetRoundAge()
        return roundStarted and math.max(0, os.clock() - roundStarted) or nil
    end
    function adapter:SetQuestStatus(text)
        questStatus = tostring(text or "")
    end
    function adapter:GetQuestStatus()
        if not settings.FocusHalloweenTiers and not settings.AutoHalloweenGeneralQuests then return "halloween quest actions are off" end
        if questStatus ~= "" then return questStatus end
        local first = self:GetQuestTasks()[1]
        return first and (first.Description .. " (" .. first.Current .. "/" .. first.Target .. ")") or "waiting for active halloween quest data"
    end
    function adapter:GetStatus()
        return status
    end
    function adapter:IsBusy()
        return not destroyed and settings.FocusHalloweenTiers == true and lastRole == "Lobby" and not dialogueVisible()
            and (openedByUs == true or pending ~= nil or menuSession ~= nil or navAt ~= nil and os.clock() < navAt)
    end
    function adapter:Cancel()
        clearTarget()
        yieldCollection = false
    end
    function adapter:Reset()
        clearTarget()
        closeOwnedUi()
        pending, choices, candidates, refreshAt, scanAt, navAt = nil, {}, {}, 0, 0, nil
        failures, claimRetry, status = {}, {}, ""
        questTasks, questStatus, roundStarted, observedLobby = {}, "", nil, false
        lastCharacter, lastRole, yieldCollection = nil, nil, false
        table.clear(spent)
        table.clear(retry)
        for folder, record in pairs(candyConnections) do pcall(function() record.connection:Disconnect() end); candyConnections[folder] = nil end
        watchAt = 0
    end
    function adapter:Destroy()
        if destroyed then return end
        destroyed = true
        self:Reset()
        for thread in pairs(tasks) do pcall(task.cancel, thread) end
        table.clear(tasks)
    end
    return adapter
end

local HookPromptRules = {}
function HookPromptRules.Key(text, image, labels)
    local cleaned = tostring(text or ""):gsub("<[^>]*>", ""):gsub("%s+", ""):lower()
    local arrows = {["↑"] = "W", ["←"] = "A", ["↓"] = "S", ["→"] = "D"}
    if arrows[cleaned] then return arrows[cleaned] end
    for key, label in pairs(labels or {W = "w", A = "a", S = "s", D = "d"}) do
        if cleaned ~= "" and cleaned == tostring(label):lower():gsub("%s+", "") then return key end
    end
    local icon = tostring(image or ""):lower()
    for _, name in ipairs({"Left", "Right", "Up", "Down"}) do
        if icon:find("dpad" .. name:lower(), 1, true) then return "DPad" .. name end
    end
    return nil
end
function HookPromptRules.IsCurrent(x, width, imageTransparency, textTransparency)
    return type(x) == "number" and type(width) == "number"
        and math.abs(x - 0.5) <= 0.12 and width >= 0.255
        and (tonumber(imageTransparency) or 1) < 0.2 and (tonumber(textTransparency) or 1) < 0.2
end
do
    local up, zero = Vector3.new(0, 1, 0), Vector3.new(0, 0, 0)
    local old = {
        new = Ability.new, Reset = Ability.Reset, Destroy = Ability.Destroy,
        Plan = Ability._PlanSequence, Sequence = Ability._UpdateSequence,
        Tactical = Ability.GetTacticalIntent, Native = Ability._UpdateNative,
        Maintain = Ability.Maintain, InitialGoal = Ability._VeerInitialGoal,
        WantsSkate = Ability._VeerWantsSkate
    }
    local function flat(v) return Vector3.new(v.X, 0, v.Z) end
    local function unit(v, fallback) return v.Magnitude > 0.001 and v.Unit or fallback or Vector3.new(1, 0, 0) end
    local function number(v, fallback)
        return type(v) == "number" and v == v and math.abs(v) < math.huge and v or fallback
    end
    local function pivot(object)
        if not object or not object.Parent then return nil end
        if object:IsA("BasePart") then return object.CFrame end
        if object:IsA("Model") then return object:GetPivot() end
    end
    local function near(a, b, distance) return flat(a - b).Magnitude < distance end
    local function isVeer(actor) return actor and actor.ActorName == "Veeronica" end
    local function enabled(self)
        local settings = self.ctx.settings or {}
        return not self.destroyed and settings.Abilities ~= false and settings.CharacterCombos ~= false
            and (not self.ctx.isEnabled or self.ctx.isEnabled())
    end
    function Ability:_VeerWork(actor)
        local map = workspace:FindFirstChild("Map")
        map = map and (map:FindFirstChild("Ingame") or map)
        local state = self.veerWork
        if not state or state.actor ~= actor or state.rig ~= actor.Rig or state.map ~= map then
            state = {actor = actor, rig = actor.Rig, map = map, rejected = {}, paths = {}, known = {}, nextFind = 0}
            self.veerWork = state
        end
        return state
    end
    function Ability:_VeerSpacing()
        return math.floor(math.clamp(number((self.ctx.settings or {}).GraffitiMinSpacing, 45), 15, 120) / 5 + 0.5) * 5
    end
    function Ability:GetGraffiti(actor)
        local result, seen = {}, {}
        local state = isVeer(actor) and self:_VeerWork(actor) or nil
        local function include(object, visual)
            if not object or seen[object] or not object.Parent or not object:IsDescendantOf(workspace) then return end
            if visual and (visual.Dead or visual.Owner and visual.Owner ~= self.player) then return end
            if object:GetAttribute("Destroyed") == true then return end
            local cf = pivot(object)
            if not cf then return end
            seen[object] = true
            local progress = number(object:GetAttribute("Progression"), 0)
            local completed = object:GetAttribute("Completed")
            local entry = {model = object, root = object, visual = visual, point = cf.Position, pivot = cf,
                normal = unit(flat(-cf.LookVector)), progress = progress,
                complete = completed == true or completed == nil and progress >= 100}
            result[#result + 1] = entry
            if state then state.known[object] = true end
        end
        for object, visual in pairs(actor and actor.SprayVisuals or {}) do
            if type(visual) == "table" then include(visual.Root or object, visual) end
        end
        local tag = actor and actor.Tags and actor.Tags.Spray
        if type(tag) == "string" then
            local ok, tagged = pcall(function() return game:GetService("CollectionService"):GetTagged(tag) end)
            if ok and type(tagged) == "table" then for _, object in ipairs(tagged) do include(object) end end
        end
        if state then
            for object in pairs(state.known) do
                if object.Parent and object:IsDescendantOf(workspace) and object:GetAttribute("Destroyed") ~= true then include(object)
                else state.known[object] = nil end
            end
        end
        return result
    end
    function Ability:_VeerSeparated(point, entries, ignored)
        local spacing = self:_VeerSpacing()
        for _, entry in ipairs(entries) do
            if (ignored == nil or entry.model ~= ignored) and near(point, entry.point, spacing - 0.001) then return false end
        end
        return true
    end
    function Ability:_VeerThreat(s)
        if not s or not s.root or not s.humanoid then return true end
        if s.humanoid.Health <= 0 or s.root.Anchored or s.character:GetAttribute("Ragdolling")
            or s.character:GetAttribute("Stunned") then return true end
        local target = s.killerRoot
        if not target or not target.Parent then return false end
        local delta = flat(s.root.Position - target.Position)
        local distance = delta.Magnitude
        if s.damaged and distance < 85 or s.incomingAttack and distance < 110 then return true end
        if distance > 75 then return false end
        if s.fleeing or s.underAttack then return true end
        if not self:LOS(s.root, target) then return false end
        if distance <= 25 then return true end
        local toward = unit(delta)
        return distance < 60 and flat(target.AssemblyLinearVelocity):Dot(toward) > 3
            and unit(flat(target.CFrame.LookVector)):Dot(toward) > 0.3
    end
    function Ability:_VeerWantsSkate(s, actor)
        if not enabled(self) or not s or not s.root or not s.humanoid or s.humanoid.Health <= 0 then return false end
        if self:_VeerThreat(s) then return true end
        if s.fleeing then
            local calm = {}
            for key, v in pairs(s) do calm[key] = v end
            calm.fleeing = false
            return old.WantsSkate(self, calm, actor)
        end
        return old.WantsSkate(self, s, actor)
    end
    function Ability:_VeerFloor(s, point, params)
        local movement = self.ctx.getMovement and self.ctx.getMovement()
        if not movement then return nil end
        params = params or movement:_rayParams(s.character)
        local hit = workspace:Raycast(point + up * 5, -up * 16, params)
        if not movement:_safeSurface(hit) then return nil end
        local standing = hit.Position + up * movement:_standHeight(s.root, s.humanoid)
        if math.abs(standing.Y - point.Y) > 6 then return nil end
        if workspace:Raycast(hit.Position + up * 0.3, up * (movement:_standHeight(s.root, s.humanoid) + s.root.Size.Y * 0.5), params) then return nil end
        return standing
    end
    function Ability:_VeerWallArea(point, normal, part, params, existing)
        if not part or not part.Parent or not part:IsA("BasePart") or not part.CanCollide or math.abs(normal.Y) > 0.2 then return false end
        local tangent = unit(normal:Cross(up))
        local offsets = existing and {0} or {-2.8, 0, 2.8}
        for _, x in ipairs(offsets) do
            for _, y in ipairs(offsets) do
                local probe = point + tangent * x + up * y
                local hit = workspace:Raycast(probe + normal * 1.5, -normal * 3, params)
                if not hit or hit.Instance ~= part or hit.Normal:Dot(normal) < 0.97
                    or math.abs((hit.Position - point):Dot(normal)) > 0.25 then return false end
            end
        end
        return true
    end
    function Ability:_VeerWall(s, actor, point, normal, part, anchor)
        normal = unit(flat(normal))
        local movement = self.ctx.getMovement and self.ctx.getMovement()
        if not movement then return nil end
        local params = movement:_rayParams(s.character)
        local distance = math.clamp(number(actor.Config and actor.Config.VandalismDistanceCheck, 7) - 2.5, 2.5, 4.5)
        local goal = self:_VeerFloor(s, point + normal * distance, params)
        if not goal then return nil end
        local aimed = Vector3.new(point.X, goal.Y, point.Z)
        if anchor and math.abs(point.Y - aimed.Y) > 1.4 then return nil end
        if not self:_VeerWallArea(aimed, normal, part, params, anchor ~= nil) then return nil end
        if not movement:_bodyClear(goal, goal + normal * 0.7, normal, movement:_standHeight(s.root, s.humanoid),
            math.max(4, movement:_standHeight(s.root, s.humanoid) + s.root.Size.Y * 0.5), 1.1, params) then return nil end
        return {position = aimed, normal = normal, part = part, goal = goal, anchor = anchor}
    end
    function Ability:_VeerResumeWall(s, actor, entry)
        local params = self:_PredictionParams(actor, nil, s.root.CollisionGroup)
        for _, normal in ipairs({entry.normal, -entry.normal}) do
            local hit = workspace:Raycast(entry.point + normal * 1.2, -normal * 2.8, params)
            if hit and math.abs(hit.Normal.Y) < 0.2 and hit.Normal:Dot(normal) > 0.95 then
                local wall = self:_VeerWall(s, actor, hit.Position, hit.Normal, hit.Instance, entry.model)
                if wall then return wall end
            end
        end
    end
    function Ability:_VeerFindWall(s, actor, entries)
        local state, now = self:_VeerWork(actor), s.now or os.clock()
        if now < state.nextFind then return nil end
        state.nextFind = now + 1.5
        local params = self:_PredictionParams(actor, nil, s.root.CollisionGroup)
        local reach = math.clamp(self:_VeerSpacing() * 1.7, 60, 150)
        local best, bestScore
        for i = 0, 15 do
            local angle = i * math.pi / 8
            local heading = Vector3.new(math.cos(angle), 0, math.sin(angle))
            local hit = workspace:Raycast(s.root.Position, heading * reach, params)
            if hit and hit.Instance:IsA("BasePart") and hit.Instance.CanCollide and math.abs(hit.Normal.Y) < 0.2 then
                local normal = unit(flat(hit.Normal))
                local tangent = unit(normal:Cross(up))
                for _, offset in ipairs({0, -7, 7}) do
                    local point = hit.Position + tangent * offset
                    local rejected = false
                    for _, denied in ipairs(state.rejected) do
                        if now < denied.untilTime and near(point, denied.point, 7) then rejected = true; break end
                    end
                    if not rejected and self:_VeerSeparated(point, entries) then
                        local wall = self:_VeerWall(s, actor, point, normal, hit.Instance)
                        if wall then
                            local travel = (wall.goal - s.root.Position).Magnitude
                            local score = -travel
                            for _, entry in ipairs(entries) do score = score + math.min(110, flat(point - entry.point).Magnitude) * 0.2 end
                            if #entries >= 2 then
                                local area = math.abs(flat(entries[2].point - entries[1].point):Cross(flat(point - entries[1].point)).Y)
                                score = score + math.min(25, area / 160)
                            end
                            if s.killerRoot then score = score + math.min(100, (wall.goal - s.killerRoot.Position).Magnitude) * 0.15 end
                            if not bestScore or score > bestScore then best, bestScore = wall, score end
                        end
                    end
                end
            end
        end
        return best
    end
    function Ability:_VeerRemember(sequence)
        if not sequence or not sequence.veerManaged then return end
        local state = self:_VeerWork(sequence.actor)
        state.pending = {wall = sequence.wall, anchor = sequence.anchor, saved = os.clock()}
    end
    function Ability:_VeerCanStatus(actor)
        local mode = actor.State and actor.State.SprayState
        local stateOn = mode == "Idle" or mode == "Spraying" or mode == "Wiping"
        if not stateOn then return false, false end
        local known, playing = false, false
        for _, name in ipairs({"CanIdle", "CanTakeout", "CanSpray"}) do
            local track = actor.Animations and actor.Animations[name]
            if track then
                local ok, active = pcall(function() return track.IsPlaying end)
                if ok and type(active) == "boolean" then known, playing = true, playing or active end
            end
        end
        local spray = actor.Rig and actor.Rig:FindFirstChild("Spray")
        if spray and spray:IsA("BasePart") then
            local ok, transparency = pcall(function() return spray.Transparency end)
            if ok and type(transparency) == "number" and transparency >= 0.98 then return false, true end
        end
        return (not known or playing), true
    end
    function Ability:_VeerEnsureCan(s, actor, sequence)
        local now, state = s.now or os.clock(), self:_VeerWork(actor)
        local confirmed, stateOn = self:_VeerCanStatus(actor)
        state.wantCan = true
        if confirmed then
            state.ownsCan, state.canRequestAt = true, nil
            sequence.canConfirmedAt = sequence.canConfirmedAt or now
            sequence.canWaitSince, sequence.desyncedAt = nil, nil
            return true
        end
        sequence.canConfirmedAt, sequence.sprayStartedAt = nil, nil
        sequence.phase = "equipping"
        sequence.canWaitSince = sequence.canWaitSince or now
        if now - sequence.canWaitSince >= 6 or (sequence.equipAttempts or 0) >= 3 and now >= (sequence.equipRetry or 0) then
            self:_VeerPauseSpray(s, actor, true)
            return false
        end
        if stateOn then
            sequence.desyncedAt = sequence.desyncedAt or now
            if now - sequence.desyncedAt < 1 then return false end
        else sequence.desyncedAt = nil end
        if now < (sequence.equipRetry or 0) or now < (self.nextAction or 0) then return false end
        if self:Ready(actor, "Vandalism", now) and self:Use(actor, "Vandalism", s) then
            state.ownsCan, state.canRequestAt = true, now
            sequence.equipAttempts = (sequence.equipAttempts or 0) + 1
            sequence.equippedAt, sequence.equipRetry = now, now + 2
        end
        return false
    end
    function Ability:_VeerTryBattery(s, actor)
        local settings = self.ctx.settings or {}
        if not isVeer(actor) or self.destroyed or settings.Abilities == false
            or self.ctx.isEnabled and not self.ctx.isEnabled() then return false end
        local hum, root, now = s.humanoid, s.root, s.now or os.clock()
        if not hum or not root or hum.Health <= 0 or hum.MaxHealth <= 0
            or hum.Health > hum.MaxHealth * 0.8 then return false end
        if self:_VeerThreat(s) or s.evading or s.incomingAttack or s.damaged or s.hookActive
            or s.quietAbilities or s.movementLocked or actor.State and actor.State.isSkating then return false end
        local charge = actor.Rig and actor.Rig:GetAttribute("BatteryPercent")
        if type(charge) ~= "number" or charge <= 0 then return false end
        if actor.Meta and actor.Meta.BatteryLoopSound then return false end
        if now < (self.nextAction or 0) or not self:Ready(actor, "ActivateBattery", now) then return false end
        local state = self:_VeerWork(actor)
        if now < (state.batteryRetry or 0) then return false end
        if self.sequence and self.sequence.veerManaged then self:_VeerPauseSpray(s, actor) end
        state.nextSprayAt = math.max(state.nextSprayAt or 0, now + 0.75)
        self:_VeerCloseSpray(s, actor)
        if state.closeCan then return true end
        local _, stateOn = self:_VeerCanStatus(actor)
        if stateOn then
            state.wantCan, state.ownsCan, state.closeCan = false, true, true
            self:_VeerCloseSpray(s, actor)
            if state.closeCan then return true end
            state.batteryRetry = now + 3
        end
        if now < (self.nextAction or 0) then return true end
        if self:Use(actor, "ActivateBattery", s, nil, nil, 3) then
            state.batteryRetry = now + 3
            return true
        end
        return false
    end
    function Ability:_VeerCloseSpray(s, actor)
        local state, now = self:_VeerWork(actor), s.now or os.clock()
        if state.wantCan == true then
            state.closeCan, state.closeSince, state.closeAttempts = nil, nil, nil
            return
        end
        local _, stateOn = self:_VeerCanStatus(actor)
        if state.ownsCan and state.wantCan == false and stateOn then state.closeCan = true end
        if not state.closeCan then return end
        if not stateOn then
            if state.canRequestAt and now - state.canRequestAt < 2 then return end
            state.closeCan, state.closeAt, state.closeSince, state.closeAttempts = nil, nil, nil, nil
            state.ownsCan, state.canRequestAt = false, nil
            return
        end
        state.closeSince = state.closeSince or now
        if now - state.closeSince >= 5 or (state.closeAttempts or 0) >= 2 and now >= (state.closeAt or 0) then
            state.closeCan, state.closeAt, state.closeSince, state.closeAttempts = nil, nil, nil, nil
            state.ownsCan, state.canRequestAt = false, nil
            state.nextSprayAt = math.max(state.nextSprayAt or 0, now + 2)
            return
        end
        self:_SprayInput(actor, "Idle")
        if now >= (state.closeAt or 0) and now >= (self.nextAction or 0) and self:Ready(actor, "Vandalism", now) then
            if self:Use(actor, "Vandalism", s) then
                state.closeAt, state.canRequestAt = now + 1.5, nil
                state.closeAttempts = (state.closeAttempts or 0) + 1
            end
        end
    end
    function Ability:_VeerPauseSpray(s, actor, reject)
        local sequence = self.sequence
        if not sequence or not sequence.veerManaged or sequence.actor ~= actor then return end
        self:_VeerRemember(sequence)
        local state = self:_VeerWork(actor)
        if reject then
            state.nextSprayAt = math.max(state.nextSprayAt or 0, (s.now or os.clock()) + 3)
            state.rejected[#state.rejected + 1] = {point = sequence.wall.position, untilTime = (s.now or os.clock()) + 12}
            if #state.rejected > 24 then table.remove(state.rejected, 1) end
            if not sequence.anchor then state.pending = nil end
        end
        state.wantCan = false
        state.closeCan = state.ownsCan == true
        self:_SprayInput(actor, "Idle")
        self.sequence = nil
        self:_ClearAttackFacing()
        self.aimRoot, self.aimPosition, self.aimUntil = nil, nil, 0
        self:_VeerCloseSpray(s, actor)
    end
    function Ability:_VeerPlanGraffiti(s, actor)
        local state, now = self:_VeerWork(actor), s.now or os.clock()
        local sequence = self.sequence
        if sequence and (not sequence.veerManaged or sequence.actor ~= actor) then self.sequence = nil; sequence = nil end
        local unsafe = not enabled(self) or not s.root or not s.humanoid or s.humanoid.Health <= 0
            or self:_VeerThreat(s) or actor.State and actor.State.isSkating
            or s.evading or s.movementLocked or s.character:GetAttribute("Ragdolling") or s.character:GetAttribute("Stunned")
            or state.route ~= nil and self:_VeerWantsSkate(s, actor)
            or self.veerLaunch and self.veerLaunch.actor == actor and now - self.veerLaunch.at < 1.2
        if unsafe then self:_VeerPauseSpray(s, actor); return nil end
        if sequence and sequence.cancelled then self:_VeerPauseSpray(s, actor); sequence = nil end
        if sequence then
            if now > sequence.expires or sequence.noProgressSince and now - sequence.noProgressSince > 10
                or now - (sequence.advancedAt or sequence.began) > 4 then
                self:_VeerPauseSpray(s, actor, true)
                return nil
            end
            if not sequence.wall.part.Parent or sequence.anchor and (not sequence.anchor.Parent or sequence.anchor:GetAttribute("Destroyed")) then
                self:_VeerPauseSpray(s, actor, true)
                state.pending = nil
                return nil
            end
            return sequence
        end
        self:_VeerCloseSpray(s, actor)
        if state.closeCan or now < (state.nextSprayAt or 0) then return nil end
        local entries, wall, anchoredProgress = self:GetGraffiti(actor), nil, 0
        local unfinished, closest = false, math.huge
        for _, entry in ipairs(entries) do
            if not entry.complete then
                unfinished = true
                local rejected = false
                for _, denied in ipairs(state.rejected) do
                    if now < denied.untilTime and near(entry.point, denied.point, 7) then rejected = true end
                end
                local distance = (entry.point - s.root.Position).Magnitude
                if not rejected and distance < closest then
                    local candidate = self:_VeerResumeWall(s, actor, entry)
                    if candidate then wall, closest, anchoredProgress = candidate, distance, entry.progress end
                end
            end
        end
        local remembered = state.pending
        if not wall and not unfinished and remembered and now - remembered.saved < 90 and not remembered.anchor then
            local oldWall = remembered.wall
            if oldWall.part and oldWall.part.Parent and self:_VeerSeparated(oldWall.position, entries) then
                wall = self:_VeerWall(s, actor, oldWall.position, oldWall.normal, oldWall.part)
            end
            if not wall then state.pending = nil end
        end
        if not wall and not unfinished and #entries < 3 and (s.killerDistance or math.huge) >= 55 then
            wall = self:_VeerFindWall(s, actor, entries)
        end
        if not wall then return nil end
        sequence = {kind = "Graffiti", veerManaged = true, actor = actor, wall = wall, anchor = wall.anchor,
            phase = "approach", began = now, expires = now + 90, progress = anchoredProgress, progressAt = now,
            lastPosition = s.root.Position, movingAt = now, attempts = 0}
        self.sequence = sequence
        state.wantCan = true
        state.pending = {wall = wall, anchor = wall.anchor, saved = now}
        return sequence
    end
    function Ability:_PlanSequence(s)
        local actor = s.actor or self:GetActor()
        if isVeer(actor) then return self:_VeerPlanGraffiti(s, actor) end
        return old.Plan(self, s)
    end
    function Ability:_VeerApplyAimNow(s)
        local movement = self.ctx.getMovement and self.ctx.getMovement()
        if movement and movement._attackAimStep then movement:_attackAimStep(0, true) end
        if movement and movement._cameraStep then movement:_cameraStep(s.now or os.clock(), 0) end
    end
    function Ability:_VeerAimSpray(s, sequence)
        local point = sequence.wall.position
        self:AimPoint(point, 0.6)
        self:_TrackAttackPoint(point, 0.6)
        if self.faceCast and self.ctx.attackFace then
            self.faceCast.veerSpray = true
            self.ctx.attackFace(point, 0.6, self.faceCast.predictor, {exactCamera = true, aimOrigin = s.root})
            self:_VeerApplyAimNow(s)
        end
    end
    function Ability:_VeerSprayAligned(s, actor, wall)
        local delta = wall.position - s.root.Position
        if flat(s.root.Position - wall.goal).Magnitude > 0.65 or math.abs(s.root.Position.Y - wall.goal.Y) > 1.2 then return false end
        if delta.Magnitude > number(actor.Config and actor.Config.VandalismDistanceCheck, 7) - 0.25 then return false end
        local forward = unit(flat(s.root.CFrame.LookVector))
        if forward:Dot(-wall.normal) < 0.96 or forward:Dot(unit(flat(delta))) < 0.985 then return false end
        local params = self:_PredictionParams(actor, nil, s.root.CollisionGroup)
        if wall.anchor then
            local exclusions = params.FilterDescendantsInstances
            exclusions[#exclusions + 1] = wall.anchor
            params.FilterDescendantsInstances = exclusions
        end
        local hit = workspace:Raycast(s.root.Position, forward * (delta.Magnitude + 0.5), params)
        return hit ~= nil and hit.Instance == wall.part and (hit.Position - wall.position).Magnitude < 1
            and hit.Normal:Dot(wall.normal) > 0.97
    end
    function Ability:_VeerAdvanceSpray(s, actor)
        local sequence = self:_VeerPlanGraffiti(s, actor)
        if not sequence then self:_VeerCloseSpray(s, actor); return false end
        local now, state = s.now or os.clock(), self:_VeerWork(actor)
        sequence.advancedAt = now
        local entries = self:GetGraffiti(actor)
        local observed
        for _, entry in ipairs(entries) do
            if entry.model == sequence.anchor or not sequence.anchor and (entry.point - sequence.wall.position).Magnitude < 3.5 then
                observed = entry; break
            end
        end
        if observed then
            sequence.anchor, sequence.wall.anchor = observed.model, observed.model
            state.pending = {wall = sequence.wall, anchor = observed.model, saved = now}
            if observed.complete then
                self.lastGraffitiCompleted = true
                self:_VeerPauseSpray(s, actor)
                state.pending = nil
                return true
            end
            if observed.progress > sequence.progress + 0.01 then
                sequence.progress, sequence.progressAt, sequence.attempts = observed.progress, now, 0
                sequence.noProgressSince, sequence.hasProgress, sequence.alignmentAttempts = now, true, 0
                sequence.expires = now + 30
            end
        elseif sequence.anchor then
            self:_VeerPauseSpray(s, actor, true); state.pending = nil; return false
        end
        local delta = flat(s.root.Position - sequence.wall.goal).Magnitude
        if delta > 0.6 or math.abs(s.root.Position.Y - sequence.wall.goal.Y) > 1.2 then
            if actor.State and actor.State.SprayState == "Spraying" then self:_SprayInput(actor, "Idle") end
            sequence.sprayStartedAt = nil
            sequence.phase = "approach"
            if delta < 7 then self:_VeerEnsureCan(s, actor, sequence) end
            if self.sequence ~= sequence then return true end
            if (s.root.Position - sequence.lastPosition).Magnitude > 1 then
                sequence.lastPosition, sequence.movingAt = s.root.Position, now
            end
            if now - sequence.movingAt > 5 or now > sequence.expires then self:_VeerPauseSpray(s, actor, true) end
            return true
        end
        sequence.movingAt = now
        sequence.noProgressSince = sequence.noProgressSince or now
        if now >= (sequence.nextAreaCheck or 0) then
            sequence.nextAreaCheck = now + 0.5
            local params = self:_PredictionParams(actor, nil, s.root.CollisionGroup)
            sequence.areaValid = self:_VeerWallArea(sequence.wall.position, sequence.wall.normal, sequence.wall.part, params, sequence.anchor ~= nil)
            if not sequence.anchor then sequence.areaValid = sequence.areaValid and self:_VeerSeparated(sequence.wall.position, entries) end
        end
        if not sequence.areaValid then self:_VeerPauseSpray(s, actor, true); return true end
        if not self:_VeerEnsureCan(s, actor, sequence) then return true end
        self:_VeerAimSpray(s, sequence)
        if not self:_VeerSprayAligned(s, actor, sequence.wall) then
            self:_SprayInput(actor, "Idle")
            sequence.phase, sequence.sprayStartedAt = "align", nil
            sequence.alignSince = sequence.alignSince or now
            if now - sequence.alignSince >= 1.25 then
                sequence.alignmentAttempts = (sequence.alignmentAttempts or 0) + 1
                if sequence.alignmentAttempts >= 3 then self:_VeerPauseSpray(s, actor, true); return true end
                local standOff = sequence.alignmentAttempts == 1 and 3.5 or 4.5
                local adjusted = self:_VeerFloor(s, sequence.wall.position + sequence.wall.normal * standOff)
                if not adjusted then self:_VeerPauseSpray(s, actor, true); return true end
                sequence.wall.goal = adjusted
                sequence.phase, sequence.alignSince, sequence.movingAt = "approach", nil, now
            end
            return true
        end
        sequence.alignSince = nil
        if now - sequence.canConfirmedAt < number(actor.Config and actor.Config.VandalismSprayWait, 0.35) then
            sequence.phase = "equipping"
            return true
        end
        if not sequence.sprayStartedAt then sequence.sprayStartedAt, sequence.progressAt = now, now end
        self:_SprayInput(actor, "Spraying")
        sequence.phase = sequence.hasProgress and now - sequence.progressAt < 1.5 and "spraying" or "starting_spray"
        if now - sequence.progressAt > 2.2 then
            self:_SprayInput(actor, "Idle")
            sequence.attempts = sequence.attempts + 1
            if sequence.attempts >= 3 then self:_VeerPauseSpray(s, actor, true); return true end
            local standOff = sequence.attempts == 1 and 3.5 or 4.5
            local adjusted = self:_VeerFloor(s, sequence.wall.position + sequence.wall.normal * standOff)
            if not adjusted then self:_VeerPauseSpray(s, actor, true); return true end
            sequence.wall.goal = adjusted
            sequence.phase, sequence.progressAt, sequence.movingAt, sequence.sprayStartedAt = "align", now, now, nil
        end
        return true
    end
    function Ability:_UpdateSequence(s, actor, own)
        if isVeer(actor) then return self:_VeerAdvanceSpray(s, actor) end
        return old.Sequence(self, s, actor, own)
    end
    function Ability:_VeerEntry(s, actor, entry)
        local cfg = actor.Config or {}
        local range = math.clamp(number(cfg.VandalismRange, 30), 5, 60)
        local width = math.clamp(number(cfg.VandalismWidth, 12) * 0.5 - 1.5, 1, 15)
        local normal, tangent = entry.normal, unit(entry.normal:Cross(up))
        local delta = s.root.Position - entry.point
        local depth = math.clamp(delta:Dot(normal), 3, range - 2)
        local side = math.clamp(delta:Dot(tangent), -width, width)
        local params = self:_PredictionParams(actor, nil, s.root.CollisionGroup)
        local best, bestScore
        for _, offset in ipairs({{depth, side}, {math.min(8, range - 2), 0}, {range * 0.6, 0}}) do
            local point = self:_VeerFloor(s, entry.point + normal * offset[1] + tangent * offset[2], params)
            if point then
                local localPoint = entry.pivot:PointToObjectSpace(point)
                local inVolume = math.abs(localPoint.X) <= width + 0.3 and math.abs(localPoint.Y) <= number(cfg.VandalismWidth, 12) * 0.5 - 0.25
                    and localPoint.Z >= 1 and localPoint.Z <= range
                local hit, checked = self:_DashCast(point, point + normal * 0.5, s.root, params)
                if inVolume and checked and not hit then
                    local distance = (point - s.root.Position).Magnitude
                    if not bestScore or distance < bestScore then best, bestScore = point, distance end
                end
            end
        end
        return best
    end
    local function separation(a, b, point)
        local leg = flat(b - a)
        local fraction = leg:Dot(leg) > 0.001 and math.clamp(flat(point - a):Dot(leg) / leg:Dot(leg), 0, 1) or 0
        return flat(a + leg * fraction - point).Magnitude
    end
    function Ability:_VeerQueuePath(s, actor, entry, goal)
        local state, now = self:_VeerWork(actor), s.now or os.clock()
        if state.pathBusy or now < (state.nextPath or 0) then return end
        local cache = state.paths[entry.model]
        if cache and now - cache.at < 2 and (cache.goal - goal).Magnitude < 7 then return end
        state.pathBusy, state.nextPath = true, now + 0.35
        local movement, origin = self.ctx.getMovement and self.ctx.getMovement(), s.root.Position
        task.spawn(function()
            local path, length, points
            local ok = pcall(function()
                local height = movement and movement:_standHeight(s.root, s.humanoid) or 3
                path = game:GetService("PathfindingService"):CreatePath({AgentRadius = 1.8,
                    AgentHeight = math.clamp(height + s.root.Size.Y * 0.5 + 1, 4, 10),
                    AgentCanJump = (self.ctx.settings or {}).Jump ~= false, AgentCanClimb = true, WaypointSpacing = 4})
                path:ComputeAsync(origin, goal)
                if path.Status ~= Enum.PathStatus.Success then return end
                local waypoints = path:GetWaypoints()
                if #waypoints < 2 or #waypoints > 160 then return end
                local total, previous = 0, origin
                local route = {origin}
                for _, waypoint in ipairs(waypoints) do
                    total, previous = total + (waypoint.Position - previous).Magnitude, waypoint.Position
                    route[#route + 1] = waypoint.Position
                end
                if (previous - goal).Magnitude <= 8 and total <= 500 then length, points = total, route end
            end)
            if path then pcall(function() path:Destroy() end) end
            state.pathBusy = false
            if self.destroyed or self.veerWork ~= state or self.player.Character ~= actor.Rig or not entry.model.Parent then return end
            state.paths[entry.model] = {at = os.clock(), goal = goal, origin = origin, length = ok and length or nil, points = points}
        end)
    end
    function Ability:_VeerRoute(s, actor)
        local state, now = self:_VeerWork(actor), s.now or os.clock()
        local movement = self.ctx.getMovement and self.ctx.getMovement()
        if not movement then return nil end
        local route = state.route
        if route and (not route.entry.model.Parent or route.entry.model:GetAttribute("Destroyed")
            or route.entry.model:GetAttribute("Completed") == false) then state.route, route = nil, nil end
        if route and now < (state.nextRoute or 0) then return route end
        state.nextRoute = now + 0.45
        local params = movement:_rayParams(s.character)
        local best, bestScore
        local entries = self:GetGraffiti(actor)
        table.sort(entries, function(a, b) return (a.point - s.root.Position).Magnitude < (b.point - s.root.Position).Magnitude end)
        for _, entry in ipairs(entries) do
            if entry.complete and (entry.point - s.root.Position).Magnitude < 300 then
                local goal = self:_VeerEntry(s, actor, entry)
                if goal and (not s.killerRoot or (goal - s.killerRoot.Position).Magnitude >= 12) then
                    local direct = movement:_clearLine(s.root.Position, goal, params)
                    local cache = state.paths[entry.model]
                    local distance, points
                    if direct then distance, points = (goal - s.root.Position).Magnitude, {s.root.Position, goal}
                    elseif cache and now - cache.at < 4 and (cache.goal - goal).Magnitude < 7
                        and (cache.origin - s.root.Position).Magnitude < 25 then distance, points = cache.length, cache.points end
                    if not direct then self:_VeerQueuePath(s, actor, entry, goal) end
                    if distance then
                        local clearance = math.huge
                        if s.killerRoot then
                            for i = 2, #(points or {}) do clearance = math.min(clearance, separation(points[i - 1], points[i], s.killerRoot.Position)) end
                        end
                        local score = distance + math.max(0, 22 - clearance) * 5
                        if route and route.entry.model == entry.model then score = score - 8 end
                        if not bestScore or score < bestScore then best, bestScore = {entry = entry, goal = goal, direct = direct}, score end
                    end
                end
            end
        end
        if not best then state.route = nil; return nil end
        if route and route.entry.model == best.entry.model then
            route.entry, route.goal, route.direct = best.entry, best.goal, best.direct
        else
            route = best
            route.mode, route.started = self:_VeerChooseMode(s, actor), now
            route.lastPosition, route.progressAt = s.root.Position, now
            state.route = route
        end
        if (s.root.Position - route.lastPosition).Magnitude > 1 then route.lastPosition, route.progressAt = s.root.Position, now end
        if now - route.progressAt > 4 then state.paths[route.entry.model] = nil; state.route = nil; state.nextRoute = 0; return nil end
        return route
    end
    function Ability:_VeerInitialGoal(s, actor, mode)
        local route = self.veerWork and self.veerWork.route
        if route and mode == self:_VeerModes(actor).mobile and not (actor.State and actor.State.isSkating) then
            local away = s.killerRoot and flat(s.root.Position - s.killerRoot.Position) or route.entry.normal
            return s.root.Position + unit(away, route.entry.normal) * 35
        end
        return old.InitialGoal(self, s, actor, mode)
    end
    function Ability:_VeerLaunchGoal(s, actor, mode)
        local goal = self:_VeerInitialGoal(s, actor, mode)
        if not goal then return nil end
        local desired = unit(flat(goal - s.root.Position))
        local params = self:_PredictionParams(actor, s.killerRoot, s.root.CollisionGroup)
        local best, bestScore
        for _, angle in ipairs({0, 25, -25, 55, -55, 90, -90}) do
            local r = math.rad(angle)
            local heading = Vector3.new(desired.X * math.cos(r) - desired.Z * math.sin(r), 0,
                desired.X * math.sin(r) + desired.Z * math.cos(r))
            local hit, checked = self:_DashCast(s.root.Position, s.root.Position + heading * 12, s.root, params)
            local ground = checked and not hit and self:_VeerFloor(s, s.root.Position + heading * 9, params)
            if ground and math.abs(ground.Y - s.root.Position.Y) < 3 then
                local score = heading:Dot(desired) * 10 + heading:Dot(unit(flat(s.root.CFrame.LookVector)))
                if not bestScore or score > bestScore then best, bestScore = s.root.Position + heading * 30, score end
                if angle == 0 then break end
            end
        end
        return best
    end
    function Ability:_VeerPrimeSteering(s, actor, goal)
        local controls = self:_NativeControls(actor)
        if not controls then return false end
        self.veerSense, self.nativeSteerGoal = s, goal
        if not self.moveVectorWrapper then
            self.originalMoveVector = controls.GetMoveVector
            local original = self.originalMoveVector
            self.moveVectorWrapper = function(module, ...)
                if not self.destroyed and actor.Rig == self.player.Character and actor.State and actor.State.isSkating
                    and self.nativeSteerGoal and workspace.CurrentCamera then
                    local root = actor.Rig.PrimaryPart or actor.Rig:FindFirstChild("HumanoidRootPart")
                    if root then
                        local point = self:_VeerSteer(self.veerSense or s, actor) or self.nativeSteerGoal
                        local delta = flat(point - root.Position)
                        if delta.Magnitude > 0.001 then return workspace.CurrentCamera.CFrame:VectorToObjectSpace(delta.Unit) end
                    end
                end
                return original(module, ...)
            end
            controls.GetMoveVector = self.moveVectorWrapper
        end
        return true
    end
    function Ability:_VeerAction(s, actor)
        if not enabled(self) or not self:_VeerWantsSkate(s, actor) or actor.State and actor.State.isSkating then return false end
        local state, now = self:_VeerWork(actor), s.now or os.clock()
        local route = state.route
        if self.sequence and self.sequence.veerManaged then self:_VeerPauseSpray(s, actor) end
        self:_VeerCloseSpray(s, actor)
        if state.closeCan or actor.State and actor.State.SprayState ~= nil then return false end
        local inZone = actor.State and (actor.State.InZone or actor.State.ClosestSpray)
        if not route and not inZone then return false end
        local mode = route and route.mode or state.launchMode or self:_VeerChooseMode(s, actor)
        state.launchMode = mode
        local channelReady = self:_VeerSelectChannel(s, actor, mode)
        if not inZone or not channelReady then return false end
        local stamina = number(self.sprinting and self.sprinting.Stamina, number(s.stamina, 0))
        if state.launchPending and now - state.launchPending < 2.5 then return false end
        state.launchPending = nil
        if stamina < 12 or not self:Ready(actor, "Sk8", now) or now < (state.launchRetry or 0) then return false end
        if s.evading or s.movementLocked or s.root.Anchored or s.character:GetAttribute("Ragdolling")
            or s.character:GetAttribute("Stunned") then return false end
        local goal = self:_VeerLaunchGoal(s, actor, mode)
        if not goal or not self:_VeerPrimeSteering(s, actor, goal) then return false end
        self:_TrackAttackPoint(goal, 0.25)
        if self.faceCast and self.ctx.attackFace then
            self.faceCast.veerLaunch = true
            self.ctx.attackFace(goal, 0.25, self.faceCast.predictor, {exactCamera = true, aimOrigin = s.root, nativeSkateRig = actor.Rig})
            self:_VeerApplyAimNow(s)
        end
        if self:Use(actor, "Sk8", s, nil, nil, 0.8) then
            self.veerLaunch = {actor = actor, mode = mode, at = now}
            self.veerRide = nil
            state.launchRetry, state.launchPending = now + 0.8, now
            return true
        end
        return false
    end
    function Ability:_VeerIntent(s, actor)
        if not enabled(self) then return nil end
        local state, now = self:_VeerWork(actor), s.now or os.clock()
        self.veerSense = s
        if actor.State and actor.State.isSkating then
            state.route, state.launchMode = nil, nil
            if self.faceCast and (self.faceCast.veerSpray or self.faceCast.veerLaunch) then self:_ClearAttackFacing() end
            local point = self:_VeerSteer(s, actor)
            if point then return {kind = "escapeZone", graffitiRoute = true, goal = point, cameraTarget = point,
                sprint = true, arrival = 0.6, label = self.veerLabel or "skating", priority = 95, expires = now + 0.5} end
            return nil
        end
        self.veerRide, self.veerSteerCacheAt = nil, 0
        if not self:_VeerWantsSkate(s, actor) then state.route, state.launchMode = nil, nil; return nil end
        self:_VeerPauseSpray(s, actor)
        local route = self:_VeerRoute(s, actor)
        local inZone = actor.State and (actor.State.InZone or actor.State.ClosestSpray)
        if not route and not inZone then return nil end
        self:_VeerAction(s, actor)
        local mode = route and route.mode or state.launchMode or self:_VeerChooseMode(s, actor)
        local goal = route and route.goal
        if inZone then goal = self:_VeerLaunchGoal(s, actor, mode) or goal end
        if not goal then return nil end
        if route and not inZone and (goal - s.root.Position).Magnitude < 2 then
            local forward = self:_VeerFloor(s, route.entry.point + route.entry.normal * math.min(12, number(actor.Config.VandalismRange, 30) - 3))
            if forward then goal = forward end
        end
        return {kind = "escapeZone", graffitiRoute = true, goal = goal, sprint = true, arrival = 0.5,
            label = inZone and "entering skate / moving" or "escaping toward graffiti / preparing broadcast",
            priority = 95, expires = now + 0.5}
    end
    function Ability:GetTacticalIntent(s)
        local actor = s.actor or self:GetActor()
        if not isVeer(actor) then return old.Tactical(self, s) end
        if not enabled(self) then return nil end
        local state = self:_VeerWork(actor)
        self.veerSense = s
        local escape = self:_VeerIntent(s, actor)
        if escape then return escape end
        local sequence = self:_VeerPlanGraffiti(s, actor)
        if not sequence then return nil end
        local close = flat(s.root.Position - sequence.wall.goal).Magnitude <= 0.6
            and math.abs(s.root.Position.Y - sequence.wall.goal.Y) <= 1.2
        local canReady = self:_VeerCanStatus(actor)
        local aligned = close and canReady and self:_VeerSprayAligned(s, actor, sequence.wall)
        local label = sequence.anchor and "returning to unfinished graffiti" or "placing spaced graffiti"
        if close then
            if not canReady or sequence.phase == "equipping" then label = "equipping graffiti can"
            elseif not aligned then label = "lining up graffiti"
            elseif sequence.phase == "spraying" then label = "spraying graffiti"
            else label = "waiting for graffiti progress" end
        end
        return {kind = "placement", goal = sequence.wall.goal, hold = close and (not canReady or aligned),
            faceTarget = close and sequence.wall.position or nil, cameraTarget = close and sequence.wall.position or nil,
            sprint = not close and (sequence.wall.goal - s.root.Position).Magnitude > 16, arrival = 0.25,
            label = label,
            priority = 50, expires = (s.now or os.clock()) + 0.5}
    end
    Ability.GetCombatIntent = Ability.GetTacticalIntent
    function Ability:_UpdateNative(s, actor)
        if self:_VeerContinueRide(s, actor) then return end
        if isVeer(actor) and self.faceCast and (self.faceCast.veerLaunch or self.faceCast.veerSpray)
            and actor.State and actor.State.isSkating then self:_ClearAttackFacing() end
        old.Native(self, s, actor)
        if isVeer(actor) then
            self.veerSense = s
            local launch = self.veerLaunch
            if launch and launch.actor == actor and os.clock() - launch.at < 1.5 and self.nativeSteerGoal then
                self:_VeerPrimeSteering(s, actor, self.nativeSteerGoal)
            end
            if not actor.State or not actor.State.isSkating then self:_VeerCloseSpray(s, actor) end
        end
    end
    function Ability:Maintain(s)
        local actor = s.actor or self:GetActor()
        if self:_VeerContinueRide(s, actor) then return end
        if isVeer(actor) then self:_VeerPauseSpray(s, actor) end
        return old.Maintain(self, s)
    end
    function Ability:_VeerFastTick()
        if not enabled(self) then return end
        local state, s = self.veerWork, self.veerSense
        if not state or not s or os.clock() < (state.fastAt or 0) then return end
        state.fastAt = os.clock() + 0.03
        local actor = state.actor
        if not isVeer(actor) or self:GetActor() ~= actor or self.player.Character ~= actor.Rig or not actor.Rig.Parent then return end
        if os.clock() - (s.now or 0) > 0.6 then return end
        local root = actor.Rig.PrimaryPart or actor.Rig:FindFirstChild("HumanoidRootPart")
        local hum = actor.Rig:FindFirstChildOfClass("Humanoid")
        if not root or not hum or hum.Health <= 0 then return end
        if actor.State and actor.State.isSkating then
            self:_VeerContinueRide(s, actor)
            return
        end
        if not state.route and not (actor.State and (actor.State.InZone or actor.State.ClosestSpray)) then return end
        if self.sequence or s.evading or s.quietAbilities or s.movementLocked or s.hookActive then return end
        local bot = self.ctx.getBot and self.ctx.getBot()
        if bot and (bot.State == "REPAIRING" or bot.State == "EMOTING"
            or bot.HookPrompts and bot.HookPrompts.IsBusy and bot.HookPrompts:IsBusy()
            or bot.Items and bot.Items.IsBusy and bot.Items:IsBusy()) then return end
        local current = {}
        for key, v in pairs(s) do current[key] = v end
        current.now, current.root, current.humanoid, current.character = os.clock(), root, hum, actor.Rig
        if current.killerRoot and current.killerRoot.Parent then current.killerDistance = (current.killerRoot.Position - root.Position).Magnitude end
        self:_VeerAction(current, actor)
    end
    function Ability.new(ctx)
        local self = old.new(ctx)
        self.veerHeartbeat = game:GetService("RunService").Heartbeat:Connect(function()
            local ok, issue = pcall(self._VeerFastTick, self)
            if not ok and self.veerWork then self.veerWork.fastAt = os.clock() + 1; self.veerLabel = "skate preparation: " .. tostring(issue) end
        end)
        return self
    end
    function Ability:Reset()
        self.veerWork, self.veerSense = nil, nil
        return old.Reset(self)
    end
    function Ability:Destroy()
        if self.veerHeartbeat then self.veerHeartbeat:Disconnect(); self.veerHeartbeat = nil end
        return old.Destroy(self)
    end
end

do
    local previousNew, previousReset, previousDestroy = Ability.new, Ability.Reset, Ability.Destroy
    local up = Vector3.new(0, 1, 0)
    local function flat(v) return Vector3.new(v.X, 0, v.Z) end
    local function unit(v, fallback) return v.Magnitude > 0.001 and v.Unit or fallback or Vector3.new(1, 0, 0) end
    local function number(v, fallback)
        return type(v) == "number" and v == v and math.abs(v) < math.huge and v or fallback
    end
    local function rotate(v, angle)
        return Vector3.new(v.X * math.cos(angle) - v.Z * math.sin(angle), 0, v.X * math.sin(angle) + v.Z * math.cos(angle))
    end
    function Ability:_VeerRiding(s, actor)
        local settings = self.ctx.settings or {}
        if self.destroyed or settings.Abilities == false or settings.CharacterCombos == false
            or self.ctx.isEnabled and not self.ctx.isEnabled() then return false end
        if not actor or actor.ActorName ~= "Veeronica" or not actor.Rig or actor.Rig ~= self.player.Character
            or not actor.Rig.Parent or not actor.State or not actor.State.isSkating then return false end
        local root = actor.Rig.PrimaryPart or actor.Rig:FindFirstChild("HumanoidRootPart")
        local hum = actor.Rig:FindFirstChildOfClass("Humanoid")
        if not root or not hum or hum.Health <= 0 or root.Anchored or actor.Rig:GetAttribute("Ragdolling") then return false end
        local bot = self.ctx.getBot and self.ctx.getBot()
        if bot and (bot.Destroyed or bot.ServerHop and bot.ServerHop:IsDisconnected()
            or bot.HookPrompts and bot.HookPrompts:IsBusy()) then return false end
        return not (s and s.hookActive)
    end
    function Ability:_VeerRideState(s, actor)
        local now = os.clock()
        local ride = self.veerRide
        if not ride or ride.actor ~= actor then
            local launch = self.veerLaunch
            local stamp = actor.Meta and actor.Meta.LastBumperGlobal
            ride = {actor = actor, started = now, mode = launch and launch.actor == actor and now - launch.at < 4
                    and launch.mode or actor.Meta and actor.Meta.CurrentChannel,
                phaseUses = number(actor.Meta and actor.Meta.Sk8AbilityUses, 0),
                bumpStamp = type(stamp) == "table" and stamp[1] or nil, tricks = 0}
            self.veerRide = ride
            self.stoppingSkate = nil
        end
        local airborne = s.humanoid.FloorMaterial == Enum.Material.Air
        local requested = ride.trickRequested
        if requested and now - requested < 0.6 and not ride.trickConfirmed then
            local animations = actor.Animations or {}
            local animation = animations.Sk8Trick1 and animations.Sk8Trick1.IsPlaying
                or animations.Sk8Trick2 and animations.Sk8Trick2.IsPlaying
            local stamina = number(self.sprinting and self.sprinting.Stamina, nil)
            if airborne and not ride.airborne or animation
                or stamina and ride.trickStamina and stamina > ride.trickStamina + 0.5 then
                ride.trickConfirmed, ride.lastTrickAt = true, now
                ride.tricks = ride.tricks + 1
                self.veerSteerCacheAt = 0
            end
        end
        if ride.airborne and not airborne and ride.lastTrickAt then ride.landedAt = now end
        ride.airborne = airborne
        return ride
    end
    function Ability:_VeerReleaseTrick(force)
        local held = self.veerTrickInput
        if not held or not force and os.clock() < held.releaseAt then return end
        self.veerTrickInput = nil
        if held.owned and self.ctx.setInteractionKey then
            pcall(self.ctx.setInteractionKey, held.key, false, held)
        elseif self.ctx.input and self.ctx.input.SetKey then
            pcall(self.ctx.input.SetKey, self.ctx.input, held.key, false)
        end
    end
    function Ability:_VeerPulseTrick(s, actor)
        self:_VeerReleaseTrick(false)
        if not self:_VeerRiding(s, actor) or self.stoppingSkate or self.veerTrickInput then return false end
        local now = os.clock()
        if now < (self.nextSkateTrick or 0) then return false end
        local highlight = actor.Instances and actor.Instances.Sk8Highlight
        if not highlight or highlight.Adornee ~= actor.Rig then return false end
        if self.HasStatus and self:HasStatus(actor.Rig, "Helpless") then return false end
        local stamina = number(self.sprinting and self.sprinting.Stamina, number(s.stamina, nil))
        local minimum = number(self.sprinting and self.sprinting.MinStamina, 0)
        if stamina and stamina <= minimum then return false end
        local input, key = self.ctx.input, Enum.KeyCode.Space
        if not input or type(input.SetKey) ~= "function" or not key or input.held and input.held[key] then return false end
        local held = {key = key, releaseAt = now + 0.07, actor = actor}
        local ok, accepted
        if self.ctx.setInteractionKey then
            held.owned = true
            ok, accepted = pcall(self.ctx.setInteractionKey, key, true, held)
        else
            ok, accepted = pcall(input.SetKey, input, key, true)
        end
        if not ok or accepted ~= true then
            self.nextSkateTrick = now + 0.2
            return false
        end
        self.veerTrickInput = held
        self.nextSkateTrick = now + math.max(0.1, number(actor.Config and actor.Config.Sk8TrickCooldown, 1)) + 0.06
        local ride = self:_VeerRideState(s, actor)
        ride.trickRequested, ride.trickStamina, ride.trickConfirmed = now, stamina, false
        ride.wallTarget = nil
        self.veerSteerCacheAt = 0
        self.veerLabel = "skating / wall trick"
        return true
    end
    function Ability:_VeerBounceClear(s, actor, position, heading, normal, params)
        local reflected = unit(heading - normal * (2 * heading:Dot(normal)))
        local movement = self.ctx.getMovement and self.ctx.getMovement()
        if not movement then return false end
        local finish = position + reflected * 18
        local hit, checked = self:_DashCast(position, position + reflected * 12, s.root, params)
        if not checked or hit or not movement:_supported(finish, params) then return false end
        local cfg = actor.Config or {}
        local upward = number(cfg.Sk8TrickPower, 75) * number(cfg.Sk8TrickJump, 0.45)
        local gravity = math.max(1, number(workspace.Gravity, 196.2) * number(cfg.Sk8TrickGravity, 0.38))
        local height = math.clamp(upward * upward / (2 * gravity) + 1.5, 4, 16)
        if workspace:Raycast(position, up * height, params) then return false end
        local target = s.killerRoot
        if target and target.Parent then
            local present = (s.root.Position - target.Position).Magnitude
            local closest = (position - target.Position).Magnitude
            if closest < 15 or present < 70 and (closest < present - 7 or (finish - target.Position).Magnitude < closest - 3) then
                return false
            end
        end
        return true, reflected
    end
    function Ability:_VeerTrickWall(s, actor, desired, now, params)
        local ride = self:_VeerRideState(s, actor)
        if s.humanoid.FloorMaterial == Enum.Material.Air or now < (self.nextSkateTrick or 0)
            or self.stoppingSkate or self.HasStatus and self:HasStatus(actor.Rig, "Helpless") then return nil end
        if now < (ride.wallScanAt or 0) then
            local cached = ride.wallTarget
            if cached and cached.part and cached.part.Parent and (cached.point - s.root.Position).Magnitude > 2 then return cached end
            return nil
        end
        ride.wallScanAt, ride.wallTarget = now + 0.18, nil
        local root = s.root
        local heading = unit(flat(root.AssemblyLinearVelocity), unit(flat(root.CFrame.LookVector)))
        local best, bestScore
        for _, degrees in ipairs({0, 12, -12, 25, -25, 42, -42, 60, -60}) do
            local ray = rotate(heading, math.rad(degrees))
            local hit = workspace:Raycast(root.Position, ray * 38, params)
            if hit and hit.Instance and hit.Instance.Parent and math.abs(hit.Normal.Y) < 0.2
                and hit.Distance >= 6 and hit.Distance <= 38 then
                local normal = unit(flat(hit.Normal))
                local tangent = normal:Cross(up)
                local broad = ray:Dot(normal) < -0.3
                for _, sign in ipairs({-1, 1}) do
                    if broad then
                        local sample = workspace:Raycast(hit.Position + normal * 1.5 + tangent * sign * 1.4, -normal * 3, params)
                        if not sample or sample.Normal:Dot(normal) < 0.94 or math.abs((sample.Position - hit.Position):Dot(normal)) > 0.4 then broad = false end
                    end
                end
                local point = hit.Position + normal * 8
                local distance = flat(point - root.Position).Magnitude
                if broad and distance > 2 and self:_VeerBounceClear(s, actor, point, ray, normal, params) then
                    local direction = unit(flat(point - root.Position))
                    local clear, _, endpoint = self:_VeerArc(s, actor, direction, now, params, distance)
                    if clear and endpoint and flat(endpoint - point).Magnitude < 3.5 then
                        local score = direction:Dot(desired) * 8 + direction:Dot(heading) * 4 - distance * 0.06
                        if not bestScore or score > bestScore then
                            best, bestScore = {point = point, normal = normal, part = hit.Instance, heading = direction, score = score}, score
                        end
                    end
                end
            end
        end
        ride.wallTarget = best
        return best
    end
    function Ability:_VeerContinueRide(s, actor)
        self:_VeerReleaseTrick(false)
        if not self:_VeerRiding(s, actor) then return false end
        local current = {}
        for k, v in pairs(s or {}) do current[k] = v end
        current.actor, current.character = actor, actor.Rig
        current.root = actor.Rig.PrimaryPart or actor.Rig:FindFirstChild("HumanoidRootPart")
        current.humanoid = actor.Rig:FindFirstChildOfClass("Humanoid")
        current.now, current.movementLocked = os.clock(), true
        current.stamina = number(self.sprinting and self.sprinting.Stamina, current.stamina)
        if current.killerRoot and current.killerRoot.Parent then
            current.killerDistance = (current.killerRoot.Position - current.root.Position).Magnitude
        else
            current.killerRoot, current.killerModel, current.killerDistance = nil, nil, math.huge
        end
        self.veerSense = current
        for name, held in pairs(self.held or {}) do
            if current.now >= (held.releaseAt or 0) then
                if held.actor and held.actor.HeldAbilities then held.actor.HeldAbilities[name] = nil end
                self.held[name] = nil
            end
        end
        for key, releaseAt in pairs(self.inputReleases or {}) do
            if current.now >= releaseAt then
                if self.ctx.input and self.ctx.input.SetKey then pcall(self.ctx.input.SetKey, self.ctx.input, key, false) end
                self.inputReleases[key] = nil
            end
        end
        self:_VeerRideState(current, actor)
        if self.veerWork and self.veerWork.actor == actor then self.veerWork.launchPending = nil end
        local held = self.held and self.held.Sk8
        if held and held.actor == actor then
            self.held.Sk8 = nil
            if actor.HeldAbilities and not self.stoppingSkate then actor.HeldAbilities.Sk8 = nil end
        end
        if self.faceCast and (self.faceCast.veerLaunch or self.faceCast.veerSpray) then self:_ClearAttackFacing() end
        self:_VeerPulseTrick(current, actor)
        local point = self:_VeerSteer(current, actor)
        if point then self:_VeerPrimeSteering(current, actor, point) end
        return true
    end
    function Ability.new(ctx)
        local self = previousNew(ctx)
        local service = game:GetService("RunService")
        local name = "CakeMixSkateRide_" .. tostring(math.random(100000, 999999))
        local ok = pcall(function()
            service:BindToRenderStep(name, Enum.RenderPriority.Character.Value, function()
                self:_VeerReleaseTrick(false)
                local actor = self:GetActor()
                if not self:_VeerRiding(self.veerSense, actor) then
                    self:_VeerReleaseTrick(true)
                    if self.veerWasSkating and (not actor or not actor.State or not actor.State.isSkating) then
                        self.veerRide, self.veerSteerCacheAt, self.veerWasSkating = nil, 0, false
                    end
                    return
                end
                self.veerWasSkating = true
                local now = os.clock()
                if now < (self.veerRideRetryAt or 0) then return end
                local ran, issue = pcall(self._VeerContinueRide, self, self.veerSense or {}, actor)
                if not ran then
                    self:_VeerReleaseTrick(true)
                    self.veerRideRetryAt = now + 0.25
                    self.veerLabel = "skating / route retry"
                    self.veerLastRideIssue = tostring(issue)
                end
            end)
        end)
        if ok then self.veerRideBind = name end
        return self
    end
    function Ability:Reset()
        self:_VeerReleaseTrick(true)
        self.veerWasSkating, self.veerRideRetryAt, self.veerLastRideIssue = nil, nil, nil
        self.nextSkateTrick = 0
        return previousReset(self)
    end
    function Ability:Destroy()
        if self.veerRideBind then
            game:GetService("RunService"):UnbindFromRenderStep(self.veerRideBind)
            self.veerRideBind = nil
        end
        self:_VeerReleaseTrick(true)
        return previousDestroy(self)
    end
end

local function createHookPrompts(ctx)
    local adapter = {Status = "waiting for a hook prompt"}
    local player = ctx.player or LocalPlayer
    local settings, input = ctx.settings or {}, ctx.input
    local destroyed, frame, character, pausedMovement = false, nil, nil, nil
    local pressed, mouseRelease, candidate, candidateAt, nextScan = nil, nil, nil, 0, 0
    local sent = setmetatable({}, {__mode = "k"})
    local labels = {W = "w", A = "a", S = "s", D = "d"}
    for key in pairs(labels) do
        local ok, text = pcall(UserInputService.GetStringForKeyCode, UserInputService, Enum.KeyCode[key])
        if ok and type(text) == "string" and text ~= "" then labels[key] = text end
    end
    local function bot() return ctx.getBot and ctx.getBot() end
    local function safeCall(object, method)
        if object and type(object[method]) == "function" then pcall(object[method], object) end
    end
    local function visible(object)
        if not object or not object.Parent then return false end
        local cursor = object
        while cursor and cursor ~= game do
            if cursor:IsA("GuiObject") and not cursor.Visible then return false end
            if cursor:IsA("LayerCollector") and not cursor.Enabled then return false end
            cursor = cursor.Parent
        end
        return true
    end
    local function validFrame(object, temporary)
        return object and temporary and object.Parent == temporary and object:IsA("GuiObject")
            and visible(object) and object:FindFirstChild("PC") and object:FindFirstChild("Mobile")
            and object:FindFirstChild("Title")
    end
    local function findFrame()
        local gui = player:FindFirstChildOfClass("PlayerGui")
        local temporary = gui and gui:FindFirstChild("TemporaryUI")
        if not temporary then return nil end
        local current = bot()
        local ability = current and current.Ability
        local actors = ability and ability.actors and ability.actors.CurrentActors
        for _, actor in pairs(actors or {}) do
            local active = type(actor) == "table" and actor.Meta and actor.Meta.ActiveQTE
            if validFrame(active, temporary) then return active end
        end
        for _, object in ipairs(temporary:GetChildren()) do
            if object.Name == "QTE" and validFrame(object, temporary) then return object end
        end
        return nil
    end
    local function release()
        if pressed then
            local key = pressed.key
            if ctx.setInteractionKey then pcall(ctx.setInteractionKey, key, false, adapter)
            elseif input and input.SetKey then pcall(input.SetKey, input, key, false) end
            pressed = nil
        end
        if mouseRelease then
            pcall(mouseRelease.release)
            mouseRelease = nil
        end
    end
    local function finish()
        release()
        frame, character, candidate, candidateAt = nil, nil, nil, 0
        sent = setmetatable({}, {__mode = "k"})
        if pausedMovement then safeCall(pausedMovement, "Stop"); pausedMovement = nil end
    end
    local function begin(object, rig)
        finish()
        frame, character = object, rig
        local current = bot()
        if not current then return end
        safeCall(current.Emotes, "Reset")
        safeCall(current.Items, "Cancel")
        safeCall(current.Generators, "Cancel")
        safeCall(current.Seasonal, "Cancel")
        safeCall(current.Planner, "Cancel")
        safeCall(current.Assist, "Reset")
        safeCall(current.Combat, "Reset")
        if ctx.releaseInteraction then pcall(ctx.releaseInteraction) end
        if ctx.releasePickupFocus then pcall(ctx.releasePickupFocus) end
        safeCall(input, "ReleaseAll")
        local ability = current.Ability
        if ability then
            safeCall(ability, "_ClearAttackFacing")
            ability.aimRoot, ability.aimPosition, ability.aimUntil = nil, nil, 0
            for name, held in pairs(ability.held or {}) do
                if held.actor and held.actor.HeldAbilities then held.actor.HeldAbilities[name] = nil end
                ability.held[name] = nil
            end
        end
        pausedMovement = current.Movement
        if pausedMovement then
            safeCall(pausedMovement, "Stop")
            safeCall(pausedMovement, "_takeControl")
        end
        adapter.Status = "reading the active hook prompt"
    end
    local function clickMobile(button, now)
        if not visible(button) or not button:IsA("GuiButton") or button.AbsoluteSize.X <= 2 or button.AbsoluteSize.Y <= 2 then return false end
        local point = button.AbsolutePosition + button.AbsoluteSize * 0.5
        local screen = button:FindFirstAncestorWhichIsA("ScreenGui")
        if screen and not screen.IgnoreGuiInset then
            local ok, inset = pcall(function() return game:GetService("GuiService"):GetGuiInset() end)
            if ok then point = point + inset end
        end
        local camera = workspace.CurrentCamera
        if not camera or point.X < 0 or point.Y < 0 or point.X >= camera.ViewportSize.X or point.Y >= camera.ViewportSize.Y then return false end
        if input and input.virtual then
            local ok = pcall(function()
                input.virtual:SendMousePosition(point)
                input.virtual:SendMouseButton(point, Enum.UserInputType.MouseButton1, true, 0)
            end)
            if ok then
                mouseRelease = {at = now + 0.045, release = function()
                    input.virtual:SendMouseButton(point, Enum.UserInputType.MouseButton1, false, 0)
                end}
                return true
            end
        end
        if input and input.manager then
            local ok = pcall(function() input.manager:SendMouseButtonEvent(point.X, point.Y, 0, true, game, 0) end)
            if ok then
                mouseRelease = {at = now + 0.045, release = function()
                    input.manager:SendMouseButtonEvent(point.X, point.Y, 0, false, game, 0)
                end}
                return true
            end
        end
        return false
    end
    local function activePrompt()
        if not frame then return nil end
        for _, object in ipairs(frame:GetChildren()) do
            if object.Name == "ActiveButton" and object:IsA("GuiButton") and visible(object) then
                return object, "touch"
            end
        end
        local best, key, score
        for _, object in ipairs(frame:GetChildren()) do
            if object.Name == "PC" and (object:IsA("ImageLabel") or object:IsA("ImageButton")) and visible(object) then
                local text = object:FindFirstChild("TextLabel")
                if text and text:IsA("TextLabel") and HookPromptRules.IsCurrent(object.Position.X.Scale,
                    object.Size.X.Scale, object.ImageTransparency, text.TextTransparency) then
                    local found = HookPromptRules.Key(text.Text, object.Image, labels)
                    local rank = math.abs(object.Position.X.Scale - 0.5) + object.ImageTransparency
                    if found and (not score or rank < score) then best, key, score = object, found, rank end
                end
            end
        end
        return best, key
    end
    function adapter:Tick()
        if destroyed then return end
        local now = os.clock()
        if pressed and now >= pressed.at then release() end
        if mouseRelease and now >= mouseRelease.at then release() end
        local current = bot()
        local rig = player.Character
        local humanoid = rig and rig:FindFirstChildOfClass("Humanoid")
        if not current or not current.Enabled or current.Destroyed or not humanoid or humanoid.Health <= 0
            or current.ServerHop and current.ServerHop:IsDisconnected() then
            if frame or pressed or mouseRelease then finish() end
            return
        end
        if frame and (not visible(frame) or character ~= rig) then finish() end
        if now < nextScan then return end
        nextScan = now + 0.03
        local object = findFrame()
        if not object then
            if frame then finish(); self.Status = "hook prompt finished" end
            return
        end
        if frame ~= object or character ~= rig then begin(object, rig) end
        if settings.AutoHookKeys == false then
            release(); self.Status = "hook prompt active; automatic keys are off"; return
        end
        local focused = UserInputService:GetFocusedTextBox()
        local menuOpen = false
        pcall(function() menuOpen = game:GetService("GuiService").MenuIsOpen end)
        if focused or menuOpen then release(); candidate = nil; self.Status = "hook keys paused while a menu or text box is open"; return end
        local widget, key = activePrompt()
        if not widget or not key then candidate = nil; self.Status = "waiting for the current hook key"; return end
        local signature = key
        if sent[widget] == signature then return end
        if not candidate or candidate.widget ~= widget or candidate.key ~= key then
            candidate, candidateAt = {widget = widget, key = key}, now
            return
        end
        if now - candidateAt < 0.075 or pressed or mouseRelease then return end
        local accepted = false
        if key == "touch" then accepted = clickMobile(widget, now)
        else
            local code = Enum.KeyCode[key]
            if code and input and input.SetKey then
                if ctx.setInteractionKey then
                    local ok, value = pcall(ctx.setInteractionKey, code, true, adapter)
                    accepted = ok and value == true
                else
                    local ok, value = pcall(input.SetKey, input, code, true)
                    accepted = ok and value == true
                end
                if accepted then pressed = {key = code, at = now + 0.045} end
            end
        end
        if accepted then
            sent[widget] = signature
            self.Status = key == "touch" and "pressed the hook button" or "pressed hook key " .. key:lower()
        else
            candidateAt = now + 0.5
            self.Status = "hook input is unavailable in this runtime"
        end
    end
    function adapter:IsBusy() return not destroyed and frame ~= nil and frame.Parent ~= nil end
    function adapter:Reset() finish(); nextScan = 0 end
    function adapter:Destroy() if not destroyed then finish(); destroyed = true end end
    return adapter
end


local function createFunnyEmotes(ctx)
    local adapter = {Status = "funny emotes off"}
    local player, settings = ctx.player, ctx.settings
    local world = ctx.world or workspace
    local replicated = ctx.ReplicatedStorage or game:GetService("ReplicatedStorage")
    local clock = ctx.emoteClock or os.clock
    local random = ctx.emoteRandom or Random.new()
    local native, network = ctx.emoteModule, ctx.network
    local destroyed, loading, refreshing = false, false, false
    local active, pendingStop, character, role, phase
    local intermissionRolled, lastStandRolled, enabledBefore = false, false, false
    local nextRandom, retryAt, nextLoad, nextRefresh = 0, 0, 0, 0
    local equipped, equippedKey, equippedCharacter = {}, nil, nil
    local peersSeen = setmetatable({}, {__mode = "k"})
    local farDistance, closeDistance = 80, 45
    local function path(object, ...)
        for _, name in ipairs({...}) do object = object and object:FindFirstChild(name) end
        return object
    end
    local function attribute(object, name)
        return object and object:GetAttribute(name)
    end
    local function usingEmote(rig)
        local value = attribute(rig, "UsingAnimations")
        return value ~= nil and value ~= false
    end
    local function alive(rig)
        if not rig or not rig.Parent or not rig:IsA("Model") then return nil end
        local h = rig:FindFirstChildOfClass("Humanoid")
        local root = rig:FindFirstChild("HumanoidRootPart") or rig.PrimaryPart
        if h and h.Health > 0 and root and root:IsA("BasePart") then return root, h end
    end
    local function flat(vector) return Vector3.new(vector.X, 0, vector.Z) end
    local function roundInfo()
        local timer = replicated:FindFirstChild("RoundTimer")
        if not timer or not timer:IsA("StringValue") then return "unknown", nil end
        local text = tostring(timer.Value):lower():gsub("^%s+", ""):gsub("%s+$", "")
        local remaining = timer:GetAttribute("TimeLeft")
        if type(remaining) ~= "number" or remaining ~= remaining or math.abs(remaining) == math.huge then remaining = nil end
        if text == "round begins in:" or text == "round_begins_in" then return "intermission", remaining end
        if text == "round ends in:" or text == "round_ends_in" then return "round", remaining end
        if text == "waiting for more players." or text == "waiting_for_players" then return "waiting", remaining end
        return "unknown", remaining
    end
    local function slots()
        local data = player:FindFirstChild("PlayerData")
        local folder = data and data:FindFirstChild("Equipped")
        local normal = folder and folder:FindFirstChild("Emotes")
        local extra = folder and folder:FindFirstChild("ExtraEmotes")
        if not normal or not normal:IsA("StringValue") then return nil end
        local first = normal.Value
        local second = player:GetAttribute("ExtraEmotes") == true and extra and extra:IsA("StringValue") and extra.Value or ""
        local allowed = {Animations = {}, AnimationsExtra = {}}
        for name in first:gmatch("[^|]+") do allowed.Animations[name] = true end
        for name in second:gmatch("[^|]+") do allowed.AnimationsExtra[name] = true end
        return allowed, first .. "\0" .. second
    end
    local function stillEquipped(entry)
        local allowed = slots()
        return allowed and allowed[entry.group] and allowed[entry.group][entry.name] == true
    end
    local function loadIntegrations(now)
        if native and network or loading or now < nextLoad then return end
        loading, nextLoad = true, now + 10
        task.spawn(function()
            local emoteSource = path(replicated, "Systems", "Character", "Game", "Emotes")
            local networkSource = path(replicated, "Modules", "Network", "Network")
            if not native and emoteSource then
                local ok, value = pcall(require, emoteSource)
                if ok and type(value) == "table" and not destroyed then native = value end
            end
            if not network and networkSource then
                local ok, value = pcall(require, networkSource)
                if ok and type(value) == "table" and not destroyed then network = value end
            end
            loading = false
        end)
    end
    local function refresh(s)
        local now = s.now
        loadIntegrations(now)
        if not native or not network or type(native.GetPlayerEmotes) ~= "function"
            or type(network.FireServerConnection) ~= "function" then
            adapter.Status = "waiting for the game's emote controls"
            return false
        end
        local allowed, key = slots()
        if not allowed then adapter.Status = "waiting for equipped emotes"; return false end
        if equippedKey == key and equippedCharacter == s.character and #equipped > 0 then return true end
        if refreshing or now < nextRefresh then return false end
        refreshing, nextRefresh = true, now + 3
        local rig = s.character
        task.spawn(function()
            local ok, groups = pcall(native.GetPlayerEmotes, native)
            local current, currentKey = slots()
            if not destroyed and rig == player.Character and current and currentKey == key then
                local result, seen = {}, {}
                if ok and type(groups) == "table" then
                    for _, group in ipairs({"Animations", "AnimationsExtra"}) do
                        for _, entry in pairs(type(groups[group]) == "table" and groups[group] or {}) do
                            local name = type(entry) == "table" and entry.RealAssetName
                            if type(name) == "string" and allowed[group][name] and not seen[name] then
                                seen[name] = true
                                result[#result + 1] = {group = group, name = name}
                            end
                        end
                    end
                    equipped, equippedKey, equippedCharacter = result, key, rig
                    adapter.Status = #result > 0 and "funny emotes ready" or "no equipped animation emotes are available"
                else
                    adapter.Status = "equipped emotes are not ready"
                end
            end
            refreshing = false
        end)
        return equippedKey == key and equippedCharacter == s.character and #equipped > 0
    end
    local function enabled()
        return not destroyed and settings.FunnyEmotes == true and (not ctx.isEnabled or ctx.isEnabled())
    end
    local function sendStop(a)
        if not a.sent or player.Character ~= a.character or not network then return end
        if native and native.CurrentEmoteIndex ~= a.index and native.CurrentEmoteIndex ~= nil then return end
        pcall(network.FireServerConnection, network, "StopEmote", "REMOTE_EVENT", a.entry.group, a.entry.name)
    end
    function adapter:Cancel(reason, preserveManual)
        local a = active
        active = nil
        if a then
            retryAt = math.max(retryAt, clock() + 3)
            if a.sent and not preserveManual then
                sendStop(a)
                pendingStop = {action = a, nextTry = clock() + 0.5, expires = clock() + 1.6, attempts = 1}
            end
            if native and native.CurrentEmoteIndex == a.index and a.index then
                native.CurrentEmoteIndex = nil
                if native.EmoteIcon then pcall(function() native.EmoteIcon:setLabel("Emote") end) end
            end
        end
        if reason then self.Status = reason end
    end
    function adapter:Tick()
        if destroyed then return end
        local now = clock()
        if active and (not enabled() or player.Character ~= active.character or not alive(active.character)) then
            self:Cancel("emote stopped")
        end
        local stop = pendingStop
        if stop then
            local a = stop.action
            if now > stop.expires or player.Character ~= a.character or not usingEmote(a.character)
                or native and native.CurrentEmoteIndex ~= nil and native.CurrentEmoteIndex ~= a.index then
                pendingStop = nil
            elseif now >= stop.nextTry and stop.attempts < 3 then
                sendStop(a)
                stop.attempts, stop.nextTry = stop.attempts + 1, now + 0.5
            end
        end
    end
    function adapter:Reset()
        self:Cancel("emotes reset")
        character, role = nil, nil
        nextRandom = clock() + 10
        peersSeen = setmetatable({}, {__mode = "k"})
    end
    function adapter:Destroy()
        if destroyed then return end
        self:Cancel("emotes unloaded")
        destroyed, pendingStop = true, nil
    end
    function adapter:IsActive() return active ~= nil end
    local function nearestKiller(s)
        local distance, found = math.huge, false
        for _, model in ipairs(s.killers or {}) do
            local root = alive(model)
            if root then distance, found = math.min(distance, (root.Position - s.root.Position).Magnitude), true end
        end
        return distance, found
    end
    local function clearSight(s, root, screenCheck)
        local camera = world.CurrentCamera
        if screenCheck then
            if not camera then return false end
            local point, shown = camera:WorldToViewportPoint(root.Position)
            if not shown or point.Z <= 0 then return false end
        end
        local params = RaycastParams.new()
        params.FilterType = Enum.RaycastFilterType.Exclude
        params.RespectCanCollide = true
        params.FilterDescendantsInstances = {s.character, root.Parent}
        local origin = screenCheck and camera.CFrame.Position or s.root.Position
        return world:Raycast(origin, root.Position - origin, params) == nil
    end
    local function lastSurvivor(s)
        local count, only = 0, nil
        for _, model in ipairs(s.survivors or {}) do
            if alive(model) then count, only = count + 1, model end
        end
        return count == 1 and only == s.character
    end
    local function locked(s)
        return s.root.Anchored or s.humanoid.PlatformStand or attribute(s.character, "Ragdolling")
            or attribute(s.character, "Stunned") or attribute(s.character, "CustomRig")
            or s.humanoid.FloorMaterial == Enum.Material.Air
    end
    local function danger(s, distance, found)
        if s.role ~= "Survivor" then return false end
        return not found or distance <= closeDistance or s.damaged or s.incomingAttack or s.underAttack
            or s.evading or s.quietAbilities or s.emoteHazard
    end
    local function holdIntent(a, s)
        return {owner = a, goal = s.root.Position, arrival = 0.35,
            label = a.phase == "settle" and "waiting to emote" or a.kind == "social" and "emoting with survivor"
                or a.kind == "last" and "last-second emote" or a.kind == "intermission" and "intermission emote" or "funny emote"}
    end
    local function approachGoal(s, peerRoot)
        if (peerRoot.Position - s.root.Position).Magnitude <= 5.5 then return s.root.Position end
        local offset = flat(s.root.Position - peerRoot.Position)
        if offset.Magnitude < 0.1 then return nil end
        local goal = peerRoot.Position + offset.Unit * 4
        local movement = ctx.getMovement and ctx.getMovement()
        if not movement or not movement._rayParams or not movement._clearLine then return nil end
        local params = movement:_rayParams(s.character)
        if movement._rootGoal then goal = movement:_rootGoal(goal, s.root, s.humanoid, params) end
        if not movement:_clearLine(s.root.Position, goal, params) then return nil end
        return goal
    end
    local function play(a, s)
        if not enabled() or a.character ~= player.Character or not stillEquipped(a.entry) then return false end
        if not network or not native or usingEmote(s.character) then return false end
        local index = {a.entry.group, a.entry.name}
        local previous = native.CurrentEmoteIndex
        native.CurrentEmoteIndex = index
        local ok, accepted = pcall(network.FireServerConnection, network, "PlayEmote", "REMOTE_EVENT", a.entry.group, a.entry.name)
        if not ok or accepted == false then
            if native.CurrentEmoteIndex == index then native.CurrentEmoteIndex = previous end
            return false
        end
        a.index, a.sent, a.sentAt, a.confirmed, a.endSeen = index, true, s.now, false, nil
        a.firstPlay = a.firstPlay or s.now
        if a.kind ~= "social" then a.finish = a.finish or s.now + 45 end
        if native.EmoteIcon then pcall(function() native.EmoteIcon:setLabel("Stop Emote") end) end
        adapter.Status = "emoting: " .. a.entry.name:lower()
        return true
    end
    local function begin(kind, s, peer, remaining)
        if #equipped == 0 or usingEmote(s.character) or pendingStop then return nil end
        local entry = equipped[random:NextInteger(1, #equipped)]
        if not stillEquipped(entry) then equippedKey = nil; return nil end
        active = {kind = kind, entry = entry, character = s.character, role = s.role, peer = peer,
            phase = peer and "approach" or "settle", began = s.now, lastHealth = s.humanoid.Health,
            finish = kind == "last" and s.now + remaining or nil}
        adapter.Status = peer and "joining a nearby emote" or "stopping to emote"
        return active
    end
    local function updateActive(s, currentPhase, remaining, distance, found, blocked)
        local a = active
        if not a then return nil end
        if a.character ~= s.character or a.role ~= s.role or not enabled() then
            adapter:Cancel("emote stopped after character change"); return nil
        end
        if a.kind == "intermission" and (currentPhase ~= "intermission" or remaining and remaining <= 0)
            or a.kind ~= "intermission" and currentPhase ~= "round" then
            adapter:Cancel("emote stopped for round change"); return nil
        end
        if a.kind == "last" then
            if not remaining or remaining <= 0 or remaining > 3 or not lastSurvivor(s)
                or s.humanoid.Health / math.max(1, s.humanoid.MaxHealth) < 0.25 then
                adapter:Cancel("last-second emote ended"); return nil
            end
        elseif danger(s, distance, found) or s.humanoid.Health < a.lastHealth - 0.01 or blocked then
            adapter:Cancel("emote stopped for danger or another task"); return nil
        end
        a.lastHealth = s.humanoid.Health
        if attribute(s.character, "Ragdolling") or attribute(s.character, "Stunned") or s.humanoid.PlatformStand then
            adapter:Cancel("emote interrupted"); return nil
        end
        if a.finish and s.now >= a.finish then adapter:Cancel("emote time ended"); return nil end
        if a.sent and native.CurrentEmoteIndex ~= a.index then
            adapter:Cancel("emote changed by player", true); return nil
        end
        if a.kind == "social" then
            local peerRoot = alive(a.peer)
            if not peerRoot or (peerRoot.Position - s.root.Position).Magnitude > 13 or not clearSight(s, peerRoot, false) then
                adapter:Cancel("emote partner is no longer nearby"); return nil
            end
            if not usingEmote(a.peer) then
                if a.phase ~= "playing" then adapter:Cancel("survivor stopped before joining"); return nil end
                a.peerStopped = a.peerStopped or s.now + random:NextInteger(3, 7)
                if s.now >= a.peerStopped then adapter:Cancel("finished emoting with survivor"); return nil end
            else a.peerStopped = nil end
            if a.phase == "approach" then
                if s.now - a.began > 6 then adapter:Cancel("emote approach timed out"); return nil end
                if (peerRoot.Position - s.root.Position).Magnitude > 5.5 then
                    local goal = approachGoal(s, peerRoot)
                    if not goal then adapter:Cancel("emote partner has no clear approach"); return nil end
                    return {owner = a, goal = goal, arrival = 0.8, label = "joining nearby emote"}
                end
                a.phase, a.settledAt = "settle", nil
            end
            if a.phase == "settle" and (peerRoot.Position - s.root.Position).Magnitude > 6 then
                adapter:Cancel("survivor moved before emoting"); return nil
            end
        end
        if a.phase == "settle" then
            if locked(s) or s.movementLocked then adapter:Cancel("cannot emote during this action"); return nil end
            if s.now - a.began > 8 then adapter:Cancel("could not stand still to emote"); return nil end
            if flat(s.root.AssemblyLinearVelocity).Magnitude > 1.5 then a.settledAt = nil
            else a.settledAt = a.settledAt or s.now end
            local delay = a.kind == "social" and 1 or a.kind == "last" and 0 or 0.15
            if a.settledAt and s.now - a.settledAt >= delay then
                if not play(a, s) then adapter:Cancel("emote could not start"); retryAt = s.now + 10; return nil end
                a.phase = "playing"
            end
            return holdIntent(a, s)
        end
        if usingEmote(s.character) then
            a.confirmed, a.endSeen = true, nil
        elseif not a.confirmed then
            if s.now - a.sentAt >= 2 then
                adapter:Cancel("game did not start the emote"); retryAt = s.now + 10; return nil
            end
        else
            a.endSeen = a.endSeen or s.now
            if s.now - a.endSeen >= 0.35 and s.now - a.sentAt >= 1.5 then
                if not play(a, s) then adapter:Cancel("emote finished"); return nil end
            end
        end
        return holdIntent(a, s)
    end
    function adapter:Update(s, blocked)
        if destroyed then return nil end
        local now = s and s.now or clock()
        local currentPhase, remaining = roundInfo()
        if currentPhase ~= phase then
            if currentPhase == "intermission" then intermissionRolled = false end
            if currentPhase == "round" then lastStandRolled = false end
            phase = currentPhase
        end
        self:Tick()
        if not s or not s.root or not s.humanoid or s.humanoid.Health <= 0 then self:Cancel("waiting for character"); return nil end
        if not enabled() then
            self:Cancel("funny emotes off")
            enabledBefore, nextRandom = false, now + 10
            return nil
        end
        if not enabledBefore then enabledBefore, nextRandom = true, now + 10 end
        if character ~= s.character or role ~= s.role then
            self:Cancel("emote character changed")
            character, role, nextRandom = s.character, s.role, now + 10
            peersSeen = setmetatable({}, {__mode = "k"})
        end
        if s.role ~= "Survivor" and s.role ~= "Lobby" then self:Cancel("emotes are inactive for this role"); return nil end
        local due = now >= nextRandom
        if due then nextRandom = now + 10 end
        for model in pairs(peersSeen) do
            if not alive(model) or not usingEmote(model) then peersSeen[model] = nil end
        end
        local distance, found = nearestKiller(s)
        local finalWindow = s.role == "Survivor" and currentPhase == "round" and remaining and remaining > 0 and remaining <= 3
            and s.humanoid.Health / math.max(1, s.humanoid.MaxHealth) >= 0.25 and lastSurvivor(s)
        if active and finalWindow and not lastStandRolled and active.phase == "playing" then
            lastStandRolled = true
            active.kind, active.peer, active.finish = "last", nil, now + remaining
        end
        if active then return updateActive(s, currentPhase, remaining, distance, found, blocked) end
        if now < retryAt or pendingStop or locked(s) or s.movementLocked or usingEmote(s.character) then return nil end
        if attribute(s.character, "AbilitiesDisabled") or attribute(s.character, "EmotesDisabled") then return nil end
        if not refresh(s) then return nil end
        if finalWindow and not lastStandRolled then
            if begin("last", s, nil, remaining) then
                lastStandRolled = true
                return holdIntent(active, s)
            end
        end
        if s.role == "Lobby" then
            if currentPhase == "intermission" and not intermissionRolled and (not remaining or remaining > 0) then
                intermissionRolled = true
                if random:NextNumber() < 0.25 and not blocked and begin("intermission", s) then return holdIntent(active, s) end
            end
            return nil
        end
        if currentPhase ~= "round" or blocked or danger(s, distance, found) or s.fleeing then return nil end
        local candidates = {}
        for _, peer in ipairs(s.survivors or {}) do
            local peerRoot = peer ~= s.character and alive(peer)
            if peerRoot and not peersSeen[peer] and usingEmote(peer)
                and (peerRoot.Position - s.root.Position).Magnitude <= 10 and clearSight(s, peerRoot, true) then
                candidates[#candidates + 1] = {model = peer, root = peerRoot, distance = (peerRoot.Position - s.root.Position).Magnitude}
            end
        end
        table.sort(candidates, function(a, b) return a.distance < b.distance end)
        for _, candidate in ipairs(candidates) do
            peersSeen[candidate.model] = true
            if random:NextNumber() < 0.5 and approachGoal(s, candidate.root) and begin("social", s, candidate.model) then
                return updateActive(s, currentPhase, remaining, distance, found, blocked)
            end
        end
        if due and distance >= math.max(farDistance, tonumber(settings.SafeDistance) or farDistance)
            and random:NextNumber() < 0.05 and begin("random", s) then
            return holdIntent(active, s)
        end
        return nil
    end
    return adapter
end

local UI = (function()
    local playerGui = LocalPlayer:WaitForChild("PlayerGui", 10)
    assert(playerGui, "player gui did not load.")
    local previous = playerGui:FindFirstChild("ForsakenAutopilotUI")
    if previous then previous:Destroy() end
    local TweenService, StarterGui = game:GetService("TweenService"), game:GetService("StarterGui")
    local ui = {Open = false, Destroyed = false, Templates = {}}
    local connections, tweens = {}, {}
    local revision, sliderDrag = 0, nil
    local colors = {ink = Color3.fromRGB(10, 10, 14), panel = Color3.fromRGB(20, 20, 26), bone = Color3.fromRGB(245, 245, 250),
        ash = Color3.fromRGB(170, 170, 185), red = Color3.fromRGB(255, 90, 110), line = Color3.fromRGB(70, 70, 90)}
    local accent = Color3.fromRGB(120, 90, 255)
    local font = Font.new("rbxasset://fonts/families/AccanthisADFStd.json", Enum.FontWeight.Regular, Enum.FontStyle.Normal)
    local function listen(signal, callback)
        local connection = signal:Connect(callback)
        table.insert(connections, connection)
        return connection
    end
    local function make(class, props, parent)
        local object = Instance.new(class)
        if object:IsA("TextLabel") or object:IsA("TextButton") or object:IsA("TextBox") then object.FontFace = font end
        for key, value in pairs(props) do object[key] = value end
        object.Parent = parent
        return object
    end
    local screen = make("ScreenGui", {Name = "ForsakenAutopilotUI", ResetOnSpawn = false, IgnoreGuiInset = true,
        DisplayOrder = 40, ZIndexBehavior = Enum.ZIndexBehavior.Sibling}, playerGui)
    ui.Screen, ui.Colors = screen, colors
    local menus = findPath(ReplicatedStorage, {"Systems", "Player", "UI", "Menus"})
    local settingsModule = menus and menus:FindFirstChild("Settings")
    local templates = settingsModule and settingsModule:FindFirstChild("Templates")
    local function live(path) return findPath(playerGui, path) or findPath(StarterGui, path) end
    local function clone(source, purpose)
        if not source then return nil end
        local ok, object = pcall(function() return source:Clone() end)
        if not ok or not object then return nil end
        for _, child in ipairs(object:GetDescendants()) do
            if child:IsA("LuaSourceContainer") then child:Destroy() end
        end
        if purpose then ui.Templates[purpose] = source:GetFullName() end
        return object
    end
    local function cancelTween(object)
        local old = tweens[object]
        if old then
            tweens[object] = nil
            old:Cancel()
            old:Destroy()
        end
    end
    local function tween(object, props, duration)
        if ui.Destroyed or not object then return end
        cancelTween(object)
        local t = TweenService:Create(object, TweenInfo.new(duration or 0.25), props)
        tweens[object] = t
        t:Play()
        return t
    end
    local sounds, mixer = {}, nil
    local soundFolder = findPath(ReplicatedStorage, {"Assets", "Sounds", "SFX", "UI"})
    local fallbackSounds = {hover = {"6676616742", 0.5, 1}, hoverEnd = {"6676616742", 0.5, 0.8},
        select = {"6676615443", 0.75, 1}, switch01 = {"9120101530", 0.4, 1}, tick01 = {"9114480705", 0.025, 1}}
    task.spawn(function()
        local module = findPath(ReplicatedStorage, {"Modules", "Rendering", "Sounds"})
        if module then
            local ok, result = pcall(require, module)
            if ok and type(result) == "table" and not ui.Destroyed then mixer = result end
        end
    end)
    local function sound(name)
        if ui.Destroyed then return end
        if mixer and mixer.Play then
            local ok = pcall(mixer.Play, mixer, name, name == "tick" and {Volume = 0.025} or nil)
            if ok then return end
        end
        local key = name == "switch" and "switch01" or name == "tick" and "tick01" or name
        if not sounds[key] then
            local source = soundFolder and soundFolder:FindFirstChild(key)
            local s = clone(source)
            if not s then
                local data = fallbackSounds[key]
                if not data then return end
                s = make("Sound", {Name = key, SoundId = "rbxassetid://" .. data[1], Volume = data[2], PlaybackSpeed = data[3]}, nil)
            end
            if name == "tick" then s.Volume = 0.025 end
            s.Parent, sounds[key] = screen, s
        end
        sounds[key]:Play()
    end
    local function hover(button)
        button.AutoButtonColor = false
        listen(button.MouseEnter, function() sound("hover") end)
        listen(button.MouseLeave, function() sound("hoverEnd") end)
    end
    local function caption(parent, name, text, size)
        return make("TextLabel", {Name = name, BackgroundTransparency = 1, BorderSizePixel = 0,
            Size = size or UDim2.fromScale(1, 1), Text = text, TextColor3 = colors.bone, TextSize = 22, TextWrapped = true}, parent)
    end
    -- custom window (no game settings clone) to avoid showing Forsaken settings behind
    local backdrop = make("Frame", {Name = "Backdrop", Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.fromRGB(5, 5, 8),
        BackgroundTransparency = 0.72, BorderSizePixel = 0, ZIndex = 1, Visible = false}, screen)
    local panel = make("Frame", {Name = "MacroWindow", AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
        Size = UDim2.new(1, -20, 0, 0), Visible = false, ClipsDescendants = true, BackgroundTransparency = 1,
        BorderSizePixel = 0, ZIndex = 5}, screen)
    ui.Panel = panel
    local container = make("Frame", {Name = "SettingsContainer", BackgroundColor3 = Color3.fromRGB(16, 16, 20),
        BackgroundTransparency = 0.15, BorderSizePixel = 0, Size = UDim2.fromScale(0.7, 0.75),
        AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), ZIndex = 6}, panel)
    make("UICorner", {CornerRadius = UDim.new(0, 10)}, container)
    local containerStroke = make("UIStroke", {Color = accent, Thickness = 1.5, Transparency = 0.35}, container)
    local containerGradient = make("UIGradient", {Color = ColorSequence.new(Color3.fromRGB(28, 24, 40), Color3.fromRGB(12, 12, 18)),
        Rotation = 90}, container)
    make("UIAspectRatioConstraint", {AspectRatio = 1.54}, container)
    local contents = container:FindFirstChild("Contents") or make("ScrollingFrame", {BackgroundTransparency = 1}, container)
    for _, child in ipairs(contents:GetChildren()) do
        if child:IsA("GuiObject") or child:IsA("Folder") then child:Destroy() end
    end
    contents.Visible = false
    local host = make("Frame", {Name = "MacroContents", BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0),
        Position = UDim2.fromScale(0.5, 0.035), Size = UDim2.fromScale(0.93, 0.935)}, container)
    local heading = clone(templates and templates:FindFirstChild("Seperator"), "Separator")
        or make("ImageLabel", {BackgroundTransparency = 1, Image = "rbxassetid://19000746528"}, nil)
    heading.Name, heading.Position, heading.Size, heading.Parent = "MacroHeading", UDim2.new(0.5,0,0,0), UDim2.new(1, 0, 0, 44), host
    local title = heading:FindFirstChild("Title") or caption(heading, "Title", "macro")
    title.Text, title.TextSize, title.Size = (type(Bot.L)=="function" and Bot.L("title") or "forsakened ai bots"), 32, UDim2.new(1, -80, 1, 0)
    title.Position, title.AnchorPoint = UDim2.new(0, 40, 0, 0), Vector2.new(0, 0)
    title.TextColor3 = accent
    if heading:IsA("ImageLabel") or heading:IsA("ImageButton") then heading.ImageColor3 = accent end
    local close = clone(findPath(menus, {"Rules", "RulesScreen", "RulesContainer", "Exit"}), "Close")
        or make("ImageButton", {Image = "rbxassetid://81726400449787", BackgroundTransparency = 1}, nil)
    close.Name, close.AnchorPoint, close.Position = "CloseMacro", Vector2.new(1, 0), UDim2.new(1, -4, 0, 4)
    close.Size, close.Parent, close.ZIndex = UDim2.fromOffset(36, 36), host, 5
    if not close:FindFirstChildWhichIsA("TextLabel", true) then caption(close, "Text", "x") end
    hover(close)
    listen(close.MouseEnter, function() tween(close, {Size = UDim2.fromOffset(42, 42)}, 0.2) end)
    listen(close.MouseLeave, function() tween(close, {Size = UDim2.fromOffset(36, 36)}, 0.2) end)
    ui.CloseButton = close
    local tabSource = live({"MainUI", "InventoryScreen", "InventoryRoot", "InventoryContainer", "Topbar", "Survivors"})
        or findPath(menus, {"Inventory", "InventoryScreen", "InventoryRoot", "InventoryContainer", "Topbar", "Survivors"})
    local function tabVisual(name)
        local button = clone(tabSource, "Tabs") or make("ImageButton", {BackgroundTransparency = 1,
            Image = "rbxassetid://18979009315", ImageColor3 = colors.panel}, nil)
        button.Name, button.Visible, button.AutoButtonColor = name, true, false
        local text = button:FindFirstChild("Title") or caption(button, "Title", name)
        text.Text = name:lower()
        return button, text
    end
    local tabs, pages, selectedTab = {}, {}, nil
    local tabBar = make("Frame", {Name = "Tabs", BackgroundTransparency = 1,
        Position = UDim2.fromOffset(0, 50), Size = UDim2.new(1, 0, 0, 38)}, host)
    local function selectTab(name, audible)
        if selectedTab == name then return end
        sliderDrag, selectedTab = nil, name
        for key, entry in pairs(tabs) do
            local selected = key == name
            pages[key].Visible = selected
            tween(entry.button, {ImageColor3 = selected and colors.bone or colors.panel})
            tween(entry.text, {TextColor3 = selected and colors.panel or colors.bone})
        end
        if audible then sound("select") end
    end
    for i, name in ipairs({"MAIN", "SETTINGS", "STATS", "OTHERS"}) do
        local tab, text = tabVisual(name)
        tab.AnchorPoint, tab.Position = Vector2.new(0, 0), UDim2.fromScale((i - 1) / 4, 0)
        tab.Size, tab.Parent = UDim2.new(1 / 4, -6, 1, 0), tabBar
        local page = clone(contents)
        page.Name, page.AnchorPoint, page.Position = name, Vector2.new(0, 0), UDim2.fromOffset(0, 98)
        page.Size, page.CanvasSize = UDim2.new(1, 0, 1, -126), UDim2.new()
        page.AutomaticCanvasSize, page.ScrollBarThickness, page.Visible = Enum.AutomaticSize.Y, 5, false
        page.ScrollBarImageColor3, page.BorderSizePixel, page.Parent = accent, 0, host
        local layout = page:FindFirstChildOfClass("UIListLayout") or make("UIListLayout", {}, page)
        layout.Padding, layout.SortOrder, layout.HorizontalAlignment = UDim.new(0, 10), Enum.SortOrder.LayoutOrder, Enum.HorizontalAlignment.Left
        local padding = page:FindFirstChildOfClass("UIPadding") or make("UIPadding", {}, page)
        padding.PaddingLeft, padding.PaddingRight, padding.PaddingBottom = UDim.new(0, 8), UDim.new(0, 12), UDim.new(0, 12)
        pages[name], tabs[name] = page, {button = tab, text = text}
        hover(tab)
        listen(tab.Activated, function() selectTab(name, true) end)
    end
    contents:Destroy()
    ui.Pages, ui.Tabs = pages, tabs
    selectTab("MAIN", false)
    local footer = caption(host, "KeyboardHints", (type(Bot.L)=="function" and Bot.L("footer") or "f6 enable / pause â¢ right ctrl open / close"), UDim2.new(1, 0, 0, 22))
    footer.Position, footer.TextSize, footer.TextColor3 = UDim2.new(0, 0, 1, -22), 16, colors.ash
    local order, actionStyles = 0, {}
    local statSource = findPath(menus, {"Stats", "Templates", "Title"})
    local function label(parent, name, text, height, muted)
        order += 1
        local row = clone(statSource, "Text") or caption(nil, name, text)
        row.Name, row.Text, row.Size, row.LayoutOrder = name, text, UDim2.new(1, -8, 0, height or 30), order
        row.TextSize, row.TextScaled, row.TextWrapped = 22, false, true
        row.TextXAlignment, row.TextYAlignment = Enum.TextXAlignment.Left, Enum.TextYAlignment.Center
        row.TextColor3, row.Visible, row.Parent = muted and colors.ash or colors.bone, true, parent
        return row
    end
    local function button(parent, name, text, callback)
        order += 1
        local surface = tabVisual(name .. "Surface")
        surface.Size, surface.LayoutOrder, surface.Parent = UDim2.new(1, -12, 0, 40), order, parent
        surface.AnchorPoint = Vector2.new(0, 0)
        local oldText = surface:FindFirstChild("Title")
        if oldText then oldText:Destroy() end
        surface.Active, surface.Selectable = false, false
        local action = make("TextButton", {Name = name, BackgroundTransparency = 1, BorderSizePixel = 0,
            Size = UDim2.fromScale(1, 1), Text = text, TextSize = 23, TextColor3 = colors.bone, AutoButtonColor = false}, surface)
        local state = {surface = surface, hovering = false, selected = false}
        local function paint()
            local active = state.selected or state.hovering
            tween(surface, {ImageColor3 = active and colors.bone or colors.panel})
            tween(action, {TextColor3 = active and colors.panel or colors.bone})
        end
        state.paint, actionStyles[action] = paint, state
        hover(action)
        listen(action.MouseEnter, function() state.hovering = true; paint() end)
        listen(action.MouseLeave, function() state.hovering = false; paint() end)
        listen(action.Activated, function() sound("select"); callback() end)
        paint()
        return action
    end
    local greeting = label(pages.MAIN, "SeasonGreeting", "happy halloween", 42)
    greeting.TextSize, greeting.TextColor3, greeting.TextXAlignment = 29, accent, Enum.TextXAlignment.Center
    local introduction = label(pages.MAIN, "SeasonIntroduction", "the game has a halloween event so we added some features that help you with the halloween event", 72, true)
    introduction.TextSize, introduction.TextXAlignment = 20, Enum.TextXAlignment.Center
    local enableButton = button(pages.MAIN, "EnableMacro", "enable macro", function() Bot:SetEnabled(not Bot.Enabled) end)
    ui.EnableButton = enableButton
    ui.StatusLabel = label(pages.MAIN, "Status", "state  /  disabled")
    ui.ActorLabel = label(pages.MAIN, "Character", "character  /  waiting")
    ui.TargetLabel = label(pages.MAIN, "Target", "target  /  —", 44)
    ui.StaminaLabel = label(pages.MAIN, "Stamina", "stamina  /  —")
    order += 1
    local bar = make("Frame", {Name = "StaminaBar", Size = UDim2.new(1, -14, 0, 4), LayoutOrder = order,
        BackgroundColor3 = colors.line, BorderSizePixel = 0}, pages.MAIN)
    ui.Fill = make("Frame", {Size = UDim2.fromScale(0, 1), BackgroundColor3 = colors.bone, BorderSizePixel = 0}, bar)
    ui.NoticeLabel = label(pages.MAIN, "Notice", Bot.LastNotice, 70, true)
    local function settingLabels(row, text, description)
        local name = row:FindFirstChild("SettingName") or caption(row, "SettingName", text)
        local desc = row:FindFirstChild("SettingDesc") or caption(row, "SettingDesc", description)
        name.Text, desc.Text = text, description
        name.Size, name.Position, name.AnchorPoint = UDim2.fromScale(0.6, 0.55), UDim2.new(), Vector2.new(0, 0)
        desc.Size, desc.Position, desc.AnchorPoint = UDim2.fromScale(0.68, 0.42), UDim2.fromScale(0, 1), Vector2.new(0, 1)
        for _, pair in ipairs({{name, 26}, {desc, 17}}) do
            local object = pair[1]
            object.TextScaled, object.TextWrapped, object.TextXAlignment = true, true, Enum.TextXAlignment.Left
            local constraint = object:FindFirstChildOfClass("UITextSizeConstraint") or make("UITextSizeConstraint", {}, object)
            constraint.MinTextSize, constraint.MaxTextSize = 10, pair[2]
        end
    end
    local function settingRow(source, name, height, parent)
        order += 1
        local row = clone(source, name) or make("Frame", {BackgroundTransparency = 1}, nil)
        row.Name, row.Size, row.LayoutOrder, row.Visible, row.Parent = name, UDim2.new(0.8, 0, 0, height), order, true, parent or pages.SETTINGS
        row.ClipsDescendants = false
        return row
    end
    local checkSource = findPath(templates, {"Bool", "Checkbox"})
    local function toggleSetting(name, text, description, parent)
        local row = settingRow(checkSource, name, 70, parent)
        settingLabels(row, text, description)
        local check = row:FindFirstChild("CheckboxButton") or make("ImageButton", {Name = "CheckboxButton",
            BackgroundTransparency = 1, Image = "rbxassetid://18953971849", AnchorPoint = Vector2.new(0.5, 0.5),
            Position = UDim2.fromScale(0.875, 0.5), Size = UDim2.fromOffset(56, 56)}, row)
        local checked = check:FindFirstChild("Checked") or make("ImageLabel", {Name = "Checked", BackgroundTransparency = 1,
            Image = "rbxassetid://18953976521", Size = UDim2.fromScale(0.75, 0.75), AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5)}, check)
        checked.Visible = Settings[name] == true
        hover(check)
        listen(check.Activated, function()
            Settings[name] = not Settings[name]
            checked.Visible = Settings[name]
            sound("switch")
            if name == "Abilities" and not Settings[name] and Bot.Ability then Bot.Ability:Reset() end
            if (name == "AutoServerHop" or name == "AutoLowPlayerHop" or name == "AutoReconnect") and ui.RefreshServerHop then ui:RefreshServerHop() end
            if (name == "AutoLowestSurvivor" or name == "AutoLowestKiller" or name == "AutoSwitchMaxSurvivor" or name == "AutoSwitchMaxKiller") and ui.RefreshStats then ui:RefreshStats(true) end
        end)
        return row
    end
    toggleSetting("Objectives", "repair generators", "find a generator and solve its puzzle.")
    toggleSetting("Abilities", "use character abilities", "use abilities for the current character.")
    toggleSetting("DodgeAttacks", "dodge incoming attacks", "evade targeted attacks when there is room to move.")
    toggleSetting("Items", "use carried items", "use available items like bloxy cola or medkits when they help survival.")
    toggleSetting("CharacterCombos", "use character combos", "use the current character's available ability combinations.")
    toggleSetting("FunnyEmotes", "emote", "can emote sometimes in intermission, safe moments, and near emoting survivors.")
    toggleSetting("AutoHookKeys", "nosferatu hook reel/escape keys", "press the current hook key to reel in or escape; skips preview keys.")
    toggleSetting("AssistAllies", "help teammates / counterattack", "help nearby allies while healthy and ready.")
    toggleSetting("AvoidKiller", "survivor escape", "leave danger and find an escape route.")
    toggleSetting("RequireThreat", "escape on attack, pursuit or contact", "turn off to also react to the wider detection radius.")
    toggleSetting("Jump", "jump over obstacles", "allow jumps along a reachable path. (idk why i added this i thought it will be funny LOLZ)")
    toggleSetting("AllowDrops", "take downhill ledge shortcuts", "use a checked landing when chasing or escaping.")
    toggleSetting("EmergencySprint", "spend reserve in danger", "use remaining stamina when escape is urgent.")
    toggleSetting("PrioritizeSupports", "prioritize support survivors", "prefer visible support survivors while keeping nearby targets in reach.")
    toggleSetting("AutoJaneQuests", "complete jane doe quests", "talk to jane in the lobby and collect her documents during rounds.")
    local sliderSource = findPath(templates, {"Number", "Slider"})
    local function numberSetting(name, text, description, step, low, high, parent)
        local row = settingRow(sliderSource, name, 78, parent)
        settingLabels(row, text, description)
        local track = row:FindFirstChild("DragBar")
        if not track then
            make("ImageLabel", {Name = "DragBarBackground", BackgroundTransparency = 1,
                Image = "rbxassetid://125225912214611", ImageColor3 = colors.panel, AnchorPoint = Vector2.new(0.5, 0.5),
                Position = UDim2.fromScale(0.875, 0.5), Size = UDim2.fromScale(0.5, 0.725)}, row)
            track = make("Frame", {Name = "DragBar", BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5),
                Position = UDim2.fromScale(0.875, 0.5), Size = UDim2.fromScale(0.4, 0.725)}, row)
        end
        local knob = track:FindFirstChild("Dragger") or make("ImageButton", {Name = "Dragger", BackgroundTransparency = 1,
            Image = "rbxassetid://130893928901265", AnchorPoint = Vector2.new(0.5, 0.5), Size = UDim2.fromOffset(36, 36)}, track)
        local valueLabel = knob:FindFirstChild("Title") or caption(knob, "Title", "")
        local function setValue(value, audible)
            local snapped = math.clamp(math.floor(value / step + 0.5) * step, low, high)
            snapped = math.floor(snapped * 100 + 0.5) / 100
            local changed = Settings[name] ~= snapped
            Settings[name] = snapped
            if name == "Reserve" then Settings.Resume = math.max(snapped + 15, 42) end
            valueLabel.Text = string.format("%g", snapped)
            tween(knob, {Position = UDim2.fromScale((snapped - low) / (high - low), 0.5)}, 0.1)
            if changed and audible then sound("tick") end
            if changed and (name == "ServerHopMinutes" or name == "LowPlayerHopThreshold") and ui.RefreshServerHop then ui:RefreshServerHop() end
        end
        local function updatePointer(input)
            if track.AbsoluteSize.X > 0 then
                setValue(low + (high - low) * math.clamp((input.Position.X - track.AbsolutePosition.X) / track.AbsoluteSize.X, 0, 1), true)
            end
        end
        local function start(input)
            if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
                sliderDrag = {input = input, update = updatePointer}
                updatePointer(input)
                sound("switch")
            end
        end
        track.Active = true
        hover(knob)
        listen(track.InputBegan, start)
        listen(knob.InputBegan, start)
        listen(knob.InputBegan, function(input)
            if input.KeyCode == Enum.KeyCode.Left or input.KeyCode == Enum.KeyCode.DPadLeft then setValue(Settings[name] - step, true) end
            if input.KeyCode == Enum.KeyCode.Right or input.KeyCode == Enum.KeyCode.DPadRight then setValue(Settings[name] + step, true) end
        end)
        setValue(Settings[name], false)
        return row
    end
    numberSetting("GraffitiMinSpacing", "minimum graffiti spacing", "minimum distance between new graffiti spots, in studs. unfinished sprays are finished first.", 5, 15, 120)
    numberSetting("Reserve", "survivor stamina reserve", "stamina kept for an escape.", 5, 25, 65)
    numberSetting("KillerReserve", "killer stamina reserve", "stamina kept during a chase.", 5, 5, 65)
    numberSetting("KillerResume", "killer sprint restart (%)", "recover to this percent before sprinting again.", 1, 90, 100)
    numberSetting("MaxDropHeight", "maximum ledge drop", "maximum height of a checked drop, in studs.", 5, 10, 80)
    numberSetting("SafeDistance", "escape distance", "minimum separation before leaving escape mode.", 10, 50, 160)
    numberSetting("ContactDistance", "killer contact distance", "nearby visible killers trigger an escape.", 3, 6, 36)
    numberSetting("AssistWindow", "help window (seconds)", "maximum time spent approaching to help an ally.", 1, 3, 8)
    numberSetting("FleeMultiplier", "distance multiplier", "run this much farther than the initial separation.", 0.1, 1.5, 2.5)
    label(pages.SETTINGS, "RouteHint", "roaming: 50–100 studs. corner escape: 100–150 studs along a reachable route.", 60, true)
    local cards, selectors = {Survivor = {}, Killer = {}}, {}
    local notificationSource = findPath(ReplicatedStorage, {"Modules", "Utilities", "Notifications", "NotificationTemplates", "Achievement"})
    local function catalog(role)
        local progression = Bot.Progression
        if not progression or type(progression.GetCatalog) ~= "function" then return {} end
        local ok, entries = pcall(progression.GetCatalog, progression, role)
        return ok and type(entries) == "table" and entries or {}
    end
    local function section(parent, name, text)
        order += 1
        local row = clone(templates and templates:FindFirstChild("Seperator"))
            or make("ImageLabel", {BackgroundTransparency = 1, Image = "rbxassetid://19000746528"}, nil)
        row.Name, row.AnchorPoint, row.Size, row.LayoutOrder = name, Vector2.new(), UDim2.new(1, -12, 0, 38), order
        row.Visible, row.Parent = true, parent
        if row:IsA("ImageLabel") or row:IsA("ImageButton") then row.ImageColor3 = accent end
        local textLabel = row:FindFirstChild("Title") or caption(row, "Title", text)
        textLabel.Text, textLabel.TextSize, textLabel.TextScaled, textLabel.TextColor3 = text, 25, false, colors.bone
        return row
    end
    local function card(parent, role, entry)
        local row = clone(notificationSource, "CharacterCard") or make("Frame", {BackgroundTransparency = 1}, nil)
        row.Name, row.Size, row.Visible, row.Parent = tostring(entry.Id), UDim2.new(1, -12, 0, 94), true, parent
        local main = row:FindFirstChild("Main") or make("Frame", {Name = "Main", BackgroundTransparency = 1}, row)
        main.AnchorPoint, main.Position, main.Size = Vector2.new(0, 0.5), UDim2.new(0, 46, 0.5, 0), UDim2.new(1, -52, 0, 76)
        local background = main:FindFirstChild("Background") or make("ImageLabel", {Name = "Background", BackgroundTransparency = 1,
            Image = "rbxassetid://132359932099303", Size = UDim2.fromScale(1, 1)}, main)
        background.Visible = true
        local border = main:FindFirstChild("IconBackground") or make("ImageLabel", {Name = "IconBackground", BackgroundTransparency = 1,
            Image = "rbxassetid://123631799697059", AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0, 0.5),
            Size = UDim2.fromOffset(84, 84)}, main)
        border.ImageColor3 = accent
        border.Size, border.Position, border.AnchorPoint = UDim2.fromOffset(84, 84), UDim2.fromScale(0, 0.5), Vector2.new(0.5, 0.5)
        local icon = main:FindFirstChild("Icon") or make("ImageLabel", {Name = "Icon", BackgroundTransparency = 1}, main)
        icon.Size, icon.Position, icon.AnchorPoint = UDim2.fromOffset(72, 72), UDim2.fromScale(0, 0.5), Vector2.new(0.5, 0.5)
        icon.ImageColor3, icon.ScaleType = colors.bone, Enum.ScaleType.Fit
        local titles = main:FindFirstChild("Titles") or make("Frame", {Name = "Titles", BackgroundTransparency = 1}, main)
        for _, child in ipairs(titles:GetChildren()) do if child:IsA("UIListLayout") then child:Destroy() end end
        titles.AnchorPoint, titles.Position, titles.Size = Vector2.new(), UDim2.new(0, 50, 0, 4), UDim2.new(1, -58, 1, -8)
        local primary = titles:FindFirstChild("Primary") or caption(titles, "Primary", "")
        local secondary = titles:FindFirstChild("Secondary") or caption(titles, "Secondary", "")
        for _, item in ipairs({primary, secondary}) do
            item.AnchorPoint, item.TextXAlignment, item.TextYAlignment = Vector2.new(), Enum.TextXAlignment.Left, Enum.TextYAlignment.Center
            item.TextScaled, item.TextWrapped = false, false
            item.TextTruncate, item.TextColor3 = Enum.TextTruncate.AtEnd, colors.bone
        end
        primary.Position, primary.Size, primary.TextSize = UDim2.new(), UDim2.new(1, 0, 0.54, 0), 24
        secondary.Position, secondary.Size, secondary.TextSize = UDim2.fromScale(0, 0.54), UDim2.new(1, 0, 0.46, 0), 19
        return {row = row, icon = icon, primary = primary, secondary = secondary}
    end
    local lists = {}
    for _, role in ipairs({"Survivor", "Killer"}) do
        section(pages.STATS, role .. "Heading", role:lower() .. " levels")
        order += 1
        local list = make("Frame", {Name = role .. "Cards", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 0),
            AutomaticSize = Enum.AutomaticSize.Y, LayoutOrder = order}, pages.STATS)
        make("UIListLayout", {SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 4)}, list)
        lists[role] = list
    end
    section(pages.STATS, "SelectionHeading", "character selection")
    toggleSetting("AutoLowestSurvivor", "select lowest survivor", "equip your lowest level owned survivor during intermission.", pages.STATS)
    toggleSetting("AutoLowestKiller", "select lowest killer", "equip your lowest level owned killer during intermission.", pages.STATS)
    toggleSetting("AutoSwitchMaxSurvivor", "switch maxed survivors", "change survivor after reaching level 100.", pages.STATS)
    toggleSetting("AutoSwitchMaxKiller", "switch maxed killers", "change killer after reaching level 100.", pages.STATS)
    local dropdownSource = findPath(templates, {"String", "Dropdown"})
    local expandedSelector
    local function selectSetting(name, role, text, description, nextChoice)
        local row = settingRow(dropdownSource, name, 78, pages.STATS)
        settingLabels(row, text, description)
        local dropdown = row:FindFirstChild("DropdownFrame")
        if not dropdown or not dropdown:IsA("GuiButton") then
            if dropdown then dropdown:Destroy() end
            dropdown = make("ImageButton", {Name = "DropdownFrame", BackgroundTransparency = 1,
                Image = "rbxassetid://18954013854"}, row)
        end
        dropdown.AnchorPoint, dropdown.Position, dropdown.Size = Vector2.new(0.5, 0.5), UDim2.new(0.875, 0, 0, 36), UDim2.new(0.35, 0, 0, 48)
        for _, child in ipairs(dropdown:GetChildren()) do
            if child.Name == "Options" or child:IsA("UIAspectRatioConstraint") then child:Destroy() end
        end
        local chosen = dropdown:FindFirstChild("ChosenValue") or make("ImageLabel", {Name = "ChosenValue", BackgroundTransparency = 1,
            Image = "rbxassetid://18954024670", Position = UDim2.fromScale(0.2727, 0.1532), Size = UDim2.fromScale(0.6561, 0.75)}, dropdown)
        local chosenText = chosen:FindFirstChild("Title") or caption(chosen, "Title", "")
        chosenText.TextColor3, chosenText.TextSize, chosenText.TextScaled = colors.panel, 18, true
        local nameLabel, descLabel = row:FindFirstChild("SettingName"), row:FindFirstChild("SettingDesc")
        nameLabel.Position, nameLabel.Size = UDim2.new(), UDim2.new(0.6, 0, 0, 40)
        descLabel.AnchorPoint, descLabel.Position, descLabel.Size = Vector2.new(), UDim2.new(0, 0, 0, 42), UDim2.new(0.68, 0, 0, 32)
        local choices = make("Frame", {Name = "MacroChoices", BackgroundTransparency = 1, Position = UDim2.new(0, 0, 0, 80),
            Size = UDim2.new(1.2, 0, 0, 0), Visible = false}, row)
        make("UIListLayout", {SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 4)}, choices)
        local state = {row = row, choices = choices, text = chosenText, name = name, role = role, nextChoice = nextChoice, links = {}}
        local function collapse()
            choices.Visible, row.Size = false, UDim2.new(0.8, 0, 0, 78)
            if expandedSelector == state then expandedSelector = nil end
        end
        state.collapse = collapse
        local function rebuild()
            for _, link in ipairs(state.links) do link:Disconnect() end
            table.clear(state.links)
            for _, child in ipairs(choices:GetChildren()) do if child:IsA("GuiObject") then child:Destroy() end end
            local options = {{Id = "", Name = nextChoice and "auto" or "initial equipped"}}
            if nextChoice then table.insert(options, {Id = "none", Name = "none"}) end
            for _, entry in ipairs(catalog(role)) do
                if entry.Owned then table.insert(options, {Id = entry.Id, Name = entry.Name or entry.Id}) end
            end
            for i, entry in ipairs(options) do
                local option, optionText = tabVisual(tostring(entry.Id))
                optionText.Text = tostring(entry.Name):lower()
                option.Size, option.LayoutOrder, option.Parent = UDim2.new(1, 0, 0, 34), i, choices
                option.ImageColor3 = Settings[name] == entry.Id and colors.bone or colors.panel
                optionText.TextColor3 = Settings[name] == entry.Id and colors.panel or colors.bone
                optionText.TextSize, optionText.TextScaled = 20, false
                table.insert(state.links, option.Activated:Connect(function()
                    Settings[name] = entry.Id
                    chosenText.Text = tostring(entry.Name):lower()
                    collapse()
                    sound("switch")
                    if ui.RefreshStats then ui:RefreshStats(true) end
                end))
            end
            local height = #options * 38
            choices.Size, row.Size, choices.Visible = UDim2.new(1.2, 0, 0, height), UDim2.new(0.8, 0, 0, height + 82), true
        end
        hover(dropdown)
        listen(dropdown.Activated, function()
            if choices.Visible then collapse() else
                if expandedSelector then expandedSelector.collapse() end
                expandedSelector = state
                rebuild()
            end
            sound("select")
        end)
        table.insert(selectors, state)
        return state
    end
    selectSetting("BaseSurvivor", "Survivor", "base survivor", "used when every owned survivor is maxed.", false)
    selectSetting("BaseKiller", "Killer", "base killer", "used when every owned killer is maxed.", false)
    selectSetting("NextSurvivor", "Survivor", "next survivor", "first choice after the current survivor reaches level 100.", true)
    selectSetting("NextKiller", "Killer", "next killer", "first choice after the current killer reaches level 100.", true)
    local hopHeading = section(pages.SETTINGS, "ServerHopHeading", "server hopping")
    if hopHeading:IsA("ImageLabel") or hopHeading:IsA("ImageButton") then hopHeading.ImageColor3 = colors.bone end
    toggleSetting("AutoServerHop", "auto server hop", "when the timer ends, wait until you die or the round ends.")
    numberSetting("ServerHopMinutes", "hop interval (minutes)", "10–60 minutes before a hop is queued.", 1, 10, 60)
    toggleSetting("AutoLowPlayerHop", "hop when player count is low", "hop at or below the player limit, once dead or in the lobby.")
    numberSetting("LowPlayerHopThreshold", "low player limit", "counts everyone, including you. 1 means you are alone.", 1, 1, 3)
    toggleSetting("AutoReconnect", "rejoin after disconnect", "tries another server after connection loss. roblox must remain open.")
    button(pages.SETTINGS, "HopServerNow", "hop to another server", function()
        local hop = Bot.ServerHop
        if hop and type(hop.Hop) == "function" then
            local ok = pcall(hop.Hop, hop, true)
            if not ok then
                ui.ServerHopLabel.Text = "server hop could not start"
                return
            end
        else
            ui.ServerHopLabel.Text = "server hopping is loading"
            return
        end
        ui:RefreshServerHop()
    end)
    ui.ServerHopLabel = label(pages.SETTINGS, "ServerHopStatus", "auto server hop off", 90, true)
    ui.ServerHopLabel.TextSize = 18
    ui.ReconnectLabel = label(pages.SETTINGS, "ReconnectStatus", "", 70, true)
    ui.ReconnectLabel.TextSize = 17
    ui.PreferencesLabel = label(pages.SETTINGS, "SavedSettingsStatus", "", 42, true)
    ui.PreferencesLabel.TextSize, ui.PreferencesLabel.Visible = 17, false
    function ui:RefreshServerHop()
        if self.Destroyed then return end
        local hop, status, remaining = Bot.ServerHop, (Settings.AutoServerHop or Settings.AutoLowPlayerHop) and "waiting for the next server hop" or "auto server hop off", nil
        if hop and type(hop.GetStatus) == "function" then
            local ok, value = pcall(hop.GetStatus, hop)
            if ok and type(value) == "string" and value ~= "" then status = value:lower() end
        end
        if Settings.AutoServerHop and hop and type(hop.GetRemaining) == "function" then
            local ok, value = pcall(hop.GetRemaining, hop)
            if ok and type(value) == "number" and value == value and value >= 0 and value < math.huge then remaining = math.ceil(value) end
        end
        if remaining and remaining > 0 then
            status ..= string.format("\ntimer: %d:%02d", math.floor(remaining / 60), remaining % 60)
        elseif remaining == 0 and not status:find("timer ended", 1, true) then
            status ..= "\ntimer ended; hop queued"
        end
        if Settings.AutoLowPlayerHop then
            local count
            if hop and type(hop.GetPlayerCount) == "function" then
                local ok, value = pcall(hop.GetPlayerCount, hop)
                if ok and type(value) == "number" then count = value end
            end
            status ..= "\nplayers: " .. tostring(count or "?") .. " | hop at " .. tostring(Settings.LowPlayerHopThreshold) .. " or fewer (includes you)"
        end
        self.ServerHopLabel.Text = status
        if hop and type(hop.GetReconnectStatus) == "function" then
            local ok, value = pcall(hop.GetReconnectStatus, hop)
            if ok then self.ReconnectLabel.Text = tostring(value):lower() end
        end
        local preferences, issue = Bot.Preferences, ""
        if preferences and type(preferences.GetStatus) == "function" then
            local ok, value = pcall(preferences.GetStatus, preferences)
            if ok and type(value) == "string" then issue = value:lower() end
        end
        self.PreferencesLabel.Text, self.PreferencesLabel.Visible = issue, issue ~= ""
    end
    ui:RefreshServerHop()
    ui.ProgressionLabel = label(pages.STATS, "ProgressionStatus", "waiting for character data", 70, true)
    local statsAt = 0
    function ui:RefreshStats(force)
        if self.Destroyed or not force and os.clock() < statsAt then return end
        statsAt = os.clock() + 1
        self:RefreshServerHop()
        local catalogs = {}
        for _, role in ipairs({"Survivor", "Killer"}) do
            local entries, seen = catalog(role), {}
            catalogs[role] = entries
            for i, entry in ipairs(entries) do
                local id = tostring(entry.Id)
                seen[id] = true
                local display = cards[role][id]
                if not display then display = card(lists[role], role, entry); cards[role][id] = display end
                display.row.LayoutOrder = i
                display.primary.Text = tostring(entry.Name or id):lower()
                local level = tonumber(entry.Level)
                local text = level and "level " .. tostring(math.floor(level)) .. " / 100" or "level unknown"
                if level and level >= 100 then text = text .. "  ·  maxed" end
                if entry.Equipped then text = text .. "  ·  equipped"
                elseif not entry.Owned then text = text .. "  ·  locked" end
                display.secondary.Text = text
                display.icon.Image = type(entry.Icon) == "number" and "rbxassetid://" .. entry.Icon or tostring(entry.Icon or "")
                display.icon.ImageTransparency = entry.Owned and 0 or 0.55
            end
            for id, display in pairs(cards[role]) do
                if not seen[id] then display.row:Destroy(); cards[role][id] = nil end
            end
        end
        for _, selector in ipairs(selectors) do
            local value, entries = Settings[selector.name], catalogs[selector.role] or {}
            local text = selector.nextChoice and "auto" or "initial equipped"
            if value == "none" then text = "none"
            elseif value and value ~= "" and value ~= "auto" then
                text = tostring(value)
                for _, entry in ipairs(entries) do if entry.Id == value then text = entry.Name or entry.Id; break end end
            elseif not selector.nextChoice then
                local progression, baseId = Bot.Progression
                if progression and type(progression.GetBase) == "function" then
                    local ok, result = pcall(progression.GetBase, progression, selector.role)
                    if ok then baseId = result end
                end
                for _, entry in ipairs(entries) do
                    if baseId and entry.Id == baseId or not baseId and entry.Equipped then text = entry.Name or entry.Id; break end
                end
            end
            selector.text.Text = tostring(text):lower()
        end
        local progression = Bot.Progression
        if progression and type(progression.GetStatus) == "function" then
            local ok, status = pcall(progression.GetStatus, progression)
            if ok then self.ProgressionLabel.Text = tostring(status):lower() end
        end
        if type(Bot.L) == "function" then
            pcall(function() title.Text = Bot.L("title") end)
            pcall(function() footer.Text = Bot.L("footer") end)
        end
    end
    button(pages.STATS, "RefreshStats", "refresh levels", function() ui:RefreshStats(true) end)
    ui:RefreshStats(true)

    local function seasonalRow(row)
        local objects = row:GetDescendants()
        table.insert(objects, row)
        for _, object in ipairs(objects) do
            if object:IsA("TextLabel") or object:IsA("TextButton") or object:IsA("TextBox") then
                object.TextColor3 = accent
            elseif object:IsA("ImageLabel") or object:IsA("ImageButton") then
                local color = object.ImageColor3
                if math.max(color.R, color.G, color.B) > 0.65 then object.ImageColor3 = accent end
            end
        end
        return row
    end
    seasonalRow(section(pages.SETTINGS, "HalloweenHeading", "halloween event"))
    seasonalRow(toggleSetting("AutoCandy", "collect candies", "collect nearby candy while keeping escape and chases first."))
    seasonalRow(toggleSetting("AutoPumpkins", "smash pumpkins", "attack nearby pumpkins as killer when the chase allows it."))
    seasonalRow(toggleSetting("FocusHalloweenTiers", "focus halloween tiers", "use live portrait quest actions, equip during intermission, and claim ready tiers."))
    seasonalRow(toggleSetting("AutoHalloweenGeneralQuests", "do general halloween quests", "work on active general quests; portraits take priority when both are on."))
    ui.QuestLabel = seasonalRow(label(pages.MAIN, "HalloweenQuestStatus", "waiting for halloween quest data", 100, true))
    seasonalRow(numberSetting("CandyRadius", "survivor candy range", "maximum distance for a nearby candy detour.", 2, 6, 60))
    seasonalRow(numberSetting("KillerCandyRadius", "killer candy range", "short candy detours so survivors stay the main target.", 1, 4, 18))
    seasonalRow(numberSetting("PumpkinRadius", "pumpkin range", "maximum distance to approach a pumpkin.", 1, 6, 24))

    ui.DiagnosticsLabel = label(pages.OTHERS, "Diagnostics", "checking game systems…", 180)
    button(pages.OTHERS, "PauseMacro", "pause and release inputs", function() Bot:SetEnabled(false) end)
    button(pages.OTHERS, "RescanMacro", "rescan game systems", function()
        Bot:SetEnabled(false)
        if Bot.LoadIntegrations then Bot:LoadIntegrations() end
    end)
    button(pages.OTHERS, "UnloadMacro", "unload macro", function() Bot:Destroy() end)

    local launcherHost = make("Frame", {Name = "MacroLauncherHost", BackgroundTransparency = 1,
        AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.947, 0, 0.808, 0),
        Size = UDim2.fromOffset(90, 100)}, screen)
    local launcher, launchButton, sourceButton
    local appearance = {BG = {198, 8}, GrungeMain = {0, 80}, Grunge = {255, 0}, Highlight = {0, 255}, Icon = {0, 255}, Line = {0, 255}}
    local function paintLauncher()
        if not launchButton then return end
        local ltext = launchButton:FindFirstChild("Text")
        if ltext then
            local desc = ltext:GetDescendants(); table.insert(desc, ltext)
            local want = type(Bot.L)=="function" and Bot.L("launcher") or "bots"
            for _, child in ipairs(desc) do
                if (child:IsA("TextLabel") or child:IsA("TextButton")) and child.Text ~= want then child.Text = want end
            end
        end
        for name, values in pairs(appearance) do
            local child = launchButton:FindFirstChild(name)
            if child and (child:IsA("ImageLabel") or child:IsA("ImageButton")) then
                local c = values[ui.Open and 1 or 2]
                tween(child, {ImageColor3 = Color3.fromRGB(c, c, c)})
            end
        end
        local text = launchButton:FindFirstChild("Text")
        local descendants = text and text:GetDescendants() or {}
        if text then table.insert(descendants, text) end
        for _, child in ipairs(descendants) do
            if child:IsA("TextLabel") then tween(child, {TextColor3 = accent})
            elseif child:IsA("ImageLabel") then tween(child, {ImageColor3 = ui.Open and Color3.fromRGB(224, 224, 224) or colors.panel}) end
        end
    end
    local function findSidebarButton()
        local middle = live({"MainUI", "Sidebar", "Middle"})
            or findPath(ReplicatedStorage, {"Systems", "Player", "UI", "SidebarHandler", "Sidebar", "Middle"})
        for _, name in ipairs({"Stats", "Shop", "Inventory", "Achievements", "Spectate"}) do
            local frame = middle and middle:FindFirstChild(name)
            if frame and frame:IsA("Frame") and frame:FindFirstChild("Button") then return frame end
        end
    end
    local function installLauncher(source)
        if launcher then
            for _, child in ipairs(launcher:GetDescendants()) do
                cancelTween(child)
            end
            cancelTween(launcher)
            launcher:Destroy()
        end
        launcher = clone(source, "SidebarButton") or make("Frame", {BackgroundTransparency = 1}, nil)
        launcher.Name, launcher.AnchorPoint, launcher.Position = "MacroLauncher", Vector2.new(0.5, 0.5), UDim2.fromScale(0.5, 0.5)
        launcher.Size, launcher.Visible, launcher.Parent = UDim2.fromScale(1, 1), true, launcherHost
        launcher:SetAttribute("__ButtonInitialized", nil)
        launchButton = launcher:FindFirstChild("Button")
        if not launchButton or not launchButton:IsA("GuiButton") then
            if launchButton then launchButton:Destroy() end
            launchButton = make("ImageButton", {Name = "Button", BackgroundTransparency = 1,
                Size = UDim2.fromScale(1, 1), Image = ""}, launcher)
            make("ImageLabel", {Name = "BG", Image = "rbxassetid://19000746528", BackgroundTransparency = 1,
                Size = UDim2.fromScale(1, 1)}, launchButton)
        end
        local icon = launchButton:FindFirstChild("Icon")
        if not icon or not (icon:IsA("ImageLabel") or icon:IsA("ImageButton")) then
            icon = make("ImageLabel", {Name = "Icon", BackgroundTransparency = 1,
                Size = UDim2.fromScale(0.72, 0.65), Position = UDim2.fromScale(0.14, 0.07)}, launchButton)
        end
        icon.Image = "rbxassetid://87480817894225"
        icon.ImageRectOffset, icon.ImageRectSize = Vector2.zero, Vector2.zero
        local text = launchButton:FindFirstChild("Text")
        if not text then text = make("Frame", {Name = "Text", BackgroundTransparency = 1,
            Size = UDim2.fromScale(1, 0.23), Position = UDim2.fromScale(0, 0.74)}, launchButton) end
        local changed, descendants = false, text:GetDescendants()
        table.insert(descendants, text)
        local launchLabel = type(Bot.L)=="function" and Bot.L("launcher") or "bots"
        for _, child in ipairs(descendants) do
            if child:IsA("TextLabel") or child:IsA("TextButton") then child.Text = launchLabel; changed = true end
        end
        if not changed then caption(text, "Title", launchLabel) end
        launchButton.AutoButtonColor = false
        listen(launcher.MouseEnter, function()
            tween(launcher, {Size = UDim2.fromScale(0.985 / 0.95, 0.25 / 0.22)})
            sound("hover")
        end)
        listen(launcher.MouseLeave, function() tween(launcher, {Size = UDim2.fromScale(1, 1)}); sound("hoverEnd") end)
        -- draggable launcher button
        do
            local drag = nil
            listen(launchButton.InputBegan, function(input)
                if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
                    drag = {input = input, start = input.Position, origin = launcherHost.Position, moved = false}
                end
            end)
            listen(UserInputService.InputChanged, function(input)
                if not drag or (input ~= drag.input and input.UserInputType ~= Enum.UserInputType.MouseMovement and input.UserInputType ~= Enum.UserInputType.Touch) then return end
                local delta = input.Position - drag.start
                if math.abs(delta.X) > 5 or math.abs(delta.Y) > 5 then drag.moved = true end
                if not drag.moved then return end
                local cam = workspace.CurrentCamera
                local vp = cam and cam.ViewportSize or Vector2.new(1920, 1080)
                local size = launcherHost.AbsoluteSize
                local ox = drag.origin.X.Scale * vp.X + drag.origin.X.Offset + delta.X
                local oy = drag.origin.Y.Scale * vp.Y + drag.origin.Y.Offset + delta.Y
                local halfX, halfY = size.X * 0.5, size.Y * 0.5
                ox = math.clamp(ox, halfX, math.max(halfX, vp.X - halfX))
                oy = math.clamp(oy, halfY, math.max(halfY, vp.Y - halfY))
                launcherHost.Position = UDim2.fromOffset(ox, oy)
                launcherHost:SetAttribute("UserMoved", true)
            end)
            listen(UserInputService.InputEnded, function(input)
                if drag and (input == drag.input or input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch) then
                    local wasMoved = drag.moved
                    drag = nil
                    if wasMoved then
                        launcherHost:SetAttribute("SuppressOpen", true)
                        task.delay(0.05, function() if launcherHost and launcherHost.Parent then launcherHost:SetAttribute("SuppressOpen", false) end end)
                    end
                end
            end)
            listen(launchButton.Activated, function()
                if launcherHost:GetAttribute("SuppressOpen") then return end
                ui:Toggle()
            end)
        end
        sourceButton, ui.Launcher, ui.Button = source, launcher, launchButton
        paintLauncher()
    end
    local watched = setmetatable({}, {__mode = "k"})
    local watchedInit = false
    local function watchOtherMenus()
        local main = playerGui:FindFirstChild("MainUI")
        if not main then return end
        for _, name in ipairs({"ShopScreen", "InventoryScreen", "AchievementsScreen", "SpectateScreen", "SettingsScreen", "StatsScreen"}) do
            local menu = main:FindFirstChild(name)
            if menu and menu:IsA("GuiObject") and not watched[menu] then
                watched[menu] = true
                listen(menu:GetPropertyChangedSignal("Visible"), function()
                    if menu.Visible and ui.Open then ui:SetOpen(false, false) end
                end)
            end
        end
        watchedInit = true
    end
    function ui:SetOpen(open, audible)
        if self.Destroyed or self.Open == open then return end
        self.Open, sliderDrag = open == true, nil
        revision += 1
        local token = revision
        if audible ~= false then sound("select") end
        if self.Open then
            panel.Visible = true
            backdrop.Visible = true
            backdrop.BackgroundTransparency = 1
            tween(backdrop, {BackgroundTransparency = 0.72})
            tween(panel, {Size = UDim2.new(1, -20, 1, -20)})
        else
            tween(panel, {Size = UDim2.new(1, -20, 0, 0)})
            tween(backdrop, {BackgroundTransparency = 1})
            task.delay(0.25, function()
                if not ui.Destroyed and token == revision and not ui.Open then
                    panel.Visible = false
                    backdrop.Visible = false
                end
            end)
        end
        paintLauncher()
    end
    function ui:Toggle() self:SetOpen(not self.Open) end
    listen(close.Activated, function() ui:SetOpen(false) end)
    function ui:UpdateEnabled(enabled)
        local _pause = type(Bot.L)=="function" and Bot.L("pause") or "pause macro"
        local _enable = type(Bot.L)=="function" and Bot.L("enable") or "enable macro"
        enableButton.Text = enabled and _pause or _enable
        local state = actionStyles[enableButton]
        if state.selected ~= enabled then state.selected = enabled; state.paint() end
    end
    local lastFitKey = ""
    local function fit()
        if ui.Destroyed then return end
        local camera = workspace.CurrentCamera
        if not camera then return end
        local viewport = camera.ViewportSize
        local fitKey = tostring(viewport.X) .. "x" .. tostring(viewport.Y)
        if fitKey == lastFitKey and launcher and launcherHost and launcherHost.AbsoluteSize.X > 1 then return end
        lastFitKey = fitKey
        container.Size = viewport.X < 900 and UDim2.fromScale(0.94, 0.88) or UDim2.fromScale(0.7, 0.75)
        local candidate = findSidebarButton()
        if candidate ~= sourceButton then installLauncher(candidate) end
        local width, height = 90, 100
        if sourceButton and sourceButton.AbsoluteSize.X > 1 and sourceButton.AbsoluteSize.Y > 1 then
            local size = sourceButton.AbsoluteSize
            width, height = size.X, size.Y
        end
        local scale = math.min(1, math.max(1, viewport.X * 0.106 - 8) / (width * (0.985 / 0.95)),
            math.max(1, viewport.Y * 0.384 - 8) / (height * (0.25 / 0.22)))
        width, height = width * scale, height * scale
        launcherHost.Size = UDim2.fromOffset(width, height)
        if not launcherHost:GetAttribute("UserMoved") then
            launcherHost.Position = UDim2.new(0.947, 0, 0.808, 0)
        end
        for _, page in pairs(pages) do page.ScrollBarThickness = math.clamp(page.AbsoluteSize.X / 44, 3, 12) end
        if not watchedInit then watchOtherMenus() end
    end
    ui.Fit = fit
    installLauncher(findSidebarButton())
    fit()
    listen(UserInputService.InputChanged, function(input)
        if sliderDrag and (input.UserInputType == Enum.UserInputType.MouseMovement or input == sliderDrag.input) then sliderDrag.update(input) end
    end)
    listen(UserInputService.InputEnded, function(input)
        if sliderDrag and (input.UserInputType == Enum.UserInputType.MouseButton1 or input == sliderDrag.input) then sliderDrag = nil; sound("switch") end
    end)
    listen(UserInputService.InputBegan, function(input, processed)
        if processed or UserInputService:GetFocusedTextBox() then return end
        if input.KeyCode == Enum.KeyCode.RightControl then ui:Toggle() end
        if input.KeyCode == Enum.KeyCode.F6 then Bot:SetEnabled(not Bot.Enabled) end
        if input.KeyCode == Enum.KeyCode.F7 and type(Bot.FixSprint) == "function" then Bot.FixSprint() end
        if input.KeyCode == Enum.KeyCode.F8 and type(Bot.LobbyIdle) == "function" then Bot.LobbyIdle(not (Settings.LobbyIdle == true)) end
    end)
    listen(workspace:GetPropertyChangedSignal("CurrentCamera"), fit)
    function ui:Destroy(fromScreen)
        if self.Destroyed then return end
        self.Destroyed, self.Open, sliderDrag = true, false, nil
        for _, selector in ipairs(selectors) do
            for _, link in ipairs(selector.links) do link:Disconnect() end
            table.clear(selector.links)
        end
        revision += 1
        for _, connection in ipairs(connections) do connection:Disconnect() end
        table.clear(connections)
        for _, t in pairs(tweens) do t:Cancel(); t:Destroy() end
        table.clear(tweens)
        if not fromScreen and screen.Parent then screen:Destroy() end
    end
    local function applyZ(root, base)
        for _, d in ipairs(root:GetDescendants()) do
            if d:IsA("GuiObject") then
                local z = d.ZIndex
                if z < base then d.ZIndex = base + z end
            end
        end
    end
    applyZ(panel, 10)
    backdrop.ZIndex = 1
    panel.ZIndex = 5
    container.ZIndex = 6
    listen(screen.Destroying, function() if not ui.Destroyed then ui:Destroy(true) end end)
    return ui
end)()

Bot.UI = UI
local screen, panel, colors, fit = UI.Screen, UI.Panel, UI.Colors, UI.Fit
local enableButton, statusLabel, actorLabel, targetLabel = UI.EnableButton, UI.StatusLabel, UI.ActorLabel, UI.TargetLabel
local staminaLabel, fill, noticeLabel, diagnosticsLabel = UI.StaminaLabel, UI.Fill, UI.NoticeLabel, UI.DiagnosticsLabel

local activeCharacter, targetModel, generatorModel, roamGoal, fleeGoal, fleeingKiller
local activeRole
local lastHealth, previousKiller, previousDistance, previousSenseAt
local fleeStart, fleeExit, nextFleeGoal, nextRoamGoal, nextGeneratorScan, lastThreat = 0, 0, 0, 0, 0, 0
local targetChangedAt = 0
local componentGeneration = 0
local componentStatus = {}
local lastSense, lastAbility = {}, "—"
local activeHelp
local searchEpoch, escapeEpisode = 0, 0
local pendingKind, pendingAt = nil, 0
local nextBackupSearch, nextRoamSearch = 0, 0
local fleeProgressPoint, fleeProgressAt, roamProgressPoint, roamProgressAt
local fleeBackupActive = false
local fleeTransitActive, fleeTransitUntil, nextTransitProbe = false, 0, 0
local failedEscapes, recentRoam = {}, {}
local queuedRoam, roamProvisional

local function safely(object, method)
    if object and object[method] then pcall(object[method], object) end
end
local function cancelSearch()
    searchEpoch += 1
    pendingKind, pendingAt = nil, 0
    safely(Bot.Planner, "Cancel")
    queuedRoam = nil
end
local function resetNavigation()
    safely(Bot.Emotes, "Reset")
    cancelSearch()
    escapeEpisode += 1
    fleeBackupActive = false
    fleeTransitActive, fleeTransitUntil, nextTransitProbe = false, 0, 0
    fleeProgressPoint, fleeProgressAt, roamProgressPoint, roamProgressAt = nil, nil, nil, nil
    failedEscapes, recentRoam = {}, {}
    queuedRoam, roamProvisional = nil, false
    nextBackupSearch, nextRoamSearch = 0, 0
    activeHelp = nil
    safely(Bot.Assist, "Reset")
    safely(Bot.Combat, "Reset")
    safely(Bot.Items, "Cancel")
    safely(Bot.World, "Reset")
end
local function remember(list, point)
    if not point then return end
    for _, old in ipairs(list) do
        if flat(point - old).Magnitude < 18 then return end
    end
    table.insert(list, point)
    if #list > 6 then table.remove(list, 1) end
end
local function cancelObjectives()
    if Bot.Generators then Bot.Generators:Cancel() end
    generatorModel = nil
end
function Bot:SetEnabled(enabled)
    if self.Destroyed then return end
    self.Enabled = enabled == true
    if not self.Enabled then
        safely(self.HookPrompts, "Reset")
        if ctx.releaseInteraction then ctx.releaseInteraction() end
        if ctx.releasePickupFocus then ctx.releasePickupFocus() end
        if ctx.resetSensing then ctx.resetSensing() end
        safely(self.Progression, "Reset")
        safely(self.KillerDoors, "Reset")
        safely(self.Seasonal, "Reset")
        resetNavigation()
        safely(self.Movement, "Stop")
        safely(self.Generators, "Cancel")
        safely(self.Ability, "Reset")
        Input:ReleaseAll()
        self.State = "DISABLED"
        fleeGoal, fleeingKiller, generatorModel, targetModel, roamGoal = nil, nil, nil, nil, nil
        activeCharacter, activeRole, lastHealth = nil, nil, nil
        previousKiller, previousDistance, previousSenseAt = nil, nil, nil
    else
        notify("Autopilot enabled. Waiting for an active character.")
    end
end
function Bot:Destroy()
    if self.Destroyed then return end
    self:SetEnabled(false)
    self.Destroyed = true
    safely(self.ServerHop, "Destroy")
    safely(self.Preferences, "Destroy")
    safely(self.KillerDoors, "Destroy")
    componentGeneration += 1
    safely(self.Movement, "Destroy")
    safely(self.Ability, "Destroy")
    safely(self.Generators, "Destroy")
    safely(self.Planner, "Destroy")
    safely(self.Assist, "Destroy")
    safely(self.Combat, "Destroy")
    safely(self.Items, "Destroy")
    safely(self.World, "Destroy")
    safely(self.Progression, "Destroy")
    safely(self.Emotes, "Destroy")
    safely(self.HookPrompts, "Destroy")
    safely(self.Seasonal, "Destroy")
    safely(self.Credit, "Destroy")
    safely(self.UI, "Destroy")
    for _, connection in ipairs(connections) do connection:Disconnect() end
    Input:ReleaseAll()
    if screen.Parent then screen:Destroy() end
    if env.ForsakenAutopilot == self then env.ForsakenAutopilot = nil end
end
function Bot:LoadIntegrations()
    if self.Destroyed then return end
    resetNavigation()
    componentGeneration += 1
    local generation = componentGeneration
    safely(self.Movement, "Destroy")
    safely(self.Ability, "Destroy")
    safely(self.Generators, "Destroy")
    safely(self.Planner, "Destroy")
    safely(self.Assist, "Destroy")
    safely(self.Combat, "Destroy")
    safely(self.Items, "Destroy")
    safely(self.World, "Destroy")
    safely(self.Progression, "Destroy")
    safely(self.Emotes, "Destroy")
    safely(self.HookPrompts, "Destroy")
    safely(self.Seasonal, "Destroy")
    self.Movement, self.Ability, self.Generators, self.Planner, self.Assist = nil, nil, nil, nil, nil
    self.Combat, self.Items = nil, nil
    self.World, self.Progression, self.Emotes, self.HookPrompts = nil, nil, nil, nil
    self.Seasonal = nil
    componentStatus = {Movement = "loading", Ability = "loading", Generators = "loading", Planner = "loading", Assist = "loading"}
    local constructors = {
        Movement = function() return Movement.new(ctx) end,
        Ability = function() return Ability.new(ctx) end,
        Generators = function() return createGenerators(ctx) end,
        Planner = function() return createDestinationPlanner(ctx) end,
        Assist = function() return createAssistController(ctx) end,
        Combat = function() return createCombatNavigation(ctx) end,
        Items = function() return createItems(ctx) end,
        World = function() return createWorldTactics(ctx) end,
        Progression = function() return createProgression(ctx) end,
        Emotes = function() return createFunnyEmotes(ctx) end,
        HookPrompts = function() return createHookPrompts(ctx) end,
        Seasonal = function() return createSeasonal(ctx) end,
    }
    for name, constructor in pairs(constructors) do
        task.spawn(function()
            local ok, result = pcall(constructor)
            if self.Destroyed or generation ~= componentGeneration then
                if ok then safely(result, "Destroy") end
                return
            end
            if ok then
                self[name] = result
                componentStatus[name] = "ready"
            else
                componentStatus[name] = "unavailable"
                notify(name .. ": " .. tostring(result))
            end
        end)
    end
end

local function modelsIn(name)
    local folder = workspace:FindFirstChild("Players")
    folder = folder and folder:FindFirstChild(name)
    return folder and folder:GetChildren() or {}
end
local function nearest(models, root, preferred)
    local best, bestRoot, bestDistance = nil, nil, math.huge
    local oldRoot = body(preferred)
    local oldDistance = oldRoot and (oldRoot.Position - root.Position).Magnitude or math.huge
    for _, model in ipairs(models) do
        if model ~= root.Parent then
            local r = body(model)
            if r then
                local distance = (r.Position - root.Position).Magnitude
                if distance < bestDistance then best, bestRoot, bestDistance = model, r, distance end
            end
        end
    end
    
    if oldRoot and best and best ~= preferred and oldDistance < bestDistance * 1.4 then
        return preferred, oldRoot, oldDistance
    end
    if oldRoot and os.clock() - targetChangedAt < 2 and oldDistance < bestDistance + 24 then
        return preferred, oldRoot, oldDistance
    end
    return best, bestRoot, bestDistance
end

do
    local supportSeen = setmetatable({}, {__mode = "k"})
    local sprintSamples = setmetatable({}, {__mode = "k"})
    local supportNames = {Elliot = true, Builderman = true, Dusekkar = true, Helperbot = true}
    local function isSupport(model)
        local actor = Bot.Ability and Bot.Ability:GetActor(model)
        local name = actor and actor.ActorName or model:GetAttribute("ActorName") or model.Name
        if supportNames[name] then return true end
        local config = actor and actor.Config or {}
        for _, value in ipairs({config.Class or "", config.Role or "", config.Category or "", config.Type or ""}) do
            if type(value) == "string" and value:lower():find("support", 1, true) then return true end
        end
        return false
    end
    ctx.chooseKillerTarget = function(models, root, preferred)
        local best, bestRoot, bestDistance = nearest(models, root, preferred)
        if Settings.PrioritizeSupports == false then return best, bestRoot, bestDistance end
        local support, supportRoot, supportDistance
        local now = os.clock()
        for _, model in ipairs(models) do
            local r = body(model)
            if r and isSupport(model) then
                local distance = (r.Position - root.Position).Magnitude
                if distance <= 120 and visible(root.Position, r.Position, root.Parent) then
                    supportSeen[model] = now
                    local score = distance - (model == preferred and 12 or 0)
                    if not supportDistance or score < supportDistance then
                        support, supportRoot, supportDistance = model, r, score
                    end
                end
            end
        end
        if support then return support, supportRoot, (supportRoot.Position - root.Position).Magnitude end
        local old = body(preferred)
        if old and isSupport(preferred) and now - (supportSeen[preferred] or -math.huge) < 2
            and (old.Position - root.Position).Magnitude < 120 then
            return preferred, old, (old.Position - root.Position).Magnitude
        end
        return best, bestRoot, bestDistance
    end
    ctx.observeKillerSprint = function(model, root, now)
        if not model or not root then return nil end
        local direct = model:GetAttribute("IsSprinting")
        if type(direct) ~= "boolean" then direct = model:GetAttribute("Sprinting") end
        if type(direct) == "boolean" then return direct end
        local multipliers = model:FindFirstChild("SpeedMultipliers")
        local multiplier = multipliers and multipliers:FindFirstChild("Sprinting")
        if multiplier and multiplier:IsA("NumberValue") then return multiplier.Value > 1.15 end
        local actor = Bot.Ability and Bot.Ability:GetActor(model)
        local config = actor and actor.Config
        if not config then return nil end
        local walk = tonumber(config.Speed) or tonumber(config.WalkSpeed)
        local run = tonumber(config.SprintSpeed)
        if not walk or not run or run <= walk then return nil end
        local speed = flat(root.AssemblyLinearVelocity).Magnitude
        local sample = sprintSamples[model]
        if not sample then sample = {}; sprintSamples[model] = sample end
        local running = speed >= walk + (run - walk) * 0.35
        if running then
            sample.walkingAt = nil
            sample.runningAt = sample.runningAt or now
            if now - sample.runningAt >= 0.15 then sample.running = true end
        else
            sample.runningAt = nil
            sample.walkingAt = sample.walkingAt or now
            if now - sample.walkingAt >= 0.5 then sample.running = false end
        end
        return sample.running
    end
    ctx.resetSensing = function()
        table.clear(supportSeen)
        table.clear(sprintSamples)
    end
end

local function chooseFleeGoal(sense)
    local root, killer = sense.root, sense.killerRoot
    if not killer then return nil end
    local away = unit(flat(root.Position - killer.Position), unit(flat(root.CFrame.LookVector)))
    local momentum = unit(flat(root.AssemblyLinearVelocity), away)
    local best, bestScore, bestCorridor, bestGain = nil, -math.huge, false, 0
    for _, radius in ipairs({40, 25, 15}) do
        for _, degrees in ipairs({0, 22, -22, 45, -45, 70, -70, 100, -100}) do
            local theta = math.rad(degrees)
            local dir = Vector3.new(away.X * math.cos(theta) - away.Z * math.sin(theta), 0, away.X * math.sin(theta) + away.Z * math.cos(theta))
            local p = ground(root.Position + dir * radius, sense.character)
            if p then
                local gain = (p - killer.Position).Magnitude - sense.killerDistance
                local corridor = visible(root.Position, p, sense.character)
                local score = gain * 3 + dir:Dot(momentum) * 18 + (corridor and 80 or 0) + radius * 0.08
                if gain < -3 then score -= 60 end
                if score > bestScore then best, bestScore, bestCorridor, bestGain = p, score, corridor, gain end
            end
        end
        if best and bestScore > 15 then break end
    end
    return best, not best or not bestCorridor or bestGain < 4
end
local function chooseRoamGoal(sense)
    local best, bestScore
    local low = tonumber(Settings.RoamMinDistance) or 50
    local high = math.max(low, tonumber(Settings.RoamMaxDistance) or 100)
    local heading = unit(flat(sense.root.AssemblyLinearVelocity), unit(flat(sense.root.CFrame.LookVector)))
    for _ = 1, 16 do
        local theta = math.random() * math.pi * 2
        local radius = math.random(low, high)
        local p = ground(sense.root.Position + Vector3.new(math.cos(theta) * radius, 0, math.sin(theta) * radius), sense.character)
        if p then
            local score = (visible(sense.root.Position, p, sense.character) and 30 or 0) + radius * 0.15
            score += unit(flat(p - sense.root.Position)):Dot(heading) * 40
            if sense.killerRoot then score += math.min((p - sense.killerRoot.Position).Magnitude, 100) * 0.3 end
            for _, old in ipairs(recentRoam) do
                if flat(p - old).Magnitude < 25 then score -= 120 end
            end
            if not bestScore or score > bestScore then best, bestScore = p, score end
        end
    end
    return best
end

local function chooseExitStep(sense)
    local movement = Bot.Movement
    local params = movement and movement._rayParams and movement:_rayParams(sense.character)
    local away = sense.killerRoot and unit(flat(sense.root.Position - sense.killerRoot.Position))
        or unit(flat(sense.root.CFrame.LookVector))
    local momentum = unit(flat(sense.root.AssemblyLinearVelocity), away)
    local best, bestScore
    for _, degrees in ipairs({0, 30, -30, 60, -60, 90, -90, 120, -120, 150, -150, 180}) do
        local angle = math.rad(degrees)
        local direction = Vector3.new(away.X * math.cos(angle) - away.Z * math.sin(angle), 0,
            away.X * math.sin(angle) + away.Z * math.cos(angle))
        for _, radius in ipairs({32, 24, 16, 8}) do
            local point = ground(sense.root.Position + direction * radius, sense.character)
            if point then
                local clear
                if params and movement._clearLine then clear = movement:_clearLine(sense.root.Position, point, params)
                else clear = visible(sense.root.Position, point, sense.character) end
                if clear and params and movement._safeSurface and workspace.Raycast then
                    local height = movement:_standHeight(sense.root, sense.humanoid)
                    clear = movement:_safeSurface(workspace:Raycast(point + Vector3.new(0, 1, 0), Vector3.new(0, -(height + 3), 0), params))
                end
                if clear then

                    local score = radius * 3 + direction:Dot(momentum) * 12 + direction:Dot(away) * 4
                    if not bestScore or score > bestScore then best, bestScore = point, score end
                    break
                end
            end
        end
    end
    return best
end

local function canMeasureProgress(sense)
    if sense.movementLocked or sense.root.Anchored then return false end
    local h = sense.humanoid
    if h.WalkSpeed and h.WalkSpeed <= 0.1 then return false end
    if h.FloorMaterial == Enum.Material.Air then return false end
    if sense.character.GetAttribute and sense.character:GetAttribute("Ragdolling") then return false end
    local m = Bot.Movement
    local d = m and m.GetDiagnostics and m:GetDiagnostics()
    return not (d and d.dropping)
end
local function stalled(sense, escaping)
    local point, at
    if escaping then point, at = fleeProgressPoint, fleeProgressAt
    else point, at = roamProgressPoint, roamProgressAt end
    if not point or not at or not canMeasureProgress(sense) or flat(sense.root.Position - point).Magnitude >= 3 then
        if escaping then fleeProgressPoint, fleeProgressAt = sense.root.Position, sense.now
        else roamProgressPoint, roamProgressAt = sense.root.Position, sense.now end
        return false
    end
    local reaction = (sense.killerDistance or math.huge) <= 24 and (Settings.CornerReactionTime or 0.75) or 1.5
    return sense.now - at >= (escaping and reaction or 4)
end
local function beginDestination(sense, kind)
    local planner = Bot.Planner
    if not planner then return false end
    if pendingKind then
        if sense.now - pendingAt < 8 then return false end
        cancelSearch()
    end
    if planner:IsBusy() then return false end
    local escaping = kind == "escape"
    if sense.now < (escaping and nextBackupSearch or nextRoamSearch) then return false end
    local epoch, episode, character = searchEpoch + 1, escapeEpisode, sense.character
    local origin = sense.root.Position
    searchEpoch, pendingKind, pendingAt = epoch, kind, sense.now
    local options = {
        kind = kind,
        minDistance = escaping and (Settings.BackupMinDistance or 100) or (Settings.RoamMinDistance or 50),
        maxDistance = escaping and (Settings.BackupMaxDistance or 150) or (Settings.RoamMaxDistance or 100),
        avoidGoals = escaping and failedEscapes or recentRoam,
        urgent = escaping,
        allowKillerPass = escaping,
        heading = not escaping and roamGoal and flat(roamGoal - sense.root.Position) or flat(sense.root.AssemblyLinearVelocity),
        isCurrent = function()
            return not Bot.Destroyed and Bot.Enabled and searchEpoch == epoch and LocalPlayer.Character == character
                and (not escaping or (escapeEpisode == episode and fleeingKiller ~= nil))
        end,
    }
    if escaping then nextBackupSearch = sense.now + 0.75 else nextRoamSearch = sense.now + 3 end
    local accepted = planner:Request(sense, options, function(goal, metadata)
        if searchEpoch ~= epoch then return end
        pendingKind, pendingAt = nil, 0
        local currentRoot, currentHumanoid = body(LocalPlayer.Character)
        if Bot.Destroyed or not Bot.Enabled or LocalPlayer.Character ~= character or not currentRoot or not currentHumanoid then return end
        local now = os.clock()
        if escaping then
            if escapeEpisode ~= episode or not fleeingKiller or lastSense.role ~= "Survivor" then return end
            local killerRoot = body(fleeingKiller)
            if goal and killerRoot and (goal - killerRoot.Position).Magnitude < 35 then goal = nil end
            local adoptionFailed = false
            if goal and Bot.Movement and Bot.Movement.FollowRoute and metadata and metadata.route then
                local adopted = Bot.Movement:FollowRoute(goal, metadata, {mode = "flee", sprint = true,
                    emergency = Settings.EmergencySprint and (lastSense.killerDistance or math.huge) < Settings.EmergencyDistance,
                    arrival = 3, target = fleeingKiller})
                if not adopted then goal, adoptionFailed = nil, true end
            end
            if goal then
                fleeGoal, fleeBackupActive = goal, true
                fleeTransitActive, fleeTransitUntil = false, 0
                nextFleeGoal = math.huge
                fleeProgressPoint, fleeProgressAt = currentRoot.Position, now
                notify("Corner exit: following the escape route, including past the killer when needed.")
            else
                nextBackupSearch = now + (adoptionFailed and 0.35 or 0.75)
                notify("Checking another distant exit; continuing through the open corridor.")
            end
        else
            if fleeingKiller or activeHelp then return end
            if goal then
                remember(recentRoam, origin)

                queuedRoam = {goal = goal, metadata = metadata, origin = origin, at = now}
                if roamProvisional or not roamGoal then nextRoamGoal = 0 end
            else
                nextRoamSearch = now + 3
                if not roamGoal then notify("Searching for a reachable roaming destination.") end
            end
        end
    end)
    if not accepted and searchEpoch == epoch then pendingKind, pendingAt = nil, 0 end
    return accepted
end
local function roam(sense)
    local movement = Bot.Movement
    local reached = roamGoal and movement:Reached()
    local blocked = roamGoal and stalled(sense, false)
    if reached then remember(recentRoam, roamGoal) end
    if queuedRoam and (not roamGoal or reached or blocked or roamProvisional) then
        local nextLeg = queuedRoam
        local adopted = true
        if movement.FollowRoute and nextLeg.metadata and nextLeg.metadata.route then
            adopted = movement:FollowRoute(nextLeg.goal, nextLeg.metadata, {mode = "travel",
                sprint = sense.role == "Killer" or (nextLeg.goal - sense.root.Position).Magnitude > Settings.LongSprintDistance, arrival = 4})
        end
        queuedRoam = nil
        if adopted then
            roamProvisional = false
            roamGoal, nextRoamGoal = nextLeg.goal, math.huge
            roamProgressPoint, roamProgressAt = sense.root.Position, sense.now
            reached, blocked = false, false
        else
            nextRoamSearch = 0
        end
    end
    local nearFinish = roamGoal and flat(roamGoal - sense.root.Position).Magnitude < 22
        and visible(sense.root.Position, roamGoal, sense.character)
    if not queuedRoam and (not roamGoal or reached or blocked or nearFinish) then
        if blocked then remember(recentRoam, roamGoal) end
        beginDestination(sense, "roam")

        if not roamGoal or reached or blocked then
            roamGoal = chooseRoamGoal(sense)
            roamProvisional = Bot.Planner ~= nil
            nextRoamGoal = math.huge
            roamProgressPoint, roamProgressAt = sense.root.Position, sense.now
        end
    end
    if roamGoal then
        movement:SetGoal(roamGoal, {mode = "travel", sprint = sense.role == "Killer" or (roamGoal - sense.root.Position).Magnitude > Settings.LongSprintDistance, arrival = 4})
    elseif not pendingKind then
        movement:Stop()
        notify("Waiting for reachable map ground.")
    end
end

local function senseWorld()
    local character = LocalPlayer.Character
    local root, humanoid = body(character)
    if not root then return nil end
    if activeCharacter ~= character then
        if ctx.releaseInteraction then ctx.releaseInteraction() end
        if ctx.resetSensing then ctx.resetSensing() end
        resetNavigation()
        safely(Bot.Movement, "Stop")
        safely(Bot.Generators, "Cancel")
        safely(Bot.Ability, "Reset")
        activeCharacter, activeRole, lastHealth = character, nil, humanoid.Health
        targetModel, generatorModel, roamGoal, fleeGoal, fleeingKiller = nil, nil, nil, nil, nil
        previousKiller, previousDistance, previousSenseAt = nil, nil, nil
        nextGeneratorScan, nextRoamGoal = 0, 0
    end
    local actor = Bot.Ability and Bot.Ability:GetActor()
    local role = actor and actor.ActorType or (character.Parent and character.Parent.Name)
    if role and role:find("Killer") then role = "Killer"
    elseif role and role:find("Survivor") then role = "Survivor"
    else role = "Lobby" end
    if activeRole and activeRole ~= role then
        resetNavigation()
        safely(Bot.Movement, "Stop")
        safely(Bot.Generators, "Cancel")
        safely(Bot.Ability, "Reset")
        targetModel, generatorModel, roamGoal, fleeGoal, fleeingKiller = nil, nil, nil, nil, nil
        previousKiller, previousDistance, previousSenseAt = nil, nil, nil
        nextGeneratorScan, nextRoamGoal = 0, 0
        lastHealth = humanoid.Health
    end
    activeRole = role
    local now = os.clock()
    local killers = modelsIn("Killers")
    local killerModel, killerRoot, killerDistance = nearest(killers, root, fleeingKiller)
    local victim, victimRoot, victimDistance
    if role == "Killer" then victim, victimRoot, victimDistance = ctx.chooseKillerTarget(modelsIn("Survivors"), root, targetModel) end
    local stamina = Bot.Movement and Bot.Movement:GetStamina()
    local s = {
        character = character, root = root, humanoid = humanoid, role = role, actor = actor,
        now = now, stamina = stamina, killers = killers, survivors = modelsIn("Survivors"),
        killerModel = killerModel, killerRoot = killerRoot, killerDistance = killerDistance,
        targetModel = victim, targetRoot = victimRoot, targetDistance = victimDistance,
        damaged = lastHealth and humanoid.Health < lastHealth - 0.1,
        fleeing = fleeingKiller ~= nil,
        movementLocked = Bot.Ability and Bot.Ability:MovementLocked() or false,
    }
    s.killerVisible = killerRoot ~= nil and visible(root.Position, killerRoot.Position, character)
    if role == "Survivor" and s.killerVisible then
        s.killerSprinting = ctx.observeKillerSprint(killerModel, killerRoot, now)
    end
    local dt = previousSenseAt and math.max(now - previousSenseAt, 0.05) or 0.15
    local diagnostics = Bot.Movement and Bot.Movement.GetDiagnostics and Bot.Movement:GetDiagnostics()
    s.selfCornered = not s.movementLocked and diagnostics and diagnostics.blocked
        and not diagnostics.reached and (diagnostics.stalledFor or 0) > 1.2 and killerDistance < 30 or false
    s.approachSpeed = previousKiller == killerModel and previousDistance and (previousDistance - killerDistance) / dt or 0
    previousKiller, previousDistance, previousSenseAt, lastHealth = killerModel, killerDistance, now, humanoid.Health
    return s
end

local emoteOwner
local function runFunnyEmotes(s, blocked)
    local controller = Bot.Emotes
    if not controller then return false end
    local intent = controller:Update(s, blocked)
    if not intent then emoteOwner = nil; return false end
    if emoteOwner ~= intent.owner then
        emoteOwner = intent.owner
        cancelSearch()
        cancelObjectives()
        safely(Bot.Items, "Cancel")
        safely(Bot.Ability, "Reset")
        safely(Bot.Assist, "Reset")
        safely(Bot.Combat, "Reset")
        safely(Bot.Seasonal, "Cancel")
        safely(Bot.Movement, "Stop")
        activeHelp, fleeGoal, fleeingKiller, roamGoal = nil, nil, nil, nil
        fleeBackupActive, fleeTransitActive = false, false
        nextGeneratorScan = 0
    end
    if ctx.releaseInteraction then ctx.releaseInteraction() end
    if ctx.releasePickupFocus then ctx.releasePickupFocus() end
    if Bot.Movement.SetEvasion then Bot.Movement:SetEvasion(nil) end
    Bot.Movement:Update(0.15, s)
    Bot.Movement:SetGoal(intent.goal or s.root.Position, {mode = "emote", sprint = false,
        arrival = intent.arrival or 0.35})
    Bot.State = intent.label or "funny emote"
    notify(controller.Status)
    return true
end

local function think()
    if not Bot.Enabled or Bot.Destroyed or Bot.ServerHop and Bot.ServerHop:IsDisconnected() then
        safely(Bot.Emotes, "Reset")
        return
    end
    local movement = Bot.Movement
    if not movement then Bot.State = "WAITING FOR MOVEMENT"; return end
    local s = senseWorld()
    if not s then
        resetNavigation()
        movement:Stop()
        safely(Bot.Generators, "Cancel")
        safely(Bot.Ability, "Reset")
        if ctx.releaseInteraction then ctx.releaseInteraction() end
        if Bot.Seasonal then Bot.Seasonal:Cancel() end
        activeCharacter, activeRole, lastHealth = nil, nil, nil
        targetModel, generatorModel, roamGoal, fleeGoal, fleeingKiller = nil, nil, nil, nil, nil
        previousKiller, previousDistance, previousSenseAt = nil, nil, nil
        lastSense = {}
        Bot.State = "WAITING FOR ROUND"
        return
    end
    lastSense = s
    if Bot.HookPrompts then
        Bot.HookPrompts:Tick()
        if Bot.HookPrompts:IsBusy() then
            s.movementLocked = true
            movement:Update(0.15, s)
            Bot.State = s.role == "Killer" and "REELING HOOK" or "ESCAPING HOOK"
            notify(Bot.HookPrompts.Status)
            return
        end
    end
    if not (Settings.LobbyIdle == true and s.role == "Lobby") then
        if Bot.Progression and Bot.Progression.Observe then Bot.Progression:Observe(s) end
    end
    if Bot.Seasonal then Bot.Seasonal:Tick(s) end
    if Bot.Ability and Bot.Ability.PrepareEventSense then Bot.Ability:PrepareEventSense(s) end
    if s.role == "Lobby" then
        cancelSearch()
        cancelObjectives()
        safely(Bot.Items, "Cancel")
        safely(Bot.Ability, "Reset")
        if Bot.Imba and type(Bot.Imba.OnThink) == "function" then pcall(Bot.Imba.OnThink, Bot.Imba, Bot, s) end
        if Settings.LobbyIdle == true then
            s.allowQuestMovement = false
            movement:Stop()
            Bot.State = "LOBBY IDLE"
            movement:Update(0.15, s)
            return
        end
        s.allowQuestMovement = not (Bot.Seasonal and Bot.Seasonal.IsBusy and Bot.Seasonal:IsBusy())
        local intention = Bot.Progression and Bot.Progression:Update(s)
        local emoteBlocked = intention ~= nil or Bot.Seasonal and Bot.Seasonal.IsBusy and Bot.Seasonal:IsBusy()
        if runFunnyEmotes(s, emoteBlocked) then return end
        if intention and intention.goal then
            Bot.State = intention.label or "JANE QUEST"
            movement:SetGoal(intention.goal, {mode = "quest", sprint = intention.sprint == true,
                arrival = intention.arrival or 3, target = intention.targetModel})
        else
            movement:Stop()
            Bot.State = "WAITING FOR ROUND"
        end
        movement:Update(0.15, s)
        return
    end
    if Bot.Ability and Bot.Ability:_VeerContinueRide(s, s.actor) then
        cancelSearch()
        cancelObjectives()
        if movement.SetEvasion then movement:SetEvasion(nil) end
        s.movementLocked = true
        movement:Update(0.15, s)
        if Bot.Ability.nativeSteerGoal then
            movement:SetGoal(Bot.Ability.nativeSteerGoal, {mode = "skate", sprint = true, arrival = 0.5})
        end
        Bot.State = Bot.Ability.veerLabel or "skating / using remaining stamina"
        return
    end
    if Bot.Imba and type(Bot.Imba.OnThink) == "function" then pcall(Bot.Imba.OnThink, Bot.Imba, Bot, s) end
    local worldPolicy = Bot.World and Bot.World:Update(s, Bot.Ability) or {}
    s.hazards, s.noSprint, s.quietAbilities = worldPolicy.hazards or {}, worldPolicy.noSprint, worldPolicy.quietAbilities
    local worldIntent = worldPolicy.intent
    local evasion = Bot.Combat and Bot.Combat:Update(s, Bot.Ability)
    s.evading = evasion ~= nil
    local finishingItem = Settings.Items ~= false and Bot.Items and Bot.Items.IsBusy and Bot.Items:IsBusy()
        and not s.incomingAttack and not s.underAttack and not s.damaged and s.killerDistance > 24
        and not (worldIntent and worldIntent.kind == "hazardEscape")
    local healing = not finishingItem and worldIntent and worldIntent.kind == "heal"
        and not s.incomingAttack and not s.underAttack and not s.damaged and s.killerDistance > 24
    local worldEscape = worldIntent and worldIntent.kind == "hazardEscape"
    s.emoteHazard = worldEscape == true
    local emoteBlocked = finishingItem or healing or worldEscape or activeHelp ~= nil
        or Bot.Ability and Bot.Ability.eventTask ~= nil
        or Bot.Generators and Bot.Generators.IsBusy and Bot.Generators:IsBusy()
        or Bot.Seasonal and Bot.Seasonal.IsBusy and Bot.Seasonal:IsBusy()
        or Bot.Ability and Bot.Ability.sequence ~= nil
    if runFunnyEmotes(s, emoteBlocked) then return end
    local tactical = not finishingItem and not healing and not worldEscape and not s.quietAbilities
        and Settings.Abilities and Settings.CharacterCombos ~= false and Bot.Ability
        and Bot.Ability.GetTacticalIntent and Bot.Ability:GetTacticalIntent(s)
    local itemUsing, collectionActive = false, false
    if tactical and tactical.priority and tactical.priority >= 100 and tactical.kind == "hold" then
        evasion, s.evading = nil, false
    end
    if s.role == "Survivor" then
        local attack, attackName = false, nil
        if Bot.Ability and s.killerRoot then attack, attackName = Bot.Ability:Threat(s.killerModel) end
        attack = attack or s.incomingAttack
        attackName = attackName or (s.combatThreat and s.combatThreat.name)
        local pursuing = false
        if s.killerRoot and s.killerDistance < 34 then
            local toward = unit(flat(s.root.Position - s.killerRoot.Position))
            local facing = flat(s.killerRoot.CFrame.LookVector):Dot(toward) > 0.4
            local velocity = flat(s.killerRoot.AssemblyLinearVelocity):Dot(toward)
            pursuing = facing and velocity > 3 and (s.approachSpeed > 0.5 or s.killerDistance < 17)
                and visible(s.root.Position, s.killerRoot.Position, s.character)
        end
        local contact = s.killerRoot and (s.killerDistance <= 5
            or (s.killerDistance <= (Settings.ContactDistance or 18) and visible(s.root.Position, s.killerRoot.Position, s.character)))
        local proximity = not Settings.RequireThreat and s.killerDistance < Settings.DetectionDistance
        local threatened = Settings.AvoidKiller and s.killerRoot and (attack or pursuing or s.damaged or proximity or contact)
        s.incomingAttack, s.underAttack = attack, pursuing or s.underAttack
        local wasHelping = activeHelp ~= nil
        local help = not finishingItem and not healing and not worldEscape and not s.quietAbilities
            and not tactical and Bot.Assist and Bot.Assist:Update(s, Bot.Ability)
        if help then
            if not wasHelping then
                cancelSearch()
                escapeEpisode += 1
                cancelObjectives()
                fleeGoal, fleeingKiller, roamGoal = nil, nil, nil
                fleeBackupActive, fleeTransitActive = false, false
                fleeProgressPoint, fleeProgressAt = nil, nil
            end
            s.assisting, s.assistIntent = true, not help.passive and help.intent or nil
            threatened = false
        elseif wasHelping then

            threatened = threatened or (Settings.AvoidKiller and s.killerRoot and s.killerDistance < Settings.DetectionDistance)
            nextGeneratorScan = 0
        end
        activeHelp = help
        local comboApproach = tactical and not evasion and not s.damaged and not attack
            and not pursuing and (tactical.kind == "approach" or tactical.kind == "placement")
        if comboApproach then threatened = false end
        if threatened then
            lastThreat = s.now
            if not fleeingKiller then
                cancelSearch()
                escapeEpisode += 1
                fleeingKiller = s.killerModel
                fleeStart = s.now
                fleeExit = math.max(Settings.SafeDistance, s.killerDistance * Settings.FleeMultiplier)
                fleeGoal, nextFleeGoal = nil, 0
                fleeBackupActive, failedEscapes = false, {}
                fleeTransitActive, fleeTransitUntil, nextTransitProbe = false, 0, 0
                fleeProgressPoint, fleeProgressAt = s.root.Position, s.now
                nextBackupSearch = 0
                cancelObjectives()
                notify(attack and ("Evading " .. tostring(attackName or "ability")) or contact and "Killer contact detected. Escaping." or "Killer pursuit detected. Escaping.")
            end
        end
        if fleeingKiller and (not s.killerRoot or not Settings.AvoidKiller
            or (s.killerDistance >= fleeExit and s.now - fleeStart >= Settings.MinFleeTime and s.now - lastThreat > 2)) then
            fleeingKiller, fleeGoal, roamGoal = nil, nil, nil
            cancelSearch()
            escapeEpisode += 1
            fleeBackupActive = false
            fleeTransitActive, fleeTransitUntil = false, 0
            fleeProgressPoint, fleeProgressAt = nil, nil
            nextGeneratorScan = 0
        end
        if comboApproach and fleeingKiller then
            cancelSearch()
            escapeEpisode += 1
            fleeingKiller, fleeGoal = nil, nil
            fleeBackupActive, fleeTransitActive = false, false
        end
        s.fleeing = fleeingKiller ~= nil
        local collectionIntent
        local generatorBusy = Bot.Generators and Bot.Generators.IsBusy and Bot.Generators:IsBusy()
        if not help and not s.fleeing and not evasion and not tactical and not worldEscape and not healing
            and not finishingItem and not generatorBusy and not s.movementLocked and not s.incomingAttack and not s.damaged then
            s.allowQuestMovement = true
            collectionIntent = Bot.Progression and Bot.Progression:Update(s)
            if Bot.Seasonal then
                if collectionIntent then Bot.Seasonal:Cancel()
                else collectionIntent = Bot.Seasonal:Update(s) end
            end
        else
            if ctx.releaseInteraction then ctx.releaseInteraction() end
            if Bot.Seasonal then Bot.Seasonal:Cancel() end
        end
        if help then
            safely(Bot.Items, "Cancel")
            Bot.State = help.passive and "COVERING TEAMMATE" or help.kind == "support" and "HELPING TEAMMATE" or "COUNTERATTACKING"
            movement:SetGoal(help.goal, {mode = "assist", sprint = (help.goal - s.root.Position).Magnitude > 12,
                arrival = help.arrival or 1, target = help.intent.kind == "counterattack" and help.intent.killerModel or help.intent.allyModel})
        elseif s.fleeing and not (tactical and tactical.graffitiRoute and not evasion) then
            safely(Bot.Items, "Cancel")
            Bot.State = "ESCAPING"
            local unsafeBackup = fleeBackupActive and fleeGoal and s.killerRoot
                and (fleeGoal - s.killerRoot.Position).Magnitude < 35
            if unsafeBackup then
                remember(failedEscapes, fleeGoal)
                if pendingKind == "escape" then cancelSearch() end
                fleeBackupActive, fleeGoal, nextFleeGoal, nextBackupSearch = false, nil, 0, 0
                fleeTransitActive = false
            end
            local blocked = stalled(s, true)
            local reached = fleeGoal and movement:Reached()
            if fleeTransitActive and (reached or s.now >= fleeTransitUntil) then
                fleeTransitActive, nextFleeGoal = false, 0
            end
            if fleeBackupActive and reached then
                remember(failedEscapes, fleeGoal)
                fleeBackupActive, fleeGoal, nextFleeGoal = false, nil, 0
                fleeProgressPoint, fleeProgressAt = s.root.Position, s.now
            end
            local pinched = false
            if not fleeBackupActive and not fleeTransitActive and (s.now >= nextFleeGoal or not fleeGoal or reached) then
                local localGoal
                localGoal, pinched = chooseFleeGoal(s)
                fleeGoal = localGoal or fleeGoal
                nextFleeGoal = s.now + 1.5
            end
            local rescuing = blocked or pinched or not fleeGoal or unsafeBackup
            if rescuing then
                if blocked and fleeBackupActive then remember(failedEscapes, fleeGoal) end
                if s.now >= nextTransitProbe and canMeasureProgress(s) then
                    local exitStep = chooseExitStep(s)
                    nextTransitProbe = s.now + 0.6
                    if exitStep then
                        fleeGoal, fleeBackupActive, fleeTransitActive = exitStep, false, true
                        fleeTransitUntil = s.now + math.max(2, (exitStep - s.root.Position).Magnitude / math.max(s.humanoid.WalkSpeed or 12, 6) + 1)
                        nextFleeGoal = fleeTransitUntil
                    end
                end
                beginDestination(s, "escape")
            end
            if fleeGoal then
                movement:SetGoal(fleeGoal, {mode = "flee", sprint = true, emergency = Settings.EmergencySprint and (attack or s.damaged or s.killerDistance < Settings.EmergencyDistance), arrival = fleeTransitActive and 0.8 or 3, target = s.killerModel})
            else

                if Settings.Jump ~= false and movement._jump and canMeasureProgress(s) then movement:_jump(s.humanoid, s.now) end
                notify("Finding the open exit; passing the killer is allowed.")
            end
        elseif evasion then
            cancelObjectives()
            safely(Bot.Items, "Cancel")
            Bot.State = "DODGING"
        elseif tactical then
            cancelObjectives()
            safely(Bot.Items, "Cancel")
            if pendingKind then cancelSearch() end
            Bot.State = tactical.label or "CHARACTER COMBO"
        elseif worldEscape or healing then
            cancelObjectives()
            safely(Bot.Items, "Cancel")
            if pendingKind then cancelSearch() end
            Bot.State = worldIntent.label or (worldEscape and "AVOIDING MINION" or "FINDING HEALING")
            if healing and worldIntent.source == "pizza" and ctx.focusPickup then ctx.focusPickup(worldIntent.targetRoot) end
            movement:SetGoal(worldIntent.holdMovement and s.root.Position or worldIntent.goal, {mode = worldEscape and "flee" or "heal",
                sprint = worldIntent.sprint == true and not worldIntent.holdMovement,
                arrival = worldIntent.arrival or 1.5, target = worldIntent.targetModel})
        elseif collectionIntent and collectionIntent.goal then
            cancelObjectives()
            safely(Bot.Items, "Cancel")
            if pendingKind then cancelSearch() end
            collectionActive = true
            Bot.State = collectionIntent.label or "COLLECTING"
            movement:SetGoal(collectionIntent.goal, {mode = "quest", sprint = collectionIntent.sprint == true,
                arrival = collectionIntent.arrival or 2, target = collectionIntent.targetModel})
        else
            local generators = Bot.Generators
            if Settings.Items == false then safely(Bot.Items, "Cancel") end
            local itemIntent
            if Settings.Items ~= false and Bot.Items and not evasion
                and not (generators and generators.IsBusy and generators:IsBusy()) then
                itemIntent = Bot.Items:GetIntent(s, {needGear = Settings.Objectives and generators
                    and generators.NeedsGear and generators:NeedsGear(), wantSpeed = true})
            end
            if itemIntent then
                cancelObjectives()
                if pendingKind then cancelSearch() end
                local busy, status, finished = Bot.Items:Update(s, itemIntent)
                itemUsing = busy or itemIntent.kind == "use"
                Bot.State = itemIntent.kind == "pickup" and "COLLECTING " .. string.upper(itemIntent.itemKind) or "USING " .. string.upper(itemIntent.itemKind)
                notify(status or itemIntent.status)
                if finished then
                    itemUsing = false
                    Bot.State = "ROAMING"
                    roam(s)
                elseif busy and itemIntent.holdMovement then
                    if itemIntent.kind == "pickup" then
                        movement:SetGoal(s.root.Position, {mode = "pickup", sprint = false, arrival = 1})
                    else movement:Stop() end
                elseif itemIntent.kind == "pickup" and itemIntent.goal then
                    movement:SetGoal(itemIntent.goal, {mode = "travel", sprint = true, arrival = 2})
                else
                    roam(s)
                end
            else
            if not Settings.Objectives or not generators or not generators.Available then
                cancelObjectives()
            elseif generatorModel and (not generatorModel.Parent
                or (generators.IsAvailable and not generators:IsAvailable(generatorModel))) then
                cancelObjectives()
                nextGeneratorScan = 0
            end
            if Settings.Objectives and generators and generators.Available then
                if s.now >= nextGeneratorScan then
                    local candidate = Bot.Generators:Find(s.root, s.killers)
                    if candidate ~= generatorModel and not generators:IsBusy() then
                        cancelObjectives()
                        generatorModel = candidate
                    end
                    nextGeneratorScan = s.now + 4
                end
            end
            local busy = false
            local goal = generatorModel and Bot.Generators and Bot.Generators:GetGoal(generatorModel)
            if goal then
                if pendingKind == "roam" then cancelSearch() end
                local status
                busy, status = Bot.Generators:Update(s, generatorModel)
                if busy then
                    movement:Stop()
                    Bot.State = "REPAIRING"
                    notify(status)
                else

                    goal = status ~= "Generator complete" and generators:GetGoal(generatorModel) or nil
                    if goal then
                        Bot.State = "TO GENERATOR"
                        movement:SetGoal(goal, {mode = "travel", sprint = (goal - s.root.Position).Magnitude > Settings.LongSprintDistance, arrival = 1.25})
                    end
                end
            end
            if not busy and not goal then
                if generatorModel then
                    cancelObjectives()
                    nextGeneratorScan = 0
                end
                Bot.State = "ROAMING"
                roam(s)
            end
            end
        end
    else
        safely(Bot.Items, "Cancel")
        if pendingKind == "escape" then cancelSearch() end
        cancelObjectives()
        local seasonalIntent
        if not evasion and not s.movementLocked and not tactical and not (worldIntent and worldIntent.kind == "destroy") and Bot.Seasonal then
            seasonalIntent = Bot.Seasonal:Update(s)
        elseif Bot.Seasonal then
            Bot.Seasonal:Cancel()
        end
        if worldIntent and worldIntent.kind == "destroy" and not evasion and not s.movementLocked then
            if pendingKind then cancelSearch() end
            tactical = nil
            s.structureTarget = worldIntent
            Bot.State = worldIntent.label or "CLEARING CONSTRUCT"
            movement:SetGoal(worldIntent.goal, {mode = "structure", sprint = false,
                arrival = worldIntent.arrival or 3.5, target = worldIntent.targetModel})
        elseif seasonalIntent and seasonalIntent.goal then
            if pendingKind then cancelSearch() end
            tactical = nil
            Bot.State = seasonalIntent.label or "COLLECTING"
            if seasonalIntent.kind == "pumpkin" then
                s.structureTarget = seasonalIntent
            else
                collectionActive = true
            end
            movement:SetGoal(seasonalIntent.goal, {mode = seasonalIntent.kind == "pumpkin" and "structure" or "quest",
                sprint = seasonalIntent.sprint == true, arrival = seasonalIntent.arrival or 3,
                target = seasonalIntent.targetModel})
        elseif s.targetRoot then
            if targetModel ~= s.targetModel then targetChangedAt = s.now end
            targetModel = s.targetModel
            Bot.State = "PURSUING"
            if pendingKind == "roam" then cancelSearch() end
            
            local lead = math.clamp(s.targetDistance / 160, 0.05, 0.4)
            local predicted = s.targetRoot.Position + flat(s.targetRoot.AssemblyLinearVelocity) * lead
            if not visible(s.targetRoot.Position, predicted, s.character) then predicted = s.targetRoot.Position end
            movement:SetGoal(predicted, {mode = "chase", sprint = true, arrival = 2.7, target = s.targetModel})
        else
            targetModel = nil
            Bot.State = "SEARCHING"
            roam(s)
        end
    end

    if (s.fleeing or evasion or tactical or worldEscape or s.incomingAttack or s.damaged) and ctx.releasePickupFocus then ctx.releasePickupFocus() end
    if tactical and not evasion and not itemUsing and (not s.fleeing or tactical.priority and tactical.priority >= 90) then
        if tactical.hold or tactical.kind == "hold" then
            movement:SetGoal(s.root.Position, {mode = "combo", sprint = false, arrival = 1})
        elseif tactical.goal then
            movement:SetGoal(tactical.goal, {mode = tactical.graffitiRoute and "flee" or "combo", sprint = tactical.sprint == true, arrival = tactical.arrival or 2})
        end
        if tactical.faceTarget and ctx.face then ctx.face(tactical.faceTarget, 0.4) end
        if tactical.cameraTarget and ctx.cameraAim then ctx.cameraAim(tactical.cameraTarget, 0.4) end
        if tactical.jump and movement._jump then movement:_jump(s.humanoid, s.now) end
        Bot.State = tactical.label or "CHARACTER COMBO"
    end
    if evasion then
        safely(Bot.Items, "Cancel")
        cancelObjectives()
        if movement.SetEvasion then movement:SetEvasion(evasion) end
        Bot.State = evasion.kind == "block" and "WAITING OUT BLOCK" or "DODGING"
    elseif movement.SetEvasion then movement:SetEvasion(nil) end
    if Settings.Abilities and Bot.Ability then
        if Bot.State == "REPAIRING" or itemUsing or collectionActive or s.quietAbilities or healing then

            if Bot.Ability.Maintain then Bot.Ability:Maintain(s) end
        else
            local action = Bot.Ability:Update(s)
            if action then lastAbility = tostring(action) end
        end
    end
    s.movementLocked = Bot.Ability and Bot.Ability:MovementLocked() or false
    movement:Update(0.15, s)
end

local uiElapsed, resizeElapsed = 0, 0
connect(RunService.Heartbeat, function(dt)
    safely(Bot.Preferences, "Tick")
    safely(Bot.ServerHop, "Tick")
    safely(Bot.HookPrompts, "Tick")
    safely(Bot.Emotes, "Tick")
    safely(Bot.KillerDoors, "Update")
    uiElapsed += dt
    resizeElapsed += dt
    if resizeElapsed > 1 then resizeElapsed = 0; fit() end
    if uiElapsed < 0.25 then return end
    uiElapsed = 0
    if Bot.UI then Bot.UI:UpdateEnabled(Bot.Enabled); Bot.UI:RefreshStats() end
    statusLabel.Text = "STATE  /  " .. Bot.State
    local actor = lastSense.actor
    actorLabel.Text = "CHARACTER  /  " .. tostring(actor and (actor.ActorName .. "  ·  " .. actor.ActorType) or lastSense.role or "WAITING")
    targetLabel.Text = "TARGET  /  " .. tostring(activeHelp and activeHelp.label or fleeingKiller and ((fleeBackupActive and "BACKUP ESCAPE  /  " or "ESCAPE ") .. fleeingKiller.Name) or targetModel and targetModel.Name or generatorModel and generatorModel.Name or "ROAM")
    local d = Bot.Movement and Bot.Movement:GetDiagnostics() or {}
    staminaLabel.Text = "STAMINA  /  " .. (d.stamina and string.format("%.0f", d.stamina) or "—") .. (d.recovering and "  ·  RECOVERING" or d.sprinting and "  ·  SPRINT" or "") .. (d.reserve and ("  ·  MIN " .. tostring(d.reserve)) or "")
    fill.Size = UDim2.fromScale(d.stamina and math.clamp(d.stamina / math.max(d.maxStamina or 100, 1), 0, 1) or 0, 1)
    noticeLabel.Text = Bot.LastNotice
    if Bot.UI and Bot.UI.QuestLabel then
        Bot.UI.QuestLabel.Text = tostring(Bot.Seasonal and Bot.Seasonal:GetQuestStatus() or "loading halloween quest data"):lower()
    end
    local generatorStatus = Bot.Generators and (Bot.Generators.Available and "ready" or Bot.Generators.Status) or componentStatus.Generators
    diagnosticsLabel.Text = "Movement: " .. tostring(d.status or componentStatus.Movement) .. "  /  " .. tostring(d.path or "idle")
        .. "\nSprint: " .. tostring(d.sprintMode or "waiting for input")
        .. "\nGenerators: " .. tostring(generatorStatus)
        .. "\nAbilities: " .. tostring(Bot.Ability and Bot.Ability.actors and Bot.Ability.network and "ready" or componentStatus.Ability)
        .. "\nHook: " .. tostring(Bot.HookPrompts and Bot.HookPrompts.Status or "loading")
        .. "\nLast ability: " .. lastAbility
        .. "\nRoute: " .. tostring(d.routeIndex or 0) .. " / " .. tostring(d.routeCount or 0)
        .. "\nEvent: " .. tostring(Bot.Seasonal and Bot.Seasonal:GetStatus() or "loading")
    for _, text in ipairs({statusLabel, actorLabel, targetLabel, staminaLabel, noticeLabel, diagnosticsLabel}) do
        text.Text = tostring(text.Text):lower()
    end
end)
connect(screen.Destroying, function()
    if Bot.Destroyed then return end
    local hop = Bot.ServerHop
    if hop and type(hop.KeepAliveAfterDisconnect) == "function" then
        local ok, keep = pcall(hop.KeepAliveAfterDisconnect, hop)
        if ok and keep then return end
    end
    Bot:Destroy()
end)
Bot:LoadIntegrations()
Bot.KillerDoors = createKillerDoors(ctx)
Bot.ServerHop = createServerHop(ctx)
do
    local credit = {Destroyed = false, Tasks = {}, Tweens = {}}
    Bot.Credit = credit
    local accent = (type(Bot.Brand) == "table" and Bot.Brand.Accent) or Color3.fromRGB(120, 90, 255)
    local title = type(Bot.Brand) == "table" and Bot.Brand.Name or "Made By CakeMix"
    local subtitle = type(Bot.Brand) == "table" and Bot.Brand.Subtitle or "by ItsWentik"
    local icon = "rbxassetid://18998622336"
    local tweenService = game:GetService("TweenService")
    local function path(object, ...)
        for _, name in ipairs({...}) do
            object = object and object:FindFirstChild(name)
            if not object then return nil end
        end
        return object
    end
    function credit:Destroy()
        if self.Destroyed then return end
        self.Destroyed = true
        for thread in pairs(self.Tasks) do
            if thread ~= coroutine.running() then pcall(task.cancel, thread) end
        end
        table.clear(self.Tasks)
        for _, tween in ipairs(self.Tweens) do pcall(tween.Cancel, tween) end
        for _, object in pairs({self.Frame, self.Sound, self.SoundTemplate, self.Gui}) do
            if object then pcall(object.Destroy, object) end
        end
        self.Frame, self.Sound, self.SoundTemplate, self.Gui = nil, nil, nil, nil
    end
    local function later(delay, callback)
        local thread
        thread = task.delay(delay, function()
            credit.Tasks[thread] = nil
            if not credit.Destroyed and not Bot.Destroyed then callback() end
        end)
        credit.Tasks[thread] = true
    end
    local function paint(frame)
        local main = frame:FindFirstChild("Main")
        local primary = path(main, "Titles", "Primary")
        local secondary = path(main, "Titles", "Secondary")
        if primary then primary.Text, primary.TextColor3, primary.Visible = title, accent, true end
        if secondary then secondary.Text, secondary.TextColor3, secondary.Visible = subtitle, accent, true end
        for _, name in ipairs({"Background", "IconBackground"}) do
            local image = main and main:FindFirstChild(name)
            if image and image:IsA("ImageLabel") then image.ImageColor3 = accent end
        end
        local image = main and main:FindFirstChild("Icon")
        if image and image:IsA("ImageLabel") then
            image.Image = icon
            image.ImageColor3 = Color3.new(1, 1, 1)
            image.Visible = true
        end
    end
    local worker
    worker = task.defer(function()
        local ok = pcall(function()
            local playerGui, source, template
            local deadline = os.clock() + 8
            repeat
                if Bot.Destroyed or credit.Destroyed then return end
                playerGui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
                source = path(ReplicatedStorage, "Modules", "Utilities", "Notifications")
                template = path(source, "NotificationTemplates", "Achievement")
                if playerGui and template then break end
                task.wait(0.2)
            until os.clock() >= deadline
            if not playerGui or not template or Bot.Destroyed or credit.Destroyed then return end
            local storage = path(playerGui, "NotificationUI", "NotificationStorage")
            local sounds = path(ReplicatedStorage, "Assets", "Sounds")
            local soundTemplate = sounds and sounds:FindFirstChild("notification", true)
            if soundTemplate and soundTemplate:IsA("Sound") then
                credit.SoundTemplate = soundTemplate:Clone()
                credit.SoundTemplate.Name = "MacroCreditSound_" .. tostring(os.clock()):gsub("%W", "")
            end
            local frame, native, nativeSuccess = nil, false, false
            if storage and source and source:IsA("ModuleScript") then
                local loaded, notifications = pcall(require, source)
                if loaded and type(notifications) == "table" and type(notifications.CreateNotification) == "function" then
                    if Bot.Destroyed or credit.Destroyed then return end
                    local before = {}
                    for _, object in ipairs(storage:GetChildren()) do before[object] = true end
                    local made, result = pcall(notifications.CreateNotification, notifications, {
                        NotificationType = "Achievement",
                        Title = title,
                        Subtitle = subtitle,
                        SFX = credit.SoundTemplate or "notification",
                    })
                    if made and typeof(result) == "Instance" and result:IsA("GuiObject") then frame, native, nativeSuccess = result, true, true end
                    if not frame then
                        for _, object in ipairs(storage:GetChildren()) do
                            local primary = path(object, "Main", "Titles", "Primary")
                            if not before[object] and primary and primary:IsA("TextLabel") and primary.Text == title then
                                frame, native = object, true
                                break
                            end
                        end
                    end
                    local liveSounds = workspace:FindFirstChild("Sounds")
                    if credit.SoundTemplate and liveSounds then credit.Sound = liveSounds:FindFirstChild(credit.SoundTemplate.Name) end
                end
            end
            if not frame then
                if not storage then
                    local storageTemplate = source and source:FindFirstChild("NotificationStorage")
                    if not storageTemplate then return end
                    local gui = Instance.new("ScreenGui")
                    credit.Gui = gui
                    gui.Name = "MacroCreditUI"
                    gui.ResetOnSpawn = false
                    gui.IgnoreGuiInset = false
                    gui.DisplayOrder = 500
                    gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
                    gui.Parent = playerGui
                    storage = storageTemplate:Clone()
                    storage.Parent = gui
                end
                frame = template:Clone()
                frame.Name = "MacroCredit"
                local order = 0
                for _, object in ipairs(storage:GetChildren()) do
                    if object:IsA("GuiObject") then order = math.max(order, object.LayoutOrder) end
                end
                frame.LayoutOrder, frame.ZIndex = order + 1, order + 1
                frame.Size = UDim2.fromScale(1, 0)
                paint(frame)
                frame.Parent = storage
            end
            credit.Frame = frame
            if Bot.Destroyed or credit.Destroyed then frame:Destroy(); return end
            paint(frame)
            if not native then
                local enter = tweenService:Create(frame, TweenInfo.new(1), {Size = UDim2.new(1, 0, 0.25, -10)})
                credit.Tweens[#credit.Tweens + 1] = enter
                enter:Play()
                later(5, function()
                    if not frame.Parent then return end
                    local leave = tweenService:Create(frame, TweenInfo.new(1, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {Size = UDim2.fromScale(1, 0)})
                    credit.Tweens[#credit.Tweens + 1] = leave
                    leave:Play()
                end)
            end
            if credit.SoundTemplate then
                if not credit.Sound and not nativeSuccess then
                    credit.Sound = credit.SoundTemplate
                    credit.SoundTemplate = nil
                    credit.Sound.PlaybackSpeed = Random.new():NextNumber(0.975, 1.025)
                    credit.Sound.Parent = frame
                    credit.Sound:Play()
                else
                    credit.SoundTemplate:Destroy()
                    credit.SoundTemplate = nil
                end
            end
            later(11, function() credit:Destroy() end)
        end)
        credit.Tasks[worker] = nil
        if not ok or not credit.Frame then credit:Destroy() end
    end)
    credit.Tasks[worker] = true
end

task.spawn(function()
    while not Bot.Destroyed do
        local ok, err = pcall(think)
        if not ok then
            Bot:SetEnabled(false)
            notify("Autopilot paused: " .. tostring(err))
            warn("[Forsaken Autopilot] " .. tostring(err))
        end
        task.wait(0.15)
    end
end)

---------------------------------------------------------------------
-- Forsakened AI Bots: IMBA addon layer
---------------------------------------------------------------------
do
    local function slog(level, msg)
        if type(Bot.Log) == "function" then pcall(Bot.Log, "Imba", level, msg, 2) end
    end
    local function clamp(v,a,b) v=tonumber(v); if not v then return a end; if v<a then return a end; if v>b then return b end; return v end
    local function now() return os.clock() end
    local function rootOf(ch) return ch and (ch:FindFirstChild("HumanoidRootPart") or ch:FindFirstChild("Torso") or ch:FindFirstChild("UpperTorso")) end
    local function humOf(ch) return ch and ch:FindFirstChildOfClass("Humanoid") end
    local function hpRatio(h) if not h or h.MaxHealth<=0 then return 1 end return clamp(h.Health/h.MaxHealth,0,1) end

    local Imba = {__loaded=true, State={lastDash="", lastEmote=0, started=false, thinks="idle", lastEmoteName=nil, mode="normal"}}
    Bot.Imba = Imba

    function Imba:Ctx(sense)
        sense = sense or lastSense or {}
        local ch = sense.character or (LocalPlayer and LocalPlayer.Character)
        local hum = sense.humanoid or humOf(ch)
        local role = sense.role or activeRole or "Lobby"
        local danger = sense.underAttack==true or sense.incomingAttack==true or sense.damaged==true or (tonumber(sense.killerDistance) or math.huge) < (tonumber(Settings.DetectionDistance) or 62)
        return {
            sense=sense, character=ch, humanoid=hum, root=sense.root or rootOf(ch),
            role=role, inLobby=(role=="Lobby"), danger=danger,
            hp=hpRatio(hum), stamina=tonumber(sense.stamina), maxStamina=tonumber(sense.maxStamina),
            safeMoment = (not danger) and role~="Lobby",
        }
    end

    -- Resource / no-waste
    function Imba:ShouldUseHeal(ctx)
        ctx = ctx or self:Ctx()
        local hp = ctx.hp or 1
        local minHp = clamp(Settings.MinHealHP or 0.45, 0, 1)
        if Settings.NoWaste ~= false and hp > minHp then return false, "hp_above_threshold" end
        if ctx.danger and hp > (minHp*0.65) and (Settings.ResourceCare or 0.85) > 0.6 then return false, "danger_not_critical" end
        return true, "ok"
    end
    function Imba:ShouldUseItem(itemName, ctx)
        ctx = ctx or self:Ctx()
        local name = string.lower(tostring(itemName or ""))
        if name:find("medkit") or name:find("heal") or name:find("bandage") then return self:ShouldUseHeal(ctx) end
        if name:find("bloxy") or name:find("cola") or name:find("speed") then
            if Settings.NoWaste ~= false and not ctx.danger and not ctx.sense.fleeing then return false, "no_need" end
        end
        local reserve = math.floor(clamp(Settings.ItemReserve or 1, 0, 10))
        local count = tonumber(ctx.sense and ctx.sense.itemCount)
        if count and reserve>0 and count<=reserve and not ctx.danger then return false, "reserve" end
        return true, "ok"
    end
    function Imba:CanSpendAbility(meta, ctx)
        ctx = ctx or self:Ctx(); meta = meta or {}
        if Settings.KontraEnabled == false then return true, "kontra_off" end
        if Settings.NoWaste == false then return true, "nowaste_off" end
        if meta.needsTarget and not (ctx.sense and (ctx.sense.killerRoot or ctx.sense.targetModel)) then return false, "no_target" end
        if meta.saveForEscape and not ctx.danger and (Settings.ResourceCare or 0.85) >= 0.5 then return false, "save_for_escape" end
        return true, "ok"
    end

    -- Kontra engine (short rules by actor names from abilitiesToKontra folders)
    local function R(counter, priority, meta) return {counter=counter, priority=priority or 50, meta=meta or {}} end
    Imba.KontraMap = {
        Killers = {
            ["1x1x1x1"] = {_generic=R("juke+break_los",60), Slash=R("lateral_dodge",90,{needsTarget=true}), MassInfection=R("sidestep_projectile",85,{needsTarget=true}), Entanglement=R("break_line",85,{needsTarget=true}), UnstableEye=R("avoid_cone",70), RejuvenateTheRotten=R("pressure_objective",55)},
            Azure = {_generic=R("keep_distance+reroute",55), Flowers=R("ignore_flowers",40), Slash=R("sidestep",80,{needsTarget=true}), Grab=R("juke_grab",90,{needsTarget=true}), Sow=R("avoid_trap_zone",70), Blossom=R("leave_radius",75), Unravel=R("disengage",70), Golem=R("punish_windup",75)},
            C00lkidd = {_generic=R("anti_rush_strafe",60), WalkspeedOverride=R("late_juke",90,{needsTarget=true,saveForEscape=true}), CorruptNature=R("sidestep_projectile",80,{needsTarget=true}), PizzaDelivery=R("kite_minions",65), Punch=R("space_out",70,{needsTarget=true})},
            Guest666 = {_generic=R("track_sound+space",60), Slash=R("lateral_dodge",85,{needsTarget=true}), DemonicPursuit=R("save_sprint+juke",90,{needsTarget=true,saveForEscape=true}), InfernalCry=R("break_line",75), BloodHunt=R("break_los",75), Reversal=R("bait_parry",80)},
            JohnDoe = {_generic=R("avoid_trails",60), Slash=R("sidestep",80,{needsTarget=true}), CorruptEnergy=R("never_line_up",95,{needsTarget=true}), DigitalFootprint=R("avoid_footprints",70)},
            Noli = {_generic=R("mind_games",60), Stab=R("dodge_close",85,{needsTarget=true}), VoidRush=R("juke_rush_end",95,{needsTarget=true,saveForEscape=true}), Nova=R("spread_out",75), Observant=R("unpredictable_move",65)},
            Nosferatu = {_generic=R("look_up+space",55), Slash=R("sidestep",80,{needsTarget=true}), Uppercut=R("bait_then_dodge",90,{needsTarget=true}), Spire=R("avoid_markers",85), Bats=R("avoid_swarm",70), Ascent=R("pre_dodge_bite",85,{needsTarget=true})},
            Slasher = {_generic=R("spacing+parry",65), Slash=R("lateral_dodge",85,{needsTarget=true}), Behead=R("parry_window",95,{needsTarget=true}), GashingWound=R("backstep_after_windup",90,{needsTarget=true}), RagingPace=R("loop_wide",80,{saveForEscape=true})},
        },
        Survivors = {
            ["007n7"] = {_generic=R("track_real_not_clone",60), Clone=R("ignore_clone",70), c00lgui=R("pressure_real",60), Inject=R("watch_inject",55)},
            Builderman = {_generic=R("use_sentry_dispenser",60), Sentry=R("stay_in_sentry_lane_vs_killer",70), Dispenser=R("heal_when_safe",70), Move=R("reposition_building",50)},
            Chance = {_generic=R("respect_shot",55), Shoot=R("give_line_not_front",75,{needsTarget=true}), CoinFlip=R("wait_reroll",40), Reroll=R("wait_reroll",35), HatFix=R("value_survivability",45)},
            Dusekkar = {_generic=R("use_shield_beam",65), SpawnProtection=R("hold_protect",80), PlasmaBeam=R("aim_beam",75), NoTarget=R("respect_window",55)},
            Elliot = {_generic=R("pizza_priority",70), ThrowPizza=R("throw_to_injured",85), RushHour=R("use_for_escape",70,{saveForEscape=true})},
            Guest1337 = {_generic=R("block_charge_timing",75), Block=R("parry_window",95,{needsTarget=true}), Charge=R("commit_when_safe",75), Punch=R("punish_after_block",80)},
            HelperBot = {_generic=R("pulse_inspire",60), Pulse=R("use_before_push",70), Inspiration=R("stack_haste",65)},
            JaneDoe = {_generic=R("crystal_axe",60), Crystal=R("control_zone",70), Axe=R("avoid_friendly_cone",60), Shatterpoint=R("respect_shatter",65)},
            Noob = {_generic=R("save_items_for_chase",65), BloxyCola=R("use_for_escape_only",75,{saveForEscape=true}), SlateskinPotion=R("tank_hit",80), Ghostburger=R("break_chase",75)},
            Shedletsky = {_generic=R("slash_then_chicken",65), Slash=R("stun_window",85,{needsTarget=true}), FriedChicken=R("heal_when_safe",70)},
            Taph = {_generic=R("trap_routes",65), Tripwire=R("place_escape_route",75), SubspaceTripmine=R("lure_killer",80)},
            TwoTime = {_generic=R("backstab_crouch",70), Dagger=R("backstab_timing",85,{needsTarget=true}), Crouch=R("stealth_approach",65), Ritual=R("safe_setup",60), Pray=R("safe_pray",55)},
            Veeronica = {_generic=R("skate_battery_control",70), Vandalism=R("spray_safe_only",65), Sk8=R("escape_or_reposition",85,{saveForEscape=true}), Broadcast=R("support_team",60), ActivateBattery=R("recharge_before_push",60)},
        }
    }
    Imba.KontraMap.Killers["!JohnDoe_MARCH"] = Imba.KontraMap.Killers.JohnDoe
    Imba.KontraMap.Killers["#NoliRacing"] = Imba.KontraMap.Killers.Noli
    Imba.KontraMap.Killers["#Nosferatwo"] = Imba.KontraMap.Killers.Nosferatu

    function Imba:PickCounter(actorName, abilityName, ctx)
        ctx = ctx or self:Ctx()
        if Settings.KontraEnabled == false then return nil end
        local key = tostring(actorName or "")
        local bucket = (ctx.role == "Killer") and self.KontraMap.Survivors or self.KontraMap.Killers
        local rules = bucket[key] or bucket[key:gsub("^#", "")]
        if not rules then return nil end
        local r = (abilityName and rules[abilityName]) or rules._generic
        if not r then return nil end
        local ok, why = self:CanSpendAbility(r.meta, ctx)
        if not ok then return {use=false, reason=why, counter=r.counter} end
        return {use=true, counter=r.counter, priority=r.priority, meta=r.meta, actor=actorName, ability=abilityName}
    end

    -- Emotes
    function Imba:PickEmote(ctx)
        ctx = ctx or self:Ctx()
        if ctx.danger or Settings.FunnyEmotes == false then return nil end
        local mode = tostring(Settings.EmotionMode or "normal")
        if ctx.inLobby then mode = "afk" end
        if ctx.safeMoment and mode == "normal" then mode = "toxic" end
        local t = now(); if t - (self.State.lastEmote or 0) < 6 then return nil end
        local chance = clamp(Settings.CamoEmoteChance or 0.35, 0, 1)
        if mode == "afk" then chance = math.max(0.1, chance * 0.4) end
        if math.random() > chance then return nil end
        local pool = ({afk={"idle","sit","wave"}, toxic={"laugh","dance","point","taunt"}, normal={"wave","dance","thumbsup"}})[mode] or {"wave"}
        self.State.lastEmote = t
        self.State.mode = mode
        self.State.lastEmoteName = pool[math.random(1,#pool)]
        return {mode=mode, name=self.State.lastEmoteName}
    end

    function Imba:ApplyDifficulty(name)
        name = tostring(name or Settings.Difficulty or "bro")
        local d = (Bot.Difficulties and Bot.Difficulties[name]) or (Bot.Difficulties and Bot.Difficulties.bro)
        if not d then return false end
        Settings.Difficulty = name
        Settings.SprintBias = math.max(tonumber(Settings.SprintBias) or 1, tonumber(d.sprintBias) or 1)
        Settings.ReactionScale = clamp(tonumber(d.reaction) or 1, 0.25, 2)
        Settings.Aggression = clamp(tonumber(d.aggression) or 0.65, 0, 1)
        Settings.PredictStrength = clamp(tonumber(d.prediction) or 0.75, 0, 1)
        Settings.ResourceCare = clamp(tonumber(d.resourceCare) or 0.85, 0, 1)
        Settings.DodgeSkill = clamp(tonumber(d.dodge) or 0.8, 0, 1)
        Settings.CamoEmoteChance = clamp(tonumber(d.camo) or 0.35, 0, 1)
        if type(Bot.Save) == "function" then pcall(Bot.Save) end
        return true
    end

    -- Dashboard overlay
    local dashGui, dashLabel
    function Imba:DestroyDashboard()
        if dashGui then pcall(function() dashGui:Destroy() end) end
        dashGui, dashLabel = nil, nil
    end
    function Imba:UpdateDashboard(ctx)
        ctx = ctx or self:Ctx()
        if Settings.DashboardEnabled == false then
            if dashGui then dashGui.Enabled = false end
            return
        end
        local pg = LocalPlayer and LocalPlayer:FindFirstChildOfClass("PlayerGui")
        if not pg then return end
        if not (dashGui and dashGui.Parent) then
            dashGui = Instance.new("ScreenGui")
            dashGui.Name = "ForsakenedAIDashboard"
            dashGui.ResetOnSpawn = false
            dashGui.IgnoreGuiInset = true
            dashGui.DisplayOrder = 60
            local frame = Instance.new("Frame")
            frame.Name = "Panel"
            frame.AnchorPoint = Vector2.new(0, 1)
            frame.Position = UDim2.new(0, 14, 1, -14)
            frame.Size = UDim2.new(0, 370, 0, 136)
            frame.BackgroundColor3 = Color3.fromRGB(14,14,18)
            frame.BackgroundTransparency = 0.22
            frame.BorderSizePixel = 0
            frame.Parent = dashGui
            Instance.new("UICorner", frame).CornerRadius = UDim.new(0, 10)
            local stroke = Instance.new("UIStroke", frame); stroke.Color = Color3.fromRGB(120,90,255); stroke.Transparency = 0.35
            dashLabel = Instance.new("TextLabel")
            dashLabel.Name = "Text"
            dashLabel.BackgroundTransparency = 1
            dashLabel.Position = UDim2.new(0, 10, 0, 8)
            dashLabel.Size = UDim2.new(1, -20, 1, -16)
            dashLabel.Font = Enum.Font.Code
            dashLabel.TextSize = 14
            dashLabel.TextXAlignment = Enum.TextXAlignment.Left
            dashLabel.TextYAlignment = Enum.TextYAlignment.Top
            dashLabel.TextColor3 = Color3.fromRGB(235,235,245)
            dashLabel.TextWrapped = true
            dashLabel.Parent = frame
            dashGui.Parent = pg
        end
        dashGui.Enabled = true
        local hp = ctx.humanoid and math.floor(ctx.humanoid.Health + 0.5) or 0
        local maxHp = ctx.humanoid and math.floor(ctx.humanoid.MaxHealth + 0.5) or 0
        local stam = ctx.stamina and math.floor(ctx.stamina + 0.5) or 0
        local maxStam = ctx.maxStamina and math.floor(ctx.maxStamina + 0.5) or 100
        local target = "none"
        if activeHelp and activeHelp.label then target = tostring(activeHelp.label)
        elseif fleeingKiller then target = "ESCAPE " .. tostring(fleeingKiller.Name)
        elseif targetModel then target = tostring(targetModel.Name)
        elseif generatorModel then target = "GEN " .. tostring(generatorModel.Name)
        end
        local text = string.format("Forsakened AI Bots [%s/%s]\nHP:%d/%d STAM:%d/%d ROLE:%s\nSTATE:%s\nTARGET:%s\nTHINK:%s",
            tostring(Settings.Difficulty or "bro"), tostring(Settings.Preset or "default"),
            hp, maxHp, stam, maxStam, tostring(ctx.role or "—"),
            tostring(Bot.State or "—"), target, tostring(self.State.thinks or Bot.State or "—"))
        if text ~= self.State.lastDash then
            dashLabel.Text = text
            self.State.lastDash = text
        end
    end

    -- Startup menu
    local menuGui
    function Imba:CloseMenu()
        if menuGui then pcall(function() menuGui:Destroy() end) end
        menuGui = nil
        self.State.started = true
    end
    function Imba:ShowMenu()
        if menuGui or self.State.started or Settings.StartupMenuEnabled == false then return end
        local pg = LocalPlayer and LocalPlayer:FindFirstChildOfClass("PlayerGui")
        if not pg then return end
        menuGui = Instance.new("ScreenGui")
        menuGui.Name = "ForsakenedAIBotsMenu"
        menuGui.ResetOnSpawn = false
        menuGui.IgnoreGuiInset = true
        menuGui.DisplayOrder = 100
        local bg = Instance.new("Frame")
        bg.Size = UDim2.fromScale(1,1)
        bg.BackgroundColor3 = Color3.fromRGB(8,8,12)
        bg.BackgroundTransparency = 0.25
        bg.BorderSizePixel = 0
        bg.Parent = menuGui
        local card = Instance.new("Frame")
        card.AnchorPoint = Vector2.new(0.5,0.5)
        card.Position = UDim2.fromScale(0.5,0.5)
        card.Size = UDim2.new(0, 440, 0, 320)
        card.BackgroundColor3 = Color3.fromRGB(20,20,28)
        card.BorderSizePixel = 0
        card.Parent = bg
        Instance.new("UICorner", card).CornerRadius = UDim.new(0,14)
        local st = Instance.new("UIStroke", card); st.Color = Color3.fromRGB(120,90,255); st.Thickness=1.5
        local title = Instance.new("TextLabel")
        title.BackgroundTransparency=1; title.Position=UDim2.new(0,20,0,16); title.Size=UDim2.new(1,-40,0,34)
        title.Font=Enum.Font.GothamBold; title.TextSize=24; title.TextXAlignment=Enum.TextXAlignment.Left
        title.TextColor3=Color3.fromRGB(245,245,255); title.Text="Forsakened AI Bots"; title.Parent=card
        local sub = Instance.new("TextLabel")
        sub.BackgroundTransparency=1; sub.Position=UDim2.new(0,20,0,52); sub.Size=UDim2.new(1,-40,0,20)
        sub.Font=Enum.Font.Gotham; sub.TextSize=13; sub.TextXAlignment=Enum.TextXAlignment.Left
        sub.TextColor3=Color3.fromRGB(170,170,190); sub.Text="by ItsWentik • F6/Start закрыть"; sub.Parent=card
        local info = Instance.new("TextLabel")
        info.BackgroundTransparency=1; info.Position=UDim2.new(0,20,0,276); info.Size=UDim2.new(1,-40,0,36)
        info.Font=Enum.Font.Code; info.TextSize=12; info.TextXAlignment=Enum.TextXAlignment.Left; info.TextYAlignment=Enum.TextYAlignment.Top
        info.TextColor3=Color3.fromRGB(180,220,180); info.TextWrapped=true; info.Parent=card
        local function refresh()
            info.Text = string.format("Preset:%s Difficulty:%s Lang:%s Emotion:%s\nKontra:%s NoWaste:%s Dash:%s Bias:%.2f",
                tostring(Settings.Preset), tostring(Settings.Difficulty), tostring(Settings.Language), tostring(Settings.EmotionMode),
                Settings.KontraEnabled and "ON" or "OFF", Settings.NoWaste and "ON" or "OFF", Settings.DashboardEnabled and "ON" or "OFF", tonumber(Settings.SprintBias) or 1)
        end
        local function mk(text,x,y,w,h,cb)
            local b=Instance.new("TextButton")
            b.Position=UDim2.new(0,x,0,y); b.Size=UDim2.new(0,w,0,h); b.BackgroundColor3=Color3.fromRGB(45,45,58)
            b.BorderSizePixel=0; b.AutoButtonColor=true; b.Font=Enum.Font.GothamSemibold; b.TextSize=14
            b.TextColor3=Color3.fromRGB(240,240,245); b.Text=text; b.Parent=card
            Instance.new("UICorner", b).CornerRadius=UDim.new(0,8)
            b.MouseButton1Click:Connect(function() pcall(cb); refresh() end)
            return b
        end
        mk("Preset: Default",20,92,190,34,function() if type(Bot.ApplyPreset)=="function" then Bot.ApplyPreset("default") end end)
        mk("Preset: Custom",220,92,200,34,function() if type(Bot.ApplyPreset)=="function" then Bot.ApplyPreset("custom") end end)
        local diffs={"noob","bro","pro","ultra pro","unbeatable"}
        for i,name in ipairs(diffs) do
            local col=(i-1)%3; local row=math.floor((i-1)/3)
            mk(name,20+col*133,136+row*40,123,32,function() Imba:ApplyDifficulty(name); Settings.Preset="custom" end)
        end
        mk("Lang RU/EN",20,220,130,32,function() Settings.Language = (Settings.Language=="ru") and "en" or "ru"; if type(Bot.Save)=="function" then Bot.Save() end end)
        mk("Emotion",160,220,120,32,function() local order={normal="toxic",toxic="afk",afk="normal"} Settings.EmotionMode=order[Settings.EmotionMode] or "normal" end)
        mk("Fix Sprint",290,220,130,32,function() if type(Bot.FixSprint)=="function" then Bot.FixSprint() end end)
        local start=mk("START",20,228,400,40,function() self:CloseMenu() end)
        start.BackgroundColor3 = Color3.fromRGB(80,70,180)
        refresh()
        menuGui.Parent = pg
        bg.Active = true
        task.delay(1.5, function() if bg and bg.Parent then bg.Active=false; card.Active=true end end)
        task.delay(12, function() if menuGui and not self.State.started then self:CloseMenu() end end)
    end

    function Imba:OnThink(bot, sense)
        local ctx = self:Ctx(sense)
        self.State.thinks = tostring(Bot.State or "—")
        if Settings.LobbyIdle == true and ctx.inLobby then self.State.thinks = "LOBBY IDLE" end
        local em = self:PickEmote(ctx)
        if em then self.State.mode = em.mode; self.State.lastEmoteName = em.name end
        local d = Bot.Difficulties and Bot.Difficulties[Settings.Difficulty or "bro"]
        if d and (not Settings.SprintBias or tonumber(Settings.SprintBias) < tonumber(d.sprintBias or 1)) then
            Settings.SprintBias = tonumber(d.sprintBias) or Settings.SprintBias
        end
    end

    -- Hooks
    local oldSetEnabled = Bot.SetEnabled
    function Bot:SetEnabled(enabled)
        local r = oldSetEnabled(self, enabled)
        pcall(function()
            if enabled and not Imba.State.started and Settings.StartupMenuEnabled ~= false then Imba:ShowMenu() end
            if not enabled then Imba.State.thinks = "DISABLED" end
        end)
        return r
    end

    UserInputService.InputBegan:Connect(function(input, gpe)
        if gpe then return end
        if input.KeyCode == Enum.KeyCode.F6 then pcall(function() Imba:CloseMenu() end) end
    end)

    RunService.Heartbeat:Connect(function()
        if Bot.Destroyed then pcall(function() Imba:DestroyDashboard() end); return end
        local ok, err = pcall(function()
            if not Imba.State.started and Settings.StartupMenuEnabled ~= false and not menuGui then Imba:ShowMenu() end
            Imba:UpdateDashboard(Imba:Ctx(lastSense))
        end)
        if not ok then slog("WARN", "heartbeat: " .. tostring(err)) end
    end)

    slog("INFO", "imba layer loaded")
end
---------------------------------------------------------------------
-- Forsakened AI Bots: base addon layer (v1)
---------------------------------------------------------------------
do
    local addonSeed = {
        Language = "en", LobbyIdle = false, Difficulty = "bro", Preset = "default",
        SprintBias = 1, Aggression = 0.65, PredictStrength = 0.75, DodgeSkill = 0.8,
        ResourceCare = 0.85, CamoEmoteChance = 0.35, EmotionMode = "normal",
        KontraEnabled = true, NoWaste = true, MinHealHP = 0.45, ItemReserve = 1,
        ReactionScale = 1.0, DashboardEnabled = true, StartupMenuEnabled = true,
    }
    for key, value in pairs(addonSeed) do
        if Settings[key] == nil then Settings[key] = value end
    end

    Bot.Brand = {
        Name = "Forsakened AI Bots",
        Creator = "ItsWentik",
        Prefix = "[ForsakenedAIBots]",
        Subtitle = "by ItsWentik 🎃",
        Accent = Color3.fromRGB(120, 90, 255),
    }

    local addonLogs = {last = {}, count = 0}
    function Bot.Log(tag, level, message, throttle)
        local label = tostring(tag or "Addon")
        local severity = tostring(level or "INFO"):upper()
        local text = tostring(message or "")
        local key = label .. "|" .. severity .. "|" .. text
        local delay = throttle
        if delay ~= false then
            delay = tonumber(delay)
            if delay == nil then delay = 3 end
            if delay < 0 then delay = 0 end
        end
        local now = os.clock()
        local previous = addonLogs.last[key]
        if delay ~= false and delay > 0 and previous and now - previous < delay then return false end
        if previous == nil then
            if addonLogs.count >= 128 then
                local oldestKey, oldestAt = nil, math.huge
                for storedKey, storedAt in pairs(addonLogs.last) do
                    if storedAt < oldestAt then oldestKey, oldestAt = storedKey, storedAt end
                end
                if oldestKey then
                    addonLogs.last[oldestKey] = nil
                    addonLogs.count -= 1
                end
            end
            addonLogs.count += 1
        end
        addonLogs.last[key] = now
        warn(string.format("[ForsakenedAIBots] [%s] [%s]: %s", label, severity, text))
        return true
    end

    function Bot.SurvivorSwitchDenied(reason)
        return Bot.Log("ChangingSurvivor", "WARN", "cannot change surv due to: " .. tostring(reason or "unknown"))
    end

    Bot.Difficulties = {
        noob = {sprintBias = 0.7, aggression = 0.35, predictStrength = 0.25, dodgeSkill = 0.3,
            resourceCare = 1.2, reactionScale = 1.3, camoEmoteChance = 0.1},
        bro = {sprintBias = 1, aggression = 0.65, predictStrength = 0.75, dodgeSkill = 0.8,
            resourceCare = 0.85, reactionScale = 1, camoEmoteChance = 0.35},
        pro = {sprintBias = 1.15, aggression = 0.82, predictStrength = 0.9, dodgeSkill = 0.92,
            resourceCare = 0.7, reactionScale = 0.85, camoEmoteChance = 0.55},
        ["ultra pro"] = {sprintBias = 1.3, aggression = 0.94, predictStrength = 0.97, dodgeSkill = 0.98,
            resourceCare = 0.55, reactionScale = 0.7, camoEmoteChance = 0.75},
        unbeatable = {sprintBias = 1.45, aggression = 1, predictStrength = 1, dodgeSkill = 1,
            resourceCare = 0.4, reactionScale = 0.6, camoEmoteChance = 0.9},
    }
    local difficultyAliases = {
        beginner = "noob", easy = "noob", normal = "bro", default = "bro", hard = "pro",
        ultrapro = "ultra pro", ultra = "ultra pro", extreme = "ultra pro",
        god = "unbeatable", impossible = "unbeatable",
    }
    local coefAliases = {
        sprint = "sprintBias", sprintbias = "sprintBias", predict = "predictStrength",
        prediction = "predictStrength", predictstrength = "predictStrength",
        dodge = "dodgeSkill", dodgeskill = "dodgeSkill", care = "resourceCare",
        resourcecare = "resourceCare", reaction = "reactionScale", reactionscale = "reactionScale",
        camo = "camoEmoteChance", camoemotechance = "camoEmoteChance", emotechance = "camoEmoteChance",
    }
    local function addonDifficulty()
        local requested = tostring(Settings.Difficulty or "bro"):lower()
        requested = requested:gsub("^%s+", ""):gsub("%s+$", "")
        return Bot.Difficulties[difficultyAliases[requested] or requested] or Bot.Difficulties.bro
    end
    function Bot.Coef(field)
        local name = tostring(field or "")
        name = coefAliases[name:lower()] or name
        local value = tonumber(addonDifficulty()[name])
        if value == nil then value = tonumber(Settings[name]) end
        return value or 1
    end
    function Bot.CamoChance()
        local value = tonumber(Bot.Coef("camoEmoteChance"))
        if value == nil then value = tonumber(Settings.CamoEmoteChance) end
        return math.clamp(value or 0, 0, 1)
    end

    local function addonCopy(value, depth)
        if type(value) ~= "table" then return value end
        if (depth or 0) >= 6 then return nil end
        local result = {}
        for key, child in pairs(value) do
            if type(key) == "string" or type(key) == "number" then
                result[key] = addonCopy(child, (depth or 0) + 1)
            end
        end
        return result
    end
    Bot.Presets = {
        default = {
            AutoServerHop = false, AutoReconnect = true, ServerHopMinutes = 30,
            AutoLowPlayerHop = false, LowPlayerHopThreshold = 1, PrioritizeSupports = true,
            AutoJaneQuests = false, AutoSwitchMaxSurvivor = false, AutoSwitchMaxKiller = false,
            AutoLowestSurvivor = false, AutoLowestKiller = false,
            BaseSurvivor = "", BaseKiller = "", NextSurvivor = "", NextKiller = "",
            AutoCandy = false, AutoPumpkins = false, FocusHalloweenTiers = false,
            AutoHalloweenGeneralQuests = false, GraffitiMinSpacing = 45, FunnyEmotes = false,
            AutoHookKeys = true, CandyRadius = 28, KillerCandyRadius = 10, PumpkinRadius = 14,
            Objectives = true, Abilities = true, CharacterCombos = true, DodgeAttacks = true,
            Items = true, AssistAllies = true, AssistMinHealth = 0.6,
            AssistMinStaminaMargin = 15, AssistWindow = 5, AssistRest = 10, AssistGuardTime = 18,
            AvoidKiller = true, RequireThreat = true, Jump = true, AllowDrops = true,
            MaxDropHeight = 80, EmergencySprint = true, Reserve = 25, Resume = 42,
            KillerReserve = 5, KillerResume = 95, VeeronicaReserve = 40, VeeronicaResume = 50,
            EmergencyDistance = 12, LongSprintDistance = 40, DetectionDistance = 62,
            ContactDistance = 18, RoamMinDistance = 50, RoamMaxDistance = 100,
            BackupMinDistance = 100, BackupMaxDistance = 150, CornerReactionTime = 0.75,
            SafeDistance = 80, FleeMultiplier = 1.5, MinFleeTime = 6,
            Language = "en", LobbyIdle = false, Difficulty = "bro", Preset = "default",
            SprintBias = 1, Aggression = 0.65, PredictStrength = 0.75, DodgeSkill = 0.8,
            ResourceCare = 0.85, CamoEmoteChance = 0.35, EmotionMode = "normal",
            KontraEnabled = true, NoWaste = true, MinHealHP = 0.45, ItemReserve = 1,
            ReactionScale = 1.0, DashboardEnabled = true, StartupMenuEnabled = true,
        },
        custom = {},
    }
    function Bot.ApplyPreset(name)
        local requested = tostring(name or "default"):lower()
        requested = requested:gsub("^%s+", ""):gsub("%s+$", "")
        if requested == "custom" then
            Settings.Preset = "custom"
            Bot.Save()
            Bot.Log("Preset", "INFO", "using custom settings")
            return Settings.Preset
        end
        local preset = Bot.Presets[requested]
        if not preset then
            Bot.Log("Preset", "WARN", "unknown preset: " .. tostring(name))
            return false
        end
        for key, value in pairs(preset) do Settings[key] = addonCopy(value) end
        Settings.Preset = requested == "default" and "default" or requested
        Bot.Save()
        Bot.Log("Preset", "INFO", "applied preset: " .. Settings.Preset)
        return Settings.Preset
    end

    local languageAliases = {
        russian = "ru", ["русский"] = "ru", ["ru-ru"] = "ru",
        english = "en", ["английский"] = "en", ["en-us"] = "en", ["en-gb"] = "en",
    }
    Bot.Language = {
        ru = {
            title = "forsakened ai bots",
            footer = "f6 — включить / пауза • right ctrl — открыть / закрыть",
            launcher = "боты", pause = "пауза", enable = "включить",
            dashboard = "панель", status = "статус", role = "роль", target = "цель",
            thinking = "бот думает", actor = "персонаж", difficulty = "сложность",
            preset = "пресет", language = "язык", health = "здоровье", stamina = "выносливость",
            sprint_fixed = "спринт восстановлен", lobby_idle = "ожидание в лобби",
        },
        en = {
            title = "forsakened ai bots",
            footer = "f6 — enable / pause • right ctrl — open / close",
            launcher = "bots", pause = "pause macro", enable = "enable macro",
            dashboard = "dashboard", status = "status", role = "role", target = "target",
            thinking = "bot thinks", actor = "actor", difficulty = "difficulty",
            preset = "preset", language = "language", health = "health", stamina = "stamina",
            sprint_fixed = "sprint refreshed", lobby_idle = "lobby idle",
        },
    }
    function Bot.L(key)
        local lang = tostring(Settings.Language or "en"):lower()
        lang = languageAliases[lang] or lang
        local dictionary = Bot.Language[lang] or Bot.Language.en
        local text = dictionary[key]
        if text == nil then text = Bot.Language.en[key] end
        if text == nil then text = tostring(key) end
        return text
    end

    function Bot.Save()
        local preferences = Bot.Preferences
        if not preferences then return false end
        local method = type(preferences.SaveNow) == "function" and "SaveNow"
            or (type(preferences.Save) == "function" and "Save" or nil)
        if not method then return false end
        local ok, result = pcall(preferences[method], preferences)
        if not ok then
            Bot.Log("Settings", "WARN", "save failed: " .. tostring(result))
            return false, tostring(result)
        end
        if result == false then Bot.Log("Settings", "WARN", "save was rejected") end
        return result ~= false, result
    end
    function Bot.Load()
        local preferences = Bot.Preferences
        if not preferences then return false end
        local method = type(preferences.Load) == "function" and "Load"
            or (type(preferences.LoadNow) == "function" and "LoadNow" or nil)
        if not method then return false end
        local ok, result = pcall(preferences[method], preferences)
        if not ok then
            Bot.Log("Settings", "WARN", "load failed: " .. tostring(result))
            return false, tostring(result)
        end
        return result ~= false, result
    end

    function Bot.Dashboard()
        local sense = type(lastSense) == "table" and lastSense or {}
        local humanoid = sense.humanoid
        local hp, maxHp
        if humanoid then
            local ok, health, maximum = pcall(function() return humanoid.Health, humanoid.MaxHealth end)
            if ok then hp, maxHp = health, maximum end
        end
        local diagnostics = {}
        if Bot.Movement and type(Bot.Movement.GetDiagnostics) == "function" then
            local ok, data = pcall(Bot.Movement.GetDiagnostics, Bot.Movement)
            if ok and type(data) == "table" then diagnostics = data end
        end
        local stamina, maxStamina = diagnostics.stamina, diagnostics.maxStamina
        if stamina == nil and Bot.Movement and type(Bot.Movement.GetStamina) == "function" then
            local ok, current, maximum = pcall(Bot.Movement.GetStamina, Bot.Movement)
            if ok then stamina, maxStamina = current or stamina, maximum or maxStamina end
        end
        local target = "ROAM"
        if activeHelp ~= nil then
            target = tostring(activeHelp.label or activeHelp.kind or "HELP")
        elseif fleeingKiller ~= nil then
            target = "ESCAPE " .. tostring(fleeingKiller.Name or fleeingKiller)
        elseif targetModel ~= nil then
            target = tostring(targetModel.Name or targetModel)
        elseif generatorModel ~= nil then
            target = tostring(generatorModel.Name or generatorModel)
        end
        local actor = "—"
        local source = sense.actor
        if source then
            local actorName = tostring(source.ActorName or source.Name or "—")
            local actorType = tostring(source.ActorType or "—")
            actor = actorType ~= "—" and (actorName .. "  ·  " .. actorType) or actorName
        end
        return {
            hp = hp, maxHp = maxHp, stamina = stamina, maxStamina = maxStamina,
            status = diagnostics.status or Bot.State, role = sense.role or "—",
            target = target, botThinks = Bot.State, actor = actor,
            difficulty = Settings.Difficulty, preset = Settings.Preset, language = Settings.Language,
        }
    end

    local kontra = {killers = {}, survivors = {}, aliases = {}, index = {}}
    local function addonNormalizeKey(value)
        local key = tostring(value or ""):lower()
        key = key:gsub("[^%a%d]", "")
        return key
    end
    local function addonKontra(role, name, rule)
        local entry = {role = role, name = name, rule = rule}
        kontra[name] = entry
        kontra[role == "Killer" and "killers" or "survivors"][name] = entry
        kontra.index[addonNormalizeKey(name)] = entry
    end
    addonKontra("Killer", "Slasher", "Break line of sight, bait the lunge, punish recovery with a stun.")
    addonKontra("Killer", "c00lkidd", "Spread out, dodge pizza delivery, stun during walk-speed charge.")
    addonKontra("Killer", "JohnDoe", "Never hug walls, juke Corrupt Energy spikes, keep off traps.")
    addonKontra("Killer", "Noli", "Break sight during Observant, avoid marked paths, stun after void rush.")
    addonKontra("Killer", "1x1x1x1", "Bait Unstable Eye, dodge Mass Infection, split to avoid Entanglement.")
    addonKontra("Killer", "Azure", "Do not freeze in Grab range, circle cover, punish missed lunge.")
    addonKontra("Killer", "Nosferatu", "Bait Flight, hide from Ascent marker, stun after the dive.")
    addonKontra("Killer", "Sixer", "Keep obstacles between you, dodge pounce, save stamina for the next jump.")
    addonKontra("Survivor", "Noob", "Bloxy Cola is an escape burst, not roam fuel.")
    addonKontra("Survivor", "Elliot", "Pizza the wounded, but keep distance while healing.")
    addonKontra("Survivor", "JaneDoe", "Crystal stuns during chase; skip minions.")
    addonKontra("Survivor", "Veeronica", "Build skate momentum, chain rallies, bail before stamina dries.")
    addonKontra("Survivor", "Guest1337", "Block late, parry on impact, punch after the block stun.")
    addonKontra("Survivor", "Shedletsky", "Save Slash for a chase break, not routine stuns.")
    addonKontra("Survivor", "Builderman", "Sentry near generators, Dispenser at a safe triangle.")
    addonKontra("Survivor", "007n7", "Clone to bait, c00lgui teleport only after killer commits.")
    addonKontra("Survivor", "TwoTime", "Backstab from stealth, avoid front duels.")
    addonKontra("Survivor", "Dusekkar", "Beam wounded allies, shield before the hit lands.")
    addonKontra("Survivor", "Taph", "Tripwire chokepoints and generator exits.")
    addonKontra("Survivor", "Helperbot", "Repair and assist first, never solo chase.")
    addonKontra("Survivor", "Chance", "Reroll for odds, shoot only with a clear line and exit.")
    local kontraAliases = {
        {"Jason", "Slasher"}, {"SlasherSwift", "Slasher"}, {"!Slasher_FRIDAY", "Slasher"},
        {"Coolkidd", "c00lkidd"}, {"C00lkidd", "c00lkidd"}, {"Irisc00lkiddOverhaul", "c00lkidd"},
        {"John Doe", "JohnDoe"}, {"!JohnDoe_MARCH", "JohnDoe"},
        {"NoliRacing", "Noli"}, {"#NoliRacing", "Noli"}, {"Observant", "Noli"},
        {"1x1", "1x1x1x1"}, {"1x", "1x1x1x1"},
        {"Nosferatwo", "Nosferatu"}, {"#Nosferatwo", "Nosferatu"},
        {"Guest 666", "Sixer"}, {"Guest666", "Sixer"}, {"#SixerHunt", "Sixer"},
        {"NoobTheWorld", "Noob"}, {"!NoobTheWorld", "Noob"},
        {"Jane Doe", "JaneDoe"}, {"Guest 1337", "Guest1337"}, {"Guest", "Guest1337"},
        {"Two Time", "TwoTime"}, {"2Time", "TwoTime"},
        {"Helper Bot", "Helperbot"}, {"Helper", "Helperbot"},
    }
    for _, alias in ipairs(kontraAliases) do
        kontra.aliases[addonNormalizeKey(alias[1])] = addonNormalizeKey(alias[2])
    end
    Bot.Kontra = kontra
    function Bot.KontraFor(actorName)
        local key = addonNormalizeKey(actorName)
        key = kontra.aliases[key] or key
        return kontra.index[key] or nil
    end

    function Bot.FixSprint()
        local movement = Bot.Movement
        if not movement then
            Bot.Log("Sprint", "WARN", "movement is not ready")
            return false
        end
        local ok, err = pcall(function()
            if movement.sprintHeld and type(movement._setSprint) == "function" then movement:_setSprint(false) end
            if type(movement._restoreSprintFallback) == "function" then movement:_restoreSprintFallback() end
            if type(movement._installSprintFallback) == "function" then movement:_installSprintFallback() end
            if type(Input.SetKey) == "function" then pcall(Input.SetKey, Input, Enum.KeyCode.LeftShift, false) end
            movement.sprintMode = "refreshed"
        end)
        if not ok then
            Bot.Log("Sprint", "WARN", "fix failed: " .. tostring(err))
            return false
        end
        Bot.Log("Sprint", "INFO", Bot.L("sprint_fixed"))
        return true
    end
    function Bot.LobbyIdle(on)
        Settings.LobbyIdle = on == true
        if Settings.LobbyIdle and type(lastSense) == "table" and lastSense.role == "Lobby"
            and Bot.Movement and type(Bot.Movement.Stop) == "function" then
            pcall(Bot.Movement.Stop, Bot.Movement)
        end
        Bot.Save()
        Bot.Log("LobbyIdle", "INFO", Bot.L("lobby_idle") .. (Settings.LobbyIdle and ": on" or ": off"))
        return Settings.LobbyIdle
    end

    Bot.Addon = {
        Version = 1,
        Name = Bot.Brand.Name,
        Creator = Bot.Brand.Creator,
        Prefix = Bot.Brand.Prefix,
        Subtitle = Bot.Brand.Subtitle,
        Accent = Bot.Brand.Accent,
        LoadedAt = os.clock(),
    }
    Bot.Log("Addon", "INFO", "loaded " .. Bot.Addon.Name .. " v" .. tostring(Bot.Addon.Version)
        .. " " .. Bot.Addon.Subtitle)
end

return Bot
