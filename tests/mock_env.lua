-- mock_env.lua
-- Realistic Roblox + Delta Executor mock environment for unit & UI integration tests.

local MockEnv = {}

local function makeSignal()
	local sig = {}
	local listeners = {}
	function sig:Connect(fn)
		local entry = { fn = fn, active = true }
		listeners[#listeners + 1] = entry
		return {
			Disconnect = function()
				entry.active = false
			end,
		}
	end
	function sig:Fire(...)
		for i = 1, #listeners do
			local entry = listeners[i]
			if entry.active then
				entry.fn(...)
			end
		end
	end
	return sig
end

function MockEnv.create(opts)
	local options = opts or {}
	local env = {}
	local files = {}
	local folders = {}
	local clipboardHistory = {}
	local deferredQueue = {}

	local EnumMock = setmetatable({}, {
		__index = function(t, k)
			local sub = setmetatable({}, {
				__index = function(st, sk)
					local val = k .. "." .. sk
					st[sk] = val
					return val
				end,
			})
			t[k] = sub
			return sub
		end,
	})

	local Color3Mock = {
		fromRGB = function(r, g, b)
			return { r = r, g = g, b = b, kind = "Color3" }
		end,
	}
	local UDimMock = {
		new = function(s, o)
			return { Scale = s, Offset = o, kind = "UDim" }
		end,
	}
	local UDim2Mock = {
		new = function(xs, xo, ys, yo)
			return {
				X = { Scale = xs, Offset = xo },
				Y = { Scale = ys, Offset = yo },
				kind = "UDim2",
			}
		end,
	}
	local Vector2Mock = {
		new = function(x, y)
			return { X = x, Y = y, kind = "Vector2" }
		end,
	}

	local function createInstance(className, name)
		local children = {}
		local propSignals = {}
		local attrs = {}
		local tags = {}
		local protectedProps = {}
		local rawProps = {
			ClassName = className,
			Name = name or className,
			Visible = true,
			Text = "",
			Parent = nil,
			Archivable = true,
		}

		local inst = {
			_children = children,
			_protected = protectedProps,
			MouseButton1Click = makeSignal(),
			MouseEnter = makeSignal(),
			MouseLeave = makeSignal(),
			FocusLost = makeSignal(),
			InputBegan = makeSignal(),
			InputEnded = makeSignal(),
		}

		function inst:IsA(cls)
			if rawProps.ClassName == cls then
				return true
			end
			if cls == "LuaSourceContainer" then
				return rawProps.ClassName == "Script"
					or rawProps.ClassName == "LocalScript"
					or rawProps.ClassName == "ModuleScript"
			end
			return false
		end

		function inst:GetChildren()
			local copy = {}
			for i = 1, #children do
				copy[i] = children[i]
			end
			return copy
		end

		function inst:FindFirstChild(childName, recursive)
			for i = 1, #children do
				if children[i].Name == childName then
					return children[i]
				end
				if recursive then
					local found = children[i]:FindFirstChild(childName, true)
					if found then
						return found
					end
				end
			end
			return nil
		end

		function inst:FindFirstChildOfClass(cls)
			for i = 1, #children do
				if children[i].ClassName == cls then
					return children[i]
				end
			end
			return nil
		end

		function inst:WaitForChild(childName)
			return self:FindFirstChild(childName)
		end

		function inst:GetFullName()
			local parts = {}
			local cur = self
			local guard = 0
			while cur ~= nil and guard < 64 do
				guard = guard + 1
				parts[#parts + 1] = cur.Name
				cur = cur.Parent
			end
			local rev = {}
			for i = #parts, 1, -1 do
				rev[#rev + 1] = parts[i]
			end
			return table.concat(rev, ".")
		end

		function inst:GetAttributes()
			return attrs
		end

		function inst:SetAttribute(k, v)
			attrs[k] = v
		end

		function inst:GetTags()
			return tags
		end

		function inst:GetPropertyChangedSignal(prop)
			if not propSignals[prop] then
				propSignals[prop] = makeSignal()
			end
			return propSignals[prop]
		end

		function inst:Destroy()
			for i = #children, 1, -1 do
				children[i]:Destroy()
			end
			local p = rawProps.Parent
			if p and p._children then
				for i = #p._children, 1, -1 do
					if p._children[i] == self then
						table.remove(p._children, i)
					end
				end
			end
			rawProps.Parent = nil
		end

		setmetatable(inst, {
			__index = function(_, k)
				if protectedProps[k] then
					error("The current thread cannot read '" .. tostring(k) .. "' (lacking capability Plugin)")
				end
				if rawProps[k] ~= nil then
					return rawProps[k]
				end
				for i = 1, #children do
					if children[i].Name == k then
						return children[i]
					end
				end
				return nil
			end,
			__newindex = function(selfInst, k, v)
				if k == "Parent" then
					local oldParent = rawProps.Parent
					if oldParent and oldParent._children then
						for i = #oldParent._children, 1, -1 do
							if oldParent._children[i] == selfInst then
								table.remove(oldParent._children, i)
							end
						end
					end
					rawProps.Parent = v
					if v and v._children then
						v._children[#v._children + 1] = selfInst
					end
				else
					rawProps[k] = v
				end
				if propSignals[k] then
					propSignals[k]:Fire()
				end
			end,
		})

		return inst
	end

	local gameObj = createInstance("DataModel", "game")
	gameObj.PlaceId = 123456789
	gameObj.GameId = 987654321

	local hui = createInstance("Folder", "HiddenUI")
	local coreGui = createInstance("CoreGui", "CoreGui")
	coreGui.Parent = gameObj

	local sss = createInstance("ServerScriptService", "ServerScriptService")
	sss.Parent = gameObj
	local starterPlayer = createInstance("StarterPlayer", "StarterPlayer")
	starterPlayer.Parent = gameObj
	local starterGui = createInstance("StarterGui", "StarterGui")
	starterGui.Parent = gameObj
	local repStorage = createInstance("ReplicatedStorage", "ReplicatedStorage")
	repStorage.Parent = gameObj
	local playersSvc = createInstance("Players", "Players")
	playersSvc.Parent = gameObj
	local localPlayer = createInstance("Player", "LocalPlayer")
	localPlayer.Parent = playersSvc
	playersSvc.LocalPlayer = localPlayer
	local playerGui = createInstance("PlayerGui", "PlayerGui")
	playerGui.Parent = localPlayer

	local scriptContextSvc = {
		ClassName = "ScriptContext",
		Error = makeSignal(),
	}
	local logSvc = {
		ClassName = "LogService",
		MessageOut = makeSignal(),
	}
	local uisSvc = {
		InputBegan = makeSignal(),
		InputChanged = makeSignal(),
		InputEnded = makeSignal(),
	}
	local runSvc = {
		Heartbeat = makeSignal(),
	}

	local services = {
		ServerScriptService = sss,
		StarterPlayer = starterPlayer,
		StarterGui = starterGui,
		ReplicatedStorage = repStorage,
		CoreGui = coreGui,
		Players = playersSvc,
		ScriptContext = scriptContextSvc,
		LogService = logSvc,
		UserInputService = uisSvc,
		RunService = runSvc,
	}

	function gameObj:GetService(name)
		return services[name]
	end

	-- Populate realistic Place scripts (including protected Source)
	if not options.emptyPlace then
		local srvMain = createInstance("Script", "GameServer")
		srvMain._protected.Source = true -- Server scripts have no client Source
		srvMain.Disabled = false
		srvMain.Parent = sss

		local spScripts = createInstance("StarterPlayerScripts", "StarterPlayerScripts")
		spScripts.Parent = starterPlayer
		local camCtrl = createInstance("LocalScript", "CameraController")
		camCtrl.Source = [[local function computeOffset(dist, height)
	local total = dist + height
	return total * 2
end
local d = 5
local h = 3
local res = computeOffset(d, h)
print("Camera offset:", res)
return res]]
		camCtrl:SetAttribute("Version", "1.2")
		camCtrl.Parent = spScripts

		local hudScript = createInstance("LocalScript", "HudController")
		hudScript._protected.Source = true -- Security boundary check
		hudScript.Parent = starterGui

		local sharedFolder = createInstance("Folder", "Shared")
		sharedFolder.Parent = repStorage

		local cfgMod1 = createInstance("ModuleScript", "Config")
		cfgMod1.Source = "local Config = { MaxPlayers = 16, Mode = 'Arena' }\nreturn Config"
		cfgMod1.Parent = sharedFolder

		-- Intentional duplicate sibling name to test non-overwriting export
		local cfgMod2 = createInstance("ModuleScript", "Config")
		cfgMod2.Source = "local Config2 = { Debug = true }\nreturn Config2"
		cfgMod2.Parent = sharedFolder
	end

	env.game = gameObj
	env.Instance = { new = createInstance }
	env.Color3 = Color3Mock
	env.UDim2 = UDim2Mock
	env.UDim = UDimMock
	env.Vector2 = Vector2Mock
	env.Enum = EnumMock
	env.loadstring = loadstring or load
	env.setfenv = setfenv
	env.getfenv = getfenv

	-- Standard Lua/Luau libraries for standalone chunk setfenv tests
	env.string = string
	env.table = table
	env.math = math
	env.coroutine = coroutine
	env.os = os
	env.pcall = pcall
	env.xpcall = xpcall
	env.pairs = pairs
	env.ipairs = ipairs
	env.next = next
	env.select = select
	env.unpack = unpack
	env.tostring = tostring
	env.tonumber = tonumber
	env.type = type
	env.error = error
	env.assert = assert
	env.setmetatable = setmetatable
	env.getmetatable = getmetatable
	env.rawget = rawget
	env.rawset = rawset
	env.print = print
	env.require = require
	env._G = env

	-- Luau-faithful debug table (has info/traceback, lacks Lua 5.1 sethook/getlocal)
	env.debug = {
		traceback = debug and debug.traceback or nil,
		info = function(level, what)
			if not (debug and debug.getinfo) then
				return nil
			end
			local info = debug.getinfo((level or 1) + 1, "Snl")
			if not info then
				return nil
			end
			return info.short_src, info.currentline, info.name
		end,
	}

	env.getgenv = function()
		return env
	end
	env.identifyexecutor = function()
		return "Delta", "2.654"
	end
	env.cloneref = function(obj)
		return obj
	end
	env.gethui = function()
		return hui
	end
	env.setclipboard = function(txt)
		clipboardHistory[#clipboardHistory + 1] = txt
	end
	env.writefile = function(path, content)
		-- Enforce parent folder existence to catch broken mkdir paths just like Android/Delta!
		local dir = string.match(path, "^(.*)/[^/]+$")
		if dir and dir ~= "" and not folders[dir] then
			error("parent folder does not exist: " .. tostring(dir))
		end
		files[path] = content
	end
	env.appendfile = function(path, content)
		files[path] = (files[path] or "") .. content
	end
	env.readfile = function(path)
		if files[path] == nil then
			error("file not found: " .. tostring(path))
		end
		return files[path]
	end
	env.isfile = function(path)
		return files[path] ~= nil
	end
	env.isfolder = function(path)
		return folders[path] == true
	end
	env.makefolder = function(path)
		local parentDir = string.match(path, "^(.*)/[^/]+$")
		if parentDir and parentDir ~= "" and not folders[parentDir] then
			error("cannot makefolder without parent: " .. tostring(parentDir))
		end
		folders[path] = true
	end

	env.task = {
		defer = function(fn, ...)
			local args = { n = select("#", ...), ... }
			deferredQueue[#deferredQueue + 1] = function()
				local rawUnpack = table.unpack or unpack
				fn(rawUnpack(args, 1, args.n))
			end
		end,
		spawn = function(fn, ...)
			fn(...)
		end,
		wait = function() end,
	}

	env._flushDeferred = function()
		local guard = 0
		while #deferredQueue > 0 and guard < 100 do
			guard = guard + 1
			local batch = deferredQueue
			deferredQueue = {}
			for i = 1, #batch do
				batch[i]()
			end
		end
	end

	env._files = files
	env._folders = folders
	env._clipboard = clipboardHistory
	env._hui = hui
	env._scriptContext = scriptContextSvc
	env._logService = logSvc
	env._createInstance = createInstance

	return env
end

return MockEnv
