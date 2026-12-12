-- One-shot, read-only inspection, independent of the resident app bridge.
local sources = {
__AUTOSUBS_EMBEDDED_MODULES__
}
local cache = {}
local function module(name)
    if cache[name] == nil then
        local chunk = assert(loadstring(assert(sources[name]), "@" .. name .. ".lua"))
        cache[name] = chunk()
    end
    return cache[name]
end
local env = module("resolve_env")
local diagnostics = module("caption_inspector_diagnostics")
local exportPath = (os.getenv("TEMP") or os.getenv("TMP")) .. "\\autosubs-inspector-current.comp"
local ok, report = pcall(diagnostics.inspect, env.get_resolve(), module("caption_style"),
    module("caption_template_version"), exportPath)
if not ok then report = "Inspector diagnostic failed: " .. tostring(report) end
print(report)
local path = (os.getenv("TEMP") or os.getenv("TMP")) .. "\\autosubs-inspector-diagnostic.txt"
local fusion = env.get_fusion()
local opened, file = pcall(fusion.OpenFile, fusion, path, rawget(_G, "FILE_MODE_WRITE") or 2)
if opened and file then
    local wrote, err = pcall(file.WriteLine, file, report)
    pcall(file.Close, file)
    if not wrote then print("Could not write diagnostic: " .. tostring(err)) end
else
    print("Could not open diagnostic file: " .. path)
end
