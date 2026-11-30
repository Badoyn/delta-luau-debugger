-- compat.lua
-- Runtime compatibility layer for Delta Executor, Roblox Luau VM, and test environments.
-- Resolves capabilities honestly without creating fake APIs.

local Compat = {}

local function safeCall(fn, ...)
	if type(fn) ~= "function" then
		return false, nil
	end
	return pcall(fn, ...)
end

--- Packs variadic arguments preserving embedded and trailing nils across Luau and Lua 5.1.
function Compat.pack(...)
	return { n = select("#", ...), ... }
end

local rawUnpack = table.unpack or unpack

--- Unpacks a packed table preserving embedded and trailing nils.
function Compat.unpack(tbl, i, j)
	local startIdx = i or 1
	local endIdx = j or tbl.n or #tbl
	if endIdx < startIdx then
		return
	end
	return rawUnpack(tbl, startIdx, endIdx)
end

--- Creates a compatibility context optionally bound to a custom environment table (for tests).
function Compat.new(customEnv)
	local self = {
		pack = Compat.pack,
		unpack = Compat.unpack,
	}

	local rawGetgenv = nil
	if customEnv and type(customEnv.getgenv) == "function" then
		rawGetgenv = customEnv.getgenv
	elseif type(_G) == "table" and type(_G.getgenv) == "function" then
		rawGetgenv = _G.getgenv
	elseif type(getfenv) == "function" then
		local okEnv, fenv = pcall(getfenv, 0)
		if okEnv and type(fenv) == "table" then
			local okG, gg = pcall(function()
				return fenv.getgenv
			end)
			if okG and type(gg) == "function" then
				rawGetgenv = gg
			end
		end
	end

	local genv = nil
	if rawGetgenv then
		local ok, res = pcall(rawGetgenv)
		if ok and type(res) == "table" then
			genv = res
		end
	end

	local fenv = nil
	if type(getfenv) == "function" then
		local ok, res = pcall(getfenv, 0)
		if ok and type(res) == "table" then
			fenv = res
		end
	end

	self.customEnv = customEnv
	self.genv = genv
	self.fenv = fenv
	self.globalEnv = _G

	--- Safely resolves a global symbol from customEnv -> genv -> fenv -> _G.
	function self.getGlobal(name)
		if self.customEnv ~= nil then
			local ok, val = pcall(function()
				return self.customEnv[name]
			end)
			if ok and val ~= nil then
				return val
			end
		end
		if self.genv ~= nil then
			local ok, val = pcall(function()
				return self.genv[name]
			end)
			if ok and val ~= nil then
				return val
			end
		end
		if self.fenv ~= nil then
			local ok, val = pcall(function()
				return self.fenv[name]
			end)
			if ok and val ~= nil then
				return val
			end
		end
		if type(self.globalEnv) == "table" then
			local ok, val = pcall(function()
				return self.globalEnv[name]
			end)
			if ok and val ~= nil then
				return val
			end
		end
		return nil
	end

	--- Safely writes a global symbol in the highest-priority writable environment.
	function self.setGlobal(name, value)
		local target = self.customEnv or self.genv or self.fenv or self.globalEnv
		if type(target) ~= "table" then
			return false, "no writable environment"
		end
		local ok, err = pcall(function()
			target[name] = value
		end)
		return ok, err
	end

	local osClock = os and os.clock or nil
	local osTime = os and os.time or nil
	local osDate = os and os.date or nil
	local tickFn = self.getGlobal("tick")
	local taskLib = self.getGlobal("task")
	local debugLib = self.getGlobal("debug") or debug
	local rawLoadstring = self.getGlobal("loadstring") or self.getGlobal("load")
	local rawSetfenv = self.getGlobal("setfenv") or setfenv
	local rawGetfenv = self.getGlobal("getfenv") or getfenv

	function self.clock()
		if type(osClock) == "function" then
			return osClock()
		end
		if type(tickFn) == "function" then
			return tickFn()
		end
		return 0
	end

	function self.epoch()
		if type(osTime) == "function" then
			return osTime()
		end
		if type(tickFn) == "function" then
			return math.floor(tickFn())
		end
		return 0
	end

	function self.formatTimestamp(epochSec, clockVal)
		local sec = epochSec or self.epoch()
		local clk = clockVal or self.clock()
		local ms = math.floor((clk % 1) * 1000)
		if ms < 0 then
			ms = 0
		elseif ms > 999 then
			ms = 999
		end
		if type(osDate) == "function" then
			local ok, formatted = pcall(osDate, "%H:%M:%S", sec)
			if ok and type(formatted) == "string" then
				return string.format("%s.%03d", formatted, ms)
			end
		end
		return string.format("%010d.%03d", math.floor(sec), ms)
	end

	function self.formatDateTime(epochSec)
		local sec = epochSec or self.epoch()
		if type(osDate) == "function" then
			local ok, formatted = pcall(osDate, "%Y-%m-%d %H:%M:%S", sec)
			if ok and type(formatted) == "string" then
				return formatted
			end
		end
		return tostring(sec)
	end

	function self.defer(fn, ...)
		if type(taskLib) == "table" and type(taskLib.defer) == "function" then
			local ok = pcall(taskLib.defer, fn, ...)
			if ok then
				return true
			end
		end
		return pcall(fn, ...)
	end

	function self.spawn(fn, ...)
		if type(taskLib) == "table" and type(taskLib.spawn) == "function" then
			local ok = pcall(taskLib.spawn, fn, ...)
			if ok then
				return true
			end
		end
		return pcall(fn, ...)
	end

	function self.yieldFrame()
		if type(taskLib) == "table" and type(taskLib.wait) == "function" then
			taskLib.wait()
			return true
		end
		local runSvc = self.getService("RunService")
		if runSvc and runSvc.Heartbeat and type(runSvc.Heartbeat.Wait) == "function" then
			runSvc.Heartbeat:Wait()
			return true
		end
		return false
	end

	function self.getGame()
		return self.getGlobal("game")
	end

	function self.cloneRef(obj)
		local cr = self.getGlobal("cloneref")
		if type(cr) == "function" and obj ~= nil then
			local ok, cloned = pcall(cr, obj)
			if ok and cloned ~= nil then
				return cloned
			end
		end
		return obj
	end

	function self.getService(serviceName)
		local gameObj = self.getGame()
		if gameObj == nil then
			return nil
		end
		local ok, svc = pcall(function()
			return gameObj:GetService(serviceName)
		end)
		if ok and svc ~= nil then
			return self.cloneRef(svc)
		end
		return nil
	end

	function self.getExecutorName()
		local idFn = self.getGlobal("identifyexecutor") or self.getGlobal("getexecutorname")
		if type(idFn) == "function" then
			local ok, name, version = pcall(idFn)
			if ok and type(name) == "string" and name ~= "" then
				if type(version) == "string" and version ~= "" then
					return name .. " " .. version
				end
				return name
			end
		end
		if type(self.getGlobal("getgenv")) == "function" then
			return "Executor (Luau)"
		end
		return "Standard Lua/Luau"
	end

	--- Compiles Lua/Luau source with optional chunkname and environment table.
	function self.compileChunk(source, chunkName, envTbl)
		if type(rawLoadstring) ~= "function" then
			return nil, "loadstring/load unavailable in runtime"
		end
		local fn, err = rawLoadstring(source, chunkName or "DebuggerChunk")
		if not fn then
			return nil, tostring(err or "syntax error")
		end
		if type(envTbl) == "table" and type(rawSetfenv) == "function" then
			local okEnv, envErr = pcall(rawSetfenv, fn, envTbl)
			if not okEnv then
				return nil, tostring(envErr)
			end
		end
		return fn, nil
	end

	function self.getDebugLib()
		return debugLib
	end

	function self.getSetfenv()
		return rawSetfenv
	end

	function self.getGetfenv()
		return rawGetfenv
	end

	function self.detectCapabilities()
		local synTbl = self.getGlobal("syn")
		local setclipboard = self.getGlobal("setclipboard")
			or self.getGlobal("toclipboard")
			or (type(synTbl) == "table" and synTbl.write_clipboard)
			or nil
		local gethui = self.getGlobal("gethui")
		local protectGui = self.getGlobal("protectgui")
			or (type(synTbl) == "table" and synTbl.protect_gui)
			or nil
		local writefile = self.getGlobal("writefile")
		local appendfile = self.getGlobal("appendfile")
		local readfile = self.getGlobal("readfile")
		local isfile = self.getGlobal("isfile")
		local isfolder = self.getGlobal("isfolder")
		local makefolder = self.getGlobal("makefolder")
		local listfiles = self.getGlobal("listfiles")
		local delfile = self.getGlobal("delfile")

		local dbg = type(debugLib) == "table" and debugLib or {}
		local hasDebugInfo = type(dbg.info) == "function"
		local hasDebugTraceback = type(dbg.traceback) == "function"
		local hasDebugGetInfo = type(dbg.getinfo) == "function"
		local hasDebugGetUpvalues = type(dbg.getupvalues) == "function" or type(dbg.getupvalue) == "function"
		local hasDebugGetStack = type(dbg.getstack) == "function"
		local hasDebugGetConstants = type(dbg.getconstants) == "function"
		local hasDebugSetHook = type(dbg.sethook) == "function"
		local hasDebugGetLocal = type(dbg.getlocal) == "function"

		local getscripts = self.getGlobal("getscripts")
		local getloadedmodules = self.getGlobal("getloadedmodules")
		local getnilinstances = self.getGlobal("getnilinstances")
		local getsenv = self.getGlobal("getsenv")

		local scriptContext = self.getService("ScriptContext")
		local logService = self.getService("LogService")

		return {
			executor = self.getExecutorName(),
			gethui = type(gethui) == "function" and gethui or nil,
			protectGui = type(protectGui) == "function" and protectGui or nil,
			setclipboard = type(setclipboard) == "function" and setclipboard or nil,
			writefile = type(writefile) == "function" and writefile or nil,
			appendfile = type(appendfile) == "function" and appendfile or nil,
			readfile = type(readfile) == "function" and readfile or nil,
			isfile = type(isfile) == "function" and isfile or nil,
			isfolder = type(isfolder) == "function" and isfolder or nil,
			makefolder = type(makefolder) == "function" and makefolder or nil,
			listfiles = type(listfiles) == "function" and listfiles or nil,
			delfile = type(delfile) == "function" and delfile or nil,
			getscripts = type(getscripts) == "function" and getscripts or nil,
			getloadedmodules = type(getloadedmodules) == "function" and getloadedmodules or nil,
			getnilinstances = type(getnilinstances) == "function" and getnilinstances or nil,
			getsenv = type(getsenv) == "function" and getsenv or nil,
			hasInstance = self.getGlobal("Instance") ~= nil,
			hasGame = self.getGame() ~= nil,
			hasTask = type(taskLib) == "table",
			hasLoadstring = type(rawLoadstring) == "function",
			hasSetfenv = type(rawSetfenv) == "function",
			hasDebugInfo = hasDebugInfo,
			hasDebugTraceback = hasDebugTraceback,
			hasDebugGetInfo = hasDebugGetInfo,
			hasDebugGetUpvalues = hasDebugGetUpvalues,
			hasDebugGetStack = hasDebugGetStack,
			hasDebugGetConstants = hasDebugGetConstants,
			hasDebugSetHook = hasDebugSetHook,
			hasDebugGetLocal = hasDebugGetLocal,
			hasScriptContextError = scriptContext ~= nil and scriptContext.Error ~= nil,
			hasLogServiceMessageOut = logService ~= nil and logService.MessageOut ~= nil,
		}
	end

	self.caps = self.detectCapabilities()

	function self.refreshCapabilities()
		self.caps = self.detectCapabilities()
		return self.caps
	end

	function self.copyToClipboard(text)
		local clip = self.caps.setclipboard
		if type(clip) ~= "function" then
			return false, "clipboard API unavailable"
		end
		local ok, err = safeCall(clip, tostring(text or ""))
		if not ok then
			return false, tostring(err)
		end
		return true, "clipboard"
	end

	--- Recursively creates every segment of a relative folder path (required on Delta/Android).
	function self.ensureFolderPath(folderPath)
		local isfolder = self.caps.isfolder
		local makefolder = self.caps.makefolder
		if type(makefolder) ~= "function" then
			return false, "makefolder unavailable"
		end
		local norm = string.gsub(tostring(folderPath or ""), "\\", "/")
		norm = string.gsub(norm, "/+", "/")
		norm = string.gsub(norm, "^/", "")
		norm = string.gsub(norm, "/$", "")
		if norm == "" then
			return true, nil
		end

		local accum = ""
		for seg in string.gmatch(norm, "[^/]+") do
			accum = (accum == "") and seg or (accum .. "/" .. seg)
			local exists = false
			if type(isfolder) == "function" then
				local okCheck, res = safeCall(isfolder, accum)
				exists = okCheck and res == true
			end
			if not exists then
				local okMk, errMk = safeCall(makefolder, accum)
				if not okMk then
					-- Re-check in case directory was created concurrently or already existed
					if type(isfolder) == "function" then
						local okAgain, existsAgain = safeCall(isfolder, accum)
						if not (okAgain and existsAgain) then
							return false, tostring(errMk)
						end
					else
						return false, tostring(errMk)
					end
				end
			end
		end
		return true, nil
	end

	function self.writeFileSafe(filePath, content, append)
		local wf = self.caps.writefile
		local af = self.caps.appendfile
		if append and type(af) == "function" then
			local isf = self.caps.isfile
			local exists = false
			if type(isf) == "function" then
				local okIs, res = safeCall(isf, filePath)
				exists = okIs and res == true
			end
			if exists then
				local okApp, err = safeCall(af, filePath, tostring(content or ""))
				return okApp, err
			end
		end
		if type(wf) ~= "function" then
			return false, "writefile unavailable"
		end
		local dir = string.match(tostring(filePath), "^(.*)/[^/]+$")
		if dir and dir ~= "" then
			local okDir, errDir = self.ensureFolderPath(dir)
			if not okDir then
				return false, errDir
			end
		end
		local ok, err = safeCall(wf, filePath, tostring(content or ""))
		return ok, err
	end

	function self.readFileSafe(filePath)
		local rf = self.caps.readfile
		if type(rf) ~= "function" then
			return false, "readfile unavailable"
		end
		local ok, res = safeCall(rf, filePath)
		if not ok then
			return false, tostring(res)
		end
		return true, res
	end

	--- Reads an Instance property safely via pcall.
	function self.readPropertySafe(inst, propName)
		if inst == nil then
			return false, nil
		end
		local ok, val = pcall(function()
			return inst[propName]
		end)
		if not ok then
			return false, val
		end
		return true, val
	end

	--- Safely reads script.Source using ONLY authorized Roblox APIs (never bypasses security boundaries).
	function self.readScriptSourceSafe(inst)
		if inst == nil then
			return false, nil, "nil instance"
		end
		local ok, src = pcall(function()
			return inst.Source
		end)
		if not ok then
			return false, nil, tostring(src or "Source Unavailable")
		end
		if type(src) ~= "string" then
			return false, nil, "Source Unavailable"
		end
		return true, src, nil
	end

	function self.getGuiParent()
		if type(self.caps.gethui) == "function" then
			local ok, hui = safeCall(self.caps.gethui)
			if ok and hui ~= nil then
				return hui, "gethui"
			end
		end

		local coreGui = self.getService("CoreGui")
		if coreGui ~= nil then
			return coreGui, "CoreGui"
		end

		local players = self.getService("Players")
		if players ~= nil then
			local okLp, lp = pcall(function()
				return players.LocalPlayer
			end)
			if okLp and lp ~= nil then
				local okPg, pg = pcall(function()
					return lp:FindFirstChildOfClass("PlayerGui") or lp:WaitForChild("PlayerGui", 2)
				end)
				if okPg and pg ~= nil then
					return pg, "PlayerGui"
				end
			end
		end

		return nil, "unavailable"
	end

	return self
end

return Compat
