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
