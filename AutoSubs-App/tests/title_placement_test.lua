-- Exercise the actual placement helper against a timeline that ripples on
-- insertion inside the edit. No Resolve project is opened or modified.
local file = assert(io.open('src-tauri/resources/modules/autosubs_core.lua', 'r'))
local source = file:read('*a'); file:close()
assert(loadstring(source))
local first = assert(source:find('local function edit_title_timecode', 1, true))
local last = assert(source:find('-- Applies subtitle text', first, true))
local body = source:sub(first, last - 1)
local harness = [[
local timecode = { timecode_from_frame_auto = function(frame) return frame end }
local CAPTION_TEMPLATE_VERSION = 'test'
local caption_style = {
  find_autosubs_tool = function(c) return c.tool end,
  has_inspector_controls = function(t) return t ~= nil end,
}
local function is_live_item(i) return i and i:GetStart() ~= nil end
]] .. body .. [[
local footage = {start=100, finish=500}
function footage:GetStart() return self.start end
function footage:GetEnd() return self.finish end
local timeline = {head=100, inserts=0, locks={false, false}, names={'Video 1', 'AutoSubs Captions'}}
function timeline:GetTrackCount(kind) return kind == 'video' and 2 or 0 end
function timeline:GetItemListInTrack(kind, track) return track == 1 and {footage} or {} end
function timeline:GetIsTrackLocked(kind, track) return self.locks[track] end
function timeline:SetTrackLock(kind, track, locked) self.locks[track]=locked; return true end
function timeline:GetCurrentTimecode() return self.head end
function timeline:GetSetting() return '0' end
function timeline:SetCurrentTimecode(n) self.head=n; return true end
function timeline:GetEndFrame() return 500 end
function timeline:InsertFusionTitleIntoTimeline()
  assert(self.head > 500, 'title was inserted inside the edit')
  assert(self.locks[1], 'main video track was not protected')
  self.inserts=self.inserts+1
  local item={start=self.head, duration=120, right=1000, track=self.forceWrongTrack and 1 or 2}
  function item:GetStart() return self.start end
  function item:GetDuration() return self.duration end
  function item:GetRightOffset() return self.right end
  function item:SetRightOffset(n, subframe, linked)
    assert(linked == false)
    self.duration=self.duration+self.right-n; self.right=n; return true
  end
  function item:GetPosition() return {trackIndex=self.track} end
  local tool={SetData=function() end}
  local comp={tool=tool, SetData=function() end}
  function item:GetFusionCompByIndex() return comp end
  return item
end
function timeline:MoveItems(items, position, linked)
  assert(linked == false)
  items[1].start=position.startFrame; items[1].track=position.trackIndex
  return true
end
function timeline:DeleteClips() return true end
local items, err=place_edit_title_clips(timeline, {
  {recordFrame=110, trackIndex=2, durationFrames=20},
  {recordFrame=130, trackIndex=2, durationFrames=40},
}, 'AutoSubs Caption', 30)
assert(items, err)
assert(#items==2 and items[1].duration==20 and items[2].duration==40)
assert(items[1].start==110 and items[2].start==130)
assert(footage.start==100 and footage.finish==500 and timeline.head==100)
assert(timeline.locks[1] == false and timeline.locks[2] == false)
timeline.forceWrongTrack=true
local rejected, reason=place_edit_title_clips(timeline, {
  {recordFrame=110, trackIndex=2, durationFrames=20},
}, 'AutoSubs Caption', 30)
assert(rejected==nil and reason:find('outside the caption track', 1, true))
assert(timeline.locks[1] == false and footage.start==100 and timeline.head==100)
print('Title placement regression passed: Inspector host retained, existing edit unchanged')
]]
assert(loadstring(harness))()
