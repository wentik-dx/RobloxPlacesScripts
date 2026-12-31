--!nonstrict
--=====================================================================
--  UssiPlus Client v1.0.0 — enhanced UniversalSynSaveInstance runner
--  USSIPLUS_CLIENT
--
--  This file is NOT a standalone launcher. Put it on GitHub (raw) and
--  run UssiPlus/loader.lua in your executor. The loader fetches this
--  client with loadstring(game:HttpGet(...)) and calls it with Params.
--
--  What the client does:
--    * fetches the RbxDecomp USSI core (saveinstance.luau), patches its
--      decompiled-script header and README generator, compiles it;
--    * offloads heavy saves to USSI with custom options (offtimeout,
--      timeout, mode, safe mode, bytecode, asset scan/download, ...);
--    * shows a resizable, animated, draggable mini-flow HUD with live
--      progress for stages, scripts, assets, speed, ETA and output size;
--    * indexes referenced assets (asset id manifest) and optionally
--      downloads them into <OutputFolder>/Assets/<id>.<ext>;
--    * writes a README Script at the root of the saved place:
--        --[[
--              // Saved by @its_wentik
--              // Join us to copy games: discord.gg/65A8ueBgU2
--              // {timestamp}
--        ]]--
--      every decompiled script gets:
--        --[[
--              // Decompiled by @its_wentik
--              // Join us: discord.gg/65A8ueBgU2
--        ]]--
--=====================================================================

local CLIENT_MARKER = "USSIPLUS_CLIENT"
local CLIENT_VERSION = "1.0.0"

local DECOMPILED_HEADER = table.concat({
	"--[[",
	"      // Decompiled by @its_wentik",
	"      // Join us: discord.gg/65A8ueBgU2",
	"]]--",
}, "\n")

local README_HEADER_LINES = {
	"--[[",
	"      // Saved by @its_wentik",
	"      // Join us to copy games: discord.gg/65A8ueBgU2",
}

local function luaQuote(text)
	local s = tostring(text)
	s = string.gsub(s, "\\", "\\\\")
	s = string.gsub(s, '"', '\\"')
	s = string.gsub(s, "\r", "\\r")
	s = string.gsub(s, "\n", "\\n")
	return '"' .. s .. '"'
end

-- Pure string patcher: tested outside Roblox with lua 5.4 (see tests).
-- Replaces USSI's DECOMBLOX_HEADER constant and buildReadmeContent() with
-- the UssiPlus headers. Returns patchedSource, info | nil, err.
local function patchUssiSource(src, options)
	options = type(options) == "table" and options or {}
	if type(src) ~= "string" or #src < 5000 then
		return nil, "USSI source is empty or truncated"
	end
	local decompiledHeader = tostring(options.decompiledHeader or DECOMPILED_HEADER)
	local readmeDiscord = tostring(options.readmeDiscord or "discord.gg/65A8ueBgU2")

	if not string.find(src, "DECOMBLOX_HEADER", 1, true) then
		return nil, "USSI source has no DECOMBLOX_HEADER constant (RbxDecomp USSI core is required)"
	end
	if not string.find(src, "local function buildReadmeContent(taskId, dateText)", 1, true) then
		return nil, "USSI source has no buildReadmeContent() function"
	end

	local patched, headerCount = string.gsub(src, 'local DECOMBLOX_HEADER%s*=%s*"[^\n]-"', function()
		return "local DECOMBLOX_HEADER = " .. luaQuote(decompiledHeader)
	end, 1)
	if not headerCount or headerCount ~= 1 then
		return nil, "failed to locate DECOMBLOX_HEADER string literal"
	end

	local readmeFunction = table.concat({
		"local function buildReadmeContent(taskId, dateText)",
		"\t\tlocal stamp = (dateText and tostring(dateText) ~= \"\") and tostring(dateText) or nil",
		"\t\tif not stamp then",
		"\t\t\tlocal okDate, formatted = pcall(function()",
		"\t\t\t\treturn DateTime.now():FormatUniversalTime(\"LL LTS\", \"en-gb\") .. \" UTC\"",
		"\t\t\tend)",
		"\t\t\tstamp = (okDate and type(formatted) == \"string\" and formatted ~= \"\") and formatted or os.date(\"!%Y-%m-%d %H:%M:%S UTC\")",
		"\t\tend",
		"\t\treturn table.concat({",
		"\t\t\t\"--[[\",",
		"\t\t\t\"      // Saved by @its_wentik\",",
		"\t\t\t\"      // Join us to copy games: " .. string.gsub(readmeDiscord, "\\", "\\\\"):gsub('"', '\\"') .. "\",",
		"\t\t\t\"      // \" .. stamp,",
		"\t\t\t\"]]--\",",
		"\t\t}, \"\\n\")",
		"\tend",
	}, "\n")

	local startAt = string.find(patched, "local function buildReadmeContent(taskId, dateText)", 1, true)
	local endAt = string.find(patched, "local function cleanDecompiledSource(text)", 1, true)
	if not startAt or not endAt or endAt <= startAt then
		return nil, "failed to locate buildReadmeContent() boundaries"
	end
	patched = string.sub(patched, 1, startAt - 1) .. readmeFunction .. "\n\n\t" .. string.sub(patched, endAt)

	-- Make sure no default USSI/lua.expert credit survives at the header level.
	local info = {
		headerPatched = true,
		readmePatched = string.find(patched, "Saved by @its_wentik", 1, true) ~= nil,
		decompileHeader = decompiledHeader,
	}
	return patched, info
end

local function clamp(value, minValue, maxValue)
	if value < minValue then
		return minValue
	end
	if value > maxValue then
		return maxValue
	end
	return value
end

local placeNameCache = nil
local placeNameResolved = false

-- Newer Roblox DataModels ("Ugc" etc.) reject game.PlaceName with
-- "PlaceName is not a valid member of DataModel". Resolve it safely:
-- property (if exposed) -> MarketplaceService -> AssetService -> nil.
local function resolvePlaceName()
	if placeNameResolved then
		return placeNameCache
	end
	placeNameResolved = true
	local okProp, propName = pcall(function()
		return game.PlaceName
	end)
	if okProp and type(propName) == "string" and propName ~= "" then
		placeNameCache = propName
		return placeNameCache
	end
	local okMarket, productInfo = pcall(function()
		local marketplace = game:GetService("MarketplaceService")
		return marketplace:GetProductInfoAsync(tonumber(game.PlaceId) or 0)
	end)
	if okMarket and type(productInfo) == "table" then
		local okName, infoName = pcall(function()
			return productInfo.Name
		end)
		if okName and type(infoName) == "string" and infoName ~= "" then
			placeNameCache = infoName
			return placeNameCache
		end
	end
	local placeId = tonumber(game.PlaceId) or 0
	local okPlaces, pages = pcall(function()
		local assetService = game:GetService("AssetService")
		return assetService:GetGamePlacesAsync()
	end)
	if okPlaces and pages ~= nil then
		local scanOk = pcall(function()
			while true do
				local okPage, items = pcall(function()
					return pages:GetCurrentPage()
				end)
				if okPage and type(items) == "table" then
					for i = 1, #items do
						local entry = items[i]
						local okEntry, entryId, entryName = pcall(function()
							return entry.PlaceId, entry.Name
						end)
						if okEntry and entryId == placeId and type(entryName) == "string" and entryName ~= "" then
							placeNameCache = entryName
							return true
						end
					end
				end
				if placeNameCache then
					return true
				end
				local okFinished, finished = pcall(function()
					return pages.IsFinished
				end)
				if okFinished and finished then
					return false
				end
				local okAdvance = pcall(function()
					pages:AdvanceToNextPageAsync()
				end)
				if not okAdvance then
					return false
				end
			end
		end)
		if scanOk and placeNameCache then
			return placeNameCache
		end
	end
	return nil
end

local function resolvePlaceId()
	local ok, placeId = pcall(function()
		return game.PlaceId
	end)
	if ok then
		local n = tonumber(placeId)
		if n then
			return n
		end
	end
	local okGame, gameId = pcall(function()
		return game.GameId
	end)
	if okGame then
		local n = tonumber(gameId)
		if n then
			return n
		end
	end
	return 0
end

local function nowTimestamp()
	local ok, value = pcall(function()
		return DateTime.now():FormatUniversalTime("LL LTS", "en-gb") .. " UTC"
	end)
	if ok and type(value) == "string" and value ~= "" then
		return value
	end
	local okDate, fallback = pcall(os.date, "!%Y-%m-%d %H:%M:%S UTC")
	if okDate and type(fallback) == "string" and fallback ~= "" then
		return fallback
	end
	return "unknown time"
end

local function formatDuration(seconds)
	seconds = tonumber(seconds) or 0
	if seconds < 0 then
		seconds = 0
	end
	local total = math.floor(seconds + 0.5)
	local mins = math.floor(total / 60)
	local secs = total % 60
	if mins >= 60 then
		local hours = math.floor(mins / 60)
		mins = mins % 60
		return string.format("%d:%02d:%02d", hours, mins, secs)
	end
	return string.format("%02d:%02d", mins, secs)
end

local function formatBytes(size)
	size = tonumber(size)
	if not size or size < 0 then
		return "—"
	end
	local units = { "B", "KB", "MB", "GB" }
	local idx = 1
	while size >= 1024 and idx < #units do
		size = size / 1024
		idx = idx + 1
	end
	if idx == 1 then
		return string.format("%d %s", math.floor(size + 0.5), units[idx])
	end
	return string.format("%.1f %s", size, units[idx])
end

local function sanitizeName(text, fallback)
	local s = tostring(text or "")
	s = string.gsub(s, "[^%w_%-%. ]", "_")
	s = string.gsub(s, "%s+", "_")
	s = string.gsub(s, "^_+", "")
	s = string.gsub(s, "_+$", "")
	if s == "" then
		s = tostring(fallback or "place")
	end
	if #s > 64 then
		s = string.sub(s, 1, 64)
	end
	return s
end

local function jsonEscape(value)
	local s = tostring(value or "")
	s = string.gsub(s, "\\", "\\\\")
	s = string.gsub(s, '"', '\\"')
	s = string.gsub(s, "\n", "\\n")
	s = string.gsub(s, "\r", "\\r")
	s = string.gsub(s, "\t", "\\t")
	s = string.gsub(s, "%c", " ")
	return s
end

local function guessAssetExtension(data)
	if type(data) ~= "string" then
		return "bin"
	end
	if string.sub(data, 1, 8) == "\137PNG\r\n\026\n" then
		return "png"
	end
	if string.sub(data, 1, 2) == "\255\216" then
		return "jpg"
	end
	if string.sub(data, 1, 4) == "OggS" then
		return "ogg"
	end
	if string.sub(data, 1, 3) == "ID3" or string.byte(data, 1) == 255 then
		return "mp3"
	end
	if string.sub(data, 1, 4) == "RIFF" then
		return "wav"
	end
	if string.sub(data, 1, 4) == "GIF8" then
		return "gif"
	end
	return "bin"
end

local function extractAssetId(value)
	if type(value) ~= "string" or value == "" then
		return nil
	end
	local id = string.match(value, "rbxassetid://(%d+)")
	if not id then
		id = string.match(value, "asset/%?id=(%d+)")
	end
	if not id then
		id = string.match(value, "^%s*(%d+)%s*$")
	end
	return id
end

local ASSET_PROPS = {
	Decal = { "Texture" },
	Texture = { "Texture" },
	ImageLabel = { "Image" },
	ImageButton = { "Image" },
	SurfaceAppearance = { "ColorMap", "AlphaMap", "NormalMap", "MetalnessMap", "RoughnessMap" },
	MeshPart = { "MeshId", "TextureID" },
	SpecialMesh = { "MeshId", "TextureId" },
	Sound = { "SoundId" },
	Animation = { "AnimationId" },
	Sky = { "SkyboxBk", "SkyboxDn", "SkyboxFt", "SkyboxLf", "SkyboxRt", "SkyboxUp" },
	ParticleEmitter = { "Texture" },
	Trail = { "Texture" },
	Beam = { "Texture" },
	Fire = { "Texture" },
	Smoke = { "Texture" },
	Tool = { "TextureId" },
	MaterialVariant = { "ColorMap", "MetalnessMap", "NormalMap", "RoughnessMap" },
	VideoFrame = { "Video" },
}

local function assetKind(className, propertyName)
	if className == "Sound" then
		return "sound"
	end
	if className == "Animation" then
		return "animation"
	end
	if className == "VideoFrame" then
		return "video"
	end
	if className == "Sky" then
		return "sky"
	end
	if className == "MeshPart" or className == "SpecialMesh" then
		if propertyName == "MeshId" then
			return "mesh"
		end
		return "image"
	end
	return "image"
end

-- ───────────────────────────── HUD ─────────────────────────────
-- Resizable, draggable, collapsible animated mini-flow overlay.
-- Uses a single RenderStepped loop; all public methods are no-ops after
-- destroy() or when Hud = false (NULL_HUD).

local THEMES = {
	violet = { name = "violet", accent = Color3.fromRGB(139, 108, 255), accent2 = Color3.fromRGB(96, 165, 250), shine = Color3.fromRGB(221, 214, 254) },
	cyan = { name = "cyan", accent = Color3.fromRGB(34, 211, 238), accent2 = Color3.fromRGB(59, 130, 246), shine = Color3.fromRGB(207, 250, 254) },
	emerald = { name = "emerald", accent = Color3.fromRGB(52, 211, 153), accent2 = Color3.fromRGB(16, 185, 129), shine = Color3.fromRGB(209, 250, 229) },
	rose = { name = "rose", accent = Color3.fromRGB(244, 114, 182), accent2 = Color3.fromRGB(239, 68, 68), shine = Color3.fromRGB(252, 231, 243) },
	amber = { name = "amber", accent = Color3.fromRGB(251, 191, 36), accent2 = Color3.fromRGB(249, 115, 22), shine = Color3.fromRGB(254, 243, 199) },
}
local THEME_ORDER = { "violet", "cyan", "emerald", "rose", "amber" }

local HUD_STAGES = { "load", "index", "scripts", "save", "assets", "done" }
local HUD_STAGE_LABELS = { load = "LOAD", index = "INDEX", scripts = "CODE", save = "SAVE", assets = "ASSET", done = "DONE" }
local HUD_WEIGHTS = { load = 4, index = 8, scripts = 56, save = 16, assets = 12, done = 4 }

local NULL_HUD = setmetatable({}, {
	__index = function()
		return function()
			return nil
		end
	end,
})

local HUD = {}
HUD.__index = HUD

local function makeInstance(className, props, parent)
	local inst = Instance.new(className)
	if props then
		for key, value in pairs(props) do
			inst[key] = value
		end
	end
	if parent then
		inst.Parent = parent
	end
	return inst
end

local function getViewportSize()
	local ok, size = pcall(function()
		local camera = workspace.CurrentCamera
		if camera then
			local vs = camera.ViewportSize
			if vs and vs.X > 0 and vs.Y > 0 then
				return vs
			end
		end
		return nil
	end)
	if ok and size then
		return size
	end
	return Vector2.new(1280, 720)
end

local function pointerPosition(input, uis)
	if input and input.UserInputType == Enum.UserInputType.Touch then
		local p = input.Position
		return Vector2.new(p.X, p.Y)
	end
	return uis:GetMouseLocation()
end

function HUD.new(opts)
	opts = type(opts) == "table" and opts or {}
	local self = setmetatable({
		destroyed = false,
		closed = false,
		collapsed = opts.startCollapsed == true,
		resizable = opts.resizable ~= false,
		title = tostring(opts.title or "UssiPlus"),
		version = tostring(opts.version or CLIENT_VERSION),
		w = 430,
		h = 286,
		expandedH = 286,
		minW = 340,
		minH = 246,
		maxW = 900,
		maxH = 640,
		progress = 0,
		phase = 0,
		shimmerPhase = 0,
		startedAt = os.clock(),
		finishTime = nil,
		working = false,
		stageState = { load = "pending", index = "pending", scripts = "pending", save = "pending", assets = "pending", done = "pending" },
		stageFrac = { load = 0, index = 0, scripts = 0, save = 0, assets = 0, done = 0 },
		scripts = { done = 0, total = 0 },
		assets = { done = 0, total = 0, indexed = 0 },
		logs = {},
		pillFrames = {},
		logLabels = {},
		appliedW = 0,
		appliedH = 0,
		lastSlowPaint = 0,
		dragStart = nil,
		dragAbs = nil,
		resizeStart = nil,
	}, HUD)

	local themeKey = string.lower(tostring(opts.theme or "violet"))
	self.theme = THEMES[themeKey] or THEMES.violet
	self.themeIndex = 1
	for i = 1, #THEME_ORDER do
		if THEME_ORDER[i] == self.theme.name then
			self.themeIndex = i
		end
	end

	local viewport = getViewportSize()
	if viewport.X > 0 then
		self.maxW = math.max(self.minW, math.min(900, viewport.X - 16))
		self.maxH = math.max(self.minH, math.min(640, viewport.Y - 16))
		self.w = math.min(self.w, self.maxW)
		if not opts.startCollapsed then
			self.h = math.min(self.h, self.maxH)
			self.expandedH = self.h
		end
	end

	-- Parent: gethui() > PlayerGui > CoreGui
	local parent = nil
	pcall(function()
		if typeof(gethui) == "function" then
			parent = gethui()
		end
	end)
	if not parent then
		pcall(function()
			local player = game:GetService("Players").LocalPlayer
			if player then
				parent = player:FindFirstChild("PlayerGui") or player:WaitForChild("PlayerGui", 5)
			end
		end)
	end
	if not parent then
		pcall(function()
			parent = game:GetService("CoreGui")
		end)
	end
	if not parent then
		return nil
	end

	local gui = makeInstance("ScreenGui", {
		Name = "UssiPlusHUD",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		DisplayOrder = 999,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	}, nil)

	local shadow = makeInstance("Frame", {
		Name = "Shadow",
		AnchorPoint = Vector2.new(0, 0),
		Position = UDim2.new(0, 0, 0, 0),
		Size = UDim2.new(0, 0, 0, 0),
		BackgroundColor3 = Color3.fromRGB(0, 0, 0),
		BackgroundTransparency = 0.45,
		BorderSizePixel = 0,
		ZIndex = 1,
	}, gui)
	makeInstance("UICorner", { CornerRadius = UDim.new(0, 14) }, shadow)

	local panel = makeInstance("Frame", {
		Name = "Panel",
		AnchorPoint = Vector2.new(0, 0),
		Position = UDim2.new(0, 0, 0, 0),
		Size = UDim2.new(0, self.w, 0, self.h),
		BackgroundColor3 = Color3.fromRGB(12, 15, 23),
		BackgroundTransparency = 0.04,
		BorderSizePixel = 0,
		ClipsDescendants = true,
		Active = true,
		ZIndex = 2,
	}, gui)
	makeInstance("UICorner", { CornerRadius = UDim.new(0, 12) }, panel)
	local stroke = makeInstance("UIStroke", {
		Color = self.theme.accent,
		Thickness = 1,
		Transparency = 0.55,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}, panel)

	self.gui = gui
	self.shadow = shadow
	self.panel = panel
	self.stroke = stroke

	-- Title bar (draggable)
	local titleBar = makeInstance("Frame", {
		Name = "TitleBar",
		Position = UDim2.new(0, 0, 0, 0),
		Size = UDim2.new(1, 0, 0, 34),
		BackgroundTransparency = 1,
		Active = true,
		ZIndex = 3,
	}, panel)
	self.titleBar = titleBar

	local accentLine = makeInstance("Frame", {
		Name = "AccentLine",
		Position = UDim2.new(0, 12, 0, 33),
		Size = UDim2.new(1, -24, 0, 1),
		BackgroundColor3 = self.theme.accent,
		BackgroundTransparency = 0.65,
		BorderSizePixel = 0,
		ZIndex = 3,
	}, panel)
	self.accentLine = accentLine

	local logo = makeInstance("Frame", {
		Name = "Logo",
		Position = UDim2.new(0, 12, 0, 11),
		Size = UDim2.new(0, 12, 0, 12),
		BackgroundColor3 = self.theme.accent,
		BorderSizePixel = 0,
		ZIndex = 4,
	}, titleBar)
	makeInstance("UICorner", { CornerRadius = UDim.new(0, 4) }, logo)
	self.logo = logo

	local titleLabel = makeInstance("TextLabel", {
		Name = "Title",
		BackgroundTransparency = 1,
		Position = UDim2.new(0, 31, 0, 7),
		Size = UDim2.new(0, 82, 0, 20),
		Font = Enum.Font.GothamBold,
		TextSize = 14,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextColor3 = Color3.fromRGB(241, 245, 249),
		Text = self.title,
		TextTruncate = Enum.TextTruncate.AtEnd,
		ZIndex = 4,
	}, titleBar)
	self.titleLabel = titleLabel

	local versionChip = makeInstance("TextLabel", {
		Name = "Version",
		BackgroundColor3 = Color3.fromRGB(30, 36, 52),
		BackgroundTransparency = 0.25,
		Position = UDim2.new(0, 112, 0, 9),
		Size = UDim2.new(0, 46, 0, 16),
		Font = Enum.Font.GothamBold,
		TextSize = 9,
		TextColor3 = self.theme.accent,
		Text = "v" .. self.version,
		ZIndex = 4,
	}, titleBar)
	makeInstance("UICorner", { CornerRadius = UDim.new(0, 5) }, versionChip)
	self.versionChip = versionChip

	local statusChip = makeInstance("Frame", {
		Name = "StatusChip",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -60, 0, 8),
		Size = UDim2.new(0, 48, 0, 18),
		BackgroundColor3 = Color3.fromRGB(30, 36, 52),
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
		ZIndex = 4,
	}, titleBar)
	makeInstance("UICorner", { CornerRadius = UDim.new(0, 9) }, statusChip)
	local statusChipLabel = makeInstance("TextLabel", {
		Name = "Label",
		BackgroundTransparency = 1,
		Position = UDim2.new(0, 0, 0, 0),
		Size = UDim2.new(1, 0, 1, 0),
		Font = Enum.Font.GothamBold,
		TextSize = 8,
		TextColor3 = Color3.fromRGB(148, 163, 184),
		Text = "READY",
		ZIndex = 5,
	}, statusChip)
	self.statusChip = statusChip
	self.statusChipLabel = statusChipLabel

	local function addTitleButton(text, xOffset, callback)
		local btn = makeInstance("TextButton", {
			Name = "Btn" .. text,
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, xOffset, 0, 6),
			Size = UDim2.new(0, 22, 0, 22),
			BackgroundColor3 = Color3.fromRGB(30, 36, 52),
			BackgroundTransparency = 1,
			AutoButtonColor = false,
			Font = Enum.Font.GothamBold,
			TextSize = 14,
			TextColor3 = Color3.fromRGB(148, 163, 184),
			Text = text,
			ZIndex = 6,
		}, titleBar)
		makeInstance("UICorner", { CornerRadius = UDim.new(0, 6) }, btn)
		btn.MouseEnter:Connect(function()
			pcall(function()
				btn.BackgroundTransparency = 0.7
				btn.BackgroundColor3 = self.theme.accent
				btn.TextColor3 = Color3.fromRGB(255, 255, 255)
			end)
		end)
		btn.MouseLeave:Connect(function()
			pcall(function()
				btn.BackgroundTransparency = 1
				btn.TextColor3 = Color3.fromRGB(148, 163, 184)
			end)
		end)
		btn.Activated:Connect(function()
			pcall(callback)
		end)
		return btn
	end

	local collapseBtn = addTitleButton("-", -32, function()
		self:toggleCollapse()
	end)
	local closeBtn = addTitleButton("x", -8, function()
		self:destroy()
	end)
	self.collapseBtn = collapseBtn
	self.closeBtn = closeBtn

	-- Content root (below title bar); hidden when collapsed
	local content = makeInstance("Frame", {
		Name = "Content",
		Position = UDim2.new(0, 0, 0, 34),
		Size = UDim2.new(1, 0, 1, -34),
		BackgroundTransparency = 1,
		ZIndex = 3,
	}, panel)
	self.content = content

	-- Stage pills
	for i = 1, #HUD_STAGES do
		local key = HUD_STAGES[i]
		local pill = makeInstance("Frame", {
			Name = "Pill_" .. key,
			Position = UDim2.new((i - 1) / #HUD_STAGES, 2, 0, 6),
			Size = UDim2.new(1 / #HUD_STAGES, -4, 0, 18),
			BackgroundColor3 = Color3.fromRGB(20, 24, 34),
			BackgroundTransparency = 0.25,
			BorderSizePixel = 0,
			ZIndex = 4,
		}, content)
		makeInstance("UICorner", { CornerRadius = UDim.new(0, 6) }, pill)
		local dot = makeInstance("Frame", {
			Name = "Dot",
			AnchorPoint = Vector2.new(0, 0.5),
			Position = UDim2.new(0, 6, 0.5, 0),
			Size = UDim2.new(0, 6, 0, 6),
			BackgroundColor3 = Color3.fromRGB(58, 66, 82),
			BorderSizePixel = 0,
			ZIndex = 5,
		}, pill)
		makeInstance("UICorner", { CornerRadius = UDim.new(1, 0) }, dot)
		local label = makeInstance("TextLabel", {
			Name = "Label",
			BackgroundTransparency = 1,
			Position = UDim2.new(0, 16, 0, 0),
			Size = UDim2.new(1, -18, 1, 0),
			Font = Enum.Font.GothamBold,
			TextSize = 9,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextColor3 = Color3.fromRGB(107, 115, 133),
			Text = HUD_STAGE_LABELS[key],
			TextTruncate = Enum.TextTruncate.AtEnd,
			ZIndex = 5,
		}, pill)
		self.pillFrames[key] = { frame = pill, dot = dot, label = label }
	end

	-- Progress track
	local track = makeInstance("Frame", {
		Name = "Track",
		Position = UDim2.new(0, 12, 0, 30),
		Size = UDim2.new(1, -64, 0, 8),
		BackgroundColor3 = Color3.fromRGB(27, 34, 48),
		BorderSizePixel = 0,
		ClipsDescendants = true,
		ZIndex = 4,
	}, content)
	makeInstance("UICorner", { CornerRadius = UDim.new(1, 0) }, track)

	local fill = makeInstance("Frame", {
		Name = "Fill",
		Size = UDim2.new(0, 0, 1, 0),
		BackgroundColor3 = self.theme.accent,
		BorderSizePixel = 0,
		ZIndex = 5,
	}, track)
	makeInstance("UICorner", { CornerRadius = UDim.new(1, 0) }, fill)
	local fillGradient = makeInstance("UIGradient", {
		Color = ColorSequence.new(self.theme.accent2, self.theme.accent),
		Rotation = 0,
	}, fill)

	local shimmer = makeInstance("Frame", {
		Name = "Shimmer",
		AnchorPoint = Vector2.new(0, 0),
		Position = UDim2.new(0, 0, 0, 0),
		Size = UDim2.new(0, 46, 1, 0),
		BackgroundColor3 = self.theme.shine,
		BackgroundTransparency = 0.65,
		BorderSizePixel = 0,
		Visible = false,
		ZIndex = 6,
	}, track)
	makeInstance("UICorner", { CornerRadius = UDim.new(1, 0) }, shimmer)

	local percentLabel = makeInstance("TextLabel", {
		Name = "Percent",
		AnchorPoint = Vector2.new(1, 0),
		BackgroundTransparency = 1,
		Position = UDim2.new(1, -12, 0, 25),
		Size = UDim2.new(0, 44, 0, 18),
		Font = Enum.Font.GothamBold,
		TextSize = 12,
		TextXAlignment = Enum.TextXAlignment.Right,
		TextColor3 = Color3.fromRGB(226, 232, 240),
		Text = "0%",
		ZIndex = 5,
	}, content)

	self.track = track
	self.fill = fill
	self.fillGradient = fillGradient
	self.shimmer = shimmer
	self.percentLabel = percentLabel

	-- Status row: left = current stage text, right = elapsed/speed/ETA
	local statusLabel = makeInstance("TextLabel", {
		Name = "Status",
		BackgroundTransparency = 1,
		Position = UDim2.new(0, 12, 0, 43),
		Size = UDim2.new(1, -200, 0, 14),
		Font = Enum.Font.Gotham,
		TextSize = 10,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextColor3 = Color3.fromRGB(148, 163, 184),
		Text = "Starting...",
		TextTruncate = Enum.TextTruncate.AtEnd,
		ZIndex = 4,
	}, content)
	local timingLabel = makeInstance("TextLabel", {
		Name = "Timing",
		AnchorPoint = Vector2.new(1, 0),
		BackgroundTransparency = 1,
		Position = UDim2.new(1, -12, 0, 43),
		Size = UDim2.new(0, 180, 0, 14),
		Font = Enum.Font.Code,
		TextSize = 10,
		TextXAlignment = Enum.TextXAlignment.Right,
		TextColor3 = Color3.fromRGB(125, 136, 158),
		Text = "00:00  •  0.0/s",
		TextTruncate = Enum.TextTruncate.AtEnd,
		ZIndex = 4,
	}, content)
	self.statusLabel = statusLabel
	self.timingLabel = timingLabel

	-- Stat cards: Scripts / Assets / Speed / Size
	local cardKeys = { "scripts", "assets", "speed", "size" }
	local cardCaptions = { scripts = "SCRIPTS", assets = "ASSETS", speed = "SPEED", size = "SIZE" }
	local cardDefaults = { scripts = "0", assets = "0", speed = "0.0/s", size = "—" }
	self.statLabels = {}
	self.statCards = {}
	for i = 1, #cardKeys do
		local key = cardKeys[i]
		local card = makeInstance("Frame", {
			Name = "Card_" .. key,
			Position = UDim2.new(0, 12, 0, 61),
			Size = UDim2.new(0, 90, 0, 44),
			BackgroundColor3 = Color3.fromRGB(20, 25, 37),
			BackgroundTransparency = 0.15,
			BorderSizePixel = 0,
			ZIndex = 4,
		}, content)
		makeInstance("UICorner", { CornerRadius = UDim.new(0, 6) }, card)
		makeInstance("TextLabel", {
			Name = "Caption",
			BackgroundTransparency = 1,
			Position = UDim2.new(0, 7, 0, 3),
			Size = UDim2.new(1, -14, 0, 12),
			Font = Enum.Font.GothamBold,
			TextSize = 8,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextColor3 = Color3.fromRGB(100, 116, 139),
			Text = cardCaptions[key],
			ZIndex = 5,
		}, card)
		local value = makeInstance("TextLabel", {
			Name = "Value",
			BackgroundTransparency = 1,
			Position = UDim2.new(0, 7, 0, 15),
			Size = UDim2.new(1, -14, 0, 24),
			Font = Enum.Font.GothamBold,
			TextSize = 13,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextColor3 = Color3.fromRGB(226, 232, 240),
			Text = cardDefaults[key],
			TextTruncate = Enum.TextTruncate.AtEnd,
			ZIndex = 5,
		}, card)
		self.statLabels[key] = value
		self.statCards[key] = card
	end

	-- Live log panel
	local logPanel = makeInstance("Frame", {
		Name = "LogPanel",
		Position = UDim2.new(0, 12, 0, 114),
		Size = UDim2.new(1, -24, 1, -(114 + 38)),
		BackgroundColor3 = Color3.fromRGB(8, 11, 18),
		BackgroundTransparency = 0.1,
		BorderSizePixel = 0,
		ClipsDescendants = true,
		ZIndex = 4,
	}, content)
	makeInstance("UICorner", { CornerRadius = UDim.new(0, 6) }, logPanel)
	makeInstance("TextLabel", {
		Name = "LogCaption",
		BackgroundTransparency = 1,
		Position = UDim2.new(0, 8, 0, 2),
		Size = UDim2.new(0, 120, 0, 10),
		Font = Enum.Font.GothamBold,
		TextSize = 8,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextColor3 = Color3.fromRGB(71, 85, 105),
		Text = "LIVE LOG",
		ZIndex = 5,
	}, logPanel)
	for i = 1, 6 do
		local line = makeInstance("TextLabel", {
			Name = "LogLine" .. i,
			BackgroundTransparency = 1,
			Position = UDim2.new(0, 8, 0, 14 + (i - 1) * 14),
			Size = UDim2.new(1, -16, 0, 13),
			Font = Enum.Font.Code,
			TextSize = 10,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextColor3 = Color3.fromRGB(148, 163, 184),
			Text = "",
			TextTruncate = Enum.TextTruncate.AtEnd,
			Visible = false,
			ZIndex = 5,
		}, logPanel)
		self.logLabels[i] = line
	end
	self.logPanel = logPanel

	-- Footer
	local footer = makeInstance("Frame", {
		Name = "Footer",
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 0, 1, -4),
		Size = UDim2.new(1, 0, 0, 22),
		BackgroundTransparency = 1,
		ZIndex = 4,
	}, content)
	local footerLabel = makeInstance("TextLabel", {
		Name = "FooterLabel",
		BackgroundTransparency = 1,
		Position = UDim2.new(0, 12, 0, 0),
		Size = UDim2.new(1, -152, 0, 22),
		Font = Enum.Font.Gotham,
		TextSize = 9,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextColor3 = Color3.fromRGB(125, 136, 158),
		Text = "Ready",
		TextTruncate = Enum.TextTruncate.AtEnd,
		ZIndex = 5,
	}, footer)
	local function addFooterButton(text, xOffset, width, callback)
		local btn = makeInstance("TextButton", {
			Name = "FooterBtn_" .. text,
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, xOffset, 0, 0),
			Size = UDim2.new(0, width, 0, 22),
			BackgroundColor3 = Color3.fromRGB(24, 30, 44),
			BackgroundTransparency = 0.1,
			AutoButtonColor = false,
			Font = Enum.Font.GothamBold,
			TextSize = 9,
			TextColor3 = Color3.fromRGB(165, 175, 195),
			Text = text,
			ZIndex = 5,
		}, footer)
		makeInstance("UICorner", { CornerRadius = UDim.new(0, 5) }, btn)
		btn.MouseEnter:Connect(function()
			pcall(function()
				btn.BackgroundTransparency = 0.6
				btn.TextColor3 = Color3.fromRGB(255, 255, 255)
			end)
		end)
		btn.MouseLeave:Connect(function()
			pcall(function()
				btn.BackgroundTransparency = 0.1
				btn.TextColor3 = Color3.fromRGB(165, 175, 195)
			end)
		end)
		btn.Activated:Connect(function()
			pcall(callback)
		end)
		return btn
	end

	local copyBtn = addFooterButton("Copy log", -60, 66, function()
		self:copyLog()
	end)
	local themeBtn = addFooterButton("Theme", -6, 48, function()
		self:cycleTheme()
	end)
	self.footerLabel = footerLabel
	self.copyBtn = copyBtn
	self.themeBtn = themeBtn

	-- Resize handle
	local resizeHandle = makeInstance("TextButton", {
		Name = "ResizeHandle",
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, 0, 1, 0),
		Size = UDim2.new(0, 20, 0, 20),
		BackgroundTransparency = 1,
		AutoButtonColor = false,
		Font = Enum.Font.GothamBold,
		TextSize = 11,
		TextColor3 = self.theme.accent,
		Text = "◢",
		Visible = self.resizable,
		ZIndex = 10,
	}, panel)
	self.resizeHandle = resizeHandle

	-- Apply initial state
	if self.collapsed then
		self.h = 34
		content.Visible = false
		collapseBtn.Text = "+"
		resizeHandle.Visible = false
	end

	self:_applyLayout()
	self:_refreshPills()
	self:_updateStatusChip()

	gui.Parent = parent
	self.gui = gui

	-- Input: drag title bar, resize corner
	local uis = game:GetService("UserInputService")
	self.uis = uis

	titleBar.InputBegan:Connect(function(input)
		pcall(function()
			if self.destroyed then
				return
			end
			if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
				self.dragStart = pointerPosition(input, uis)
				local abs = panel.AbsolutePosition
				self.dragAbs = Vector2.new(abs.X, abs.Y)
			end
		end)
	end)

	if self.resizable then
		resizeHandle.InputBegan:Connect(function(input)
			pcall(function()
				if self.destroyed or self.collapsed then
					return
				end
				if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
					local viewport = getViewportSize()
					self.maxW = math.max(self.minW, math.min(900, viewport.X - 16))
					self.maxH = math.max(self.minH, math.min(640, viewport.Y - 16))
					self.resizeStart = {
						ptr = pointerPosition(input, uis),
						w = self.w,
						h = self.expandedH,
					}
				end
			end)
		end)
	end

	self.inputChangedConn = uis.InputChanged:Connect(function(input)
		if self.destroyed then
			return
		end
		pcall(function()
			local inputType = input.UserInputType
			if self.dragAbs and (inputType == Enum.UserInputType.MouseMovement or inputType == Enum.UserInputType.Touch) then
				local ptr = pointerPosition(input, uis)
				local dx = ptr.X - self.dragStart.X
				local dy = ptr.Y - self.dragStart.Y
				local viewport = getViewportSize()
				local maxX = math.max(0, viewport.X - self.w)
				local maxY = math.max(0, viewport.Y - self.h)
				local x = clamp(self.dragAbs.X + dx, 0, maxX)
				local y = clamp(self.dragAbs.Y + dy, 0, maxY)
				panel.Position = UDim2.new(0, x, 0, y)
			elseif self.resizeStart and (inputType == Enum.UserInputType.MouseMovement or inputType == Enum.UserInputType.Touch) then
				local ptr = pointerPosition(input, uis)
				local dx = ptr.X - self.resizeStart.ptr.X
				local dy = ptr.Y - self.resizeStart.ptr.Y
				self.w = clamp(self.resizeStart.w + dx, self.minW, self.maxW)
				self.expandedH = clamp(self.resizeStart.h + dy, self.minH, self.maxH)
				if not self.collapsed then
					self.h = self.expandedH
				end
				self:_applyLayout()
			end
		end)
	end)

	self.inputEndedConn = uis.InputEnded:Connect(function(input)
		pcall(function()
			local inputType = input.UserInputType
			if inputType == Enum.UserInputType.MouseButton1 or inputType == Enum.UserInputType.Touch then
				self.dragStart = nil
				self.dragAbs = nil
				self.resizeStart = nil
			end
		end)
	end)

	self.renderConn = game:GetService("RunService").RenderStepped:Connect(function(dt)
		if self.destroyed then
			return
		end
		pcall(function()
			self:_render(dt)
		end)
	end)

	return self
end

local LOG_COLORS = {
	info = Color3.fromRGB(148, 163, 184),
	ok = Color3.fromRGB(134, 239, 172),
	cache = Color3.fromRGB(147, 197, 253),
	timeout = Color3.fromRGB(253, 211, 77),
	fail = Color3.fromRGB(252, 165, 165),
	skip = Color3.fromRGB(120, 130, 150),
	title = Color3.fromRGB(226, 232, 240),
}

function HUD:_applyLayout()
	if not self.panel then
		return
	end
	local w = self.w
	local h = self.h
	if not self.initialPositioned then
		self.initialPositioned = true
		local viewport = getViewportSize()
		local x = math.max(0, math.floor((viewport.X - w) / 2))
		local y = math.max(0, math.floor((viewport.Y - h) / 2))
		self.panel.Position = UDim2.new(0, x, 0, y)
	end
	if math.abs(w - self.appliedW) > 0.05 then
		self.appliedW = w
		self.panel.Size = UDim2.new(0, w, 0, h)
		if self.shadow then
			self.shadow.Size = UDim2.new(0, w, 0, h)
		end
		local usable = w - 24
		local gap = 6
		local cardW = (usable - gap * 3) / 4
		local order = { "scripts", "assets", "speed", "size" }
		for i = 1, #order do
			local card = self.statCards[order[i]]
			if card then
				local x = 12 + (i - 1) * (cardW + gap)
				card.Position = UDim2.new(0, x, 0, 61)
				card.Size = UDim2.new(0, cardW, 0, 44)
			end
		end
		self.logPanel.Size = UDim2.new(1, -24, 1, -(114 + 38))
		if self.footerLabel then
			self.footerLabel.Size = UDim2.new(1, -152, 0, 22)
		end
		self:_refreshLogs()
	end
	if math.abs(h - self.appliedH) > 0.05 then
		self.appliedH = h
		self.panel.Size = UDim2.new(0, w, 0, h)
		if self.shadow then
			self.shadow.Size = UDim2.new(0, w, 0, h)
		end
		self:_refreshLogs()
	end
end

function HUD:_updatePill(key)
	local pf = self.pillFrames[key]
	if not pf then
		return
	end
	local state = self.stageState[key]
	local theme = self.theme
	if state == "active" then
		pf.frame.BackgroundColor3 = theme.accent
		pf.frame.BackgroundTransparency = 0.78
		pf.dot.BackgroundColor3 = theme.accent
		pf.dot.BackgroundTransparency = 0.2
		pf.label.TextColor3 = Color3.fromRGB(255, 255, 255)
	elseif state == "done" then
		pf.frame.BackgroundColor3 = Color3.fromRGB(22, 33, 46)
		pf.frame.BackgroundTransparency = 0.25
		pf.dot.BackgroundColor3 = Color3.fromRGB(52, 211, 153)
		pf.dot.BackgroundTransparency = 0
		pf.label.TextColor3 = Color3.fromRGB(159, 176, 201)
	elseif state == "skip" then
		pf.frame.BackgroundColor3 = Color3.fromRGB(18, 21, 29)
		pf.frame.BackgroundTransparency = 0.45
		pf.dot.BackgroundColor3 = Color3.fromRGB(71, 85, 105)
		pf.dot.BackgroundTransparency = 0
		pf.label.TextColor3 = Color3.fromRGB(100, 110, 128)
	elseif state == "error" then
		pf.frame.BackgroundColor3 = Color3.fromRGB(48, 20, 24)
		pf.frame.BackgroundTransparency = 0.2
		pf.dot.BackgroundColor3 = Color3.fromRGB(239, 68, 68)
		pf.dot.BackgroundTransparency = 0
		pf.label.TextColor3 = Color3.fromRGB(252, 165, 165)
	else
		pf.frame.BackgroundColor3 = Color3.fromRGB(20, 24, 34)
		pf.frame.BackgroundTransparency = 0.25
		pf.dot.BackgroundColor3 = Color3.fromRGB(58, 66, 82)
		pf.dot.BackgroundTransparency = 0
		pf.label.TextColor3 = Color3.fromRGB(107, 115, 133)
	end
end

function HUD:_refreshPills()
	for i = 1, #HUD_STAGES do
		self:_updatePill(HUD_STAGES[i])
	end
end

function HUD:_updateStatusChip()
	if not self.statusChip or not self.statusChipLabel then
		return
	end
	local theme = self.theme
	if self.resultOk == true then
		self.statusChipLabel.Text = "DONE"
		self.statusChipLabel.TextColor3 = Color3.fromRGB(134, 239, 172)
		self.statusChip.BackgroundColor3 = Color3.fromRGB(20, 45, 34)
	elseif self.resultOk == false then
		self.statusChipLabel.Text = "ERROR"
		self.statusChipLabel.TextColor3 = Color3.fromRGB(252, 165, 165)
		self.statusChip.BackgroundColor3 = Color3.fromRGB(48, 20, 24)
	elseif self.working then
		self.statusChipLabel.Text = "RUNNING"
		self.statusChipLabel.TextColor3 = theme.accent
		self.statusChip.BackgroundColor3 = Color3.fromRGB(26, 30, 48)
	else
		self.statusChipLabel.Text = "READY"
		self.statusChipLabel.TextColor3 = Color3.fromRGB(148, 163, 184)
		self.statusChip.BackgroundColor3 = Color3.fromRGB(30, 36, 52)
	end
end

function HUD:_refreshLogs()
	local maxLines = math.floor((self.h - 200) / 14)
	if maxLines < 1 then
		maxLines = 1
	end
	if maxLines > 6 then
		maxLines = 6
	end
	for i = 1, 6 do
		local label = self.logLabels[i]
		if label then
			local entry = self.logs[i]
			if entry and i <= maxLines then
				label.Text = entry.text
				label.TextColor3 = LOG_COLORS[entry.kind] or LOG_COLORS.info
				label.Visible = true
			else
				label.Text = ""
				label.Visible = false
			end
		end
	end
end

function HUD:_updateTiming()
	local elapsed = (self.finishTime or os.clock()) - self.startedAt
	if elapsed < 0 then
		elapsed = 0
	end
	local done = self.scripts.done
	local total = self.scripts.total
	local speed = 0
	if elapsed > 0.05 and done > 0 then
		speed = done / elapsed
	end
	local suffix = ""
	if total > 0 and done < total and speed > 0.01 then
		suffix = "  •  ETA " .. formatDuration((total - done) / speed)
	end
	if self.timingLabel then
		self.timingLabel.Text = formatDuration(elapsed) .. "  •  " .. string.format("%.1f/s", speed) .. suffix
	end
	if self.statLabels.speed then
		self.statLabels.speed.Text = string.format("%.1f/s", speed)
	end
end

function HUD:_render(dt)
	dt = tonumber(dt) or 0.016
	if dt < 0 then
		dt = 0
	end
	if dt > 0.25 then
		dt = 0.25
	end
	self.phase = self.phase + dt

	local targetH = self.collapsed and 34 or self.expandedH
	if math.abs(self.h - targetH) > 0.15 then
		self.h = self.h + (targetH - self.h) * math.min(1, dt * 15)
	else
		self.h = targetH
	end

	if math.abs(self.h - self.appliedH) > 0.05 or math.abs(self.w - self.appliedW) > 0.05 then
		self:_applyLayout()
	end

	local totalPercent = 0
	for i = 1, #HUD_STAGES do
		local key = HUD_STAGES[i]
		local state = self.stageState[key]
		local weight = HUD_WEIGHTS[key]
		local frac = 0
		if state == "done" or state == "skip" then
			frac = 1
		elseif state == "error" then
			frac = 0.35 + 0.4 * (self.stageFrac[key] or 0)
		elseif state == "active" then
			if key == "load" or key == "save" then
				frac = 0.25 + 0.2 * (0.5 + 0.5 * math.sin(self.phase * 3))
			else
				frac = self.stageFrac[key] or 0
			end
		end
		totalPercent = totalPercent + weight * frac
	end
	if totalPercent > 100 then
		totalPercent = 100
	end
	self.progress = self.progress + (totalPercent - self.progress) * math.min(1, dt * 9)
	if self.progress < 0 then
		self.progress = 0
	elseif self.progress > 100 then
		self.progress = 100
	end
	if self.fill then
		self.fill.Size = UDim2.new(self.progress / 100, 0, 1, 0)
	end
	if self.percentLabel then
		self.percentLabel.Text = string.format("%d%%", math.floor(self.progress + 0.5))
	end

	if self.working and self.shimmer and self.track then
		self.shimmerPhase = (self.shimmerPhase + dt * 0.8) % 1
		local trackW = self.track.AbsoluteSize.X
		if trackW < 1 then
			trackW = math.max(40, self.w - 64)
		end
		local shimW = 46
		self.shimmer.Visible = true
		self.shimmer.Position = UDim2.new(0, -shimW + self.shimmerPhase * (trackW + shimW), 0, 0)
	elseif self.shimmer and self.shimmer.Visible then
		self.shimmer.Visible = false
	end

	local pulse = 0.15 + 0.55 * (0.5 + 0.5 * math.sin(self.phase * 6))
	for i = 1, #HUD_STAGES do
		local key = HUD_STAGES[i]
		if self.stageState[key] == "active" then
			local pf = self.pillFrames[key]
			if pf then
				pf.dot.BackgroundTransparency = pulse
			end
		end
	end

	if self.panel and self.shadow then
		local pos = self.panel.Position
		self.shadow.Position = UDim2.new(pos.X.Scale, pos.X.Offset + 4, pos.Y.Scale, pos.Y.Offset + 5)
	end

	if self.phase - self.lastSlowPaint >= 0.125 then
		self.lastSlowPaint = self.phase
		self:_updateTiming()
	end
end

function HUD:setStage(key, stateName)
	if self.destroyed or not self.pillFrames[key] then
		return
	end
	self.stageState[key] = stateName
	if stateName == "done" or stateName == "skip" then
		self.stageFrac[key] = 1
	end
	if stateName == "active" and key ~= "done" then
		self.working = true
		self.resultOk = nil
	end
	self:_updatePill(key)
	self:_updateStatusChip()
end

function HUD:setIndexProgress(instances, scripts, assets)
	if self.destroyed then
		return
	end
	self.scripts.total = tonumber(scripts) or self.scripts.total
	self.assets.indexed = tonumber(assets) or self.assets.indexed
	self.stageFrac.index = math.min(0.75, 0.15 + 0.6 * (instances / (instances + 350)))
	if self.statLabels.scripts and self.stageState.scripts == "pending" then
		self.statLabels.scripts.Text = "0/" .. tostring(self.scripts.total)
	end
	if self.statLabels.assets and self.stageState.assets == "pending" then
		self.statLabels.assets.Text = tostring(self.assets.indexed)
	end
end

function HUD:setScriptProgress(done, total)
	if self.destroyed then
		return
	end
	done = tonumber(done) or 0
	total = tonumber(total) or self.scripts.total or 0
	self.scripts.done = done
	if total > 0 then
		self.scripts.total = total
	end
	self.stageFrac.scripts = total > 0 and clamp(done / total, 0, 1) or 0
	if self.statLabels.scripts then
		if total > 0 then
			self.statLabels.scripts.Text = string.format("%d/%d", done, total)
		else
			self.statLabels.scripts.Text = tostring(done)
		end
	end
end

function HUD:setAssetIndexed(count)
	if self.destroyed then
		return
	end
	self.assets.indexed = tonumber(count) or 0
	if self.statLabels.assets and self.stageState.assets ~= "active" then
		self.statLabels.assets.Text = tostring(self.assets.indexed)
	end
end

function HUD:setAssetProgress(done, total)
	if self.destroyed then
		return
	end
	done = tonumber(done) or 0
	total = tonumber(total) or 0
	self.assets.done = done
	self.assets.total = total
	self.stageFrac.assets = total > 0 and clamp(done / total, 0, 1) or 0
	if self.statLabels.assets then
		self.statLabels.assets.Text = string.format("%d/%d", done, total)
	end
end

function HUD:setSizeText(text)
	if self.destroyed then
		return
	end
	if self.statLabels.size then
		self.statLabels.size.Text = tostring(text or "—")
	end
end

function HUD:setStatus(text)
	if self.destroyed or not self.footerLabel then
		return
	end
	self.statusText = tostring(text or "")
	if self.statusText ~= "Log copied to clipboard" then
		self.lastRealStatus = self.statusText
	end
	self.footerLabel.Text = self.statusText
end

function HUD:log(text, kind)
	if self.destroyed or not self.logPanel then
		return
	end
	local line = tostring(text or "")
	if #line > 160 then
		line = string.sub(line, 1, 157) .. "..."
	end
	table.insert(self.logs, 1, { text = line, kind = tostring(kind or "info") })
	while #self.logs > 6 do
		table.remove(self.logs)
	end
	self:_refreshLogs()
end

function HUD:cycleTheme()
	if self.destroyed then
		return
	end
	self.themeIndex = (self.themeIndex % #THEME_ORDER) + 1
	self.theme = THEMES[THEME_ORDER[self.themeIndex]]
	local theme = self.theme
	pcall(function()
		self.stroke.Color = theme.accent
		self.logo.BackgroundColor3 = theme.accent
		self.accentLine.BackgroundColor3 = theme.accent
		self.fill.BackgroundColor3 = theme.accent
		self.fillGradient.Color = ColorSequence.new(theme.accent2, theme.accent)
		self.shimmer.BackgroundColor3 = theme.shine
		self.versionChip.TextColor3 = theme.accent
		self.resizeHandle.TextColor3 = theme.accent
		self:_refreshPills()
		self:_updateStatusChip()
	end)
	self:log("Theme: " .. theme.name, "info")
end

function HUD:copyLog()
	if self.destroyed then
		return
	end
	local lines = { "UssiPlus v" .. self.version .. " — " .. tostring(self.statusText or "") }
	for i = #self.logs, 1, -1 do
		lines[#lines + 1] = self.logs[i].text
	end
	local payload = table.concat(lines, "\n")
	local copied = false
	pcall(function()
		if type(setclipboard) == "function" then
			setclipboard(payload)
			copied = true
		elseif type(toclipboard) == "function" then
			toclipboard(payload)
			copied = true
		elseif type(syn) == "table" and type(syn.setclipboard) == "function" then
			syn.setclipboard(payload)
			copied = true
		end
	end)
	if copied then
		self:setStatus("Log copied to clipboard")
		task.delay(1.4, function()
			if not self.destroyed and self.statusText == "Log copied to clipboard" then
				self:setStatus(self.lastRealStatus or "Ready")
			end
		end)
	else
		self:setStatus("Clipboard is not available in this executor")
	end
end

function HUD:toggleCollapse()
	if self.destroyed then
		return
	end
	self.collapsed = not self.collapsed
	if self.content then
		self.content.Visible = not self.collapsed
	end
	if self.collapseBtn then
		self.collapseBtn.Text = self.collapsed and "+" or "-"
	end
	if self.resizeHandle then
		self.resizeHandle.Visible = self.resizable and not self.collapsed
	end
end

function HUD:finish(ok, summary)
	if self.destroyed then
		return
	end
	self.finishTime = os.clock()
	self.working = false
	self.resultOk = ok == true
	if ok then
		self:setStage("done", "done")
		self:log("Done: " .. tostring(summary or "saved"), "ok")
	else
		local activeKey = nil
		for i = 1, #HUD_STAGES do
			local key = HUD_STAGES[i]
			if self.stageState[key] == "active" then
				activeKey = key
			end
		end
		if activeKey then
			self:setStage(activeKey, "error")
		else
			self:setStage("done", "error")
		end
		self:log("Failed: " .. tostring(summary or "unknown error"), "fail")
	end
	self:_updateStatusChip()
end

function HUD:destroy()
	if self.destroyed then
		return
	end
	self.destroyed = true
	self.closed = true
	pcall(function()
		if self.renderConn then
			self.renderConn:Disconnect()
		end
	end)
	pcall(function()
		if self.inputChangedConn then
			self.inputChangedConn:Disconnect()
		end
	end)
	pcall(function()
		if self.inputEndedConn then
			self.inputEndedConn:Disconnect()
		end
	end)
	pcall(function()
		if self.gui then
			self.gui:Destroy()
		end
	end)
	self.gui = nil
	self.panel = nil
end

local function createHUD(opts)
	if type(opts) == "table" and opts.enabled == false then
		return NULL_HUD
	end
	local ok, hud = pcall(HUD.new, opts)
	if ok and hud then
		return hud
	end
	warn("[UssiPlus] HUD unavailable: " .. tostring(hud))
	return NULL_HUD
end

-- ──────────────────────── params / platform ────────────────────────

local function normalizeParams(params)
	local out = {}
	if type(params) == "table" then
		for key, value in pairs(params) do
			if type(key) == "string" then
				out[string.lower(key)] = value
			end
		end
	end
	return out
end

local function opt(norm, ...)
	local names = { ... }
	for i = 1, #names do
		local value = norm[string.lower(names[i])]
		if value ~= nil then
			return value
		end
	end
	return nil
end

local function toBool(value, default)
	if value == nil then
		return default
	end
	if type(value) == "boolean" then
		return value
	end
	if type(value) == "number" then
		return value ~= 0
	end
	if type(value) == "string" then
		local low = string.lower(value)
		if low == "true" or low == "1" or low == "yes" or low == "on" or low == "enable" or low == "enabled" then
			return true
		end
		if low == "false" or low == "0" or low == "no" or low == "off" or low == "disable" or low == "disabled" then
			return false
		end
	end
	return default
end

local function toNumber(value, default)
	if value == nil then
		return default
	end
	local n = tonumber(value)
	if n == nil then
		return default
	end
	return n
end

local function isResponseOkCode(code)
	code = tonumber(code) or 0
	return code == 0 or (code >= 200 and code < 300)
end

local function getRequestFunction()
	local fn = nil
	pcall(function()
		fn = (syn and syn.request) or (http and http.request) or http_request or (fluxus and fluxus.request) or request
	end)
	if type(fn) == "function" then
		return fn
	end
	return nil
end

local function httpGetText(url)
	local requestFn = getRequestFunction()
	if requestFn then
		local ok, res = pcall(requestFn, { Url = url, Method = "GET", Headers = { ["Accept"] = "text/plain, */*" } })
		if ok and type(res) == "table" then
			local code = res.StatusCode or res.StatusCode or res.status or 0
			local body = res.Body or res.body
			if isResponseOkCode(code) and type(body) == "string" and #body > 0 then
				return body, nil
			end
			if not isResponseOkCode(code) then
				return nil, "HTTP " .. tostring(code)
			end
		end
	end
	local ok2, body2 = pcall(function()
		return game:HttpGet(url, true)
	end)
	if ok2 and type(body2) == "string" and #body2 > 0 then
		return body2, nil
	end
	return nil, "request failed"
end

local function httpGetBinary(url)
	local requestFn = getRequestFunction()
	if requestFn then
		local ok, res = pcall(requestFn, { Url = url, Method = "GET", Headers = { ["Accept"] = "*/*" } })
		if ok and type(res) == "table" then
			local code = res.StatusCode or res.StatusCode or res.status or 0
			local body = res.Body or res.body
			if isResponseOkCode(code) and type(body) == "string" and #body > 0 then
				return body, nil
			end
			if not isResponseOkCode(code) then
				return nil, "HTTP " .. tostring(code)
			end
		end
	end
	local ok2, body2 = pcall(function()
		return game:HttpGet(url, true)
	end)
	if ok2 and type(body2) == "string" and #body2 > 0 then
		return body2, nil
	end
	return nil, "download failed"
end

local function ensureFolder(path)
	if type(path) ~= "string" or path == "" then
		return false
	end
	if type(makefolder) ~= "function" then
		return false
	end
	local ok = pcall(makefolder, path)
	if ok then
		return true
	end
	-- Nested folders: create part by part.
	local current = ""
	for part in string.gmatch(path, "[^/\\]+") do
		current = current == "" and part or (current .. "/" .. part)
		pcall(makefolder, current)
	end
	return true
end

local function writeFileSafe(path, data)
	if type(writefile) ~= "function" or type(path) ~= "string" or path == "" then
		return false
	end
	local ok = pcall(writefile, path, data)
	return ok == true
end

local function readFileSafe(path)
	if type(readfile) ~= "function" or type(path) ~= "string" or path == "" then
		return nil
	end
	local ok, data = pcall(readfile, path)
	if ok and type(data) == "string" and data ~= "" then
		return data
	end
	return nil
end

local function fileExists(path)
	if type(isfile) ~= "function" then
		return false
	end
	local ok, exists = pcall(isfile, path)
	return ok and exists == true
end

local function getFileSize(path)
	if type(filesize) ~= "function" then
		return nil
	end
	local ok, size = pcall(filesize, path)
	if ok and type(size) == "number" then
		return size
	end
	return nil
end

local function safeFullName(instance)
	local ok, name = pcall(function()
		return instance:GetFullName()
	end)
	if ok and type(name) == "string" and name ~= "" then
		if #name > 120 then
			name = string.sub(name, 1, 117) .. "..."
		end
		return name
	end
	local okName, short = pcall(function()
		return instance.Name
	end)
	if okName and type(short) == "string" then
		return short
	end
	return "Script"
end

local function isLikelyUssiSource(src)
	return type(src) == "string"
		and #src > 5000
		and string.find(src, "local function synsaveinstance", 1, true) ~= nil
		and string.find(src, "DECOMBLOX_HEADER", 1, true) ~= nil
end

-- ──────────────────────── asset indexing ────────────────────────

local function indexGame(opts, HUD, norm)
	local scanAssets = opts.ScanAssets
	local decompile = opts.Decompile
	local ignoreDefaultPlayerScripts = opts.IgnoreDefaultPlayerScripts
	local maxAssets = opts.MaxAssets or 0
	local defaultPlayerScripts = {
		PlayerModule = true,
		BubbleChat = true,
		ChatScript = true,
		PlayerScriptsLoader = true,
		RbxCharacterSounds = true,
	}

	local assetMap = {}
	local assetList = {}
	local instances = 0
	local scanned = 0
	local scriptsTotal = 0
	local refsTotal = 0

	-- Optional user-supplied extra ignored classes (comma separated string or table).
	local ignoreClasses = {}
	local rawIgnore = opt(norm, "IndexIgnore", "IndexIgnoreClasses")
	if type(rawIgnore) == "string" then
		for part in string.gmatch(rawIgnore, "[^,;]+") do
			ignoreClasses[string.lower(string.gsub(part, "^%s+", ""))] = true
		end
	elseif type(rawIgnore) == "table" then
		for key, value in pairs(rawIgnore) do
			if value and type(key) == "string" then
				ignoreClasses[string.lower(key)] = true
			end
		end
	end

	local stack = {}
	local okRoot, rootChildren = pcall(function()
		return game:GetChildren()
	end)
	if okRoot and rootChildren then
		for i = 1, #rootChildren do
			stack[#stack + 1] = rootChildren[i]
		end
	end

	while #stack > 0 do
		local inst = stack[#stack]
		stack[#stack] = nil
		scanned = scanned + 1
		instances = instances + 1

		local class = inst.ClassName
		local skipSubtree = false
		if class == "TextChatService" and inst.Parent == game then
			-- Matches USSI's default DecompileIgnore = { "TextChatService" }.
			skipSubtree = true
		elseif ignoreClasses[string.lower(class)] then
			skipSubtree = true
		end

		if not skipSubtree then
			if decompile and (class == "ModuleScript" or class == "LocalScript" or class == "Script") then
				local skipName = ignoreDefaultPlayerScripts and defaultPlayerScripts[inst.Name] == true
				if not skipName then
					local counted = true
					if class == "LocalScript" or class == "Script" then
						local okCtx, ctxResult = pcall(function()
							if class == "LocalScript" then
								return inst.RunContext == Enum.RunContext.Server
							end
							local ctx = inst.RunContext
							return ctx ~= nil and ctx ~= Enum.RunContext.Client
						end)
						if okCtx and ctxResult == true then
							counted = false
						end
					end
					if counted then
						scriptsTotal = scriptsTotal + 1
					end
				end
			end

			if scanAssets then
				local props = ASSET_PROPS[class]
				if props then
					for i = 1, #props do
						local propName = props[i]
						local okProp, value = pcall(function()
							return inst[propName]
						end)
						if okProp then
							local id = extractAssetId(value)
							if id then
								refsTotal = refsTotal + 1
								local entry = assetMap[id]
								if entry then
									entry.count = entry.count + 1
									if #entry.sources < 8 then
										entry.sources[#entry.sources + 1] = {
											class = class,
											property = propName,
											path = safeFullName(inst),
										}
									end
								elseif maxAssets == 0 or #assetList < maxAssets then
									entry = {
										id = id,
										kind = assetKind(class, propName),
										count = 1,
										sources = {
											{ class = class, property = propName, path = safeFullName(inst) },
										},
									}
									assetMap[id] = entry
									assetList[#assetList + 1] = entry
								end
							end
						end
					end
				end
			end

			local okChildren, children = pcall(function()
				return inst:GetChildren()
			end)
			if okChildren and children then
				for i = 1, #children do
					stack[#stack + 1] = children[i]
				end
			end
		end

		if scanned % 400 == 0 then
			HUD:setIndexProgress(instances, scriptsTotal, #assetList)
			HUD:setAssetIndexed(#assetList)
			task.wait()
		end
	end

	HUD:setIndexProgress(instances, scriptsTotal, #assetList)
	HUD:setAssetIndexed(#assetList)

	return {
		instances = instances,
		scriptsTotal = scriptsTotal,
		assets = assetList,
		assetMap = assetMap,
		refsTotal = refsTotal,
	}
end

local function buildAssetsManifest(meta, assetList)
	local parts = {}
	for i = 1, #assetList do
		local entry = assetList[i]
		local srcParts = {}
		for j = 1, #entry.sources do
			local src = entry.sources[j]
			srcParts[#srcParts + 1] = string.format(
				'{"class":"%s","property":"%s","path":"%s"}',
				jsonEscape(src.class),
				jsonEscape(src.property),
				jsonEscape(src.path)
			)
		end
		local extra = ""
		if entry.file then
			extra = extra .. ',"file":"' .. jsonEscape(entry.file) .. '"'
		end
		if entry.error then
			extra = extra .. ',"error":"' .. jsonEscape(entry.error) .. '"'
		end
		parts[#parts + 1] = string.format(
			'{"id":"%s","kind":"%s","count":%d,"url":"https://assetdelivery.roblox.com/v1/asset/?id=%s"%s,"sources":[%s]}',
			jsonEscape(entry.id),
			jsonEscape(entry.kind),
			entry.count,
			jsonEscape(entry.id),
			extra,
			table.concat(srcParts, ",")
		)
	end
	return string.format(
		'{"placeId":%s,"placeName":"%s","generatedAt":"%s","total":%d,"references":%d,"assets":[%s]}',
		tostring(resolvePlaceId()),
		jsonEscape(meta.placeName or resolvePlaceName() or ""),
		jsonEscape(meta.generatedAt or nowTimestamp()),
		#assetList,
		tonumber(meta.refsTotal) or 0,
		table.concat(parts, ",")
	)
end

local function downloadAssets(opts, HUD, assetList)
	local dlOk = 0
	local dlFail = 0
	if #assetList == 0 then
		return dlOk, dlFail
	end
	local assetsDir = opts.OutputFolder .. "/Assets"
	ensureFolder(assetsDir)
	for i = 1, #assetList do
		local entry = assetList[i]
		local url = "https://assetdelivery.roblox.com/v1/asset/?id=" .. tostring(entry.id)
		local data, err = httpGetBinary(url)
		if data then
			local ext = guessAssetExtension(data)
			local fileName = tostring(entry.id) .. "." .. ext
			local target = assetsDir .. "/" .. fileName
			if writeFileSafe(target, data) then
				entry.file = fileName
				entry.error = nil
				dlOk = dlOk + 1
			else
				entry.error = "writefile failed"
				dlFail = dlFail + 1
			end
		else
			entry.error = tostring(err or "download failed")
			dlFail = dlFail + 1
			HUD:log("Asset " .. entry.id .. ": " .. entry.error, "fail")
		end
		HUD:setAssetProgress(i, #assetList)
		HUD:setStatus("Downloading assets " .. i .. "/" .. #assetList)
		if i % 3 == 0 or i == #assetList then
			task.wait()
		end
	end
	return dlOk, dlFail
end

-- ──────────────────────── config resolution ────────────────────────

local USSI_OPTION_KEYS = {
	"mode", "Binary", "CompressionMode", "CompressionLevel", "SafeMode", "KillAllScripts", "BoostFPS",
	"Object", "IsModel", "ShowStatus", "ReadMe", "ReadMeTaskId", "ReadMeDate", "Decompile", "SaveBytecode",
	"DecompileIgnore", "SourceCache", "DecompileJobless", "scriptcache", "RecoverScriptsFromAssets",
	"IsolatePlayers", "IsolateLocalPlayer", "IsolateLocalPlayerCharacter", "IsolateStarterPlayer",
	"SavePlayerCharacters", "NilInstances", "ExtraInstances", "IgnoreList", "MaxDepth",
	"IgnoreSpecialProperties", "AlternativeWritefile", "Anonymous", "RiskyServicesDisabled",
	"AvoidFileOverwrite", "UnderscoreFileNames", "AntiIdle", "CopyToClipboard", "Callback",
	"IgnoreProperties", "IgnoreNotArchivable", "SaveNotCreatable", "NotCreatableFixes", "NilInstancesFixes",
	"IgnoreDefaultProperties", "IgnorePropertiesOfNotScriptsOnScriptsMode", "IgnoreDefaultPlayerScripts",
	"SaveCacheInterval", "SharedBinaryStrings", "TreatUnionsAsParts", "RemovePackageLinks",
	"RepairCameraType", "ShutdownWhenDone", "__DEBUG_MODE",
}

local function resolveTimeoutValue(raw, default)
	if raw == nil then
		return default
	end
	if type(raw) == "string" then
		local low = string.lower(raw)
		if low == "off" or low == "none" or low == "false" or low == "inf" or low == "infinity" then
			return -1
		end
	end
	local n = tonumber(raw)
	if n == nil then
		return default
	end
	if n <= 0 then
		return -1
	end
	return n
end

local function resolveConfig(Params)
	local norm = normalizeParams(Params)
	local cfg = { norm = norm }

	local folder = tostring(opt(norm, "OutputFolder", "OutputDir", "Folder", "SaveFolder") or "UssiPlus")
	folder = string.gsub(folder, "\\", "/")
	folder = string.gsub(folder, "/+$", "")
	if folder == "" then
		folder = "UssiPlus"
	end
	cfg.OutputFolder = folder

	cfg.Mode = string.lower(tostring(opt(norm, "mode", "SaveMode") or "optimized"))
	cfg.Decompile = toBool(opt(norm, "Decompile", "DecompileScripts", "DecompileScript"), true)
	cfg.Binary = toBool(opt(norm, "Binary", "SaveAsBinary"), true)
	local rawIsModel = opt(norm, "IsModel", "SaveModel")
	cfg.IsModelSpecified = rawIsModel ~= nil
	cfg.IsModel = toBool(rawIsModel, false)
	cfg.ReadMe = toBool(opt(norm, "ReadMe", "Readme"), true)
	cfg.ShowStatus = toBool(opt(norm, "ShowStatus", "Status"), false)
	cfg.IgnoreDefaultPlayerScripts = toBool(opt(norm, "IgnoreDefaultPlayerScripts", "IgnoreRobloxPlayerScripts"), false)
	cfg.AvoidFileOverwrite = toBool(opt(norm, "AvoidFileOverwrite", "NoOverwrite"), true)

	cfg.Hud = toBool(opt(norm, "Hud", "ShowHUD", "ShowHud", "MiniUI"), true)
	cfg.HudTheme = tostring(opt(norm, "HudTheme", "Theme") or "violet")
	cfg.HudTitle = tostring(opt(norm, "HudTitle") or "UssiPlus")
	cfg.HudResizable = toBool(opt(norm, "HudResizable", "Resizable"), true)
	cfg.HudStartCollapsed = toBool(opt(norm, "HudStartCollapsed", "StartCollapsed"), false)

	cfg.ScanAssets = toBool(opt(norm, "ScanAssets", "IndexAssets"), true)
	cfg.DownloadAssets = toBool(opt(norm, "DownloadAssets", "DownloadAsset"), false)
	cfg.MaxAssets = math.max(0, math.floor(toNumber(opt(norm, "MaxAssets"), 0)))

	cfg.TaskId = tostring(opt(norm, "TaskId", "ReadMeTaskId", "TaskID") or "")
	cfg.ReadMeDate = tostring(opt(norm, "ReadMeDate", "Timestamp") or nowTimestamp())

	cfg.OffTimeout = toBool(opt(norm, "offtimeout", "OffTimeout", "NoTimeout", "DisableTimeout"), true)
	local rawDecompileTimeout = opt(norm, "DecompileTimeout", "timeout", "decompile_timeout", "DecompileTime")
	local rawBytecodeTimeout = opt(norm, "BytecodeTimeout", "bytecode_timeout", "BytecodeTime")
	if cfg.OffTimeout then
		cfg.DecompileTimeout = -1
		cfg.BytecodeTimeout = -1
	else
		cfg.DecompileTimeout = resolveTimeoutValue(rawDecompileTimeout, 20)
		cfg.BytecodeTimeout = resolveTimeoutValue(rawBytecodeTimeout, 5)
	end

	cfg.UssiURL = tostring(opt(norm, "UssiURL", "USSIURL", "UssiSourceURL") or "https://raw.githubusercontent.com/wentik-dx/RbxDecomp/main/client/ussi/saveinstance.luau")
	cfg.UssiBackupURL = tostring(opt(norm, "UssiBackupURL", "USSI_BackupURL", "UssiFallbackURL") or "https://cdn.jsdelivr.net/gh/wentik-dx/RbxDecomp@main/client/ussi/saveinstance.luau")
	cfg.UseUssiCache = toBool(opt(norm, "UseUssiCache", "UssiCache"), true)
	cfg.UssiCacheFile = tostring(opt(norm, "UssiCacheFile") or (folder .. "/ussi.cache.luau"))

	local ext
	if cfg.IsModel then
		ext = cfg.Binary and ".rbxm" or ".rbxmx"
	else
		ext = cfg.Binary and ".rbxl" or ".rbxmx"
	end
	-- Correct place extension for XML places:
	if not cfg.IsModel and not cfg.Binary then
		ext = ".rbxlx"
	end

	local explicitPath = opt(norm, "FilePath", "Path")
	local explicitName = opt(norm, "FileName")
	if type(explicitPath) == "string" and explicitPath ~= "" then
		cfg.FilePath = string.gsub(explicitPath, "\\", "/")
	else
		local fileName
		if type(explicitName) == "string" and explicitName ~= "" then
			fileName = sanitizeName(explicitName, "place")
		else
			fileName = sanitizeName(resolvePlaceName() or "place", "place") .. "_" .. tostring(resolvePlaceId())
		end
		local lowerFile = string.lower(fileName)
		if string.sub(lowerFile, -#ext) ~= string.lower(ext) and string.match(fileName, "%.[%w]+$") == nil then
			fileName = fileName .. ext
		end
		cfg.FilePath = folder .. "/" .. fileName
	end

	if cfg.AvoidFileOverwrite and fileExists(cfg.FilePath) then
		local base, extension = string.match(cfg.FilePath, "^(.*)(%.[%w]+)$")
		if base and extension then
			local counter = 1
			local candidate = base .. "(" .. counter .. ")" .. extension
			while fileExists(candidate) and counter < 1000 do
				counter = counter + 1
				candidate = base .. "(" .. counter .. ")" .. extension
			end
			cfg.FilePath = candidate
		end
	end

	ensureFolder(folder)
	local parentDir = string.match(cfg.FilePath, "^(.*)/[^/]+$")
	if parentDir and parentDir ~= "" then
		ensureFolder(parentDir)
	end
	return cfg
end

-- ──────────────────────── main runner ────────────────────────

local function runUssiPlus(Params)
	Params = type(Params) == "table" and Params or {}
	local env = (type(getgenv) == "function" and getgenv()) or _G or shared
	local cfg = resolveConfig(Params)
	local norm = cfg.norm

	if env.UssiPlusRunning then
		warn("[UssiPlus] Another UssiPlus run is already in progress")
		return nil, "UssiPlus is already running"
	end
	env.UssiPlusRunning = true

	local HUD = createHUD({
		enabled = cfg.Hud,
		theme = cfg.HudTheme,
		title = cfg.HudTitle,
		resizable = cfg.HudResizable,
		startCollapsed = cfg.HudStartCollapsed,
		version = CLIENT_VERSION,
	})
	env.UssiPlusHUD = HUD

	HUD:setStatus("Loading UssiPlus...")
	HUD:setStage("load", "active")
	HUD:log("UssiPlus v" .. CLIENT_VERSION .. " • timeout " .. (cfg.OffTimeout and "off" or (tostring(cfg.DecompileTimeout) .. "s")), "title")
	if not cfg.Hud then
		warn("[UssiPlus] HUD disabled (Hud = false)")
	end

	local startedAt = os.clock()
	local okMain, resultPath, resultInfo = pcall(function()
		-- 1. Fetch and patch USSI core
		HUD:log("Fetching USSI core...", "info")
		local ussiSource = nil
		local sourceLabel = nil
		local fetchErrors = {}
		local urls = { cfg.UssiURL, cfg.UssiBackupURL }
		for i = 1, #urls do
			local url = urls[i]
			if type(url) == "string" and url ~= "" then
				local body, err = httpGetText(url)
				if body and isLikelyUssiSource(body) then
					ussiSource = body
					sourceLabel = url
					break
				end
				fetchErrors[#fetchErrors + 1] = tostring(url) .. " (" .. tostring(err or "invalid USSI source") .. ")"
			end
		end
		if not ussiSource and cfg.UseUssiCache then
			local cached = readFileSafe(cfg.UssiCacheFile)
			if cached and isLikelyUssiSource(cached) then
				ussiSource = cached
				sourceLabel = "cache"
				HUD:log("USSI loaded from local cache", "cache")
			end
		end
		if not ussiSource then
			error("Unable to load USSI core: " .. table.concat(fetchErrors, "; "))
		end
		if sourceLabel ~= "cache" and cfg.UseUssiCache then
			local cacheDir = string.match(cfg.UssiCacheFile, "^(.*)/[^/]+$")
			if cacheDir and cacheDir ~= "" then
				ensureFolder(cacheDir)
			end
			if writeFileSafe(cfg.UssiCacheFile, ussiSource) then
				HUD:log("USSI cached: " .. cfg.UssiCacheFile, "cache")
			end
		end

		local patchedSource, patchInfo = patchUssiSource(ussiSource)
		if not patchedSource then
			error("USSI patch failed: " .. tostring(patchInfo))
		end
		local ussiChunk, compileErr = loadstring(patchedSource, "UssiPlusUSSI")
		if not ussiChunk then
			error("USSI compile error: " .. tostring(compileErr))
		end
		local okInit, synsaveinstance = pcall(ussiChunk)
		if not okInit or type(synsaveinstance) ~= "function" then
			error("USSI init error: " .. tostring(synsaveinstance))
		end
		HUD:log("USSI core ready (" .. (sourceLabel == "cache" and "cache" or "network") .. ")", "ok")
		HUD:setStage("load", "done")

		-- 2. Index game objects, scripts and assets
		HUD:setStage("index", "active")
		HUD:setStatus("Indexing game objects...")
		local index = indexGame(cfg, HUD, norm)
		local scriptsTotal = index.scriptsTotal
		HUD:setScriptProgress(0, scriptsTotal)
		HUD:setAssetIndexed(#index.assets)
		HUD:setStage("index", "done")
		HUD:log(string.format("Indexed %d objects • %d scripts • %d assets", index.instances, scriptsTotal, #index.assets), "ok")
		if not cfg.ScanAssets then
			HUD:log("Asset scan disabled (ScanAssets = false)", "skip")
		end

		-- 3. USSI options and progress callback
		local progressDone = 0
		local scriptsClosed = false
		local currentName = nil
		local prevStats = { ok = 0, failed = 0, timeout = 0, cache = 0, server_skipped = 0 }
		local userCallback = opt(norm, "ProgressCallback", "OnProgress", "OnScriptProgress")
		if type(userCallback) ~= "function" then
			userCallback = nil
		end

		local function readStats()
			local ussi = env.USSI
			local stats = type(ussi) == "table" and ussi.DecompileStats or nil
			if type(stats) == "table" then
				return stats
			end
			return {}
		end
		local function snapshot(stats)
			return {
				ok = tonumber(stats.ok) or 0,
				failed = tonumber(stats.failed) or 0,
				timeout = tonumber(stats.timeout) or 0,
				cache = tonumber(stats.cache) or 0,
				server_skipped = tonumber(stats.server_skipped) or 0,
			}
		end
		local function classify(prev, stats)
			if (tonumber(stats.timeout) or 0) > prev.timeout then
				return "timeout"
			end
			if (tonumber(stats.failed) or 0) > prev.failed then
				return "fail"
			end
			if (tonumber(stats.cache) or 0) > prev.cache then
				return "cache"
			end
			if (tonumber(stats.server_skipped) or 0) > prev.server_skipped then
				return "skip"
			end
			return "ok"
		end
		local function prefixFor(kind)
			if kind == "fail" then
				return "FAIL "
			elseif kind == "timeout" then
				return "TIMEOUT "
			elseif kind == "skip" then
				return "SRV "
			elseif kind == "cache" then
				return "CACHE "
			end
			return "OK "
		end

		local function closeScriptsStage()
			if scriptsClosed then
				return
			end
			scriptsClosed = true
			HUD:setScriptProgress(scriptsTotal, scriptsTotal)
			HUD:setStage("scripts", "done")
			HUD:setStage("save", "active")
			HUD:setStatus("Saving place file...")
		end

		local function onProgress(script)
			local stats = readStats()
			if currentName then
				local kind = classify(prevStats, stats)
				HUD:log(prefixFor(kind) .. currentName, kind)
			end
			prevStats = snapshot(stats)
			currentName = safeFullName(script)
			progressDone = progressDone + 1
			HUD:setScriptProgress(progressDone, scriptsTotal)
			HUD:setStatus("Decompiling: " .. currentName)
			if scriptsTotal > 0 and progressDone >= scriptsTotal then
				closeScriptsStage()
			end
			if userCallback then
				pcall(userCallback, script, progressDone, scriptsTotal)
			end
		end

		local ussiOptions = {}
		for i = 1, #USSI_OPTION_KEYS do
			local key = USSI_OPTION_KEYS[i]
			local value = norm[string.lower(key)]
			if value ~= nil then
				ussiOptions[key] = value
			end
		end
		ussiOptions.mode = cfg.Mode
		ussiOptions.Binary = cfg.Binary
		if cfg.IsModelSpecified then
			ussiOptions.IsModel = cfg.IsModel
		end
		ussiOptions.Decompile = cfg.Decompile
		ussiOptions.ReadMe = cfg.ReadMe
		ussiOptions.ShowStatus = cfg.ShowStatus
		ussiOptions.FilePath = cfg.FilePath
		ussiOptions.ReadMeTaskId = cfg.TaskId
		ussiOptions.ReadMeDate = cfg.ReadMeDate
		ussiOptions.DecompileTimeout = cfg.DecompileTimeout
		ussiOptions.BytecodeTimeout = cfg.BytecodeTimeout
		ussiOptions.IgnoreDefaultPlayerScripts = cfg.IgnoreDefaultPlayerScripts
		ussiOptions.ProgressCallback = onProgress

		if cfg.Decompile then
			HUD:setStage("scripts", "active")
			HUD:setStatus("Preparing save...")
			if scriptsTotal == 0 then
				closeScriptsStage()
			end
		else
			scriptsClosed = true
			HUD:setStage("scripts", "skip")
			HUD:setStage("save", "active")
			HUD:setStatus("Saving place file...")
		end

		local ussiGlobal = env.USSI
		if type(ussiGlobal) == "table" and ussiGlobal.Running then
			ussiGlobal.Running = nil
			HUD:log("Cleared stale USSI.Running flag", "info")
		end

		local savedAt = os.clock()
		local okSave, saveResult = pcall(synsaveinstance, ussiOptions)
		local saveElapsed = os.clock() - savedAt
		if not okSave then
			error("USSI failed: " .. tostring(saveResult))
		end

		local finalStats = snapshot(readStats())
		if currentName then
			local kind = classify(prevStats, finalStats)
			HUD:log(prefixFor(kind) .. currentName, kind)
			currentName = nil
		end
		if cfg.Decompile then
			HUD:setScriptProgress(scriptsTotal, scriptsTotal)
			HUD:setStage("scripts", "done")
		end
		HUD:setStage("save", "done")

		local outputPath = (type(saveResult) == "string" and saveResult ~= "") and saveResult or cfg.FilePath
		local sizeBytes = nil
		if type(saveResult) == "string" and saveResult ~= "" then
			sizeBytes = getFileSize(saveResult)
		end
		local sizeLabel = formatBytes(sizeBytes)
		if sizeBytes then
			HUD:setSizeText(sizeLabel)
		end
		HUD:log(string.format("Saved in %s • %s", formatDuration(saveElapsed), sizeLabel), "ok")
		HUD:log(string.format("OK %d • cache %d • timeout %d • failed %d", finalStats.ok, finalStats.cache, finalStats.timeout, finalStats.failed), "info")

		-- 4. Assets: manifest + optional download
		local manifestPath = nil
		local dlOk, dlFail = 0, 0
		if cfg.ScanAssets and #index.assets > 0 then
			if cfg.DownloadAssets then
				HUD:setStage("assets", "active")
				HUD:setStatus("Downloading assets...")
				dlOk, dlFail = downloadAssets(cfg, HUD, index.assets)
				HUD:log(string.format("Assets: %d downloaded • %d failed", dlOk, dlFail), dlFail == 0 and "ok" or "timeout")
				HUD:setStage("assets", "done")
			else
				HUD:setStage("assets", "active")
				HUD:setAssetProgress(#index.assets, #index.assets)
				HUD:log(string.format("Assets indexed: %d (download disabled)", #index.assets), "info")
				HUD:setStage("assets", "done")
			end
			manifestPath = cfg.OutputFolder .. "/assets.json"
			local manifestJson = buildAssetsManifest({
				generatedAt = cfg.ReadMeDate,
				refsTotal = index.refsTotal,
			}, index.assets)
			if writeFileSafe(manifestPath, manifestJson) then
				HUD:log("Manifest: " .. manifestPath, "cache")
			else
				manifestPath = nil
				HUD:log("Failed to write assets.json", "fail")
			end
		elseif cfg.ScanAssets then
			HUD:setStage("assets", "skip")
			HUD:log("No referenced assets found", "skip")
		else
			HUD:setStage("assets", "skip")
		end

		-- 5. Finish
		local elapsedTotal = os.clock() - startedAt
		local summary = string.format("Saved %s in %s", tostring(outputPath), formatDuration(elapsedTotal))
		if sizeBytes then
			summary = summary .. " • " .. sizeLabel
		end
		HUD:setStatus(summary .. (manifestPath and " • manifest saved" or ""))
		HUD:finish(true, summary)

		local info = {
			version = CLIENT_VERSION,
			path = outputPath,
			elapsed = elapsedTotal,
			saveElapsed = saveElapsed,
			sizeBytes = sizeBytes,
			mode = cfg.Mode,
			timeoutDisabled = cfg.OffTimeout,
			decompileTimeout = cfg.DecompileTimeout,
			bytecodeTimeout = cfg.BytecodeTimeout,
			scriptsTotal = scriptsTotal,
			scriptsStarted = progressDone,
			decompileStats = finalStats,
			instancesIndexed = index.instances,
			assetsIndexed = #index.assets,
			assetsDownloaded = dlOk,
			assetsFailed = dlFail,
			manifestPath = manifestPath,
			ussiSource = sourceLabel,
			offtimeout = cfg.OffTimeout,
		}
		env.UssiPlusLastResult = info
		return outputPath, info
	end)

	env.UssiPlusRunning = nil
	if not okMain then
		local message = tostring(resultPath)
		HUD:finish(false, message)
		warn("[UssiPlus] " .. message)
		return nil, message
	end
	return resultPath, resultInfo
end

return runUssiPlus, {
	patchUssiSource = patchUssiSource,
	DECOMPILED_HEADER = DECOMPILED_HEADER,
	README_HEADER_LINES = README_HEADER_LINES,
	VERSION = CLIENT_VERSION,
	MARKER = CLIENT_MARKER,
}
