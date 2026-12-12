-- Exercise the real batch handler. Selection is deliberately away from the playhead.
local f = assert(io.open('src-tauri/resources/modules/autosubs_core.lua'))
local src = f:read('*a'); f:close()
assert(loadstring(src))
local start = assert(src:find('function BatchApplyStyle(req)', 1, true))
local finish = assert(src:find('-- Which video track holds this item.', start, true))
local timeline = {}
local selected = {}
function timeline:GetSelectedClips() return selected end
function timeline:GetCurrentTimecode() error('must use selection, not playhead') end
local matches, writes, attributeTargets = {}, {}, {}
for i=1,3 do
  local item = {GetUniqueId=function() return 'clip'..i end}
  matches[i] = {timelineItem=item, trackIndex=i==3 and 2 or 1,
    comp={id=i}, styleTool={}, isAnimated=true}
end
local env = setmetatable({
  refresh_project=function() end,
  project={GetCurrentTimeline=function() return timeline end},
  load_subtitle_data=function() return {segments={{}}, speakers={}} end,
  build_speaker_index_by_id=function() return {} end,
  get_transcript_id=function() return 'transcript' end,
  find_subtitle_clips=function() return matches, {scanned=3, failed=0, migrated=0} end,
  make_error=function(message, detail) return {error=message, detail=detail} end,
  get_speaker_from_id=function() end,
  caption_style={
    appearance_settings=function(s) return s end,
    read=function() return {Font='Chosen'} end,
    read_textplus_style=function(c) return {source=c.id} end,
    copy_clip_attributes=function(item,targets)
      assert(item:GetUniqueId()=='clip2'); attributeTargets=targets; return {}
    end,
    with_speaker=function(s) return s or {} end,
    write=function(c) writes[#writes+1]=c.id end,
    write_changed=function(c) writes[#writes+1]=c.id; return 1 end,
    write_textplus_style=function(c,s) assert(s.source==2); return 1 end,
  },
}, {__index=_G})
local chunk=assert(loadstring(src:sub(start,finish-1))); setfenv(chunk,env); chunk()
selected={{GetUniqueId=function() return 'clip2' end}} -- different proxy, same ID
local result=env.BatchApplyStyle({scope='current', source='current'})
assert(result.updated==1 and #writes==1 and writes[1]==2)
assert(#attributeTargets==1 and attributeTargets[1]==matches[2].timelineItem)
writes={}; result=env.BatchApplyStyle({scope='track', source='current'})
assert(result.updated==2 and writes[1]==1 and writes[2]==2)
assert(#attributeTargets==2 and attributeTargets[1]==matches[1].timelineItem)
writes={}; result=env.BatchApplyStyle({scope='all', source='current'})
assert(result.updated==3 and #writes==3)
assert(#attributeTargets==3)
selected={}; writes={}; result=env.BatchApplyStyle({scope='current', source='current'})
assert(result.error and #writes==0)
selected={matches[1].timelineItem,matches[2].timelineItem}
assert(env.BatchApplyStyle({scope='current',source='current'}).error)
selected={{GetUniqueId=function() return 'footage' end}}
assert(env.BatchApplyStyle({scope='current',source='current'}).error)
selected={}; writes={}
assert(env.BatchApplyStyle({scope='all',source='preset',presetSettings={Font='Preset'}}).updated==3)

local style=dofile('src-tauri/resources/modules/caption_style.lua')
local appearance=style.appearance_settings({Font='Chosen',AnimationLevel=0,PopInEnabled=0})
assert(appearance.Font=='Chosen' and appearance.AnimationLevel==nil and appearance.PopInEnabled==nil)
local values={Font='Test',Size=0.1,Center={0.5,0.2},Text='private words',StyledText='private',WordSizeX=1.3,WordSizeY=1.3,LineSizeX=1,LineSizeY=1,Delay=7}
local tool={}
function tool:GetInputList() local t={} for k in pairs(values) do t[k]={} end return t end
function tool:GetInput(k) return values[k] end
local comp={FindTool=function(_,name) return name=='Follower1' and tool or nil end,FindToolByID=function() return tool end}
local snapshot=style.read_textplus_style(comp)
assert(snapshot.template.Font=='Test' and snapshot.template.Size==0.1)
assert(snapshot.template.Text==nil and snapshot.template.StyledText==nil)
assert(snapshot.follower.WordSizeX==nil and snapshot.follower.WordSizeY==nil)
assert(snapshot.follower.LineSizeX==nil and snapshot.follower.Delay==nil)

-- Resolve can reject an individual Text+ write when an input is connected or
-- absent in that title version. That must not abort the rest of the copy.
local targetTemplate, targetFollower = {}, {}
function targetTemplate:GetInputList() return {supported={}, unsupported={}} end
function targetFollower:GetInputList() return {followerStyle={}} end
function targetTemplate:SetInput(name, value)
  if name == 'unsupported' then error('connected input') end
  return true
end
function targetFollower:SetInput(name, value) return true end
local targetComp={
  FindTool=function(_,name) return name=='Follower1' and targetFollower or nil end,
  FindToolByID=function() return targetTemplate end,
}
local copied=style.write_textplus_style(targetComp,
  {template={supported=1, unsupported=2}, follower={followerStyle=3}})
assert(copied==2)
print('Style scope and animation-channel protection tests passed')

-- Native Paste Attributes must receive the scoped batch once, excluding the
-- source and duplicate proxies, with destructive attribute categories disabled.
local calls=0
local clip={GetUniqueId=function() return 'source' end}
local a={GetUniqueId=function() return 'a' end}
local b={GetUniqueId=function() return 'b' end}
local duplicate={GetUniqueId=function() return 'a' end}
function clip:CopyAttributes(targets,options)
  calls=calls+1
  assert(#targets==2 and targets[1]==a and targets[2]==b)
  local allowed={position=true,rotationAngle=true,anchorPoint=true,pitch=true,yaw=true,
    allZoomAttributes=true,allCropAttributes=true,allFlipAttributes=true,
    opacity=true,compositionMode=true}
  for k,v in pairs(options) do if v then assert(allowed[k],k) end end
  for k in pairs(allowed) do assert(options[k]==true,k) end
  assert(options.fusionEffects==false and options.retimeEffect==false)
  assert(options.rippleSequence==false and options.allVideoAttributes==false)
  return true
end
local ids,err=style.copy_clip_attributes(clip,{clip,a,b,duplicate})
assert(ids.a and ids.b and not ids.source and err==nil and calls==1)
assert(next(style.copy_clip_attributes(clip,{clip}))==nil and calls==1)
style.copy_clip_attributes(clip,{a,b}); assert(calls==2)
function clip:CopyAttributes() return false end
ids,err=style.copy_clip_attributes(clip,{a}); assert(ids==nil and err)
function clip:CopyAttributes() error('unavailable') end
ids,err=style.copy_clip_attributes(clip,{a}); assert(ids==nil and err)
clip.CopyAttributes=nil
ids,err=style.copy_clip_attributes(clip,{a}); assert(ids==nil and err)
print('Native Paste Attributes batching, scope, exclusions, repeated calls and failures passed')
