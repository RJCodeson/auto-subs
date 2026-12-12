--[[
  AutoSubs — Update Caption Template

  Workflow:
    1. Find (or import) the existing caption bin
    2. Create a new AutoSubs bin for the updated caption
    3. Move the basic template into the new bin
    4. Update the caption template on the timeline
    5. Wait for you to drag the updated clip into the new bin
    6. Version and export the new bin
    7. Delete the original caption bin and leave the updated bin in place
]]

-- Workspace scripts and the Resolve Console do not expose the same globals.
-- Prefer the object injected into Workspace scripts, then fall back to the
-- documented factory.
local resolve = rawget(_G, "resolve")
if not resolve and type(Resolve) == "function" then
    local ok, value = pcall(Resolve)
    if ok then resolve = value end
end
if not resolve and bmd and type(bmd.scriptapp) == "function" then
    local ok, value = pcall(bmd.scriptapp, "Resolve")
    if ok then resolve = value end
end

if not resolve then
    error("Could not access the Resolve API. Run this from Workspace > Scripts, not the Console.")
end

local projectManager = resolve:GetProjectManager()
local project = projectManager:GetCurrentProject()
if not project then
    error("No active Resolve project. Open a project, then run the updater again.")
end
local timeline = project:GetCurrentTimeline()
if not timeline then
    error("No active timeline. Open a timeline, then run the updater again.")
end
local mediaPool = project:GetMediaPool()

------------------------------------------------------------------------
-- Config
------------------------------------------------------------------------

-- `npm run setup-resolve` replaces this placeholder with the absolute path to
-- the local checkout. Do not hardcode a machine-specific path here.
local REPO_PATH = [[__AUTOSUBS_REPO_PATH__]]
if REPO_PATH == "__AUTOSUBS_REPO_PATH__" then
    error(
        "'AutoSubs - Update Caption Template.lua' has not been generated yet. " ..
        "Run `npm run setup-resolve` from the AutoSubs-App directory."
    )
end

-- Resolve 21 Free cannot read arbitrary repository files from Workspace Lua.
-- setup-resolve-dev.js embeds the current template version here and writes the
-- current macro as a .comp file for TimelineItem:ImportFusionComp.
local TEMPLATE_VERSION = __AUTOSUBS_TEMPLATE_VERSION__

local ANIMATED_CAPTION = "AutoSubs Caption"
local AUTOSUBS_BIN = "AutoSubs"
local BASIC_TEMPLATE = "Basic Template"
local VERSIONED_CAPTION = ANIMATED_CAPTION .. " " .. TEMPLATE_VERSION
local VERSION_DATA_KEY = "AutoSubs.TemplateVersion"

-- Resolve 21's Workspace-script sandbox removes `package`, `ffi`, `io` and
-- `loadfile`. Use the host APIs that remain available instead of assuming the
-- older full Lua runtime is present.
local sep = (os.getenv("WINDIR") ~= nil) and "\\" or "/"
local function join_path(dir, ...)
    local parts = { ... }
    local path = dir
    for i = 1, #parts do
        if path:sub(-1) == sep then
            path = path .. parts[i]
        else
            path = path .. sep .. parts[i]
        end
    end
    return path
end

local PATHS = {
    captionBin = join_path(REPO_PATH, "AutoSubs-App", "src-tauri", "resources", "caption-bin.drb"),
    macroComp = [[__AUTOSUBS_MACRO_COMP_PATH__]],
}

------------------------------------------------------------------------
-- Helpers
------------------------------------------------------------------------

local function sleep(seconds)
    bmd.wait(seconds)
end

-- Resolve 21's Workspace Lua keeps os.rename but may omit os.remove. Cleanup
-- must therefore be best-effort; leaving an old temporary/backup artifact is
-- safer than aborting after the new bin has already been exported.
local function safe_remove(path)
    if type(os.remove) == "function" then
        local ok = pcall(os.remove, path)
        return ok
    end
    return true
end

local function is_caption_template(clipName)
    return clipName == ANIMATED_CAPTION
        or clipName:sub(1, #ANIMATED_CAPTION + 1) == ANIMATED_CAPTION .. " "
end

-- A failed update can leave a second root-level AutoSubs bin behind after the
-- Basic Template was moved into it. Prefer the matching bin that still owns
-- the Basic Template instead of whichever duplicate Resolve returns first.
local function find_root_subfolder_with_clip(folderName, clipName)
    local firstMatch = nil
    for _, folder in ipairs(mediaPool:GetRootFolder():GetSubFolderList()) do
        if folder:GetName() == folderName then
            firstMatch = firstMatch or folder
            for _, clip in ipairs(folder:GetClipList()) do
                if clip:GetClipProperty()["Clip Name"] == clipName then
                    return folder
                end
            end
        end
    end
    return firstMatch
end

local function find_root_subfolder_with_caption_template(folderName)
    local firstMatch = nil
    for _, folder in ipairs(mediaPool:GetRootFolder():GetSubFolderList()) do
        if folder:GetName() == folderName then
            firstMatch = firstMatch or folder
            for _, clip in ipairs(folder:GetClipList()) do
                if is_caption_template(clip:GetClipProperty()["Clip Name"]) then
                    return folder
                end
            end
        end
    end
    return firstMatch
end

local function find_caption_template(folder)
    for _, clip in ipairs(folder:GetClipList()) do
        if is_caption_template(clip:GetClipProperty()["Clip Name"]) then
            return clip
        end
    end
    return nil
end

local function find_clip_by_name(folder, name)
    for _, clip in ipairs(folder:GetClipList()) do
        if clip:GetClipProperty()["Clip Name"] == name then
            return clip
        end
    end
    return nil
end

local function find_autosubs_tool(comp)
    local controller = comp:FindTool("Template")
    if controller then
        local ok, keys = pcall(controller.GetData, controller, "InputKeys")
        if ok and type(keys) == "table" then return controller, "Template" end
    end
    -- Fusion may rename a pasted macro to AutoSubs1/AutoSubs2 even after the
    -- previous tool was deleted. Accept Resolve's generated suffixes.
    for index = 0, 32 do
        local name = index == 0 and "AutoSubs" or ("AutoSubs" .. index)
        local tool = comp:FindTool(name)
        if tool then
            return tool, name
        end
    end
    -- Resolve can also discard the pasted display name. The root tool is still
    -- a MacroOperator, so use Fusion's type lookup as the final fallback.
    if type(comp.FindToolByID) == "function" then
        local tool = comp:FindToolByID("MacroOperator")
        if tool then
            return tool, "MacroOperator"
        end
    end
    -- Resolve 21 can omit both the pasted name and the MacroOperator ID from
    -- FindTool lookups. The AutoSubs macro carries a unique InputKeys data
    -- blob, so inspect the composition's tools as a final stable fallback.
    if type(comp.GetToolList) == "function" then
        local tools = comp:GetToolList()
        if type(tools) == "table" then
            for key, candidate in pairs(tools) do
                local ok, inputKeys = pcall(candidate.GetData, candidate, "InputKeys")
                if ok and inputKeys ~= nil then
                    return candidate, tostring(key)
                end
            end
        end
    end
    return nil, nil
end

local function print_imported_tools(comp)
    if type(comp.GetToolList) ~= "function" then
        print("  Diagnostic: Fusion composition does not expose GetToolList")
        return
    end
    local ok, tools = pcall(comp.GetToolList, comp)
    if not ok or type(tools) ~= "table" then
        print("  Diagnostic: GetToolList failed")
        return
    end
    print("  Diagnostic: tools after import:")
    for key, candidate in pairs(tools) do
        local name = tostring(key)
        local regId = ""
        local displayName = ""
        if candidate and type(candidate.GetAttrs) == "function" then
            local attrsOk, attrs = pcall(candidate.GetAttrs, candidate)
            if attrsOk and type(attrs) == "table" then
                regId = tostring(attrs.TOOLS_RegID or attrs.TOOLST_RegID or "")
                displayName = tostring(attrs.TOOLS_Name or attrs.TOOLST_Name or "")
            end
        end
        print("    " .. name .. " | " .. displayName .. " | " .. regId)
    end
end

-- AppendToTimeline fails *silently* when the target slot on the track is already
-- occupied: it still returns a truthy timelineItem, but that handle is dead and
-- every method on it returns no value at all. Appending onto a dedicated track
-- added just for this guarantees a free slot, and validating the handle turns any
-- remaining failure into a real error instead of a corrupt export.
local function append_on_temp_track(mediaPoolItem)
    local trackIndex = timeline:GetTrackCount("video") + 1
    if not timeline:AddTrack("video") then
        return nil, "Failed to add a temporary video track"
    end

    local appended = mediaPool:AppendToTimeline({ {
        mediaPoolItem = mediaPoolItem,
        mediaType = 1,
        startFrame = 0,
        recordFrame = timeline:GetStartFrame(),
        trackIndex = trackIndex,
    } })

    local clip = appended and appended[1]
    local compCount = clip and clip:GetFusionCompCount()
    if not clip or compCount ~= 1 then
        timeline:DeleteTrack("video", trackIndex)
        return nil, string.format(
            "Failed to append to the temporary track (clip=%s, fusionCompCount=%s)",
            tostring(clip ~= nil), tostring(compCount)
        )
    end

    return { clip = clip, trackIndex = trackIndex }
end

local function remove_temp_track(temp)
    if not temp then
        return true
    end
    timeline:DeleteClips({ temp.clip })
    return timeline:DeleteTrack("video", temp.trackIndex)
end

local function rollback_media_pool_changes(originalBin, updatedBin)
    local basicTemplate = find_clip_by_name(updatedBin, BASIC_TEMPLATE)
    if basicTemplate then
        mediaPool:MoveClips({ basicTemplate }, originalBin)
    end
    mediaPool:DeleteFolders({ updatedBin })
end

------------------------------------------------------------------------
-- Workflow steps
------------------------------------------------------------------------

local function step_find_or_import_caption_bin()
    print("[1/7] Finding existing caption bin…")

    -- A previous failed run can split the two source items across duplicate
    -- bins. The caption template is the authoritative source bin; the Basic
    -- Template is recovered separately in step 3.
    local originalBin = find_root_subfolder_with_caption_template(AUTOSUBS_BIN)
    if originalBin then
        print("  Found: " .. originalBin:GetName())
        return originalBin
    end

    print("  Not found — importing caption-bin.drb…")
    local rootFolder = mediaPool:GetRootFolder()
    local previousFolder = mediaPool:GetCurrentFolder()
    mediaPool:SetCurrentFolder(rootFolder)
    local imported = mediaPool:ImportFolderFromFile(PATHS.captionBin)
    mediaPool:SetCurrentFolder(previousFolder)

    if not imported then
        return nil, "Failed to import caption bin"
    end

    originalBin = find_root_subfolder_with_caption_template(AUTOSUBS_BIN)
    if not originalBin then
        return nil, "Failed to find imported " .. AUTOSUBS_BIN .. " bin"
    end

    print("  Imported: " .. originalBin:GetName())
    return originalBin
end

local function step_create_updated_bin()
    print("[2/7] Creating new caption bin…")

    local updatedBin = mediaPool:AddSubFolder(mediaPool:GetRootFolder(), AUTOSUBS_BIN)
    if not updatedBin then
        return nil, "Failed to create new caption bin"
    end

    print("  Created: " .. updatedBin:GetName())
    return updatedBin
end

local function step_move_basic_template(originalBin, updatedBin)
    print("[3/7] Moving basic template into new caption bin…")

    local basicTemplate = find_clip_by_name(originalBin, BASIC_TEMPLATE)
    if not basicTemplate then
        -- Recover from a previous partial run where Basic Template was moved
        -- into a different duplicate AutoSubs bin before the updater failed.
        for _, folder in ipairs(mediaPool:GetRootFolder():GetSubFolderList()) do
            if folder:GetName() == AUTOSUBS_BIN then
                basicTemplate = find_clip_by_name(folder, BASIC_TEMPLATE)
                if basicTemplate then
                    break
                end
            end
        end
    end
    if not basicTemplate then
        return nil, "Failed to find " .. BASIC_TEMPLATE .. " in any " .. AUTOSUBS_BIN .. " bin"
    end

    if not mediaPool:MoveClips({ basicTemplate }, updatedBin) then
        return nil, "Failed to move " .. BASIC_TEMPLATE .. " into new caption bin"
    end

    print("  Moved: " .. BASIC_TEMPLATE)
    return true
end

local function step_update_caption_template(template)
    print("[4/7] Updating caption template on timeline…")

    local temp, appendErr = append_on_temp_track(template)
    if not temp then
        return nil, appendErr
    end
    print("  Appended template to temporary video track " .. temp.trackIndex)

    -- Resolve 21 Free silently ignores Fusion Paste(settings). Importing a
    -- real .comp through the Resolve TimelineItem API creates the composition
    -- without depending on whichever Fusion comp happens to be active.
    if type(temp.clip.ImportFusionComp) ~= "function" then
        remove_temp_track(temp)
        return nil, "This Resolve build does not expose TimelineItem:ImportFusionComp"
    end

    local oldNames = temp.clip:GetFusionCompNameList() or {}
    local importedOk, comp = pcall(temp.clip.ImportFusionComp, temp.clip, PATHS.macroComp)
    if not importedOk or not comp then
        remove_temp_track(temp)
        return nil, "Resolve could not import the generated AutoSubs Fusion composition"
    end
    bmd.wait(0.5)

    -- ImportFusionComp adds a composition. Remove the original empty template
    -- composition so the exported clip has one unambiguous comp at index 1.
    local importedName = nil
    if type(comp.GetAttrs) == "function" then
        local attrsOk, attrs = pcall(comp.GetAttrs, comp)
        if attrsOk and type(attrs) == "table" then
            importedName = attrs.COMPS_Name
        end
    end
    if not importedName then
        local currentNames = temp.clip:GetFusionCompNameList() or {}
        for _, currentName in ipairs(currentNames) do
            local wasAlreadyThere = false
            for _, oldName in ipairs(oldNames) do
                if currentName == oldName then
                    wasAlreadyThere = true
                    break
                end
            end
            if not wasAlreadyThere then
                importedName = currentName
                break
            end
        end
    end
    if importedName and type(temp.clip.DeleteFusionCompByName) == "function" then
        for _, oldName in ipairs(oldNames) do
            if oldName ~= importedName then
                pcall(temp.clip.DeleteFusionCompByName, temp.clip, oldName)
            end
        end
    end
    local remainingComps = temp.clip:GetFusionCompCount() or 0
    if remainingComps ~= 1 then
        remove_temp_track(temp)
        return nil, string.format(
            "Resolve imported the new composition but left %d Fusion compositions on the temporary clip",
            remainingComps
        )
    end

    local autoSubs, autoSubsName = find_autosubs_tool(comp)
    local mediaOut = comp:FindTool("MediaOut1")
    if not autoSubs or not mediaOut then
        if not autoSubs then
            print_imported_tools(comp)
        end
        remove_temp_track(temp)
        return nil, string.format(
            "Missing tools after import (AutoSubs=%s, MediaOut1=%s)",
            tostring(autoSubs ~= nil),
            tostring(mediaOut ~= nil)
        )
    end
    if autoSubsName ~= "Template" then
        print("  Resolve renamed imported macro to " .. tostring(autoSubsName))
    end

    mediaOut:ConnectInput("Input", autoSubs)

    -- Stamp the comp so the dragged clip can be verified before it is exported,
    -- and confirm through the Resolve API that the edit really landed on the
    -- timeline clip rather than on some other comp that matched by accident.
    comp:SetData(VERSION_DATA_KEY, TEMPLATE_VERSION)
    local landed = nil
    local compCount = temp.clip:GetFusionCompCount() or 0
    for index = 1, compCount do
        local candidate = temp.clip:GetFusionCompByIndex(index)
        if candidate and candidate:GetData(VERSION_DATA_KEY) == TEMPLATE_VERSION then
            landed = candidate
            break
        end
    end
    if not landed then
        remove_temp_track(temp)
        return nil, "The imported macro did not land on the timeline clip's comp"
    end

    resolve:OpenPage("edit")
    print("  Fusion composition imported and connected to MediaOut1")
    return temp
end

local function step_wait_for_user_drag(updatedBin, temp)
    print(string.format(
        "[5/7] Waiting for you to drag the updated caption from video track %d into \"%s\"…",
        temp.trackIndex, updatedBin:GetName()))

    if not mediaPool:SetCurrentFolder(updatedBin) then
        return nil, "Failed to select new caption bin"
    end

    -- Track ids rather than a count: GetClipList() order is not guaranteed, so
    -- the newest clip is not necessarily the last one.
    local known = {}
    for _, clip in ipairs(updatedBin:GetClipList()) do
        known[clip:GetUniqueId()] = true
    end

    while true do
        for _, clip in ipairs(updatedBin:GetClipList()) do
            if not known[clip:GetUniqueId()] then
                print("  Received: " .. clip:GetClipProperty()["Clip Name"])
                return clip
            end
        end
        sleep(0.2)
    end
end

-- The dragged clip is whatever the user picked, so confirm it really carries the
-- freshly pasted macro before it is promoted into the repo.
local function verify_dragged_template(newTemplate)
    local temp, appendErr = append_on_temp_track(newTemplate)
    if not temp then
        return nil, "Verification failed: " .. tostring(appendErr)
    end

    local comp = temp.clip:GetFusionCompByIndex(1)
    local version = comp and comp:GetData(VERSION_DATA_KEY)
    remove_temp_track(temp)

    if version ~= TEMPLATE_VERSION then
        return nil, string.format(
            "The dragged clip does not contain the updated macro (expected version %s, found %s). " ..
            "Drag the caption clip that this script placed on the timeline, not an older one.",
            TEMPLATE_VERSION, tostring(version)
        )
    end
    return true
end

local function step_version_and_export(updatedBin, newTemplate)
    print("[6/7] Versioning and exporting caption bin…")

    local verified, verifyErr = verify_dragged_template(newTemplate)
    if not verified then
        return nil, verifyErr
    end
    print("  Verified macro version " .. TEMPLATE_VERSION)

    newTemplate:SetName(VERSIONED_CAPTION)
    print("  Renamed template → " .. VERSIONED_CAPTION)

    -- Resolve's Workspace Lua does not expose os.remove or os.rename. Export
    -- directly to the destination so Resolve itself performs the file write;
    -- this also avoids a second restricted-Lua promotion step.
    if updatedBin:Export(PATHS.captionBin) then
        print("  Exported caption-bin.drb + version " .. TEMPLATE_VERSION)
        return true
    end

    -- Keep a useful recovery artifact if Resolve refuses to overwrite the
    -- existing destination. The updater will report the exact path instead of
    -- failing with an unrelated missing-Lua-function error.
    local tmpBin = PATHS.captionBin .. ".tmp.drb"
    safe_remove(tmpBin)
    if updatedBin:Export(tmpBin) then
        return nil, "Resolve could not overwrite caption-bin.drb; the updated bin was exported to " .. tmpBin
    end
    return nil, "Failed to export caption bin"
end

local function step_cleanup(originalBin, temp)
    print("[7/7] Deleting the original caption bin…")

    if not remove_temp_track(temp) then
        return nil, "Failed to remove the temporary video track"
    end

    if not mediaPool:DeleteFolders({ originalBin }) then
        return nil, "Failed to delete original caption bin"
    end

    print("  Deleted original caption bin")
    return true
end

------------------------------------------------------------------------
-- Run
------------------------------------------------------------------------

local function abort(message)
    print("ERROR: " .. message)
end

local originalBin, err = step_find_or_import_caption_bin()
if not originalBin then
    return abort(err)
end

local template = find_caption_template(originalBin)
if not template then
    return abort("Failed to find " .. ANIMATED_CAPTION .. " in " .. originalBin:GetName())
end

local updatedBin, createErr = step_create_updated_bin()
if not updatedBin then
    return abort(createErr)
end

local ok, moveErr = step_move_basic_template(originalBin, updatedBin)
if not ok then
    return abort(moveErr)
end

local temp, updateErr = step_update_caption_template(template)
if not temp then
    rollback_media_pool_changes(originalBin, updatedBin)
    return abort(updateErr)
end

local newTemplate, dragErr = step_wait_for_user_drag(updatedBin, temp)
if not newTemplate then
    remove_temp_track(temp)
    return abort(dragErr)
end

ok, err = step_version_and_export(updatedBin, newTemplate)
if not ok then
    remove_temp_track(temp)
    return abort(err)
end

ok, err = step_cleanup(originalBin, temp)
if not ok then
    return abort(err)
end
print("Caption template updated successfully → " .. VERSIONED_CAPTION)
print("Next steps:")
print("  1. Commit updated caption-bin.drb to git")
print("  2. Push to remote")
print("  3. Build new AutoSubs release with updated template")
