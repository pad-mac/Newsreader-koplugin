--[[--
News Reader for KOReader: the e-ink version of the News Reader web app, inside KOReader.

In the file browser it opens the News Reader (Home, Library, Latest, Sources). Its articles open in
KOReader's own reader; there, back (the key, the file-browser button, the end of the article) leads to the
list again, and highlights travel to the server and on to Zotero.

@module koplugin.newsreader
--]]
local DocSettings = require("docsettings")
local Device = require("device")
local Dispatcher = require("dispatcher")
local Event = require("ui/event")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local MultiInputDialog = require("ui/widget/multiinputdialog")
local NetworkMgr = require("ui/network/manager")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local logger = require("logger")
local _ = require("gettext")

local NewsReader = WidgetContainer:extend{
    name = "newsreader",
    is_doc_only = false,
}

local started = false   -- the News Reader was shown once since KOReader started (for "open when KOReader starts")

-- the plugin's own modules (its folder is on the path from here on)
local Api, Article, Guard, HL, Store, Sync, View, W

local function loadModules(plugin)
    if Api then return end
    Guard = require("newsreader/guard")
    Guard.version = plugin.version or "?"
    Api = require("newsreader/api")
    Article = require("newsreader/article")
    HL = require("newsreader/highlights")
    Store = require("newsreader/store")
    Sync = require("newsreader/sync")
    View = require("newsreader/ui/view")
    W = require("newsreader/ui/widgets")
    W.plugin_path = plugin.path
    View.openSignIn = function() NewsReader.signInDialog() end
    View.openSettings = function(view) NewsReader.settingsDialog(view) end
end

--- fn once there is a connection (at once when there is one; after KOReader turned Wi-Fi on otherwise).
local function online(fn)
    NetworkMgr:runWhenConnected(Guard.wrap("talking to the server", fn))
end

function NewsReader:init()
    loadModules(self)
    self:onDispatcherRegisterActions()
    if self.ui and self.ui.document then
        -- in the reader: is this one of our articles?
        self.article_id = Article.idFromPath(self.ui.document.file)
        if self.article_id then
            self.first_open = not DocSettings:hasSidecarFile(self.ui.document.file)
            HL.forget(self.article_id)
        end
    else
        -- in the file browser
        if not started and Store.get("open_on_start", false) then
            started = true
            UIManager:nextTick(Guard.wrap("opening the News Reader", function() View.show() end))
        end
    end
    if self.ui and self.ui.menu then
        self.ui.menu:registerToMainMenu(self)
    end
end

function NewsReader:onDispatcherRegisterActions()
    Dispatcher:registerAction("newsreader_show", {
        category = "none", event = "NewsReaderShow", title = _("News Reader"), general = true,
    })
    Dispatcher:registerAction("newsreader_save", {
        category = "none", event = "NewsReaderSave", title = _("News Reader: save article to the Library"), reader = true,
    })
    Dispatcher:registerAction("newsreader_archive", {
        category = "none", event = "NewsReaderArchive", title = _("News Reader: archive article"), reader = true,
    })
end

-- ---- the file browser and the gestures --------------------------------------------------------------------

function NewsReader:onNewsReaderShow()
    started = true
    if self.ui and self.ui.document then
        -- from inside the reader: leave it for the list
        self.ui:onHome()
        if not self.article_id then View.showAfterReader() end
    else
        View.show()
    end
    return true
end

function NewsReader:addToMainMenu(menu_items)
    -- (every function in these menus is guarded: an error there shows up, KOReader keeps running)
    if self.article_id then
        menu_items.newsreader = Guard.menu({ {
            text = _("News Reader"),
            sorting_hint = "main",
            sub_item_table_func = function() return self:readerMenu() end,
        } }, _("News Reader menu"))[1]
        return
    end
    menu_items.newsreader = Guard.menu({ {
        text = _("News Reader"),
        sorting_hint = "main",
        sub_item_table_func = function() return NewsReader.mainMenu() end,
    } }, _("News Reader menu"))[1]
end

function NewsReader.mainMenu()
    return {
        {
            text = _("Open News Reader"),
            callback = function() started = true; View.show() end,
            separator = true,
        },
        {
            text_func = function()
                if Api.signedIn() then return _("Server: ") .. Store.server() end
                return _("Sign in to your News Reader…")
            end,
            keep_menu_open = true,
            callback = function() NewsReader.signInDialog() end,
        },
        {
            text = _("Sign out"),
            enabled_func = function() return Api.signedIn() end,
            callback = function()
                online(function() Api.logout() end)
                View.resetState()
                View.notify(_("Signed out"))
            end,
            separator = true,
        },
        {
            text = _("Open News Reader when KOReader starts"),
            checked_func = function() return Store.get("open_on_start", false) end,
            callback = function() Store.set("open_on_start", not Store.get("open_on_start", false)) end,
        },
        {
            text = _("Keep articles in KOReader's history"),
            checked_func = function() return Store.get("keep_history", false) end,
            callback = function() Store.set("keep_history", not Store.get("keep_history", false)) end,
            help_text = _("Articles are read in KOReader's reader. Off: they leave KOReader's History when you go back to the list (the News Reader keeps its own History in the Library)."),
        },
        {
            text_func = function()
                local n = Store.get("full_refresh_every", 6)
                return n > 0 and string.format(_("Full refresh every %d page turns"), n) or _("Full refresh: never")
            end,
            sub_item_table = (function()
                local t = {}
                -- (the loop variable must not be called `_`: that is the translation function here)
                for __, n in ipairs({ 0, 3, 6, 10 }) do
                    t[#t + 1] = {
                        text = n == 0 and _("Never") or string.format(_("Every %d page turns"), n),
                        radio = true,
                        checked_func = function() return Store.get("full_refresh_every", 6) == n end,
                        callback = function() Store.set("full_refresh_every", n) end,
                    }
                end
                return t
            end)(),
            separator = true,
        },
        {
            text_func = function()
                local n = Sync.pending()
                return n > 0 and string.format(_("Send %d waiting changes now"), n) or _("Nothing waiting to be sent")
            end,
            enabled_func = function() return Sync.pending() > 0 end,
            callback = function()
                online(function()
                    local sent, left = Sync.flush()
                    View.notify(left > 0 and string.format(_("Sent %d, %d still waiting"), sent, left) or string.format(_("Sent %d"), sent))
                end)
            end,
        },
        {
            text = _("Remove articles not opened for 30 days"),
            callback = function()
                Article.prune(30)
                View.notify(_("Old articles removed from this device"))
            end,
            separator = true,
        },
        NewsReader.lastErrorItem(),
    }
end

--- What went wrong last (the plugin's error log, newest first), to read on the device.
function NewsReader.lastErrorItem()
    return {
        text = _("Show the last error"),
        enabled_func = function() return Guard.hasErrors() end,
        keep_menu_open = true,
        callback = function()
            local TextViewer = require("ui/widget/textviewer")
            UIManager:show(TextViewer:new{
                title = _("News Reader: errors"),
                text = (Guard.lastErrors() or _("No errors."))
                    .. "\n\n" .. _("This is koreader/newsreader/error.log on the device. If something keeps going wrong, send it along."),
            })
        end,
    }
end

--- The server's address and the password (only the session is kept, never the password).
function NewsReader.signInDialog()
    local dialog
    dialog = MultiInputDialog:new{
        title = _("Sign in to your News Reader"),
        fields = {
            { text = Store.server(), hint = _("https://your-reader.example.org"), description = _("Address") },
            { text = "", text_type = "password", hint = _("Password"), description = _("Password") },
        },
        buttons = { {
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(dialog) end },
            { text = _("Sign in"), is_enter_default = true, callback = Guard.wrap(_("signing in"), function()
                local fields = dialog:getFields()
                UIManager:close(dialog)
                online(function()
                    local msg = InfoMessage:new{ text = _("Signing in…") }
                    UIManager:show(msg)
                    UIManager:forceRePaint()
                    local ok, err = Api.login(fields[1], fields[2])
                    UIManager:close(msg)
                    if not ok then
                        UIManager:show(InfoMessage:new{ text = err })
                        return
                    end
                    View.resetState()
                    View.notify(_("Signed in"))
                    if View.instance then
                        local v = View.instance
                        v:loadServerState()
                        v:reload()
                    else
                        View.show()
                    end
                end)
            end) },
        } },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

--- The plugin's settings from inside the News Reader (the gear on Sources).
function NewsReader.settingsDialog(view)
    local ButtonDialog = require("ui/widget/buttondialog")
    local dialog
    local function again() UIManager:close(dialog); NewsReader.settingsDialog(view) end
    local check = function(on) return on and "✓  " or "" end
    local every = Store.get("full_refresh_every", 6)
    local pending = Sync.pending()
    local buttons = {
        { { text = Api.signedIn() and (_("Server: ") .. Store.server()) or _("Sign in…"), callback = function()
            UIManager:close(dialog)
            NewsReader.signInDialog()
        end } },
        { { text = check(Store.get("open_on_start", false)) .. _("Open News Reader when KOReader starts"), callback = function()
            Store.set("open_on_start", not Store.get("open_on_start", false)); again()
        end } },
        { { text = check(Store.get("keep_history", false)) .. _("Keep articles in KOReader's history"), callback = function()
            Store.set("keep_history", not Store.get("keep_history", false)); again()
        end } },
        { { text = every > 0 and string.format(_("Full refresh every %d page turns"), every) or _("Full refresh: never"), callback = function()
            local nexts = { [0] = 3, [3] = 6, [6] = 10, [10] = 0 }
            Store.set("full_refresh_every", nexts[every] or 6); again()
        end } },
        { { text = pending > 0 and string.format(_("Send %d waiting changes now"), pending) or _("Nothing waiting to be sent"), enabled = pending > 0, callback = function()
            UIManager:close(dialog)
            online(function()
                local sent, left = Sync.flush()
                View.notify(left > 0 and string.format(_("Sent %d, %d still waiting"), sent, left) or string.format(_("Sent %d"), sent))
            end)
        end } },
        { { text = _("Remove articles not opened for 30 days"), callback = function()
            UIManager:close(dialog)
            Article.prune(30)
            View.notify(_("Old articles removed from this device"))
        end } },
        {
            { text = _("Sign out"), enabled = Api.signedIn(), callback = function()
                UIManager:close(dialog)
                online(function() Api.logout() end)
                View.resetState()
                View.notify(_("Signed out"))
                if view and View.instance == view then view:reload() end
            end },
            { text = _("Close News Reader"), callback = function()
                UIManager:close(dialog)
                if view then view:close() end
            end },
        },
    }
    dialog = ButtonDialog:new{ title = _("News Reader"), title_align = "left", buttons = Guard.buttons(buttons) }
    UIManager:show(dialog)
end

-- ---- in the reader ----------------------------------------------------------------------------------------

--- The way back to the list: the back key, KOReader's file-browser button, Home, the end of the article.
function NewsReader:takeOverBack()
    local ui = self.ui
    local plugin = self
    -- (should anything here fail, KOReader's own way out still works: never stuck in the article)
    local orig_fm = ui.showFileManager
    ui.showFileManager = function(reader_ui, file, selected)
        if not Guard.call(_("leaving the article"), function()
            plugin:leaving()
            View.showAfterReader()
        end) then
            return orig_fm(reader_ui, file, selected)
        end
    end
    local back = ui.back
    if back and back.onBack then
        local orig = back.onBack
        back.onBack = function(b)
            -- inside the article (a link followed) back stays in it first
            if ui.link and ui.link.location_stack and #ui.link.location_stack > 0 then return orig(b) end
            local ok = Guard.call(_("leaving the article"), function() ui:onHome() end)
            if not ok then return orig(b) end
            return true
        end
    end
end

function NewsReader:onReaderReady()
    if not self.article_id then return end
    self:takeOverBack()
    local ok, added, removed = pcall(HL.inject, self.ui, self.article_id)
    if not ok then
        logger.warn("NewsReader: highlights not brought in:", added)
    elseif added + removed > 0 then
        UIManager:setDirty(self.ui.dialog, "ui")
    end
    -- the first time on this device: where it was left (in the web app or on another reader)
    if self.first_open then
        local p = tonumber(Article.info(self.article_id).progress) or 0
        if p > 0.02 and p < 0.97 then
            UIManager:nextTick(Guard.wrap(_("going to where you left the article"), function() self.ui:handleEvent(Event:new("GotoPercent", p * 100)) end))
        end
    end
end

function NewsReader:onAnnotationsModified()
    if not self.article_id then return end
    local ok, err = pcall(HL.diff, self.ui, self.article_id)
    if not ok then logger.warn("NewsReader: highlight change not recorded:", err) end
end

--- On the way out of an article: the last changes, how far it was read, and (by default) out of History.
function NewsReader:leaving()
    if not self.article_id or self.left then return end
    self.left = true
    local id = self.article_id
    local file = self.ui.document and self.ui.document.file
    local ok, n = pcall(HL.diff, self.ui, id)
    if ok and n and n > 0 and self.ui.doc_settings then
        -- new highlights got their ids just now: keep them with KOReader's own copy
        self.ui.doc_settings:saveSetting("annotations", self.ui.annotation.annotations)
        self.ui.doc_settings:flush()
    end
    local p = self.ui.doc_settings and self.ui.doc_settings:readSetting("percent_finished")
    if p then
        Store.enqueue({ kind = "progress", article = id, progress = math.max(0, math.min(1, p)), key = "p:" .. id })
        Article.setInfo(id, { progress = p })
    end
    if file and not Store.get("keep_history", false) then
        UIManager:nextTick(function() pcall(function() require("readhistory"):removeItemByPath(file) end) end)
    end
end

function NewsReader:onCloseDocument()
    if self.article_id then self:leaving() end
end

function NewsReader:readerMenu()
    local id = self.article_id
    local function info() return Article.info(id) end
    return {
        {
            text = _("Back to the News Reader"),
            callback = function()
                self.ui:onHome()
            end,
            separator = true,
        },
        {
            text_func = function() return info().saved and _("Saved to the Library") or _("Save to the Library") end,
            checked_func = function() return info().saved end,
            callback = function() self:onNewsReaderSave() end,
        },
        {
            text_func = function() return info().archived and _("Move back to Saved") or _("Archive") end,
            enabled_func = function() return info().saved end,
            callback = function() self:onNewsReaderArchive() end,
        },
        {
            text = _("Tags…"),
            callback = function()
                local a = info()
                local dialog
                dialog = InputDialog:new{
                    title = _("Tags"),
                    description = _("Separate tags with commas. They go onto the article's item in Zotero."),
                    input = table.concat(a.tags or {}, ", "),
                    buttons = Guard.buttons({ {
                        { text = _("Cancel"), id = "close", callback = function() UIManager:close(dialog) end },
                        { text = _("Save"), is_enter_default = true, callback = function()
                            local tags = {}
                            for t in (dialog:getInputText() .. ","):gmatch("([^,]*),") do
                                t = t:gsub("^%s+", ""):gsub("%s+$", "")
                                if t ~= "" then tags[#tags + 1] = t end
                            end
                            UIManager:close(dialog)
                            online(function()
                                local ok, r = Api.put("/api/articles/" .. id .. "/tags", { tags = #tags > 0 and tags or require("rapidjson").array({}) })
                                if not ok then View.notify(r) return end
                                Article.setInfo(id, { tags = r.tags })
                                View.notify(_("Tags saved"))
                            end)
                        end },
                    } }, _("saving the tags")),
                }
                UIManager:show(dialog)
                dialog:onShowKeyboard()
            end,
            separator = true,
        },
        {
            text_func = function()
                local n = Sync.pending()
                return n > 0 and string.format(_("Send highlights now (%d waiting)"), n) or _("Highlights are on the server")
            end,
            enabled_func = function() return Sync.pending() > 0 end,
            callback = function()
                HL.diff(self.ui, id)
                online(function()
                    local sent, left = Sync.flush()
                    View.notify(left > 0 and string.format(_("Sent %d, %d still waiting"), sent, left) or string.format(_("Sent %d"), sent))
                end)
            end,
        },
        {
            text = _("Open the original page"),
            callback = function()
                local a = info()
                local url = a.finalUrl or a.url
                if type(url) ~= "string" or url == "" then return end
                if Device:canOpenLink() then Device:openLink(url)
                else
                    local QRMessage = require("ui/widget/qrmessage")
                    local w = math.floor(Device.screen:getWidth() * 0.8)
                    UIManager:show(QRMessage:new{ text = url, width = w, height = w })
                end
            end,
        },
        {
            text = _("About this article"),
            keep_menu_open = true,
            callback = function()
                local a = info()
                local lines = { a.title or "", "" }
                if a.site then lines[#lines + 1] = a.site end
                if a.byline and a.byline ~= "" then lines[#lines + 1] = a.byline end
                if a.wordCount and a.wordCount > 0 then lines[#lines + 1] = string.format(_("%d words"), a.wordCount) end
                local z = a.zotero or {}
                if z.state == "saved" then lines[#lines + 1] = _("In Zotero")
                elseif z.state == "error" then lines[#lines + 1] = _("Zotero failed: ") .. (z.error or "")
                elseif z.state and z.state ~= "" then lines[#lines + 1] = _("Zotero: ") .. z.state end
                lines[#lines + 1] = ""
                lines[#lines + 1] = a.finalUrl or a.url or ""
                UIManager:show(InfoMessage:new{ text = table.concat(lines, "\n") })
            end,
            separator = true,
        },
        NewsReader.lastErrorItem(),
    }
end

function NewsReader:onNewsReaderSave()
    if not self.article_id then return end
    local id = self.article_id
    online(function()
        local ok, err = Api.post("/api/articles/" .. id .. "/save")
        if not ok then View.notify(err) return end
        Article.setInfo(id, { saved = true, archived = false })
        View.notify(_("Saved. The snapshot goes to Zotero in the background."))
    end)
    return true
end

function NewsReader:onNewsReaderArchive()
    if not self.article_id then return end
    local id = self.article_id
    local a = Article.info(id)
    if not a.saved then View.notify(_("Only saved articles are archived")) return true end
    online(function()
        local ok, err = Api.post("/api/articles/" .. id .. "/archive", { archived = not a.archived })
        if not ok then View.notify(err) return end
        Article.setInfo(id, { archived = not a.archived })
        View.notify(a.archived and _("Moved back to Saved") or _("Archived"))
        if not a.archived then
            -- archived as the web app does it: the piece is done, back to the list
            UIManager:nextTick(Guard.wrap(_("leaving the article"), function() self.ui:onHome() end))
        end
    end)
    return true
end

-- Every handler KOReader calls (on…) through the guard: an error is shown and logged, KOReader keeps running.
for k, f in pairs(NewsReader) do
    if type(k) == "string" and k:sub(1, 2) == "on" and type(f) == "function" then
        NewsReader[k] = function(...)
            if not Guard then return f(...) end
            local res = { Guard.call(nil, f, ...) }
            if res[1] then return unpack(res, 2, table.maxn(res)) end
        end
    end
end

return NewsReader
