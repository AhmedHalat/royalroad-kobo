local Widget = require("ui/widget/widget")
local UI = require("ui/uimanager")
local Event = require("ui/event")
local Dialog = require("ui/widget/buttondialog")
local Menu = require("ui/widget/menu")
local Network = require("ui/network/manager")
local util = require("util")
local Shelf = Widget:extend{name="koboshelf"}
local base = "https://www.royalroad.com"
local feeds = {
    {"Rising Stars","rising-stars"}, {"Best Rated","best-rated"},
    {"Popular This Week","weekly-popular"}, {"Latest Updates","latest-updates"},
    {"Completed Stories","complete"},
}
local function clean(s)
    return (util.htmlEntitiesToUtf8(((s or ""):gsub("<[^>]*>",""))):gsub("%s+"," "):gsub("^ ",""):gsub(" $",""))
end
local Library = require("rrlibrary")
local widgets = require("rrshelfui")
local note, choice, menu, item, request = widgets.note, widgets.choice, widgets.menu, widgets.item, widgets.request

local covers = require("rrcovers")
Shelf.coverOptions = covers.options

local function brief(value)
    if not value then return end
    local s=clean((value:gsub("<[^>]*>"," ")))
    if s=="" then return end
    if #s>480 then
        local prefix=s:sub(1,480):gsub("[\194-\244][\128-\191]*$","")
        s=prefix:gsub("%s+%S*$","").."…"
    end
    return s
end
-- Split on story headings instead of counting nested divs. The latest
-- updates page also includes chapter links, which are not separate stories.
function Shelf:parse(html)
    local out,seen,heads={},{},{}
    for pos,h,after in html:gmatch("()(<h2[^>]*>.-</h2>)()") do
        local id=h:match('/fiction/(%d+)')
        if id and not h:find("/chapter/",1,true) then
            heads[#heads+1]={pos=pos,after=after,id=id,title=clean(h)}
        end
    end
    for i,h in ipairs(heads) do
        if not seen[h.id] and h.title~="" then
            local block=html:sub(h.after,(heads[i+1] and heads[i+1].pos or #html+1)-1)
            local stop=block:find('<div[^>]-class="[^"]*fiction%-list%-item')
            if stop then block=block:sub(1,stop-1) end
            local before=html:sub(heads[i-1] and heads[i-1].after or 1,h.pos-1)
            local cover
            for img in before:gmatch("<img%s[^>]*>") do
                local url=img:match('data%-src="([^"]+)"') or img:match('src="([^"]+)"')
                if covers.allowed(url) and url:find("/covers/",1,true) then cover=util.htmlEntitiesToUtf8(url) end
            end
            local tags,known={},{}
            for attr,label in block:gmatch("<a(%s[^>]*)>(.-)</a>") do
                if attr:find("fiction%-tag") or attr:find("tagsAdd") or attr:find('class="tag') then
                    local tag=clean(label)
                    if tag~="" and not known[tag] then tags[#tags+1]=tag; known[tag]=true end
                end
            end
            local author=block:match('<a[^>]-href="[^"]-/profile/%d+[^"]*"[^>]*>(.-)</a>')
                or block:match('property="author"[^>]*>%s*<span[^>]*>(.-)</span>')
            author=clean(author)
            local synopsis=brief(block:match('<div[^>]-class="[^"]*description[^"]*"[^>]*>(.-)</div>')
                or block:match('<div[^>]-class="[^"]*fiction%-synopsis[^"]*"[^>]*>(.-)</div>')
                or block:match("(<p[^>]*>.-</p>)"))
            local plain=clean((block:gsub("<[^>]*>"," ")))
            local words=block:match('"wordCount"%s*:%s*(%d+)') or block:match('title="Words"[^>]*>%s*([%d,]+)')
            local count=plain:match("([%d,]+)%s+[Cc]hapters?") or block:match('title="Chapters"[^>]*>%s*([%d,]+)')
            local rating=block:match('data%-score="([%d.]+)"') or block:match('title="([%d.]+)%s*/%s*5') or self.rr:extractRating(block)
            local status=self.rr:extractStatus(block)
            for _,s in ipairs({"Ongoing","Completed","Hiatus","Stub","Dropped"}) do
                if plain:upper():find("%f[%a]"..s:upper().."%f[%A]") then status=s; break end
            end
            out[#out+1]={id=h.id,cover=cover,title=h.title,author=author~="" and author or nil,synopsis=synopsis,tags=tags,status=status,
                word_count=words and tonumber((words:gsub(",",""))),rating=tonumber(rating),chapters=count and tonumber((count:gsub(",","")))}
            seen[h.id]=true
        end
    end
    if #out==0 then
        for _,r in ipairs(self.rr:parseSearchResults(html)) do
            out[#out+1]={id=r.fiction_id,title=r.title,author=r.author~="" and r.author or nil,tags=r.tags or {},status=r.status,
                word_count=r.word_count,rating=tonumber(r.rating),chapters=tonumber(r.chapters)}
        end
    end
    return out
end

function Shelf:matches(r)
    local f=self.filters
    local downloaded=(self.rr.downloaded_stories or {})[r.id]
    if f.hide_downloaded and downloaded and not downloaded.missing then return false end
    if f.complete and r.status~="Completed" and self.list.title~="Completed Stories" then return false end
    if f.active and (r.status=="Hiatus" or r.status=="Dropped" or r.status=="Stub") then return false end
    local tags={}
    for _,t in ipairs(r.tags) do tags[t:lower()]=true end
    for tag,mode in pairs(f.tags) do
        if (mode==1 and not tags[tag]) or (mode==2 and tags[tag]) then return false end
    end
    if f.rating>0 and (r.rating or 0)<f.rating then return false end
    if f.chapters>0 and (r.chapters or 0)<f.chapters then return false end
    return true
end
function Shelf:reset()
    self.filters={rating=0,chapters=0,tags={}}
end
function Shelf:filterMenu(redraw)
    local f=self.filters
    local rows={}
    local function refresh(m)
        local page=m.page
        UI:close(m)
        local new=self:filterMenu(redraw)
        if page then new:onGotoPage(math.min(page,new.page_num)) end
    end
    rows[1]=item("Apply filters",function(m) UI:close(m); redraw() end)
    rows[2]=item("Clear all",function(m) self:reset(); UI:close(m); redraw() end)
    local function cycle(label,key,values)
        rows[#rows+1]=item(label,function(m)
            for i,v in ipairs(values) do
                if v==f[key] then f[key]=values[i%#values+1]; break end
            end
            refresh(m)
        end,f[key]==0 and "Any" or tostring(f[key]).."+")
    end
    cycle("Minimum rating","rating",{0,3,3.5,4,4.5,4.75})
    cycle("Minimum chapters","chapters",{0,10,25,50,100,200,500})
    local function toggle(name,key)
        rows[#rows+1]=item(name,function(m)
            f[key]=not f[key]
            refresh(m)
        end,f[key] and "On" or "Off")
    end
    toggle("Hide downloaded books","hide_downloaded")
    toggle("Completed stories only","complete")
    toggle("Hide hiatus, dropped and stubbed stories","active")
    local function copyFilters(source)
        local out={tags={}}
        for k,v in pairs(source) do if k~="tags" then out[k]=v end end
        for k,v in pairs(source.tags) do out.tags[k]=v end
        return out
    end
    rows[#rows+1]=item("Save as favourite filters",function(m)
        self.store:saveSetting("favourite_filters",copyFilters(f))
        self.store:flush()
        refresh(m)
    end)
    local favourite=self.store:readSetting("favourite_filters")
    if favourite then
        rows[#rows+1]=item("Use favourite filters",function(m)
            self.filters=copyFilters(favourite)
            UI:close(m)
            redraw()
        end)
    end
    local tags={}
    for _,r in ipairs(self.list.books) do
        for _,tag in ipairs(r.tags) do tags[tag:lower()]=tag end
    end
    for tag in pairs(f.tags) do tags[tag]=tags[tag] or tag end
    local sorted={}
    for _,v in pairs(tags) do sorted[#sorted+1]=v end
    table.sort(sorted)
    for _,tag in ipairs(sorted) do
        local key=tag:lower()
        rows[#rows+1]=item(tag,function(m)
            f.tags[key]=({[0]=1,[1]=2})[f.tags[key] or 0]
            refresh(m)
        end,({"Include","Exclude"})[f.tags[key]] or "Any")
    end
    return menu("Filters · tap to cycle",rows)
end

local tabs={"Discover","Search","Saved","Library","Downloads"}
local function downloadLabel(rr)
    local count=rr._active_story and 1 or 0
    for _,job in ipairs(rr._download_queue or {}) do
        if not job.paused then count=count+1 end
    end
    return count>0 and "Downloads "..count or "Downloads"
end
local function downloadsList(rr)
    local books={}
    local function add(job,status,progress,total)
        local book=(rr.downloaded_stories or {})[job.fiction_id] or {}
        books[#books+1]={id=job.fiction_id,title=job.story_title or "Untitled",author=job.author or book.author,
            job=job,cover=job.cover_url or book.cover_url,epub_path=book.epub_path,
            tags={status},synopsis=string.format("%d / %d chapters",progress or 0,total or #(job.chapter_urls or {}))}
    end
    local active=rr._active_story
    if active then add(active,active.update_label or "Downloading",#active.chapters_data,active.total_chapters) end
    for _,job in ipairs(rr._download_queue or {}) do
        add(job,job.paused and "Paused" or "Waiting",job.progress)
    end
    return {tab="Downloads",title="Downloads",books=books,offline=true}
end

function Shelf:remember()
    local m=self.resultsMenu
    if not m or m.closed or not self.list then return end
    self.views[self.list.tab]={list=self.list,filters=self.filters,page=m.page}
    m.closed=true
    UI:close(m)
    self.resultsMenu=nil
end
function Shelf:switch(tab,fresh)
    local rr=self.rr
    local old=self.resultsMenu
    if old and not old.closed and tab==self.list.tab and not fresh then
        if tab=="Discover" then return self:discover(old) end
        if tab=="Search" then return self:findBooks() end
    end
    local view=self.views[tab]
    if tab=="Discover" and not view then return self:discover(old) end
    self:remember()
    view=self.views[tab]
    self:reset()
    if tab=="Saved" then
        self:openSaved()
    else
        if tab=="Downloads" or tab=="Library" then
            rr:_loadQueue()
            self.list=tab=="Library" and Library.list(self) or downloadsList(rr)
        elseif view then
            self.list=view.list
            self.filters=view.filters
        else
            self.list={tab="Search",title="Search",books={},page=0,seen={}}
        end
        self:results()
    end
    if view and (view.page or 1)>1 then
        self.resultsMenu:onGotoPage(math.min(view.page,self.resultsMenu.page_num))
    end
    if tab=="Search" and not self.list.url and not fresh then self:findBooks() end
end
function Shelf:findBooks()
    local d
    d=require("ui/widget/inputdialog"):new{title="Search Royal Road",input=self.list.query or "",
        input_hint="Story title",buttons={{
            choice("Cancel",function() UI:close(d) end),
            {text="Search",is_enter_default=true,callback=function()
                local q=d:getInputText():match("^%s*(.-)%s*$")
                if q=="" then return end
                UI:close(d)
                self:load{tab="Search",title=q,query=q,url=base.."/fictions/search?title="..util.urlEncode(q),
                    books={},seen={},page=0}
            end},
        }}}
    UI:show(d)
    d:onShowKeyboard()
end
local function navBar(shelf,list,Buttons,width)
    local entries={}
    for i,tab in ipairs(tabs) do
        local active=tab==list.tab
        local label=tab=="Downloads" and downloadLabel(shelf.rr) or tab
        entries[i]={text=(active and "• " or "")..label,font_size=13,font_bold=active,
            callback=function() shelf:switch(tab) end}
    end
    return Buttons:new{width=width,buttons={entries}}
end
local function openRow(shelf,list,visible,index)
    if list.tab=="Downloads" then return shelf.rr:showDownloadStatus() end
    shelf:detail(visible,index,false)
end

function Shelf:load(list,old)
    local page=list.page+1
    local url=list.url
    if page>1 then url=url..(url:find("?",1,true) and "&" or "?").."page="..page end
    request(function()
        local html=self.rr:fetchPage(url)
        if not html then return function() note("Royal Road is unavailable. Check Wi-Fi and retry.") end end
        local books=self:parse(html)
        return function()
            if old and (old.closed or old~=self.resultsMenu) then return end
            local n=#list.books
            for _,r in ipairs(books) do
                if not list.seen[r.id] then
                    list.books[#list.books+1]=r
                    list.seen[r.id]=true
                end
            end
            if #list.books==n then
                note(n==0 and "No readable results on this page." or "No more new stories found.")
                return
            end
            list.page=page
            local pageBefore=old and old.page
            self:remember()
            if not old then self:reset() end
            self.list=list
            self:results()
            if pageBefore and pageBefore>1 then
                self.resultsMenu:onGotoPage(math.min(pageBefore,self.resultsMenu.page_num))
            end
        end
    end)
end
-- The menu owns paging and gestures. Each visible story has fixed space for
-- its byline and a measured, ellipsized synopsis.
-- Keep Library, Downloads and details on the same local cover path.
local function localCover(rr,r)
    if r.job then
        local data=rr:queueCover(r.job)
        if data and #data>0 then return data end
    end
    local story=(rr.downloaded_stories or {})[r.id]
    local path=r.epub_path or (story and story.epub_path)
    if path and rr._extractCoverFromEPUB then
        local ok,cover=pcall(rr._extractCoverFromEPUB,rr,path)
        if ok and cover and cover.data then return cover.data end
    end
    return covers.read(r.id)
end

local function coverWidget(data,w,h)
    if not data then return end
    local render=require("ui/renderimage")
    local ok,bb=pcall(render.renderImageData,render,data,#data,false,w,h)
    if ok and bb then
        return require("ui/widget/imagewidget"):new{image=bb,image_disposable=true,width=w,height=h}
    end
end

local function storyMenu(shelf, list, visible, missing, redraw)
    local screen=require("device").screen
    local Font=require("ui/font")
    local BB=require("ffi/blitbuffer")
    local Geom=require("ui/geometry")
    local Gesture=require("ui/gesturerange")
    local Input=require("ui/widget/container/inputcontainer")
    local Text=require("ui/widget/textwidget")
    local Box=require("ui/widget/textboxwidget")
    local H=require("ui/widget/horizontalgroup")
    local V=require("ui/widget/verticalgroup")
    local Gap=require("ui/widget/verticalspan")
    local Inset=require("ui/widget/horizontalspan")
    local Line=require("ui/widget/linewidget")
    local Buttons=require("ui/widget/buttontable")
    local function px(n) return screen:scaleBySize(n) end
    local function rule(w)
        return Line:new{dimen=Geom:new{w=w,h=px(1)},background=BB.COLOR_LIGHT_GRAY}
    end
    local Row=Input:extend{}
    function Row:init()
        local r=self.story
        local w,h=self.dimen.w,self.dimen.h
        local pad=px(10)
        local width=w-2*pad
        local cw=math.floor(math.min((h-px(10))/1.5,w*0.245,300))
        local thumb=coverWidget(localCover(shelf.rr,r),cw,math.floor(cw*1.5))
        self.hasCover=thumb~=nil
        if thumb then width=width-cw-pad end
        self.ges_events={TapSelect={Gesture:new{ges="tap",range=self.dimen}}}
        local function line(s,size,bold,max,ink)
            return Text:new{text=s,face=Font:getFace("cfont",size),bold=bold,
                max_width=max or width,fgcolor=ink or BB.COLOR_BLACK}
        end
        local author=r.author and r.author~="" and ("by "..r.author) or ""
        local by=line(author,12,false,math.floor(width*0.33),BB.COLOR_DARK_GRAY)
        local heading=H:new{align="center",
            line(r.title,17,true,width-by:getSize().w-px(6)),Inset:new{width=px(6)},by}
        local tags=line(#r.tags>0 and table.concat(r.tags,"   ·   ") or r.status or "Royal Road",12,true)
        local stats={}
        if shelf.saved[r.id] then stats[#stats+1]="Saved" end
        if r.rating then stats[#stats+1]=string.format("★ %.2f",r.rating) end
        if r.word_count and tonumber(r.word_count) then stats[#stats+1]=math.floor(tonumber(r.word_count)/1000).."k words" end
        if r.chapters then stats[#stats+1]=r.chapters.." chapters" end
        if r.status and #r.tags>0 then stats[#stats+1]=r.status end
        local meta=line(table.concat(stats,"   ·   "),12,false,width,BB.COLOR_DARK_GRAY)
        -- Reserve measured text, both outer margins and the divider before wrapping.
        local margin,gap=px(4),px(2)
        local fixed=heading:getSize().h+tags:getSize().h+meta:getSize().h
        local space=math.max(1,h-fixed-2*margin-3*gap-px(1))
        local snippet=space<px(19) and Gap:new{width=space} or Box:new{width=width,height=space,height_adjust=true,
            height_overflow_show_ellipsis=true,face=Font:getFace("cfont",14),line_height=0.12,
            text=r.synopsis or "Tap for story details"}
        local body=V:new{align="left",Gap:new{width=margin},heading,
            Gap:new{width=gap},tags,Gap:new{width=gap},snippet,
            Gap:new{width=gap},meta}
        local content=H:new{align="center",Inset:new{width=pad}}
        if thumb then table.insert(content,thumb);table.insert(content,Inset:new{width=pad}) end
        table.insert(content,body)
        self[1]=V:new{align="left",content,
            Gap:new{width=math.max(0,h-content:getSize().h-px(1))},rule(w)}
    end
    function Row:onTapSelect()
        openRow(shelf,list,visible,self.index)
        return true
    end
    local Results=Menu:extend{}
    function Results:onCloseWidget()
        if not self.closed and shelf.resultsMenu==self then
            shelf.views[list.tab]={list=list,filters=shelf.filters,page=self.page}
        end
        self.closed=true
        Menu.onCloseWidget(self)
    end
    function Results:fillCovers()
        if self.closed or shelf.resultsMenu~=self or self.coverPaused or covers.limit()==0 then return end
        if not Network:isOnline() or shelf.rr._download_active then return end
        if UI.getNthTopWidget and UI:getNthTopWidget()~=self then return end
        if covers.busy() then UI:scheduleIn(1,function() self:fillCovers() end);return end
        local first=(self.page-1)*self.perpage+1
        for i=first,math.min(#visible,first+self.perpage-1) do
            local r=visible[i]
            local widget=self.item_group[3+i-first]
            if not (widget and widget.hasCover) and covers.allowed(r.cover) and not self.attempted[r.id] then
                self.attempted[r.id]=true
                local page=self.page
                if covers.fetch(shelf.rr,r,function(saved)
                    if self.closed or shelf.resultsMenu~=self then return end
                    if saved and page==self.page then self.coverChanged=true end
                    UI:scheduleIn(0.5,function() self:fillCovers() end)
                end) then return end
            end
        end
        if self.coverChanged then self.coverChanged=false;self:updateItems() end
    end
    function Results:fillMissing()
        if self.closed or self.fetching or shelf.resultsMenu~=self or list.saved or list.offline then return end
        if not Network:isOnline() or shelf.rr._download_active then return end
        local first=(self.page-1)*self.perpage+1
        for i=first,math.min(#visible,first+self.perpage-1) do
            local r=visible[i]
            if not self.checked[r.id] and (not r.author or not r.synopsis) then
                self.checked[r.id]=true
                self.fetching=true
                shelf.rr:fetchChapterAsync(base.."/fiction/"..r.id,function(html)
                    self.fetching=false
                    if self.closed or shelf.resultsMenu~=self then return end
                    if html then
                        r.cover=r.cover or shelf.rr:extractCoverURL(html)
                        local name=shelf.rr:extractAuthor(html)
                        if name and name~="Unknown" and name~="" then r.author=name end
                        r.synopsis=r.synopsis or brief(shelf.rr:extractDescription(html))
                        self.changed=true
                    end
                    UI:scheduleIn(math.max(1.5,shelf.rr.rate_limit_delay or 0),function() self:fillMissing() end)
                end)
                return
            end
        end
        if self.changed then self.changed=false; self:updateItems() end
    end
    function Results:updateItems(select_number)
        self.layout={}
        self.item_group:clear()
        self.page_info:resetLayout()
        self.return_button:resetLayout()
        self.content_group:resetLayout()
        self:_recalculateDimen()
        local buttons={}
        local rr=shelf.rr
        local function add(label,fn)
            buttons[#buttons+1]={text=label,font_size=14,callback=fn}
        end
        if list.tab=="Library" then
            Library.toolbar(shelf,add)
        elseif list.tab=="Downloads" then
            add("Manage queue",function() rr:showDownloadStatus() end)
            add("Refresh",function() shelf:switch("Downloads",true) end)
        else
            if not list.saved and list.url then
                add("Filters",function() shelf:filterMenu(function() redraw(self) end) end)
            end
            if list.tab=="Search" and list.url then
                add("Sort",function()
                    local opts={}
                    for _,mode in ipairs(require("royalroad/sorting").SEARCH_SORT_MODES) do
                        opts[#opts+1]=item(mode.label,function(m)
                            UI:close(m)
                            list.sort=mode.key
                            redraw(self)
                        end,list.sort==mode.key and "✓" or nil)
                    end
                    menu("Sort search results",opts)
                end)
            elseif #visible>0 then
                add("Covers",function() shelf:detail(visible,(self.page-1)*self.perpage+1,true) end)
            elseif list.saved then
                add("Browse stories",function() shelf:switch("Discover") end)
            elseif list.url then
                add("Reset filters",function() shelf:reset();redraw(self) end)
            end
            if not list.saved and list.url then add("Load more",function() shelf:load(list,self) end) end
            if list.tab=="Discover" then add("Feeds ▾",function() shelf:discover(self) end)
            elseif list.tab=="Search" then add("New search",function() shelf:findBooks() end) end
        end
        self.nav=navBar(shelf,list,Buttons,self.inner_dimen.w)
        local bar=Buttons:new{width=self.inner_dimen.w,buttons={buttons}}
        table.insert(self.item_group,bar)
        table.insert(self.item_group,rule(self.inner_dimen.w))
        local room=self.available_height-bar:getSize().h-self.nav:getSize().h-2*px(1)
        local height=math.floor(room/self.perpage)
        local first=(self.page-1)*self.perpage+1
        for i=first,math.min(#visible,first+self.perpage-1) do
            local row=Row:new{story=visible[i],index=i,dimen=Geom:new{w=self.inner_dimen.w,h=height}}
            table.insert(self.item_group,row)
            table.insert(self.layout,{row})
        end
        local used=math.max(0,math.min(self.perpage,#visible-first+1))*height
        if #visible==0 then
            local hint=({Library=list.filtered and "No matches. Tap Find to clear your search." or "Downloaded books will appear here.",Downloads=rr._last_result or "Your download queue is empty.",
                Saved="Open a story and tap Save for later.",Search=not list.url and "Search for a story by title." or nil})[list.tab]
                or "No matches. Change filters or load more stories."
            local msg=Box:new{width=self.inner_dimen.w-px(40),face=Font:getFace("cfont",18),text=hint,alignment="center"}
            local gap=math.max(0,math.floor((room-msg:getSize().h)/2))
            table.insert(self.item_group,Gap:new{width=gap})
            table.insert(self.item_group,H:new{Inset:new{width=px(20)},msg})
            used=gap+msg:getSize().h
        end
        table.insert(self.item_group,Gap:new{width=math.max(0,room-used)})
        table.insert(self.item_group,rule(self.inner_dimen.w))
        table.insert(self.item_group,self.nav)
        self:updatePageInfo(select_number)
        self:mergeTitleBarIntoLayout()
        UI:setDirty(self.show_parent,"ui")
        UI:scheduleIn(0.45,function() self:fillMissing() end)
        self.coverTick=(self.coverTick or 0)+1
        local tick=self.coverTick
        UI:scheduleIn(0.65,function() if tick==self.coverTick then self:fillCovers() end end)
    end
    local summary=(#visible==#list.books and tostring(#visible) or #visible.." of "..#list.books).." stories"
    if list.tab=="Downloads" then summary=downloadLabel(shelf.rr).."   ·   "..#visible.." listed" end
    if missing>0 then summary=summary.."   ·   "..missing.." missing filter data" end
    local items={}
    for i,r in ipairs(visible) do
        items[i]={text=r.title,idx=i}
    end
    if #items==0 then items[1]={text=" "} end
    return Results:new{title=list.title,subtitle=summary,title_bar_fm_style=true,
        title_bar_left_icon="appbar.menu",
        onLeftButtonTap=function()
            local d
            d=Dialog:new{title="Royal Road",buttons={
                {choice("Brightness and warmth",function() UI:close(d);require("device"):showLightDialog() end)},
                {choice("Book format",function() UI:close(d);shelf:formatOptions() end)},
                {choice("Download queue",function() UI:close(d); shelf.rr:showDownloadStatus() end)},
                {choice("Search Royal Road",function() UI:close(d); shelf:switch("Search") end)},
                {choice("Cover cache",function() UI:close(d); shelf:coverOptions() end)},
                {choice("Back to results",function() UI:close(d) end)},
            }}
            UI:show(d)
        end,
        attempted={},checked={},items_per_page=screen:getHeight()>screen:getWidth() and 4 or 2,
        covers_fullscreen=true,is_borderless=true,is_popout=false,item_table=items,
        onMenuSelect=function(_,entry) if entry.idx then openRow(shelf,list,visible,entry.idx) end end,
        onReturn=function(this) shelf:remember() end}
end

function Shelf:results()
    local list=self.list
    list.tab=list.tab or (list.saved and "Saved" or "Discover")
    local visible={}
    local function redraw(m) UI:close(m); self:results() end
    local missing=0
    for _,r in ipairs(list.books) do
        if self:matches(r) then visible[#visible+1]=r
        elseif (self.filters.rating>0 and not r.rating) or (self.filters.chapters>0 and not r.chapters) then missing=missing+1 end
    end
    if list.sort then visible=require("royalroad/sorting").sortSearchResults(visible,list.sort) end
    local m=storyMenu(self,list,visible,missing,redraw)
    self.resultsMenu=m
    UI:show(m)
    local function signature()
        local rr=self.rr
        if list.tab=="Library" then
            local count,chapters,new=0,0,0
            for _,story in pairs(rr.downloaded_stories or {}) do
                count=count+1
                chapters=chapters+#(story.chapter_urls or {})
                new=new+(story.unread_new_count or 0)
            end
            return table.concat({downloadLabel(rr),count,chapters,new},"|")
        end
        local p=rr._active_story
        return downloadLabel(rr)..(list.tab=="Downloads" and
            table.concat({p and p.story_title or "",p and #p.chapters_data or 0,#(rr._download_queue or {}),rr._last_result or ""},"|") or "")
    end
    local last=signature()
    local function refresh()
        if m.closed or self.resultsMenu~=m or not UI:isWidgetShown(m) then return end
        if UI:getNthTopWidget()==m and signature()~=last then
            if list.offline then return self:switch(list.tab,true) end
            last=signature()
            m:updateItems()
        end
        UI:scheduleIn(4,refresh)
    end
    UI:scheduleIn(4,refresh)
end

-- Keep paragraph breaks in long descriptions, including nested Royal Road markup.
local function prose(html)
    if not html then return end
    local s=html:gsub("<!%-%-.-%-%->",""):gsub("<script[^>]*>.-</script>","")
        :gsub("<style[^>]*>.-</style>",""):gsub("%s+"," ")
        :gsub("<br%s*/?>","\n"):gsub("</p>","\n\n"):gsub("</div>","\n")
        :gsub("<li[^>]*>","• "):gsub("</li>","\n"):gsub("<[^>]*>","")
    s=util.htmlEntitiesToUtf8(s):gsub("\194\160"," "):gsub(" *\n *","\n")
        :gsub("\n\n\n+","\n\n"):gsub("^%s+",""):gsub("%s+$","")
    if s~="" then return s end
end
local function description(html)
    local start,after=html:find('<div[^>]-class="[^"]*description[^"]*"[^>]*>')
    if not start then return end
    local depth,pos=1,after+1
    while true do
        local a,b,closing=html:find("<(/?)div%f[^%w][^>]*>",pos)
        if not a then return end
        depth=depth+(closing=="/" and -1 or 1)
        if depth==0 then return prose(html:sub(after+1,a-1)) end
        pos=b+1
    end
end

function Shelf:storyData(r,html)
    local rr=self.rr
    local existing=(rr.downloaded_stories or {})[r.id] or {}
    local d={title=r.title,author=r.author,chapters={},tags={},status=r.status,rating=r.rating}
    local seen={}
    local function tag(s)
        s=clean(s)
        local key=s:lower()
        if s~="" and not seen[key] then seen[key]=true;table.insert(d.tags,s) end
    end
    if not r.library then for _,v in ipairs(r.tags or {}) do tag(v) end end
    local titles,urls={},{}
    if html then
        local author=rr:extractAuthor(html)
        if author and author~="Unknown" and author~="" then d.author=author end
        d.synopsis=description(html) or rr:extractDescription(html)
        d.rating=tonumber(rr:extractRating(html)) or d.rating
        d.status=rr:extractStatus(html) or d.status
        for attrs,label in html:gmatch("<a(%s[^>]*)>(.-)</a>") do
            if attrs:find("fiction%-tag") or attrs:find("tagsAdd") or attrs:find('class="tag') then tag(label) end
            local id=attrs:match('/chapter/(%d+)')
            if id and not label:find("<time") and not label:find("<i ") then
                local title=clean(label)
                if title~="" then titles[id]=title end
            end
        end
        local raw=html:match("window%.chapters%s*=%s*(%b[])")
        if raw then
            local ok,entries=pcall(function() return require("json").decode(raw) end)
            if ok and type(entries)=="table" then
                for _,v in ipairs(entries) do
                    local path=type(v)=="table" and v.url
                    if type(path)=="string" and path:match("^/fiction/(%d+)/")==tostring(r.id) then
                        local id=path:match("/chapter/(%d+)")
                        if id then
                            if type(v.title)=="string" then titles[id]=clean(v.title) end
                            urls[#urls+1]=base..path
                        end
                    end
                end
            end
        end
        if #urls==0 then urls=rr:extractChapterURLs(html,r.id) end
    end
    if #urls==0 then urls=existing.chapter_urls or {} end
    local used={}
    for _,url in ipairs(urls) do
        local id=url:match("/chapter/(%d+)")
        if id and not used[id] and url:sub(1,#base+1)==base.."/" then
            local slug=url:match("/chapter/%d+/([^?#/]+)")
            local title=titles[id] or (slug and slug:gsub("%-"," ")) or ("Chapter "..(#d.chapters+1))
            d.chapters[#d.chapters+1]={url=url,title=title}
            used[id]=true
        end
    end
    d.count=#d.chapters>0 and #d.chapters or r.chapters
    d.author=d.author or existing.author
    d.synopsis=d.synopsis or existing.description or (not r.library and r.synopsis) or "Synopsis unavailable."
    return d
end

function Shelf:chapterList(d)
    if #d.chapters==0 then return note("Chapter list unavailable. Reopen the story while online.") end
    local rows={}
    for i,chapter in ipairs(d.chapters) do
        local ch=chapter
        rows[i]=item(i..".  "..ch.title,function()
            request(function()
                local html=self.rr:fetchPage(ch.url)
                local body=html and prose(self.rr:extractChapterContent(html))
                return function()
                    if not body then return note("This chapter could not be loaded.") end
                    UI:show(require("ui/widget/textviewer"):new{title=ch.title,text=body})
                end
            end)
        end)
    end
    menu("Chapters ("..#rows..")",rows)
end

function Shelf:detail(books,i,carousel,origin)
    local r=books[i]
    if not r then return end
    local rr=self.rr
    local source=origin or self.resultsMenu
    local function show(html,image)
        local d=self:storyData(r,html)
        local story=(rr.downloaded_stories or {})[r.id]
        local device=require("device")
        local screen=device.screen
        local Font=require("ui/font")
        local BB=require("ffi/blitbuffer")
        local Geom=require("ui/geometry")
        local Input=require("ui/widget/container/inputcontainer")
        local Frame=require("ui/widget/container/framecontainer")
        local Scroll=require("ui/widget/container/scrollablecontainer")
        local Buttons=require("ui/widget/buttontable")
        local V=require("ui/widget/verticalgroup")
        local H=require("ui/widget/horizontalgroup")
        local Gap=require("ui/widget/verticalspan")
        local Inset=require("ui/widget/horizontalspan")
        local Box=require("ui/widget/textboxwidget")
        local Line=require("ui/widget/linewidget")
        local function px(n) return screen:scaleBySize(n) end
        local w,h=screen:getWidth(),screen:getHeight()
        local pad=px(10)
        local width=w-pad*2-Scroll:getScrollbarWidth()
        local cw=math.floor(math.min(width*0.28,h*0.16))
        local ch=math.floor(cw*1.5)
        local function text(s,size,bold,limit,ink)
            return Box:new{text=s,width=limit or width,face=Font:getFace("cfont",size),
                bold=bold,line_height=0.16,fgcolor=ink or BB.COLOR_BLACK}
        end
        local function space(n) return Gap:new{width=px(n)} end
        local function rule(n) return Line:new{dimen=Geom:new{w=n,h=px(1)},background=BB.COLOR_LIGHT_GRAY} end
        local page=Input:new{covers_fullscreen=true,dimen=Geom:new{w=w,h=h}}
        local function close()
            UI:close(page)
            UI:setDirty(nil,"full")
        end
        local function back()
            close()
            if source and source.fillCovers and not source.closed then
                source.coverChanged=true
                UI:scheduleIn(0.3,function() source:fillCovers() end)
            end
            return true
        end
        page.onBack=back
        page.onClose=back
        local nav={choice("‹  Back to list",back)}
        if carousel then
            local function move(j) close(); self:detail(books,j,true,source) end
            if i>1 then nav[#nav+1]=choice("Previous",function() move(i-1) end) end
            if i<#books then nav[#nav+1]=choice("Next",function() move(i+1) end) end
        end
        nav[#nav+1]=choice("Queue",function() rr:showDownloadStatus() end)
        if not carousel then table.insert(nav,2,choice("Light",function() device:showLightDialog() end)) end
        local function actionBar(buttons)
            for _,button in ipairs(buttons) do button.font_size=14 end
            return Buttons:new{width=w,buttons={buttons}}
        end
        local header=actionBar(nav)
        local function save()
            if self.saved[r.id] then self.saved[r.id]=nil
            else
                self.saved[r.id]={id=r.id,cover=r.cover,title=d.title,author=d.author,tags=d.tags,
                    chapters=d.count,status=d.status,rating=d.rating,synopsis=d.synopsis}
            end
            self.store:saveSetting("stories",self.saved)
            self.store:flush()
            if source and source==self.resultsMenu then
                if self.list.saved then
                    local oldPage=source.page
                    close()
                    self:remember()
                    self:openSaved()
                    if source~=self.resultsMenu then
                        self.resultsMenu:onGotoPage(math.min(oldPage,self.resultsMenu.page_num))
                    end
                    return
                end
                source:updateItems()
            end
            local b=page.footer:getButtonById("bookmark")
            if b then b:setText(self.saved[r.id] and "Unsave" or "Save for later",b.width) end
            UI:setDirty(page,"ui")
        end
        local chapters=choice("Chapters"..(d.count and " ("..d.count..")" or ""),function() self:chapterList(d) end)
        local actions
        if story then
            actions=Library.footer(self,r.id,story,close,chapters,save)
        else
            actions={
                {id="bookmark",text=self.saved[r.id] and "Unsave" or "Save for later",callback=save},
                chapters,choice("Download",function() rr:processFiction(r.id) end),
            }
        end
        local footer=actionBar(actions)
        page.footer=footer
        local cover=coverWidget(image,cw,ch)
        if not cover then
            cover=Frame:new{width=cw,height=ch,padding=px(6),bordersize=px(1),margin=0,
                require("ui/widget/container/centercontainer"):new{
                    dimen=Geom:new{w=cw-px(14),h=ch-px(14)},
                    text("Royal Road",15,true,cw-px(16),BB.COLOR_DARK_GRAY)}}
        end
        local facts={}
        if d.rating then facts[#facts+1]=string.format("★ %.2f",d.rating) end
        if d.status then facts[#facts+1]=d.status end
        local col=width-cw-pad
        local heading=V:new{align="left",text(d.title,20,true,col)}
        if d.author and d.author~="" then
            table.insert(heading,space(3));table.insert(heading,text("by "..d.author,15,false,col))
        end
        if story then
            facts[#facts+1]=#(story.chapter_urls or {}).." downloaded"
            if story.excluded then facts[#facts+1]="Updates off" end
            if (story.unread_new_count or 0)>0 then facts[#facts+1]="+"..story.unread_new_count.." new" end
        end
        if #facts>0 then
            table.insert(heading,space(7));table.insert(heading,text(table.concat(facts,"   ·   "),13,true,col))
        end
        local body=V:new{align="left",space(8),H:new{align="top",cover,Inset:new{width=pad},heading}}
        local function add(widget) table.insert(body,widget) end
        if #d.tags>0 then add(space(7));add(text(table.concat(d.tags,"   ·   "),13,true)) end
        add(space(9));add(rule(width));add(space(7));add(text("Synopsis",17,true));add(space(4))
        add(text(d.synopsis,15,false))
        add(space(9));add(rule(width));add(space(7))
        add(text(d.count and (d.count.." chapters") or "Chapters",17,true))
        for n=1,math.min(3,#d.chapters) do
            add(space(4));add(text(n..".   "..d.chapters[n].title,14,false))
        end
        if #d.chapters>3 then
            add(space(5));add(text("Latest   ·   "..d.chapters[#d.chapters].title,13,true))
        end
        add(space(6));add(text(#d.chapters>0 and "Tap Chapters below to browse and preview." or "Chapter list unavailable.",12,false,nil,BB.COLOR_DARK_GRAY))
        add(space(11))
        local view=Scroll:new{show_parent=page,swipe_full_view=false,
            dimen=Geom:new{w=w,h=h-header:getSize().h-footer:getSize().h-2*px(1)},
            H:new{align="top",Inset:new{width=pad},body,Inset:new{width=pad}}}
        if device.input and device.input.group then
            local keys=device.input.group
            page.key_events={Back={{keys.Back}},DetailNext={{keys.PgFwd}},DetailPrev={{keys.PgBack}}}
            page.onDetailNext=function() view:onScrollPageDown();return true end
            page.onDetailPrev=function() view:onScrollPageUp();return true end
        end
        page[1]=Frame:new{width=w,height=h,padding=0,margin=0,bordersize=0,background=BB.COLOR_WHITE,
            V:new{align="left",header,rule(w),view,rule(w),footer}}
        page.onCloseWidget=function(this) this:free(true) end
        UI:show(page)
        UI:setDirty(page,"full")
    end
    local tracked=(rr.downloaded_stories or {})[r.id]
    local localImage=localCover(rr,r)
    if not Network:isOnline() and (tracked or self.saved[r.id]) then return show(nil,localImage) end
    request(function()
        local html=rr:fetchPage(base.."/fiction/"..r.id)
        r.cover=(html and rr:extractCoverURL(html)) or r.cover
        local data=localImage
        if not data and covers.allowed(r.cover) then
            local ok,img=pcall(rr.fetchImage,rr,r.cover)
            if ok and img then data=img;covers.store(r.id,img) end
        end
        return function() show(html,data) end
    end)
end

function Shelf:openSaved()
    local books={}
    for _,r in pairs(self.saved) do books[#books+1]=r end
    table.sort(books,function(a,b) return a.title:lower()<b.title:lower() end)
    self.list={title="Saved for later",books=books,saved=true}
    self:reset()
    self:results()
end

function Shelf:discover(origin)
    local d
    local rows={}
    for _,feed in ipairs(feeds) do
        local name,slug=feed[1],feed[2]
        rows[#rows+1]={choice(name,function()
            if origin then UI:close(d) end
            self:load{title=name,url=base.."/fictions/"..slug,books={},seen={},page=0}
        end)}
    end
    rows[#rows+1]={choice("Back",function() UI:close(d) end)}
    d=Dialog:new{title="Discover",title_align="center",buttons=rows}
    UI:show(d)
end

function Shelf:formatOptions()
    local d
    local format=G_reader_settings:readSetting("rr_new_format","epub")
    local function choose(value)
        G_reader_settings:saveSetting("rr_new_format",value)
        G_reader_settings:flush()
        UI:close(d)
        note("New books will use "..value:upper()..". Existing books keep their format.")
    end
    d=Dialog:new{title="Format for new downloads",buttons={
        {choice((format=="epub" and "✓ " or "").."EPUB",function() choose("epub") end)},
        {choice((format=="kepub" and "✓ " or "").."KEPUB (experimental)",function() choose("kepub") end)},
        {choice("Back",function() UI:close(d) end)},
    }}
    UI:show(d)
end

function Shelf:prepareImport()
    local f=io.open("/mnt/onboard/.adds/koreader/settings/rr-import.pending","r")
    if not f then return end
    f:close()
    local helper="/mnt/onboard/.adds/koreader/plugins/royalroad.koplugin/royalroad/rr-import.sh"
    os.execute("sh "..helper.." </dev/null >/tmp/rr-import.log 2>&1 &")
end

function Shelf:init()
    UI:nextTick(function()
        local rr=self.ui.royalroad
        if not rr then return end
        self.views={}
        self.rr=rr
        covers.sweep(0)
        self.store=require("luasettings"):open(require("datastorage"):getSettingsDir().."/koboshelf.lua")
        self.saved=self.store:readSetting("stories",{})
        Library.install(self)
        -- Keep discovery available after closing the launcher or starting from Tools.
        rr.openShelfStory=function(_,story,source)
            local r={id=story.fiction_id,title=story.title,author=story.author,tags=story.tags or {},
                chapters=story.chapters,rating=tonumber(story.rating),status=story.status}
            self:detail({r},1,false,source)
        end
        rr.openShelfDiscover=function() self:discover() end
        if os.getenv("RR_KOBO_SHELF")~="1" or self.ui.document then return end
        rr:_loadQueue()
        local function summary()
            local state=rr._active_story
            local n=#(rr._download_queue or {})
            if state then
                return "Downloads   ·   "..#state.chapters_data.." / "..state.total_chapters.." chapters   ·   "..n.." waiting"
            end
            if n>0 then return "Download queue   ·   "..n.." waiting" end
            return "Download queue   ·   Empty"
        end
        local function counts()
            local books,saved=0,0
            for _,r in pairs(rr.downloaded_stories or {}) do if not r.missing then books=books+1 end end
            for _ in pairs(self.saved) do saved=saved+1 end
            return "My library   ·   "..books,"Saved   ·   "..saved
        end
        local function shortcut(index)
            local feed=feeds[index]
            return choice(feed[1],function()
                self:load{title=feed[1],url=base.."/fictions/"..feed[2],books={},seen={},page=0}
            end)
        end
        local function action(id,text,cb) return {id=id,text=text,callback=cb} end
        local library,saved=counts()
        local d
        d=Dialog:new{title="Royal Road",title_align="center",use_info_style=false,buttons={
            {choice("Search stories",function() self:switch("Search") end),choice("Brightness",function() require("device"):showLightDialog() end)},
            {shortcut(1),shortcut(2)},
            {shortcut(3),choice("All lists",function() self:discover() end)},
            {},
            {action("saved",saved,function() self:switch("Saved") end),action("library",library,function() self:switch("Library") end)},
            {action("queue",summary(),function() self:switch("Downloads") end)},
            {choice("Check for updates",function() rr:checkForUpdates() end),choice("Add by URL or ID",function() rr:downloadStory() end)},
            {choice("Book format",function() self:formatOptions() end),choice("Cover cache",function() self:coverOptions() end)},
            {choice("Return to Kobo",function()
                if rr._download_active then return rr:showDownloadStatus() end
                self:prepareImport()
                UI:close(d)
                UI:broadcastEvent(Event:new("Exit"))
            end)},
        }}
        UI:show(d)
        local function refresh()
            if not UI:isWidgetShown(d) then return end
            if UI:getNthTopWidget()==d then
                local lib,bookmarks=counts()
                for id,text in pairs({library=lib,saved=bookmarks,queue=summary()}) do
                    local button=d:getButtonById(id)
                    if button and button.text~=text then
                        button:setText(text,button.width)
                        UI:setDirty(d,"ui")
                    end
                end
            end
            UI:scheduleIn(4,refresh)
        end
        UI:scheduleIn(4,refresh)
    end)
end
return Shelf
