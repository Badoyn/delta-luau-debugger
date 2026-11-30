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
