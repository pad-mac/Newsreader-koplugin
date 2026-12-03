-- Building blocks of the views: text that keeps to its lines, pictures that arrive later, the sources'
-- icons, and things that answer a tap (with e-ink's own feedback: a short inversion, no animation).
local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local Guard = require("newsreader/guard")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local IconWidget = require("ui/widget/iconwidget")
local Images = require("newsreader/images")
local InputContainer = require("ui/widget/container/inputcontainer")
local LineWidget = require("ui/widget/linewidget")
local T = require("newsreader/ui/theme")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local Widget = require("ui/widget/widget")
local Screen = Device.screen
local S = T.S

local W = {}

W.plugin_path = nil   -- set by main.lua: where the icons are

function W.icon_file(name)
    return W.plugin_path .. "/icons/nr." .. name .. ".svg"
end

--- One line of text, cut with an ellipsis at max_width.
function W.text(text, size, opts)
    opts = opts or {}
    return TextWidget:new{
        text = text or "",
        face = T.face(size, opts.bold),
        bold = opts.bold,
        fgcolor = opts.color or T.color.ink,
        max_width = opts.max_width,
        padding = 0,
        forced_height = opts.forced_height,
        forced_baseline = opts.forced_baseline,
    }
end

--- A paragraph of at most max_lines lines (the last one ends in an ellipsis when the text is longer).
--- line_height is CSS line-height (1.25 = a quarter em between lines).
function W.para(text, size, width, opts)
    opts = opts or {}
    local face = T.face(size, opts.bold)
    local lh = (opts.line_height or 1.3) - 1
    local line_px = math.floor((1 + lh) * face.size + 0.5)
    return TextBoxWidget:new{
        text = text or "",
        face = face,
        bold = opts.bold,
        fgcolor = opts.color or T.color.ink,
        bgcolor = opts.bgcolor or T.color.card,
        width = width,
        line_height = lh,
        alignment = opts.alignment or "left",
        height = opts.max_lines and (opts.max_lines * line_px) or nil,
        height_adjust = opts.max_lines and true or nil,
        height_overflow_show_ellipsis = opts.max_lines and true or nil,
        lang = opts.lang,
    }
end

function W.vspace(px) return VerticalSpan:new{ width = px } end
function W.hspace(px) return HorizontalSpan:new{ width = px } end

function W.hline(width, color, thickness)
    return LineWidget:new{
        background = color or T.color.rule,
        dimen = Geom:new{ w = width, h = thickness or S(1) },
    }
end

-- ---- an empty box of a given size (for alignment) ------------------------------------------------

local Box = Widget:extend{ width = 0, height = 0 }
function Box:getSize() return Geom:new{ w = self.width, h = self.height } end
function Box:paintTo(bb, x, y)
    self.dimen = Geom:new{ x = x, y = y, w = self.width, h = self.height }
    if self.background then bb:paintRect(x, y, self.width, self.height, self.background) end
end
W.Box = Box

-- ---- a picture that may not be here yet ------------------------------------------------------------

--[[--
Draws the picture at `path` (a server picture address) once it is on the device; until then a quiet grey
box. `dim` greys it out (an opened piece).
]]
local Picture = Widget:extend{
    path = nil, width = 0, height = 0, radius = 0, bg = nil, contain = false,
    dim = false, fallback = nil,
    is_nr_picture = true,
}
function Picture:getSize() return Geom:new{ w = self.width, h = self.height } end
function Picture:paintTo(bb, x, y)
    self.dimen = Geom:new{ x = x, y = y, w = self.width, h = self.height }
    if self.width < 1 or self.height < 1 then return end
    -- a picture that cannot be read or drawn is left out (logged), the card around it stays
    local img
    if self.path then
        local ok, r = Guard.quiet("drawing a picture", Images.render, self.path, self.width, self.height,
            { radius = self.radius, bg = self.bg or T.color.card, contain = self.contain, y_ratio = self.y_ratio, corners = self.corners })
        img = ok and r or nil
    end
    if img then
        if Screen.sw_dithering then
            bb:ditherblitFrom(img, x, y, 0, 0, self.width, self.height)
        else
            bb:blitFrom(img, x, y, 0, 0, self.width, self.height)
        end
        if self.dim then bb:lightenRect(x, y, self.width, self.height, 0.45) end
        self.shown = true
    else
        self.shown = false
        if self.fallback then
            self.fallback(bb, x, y, self.width, self.height)
        else
            bb:paintRoundedRect(x, y, self.width, self.height, T.color.placeholder, self.radius)
        end
    end
end
function Picture:missing()
    if self.path and not Images.have(self.path) then return self.path end
end
W.Picture = Picture

local function firstLetter(s)
    s = (s or ""):gsub("^%s+", "")
    local c = s:match("^[%z\1-\127\194-\244][\128-\191]*") or "?"
    return c:upper()
end

--- A source's icon: its picture, or its first letter on its colour (as the web app's letter icons).
function W.sourceIcon(feed, size)
    feed = feed or {}
    local letter = firstLetter(feed.title or "?")
    local function drawLetter(bb, x, y, w, h)
        local r = math.floor(w * 7 / 26)
        bb:paintRoundedRect(x, y, w, h, T.sourceGray(feed.color), r)
        local tw = TextWidget:new{ text = letter, face = T.face(math.floor(size * 14 / 26 + 0.5), true), bold = true, fgcolor = Blitbuffer.COLOR_WHITE, padding = 0 }
        local ts = tw:getSize()
        tw:paintTo(bb, x + math.floor((w - ts.w) / 2), y + math.floor((h - ts.h) / 2))
        tw:free()
    end
    local px = S(size)
    return Picture:new{
        path = (feed.icon and feed.icon ~= "") and feed.icon or nil,
        width = px, height = px,
        radius = math.floor(px * 7 / 26),
        fallback = drawLetter,
        bg = T.color.card,
    }
end

--- An icon from the plugin's set (Phosphor, as in the web app).
function W.icon(name, size, opts)
    opts = opts or {}
    local px = opts.px or S(size)
    return IconWidget:new{
        file = W.icon_file(name),
        width = px, height = px,
        alpha = true,
        dim = opts.dim,
    }
end

-- ---- answering a tap ---------------------------------------------------------------------------------

--- e-ink's tap feedback: the area flashes inverted for a moment (fast waveform), then the action runs.
function W.flash(dimen)
    if not dimen or G_reader_settings:isFalse("flash_ui") then return end
    local d = dimen
    Screen.bb:invertRect(d.x, d.y, d.w, d.h)
    UIManager:setDirty(nil, "fast", d)
    UIManager:forceRePaint()
    UIManager:yieldToEPDC()
    Screen.bb:invertRect(d.x, d.y, d.w, d.h)
    UIManager:setDirty(nil, "ui", d)
end

local seq = 0
--[[--
A widget that answers a tap (on_tap) and a long press (on_hold). Each has event names of its own: a tap
inside a card's row belongs to the row, not to the card around it.
]]
local Tappable = InputContainer:extend{
    on_tap = nil, on_hold = nil,
    flash = true,     -- invert briefly on a tap
    flash_inset = 0,
}
function Tappable:init()
    seq = seq + 1
    local tap, hold = "NRTap" .. seq, "NRHold" .. seq
    local range = function() return self.dimen end
    self.ges_events = {}
    if self.on_tap then
        self.ges_events[tap] = { GestureRange:new{ ges = "tap", range = range } }
        self["on" .. tap] = function()
            if self.flash then
                local d = self.dimen
                local i = self.flash_inset
                W.flash(Geom:new{ x = d.x + i, y = d.y + i, w = d.w - 2 * i, h = d.h - 2 * i })
            end
            self.on_tap()
            return true
        end
    end
    if self.on_hold then
        self.ges_events[hold] = { GestureRange:new{ ges = "hold", range = range } }
        self["on" .. hold] = function()
            self.on_hold()
            return true
        end
    end
end
W.Tappable = Tappable

--- An icon button (40 × 40 as the web app's .icon-btn).
function W.iconButton(name, on_tap, opts)
    opts = opts or {}
    local box = S(opts.box or 40)
    local ic = S(opts.size or 24)
    local pad = math.floor((box - ic) / 2)
    local CenterContainer = require("ui/widget/container/centercontainer")
    return Tappable:new{
        on_tap = on_tap,
        on_hold = opts.on_hold,
        CenterContainer:new{
            dimen = Geom:new{ w = box, h = box },
            W.icon(name, nil, { px = ic, dim = opts.dim }),
        },
        flash_inset = math.max(0, pad - S(4)),
    }
end

-- ---- layout helpers -----------------------------------------------------------------------------------

--- A row: widgets side by side, each vertically centred or top-aligned. (Holes in the list are skipped.)
function W.row(items, align)
    local g = HorizontalGroup:new{ align = align or "center" }
    for i = 1, table.maxn(items) do
        if items[i] then table.insert(g, items[i]) end
    end
    return g
end

function W.column(items, align)
    local g = VerticalGroup:new{ align = align or "left" }
    for i = 1, table.maxn(items) do
        if items[i] then table.insert(g, items[i]) end
    end
    return g
end

--- How far a piece was read: a thin track with the read part in black (the web app's .bar).
local ProgressBar = Widget:extend{ width = 0, height = 0, value = 0 }
function ProgressBar:getSize() return Geom:new{ w = self.width, h = self.height } end
function ProgressBar:paintTo(bb, x, y)
    self.dimen = Geom:new{ x = x, y = y, w = self.width, h = self.height }
    bb:paintRect(x, y, self.width, self.height, T.color.rule)
    local w = math.floor(self.width * math.max(0, math.min(1, self.value)) + 0.5)
    if w > 0 then bb:paintRect(x, y, w, self.height, T.color.ink) end
end
W.ProgressBar = ProgressBar

--- All pictures inside a widget tree (to fetch the missing ones for a page).
function W.collectPictures(widget, out)
    out = out or {}
    if type(widget) ~= "table" then return out end
    if widget.is_nr_picture then
        out[#out + 1] = widget
        return out
    end
    for i = 1, #widget do W.collectPictures(widget[i], out) end
    return out
end

return W
