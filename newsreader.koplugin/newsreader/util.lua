-- Small helpers: dates as the web app writes them, hosts, the article's plain text, ids.
local util = require("util")

local U = {}

local MONTHS = { "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" }
local MONTHS_LONG = { "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December" }
local DAYS = { "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat" }
local DAYS_LONG = { "Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday" }

local function num(x)
    if type(x) == "number" then return x end
    return tonumber(x)
end

--- "14:05" today, "Tue 14:05" this week, "6 Oct" this year, "6 Oct 2024" before (as the web app's timeLabel).
function U.timeLabel(ms)
    ms = num(ms)
    if not ms or ms <= 0 then return "" end
    local t = math.floor(ms / 1000)
    local d = os.date("*t", t)
    local n = os.date("*t")
    local hm = string.format("%02d:%02d", d.hour, d.min)
    if d.year == n.year and d.yday == n.yday then return hm end
    local diff = (os.time() - t) / 86400
    if diff >= 0 and diff < 6 then return DAYS[d.wday] .. " " .. hm end
    if d.year == n.year then return string.format("%d %s", d.day, MONTHS[d.month]) end
    return string.format("%d %s %d", d.day, MONTHS[d.month], d.year)
end

--- "6 Oct" (with the year when it is not this one), or "Friday 6 October 2026" with long.
function U.dateLabel(ms, long)
    ms = num(ms)
    if not ms or ms <= 0 then return "" end
    local d = os.date("*t", math.floor(ms / 1000))
    if long then
        return string.format("%s %d %s %d", DAYS_LONG[d.wday], d.day, MONTHS_LONG[d.month], d.year)
    end
    if d.year == os.date("*t").year then return string.format("%d %s", d.day, MONTHS[d.month]) end
    return string.format("%d %s %d", d.day, MONTHS[d.month], d.year)
end

--- "Saturday 24 October" for the head of Home.
function U.todayLabel()
    local d = os.date("*t")
    return string.format("%s %d %s", DAYS_LONG[d.wday], d.day, MONTHS_LONG[d.month])
end

function U.hostOf(u)
    if type(u) ~= "string" then return "" end
    local h = u:match("^%a[%w+.-]*://([^/?#:]+)")
    if not h then return "" end
    return (h:gsub("^www%.", ""))
end

function U.trim(s)
    if type(s) ~= "string" then return "" end
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

--- One line of text: whitespace runs collapsed.
function U.oneLine(s)
    if type(s) ~= "string" then return "" end
    return U.trim((s:gsub("%s+", " ")))
end

function U.plural(n, one, many)
    return string.format("%d %s", n, n == 1 and one or many)
end

--- An id the server accepts for a highlight (/^[\w-]{8,64}$/).
function U.newId(prefix)
    local t = {}
    for i = 1, 24 do t[i] = string.format("%x", math.random(0, 15)) end
    return (prefix or "ko-") .. table.concat(t)
end

-- ---------------------------------------------------------------------------------------------
-- The article's text, as the web reader sees it (DOM textContent of the content), with UTF-16 offsets.
-- Highlights made here are sent with the same coordinates the web reader uses, so they show there too.

--- Code points of a UTF-8 string.
local function codepoints(s)
    local out = {}
    local i, n = 1, #s
    while i <= n do
        local c = s:byte(i)
        local cp, len
        if c < 0x80 then cp, len = c, 1
        elseif c < 0xE0 then cp, len = ((c % 0x20) * 0x40) + ((s:byte(i + 1) or 0x80) % 0x40), 2
        elseif c < 0xF0 then cp, len = ((c % 0x10) * 0x1000) + (((s:byte(i + 1) or 0x80) % 0x40) * 0x40) + ((s:byte(i + 2) or 0x80) % 0x40), 3
        else cp, len = ((c % 0x08) * 0x40000) + (((s:byte(i + 1) or 0x80) % 0x40) * 0x1000) + (((s:byte(i + 2) or 0x80) % 0x40) * 0x40) + ((s:byte(i + 3) or 0x80) % 0x40), 4 end
        out[#out + 1] = cp
        i = i + len
    end
    return out
end
U.codepoints = codepoints

local function utf8char(cp)
    return util.unicodeCodepointToUtf8(cp)
end

--- What the server and the web reader count as whitespace when they match text (JS \s, nbsp, soft hyphen, zero widths).
local function isWs(cp)
    return cp == 0x20 or (cp >= 0x09 and cp <= 0x0D) or cp == 0xA0 or cp == 0xAD or cp == 0x1680
        or (cp >= 0x2000 and cp <= 0x200D) or cp == 0x2028 or cp == 0x2029 or cp == 0x202F or cp == 0x205F
        or cp == 0x2060 or cp == 0x3000 or cp == 0xFEFF
end
U.isWs = isWs

--- textContent of an HTML fragment: the text nodes in order, entities decoded.
function U.textContent(html)
    if type(html) ~= "string" then return "" end
    local s = html:gsub("<!%-%-.-%-%->", "")
    s = s:gsub("<[^>]*>", "")
    return util.htmlEntitiesToUtf8(s)
end

--- The article's text as code points, with the text without whitespace and a map back.
function U.textStream(html)
    local text = codepoints(U.textContent(html))
    local stripped, map, u16 = {}, {}, {}
    local pos = 0
    for i, cp in ipairs(text) do
        u16[i] = pos
        pos = pos + (cp >= 0x10000 and 2 or 1)
        if not isWs(cp) then
            stripped[#stripped + 1] = cp
            map[#map + 1] = i
        end
    end
    u16[#text + 1] = pos
    return { cps = text, stripped = stripped, map = map, u16 = u16 }
end

local function stripCps(s)
    local out = {}
    for _, cp in ipairs(codepoints(s or "")) do
        if not isWs(cp) then out[#out + 1] = cp end
    end
    return out
end

local function sub(cps, a, b)
    local t = {}
    for i = math.max(1, a), math.min(#cps, b) do t[#t + 1] = utf8char(cps[i]) end
    return table.concat(t)
end

--[[--
Find a passage in the article's text the way the server does (whitespace left out, the words around it
deciding between several places), and give it in the web reader's coordinates.
@return { text, prefix, suffix, start, end } or nil
]]
function U.locate(stream, exact, prefix, suffix, hint)
    local ex = stripCps(exact)
    if #ex == 0 then return nil end
    local pre, suf = stripCps(prefix), stripCps(suffix)
    local st = stream.stripped
    local n = #st
    local best, best_score
    local first = ex[1]
    for i = 1, n - #ex + 1 do
        if st[i] == first then
            local ok = true
            for k = 2, #ex do
                if st[i + k - 1] ~= ex[k] then ok = false break end
            end
            if ok then
                local score = 0
                for k = 1, #pre do
                    if i - k < 1 or st[i - k] ~= pre[#pre - k + 1] then break end
                    score = score + 1
                end
                for k = 1, #suf do
                    local j = i + #ex - 1 + k
                    if j > n or st[j] ~= suf[k] then break end
                    score = score + 1
                end
                if hint then score = score - math.abs(i / math.max(1, n) - hint) * 4 end
                if not best_score or score > best_score then best, best_score = i, score end
            end
        end
    end
    if not best then return nil end
    local a = stream.map[best]
    local b = stream.map[best + #ex - 1]
    local cps = stream.cps
    return {
        text = sub(cps, a, b),
        prefix = sub(cps, a - 48, a - 1),
        suffix = sub(cps, b + 1, b + 48),
        start = stream.u16[a],
        ["end"] = stream.u16[b + 1],
    }
end

return U
