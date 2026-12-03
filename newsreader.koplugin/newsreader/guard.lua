--[[--
An error in the plugin must never take KOReader down with it. Everything KOReader calls in the plugin (taps,
drawing, menus, dialogs, timers, network callbacks) goes through here: an error stops only what the plugin was
doing, is shown in a short message, and is written to koreader/newsreader/error.log with its traceback.
]]
local DataStorage = require("datastorage")
local logger = require("logger")

local Guard = {
    version = "?",       -- the plugin's version (main.lua sets it)
}

local LOG_MAX = 200 * 1024

function Guard.logFile()
    return DataStorage:getDataDir() .. "/newsreader/error.log"
end

local function koreaderVersion()
    local ok, v = pcall(function() return require("version"):getCurrentRevision() end)
    return ok and v or "?"
end

local function deviceModel()
    local ok, m = pcall(function() return require("device").model end)
    return ok and tostring(m) or "?"
end

--- Append an entry to the log (kept under LOG_MAX: the oldest half goes when it grows past it).
local function writeLog(where, trace)
    local file = Guard.logFile()
    pcall(function()
        local lfs = require("libs/libkoreader-lfs")
        local dir = file:match("^(.*)/[^/]+$")
        if lfs.attributes(dir, "mode") ~= "directory" then lfs.mkdir(dir) end
        local size = lfs.attributes(file, "size") or 0
        if size > LOG_MAX then
            local fh = io.open(file, "rb")
            local old = fh and fh:read("*a") or ""
            if fh then fh:close() end
            local keep = old:sub(-math.floor(LOG_MAX / 2))
            keep = keep:gsub("^.-\n(=== )", "%1", 1)
            fh = io.open(file, "wb")
            if fh then fh:write(keep) fh:close() end
        end
        local fh = io.open(file, "ab")
        if not fh then return end
        fh:write(string.format("=== %s  News Reader %s  KOReader %s  %s\n%s\n%s\n\n",
            os.date("%Y-%m-%d %H:%M:%S"), Guard.version, koreaderVersion(), deviceModel(), where or "", trace))
        fh:close()
    end)
end

--- The first line of an error, without the file and line it came from (for the message on the screen).
local function shortMessage(err)
    local s = tostring(err or ""):match("^[^\n]*") or ""
    s = s:gsub("^.-%.lua:%d+: ", "")
    if #s > 160 then s = s:sub(1, 157) .. "…" end
    return s
end

local last_shown = 0
local function show(where, err)
    -- one message at a time: an error while drawing would otherwise ask for a message on every refresh
    local now = os.time()
    if now - last_shown < 4 then return end
    last_shown = now
    pcall(function()
        local UIManager = require("ui/uimanager")
        local InfoMessage = require("ui/widget/infomessage")
        UIManager:nextTick(function()
            pcall(function()
                UIManager:show(InfoMessage:new{
                    text = "News Reader ran into an error" .. (where and (" (" .. where .. ")") or "") .. ":\n\n"
                        .. shortMessage(err) .. "\n\nKOReader keeps running. Details: News Reader → Show the last error "
                        .. "(koreader/newsreader/error.log).",
                })
            end)
        end)
    end)
end

--- Record an error (trace: the traceback). quiet: only the log, no message.
function Guard.report(where, trace, quiet)
    trace = tostring(trace)
    pcall(logger.err, "NewsReader: error in", where or "?", trace)
    writeLog(where, trace)
    if not quiet then show(where, trace) end
end

local function traceback(err)
    return debug.traceback(tostring(err), 2)
end

--[[--
Call fn(...) protected. Answers true and fn's results, or false after reporting the error.
@param where what the plugin was doing (for the message and the log)
]]
function Guard.call(where, fn, ...)
    local res = { xpcall(fn, traceback, ...) }
    if res[1] then return unpack(res, 1, table.maxn(res)) end
    Guard.report(where, res[2])
    return false
end

--- The same, reporting to the log only.
function Guard.quiet(where, fn, ...)
    local res = { xpcall(fn, traceback, ...) }
    if res[1] then return unpack(res, 1, table.maxn(res)) end
    Guard.report(where, res[2], true)
    return false
end

--- fn wrapped: KOReader may call it, an error stays in the plugin. (The results of fn are passed on.)
function Guard.wrap(where, fn)
    if type(fn) ~= "function" then return fn end
    return function(...)
        local res = { Guard.call(where, fn, ...) }
        if res[1] then return unpack(res, 2, table.maxn(res)) end
    end
end

--- Buttons of a ButtonDialog, InputDialog or MultiInputDialog (rows of buttons): every callback wrapped.
function Guard.buttons(rows, where)
    for _, row in ipairs(rows or {}) do
        for _, b in ipairs(row) do
            b.callback = Guard.wrap(where or b.text, b.callback)
            b.hold_callback = Guard.wrap(where or b.text, b.hold_callback)
        end
    end
    return rows
end

--[[--
A menu table for KOReader's menu: every function in it wrapped. A failing text or check answers something
harmless; a failing submenu shows the error as its only entry.
]]
function Guard.menu(items, where)
    where = where or "the menu"
    for _, item in ipairs(items or {}) do
        local name = item.text or where
        local text_func, checked_func, enabled_func = item.text_func, item.checked_func, item.enabled_func
        if text_func then
            item.text_func = function(...)
                local ok, t = Guard.quiet(name, text_func, ...)
                return ok and t or "News Reader: (error, see Show the last error)"
            end
        end
        if checked_func then
            item.checked_func = function(...)
                local ok, v = Guard.quiet(name, checked_func, ...)
                return ok and v or false
            end
        end
        if enabled_func then
            item.enabled_func = function(...)
                local ok, v = Guard.quiet(name, enabled_func, ...)
                return ok and v or false
            end
        end
        item.callback = Guard.wrap(name, item.callback)
        item.hold_callback = Guard.wrap(name, item.hold_callback)
        if item.sub_item_table_func then
            local f = item.sub_item_table_func
            item.sub_item_table_func = function(...)
                local ok, t = Guard.call("building the menu", f, ...)
                if ok and type(t) == "table" then return Guard.menu(t, name) end
                return { { text = "This menu could not be built. See News Reader → Show the last error.", enabled = false } }
            end
        end
        if item.sub_item_table then Guard.menu(item.sub_item_table, name) end
    end
    return items
end

function Guard.hasErrors()
    local ok, size = pcall(function() return require("libs/libkoreader-lfs").attributes(Guard.logFile(), "size") end)
    return ok and (size or 0) > 0
end

--- The latest entries of the log (for reading on the device).
function Guard.lastErrors(max_bytes)
    local fh = io.open(Guard.logFile(), "rb")
    if not fh then return nil end
    local s = fh:read("*a") or ""
    fh:close()
    if s == "" then return nil end
    max_bytes = max_bytes or 12000
    if #s > max_bytes then s = s:sub(-max_bytes):gsub("^.-\n(=== )", "%1", 1) end
    -- newest first
    local entries = {}
    for e in s:gmatch("(=== .-)\n\n") do table.insert(entries, 1, e) end
    if #entries == 0 then return s end
    return table.concat(entries, "\n\n")
end

return Guard
