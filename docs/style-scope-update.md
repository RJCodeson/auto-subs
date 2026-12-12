# Caption style scope update

The user confirmed the staged Edit-title placement, Edit-page Inspector, and
one-word text sequence work together. Preserve these as the working baseline.
Do not switch back to media-pool placement or replace existing compositions as
part of styling. Backtrack any future change that regresses these behaviors.

The desktop Output settings > Apply style action now uses Resolve's selected
timeline item (matched by unique ID), not the playhead. Exactly one matching
caption is required for copying live style, selected-caption scope, or track
scope. Ambiguous selections fail before applying style.

Scopes: selected caption; matching transcript captions on its track; or all
matching transcript captions across the timeline. Unrelated transcript captions
and ordinary footage are excluded. Select the source caption in Resolve before
using Copy selected style. Use app preset uses the selected app preset instead.

The visual style is captured once before updates. Animation-level/mode/duration
and fade/pop/slide toggles are filtered out of this appearance-only operation.
Text and word-timing inputs remain excluded. Corrected the Lua pattern guarding
Follower WordSizeX/Y and LineSizeX/Y channels (Lua patterns have no `|` alternation).

This update changes the desktop Apply style workflow. The older embedded
Inspector MatchStyle buttons remain a separate existing implementation; their
behavior is not redefined by this change. No template version bump or composition
upgrade is required. No compiled app release was produced.

Verified locally with style_scope_test.lua, title_placement_test.lua and
caption_inspector_test.lua using Resolve's Lua runtime. Live style copying still
requires a user check in Resolve. The tests do not prove live UI rendering.

## Inspector Settings copying (2026-12-03)

Desktop Copy selected style uses TimelineItem.CopyAttributes, the native Edit
page Paste Attributes API, once for the entire scoped target list. The source
and duplicate item IDs are excluded. Selected/track/all scope remains shared with
the Text+ copier. Preset application is unchanged.

Enabled options: position, rotationAngle, anchorPoint, pitch, yaw,
allZoomAttributes, allCropAttributes, allFlipAttributes, opacity, compositionMode.
Fusion effects, plugins, grades, audio, retiming, ripple and broad copy-all
categories are disabled. This replaces the SetProperty approach; lens correction
and resize-filter properties are no longer copied. The native API maintains
attribute keyframe timing by default; it does not stretch it to caption length.
Text+ fonts, shading, etc. still use the existing appearance copier.

Missing API or false/throwing native results stop the operation with an explicit
error (a failed native batch may have partially applied). No fallback property
writer, clipboard manipulation, or UI automation is used. Run AutoSubs (Dev)
again to reload the local modules. Mocked Lua tests validate scope, native-call
batching and option exclusions; live Resolve behavior still needs a user check.
