-- run_tests.lua
-- End-to-end test suite for Delta Custom Luau Debugger & Script Exporter.

local function loadModule(pathNoExt)
	local base = string.gsub(pathNoExt, "^tests/", "")
	local candidates = {
		pathNoExt,
		"./" .. pathNoExt,
		"./" .. base,
		string.gsub(pathNoExt, "/", "."),
	}
	for i = 1, #candidates do
		local ok, mod = pcall(require, candidates[i])
		if ok and mod ~= nil then
			return mod
		end
	end
	error("Failed to require " .. tostring(pathNoExt))
end

local MockEnv = loadModule("tests/mock_env")
local DeltaDebugger = loadModule("src/init")

local passed = 0
local failed = 0

local function assertTrue(cond, msg)
	if not cond then
		error("ASSERT FAILED: " .. tostring(msg), 2)
	end
end

local function assertEq(actual, expected, msg)
	if actual ~= expected then
		error(string.format("ASSERT EQ FAILED (%s): got=%s expected=%s", tostring(msg), tostring(actual), tostring(expected)), 2)
	end
end

local function runTest(name, fn)
	local ok, err = pcall(fn)
	if ok then
		passed = passed + 1
		print("[PASS] " .. name)
	else
		failed = failed + 1
		print("[FAIL] " .. name .. " -> " .. tostring(err))
	end
end

local function findAllByClass(root, className, out)
	out = out or {}
	local children = root:GetChildren()
	for i = 1, #children do
		local c = children[i]
		if c.ClassName == className then
			out[#out + 1] = c
		end
		findAllByClass(c, className, out)
	end
	return out
end

local function findButtonByTextPrefix(root, prefix)
	local btns = findAllByClass(root, "TextButton")
	for i = 1, #btns do
		if string.sub(tostring(btns[i].Text or ""), 1, #prefix) == prefix then
			return btns[i]
		end
	end
	return nil
end

local function findLabelByTextSubstr(root, sub)
	local labels = findAllByClass(root, "TextLabel")
	for i = 1, #labels do
		if string.find(tostring(labels[i].Text or ""), sub, 1, true) then
			return labels[i]
		end
	end
	return nil
end

-- ============================================================================
-- TESTS
-- ============================================================================

runTest("T1: Compat recursive mkdir, path sanitization, JSON, and security-respecting Source reader", function()
	local env = MockEnv.create()
	local dbg = DeltaDebugger.new({ env = env, ui = false })
	local compat = dbg.compat

	assertEq(compat.caps.executor, "Delta 2.654", "executor identified")
	assertEq(compat.caps.hasDebugSetHook, false, "honest sethook=false in Luau")

	local okDir, errDir = compat.ensureFolderPath("RobloxDump/Scripts/ReplicatedStorage/Shared")
	assertTrue(okDir, "recursive folder creation: " .. tostring(errDir))
	assertTrue(env._folders["RobloxDump"], "root folder created")
	assertTrue(env._folders["RobloxDump/Scripts/ReplicatedStorage/Shared"], "leaf folder created")

	assertEq(DeltaDebugger.Utils.sanitizePathSegment('Bad/Name:1*?"<>|'), "Bad_Name_1______", "path segment sanitized")
	assertEq(DeltaDebugger.Utils.sanitizePathSegment(".."), "Item", "dotdot prevented")

	local cam = env.game.StarterPlayer.StarterPlayerScripts.CameraController
	local okSrc, src = compat.readScriptSourceSafe(cam)
	assertTrue(okSrc and string.find(src, "computeOffset", 1, true) ~= nil, "readable Source retrieved")

	local srv = env.game.ServerScriptService.GameServer
	local okSrv, srvSrc, srvErr = compat.readScriptSourceSafe(srv)
	assertEq(okSrv, false, "protected Source returns false without bypassing security")
	assertEq(srvSrc, nil, "protected Source is nil")
	assertTrue(string.find(tostring(srvErr), "capability", 1, true) ~= nil, "security error captured")

	dbg.destroy()
end)

runTest("T2: Script Explorer scans Place, builds tree, filters, and inspects properties", function()
	local env = MockEnv.create()
	local dbg = DeltaDebugger.new({ env = env, ui = false })
	local ok, st = dbg.explorer.scanPlace({ sync = true })
	assertTrue(ok, "scan succeeded")
	assertEq(st.foundCount, 5, "found 5 scripts (Script, LocalScript x2, ModuleScript x2)")
	assertEq(st.unavailableCount, 2, "2 scripts marked Source Unavailable")

	local mods = dbg.explorer.getScripts({ scriptType = "ModuleScript" })
	assertEq(#mods, 2, "filtered ModuleScript count")

	local searched = dbg.explorer.getScripts({ search = "CameraController" })
	assertEq(#searched, 1, "search matched CameraController")
	assertEq(searched[1].SourceAvailability, "Available", "CameraController available")

	local props = dbg.explorer.getProperties(searched[1].id)
	assertEq(props.ClassName, "LocalScript", "property ClassName")
	assertEq(props.Attributes.Version, '"1.2"', "attributes extracted")

	local treeRows = dbg.explorer.getVisibleTreeRows({}, {})
	assertTrue(#treeRows >= 7, "tree contains services, folders, and script rows")

	-- Collapse ReplicatedStorage and verify child rows hide
	dbg.explorer.getVisibleTreeRows({}, { ["game/ReplicatedStorage"] = false })
	local collapsedRows = dbg.explorer.getVisibleTreeRows({}, { ["game/ReplicatedStorage"] = false })
	assertTrue(#collapsedRows < #treeRows, "collapsing folder hides descendants")

	dbg.destroy()
end)

runTest("T3: Export Manager Dump All Scripts creates exact RobloxDump hierarchy, JSON metadata, and README", function()
	local env = MockEnv.create()
	local dbg = DeltaDebugger.new({ env = env, ui = false })
	local ok, st = dbg.explorer.dumpAllScripts({ sync = true })
	assertTrue(ok, "dump succeeded")
	assertEq(st.foundCount, 5, "found 5")
	assertEq(st.exportedCount, 3, "exported 3 available scripts")
	assertEq(st.unavailableCount, 2, "2 unavailable scripts")
	assertEq(st.errorCount, 0, "0 filesystem errors")

	-- Verify hierarchy & duplicate-name disambiguation
	assertTrue(env._files["RobloxDump/Scripts/StarterPlayer/StarterPlayerScripts/CameraController.lua"] ~= nil, "LocalScript exported under hierarchy")
	assertTrue(env._files["RobloxDump/Scripts/ReplicatedStorage/Shared/Config.lua"] ~= nil, "first Config.lua exported")
	assertTrue(env._files["RobloxDump/Scripts/ReplicatedStorage/Shared/Config_2.lua"] ~= nil, "duplicate Config_2.lua disambiguated")

	-- Verify Metadata & README
	local instancesJson = env._files["RobloxDump/Metadata/instances.json"]
	local reportJson = env._files["RobloxDump/Metadata/dump_report.json"]
	local readmeTxt = env._files["RobloxDump/README.txt"]
	assertTrue(type(instancesJson) == "string", "instances.json written")
	assertTrue(type(reportJson) == "string", "dump_report.json written")
	assertTrue(type(readmeTxt) == "string", "README.txt written")
	assertTrue(string.find(instancesJson, '"Source Unavailable"', 1, true) ~= nil, "unavailable scripts recorded in instances.json")
	assertTrue(string.find(instancesJson, '"ScriptType"', 1, true) ~= nil, "ScriptType metadata present")
	assertTrue(string.find(instancesJson, '"ExportStatus"', 1, true) ~= nil, "ExportStatus metadata present")
	assertTrue(string.find(reportJson, '"exported": 3', 1, true) ~= nil, "report stats match")

	-- Verify duplicate concurrent export protection & cancel()
	local okAsync, stAsync = dbg.explorer.dumpAllScripts({ sync = false })
	-- Note: mock task.spawn runs synchronously unless yielding; test cancel flag directly when idle returns false
	assertEq(dbg.explorer.cancel(), false, "cancel returns false when idle")

	dbg.destroy()
end)

runTest("T3b: Async scan/dump cancellation & progress reporting across yielding slices", function()
	local env = MockEnv.create({ emptyPlace = true })
	local yieldCount = 0
	local pendingYieldFn = nil
	env.task.spawn = function(fn)
		local co = coroutine.create(fn)
		local ok, err = coroutine.resume(co)
		if not ok then
			error(err)
		end
		pendingYieldFn = co
	end
	env.task.wait = function()
		yieldCount = yieldCount + 1
		coroutine.yield("frame_wait")
	end

	-- Create 150 scripts so chunked scan yields at frame boundary
	local rep = env.game.ReplicatedStorage
	for i = 1, 150 do
		local sc = env._createInstance("ModuleScript", "Mod_" .. tostring(i))
		sc.Source = "return " .. tostring(i)
		sc.Parent = rep
	end

	local dbg = DeltaDebugger.new({ env = env, ui = false, frameBudgetSec = 0 })
	local okStart = dbg.explorer.dumpAllScripts({ sync = false })
	assertTrue(okStart, "async dump started")
	assertEq(dbg.explorer.isRunning(), true, "explorer reports running while yielded")

	-- Guard against duplicate concurrent export
	local okDup, errDup = dbg.explorer.dumpAllScripts({ sync = false })
	assertEq(okDup, false, "concurrent export blocked")
	assertTrue(string.find(tostring(errDup), "already in progress", 1, true) ~= nil, "duplicate export message")

	-- Request cancel and resume coroutine to completion
	assertEq(dbg.explorer.cancel(), true, "cancel accepted while running")
	while pendingYieldFn and coroutine.status(pendingYieldFn) ~= "dead" do
		local okR, errR = coroutine.resume(pendingYieldFn)
		if not okR then
			error(errR)
		end
	end
	assertEq(dbg.explorer.isRunning(), false, "stopped after cancel")
	assertEq(dbg.explorer.getState().phase, "Cancelled", "phase marked Cancelled")
	assertTrue(yieldCount >= 1, "async operation yielded without blocking main thread")

	dbg.destroy()
end)

runTest("T4: Custom Luau Debugger Breakpoints, Step Into/Over/Out, Call Stack, Locals, Globals, Watch, Timeline", function()
	local env = MockEnv.create()
	local dbg = DeltaDebugger.new({ env = env, ui = false })
	local d = dbg.debugger

	local scriptCode = [[globalCounter = 0
local function helper(n)
	local doubled = n * 2
	return doubled + 1
end
local function main()
	local x = 5
	local y = helper(x)
	globalCounter = y
	return y
end
local finalVal = main()
return finalVal]]

	d.loadScript({ name = "DebugTarget.lua", fullName = "ReplicatedStorage.DebugTarget", className = "ModuleScript", source = scriptCode })
	d.addWatch("x + 10")
	d.addWatch("doubled")
	d.setBreakpoint(7, true) -- local x = 5

	d.start({ sync = true })
	assertEq(d.getState().status, "paused", "paused at breakpoint")
	assertEq(d.getState().currentLine, 7, "paused at line 7")

	-- Step Over line 7 -> line 8 (local y = helper(x))
	d.stepOver(true)
	assertEq(d.getState().currentLine, 8, "stepOver to line 8")

	-- Verify local x=5 and watch "x + 10" = 15
	local locals = d.getLocals()
	local hasX = false
	for _, lv in ipairs(locals) do
		if lv.name == "x" and lv.value == "5" then
			hasX = true
		end
	end
	assertTrue(hasX, "local x=5 visible at line 8")
	local watches = d.getWatches()
	assertEq(watches[1].value, "15", "watch expression evaluated against paused local x")

	-- Step Into helper(x) -> enters helper at line 3
	d.stepInto(true)
	assertEq(d.getState().currentLine, 3, "stepInto entered helper line 3")
	local stack = d.getCallStack()
	assertEq(#stack, 3, "call stack depth 3: helper -> main -> <chunk>")
	assertEq(stack[1].name, "helper", "top frame is helper")
	assertEq(stack[2].name, "main", "caller frame is main")

	-- Step Over line 3 -> line 4, then inspect `doubled` watch
	d.stepOver(true)
	assertEq(d.getState().currentLine, 4, "stepOver inside helper to line 4")
	assertEq(d.getWatches()[2].value, "10", "watch 'doubled' = 10")

	-- Step Out of helper -> returns to line 9 (`globalCounter = y`)
	d.stepOut(true)
	assertEq(d.getState().currentLine, 9, "stepOut returned to main line 9")
	assertEq(#d.getCallStack(), 2, "call stack popped back to depth 2")

	-- Continue to end
	d.continueRun(true)
	local fin = d.getState()
	assertEq(fin.status, "finished", "script finished")
	assertEq(fin.lastReturn, "11", "return value preserved (5*2+1=11)")

	local globals = d.getGlobals()
	local foundGlobal = false
	for _, g in ipairs(globals) do
		if g.name == "globalCounter" and g.value == "11" then
			foundGlobal = true
		end
	end
	assertTrue(foundGlobal, "globalCounter=11 recorded in Script Globals")
	assertTrue(#d.getTimeline(false) >= 10, "execution timeline recorded steps and frames")

	dbg.destroy()
end)

runTest("T5: Debugger captures Runtime Errors (sandbox crash + live ScriptContext.Error + LogService)", function()
	local env = MockEnv.create()
	local dbg = DeltaDebugger.new({ env = env, ui = false })
	local d = dbg.debugger

	local buggy = [[local function boom(a)
	local bad = a + nil
	return bad
end
boom(5)]]
	d.loadScript({ name = "Buggy.lua", source = buggy })
	d.start({ sync = true })

	assertEq(d.getState().status, "error", "status is error")
	assertEq(d.getState().currentLine, 2, "error pinpointed on line 2")
	assertTrue(#d.getCallStack() >= 2, "call stack preserved at error point")
	assertTrue(#d.getRuntimeErrors(true) >= 1, "runtime error recorded")

	-- Simulate live Place ScriptContext.Error & LogService.MessageOut
	env._scriptContext.Error:Fire("ReplicatedStorage.Net:42: attempt to index nil", "stack traceback:\nReplicatedStorage.Net:42", env.game.ReplicatedStorage.Shared.Config)
	env._logService.MessageOut:Fire("ServerScriptService.Init:9: failed", env.Enum.MessageType.MessageError)

	local errs = d.getRuntimeErrors(true)
	assertEq(#errs, 3, "captured sandbox error + ScriptContext.Error + LogService error")
	assertEq(errs[2].line, 42, "ScriptContext error line parsed")

	dbg.destroy()
end)

runTest("T6: End-to-End UI integration (Script Explorer, Dump All Scripts, Open in Editor, Debugger Controls, Console Export)", function()
	local env = MockEnv.create()
	local dbg = DeltaDebugger.start({ env = env, ui = true, sync = true })
	local gui = env._hui:FindFirstChild("DeltaLuauDebuggerUI")
	assertTrue(gui ~= nil, "UI mounted into gethui")

	-- Trigger Dump All Scripts
	local dumpBtn = findButtonByTextPrefix(gui, "Dump All Scripts")
	assertTrue(dumpBtn ~= nil, "Dump All Scripts button exists")
	dumpBtn.MouseButton1Click:Fire()
	env._flushDeferred()

	local statsLbl = gui:FindFirstChild("ExplorerStatsLabel", true)
	assertTrue(string.find(statsLbl.Text, "Found: 5 | Exported: 3 | Unavailable: 2", 1, true) ~= nil, "Explorer stats updated in UI")

	-- Select CameraController in tree and click Copy Path + Open in Editor
	local camLbl = findLabelByTextSubstr(gui, "CameraController")
	assertTrue(camLbl ~= nil and camLbl.Parent ~= nil, "CameraController tree row rendered")
	camLbl.Parent.MouseButton1Click:Fire()

	local cpPathBtn = findButtonByTextPrefix(gui, "Copy Path")
	cpPathBtn.MouseButton1Click:Fire()
	assertTrue(string.find(env._clipboard[#env._clipboard], "CameraController", 1, true) ~= nil, "Copy Path copied object path")

	local openEdBtn = findButtonByTextPrefix(gui, "Open in Editor")
	openEdBtn.MouseButton1Click:Fire()

	-- Verify switched to Debugger and CameraController source loaded
	local ctxLbl = gui:FindFirstChild("ScriptContextLabel", true)
	assertTrue(string.find(ctxLbl.Text, "CameraController", 1, true) ~= nil, "Debugger loaded CameraController context")

	-- Click line 7 in Debug View to toggle Breakpoint
	local line7 = gui:FindFirstChild("CodeLine_7", true)
	assertTrue(line7 ~= nil, "CodeLine_7 rendered")
	line7.MouseButton1Click:Fire()
	assertEq(dbg.debugger.hasBreakpoint(7), true, "clicking line 7 toggled breakpoint")

	-- Click Step Into -> Run
	local intoBtn = findButtonByTextPrefix(gui, "Into")
	intoBtn.MouseButton1Click:Fire()
	env._flushDeferred()
	assertEq(dbg.debugger.getState().status, "paused", "UI Into paused execution")

	local contBtn = findButtonByTextPrefix(gui, "Continue")
	assertTrue(contBtn ~= nil, "Run button updated to Continue when paused")
	contBtn.MouseButton1Click:Fire()
	env._flushDeferred()
	assertEq(dbg.debugger.getState().status, "paused", "hit breakpoint on line 7")
	contBtn.MouseButton1Click:Fire()
	env._flushDeferred()
	assertEq(dbg.debugger.getState().status, "finished", "finished after continuing past line 7")

	-- Console Export JSON
	dbg.selectTab("Console")
	local expJsonBtn = findButtonByTextPrefix(gui, "Export JSON")
	expJsonBtn.MouseButton1Click:Fire()
	local exportedLogFound = false
	for k, _ in pairs(env._files) do
		if string.find(k, "RobloxDump/logs_", 1, true) then
			exportedLogFound = true
		end
	end
	assertTrue(exportedLogFound, "Console exported JSON log into RobloxDump/")

	-- Close UI cleans up
	local closeBtn = findButtonByTextPrefix(gui, "X")
	closeBtn.MouseButton1Click:Fire()
	assertEq(dbg.isDestroyed(), true, "close button destroyed instance")
	assertEq(env._hui:FindFirstChild("DeltaLuauDebuggerUI"), nil, "ScreenGui removed")
end)

runTest("T7: Bundled dist/LuauDebugger.lua executes standalone and mounts UI cleanly", function()
	local env = MockEnv.create()
	local loader = loadfile("dist/LuauDebugger.lua")
	assertTrue(type(loader) == "function", "dist/LuauDebugger.lua compiles cleanly")
	setfenv(loader, env)
	local inst = loader()
	assertTrue(type(inst) == "table" and inst.explorer ~= nil and inst.debugger ~= nil, "standalone returned active debugger instance")
	local gui = env._hui:FindFirstChild("DeltaLuauDebuggerUI")
	assertTrue(gui ~= nil, "standalone mounted UI")
	local okDump, st = inst.explorer.dumpAllScripts({ sync = true })
	assertTrue(okDump and st.exportedCount == 3, "standalone bundle dumped 3 scripts")
	inst.destroy()
end)

print(string.format("\nSummary: %d passed, %d failed", passed, failed))
if failed > 0 then
	error("Test suite failed")
end
