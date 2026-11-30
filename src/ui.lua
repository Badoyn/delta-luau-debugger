-- ui.lua
-- Modern Delta Executor GUI for Custom Luau Debugger & Script Explorer.
-- Tabs: Script Explorer, Debugger, Console.
-- Designed for desktop & mobile touchscreens (draggable window & floating restore pill).

local UI = {}

local THEME = {
	bgShell = { 13, 17, 24 },
	bgPane = { 19, 25, 36 },
	bgCard = { 28, 36, 52 },
	bgInput = { 14, 19, 28 },
	bgHover = { 38, 48, 68 },
	bgSelected = { 26, 54, 88 },
	bgExecLine = { 62, 52, 22 },
	border = { 215, 228, 255 },
	textPrimary = { 239, 244, 252 },
	textSecondary = { 174, 186, 206 },
	textMuted = { 116, 130, 152 },
	accent = { 56, 189, 248 },     -- electric sky blue
	success = { 52, 211, 153 },    -- emerald
	warning = { 251, 191, 36 },    -- amber
	danger = { 248, 113, 113 },    -- crimson
	module = { 167, 139, 250 },    -- violet for ModuleScript
}

function UI.new(deps)
	local compat = deps.compat
	local utils = deps.utils
	local logger = deps.logger
	local explorer = deps.explorer
	local debugger = deps.debugger
	local onDestroyCallback = deps.onDestroy

	local InstanceLib = compat.getGlobal("Instance")
	local Color3Lib = compat.getGlobal("Color3")
	local UDim2Lib = compat.getGlobal("UDim2")
	local UDimLib = compat.getGlobal("UDim")
	local Vector2Lib = compat.getGlobal("Vector2")
	local EnumLib = compat.getGlobal("Enum")

	local self = {}
	self.headless = false

	local function makeHeadlessStub()
		self.headless = true
		function self.refresh() end
		function self.setVisible() end
		function self.toggleVisible() return false end
		function self.selectTab() end
		function self.destroy() end
		function self.isHeadless() return true end
		return self
	end

	if not (InstanceLib and Color3Lib and UDim2Lib and UDimLib and EnumLib) then
		return makeHeadlessStub()
	end

	local guiParent, parentMode = compat.getGuiParent()
	if not guiParent then
		return makeHeadlessStub()
	end

	local uis = compat.getService("UserInputService")

	local function c3(rgb)
		return Color3Lib.fromRGB(rgb[1], rgb[2], rgb[3])
	end

	local function u2(xs, xo, ys, yo)
		return UDim2Lib.new(xs, xo, ys, yo)
	end

	local function setProp(inst, key, val)
		pcall(function()
			inst[key] = val
		end)
	end

	local function make(className, props, children)
		local inst = InstanceLib.new(className)
		if props then
			for k, v in pairs(props) do
				if k ~= "Parent" then
					setProp(inst, k, v)
				end
			end
		end
		if children then
			for i = 1, #children do
				if children[i] then
					setProp(children[i], "Parent", inst)
				end
			end
		end
		if props and props.Parent ~= nil then
			setProp(inst, "Parent", props.Parent)
		end
		return inst
	end

	local function addCorner(parent, px)
		return make("UICorner", {
			CornerRadius = UDimLib.new(0, px or 6),
			Parent = parent,
		})
	end

	local function addStroke(parent, rgb, transparency, thickness)
		return make("UIStroke", {
			Color = c3(rgb or THEME.border),
			Transparency = transparency ~= nil and transparency or 0.88,
			Thickness = thickness or 1,
			ApplyStrokeMode = EnumLib.ApplyStrokeMode.Border,
			Parent = parent,
		})
	end

	local function addPadding(parent, t, r, b, l)
		return make("UIPadding", {
			PaddingTop = UDimLib.new(0, t or 6),
			PaddingRight = UDimLib.new(0, r or t or 6),
			PaddingBottom = UDimLib.new(0, b or t or 6),
			PaddingLeft = UDimLib.new(0, l or r or t or 6),
			Parent = parent,
		})
	end

	local connections = {}
	local dynamicConnections = {}

	local function connect(signal, fn, bucketKey)
		if signal and type(signal.Connect) == "function" then
			local ok, conn = pcall(function()
				return signal:Connect(fn)
			end)
			if ok and conn then
				if bucketKey then
					if not dynamicConnections[bucketKey] then
						dynamicConnections[bucketKey] = {}
					end
					local bucket = dynamicConnections[bucketKey]
					bucket[#bucket + 1] = conn
				else
					connections[#connections + 1] = conn
				end
				return conn
			end
		end
		return nil
	end

	local function clearBucket(bucketKey)
		local bucket = dynamicConnections[bucketKey]
		if not bucket then
			return
		end
		for i = 1, #bucket do
			pcall(function()
				bucket[i]:Disconnect()
			end)
		end
		dynamicConnections[bucketKey] = nil
	end

	local function clearChildren(container, bucketKey)
		if bucketKey then
			clearBucket(bucketKey)
		end
		if not container then
			return
		end
		local ok, children = pcall(function()
			return container:GetChildren()
		end)
		if not ok or type(children) ~= "table" then
			return
		end
		for i = 1, #children do
			local child = children[i]
			local keep = false
			pcall(function()
				keep = child:IsA("UIListLayout")
					or child:IsA("UIPadding")
					or child:IsA("UICorner")
					or child:IsA("UIStroke")
			end)
			if not keep then
				pcall(function()
					child:Destroy()
				end)
			end
		end
	end

	local function makeBtn(parent, text, w, h, bgRgb, textRgb, bucketKey)
		local btn = make("TextButton", {
			Size = u2(0, w or 72, 0, h or 24),
			BackgroundColor3 = c3(bgRgb or THEME.bgCard),
			BackgroundTransparency = 0.15,
			AutoButtonColor = false,
			Text = text,
			Font = EnumLib.Font.GothamMedium,
			TextSize = 11,
			TextColor3 = c3(textRgb or THEME.textPrimary),
			Parent = parent,
		})
		addCorner(btn, 6)
		addStroke(btn, THEME.border, 0.88, 1)
		connect(btn.MouseEnter, function()
			setProp(btn, "BackgroundTransparency", 0.0)
		end, bucketKey)
		connect(btn.MouseLeave, function()
			setProp(btn, "BackgroundTransparency", 0.15)
		end, bucketKey)
		return btn
	end

	local function makeBox(parent, placeholder, w, h)
		local box = make("TextBox", {
			Size = u2(0, w or 160, 0, h or 24),
			BackgroundColor3 = c3(THEME.bgInput),
			BackgroundTransparency = 0.1,
			PlaceholderText = placeholder or "",
			PlaceholderColor3 = c3(THEME.textMuted),
			Text = "",
			ClearTextOnFocus = false,
			Font = EnumLib.Font.Code,
			TextSize = 11,
			TextColor3 = c3(THEME.textPrimary),
			TextXAlignment = EnumLib.TextXAlignment.Left,
			Parent = parent,
		})
		addCorner(box, 6)
		addStroke(box, THEME.border, 0.88, 1)
		addPadding(box, 0, 6, 0, 6)
		return box
	end

	local function makeScrollPane(parent, size, pos)
		local sf = make("ScrollingFrame", {
			Size = size,
			Position = pos,
			BackgroundColor3 = c3(THEME.bgPane),
			BackgroundTransparency = 0.2,
			BorderSizePixel = 0,
			ScrollBarThickness = 4,
			ScrollBarImageColor3 = c3(THEME.border),
			ScrollBarImageTransparency = 0.65,
			CanvasSize = u2(0, 0, 0, 0),
			AutomaticCanvasSize = EnumLib.AutomaticSize.Y,
			Parent = parent,
		})
		addCorner(sf, 8)
		addStroke(sf, THEME.border, 0.9, 1)
		return sf
	end

	-- UI State
	local state = {
		activeTab = "Script Explorer",
		visible = true,
		minimized = false,
		expSearch = "",
		expFilter = "ALL",
		expSubTab = "Source", -- "Source" | "Properties" | "Report"
		selectedScriptId = nil,
		expandedNodes = {},
		dbgSubMode = "Debug",  -- "Debug" | "Edit"
		dbgRightTab = "Vars",  -- "Vars" | "Stack" | "Timeline" | "Errors"
		selectedFrameDepth = nil,
		logSearch = "",
		logLevel = "ALL",
	}

	local dirty = {
		header = true,
		explorer = true,
		debugger = true,
		console = true,
	}
	local flushScheduled = false
	local destroyed = false

	-- Root ScreenGui
	local screenGui = make("ScreenGui", {
		Name = "DeltaLuauDebuggerUI",
		ResetOnSpawn = false,
		ZIndexBehavior = EnumLib.ZIndexBehavior.Sibling,
		DisplayOrder = 9999,
	})
	explorer.addIgnoredInstance(screenGui)
	if type(compat.caps.protectGui) == "function" then
		pcall(compat.caps.protectGui, screenGui)
	end
	setProp(screenGui, "Parent", guiParent)

	local mainFrame = make("Frame", {
		Name = "MainWindow",
		Size = u2(0, 760, 0, 470),
		Position = u2(0.5, -380, 0.5, -235),
		BackgroundColor3 = c3(THEME.bgShell),
		BackgroundTransparency = 0.08,
		BorderSizePixel = 0,
		ClipsDescendants = true,
		Parent = screenGui,
	})
	addCorner(mainFrame, 12)
	addStroke(mainFrame, THEME.border, 0.80, 1)

	local miniPill = make("TextButton", {
		Name = "MinimizedPill",
		Size = u2(0, 190, 0, 30),
		Position = u2(0, 14, 1, -44),
		BackgroundColor3 = c3(THEME.bgShell),
		BackgroundTransparency = 0.1,
		Text = "Delta Luau Debugger",
		Font = EnumLib.Font.GothamMedium,
		TextSize = 11,
		TextColor3 = c3(THEME.accent),
		AutoButtonColor = false,
		Visible = false,
		Parent = screenGui,
	})
	addCorner(miniPill, 8)
	addStroke(miniPill, THEME.accent, 0.45, 1)

	-- Top Header Bar (38px)
	local topBar = make("Frame", {
		Name = "TopBar",
		Size = u2(1, 0, 0, 38),
		BackgroundColor3 = c3(THEME.bgPane),
		BackgroundTransparency = 0.15,
		BorderSizePixel = 0,
		Parent = mainFrame,
	})
	make("Frame", {
		Size = u2(1, 0, 0, 1),
		Position = u2(0, 0, 1, -1),
		BackgroundColor3 = c3(THEME.border),
		BackgroundTransparency = 0.90,
		BorderSizePixel = 0,
		Parent = topBar,
	})

	local statusDot = make("Frame", {
		Size = u2(0, 8, 0, 8),
		Position = u2(0, 12, 0.5, -4),
		BackgroundColor3 = c3(THEME.accent),
		BorderSizePixel = 0,
		Parent = topBar,
	})
	addCorner(statusDot, 99)

	make("TextLabel", {
		Size = u2(0, 190, 1, 0),
		Position = u2(0, 26, 0, 0),
		BackgroundTransparency = 1,
		Text = "Delta Luau Debugger",
		Font = EnumLib.Font.GothamBold,
		TextSize = 13,
		TextColor3 = c3(THEME.textPrimary),
		TextXAlignment = EnumLib.TextXAlignment.Left,
		Parent = topBar,
	})

	local envBadge = make("TextLabel", {
		Size = u2(0, 150, 0, 20),
		Position = u2(0, 214, 0.5, -10),
		BackgroundColor3 = c3(THEME.bgCard),
		BackgroundTransparency = 0.25,
		Text = utils.truncate(compat.caps.executor .. " · " .. tostring(parentMode), 22),
		Font = EnumLib.Font.Code,
		TextSize = 10,
		TextColor3 = c3(THEME.textSecondary),
		Parent = topBar,
	})
	addCorner(envBadge, 5)

	local toastLabel = make("TextLabel", {
		Name = "ToastLabel",
		Size = u2(0, 260, 1, 0),
		Position = u2(1, -330, 0, 0),
		BackgroundTransparency = 1,
		Text = "",
		Font = EnumLib.Font.Code,
		TextSize = 10,
		TextColor3 = c3(THEME.success),
		TextXAlignment = EnumLib.TextXAlignment.Right,
		Parent = topBar,
	})

	local minBtn = makeBtn(topBar, "-", 26, 22, THEME.bgCard, THEME.textSecondary)
	setProp(minBtn, "Position", u2(1, -64, 0.5, -11))
	local closeBtn = makeBtn(topBar, "X", 26, 22, THEME.bgCard, THEME.danger)
	setProp(closeBtn, "Position", u2(1, -34, 0.5, -11))

	local function showToast(msg, colorRgb)
		setProp(toastLabel, "Text", tostring(msg or ""))
		setProp(toastLabel, "TextColor3", c3(colorRgb or THEME.success))
	end

	local function copyWithFeedback(text, label)
		local ok, err = compat.copyToClipboard(text)
		if ok then
			showToast("Copied " .. label, THEME.success)
		else
			showToast("Clipboard unavailable: " .. tostring(err), THEME.warning)
		end
	end

	-- Tab Bar (32px)
	local tabBar = make("Frame", {
		Name = "TabBar",
		Size = u2(1, 0, 0, 32),
		Position = u2(0, 0, 0, 38),
		BackgroundColor3 = c3(THEME.bgPane),
		BackgroundTransparency = 0.3,
		BorderSizePixel = 0,
		Parent = mainFrame,
	})
	local tabBtnRow = make("Frame", {
		Size = u2(1, -20, 1, 0),
		Position = u2(0, 10, 0, 0),
		BackgroundTransparency = 1,
		Parent = tabBar,
	})
	make("UIListLayout", {
		FillDirection = EnumLib.FillDirection.Horizontal,
		Padding = UDimLib.new(0, 6),
		VerticalAlignment = EnumLib.VerticalAlignment.Center,
		Parent = tabBtnRow,
	})

	local contentArea = make("Frame", {
		Name = "ContentArea",
		Size = u2(1, 0, 1, -70),
		Position = u2(0, 0, 0, 70),
		BackgroundTransparency = 1,
		Parent = mainFrame,
	})

	local tabNames = { "Script Explorer", "Debugger", "Console" }
	local tabButtons = {}
	local tabStrokes = {}
	local tabPages = {}

	for i = 1, #tabNames do
		local tName = tabNames[i]
		local isAct = (tName == state.activeTab)
		local btn = make("TextButton", {
			Name = string.gsub(tName, " ", "") .. "TabBtn",
			Size = u2(0, 136, 0, 24),
			BackgroundColor3 = c3(isAct and THEME.bgSelected or THEME.bgCard),
			BackgroundTransparency = isAct and 0.1 or 0.45,
			AutoButtonColor = false,
			Text = tName,
			Font = EnumLib.Font.GothamMedium,
			TextSize = 11,
			TextColor3 = c3(isAct and THEME.textPrimary or THEME.textMuted),
			Parent = tabBtnRow,
		})
		addCorner(btn, 6)
		tabStrokes[tName] = addStroke(btn, isAct and THEME.accent or THEME.border, isAct and 0.35 or 0.9, 1)
		tabButtons[tName] = btn

		local page = make("Frame", {
			Name = string.gsub(tName, " ", "") .. "Page",
			Size = u2(1, 0, 1, 0),
			BackgroundTransparency = 1,
			Visible = isAct,
			Parent = contentArea,
		})
		addPadding(page, 8, 10, 8, 10)
		tabPages[tName] = page
	end

	-- =========================================================================
	-- TAB 1: SCRIPT EXPLORER & EXPORT MANAGER
	-- =========================================================================
	local expPage = tabPages["Script Explorer"]

	local expTopRow = make("Frame", {
		Size = u2(1, 0, 0, 28),
		BackgroundTransparency = 1,
		Parent = expPage,
	})
	make("UIListLayout", {
		FillDirection = EnumLib.FillDirection.Horizontal,
		Padding = UDimLib.new(0, 6),
		VerticalAlignment = EnumLib.VerticalAlignment.Center,
		Parent = expTopRow,
	})

	local expScanBtn = makeBtn(expTopRow, "Scan Place", 84, 24, THEME.bgCard, THEME.textPrimary)
	local expDumpBtn = makeBtn(expTopRow, "Dump All Scripts", 118, 24, THEME.bgSelected, THEME.accent)
	addStroke(expDumpBtn, THEME.accent, 0.35, 1)
	local expCancelBtn = makeBtn(expTopRow, "Cancel", 60, 24, THEME.bgCard, THEME.danger)

	local expStatsLbl = make("TextLabel", {
		Name = "ExplorerStatsLabel",
		Size = u2(0, 456, 0, 24),
		BackgroundColor3 = c3(THEME.bgInput),
		BackgroundTransparency = 0.2,
		Text = "Found: 0 | Exported: 0 | Unavailable: 0 | Errors: 0",
		Font = EnumLib.Font.Code,
		TextSize = 10,
		TextColor3 = c3(THEME.textSecondary),
		Parent = expTopRow,
	})
	addCorner(expStatsLbl, 6)
	addStroke(expStatsLbl, THEME.border, 0.9, 1)

	-- Progress bar strip
	local expProgBg = make("Frame", {
		Size = u2(1, 0, 0, 16),
		Position = u2(0, 0, 0, 32),
		BackgroundColor3 = c3(THEME.bgInput),
		BackgroundTransparency = 0.15,
		ClipsDescendants = true,
		Parent = expPage,
	})
	addCorner(expProgBg, 4)
	addStroke(expProgBg, THEME.border, 0.9, 1)

	local expProgFill = make("Frame", {
		Name = "ExplorerProgressFill",
		Size = u2(0, 0, 1, 0),
		BackgroundColor3 = c3(THEME.accent),
		BackgroundTransparency = 0.35,
		BorderSizePixel = 0,
		Parent = expProgBg,
	})
	local expProgText = make("TextLabel", {
		Size = u2(1, -12, 1, 0),
		Position = u2(0, 6, 0, 0),
		BackgroundTransparency = 1,
		Text = "Ready — click Scan Place or Dump All Scripts",
		Font = EnumLib.Font.Code,
		TextSize = 10,
		TextColor3 = c3(THEME.textPrimary),
		TextXAlignment = EnumLib.TextXAlignment.Left,
		Parent = expProgBg,
	})

	-- Filter bar
	local expFilterRow = make("Frame", {
		Size = u2(1, 0, 0, 28),
		Position = u2(0, 0, 0, 52),
		BackgroundTransparency = 1,
		Parent = expPage,
	})
	make("UIListLayout", {
		FillDirection = EnumLib.FillDirection.Horizontal,
		Padding = UDimLib.new(0, 4),
		VerticalAlignment = EnumLib.VerticalAlignment.Center,
		Parent = expFilterRow,
	})

	local expSearchBox = makeBox(expFilterRow, "Search name or path...", 190, 24)
	local expFilterModes = { "ALL", "Script", "LocalScript", "ModuleScript", "Available", "Unavailable" }
	local expFilterBtns = {}
	for i = 1, #expFilterModes do
		local m = expFilterModes[i]
		local w = m == "ALL" and 40 or (m == "ModuleScript" and 90 or (m == "Unavailable" and 84 or 74))
		expFilterBtns[m] = makeBtn(expFilterRow, m, w, 24, THEME.bgCard, THEME.textMuted)
	end

	-- Explorer Split Body
	local expSplit = make("Frame", {
		Size = u2(1, 0, 1, -84),
		Position = u2(0, 0, 0, 84),
		BackgroundTransparency = 1,
		Parent = expPage,
	})

	local expTreeScroll = makeScrollPane(expSplit, u2(0.42, -4, 1, 0), u2(0, 0, 0, 0))
	addPadding(expTreeScroll, 4, 4, 4, 4)
	make("UIListLayout", { Padding = UDimLib.new(0, 2), Parent = expTreeScroll })

	local expDetailPane = make("Frame", {
		Size = u2(0.58, -4, 1, 0),
		Position = u2(0.42, 4, 0, 0),
		BackgroundColor3 = c3(THEME.bgPane),
		BackgroundTransparency = 0.2,
		Parent = expSplit,
	})
	addCorner(expDetailPane, 8)
	addStroke(expDetailPane, THEME.border, 0.9, 1)
	addPadding(expDetailPane, 8, 8, 8, 8)

	local expDetailHeader = make("TextLabel", {
		Size = u2(1, 0, 0, 32),
		BackgroundTransparency = 1,
		Text = "Select a script in the hierarchy tree to inspect source & properties",
		Font = EnumLib.Font.Code,
		TextSize = 10,
		TextWrapped = true,
		TextColor3 = c3(THEME.textMuted),
		TextXAlignment = EnumLib.TextXAlignment.Left,
		TextYAlignment = EnumLib.TextYAlignment.Top,
		Parent = expDetailPane,
	})

	local expActionsRow = make("Frame", {
		Size = u2(1, 0, 0, 24),
		Position = u2(0, 0, 0, 36),
		BackgroundTransparency = 1,
		Parent = expDetailPane,
	})
	make("UIListLayout", {
		FillDirection = EnumLib.FillDirection.Horizontal,
		Padding = UDimLib.new(0, 4),
		Parent = expActionsRow,
	})

	local expSubSrcBtn = makeBtn(expActionsRow, "Source", 54, 22, THEME.bgSelected, THEME.accent)
	local expSubPropBtn = makeBtn(expActionsRow, "Properties", 68, 22, THEME.bgCard, THEME.textSecondary)
	local expSubRepBtn = makeBtn(expActionsRow, "Report", 54, 22, THEME.bgCard, THEME.textSecondary)
	local expCopyPathBtn = makeBtn(expActionsRow, "Copy Path", 68, 22, THEME.bgCard, THEME.textPrimary)
	local expCopySrcBtn = makeBtn(expActionsRow, "Copy Src", 60, 22, THEME.bgCard, THEME.success)
	local expOpenEditorBtn = makeBtn(expActionsRow, "Open in Editor", 92, 22, THEME.bgSelected, THEME.accent)

	local expBodyScroll = makeScrollPane(expDetailPane, u2(1, 0, 1, -66), u2(0, 0, 0, 66))
	setProp(expBodyScroll, "BackgroundColor3", c3(THEME.bgInput))
	addPadding(expBodyScroll, 8, 8, 8, 8)
	make("UIListLayout", { Padding = UDimLib.new(0, 4), Parent = expBodyScroll })

	local function getClassColor(cls)
		if cls == "LocalScript" then
			return THEME.accent
		elseif cls == "ModuleScript" then
			return THEME.module
		elseif cls == "Script" then
			return THEME.success
		end
		return THEME.textSecondary
	end

	local function getClassShort(cls)
		if cls == "LocalScript" then
			return "LS"
		elseif cls == "ModuleScript" then
			return "MS"
		elseif cls == "Script" then
			return "S"
		end
		return "F"
	end

	local function renderExplorerDetail()
		clearChildren(expBodyScroll, "expDetail")
		setProp(expSubSrcBtn, "BackgroundColor3", c3(state.expSubTab == "Source" and THEME.bgSelected or THEME.bgCard))
		setProp(expSubPropBtn, "BackgroundColor3", c3(state.expSubTab == "Properties" and THEME.bgSelected or THEME.bgCard))
		setProp(expSubRepBtn, "BackgroundColor3", c3(state.expSubTab == "Report" and THEME.bgSelected or THEME.bgCard))

		if state.expSubTab == "Report" then
			local st = explorer.getState()
			local repText = string.format(
				"Dump Root: %s\nStatus: %s\nDuration: %.1f ms\nFound: %d\nExported: %d\nSource Unavailable: %d\nErrors: %d\nReport JSON: %s\nInstances JSON: %s/Metadata/instances.json",
				tostring(st.lastDumpDir),
				tostring(st.phase),
				st.lastDurationMs or 0,
				st.foundCount or 0,
				st.exportedCount or 0,
				st.unavailableCount or 0,
				st.errorCount or 0,
				tostring(st.lastReportPath or (st.lastDumpDir .. "/Metadata/dump_report.json")),
				tostring(st.lastDumpDir)
			)
			make("TextLabel", {
				Size = u2(1, 0, 0, 0),
				AutomaticSize = EnumLib.AutomaticSize.Y,
				BackgroundTransparency = 1,
				Text = repText,
				Font = EnumLib.Font.Code,
				TextSize = 11,
				TextWrapped = true,
				TextColor3 = c3(THEME.textPrimary),
				TextXAlignment = EnumLib.TextXAlignment.Left,
				Parent = expBodyScroll,
			})
			return
		end

		local rec = state.selectedScriptId and explorer.getScriptById(state.selectedScriptId) or nil
		if not rec then
			setProp(expDetailHeader, "Text", "Select a script in the hierarchy tree to inspect source & properties")
			make("TextLabel", {
				Size = u2(1, 0, 0, 28),
				BackgroundTransparency = 1,
				Text = "No script selected",
				Font = EnumLib.Font.Gotham,
				TextSize = 11,
				TextColor3 = c3(THEME.textMuted),
				TextXAlignment = EnumLib.TextXAlignment.Left,
				Parent = expBodyScroll,
			})
			return
		end

		setProp(expDetailHeader, "Text", string.format(
			"[%s] %s\nAvailability: %s · Export: %s · %d lines (%s)",
			rec.ClassName,
			rec.FullName,
			rec.SourceAvailability,
			rec.ExportStatus,
			rec.LineCount or 0,
			utils.formatBytes(rec.SizeBytes or 0)
		))

		if state.expSubTab == "Properties" then
			local props = explorer.getProperties(rec.id) or {}
			local keys = {}
			for k, _ in pairs(props) do
				keys[#keys + 1] = tostring(k)
			end
			table.sort(keys)
			for i = 1, #keys do
				local k = keys[i]
				local val = props[k]
				local valStr = type(val) == "table" and utils.formatValueShort(val, 200) or tostring(val)
				local card = make("Frame", {
					Size = u2(1, 0, 0, 0),
					AutomaticSize = EnumLib.AutomaticSize.Y,
					BackgroundColor3 = c3(THEME.bgCard),
					BackgroundTransparency = 0.25,
					Parent = expBodyScroll,
				})
				addCorner(card, 5)
				addPadding(card, 4, 6, 4, 6)
				make("TextLabel", {
					Size = u2(1, 0, 0, 0),
					AutomaticSize = EnumLib.AutomaticSize.Y,
					BackgroundTransparency = 1,
					Text = k .. ": " .. valStr,
					Font = EnumLib.Font.Code,
					TextSize = 10,
					TextWrapped = true,
					TextColor3 = c3(THEME.textPrimary),
					TextXAlignment = EnumLib.TextXAlignment.Left,
					Parent = card,
				})
			end
		else
			if rec.SourceAvailability ~= "Available" or type(rec.source) ~= "string" then
				make("TextLabel", {
					Size = u2(1, 0, 0, 44),
					BackgroundTransparency = 1,
					Text = "Source Unavailable\nReason: " .. tostring(rec.ReadError or "Restricted by Roblox security boundary"),
					Font = EnumLib.Font.Code,
					TextSize = 11,
					TextWrapped = true,
					TextColor3 = c3(THEME.warning),
					TextXAlignment = EnumLib.TextXAlignment.Left,
					Parent = expBodyScroll,
				})
			else
				local rich = utils.highlightLua(rec.source, 16000)
				make("TextLabel", {
					Size = u2(1, 0, 0, 0),
					AutomaticSize = EnumLib.AutomaticSize.Y,
					BackgroundTransparency = 1,
					RichText = true,
					Text = rich,
					Font = EnumLib.Font.Code,
					TextSize = 11,
					TextWrapped = true,
					TextColor3 = c3(THEME.textPrimary),
					TextXAlignment = EnumLib.TextXAlignment.Left,
					TextYAlignment = EnumLib.TextYAlignment.Top,
					Parent = expBodyScroll,
				})
			end
		end
	end

	local function renderExplorer()
		local st = explorer.getState()
		setProp(expStatsLbl, "Text", string.format(
			"Found: %d | Exported: %d | Unavailable: %d | Errors: %d",
			st.foundCount or 0,
			st.exportedCount or 0,
			st.unavailableCount or 0,
			st.errorCount or 0
		))

		local pct = math.max(0, math.min(100, st.percent or 0))
		setProp(expProgFill, "Size", u2(pct / 100, 0, 1, 0))
		setProp(expProgText, "Text", string.format("%s (%d%%)", tostring(st.phase or "Ready"), pct))
		setProp(expCancelBtn, "TextColor3", c3(st.running and THEME.danger or THEME.textMuted))

		for m, fb in pairs(expFilterBtns) do
			local active = (m == state.expFilter)
			setProp(fb, "BackgroundColor3", c3(active and THEME.bgSelected or THEME.bgCard))
			setProp(fb, "TextColor3", c3(active and THEME.textPrimary or THEME.textMuted))
		end

		clearChildren(expTreeScroll, "expTree")
		local rows = explorer.getVisibleTreeRows({
			search = state.expSearch,
			scriptType = state.expFilter,
		}, state.expandedNodes)

		if #rows == 0 then
			make("TextLabel", {
				Size = u2(1, 0, 0, 28),
				BackgroundTransparency = 1,
				Text = st.running and "Scanning Place..." or "No scripts found (press Scan Place or Dump All Scripts)",
				Font = EnumLib.Font.Gotham,
				TextSize = 11,
				TextWrapped = true,
				TextColor3 = c3(THEME.textMuted),
				TextXAlignment = EnumLib.TextXAlignment.Left,
				Parent = expTreeScroll,
			})
			renderExplorerDetail()
			return
		end

		local maxRender = math.min(#rows, 220)
		for i = 1, maxRender do
			local rowInfo = rows[i]
			local indentPx = rowInfo.depth * 12
			local isSelected = rowInfo.isScript and (rowInfo.scriptId == state.selectedScriptId)
			local btn = make("TextButton", {
				Size = u2(1, 0, 0, 24),
				BackgroundColor3 = c3(isSelected and THEME.bgSelected or (rowInfo.isScript and THEME.bgCard or THEME.bgPane)),
				BackgroundTransparency = isSelected and 0.1 or (rowInfo.isScript and 0.25 or 0.55),
				AutoButtonColor = false,
				Text = "",
				Parent = expTreeScroll,
			})
			addCorner(btn, 4)

			local badgeColor = rowInfo.isScript and getClassColor(rowInfo.className) or THEME.textMuted
			local prefix = rowInfo.isScript
				and ("[" .. getClassShort(rowInfo.className) .. "]")
				or (rowInfo.expanded and "v" or ">")

			make("TextLabel", {
				Size = u2(0, 24, 1, 0),
				Position = u2(0, 4 + indentPx, 0, 0),
				BackgroundTransparency = 1,
				Text = prefix,
				Font = EnumLib.Font.Code,
				TextSize = 10,
				TextColor3 = c3(badgeColor),
				TextXAlignment = EnumLib.TextXAlignment.Left,
				Parent = btn,
			})

			local availSuffix = ""
			local labelColor = THEME.textPrimary
			if rowInfo.isScript and rowInfo.scriptRecord then
				if rowInfo.scriptRecord.SourceAvailability ~= "Available" then
					availSuffix = " (Unavailable)"
					labelColor = THEME.textMuted
				end
			else
				availSuffix = string.format(" (%d)", rowInfo.scriptCount or 0)
				labelColor = THEME.textSecondary
			end

			make("TextLabel", {
				Size = u2(1, -(32 + indentPx), 1, 0),
				Position = u2(0, 28 + indentPx, 0, 0),
				BackgroundTransparency = 1,
				Text = rowInfo.name .. availSuffix,
				Font = rowInfo.isScript and EnumLib.Font.Code or EnumLib.Font.GothamMedium,
				TextSize = 10,
				TextColor3 = c3(labelColor),
				TextXAlignment = EnumLib.TextXAlignment.Left,
				Parent = btn,
			})

			connect(btn.MouseButton1Click, function()
				if rowInfo.isScript then
					state.selectedScriptId = rowInfo.scriptId
					renderExplorer()
				else
					local curExp = state.expandedNodes[rowInfo.key] ~= false
					state.expandedNodes[rowInfo.key] = not curExp
					renderExplorer()
				end
			end, "expTree")
		end

		if #rows > maxRender then
			make("TextLabel", {
				Size = u2(1, 0, 0, 20),
				BackgroundTransparency = 1,
				Text = string.format("... %d more rows (use Search/Filter to narrow)", #rows - maxRender),
				Font = EnumLib.Font.Code,
				TextSize = 10,
				TextColor3 = c3(THEME.textMuted),
				Parent = expTreeScroll,
			})
		end

		renderExplorerDetail()
	end

	-- =========================================================================
	-- TAB 2: CUSTOM LUAU DEBUGGER
	-- =========================================================================
	local dbgPage = tabPages.Debugger

	local dbgToolbar = make("Frame", {
		Size = u2(1, 0, 0, 28),
		BackgroundTransparency = 1,
		Parent = dbgPage,
	})
	make("UIListLayout", {
		FillDirection = EnumLib.FillDirection.Horizontal,
		Padding = UDimLib.new(0, 4),
		VerticalAlignment = EnumLib.VerticalAlignment.Center,
		Parent = dbgToolbar,
	})

	local dbgRunBtn = makeBtn(dbgToolbar, "Run", 58, 24, THEME.bgSelected, THEME.success)
	local dbgPauseBtn = makeBtn(dbgToolbar, "Pause", 52, 24, THEME.bgCard, THEME.warning)
	local dbgStepIntoBtn = makeBtn(dbgToolbar, "Into", 44, 24, THEME.bgCard, THEME.accent)
	local dbgStepOverBtn = makeBtn(dbgToolbar, "Over", 46, 24, THEME.bgCard, THEME.accent)
	local dbgStepOutBtn = makeBtn(dbgToolbar, "Out", 40, 24, THEME.bgCard, THEME.accent)
	local dbgStopBtn = makeBtn(dbgToolbar, "Stop", 44, 24, THEME.bgCard, THEME.danger)
	local dbgClearBpBtn = makeBtn(dbgToolbar, "Clr BP", 48, 24, THEME.bgCard, THEME.textMuted)
	local dbgJumpBox = makeBox(dbgToolbar, "Line #", 54, 24)
	local dbgJumpBtn = makeBtn(dbgToolbar, "Go", 32, 24, THEME.bgCard, THEME.textPrimary)

	local dbgStatusPill = make("TextLabel", {
		Name = "DebuggerStatusPill",
		Size = u2(0, 284, 0, 24),
		BackgroundColor3 = c3(THEME.bgInput),
		BackgroundTransparency = 0.2,
		Text = "IDLE · L1",
		Font = EnumLib.Font.Code,
		TextSize = 10,
		TextColor3 = c3(THEME.textSecondary),
		Parent = dbgToolbar,
	})
	addCorner(dbgStatusPill, 5)
	addStroke(dbgStatusPill, THEME.border, 0.9, 1)

	-- Script Context strip
	local dbgContextStrip = make("TextLabel", {
		Name = "ScriptContextLabel",
		Size = u2(1, 0, 0, 26),
		Position = u2(0, 0, 0, 30),
		BackgroundColor3 = c3(THEME.bgPane),
		BackgroundTransparency = 0.2,
		Text = "Context: Scratch.lua",
		Font = EnumLib.Font.Code,
		TextSize = 10,
		TextWrapped = true,
		TextColor3 = c3(THEME.textMuted),
		TextXAlignment = EnumLib.TextXAlignment.Left,
		Parent = dbgPage,
	})
	addCorner(dbgContextStrip, 5)
	addPadding(dbgContextStrip, 2, 6, 2, 6)

	local dbgSplit = make("Frame", {
		Size = u2(1, 0, 1, -60),
		Position = u2(0, 0, 0, 60),
		BackgroundTransparency = 1,
		Parent = dbgPage,
	})

	-- Left: Code & Breakpoint Gutter / Built-in Editor
	local dbgCodePane = make("Frame", {
		Size = u2(0.56, -4, 1, 0),
		BackgroundColor3 = c3(THEME.bgPane),
		BackgroundTransparency = 0.2,
		Parent = dbgSplit,
	})
	addCorner(dbgCodePane, 8)
	addStroke(dbgCodePane, THEME.border, 0.9, 1)
	addPadding(dbgCodePane, 6, 6, 6, 6)

	local dbgCodeHdr = make("Frame", {
		Size = u2(1, 0, 0, 22),
		BackgroundTransparency = 1,
		Parent = dbgCodePane,
	})
	make("UIListLayout", {
		FillDirection = EnumLib.FillDirection.Horizontal,
		Padding = UDimLib.new(0, 4),
		Parent = dbgCodeHdr,
	})

	local dbgModeViewBtn = makeBtn(dbgCodeHdr, "Debug View (Click line = BP)", 172, 20, THEME.bgSelected, THEME.accent)
	local dbgModeEditBtn = makeBtn(dbgCodeHdr, "Edit Source", 82, 20, THEME.bgCard, THEME.textSecondary)
	local dbgApplyEditBtn = makeBtn(dbgCodeHdr, "Apply", 52, 20, THEME.bgCard, THEME.success)

	local dbgLinesScroll = makeScrollPane(dbgCodePane, u2(1, 0, 1, -26), u2(0, 0, 0, 26))
	setProp(dbgLinesScroll, "BackgroundColor3", c3(THEME.bgInput))
	addPadding(dbgLinesScroll, 4, 4, 4, 4)
	make("UIListLayout", { Padding = UDimLib.new(0, 1), Parent = dbgLinesScroll })

	local dbgEditorBox = make("TextBox", {
		Name = "DebuggerSourceEditor",
		Size = u2(1, 0, 1, -26),
		Position = u2(0, 0, 0, 26),
		BackgroundColor3 = c3(THEME.bgInput),
		BackgroundTransparency = 0.1,
		Text = debugger.getSource(),
		MultiLine = true,
		ClearTextOnFocus = false,
		TextWrapped = false,
		Font = EnumLib.Font.Code,
		TextSize = 11,
		TextColor3 = c3(THEME.textPrimary),
		TextXAlignment = EnumLib.TextXAlignment.Left,
		TextYAlignment = EnumLib.TextYAlignment.Top,
		Visible = false,
		Parent = dbgCodePane,
	})
	addCorner(dbgEditorBox, 6)
	addPadding(dbgEditorBox, 6, 6, 6, 6)

	-- Right: Vars/Watch, Stack, Timeline, Errors
	local dbgRightPane = make("Frame", {
		Size = u2(0.44, -4, 1, 0),
		Position = u2(0.56, 4, 0, 0),
		BackgroundColor3 = c3(THEME.bgPane),
		BackgroundTransparency = 0.2,
		Parent = dbgSplit,
	})
	addCorner(dbgRightPane, 8)
	addStroke(dbgRightPane, THEME.border, 0.9, 1)
	addPadding(dbgRightPane, 6, 6, 6, 6)

	local dbgRightTabsRow = make("Frame", {
		Size = u2(1, 0, 0, 22),
		BackgroundTransparency = 1,
		Parent = dbgRightPane,
	})
	make("UIListLayout", {
		FillDirection = EnumLib.FillDirection.Horizontal,
		Padding = UDimLib.new(0, 4),
		Parent = dbgRightTabsRow,
	})

	local dbgRightTabs = {
		Vars = makeBtn(dbgRightTabsRow, "Vars/Watch", 78, 20, THEME.bgSelected, THEME.accent),
		Stack = makeBtn(dbgRightTabsRow, "Stack", 54, 20, THEME.bgCard, THEME.textSecondary),
		Timeline = makeBtn(dbgRightTabsRow, "Timeline", 64, 20, THEME.bgCard, THEME.textSecondary),
		Errors = makeBtn(dbgRightTabsRow, "Errors (0)", 76, 20, THEME.bgCard, THEME.danger),
	}

	local dbgWatchBar = make("Frame", {
		Size = u2(1, 0, 0, 24),
		Position = u2(0, 0, 0, 26),
		BackgroundTransparency = 1,
		Parent = dbgRightPane,
	})
	local dbgWatchInput = makeBox(dbgWatchBar, "Add watch expression...", 234, 22)
	local dbgWatchAddBtn = makeBtn(dbgWatchBar, "+ Watch", 64, 22, THEME.bgCard, THEME.accent)
	setProp(dbgWatchAddBtn, "Position", u2(1, -64, 0, 0))

	local dbgRightScroll = makeScrollPane(dbgRightPane, u2(1, 0, 1, -54), u2(0, 0, 0, 54))
	setProp(dbgRightScroll, "BackgroundColor3", c3(THEME.bgInput))
	addPadding(dbgRightScroll, 6, 6, 6, 6)
	make("UIListLayout", { Padding = UDimLib.new(0, 4), Parent = dbgRightScroll })

	local function addSectionHeader(parent, title, colorRgb)
		return make("TextLabel", {
			Size = u2(1, 0, 0, 16),
			BackgroundTransparency = 1,
			Text = title,
			Font = EnumLib.Font.GothamBold,
			TextSize = 10,
			TextColor3 = c3(colorRgb or THEME.accent),
			TextXAlignment = EnumLib.TextXAlignment.Left,
			Parent = parent,
		})
	end

	local function renderDebuggerRight()
		clearChildren(dbgRightScroll, "dbgRight")
		local errs = debugger.getRuntimeErrors(true)
		setProp(dbgRightTabs.Errors, "Text", string.format("Errors (%d)", #errs))

		for key, btn in pairs(dbgRightTabs) do
			local act = (key == state.dbgRightTab)
			setProp(btn, "BackgroundColor3", c3(act and THEME.bgSelected or THEME.bgCard))
			setProp(btn, "TextColor3", c3(act and THEME.textPrimary or THEME.textMuted))
		end

		local showWatchBar = (state.dbgRightTab == "Vars")
		setProp(dbgWatchBar, "Visible", showWatchBar)
		setProp(dbgRightScroll, "Size", showWatchBar and u2(1, 0, 1, -54) or u2(1, 0, 1, -26))
		setProp(dbgRightScroll, "Position", showWatchBar and u2(0, 0, 0, 54) or u2(0, 0, 0, 26))

		if state.dbgRightTab == "Vars" then
			local watches = debugger.getWatches()
			addSectionHeader(dbgRightScroll, string.format("Watch Expressions (%d)", #watches), THEME.accent)
			if #watches == 0 then
				make("TextLabel", {
					Size = u2(1, 0, 0, 18),
					BackgroundTransparency = 1,
					Text = "No watch expressions",
					Font = EnumLib.Font.Code,
					TextSize = 10,
					TextColor3 = c3(THEME.textMuted),
					TextXAlignment = EnumLib.TextXAlignment.Left,
					Parent = dbgRightScroll,
				})
			else
				for i = 1, #watches do
					local w = watches[i]
					local row = make("Frame", {
						Size = u2(1, 0, 0, 22),
						BackgroundColor3 = c3(THEME.bgCard),
						BackgroundTransparency = 0.25,
						Parent = dbgRightScroll,
					})
					addCorner(row, 4)
					make("TextLabel", {
						Size = u2(1, -26, 1, 0),
						Position = u2(0, 6, 0, 0),
						BackgroundTransparency = 1,
						Text = string.format("%s = %s", w.expr, tostring(w.value)),
						Font = EnumLib.Font.Code,
						TextSize = 10,
						TextColor3 = c3(w.isError and THEME.danger or THEME.textPrimary),
						TextXAlignment = EnumLib.TextXAlignment.Left,
						Parent = row,
					})
					local delBtn = makeBtn(row, "x", 20, 18, THEME.bgInput, THEME.danger, "dbgRight")
					setProp(delBtn, "Position", u2(1, -22, 0.5, -9))
					connect(delBtn.MouseButton1Click, function()
						debugger.removeWatch(w.id)
						renderDebuggerRight()
					end, "dbgRight")
				end
			end

			local locals = debugger.getLocals(state.selectedFrameDepth)
			addSectionHeader(dbgRightScroll, string.format("Local Variables (%d)", #locals), THEME.success)
			if #locals == 0 then
				make("TextLabel", {
					Size = u2(1, 0, 0, 18),
					BackgroundTransparency = 1,
					Text = "No active locals (pause or step inside a function/block)",
					Font = EnumLib.Font.Code,
					TextSize = 10,
					TextWrapped = true,
					TextColor3 = c3(THEME.textMuted),
					TextXAlignment = EnumLib.TextXAlignment.Left,
					Parent = dbgRightScroll,
				})
			else
				for i = 1, #locals do
					local lv = locals[i]
					make("TextLabel", {
						Size = u2(1, 0, 0, 0),
						AutomaticSize = EnumLib.AutomaticSize.Y,
						BackgroundColor3 = c3(THEME.bgCard),
						BackgroundTransparency = 0.3,
						Text = string.format(" %s (%s) = %s", lv.name, lv.type, lv.value),
						Font = EnumLib.Font.Code,
						TextSize = 10,
						TextWrapped = true,
						TextColor3 = c3(THEME.textPrimary),
						TextXAlignment = EnumLib.TextXAlignment.Left,
						Parent = dbgRightScroll,
					})
				end
			end

			local globals = debugger.getGlobals()
			addSectionHeader(dbgRightScroll, string.format("Global Variables (%d)", #globals), THEME.warning)
			if #globals == 0 then
				make("TextLabel", {
					Size = u2(1, 0, 0, 18),
					BackgroundTransparency = 1,
					Text = "No script globals assigned",
					Font = EnumLib.Font.Code,
					TextSize = 10,
					TextColor3 = c3(THEME.textMuted),
					TextXAlignment = EnumLib.TextXAlignment.Left,
					Parent = dbgRightScroll,
				})
			else
				for i = 1, #globals do
					local gv = globals[i]
					make("TextLabel", {
						Size = u2(1, 0, 0, 0),
						AutomaticSize = EnumLib.AutomaticSize.Y,
						BackgroundColor3 = c3(THEME.bgCard),
						BackgroundTransparency = 0.3,
						Text = string.format(" %s (%s) = %s", gv.name, gv.type, gv.value),
						Font = EnumLib.Font.Code,
						TextSize = 10,
						TextWrapped = true,
						TextColor3 = c3(THEME.textPrimary),
						TextXAlignment = EnumLib.TextXAlignment.Left,
						Parent = dbgRightScroll,
					})
				end
			end
		elseif state.dbgRightTab == "Stack" then
			local frames = debugger.getCallStack()
			addSectionHeader(dbgRightScroll, string.format("Call Stack (%d frames)", #frames), THEME.accent)
			if #frames == 0 then
				make("TextLabel", {
					Size = u2(1, 0, 0, 20),
					BackgroundTransparency = 1,
					Text = "Call stack is empty",
					Font = EnumLib.Font.Code,
					TextSize = 10,
					TextColor3 = c3(THEME.textMuted),
					TextXAlignment = EnumLib.TextXAlignment.Left,
					Parent = dbgRightScroll,
				})
			else
				for i = 1, #frames do
					local f = frames[i]
					local btn = makeBtn(
						dbgRightScroll,
						string.format("#%d %s() : L%d", f.level, f.name, f.line),
						280,
						22,
						THEME.bgCard,
						THEME.textPrimary,
						"dbgRight"
					)
					setProp(btn, "Size", u2(1, 0, 0, 22))
					setProp(btn, "TextXAlignment", EnumLib.TextXAlignment.Left)
					connect(btn.MouseButton1Click, function()
						state.selectedFrameDepth = f.depth
						debugger.navigateToLine(f.line)
						dirty.debugger = true
						self.refresh()
					end, "dbgRight")
				end
			end
		elseif state.dbgRightTab == "Timeline" then
			local tl = debugger.getTimeline(true)
			addSectionHeader(dbgRightScroll, string.format("Execution Timeline (%d)", #tl), THEME.accent)
			local cap = math.min(#tl, 100)
			if cap == 0 then
				make("TextLabel", {
					Size = u2(1, 0, 0, 20),
					BackgroundTransparency = 1,
					Text = "No timeline events recorded yet",
					Font = EnumLib.Font.Code,
					TextSize = 10,
					TextColor3 = c3(THEME.textMuted),
					TextXAlignment = EnumLib.TextXAlignment.Left,
					Parent = dbgRightScroll,
				})
			else
				for i = 1, cap do
					local ev = tl[i]
					local cRgb = ev.kind == "ERROR" and THEME.danger or (ev.kind == "PAUSE" and THEME.warning or THEME.textSecondary)
					local btn = makeBtn(
						dbgRightScroll,
						string.format("[%s] L%d %s: %s", ev.kind, ev.line, ev.funcName ~= "" and ev.funcName or "-", ev.detail),
						280,
						20,
						THEME.bgCard,
						cRgb,
						"dbgRight"
					)
					setProp(btn, "Size", u2(1, 0, 0, 20))
					setProp(btn, "Font", EnumLib.Font.Code)
					setProp(btn, "TextSize", 9)
					setProp(btn, "TextXAlignment", EnumLib.TextXAlignment.Left)
					connect(btn.MouseButton1Click, function()
						debugger.navigateToLine(ev.line)
						dirty.debugger = true
						self.refresh()
					end, "dbgRight")
				end
			end
		else
			addSectionHeader(dbgRightScroll, string.format("Runtime Errors (%d)", #errs), THEME.danger)
			local clrErrBtn = makeBtn(dbgRightScroll, "Clear Errors", 92, 20, THEME.bgCard, THEME.textMuted, "dbgRight")
			connect(clrErrBtn.MouseButton1Click, function()
				debugger.clearRuntimeErrors()
				renderDebuggerRight()
			end, "dbgRight")

			if #errs == 0 then
				make("TextLabel", {
					Size = u2(1, 0, 0, 20),
					BackgroundTransparency = 1,
					Text = "No runtime errors recorded",
					Font = EnumLib.Font.Code,
					TextSize = 10,
					TextColor3 = c3(THEME.success),
					TextXAlignment = EnumLib.TextXAlignment.Left,
					Parent = dbgRightScroll,
				})
			else
				for i = 1, math.min(#errs, 60) do
					local er = errs[i]
					local btn = makeBtn(
						dbgRightScroll,
						string.format("[%s] %s:%s - %s", er.origin, er.scriptName, tostring(er.line or "?"), er.message),
						280,
						32,
						THEME.bgCard,
						THEME.danger,
						"dbgRight"
					)
					setProp(btn, "Size", u2(1, 0, 0, 0))
					setProp(btn, "AutomaticSize", EnumLib.AutomaticSize.Y)
					setProp(btn, "Font", EnumLib.Font.Code)
					setProp(btn, "TextSize", 10)
					setProp(btn, "TextWrapped", true)
					setProp(btn, "TextXAlignment", EnumLib.TextXAlignment.Left)
					if er.line then
						connect(btn.MouseButton1Click, function()
							debugger.navigateToLine(er.line)
							dirty.debugger = true
							self.refresh()
						end, "dbgRight")
					end
				end
			end

			local outs = debugger.getOutput()
			if #outs > 0 then
				addSectionHeader(dbgRightScroll, string.format("Script Output (%d)", #outs), THEME.textSecondary)
				for i = math.max(1, #outs - 24), #outs do
					local o = outs[i]
					make("TextLabel", {
						Size = u2(1, 0, 0, 0),
						AutomaticSize = EnumLib.AutomaticSize.Y,
						BackgroundTransparency = 1,
						Text = string.format("[%s] %s", o.kind, o.text),
						Font = EnumLib.Font.Code,
						TextSize = 10,
						TextWrapped = true,
						TextColor3 = c3(o.kind == "warn" and THEME.warning or THEME.textPrimary),
						TextXAlignment = EnumLib.TextXAlignment.Left,
						Parent = dbgRightScroll,
					})
				end
			end
		end
	end

	local function renderDebugger()
		local st = debugger.getState()
		local ctx = debugger.getScriptContext()

		local statusUpper = string.upper(tostring(st.status))
		local statusColor = THEME.textSecondary
		if st.status == "paused" then
			statusColor = THEME.warning
		elseif st.status == "running" then
			statusColor = THEME.success
		elseif st.status == "error" then
			statusColor = THEME.danger
		elseif st.status == "finished" then
			statusColor = THEME.accent
		end

		setProp(dbgStatusPill, "Text", string.format("%s · L%d · Depth %d", statusUpper, st.currentLine or 1, st.callDepth or 0))
		setProp(dbgStatusPill, "TextColor3", c3(statusColor))
		setProp(dbgRunBtn, "Text", st.status == "paused" and "Continue" or "Run")

		setProp(dbgContextStrip, "Text", string.format(
			"Context: [%s] %s | %s",
			ctx.scriptClass,
			ctx.scriptFullName,
			ctx.runtimeSummary
		))

		local isEdit = (state.dbgSubMode == "Edit")
		setProp(dbgModeViewBtn, "BackgroundColor3", c3(not isEdit and THEME.bgSelected or THEME.bgCard))
		setProp(dbgModeEditBtn, "BackgroundColor3", c3(isEdit and THEME.bgSelected or THEME.bgCard))
		setProp(dbgLinesScroll, "Visible", not isEdit)
		setProp(dbgEditorBox, "Visible", isEdit)
		if isEdit and dbgEditorBox.Text ~= st.source then
			setProp(dbgEditorBox, "Text", st.source)
		end

		if not isEdit then
			clearChildren(dbgLinesScroll, "dbgLines")
			local lines = utils.splitLines(st.source)
			if #lines == 0 then
				lines = { "" }
			end
			local focusLine = st.selectedLine or st.currentLine or 1
			local windowRadius = 80
			local startL = math.max(1, focusLine - windowRadius)
			local endL = math.min(#lines, startL + windowRadius * 2)

			if startL > 1 then
				make("TextLabel", {
					Size = u2(1, 0, 0, 16),
					BackgroundTransparency = 1,
					Text = string.format("-- Showing lines %d..%d of %d (use Line # Go to jump)", startL, endL, #lines),
					Font = EnumLib.Font.Code,
					TextSize = 10,
					TextColor3 = c3(THEME.textMuted),
					TextXAlignment = EnumLib.TextXAlignment.Left,
					Parent = dbgLinesScroll,
				})
			end

			for ln = startL, endL do
				local hasBp = debugger.hasBreakpoint(ln)
				local isCur = (ln == st.currentLine and (st.status == "paused" or st.status == "running" or st.status == "error"))
				local isSel = (ln == st.selectedLine)

				local rowBg = THEME.bgInput
				local rowTrans = 1
				if isCur then
					rowBg = THEME.bgExecLine
					rowTrans = 0.15
				elseif isSel then
					rowBg = THEME.bgSelected
					rowTrans = 0.45
				end

				local rowBtn = make("TextButton", {
					Name = "CodeLine_" .. tostring(ln),
					Size = u2(1, 0, 0, 18),
					BackgroundColor3 = c3(rowBg),
					BackgroundTransparency = rowTrans,
					AutoButtonColor = false,
					Text = "",
					Parent = dbgLinesScroll,
				})
				addCorner(rowBtn, 3)

				local marker = hasBp and "●" or (isCur and "▶" or " ")
				local markerColor = hasBp and THEME.danger or (isCur and THEME.warning or THEME.textMuted)

				make("TextLabel", {
					Size = u2(0, 46, 1, 0),
					BackgroundTransparency = 1,
					Text = string.format("%s%4d", marker, ln),
					Font = EnumLib.Font.Code,
					TextSize = 10,
					TextColor3 = c3(markerColor),
					TextXAlignment = EnumLib.TextXAlignment.Left,
					Parent = rowBtn,
				})

				make("TextLabel", {
					Size = u2(1, -50, 1, 0),
					Position = u2(0, 50, 0, 0),
					BackgroundTransparency = 1,
					RichText = true,
					Text = utils.highlightLua(lines[ln], 400),
					Font = EnumLib.Font.Code,
					TextSize = 10,
					TextColor3 = c3(THEME.textPrimary),
					TextXAlignment = EnumLib.TextXAlignment.Left,
					Parent = rowBtn,
				})

				connect(rowBtn.MouseButton1Click, function()
					debugger.toggleBreakpoint(ln)
					debugger.navigateToLine(ln)
					dirty.debugger = true
					self.refresh()
				end, "dbgLines")
			end
		end

		renderDebuggerRight()
	end

	-- =========================================================================
	-- TAB 3: CONSOLE & LOGS
	-- =========================================================================
	local conPage = tabPages.Console
	local conBar = make("Frame", {
		Size = u2(1, 0, 0, 28),
		BackgroundTransparency = 1,
		Parent = conPage,
	})
	make("UIListLayout", {
		FillDirection = EnumLib.FillDirection.Horizontal,
		Padding = UDimLib.new(0, 4),
		VerticalAlignment = EnumLib.VerticalAlignment.Center,
		Parent = conBar,
	})

	local conSearchBox = makeBox(conBar, "Filter logs...", 210, 24)
	local conLevelCycle = { "ALL", "INFO", "WARN", "ERROR" }
	local conLevelIdx = 1
	local conLevelBtn = makeBtn(conBar, "Level: ALL", 88, 24, THEME.bgCard, THEME.accent)
	local conClearBtn = makeBtn(conBar, "Clear", 54, 24, THEME.bgCard, THEME.danger)
	local conTxtBtn = makeBtn(conBar, "Export TXT", 82, 24, THEME.bgCard, THEME.textSecondary)
	local conJsonBtn = makeBtn(conBar, "Export JSON", 88, 24, THEME.bgCard, THEME.textSecondary)

	local conScroll = makeScrollPane(conPage, u2(1, 0, 1, -32), u2(0, 0, 0, 32))
	addPadding(conScroll, 6, 6, 6, 6)
	make("UIListLayout", { Padding = UDimLib.new(0, 3), Parent = conScroll })

	local function renderConsole()
		clearChildren(conScroll, "conRows")
		local entries = logger.query({
			level = state.logLevel,
			query = state.logSearch,
		}, false)

		if #entries == 0 then
			make("TextLabel", {
				Size = u2(1, 0, 0, 22),
				BackgroundTransparency = 1,
				Text = "No log entries",
				Font = EnumLib.Font.Code,
				TextSize = 10,
				TextColor3 = c3(THEME.textMuted),
				TextXAlignment = EnumLib.TextXAlignment.Left,
				Parent = conScroll,
			})
			return
		end

		local startIdx = math.max(1, #entries - 149)
		for i = startIdx, #entries do
			local e = entries[i]
			local col = e.level == "ERROR" and THEME.danger or (e.level == "WARN" and THEME.warning or THEME.textSecondary)
			make("TextLabel", {
				Size = u2(1, 0, 0, 0),
				AutomaticSize = EnumLib.AutomaticSize.Y,
				BackgroundColor3 = c3(THEME.bgInput),
				BackgroundTransparency = 0.25,
				Text = logger.formatLine(e),
				Font = EnumLib.Font.Code,
				TextSize = 10,
				TextWrapped = true,
				TextColor3 = c3(col),
				TextXAlignment = EnumLib.TextXAlignment.Left,
				Parent = conScroll,
			})
		end
	end

	-- =========================================================================
	-- REFRESH & EVENT WIRING
	-- =========================================================================
	local function updateHeader()
		local dbgSt = debugger.getState()
		local dotColor = THEME.accent
		if dbgSt.status == "paused" then
			dotColor = THEME.warning
		elseif dbgSt.status == "running" then
			dotColor = THEME.success
		elseif dbgSt.status == "error" then
			dotColor = THEME.danger
		end
		setProp(statusDot, "BackgroundColor3", c3(dotColor))
		setProp(miniPill, "Text", string.format("Delta Debugger [%s]", string.upper(dbgSt.status)))
		setProp(tabButtons.Console, "Text", string.format("Console (%d)", logger.count()))
	end

	function self.refresh()
		if destroyed then
			return
		end
		if dirty.header then
			dirty.header = false
			updateHeader()
		end
		if state.activeTab == "Script Explorer" and dirty.explorer then
			dirty.explorer = false
			renderExplorer()
		elseif state.activeTab == "Debugger" and dirty.debugger then
			dirty.debugger = false
			renderDebugger()
		elseif state.activeTab == "Console" and dirty.console then
			dirty.console = false
			renderConsole()
		end
	end

	local function scheduleFlush()
		if destroyed or flushScheduled then
			return
		end
		flushScheduled = true
		compat.defer(function()
			flushScheduled = false
			self.refresh()
		end)
	end

	function self.selectTab(tabName)
		if not tabPages[tabName] then
			return
		end
		state.activeTab = tabName
		for name, page in pairs(tabPages) do
			setProp(page, "Visible", name == tabName)
			local act = (name == tabName)
			setProp(tabButtons[name], "BackgroundColor3", c3(act and THEME.bgSelected or THEME.bgCard))
			setProp(tabButtons[name], "BackgroundTransparency", act and 0.1 or 0.45)
			setProp(tabButtons[name], "TextColor3", c3(act and THEME.textPrimary or THEME.textMuted))
			if tabStrokes[name] then
				setProp(tabStrokes[name], "Color", c3(act and THEME.accent or THEME.border))
				setProp(tabStrokes[name], "Transparency", act and 0.35 or 0.9)
			end
		end
		if tabName == "Script Explorer" then
			dirty.explorer = true
		elseif tabName == "Debugger" then
			dirty.debugger = true
		else
			dirty.console = true
		end
		dirty.header = true
		self.refresh()
	end

	function self.setVisible(vis)
		state.visible = vis == true
		setProp(mainFrame, "Visible", state.visible and not state.minimized)
		setProp(miniPill, "Visible", state.visible and state.minimized)
	end

	function self.toggleVisible()
		self.setVisible(not state.visible)
		return state.visible
	end

	function self.isHeadless()
		return self.headless
	end

	-- Wire Top & Tabs
	for _, tName in ipairs(tabNames) do
		connect(tabButtons[tName].MouseButton1Click, function()
			self.selectTab(tName)
		end)
	end

	connect(minBtn.MouseButton1Click, function()
		state.minimized = true
		self.setVisible(true)
	end)

	connect(miniPill.MouseButton1Click, function()
		state.minimized = false
		self.setVisible(true)
	end)

	connect(closeBtn.MouseButton1Click, function()
		if type(onDestroyCallback) == "function" then
			onDestroyCallback()
		else
			self.destroy()
		end
	end)

	-- Wire Explorer controls
	connect(expScanBtn.MouseButton1Click, function()
		local ok, err = explorer.scanPlace()
		if not ok then
			showToast(tostring(err), THEME.warning)
		end
	end)

	connect(expDumpBtn.MouseButton1Click, function()
		local ok, err = explorer.dumpAllScripts()
		if not ok then
			showToast(tostring(err), THEME.warning)
		else
			showToast("Exporting to RobloxDump/...", THEME.accent)
		end
	end)

	connect(expCancelBtn.MouseButton1Click, function()
		if explorer.cancel() then
			showToast("Cancelling...", THEME.warning)
		end
	end)

	if type(expSearchBox.GetPropertyChangedSignal) == "function" then
		connect(expSearchBox:GetPropertyChangedSignal("Text"), function()
			state.expSearch = expSearchBox.Text or ""
			dirty.explorer = true
			self.refresh()
		end)
	else
		connect(expSearchBox.FocusLost, function()
			state.expSearch = expSearchBox.Text or ""
			dirty.explorer = true
			self.refresh()
		end)
	end

	for m, fb in pairs(expFilterBtns) do
		connect(fb.MouseButton1Click, function()
			state.expFilter = m
			dirty.explorer = true
			self.refresh()
		end)
	end

	connect(expSubSrcBtn.MouseButton1Click, function()
		state.expSubTab = "Source"
		renderExplorerDetail()
	end)
	connect(expSubPropBtn.MouseButton1Click, function()
		state.expSubTab = "Properties"
		renderExplorerDetail()
	end)
	connect(expSubRepBtn.MouseButton1Click, function()
		state.expSubTab = "Report"
		renderExplorerDetail()
	end)

	connect(expCopyPathBtn.MouseButton1Click, function()
		local rec = state.selectedScriptId and explorer.getScriptById(state.selectedScriptId) or nil
		if rec then
			copyWithFeedback(rec.RobloxPath or rec.FullName, "object path")
		end
	end)

	connect(expCopySrcBtn.MouseButton1Click, function()
		local rec = state.selectedScriptId and explorer.getScriptById(state.selectedScriptId) or nil
		if rec and rec.SourceAvailability == "Available" and rec.source then
			copyWithFeedback(rec.source, "source")
		else
			showToast("Source Unavailable", THEME.warning)
		end
	end)

	connect(expOpenEditorBtn.MouseButton1Click, function()
		local rec = state.selectedScriptId and explorer.getScriptById(state.selectedScriptId) or nil
		if not rec then
			return
		end
		local srcToLoad
		if rec.SourceAvailability == "Available" and type(rec.source) == "string" then
			srcToLoad = rec.source
			state.dbgSubMode = "Debug"
		else
			srcToLoad = string.format(
				"-- Source Unavailable for %s (%s)\n-- Roblox security boundary prevents reading .Source directly.\n-- You can write or paste test Luau code here to debug.\n",
				rec.FullName,
				rec.ClassName
			)
			state.dbgSubMode = "Edit"
		end
		debugger.loadScript({
			scriptId = rec.id,
			name = rec.Name .. ".lua",
			fullName = rec.FullName,
			className = rec.ClassName,
			source = srcToLoad,
		})
		setProp(dbgEditorBox, "Text", srcToLoad)
		self.selectTab("Debugger")
	end)

	-- Wire Debugger controls
	connect(dbgRunBtn.MouseButton1Click, function()
		if state.dbgSubMode == "Edit" then
			debugger.setSource(dbgEditorBox.Text or "")
			state.dbgSubMode = "Debug"
		end
		local ok, err = debugger.continueRun()
		if not ok then
			showToast("Run err: " .. tostring(err), THEME.danger)
		end
	end)

	connect(dbgPauseBtn.MouseButton1Click, function()
		if not debugger.pause() then
			showToast("Not running", THEME.textMuted)
		end
	end)

	connect(dbgStepIntoBtn.MouseButton1Click, function()
		if state.dbgSubMode == "Edit" then
			debugger.setSource(dbgEditorBox.Text or "")
			state.dbgSubMode = "Debug"
		end
		debugger.stepInto()
	end)

	connect(dbgStepOverBtn.MouseButton1Click, function()
		if state.dbgSubMode == "Edit" then
			debugger.setSource(dbgEditorBox.Text or "")
			state.dbgSubMode = "Debug"
		end
		debugger.stepOver()
	end)

	connect(dbgStepOutBtn.MouseButton1Click, function()
		debugger.stepOut()
	end)

	connect(dbgStopBtn.MouseButton1Click, function()
		debugger.stop()
		showToast("Stopped", THEME.textMuted)
	end)

	connect(dbgClearBpBtn.MouseButton1Click, function()
		debugger.clearBreakpoints()
		dirty.debugger = true
		self.refresh()
		showToast("Cleared breakpoints", THEME.textMuted)
	end)

	connect(dbgJumpBtn.MouseButton1Click, function()
		local ln = tonumber(dbgJumpBox.Text)
		if ln then
			state.dbgSubMode = "Debug"
			debugger.navigateToLine(ln)
			dirty.debugger = true
			self.refresh()
		end
	end)

	connect(dbgModeViewBtn.MouseButton1Click, function()
		if state.dbgSubMode == "Edit" then
			debugger.setSource(dbgEditorBox.Text or "")
		end
		state.dbgSubMode = "Debug"
		dirty.debugger = true
		self.refresh()
	end)

	connect(dbgModeEditBtn.MouseButton1Click, function()
		state.dbgSubMode = "Edit"
		setProp(dbgEditorBox, "Text", debugger.getSource())
		dirty.debugger = true
		self.refresh()
	end)

	connect(dbgApplyEditBtn.MouseButton1Click, function()
		debugger.setSource(dbgEditorBox.Text or "")
		state.dbgSubMode = "Debug"
		dirty.debugger = true
		self.refresh()
		showToast("Source applied", THEME.success)
	end)

	for key, btn in pairs(dbgRightTabs) do
		connect(btn.MouseButton1Click, function()
			state.dbgRightTab = key
			renderDebuggerRight()
		end)
	end

	connect(dbgWatchAddBtn.MouseButton1Click, function()
		local expr = dbgWatchInput.Text or ""
		if expr ~= "" then
			debugger.addWatch(expr)
			setProp(dbgWatchInput, "Text", "")
			renderDebuggerRight()
		end
	end)

	-- Wire Console controls
	if type(conSearchBox.GetPropertyChangedSignal) == "function" then
		connect(conSearchBox:GetPropertyChangedSignal("Text"), function()
			state.logSearch = conSearchBox.Text or ""
			dirty.console = true
			self.refresh()
		end)
	else
		connect(conSearchBox.FocusLost, function()
			state.logSearch = conSearchBox.Text or ""
			dirty.console = true
			self.refresh()
		end)
	end

	connect(conLevelBtn.MouseButton1Click, function()
		conLevelIdx = (conLevelIdx % #conLevelCycle) + 1
		state.logLevel = conLevelCycle[conLevelIdx]
		setProp(conLevelBtn, "Text", "Level: " .. state.logLevel)
		dirty.console = true
		self.refresh()
	end)

	connect(conClearBtn.MouseButton1Click, function()
		logger.clear()
		dirty.console = true
		dirty.header = true
		self.refresh()
	end)

	connect(conTxtBtn.MouseButton1Click, function()
		local res = logger.exportLogs("TXT")
		if res.ok then
			showToast("Saved " .. tostring(res.path), THEME.success)
		else
			compat.copyToClipboard(res.content)
			showToast("Export error; copied TXT", THEME.warning)
		end
	end)

	connect(conJsonBtn.MouseButton1Click, function()
		local res = logger.exportLogs("JSON")
		if res.ok then
			showToast("Saved " .. tostring(res.path), THEME.success)
		else
			compat.copyToClipboard(res.content)
			showToast("Export error; copied JSON", THEME.warning)
		end
	end)

	-- Window Dragging (TopBar & Touch) + RightShift Toggle
	if uis then
		local dragging = false
		local dragStart = nil
		local startPos = nil

		connect(topBar.InputBegan, function(input)
			pcall(function()
				if input.UserInputType == EnumLib.UserInputType.MouseButton1
					or input.UserInputType == EnumLib.UserInputType.Touch
				then
					dragging = true
					dragStart = input.Position
					startPos = mainFrame.Position
				end
			end)
		end)

		connect(uis.InputChanged, function(input)
			if not dragging or not dragStart or not startPos then
				return
			end
			pcall(function()
				if input.UserInputType == EnumLib.UserInputType.MouseMovement
					or input.UserInputType == EnumLib.UserInputType.Touch
				then
					local delta = input.Position - dragStart
					mainFrame.Position = u2(
						startPos.X.Scale,
						startPos.X.Offset + delta.X,
						startPos.Y.Scale,
						startPos.Y.Offset + delta.Y
					)
				end
			end)
		end)

		connect(uis.InputEnded, function(input)
			pcall(function()
				if input.UserInputType == EnumLib.UserInputType.MouseButton1
					or input.UserInputType == EnumLib.UserInputType.Touch
				then
					dragging = false
				end
			end)
		end)

		connect(uis.InputBegan, function(input, gameProcessed)
			if gameProcessed then
				return
			end
			pcall(function()
				if input.KeyCode == EnumLib.KeyCode.RightShift then
					self.toggleVisible()
				end
			end)
		end)
	end

	-- Subscriptions
	local unsubExp = explorer.subscribe(function(evType)
		dirty.explorer = true
		dirty.header = true
		if evType == "completed" then
			showToast("Explorer/Export finished", THEME.success)
		end
		scheduleFlush()
	end)

	local unsubDbg = debugger.subscribe(function()
		dirty.debugger = true
		dirty.header = true
		scheduleFlush()
	end)

	local unsubLog = logger.subscribe(function()
		dirty.console = true
		dirty.header = true
		scheduleFlush()
	end)

	function self.destroy()
		if destroyed then
			return
		end
		destroyed = true
		pcall(unsubExp)
		pcall(unsubDbg)
		pcall(unsubLog)
		for bucketKey, _ in pairs(dynamicConnections) do
			clearBucket(bucketKey)
		end
		for i = 1, #connections do
			pcall(function()
				connections[i]:Disconnect()
			end)
		end
		connections = {}
		pcall(function()
			screenGui:Destroy()
		end)
	end

	self.refresh()
	return self
end

return UI
