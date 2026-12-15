local tasks, shown, pending, saved = {}, {}, nil, {}
local process={template=function(s)return s end,
 runInSubProcess=function(fn) assert(not pending); pending=fn; return 15 end,
 isSubProcessDone=function()return not pending end}
local ui={scheduleIn=function(_,delay,f)table.insert(tasks,f)end,show=function(_,d)table.insert(shown,d)end,close=function(_,d)assert(table.remove(shown)==d)end}
local mods={logger={info=function()end,warn=function()end},["ffi/util"]=process,["ui/uimanager"]=ui,["socket"]={gettime=os.time},["gettext"]=function(s)return s end,["royalroad/constants"]={CACHE={},NETWORK={SCHEDULE_DELAY=0,YIELD_DELAY=0}}}
local function mock(name)return mods[name] or {new=function(_,x)return x end} end
local env=setmetatable({require=mock},{__index=_G})
assert(loadfile("plugins/royalroad.koplugin/royalroad/menu.lua","t",env))
local m=assert(loadfile("plugins/royalroad.koplugin/royalroad/downloader.lua","t",env))()
m.downloaded_stories={}
m.keepScreenAwake=function() end
m.allowScreenSleep=function() end
m.rate_limit_delay=1.5
m.use_epub=true
m.fetchPage=function(_,url)return url end
m.extractChapterTitle=function(_,s)return s end
m.extractChapterContent=m.extractChapterTitle
m.saveAsEPUB=function(_,id,title,author,chapters)table.insert(saved,{id,#chapters,chapters[1].title})end
local function step()table.remove(tasks,1)()end
local function finish()pending();pending=nil;step();step()end
local function queue(id)m:queueDownload(id,"Book "..id,"Author",{"first","second"})end
queue(1);step();assert(pending and #shown==0)
step()
m:showDownloadStatus();shown[1].buttons[1][1].callback()
assert(pending and #shown==0)
queue(2);queue(2);assert(#m._download_queue==1);shown={}
finish();step();finish()
assert(saved[1][2]==2 and saved[1][3]=="first" and m._download_active)
queue(3);shown={};step();step()
assert(m._active_story.fiction_id==2)
finish();step()
m:showDownloadStatus();shown[1].buttons[3][1].callback()
pending();pending=nil;step()
assert(saved[2][2]==1)
step();step();finish();step();finish()
assert(#saved==3 and saved[3][1]==3 and not m._download_active and not pending and #tasks==0)
print("Background queue, polling, duplicate prevention, status and cancellation passed")
mods.logger={info=function()end,warn=function()end}
mods["royalroad/urls"]={chapterKey=function(u)return u end}
local update=assert(loadfile("plugins/royalroad.koplugin/royalroad/updater.lua","t",env))()
for k,v in pairs(update)do m[k]=v end
local function reset()
    m.downloaded_stories[88]={title="Test",epub_path="tests/test.lua",chapter_urls={"one"},queued_chapter_urls={"one","two","three"},cover_url="fake"}
    shown={}
end
m.extractChaptersFromEPUB=function()return {{title="one"}}end
m.fetchImage=function()end
m.saveSettingsDebounced=function()end
m._invalidateCoverCache=function()end
local writes=0
m.saveAsEPUB=function(self,id,title,author,chapters,cover,urls)
    writes=writes+1
    assert(#chapters==#urls)
    self.downloaded_stories[id].chapter_urls=urls
    return true
end
reset();m:resumeDownload(88);step()
assert(pending and #shown==0 and m._active_story.total_chapters==2)
m:showDownloadStatus();shown[1].buttons[1][1].callback()
finish();assert(pending and #shown==0)
finish();assert(writes==1 and not m._download_active and not m.downloaded_stories[88].queued_chapter_urls)
reset();m:resumeDownload(88);step();finish()
m:showDownloadStatus();shown[1].buttons[3][1].callback()
pending();pending=nil;step()
assert(writes==1 and not m._download_active and #m.downloaded_stories[88].chapter_urls==1)
reset();m.fetchPage=function(_,url)if url~="three" then return url end end
m:resumeDownload(88);step();finish();pending();pending=nil;step()
assert(writes==2 and #m.downloaded_stories[88].chapter_urls==2 and #m.downloaded_stories[88].queued_chapter_urls==3)
print("Resume without overlay, progress, completed merge, cancellation and partial failure passed")
shown={}
local function tap(n)shown[#shown].buttons[n][1].callback()end
local function waiting(n)return {story_title="Story "..n,chapter_urls={"a","b"}}end
local a,b,c=waiting(1),waiting(2),waiting(3)
m._download_active=true
m._active_story={story_title="Current",chapters_data={"a"},total_chapters=3,failed_chapters=0}
m._download_queue={a,b,c}
m:showDownloadStatus()
assert(shown[1].title:find("3 waiting") and shown[1].title:find("1 / 3"))
assert(shown[1].buttons[8][1].text:find("Story 3"))
tap(8);tap(1)
assert(m._download_queue[1]==c and m._download_queue[2]==a)
tap(7);tap(2)
assert(#m._download_queue==2 and m._download_queue[2]==b)
tap(6);table.remove(m._download_queue,1);tap(2)
assert(#m._download_queue==1 and m._download_queue[1]==b)
tap(2);assert(shown[1].title:find("1 waiting"))
tap(1);assert(#shown==0)
print("Full queue, reorder, removal, stale tap and refresh passed")

-- Exercise range entry separately from network and archive handling.
local inputs={}
function inputs:new(d) return setmetatable(d,{__index=self}) end
function inputs:onShowKeyboard() self.visible=true end
function inputs:onCloseKeyboard() self.visible=false end
function inputs:isKeyboardVisible() return self.visible end
function inputs:getInputText() return self.input end
mods["ui/widget/inputdialog"]=inputs
function ui:setDirty() end
local selector=assert(loadfile("plugins/royalroad.koplugin/royalroad/downloader.lua","t",env))()
local jobs={}
function selector:queueDownload(id,title,author,urls,cover,url,partial)
    jobs[#jobs+1]={urls=urls,partial=partial,cover=cover}
end
local function openRange()
    selector:showChapterRangeDialog("1",string.rep("Long title ",90),"Author",{"a","b","c","d"},"cover","url",4)
    local d=shown[#shown]
    assert(d.visible and d.input=="1-4" and d.input_type=="number" and #d.title<80)
    return d,d.buttons[1]
end
local d,buttons=openRange()
d.input="2-3"
buttons[2].callback()
assert(not d.visible and d.input=="2-3")
buttons[2].callback()
assert(d.visible and d.input=="2-3")
d.enter_callback()
assert(not d.visible and #jobs==0 and shown[#shown]==d)
buttons[1].callback()
assert(#shown==0 and #jobs==0)
for _,case in ipairs({{"2-3","bc",4},{"2","cd"},{"1-4","abcd"},{"2 – 3","bc",4}}) do
    d,buttons=openRange()
    for _,bad in ipairs({"","1-","0","4-2","1-5","0-1","abc"}) do
        d.input=bad
        buttons[3].callback()
        assert(shown[#shown].timeout==3)
        table.remove(shown)
        assert(shown[#shown]==d and d.input==bad)
    end
    d.input=case[1]
    buttons[3].callback()
    assert(table.remove(shown).timeout==1)
    step()
    local job=jobs[#jobs]
    assert(table.concat(job.urls)==case[2] and job.partial==case[3] and job.cover=="cover")
end
assert(#jobs==4 and #shown==0)
print("Range picker keyboard, Enter, cancel, validation, range, latest and all chapters passed")
