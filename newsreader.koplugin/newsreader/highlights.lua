--[[--
Highlights between KOReader and the server, both ways.

Server → KOReader: when an article opens, the server's highlights (made in the web app or in Zotero) are
found in the text and added as KOReader highlights, each marked with the server's id (nr_id).
KOReader → server: after every change to the highlights, the list is compared with what the server is known
to have; new, changed and removed ones are queued for the server, in the web reader's own text coordinates
(so they show in the web app and reach Zotero at their exact place).
--]]
local Article = require("newsreader/article")
local Store = require("newsreader/store")
local U = require("newsreader/util")
local logger = require("logger")

local HL = {}

-- Zotero's colours (the server's) and KOReader's: the nearest one each way
local TO_SERVER = { red = "red", orange = "orange", yellow = "yellow", green = "green", olive = "green",
    cyan = "blue", blue = "blue", purple = "purple",
    gray = "yellow" }   -- KOReader's default on a black-and-white screen: Zotero's default colour
local TO_KO = { yellow = "yellow", red = "red", green = "green", blue = "blue", purple = "purple",
    magenta = "purple", orange = "orange", gray = "gray" }
HL.TO_SERVER, HL.TO_KO = TO_SERVER, TO_KO

local streams = {}   -- article id -> text stream (built once per opening)
local function streamOf(id)
    if not streams[id] then
        local html = Article.meta(id):readSetting("text_html") or ""
        streams[id] = U.textStream(html)
    end
    return streams[id]
end
function HL.forget(id) streams[id] = nil end

--- The words just before and after a highlight in KOReader's text (for finding it in the server's).
local function contextAround(doc, pos0, pos1)
    local prefix, suffix = "", ""
    local ok = pcall(function()
        local p = pos0
        for _ = 1, 10 do
            local q = doc:getPrevVisibleWordStart(p)
            if not q or q == p then break end
            p = q
        end
        if p ~= pos0 then prefix = doc:getTextFromXPointers(p, pos0, false) or "" end
        local s = pos1
        for _ = 1, 10 do
            local q = doc:getNextVisibleWordEnd(s)
            if not q or q == s then break end
            s = q
        end
        if s ~= pos1 then suffix = doc:getTextFromXPointers(pos1, s, false) or "" end
    end)
    if not ok then return "", "" end
    return prefix, suffix
end

local function positionHint(doc, xp)
    local ok, page = pcall(doc.getPageFromXPointer, doc, xp)
    local n = doc:getPageCount()
    if ok and page and n and n > 0 then return (page - 1) / n end
end

--- The highlight's place and text in the web reader's coordinates.
local function serverShape(doc, id, item)
    local prefix, suffix = contextAround(doc, item.pos0, item.pos1)
    local loc = U.locate(streamOf(id), item.text or "", prefix, suffix, positionHint(doc, item.pos0))
    return {
        id = item.nr_id,
        text = loc and loc.text or item.text,
        prefix = loc and loc.prefix or prefix,
        suffix = loc and loc.suffix or suffix,
        start = loc and loc.start or nil,
        ["end"] = loc and loc["end"] or nil,
        color = TO_SERVER[item.color or ""] or "yellow",
        comment = item.note or "",
    }
end

local function isHighlight(item)
    return item.drawer and type(item.pos0) == "string" and type(item.pos1) == "string"
end

--[[--
Compare KOReader's highlights of this article with what the server is known to have, and queue the changes.
New highlights get their server id here (stored in the annotation itself).
]]
function HL.diff(ui, id)
    if not (ui and ui.annotation and ui.document) then return 0 end
    local meta = Article.meta(id)
    local known = meta:readSetting("known") or {}
    local present = {}
    local changes = 0
    for _, item in ipairs(ui.annotation.annotations or {}) do
        if isHighlight(item) then
            local k = item.nr_id and known[item.nr_id]
            if item.nr_id and k and (item.text or "") ~= (k.text or "") then
                -- the highlight was changed in extent: the old one goes, a new one comes
                Store.enqueue({ kind = "hl_delete", id = item.nr_id })
                known[item.nr_id] = nil
                item.nr_id = nil
                k = nil
                changes = changes + 1
            end
            if not item.nr_id then
                item.nr_id = U.newId()
                local hl = serverShape(ui.document, id, item)
                Store.enqueue({ kind = "hl_create", article = id, hl = hl, key = "c:" .. item.nr_id })
                known[item.nr_id] = { color = hl.color, ko_color = item.color, note = item.note or "", text = item.text or "", at = os.time() }
                changes = changes + 1
            elseif k then
                local note = item.note or ""
                if item.color ~= k.ko_color or note ~= (k.note or "") then
                    local color = item.color ~= k.ko_color and (TO_SERVER[item.color or ""] or k.color) or k.color
                    Store.enqueue({ kind = "hl_update", id = item.nr_id, color = color, comment = note, key = "u:" .. item.nr_id })
                    k.ko_color, k.color, k.note = item.color, color, note
                    changes = changes + 1
                end
            end
            if item.nr_id then present[item.nr_id] = true end
        end
    end
    for nid in pairs(known) do
        if not present[nid] then
            Store.enqueue({ kind = "hl_delete", id = nid, key = "d:" .. nid })
            known[nid] = nil
            changes = changes + 1
        end
    end
    meta:saveSetting("known", known)
    meta:flush()
    return changes
end

--- Where a passage is in KOReader's document: the hit of a search for it that fits its surroundings best.
local function findInDocument(doc, h, total_u16)
    local text = U.oneLine(h.text or "")
    if text == "" then return nil end
    local hint = (tonumber(h.start) and total_u16 > 0) and (h.start / total_u16) or nil
    local function search(pattern)
        local ok, res = pcall(doc.findAllText, doc, pattern, false, 5, 50, false)
        if ok and type(res) == "table" then return res end
        return {}
    end
    local function score(hit)
        local s = 0
        local pre = U.oneLine(h.prefix or "")
        local prev = U.oneLine(hit.prev_text or "")
        -- the last words of the prefix against the context before the hit
        local tail = pre:sub(-24)
        if tail ~= "" and prev:sub(-#tail) == tail then s = s + 10 end
        if hint then
            local pk = positionHint(doc, hit.start)
            if pk then s = s - math.abs(pk - hint) * 4 end
        end
        return s
    end
    local function best(hits)
        local b, bs
        for _, hit in ipairs(hits) do
            local s = score(hit)
            if not bs or s > bs then b, bs = hit, s end
        end
        return b
    end
    -- short passages within one paragraph: searched as they are
    if #text <= 120 and not (h.text or ""):find("\n") then
        local hit = best(search(text))
        if hit then return hit.start, hit["end"] end
    end
    -- longer ones: their first and last words
    local words = {}
    for w in text:gmatch("%S+") do words[#words + 1] = w end
    if #words < 2 then return nil end
    local n = math.min(6, #words)
    local head = table.concat(words, " ", 1, n)
    local tail = table.concat(words, " ", #words - n + 1, #words)
    local h1 = best(search(head))
    if not h1 then return nil end
    local ends = search(tail)
    local e, e_pos
    for _, hit in ipairs(ends) do
        local ok, c = pcall(doc.compareXPointers, doc, h1.start, hit["end"])
        if ok and c and c > 0 then
            -- the first end after the start
            if not e then e, e_pos = hit, hit["end"]
            else
                local ok2, c2 = pcall(doc.compareXPointers, doc, hit["end"], e_pos)
                if ok2 and c2 and c2 > 0 then e, e_pos = hit, hit["end"] end
            end
        end
    end
    if not e then return nil end
    return h1.start, e["end"]
end

--[[--
Bring the server's highlights into KOReader: add the ones it does not have, take away the ones that were
removed on the server (in the web app or in Zotero) since they were last seen here.
@return number added, number removed
]]
function HL.inject(ui, id)
    if not (ui and ui.annotation and ui.document) then return 0, 0 end
    local meta = Article.meta(id)
    local server = meta:readSetting("server_highlights") or {}
    local known = meta:readSetting("known") or {}
    local doc = ui.document
    local annotations = ui.annotation.annotations
    -- the text was written anew: KOReader's old positions no longer hold; the server's list is the truth
    if meta:isTrue("rebuilt") then
        for i = #annotations, 1, -1 do
            if annotations[i].nr_id and known[annotations[i].nr_id] then table.remove(annotations, i) end
        end
        known = {}
        meta:delSetting("rebuilt")
    end
    local here = {}
    for _, item in ipairs(annotations) do
        if item.nr_id then here[item.nr_id] = item end
    end
    local on_server = {}
    local pending = {}
    for _, op in ipairs(Store.queue()) do
        if op.kind == "hl_create" and op.hl then pending[op.hl.id] = true end
    end
    local total = streamOf(id).u16
    total = total[#total] or 0
    local added = 0
    for _, h in ipairs(server) do
        on_server[h.id] = true
        if not here[h.id] then
            local pos0, pos1 = findInDocument(doc, h, total)
            if pos0 and pos1 then
                local text = doc:getTextFromXPointers(pos0, pos1, false) or h.text
                local item = {
                    page = pos0, pos0 = pos0, pos1 = pos1,
                    text = text,
                    drawer = ui.view and ui.view.highlight and ui.view.highlight.saved_drawer or "lighten",
                    color = TO_KO[h.color or ""] or "yellow",
                    note = (h.comment and h.comment ~= "") and h.comment or nil,
                    nr_id = h.id,
                }
                pcall(function() item.chapter = ui.toc:getTocTitleByPage(pos0) end)
                ui.annotation:addItem(item)
                known[h.id] = { color = h.color, ko_color = item.color, note = h.comment or "", text = text, at = os.time() }
                added = added + 1
            else
                logger.info("NewsReader: highlight not found in the text", h.id)
            end
        elseif not known[h.id] then
            known[h.id] = { color = h.color, ko_color = here[h.id].color, note = h.comment or "", text = here[h.id].text or "", at = os.time() }
        end
    end
    -- removed on the server since it was last seen here (and not one made here that is still on its way,
    -- nor one the server's list is too old to know about: an article opened offline has last time's list)
    local server_at = meta:readSetting("server_at") or 0
    local removed = 0
    for i = #annotations, 1, -1 do
        local item = annotations[i]
        local k = item.nr_id and known[item.nr_id]
        if k and not on_server[item.nr_id] and not pending[item.nr_id] and (k.at or 0) < server_at then
            table.remove(annotations, i)
            known[item.nr_id] = nil
            removed = removed + 1
        end
    end
    meta:saveSetting("known", known)
    meta:flush()
    return added, removed
end

return HL
