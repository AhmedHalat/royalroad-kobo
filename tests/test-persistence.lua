package.path=arg[1].."/?.lua;"..package.path
local json=require("json")
local qpath=arg[2].."/queue.json"
local tasks,shown,history,saved={},{},{},{}
local ui={scheduleIn=function(_,_,fn)table.insert(tasks,fn)end,show=function(_,d)shown=d end,close=function()shown=nil end}
local network={runWhenOnline=function(_,cb)cb()end}
local mods={["ui/uimanager"]=ui,["ui/network/manager"]=network,["socket"]={gettime=os.time},json=json,
 ["ffi/util"]={template=function(s)return s end},gettext=function(s)return s end,
 ["royalroad/constants"]={CACHE={},NETWORK={SCHEDULE_DELAY=0,YIELD_DELAY=0}}}
local env=setmetatable({require=function(n)return mods[n] or {new=function(_,v)return v end} end},{__index=_G})
local failed=false
local function instance()
 local m=assert(loadfile("plugins/royalroad.koplugin/royalroad/downloader.lua","t",env))()
 m._queuePath=qpath;m.downloaded_stories={};m.use_epub=true;m.rate_limit_delay=1
 m.keepScreenAwake=function()end;m.allowScreenSleep=function()end
 m.fetchChapterAsync=function(_,url,cb)
    table.insert(history,url)
    table.insert(tasks,function() if failed then cb(nil) else cb(url) end end)
 end
 m.extractChapterContent=function(_,s)return "<p>"..s.."\n</p>"end
 m.extractChapterTitle=function(_,s)return s end
 m.saveAsEPUB=function(_,id,title,author,chapters,cover)
   assert(#chapters==2 and chapters[1].content:find("one"))
   if id=="10" then assert(cover.data=="raw\0image") end
   table.insert(saved,id);return true
 end
 return m
end
local function step()table.remove(tasks,1)()end
local function drain()for i=1,50 do if #tasks==0 then return end;step() end;error("stuck") end
local function tap(n)shown.buttons[n][1].callback()end
local m=instance()
m:queueDownload("10","A","B",{"one","two"},{data="raw\0image"})
m:queueDownload("11","C","D",{"one B","two B"})
step();m:showDownloadStatus();tap(5);step()
assert(not m._download_active and #m._download_queue==2)
assert(#history==1)
local f=assert(io.open(qpath..".10.chapters","a"));f:write('{"url":');f:close()
m=instance();m:showDownloadStatus();assert(#m._download_queue==2)
tap(3);drain()
assert(table.concat(history,",")=="one,two,one B,two B",table.concat(history,","))
assert(table.concat(saved,",")=="10,11")
m=instance();m:showDownloadStatus();assert(#m._download_queue==0)
m:queueDownload("12","D","E",{"one C","two C"})
step();step();tasks={}
m=instance();m:showDownloadStatus();tap(3);failed=true;drain()
assert(#saved==2 and m._download_queue[1].paused)
failed=false;m:showDownloadStatus();tap(3);drain()
assert(saved[3]=="12" and history[5]=="one C" and history[6]=="two C" and history[7]=="two C")
print("Pause all, restart, incomplete write recovery, original cover, retry and cleanup passed")
