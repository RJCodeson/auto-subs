-- Read-only inspection. Do not import, replace, activate, or delete a comp here.
local M = {}
local function read(object, method, ...)
    if not object then return nil end
    local ok, result = pcall(function(...) return object[method](object, ...) end, ...)
    if ok then return result end
end
local function count(values)
    local n = 0
    if type(values) == "table" then for _ in pairs(values) do n = n + 1 end end
    return n
end
-- A narrow repair of published input attributes, with readback verification.
-- No UserControls access, comp imports, or animation updates.
function M.show_pages(resolve, style)
    local project = read(read(resolve, "GetProjectManager"), "GetCurrentProject")
    local timeline = read(project, "GetCurrentTimeline")
    if not timeline then return "Inspector visibility: no timeline" end
    local changed, failed, failures = 0, 0, {}
    for track = 1, tonumber(read(timeline, "GetTrackCount", "video")) or 0 do
        for _, item in ipairs(read(timeline, "GetItemListInTrack", "video", track) or {}) do
            for index = 1, tonumber(read(item, "GetFusionCompCount")) or 0 do
                local comp = read(item, "GetFusionCompByIndex", index)
                local tool = style.find_autosubs_tool(comp)
                if tool then
                    local ok, verified, rejected, err = pcall(style.restore_inspector_visibility, tool)
                    if ok and verified > 0 and rejected == 0 then
                        changed = changed + 1
                    else
                        failed = failed + 1
                        local reason = ok and (err or "no published controls verified") or verified
                        failures[#failures + 1] = tostring(reason)
                        print("[AutoSubs] Inspector visibility failed: " .. tostring(reason))
                    end
                end
            end
        end
    end
    return string.format("Inspector visibility: changed=%d failed=%d (visual confirmation required)", changed, failed)
        .. (#failures > 0 and ("\nFirst failure: " .. failures[1]) or "")
end
local function describe(lines, prefix, attributes)
    if type(attributes) ~= "table" then
        lines[#lines + 1] = prefix .. " unavailable"
        return
    end
    local keys = {}
    for key, value in pairs(attributes) do
        if type(value) ~= "table" then keys[#keys + 1] = key end
    end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    for _, key in ipairs(keys) do
        lines[#lines + 1] = prefix .. "." .. tostring(key) .. "=" .. tostring(attributes[key])
    end
end
function M.restore_template_identity(resolve, style)
    local project = read(read(resolve, "GetProjectManager"), "GetCurrentProject")
    local timeline = read(project, "GetCurrentTimeline")
    if not timeline then return "Inspector restore: no timeline" end
    local verified, failed, lines = 0, 0, {}
    for track = 1, tonumber(read(timeline, "GetTrackCount", "video")) or 0 do
        for _, item in ipairs(read(timeline, "GetItemListInTrack", "video", track) or {}) do
            for index = 1, tonumber(read(item, "GetFusionCompCount")) or 0 do
                local comp = read(item, "GetFusionCompByIndex", index)
                if style.find_autosubs_tool(comp) then
                    local ok, restored, reason = pcall(style.restore_title_identity, comp)
                    if ok and restored then verified = verified + 1 else failed = failed + 1 end
                    lines[#lines + 1] = "track=" .. track .. " " .. tostring(ok and reason or restored)
                end
            end
        end
    end
    return string.format("Inspector title identity: verified=%d failed=%d\n", verified, failed)
        .. table.concat(lines, "\n")
end
function M.inspect(resolve, style, version, exportPath)
    local lines = { "AutoSubs Inspector diagnostic", "installedTemplate=" .. tostring(version) }
    local project = read(read(resolve, "GetProjectManager"), "GetCurrentProject")
    local timeline = read(project, "GetCurrentTimeline")
    lines[#lines + 1] = "timeline=" .. tostring(read(timeline, "GetName"))
    if not timeline then return table.concat(lines, "\n") end
    local owned, bound = 0, 0
    for track = 1, tonumber(read(timeline, "GetTrackCount", "video")) or 0 do
        for _, item in ipairs(read(timeline, "GetItemListInTrack", "video", track) or {}) do
            local name = read(item, "GetName")
            for index = 1, tonumber(read(item, "GetFusionCompCount")) or 0 do
                local comp = read(item, "GetFusionCompByIndex", index)
                local tool = style.find_autosubs_tool(comp)
                if tool or style.is_autosubs_template(name) then
                    owned = owned + 1
                    lines[#lines + 1] = "TEMPLATE_ID=" .. tostring(read(comp, "GetData", "TEMPLATE_ID"))
                    if owned == 1 then
                        -- Export is read-only with respect to the project. Unlike
                        -- SaveSettings/UserControls, this API has worked in this
                        -- Resolve sandbox and preserves the actual stored layout.
                        if exportPath then
                            local exportOk, result = pcall(function()
                                return item:ExportFusionComp(exportPath, index)
                            end)
                            lines[#lines + 1] = "compositionExport=" .. tostring(exportOk and result)
                                .. " path=" .. exportPath
                            if not exportOk then lines[#lines + 1] = "exportError=" .. tostring(result) end
                        end
                        describe(lines, "controller", read(tool, "GetAttrs"))
                        for key, input in pairs(read(tool, "GetInputList") or {}) do
                            describe(lines, "input[" .. tostring(key) .. "]", read(input, "GetAttrs"))
                        end
                        local mediaOut = read(comp, "FindTool", "MediaOut1")
                        local input = read(mediaOut, "FindMainInput", 1)
                        local output = read(input, "GetConnectedOutput")
                        describe(lines, "mediaOutSource", read(read(output, "GetTool"), "GetAttrs"))
                    end
                    local isBound = style.has_edit_inspector_binding(comp)
                    if isBound then bound = bound + 1 end
                    local pagesOk, pages = pcall(function() return tool.UserControls end)
                    if pagesOk and type(pages) == "table" then
                        for _, page in ipairs({ "Text", "Style", "Controls" }) do
                            lines[#lines + 1] = "page=" .. page .. " visible=" .. tostring(pages[page] and pages[page].CT_Visible)
                        end
                    end
                    lines[#lines + 1] = string.format(
                        "clip=%s track=%d comp=%d version=%s controller=%s inputs=%d binding=%s",
                        tostring(name), track, index,
                        tostring(read(comp, "GetData", "AutoSubs.TemplateVersion")),
                        tostring(read(tool, "GetAttrs", "TOOLS_Name")),
                        count(read(tool, "GetInputList")), tostring(isBound))
                    for _, nodeName in ipairs({ "Template", "AutoSubs", "AutoSubsText" }) do
                        local node = read(comp, "FindTool", nodeName)
                        lines[#lines + 1] = string.format("  %s type=%s animation=%s matchStyle=%s",
                            nodeName, tostring(read(node, "GetAttrs", "TOOLS_RegID")),
                            tostring(read(node, "GetInput", "AnimationLevel")),
                            tostring(read(node, "GetData", "MatchStyle") ~= nil))
                    end
                end
            end
        end
    end
    lines[#lines + 1] = string.format("ownedCompositions=%d inspectorBindings=%d", owned, bound)
    return table.concat(lines, "\n")
end
return M
