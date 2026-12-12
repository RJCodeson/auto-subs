-- Run from AutoSubs-App with LuaJIT. No Resolve process or project is needed.
local style = dofile("src-tauri/resources/modules/caption_style.lua")
assert(loadfile("src-tauri/resources/modules/autosubs_core.lua"))
local function ctor(name)
    return function(t) t.__ctor = name; return t end
end
for _, name in ipairs({ "MacroOperator", "TextPlus", "Input", "InstanceInput",
    "InstanceOutput", "GroupInfo", "OperatorInfo", "ControlPage", "BezierSpline",
    "StyledTextFollower", "StyledTextCLS", "KeyStretcherMod", "Text", "StyledText",
    "MediaOut" }) do _G[name] = ctor(name) end
local generated
Composition = function(t) generated = t; return t end
ordered = function() return function(t) return t end end
local f = assert(io.open("../Resolve-Integration/autosubs-macro.setting", "r"))
local macro = assert(loadstring("return " .. f:read("*a")))()
f:close()
local controller = assert(macro.Tools.AutoSubs)
assert(controller.__ctor == "MacroOperator", "preserve original AutoSubs macro identity")
local renderer = assert(controller.Tools.Template)
assert(renderer.__ctor == "TextPlus")
for name, input in pairs(controller.Inputs) do
    assert(input.SourceOp == "Template", "wrong renderer binding: " .. name)
end
assert(controller.Inputs.AnimationLevel and controller.Inputs.MatchStyleAll and controller.Inputs.MatchStyleCurrent)
assert(not controller.Inputs.WordsPerPop)
assert(controller.Inputs.AnimationLevel.INPS_ExecuteOnChange == nil, "AnimationLevel InstanceInput must not shadow UserControl callback")
for name, control in pairs(renderer.UserControls) do
    assert(control.IC_Visible == true, "UserControl missing IC_Visible=true: " .. name)
end
for _, name in ipairs({ "Font", "Style", "TextSize", "TextPosition" }) do
    assert(controller.Inputs[name].IC_Visible == true, "Native InstanceInput missing IC_Visible=true: " .. name)
    assert(controller.Inputs[name].Page == "Text", "Native InstanceInput missing Page=Text: " .. name)
end
assert(not controller.CustomData.MatchStyle:find('targetTemplate = targetComp:FindTool("AutoSubs")', 1, true), "MatchStyle must target TextPlus, not MacroOperator")
assert(controller.Outputs.MainOutput1.SourceOp == "Template")
assert(loadfile("src-tauri/resources/AutoSubs Caption Template.comp"))()
assert(generated.CustomData.TEMPLATE_ID == "Text+")
assert(generated.Tools.AutoSubs.__ctor == "MacroOperator")
assert(generated.Tools.MediaOut1.Inputs.Input.SourceOp == "AutoSubs")
assert(generated.Tools.MediaOut1.Inputs.Index.Value == "0")

-- Compile every embedded callback, including callbacks nested in user controls.
local callbacks = 0
local function compile_helpers(t)
    for key, value in pairs(t) do
        if type(value) == "table" then compile_helpers(value)
        elseif type(value) == "string" and
            (value:match("^%s*return function") or key == "BTNCS_Execute" or key == "INPS_ExecuteOnChange") then
            assert(loadstring(value, tostring(key)))
            callbacks = callbacks + 1
        end
    end
end
compile_helpers(controller)

local function tool(data, inputs)
    return {
        GetData = function(_, k) return data[k] end,
        SetData = function(_, k, v) data[k] = v end,
        GetInput = function(_, k) return inputs[k] end,
    }
end
local data = { InputKeys = { "AnimationLevel" }, ["AutoSubs.FullCaptionText"] = "One two three" }
local root = tool(data, { AnimationLevel = 1 })
local text = tool({}, { Text = "One two three" })
local sequence = {}
function sequence:SetKeyFrames(keys) self.keys = keys end
function sequence:GetKeyFrames() return self.keys end
local nodes = { Template = root, AutoSubsText = text, TextSequence = sequence, CharacterLevelStyling1 = {} }
local comp = {
    FindTool = function(_, name) return nodes[name] end,
    FindToolByID = function(_, id) if id == "TextPlus" then return text end end,
}
assert(style.find_autosubs_tool(comp) == root)
assert(style.find_text_tool(comp) == text)
assert(style.has_edit_inspector_binding(comp))
-- Exercise the actual runtime word-text helper with the new Inspector layout.
style.patch_word_pop(root)
local timing = style.word_timing({
    { word = "One", start = 0, ["end"] = 0.4 },
    { word = "two", start = 0.4, ["end"] = 0.8 },
    { word = "three", start = 0.8, ["end"] = 1.2 },
}, 30, 0, 1.2, "One two three")
assert(loadstring(data.ApplyLiteralWordText))()(comp, root, timing)
assert(sequence.keys[0].Value.Value == "One")
assert(sequence.keys[12].Value.Value == "two")
assert(sequence.keys[24].Value.Value == "three")
-- Older macro and stock Text+ layouts remain readable.
nodes.Template, nodes.AutoSubsText, nodes.AutoSubs = text, nil, root
assert(style.has_edit_inspector_binding(comp))
assert(style.find_autosubs_tool(comp) == root)
assert(style.find_text_tool(comp) == text)
nodes.AutoSubs = nil
assert(style.find_autosubs_tool(comp) == nil)
local diagnostic = dofile("src-tauri/resources/modules/caption_inspector_diagnostics.lua")
nodes.Template, nodes.AutoSubsText = root, text
function root:GetAttrs(key)
    return key == "TOOLS_Name" and "Template" or "MacroOperator"
end
function root:GetInputList() return { AnimationLevel = {}, MatchStyleAll = {} } end
function text:GetAttrs(key) return key == "TOOLS_RegID" and "TextPlus" or "AutoSubsText" end
function comp:GetData() return "test-version" end
local item = {
    GetName = function() return "AutoSubs Caption" end,
    GetFusionCompCount = function() return 1 end,
    GetFusionCompByIndex = function() return comp end,
}
local timeline = {
    GetName = function() return "Diagnostic test" end,
    GetTrackCount = function() return 1 end,
    GetItemListInTrack = function() return { item } end,
}
local project = { GetCurrentTimeline = function() return timeline end }
local manager = { GetCurrentProject = function() return project end }
local resolve = { GetProjectManager = function() return manager end }
local snapshot = sequence.keys
-- Any attempted mutation in the report is a test failure.
function root:SetData() error("diagnostic must not change tool data") end
function item:ImportFusionComp() error("diagnostic must not import a composition") end
function item:DeleteFusionCompByName() error("diagnostic must not delete a composition") end
local report = diagnostic.inspect(resolve, style, "test-version")
assert(report:find("installedTemplate=test%-version"))
assert(report:find("ownedCompositions=1 inspectorBindings=1", 1, true))
assert(sequence.keys == snapshot)
assert(diagnostic.inspect(nil, style, "test-version"):find("timeline=nil", 1, true))
print("PASS: Inspector binding, " .. callbacks .. " callbacks, legacy lookup, and One -> two -> three sequence")
print("PASS: Inspector diagnostic reports binding and leaves compositions/timing untouched")
local function input(id, page, visible)
    local attrs = { INPS_ID=id, INPS_ICS_ControlPage=page, INPB_IC_Visible=visible }
    return {
        GetAttrs = function() return attrs end,
        SetAttrs = function(_, values)
            assert(values.IC_Visible == nil, "must use runtime attribute name")
            attrs.INPB_IC_Visible = values.INPB_IC_Visible
        end,
        SetInput = function() error("visibility must not change values") end,
    }
end
local font = input("Font", "Text", false)
local mode = input("AnimationMode", "Text", false)
local legacy = input("WordsPerPop", "Text", true)
local internal = input("HideInputs", "Common", false)
function root:GetInputList() return {font, mode, legacy, internal} end
assert(diagnostic.show_pages(resolve, style):find("changed=1 failed=0", 1, true))
assert(font:GetAttrs().INPB_IC_Visible == true)
assert(mode:GetAttrs().INPB_IC_Visible == true)
assert(legacy:GetAttrs().INPB_IC_Visible == false)
assert(internal:GetAttrs().INPB_IC_Visible == false)
local getInput = root.GetInput
function root:GetInput() return 0 end
style.restore_inspector_visibility(root)
assert(mode:GetAttrs().INPB_IC_Visible == false)
root.GetInput = getInput
-- Silent rejection must be reported, never counted as success.
font:GetAttrs().INPB_IC_Visible = false
function font:SetAttrs() end
local rejected = diagnostic.show_pages(resolve, style)
assert(rejected:find("changed=0 failed=1", 1, true))
assert(rejected:find("visibility readback failed for Font", 1, true))
assert(sequence.keys == snapshot)
print("PASS: runtime visibility, conditional controls, silent rejection, and unchanged timing")
local exported = false
function item:ExportFusionComp(path, index)
    assert(path == "diagnostic.comp" and index == 1)
    exported = true
    return true
end
local detailed = diagnostic.inspect(resolve, style, "test-version", "diagnostic.comp")
assert(exported and detailed:find("compositionExport=true", 1, true))
assert(sequence.keys == snapshot)
print("PASS: sandbox failures are reported and diagnostic exports the existing comp")
local compData = { ["AutoSubs.TemplateVersion"] = "test-version" }
function comp:GetData(key) return compData[key] end
function comp:SetData(key, value)
    assert(key == "TEMPLATE_ID", "identity repair must not change caption metadata")
    compData[key] = value
end
assert(style.restore_title_identity(comp))
assert(compData.TEMPLATE_ID == "Text+")
assert(sequence.keys == snapshot)
assert(diagnostic.restore_template_identity(resolve, style):find("verified=1 failed=0", 1, true))
compData.TEMPLATE_ID = "Another Title"
assert(style.restore_title_identity(comp))
assert(compData.TEMPLATE_ID == "Another Title")
compData.TEMPLATE_ID = nil
function comp:SetData() end
assert(not style.restore_title_identity(comp))
assert(sequence.keys == snapshot)
print("PASS: missing title identity restored; existing identity and word sequence preserved")
