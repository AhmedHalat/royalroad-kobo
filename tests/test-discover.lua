local stack,called,settings={},nil,{}
local function top() return stack[#stack] end
local m; m={extend=function(_,s)return s end,new=function(_,x)x.page=1;x.page_num=1;return setmetatable(x,{__index=m}) end}
function m:onGotoPage(p) self.page=p end
function m:show(d)
    local pos=#stack+1
    while pos>1 and stack[pos-1].modal and not d.modal do pos=pos-1 end
    table.insert(stack,pos,d)
end
function m:close(d)assert(d==top());table.remove(stack)end
function m:nextTick(fn)fn()end
function m:scheduleIn(delay,fn)fn()end
function m:runWhenOnline(fn)fn()end
function m:open()return self end
function m:getSettingsDir()return "/tmp" end
function m:readSetting(k,def)return settings[k] or def end
function m:saveSetting(k,v)settings[k]=v end
function m:flush()end
function m.htmlEntitiesToUtf8(v)return (v:gsub("&amp;","&"))end
function m:getHeight()return 1200 end
function m:renderImageData()return true end
function m:addWidget(w)self.pic=w end
function m:getAddedWidgetAvailableWidth()return 800 end
function m:warn(e)error(e)end
function m:extend(s) return setmetatable(s,{__index=self}) end
function m:new(x)
    x=x or {}
    setmetatable(x,{__index=self})
    if x.items_per_page then
        x.page=1; x.page_num=math.ceil(#x.item_table/x.items_per_page); x.item_group={clear=function(t)for i=#t,1,-1 do t[i]=nil end end}
        x.inner_dimen={w=900};x.perpage=x.items_per_page
        x.page_info=m;x.return_button=m;x.content_group=m
        x:updateItems()
    elseif x.story then x:init() end
    return x
end
function m:getWidth()return 900 end
function m:getSize()return self.dimen or {w=96,h=26} end
function m:getFace(name,size)return size end
function m:scaleBySize(x)return x end
function m:resetLayout()end
function m:_recalculateDimen()self.available_height=1050 end
function m:updatePageInfo()end
function m:mergeTitleBarIntoLayout()end
function m:setDirty()end
function m:isOnline()return true end
function m:onCloseWidget()end
function m:onGotoPage(p) self.page=p;if self.items_per_page then self:updateItems() end end

function m:isWidgetShown() return false end
function m:getScrollbarWidth()return 18 end
function m:getButtonById(id)
 for _,b in ipairs(self.buttons[1])do
  if b.id==id then b.setText=function(self,text)self.text=text end;return b end
 end
end
m.screen=m
local dir=arg[1]:match("(.*/)")
package.path="tests/vendor/?.lua;"..package.path
local json=require("json")
local function identity(s)return s end
m.template=identity
m.urlEncode=identity
local modules={json=json,gettext=identity,["royalroad/constants"]=dofile(dir.."constants.lua")}

local env=setmetatable({G_reader_settings=m,require=function(k)return modules[k] or m end},{__index=_G})
local function load(name)return assert(loadfile(name,"t",env))()end
local rr=load(arg[1])
rr.queueCover=load("plugins/royalroad.koplugin/royalroad/downloader.lua").queueCover
modules["royalroad/sorting"]=load(dir.."sorting.lua")
for k,v in pairs(load("plugins/royalroad.koplugin/royalroad/search_ui.lua")) do rr[k]=v end
modules["royalroad/urls"]=load(dir.."urls.lua")
modules.rrshelfui=load("plugins/koboshelf.koplugin/rrshelfui.lua")
modules.rrcovers=load("plugins/koboshelf.koplugin/rrcovers.lua")
modules.rrhome=load("plugins/koboshelf.koplugin/rrhome.lua")
modules.rrlibrary=load("plugins/koboshelf.koplugin/rrlibrary.lua")
local p=load("plugins/koboshelf.koplugin/main.lua")
local sample=[[<div class="fiction-list-item"><h2><a href="/fiction/42/star">Stars &amp; Dust</a></h2>
<a href="/profile/242/w">J. Rivers</a><div class="description"><p>A moon rises.</p></div><span class="label">ONGOING</span><a class="fiction-tag">Fantasy</a><a class="fiction-tag">Magic</a><span data-score="4.6"></span>1,250 Chapters</div>
<div class="fiction-list-item"><h2><a href="/fiction/43/j">Moon</a></h2><a class="fiction-tag">Magic</a><a href="/fiction/43/j/chapter/9">Chapter 9</a></div>]]
function rr:fetchPage(url)
 called=url
 if url:find("page=2") then return sample..'<h2><a href="/fiction/44/a">Third</a></h2>' end
 if url:find("/chapter/") then return '<div class="chapter-content"><p>Preview text.</p></div>' end
 if url:find("/fiction/42") then return '<div class="description"><p>First paragraph.</p><div>'..string.rep("Long story. ",100)..'</div><p>Last paragraph.</p></div><a class="fiction-tag">Third tag</a><script>window.chapters = [{"title":"The Beginning","url":"/fiction/42/star/chapter/100/the-beginning"},{"title":"Another","url":"/fiction/42/star/chapter/101/another"}];</script>' end
 if url:find("page=3") then return '<h2><a href="/fiction/100/another">Another</a></h2>' end
 if url:find("/fiction/") then return '<meta property="og:image" content="https://www.royalroadcdn.com/test.jpg"><div class="description">Synopsis</div>' end
 return sample
end
function rr:fetchChapterAsync(url,cb)cb('<meta property="books:author" content="M. Woods"><div class="description">A long night.</div>')end
function rr:fetchImage()return "mock" end
function rr:processFiction(id)called=id end
function rr:showDownloadStatus()called="status" end
function rr:_loadQueue() self._download_queue={} end
rr.downloaded_stories={}
p.ui={royalroad=rr}
local tick
local schedule=m.scheduleIn
function m:scheduleIn(delay,fn) tick=fn end
function m:isWidgetShown(d) return d==p.home end
function m:getNthTopWidget() return top() end
function m:free() end
local fill=rr.fetchChapterAsync
local requests=0
function rr:fetchChapterAsync(url,cb)
    assert(url:find("rising%-stars"));requests=requests+1;cb(sample)
end
p:init()
m.scheduleIn=schedule
local function refreshHome()
    m.scheduleIn=function(_,delay,fn) tick=fn end
    tick()
    m.scheduleIn=schedule
end
local function homeRow(name)
    assert(top()==p.home)
    for index,widget in ipairs(top()[1][1]) do
        if widget.buttons and widget.buttons[1][1].text:find(name,1,true) then
            return widget.buttons[1],index
        end
    end
end
local function homeButton(name,col)
    local buttons=assert(homeRow(name))
    buttons[col].callback()
end
local function homeTiles(name)
    local _,index=homeRow(name)
    return top()[1][1][index+1][1]
end
local function rules()
    local count=0
    for _,widget in ipairs(top()[1][1]) do
        if widget.style=="solid" then
            assert(widget.dimen.h>=2 and widget.dimen.w==m:getWidth())
            count=count+1
        end
    end
    return count
end
assert(top().covers_fullscreen and #p.recent==0 and requests==0)
local online=m.isOnline
function m:isOnline() return false end
assert(not homeRow("Your books") and homeRow("Rising Stars") and rules()==4)
rr.downloaded_stories={
    ["91"]={epub_path="local.epub",title="Local",last_update=12},
    ["92"]={epub_path="second.epub",title="Second",last_update=14},
    ["93"]={epub_path="missing.epub",title="Missing",missing=true},
}
p.saved["91"]={id="91",title="Local"}
p.saved["94"]={id="94",title="Saved"}
p.home.changed=true
refreshHome()
assert(rules()==5 and homeRow("Your books")[2].text:find("Library"))
local personal=homeTiles("Your books")
assert(#personal==3 and #p.recent==0)
local function tileTitle(tile) return tile[1][1][3].text end
assert(tileTitle(personal[1])=="Second" and tileTitle(personal[2])=="Local" and tileTitle(personal[3])=="Saved")
rr.downloaded_stories={}
p.home.changed=true
refreshHome()
assert(#homeTiles("Your books")==2 and homeRow("Your books")[2].text:find("Saved"))
p.saved["91"]=nil;p.saved["94"]=nil
p.home.changed=true
refreshHome()
assert(not homeRow("Your books"))
print("Visible horizontal rules, local library and saved fallbacks, deduplication and empty shelf removal passed")
refreshHome();assert(requests==0)
m.isOnline=online
rr._download_active=true
rr._active_story={chapters_data={"one"},total_chapters=5}
refreshHome()
assert(requests==0 and p.home.status:find("1 / 5",1,true))
local frame=p.home[1]
rr._active_story.chapters_data[2]="two"
refreshHome()
assert(p.home[1]==frame and p.home.progress.text:find("2 / 5",1,true))
rr._active_story=nil;rr._download_active=false
refreshHome();refreshHome()
assert(requests==1 and #p.home.rising==2)
rr.fetchChapterAsync=fill
local function tap(i,j)top().buttons[i][j or 1].callback()end
local function pick(i)top():onMenuSelect(top().item_table[i])end
homeButton("Light",2);pick(3);tap(2);assert(settings.rr_new_format=="kepub");m:close(top())
homeButton("Light",2);pick(3);tap(1);assert(settings.rr_new_format=="epub");m:close(top())
homeTiles("Rising Stars")[1]:onOpenStory()
assert(#settings.recent==1 and settings.recent[1].id=="42")
top():onBack();refreshHome()
homeTiles("Your books")[1]:onOpenStory()
top():onBack();assert(#settings.recent==1)
homeButton("Your books",2);assert(top().title=="Recently viewed");top():onReturn()
for id=1,14 do
    modules.rrhome.record(p,{id=tostring(id),job={}}, {title="Book "..id,chapters={"private"},tags={}})
end
assert(#settings.recent==12 and settings.recent[1].id=="14" and settings.recent[12].id=="3")
assert(not settings.recent[1].job and not settings.recent[1].chapters)
homeButton("Light",2);pick(5)
local clear=top();m:close(clear);clear.ok_callback();refreshHome()
assert(#settings.recent==0 and #p.recent==0)
homeButton("Rising Stars",1);assert(p.list.title=="Rising Stars" and #p.list.books==2);top():onReturn()
print("Full-screen home, background Rising Stars, progress, recent tiles and deduplication passed")
for i,slug in ipairs({"rising-stars","best-rated","weekly-popular","latest-updates","complete"})do
 homeButton("Rising Stars",2);tap(i);assert(called=="https://www.royalroad.com/fictions/"..slug)
 assert(#p.list.books==2 and p.list.books[1].title=="Stars & Dust")
 assert(p.list.books[1].chapters==1250 and p.list.books[1].rating==4.6)
 if i<5 then top():onReturn()end
end
local function bar(i)
    local rows=top().item_group[1].buttons
    rows[#rows][i].callback()
end
local function searchBar(i)top().item_group[1].buttons[1][i].callback()end
assert(top().item_group[3].story.author=="J. Rivers")
assert(top().item_group[3].story.synopsis=="A moon rises.")
assert(top().item_group[3].dimen.h>200)
local function body()return top()[1][1][3][1][2] end
local function header(n)top()[1][1][1].buttons[1][n].callback()end
local function footer(n)top().footer.buttons[1][n].callback()end
local original=top()
original.item_group[3]:onTapSelect()
assert(top().covers_fullscreen and body()[4].text:find("Third tag"))
assert(#body()[10].text>1000 and body()[10].text:find("Last paragraph"))
local detailPage=top()
footer(2);assert(top()~=detailPage,"Chapter list hidden behind details");assert(#top().item_table==2 and top().item_table[1].text:find("The Beginning"))
pick(1);assert(top().text:find("Preview text"));m:close(top());top():onReturn();assert(top()==detailPage)
header(1);assert(top()==original)
bar(1);pick(9);pick(1);assert(#top().item_table==1)
bar(1);pick(9);pick(1);assert(top().item_table[1].text:find("Moon"))
bar(1);pick(2);bar(1);pick(3);pick(4);pick(1)
assert(#top().item_table==1)
bar(1);pick(8);pick(2);assert(p.filters.rating==0)
bar(1);pick(9);assert(p.filters.rating==3)
rr.downloaded_stories["42"]={}
bar(1);pick(5);pick(1);assert(not p:matches(p.list.books[1]))
if top().timeout then m:close(top()) end
rr.downloaded_stories["42"]=nil
bar(1);pick(5);pick(1)
bar(3);assert(#p.list.books==3 and p.filters.rating==3)
bar(1);pick(2)
for i=50,60 do table.insert(p.list.books,{id=tostring(i),title="Extra "..i,tags={}})end
m:close(top());p:results();top():onGotoPage(3);bar(3)
assert(top().page==3 and #p.list.books==15)
local function nav(i)
    assert(#top().nav.buttons[1]==5 and top().nav==top().item_group[#top().item_group])
    top().nav.buttons[1][i].callback()
end
function m:onShowKeyboard()end
function m:getInputText()return "Stars" end
function m:showLightDialog()called="light" end
function m.attributes(path) if path=="Ocean.epub" then return "file" end end
function m:canOpenLink()return false end
function rr:saveSettings() end
function rr:resumePartialDownload(id)called="resume"..id end
function rr:deleteAndRedownload(id)called="again"..id end
function rr:deleteStoryCompletely(id)called="delete"..id end
function rr:removeFromTracking(id)called="untrack"..id end
function rr:clearNewBadges(ids)for id in pairs(ids) do self.downloaded_stories[id].unread_new_count=nil end end
function rr:_computeStoryUpdate(id,story)return {fiction_id=id,title=story.title,current_urls={"url"},new_chapters=1} end
function rr:updateStory(id,urls)called="update"..id..urls[1] end
function rr:_loadQueue()self._download_queue=self._download_queue or {} end
local depth=#stack
nav(3);assert(p.list.tab=="Saved" and #p.list.books==0)
nav(4);assert(p.list.tab=="Library" and #p.list.books==0)
function rr:_extractCoverFromEPUB(path) if path=="Ocean.epub" then return {data="cover"} end end
rr.downloaded_stories["76"]={title="Ocean",epub_path="Ocean.epub",chapter_urls={"1","2"},partial_of=9,unread_new_count=2}
nav(4);assert(p.list.books[1].tags[1]:find("2 of 9") and p.list.books[1].tags[2]=="+2 new")
assert(top().item_group[3].hasCover)
local function choose(label)
    for i,row in ipairs(top().item_table) do if row.text==label then return pick(i) end end
    error("Missing action "..label)
end
local function primary(label) assert(top().covers_fullscreen and top().footer.buttons[1][1].text==label) end
for _,b in ipairs(top().item_group[1].buttons[1]) do assert(b.text~="Manage") end
bar(2);tap(1,3);assert(#p.list.books==0 and p.list.filtered)
bar(2);tap(1,1);assert(#p.list.books==1)
bar(3);choose("Most chapters");assert(p.librarySort=="chapters")
bar(4);assert(top().title=="Library tools");top():onReturn()
pick(1);primary("Resume");footer(1);assert(called=="resume76")
pick(1);footer(3);choose("Exclude from updates");assert(rr.downloaded_stories["76"].excluded)
pick(1);footer(3);choose("Include in updates");assert(not rr.downloaded_stories["76"].excluded)
rr.downloaded_stories["76"].partial_of=nil
pick(1);primary("Check updates");footer(1);assert(top().title=="Available updates")
pick(1);assert(called=="update76url");header(1)
pick(1);footer(3);choose("Remove from tracking · keep file")
assert(top().ok_text=="Stop tracking" and called~="untrack76")
m:close(top());header(1)
pick(1);footer(3);choose("Remove from tracking · keep file")
local confirm=top();m:close(confirm);confirm.ok_callback();assert(called=="untrack76")
rr._download_queue={{fiction_id="76",paused=true}}
pick(1);footer(3);choose("Delete book and tracking")
assert(top().timeout and called~="delete76");m:close(top());header(1)
rr._download_queue={}
pick(1);footer(3);choose("Delete book and tracking");assert(called=="delete76")
rr:showUpdateMenu({{fiction_id="76",title="Ocean",new_chapters=1,current_urls={"ocean"}},
    {fiction_id="77",title="Cliff",new_chapters=2,current_urls={"cliff"}}})
pick(4);choose("Update selected");assert(called=="update77cliff")
rr.downloaded_stories["76"].epub_path=nil
rr:manageDownloads();assert(p.list.tab=="Library")
rr:showStoryOptions("76");primary("Redownload");footer(1);assert(called=="again76")
assert(#stack==depth)
print("Unified Library, filtering, sorting, resume, update, exclusion, removal confirmation, deletion handoff and missing files passed")
if arg[3] then
    -- Exercise the actual reader against EPUBs in archive order, using
    -- LuaTeX's zip API in place of the device's native libarchive binding.
    local Reader={}
    function Reader:new() return setmetatable({},{__index=self}) end
    function Reader:open(path) self.zip=assert(zip.open(path));return true end
    function Reader:iterate()
        local files={}
        for entry in self.zip:files() do files[#files+1]={path=entry.filename,mode="file"} end
        local i=0
        return function() i=i+1;return files[i] end
    end
    function Reader:extractToMemory(path)
        local f=assert(self.zip:open(path));local bytes=f:read("*a");f:close();return bytes
    end
    function Reader:close()self.zip:close()end
    modules["ffi/archiver"]={Reader=Reader}
    local extract=load("plugins/royalroad.koplugin/royalroad/repair.lua")._extractCoverFromEPUB
    local oldExtract,oldRender,oldOnline=rr._extractCoverFromEPUB,m.renderImageData,m.isOnline
    rr._extractCoverFromEPUB=extract
    function m:isOnline() return false end
    function m:renderImageData(data) return data end
    local jpg
    for i=3,#arg do
        local path=arg[i]
        local z=Reader:new();z:open(path)
        jpg=z:extractToMemory("cover.jpg");z:close()
        assert(jpg:sub(1,2)=="\255\216" and jpg:sub(-2)=="\255\217")
        assert(extract(rr,path).data==jpg)
        rr.downloaded_stories={["76"]={title="Fixture",epub_path=path,chapter_urls={}}}
        nav(4)
        assert(top().item_group[3][1][1][2].image==jpg)
        pick(1);assert(body()[2][1].image==jpg);header(1)
    end
    rr._queuePath=arg[2].."/test-queue"
    local checkpoint=assert(io.open(rr._queuePath..".82.cover","wb"))
    checkpoint:write(jpg);checkpoint:close()
    rr._active_story={fiction_id="81",chapters_data={},cover_image={data=jpg}}
    rr._download_queue={{fiction_id="82",paused=true},{fiction_id="76",update=true}}
    nav(5)
    for i=3,5 do assert(top().item_group[i][1][1][2].image==jpg) end
    rr._queuePath=nil
    rr._extractCoverFromEPUB,m.renderImageData,m.isOnline=oldExtract,oldRender,oldOnline
    print((#arg-2).." real EPUBs passed Library and details, plus active, paused and queued update covers offline")
end
rr.downloaded_stories={}
rr._download_queue={{fiction_id="80",story_title="Waiting",chapter_urls={"1"}},{paused=true,fiction_id="82",story_title="Later"}}
rr._active_story={story_title="Active",fiction_id="84",chapters_data={"one"},total_chapters=3}
nav(5);assert(#p.list.books==3 and top().nav.buttons[1][5].text:find("Downloads 2"))
pick(1);assert(called=="status")
rr._download_queue={};rr._active_story=nil
nav(2);assert(top().page==3 and p.list.tab=="Discover")
local feed,filters=p.list,p.filters
assert(top().nav.buttons[1][1].text=="Home" and top().nav.buttons[1][2].font_bold)
searchBar(1);tap(1,1);assert(p.list==feed and top().page==3)
searchBar(1);tap(1,2);assert(p.list.query=="Stars" and #p.list.books==2 and p.list.tab=="Discover")
bar(3);pick(2);assert(top().item_table[1].text=="Moon")
nav(1);assert(top()==p.home and #stack==depth-1)
homeButton("Home",2);assert(p.list.sort=="title" and top().item_table[1].text=="Moon")
searchBar(1);tap(1,2);assert(p.list.query=="Stars")
searchBar(2);assert(p.list==feed and p.filters==filters and top().page==3 and #stack==depth)
nav(1);assert(top()==p.home);homeButton("Home",2);assert(top().page==3 and #stack==depth)
print("Home first, Discover search, cancel, repeat search, sort, clear and feed restoration passed")
top():onLeftButtonTap();tap(1);assert(called=="light")
print("Five tabs, empty lists, library counts, queue badge, search, sorting, light and page restoration passed")
local prev=top()
pick(10);header(1);assert(top()==prev and top().page==3)
top():onGotoPage(1);bar(2);assert(top().covers_fullscreen)
header(2);assert(body()[2][1].image and body()[2][3][1].text=="Moon")
footer(1);assert(settings.stories["43"]);header(1)
top():onReturn();homeButton("Home",5);assert(p.list.tab=="Downloads");top():onReturn();homeButton("Home",3);pick(1);footer(3);assert(called=="43");header(1)
top():onReturn();rr._download_active=true;homeButton("Light",3);assert(called=="status")
print("All five feeds, pagination, tag modes, thresholds, covers, saved books, download handoff and exit guard passed")
local home=top()
rr:showSearchResults("Stars",{{title="Moon",fiction_id="43"}},1,"default")
local search=top()
pick(1);assert(top().covers_fullscreen);header(1);assert(top()==search)
search.page=3
function rr:parseSearchResults()return {{fiction_id="44",title="Another"}}end
local new=m.new
function m:new(x)local o=new(self,x);if x.item_table then o.page_num=4 end;return o end
function m:show(d) if not d.timeout then table.insert(stack,d) end end
pick(2);assert(top().page==3);top():onReturn()
assert(top()==home)
print("Full text, all tags, chapter list, preview, search and discovery page retention passed")
m:close(home)
local source=assert(io.open("plugins/royalroad.koplugin/royalroad/downloads_ui.lua")):read("*a")
assert(loadfile("plugins/royalroad.koplugin/royalroad/downloads_ui.lua","t",env))
local n=0
for row in source:gmatch('({ text = _%("Discover"%).-end })') do
    local view={}
    m:show(view)
    local button=assert(_G.load("return "..row,"row","t",{_=function(s)return s end,UIManager=m,downloader=rr,view_dialog=view}))()
    assert(button.enabled)
    button.callback()
    assert(top().title=="Discover")
    tap(6)
    assert(#stack==0)
    n=n+1
end
assert(n==2)
p.ui.document={}
rr.openShelfDiscover=nil
p:init()
assert(#stack==0 and rr.openShelfDiscover)
rr:openShelfDiscover()
assert(top().title=="Discover")
print("Both left menus and reopening Discover without the launcher passed")
if arg[2] then
    local fs=require("lfs")
    local root=arg[2].."/paging"
    assert(fs.mkdir(root));assert(fs.mkdir(root.."/cache"))
    m.dir,m.attributes,m.touch,m.mkdir=fs.dir,fs.attributes,fs.touch,fs.mkdir
    function m:getDataDir()return root end
    function m.diskUsage()return {available=1024^3} end
    function m.runInSubProcess(fn)fn();return 1 end
    function m.isSubProcessDone()return true end
    function m:getNthTopWidget()return top()end
    function m:renderImageData()return {free=function()end} end
    modules["ffi/blitbuffer"]={new=function(w,h)
        assert(w==240 and h==360)
        return {blitFrom=function()end,free=function()end,writeJPG=function(_,path)
            local f=assert(io.open(path,"wb"));f:write("\255\216sample\255\217");f:close()
        end}
    end}
    local fetched,html={},{}
    function rr:fetchImage(url) fetched[#fetched+1]=url;return "raw" end
    for i=1,6 do
        html[i]=string.format('<div class="fiction-list-item"><img src="https://www.royalroadcdn.com/public/covers/%d.jpg"><h2><a href="/fiction/%d/star">Book</a></h2></div>',i,i)
    end
    p:reset()
    p.list={title="Test",saved=true,books=p:parse(table.concat(html))}
    p:results()
    local results=top()
    results:fillCovers()
    assert(#fetched==0);rr._download_active=false;results:fillCovers()
    assert(results.perpage==4 and results.item_group[6].index==4)
    assert(#fetched==4 and fetched[4]:find("/4.jpg",1,true))
    results:onGotoPage(2)
    assert(#fetched==6 and results.item_group[3].index==5 and results.item_group[4].index==6)
    results:onGotoPage(1)
    assert(#fetched==6 and results.item_group[3][1][1][2].image)
    results.item_group[3]:onTapSelect()
    assert(#fetched==6)
    print("Visible page thumbnails, page return and detail reuse passed with simulated image codec")
end
