-- Library views use the downloader's records as the single source of truth.
-- Display labels and filter state must never be saved into a story record.
local UI = require("ui/uimanager")
local Device = require("device")
local fs = require("libs/libkoreader-lfs")
local view = require("rrshelfui")
local choice, item, menu, note = view.choice, view.item, view.menu, view.note
local Library = {}

local function missing(story)
    return not story.epub_path or fs.attributes(story.epub_path,"mode") ~= "file"
end

local function row(id,story)
    local n = #(story.chapter_urls or {})
    local total = tonumber(story.partial_of)
    local count = total and total>n and (n.." of "..total) or tostring(n)
    local labels = {count.." chapters downloaded"}
    if (story.unread_new_count or 0)>0 then labels[#labels+1]="+"..story.unread_new_count.." new" end
    if story.excluded then labels[#labels+1]="Updates off" end
    return {id=id,fiction_id=id,title=story.title or "Untitled",author=story.author,
        epub_path=story.epub_path,cover=story.cover_url,tags=labels,library=true,
        status=missing(story) and "Missing file" or story.status,
        synopsis=story.description or "Tap for details and chapters",
        unread=story.unread_new_count or 0,chapter_urls=story.chapter_urls,
        last_update=story.last_update,download_date=story.download_date}
end

local function lastRead(book)
    if book.epub_path then
        local ok,ds=pcall(function() return require("docsettings"):open(book.epub_path) end)
        if ok and ds and ds.data then return ds.data.last_read_time or (ds.data.last_xpointer and 1 or 0) end
    end
    return 0
end

function Library.list(shelf)
    local books={}
    local query=(shelf.libraryQuery or ""):lower()
    for id,story in pairs(shelf.rr.downloaded_stories or {}) do
        if ((story.title or "").." "..(story.author or "")):lower():find(query,1,true) then
            books[#books+1]=row(id,story)
        end
    end
    local mode=shelf.librarySort or "new"
    if mode=="new" then
        table.sort(books,function(a,b)
            if (a.unread>0)~=(b.unread>0) then return a.unread>0 end
            return a.title:lower()<b.title:lower()
        end)
    else
        require("royalroad/sorting").sortDownloads(books,mode,lastRead)
    end
    return {tab="Library",title=query=="" and "Library" or "Library · "..shelf.libraryQuery,
        books=books,offline=true,filtered=query~=""}
end

local function reload(shelf)
    if shelf.list and shelf.list.tab=="Library" and shelf.resultsMenu and not shelf.resultsMenu.closed then
        shelf:switch("Library",true)
    end
end

local function filter(shelf)
    local dialog
    local function apply(value)
        UI:close(dialog)
        shelf.libraryQuery=value
        shelf.resultsMenu.page=1
        reload(shelf)
    end
    dialog=require("ui/widget/inputdialog"):new{title="Find in Library",input=shelf.libraryQuery or "",
        input_hint="Title or author",buttons={{
            choice("Clear",function() apply("") end),
            choice("Cancel",function() UI:close(dialog) end),
            {text="Find",is_enter_default=true,callback=function() apply(dialog:getInputText():match("^%s*(.-)%s*$")) end}
        }}}
    UI:show(dialog)
    dialog:onShowKeyboard()
end

local function sort(shelf)
    local rows={}
    for _,mode in ipairs({{"new","New chapters first"},{"title","Title A–Z"},{"date","Recently downloaded"},
        {"updated","Recently updated"},{"chapters","Most chapters"},{"lastread","Last read in KOReader"}}) do
        rows[#rows+1]=item(mode[2],function(m)
            UI:close(m)
            shelf.librarySort=mode[1]
            shelf.store:saveSetting("library_sort",mode[1])
            shelf.store:flush()
            shelf.resultsMenu.page=1
            reload(shelf)
        end,(shelf.librarySort or "new")==mode[1] and "✓" or nil)
    end
    menu("Sort Library",rows)
end

local function tools(shelf)
    local rows={}
    for _,a in ipairs({{"Add by URL or ID","downloadStory"},{"Bulk import","bulkImport"},{"Batch actions","showBatchActions"},
        {"Export reading list","exportReadingList"},{"Open downloads folder","openDownloadsFolder"},
        {"Settings","showSettings"},{"About","showAbout"}}) do
        rows[#rows+1]=item(a[1],function(m) UI:close(m);shelf.rr[a[2]](shelf.rr) end)
    end
    menu("Library tools",rows)
end

function Library.toolbar(shelf,add)
    add("Check updates",function() shelf.rr:checkForUpdates() end)
    add(shelf.list.filtered and "Find •" or "Find",function() filter(shelf) end)
    add("Sort",function() sort(shelf) end)
    add("Tools",function() tools(shelf) end)
end

local function updates(rr,books)
    local selected={}
    local function draw(page)
        local rows={}
        local function enqueue(m,selection)
            if selection and not next(selection) then return note("Select a story first.") end
            UI:close(m)
            for i,book in ipairs(books) do
                if not selection or selection[i] then rr:updateStory(book.fiction_id,book.current_urls) end
            end
        end
        if #books>1 then
            rows[1]=item("Update all",function(m) enqueue(m) end,tostring(#books))
            rows[2]=item("Update selected",function(m) enqueue(m,selected) end)
        end
        for i,book in ipairs(books) do
            rows[#rows+1]=item((selected[i] and "✓ " or "")..(#books==1 and "Update " or "")..book.title,function(m)
                UI:close(m)
                if #books==1 then return rr:updateStory(book.fiction_id,book.current_urls) end
                selected[i]=not selected[i] or nil
                draw(m.page)
            end,book.new_chapters>0 and ("+"..book.new_chapters.." chapters") or "New cover")
        end
        local m=menu("Available updates",rows)
        if page and page>1 then m:onGotoPage(page) end
    end
    draw()
end

local function check(rr,id,story)
    view.request(function()
        local update,failed=rr:_computeStoryUpdate(id,story)
        return function()
            if failed then return note("Could not check this book. Try again online.") end
            if rr.downloaded_stories[id]~=story then return note("Book changed. Reopen it to check again.") end
            rr:clearNewBadges({[id]=true})
            if update then updates(rr,{update}) else note("This book is up to date.") end
        end
    end)
end

local function canChange(rr,id,story)
    if rr.downloaded_stories[id]~=story then
        note("Book changed. Please reopen it.")
        return false
    end
    local function matches(job) return job and tostring(job.fiction_id)==tostring(id) end
    local busy=matches(rr._active_story)
    for _,job in ipairs(rr._download_queue or {}) do busy=busy or matches(job) end
    if busy then note("Finish or cancel this book’s download first.") end
    return not busy
end

local function actions(shelf,id,story,close,save)
    local rr=shelf.rr
    local rows={}
    local function add(label,fn)
        rows[#rows+1]=item(label,function(m)
            UI:close(m)
            if rr.downloaded_stories[id]~=story then
                close()
                return note("Book changed. Please reopen it.")
            end
            fn()
        end)
    end
    add(shelf.saved[id] and "Remove from Saved" or "Save for later",save)
    if not missing(story) then
        add("Check for updates",function() check(rr,id,story) end)
        if require("royalroad/urls").hasDuplicateKeys(story.chapter_urls or {}) then
            add("Repair duplicate chapters",function() if canChange(rr,id,story) then close();rr:repairStoryDuplicates(id) end end)
        end
        add("Open in KOReader",function()
            close()
            if rr._last_read_cache then rr._last_read_cache[id]=nil end
            UI:scheduleIn(0.1,function() require("apps/reader/readerui"):showReader(story.epub_path) end)
        end)
    end
    add(story.excluded and "Include in updates" or "Exclude from updates",function()
        story.excluded=not story.excluded or nil
        rr:saveSettings()
        close()
        reload(shelf)
    end)
    if story.unread_new_count then
        add("Clear new chapter badge",function() rr:clearNewBadges({[id]=true});close();reload(shelf) end)
    end
    if Device:canOpenLink() then
        add("Open on Royal Road",function() Device:openLink("https://www.royalroad.com/fiction/"..id) end)
    end
    add("Remove from tracking · keep file",function()
        UI:show(require("ui/widget/confirmbox"):new{
            text="Stop tracking "..story.title.."? The book file will stay on your Kobo.",
            ok_text="Stop tracking",ok_callback=function()
                if not canChange(rr,id,story) then return end
                close()
                rr:removeFromTracking(id)
            end})
    end)
    add("Delete and redownload",function() if canChange(rr,id,story) then close();rr:deleteAndRedownload(id) end end)
    if not missing(story) then
        add("Delete book and tracking",function() if canChange(rr,id,story) then close();rr:deleteStoryCompletely(id) end end)
    end
    menu("Book actions",rows)
end

function Library.footer(shelf,id,story,close,chapters,save)
    local rr=shelf.rr
    local primary=choice("Check updates",function() check(rr,id,story) end)
    if missing(story) then
        primary=choice("Redownload",function() if canChange(rr,id,story) then close();rr:deleteAndRedownload(id) end end)
    elseif (tonumber(story.partial_of) or 0)>#(story.chapter_urls or {}) then
        primary=choice("Resume",function() close();rr:resumePartialDownload(id) end)
    end
    return {primary,chapters,choice("Book actions",function() actions(shelf,id,story,close,save) end)}
end

function Library.install(shelf)
    local rr=shelf.rr
    shelf.librarySort=shelf.store:readSetting("library_sort","new")
    -- The upstream plugin can still run on its own when KoboShelf is disabled.
    rr.manageDownloads=function() shelf:switch("Library",true) end
    rr.showStoryOptions=function(_,id)
        local story=rr.downloaded_stories[id]
        if story then shelf:detail({row(id,story)},1,false) end
    end
    rr.showUpdateMenu=updates
end

return Library
