-- The News Reader server's API: signed in with the same session cookie the web app uses.
local Store = require("newsreader/store")
local http = require("socket.http")
local ltn12 = require("ltn12")
local logger = require("logger")
local rapidjson = require("rapidjson")
local socket = require("socket")
local socketutil = require("socketutil")

local Api = {}

local NULL = rapidjson.null

--- rapidjson gives JSON null as a sentinel; the plugin wants nil.
local function clean(v)
    if v == NULL then return nil end
    if type(v) == "table" then
        for k, x in pairs(v) do
            if x == NULL then v[k] = nil else clean(x) end
        end
    end
    return v
end

function Api.decode(s)
    if type(s) ~= "string" or s == "" then return nil end
    local ok, v = pcall(rapidjson.decode, s)
    if not ok then return nil end
    return clean(v)
end

function Api.encode(v)
    return rapidjson.encode(v)
end

function Api.signedIn()
    return Store.server() ~= "" and (Store.get("session", "") or "") ~= ""
end

--- A full address for a path the server gave ("/img?u=…") or one of its own API paths.
function Api.absolute(path)
    if type(path) ~= "string" or path == "" then return nil end
    if path:match("^https?://") then return path end
    return Store.server() .. (path:sub(1, 1) == "/" and "" or "/") .. path
end

local function headers(extra, no_session)
    local h = {
        ["Accept"] = "application/json",
        ["User-Agent"] = socketutil.USER_AGENT .. " NewsReaderPlugin/0.1",
    }
    local s = Store.get("session", "")
    if s and s ~= "" and not no_session then h["Cookie"] = "nr_session=" .. s end
    for k, v in pairs(extra or {}) do h[k] = v end
    return h
end

--[[--
One request. Answers ok, data, status. ok is false for no connection (status 0), for an answer the server
refused (status 4xx/5xx; data is its message), and for sign-in needed (status 401).
@param opts { timeout = {block, total}, raw = true (data is the body as it came) }
]]
function Api.request(method, path, body, opts)
    opts = opts or {}
    local url = Api.absolute(path)
    if not url then return false, "No server set", 0 end
    local t = opts.timeout or { socketutil.LARGE_BLOCK_TIMEOUT, socketutil.LARGE_TOTAL_TIMEOUT }
    -- (the sink reads the total timeout when it is made: set it first)
    socketutil:set_timeout(t[1], t[2])
    local sink = {}
    local req = {
        url = url,
        method = method,
        headers = headers(nil, opts.no_session),
        sink = socketutil.table_sink(sink),
        redirect = method == "GET",
    }
    if body ~= nil then
        local data = type(body) == "string" and body or Api.encode(body)
        req.headers["Content-Type"] = type(body) == "string" and (opts.type or "text/plain") or "application/json"
        req.headers["Content-Length"] = tostring(#data)
        req.source = ltn12.source.string(data)
    elseif method ~= "GET" then
        req.headers["Content-Length"] = "0"
    end
    local ok, code, resp_headers, status = pcall(function() return socket.skip(1, http.request(req)) end)
    socketutil:reset_timeout()
    if not ok then
        logger.warn("NewsReader: request failed", method, path, code)
        return false, "No connection to the server", 0, nil
    end
    local content = table.concat(sink)
    if resp_headers == nil or type(code) ~= "number" then
        logger.warn("NewsReader: no answer", method, path, code, status)
        local why = tostring(code or status or "")
        if why == "timeout" or why == socketutil.SINK_TIMEOUT_CODE then return false, "The server took too long to answer", 0 end
        return false, "No connection to the server", 0
    end
    if code == 401 then
        return false, "Sign in to your News Reader again", 401, resp_headers
    end
    if opts.raw then
        return code >= 200 and code < 300, content, code, resp_headers
    end
    local data = Api.decode(content)
    if code < 200 or code >= 300 then
        local msg = (type(data) == "table" and data.error) or ("The server answered " .. code)
        return false, msg, code, resp_headers
    end
    if data == nil and content ~= "" then
        return false, "The server's answer could not be read. Is this the address of your News Reader?", code, resp_headers
    end
    return true, data or {}, code, resp_headers
end

function Api.get(path, opts) return Api.request("GET", path, nil, opts) end
function Api.post(path, body, opts) return Api.request("POST", path, body == nil and {} or body, opts) end
function Api.patch(path, body, opts) return Api.request("PATCH", path, body or {}, opts) end
function Api.put(path, body, opts) return Api.request("PUT", path, body or {}, opts) end
function Api.delete(path, opts) return Api.request("DELETE", path, nil, opts) end

--- Sign in with the reader's password; only the session cookie is kept, never the password.
function Api.login(server, password)
    server = (server or ""):gsub("%s", ""):gsub("/+$", "")
    if server == "" then return false, "Enter the address of your News Reader" end
    if not server:match("^https?://") then server = "https://" .. server end
    -- (the address and the session are kept only once the server has said yes: a typo signs nobody out)
    local ok, data, code, hdrs = Api.post(server .. "/api/login", { password = password }, { timeout = { 15, 30 }, no_session = true })
    if not ok then
        if code == 403 then return false, "Wrong password" end
        return false, data
    end
    local cookie = hdrs and (hdrs["set-cookie"] or hdrs["Set-Cookie"]) or ""
    local token = cookie:match("nr_session=([^;,%s]+)")
    if not token then return false, "The server did not start a session" end
    Store.set("server", server)
    Store.set("session", token)
    return true
end

function Api.logout()
    if Api.signedIn() then Api.post("/api/logout", {}, { timeout = { 5, 10 } }) end
    Store.set("session", nil)
end

--[[--
Download a file (a picture, an icon) to a path. Written beside it first and moved into place when complete,
so a half-written file is never taken for a picture.
]]
function Api.download(path, file, opts)
    opts = opts or {}
    local url = Api.absolute(path)
    if not url then return false end
    local part = file .. ".part"
    local fh = io.open(part, "wb")
    if not fh then return false end
    local h = headers({ ["Accept"] = "image/*,*/*" })
    socketutil:set_timeout(opts.block or socketutil.FILE_BLOCK_TIMEOUT, opts.total or socketutil.FILE_TOTAL_TIMEOUT)
    local sink = socketutil.file_sink(fh)
    local ok, code = pcall(function()
        return socket.skip(1, http.request{ url = url, method = "GET", headers = h, sink = sink, redirect = true })
    end)
    socketutil:reset_timeout()
    pcall(fh.close, fh)   -- (closed already when the answer was complete)
    if not ok or code ~= 200 then
        os.remove(part)
        return false, code
    end
    os.remove(file)
    return os.rename(part, file)
end

return Api
