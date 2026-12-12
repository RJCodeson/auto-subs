--[[
    Caption styling: everything that differs between the two kinds of caption.

    AutoSubs ships a Fusion macro that animates each word, and also supports any
    Text+ or Fusion title already in the user's media pool. Placing subtitles,
    restyling clips already on the timeline and rendering a preview thumbnail
    all have to handle both, and all three used to carry their own copy of the
    branch. They had already drifted: a missing SetInputValues helper was a hard
    error in one, a per-clip failure in another and a bare print in the third.

    This module owns that branch, so those three become one call each and share
    one error policy.
]]

local caption_style = {}

--- Name of the macro's root tool inside a caption comp.
local AUTOSUBS_TOOL = "AutoSubs"

-- Original captions use AutoSubs (macro) and Template (TextPlus). Also read
-- the renamed experimental layout so existing clips retain their animation.
function caption_style.find_text_tool(comp)
    if not comp then return nil end
    return comp:FindTool("AutoSubsText") or comp:FindToolByID("TextPlus")
end

-- Resolve can suffix or discard a macro's display name when a caption
-- template is duplicated. Find the bundled macro by its stable helper data as
-- a fallback, so the runtime patch and the placement path operate on the same
-- tool that the Inspector is showing.
local function find_autosubs_tool(comp)
    if not comp then return nil end
    local controller = comp:FindTool("Template")
    if controller and type(controller.GetData) == "function" then
        local ok, keys = pcall(controller.GetData, controller, "InputKeys")
        if ok and type(keys) == "table" then return controller end
    end
    local direct = comp:FindTool(AUTOSUBS_TOOL)
    if direct then return direct end
    if type(comp.GetToolList) ~= "function" then return nil end
    local ok, tools = pcall(comp.GetToolList, comp)
    if not ok or type(tools) ~= "table" then return nil end
    for _, candidate in pairs(tools) do
        local dataOk, keys = pcall(candidate.GetData, candidate, "InputKeys")
        if dataOk and type(keys) == "table" then
            local hasAnimationLevel = false
            for _, key in ipairs(keys) do
                if key == "AnimationLevel" then
                    hasAnimationLevel = true
                    break
                end
            end
            local readerOk, reader = pcall(candidate.GetData, candidate, "GetInputValues")
            if hasAnimationLevel and readerOk and type(reader) == "string" then
                return candidate
            end
        end
    end
    return nil
end

caption_style.find_autosubs_tool = find_autosubs_tool

-- The original caption-bin compositions identify themselves as Text+ titles.
-- ImportFusionComp does not inherit that metadata from the media-pool item.
-- Restore only a missing ID on our own captions; preserve other title IDs.
function caption_style.restore_title_identity(comp)
    if not find_autosubs_tool(comp) then return false, "not an AutoSubs caption" end
    local id = comp:GetData("TEMPLATE_ID")
    if id ~= nil and id ~= "" then return true, "preserved " .. tostring(id) end
    comp:SetData("TEMPLATE_ID", "Text+")
    if comp:GetData("TEMPLATE_ID") ~= "Text+" then
        return false, "TEMPLATE_ID write did not persist"
    end
    return true, "restored Text+"
end

-- SetAttrs uses runtime attribute names, not the .setting-file IC_Visible
-- spelling. Work on the published inputs only; never touch their values.
function caption_style.restore_inspector_visibility(tool)
    local verified, failed = 0, 0
    local firstError
    local wordMode = tool:GetInput("AnimationLevel") == 1
    for _, input in pairs(tool:GetInputList() or {}) do
        local attrs = input:GetAttrs()
        local id, page = attrs.INPS_ID, attrs.INPS_ICS_ControlPage
        if page == "Text" or page == "Style" or id == "WordsPerPop" then
            local visible = id ~= "WordsPerPop"
            if id == "AnimationMode" or id == "AnimationLength" then visible = wordMode end
            local ok, err = pcall(function()
                if attrs.INPB_IC_Visible ~= visible then
                    input:SetAttrs({ INPB_IC_Visible = visible })
                end
                assert(input:GetAttrs().INPB_IC_Visible == visible,
                    "visibility readback failed for " .. tostring(id))
            end)
            if ok then verified = verified + 1
            else failed = failed + 1; firstError = firstError or tostring(err) end
        end
    end
    return verified, failed, firstError
end

function caption_style.has_edit_inspector_binding(comp)
    if not comp then return false end
    local controller = find_autosubs_tool(comp)
    if not controller then return false end
    -- Structural check only: this does not prove Edit-page UI visibility.
    local ok, keys = pcall(controller.GetData, controller, "InputKeys")
    return ok and type(keys) == "table" and caption_style.find_text_tool(comp) ~= nil
end

-- A macro can carry the AutoSubs helper data while still being an older or
-- partially imported composition whose published controls never reached the
-- Edit Inspector. Treat the controls that identify the current controller as
-- part of the compatibility contract, not just the version stamp.
function caption_style.has_inspector_controls(tool)
    if not tool then return false end
    for _, name in ipairs({ "AnimationLevel", "MatchStyleAll", "MatchStyleCurrent" }) do
        local ok, input = pcall(function() return tool[name] end)
        if not ok or input == nil then
            local valueOk, value = pcall(tool.GetInput, tool, name)
            if not valueOk or value == nil then return false end
        end
    end
    return true
end

--- What the bundled caption template is called in the media pool and in the UI.
--- The clip itself is versioned ("AutoSubs Caption 2026-01-01") so an upgrade
--- can sit alongside the old one, but everything outside this module deals in
--- the plain display name.
caption_style.DISPLAY_NAME = "AutoSubs Caption"
caption_style.BIN_NAME = "AutoSubs"

--- The versioned clip name for the template this build ships.
function caption_style.versioned_name(templateVersion)
    return caption_style.DISPLAY_NAME .. " " .. templateVersion
end

--- Whether a media pool clip name refers to the bundled caption template, in
--- any of its versions.
function caption_style.is_autosubs_template(templateName)
    if type(templateName) ~= "string" then return false end
    local display = caption_style.DISPLAY_NAME
    return templateName == display
        or templateName:sub(1, #display + 1) == display .. " "
end

--- TextPlus style slots, indexed as the tool names its inputs (Red1, Enabled2...).
local STYLE_INDEX = {
    Fill = 1,
    Outline = 2,
    Shadow = 3,
    Background = 4,
}

--- Channel names, matching both hex_to_rgb's keys and the TextPlus inputs.
local RGB_CHANNELS = { "Red", "Green", "Blue" }

-- Text+ keeps the real appearance on the internal TextPlus/Follower tools.
-- The macro's published controls are only a small, convenient subset, so a
-- preset-level copy cannot reproduce a user-edited Text+ clip by itself. These
-- filters let Match Style copy every static visual input while leaving the
-- caption text and the timing/animation graph owned by the target clip.
local TEMPLATE_STYLE_SKIP = {
    AnimationLevel = true, AnimationMode = true, AnimationLength = true,
    PopInEnabled = true, FadeEnabled = true, SlideUpEnabled = true,
    WordsPerPop = true, MatchStyleAll = true, MatchStyleCurrent = true,
    Text = true,
    StyledText = true,
    Select = true,
    SelectElement = true,
    GlobalIn = true,
    GlobalOut = true,
    Comments = true,
}

local FOLLOWER_STYLE_SKIP = {
    Text = true,
    StyledText = true,
    Order = true,
    Delay = true,
    DelayType = true,
    DelayByCharacterPosition = true,
    SelectElement = true,
    TransformRotation = true,
    CharacterLevelStyling = true,
    LastCharacter = true,
    ThisValue = true,
    Keyframes = true,
    SourceStart = true,
    SourceEnd = true,
    StretchStart = true,
    StretchEnd = true,
    Comments = true,
}

local function textplus_tool(comp, name)
    if not comp then return nil end
    if name == "Template" then return caption_style.find_text_tool(comp) end
    return comp:FindTool(name)
end

local function input_names(tool)
    if not tool or type(tool.GetInputList) ~= "function" then return {} end
    local ok, list = pcall(tool.GetInputList, tool)
    if not ok or type(list) ~= "table" then return {} end

    local names, seen = {}, {}
    for key, value in pairs(list) do
        local name = type(key) == "string" and key or nil
        if not name and (type(value) == "table" or type(value) == "userdata") then
            local attrsOk, attrs = pcall(value.GetAttrs, value)
            if attrsOk and type(attrs) == "table" then
                name = attrs.INPS_ID or attrs.INPS_Name
            end
        end
        if type(name) == "string" and name ~= "" and not seen[name] then
            seen[name] = true
            table.insert(names, name)
        end
    end
    table.sort(names)
    return names
end

local function should_copy_textplus_input(role, name)
    if type(name) ~= "string" then return false end
    if role == "template" then
        return not TEMPLATE_STYLE_SKIP[name]
    end

    if FOLLOWER_STYLE_SKIP[name] then return false end

    -- These are the follower's live animation channels. Copying their current
    -- evaluated values would destroy Pop/Fade/Slide connections on the target.
    if name:match("^Opacity[1-4]$")
        or name:match("^Offset[1-3]$")
        or name:match("^LineSize[XY]$")
        or name:match("^WordSize[XY]$")
    then
        return false
    end
    return true
end

local function read_static_textplus_inputs(tool, role)
    local values = {}
    for _, name in ipairs(input_names(tool)) do
        if should_copy_textplus_input(role, name) then
            local ok, value = pcall(tool.GetInput, tool, name)
            if ok and value ~= nil then values[name] = value end
        end
    end
    return values
end

-- Style matching changes appearance while retaining the target's animation mode.
function caption_style.appearance_settings(settings)
    local out = {}
    for key, value in pairs(settings or {}) do
        if not TEMPLATE_STYLE_SKIP[key] then out[key] = value end
    end
    return out
end

-- Resolve returns nested tables for colours, vectors, and other Text+ values.
-- Compare those values before calling SetInput so a style pass does not
-- rewrite every property on every caption when only a font or colour changed.
local function same_style_value(left, right)
    if left == right then return true end
    local leftType, rightType = type(left), type(right)
    if leftType ~= rightType then return false end
    if leftType == "number" then
        return math.abs(left - right) < 0.000001
    end
    if leftType ~= "table" then return false end

    for key, value in pairs(left) do
        if not same_style_value(value, right[key]) then return false end
    end
    for key, value in pairs(right) do
        if not same_style_value(value, left[key]) then return false end
    end
    return true
end

-- Native Edit-page Paste Attributes. One call handles the entire scoped target
-- list. Keep Fusion effects disabled: those carry each caption's unique text
-- and word animation. Default keyframe timing is Resolve's MAINTAIN behavior.
function caption_style.copy_clip_attributes(sourceItem, targetItems)
    local sourceId = sourceItem:GetUniqueId()
    local targets, copiedIds = {}, {}
    for _, item in ipairs(targetItems or {}) do
        local id = item:GetUniqueId()
        if id and id ~= sourceId and not copiedIds[id] then
            targets[#targets + 1] = item
            copiedIds[id] = true
        end
    end
    if #targets == 0 then return copiedIds, nil end
    if type(sourceItem.CopyAttributes) ~= "function" then
        return nil, "This Resolve session does not expose Paste Attributes to scripts"
    end
    local options = {
        position = true, rotationAngle = true, anchorPoint = true,
        pitch = true, yaw = true, allZoomAttributes = true,
        allCropAttributes = true, allFlipAttributes = true,
        opacity = true, compositionMode = true,
        allVideoAttributes = false, allClipAttributes = false,
        fusionEffects = false, videoPlugins = false, colorCorrection = false,
        allAudioAttributes = false, retimeProcess = false,
        motionEstimation = false, retimeEffect = false, rippleSequence = false,
    }
    local ok, result = pcall(sourceItem.CopyAttributes, sourceItem, targets, options)
    if not ok or result ~= true then
        return nil, "Resolve Paste Attributes failed; some targets may have been updated. "
            .. tostring(result)
    end
    return copiedIds, nil
end

local function write_static_textplus_inputs(tool, values, role)
    if not tool or type(values) ~= "table" then return 0 end
    local written = 0
    local skipped = 0
    local available = {}
    for _, name in ipairs(input_names(tool)) do available[name] = true end
    for name, value in pairs(values) do
        if not available[name] then
            skipped = skipped + 1
        else
            local ok, current = pcall(tool.GetInput, tool, name)
            if ok and same_style_value(current, value) then
                -- Already matching: avoid waking Fusion's callbacks and
                -- forcing a redraw for this input.
            else
                local setOk, result = pcall(tool.SetInput, tool, name, value)
                -- Text+ exposes a mixture of writable, connected, and
                -- version-specific inputs. One rejected input must not abort
                -- the entire style copy or prevent later clips from updating.
                if setOk and result ~= false then
                    written = written + 1
                else
                    skipped = skipped + 1
                end
            end
        end
    end
    if skipped > 0 then
        print(string.format("[AutoSubs] Skipped %d unsupported or connected Text+ style inputs", skipped))
    end
    return written
end

--- Capture the complete static visual state of the internal Text+ tools.
--- Text and animation inputs are intentionally excluded so each caption keeps
--- its own words and its own timing graph.
function caption_style.read_textplus_style(comp)
    local template = textplus_tool(comp, "Template")
    local follower = comp and comp:FindTool("Follower1")
    if not template then return nil end
    return {
        template = read_static_textplus_inputs(template, "template"),
        follower = read_static_textplus_inputs(follower, "follower"),
    }
end

--- Apply a captured Text+ appearance to another caption comp.
function caption_style.write_textplus_style(comp, style)
    if not comp or type(style) ~= "table" then return 0 end
    local template = textplus_tool(comp, "Template")
    local follower = comp:FindTool("Follower1")
    return write_static_textplus_inputs(template, style.template, "template")
        + write_static_textplus_inputs(follower, style.follower, "follower")
end

--- Copy a full Text+ appearance from one caption comp to another.
function caption_style.copy_textplus_style(sourceComp, targetComp)
    local style = caption_style.read_textplus_style(sourceComp)
    if not style then return 0 end
    return caption_style.write_textplus_style(targetComp, style)
end

-- Resolve keeps the Fusion macro graph in the media pool, so an older imported
-- AutoSubs bin can outlive the app build. Patch the existing macro's animation
-- recipe at runtime as well as keeping the canonical recipe in
-- Resolve-Integration/autosubs-macro.setting. This makes the stronger word pop
-- available immediately without requiring users to manually re-import a bin.
local WORD_POP_ANIMATION = [[
return function(ctx)
    local popPeak = 1.16
    local popStart = 0.72
    local popSettle = math.max(ctx.animInEnd * 0.72, ctx.animInEnd - 1)
    local sizeKeyframes

    if ctx.mode == 0 then
        sizeKeyframes = {
            [0] = { popStart },
            [math.max(1, math.floor(ctx.animInEnd * 0.55))] = { popPeak },
            [popSettle] = { 1, LH = { -ctx.animInEnd, 0 } },
            [100] = { 1 },
        }
    elseif ctx.mode == 1 then
        sizeKeyframes = {
            [0] = { 1 },
            [ctx.animOutStart] = { 1 },
            [math.min(99, ctx.animOutStart + math.max(1, math.floor(ctx.animInEnd * 0.55)))] = { popPeak },
            [100] = { popStart },
        }
    else
        sizeKeyframes = {
            [0] = { popStart },
            [math.max(1, math.floor(ctx.animInEnd * 0.55))] = { popPeak },
            [popSettle] = { 1, LH = { -ctx.animInEnd, 0 } },
            [ctx.animOutStart] = { 1 },
            [math.min(99, ctx.animOutStart + math.max(1, math.floor(ctx.animInEnd * 0.55)))] = { popPeak },
            [100] = { 0 },
        }
    end

    local function applyStretchedKeyframes(propName)
        ctx.follower:AddModifier(propName, "KeyStretcherMod")
        local stretcher = ctx.follower[propName]:GetConnectedOutput():GetTool()
        if stretcher then
            stretcher:AddModifier("Keyframes", "BezierSpline")
            local spline = stretcher.Keyframes:GetConnectedOutput():GetTool()
            if spline then spline:SetKeyFrames(sizeKeyframes, true) end
            stretcher:SetInput("StretchStart", ctx.animInEnd)
            stretcher:SetInput("StretchEnd", ctx.animOutStart)
        end
    end

    local propX = ctx.level == 0 and "Line" or "Word"
    applyStretchedKeyframes(propX .. "SizeX")
    applyStretchedKeyframes(propX .. "SizeY")
end
]]

local WORD_POP_TIMING = [[
return function(comp, tool, wordTiming)
    if not wordTiming or #wordTiming == 0 then return wordTiming end

    local fps = tonumber(comp:GetPrefs("Comp.FrameFormat.Rate")) or 30
    local animationLength = tonumber(tool:GetInput("AnimationLength")) or 0
    local animationMode = tonumber(tool:GetInput("AnimationMode")) or 2
    local leadInFrames = animationMode == 1 and 0 or math.floor(animationLength * fps * 0.5 + 0.5)

    local previousReveal = -1
    for index, word in ipairs(wordTiming) do
        -- Word by Word is intentionally literal: every transcript word gets
        -- its own reveal frame. There is no grouping control in this mode.
        local reveal = math.max(0, (word.startFrame or 0) - leadInFrames)
        if index > 1 then reveal = math.max(reveal, previousReveal + 1) end
        word.revealFrame = reveal
        if reveal > previousReveal then previousReveal = reveal end
    end

    return wordTiming
end
]]

local APPLY_WORD_TIMING = [[
return function(comp, tool, wordTiming)
    if not wordTiming or #wordTiming == 0 then return end
    local compute = tool:GetData("ComputeRevealFrames")
    if type(compute) == "string" then
        local chunk = loadstring(compute)
        if chunk then wordTiming = chunk()(comp, tool, wordTiming) end
    end
    local spline
    local getSpline = tool:GetData("GetDelaySpline")
    if type(getSpline) == "string" then
        local chunk = loadstring(getSpline)
        if chunk then
            local ok, value = pcall(chunk(), comp, tool)
            if ok then spline = value end
        end
    end
    if not spline then
        spline = comp:FindTool(tool:GetData("DelaySpline") or "Follower1DelaybyCharacterPosition")
    end
    if spline and tool:GetInput("AnimationLevel") == 1 then
        local keyframes = {}
        for _, word in ipairs(wordTiming) do
            keyframes[word.startIndex] = {
                math.max(0, word.revealFrame or word.startFrame or 0),
                Flags = { StepIn = true },
            }
        end
        pcall(spline.SetKeyFrames, spline, keyframes, true)
    end
    tool:SetData("WordTiming", wordTiming)
    local literal = tool:GetData("ApplyLiteralWordText")
    if type(literal) == "string" then
        local chunk = loadstring(literal)
        if chunk then pcall(chunk(), comp, tool, wordTiming) end
    end
    local update = tool:GetData("UpdateHighlight")
    if type(update) == "string" then
        local chunk = loadstring(update)
        if chunk then pcall(chunk(), comp, tool) end
    end
end
]]

-- Word mode is driven by a real StyledText animation sequence on the
-- CharacterLevelStyling input. That keeps exactly one literal word in the
-- rendered string instead of leaving every word on screen and hiding the rest
-- with opacity.
local LITERAL_WORD_TEXT = [[
return function(comp, tool, wordTiming)
    local template = comp:FindTool("AutoSubsText") or comp:FindToolByID("TextPlus")
    local cls = comp:FindTool("CharacterLevelStyling1")
    if not template or not cls then return end

    local fullText = tool:GetData("AutoSubs.FullCaptionText")
        or (template and template:GetInput("Text"))
        or tool:GetInput("Text")
        or ""
    local textSequence = comp:FindTool("TextSequence")
    local textInput = cls.Text
    if textInput then
        pcall(textInput.SetAttrs, textInput, {
            INPB_External = true,
            INPB_DoNotifyChanged = true,
        })
    end

    local function styled(value)
        local ok, result = pcall(function()
            return StyledText { Value = value or "" }
        end)
        return ok and result or (value or "")
    end

    local function ensure_sequence()
        if textSequence then return textSequence end
        pcall(cls.AddModifier, cls, "Text", "BezierSpline")
        local current = cls.Text
        local output = current and current:GetConnectedOutput()
        textSequence = output and output:GetTool()
        return textSequence
    end

    local function set_static(value)
        local sequence = ensure_sequence()
        if sequence then
            local ok = pcall(sequence.SetKeyFrames, sequence, {
                [0] = { 0, Flags = { StepIn = true, LockedY = true }, Value = styled(value) },
            }, true)
            if ok then return true end
        end
        pcall(cls.SetInput, cls, "Text", styled(value), 0)
        return false
    end

    if tool:GetInput("AnimationLevel") ~= 1 or not wordTiming or #wordTiming == 0 then
        set_static(fullText)
        return
    end

    local chars = {}
    for char in fullText:gmatch("[^\128-\191][\128-\191]*") do
        table.insert(chars, char)
    end

    local function range_text(first, last)
        local out = {}
        for index = math.max(1, (first or 0) + 1), math.min(#chars, (last or 0) + 1) do
            table.insert(out, chars[index])
        end
        return table.concat(out)
    end

    local validation = {}
    local sequence = ensure_sequence()
    local keyframes = {}
    local function add_key(frame, value)
        keyframes[frame] = {
            0,
            Flags = { StepIn = true, LockedY = true },
            Value = styled(value),
        }
    end

    add_key(0, "")
    local previousFrame = -1
    local sequenceText = {}
    for index, word in ipairs(wordTiming) do
        local revealFrame = word.revealFrame or word.startFrame or 0
        revealFrame = math.max(0, revealFrame, previousFrame + 1)
        local wordText = range_text(word.startIndex, word.endIndex)
        wordText = wordText:gsub("^%s+", "")
        add_key(revealFrame, wordText)
        table.insert(validation, string.format(
            "%d@%d expected=%q ok=%s",
            index, revealFrame, wordText, tostring(sequence ~= nil)
        ))
        table.insert(sequenceText, string.format("%d@%d:%s", index, revealFrame, wordText))
        previousFrame = revealFrame
    end

    local keyCount = 0
    if sequence then
        local ok, err = pcall(sequence.SetKeyFrames, sequence, keyframes, true)
        if not ok then
            print("[AutoSubs] TextSequence word update failed: " .. tostring(err))
            sequence = nil
        else
            local readOk, frames = pcall(sequence.GetKeyFrames, sequence)
            if readOk and type(frames) == "table" then
                for _ in pairs(frames) do keyCount = keyCount + 1 end
            end
        end
    else
        -- Compatibility fallback for legacy clips where Resolve cannot add the
        -- modifier. Newly imported templates always use TextSequence.
        for frame, key in pairs(keyframes) do
            pcall(cls.SetInput, cls, "Text", key.Value, frame)
        end
    end
    local state = string.format(
        "mode=one-word words=%s keys=%s expectedKeys=%s sequence=%s",
        #wordTiming,
        keyCount,
        #wordTiming,
        table.concat(sequenceText, " | ")
    )
    tool:SetData("AutoSubs.LastLiteralWordState", state)
    tool:SetData("AutoSubs.LastLiteralValidation", table.concat(validation, " | "))
    print("[AutoSubs] Literal text sequence: " .. state)
    for _, result in ipairs(validation) do print("[AutoSubs] Literal text validation: " .. result) end
end
]]

local TOGGLE_HIGHLIGHT = [[
return function(comp, tool)
    local isEnabled = tool:GetInput("HighlightEnabled") == 1
    local helper = isEnabled
        and tool:GetData("ApplyHighlight")
        or tool:GetData("RemoveHighlight")
    if type(helper) == "string" then
        local chunk, err = loadstring(helper)
        if chunk then
            chunk()(comp, tool)
        else
            print("[AutoSubs] Highlight helper could not load: " .. tostring(err))
        end
    else
        print("[AutoSubs] Highlight helper is not Lua source: " .. type(helper))
    end
end
]]

-- Older caption-bin clips have an Update Animation button that only rebuilds
-- the scale/opacity animation. Keep that original behavior, then reapply the
-- stored word timing so AnimationLevel changes affect the reveal spline
-- immediately.
local ANIMATION_UPDATE_WRAPPER = [[
return function(comp, tool)
    local original = tool:GetData("AutoSubs.OriginalSetAnimations")
    if type(original) == "string" and original ~= "" then
        local chunk, err = loadstring(original)
        if chunk then
            local ok, runErr = pcall(chunk(), comp, tool)
            if not ok then print("[AutoSubs] Animation update failed: " .. tostring(runErr)) end
        else
            print("[AutoSubs] Animation update could not load: " .. tostring(err))
        end
    end

    local timing = tool:GetData("WordTiming")
    local timingFunc = tool:GetData("ApplyWordTiming")
    if timing and type(timingFunc) == "string" then
        local chunk, err = loadstring(timingFunc)
        if chunk then
            local ok, runErr = pcall(chunk(), comp, tool, timing)
            if not ok then print("[AutoSubs] Word timing update failed: " .. tostring(runErr)) end
        else
            print("[AutoSubs] Word timing update could not load: " .. tostring(err))
        end
    end

    local literal = tool:GetData("ApplyLiteralWordText")
    if timing and type(literal) == "string" then
        local chunk, err = loadstring(literal)
        if chunk then
            local ok, runErr = pcall(chunk(), comp, tool, timing)
            if not ok then print("[AutoSubs] Literal word text update failed: " .. tostring(runErr)) end
        else
            print("[AutoSubs] Literal word text helper could not load: " .. tostring(err))
        end
    end
end
]]

local ANIMATION_REGISTRY = [[
return {
    { controlKey = "PopInEnabled", usesFade = false, applyKey = "ApplyPopIn", resetKey = "ResetPopIn" },
    { controlKey = "SlideUpEnabled", usesFade = false, applyKey = "ApplySlideUp", resetKey = "ResetSlideUp" },
}
]]

-- Resolve 21 can deserialize some CustomData string helpers as booleans when
-- they came from an older imported caption bin. Restore the small helpers that
-- the highlight and Inspector callbacks call directly.
local UPDATE_ALL_STYLE_COLORS = [[
return function(comp, tool)
    local template = comp:FindTool("AutoSubsText") or comp:FindToolByID("TextPlus")
    local follower = comp:FindTool("Follower1")
    if not template or not follower then return end
    for _, style in ipairs({ "Fill", "Outline", "Shadow", "Bubble" }) do
        local id = ({ Fill = "1", Outline = "2", Shadow = "3", Bubble = "4" })[style]
        local enabled = tool:GetInput(style .. "Enabled")
        template:SetInput("Enabled" .. id, enabled)
        follower:SetInput("Enabled" .. id, enabled)
        for _, channel in ipairs({ "Red", "Green", "Blue" }) do
            local value = tool:GetInput(style .. "Color" .. channel)
            template:SetInput(channel .. id, value)
            follower:SetInput(channel .. id, value)
        end
        if style == "Outline" then
            local thickness = tool:GetInput("OutlineThickness")
            template:SetInput("Thickness2", thickness)
            follower:SetInput("Thickness2", thickness)
        end
    end
end
]]

local UPDATE_STYLE_COLOR = [[
return function(comp, tool, style)
    local id = ({ Fill = "1", Outline = "2", Shadow = "3", Bubble = "4" })[style]
    local template = comp:FindTool("AutoSubsText") or comp:FindToolByID("TextPlus")
    local follower = comp:FindTool("Follower1")
    if not id or not template or not follower then return end
    local enabled = tool:GetInput(style .. "Enabled")
    template:SetInput("Enabled" .. id, enabled)
    follower:SetInput("Enabled" .. id, enabled)
    for _, channel in ipairs({ "Red", "Green", "Blue" }) do
        local value = tool:GetInput(style .. "Color" .. channel)
        template:SetInput(channel .. id, value)
        follower:SetInput(channel .. id, value)
    end
    if style == "Outline" then
        local thickness = tool:GetInput("OutlineThickness")
        template:SetInput("Thickness2", thickness)
        follower:SetInput("Thickness2", thickness)
    end
end
]]

local UPDATE_WRAP = [[
return function(comp, tool)
    local template = comp:FindTool("AutoSubsText") or comp:FindToolByID("TextPlus")
    if not template then return end
    local enabled = tool:GetInput("WrapEnabled") == 1
    local width = tonumber(tool:GetInput("WrapBoxWidth")) or 0.8
    if enabled then
        template:SetInput("LayoutType", 1)
        template:SetInput("Wrap", 1)
        template:SetInput("LayoutWidth", width)
    else
        template:SetInput("LayoutType", 0)
        template:SetInput("Wrap", 0)
    end
end
]]

local UPDATE_VISIBILITY = [[
return function(tool)
    local visible = tool:GetInput("AnimationLevel") == 1
    for _, key in ipairs({ "AnimationMode", "AnimationLength" }) do
        local input = tool[key]
        if input then pcall(input.SetAttrs, input, { INPB_IC_Visible = visible }) end
    end
    -- Existing caption bins may still contain the retired grouping control.
    -- Hide it rather than leaving a misleading slider in the Inspector.
    local legacy = tool.WordsPerPop
    if legacy then pcall(legacy.SetAttrs, legacy, { INPB_IC_Visible = false }) end
end
]]

local UPDATE_HIGHLIGHT = [[
return function(comp, tool)
    local helper = tool:GetInput("HighlightEnabled") == 1
        and tool:GetData("ApplyHighlight") or tool:GetData("RemoveHighlight")
    if type(helper) == "string" then
        local chunk = loadstring(helper)
        if chunk then pcall(chunk(), comp, tool) end
    end
end
]]

--- UTF-8 aware character count, for word offsets into the caption text.
local function utf8len(s)
    local _, count = string.gsub(s, "[^\128-\191]", "")
    return count
end

--- Convert a hex colour to Resolve's 0-1 range. Returns nil if unparseable.
function caption_style.hex_to_rgb(hex)
    local r, g, b = hex:match("^#?(%x%x)(%x%x)(%x%x)$")
    if not r then return nil end
    return {
        Red = tonumber(r, 16) / 255,
        Green = tonumber(g, 16) / 255,
        Blue = tonumber(b, 16) / 255,
    }
end

--- Which kind of caption a comp holds: "autosubs" for the bundled macro,
--- "textplus" for anything else.
---
--- The macro's read and write helpers are Lua source carried in the comp's own
--- tool data, so this cannot rest on the tool name alone: a third-party title
--- out of the user's media pool could call its root tool "AutoSubs" and have
--- that data compiled and run. Callers name the media pool template the clip
--- came from, and only the bundled caption reaches the helper path.
function caption_style.kind_of(comp, templateName)
    if not caption_style.is_autosubs_template(templateName) then
        return "textplus"
    end
    if find_autosubs_tool(comp) then
        return "autosubs"
    end
    return "textplus"
end

local function trim_word(value)
    local text = tostring(value or "")
    text = text:gsub("^%s+", "")
    text = text:gsub("%s+$", "")
    return text
end

--- Find a word in the final caption text so character ranges include spaces,
--- newlines and punctuation exactly as Text+ sees them.
local function find_word_span(text, token, cursor)
    if type(text) ~= "string" or token == "" then return nil end

    local startAt = (cursor or 0) + 1
    local first, last = text:find(token, startAt, true)
    if not first then
        -- Case/punctuation formatting can change the stored transcript word.
        -- A case-insensitive fallback still keeps the character range aligned.
        local lowerText = text:lower()
        local lowerToken = token:lower()
        first, last = lowerText:find(lowerToken, startAt, true)
    end

    if not first then return nil end
    return first - 1, last - 1
end

--- Per-word highlight timing, as frame offsets into the caption's own comp.
--- `text` is the final displayed caption, not the raw transcript. This matters
--- because formatting may change case/punctuation and because the spaces between
--- words count in StyledText character indices.
function caption_style.word_timing(words, frameRate, segmentStart, segmentEnd, text)
    local result = {}
    local cursor = 0
    frameRate = tonumber(frameRate) or 24
    local startTime = tonumber(segmentStart) or 0
    local endTime = tonumber(segmentEnd) or startTime
    local duration = math.max(0, endTime - startTime)
    local sourceWords = words or {}

    -- Some engines/transcripts only provide segment timings. Keep the animated
    -- path useful in that case by creating evenly paced fallback words.
    if #sourceWords == 0 and type(text) == "string" then
        local fallbackWords = {}
        for token in text:gmatch("%S+") do
            table.insert(fallbackWords, token)
        end
        local fallbackCount = math.max(1, #fallbackWords)
        sourceWords = {}
        for index, token in ipairs(fallbackWords) do
            table.insert(sourceWords, {
                word = token,
                start = startTime + ((index - 1) / fallbackCount) * duration,
                ["end"] = startTime + (index / fallbackCount) * duration,
            })
        end
    end

    for index, word in ipairs(sourceWords) do
        local token = trim_word(word.word)
        local startIndex, endIndex = find_word_span(text, token, cursor)
        if startIndex == nil then
            -- Last-resort sequential mapping for a transcript/text mismatch.
            -- Preserve one separator between normal words, matching the app's
            -- formatted caption text.
            local separator = index > 1 and " " or ""
            startIndex = cursor + utf8len(separator)
            endIndex = startIndex + utf8len(token) - 1
        end

        local wordStart = tonumber(word.start) or startTime
        local wordEnd = tonumber(word["end"]) or wordStart
        table.insert(result, {
            startIndex = startIndex,
            endIndex   = endIndex,
            startFrame = math.floor((wordStart - startTime) * frameRate),
            endFrame   = math.floor((wordEnd - startTime) * frameRate),
            emphasized = word.emphasized == true,
        })
        cursor = endIndex + 1
    end

    return result
end

--- Read the macro's current input values through its own GetInputValues helper.
function caption_style.read(tool)
    local getter = tool and tool:GetData("GetInputValues")
    if not getter or getter == "" then
        error("Caption macro is missing its GetInputValues helper")
    end
    caption_style.patch_word_pop(tool)
    local settings = loadstring(getter)()(tool)
    -- Do not carry the retired grouping setting into new presets or style
    -- matching operations, even when the source clip is an older macro bin.
    settings.WordsPerPop = nil
    return settings
end

--- Write input values through the macro's own SetInputValues helper.
function caption_style.write(comp, tool, settings)
    if not settings or next(settings) == nil then return end
    caption_style.patch_word_pop(tool)
    local setter = tool and tool:GetData("SetInputValues")
    if not setter or setter == "" then
        error("Caption macro is missing its SetInputValues helper")
    end
    loadstring(setter)()(comp, tool, settings)
    caption_style.apply_literal_word_text(comp, tool)
end

--- Write only macro appearance settings that differ from the target.
--- Unlike caption_style.write, this is intentionally style-only: it does not
--- rebuild the target's literal word sequence because batch styling must never
--- touch caption text or timing.
function caption_style.write_changed(comp, tool, settings)
    if not settings or next(settings) == nil then return 0 end

    local current = caption_style.read(tool)
    local changed = {}
    local count = 0
    for key, value in pairs(settings) do
        if not same_style_value(current[key], value) then
            changed[key] = value
            count = count + 1
        end
    end
    if count == 0 then return 0 end

    local setter = tool and tool:GetData("SetInputValues")
    if not setter or setter == "" then
        error("Caption macro is missing its SetInputValues helper")
    end
    loadstring(setter)()(comp, tool, changed)
    return count
end

--- Make the stronger word-pop recipe available on older imported macro bins.
function caption_style.patch_word_pop(tool)
    if not tool then return false end
    local patched = false
    local animations = tool:GetData("Animations")
    if type(animations) == "table" and animations.ApplyPopIn then
        animations.ApplyPopIn = WORD_POP_ANIMATION
        animations.ResetFade = [[
return function(ctx)
    for i = 1, 4 do
        local prop = "Opacity" .. i
        pcall(ctx.follower.DisconnectInput, ctx.follower, prop)
        ctx.follower[prop] = nil
        ctx.follower:SetInput(prop, 1)
    end
end
]]
        animations.ResetPopIn = [[
return function(ctx)
    for _, prop in ipairs({ "LineSizeX", "LineSizeY", "WordSizeX", "WordSizeY" }) do
        pcall(ctx.follower.DisconnectInput, ctx.follower, prop)
        ctx.follower[prop] = nil
        ctx.follower:SetInput(prop, 1)
    end
end
]]
        animations.ResetSlideUp = [[
return function(ctx)
    for i = 1, 3 do
        local prop = "Offset" .. i
        pcall(ctx.follower.DisconnectInput, ctx.follower, prop)
        ctx.follower[prop] = nil
        ctx.follower:SetInput(prop, 0)
    end
end
]]
        tool:SetData("Animations", animations)
        patched = true
    end

    -- Older imported bins do not have the new inspector field. Keep the
    -- setting in tool data until the template is refreshed in Resolve; this
    -- avoids asking SetInputValues to write an input that does not exist yet.
    tool:SetData("ComputeRevealFrames", WORD_POP_TIMING)
    if tool:GetData("ApplyWordTiming") ~= APPLY_WORD_TIMING then
        tool:SetData("ApplyWordTiming", APPLY_WORD_TIMING)
        patched = true
    end
    tool:SetData("ApplyLiteralWordText", LITERAL_WORD_TEXT)
    tool:SetData("ToggleHighlight", TOGGLE_HIGHLIGHT)
    if tool:GetData("UpdateHighlight") ~= UPDATE_HIGHLIGHT then
        tool:SetData("UpdateHighlight", UPDATE_HIGHLIGHT)
        patched = true
    end
    local helperDefaults = {
        AnimationRegistry = ANIMATION_REGISTRY,
        UpdateAllStyleColors = UPDATE_ALL_STYLE_COLORS,
        UpdateStyleColor = UPDATE_STYLE_COLOR,
        UpdateWrap = UPDATE_WRAP,
        UpdateAnimationControlVisibility = UPDATE_VISIBILITY,
        UpdateHighlight = UPDATE_HIGHLIGHT,
    }
    for key, source in pairs(helperDefaults) do
        if type(tool:GetData(key)) ~= "string" then
            print("[AutoSubs] Restoring invalid " .. key .. " helper")
            tool:SetData(key, source)
            patched = true
        end
    end
    -- This helper changed behavior even when the old bin contains a valid
    -- string: it now hides the retired grouping control and only exposes the
    -- word-only animation settings in Word by Word mode.
    if tool:GetData("UpdateAnimationControlVisibility") ~= UPDATE_VISIBILITY then
        tool:SetData("UpdateAnimationControlVisibility", UPDATE_VISIBILITY)
        patched = true
    end
    -- Keep old imported macros deterministic while the retired input is being
    -- phased out. Their older highlight helper may still read this input, so
    -- force its value to one and hide it from the Inspector.
    tool:SetData("WordsPerPop", 1)
    local legacyWordsPerPop = tool.WordsPerPop
    if legacyWordsPerPop then
        pcall(legacyWordsPerPop.SetAttrs, legacyWordsPerPop, { INPB_IC_Visible = false })
        caption_style.force_single_word(tool)
    end
    local visibilityChunk = loadstring(UPDATE_VISIBILITY)
    if visibilityChunk then pcall(visibilityChunk(), tool) end
    if type(tool.GetInputList) == "function" then
        local ok, _, failed, err = pcall(caption_style.restore_inspector_visibility, tool)
        if not ok or (failed or 0) > 0 then
            print("[AutoSubs] Inspector input visibility not verified: " .. tostring(err))
        end
    end
    if tool:GetData("WordsPerPopEncoding") == nil then
        -- Older caption-bin macros used a zero-based ComboControl.
        tool:SetData("WordsPerPopEncoding", "index0")
    end
    -- Re-apply after normalizing the legacy encoding so an old zero-based
    -- control receives 0, which represents one word.
    caption_style.force_single_word(tool)

    local originalAnimations = tool:GetData("SetAnimations")
    if type(originalAnimations) == "string" and originalAnimations ~= ""
        and not tool:GetData("AutoSubs.OriginalSetAnimations") then
        -- Older macro data forced Fade on whenever Pop In or Slide Up was
        -- enabled. Keep the Inspector checkboxes independent when upgrading
        -- an existing caption clip.
        originalAnimations = originalAnimations:gsub(
            "if anim%.usesFade then needsFade = true end",
            "-- Fade is controlled only by FadeEnabled"
        )
        tool:SetData("AutoSubs.OriginalSetAnimations", originalAnimations)
        tool:SetData("SetAnimations", ANIMATION_UPDATE_WRAPPER)
        patched = true
    elseif originalAnimations ~= nil and type(originalAnimations) ~= "string" then
        -- Some Resolve 21 imports deserialize the helper payload as a boolean.
        -- Replace that unusable value with the safe runtime wrapper so the
        -- Inspector button cannot call loadstring(true/false).
        print("[AutoSubs] Replacing invalid SetAnimations helper of type " .. type(originalAnimations))
        tool:SetData("SetAnimations", ANIMATION_UPDATE_WRAPPER)
        patched = true
    end
    return patched
end

function caption_style.apply_literal_word_text(comp, tool)
    local helper = tool and tool:GetData("ApplyLiteralWordText")
    local timing = tool and tool:GetData("WordTiming")
    if not helper or not timing then return false end
    local chunk, err = loadstring(helper)
    if not chunk then
        print("[AutoSubs] Literal word text helper could not load: " .. tostring(err))
        return false
    end
    local ok, runErr = pcall(chunk(), comp, tool, timing)
    if not ok then
        print("[AutoSubs] Literal word text update failed: " .. tostring(runErr))
        return false
    end
    return true
end

--- Rebuild the word-delay spline for an already existing caption comp.
--- This is used when a timeline clip is upgraded to the current macro without
--- re-transcribing or changing its text.
function caption_style.apply_word_timing(comp, tool)
    if not comp or not tool then return false end
    local timing = tool:GetData("WordTiming")
    local helper = tool:GetData("ApplyWordTiming")
    if type(timing) ~= "table" or type(helper) ~= "string" then return false end
    local chunk, err = loadstring(helper)
    if not chunk then
        print("[AutoSubs] Word timing helper could not load: " .. tostring(err))
        return false
    end
    local ok, runErr = pcall(chunk(), comp, tool, timing)
    if not ok then
        print("[AutoSubs] Word timing update failed: " .. tostring(runErr))
        return false
    end
    return true
end

function caption_style.force_single_word(tool)
    if not tool then return end
    -- Compatibility shim for old caption bins. Word by Word is always one
    -- word now; the old grouping value is deliberately ignored.
    local count = 1
    tool:SetData("WordsPerPop", count)
    local encoding = tool:GetData("WordsPerPopEncoding")
    local inputValue = encoding == "index0" and (count - 1) or count
    pcall(tool.SetInput, tool, "WordsPerPop", inputValue)
    local legacy = tool.WordsPerPop
    if legacy then pcall(legacy.SetAttrs, legacy, { INPB_IC_Visible = false }) end
end

--- Copy a preset and overlay one speaker's colour, so each caption can diverge
--- without mutating the shared preset table.
function caption_style.with_speaker(settings, speaker)
    local out = {}
    if type(settings) == "table" then
        for k, v in pairs(settings) do out[k] = v end
    end

    if not speaker or not speaker.color or not speaker.style or speaker.style == "None" then
        return out
    end

    local color = caption_style.hex_to_rgb(speaker.color)
    if not color then return out end

    out[speaker.style .. "Enabled"] = 1
    for _, channel in ipairs(RGB_CHANNELS) do
        out[speaker.style .. "Color" .. channel] = color[channel]
    end

    return out
end

--- Apply a speaker's colour to a stock TextPlus tool, which has no preset
--- mechanism of its own.
function caption_style.apply_speaker_to_textplus(tool, speaker)
    if not tool or not speaker then return false end
    if not speaker.color or speaker.color == "" then return false end
    if not speaker.style or speaker.style == "None" then return false end

    local styleId = STYLE_INDEX[speaker.style]
    if not styleId then return false end

    local color = caption_style.hex_to_rgb(speaker.color)
    if not color then return false end

    for _, channel in ipairs(RGB_CHANNELS) do
        if color[channel] ~= nil then
            tool:SetInput(channel .. styleId, color[channel])
        end
    end
    tool:SetInput("Enabled" .. styleId, 1)
    return true
end

--[[
    Put text and styling into a caption comp, whichever kind it is.

    opts:
      templateName - the media pool template this clip came from, which is what
                 decides whether the bundled macro's helpers may be run
      text     - the caption's text (optional; nil leaves the text alone)
      words    - transcript words, for the per-word highlight (autosubs only)
      start    - the segment's start in seconds, which word times are relative to
      settings - macro input values (autosubs only)
      speaker  - speaker whose colour to overlay (optional)

    Returns the tool that carries this caption's style, which is what callers
    tag so later batch operations can find it again.
]]
function caption_style.apply(comp, opts)
    local kind = caption_style.kind_of(comp, opts.templateName)

    if kind == "textplus" then
        local tool = caption_style.find_text_tool(comp)
        if not tool then
            error("Caption clip has no Text+ tool")
        end
        if opts.text ~= nil then
            tool:SetInput("StyledText", opts.text)
        end
        caption_style.apply_speaker_to_textplus(tool, opts.speaker)
        return tool, kind
    end

    local tool = find_autosubs_tool(comp)
    local template = caption_style.find_text_tool(comp)
    if tool then
        -- Patch legacy bins before changing Text. Resolve can fire the macro's
        -- ExecuteOnChange callbacks synchronously during SetInput, so waiting
        -- until after the first text write lets the old boolean loadstring bug
        -- run before the compatibility layer is installed.
        caption_style.patch_word_pop(tool)
    end

    if opts.text ~= nil then
        if not template then
            error("AutoSubs caption is missing its text tool")
        end
        local frameRate = tonumber(comp:GetPrefs("Comp.FrameFormat.Rate")) or 24
        -- WordTiming is turned into keyframes by the macro's ExecuteOnChange
        -- when Text is set, so it has to be in place first.
        tool:SetData("AutoSubs.FullCaptionText", opts.text)
        tool:SetData(
            "WordTiming",
            caption_style.word_timing(opts.words, frameRate, opts.start or 0, opts["end"], opts.text)
        )
        template:SetInput("Text", opts.text)

        -- The current macro owns the visible string through TextSequence. Do
        -- not write directly to CharacterLevelStyling1.Text: that input is
        -- connected to the sequence and a direct write would collapse it back
        -- to a static value on Resolve 21.
    end

    local settings = opts.settings
    if opts.speaker then
        settings = caption_style.with_speaker(settings, opts.speaker)
    end
    caption_style.write(comp, tool, settings)

    -- Resolve can skip a macro ExecuteOnChange callback when Text is changed by
    -- the scripting API. More importantly, SetInputValues may have just changed
    -- AnimationLevel from Segment Level to Word by Word. Re-run the macro's
    -- timing helper after the preset is applied so the final setting controls
    -- the delay spline instead of the template default.
    if opts.text ~= nil then
        local updater = tool:GetData("UpdateTextContent")
        if updater and updater ~= "" then
            local chunk, loadErr = loadstring(updater)
            if not chunk then
                print("[AutoSubs] Could not load UpdateTextContent: " .. tostring(loadErr))
            else
                local ok, updateErr = pcall(function()
                    local fn = chunk()
                    if type(fn) == "function" then
                        fn(comp, tool, opts.text)
                    end
                end)
                if not ok then
                    print("[AutoSubs] UpdateTextContent failed: " .. tostring(updateErr))
                end
            end
        else
            print("[AutoSubs] Caption macro has no UpdateTextContent helper; word timing may be unavailable")
        end
    end

    return tool, kind
end

return caption_style
