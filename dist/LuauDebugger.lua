-- Delta Custom Luau Debugger & Script Exporter (Standalone Executor Script)
-- Execute directly in Delta Executor to open Script Explorer & Luau Debugger.

local DeltaLuauDebugger = (function()
-- Delta Custom Luau Debugger & Script Exporter (Bundled Module)
-- Returns the DeltaLuauDebugger table.

return (function()
	local __MODULE_CACHE = {}
	local __MODULE_LOADERS = {}
	local __ORIG_REQUIRE = require

	local function require(name)
		local key = string.gsub(tostring(name), "^%./", "")
		key = string.gsub(key, "^src%.", "")
		if __MODULE_CACHE[key] ~= nil then
			return __MODULE_CACHE[key]
		end
		local loader = __MODULE_LOADERS[key]
		if loader then
			local mod = loader()
			__MODULE_CACHE[key] = mod
			return mod
		end
		if type(__ORIG_REQUIRE) == "function" then
			return __ORIG_REQUIRE(name)
		end
		error("DeltaLuauDebugger: module not found: " .. tostring(name))
	end

	__MODULE_LOADERS['compat'] = function()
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
	end

	__MODULE_LOADERS['json'] = function()
		-- json.lua
		-- Safe, dependency-free JSON encoder compatible with Luau and Lua 5.1.
		-- Handles cycles, non-finite numbers, userdata/Instance references, and deterministic key ordering.

		local JSON = {}

		local ESCAPE_MAP = {
			['"'] = '\\"',
			["\\"] = "\\\\",
			["\b"] = "\\b",
			["\f"] = "\\f",
			["\n"] = "\\n",
			["\r"] = "\\r",
			["\t"] = "\\t",
		}

		local function escapeString(str)
			local escaped = string.gsub(str, '[%z\1-\31\\"]', function(ch)
				local mapped = ESCAPE_MAP[ch]
				if mapped then
					return mapped
				end
				return string.format("\\u%04x", string.byte(ch))
			end)
			return '"' .. escaped .. '"'
		end

		local function isArray(tbl)
			local count = 0
			local maxIdx = 0
			for k, _ in pairs(tbl) do
				if type(k) ~= "number" or k < 1 or k % 1 ~= 0 then
					return false, 0
				end
				if k > maxIdx then
					maxIdx = k
				end
				count = count + 1
			end
			if count == 0 then
				return true, 0
			end
			if maxIdx ~= count then
				return false, 0
			end
			return true, maxIdx
		end

		local function encodeValue(val, out, visited, depth, maxDepth, indentStr, level)
			local t = type(val)

			if val == nil then
				out[#out + 1] = "null"
				return
			elseif t == "boolean" then
				out[#out + 1] = val and "true" or "false"
				return
			elseif t == "number" then
				if val ~= val or val == math.huge or val == -math.huge then
					out[#out + 1] = "null"
				else
					out[#out + 1] = tostring(val)
				end
				return
			elseif t == "string" then
				out[#out + 1] = escapeString(val)
				return
			elseif t ~= "table" then
				local okStr, s = pcall(tostring, val)
				out[#out + 1] = escapeString("<" .. t .. (okStr and s ~= "" and (": " .. s) or "") .. ">")
				return
			end

			if visited[val] then
				out[#out + 1] = '"<circular>"'
				return
			end
			if depth >= maxDepth then
				out[#out + 1] = '"<max_depth>"'
				return
			end

			visited[val] = true

			local arr, arrLen = isArray(val)
			if arr then
				if arrLen == 0 then
					out[#out + 1] = "[]"
					visited[val] = nil
					return
				end
				out[#out + 1] = "["
				for i = 1, arrLen do
					if i > 1 then
						out[#out + 1] = ","
					end
					if indentStr then
						out[#out + 1] = "\n" .. string.rep(indentStr, level + 1)
					end
					encodeValue(val[i], out, visited, depth + 1, maxDepth, indentStr, level + 1)
				end
				if indentStr then
					out[#out + 1] = "\n" .. string.rep(indentStr, level)
				end
				out[#out + 1] = "]"
			else
				local keys = {}
				for k, _ in pairs(val) do
					keys[#keys + 1] = k
				end
				if #keys == 0 then
					out[#out + 1] = "{}"
					visited[val] = nil
					return
				end
				table.sort(keys, function(a, b)
					return tostring(a) < tostring(b)
				end)
				out[#out + 1] = "{"
				for idx = 1, #keys do
					local k = keys[idx]
					if idx > 1 then
						out[#out + 1] = ","
					end
					if indentStr then
						out[#out + 1] = "\n" .. string.rep(indentStr, level + 1)
					end
					out[#out + 1] = escapeString(tostring(k))
					out[#out + 1] = indentStr and ": " or ":"
					encodeValue(val[k], out, visited, depth + 1, maxDepth, indentStr, level + 1)
				end
				if indentStr then
					out[#out + 1] = "\n" .. string.rep(indentStr, level)
				end
				out[#out + 1] = "}"
			end

			visited[val] = nil
		end

		--- Encodes a Lua/Luau value into a JSON string.
		function JSON.encode(value, opts)
			local options = opts or {}
			local maxDepth = options.maxDepth or 24
			local indentStr = nil
			if options.pretty then
				indentStr = type(options.indent) == "string" and options.indent or "  "
			end
			local out = {}
			encodeValue(value, out, {}, 0, maxDepth, indentStr, 0)
			return table.concat(out)
		end

		return JSON
	end

	__MODULE_LOADERS['utils'] = function()
		-- utils.lua
		-- Shared utilities: ring buffer, path sanitization, value formatting, Luau syntax highlighting.

		local Utils = {}

		--- Creates an O(1) bounded ring buffer storing items in insertion order.
		function Utils.createRingBuffer(maxSize)
			local cap = math.max(1, tonumber(maxSize) or 200)
			local buf = {}
			local storage = {}
			local head = 1
			local count = 0
			local byId = {}

			local function indexAt(offset)
				return ((head - 1 + offset) % cap) + 1
			end

			function buf.push(item)
				if count == cap then
					local evicted = storage[head]
					if evicted and evicted.id ~= nil then
						byId[evicted.id] = nil
					end
					storage[head] = item
					head = (head % cap) + 1
				else
					local pos = indexAt(count)
					storage[pos] = item
					count = count + 1
				end
				if item and item.id ~= nil then
					byId[item.id] = item
				end
				return item
			end

			function buf.getAll(newestFirst)
				local res = {}
				if newestFirst then
					for i = count - 1, 0, -1 do
						res[#res + 1] = storage[indexAt(i)]
					end
				else
					for i = 0, count - 1 do
						res[#res + 1] = storage[indexAt(i)]
					end
				end
				return res
			end

			function buf.getById(id)
				return byId[id]
			end

			function buf.count()
				return count
			end

			function buf.clear()
				storage = {}
				byId = {}
				head = 1
				count = 0
			end

			return buf
		end

		function Utils.escapeRichText(str)
			local s = tostring(str or "")
			s = string.gsub(s, "&", "&amp;")
			s = string.gsub(s, "<", "&lt;")
			s = string.gsub(s, ">", "&gt;")
			return s
		end

		function Utils.containsPlain(haystack, needle)
			if type(needle) ~= "string" or needle == "" then
				return true
			end
			if type(haystack) ~= "string" or haystack == "" then
				return false
			end
			return string.find(string.lower(haystack), string.lower(needle), 1, true) ~= nil
		end

		function Utils.truncate(str, maxLen, suffix)
			local s = tostring(str or "")
			local limit = maxLen or 120
			if #s <= limit then
				return s
			end
			local tail = suffix or "..."
			local cut = math.max(0, limit - #tail)
			return string.sub(s, 1, cut) .. tail
		end

		function Utils.formatBytes(bytes)
			local n = tonumber(bytes) or 0
			if n < 1024 then
				return string.format("%d B", math.floor(n))
			elseif n < 1024 * 1024 then
				return string.format("%.1f KB", n / 1024)
			end
			return string.format("%.2f MB", n / (1024 * 1024))
		end

		function Utils.countLines(str)
			if type(str) ~= "string" or str == "" then
				return 0
			end
			local count = 1
			local pos = 1
			while true do
				local found = string.find(str, "\n", pos, true)
				if not found then
					break
				end
				count = count + 1
				pos = found + 1
			end
			return count
		end

		function Utils.splitLines(str)
			local lines = {}
			if type(str) ~= "string" or str == "" then
				return lines
			end
			local normalized = string.gsub(str, "\r\n", "\n")
			normalized = string.gsub(normalized, "\r", "\n")
			local pos = 1
			while true do
				local nl = string.find(normalized, "\n", pos, true)
				if not nl then
					lines[#lines + 1] = string.sub(normalized, pos)
					break
				end
				lines[#lines + 1] = string.sub(normalized, pos, nl - 1)
				pos = nl + 1
			end
			return lines
		end

		--- Sanitizes a single folder or file name segment safely across Android/Windows/Executor filesystems.
		function Utils.sanitizePathSegment(name, fallback)
			local s = tostring(name or fallback or "Item")
			-- Replace filesystem-forbidden characters and control chars
			s = string.gsub(s, '[%z\1-\31/\\:*?"<>|]', "_")
			s = string.gsub(s, "%s+", " ")
			s = string.match(s, "^%s*(.-)%s*$") or ""
			s = string.gsub(s, "%.+$", "")
			if s == "" or s == "." or s == ".." then
				s = fallback or "Item"
			end
			if #s > 80 then
				s = string.sub(s, 1, 80)
			end
			return s
		end

		--- Produces a concise, crash-safe representation of any Lua/Roblox value for variable/watch inspection.
		function Utils.formatValueShort(val, maxLen)
			local limit = maxLen or 100
			local t = type(val)
			if val == nil then
				return "nil"
			elseif t == "boolean" then
				return val and "true" or "false"
			elseif t == "number" then
				return tostring(val)
			elseif t == "string" then
				local clean = string.gsub(val, "[\r\n\t]", function(ch)
					if ch == "\n" then
						return "\\n"
					elseif ch == "\r" then
						return "\\r"
					end
					return "\\t"
				end)
				return '"' .. Utils.truncate(clean, math.max(8, limit - 2)) .. '"'
			elseif t == "table" then
				local count = 0
				local preview = {}
				local ok = pcall(function()
					for k, v in pairs(val) do
						count = count + 1
						if #preview < 3 then
							local ks = type(k) == "string" and k or ("[" .. tostring(k) .. "]")
							local vs = type(v) == "table" and "{...}" or tostring(v)
							preview[#preview + 1] = ks .. "=" .. Utils.truncate(vs, 18)
						end
						if count >= 50 then
							break
						end
					end
				end)
				if not ok then
					return "table (protected)"
				end
				local suffix = count >= 50 and "+" or ""
				if #preview == 0 then
					return "{}"
				end
				return Utils.truncate(string.format("{%s} (%d%s)", table.concat(preview, ", "), count, suffix), limit)
			elseif t == "userdata" then
				local okCls, cls = pcall(function()
					return val.ClassName
				end)
				local okName, nm = pcall(function()
					return val.Name
				end)
				if okCls and type(cls) == "string" then
					return Utils.truncate(string.format("<%s: %s>", cls, okName and tostring(nm) or "?"), limit)
				end
				local okS, s = pcall(tostring, val)
				return Utils.truncate(okS and s or "<userdata>", limit)
			end
			local okS, s = pcall(tostring, val)
			return Utils.truncate(okS and s or ("<" .. t .. ">"), limit)
		end

		--- Formats a Lua path expression (e.g. game:GetService("ReplicatedStorage").MyFolder.MyScript).
		function Utils.buildRobloxCodePath(segments)
			if type(segments) ~= "table" or #segments == 0 then
				return "game"
			end
			local out = {}
			for i = 1, #segments do
				local seg = tostring(segments[i])
				if i == 1 then
					out[1] = string.format('game:GetService(%q)', seg)
				elseif string.match(seg, "^[%a_][%w_]*$") then
					out[#out + 1] = "." .. seg
				else
					out[#out + 1] = string.format("[%q]", seg)
				end
			end
			return table.concat(out)
		end

		local KEYWORDS = {
			["and"] = true, ["break"] = true, ["continue"] = true, ["do"] = true,
			["else"] = true, ["elseif"] = true, ["end"] = true, ["export"] = true,
			["false"] = true, ["for"] = true, ["function"] = true, ["if"] = true,
			["in"] = true, ["local"] = true, ["nil"] = true, ["not"] = true,
			["or"] = true, ["repeat"] = true, ["return"] = true, ["then"] = true,
			["true"] = true, ["type"] = true, ["until"] = true, ["while"] = true,
		}

		local BUILTINS = {
			["game"] = true, ["workspace"] = true, ["script"] = true, ["task"] = true,
			["Instance"] = true, ["Enum"] = true, ["Vector2"] = true, ["Vector3"] = true,
			["CFrame"] = true, ["Color3"] = true, ["UDim"] = true, ["UDim2"] = true,
			["math"] = true, ["string"] = true, ["table"] = true, ["os"] = true,
			["debug"] = true, ["coroutine"] = true, ["pcall"] = true, ["xpcall"] = true,
			["require"] = true, ["pairs"] = true, ["ipairs"] = true, ["next"] = true,
			["select"] = true, ["unpack"] = true, ["print"] = true, ["warn"] = true,
			["error"] = true, ["assert"] = true, ["typeof"] = true, ["tostring"] = true,
			["tonumber"] = true, ["setmetatable"] = true, ["getmetatable"] = true,
		}

		local COLORS = {
			comment = "#6B7280",
			str = "#A5D6A7",
			keyword = "#C792EA",
			builtin = "#82AAFF",
			number = "#F78C6C",
			ident = "#E5E7EB",
		}

		local function matchLongBracket(str, pos)
			if string.sub(str, pos, pos) ~= "[" then
				return nil
			end
			local eqs = string.match(str, "^%[(=*)%[", pos)
			if not eqs then
				return nil
			end
			local closePat = "]" .. eqs .. "]"
			local openLen = #eqs + 2
			local closeStart, closeEnd = string.find(str, closePat, pos + openLen, true)
			if closeEnd then
				return closeEnd
			end
			return #str
		end

		local function scanQuotedString(str, pos, quoteChar)
			local len = #str
			local i = pos + 1
			while i <= len do
				local ch = string.sub(str, i, i)
				if ch == "\\" then
					i = i + 2
				elseif ch == quoteChar or ch == "\n" then
					return i
				else
					i = i + 1
				end
			end
			return len
		end

		--- Converts Luau source code into Roblox RichText markup.
		function Utils.highlightLua(code, maxChars)
			local s = tostring(code or "")
			local cap = maxChars or 16000
			local truncated = false
			if #s > cap then
				s = string.sub(s, 1, cap)
				truncated = true
			end

			local out = {}
			local len = #s
			local i = 1

			local function pushColor(hex, txt)
				if txt == "" then
					return
				end
				out[#out + 1] = '<font color="' .. hex .. '">' .. Utils.escapeRichText(txt) .. "</font>"
			end

			while i <= len do
				local ch = string.sub(s, i, i)
				if ch == "-" and string.sub(s, i, i + 1) == "--" then
					local longEnd = matchLongBracket(s, i + 2)
					if longEnd then
						pushColor(COLORS.comment, string.sub(s, i, longEnd))
						i = longEnd + 1
					else
						local nl = string.find(s, "\n", i, true)
						local stop = nl and (nl - 1) or len
						pushColor(COLORS.comment, string.sub(s, i, stop))
						i = stop + 1
					end
				elseif ch == '"' or ch == "'" then
					local stop = scanQuotedString(s, i, ch)
					pushColor(COLORS.str, string.sub(s, i, stop))
					i = stop + 1
				elseif ch == "[" and string.match(s, "^%[=*%[", i) then
					local longEnd = matchLongBracket(s, i)
					pushColor(COLORS.str, string.sub(s, i, longEnd))
					i = longEnd + 1
				elseif string.match(ch, "[%a_]") then
					local j = i + 1
					while j <= len and string.match(string.sub(s, j, j), "[%w_]") do
						j = j + 1
					end
					local word = string.sub(s, i, j - 1)
					if KEYWORDS[word] then
						pushColor(COLORS.keyword, word)
					elseif BUILTINS[word] then
						pushColor(COLORS.builtin, word)
					else
						out[#out + 1] = Utils.escapeRichText(word)
					end
					i = j
				elseif string.match(ch, "%d") then
					local num = string.match(s, "^0[xX][%da-fA-F_]+", i)
						or string.match(s, "^0[bB][01_]+", i)
						or string.match(s, "^%d[%d_]*%.?[%d_]*[eE]?[%+%-]?%d*", i)
					pushColor(COLORS.number, num or ch)
					i = i + #(num or ch)
				else
					local plainStart = i
					while i <= len do
						local c = string.sub(s, i, i)
						if c == "-" or c == '"' or c == "'" or c == "[" or string.match(c, "[%a_%d]") then
							break
						end
						i = i + 1
					end
					if i == plainStart then
						out[#out + 1] = Utils.escapeRichText(ch)
						i = i + 1
					else
						out[#out + 1] = Utils.escapeRichText(string.sub(s, plainStart, i - 1))
					end
				end
			end

			if truncated then
				out[#out + 1] = '\n<font color="#6B7280">-- [Preview truncated; full source preserved on export/copy]</font>'
			end

			return table.concat(out)
		end

		return Utils
	end

	__MODULE_LOADERS['logger'] = function()
		-- logger.lua
		-- Structured runtime event logger for Explorer, Exporter, and Luau Debugger.

		local Logger = {}

		function Logger.new(compat, utils, jsonMod, opts)
			local options = opts or {}
			local maxEntries = options.maxLogEntries or 500
			local buffer = utils.createRingBuffer(maxEntries)
			local nextId = 0
			local subscribers = {}

			local self = {}

			local function notify(evType, payload)
				for i = #subscribers, 1, -1 do
					local cb = subscribers[i]
					if type(cb) == "function" then
						pcall(cb, evType, payload)
					end
				end
			end

			function self.log(level, source, message, details)
				nextId = nextId + 1
				local epochSec = compat.epoch()
				local clockVal = compat.clock()
				local entry = {
					id = nextId,
					timestamp = compat.formatTimestamp(epochSec, clockVal),
					epoch = epochSec,
					level = tostring(level or "INFO"),
					source = tostring(source or "System"),
					message = tostring(message or ""),
					details = details,
				}
				buffer.push(entry)
				notify("append", entry)
				return entry
			end

			function self.query(filter, newestFirst)
				local all = buffer.getAll(newestFirst == true)
				if not filter then
					return all
				end
				local out = {}
				local lvl = filter.level
				local src = filter.source
				local q = filter.query
				for i = 1, #all do
					local e = all[i]
					local ok = true
					if type(lvl) == "string" and lvl ~= "" and lvl ~= "ALL" and e.level ~= lvl then
						ok = false
					end
					if ok and type(src) == "string" and src ~= "" and src ~= "ALL" and e.source ~= src then
						ok = false
					end
					if ok and type(q) == "string" and q ~= "" then
						ok = utils.containsPlain(e.message, q)
							or utils.containsPlain(e.source, q)
							or utils.containsPlain(e.level, q)
					end
					if ok then
						out[#out + 1] = e
					end
				end
				return out
			end

			function self.formatLine(entry)
				return string.format("[%s] [%s] [%s] %s", entry.timestamp, entry.level, entry.source, entry.message)
			end

			function self.exportLogs(fmt, customPath)
				local entries = buffer.getAll(false)
				local upper = string.upper(tostring(fmt or "TXT"))
				local content
				local ext
				if upper == "JSON" then
					content = jsonMod.encode({
						exportedAt = compat.formatDateTime(),
						executor = compat.caps.executor,
						total = #entries,
						entries = entries,
					}, { pretty = true })
					ext = "json"
				else
					local lines = {
						"=== Delta Luau Debugger Log Export ===",
						"ExportedAt: " .. compat.formatDateTime(),
						"Executor: " .. tostring(compat.caps.executor),
						"TotalEntries: " .. tostring(#entries),
						"======================================",
					}
					for i = 1, #entries do
						lines[#lines + 1] = self.formatLine(entries[i])
					end
					content = table.concat(lines, "\n")
					ext = "txt"
				end

				local path = customPath or string.format("RobloxDump/logs_%d.%s", compat.epoch(), ext)
				local ok, err = compat.writeFileSafe(path, content, false)
				return {
					ok = ok,
					path = ok and path or nil,
					error = ok and nil or err,
					content = content,
				}
			end

			function self.count()
				return buffer.count()
			end

			function self.clear()
				buffer.clear()
				notify("clear", nil)
			end

			function self.subscribe(fn)
				if type(fn) ~= "function" then
					return function() end
				end
				subscribers[#subscribers + 1] = fn
				return function()
					for i = #subscribers, 1, -1 do
						if subscribers[i] == fn then
							table.remove(subscribers, i)
							break
						end
					end
				end
			end

			return self
		end

		return Logger
	end

	__MODULE_LOADERS['explorer'] = function()
		-- explorer.lua
		-- Script Explorer & Export Manager for Roblox Place scripts (Script, LocalScript, ModuleScript).
		-- Strictly respects Roblox security boundaries: never bypasses Source restrictions.
		-- Marks inaccessible sources as "Source Unavailable" and supports async non-blocking scans/exports.

		local Explorer = {}

		local SCRIPT_CLASSES = {
			Script = true,
			LocalScript = true,
			ModuleScript = true,
		}

		local function isTargetScriptClass(className)
			return SCRIPT_CLASSES[className] == true
		end

		function Explorer.new(compat, utils, jsonMod, logger, opts)
			local options = opts or {}
			local dumpRoot = options.dumpRoot or "RobloxDump"
			local frameBudgetSec = options.frameBudgetSec or 0.008

			local self = {}
			local scriptsList = {}
			local scriptsById = {}
			local scriptsByInst = {}
			local treeRoot = { key = "game", name = "game", className = "DataModel", depth = 0, children = {}, isScript = false }
			local ignoredInstances = {}
			local listeners = {}

			local opState = {
				running = false,
				mode = "idle", -- "idle" | "scanning" | "dumping"
				cancelRequested = false,
				phase = "Idle",
				current = 0,
				total = 0,
				percent = 0,
				foundCount = 0,
				exportedCount = 0,
				unavailableCount = 0,
				errorCount = 0,
				lastReportPath = nil,
				lastDumpDir = dumpRoot,
				lastDurationMs = 0,
				lastError = nil,
			}

			local function notify(evType, payload)
				for i = #listeners, 1, -1 do
					local cb = listeners[i]
					if type(cb) == "function" then
						pcall(cb, evType, payload)
					end
				end
			end

			function self.addIgnoredInstance(inst)
				if inst ~= nil then
					ignoredInstances[inst] = true
				end
			end

			local function shouldIgnore(inst)
				if inst == nil or ignoredInstances[inst] then
					return true
				end
				return false
			end

			local function readInstanceClassAndName(inst)
				local okCls, cls = compat.readPropertySafe(inst, "ClassName")
				local okName, nm = compat.readPropertySafe(inst, "Name")
				return (okCls and type(cls) == "string") and cls or "Instance",
					(okName and type(nm) == "string" and nm ~= "") and nm or "Unnamed"
			end

			local function getPathSegments(inst, gameObj)
				local rawSegs = {}
				local cur = inst
				local guard = 0
				while cur ~= nil and cur ~= gameObj and guard < 128 do
					guard = guard + 1
					local _, nm = readInstanceClassAndName(cur)
					rawSegs[#rawSegs + 1] = nm
					local okP, parentObj = compat.readPropertySafe(cur, "Parent")
					if not okP then
						break
					end
					cur = parentObj
				end
				local ordered = {}
				for i = #rawSegs, 1, -1 do
					ordered[#ordered + 1] = rawSegs[i]
				end
				return ordered
			end

			local function buildFullName(inst, segments)
				local okFn, fnVal = pcall(function()
					return inst:GetFullName()
				end)
				if okFn and type(fnVal) == "string" and fnVal ~= "" then
					return fnVal
				end
				if #segments > 0 then
					return "game." .. table.concat(segments, ".")
				end
				return "game"
			end

			local function collectInstanceProperties(inst, record)
				local props = {
					Name = record.Name,
					ClassName = record.ClassName,
					FullName = record.FullName,
					Parent = record.Parent,
					ScriptType = record.ScriptType,
					SourceAvailability = record.SourceAvailability,
					ExportStatus = record.ExportStatus,
				}
				local optionalProps = { "Archivable", "Disabled", "Enabled", "RunContext", "LinkedSource" }
				for i = 1, #optionalProps do
					local pName = optionalProps[i]
					local ok, val = compat.readPropertySafe(inst, pName)
					if ok and val ~= nil then
						props[pName] = tostring(val)
					end
				end
				local okAttr, attrs = pcall(function()
					if type(inst.GetAttributes) == "function" then
						return inst:GetAttributes()
					end
					return nil
				end)
				if okAttr and type(attrs) == "table" then
					local count = 0
					local cleanAttrs = {}
					for k, v in pairs(attrs) do
						count = count + 1
						cleanAttrs[tostring(k)] = utils.formatValueShort(v, 80)
					end
					if count > 0 then
						props.Attributes = cleanAttrs
					end
				end
				local okTags, tags = pcall(function()
					if type(inst.GetTags) == "function" then
						return inst:GetTags()
					end
					return nil
				end)
				if okTags and type(tags) == "table" and #tags > 0 then
					props.Tags = tags
				end
				return props
			end

			local function buildHierarchyTree(records)
				local root = {
					key = "game",
					name = "game",
					className = "DataModel",
					depth = 0,
					children = {},
					childMap = {},
					isScript = false,
				}

				for i = 1, #records do
					local rec = records[i]
					local segs = rec.PathSegments or {}
					local curr = root
					local keyPrefix = "game"
					for sIdx = 1, #segs do
						local segName = segs[sIdx]
						local isLeaf = (sIdx == #segs)
						local nodeKey = keyPrefix .. "/" .. segName .. (isLeaf and ("#" .. tostring(rec.id)) or "")
						local child = curr.childMap[nodeKey]
						if not child then
							child = {
								key = nodeKey,
								name = segName,
								className = isLeaf and rec.ClassName or (sIdx == 1 and segName or "Instance"),
								depth = sIdx,
								children = {},
								childMap = {},
								isScript = isLeaf,
								scriptId = isLeaf and rec.id or nil,
								scriptRecord = isLeaf and rec or nil,
								scriptCount = 0,
							}
							curr.childMap[nodeKey] = child
							curr.children[#curr.children + 1] = child
						end
						curr.scriptCount = (curr.scriptCount or 0) + 1
						curr = child
						keyPrefix = nodeKey
					end
				end

				local function sortNode(node)
					table.sort(node.children, function(a, b)
						if a.isScript ~= b.isScript then
							return not a.isScript
						end
						return string.lower(a.name) < string.lower(b.name)
					end)
					for i = 1, #node.children do
						sortNode(node.children[i])
					end
				end
				sortNode(root)
				return root
			end

			local function makeMetadataEntry(rec)
				return {
					Name = rec.Name,
					ClassName = rec.ClassName,
					FullName = rec.FullName,
					Parent = rec.Parent,
					["Script Type"] = rec.ScriptType,
					ScriptType = rec.ScriptType,
					["Source Availability"] = rec.SourceAvailability,
					SourceAvailability = rec.SourceAvailability,
					["Export Status"] = rec.ExportStatus,
					ExportStatus = rec.ExportStatus,
					ExportPath = rec.ExportPath,
					SizeBytes = rec.SizeBytes,
					LineCount = rec.LineCount,
					ReadError = rec.ReadError,
				}
			end

			local function createSafeExportPath(rec, usedPaths)
				local segs = rec.PathSegments or {}
				local dirParts = { dumpRoot, "Scripts" }
				for i = 1, #segs - 1 do
					dirParts[#dirParts + 1] = utils.sanitizePathSegment(segs[i], "Folder")
				end
				if #segs == 0 then
					dirParts[#dirParts + 1] = "_Root"
				end

				local baseName = utils.sanitizePathSegment(rec.Name, rec.ClassName or "Script")
				-- Strip trailing .lua/.luau so we don't double-extend
				baseName = string.gsub(baseName, "%.luau?$", "")
				if baseName == "" then
					baseName = rec.ClassName or "Script"
				end

				local dirPath = table.concat(dirParts, "/")
				local candidate = dirPath .. "/" .. baseName .. ".lua"
				local lower = string.lower(candidate)
				if usedPaths[lower] then
					local idx = 2
					while usedPaths[string.lower(dirPath .. "/" .. baseName .. "_" .. idx .. ".lua")] do
						idx = idx + 1
					end
					candidate = dirPath .. "/" .. baseName .. "_" .. idx .. ".lua"
					lower = string.lower(candidate)
				end
				usedPaths[lower] = true
				return candidate, dirPath
			end

			local function checkSourceAvailability(rec)
				local okSrc, src, errMsg = compat.readScriptSourceSafe(rec.instance)
				if okSrc then
					rec.source = src
					rec.SourceAvailability = "Available"
					rec.SizeBytes = #src
					rec.LineCount = utils.countLines(src)
					rec.ReadError = nil
					return true
				else
					rec.source = nil
					rec.SourceAvailability = "Source Unavailable"
					rec.SizeBytes = 0
					rec.LineCount = 0
					rec.ReadError = tostring(errMsg or "Source Unavailable")
					return false
				end
			end

			local function buildReadmeText(report)
				local lines = {
					"============================================================",
					"Delta Luau Debugger - Roblox Place Script Dump",
					"============================================================",
					"",
					"Exported At      : " .. tostring(report.exportedAt),
					"Executor         : " .. tostring(report.executor),
					"PlaceId / GameId : " .. tostring(report.placeId) .. " / " .. tostring(report.gameId),
					"Duration (ms)    : " .. string.format("%.1f", report.durationMs or 0),
					"Status           : " .. tostring(report.status),
					"",
					"Summary:",
					"  Found Scripts       : " .. tostring(report.stats.found),
					"  Exported (.lua)     : " .. tostring(report.stats.exported),
					"  Source Unavailable  : " .. tostring(report.stats.unavailable),
					"  Errors              : " .. tostring(report.stats.errors),
					"",
					"Directory Structure:",
					"  " .. dumpRoot .. "/",
					"  ├── Scripts/                  (Instance hierarchy of available .lua sources)",
					"  ├── Metadata/",
					"  │   ├── instances.json        (Full metadata for every discovered script)",
					"  │   └── dump_report.json      (Export statistics, errors, and path mapping)",
					"  └── README.txt",
					"",
					"Security Note:",
					"  This exporter strictly uses authorized Roblox APIs (pcall on Script.Source).",
					"  Scripts protected by Roblox security boundaries or without replicated source",
					"  are recorded in Metadata/*.json with SourceAvailability = \"Source Unavailable\".",
					"",
				}
				return table.concat(lines, "\n")
			end

			local function executeScanAndMaybeDump(doExport, execOpts)
				local optsRun = execOpts or {}
				if opState.running then
					if logger then
						logger.log("WARN", "Explorer", "Operation rejected: scan or export already running")
					end
					return false, "operation already in progress"
				end

				local gameObj = compat.getGame()
				if not gameObj then
					opState.lastError = "Roblox game DataModel unavailable"
					if logger then
						logger.log("ERROR", "Explorer", opState.lastError)
					end
					notify("error", opState.lastError)
					return false, opState.lastError
				end

				opState.running = true
				opState.mode = doExport and "dumping" or "scanning"
				opState.cancelRequested = false
				opState.phase = "Scanning DataModel..."
				opState.current = 0
				opState.total = 0
				opState.percent = 0
				opState.foundCount = 0
				opState.exportedCount = 0
				opState.unavailableCount = 0
				opState.errorCount = 0
				opState.lastError = nil

				notify("progress", self.getState())
				if logger then
					logger.log("INFO", "Explorer", doExport and "Starting Dump All Scripts..." or "Starting Place scan...")
				end

				local startClock = compat.clock()

				local function runBody()
					local nextId = 0
					local newRecords = {}
					local newById = {}
					local newByInst = {}
					local stack = {}
					local visitedInst = {}

					local function maybeYieldSlice(sliceStart)
						if optsRun.sync then
							return sliceStart
						end
						if (compat.clock() - sliceStart) >= frameBudgetSec then
							notify("progress", self.getState())
							compat.yieldFrame()
							return compat.clock()
						end
						return sliceStart
					end

					-- Seed iterative DFS stack from game:GetChildren() in reverse order so traversal is natural top-down
					local okTop, topChildren = pcall(function()
						return gameObj:GetChildren()
					end)
					if okTop and type(topChildren) == "table" then
						for i = #topChildren, 1, -1 do
							if not shouldIgnore(topChildren[i]) then
								stack[#stack + 1] = topChildren[i]
							end
						end
					else
						opState.errorCount = opState.errorCount + 1
						if logger then
							logger.log("ERROR", "Explorer", "Failed to read game:GetChildren(): " .. tostring(topChildren))
						end
					end

					local sliceStart = compat.clock()
					local visitedCount = 0

					-- Phase 1: Scan Instance hierarchy
					while #stack > 0 do
						if opState.cancelRequested then
							break
						end
						local inst = stack[#stack]
						stack[#stack] = nil

						if inst ~= nil and not visitedInst[inst] and not shouldIgnore(inst) then
							visitedInst[inst] = true
							visitedCount = visitedCount + 1

							local cls, nm = readInstanceClassAndName(inst)
							if isTargetScriptClass(cls) then
								nextId = nextId + 1
								local segs = getPathSegments(inst, gameObj)
								local okP, parentObj = compat.readPropertySafe(inst, "Parent")
								local parentName = "(nil)"
								if okP and parentObj ~= nil then
									local _, pNm = readInstanceClassAndName(parentObj)
									parentName = pNm
								end
								local rec = {
									id = nextId,
									instance = inst,
									Name = nm,
									ClassName = cls,
									FullName = buildFullName(inst, segs),
									Parent = parentName,
									ScriptType = cls,
									PathSegments = segs,
									RobloxPath = utils.buildRobloxCodePath(segs),
									SourceAvailability = "Pending",
									ExportStatus = "Not Exported",
									ExportPath = nil,
									SizeBytes = 0,
									LineCount = 0,
									ReadError = nil,
									source = nil,
								}
								newRecords[#newRecords + 1] = rec
								newById[rec.id] = rec
								newByInst[inst] = rec
								opState.foundCount = #newRecords
							end

							local okCh, children = pcall(function()
								return inst:GetChildren()
							end)
							if okCh and type(children) == "table" then
								for i = #children, 1, -1 do
									if not shouldIgnore(children[i]) then
										stack[#stack + 1] = children[i]
									end
								end
							elseif not okCh then
								opState.errorCount = opState.errorCount + 1
							end

							if (visitedCount % 60) == 0 then
								opState.phase = string.format("Scanning objects (%d visited, %d scripts)...", visitedCount, #newRecords)
								sliceStart = maybeYieldSlice(sliceStart)
							end
						end
					end

					if opState.cancelRequested then
						opState.phase = "Cancelled"
						opState.running = false
						opState.mode = "idle"
						if logger then
							logger.log("WARN", "Explorer", "Scan cancelled by user")
						end
						notify("cancelled", self.getState())
						return
					end

					-- Phase 2: Check source availability & optionally export
					opState.total = #newRecords
					opState.current = 0
					opState.phase = doExport and "Checking & exporting scripts..." or "Checking source availability..."

					local usedPaths = {}
					local dumpErrors = {}
					local hasFS = compat.caps.writefile ~= nil and compat.caps.makefolder ~= nil

					if doExport and not hasFS then
						local fsErr = "Filesystem API (writefile/makefolder) unavailable in runtime"
						opState.errorCount = opState.errorCount + 1
						opState.lastError = fsErr
						dumpErrors[#dumpErrors + 1] = { stage = "init", error = fsErr }
						if logger then
							logger.log("ERROR", "Exporter", fsErr)
						end
					end

					if doExport and hasFS then
						local okRoot, errRoot = compat.ensureFolderPath(dumpRoot)
						local okScrDir, errScrDir = compat.ensureFolderPath(dumpRoot .. "/Scripts")
						local okMetaDir, errMetaDir = compat.ensureFolderPath(dumpRoot .. "/Metadata")
						if not (okRoot and okScrDir and okMetaDir) then
							local dirErr = tostring(errRoot or errScrDir or errMetaDir or "failed to create dump folders")
							opState.errorCount = opState.errorCount + 1
							dumpErrors[#dumpErrors + 1] = { stage = "mkdir", error = dirErr }
							if logger then
								logger.log("ERROR", "Exporter", "Folder creation error: " .. dirErr)
							end
						end
					end

					for i = 1, #newRecords do
						if opState.cancelRequested then
							for j = i, #newRecords do
								newRecords[j].ExportStatus = "Cancelled"
							end
							break
						end

						local rec = newRecords[i]
						local available = checkSourceAvailability(rec)
						if available then
							if doExport then
								if hasFS then
									local filePath, dirPath = createSafeExportPath(rec, usedPaths)
									local okMk, errMk = compat.ensureFolderPath(dirPath)
									if not okMk then
										rec.ExportStatus = "Error: " .. tostring(errMk)
										opState.errorCount = opState.errorCount + 1
										dumpErrors[#dumpErrors + 1] = { script = rec.FullName, error = tostring(errMk) }
										if logger then
											logger.log("ERROR", "Exporter", "Mkdir failed for " .. rec.FullName .. ": " .. tostring(errMk))
										end
									else
										local okWr, errWr = compat.writeFileSafe(filePath, rec.source, false)
										if okWr then
											rec.ExportStatus = "Exported"
											rec.ExportPath = filePath
											opState.exportedCount = opState.exportedCount + 1
										else
											rec.ExportStatus = "Error: " .. tostring(errWr)
											opState.errorCount = opState.errorCount + 1
											dumpErrors[#dumpErrors + 1] = { script = rec.FullName, error = tostring(errWr) }
											if logger then
												logger.log("ERROR", "Exporter", "Write failed for " .. filePath .. ": " .. tostring(errWr))
											end
										end
									end
								else
									rec.ExportStatus = "Error: writefile unavailable"
									opState.errorCount = opState.errorCount + 1
								end
							else
								rec.ExportStatus = "Available (Not Exported)"
							end
						else
							opState.unavailableCount = opState.unavailableCount + 1
							rec.ExportStatus = "Source Unavailable"
							if logger and rec.ReadError and not string.find(rec.ReadError, "capability", 1, true) then
								logger.log("WARN", "Explorer", string.format("%s -> %s", rec.FullName, rec.ReadError))
							end
						end

						opState.current = i
						opState.percent = opState.total > 0 and math.floor((i / opState.total) * 100) or 100
						if (i % 15) == 0 or i == #newRecords then
							opState.phase = string.format("%s (%d/%d)", doExport and "Exporting" or "Inspecting", i, #newRecords)
							sliceStart = maybeYieldSlice(sliceStart)
						end
					end

					scriptsList = newRecords
					scriptsById = newById
					scriptsByInst = newByInst
					treeRoot = buildHierarchyTree(newRecords)

					local durationMs = (compat.clock() - startClock) * 1000
					opState.lastDurationMs = durationMs

					-- Phase 3: Write metadata & dump_report.json
					if doExport and hasFS then
						opState.phase = "Writing metadata & report..."
						local metadataItems = {}
						for i = 1, #newRecords do
							metadataItems[i] = makeMetadataEntry(newRecords[i])
						end

						local _, placeId = compat.readPropertySafe(gameObj, "PlaceId")
						local _, gameId = compat.readPropertySafe(gameObj, "GameId")

						local report = {
							exportedAt = compat.formatDateTime(),
							executor = compat.caps.executor,
							placeId = placeId or 0,
							gameId = gameId or 0,
							status = opState.cancelRequested and "cancelled" or "completed",
							durationMs = durationMs,
							dumpRoot = dumpRoot,
							stats = {
								found = opState.foundCount,
								exported = opState.exportedCount,
								unavailable = opState.unavailableCount,
								errors = opState.errorCount,
							},
							errors = dumpErrors,
							scripts = metadataItems,
						}

						local instancesPath = dumpRoot .. "/Metadata/instances.json"
						local reportPath = dumpRoot .. "/Metadata/dump_report.json"
						local readmePath = dumpRoot .. "/README.txt"

						local okInst, errInst = compat.writeFileSafe(instancesPath, jsonMod.encode({
							generatedAt = report.exportedAt,
							totalScripts = #metadataItems,
							instances = metadataItems,
						}, { pretty = true }), false)
						if not okInst then
							opState.errorCount = opState.errorCount + 1
							if logger then
								logger.log("ERROR", "Exporter", "Failed to write instances.json: " .. tostring(errInst))
							end
						end

						local okRep, errRep = compat.writeFileSafe(reportPath, jsonMod.encode(report, { pretty = true }), false)
						if okRep then
							opState.lastReportPath = reportPath
						else
							opState.errorCount = opState.errorCount + 1
							if logger then
								logger.log("ERROR", "Exporter", "Failed to write dump_report.json: " .. tostring(errRep))
							end
						end

						local okRm, errRm = compat.writeFileSafe(readmePath, buildReadmeText(report), false)
						if not okRm then
							opState.errorCount = opState.errorCount + 1
							if logger then
								logger.log("ERROR", "Exporter", "Failed to write README.txt: " .. tostring(errRm))
							end
						end
					end

					opState.percent = 100
					opState.phase = opState.cancelRequested and "Cancelled" or (doExport and "Export Complete" or "Scan Complete")
					opState.running = false
					opState.mode = "idle"

					if logger then
						logger.log(
							opState.errorCount > 0 and "WARN" or "INFO",
							doExport and "Exporter" or "Explorer",
							string.format(
								"%s finished in %.1fms | Found=%d Exported=%d Unavailable=%d Errors=%d",
								doExport and "Dump All Scripts" or "Scan",
								durationMs,
								opState.foundCount,
								opState.exportedCount,
								opState.unavailableCount,
								opState.errorCount
							)
						)
					end

					notify("completed", self.getState())
				end

				if optsRun.sync then
					local okRun, errRun = pcall(runBody)
					if not okRun then
						opState.running = false
						opState.mode = "idle"
						opState.lastError = tostring(errRun)
						opState.errorCount = opState.errorCount + 1
						if logger then
							logger.log("ERROR", "Explorer", "Operation crashed: " .. tostring(errRun))
						end
						notify("error", opState.lastError)
						return false, opState.lastError
					end
					return true, self.getState()
				else
					compat.spawn(runBody)
					return true, "started"
				end
			end

			function self.scanPlace(optsRun)
				return executeScanAndMaybeDump(false, optsRun)
			end

			function self.dumpAllScripts(optsRun)
				return executeScanAndMaybeDump(true, optsRun)
			end

			function self.cancel()
				if not opState.running then
					return false
				end
				opState.cancelRequested = true
				opState.phase = "Cancelling..."
				notify("progress", self.getState())
				return true
			end

			function self.isRunning()
				return opState.running
			end

			function self.getState()
				return {
					running = opState.running,
					mode = opState.mode,
					cancelRequested = opState.cancelRequested,
					phase = opState.phase,
					current = opState.current,
					total = opState.total,
					percent = opState.percent,
					foundCount = opState.foundCount,
					exportedCount = opState.exportedCount,
					unavailableCount = opState.unavailableCount,
					errorCount = opState.errorCount,
					lastReportPath = opState.lastReportPath,
					lastDumpDir = opState.lastDumpDir,
					lastDurationMs = opState.lastDurationMs,
					lastError = opState.lastError,
				}
			end

			function self.getScripts(filter)
				if not filter then
					local copy = {}
					for i = 1, #scriptsList do
						copy[i] = scriptsList[i]
					end
					return copy
				end

				local scriptType = filter.scriptType or "ALL"
				local search = filter.search or ""
				local out = {}
				for i = 1, #scriptsList do
					local rec = scriptsList[i]
					local pass = true
					if scriptType == "Available" then
						pass = rec.SourceAvailability == "Available"
					elseif scriptType == "Unavailable" then
						pass = rec.SourceAvailability ~= "Available"
					elseif scriptType ~= "ALL" and scriptType ~= "" then
						pass = rec.ClassName == scriptType
					end
					if pass and search ~= "" then
						pass = utils.containsPlain(rec.Name, search)
							or utils.containsPlain(rec.FullName, search)
							or utils.containsPlain(rec.ClassName, search)
					end
					if pass then
						out[#out + 1] = rec
					end
				end
				return out
			end

			function self.getScriptById(id)
				return scriptsById[id]
			end

			function self.getScriptByInstance(inst)
				return scriptsByInst[inst]
			end

			function self.getProperties(id)
				local rec = scriptsById[id]
				if not rec then
					return nil
				end
				return collectInstanceProperties(rec.instance, rec)
			end

			--- Flattens the filtered Instance hierarchy into visible rows honoring expandedMap.
			function self.getVisibleTreeRows(filter, expandedMap)
				local exp = expandedMap or {}
				local f = filter or {}
				local hasFilter = (f.scriptType and f.scriptType ~= "ALL") or (f.search and f.search ~= "")
				local allowedIds = nil
				if hasFilter then
					allowedIds = {}
					local matched = self.getScripts(f)
					for i = 1, #matched do
						allowedIds[matched[i].id] = true
					end
				end

				local function nodeMatches(node)
					if not hasFilter then
						return true
					end
					if node.isScript then
						return allowedIds[node.scriptId] == true
					end
					for i = 1, #node.children do
						if nodeMatches(node.children[i]) then
							return true
						end
					end
					return false
				end

				local rows = {}
				local function walk(node)
					for i = 1, #node.children do
						local child = node.children[i]
						if nodeMatches(child) then
							local isExpanded = hasFilter or (exp[child.key] ~= false)
							rows[#rows + 1] = {
								key = child.key,
								name = child.name,
								className = child.className,
								depth = math.max(0, child.depth - 1),
								isScript = child.isScript,
								hasChildren = #child.children > 0,
								expanded = isExpanded,
								scriptId = child.scriptId,
								scriptRecord = child.scriptRecord,
								scriptCount = child.scriptCount or 0,
							}
							if #child.children > 0 and isExpanded then
								walk(child)
							end
						end
					end
				end

				walk(treeRoot)
				return rows
			end

			function self.subscribe(fn)
				if type(fn) ~= "function" then
					return function() end
				end
				listeners[#listeners + 1] = fn
				return function()
					for i = #listeners, 1, -1 do
						if listeners[i] == fn then
							table.remove(listeners, i)
							break
						end
					end
				end
			end

			return self
		end

		return Explorer
	end

	__MODULE_LOADERS['debugger'] = function()
		-- debugger.lua
		-- Custom Luau Debugger:
		-- 1) Live Place Runtime Monitor via authorized Roblox signals (ScriptContext.Error, LogService.MessageOut)
		--    and real Delta runtime debug API probing (no fake stubs).
		-- 2) Instrumented Coroutine Step-Debugger for Luau scripts with available source / editor code:
		--    Breakpoints, Step Into, Step Over, Step Out, Continue, Pause, Call Stack,
		--    Local Variables, Global Variables, Watch Expressions, Runtime Errors,
		--    Execution Timeline, Script Context, and Line Navigation.

		local Debugger = {}

		local KEYWORDS = {
			["and"] = true, ["break"] = true, ["do"] = true, ["else"] = true,
			["elseif"] = true, ["end"] = true, ["false"] = true, ["for"] = true,
			["function"] = true, ["if"] = true, ["in"] = true, ["local"] = true,
			["nil"] = true, ["not"] = true, ["or"] = true, ["repeat"] = true,
			["return"] = true, ["then"] = true, ["true"] = true, ["until"] = true,
			["while"] = true,
		}

		local COMPOUND_OPS = {
			["+="] = true, ["-="] = true, ["*="] = true, ["/="] = true,
			["//="] = true, ["%="] = true, ["^="] = true, ["..="] = true,
		}

		local function scanLongBracket(src, pos)
			if string.sub(src, pos, pos) ~= "[" then
				return nil
			end
			local eqs = string.match(src, "^%[(=*)%[", pos)
			if not eqs then
				return nil
			end
			local closePat = "]" .. eqs .. "]"
			local _, closeEnd = string.find(src, closePat, pos + #eqs + 2, true)
			return closeEnd or #src
		end

		local function scanQuoted(src, pos, q)
			local len = #src
			local i = pos + 1
			while i <= len do
				local ch = string.sub(src, i, i)
				if ch == "\\" then
					i = i + 2
				elseif ch == q or ch == "\n" then
					return i
				else
					i = i + 1
				end
			end
			return len
		end

		local function countNewlines(str)
			local n = 0
			local pos = 1
			while true do
				local f = string.find(str, "\n", pos, true)
				if not f then
					break
				end
				n = n + 1
				pos = f + 1
			end
			return n
		end

		--- Tokenizes Luau/Lua source preserving byte positions and accurate 1-based line numbers.
		function Debugger.tokenize(src)
			local tokens = {}
			local s = tostring(src or "")
			local len = #s
			local i = 1
			local line = 1

			while i <= len do
				local ch = string.sub(s, i, i)
				if ch == " " or ch == "\t" or ch == "\r" or ch == "\f" or ch == "\v" then
					local j = i + 1
					while j <= len do
						local c = string.sub(s, j, j)
						if c ~= " " and c ~= "\t" and c ~= "\r" and c ~= "\f" and c ~= "\v" then
							break
						end
						j = j + 1
					end
					i = j
				elseif ch == "\n" then
					line = line + 1
					i = i + 1
				elseif ch == "-" and string.sub(s, i, i + 1) == "--" then
					local longEnd = scanLongBracket(s, i + 2)
					if longEnd then
						local chunk = string.sub(s, i, longEnd)
						line = line + countNewlines(chunk)
						i = longEnd + 1
					else
						local nl = string.find(s, "\n", i, true)
						i = nl and nl or (len + 1)
					end
				elseif ch == '"' or ch == "'" or ch == "`" then
					local stop = scanQuoted(s, i, ch)
					local txt = string.sub(s, i, stop)
					tokens[#tokens + 1] = { kind = "string", text = txt, line = line, startPos = i, endPos = stop }
					line = line + countNewlines(txt)
					i = stop + 1
				elseif ch == "[" and string.match(s, "^%[=*%[", i) then
					local longEnd = scanLongBracket(s, i)
					local txt = string.sub(s, i, longEnd)
					tokens[#tokens + 1] = { kind = "string", text = txt, line = line, startPos = i, endPos = longEnd }
					line = line + countNewlines(txt)
					i = longEnd + 1
				elseif string.match(ch, "[%a_]") then
					local j = i + 1
					while j <= len and string.match(string.sub(s, j, j), "[%w_]") do
						j = j + 1
					end
					local word = string.sub(s, i, j - 1)
					local kind = KEYWORDS[word] and "keyword" or "ident"
					tokens[#tokens + 1] = { kind = kind, text = word, line = line, startPos = i, endPos = j - 1 }
					i = j
				elseif string.match(ch, "%d") or (ch == "." and string.match(string.sub(s, i + 1, i + 1), "%d")) then
					local num = string.match(s, "^0[xX][%da-fA-F_]+", i)
						or string.match(s, "^0[bB][01_]+", i)
						or string.match(s, "^%d[%d_]*%.?[%d_]*[eE]?[%+%-]?[%d_]*", i)
						or string.match(s, "^%.%d[%d_]*[eE]?[%+%-]?[%d_]*", i)
						or ch
					tokens[#tokens + 1] = { kind = "number", text = num, line = line, startPos = i, endPos = i + #num - 1 }
					i = i + #num
				else
					local multi = string.match(s, "^%.%.%.", i)
						or string.match(s, "^//=", i)
						or string.match(s, "^%.%.=", i)
						or string.match(s, "^[+%-*/%%^]=", i)
						or string.match(s, "^%.%.", i)
						or string.match(s, "^//", i)
						or string.match(s, "^==", i)
						or string.match(s, "^~=", i)
						or string.match(s, "^<=", i)
						or string.match(s, "^>=", i)
						or string.match(s, "^::", i)
						or string.match(s, "^%->", i)
						or ch
					tokens[#tokens + 1] = { kind = "symbol", text = multi, line = line, startPos = i, endPos = i + #multi - 1 }
					i = i + #multi
				end
			end

			tokens[#tokens + 1] = { kind = "eof", text = "", line = line, startPos = len + 1, endPos = len + 1 }
			return tokens
		end

		--- Instruments Luau source with statement-level step checkpoints, frame enter/exit, and local snapshots.
		--- Preserves original line numbering by keeping all newlines intact and avoiding Lua 5.1/Luau syntax hazards.
		function Debugger.instrumentSource(source)
			local s = tostring(source or "")
			local tokens = Debugger.tokenize(s)
			local idx = 1
			local edits = {} -- { pos = number, text = string, replaceEnd = number? }
			local frameCounter = 0

			local scopeStack = { { locals = {}, order = {} } }

			local function pushScope()
				scopeStack[#scopeStack + 1] = { locals = {}, order = {} }
			end

			local function popScope()
				if #scopeStack > 1 then
					scopeStack[#scopeStack] = nil
				end
			end

			local function addLocal(name)
				if type(name) ~= "string" or name == "" or name == "_" then
					return
				end
				local top = scopeStack[#scopeStack]
				if not top.locals[name] then
					top.order[#top.order + 1] = name
				end
				top.locals[name] = true
			end

			local function visibleLocals()
				local seen = {}
				local names = {}
				-- Most inner scopes first, capped at 32 locals to avoid Luau/Lua 5.1 upvalue saturation
				for si = #scopeStack, 1, -1 do
					local ord = scopeStack[si].order
					for ni = #ord, 1, -1 do
						local nm = ord[ni]
						if not seen[nm] then
							seen[nm] = true
							names[#names + 1] = nm
							if #names >= 32 then
								return names
							end
						end
					end
				end
				return names
			end

			local function buildLocalsFnExpr()
				local names = visibleLocals()
				if #names == 0 then
					return "nil"
				end
				local pairsList = {}
				for i = 1, #names do
					local nm = names[i]
					pairsList[i] = string.format("[%q]=%s", nm, nm)
				end
				return "function() return {" .. table.concat(pairsList, ",") .. "} end"
			end

			local function buildStepStmt(line)
				return string.format("__DBG_STEP(%d,%s); ", line, buildLocalsFnExpr())
			end

			local function addInsert(pos, text)
				edits[#edits + 1] = { pos = pos, replaceEnd = pos - 1, text = text }
			end

			local function addReplace(startPos, endPos, text)
				edits[#edits + 1] = { pos = startPos, replaceEnd = endPos, text = text }
			end

			local function peek(offset)
				local p = idx + (offset or 0)
				if p < 1 then
					p = 1
				elseif p > #tokens then
					p = #tokens
				end
				return tokens[p]
			end

			local function consume()
				local t = tokens[idx]
				if t.kind ~= "eof" then
					idx = idx + 1
				end
				return t
			end

			local function isBlockEnd(tok)
				if tok.kind == "eof" then
					return true
				end
				if tok.kind == "keyword" then
					return tok.text == "end" or tok.text == "else" or tok.text == "elseif" or tok.text == "until"
				end
				return false
			end

			-- Forward declaration
			local parseBlock
			local scanExprUntil

			local function skipLuauTypeAnnotation(triggerSym)
				-- Skips `: Type` or `= Type` when present (e.g. `local x: number = 1` or `type Foo = { x: number }`).
				local trigger = triggerSym or ":"
				local t = peek()
				if t.kind == "symbol" and t.text == trigger then
					consume()
					local depthParen, depthBrace, depthBracket, depthAngle = 0, 0, 0, 0
					local function hasTypeContinuation()
						local nxt = peek()
						return nxt.kind == "symbol"
							and (nxt.text == "|" or nxt.text == "&" or nxt.text == "?" or nxt.text == "->" or nxt.text == "." or nxt.text == "<")
					end
					while true do
						local cur = peek()
						if cur.kind == "eof" then
							break
						end
						if depthParen == 0 and depthBrace == 0 and depthBracket == 0 and depthAngle == 0 then
							if cur.kind == "symbol" and (cur.text == "=" or cur.text == "," or cur.text == ")" or cur.text == ";") then
								break
							elseif cur.kind == "keyword" and (cur.text == "do" or cur.text == "then" or cur.text == "in" or cur.text == "end") then
								break
							elseif cur.kind == "ident" or cur.kind == "keyword" then
								local nxt = peek(1)
								if nxt.kind == "symbol" and (nxt.text == "(" or nxt.text == "<" or nxt.text == "|" or nxt.text == "&" or nxt.text == "->" or nxt.text == "." or nxt.text == "?") then
									consume()
									if nxt.text == "<" then
										depthAngle = depthAngle + 1
										consume()
									end
								elseif cur.text == "typeof" and nxt.kind == "symbol" and nxt.text == "(" then
									consume()
								else
									consume()
									if not hasTypeContinuation() then
										break
									end
								end
							elseif cur.kind == "symbol" and (cur.text == "(" or cur.text == "{" or cur.text == "[" or cur.text == "<") then
								if cur.text == "(" then depthParen = depthParen + 1
								elseif cur.text == "{" then depthBrace = depthBrace + 1
								elseif cur.text == "[" then depthBracket = depthBracket + 1
								elseif cur.text == "<" then depthAngle = depthAngle + 1 end
								consume()
							else
								consume()
							end
						else
							if cur.kind == "symbol" then
								if cur.text == "(" then depthParen = depthParen + 1
								elseif cur.text == ")" and depthParen > 0 then depthParen = depthParen - 1
								elseif cur.text == "{" then depthBrace = depthBrace + 1
								elseif cur.text == "}" and depthBrace > 0 then depthBrace = depthBrace - 1
								elseif cur.text == "[" then depthBracket = depthBracket + 1
								elseif cur.text == "]" and depthBracket > 0 then depthBracket = depthBracket - 1
								elseif cur.text == "<" then depthAngle = depthAngle + 1
								elseif cur.text == ">" and depthAngle > 0 then depthAngle = depthAngle - 1 end
							end
							consume()
							if depthParen == 0 and depthBrace == 0 and depthBracket == 0 and depthAngle == 0 and not hasTypeContinuation() then
								break
							end
						end
					end
				end
			end

			local function parseFunctionBody(fnName, defLine, hasImplicitSelf)
				-- Expects current token to be `(`
				if peek().text == "(" then
					consume()
				end
				local paramNames = {}
				if hasImplicitSelf then
					paramNames[#paramNames + 1] = "self"
				end
				while peek().kind ~= "eof" and peek().text ~= ")" do
					local pt = consume()
					if pt.kind == "ident" then
						paramNames[#paramNames + 1] = pt.text
						if peek().text == ":" then
							skipLuauTypeAnnotation()
						end
					elseif pt.text == "..." and peek().text == ":" then
						skipLuauTypeAnnotation()
					end
					if peek().text == "," then
						consume()
					elseif peek().text ~= ")" and pt.kind ~= "ident" and pt.text ~= "..." then
						-- Continue safely on unexpected tokens
					end
				end
				if peek().text == ")" then
					consume()
				end
				if peek().text == ":" then
					skipLuauTypeAnnotation()
				end

				frameCounter = frameCounter + 1
				local frameId = frameCounter
				local frameVar = "__dbg_f" .. tostring(frameId)

				pushScope()
				for i = 1, #paramNames do
					addLocal(paramNames[i])
				end

				local bodyStartPos = peek().startPos
				local enterCall = string.format(
					"local %s=__DBG_ENTER(%q,%d,%s); ",
					frameVar,
					fnName or "anonymous",
					defLine or peek().line,
					buildLocalsFnExpr()
				)
				addInsert(bodyStartPos, enterCall)

				local endedWithReturn = parseBlock(frameVar)
				local endTok = peek()
				if not endedWithReturn then
					addInsert(endTok.startPos, string.format(" __DBG_EXIT(%s); ", frameVar))
				end
				if endTok.text == "end" then
					consume()
				end
				popScope()
			end

			-- Scans expressions/call arguments cleanly, recursively instrumenting any inline `function(...) ... end`
			scanExprUntil = function(stopCheckFn)
				local parenDepth, braceDepth, bracketDepth = 0, 0, 0
				while true do
					local cur = peek()
					if cur.kind == "eof" then
						break
					end
					if parenDepth == 0 and braceDepth == 0 and bracketDepth == 0 and stopCheckFn(cur) then
						break
					end
					if cur.kind == "keyword" and cur.text == "function" then
						local defLine = cur.line
						consume()
						parseFunctionBody("anonymous", defLine, false)
					elseif cur.kind == "symbol" then
						if cur.text == "(" then
							parenDepth = parenDepth + 1
						elseif cur.text == ")" then
							if parenDepth == 0 then
								break
							end
							parenDepth = parenDepth - 1
						elseif cur.text == "{" then
							braceDepth = braceDepth + 1
						elseif cur.text == "}" then
							if braceDepth == 0 then
								break
							end
							braceDepth = braceDepth - 1
						elseif cur.text == "[" then
							bracketDepth = bracketDepth + 1
						elseif cur.text == "]" then
							if bracketDepth == 0 then
								break
							end
							bracketDepth = bracketDepth - 1
						end
						consume()
					else
						consume()
					end
				end
			end

			-- Scans an expression list (RHS of `local x = ...` or assignment/call statement),
			-- recursively instrumenting inline `function(...) ... end` while stopping cleanly at statement boundaries.
			local function scanExpressionOrCallChain()
				local parenDepth, braceDepth, bracketDepth = 0, 0, 0
				local lastEndedExpr = false
				while true do
					local cur = peek()
					if cur.kind == "eof" then
						break
					end
					if parenDepth == 0 and braceDepth == 0 and bracketDepth == 0 then
						if isBlockEnd(cur) then
							break
						end
						if cur.kind == "symbol" and cur.text == ";" then
							consume()
							break
						end
						if cur.kind == "keyword"
							and cur.text ~= "function"
							and cur.text ~= "not"
							and cur.text ~= "and"
							and cur.text ~= "or"
							and cur.text ~= "true"
							and cur.text ~= "false"
							and cur.text ~= "nil"
						then
							break
						end
						if lastEndedExpr and cur.kind == "ident" then
							break
						end
					end

					if cur.kind == "keyword" and cur.text == "function" then
						local defLine = cur.line
						consume()
						parseFunctionBody("anonymous", defLine, false)
						lastEndedExpr = true
					elseif cur.kind == "symbol" then
						if cur.text == "(" then
							parenDepth = parenDepth + 1
							lastEndedExpr = false
						elseif cur.text == ")" then
							if parenDepth == 0 then
								break
							end
							parenDepth = parenDepth - 1
							lastEndedExpr = (parenDepth == 0)
						elseif cur.text == "{" then
							braceDepth = braceDepth + 1
							lastEndedExpr = false
						elseif cur.text == "}" then
							if braceDepth == 0 then
								break
							end
							braceDepth = braceDepth - 1
							lastEndedExpr = (braceDepth == 0)
						elseif cur.text == "[" then
							bracketDepth = bracketDepth + 1
							lastEndedExpr = false
						elseif cur.text == "]" then
							if bracketDepth == 0 then
								break
							end
							bracketDepth = bracketDepth - 1
							lastEndedExpr = (bracketDepth == 0)
						elseif cur.text == "=" or COMPOUND_OPS[cur.text] or cur.text == ","
							or cur.text == "." or cur.text == ":" or cur.text == "+" or cur.text == "-"
							or cur.text == "*" or cur.text == "/" or cur.text == "//" or cur.text == "%"
							or cur.text == "^" or cur.text == ".." or cur.text == "==" or cur.text == "~="
							or cur.text == "<" or cur.text == ">" or cur.text == "<=" or cur.text == ">="
							or cur.text == "#"
						then
							lastEndedExpr = false
						else
							lastEndedExpr = (parenDepth == 0 and braceDepth == 0 and bracketDepth == 0)
						end
						consume()
					elseif cur.kind == "keyword" and (cur.text == "and" or cur.text == "or" or cur.text == "not") then
						lastEndedExpr = false
						consume()
					else
						lastEndedExpr = (parenDepth == 0 and braceDepth == 0 and bracketDepth == 0)
						consume()
					end
				end
			end

			local function parseAssignmentOrCall()
				local stmtLine = peek().line
				addInsert(peek().startPos, buildStepStmt(stmtLine))
				scanExpressionOrCallChain()
			end

			parseBlock = function(activeFrameVar, isTopChunk)
				pushScope()
				local lastWasReturn = false

				while true do
					local cur = peek()
					if isBlockEnd(cur) then
						break
					end

					if cur.kind == "symbol" and cur.text == ";" then
						consume()
					elseif (cur.kind == "ident" and cur.text == "export" and peek(1).kind == "ident" and peek(1).text == "type")
						or (cur.kind == "ident" and cur.text == "type" and peek(1).kind == "ident" and (peek(2).text == "=" or peek(2).text == "<"))
					then
						-- Luau type alias declaration: skip cleanly without inserting runtime step calls
						while peek().kind ~= "eof" and peek().text ~= "=" do
							consume()
						end
						if peek().text == "=" then
							skipLuauTypeAnnotation("=")
						end
					elseif cur.kind == "keyword" and cur.text == "return" then
						lastWasReturn = true
						local retTok = consume()
						addInsert(retTok.startPos, buildStepStmt(retTok.line))

						local nextTok = peek()
						local hasRetExpr = not (isBlockEnd(nextTok) or (nextTok.kind == "symbol" and nextTok.text == ";"))
						if activeFrameVar then
							if hasRetExpr then
								addInsert(nextTok.startPos, string.format("__DBG_RET(%s,", activeFrameVar))
								scanExprUntil(function(t)
									return isBlockEnd(t) or (t.kind == "symbol" and t.text == ";")
								end)
								local afterRet = peek()
								addInsert(afterRet.startPos, ")")
							else
								addReplace(retTok.startPos, retTok.endPos, string.format("return __DBG_RET(%s)", activeFrameVar))
							end
						else
							if hasRetExpr then
								scanExprUntil(function(t)
									return isBlockEnd(t) or (t.kind == "symbol" and t.text == ";")
								end)
							end
						end
						if peek().kind == "symbol" and peek().text == ";" then
							consume()
						end
						break
					elseif cur.kind == "keyword" and cur.text == "break" then
						local brk = consume()
						addInsert(brk.startPos, buildStepStmt(brk.line))
						if peek().kind == "symbol" and peek().text == ";" then
							consume()
						end
						lastWasReturn = true
						break
					elseif cur.kind == "ident" and cur.text == "continue" and (peek(1).kind == "eof" or isBlockEnd(peek(1)) or peek(1).line > cur.line or peek(1).text == ";") then
						local cont = consume()
						addInsert(cont.startPos, buildStepStmt(cont.line))
						if peek().kind == "symbol" and peek().text == ";" then
							consume()
						end
						lastWasReturn = true
						break
					elseif cur.kind == "keyword" and cur.text == "do" then
						local doTok = consume()
						addInsert(doTok.startPos, buildStepStmt(doTok.line))
						parseBlock(activeFrameVar)
						if peek().text == "end" then
							consume()
						end
					elseif cur.kind == "keyword" and cur.text == "while" then
						local whTok = consume()
						addInsert(whTok.startPos, buildStepStmt(whTok.line))
						scanExprUntil(function(t)
							return t.kind == "keyword" and t.text == "do"
						end)
						if peek().text == "do" then
							local doTok = consume()
							local bodyStart = peek()
							if bodyStart.text == "end" then
								addInsert(bodyStart.startPos, buildStepStmt(doTok.line))
							end
							parseBlock(activeFrameVar)
						end
						if peek().text == "end" then
							consume()
						end
					elseif cur.kind == "keyword" and cur.text == "repeat" then
						local repTok = consume()
						addInsert(repTok.startPos, buildStepStmt(repTok.line))
						pushScope()
						parseBlock(activeFrameVar)
						if peek().text == "until" then
							consume()
							scanExpressionOrCallChain()
						end
						popScope()
					elseif cur.kind == "keyword" and cur.text == "if" then
						local ifTok = consume()
						addInsert(ifTok.startPos, buildStepStmt(ifTok.line))
						scanExprUntil(function(t)
							return t.kind == "keyword" and t.text == "then"
						end)
						if peek().text == "then" then
							consume()
						end
						parseBlock(activeFrameVar)
						while peek().kind == "keyword" and peek().text == "elseif" do
							consume()
							scanExprUntil(function(t)
								return t.kind == "keyword" and t.text == "then"
							end)
							if peek().text == "then" then
								consume()
							end
							parseBlock(activeFrameVar)
						end
						if peek().kind == "keyword" and peek().text == "else" then
							consume()
							parseBlock(activeFrameVar)
						end
						if peek().text == "end" then
							consume()
						end
					elseif cur.kind == "keyword" and cur.text == "for" then
						local forTok = consume()
						addInsert(forTok.startPos, buildStepStmt(forTok.line))
						local loopVars = {}
						while peek().kind ~= "eof" do
							local t = peek()
							if t.kind == "ident" then
								loopVars[#loopVars + 1] = t.text
								consume()
								if peek().text == ":" then
									skipLuauTypeAnnotation()
								end
							elseif t.text == "," then
								consume()
							else
								break
							end
						end
						scanExprUntil(function(t)
							return t.kind == "keyword" and t.text == "do"
						end)
						if peek().text == "do" then
							consume()
						end
						pushScope()
						for i = 1, #loopVars do
							addLocal(loopVars[i])
						end
						parseBlock(activeFrameVar)
						popScope()
						if peek().text == "end" then
							consume()
						end
					elseif cur.kind == "keyword" and cur.text == "function" then
						local fnTok = consume()
						addInsert(fnTok.startPos, buildStepStmt(fnTok.line))
						local nameParts = {}
						local hasSelf = false
						while peek().kind == "ident" do
							nameParts[#nameParts + 1] = consume().text
							if peek().text == "." then
								consume()
							elseif peek().text == ":" then
								consume()
								hasSelf = true
								if peek().kind == "ident" then
									nameParts[#nameParts + 1] = consume().text
								end
								break
							else
								break
							end
						end
						local fnName = #nameParts > 0 and table.concat(nameParts, ".") or "anonymous"
						parseFunctionBody(fnName, fnTok.line, hasSelf)
					elseif cur.kind == "keyword" and cur.text == "local" then
						local locTok = consume()
						addInsert(locTok.startPos, buildStepStmt(locTok.line))
						if peek().kind == "keyword" and peek().text == "function" then
							consume()
							local fnName = "local_fn"
							if peek().kind == "ident" then
								fnName = consume().text
								addLocal(fnName)
							end
							parseFunctionBody(fnName, locTok.line, false)
						else
							local newVars = {}
							while peek().kind == "ident" do
								newVars[#newVars + 1] = consume().text
								if peek().text == ":" then
									skipLuauTypeAnnotation()
								end
								if peek().text == "," then
									consume()
								else
									break
								end
							end
							if peek().text == "=" then
								consume()
								scanExpressionOrCallChain()
							end
							for i = 1, #newVars do
								addLocal(newVars[i])
							end
						end
					else
						parseAssignmentOrCall()
					end
				end

				if isTopChunk and #tokens > 1 and not lastWasReturn then
					local eofTok = tokens[#tokens]
					addInsert(eofTok.startPos, string.format(" __DBG_STEP_FINAL(%d,%s); __DBG_EXIT(%s);", eofTok.line, buildLocalsFnExpr(), activeFrameVar))
				end

				popScope()
				return lastWasReturn
			end

			-- Top-level chunk runs inside frame 0
			frameCounter = frameCounter + 1
			local rootFrameVar = "__dbg_f0"
			if #tokens > 1 then
				addInsert(tokens[1].startPos, string.format("local %s=__DBG_ENTER(%q,1,nil); ", rootFrameVar, "<chunk>"))
			end
			parseBlock(rootFrameVar, true)

			-- Sort edits by ascending position preserving insertion order for same pos
			for i = 1, #edits do
				edits[i]._ord = i
			end
			table.sort(edits, function(a, b)
				if a.pos ~= b.pos then
					return a.pos < b.pos
				end
				if a.replaceEnd ~= b.replaceEnd then
					return a.replaceEnd > b.replaceEnd
				end
				return a._ord < b._ord
			end)

			local out = {}
			local cursor = 1
			for i = 1, #edits do
				local ed = edits[i]
				if ed.pos > cursor then
					out[#out + 1] = string.sub(s, cursor, ed.pos - 1)
				end
				out[#out + 1] = ed.text
				if ed.replaceEnd >= ed.pos then
					cursor = ed.replaceEnd + 1
				else
					cursor = ed.pos
				end
			end
			if cursor <= #s then
				out[#out + 1] = string.sub(s, cursor)
			end

			return table.concat(out)
		end

		function Debugger.new(compat, utils, logger, opts)
			local options = opts or {}
			local maxTimeline = options.maxTimeline or 400
			local maxErrors = options.maxErrors or 200

			local self = {}
			local listeners = {}
			local connections = {}

			local breakpoints = {} -- [line] = true
			local watches = {}     -- array of { id, expr, value, isError }
			local nextWatchId = 0

			local timelineBuf = utils.createRingBuffer(maxTimeline)
			local errorBuf = utils.createRingBuffer(maxErrors)
			local outputBuf = utils.createRingBuffer(300)
			local nextTimelineId = 0
			local nextErrorId = 0
			local nextOutputId = 0

			local session = {
				status = "idle", -- "idle" | "running" | "paused" | "error" | "finished"
				scriptName = "Scratch.lua",
				scriptFullName = "Scratch.lua",
				scriptClass = "Script",
				scriptId = nil,
				source = "-- Load a script from Script Explorer or write Luau here\nlocal a = 10\nlocal b = 20\nlocal sum = a + b\nprint('Sum =', sum)\nreturn sum",
				currentLine = 1,
				selectedLine = 1,
				stepMode = "continue", -- "continue" | "step_into" | "step_over" | "step_out" | "pause"
				targetDepth = 0,
				pauseRequested = false,
				callStack = {},
				scriptGlobals = {},
				lastReturn = nil,
				lastError = nil,
				co = nil,
				mainCo = nil,
				sandboxEnv = nil,
				runId = 0,
			}

			local function notify(evType, payload)
				for i = #listeners, 1, -1 do
					local cb = listeners[i]
					if type(cb) == "function" then
						pcall(cb, evType, payload)
					end
				end
			end

			local function recordTimeline(kind, line, fnName, detail)
				nextTimelineId = nextTimelineId + 1
				local entry = {
					id = nextTimelineId,
					timestamp = compat.formatTimestamp(),
					clock = compat.clock(),
					kind = kind,
					line = line or session.currentLine or 1,
					funcName = fnName or "",
					depth = #session.callStack,
					detail = tostring(detail or ""),
				}
				timelineBuf.push(entry)
				return entry
			end

			local function recordError(origin, scriptName, line, message, trace)
				nextErrorId = nextErrorId + 1
				local errRec = {
					id = nextErrorId,
					timestamp = compat.formatTimestamp(),
					origin = origin or "Debugger",
					scriptName = tostring(scriptName or session.scriptFullName),
					line = tonumber(line),
					message = tostring(message or "Unknown error"),
					trace = tostring(trace or ""),
				}
				errorBuf.push(errRec)
				if logger then
					logger.log("ERROR", origin or "Debugger", string.format("%s:%s -> %s", errRec.scriptName, tostring(errRec.line or "?"), errRec.message))
				end
				notify("error", errRec)
				return errRec
			end

			local function recordOutput(kind, msg)
				nextOutputId = nextOutputId + 1
				local rec = {
					id = nextOutputId,
					timestamp = compat.formatTimestamp(),
					kind = kind or "print",
					text = tostring(msg or ""),
				}
				outputBuf.push(rec)
				return rec
			end

			local function evaluateWatchItem(item)
				local frame = session.callStack[#session.callStack]
				local localsMap = (frame and type(frame.getLocals) == "function") and frame.getLocals() or {}
				local envBase = session.sandboxEnv or (compat.genv or compat.globalEnv)
				local watchEnv = setmetatable({}, {
					__index = function(_, key)
						if localsMap[key] ~= nil then
							return localsMap[key]
						end
						if type(envBase) == "table" then
							return envBase[key]
						end
						return nil
					end,
				})

				local fn, compErr = compat.compileChunk("return " .. item.expr, "WatchEval", watchEnv)
				if not fn then
					item.isError = true
					item.value = "Syntax: " .. tostring(compErr)
					return item
				end
				local okExec, res = pcall(fn)
				if not okExec then
					item.isError = true
					item.value = "Err: " .. tostring(res)
				else
					item.isError = false
					item.value = utils.formatValueShort(res, 120)
				end
				return item
			end

			function self.refreshWatches()
				for i = 1, #watches do
					evaluateWatchItem(watches[i])
				end
			end

			-- Attach real Roblox live runtime error listeners if available
			function self.attachRuntimeMonitors()
				local scriptCtx = compat.getService("ScriptContext")
				if scriptCtx and scriptCtx.Error and type(scriptCtx.Error.Connect) == "function" then
					local ok, conn = pcall(function()
						return scriptCtx.Error:Connect(function(msg, trace, scriptInst)
							local sName = "PlaceScript"
							if scriptInst ~= nil then
								local okFn, fn = pcall(function()
									return scriptInst:GetFullName()
								end)
								if okFn and type(fn) == "string" then
									sName = fn
								end
							end
							local lineNo = tonumber(string.match(tostring(msg), ":(%d+):"))
								or tonumber(string.match(tostring(trace), ":(%d+)"))
							recordError("ScriptContext", sName, lineNo, msg, trace)
						end)
					end)
					if ok and conn then
						connections[#connections + 1] = conn
					end
				end

				local logSvc = compat.getService("LogService")
				if logSvc and logSvc.MessageOut and type(logSvc.MessageOut.Connect) == "function" then
					local EnumLib = compat.getGlobal("Enum")
					local ok, conn = pcall(function()
						return logSvc.MessageOut:Connect(function(msg, msgType)
							local isErr = EnumLib and msgType == EnumLib.MessageType.MessageError
							local isWarn = EnumLib and msgType == EnumLib.MessageType.MessageWarning
							if isErr then
								local lineNo = tonumber(string.match(tostring(msg), ":(%d+):"))
								recordError("LogService", "Output", lineNo, msg, "")
							elseif isWarn then
								recordOutput("warn", msg)
							end
						end)
					end)
					if ok and conn then
						connections[#connections + 1] = conn
					end
				end
			end

			function self.loadScript(optsLoad)
				local o = optsLoad or {}
				self.stop()
				session.scriptName = tostring(o.name or "Scratch.lua")
				session.scriptFullName = tostring(o.fullName or session.scriptName)
				session.scriptClass = tostring(o.className or "Script")
				session.scriptId = o.scriptId
				session.source = tostring(o.source or "")
				session.currentLine = 1
				session.selectedLine = 1
				session.status = "idle"
				session.lastError = nil
				session.lastReturn = nil
				session.callStack = {}
				session.scriptGlobals = {}
				notify("loaded", self.getState())
			end

			function self.setSource(src)
				session.source = tostring(src or "")
				notify("sourceChanged", self.getState())
			end

			function self.getSource()
				return session.source
			end

			function self.toggleBreakpoint(line)
				local ln = math.max(1, math.floor(tonumber(line) or 1))
				if breakpoints[ln] then
					breakpoints[ln] = nil
				else
					breakpoints[ln] = true
				end
				notify("breakpoints", self.getBreakpoints())
				return breakpoints[ln] == true
			end

			function self.setBreakpoint(line, enabled)
				local ln = math.max(1, math.floor(tonumber(line) or 1))
				breakpoints[ln] = enabled and true or nil
				notify("breakpoints", self.getBreakpoints())
			end

			function self.clearBreakpoints()
				breakpoints = {}
				notify("breakpoints", self.getBreakpoints())
			end

			function self.getBreakpoints()
				local list = {}
				for ln, on in pairs(breakpoints) do
					if on then
						list[#list + 1] = ln
					end
				end
				table.sort(list)
				return list
			end

			function self.hasBreakpoint(line)
				return breakpoints[line] == true
			end

			function self.addWatch(expr)
				local trimmed = string.match(tostring(expr or ""), "^%s*(.-)%s*$")
				if not trimmed or trimmed == "" then
					return nil
				end
				nextWatchId = nextWatchId + 1
				local item = {
					id = nextWatchId,
					expr = trimmed,
					value = "<not run>",
					isError = false,
				}
				watches[#watches + 1] = item
				if session.status == "paused" or session.status == "error" then
					evaluateWatchItem(item)
				end
				notify("watches", watches)
				return item
			end

			function self.removeWatch(id)
				for i = #watches, 1, -1 do
					if watches[i].id == id then
						table.remove(watches, i)
						break
					end
				end
				notify("watches", watches)
			end

			function self.getWatches()
				local copy = {}
				for i = 1, #watches do
					copy[i] = watches[i]
				end
				return copy
			end

			function self.navigateToLine(line)
				local total = math.max(1, utils.countLines(session.source))
				local clamped = math.max(1, math.min(total, math.floor(tonumber(line) or 1)))
				session.selectedLine = clamped
				notify("navigate", clamped)
				return clamped
			end

			local function buildSandboxEnv(runId)
				local baseGlobal = compat.genv or compat.globalEnv or _G
				local scriptGlobals = {}
				session.scriptGlobals = scriptGlobals

				local function makePrint(kind)
					return function(...)
						local args = compat.pack(...)
						local parts = {}
						for i = 1, args.n do
							parts[i] = tostring(args[i])
						end
						local text = table.concat(parts, "\t")
						recordOutput(kind, text)
						if logger then
							logger.log(kind == "warn" and "WARN" or "INFO", "ScriptOut", text)
						end
					end
				end

				local env = {
					print = makePrint("print"),
					warn = makePrint("warn"),
				}

				local function shouldPauseAtLine(line)
					if session.runId ~= runId then
						return false
					end
					if session.pauseRequested then
						return true
					end
					if breakpoints[line] then
						return true
					end
					local m = session.stepMode
					if m == "step_into" then
						return true
					elseif m == "step_over" then
						return #session.callStack <= session.targetDepth
					elseif m == "step_out" then
						return #session.callStack < session.targetDepth
					elseif m == "pause" then
						return true
					end
					return false
				end

				local function updateTopFrameLine(line, localsFn)
					local top = session.callStack[#session.callStack]
					if top then
						top.line = line
						if type(localsFn) == "function" then
							top.getLocals = localsFn
						end
					end
					session.currentLine = line
					session.selectedLine = line
				end

				env.__DBG_ENTER = function(fnName, defLine, localsFn)
					local frame = {
						name = fnName or "anonymous",
						defLine = defLine or 1,
						line = defLine or 1,
						getLocals = localsFn,
					}
					session.callStack[#session.callStack + 1] = frame
					recordTimeline("ENTER", defLine, frame.name, string.format("Enter %s", frame.name))
					return frame
				end

				env.__DBG_EXIT = function(frame)
					local top = session.callStack[#session.callStack]
					if top == frame then
						session.callStack[#session.callStack] = nil
						recordTimeline("EXIT", top.line, top.name, string.format("Exit %s", top.name))
					else
						for i = #session.callStack, 1, -1 do
							if session.callStack[i] == frame then
								table.remove(session.callStack, i)
								break
							end
						end
					end
				end

				env.__DBG_RET = function(frame, ...)
					env.__DBG_EXIT(frame)
					return ...
				end

				env.__DBG_STEP = function(line, localsFn)
					updateTopFrameLine(line, localsFn)
					local top = session.callStack[#session.callStack]
					recordTimeline("LINE", line, top and top.name or "", "Line " .. tostring(line))
					if coroutine.running() == session.mainCo and shouldPauseAtLine(line) then
						session.pauseRequested = false
						session.status = "paused"
						self.refreshWatches()
						recordTimeline("PAUSE", line, top and top.name or "", breakpoints[line] and "Breakpoint hit" or ("Step: " .. tostring(session.stepMode)))
						notify("paused", self.getState())
						coroutine.yield("__DBG_PAUSE__")
					end
				end

				env.__DBG_STEP_FINAL = function(line, localsFn)
					updateTopFrameLine(line, localsFn)
				end

				setmetatable(env, {
					__index = function(_, key)
						if scriptGlobals[key] ~= nil then
							return scriptGlobals[key]
						end
						if type(baseGlobal) == "table" then
							return baseGlobal[key]
						end
						return nil
					end,
					__newindex = function(_, key, val)
						scriptGlobals[key] = val
					end,
				})

				return env
			end

			local function resumeLoop(runId, syncMode)
				local function stepCoroutine()
					if session.runId ~= runId or not session.co then
						return
					end
					if coroutine.status(session.co) == "dead" then
						if session.status == "running" then
							session.status = "finished"
							notify("finished", self.getState())
						end
						return
					end

					session.status = "running"
					notify("running", self.getState())

					local res = compat.pack(coroutine.resume(session.co))
					local ok = res[1]

					if session.runId ~= runId then
						return
					end

					if not ok then
						local errMsg = tostring(res[2] or "Runtime Error")
						session.status = "error"
						session.lastError = errMsg
						local errLine = tonumber(string.match(errMsg, ":(%d+):")) or session.currentLine
						session.currentLine = errLine
						session.selectedLine = errLine
						self.refreshWatches()
						local dbgLib = compat.getDebugLib()
						local trace = (dbgLib and type(dbgLib.traceback) == "function")
							and pcall(dbgLib.traceback, session.co, errMsg)
							and select(2, pcall(dbgLib.traceback, session.co, errMsg))
							or errMsg
						recordTimeline("ERROR", errLine, "", errMsg)
						recordError("Script", session.scriptFullName, errLine, errMsg, trace)
						notify("state", self.getState())
						return
					end

					local yieldMarker = res[2]
					if coroutine.status(session.co) == "dead" then
						local retVals = {}
						for i = 2, res.n do
							retVals[#retVals + 1] = utils.formatValueShort(res[i], 80)
						end
						session.lastReturn = #retVals > 0 and table.concat(retVals, ", ") or "(none)"
						session.status = "finished"
						session.callStack = {}
						self.refreshWatches()
						recordTimeline("FINISH", session.currentLine, "", "Completed: " .. session.lastReturn)
						if logger then
							logger.log("INFO", "Debugger", string.format("%s finished (return: %s)", session.scriptName, session.lastReturn))
						end
						notify("finished", self.getState())
						return
					end

					if yieldMarker == "__DBG_PAUSE__" then
						-- Yielded cleanly on breakpoint or step
						return
					end

					-- Script yielded naturally (e.g. task.wait / coroutine.yield inside user code)
					if not syncMode then
						compat.defer(stepCoroutine)
					end
				end

				if syncMode then
					stepCoroutine()
				else
					compat.spawn(stepCoroutine)
				end
			end

			function self.start(runOpts)
				local rOpts = runOpts or {}
				self.stop()

				session.runId = session.runId + 1
				local thisRunId = session.runId
				session.callStack = {}
				session.lastError = nil
				session.lastReturn = nil
				session.currentLine = 1
				session.selectedLine = 1
				session.pauseRequested = rOpts.startPaused == true
				session.stepMode = rOpts.startPaused and "step_into" or "continue"
				session.targetDepth = 0

				timelineBuf.clear()
				outputBuf.clear()

				local env = buildSandboxEnv(thisRunId)
				session.sandboxEnv = env

				local instrumented = Debugger.instrumentSource(session.source)
				local chunk, compErr = compat.compileChunk(instrumented, session.scriptName, env)
				if not chunk then
					-- Graceful fallback without local-capture closures if instrumentation hit a rare edge case
					local rawChunk, rawErr = compat.compileChunk(session.source, session.scriptName, env)
					if not rawChunk then
						session.status = "error"
						session.lastError = tostring(rawErr or compErr)
						local errLine = tonumber(string.match(session.lastError, ":(%d+):")) or 1
						session.currentLine = errLine
						session.selectedLine = errLine
						recordError("Compile", session.scriptFullName, errLine, session.lastError, "")
						notify("state", self.getState())
						return false, session.lastError
					end
					chunk = rawChunk
					if logger then
						logger.log("WARN", "Debugger", "Running without line instrumentation: " .. tostring(compErr))
					end
				end

				local co = coroutine.create(function()
					session.mainCo = coroutine.running()
					return chunk()
				end)
				session.co = co
				recordTimeline("START", 1, "<chunk>", "Execution started: " .. session.scriptName)
				resumeLoop(thisRunId, rOpts.sync == true)
				return true, self.getState()
			end

			function self.stepInto(syncMode)
				if session.status == "idle" or session.status == "finished" or session.status == "error" then
					return self.start({ startPaused = true, sync = syncMode })
				end
				if session.status ~= "paused" then
					return false, "not paused"
				end
				session.stepMode = "step_into"
				session.pauseRequested = false
				resumeLoop(session.runId, syncMode == true)
				return true
			end

			function self.stepOver(syncMode)
				if session.status == "idle" or session.status == "finished" or session.status == "error" then
					return self.start({ startPaused = true, sync = syncMode })
				end
				if session.status ~= "paused" then
					return false, "not paused"
				end
				session.stepMode = "step_over"
				session.targetDepth = #session.callStack
				session.pauseRequested = false
				resumeLoop(session.runId, syncMode == true)
				return true
			end

			function self.stepOut(syncMode)
				if session.status ~= "paused" then
					return false, "not paused"
				end
				session.stepMode = "step_out"
				session.targetDepth = #session.callStack
				session.pauseRequested = false
				resumeLoop(session.runId, syncMode == true)
				return true
			end

			function self.continueRun(syncMode)
				if session.status == "idle" or session.status == "finished" or session.status == "error" then
					return self.start({ startPaused = false, sync = syncMode })
				end
				if session.status ~= "paused" then
					return false, "not paused"
				end
				session.stepMode = "continue"
				session.pauseRequested = false
				resumeLoop(session.runId, syncMode == true)
				return true
			end

			function self.pause()
				if session.status == "running" then
					session.pauseRequested = true
					session.stepMode = "pause"
					return true
				end
				return false
			end

			function self.stop()
				session.runId = session.runId + 1
				session.co = nil
				session.mainCo = nil
				session.pauseRequested = false
				if session.status ~= "idle" then
					session.status = "idle"
				end
				notify("state", self.getState())
			end

			function self.getCallStack()
				local frames = {}
				for i = #session.callStack, 1, -1 do
					local f = session.callStack[i]
					frames[#frames + 1] = {
						level = #session.callStack - i + 1,
						depth = i,
						name = f.name,
						line = f.line,
						defLine = f.defLine,
					}
				end
				return frames
			end

			function self.getLocals(frameDepth)
				local targetIdx = frameDepth or #session.callStack
				local frame = session.callStack[targetIdx]
				if not frame or type(frame.getLocals) ~= "function" then
					return {}
				end
				local ok, raw = pcall(frame.getLocals)
				if not ok or type(raw) ~= "table" then
					return {}
				end
				local list = {}
				for k, v in pairs(raw) do
					list[#list + 1] = {
						name = tostring(k),
						type = type(v),
						value = utils.formatValueShort(v, 100),
					}
				end
				table.sort(list, function(a, b)
					return a.name < b.name
				end)
				return list
			end

			function self.getGlobals()
				local list = {}
				for k, v in pairs(session.scriptGlobals) do
					if not string.match(tostring(k), "^__DBG_") then
						list[#list + 1] = {
							name = tostring(k),
							type = type(v),
							value = utils.formatValueShort(v, 100),
							scope = "Script",
						}
					end
				end
				table.sort(list, function(a, b)
					return a.name < b.name
				end)
				return list
			end

			function self.getTimeline(newestFirst)
				return timelineBuf.getAll(newestFirst == true)
			end

			function self.getRuntimeErrors(newestFirst)
				return errorBuf.getAll(newestFirst ~= false)
			end

			function self.clearRuntimeErrors()
				errorBuf.clear()
				notify("error", nil)
			end

			function self.getOutput()
				return outputBuf.getAll(false)
			end

			function self.getScriptContext()
				local caps = compat.caps
				local dbgInfo = "debug.info: " .. (caps.hasDebugInfo and "Yes" or "No")
					.. " | traceback: " .. (caps.hasDebugTraceback and "Yes" or "No")
					.. " | sethook: " .. (caps.hasDebugSetHook and "Yes" or "Unavailable (Luau)")
					.. " | getlocal: " .. (caps.hasDebugGetLocal and "Yes" or "Unavailable (Luau)")
					.. " | getupvalues: " .. (caps.hasDebugGetUpvalues and "Yes" or "No")
					.. " | getstack: " .. (caps.hasDebugGetStack and "Yes" or "No")
				return {
					scriptName = session.scriptName,
					scriptFullName = session.scriptFullName,
					scriptClass = session.scriptClass,
					scriptId = session.scriptId,
					status = session.status,
					currentLine = session.currentLine,
					selectedLine = session.selectedLine,
					callDepth = #session.callStack,
					executor = caps.executor,
					scriptContextSignal = caps.hasScriptContextError,
					logServiceSignal = caps.hasLogServiceMessageOut,
					runtimeSummary = dbgInfo,
				}
			end

			function self.getState()
				return {
					status = session.status,
					scriptName = session.scriptName,
					scriptFullName = session.scriptFullName,
					scriptClass = session.scriptClass,
					scriptId = session.scriptId,
					source = session.source,
					currentLine = session.currentLine,
					selectedLine = session.selectedLine,
					stepMode = session.stepMode,
					callDepth = #session.callStack,
					lastReturn = session.lastReturn,
					lastError = session.lastError,
					breakpoints = self.getBreakpoints(),
				}
			end

			function self.subscribe(fn)
				if type(fn) ~= "function" then
					return function() end
				end
				listeners[#listeners + 1] = fn
				return function()
					for i = #listeners, 1, -1 do
						if listeners[i] == fn then
							table.remove(listeners, i)
							break
						end
					end
				end
			end

			function self.destroy()
				self.stop()
				for i = 1, #connections do
					pcall(function()
						connections[i]:Disconnect()
					end)
				end
				connections = {}
			end

			self.attachRuntimeMonitors()
			return self
		end

		return Debugger
	end

	__MODULE_LOADERS['ui'] = function()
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
	end

	__MODULE_LOADERS['init'] = function()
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
	end

	return require("init")
end)()
end)()

return DeltaLuauDebugger.start()
