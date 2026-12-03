-- An article on the device: the server's text written as a small HTML file with its pictures beside it,
-- styled like the web reader, for KOReader's own reader to open.
local Api = require("newsreader/api")
local Device = require("device")
local Images = require("newsreader/images")
local LuaSettings = require("luasettings")
local Store = require("newsreader/store")
local U = require("newsreader/util")
local lfs = require("libs/libkoreader-lfs")
local md5 = require("ffi/sha2").md5
local util = require("util")
local Screen = Device.screen

local Article = {}

function Article.dir(id)
    return Store.articles_dir .. "/" .. tostring(id)
end

--- The article id of a file the plugin wrote, or nil for any other document.
function Article.idFromPath(path)
    if type(path) ~= "string" then return nil end
    local prefix = Store.articles_dir .. "/"
    if path:sub(1, #prefix) ~= prefix then return nil end
    return tonumber(path:sub(#prefix + 1):match("^(%d+)/[^/]+%.html$"))
end

function Article.meta(id)
    return LuaSettings:open(Article.dir(id) .. "/nr.lua")
end

--- The HTML file of an article that is on the device, or nil.
function Article.localFile(id)
    local m = Article.meta(id)
    local name = m:readSetting("file")
    if not name then return nil end
    local f = Article.dir(id) .. "/" .. name
    if lfs.attributes(f, "mode") == "file" then return f end
end

-- items of the feeds and the articles they became (to open a piece offline that was opened before)
function Article.forItem(item_id)
    local map = Store.cacheGet("item_articles", {})
    return map[tostring(item_id)]
end
local function rememberItem(item_id, article_id)
    if not item_id or not article_id then return end
    local map = Store.cacheGet("item_articles", {})
    map[tostring(item_id)] = article_id
    -- keep the newest few thousand
    local n = 0
    for _ in pairs(map) do n = n + 1 end
    if n > 3000 then map = { [tostring(item_id)] = article_id } end
    Store.cacheSet("item_articles", map)
end

local function esc(s)
    s = tostring(s or "")
    return (s:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"):gsub('"', "&quot;"))
end

local function slug(s)
    s = U.oneLine(s or ""):lower()
    s = s:gsub("[%c%p]", " "):gsub("%s+", "-"):gsub("^%-+", ""):gsub("%-+$", "")
    -- keep it short; cut at a character boundary
    if #s > 60 then
        s = s:sub(1, 60)
        while #s > 0 and s:byte(#s) >= 0x80 and s:byte(#s) < 0xC0 do s = s:sub(1, -2) end
        if #s > 0 and s:byte(#s) >= 0xC0 then s = s:sub(1, -2) end
    end
    if s == "" then s = "article" end
    return s
end

--- Width and height of a picture file from its header (PNG, JPEG, GIF, WebP); nil when unknown.
local function picSize(file)
    local fh = io.open(file, "rb")
    if not fh then return nil end
    local data = fh:read(65536) or ""
    fh:close()
    local b = function(i) return data:byte(i) or 0 end
    if data:sub(1, 8) == "\137PNG\r\n\26\n" then
        return b(17) * 16777216 + b(18) * 65536 + b(19) * 256 + b(20), b(21) * 16777216 + b(22) * 65536 + b(23) * 256 + b(24)
    elseif data:sub(1, 3) == "GIF" then
        return b(7) + b(8) * 256, b(9) + b(10) * 256
    elseif data:sub(1, 4) == "RIFF" and data:sub(9, 12) == "WEBP" then
        local kind = data:sub(13, 16)
        if kind == "VP8 " then
            return (b(27) + b(28) * 256) % 16384, (b(29) + b(30) * 256) % 16384
        elseif kind == "VP8L" then
            local b0, b1, b2, b3 = b(22), b(23), b(24), b(25)
            return 1 + b0 + (b1 % 64) * 256, 1 + math.floor(b1 / 64) + b2 * 4 + (b3 % 16) * 1024
        elseif kind == "VP8X" then
            return 1 + b(25) + b(26) * 256 + b(27) * 65536, 1 + b(28) + b(29) * 256 + b(30) * 65536
        end
    elseif data:sub(1, 2) == "\255\216" then
        local i = 3
        while i < #data do
            if b(i) ~= 0xFF then i = i + 1
            else
                local marker = b(i + 1)
                if marker >= 0xC0 and marker <= 0xCF and marker ~= 0xC4 and marker ~= 0xC8 and marker ~= 0xCC then
                    return b(i + 7) * 256 + b(i + 8), b(i + 5) * 256 + b(i + 6)
                end
                local len = b(i + 2) * 256 + b(i + 3)
                if len < 2 then break end
                i = i + 2 + len
            end
        end
    end
    return nil
end

--- The picture address the server gave, asked for at the width of this screen (it never enlarges one).
local function sizedForScreen(src, width)
    if src:find("^/img%?") then
        if src:find("[?&]w=%d+") then
            return (src:gsub("([?&]w=)%d+", "%1" .. width))
        end
        return src .. "&w=" .. width
    end
    if src:find("^https?://") then
        return "/img?u=" .. util.urlEncode(src) .. "&w=" .. width
    end
    return nil
end

--[[--
Fetch the pictures of the content and point it at the local copies. Pictures that do not come are left out
(with their figure, when that held nothing else), as the web reader does.
]]
local function localPictures(html, dir, width)
    local n = 0
    local wide_px = math.floor(width * 0.45)
    html = html:gsub("<img%f[%s/>][^>]*>", function(tag)
        local src = tag:match('%ssrc="([^"]*)"') or tag:match("%ssrc='([^']*)'")
        if not src or src == "" then return "" end
        src = src:gsub("&amp;", "&")
        if src:find("^data:") then
            return '<img src="' .. esc(src) .. '" alt=""/>'
        end
        local remote = sizedForScreen(src, width)
        if not remote then return "" end
        n = n + 1
        local base = dir .. "/pic-" .. n
        local ok = Api.download(remote, base, { block = 15, total = 45 })
        if not ok then return "" end
        local ext = Images.sniffExt(base) or "jpg"
        local name = "pic-" .. n .. "." .. ext
        os.rename(base, dir .. "/" .. name)
        local w = picSize(dir .. "/" .. name)
        -- a picture that is small in itself (a portrait, a logo) is not blown up to the width of the text
        local cls = (not w or w >= wide_px) and "nr-wide" or "nr-small"
        return string.format('<img class="%s" src="%s" alt=""/>', cls, name)
    end)
    -- a figure whose only picture did not come goes too (unless it still has a caption worth keeping)
    html = html:gsub("<figure[^>]*>%s*</figure>", "")
    return html
end

-- The web reader's typography for crengine. Sizes are in em of KOReader's own font size, the body face is
-- the one chosen in KOReader; headings, the date line and captions are in the sans face, as on the phone.
local CSS = [[
html, body { margin: 0; padding: 0; }
body { text-align: left; }
.nr-notice { font-family: "Noto Sans", sans-serif; font-size: 0.74em; line-height: 1.45; padding: 0.7em 0.9em; border: 1px solid #888; border-radius: 0.6em; margin: 0 0 1.6em 0; text-indent: 0; }
.nr-notice b { display: block; }
h1.nr-title { font-family: "Noto Sans", sans-serif; font-size: 1.62em; line-height: 1.12; font-weight: bold; margin: 0 0 0.5em 0; text-align: left; hyphens: none; page-break-after: avoid; }
.nr-meta { margin: 0 0 1.4em 0; page-break-inside: avoid; }
img.nr-icon { float: right; width: 2.2em; height: 2.2em; margin: 0.1em 0 0.3em 0.9em; }
p.nr-dateline { font-family: "Noto Sans", sans-serif; font-size: 0.8em; font-weight: bold; line-height: 1.35; margin: 0 0 0.28em 0; text-indent: 0; text-align: left; }
p.nr-byline { font-size: 0.9em; font-weight: bold; color: #555555; line-height: 1.4; margin: 0; text-indent: 0; text-align: left; }
.nr-content p { margin: 0 0 0.9em 0; text-indent: 0; }
.nr-content h2, .nr-content h3, .nr-content h4, .nr-content h5, .nr-content h6 { font-family: "Noto Sans", sans-serif; line-height: 1.2; margin: 1.7em 0 0.6em 0; text-align: left; hyphens: none; page-break-after: avoid; }
.nr-content h2 { font-size: 1.32em; font-weight: bold; }
.nr-content h3 { font-size: 1.14em; font-weight: bold; }
.nr-content h4, .nr-content h5, .nr-content h6 { font-size: 1em; font-weight: bold; }
.nr-content a { color: inherit; text-decoration: underline; }
.nr-content figure { margin: 1.5em 0; text-align: center; }
.nr-content img.nr-wide { width: 100%; }
.nr-content img.nr-small { }
.nr-content figcaption { font-family: "Noto Sans", sans-serif; font-size: 0.7em; line-height: 1.4; color: #555555; margin-top: 0.65em; text-align: left; hyphens: none; text-indent: 0; }
.nr-content blockquote { margin: 1.4em 0; padding: 0 0 0 1em; border-left: 3px solid #888888; font-style: italic; }
.nr-content ul, .nr-content ol { margin: 0 0 0.9em 0; padding-left: 1.3em; }
.nr-content li { margin-bottom: 0.35em; }
.nr-content pre, .nr-content code { font-family: monospace; font-size: 0.82em; }
.nr-content pre { white-space: pre-wrap; padding: 0.8em; background-color: #eeeeee; text-align: left; hyphens: none; }
.nr-content table { border-collapse: collapse; font-size: 0.82em; font-family: "Noto Sans", sans-serif; margin: 1.4em 0; text-align: left; }
.nr-content td, .nr-content th { border: 1px solid #bbbbbb; padding: 0.3em 0.55em; }
.nr-content hr { border: 0; border-top: 1px solid #bbbbbb; margin: 2em 0; }
.nr-end { margin: 2.6em auto 0 auto; width: 3em; height: 0; border-top: 3px solid #bbbbbb; }
]]

--- The article's file: its head and body as written, around the current stylesheet.
function Article.wrap(dir, file)
    local head = util.readFromFile(dir .. "/head.part", "rb")
    local body = util.readFromFile(dir .. "/body.part", "rb")
    if not head or not body then return false end
    local doc = "<!DOCTYPE html>\n" .. head .. "<style>\n" .. CSS .. "</style>\n</head>\n<body>\n" .. body .. "</body>\n</html>\n"
    return util.writeToFile(doc, file, true)
end

--[[--
Write the article that the server answered with (its JSON) to the device. Runs in a child process: it may
take a while for many pictures, and the screen stays usable meanwhile.
@return article id, or nil and a message
]]
function Article.write(a)
    if type(a) ~= "table" or not a.id then return nil, "The server sent no article" end
    if a.status ~= "ok" then
        return nil, a.refused and "The site refused the server. Open it on the phone and send it with the Safari Shortcut."
            or ("This page could not be fetched" .. ((a.error and a.error ~= "") and (": " .. a.error) or "."))
    end
    local dir = Article.dir(a.id)
    util.makePath(dir)
    local meta = Article.meta(a.id)
    local width = math.min(1400, math.max(Screen:getWidth(), Screen:getHeight()))
    local html = a.html or ""
    local hash = md5(html)
    local name = meta:readSetting("file")
    local file = name and (dir .. "/" .. name)
    local same = file and meta:readSetting("hash") == hash and lfs.attributes(file, "mode") == "file"
    -- the same text, another stylesheet (a new version of the plugin): only the style is put anew around it
    -- (KOReader's positions in the text still hold)
    if same and meta:readSetting("css") ~= md5(CSS) and not Article.wrap(dir, file) then same = false end
    if not same then
        -- the text changed (or this is the first time): the old pictures and the file go
        for f in lfs.dir(dir) do
            if f:match("^pic%-") or f:match("^icon%.") then os.remove(dir .. "/" .. f) end
        end
        local content = localPictures(html, dir, width)
        local icon = ""
        if a.source and a.source.icon and a.source.icon ~= "" then
            local base = dir .. "/icon"
            if Api.download(a.source.icon:gsub("([?&]w=)%d+", "%1160"), base, { block = 10, total = 20 }) then
                local ext = Images.sniffExt(base) or "png"
                os.rename(base, base .. "." .. ext)
                icon = string.format('<img class="nr-icon" src="icon.%s" alt=""/>', ext)
            end
        end
        local by = {}
        if a.byline and a.byline ~= "" then by[#by + 1] = a.byline end
        local site = (a.site and a.site ~= "") and a.site or U.hostOf(a.url)
        if site ~= "" then by[#by + 1] = site end
        local doubt = a.verdict ~= "full" and not a.trusted and not (a.feed and a.feed.free)
        local notice = ""
        if doubt then
            notice = '<div class="nr-notice"><b>This may not be the whole article</b>'
                .. (a.verdict == "short" and "The text is very short." or "None of the methods got the full text.")
                .. "</div>\n"
        end
        local lang = (a.lang and a.lang ~= "") and a.lang:gsub("_", "-") or "en"
        local head = table.concat({
            '<html lang="', esc(lang), '">\n<head>\n<meta charset="utf-8"/>\n',
            "<title>", esc(a.title ~= "" and a.title or site), "</title>\n",
            '<meta name="author" content="', esc(table.concat(by, " · ")), '"/>\n',
        })
        local body = table.concat({
            notice,
            '<h1 class="nr-title">', esc(a.title), "</h1>\n",
            '<div class="nr-meta">', icon,
            (a.publishedAt and ('<p class="nr-dateline">' .. esc(U.dateLabel(a.publishedAt, true)) .. "</p>") or ""),
            '<p class="nr-byline">', esc(table.concat(by, " · ")), "</p></div>\n",
            '<div class="nr-content">\n', content, "\n</div>\n",
            '<div class="nr-end"></div>\n',
        })
        -- kept apart, so a new stylesheet (a new version of the plugin) can be put around it without fetching again
        util.writeToFile(head, dir .. "/head.part", true)
        util.writeToFile(body, dir .. "/body.part", true)
        name = name or (slug(a.title) .. ".html")
        file = dir .. "/" .. name
        if not Article.wrap(dir, file) then return nil, "The article could not be written to the device" end
        meta:saveSetting("hash", hash)
        meta:saveSetting("file", name)
        -- the text changed under highlights made on an older copy: KOReader's positions in it no longer hold
        meta:saveSetting("rebuilt", true)
    end
    meta:saveSetting("css", md5(CSS))
    meta:saveSetting("id", a.id)
    meta:saveSetting("article", {
        id = a.id, url = a.url, finalUrl = a.finalUrl, title = a.title, site = a.site, byline = a.byline,
        publishedAt = a.publishedAt, saved = a.saved, archived = a.archived, progress = a.progress,
        tags = a.tags, feed = a.feed, zotero = a.zotero, wordCount = a.wordCount,
    })
    meta:saveSetting("server_highlights", a.highlights or {})
    meta:saveSetting("server_at", os.time())
    meta:saveSetting("text_html", html)
    meta:flush()
    return a.id
end

--[[--
Ask the server for an article and write it. `how` is { item = id } (a piece of a feed), { article = id }
(from the Library) or { url = "…" }. Runs in a child process.
@return "ok:<id>" or "error:<message>"
]]
function Article.fetch(how)
    -- (runs in a child process: an error there must come back as an answer, not as silence)
    local ok, ret = xpcall(Article.fetchNow, debug.traceback, how)
    if ok then return ret end
    pcall(function() require("newsreader/guard").report("opening the article (child)", ret, true) end)
    return "error:The article could not be written to the device: " .. (tostring(ret):match("^[^\n]*") or "")
end

function Article.fetchNow(how)
    local ok, data
    if how.item then
        ok, data = Api.post("/api/items/" .. how.item .. "/open", {}, { timeout = { 30, 90 } })
    elseif how.article then
        ok, data = Api.get("/api/articles/" .. how.article, { timeout = { 30, 90 } })
    elseif how.url then
        ok, data = Api.post("/api/articles/open", { url = how.url, save = how.save or nil }, { timeout = { 30, 90 } })
    end
    if not ok then return "error:" .. tostring(data) end
    local a = data and data.article
    local id, err = Article.write(a)
    if not id then return "error:" .. tostring(err) end
    return "ok:" .. id
end

--- After the child wrote it: the parent remembers which item became which article.
function Article.opened(how, id)
    if how.item then rememberItem(how.item, id) end
end

--- The article's record as last written (title, saved, tags …).
function Article.info(id)
    return Article.meta(id):readSetting("article") or {}
end

function Article.setInfo(id, patch)
    local m = Article.meta(id)
    local a = m:readSetting("article") or {}
    for k, v in pairs(patch) do a[k] = v end
    m:saveSetting("article", a)
    m:flush()
end

--- Remove articles not opened for a month (their files and pictures; the server keeps everything).
function Article.prune(max_age_days)
    local cutoff = os.time() - (max_age_days or 30) * 86400
    if lfs.attributes(Store.articles_dir, "mode") ~= "directory" then return end
    for name in lfs.dir(Store.articles_dir) do
        if name:match("^%d+$") then
            local dir = Store.articles_dir .. "/" .. name
            local t = lfs.attributes(dir .. "/nr.lua", "modification")
            if t and t < cutoff then
                require("ffi/util").purgeDir(dir)
            end
        end
    end
end

return Article
