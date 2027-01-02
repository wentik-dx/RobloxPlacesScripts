-- Dermo Chat: conversation view (messages, markdown cards, reactions, replies,
-- search, typing indicator, emoji picker and edit).
local Theme = require("theme")
local Util = require("util")
local Markdown = require("markdown")
local Net = require("net")
local Locale = require("locale")

local ChatView = {}
ChatView.__index = ChatView

local C = Theme.C
local F = Theme.F

local DEFAULT_EMOJIS = {
    "👍", "❤️", "😂", "😮", "😢", "😡",
    "🔥", "💀", "🎉", "👀", "🤔", "✅",
}

local function utf8Len(s)
    if type(utf8) == "table" and type(utf8.len) == "function" then
        local ok, n = pcall(utf8.len, s)
        if ok and n then
            return n
        end
    end
    return #s
end

local function bindContext(gui, callback)
    if gui and gui.MouseButton2Click then
        gui.MouseButton2Click:Connect(callback)
    end
end

local function truncate(text, maxLen)
    text = tostring(text or ""):gsub("%s+", " ")
    if #text <= maxLen then
        return text
    end
    return text:sub(1, maxLen - 1) .. "…"
end

function ChatView.new(host, ctx)
    local self = setmetatable({}, ChatView)
    self.ctx = ctx
    self.channel = nil
    self.messages = {}
    self.byId = {}
    self.rows = {}
    self.timeCards = {}
    self.generation = 0
    self.loading = false
    self.loadingMore = false
    self.hasMore = false
    self.editingId = nil
    self.replyTo = nil
    self.sending = false
    self.reacting = {}
    self.running = true
    self.composerEnabled = false
    self.pendingLoad = false
    self.typingUsers = {}
    self.lastTypingSent = 0
    self.jumpVisible = false

    self.frame = Theme.create("Frame", {
        Size = UDim2.new(1, 0, 1, 0),
        BackgroundColor3 = C.bg,
        BorderSizePixel = 0,
        ClipsDescendants = true,
    }, host)

    -- Subtle top glow strip for a livelier background.
    self.bgGlow = Theme.create("Frame", {
        Name = "DermoBackgroundGlow",
        Position = UDim2.new(0, 0, 0, 0),
        Size = UDim2.new(1, 0, 0, 160),
        BackgroundColor3 = C.accent,
        BackgroundTransparency = 0.94,
        BorderSizePixel = 0,
        ZIndex = 0,
    }, self.frame)
    Theme.gradient(self.bgGlow, Color3.fromRGB(108, 124, 255), Color3.fromRGB(11, 13, 20), 90)

    -- Header ------------------------------------------------------------------
    self.header = Theme.create("Frame", {
        Size = UDim2.new(1, 0, 0, 58),
        BackgroundColor3 = C.panel,
        BorderSizePixel = 0,
        ZIndex = 2,
    }, self.frame)
    self.headerAccent = Theme.create("Frame", {
        Position = UDim2.new(0, 0, 0, 0),
        Size = UDim2.new(1, 0, 0, 1),
        BackgroundColor3 = C.accent,
        BorderSizePixel = 0,
        ZIndex = 3,
    }, self.header)
    Theme.gradient(self.headerAccent, Color3.fromRGB(108, 124, 255), Color3.fromRGB(176, 92, 255), 0)
    Theme.create("Frame", {
        Size = UDim2.new(1, 0, 0, 1),
        Position = UDim2.new(0, 0, 1, -1),
        BackgroundColor3 = C.border,
        BorderSizePixel = 0,
        ZIndex = 3,
    }, self.header)

    self.titleLabel = Theme.label(self.header, "", {
        Position = UDim2.new(0, 18, 0, 8),
        Size = UDim2.new(1, -220, 0, 24),
        Font = F.bold,
        TextSize = 18,
        RichText = true,
        TextTruncate = Enum.TextTruncate.AtEnd,
        ZIndex = 3,
    })
    self.subtitleLabel = Theme.label(self.header, "", {
        Position = UDim2.new(0, 18, 0, 31),
        Size = UDim2.new(1, -220, 0, 17),
        Font = F.regular,
        TextSize = 12,
        TextColor3 = C.muted,
        RichText = true,
        TextTruncate = Enum.TextTruncate.AtEnd,
        ZIndex = 3,
    })
    self.actionsFrame = Theme.create("Frame", {
        AnchorPoint = Vector2.new(1, 0),
        Position = UDim2.new(1, -12, 0, 14),
        Size = UDim2.new(0, 0, 0, 30),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        ZIndex = 4,
    }, self.header)

    -- Messages list -----------------------------------------------------------
    self.messagesFrame = Theme.create("ScrollingFrame", {
        Position = UDim2.new(0, 0, 0, 58),
        Size = UDim2.new(1, 0, 1, -58 - 62),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        CanvasSize = UDim2.new(0, 0, 0, 0),
        AutomaticCanvasSize = Enum.AutomaticSize.Y,
        ScrollingEnabled = true,
        ScrollBarThickness = 4,
        ScrollBarImageColor3 = C.accent,
        ScrollingDirection = Enum.ScrollingDirection.Y,
        ClipsDescendants = true,
        ZIndex = 1,
    }, self.frame)

    self.content = Theme.create("Frame", {
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        ZIndex = 1,
    }, self.messagesFrame)
    self.contentPadding = Theme.pad(self.content, 8, 10, 10, 8)
    self.listLayout = Instance.new("UIListLayout")
    self.listLayout.FillDirection = Enum.FillDirection.Vertical
    self.listLayout.SortOrder = Enum.SortOrder.LayoutOrder
    self.listLayout.Padding = UDim.new(0, 6)
    self.listLayout.HorizontalAlignment = Enum.HorizontalAlignment.Left
    self.listLayout.Parent = self.content
    self.listLayout:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(function()
        self:updateCanvas()
    end)

    self.messagesFrame:GetPropertyChangedSignal("CanvasPosition"):Connect(function()
        self:updateJumpButton()
    end)

    self.overlayLabel = Theme.label(self.frame, Locale.t("overlay_connecting"), {
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.new(0.5, 0, 0.5, 26),
        Size = UDim2.new(1, -80, 0, 64),
        TextSize = 14,
        Font = F.semibold,
        TextColor3 = C.muted,
        TextWrapped = true,
        TextXAlignment = Enum.TextXAlignment.Center,
        ZIndex = 2,
    })

    -- Typing indicator (floats just above the composer).
    self.typingLabel = Theme.label(self.frame, "", {
        Name = "DermoTypingLabel",
        AnchorPoint = Vector2.new(0, 1),
        Position = UDim2.new(0, 18, 1, -66),
        Size = UDim2.new(0, 320, 0, 18),
        TextSize = 12,
        Font = F.semibold,
        TextColor3 = C.cyan,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextTruncate = Enum.TextTruncate.AtEnd,
        Visible = false,
        ZIndex = 5,
    })

    -- Jump-to-latest floating button.
    self.jumpButton = Theme.iconButton(self.frame, "arrow-down", {
        Name = "DermoJumpLatest",
        AnchorPoint = Vector2.new(1, 1),
        Position = UDim2.new(1, -18, 1, -74),
        Size = UDim2.new(0, 34, 0, 34),
        BackgroundColor3 = C.panel2,
        Visible = false,
        ZIndex = 6,
    }, function()
        self:scrollToBottom()
    end, {
        iconSize = 16,
        radius = 17,
        iconColor = C.text,
        hoverColor = C.hover,
    })
    Theme.stroke(self.jumpButton, C.borderHi, 1)

    -- Emoji picker popup (hidden by default).
    self.emojiPicker = Theme.create("Frame", {
        Name = "DermoEmojiPicker",
        AnchorPoint = Vector2.new(0, 1),
        Position = UDim2.new(0, 16, 1, -78),
        Size = UDim2.new(0, 214, 0, 170),
        BackgroundColor3 = C.panel,
        BorderSizePixel = 0,
        Visible = false,
        ZIndex = 8,
    }, self.frame)
    Theme.corner(self.emojiPicker, 12)
    Theme.stroke(self.emojiPicker, C.borderHi, 1)
    self.emojiPickerLayout = Instance.new("UIGridLayout")
    self.emojiPickerLayout.CellSize = UDim2.new(0, 40, 0, 36)
    self.emojiPickerLayout.CellPadding = UDim2.new(0, 6, 0, 6)
    self.emojiPickerLayout.SortOrder = Enum.SortOrder.LayoutOrder
    self.emojiPickerLayout.Parent = self.emojiPicker
    Theme.pad(self.emojiPicker, 10, 10, 10, 10)

    -- Search panel (hidden by default, overlays top of message list).
    self.searchPanel = Theme.create("Frame", {
        Name = "DermoSearchPanel",
        Position = UDim2.new(0, 0, 0, 58),
        Size = UDim2.new(1, 0, 0, 0),
        BackgroundColor3 = C.panel,
        BorderSizePixel = 0,
        Visible = false,
        ZIndex = 9,
    }, self.frame)
    Theme.create("Frame", {
        Size = UDim2.new(1, 0, 0, 1),
        Position = UDim2.new(0, 0, 1, -1),
        BackgroundColor3 = C.border,
        BorderSizePixel = 0,
        ZIndex = 10,
    }, self.searchPanel)
    local searchBar = Theme.create("Frame", {
        Size = UDim2.new(1, 0, 0, 48),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        ZIndex = 10,
    }, self.searchPanel)
    local searchBack = Theme.rounded(searchBar, {
        Position = UDim2.new(0, 12, 0, 8),
        Size = UDim2.new(1, -104, 0, 32),
        BackgroundColor3 = C.input,
        ZIndex = 11,
    }, 8)
    Theme.stroke(searchBack, C.border, 1)
    Theme.icon(searchBack, "search", {
        Position = UDim2.new(0, 9, 0.5, -8),
        AnchorPoint = Vector2.new(0, 0.5),
        ImageColor3 = C.muted,
        ZIndex = 12,
    }, 16)
    self.searchInput = Theme.textbox(searchBack, Locale.t("search_placeholder"), {
        Position = UDim2.new(0, 32, 0, 0),
        Size = UDim2.new(1, -38, 1, 0),
        BackgroundTransparency = 1,
        TextSize = 13,
        ZIndex = 12,
    })
    self.searchInput.FocusLost:Connect(function(enterPressed)
        if enterPressed then
            self:runSearch(self.searchInput.Text or "")
        end
    end)
    self.searchInput:GetPropertyChangedSignal("Text"):Connect(function()
        self:queueSearch()
    end)
    self.searchCloseBtn = Theme.iconButton(searchBar, "x", {
        Name = "DermoSearchClose",
        AnchorPoint = Vector2.new(1, 0),
        Position = UDim2.new(1, -12, 0, 8),
        Size = UDim2.new(0, 30, 0, 32),
        BackgroundColor3 = C.panel2,
        ZIndex = 11,
    }, function()
        self:closeSearch()
    end, { iconSize = 15, radius = 8, hoverColor = C.hover })
    self.searchResults = Theme.create("Frame", {
        Name = "DermoSearchResults",
        Position = UDim2.new(0, 0, 0, 48),
        Size = UDim2.new(1, 0, 0, 0),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        ZIndex = 10,
    }, self.searchPanel)
    self.searchResultsLayout = Instance.new("UIListLayout")
    self.searchResultsLayout.FillDirection = Enum.FillDirection.Vertical
    self.searchResultsLayout.SortOrder = Enum.SortOrder.LayoutOrder
    self.searchResultsLayout.Padding = UDim.new(0, 2)
    self.searchResultsLayout.Parent = self.searchResults
    self.searchSeq = 0
    self.searchOpen = false
    self.searchState = { query = "", results = {}, busy = false, message = "" }

    -- Bottom panel: composer + edit/reply banner ------------------------------
    self.bottomPanel = Theme.create("Frame", {
        AnchorPoint = Vector2.new(0, 1),
        Position = UDim2.new(0, 0, 1, 0),
        Size = UDim2.new(1, 0, 0, 62),
        BackgroundColor3 = C.panel,
        BorderSizePixel = 0,
        ZIndex = 3,
    }, self.frame)
    Theme.create("Frame", {
        Size = UDim2.new(1, 0, 0, 1),
        BackgroundColor3 = C.border,
        BorderSizePixel = 0,
        ZIndex = 4,
    }, self.bottomPanel)

    self.editBanner = Theme.create("Frame", {
        Name = "DermoComposerBanner",
        Size = UDim2.new(1, 0, 0, 34),
        Position = UDim2.new(0, 0, 0, 0),
        BackgroundColor3 = Color3.fromRGB(38, 35, 72),
        BorderSizePixel = 0,
        Visible = false,
        ZIndex = 4,
    }, self.bottomPanel)
    self.editIcon = Theme.icon(self.editBanner, "pencil", {
        Position = UDim2.new(0, 14, 0.5, -8),
        AnchorPoint = Vector2.new(0, 0.5),
        ImageColor3 = Color3.fromRGB(180, 170, 255),
        ZIndex = 5,
    }, 16)
    self.editLabel = Theme.label(self.editBanner, Locale.t("edit_banner"), {
        Position = UDim2.new(0, 38, 0, 0),
        Size = UDim2.new(1, -90, 0, 34),
        TextSize = 12,
        Font = F.semibold,
        TextColor3 = Color3.fromRGB(208, 200, 255),
        TextTruncate = Enum.TextTruncate.AtEnd,
        ZIndex = 5,
    })
    self.cancelEditBtn = Theme.iconButton(self.editBanner, "x", {
        Name = "DermoCancelBanner",
        AnchorPoint = Vector2.new(1, 0.5),
        Position = UDim2.new(1, -8, 0.5, 0),
        Size = UDim2.new(0, 24, 0, 24),
        BackgroundTransparency = 1,
        ZIndex = 5,
    }, function()
        if self.editingId then
            self:cancelEdit()
        else
            self:cancelReply()
        end
    end, { iconSize = 14, radius = 6, hoverColor = C.hover, iconColor = C.muted })

    self.composer = Theme.create("Frame", {
        AnchorPoint = Vector2.new(0, 1),
        Position = UDim2.new(0, 0, 1, 0),
        Size = UDim2.new(1, 0, 0, 62),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        ZIndex = 4,
    }, self.bottomPanel)

    self.emojiButton = Theme.iconButton(self.composer, "smile", {
        Name = "DermoEmojiButton",
        Position = UDim2.new(0, 12, 0, 12),
        Size = UDim2.new(0, 38, 0, 38),
        BackgroundColor3 = C.panel2,
        ZIndex = 5,
    }, function()
        self:toggleEmojiPicker()
    end, { iconSize = 18, radius = 10, hoverColor = C.hover })

    self.inputBack = Theme.rounded(self.composer, {
        Position = UDim2.new(0, 56, 0, 10),
        Size = UDim2.new(1, -56 - 62, 0, 42),
        BackgroundColor3 = C.input,
        ZIndex = 5,
    }, 10)
    Theme.stroke(self.inputBack, C.borderHi, 1)
    self.input = Theme.textbox(self.inputBack, Locale.t("composer_placeholder"), {
        Size = UDim2.new(1, 0, 1, 0),
        BackgroundTransparency = 1,
        TextSize = 14,
        ZIndex = 6,
    })
    self.input.FocusLost:Connect(function(enterPressed)
        if enterPressed then
            self:submit()
        end
    end)
    self.input:GetPropertyChangedSignal("Text"):Connect(function()
        self:onInputChanged()
    end)

    self.sendButton = Theme.button(self.composer, "", {
        Name = "DermoSendButton",
        AnchorPoint = Vector2.new(1, 0),
        Position = UDim2.new(1, -10, 0, 10),
        Size = UDim2.new(0, 42, 0, 42),
        BackgroundColor3 = C.accent,
        TextColor3 = C.white,
        TextSize = 13,
        ZIndex = 5,
    }, 10)
    Theme.gradient(self.sendButton, Color3.fromRGB(108, 124, 255), Color3.fromRGB(160, 92, 255), 45)
    self.sendIcon = Theme.icon(self.sendButton, "send", {
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.new(0.5, 0, 0.5, 0),
        ImageColor3 = C.white,
        ZIndex = 6,
    }, 18)
    self.sendButton.MouseButton1Click:Connect(function()
        self:submit()
    end)
    self.sendButton.MouseEnter:Connect(function()
        if self.sendButton.Active then
            self.sendButton.BackgroundColor3 = Color3.fromRGB(120, 136, 255)
        end
    end)
    self.sendButton.MouseLeave:Connect(function()
        self:updateSendButton()
    end)

    Util.spawn(function()
        while self.running do
            Util.wait(10)
            if not self.running then
                break
            end
            self:updateTimeCards()
        end
    end)

    return self
end

function ChatView:setHeader(titleRich, subtitleRich)
    self.titleLabel.Text = titleRich or ""
    self.subtitleLabel.Text = subtitleRich or ""
end

function ChatView:setActions(actions)
    Theme.clear(self.actionsFrame)
    local x = 0
    for index, action in ipairs(actions or {}) do
        if action.visible ~= false then
            local hasText = type(action.text) == "string" and action.text ~= ""
            local hasIcon = type(action.icon) == "string" and action.icon ~= ""
            local width = action.width or ((hasText and not hasIcon) and 92 or 32)
            local background = C.panel2
            if action.accent then
                background = C.accent
            elseif action.danger then
                background = C.redDim
            end
            local props = {
                Name = "DermoAction_" .. tostring(action.id or action.icon or index),
                Position = UDim2.new(0, x, 0, 0),
                Size = UDim2.new(0, width, 0, 30),
                BackgroundColor3 = background,
                Text = (hasText and not hasIcon) and action.text or "",
                TextSize = action.textSize or 12,
                TextColor3 = action.accent and C.white or C.text,
                ZIndex = 5,
            }
            local btn = Theme.button(self.actionsFrame, props.Text, props, 8)
            if hasIcon and hasText then
                Theme.attachIcon(btn, action.icon, {
                    size = 14,
                    offset = 10,
                    color = action.accent and C.white or C.text,
                })
                btn.TextXAlignment = Enum.TextXAlignment.Center
            elseif hasIcon then
                Theme.icon(btn, action.icon, {
                    AnchorPoint = Vector2.new(0.5, 0.5),
                    Position = UDim2.new(0.5, 0, 0.5, 0),
                    ImageColor3 = action.accent and C.white or C.text,
                    ZIndex = 6,
                }, action.iconSize or 16)
                btn.Text = ""
            end
            btn.MouseEnter:Connect(function()
                if not action.accent and not action.danger then
                    btn.BackgroundColor3 = C.hover
                end
            end)
            btn.MouseLeave:Connect(function()
                btn.BackgroundColor3 = background
            end)
            if action.onClick then
                btn.MouseButton1Click:Connect(action.onClick)
            end
            x = x + width + 6
        end
    end
    local total = math.max(0, x - 6)
    self.actionsFrame.Size = UDim2.new(0, total, 0, 30)
end

function ChatView:showOverlay(text)
    self.overlayLabel.Text = text or ""
    self.overlayLabel.Visible = true
end

function ChatView:hideOverlay()
    self.overlayLabel.Visible = false
end

function ChatView:updateBottomLayout()
    local bannerHeight = (self.editingId or self.replyTo) and 34 or 0
    local total = 62 + bannerHeight
    self.bottomPanel.Size = UDim2.new(1, 0, 0, total)
    self.messagesFrame.Size = UDim2.new(1, 0, 1, -58 - total)
    if self.typingLabel then
        self.typingLabel.Position = UDim2.new(0, 18, 1, -(total + 5))
    end
    if self.jumpButton then
        self.jumpButton.Position = UDim2.new(1, -18, 1, -(total + 12))
    end
    if self.emojiPicker then
        self.emojiPicker.Position = UDim2.new(0, 16, 1, -(total + 6))
    end
end

function ChatView:updateCanvas()
    local height = self.listLayout.AbsoluteContentSize.Y + 18
    self.messagesFrame.CanvasSize = UDim2.new(0, 0, 0, height)
    self:updateJumpButton()
end

function ChatView:isNearBottom()
    local canvasY = self.messagesFrame.CanvasSize.Y.Offset
    local windowY = self.messagesFrame.AbsoluteWindowSize and self.messagesFrame.AbsoluteWindowSize.Y or 0
    local posY = self.messagesFrame.CanvasPosition.Y
    return (canvasY - windowY - posY) <= 90
end

function ChatView:updateJumpButton()
    if not self.jumpButton then
        return
    end
    local canvasY = self.messagesFrame.CanvasSize.Y.Offset
    local windowY = self.messagesFrame.AbsoluteWindowSize and self.messagesFrame.AbsoluteWindowSize.Y or 0
    local maxY = canvasY - windowY
    local show = maxY > 120 and (maxY - self.messagesFrame.CanvasPosition.Y) > 140
    if self.jumpVisible ~= show then
        self.jumpVisible = show
        self.jumpButton.Visible = show
    end
end

function ChatView:scrollToBottom()
    Util.spawn(function()
        Util.wait(0.04)
        self:updateCanvas()
        local canvasY = self.messagesFrame.CanvasSize.Y.Offset
        local windowY = self.messagesFrame.AbsoluteWindowSize and self.messagesFrame.AbsoluteWindowSize.Y or 0
        local maxY = math.max(0, canvasY - windowY)
        self.messagesFrame.CanvasPosition = Vector2.new(0, maxY)
    end)
end

function ChatView:setComposerEnabled(enabled)
    self.composerEnabled = enabled == true
    self.input.TextEditable = self.composerEnabled
    if self.composerEnabled then
        self.input.PlaceholderText = Locale.t("composer_placeholder")
        self.inputBack.BackgroundColor3 = C.input
    else
        self.input.PlaceholderText = Locale.t("composer_disabled")
        self.inputBack.BackgroundColor3 = C.panel
    end
    self:updateSendButton()
end

function ChatView:updateSendButton()
    local active = self.composerEnabled and not self.sending
    self.sendButton.Active = active
    self.sendButton.BackgroundColor3 = active and C.accent or C.panel2
    local iconName = "send"
    if self.sending then
        iconName = "loader-circle"
    elseif self.editingId then
        iconName = "check"
    elseif self.replyTo then
        iconName = "reply"
    end
    if self.sendIcon then
        Theme.applyIcon(self.sendIcon, iconName)
    end
end

function ChatView:onInputChanged()
    if not self.channel or not self.composerEnabled then
        return
    end
    local text = Util.trim(self.input.Text or "")
    if #text < 1 then
        return
    end
    local now = os.clock()
    if now - self.lastTypingSent < 2.5 then
        return
    end
    self.lastTypingSent = now
    local channel = self.channel
    Util.spawn(function()
        if self.running and self.channel == channel then
            pcall(Net.sendTyping, channel)
        end
    end)
end

function ChatView:toggleEmojiPicker()
    self:hideEmojiPicker()
    if self.emojiPicker.Visible then
        return
    end
    self:renderEmojiPicker()
    self.emojiPicker.Visible = true
end

function ChatView:hideEmojiPicker()
    if self.emojiPicker then
        self.emojiPicker.Visible = false
    end
end

function ChatView:renderEmojiPicker()
    Theme.clear(self.emojiPicker)
    -- Theme.clear removes the grid layout too; create a fresh one.
    local layout = Instance.new("UIGridLayout")
    layout.CellSize = UDim2.new(0, 40, 0, 36)
    layout.CellPadding = UDim2.new(0, 6, 0, 6)
    layout.SortOrder = Enum.SortOrder.LayoutOrder
    layout.Parent = self.emojiPicker
    self.emojiPickerLayout = layout
    Theme.pad(self.emojiPicker, 10, 10, 10, 10)
    local emojis = DEFAULT_EMOJIS
    if self.ctx.getEmojis then
        local list = self.ctx.getEmojis()
        if type(list) == "table" and #list > 0 then
            emojis = list
        end
    elseif self.ctx.state and type(self.ctx.state.emojis) == "table" and #self.ctx.state.emojis > 0 then
        emojis = self.ctx.state.emojis
    end
    local cols = 4
    local rows = math.max(1, math.ceil(math.min(#emojis, 16) / cols))
    self.emojiPicker.Size = UDim2.new(0, 24 + cols * 40 + (cols - 1) * 6, 0, 20 + rows * 36 + (rows - 1) * 6)
    for index = 1, math.min(#emojis, 16) do
        local emoji = emojis[index]
        local btn = Theme.button(self.emojiPicker, emoji, {
            Size = UDim2.new(0, 40, 0, 36),
            BackgroundColor3 = C.panel2,
            TextSize = 18,
            Font = F.regular,
            LayoutOrder = index,
            ZIndex = 9,
        }, 8)
        btn.MouseEnter:Connect(function()
            btn.BackgroundColor3 = C.hover
        end)
        btn.MouseLeave:Connect(function()
            btn.BackgroundColor3 = C.panel2
        end)
        btn.MouseButton1Click:Connect(function()
            self:insertEmoji(emoji)
        end)
    end
end

function ChatView:insertEmoji(emoji)
    self.input.Text = tostring(self.input.Text or "") .. tostring(emoji or "")
    self:hideEmojiPicker()
    self.input:CaptureFocus()
end

-- Reply / edit banners ---------------------------------------------------------
function ChatView:refreshBanner()
    if self.editingId then
        local msg = self.byId[self.editingId]
        local authorName = msg and msg.author and tostring(msg.author.displayName or msg.author.username or "") or ""
        self.editLabel.Text = authorName ~= "" and Locale.t("edit_banner_named", { name = authorName }) or Locale.t("edit_banner")
        self.editLabel.TextColor3 = Color3.fromRGB(208, 200, 255)
        self.editIcon.ImageColor3 = Color3.fromRGB(180, 170, 255)
        Theme.applyIcon(self.editIcon, "pencil")
        self.editBanner.BackgroundColor3 = Color3.fromRGB(38, 35, 72)
        self.editBanner.Visible = true
    elseif self.replyTo then
        local author = self.replyTo.author or {}
        local name = tostring(author.displayName or author.username or "?")
        self.editLabel.Text = Locale.t("replying_to", { name = name })
        self.editLabel.TextColor3 = Color3.fromRGB(170, 220, 255)
        self.editIcon.ImageColor3 = Color3.fromRGB(110, 200, 255)
        Theme.applyIcon(self.editIcon, "reply")
        self.editBanner.BackgroundColor3 = Color3.fromRGB(26, 48, 68)
        self.editBanner.Visible = true
    else
        self.editBanner.Visible = false
    end
    self:updateBottomLayout()
    self:updateSendButton()
end

function ChatView:beginReply(msg)
    if type(msg) ~= "table" or not msg.id or msg.deleted then
        return
    end
    self.editingId = nil
    local author = msg.author or {}
    self.replyTo = {
        id = msg.id,
        text = msg.text or "",
        author = {
            id = author.id,
            username = author.username,
            displayName = author.displayName or author.username,
        },
    }
    self:hideEmojiPicker()
    self:refreshBanner()
    pcall(function()
        self.input:CaptureFocus()
    end)
end

function ChatView:cancelReply()
    self.replyTo = nil
    self:refreshBanner()
end

function ChatView:exitEditMode(clearInput)
    self.editingId = nil
    self:refreshBanner()
    if clearInput then
        self.input.Text = ""
    end
    self:updateSendButton()
end

function ChatView:beginEdit(msg)
    local selfUser = self.ctx.getSelf and self.ctx.getSelf()
    if not selfUser or type(msg) ~= "table" or not msg.author or msg.deleted then
        return
    end
    if tonumber(msg.author.id) ~= tonumber(selfUser.id) then
        return
    end
    if self.sending or not self.channel or not self.byId[msg.id] then
        return
    end
    self.replyTo = nil
    self.editingId = msg.id
    self:hideEmojiPicker()
    self:refreshBanner()
    self.input.Text = msg.text or ""
    pcall(function()
        self.input:CaptureFocus()
    end)
end

function ChatView:cancelEdit()
    if not self.editingId or self.sending then
        return
    end
    self:exitEditMode(true)
end

-- Search -----------------------------------------------------------------------
function ChatView:openSearch()
    self.searchOpen = true
    self.searchPanel.Visible = true
    self.searchState = { query = "", results = {}, busy = false, message = "" }
    self.searchInput.Text = ""
    self:renderSearchResults()
    pcall(function()
        self.searchInput:CaptureFocus()
    end)
end

function ChatView:closeSearch()
    self.searchSeq = self.searchSeq + 1
    self.searchOpen = false
    self.searchPanel.Visible = false
    self.searchInput.Text = ""
    self.searchResults.Size = UDim2.new(1, 0, 0, 0)
    Theme.clear(self.searchResults)
    self.searchResultsLayout = Instance.new("UIListLayout")
    self.searchResultsLayout.FillDirection = Enum.FillDirection.Vertical
    self.searchResultsLayout.SortOrder = Enum.SortOrder.LayoutOrder
    self.searchResultsLayout.Padding = UDim.new(0, 2)
    self.searchResultsLayout.Parent = self.searchResults
    self.searchState = { query = "", results = {}, busy = false, message = "" }
end

function ChatView:toggleSearch()
    if self.searchOpen then
        self:closeSearch()
    else
        self:openSearch()
    end
end

function ChatView:queueSearch()
    if not self.searchOpen then
        return
    end
    local query = Util.trim(self.searchInput.Text or "")
    local seq = self.searchSeq + 1
    self.searchSeq = seq
    if query == "" then
        self.searchState = { query = "", results = {}, busy = false, message = "" }
        self:renderSearchResults()
        return
    end
    local channel = self.channel
    Util.spawn(function()
        Util.wait(0.3)
        if seq ~= self.searchSeq or not self.searchOpen or self.channel ~= channel then
            return
        end
        self:runSearch(query, seq)
    end)
end

function ChatView:runSearch(query, seq)
    query = Util.trim(query or "")
    if query == "" then
        if self.ctx.toast then
            self.ctx.toast(Locale.t("search_need_query"), "info")
        end
        return
    end
    local channel = self.channel
    if not channel then
        return
    end
    if self.ctx.canLoad and not self.ctx.canLoad() then
        if self.ctx.toast then
            self.ctx.toast(Locale.t("no_server_connection"), "error")
        end
        return
    end
    seq = seq or (self.searchSeq + 1)
    self.searchSeq = seq
    self.searchState.busy = true
    self.searchState.query = query
    self.searchState.message = Locale.t("searching")
    self:renderSearchResults()
    local gen = self.generation
    Util.spawn(function()
        local data, err = Net.searchMessages(channel, query, 30)
        if seq ~= self.searchSeq or not self.searchOpen or channel ~= self.channel or gen ~= self.generation then
            return
        end
        self.searchState.busy = false
        if not data then
            self.searchState.results = {}
            self.searchState.message = tostring(err or Locale.t("search_failed"))
            self:renderSearchResults()
            if self.ctx.toast then
                self.ctx.toast(tostring(err or Locale.t("search_failed")), "error")
            end
            return
        end
        self.searchState.results = data.results or {}
        if #self.searchState.results == 0 then
            self.searchState.message = Locale.t("search_no_results")
        else
            self.searchState.message = ""
        end
        self:renderSearchResults()
    end)
end

function ChatView:scrollToMessage(messageId)
    local rowObj = self.rows[messageId]
    if not rowObj or not rowObj.frame then
        return false
    end
    local targetY = 0
    pcall(function()
        local framePos = rowObj.frame.AbsolutePosition
        local listPos = self.messagesFrame.AbsolutePosition
        if framePos and listPos then
            targetY = (tonumber(framePos.Y) or 0) - (tonumber(listPos.Y) or 0) + self.messagesFrame.CanvasPosition.Y - 16
        end
    end)
    if targetY <= 0 then
        local index = 0
        for i, msg in ipairs(self.messages) do
            if msg.id == messageId then
                index = i
                break
            end
        end
        targetY = math.max(0, (index - 1) * 58)
    end
    self.messagesFrame.CanvasPosition = Vector2.new(0, math.max(0, targetY))
    return true
end

function ChatView:renderSearchResults()
    Theme.clear(self.searchResults)
    local layout = Instance.new("UIListLayout")
    layout.FillDirection = Enum.FillDirection.Vertical
    layout.SortOrder = Enum.SortOrder.LayoutOrder
    layout.Padding = UDim.new(0, 2)
    layout.Parent = self.searchResults
    self.searchResultsLayout = layout
    local state = self.searchState
    local results = state.results or {}
    if type(state.message) == "string" and state.message ~= "" then
        local info = Theme.label(self.searchResults, state.message, {
            Size = UDim2.new(1, 0, 0, 34),
            TextSize = 12,
            TextColor3 = C.muted,
            TextXAlignment = Enum.TextXAlignment.Center,
            LayoutOrder = 1,
            ZIndex = 11,
        })
        if info then
            -- Message-only results list (no rows below).
            local height = 36
            self.searchResults.Size = UDim2.new(1, 0, 0, height)
            self.searchPanel.Size = UDim2.new(1, 0, 0, 48 + height)
            return
        end
    end
    local limit = math.min(#results, 6)
    local rowH = 46
    for i = 1, limit do
        local msg = results[i]
        local author = msg.author or {}
        local row = Theme.button(self.searchResults, "", {
            Name = "DermoSearchResult_" .. tostring(msg.id),
            Size = UDim2.new(1, 0, 0, rowH - 2),
            BackgroundColor3 = C.panel2,
            BackgroundTransparency = 0.2,
            AutoButtonColor = false,
            Text = "",
            LayoutOrder = i,
            ZIndex = 11,
        }, 8)
        local display = tostring(author.displayName or author.username or "Unknown")
        local timeText = Util.formatTime(msg.createdAt)
        Theme.label(row, display .. "  ·  " .. timeText, {
            Position = UDim2.new(0, 12, 0, 4),
            Size = UDim2.new(1, -24, 0, 16),
            Font = F.semibold,
            TextSize = 12,
            TextColor3 = C.text,
            TextTruncate = Enum.TextTruncate.AtEnd,
            ZIndex = 12,
        })
        Theme.label(row, truncate(msg.text or "", 96), {
            Position = UDim2.new(0, 12, 0, 22),
            Size = UDim2.new(1, -24, 0, 16),
            TextSize = 12,
            TextColor3 = C.muted,
            TextTruncate = Enum.TextTruncate.AtEnd,
            ZIndex = 12,
        })
        local msgId = msg.id
        row.MouseButton1Click:Connect(function()
            if not self.byId[msgId] then
                if self.ctx.toast then
                    self.ctx.toast(Locale.t("search_not_loaded"), "info")
                end
                return
            end
            self:scrollToMessage(msgId)
            self:closeSearch()
        end)
        row.MouseEnter:Connect(function()
            row.BackgroundColor3 = C.hover
            row.BackgroundTransparency = 0
        end)
        row.MouseLeave:Connect(function()
            row.BackgroundColor3 = C.panel2
            row.BackgroundTransparency = 0.2
        end)
    end
    local height = 0
    if limit > 0 then
        height = limit * rowH + 6
    elseif type(state.message) == "string" and state.message ~= "" then
        height = 36
    end
    self.searchResults.Size = UDim2.new(1, 0, 0, height)
    self.searchPanel.Size = UDim2.new(1, 0, 0, 48 + height)
end

-- Typing indicator -------------------------------------------------------------
function ChatView:updateTyping(users)
    self.typingUsers = users or {}
    if not self.typingLabel then
        return
    end
    local list = self.typingUsers
    if #list == 0 then
        self.typingLabel.Visible = false
        self.typingLabel.Text = ""
        return
    end
    local first = list[1] or {}
    local name = tostring(first.displayName or first.username or "?")
    if #list == 1 then
        self.typingLabel.Text = Locale.t("typing_one", { name = name })
    else
        self.typingLabel.Text = Locale.t("typing_many", { name = name, n = #list - 1 })
    end
    self.typingLabel.Visible = true
end

-- Message list management ------------------------------------------------------
function ChatView:clearMessages()
    for _, child in ipairs(self.content:GetChildren()) do
        if child ~= self.listLayout and child ~= self.contentPadding then
            child:Destroy()
        end
    end
    self.messages = {}
    self.byId = {}
    self.rows = {}
    self.timeCards = {}
    self.pendingEvents = {}
    self.loadMoreButton = nil
    self.hasMore = false
    self.oldestId = nil
    self.loadingMore = false
    self:updateCanvas()
end

function ChatView:setChannel(channel)
    if self.channel == channel and (self.loaded or self.loading or self.pendingLoad) then
        if self.ctx.onChannelChanged then
            self.ctx.onChannelChanged(self)
        end
        if self.loaded and self.ctx.onChannelOpened then
            self.ctx.onChannelOpened(channel, self.messages)
        end
        self:refreshTypingFromCtx()
        return
    end
    self.generation = self.generation + 1
    self.channel = channel
    self.loaded = false
    self.loading = false
    self.pendingLoad = false
    self.replyTo = nil
    self:hideEmojiPicker()
    self:closeSearch()
    self:clearMessages()
    self:exitEditMode(true)
    self.typingUsers = {}
    self:updateTyping({})
    if self.ctx.closeMenu then
        self.ctx.closeMenu()
    end
    if self.ctx.onChannelChanged then
        self.ctx.onChannelChanged(self)
    end
    local canLoad = not self.ctx.canLoad or self.ctx.canLoad()
    self:setComposerEnabled(canLoad)
    if not canLoad then
        self.pendingLoad = true
        self:showOverlay(Locale.t("overlay_connecting"))
        return
    end
    self:refreshTypingFromCtx()
    self:loadHistory()
end

function ChatView:refreshTypingFromCtx()
    if self.ctx.getTyping and self.channel then
        self:updateTyping(self.ctx.getTyping(self.channel))
    else
        self:updateTyping({})
    end
end

function ChatView:reload()
    local channel = self.channel
    if not channel then
        return
    end
    local canLoad = not self.ctx.canLoad or self.ctx.canLoad()
    if not canLoad then
        self.pendingLoad = true
        self:setComposerEnabled(false)
        self:showOverlay(Locale.t("overlay_connecting"))
        return
    end
    self.generation = self.generation + 1
    self.loaded = false
    self.loading = false
    self.pendingLoad = false
    self:clearMessages()
    self:exitEditMode(true)
    self:setComposerEnabled(true)
    self:loadHistory()
end

function ChatView:loadHistory()
    local channel = self.channel
    if not channel then
        return
    end
    local gen = self.generation
    self.loading = true
    self.pendingLoad = false
    self:showOverlay(Locale.t("overlay_loading"))
    Util.spawn(function()
        local data, err = Net.history(channel, 50)
        if gen ~= self.generation or channel ~= self.channel then
            return
        end
        self.loading = false
        if not data then
            self.loaded = false
            self:showOverlay(Locale.t("overlay_history_error", { err = tostring(err or Locale.t("network_error")) }))
            if self.ctx.toast then
                self.ctx.toast(Locale.t("history_toast", { err = tostring(err or Locale.t("network_error")) }), "error")
            end
            local pending = self.pendingEvents or {}
            self.pendingEvents = {}
            for _, ev in ipairs(pending) do
                self:handleEvent(ev)
            end
            return
        end
        self.loaded = true
        self.hasMore = data.hasMore == true
        self.oldestId = nil
        local msgs = data.messages or {}
        table.sort(msgs, function(a, b)
            return tonumber(a.id) < tonumber(b.id)
        end)
        for _, msg in ipairs(msgs) do
            self:insertMessageSorted(msg)
        end
        self:renderLoadMore()
        if #self.messages == 0 then
            self:showOverlay(Locale.t("overlay_empty"))
        else
            self:hideOverlay()
        end
        for _, msg in ipairs(self.messages) do
            self:renderRow(msg)
        end
        self:scrollToBottom()
        self:refreshTypingFromCtx()
        if self.ctx.onChannelOpened then
            self.ctx.onChannelOpened(channel, self.messages)
        end
        local pending = self.pendingEvents or {}
        self.pendingEvents = {}
        for _, ev in ipairs(pending) do
            self:handleEvent(ev)
        end
    end)
end

function ChatView:renderLoadMore()
    if self.loadMoreButton then
        self.loadMoreButton:Destroy()
        self.loadMoreButton = nil
    end
    if not self.hasMore then
        return
    end
    local btn = Theme.button(self.content, Locale.t("load_more"), {
        Size = UDim2.new(1, 0, 0, 28),
        LayoutOrder = -1,
        BackgroundColor3 = C.panel2,
        TextSize = 12,
        TextColor3 = C.muted,
        ZIndex = 3,
    }, 6)
    btn.MouseButton1Click:Connect(function()
        self:loadMore()
    end)
    self.loadMoreButton = btn
end

function ChatView:insertMessageSorted(msg)
    if type(msg) ~= "table" or msg.id == nil or self.byId[msg.id] then
        return false
    end
    local arr = self.messages
    local pos = #arr + 1
    for i = 1, #arr do
        if tonumber(msg.id) < tonumber(arr[i].id) then
            pos = i
            break
        end
    end
    table.insert(arr, pos, msg)
    self.byId[msg.id] = msg
    if not self.oldestId or tonumber(msg.id) < tonumber(self.oldestId) then
        self.oldestId = msg.id
    end
    return true
end

function ChatView:renderRow(msg)
    local old = self.rows[msg.id]
    if old and old.frame and old.frame.Parent then
        old.frame:Destroy()
    end
    local rowObj = self:buildMessageRow(msg)
    self.rows[msg.id] = rowObj
    return rowObj
end

function ChatView:addLiveMessage(msg, forceScroll)
    if type(msg) ~= "table" then
        return
    end
    local selfUser = self.ctx.getSelf and self.ctx.getSelf()
    local isOwn = selfUser and msg.author and tonumber(msg.author.id) == tonumber(selfUser.id)
    local wasNear = self:isNearBottom()
    if not self:insertMessageSorted(msg) then
        return
    end
    self.loaded = true
    self:hideOverlay()
    self:renderRow(msg)
    if forceScroll or isOwn or wasNear then
        self:scrollToBottom()
    else
        self:updateCanvas()
    end
end

function ChatView:applyMessageEdit(msg)
    if type(msg) ~= "table" or msg.id == nil or not self.byId[msg.id] then
        return
    end
    for i = 1, #self.messages do
        if self.messages[i].id == msg.id then
            self.messages[i] = msg
            break
        end
    end
    self.byId[msg.id] = msg
    self:renderRow(msg)
    self:updateCanvas()
end

function ChatView:applyMessageUpdate(msg)
    if type(msg) ~= "table" or msg.id == nil then
        return
    end
    if not self.byId[msg.id] then
        return
    end
    self:applyMessageEdit(msg)
    if self.editingId == msg.id and msg.deleted then
        self:exitEditMode(true)
    end
    if self.replyTo and self.replyTo.id == msg.id and msg.deleted then
        self.replyTo = nil
        self:refreshBanner()
    end
end

function ChatView:applyMessageDelete(msg)
    if type(msg) ~= "table" or msg.id == nil then
        return
    end
    local stored = self.byId[msg.id]
    if not stored then
        return
    end
    for i = 1, #self.messages do
        if self.messages[i].id == msg.id then
            self.messages[i] = msg
            break
        end
    end
    self.byId[msg.id] = msg
    self:renderRow(msg)
    self:updateCanvas()
    if self.editingId == msg.id then
        self:exitEditMode(true)
    end
    if self.replyTo and self.replyTo.id == msg.id then
        self.replyTo = nil
        self:refreshBanner()
    end
    if self.searchOpen then
        self:runSearch(self.searchInput.Text or "")
    end
end

function ChatView:handleEvent(ev)
    if type(ev) ~= "table" then
        return
    end
    if self.channel ~= ev.channel then
        return
    end
    if self.loading then
        self.pendingEvents = self.pendingEvents or {}
        self.pendingEvents[#self.pendingEvents + 1] = ev
        return
    end
    if ev.type == "message" then
        local msg = ev.payload and ev.payload.message
        if msg then
            self:addLiveMessage(msg, false)
        end
    elseif ev.type == "message_edit" then
        local msg = ev.payload and ev.payload.message
        if msg then
            self:applyMessageEdit(msg)
        end
    elseif ev.type == "message_delete" then
        local msg = ev.payload and ev.payload.message
        if msg then
            if msg.id and not msg.deleted then
                msg.deleted = true
            end
            self:applyMessageDelete(msg)
        elseif ev.payload and ev.payload.messageId then
            local stored = self.byId[ev.payload.messageId]
            if stored then
                local copy = {}
                for k, v in pairs(stored) do
                    copy[k] = v
                end
                copy.deleted = true
                copy.text = ""
                copy.reactions = {}
                copy.replyTo = nil
                self:applyMessageDelete(copy)
            end
        end
    elseif ev.type == "message_reaction" then
        local payload = ev.payload
        if payload and payload.messageId then
            local msg = self.byId[payload.messageId]
            if msg then
                msg.reactions = payload.reactions or {}
                local rowObj = self.rows[msg.id]
                if rowObj then
                    rowObj.msg = msg
                    self:renderReactions(rowObj)
                end
            end
        end
    end
end

function ChatView:updateTimeCards()
    for i = #self.timeCards, 1, -1 do
        local item = self.timeCards[i]
        if not item.label or not item.label.Parent then
            table.remove(self.timeCards, i)
        else
            item.label.Text = Util.formatTzClock(item.tz)
        end
    end
end

function ChatView:refreshRows()
    for _, rowObj in pairs(self.rows) do
        if rowObj.frame and rowObj.frame.Parent then
            self:renderHeader(rowObj)
        end
    end
end

function ChatView:onLocaleChanged()
    if self.input then
        self.input.PlaceholderText = Locale.t(self.composerEnabled and "composer_placeholder" or "composer_disabled")
    end
    if self.searchInput then
        self.searchInput.PlaceholderText = Locale.t("search_placeholder")
    end
    if self.loadMoreButton and self.loadMoreButton.Parent then
        self.loadMoreButton.Text = Locale.t("load_more")
    end
    self:refreshBanner()
    self:refreshTypingFromCtx()
    if self.overlayLabel and self.overlayLabel.Visible then
        if self.loading then
            self.overlayLabel.Text = Locale.t("overlay_loading")
        elseif self.loaded then
            if #self.messages == 0 then
                self.overlayLabel.Text = Locale.t("overlay_empty")
            else
                self.overlayLabel.Visible = false
            end
        else
            self.overlayLabel.Text = Locale.t("overlay_connecting")
        end
    end
    for _, msg in ipairs(self.messages) do
        self:renderRow(msg)
    end
    if self.searchOpen then
        self:renderSearchResults()
    end
    self:updateCanvas()
end

function ChatView:destroy()
    self.running = false
    self.channel = nil
    self.loaded = false
    self.messages = {}
    self.byId = {}
    self.rows = {}
    self.timeCards = {}
    self.pendingEvents = {}
    if self.frame then
        self.frame:Destroy()
    end
end

function ChatView:submit()
    if self.sending or not self.channel then
        return
    end
    if not self.composerEnabled then
        if self.ctx.toast then
            self.ctx.toast(Locale.t("connection_lost_send"), "error")
        end
        return
    end
    local text = Util.trim(self.input.Text or "")
    if text == "" then
        return
    end
    if utf8Len(text) > 2000 then
        if self.ctx.toast then
            self.ctx.toast(Locale.t("message_too_long"), "error")
        end
        return
    end
    local editingId = self.editingId
    local replyTo = (not editingId and self.replyTo) and self.replyTo.id or nil
    local channel = self.channel
    local gen = self.generation
    self.sending = true
    self:hideEmojiPicker()
    self:updateSendButton()
    Util.spawn(function()
        local data, err
        if editingId then
            data, err = Net.editMessage(editingId, text)
        else
            data, err = Net.sendMessage(channel, text, replyTo)
        end
        self.sending = false
        if gen ~= self.generation or channel ~= self.channel then
            return
        end
        if not data then
            self:updateSendButton()
            if self.ctx.toast then
                self.ctx.toast(tostring(err or Locale.t("send_failed")), "error")
            end
            return
        end
        if editingId then
            self:exitEditMode(true)
            if data.message then
                self:applyMessageEdit(data.message)
            end
        else
            self.input.Text = ""
            self.replyTo = nil
            self:refreshBanner()
            self:updateSendButton()
            if data.message then
                self:addLiveMessage(data.message, true)
            end
        end
    end)
end

function ChatView:toggleReaction(msg, emoji)
    if type(msg) ~= "table" or not msg.id or self.reacting[msg.id] then
        return
    end
    if self.ctx.canLoad and not self.ctx.canLoad() then
        if self.ctx.toast then
            self.ctx.toast(Locale.t("connection_lost_send"), "error")
        end
        return
    end
    self.reacting[msg.id] = true
    local msgId = msg.id
    Util.spawn(function()
        local data, err = Net.react(msgId, emoji)
        self.reacting[msgId] = nil
        if not data then
            if self.ctx.toast then
                self.ctx.toast(tostring(err or Locale.t("reaction_failed")), "error")
            end
            return
        end
        local stored = self.byId[msgId]
        if stored then
            stored.reactions = data.reactions or {}
            local rowObj = self.rows[msgId]
            if rowObj then
                rowObj.msg = stored
                self:renderReactions(rowObj)
            end
        end
    end)
end

function ChatView:loadMore()
    if self.loadingMore or not self.hasMore or not self.channel then
        return
    end
    if self.ctx.canLoad and not self.ctx.canLoad() then
        return
    end
    local oldest = self.messages[1] and self.messages[1].id or self.oldestId
    if not oldest then
        return
    end
    self.loadingMore = true
    local channel = self.channel
    local gen = self.generation
    if self.loadMoreButton then
        self.loadMoreButton.Text = Locale.t("loading")
    end
    Util.spawn(function()
        local data, err = Net.history(channel, 50, oldest)
        if gen ~= self.generation or channel ~= self.channel then
            return
        end
        self.loadingMore = false
        if not data then
            if self.loadMoreButton then
                self.loadMoreButton.Text = Locale.t("load_more")
            end
            if self.ctx.toast then
                self.ctx.toast(tostring(err or Locale.t("history_error")), "error")
            end
            return
        end
        local oldHeight = self.listLayout.AbsoluteContentSize.Y
        local oldPos = self.messagesFrame.CanvasPosition.Y
        local msgs = data.messages or {}
        table.sort(msgs, function(a, b)
            return tonumber(a.id) < tonumber(b.id)
        end)
        for _, msg in ipairs(msgs) do
            if self:insertMessageSorted(msg) then
                self:renderRow(msg)
            end
        end
        self.hasMore = data.hasMore == true
        self:renderLoadMore()
        Util.spawn(function()
            Util.wait(0.05)
            if gen ~= self.generation then
                return
            end
            self:updateCanvas()
            local delta = self.listLayout.AbsoluteContentSize.Y - oldHeight
            self.messagesFrame.CanvasPosition = Vector2.new(0, math.max(0, oldPos + delta))
        end)
    end)
end

function ChatView:isPingForMe(msg)
    local selfUser = self.ctx.getSelf and self.ctx.getSelf()
    if not selfUser or type(msg) ~= "table" or not msg.author or msg.deleted then
        return false
    end
    if tonumber(msg.author.id) == tonumber(selfUser.id) then
        return false
    end
    if type(msg.mentions) == "table" then
        for _, uid in ipairs(msg.mentions) do
            if tonumber(uid) == tonumber(selfUser.id) then
                return true
            end
        end
    end
    return Markdown.hasMention(msg.text or "", selfUser.username or "")
end

function ChatView:buildHeaderRich(msg)
    local author = msg.author or {}
    local display = tostring(author.displayName or author.username or "Unknown")
    local username = tostring(author.username or "unknown")
    local parts = {}
    local online = self.ctx.isUserOnline and self.ctx.isUserOnline(author.id)
    if online then
        parts[#parts + 1] = '<font color="#6EE7B7"><b>[D]</b></font>'
    end
    parts[#parts + 1] = '<font color="#F1F3F8"><b>' .. Markdown.escapeRich(display) .. "</b></font>"
    parts[#parts + 1] = '<font color="#8D93A5">@' .. Markdown.escapeRich(username) .. " · " .. Util.formatTime(msg.createdAt) .. "</font>"
    if msg.editedAt and not msg.deleted then
        parts[#parts + 1] = '<font color="#FFB454">' .. Markdown.escapeRich(Locale.t("edited_marker")) .. "</font>"
    end
    if msg.deleted then
        parts[#parts + 1] = '<font color="#F87171">×</font>'
    end
    return table.concat(parts, " ")
end

function ChatView:renderHeader(rowObj)
    if rowObj and rowObj.header then
        rowObj.header.Text = self:buildHeaderRich(rowObj.msg)
    end
end

function ChatView:buildMessageRow(msg)
    local author = msg.author or { id = 0, username = "unknown", displayName = "Unknown" }
    local deleted = msg.deleted == true
    local isPing = self:isPingForMe(msg)
    local row = Theme.button(self.content, "", {
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundColor3 = isPing and C.orangeBg or C.hover,
        BackgroundTransparency = isPing and 0 or 1,
        LayoutOrder = tonumber(msg.id) or 0,
        AutoButtonColor = false,
        Text = "",
        Active = true,
        ClipsDescendants = false,
        ZIndex = 1,
    }, 8)
    row.MouseEnter:Connect(function()
        if isPing then
            row.BackgroundColor3 = C.orangeBgHover
        else
            row.BackgroundTransparency = 0.9
        end
    end)
    row.MouseLeave:Connect(function()
        if isPing then
            row.BackgroundColor3 = C.orangeBg
        else
            row.BackgroundTransparency = 1
        end
    end)

    local function openMenu()
        if self.ctx.openMessageMenu and not deleted then
            local current = self.byId[msg.id] or msg
            self.ctx.openMessageMenu(current, self)
        end
    end
    row.MouseButton2Click:Connect(openMenu)

    if isPing then
        Theme.create("Frame", {
            Size = UDim2.new(0, 3, 1, 0),
            Position = UDim2.new(0, 0, 0, 0),
            BackgroundColor3 = C.orange,
            BorderSizePixel = 0,
            ZIndex = 3,
        }, row)
    end

    local avatar = Theme.avatar(row, author, 34, function()
        self:openProfile(author)
    end, {
        Position = UDim2.new(0, 10, 0, 8),
        ZIndex = 3,
    })
    bindContext(avatar, openMenu)

    local content = Theme.create("Frame", {
        Position = UDim2.new(0, 52, 0, 6),
        Size = UDim2.new(1, -64, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        ZIndex = 2,
    }, row)
    local contentLayout = Instance.new("UIListLayout")
    contentLayout.FillDirection = Enum.FillDirection.Vertical
    contentLayout.SortOrder = Enum.SortOrder.LayoutOrder
    contentLayout.Padding = UDim.new(0, 3)
    contentLayout.HorizontalAlignment = Enum.HorizontalAlignment.Left
    contentLayout.Parent = content

    -- Reply preview block -----------------------------------------------------
    local replyBlock = Theme.create("Frame", {
        Name = "DermoReplyPreview",
        Size = UDim2.new(1, 0, 0, 0),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        LayoutOrder = 0,
        Visible = false,
        ZIndex = 3,
    }, content)
    if type(msg.replyTo) == "table" then
        replyBlock.Visible = true
        replyBlock.Size = UDim2.new(1, 0, 0, 28)
        local replyCard = Theme.rounded(replyBlock, {
            Position = UDim2.new(0, 0, 0, 0),
            Size = UDim2.new(1, 0, 0, 28),
            BackgroundColor3 = C.panel2,
            BackgroundTransparency = 0.25,
            ZIndex = 3,
        }, 6)
        Theme.create("Frame", {
            Size = UDim2.new(0, 2, 1, 0),
            BackgroundColor3 = C.accent2,
            BorderSizePixel = 0,
            ZIndex = 4,
        }, replyCard)
        Theme.icon(replyCard, "corner-up-left", {
            Position = UDim2.new(0, 9, 0.5, -7),
            AnchorPoint = Vector2.new(0, 0.5),
            ImageColor3 = C.muted,
            ZIndex = 4,
        }, 14)
        local reply = msg.replyTo
        local replyAuthor = reply.author or {}
        local replyName = tostring(replyAuthor.displayName or replyAuthor.username or "?")
        local snippet
        if reply.deleted then
            snippet = Locale.t("reply_preview_deleted")
        else
            snippet = truncate(reply.text or "", 70)
        end
        Theme.label(replyCard, '<font color="#B4A7FF"><b>' .. Markdown.escapeRich(replyName) .. '</b></font>  <font color="#98A0B8">' .. Markdown.escapeRich(snippet) .. "</font>", {
            Position = UDim2.new(0, 28, 0, 0),
            Size = UDim2.new(1, -36, 1, 0),
            RichText = true,
            TextSize = 12,
            TextTruncate = Enum.TextTruncate.AtEnd,
            ZIndex = 4,
        })
    end

    local header = Theme.button(content, "", {
        Size = UDim2.new(1, 0, 0, 20),
        BackgroundTransparency = 1,
        TextXAlignment = Enum.TextXAlignment.Left,
        RichText = true,
        Font = F.semibold,
        TextSize = 13,
        TextColor3 = C.text,
        TextTruncate = Enum.TextTruncate.AtEnd,
        AutoButtonColor = false,
        LayoutOrder = 1,
        ClipsDescendants = true,
        ZIndex = 3,
    }, false)
    header.MouseButton1Click:Connect(function()
        self:openProfile(author)
    end)
    bindContext(header, openMenu)

    local parsed
    if deleted then
        parsed = { links = {}, hasJoin = false, hasMytime = false }
    else
        parsed = Markdown.parse(msg.text or "")
    end
    local textLabel = Theme.label(content, deleted and ('<i><font color="#8D93A5">' .. Markdown.escapeRich(Locale.t("deleted_message")) .. "</font></i>") or parsed.rich, {
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        RichText = true,
        TextWrapped = true,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextYAlignment = Enum.TextYAlignment.Top,
        Font = F.regular,
        TextSize = 15,
        TextColor3 = deleted and C.muted or Color3.fromRGB(228, 231, 240),
        LayoutOrder = 2,
        ClipsDescendants = false,
        ZIndex = 3,
    })

    local cardsFrame = Theme.create("Frame", {
        Size = UDim2.new(1, 0, 0, 0),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        LayoutOrder = 3,
        Visible = false,
        ZIndex = 3,
    }, content)

    local reactionsFrame = Theme.create("Frame", {
        Size = UDim2.new(1, 0, 0, 0),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        LayoutOrder = 4,
        Visible = false,
        AutomaticSize = Enum.AutomaticSize.None,
        ZIndex = 3,
    }, content)
    local reactionsLayout = Instance.new("UIGridLayout")
    reactionsLayout.CellSize = UDim2.new(0, 60, 0, 24)
    reactionsLayout.CellPadding = UDim2.new(0, 5, 0, 4)
    reactionsLayout.SortOrder = Enum.SortOrder.LayoutOrder
    reactionsLayout.HorizontalAlignment = Enum.HorizontalAlignment.Left
    reactionsLayout.VerticalAlignment = Enum.VerticalAlignment.Top
    reactionsLayout.Parent = reactionsFrame

    local spacer = Theme.create("Frame", {
        Size = UDim2.new(1, 0, 0, 2),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        LayoutOrder = 5,
    }, content)

    local rowObj = {
        id = msg.id,
        frame = row,
        content = content,
        header = header,
        textLabel = textLabel,
        cardsFrame = cardsFrame,
        reactionsFrame = reactionsFrame,
        reactionsLayout = reactionsLayout,
        replyBlock = replyBlock,
        avatar = avatar,
        msg = msg,
        parsed = parsed,
        isPing = isPing,
    }
    self:renderHeader(rowObj)
    if not deleted then
        self:renderCards(rowObj)
    end
    self:renderReactions(rowObj)
    return rowObj
end

function ChatView:openProfile(author)
    if self.ctx.openProfile and author then
        self.ctx.openProfile(author)
    end
end

function ChatView:renderCards(rowObj)
    local cardsFrame = rowObj.cardsFrame
    for _, child in ipairs(cardsFrame:GetChildren()) do
        child:Destroy()
    end
    local msg = rowObj.msg
    if msg.deleted then
        cardsFrame.Visible = false
        cardsFrame.Size = UDim2.new(1, 0, 0, 0)
        return
    end
    local parsed = rowObj.parsed or Markdown.parse(msg.text or "")
    local meta = msg.meta or {}
    local author = msg.author or {}
    local y = 0

    local function nextTop(height)
        local top = y
        y = y + height + 4
        return top
    end

    local function openMenu()
        if self.ctx.openMessageMenu then
            local current = self.byId[msg.id] or msg
            self.ctx.openMessageMenu(current, self)
        end
    end

    for _, link in ipairs(parsed.links or {}) do
        local top = nextTop(28)
        local btn = Theme.button(cardsFrame, "", {
            Name = "DermoLinkCard",
            Position = UDim2.new(0, 0, 0, top),
            Size = UDim2.new(1, 0, 0, 28),
            BackgroundColor3 = C.panel2,
            TextXAlignment = Enum.TextXAlignment.Left,
            TextSize = 12,
            TextColor3 = C.link,
            TextTruncate = Enum.TextTruncate.AtEnd,
            ZIndex = 4,
        }, 7)
        Theme.pad(btn, 0, 30, 0, 32)
        btn.Text = Locale.t("link_prefix", { label = tostring(link.text) })
        Theme.icon(btn, "external-link", {
            Position = UDim2.new(0, 9, 0.5, -7),
            AnchorPoint = Vector2.new(0, 0.5),
            ImageColor3 = C.link,
            ZIndex = 5,
        }, 14)
        btn.MouseButton1Click:Connect(function()
            local opened, copied = Util.openExternal(link.url)
            if copied and self.ctx.toast then
                self.ctx.toast(Locale.t("link_copied"), "info")
            elseif not opened and not copied and self.ctx.toast then
                self.ctx.toast(Locale.t("link_failed"), "error")
            end
        end)
        bindContext(btn, openMenu)
    end

    if parsed.hasJoin then
        local top = nextTop(66)
        local card = Theme.rounded(cardsFrame, {
            Name = "DermoJoinCard",
            Position = UDim2.new(0, 0, 0, top),
            Size = UDim2.new(1, 0, 0, 66),
            BackgroundColor3 = C.panel2,
            ZIndex = 4,
        }, 9)
        Theme.stroke(card, C.border, 1)
        local icon = Theme.create("ImageLabel", {
            Position = UDim2.new(0, 8, 0, 9),
            Size = UDim2.new(0, 48, 0, 48),
            BackgroundColor3 = C.input,
            BorderSizePixel = 0,
            Image = "",
            ZIndex = 5,
        }, card)
        Theme.corner(icon, 7)
        local nameLabel = Theme.label(card, Locale.t("loading_game"), {
            Position = UDim2.new(0, 66, 0, 10),
            Size = UDim2.new(1, -166, 0, 20),
            Font = F.semibold,
            TextSize = 14,
            TextTruncate = Enum.TextTruncate.AtEnd,
            ZIndex = 5,
        })
        local subLabel = Theme.label(card, "", {
            Position = UDim2.new(0, 66, 0, 32),
            Size = UDim2.new(1, -166, 0, 16),
            TextSize = 11,
            TextColor3 = C.muted,
            TextTruncate = Enum.TextTruncate.AtEnd,
            ZIndex = 5,
        })
        local placeId = tonumber(meta.placeId) or 0
        local playBtn = Theme.button(card, "", {
            Name = "DermoPlayButton",
            AnchorPoint = Vector2.new(1, 0.5),
            Position = UDim2.new(1, -10, 0.5, 0),
            Size = UDim2.new(0, 86, 0, 32),
            BackgroundColor3 = C.accent,
            TextColor3 = C.white,
            TextSize = 12,
            ZIndex = 5,
        }, 8)
        Theme.icon(playBtn, "play", {
            Position = UDim2.new(0, 10, 0.5, -6),
            AnchorPoint = Vector2.new(0, 0.5),
            ImageColor3 = C.white,
            ZIndex = 6,
        }, 12)
        playBtn.Text = "      " .. Locale.t("play")
        bindContext(playBtn, openMenu)
        if placeId > 0 then
            subLabel.Text = "Place " .. tostring(placeId)
            playBtn.MouseButton1Click:Connect(function()
                if self.ctx.onJoinGame then
                    self.ctx.onJoinGame(meta, msg)
                end
            end)
            if self.ctx.getGameInfo then
                self.ctx.getGameInfo(placeId, function(info)
                    if not card.Parent then
                        return
                    end
                    if info then
                        nameLabel.Text = info.name or ("Place " .. tostring(placeId))
                        local creator = info.creator and info.creator ~= "" and (" · " .. info.creator) or ""
                        subLabel.Text = "Place " .. tostring(placeId) .. creator
                        if type(info.iconUrl) == "string" and info.iconUrl ~= "" then
                            icon.Image = info.iconUrl
                        end
                    else
                        nameLabel.Text = Locale.t("game_placeholder", { id = tostring(placeId) })
                        subLabel.Text = Locale.t("game_info_unavailable")
                    end
                end)
            end
        else
            nameLabel.Text = Locale.t("game_not_specified")
            subLabel.Text = Locale.t("join_no_data")
            playBtn.Text = Locale.t("no_data")
            playBtn.Active = false
            playBtn.BackgroundColor3 = C.panel2
        end
    end

    if parsed.hasMytime then
        local top = nextTop(62)
        local card = Theme.rounded(cardsFrame, {
            Name = "DermoMyTimeCard",
            Position = UDim2.new(0, 0, 0, top),
            Size = UDim2.new(1, 0, 0, 62),
            BackgroundColor3 = C.panel2,
            ClipsDescendants = true,
            ZIndex = 4,
        }, 9)
        Theme.stroke(card, C.border, 1)
        Theme.create("Frame", {
            Size = UDim2.new(0, 3, 1, 0),
            BackgroundColor3 = C.cyan,
            BorderSizePixel = 0,
            ZIndex = 5,
        }, card)
        Theme.icon(card, "clock", {
            Position = UDim2.new(1, -30, 0, 9),
            Size = UDim2.new(0, 18, 0, 18),
            ImageColor3 = C.cyan,
            ZIndex = 5,
        })
        Theme.label(card, Locale.t("sender_local_time"), {
            Position = UDim2.new(0, 14, 0, 7),
            Size = UDim2.new(1, -50, 0, 14),
            Font = F.semibold,
            TextSize = 10,
            TextColor3 = C.muted,
            ZIndex = 5,
        })
        local tz = tonumber(meta.timezone) or 0
        local timeLabel = Theme.label(card, Util.formatTzClock(tz), {
            Position = UDim2.new(0, 14, 0, 21),
            Size = UDim2.new(0, 74, 0, 30),
            Font = F.bold,
            TextSize = 22,
            TextColor3 = C.cyan,
            ZIndex = 5,
        })
        local authorName = tostring(author.displayName or author.username or Locale.t("author_default"))
        Theme.label(card, Locale.t("now_at", { name = authorName, offset = Util.formatOffset(tz) }), {
            Position = UDim2.new(0, 90, 0, 28),
            Size = UDim2.new(1, -126, 0, 18),
            TextSize = 12,
            TextColor3 = C.muted,
            TextTruncate = Enum.TextTruncate.AtEnd,
            ZIndex = 5,
        })
        self.timeCards[#self.timeCards + 1] = { label = timeLabel, tz = tz }
    end

    if y > 0 then
        cardsFrame.Size = UDim2.new(1, 0, 0, y - 4)
        cardsFrame.Visible = true
    else
        cardsFrame.Size = UDim2.new(1, 0, 0, 0)
        cardsFrame.Visible = false
    end
end

function ChatView:renderReactions(rowObj)
    local frame = rowObj.reactionsFrame
    local layout = rowObj.reactionsLayout
    for _, child in ipairs(frame:GetChildren()) do
        if child ~= layout then
            child:Destroy()
        end
    end
    local reactions = rowObj.msg.reactions or {}
    local emojis = {}
    for emoji, users in pairs(reactions) do
        if type(users) == "table" and #users > 0 then
            emojis[#emojis + 1] = emoji
        end
    end
    table.sort(emojis)
    local selfUser = self.ctx.getSelf and self.ctx.getSelf()
    local selfId = selfUser and tonumber(selfUser.id)
    for i, emoji in ipairs(emojis) do
        local users = reactions[emoji]
        local mine = false
        if selfId then
            for _, uid in ipairs(users) do
                if tonumber(uid) == selfId then
                    mine = true
                    break
                end
            end
        end
        local chip = Theme.button(frame, emoji .. " " .. tostring(#users), {
            Size = UDim2.new(1, 0, 1, 0),
            BackgroundColor3 = mine and C.accentDim or C.panel2,
            TextSize = 13,
            Font = F.regular,
            TextColor3 = C.text,
            LayoutOrder = i,
            ZIndex = 4,
        }, 6)
        chip.MouseButton1Click:Connect(function()
            self:toggleReaction(self.byId[rowObj.msg.id] or rowObj.msg, emoji)
        end)
        bindContext(chip, function()
            if self.ctx.openMessageMenu then
                self.ctx.openMessageMenu(self.byId[rowObj.msg.id] or rowObj.msg, self)
            end
        end)
    end
    local count = #emojis
    if count > 0 then
        local available = rowObj.content and rowObj.content.AbsoluteSize.X or 0
        if available <= 0 then
            available = 360
        end
        local perRow = math.max(1, math.floor((available + 5) / 65))
        local rows = math.ceil(count / perRow)
        frame.AutomaticSize = Enum.AutomaticSize.None
        frame.Size = UDim2.new(1, 0, 0, rows * 24 + (rows - 1) * 4)
        frame.Visible = true
    else
        frame.AutomaticSize = Enum.AutomaticSize.None
        frame.Size = UDim2.new(1, 0, 0, 0)
        frame.Visible = false
    end
end

return ChatView
