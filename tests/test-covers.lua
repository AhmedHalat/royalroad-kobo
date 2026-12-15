local fs=require("lfs")
local root=assert(arg[1])
assert(fs.mkdir(root.."/cache"))
local mb=1024*1024
local setting,free=nil,600*mb
local dialog
local mock={getDataDir=function() return root end,readSetting=function(_,_,v)return setting or v end,
    saveSetting=function(_,_,v) setting=v end,flush=function()end,
    new=function(_,d)return d end,show=function(_,d)dialog=d end,close=function()end}
local env=setmetatable({Shelf={},G_reader_settings=mock,UI=mock,Dialog=mock,
    choice=function(_,cb)return cb end,util={diskUsage=function() return {available=free} end},
    require=function(k) if k=="libs/libkoreader-lfs" then return fs end;return mock end},{__index=_G})
mock.choice=env.choice
mock.diskUsage=env.util.diskUsage
local f=assert(io.open("plugins/koboshelf.koplugin/rrcovers.lua"))
local src=f:read("*a");f:close()
src=src:sub(1,assert(src:find("\nreturn {\n    options=",1,true)))
local sweep,begin,cached,folder,limit,options=assert(load(src.."\nreturn sweep,begin,cached,folder,limit,options","cache","t",env))()
local dir=folder()
local function write(p,size)
    local file=assert(io.open(p,"wb"))
    assert(file:write("\255\216"..string.rep("x",size-4).."\255\217"))
    file:close()
end
local function insert(id,size,age)
    local p=dir..id..".jpg"
    write(p,size)
    local t=os.time()-age
    assert(fs.touch(p,t,t))
end
assert(limit()==50)
write(dir.."untouched.epub",32)
insert(1,20,31*86400)
insert(2,20,5000)
assert(sweep(0)==20 and not cached(1))
assert(cached(2))
for i=3,501 do insert(i,20,1000-i) end
local tmp,finish=begin(502)
assert(tmp and not begin(503))
write(tmp,20);assert(finish(true))
local bytes,count=sweep(0)
assert(count==500 and bytes==10000 and cached(2) and not cached(3))
free=500*mb
assert(not begin(503))
free=600*mb
setting=10
sweep(0,true)
for i=1,21 do insert(i,512*1024,100-i) end
assert(sweep(0)==10*mb and not cached(1))
tmp,finish=begin(22)
write(tmp,40)
env.Shelf.coverOptions=options
env.Shelf:coverOptions()
dialog.buttons[3][1]()
assert(not finish(true) and sweep(0)==0 and fs.attributes(dir.."untouched.epub"))
dialog.buttons[1][1]()
assert(limit()==0 and not begin(12))
dialog.buttons[2][2]()
assert(limit()==100 and not begin("../x"))
print("Cover cache passed: expiry, access order, 500 entries, byte limit, low space, clear during write, off and isolation")
