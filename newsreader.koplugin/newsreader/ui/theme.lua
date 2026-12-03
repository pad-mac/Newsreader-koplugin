-- The web app's look, translated for e-ink: the same sizes and type hierarchy, its warm greys turned into
-- the panel's grey levels, shadows replaced by hairlines, no transitions (taps answer with a quick inversion).
local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Screen = Device.screen

local T = {}

--- CSS pixels of the web app to device pixels (KOReader's own size scale).
function T.S(px) return Screen:scaleBySize(px) end
local S = T.S

local function gray(hex) return Blitbuffer.Color8(hex) end

T.color = {
    bg = Blitbuffer.COLOR_WHITE,          -- --bg (#f4f1ec): white on paper, the cards carry the structure
    card = Blitbuffer.COLOR_WHITE,        -- --card
    line = gray(0xBB),                    -- --card-line, the cards' hairline (their shadow on the phone)
    rule = gray(0xCC),                    -- separators inside cards
    ink = Blitbuffer.COLOR_BLACK,         -- --ink
    ink2 = gray(0x55),                    -- --ink-2 (darker than the phone's: e-ink needs the contrast)
    ink3 = gray(0x88),                    -- --ink-3
    tint = gray(0xEE),                    -- --tint: "From your library"
    chip = gray(0xEE),                    -- buttons and chips at rest
    chip_on = Blitbuffer.COLOR_BLACK,     -- the accent, on paper: black
    placeholder = gray(0xDD),             -- a picture still on its way
    danger = gray(0x33),
}

--- A source's own colour (from the web app's palette) as a grey dark enough to carry white letters.
function T.sourceGray(hex)
    if type(hex) ~= "string" then return gray(0x55) end
    local r, g, b = hex:match("^#?(%x%x)(%x%x)(%x%x)$")
    if not r then return gray(0x55) end
    local l = 0.2126 * tonumber(r, 16) + 0.7152 * tonumber(g, 16) + 0.0722 * tonumber(b, 16)
    -- 16 grey levels: keep to the dark half
    local v = math.floor(math.min(0x66, math.max(0x22, l * 0.6)) / 0x11) * 0x11
    return gray(v)
end

--- Faces: the UI fonts KOReader uses (Noto Sans unless changed), at the web app's sizes.
local faces = {}
function T.face(size, bold)
    local key = (bold and "b" or "r") .. size
    if not faces[key] then
        faces[key] = Font:getFace(bold and "smalltfont" or "cfont", size)
    end
    return faces[key]
end

T.size = {
    gutter = 18,          -- #app side padding (16 on the phone; the e-reader is held further away)
    gap = 16,             -- between cards (22 on the phone: e-ink pages hold fewer)
    radius = 22,          -- --radius
    card_pad = 18,
    border = 1,
    -- type
    h1 = 30, sub = 14,
    card_title = 18, excerpt = 14.5, src = 14.5, time = 14,
    reading_title = 21,
    row_title = 16, row_meta = 13.5,
    bundle_title = 16.5, bundle_meta = 14,
    tab_label = 11, chip = 13.5,
    -- pictures
    src_icon = 26, thumb = 92, bundle_img = 88, row_img = 62,
    tab_icon = 25,
}

function T.px(name) return S(T.size[name]) end

T.Screen = Screen
return T
