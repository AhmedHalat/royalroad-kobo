local tmp=arg[1]
local format="kepub"
local m={readSetting=function()return format end,
 readFromFile=function(p)local f=assert(io.open(p,"rb"));local v=f:read("*a");f:close();return v end,
 getSafeFilename=function(s)return s end,
 htmlEntitiesToUtf8=function(s)return s end,
 htmlEscape=function(s)return (s:gsub("&","&amp;"))end,
 info=function()end,dbg=function()end,warn=function(...) print(...)end,
 attributes=function(path,key)
    local f=io.open(path,"rb");if not f then return end
    local size=f:seek("end");f:close()
    if key=="mode" then return "file" end
    return size
 end}
local archive={}
m.Writer=archive
m.Reader=archive
function archive:new()return self end
function archive:open(path,mode)self.path=path;self.write=mode~=nil;if self.write then self.files={} end;return true end
function archive:setZipCompression()return true end
function archive:addFileFromMemory(path,data)
    self.files[path]=data
    return true
end
function archive:close()
 if not self.write then return end
 for name,data in pairs(self.files) do
    local f=assert(io.open(tmp.."/files/"..name,"wb"));f:write(data);f:close()
 end
 local ok=os.execute("cd "..tmp.."/files && zip -q -0 "..self.path..".zip mimetype && zip -qr "..self.path..".zip . -x mimetype && mv "..self.path..".zip "..self.path)
 assert(ok)
end
function archive:iterate()
 local key
 return function()key=next(self.files,key); if key then return {path=key,mode="file"} end end
end
function archive:extractToMemory(path)return self.files[path]end
local db={}
function db.open(path,mode)assert(mode=="ro");return db end
function db:rowexec(query)
 assert(query:find("SELECT") and query:find("O''Brien"))
 return "chapter_002.xhtml#point(/2)",1
end
function db:close()end
local env=setmetatable({G_reader_settings=m,require=function(name)if name=="lua-ljsqlite3/init" then return db end;return m end},{__index=_G})
local e=assert(loadfile("plugins/royalroad.koplugin/royalroad/epub.lua","t",env))()
assert(e:_lastKoboChapter("/mnt/onboard/RoyalRoad/O'Brien.epub",2)==2)
e.downloaded_stories={};e.download_dir=tmp
for _,method in ipairs({"ensureDownloadDir","_invalidateStoryCount","saveSettings","addStoryToCollection","_markForImport"}) do e[method]=function()end end
e._lastKoboChapter=function()return 2 end
local chapters={{title="One",content='<p>First. Second! <b>Bold</b> text.</p><p title="a > b">End &amp; more</p>'},{title="Two",content="<p>Another.</p>"}}
local function save(id,urls)
 assert(e:saveAsEPUB(id,"Sample","Me",chapters,nil,urls,nil,nil,true))
 return e.downloaded_stories[id].epub_path
end
local path=save("1",{"a","b"})
assert(path:match("%.kepub%.epub$"))
local size=m.attributes(path)
local original=archive.files["chapter_001.xhtml"]
local recovered=e:extractChaptersFromEPUB(path)
assert(recovered[1].content:find(chapters[1].content,1,true))
chapters=recovered;chapters[3]={title="Three",content="<p>More content.</p>"}
format="epub"
assert(save("1",{"a","b","c"})==path)
assert(size==m.attributes(path))
assert(archive.files["title.xhtml"]:find('href="chapter_002.xhtml"',1,true))
assert(not archive.files["chapter_001.xhtml"]:find('koboSpan[^>]*><span class="koboSpan"'))
assert(save("2",{"a","b","c"}):match("2%.epub$"))
print("Read-only chapter lookup, format retention, archive size and resume link passed")
