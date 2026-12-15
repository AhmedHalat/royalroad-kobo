local InfoMessage = require("ui/widget/infomessage")
local UIManager   = require("ui/uimanager")
local lfs         = require("libs/libkoreader-lfs")
local logger      = require("logger")
local T           = require("ffi/util").template
local util        = require("util")
local _           = require("gettext")

local M = {}
-- Read only the bookmark for this local book, while Nickel is closed.
function M:_lastKoboChapter(path,count)
    if not path:match("^/mnt/onboard/") then return end
    local db
    local ok,index=pcall(function()
        db=require("lua-ljsqlite3/init").open("/mnt/onboard/.kobo/KoboReader.sqlite","ro")
        local id=("file://"..path):gsub("'","''")
        local bookmark,read=db:rowexec("SELECT ChapterIDBookmarked,ReadStatus FROM content WHERE ContentType=6 AND ContentID='"..id.."' LIMIT 1")
        if tonumber(read)==2 then return count end
        local n=tonumber((tostring(bookmark):match("chapter_(%d+)%.xhtml")))
        if n and n>0 and n<=count then return n end
    end)
    if db then pcall(function() db:close() end) end
    if ok then return index end
end

-- Keep a bounded amount of room in a standard ZIP comment. Small appends
-- can then keep the byte count Kobo already recorded for this file.
function M:_reserveSpace(tmp,previous)
    local f=assert(io.open(tmp,"r+b"))
    local size=f:seek("end")
    local delta=previous and previous-size or -1
    if delta<0 or delta>65535 then delta=60000 end
    if not f:seek("end",-22) then f:close();error("Incomplete EPUB") end
    local tail=f:read(22)
    if tail:sub(1,4)~="PK\005\006" or tail:sub(-2)~="\0\0" then
        f:close()
        return false
    end
    assert(f:seek("end",-2))
    local wrote=f:write(string.char(delta%256,math.floor(delta/256)),string.rep(" ",delta))
    assert(f:close() and wrote,"Unable to finish EPUB archive")
    return previous==size+delta
end

-- Wrap text runs without changing the source tags. Stable IDs let the Kobo
-- renderer track locations across repeated chapter exports.
function M:_kepubText(html)
    local paragraph,part=0,0
    local skip=0
    local out={}
    local function span(s)
        if paragraph==0 then paragraph=1 end
        part=part+1
        out[#out+1]=string.format('<span class="koboSpan" id="kobo.%d.%d">%s</span>',paragraph,part,s)
    end
    local function text(s)
        if skip>0 or not s:find("%S") then out[#out+1]=s;return end
        local pos=1
        while true do
            local _,endpos=s:find("[%.!?]+%s+",pos)
            if not endpos then break end
            span(s:sub(pos,endpos))
            pos=endpos+1
        end
        if pos<=#s then span(s:sub(pos)) end
    end
    local pos=1
    while pos<=#html do
        local start=html:find("<",pos,true)
        if not start then text(html:sub(pos));break end
        text(html:sub(pos,start-1))
        local stop,quote=start+1,nil
        if html:sub(start,start+3)=="<!--" then
            local endcomment=html:find("-->",stop,true)
            if not endcomment then return html end
            stop=endcomment+2
        else
            while stop<=#html do
                local c=html:sub(stop,stop)
                if quote then
                    if c==quote then quote=nil end
                elseif c=="'" or c=='"' then quote=c
                elseif c==">" then break end
                stop=stop+1
            end
        end
        local tag=html:sub(start,stop)
        local close,name=tag:match("^<(/?)([%w:]+)")
        name=(name or ""):lower()
        if name=="script" or name=="style" or name=="svg" or name=="math" or name=="pre" then
            if close=="/" then skip=math.max(skip-1,0)
            elseif not tag:match("/>$") then skip=skip+1 end
        end
        if skip==0 and close=="" and (name=="p" or name=="li" or name=="td" or name:match("^h[1-6]$")) then
            paragraph=paragraph+1;part=0
        end
        out[#out+1]=tag
        pos=stop+1
    end
    return table.concat(out)
end
function M:_kepubPage(page)
    return (page:gsub("<body>(.*)</body>",function(body)
        return '<body><div id="book-columns"><div id="book-inner">'..self:_kepubText(body)..'</div></div></body>'
    end))
end
function M:_removeKepub(page)
    page=page:gsub('<span class="koboSpan" id="kobo%.%d+%.%d+">([^<]*)</span>',"%1")
    return (page:gsub('<body><div id="book%-columns"><div id="book%-inner">(.*)</div></div></body>',"<body>%1</body>"))
end
function M:_markForImport()
    local flag=io.open("/mnt/onboard/.adds/koreader/settings/rr-import.pending","w")
    if flag then flag:write("pending");flag:close() end
end


local _plugin_dir = debug.getinfo(1, "S").source:match("^@(.+)/[^/]+$") or "."

local CSS = util.readFromFile(_plugin_dir .. "/royalroad.css") or ""

-- Returns KOReader's ReadCollection with `coll_name` ensured to exist, or nil.
local function getCollection(coll_name)
    local ok, ReadCollection = pcall(require, "readcollection")
    if not ok or not ReadCollection then
        logger.warn("Royal Road: could not load readcollection module:", ReadCollection)
        return nil
    end
    if not ReadCollection.coll[coll_name] then
        ReadCollection:addCollection(coll_name)
    end
    return ReadCollection
end

-- Adds a single freshly-saved EPUB to the configured collection, if the
-- "auto-add to collection" setting is enabled. Safe to call unconditionally
-- after every successful save (new download or update) — it no-ops when
-- disabled, and isFileInCollection() prevents duplicate/reordering churn.
function M:addStoryToCollection(epub_path)
    if not self.auto_add_to_collection then return end
    local coll_name = self.collection_name
    if not coll_name or coll_name:match("^%s*$") then return end

    local ReadCollection = getCollection(coll_name)
    if not ReadCollection then return end
    if not ReadCollection:isFileInCollection(epub_path, coll_name) then
        ReadCollection:addItem(epub_path, coll_name)
        ReadCollection:write({ [coll_name] = true })
    end
end

-- Backfills the configured collection with every currently-downloaded story.
-- Called when the user turns "auto-add to collection" on, so existing
-- downloads join the collection immediately rather than only future ones.
function M:addAllStoriesToCollection()
    local coll_name = self.collection_name
    if not coll_name or coll_name:match("^%s*$") then return end

    local ReadCollection = getCollection(coll_name)
    if not ReadCollection then return end
    local added = false
    for _, story in pairs(self.downloaded_stories) do
        if story.epub_path and not story.missing
                and not ReadCollection:isFileInCollection(story.epub_path, coll_name) then
            ReadCollection:addItem(story.epub_path, coll_name)
            added = true
        end
    end
    if added then
        ReadCollection:write({ [coll_name] = true })
    end
end

function M:ensureDownloadDir()
    local ok, err = util.makePath(self.download_dir)
    if not ok and err then
        logger.warn("Royal Road: Could not create download dir:", err)
    end
end

function M:saveAsHTML(fiction_id, story_title, author, chapters)
    self:ensureDownloadDir()

    local html_parts = {
        '<!DOCTYPE html>',
        '<html>',
        '<head>',
        '<meta charset="utf-8"/>',
        '<title>' .. self:escapeXML(story_title) .. '</title>',
        '</head>',
        '<body>',
        '<h1>' .. self:escapeXML(story_title) .. '</h1>',
        '<p><em>By ' .. self:escapeXML(author) .. '</em></p>',
        '<hr/>',
    }

    for _, chapter in ipairs(chapters) do
        table.insert(html_parts, '<div>')
        table.insert(html_parts, '<h2>' .. self:escapeXML(chapter.title) .. '</h2>')
        table.insert(html_parts, chapter.content)
        table.insert(html_parts, '</div><hr/>')
    end

    table.insert(html_parts, '</body></html>')

    local full_html = table.concat(html_parts, "\n")
    local safe_title = util.getSafeFilename(story_title)
    local filename = string.format("%s/%s_%s.html", self.download_dir, safe_title, fiction_id)

    local file = io.open(filename, "w")
    if file then
        file:write(full_html)
        file:close()
        UIManager:show(InfoMessage:new{
            text = T(_("Saved HTML:\n%1\n\n%2 chapters"), filename, #chapters),
            timeout = 10,
        })
        logger.info("Royal Road: Saved", filename)
    else
        logger.err("Royal Road: Failed to write HTML file:", filename)
        UIManager:show(InfoMessage:new{
            text = T(_("Failed to write file:\n%1"), filename),
        })
    end
end

function M:escapeXML(text)
    if not text then return "" end
    return util.htmlEscape(text)
end

-- Titles come back out of the EPUB still escaped: saveAsEPUB writes them
-- through util.htmlEscape, which turns "/" into "&#47;" and "&" into "&amp;".
-- Reading one back raw and saving it again escapes the escape, so a title
-- picks up a layer of "&amp;" on every update until "&#47;" and stray "amp;"
-- show up in the reader. Decode until it stops changing, which both undoes the
-- single expected layer and heals books that already accumulated several.
function M:_decodeTitle(title)
    for _ = 1, 5 do
        local decoded = util.htmlEntitiesToUtf8(title)
        if decoded == title then break end
        title = decoded
    end
    return title
end

function M:extractChaptersFromEPUB(epub_path)
    local Archiver = require("ffi/archiver")

    local arc = Archiver.Reader:new()
    if not arc:open(epub_path) then
        logger.warn("Royal Road: Failed to open EPUB for reading:", epub_path)
        return nil, "Failed to open EPUB"
    end

    local chapter_files = {}
    local file_contents = {}

    logger.info("Royal Road: Reading EPUB contents...")
    for entry in arc:iterate() do
        if entry.mode == "file" then
            local path = entry.path
            local basename = path:match("([^/]+)$") or path
            logger.dbg("Royal Road: EPUB entry:", path)
            if path:match("content%.opf$") then
                file_contents["content.opf"] = arc:extractToMemory(path)
                logger.info("Royal Road: Found content.opf")
            elseif basename:match("chapter_%d+%.xhtml$") then
                file_contents[basename] = arc:extractToMemory(path)
                logger.info("Royal Road: Found chapter file:", path)
            end
        end
    end
    arc:close()

    local opf_content = file_contents["content.opf"]
    if not opf_content then
        logger.warn("Royal Road: No content.opf found in EPUB")
        return nil, "No content.opf found"
    end

    local id_to_href = {}
    for id, href in opf_content:gmatch('<item[^>]+id="([^"]+)"[^>]+href="([^"]+)"') do
        id_to_href[id] = href
    end
    for href, id in opf_content:gmatch('<item[^>]+href="([^"]+)"[^>]+id="([^"]+)"') do
        id_to_href[id] = href
    end

    for idref in opf_content:gmatch('<itemref[^>]+idref="([^"]+)"') do
        local href = id_to_href[idref]
        if href and href:match("chapter_") then
            local basename = href:match("([^/]+)$") or href
            table.insert(chapter_files, basename)
            logger.dbg("Royal Road: Spine chapter:", idref, "->", basename)
        end
    end

    logger.info("Royal Road: Found", #chapter_files, "chapters in spine, have", #file_contents, "files loaded")

    local chapters = {}
    for i, filepath in ipairs(chapter_files) do
        local content = file_contents[filepath]
        if content then
            content=self:_removeKepub(content)
            local title = content:match("<title>([^<]+)</title>")
                       or content:match("<h[12]>([^<]+)</h[12]>")
                       or "Untitled Chapter"
            title = self:_decodeTitle(title)

            local chapter_content = content:match('<div class="chapter">.-</h[12]>(.+)</div>%s*</body>')
            if not chapter_content then
                chapter_content = content:match("<body>(.+)</body>")
            end
            if not chapter_content then
                logger.warn("Royal Road: Could not extract content from chapter file:", filepath)
            end

            table.insert(chapters, {
                title = title,
                content = chapter_content or "",
            })
        else
            logger.warn("Royal Road: Missing chapter file:", filepath)
        end
    end

    logger.info("Royal Road: Extracted", #chapters, "chapters from EPUB")
    return chapters
end

-- Builds manifest/spine/nav structures for OPF, NCX and nav.xhtml.
-- Returns: manifest_items, spine_items, nav_points, nav_entries, nav_landmarks,
--          toc_entries (chapter links only, for the reader-visible contents page)
function M:_buildTocStructures(fiction_id, escaped_title, chapters, cover_image)
    local manifest_items = {}
    local spine_items    = {}
    local nav_points     = {}
    local nav_entries    = {}
    local nav_landmarks  = {}
    local toc_entries    = {}
    local play_order     = 1

    local has_cover = cover_image and cover_image.data
    if has_cover then
        local cover_filename = "cover." .. cover_image.extension
        table.insert(manifest_items, string.format(
            '    <item id="cover" href="%s" media-type="%s" properties="cover-image"/>',
            cover_filename, cover_image.mime_type))
        table.insert(manifest_items,
            '    <item id="titlepage" href="cover.xhtml" media-type="application/xhtml+xml"/>')
        table.insert(spine_items, '    <itemref idref="titlepage"/>')
        table.insert(nav_points, string.format([[    <navPoint id="navpoint-%d" playOrder="%d">
      <navLabel><text>Cover</text></navLabel>
      <content src="cover.xhtml"/>
    </navPoint>]], play_order, play_order))
        table.insert(nav_entries,   '      <li><a href="cover.xhtml">Cover</a></li>')
        table.insert(nav_landmarks, '      <li><a epub:type="cover" href="cover.xhtml">Cover</a></li>')
        play_order = play_order + 1
    end

    table.insert(manifest_items,
        '    <item id="title-page" href="title.xhtml" media-type="application/xhtml+xml"/>')
    table.insert(spine_items, '    <itemref idref="title-page"/>')
    table.insert(nav_points, string.format([[    <navPoint id="navpoint-%d" playOrder="%d">
      <navLabel><text>Title Page</text></navLabel>
      <content src="title.xhtml"/>
    </navPoint>]], play_order, play_order))
    table.insert(nav_entries,   '      <li><a href="title.xhtml">Title Page</a></li>')
    table.insert(nav_landmarks, '      <li><a epub:type="frontmatter" href="title.xhtml">Title Page</a></li>')
    play_order = play_order + 1

    -- Reader-visible contents: cover, title page, contents, then chapters.
    -- The contents live at the END of title.xhtml behind a page break, NOT in
    -- a spine item of their own. KOReader stores the reading position as an
    -- xpointer into /body/DocFragment[N], numbered by spine order, so any
    -- extra spine item ahead of the chapters moves every saved position by a
    -- chapter. Riding along in the title page adds no spine item at all, so
    -- the contents can grow from one page to many as chapters are added and
    -- every stored position stays valid. Do not give it its own document.
    table.insert(nav_points, string.format([[    <navPoint id="navpoint-%d" playOrder="%d">
      <navLabel><text>Table of Contents</text></navLabel>
      <content src="title.xhtml#contents"/>
    </navPoint>]], play_order, play_order))
    table.insert(nav_entries,   '      <li><a href="title.xhtml#contents">Table of Contents</a></li>')
    table.insert(nav_landmarks, '      <li><a epub:type="toc" href="title.xhtml#contents">Table of Contents</a></li>')
    play_order = play_order + 1

    local first_chapter_file = nil
    for i, chapter in ipairs(chapters) do
        local chapter_id   = string.format("chapter-%03d", i)
        local chapter_file = string.format("chapter_%03d.xhtml", i)
        table.insert(manifest_items, string.format(
            '    <item id="%s" href="%s" media-type="application/xhtml+xml"/>',
            chapter_id, chapter_file))
        table.insert(spine_items, string.format('    <itemref idref="%s"/>', chapter_id))

        local esc_ch = self:escapeXML(chapter.title)
        table.insert(nav_points, string.format([[    <navPoint id="navpoint-%d" playOrder="%d">
      <navLabel><text>%s</text></navLabel>
      <content src="%s"/>
    </navPoint>]], play_order, play_order, esc_ch, chapter_file))
        local entry = string.format(
            '      <li><a href="%s">%s</a></li>', chapter_file, esc_ch)
        table.insert(nav_entries, entry)
        table.insert(toc_entries, entry)
        if i == 1 then first_chapter_file = chapter_file end
        play_order = play_order + 1
    end

    if first_chapter_file then
        table.insert(nav_landmarks, string.format(
            '      <li><a epub:type="bodymatter" href="%s">Begin Reading</a></li>',
            first_chapter_file))
    end

    table.insert(manifest_items, '    <item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>')
    table.insert(manifest_items, '    <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>')
    table.insert(manifest_items, '    <item id="css" href="royalroad.css" media-type="text/css"/>')

    return manifest_items, spine_items, nav_points, nav_entries, nav_landmarks, toc_entries
end

function M:_buildOPF(fiction_id, book_id, escaped_title, escaped_author, cover_image,
                     manifest_items, spine_items)
    local has_cover    = cover_image and cover_image.data
    local cover_meta   = has_cover and '    <meta name="cover" content="cover"/>\n' or ""
    local cover_guide  = has_cover
        and '\n  <guide>\n    <reference href="cover.xhtml" title="Cover" type="cover"/>\n  </guide>'
        or ""
    local modified_date = os.date("!%Y-%m-%dT%H:%M:%SZ")

    return string.format([[<?xml version="1.0" encoding="UTF-8"?>
<package xmlns="http://www.idpf.org/2007/opf" unique-identifier="bookid" version="3.0">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:title>%s</dc:title>
    <dc:creator id="creator">%s</dc:creator>
    <meta refines="#creator" property="role" scheme="marc:relators">aut</meta>
    <dc:identifier id="bookid">%s</dc:identifier>
    <dc:language>en</dc:language>
    <dc:source>https://www.royalroad.com/fiction/%s</dc:source>
    <meta property="dcterms:modified">%s</meta>
%s  </metadata>
  <manifest>
%s
  </manifest>
  <spine toc="ncx">
%s
  </spine>%s
</package>]],
        escaped_title, escaped_author, book_id, fiction_id, modified_date, cover_meta,
        table.concat(manifest_items, "\n"), table.concat(spine_items, "\n"), cover_guide)
end

function M:_buildNCX(book_id, escaped_title, escaped_author, nav_points)
    return string.format([[<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE ncx PUBLIC "-//NISO//DTD ncx 2005-1//EN" "http://www.daisy.org/z3986/2005/ncx-2005-1.dtd">
<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">
  <head>
    <meta name="dtb:uid" content="%s"/>
    <meta name="dtb:depth" content="1"/>
    <meta name="dtb:totalPageCount" content="0"/>
    <meta name="dtb:maxPageNumber" content="0"/>
  </head>
  <docTitle><text>%s</text></docTitle>
  <docAuthor><text>%s</text></docAuthor>
  <navMap>
%s
  </navMap>
</ncx>]], book_id, escaped_title, escaped_author, table.concat(nav_points, "\n"))
end

function M:_buildNav(escaped_title, nav_entries, nav_landmarks)
    return string.format([[<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE html>
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"
      xml:lang="en" lang="en">
<head>
  <title>%s</title>
  <link rel="stylesheet" type="text/css" href="royalroad.css"/>
</head>
<body>
  <nav epub:type="toc" id="toc">
    <h1>Contents</h1>
    <ol>
%s
    </ol>
  </nav>
  <nav epub:type="landmarks" id="landmarks" hidden="">
    <ol>
%s
    </ol>
  </nav>
</body>
</html>]], escaped_title, table.concat(nav_entries, "\n"), table.concat(nav_landmarks, "\n"))
end

-- Contents block appended to the title page, rebuilt from the current chapter
-- list on every save so it always matches the chapters actually in the book.
-- The page break makes it read as its own page without being its own spine
-- item -- see _buildTocStructures for why that distinction matters.
function M:_buildContentsBlock(toc_entries)
    if #toc_entries == 0 then return "" end
    return string.format([[
  <div id="contents" style="page-break-before: always;">
  <h1>Contents</h1>
  <ol>
%s
  </ol>
  </div>
]], table.concat(toc_entries, "\n"))
end

function M:_addChapters(epub, chapters, kepub)
    for i, chapter in ipairs(chapters) do
        local esc_ch        = self:escapeXML(chapter.title)
        local chapter_content = (chapter.content or "")
        chapter_content = chapter_content:gsub("<br([^>/]*)>", "<br%1/>")
        chapter_content = chapter_content:gsub("<hr([^>/]*)>", "<hr%1/>")
        chapter_content = chapter_content:gsub("<img([^>/]-)>", "<img%1/>")
        chapter_content = chapter_content:gsub("<input([^>/]-)>", "<input%1/>")
        local chapter_xhtml = string.format([[<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE html>
<html xmlns="http://www.w3.org/1999/xhtml" xml:lang="en" lang="en">
<head>
  <title>%s</title>
  <link rel="stylesheet" type="text/css" href="royalroad.css"/>
</head>
<body>
  <div class="chapter">
    <h1>%s</h1>
    %s
  </div>
</body>
</html>]], esc_ch, esc_ch, chapter_content)
        if kepub then chapter_xhtml=self:_kepubPage(chapter_xhtml) end
        epub:addFileFromMemory(string.format("chapter_%03d.xhtml", i), chapter_xhtml)
    end
end

-- The stock Kobo reader needs a conventional raster image on the first page.
function M:_koboCover(cover)
    if not cover or not cover.data then return nil end
    local data = cover.data
    if data:sub(1,2) == "\255\216" then
        return { data=data, extension="jpg", mime_type="image/jpeg" }
    end
    if data:sub(1,8) == "\137PNG\r\n\26\n" then
        return { data=data, extension="png", mime_type="image/png" }
    end
    local path, bitmap
    local ok, result = pcall(function()
        bitmap = assert(require("ui/renderimage"):renderImageData(data, #data, false))
        path = assert(os.tmpname())
        bitmap:writeJPG(path, 91)
        local jpg = assert(util.readFromFile(path))
        assert(jpg:sub(1,2) == "\255\216" and jpg:sub(-2) == "\255\217")
        return { data=jpg, extension="jpg", mime_type="image/jpeg" }
    end)
    if path then os.remove(path) end
    if bitmap then pcall(function() bitmap:free() end) end
    if ok then return result end
    logger.warn("Royal Road: cover conversion failed",result)
    return nil
end

function M:_coverPage(ext)
    return string.format([[<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE html>
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
<head><title>Cover</title></head>
<body epub:type="cover" style="margin:0;padding:0;text-align:center">
<div style="margin:0;padding:0"><img src="cover.%s" alt="Cover" style="max-width:100%%;max-height:100%%;width:auto;height:auto"/></div>
</body></html>]],ext)
end

function M:saveAsEPUB(fiction_id, story_title, author, chapters, cover_image, chapter_urls, cover_url, output_path, silent)
    self:ensureDownloadDir()

    local previous=self.downloaded_stories[fiction_id]
    local filename
    if output_path then
        filename = output_path
    else
        local safe_title = util.getSafeFilename(story_title)
        local fmt=G_reader_settings:readSetting("rr_new_format","epub")
        local suffix=fmt=="kepub" and ".kepub.epub" or ".epub"
        filename = string.format("%s/%s_%s%s", self.download_dir, safe_title, fiction_id,suffix)
        if previous and previous.epub_path and lfs.attributes(previous.epub_path,"mode")=="file" then
            filename=previous.epub_path
        end
    end

    -- Build beside the real file and rename on success: the writer truncates its
    -- target, so a failure mid-write must never touch the existing book.
    local kepub=filename:match("%.kepub%.epub$")~=nil
    local oldsize=lfs.attributes(filename,"size")
    local oldcount=previous and #(previous.chapter_urls or {}) or 0
    local resume=oldsize and self:_lastKoboChapter(filename,oldcount)
    if resume and previous and previous.chapter_urls and chapter_urls then
        local target=previous.chapter_urls[resume]
        resume=nil
        for i,url in ipairs(chapter_urls) do if url==target then resume=i;break end end
    end
    cover_image = self:_koboCover(cover_image)
    local tmp_filename = filename .. ".tmp"
    local ok, result = pcall(function()
        local Archiver = require("ffi/archiver")
        local epub = Archiver.Writer:new{}
        if not epub:open(tmp_filename, "epub") then
            error("Failed to create EPUB file")
        end

        local book_id        = "royalroad-" .. fiction_id
        local escaped_title  = self:escapeXML(story_title)
        local escaped_author = self:escapeXML(author)
        local has_cover      = cover_image and cover_image.data
        local description    = (self._pending_descriptions and self._pending_descriptions[fiction_id])
                            or (self.downloaded_stories[fiction_id] and self.downloaded_stories[fiction_id].description)
                            or nil
        local escaped_desc   = description and self:escapeXML(description) or nil

        epub:setZipCompression("store")
        epub:addFileFromMemory("mimetype", "application/epub+zip")
        epub:setZipCompression("deflate")

        local container_xml = [[<?xml version="1.0" encoding="UTF-8"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles>
    <rootfile full-path="content.opf" media-type="application/oebps-package+xml"/>
  </rootfiles>
</container>]]
        epub:addFileFromMemory("META-INF/container.xml", container_xml)

        local manifest_items, spine_items, nav_points, nav_entries, nav_landmarks, toc_entries =
            self:_buildTocStructures(fiction_id, escaped_title, chapters, cover_image)

        epub:addFileFromMemory("content.opf",
            self:_buildOPF(fiction_id, book_id, escaped_title, escaped_author,
                           cover_image, manifest_items, spine_items))
        epub:addFileFromMemory("toc.ncx",
            self:_buildNCX(book_id, escaped_title, escaped_author, nav_points))
        epub:addFileFromMemory("nav.xhtml",
            self:_buildNav(escaped_title, nav_entries, nav_landmarks))

        epub:addFileFromMemory("royalroad.css", CSS)

        if has_cover then
            local cover_xhtml = self:_coverPage(cover_image.extension)
            epub:addFileFromMemory("cover.xhtml", cover_xhtml)
            epub:addFileFromMemory("cover." .. cover_image.extension, cover_image.data)
        end

        local desc_block = escaped_desc
            and ('  <div class="description"><p>' .. escaped_desc .. '</p></div>\n')
            or ""
        local title_xhtml = string.format([[<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE html>
<html xmlns="http://www.w3.org/1999/xhtml" xml:lang="en" lang="en" xmlns:epub="http://www.idpf.org/2007/ops">
<head>
  <title>%s</title>
  <link rel="stylesheet" type="text/css" href="royalroad.css"/>
</head>
<body>
    <div id="title-page" class="element" epub:type="titlepage">
        <div class="title-page-title-subtitle-block">
        <h1 class="title-page-title">%s</h1>
        </div>
    </div>
  <p><em>By %s</em></p>
%s  <p></p>
  <p><small>Downloaded from Royal Road</small></p>
  <p><small><a href="https://www.royalroad.com/fiction/%s">https://www.royalroad.com/fiction/%s</a></small></p>
%s</body>
</html>]], escaped_title, escaped_title, escaped_author, desc_block, fiction_id, fiction_id,
            self:_buildContentsBlock(toc_entries))
        if resume and chapters[resume] then
            local link=string.format('<p><a href="chapter_%03d.xhtml">Continue at chapter %d</a></p>',resume,resume)
            title_xhtml=title_xhtml:gsub("<body>",function() return "<body>"..link end,1)
        end
        if kepub then title_xhtml=self:_kepubPage(title_xhtml) end
        epub:addFileFromMemory("title.xhtml", title_xhtml)

        self:_addChapters(epub, chapters, kepub)

        epub:close()
        self:_reserveSpace(tmp_filename,oldsize)
        local renamed, rename_err = os.rename(tmp_filename, filename)
        if not renamed then error("Failed to replace EPUB: " .. tostring(rename_err)) end
        return true
    end)

    if ok and result then
        self:_markForImport()
        if self._pending_descriptions then
            self._pending_descriptions[fiction_id] = nil
        end
        local existing = self.downloaded_stories[fiction_id] or {}
        -- Preserve every existing entry field (excluded, unread_new_count,
        -- missing, queued_chapter_urls, ...) instead of rebuilding from a
        -- whitelist that silently dropped them — updating a story used to
        -- clear the "Exclude from updates" flag and friends.
        local entry = {}
        for k, v in pairs(existing) do
            if k ~= "cover_bb" then entry[k] = v end
        end
        entry.fiction_id    = fiction_id
        entry.title         = story_title
        entry.author        = author
        entry.chapter_urls  = chapter_urls or {}
        entry.epub_path     = filename
        entry.cover_url     = cover_url
        entry.download_date = entry.download_date or os.time()
        entry.last_update   = os.time()
        self.downloaded_stories[fiction_id] = entry
        self:_invalidateStoryCount()
        self:saveSettings()
        logger.info("Royal Road: Saved metadata for story", fiction_id, "with", #(chapter_urls or {}), "chapters")

        self:addStoryToCollection(filename)

        local FileManager = require("apps/filemanager/filemanager")
        if FileManager.instance then
            FileManager.instance:onRefresh()
        end

        if not silent then
            UIManager:show(InfoMessage:new{
                text = T(_("Saved EPUB:\n%1\n\n%2 chapters"), filename, #chapters),
                timeout = 10,
            })
        end
        logger.info("Royal Road: Saved EPUB", filename)
    else
        local error_msg = tostring(result)
        logger.warn("Royal Road: EPUB creation failed, falling back to HTML:", error_msg)
        os.remove(tmp_filename)
        UIManager:show(InfoMessage:new{
            text = T(_("EPUB creation failed:\n%1\n\nSaving as HTML instead..."), error_msg),
            timeout = 5,
        })
        self:saveAsHTML(fiction_id, story_title, author, chapters)
        return false
    end
    return true
end

return M
