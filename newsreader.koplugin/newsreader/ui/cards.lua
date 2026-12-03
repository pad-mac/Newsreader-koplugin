-- The home feed's cards and the lists' rows, after the web app's (web/js/app.js: card(), itemRow()).
-- Each builder takes the width it may fill and a context with what a tap or a long press does.
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local OverlapGroup = require("ui/widget/overlapgroup")
local T = require("newsreader/ui/theme")
local TextBoxWidget = require("ui/widget/textboxwidget")
local U = require("newsreader/util")
local W = require("newsreader/ui/widgets")
local S = T.S
local C = T.color

local Cards = {}

local BORDER = S(T.size.border)

local function frame(inner, opts)
    opts = opts or {}
    return FrameContainer:new{
        bordersize = BORDER,
        color = opts.border or C.line,
        background = opts.bg or C.card,
        radius = S(T.size.radius),
        padding = 0,
        padding_top = opts.pt, padding_bottom = opts.pb, padding_left = opts.pl, padding_right = opts.pr,
        inner,
    }
end
Cards.frame = frame

local function pad(inner, t, r, b, l)
    return FrameContainer:new{
        bordersize = 0, background = nil, radius = 0, padding = 0,
        padding_top = S(t), padding_right = S(r), padding_bottom = S(b), padding_left = S(l),
        inner,
    }
end
Cards.pad = pad

local function ptfBold(bold, rest)
    return TextBoxWidget.PTF_HEADER .. TextBoxWidget.PTF_BOLD_START .. bold .. TextBoxWidget.PTF_BOLD_END .. (rest or "")
end
Cards.ptfBold = ptfBold

local function frontLabel(front)
    if not front then return nil end
    return front == 1 and "Lead story" or "Front page"
end

--[[--
The source line: icon, name, (front page), and the time at the right end.
]]
local function srcLine(feed, time, width, opts)
    opts = opts or {}
    feed = feed or {}
    local time_w = W.text(U.timeLabel(time), T.size.time, { color = C.ink2 })
    local tsz = time_w:getSize()
    local parts = {}
    local used = 0
    if opts.icon ~= false then
        local ic = W.sourceIcon(feed, T.size.src_icon)
        parts[#parts + 1] = ic
        parts[#parts + 1] = W.hspace(S(9))
        used = used + S(T.size.src_icon) + S(9)
    end
    local name = feed.title or ""
    local fl = frontLabel(opts.front)
    if fl then name = name .. "  ·  " .. fl end
    local name_max = width - used - tsz.w - S(10)
    local nw = W.text(name, T.size.src, { bold = true, color = opts.dim and C.ink2 or C.ink, max_width = name_max })
    parts[#parts + 1] = nw
    local fill = width - used - nw:getSize().w - tsz.w
    parts[#parts + 1] = W.hspace(math.max(0, fill))
    parts[#parts + 1] = time_w
    return W.row(parts, "center")
end
Cards.srcLine = srcLine

--- "Also in X and Y": the other sources that tell the same story.
local function alsoLine(it, width)
    if not it.also or #it.also == 0 then return nil end
    local names = {}
    for _, a in ipairs(it.also) do
        if a.feed and a.feed.title and a.feed.title ~= "" then names[#names + 1] = a.feed.title end
    end
    if #names == 0 then return nil end
    local text
    if #names <= 2 then text = "Also in " .. table.concat(names, " and ")
    else text = string.format("Also in %s, %s and %d more", names[1], names[2], #names - 2) end
    return W.column({
        W.vspace(S(9)),
        W.row({ W.icon("stack", 16), W.hspace(S(6)), W.text(text, 13.5, { bold = true, color = C.ink2, max_width = width - S(22) }) }),
    })
end

--- The source on a white label over the top of a picture (on the phone: white text over a dark gradient).
local function picLabel(feed, time, front, max_w)
    local name = (feed and feed.title or "")
    local fl = frontLabel(front)
    if fl then name = name .. "  ·  " .. fl end
    local tl = U.timeLabel(time)
    if tl ~= "" then name = name .. "  ·  " .. tl end
    local inner = W.row({
        W.sourceIcon(feed, 20), W.hspace(S(7)),
        W.text(name, 13.5, { bold = true, max_width = max_w - S(20) - S(7) - S(20) }),
    })
    return FrameContainer:new{
        bordersize = 0, background = C.card, radius = S(10),
        padding = 0, padding_top = S(4), padding_bottom = S(4), padding_left = S(7), padding_right = S(10),
        inner,
    }
end

--- A picture across the top of a card, with its source on a label over it. (2:1 rather than the phone's
--- 16:9: in grey a picture tells less, and a page holds more.) square = no rounded corners (inside a card).
local function topPicture(it, inner_w, opened, square)
    local pic_h = math.floor(inner_w / 2)
    local pic = W.Picture:new{
        path = it.image, width = inner_w, height = pic_h,
        radius = square and 0 or (S(T.size.radius) - BORDER), corners = "top", dim = opened,
    }
    local label = picLabel(it.feed, it.publishedAt, it.front, inner_w - S(28))
    label.overlap_offset = { S(14), S(14) }
    return OverlapGroup:new{ dimen = Geom:new{ w = inner_w, h = pic_h }, pic, label }, pic
end

local function titleW(text, width, opened, size, max_lines)
    return W.para(text, size or T.size.card_title, width, { bold = true, color = opened and C.ink2 or C.ink, max_lines = max_lines or 4, line_height = 1.25 })
end
local function excerptW(text, width, opened, max_lines)
    if not text or text == "" then return nil end
    return W.para(U.oneLine(text), T.size.excerpt, width, { color = opened and C.ink3 or C.ink2, max_lines = max_lines or 4, line_height = 1.4 })
end

-- ---- the cards of Home -------------------------------------------------------------------------------

function Cards.hero(it, width, ctx)
    local inner_w = width - 2 * BORDER
    local body_w = inner_w - S(36)
    local opened = it.opened
    local top, pic = topPicture(it, inner_w, opened)
    local ex = excerptW(it.summary, body_w, opened, 3)
    local body = W.column({
        titleW(it.title, body_w, opened),
        ex and W.vspace(S(6)) or nil,
        ex,
        alsoLine(it, body_w),
    })
    local card = frame(W.column({ top, pad(body, 13, 18, 17, 18) }))
    return W.Tappable:new{ card, on_tap = function() ctx.openItem(it) end, on_hold = function() ctx.itemMenu(it, it.feed) end }
end

function Cards.thumb(it, width, ctx, compact)
    local inner_w = width - 2 * BORDER - S(36)
    local opened = it.opened
    local thumb = S(compact and 76 or T.size.thumb)
    local pic = W.Picture:new{ path = (it.thumb and it.thumb ~= "") and it.thumb or it.image, width = thumb, height = thumb, radius = S(12), dim = opened }
    local side_w = inner_w - thumb - S(14)
    local duo
    if it.summary and it.summary ~= "" and not compact then
        -- the headline across the card, the picture beside the preview lines under it
        duo = W.column({
            titleW(it.title, inner_w, opened),
            W.vspace(S(9)),
            W.row({ excerptW(it.summary, side_w, opened, 4), W.hspace(S(14)), pic }, "top"),
        })
    else
        duo = W.row({ titleW(it.title, side_w, opened), W.hspace(S(14)), pic }, "top")
    end
    local body = W.column({
        srcLine(it.feed, it.publishedAt, inner_w, { front = it.front, dim = opened }),
        W.vspace(S(12)),
        duo,
        alsoLine(it, inner_w),
    })
    local card = frame(pad(body, 16, 18, 18, 18))
    return W.Tappable:new{ card, on_tap = function() ctx.openItem(it) end, on_hold = function() ctx.itemMenu(it, it.feed) end }
end

function Cards.text(it, width, ctx)
    local inner_w = width - 2 * BORDER - S(36)
    local opened = it.opened
    local ex = excerptW(it.summary, inner_w, opened, 4)
    local body = W.column({
        srcLine(it.feed, it.publishedAt, inner_w, { icon = false, front = it.front, dim = opened }),
        W.vspace(S(12)),
        titleW(it.title, inner_w, opened),
        ex and W.vspace(S(6)) or nil,
        ex,
        alsoLine(it, inner_w),
    })
    local card = frame(pad(body, 18, 18, 19, 18))
    return W.Tappable:new{ card, on_tap = function() ctx.openItem(it) end, on_hold = function() ctx.itemMenu(it, it.feed) end }
end

--[[--
Several pieces of one prolific source: its head and one part per piece. Each part is built for the inner
width of the card; the view sets them as rows of one framed list, so the card can go on over a page break.
]]
function Cards.bundleParts(block, ctx)
    local f = block.feed or {}
    local parts = {}
    parts[1] = function(inner_w)
        local text_w = inner_w - S(36)
        local site = U.hostOf(f.site)
        local name = f.title or ""
        local site_part = ""
        if site ~= "" and not name:lower():find(site:match("^[^.]+") or "", 1, true) then site_part = "  –  " .. site end
        return W.Tappable:new{
            pad(W.row({ W.sourceIcon(f, T.size.src_icon), W.hspace(S(9)),
                W.text(name, T.size.src, { bold = true, max_width = text_w - S(35) - (site_part ~= "" and S(120) or 0) }),
                site_part ~= "" and W.text(site_part, T.size.src, { bold = true, color = C.ink3, max_width = S(120) }) or nil,
            }), 15, 18, 13, 18),
            on_hold = function() ctx.itemMenu(nil, f) end,
            flash = false,
        }
    end
    for _, it in ipairs(block.items or {}) do
        it.feed = it.feed or f
        parts[#parts + 1] = function(inner_w)
            local text_w = inner_w - S(36)
            local opened = it.opened
            local img = S(T.size.bundle_img)
            local has_pic = it.thumb and it.thumb ~= ""
            local tw = has_pic and (text_w - img - S(14)) or text_w
            local meta = U.timeLabel(it.publishedAt)
            local fl = frontLabel(it.front)
            local rest = ""
            if fl then rest = rest .. "  ·  " .. fl end
            if it.summary and it.summary ~= "" and not has_pic then rest = rest .. "  ·  " .. U.oneLine(it.summary) end
            local col = W.column({
                W.para(it.title, T.size.bundle_title, tw, { bold = true, color = opened and C.ink2 or C.ink, max_lines = 3, line_height = 1.27 }),
                W.vspace(S(4)),
                W.para(ptfBold(meta, rest), T.size.bundle_meta, tw, { color = opened and C.ink3 or C.ink2, max_lines = 3, line_height = 1.38 }),
                alsoLine(it, tw),
            })
            local pic
            if has_pic then
                pic = W.Picture:new{ path = it.thumb, width = img, height = img, radius = S(12), dim = opened }
            end
            return W.Tappable:new{
                pad(W.row({ col, pic and W.hspace(S(14)) or nil, pic }, "top"), 15, 18, 15, 18),
                on_tap = function() ctx.openItem(it) end,
                on_hold = function() ctx.itemMenu(it, f) end,
            }
        end
    end
    return parts
end

--- A story several sources tell: its head, the lead version, and the others under it (as parts, see above).
function Cards.storyParts(block, ctx)
    local it = block.item
    local parts = {}
    parts[1] = function(inner_w)
        local text_w = inner_w - S(36)
        return pad(W.row({ W.icon("stack", 18), W.hspace(S(7)),
            W.text(string.format("Told by %d of your sources", block.sources or (#(it.also or {}) + 1)), 14, { bold = true, color = C.ink2, max_width = text_w - S(25) }) }), 14, 18, 12, 18)
    end
    parts[2] = function(inner_w)
        local text_w = inner_w - S(36)
        local opened = it.opened
        local lead = {}
        local ex = excerptW(it.summary, text_w, opened, 3)
        if it.image and it.image ~= "" then
            lead[#lead + 1] = topPicture(it, inner_w, opened, true)
            lead[#lead + 1] = pad(W.column({ titleW(it.title, text_w, opened), ex and W.vspace(S(6)) or nil, ex }), 13, 18, 14, 18)
        else
            lead[#lead + 1] = pad(W.column({ srcLine(it.feed, it.publishedAt, text_w, { front = it.front, dim = opened }), W.vspace(S(12)),
                titleW(it.title, text_w, opened), ex and W.vspace(S(6)) or nil, ex }), 14, 18, 14, 18)
        end
        return W.Tappable:new{ W.column(lead), on_tap = function() ctx.openItem(it) end, on_hold = function() ctx.itemMenu(it, it.feed) end }
    end
    local also = it.also or {}
    for i = 1, math.min(4, #also) do
        local v = also[i]
        parts[#parts + 1] = function(inner_w)
            local text_w = inner_w - S(36)
            local tl = W.text(U.timeLabel(v.publishedAt), 13, { color = C.ink2 })
            local tw = text_w - S(20) - S(10) - tl:getSize().w - S(10)
            return W.Tappable:new{
                pad(W.row({ W.sourceIcon(v.feed, 20), W.hspace(S(10)),
                    W.para(v.title, 15, tw, { bold = true, color = v.opened and C.ink2 or C.ink, max_lines = 2, line_height = 1.25 }),
                    W.hspace(S(10)), tl }, "center"), 11, 18, 11, 18),
                on_tap = function() ctx.openItem(v) end,
            }
        end
    end
    if #also > 4 then
        parts[#parts + 1] = function()
            return W.Tappable:new{
                pad(W.text(string.format("%d more", #also - 4), 14, { bold = true, color = C.ink2 }), 11, 18, 12, 18),
                on_tap = function() ctx.showVersions(it) end,
            }
        end
    end
    return parts
end

--- A saved article coming back up: tinted, with a cross to hide it.
function Cards.reading(block, width, ctx)
    local a = block.article
    local inner_w = width - 2 * BORDER - S(36)
    local thumb = S(T.size.thumb)
    local pic
    if a.image and a.image ~= "" then
        pic = W.Picture:new{ path = a.image, width = thumb, height = thumb, radius = S(12), bg = C.tint }
    end
    local x = W.iconButton("close", function() ctx.dismissReading(a) end, { box = 34, size = 18 })
    local label = W.text("From your library", 14.5, { bold = true, color = C.ink2 })
    local head = W.row({ label, W.hspace(inner_w - label:getSize().w - x:getSize().w), x }, "center")
    local lede_w = pic and (inner_w - thumb - S(14)) or inner_w
    local lede = W.para(ptfBold((a.site or "") .. ": ", U.oneLine(a.excerpt or "")), 14.5, lede_w,
        { color = C.ink2, bgcolor = C.tint, max_lines = 4, line_height = 1.4 })
    local body = W.column({
        head,
        W.vspace(S(8)),
        W.para(a.title, T.size.reading_title, inner_w, { bold = true, bgcolor = C.tint, max_lines = 4, line_height = 1.18 }),
        a.publishedAt and W.vspace(S(5)) or nil,
        a.publishedAt and W.text(U.dateLabel(a.publishedAt), 13, { bold = true, color = C.ink2 }) or nil,
        W.vspace(S(9)),
        W.row({ lede, pic and W.hspace(S(14)) or nil, pic }, "top"),
    })
    local card = frame(pad(body, 16, 18, 17, 18), { bg = C.tint, border = C.line })
    return W.Tappable:new{ card, on_tap = function() ctx.openArticle(a) end, on_hold = function() ctx.libraryMenu(a) end }
end

function Cards.block(block, width, ctx)
    local t = block.type
    if t == "hero" then
        if not block.item.image or block.item.image == "" then return Cards.text(block.item, width, ctx) end
        return Cards.hero(block.item, width, ctx)
    elseif t == "thumb" then
        if (not block.item.thumb or block.item.thumb == "") and (not block.item.image or block.item.image == "") then return Cards.text(block.item, width, ctx) end
        return Cards.thumb(block.item, width, ctx)
    elseif t == "text" then return Cards.text(block.item, width, ctx)
    elseif t == "reading" then return Cards.reading(block, width, ctx)
    end
end

--[[--
The compact form of a card, for the end of a page where the full one does not fit (e-ink pages are turned,
not scrolled: a page ending in a large empty space reads as the end of the feed). A lead card becomes a
picture card, a picture card loses its preview lines.
@return function(block, width, ctx) or nil
]]
function Cards.compactFor(block)
    local it = block.item
    if not it then return nil end
    local has_pic = (it.thumb and it.thumb ~= "") or (it.image and it.image ~= "")
    if block.type == "hero" and has_pic then
        return function(b, w, ctx) return Cards.thumb(b.item, w, ctx, true) end
    elseif block.type == "thumb" and has_pic and it.summary and it.summary ~= "" then
        return function(b, w, ctx) return Cards.thumb(b.item, w, ctx, true) end
    end
end

-- ---- rows of the lists (Latest, a source, a folder, Local, the Library) -------------------------------

--- A piece of a feed as a row: headline, source · time (· preview), its picture at the right.
function Cards.itemRow(it, width, ctx, opts)
    opts = opts or {}
    local inner_w = width - S(32)
    local opened = it.opened
    local th = S(T.size.row_img)
    local has_pic = it.thumb and it.thumb ~= ""
    local tw = has_pic and (inner_w - th - S(13)) or inner_w
    local feed = opts.feed or it.feed or {}
    local meta
    if opts.in_feed then
        meta = U.timeLabel(it.publishedAt)
    else
        meta = (feed.title or "") .. "  ·  " .. U.timeLabel(it.publishedAt)
    end
    local summary = opts.summary and it.summary and it.summary ~= "" and ("  ·  " .. U.oneLine(it.summary)) or ""
    local meta_w
    if summary ~= "" then
        meta_w = W.para(ptfBold(meta, summary), T.size.row_meta, tw, { color = opened and C.ink3 or C.ink2, max_lines = 2, line_height = 1.38 })
    else
        meta_w = W.text(meta, T.size.row_meta, { color = opened and C.ink3 or C.ink2, max_width = tw })
    end
    local col = W.column({
        W.para(it.title, T.size.row_title, tw, { bold = true, color = opened and C.ink2 or C.ink, max_lines = 3, line_height = 1.28 }),
        W.vspace(S(3)),
        meta_w,
        alsoLine(it, tw),
    })
    local pic
    if has_pic then pic = W.Picture:new{ path = it.thumb, width = th, height = th, radius = S(10), dim = opened } end
    local content = W.row({ col, pic and W.hspace(S(13)) or nil, pic }, "center")
    return W.Tappable:new{
        pad(content, 13, 16, 13, 16),
        on_tap = function() ctx.openItem(it) end,
        on_hold = function() ctx.itemMenu(it, feed, opts.in_feed) end,
    }
end

--- An article of the Library: picture at the left, title, publication · day · highlights, tags, how far read.
function Cards.libraryRow(a, width, ctx)
    local inner_w = width - S(32)
    local th = S(T.size.row_img)
    local has_pic = a.image and a.image ~= ""
    local tw = has_pic and (inner_w - th - S(13)) or inner_w
    local bits = {}
    if a.site and a.site ~= "" then bits[#bits + 1] = a.site end
    local day = U.dateLabel(a.publishedAt)
    if day ~= "" then bits[#bits + 1] = day elseif a.savedAt then bits[#bits + 1] = "saved " .. U.timeLabel(a.savedAt) end
    if (a.highlightCount or 0) > 0 then bits[#bits + 1] = U.plural(a.highlightCount, "highlight", "highlights") end
    if a.zotero and a.zotero.state == "error" then bits[#bits + 1] = "Zotero failed" end
    local col = {
        W.para((a.title and a.title ~= "") and a.title or a.url, T.size.row_title, tw, { bold = true, max_lines = 3, line_height = 1.28 }),
        W.vspace(S(3)),
        W.text(table.concat(bits, "  ·  "), T.size.row_meta, { color = C.ink2, max_width = tw }),
    }
    if a.tags and #a.tags > 0 then
        col[#col + 1] = W.vspace(S(6))
        col[#col + 1] = W.text("#" .. table.concat(a.tags, "  #"), 12.5, { bold = true, color = C.ink2, max_width = tw })
    end
    local p = tonumber(a.progress) or 0
    if p > 0.03 and p < 0.97 then
        local bar_w = math.min(S(120), tw)
        col[#col + 1] = W.vspace(S(7))
        col[#col + 1] = W.ProgressBar:new{ width = bar_w, height = S(3), value = p }
    end
    local pic
    if has_pic then pic = W.Picture:new{ path = a.image, width = th, height = th, radius = S(10) } end
    local content = W.row({ pic, pic and W.hspace(S(13)) or nil, W.column(col) }, "center")
    return W.Tappable:new{
        pad(content, 13, 16, 13, 16),
        on_tap = function() ctx.openArticle(a) end,
        on_hold = function() ctx.libraryMenu(a) end,
    }
end

return Cards
