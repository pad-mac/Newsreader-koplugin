--[[--
The News Reader on the e-reader: Home, Library, Latest and Sources, with the web app's cards and lists,
laid out in pages instead of an endless scroll (swipe or the page keys turn them), one refresh per page.
--]]
local Api = require("newsreader/api")
local Article = require("newsreader/article")
local Blitbuffer = require("ffi/blitbuffer")
local ButtonDialog = require("ui/widget/buttondialog")
local Cards = require("newsreader/ui/cards")
local CenterContainer = require("ui/widget/container/centercontainer")
local ConfirmBox = require("ui/widget/confirmbox")
local Device = require("device")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local Guard = require("newsreader/guard")
local Images = require("newsreader/images")
local InfoMessage = require("ui/widget/infomessage")
local InputContainer = require("ui/widget/container/inputcontainer")
local InputDialog = require("ui/widget/inputdialog")
local NetworkMgr = require("ui/network/manager")
local Notification = require("ui/widget/notification")
local Store = require("newsreader/store")
local Sync = require("newsreader/sync")
local T = require("newsreader/ui/theme")
local Trapper = require("ui/trapper")
local U = require("newsreader/util")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local W = require("newsreader/ui/widgets")
local logger = require("logger")
local urlEncode = require("util").urlEncode
local Screen = Device.screen
local S = T.S
local C = T.color

-- What the views hold survives the reader: back from an article, the list is where it was left.
local State = {
    tab = "home",
    stack = {},             -- pages opened over a tab: a source, a folder
    home = { page = 1 },
    latest = { page = 1, mode = "latest", folder = "" },
    library = { page = 1, filter = "saved", tag = "", query = "" },
    sources = { page = 1 },
    edition = { page = 1 },
    localv = { page = 1 },
    server = nil,           -- /api/state (the server's settings, counts)
    fm_dir = nil,           -- where the file browser was when the reader opened
    turns = 0,
}

local View = InputContainer:extend{
    name = "NewsReaderView",
    covers_fullscreen = true,
    is_always_active = true,
}
View.State = State
View.instance = nil

local function notify(text)
    if text == nil or text == "" then return end
    Notification:notify(tostring(text), Notification.SOURCE_ALWAYS_SHOW)
end
View.notify = notify

--- fn once there is a connection (at once when there is one; after KOReader turned Wi-Fi on otherwise).
local function online(fn)
    NetworkMgr:runWhenConnected(Guard.wrap("talking to the server", fn))
end

-- ---- what each view shows -----------------------------------------------------------------------
-- A view (a "screen") holds its state in State[...] and turns its data into entries:
--   { kind = "card" | "row" | "head" | "bar" | "note", group = …, build = function(width) → widget, ids = {…} }
-- Rows of one group that stand together on a page share one framed list, as in the web app.

local Screens = {}

local function noteWidget(w, title, text)
    return Cards.pad(W.column({
        W.para(title, 19, w - S(48), { bold = true, alignment = "center" }),
        text and W.vspace(S(6)) or nil,
        text and W.para(text, 15.5, w - S(48), { color = C.ink2, alignment = "center", line_height = 1.5 }) or nil,
    }, "center"), 56, 24, 56, 24)
end

local function emptyNote(title, text)
    return { kind = "note", build = function(w) return noteWidget(w, title, text) end }
end

local function headEntry(text)
    return {
        kind = "head",
        build = function(w)
            return Cards.pad(W.text(text:upper(), 13, { bold = true, color = C.ink2, max_width = w - S(12) }), 0, 6, 0, 6)
        end,
    }
end

local function chip(label, on, on_tap)
    local text = W.text(label, T.size.chip, { bold = true, color = on and Blitbuffer.COLOR_WHITE or C.ink2 })
    return W.Tappable:new{
        FrameContainer:new{
            bordersize = 0, radius = S(20),
            background = on and C.chip_on or C.chip,
            padding = 0, padding_top = S(7), padding_bottom = S(7), padding_left = S(13), padding_right = S(13),
            text,
        },
        on_tap = on_tap,
    }
end

--- A row of chips (folders, modes, cities, tags): wraps onto further lines when they do not fit.
local function chipsEntry(chips)
    return {
        kind = "bar",
        build = function(w)
            local lines, line, used = {}, {}, 0
            local gap = S(8)
            for _, c in ipairs(chips) do
                local t = chip(c.label, c.on, c.on_tap)
                local cw = t:getSize().w
                if used > 0 and used + gap + cw > w then
                    lines[#lines + 1] = W.row(line)
                    line, used = {}, 0
                end
                if used > 0 then line[#line + 1] = W.hspace(gap); used = used + gap end
                line[#line + 1] = t
                used = used + cw
            end
            if #line > 0 then lines[#lines + 1] = W.row(line) end
            local col = {}
            for i, l in ipairs(lines) do
                if i > 1 then col[#col + 1] = W.vspace(S(8)) end
                col[#col + 1] = l
            end
            return W.column(col)
        end,
    }
end

--- The segmented control (Saved · Highlighted · Archive), as the web app's .seg.
local function segEntry(options, current, on_pick)
    return {
        kind = "bar",
        build = function(w)
            local inner = w - 2 * S(3)
            local each = math.floor(inner / #options)
            local h = S(36)
            local parts = {}
            for _, o in ipairs(options) do
                local on = o[1] == current
                local label = W.text(o[2], T.size.chip, { bold = true, color = on and C.ink or C.ink2 })
                local box = FrameContainer:new{
                    bordersize = on and S(1) or 0, color = C.line, radius = S(9), padding = 0, margin = 0,
                    background = on and C.card or C.chip,
                    CenterContainer:new{ dimen = Geom:new{ w = each - (on and 2 * S(1) or 0), h = h - (on and 2 * S(1) or 0) }, label },
                }
                parts[#parts + 1] = W.Tappable:new{ box, on_tap = function() on_pick(o[1]) end }
            end
            return FrameContainer:new{
                bordersize = 0, radius = S(12), background = C.chip, padding = S(3),
                W.row(parts),
            }
        end,
    }
end

local function blockIds(b)
    local ids = {}
    local function add(it) if it and it.id then ids[#ids + 1] = it.id end end
    if b.type == "bundle" then for _, it in ipairs(b.items or {}) do add(it) end
    elseif b.item then
        add(b.item)
        for _, v in ipairs(b.item.also or {}) do add(v) end
    end
    return ids
end

-- Home --------------------------------------------------------------------------------------------

Screens.home = {
    title = function() return "Today" end,
    subtitle = function() return U.todayLabel() end,
    buttons = function(view) return { { "refresh", function() view:refreshHome() end } } end,
}
function Screens.home.load(view, fresh)
    local st = State.home
    local q = "/api/home?offset=0" .. ((not fresh and st.gen) and ("&gen=" .. st.gen) or "") .. (fresh and "&fresh=1" or "")
    local ok, r = Api.get(q)
    if not ok then return false, r end
    st.gen = r.gen
    st.blocks = r.blocks or {}
    st.next = r.next
    st.page = 1
    Store.cacheSet("home_cache", { blocks = st.blocks, at = os.time() })
    return true
end
function Screens.home.more()
    local st = State.home
    if not st.next then return false end
    local ok, r = Api.get("/api/home?offset=" .. st.next .. (st.gen and ("&gen=" .. st.gen) or ""))
    if not ok then return false, r end
    for _, b in ipairs(r.blocks or {}) do table.insert(st.blocks, b) end
    st.next = r.next
    return true
end
function Screens.home.entries(view)
    local st = State.home
    local out = {}
    local dismissed = {}
    for _, id in ipairs(Store.get("dismissed", {})) do dismissed[id] = true end
    for n, b in ipairs(st.blocks or {}) do
        if b.type == "bundle" or b.type == "story" then
            -- a card of several parts: rows of one framed list, so it can go on over a page break
            local parts = b.type == "bundle" and Cards.bundleParts(b, view.ctx) or Cards.storyParts(b, view.ctx)
            local ids = blockIds(b)
            for k, build in ipairs(parts) do
                out[#out + 1] = { kind = "row", group = "block" .. n, build = build, keep_with_next = k == 1, ids = k == 1 and ids or nil }
            end
        elseif not (b.type == "reading" and b.article and dismissed[b.article.id]) then
            out[#out + 1] = { kind = "card", ids = blockIds(b), build = function(w) return Cards.block(b, w, view.ctx) end,
                compact = Cards.compactFor(b) and function(w) return Cards.compactFor(b)(b, w, view.ctx) end or nil }
        end
    end
    if #out == 0 then
        local feeds = State.server and State.server.counts and State.server.counts.feeds or 0
        out[1] = emptyNote(feeds > 0 and "Nothing new yet" or "No sources yet",
            feeds > 0 and "New pieces appear here as your sources publish them." or "Add feeds or import an OPML file in the web app.")
    end
    return out
end
Screens.home.hasMore = function() return State.home.next ~= nil end

-- Latest (with Edition and Local as modes, unless they are tabs of their own) ----------------------

local function ownTab(id)
    local ui = State.server and State.server.settings and State.server.settings.ui or {}
    if id == "edition" then return ui.tabEdition == true end
    if id == "local" then return ui.tabLocal == true end
    return true
end

local function latestModes(current, view)
    local modes = { { "latest", "Latest" } }
    if not ownTab("edition") then modes[#modes + 1] = { "edition", "Edition" } end
    if not ownTab("local") then modes[#modes + 1] = { "local", "Local" } end
    if #modes < 2 then return nil end
    local chips = {}
    for _, m in ipairs(modes) do
        chips[#chips + 1] = { label = m[2], on = m[1] == current, on_tap = function()
            if m[1] == current then return end
            State.latest.mode = m[1]
            view:reload()
        end }
    end
    return chipsEntry(chips)
end

Screens.latest = {
    title = function()
        local m = State.latest.mode
        if m == "edition" then return Screens.edition.title() end
        if m == "local" then return Screens.localv.title() end
        return "Latest"
    end,
    subtitle = function()
        local m = State.latest.mode
        if m == "edition" then return Screens.edition.subtitle() end
        if m == "local" then return Screens.localv.subtitle() end
        return State.latest.folder ~= "" and State.latest.folder or "Everything, newest first"
    end,
}
function Screens.latest.load(view, fresh)
    local st = State.latest
    if st.mode == "edition" then return Screens.edition.load(view, fresh) end
    if st.mode == "local" then return Screens.localv.load(view, fresh) end
    local q = st.folder ~= "" and ("?folder=" .. urlEncode(st.folder)) or ""
    local ok, r = Api.get("/api/latest" .. q)
    if not ok then return false, r end
    st.items = r.items or {}
    st.next = r.next
    st.page = 1
    local okf, rf = Api.get("/api/folders")
    st.folders = okf and rf.folders or st.folders or {}
    return true
end
function Screens.latest.more()
    local st = State.latest
    if st.mode ~= "latest" or not st.next then return false end
    local q = { "before=" .. string.format("%.0f", st.next) }
    if st.folder ~= "" then q[#q + 1] = "folder=" .. urlEncode(st.folder) end
    local ok, r = Api.get("/api/latest?" .. table.concat(q, "&"))
    if not ok then return false, r end
    for _, it in ipairs(r.items or {}) do table.insert(st.items, it) end
    st.next = r.next
    return true
end
Screens.latest.hasMore = function() return State.latest.mode == "latest" and State.latest.next ~= nil end
function Screens.latest.entries(view)
    local st = State.latest
    if st.mode == "edition" then return Screens.edition.entries(view, latestModes("edition", view)) end
    if st.mode == "local" then return Screens.localv.entries(view, latestModes("local", view)) end
    local out = {}
    local modes = latestModes("latest", view)
    if modes then out[#out + 1] = modes end
    local names = {}
    for _, f in ipairs(st.folders or {}) do if (f.feeds or 0) > 0 then names[#names + 1] = f.name end end
    if #names > 0 then
        local chips = { { label = "All", on = st.folder == "", on_tap = function() if st.folder ~= "" then st.folder = ""; view:reload() end end } }
        for _, n in ipairs(names) do
            chips[#chips + 1] = { label = n, on = st.folder == n, on_tap = function() if st.folder ~= n then st.folder = n; view:reload() end end }
        end
        out[#out + 1] = chipsEntry(chips)
    end
    for _, it in ipairs(st.items or {}) do
        out[#out + 1] = { kind = "row", group = "latest", build = function(w) return Cards.itemRow(it, w, view.ctx) end }
    end
    if #(st.items or {}) == 0 then out[#out + 1] = emptyNote("No items yet") end
    return out
end

-- Edition ------------------------------------------------------------------------------------------

Screens.edition = {
    title = function() return tonumber(os.date("%H")) < 14 and "Morning edition" or "Evening edition" end,
    subtitle = function() return U.todayLabel() end,
}
function Screens.edition.load()
    local ok, r = Api.get("/api/edition")
    if not ok then return false, r end
    State.edition.data = r
    State.edition.page = 1
    State.latest.page = 1
    return true
end
function Screens.edition.entries(view, modes)
    local r = State.edition.data or {}
    local out = {}
    if modes then out[#out + 1] = modes end
    local sections = r.sections or {}
    if #sections == 0 then
        out[#out + 1] = emptyNote("Nothing new since the last edition", "What you have opened is left out of it.")
        return out
    end
    for si, sct in ipairs(sections) do
        out[#out + 1] = headEntry(sct.title or "")
        for n, it in ipairs(sct.items or {}) do
            if sct.key == "top" then
                for k, build in ipairs(Cards.storyParts({ item = it, sources = it.sources }, view.ctx)) do
                    out[#out + 1] = { kind = "row", group = "top" .. n, build = build, keep_with_next = k == 1 }
                end
            else
                out[#out + 1] = { kind = "row", group = "ed" .. si, build = function(w) return Cards.itemRow(it, w, view.ctx, { summary = true }) end }
            end
        end
    end
    out[#out + 1] = emptyNote("That is the edition", string.format("%d more piece%s from the last 20 hours are in Latest.", r.unread or 0, (r.unread or 0) == 1 and "" or "s"))
    return out
end

-- Local --------------------------------------------------------------------------------------------

Screens.localv = {
    title = function() return State.localv.data and State.localv.data.name or "Local" end,
    subtitle = function() return "What your sources say about your city" end,
}
function Screens.localv.load(view, fresh, city)
    local ok, r = Api.get("/api/local" .. (type(city) == "string" and ("?city=" .. urlEncode(city)) or ""))
    if not ok then return false, r end
    State.localv.data = r
    State.localv.page = 1
    State.latest.page = 1
    return true
end
function Screens.localv.entries(view, modes)
    local r = State.localv.data or {}
    local out = {}
    if modes then out[#out + 1] = modes end
    if r.cities and #r.cities > 0 then
        local chips = {}
        for _, c in ipairs(r.cities) do
            chips[#chips + 1] = { label = c.name, on = c.key == r.city, on_tap = function()
                if c.key == r.city then return end
                view:busy(function()
                    local ok, err = Screens.localv.load(view, true, c.key)
                    if not ok then notify(err) end
                end)
            end }
        end
        out[#out + 1] = chipsEntry(chips)
    end
    for _, it in ipairs(r.items or {}) do
        out[#out + 1] = { kind = "row", group = "local", build = function(w) return Cards.itemRow(it, w, view.ctx, { summary = true }) end }
    end
    if #(r.items or {}) == 0 then
        out[#out + 1] = emptyNote(string.format("Nothing about %s in the last three days", r.name or "the city"),
            "Mark a source as local news for this city in its settings (in the web app), and all its pieces count.")
    end
    return out
end

-- Library ------------------------------------------------------------------------------------------

Screens.library = {
    title = function() return State.library.filter == "history" and "History" or "Library" end,
    subtitle = function()
        local st = State.library
        if st.filter == "history" then return "What you opened, newest first" end
        if st.query ~= "" then return "Search: " .. st.query end
        return nil
    end,
    back = function() return State.library.filter == "history" end,
    buttons = function(view)
        local b = { { "search", function() view:librarySearch() end } }
        if State.library.filter ~= "history" then
            b[#b + 1] = { "history", function()
                State.library.back_to = State.library.filter
                State.library.filter = "history"; State.library.tag = ""; State.library.query = ""
                view:reload()
            end }
            b[#b + 1] = { "plus", function() view:saveLinkDialog() end }
        end
        return b
    end,
}
function Screens.library.goBack(view)
    State.library.filter = State.library.back_to or "saved"
    State.library.tag = ""; State.library.query = ""
    view:reload()
end
function Screens.library.load()
    local st = State.library
    local q = { "filter=" .. st.filter }
    if st.tag ~= "" then q[#q + 1] = "tag=" .. urlEncode(st.tag) end
    if st.query ~= "" then q[#q + 1] = "q=" .. urlEncode(st.query) end
    local ok, r = Api.get("/api/library?" .. table.concat(q, "&"))
    if not ok then return false, r end
    st.articles = r.articles or {}
    st.tags = r.tags or {}
    st.page = 1
    return true
end
function Screens.library.entries(view)
    local st = State.library
    local out = {}
    if st.filter ~= "history" then
        out[#out + 1] = segEntry({ { "saved", "Saved" }, { "highlights", "Highlighted" }, { "archive", "Archive" } }, st.filter, function(f)
            if f == st.filter then return end
            st.filter = f; st.tag = ""
            view:reload()
        end)
    end
    if st.tags and #st.tags > 0 then
        local chips = { { label = "All", on = st.tag == "", on_tap = function() if st.tag ~= "" then st.tag = ""; view:reload() end end } }
        for _, t in ipairs(st.tags) do
            chips[#chips + 1] = { label = string.format("%s  %d", t.tag, t.count or 0), on = st.tag == t.tag, on_tap = function()
                st.tag = (st.tag == t.tag) and "" or t.tag
                view:reload()
            end }
        end
        out[#out + 1] = chipsEntry(chips)
    end
    for _, a in ipairs(st.articles or {}) do
        out[#out + 1] = { kind = "row", group = "lib", build = function(w) return Cards.libraryRow(a, w, view.ctx) end }
    end
    if #(st.articles or {}) == 0 then
        if st.query ~= "" then
            out[#out + 1] = emptyNote(string.format("Nothing found for “%s”", st.query), "The search looks at titles, tags and publications.")
        else
            local titles = { saved = "Nothing saved yet", highlights = "No highlights yet", archive = "The archive is empty", history = "Nothing opened yet" }
            out[#out + 1] = emptyNote(titles[st.filter] or "Nothing here", st.filter == "saved" and "Save a piece with a long press on its card, or highlight a passage while reading: both save the article." or nil)
        end
    end
    return out
end

-- Sources ------------------------------------------------------------------------------------------

Screens.sources = {
    title = function() return "Sources" end,
    subtitle = function()
        local n = State.sources.feeds and #State.sources.feeds or 0
        return U.plural(n, "feed", "feeds")
    end,
    buttons = function(view) return {
        { "plus", function() view:addSourceDialog() end },
        { "gear", function() view:settingsMenu() end },
    } end,
}
function Screens.sources.load()
    local ok, r = Api.get("/api/feeds")
    if not ok then return false, r end
    State.sources.feeds = r.feeds or {}
    State.sources.folders = r.folders or {}
    State.sources.page = 1
    return true
end
local function feedMeta(f)
    if f.error and f.error ~= "" then return "Not reachable: " .. f.error end
    local bits = { U.plural(f.items or 0, "item", "items") }
    if f.latest then bits[1] = bits[1] .. "  ·  latest " .. U.timeLabel(f.latest) end
    if f.weight == 0 then bits[#bits + 1] = "not in Home"
    elseif f.weight and f.weight ~= 1 then bits[#bits + 1] = f.weight > 1 and "more often" or "less often" end
    if f.free then bits[#bits + 1] = "no paywall" end
    if (f.hidden or 0) > 0 then bits[#bits + 1] = f.hidden .. " hidden" end
    return table.concat(bits, "  ·  ")
end
local function feedRowEntry(f, group, view)
    return { kind = "row", group = group, build = function(w)
        local inner = w - S(32)
        local chevron = W.icon("chevron", 20)
        local tw = inner - S(30) - S(13) - S(20) - S(12)
        local col = W.column({
            W.text(f.title or "", T.size.row_title, { bold = true, max_width = tw, color = f.muted and C.ink3 or C.ink }),
            W.vspace(S(3)),
            W.text(feedMeta(f), T.size.row_meta, { color = (f.error and f.error ~= "") and C.danger or C.ink2, max_width = tw }),
        })
        return W.Tappable:new{
            Cards.pad(W.row({ W.sourceIcon(f, 30), W.hspace(S(13)), col, W.hspace(S(12) + math.max(0, tw - col:getSize().w)), chevron }), 13, 16, 13, 16),
            on_tap = function() view:push({ kind = "feed", feed = f }) end,
            on_hold = function() view.ctx.feedMenu(f) end,
        }
    end }
end
function Screens.sources.entries(view)
    local st = State.sources
    local out = {}
    local feeds = st.feeds or {}
    if #feeds == 0 then
        out[1] = emptyNote("No sources yet", "Add a site with + above, or import an OPML file in the web app.")
        return out
    end
    local in_folder, loose = {}, {}
    for _, f in ipairs(feeds) do
        if f.folder and f.folder ~= "" then
            in_folder[f.folder] = in_folder[f.folder] or {}
            table.insert(in_folder[f.folder], f)
        else
            loose[#loose + 1] = f
        end
    end
    for i, fo in ipairs(st.folders or {}) do
        local list = in_folder[fo.name] or {}
        out[#out + 1] = { kind = "head", build = function(w)
            local read = chip("Read", false, function() view:push({ kind = "folder", name = fo.name }) end)
            local count = tostring(#list) .. ((fo.fresh or 0) > 0 and ("  ·  " .. fo.fresh .. " new") or "")
            local rw = read:getSize().w
            local name = W.text(fo.name, 17, { bold = true, max_width = w - rw - S(120) })
            local cnt = W.text(count, 13.5, { color = C.ink2 })
            local left = W.row({ W.icon("folder", 22), W.hspace(S(9)), name, W.hspace(S(9)), cnt })
            return Cards.pad(W.row({ left, W.hspace(math.max(0, w - S(8) - left:getSize().w - rw)), read }), 0, 4, 0, 4)
        end }
        for _, f in ipairs(list) do out[#out + 1] = feedRowEntry(f, "folder" .. i, view) end
        if #list == 0 then out[#out + 1] = emptyNote("No sources here yet") end
    end
    if #loose > 0 then
        out[#out + 1] = headEntry(#(st.folders or {}) > 0 and "Not in a folder" or "Your sources")
        for _, f in ipairs(loose) do out[#out + 1] = feedRowEntry(f, "loose", view) end
    end
    return out
end

-- One source, one folder (opened over a tab) ---------------------------------------------------------

Screens.feed = {
    title = function(sub) return sub.feed.title or "" end,
    subtitle = function(sub) return U.hostOf((sub.feed.site and sub.feed.site ~= "") and sub.feed.site or sub.feed.url) end,
    back = function() return true end,
    icon = function(sub) return W.sourceIcon(sub.feed, 30) end,
    buttons = function(view, sub) return { { "more", function() view.ctx.feedMenu(sub.feed, true) end } } end,
}
function Screens.feed.load(view, fresh, sub)
    local ok, r = Api.get("/api/latest?feed=" .. sub.feed.id)
    if not ok then return false, r end
    sub.items = r.items or {}
    sub.next = r.next
    sub.page = 1
    return true
end
function Screens.feed.more(sub)
    if not sub.next then return false end
    local ok, r = Api.get("/api/latest?feed=" .. sub.feed.id .. "&before=" .. string.format("%.0f", sub.next))
    if not ok then return false, r end
    for _, it in ipairs(r.items or {}) do table.insert(sub.items, it) end
    sub.next = r.next
    return true
end
Screens.feed.hasMore = function(sub) return sub.next ~= nil end
function Screens.feed.entries(view, sub)
    local out = {}
    for _, it in ipairs(sub.items or {}) do
        out[#out + 1] = { kind = "row", group = "feed", build = function(w) return Cards.itemRow(it, w, view.ctx, { feed = sub.feed, in_feed = true, summary = true }) end }
    end
    if #out == 0 then out[1] = emptyNote("No items yet") end
    return out
end

Screens.folder = {
    title = function(sub) return sub.name end,
    subtitle = function() return "Its sources, newest first" end,
    back = function() return true end,
    icon = function() return W.icon("folder", 28) end,
}
function Screens.folder.load(view, fresh, sub)
    local ok, r = Api.get("/api/latest?folder=" .. urlEncode(sub.name))
    if not ok then return false, r end
    sub.items = r.items or {}
    sub.next = r.next
    sub.page = 1
    return true
end
function Screens.folder.more(sub)
    if not sub.next then return false end
    local ok, r = Api.get("/api/latest?folder=" .. urlEncode(sub.name) .. "&before=" .. string.format("%.0f", sub.next))
    if not ok then return false, r end
    for _, it in ipairs(r.items or {}) do table.insert(sub.items, it) end
    sub.next = r.next
    return true
end
Screens.folder.hasMore = function(sub) return sub.next ~= nil end
function Screens.folder.entries(view, sub)
    local out = {}
    for _, it in ipairs(sub.items or {}) do
        out[#out + 1] = { kind = "row", group = "folder", build = function(w) return Cards.itemRow(it, w, view.ctx) end }
    end
    if #out == 0 then out[1] = emptyNote("Nothing here yet") end
    return out
end

-- ---- the view ----------------------------------------------------------------------------------------

local TABS = {
    { "home", "Home", "home" },
    { "edition", "Edition", "newspaper" },
    { "library", "Library", "library" },
    { "latest", "Latest", "latest" },
    { "localv", "Local", "pin" },
    { "sources", "Sources", "sources" },
}

function View:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    self.width, self.height = self.dimen.w, self.dimen.h
    self.gutter = S(T.size.gutter)
    self.content_w = math.min(self.width - 2 * self.gutter, S(720))
    self.ges_events = {
        NRSwipe = { GestureRange:new{ ges = "swipe", range = self.dimen } },
    }
    if Device:hasKeys() then
        self.key_events = {
            NRNextPage = { { Device.input.group.PgFwd } },
            NRPrevPage = { { Device.input.group.PgBack } },
            NRBack = { { Device.input.group.Back } },
        }
    end
    self.ctx = self:makeContext()
    View.instance = self
    self:render()
end

--- What the cards' taps and long presses do.
function View:makeContext()
    local view = self
    return {
        openItem = function(it) view:openItem(it) end,
        openArticle = function(a) view:openLibraryArticle(a) end,
        itemMenu = function(it, feed, in_feed) view:itemMenu(it, feed, in_feed) end,
        libraryMenu = function(a) view:libraryMenu(a) end,
        feedMenu = function(f, in_feed) view:itemMenu(nil, f, in_feed) end,
        dismissReading = function(a) view:dismissReading(a) end,
        showVersions = function(it) view:versionsMenu(it) end,
    }
end

--- The view in front: a page opened over a tab, or the tab itself.
function View:current()
    local sub = State.stack[#State.stack]
    if sub then return Screens[sub.kind], sub end
    return Screens[State.tab], State[State.tab]
end

-- ---- pagination ----------------------------------------------------------------------------------------

--- In place of a card that could not be drawn (the error is in the log): the rest of the page stays.
local function brokenWidget(e, w)
    local text = W.para("This piece could not be shown here. (News Reader → Show the last error)", 14,
        math.max(S(60), w - S(36) - 2 * S(T.size.border)), { color = C.ink2 })
    local inner = Cards.pad(text, 14, 18, 14, 18)
    if e.kind == "card" then return Cards.frame(inner) end
    return inner
end

--- Each entry's builders guarded: an item the plugin cannot draw becomes a short note, not an error.
local function protect(list, from)
    for i = from or 1, #list do
        local e = list[i]
        if not e.protected then
            e.protected = true
            for _, key in ipairs({ "build", "compact" }) do
                local f = e[key]
                if f then
                    e[key] = function(w)
                        local ok, widget = Guard.quiet("drawing a card", f, w)
                        if ok and type(widget) == "table" then return widget end
                        return brokenWidget(e, w)
                    end
                end
            end
        end
    end
    return list
end

local function errorEntries(what)
    return { emptyNote("This could not be shown", what .. " ran into an error. The other tabs still work. (News Reader → Show the last error)") }
end

--- The entries of the view in front (guarded: a failure becomes a note in place of the list).
function View:listEntries()
    local scr, st = self:current()
    local ok, list = Guard.call("listing what to show", scr.entries, self, st)
    if not ok or type(list) ~= "table" then list = errorEntries("This list") end
    return protect(list)
end

function View:buildEntries()
    local _, st = self:current()
    if not st.loaded then
        self.entries = { { kind = "note", build = function(w)
            return Cards.pad(W.para(st.error or "Loading…", 15.5, w - S(48), { color = C.ink2, alignment = "center" }), 56, 24, 56, 24)
        end } }
    else
        self.entries = self:listEntries()
    end
    self.pages = {}
end

--- An entry's height (measured once), in its full or its compact form.
local function entryHeight(e, width, compact)
    local key = compact and "hc" or "h"
    if not e[key] then
        local build = compact and e.compact or e.build
        local w = build(e.kind == "row" and (width - 2 * S(T.size.border)) or width)
        e[key] = w:getSize().h
        w:free()
    end
    return e[key]
end

--- Work out where pages begin and end, up to page n (asking the server for more when the list runs out).
function View:paginate(n)
    local scr, st = self:current()
    local width = self.content_w
    local border = S(T.size.border)
    local gap = S(T.size.gap)
    while #self.pages < n do
        local start = (#self.pages == 0) and 1 or (self.pages[#self.pages].last + 1)
        if start > #self.entries then
            if st.loaded and scr.more and scr.hasMore and scr.hasMore(st) then
                local ok, err = scr.more(st)
                if not ok then
                    if err then notify(err) end
                    break
                end
                -- the new entries go after the ones there are (their measured heights are kept)
                local fresh = self:listEntries()
                for i = #self.entries + 1, #fresh do self.entries[i] = fresh[i] end
                if start > #self.entries then break end
            else
                break
            end
        end
        local avail = (#self.pages == 0) and self.avail_first or self.avail_rest
        local y = 0
        local last = start - 1
        local prev
        local compact = {}
        local function addFor(e, h)
            if e.kind == "row" and prev and prev.kind == "row" and prev.group == e.group then
                return S(1) + h                               -- a hairline inside the list
            elseif e.kind == "row" then
                return (prev and gap or 0) + 2 * border + h   -- a new framed list
            elseif e.kind == "head" then
                return (prev and gap + S(8) or 0) + h
            end
            return (prev and gap or 0) + h
        end
        for i = start, #self.entries do
            local e = self.entries[i]
            local add = addFor(e, entryHeight(e, width))
            -- a card that does not fit in what is left of the page: its compact form, when that fits
            if y + add > avail and i > start and e.compact then
                local add2 = addFor(e, entryHeight(e, width, true))
                if y + add2 <= avail then
                    add = add2
                    compact[i] = true
                end
            end
            if y + add > avail and i > start then break end
            y = y + add
            last = i
            prev = e
        end
        -- a heading (or the head of a card continued in rows) never ends a page
        while last > start and (self.entries[last].kind == "head" or self.entries[last].keep_with_next) do
            compact[last] = nil
            last = last - 1
        end
        if last < start then break end
        table.insert(self.pages, { first = start, last = last, compact = compact })
    end
end

--- The widgets of one page: cards with gaps, rows of a group in one framed list.
function View:pageWidget(p)
    local page = self.pages[p]
    local width = self.content_w
    local border = S(T.size.border)
    local gap = S(T.size.gap)
    local col = VerticalGroup:new{ align = "left" }
    if not page then return col end
    local list, list_group
    local function closeList()
        if list then
            table.insert(col, Cards.frame(list))
            list, list_group = nil, nil
        end
    end
    local first = true
    for i = page.first, page.last do
        local e = self.entries[i]
        if e.kind == "row" then
            local w = e.build(width - 2 * border)
            if list and list_group == e.group then
                table.insert(list, W.hline(width - 2 * border, C.rule))
                table.insert(list, w)
            else
                closeList()
                if not first then table.insert(col, W.vspace(gap)) end
                list = VerticalGroup:new{ align = "left" }
                list_group = e.group
                table.insert(list, w)
            end
        else
            closeList()
            if not first then table.insert(col, W.vspace(e.kind == "head" and (gap + S(8)) or gap)) end
            local build = (page.compact and page.compact[i] and e.compact) or e.build
            table.insert(col, build(width))
        end
        first = false
    end
    closeList()
    return col
end

-- ---- chrome: head, page line, tab bar ------------------------------------------------------------------

function View:headWidget(page)
    local scr, st = self:current()
    local w = self.content_w
    local buttons = {}
    for _, b in ipairs(scr.buttons and scr.buttons(self, st) or {}) do
        buttons[#buttons + 1] = W.iconButton(b[1], b[2])
    end
    local right = W.row(buttons)
    local rw = right:getSize().w
    local left = {}
    local lw = 0
    if scr.back and scr.back(st) then
        local back = W.iconButton("back", function() self:goBack() end)
        left[#left + 1] = back
        left[#left + 1] = W.hspace(S(4))
        lw = lw + back:getSize().w + S(4)
    end
    if page == 1 and scr.icon then
        local ic = scr.icon(st)
        left[#left + 1] = ic
        left[#left + 1] = W.hspace(S(11))
        lw = lw + ic:getSize().w + S(11)
    end
    local max_t = w - rw - lw - S(16)
    local title, sub = scr.title(st), scr.subtitle and scr.subtitle(st)
    local size = page > 1 and 18 or ((scr.back and scr.back(st)) and 22 or T.size.h1)
    left[#left + 1] = W.text(title, size, { bold = true, max_width = max_t })
    -- the buttons are centred on the title's line; the subtitle goes under the title
    local lrow = W.row(left, "center")
    local fill = w - lrow:getSize().w - rw
    local top = W.row({ lrow, W.hspace(math.max(0, fill)), right }, "center")
    local block = top
    if page == 1 and sub and sub ~= "" then
        block = W.column({
            top,
            W.vspace(S(2)),
            W.row({ W.hspace(lw), W.text(sub, T.size.sub, { color = C.ink2, max_width = w - lw }) }),
        })
    end
    return Cards.pad(block, page == 1 and 14 or 6, 0, page == 1 and 14 or 8, 0)
end

function View:pageLine(p)
    local scr, st = self:current()
    local known = #self.pages
    local more = (self.pages[known] and self.pages[known].last < #self.entries) or (scr.hasMore and scr.hasMore(st))
    if known <= 1 and not more then
        return W.Box:new{ width = self.content_w, height = S(30) }
    end
    local label = string.format("%d / %d%s", p, known, more and "+" or "")
    local prev = W.iconButton("back", function() self:prevPage() end, { box = 34, size = 18, dim = p <= 1 })
    local nxt = W.iconButton("chevron", function() self:nextPage() end, { box = 34, size = 18, dim = (p >= known and not more) })
    local text = W.text(label, 13, { bold = true, color = C.ink3 })
    local row = W.row({ prev, W.hspace(S(14)), text, W.hspace(S(14)), nxt })
    return CenterContainer:new{ dimen = Geom:new{ w = self.content_w, h = S(30) }, row }
end

function View:tabBar()
    local tabs = {}
    for _, t in ipairs(TABS) do
        if (t[1] ~= "edition" and t[1] ~= "localv") or ownTab(t[1] == "localv" and "local" or "edition") then tabs[#tabs + 1] = t end
    end
    local bar_w = math.min(self.width - S(28), S(430))
    local pad = S(6)
    local each = math.floor((bar_w - 2 * pad - 2 * S(T.size.border)) / #tabs)
    local h = S(54)
    local active = #State.stack == 0 and State.tab or nil
    local buttons = {}
    for _, t in ipairs(tabs) do
        local on = t[1] == active
        local inner = W.column({
            W.icon(t[3], T.size.tab_icon),
            W.vspace(S(3)),
            W.text(t[2], T.size.tab_label, { bold = true }),
        }, "center")
        local cell = CenterContainer:new{ dimen = Geom:new{ w = each - S(2), h = h }, inner }
        local box = FrameContainer:new{
            bordersize = 0, radius = S(30), padding = 0, margin = 0,
            background = on and C.placeholder or nil,
            cell,
        }
        buttons[#buttons + 1] = W.Tappable:new{ box, on_tap = function() self:switchTab(t[1]) end }
        buttons[#buttons + 1] = W.hspace(S(2))
    end
    local bar = FrameContainer:new{
        bordersize = S(T.size.border), color = C.ink3, radius = S(36), background = C.card,
        padding = pad,
        W.row(buttons),
    }
    return CenterContainer:new{ dimen = Geom:new{ w = self.width, h = bar:getSize().h }, bar }
end

-- ---- drawing ---------------------------------------------------------------------------------------------

local function eventWhere(event)
    local h = tostring(event and event.handler or "")
    if h:find("^onNRTap") then return "a tap" end
    if h:find("^onNRHold") then return "a long press" end
    if h == "onNRSwipe" or h == "onNRNextPage" or h == "onNRPrevPage" then return "turning the page" end
    if h == "onNRBack" then return "going back" end
    return nil
end

--- Everything KOReader sends the view (taps, keys, its own events) is guarded: an error is shown and logged,
--- the view stays usable, KOReader keeps running.
function View:handleEvent(event)
    local res = { Guard.call(eventWhere(event), InputContainer.handleEvent, self, event) }
    if res[1] then return res[2] end
    return true
end

function View:paintTo(bb, x, y)
    if Guard.call("drawing the page", InputContainer.paintTo, self, bb, x, y) then return end
    -- the page could not be drawn: a blank screen, and the view closes (the error has been shown)
    bb:paintRect(x, y, self.dimen.w, self.dimen.h, Blitbuffer.COLOR_WHITE)
    if not self.giving_up then
        self.giving_up = true
        UIManager:nextTick(function() UIManager:close(self, "full") end)
    end
end

--- Lay out the page in front. Should that fail, the page says so instead (and the tab bar still works).
function View:render()
    if Guard.call("laying out the page", self.layout, self) then return end
    local _, st = self:current()
    self.entries = errorEntries("This page")
    self.pages = {}
    st.page = 1
    if not Guard.quiet("laying out the page", self.layout, self) then
        self.entries = nil
        UIManager:nextTick(function() UIManager:close(self, "full") end)
    end
end

function View:layout()
    local _, st = self:current()
    if self[1] then self[1]:free() end
    -- the space each page has for its entries
    local tabbar = self:tabBar()
    local head1 = self:headWidget(1)
    local head2 = self:headWidget(2)
    local fixed = S(10) + S(30) + tabbar:getSize().h + S(12)
    self.avail_first = self.height - fixed - head1:getSize().h
    self.avail_rest = self.height - fixed - head2:getSize().h
    if not self.entries then self:buildEntries() end
    local p = math.max(1, st.page or 1)
    self:paginate(p)
    if p > #self.pages then p = math.max(1, #self.pages) end
    st.page = p
    local head = p == 1 and head1 or head2
    if p == 1 then head2:free() else head1:free() end
    local body = self:pageWidget(p)
    local body_h = body:getSize().h
    local avail = p == 1 and self.avail_first or self.avail_rest
    local column = VerticalGroup:new{
        align = "center",
        W.vspace(S(10)),
        CenterContainer:new{ dimen = Geom:new{ w = self.width, h = head:getSize().h }, head },
        CenterContainer:new{ dimen = Geom:new{ w = self.width, h = math.max(body_h, avail) }, W.column({ body, W.Box:new{ width = self.content_w, height = math.max(0, avail - body_h) } }) },
        CenterContainer:new{ dimen = Geom:new{ w = self.width, h = S(30) }, self:pageLine(p) },
        tabbar,
    }
    self[1] = FrameContainer:new{
        bordersize = 0, padding = 0, margin = 0, background = C.bg,
        width = self.width, height = self.height,
        column,
    }
    self.page_pictures = W.collectPictures(body)
    self:fetchPictures()
end

--- The pictures of the page in front that are not here yet: fetched together, then one refresh.
function View:fetchPictures()
    local missing = {}
    for _, pic in ipairs(self.page_pictures or {}) do
        local m = pic:missing()
        if m then missing[#missing + 1] = m end
    end
    if #missing == 0 then return end
    local token = {}
    self.picture_token = token
    Images.fetch(missing, function(n)
        if n > 0 and View.instance == self and self.picture_token == token then
            UIManager:setDirty(self, "ui", nil, true)
        end
    end)
end

--- Draw again; e-ink: a partial refresh, and every few page turns a full one to clear the ghosting.
function View:refresh(mode)
    State.turns = State.turns + 1
    local every = Store.get("full_refresh_every", 6)
    if not mode then
        mode = (every > 0 and State.turns % every == 0) and "full" or "partial"
    end
    UIManager:setDirty(self, mode, nil, true)
end

function View:rebuild(mode)
    self.entries = nil
    self:render()
    self:refresh(mode)
end

-- ---- loading -----------------------------------------------------------------------------------------------

--- Run fn with "Loading…" on the screen while it blocks.
function View:busy(fn)
    local msg = InfoMessage:new{ text = "Loading…" }
    UIManager:show(msg)
    UIManager:forceRePaint()
    local ok, err = pcall(fn)
    UIManager:close(msg)
    if not ok then logger.err("NewsReader:", err) end
    self:rebuild()
end

--- Load the view in front (unless it is loaded), then draw it.
function View:ensureLoaded(fresh)
    local scr, st = self:current()
    if st.loaded and not fresh then return end
    if not Api.signedIn() then
        st.error = "Sign in to your News Reader: the gear on Sources, or News Reader in KOReader's menu."
        return
    end
    online(function()
        local ok, err = scr.load(self, fresh, st)
        if ok then
            st.loaded = true
            st.error = nil
            st.loaded_at = os.time()
        else
            if err and tostring(err):find("Sign in") then Store.set("session", nil) end
            -- Home without a connection: the feed as it was last fetched
            if State.tab == "home" and #State.stack == 0 and not st.blocks then
                local cache = Store.cacheGet("home_cache")
                if cache and cache.blocks then
                    st.blocks = cache.blocks
                    st.loaded = true
                    notify("Offline: Home as it was " .. U.timeLabel((cache.at or 0) * 1000))
                    return
                end
            end
            st.error = tostring(err or "Could not load")
            if st.loaded then notify(st.error) end
        end
    end)
end

function View:reload()
    local _, st = self:current()
    st.loaded = false
    st.page = 1
    self.entries = { { kind = "note", build = function(w) return Cards.pad(W.para("Loading…", 15.5, w - S(48), { color = C.ink2, alignment = "center" }), 56, 24, 56, 24) end } }
    self.pages = {}
    self:render()
    self:refresh("partial")
    UIManager:nextTick(Guard.wrap("loading", function()
        if View.instance ~= self then return end
        self:ensureLoaded(true)
        self:rebuild("partial")
    end))
end

function View:refreshHome()
    local msg = InfoMessage:new{ text = "Refreshing your sources…" }
    UIManager:show(msg)
    UIManager:forceRePaint()
    online(function()
        Sync.flush()
        local ok, err = Api.post("/api/refresh", {}, { timeout = { 60, 120 } })
        if not ok then notify(err) end
        State.home.loaded = false
        State.home.gen = nil
        self:ensureLoaded(true)
        self:loadServerState()
    end)
    UIManager:close(msg)
    self:rebuild("full")
end

function View:loadServerState()
    local ok, r = Api.get("/api/state")
    if ok then State.server = r end
end

-- ---- moving around ----------------------------------------------------------------------------------------

function View:switchTab(tab)
    if #State.stack == 0 and State.tab == tab then
        -- the tab in front: back to its first page (and the feed anew when it is old)
        local st = State[tab]
        if (st.page or 1) == 1 then
            if tab == "home" and st.loaded_at and os.time() - st.loaded_at > 20 * 60 then self:reload() end
            return
        end
        st.page = 1
        self:render()
        self:refresh()
        return
    end
    State.stack = {}
    State.tab = tab
    self.entries = nil
    local st = State[tab]
    if not st.loaded then
        self:reload()
        return
    end
    self:render()
    self:refresh()
end

function View:push(sub)
    sub.page = 1
    table.insert(State.stack, sub)
    self:reload()
end

function View:goBack()
    local scr = self:current()
    if #State.stack > 0 then
        table.remove(State.stack)
        self.entries = nil
        self:render()
        self:refresh()
        return true
    end
    if scr.back and scr.back() and scr.goBack then scr.goBack(self) return true end
    return false
end

function View:turn(delta)
    local _, st = self:current()
    local p = (st.page or 1) + delta
    if p < 1 then return end
    self:paginate(p)
    if p > #self.pages then
        notify(State.tab == "home" and #State.stack == 0 and "You are up to date" or "That is everything")
        return
    end
    if delta > 0 and State.tab == "home" and #State.stack == 0 then self:markSeen(st.page or 1) end
    st.page = p
    self:render()
    self:refresh()
end
function View:nextPage() self:turn(1) end
function View:prevPage() self:turn(-1) end

function View:onNRSwipe(_, ges)
    local d = ges.direction
    if d == "west" or d == "north" then self:nextPage()
    elseif d == "east" or d == "south" then self:prevPage() end
    return true
end
function View:onNRNextPage() self:nextPage() return true end
function View:onNRPrevPage() self:prevPage() return true end
function View:onNRBack()
    if not self:goBack() then self:close() end
    return true
end

--- "Mark cards scrolled past as seen" (a setting of the web app): a page turned past is a page seen.
function View:markSeen(p)
    local feed = State.server and State.server.settings and State.server.settings.feed or {}
    if not feed.markSeen or not self.pages[p] then return end
    local ids = {}
    for i = self.pages[p].first, self.pages[p].last do
        for _, id in ipairs(self.entries[i].ids or {}) do ids[#ids + 1] = id end
    end
    if #ids > 0 then Store.enqueue({ kind = "seen", ids = ids }) end
end

function View:close()
    UIManager:close(self, "flashui")
end

function View:onCloseWidget()
    if View.instance == self then View.instance = nil end
    if self[1] then self[1]:free() end
    Images.clearCache()
end

function View:onSetRotationMode()
    -- the screen changed shape: lay out anew
    UIManager:nextTick(Guard.wrap("turning the screen", function()
        if View.instance ~= self then return end
        UIManager:close(self)
        View.show()
    end))
end
View.onScreenResize = View.onSetRotationMode

-- ---- opening pieces -------------------------------------------------------------------------------------

function View:openItem(it)
    it.opened = true
    self:openArticle({ item = it.id }, it.title)
end

function View:openLibraryArticle(a)
    self:openArticle({ article = a.id }, a.title)
end

--[[--
Fetch the article (the server gets the full text; this may take a while for a page that holds it back),
write it with its pictures, and open it in KOReader's reader. The wait can be cancelled with a tap.
]]
function View:openArticle(how, title)
    local function openLocal(id)
        local file = id and Article.localFile(id)
        if not file then return false end
        self:openFile(file)
        return true
    end
    Trapper:wrap(Guard.wrap("opening the article", function()
        local info = InfoMessage:new{ text = "Opening\n" .. U.oneLine(title or ""):sub(1, 140) .. "\n\n(tap to cancel)" }
        UIManager:show(info)
        UIManager:forceRePaint()
        local completed, ret = Trapper:dismissableRunInSubprocess(function()
            return Article.fetch(how)
        end, info, true)
        UIManager:close(info)
        if not completed then return end
        ret = ret or "error:No answer"
        local id = tonumber(ret:match("^ok:(%d+)"))
        if id then
            Article.opened(how, id)
            if not openLocal(id) then notify("The article could not be opened") end
            return
        end
        local err = ret:gsub("^error:", "")
        -- no connection: the copy on the device, when there is one
        local local_id = how.article or (how.item and Article.forItem(how.item))
        if local_id and openLocal(local_id) then
            notify("Offline: the copy on this device")
            return
        end
        UIManager:show(InfoMessage:new{ text = err })
    end))
end

function View:openFile(file)
    local FileManager = require("apps/filemanager/filemanager")
    if FileManager.instance and FileManager.instance.file_chooser then
        State.fm_dir = FileManager.instance.file_chooser.path
    end
    UIManager:close(self)
    local ReaderUI = require("apps/reader/readerui")
    ReaderUI:showReader(file)
end

-- ---- menus (the web app's long-press menus) -----------------------------------------------------------

local WEIGHTS = { { 0, "Off", "not shown" }, { 0.5, "Less", "less often" }, { 1, "Normal", "as often as the others" }, { 1.6, "More", "more often" }, { 2.5, "Most", "much more often" } }
local function nearestWeight(w)
    w = tonumber(w) or 1
    local best = WEIGHTS[3]
    for _, x in ipairs(WEIGHTS) do if math.abs(x[1] - w) < math.abs(best[1] - w) then best = x end end
    return best[1]
end

function View:setFeed(feed, patch, say)
    online(function()
        local ok, err = Api.patch("/api/feeds/" .. feed.id, patch)
        if not ok then notify(err) return end
        for k, v in pairs(patch) do feed[k] = v end
        notify(say)
    end)
end

function View:itemMenu(it, feed, in_feed)
    if not feed then return end
    local dialog
    local function close() UIManager:close(dialog) end
    local buttons = {}
    if it then
        buttons[#buttons + 1] = { { text = "Save to the Library", callback = function()
            close()
            online(function()
                local ok, r = Api.post("/api/items/" .. it.id .. "/save", {}, { timeout = { 30, 40 } })
                if not ok then notify(r) return end
                notify(r.pending and "Saving in the background. It will be in the Library in a moment." or (r.ok and ("Saved: " .. (r.title or "")) or ("Kept the link in the Library, but " .. (r.error or "the page could not be fetched"))))
                State.library.loaded = false
            end)
        end } }
    end
    if not in_feed then
        buttons[#buttons + 1] = { { text = "Show " .. (feed.title or "this source") .. " alone", callback = function()
            close()
            self:push({ kind = "feed", feed = feed })
        end } }
    end
    local current = nearestWeight(feed.weight)
    local row = {}
    for _, x in ipairs(WEIGHTS) do
        row[#row + 1] = { text = (x[1] == current and "● " or "") .. x[2], callback = function()
            close()
            self:setFeed(feed, { weight = x[1] }, string.format("%s: %s in the home feed", feed.title or "", x[3]))
        end }
    end
    buttons[#buttons + 1] = row
    buttons[#buttons + 1] = {
        { text = (feed.free and "✓ " or "") .. "No paywall", callback = function()
            close()
            self:setFeed(feed, { free = not feed.free }, not feed.free and ((feed.title or "") .. ": pages are taken as they come") or ((feed.title or "") .. ": checked for a paywall again"))
        end },
        { text = (feed.feedText and "✓ " or "") .. "Show the feed's text", callback = function()
            close()
            self:setFeed(feed, { feedText = not feed.feedText }, not feed.feedText and ((feed.title or "") .. ": its pieces open with the feed's own text") or ((feed.title or "") .. ": the whole page is fetched again"))
        end },
    }
    dialog = ButtonDialog:new{
        title = it and it.title or ((feed.title or "") .. "\nin the home feed:"),
        title_align = "left",
        buttons = Guard.buttons(buttons),
    }
    UIManager:show(dialog)
end

function View:libraryMenu(a)
    local dialog
    local function close() UIManager:close(dialog) end
    local function after() State.library.loaded = false; if State.tab == "library" then self:reload() end end
    local buttons = {}
    buttons[#buttons + 1] = { { text = "Tags…", callback = function() close(); self:tagsDialog(a, after) end } }
    if a.saved ~= false then
        buttons[#buttons + 1] = { { text = a.archived and "Move back to Saved" or "Archive", callback = function()
            close()
            online(function()
                local ok, err = Api.post("/api/articles/" .. a.id .. "/archive", { archived = not a.archived })
                if not ok then notify(err) return end
                notify(a.archived and "Moved back to Saved" or "Archived")
                a.archived = not a.archived
                after()
            end)
        end } }
    else
        buttons[#buttons + 1] = { { text = "Save to the Library", callback = function()
            close()
            online(function()
                local ok, err = Api.post("/api/articles/" .. a.id .. "/save")
                if not ok then notify(err) return end
                notify("Saved. The snapshot goes to Zotero in the background.")
                after()
            end)
        end } }
    end
    buttons[#buttons + 1] = { { text = "Open the original page", callback = function() close(); self:showLink(a.url) end } }
    if a.saved ~= false then
        buttons[#buttons + 1] = { { text = "Remove from the Library", callback = function()
            close()
            UIManager:show(ConfirmBox:new{
                text = "Remove from the Library here? The Zotero item stays.",
                ok_text = "Remove",
                ok_callback = Guard.wrap("removing from the Library", function()
                    online(function()
                        local ok, err = Api.post("/api/articles/" .. a.id .. "/unsave")
                        if not ok then notify(err) return end
                        notify("Removed from the Library here. The Zotero item stays.")
                        after()
                    end)
                end),
            })
        end } }
    end
    dialog = ButtonDialog:new{ title = a.title or a.url, title_align = "left", buttons = Guard.buttons(buttons) }
    UIManager:show(dialog)
end

function View:tagsDialog(a, after)
    local dialog
    dialog = InputDialog:new{
        title = "Tags",
        description = (a.title or "") .. "\n\nSeparate tags with commas. They go onto the article's item in Zotero.",
        input = table.concat(a.tags or {}, ", "),
        buttons = Guard.buttons({ {
            { text = "Cancel", id = "close", callback = function() UIManager:close(dialog) end },
            { text = "Save", is_enter_default = true, callback = function()
                local tags = {}
                for t in (dialog:getInputText() .. ","):gmatch("([^,]*),") do
                    t = U.oneLine(t)
                    if t ~= "" then tags[#tags + 1] = t end
                end
                UIManager:close(dialog)
                online(function()
                    local ok, r = Api.put("/api/articles/" .. a.id .. "/tags", { tags = #tags > 0 and tags or require("rapidjson").array({}) })
                    if not ok then notify(r) return end
                    a.tags = r.tags
                    notify("Tags saved")
                    if after then after() end
                end)
            end },
        } }),
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

--- The other versions of a story, one per source.
function View:versionsMenu(it)
    local dialog
    local buttons = {}
    for _, v in ipairs({ it, unpack(it.also or {}) }) do
        buttons[#buttons + 1] = { { text = (v.feed and v.feed.title or "") .. ":  " .. (v.title or ""), align = "left", callback = function()
            UIManager:close(dialog)
            self:openItem(v)
        end } }
    end
    dialog = ButtonDialog:new{ title = "The same story", title_align = "left", buttons = Guard.buttons(buttons) }
    UIManager:show(dialog)
end

function View:dismissReading(a)
    local d = Store.get("dismissed", {})
    table.insert(d, a.id)
    while #d > 200 do table.remove(d, 1) end
    Store.set("dismissed", d)
    -- the rest of Home stays where it is
    local st = State.home
    for i = #(st.blocks or {}), 1, -1 do
        local b = st.blocks[i]
        if b.type == "reading" and b.article and b.article.id == a.id then table.remove(st.blocks, i) end
    end
    self:rebuild("ui")
end

--- A web address: opened in the device's browser where there is one, else shown as a QR code.
function View:showLink(url)
    if not url then return end
    if Device:canOpenLink() then
        Device:openLink(url)
    else
        local QRMessage = require("ui/widget/qrmessage")
        local side = math.floor(Screen:getWidth() * 0.8)
        UIManager:show(QRMessage:new{ text = url, width = side, height = side })
    end
end

function View:librarySearch()
    local dialog
    dialog = InputDialog:new{
        title = State.library.filter == "history" and "Search what you opened" or "Search titles, tags, publications",
        input = State.library.query or "",
        buttons = Guard.buttons({ {
            { text = "Clear", callback = function()
                UIManager:close(dialog)
                State.library.query = ""
                self:reload()
            end },
            { text = "Search", is_enter_default = true, callback = function()
                State.library.query = U.oneLine(dialog:getInputText())
                UIManager:close(dialog)
                self:reload()
            end },
        } }),
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function View:saveLinkDialog()
    local dialog
    dialog = InputDialog:new{
        title = "Save a link",
        input_hint = "https://…",
        description = "The page opens in the reader and is saved to your Library.",
        buttons = Guard.buttons({ {
            { text = "Cancel", id = "close", callback = function() UIManager:close(dialog) end },
            { text = "Open", is_enter_default = true, callback = function()
                local url = U.trim(dialog:getInputText())
                UIManager:close(dialog)
                if not url:match("^https?://") then notify("Enter a full web address") return end
                self:openArticle({ url = url, save = true }, url)
            end },
        } }),
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function View:addSourceDialog()
    local dialog
    dialog = InputDialog:new{
        title = "Add a source",
        input_hint = "Site or feed address",
        buttons = Guard.buttons({ {
            { text = "Cancel", id = "close", callback = function() UIManager:close(dialog) end },
            { text = "Add", is_enter_default = true, callback = function()
                local url = U.trim(dialog:getInputText())
                UIManager:close(dialog)
                if url == "" then return end
                if not url:match("^https?://") then url = "https://" .. url end
                online(function()
                    local msg = InfoMessage:new{ text = "Adding " .. url .. "…" }
                    UIManager:show(msg)
                    UIManager:forceRePaint()
                    local ok, r = Api.post("/api/feeds", { url = url }, { timeout = { 60, 90 } })
                    UIManager:close(msg)
                    if not ok then notify(r) return end
                    notify((r.error and r.error ~= "") and ("Added, but: " .. r.error) or ("Added · " .. (r.added or 0) .. " items"))
                    State.sources.loaded = false
                    if State.tab == "sources" then self:reload() end
                end)
            end },
        } }),
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function View:settingsMenu()
    if View.openSettings then View.openSettings(self) end
end

-- ---- showing it ----------------------------------------------------------------------------------------------

--- Show the News Reader (over the file browser).
function View.show()
    if View.instance then return View.instance end
    Store.ensureDirs()
    local v = View:new{}
    UIManager:show(v, "flashui")
    -- what is still to load and to send, once the view is on the screen
    UIManager:nextTick(Guard.wrap("opening the News Reader", function()
        if View.instance ~= v then return end
        if not Api.signedIn() then
            v:ensureLoaded(false)   -- (says what is missing)
            v:rebuild("ui")
            if View.openSignIn then View.openSignIn() end
            return
        end
        online(function()
            Sync.flush()
            if not State.server then v:loadServerState() end
        end)
        local _, st = v:current()
        if not st.loaded then
            v:ensureLoaded(false)
            v:rebuild("ui")
        end
    end))
    return v
end

--- After an article: the file browser where it was, and the News Reader over it.
function View.showAfterReader()
    local FileManager = require("apps/filemanager/filemanager")
    local dir = State.fm_dir or G_reader_settings:readSetting("home_dir") or Device.home_dir or "/"
    if not FileManager.instance then
        FileManager:showFiles(dir)
    end
    local v = View.show()
    -- the piece just read shows as opened; the list stays where it was
    if v then v:rebuild("full") end
end

--- Forget everything loaded (sign-out, another server).
function View.resetState()
    for _, k in ipairs({ "home", "latest", "library", "sources", "edition", "localv" }) do
        local keep = { page = 1 }
        if k == "latest" then keep.mode, keep.folder = "latest", "" end
        if k == "library" then keep.filter, keep.tag, keep.query = "saved", "", "" end
        for key in pairs(State[k]) do State[k][key] = nil end
        for key, val in pairs(keep) do State[k][key] = val end
    end
    State.stack = {}
    State.server = nil
end

return View
