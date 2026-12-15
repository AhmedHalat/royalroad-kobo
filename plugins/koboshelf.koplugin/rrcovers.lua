local UI = require("ui/uimanager")
local Dialog = require("ui/widget/buttondialog")
local util = require("util")
local choice = require("rrshelfui").choice
-- Only numeric fiction IDs in this private directory belong to the cache.
local fs=require("libs/libkoreader-lfs")
local MB=1024*1024
local reserve=512*1024
local cache={generation=0}
local function limit()
    local n=G_reader_settings:readSetting("rr_cover_mb",50)
    return ({[0]=true,[10]=true,[25]=true,[50]=true,[100]=true})[n] and n or 50
end
local function allowed(url)
    return url and (url:match("^https://[%w.-]*%.royalroadcdn%.com/") or url:match("^https://www%.royalroad%.com/"))
end
local function folder()
    if not fs.dir then return end
    local path=require("datastorage"):getDataDir().."/cache/rr-thumbnails/"
    if fs.attributes(path,"mode")~="directory" and not fs.mkdir(path) then return end
    return path
end
local function sweep(extra,clear)
    local dir=folder()
    if not dir then return end
    if not cache.busy then os.remove(dir.."incoming.tmp") end
    local files,total={},0
    local cutoff=os.time()-30*86400
    for name in fs.dir(dir) do
        if name:match("^%d+%.jpg$") then
            local path=dir..name
            local a=fs.attributes(path)
            if a and a.mode=="file" then
                total=total+a.size
                files[#files+1]={path=path,time=a.modification,size=a.size}
            end
        end
    end
    table.sort(files,function(a,b) return a.time<b.time end)
    local count,max=#files,limit()*MB
    for _,f in ipairs(files) do
        if clear or max==0 or f.time<cutoff or total+extra>max or count+(extra>0 and 1 or 0)>500 then
            if os.remove(f.path) then total=total-f.size;count=count-1 end
        end
    end
    return total,count
end
local function readJPEG(path)
    local f=io.open(path,"rb")
    if not f then return end
    local data=f:read(reserve+1)
    f:close()
    if data and #data<=reserve and data:sub(1,2)=="\255\216" and data:sub(-2)=="\255\217" then return data end
    os.remove(path)
end
local function cached(id)
    if limit()==0 or not tostring(id):match("^%d+$") then return end
    local dir=folder()
    if not dir then return end
    local p=dir..id..".jpg"
    local t=fs.attributes(p,"modification")
    if not t then return end
    if t<os.time()-30*86400 then os.remove(p);return end
    local data=readJPEG(p)
    if data then fs.touch(p);return data end
end
local function encode(data,tmp)
    if not data or #data>8*MB then return end
    local bb=require("ui/renderimage"):renderImageData(data,#data,false,240,360)
    if not bb then return end
    local BB=require("ffi/blitbuffer")
    local rgb=BB.new(240,360,BB.TYPE_BBRGB32)
    rgb:blitFrom(bb,0,0,0,0,240,360)
    bb:free()
    local ok=pcall(rgb.writeJPG,rgb,tmp,75)
    rgb:free()
    return ok
end
-- One encoder at a time. Reserve room for the staging file before writing.
local function begin(id)
    if cache.busy or limit()==0 or not tostring(id):match("^%d+$") then return end
    local dir=folder()
    if not dir then return end
    local ok,usage=pcall(util.diskUsage,dir)
    if not ok or not usage or (usage.available or 0)<500*MB+reserve then return end
    local total,count=sweep(reserve)
    if not total or total+reserve>limit()*MB or count>=500 then return end
    cache.busy=true
    local tmp,gen=dir.."incoming.tmp",cache.generation
    return tmp,function(keep)
        cache.busy=false
        if keep and gen==cache.generation and limit()>0 and readJPEG(tmp) then
            if os.rename(tmp,dir..id..".jpg") then return true end
        end
        os.remove(tmp)
    end
end
local function storeCover(id,data)
    local tmp,finish=begin(id)
    if tmp then local ok,result=pcall(encode,data,tmp);finish(ok and result) end
end
local function loadThumb(rr,r,callback)
    if not allowed(r.cover) then return end
    local tmp,finish=begin(r.id)
    if not tmp then return end
    local process=require("ffi/util")
    local ok,pid=pcall(process.runInSubProcess,function()
        encode(rr:fetchImage(r.cover),tmp)
    end)
    if not ok or not pid then finish(false);return end
    local function poll()
        if not process.isSubProcessDone(pid) then UI:scheduleIn(0.25,poll);return end
        callback(finish(true))
    end
    UI:scheduleIn(0.25,poll)
    return true
end
local function options(self)
    local total,count=sweep(0)
    local d
    local function change(n)
        cache.generation=cache.generation+1
        if n then
            G_reader_settings:saveSetting("rr_cover_mb",n)
            G_reader_settings:flush()
        end
        sweep(0,not n)
        UI:close(d)
        if self.resultsMenu and not self.resultsMenu.closed then
            self.resultsMenu.coverPaused=not n
            self.resultsMenu:updateItems()
        end
        self:coverOptions()
    end
    local options={}
    for _,n in ipairs({0,10,25,50,100}) do
        options[#options+1]=choice((limit()==n and "✓ " or "")..(n==0 and "Off" or n.." MB"),function() change(n) end)
    end
    d=Dialog:new{title="Cover cache\n"..(total and string.format("%.2f MB   ·   %d / 500 covers",total/MB,count) or "Storage unavailable")
        .."\nUnused covers expire after 30 days",buttons={
        {options[1],options[2],options[3]}, {options[4],options[5]},
        {choice("Clear cache",function() change() end),choice("Back",function() UI:close(d) end)}}}
    UI:show(d)
end

return {
    options=options, limit=limit, allowed=allowed, read=cached, store=storeCover,
    fetch=loadThumb, sweep=sweep, busy=function() return cache.busy end,
}
