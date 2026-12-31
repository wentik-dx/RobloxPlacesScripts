--!nonstrict
--=====================================================================
--  UssiPlus Client v1.0.0 - enhanced UniversalSynSaveInstance runner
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
		return "-"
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
		Text = "00:00  |  0.0/s",
		TextTruncate = Enum.TextTruncate.AtEnd,
		ZIndex = 4,
	}, content)
	self.statusLabel = statusLabel
	self.timingLabel = timingLabel

	-- Stat cards: Scripts / Assets / Speed / Size
	local cardKeys = { "scripts", "assets", "speed", "size" }
	local cardCaptions = { scripts = "SCRIPTS", assets = "ASSETS", speed = "SPEED", size = "SIZE" }
	local cardDefaults = { scripts = "0", assets = "0", speed = "0.0/s", size = "-" }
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
		suffix = "  |  ETA " .. formatDuration((total - done) / speed)
	end
	if self.timingLabel then
		self.timingLabel.Text = formatDuration(elapsed) .. "  |  " .. string.format("%.1f/s", speed) .. suffix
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
		self.statLabels.size.Text = tostring(text or "-")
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
	local lines = { "UssiPlus v" .. self.version .. " - " .. tostring(self.statusText or "") }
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
	local lastErr = nil
	if requestFn then
		local ok, res = pcall(requestFn, { Url = url, Method = "GET", Headers = { ["Accept"] = "text/plain, */*" } })
		if ok and type(res) == "table" then
			local code = res.StatusCode or res.status or 0
			local body = res.Body or res.body
			if isResponseOkCode(code) and type(body) == "string" and #body > 0 then
				return body, nil
			end
			if not isResponseOkCode(code) then
				lastErr = "HTTP " .. tostring(code)
			else
				lastErr = "empty response"
			end
		else
			lastErr = "request error"
		end
	end
	local ok2, body2 = pcall(function()
		return game:HttpGet(url, true)
	end)
	if ok2 and type(body2) == "string" and #body2 > 0 then
		return body2, nil
	end
	if not lastErr then
		lastErr = ok2 and "empty response" or "HttpGet failed"
	end
	return nil, lastErr
end

local function httpGetBinary(url)
	local requestFn = getRequestFunction()
	local lastErr = nil
	if requestFn then
		local ok, res = pcall(requestFn, { Url = url, Method = "GET", Headers = { ["Accept"] = "*/*" } })
		if ok and type(res) == "table" then
			local code = res.StatusCode or res.status or 0
			local body = res.Body or res.body
			if isResponseOkCode(code) and type(body) == "string" and #body > 0 then
				return body, nil
			end
			if not isResponseOkCode(code) then
				lastErr = "HTTP " .. tostring(code)
			else
				lastErr = "empty response"
			end
		else
			lastErr = "request error"
		end
	end
	local ok2, body2 = pcall(function()
		return game:HttpGet(url, true)
	end)
	if ok2 and type(body2) == "string" and #body2 > 0 then
		return body2, nil
	end
	if not lastErr then
		lastErr = ok2 and "empty response" or "HttpGet failed"
	end
	return nil, lastErr or "download failed"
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

-- Embedded fallback copy of RbxDecomp USSI core. Used when raw/jsDelivr
-- are unreachable and no local cache is available. Keep in sync with
-- client/ussi/saveinstance.luau.
local FALLBACK_USSI_SOURCE = [====[--!native
--!optimize 2
--!divine-intellect
-- DecomBlox / @its_wentik · discord.gg/Zct42QfFnr

local function string_find(s, pattern, init)
	return string.find(s, pattern, init, true)
end

local function arrayToDict(t, mixedMode, valueOverride, typeStrict)
	local tmp = {}

	if mixedMode then
		for any1, any2 in t do
			if type(any1) == "number" then
				tmp[any2] = valueOverride or true
			elseif type(any2) == "table" then
				tmp[any1] = arrayToDict(any2, mixedMode) -- any1 is Class, any2 is Name
			else
				tmp[any1] = any2
			end
		end
	else
		for _, key in t do
			if not typeStrict or typeStrict and type(key) == typeStrict then
				tmp[key] = true
			end
		end
	end

	return tmp
end

local GLOBAL_ENV = getgenv and getgenv() or _G or shared

-- * Single shared-env entry point: caches expensive per-session state (place name, decompile cache, ...)
-- * so a full script reload doesn't have to rebuild it.
local USSI = GLOBAL_ENV.USSI
if not USSI then
	USSI = {}
	GLOBAL_ENV.USSI = USSI
end

local service = setmetatable({}, {
	__index = function(self, serviceName)
		local o, s = pcall(Instance.new, serviceName)
		local Service = o and s
			or game:GetService(serviceName)
			or settings():GetService(serviceName)
			or UserSettings():GetService(serviceName)

		-- if cloneref then
		-- 	Service = cloneref(Service)
		-- end
		if Service then
			self[serviceName] = Service
		end
		return Service
	end,
})

local readfile = readfile
local writefile = writefile

local USSI_FOLDER = "ussi_cache/"

pcall(makefolder, USSI_FOLDER)

local noop = function() end
local lazyStub = setmetatable({}, {
	__index = function()
		return noop
	end,
})
local BASE_FLAT_ENV = {
	buffer = buffer,
	bit32 = bit32,
	math = math,
	string = string,
	table = table,
	utf8 = utf8,
	setmetatable = setmetatable,
	getmetatable = getmetatable,
	rawget = rawget,
	rawset = rawset,
	typeof = typeof,
	type = type,
	error = error,
	pcall = pcall,
	xpcall = xpcall,
	assert = assert,
	select = select,
	next = next,
	pairs = pairs,
	ipairs = ipairs,
	tostring = tostring,
	tonumber = tonumber,
	unpack = unpack,
}
local function runWithFlatEnv(fn, stubRequire)
	local env = table.clone(BASE_FLAT_ENV)
	if stubRequire then
		env.require = function()
			return lazyStub
		end
	end
	setmetatable(env, { __index = getfenv(fn) })
	setfenv(fn, env)
	return fn()
end

local function loadSomeHub(filename, useFlatEnv)
	local cache = USSI_FOLDER .. filename .. ".luau"
	-- RbxDecomp: сначала локальный кэш (его кладёт клиент из gateway) — без сетевых запросов на старте
	local fn, src
	local okCached, cached = pcall(readfile, cache)
	if okCached and type(cached) == "string" and #cached > 100 then
		fn = loadstring(cached, filename)
		src = cached
	end
	if not fn then
		local function fetch(base)
			local ok, body = pcall(game.HttpGet, game, base .. filename .. ".luau", true)
			return ok and body and body ~= "" and loadstring(body, filename), body
		end
		fn, src = fetch("https://raw.githubusercontent.com/luau/SomeHub/main/")
		if not fn then
			fn, src = fetch("https://codeberg.org/phoriah/SomeHub/raw/branch/main/")
		end
		if fn then
			pcall(writefile, cache, src)
		end
	end
	local compiled = assert(fn, "Failed to load " .. filename)
	if useFlatEnv then
		return runWithFlatEnv(compiled)
	end
	return compiled()
end

local StreamBuffer = loadSomeHub("StreamBuffer", true)

local global_container
do
	local finder
	finder, global_container = loadSomeHub("UniversalMethodFinder")

	finder({
		-- request = 'string.find(...,"request",nil,true) and not string.find(...,"internal",nil,true)',
		base64encode = 'local a={...}local b=a[1]local function c(a,b)return string.find(a,b,nil,true)end;return c(b,"encode")and(c(b,"base64")or c(string.lower(tostring(a[2])),"base64"))',
		base64decode = 'local a={...}local b=a[1]local function c(a,b)return string.find(a,b,nil,true)end;return c(b,"decode")and(c(b,"base64")or c(string.lower(tostring(a[2])),"base64"))',
		-- cloneref = 'string.find(...,"clone",nil,true) and string.find(...,"ref",nil,true)',
		-- decompile = '(string.find(...,"decomp",nil,true) and string.sub(...,#...) ~= "s")',
		gethiddenproperty = 'string.find(...,"get",nil,true) and string.find(...,"h",nil,true) and string.find(...,"prop",nil,true) and string.sub(...,#...) ~= "s"',
		gethui = 'string.find(...,"get",nil,true) and string.find(...,"h",nil,true) and string.find(...,"ui",nil,true)',
		-- getcon = 'string.find(...,"get",nil,true) and (string.find(...,"conn",nil,true) or string.find(...,"sig",nil,true)) and string.sub(...,#(...))=="s"',
		getnilinstances = 'string.find(...,"nil",nil,true) and string.find(...,"get",nil,true) and string.sub(...,#...) == "s"', -- ! Could match some unwanted stuff
		getscriptbytecode = 'string.find(...,"get",nil,true) and string.find(...,"script",nil,true) and string.find(...,"bytecode",nil,true)', --  or string.find(...,"dump",nil,true) and string.find(...,"string",nil,true) due to Fluxus (dumpstring returns a function)
		-- hash = 'local a={...}local b=a[1]local function c(a,b)return string.find(a,b,nil,true)end;return c(b,"hash")and c(string.lower(tostring(a[2])),"crypt")',
		protectgui = 'string.find(...,"protect",nil,true) and string.find(...,"ui",nil,true) and not string.find(...,"un",nil,true)',
		setrbxclipboard = 'string.find(...,"set",nil,true) and string.find(...,"rbx",nil,true) and string.find(...,"clipboard",nil,true)',
		-- setthreadidentity = 'string.find(...,"identity",nil,true) and string.find(...,"set",nil,true)',
	}, true, 10)
end

local identify_executor = identifyexecutor or getexecutorname or whatexecutor

local EXECUTOR_NAME = identify_executor and identify_executor() or ""

local setrbxclipboard = global_container.setrbxclipboard

-- local cloneref = global_container.cloneref
local gethiddenproperty = global_container.gethiddenproperty
local gethiddenproperty_fallback

-- These should be universal enough
local lz4compress = lz4compress
local zstdcompress = zstdcompress
local appendfile = appendfile
local delfile = delfile
local isfile = isfile

local getscriptbytecode = global_container.getscriptbytecode -- * A lot of assumptions are made based on whether this function is defined or not. So in certain edge cases, like if the environment defines "decompile" or "getscripthash" function yet doesn't define this function there might be loss of functionality of the saveinstance. Although that would be very rare and weird
local base64encode = global_container.base64encode
local base64decode = global_container.base64decode

local sharedStringId = 1e15 -- 1 quadrillion, up to 9.(9) quadrillion, in theory this shouldn't ever run out and be enough for all sharedstrings ever imaginable 	-- TODO: worst case, add fallback to str randomizer once numbers run out : )
local sharedStrings = setmetatable({}, {
	__index = function(self, str)
		local id = base64encode(tostring(sharedStringId)) -- tostring is only needed for built-in base64encode, Luau base64 implementations don't need it as buffers autoconvert
		sharedStringId += 1

		self[str] = id -- ? The value of the md5 attribute is a Base64-encoded key. <SharedString> type elements use this key to refer to the value of the string. The value is the text content, which is Base64-encoded. Historically, the key was the MD5 hash of the string value. However, this is not required; the key can be any value that will uniquely identify the shared string. Roblox currently uses BLAKE2b truncated to 16 bytes..
		return id
	end,
})

local inheritedProperties = {}
local defaultInstances = {}

local function index(self, index_name)
	return self[index_name]
end

local cachedPlaceName = USSI.PlaceName

local FULL_VERSION

if not pcall(function()
	FULL_VERSION = version()
end) then
	if not pcall(function()
		FULL_VERSION = settings():GetService("DebugSettings").RobloxVersion
	end) then
		if not pcall(function()
			FULL_VERSION = service.RunService:GetRobloxVersion()
		end) then
			FULL_VERSION = "UNKNOWN"
		end
	end
end

local CLIENT_VERSION = tonumber(string.match(FULL_VERSION, "%d+%.(%d+)")) or 9e9
local __BREAK = "__BREAK" .. service.HttpService:GenerateGUID(false)

local REFLECTION_FILTER = {
	Security = SecurityCapabilities.new(unpack(Enum.SecurityCapability:GetEnumItems())),
	ExcludeDisplay = true,
	ExcludeInherited = true,
}

local Type_Ids = {
	["string"] = 1,
	["bool"] = 2,
	["int"] = 3,
	["float"] = 4,
	["double"] = 5,
	["UDim"] = 6,
	["UDim2"] = 7,
	["Ray"] = 8,
	["Faces"] = 9,
	["Axes"] = 10,
	["BrickColor"] = 11,
	["Color3"] = 12,
	["Vector2"] = 13,
	["Vector3"] = 14,
	["Vector2int16"] = 15,
	["CFrame"] = 16,
	-- ["CFrameQuat"] = 17,
	["Enum"] = 18,
	["Referent"] = 19,
	["Vector3int16"] = 20,
	["NumberSequence"] = 21,
	["ColorSequence"] = 22,
	["NumberRange"] = 23,
	["Rect"] = 24,
	["PhysicalProperties"] = 25,
	["Color3uint8"] = 26,
	["int64"] = 27,
	["SharedString"] = 28,
	-- ["Bytecode"] = 29,
	["OptionalCoordinateFrame"] = 30,
	["UniqueId"] = 31,
	["Font"] = 32,
	["SecurityCapabilities"] = 33,
	["Content"] = 34,
	-- ["AssetContentMap"] = 35, -- TODO
}

local Attribute_Type_Ids =
	{ -- ValueCurveKey & StyleRule.PropertiesSerialize can be used to explore types unsupported by attributes, as they share the same serializer
		["nil"] = 0x01,
		string = 0x02,
		boolean = 0x03,
		int32 = 0x04,
		-- float = 0x05, -- float32
		number = 0x06, -- float64 (double)
		ValueArray = 0x07,
		ValueTable = 0x08, -- Dictionary
		UDim = 0x09,
		UDim2 = 0x0A,
		Ray = 0x0B,
		Faces = 0x0C,
		Axes = 0x0D,
		BrickColor = 0x0E,
		Color3 = 0x0F,
		Vector2 = 0x10,
		Vector3 = 0x11,
		Vector2int16 = 0x12,
		Vector3int16 = 0x13,
		CFrame = 0x14,
		EnumItem = 0x15,
		-- 0x16
		NumberSequence = 0x17,
		NumberSequenceKeypoint = 0x18,
		ColorSequence = 0x19,
		ColorSequenceKeypoint = 0x1A,
		NumberRange = 0x1B,
		Rect = 0x1C,
		PhysicalProperties = 0x1D,
		Color3uint8 = 0x1E,
		Region3 = 0x1F,
		Region3int16 = 0x20,
		Font = 0x21,
		SecurityCapabilities = 0x22,
		Path2DControlPoint = 0x23,
		TweenInfo = 0x24,
		InstanceHandle = 0x25,
	}

local CFrame_Rotation_Ids = {
	["\0\0\128\63\0\0\0\0\0\0\0\0\0\0\0\0\0\0\128\63\0\0\0\0\0\0\0\0\0\0\0\0\0\0\128\63"] = 0x02,
	["\0\0\128\63\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\128\191\0\0\0\0\0\0\128\63\0\0\0\0"] = 0x03,
	["\0\0\128\63\0\0\0\0\0\0\0\0\0\0\0\0\0\0\128\191\0\0\0\0\0\0\0\0\0\0\0\0\0\0\128\191"] = 0x05,
	["\0\0\128\63\0\0\0\0\0\0\0\128\0\0\0\0\0\0\0\0\0\0\128\63\0\0\0\0\0\0\128\191\0\0\0\0"] = 0x06,
	["\0\0\0\0\0\0\128\63\0\0\0\0\0\0\128\63\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\128\191"] = 0x07,
	["\0\0\0\0\0\0\0\0\0\0\128\63\0\0\128\63\0\0\0\0\0\0\0\0\0\0\0\0\0\0\128\63\0\0\0\0"] = 0x09,
	["\0\0\0\0\0\0\128\191\0\0\0\0\0\0\128\63\0\0\0\0\0\0\0\128\0\0\0\0\0\0\0\0\0\0\128\63"] = 0x0a,
	["\0\0\0\0\0\0\0\0\0\0\128\191\0\0\128\63\0\0\0\0\0\0\0\0\0\0\0\0\0\0\128\191\0\0\0\0"] = 0x0c,
	["\0\0\0\0\0\0\128\63\0\0\0\0\0\0\0\0\0\0\0\0\0\0\128\63\0\0\128\63\0\0\0\0\0\0\0\0"] = 0x0d,
	["\0\0\0\0\0\0\0\0\0\0\128\191\0\0\0\0\0\0\128\63\0\0\0\0\0\0\128\63\0\0\0\0\0\0\0\0"] = 0x0e,
	["\0\0\0\0\0\0\128\191\0\0\0\0\0\0\0\0\0\0\0\0\0\0\128\191\0\0\128\63\0\0\0\0\0\0\0\0"] = 0x10,
	["\0\0\0\0\0\0\0\0\0\0\128\63\0\0\0\0\0\0\128\191\0\0\0\0\0\0\128\63\0\0\0\0\0\0\0\128"] = 0x11,
	["\0\0\128\191\0\0\0\0\0\0\0\0\0\0\0\0\0\0\128\63\0\0\0\0\0\0\0\0\0\0\0\0\0\0\128\191"] = 0x14,
	["\0\0\128\191\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\128\63\0\0\0\0\0\0\128\63\0\0\0\128"] = 0x15,
	["\0\0\128\191\0\0\0\0\0\0\0\0\0\0\0\0\0\0\128\191\0\0\0\0\0\0\0\0\0\0\0\0\0\0\128\63"] = 0x17,
	["\0\0\128\191\0\0\0\0\0\0\0\128\0\0\0\0\0\0\0\0\0\0\128\191\0\0\0\0\0\0\128\191\0\0\0\128"] = 0x18,
	["\0\0\0\0\0\0\128\63\0\0\0\128\0\0\128\191\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\128\63"] = 0x19,
	["\0\0\0\0\0\0\0\0\0\0\128\191\0\0\128\191\0\0\0\0\0\0\0\0\0\0\0\0\0\0\128\63\0\0\0\0"] = 0x1b,
	["\0\0\0\0\0\0\128\191\0\0\0\128\0\0\128\191\0\0\0\0\0\0\0\128\0\0\0\0\0\0\0\0\0\0\128\191"] = 0x1c,
	["\0\0\0\0\0\0\0\0\0\0\128\63\0\0\128\191\0\0\0\0\0\0\0\0\0\0\0\0\0\0\128\191\0\0\0\0"] = 0x1e,
	["\0\0\0\0\0\0\128\63\0\0\0\0\0\0\0\0\0\0\0\0\0\0\128\191\0\0\128\191\0\0\0\0\0\0\0\0"] = 0x1f,
	["\0\0\0\0\0\0\0\0\0\0\128\63\0\0\0\0\0\0\128\63\0\0\0\128\0\0\128\191\0\0\0\0\0\0\0\0"] = 0x20,
	["\0\0\0\0\0\0\128\191\0\0\0\0\0\0\0\0\0\0\0\0\0\0\128\63\0\0\128\191\0\0\0\0\0\0\0\0"] = 0x22,
	["\0\0\0\0\0\0\0\0\0\0\128\191\0\0\0\0\0\0\128\191\0\0\0\128\0\0\128\191\0\0\0\0\0\0\0\128"] = 0x23,
}
local rotationBuffer = buffer.create(36)
local bf32_rotation = buffer.writef32

local function rawBasisString(r00, r01, r02, r10, r11, r12, r20, r21, r22)
	bf32_rotation(rotationBuffer, 0, r00)
	bf32_rotation(rotationBuffer, 4, r01)
	bf32_rotation(rotationBuffer, 8, r02)
	bf32_rotation(rotationBuffer, 12, r10)
	bf32_rotation(rotationBuffer, 16, r11)
	bf32_rotation(rotationBuffer, 20, r12)
	bf32_rotation(rotationBuffer, 24, r20)
	bf32_rotation(rotationBuffer, 28, r21)
	bf32_rotation(rotationBuffer, 32, r22)
	return buffer.tostring(rotationBuffer)
end

local EMPTY_BUFFER = buffer.create(0)
local BASE_CAPABILITIES = SecurityCapabilities.new()
local CAPABILITY_BITS = {
	Plugin = 0,
	LocalUser = 1,
	WritePlayer = 2,
	RobloxScript = 3,
	RobloxEngine = 4,
	NotAccessible = 5,
	RunClientScript = 8,
	RunServerScript = 9,
	AccessOutsideWrite = 11,
	Unassigned = 15,
	LoadUnownedAsset = 16,
	LoadString = 17,
	ScriptGlobals = 18,
	CreateInstances = 19,
	Basic = 20,
	Audio = 21,
	DataStore = 22,
	Network = 23,
	Physics = 24,
	UI = 25,
	CSG = 26,
	Chat = 27,
	Animation = 28,
	AvatarAppearance = 29,
	Input = 30,
	Environment = 31,
	-- high half
	RemoteEvent = 32,
	LegacySound = 33,
	Players = 34,
	CapabilityControl = 35,
	AssetRead = 36,
	AssetManagement = 37,
	DynamicGeneration = 38,
	PlatformAvatarEditing = 39,
	AssetCreateUpdate = 40,
	Capture = 41,
	SensitiveInput = 42,
	Monetization = 43,
	LoadOwnedAsset = 44,
	Social = 45,
	ServerCommunication = 46,
	Logging = 47,
	PromptExternalPurchase = 48,
	Groups = 49,
	Teleport = 50,
	Consequences = 51,
	Material = 52,
	AvatarBehavior = 53,
	RemoteCommand = 59,
	InternalTest = 60,
	PluginOrOpenCloud = 61,
	Assistant = 62,
	Restricted = 63,
}

local function capabilityHalves(raw)
	-- TODO tostring & string.split aren't ideal but this is the only way until the feature is out of the experimental phase (SecurityCapabilities.Contains exists but the Enums that it accepts lacks some hidden bits) - NotAccessible, Unknown, Restricted
	-- ! Seems like both tostring & .Contains ignore high / internal bits (anything above CapabilityControl): RemoteCommand, InternalTest, PluginOrOpenCloud, Assistant. They're present when created & saved by Studio but can't be read through current means

	-- TODO Use https://rfcs.luau.org/type-long-integer.html once released to avoid overflow beyond ^53

	local rawString = tostring(raw)
	if rawString == "" then
		return 0, 0
	end

	local lo, hi = 0, 0
	for _, flag in string.split(rawString, " | ") do
		local b = CAPABILITY_BITS[flag]
		if b then
			if b < 32 then
				lo = bit32.bor(lo, bit32.lshift(1, b))
			else
				hi = bit32.bor(hi, bit32.lshift(1, b - 32))
			end
		end
	end
	return lo, hi
end

local function capabilityNumber(raw)
	local lo, hi = capabilityHalves(raw)
	return hi * 0x100000000 + lo
end

local function countBits(...)
	local Value = 0

	for i, bit in { ... } do
		if bit then
			Value += 2 ^ (i - 1)
		end
	end

	return Value
end

local function cframeToQuaternion(cframe)
	local _, _, _, R00, R01, R02, R10, R11, R12, R20, R21, R22 = cframe:GetComponents()
	local trace = R00 + R11 + R22
	local S, qW, qX, qY, qZ
	if trace > 0 then
		S = math.sqrt(1 + trace) * 2
		qW = 0.25 * S
		qX = (R21 - R12) / S
		qY = (R02 - R20) / S
		qZ = (R10 - R01) / S
	elseif (R00 > R11) and (R00 > R22) then
		S = math.sqrt(1 + R00 - R11 - R22) * 2
		qW = (R21 - R12) / S
		qX = 0.25 * S
		qY = (R01 + R10) / S
		qZ = (R02 + R20) / S
	elseif R11 > R22 then
		S = math.sqrt(1 + R11 - R00 - R22) * 2
		qW = (R02 - R20) / S
		qX = (R01 + R10) / S
		qY = 0.25 * S
		qZ = (R12 + R21) / S
	else
		S = math.sqrt(1 + R22 - R00 - R11) * 2
		qW = (R10 - R01) / S
		qX = (R02 + R20) / S
		qY = (R12 + R21) / S
		qZ = 0.25 * S
	end

	if qW < 0 then
		qW, qX, qY, qZ = -qW, -qX, -qY, -qZ
	end
	return qX, qY, qZ, qW
end

local function classifyTable(t)
	local len = #t
	if len == 0 then
		len = nil
	end
	if next(t, len) == nil then
		return "ValueArray"
	else
		return "ValueTable"
	end
end

local function resolveTypeName(value)
	local t = typeof(value)
	if t == "table" then
		return classifyTable(value)
	end
	return t
end

-- Scalar transforms
local scratch = buffer.create(8)

-- Big-endian bit-rotated f32, no allocations.
local bf32, ru32 = buffer.writef32, buffer.readu32
local lr32 = bit32.lrotate

local function rotf(v)
	bf32(scratch, 0, v)
	return lr32(ru32(scratch, 0), 1)
end

local function zigzag32(v)
	return (v < 0) and (2 * -v - 1) or (2 * v)
end

local function splitU64(v)
	local hi = math.floor(v / 4294967296)
	return hi, v - hi * 4294967296
end

-- 64-bit zigzag from a Lua number. Doubling happens on the halves so it
-- never round-trips through a double.
local function zigzag64(v)
	local neg = v < 0
	local hi, lo = splitU64(neg and -v or v)

	local carry = bit32.extract(lo, 31)
	lo = bit32.lshift(lo, 1)
	hi = bit32.bor(bit32.lshift(hi, 1), carry)

	if neg then -- magnitude is >= 1, so this can't underflow
		if lo == 0 then
			lo, hi = 0xFFFFFFFF, hi - 1
		else
			lo -= 1
		end
	end
	return hi, lo
end

-- 64-bit zigzag from u32 halves. No arithmetic, so `Restricted` (bit 63) --
-- which makes the value negative as an i64 -- falls out correctly.
local function zigzagHalves(hi, lo)
	local sign = bit32.extract(hi, 31)
	local shi = bit32.bor(bit32.lshift(hi, 1), bit32.extract(lo, 31))
	local slo = bit32.lshift(lo, 1)
	if sign == 1 then
		shi, slo = bit32.bnot(shi), bit32.bnot(slo)
	end
	return shi, slo
end

local function u32FromHex(hex, at)
	return tonumber(string.sub(hex, at, at + 7), 16)
end

-- Byte-plane writers

local function pokeU32Planes(sbuf, o, n, v)
	local buf = sbuf.buf
	local wu8 = buffer.writeu8
	local rshift = bit32.rshift
	wu8(buf, o, rshift(v, 24))
	wu8(buf, o + n, rshift(v, 16))
	wu8(buf, o + 2 * n, rshift(v, 8))
	wu8(buf, o + 3 * n, v)
end

local function pokeU64Planes(sbuf, o, n, hi, lo)
	pokeU32Planes(sbuf, o, n, hi)
	pokeU32Planes(sbuf, o + 4 * n, n, lo)
end

local function interleavedU32Plane(sbuf, n, base, getU32ForIndex)
	local buf = sbuf.buf
	local rshift = bit32.rshift
	local wu8 = buffer.writeu8
	for i = 1, n do
		local v = getU32ForIndex(i)
		local o = base + (i - 1)
		wu8(buf, o, rshift(v, 24))
		wu8(buf, o + n, rshift(v, 16))
		wu8(buf, o + 2 * n, rshift(v, 8))
		wu8(buf, o + 3 * n, v)
	end
end

-- Zigzag-delta referent plane. Every referent array in the format is this:
-- INST referents, PRNT object/parent, Referent props, Content ObjectRefs.
local function writeRefPlane(sbuf, n, base, getRef)
	local buf = sbuf.buf
	local rshift = bit32.rshift
	local wu8 = buffer.writeu8
	local lastRef = nil
	for i = 1, n do
		local ref = getRef(i)
		local acc = lastRef and (ref - lastRef) or ref
		lastRef = ref
		local v = zigzag32(acc)
		local o = base + (i - 1)
		wu8(buf, o, rshift(v, 24))
		wu8(buf, o + n, rshift(v, 16))
		wu8(buf, o + 2 * n, rshift(v, 8))
		wu8(buf, o + 3 * n, v)
	end
end

-- Encoder factories

local function planeEncoder(...)
	local getters = { ... }
	local k = #getters
	local rshift = bit32.rshift
	local wu8 = buffer.writeu8
	return function(sbuf, vals, n)
		local base = sbuf:allocRegion(4 * k * n)
		local buf = sbuf.buf
		local stride = 4 * n
		for p = 1, k do
			local getter = getters[p]
			local pbase = base + (p - 1) * stride
			for i = 1, n do
				local v = getter(vals[i])
				local o = pbase + (i - 1)
				wu8(buf, o, rshift(v, 24))
				wu8(buf, o + n, rshift(v, 16))
				wu8(buf, o + 2 * n, rshift(v, 8))
				wu8(buf, o + 3 * n, v)
			end
		end
	end
end

local function f32Encoder(...)
	local paths = { ... }
	local k = #paths
	local wf32 = buffer.writef32
	return function(sbuf, vals, n)
		local base = sbuf:allocRegion(4 * k * n)
		local buf = sbuf.buf
		for i = 1, n do
			local v = vals[i]
			local o = base + (i - 1) * 4 * k
			for p = 1, k do
				wf32(buf, o, paths[p](v))
				o += 4
			end
		end
	end
end

local function i16Encoder(...)
	local comps = { ... }
	local k = #comps
	local wi16 = buffer.writei16
	return function(sbuf, vals, n)
		local base = sbuf:allocRegion(2 * k * n)
		local buf = sbuf.buf
		for i = 1, n do
			local v = vals[i]
			local o = base + (i - 1) * 2 * k
			for p = 1, k do
				wi16(buf, o, v[comps[p]])
				o += 2
			end
		end
	end
end

local function flagEncoder(bits)
	return function(sbuf, vals, n)
		local base = sbuf:allocRegion(n)
		local buf = sbuf.buf
		local wu8 = buffer.writeu8
		for i = 1, n do
			local v = vals[i]
			local packed = 0
			for name, b in bits do
				if v[name] then
					packed += b
				end
			end
			wu8(buf, base + (i - 1), packed)
		end
	end
end

local function writeCFrameBody(sbuf, vals, n, optional)
	local coordsX, coordsY, coordsZ = table.create(n), table.create(n), table.create(n)
	local wu8, wstr = sbuf.writeu8, sbuf.writestring
	local identity = CFrame.identity

	for i = 1, n do
		local val = vals[i]

		if optional then
			if val == nil then
				val = identity
			end
		end

		local x, y, z, r00, r01, r02, r10, r11, r12, r20, r21, r22 = val:GetComponents()
		coordsX[i], coordsY[i], coordsZ[i] = x, y, z

		local rotStr = rawBasisString(r00, r01, r02, r10, r11, r12, r20, r21, r22)
		local id = CFrame_Rotation_Ids[rotStr]
		if id then
			wu8(sbuf, id)
		else
			wu8(sbuf, 0)
			wstr(sbuf, rotStr)
		end
	end

	local posBase = sbuf:allocRegion(12 * n)
	local planes = { coordsX, coordsY, coordsZ }
	local cbuf = sbuf.buf
	local lr, rshift = bit32.lrotate, bit32.rshift
	local bf32, ru32, bwu8 = buffer.writef32, buffer.readu32, buffer.writeu8
	for p = 1, 3 do
		local coords = planes[p]
		local pbase = posBase + (p - 1) * 4 * n
		for i = 1, n do
			bf32(scratch, 0, coords[i])
			local v = lr(ru32(scratch, 0), 1)
			local o = pbase + (i - 1)
			bwu8(cbuf, o, rshift(v, 24))
			bwu8(cbuf, o + n, rshift(v, 16))
			bwu8(cbuf, o + 2 * n, rshift(v, 8))
			bwu8(cbuf, o + 3 * n, v)
		end
	end
end

local attributeRefOfHandle
local attributeRefsInline = false

local buildAttributeBlob

local Attribute_Encoders
Attribute_Encoders = {
	_packMultiple = function(encoder, value1, value2, value3)
		local buf1, size1 = encoder(value1)
		local buf2, size2 = encoder(value2)

		local len = size1 + size2
		local buf3, size3

		if value3 ~= nil then
			buf3, size3 = encoder(value3)
			len += size3
		end

		local b = buffer.create(len)

		buffer.copy(b, 0, buf1)
		buffer.copy(b, size1, buf2)

		if value3 ~= nil then
			buffer.copy(b, size1 + size2, buf3)
		end

		return b, len
	end,
	_makeSequence = function(keypoint_handler, keypointSize)
		return function(raw)
			local keypoints = raw.Keypoints
			local n = #keypoints

			local len = 4 + keypointSize * n
			local b = buffer.create(len)

			buffer.writeu32(b, 0, n)

			local offset = 4
			for _, keypoint in keypoints do
				keypoint_handler(keypoint, b, offset)
				offset += keypointSize
			end

			return b, len
		end
	end,
	_writeI64LE = function(b, offset, raw)
		local low = bit32.band(raw, 0xFFFFFFFF)
		local high = (raw - low) / 0x100000000

		buffer.writei32(b, offset, low)
		buffer.writei32(b, offset + 4, high)
	end,
	_packF32 = nil,
	_packI16 = nil,
	_makeVectorPacker = function(writeFunc, elementSize)
		return function(X, Y, Z)
			local len = Z and (elementSize * 3) or (elementSize * 2)
			local b = buffer.create(len)

			writeFunc(b, 0, X)
			writeFunc(b, elementSize, Y)
			if Z then
				writeFunc(b, elementSize * 2, Z)
			end

			return b, len
		end
	end,
	--------------------------------------------------------------
	--------------------------------------------------------------
	--------------------------------------------------------------
	["nil"] = function(raw)
		return EMPTY_BUFFER, 0
	end,
	["string"] = function(raw)
		local raw_len = #raw
		local len = 4 + raw_len

		local b = buffer.create(len)

		buffer.writeu32(b, 0, raw_len)
		buffer.writestring(b, 4, raw)

		return b, len
	end,
	["boolean"] = function(raw)
		local b = buffer.create(1)

		buffer.writeu8(b, 0, raw and 1 or 0)

		return b, 1
	end,
	["number"] = function(raw) -- double
		local b = buffer.create(8)

		buffer.writef64(b, 0, raw)

		return b, 8
	end,
	["ValueArray"] = function(raw)
		-- #raw is unreliable once holes are introduced.
		local n = 0
		for k in raw do
			if type(k) == "number" and k > n and k == math.floor(k) and k >= 1 then
				n = k
			end
		end

		local bufs = table.create(n)
		local len = 4
		local count = 0

		for i = 1, n do
			local value = raw[i]
			local b, size

			-- Nested InstanceHandles require Roblox's unavailable ExpandedSerializer.
			if value == nil or typeof(value) == "InstanceHandle" then
				-- Hole marker: single byte, preserves array position.
				b = buffer.create(1)
				buffer.writeu8(b, 0, 0x01)
				size = 1
			else
				local valueTypeName = resolveTypeName(value)
				local typeId = Attribute_Type_Ids[valueTypeName]
				local descriptor = Attribute_Encoders[valueTypeName]
				if not descriptor then
					continue
				end
				local dataBuf, dataSize = descriptor(value)

				if not dataBuf then
					-- Declined (an instance reference with no referent): keep the
					-- slot so the remaining indices still line up.
					b = buffer.create(1)
					buffer.writeu8(b, 0, 0x01)
					size = 1
				else
					b = buffer.create(1 + dataSize)
					buffer.writeu8(b, 0, typeId)
					buffer.copy(b, 1, dataBuf)
					size = 1 + dataSize
				end
			end

			count += 1
			bufs[count] = b
			len += size
		end

		local b = buffer.create(len)
		buffer.writeu32(b, 0, count)

		local offset = 4
		for i = 1, count do
			local bb = bufs[i]
			buffer.copy(b, offset, bb)
			offset += buffer.len(bb)
		end

		return b, len
	end,
	["ValueTable"] = function(raw)
		local keys = {}
		local keyMap = {}
		local n = 0

		for k in raw do
			n += 1
			local keyStr = tostring(k)
			keys[n] = keyStr
			keyMap[keyStr] = k
		end

		table.sort(keys)

		local bufs = table.create(n)
		local len = 4
		local count = 0

		for i = 1, n do
			local keyStr = keys[i]
			local value = raw[keyMap[keyStr]]
			-- Nested InstanceHandles require Roblox's unavailable ExpandedSerializer.
			if typeof(value) == "InstanceHandle" then
				continue
			end

			local valueTypeName = resolveTypeName(value)
			local typeId = Attribute_Type_Ids[valueTypeName]
			local descriptor = Attribute_Encoders[valueTypeName]
			if not descriptor then
				continue
			end
			local dataBuf, dataSize = descriptor(value)

			if not dataBuf then
				continue
			end

			local keyLen = #keyStr
			local size = 4 + keyLen + 1 + dataSize
			local b = buffer.create(size)

			buffer.writeu32(b, 0, keyLen)
			buffer.writestring(b, 4, keyStr)
			buffer.writeu8(b, 4 + keyLen, typeId)
			buffer.copy(b, 4 + keyLen + 1, dataBuf)

			count += 1
			bufs[count] = b
			len += size
		end

		local b = buffer.create(len)
		buffer.writeu32(b, 0, count)

		local offset = 4
		for i = 1, count do
			local bb = bufs[i]
			buffer.copy(b, offset, bb)
			offset += buffer.len(bb)
		end

		return b, len
	end,
	["UDim"] = function(raw)
		local b = buffer.create(8)

		buffer.writef32(b, 0, raw.Scale)
		buffer.writei32(b, 4, raw.Offset)

		return b, 8
	end,
	["UDim2"] = function(raw)
		return Attribute_Encoders._packMultiple(Attribute_Encoders["UDim"], raw.X, raw.Y)
	end,
	["Ray"] = function(raw)
		return Attribute_Encoders._packMultiple(Attribute_Encoders["Vector3"], raw.Origin, raw.Direction)
	end,
	["Faces"] = function(raw)
		local b = buffer.create(4)

		buffer.writeu32(b, 0, countBits(raw.Right, raw.Top, raw.Back, raw.Left, raw.Bottom, raw.Front))

		return b, 4
	end,
	["Axes"] = function(raw)
		local b = buffer.create(4)

		buffer.writeu32(b, 0, countBits(raw.X, raw.Y, raw.Z))

		return b, 4
	end,
	["BrickColor"] = function(raw)
		local b = buffer.create(4)

		buffer.writeu32(b, 0, raw.Number)

		return b, 4
	end,
	["Color3"] = function(raw)
		return Attribute_Encoders._packF32(raw.R, raw.G, raw.B)
	end,
	["Vector2"] = function(raw)
		return Attribute_Encoders._packF32(raw.X, raw.Y)
	end,
	["Vector3"] = function(raw)
		return Attribute_Encoders._packF32(raw.X, raw.Y, raw.Z)
	end,
	["Vector2int16"] = function(raw)
		return Attribute_Encoders._packI16(raw.X, raw.Y)
	end,
	["Vector3int16"] = function(raw)
		return Attribute_Encoders._packI16(raw.X, raw.Y, raw.Z)
	end,
	["CFrame"] = function(raw)
		local X, Y, Z, R00, R01, R02, R10, R11, R12, R20, R21, R22 = raw:GetComponents()

		local rotation_ID = CFrame_Rotation_Ids[rawBasisString(R00, R01, R02, R10, R11, R12, R20, R21, R22)]

		local len = rotation_ID and 13 or 49
		local b = buffer.create(len)

		local _packF32 = Attribute_Encoders._packF32
		local position = _packF32(X, Y, Z)
		buffer.copy(b, 0, position)

		if rotation_ID then
			buffer.writeu8(b, 12, rotation_ID)
		else
			buffer.writeu8(b, 12, 0x0)

			local xBasis = _packF32(R00, R01, R02)
			buffer.copy(b, 13, xBasis)
			local yBasis = _packF32(R10, R11, R12)
			buffer.copy(b, 13 + 12, yBasis)
			local zBasis = _packF32(R20, R21, R22)
			buffer.copy(b, 13 + 24, zBasis)
		end

		return b, len
	end,
	["EnumItem"] = function(raw)
		local nameBuf, nameSize = Attribute_Encoders["string"](tostring(raw.EnumType))

		local len = nameSize + 4
		local b = buffer.create(len)

		buffer.copy(b, 0, nameBuf)
		buffer.writeu32(b, nameSize, raw.Value)

		return b, len
	end,
	["NumberSequence"] = nil,
	["NumberSequenceKeypoint"] = function(keypoint, b, offset)
		if not b then
			return Attribute_Encoders._packF32(keypoint.Envelope, keypoint.Time, keypoint.Value)
		end

		buffer.writef32(b, offset, keypoint.Envelope)
		offset += 4
		buffer.writef32(b, offset, keypoint.Time)
		offset += 4
		buffer.writef32(b, offset, keypoint.Value)
	end,
	["ColorSequence"] = nil,
	["ColorSequenceKeypoint"] = function(keypoint, b, offset)
		local value = Attribute_Encoders["Color3"](keypoint.Value)

		if not b then
			b = buffer.create(20)
			offset = 0
		end

		buffer.writef32(b, offset, 0)
		offset += 4
		buffer.writef32(b, offset, keypoint.Time)
		offset += 4
		buffer.copy(b, offset, value)

		return b, 20
	end,
	["NumberRange"] = function(raw)
		return Attribute_Encoders._packF32(raw.Min, raw.Max)
	end,
	["Rect"] = function(raw)
		return Attribute_Encoders._packMultiple(Attribute_Encoders["Vector2"], raw.Min, raw.Max)
	end,
	["PhysicalProperties"] = function(raw)
		local b = buffer.create(25)

		-- rbxl uses flag 0-3, meanwhile attributes use 1 as it's always set; can keep 3 for compatibility with both
		-- * PhysicalProperties.new(0,0,0).AcousticAbsorption could be used as default value to compare AcousticAbsorption against
		buffer.writeu8(b, 0, 1)

		buffer.writef32(b, 1, raw.Density)
		buffer.writef32(b, 5, raw.Friction)
		buffer.writef32(b, 9, raw.Elasticity)
		buffer.writef32(b, 13, raw.FrictionWeight)
		buffer.writef32(b, 17, raw.ElasticityWeight)
		buffer.writef32(b, 21, raw.AcousticAbsorption)

		return b, 25
	end,
	["Color3uint8"] = function(raw)
		local b = buffer.create(3)

		buffer.writeu8(b, 0, math.floor(raw.R * 255))
		buffer.writeu8(b, 1, math.floor(raw.G * 255))
		buffer.writeu8(b, 2, math.floor(raw.B * 255))

		return b, 3
	end,
	["Region3"] = function(raw)
		local Translation = raw.CFrame.Position
		local HalfSize = raw.Size * 0.5

		return Attribute_Encoders._packMultiple(
			Attribute_Encoders["Vector3"],
			Translation - HalfSize,
			Translation + HalfSize
		)
	end,
	["Region3int16"] = function(raw)
		return Attribute_Encoders._packMultiple(Attribute_Encoders["Vector3int16"], raw.Min, raw.Max)
	end,
	["Font"] = function(raw)
		local encoder = Attribute_Encoders["string"]

		local familyBuf, familySize = encoder(raw.Family)
		local faceIdBuf, faceIdSize = encoder("")

		local len = 3 + familySize + faceIdSize
		local b = buffer.create(len)

		local hasWeight, weight = pcall(index, raw, "Weight")
		local hasStyle, style = pcall(index, raw, "Style")

		buffer.writeu16(b, 0, hasWeight and weight.Value or 0)
		buffer.writeu8(b, 2, hasStyle and style.Value or 0)

		buffer.copy(b, 3, familyBuf)
		buffer.copy(b, 3 + familySize, faceIdBuf)

		return b, len
	end,
	["SecurityCapabilities"] = function(raw)
		local b = buffer.create(8)

		if raw == BASE_CAPABILITIES then
			return b, 8
		end

		Attribute_Encoders._writeI64LE(b, 0, capabilityNumber(raw))

		return b, 8
	end,
	["Path2DControlPoint"] = function(raw)
		return Attribute_Encoders._packMultiple(
			Attribute_Encoders["UDim2"],
			raw.Position,
			raw.LeftTangent,
			raw.RightTangent
		)
	end,
	["TweenInfo"] = function(raw)
		local b = buffer.create(21)

		buffer.writef32(b, 0, raw.Time)
		buffer.writef32(b, 4, raw.DelayTime)
		buffer.writei32(b, 8, raw.RepeatCount)
		buffer.writeu32(b, 12, raw.EasingStyle.Value)
		buffer.writeu32(b, 16, raw.EasingDirection.Value)
		buffer.writeu8(b, 20, raw.Reverses and 1 or 0)

		return b, 21
	end,
	["InstanceHandle"] = function(raw)
		if not attributeRefsInline then
			return nil -- XML keeps it out of the blob, in a sibling <Ref>
		end

		local ref = attributeRefOfHandle(raw)
		if not ref then
			return nil
		end

		local b = buffer.create(4)

		buffer.writeu32(b, 0, ref)

		return b, 4
	end,
}

do -- Sequences
	Attribute_Encoders["NumberSequence"] =
		Attribute_Encoders._makeSequence(Attribute_Encoders["NumberSequenceKeypoint"], 12)

	Attribute_Encoders["ColorSequence"] =
		Attribute_Encoders._makeSequence(Attribute_Encoders["ColorSequenceKeypoint"], 20)
end

do -- Vectors
	Attribute_Encoders._packF32 = Attribute_Encoders._makeVectorPacker(buffer.writef32, 4)

	Attribute_Encoders._packI16 = Attribute_Encoders._makeVectorPacker(buffer.writei16, 2)
end

setmetatable(Attribute_Encoders, {
	__index = function(_, typeName)
		rawset(Attribute_Encoders, typeName, false)
		warn("UNSUPPORTED ATTRIBUTE TYPE (OPEN A GITHUB ISSUE): ", typeName)
		return false
	end,
})

local Binary_Encoders = {
	["string"] = function(sbuf, vals, n)
		local total = 4 * n
		for i = 1, n do
			total += #vals[i]
		end
		local o = sbuf:allocRegion(total)
		local buf = sbuf.buf
		local wu32, wstr = buffer.writeu32, buffer.writestring
		for i = 1, n do
			local v = vals[i]
			local l = #v
			wu32(buf, o, l)
			wstr(buf, o + 4, v)
			o += 4 + l
		end
	end,
	["bool"] = function(sbuf, vals, n)
		local base = sbuf:allocRegion(n)
		local buf = sbuf.buf
		local wu8 = buffer.writeu8
		for i = 1, n do
			if vals[i] then
				wu8(buf, base + (i - 1), 1)
			end
		end
	end,

	["int"] = planeEncoder(zigzag32),
	["float"] = planeEncoder(rotf),

	["double"] = function(sbuf, vals, n)
		local base = sbuf:allocRegion(8 * n)
		local buf = sbuf.buf
		local wf64 = buffer.writef64
		for i = 1, n do
			wf64(buf, base + (i - 1) * 8, vals[i])
		end
	end,

	["UDim"] = planeEncoder(function(v)
		return rotf(v.Scale)
	end, function(v)
		return zigzag32(v.Offset)
	end),

	["UDim2"] = planeEncoder(function(v)
		return rotf(v.X.Scale)
	end, function(v)
		return rotf(v.Y.Scale)
	end, function(v)
		return zigzag32(v.X.Offset)
	end, function(v)
		return zigzag32(v.Y.Offset)
	end),

	["Ray"] = f32Encoder(function(v)
		return v.Origin.X
	end, function(v)
		return v.Origin.Y
	end, function(v)
		return v.Origin.Z
	end, function(v)
		return v.Direction.X
	end, function(v)
		return v.Direction.Y
	end, function(v)
		return v.Direction.Z
	end),

	["Faces"] = flagEncoder({ Right = 1, Top = 2, Back = 4, Left = 8, Bottom = 16, Front = 32 }),
	["Axes"] = flagEncoder({ X = 1, Y = 2, Z = 4 }),

	["BrickColor"] = planeEncoder(function(v)
		return v.Number
	end),

	["Color3"] = planeEncoder(function(v)
		return rotf(v.R)
	end, function(v)
		return rotf(v.G)
	end, function(v)
		return rotf(v.B)
	end),
	["Vector2"] = planeEncoder(function(v)
		return rotf(v.X)
	end, function(v)
		return rotf(v.Y)
	end),
	["Vector3"] = planeEncoder(function(v)
		return rotf(v.X)
	end, function(v)
		return rotf(v.Y)
	end, function(v)
		return rotf(v.Z)
	end),
	["Vector2int16"] = i16Encoder("X", "Y"),

	["CFrame"] = function(sbuf, vals, n)
		writeCFrameBody(sbuf, vals, n, nil)
	end,

	["Enum"] = planeEncoder(function(v)
		return v.Value
	end),

	["Referent"] = function(sbuf, vals, n, refs)
		writeRefPlane(sbuf, n, sbuf:allocRegion(4 * n), function(i)
			local val = vals[i]
			return (val and refs[val]) or -1
		end)
	end,

	["Vector3int16"] = i16Encoder("X", "Y", "Z"),

	["NumberSequence"] = function(sbuf, vals, n)
		local total = 4 * n
		for i = 1, n do
			total += 12 * #vals[i].Keypoints
		end
		local o = sbuf:allocRegion(total)
		local buf = sbuf.buf
		local wu32, wf32 = buffer.writeu32, buffer.writef32
		for i = 1, n do
			local keypoints = vals[i].Keypoints
			wu32(buf, o, #keypoints)
			o += 4
			for _, kp in keypoints do
				wf32(buf, o, kp.Time)
				wf32(buf, o + 4, kp.Value)
				wf32(buf, o + 8, kp.Envelope)
				o += 12
			end
		end
	end,
	["ColorSequence"] = function(sbuf, vals, n)
		local total = 4 * n
		for i = 1, n do
			total += 20 * #vals[i].Keypoints
		end
		local o = sbuf:allocRegion(total)
		local buf = sbuf.buf
		local wu32, wf32 = buffer.writeu32, buffer.writef32
		for i = 1, n do
			local keypoints = vals[i].Keypoints
			wu32(buf, o, #keypoints)
			o += 4
			for _, kp in keypoints do
				local c = kp.Value
				wf32(buf, o, kp.Time)
				wf32(buf, o + 4, c.R)
				wf32(buf, o + 8, c.G)
				wf32(buf, o + 12, c.B)
				wf32(buf, o + 16, 0) -- envelope, unused for ColorSequence, always 0
				o += 20
			end
		end
	end,

	["NumberRange"] = f32Encoder(function(v)
		return v.Min
	end, function(v)
		return v.Max
	end),

	["Rect"] = planeEncoder(function(v)
		return rotf(v.Min.X)
	end, function(v)
		return rotf(v.Min.Y)
	end, function(v)
		return rotf(v.Max.X)
	end, function(v)
		return rotf(v.Max.Y)
	end),

	["PhysicalProperties"] = function(sbuf, vals, n)
		sbuf:reserve(25 * n)
		local buf = sbuf.buf
		local o = sbuf.len
		local wu8, wf32 = buffer.writeu8, buffer.writef32
		for i = 1, n do
			local val = vals[i]
			if val then
				wu8(buf, o, 3)
				wf32(buf, o + 1, val.Density)
				wf32(buf, o + 5, val.Friction)
				wf32(buf, o + 9, val.Elasticity)
				wf32(buf, o + 13, val.FrictionWeight)
				wf32(buf, o + 17, val.ElasticityWeight)
				wf32(buf, o + 21, val.AcousticAbsorption)
				o += 25
			else
				wu8(buf, o, 0)
				o += 1
			end
		end
		sbuf.len = o
	end,

	["Color3uint8"] = function(sbuf, vals, n)
		local base = sbuf:allocRegion(3 * n)
		local buf = sbuf.buf
		local wu8 = buffer.writeu8
		local floor = math.floor
		for i = 1, n do
			local val = vals[i]
			local o = base + (i - 1)
			wu8(buf, o, floor(val.R * 255 + 0.5))
			wu8(buf, o + n, floor(val.G * 255 + 0.5))
			wu8(buf, o + 2 * n, floor(val.B * 255 + 0.5))
		end
	end,

	["int64"] = function(sbuf, vals, n)
		local base = sbuf:allocRegion(8 * n)
		for i = 1, n do
			pokeU64Planes(sbuf, base + (i - 1), n, zigzag64(vals[i]))
		end
	end,

	["SharedString"] = function(sbuf, vals, n, sstr)
		local base = sbuf:allocRegion(4 * n)
		interleavedU32Plane(sbuf, n, base, function(i)
			local content = vals[i]

			local index = sstr.hashes[content]
			if not index then
				index = sstr.count
				sstr.hashes[content] = index
				sstr.count += 1
				sstr.order[index + 1] = content
			end
			return index
		end)
	end,

	["OptionalCoordinateFrame"] = function(sbuf, vals, n)
		sbuf:writeu8(0x10) -- Type_Ids.CFrame
		writeCFrameBody(sbuf, vals, n, true)

		sbuf:writeu8(0x02) -- Type_Ids.bool
		local boolBase = sbuf:allocRegion(n)
		local buf = sbuf.buf
		local wu8 = buffer.writeu8
		for i = 1, n do
			if vals[i] ~= nil then
				wu8(buf, boolBase + (i - 1), 1)
			end
		end
	end,
	["UniqueId"] = function(sbuf, vals, n)
		local base = sbuf:allocRegion(16 * n)

		for i = 1, n do
			local val = vals[i]
			local o = base + (i - 1)
			local hex = string.gsub(val, "%-", "")
			local randHi, randLo = zigzagHalves(u32FromHex(hex, 1), u32FromHex(hex, 9))

			pokeU32Planes(sbuf, o, n, u32FromHex(hex, 25))
			pokeU32Planes(sbuf, o + 4 * n, n, u32FromHex(hex, 17))
			pokeU32Planes(sbuf, o + 8 * n, n, randHi)
			pokeU32Planes(sbuf, o + 12 * n, n, randLo)
		end
	end,
	["Font"] = function(sbuf, vals, n)
		local wlstr, wu16, wu8, wu32 = sbuf.writeLenString, sbuf.writeu16, sbuf.writeu8, sbuf.writeu32
		for i = 1, n do
			local val = vals[i]

			local hasWeight, weight = pcall(index, val, "Weight")
			local hasStyle, style = pcall(index, val, "Style")

			wlstr(sbuf, val.Family)
			wu16(sbuf, hasWeight and weight.Value or 0)
			wu8(sbuf, hasStyle and style.Value or 0)
			wu32(sbuf, 0) -- CachedFaceId can't be indexed
		end
	end,
	["SecurityCapabilities"] = function(sbuf, vals, n)
		local base = sbuf:allocRegion(8 * n)
		for i = 1, n do
			local lo, hi = capabilityHalves(vals[i])
			pokeU64Planes(sbuf, base + (i - 1), n, zigzagHalves(hi, lo))
		end
	end,
	["Content"] = function(sbuf, vals, n)
		local uris = {}

		local base = sbuf:allocRegion(4 * n)
		interleavedU32Plane(sbuf, n, base, function(i)
			local v = vals[i]
			if v ~= nil and v.SourceType == Enum.ContentSourceType.Uri then
				table.insert(uris, v.Uri or "")
				return zigzag32(1)
			end
			return 0
		end)

		sbuf:writeu32(#uris)
		for _, uri in uris do
			sbuf:writeLenString(uri)
		end

		sbuf:writeu32(0) -- object refs: all downgraded to type 0
		sbuf:writeu32(0) -- external refs
	end,
}

for datatype, sameAs in
	{
		["NetAssetRef"] = "SharedString",
		["ContentId"] = "string",
		["BinaryString"] = "string",
		["ProtectedString"] = "string",
	}
do
	Type_Ids[datatype] = Type_Ids[sameAs]
	Binary_Encoders[datatype] = Binary_Encoders[sameAs]
end

local ESCAPES_PATTERN = "[&<>\"'\0\1-\9\11-\12\14-\31\127-\255]" -- * The safe way is to escape all five characters in text. However, the three characters " ' and > needn't be escaped in text
-- %z (\0 aka NULL) might not be needed as Roblox automatically converts it to space everywhere it seems like
-- Characters from: https://create.roblox.com/docs/en-us/ui/rich-text#escape-forms
-- * EscapesPattern should be ordered from most common to least common characters for sake of speed
-- * Might wanna use their numerical codes instead of named codes for reduced file size (Could be an Option)
-- TODO Maybe we should invert the pattern to only allow certain characters (future-proof)
local ESCAPES = {
	["&"] = "&amp;", -- 38
	["<"] = "&lt;", -- 60
	[">"] = "&gt;", -- 62
	['"'] = "&#34;", --  quot
	["'"] = "&#39;", -- apos
	["\0"] = "",
}

for rangeStart, rangeEnd in string.gmatch(ESCAPES_PATTERN, "(.)%-(.)") do
	for charCode = string.byte(rangeStart), string.byte(rangeEnd) do
		ESCAPES[string.char(charCode)] = "&#" .. charCode .. ";"
	end
end

local XML_Encoders
XML_Encoders = {
	_cdata = function(raw) -- ? Normally Roblox doesn't use CDATA unless the string has newline characters (\n); We rather CDATA everything for sake of speed
		return "<![CDATA[" .. raw .. "]]>"
	end,
	_normalizeNumber = function(raw)
		if raw ~= raw then
			return "NAN"
		elseif raw == math.huge then
			return "INF"
		elseif raw == -math.huge then
			return "-INF"
		end

		return raw
	end,
	_normalizeRange = function(raw)
		return raw ~= raw and "0" or raw -- Normally we should return "-nan(ind)" instead of "0" but this adds more compatibility
	end,
	_minMax = function(min, max, encoder)
		return "<min>" .. encoder(min) .. "</min><max>" .. encoder(max) .. "</max>"
	end,
	_makeSequence = function(keypoint_handler)
		-- tostring(raw) also works (but way slower rn)
		-- ? Trailing whitespace after Envelope is needed for lune compatibility
		return function(raw)
			local sequence = ""

			for _, keypoint in raw.Keypoints do
				sequence ..= keypoint_handler(keypoint)
			end

			return sequence
		end
	end,
	_vector = function(X, Y, Z)
		local Value = "<X>" .. X .. "</X><Y>" .. Y .. "</Y>"

		if Z then
			Value ..= "<Z>" .. Z .. "</Z>"
		end

		return Value
	end,
	--------------------------------------------------------------
	--------------------------------------------------------------
	--------------------------------------------------------------
	Axes = function(raw)
		return "<axes>" .. countBits(raw.X, raw.Y, raw.Z) .. "</axes>"
	end,

	BinaryString = function(raw) -- ! only add raw == nil if such edge-case exists (note it)
		return raw == "" and "" or base64encode(raw)
	end,

	BrickColor = function(raw)
		return raw.Number -- * Roblox encodes the tags as "int", but this is not required for Roblox to properly decode the type. For better compatibility, it is preferred that third-party implementations encode and decode "BrickColor" tags instead. Could also use "int" or "Color3uint8"
	end,
	CFrame = function(raw)
		local X, Y, Z, R00, R01, R02, R10, R11, R12, R20, R21, R22 = raw:GetComponents()
		return XML_Encoders._vector(X, Y, Z)
			.. "<R00>"
			.. R00
			.. "</R00><R01>"
			.. R01
			.. "</R01><R02>"
			.. R02
			.. "</R02><R10>"
			.. R10
			.. "</R10><R11>"
			.. R11
			.. "</R11><R12>"
			.. R12
			.. "</R12><R20>"
			.. R20
			.. "</R20><R21>"
			.. R21
			.. "</R21><R22>"
			.. R22
			.. "</R22>",
			"CoordinateFrame"
	end,

	Color3 = function(raw)
		return "<R>" .. raw.R .. "</R><G>" .. raw.G .. "</G><B>" .. raw.B .. "</B>"
	end,
	Color3uint8 = function(raw)
		return 0xFF000000
			+ (math.floor(raw.R * 255) * 0x10000)
			+ (math.floor(raw.G * 255) * 0x100)
			+ math.floor(raw.B * 255)
	end,
	ColorSequence = nil,
	ColorSequenceKeypoint = function(keypoint)
		local _normalizeRange = XML_Encoders._normalizeRange

		local color3 = keypoint.Value

		return _normalizeRange(keypoint.Time)
			.. " "
			.. _normalizeRange(color3.R)
			.. " "
			.. _normalizeRange(color3.G)
			.. " "
			.. _normalizeRange(color3.B)
			.. " 0 "
	end,
	Content = function(raw) -- Object/Opaque have no Luau constructor; binary writes them as None, so match that here
		-- * Currently the only way to tell which properties serialize (CanSave & CanLoad don't help here) is either API-2 dump or ReflectionService
		return raw.SourceType == Enum.ContentSourceType.Uri and "<uri>" .. XML_Encoders.string(raw.Uri) .. "</uri>"
			or "<null></null>"
	end,
	ContentId = function(raw) -- ! only add raw == nil if such edge-case exists (note it)
		return raw == "" and "<null></null>" or "<url>" .. XML_Encoders.string(raw) .. "</url>", "Content"
	end,
	CoordinateFrame = function(raw)
		return "<CFrame>" .. XML_Encoders.CFrame(raw) .. "</CFrame>"
	end,
	-- DateTime = function(raw) return raw.UnixTimestampMillis end, -- ? Doesn't have serializer
	EnumItem = function(raw)
		return raw.Value, "token"
	end,
	Faces = function(raw)
		-- The text of this element is formatted as an integer between 0 and 63
		return "<faces>" .. countBits(raw.Right, raw.Top, raw.Back, raw.Left, raw.Bottom, raw.Front) .. "</faces>"
	end,
	Font = function(raw)
		-- TODO (OPTIONAL ELEMENT): Figure out how to determine (ContentId) <CachedFaceId><url>rbxasset://fonts/GothamSSm-Medium.otf</url></CachedFaceId>
		--[[
		? game:GetService("TextService"):GetFontMemoryData()
		? rbxasset://fonts/families/{Enum.Font.BuilderSans.Name}.json
		]]

		local hasWeight, weight = pcall(index, raw, "Weight")
		local hasStyle, style = pcall(index, raw, "Style")

		return "<Family>"
			.. XML_Encoders.ContentId(raw.Family)
			.. "</Family><Weight>"
			.. (hasWeight and XML_Encoders.EnumItem(weight) or "")
			.. "</Weight><Style>"
			.. (hasStyle and style.Name or "") -- Weird but this field accepts .Name of enum instead..
			.. "</Style>"
	end,
	NetAssetRef = nil,
	NumberRange = function(raw) -- tostring(raw) also works
		local _normalizeRange = XML_Encoders._normalizeRange

		return _normalizeRange(raw.Min) .. " " .. _normalizeRange(raw.Max) --[[.. " "]] -- ! This might be required for compatibility; _normalizeRange  is not needed here but it fixes the issue where "nan 10" value would reset to "0 0"
	end,
	NumberSequence = nil,
	NumberSequenceKeypoint = function(keypoint)
		local _normalizeRange = XML_Encoders._normalizeRange

		return _normalizeRange(keypoint.Time)
			.. " "
			.. _normalizeRange(keypoint.Value)
			.. " "
			.. _normalizeRange(keypoint.Envelope)
			.. " "
	end,

	PhysicalProperties = function(raw)
		local CustomPhysics = "<CustomPhysics>" .. XML_Encoders.bool(raw and true or false) .. "</CustomPhysics>"

		return raw
				and CustomPhysics .. "<Density>" .. raw.Density .. "</Density><Friction>" .. raw.Friction .. "</Friction><Elasticity>" .. raw.Elasticity .. "</Elasticity><FrictionWeight>" .. raw.FrictionWeight .. "</FrictionWeight><ElasticityWeight>" .. raw.ElasticityWeight .. "</ElasticityWeight><AcousticAbsorption>" .. raw.AcousticAbsorption .. "</AcousticAbsorption>"
			or CustomPhysics
	end,
	ProtectedString = function(raw)
		return string_find(raw, "]]>") and string.gsub(raw, ESCAPES_PATTERN, ESCAPES) or XML_Encoders._cdata(raw)
	end,
	Ray = function(raw)
		local vector3 = XML_Encoders.Vector3

		return "<origin>" .. vector3(raw.Origin) .. "</origin><direction>" .. vector3(raw.Direction) .. "</direction>"
	end,
	Rect = function(raw)
		return XML_Encoders._minMax(raw.Min, raw.Max, XML_Encoders.Vector2), "Rect2D"
	end,
	Region3 = function(raw) -- ? Doesn't have serializer, the math is correct though
		local Translation = raw.CFrame.Position
		local HalfSize = raw.Size * 0.5

		return XML_Encoders._minMax(Translation - HalfSize, Translation + HalfSize, XML_Encoders.Vector3)
	end,
	Region3int16 = function(raw)
		return XML_Encoders._minMax(raw.Min, raw.Max, XML_Encoders.Vector3int16)
	end,

	SharedString = function(raw)
		return sharedStrings[XML_Encoders.BinaryString(raw)]
	end,
	SecurityCapabilities = function(raw)
		if raw == BASE_CAPABILITIES then
			return 0
		end

		return capabilityNumber(raw)
	end,

	TweenInfo = function(raw)
		local _normalizeNumber = XML_Encoders._normalizeNumber
		return "Time:"
			.. _normalizeNumber(raw.Time)
			.. " DelayTime:"
			.. _normalizeNumber(raw.DelayTime)
			.. " RepeatCount:"
			.. _normalizeNumber(raw.RepeatCount)
			.. " Reverses:"
			.. (raw.Reverses and "True" or "False")
			.. " EasingDirection:"
			.. raw.EasingDirection.Name
			.. " EasingStyle:"
			.. raw.EasingStyle.Name
	end,
	UDim = function(raw)
		return "<S>" .. raw.Scale .. "</S><O>" .. raw.Offset .. "</O>"
	end,
	UDim2 = function(raw)
		local X, Y = raw.X, raw.Y

		return "<XS>"
			.. X.Scale
			.. "</XS><XO>"
			.. X.Offset
			.. "</XO><YS>"
			.. Y.Scale
			.. "</YS><YO>"
			.. Y.Offset
			.. "</YO>"
	end,

	UniqueId = function(raw) --  Roblox Staff: It actually doesn’t have a value assigned outside of Roblox Studio and Open Cloud execution. UniqueIdLookupService
		-- 	--[[
		-- 		UniqueId properties might be random everytime Studio saves a place file
		-- 		and don't have a use right now outside of packages, which SSI doesn't
		-- 		account for anyway. They generate diff noise, so we shouldn't serialize
		-- 		them until we have to.
		-- 	]]
		-- 	-- https://github.com/MaximumADHD/Roblox-Client-Tracker/blob/master/LuaPackages/Packages/_Index/ApolloClient/ApolloClient/utilities/common/makeUniqueId.lua#L68
		return string.gsub(raw, "-", "") -- seems to be string type by default
	end,

	Vector2 = function(raw)
		return XML_Encoders._vector(raw.X, raw.Y)
	end,
	Vector2int16 = nil,
	Vector3 = function(raw)
		return XML_Encoders._vector(raw.X, raw.Y, raw.Z)
	end,
	Vector3int16 = nil,
	bool = function(raw)
		return raw and "true" or "false"
	end,
	double = nil, -- Float64
	float = nil, -- Float32
	int = nil, -- Int32
	int64 = nil, -- Int64 (long)
	string = function(raw)
		return (raw == nil or raw == "") and ""
			or string_find(raw, "]]>") and string.gsub(raw, ESCAPES_PATTERN, ESCAPES)
			or XML_Encoders._cdata(string.gsub(raw, "\0", ""))
	end,

	--------------------------------------------------------------
	-----------%localappdata%/Roblox/GlobalSettings_13.xml--------
	-----------------------settings().Studio----------------------
	--------------------------------------------------------------
	-- QDir = function(raw) -- ? Not sure
	-- 	return raw
	-- end,
	-- QFont = function(raw) -- ? Not sure
	-- 	return raw
	-- end,
}

do -- Sequences
	XML_Encoders.NumberSequence = XML_Encoders._makeSequence(XML_Encoders.NumberSequenceKeypoint)

	XML_Encoders.ColorSequence = XML_Encoders._makeSequence(XML_Encoders.ColorSequenceKeypoint)
end

for encoderName, redirectName in
	{
		NetAssetRef = "SharedString",
		Vector2int16 = "Vector2",
		Vector3int16 = "Vector3",
		double = "_normalizeNumber",
		float = "_normalizeNumber",
		int = "_normalizeNumber",
		int64 = "_normalizeNumber",
	}
do
	XML_Encoders[encoderName] = XML_Encoders[redirectName]
end

local ClassList, FetchAPI
local RiskyServicesDisabled
do
	local ClassPropertyExceptions = arrayToDict({
		Whitelist = {},
		Blacklist = {
			BillboardGui = { "PlayerToHideFrom" },
			LuaSourceContainer = { "ScriptGuid" },
			Instance = { "UniqueId", "HistoryId", "SourceAssetId", "SourceContent" },
		},
	}, true)

	-- Minimal valid CSGPHS v8 collision blob; preserves the CollisionFidelity label but not the real geometry.
	local PHYSICAL_CONFIG_BASE =
		"\67\83\71\80\72\83\8\0\0\0\2\0\40\181\47\253\32\180\149\1\0\120\0\120\32\193\32\65\65\2\12\1\3\2\1\12\193\16\160\112\242\1\176\106\234\58\123\18\99\238\29\229\253\198\101\127\68\150\204\66\96\179\97\185\59\111\222\22\115\2\106"
	local CF = Enum.CollisionFidelity

	local PHYSICAL_CONFIG_BY_CF = {
		[CF.Box] = "\67\83\71\80\72\83\0\0\0\0\66\76\79\67\75", -- "CSGPHS\0\0\0\0BLOCK"
	}

	do
		local base = PHYSICAL_CONFIG_BASE
		local prefix = string.sub(base, 1, 10)
		local suffix = string.sub(base, 12)

		local byteMap = {
			[CF.Hull] = 1,
			[CF.Default] = 2,
			[CF.PreciseConvexDecomposition] = 3,
			[CF.Tunable] = 7,
		}

		for cf, byte in byteMap do
			PHYSICAL_CONFIG_BY_CF[cf] = prefix .. string.char(byte) .. suffix
		end
	end
	local function AttributesSerialize(attrs, header_bytes)
		-- * There are certain restrictions for names of attributes
		-- https://create.roblox.com/docs/reference/engine/classes/Instance#SetAttribute
		-- But it seems like even if those are present, Studio still opens the file just fine
		-- So there is no need to check for them currently

		local count = 0
		local buffer_size = 4
		local sorted = {}
		local formatted = table.clone(attrs)

		if header_bytes then
			buffer_size += #header_bytes
		end

		for attr, val in attrs do
			local t = resolveTypeName(val)

			local encoder = Attribute_Encoders[t]
			if not encoder then
				continue
			end

			local data, attr_size = encoder(val)
			if not data then
				continue
			end

			count += 1
			sorted[count] = attr

			formatted[attr] = data

			buffer_size += 5 + #attr + attr_size
		end

		table.sort(sorted)

		local b = buffer.create(buffer_size)

		local offset = 0

		if header_bytes then
			for _, header_byte in header_bytes do
				buffer.writeu8(b, offset, header_byte)
				offset += 1
			end
		end

		buffer.writeu32(b, offset, count)
		offset += 4

		local stringEncoder = Attribute_Encoders["string"]
		for _, attr in sorted do
			local nameBuf, nameSize = stringEncoder(attr)

			buffer.copy(b, offset, nameBuf)
			offset += nameSize

			buffer.writeu8(b, offset, Attribute_Type_Ids[resolveTypeName(attrs[attr])])
			offset += 1

			local bb = formatted[attr]

			buffer.copy(b, offset, bb)
			offset += buffer.len(bb)
		end

		return buffer.tostring(b)
	end

	buildAttributeBlob = AttributesSerialize

	local function AttenuationSerialize(attenuations)
		if not next(attenuations) then
			return "\0" -- ? [CONSTANT] Version byte (likely)
		end

		local count = 0

		local sorted = {}

		for key in attenuations do
			count += 1
			sorted[count] = key
		end

		table.sort(sorted)

		local b = buffer.create(1 + count * 8)

		local offset = 1
		for _, key in sorted do
			buffer.writef32(b, offset, key)
			offset += 4
			buffer.writef32(b, offset, attenuations[key])
			offset += 4
		end

		return buffer.tostring(b)
	end

	local function TransformsSerialize(transforms)
		local n = #transforms

		if n == 0 then
			return "\1\0\0\0\0\0\0\0"
		end

		local b = buffer.create(8 + n * 48)

		buffer.writeu32(b, 0, 1) -- ? [CONSTANT] Version byte (likely)
		buffer.writeu32(b, 4, n)

		local _packF32 = Attribute_Encoders._packF32

		local offset = 8
		for _, transform in transforms do
			local X, Y, Z, R00, R01, R02, R10, R11, R12, R20, R21, R22 = transform:GetComponents()

			local xBasis = _packF32(R00, R01, R02)
			buffer.copy(b, offset, xBasis)
			offset += 12

			local yBasis = _packF32(R10, R11, R12)
			buffer.copy(b, offset, yBasis)
			offset += 12

			local zBasis = _packF32(R20, R21, R22)
			buffer.copy(b, offset, zBasis)
			offset += 12

			local position = _packF32(X, Y, Z)
			buffer.copy(b, offset, position)
			offset += 12
		end

		return buffer.tostring(b)
	end

	local function ServiceVisibilitySerialize(wantVisible)
		local ExplorerServiceVisibilityService = game:GetService("ExplorerServiceVisibilityService")
		local stringEncoder = Attribute_Encoders["string"]
		local typeId = Attribute_Type_Ids["string"]

		local count = 0
		local buffer_size = 4
		local names = {}
		local formatted = {}

		for _, service in game:GetChildren() do
			if ExplorerServiceVisibilityService:GetServiceVisibility(service) == wantVisible then
				local name = service.ClassName
				local buf, size = stringEncoder(name)

				count += 1
				names[count] = name
				formatted[name] = buf

				buffer_size += 1 + size
			end
		end

		if count == 0 then
			return "\0\0\0\0"
		end

		table.sort(names)

		local b = buffer.create(buffer_size)
		buffer.writeu32(b, 0, count)

		local offset = 4
		for _, name in names do
			buffer.writeu8(b, offset, typeId)
			offset += 1

			local bb = formatted[name]
			buffer.copy(b, offset, bb)
			offset += buffer.len(bb)
		end

		return buffer.tostring(b)
	end

	local function encodeTimeTicks(time)
		local scaled = time * 2400
		if not (scaled >= -2147483648 and scaled < 2147483648) then
			return -2147483648
		end
		return math.round(scaled)
	end

	local function writeTimesSection(b, offset, keys)
		buffer.writeu32(b, offset, 1)
		offset += 4
		buffer.writeu32(b, offset, #keys)
		offset += 4
		for _, key in keys do
			buffer.writei32(b, offset, encodeTimeTicks(key.Time))
			offset += 4
		end
		return offset
	end

	local function deriveTangentValueCurve(keys, i)
		local key = keys[i]
		local isFirst = (i == 1)
		local isLast = (i == #keys)
		if isLast then
			return 0, 0
		end
		if key.Interpolation == Enum.KeyInterpolationMode.Constant then
			return 0, 0
		end
		if key.Interpolation == Enum.KeyInterpolationMode.Linear then
			local nextKey = keys[i + 1]
			local t = 1 / (nextKey.Time - key.Time)
			return t, t
		end
		if isFirst then
			return 0, 0
		end
		local prevKey = keys[i - 1]
		local deltaPrev = key.Time - prevKey.Time
		if prevKey.Interpolation == Enum.KeyInterpolationMode.Constant then
			return 0, 0
		elseif prevKey.Interpolation == Enum.KeyInterpolationMode.Linear then
			local t = 1 / deltaPrev
			return t, t
		else
			local nextKey = keys[i + 1]
			local deltaNext = nextKey.Time - key.Time
			local t = (1 / deltaPrev + 1 / deltaNext) / 2
			return t, t
		end
	end

	local function deriveTangentFloatCurve(keys, i)
		local key = keys[i]
		local isFirst = (i == 1)
		local isLast = (i == #keys)
		if isLast then
			return 0, 0
		end
		if key.Interpolation == Enum.KeyInterpolationMode.Constant then
			return 0, 0
		end
		if key.Interpolation == Enum.KeyInterpolationMode.Linear then
			local nextKey = keys[i + 1]
			local slope = (nextKey.Value - key.Value) / (nextKey.Time - key.Time)
			return slope, slope
		end
		if isFirst then
			return 0, 0
		end
		local prevKey = keys[i - 1]
		if prevKey.Interpolation == Enum.KeyInterpolationMode.Constant then
			return 0, 0
		elseif prevKey.Interpolation == Enum.KeyInterpolationMode.Linear then
			local slope = (key.Value - prevKey.Value) / (key.Time - prevKey.Time)
			return slope, slope
		else
			return 0, 0
		end
	end

	local function serializeFloatKeys(keys)
		if #keys == 0 then
			return "\2\0\0\0\0\0\0\0\1\0\0\0\0\0\0\0"
		end

		local valuesPayloadSize = #keys * 14
		local b = buffer.create(8 + valuesPayloadSize + 8 + (#keys * 4))

		buffer.writeu32(b, 0, 2)
		buffer.writeu32(b, 4, #keys)

		local offset = 8
		for i, key in keys do
			local lt, rt = key.LeftTangent, key.RightTangent
			local mode = countBits(lt, rt)

			if mode == 0 then
				lt, rt = deriveTangentFloatCurve(keys, i)
			elseif mode == 1 then
				rt = lt
			elseif mode == 2 then
				lt = rt
			end

			buffer.writeu8(b, offset, key.Interpolation.Value) -- ! assumes this is tied to Enum order
			offset += 1
			buffer.writeu8(b, offset, mode)
			offset += 1
			buffer.writef32(b, offset, key.Value)
			offset += 4
			buffer.writef32(b, offset, lt)
			offset += 4
			buffer.writef32(b, offset, rt)
			offset += 4
		end

		offset = writeTimesSection(b, offset, keys)

		return buffer.tostring(b)
	end

	local function encodeGuid(uid)
		local cleanGuid = string.gsub(uid, "[{}-]", "")
		local bytes = buffer.create(16)

		for i = 0, 15 do
			local hexByte = string.sub(cleanGuid, (i * 2) + 1, (i * 2) + 2)
			local val = tonumber(hexByte, 16) or 0
			buffer.writeu8(bytes, i, val)
		end

		return buffer.tostring(bytes)
	end

	--[[
		For more info:
		- https://github.com/luau/UniversalSynSaveInstance/blob/main/Tools/NotScriptable-Related/Potentially%20Missing%20Properties%20Dumper/Potentially%20Missing%20Properties%20Dumper.luau
		- https://github.com/luau/UniversalSynSaveInstance/blob/main/Tools/NotScriptable-Related/NotScriptable%20Dumper/NotScriptable%20Dumper.py
		]]
	local NotScriptableFixes = {
		Instance = {
			AttributesSerialize = function(instance)
				local attrs = instance:GetAttributes()

				if not next(attrs) then
					return ""
				end

				return AttributesSerialize(attrs)
			end,
			DefinesCapabilities = "Sandboxed",
			Tags = function(instance)
				local tags = service.CollectionService:GetTags(instance) -- ? Seems faster than instance:GetTags

				if #tags == 0 then
					return ""
				end

				return table.concat(tags, "\0")
			end,
			-- SerializedOverrides = function(instance) -- Unused in live games?
			-- 	local datamodeldiff = game:GetService("PackageService"):GetOverrides(instance) -- Doesn't exist in live games
			-- 	local identities = datamodeldiff:GetIdentities()

			-- 	local resolved = {}
			-- 	for _, identity in identities do
			-- 		local uidBytes = encodeGuid(identity:ResolveInstance(instance).UniqueId) -- tostring could be used on identity instead but is slower
			-- 		local changeType = datamodeldiff:GetChangeType(identity)
			-- 		local props = datamodeldiff:GetPropertyNames(identity)
			-- 		table.sort(props)
			-- 		table.insert(resolved, {
			-- 			uidBytes = uidBytes,
			-- 			changeType = changeType,
			-- 			props = props,
			-- 		})
			-- 	end

			-- 	table.sort(resolved, function(a, b)
			-- 		return a.uidBytes < b.uidBytes
			-- 	end)

			-- 	local recordBlobs = {}
			-- 	local totalSize = 10

			-- 	for _, entry in resolved do
			-- 		local props = entry.props
			-- 		local bodySize = 20
			-- 		for _, p in props do
			-- 			bodySize += 1 + #p
			-- 		end

			-- 		local record = buffer.create(1 + bodySize)
			-- 		buffer.writeu8(record, 0, bodySize)
			-- 		buffer.writeu8(record, 1, 1)
			-- 		buffer.writestring(record, 2, entry.uidBytes)
			-- 		buffer.writeu8(record, 18, entry.changeType.Value)
			-- 		buffer.writeu8(record, 19, 0)
			-- 		buffer.writeu8(record, 20, #props)

			-- 		local offset = 21
			-- 		for _, p in props do
			-- 			buffer.writeu8(record, offset, #p)
			-- 			buffer.writestring(record, offset + 1, p)
			-- 			offset += 1 + #p
			-- 		end

			-- 		table.insert(recordBlobs, record)
			-- 		totalSize += buffer.len(record)
			-- 	end

			-- 	local out = buffer.create(totalSize)
			-- 	buffer.writestring(out, 0, "RDFF")
			-- 	buffer.writeu32(out, 4, 1)
			-- 	buffer.writeu8(out, 8, 0)
			-- 	buffer.writeu8(out, 9, #resolved)

			-- 	local pos = 10
			-- 	for _, record in recordBlobs do
			-- 		buffer.copy(out, pos, record)
			-- 		pos += buffer.len(record)
			-- 	end

			-- 	return buffer.tostring(out)
			-- end,
		},
		Path2D = {
			PropertiesSerialize = function(instance)
				local control_points = instance:GetControlPoints()
				local n = #control_points

				if n == 0 then
					return "\0\0\0\0"
				end

				local b = buffer.create(4 + n * 49)
				buffer.writeu32(b, 0, n)

				local typeId = Attribute_Type_Ids["Path2DControlPoint"]
				local encoder = Attribute_Encoders["Path2DControlPoint"]

				local offset = 4
				for i, point in control_points do
					local buf, bufSize = encoder(point)

					buffer.writeu8(b, offset, typeId)
					offset += 1

					buffer.copy(b, offset, buf)
					offset += bufSize
				end

				return buffer.tostring(b)
			end,
		},
		-- Path3D = {
		-- 	PropertiesSerialize = function(instance) -- ? Not sure & doesn't exist (yet?)
		-- 		local control_points = instance:GetControlPoints()
		-- 		local n = #control_points

		-- 		if n == 0 then
		-- 			return "\0\0\0\0"
		-- 		end

		-- 		local b = buffer.create(4 + n * 49)
		-- 		buffer.writeu32(b, 0, n)

		-- 		local typeId = Attribute_Type_Ids["Path3DControlPoint"]
		-- 		local encoder = Binary_Encoders["Path3DControlPoint"]

		-- 		local offset = 4
		-- 		for i, point in control_points do
		-- 			local buf,bufSize = encoder(point)

		-- 			buffer.writeu8(b, offset, typeId)
		-- 			offset += 1

		-- 			buffer.copy(b, offset, buf)
		-- 			offset += bufSize
		-- 		end

		-- 		return buffer.tostring(b)
		-- 	end,
		-- },
		PlayerEmulatorService = {
			SerializedEmulatedPolicyInfo = function(instance)
				local EmulatedPolicyInfo = instance:GetEmulatedPolicyInfo()

				if not next(EmulatedPolicyInfo) then
					return ""
				end

				return AttributesSerialize(EmulatedPolicyInfo)
			end,
		},
		StyleRule = {
			PropertiesSerialize = function(instance)
				local props = instance:GetProperties()

				if not next(props) then
					return "\0\0\0\0"
				end

				return AttributesSerialize(props)
			end,
			PropertyTransitionsSerialize = function(instance)
				local transitions = instance:GetPropertyTransitions()

				if not next(transitions) then
					return "\2\0\0\0\0\0"
				end

				return AttributesSerialize(transitions, { 0x02, 0x00 })
			end,
		},
		StyleQuery = {
			ConditionsSerialize = function(instance)
				local props = instance:GetConditions()

				if not next(props) then
					return "\0\0\0\0"
				end

				return AttributesSerialize(props)
			end,
		},
		FloatCurve = {
			ValuesAndTimes = function(instance)
				return serializeFloatKeys(instance:GetKeys())
			end,
		},
		HapticEffect = {
			-- Same format as FloatCurve.ValuesAndTimes
			WaveformData = function(instance)
				return serializeFloatKeys(instance:GetWaveformKeys())
			end,
		},
		RotationCurve = {
			ValuesAndTimes = function(instance)
				local keys = instance:GetKeys()

				if #keys == 0 then
					return "\1\0\0\0\0\0\0\0\1\0\0\0\0\0\0\0"
				end

				local perKeySize = 25
				local b = buffer.create(8 + (#keys * perKeySize) + 8 + (#keys * 4))

				buffer.writeu32(b, 0, 1) -- ? [CONSTANT] Version byte (likely)
				buffer.writeu32(b, 4, #keys)

				local offset = 8
				for _, key in keys do
					local lt = key.LeftTangent or 0
					local rt = key.RightTangent or 0
					local qx, qy, qz, qw = cframeToQuaternion(key.Value)

					buffer.writeu8(b, offset, 12 + key.Interpolation.Value) -- ! assumes this is tied to Enum order
					offset += 1
					buffer.writef32(b, offset, qx)
					offset += 4
					buffer.writef32(b, offset, qy)
					offset += 4
					buffer.writef32(b, offset, qz)
					offset += 4
					buffer.writef32(b, offset, qw)
					offset += 4
					buffer.writef32(b, offset, lt)
					offset += 4
					buffer.writef32(b, offset, rt)
					offset += 4
				end

				offset = writeTimesSection(b, offset, keys)

				return buffer.tostring(b)
			end,
		},
		ValueCurve = {
			ValuesAndTimes = function(instance)
				local keys = instance:GetKeys()

				if #keys == 0 then
					return "\2\0\0\0\0\0\0\0\1\0\0\0\0\0\0\0"
				end

				local valueTypeName = instance.ValueType -- ! assumes Attr_Type_Ids won't have "Enum" key

				local typeId = Attribute_Type_Ids[valueTypeName]

				if not typeId then
					valueTypeName = resolveTypeName(keys[1].Value) -- Region3int16, EnumItem

					typeId = Attribute_Type_Ids[valueTypeName]
				end

				local encoder = Attribute_Encoders[valueTypeName]

				if not encoder then
					return "\2\0\0\0\0\0\0\0\1\0\0\0\0\0\0\0"
				end

				local n = #keys
				local bufs = table.create(n)
				local sizes = table.create(n)
				local valuesPayloadSize = 0

				for i, key in keys do
					local dataBuf, dataSize = encoder(key.Value)
					bufs[i] = dataBuf
					sizes[i] = dataSize
					valuesPayloadSize += 15 + dataSize
				end

				local b = buffer.create(8 + valuesPayloadSize + 8 + 4 * n)
				buffer.writeu32(b, 0, 2)
				buffer.writeu32(b, 4, n)

				local offset = 8
				for i, key in keys do
					local lt, rt = key.LeftTangent, key.RightTangent
					local dataSize = sizes[i]

					buffer.writeu8(b, offset, key.Interpolation.Value) -- ! assuming this is tied to Enum order
					offset += 1
					buffer.writeu8(b, offset, countBits(lt, rt))
					offset += 1
					buffer.writeu32(b, offset, dataSize + 1)
					offset += 4
					buffer.writeu8(b, offset, typeId)
					offset += 1
					buffer.copy(b, offset, bufs[i])
					offset += dataSize

					if lt == nil and rt == nil then
						lt, rt = deriveTangentValueCurve(keys, i)
					elseif lt == nil then
						lt = rt
					elseif rt == nil then
						rt = lt
					end

					buffer.writef32(b, offset, lt)
					offset += 4
					buffer.writef32(b, offset, rt)
					offset += 4
				end

				offset = writeTimesSection(b, offset, keys)

				return buffer.tostring(b)
			end,
		},
		MarkerCurve = {
			ValuesAndTimes = function(instance)
				local markers = instance:GetMarkers()
				local n = #markers

				if n == 0 then
					return "\2\0\0\0\0\0\0\0\1\0\0\0\0\0\0\0"
				end

				local strings_size = 0
				for _, marker in markers do
					strings_size += #marker.Value + 1
				end

				local b = buffer.create(8 + strings_size + 8 + (n * 4))

				buffer.writeu32(b, 0, 2) -- ? [CONSTANT] Version byte (likely)
				buffer.writeu32(b, 4, n)

				local offset = 8
				for _, marker in markers do
					local value = marker.Value
					buffer.writestring(b, offset, value)
					offset += #value + 1
					--buffer.writeu8(b, offset, 0) -- null terminator
					--offset += 1
				end

				offset = writeTimesSection(b, offset, markers)

				return buffer.tostring(b)
			end,
		},
		AnimationNodeDefinition = {
			InputPinData = function(instance)
				local input_pins = instance:GetOrderedInputPinNames()

				local n = #input_pins

				if n == 0 then
					return "\1\0\0\0\0\0\0\0"
				end

				local buffer_size = 8

				for _, pin in input_pins do
					buffer_size += 4 + #pin
				end

				local b = buffer.create(buffer_size)

				buffer.writeu32(b, 0, 1) -- ? [CONSTANT] Version byte (likely)
				buffer.writeu32(b, 4, n)

				local encoder = Attribute_Encoders["string"]
				local offset = 8
				for _, pin in input_pins do
					local pinBuf, pinSize = encoder(pin)

					buffer.copy(b, offset, pinBuf)
					offset += pinSize
				end

				return buffer.tostring(b)
			end,
		},
		AnimationClip = {
			GuidBinaryString = function(instance) -- RobloxScriptSecurity
				return encodeGuid(instance.Guid)
			end,
		},
		AnimationRigData = {
			label = function(instance)
				local labels = instance:GetLabels() -- RobloxScriptSecurity
				local n = #labels

				if n == 0 then
					return "\1\0\0\0\0\0\0\0"
				end

				local b = buffer.create(8 + n * 4)

				buffer.writeu32(b, 0, 1) -- ? [CONSTANT] Version byte (likely)
				buffer.writeu32(b, 4, n)

				local offset = 8

				for _, label in labels do
					buffer.writeu32(b, offset, label)
					offset += 4
				end

				return buffer.tostring(b)
			end,
			name = function(instance)
				local names = instance:GetNames() -- RobloxScriptSecurity
				local n = #names

				if n == 0 then
					return "\1\0\0\0\0\0\0\0"
				end

				local buffer_size = 8

				for _, name in names do
					buffer_size += 4 + #name
				end

				local b = buffer.create(buffer_size)

				buffer.writeu32(b, 0, 1) -- ? [CONSTANT] Version byte (likely)
				buffer.writeu32(b, 4, n)

				local offset = 8

				for _, name in names do
					buffer.writeu32(b, offset, #name)
					offset += 4
				end
				for _, name in names do
					buffer.writestring(b, offset, name)
					offset += #name
				end

				return buffer.tostring(b)
			end,
			parent = function(instance)
				local parents = instance:GetParents() -- RobloxScriptSecurity
				local n = #parents

				if n == 0 then
					return "\1\0\0\0\0\0\0\0"
				end

				local b = buffer.create(8 + #parents * 2)

				buffer.writeu32(b, 0, 1) -- ? [CONSTANT] Version byte (likely)
				buffer.writeu32(b, 4, n)

				local offset = 8

				for _, parent in parents do
					buffer.writeu16(b, offset, parent)
					offset += 2
				end

				return buffer.tostring(b)
			end,
			postTransform = function(instance)
				return TransformsSerialize(instance:GetPostTransforms()) -- RobloxScriptSecurity
			end,
			preTransform = function(instance)
				return TransformsSerialize(instance:GetPreTransforms()) -- RobloxScriptSecurity
			end,
			transform = function(instance)
				return TransformsSerialize(instance:GetTransforms()) -- RobloxScriptSecurity
			end,
		},
		AudioDeviceInput = {
			AccessList = function(instance) -- CanSave & CanLoad false
				local userid_accesslist = instance:GetUserIdAccessList()

				local n = #userid_accesslist

				if n == 0 then
					return ""
				end

				local b = buffer.create(n * 8)

				local _writeI64LE = Attribute_Encoders._writeI64LE

				local offset = 0
				for _, user_id in userid_accesslist do
					_writeI64LE(b, offset, user_id)
					offset += 8
				end

				return buffer.tostring(b)
			end,
		},
		AudioEmitter = {
			AngleAttenuation = function(instance)
				return AttenuationSerialize(instance:GetAngleAttenuation())
			end,
			DistanceAttenuation = function(instance)
				return AttenuationSerialize(instance:GetDistanceAttenuation())
			end,
		},
		AudioListener = {
			AngleAttenuation = function(instance)
				return AttenuationSerialize(instance:GetAngleAttenuation())
			end,
			DistanceAttenuation = function(instance)
				return AttenuationSerialize(instance:GetDistanceAttenuation())
			end,
		},
		-- AuroraScript = { -- Class not released yet
		-- 	AuroraScriptBindingsSerialize = function(instance)
		-- 		local bindings = service.AuroraScriptService:getInstancesForBehavior(instance)
		-- 		if #bindings == 0 then
		-- 			return ""
		-- 		end
		-- 		local refs = table.create(#bindings)
		-- 		for i, binding in bindings do
		-- 			refs[i] = GetRef(binding)
		-- 		end
		-- 		return table.concat(refs, "\0")
		-- 	end,
		-- },
		DebuggerBreakpoint = { line = "Line" }, -- ? This shouldn't appear in live games (try to prove this wrong)
		BallSocketConstraint = { MaxFrictionTorqueXml = "MaxFrictionTorque" },
		BasePart = {
			Color3uint8 = "Color",
			MaterialVariantSerialized = "MaterialVariant",
			size = "Size",
		},
		DoubleConstrainedValue = { value = "Value" },
		IntConstrainedValue = { value = "Value" },

		CustomEvent = {
			PersistedCurrentValue = function(instance)
				local receiver = instance:GetAttachedReceivers()[1]
				if receiver then
					return receiver:GetCurrentValue()
				end

				local tempReceiver = Instance.new("CustomEventReceiver")
				local clone = Instance.fromExisting(instance)

				tempReceiver.Source = clone
				local value = tempReceiver:GetCurrentValue()

				tempReceiver:Destroy()
				clone:Destroy()

				return value
			end,
		},
		GuiObject = { Sink = "InputSink" },

		-- Lighting = {
		-- 	ExtendLightRangeTo120 = function() -- Seems default true now
		-- 		local light = Instance.new("PointLight")
		-- 		light.Range = 200
		-- 		return light.Range == 120 -- Ideally cache
		-- 	end,
		-- },

		Terrain = {
			AcquisitionMethod = "LastUsedModificationMethod", -- ? Not sure, RobloxScriptSecurity
			Materials = function(instance)
				local slots = {}
				-- custom slots start at 2 (0/1 are Air and Water); the engine errors past its last slot
				-- ("slotIndex is out of range"), so stop there instead of hardcoding the limit. The cap
				-- is the u32 slotIndex field of the blob.
				for slotIndex = 2, 0xFFFFFFFF do
					local ok, baseMaterial, materialVariant, color =
						pcall(instance.GetMaterialSlot, instance, slotIndex)

					if not ok then
						break
					end

					if baseMaterial then
						table.insert(slots, {
							slotIndex = slotIndex,
							baseMaterial = baseMaterial.Value,
							materialVariant = materialVariant,
							color = color,
						})
					elseif instance:IsMaterialSlotInvalid(slotIndex) then
						-- Reset slots are saved as a magenta Sand placeholder
						table.insert(slots, {
							slotIndex = slotIndex,
							baseMaterial = Enum.Material.Sand.Value,
							materialVariant = "__RBX_InvalidMaterialVariant__",
							color = Color3.fromRGB(255, 0, 254),
						})
					end
				end

				local size = 8 -- header

				for _, slot in slots do
					size += 15 + #slot.materialVariant
				end

				local b = buffer.create(size)
				local offset = 0

				-- header
				buffer.writeu32(b, offset, 1) -- version
				offset += 4

				buffer.writeu32(b, offset, #slots)
				offset += 4

				for _, slot in slots do
					buffer.writeu32(b, offset, slot.slotIndex)
					offset += 4

					buffer.writeu8(b, offset, (slot.color.R * 255))
					offset += 1
					buffer.writeu8(b, offset, (slot.color.G * 255))
					offset += 1
					buffer.writeu8(b, offset, (slot.color.B * 255))
					offset += 1

					buffer.writeu32(b, offset, slot.baseMaterial)
					offset += 4

					buffer.writeu32(b, offset, #slot.materialVariant)
					offset += 4

					buffer.writestring(b, offset, slot.materialVariant)
					offset += #slot.materialVariant
				end

				return buffer.tostring(b)
			end,
			MaterialColors = function(instance)
				-- TODO Use code below once GetFirstCustomMaterialSlotIndex & GetMaterialSlot are enabled
				--[[
				local colors = {}
				for slotIndex = 0, instance:GetFirstCustomMaterialSlotIndex() - 1 do -- ! GetFirstCustomMaterialSlotIndex was removed
					local o, baseMaterial, materialVariant, color = pcall(instance.GetMaterialSlot, instance, slotIndex)

					if o then
						if color then
							table.insert(colors, color)
						end
					else
						break
					end
				end
				local b = buffer.create(#colors * 3)
				local offset = 0
				for _, color in colors do
					buffer.writeu8(b, offset, (color.R * 255))
					offset += 1
					buffer.writeu8(b, offset, (color.G * 255))
					offset += 1
					buffer.writeu8(b, offset, (color.B * 255))
					offset += 1
				end
				]]

				local TERRAIN_MATERIAL_COLORS =
					{ --https://github.com/rojo-rbx/rbx-dom/blob/master/rbx_dom_lua/src/customProperties.lua#L5
						Enum.Material.Grass,
						Enum.Material.Slate,
						Enum.Material.Concrete,
						Enum.Material.Brick,
						Enum.Material.Sand,
						Enum.Material.WoodPlanks,
						Enum.Material.Rock,
						Enum.Material.Glacier,
						Enum.Material.Snow,
						Enum.Material.Sandstone,
						Enum.Material.Mud,
						Enum.Material.Basalt,
						Enum.Material.Ground,
						Enum.Material.CrackedLava,
						Enum.Material.Asphalt,
						Enum.Material.Cobblestone,
						Enum.Material.Ice,
						Enum.Material.LeafyGrass,
						Enum.Material.Salt,
						Enum.Material.Limestone,
						Enum.Material.Pavement,
					}

				local b = buffer.create(69)
				local offset = 6 -- 6 reserved bytes

				for _, material in TERRAIN_MATERIAL_COLORS do
					local color = instance:GetMaterialColor(material)
					buffer.writeu8(b, offset, (color.R * 255))
					offset += 1
					buffer.writeu8(b, offset, (color.G * 255))
					offset += 1
					buffer.writeu8(b, offset, (color.B * 255))
					offset += 1
				end

				return buffer.tostring(b)
			end,
		},
		BaseWrap = {
			TemporaryCageMeshContent = function(instance)
				return Content.fromUri(gethiddenproperty_fallback(instance, "TemporaryCageMeshId"))
			end,
		},
		MaterialVariant = {
			TexturePackContent = function(instance)
				return Content.fromUri(gethiddenproperty_fallback(instance, "TexturePack"))
			end,
		},
		TerrainDetail = {
			TexturePackContent = function(instance)
				return Content.fromUri(gethiddenproperty_fallback(instance, "TexturePack"))
			end,
		},
		WrapLayer = {
			TemporaryReferenceMeshContent = function(instance)
				return Content.fromUri(gethiddenproperty_fallback(instance, "TemporaryReferenceId"))
			end,
		},
		TriangleMeshPart = {
			FluidFidelityInternal = "FluidFidelity",
			PhysicalConfigData = function(instance)
				local blob = PHYSICAL_CONFIG_BY_CF[instance.CollisionFidelity]
				if blob == nil then
					blob = PHYSICAL_CONFIG_BY_CF[CF.Default]
				end
				return blob
			end,
			-- v26.6.0 USSI rework: сложные меши (SolidMeshHolder) из gethiddenproperty.
			SolidMeshHolder = function(instance)
				if type(gethiddenproperty) ~= "function" then
					return ""
				end
				local ok, value = pcall(gethiddenproperty, instance, "SolidMeshHolder")
				if ok and type(value) == "string" then
					return value
				end
				return ""
			end,
		},
		MeshPart = {
			InitialSize = "MeshSize",
			MeshID = "MeshId",
			TextureID = "TextureID",
			DoubleSided = "DoubleSided",
			RenderFidelity = "RenderFidelity",
			-- VertexCount = function(instance) -- RobloxSecurity, Slow
			-- 	if RiskyServicesDisabled.UGC then
			-- 		return __BREAK
			-- 	end
			-- 	local meshId = instance.MeshId
			-- 	if meshId == "" then
			-- 		return __BREAK
			-- 	end
			-- 	return #service.UGCValidationService:GetMeshVerts(meshId)
			-- end,
		},
		PartOperation = {
			Content = function(instance)
				return Content.fromUri(gethiddenproperty_fallback(instance, "AssetId"))
			end,
			InitialSize = "MeshSize",
			SolidMeshHolder = function(instance)
				if type(gethiddenproperty) ~= "function" then
					return ""
				end
				local ok, value = pcall(gethiddenproperty, instance, "SolidMeshHolder")
				if ok and type(value) == "string" then
					return value
				end
				return ""
			end,
		},
		SpecialMesh = {
			MeshID = "MeshId",
			TextureID = "TextureId",
		},
		Part = { shape = "Shape" },
		TrussPart = { style = "Style" },
		FormFactorPart = {
			formFactorRaw = "FormFactor",
		},
		Fire = { heat_xml = "Heat", size_xml = "Size" },
		Clothing = {
			Outfit1Content = function(instance)
				return Content.fromUri(gethiddenproperty_fallback(instance, "Outfit1"))
			end,
			Outfit2Content = function(instance)
				return Content.fromUri(gethiddenproperty_fallback(instance, "Outfit2"))
			end,
		},
		Humanoid = {
			Health_XML = "Health",
			InternalBodyScale = function(instance) -- RobloxScriptSecurity
				-- X - BodyWidthScale
				-- Y - BodyHeightScale
				-- Z - BodyDepthScale
				local a = instance.RootPart

				if not a then
					return __BREAK
				end

				return instance:GetAccessoryHandleScale(a, Enum.BodyPartR15.RootPart)
			end,
			InternalHeadScale = function(instance) -- RobloxScriptSecurity
				-- HeadScale
				local a = instance.Parent and instance.Parent:FindFirstChild("Head")

				if not a then
					return __BREAK
				end

				return instance:GetAccessoryHandleScale(a, Enum.BodyPartR15.Head).X -- X, Y, Z seem to be always equal
			end,
			NetworkHumanoidState = function(instance) -- CanSave & CanLoad false
				return instance:GetState()
			end,
		},
		HumanoidDescription = {
			AccessoryBlob = function(instance)
				local blob = {}

				for _, acc in instance:GetAccessories(false) do
					table.insert(blob, {
						AssetId = acc.AssetId,
						Order = acc.Order,
						AccessoryType = acc.AccessoryType.Name,
						Puffiness = acc.Puffiness,
					})
				end

				return service.HttpService:JSONEncode(blob)
			end,
			EmotesDataInternal = function(instance)
				local emotes_data = ""
				for name, ids in instance:GetEmotes() do
					emotes_data ..= name .. "^" .. table.concat(ids, "^") .. "^\\"
				end
				return emotes_data
			end,
			EquippedEmotesDataInternal = function(instance)
				local equipped_emotes = instance:GetEquippedEmotes()
				if #equipped_emotes == 0 then
					return ""
				end

				local equipped_emotes_data = ""
				for _, emote in equipped_emotes do
					equipped_emotes_data = equipped_emotes_data .. emote.Slot .. "^" .. emote.Name .. "\\"
				end
				return equipped_emotes_data
			end,
		},
		LocalizationTable = {
			Contents = function(instance)
				return instance:GetContents() --service.HttpService:JSONEncode(instance:GetEntries())
			end,
		},
		MaterialService = { Use2022MaterialsXml = "Use2022Materials" }, -- RobloxScriptSecurity
		VideoPlayer = {
			PlayingReplicating = "IsPlaying", -- CanSave & CanLoad false
		},

		Model = {
			ModelMeshCFrame = function(instance)
				return instance:GetModelCFrame() -- GetBoundingBox
			end,
			ModelMeshSize = function(instance)
				return instance:GetExtentsSize() -- GetBoundingBox, GetModelSize
			end,
			Scale = function(instance) -- CanSave & CanLoad false
				return instance:GetScale()
			end,
			ScaleFactor = function(instance)
				return instance:GetScale()
			end,
			WorldPivotData = "WorldPivot", -- TODO This doesn't accurately represent whether optional type property is present or not (it's never nil), gethiddenproperty or gethiddenproperty_fallback is preferred
		},
		PackageLink = {
			PackageContentSerialize = "PackageContent",
			PackageIdSerialize = "PackageId",
			VersionIdSerialize = "VersionNumber",
		},
		Players = { MaxPlayersInternal = "MaxPlayers", PreferredPlayersInternal = "PreferredPlayers" }, -- ? Only needed for execs that lack LocalUserSecurity (Level 2, 5, 9), even so, it's a pretty useless information as it can be viewed elsewhere

		StarterPlayer = {
			AvatarJointUpgrade_SerializedRollout = "AvatarJointUpgrade", -- RobloxScriptSecurity
			-- LoadCharacterLayeredClothing = "LoadCharacterLayeredClothing ",-- * Both NotScriptable
		},
		Smoke = { size_xml = "Size", opacity_xml = "Opacity", riseVelocity_xml = "RiseVelocity" },
		Sound = {
			xmlRead_MinDistance_3 = "RollOffMinDistance", -- * Also MinDistance
			xmlRead_MaxDistance_3 = "RollOffMaxDistance", -- * Also MaxDistance
		},
		ViewportFrame = {
			CameraCFrame = function(instance)
				local CurrentCamera = instance.CurrentCamera

				return CurrentCamera and CurrentCamera.CFrame or CFrame.identity
			end,
			CameraFieldOfView = function(instance)
				local CurrentCamera = instance.CurrentCamera

				return math.rad(CurrentCamera and CurrentCamera.FieldOfView or 70)
			end,
		},
		WeldConstraint = {
			CFrame0 = function(instance)
				local Part0, Part1 = instance.Part0, instance.Part1

				return Part0 and Part1 and Part0.CFrame:ToObjectSpace(Part1.CFrame) or CFrame.identity
			end,
			CFrame1 = function(instance)
				local Part0, Part1 = instance.Part0, instance.Part1

				return Part0 and Part1 and Part1.CFrame:ToObjectSpace(Part0.CFrame) or CFrame.identity
			end,
			Part0Internal = "Part0",
			Part1Internal = "Part1",
			State = function(instance)
				return countBits(instance.Enabled, instance.Active)
			end,
		},
		Workspace = {
			-- SignalBehavior2 = "SignalBehavior", -- * Both NotScriptable
			CollisionGroups = function(instance) -- deprecated
				local collision_groups = game:GetService("PhysicsService"):GetRegisteredCollisionGroups()
				-- local collision_groups = instance:GetRegisteredCollisionGroups() -- ! Wait until MultiworldCollisionGroups2

				local n = #collision_groups
				if n == 0 then
					return ""
				end

				local t = table.create(n)
				for i, group in collision_groups do
					t[i] = group.name .. "^" .. i - 1 .. "^" .. group.mask
				end
				return table.concat(t, "\\")
			end,
		},
		WorldRoot = {
			CollisionGroupData = function(instance)
				local collision_groups = game:GetService("PhysicsService"):GetRegisteredCollisionGroups()
				-- local collision_groups = instance:GetRegisteredCollisionGroups() -- ! Wait until MultiworldCollisionGroups2
				local n = #collision_groups

				if n == 0 then
					return "\1\0"
				end

				local buffer_size = 2 -- version + count

				for _, group in collision_groups do
					buffer_size += 7 + #group.name -- id(1) + typeId(1) + mask(4) + namelen(1) + name
				end

				local b = buffer.create(buffer_size)

				buffer.writeu8(b, 0, 1) -- ? [CONSTANT] Version byte (likely)
				buffer.writeu8(b, 1, n)

				local typeId_int32 = Attribute_Type_Ids["int32"]
				local offset = 2

				for i, group in collision_groups do
					local name, id, mask = group.name, i - 1, group.mask
					local name_len = #name

					buffer.writeu8(b, offset, id) -- ID
					offset += 1

					buffer.writeu8(b, offset, typeId_int32) -- Type ID for int32 (0x04)
					offset += 1

					buffer.writei32(b, offset, mask) -- Mask value as signed 32-bit integer
					offset += 4

					buffer.writeu8(b, offset, name_len) -- Name length
					offset += 1
					buffer.writestring(b, offset, name) -- Name
					offset += name_len
				end

				return buffer.tostring(b)
			end,
		},

		ServiceVisibilityService = { -- Service doesn't exist outside of Studio
			HiddenServices = function()
				return ServiceVisibilitySerialize(false)
			end,
			VisibleServices = function()
				return ServiceVisibilitySerialize(true)
			end,
		},

		-- EditableImage = { -- Not sure how this would be encountered as it can't be parented
		-- 	ImageData = function(instance) -- Not sure if format is correct
		-- 		return buffer.tostring(instance:ReadPixelsBuffer(Vector2.new(), instance.Size)) -- Vector2.zero can be set to a local to avoid repeat creations
		-- 	end,
		-- },
	}
	for _, enum_item in Enum.Material:GetEnumItems() do
		NotScriptableFixes.MaterialService[enum_item.Name .. "Name"] = function(instance)
			return instance:GetBaseMaterialOverride(enum_item)
		end
	end

	FetchAPI = function()
		local FILE_NAME = USSI_FOLDER .. "API_DUMP.json"

		local API_Dump

		-- ! exact version match is preferred, mismatched dump versions might result in saveinstance trying to save properties that your client doesn't have yet
		local APIDUMP_FETCHERS = {
			[1] = function()
				local res = readfile(FILE_NAME)
				if res and res ~= "" then
					return service.HttpService:JSONDecode(res)[FULL_VERSION]
				end
			end,
			[2] = function() -- version-history.json -> exact_match -> zbeta -> LIVE -> sibling major matches
				local client_version_str = tostring(CLIENT_VERSION)
				local dump
				local matching_versions, matched, is_matched, exact_match = {}, {}
				local function process_line(line, noinsert)
					local file_version, patch_commit, version_hash =
						string.match(line, '"%d+%.(%d+)%.([^"]+)": "(version%-[^"]+)')
					if file_version == client_version_str then
						is_matched = true
						if version_hash and not matched[version_hash] then -- ! this might cause issues if different file_versions point to the same version_hash (never happened)
							matched[version_hash] = true
							if not noinsert then -- to avoid fetching duplicates
								table.insert(matching_versions, version_hash) -- ? Retain the order (by latest)
							end
							if string.sub(FULL_VERSION, -#patch_commit) == patch_commit then
								return version_hash -- exact match
							end
						end
					elseif is_matched then
						return false -- stop iteration
					end
				end

				-- ! Assumes Normal dumps never include Default; Full dumps always do.
				local function isFullDump(classes)
					for _, class in classes do
						for _, member in class.Members do
							if member.MemberType == "Property" then
								return member.Default ~= nil
							end
						end
					end
					return false -- no properties found at all; treat as inconclusive/not full
				end

				local function tryFetchDump(url)
					local ok, decoded = pcall(function()
						local raw = game:HttpGet(url, true)
						return service.HttpService:JSONDecode(raw)
					end)
					return ok and decoded.Classes or nil
				end

				local function fetchFullApiDump(hash)
					-- Primary: Roblox CDN (only WindowsStudio64 hashes seem supported here)
					-- Might need timeout logic..
					local decoded = tryFetchDump("https://setup.rbxcdn.com/" .. hash .. "-Full-API-Dump.json")
					if decoded and isFullDump(decoded) then
						return decoded
					end

					-- Fallback: our own archived full dumps, in case Roblox's endpoint
					-- silently returned a normal dump instead of a full one (or 404'd).
					decoded = tryFetchDump(
						"https://raw.githubusercontent.com/setup-rbxcdn/roblox-full-api-dumps/refs/heads/main/full-dumps/"
							.. hash
							.. "-Full-API-Dump.json"
					)
					if decoded and isFullDump(decoded) then -- isFullDump check is useless here but why not
						return decoded
					end

					return nil
				end

				do
					local o, r = pcall(
						game.HttpGet,
						game,
						"https://raw.githubusercontent.com/setup-rbxcdn/setup-rbxcdn.github.io/refs/heads/main/version-history/Windows/Studio64.json",
						true
					)
					if o then
						local version_history = string.split(r, "\n")
						version_history[#version_history] = nil -- the "}"
						-- 1. version-history pass (bottom-up)
						for i = #version_history, 2, -1 do -- 2 to avoid "{"
							local res = process_line(version_history[i])
							if res == false then
								break
							elseif res then
								exact_match = res
							end
						end
					end
				end
				do -- ? this might happen when user is on a new version but Roblox-Client-Tracker hasn't updated version-history.json yet
					local function fallback_channel(channel)
						local ok, res = pcall(function()
							return service.HttpService:JSONDecode(
								game:HttpGet(
									"https://clientsettingscdn.roblox.com/v2/client-version/WindowsStudio64"
										.. (channel and "/channel/" .. channel or ""),
									true
								)
							)
						end)
						if not ok then
							return
						end
						if res.version and res.clientVersionUpload then -- just in case
							local line = '"' .. res.version .. '": "' .. res.clientVersionUpload
							return process_line(line, true)
						end
					end
					if not exact_match then
						exact_match = fallback_channel("zbeta") or fallback_channel() -- LIVE
					end
				end
				if exact_match then
					dump = fetchFullApiDump(exact_match)
				end
				if not dump then
					for _, version_hash in matching_versions do -- TODO ideally match nearest by Commit segment of version(), new>old
						dump = fetchFullApiDump(version_hash)
						if dump then
							break
						end
					end
				end
				return dump
			end,
			[3] = function()
				-- ! Some execs (like Xeno) error on ReflectionService.GetClasses due to their ProxyService
				-- TODO At the time of writing this is missing a way to confirm NotCreatable & NotScriptable
				-- also is missing some classes like UserGameSettings, not that important though as none of them appear under DataModel
				if RiskyServicesDisabled.Reflection then
					return nil
				end

				local classes, classes_size = {}, 1

				local renames = {
					CoordinateFrame = "CFrame",
					Rect2D = "Rect",
					Vector3Int16 = "Vector3int16",
					Vector2Int16 = "Vector2int16",
					Region3Int16 = "Region3int16",
				}

				for _, api_class in service.ReflectionService:GetClasses(REFLECTION_FILTER) do
					local members, members_size = {}, 1
					local className = api_class.Name

					local class = {
						Name = className,
						Members = members,
						Superclass = api_class.Superclass or "<<<ROOT>>>",
					}
					local permits = api_class.Permits

					local tags = {}
					if api_class.Service then
						table.insert(tags, "Service")
					elseif permits and permits["GetService"] then
						table.insert(tags, "Service")
					elseif not permits or not permits["New"] then -- Some services can be Instance.new so it's better to include them
						table.insert(tags, "NotCreatable")
					end

					if #tags ~= 0 then
						class.Tags = tags
					end

					local o, r = pcall(
						service.ReflectionService.GetPropertiesOfClass,
						service.ReflectionService,
						className,
						REFLECTION_FILTER
					) -- ? Might produce errors (ex. RolloutValidation) therefore pcall
					if o then
						for _, property in r do
							local propertyName = property.Name

							local valueType = property.Type
							local valueType_Name = valueType.EngineType

							local category = valueType.Category

							local member_tags = {}

							if not next(property.Permits) then
								table.insert(member_tags, "NotScriptable")
							end

							if valueType_Name == "Enum" then
								category, valueType_Name = "Enum", valueType.EnumType
							elseif valueType_Name == "RefType" then
								category, valueType_Name = "Class", valueType.InstanceType
							else
								valueType_Name = renames[valueType_Name] or valueType_Name
							end

							-- property.Display.DeprecationMessage can be used to track Deprecated tag (not always though)

							local member = {
								Name = propertyName,
								MemberType = "Property",
								ValueType = { Name = valueType_Name, Category = category },
								Serialization = { CanLoad = property.Serialized, CanSave = property.Serialized },
								-- Default = Member.Default,
								-- Special = Special,
								-- Tags = MemberTags,
							}

							if #member_tags ~= 0 then
								member.Tags = member_tags
							end

							members[members_size] = member
							members_size += 1
						end
						-- else
						-- warn("Missing", className, r)
					end
					classes[classes_size] = class
					classes_size += 1
				end

				return classes
			end,
			[4] = function()
				-- Credits @MaximumADHD
				return service.HttpService:JSONDecode(
					game:HttpGet(
						"https://raw.githubusercontent.com/MaximumADHD/Roblox-Client-Tracker/roblox/Mini-API-Dump.json",
						true
					)
				).Classes
			end,
		}

		for i, fetcher in APIDUMP_FETCHERS do
			local o, r = pcall(fetcher)
			if o and r then
				API_Dump = r
				if i == 2 then -- relies on [2] being the same
					if writefile then
						local ok, err =
							pcall(writefile, FILE_NAME, service.HttpService:JSONEncode({ [FULL_VERSION] = API_Dump }))
						if not ok then
							warn("[DEBUG] DUMP writefile error", err)
						end
					end
				end
				break
			elseif r ~= false and 2 < i then
				warn("[DEBUG] Failed to get", FULL_VERSION, "version API Dump, trying fallbacks..")
				warn("[DEBUG] Method number:", i, "Reason:", r)
			end
		end

		local classList = {}
		local tmp_classDict, tmp_classParents = {}, {}

		local ClassesWhitelist, ClassesBlacklist = ClassPropertyExceptions.Whitelist, ClassPropertyExceptions.Blacklist

		local API_Dump_Decoded = API_Dump

		-- First pass (prep)
		for _, API_Class in API_Dump_Decoded do
			local ClassName = API_Class.Name
			local props = {}

			for _, Member in API_Class.Members do
				local MemberType = Member.MemberType
				if MemberType == "Property" or MemberType == "Function" then
					props[Member.Name] = {
						ValueType = MemberType == "Property" and Member.ValueType.Name,
						MemberType = MemberType,
						-- Serialization = Member.Serialization,
					}
				end
			end

			tmp_classDict[ClassName] = props
			tmp_classParents[ClassName] = API_Class.Superclass
		end

		-- Second pass (actual)
		for _, API_Class in API_Dump_Decoded do
			local ClassProperties, ClassProperties_size = {}, 1
			local Class = {
				Properties = ClassProperties,
				Superclass = API_Class.Superclass,
				-- Tags = {},
				NotCreatable = nil,
			}

			local ClassName = API_Class.Name
			local ClassTags = API_Class.Tags

			if ClassTags then
				local Tags = arrayToDict(ClassTags, nil, nil, "string")
				-- Class.Tags = Tags -- or {}
				Class.NotCreatable = Tags.NotCreatable
				Class.Service = Tags.Service
			end

			-- v26.6.0 USSI rework: NotScriptableFixes наследуются по Superclass
			-- (UnionOperation/IntersectOperation получают фиксы PartOperation, MeshPart — TriangleMeshPart и т.д.).
			local NotScriptableFixClass = NotScriptableFixes[ClassName]
			if NotScriptableFixClass == nil then
				local superName = API_Class.Superclass
				local guard = 0
				while superName and guard < 32 do
					local inheritedFix = NotScriptableFixes[superName]
					if inheritedFix ~= nil then
						NotScriptableFixClass = inheritedFix
						break
					end
					superName = tmp_classParents[superName]
					guard += 1
				end
			end

			local ClassWhitelist, ClassBlacklist = ClassesWhitelist[ClassName], ClassesBlacklist[ClassName]

			local ContentProperties
			for _, Member in API_Class.Members do
				if Member.MemberType == "Property" then
					local Serialization = Member.Serialization

					if Serialization.CanLoad then -- If Roblox doesn't save it why should we; If Roblox doesn't load it we don't need to save it
						--[[
							-- ! CanSave replaces "Tags.Deprecated" check because there are some old properties which are deprecated yet have CanSave.
							Example: Humanoid.Health is CanSave false due to Humanoid.Health_XML being CanSave true (obsolete properties basically) - in this case both of them will Load. (aka PropertyPatches)
							CanSave being on same level as CanLoad also fixes potential issues with overlapping properties like Color, Color3 & Color3uint8 of BasePart, out of which only Color3uint8 should save
							This also fixes everything in IgnoreClassProperties automatically without need to hardcode :)
							A very simple fix for many problems that saveinstance scripts encounter!
						--]]
						local PropertyName = Member.Name

						local ValueType = Member.ValueType
						local ValueType_Name = ValueType.Name

						if ValueType_Name == "Content" or ValueType_Name == "AssetContentMap" then -- TODO Can Skip this if our dump was fetched from ReflectionService (make it explicit), currently ReflectionService dump isn't written to file
							-- ? This filters out Content DataType properties that Roblox doesn't serialize (even if they have CanSave/CanLoad true), takes less space, time & prevents potential property conflicts (Content vs ContentId)
							if not ContentProperties then
								ContentProperties = {}

								if not RiskyServicesDisabled.Reflection then
									local o, properties = pcall(
										service.ReflectionService.GetPropertiesOfClass,
										service.ReflectionService,
										ClassName,
										REFLECTION_FILTER
									)
									if o then
										for _, property in properties do
											ContentProperties[property.Name] = property.Serialized
										end
									end
								end
							end
							if ContentProperties[PropertyName] ~= nil then
								Serialization.CanSave = ContentProperties[PropertyName]
							end
						end

						if
							(Serialization.CanSave or ClassWhitelist and ClassWhitelist[PropertyName])
							and not (ClassBlacklist and ClassBlacklist[PropertyName])
						then
							local MemberTags = Member.Tags

							local Special, PreferredDescriptorName

							if MemberTags then
								for _, tag in MemberTags do
									if type(tag) == "table" then
										PreferredDescriptorName = tag.PreferredDescriptorName
										if PreferredDescriptorName and Special then
											break
										end
									elseif tag == "NotScriptable" then
										Special = true
										if PreferredDescriptorName then
											break
										end
									end
								end
							end

							local preferredDescriptorProp
							if PreferredDescriptorName then
								preferredDescriptorProp = tmp_classDict[ClassName][PreferredDescriptorName]

								if -- Prevents type mismatch
									preferredDescriptorProp == nil
									or (
										preferredDescriptorProp.MemberType == "Property"
										and ValueType_Name ~= preferredDescriptorProp.ValueType
									)
								then -- For ex. (if they were notscriptable) CollisionGroupId (int) -> CollisionGroup (string)
									PreferredDescriptorName = nil
								end
							end

							-- if not Special then
							local Property = {
								Name = PropertyName,
								Category = ValueType.Category,
								-- Default = Member.Default,
								-- Tags = MemberTags,
								ValueType = ValueType_Name,

								Special = Special,

								CanRead = nil,
							}

							if string.sub(ValueType_Name, 1, 8) == "Optional" then
								-- Extract the string after "Optional"
								Property.Optional = string.sub(ValueType_Name, 9)
							end
							-- detect properties that shadow an ancestor (e.g. AnimationRigData.parent shadows Instance.parent)
							-- roblox ignores first-char case when indexing, so normalize for comparison
							local propNameNorm = string.lower(string.sub(PropertyName, 1, 1))
								.. string.sub(PropertyName, 2)
							local super = tmp_classParents[ClassName]
							while super do
								local superProps = tmp_classDict[super]
								if superProps then
									for parentName in superProps do
										if
											string.lower(string.sub(parentName, 1, 1)) .. string.sub(parentName, 2)
											== propNameNorm
										then
											Property.Shadows = true
											break
										end
									end
								end
								if Property.Shadows then
									break
								end
								super = tmp_classParents[super]
							end

							local NotScriptableFix = NotScriptableFixClass and NotScriptableFixClass[PropertyName]
							local accessFunc = PreferredDescriptorName
								and (
									preferredDescriptorProp.MemberType == "Property"
										and function(instance)
											return instance[PreferredDescriptorName]
										end
									or function(instance) -- Assume MemberType is "Function"
										return instance[PreferredDescriptorName](instance)
									end
								)

							Property.Fallback = NotScriptableFix
									and (type(NotScriptableFix) == "function" and NotScriptableFix or accessFunc and function(
										instance
									)
										local o, r = pcall(accessFunc, instance)
										if o then
											return r
										end
										return instance[NotScriptableFix]
									end or function(instance)
										return instance[NotScriptableFix]
									end)
								or accessFunc

							ClassProperties[ClassProperties_size] = Property
							ClassProperties_size += 1
						end
					end
				end
			end

			classList[ClassName] = Class
		end

		return classList
	end
end

--[=[
    @class UniversalSynSaveInstance
    This module saves the current place, one [Instance] (a Roblox object), or a
    group of [Instance]s to a `.rbxl`/`.rbxm` (binary) or `.rbxlx`/`.rbxmx` (XML)
    file.

    All options are optional. See
    [UniversalSynSaveInstance.SaveInstanceOptions] for all options. Option names are not
    case-sensitive. Old names from [UniversalSynSaveInstance.OptionsAliases] and
    [UniversalSynSaveInstance.OptionsAliasesInverse] also work.
    The most common options are at the top of
    [UniversalSynSaveInstance.SaveInstanceOptions]. Related options are grouped
    together, and advanced or rarely used options are at the bottom.
]=]

--- @interface SaveInstanceOptions
--- Options for [UniversalSynSaveInstance.synsaveinstance]. All fields are optional.
--- The default is shown at the end of each field. Option names are not
--- case-sensitive: `NilInstances`, `nilinstances`, and `nilInStaNces` are the
--- same option. Unknown names are ignored.
--- @within UniversalSynSaveInstance
--- @field mode string -- What to save. `optimized` saves the most important services (Workspace, Players, Lighting, ReplicatedStorage, StarterGui, and others). `full` saves everything under `game`. `scripts` saves only the top-level parts that contain a [LuaSourceContainer] (a script object). It saves the whole part, not just the script. Any other value saves only `ExtraInstances` (and `Object`, if set). If `Object` is set, `optimized` becomes `full`. ___Default:___ `optimized`
--- @field Binary boolean -- Save a binary file (`.rbxl`/`.rbxm`) instead of an XML file (`.rbxlx`/`.rbxmx`). Binary files are smaller and load faster. If the executor cannot write binary data correctly, the script uses XML. Set the old option `XML = true` to force XML. ___Default:___ true
--- @field CompressionMode string | boolean -- How to compress (make smaller) the binary file: `"zstd"`, `"lz4"`, or `false` for no compression. `true` means `"zstd"`. The old option `DisableCompression = true` means `false`. ___Default:___ `"zstd"`
--- @field CompressionLevel number -- Compression level for zstd, from -7 to 22. A higher level makes a smaller file but takes longer. This is ignored for lz4 and when compression is off. ___Default:___ 9
--- @field FilePath string | false -- File name to save to. You can include a folder. If the name has no extension, the script adds one based on `Binary` and `IsModel`. If you set this, the script overwrites an existing file and ignores `AvoidFileOverwrite`. ___Default:___ false
--- @field SafeMode boolean -- Disconnect the LocalPlayer from the game when saving starts. This turns on `KillAllScripts` and `BoostFPS` unless you set them yourself. **HIGHLY RECOMMENDED.** ___Default:___ false
--- @field KillAllScripts boolean -- Close or disable other running scripts before saving. `SafeMode` turns this on. Some games stop responding to input after this. That is normal. **HIGHLY RECOMMENDED.** ___Default:___ false
--- @field BoostFPS boolean -- Turn off 3D rendering while saving, then turn it back on. `SafeMode` turns this on. ___Default:___ false
--- @field Object Instance | false -- Save this [Instance] instead of the whole place. The script saves a model if you do not set `IsModel = false`. If you pass `game`, it saves the place and uses `full` mode. You must pass an [Instance], not a name. ___Default:___ false
--- @field IsModel boolean -- Save a model (`.rbxm`/`.rbxmx`) instead of a place (`.rbxl`/`.rbxlx`). `Object` turns this on unless you set it yourself. Passing a list of Instances as an argument also turns it on. ___Default:___ false
--- @field ShowStatus boolean -- Show a status label on the screen. It shows the size while saving, then the final size and time. ___Default:___ true
--- @field ReadMe boolean -- Add a README script to the save. It contains save details (place ID, date, time, platform, executor, recovered scripts, warnings) and tips. ___Default:___ true
--- @field Decompile boolean -- Turn the compiled script back into source code (decompile). This replaces the `Source` of each [LuaSourceContainer] with decompiled code. If this is off, `Source` says decompiling is disabled. ___Default:___ true
--- @field SaveBytecode boolean -- If the executor supports `getscriptbytecode`, add the compiled script data (bytecode) to `Source` as a comment. You can decompile it later. This respects `DecompileIgnore`. ___Default:___ false
--- @field DecompileTimeout number -- How many seconds one decompile call can take. If it takes longer, the script stops waiting and writes a timeout message in `Source`. Set to -1 to disable the timeout. ___Default:___ 10
--- @field BytecodeTimeout number -- How many seconds a `getscriptbytecode` call can take. If it takes longer, the script stops waiting and skips the bytecode for that script. Set to -1 to disable the timeout. ___Default:___ 3
--- @field DecompileIgnore {Instance | string} | {[Instance | string]: boolean | {[string]: boolean}} -- Skip decompiling matched [Instance]s and their children. `Source` becomes a short ignored message. You can pass an [Instance], a class name, or `ClassName = {Name1, Name2}`. Set an [Instance] to `false` to skip only that instance, not its children. ___Default:___ {TextChatService}
--- @field SourceCache {[Instance]: string} | false -- Source text to use for these scripts as-is instead of decompiling them. ___Default:___ false
--- @field DecompileJobless boolean -- Only use scripts that are already in the decompile cache. Missing scripts get a short not-found message. This turns on `scriptcache`. ___Default:___ false
--- @field scriptcache boolean -- If the executor supports `getscriptbytecode`, cache decompiled code. This avoids decompiling the same script twice. The cache stays after the script reloads. ___Default:___ true
--- @field RecoverScriptsFromAssets boolean -- Recover the original `Source` of scripts that were published as assets. Changes made after publishing are not included. ___Default:___ true
--- @field IsolatePlayers boolean -- Put every [Player] under a top-level `"Players"` Folder instead of inside the [Players] service. This turns on `SaveNotCreatable`. If both are on, this option is used instead of `IsolateLocalPlayer`. ___Default:___ false
--- @field IsolateLocalPlayer boolean -- Save the LocalPlayer as a Folder named `"LocalPlayer"` instead of a [Player] object. This is ignored if `IsolatePlayers` is on. ___Default:___ false
--- @field IsolateLocalPlayerCharacter boolean -- Save LocalPlayer.Character as a [Model] named `"LocalPlayer Character"`. This saves the character even when characters are normally skipped. ___Default:___ false
--- @field IsolateStarterPlayer boolean -- Put [StarterPlayer]'s children under a top-level `"StarterPlayer"` Folder. The original service stays, but it is empty. ___Default:___ false
--- @field SavePlayerCharacters boolean -- Save player characters instead of skipping them. This also saves objects with `Archivable = false`, so `IgnoreNotArchivable` is forced on. ___Default:___ false
--- @field NilInstances boolean -- Include objects that have no parent (they are not under `game`). This needs the executor function `getnilinstances`. When that function exists, it also turns on `SaveNotCreatable`. ___Default:___ false
--- @field ExtraInstances {Instance} -- A list of [Instance]s to add to the normal save. If `mode` is not a valid value, only these Instances (and `Object`, if set) are saved. Passing a list of Instances as an argument fills this list. ___Default:___ {}
--- @field IgnoreList {Instance | string} | {[Instance | string]: boolean | {[string]: boolean}} -- Objects to skip. Use an [Instance] or a class name as a key to skip that object and its children. `ClassName = false` keeps the object but skips its children. `ClassName = {Name1, Name2}` skips objects with those names. You can also pass a list of Instances or class names. ___Default:___ {CoreGui, CorePackages, Packages = false}
--- @field MaxDepth number -- Objects nested deeper than this are moved up under their ancestor at depth `MaxDepth`, so nothing is dropped, only the nesting is lost. This stops very deep hierarchies from overflowing the stack when Roblox Studio opens the file (binary saves opened at 1740 levels deep; XML saves crashed at 1750). Use `math.huge` to disable. ___Default:___ 1000
--- @field IgnoreSpecialProperties boolean -- Do not use the executor function `gethiddenproperty`. Other property reads still work. This can help if your executor crashes or the file is corrupted. ___Default:___ false
--- @field AlternativeWritefile boolean -- Write the file in smaller pieces with `appendfile` instead of one `writefile` call. For binary saves, if `appendfile` fails, it uses `writefile`; if both fail, it switches to XML. ___Default:___ true
--- @field Anonymous boolean | {Name: string?, UserId: number?} -- **RISKY:** Replace LocalPlayer.Name and UserId in the output. `true` replaces them with `"Roblox"` and `1`. You can also pass a table with `Name` and/or `UserId`. Name matching ignores case. This can also change other text or numbers that match. ___Default:___ false
--- @field RiskyServicesDisabled {UGC: boolean?, Encoding: boolean?, Reflection: boolean?} -- Turn off services that some games may detect. `UGC` skips [UGCValidationService] (used for some hidden properties). `Encoding` skips [EncodingService]. `Reflection` skips [ReflectionService] (used for class data). Set a flag to `true` to skip that service. If you do not set `RiskyServicesDisabled` yourself, the UGC fallback turns on automatically when `gethiddenproperty` is missing. ___Default:___ {UGC = true, Encoding = false, Reflection = false}
--- @field AvoidFileOverwrite boolean -- If `FilePath` is not set, add (1), (2), ... to the file name instead of overwriting an existing file. ___Default:___ true
--- @field UnderscoreFileNames boolean -- Replace spaces with underscores in auto-generated file names (for example, `place_Baseplate.rbxl`), making them easier to handle in scripts, terminals, and URLs without quoting. Ignored when `FilePath` is set. ___Default:___ false
--- @field AntiIdle boolean -- Stop Roblox from kicking you for being idle (not moving) for 20 minutes. ___Default:___ true
--- @field CopyToClipboard boolean -- Copy the result to the clipboard (the copy/paste buffer) instead of writing a file. Your executor must support `setrbxclipboard`. Use this only for small saves. ___Default:___ false
--- @field Callback ((data: string, chunks: {string}) -> ()) | false -- Call this function with the result instead of writing a file. It receives the full text and a list of chunks. If `CopyToClipboard` is also on, the clipboard is used instead. ___Default:___ false
--- @field IgnoreProperties {string} -- A list of property names to skip on every object. For example: `{"Tags", "AttributesSerialize"}`. ___Default:___ {}
--- @field IgnoreNotArchivable boolean -- Save objects even when their `Archivable` property is `false`. If this is off, the script skips those objects. ___Default:___ true
--- @field SaveNotCreatable boolean -- Save classes that Roblox says are not creatable. The script replaces them with a class it can create, using `NotCreatableFixes` (usually `Folder`). This turns on automatically with `IsolatePlayers`, `IsolateLocalPlayer`, and `NilInstances` (when `getnilinstances` exists). ___Default:___ false
--- @field NotCreatableFixes {string} | {[string]: string | false} -- Replace a class with a class that can be created. The default replacement is `"Folder"`. A list of class names also becomes `Folder`. Built-in changes: [Player], [PlayerGui], [PlayerScripts], [TouchTransmitter], and others become `Folder`; [CloudLocalizationTable] becomes [LocalizationTable]; `Platform` becomes [Part]; `Status` becomes [Model]. Set a class to `false` to skip its replacement. ___Default:___ built-in replacements
--- @field NilInstancesFixes {[string]: ((instance: Instance, overrides: table) -> Instance?) | false} -- Where to put objects that have no parent. For example, it puts [Animator] under an [AnimationController]. Built-in fixes exist for [Animator], [AdPortal], [Attachment], [BaseWrap], and [PackageLink]. Child classes use the parent fix ([Bone]s use the Attachment fix). Set a class to `false` to turn off its fix. ___Default:___ built-in Animator/AdPortal/Attachment/BaseWrap/PackageLink fixes
--- @field IgnoreDefaultProperties boolean -- Skip properties that already have the default value for their class. This only affects XML output. Binary output does not use this option. ___Default:___ true
--- @field IgnorePropertiesOfNotScriptsOnScriptsMode boolean -- Only in `scripts` mode: save properties for [LuaSourceContainer]s and skip properties for all other objects. This does nothing in other modes. ___Default:___ false
--- @field IgnoreDefaultPlayerScripts boolean -- Skip Roblox's default player scripts (`PlayerModule`, `BubbleChat`, `ChatScript`, `PlayerScriptsLoader`, `RbxCharacterSounds`). This can stop some executors from crashing during decompile. ___Default:___ false
--- @field SaveCacheInterval number -- How much XML data the script holds in memory while saving. Lower values update the status more often but are slower. This does not write to disk. When `KillAllScripts` is on, this also sets the script timeout between 20 and 30 seconds. ___Default:___ 0x1600 * 10
--- @field SharedBinaryStrings boolean -- Store the same binary data (meshes, images, ...) only once in the file. This makes saves with repeated data smaller. Files with all unique data can get slightly bigger. This is not an official Roblox format, but Studio can still open the file. ___Default:___ false
--- @field TreatUnionsAsParts boolean -- Change all [PartOperation]s (unions and intersections) into [Part]s. **RISKY:** you lose the merged shape, but executors that cannot read unions will still show visible parts. ___Default:___ false
--- @field RemovePackageLinks boolean -- Skip [PackageLink] objects so Roblox Studio does not prompt about or lock linked packages. You can also set `PreservePackageLinks = false` (inverse alias). ___Default:___ false
--- @field RepairCameraType boolean -- Place exports only: change `workspace.CurrentCamera.CameraType` to `Custom` when it is another type (such as `Scriptable`) so the camera is not stuck in Roblox Studio. You can also set `PreserveCameraType = false` (inverse alias). ___Default:___ false
--- @field ShutdownWhenDone boolean -- Close the game after a successful save. ___Default:___ false
--- @field __DEBUG_MODE boolean | ((...any) -> ()) -- Print debug warnings for unusual cases. If you pass a function, the script uses it instead of `warn`. ___Default:___ false

--- @interface OptionsAliases
--- @within UniversalSynSaveInstance
--- Map of old option names to new option names for the [UniversalSynSaveInstance.SaveInstanceOptions] table.
--- Format: `{ OldName = NewName }`
--- The script reads these before your options, so you cannot change them after the script starts.
--- @field AnonymousMode string -- `Anonymous`
--- @field Blacklist string -- `IgnoreList`
--- @field ClassIgnoreList string -- `IgnoreList`
--- @field Clipboard string -- `CopyToClipboard`
--- @field Compress string -- `CompressionMode`
--- @field Compression string -- `CompressionMode`
--- @field Debug string -- `__DEBUG_MODE`
--- @field DecompileScripts string -- `Decompile`
--- @field Decompiler string -- `Decompile`
--- @field DecompilerTimeout string -- `DecompileTimeout`
--- @field EmbedBytecode string -- `SaveBytecode`
--- @field FileName string -- `FilePath`
--- @field FixCameraType string -- `RepairCameraType`
--- @field IgnoreArchivable string -- `IgnoreNotArchivable`
--- @field IgnoreClasses string -- `IgnoreList`
--- @field IgnoreDefaultProps string -- `IgnoreDefaultProperties`
--- @field IgnoreInstances string -- `IgnoreList`
--- @field IgnoreProperty string -- `IgnoreProperties`
--- @field IgnoreRobloxPlayerScripts string -- `IgnoreDefaultPlayerScripts`
--- @field InstanceIgnoreList string -- `IgnoreList`
--- @field InstancesBlacklist string -- `IgnoreList`
--- @field IsolatePlayerGui string -- `IsolateLocalPlayer`
--- @field LocalPlayer string -- `IsolateLocalPlayer`
--- @field Model string -- `Object`
--- @field NoXML string -- `Binary`
--- @field Path string -- `FilePath`
--- @field Players string -- `IsolatePlayers`
--- @field Progress string -- `ShowStatus`
--- @field ResetCameraType string -- `RepairCameraType`
--- @field Root string -- `Object`
--- @field SaveAsBinary string -- `Binary`
--- @field SaveCharacters string -- `SavePlayerCharacters`
--- @field SaveLocalPlayer string -- `IsolateLocalPlayer`
--- @field SaveModel string -- `Object`
--- @field SaveNil string -- `NilInstances`
--- @field SaveNilInstances string -- `NilInstances`
--- @field SaveNonCreatable string -- `SaveNotCreatable`
--- @field SavePlayerGui string -- `IsolateLocalPlayer`
--- @field SavePlayers string -- `IsolatePlayers`
--- @field SavePlayersData string -- `IsolatePlayers`
--- @field SaveScripts string -- `Decompile`
--- @field SaveStarterPlayer string -- `IsolateStarterPlayer`
--- @field ScriptDecompile string -- `Decompile`
--- @field ShowProgress string -- `ShowStatus`
--- @field Status string -- `ShowStatus`
--- @field StatusText string -- `ShowStatus`
--- @field UseDecompiler string -- `Decompile`
--- @field Verbose string -- `__DEBUG_MODE`
--- @field timeout string -- `DecompileTimeout`

--- @interface OptionsAliasesInverse
--- @within UniversalSynSaveInstance
--- Map of old option names that change a true/false value to the opposite.
--- Format: `{ OldName = NewName }`
--- The script flips the value before it uses it. `noscripts = true` sets `Decompile = false`.
--- `DisableCompression = true` sets `CompressionMode = false`. `Overwrite = true` sets `AvoidFileOverwrite = false`.
--- The script reads these before your options, so you cannot change them after the script starts.
--- @field DisableCompression string -- `CompressionMode`
--- @field FileNameSpaces string -- `UnderscoreFileNames`
--- @field KeepCameraType string -- `RepairCameraType`
--- @field NoDecompile string -- `Decompile`
--- @field noscripts string -- `Decompile`
--- @field NullifyScripts string -- `Decompile`
--- @field Overwrite string -- `AvoidFileOverwrite`
--- @field PreserveCameraType string -- `RepairCameraType`
--- @field PreservePackageLinks string -- `RemovePackageLinks`
--- @field RemovePlayerCharacters string -- `SavePlayerCharacters`
--- @field RemovePlayers string -- `IsolatePlayers`
--- @field SkipScripts string -- `Decompile`
--- @field XML string -- `Binary`

--[=[
	@function synsaveinstance
	Save the current place, one [Instance], or a group of [Instance]s. Example:
	```lua
	local Params = {
		RepoURL = "https://raw.githubusercontent.com/luau/UniversalSynSaveInstance/main/",
		BackupURL = "https://codeberg.org/phoriah/UniversalSynSaveInstance/raw/branch/main/",
		USSI = "saveinstance",
		Extension = ".luau",
		USSI_FOLDER = "ussi_cache/",
	}
	local Cache = Params.USSI_FOLDER .. Params.USSI .. Params.Extension
	local function fetch(url)
		local ok, src = pcall(game.HttpGet, game, url .. Params.USSI .. Params.Extension, true)
		return ok and src and src ~= "" and loadstring(src, Params.USSI), src
	end
	local fn, src = fetch(Params.RepoURL)
	if not fn and Params.BackupURL then
		fn, src = fetch(Params.BackupURL)
	end
	if fn then
		task.spawn(function()
			pcall(makefolder, Params.USSI_FOLDER)
			pcall(writefile, Cache, src)
		end)
	else
		local ok, cached = pcall(readfile, Cache)
		fn = ok and cached and cached ~= "" and loadstring(cached, Params.USSI)
	end
	local synsaveinstance = assert(fn, "Failed to load " .. Params.USSI)()

	local SaveInstanceOptions = { SafeMode = true, DecompileTimeout = 15, SaveBytecode = true }

	synsaveinstance(SaveInstanceOptions)
	```

	You can pass any number of arguments, in any order:
	```lua
	synsaveinstance({ mode = "scripts" }, "myScripts.rbxlx")
	synsaveinstance(workspace.Model) -- Object; saved as a model
	synsaveinstance({ workspace.Model, workspace.OtherModel }) -- ExtraInstances
	```
	@within UniversalSynSaveInstance
	@yields
	@param ... table | SaveInstanceOptions | Instance | string -- [UniversalSynSaveInstance.SaveInstanceOptions] tables are combined in order. An executor's native `SaveInstanceOptions` object is read the same way as a table, but not every property may be supported, because the property set varies per executor. An [Instance] becomes `Object`. A string becomes `FilePath`; an empty string counts as not set. A list of Instances becomes `ExtraInstances` and sets `IsModel = true`. If you pass Instances directly and do not set `mode`, `mode` becomes invalid, so only those Instances are saved.
	@return string? -- The output file path when saving to a file, or `nil` when `Callback` or `CopyToClipboard` is used.
]=]

-- * Accepts any number of arguments, of any type, in any order:
-- *   table    -> options (an array of Instances is treated as ExtraInstances)
-- *   SaveInstanceOptions -> options (supported properties are probed; executor sets vary)
-- *   string   -> FilePath option
-- *   Instance -> Object option
local function synsaveinstance(...)
	if USSI.Running then
		return error("saveinstance is already initializing another save", 2)
	end
	USSI.Running = true
	USSI.DecompileStats = { ok = 0, timeout = 0, skipped = 0, failed = 0 }
	-- do -- ? Causes issues on SirHurt (Kick lacking Capability "Consequences"), let threads operate on their default/preferred identity set by the developers
	-- 	local setthreadidentity = global_container.setthreadidentity
	-- 	if setthreadidentity then
	-- 		pcall(setthreadidentity, 8) -- ? Arceus X Fix
	-- 	end
	-- end

	local totalsize = 0

	local StatusText

	local OPTIONS = {
		mode = "optimized",
		Binary = true,
		CompressionMode = "zstd",
		CompressionLevel = 9,
		Decompile = true,
		DecompileTimeout = 10,
		DecompileJobless = false,
		RecoverScriptsFromAssets = true,
		-- decomptype = "",
		scriptcache = true,
		SaveBytecode = false,
		BytecodeTimeout = 2,
		SourceCache = false,

		ProgressCallback = false, -- RbxDecomp: колбэк прогресса декомпиляции (script) — для логов/UI

		__DEBUG_MODE = false,

		Callback = false,
		CopyToClipboard = false, -- Description: If set to true, the serialized data will be set to the clipboard, which can be later pasted into studio easily.

		DecompileIgnore = {
			-- "Chat",
			"TextChatService",
			ModuleScript = nil,
		},
		IgnoreDefaultPlayerScripts = false,

		IgnoreProperties = {},

		IgnoreList = { "CoreGui", "CorePackages", Packages = false },
		MaxDepth = 1000,

		ExtraInstances = {},
		NilInstances = false,
		NilInstancesFixes = {},

		SaveCacheInterval = 0x1600 * 10,
		ShowStatus = true,
		KillAllScripts = false,
		SafeMode = false,
		BoostFPS = false,
		ShutdownWhenDone = false,
		AntiIdle = true,
		Anonymous = false,
		ReadMe = true,
		ReadMeTaskId = "",
		ReadMeDate = "",
		FilePath = false,
		AvoidFileOverwrite = true,
		UnderscoreFileNames = false,
		Object = false,
		IsModel = false,

		IgnoreDefaultProperties = true,
		IgnoreNotArchivable = true,
		IgnorePropertiesOfNotScriptsOnScriptsMode = false,
		IgnoreSpecialProperties = false,

		IsolateLocalPlayer = false, --  #service.StarterGui:GetChildren() == 0
		IsolateLocalPlayerCharacter = false,
		IsolatePlayers = false,
		IsolateStarterPlayer = false,
		SavePlayerCharacters = false,

		SaveNotCreatable = false,
		NotCreatableFixes = {
			-- "InputObject",
			-- "LodDataEntity",
			-- "Path",
			"", -- * FilteredSelection
			"AdvancedDragger",
			"AnimationTrack",
			-- "Breakpoint",
			-- "DebuggerWatch",
			"Dragger",
			"Player",
			"PlayerGui",
			"PlayerMouse",
			"PlayerScripts",
			"ScreenshotHud",
			"StudioData",
			"TextChatMessage",
			"TextSource",
			"TouchTransmitter",
			"Translator",
			CloudLocalizationTable = "LocalizationTable",
			Platform = "Part",
			Status = "Model", -- gets created by studio automatically usually so there will be duplicates due to this
			-- CoreScript = "Script", -- useless
			-- ChatWindowMessageProperties = "TextChatMessageProperties", -- ? Not needed as this can be derived with ChatWindowConfiguration.DeriveNewMessageProperties
		},

		-- ! Risky
		RiskyServicesDisabled = {
			UGC = true,
			Encoding = false,
			Reflection = false,
		},
		SharedBinaryStrings = false,
		TreatUnionsAsParts = false,
		RemovePackageLinks = false,
		RepairCameraType = false,
		AlternativeWritefile = true,

		OptionsAliases = { -- You can't really modify these as a user (because they're read before user's Options are loaded)
			AnonymousMode = "Anonymous",
			Blacklist = "IgnoreList",
			ClassIgnoreList = "IgnoreList",
			Clipboard = "CopyToClipboard",
			Compress = "CompressionMode",
			Compression = "CompressionMode",
			Debug = "__DEBUG_MODE",
			DecompileScripts = "Decompile",
			Decompiler = "Decompile",
			DecompilerTimeout = "DecompileTimeout",
			EmbedBytecode = "SaveBytecode",
			FileName = "FilePath",
			FixCameraType = "RepairCameraType",
			IgnoreArchivable = "IgnoreNotArchivable",
			IgnoreClasses = "IgnoreList",
			IgnoreDefaultProps = "IgnoreDefaultProperties",
			IgnoreInstances = "IgnoreList",
			IgnoreProperty = "IgnoreProperties",
			IgnoreRobloxPlayerScripts = "IgnoreDefaultPlayerScripts",
			InstanceIgnoreList = "IgnoreList",
			InstancesBlacklist = "IgnoreList",
			IsolatePlayerGui = "IsolateLocalPlayer",
			LocalPlayer = "IsolateLocalPlayer",
			Model = "Object",
			NoXML = "Binary",
			Path = "FilePath",
			Players = "IsolatePlayers",
			Progress = "ShowStatus",
			ResetCameraType = "RepairCameraType",
			Root = "Object",
			SaveAsBinary = "Binary",
			SaveCharacters = "SavePlayerCharacters",
			SaveLocalPlayer = "IsolateLocalPlayer",
			SaveModel = "Object",
			SaveNil = "NilInstances",
			SaveNilInstances = "NilInstances",
			SaveNonCreatable = "SaveNotCreatable",
			SavePlayerGui = "IsolateLocalPlayer",
			SavePlayers = "IsolatePlayers",
			SavePlayersData = "IsolatePlayers",
			SaveScripts = "Decompile",
			SaveStarterPlayer = "IsolateStarterPlayer",
			ScriptDecompile = "Decompile",
			ShowProgress = "ShowStatus",
			Status = "ShowStatus",
			StatusText = "ShowStatus",
			UseDecompiler = "Decompile",
			Verbose = "__DEBUG_MODE",
			timeout = "DecompileTimeout",
		},
		OptionsAliasesInverse = {
			DisableCompression = "CompressionMode",
			FileNameSpaces = "UnderscoreFileNames",
			KeepCameraType = "RepairCameraType",
			NoDecompile = "Decompile",
			noscripts = "Decompile",
			NullifyScripts = "Decompile",
			Overwrite = "AvoidFileOverwrite",
			PreserveCameraType = "RepairCameraType",
			PreservePackageLinks = "RemovePackageLinks",
			RemovePlayerCharacters = "SavePlayerCharacters",
			RemovePlayers = "IsolatePlayers",
			SkipScripts = "Decompile",
			XML = "Binary",
		},
	}
	local OPTIONS_lowercase, OptionsAliasesInverse_lowercase, SaveInstanceOptions_valid = {}, {}, {}

	do
		local function buildMap(dest, source, warnLabel)
			for k, v in source do
				local key = string.lower(k)

				if dest[key] then
					warn("DUPLICATE " .. warnLabel, k)
				else
					dest[key] = v
				end
			end
		end

		-- base options
		for o in OPTIONS do
			local option = string.lower(o)
			if OPTIONS_lowercase[option] then
				warn("DUPLICATE OPTION", o)
			else
				OPTIONS_lowercase[option] = o
			end
		end

		-- aliases
		buildMap(OPTIONS_lowercase, OPTIONS.OptionsAliases, "ALIAS")

		-- inverse aliases
		buildMap(OptionsAliasesInverse_lowercase, OPTIONS.OptionsAliasesInverse, "INVERSE ALIAS")
	end

	do -- * Load Settings
		local function makeNilinstanceFix(Name, ClassName, Separate)
			return function(instance, instancePropertyOverrides)
				local Exists

				if not Separate then
					Exists = OPTIONS.NilInstancesFixes[Name]
				end

				local Fix

				local DoesntExist = not Exists
				if DoesntExist then
					Fix = Instance.new(ClassName)
					if not Separate then
						OPTIONS.NilInstancesFixes[Name] = Fix
					end
					-- Fix.Name = Name

					instancePropertyOverrides[Fix] =
						{ __Synthetic = true, __Children = { instance }, Properties = { Name = Name } }
				else
					Fix = Exists
					table.insert(instancePropertyOverrides[Fix].__Children, instance)
				end

				-- InstancesOverrides[instance].Parent = AnimationController
				if DoesntExist then
					return Fix
				end
			end
		end

		-- TODO: Merge BaseWrap & Attachment & AdPortal fix (put all under MeshPart container)
		-- TODO?:
		-- DebuggerWatch DebuggerWatch must be a child of ScriptDebugger
		-- PluginAction Parent of PluginAction must be Plugin or PluginMenu that created it!
		OPTIONS.NilInstancesFixes.Animator =
			makeNilinstanceFix("Animator has to be placed under Humanoid or AnimationController", "AnimationController")
		OPTIONS.NilInstancesFixes.AdPortal = makeNilinstanceFix("AdPortal must be parented to a Part", "Part")
		OPTIONS.NilInstancesFixes.Attachment =
			makeNilinstanceFix("Attachments must be parented to a BasePart or another Attachment", "Part") -- * Bones inherit from Attachments
		OPTIONS.NilInstancesFixes.BaseWrap = makeNilinstanceFix("BaseWrap must be parented to a MeshPart", "MeshPart")
		OPTIONS.NilInstancesFixes.PackageLink = makeNilinstanceFix("Package already has a PackageLink", "Folder", true)

		local args = table.pack(...)
		local directInstances = false
		local function setOption(key, value)
			local k = string.lower(key)
			local option = OPTIONS_lowercase[k]
			local invert = false

			if not option then
				option = OptionsAliasesInverse_lowercase[k]
				invert = option ~= nil
			end

			if option then
				local finalValue
				if invert then
					finalValue = not value
				else
					finalValue = value
				end

				OPTIONS[option] = finalValue
				SaveInstanceOptions_valid[option] = true
				return true
			end
			return false
		end

		local function loadOptionsTable(options)
			for key, value in options do
				if type(key) ~= "string" then
					warn("Option names must be strings", key)
					continue
				end
				setOption(key, value)
			end
		end

		for i = 1, args.n do
			local arg = args[i]
			local Type = typeof(arg)

			if Type == "table" then
				if typeof(arg[1]) == "Instance" then -- * Array of Instances
					OPTIONS.ExtraInstances = arg
					OPTIONS.IsModel = true
					directInstances = true
				else
					loadOptionsTable(arg)
				end
			elseif Type == "SaveInstanceOptions" then -- * Not enumerable and its property set varies per executor, so probe every known name
				local loaded = {}
				local function probe(key)
					local ok, value = pcall(index, arg, key)
					if ok then
						loaded[key] = value
					end
				end

				for key in OPTIONS do
					if key ~= "OptionsAliases" and key ~= "OptionsAliasesInverse" then
						probe(key)
					end
				end
				for key in OPTIONS.OptionsAliases do
					probe(key)
				end
				for key in OPTIONS.OptionsAliasesInverse do
					probe(key)
				end
				loadOptionsTable(loaded)
			elseif Type == "Instance" then
				OPTIONS.Object = arg
				directInstances = true
			elseif Type == "string" then
				OPTIONS.FilePath = arg
			end
		end

		if OPTIONS.FilePath == "" then
			OPTIONS.FilePath = false
		end

		if directInstances and SaveInstanceOptions_valid.mode == nil then
			OPTIONS.mode = "invalidmode"
		end
	end

	if not writefile and not (OPTIONS.Callback or OPTIONS.CopyToClipboard) then
		local function coreCall(method, ...)
			local StarterGui = service.StarterGui
			method = StarterGui[method]
			if not method then
				return
			end

			for _ = 1, 10 do -- maxtries
				local success, result = pcall(method, StarterGui, ...)
				if success then
					return result
				end
				task.wait(1)
			end
		end

		local text = 'Function "writefile" is NOT available\nUse the Option "Callback" instead for now (check docs)'

		coreCall("SetCore", "SendNotification", {
			Title = "SAVEINSTANCE ERROR",
			Text = text,
			Duration = 15,
			Icon = "rbxassetid://9072920609",
		})
		coreCall("SetCore", "SendNotification", {
			Title = "SAVEINSTANCE ERROR",
			Text = "Please ask your executor's developers to add writefile",
			Duration = 15,
			Icon = "rbxassetid://9072920609",
		})

		USSI.Running = nil
		return error(text, 2)
	end

	local InstancesOverrides = {}
	local ClassSerializableCache = {}
	local ReflectionUsable
	local HasAutoRemaps

	local DecompileIgnore, IgnoreList, IgnoreProperties, NotCreatableFixes =
		arrayToDict(OPTIONS.DecompileIgnore, true),
		arrayToDict(OPTIONS.IgnoreList, true),
		arrayToDict(OPTIONS.IgnoreProperties),
		arrayToDict(OPTIONS.NotCreatableFixes, true, "Folder")

	if OPTIONS.RemovePackageLinks then
		IgnoreList.PackageLink = true
	end

	local CopyToClipboard = OPTIONS.CopyToClipboard
	local Callback = OPTIONS.Callback

	local CompressionLevel = OPTIONS.CompressionLevel
	local CompressionMode = OPTIONS.CompressionMode
	if CompressionMode == true then -- ? DisableCompression = false
		CompressionMode = "zstd"
	elseif type(CompressionMode) == "string" then
		CompressionMode = string.lower(CompressionMode)
	end

	local __DEBUG_MODE = OPTIONS.__DEBUG_MODE

	if __DEBUG_MODE and type(__DEBUG_MODE) ~= "function" then
		__DEBUG_MODE = warn
	end

	local LP_UserId, LP_Name, ANON_UserId, ANON_Name, Anonymizers

	local function anonymize(raw, valueType)
		if not Anonymizers then
			return raw
		end
		local fn = Anonymizers[valueType]
		return fn and fn(raw) or raw
	end

	local function gsubCaseInsensitive(input, search, replacement)
		local inputLower = string.lower(input)
		search = string.lower(search)

		if not string_find(inputLower, search) then
			return input
		end

		local lastFinish = 0
		local subStrings = {}
		local search_len = #search
		local input_len = #input
		while search_len <= input_len - lastFinish do
			local init = lastFinish + 1

			local start, finish = string_find(inputLower, search, init)

			if start == nil then
				break
			end

			table.insert(subStrings, string.sub(input, init, start - 1))

			lastFinish = finish
		end

		if lastFinish == 0 then
			return input
		end

		table.insert(subStrings, string.sub(input, lastFinish + 1))

		return table.concat(subStrings, replacement)
	end

	do
		local anonymous = OPTIONS.Anonymous
		local lp = service.Players.LocalPlayer

		if anonymous and lp then
			LP_UserId, LP_Name = lp.UserId, lp.Name

			local istable = type(anonymous) == "table"
			ANON_UserId = istable and anonymous.UserId or 1
			ANON_Name = istable and anonymous.Name or "Roblox"

			-- for BinaryString/SharedString
			local padded = ANON_Name
			if #padded < #LP_Name then
				padded ..= string.rep("_", #LP_Name - #padded)
			elseif #padded > #LP_Name then
				padded = string.sub(padded, 1, #LP_Name)
			end

			local function scrubName(raw)
				return gsubCaseInsensitive(raw, LP_Name, ANON_Name)
			end
			local function scrubFixedWidth(raw)
				return gsubCaseInsensitive(raw, LP_Name, padded)
			end
			local function scrubId(raw)
				return raw == LP_UserId and ANON_UserId or raw
			end

			Anonymizers = {
				string = scrubName,
				BinaryString = scrubFixedWidth,
				SharedString = scrubFixedWidth,
				double = scrubId,
				float = scrubId,
				int = scrubId,
				int64 = scrubId,
			}
		end
	end

	local FilePath = OPTIONS.FilePath
	local SaveCacheInterval = OPTIONS.SaveCacheInterval
	local Object = OPTIONS.Object
	local IsModel = OPTIONS.IsModel

	if Object and SaveInstanceOptions_valid.IsModel == nil then
		IsModel = true
	end

	local IgnoreDefaultProperties = OPTIONS.IgnoreDefaultProperties
	local IgnoreNotArchivable = not OPTIONS.IgnoreNotArchivable
	local MaxDepth = tonumber(OPTIONS.MaxDepth) or math.huge
	local IgnorePropertiesOfNotScriptsOnScriptsMode = OPTIONS.IgnorePropertiesOfNotScriptsOnScriptsMode

	local SaveNotCreatable = OPTIONS.SaveNotCreatable
	local TreatUnionsAsParts = OPTIONS.TreatUnionsAsParts

	local SharedBinaryStrings = OPTIONS.SharedBinaryStrings

	local ToSaveList, ldecompile, placename, elapse_t, SaveNotCreatableWillBeEnabled, RecoveredScripts, FlattenedInfo, ChangesMade

	if OPTIONS.ReadMe then
		RecoveredScripts = {}
		FlattenedInfo = {}
		ChangesMade = {}
	end

	if Object == game then
		OPTIONS.mode = "full"
		Object = nil
		IsModel = nil
	end

	local function isLuaSourceContainer(instance)
		-- ClassName, а не IsA("LuaSourceContainer"): в Solara IsA для абстрактного
		-- LuaSourceContainer возвращает true всем инстансам (ломает подсчёт/assetNodeTree).
		local cls = instance.ClassName
		return cls == "Script" or cls == "LocalScript" or cls == "ModuleScript"
	end

	local function cleanFileName(str)
		return string.sub(string.gsub(string.gsub(string.gsub(str, "[^%w _]", ""), " +", " "), " +$", ""), 1, 240)
	end

	local sanitizeFileName = if OPTIONS.UnderscoreFileNames
		then function(str)
			return string.sub(
				string.match(string.gsub(string.gsub(str, "[^%w _]", ""), "[ _]+", "_"), "^_?(.*[^_])") or "",
				1,
				240
			)
		end
		else cleanFileName

	local EXEC_STATE_FILE = USSI_FOLDER .. "EXEC_STATE.json"
	local EXEC_STATE_KEY
	local ExecState = {}
	local GHP = {} -- ghp datatype -> "ok"|"failed"|"crashed"
	do
		local execName, execVersion = "UNKNOWN", "0"
		if identify_executor then
			execName, execVersion = identify_executor()
			if not execVersion then
				execVersion = "0"
			end
		end
		EXEC_STATE_KEY = cleanFileName(execName .. "_" .. execVersion .. "_" .. FULL_VERSION)
		if readfile then
			local ok, decoded = pcall(function()
				return service.HttpService:JSONDecode(readfile(EXEC_STATE_FILE))
			end)
			if ok and decoded[EXEC_STATE_KEY] then
				ExecState = decoded[EXEC_STATE_KEY]
			end
		end
		GHP = ExecState["ghp"] or {}
		ExecState["ghp"] = GHP
	end

	local function saveExecState()
		if not writefile then
			return
		end
		pcall(writefile, EXEC_STATE_FILE, service.HttpService:JSONEncode({ [EXEC_STATE_KEY] = ExecState }))
	end

	local writerFallback -- ! nil | "writefile" | "xml" when a broken writer forced a switch

	-- * Byte-mangling writers (NUL truncation, newline translation, non-ASCII
	-- * stripping) corrupt a binary save while still reporting success (#216).
	if OPTIONS.Binary and readfile and not (OPTIONS.Callback or OPTIONS.CopyToClipboard) then
		local PROBE_PATH = USSI_FOLDER .. "WRITE_PROBE"
		local probeChars = table.create(256)
		for i = 0, 255 do
			probeChars[i + 1] = string.char(i)
		end
		local PROBE_DATA = table.concat(probeChars)

		local writers = ExecState["writers"] or {}
		ExecState["writers"] = writers
		local probed = false
		local function writerWorks(key, f, calls)
			if writers[key] ~= nil then
				return writers[key]
			end
			probed = true
			if not f or not pcall(writefile, PROBE_PATH, "") then
				return nil -- ! the probe couldn't run at all; a different format wouldn't help
			end
			-- ! a writer that errors counts as broken
			local wrote = pcall(function()
				for _ = 1, calls do
					f(PROBE_PATH, PROBE_DATA)
					task.wait() -- ! the save path yields between appends; Xeno loses data after ~64 yielded appends
				end
			end)
			local ok, contents = pcall(readfile, PROBE_PATH)
			if not ok then
				return nil -- ! a broken reader is indistinguishable from a broken writer here
			end
			writers[key] = wrote and contents == string.rep(PROBE_DATA, calls)
			return writers[key]
		end

		local useAppend = OPTIONS.AlternativeWritefile and appendfile ~= nil
		if
			writerWorks(useAppend and "append" or "write", useAppend and appendfile or writefile, useAppend and 64 or 1)
			== false
		then
			if useAppend and writerWorks("write", writefile, 1) == true then
				OPTIONS.AlternativeWritefile = false
				writerFallback = "writefile"
			else
				OPTIONS.Binary = false
				writerFallback = "xml"
			end
		end

		if probed then
			saveExecState()
			if not delfile or not pcall(delfile, PROBE_PATH) then
				pcall(writefile, PROBE_PATH, "") -- ! no delfile: blank it so no stale copy lingers
			end
		end
	end

	do
		local mode = string.lower(OPTIONS.mode)
		local tmp = table.clone(OPTIONS.ExtraInstances)

		if Object then
			if mode == "optimized" then -- ! NOT supported with Model file mode
				mode = "full"
			end

			for _, key in
				{
					"IsolateLocalPlayer",
					"IsolateLocalPlayerCharacter",
					"IsolatePlayers",
					"IsolateStarterPlayer",
					"NilInstances",
				}
			do
				if SaveInstanceOptions_valid[key] == nil then
					OPTIONS[key] = false
				end
			end
		end

		local filetype = OPTIONS.Binary and (IsModel and ".rbxm" or ".rbxl") or (IsModel and ".rbxmx" or ".rbxlx")

		if FilePath then
			local hasExtension = string.match(FilePath, "%.[^/\\]+$") ~= nil
			placename = hasExtension and FilePath or (FilePath .. filetype)
		else
			if not cachedPlaceName then
				local placeId = game.PlaceId
				local ok, pages = pcall(service.AssetService.GetGamePlacesAsync, service.AssetService)
				if ok and pages then
					while true do
						local okPage, items = pcall(pages.GetCurrentPage, pages)
						if okPage and items then
							for _, entry in items do
								if entry.PlaceId == placeId then
									cachedPlaceName = entry.Name
									break
								end
							end
						end
						if cachedPlaceName or pages.IsFinished then
							break
						end
						if not pcall(pages.AdvanceToNextPageAsync, pages) then
							break
						end
					end
				end
				if not cachedPlaceName then
					local okInfo, info =
						pcall(service.MarketplaceService.GetProductInfoAsync, service.MarketplaceService, placeId)
					if okInfo and info then
						cachedPlaceName = info.Name
					end
				end
				USSI.PlaceName = cachedPlaceName
			end

			local PlaceName = cachedPlaceName and (game.PlaceId .. " " .. cachedPlaceName) or game.PlaceId
			if IsModel then
				placename = sanitizeFileName("model " .. PlaceName .. " " .. (Object or tmp[1] or game):GetFullName())
			else
				placename = sanitizeFileName("place " .. PlaceName)
			end
		end

		if FilePath then
		elseif OPTIONS.AvoidFileOverwrite and isfile then
			local counter = 0
			local temp = placename

			while isfile(temp .. filetype) do
				counter += 1
				temp = placename .. "(" .. counter .. ")"
			end

			placename = temp .. filetype
		else
			placename = placename .. filetype
		end

		local savedFiles = USSI.SavedFiles
		if not savedFiles then
			savedFiles = {}
			USSI.SavedFiles = savedFiles
		end

		USSI.Running = nil
		USSI.DecompileStats = nil
		if type(USSI.ResetDecompilerState) == "function" then
			USSI.ResetDecompilerState()
		end

		if savedFiles[placename] then -- ? AvoidFileOverwrite kinda messes with this, but shouldn't be an issue
			return error("saveinstance is already saving to " .. placename, 2)
		end

		savedFiles[placename] = true

		if mode ~= "scripts" then
			IgnorePropertiesOfNotScriptsOnScriptsMode = nil
		end

		local TempRoot = Object or game

		if mode == "full" then
			if not Object then
				local Children = TempRoot:GetChildren()
				if 0 < #Children then
					local tmp_dict = arrayToDict(tmp)
					for _, child in Children do
						if not tmp_dict[child] then
							table.insert(tmp, child)
						end
					end
				end
			end
		elseif mode == "optimized" then -- ! Incompatible with .rbxmx (Model file) mode
			-- if IsolatePlayers then
			-- 	table.insert(_list_0, "Players")
			-- end
			local tmp_dict = arrayToDict(tmp)

			for _, serviceName in
				{
					"Workspace",
					"Players",
					"Lighting",
					"MaterialService",
					"ReplicatedFirst",
					"ReplicatedStorage",

					"ServerScriptService", -- LoadStringEnabled property (doesn't replicate); Just in case
					"ServerStorage", -- Just in case

					"StarterGui",
					"StarterPack",
					"StarterPlayer",
					"Teams",
					"SoundService",
					"Chat",
					"TextChatService",

					"LocalizationService", -- For LocalizationTables
					-- "InsertService",
					-- "JointsService",

					-- "TestService",
					-- "VoiceChatService",
				}
			do
				local _service = game:FindService(serviceName)
				if _service and not tmp_dict[_service] then
					table.insert(tmp, _service)
				end
			end
		elseif mode == "scripts" then
			-- TODO: Only save paths that lead to scripts (nothing else)
			-- Currently saves paths along with children of each tree
			for _, top in TempRoot:GetChildren() do
				local stack, size = { top }, 1
				while 0 < size do
					local instance = stack[size]
					stack[size] = nil
					size -= 1
					if isLuaSourceContainer(instance) then
						table.insert(tmp, top)
						break
					end
					for _, child in instance:GetChildren() do
						size += 1
						stack[size] = child
					end
				end
			end
		end

		ToSaveList = tmp

		if Object then
			table.insert(ToSaveList, 1, Object)
		end
	end

	local IsolateLocalPlayer = OPTIONS.IsolateLocalPlayer
	local IsolateLocalPlayerCharacter = OPTIONS.IsolateLocalPlayerCharacter
	local IsolatePlayers = OPTIONS.IsolatePlayers
	local IsolateStarterPlayer = OPTIONS.IsolateStarterPlayer
	local NilInstances = OPTIONS.NilInstances

	if IsolatePlayers and IsolateLocalPlayer then
		IsolateLocalPlayer = false
	end

	local function GetLocalPlayer()
		return service.Players.LocalPlayer
			or service.Players:GetPropertyChangedSignal("LocalPlayer"):Wait()
			or service.Players.LocalPlayer
	end

	local function get_size_format()
		local Size

		for i, unit in
			{
				"B",
				"KB",
				"MB",
				"GB",
				"TB",
			}
		do
			if totalsize < 0x400 ^ i then
				Size = math.floor(totalsize / (0x400 ^ (i - 1)) * 10) / 10 .. " " .. unit
				break
			end
		end

		return Size
	end

	local lastYield = os.clock()
	local function yieldFrame()
		pcall(task.wait) -- ? Needed for at least 1fps (status text) and resets the watchdog (RenderStepped:Wait doesn't); pcall due to "thread cannot be yielded"
		lastYield = os.clock()
	end

	local function ensureTextRendered()
		service.RunService.PreRender:Wait() -- start of next frame, right before it draws
		service.RunService.Heartbeat:Wait() -- end of that same frame, after it was drawn
		lastYield = os.clock()
	end

	local function yieldIfDue() -- ? Watchdog kills scripts that run >30s without yielding
		if os.clock() - lastYield > 10 then
			yieldFrame()
		end
	end

	local IsLoading, LoadingText, LoadingThread = false

	local function ensureSpinner()
		if LoadingThread then
			return
		end
		LoadingThread = task.spawn(function()
			local chars = { "|", "/", "—", "\\" }
			local i = 0
			while true do
				while not IsLoading do
					task.wait()
				end

				while IsLoading do
					i = i % #chars + 1
					if StatusText and LoadingText then
						StatusText.Text = LoadingText .. " " .. chars[i]
					end
					task.wait(0.25)
				end
			end
		end)
	end

	local function run_with_loading(text, keepStatus, waitForRender, taskFunction, ...)
		local previousStatus
		if StatusText then
			if keepStatus then
				previousStatus = StatusText.Text
			end
			LoadingText = text
			IsLoading = true
			ensureSpinner()
			if waitForRender then
				yieldFrame()
			end
		end

		local result = { taskFunction(...) }

		if StatusText then
			IsLoading = false
			if previousStatus then
				StatusText.Text = previousStatus
			end
		end
		return unpack(result)
	end

	local function makeTimeoutHandler(timeout, f, timeout_return)
		if timeout < 0 then
			return function(...)
				return pcall(f, ...)
			end
		end

		-- RbxDecomp: без постоянного worker-а с task.wait() — раньше на каждый скрипт
		-- терялся кадр (~16-33 мс), теперь следующая задача стартует сразу через task.defer.
		if typeof(task) ~= "table" or typeof(task.defer) ~= "function" then
			return function(...)
				return pcall(f, ...)
			end
		end

		return function(...)
			-- yield внутри pcall/на главном потоке может быть запрещён — тогда просто pcall
			if typeof(coroutine.isyieldable) == "function" and not coroutine.isyieldable() then
				return pcall(f, ...)
			end
			local args = table.pack(...)
			local thread = coroutine.running()
			if not thread then
				return pcall(f, ...)
			end
			local finished = false
			local timeoutThread

			local function finish(ok, result)
				if finished then
					return
				end
				finished = true
				if coroutine.status(thread) == "suspended" then
					coroutine.resume(thread, ok, result)
				end
			end

			timeoutThread = task.delay(timeout, function()
				finish(nil, timeout_return)
			end)

			task.defer(function()
				local ok, result = pcall(f, table.unpack(args, 1, args.n))
				if finished then
					return
				end
				finished = true
				pcall(task.cancel, timeoutThread)
				if coroutine.status(thread) == "suspended" then
					coroutine.resume(thread, ok, result)
				end
			end)

			return coroutine.yield()
		end
	end

	local decompileIgnoreMap = {}

	local DecompileJobless = OPTIONS.DecompileJobless
	local SourceCache = OPTIONS.SourceCache

	if DecompileJobless then
		OPTIONS.scriptcache = true
	end
	local ScriptCache = OPTIONS.scriptcache and getscriptbytecode

	-- RbxDecomp: кэш декомпиляции живёт в getgenv() между запусками USSI.
	-- Раньше туда писался и неудачный вывод (ошибки/пустые заглушки), поэтому
	-- после сбоя декомпилятора все следующие запуски получали заглушки.
	-- Версия кэша сбрасывает такой «отравленный» кэш.
	local SCRIPT_CACHE_VERSION = 2
	local ldeccache = ScriptCache and USSI.ScriptCache
	if ldeccache and USSI.ScriptCacheVersion ~= SCRIPT_CACHE_VERSION then
		ldeccache = nil
		USSI.ScriptCache = nil
	end
	if ScriptCache and not ldeccache then
		ldeccache = {}
		USSI.ScriptCache = ldeccache
	end
	if ScriptCache then
		USSI.ScriptCacheVersion = SCRIPT_CACHE_VERSION
	end

	local getbytecode
	if getscriptbytecode then
		getbytecode = makeTimeoutHandler(OPTIONS.BytecodeTimeout, getscriptbytecode) -- ? Solara fix
	end

	local SaveBytecode
	if OPTIONS.SaveBytecode and getscriptbytecode then
		SaveBytecode = function(script)
			local s, bytecode = getbytecode(script)

			if s and bytecode and bytecode ~= "" then
				return "-- Bytecode (Base64):\n-- " .. base64encode(bytecode) .. "\n\n"
			end
		end
	end

	-- RbxDecomp v26.6.0: встраиваемый заголовок DecomBlox (без USSI/lua.expert)
	local DECOMBLOX_HEADER = "--[[ // Decompiled with @ᴅᴇᴄᴏᴍʙʟᴏx#8891 by @ɪᴛꜱ_ᴡᴇɴᴛɪᴋ // Join to ᴅᴇᴄᴏᴍᴘɪʟᴇ ɢᴀᴍᴇꜱ ᴀɴᴅ ᴀꜱꜱᴇᴛꜱ // discord.gg/65A8ueBgU2 ]]--"
	local DECOMBLOX_DISCORD = "discord.gg/65A8ueBgU2"
	local DECOMBLOX_CREDIT = "Decompiled with ᴅᴇᴄᴏᴍʙʟᴏx#8891 by ɪᴛꜱᴡᴇɴᴛɪᴋ"
	local function buildReadmeContent(taskId, dateText)
		local version = tostring(game.PlaceVersion or 0)
		local placeId = tostring(game.PlaceId or 0)
		local tid = (taskId and tostring(taskId) ~= "") and tostring(taskId) or "unknown"
		local date = (dateText and tostring(dateText) ~= "") and tostring(dateText)
			or (DateTime and DateTime.now():FormatUniversalTime("LL LTS", "en-gb") or os.date("!%Y-%m-%d %H:%M:%S UTC"))
		return table.concat({
			"--[[",
			DECOMBLOX_CREDIT,
			DECOMBLOX_DISCORD,
			"",
			"Game information:",
			"Place Version: " .. version,
			"Place ID: " .. placeId,
			"Task ID: " .. tid,
			"Date: " .. date,
			"]]--",
		}, "\n")
	end
	local function cleanDecompiledSource(text)
		if type(text) ~= "string" or text == "" then
			return text
		end
		local cleaned = string.gsub(text, "%-%- Saved by UniversalSynSaveInstance %(Join to Copy Games%) https://discord%.gg/wx4ThpAsmw[^\n]*\n*", "")
		cleaned = string.gsub(cleaned, "%-%- https://lua%.expert[^\n]*\n*", "")
		return cleaned
	end

	-- RbxDecomp: декомпилятор ищем в окружении чанка, getgenv(), _G/shared и
	-- global_container. В Solara документирован decompile (алиас disassemble),
	-- но в части сборок он может лежать не в глобале чанка.
	local decompileFn, decompileSource
	local function pickDecompiler(getter, sourceName)
		if decompileFn then
			return
		end
		local ok, fn = pcall(getter)
		if ok and type(fn) == "function" then
			decompileFn = fn
			decompileSource = sourceName
		end
	end
	pickDecompiler(function()
		return decompile
	end, "global")
	pickDecompiler(function()
		return disassemble
	end, "global:disassemble")
	pickDecompiler(function()
		if type(getgenv) ~= "function" then
			return nil
		end
		local env = getgenv()
		if type(env) ~= "table" then
			return nil
		end
		return env.decompile or env.disassemble
	end, "getgenv")
	pickDecompiler(function()
		if type(_G) ~= "table" then
			return nil
		end
		return rawget(_G, "decompile") or rawget(_G, "disassemble")
	end, "_G")
	pickDecompiler(function()
		if type(shared) ~= "table" then
			return nil
		end
		return rawget(shared, "decompile") or rawget(shared, "disassemble")
	end, "shared")
	pickDecompiler(function()
		if type(global_container) ~= "table" then
			return nil
		end
		return global_container.decompile or global_container.disassemble
	end, "global_container")

	USSI.DecompileSource = decompileSource
	USSI.DecompileMode = decompileSource and "decompile" or "none"

	-- Solara при ошибке декомпиляции возвращает её текстом-комментарием
	-- ("On failure, returns the error as a comment"), а не nil/ошибкой.
	-- Такой вывод нельзя считать успешной декомпиляцией и тем более кэшировать.
	local function isDecompileErrorComment(text)
		if type(text) ~= "string" then
			return false
		end
		local trimmed = string.gsub(text, "^%s+", "")
		if string.sub(trimmed, 1, 2) ~= "--" then
			return false
		end
		local head = string.lower(string.sub(trimmed, 1, 300))
		local markers = {
			"your executor does not have a decompiler",
			"decompiler timed out",
			"decompiler wedged",
			"failed to decompile",
			"decompile failed",
			"decompilation failed",
			"unable to decompile",
			"could not decompile",
			"couldn't decompile",
			"cannot decompile",
			"failed to disassemble",
			"disassembly failed",
			"unsupported bytecode",
			"malformed bytecode",
			"invalid bytecode",
			"script is empty",
			"empty output",
		}
		for _, marker in markers do
			if string.find(head, marker, 1, true) then
				return true
			end
		end
		if not string.find(trimmed, "\n", 1, true) and #trimmed <= 180 then
			if
				string.find(head, "fail", 1, true)
				or string.find(head, "error", 1, true)
				or string.find(head, "unable", 1, true)
				or string.find(head, "cannot", 1, true)
				or string.find(head, "can't", 1, true)
				or string.find(head, "unsupported", 1, true)
				or string.find(head, "invalid", 1, true)
				or string.find(head, "malformed", 1, true)
				or string.find(head, "unknown", 1, true)
				or string.find(head, "not found", 1, true)
				or string.find(head, "nil", 1, true)
				or string.find(head, "empty", 1, true)
			then
				return true
			end
		end
		return false
	end

	local function isValidDecompiled(result)
		return type(result) == "string" and result ~= "" and not isDecompileErrorComment(result)
	end

	-- У части экзекуторов decompile принимает не Instance, а bytecode-строку
	-- (как в legacy-клиенте). Переключаемся на bytecode только если вызов с
	-- Instance упал именно на типе аргумента, чтобы не тратить лишние вызовы.
	local function looksLikeStringSignatureError(message)
		if type(message) ~= "string" then
			return false
		end
		local low = string.lower(message)
		return string.find(low, "string expected", 1, true) ~= nil
			or string.find(low, "expected string", 1, true) ~= nil
			or string.find(low, "expected str", 1, true) ~= nil
			or string.find(low, "string, got", 1, true) ~= nil
	end

	-- RbxDecomp: адаптивный bytecode-таймаут. Если getscriptbytecode подряд
	-- повисает (2 раза по BytecodeTimeout), временно перестаём его дёргать —
	-- декомпилируем без кэша, а не тратим секунды на каждый скрипт.
	local bytecodeSuspended = false
	local bytecodeTimeouts = 0
	local bytecodeProbeCount = 0

	if not OPTIONS.Decompile then
		USSI.DecompileMode = "disabled"
		ldecompile = function()
			return "-- Decompiling is disabled"
		end
	elseif decompileFn then
		local DECOMPILE_TIMEOUT_MSG = "Decompiler timed out"
		local decompileTimeout = OPTIONS.DecompileTimeout
		local decompileWedged = false
		local decompileTimeouts = 0
		local decompileWedgedCount = 0
		local wedgeSkipInterval = 1
		-- После 4 подряд таймаутов не выключаем декомпилятор навсегда: пробуем
		-- снова с полным таймаутом, сначала сразу (пропустив 0 скриптов), затем
		-- всё реже (интервал удваивается). Медленный, но живой декомпилятор
		-- восстанавливается на первой же пробе, а реально зависший почти не
		-- тратит время (число проб растёт логарифмически).
		local WEDGE_AFTER_TIMEOUTS = 4
		local WEDGE_MAX_SKIP_INTERVAL = 1024

		local function decompStats()
			local stats = USSI.DecompileStats
			if not stats then
				stats = {}
				USSI.DecompileStats = stats
			end
			stats.ok = stats.ok or 0
			stats.timeout = stats.timeout or 0
			stats.skipped = stats.skipped or 0
			stats.failed = stats.failed or 0
			stats.retries = stats.retries or 0
			stats.empty = stats.empty or 0
			stats.cache = stats.cache or 0
			stats.byte_fallback = stats.byte_fallback or 0
			stats.bytes = stats.bytes or 0
			stats.bytecode_nil = stats.bytecode_nil or 0
			stats.bytecode_timeout = stats.bytecode_timeout or 0
			stats.seconds = stats.seconds or 0
			stats.slow = stats.slow or 0
			stats.max_seconds = stats.max_seconds or 0
			return stats
		end
		local function recordFirstFailure(script, reason)
			local stats = decompStats()
			if stats.first_failure then
				return
			end
			local name = "?"
			pcall(function()
				name = script:GetFullName()
			end)
			local text = string.gsub(tostring(reason or "?"), "%s+", " ")
			if #text > 160 then
				text = string.sub(text, 1, 160) .. "..."
			end
			stats.first_failure = tostring(name) .. ": " .. text
		end
		-- Запоминаем, какая сигнатура сработала ("script" или "bytecode"),
		-- чтобы не пробовать вторую на каждом скрипте.
		local decompileArgMode
		local function runDecompTimeout(waitTime, ...)
			return makeTimeoutHandler(waitTime, decompileFn, DECOMPILE_TIMEOUT_MSG)(...)
		end
		local function tryOneDecompile(target, timeout)
			local ok, result = runDecompTimeout(timeout, target)
			if ok == nil and result == DECOMPILE_TIMEOUT_MSG then
				return nil, result
			end
			if not ok then
				return false, tostring(result or "error")
			end
			if isValidDecompiled(result) then
				return true, result
			end
			if type(result) == "string" and result ~= "" then
				return false, result
			end
			return false, "empty output"
		end
		-- decompile(script); на ошибке типа аргумента пробуем decompile(bytecode).
		local function attemptDecompile(script, bytecode, timeout)
			local hasBytecode = type(bytecode) == "string" and bytecode ~= ""
			if decompileArgMode == "bytecode" and hasBytecode then
				local ok, result = tryOneDecompile(bytecode, timeout)
				if ok == true then
					return true, result, "bytecode"
				end
				if ok == nil then
					return nil, result, "timeout"
				end
				if result == "empty output" then
					return false, result, "empty"
				end
				return false, result, "failed"
			end
			local ok, result = tryOneDecompile(script, timeout)
			if ok == true then
				if decompileArgMode ~= "bytecode" then
					decompileArgMode = "script"
				end
				return true, result, "script"
			end
			if ok == nil then
				return nil, result, "timeout"
			end
			if hasBytecode and decompileArgMode ~= "script" and looksLikeStringSignatureError(result) then
				local ok2, result2 = tryOneDecompile(bytecode, timeout)
				if ok2 == true then
					decompileArgMode = "bytecode"
					return true, result2, "bytecode"
				end
				if ok2 == nil then
					return nil, result2, "timeout"
				end
				return false, result2, "failed"
			end
			if result == "empty output" then
				return false, result, "empty"
			end
			return false, result, "failed"
		end
		local function decomp(script, bytecode)
			local stats = decompStats()
			if decompileWedged then
				decompileWedgedCount += 1
				if decompileWedgedCount < wedgeSkipInterval then
					stats.skipped += 1
					return false, "Decompiler wedged after timeout; script skipped"
				end
				decompileWedgedCount = 0
				local okP, resP, howP = attemptDecompile(script, bytecode, decompileTimeout)
				if okP == true then
					decompileWedged = false
					decompileTimeouts = 0
					wedgeSkipInterval = 1
					stats.ok += 1
					stats.bytes += #resP
					if howP == "bytecode" then
						stats.byte_fallback += 1
					end
					return true, resP
				end
				if okP == nil then
					stats.timeout += 1
				else
					stats.skipped += 1
				end
				wedgeSkipInterval = math.min(wedgeSkipInterval * 2, WEDGE_MAX_SKIP_INTERVAL)
				return false, "Decompiler wedged after timeout; script skipped"
			end
			local ok, result, how = attemptDecompile(script, bytecode, decompileTimeout)
			if ok == nil then
				stats.timeout += 1
				decompileTimeouts += 1
				if decompileTimeouts >= WEDGE_AFTER_TIMEOUTS then
					decompileWedged = true
					decompileWedgedCount = 0
					wedgeSkipInterval = 1
				end
				recordFirstFailure(script, "timeout")
				return false, DECOMPILE_TIMEOUT_MSG
			end
			if ok then
				decompileTimeouts = 0
				stats.ok += 1
				stats.bytes += #result
				if how == "bytecode" then
					stats.byte_fallback += 1
				end
				return true, result
			end
			-- Декомпилятор ответил (ошибка/пусто) — значит не залип.
			decompileTimeouts = 0
			if how == "empty" then
				-- Пустой ответ — один повтор (декомпилятор мог не успеть/словить сбой).
				stats.retries += 1
				local ok2, result2, how2 = attemptDecompile(script, bytecode, decompileTimeout)
				if ok2 == true then
					stats.ok += 1
					stats.bytes += #result2
					if how2 == "bytecode" then
						stats.byte_fallback += 1
					end
					return true, result2
				end
				if ok2 == nil then
					stats.timeout += 1
					decompileTimeouts += 1
					if decompileTimeouts >= WEDGE_AFTER_TIMEOUTS then
						decompileWedged = true
						decompileWedgedCount = 0
					end
					recordFirstFailure(script, "timeout")
					return false, DECOMPILE_TIMEOUT_MSG
				end
				if result2 and result2 ~= "empty output" then
					result = result2
					how = how2
				end
			end
			if result == "empty output" or how == "empty" then
				stats.empty += 1
				recordFirstFailure(script, "empty output")
				return false, "empty output"
			end
			stats.failed += 1
			recordFirstFailure(script, result)
			return false, result
		end

		USSI.ResetDecompilerState = function()
			decompileWedged = false
			decompileTimeouts = 0
			decompileWedgedCount = 0
			wedgeSkipInterval = 1
			bytecodeSuspended = false
			bytecodeTimeouts = 0
			bytecodeProbeCount = 0
		end
		ldecompile = function(script)
			local startedAt = os.clock and os.clock() or 0
			local function account(value)
				if startedAt > 0 then
					local dt = os.clock() - startedAt
					if dt < 0 then
						dt = 0
					end
					local stats = decompStats()
					stats.seconds += dt
					if dt >= 1 then
						stats.slow += 1
					end
					if dt > stats.max_seconds then
						stats.max_seconds = dt
					end
				end
				return value
			end

			local ProgressCallback = OPTIONS.ProgressCallback
			if type(ProgressCallback) == "function" then
				pcall(ProgressCallback, script)
			end

			local bytecode
			local cached
			if ScriptCache then
				if bytecodeSuspended then
					bytecodeProbeCount += 1
					if bytecodeProbeCount >= 16 then
						bytecodeProbeCount = 0
						bytecodeSuspended = false
					end
				end
				if not bytecodeSuspended then
					local s, bc = getbytecode(script)
					if s then
						if type(bc) == "string" and bc ~= "" then
							bytecode = bc
							bytecodeTimeouts = 0
							cached = ldeccache[bytecode]
						else
							-- Solara: getscriptbytecode возвращает nil, если байткод
							-- недоступен. Это НЕ значит, что скрипт пуст:
							-- decompile(script) всё ещё может сработать.
							decompStats().bytecode_nil += 1
						end
					else
						bytecodeTimeouts += 1
						decompStats().bytecode_timeout += 1
						if bytecodeTimeouts >= 2 then
							bytecodeSuspended = true
							bytecodeProbeCount = 0
						end
					end
				end
				if cached ~= nil then
					if isValidDecompiled(cached) then
						local stats = decompStats()
						stats.ok += 1
						stats.cache += 1
						stats.bytes += #cached
						if __DEBUG_MODE then
							__DEBUG_MODE("Found in Cache", script:GetFullName())
						end
						return account(cached)
					end
					-- Битый/пустой кэш (ошибка, таймаут, заглушка) — удаляем
					-- и декомпилируем заново.
					if bytecode then
						ldeccache[bytecode] = nil
					end
				end
				if DecompileJobless then
					return account("-- Not found in already decompiled ScriptCache")
				end
			elseif DecompileJobless then
				return account("-- Not found in already decompiled ScriptCache")
			end

			local ok, result = run_with_loading("Decompiling " .. script.Name, true, nil, decomp, script, bytecode)
			if not result then
				ok, result = false, "Empty Output"
			end

			local output
			if ok then
				result = string.gsub(result, "\0", "\\0") -- ? Some decompilers sadly output \0 which prevents files from opening
				output = result
			elseif result == "empty output" or result == "Empty Output" then
				output = "-- The Script is Empty"
			else
				output = "--[[ Failed to decompile. Reason:\n" .. tostring(result or "") .. "\n]]"
			end

			output = cleanDecompiledSource(output)

			-- Кэшируем только успешную декомпиляцию, иначе заглушки навсегда
			-- остаются в USSI.ScriptCache (он живёт в getgenv() между запусками).
			if ok and ScriptCache and bytecode then
				ldeccache[bytecode] = output
				if __DEBUG_MODE then
					__DEBUG_MODE("Cached", script:GetFullName())
				end
			end

			return account(output)
		end
	else
		ldecompile = function()
			return "-- Your Executor does NOT have a Decompiler"
		end
	end

	local RecoverScriptsFromAssets = OPTIONS.RecoverScriptsFromAssets
	local sourceAssetCache = {}
	local sourceAssetIds = {}
	local function nodeKey(instance)
		return instance.ClassName .. "\0" .. instance.Name
	end

	local function assetNodeTree(live)
		local node = { children = {} }
		if isLuaSourceContainer(live) then
			node.source = live.Source
		end
		for _, child in live:GetChildren() do
			local key = nodeKey(child)
			if node.children[key] ~= nil then
				node.children[key] = false -- Duplicate names can't be matched reliably to live instances.
			else
				node.children[key] = assetNodeTree(child)
			end
		end
		return node
	end

	local function sourceAssetIdFor(instance)
		local assetId = sourceAssetIds[instance]
		if assetId == nil then
			local result = instance.SourceAssetId
			assetId = result > 0 and result or false
			sourceAssetIds[instance] = assetId
		end
		return assetId or nil
	end

	local function loadTree(assetId)
		local ok, loaded =
			pcall(service.InsertService.LoadLocalAsset, service.InsertService, "rbxassetid://" .. assetId)
		if not (ok and loaded) then
			return false
		end
		local key = nodeKey(loaded)
		local root = assetNodeTree(loaded)
		loaded:Destroy()
		return { children = { [key] = root } }
	end

	local function sourceFromAsset(assetId, chain)
		local node = sourceAssetCache[assetId]
		if node == nil then
			node = loadTree(assetId)
			sourceAssetCache[assetId] = node
		end
		-- chain[#chain] is the asset owner; walk down to chain[1]
		for i = #chain, 1, -1 do
			if not node then
				return
			end
			node = node.children[nodeKey(chain[i])]
		end
		local source = node and node.source
		if source then
			return source, assetId
		end
	end
	local function sourceFor(instance, ldIgnoring)
		if ldIgnoring then
			return "-- Ignored"
		end
		local userSource = SourceCache and SourceCache[instance] -- * SourceCache option: user-supplied source wins over decompiling
		if userSource then
			return userSource
		end
		local value
		local linkedKey
		local recoveredAssetId
		local recoveredSource
		local linkedOk, linkedSourceRaw = pcall(index, instance, "LinkedSource") -- ! AuroraScript has Source but not LinkedSource
		if not linkedOk then
			linkedSourceRaw = ""
		end
		local hasLinkedSource = linkedSourceRaw ~= ""
		if hasLinkedSource then
			linkedKey = string.match(linkedSourceRaw, "%w+$") -- TODO: No sure if this pattern matches all possible cases. Example is: 'rbxassetid://0&hash=cd73dd2fe5e5013137231c227da3167e'
			if not linkedKey then -- * We print this anyway because very important
				warn("FAILED TO EXTRACT LINKEDSOURCE (OPEN A GITHUB ISSUE): ", instance:GetFullName(), linkedSourceRaw)
			end
		end
		local chain = { instance }
		local walk = RecoverScriptsFromAssets and instance
		while walk do
			local sourceAssetId = sourceAssetIdFor(walk)
			if sourceAssetId then
				recoveredSource, recoveredAssetId = sourceFromAsset(sourceAssetId, chain)
				if recoveredSource then
					break
				end
			end

			local parent = walk.Parent
			if not parent then
				break
			end
			chain[#chain + 1] = parent
			walk = parent
		end
		if recoveredAssetId and RecoveredScripts then
			table.insert(RecoveredScripts, instance:GetFullName())
		end

		-- RbxDecomp: ClassName вместо IsA (в Solara IsA для абстрактных классов
		-- возвращает true всем инстансам, и ModuleScript'ы могли уходить в
		-- "Server scripts cannot be saved"). RunContext читаем через pcall:
		-- если свойство/энум недоступны — пробуем декомпилировать, а не пропускаем.
		local className = instance.ClassName
		local skipServer = false
		if className == "LocalScript" or className == "Script" then
			local okCtx, ctxResult = pcall(function()
				if className == "LocalScript" then
					return instance.RunContext == Enum.RunContext.Server
				end
				local ctx = instance.RunContext
				return ctx ~= nil and ctx ~= Enum.RunContext.Client
			end)
			if okCtx then
				skipServer = ctxResult == true
			end
		end
		if skipServer then
			local stats = USSI.DecompileStats
			if type(stats) == "table" then
				stats.server_skipped = (stats.server_skipped or 0) + 1
			end
			if recoveredSource then
				value = recoveredSource
				recoveredSource = nil -- Emitted as the executable source instead of a comment block
			else
				value = "--[[\n\tFailed to save " .. tostring(instance.ClassName) .. ' "' .. tostring(instance.Name) .. '"\n\tServer scripts cannot be saved, because of Roblox\'s Filtering Enabled\n]]--'
			end
		else
			value = ldecompile(instance)
			if SaveBytecode then
				local output = SaveBytecode(instance)
				if output then
					value = output .. value
				end
			end
		end

		local assetSourceBlock = ""
		if recoveredSource then
			local level = 0
			for eqs in string.gmatch(recoveredSource, "%](=*)%]") do
				if #eqs >= level then
					level = #eqs + 1
				end
			end
			local eq = string.rep("=", level)
			assetSourceBlock = "--[" .. eq .. "[\n" .. recoveredSource .. "\n]" .. eq .. "]\n\n"
		end

		value = DECOMBLOX_HEADER .. "\n\n"
			.. (hasLinkedSource and "-- Original Source: https://assetdelivery.roblox.com/v1/asset/?" .. (linkedKey and string.find(
				linkedKey,
				"%a"
			) and "hash" or "id") .. "=" .. (linkedKey or linkedSourceRaw) .. "\n\n" or "")
			.. (recoveredAssetId and "-- Original SourceAssetId: https://assetdelivery.roblox.com/v1/asset/?id=" .. recoveredAssetId .. "\n\n" or "")
			.. (recoveredAssetId and "-- ! Source from the asset above; the game may have edited it since.\n\n" or "")
			.. assetSourceBlock
			.. cleanDecompiledSource(value)

		return value
	end

	local function replaceClassName(instance, InstanceName, ClassName)
		local InstanceOverride = InstancesOverrides[instance]

		if InstanceOverride then
			return InstanceOverride
		end

		if InstanceName ~= ClassName then -- TODO Compare against default instance instead (TouchTransmitter is called TouchInterest by default)
			InstanceOverride = { Properties = { Name = "[" .. ClassName .. "] " .. InstanceName } }
			InstancesOverrides[instance] = InstanceOverride
		end

		return InstanceOverride
	end

	local function isClassSerializable(className)
		local known = ClassSerializableCache[className]
		if known ~= nil then
			return known
		end

		local function getSerialized(name)
			return pcall(function()
				return service.ReflectionService:GetClass(name, REFLECTION_FILTER).Serialized -- ! Some execs (like Xeno) error on ReflectionService due to their ProxyService
			end)
		end

		if ReflectionUsable == nil then
			local ok, partSerialized = getSerialized("Part")
			ReflectionUsable = not RiskyServicesDisabled.Reflection and ok and partSerialized == true
		end

		local serializable = true
		if ReflectionUsable then
			local ok, serialized = getSerialized(className)
			serializable = not ok or serialized == true -- ? Serialized is either true or nil, NEVER false
		end

		ClassSerializableCache[className] = serializable
		return serializable
	end

	local function refIsInvalid(target, valueType)
		if not target then
			return false
		end
		local className = target.ClassName

		local fix = NotCreatableFixes[className] or nil
		if fix then
			if not SaveNotCreatableWillBeEnabled then
				return false -- collect drops these outright rather than remapping them
			end
		elseif not isClassSerializable(className) then
			-- collect remaps these no matter what SaveNotCreatable says
			fix = "Folder"
		end
		return fix ~= nil and (valueType ~= "Instance" and valueType ~= fix)
	end

	local function nilIsValid(category, optional)
		return optional ~= nil or category == "Class"
	end

	local function filterPropVal(result, property, category, optional) -- ? raw == nil thanks to SerializedDefaultAttributes; "can't get value" - due to WriteOnly tag;  "Invalid value for enum " - "StreamingPauseMode" (old games probably) Roexec
		if result == nil then
			return not nilIsValid(category, optional)
		end
		if result == "can't get value" then
			return true
		end

		if type(result) ~= "string" or #result > 256 then
			return false
		end
		if category == "Enum" then
			return true
		end
		local needle = property.ErrNeedle
		if not needle then
			needle = "Unable to get property " .. property.Name
			property.ErrNeedle = needle
		end
		return string_find(result, needle) ~= nil
	end

	local GHPDatatypeState = {}
	local GHPShadowed = true -- true when ghp returns the shadowed (parent) property value instead of the shadow

	local function ghpDatatypeAllowed(valueType)
		local state = GHPDatatypeState[valueType]
		if state ~= nil then
			return state
		end

		local persisted = GHP[valueType]
		if persisted == "ok" then
			state = true
		elseif persisted == "failed" or persisted == "crashed" then
			state = false
		else
			local text
			if StatusText then
				text = StatusText.Text
				StatusText.Text = "GHP test. Crash = rerun script few times"
			end
			ensureTextRendered()

			GHP[valueType] = "crashed" -- * treated as crashed until the upcoming read reports back; if this state ever reaches the save file it means the game died mid-read (or was closed before it finished)
			saveExecState()
			if StatusText then
				StatusText.Text = text
			end
			state = true
		end

		GHPDatatypeState[valueType] = state
		return state
	end

	local function ghpDatatypeReport(valueType, ok)
		local wantState = ok and "ok" or "failed"
		if GHP[valueType] == wantState then
			return
		end
		GHP[valueType] = wantState
		GHPDatatypeState[valueType] = ok
		saveExecState()
	end

	-- v26.6.0 Optimized shield: скрытые на время сохранения GUI-свойства
	-- (Enabled) читаются в дамп в исходном виде, чтобы скрытие не портило файл.
	local HiddenPropertyRestore = {}

	local function readProperty(instance, property)
		local PropertyName, ValueType, CanRead, Special =
			property.Name, property.ValueType, property.CanRead, property.Special

		local hiddenForInstance = HiddenPropertyRestore[instance]
		if hiddenForInstance ~= nil and hiddenForInstance[PropertyName] ~= nil then
			return anonymize(hiddenForInstance[PropertyName], ValueType)
		end

		-- Hot path
		if
			Anonymizers == nil
			and InstancesOverrides[instance] == nil
			and CanRead == true
			and not Special
			and not (ValueType == "ProtectedString" and PropertyName == "Source")
		then
			return instance[PropertyName]
		end

		local raw = __BREAK

		local InstanceOverride = InstancesOverrides[instance]
		if InstanceOverride then
			local PropertiesOverride = InstanceOverride.Properties
			if PropertiesOverride then
				local PropertyOverride = PropertiesOverride[PropertyName]
				if PropertyOverride ~= nil then
					return anonymize(PropertyOverride, ValueType)
				end
			end
		end

		if ValueType == "ProtectedString" and PropertyName == "Source" and isLuaSourceContainer(instance) then
			return sourceFor(instance, decompileIgnoreMap[instance])
		end

		local Category, Optional = property.Category, property.Optional

		if CanRead ~= false then
			local GHPKey = (Category == "Enum" or Category == "Class") and Category or ValueType

			if Special then
				if property.Shadows and GHPShadowed then
					property.CanRead = false
				elseif gethiddenproperty and ghpDatatypeAllowed(GHPKey) then
					local ok, result = pcall(gethiddenproperty, instance, PropertyName)
					if ok then
						raw = result
					end

					local filtered = filterPropVal(raw, property, Category, Optional)
					local realFailure = filtered and not (result == nil and nilIsValid(Category, Optional))

					ghpDatatypeReport(GHPKey, ok and not realFailure)

					if filtered then
						if realFailure then
							if __DEBUG_MODE then
								__DEBUG_MODE("Filtered", PropertyName)
							end
							property.CanRead = false
						end
						raw = __BREAK
					end
				end
			elseif CanRead then
				raw = instance[PropertyName]
			else
				local ok, result = pcall(index, instance, PropertyName)
				if ok then
					raw = result
				elseif not (property.Shadows and GHPShadowed) and gethiddenproperty and ghpDatatypeAllowed(GHPKey) then
					ok, result = pcall(gethiddenproperty, instance, PropertyName)
					ghpDatatypeReport(GHPKey, ok and not filterPropVal(result, property, Category, Optional))
					if ok then
						raw = result
						property.Special = true
					end
				end

				property.CanRead = ok

				if not ok or filterPropVal(raw, property, Category, Optional) then
					raw = __BREAK
				end
			end

			-- Engine blob drops InstanceHandles, so rebuild it with our referents (binary only).
			-- Handle-only sets still read back as a 4-byte header, so only "" means no attributes.
			if
				property.Name == "AttributesSerialize"
				and attributeRefsInline
				and raw ~= __BREAK
				and type(raw) == "string"
				and #raw > 0
			then
				local attrs = instance:GetAttributes()

				for _, value in attrs do
					if typeof(value) == "InstanceHandle" then
						raw = buildAttributeBlob(attrs)
						break
					end
				end
			end

			if raw ~= __BREAK then
				return anonymize(raw, ValueType)
			end
		end

		-- Fallback chain

		local GHPFFailed, Fallback = property.GHPFFailed, property.Fallback
		if GHPFFailed and not Fallback then
			return __BREAK
		end

		if not GHPFFailed then
			local ok, result
			if gethiddenproperty_fallback then
				ok, result = pcall(gethiddenproperty_fallback, instance, PropertyName)
			end
			if result == nil and not nilIsValid(Category, Optional) then
				ok = nil
			end
			if ok then
				return anonymize(result, ValueType)
			end
			GHPFFailed = true
			property.GHPFFailed = true
		end

		if GHPFFailed and Fallback then
			local ok, result = pcall(Fallback, instance)
			if ok then
				return anonymize(result, ValueType)
			end
			property.Fallback = nil
			if __DEBUG_MODE then
				__DEBUG_MODE("Fix Failed", PropertyName, result)
			end
		end

		return __BREAK
	end

	local function GetInheritedProps(className)
		local cached = inheritedProperties[className]
		if cached then
			return cached
		end

		local prop_list = {}
		local layer = ClassList[className]
		while layer do
			local layer_props = layer.Properties
			table.move(layer_props, 1, #layer_props, #prop_list + 1, prop_list)

			layer = ClassList[layer.Superclass]
		end
		inheritedProperties[className] = prop_list
		return prop_list
	end

	-- Three class names per instance, all distinct in purpose:
	--   tag       -- written as the class name (XML). May be an unknown class.
	--   class     -- the resolved, instantiable class (binary INST). Never unknown.
	--   propClass -- whose property list to read (union rewrite points elsewhere)
	local function collect(roots)
		local ctx = {
			entries = {},
			classList = {},
			ordered = {},
			refs = {},
			instCount = 0,
			instTypeCount = 0,
		}

		local entries, classList = ctx.entries, ctx.classList
		local ordered, refs = ctx.ordered, ctx.refs

		attributeRefsInline = OPTIONS.Binary

		attributeRefOfHandle = function(handle)
			return refs[handle:Get()]
		end

		local deferred = {}

		local function recur(instance, parent, ldIgnore, depth, anchor)
			if entries[instance] then
				return -- already collected via another root
			end

			yieldIfDue()

			local override = InstancesOverrides[instance]
			local tagOverride = override and override.__ClassName
			local virtual = override and override.__Virtual

			local class = virtual or instance.ClassName
			local name = virtual and override.Properties.Name or instance.Name
			local unknownTag, propClass, skipEntirely

			local own = DecompileIgnore[instance]
			if own == nil then
				local byClass = DecompileIgnore[class]
				if byClass ~= nil then
					own = byClass == true or byClass[name]
				end
			end
			if own == true then
				ldIgnore = true
			elseif own == false then
				ldIgnore = "self"
			end
			if ldIgnore then
				decompileIgnoreMap[instance] = true
			end

			if not tagOverride then
				if IgnoreNotArchivable and not instance.Archivable then
					return
				end

				skipEntirely = IgnoreList[instance]
				if skipEntirely then
					return
				end

				local onIgnoredList = IgnoreList[class]
				if onIgnoredList == false then
					skipEntirely = false -- keep this instance, skip its descendants
				elseif onIgnoredList and (onIgnoredList == true or onIgnoredList[name]) then
					return
				end

				local fix = NotCreatableFixes[class]

				if fix then
					if not SaveNotCreatable then
						return -- They won't show up in Studio anyway (Enable SaveNotCreatable if you wish to bypass this)
					end
					class, override = fix, replaceClassName(instance, name, class)
					if class == "Folder" then
						propClass = "Instance"
					end
				elseif TreatUnionsAsParts and instance:IsA("PartOperation") then
					class, override = "Part", replaceClassName(instance, name, class)
					propClass = "BasePart"
				elseif not isClassSerializable(class) then
					class, override, propClass = "Folder", replaceClassName(instance, name, class), "Instance"
					HasAutoRemaps = true
				elseif not ClassList[class] then
					if __DEBUG_MODE then
						__DEBUG_MODE("Class not Found", class)
					end
					unknownTag, class, propClass = class, "Folder", "Instance"
				end
			elseif tagOverride == "Folder" then
				propClass = "Instance"
			end

			local e = {
				tag = unknownTag or tagOverride or class,

				class = tagOverride or class,
				propClass = propClass or class,
				override = override,
				-- Skip the property pass: nothing on these is worth reading.
				-- Virtual nodes aren't instances at all, and NilInstancesFixes
				-- containers are freshly-made holders. Their children are read
				-- normally, as are NotCreatableFixes instances -- those are real,
				-- with real tags and attributes.
				propsOnly = virtual ~= nil or (override and override.__Synthetic),
				virtual = virtual ~= nil,
				-- Single source of truth for the tree: XML nests via children,
				-- binary's PRNT reads this. The prune edits both together.
				parent = parent,
			}
			entries[instance] = e

			refs[instance] = ctx.instCount
			ctx.instCount += 1

			local bucket = e.tag
			if e.propsOnly then
				bucket ..= "\0" .. e.propClass .. "\0propsOnly"
			elseif e.propClass ~= bucket then
				bucket ..= "\0" .. e.propClass
			end
			local list = classList[bucket]
			if not list then
				list = {}
				classList[bucket] = list
				ctx.instTypeCount += 1
			end
			list[#list + 1] = instance

			local kids
			if skipEntirely ~= false then
				local children = (override and override.__Children) or (not virtual and instance:GetChildren())

				kids = table.create(#children)
				for _, child in children do
					local childIgnore = ldIgnore == true and true or nil
					if depth >= MaxDepth then
						deferred[#deferred + 1] = { child, anchor or instance, childIgnore }
					else
						recur(child, instance, childIgnore, depth + 1)
						if entries[child] then
							kids[#kids + 1] = child
						end
					end
				end
			end
			e.children = kids or {}
			ordered[#ordered + 1] = instance
		end

		local function drainDeferred()
			local i = 1
			while i <= #deferred do
				local child, target, ignore = table.unpack(deferred[i])
				recur(child, target, ignore, MaxDepth + 1, target)
				if entries[child] then
					local kids = entries[target].children
					kids[#kids + 1] = child
					if FlattenedInfo and child.Parent ~= target then
						FlattenedInfo[target] = true
					end
				end
				i += 1
			end
			table.clear(deferred)
		end

		local roots_kept = table.create(#roots)
		for _, root in roots do
			recur(root, nil, nil, 1)
			drainDeferred()
			if entries[root] then
				roots_kept[#roots_kept + 1] = root
			end
		end
		ctx.roots = roots_kept

		return ctx
	end

	local pendingExtras = {}

	local function register_extra(name, instanceOrTable, saveProps, customClassName, source)
		customClassName = customClassName or "Folder"
		local properties = { Name = name, Source = source }
		local extra = { customClassName = customClassName, properties = properties }

		if instanceOrTable and saveProps and type(instanceOrTable) ~= "table" then
			local existing = InstancesOverrides[instanceOrTable]
			if existing then
				existing.__ClassName = customClassName
				existing.Properties = properties
			else
				InstancesOverrides[instanceOrTable] = {
					__ClassName = customClassName,
					Properties = properties,
				}
			end
			extra.roots = { instanceOrTable }
		else
			local children
			if instanceOrTable then
				children = type(instanceOrTable) == "table" and instanceOrTable or instanceOrTable:GetChildren()
			end
			local node = {}
			InstancesOverrides[node] = {
				__ClassName = customClassName,
				__Virtual = customClassName,
				__Children = children or {},
				Properties = properties,
			}
			extra.roots = { node }
		end

		pendingExtras[#pendingExtras + 1] = extra
		return extra
	end

	local function emitBinary(ctx)
		local function readAll(objs, prop)
			local n = #objs
			local vals = table.create(n)

			for i = 1, n do
				yieldIfDue()
				local raw = readProperty(objs[i], prop)
				if raw == __BREAK then
					return nil, i
				end
				vals[i] = raw
			end

			return vals
		end

		local function buildChunk(name, chunkBuf, compress)
			local uncompressedLen = chunkBuf.len
			local head = buffer.create(16)
			buffer.writestring(head, 0, name)

			if compress then
				local dataStr = compress(chunkBuf:tostring())
				if dataStr and #dataStr < uncompressedLen then
					buffer.writeu32(head, 4, #dataStr)
					buffer.writeu32(head, 8, uncompressedLen)
					return { buf = head, len = 16, str = dataStr }
				end
			end

			-- compressedLength and reserved remain zero in the fresh header.
			buffer.writeu32(head, 8, uncompressedLen)

			return {
				buf = head,
				len = 16,
				tailBuf = chunkBuf.buf,
				tailLen = uncompressedLen,
			}
		end

		local compress = CompressionMode == "zstd"
				and function(raw)
					return zstdcompress(raw, CompressionLevel)
				end
			or CompressionMode == "lz4" and lz4compress
			or nil

		local entries, classList = ctx.entries, ctx.classList
		local refs, ordered = ctx.refs, ctx.ordered
		local instCount, instTypeCount = ctx.instCount, ctx.instTypeCount

		-- Chunk assembly

		local chunks, propChunks = {}, {}

		local lastStatus = 0

		local function emit(chunk)
			chunks[#chunks + 1] = chunk
			totalsize += chunk.len + (chunk.str and #chunk.str or chunk.tailLen or 0)

			if StatusText then
				local now = os.clock()
				if now - lastStatus > 1 then
					lastStatus = now
					StatusText.Text = "Saving.. Size: " .. get_size_format()
					yieldFrame()
				end
			end
		end

		do
			local header = buffer.create(32)
			buffer.writestring(header, 0, "\60\114\111\98\108\111\120\33\137\255\13\10\26\10\0\0") -- magic
			buffer.writei32(header, 16, instTypeCount)
			buffer.writei32(header, 20, instCount)
			emit({ buf = header, len = 32 }) -- reserved tail remains zero
		end

		if IsModel then
			local metaBuf = StreamBuffer.new(64)
			metaBuf:writeu32(1)
			metaBuf:writeLenString("ExplicitAutoJoints")
			metaBuf:writeLenString("true")
			emit(buildChunk("META", metaBuf, compress))
		end

		-- Reserve SSTR's slot: it must precede the INST/PROP chunks that
		-- reference it, but its contents aren't known until they're encoded.
		local sstrSlot = #chunks + 1

		-- Index 0 is reserved as the null/empty entry: unreadable or genuinely
		-- empty values serialize as index 0 rather than allocating a pool slot.
		local sharedStringCtx = { count = 0, order = {}, hashes = {} }

		local classId = 0
		local deferredBuckets

		local function encode_class_bucket(objs)
			local n = #objs
			local entry = entries[objs[1]]

			local class = entry.class

			local instBuf = StreamBuffer.new(64 + 4 * n)
			instBuf:writeu32(classId)
			instBuf:writeLenString(class)
			local classInfo = ClassList[class]

			local isService = classInfo and classInfo.Service
			instBuf:writeu8(isService and 1 or 0)
			instBuf:writeu32(n)

			writeRefPlane(instBuf, n, instBuf:allocRegion(4 * n), function(i)
				return refs[objs[i]]
			end)

			if isService then
				local o = instBuf:allocRegion(n)
				buffer.fill(instBuf.buf, o, 1, n)
			end

			emit(buildChunk("INST", instBuf, compress))

			-- PROP chunks
			local skipProps = IgnorePropertiesOfNotScriptsOnScriptsMode
				and not entry.propsOnly
				and not isLuaSourceContainer(objs[1])

			if entry.propsOnly then
				for propName in entry.override.Properties do
					local isSource = propName == "Source"
					local buf = StreamBuffer.new(64 + n * 16)
					buf:writeu32(classId)
					buf:writeLenString(propName)
					buf:writeu8(isSource and Type_Ids.ProtectedString or Type_Ids.string)

					for i = 1, n do
						local value = entries[objs[i]].override.Properties[propName]
						if type(value) == "function" then
							value = value() -- Deferred Source (README): resolved at encode time
						end
						buf:writeLenString(value or "")
					end

					local chunk = buildChunk("PROP", buf, not isSource and compress or nil) -- ! Assumes README is the only one that uses .Source, expect anything that does to be uncompressed
					propChunks[#propChunks + 1] = chunk
					totalsize += chunk.len + (chunk.str and #chunk.str or chunk.tailLen or 0)
				end
			elseif not skipProps then
				for _, prop in GetInheritedProps(entry.propClass) do
					local propName = prop.Name
					if IgnoreProperties[propName] then
						continue
					end

					local valueType = prop.ValueType

					if SharedBinaryStrings and valueType == "BinaryString" then
						valueType = "SharedString"
					end

					local binaryType = valueType
					local refCtxArg = nil

					if prop.Category == "Enum" then
						binaryType = "Enum"
					elseif prop.Category == "Class" then
						binaryType = "Referent"
						refCtxArg = refs
					elseif binaryType == "Content" then
						refCtxArg = refs
					end

					local encoder = Binary_Encoders[binaryType]
					local typeId = Type_Ids[binaryType]
					if typeId == Type_Ids.SharedString then
						refCtxArg = sharedStringCtx
					end

					local vals, failedAt = readAll(objs, prop)
					if not vals then
						if __DEBUG_MODE then
							__DEBUG_MODE("PROP dropped", class, propName, "n=" .. #objs, "failed at " .. failedAt)
						end
						continue
					end

					if encoder and typeId then
						if (SaveNotCreatableWillBeEnabled or HasAutoRemaps) and prop.Category == "Class" then
							for i = 1, n do
								if refIsInvalid(vals[i], valueType) then
									vals[i] = nil
								end
							end
						end

						local propBuf = StreamBuffer.new(128 + #objs * 4)
						propBuf:writeu32(classId)
						propBuf:writeLenString(propName)
						propBuf:writeu8(typeId)

						encoder(propBuf, vals, #objs, refCtxArg)
						local chunk = buildChunk("PROP", propBuf, compress)
						propChunks[#propChunks + 1] = chunk
						totalsize += chunk.len + (chunk.str and #chunk.str or chunk.tailLen or 0)
					else
						warn("UNSUPPORTED BINARY TYPE (OPEN A GITHUB ISSUE): ", propName, binaryType)
					end
				end
			end

			classId += 1
		end

		for _, objs in classList do
			if entries[objs[1]].deferLast then
				deferredBuckets = deferredBuckets or {}
				table.insert(deferredBuckets, objs)
			else
				encode_class_bucket(objs)
			end
		end

		if deferredBuckets then
			for _, objs in deferredBuckets do
				encode_class_bucket(objs)
			end
		end

		-- SSTR must land before the INST/PROP chunks it's referenced from, so it
		-- goes into the reserved slot rather than at the current end.
		if sharedStringCtx.count > 0 then
			local sstrBuf = StreamBuffer.new(64 + sharedStringCtx.count * 32)
			sstrBuf:allocRegion(4) -- version 0 in fresh zeroed capacity
			sstrBuf:writeu32(sharedStringCtx.count)
			for i = 1, sharedStringCtx.count do
				sstrBuf:allocRegion(16) -- Fresh StreamBuffer capacity is already zeroed.
				sstrBuf:writeLenString(sharedStringCtx.order[i])
			end
			local chunk = buildChunk("SSTR", sstrBuf, compress)
			table.insert(chunks, sstrSlot, chunk)

			totalsize += chunk.len + (chunk.str and #chunk.str or chunk.tailLen or 0)
		end

		if #propChunks > 0 then
			table.move(propChunks, 1, #propChunks, #chunks + 1, chunks)
		end

		-- PRNT chunk: two interleaved i32 zigzag-delta planes (object ref, parent ref)
		do
			local prntBuf = StreamBuffer.new(16 + instCount * 8)
			prntBuf:allocRegion(1) -- version 0 in fresh zeroed capacity
			prntBuf:writeu32(instCount)

			local objBase = prntBuf:allocRegion(4 * instCount)
			local parBase = prntBuf:allocRegion(4 * instCount)

			writeRefPlane(prntBuf, instCount, objBase, function(i)
				return refs[ordered[i]]
			end)
			writeRefPlane(prntBuf, instCount, parBase, function(i)
				local par = entries[ordered[i]].parent
				return (par and refs[par]) or -1
			end)

			emit(buildChunk("PRNT", prntBuf, compress))
		end

		-- END chunk: fixed, never compressed.
		do
			local endBuf = StreamBuffer.new(16)
			endBuf:writestring("</roblox>")
			emit(buildChunk("END\0", endBuf, nil))
		end

		-- Preserve one output string per logical chunk without concatenating
		-- temporary strings. Each chunk gets one exact allocation and copy pass.
		local out = table.create(#chunks)
		for i, c in chunks do
			local payloadLen = c.str and #c.str or c.tailLen or 0
			if payloadLen == 0 then
				out[i] = buffer.readstring(c.buf, 0, c.len)
				continue
			end

			local chunkBuf = buffer.create(c.len + payloadLen)
			buffer.copy(chunkBuf, 0, c.buf, 0, c.len)
			if c.str then
				buffer.writestring(chunkBuf, c.len, c.str)
			else
				buffer.copy(chunkBuf, c.len, c.tailBuf, 0, payloadLen)
			end
			out[i] = buffer.tostring(chunkBuf)
		end

		return out
	end

	local function emitXML(ctx)
		local chunks = table.create(1)
		local savebuffer, savebuffer_size = {}, 1
		local header = '<roblox version="4">'
		local refs = ctx.refs

		local function ReturnProperty(tag, propertyName, value)
			return "<" .. tag .. ' name="' .. propertyName .. '">' .. value .. "</" .. tag .. ">"
		end

		local function ReturnValueAndTag(raw, valueType, encoder)
			local value, tag = (encoder or XML_Encoders[valueType])(raw)
			return value, tag or valueType
		end

		local function ReturnItem(className, instance)
			return '<Item class="' .. className .. '" referent="' .. refs[instance] .. '"><Properties>' -- TODO: Ideally this shouldn't return <Properties> as well as the line below to close it IF  IgnorePropertiesOfNotScriptsOnScriptsMode is Enabled OR If all properties are default (reduces file size by at least 1.4%)
		end

		local function save_cache()
			local savestr = table.concat(savebuffer)

			local savestr_len = #savestr
			totalsize += savestr_len

			table.insert(chunks, savestr)

			table.clear(savebuffer)
			savebuffer_size = 1

			if StatusText then
				StatusText.Text = "Saving.. Size: " .. get_size_format()
			end

			yieldFrame()
		end

		local function save_hierarchy(hierarchy, ctx)
			local entries = ctx.entries

			for _, instance in hierarchy do
				local entry = entries[instance]
				if not entry then
					continue -- filtered out by collect
				end

				savebuffer[savebuffer_size] = ReturnItem(entry.tag, instance)
				savebuffer_size += 1

				if entry.propsOnly then
					for propName, value in entry.override.Properties do
						if type(value) == "function" then
							value = value() -- Deferred Source (README): resolved at encode time
						end
						if value ~= nil then
							if propName == "Source" then
								savebuffer[savebuffer_size] =
									ReturnProperty("ProtectedString", propName, XML_Encoders.ProtectedString(value))
							else
								savebuffer[savebuffer_size] =
									ReturnProperty("string", propName, XML_Encoders.string(value))
							end
							savebuffer_size += 1
						end
					end
				elseif not (IgnorePropertiesOfNotScriptsOnScriptsMode and not isLuaSourceContainer(instance)) then
					local default_instance, new_def_inst

					if IgnoreDefaultProperties then
						default_instance = defaultInstances[entry.class]
						if not default_instance then
							local Class = ClassList[entry.class]
							if not Class.NotCreatable then
								local ok, result = pcall(Instance.new, entry.class) -- ! pcall is needed for level 3 execs (for example TestService); EXCEPTION NOTED ABOVE (irrelevant)
								if ok then
									new_def_inst = result
									default_instance = {}
									defaultInstances[entry.class] = default_instance
								else
									Class.NotCreatable = true
									if __DEBUG_MODE then
										__DEBUG_MODE("Failed to create default Instance", entry.class, result)
									end
								end
							elseif __DEBUG_MODE then
								__DEBUG_MODE("Unable to create default Instance (NotCreatable)", entry.class)
							end
						end
					end
					for _, Property in GetInheritedProps(entry.propClass) do
						local PropertyName = Property.Name

						if IgnoreProperties[PropertyName] then
							continue
						end

						local ValueType = Property.ValueType

						local Category, Optional = Property.Category, Property.Optional
						local raw

						raw = readProperty(instance, Property)
						if raw == __BREAK then
							continue
						end

						if
							default_instance
							and Property.CanRead
							and not Property.Special
							and ValueType ~= "ProtectedString"
						then
							if new_def_inst then
								default_instance[PropertyName] = index(new_def_inst, PropertyName)
							end
							if default_instance[PropertyName] == raw then
								continue
							end
						end

						-- XML keeps instance references out of the blob: the engine writes
						-- one sibling <Ref> per instance attribute, named __attrRef_<name>.
						if PropertyName == "AttributesSerialize" and raw ~= "" then
							for name, value in instance:GetAttributes() do
								if typeof(value) == "InstanceHandle" then
									local ref = attributeRefOfHandle(value)

									if ref ~= nil then
										savebuffer[savebuffer_size] = ReturnProperty("Ref", "__attrRef_" .. name, ref)
										savebuffer_size += 1
									end
								end
							end
						end

						if SharedBinaryStrings and ValueType == "BinaryString" then
							ValueType = "SharedString"
						end

						local tag, value
						if Category == "Class" then
							tag = "Ref"
							if raw and refs[raw] ~= nil and not refIsInvalid(raw, ValueType) then
								value = refs[raw]
							else
								value = "null"
							end
						elseif Category == "Enum" then
							value, tag = XML_Encoders.EnumItem(raw)
						else
							local encoder = XML_Encoders[ValueType]

							if encoder then
								value, tag = ReturnValueAndTag(raw, ValueType, encoder)
							elseif Optional then
								encoder = XML_Encoders[Optional]
								if encoder then
									if raw == nil then
										continue
									end
									value, tag = ReturnValueAndTag(raw, ValueType, encoder)
								end
							end
						end

						if tag then
							savebuffer[savebuffer_size] = ReturnProperty(tag, PropertyName, value)
							savebuffer_size += 1
						else
							warn("UNSUPPORTED XML TYPE (OPEN A GITHUB ISSUE): ", PropertyName, ValueType)
						end
					end
				end

				savebuffer[savebuffer_size] = "</Properties>"
				savebuffer_size += 1

				if SaveCacheInterval < savebuffer_size then
					save_cache()
				end

				local children = entry.children
				if #children ~= 0 then
					save_hierarchy(children, ctx)
				end

				savebuffer[savebuffer_size] = "</Item>"
				savebuffer_size += 1
			end
		end

		if IsModel then
			header ..= '<Meta name="ExplicitAutoJoints">true</Meta>'
		end

		savebuffer[savebuffer_size] = header
		savebuffer_size += 1

		save_hierarchy(ctx.mainRoots, ctx)

		for _, extra in pendingExtras do
			save_hierarchy(extra.collectedRoots, ctx)
		end

		do
			local tmp = { "<SharedStrings>" }
			for value, id in sharedStrings do
				table.insert(tmp, '<SharedString md5="' .. id .. '">' .. value .. "</SharedString>")
			end

			if 1 < #tmp then
				savebuffer[savebuffer_size] = table.concat(tmp)
				savebuffer_size += 1
				savebuffer[savebuffer_size] = "</SharedStrings>"
				savebuffer_size += 1
			end
		end

		savebuffer[savebuffer_size] = "</roblox>"
		savebuffer_size += 1
		save_cache()
		return chunks
	end

	local function save_game()
		SaveNotCreatable = SaveNotCreatable
			or IsolateLocalPlayer
			or IsolatePlayers
			or (NilInstances and global_container.getnilinstances) and true
			or false
		SaveNotCreatableWillBeEnabled = SaveNotCreatable

		-- Register extras BEFORE collecting: they set InstancesOverrides, which
		-- collect reads to decide tag/class/saveSpecific.
		if IsolateLocalPlayer or IsolateLocalPlayerCharacter then
			local LocalPlayer = service.Players.LocalPlayer
			if LocalPlayer then
				if IsolateLocalPlayer then
					register_extra("LocalPlayer", LocalPlayer, true)
				end
				if IsolateLocalPlayerCharacter then
					local Character = LocalPlayer.Character
					if Character then
						register_extra("LocalPlayer Character", Character, true, "Model")
					end
				end
			end
		end

		if IsolateStarterPlayer then
			register_extra("StarterPlayer", service.StarterPlayer)
		end

		if IsolatePlayers then
			register_extra("Players", service.Players)
		end

		if NilInstances and global_container.getnilinstances then
			local nil_instances, nil_instances_size = {}, 1

			local NilInstancesFixes = OPTIONS.NilInstancesFixes

			for _, instance in global_container.getnilinstances() do
				if
					instance:IsA("ServiceProvider")
					or OPTIONS.RemovePackageLinks and instance.ClassName == "PackageLink"
				then -- ? game, UserSettings & GlobalSettings roots; their services (e.g. UserGameSettings) can't be parented elsewhere
					instance = nil
				else
					local ClassName = instance.ClassName

					local Fix = NilInstancesFixes[ClassName]
					if Fix == nil then
						for class_name, inheritedFix in NilInstancesFixes do
							if instance:IsA(class_name) then
								Fix = inheritedFix
								break
							end
						end
					end

					if Fix then
						instance = Fix(instance, InstancesOverrides)
					end

					local Class = ClassList[ClassName]
					if Class then
						if Class.Service then -- For CSGDictionaryService, NonReplicatedCSGDictionaryService, LogService, ProximityPromptService, TestService & more
							-- instance.Parent = game
							instance = nil
						end
					end
				end
				if instance then
					nil_instances[nil_instances_size] = instance
					nil_instances_size += 1
				end
			end
			register_extra("Nil Instances", nil_instances)
		end

		local ELAPSED_PLACEHOLDER = "@@ELAPSED" .. string.gsub(service.HttpService:GenerateGUID(false), "-", "") .. "@@"
		local ELAPSED_WIDTH = "%-" .. #ELAPSED_PLACEHOLDER .. "s"

		local function stampElapsed(chunks, seconds)
			local repl = string.format(ELAPSED_WIDTH, string.format("%.6f seconds", seconds))
			if #repl ~= #ELAPSED_PLACEHOLDER then
				return
			end
			for i, chunk in chunks do
				local at = string.find(chunk, ELAPSED_PLACEHOLDER, 1, true)
				if at then
					chunks[i] = string.sub(chunk, 1, at - 1) .. repl .. string.sub(chunk, at + #ELAPSED_PLACEHOLDER)
					return
				end
			end
		end

		local readmeExtra
		if OPTIONS.ReadMe then
			local readmeTaskId = tostring(OPTIONS.ReadMeTaskId or "")
			local readmeDate = tostring(OPTIONS.ReadMeDate or "")
			-- v26.6.0: README — это Script с новым содержимым DecomBlox
			-- (credit, discord, version, place id, task id, date).
			readmeExtra = register_extra("README", nil, nil, "Script", function()
				return buildReadmeContent(readmeTaskId, readmeDate)
			end)

			-- v26.6.0: SS/README [Script] и SSS/README [Script] — виртуальные дочерние
			-- Script'ы внутри ServerStorage и ServerScriptService с пояснением, почему
			-- серверные контейнеры не сохраняются (FilteringEnabled).
			local function addServiceReadme(serviceName, sourceText)
				local okSvc, svc = pcall(function()
					return game:FindService(serviceName)
				end)
				if not okSvc or not svc then
					return nil
				end

				local existing = InstancesOverrides[svc]
				local children = {}
				if existing and type(existing.__Children) == "table" then
					for _, child in existing.__Children do
						children[#children + 1] = child
					end
				else
					local okKids, realKids = pcall(function()
						return svc:GetChildren()
					end)
					if okKids and type(realKids) == "table" then
						for _, child in realKids do
							children[#children + 1] = child
						end
					end
				end

				local node = {}
				InstancesOverrides[node] = {
					__ClassName = "Script",
					__Virtual = "Script",
					__Children = {},
					Properties = { Name = "README", Source = sourceText },
				}
				children[#children + 1] = node

				if existing then
					existing.__Children = children
				else
					InstancesOverrides[svc] = { __Children = children }
				end

				-- Гарантируем, что сервис попадёт в сохраняемое дерево (в scripts/optimized
				-- режимах его может не быть в ToSaveList, хотя child должен быть виден).
				if not Object and type(ToSaveList) == "table" then
					local present = false
					for _, item in ToSaveList do
						if item == svc then
							present = true
							break
						end
					end
					if not present then
						ToSaveList[#ToSaveList + 1] = svc
					end
				end
				return node
			end

			addServiceReadme("ServerStorage", "// Cannot save ServerStorage due to Roblox's FilteringEnabled")
			addServiceReadme("ServerScriptService", "// Cannot save ServerScriptService due to Roblox's FilteringEnabled")
		end

		-- One collect over the main roots plus every extra's roots.
		local allRoots = table.clone(ToSaveList)
		for _, extra in pendingExtras do
			for _, root in extra.roots do
				allRoots[#allRoots + 1] = root
			end
		end

		local ctx = collect(allRoots)

		-- collect filtered and deduped; recover each extra's surviving roots.
		for _, extra in pendingExtras do
			local src = extra.roots
			local kept = table.create(#src)
			for _, root in src do
				if ctx.entries[root] then
					kept[#kept + 1] = root
				end
			end
			extra.collectedRoots = kept
		end

		if readmeExtra then
			local readmeEntry = ctx.entries[readmeExtra.roots[1]]
			if readmeEntry then
				readmeEntry.deferLast = true -- emitBinary encodes this bucket after all others
			end
		end

		-- Detach claimed subtrees. Mutates ctx, so it has to run before
		-- the dispatch rather than inside either emitter.
		local claimed = {}
		for _, extra in pendingExtras do
			for _, root in extra.collectedRoots do
				claimed[root] = true
				local rootEntry = ctx.entries[root]
				local isVirtual = rootEntry and rootEntry.virtual
				local toDetach = isVirtual and table.clone(rootEntry.children) or { root }

				for _, node in toDetach do
					local e = ctx.entries[node]
					local old = e.parent and ctx.entries[e.parent]

					-- Nil-instance containers have no prior parent, and a
					-- virtual wrapper is already the parent of its own
					-- children -- detaching there would strip the list they
					-- belong in.
					if e.parent ~= root then
						if old then
							local kids = old.children
							for i = #kids, 1, -1 do
								if kids[i] == node then
									table.remove(kids, i)
									break
								end
							end
						end
						e.parent = isVirtual and root or nil
					end
				end
			end
		end

		local mainRoots = table.create(#ctx.roots)
		for _, root in ctx.roots do
			if not claimed[root] then
				mainRoots[#mainRoots + 1] = root
			end
		end
		ctx.mainRoots = mainRoots

		if not IsModel and OPTIONS.RepairCameraType then
			local cam = service.Workspace.CurrentCamera
			if cam and ctx.entries[cam] then
				local ok, camType = pcall(index, cam, "CameraType")
				if ok and camType and camType ~= Enum.CameraType.Custom then
					local ov = InstancesOverrides[cam]
					if not ov then
						ov = { Properties = {} }
						InstancesOverrides[cam] = ov
					elseif not ov.Properties then
						ov.Properties = {}
					end
					ov.Properties.CameraType = Enum.CameraType.Custom
					if ChangesMade then
						table.insert(ChangesMade, "Changed CameraType to Custom (Was: " .. camType.Name .. ")")
					end
				end
			end
		end

		local chunks = OPTIONS.Binary and emitBinary(ctx) or emitXML(ctx)

		attributeRefOfHandle = nil

		if OPTIONS.ReadMe then
			stampElapsed(chunks, os.clock() - elapse_t)
		end

		if CopyToClipboard then
			setrbxclipboard(table.concat(chunks))
		elseif Callback then
			Callback(table.concat(chunks), chunks)
		elseif OPTIONS.AlternativeWritefile and appendfile then
			-- Batch chunks into ~4MB appends: sizes come from #chunk, so nothing
			-- is joined until a batch actually flushes. A whole-file concat would
			-- overflow on large places.
			local SEGMENT_SIZE = 4145728
			local batch, batchSize, written = {}, 0, 0

			local function flush()
				if batchSize == 0 then
					return
				end
				written += batchSize
				run_with_loading(
					"Writing to File " .. math.round(written / totalsize * 100) .. "%",
					nil,
					false,
					appendfile,
					placename,
					table.concat(batch)
				)
				table.clear(batch)
				batchSize = 0
				task.wait()
			end

			writefile(placename, "")

			for _, chunk in chunks do
				if #chunk >= SEGMENT_SIZE then
					flush()
					local offset = 1
					while offset <= #chunk do
						appendfile(placename, string.sub(chunk, offset, offset + SEGMENT_SIZE - 1))
						offset += SEGMENT_SIZE
						task.wait()
					end
					written += #chunk
				else
					batch[#batch + 1] = chunk
					batchSize += #chunk
					if batchSize >= SEGMENT_SIZE then
						flush()
					end
				end
			end

			flush()
		elseif writefile then
			run_with_loading(
				"Writing " .. get_size_format() .. " to File",
				nil,
				true,
				writefile,
				placename,
				table.concat(chunks)
			)
		end
	end

	-- v26.6.0 USSI rework: Optimized-режим — белый экран на весь экран и скрытие
	-- GUI (StarterGui.* / LocalPlayer.PlayerGui.*) на время сохранения.
	-- Скрытие StarterGui не портит дамп: исходные Enabled читаются через HiddenPropertyRestore.
	local OptimizedShieldState = nil
	local function setupOptimizedShield()
		if OPTIONS.mode ~= "optimized" or OptimizedShieldState then
			return
		end
		local state = { restore = {}, coreStates = {}, gui = nil }
		OptimizedShieldState = state

		local function hideGuiTree(container, persist)
			if not container then
				return
			end
			local list = { container }
			local okDesc, descendants = pcall(function()
				return container:GetDescendants()
			end)
			if okDesc and descendants then
				for _, inst in descendants do
					list[#list + 1] = inst
				end
			end
			for _, inst in list do
				local okEnabled, enabled = pcall(function()
					return inst.Enabled
				end)
				if okEnabled and type(enabled) == "boolean" and enabled then
					local okSet = pcall(function()
						inst.Enabled = false
					end)
					if okSet then
						if persist then
							local restoreMap = HiddenPropertyRestore[inst]
							if not restoreMap then
								restoreMap = {}
								HiddenPropertyRestore[inst] = restoreMap
							end
							restoreMap.Enabled = enabled
						end
						state.restore[#state.restore + 1] = { inst = inst, enabled = enabled, persist = persist }
					end
				end
			end
		end

		hideGuiTree(service.StarterGui, true)
		local LocalPlayer = service.Players and service.Players.LocalPlayer
		if LocalPlayer then
			local playerGui = LocalPlayer:FindFirstChildOfClass("PlayerGui") or LocalPlayer:FindFirstChild("PlayerGui")
			hideGuiTree(playerGui, false)
		end

		pcall(function()
			for _, coreType in Enum.CoreGuiType:GetEnumItems() do
				local okGet, wasEnabled = pcall(function()
					return service.StarterGui:GetCoreGuiEnabled(coreType)
				end)
				state.coreStates[#state.coreStates + 1] = {
					item = coreType,
					enabled = (not okGet) or wasEnabled ~= false,
				}
				service.StarterGui:SetCoreGuiEnabled(coreType, false)
			end
		end)

		local okShield, shield = pcall(function()
			local screen = Instance.new("ScreenGui")
			screen.Name = "DecomBloxOptimizedShield"
			screen.IgnoreGuiInset = true
			screen.ResetOnSpawn = false
			screen.DisplayOrder = 2147483647
			local frame = Instance.new("Frame")
			frame.Name = "WhiteScreen"
			frame.Size = UDim2.new(1, 0, 1, 0)
			frame.Position = UDim2.new(0, 0, 0, 0)
			frame.BackgroundColor3 = Color3.new(1, 1, 1)
			frame.BackgroundTransparency = 0
			frame.BorderSizePixel = 0
			frame.ZIndex = 2147483647
			frame.Parent = screen
			local parent = nil
			local okHui, hui = pcall(function()
				if typeof(gethui) == "function" then
					return gethui()
				end
				return nil
			end)
			if okHui and hui then
				parent = hui
			else
				parent = service.CoreGui
			end
			screen.Parent = parent
			return screen
		end)
		if okShield then
			state.gui = shield
		end
	end

	local function teardownOptimizedShield()
		local state = OptimizedShieldState
		if not state then
			return
		end
		OptimizedShieldState = nil
		if state.gui then
			pcall(function()
				state.gui:Destroy()
			end)
		end
		for i = #state.restore, 1, -1 do
			local entry = state.restore[i]
			pcall(function()
				entry.inst.Enabled = entry.enabled
			end)
			if entry.persist then
				local restoreMap = HiddenPropertyRestore[entry.inst]
				if restoreMap then
					restoreMap.Enabled = nil
				end
			end
		end
		for _, coreState in state.coreStates do
			pcall(function()
				service.StarterGui:SetCoreGuiEnabled(coreState.item, coreState.enabled)
			end)
		end
	end

	local Connections = {}
	local function Connect(event, func)
		table.insert(Connections, event:Connect(func))
	end
	local function Cleanup(aborted)
		for _, connection in Connections do
			connection:Disconnect()
		end
		teardownOptimizedShield()
		USSI.SavedFiles[placename] = nil
		if aborted then
			if OPTIONS.BoostFPS then
				pcall(service.RunService.Set3dRenderingEnabled, service.RunService, true)
			end
			if USSI.StatusGui then
				USSI.StatusGui:Destroy()
				USSI.StatusGui = nil
			end
		end
	end
	setupOptimizedShield()
	do
		local Players = service.Players

		if IgnoreList.Model ~= true then
			local function ignoreCharacter(player)
				Connect(player.CharacterAdded, function(character)
					IgnoreList[character] = true
				end)

				local Character = player.Character
				if Character then
					IgnoreList[Character] = true
				end
			end

			if not OPTIONS.SavePlayerCharacters then
				Connect(Players.PlayerAdded, function(player)
					ignoreCharacter(player)
				end)

				for _, player in Players:GetPlayers() do
					ignoreCharacter(player)
				end
			else
				IgnoreNotArchivable = false
			end
		end
	end

	if OPTIONS.SafeMode and SaveInstanceOptions_valid["KillAllScripts"] == nil then
		OPTIONS.KillAllScripts = true
	end

	if OPTIONS.KillAllScripts and not USSI.KillAllScripts then
		USSI.KillAllScripts = true
		-- * partial credits @centerepic
		game:GetService("ScriptContext"):SetTimeout(math.clamp(SaveCacheInterval * 0.000047, 20, 30))

		local self = coroutine.running()
		do
			local islclosure = islclosure
			local isexecutorclosure = isexecutorclosure or checkclosure or isourclosure
			local hookfunction = EXECUTOR_NAME ~= "Volt" and hookfunction

			local done = {}
			local function filterNkill(f)
				if not f then
					return
				end

				for _, v in table.clone(f()) do
					if not done[v] then
						done[v] = true

						local _type = type(v)
						if _type == "thread" then
							if v ~= self then
								pcall(coroutine.close, v)
							end
						elseif _type == "function" then
							if
								(not islclosure or islclosure(v))
								and (not isexecutorclosure or not isexecutorclosure(v))
							then
								if hookfunction then
									pcall(hookfunction, v, coroutine.yield)
								end
							end
						end
					end
				end
			end

			filterNkill(debug and debug.getregistry or getreg or getregistry)
			filterNkill(getallthreads)
			filterNkill(getgc)
		end
	end

	if IsolateStarterPlayer then
		IgnoreList.StarterPlayer = false
	end

	if not IsolatePlayers and SaveInstanceOptions_valid.SaveNotCreatable == nil then
		IgnoreList.Player = true
	end

	if OPTIONS.ShowStatus then
		do
			local Exists = USSI.StatusGui
			if Exists then
				Exists:Destroy()
			end
		end

		local StatusGui = Instance.new("ScreenGui")

		USSI.StatusGui = StatusGui

		StatusGui.DisplayOrder = 2e9
		pcall(function() -- ? Compatibility with level 2
			StatusGui.OnTopOfCoreBlur = true
		end)

		StatusText = Instance.new("TextLabel")

		StatusText.Text = "Saving..."

		StatusText.BackgroundTransparency = 1
		StatusText.Font = Enum.Font.Code
		StatusText.AnchorPoint = Vector2.new(1)
		StatusText.Position = UDim2.new(1)
		StatusText.Size = UDim2.new(0.3, 0, 0, 20)

		StatusText.TextColor3 = Color3.new(1, 1, 1)
		StatusText.TextScaled = true
		StatusText.TextStrokeTransparency = 0.7
		StatusText.TextXAlignment = Enum.TextXAlignment.Right
		StatusText.TextYAlignment = Enum.TextYAlignment.Top

		StatusText.Parent = StatusGui

		local function randomString()
			local length = math.random(10, 20)
			local randomarray = table.create(length)
			for i = 1, length do
				randomarray[i] = string.char(math.random(32, 126))
			end
			return table.concat(randomarray)
		end

		if global_container.gethui then
			StatusGui.Name = randomString()
			StatusGui.Parent = global_container.gethui()
		else
			if global_container.protectgui then
				StatusGui.Name = randomString()
				global_container.protectgui(StatusGui)
				StatusGui.Parent = game:GetService("CoreGui")
			else
				local RobloxGui = game:GetService("CoreGui"):FindFirstChild("RobloxGui")
				if RobloxGui then
					StatusGui.Parent = RobloxGui
				else
					StatusGui.Name = randomString()
					StatusGui.Parent = game:GetService("CoreGui")
				end
			end
		end
	end
	local kickSnapshot = USSI.KickSnapshot
	if not kickSnapshot then
		kickSnapshot = {}
		USSI.KickSnapshot = kickSnapshot
	end

	local function snapshotKick(LocalPlayer)
		local cached = kickSnapshot[LocalPlayer]

		if not cached then
			cached = { [LocalPlayer] = LocalPlayer:GetChildren() }

			local ps = LocalPlayer:FindFirstChildOfClass("PlayerScripts")
			local function walk(inst)
				local kids = inst:GetChildren()
				cached[inst] = kids
				for _, child in kids do
					walk(child)
				end
			end
			if ps then
				walk(ps)
			end

			kickSnapshot[LocalPlayer] = cached
		end

		for inst, kids in cached do
			InstancesOverrides[inst] = { __Children = kids }
		end
	end

	if OPTIONS.SafeMode then
		task.spawn(function()
			local LocalPlayer = GetLocalPlayer()

			snapshotKick(LocalPlayer)

			local msg =
				"[SAVEINSTANCE SAFEMODE]\nSaving..\nDo NOT leave\nLVL7 Executor RECOMMENDED for more SAFETY\nTo Disable this: SafeMode=false (Less Protection)"
			local function Kick()
				LocalPlayer:Kick(msg)
			end

			Kick()
			pcall(function()
				Connect(service.GuiService.ErrorMessageChanged, function()
					if service.GuiService:GetErrorMessage() ~= msg then
						Kick()
					end
				end)
			end)
			ensureTextRendered()
		end)

		if SaveInstanceOptions_valid["BoostFPS"] == nil then
			OPTIONS.BoostFPS = true
		end
	end

	local function childrenOf(instance)
		local override = InstancesOverrides[instance]
		return override and override.__Children or instance:GetChildren()
	end
	if OPTIONS.IgnoreDefaultPlayerScripts then
		local default_scripts = arrayToDict({
			ModuleScript = { "PlayerModule" },
			LocalScript = {
				"BubbleChat",
				"ChatScript",
				"PlayerScriptsLoader",
				"RbxCharacterSounds",
			},
		}, true)

		local function ignorePath(path)
			if path then
				for _, child in childrenOf(path) do
					local class_match = default_scripts[child.ClassName]
					if class_match and class_match[child.Name] then
						DecompileIgnore[child] = true
					end
					ignorePath(child)
				end
			end
		end

		ignorePath(service.StarterPlayer)

		local LocalPlayer = service.Players.LocalPlayer
		if LocalPlayer then
			for _, child in childrenOf(LocalPlayer) do
				if child:IsA("PlayerScripts") then
					ignorePath(child)
					break
				end
			end
		end
	end

	if OPTIONS.BoostFPS then
		pcall(function()
			service.RunService:Set3dRenderingEnabled(false)
		end)
	end

	if OPTIONS.AntiIdle then
		local Idled = GetLocalPlayer().Idled
		Connect(Idled, function()
			service.VirtualInputManager:SendMouseWheelEvent(
				service.UserInputService:GetMouseLocation().X,
				service.UserInputService:GetMouseLocation().Y,
				true,
				game
			)
		end)
	end

	local RiskyOption = OPTIONS.RiskyServicesDisabled
	RiskyServicesDisabled = type(RiskyOption) == "table" and table.clone(RiskyOption)
	if not gethiddenproperty and SaveInstanceOptions_valid.RiskyServicesDisabled == nil then
		RiskyServicesDisabled.UGC = false
	end
	gethiddenproperty_fallback = nil
	if not RiskyServicesDisabled.UGC then
		gethiddenproperty_fallback = function(instance, propertyName)
			return service.UGCValidationService:GetPropertyValue(instance, propertyName)
		end
	end

	if not ClassList then -- means first run
		do -- * Load Region of Déjà Vu
			if gethiddenproperty then
				local ard = Instance.new("AnimationRigData")

				local GHP_SELF_CHECKS = {
					{
						key = "boolean",
						fatal = true,
						test = function()
							-- Xeno uses UGC and returns 0
							return type(gethiddenproperty(game, "ForceR15")) == "boolean"
						end,
					},
					{
						key = "Enum",
						test = function()
							local r = gethiddenproperty(workspace, "StreamOutBehavior")
							return r == nil or typeof(r) == "EnumItem"
						end,
					},
					{
						key = "Color3uint8",
						retest = true,
						test = function()
							local terrain = workspace.Terrain
							return gethiddenproperty(terrain, "Color3uint8") == terrain.Color
						end,
					},
					{
						key = "int64",
						retest = true,
						test = function()
							return gethiddenproperty(ard, "SourceAssetId") == ard.SourceAssetId
						end,
					},
					{
						key = "string",
						test = function()
							local desc = Instance.new("HumanoidDescription")
							desc:SetEmotes({ Hello = { 3576686446 } })
							return type(gethiddenproperty(desc, "EmotesDataInternal")) == "string"
						end,
					},
					{
						key = "BinaryString",
						retest = true,
						test = function()
							ard:SetAttribute("test", "test")
							return gethiddenproperty(ard, "AttributesSerialize") == "\1\0\0\0\4\0\0\0test\2\4\0\0\0test"
						end,
					},
					{
						key = "SharedString",
						test = function()
							ard:AddTag("\1test\2\4test")
							return gethiddenproperty(ard, "Tags") == "\1test\2\4test"
						end,
					},
					{
						key = "NetAssetRef",
						retest = true,
						test = function()
							if gethiddenproperty(Instance.new("MeshPart"), "SolidMeshHolder") ~= "" then
								return false
							end
							local p1, p2 = Instance.new("Part"), Instance.new("Part")
							p2.CFrame = CFrame.new(1, 0, 0)
							local u = service.GeometryService:UnionAsync(p1, { p2 })[1]
							p1:Destroy()
							p2:Destroy()
							local s = gethiddenproperty(u, "SolidMeshHolder")
							u:Destroy()
							return type(s) == "string"
								and #s >= 14
								and buffer.readu32(buffer.fromstring(s), 2) == #s - 14
						end,
					},
					{
						dep = "BinaryString",
						test = function()
							ard.Parent = Instance.new("Folder")
							local ok, r = pcall(gethiddenproperty, ard, "parent")
							GHPShadowed = ok and r ~= nil and type(r) ~= "string"
							return not GHPShadowed
						end,
					},
					{
						key = "OptionalCoordinateFrame",
						test = function()
							local m = Instance.new("Model")
							local cf = CFrame.new(1, 2, 3)
							m.WorldPivot = cf
							return gethiddenproperty(m, "WorldPivotData") == cf
						end,
					},
				}

				local statusShown
				for _, check in GHP_SELF_CHECKS do
					local key = check.key
					if key then
						local state = GHP[key]
						if state == "crashed" then
							if check.fatal then
								gethiddenproperty = nil
								break
							end
							continue
						elseif state and check.fatal and state ~= "ok" then
							gethiddenproperty = nil
							break
						elseif state and not check.retest then
							continue
						end
					end

					if check.dep and GHP[check.dep] == "crashed" then
						continue
					end

					if key then
						GHP[key] = "crashed"
						saveExecState()
					end

					if StatusText and not statusShown then
						statusShown = true
						StatusText.Text = "GHP test. Crash = rerun script few times"
						ensureTextRendered()
					end
					local ok, passed = pcall(check.test)
					passed = ok and passed
					if key then
						ghpDatatypeReport(key, passed)
					end
					if not passed and check.fatal then
						gethiddenproperty = nil
						break
					end
				end
			end

			if not gethiddenproperty and SaveInstanceOptions_valid.RiskyServicesDisabled == nil then
				RiskyServicesDisabled.UGC = false
				gethiddenproperty_fallback = function(instance, propertyName)
					-- * This helps in reading: Vector3int16, OptionalCoordinateFrame DataTypes. It also acts as an almost entire fallback for gethiddenproperty in case it is missing
					return service.UGCValidationService:GetPropertyValue(instance, propertyName) -- TODO Sadly there's no way to tell whether value is actually nil or the function just couldn't read it (always returns nil for "Class" category properties)
					-- TODO `category ~= "Class"` causes WeldConstraint Part1Internal to be read as nil and not get unfiltered. Currently, there are no properties of category "Class" that match the following: NotScriptable, can be read with gethiddenproperty_fallback accurately (it always outputs nil for "Class" category, making that check useless anyway) & don't have a NotScriptableFix.
				end
			end

			do
				if
					not bit32.byteswap
					or not (function()
						local o, r = pcall(bit32.byteswap, 2712847316)
						if not o then
							return -- It might be disabled on some builds
						end
						return r == 3569595041
					end)()
				then -- Because Fluxus is missing byteswap
					-- https://github.com/luau-lang/rfcs/blob/master/docs/function-bit32-byteswap.md
					local b32 = table.clone(bit32)

					b32.byteswap = function(n)
						return bit32.bor(
							bit32.lshift(n, 24),
							bit32.band(bit32.lshift(n, 8), 0xFF0000),
							bit32.band(bit32.rshift(n, 8), 0xFF00),
							bit32.rshift(n, 24)
						)
					end
					if table.isfrozen(bit32) then
						b32 = table.freeze(b32)
					end
					GLOBAL_ENV.bit32 = b32
				end
			end

			local function benchmark(funcs, iters, ...)
				local ranking = table.create(3)
				for i, f in funcs do
					local start = os.clock()
					for _ = 1, iters do
						f(...)
					end
					ranking[i] = { t = os.clock() - start, f = f }
				end
				table.sort(ranking, function(a, b)
					return a.t < b.t
				end)
				return ranking[1].f
			end

			local function pickFastestBy(label, candidates, works, iters, benchInput, ...)
				local valid = {}
				for _, f in candidates do
					if f then
						local ok, good = pcall(works, f)
						if ok and good then
							valid[#valid + 1] = f
						end
					end
				end

				if #valid == 0 then
					-- warn(label .. " not found")
					return nil
				elseif #valid == 1 then
					return valid[1]
				end
				return benchmark(valid, iters, benchInput, ...)
			end

			-- Credits @daily3014 & @XoifaiI
			local rbxcrypt_encode, rbxcrypt_decode
			pcall(function()
				local fn = loadstring(
					game:HttpGet(
						"https://raw.githubusercontent.com/daily3014/rbx-algorithms/refs/heads/main/src/Encoding/Base64.luau",
						true
					),
					"Base64"
				)
				local rbxcrypt_b64 = runWithFlatEnv(fn)
				local enc = rbxcrypt_b64.Encode
				rbxcrypt_encode = function(raw)
					return buffer.tostring(enc(buffer.fromstring(raw)))
				end
				local dec = rbxcrypt_b64.Decode
				rbxcrypt_decode = function(raw)
					return buffer.tostring(dec(buffer.fromstring(raw)))
				end
			end)

			local es_encode, es_decode, es_zstdcompress
			if not RiskyServicesDisabled.Encoding then
				local EncodingService = game:GetService("EncodingService")

				es_encode = function(raw)
					return buffer.tostring(EncodingService:Base64Encode(buffer.fromstring(raw)))
				end
				es_decode = function(raw)
					return buffer.tostring(EncodingService:Base64Decode(buffer.fromstring(raw)))
				end

				local ZSTD_ALGO_ENUM = Enum.CompressionAlgorithm.Zstd
				es_zstdcompress = function(raw, level)
					return buffer.tostring(
						EncodingService:CompressBuffer(buffer.fromstring(raw), ZSTD_ALGO_ENUM, level)
					)
				end
			end

			local BASE64_TEST = string.rep("\1\0\0\0\1\2\3\4\5\6\7", 50)

			local function b64EncWorks(f)
				return f("\1\0\0\0\1") == "AQAAAAE="
			end

			base64encode = pickFastestBy(
				"base64encode",
				{ base64encode, rbxcrypt_encode, es_encode },
				b64EncWorks,
				50,
				BASE64_TEST
			)

			if not base64encode then
				Cleanup(true)
				return error("saveinstance: base64encode not found", 2)
			end

			local function b64DecWorks(f)
				return f("AQAAAAE=") == "\1\0\0\0\1"
			end

			base64decode = pickFastestBy(
				"base64decode",
				{ base64decode, rbxcrypt_decode, es_decode },
				b64DecWorks,
				50,
				base64encode(BASE64_TEST)
			)

			local HttpService = service.HttpService

			local function http_zstdcompress(input)
				local ok, encoded = pcall(HttpService.JSONEncode, HttpService, buffer.fromstring(input)) -- pcall due to ~100mb limit
				if not ok then
					return nil
				end

				local keyStart = string_find(encoded, '"zbase64"')
				if not keyStart then
					return nil
				end

				local valueStart = string_find(encoded, '"', keyStart + 9)
				if not valueStart then
					return nil
				end

				local valueEnd = string_find(encoded, '"', valueStart + 1)
				if not valueEnd then
					return nil
				end

				local b64 = string.sub(encoded, valueStart + 1, valueEnd - 1)

				return base64decode(b64)
			end

			local COMPRESS_TEST
			do
				local n = 4000
				local planes = table.create(4)
				for p = 1, 4 do
					local bytes = table.create(n)
					for i = 1, n do
						bytes[i] = p <= 2 and (i % 3) or ((i * 2654435761) % 256)
					end
					planes[p] = string.char(table.unpack(bytes, 1, math.min(n, 7997)))
				end
				COMPRESS_TEST = table.concat(planes)
			end

			local function zstdWorks(f)
				local out = f(COMPRESS_TEST)
				return type(out) == "string" and #out > 4 and string.sub(out, 1, 4) == "\40\181\47\253"
			end

			zstdcompress = pickFastestBy(
				"zstdcompress",
				{ zstdcompress, http_zstdcompress, es_zstdcompress },
				zstdWorks,
				10,
				COMPRESS_TEST
			)

			-- Credits @daily3014
			local rbxalgo_lz4_compress
			pcall(function()
				local fn = loadstring(
					game:HttpGet(
						"https://raw.githubusercontent.com/daily3014/rbx-algorithms/refs/heads/main/src/Compression/LZ4.luau",
						true
					),
					"LZ4"
				)
				local lz4 = runWithFlatEnv(fn, true)
				local compressBlock = lz4.CompressBlock
				rbxalgo_lz4_compress = function(raw)
					return buffer.tostring(compressBlock(raw))
				end
			end)

			local LZ4_PROBE = "\1\2\3\4\5\6\7\8"

			local function lz4Works(f)
				local out = f(LZ4_PROBE)
				return type(out) == "string"
					and #out == #LZ4_PROBE + 1
					and string.byte(out, 1) == #LZ4_PROBE * 16
					and string.sub(out, 2) == LZ4_PROBE
			end
			lz4compress =
				pickFastestBy("lz4compress", { lz4compress, rbxalgo_lz4_compress }, lz4Works, 10, COMPRESS_TEST)
		end

		do
			local ok, result = pcall(FetchAPI)
			if ok then
				ClassList = result
			else
				Cleanup(true)
				return error("saveinstance: failed to load the API Dump: " .. tostring(result), 2)
			end
		end
	end
	local old_gethiddenproperty
	if OPTIONS.IgnoreSpecialProperties and gethiddenproperty then
		old_gethiddenproperty = gethiddenproperty
		gethiddenproperty = nil
	end

	elapse_t = os.clock()

	local ok, err = xpcall(save_game, function(err)
		return debug.traceback(err)
	end)

	if OPTIONS.BoostFPS then
		pcall(function()
			local max = 5
			task.delay(
				math.clamp(max - (os.clock() - elapse_t), 0, max),
				pcall,
				service.GuiService.ClearError,
				service.GuiService
			)
			service.RunService:Set3dRenderingEnabled(true)
		end)
	end

	if old_gethiddenproperty then
		gethiddenproperty = old_gethiddenproperty
	end

	Cleanup()

	if ok and not (CopyToClipboard or Callback) and isfile and not isfile(placename) then
		ok = false
		err = "saveinstance: the output file was not created: " .. placename
	end

	elapse_t = os.clock() - elapse_t
	local Log10 = math.log10(elapse_t)
	local ExtraTime = 10

	if not ok then
		warn("Error found while saving:")
		warn(err)
	end
	if StatusText then
		task.spawn(function()
			if ok then
				StatusText.Text = string.format("Saved! Time %.3f seconds; Size %s", elapse_t, get_size_format())
				StatusText.TextColor3 = Color3.new(0, 1)
				task.wait(Log10 * 2 + ExtraTime)
			else
				if LoadingThread then
					task.cancel(LoadingThread)
					LoadingThread = nil
				end
				StatusText.Text = "Failed! Check F9 console for more info"
				StatusText.TextColor3 = Color3.new(1)
				task.wait(Log10 + ExtraTime)
			end
			StatusText:Destroy()
		end)
	end

	if not ok then
		return error(err, 2)
	end

	if OPTIONS.ShutdownWhenDone then
		task.wait(Log10 * 2 + ExtraTime)
		game:Shutdown()
	end

	if not (CopyToClipboard or Callback) then
		return placename
	end
end

return synsaveinstance
]====]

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
	HUD:log("UssiPlus v" .. CLIENT_VERSION .. " | timeout " .. (cfg.OffTimeout and "off" or (tostring(cfg.DecompileTimeout) .. "s")), "title")
	if not cfg.Hud then
		warn("[UssiPlus] HUD disabled (Hud = false)")
	end

	local startedAt = os.clock()
	local okMain, resultPath, resultInfo = pcall(function()
		-- 1. Fetch and patch USSI core
		HUD:log("Fetching USSI core...", "info")
		local sourceLabel = nil
		local fetchErrors = {}
		local candidates = {}
		local urls = { cfg.UssiURL, cfg.UssiBackupURL }
		for i = 1, #urls do
			local url = urls[i]
			if type(url) == "string" and url ~= "" then
				local body, err = httpGetText(url)
				if body and isLikelyUssiSource(body) then
					candidates[#candidates + 1] = { source = body, label = url }
				else
					fetchErrors[#fetchErrors + 1] = tostring(url) .. " (" .. tostring(err or "invalid USSI source") .. ")"
				end
			end
		end
		if type(FALLBACK_USSI_SOURCE) == "string" and isLikelyUssiSource(FALLBACK_USSI_SOURCE) then
			candidates[#candidates + 1] = { source = FALLBACK_USSI_SOURCE, label = "embedded" }
		end
		if cfg.UseUssiCache then
			local cached = readFileSafe(cfg.UssiCacheFile)
			if cached and isLikelyUssiSource(cached) then
				candidates[#candidates + 1] = { source = cached, label = "cache" }
			end
		end
		if #candidates == 0 then
			error("Unable to load USSI core: " .. table.concat(fetchErrors, "; "))
		end

		local ussiSource = nil
		local synsaveinstance = nil
		local initErrors = {}
		for i = 1, #candidates do
			local candidate = candidates[i]
			local patchedSource, patchInfo = patchUssiSource(candidate.source)
			if patchedSource then
				local ussiChunk, compileErr = loadstring(patchedSource, "UssiPlusUSSI")
				if ussiChunk then
					local okInit, runnerOrErr = pcall(ussiChunk)
					if okInit and type(runnerOrErr) == "function" then
						ussiSource = candidate.source
						sourceLabel = candidate.label
						synsaveinstance = runnerOrErr
						break
					end
					initErrors[#initErrors + 1] = tostring(candidate.label) .. " (init: " .. tostring(runnerOrErr) .. ")"
				else
					initErrors[#initErrors + 1] = tostring(candidate.label) .. " (compile: " .. tostring(compileErr) .. ")"
				end
			else
				initErrors[#initErrors + 1] = tostring(candidate.label) .. " (patch: " .. tostring(patchInfo) .. ")"
			end
		end
		if not ussiSource then
			local allErrors = {}
			for i = 1, #fetchErrors do
				allErrors[#allErrors + 1] = fetchErrors[i]
			end
			for i = 1, #initErrors do
				allErrors[#allErrors + 1] = initErrors[i]
			end
			error("Unable to load USSI core: " .. table.concat(allErrors, "; "))
		end
		if sourceLabel == "embedded" then
			HUD:log("USSI loaded from embedded fallback", "cache")
		elseif sourceLabel == "cache" then
			HUD:log("USSI loaded from local cache", "cache")
		end
		if sourceLabel ~= "cache" and sourceLabel ~= "embedded" and cfg.UseUssiCache then
			local cacheDir = string.match(cfg.UssiCacheFile, "^(.*)/[^/]+$")
			if cacheDir and cacheDir ~= "" then
				ensureFolder(cacheDir)
			end
			if writeFileSafe(cfg.UssiCacheFile, ussiSource) then
				HUD:log("USSI cached: " .. cfg.UssiCacheFile, "cache")
			end
		end
		local sourceKind = "network"
		if sourceLabel == "cache" then
			sourceKind = "cache"
		elseif sourceLabel == "embedded" then
			sourceKind = "embedded"
		end
		HUD:log("USSI core ready (" .. sourceKind .. ")", "ok")
		HUD:setStage("load", "done")

		-- 2. Index game objects, scripts and assets
		HUD:setStage("index", "active")
		HUD:setStatus("Indexing game objects...")
		local index = indexGame(cfg, HUD, norm)
		local scriptsTotal = index.scriptsTotal
		HUD:setScriptProgress(0, scriptsTotal)
		HUD:setAssetIndexed(#index.assets)
		HUD:setStage("index", "done")
		HUD:log(string.format("Indexed %d objects | %d scripts | %d assets", index.instances, scriptsTotal, #index.assets), "ok")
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
		HUD:log(string.format("Saved in %s | %s", formatDuration(saveElapsed), sizeLabel), "ok")
		HUD:log(string.format("OK %d | cache %d | timeout %d | failed %d", finalStats.ok, finalStats.cache, finalStats.timeout, finalStats.failed), "info")

		-- 4. Assets: manifest + optional download
		local manifestPath = nil
		local dlOk, dlFail = 0, 0
		if cfg.ScanAssets and #index.assets > 0 then
			if cfg.DownloadAssets then
				HUD:setStage("assets", "active")
				HUD:setStatus("Downloading assets...")
				dlOk, dlFail = downloadAssets(cfg, HUD, index.assets)
				HUD:log(string.format("Assets: %d downloaded | %d failed", dlOk, dlFail), dlFail == 0 and "ok" or "timeout")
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
			summary = summary .. " | " .. sizeLabel
		end
		HUD:setStatus(summary .. (manifestPath and " | manifest saved" or ""))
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
	FALLBACK_USSI_SOURCE = FALLBACK_USSI_SOURCE,
}
