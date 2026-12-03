-- Where the plugin keeps things: its settings, the pictures, the articles, and what still has to reach the server.
local DataStorage = require("datastorage")
local LuaSettings = require("luasettings")
local lfs = require("libs/libkoreader-lfs")
local util = require("util")

local Store = {}

Store.root = DataStorage:getDataDir() .. "/newsreader"
Store.img_dir = Store.root .. "/img"
Store.articles_dir = Store.root .. "/articles"

local function ensure(dir)
    if lfs.attributes(dir, "mode") ~= "directory" then util.makePath(dir) end
end

function Store.ensureDirs()
    ensure(Store.root)
    ensure(Store.img_dir)
    ensure(Store.articles_dir)
end

local settings
function Store.settings()
    if not settings then
        settings = LuaSettings:open(DataStorage:getSettingsDir() .. "/newsreader.lua")
    end
    return settings
end

function Store.get(key, default)
    local v = Store.settings():readSetting(key)
    if v == nil then return default end
    return v
end

function Store.set(key, value)
    local s = Store.settings()
    if value == nil then s:delSetting(key) else s:saveSetting(key, value) end
    s:flush()
end

--- The server's address, without a slash at the end.
function Store.server()
    local s = Store.get("server", "")
    return (s:gsub("/+$", ""))
end

-- ---- caches (the last Home for offline use, which feed item became which article): a file of their own,
-- so a change of setting does not rewrite them and they do not slow down the settings

local cache
local function c()
    if not cache then
        ensure(Store.root)
        cache = LuaSettings:open(Store.root .. "/cache.lua")
    end
    return cache
end

function Store.cacheGet(key, default)
    local v = c():readSetting(key)
    if v == nil then return default end
    return v
end

function Store.cacheSet(key, value)
    if value == nil then c():delSetting(key) else c():saveSetting(key, value) end
    c():flush()
end

-- ---- the queue: changes made here that the server has not had yet (offline, or the reader closed quickly)

local queue
local function q()
    if not queue then queue = LuaSettings:open(Store.root .. "/queue.lua") end
    return queue
end

function Store.queue()
    return q():readSetting("ops") or {}
end

function Store.enqueue(op)
    ensure(Store.root)
    local ops = Store.queue()
    -- a newer change to the same thing replaces the older one (progress, colour, note)
    if op.key then
        for i = #ops, 1, -1 do
            if ops[i].key == op.key then table.remove(ops, i) end
        end
    end
    op.at = os.time()
    table.insert(ops, op)
    q():saveSetting("ops", ops)
    q():flush()
end

function Store.setQueue(ops)
    q():saveSetting("ops", ops)
    q():flush()
end

return Store
