local files={["content.opf"]='<item id="one" href="chapter_001.xhtml"/><itemref idref="one"/>'}
local arc={}
function arc:new()return self end
function arc:open()return true end
function arc:close()end
function arc:iterate()
    local path
    return function()
        path=next(files,path)
        if path then return {path=path,mode="file"} end
    end
end
function arc:extractToMemory(path)return files[path]end
function arc:addFileFromMemory(path,text)files[path]=text end
local mock={Reader=arc,info=function()end,dbg=function()end,
 readFromFile=function(path)local f=assert(io.open(path));local s=f:read("*a");f:close();assert(s:find("margin: 2%%"));return s end,
 htmlEscape=function(s)return (s:gsub("&","&amp;"))end,
 htmlEntitiesToUtf8=function(s)return (s:gsub("&amp;","&"))end}
local env=setmetatable({require=function()return mock end},{__index=_G})
local e=assert(loadfile("plugins/royalroad.koplugin/royalroad/epub.lua","t",env))()
local key="chapter_001.xhtml"
e:_addChapters(arc,{{title="Wind & Rain",content="<p>A test.</p><h2>Scene</h2>"}})
assert(files[key]:find('<h1>Wind &amp; Rain</h1>',1,true))
assert(files[key]:find('href="royalroad.css"',1,true))
files[key]=files[key]:gsub('h1>','h2>')
for i=1,3 do
 local chapters=e:extractChaptersFromEPUB("test.epub")
 assert(chapters[1].title=="Wind & Rain")
 assert(chapters[1].content:match("^%s*<p>A test%.</p><h2>Scene</h2>%s*$"))
 e:_addChapters(arc,chapters)
 assert(select(2,files[key]:gsub("<h1>",""))==1)
end
print("Stylesheet loading, legacy chapters and repeated updates passed")
