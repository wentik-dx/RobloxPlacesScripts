-- Dermo Chat: custom Roblox profile card (data comes from server.py -> Roblox API).
local Theme = require("theme")
local Util = require("util")
local Net = require("net")

local Profile = {}
Profile.__index = Profile

local C = Theme.C
local F = Theme.F

function Profile.new(root, ctx)
    local self = setmetatable({}, Profile)
    self.ctx = ctx
    self.visible = false
    self.requestId = 0
    self.current = nil
    self.userId = nil

    self.layer = Theme.create("Frame", {
        Size = UDim2.new(1, 0, 1, 0),
        BackgroundTransparency = 1,
        Visible = false,
        ZIndex = 100,
    }, root)

    local dim = Theme.button(self.layer, "", {
        Size = UDim2.new(1, 0, 1, 0),
        BackgroundColor3 = Color3.fromRGB(0, 0, 0),
        BackgroundTransparency = 0.45,
        ZIndex = 1,
    }, false)
    dim.MouseButton1Click:Connect(function()
        self:close()
    end)

    local card = Theme.rounded(self.layer, {
        Size = UDim2.new(0, 430, 0, 356),
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.new(0.5, 0, 0.5, 0),
        BackgroundColor3 = C.panel,
        ClipsDescendants = true,
        Active = true,
        ZIndex = 2,
    }, 14)
    Theme.stroke(card, C.border, 1)
    self.card = card

    Theme.create("Frame", {
        Size = UDim2.new(1, 0, 0, 82),
        BackgroundColor3 = Color3.fromRGB(56, 65, 122),
        BorderSizePixel = 0,
        ZIndex = 3,
    }, card)
    local decor = Theme.create("Frame", {
        Size = UDim2.new(0, 170, 0, 170),
        Position = UDim2.new(1, -90, 0, -95),
        BackgroundColor3 = Color3.fromRGB(88, 102, 178),
        BackgroundTransparency = 0.45,
        BorderSizePixel = 0,
        ZIndex = 4,
    }, card)
    Theme.corner(decor, 85)

    local closeBtn = Theme.button(card, "×", {
        Size = UDim2.new(0, 28, 0, 28),
        Position = UDim2.new(1, -12, 0, 12),
        BackgroundColor3 = Color3.fromRGB(30, 34, 62),
        TextSize = 20,
        Font = F.regular,
        ZIndex = 8,
    }, 14)
    closeBtn.MouseButton1Click:Connect(function()
        self:close()
    end)

    self.avatar, self.avatarFallback = Theme.avatar(card, { id = 0, displayName = "?" }, 74, nil, {
        Position = UDim2.new(0, 22, 0, 44),
        ZIndex = 6,
    })
    Theme.stroke(self.avatar, C.bg, 3)

    self.nameLabel = Theme.label(card, "Загрузка…", {
        Position = UDim2.new(0, 22, 0, 126),
        Size = UDim2.new(1, -44, 0, 28),
        Font = F.bold,
        TextSize = 22,
        TextTruncate = Enum.TextTruncate.AtEnd,
        ZIndex = 5,
    })
    self.usernameLabel = Theme.label(card, "", {
        Position = UDim2.new(0, 22, 0, 154),
        Size = UDim2.new(1, -44, 0, 18),
        TextSize = 14,
        TextColor3 = C.muted,
        ZIndex = 5,
    })
    self.statusLabel = Theme.label(card, "", {
        Position = UDim2.new(0, 22, 0, 178),
        Size = UDim2.new(1, -44, 0, 18),
        TextSize = 12,
        RichText = true,
        ZIndex = 5,
    })
    self.descriptionLabel = Theme.label(card, "", {
        Position = UDim2.new(0, 22, 0, 204),
        Size = UDim2.new(1, -44, 0, 62),
        TextSize = 13,
        TextWrapped = true,
        TextTruncate = Enum.TextTruncate.AtEnd,
        TextYAlignment = Enum.TextYAlignment.Top,
        ClipsDescendants = true,
        TextColor3 = Color3.fromRGB(205, 210, 222),
        ZIndex = 5,
    })
    self.joinedLabel = Theme.label(card, "", {
        Position = UDim2.new(0, 22, 0, 274),
        Size = UDim2.new(1, -44, 0, 16),
        TextSize = 12,
        TextColor3 = C.faint,
        ZIndex = 5,
    })

    self.dmButton = Theme.button(card, "Написать в DM", {
        Position = UDim2.new(0, 22, 1, -48),
        Size = UDim2.new(0, 128, 0, 32),
        BackgroundColor3 = C.accent,
        TextColor3 = C.white,
        TextSize = 13,
        ZIndex = 6,
    }, 8)
    self.dmButton.MouseButton1Click:Connect(function()
        if self.current and self.ctx.openDMWith then
            local user = {
                id = self.current.id,
                username = self.current.username,
                displayName = self.current.displayName,
            }
            self:close()
            self.ctx.openDMWith(user)
        end
    end)

    self.friendButton = Theme.button(card, "Добавить в друзья", {
        Position = UDim2.new(0, 158, 1, -48),
        Size = UDim2.new(0, 140, 0, 32),
        BackgroundColor3 = C.panel2,
        TextSize = 12,
        ZIndex = 6,
    }, 8)
    self.friendButton.MouseButton1Click:Connect(function()
        self:toggleFriend()
    end)

    self.robloxButton = Theme.button(card, "Roblox", {
        Position = UDim2.new(1, -122, 1, -48),
        Size = UDim2.new(0, 100, 0, 32),
        BackgroundColor3 = C.panel2,
        TextSize = 12,
        ZIndex = 6,
    }, 8)
    self.robloxButton.MouseButton1Click:Connect(function()
        local url = self.current and self.current.profileUrl
        if not url or url == "" then
            return
        end
        local opened, copied = Util.openExternal(url)
        if copied and self.ctx.toast then
            self.ctx.toast("Ссылка на профиль скопирована", "info")
        elseif not opened and not copied and self.ctx.toast then
            self.ctx.toast("Не удалось открыть ссылку", "error")
        end
    end)

    return self
end

function Profile:close()
    self.requestId = self.requestId + 1
    self.visible = false
    self.layer.Visible = false
    self.current = nil
end

function Profile:renderStatus(profile)
    local selfId = self.ctx.getSelfId and self.ctx.getSelfId() or nil
    local parts = {}
    if profile.online then
        parts[#parts + 1] = '<font color="#4ADE80">● в сети Dermo</font>'
    else
        parts[#parts + 1] = '<font color="#94A3B8">● не в сети Dermo</font>'
    end
    if profile.online and profile.sameServer then
        parts[#parts + 1] = '<font color="#FF9C38">● на том же сервере</font>'
    end
    if selfId and tonumber(profile.id) ~= tonumber(selfId) then
        if profile.isFriend then
            parts[#parts + 1] = '<font color="#70A8FF">● в друзьях</font>'
        else
            parts[#parts + 1] = '<font color="#94A3B8">● не в друзьях</font>'
        end
    end
    self.statusLabel.Text = table.concat(parts, "   ")
end

function Profile:render(profile)
    local selfId = self.ctx.getSelfId and self.ctx.getSelfId() or nil
    local isSelf = selfId and tonumber(profile.id) == tonumber(selfId)
    self.nameLabel.Text = profile.displayName or profile.username or ("User" .. tostring(profile.id))
    self.usernameLabel.Text = "@" .. tostring(profile.username or "unknown")
    self.descriptionLabel.Text = (profile.description and profile.description ~= "") and profile.description
        or "Описание профиля отсутствует"
    self.descriptionLabel.TextColor3 = (profile.description and profile.description ~= "")
        and Color3.fromRGB(205, 210, 222) or C.faint
    local created = Util.formatDateISO(profile.created or "")
    self.joinedLabel.Text = created ~= "" and ("Аккаунт Roblox создан: " .. created) or ""
    self.avatar.BackgroundColor3 = Color3.fromRGB(72, 91, 180)
    self.avatar.Image = ""
    self.avatarFallback.Visible = true
    local display = tostring(profile.displayName or profile.username or "?")
    self.avatarFallback.Text = display ~= "" and display:sub(1, 1):upper() or "?"
    local currentId = profile.id
    Theme.applyAvatarImage(self.avatar, self.avatarFallback, profile.id, profile.avatarUrl, function()
        return self.current ~= nil and self.current.id == currentId
    end)
    self:renderStatus(profile)
    if isSelf then
        self.dmButton.Visible = false
        self.friendButton.Visible = false
    else
        self.dmButton.Visible = true
        self.friendButton.Visible = true
        if profile.isFriend then
            self.friendButton.Text = "Удалить из друзей"
            self.friendButton.BackgroundColor3 = C.redDim
        else
            self.friendButton.Text = "Добавить в друзья"
            self.friendButton.BackgroundColor3 = C.panel2
        end
        self.friendButton.Active = true
    end
end

function Profile:toggleFriend()
    if not self.current then
        return
    end
    if self.friendBusy then
        return
    end
    self.friendBusy = true
    local profile = self.current
    local reqId = self.requestId
    self.friendButton.Text = "..."
    self.friendButton.Active = false
    Util.spawn(function()
        local data, err
        if profile.isFriend then
            data, err = Net.removeFriend(profile.id)
        else
            data, err = Net.addFriendById(profile.id)
        end
        self.friendBusy = false
        if reqId ~= self.requestId then
            return
        end
        self.friendButton.Active = true
        if data then
            profile.isFriend = not profile.isFriend
            if self.ctx.onFriendsUpdated then
                self.ctx.onFriendsUpdated(data.friends or {})
            end
            self:render(profile)
            self:renderStatus(profile)
            if self.ctx.toast then
                self.ctx.toast(
                    profile.isFriend and ("Добавлено в друзья: " .. tostring(profile.displayName))
                        or ("Удалено из друзей: " .. tostring(profile.displayName)),
                    "success"
                )
            end
        else
            self:render(profile)
            if self.ctx.toast then
                self.ctx.toast(tostring(err or "Не удалось изменить список друзей"), "error")
            end
        end
    end)
end

function Profile:open(userId, summary)
    userId = tonumber(userId)
    if not userId then
        return
    end
    self.requestId = self.requestId + 1
    local reqId = self.requestId
    self.userId = userId
    self.visible = true
    self.layer.Visible = true
    self.current = nil
    self.friendButton.Visible = false
    self.dmButton.Visible = false

    local placeholder = summary or { id = userId, username = "user" .. tostring(userId), displayName = "Загрузка…" }
    self.nameLabel.Text = placeholder.displayName or placeholder.username or ("User" .. tostring(userId))
    self.usernameLabel.Text = "@" .. tostring(placeholder.username or ("user" .. tostring(userId)))
    self.statusLabel.Text = ""
    self.descriptionLabel.Text = "Загрузка профиля…"
    self.descriptionLabel.TextColor3 = C.muted
    self.joinedLabel.Text = ""
    self.avatar.Image = ""
    self.avatarFallback.Visible = true
    local display = tostring(placeholder.displayName or placeholder.username or "?")
    self.avatarFallback.Text = display ~= "" and display:sub(1, 1):upper() or "?"
    Theme.applyAvatarImage(self.avatar, self.avatarFallback, userId, placeholder.avatarUrl, function()
        return reqId == self.requestId and self.visible and self.userId == userId
    end)

    Util.spawn(function()
        local data, err = Net.profile(userId)
        if reqId ~= self.requestId or not self.visible then
            return
        end
        if data and data.profile then
            self.current = data.profile
            self:render(data.profile)
        else
            self.nameLabel.Text = placeholder.displayName or placeholder.username or ("User" .. tostring(userId))
            self.usernameLabel.Text = "@" .. tostring(placeholder.username or "")
            self.descriptionLabel.Text = "Не удалось загрузить профиль: " .. tostring(err or "ошибка сети")
            self.descriptionLabel.TextColor3 = C.faint
            if self.ctx.toast then
                self.ctx.toast("Профиль недоступен: " .. tostring(err or "ошибка сети"), "error")
            end
        end
    end)
end

return Profile
