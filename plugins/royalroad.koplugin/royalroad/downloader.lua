local ButtonDialog    = require("ui/widget/buttondialog")
local Font            = require("ui/font")
local InfoMessage     = require("ui/widget/infomessage")
local InputDialog     = require("ui/widget/inputdialog")
local UIManager       = require("ui/uimanager")
local lfs             = require("libs/libkoreader-lfs")
local logger          = require("logger")
local socket          = require("socket")
local T               = require("ffi/util").template
local util            = require("util")
local _               = require("gettext")
local NetworkMgr      = require("ui/network/manager")

local widgets        = require("royalroad/widgets")
local C              = require("royalroad/constants")
local extractEpubCover = widgets.extractEpubCover

local M = {}

local SCHEDULE_DELAY       = C.NETWORK.SCHEDULE_DELAY
local YIELD_DELAY          = C.NETWORK.YIELD_DELAY
local MAX_COVER_CACHE      = C.CACHE.MAX_COVERS

function M:downloadStory()
    local function doDownload()
        local input = self.input_dialog:getInputText()
        UIManager:close(self.input_dialog)
        if input and input ~= "" then
            local fiction_id = input:match("/fiction/(%d+)") or input:match("^%s*(%d+)%s*$")
            if fiction_id then
                self:processFiction(fiction_id)
            else
                UIManager:show(InfoMessage:new{
                    text    = _("Invalid input. Enter a fiction ID or a Royal Road URL."),
                    timeout = 4,
                })
            end
        end
    end

    local btn_row = {
        {
            text = _("Cancel"),
            callback = function()
                UIManager:close(self.input_dialog)
            end,
        },
    }
    table.insert(btn_row, {
        text = _("Download"),
        is_enter_default = true,
        callback = doDownload,
    })

    self.input_dialog = InputDialog:new{
        title      = _("Enter Royal Road Fiction ID or URL"),
        input_hint = _("e.g., 73475 or royalroad.com/fiction/73475/..."),
        input_type = "string",
        text_height = Font:getFace("x_smallinfofont").size * 5,
        buttons = { btn_row },
    }
    UIManager:show(self.input_dialog)
    self.input_dialog:onShowKeyboard()
end

function M:_fetchStoryData(fiction_id, opts)
    local fiction_url = C.BASE_URL .. "/fiction/" .. fiction_id
    local story_html = self:fetchPageCached(fiction_url)
    if not story_html then
        if opts.show_progress then
            UIManager:show(InfoMessage:new{ text = _("Failed to fetch story page."), timeout = 5 })
        end
        return nil
    end

    local story_title  = self:extractTitle(story_html)
    local author       = self:extractAuthor(story_html)
    local chapter_urls = self:extractChapterURLs(story_html, fiction_id)
    local cover_url    = self:extractCoverURL(story_html)
    local description  = self:extractDescription(story_html)
    if description and description ~= "" then
        if not self._pending_descriptions then self._pending_descriptions = {} end
        self._pending_descriptions[fiction_id] = description
    end

    if opts.fetch_metadata then
        local rating           = self:extractRating(story_html)
        local status           = self:extractStatus(story_html)
        local word_count       = self:extractWordCount(story_html)
        local last_chapter_date = self:extractLastChapterDate(story_html)
        if rating or status or word_count or last_chapter_date then
            if not self._pending_metadata then self._pending_metadata = {} end
            self._pending_metadata[fiction_id] = {
                rating = rating, status = status,
                word_count = word_count, last_chapter_date = last_chapter_date,
            }
        end
    end

    if not story_title or #chapter_urls == 0 then
        if opts.show_progress then
            UIManager:show(InfoMessage:new{
                text = T(_("Failed to parse story.\nTitle: %1\nChapters: %2"),
                    story_title or "NONE", #chapter_urls),
                timeout = 10,
            })
        end
        return nil
    end

    local cover_image = nil
    if cover_url then
        if opts.show_progress then
            UIManager:show(InfoMessage:new{ text = _("Downloading cover image..."), timeout = 1 })
        end
        local image_data, mime_type, extension = self:fetchImage(cover_url)
        if image_data then
            cover_image = { data = image_data, mime_type = mime_type, extension = extension }
        end
    end

    return {
        story_title   = story_title,
        author        = author,
        chapter_urls  = chapter_urls,
        cover_url     = cover_url,
        cover_image   = cover_image,
    }
end

function M:processFiction(fiction_id)
    NetworkMgr:runWhenOnline(function()
        logger.info("Royal Road: Processing fiction ID:", fiction_id)

        if self.downloaded_stories[fiction_id] then
            local story = self.downloaded_stories[fiction_id]
            local already_dialog
            local buttons = {}

            if story.queued_chapter_urls and #story.queued_chapter_urls > #(story.chapter_urls or {}) then
                local remaining = #story.queued_chapter_urls - #(story.chapter_urls or {})
                table.insert(buttons, {{
                    text = T(_("Resume (%1 chapters left)"), remaining),
                    callback = function()
                        UIManager:close(already_dialog)
                        UIManager:scheduleIn(SCHEDULE_DELAY, function()
                            self:resumeDownload(fiction_id)
                        end)
                    end,
                }})
            end

            table.insert(buttons, {{
                text = _("Check for updates"),
                callback = function()
                    UIManager:close(already_dialog)
                    UIManager:scheduleIn(SCHEDULE_DELAY, function()
                        self:checkSingleStoryForUpdates(fiction_id)
                    end)
                end,
            }})
            table.insert(buttons, {{
                text = _("Re-download"),
                callback = function()
                    UIManager:close(already_dialog)
                    UIManager:scheduleIn(SCHEDULE_DELAY, function()
                        self:deleteAndRedownload(fiction_id)
                    end)
                end,
            }})
            table.insert(buttons, {{
                text = _("Cancel"),
                callback = function() UIManager:close(already_dialog) end,
            }})

            already_dialog = ButtonDialog:new{
                title   = T(_("%1\nalready downloaded."), story.title or fiction_id),
                buttons = buttons,
            }
            UIManager:show(already_dialog)
            return
        end

        UIManager:show(InfoMessage:new{ text = T(_("Fetching story %1..."), fiction_id), timeout = 2 })

        local data = self:_fetchStoryData(fiction_id, { show_progress = true, fetch_metadata = true })
        if not data then return end

        logger.info("Royal Road: Cover URL:", data.cover_url or "none found")

        local chapter_urls  = data.chapter_urls
        local total_available = #chapter_urls

        self:showChapterRangeDialog(fiction_id, data.story_title, data.author, chapter_urls, data.cover_image, data.cover_url, total_available)
    end)
end

function M:_resumeWithCandidateUrls(fiction_id, candidate_urls)
    local story = self.downloaded_stories[fiction_id]
    if not story then return end

    local fetched_set = {}
    for _, u in ipairs(story.chapter_urls or {}) do fetched_set[u] = true end

    local has_missing = false
    for _, u in ipairs(candidate_urls) do
        if not fetched_set[u] then has_missing = true; break end
    end

    if not has_missing then
        story.partial_of = nil
        story.queued_chapter_urls = nil
        self:saveSettings()
        UIManager:show(InfoMessage:new{
            text    = T(_("%1 is already complete."), story.title),
            timeout = 3,
        })
        return
    end

    logger.info("Royal Road: Resuming download for", fiction_id, "with", #candidate_urls, "candidate URLs")
    self:updateStory(fiction_id, candidate_urls)
end

function M:resumeDownload(fiction_id)
    local story = self.downloaded_stories[fiction_id]
    if not story or not story.queued_chapter_urls then return end
    self:_resumeWithCandidateUrls(fiction_id, story.queued_chapter_urls)
end

function M:processFictionAll(fiction_id)
    NetworkMgr:runWhenOnline(function()
        logger.info("Royal Road: Bulk processing fiction ID:", fiction_id)

        if self.downloaded_stories[fiction_id] then
            UIManager:scheduleIn(SCHEDULE_DELAY, function()
                self:checkSingleStoryForUpdates(fiction_id)
            end)
            return
        end

        UIManager:show(InfoMessage:new{ text = T(_("Fetching story %1..."), fiction_id), timeout = 2 })

        local data = self:_fetchStoryData(fiction_id, {})
        if not data then return end

        self:queueDownload(fiction_id, data.story_title, data.author, data.chapter_urls, data.cover_image, data.cover_url, nil)
    end)
end

function M:showChapterRangeDialog(fiction_id, story_title, author, chapter_urls, cover_image, cover_url, total_available)
    local function doDownload(from_ch, to_ch)
        local selected_urls = {}
        for i = from_ch, to_ch do
            table.insert(selected_urls, chapter_urls[i])
        end
        local partial_of = (to_ch < total_available) and total_available or nil

        UIManager:show(InfoMessage:new{
            text    = T(_("Found: %1\nBy: %2\nChapters: %3-%4 of %5\n\nDownloading..."),
                        story_title, author or "Unknown", from_ch, to_ch, total_available),
            timeout = 1,
        })

        UIManager:scheduleIn(SCHEDULE_DELAY, function()
            self:queueDownload(fiction_id, story_title, author, selected_urls, cover_image, cover_url, partial_of)
        end)
    end

    -- InputDialog measures the keyboard and keeps its field and buttons above it.
    -- Keep the title short so a long story name cannot push the field offscreen.
    local dialog
    local function close()
        UIManager:close(dialog)
        UIManager:setDirty(nil, "full")
    end
    local function download()
        -- Read text, not getInputValue(): a numeric keyboard still accepts ranges.
        local raw = dialog:getInputText():match("^%s*(.-)%s*$")
        raw = raw:gsub("–", "-"):gsub("−", "-")
        local first, last = raw:match("^(%d+)%s*%-%s*(%d+)$")
        first, last = tonumber(first), tonumber(last)
        if raw:match("^%d+$") then
            first, last = math.max(1, total_available - tonumber(raw) + 1), total_available
        end
        if not first or first < 1 or first > last or last > total_available then
            UIManager:show(InfoMessage:new{
                text = T(_("Enter a range from 1 to %1 or a positive number of recent chapters."), total_available),
                timeout = 3,
            })
            return
        end
        close()
        doDownload(first, last)
    end
    dialog = InputDialog:new{
        title = T(_("Select chapters · %1 available"), total_available),
        description = _("1-20 selects a range. 20 selects the last 20."),
        input = "1-" .. total_available,
        input_type = "number",
        condensed = true,
        enter_callback = function() dialog:onCloseKeyboard() end,
        buttons = {{
            { id = "close", text = _("Cancel"), callback = close },
            { text = _("Keyboard"), callback = function()
                if dialog:isKeyboardVisible() then dialog:onCloseKeyboard()
                else dialog:onShowKeyboard() end
            end },
            { text = _("Download"), callback = download },
        }},
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

-- Persist work independently of the library. Completed chapters are appended
-- separately so a long serial never needs to be rewritten for each request.
local function writeSnapshot(path,data)
    local f=assert(io.open(path..".tmp","wb"))
    local ok=f:write(data)
    assert(f:close() and ok)
    assert(os.rename(path..".tmp",path))
end
local function readFile(path)
    local f=io.open(path,"rb")
    if not f then return end
    local data=f:read("*a")
    f:close()
    return data
end
local function jobPath(self,job)
    local id=tostring(job.fiction_id)
    assert(id:match("^%d+$"))
    return self._queuePath.."."..id
end
-- Read saved cover bytes only for a visible queue row or a resumed job.
function M:queueCover(job)
    if job.cover_image and job.cover_image.data then return job.cover_image.data end
    if self._queuePath and tostring(job.fiction_id):match("^%d+$") then
        return readFile(jobPath(self,job)..".cover")
    end
end

function M:_loadQueue()
    if self._queueLoaded then return end
    self._queueLoaded=true
    self._download_queue=self._download_queue or {}
    if not self.settings and not self._queuePath then return end
    self._queuePath=self._queuePath or require("datastorage"):getSettingsDir().."/royalroad-queue.json"
    local data=readFile(self._queuePath)
    if not data then return end
    local ok,entries=pcall(function() return require("json").decode(data) end)
    if not ok or type(entries)~="table" then
        os.rename(self._queuePath,self._queuePath..".unreadable")
        UIManager:show(InfoMessage:new{text="Saved queue unreadable. A backup was kept."})
        return
    end
    for _,job in ipairs(entries) do
        if type(job)=="table" and tostring(job.fiction_id):match("^%d+$")
           and type(job.chapter_urls)=="table" and type(job.story_title)=="string" then
            job.paused=true
            if job.update then job.update={} end
            table.insert(self._download_queue,job)
        end
    end
end
function M:_storeQueue()
    if not self._queuePath then return true end
    local entries={}
    local function record(job)
        if not job then return end
        entries[#entries+1]={fiction_id=job.fiction_id,story_title=job.story_title,author=job.author,
            chapter_urls=job.chapter_urls,cover_url=job.cover_url,partial_of=job.partial_of,
            update=job.update and true or false,progress=job.progress}
    end
    record(self._runningJob)
    for _,job in ipairs(self._download_queue or {}) do record(job) end
    local ok=pcall(function() writeSnapshot(self._queuePath,require("json").encode(entries)) end)
    if not ok and not self._queueWarning then
        self._queueWarning=true
        UIManager:show(InfoMessage:new{text="Queue could not be saved. Check free space."})
    end
    return ok
end
function M:_discardCheckpoint(job)
    if not self._queuePath or not job then return end
    local path=jobPath(self,job)
    os.remove(path..".chapters")
    os.remove(path..".cover")
end
function M:_checkpoint(state,url)
    local job=self._runningJob
    if not job then return end
    job.progress=#state.chapters_data
    if not self._queuePath then return end
    local ok=pcall(function()
        local data=require("json").encode({url=url,chapter=state.chapters_data[job.progress]})
        local f=assert(io.open(jobPath(self,job)..".chapters","ab"))
        local written=f:write(data,"\n")
        assert(f:close() and written)
    end)
    if not ok then
        state.pause_requested=true
        UIManager:show(InfoMessage:new{text="Download paused. Check free space before resuming."})
    end
end
function M:_restoreChapters(state,urls)
    if not self._queuePath or not self._runningJob then return 1 end
    local path=jobPath(self,self._runningJob)..".chapters"
    local f=io.open(path,"rb")
    if not f then return 1 end
    local json=require("json")
    local valid={}
    local broken=false
    for line in f:lines() do
        local ok,v=pcall(function() return json.decode(line) end)
        if not ok or type(v)~="table" or v.url~=urls[#valid+1] or type(v.chapter)~="table"
            or type(v.chapter.content)~="string" or type(v.chapter.title)~="string" then
            broken=true; break
        end
        valid[#valid+1]=line
        table.insert(state.chapters_data,v.chapter)
    end
    f:close()
    if broken then
        local ok=pcall(writeSnapshot,path,#valid>0 and table.concat(valid,"\n").."\n" or "")
        if not ok then state.pause_requested=true end
    end
    return #valid+1
end
function M:_pauseAtBoundary(state)
    if state.cancelled or not state.pause_requested or self._active_story~=state then return false end
    local job=self._runningJob
    job.paused=true
    job.progress=#state.chapters_data
    table.insert(self._download_queue,1,job)
    self._runningJob=nil
    self._active_story=nil
    self._download_active=false
    self:allowScreenSleep()
    self:_storeQueue()
    self:_processDownloadQueue()
    return true
end
function M:_startWaiting()
    if self._download_active then return end
    local function start()
        if not self._download_active then self:_processDownloadQueue() end
    end
    NetworkMgr:runWhenOnline(start)
end

function M:queueDownload(fiction_id, story_title, author, chapter_urls, cover_image, cover_url, partial_of, update)
    self:_loadQueue()
    local function duplicate(item)
        if item and tostring(item.fiction_id) == tostring(fiction_id) then
            UIManager:show(InfoMessage:new{text="Already downloading or queued", timeout=2})
            return true
        end
    end
    if duplicate(self._active_story) then return end
    for _, item in ipairs(self._download_queue) do if duplicate(item) then return end end
    table.insert(self._download_queue, {
        update        = update,
        fiction_id    = fiction_id,
        story_title   = story_title,
        author        = author,
        chapter_urls  = chapter_urls,
        cover_image   = cover_image,
        cover_url     = cover_url,
        partial_of    = partial_of,
    })
    local added=self._download_queue[#self._download_queue]
    self:_discardCheckpoint(added)
    if self._queuePath and cover_image and cover_image.data then
        pcall(writeSnapshot,jobPath(self,added)..".cover",cover_image.data)
    end
    self:_storeQueue()
    if not self._download_active then
        self:_processDownloadQueue()
    else
        UIManager:show(InfoMessage:new{
            text = T(_("Queued: %1\n(%2 items in queue)"), story_title, #self._download_queue),
            timeout = 3,
        })
    end
end

function M:_processDownloadQueue()
    if not self._download_queue or #self._download_queue == 0 then
        self._download_active = false
        return
    end
    if self._active_story then return end
    local index
    for i,job in ipairs(self._download_queue) do if not job.paused then index=i; break end end
    if not index then self._download_active=false; return end
    self._download_active = true
    local item = table.remove(self._download_queue, index)
    self._runningJob=item
    if self._queuePath and not item.cover_image then
        local data=self:queueCover(item)
        if data then item.cover_image={data=data} end
    end
    self:_storeQueue()
    if item.update then return self:_runQueuedUpdate(item) end
    self:downloadChapters(item.fiction_id, item.story_title, item.author,
        item.chapter_urls, item.cover_image, item.cover_url, item.partial_of)
end

function M:_onDownloadComplete()
    local state = self._active_story
    self._last_result = (state.cancelled and "Cancelled: " or "Finished: ") .. state.story_title
        .. "\nFailed chapters: " .. state.failed_chapters
    if state.outcome then self._last_result = state.outcome .. state.story_title end
    local finished=self._runningJob
    self._runningJob=nil
    if self:_storeQueue() then self:_discardCheckpoint(finished) end
    self._active_story = nil
    self._download_active = self._download_queue and #self._download_queue > 0 or false
    if self._page_cache then
        -- Evict entries cached before this download started so stale
        -- story pages get re-fetched on next update check.
        local deadline = self._download_start_time or os.time()
        for url, entry in pairs(self._page_cache) do
            if entry.time < deadline then
                self._page_cache[url] = nil
            end
        end
    end
    if self.manage_menu then
        self:refreshManageMenu()
    end
    if self._download_queue and #self._download_queue > 0 then
        UIManager:scheduleIn(1, function() self:_processDownloadQueue() end)
    end
end

function M:cachedExtractCover(fiction_id, epub_path)
    if not self._cover_bb_cache then
        self._cover_bb_cache = {}
        self._cover_bb_order = {}
    end
    if self._cover_bb_cache[fiction_id] then
        return self._cover_bb_cache[fiction_id]
    end

    local function cacheBB(bb)
        local MAX_COVERS = MAX_COVER_CACHE
        if #self._cover_bb_order >= MAX_COVERS then
            local oldest = table.remove(self._cover_bb_order, 1)
            local old_bb = self._cover_bb_cache[oldest]
            if old_bb then old_bb:free() end
            self._cover_bb_cache[oldest] = nil
        end
        self._cover_bb_cache[fiction_id] = bb
        table.insert(self._cover_bb_order, fiction_id)
    end

    local disk_path = self.cover_cache_dir .. "/" .. fiction_id .. ".png"
    local f = io.open(disk_path, "rb")
    if f then
        f:close()
        local ok, RenderImage = pcall(require, "ui/renderimage")
        if ok then
            local bb = RenderImage:renderImageFile(disk_path, false)
            if bb then
                cacheBB(bb)
                return bb
            end
        end
    end

    local bb = extractEpubCover(epub_path)
    if bb then
        cacheBB(bb)
        local ok, err = util.makePath(self.cover_cache_dir)
        if ok or not err then
            pcall(function() bb:writePNG(disk_path, false) end)
        end
    end
    return bb
end

function M:_invalidateCoverCache(fiction_id)
    if self._cover_bb_cache and fiction_id then
        local bb = self._cover_bb_cache[fiction_id]
        if bb then bb:free() end
        self._cover_bb_cache[fiction_id] = nil
        if self._cover_bb_order then
            for i, id in ipairs(self._cover_bb_order) do
                if id == fiction_id then
                    table.remove(self._cover_bb_order, i)
                    break
                end
            end
        end
    end
    if self.cover_cache_dir and fiction_id then
        os.remove(self.cover_cache_dir .. "/" .. fiction_id .. ".png")
    end
end

-- Use an anonymous temporary file so large responses cannot fill a pipe.
-- Only the parent updates the UI, queue, and EPUB.
local process = require("ffi/util")
function M:fetchChapterAsync(url, finish)
    local result = io.tmpfile()
    local function fallback()
        local ok, html = pcall(self.fetchPage, self, url)
        finish(ok and html or nil)
    end
    if not result then return fallback() end
    local pid = process.runInSubProcess(function()
        -- Never open network dialogs or handle site challenges in a worker.
        local client = setmetatable({
            _clearAnubis = function() return false end,
            _notifyBlocked = function() end,
        }, {__index=self})
        local html = client:fetchPage(url)
        if html and result:write(html) then result:flush() end
    end)
    if not pid then result:close(); return fallback() end
    local function poll()
        if not process.isSubProcessDone(pid) then
            UIManager:scheduleIn(0.25, poll)
            return
        end
        result:seek("set", 0)
        local html = result:read("*a")
        result:close()
        finish(html ~= "" and html or nil)
    end
    UIManager:scheduleIn(0.25, poll)
end

function M:showDownloadStatus()
    self:_loadQueue()
    local state = self._active_story
    local queue = self._download_queue or {}
    local paused=0
    for _,job in ipairs(queue) do if job.paused then paused=paused+1 end end
    local lines = {"Download queue   ·   " .. #queue .. " waiting"}
    if state then
        lines[#lines+1] = (state.update_label or "Downloading") .. "   ·   " .. state.story_title
        lines[#lines+1] = #state.chapters_data .. " / " .. state.total_chapters .. " chapters processed"
        if state.failed_chapters > 0 then lines[#lines+1] = state.failed_chapters .. " failed" end
        if state.cancelled then lines[#lines+1] = "Stopping after current request" end
    elseif paused>0 and paused==#queue then
        lines[#lines+1]="Paused · tap a book to resume"
    elseif #queue>0 then
        lines[#lines+1] = "Starting next download…"
    else
        lines[#lines+1] = self._last_result or "No downloads in progress"
    end
    local status
    local function close() UIManager:close(status) end
    local function refresh() close(); self:showDownloadStatus() end
    local rows = {
        {{text="Continue browsing", callback=close}},
        {{text="Refresh queue", callback=refresh}},
    }
    if state and not state.cancelled then
        rows[#rows+1]={{text="Cancel current download", callback=function()
            if self._active_story == state then state.cancelled = true end
            close()
        end}}
    end
    if state and not state.cancelled then
        rows[#rows+1]={{text=state.pause_requested and "Pausing…" or "Pause current book",callback=function()
            if state==self._active_story then state.pause_requested=true end
            close()
        end}}
    end
    if state and #queue>paused and not state.cancelled then
        rows[#rows+1]={{text="Pause all",callback=function()
            if state==self._active_story then
                for _,job in ipairs(self._download_queue) do job.paused=true end
                state.pause_requested=true
                self:_storeQueue()
            end
            close()
        end}}
    end
    if paused>0 then
        rows[#rows+1]={{text="Resume all",callback=function()
            for _,job in ipairs(self._download_queue) do job.paused=false end
            close()
            self:_startWaiting()
        end}}
    end
    local function options(job)
        local dialog
        local function change(move)
            UIManager:close(dialog)
            -- Resolve by object identity at tap time, never by a stale row number.
            for i,current in ipairs(self._download_queue or {}) do
                if current == job then
                    table.remove(self._download_queue,i)
                    if move then
                        job.paused=false
                        table.insert(self._download_queue,1,job)
                    end
                    if self:_storeQueue() and not move then self:_discardCheckpoint(job) end
                    if move and not self._download_active then close(); self:_startWaiting(); return end
                    break
                end
            end
            refresh()
        end
        dialog=ButtonDialog:new{
            title=job.story_title .. "\n" .. (job.update and "Resume or update" or (#job.chapter_urls .. " chapters")),
            buttons={
                {{text=job.paused and "Resume" or "Download next",callback=function() change(true) end}},
                {{text="Remove from queue",callback=function() change(false) end}},
                {{text="Back",callback=function() UIManager:close(dialog); refresh() end}},
                not job.paused and {{text="Pause waiting book",callback=function()
                    job.paused=true
                    self:_storeQueue()
                    UIManager:close(dialog)
                    refresh()
                end}} or nil,
            },
        }
        UIManager:show(dialog)
    end
    for i,entry in ipairs(queue) do
        local job=entry
        rows[#rows+1]={{text=i .. ".   " .. (job.paused and "Paused · " or "") .. job.story_title .. (job.update and "   ·   Update" or ""),
            align="left",callback=function() options(job) end}}
    end
    status=ButtonDialog:new{title=table.concat(lines,"\n"),buttons=rows}
    UIManager:show(status)
end

function M:downloadChapters(fiction_id, story_title, author, chapter_urls, cover_image, cover_url, partial_of)
    local total_chapters = #chapter_urls
    local chapters_data = {}
    local start_time = socket.gettime()

    -- Record when this download began so _onDownloadComplete can evict
    -- stale cache entries without nuking the whole cache.
    self._download_start_time = os.time()

    self:keepScreenAwake()

    local state = {
        fiction_id     = fiction_id,
        story_title    = story_title,
        author         = author,
        chapter_urls   = chapter_urls,
        cover_image    = cover_image,
        cover_url      = cover_url,
        total_chapters = total_chapters,
        chapters_data  = chapters_data,
        start_time     = start_time,
        cancelled      = false,
        failed_chapters = 0,
        failed_indices = {},
        failed_urls    = {},
        partial_of     = partial_of,
    }

    self._active_story = state
    self:downloadNextChapter(state, self:_restoreChapters(state,chapter_urls))
end

function M:downloadNextChapter(state, i)
    if self:_pauseAtBoundary(state) then return end
    if state.cancelled then
        self:allowScreenSleep()
        if #state.chapters_data > 0 then
            local fetched_urls = {}
            for j = 1, #state.chapters_data do
                fetched_urls[j] = state.chapter_urls[j]
            end
            if self.use_epub then
                self:saveAsEPUB(state.fiction_id, state.story_title, state.author, state.chapters_data, state.cover_image, fetched_urls, state.cover_url)
            else
                self:saveAsHTML(state.fiction_id, state.story_title, state.author, state.chapters_data)
            end
            local entry = self.downloaded_stories[state.fiction_id]
            if entry then
                entry.partial_of          = state.total_chapters
                entry.chapter_urls        = fetched_urls
                entry.queued_chapter_urls = state.chapter_urls
                self:saveSettings()
            end
            UIManager:show(InfoMessage:new{
                text = T(_("Download cancelled.\nSaved %1 of %2 chapters.\nDownload again to get the rest."),
                    #state.chapters_data, state.total_chapters),
                timeout = 5,
            })
        else
            UIManager:show(InfoMessage:new{
                text = _("Download cancelled."),
                timeout = 3,
            })
        end
        self:_onDownloadComplete()
        return
    end

    if i > state.total_chapters then

        if #state.chapters_data > 0 then
            if self.use_epub then
                self:saveAsEPUB(state.fiction_id, state.story_title, state.author, state.chapters_data, state.cover_image, state.chapter_urls, state.cover_url, nil, true)
            else
                self:saveAsHTML(state.fiction_id, state.story_title, state.author, state.chapters_data)
            end
            local entry = self.downloaded_stories[state.fiction_id]
            if entry then
                if state.partial_of then
                    entry.partial_of = state.partial_of
                end
                if self._pending_descriptions and self._pending_descriptions[state.fiction_id] then
                    entry.description = self._pending_descriptions[state.fiction_id]
                    self._pending_descriptions[state.fiction_id] = nil
                end
                if self._pending_metadata and self._pending_metadata[state.fiction_id] then
                    local meta = self._pending_metadata[state.fiction_id]
                    if meta.rating then entry.rating = meta.rating end
                    if meta.status then entry.status = meta.status end
                    if meta.word_count then entry.word_count = meta.word_count end
                    if meta.last_chapter_date then entry.last_chapter_date = meta.last_chapter_date end
                    self._pending_metadata[state.fiction_id] = nil
                end
                self:saveSettings()
            end
            if #state.failed_indices > 0 then
                UIManager:scheduleIn(0.5, function()
                    local retry_dialog
                    retry_dialog = ButtonDialog:new{
                        title = T(_("Download complete. %1 chapters failed."), #state.failed_indices),
                        buttons = {
                            {{
                                text = _("Retry failed chapters"),
                                callback = function()
                                    UIManager:close(retry_dialog)
                                    self:_retryFailedChapters(state)
                                end,
                            }},
                            {{
                                text = _("Keep as-is"),
                                callback = function()
                                    UIManager:close(retry_dialog)
                                end,
                            }},
                        },
                    }
                    UIManager:show(retry_dialog)
                end)
            end
        else
            UIManager:show(InfoMessage:new{
                text = _("Failed to download chapters."),
            })
        end
        self:allowScreenSleep()
        self:_onDownloadComplete()
        return
    end

    UIManager:scheduleIn(YIELD_DELAY, function()
        if self:_pauseAtBoundary(state) then return end
        local chapter_url = state.chapter_urls[i]
        if state.cancelled then return self:downloadNextChapter(state, i) end
        self:fetchChapterAsync(chapter_url, function(chapter_html)
        if state.cancelled then return self:downloadNextChapter(state, i) end

        local title=chapter_html and self:extractChapterTitle(chapter_html)
        local content=chapter_html and self:extractChapterContent(chapter_html)
        if not (title and content) then
            state.pause_requested=true
            self:_pauseAtBoundary(state)
            UIManager:show(InfoMessage:new{text="Paused at chapter "..i..". Resume to retry.",timeout=4})
            return
        end
        table.insert(state.chapters_data,{title=title,content=content})
        self:_checkpoint(state,chapter_url)
        if self:_pauseAtBoundary(state) then return end
        UIManager:scheduleIn(self.rate_limit_delay, function()
            self:downloadNextChapter(state, i + 1)
        end)
        end)
    end)
end

function M:_retryFailedChapters(state)
    if not state.failed_urls or #state.failed_urls == 0 then return end
    UIManager:show(InfoMessage:new{
        text    = T(_("Retrying %1 failed chapters..."), #state.failed_urls),
        timeout = 2,
    })
    UIManager:scheduleIn(SCHEDULE_DELAY, function()
        self:_doRetryFailedChapters(state, 1)
    end)
end

function M:_doRetryFailedChapters(state, i)
    if i > #state.failed_urls then
        if self.use_epub then
            self:saveAsEPUB(state.fiction_id, state.story_title, state.author, state.chapters_data, state.cover_image, state.chapter_urls, state.cover_url)
        else
            self:saveAsHTML(state.fiction_id, state.story_title, state.author, state.chapters_data)
        end
        UIManager:show(InfoMessage:new{
            text = _("Retry complete. EPUB rebuilt with corrected chapters."),
        })
        return
    end
    local url = state.failed_urls[i]
    local chapter_idx = state.failed_indices[i]
    UIManager:scheduleIn(YIELD_DELAY, function()
        local chapter_html = self:fetchPage(url)
        if chapter_html then
            local chapter_title = self:extractChapterTitle(chapter_html)
            local chapter_content = self:extractChapterContent(chapter_html)
            if chapter_title and chapter_content then
                state.chapters_data[chapter_idx] = {
                    title = chapter_title,
                    content = chapter_content,
                }
            end
        end
        UIManager:scheduleIn(self.rate_limit_delay, function()
            self:_doRetryFailedChapters(state, i + 1)
        end)
    end)
end

function M:bulkImport()
    local dialog
    dialog = InputDialog:new{
        title = _("Bulk import fiction IDs or URLs"),
        input_hint = _("One URL or ID per line..."),
        input_type = "string",
        text_height = Font:getFace("x_smallinfofont").size * 8,
        buttons = {{
            {
                text = _("Cancel"),
                callback = function()
                    UIManager:close(dialog)
                end,
            },
            {
                text = _("Import"),
                is_enter_default = true,
                callback = function()
                    local text = dialog:getInputText()
                    UIManager:close(dialog)
                    if not text or text == "" then return end
                    local ids = {}
                    for line in (text .. "\n"):gmatch("([^\n]*)\n") do
                        local id = line:match("/fiction/(%d+)") or line:match("^%s*(%d+)%s*$")
                        if id then
                            table.insert(ids, id)
                        end
                    end
                    if #ids == 0 then return end
                    UIManager:show(InfoMessage:new{
                        text = T(_("Queuing %1 stories..."), #ids),
                        timeout = 2,
                    })
                    for i, id in ipairs(ids) do
                        UIManager:scheduleIn(0.2 * i, function()
                            self:processFictionAll(id)
                        end)
                    end
                end,
            },
        }},
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function M:exportReadingList()
    local function storyProgress(story)
        if not story.epub_path then return 0 end
        local ok, ds = pcall(function()
            local DocSettings = require("docsettings")
            return DocSettings:open(story.epub_path)
        end)
        if ok and ds and ds.data then
            return ds.data.percent_finished or 0
        end
        return 0
    end

    local export_dialog
    export_dialog = ButtonDialog:new{
        title = _("Export reading list"),
        buttons = {
            {{
                text = _("Export as JSON"),
                callback = function()
                    UIManager:close(export_dialog)
                    local entries = {}
                    for fiction_id, story in pairs(self.downloaded_stories) do
                        table.insert(entries, {
                            fiction_id = fiction_id,
                            title      = story.title or "",
                            author     = story.author or "",
                            chapters   = #(story.chapter_urls or {}),
                            progress   = storyProgress(story),
                            epub_path  = story.epub_path or "",
                        })
                    end
                    local json = require("json").encode(entries)
                    local path = self.download_dir .. "/royalroad_export.json"
                    local f = io.open(path, "w")
                    if f then
                        f:write(json)
                        f:close()
                        UIManager:show(InfoMessage:new{
                            text = T(_("Exported to:\n%1"), path),
                        })
                    else
                        UIManager:show(InfoMessage:new{
                            text = _("Failed to write export file."),
                            timeout = 3,
                        })
                    end
                end,
            }},
            {{
                text = _("Export as CSV"),
                callback = function()
                    UIManager:close(export_dialog)
                    local rows = { '"fiction_id","title","author","chapters","progress","epub_path"' }
                    for fiction_id, story in pairs(self.downloaded_stories) do
                        local row = string.format('"%s","%s","%s",%d,%s,"%s"',
                            fiction_id,
                            (story.title or ""):gsub('"', '""'),
                            (story.author or ""):gsub('"', '""'),
                            #(story.chapter_urls or {}),
                            tostring(storyProgress(story)),
                            (story.epub_path or ""):gsub('"', '""')
                        )
                        table.insert(rows, row)
                    end
                    local path = self.download_dir .. "/royalroad_export.csv"
                    local f = io.open(path, "w")
                    if f then
                        f:write(table.concat(rows, "\n"))
                        f:close()
                        UIManager:show(InfoMessage:new{
                            text = T(_("Exported to:\n%1"), path),
                        })
                    else
                        UIManager:show(InfoMessage:new{
                            text = _("Failed to write export file."),
                            timeout = 3,
                        })
                    end
                end,
            }},
            {{
                text = _("Cancel"),
                callback = function() UIManager:close(export_dialog) end,
            }},
        },
    }
    UIManager:show(export_dialog)
end

return M
