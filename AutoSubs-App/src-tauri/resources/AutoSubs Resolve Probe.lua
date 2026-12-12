-- Safe diagnostic probe for the Resolve 21 Free integration.
-- This does not start AutoSubs or modify the timeline.

local results = {}

local function report(name, ok, detail)
    local line = string.format("%s=%s%s", name, ok and "PASS" or "FAIL", detail and (":" .. tostring(detail)) or "")
    table.insert(results, line)
    print(string.format("[AutoSubs Probe] %-22s %s%s", name, ok and "PASS" or "FAIL", detail and (" - " .. tostring(detail)) or ""))
end

print("[AutoSubs Probe] starting")

local host = rawget(_G, "bmd")
report("bmd available", host ~= nil)
report("bmd.scriptapp", host and type(host.scriptapp) == "function")
report("bmd.fileexists", host and type(host.fileexists) == "function")
report("loadfile", type(loadfile) == "function")

local resolve
if host and type(host.scriptapp) == "function" then
    local ok, value = pcall(host.scriptapp, "Resolve")
    resolve = value
    report("Resolve object", ok and value ~= nil, ok and nil or value)
else
    report("Resolve object", false, "scriptapp unavailable")
end

local fusion
if host and type(host.scriptapp) == "function" then
    local ok, value = pcall(host.scriptapp, "Fusion")
    fusion = value
    report("Fusion object", ok and value ~= nil, ok and nil or value)
else
    report("Fusion object", false, "scriptapp unavailable")
end

if resolve then
    local ok, project_manager = pcall(resolve.GetProjectManager, resolve)
    report("Resolve API call", ok and project_manager ~= nil, ok and nil or project_manager)
end

local resources = [[__AUTOSUBS_RESOURCES_FOLDER__]]
local bootstrap = resources .. "/modules/bootstrap.lua"
if host and type(host.fileexists) == "function" then
    local ok, exists = pcall(host.fileexists, bootstrap)
    report("resource file access", ok and exists == true, ok and tostring(exists) or exists)
end
if type(loadfile) == "function" then
    local chunk, err = loadfile(bootstrap)
    report("resource loadfile", chunk ~= nil, err)
end

if fusion and type(fusion.SetPrefs) == "function" and type(fusion.SavePrefs) == "function" then
    local key = "Global.AutoSubsProbe.LastRun"
    local value = tostring(os.time())
    local ok, err = pcall(function()
        fusion:SetPrefs(key, value)
        fusion:SavePrefs()
    end)
    report("Fusion prefs write", ok, err)
    if ok then
        pcall(function()
            fusion:SetPrefs("Global.AutoSubsProbe.Result", table.concat(results, "|"))
            fusion:SetPrefs("Global.AutoSubsProbe.LastRun", tostring(os.time()))
            fusion:SavePrefs()
        end)
    end
else
    report("Fusion prefs write", false, "SetPrefs or SavePrefs unavailable")
end

print("[AutoSubs Probe] finished")
