-- Headless integration test: loads built chat.lua against a real local server.py.
-- Usage: lua tests/test_client.lua <serverUrl> <aliceId> <aliceName> <bobId> <bobName>
local serverUrl = arg[1] or "http://127.0.0.1:19876"
local aliceId = tonumber(arg[2]) or 1001
local aliceName = arg[3] or "Alice"
local bobId = tonumber(arg[4]) or 1002
local bobName = arg[5] or "Bob"

-- Note: src/ is intentionally NOT on package.path. The built chat.lua must be
-- fully self-contained and use its bundled modules only.
package.path = "./tests/?.lua;" .. package.path
local Mock = require("mock_roblox")
Mock.install({
    serverUrl = serverUrl,
    userId = aliceId,
    username = aliceName,
    displayName = "Алиса",
    placeId = 10,
    jobId = "job-alice",
})

local passed = 0
local function check(cond, msg)
    if not cond then
        error("FAIL: " .. tostring(msg), 2)
    end
    passed = passed + 1
end
local function eq(actual, expected, msg)
    if actual ~= expected then
        error("FAIL: " .. tostring(msg) .. "\n  expected: " .. tostring(expected) .. "\n  actual:   " .. tostring(actual), 2)
    end
    passed = passed + 1
end
local function wait(seconds)
    Mock.runFor(seconds or 0.5)
end
local function findRowWithText(chat, needle)
    for _, row in pairs(chat.rows) do
        if row.textLabel and tostring(row.textLabel.Text):find(needle, 1, true) then
            return row
        end
    end
    return nil
end
local function findLabel(root, needle)
    for _, inst in ipairs(root:GetDescendants()) do
        if inst.ClassName == "TextLabel" or inst.ClassName == "TextButton" then
            if inst.Text and tostring(inst.Text):find(needle, 1, true) then
                return inst
            end
        end
    end
    return nil
end
local function click(inst)
    -- Labels inside buttons are not clickable themselves in production; clicking
    -- their area hits the parent button. Mirror that in the mock.
    if inst and inst.ClassName == "TextLabel" and inst.Parent and inst.Parent.ClassName == "TextButton" then
        inst = inst.Parent
    end
    Mock.fire(inst, "MouseButton1Click")
end
local function api(method, path, token, body)
    local headers = { ["Accept"] = "application/json", ["Content-Type"] = "application/json" }
    if token then
        headers["X-Dermo-Token"] = token
    end
    local res = Mock.rawHttp(method, serverUrl .. path, headers, body)
    check(res and res.StatusCode and res.StatusCode >= 200 and res.StatusCode < 300,
        method .. " " .. path .. " -> " .. tostring(res and res.StatusCode) .. " " .. tostring(res and res.Body))
    local decoded = Mock.JSON.decode(res.Body)
    check(decoded and decoded.ok, "api ok for " .. path .. ": " .. tostring(res.Body))
    return decoded
end

-- Boot -------------------------------------------------------------------------
local globalsBefore = {}
for k in pairs(_G) do
    globalsBefore[k] = true
end
local chunk, loadErr = loadfile("chat.lua")
check(chunk ~= nil, "load chat.lua: " .. tostring(loadErr))
chunk()
wait(0.5)

local ALLOWED_GLOBALS = { DermoApp = true }
local leaked = {}
for k in pairs(_G) do
    if not globalsBefore[k] and not ALLOWED_GLOBALS[k] then
        leaked[#leaked + 1] = tostring(k)
    end
end
check(#leaked == 0, "chat.lua leaked globals: " .. table.concat(leaked, ", "))

local app = _G.DermoApp
check(type(app) == "table", "DermoApp created")
check(app.running == true, "app running")
check(app.state.connected == true, "connected to server: " .. tostring(app.lastConnectError))
eq(app.state.self.id, aliceId, "self id")
eq(app.state.self.username, aliceName, "self username")
check(app.chat ~= nil, "chat view exists")
check(app.chat.loaded == true, "global history loaded")
eq(app.chat.channel, "global", "default channel")
check(app.root ~= nil and app.root.Parent ~= nil, "root mounted")
check(#Mock.coreGuiEnabledCalls > 0 and Mock.coreGuiEnabledCalls[1].enabled == false, "core chat hidden")
check(app.panelVisible == true, "panel visible")

-- Restart guard: loading again must not create a second app --------------------
chunk()
check(_G.DermoApp == app, "second load keeps existing app")

-- Send a message through the composer UI ---------------------------------------
app.chat.input.Text = "Привет из **Dermo** @join @mytime"
Mock.fire(app.chat.sendButton, "MouseButton1Click")
wait(0.3)
eq(app.chat.input.Text, "", "input cleared after send")
local sentRow = findRowWithText(app.chat, "<b>Dermo</b>")
check(sentRow ~= nil, "sent message row rendered")
-- @join and @mytime produce cards on the author's own message.
check(sentRow.cardsFrame.Visible == true, "cards visible for @join/@mytime")
check(sentRow.cardsFrame:FindFirstChild("DermoJoinCard", true) ~= nil, "join card created")
check(sentRow.cardsFrame:FindFirstChild("DermoMyTimeCard", true) ~= nil, "mytime card created")

-- Bob joins, friends Alice, then sends a ping message ---------------------------
local bob = api("POST", "/api/join", nil, {
    userId = bobId,
    username = bobName,
    displayName = "Боб",
    placeId = 10,
    jobId = "job-bob",
    timezone = -180,
})
local bobToken = bob.token
check(type(bobToken) == "string" and #bobToken > 10, "bob token")

-- Alice adds Bob as a friend through the Friends tab UI.
app:setTab("friends")
wait(0.1)
app.friendInput.Text = "@Bob"
click(app.addFriendButton)
wait(0.5)
local addedBob = false
for _, f in ipairs(app.state.friends) do
    if f.id == bobId then
        addedBob = true
    end
end
check(addedBob, "bob added as friend via UI")

-- Go to another tab so Bob's ping is not immediately marked read.
app:setTab("settings")
wait(0.1)
local pingText = string.format("Эй @%s, глянь **жирный** *италикс* __ундерлайн__ ~зачёркнуто~ [ссылка](https://example.com/x) @join @mytime", aliceName)
local pingRes = api("POST", "/api/messages", bobToken, { channel = "global", text = pingText })
local pingId = pingRes.message.id
wait(1.8)

check(app.state.pings.byChannel.global ~= nil and app.state.pings.byChannel.global >= 1, "ping counted while away from global")
check((app.state.unread.global or 0) >= 1, "unread counted while away from global")
check((app.state.pings.total or 0) >= 1, "ping total badge")

-- Friends list updated with Bob from poll roster.
local bobFriend = nil
for _, f in ipairs(app.state.friends) do
    if f.id == bobId then
        bobFriend = f
    end
end
check(bobFriend ~= nil, "bob appeared in friends roster")

-- Back to global: message should render with markdown, ping highlight, [D] tag.
app:setTab("global")
wait(0.5)
check(app.chat.loaded == true, "chat reloaded on return to global")
local pingRow = app.chat.rows[pingId]
check(pingRow ~= nil, "ping message rendered after reload")
check(pingRow.isPing == true, "ping message flagged")
eq(tostring(pingRow.frame.BackgroundColor3), "#5C3A1C", "ping background orange (92,58,28)")
local rich = pingRow.textLabel.Text
check(rich:find("<b>жирный</b>", 1, true), "bold markdown rendered")
check(rich:find("<i>италикс</i>", 1, true), "italic markdown rendered")
check(rich:find("<u>ундерлайн</u>", 1, true), "underline markdown rendered")
check(rich:find("<s>зачёркнуто</s>", 1, true), "strike markdown rendered")
check(not rich:find("https://example.com/x", 1, true), "link url hidden in rich text")
check(pingRow.cardsFrame.Visible == true, "link/join/mytime cards shown")
check(pingRow.cardsFrame:FindFirstChild("DermoLinkCard", true) ~= nil, "link card created")
check(pingRow.cardsFrame:FindFirstChild("DermoJoinCard", true) ~= nil, "join card created")
check(pingRow.cardsFrame:FindFirstChild("DermoMyTimeCard", true) ~= nil, "mytime card created")
check(pingRow.header.Text:find("[D]", 1, true) ~= nil, "online user has [D] prefix")

wait(0.5)
check((app.state.pings.byChannel.global or 0) == 0, "ping cleared after opening global")

-- Live message, edit, and reactions --------------------------------------------
app:setTab("global")
local bobMsg = api("POST", "/api/messages", bobToken, { channel = "global", text = "живое сообщение" })
local bobMsgId = bobMsg.message.id
wait(1.8)
local liveRow = app.chat.rows[bobMsgId]
check(liveRow ~= nil, "live message delivered by poll")
check(liveRow.textLabel.Text:find("живое сообщение", 1, true) ~= nil, "live message text")

local edited = api("POST", "/api/messages/edit", bobToken, { messageId = bobMsgId, text = "исправленное сообщение" })
check(edited.message.editedAt ~= nil, "server edit timestamp")
wait(1.8)
liveRow = app.chat.rows[bobMsgId]
check(liveRow.textLabel.Text:find("исправленное сообщение", 1, true) ~= nil, "edit delivered live")
check(liveRow.header.Text:find("(изменено)", 1, true) ~= nil, "edited marker shown")

api("POST", "/api/messages/react", bobToken, { messageId = bobMsgId, emoji = "🔥" })
wait(1.8)
check(app.chat.byId[bobMsgId].reactions["🔥"] ~= nil, "reaction delivered live")
check(liveRow.reactionsFrame.Visible == true, "reactions frame visible")

-- Alice reacts through ChatView API; toggling twice on/off.
app.chat:toggleReaction(app.chat.byId[bobMsgId], "👍")
wait(0.2)
check(app.chat.byId[bobMsgId].reactions["👍"] ~= nil, "own reaction added")
app.chat:toggleReaction(app.chat.byId[bobMsgId], "👍")
wait(0.2)
check(app.chat.byId[bobMsgId].reactions["👍"] == nil, "own reaction removed")

-- Context menu opens via right click and shows Reactions / Profile (not Edit on Bob's message).
Mock.fire(liveRow.frame, "MouseButton2Click")
wait(0.05)
check(app.menuLayer ~= nil and app.menuLayer.Visible == true, "context menu visible")
check(findLabel(app.menuLayer, "Reactions") ~= nil, "context menu has Reactions")
check(findLabel(app.menuLayer, "Профиль автора") ~= nil, "context menu has profile action")
check(findLabel(app.menuLayer, "Редактировать") == nil, "foreign message has no edit action")

-- Reactions submenu: click "Reactions", then pick an emoji from the grid.
local reactionsEntry = findLabel(app.menuLayer, "Reactions")
click(reactionsEntry)
wait(0.05)
check(findLabel(app.menuLayer, "Reactions") ~= nil, "reactions submenu open")
-- Find the 42px-wide emoji button by its text.
local fireBtn = nil
for _, inst in ipairs(app.menuLayer:GetDescendants()) do
    if inst.ClassName == "TextButton" and inst.Text == "🔥" then
        fireBtn = inst
        break
    end
end
check(fireBtn ~= nil, "emoji button present in reactions menu")
click(fireBtn)
wait(0.3)
check(app.menuLayer.Visible == false, "menu closed after reaction")
local fireUsers = app.chat.byId[bobMsgId].reactions["🔥"]
check(type(fireUsers) == "table" and #fireUsers == 2, "reaction from UI added alongside Bob's")
local hasAlice = false
for _, uid in ipairs(fireUsers) do
    if uid == aliceId then hasAlice = true end
end
check(hasAlice, "own reaction stored by server")

-- @join card: game info loaded, Play button teleports to sender's place/job.
local joinCard = nil
for _, inst in ipairs(app.chat.rows[pingId].cardsFrame:GetChildren()) do
    if inst.Name == "DermoJoinCard" then
        joinCard = inst
        break
    end
end
check(joinCard ~= nil, "join card present")
check(findLabel(joinCard, "Place 10") ~= nil, "join card shows game info")
local playBtn = findLabel(joinCard, "Играть")
check(playBtn ~= nil, "join card has play button")
click(playBtn)
wait(0.1)
check(#Mock.teleports == 1, "teleport called once")
eq(Mock.teleports[1].method, "TeleportToPlaceInstance", "teleport uses sender job id")
eq(Mock.teleports[1].placeId, 10, "teleport place id")
eq(Mock.teleports[1].jobId, "job-bob", "teleport job id")

-- Link card opens the external URL.
local linkCard = pingRow.cardsFrame:FindFirstChild("DermoLinkCard", true)
check(linkCard ~= nil, "link card present")
click(linkCard)
wait(0.05)
check(#Mock.openedUrls == 1 and Mock.openedUrls[1] == "https://example.com/x", "link opens in browser")

-- Own message can enter edit mode.
local ownId = sentRow.id
Mock.fire(app.chat.rows[ownId].frame, "MouseButton2Click")
wait(0.05)
local editBtn = findLabel(app.menuLayer, "Редактировать")
check(editBtn ~= nil, "own message has edit action")
click(editBtn)
wait(0.1)
eq(app.chat.editingId, ownId, "edit mode active")
check(app.chat.editBanner.Visible == true, "edit banner visible")
app.chat.input.Text = "Отредактировано из UI"
click(app.chat.sendButton)
wait(0.3)
eq(app.chat.editingId, nil, "edit mode exited")
check(app.chat.byId[ownId].text == "Отредактировано из UI", "message edited from UI")
check(app.chat.byId[ownId].editedAt ~= nil, "UI edit has editedAt")

-- Profile panel opens for Bob and loads data.
local bobRow = app.chat.rows[bobMsgId]
click(bobRow.header)
wait(0.5)
check(app.profile ~= nil, "profile controller exists")
check(app.profile.layer ~= nil and app.profile.layer.Visible == true, "profile panel visible")
check(tostring(app.profile.nameLabel.Text):find("Боб", 1, true) ~= nil or tostring(app.profile.usernameLabel.Text):find(bobName, 1, true) ~= nil, "profile data loaded")
check(app.profile.friendButton ~= nil, "profile has friend button")
eq(app.profile.friendButton.Text, "Удалить из друзей", "profile reflects existing friendship")
click(app.profile.friendButton)
wait(0.4)
check(app.profile.friendButton.Text == "Добавить в друзья", "profile friend removed via UI")
local stillFriend = false
for _, f in ipairs(app.state.friends) do
    if f.id == bobId then stillFriend = true end
end
check(not stillFriend, "friends list updated after profile removal")
click(app.profile.friendButton)
wait(0.4)
eq(app.profile.friendButton.Text, "Удалить из друзей", "profile friend added back via UI")
app.profile:close()

-- Friends tab: add Carol (already joined via API) by name through the UI.
app:setTab("friends")
wait(0.1)
local carol = api("POST", "/api/join", nil, {
    userId = 1003,
    username = "Carol",
    displayName = "Кэрол",
    placeId = 20,
    jobId = "job-carol",
    timezone = 60,
})
check(carol.token ~= nil, "carol joined")
app.friendInput.Text = "@Carol"
click(app.addFriendButton)
wait(0.5)
local foundCarol = false
for _, f in ipairs(app.state.friends) do
    if f.username == "Carol" then
        foundCarol = true
    end
end
check(foundCarol, "friend added by name via UI")

-- Open DM with Bob and send a direct message.
app:setTab("dm")
wait(0.2)
local bobItemBtn = nil
for _, btn in ipairs(app.dmListContent:GetChildren()) do
    if btn.ClassName == "TextButton" then
        -- Cards include avatar/name; identify by descendant label.
        for _, d in ipairs(btn:GetDescendants()) do
            if d.Text and tostring(d.Text):find("Боб", 1, true) then
                bobItemBtn = btn
                break
            end
        end
    end
end
check(bobItemBtn ~= nil, "bob DM item in list")
click(bobItemBtn)
wait(0.4)
eq(app.chat.channel, string.format("dm:%d:%d", math.min(aliceId, bobId), math.max(aliceId, bobId)), "DM channel opened")
app.chat.input.Text = "Привет в личке @Bob"
click(app.chat.sendButton)
wait(0.4)
local dmFound = false
for _, msg in ipairs(app.chat.messages) do
    if tostring(msg.text):find("Привет в личке", 1, true) then
        dmFound = true
    end
end
check(dmFound, "DM message rendered")
local bobDmPing = api("GET", "/api/bootstrap", bobToken)
check(bobDmPing.pings.byChannel[string.format("dm:%d:%d", math.min(aliceId, bobId), math.max(aliceId, bobId))] ~= nil, "Bob received DM ping")

-- Group create via UI modal and send a group message.
app:setTab("groups")
wait(0.2)
check(app.groupCreateBtn ~= nil, "group create button")
click(app.groupCreateBtn)
wait(0.1)
check(app.groupModal ~= nil and app.modalLayer.Visible == true, "group modal open")
app.groupModal.nameBox.Text = "Тестовый отряд"
wait(0.1)
-- select Bob in member list
local bobCandidate = app.groupModal.candidatesContent:FindFirstChild("DermoGroupCandidate_" .. tostring(bobId))
check(bobCandidate ~= nil, "bob candidate row present in group modal")
click(bobCandidate)
wait(0.05)
check(app.groupModal.selected[bobId] == true, "bob selected in group modal")
app:submitGroupModal()
wait(0.6)
check(#app.state.groups == 1, "group created via UI")
eq(app.state.groups[1].name, "Тестовый отряд", "group name")
app:setTab("groups")
wait(0.2)
local grp = app.state.groups[1]
app:openGroup(grp)
wait(0.5)
check(app.chat.channel == "group:" .. grp.id, "group channel opened")
app.chat.input.Text = "Всем в группу @Bob"
click(app.chat.sendButton)
wait(0.5)
local groupFound = false
for _, msg in ipairs(app.chat.messages) do
    if tostring(msg.text):find("Всем в группу", 1, true) then
        groupFound = true
    end
end
check(groupFound, "group message rendered")

-- Group owner edits the group through header action -> modal.
local editGroupBtn = nil
for _, inst in ipairs(app.chat.actionsFrame:GetChildren()) do
    if inst.ClassName == "TextButton" and inst.Text == "Изменить" then
        editGroupBtn = inst
        break
    end
end
check(editGroupBtn ~= nil, "owner sees group edit action")
click(editGroupBtn)
wait(0.1)
check(app.groupModal ~= nil and app.groupModal.mode == "edit", "group edit modal open")
eq(app.groupModal.nameBox.Text, "Тестовый отряд", "group edit name prefilled")
check(app.groupModal.selected[bobId] == true, "group edit members preselected")
app.groupModal.nameBox.Text = "Новый отряд"
app:submitGroupModal()
wait(0.5)
check(#app.state.groups == 1 and app.state.groups[1].name == "Новый отряд", "group renamed via modal")
check(app.chat.titleLabel.Text:find("Новый отряд", 1, true) ~= nil, "group header updated after rename")

-- Owner deletes group via header action + confirmation dialog.
local deleteGroupBtn = nil
for _, inst in ipairs(app.chat.actionsFrame:GetChildren()) do
    if inst.ClassName == "TextButton" and inst.Text == "Удалить" then
        deleteGroupBtn = inst
        break
    end
end
check(deleteGroupBtn ~= nil, "owner sees group delete action")
click(deleteGroupBtn)
wait(0.1)
check(app.confirmLayer.Visible == true, "delete confirmation shown")
local confirmDelete = nil
for _, inst in ipairs(app.confirmLayer:GetDescendants()) do
    if inst.ClassName == "TextButton" and inst.Text == "Удалить" then
        confirmDelete = inst
        break
    end
end
check(confirmDelete ~= nil, "confirm delete button present")
click(confirmDelete)
wait(0.5)
check(#app.state.groups == 0, "group deleted via confirmation")
check(app.chat.frame.Visible == false, "conversation hidden after group deletion")

-- Autoexec setting writes stub file.
app:setTab("settings")
wait(0.1)
check(app.autoexecToggle ~= nil, "autoexec toggle present")
click(app.autoexecToggle.frame)
wait(0.2)
check(app.config.autoexec == true, "autoexec config enabled")
local autoexecPath = app.config.autoexecPath
check(type(autoexecPath) == "string" and #autoexecPath > 0, "autoexec path stored")
check(Mock.files[autoexecPath] ~= nil and Mock.files[autoexecPath]:find("Dermo", 1, true) ~= nil, "autoexec stub written")

-- Replace original chat toggle roundtrip.
click(app.replaceToggle.frame)
wait(0.1)
check(app.config.replaceOriginal == false, "replaceOriginal disabled")
check(#Mock.coreGuiEnabledCalls >= 2 and Mock.coreGuiEnabledCalls[#Mock.coreGuiEnabledCalls].enabled == true, "core chat restored")
click(app.replaceToggle.frame)
wait(0.1)
check(app.config.replaceOriginal == true, "replaceOriginal re-enabled")
check(Mock.coreGuiEnabledCalls[#Mock.coreGuiEnabledCalls].enabled == false, "core chat hidden again")

-- Destroy cleans up.
app:destroy()
wait(0.2)
check(_G.DermoApp == nil, "destroy clears global app")
check(app.root == nil, "destroy removes root")

print("test_client: " .. passed .. " checks passed; HTTP requests: " .. tostring(#Mock.requests))
