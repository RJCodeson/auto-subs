-- Run the actual default-track selector without opening a Resolve project.
local file = assert(io.open('src-tauri/resources/modules/autosubs_core.lua', 'r'))
local source = file:read('*a'); file:close()
assert(loadstring(source))
local first = assert(source:find('local CAPTION_TRACK_NAME =', 1, true))
local last = assert(source:find('-- Check for existing clips', first, true))
local body = source:sub(first, last - 1)
local harness = [[
local function to_frames(seconds, rate) return seconds * rate end
]] .. body .. [[
local timeline = { tracks = { {name='Video 1', items={{GetStart=function() return 0 end, GetEnd=function() return 100 end}}} } }
function timeline:GetTrackCount() return #self.tracks end
function timeline:GetTrackName(_, index) return self.tracks[index].name end
function timeline:GetItemListInTrack(_, index) return self.tracks[index].items end
function timeline:AddTrack() self.tracks[#self.tracks+1]={name='Video '..(#self.tracks+1), items={}}; return true end
function timeline:SetTrackName(_, index, name) self.tracks[index].name=name; return true end
function timeline:DeleteTrack(_, index) table.remove(self.tracks,index) end
local captions = {{start=1, ['end']=2}}
local firstTrack, err=ensure_caption_track(timeline,captions,30,0)
assert(firstTrack==2 and not err and timeline.tracks[2].name=='AutoSubs Captions')
local reused=ensure_caption_track(timeline,captions,30,0)
assert(reused==2 and #timeline.tracks==2)
timeline.tracks[2].items={{GetStart=function() return 30 end, GetEnd=function() return 60 end}}
local secondTrack=ensure_caption_track(timeline,captions,30,0)
assert(secondTrack==3 and timeline.tracks[3].name=='AutoSubs Captions 2')
timeline.SetTrackName=function() return false end
timeline.tracks[3].items={{GetStart=function() return 30 end, GetEnd=function() return 60 end}}
local rejected, reason=ensure_caption_track(timeline,captions,30,0)
assert(rejected==nil and reason:find('could not verify',1,true))
assert(#timeline.tracks==3)
print('Caption track regression passed: create, reuse, overlap, naming failure')
]]
assert(loadstring(harness))()
