-- What was done on the e-reader goes to the server: highlights (new, recoloured, annotated, removed),
-- how far a piece was read, cards seen. Kept in a queue until the server has had them.
local Api = require("newsreader/api")
local Store = require("newsreader/store")
local logger = require("logger")

local Sync = {}

local function send(op)
    if op.kind == "hl_create" then
        return Api.post("/api/articles/" .. op.article .. "/highlights", op.hl)
    elseif op.kind == "hl_update" then
        return Api.patch("/api/highlights/" .. op.id, { color = op.color, comment = op.comment })
    elseif op.kind == "hl_delete" then
        return Api.delete("/api/highlights/" .. op.id)
    elseif op.kind == "progress" then
        return Api.post("/api/articles/" .. op.article .. "/progress", { progress = op.progress })
    elseif op.kind == "seen" then
        return Api.post("/api/items/seen", { ids = op.ids })
    elseif op.kind == "save" then
        return Api.post("/api/articles/" .. op.article .. "/save")
    elseif op.kind == "archive" then
        return Api.post("/api/articles/" .. op.article .. "/archive", { archived = op.archived })
    end
    return true
end

--[[--
Send what is waiting, in order. Stops at the first missing connection (the rest waits for the next time);
a change the server refuses (the article is gone, say) is dropped.
@return number sent, number left
]]
function Sync.flush()
    if not Api.signedIn() then return 0, #Store.queue() end
    local ops = Store.queue()
    if #ops == 0 then return 0, 0 end
    local sent = 0
    local left = {}
    local stopped = false
    for _, op in ipairs(ops) do
        if stopped then
            left[#left + 1] = op
        else
            local ok, err, code = send(op)
            if ok then
                sent = sent + 1
            elseif code == 0 or code == 401 or (code and code >= 500) then
                -- no connection, signed out, or the server in trouble: keep it and the rest
                stopped = true
                left[#left + 1] = op
                logger.warn("NewsReader: sync stopped", op.kind, err)
            else
                logger.warn("NewsReader: change refused by the server, dropped", op.kind, code, err)
            end
        end
    end
    Store.setQueue(left)
    return sent, #left
end

function Sync.pending()
    return #Store.queue()
end

return Sync
