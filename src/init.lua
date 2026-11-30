-- init.lua
-- Entry point for Delta Custom Luau Debugger & Script Exporter.

local function loadDep(modName)
	local req = require
	if type(req) == "function" then
		local ok1, m1 = pcall(req, modName)
		if ok1 and type(m1) == "table" then
			return m1
		end
		local ok2, m2 = pcall(req, "./" .. modName)
		if ok2 and type(m2) == "table" then
			return m2
		end
		local ok3, m3 = pcall(req, "src." .. modName)
		if ok3 and type(m3) == "table" then
			return m3
		end
		error("DeltaLuauDebugger: unable to load module '" .. tostring(modName) .. "': " .. tostring(m1))
	end
	error("DeltaLuauDebugger: require() is unavailable")
end

local Compat = loadDep("compat")
local JSON = loadDep("json")
local Utils = loadDep("utils")
local Logger = loadDep("logger")
local Explorer = loadDep("explorer")
local Debugger = loadDep("debugger")
local UI = loadDep("ui")

local DeltaLuauDebugger = {
	VERSION = "1.0.0",
	Compat = Compat,
	JSON = JSON,
	Utils = Utils,
	Logger = Logger,
	Explorer = Explorer,
	Debugger = Debugger,
	UI = UI,
}

function DeltaLuauDebugger.new(opts)
	local options = opts or {}
	local compat = Compat.new(options.env)
	local logger = Logger.new(compat, Utils, JSON, options)
	local explorer = Explorer.new(compat, Utils, JSON, logger, options)
	local debugger = Debugger.new(compat, Utils, logger, options)

	local instance = {
		compat = compat,
		logger = logger,
		explorer = explorer,
		debugger = debugger,
		ui = nil,
	}

	local destroyed = false

	function instance.start()
		if destroyed then
			return false, "destroyed"
		end
		logger.log("INFO", "Init", "Delta Luau Debugger initialized (" .. tostring(compat.caps.executor) .. ")")
		if options.ui ~= false and not instance.ui then
			instance.ui = UI.new({
				compat = compat,
				utils = Utils,
				logger = logger,
				explorer = explorer,
				debugger = debugger,
				onDestroy = function()
					instance.destroy()
				end,
			})
		end
		if options.autoScan then
			explorer.scanPlace({ sync = options.sync == true })
		end
		return true
	end

	function instance.destroy()
		if destroyed then
			return
		end
		destroyed = true
		pcall(explorer.cancel)
		pcall(debugger.destroy)
		if instance.ui then
			pcall(instance.ui.destroy)
			instance.ui = nil
		end
		local reg = compat.genv or compat.customEnv or compat.globalEnv
		if type(reg) == "table" and reg.__DeltaLuauDebugger == instance then
			pcall(function()
				reg.__DeltaLuauDebugger = nil
			end)
		end
	end

	function instance.isDestroyed()
		return destroyed
	end

	function instance.selectTab(name)
		if instance.ui then
			instance.ui.selectTab(name)
		end
	end

	function instance.toggleUI()
		if instance.ui then
			return instance.ui.toggleVisible()
		end
		return false
	end

	return instance
end

local activeSingleton = nil

function DeltaLuauDebugger.start(opts)
	local options = opts or {}
	local probe = Compat.new(options.env)
	local reg = probe.genv or probe.customEnv or probe.globalEnv

	if activeSingleton and not activeSingleton.isDestroyed() then
		pcall(activeSingleton.destroy)
		activeSingleton = nil
	end

	if type(reg) == "table" and reg.__DeltaLuauDebugger then
		local prev = reg.__DeltaLuauDebugger
		if type(prev) == "table" and type(prev.destroy) == "function" then
			pcall(prev.destroy)
		end
	end

	local inst = DeltaLuauDebugger.new(options)
	activeSingleton = inst
	if type(reg) == "table" then
		pcall(function()
			reg.__DeltaLuauDebugger = inst
		end)
	end
	inst.start()
	return inst
end

function DeltaLuauDebugger.destroy()
	if activeSingleton then
		activeSingleton.destroy()
		activeSingleton = nil
	end
end

return DeltaLuauDebugger
