local UI = require("ui/uimanager")
local Device = require("device")
local Network = require("ui/network/manager")
local Event = require("ui/event")
local Font = require("ui/font")
local BB = require("ffi/blitbuffer")
local Geom = require("ui/geometry")
local Gesture = require("ui/gesturerange")
local Input = require("ui/widget/container/inputcontainer")
local Frame = require("ui/widget/container/framecontainer")
local Center = require("ui/widget/container/centercontainer")
local Buttons = require("ui/widget/buttontable")
local Text = require("ui/widget/textwidget")
local V = require("ui/widget/verticalgroup")
local H = require("ui/widget/horizontalgroup")
local Gap = require("ui/widget/verticalspan")
local Line = require("ui/widget/linewidget")
local covers = require("rrcovers")
local widgets = require("rrshelfui")
local Home = {}
local risingURL = "https://www.royalroad.com/fictions/rising-stars"

-- Only store display metadata. Never persist image data, chapters or queue objects.
function Home.record(shelf,r,d)
    local history=shelf.recent
    if not history then return end
    for i=#history,1,-1 do
        if tostring(history[i].id)==tostring(r.id) then table.remove(history,i) end
    end
    table.insert(history,1,{id=r.id,title=d.title,author=d.author,cover=r.cover,
        rating=d.rating,chapters=d.count,status=d.status,tags=d.tags})
    while #history>12 do table.remove(history) end
    shelf.store:saveSetting("recent",history)
    shelf.store:flush()
    if shelf.home then shelf.home.changed=true end
end

local function status(rr)
    local active=rr._active_story
    local queue=rr._download_queue or {}
    local paused=0
    for _,job in ipairs(queue) do if job.paused then paused=paused+1 end end
    local waiting=#queue-paused
    local parts={}
    if active then
        parts[1]=#active.chapters_data.." / "..active.total_chapters.." chapters"
    end
    if waiting>0 then parts[#parts+1]=waiting.." waiting" end
    if paused>0 then parts[#parts+1]=paused.." paused" end
    if #parts==0 then
        local count=0
        for _,story in pairs(rr.downloaded_stories or {}) do
            count=count+(story.unread_new_count or 0)
        end
        if count>0 then return count.." new chapters in Library", "Library" end
        return "Downloads   ·   Queue empty","Downloads"
    end
    return table.concat(parts,"   ·   "),"Downloads"
end

local function settings(shelf)
    local rows={}
    local function add(title,fn)
        rows[#rows+1]=widgets.item(title,function(m) UI:close(m);fn() end)
    end
    add("Check for updates",function() shelf.rr:checkForUpdates() end)
    add("Add by URL or ID",function() shelf.rr:downloadStory() end)
    add("Book format",function() shelf:formatOptions() end)
    add("Cover cache",function() shelf:coverOptions();shelf.home.changed=true end)
    add("Clear recently viewed",function()
        UI:show(require("ui/widget/confirmbox"):new{
            text="Clear recently viewed stories? Saved and downloaded books will stay on your Kobo.",
            ok_text="Clear history",ok_callback=function()
                shelf.recent={}
                shelf.store:saveSetting("recent",{})
                shelf.store:flush()
                shelf.home.changed=true
            end})
    end)
    widgets.menu("Royal Road",rows)
end

local function history(shelf)
    local rows={}
    for i,r in ipairs(shelf.recent) do
        rows[i]=widgets.item(r.title,function(m)
            UI:close(m)
            shelf:detail({r},1,false,shelf.home)
        end,r.author)
    end
    widgets.menu("Recently viewed",rows)
end

function Home.risingList(shelf)
    local list={title="Rising Stars",url=risingURL,books={},seen={},page=0}
    for _,book in ipairs(shelf.home and shelf.home.rising or {}) do
        list.books[#list.books+1]=book
        list.seen[book.id]=true
    end
    if #list.books>0 then list.page=1 end
    return list
end

function Home.showRising(shelf)
    local list=Home.risingList(shelf)
    if #list.books==0 then return shelf:load(list) end
    shelf:remember()
    shelf.list=list
    shelf:reset()
    shelf:results()
end

local function px(n) return Device.screen:scaleBySize(n) end
local function label(text,size,width,bold)
    return Text:new{text=text,face=Font:getFace("cfont",size),max_width=width,bold=bold}
end
local function centered(w,h,child)
    return Center:new{dimen=Geom:new{w=w,h=h},child}
end
local function button(text,fn)
    return {text=text,font_size=14,callback=fn}
end

local function card(shelf,page,book,w,h)
    local title=label(book.title,15,w-px(10),true)
    local byline=book.author or (book.chapters and book.chapters.." chapters") or "Royal Road"
    local author=label(byline,12,w-px(10),false)
    local textHeight=title:getSize().h+author:getSize().h+px(5)
    local cw=math.floor(math.min(w-px(20),(h-textHeight-px(10))/1.5))
    local content=V:new{align="center"}
    if cw>px(26) then
        local cover=page.getCover(book,cw,math.floor(cw*1.5))
        if not cover then
            cover=Frame:new{margin=0,bordersize=px(1),padding=0,
                centered(cw,math.floor(cw*1.5),label("RR",16,cw,true))}
            if covers.allowed(book.cover) then page.pending[#page.pending+1]=book end
        end
        table.insert(content,cover)
        table.insert(content,Gap:new{width=px(4)})
    end
    table.insert(content,title)
    table.insert(content,author)
    local dimen=Geom:new{w=w,h=h}
    local tile=Input:new{dimen=dimen,centered(w,h,content)}
    tile.ges_events={OpenStory={Gesture:new{ges="tap",range=dimen}}}
    tile.onOpenStory=function()
        shelf:detail({book},1,false,page)
        return true
    end
    return tile
end

-- Recent visits take priority. Fill free positions with local books before
-- consulting Saved, without inserting suggestions into the user's history.
local function personalBooks(shelf)
    local books,seen={},{}
    local function add(book)
        local key=tostring(book.id)
        if #books<3 and not seen[key] then
            seen[key]=true
            books[#books+1]=book
        end
    end
    for _,book in ipairs(shelf.recent) do add(book) end
    if #books<3 then
        local localBooks={}
        for id,story in pairs(shelf.rr.downloaded_stories or {}) do
            if story.epub_path and not story.missing and not seen[tostring(id)] then
                localBooks[#localBooks+1]={id=id,title=story.title or "Untitled",author=story.author,
                    cover=story.cover_url,epub_path=story.epub_path,chapters=#(story.chapter_urls or {}),
                    updated=tonumber(story.last_update or story.download_date) or 0,library=true}
            end
        end
        table.sort(localBooks,function(a,b)
            if a.updated~=b.updated then return a.updated>b.updated end
            return a.title<b.title
        end)
        for _,book in ipairs(localBooks) do add(book) end
    end
    if #books<3 then
        local saved={}
        for _,book in pairs(shelf.saved) do saved[#saved+1]=book end
        table.sort(saved,function(a,b) return a.title<b.title end)
        for _,book in ipairs(saved) do add(book) end
    end
    return books
end

local function draw(shelf,page)
    local w,h=Device.screen:getWidth(),Device.screen:getHeight()
    local function bar(entries) return Buttons:new{width=w,buttons={entries}} end
    local function section(name,open,link,more)
        return bar({
            {text=name,font_size=16,font_bold=true,align="left",background=BB.COLOR_GRAY_E,callback=open},
            {text=link.."  ›",font_size=13,width=math.floor(w*0.32),background=BB.COLOR_GRAY_E,callback=more},
        })
    end
    local header=bar({
        button("Light",function() Device:showLightDialog() end),
        button("Settings",function() settings(shelf) end),
        button("Return to Kobo",page.exit),
    })
    local title=label("Royal Road",22,w,true)
    local titleHeight=title:getSize().h+px(10)
    local books=personalBooks(shelf)
    local personal
    if #books>0 then
        local hasHistory=#shelf.recent>0
        local library=next(shelf.rr.downloaded_stories or {})~=nil
        local function openLocal() shelf:switch(library and "Library" or "Saved") end
        personal=section("Your books",openLocal,hasHistory and "History" or (library and "Library" or "Saved"),
            hasHistory and function() history(shelf) end or openLocal)
    end
    local rising=section("Rising Stars",function() Home.showRising(shelf) end,
        "All lists",function() shelf:discover(page) end)
    page.status,page.destination=status(shelf.rr)
    local entry=button(page.status,function() shelf:switch(page.destination) end)
    entry.id="progress"
    local progress=bar({entry})
    page.progress=progress:getButtonById("progress")
    page.queueLabel=page.downloadLabel(shelf.rr)
    local nav=page.navigation()
    -- ButtonTable draws separators within a table, not between independent rows.
    local thickness=math.max(2,px(2))
    local function rule()
        return Line:new{style="solid",background=BB.COLOR_BLACK,dimen=Geom:new{w=w,h=thickness}}
    end
    local room=h-titleHeight-(personal and 5 or 4)*thickness
    for _,widget in ipairs({header,rising,progress,nav}) do room=room-widget:getSize().h end
    if personal then room=room-personal:getSize().h end
    page.pending={}
    local function strip(entries,height,offset)
        local group=H:new{align="center"}
        local width=math.floor(w/3)
        for i=offset,math.min(offset+2,#entries) do
            table.insert(group,card(shelf,page,entries[i],width,height))
        end
        return centered(w,height,group)
    end
    local body=V:new{align="left",centered(w,titleHeight,title),rule(),header,rule()}
    local function append(widget) table.insert(body,widget) end
    if personal then
        local first=math.floor(room/2)
        append(personal)
        append(strip(books,first,1))
        append(rule())
        room=room-first
    end
    append(rising)
    if page.rising then
        if not personal and #page.rising>3 then
            local first=math.floor(room/2)
            append(strip(page.rising,first,1))
            append(strip(page.rising,room-first,4))
        else
            append(strip(page.rising,room,1))
        end
    else
        local hint=page.loading and "Loading Rising Stars…" or "Browse Rising Stars"
        local choices={{button(hint,function() if not page.loading then Home.showRising(shelf) end end)}}
        if not personal then
            table.insert(choices,{button("Search by title",function() shelf:switch("Discover");shelf:findBooks() end),
                button("Browse feeds",function() shelf:discover(page) end)})
        end
        append(centered(w,room,Buttons:new{width=w-px(24),buttons=choices}))
    end
    append(rule())
    append(progress)
    append(rule())
    append(nav)
    if page[1] then page[1]:free(true) end
    page[1]=Frame:new{width=w,height=h,margin=0,bordersize=0,padding=0,background=BB.COLOR_WHITE,body}
    page.changed=false
    UI:setDirty(page,"ui")
end

function Home.show(shelf,getCover,navigation,downloadLabel)
    local rr=shelf.rr
    local page=Input:new{covers_fullscreen=true}
    shelf.home=page
    page.getCover=getCover
    page.navigation=navigation
    page.downloadLabel=downloadLabel
    page.refresh=function()
        if page.closed or UI:getNthTopWidget()~=page then return end
        if page.changed or page.queueLabel~=downloadLabel(rr) then return draw(shelf,page) end
        local text,tab=status(rr)
        if text~=page.status then
            page.status,page.destination=text,tab
            local b=page.progress
            b:setText(text,b.width)
            UI:setDirty(page,function() return "ui",b.dimen end)
        end
    end
    page.exit=function()
        if rr._download_active then rr:showDownloadStatus();return true end
        shelf:prepareImport()
        UI:close(page)
        UI:broadcastEvent(Event:new("Exit"))
        return true
    end
    page.onBack=page.exit
    page.onClose=page.exit
    if Device.input and Device.input.group then page.key_events={Back={{Device.input.group.Back}}} end
    page.onCloseWidget=function(self) self.closed=true;self:free(true) end
    draw(shelf,page)
    UI:show(page)
    local attempted={}
    local function tick()
        if page.closed or not UI:isWidgetShown(page) then return end
        local delay=3
        if UI:getNthTopWidget()==page then
            page.refresh()
            if not rr._download_active and Network:isOnline() then
                if not page.requested then
                    page.requested=true
                    page.loading=true
                    page.changed=true
                    rr:fetchChapterAsync(risingURL,function(html)
                        if page.closed then return end
                        page.loading=false
                        local ok,books=pcall(shelf.parse,shelf,html or "")
                        if ok and #books>0 then page.rising=books end
                        page.changed=true
                    end)
                    delay=0.6
                elseif not covers.busy() and covers.limit()>0 then
                    for _,book in ipairs(page.pending) do
                        if not attempted[book.id] then
                            attempted[book.id]=true
                            covers.fetch(rr,book,function(saved)
                                if saved and not page.closed then page.changed=true end
                            end)
                            delay=0.7
                            break
                        end
                    end
                end
            end
        end
        UI:scheduleIn(delay,tick)
    end
    UI:scheduleIn(0.2,tick)
end

return Home
