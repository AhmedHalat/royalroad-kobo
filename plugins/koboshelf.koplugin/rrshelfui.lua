local UI = require("ui/uimanager")
local Menu = require("ui/widget/menu")
local Info = require("ui/widget/infomessage")
local Network = require("ui/network/manager")

local function note(s) UI:show(Info:new{text=s,timeout=3}) end
local function choice(text,cb) return {text=text,callback=cb} end
local function menu(title,items)
    local m = Menu:new{title=title, item_table=items, covers_fullscreen=true,
        is_borderless=true, is_popout=false, multilines_show_more_text=true,
        onMenuSelect=function(this,item) item.callback(this) end,
        onReturn=function(this) UI:close(this) end}
    UI:show(m)
    return m
end
local function item(text,action,right)
    return {text=text,callback=action,mandatory=right}
end
local function request(fn)
    Network:runWhenOnline(function()
        local wait=Info:new{text="Loading Royal Road…",dismissable=false}
        UI:show(wait)
        UI:scheduleIn(0.1,function()
            local ok,value=pcall(fn)
            UI:close(wait)
            if not ok then
                require("logger").warn("Royal Road discovery",value)
                note("Could not load this page. Please try again.")
            elseif value then value() end
        end)
    end)
end

return {note=note, choice=choice, menu=menu, item=item, request=request}
