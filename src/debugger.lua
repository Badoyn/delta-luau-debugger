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
