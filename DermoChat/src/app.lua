-- Dermo Chat: application shell, sidebar, tabs, networking and interactions.
local Theme = require("theme")
local Util = require("util")
local Net = require("net")
local Markdown = require("markdown")
local ChatView = require("chatview")
local Profile = require("profile")
local Locale = require("locale")

local App = {}
App.__index = App

local C = Theme.C
local F = Theme.F
local VERSION = "26.2"

local DEFAULT_EMOJIS = { "👍", "❤️", "😂", "😮", "😢", "😡", "🔥", "💀", "🎉", "👀", "🤔", "✅" }

local NAV_ITEMS = {
    { id = "global", icon = "globe", key = "nav_global" },
    { id = "dm", icon = "message-square", key = "nav_dm" },
    { id = "groups", icon = "users", key = "nav_groups" },
    { id = "friends", icon = "user-round-plus", key = "nav_friends" },
    { id = "settings", icon = "settings", key = "nav_settings" },
}

local function dmChannel(a, b)
    a = tonumber(a) or 0
    b = tonumber(b) or 0
    local lo, hi = a, b
    if lo > hi then
        lo, hi = hi, lo
    end
    return "dm:" .. tostring(lo) .. ":" .. tostring(hi)
end

local function copyArray(list)
    local out = {}
    for i = 1, #(list or {}) do
        out[i] = list[i]
    end
    return out
end

local function clearGuiChildren(container)
    if not container then
        return
    end
    for _, child in ipairs(container:GetChildren()) do
        if child:IsA("GuiObject") then
            child:Destroy()
        end
    end
end

local function listFind(list, id)
    id = tonumber(id)
    if not id then
        return nil
    end
    for _, item in ipairs(list or {}) do
        if tonumber(item.id) == id then
            return item
        end
    end
    return nil
end

local function richUserName(user, online)
    local display = Markdown.escapeRich(tostring((user and (user.displayName or user.username)) or "Unknown"))
    if online then
        return '<font color="#6EE7B7"><b>[D]</b></font> <font color="#F1F3F8"><b>' .. display .. "</b></font>"
    end
    return '<font color="#F1F3F8"><b>' .. display .. "</b></font>"
end

local function membersSignature(group)
    local ids = {}
    for _, member in ipairs(group.members or {}) do
        ids[#ids + 1] = tostring(member.id)
    end
    return tostring(group.id) .. "|" .. tostring(group.name or "") .. "|" .. tostring(group.ownerId or "")
        .. "|" .. table.concat(ids, ",")
end

local function rosterSignature(friends, groups, dms)
    local parts = {}
    for _, f in ipairs(friends or {}) do
        parts[#parts + 1] = "f" .. tostring(f.id) .. ":" .. tostring(f.username or "") .. ":" .. tostring(f.displayName or "")
    end
    for _, g in ipairs(groups or {}) do
        parts[#parts + 1] = "g" .. membersSignature(g)
    end
    for _, d in ipairs(dms or {}) do
        parts[#parts + 1] = "d" .. tostring(d.id) .. ":" .. tostring(d.lastMessageAt or 0)
            .. ":" .. tostring(d.username or "") .. ":" .. tostring(d.displayName or "")
    end
    table.sort(parts)
    return table.concat(parts, ";")
end

local function onlineSignature(online)
    local ids = {}
    for _, id in ipairs(online or {}) do
        ids[#ids + 1] = tostring(id)
    end
    table.sort(ids)
    return table.concat(ids, ",")
end

function App.new()
    local self = setmetatable({}, App)
    self.running = true
    self.localeBindings = {}
    self.config = Util.loadConfig()
    Locale.set(self.config.language)
    self.placeId = 0
    self.jobId = ""
    self.tz = Util.tzOffsetMinutes()
    self.panelVisible = true
    self.pollTick = 0
    self.pollInFlight = false
    self.readBusy = {}
    self.readQueued = {}
    self.connectAttempt = 0
    self.lastConnectError = nil
    self.groupModalMode = nil
    self.groupModalEditingId = nil

    local state = {
        self = { id = 0, username = "Player", displayName = "Player" },
        friends = {},
        groups = {},
        dms = {},
        online = {},
        onlineSet = {},
        sameServerSet = {},
        pings = { total = 0, byChannel = {} },
        emojis = copyArray(DEFAULT_EMOJIS),
        unread = {},
        extraPeers = {},
        activeTab = "global",
        selectedDM = nil,
        selectedGroupId = nil,
        connected = false,
        connecting = false,
        connectionLabel = Locale.t("connecting"),
        connectedAt = 0,
        gameCache = {},
        typing = {},
    }
    self.state = state

    local player = nil
    pcall(function()
        player = game:GetService("Players").LocalPlayer
    end)
    self.player = player
    if player then
        pcall(function()
            state.self.id = tonumber(player.UserId) or 0
        end)
        pcall(function()
            state.self.username = tostring(player.Name or "Player")
        end)
        pcall(function()
            state.self.displayName = tostring(player.DisplayName or state.self.username)
        end)
    end
    pcall(function()
        self.placeId = tonumber(game.PlaceId) or 0
    end)
    pcall(function()
        self.jobId = tostring(game.JobId or "")
    end)

    self:buildRoot()
    self:buildPanel()
    self:buildOverlays()
    self:setupInteractions()
    self:setupChatCtx()

    self.chat = ChatView.new(self.tabFrames.global, self.chatCtx)
    self.chat.frame.ZIndex = 1
    Util.env.DermoApp = self
    self:applyCoreChatVisibility()
    self:setTab("global")
    self:setPanelVisible(true)
    if self.config.autoexec then
        local autoexecFile = Net.installAutoexec(self.config.serverUrl)
        if autoexecFile and autoexecFile ~= self.config.autoexecPath then
            self.config.autoexecPath = autoexecFile
            self:persistConfig()
        end
    end
    self:refreshEverything()
    self:updateUiScale()
    self:startNetworking()

    print("[Dermo] " .. Locale.t("loaded_log", { v = VERSION, url = tostring(self.config.serverUrl) }))
    return self
end

function App:bindText(inst, key, prop)
    if not inst then
        return inst
    end
    self.localeBindings = self.localeBindings or {}
    self.localeBindings[#self.localeBindings + 1] = { inst = inst, key = key, prop = prop or "Text" }
    if prop == "PlaceholderText" then
        inst.PlaceholderText = Locale.t(key)
    else
        inst[prop or "Text"] = Locale.t(key)
    end
    return inst
end

function App:applyLocaleBindings()
    for _, binding in ipairs(self.localeBindings or {}) do
        local inst = binding.inst
        if inst then
            local value = Locale.t(binding.key)
            if binding.prop == "PlaceholderText" then
                inst.PlaceholderText = value
            else
                inst[binding.prop or "Text"] = value
            end
        end
    end
    if self.nav then
        for _, item in ipairs(NAV_ITEMS) do
            local nav = self.nav[item.id]
            if nav and nav.label then
                nav.label.Text = Locale.t(item.key)
            end
        end
    end
    if self.chat and self.chat.onLocaleChanged then
        self.chat:onLocaleChanged()
    end
    self:refreshSettingsUI()
    if self.friendsListContent then
        self:refreshFriendsList()
    end
    if self.dmListContent then
        self:refreshDMList()
    end
    if self.groupsListContent then
        self:refreshGroupsList()
    end
    self:updateChatHeader(self.chat)
    self:updateConnectionUI()
end

function App:setLanguage(lang, silent)
    lang = Locale.set(lang)
    local changed = self.config.language ~= lang
    self.config.language = lang
    if changed then
        self:persistConfig()
    end
    self:applyLocaleBindings()
    if not silent then
        self:toast(Locale.t("language_changed"), "success")
    end
    return lang
end

function App:buildRoot()
    local parentGui = nil
    local ok, res = pcall(function()
        if type(gethui) == "function" then
            local hidden = gethui()
            if hidden then
                return hidden
            end
        end
        return game:GetService("CoreGui")
    end)
    if ok and res then
        parentGui = res
    else
        parentGui = game:GetService("Players").LocalPlayer:WaitForChild("PlayerGui")
    end
    self.root = Theme.create("ScreenGui", {
        Name = "DermoChatUI",
        ResetOnSpawn = false,
        IgnoreGuiInset = true,
        DisplayOrder = 999999,
        ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
        Enabled = true,
    }, parentGui)

    self.toggleButton = Theme.button(self.root, "", {
        Name = "DermoToggleButton",
        AnchorPoint = Vector2.new(0, 0),
        Position = UDim2.new(0, 12, 0, 10),
        Size = UDim2.new(0, 44, 0, 44),
        BackgroundColor3 = C.accent,
        TextColor3 = C.white,
        Font = F.black,
        TextSize = 20,
        ZIndex = 20,
        Visible = false,
    }, 14)
    Theme.stroke(self.toggleButton, Color3.fromRGB(14, 16, 22), 2)
    Theme.gradient(self.toggleButton, Color3.fromRGB(108, 124, 255), Color3.fromRGB(176, 92, 255), 45)
    Theme.icon(self.toggleButton, "message-square", {
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.new(0.5, 0, 0.5, 0),
        ImageColor3 = C.white,
        ZIndex = 21,
    }, 20)
    self.toggleButton.MouseEnter:Connect(function()
        self.toggleButton.BackgroundColor3 = Color3.fromRGB(108, 144, 255)
    end)
    self.toggleButton.MouseLeave:Connect(function()
        self.toggleButton.BackgroundColor3 = C.accent
    end)
    self.toggleButton.MouseButton1Click:Connect(function()
        self:setPanelVisible(true)
    end)
end

function App:buildPanel()
    self.panel = Theme.rounded(self.root, {
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.new(0.5, 0, 0.5, 0),
        Size = UDim2.new(0, 780, 0, 560),
        BackgroundColor3 = C.bg,
        ClipsDescendants = true,
        ZIndex = 5,
    }, 14)
    Theme.stroke(self.panel, C.border, 1)
    self.panelScale = Instance.new("UIScale")
    self.panelScale.Parent = self.panel

    -- Sidebar
    self.sidebar = Theme.create("Frame", {
        Size = UDim2.new(0, 208, 1, 0),
        BackgroundColor3 = C.sidebar,
        BorderSizePixel = 0,
        ZIndex = 6,
    }, self.panel)
    Theme.create("Frame", {
        Position = UDim2.new(0, 207, 0, 0),
        Size = UDim2.new(0, 1, 1, 0),
        BackgroundColor3 = C.border,
        BorderSizePixel = 0,
        ZIndex = 7,
    }, self.sidebar)

    local logo = Theme.rounded(self.sidebar, {
        Position = UDim2.new(0, 14, 0, 15),
        Size = UDim2.new(0, 34, 0, 34),
        BackgroundColor3 = C.accent2,
        ZIndex = 8,
    }, 10)
    Theme.gradient(logo, Color3.fromRGB(108, 124, 255), Color3.fromRGB(176, 92, 255), 45)
    Theme.icon(logo, "sparkles", {
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.new(0.5, 0, 0.5, 0),
        ImageColor3 = C.white,
        ZIndex = 9,
    }, 18)
    Theme.label(self.sidebar, "Dermo", {
        Position = UDim2.new(0, 58, 0, 11),
        Size = UDim2.new(0, 108, 0, 24),
        Font = F.black,
        TextSize = 19,
        TextColor3 = C.text,
        ZIndex = 8,
    })
    self.onlineCountLabel = Theme.label(self.sidebar, Locale.t("connecting"), {
        Position = UDim2.new(0, 58, 0, 34),
        Size = UDim2.new(1, -72, 0, 15),
        Font = F.regular,
        TextSize = 11,
        TextColor3 = C.muted,
        TextTruncate = Enum.TextTruncate.AtEnd,
        ZIndex = 8,
    })
    local closeBtn = Theme.iconButton(self.sidebar, "x", {
        Name = "DermoClosePanel",
        AnchorPoint = Vector2.new(1, 0),
        Position = UDim2.new(1, -8, 0, 8),
        Size = UDim2.new(0, 24, 0, 24),
        BackgroundTransparency = 1,
        ZIndex = 9,
    }, function()
        self:setPanelVisible(false)
    end, { iconSize = 14, radius = 6, iconColor = C.muted, hoverColor = C.hover })
    self.closePanelBtn = closeBtn
    Theme.divider(self.sidebar, { Position = UDim2.new(0, 0, 0, 64), ZIndex = 7 })

    self.navSectionLabel = self:bindText(Theme.label(self.sidebar, "", {
        Position = UDim2.new(0, 16, 0, 78),
        Size = UDim2.new(0, 160, 0, 14),
        Font = F.semibold,
        TextSize = 10,
        TextColor3 = C.faint,
        ZIndex = 8,
    }), "nav_section")

    self.nav = {}
    local navStartY = 100
    for index, item in ipairs(NAV_ITEMS) do
        local y = navStartY + (index - 1) * 42
        local btn = Theme.button(self.sidebar, "", {
            Position = UDim2.new(0, 10, 0, y),
            Size = UDim2.new(1, -20, 0, 36),
            BackgroundColor3 = C.panel2,
            BackgroundTransparency = 1,
            Text = "",
            AutoButtonColor = false,
            ZIndex = 8,
        }, 8)
        local bar = Theme.create("Frame", {
            Position = UDim2.new(0, 0, 0.5, 0),
            AnchorPoint = Vector2.new(0, 0.5),
            Size = UDim2.new(0, 3, 0, 20),
            BackgroundColor3 = C.accent,
            BorderSizePixel = 0,
            Visible = false,
            ZIndex = 9,
        }, btn)
        Theme.corner(bar, 2)
        local icon = Theme.icon(btn, item.icon, {
            Position = UDim2.new(0, 14, 0.5, -9),
            AnchorPoint = Vector2.new(0, 0.5),
            Size = UDim2.new(0, 18, 0, 18),
            ImageColor3 = C.muted,
            ZIndex = 9,
        })
        local label = Theme.label(btn, Locale.t(item.key), {
            Position = UDim2.new(0, 42, 0, 0),
            Size = UDim2.new(1, -88, 1, 0),
            Font = F.semibold,
            TextSize = 14,
            TextColor3 = C.muted,
            ZIndex = 9,
        })
        local badge = Theme.badge(btn, {
            AnchorPoint = Vector2.new(1, 0.5),
            Position = UDim2.new(1, -10, 0.5, 0),
            ZIndex = 10,
        })
        local itemId = item.id
        btn.MouseButton1Click:Connect(function()
            self:setTab(itemId)
        end)
        btn.MouseEnter:Connect(function()
            if self.state.activeTab ~= itemId then
                btn.BackgroundTransparency = 0.65
            end
        end)
        btn.MouseLeave:Connect(function()
            if self.state.activeTab ~= itemId then
                btn.BackgroundTransparency = 1
            end
        end)
        self.nav[itemId] = { button = btn, label = label, badge = badge, bar = bar, icon = icon, key = item.key }
    end

    -- Sidebar footer with local account
    self.sidebarFooter = Theme.create("Frame", {
        AnchorPoint = Vector2.new(0, 1),
        Position = UDim2.new(0, 0, 1, 0),
        Size = UDim2.new(1, 0, 0, 62),
        BackgroundColor3 = C.sidebar,
        BorderSizePixel = 0,
        ZIndex = 8,
    }, self.sidebar)
    Theme.divider(self.sidebarFooter, { ZIndex = 9 })
    self.selfAvatar = Theme.avatar(self.sidebarFooter, self.state.self, 32, function()
        self:openProfile(self.state.self)
    end, {
        Position = UDim2.new(0, 14, 0, 15),
        ZIndex = 10,
    })
    local onlineDot = Theme.create("Frame", {
        Position = UDim2.new(0, 38, 0, 37),
        Size = UDim2.new(0, 10, 0, 10),
        BackgroundColor3 = C.green,
        BorderSizePixel = 0,
        ZIndex = 11,
    }, self.sidebarFooter)
    Theme.corner(onlineDot, 5)
    local selfName = Theme.label(self.sidebarFooter, self.state.self.displayName or self.state.self.username, {
        Position = UDim2.new(0, 54, 0, 12),
        Size = UDim2.new(1, -64, 0, 18),
        Font = F.semibold,
        TextSize = 13,
        TextTruncate = Enum.TextTruncate.AtEnd,
        ZIndex = 10,
    })
    self.selfNameLabel = selfName
    self.selfUsernameLabel = Theme.label(self.sidebarFooter, "@" .. tostring(self.state.self.username), {
        Position = UDim2.new(0, 54, 0, 30),
        Size = UDim2.new(1, -64, 0, 16),
        TextSize = 11,
        TextColor3 = C.green,
        TextTruncate = Enum.TextTruncate.AtEnd,
        ZIndex = 10,
    })

    -- Main content area
    self.main = Theme.create("Frame", {
        Position = UDim2.new(0, 208, 0, 0),
        Size = UDim2.new(1, -208, 1, 0),
        BackgroundColor3 = C.bg,
        BorderSizePixel = 0,
        ClipsDescendants = true,
        ZIndex = 6,
    }, self.panel)
    self.tabFrames = {}
    for _, item in ipairs(NAV_ITEMS) do
        local frame = Theme.create("Frame", {
            Size = UDim2.new(1, 0, 1, 0),
            BackgroundColor3 = C.bg,
            BorderSizePixel = 0,
            Visible = false,
            ZIndex = 7,
        }, self.main)
        self.tabFrames[item.id] = frame
    end
    self:buildDMTab()
    self:buildGroupsTab()
    self:buildFriendsTab()
    self:buildSettingsTab()
end

function App:buildDMTab()
    local tab = self.tabFrames.dm
    local listPanel = Theme.create("Frame", {
        Size = UDim2.new(0, 196, 1, 0),
        BackgroundColor3 = C.sidebar,
        BorderSizePixel = 0,
        ZIndex = 8,
    }, tab)
    Theme.create("Frame", {
        Position = UDim2.new(0, 195, 0, 0),
        Size = UDim2.new(0, 1, 1, 0),
        BackgroundColor3 = C.border,
        BorderSizePixel = 0,
        ZIndex = 9,
    }, listPanel)
    self:bindText(Theme.label(listPanel, "", {
        Position = UDim2.new(0, 14, 0, 14),
        Size = UDim2.new(1, -28, 0, 14),
        Font = F.semibold,
        TextSize = 10,
        TextColor3 = C.faint,
        ZIndex = 9,
    }), "dm_section")
    self.dmListHint = self:bindText(Theme.label(listPanel, "", {
        Position = UDim2.new(0, 14, 0, 50),
        Size = UDim2.new(1, -28, 0, 70),
        Font = F.regular,
        TextSize = 12,
        TextColor3 = C.muted,
        TextWrapped = true,
        TextYAlignment = Enum.TextYAlignment.Top,
        ZIndex = 9,
    }), "dm_empty_hint")
    self.dmListScroll = Theme.create("ScrollingFrame", {
        Position = UDim2.new(0, 0, 0, 46),
        Size = UDim2.new(1, 0, 1, -46),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        CanvasSize = UDim2.new(0, 0, 0, 0),
        AutomaticCanvasSize = Enum.AutomaticSize.Y,
        ScrollingEnabled = true,
        ScrollBarThickness = 3,
        ScrollBarImageColor3 = C.accent,
        ScrollingDirection = Enum.ScrollingDirection.Y,
        ClipsDescendants = true,
        ZIndex = 9,
    }, listPanel)
    self.dmListContent = Theme.create("Frame", {
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        ZIndex = 9,
    }, self.dmListScroll)
    Theme.pad(self.dmListContent, 4, 8, 14, 8)
    local dmLayout = Instance.new("UIListLayout")
    dmLayout.FillDirection = Enum.FillDirection.Vertical
    dmLayout.SortOrder = Enum.SortOrder.LayoutOrder
    dmLayout.Padding = UDim.new(0, 3)
    dmLayout.Parent = self.dmListContent
    self.dmListLayout = dmLayout
    dmLayout:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(function()
        self.dmListScroll.CanvasSize = UDim2.new(0, 0, 0, dmLayout.AbsoluteContentSize.Y + 24)
    end)

    self.dmConvHost = Theme.create("Frame", {
        Position = UDim2.new(0, 196, 0, 0),
        Size = UDim2.new(1, -196, 1, 0),
        BackgroundColor3 = C.bg,
        BorderSizePixel = 0,
        ZIndex = 8,
    }, tab)
    self.dmEmptyConv = Theme.create("Frame", {
        Size = UDim2.new(1, 0, 1, 0),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        Visible = false,
        ZIndex = 9,
    }, self.dmConvHost)
    self:bindText(Theme.label(self.dmEmptyConv, "", {
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.new(0.5, 0, 0.5, -48),
        Size = UDim2.new(1, -40, 0, 26),
        Font = F.bold,
        TextSize = 18,
        TextXAlignment = Enum.TextXAlignment.Center,
        ZIndex = 10,
    }), "dm_title")
    self:bindText(Theme.label(self.dmEmptyConv, "", {
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.new(0.5, 0, 0.5, -18),
        Size = UDim2.new(1, -50, 0, 20),
        TextSize = 13,
        TextColor3 = C.muted,
        TextXAlignment = Enum.TextXAlignment.Center,
        ZIndex = 10,
    }), "dm_empty_sub")
    local goFriends = self:bindText(Theme.button(self.dmEmptyConv, "", {
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.new(0.5, 0, 0.5, 24),
        Size = UDim2.new(0, 154, 0, 34),
        BackgroundColor3 = C.accent,
        TextColor3 = C.white,
        TextSize = 13,
        ZIndex = 10,
    }, 8), "open_friends")
    Theme.pad(goFriends, 0, 10, 0, 26)
    Theme.attachIcon(goFriends, "users", { size = 14, offset = 10, color = C.white })
    goFriends.MouseButton1Click:Connect(function()
        self:setTab("friends")
    end)
end

function App:buildGroupsTab()
    local tab = self.tabFrames.groups
    local listPanel = Theme.create("Frame", {
        Size = UDim2.new(0, 208, 1, 0),
        BackgroundColor3 = C.sidebar,
        BorderSizePixel = 0,
        ZIndex = 8,
    }, tab)
    Theme.create("Frame", {
        Position = UDim2.new(0, 207, 0, 0),
        Size = UDim2.new(0, 1, 1, 0),
        BackgroundColor3 = C.border,
        BorderSizePixel = 0,
        ZIndex = 9,
    }, listPanel)
    self:bindText(Theme.label(listPanel, "", {
        Position = UDim2.new(0, 14, 0, 17),
        Size = UDim2.new(0, 100, 0, 14),
        Font = F.semibold,
        TextSize = 10,
        TextColor3 = C.faint,
        ZIndex = 9,
    }), "groups_section")
    local createBtn = self:bindText(Theme.button(listPanel, "", {
        Name = "DermoCreateGroupButton",
        AnchorPoint = Vector2.new(1, 0),
        Position = UDim2.new(1, -10, 0, 10),
        Size = UDim2.new(0, 96, 0, 28),
        BackgroundColor3 = C.accent,
        TextColor3 = C.white,
        TextSize = 12,
        ZIndex = 9,
    }, 7), "create_group")
    self.groupCreateBtn = createBtn
    createBtn.MouseButton1Click:Connect(function()
        self:openGroupModal("create")
    end)
    self.groupsListHint = self:bindText(Theme.label(listPanel, "", {
        Position = UDim2.new(0, 14, 0, 56),
        Size = UDim2.new(1, -28, 0, 78),
        TextSize = 12,
        TextColor3 = C.muted,
        TextWrapped = true,
        TextYAlignment = Enum.TextYAlignment.Top,
        ZIndex = 9,
    }), "groups_empty_hint")
    self.groupsListScroll = Theme.create("ScrollingFrame", {
        Position = UDim2.new(0, 0, 0, 48),
        Size = UDim2.new(1, 0, 1, -48),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        CanvasSize = UDim2.new(0, 0, 0, 0),
        AutomaticCanvasSize = Enum.AutomaticSize.Y,
        ScrollingEnabled = true,
        ScrollBarThickness = 3,
        ScrollBarImageColor3 = C.accent,
        ScrollingDirection = Enum.ScrollingDirection.Y,
        ClipsDescendants = true,
        ZIndex = 9,
    }, listPanel)
    self.groupsListContent = Theme.create("Frame", {
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        ZIndex = 9,
    }, self.groupsListScroll)
    Theme.pad(self.groupsListContent, 4, 8, 14, 8)
    local groupsLayout = Instance.new("UIListLayout")
    groupsLayout.FillDirection = Enum.FillDirection.Vertical
    groupsLayout.SortOrder = Enum.SortOrder.LayoutOrder
    groupsLayout.Padding = UDim.new(0, 3)
    groupsLayout.Parent = self.groupsListContent
    self.groupsListLayout = groupsLayout
    groupsLayout:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(function()
        self.groupsListScroll.CanvasSize = UDim2.new(0, 0, 0, groupsLayout.AbsoluteContentSize.Y + 24)
    end)

    self.groupsConvHost = Theme.create("Frame", {
        Position = UDim2.new(0, 208, 0, 0),
        Size = UDim2.new(1, -208, 1, 0),
        BackgroundColor3 = C.bg,
        BorderSizePixel = 0,
        ZIndex = 8,
    }, tab)
    self.groupsEmptyConv = Theme.create("Frame", {
        Size = UDim2.new(1, 0, 1, 0),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        Visible = false,
        ZIndex = 9,
    }, self.groupsConvHost)
    self:bindText(Theme.label(self.groupsEmptyConv, "", {
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.new(0.5, 0, 0.5, -48),
        Size = UDim2.new(1, -40, 0, 26),
        Font = F.bold,
        TextSize = 18,
        TextXAlignment = Enum.TextXAlignment.Center,
        ZIndex = 10,
    }), "groups_title")
    self:bindText(Theme.label(self.groupsEmptyConv, "", {
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.new(0.5, 0, 0.5, -18),
        Size = UDim2.new(1, -50, 0, 20),
        TextSize = 13,
        TextColor3 = C.muted,
        TextXAlignment = Enum.TextXAlignment.Center,
        ZIndex = 10,
    }), "groups_empty_sub")
    local goCreate = self:bindText(Theme.button(self.groupsEmptyConv, "", {
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.new(0.5, 0, 0.5, 24),
        Size = UDim2.new(0, 168, 0, 34),
        BackgroundColor3 = C.accent,
        TextColor3 = C.white,
        TextSize = 13,
        ZIndex = 10,
    }, 8), "create_group_title")
    Theme.pad(goCreate, 0, 10, 0, 26)
    Theme.attachIcon(goCreate, "plus", { size = 14, offset = 11, color = C.white })
    goCreate.MouseButton1Click:Connect(function()
        self:openGroupModal("create")
    end)
end

function App:buildFriendsTab()
    local tab = self.tabFrames.friends
    local header = Theme.create("Frame", {
        Size = UDim2.new(1, 0, 0, 72),
        BackgroundColor3 = C.panel,
        BorderSizePixel = 0,
        ZIndex = 8,
    }, tab)
    self:bindText(Theme.label(header, "", {
        Position = UDim2.new(0, 20, 0, 12),
        Size = UDim2.new(1, -40, 0, 24),
        Font = F.bold,
        TextSize = 20,
        ZIndex = 9,
    }), "friends_title")
    self:bindText(Theme.label(header, "", {
        Position = UDim2.new(0, 20, 0, 40),
        Size = UDim2.new(1, -40, 0, 18),
        TextSize = 12,
        TextColor3 = C.muted,
        ZIndex = 9,
    }), "friends_subtitle")
    Theme.divider(header, { Position = UDim2.new(0, 0, 1, -1), ZIndex = 9 })

    self.friendInput = Theme.textbox(tab, Locale.t("friend_input_placeholder"), {
        Position = UDim2.new(0, 20, 0, 86),
        Size = UDim2.new(1, -176, 0, 38),
        ZIndex = 9,
    })
    self:bindText(self.friendInput, "friend_input_placeholder", "PlaceholderText")
    self.friendInput.FocusLost:Connect(function(enterPressed)
        if enterPressed then
            self:addFriendFromInput()
        end
    end)
    self.addFriendButton = self:bindText(Theme.button(tab, "", {
        AnchorPoint = Vector2.new(1, 0),
        Position = UDim2.new(1, -20, 0, 86),
        Size = UDim2.new(0, 140, 0, 38),
        BackgroundColor3 = C.accent,
        TextColor3 = C.white,
        TextSize = 13,
        ZIndex = 9,
    }, 8), "add")
    Theme.pad(self.addFriendButton, 0, 10, 0, 26)
    Theme.attachIcon(self.addFriendButton, "user-plus", { size = 14, offset = 10, color = C.white })
    self.addFriendButton.MouseButton1Click:Connect(function()
        self:addFriendFromInput()
    end)

    self.friendsCountLabel = Theme.label(tab, Locale.t("friends_count", { n = 0 }), {
        Position = UDim2.new(0, 20, 0, 136),
        Size = UDim2.new(1, -40, 0, 18),
        Font = F.semibold,
        TextSize = 12,
        TextColor3 = C.muted,
        ZIndex = 9,
    })

    self.friendsScroll = Theme.create("ScrollingFrame", {
        Position = UDim2.new(0, 0, 0, 160),
        Size = UDim2.new(1, 0, 1, -160),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        CanvasSize = UDim2.new(0, 0, 0, 0),
        AutomaticCanvasSize = Enum.AutomaticSize.Y,
        ScrollingEnabled = true,
        ScrollBarThickness = 4,
        ScrollBarImageColor3 = C.accent,
        ScrollingDirection = Enum.ScrollingDirection.Y,
        ClipsDescendants = true,
        ZIndex = 8,
    }, tab)
    self.friendsListContent = Theme.create("Frame", {
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        ZIndex = 8,
    }, self.friendsScroll)
    Theme.pad(self.friendsListContent, 2, 20, 24, 20)
    local layout = Instance.new("UIListLayout")
    layout.FillDirection = Enum.FillDirection.Vertical
    layout.SortOrder = Enum.SortOrder.LayoutOrder
    layout.Padding = UDim.new(0, 6)
    layout.Parent = self.friendsListContent
    self.friendsListLayout = layout
    layout:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(function()
        self.friendsScroll.CanvasSize = UDim2.new(0, 0, 0, layout.AbsoluteContentSize.Y + 30)
    end)
    self.friendsEmptyLabel = self:bindText(Theme.label(self.friendsScroll, "", {
        Position = UDim2.new(0, 0, 0, 36),
        Size = UDim2.new(1, 0, 0, 60),
        TextSize = 13,
        TextColor3 = C.muted,
        TextWrapped = true,
        TextXAlignment = Enum.TextXAlignment.Center,
        TextYAlignment = Enum.TextYAlignment.Top,
        ZIndex = 9,
    }), "friends_empty")
end

function App:buildSettingsTab()
    local tab = self.tabFrames.settings
    local header = Theme.create("Frame", {
        Size = UDim2.new(1, 0, 0, 72),
        BackgroundColor3 = C.panel,
        BorderSizePixel = 0,
        ZIndex = 8,
    }, tab)
    self:bindText(Theme.label(header, "", {
        Position = UDim2.new(0, 20, 0, 12),
        Size = UDim2.new(1, -40, 0, 24),
        Font = F.bold,
        TextSize = 20,
        ZIndex = 9,
    }), "settings_title")
    self:bindText(Theme.label(header, "", {
        Position = UDim2.new(0, 20, 0, 40),
        Size = UDim2.new(1, -40, 0, 18),
        TextSize = 12,
        TextColor3 = C.muted,
        ZIndex = 9,
    }), "settings_subtitle")
    Theme.divider(header, { Position = UDim2.new(0, 0, 1, -1), ZIndex = 9 })

    self.settingsScroll = Theme.create("ScrollingFrame", {
        Name = "DermoSettingsScroll",
        Position = UDim2.new(0, 0, 0, 72),
        Size = UDim2.new(1, 0, 1, -72),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        CanvasSize = UDim2.new(0, 0, 0, 0),
        AutomaticCanvasSize = Enum.AutomaticSize.Y,
        ScrollingEnabled = true,
        ScrollBarThickness = 5,
        ScrollBarImageColor3 = C.accent,
        ScrollBarImageTransparency = 0.15,
        ScrollingDirection = Enum.ScrollingDirection.Y,
        ClipsDescendants = true,
        ZIndex = 8,
    }, tab)
    local content = Theme.create("Frame", {
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        ZIndex = 8,
    }, self.settingsScroll)
    Theme.pad(content, 16, 22, 32, 22)
    local layout = Instance.new("UIListLayout")
    layout.FillDirection = Enum.FillDirection.Vertical
    layout.SortOrder = Enum.SortOrder.LayoutOrder
    layout.Padding = UDim.new(0, 14)
    layout.Parent = content
    self.settingsContent = content
    self.settingsLayout = layout
    local function updateSettingsCanvas()
        local height = layout.AbsoluteContentSize.Y + 56
        if height < 780 then
            height = 780
        end
        self.settingsScroll.CanvasSize = UDim2.new(0, 0, 0, height)
    end
    self.updateSettingsCanvas = updateSettingsCanvas
    layout:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(updateSettingsCanvas)

    local function makeCard(titleKey, iconName, height, order)
        local card = Theme.rounded(content, {
            Size = UDim2.new(1, 0, 0, height),
            BackgroundColor3 = C.panel,
            LayoutOrder = order,
            ZIndex = 9,
        }, 12)
        Theme.stroke(card, C.border, 1)
        Theme.gradient(card, Color3.fromRGB(32, 36, 56), Color3.fromRGB(22, 24, 36), 90)
        local tile = Theme.rounded(card, {
            Position = UDim2.new(0, 16, 0, 12),
            Size = UDim2.new(0, 28, 0, 28),
            BackgroundColor3 = C.accentDim,
            ZIndex = 10,
        }, 8)
        Theme.icon(tile, iconName, {
            Position = UDim2.new(0, 5, 0, 5),
            Size = UDim2.new(0, 18, 0, 18),
            ImageColor3 = C.accent,
            ZIndex = 11,
        })
        self:bindText(Theme.label(card, "", {
            Position = UDim2.new(0, 52, 0, 14),
            Size = UDim2.new(1, -68, 0, 24),
            Font = F.bold,
            TextSize = 15,
            ZIndex = 10,
        }), titleKey)
        return card
    end

    -- Server card
    local serverCard = makeCard("card_server", "wifi", 150, 1)
    self:bindText(Theme.label(serverCard, "", {
        Position = UDim2.new(0, 18, 0, 38),
        Size = UDim2.new(1, -36, 0, 30),
        TextSize = 11,
        TextColor3 = C.muted,
        TextWrapped = true,
        TextYAlignment = Enum.TextYAlignment.Top,
        ZIndex = 10,
    }), "server_desc")
    self.serverUrlBox = Theme.textbox(serverCard, "http://192.168.0.10:9876", {
        Position = UDim2.new(0, 18, 0, 76),
        Size = UDim2.new(1, -176, 0, 38),
        ZIndex = 10,
    })
    self.serverUrlBox.FocusLost:Connect(function(enterPressed)
        if enterPressed then
            self:applyServerUrl()
        end
    end)
    local connectBtn = self:bindText(Theme.button(serverCard, "", {
        AnchorPoint = Vector2.new(1, 0),
        Position = UDim2.new(1, -18, 0, 76),
        Size = UDim2.new(0, 140, 0, 38),
        BackgroundColor3 = C.accent,
        TextColor3 = C.white,
        TextSize = 13,
        ZIndex = 10,
    }, 8), "connect_btn")
    Theme.pad(connectBtn, 0, 10, 0, 28)
    Theme.attachIcon(connectBtn, "zap", { size = 14, offset = 11, color = C.white })
    connectBtn.MouseButton1Click:Connect(function()
        self:applyServerUrl()
    end)
    self.connStatusLabel = Theme.label(serverCard, Locale.t("status_connecting"), {
        Position = UDim2.new(0, 18, 0, 122),
        Size = UDim2.new(1, -36, 0, 18),
        TextSize = 11,
        TextColor3 = C.muted,
        TextTruncate = Enum.TextTruncate.AtEnd,
        ZIndex = 10,
    })

    -- Interface card
    local uiCard = makeCard("card_interface", "palette", 114, 2)
    self:bindText(Theme.label(uiCard, "", {
        Position = UDim2.new(0, 18, 0, 42),
        Size = UDim2.new(1, -100, 0, 20),
        Font = F.semibold,
        TextSize = 14,
        ZIndex = 10,
    }), "replace_title")
    self:bindText(Theme.label(uiCard, "", {
        Position = UDim2.new(0, 18, 0, 64),
        Size = UDim2.new(1, -100, 0, 36),
        TextSize = 11,
        TextColor3 = C.muted,
        TextWrapped = true,
        TextYAlignment = Enum.TextYAlignment.Top,
        ZIndex = 10,
    }), "replace_desc")
    self.replaceToggle = Theme.toggle(uiCard, self.config.replaceOriginal, function(value)
        self:setReplaceOriginal(value)
    end)
    self.replaceToggle.frame.Position = UDim2.new(1, -58, 0, 44)
    self.replaceToggle.frame.ZIndex = 11

    -- Language card
    local langCard = makeCard("card_language", "languages", 132, 3)
    self:bindText(Theme.label(langCard, "", {
        Position = UDim2.new(0, 18, 0, 40),
        Size = UDim2.new(1, -36, 0, 32),
        TextSize = 11,
        TextColor3 = C.muted,
        TextWrapped = true,
        TextYAlignment = Enum.TextYAlignment.Top,
        ZIndex = 10,
    }), "language_desc")
    self.langButtons = {}
    local function makeLangButton(lang, key, x)
        local btn = self:bindText(Theme.button(langCard, "", {
            Name = "DermoLang_" .. lang,
            Position = UDim2.new(0, x, 0, 82),
            Size = UDim2.new(0, 122, 0, 34),
            BackgroundColor3 = C.panel2,
            TextColor3 = C.muted,
            TextSize = 13,
            ZIndex = 10,
        }, 9), key)
        btn.MouseButton1Click:Connect(function()
            if Locale.get() ~= lang then
                self:setLanguage(lang)
            end
        end)
        self.langButtons[lang] = btn
    end
    makeLangButton("en", "lang_english", 18)
    makeLangButton("ru", "lang_russian", 148)
    self:refreshLanguageButtons()

    -- Autoexec card
    local autoexecCard = makeCard("card_autoexec", "terminal", 142, 4)
    self:bindText(Theme.label(autoexecCard, "", {
        Position = UDim2.new(0, 18, 0, 42),
        Size = UDim2.new(1, -100, 0, 20),
        Font = F.semibold,
        TextSize = 14,
        ZIndex = 10,
    }), "autoexec_title")
    self:bindText(Theme.label(autoexecCard, "", {
        Position = UDim2.new(0, 18, 0, 64),
        Size = UDim2.new(1, -100, 0, 36),
        TextSize = 11,
        TextColor3 = C.muted,
        TextWrapped = true,
        TextYAlignment = Enum.TextYAlignment.Top,
        ZIndex = 10,
    }), "autoexec_desc")
    self.autoexecToggle = Theme.toggle(autoexecCard, self.config.autoexec, function(value)
        self:setAutoexec(value)
    end)
    self.autoexecToggle.frame.Position = UDim2.new(1, -58, 0, 44)
    self.autoexecToggle.frame.ZIndex = 11
    self.autoexecStatusLabel = Theme.label(autoexecCard, Locale.t("autoexec_status_off"), {
        Position = UDim2.new(0, 18, 0, 110),
        Size = UDim2.new(1, -36, 0, 18),
        TextSize = 11,
        TextColor3 = C.muted,
        TextTruncate = Enum.TextTruncate.AtEnd,
        ZIndex = 10,
    })

    -- About card
    local aboutCard = makeCard("card_about", "info", 124, 5)
    self.aboutVersionLabel = Theme.label(aboutCard, "", {
        Position = UDim2.new(0, 18, 0, 44),
        Size = UDim2.new(1, -36, 0, 18),
        TextSize = 12,
        TextColor3 = C.muted,
        ZIndex = 10,
    })
    self.aboutAccountLabel = Theme.label(aboutCard, "", {
        Position = UDim2.new(0, 18, 0, 66),
        Size = UDim2.new(1, -36, 0, 18),
        TextSize = 12,
        TextColor3 = C.muted,
        TextTruncate = Enum.TextTruncate.AtEnd,
        ZIndex = 10,
    })
    self.aboutServerLabel = Theme.label(aboutCard, "", {
        Position = UDim2.new(0, 18, 0, 88),
        Size = UDim2.new(1, -36, 0, 18),
        TextSize = 12,
        TextColor3 = C.muted,
        TextTruncate = Enum.TextTruncate.AtEnd,
        ZIndex = 10,
    })
    Util.spawn(function()
        Util.wait(0.05)
        if self.settingsScroll then
            updateSettingsCanvas()
        end
    end)
end

function App:refreshLanguageButtons()
    if not self.langButtons then
        return
    end
    local current = Locale.get()
    for lang, btn in pairs(self.langButtons) do
        local active = lang == current
        btn.BackgroundColor3 = active and C.accent or C.panel2
        btn.TextColor3 = active and C.white or C.muted
    end
end

function App:buildOverlays()
    local profileCtx = {
        getSelfId = function()
            return self.state.self and self.state.self.id
        end,
        openDMWith = function(user)
            self:openDMWith(user)
        end,
        onFriendsUpdated = function(friends)
            self:setFriends(friends)
        end,
        toast = function(message, kind)
            self:toast(message, kind)
        end,
    }
    self.profile = Profile.new(self.root, profileCtx)

    self.modalLayer = Theme.create("Frame", {
        Size = UDim2.new(1, 0, 1, 0),
        BackgroundTransparency = 1,
        Visible = false,
        Active = false,
        ZIndex = 120,
    }, self.root)

    self.confirmLayer = Theme.create("Frame", {
        Size = UDim2.new(1, 0, 1, 0),
        BackgroundTransparency = 1,
        Visible = false,
        Active = false,
        ZIndex = 140,
    }, self.root)

    self.menuLayer = Theme.create("Frame", {
        Size = UDim2.new(1, 0, 1, 0),
        BackgroundTransparency = 1,
        Visible = false,
        Active = false,
        ZIndex = 160,
    }, self.root)

    self.toastLayer = Theme.create("Frame", {
        Size = UDim2.new(1, 0, 1, 0),
        BackgroundTransparency = 1,
        Active = false,
        ZIndex = 200,
    }, self.root)
    self.toastContainer = Theme.create("Frame", {
        AnchorPoint = Vector2.new(1, 1),
        Position = UDim2.new(1, -16, 1, -16),
        Size = UDim2.new(0, 330, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        ZIndex = 200,
    }, self.toastLayer)
    local toastLayout = Instance.new("UIListLayout")
    toastLayout.FillDirection = Enum.FillDirection.Vertical
    toastLayout.SortOrder = Enum.SortOrder.LayoutOrder
    toastLayout.Padding = UDim.new(0, 8)
    toastLayout.HorizontalAlignment = Enum.HorizontalAlignment.Right
    toastLayout.VerticalAlignment = Enum.VerticalAlignment.Bottom
    toastLayout.Parent = self.toastContainer
    self.toastLayout = toastLayout
end

function App:setupChatCtx()
    self.chatCtx = {
        state = self.state,
        getSelf = function()
            return self.state.self
        end,
        canLoad = function()
            return self.state.connected == true
        end,
        isUserOnline = function(userId)
            return self.state.onlineSet[tonumber(userId) or -1] == true
        end,
        openProfile = function(user)
            if type(user) == "table" and user.id then
                self.profile:open(user.id, user)
            end
        end,
        toast = function(message, kind)
            self:toast(message, kind)
        end,
        openMessageMenu = function(msg, chat)
            self:openMessageMenu(msg, chat)
        end,
        onChannelChanged = function(chat)
            self:updateChatHeader(chat)
        end,
        onChannelOpened = function(channel, messages)
            self:onChannelOpened(channel, messages)
        end,
        closeMenu = function()
            self:closeMenu()
        end,
        onJoinGame = function(meta, msg)
            self:joinGame(meta, msg)
        end,
        getGameInfo = function(placeId, callback)
            self:getGameInfo(placeId, callback)
        end,
        getTyping = function(channel)
            return (self.state.typing and self.state.typing[channel]) or {}
        end,
        getEmojis = function()
            return self.state.emojis or DEFAULT_EMOJIS
        end,
    }
end

function App:toast(message, kind)
    if not self.toastContainer then
        return
    end
    kind = kind or "info"
    local backgrounds = {
        error = C.redDim,
        success = Color3.fromRGB(31, 78, 56),
        info = C.panel2,
    }
    local frame = Theme.rounded(self.toastContainer, {
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundColor3 = backgrounds[kind] or C.panel2,
        ClipsDescendants = true,
        ZIndex = 201,
    }, 8)
    Theme.stroke(frame, kind == "error" and C.red or C.border, 1)
    Theme.pad(frame, 8, 12, 8, 12)
    local layout = Instance.new("UIListLayout")
    layout.FillDirection = Enum.FillDirection.Vertical
    layout.Parent = frame
    Theme.label(frame, tostring(message), {
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        TextWrapped = true,
        TextSize = 13,
        TextColor3 = C.text,
        TextYAlignment = Enum.TextYAlignment.Top,
        ZIndex = 202,
    })
    Util.spawn(function()
        Util.wait(4.5)
        if frame and frame.Parent then
            frame:Destroy()
        end
    end)
end

function App:updateUiScale()
    local sx, sy = 1280, 720
    pcall(function()
        local cam = workspace.CurrentCamera
        if cam and cam.ViewportSize then
            sx = tonumber(cam.ViewportSize.X) or sx
            sy = tonumber(cam.ViewportSize.Y) or sy
        end
    end)
    local scale = Util.clamp(math.min(sx / 820, sy / 610), 0.42, 1)
    if self.panelScale then
        self.panelScale.Scale = scale
    end
end

function App:setPanelVisible(visible)
    self.panelVisible = visible == true
    if self.panel then
        self.panel.Visible = self.panelVisible
    end
    if self.toggleButton then
        self.toggleButton.Visible = not self.panelVisible
    end
    if self.panelVisible then
        self:updateUiScale()
        self:updateChatHeader(self.chat)
        self:maybeMarkActiveRead()
    end
end

function App:setCoreGuiEnabledCompat(enabled)
    pcall(function()
        game:GetService("StarterGui"):SetCoreGuiEnabled(Enum.CoreGuiType.Chat, enabled)
    end)
end

function App:setTextChatWindowEnabled(enabled)
    pcall(function()
        local tcs = game:GetService("TextChatService")
        if tcs and tcs.ChatWindowConfiguration then
            tcs.ChatWindowConfiguration.Enabled = enabled
        end
    end)
end

function App:applyCoreChatVisibility()
    local replace = self.config.replaceOriginal == true
    if replace then
        self.coreHiddenGuis = self.coreHiddenGuis or {}
        self:setCoreGuiEnabledCompat(false)
        self:setTextChatWindowEnabled(false)
        pcall(function()
            local coreGui = game:GetService("CoreGui")
            for _, desc in ipairs(coreGui:GetDescendants()) do
                if desc:IsA("GuiObject") then
                    local name = desc.Name
                    if name == "ChatWindow" or name == "ChatButton" or name == "ChatFrame"
                        or name == "ChatContainer" or name == "Chat" then
                        desc.Visible = false
                        self.coreHiddenGuis[desc] = true
                    end
                end
            end
        end)
        if self.toggleButton then
            self.toggleButton.Position = UDim2.new(0, 12, 0, 10)
        end
    else
        self:setCoreGuiEnabledCompat(true)
        self:setTextChatWindowEnabled(true)
        if self.coreHiddenGuis then
            for gui in pairs(self.coreHiddenGuis) do
                pcall(function()
                    if gui and gui.Parent then
                        gui.Visible = true
                    end
                end)
            end
            self.coreHiddenGuis = {}
        end
        if self.toggleButton then
            self.toggleButton.Position = UDim2.new(0, 12, 0, 60)
        end
    end
end

function App:refreshNav()
    local active = self.state.activeTab
    for _, item in ipairs(NAV_ITEMS) do
        local nav = self.nav[item.id]
        if nav then
            local isActive = active == item.id
            nav.button.BackgroundTransparency = isActive and 0 or 1
            nav.button.BackgroundColor3 = C.panel2
            nav.bar.Visible = isActive
            nav.label.TextColor3 = isActive and C.text or C.muted
            if nav.icon then
                nav.icon.ImageColor3 = isActive and C.accent or C.muted
            end
        end
    end
end

function App:setTab(id)
    if not self.tabFrames[id] then
        return
    end
    local state = self.state
    local previousTab = state.activeTab
    local changed = previousTab ~= id
    local previousChannel = self.chat and self.chat.channel or nil
    state.activeTab = id
    if changed then
        self:closeMenu()
    end
    for key, frame in pairs(self.tabFrames) do
        frame.Visible = key == id
    end
    self:refreshNav()
    if id == "global" then
        self:mountChat(self.tabFrames.global, "global")
    elseif id == "dm" then
        self:refreshDMList()
        self:ensureDMSelection()
    elseif id == "groups" then
        self:refreshGroupsList()
        self:ensureGroupSelection()
    elseif id == "friends" then
        self:refreshFriendsList()
    elseif id == "settings" then
        self:refreshSettingsUI()
    end
    -- While a non-chat tab was open, live events were only counted as unread.
    -- Reload the active conversation from history when returning to it.
    if changed and (previousTab == "friends" or previousTab == "settings")
        and (id == "global" or id == "dm" or id == "groups") then
        local channel = self:currentChannel()
        if channel and self.chat and self.chat.channel == channel then
            -- A channel change already loaded fresh history in setChannel();
            -- only an already-open channel needs an explicit refresh.
            if previousChannel == channel then
                self.chat:reload()
            end
        end
    end
end

function App:mountChat(host, channel)
    if not self.chat then
        return
    end
    if self.chat.frame.Parent ~= host then
        self.chat.frame.Parent = host
        self.chat.frame.Position = UDim2.new(0, 0, 0, 0)
        self.chat.frame.Size = UDim2.new(1, 0, 1, 0)
    end
    self.chat.frame.Visible = true
    self.chat:setChannel(channel)
    self:updateChatHeader(self.chat)
end

function App:onlineCount()
    return #(self.state.online or {})
end

function App:updateChatHeader(chat)
    if not chat or not chat.channel then
        return
    end
    local state = self.state
    local channel = chat.channel
    local searchAction = {
        id = "search",
        icon = "search",
        iconSize = 15,
        width = 32,
        onClick = function()
            chat:toggleSearch()
        end,
    }
    if channel == "global" then
        chat:setHeader(
            '<font color="#F1F3F8"><b>' .. Locale.t("nav_global") .. '</b></font>',
            Locale.t("global_subtitle", { n = self:onlineCount() })
        )
        chat:setActions({
            searchAction,
            {
                id = "refresh",
                icon = "refresh-cw",
                iconSize = 15,
                width = 32,
                onClick = function()
                    chat:reload()
                end,
            },
        })
        return
    end
    if Util.startsWith(channel, "dm:") then
        local peer = state.selectedDM
        if not peer or dmChannel(state.self.id, peer.id) ~= channel then
            local parts = {}
            for part in channel:gmatch("[^:]+") do
                parts[#parts + 1] = tonumber(part)
            end
            local peerId = (parts[1] == tonumber(state.self.id)) and parts[2] or parts[1]
            peer = nil
            for _, f in ipairs(state.friends) do
                if tonumber(f.id) == tonumber(peerId) then
                    peer = f
                    break
                end
            end
            if not peer then
                peer = state.extraPeers[peerId] or { id = peerId, username = "user" .. tostring(peerId), displayName = "User " .. tostring(peerId) }
            end
        end
        local online = state.onlineSet[tonumber(peer.id)] == true
        local title
        if online then
            title = '<font color="#6EE7B7"><b>[D]</b></font> <font color="#F1F3F8"><b>'
                .. Markdown.escapeRich(peer.displayName or peer.username or "User") .. "</b></font>"
        else
            title = '<font color="#F1F3F8"><b>'
                .. Markdown.escapeRich(peer.displayName or peer.username or "User") .. "</b></font>"
        end
        local status = online
            and ('<font color="#4ADE80">' .. Locale.t("dm_status_online") .. "</font>")
            or ('<font color="#94A3B8">' .. Locale.t("dm_status_offline") .. "</font>")
        chat:setHeader(title, "@" .. Markdown.escapeRich(peer.username or "unknown") .. " · " .. status)
        chat:setActions({
            searchAction,
            {
                id = "profile",
                icon = "user-round",
                iconSize = 15,
                width = 32,
                onClick = function()
                    self:openProfile(peer)
                end,
            },
        })
        return
    end
    if Util.startsWith(channel, "group:") then
        local groupId = channel:sub(7)
        local group = nil
        for _, g in ipairs(state.groups) do
            if g.id == groupId then
                group = g
                break
            end
        end
        if not group then
            chat:setHeader(
                '<font color="#F1F3F8"><b>' .. Locale.t("header_group_fallback") .. '</b></font>',
                Locale.t("header_group_sub")
            )
            chat:setActions({ searchAction })
            return
        end
        local onlineMembers = 0
        for _, member in ipairs(group.members or {}) do
            if state.onlineSet[tonumber(member.id)] then
                onlineMembers = onlineMembers + 1
            end
        end
        local memberCount = #(group.members or {})
        chat:setHeader(
            '<font color="#F1F3F8"><b>' .. Markdown.escapeRich(group.name or Locale.t("group_default_name")) .. "</b></font>",
            Locale.t("group_header_sub", { n = memberCount, online = onlineMembers })
        )
        local isOwner = tonumber(group.ownerId) == tonumber(state.self.id)
        local actions = { searchAction }
        if isOwner then
            actions[#actions + 1] = {
                id = "edit",
                icon = "pencil",
                iconSize = 15,
                width = 32,
                onClick = function()
                    self:openGroupModal("edit", group)
                end,
            }
        end
        actions[#actions + 1] = {
            id = "leave",
            icon = isOwner and "trash-2" or "log-out",
            iconSize = 15,
            width = 32,
            danger = true,
            onClick = function()
                self:confirmLeaveGroup(group)
            end,
        }
        chat:setActions(actions)
    end
end

function App:dmPeers()
    local result = {}
    local seen = {}
    local state = self.state
    local function add(user, lastMessageAt)
        local id = type(user) == "table" and tonumber(user.id) or nil
        if not id or seen[id] then
            return
        end
        seen[id] = true
        result[#result + 1] = {
            id = id,
            username = user.username or ("user" .. tostring(id)),
            displayName = user.displayName or user.username or ("User " .. tostring(id)),
            lastMessageAt = tonumber(lastMessageAt or user.lastMessageAt or 0) or 0,
        }
    end
    for _, friend in ipairs(state.friends or {}) do
        add(friend)
    end
    local dms = {}
    for _, item in ipairs(state.dms or {}) do
        dms[#dms + 1] = item
    end
    table.sort(dms, function(a, b)
        return tonumber(a.lastMessageAt or 0) > tonumber(b.lastMessageAt or 0)
    end)
    for _, item in ipairs(dms) do
        add(item, item.lastMessageAt)
    end
    local extra = {}
    for _, item in pairs(state.extraPeers or {}) do
        if not seen[tonumber(item.id)] then
            extra[#extra + 1] = item
        end
    end
    table.sort(extra, function(a, b)
        return tonumber(a.id) < tonumber(b.id)
    end)
    for _, item in ipairs(extra) do
        add(item)
    end
    if state.selectedDM and not seen[tonumber(state.selectedDM.id)] then
        add(state.selectedDM)
    end
    return result
end

function App:refreshDMList()
    if not self.dmListContent then
        return
    end
    clearGuiChildren(self.dmListContent)
    local peers = self:dmPeers()
    self.dmListHint.Visible = #peers == 0
    local state = self.state
    local selfId = state.self and state.self.id or 0
    local selectedId = state.selectedDM and tonumber(state.selectedDM.id) or nil
    for index, peer in ipairs(peers) do
        local channel = dmChannel(selfId, peer.id)
        local selected = selectedId == tonumber(peer.id)
        local row = Theme.button(self.dmListContent, "", {
            Size = UDim2.new(1, 0, 0, 50),
            BackgroundColor3 = selected and C.accentDim or C.panel2,
            BackgroundTransparency = selected and 0 or 0.55,
            LayoutOrder = index,
            Text = "",
            AutoButtonColor = false,
            ZIndex = 9,
        }, 8)
        Theme.avatar(row, peer, 34, function()
            self:openDMWith(peer)
        end, {
            Position = UDim2.new(0, 8, 0, 8),
            ZIndex = 11,
        })
        local online = state.onlineSet[tonumber(peer.id)] == true
        Theme.label(row, richUserName(peer, online), {
            Position = UDim2.new(0, 50, 0, 6),
            Size = UDim2.new(1, -86, 0, 18),
            Font = F.semibold,
            TextSize = 13,
            RichText = true,
            TextTruncate = Enum.TextTruncate.AtEnd,
            ZIndex = 11,
        })
        Theme.label(row, "@" .. tostring(peer.username or "unknown"), {
            Position = UDim2.new(0, 50, 0, 25),
            Size = UDim2.new(1, -86, 0, 16),
            TextSize = 11,
            TextColor3 = online and Color3.fromRGB(110, 231, 183) or C.muted,
            TextTruncate = Enum.TextTruncate.AtEnd,
            ZIndex = 11,
        })
        local badge = Theme.badge(row, {
            AnchorPoint = Vector2.new(1, 0.5),
            Position = UDim2.new(1, -8, 0.5, 0),
            ZIndex = 12,
        })
        local pings = (state.pings.byChannel or {})[channel] or 0
        Theme.setBadge(badge, pings, C.red, false)
        row.MouseEnter:Connect(function()
            if not selected then
                row.BackgroundTransparency = 0.15
                row.BackgroundColor3 = C.hover
            end
        end)
        row.MouseLeave:Connect(function()
            if not selected then
                row.BackgroundTransparency = 0.55
                row.BackgroundColor3 = C.panel2
            end
        end)
        row.MouseButton1Click:Connect(function()
            self:openDMWith(peer)
        end)
    end
end

function App:openDMWith(user)
    if type(user) ~= "table" then
        return
    end
    local id = tonumber(user.id)
    if not id then
        return
    end
    local peer = listFind(self.state.friends, id) or listFind(self.state.dms, id)
    if not peer then
        peer = {
            id = id,
            username = user.username or ("user" .. tostring(id)),
            displayName = user.displayName or user.username or ("User " .. tostring(id)),
        }
        self.state.extraPeers[id] = peer
    else
        peer = {
            id = id,
            username = user.username or peer.username,
            displayName = user.displayName or peer.displayName,
        }
    end
    self.state.selectedDM = peer
    if self.state.activeTab ~= "dm" then
        self:setTab("dm")
    else
        self:refreshDMList()
        self:ensureDMSelection()
    end
end

function App:ensureDMSelection()
    local peers = self:dmPeers()
    local selected = nil
    if self.state.selectedDM then
        selected = listFind(peers, self.state.selectedDM.id)
    end
    if not selected then
        selected = peers[1]
    end
    if not selected then
        self.state.selectedDM = nil
        if self.chat and self.chat.frame.Parent == self.dmConvHost then
            self.chat.frame.Visible = false
        end
        self.dmEmptyConv.Visible = true
        return
    end
    self.state.selectedDM = selected
    self.dmEmptyConv.Visible = false
    self:mountChat(self.dmConvHost, dmChannel(self.state.self.id, selected.id))
end

function App:refreshGroupsList()
    if not self.groupsListContent then
        return
    end
    clearGuiChildren(self.groupsListContent)
    local groups = self.state.groups or {}
    self.groupsListHint.Visible = #groups == 0
    local state = self.state
    local selectedId = state.selectedGroupId
    for index, group in ipairs(groups) do
        local selected = selectedId == group.id
        local row = Theme.button(self.groupsListContent, "", {
            Size = UDim2.new(1, 0, 0, 56),
            BackgroundColor3 = selected and C.accentDim or C.panel2,
            BackgroundTransparency = selected and 0 or 0.55,
            LayoutOrder = index,
            Text = "",
            AutoButtonColor = false,
            ZIndex = 9,
        }, 8)
        local icon = Theme.rounded(row, {
            Position = UDim2.new(0, 8, 0, 9),
            Size = UDim2.new(0, 38, 0, 38),
            BackgroundColor3 = C.accent2,
            ZIndex = 10,
        }, 10)
        Theme.label(icon, tostring(group.name or "?"):sub(1, 1):upper(), {
            Size = UDim2.new(1, 0, 1, 0),
            Font = F.black,
            TextSize = 16,
            TextColor3 = C.white,
            TextXAlignment = Enum.TextXAlignment.Center,
            ZIndex = 11,
        })
        local onlineMembers = 0
        for _, member in ipairs(group.members or {}) do
            if state.onlineSet[tonumber(member.id)] then
                onlineMembers = onlineMembers + 1
            end
        end
        Theme.label(row, tostring(group.name or Locale.t("group_default_name")), {
            Position = UDim2.new(0, 54, 0, 8),
            Size = UDim2.new(1, -86, 0, 18),
            Font = F.semibold,
            TextSize = 13,
            TextTruncate = Enum.TextTruncate.AtEnd,
            ZIndex = 11,
        })
        Theme.label(row, Locale.t("group_members_short", { n = #(group.members or {}), online = onlineMembers }), {
            Position = UDim2.new(0, 54, 0, 28),
            Size = UDim2.new(1, -86, 0, 16),
            TextSize = 11,
            TextColor3 = onlineMembers > 0 and Color3.fromRGB(110, 231, 183) or C.muted,
            TextTruncate = Enum.TextTruncate.AtEnd,
            ZIndex = 11,
        })
        local badge = Theme.badge(row, {
            AnchorPoint = Vector2.new(1, 0.5),
            Position = UDim2.new(1, -8, 0.5, 0),
            ZIndex = 12,
        })
        local pings = (state.pings.byChannel or {})["group:" .. tostring(group.id)] or 0
        Theme.setBadge(badge, pings, C.red, false)
        row.MouseEnter:Connect(function()
            if not selected then
                row.BackgroundTransparency = 0.15
                row.BackgroundColor3 = C.hover
            end
        end)
        row.MouseLeave:Connect(function()
            if not selected then
                row.BackgroundTransparency = 0.55
                row.BackgroundColor3 = C.panel2
            end
        end)
        row.MouseButton1Click:Connect(function()
            self:openGroup(group)
        end)
    end
end

function App:openGroup(group)
    if type(group) ~= "table" or not group.id then
        return
    end
    self.state.selectedGroupId = group.id
    if self.state.activeTab ~= "groups" then
        self:setTab("groups")
    else
        self:refreshGroupsList()
        self:ensureGroupSelection()
    end
end

function App:ensureGroupSelection()
    local groups = self.state.groups or {}
    local selected = listFind(groups, self.state.selectedGroupId)
    if not selected then
        selected = groups[1]
    end
    if not selected then
        self.state.selectedGroupId = nil
        if self.chat and self.chat.frame.Parent == self.groupsConvHost then
            self.chat.frame.Visible = false
        end
        self.groupsEmptyConv.Visible = true
        return
    end
    self.state.selectedGroupId = selected.id
    self.groupsEmptyConv.Visible = false
    self:mountChat(self.groupsConvHost, "group:" .. tostring(selected.id))
end

function App:refreshFriendsList()
    if not self.friendsListContent then
        return
    end
    clearGuiChildren(self.friendsListContent)
    local friends = self.state.friends or {}
    self.friendsEmptyLabel.Visible = #friends == 0
    self.friendsCountLabel.Text = Locale.t("friends_count", { n = #friends })
    local state = self.state
    for index, friend in ipairs(friends) do
        local row = Theme.rounded(self.friendsListContent, {
            Size = UDim2.new(1, 0, 0, 62),
            BackgroundColor3 = C.panel,
            LayoutOrder = index,
            ZIndex = 9,
        }, 10)
        Theme.stroke(row, C.border, 1)
        Theme.avatar(row, friend, 38, function()
            self:openProfile(friend)
        end, {
            Position = UDim2.new(0, 12, 0, 12),
            ZIndex = 11,
        })
        local online = state.onlineSet[tonumber(friend.id)] == true
        local nameBtn = Theme.button(row, "", {
            Position = UDim2.new(0, 60, 0, 9),
            Size = UDim2.new(1, -304, 0, 21),
            BackgroundTransparency = 1,
            TextXAlignment = Enum.TextXAlignment.Left,
            RichText = true,
            Font = F.semibold,
            TextSize = 14,
            TextTruncate = Enum.TextTruncate.AtEnd,
            AutoButtonColor = false,
            ZIndex = 11,
        }, false)
        nameBtn.Text = richUserName(friend, online)
        nameBtn.MouseButton1Click:Connect(function()
            self:openProfile(friend)
        end)
        Theme.label(row, "@" .. tostring(friend.username or "unknown"), {
            Position = UDim2.new(0, 60, 0, 32),
            Size = UDim2.new(1, -304, 0, 18),
            TextSize = 12,
            TextColor3 = online and Color3.fromRGB(110, 231, 183) or C.muted,
            TextTruncate = Enum.TextTruncate.AtEnd,
            ZIndex = 11,
        })
        local dmBtn = Theme.iconButton(row, "message-square", {
            Name = "DermoFriendDM",
            AnchorPoint = Vector2.new(1, 0),
            Position = UDim2.new(1, -232, 0, 16),
            Size = UDim2.new(0, 32, 0, 30),
            BackgroundColor3 = C.accent,
            ZIndex = 11,
        }, function()
            self:openDMWith(friend)
        end, { iconSize = 15, radius = 8, iconColor = C.white, hoverColor = Color3.fromRGB(124, 138, 255) })
        local profileBtn = Theme.iconButton(row, "user-round", {
            Name = "DermoFriendProfile",
            AnchorPoint = Vector2.new(1, 0),
            Position = UDim2.new(1, -194, 0, 16),
            Size = UDim2.new(0, 32, 0, 30),
            ZIndex = 11,
        }, function()
            self:openProfile(friend)
        end, { iconSize = 15, radius = 8, hoverColor = C.hover })
        local removeBtn = Theme.iconButton(row, "trash-2", {
            Name = "DermoFriendRemove",
            AnchorPoint = Vector2.new(1, 0),
            Position = UDim2.new(1, -156, 0, 16),
            Size = UDim2.new(0, 32, 0, 30),
            BackgroundColor3 = C.redDim,
            ZIndex = 11,
        }, function()
            self:confirmRemoveFriend(friend)
        end, { iconSize = 15, radius = 8, iconColor = C.red, hoverColor = Color3.fromRGB(112, 44, 56) })
    end
end

function App:setFriends(friends)
    self.state.friends = friends or {}
    self:refreshFriendsList()
    self:refreshDMList()
    if self.state.activeTab == "dm" then
        self:ensureDMSelection()
    end
    self:updateChatHeader(self.chat)
    self:refreshBadges()
end

function App:addFriendFromInput()
    if self.addingFriend then
        return
    end
    local name = Util.trim(self.friendInput.Text or "")
    name = name:gsub("^@+", "")
    if name == "" then
        self:toast(Locale.t("enter_friend_name"), "error")
        return
    end
    if #name > 20 or not name:match("^[%w_]+$") then
        self:toast(Locale.t("invalid_friend_name"), "error")
        return
    end
    if not self.state.connected then
        self:toast(Locale.t("no_server_connection"), "error")
        return
    end
    self.addingFriend = true
    self.addFriendButton.Text = Locale.t("searching")
    self.addFriendButton.Active = false
    Util.spawn(function()
        local data, err = Net.addFriendByName(name)
        self.addingFriend = false
        self.addFriendButton.Text = Locale.t("add")
        self.addFriendButton.Active = true
        if data then
            self.friendInput.Text = ""
            self:setFriends(data.friends or self.state.friends)
            local target = data.friend or {}
            self:toast(Locale.t("friend_added", { name = tostring(target.displayName or target.username or name) }), "success")
        else
            self:toast(tostring(err or Locale.t("friend_add_failed")), "error")
        end
    end)
end

function App:confirmRemoveFriend(friend)
    if not friend then
        return
    end
    self:showConfirm(
        Locale.t("remove_friend_title"),
        Locale.t("remove_friend_msg", {
            name = tostring(friend.displayName or friend.username),
            username = tostring(friend.username or "unknown"),
        }),
        Locale.t("remove_btn"),
        function()
            Util.spawn(function()
                local data, err = Net.removeFriend(friend.id)
                if data then
                    self:setFriends(data.friends or self.state.friends)
                    self:toast(Locale.t("friend_removed", { name = tostring(friend.displayName or friend.username) }), "success")
                else
                    self:toast(tostring(err or Locale.t("friend_remove_failed")), "error")
                end
            end)
        end
    )
end

function App:openProfile(user)
    if type(user) == "table" and user.id then
        self.profile:open(user.id, user)
    end
end

function App:setupInteractions()
    local dragging = false
    local dragStart = nil
    local startPos = nil
    local uis = nil
    pcall(function()
        uis = game:GetService("UserInputService")
    end)
    if uis then
        self.sidebar.InputBegan:Connect(function(input)
            if input.UserInputType == Enum.UserInputType.MouseButton1 then
                dragging = true
                dragStart = input.Position
                startPos = self.panel.Position
            end
        end)
        uis.InputChanged:Connect(function(input)
            if dragging and input.UserInputType == Enum.UserInputType.MouseMovement and dragStart and startPos then
                local delta = input.Position - dragStart
                self.panel.Position = UDim2.new(
                    startPos.X.Scale,
                    startPos.X.Offset + delta.X,
                    startPos.Y.Scale,
                    startPos.Y.Offset + delta.Y
                )
            end
        end)
        uis.InputEnded:Connect(function(input)
            if input.UserInputType == Enum.UserInputType.MouseButton1 then
                dragging = false
                dragStart = nil
                startPos = nil
            end
        end)
    end
    pcall(function()
        local camera = workspace.CurrentCamera
        if camera then
            camera:GetPropertyChangedSignal("ViewportSize"):Connect(function()
                self:updateUiScale()
            end)
        end
    end)
end

function App:closeConfirm()
    if not self.confirmLayer then
        return
    end
    clearGuiChildren(self.confirmLayer)
    self.confirmLayer.Visible = false
    self.confirmLayer.Active = false
end

function App:showConfirm(title, message, confirmText, onConfirm)
    local layer = self.confirmLayer
    clearGuiChildren(layer)
    layer.Visible = true
    layer.Active = true

    local dim = Theme.button(layer, "", {
        Size = UDim2.new(1, 0, 1, 0),
        BackgroundColor3 = Color3.fromRGB(0, 0, 0),
        BackgroundTransparency = 0.45,
        AutoButtonColor = false,
        ZIndex = 1,
    }, false)
    dim.MouseButton1Click:Connect(function()
        self:closeConfirm()
    end)

    local card = Theme.rounded(layer, {
        Size = UDim2.new(0, 400, 0, 190),
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.new(0.5, 0, 0.5, 0),
        BackgroundColor3 = C.panel,
        ClipsDescendants = true,
        Active = true,
        ZIndex = 2,
    }, 14)
    Theme.stroke(card, C.border, 1)
    Theme.label(card, title or Locale.t("confirm"), {
        Position = UDim2.new(0, 22, 0, 18),
        Size = UDim2.new(1, -44, 0, 24),
        Font = F.bold,
        TextSize = 17,
        ZIndex = 3,
    })
    Theme.label(card, message or "", {
        Position = UDim2.new(0, 22, 0, 52),
        Size = UDim2.new(1, -44, 0, 62),
        TextSize = 13,
        TextColor3 = C.muted,
        TextWrapped = true,
        TextYAlignment = Enum.TextYAlignment.Top,
        ZIndex = 3,
    })
    local cancelBtn = Theme.button(card, Locale.t("cancel"), {
        AnchorPoint = Vector2.new(1, 1),
        Position = UDim2.new(1, -132, 1, -18),
        Size = UDim2.new(0, 104, 0, 34),
        BackgroundColor3 = C.panel2,
        TextSize = 13,
        ZIndex = 3,
    }, 8)
    cancelBtn.MouseButton1Click:Connect(function()
        self:closeConfirm()
    end)
    local confirmBtn = Theme.button(card, confirmText or Locale.t("confirm_btn"), {
        AnchorPoint = Vector2.new(1, 1),
        Position = UDim2.new(1, -22, 1, -18),
        Size = UDim2.new(0, 104, 0, 34),
        BackgroundColor3 = C.red,
        TextColor3 = C.white,
        TextSize = 12,
        ZIndex = 3,
    }, 8)
    confirmBtn.MouseButton1Click:Connect(function()
        self:closeConfirm()
        if onConfirm then
            onConfirm()
        end
    end)
end

function App:closeGroupModal()
    if not self.modalLayer then
        return
    end
    clearGuiChildren(self.modalLayer)
    self.modalLayer.Visible = false
    self.modalLayer.Active = false
    self.groupModalMode = nil
    self.groupModalEditingId = nil
    self.groupModal = nil
    self.groupModalBusy = false
end

function App:openGroupModal(mode, group)
    if mode == "edit" and (not group or not group.id) then
        return
    end
    local layer = self.modalLayer
    clearGuiChildren(layer)
    layer.Visible = true
    layer.Active = true
    self.groupModalMode = mode
    self.groupModalEditingId = group and group.id or nil
    self.groupModalBusy = false

    local dim = Theme.button(layer, "", {
        Size = UDim2.new(1, 0, 1, 0),
        BackgroundColor3 = Color3.fromRGB(0, 0, 0),
        BackgroundTransparency = 0.5,
        AutoButtonColor = false,
        ZIndex = 1,
    }, false)
    dim.MouseButton1Click:Connect(function()
        if not self.groupModalBusy then
            self:closeGroupModal()
        end
    end)

    local card = Theme.rounded(layer, {
        Size = UDim2.new(0, 470, 0, 550),
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.new(0.5, 0, 0.5, 0),
        BackgroundColor3 = C.panel,
        ClipsDescendants = true,
        Active = true,
        ZIndex = 2,
    }, 14)
    Theme.stroke(card, C.border, 1)

    Theme.label(card, mode == "edit" and Locale.t("edit_group_title") or Locale.t("new_group_title"), {
        Position = UDim2.new(0, 22, 0, 18),
        Size = UDim2.new(1, -70, 0, 26),
        Font = F.bold,
        TextSize = 18,
        ZIndex = 3,
    })
    local closeBtn = Theme.iconButton(card, "x", {
        Name = "DermoGroupModalClose",
        AnchorPoint = Vector2.new(1, 0),
        Position = UDim2.new(1, -12, 0, 12),
        Size = UDim2.new(0, 30, 0, 30),
        BackgroundTransparency = 1,
        ZIndex = 3,
    }, function()
        if not self.groupModalBusy then
            self:closeGroupModal()
        end
    end, { iconSize = 15, radius = 7, iconColor = C.muted, hoverColor = C.hover })

    Theme.label(card, Locale.t("name_label"), {
        Position = UDim2.new(0, 22, 0, 58),
        Size = UDim2.new(1, -44, 0, 16),
        TextSize = 12,
        TextColor3 = C.muted,
        ZIndex = 3,
    })
    local nameBox = Theme.textbox(card, Locale.t("name_placeholder"), {
        Position = UDim2.new(0, 22, 0, 78),
        Size = UDim2.new(1, -44, 0, 38),
        Text = group and group.name or "",
        ZIndex = 3,
    })
    Theme.label(card, Locale.t("members_label"), {
        Position = UDim2.new(0, 22, 0, 130),
        Size = UDim2.new(1, -44, 0, 16),
        TextSize = 12,
        TextColor3 = C.muted,
        ZIndex = 3,
    })

    local candidates = {}
    local seen = {}
    local selfId = tonumber(self.state.self.id) or 0
    for _, friend in ipairs(self.state.friends or {}) do
        local fid = tonumber(friend.id)
        if fid and fid ~= selfId and not seen[fid] then
            seen[fid] = true
            candidates[#candidates + 1] = {
                id = fid,
                username = friend.username,
                displayName = friend.displayName,
            }
        end
    end
    if group then
        for _, member in ipairs(group.members or {}) do
            local mid = tonumber(member.id)
            if mid and mid ~= selfId and not seen[mid] then
                seen[mid] = true
                candidates[#candidates + 1] = {
                    id = mid,
                    username = member.username,
                    displayName = member.displayName,
                    nonFriend = true,
                }
            end
        end
    end

    local selected = {}
    if group then
        for _, member in ipairs(group.members or {}) do
            local mid = tonumber(member.id)
            if mid and mid ~= selfId then
                selected[mid] = true
            end
        end
    end
    local selectedCount = 0
    for _ in pairs(selected) do
        selectedCount = selectedCount + 1
    end

    local scroll = Theme.create("ScrollingFrame", {
        Position = UDim2.new(0, 22, 0, 154),
        Size = UDim2.new(1, -44, 0, 300),
        BackgroundColor3 = C.input,
        BorderSizePixel = 0,
        CanvasSize = UDim2.new(0, 0, 0, 0),
        AutomaticCanvasSize = Enum.AutomaticSize.Y,
        ScrollingEnabled = true,
        ScrollBarThickness = 4,
        ScrollBarImageColor3 = C.accent,
        ScrollingDirection = Enum.ScrollingDirection.Y,
        ClipsDescendants = true,
        ZIndex = 3,
    }, card)
    Theme.corner(scroll, 10)
    local content = Theme.create("Frame", {
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        ZIndex = 4,
    }, scroll)
    Theme.pad(content, 6, 6, 6, 6)
    local scrollLayout = Instance.new("UIListLayout")
    scrollLayout.FillDirection = Enum.FillDirection.Vertical
    scrollLayout.SortOrder = Enum.SortOrder.LayoutOrder
    scrollLayout.Padding = UDim.new(0, 4)
    scrollLayout.Parent = content
    scrollLayout:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(function()
        scroll.CanvasSize = UDim2.new(0, 0, 0, scrollLayout.AbsoluteContentSize.Y + 16)
    end)

    local counter = Theme.label(card, "", {
        Position = UDim2.new(0, 22, 0, 466),
        Size = UDim2.new(1, -44, 0, 18),
        TextSize = 12,
        TextColor3 = C.muted,
        ZIndex = 3,
    })
    local function refreshCounter()
        local count = 0
        for _ in pairs(selected) do
            count = count + 1
        end
        selectedCount = count
        counter.Text = Locale.t("selected_count", { n = count })
        counter.TextColor3 = count >= 10 and C.orange or C.muted
    end

    local function renderCandidates()
        clearGuiChildren(content)
        if #candidates == 0 then
            local empty = Theme.label(content, Locale.t("no_friends_for_group"), {
                Size = UDim2.new(1, 0, 0, 56),
                TextSize = 12,
                TextColor3 = C.muted,
                TextWrapped = true,
                TextXAlignment = Enum.TextXAlignment.Center,
                ZIndex = 5,
            })
            empty.LayoutOrder = 1
            refreshCounter()
            return
        end
        for index, candidate in ipairs(candidates) do
            local isSelected = selected[candidate.id] == true
            local row = Theme.button(content, "", {
                Name = "DermoGroupCandidate_" .. tostring(candidate.id),
                Size = UDim2.new(1, 0, 0, 46),
                BackgroundColor3 = isSelected and C.accentDim or C.panel2,
                BackgroundTransparency = isSelected and 0 or 0.4,
                LayoutOrder = index,
                Text = "",
                AutoButtonColor = false,
                ZIndex = 5,
            }, 8)
            local box = Theme.rounded(row, {
                Position = UDim2.new(0, 10, 0, 12),
                Size = UDim2.new(0, 22, 0, 22),
                BackgroundColor3 = isSelected and C.accent or C.input,
                ZIndex = 6,
            }, 6)
            if isSelected then
                Theme.stroke(box, C.accent, 1)
                Theme.icon(box, "check", {
                    AnchorPoint = Vector2.new(0.5, 0.5),
                    Position = UDim2.new(0.5, 0, 0.5, 0),
                    Size = UDim2.new(0, 14, 0, 14),
                    ImageColor3 = C.white,
                    ZIndex = 7,
                })
            else
                Theme.stroke(box, C.border, 1)
            end
            Theme.label(row, tostring(candidate.displayName or candidate.username or "User"), {
                Position = UDim2.new(0, 42, 0, 5),
                Size = UDim2.new(1, -56, 0, 18),
                Font = F.semibold,
                TextSize = 13,
                TextTruncate = Enum.TextTruncate.AtEnd,
                ZIndex = 6,
            })
            local sub = "@" .. tostring(candidate.username or "unknown")
            if candidate.nonFriend then
                sub = sub .. " · " .. Locale.t("already_in_group")
            end
            Theme.label(row, sub, {
                Position = UDim2.new(0, 42, 0, 24),
                Size = UDim2.new(1, -56, 0, 15),
                TextSize = 11,
                TextColor3 = C.muted,
                TextTruncate = Enum.TextTruncate.AtEnd,
                ZIndex = 6,
            })
            local cid = candidate.id
            row.MouseButton1Click:Connect(function()
                if selected[cid] then
                    selected[cid] = nil
                else
                    if selectedCount >= 10 then
                        self:toast(Locale.t("group_members_toast"), "error")
                        return
                    end
                    selected[cid] = true
                end
                refreshCounter()
                renderCandidates()
            end)
        end
        refreshCounter()
    end
    renderCandidates()

    local cancelBtn = Theme.button(card, Locale.t("cancel"), {
        AnchorPoint = Vector2.new(1, 1),
        Position = UDim2.new(1, -156, 1, -16),
        Size = UDim2.new(0, 96, 0, 34),
        BackgroundColor3 = C.panel2,
        TextSize = 13,
        ZIndex = 3,
    }, 8)
    cancelBtn.MouseButton1Click:Connect(function()
        if not self.groupModalBusy then
            self:closeGroupModal()
        end
    end)
    local submitBtn = Theme.button(card, mode == "edit" and Locale.t("save") or Locale.t("create"), {
        AnchorPoint = Vector2.new(1, 1),
        Position = UDim2.new(1, -22, 1, -16),
        Size = UDim2.new(0, 122, 0, 34),
        BackgroundColor3 = C.accent,
        TextColor3 = C.white,
        TextSize = 13,
        ZIndex = 3,
    }, 8)
    submitBtn.MouseButton1Click:Connect(function()
        self:submitGroupModal()
    end)

    self.groupModal = {
        mode = mode,
        group = group,
        nameBox = nameBox,
        selected = selected,
        candidatesContent = content,
        submitBtn = submitBtn,
        cancelBtn = cancelBtn,
        closeBtn = closeBtn,
        dim = dim,
        counter = counter,
    }
end

function App:submitGroupModal()
    local modal = self.groupModal
    if not modal or self.groupModalBusy then
        return
    end
    local name = Util.trim(modal.nameBox.Text or "")
    if name == "" then
        self:toast(Locale.t("group_name_required"), "error")
        return
    end
    local ids = {}
    for id, on in pairs(modal.selected) do
        if on then
            ids[#ids + 1] = tonumber(id)
        end
    end
    table.sort(ids)
    if #ids > 10 then
        self:toast(Locale.t("group_members_limit"), "error")
        return
    end
    if not self.state.connected then
        self:toast(Locale.t("no_server_connection"), "error")
        return
    end
    self.groupModalBusy = true
    modal.submitBtn.Text = Locale.t("saving")
    modal.submitBtn.Active = false
    modal.submitBtn.BackgroundColor3 = C.panel2
    local mode = modal.mode
    local groupId = self.groupModalEditingId
    Util.spawn(function()
        local data, err
        if mode == "edit" then
            data, err = Net.updateGroup(groupId, name, ids)
        else
            data, err = Net.createGroup(name, ids)
        end
        if not self.groupModal or self.groupModal ~= modal then
            return
        end
        self.groupModalBusy = false
        if not data then
            modal.submitBtn.Text = mode == "edit" and Locale.t("save") or Locale.t("create")
            modal.submitBtn.Active = true
            modal.submitBtn.BackgroundColor3 = C.accent
            self:toast(tostring(err or Locale.t("group_save_failed")), "error")
            return
        end
        local created = data.group
        self:closeGroupModal()
        self.state.groups = data.groups or self.state.groups or {}
        if created and created.id then
            self.state.selectedGroupId = created.id
        end
        self:refreshGroupsList()
        if self.state.activeTab == "groups" then
            self:ensureGroupSelection()
        else
            self:setTab("groups")
        end
        self:updateChatHeader(self.chat)
        self:refreshBadges()
        self:toast(
            mode == "edit" and Locale.t("group_saved") or Locale.t("group_created", { name = name }),
            "success"
        )
    end)
end

function App:confirmLeaveGroup(group)
    if not group then
        return
    end
    local isOwner = tonumber(group.ownerId) == tonumber(self.state.self.id)
    local title = isOwner and Locale.t("delete_group_title") or Locale.t("leave_group_title")
    local message
    if isOwner then
        message = Locale.t("delete_group_msg", { name = tostring(group.name) })
    else
        message = Locale.t("leave_group_msg", { name = tostring(group.name) })
    end
    self:showConfirm(title, message, isOwner and Locale.t("delete_btn") or Locale.t("leave"), function()
        if not self.state.connected then
            self:toast(Locale.t("no_server_connection"), "error")
            return
        end
        Util.spawn(function()
            local data, err = Net.leaveGroup(group.id)
            if not data then
                self:toast(tostring(err or Locale.t("group_leave_failed")), "error")
                return
            end
            self.state.groups = data.groups or {}
            if self.state.selectedGroupId == group.id then
                self.state.selectedGroupId = nil
            end
            self:refreshGroupsList()
            if self.state.activeTab == "groups" then
                self:ensureGroupSelection()
            end
            self:updateChatHeader(self.chat)
            self:refreshBadges()
            self:toast(isOwner and Locale.t("group_deleted") or Locale.t("group_left"), "success")
        end)
    end)
end

function App:closeMenu()
    if not self.menuLayer then
        return
    end
    clearGuiChildren(self.menuLayer)
    self.menuLayer.Visible = false
    self.menuLayer.Active = false
end

function App:confirmDeleteMessage(msg, chat)
    if type(msg) ~= "table" or not msg.id or not chat then
        return
    end
    self:showConfirm(
        Locale.t("delete_message_title"),
        Locale.t("delete_message_msg"),
        Locale.t("delete_btn"),
        function()
            if not self.state.connected then
                self:toast(Locale.t("no_server_connection"), "error")
                return
            end
            Util.spawn(function()
                local data, err = Net.deleteMessage(msg.id)
                if not data then
                    self:toast(tostring(err or Locale.t("delete_failed")), "error")
                    return
                end
                if data.message then
                    chat:applyMessageDelete(data.message)
                else
                    chat:applyMessageDelete({ id = msg.id, deleted = true, text = "", reactions = {}, replyTo = nil })
                end
                self:toast(Locale.t("message_deleted"), "success")
            end)
        end
    )
end

function App:openMessageMenu(msg, chat)
    if type(msg) ~= "table" or not msg.id or not chat then
        return
    end
    self:closeMenu()
    local layer = self.menuLayer
    layer.Visible = true
    layer.Active = true

    local catch = Theme.button(layer, "", {
        Size = UDim2.new(1, 0, 1, 0),
        BackgroundTransparency = 1,
        AutoButtonColor = false,
        Text = "",
        ZIndex = 1,
    }, false)
    catch.MouseButton1Click:Connect(function()
        self:closeMenu()
    end)
    catch.MouseButton2Click:Connect(function()
        self:closeMenu()
    end)

    local vx, vy = 1280, 720
    pcall(function()
        local camera = workspace.CurrentCamera
        if camera and camera.ViewportSize then
            vx = tonumber(camera.ViewportSize.X) or vx
            vy = tonumber(camera.ViewportSize.Y) or vy
        end
    end)
    local mouse = Vector2.new(vx / 2, vy / 2)
    pcall(function()
        local uis = game:GetService("UserInputService")
        if uis and uis.GetMouseLocation then
            mouse = uis:GetMouseLocation()
        end
    end)

    local cardWidth = 228
    local card = Theme.rounded(layer, {
        Name = "DermoMessageMenu",
        Size = UDim2.new(0, cardWidth, 0, 132),
        Position = UDim2.new(0, 0, 0, 0),
        BackgroundColor3 = C.panel,
        ClipsDescendants = true,
        Active = true,
        ZIndex = 3,
    }, 12)
    Theme.stroke(card, C.borderHi, 1)

    local function positionCard(height)
        local x = Util.clamp(mouse.X + 6, 8, math.max(8, vx - cardWidth - 8))
        local y = Util.clamp(mouse.Y + 6, 8, math.max(8, vy - height - 8))
        card.Position = UDim2.new(0, x, 0, y)
    end

    local current = msg
    local renderMainPanel

    local function renderReactionsPanel()
        clearGuiChildren(card)
        local emojis = self.state.emojis or DEFAULT_EMOJIS
        local cols = 4
        local rows = math.max(1, math.ceil(#emojis / cols))
        local height = 48 + rows * 40 + 8
        card.Size = UDim2.new(0, cardWidth, 0, height)
        positionCard(height)
        local title = Theme.label(card, Locale.t("reactions"), {
            Position = UDim2.new(0, 44, 0, 8),
            Size = UDim2.new(1, -56, 0, 30),
            Font = F.bold,
            TextSize = 14,
            ZIndex = 5,
        })
        local back = Theme.iconButton(card, "chevron-left", {
            Name = "DermoMenuBack",
            Position = UDim2.new(0, 8, 0, 8),
            Size = UDim2.new(0, 28, 0, 30),
            BackgroundTransparency = 1,
            ZIndex = 5,
        }, function()
            renderMainPanel()
        end, { iconSize = 16, radius = 7, iconColor = C.muted, hoverColor = C.hover })
        for index, emoji in ipairs(emojis) do
            local col = (index - 1) % cols
            local row = math.floor((index - 1) / cols)
            local btn = Theme.button(card, emoji, {
                Position = UDim2.new(0, 12 + col * 51, 0, 44 + row * 40),
                Size = UDim2.new(0, 46, 0, 34),
                BackgroundColor3 = C.panel2,
                TextSize = 18,
                Font = F.regular,
                ZIndex = 5,
            }, 8)
            btn.MouseEnter:Connect(function()
                btn.BackgroundColor3 = C.hover
            end)
            btn.MouseLeave:Connect(function()
                btn.BackgroundColor3 = C.panel2
            end)
            btn.MouseButton1Click:Connect(function()
                local emojiValue = emoji
                self:closeMenu()
                chat:toggleReaction(current, emojiValue)
            end)
        end
    end

    renderMainPanel = function()
        clearGuiChildren(card)
        local items = {}
        local selfUser = self.state.self
        local isOwn = selfUser and current.author and tonumber(current.author.id) == tonumber(selfUser.id)
        if not current.deleted then
            items[#items + 1] = {
                text = Locale.t("reactions"),
                icon = "smile",
                hint = "chevron-right",
                onClick = function()
                    renderReactionsPanel()
                end,
            }
            items[#items + 1] = {
                text = Locale.t("reply"),
                icon = "reply",
                onClick = function()
                    self:closeMenu()
                    chat:beginReply(current)
                end,
            }
            if type(current.text) == "string" and current.text ~= "" then
                items[#items + 1] = {
                    text = Locale.t("copy_text"),
                    icon = "copy",
                    onClick = function()
                        self:closeMenu()
                        Util.setClipboard(current.text)
                        self:toast(Locale.t("copy_done"), "info")
                    end,
                }
            end
            if isOwn then
                items[#items + 1] = {
                    text = Locale.t("edit"),
                    icon = "square-pen",
                    onClick = function()
                        self:closeMenu()
                        chat:beginEdit(current)
                    end,
                }
            end
        end
        if current.author and current.author.id then
            items[#items + 1] = {
                text = Locale.t("profile_author"),
                icon = "user-round",
                onClick = function()
                    local author = current.author
                    self:closeMenu()
                    self:openProfile(author)
                end,
            }
        end
        if isOwn and not current.deleted then
            items[#items + 1] = {
                text = Locale.t("delete_message"),
                icon = "trash-2",
                danger = true,
                onClick = function()
                    self:closeMenu()
                    self:confirmDeleteMessage(current, chat)
                end,
            }
        end
        local height = 16 + #items * 42
        if height < 68 then
            height = 68
        end
        card.Size = UDim2.new(0, cardWidth, 0, height)
        positionCard(height)
        for index, item in ipairs(items) do
            local btn = Theme.button(card, "", {
                Name = "DermoMenu_" .. tostring(item.icon),
                Position = UDim2.new(0, 8, 0, 8 + (index - 1) * 42),
                Size = UDim2.new(1, -16, 0, 38),
                BackgroundColor3 = C.panel2,
                BackgroundTransparency = 0.45,
                Text = "",
                AutoButtonColor = false,
                ZIndex = 5,
            }, 8)
            Theme.icon(btn, item.icon, {
                Position = UDim2.new(0, 12, 0, 11),
                Size = UDim2.new(0, 16, 0, 16),
                ImageColor3 = item.danger and C.red or C.muted,
                ZIndex = 6,
            })
            Theme.label(btn, item.text, {
                Position = UDim2.new(0, 38, 0, 0),
                Size = UDim2.new(1, -66, 1, 0),
                Font = F.semibold,
                TextSize = 13,
                TextColor3 = item.danger and C.red or C.text,
                ZIndex = 6,
            })
            if item.hint then
                Theme.icon(btn, item.hint, {
                    AnchorPoint = Vector2.new(1, 0.5),
                    Position = UDim2.new(1, -10, 0.5, 0),
                    Size = UDim2.new(0, 14, 0, 14),
                    ImageColor3 = C.muted,
                    ZIndex = 6,
                })
            end
            btn.MouseEnter:Connect(function()
                btn.BackgroundTransparency = 0
                btn.BackgroundColor3 = C.hover
            end)
            btn.MouseLeave:Connect(function()
                btn.BackgroundTransparency = 0.45
                btn.BackgroundColor3 = C.panel2
            end)
            btn.MouseButton1Click:Connect(item.onClick)
        end
    end
    renderMainPanel()
end

function App:getGameInfo(placeId, callback)
    placeId = tonumber(placeId)
    if not placeId or placeId < 1 then
        callback(nil)
        return
    end
    local cached = self.state.gameCache[placeId]
    if cached then
        callback(cached)
        return
    end
    self.state.gameWaiters = self.state.gameWaiters or {}
    local waiters = self.state.gameWaiters[placeId]
    if waiters then
        waiters[#waiters + 1] = callback
        return
    end
    waiters = { callback }
    self.state.gameWaiters[placeId] = waiters
    Util.spawn(function()
        local data = nil
        if self.state.connected then
            data = Net.gameInfo(placeId)
        end
        local info = data and data.game or nil
        if info then
            self.state.gameCache[placeId] = info
        end
        local currentWaiters = self.state.gameWaiters[placeId] or {}
        self.state.gameWaiters[placeId] = nil
        for _, fn in ipairs(currentWaiters) do
            pcall(fn, info)
        end
        if type(self.state.gameWaiters[placeId]) == "table" then
            -- New callers arrived while we were notifying; serve them as well.
            local late = self.state.gameWaiters[placeId]
            self.state.gameWaiters[placeId] = nil
            if info then
                self.state.gameCache[placeId] = info
            end
            for _, fn in ipairs(late) do
                pcall(fn, info)
            end
        end
    end)
end

function App:joinGame(meta, msg)
    local placeId = tonumber(meta and meta.placeId) or 0
    if placeId < 1 then
        self:toast(Locale.t("teleport_no_place"), "error")
        return
    end
    local jobId = tostring(meta and meta.jobId or "")
    local player = self.player
    if not player then
        pcall(function()
            player = game:GetService("Players").LocalPlayer
        end)
    end
    if not player then
        self:toast(Locale.t("teleport_no_player"), "error")
        return
    end
    local teleport = nil
    pcall(function()
        teleport = game:GetService("TeleportService")
    end)
    if not teleport then
        self:toast(Locale.t("teleport_no_service"), "error")
        return
    end
    if jobId ~= "" and teleport.TeleportToPlaceInstance then
        local ok, err = pcall(function()
            teleport:TeleportToPlaceInstance(placeId, jobId, player)
        end)
        if ok then
            self:toast(Locale.t("teleporting"), "success")
            return
        end
        self.lastTeleportError = tostring(err)
    end
    local ok, err = pcall(function()
        teleport:Teleport(placeId, player)
    end)
    if ok then
        self:toast(Locale.t("teleporting_to", { id = tostring(placeId) }), "success")
    else
        self:toast(
            Locale.t("teleport_failed", { err = tostring(err or self.lastTeleportError or Locale.t("error_unknown")) }),
            "error"
        )
    end
end

-- Settings and state -----------------------------------------------------------
function App:persistConfig()
    local ok, err = Util.saveConfig(self.config)
    if not ok then
        self:toast(Locale.t("settings_save_failed", { err = tostring(err or Locale.t("error_unknown")) }), "error")
    end
    return ok
end

function App:refreshSelfProfile()
    local selfUser = self.state.self or {}
    if self.selfNameLabel then
        self.selfNameLabel.Text = tostring(selfUser.displayName or selfUser.username or "Player")
    end
    if self.selfUsernameLabel then
        self.selfUsernameLabel.Text = "@" .. tostring(selfUser.username or "player")
        self.selfUsernameLabel.TextColor3 = self.state.connected and C.green or C.muted
    end
end

function App:updateConnectionUI()
    local state = self.state
    if self.onlineCountLabel then
        if state.connected then
            self.onlineCountLabel.Text = Locale.t("online_in_dermo", { n = self:onlineCount() })
            self.onlineCountLabel.TextColor3 = C.green
        else
            self.onlineCountLabel.Text = state.connectionLabel or Locale.t("connecting")
            self.onlineCountLabel.TextColor3 = C.muted
        end
    end
    if self.connStatusLabel then
        if state.connected then
            self.connStatusLabel.Text = Locale.t("status_connected", { url = tostring(self.config.serverUrl) })
            self.connStatusLabel.TextColor3 = C.green
        else
            local err = self.lastConnectError
            self.connStatusLabel.Text = Locale.t("status_disconnected", {
                state = tostring(state.connectionLabel or Locale.t("no_connection")),
            }) .. (err and (" · " .. tostring(err)) or "")
            self.connStatusLabel.TextColor3 = C.red
        end
    end
    if self.aboutServerLabel then
        self.aboutServerLabel.Text = Locale.t("about_server", {
            url = tostring(self.config.serverUrl),
            state = state.connected and Locale.t("server_state_connected") or Locale.t("server_state_offline"),
        })
    end
    if self.aboutAccountLabel then
        self.aboutAccountLabel.Text = Locale.t("about_account", {
            username = tostring(state.self.username or "player"),
            id = tostring(state.self.id or 0),
        })
    end
    self:refreshSelfProfile()
end

function App:refreshSettingsUI()
    if self.serverUrlBox then
        self.serverUrlBox.Text = self.config.serverUrl
    end
    if self.replaceToggle then
        self.replaceToggle:set(self.config.replaceOriginal == true)
    end
    if self.autoexecToggle then
        self.autoexecToggle:set(self.config.autoexec == true)
    end
    if self.autoexecStatusLabel then
        if self.config.autoexec then
            local path = self.config.autoexecPath
            if type(path) ~= "string" or path == "" then
                path = "autoexec/DermoChat.lua"
            end
            self.autoexecStatusLabel.Text = Locale.t("autoexec_status_on", { path = path })
            self.autoexecStatusLabel.TextColor3 = C.green
        else
            self.autoexecStatusLabel.Text = Locale.t("autoexec_status_off")
            self.autoexecStatusLabel.TextColor3 = C.muted
        end
    end
    if self.aboutVersionLabel then
        self.aboutVersionLabel.Text = Locale.t("about_version", {
            v = VERSION,
            server = self.state.serverVersion
                and Locale.t("server_version_suffix", { v = tostring(self.state.serverVersion) }) or "",
        })
    end
    self:refreshLanguageButtons()
    if self.updateSettingsCanvas then
        self.updateSettingsCanvas()
    end
    self:updateConnectionUI()
end

function App:setReplaceOriginal(value)
    self.config.replaceOriginal = value == true
    self:persistConfig()
    self:applyCoreChatVisibility()
    if self.replaceToggle then
        self.replaceToggle:set(self.config.replaceOriginal)
    end
    self:toast(self.config.replaceOriginal and Locale.t("replace_on") or Locale.t("replace_off"), "info")
end

function App:setAutoexec(enabled)
    if enabled then
        local path, err = Net.installAutoexec(self.config.serverUrl)
        if path then
            self.config.autoexec = true
            self.config.autoexecPath = path
            self:persistConfig()
            if self.autoexecToggle then
                self.autoexecToggle:set(true)
            end
            if self.autoexecStatusLabel then
                self.autoexecStatusLabel.Text = Locale.t("autoexec_status_on", { path = path })
                self.autoexecStatusLabel.TextColor3 = C.green
            end
            self:toast(Locale.t("autoexec_installed", { path = path }), "success")
        else
            self.config.autoexec = false
            self.config.autoexecPath = ""
            self:persistConfig()
            if self.autoexecToggle then
                self.autoexecToggle:set(false)
            end
            local reason = tostring(err or Locale.t("autoexec_unavailable"))
            if self.autoexecStatusLabel then
                self.autoexecStatusLabel.Text = Locale.t("autoexec_status_error", { err = reason })
                self.autoexecStatusLabel.TextColor3 = C.red
            end
            self:toast(Locale.t("autoexec_failed", { err = reason }), "error")
        end
    else
        local ok, err = Net.removeAutoexec(self.config.autoexecPath)
        if not ok then
            if self.autoexecToggle then
                self.autoexecToggle:set(true)
            end
            self:toast(Locale.t("autoexec_remove_failed", { err = tostring(err or Locale.t("error_unknown")) }), "error")
            return
        end
        self.config.autoexec = false
        self.config.autoexecPath = ""
        self:persistConfig()
        if self.autoexecToggle then
            self.autoexecToggle:set(false)
        end
        if self.autoexecStatusLabel then
            self.autoexecStatusLabel.Text = Locale.t("autoexec_status_off")
            self.autoexecStatusLabel.TextColor3 = C.muted
        end
        self:toast(Locale.t("autoexec_removed"), "info")
    end
end

function App:applyServerUrl()
    local url = Util.trim(self.serverUrlBox.Text or "")
    url = url:gsub("/+$", "")
    if url == "" or not (url:match("^https?://[%w%.%-%_]+") or url:match("^https?://%[")) then
        self:toast(Locale.t("enter_valid_url"), "error")
        self.serverUrlBox.Text = self.config.serverUrl
        return
    end
    if url == self.config.serverUrl and (self.state.connected or self.state.connecting) then
        self:toast(Locale.t("same_url"), "info")
        return
    end
    self.config.serverUrl = url
    self:persistConfig()
    if self.config.autoexec then
        local path, err = Net.installAutoexec(self.config.serverUrl)
        if path then
            self.config.autoexecPath = path
            self:persistConfig()
        else
            self:toast(Locale.t("autoexec_update_failed", { err = tostring(err or Locale.t("error_unknown")) }), "error")
        end
    end
    self:refreshSettingsUI()
    self:toast(Locale.t("connecting_to", { url = self.config.serverUrl }), "info")
    self:connectServer("manual")
end

-- Badges and state application -------------------------------------------------
local function pingsSignature(pings)
    local by = type(pings) == "table" and pings.byChannel or {}
    local keys = {}
    for channel, count in pairs(by) do
        if (tonumber(count) or 0) > 0 then
            keys[#keys + 1] = tostring(channel) .. "=" .. tostring(count)
        end
    end
    table.sort(keys)
    return table.concat(keys, ";")
end

function App:refreshBadges()
    local state = self.state
    local byChannel = state.pings and state.pings.byChannel or {}
    local globalCount = tonumber(byChannel["global"]) or 0
    local dmCount = 0
    local groupsCount = 0
    for channel, count in pairs(byChannel) do
        count = tonumber(count) or 0
        if Util.startsWith(channel, "dm:") then
            dmCount = dmCount + count
        elseif Util.startsWith(channel, "group:") then
            groupsCount = groupsCount + count
        end
    end
    local function applyNav(id, count)
        local nav = self.nav and self.nav[id]
        if nav and nav.badge then
            Theme.setBadge(nav.badge, count, C.red, false)
        end
    end
    applyNav("global", globalCount)
    applyNav("dm", dmCount)
    applyNav("groups", groupsCount)
end

function App:applyPings(pings)
    local signature = pingsSignature(pings)
    self.state.pings = pings or { total = 0, byChannel = {} }
    if not self.state.pings.byChannel then
        self.state.pings.byChannel = {}
    end
    self.state.pings.total = tonumber(self.state.pings.total) or 0
    self:refreshBadges()
    if signature ~= self.lastPingsSig then
        self.lastPingsSig = signature
        if self.dmListContent then
            self:refreshDMList()
        end
        if self.groupsListContent then
            self:refreshGroupsList()
        end
    end
end

function App:applyOnline(online, sameServer)
    local signature = onlineSignature(online)
    self.state.sameServer = sameServer or {}
    self.state.sameServerSet = {}
    for _, id in ipairs(sameServer or {}) do
        local uid = tonumber(id)
        if uid then
            self.state.sameServerSet[uid] = true
        end
    end
    if signature == self.lastOnlineSig then
        return
    end
    self.lastOnlineSig = signature
    self.state.online = online or {}
    self.state.onlineSet = {}
    for _, id in ipairs(self.state.online) do
        local uid = tonumber(id)
        if uid then
            self.state.onlineSet[uid] = true
        end
    end
    if self.chat then
        self.chat:refreshRows()
    end
    self:refreshDMList()
    self:refreshGroupsList()
    self:refreshFriendsList()
    self:updateChatHeader(self.chat)
    self:updateConnectionUI()
end

function App:applyRoster(data)
    local state = self.state
    if data.friends ~= nil then
        state.friends = data.friends
    end
    if data.groups ~= nil then
        state.groups = data.groups
    end
    if data.dms ~= nil then
        state.dms = data.dms
    end
    if state.selectedGroupId and not listFind(state.groups, state.selectedGroupId) then
        state.selectedGroupId = nil
    end
    local signature = rosterSignature(state.friends, state.groups, state.dms)
    if signature == self.lastRosterSig then
        return
    end
    self.lastRosterSig = signature
    self:refreshFriendsList()
    self:refreshDMList()
    self:refreshGroupsList()
    if state.activeTab == "dm" then
        self:ensureDMSelection()
    elseif state.activeTab == "groups" then
        self:ensureGroupSelection()
    end
    self:refreshBadges()
    self:updateChatHeader(self.chat)
end

function App:currentChannel()
    local state = self.state
    if state.activeTab == "global" then
        return "global"
    end
    if state.activeTab == "dm" and state.selectedDM then
        return dmChannel(state.self.id, state.selectedDM.id)
    end
    if state.activeTab == "groups" and state.selectedGroupId then
        return "group:" .. tostring(state.selectedGroupId)
    end
    return nil
end

function App:onChannelOpened(channel, messages)
    if not channel then
        return
    end
    self.state.unread[channel] = 0
    if self.panelVisible and self:currentChannel() == channel then
        self:markRead(channel)
        if self.chat and self.chat.loaded then
            self:updateChatHeader(self.chat)
        end
    end
end

function App:markRead(channel)
    if not channel or not self.state.connected then
        return
    end
    if self.readBusy[channel] then
        self.readQueued[channel] = true
        return
    end
    local pendingPing = ((self.state.pings.byChannel or {})[channel] or 0) > 0
    local pendingUnread = (self.state.unread[channel] or 0) > 0
    self.state.unread[channel] = 0
    if not pendingPing and not pendingUnread then
        return
    end
    local attempt = self.connectAttempt
    self.readBusy[channel] = true
    Util.spawn(function()
        local data = Net.markPingsRead(channel)
        self.readBusy[channel] = nil
        if attempt ~= self.connectAttempt then
            self.readQueued[channel] = nil
            return
        end
        if data and data.pings then
            self:applyPings(data.pings)
        end
        if self.readQueued[channel] then
            self.readQueued[channel] = nil
            if self.panelVisible and self:currentChannel() == channel then
                self:markRead(channel)
            end
        end
    end)
end

function App:maybeMarkActiveRead()
    if not self.state.connected or not self.panelVisible then
        return
    end
    local channel = self:currentChannel()
    if not channel then
        return
    end
    local pings = (self.state.pings.byChannel or {})[channel] or 0
    if pings > 0 or (self.state.unread[channel] or 0) > 0 then
        self:markRead(channel)
    end
end

function App:handleEvent(ev)
    if type(ev) ~= "table" then
        return
    end
    local channel = ev.channel
    if not channel then
        return
    end
    local current = self:currentChannel()
    if current and channel == current and self.chat and self.chat.channel == channel then
        self.chat:handleEvent(ev)
    elseif ev.type == "message" then
        self.state.unread[channel] = (self.state.unread[channel] or 0) + 1
    end
end

-- Networking -------------------------------------------------------------------
function App:updateOnlineCountLabel()
    if self.onlineCountLabel then
        if self.state.connected then
            self.onlineCountLabel.Text = Locale.t("online_in_dermo", { n = self:onlineCount() })
        else
            self.onlineCountLabel.Text = self.state.connectionLabel or Locale.t("connecting")
        end
    end
end

function App:applyTyping(list)
    local grouped = {}
    for _, item in ipairs(list or {}) do
        if type(item) == "table" and type(item.channel) == "string" then
            local channel = item.channel
            local bucket = grouped[channel]
            if not bucket then
                bucket = {}
                grouped[channel] = bucket
            end
            bucket[#bucket + 1] = item
        end
    end
    self.state.typing = grouped
    if self.chat and self.chat.channel then
        self.chat:updateTyping(grouped[self.chat.channel] or {})
    end
end

function App:handleConnectionLost(reason)
    if not self.state.connected then
        return
    end
    self.state.connected = false
    self.state.connecting = true
    self.state.connectionLabel = Locale.t("reconnecting")
    self.lastConnectError = reason
    self.state.typing = {}
    Net.setToken(nil)
    if self.chat then
        self.chat:setComposerEnabled(false)
        self.chat:updateTyping({})
        self.chat:showOverlay(Locale.t("connection_lost"))
    end
    self:updateConnectionUI()
    self:connectServer("reconnect")
end

function App:connectServer(reason)
    if not self.running then
        return
    end
    self.connectAttempt = self.connectAttempt + 1
    local attempt = self.connectAttempt
    local state = self.state
    state.connected = false
    state.connecting = true
    state.connectionLabel = Locale.t("connecting")
    self.pollInFlight = false
    self.lastConnectError = nil
    self.readBusy = {}
    self.readQueued = {}
    state.typing = {}
    Net.setBase(self.config.serverUrl)
    Net.setToken(nil)
    if self.chat then
        self.chat:setComposerEnabled(false)
        self.chat:updateTyping({})
        if self.chat.channel and not self.chat.loaded then
            self.chat:showOverlay(Locale.t("connecting_server"))
        end
    end
    self:updateConnectionUI()
    Util.spawn(function()
        while self.running and attempt == self.connectAttempt do
            local join, joinErr = Net.join({
                userId = tonumber(state.self.id) or 0,
                username = tostring(state.self.username or "Player"),
                displayName = tostring(state.self.displayName or state.self.username or "Player"),
                placeId = self.placeId,
                jobId = self.jobId,
                timezone = self.tz,
            })
            if not self.running or attempt ~= self.connectAttempt then
                return
            end
            if join and join.token then
                Net.setToken(join.token)
                local boot, bootErr = Net.bootstrap()
                if not self.running or attempt ~= self.connectAttempt then
                    return
                end
                if boot then
                    state.connected = true
                    state.connecting = false
                    state.connectionLabel = Locale.t("connected")
                    state.connectedAt = Util.nowMs()
                    state.self = boot.self or join.self or state.self
                    state.serverVersion = join.version or boot.version or state.serverVersion
                    local emojis = boot.emojis or join.emojis
                    if type(emojis) == "table" and #emojis > 0 then
                        state.emojis = copyArray(emojis)
                    end
                    state.cursor = tonumber(boot.cursor) or 0
                    self.lastConnectError = nil
                    self.lastRosterSig = nil
                    self.lastOnlineSig = nil
                    self.lastPingsSig = nil
                    self:applyPings(boot.pings)
                    self:applyOnline(boot.online, boot.sameServer)
                    self:applyRoster(boot)
                    self:applyTyping(boot.typing)
                    self:refreshSettingsUI()
                    if self.chat then
                        self.chat:setComposerEnabled(true)
                        if self:currentChannel() then
                            self.chat:reload()
                        end
                    end
                    self:updateChatHeader(self.chat)
                    if reason == "reconnect" then
                        self:toast(Locale.t("connection_restored"), "success")
                    end
                    return
                else
                    Net.setToken(nil)
                    self.lastConnectError = bootErr or Locale.t("data_load_error")
                end
            else
                self.lastConnectError = joinErr or Locale.t("server_unreachable")
            end
            state.connectionLabel = Locale.t("no_connection")
            self:updateConnectionUI()
            Util.wait(2.5)
            if not self.running or attempt ~= self.connectAttempt then
                return
            end
            state.connectionLabel = Locale.t("connecting")
            self:updateConnectionUI()
        end
    end)
end

function App:pollOnce()
    if self.pollInFlight or not self.state.connected or not self.running then
        return
    end
    self.pollInFlight = true
    local attempt = self.connectAttempt
    Util.spawn(function()
        local data, err = Net.poll(
            self.state.cursor or 0,
            self.placeId,
            self.jobId,
            self.tz
        )
        self.pollInFlight = false
        if not self.running or attempt ~= self.connectAttempt then
            return
        end
        if not self.state.connected then
            return
        end
        if not data then
            self:handleConnectionLost(err or Locale.t("server_unreachable"))
            return
        end
        self.state.cursor = tonumber(data.cursor) or self.state.cursor or 0
        self:applyPings(data.pings)
        self:applyOnline(data.online, data.sameServer)
        self:applyRoster(data)
        if data.typing ~= nil then
            self:applyTyping(data.typing)
        end
        local events = data.events or {}
        for _, ev in ipairs(events) do
            self:handleEvent(ev)
        end
        self:maybeMarkActiveRead()
    end)
end

function App:startNetworking()
    self:connectServer("start")
    Util.spawn(function()
        while self.running do
            Util.wait(1.2)
            if not self.running then
                break
            end
            if self.state.connected and not self.pollInFlight then
                self:pollOnce()
            end
        end
    end)
    Util.spawn(function()
        local tick = 0
        while self.running do
            Util.wait(2.5)
            if not self.running then
                break
            end
            tick = tick + 1
            if self.config.replaceOriginal then
                self:applyCoreChatVisibility()
            end
            if tick % 4 == 0 then
                self:updateOnlineCountLabel()
            end
        end
    end)
end

function App:refreshEverything()
    self:refreshSettingsUI()
    self:refreshFriendsList()
    self:refreshDMList()
    self:refreshGroupsList()
    self:refreshBadges()
    self:updateChatHeader(self.chat)
    self:applyCoreChatVisibility()
end

function App:destroy()
    self.running = false
    self.connectAttempt = self.connectAttempt + 1
    local state = self.state
    state.connected = false
    if Net.getToken() then
        Util.spawn(function()
            Net.leave()
        end)
    end
    Net.setToken(nil)
    if self.chat then
        self.chat:destroy()
        self.chat = nil
    end
    self:setCoreGuiEnabledCompat(true)
    self:setTextChatWindowEnabled(true)
    if self.coreHiddenGuis then
        for gui in pairs(self.coreHiddenGuis) do
            pcall(function()
                if gui and gui.Parent then
                    gui.Visible = true
                end
            end)
        end
        self.coreHiddenGuis = {}
    end
    if self.root then
        self.root:Destroy()
        self.root = nil
    end
    if Util.env.DermoApp == self then
        Util.env.DermoApp = nil
    end
end

return App



