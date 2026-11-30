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
