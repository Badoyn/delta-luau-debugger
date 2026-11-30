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
