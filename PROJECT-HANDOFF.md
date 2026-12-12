# AutoSubs Resolve Edition — project handoff

Last updated: **2026-12-03**, Asia/Shanghai.

This document records the user’s requirements, observed results, current code, failed approaches, and pending verification. Read it before making changes. A passed local test or a successful script return is **not** proof that Resolve’s Edit-page Inspector works.

## 1. Current situation — start here

- **User-confirmed working:** the local desktop app connects to Resolve; the caption workflow has worked end to end; captions are placed on a separate track correctly; word-by-word captions now display exactly one word at a time in sequence.
- **Still broken:** selecting a generated Text+ caption on the **Edit page** shows an empty Inspector beneath the Text+ heading. It previously displayed the AutoSubs controls. The user needs that editing experience restored.
- **Do not regress:** timeline placement or the current one-word sequencing implementation.
- **Latest change:** restored the original template node names: outer macro `AutoSubs`, internal TextPlus `Template`. An earlier Inspector experiment had renamed those to outer macro `Template`, internal TextPlus `AutoSubsText`.
- **Latest change is NOT visually verified.** Setup/install and Lua tests passed. The user has not yet reported the result of generating a fresh short caption sample with these restored node names.
- Existing timeline clips retain their own composition copies. Changing a source `.setting` file does not change those copies automatically.
- The last instruction to the user was: run **AutoSubs (Dev)** again, generate a short In/Out-range sample, and inspect a **newly generated** caption.

## 2. User’s vision and constraints

This is a local fork of <https://github.com/tmoroney/auto-subs>, intended primarily for **DaVinci Resolve Free on Windows**, using the latest installed Resolve version.

The user wants:

- A desktop app integrated with Resolve, not a separate website workflow.
- Transcription of the **edited timeline’s marked In/Out range**, not just original unedited media files.
- Editable Text+ captions, retaining the useful original AutoSubs features, presets, and model selector.
- YouTube subtitle styles and TikTok/Reels-style captions; multiple saved styles.
- Manual emphasis of individual words, matching preset styles.
- Configurable caption segmentation/max words per caption. This is separate from word animation.
- **Word-by-word means exactly ONE word visible at a time.** Example: `This` → `is` → `working`. Earlier or later words must not remain visible. Do not restore the abandoned “words per pop” slider/grouping approach.
- Segment mode displays the full static caption. Word-only controls should be hidden in segment mode.
- Pop/slide/fade options must actually apply or turn off when Update Animation is pressed.
- Match-style controls at the bottom of the Inspector’s Style tab: apply to the current caption or all captions. Matching includes font, size, position, colors, outline, shadow, and the relevant Text+ appearance, while keeping each caption’s own text and timing.
- Optional speaker handling; mostly one-person videos. Manual caption styling remains important.
- Prefer the Resolve-only “balanced” development variant and CPU execution; GPU performance is not needed for the current workflow.

Working preferences:

- **Edit local code only. Do not control the user’s mouse/keyboard.**
- **Do not build installers or compiled release EXEs for each fix.** Local development only unless newly requested. Running the local Tauri dev build is expected.
- Avoid repeatedly asking the user to restart everything, regenerate all captions, recreate bins, or run low-information probes.
- Preserve existing project edits and dirty Git changes. Do not reset the repo to upstream.
- Use the original working implementation as a reference, rather than accumulating unrelated speculative fixes.
- Earlier messages refer to “C workflow” and “both” without the corresponding assistant options. Their precise meanings cannot be reconstructed; use the explicit requirements above instead of inventing missing specifications.

## 3. Environment and repository

| Item | Value |
| --- | --- |
| Workspace | `C:\Users\nalua\Documents\Auto Caption Vibe Code` |
| Repository | `C:\Users\nalua\Documents\Auto Caption Vibe Code\AutoSubs Resolve Edition` |
| App directory | Repository + `\AutoSubs-App` |
| Branch | `resolve-word-emphasis` |
| Git HEAD at handoff | `79e73295193cc04046c6cc13c5418e296d6777fe` |
| App version | `3.11.0` |
| Resolve executable | `D:\Davinci Resolve\Resolve.exe` |
| Resolve version in exported composition | `DaVinci Resolve 21.2.0.0006` |
| User’s Resolve edition | Free |
| Shell | PowerShell |
| Local Python | Workspace + `\.venv\Scripts\python.exe` |
| Local Lua runtime used for tests | `D:\Davinci Resolve\lua5.1.dll` |

**Important Git limitation:** substantial project work is uncommitted. `git log` shows upstream history, not a checkpoint for every troubleshooting attempt. An upstream commit is not automatically the user’s last working local version. There are changes across Lua, Rust, React, build configuration, presets, and resources; inspect `git status` before editing.

The template version module currently returns `2026-12-04-inspector`. This is an existing code identifier, not this document’s date, and does **not** uniquely identify the latest node-name reversal. Always inspect the installed source/actual composition rather than relying on that stamp alone.

## 4. Running locally

In PowerShell:

```powershell
cd "C:\Users\nalua\Documents\Auto Caption Vibe Code\AutoSubs Resolve Edition\AutoSubs-App"
npm run dev:win:cpu
```

`dev:win:cpu` runs `scripts/dev-win-cpu.ps1`, which configures:

- `CMAKE_GENERATOR=Visual Studio 17 2022`
- `CMAKE_GENERATOR_PLATFORM=x64`
- `CARGO_TARGET_DIR=%LOCALAPPDATA%\AutoSubs\cargo-target`
- Tauri dev with `--no-default-features`

Use **`dev:win:cpu`**, not `dev:win`, for the established CPU workflow. `dev:win` enables the Windows GPU features and previously failed without the Vulkan SDK.

After changing embedded Lua modules or template source:

```powershell
npm run setup-resolve
```

This generates/installs scripts and template resources. It writes outside the repository into the user’s Resolve AppData directories, so an AI tool may require filesystem approval. It does not make a release installer.

Installed scripts directory:

```text
%APPDATA%\Blackmagic Design\DaVinci Resolve\Support\Fusion\Scripts\Utility
```

Installed Edit title:

```text
%APPDATA%\Blackmagic Design\DaVinci Resolve\Support\Fusion\Templates\Edit\Titles\AutoSubs Caption.setting
```

In Resolve, use **Workspace → Scripts → AutoSubs (Dev)** for this local fork. The separately installed production `AutoSubs.lua` previously pointed to an older installation under `D:\Downloads\AutoSubs`; do not assume it runs local changes.

Refreshing the frontend does not reload a resident Lua bridge. The generated Dev launcher must be rerun to load changed embedded Lua. Do not automatically prescribe a full Resolve restart.

## 5. Architecture and critical implementation facts

Read `AGENTS.md` and `Resolve-Integration/docs/caption-styles.md`, but distinguish older architecture notes from observed Resolve 21 behavior.

### Resolve bridge

- Rust and Lua communicate through a local file mailbox under `%LOCALAPPDATA%\com.autosubs\resolve-bridge`.
- Current code uses `request.lua` and `response.txt`; inspect `resolve_bridge.rs` and `autosubs_core.lua` for exact protocol/ownership behavior.
- `setup-resolve-dev.js` embeds module source in the generated launcher. `bootstrap.lua` supplies module loading through `AutoSubs_require`.
- The bridge runs as a resident Workspace script. **Do not launch its long-running loop through `fusion:Execute`**; that previously blocked the executor needed by macro buttons and callbacks.
- Resolve 21 Workspace Lua is restricted. Past failures included unavailable `io`, `require`, standard filesystem methods, `SaveSettings`, `bmd.readfile`, `os.remove`, and `os.rename`.
- `bmd.readstring` / `bmd.writestring` serialize Lua data; they are not ordinary text-file reads/writes. Prior diagnostics incorrectly treated them as such.
- `fusion:OpenFile(path, mode)` with `ReadLine`/`WriteLine`/`Close` has worked for this environment. The diagnostic writer uses write mode `2`.
- `bmd.scriptapp("Fusion")` and `bmd.scriptapp("Resolve")` returned nil in earlier console tests. Use `resolve_env.lua` and actual available globals, not assumptions about external scripting access.
- **Do not call `Composition:Render`** from these scripts; repo notes record a Resolve crash.
- A successful handshake only proves request/response communication, not correct caption rendering or Inspector integration.

### Caption placement

- The currently working route appends media-pool items with explicit `trackIndex` and `recordFrame` via `MediaPool:AppendToTimeline`.
- An experimental `InsertFusionTitleIntoTimeline` → move/trim route caused insertion on the main video track before moving, disturbing edits. Do not reactivate it casually.
- Some experimental title-placement functions remain in `autosubs_core.lua` even though current generation reports `mode=media-pool`. Their presence does not mean they are the active route.

### Word sequencing

- The working approach uses a real text animation sequence feeding the CharacterLevelStyling/Text+ chain. It replaces the displayed string per timed word instead of hiding other words with opacity.
- `caption_style.lua` contains `LITERAL_WORD_TEXT`, `apply_literal_word_text`, word timing construction, and runtime helper patching.
- The original full caption text and word timings remain stored as metadata. The visible text is sequenced through keyed word values.
- The local regression test asserts `One` at frame 0, `two` at 12, and `three` at 24. Do not replace that sequence by repeatedly assigning static Text+ text; that was associated with the last-word-only failure.
- Node lookup now supports both the original and experimental names, so existing clips can retain their working text sequence.

### Inspector and style

- The macro source owns the controls; do not recreate a parallel Inspector in React as a workaround.
- Shared caption logic belongs in `caption_style.lua` rather than separate implementations in each operation.
- `MatchStyleAll` and `MatchStyleCurrent` exist in the macro. Diagnostics found both on current clips; that does **not** prove the user can access them in the Edit Inspector or that full style matching has been verified live.
- `has_edit_inspector_binding()` is now a structural compatibility check. Its name and `binding=true` reports are misleading if interpreted as proof of visible UI.

## 6. What worked, what failed, and what remains uncertain

| Area | Evidence/status |
| --- | --- |
| Local app starts | User confirmed after earlier build dependency fixes. |
| Resolve handshake | User confirmed working; `app:response-received` observed. |
| Timeline audio export/transcription/placement | User reported the workflow working; earlier export-only/FFmpeg problems occurred before that. |
| CPU transcription | User said performance was adequate; GPU not required. |
| Dedicated caption track | User explicitly confirmed fixed. Preserve this code. |
| One word at a time | User explicitly confirmed the per-word structure worked perfectly. Preserve it. |
| Inspector in earlier versions | User saw and interacted with Animation Level, Update Animation, and the former grouping slider on the Edit page. |
| Inspector now | Empty, including after successful visibility and metadata repairs. |
| Full appearance matching | Implemented controls/helper code exist; user-visible end-to-end behavior not confirmed. |
| Segment-mode conditional controls | Local code/tests exist; current empty Inspector prevents visual verification. |
| Restored original node names | Installed and locally tested; fresh-caption visual verification pending. |

Earlier build failures included `whisper-rs-sys` missing Vulkan SDK, `ort-sys` native library path errors, and a missing FFmpeg sidecar causing audio normalization to fail. The exact complete historical dependency-fix sequence is not recoverable from user messages alone. Inspect current Cargo files and CPU launcher rather than undoing dependencies speculatively.

## 7. Inspector investigation chronology

1. **Template/bin updater detour.** A seven-step script recreated AutoSubs bins, appended a temporary template clip, asked the user to drag it back into a bin, and exported a DRB. Failures included missing Basic Template, missing AutoSubs Caption, wrong active Fusion comp, unavailable readfile/remove/rename, macro paste rejected, and missing AutoSubs after paste. Composition import eventually succeeded. This caused multiple similarly named bins and temporary tracks. Do not repeat this workflow without a concrete reason.
2. **Generated composition path.** A full `.comp` resource was introduced and imported into caption clips. It made the one-word rendering work, but the Inspector was empty. The current upgrade function can delete prior Fusion comps after import. This is a material risk: do not broaden that behavior or use it as a blind repair mechanism.
3. **Rename experiment.** Outer `AutoSubs` macro became `Template`; internal `Template` TextPlus became `AutoSubsText`, based on an unverified binding hypothesis. Live diagnostics showed 53 inputs and both style-match controls, yet the Inspector stayed empty. This hypothesis was not validated.
4. **First visibility repair failed.** It tried reading `tool.UserControls` and refreshing page definitions. Live report: `changed=0 failed=18`. The sandbox did not expose the definitions as assumed. Mock tests had not represented that limitation.
5. **Runtime attribute correction.** Changed runtime `SetAttrs` calls from `IC_Visible` to `INPB_IC_Visible`, with readback checks. The report then showed `changed=18 failed=0`. **User still saw an empty Inspector.** The attribute correction alone is not the solution.
6. **Original DRB comparison.** Extracted/decompressed original and backup compositions. Original bundled caption and pre-import backup contained `CustomData.TEMPLATE_ID = "Text+"`; rebuilt December 1 caption, temporary rebuilt caption, and current exported composition lacked it. This is a real difference, not proof of causation.
7. **Title metadata repair.** Added `restore_title_identity`, included the tag in future generated `.comp` resources, and installed Inspector Restore. Live report: `verified=18 failed=0`, with `TEMPLATE_ID=Text+` read back and exported. **User still saw an empty Inspector.** Missing metadata alone is not the solution.
8. **Latest: return to original node names.** Source now uses outer `AutoSubs = MacroOperator`, internal `Template = TextPlus`, and updated published SourceOp/helper references. Generated MediaOut connects to macro `AutoSubs`/`MainOutput1`; the old exported baseline resolves its MediaOut to internal `Template`/`Output`. Keep that distinction in mind when comparing serialized graphs. Existing experimental-layout clips remain supported; they are not automatically renamed by this source edit.

The most recent original-name reversal did **not** change placement or the word-sequencing algorithm. It is the next specific experiment to verify, not a proven fix.

## 8. Files to inspect first

Paths below are relative to the repository root.

| File | Role |
| --- | --- |
| `Resolve-Integration/autosubs-macro.setting` | Canonical macro, published Inspector controls, embedded animation/style callbacks. |
| `AutoSubs-App/src-tauri/resources/modules/caption_style.lua` | Shared caption handling, word sequence, compatibility, visibility/title metadata repairs. |
| `AutoSubs-App/src-tauri/resources/modules/autosubs_core.lua` | Bridge, export, subtitle placement, composition upgrades and startup scans. |
| `AutoSubs-App/scripts/setup-resolve-dev.js` | Generates launcher, embeds Lua, generates `.comp`, installs titles and diagnostic scripts. |
| `AutoSubs-App/src-tauri/resources/AutoSubs Caption Template.comp` | Generated composition resource. Edit its source/generator, not just this output. |
| `AutoSubs-App/src-tauri/resources/modules/caption_template_version.lua` | Current version marker; not a reliable identifier for every recent edit. |
| `AutoSubs-App/src-tauri/resources/modules/bootstrap.lua` | Module loading and Init result propagation. |
| `AutoSubs-App/src-tauri/resources/AutoSubs (Dev).lua` | Dev launcher template and startup status. |
| `AutoSubs-App/src-tauri/resources/modules/resolve_env.lua` | Resolve/Fusion object access in the restricted environment. |
| `AutoSubs-App/src-tauri/src/resolve_bridge.rs` | Rust side of mailbox transport. |
| `AutoSubs-App/src-tauri/resources/modules/caption_inspector_diagnostics.lua` | Read-only report plus separate targeted repair entry points. |
| `AutoSubs-App/src-tauri/resources/AutoSubs Inspector Diagnostic.lua` | One-shot diagnostic loader/report writer. |
| `AutoSubs-App/tests/caption_inspector_test.lua` | Lua parsing, helper syntax, sequencing, compatibility, visibility and metadata tests. |
| `Resolve-Integration/scripts/AutoSubs - Update Caption Template.lua` | Historical bin updater; not the recommended next step. |

## 9. Evidence and diagnostic scripts

Stable copies of the recent reports and exported composition are stored in:

```text
docs/handoff-evidence/2026-12-03/
```

These preserve evidence even if `%TEMP%` is cleared. The exported composition contains actual caption text/style/timing from the user’s project; treat it as local project data, not a generic public fixture.

Earlier original/backup composition extractions are in `AutoSubs-App/tests/inspector-reference/`. The `.bin` files are decompressed Resolve/Qt containers; the extracted `.comp` files are tool-table payloads, not necessarily standalone importable compositions. Some end with a NUL byte. Do not import these blindly.

Additional earlier export: `AutoSubs-App/tests/inspector-before.comp`.

Original resources remain available in Git (`HEAD:AutoSubs-App/src-tauri/resources/caption-bin.drb`) and locally:

- `caption-bin.drb.bak-before-import-20261201.drb`: original caption reference.
- `caption-bin.drb`: rebuilt December 1 caption, missing original title metadata in its stored composition.
- `caption-bin.drb.tmp.drb`: another intermediate rebuilt resource.

DRB files are ZIP archives. The media-pool XML holds hex `CompositionBA`, whose first four bytes precede zlib-compressed data. That decompressed container includes composition text and another compressed tool-table payload. Extraction was for comparison only; no DRB binary rewriting was used in the latest fixes.

Installed menu scripts and output:

| Script | Behavior | Report |
| --- | --- | --- |
| AutoSubs Inspector Diagnostic | Reads existing nodes/input attributes; exports first owned composition. Does not alter the timeline. | `%TEMP%\autosubs-inspector-diagnostic.txt` |
| AutoSubs Inspector Visibility | Applies published input visibility attributes and verifies readback. | `%TEMP%\autosubs-inspector-visibility.txt` |
| AutoSubs Inspector Restore | Restores missing TEMPLATE_ID only on owned caption comps. | `%TEMP%\autosubs-inspector-restore.txt` |

All diagnostic variants currently export the first owned composition to `%TEMP%\autosubs-inspector-current.comp`, overwriting the earlier diagnostic export. Check timestamps and save evidence before subsequent runs.

Other useful files:

```text
%LOCALAPPDATA%\com.autosubs\resolve-bridge\handshake-status.txt
%LOCALAPPDATA%\com.autosubs\resolve-bridge\caption-patch-status.txt
%LOCALAPPDATA%\com.autosubs\resolve-bridge\caption-placement-status.txt
%TEMP%\autosubs-resolve-launcher-status.txt
%LOCALAPPDATA%\com.autosubs\logs\logs\
```

Do not interpret `patched=18 errors=0`, `binding=true`, `matchAll=18`, `animated=true`, or `verified=18` as visible Inspector success. These only establish the specific operation counted. Earlier launcher `startup completed` was also misleading: bootstrap discarded Init’s result. It now propagates failure and reports when the resident loop returns.

## 10. Testing and verification limits

Latest local tests passed after restoring original node names:

- Source macro and generated composition parse.
- 50 embedded callbacks compile.
- Published controls point at the intended renderer.
- Original and experimental node layouts remain discoverable.
- The actual word-sequence helper yields `One` → `two` → `three` at the expected frames.
- Visibility repair uses runtime attributes, preserves timing, handles conditional controls, and detects silent rejection.
- Metadata repair preserves existing IDs and touches only missing title identity.
- Diagnostic exports/reporting do not import or delete compositions.
- Relevant `git diff --check` passed.

These are local tests with mocked Resolve objects. **They cannot prove Edit-page Inspector rendering.** Earlier assumptions passed mocked tests and failed in the live sandbox; do not repeat that overclaim.

With LuaJIT installed, from `AutoSubs-App`:

```powershell
luajit tests/caption_inspector_test.lua
```

LuaJIT is not currently on this machine’s PATH. Tests were instead executed in an isolated Python ctypes process using `D:\Davinci Resolve\lua5.1.dll` (`luaL_newstate`, `luaL_openlibs`, `luaL_loadfile`, `lua_pcall`). This does not control the running Resolve application. Never call arbitrary DLL functions against the live process.

## 11. Next steps for another AI

1. Read this document and inspect the working tree; do not discard uncommitted work.
2. Ask whether the **fresh-caption test after the latest original-name reversal** has been run. Do not confuse it with older clips or the prior metadata restore test.
3. If still empty, gather the fresh clip’s exported composition and compare against the original reference. Confirm node names, original `TEMPLATE_ID`, published inputs, and actual active composition. Do not assume version stamps identify it uniquely.
4. Treat the previous renaming, visibility, and metadata theories as unproven or insufficient. The original working arrangement is the reference, but this handoff does not establish a single proven root cause.
5. Prefer a controlled, isolated comparison over changing all existing clips. Preserve each clip’s text, timing, appearance, and location. Do not re-enable title insertion/movement on the main video track.
6. Once controls appear, verify persistence after selecting another clip and returning. The user previously saw a brief appearance that disappeared on reselection.
7. Then verify actual font/size/position editing, individual/all-caption style matching, conditional controls, and animation updates. Recheck one-word sequencing and safe placement.
8. Update this document with **observed results**, exact changed files, and any remaining uncertainty. Make explicit whether a test was mocked/local or performed in Resolve.

## 12. Acceptance criteria

- New captions appear on the intended separate track without shifting main-video edits.
- Exactly one word is visible at a time in word mode, advancing through the caption in order.
- Selecting a caption on the Edit page reliably shows AutoSubs controls, including after deselection/reselection.
- Styling changes affect the intended clip(s), including font, size, and position, without overwriting other captions’ words/timing.
- Segment mode hides controls that only apply to word animation.
- Disabling an animation and applying the update actually removes that animation.
- The local development workflow remains usable without creating a release EXE.

**At handoff: the first two are user-confirmed working in the established workflow; Inspector-related criteria remain unresolved or unverified.**
