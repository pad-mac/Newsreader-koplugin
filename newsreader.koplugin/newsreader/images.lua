-- Pictures: fetched from the server's picture proxy in the background, kept on disk, drawn cropped to fill
-- their box (as object-fit: cover) with rounded corners.
local Blitbuffer = require("ffi/blitbuffer")
local Api = require("newsreader/api")
local Guard = require("newsreader/guard")
local Store = require("newsreader/store")
local UIManager = require("ui/uimanager")
local ffiutil = require("ffi/util")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local md5 = require("ffi/sha2").md5

local Images = {}

--- The file a server picture address ("/img?u=…&w=400") is kept in.
function Images.file(path)
    if type(path) ~= "string" or path == "" then return nil end
    return Store.img_dir .. "/" .. md5(path)
end

function Images.have(path)
    local f = Images.file(path)
    return f and lfs.attributes(f, "mode") == "file"
end

-- ---- fetching ---------------------------------------------------------------------------------

local busy = false
local waiting = {}      -- paths asked for while a batch runs
local failed = {}       -- path -> time of the last failure (not asked for again for a while)

--[[--
Fetch the pictures that are not here yet, in a child process (the screen stays usable), then call done(n)
once with the number that arrived. One refresh for the lot, not one per picture: that is kinder to e-ink.
]]
function Images.fetch(paths, done)
    local want, seen = {}, {}
    local now = os.time()
    for _, p in ipairs(paths or {}) do
        if p and not seen[p] and not Images.have(p) and not (failed[p] and now - failed[p] < 600) then
            seen[p] = true
            want[#want + 1] = p
        end
    end
    if #want == 0 then
        if done then done(0) end
        return
    end
    if busy then
        for _, p in ipairs(want) do waiting[#waiting + 1] = p end
        -- the running batch calls back when it ends; the caller asks again then
        if done then table.insert(waiting, { done = done }) end
        return
    end
    Store.ensureDirs()
    busy = true
    local pid = ffiutil.runInSubProcess(function()
        for _, p in ipairs(want) do
            local ok = Api.download(p, Images.file(p), { block = 10, total = 30 })
            if not ok then
                -- an empty marker beside it says it failed (the parent reads these)
                local fh = io.open(Images.file(p) .. ".failed", "w")
                if fh then fh:close() end
            end
        end
    end)
    if not pid then
        busy = false
        logger.warn("NewsReader: could not start the picture download")
        if done then done(0) end
        return
    end
    local check
    check = Guard.wrap("loading pictures", function()
        if not ffiutil.isSubProcessDone(pid) then
            UIManager:scheduleIn(0.25, check)
            return
        end
        busy = false
        local n = 0
        for _, p in ipairs(want) do
            local f = Images.file(p)
            if lfs.attributes(f .. ".failed", "mode") then
                os.remove(f .. ".failed")
                failed[p] = os.time()
            elseif lfs.attributes(f, "mode") == "file" then
                n = n + 1
            end
        end
        if done then done(n) end
        -- what was asked for meanwhile
        if #waiting > 0 then
            local again, cbs = {}, {}
            for _, x in ipairs(waiting) do
                if type(x) == "table" then cbs[#cbs + 1] = x.done else again[#again + 1] = x end
            end
            waiting = {}
            Images.fetch(again, function(m)
                for _, cb in ipairs(cbs) do cb(m) end
            end)
        end
    end)
    UIManager:scheduleIn(0.25, check)
end

-- ---- drawing ----------------------------------------------------------------------------------

local cache = {}        -- key -> { bb, used }
local cache_n = 0
local CACHE_MAX = 40
local tick = 0

local function evict()
    while cache_n > CACHE_MAX do
        local oldest_k, oldest_t
        for k, v in pairs(cache) do
            if not oldest_t or v.used < oldest_t then oldest_k, oldest_t = k, v.used end
        end
        if not oldest_k then break end
        if cache[oldest_k].bb then cache[oldest_k].bb:free() end
        cache[oldest_k] = nil
        cache_n = cache_n - 1
    end
end

function Images.clearCache()
    for _, v in pairs(cache) do
        if v.bb then v.bb:free() end
    end
    cache = {}
    cache_n = 0
end

--- Corners outside a quarter circle of radius r take the colour of what lies behind the picture.
local function roundCorners(bb, r, bg, corners)
    if not r or r <= 0 then return end
    local w, h = bb:getWidth(), bb:getHeight()
    r = math.min(r, math.floor(w / 2), math.floor(h / 2))
    local r2 = r * r
    local top = corners ~= "bottom"
    local bottom = corners ~= "top"
    for dy = 0, r - 1 do
        local cy = r - dy - 0.5
        for dx = 0, r - 1 do
            local cx = r - dx - 0.5
            if cx * cx + cy * cy > r2 then
                if top then
                    bb:setPixel(dx, dy, bg)
                    bb:setPixel(w - 1 - dx, dy, bg)
                end
                if bottom then
                    bb:setPixel(dx, h - 1 - dy, bg)
                    bb:setPixel(w - 1 - dx, h - 1 - dy, bg)
                end
            end
        end
    end
end

--[[--
The picture in a box of w × h: scaled to cover it and cut to it, centred (as object-fit: cover), corners rounded.
With contain = true it is scaled to fit inside instead (a small picture is never enlarged), on bg.
@return BlitBuffer (owned by the cache: do not free) or nil
]]
function Images.render(path, w, h, opts)
    opts = opts or {}
    local file = Images.file(path)
    if not file or lfs.attributes(file, "mode") ~= "file" then return nil end
    w, h = math.floor(w), math.floor(h)
    if w < 2 or h < 2 then return nil end
    local bg = opts.bg or Blitbuffer.COLOR_WHITE
    local key = table.concat({ file, w, h, opts.radius or 0, opts.contain and 1 or 0, bg:getColor8().a, opts.corners or "all" }, "|")
    tick = tick + 1
    local hit = cache[key]
    if hit then
        hit.used = tick
        return hit.bb
    end
    local RenderImage = require("ui/renderimage")
    local ok, src = pcall(RenderImage.renderImageFile, RenderImage, file, false)
    if not ok or not src then
        logger.warn("NewsReader: picture not readable", path)
        return nil
    end
    local iw, ih = src:getWidth(), src:getHeight()
    if iw < 2 or ih < 2 then src:free() return nil end
    local out
    if opts.contain then
        local scale = math.min(w / iw, h / ih, 1)
        local sw, sh = math.max(1, math.floor(iw * scale + 0.5)), math.max(1, math.floor(ih * scale + 0.5))
        local scaled = RenderImage:scaleBlitBuffer(src, sw, sh, true)
        out = Blitbuffer.new(w, h, scaled:getType())
        out:fill(bg)
        out:blitFrom(scaled, math.floor((w - sw) / 2), math.floor((h - sh) / 2), 0, 0, sw, sh)
        scaled:free()
    else
        local scale = math.max(w / iw, h / ih)
        local sw, sh = math.max(w, math.ceil(iw * scale)), math.max(h, math.ceil(ih * scale))
        local scaled = RenderImage:scaleBlitBuffer(src, sw, sh, true)
        out = Blitbuffer.new(w, h, scaled:getType())
        -- a little above the middle: faces and headlines in pictures sit high more often than low
        local ox = math.floor((sw - w) / 2)
        local oy = math.floor((sh - h) * (opts.y_ratio or 0.4))
        out:blitFrom(scaled, 0, 0, ox, oy, w, h)
        scaled:free()
    end
    roundCorners(out, opts.radius, bg, opts.corners)
    cache[key] = { bb = out, used = tick }
    cache_n = cache_n + 1
    evict()
    return out
end

--- The kind of picture a file holds, by its first bytes (for a file name crengine recognises).
function Images.sniffExt(file)
    local fh = io.open(file, "rb")
    if not fh then return nil end
    local head = fh:read(16) or ""
    fh:close()
    if head:sub(1, 3) == "\255\216\255" then return "jpg" end
    if head:sub(1, 8) == "\137PNG\r\n\26\n" then return "png" end
    if head:sub(1, 3) == "GIF" then return "gif" end
    if head:sub(1, 4) == "RIFF" and head:sub(9, 12) == "WEBP" then return "webp" end
    if head:find("<svg", 1, true) or head:find("<?xml", 1, true) then return "svg" end
    return nil
end

return Images
