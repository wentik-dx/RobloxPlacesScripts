-- Dermo Chat: conversation view (messages, markdown cards, reactions, edit).
local Theme = require("theme")
local Util = require("util")
local Markdown = require("markdown")
local Net = require("net")

local ChatView = {}
ChatView.__index = ChatView

local C = Theme.C
local F = Theme.F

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
    self.sending = false
    self.reacting = {}
    self.running = true
    self.composerEnabled = false
    self.pendingLoad = false

    self.frame = Theme.create("Frame", {
        Size = UDim2.new(1, 0, 1, 0),
        BackgroundColor3 = C.bg,
        BorderSizePixel = 0,
        ClipsDescendants = true,
    }, host)

    -- Header
    self.header = Theme.create("Frame", {
        Size = UDim2.new(1, 0, 0, 58),
        BackgroundColor3 = C.panel,
        BorderSizePixel = 0,
        ZIndex = 2,
    }, self.frame)
    Theme.create("Frame", {
        Size = UDim2.new(1, 0, 0, 1),
        Position = UDim2.new(0, 0, 1, -1),
        BackgroundColor3 = C.border,
        BorderSizePixel = 0,
        ZIndex = 3,
    }, self.header)

    self.titleLabel = Theme.label(self.header, "", {
        Position = UDim2.new(0, 18, 0, 8),
        Size = UDim2.new(1, -190, 0, 24),
        Font = F.bold,
        TextSize = 18,
        RichText = true,
        TextTruncate = Enum.TextTruncate.AtEnd,
        ZIndex = 3,
    })
    self.subtitleLabel = Theme.label(self.header, "", {
        Position = UDim2.new(0, 18, 0, 31),
        Size = UDim2.new(1, -190, 0, 17),
        Font = F.regular,
        TextSize = 12,
        TextColor3 = C.muted,
        RichText = true,
        TextTruncate = Enum.TextTruncate.AtEnd,
        ZIndex = 3,
    })
    self.actionsFrame = Theme.create("Frame", {
        AnchorPoint = Vector2.new(1, 0),
        Position = UDim2.new(1, -14, 0, 14),
        Size = UDim2.new(0, 0, 0, 30),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        ZIndex = 4,
    }, self.header)

    -- Messages list
    self.messagesFrame = Theme.create("ScrollingFrame", {
        Position = UDim2.new(0, 0, 0, 58),
        Size = UDim2.new(1, 0, 1, -58 - 62),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        CanvasSize = UDim2.new(0, 0, 0, 0),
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

    self.overlayLabel = Theme.label(self.frame, "Подключение к серверу…", {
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

    -- Bottom composer + edit banner
    self.bottomPanel = Theme.create("Frame", {
        AnchorPoint = Vector2.new(0, 1),
        Position = UDim2.new(0, 1, 0, 0),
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
        Size = UDim2.new(1, 0, 0, 32),
        Position = UDim2.new(0, 0, 0, 0),
        BackgroundColor3 = Color3.fromRGB(46, 42, 74),
        BorderSizePixel = 0,
        Visible = false,
        ZIndex = 4,
    }, self.bottomPanel)
    self.editLabel = Theme.label(self.editBanner, "Редактирование сообщения", {
        Position = UDim2.new(0, 16, 0, 0),
        Size = UDim2.new(1, -120, 0, 32),
        TextSize = 12,
        Font = F.semibold,
        TextColor3 = Color3.fromRGB(208, 200, 255),
        TextTruncate = Enum.TextTruncate.AtEnd,
        ZIndex = 5,
    })
    self.cancelEditBtn = Theme.button(self.editBanner, "Отмена", {
        AnchorPoint = Vector2.new(1, 0.5),
        Position = UDim2.new(1, -10, 0.5, 0),
        Size = UDim2.new(0, 78, 0, 22),
        BackgroundColor3 = C.panel2,
        TextSize = 11,
        ZIndex = 5,
    }, 6)
    self.cancelEditBtn.MouseButton1Click:Connect(function()
        self:cancelEdit()
    end)

    self.composer = Theme.create("Frame", {
        AnchorPoint = Vector2.new(0, 1),
        Position = UDim2.new(0, 0, 1, 0),
        Size = UDim2.new(1, 0, 0, 62),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        ZIndex = 4,
    }, self.bottomPanel)
    self.inputBack = Theme.rounded(self.composer, {
        Position = UDim2.new(0, 14, 0, 10),
        Size = UDim2.new(1, -112, 0, 42),
        BackgroundColor3 = C.input,
        ZIndex = 5,
    }, 10)
    Theme.stroke(self.inputBack, C.border, 1)
    self.input = Theme.textbox(self.inputBack, "Написать сообщение…", {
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
    self.sendButton = Theme.button(self.composer, "Отправить", {
        Position = UDim2.new(1, -92, 0, 10),
        Size = UDim2.new(0, 78, 0, 42),
        BackgroundColor3 = C.accent,
        TextColor3 = C.white,
        TextSize = 13,
        ZIndex = 5,
    }, 10)
    self.sendButton.MouseButton1Click:Connect(function()
        self:submit()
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
    for _, action in ipairs(actions or {}) do
        if action.visible ~= false then
            local width = action.width or 92
            local background = C.panel2
            if action.accent then
                background = C.accent
            elseif action.danger then
                background = C.redDim
            end
            local btn = Theme.button(self.actionsFrame, action.text or "", {
                Position = UDim2.new(0, x, 0, 0),
                Size = UDim2.new(0, width, 0, 30),
                BackgroundColor3 = background,
                TextSize = action.textSize or 12,
                TextColor3 = action.accent and C.white or C.text,
                ZIndex = 5,
            }, 8)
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
    local extra = self.editingId and 32 or 0
    self.bottomPanel.Size = UDim2.new(1, 0, 0, 62 + extra)
    self.messagesFrame.Size = UDim2.new(1, 0, 1, -58 - 62 - extra)
end

function ChatView:updateCanvas()
    local height = self.listLayout.AbsoluteContentSize.Y + 18
    self.messagesFrame.CanvasSize = UDim2.new(0, 0, 0, height)
end

function ChatView:isNearBottom()
    local canvasY = self.messagesFrame.CanvasSize.Y.Offset
    local windowY = self.messagesFrame.AbsoluteWindowSize.Y
    local posY = self.messagesFrame.CanvasPosition.Y
    return (canvasY - windowY - posY) <= 90
end

function ChatView:scrollToBottom()
    Util.spawn(function()
        Util.wait(0.04)
        self:updateCanvas()
        local canvasY = self.messagesFrame.CanvasSize.Y.Offset
        local windowY = self.messagesFrame.AbsoluteWindowSize.Y
        local maxY = math.max(0, canvasY - windowY)
        self.messagesFrame.CanvasPosition = Vector2.new(0, maxY)
    end)
end

function ChatView:setComposerEnabled(enabled)
    self.composerEnabled = enabled == true
    self.input.TextEditable = self.composerEnabled
    if self.composerEnabled then
        self.input.PlaceholderText = "Написать сообщение…"
    else
        self.input.PlaceholderText = "Подключение к серверу…"
    end
    self:updateSendButton()
end

function ChatView:updateSendButton()
    if self.sending then
        self.sendButton.Text = "..."
    elseif self.editingId then
        self.sendButton.Text = "Сохранить"
    else
        self.sendButton.Text = "Отправить"
    end
    local active = self.composerEnabled and not self.sending
    self.sendButton.Active = active
    self.sendButton.BackgroundColor3 = active and C.accent or C.panel2
end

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
        return
    end
    self.generation = self.generation + 1
    self.channel = channel
    self.loaded = false
    self.loading = false
    self.pendingLoad = false
    self:clearMessages()
    self:exitEditMode(true)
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
        self:showOverlay("Подключение к серверу…")
        return
    end
    self:loadHistory()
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
        self:showOverlay("Подключение к серверу…")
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
    self:showOverlay("Загрузка сообщений…")
    Util.spawn(function()
        local data, err = Net.history(channel, 50)
        if gen ~= self.generation or channel ~= self.channel then
            return
        end
        self.loading = false
        if not data then
            self.loaded = false
            self:showOverlay("Не удалось загрузить историю\n" .. tostring(err or "ошибка сети"))
            if self.ctx.toast then
                self.ctx.toast("История сообщений: " .. tostring(err or "ошибка сети"), "error")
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
            self:showOverlay("Сообщений пока нет.\nНапишите первым!")
        else
            self:hideOverlay()
        end
        for _, msg in ipairs(self.messages) do
            self:renderRow(msg)
        end
        self:scrollToBottom()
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
    local btn = Theme.button(self.content, "Загрузить ещё сообщения", {
        Size = UDim2.new(1, 0, 0, 28),
        LayoutOrder = -1,
        BackgroundColor3 = C.panel2,
        TextSize = 12,
        TextColor3 = C.muted,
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

function ChatView:exitEditMode(clearInput)
    self.editingId = nil
    self.editBanner.Visible = false
    self:updateBottomLayout()
    if clearInput then
        self.input.Text = ""
    end
    self:updateSendButton()
end

function ChatView:beginEdit(msg)
    local selfUser = self.ctx.getSelf and self.ctx.getSelf()
    if not selfUser or type(msg) ~= "table" or not msg.author then
        return
    end
    if tonumber(msg.author.id) ~= tonumber(selfUser.id) then
        return
    end
    if self.sending or not self.channel or not self.byId[msg.id] then
        return
    end
    self.editingId = msg.id
    self.editLabel.Text = "Редактирование сообщения · " .. tostring(msg.author.displayName or msg.author.username or "")
    self.editBanner.Visible = true
    self:updateBottomLayout()
    self.input.Text = msg.text or ""
    self:updateSendButton()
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

function ChatView:submit()
    if self.sending or not self.channel then
        return
    end
    if not self.composerEnabled then
        if self.ctx.toast then
            self.ctx.toast("Нет соединения с сервером", "error")
        end
        return
    end
    local text = Util.trim(self.input.Text or "")
    if text == "" then
        return
    end
    if utf8Len(text) > 2000 then
        if self.ctx.toast then
            self.ctx.toast("Сообщение длиннее 2000 символов", "error")
        end
        return
    end
    local editingId = self.editingId
    local channel = self.channel
    local gen = self.generation
    self.sending = true
    self:updateSendButton()
    Util.spawn(function()
        local data, err
        if editingId then
            data, err = Net.editMessage(editingId, text)
        else
            data, err = Net.sendMessage(channel, text)
        end
        self.sending = false
        if gen ~= self.generation or channel ~= self.channel then
            return
        end
        if not data then
            self:updateSendButton()
            if self.ctx.toast then
                self.ctx.toast(tostring(err or "Не удалось отправить сообщение"), "error")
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
            self.ctx.toast("Нет соединения с сервером", "error")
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
                self.ctx.toast(tostring(err or "Не удалось поставить реакцию"), "error")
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
        self.loadMoreButton.Text = "Загрузка…"
    end
    Util.spawn(function()
        local data, err = Net.history(channel, 50, oldest)
        if gen ~= self.generation or channel ~= self.channel then
            return
        end
        self.loadingMore = false
        if not data then
            if self.loadMoreButton then
                self.loadMoreButton.Text = "Загрузить ещё сообщения"
            end
            if self.ctx.toast then
                self.ctx.toast(tostring(err or "Не удалось загрузить историю"), "error")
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
    if not selfUser or type(msg) ~= "table" or not msg.author then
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
    if msg.editedAt then
        parts[#parts + 1] = '<font color="#FFB454">(изменено)</font>'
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
        if self.ctx.openMessageMenu then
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

    local parsed = Markdown.parse(msg.text or "")
    local textLabel = Theme.label(content, parsed.rich, {
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        RichText = true,
        TextWrapped = true,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextYAlignment = Enum.TextYAlignment.Top,
        Font = F.regular,
        TextSize = 15,
        TextColor3 = Color3.fromRGB(228, 231, 240),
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
        avatar = avatar,
        msg = msg,
        parsed = parsed,
        isPing = isPing,
    }
    self:renderHeader(rowObj)
    self:renderCards(rowObj)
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
        local top = nextTop(26)
        local btn = Theme.button(cardsFrame, "Ссылка: " .. tostring(link.text), {
            Name = "DermoLinkCard",
            Position = UDim2.new(0, 0, 0, top),
            Size = UDim2.new(1, 0, 0, 26),
            BackgroundColor3 = C.panel2,
            TextXAlignment = Enum.TextXAlignment.Left,
            TextSize = 12,
            TextColor3 = C.link,
            TextTruncate = Enum.TextTruncate.AtEnd,
            ZIndex = 4,
        }, 6)
        Theme.pad(btn, 0, 9, 0, 9)
        btn.MouseButton1Click:Connect(function()
            local opened, copied = Util.openExternal(link.url)
            if copied and self.ctx.toast then
                self.ctx.toast("Ссылка скопирована в буфер обмена", "info")
            elseif not opened and not copied and self.ctx.toast then
                self.ctx.toast("Не удалось открыть ссылку", "error")
            end
        end)
        bindContext(btn, openMenu)
    end

    if parsed.hasJoin then
        local top = nextTop(64)
        local card = Theme.rounded(cardsFrame, {
            Name = "DermoJoinCard",
            Position = UDim2.new(0, 0, 0, top),
            Size = UDim2.new(1, 0, 0, 64),
            BackgroundColor3 = C.panel2,
            ZIndex = 4,
        }, 8)
        Theme.stroke(card, C.border, 1)
        local icon = Theme.create("ImageLabel", {
            Position = UDim2.new(0, 8, 0, 9),
            Size = UDim2.new(0, 46, 0, 46),
            BackgroundColor3 = C.input,
            BorderSizePixel = 0,
            Image = "",
            ZIndex = 5,
        }, card)
        Theme.corner(icon, 6)
        local nameLabel = Theme.label(card, "Загрузка игры…", {
            Position = UDim2.new(0, 64, 0, 10),
            Size = UDim2.new(1, -154, 0, 20),
            Font = F.semibold,
            TextSize = 14,
            TextTruncate = Enum.TextTruncate.AtEnd,
            ZIndex = 5,
        })
        local subLabel = Theme.label(card, "", {
            Position = UDim2.new(0, 64, 0, 32),
            Size = UDim2.new(1, -154, 0, 16),
            TextSize = 11,
            TextColor3 = C.muted,
            TextTruncate = Enum.TextTruncate.AtEnd,
            ZIndex = 5,
        })
        local placeId = tonumber(meta.placeId) or 0
        local playBtn = Theme.button(card, "Играть", {
            AnchorPoint = Vector2.new(1, 0.5),
            Position = UDim2.new(1, -10, 0.5, 0),
            Size = UDim2.new(0, 78, 0, 30),
            BackgroundColor3 = C.accent,
            TextColor3 = C.white,
            TextSize = 12,
            ZIndex = 5,
        }, 8)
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
                        nameLabel.Text = "Игра #" .. tostring(placeId)
                        subLabel.Text = "Информация об игре недоступна"
                    end
                end)
            end
        else
            nameLabel.Text = "Игра не указана"
            subLabel.Text = "@join без данных о месте"
            playBtn.Text = "Нет данных"
            playBtn.Active = false
            playBtn.BackgroundColor3 = C.panel2
        end
    end

    if parsed.hasMytime then
        local top = nextTop(60)
        local card = Theme.rounded(cardsFrame, {
            Name = "DermoMyTimeCard",
            Position = UDim2.new(0, 0, 0, top),
            Size = UDim2.new(1, 0, 0, 60),
            BackgroundColor3 = C.panel2,
            ClipsDescendants = true,
            ZIndex = 4,
        }, 8)
        Theme.stroke(card, C.border, 1)
        Theme.create("Frame", {
            Size = UDim2.new(0, 3, 1, 0),
            BackgroundColor3 = C.cyan,
            BorderSizePixel = 0,
            ZIndex = 5,
        }, card)
        Theme.label(card, "МЕСТНОЕ ВРЕМЯ ОТПРАВИТЕЛЯ", {
            Position = UDim2.new(0, 14, 0, 6),
            Size = UDim2.new(1, -28, 0, 14),
            Font = F.semibold,
            TextSize = 10,
            TextColor3 = C.muted,
            ZIndex = 5,
        })
        local tz = tonumber(meta.timezone) or 0
        local timeLabel = Theme.label(card, Util.formatTzClock(tz), {
            Position = UDim2.new(0, 14, 0, 19),
            Size = UDim2.new(0, 74, 0, 30),
            Font = F.bold,
            TextSize = 22,
            TextColor3 = C.cyan,
            ZIndex = 5,
        })
        local authorName = tostring(author.displayName or author.username or "Автор")
        Theme.label(card, "сейчас у " .. authorName .. " · " .. Util.formatOffset(tz), {
            Position = UDim2.new(0, 90, 0, 26),
            Size = UDim2.new(1, -104, 0, 18),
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


