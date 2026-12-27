-- Navidrome browser for the KinAMP KOReader plugin.
--
-- Browse albums / playlists / random songs / search from a Navidrome
-- (Subsonic API) server and play the results through the existing
-- KinAMP-minimal daemon: each track is added to the internal queue as its
-- /rest/stream URL and the player streams it over HTTP(S) to the mixer, which
-- already routes to Bluetooth in stereo.

local ConfirmBox = require("ui/widget/confirmbox")
local Device = require("device")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local Menu = require("ui/widget/menu")
local MultiInputDialog = require("ui/widget/multiinputdialog")
local NetworkMgr = require("ui/network/manager")
local UIManager = require("ui/uimanager")
local Backend = require("kinamp_backend")
local Nav = require("kinamp_navidrome_api")
local logger = require("logger")
local _ = require("gettext")
local T = require("ffi/util").template

local Screen = Device.screen
local Navidrome = {}

local function notify(text, timeout)
    UIManager:show(InfoMessage:new{ text = text, timeout = timeout or 3 })
end

local function with_message(text, work)
    local info = InfoMessage:new{ text = text }
    UIManager:show(info)
    UIManager:forceRePaint()
    local ok, result, extra = pcall(work)
    UIManager:close(info)
    if not ok then
        logger.warn("KinAMP Navidrome:", result)
        return nil, "internal error"
    end
    return result, extra
end

local function require_online()
    if NetworkMgr:isOnline() then return true end
    notify(_("Wi-Fi is off. Turn it on in Quick settings first."), 4)
    return false
end

local function format_time(seconds)
    seconds = math.floor(tonumber(seconds) or 0)
    if seconds <= 0 then return "" end
    return string.format("%d:%02d", math.floor(seconds / 60), seconds % 60)
end

local function show_list(title, items, on_select, on_hold)
    local cls = Menu:extend{}
    function cls:onMenuSelect(item)
        if on_select then
            local ok, res = pcall(on_select, item, self)
            if not ok then
                logger.warn("KinAMP Navidrome:", res)
                notify(_("Navidrome error: ") .. tostring(res), 4)
                return true
            end
            return res
        end
        return true
    end
    function cls:onMenuHold(item)
        if on_hold then
            local ok, res = pcall(on_hold, item, self)
            if not ok then
                logger.warn("KinAMP Navidrome:", res)
                notify(_("Navidrome error: ") .. tostring(res), 4)
                return true
            end
            return res
        end
        return false
    end
    local menu
    menu = cls:new{
        title = title,
        item_table = items,
        is_popout = true,
        is_borderless = false,
        width = math.floor(Screen:getWidth() * 0.92),
        height = math.floor(Screen:getHeight() * 0.88),
        close_callback = function() UIManager:close(menu) end,
    }
    UIManager:show(menu)
    return menu
end

local function song_label(song)
    local title = song.title or song.name or _("Unknown")
    local artist = song.artist or song.displayArtist or ""
    return title, artist
end

local function play_songs(songs, index, context)
    local conf = Nav.read_config()
    if not Nav.is_configured(conf) then
        notify(_("Navidrome is not configured."), 3)
        return
    end
    if not songs or #songs == 0 then
        notify(_("No tracks to play."), 3)
        return
    end
    local urls, meta = {}, {}
    for i, song in ipairs(songs) do
        local u = Nav.stream_url(conf, song)
        if not u then
            notify(_("Could not build a stream URL."), 3)
            return
        end
        urls[i] = u
        local title, artist = song_label(song)
        meta[i] = {
            url = u,
            title = title,
            artist = artist,
            album = song.album or "",
        }
    end
    Nav.write_url_meta(meta)
    Backend.play_from_index(index, urls)

    local song = songs[index] or {}
    local title, artist = song_label(song)
    if context and context ~= "" then
        notify(T(_("Playing: %1 — %2"), title, artist ~= "" and artist or context), 3)
    elseif artist ~= "" then
        notify(T(_("Playing: %1 — %2"), title, artist), 3)
    else
        notify(T(_("Playing: %1"), title), 3)
    end

    if not Backend.is_running() then
        Backend.wait_until_running(function(ok)
            if not ok then notify(_("KinAMP failed to start."), 4) end
        end)
    end
end

local function track_items(songs)
    local items = {
        { text = _("▶ Play all"), kind = "playall" },
    }
    for i, song in ipairs(songs) do
        local title, artist = song_label(song)
        local text = string.format("%d. %s", i, title)
        if artist ~= "" then text = text .. " — " .. artist end
        local dur = format_time(song.duration)
        items[#items + 1] = {
            text = text,
            -- Keep mandatory short: KOReader's MenuItem crashes when the
            -- mandatory label is wider than the menu (negative text width).
            mandatory = dur ~= "" and dur or nil,
            kind = "track",
            idx = i,
        }
    end
    return items
end

local function show_track_list(title, songs)
    local items = track_items(songs)
    show_list(title, items, function(item, menu)
        if item.kind == "playall" then
            play_songs(songs, 1, title)
            menu:onClose()
        elseif item.kind == "track" then
            play_songs(songs, item.idx, title)
            menu:onClose()
        end
        return true
    end)
end

local function show_album(album)
    if not require_online() then return end
    local conf = Nav.read_config()
    local data, err = with_message(_("Loading album…"), function()
        return Nav.get_album(conf, album.id)
    end)
    if not data then
        notify(T(_("Could not load album: %1"), tostring(err)), 4)
        return
    end
    local songs = data.song or {}
    if #songs == 0 then
        notify(_("Album has no tracks."), 3)
        return
    end
    local title = data.name or album.name or _("Album")
    local artist = data.artist or album.artist or ""
    if artist ~= "" then title = title .. " — " .. artist end
    show_track_list(title, songs)
end

local function show_albums(list_type, offset)
    if not require_online() then return end
    local conf = Nav.read_config()
    local albums, err = with_message(_("Loading albums…"), function()
        return Nav.get_album_list(conf, list_type, 100, offset)
    end)
    if not albums then
        notify(_("Could not load albums: ") .. tostring(err), 4)
        return
    end
    if #albums == 0 then
        notify(_("No albums found."), 3)
        return
    end
    local items = {}
    for _i, album in ipairs(albums) do
        local mandatory = {}
        if album.year and tonumber(album.year) and tonumber(album.year) > 0 then
            mandatory[#mandatory + 1] = tostring(album.year)
        end
        if album.songCount then
            mandatory[#mandatory + 1] = tostring(album.songCount) .. " " .. _("tracks")
        end
        local text = album.name or _("Unknown album")
        if album.artist and album.artist ~= "" then
            text = text .. " — " .. album.artist
        end
        items[#items + 1] = {
            text = text,
            mandatory = #mandatory > 0 and table.concat(mandatory, " · ") or nil,
            kind = "album",
            album = album,
        }
    end
    if #albums >= 100 then
        items[#items + 1] = { text = _("Load more…"), kind = "more" }
    end
    show_list(_("Navidrome · Albums"), items, function(item, menu)
        if item.kind == "album" then
            show_album(item.album)
        elseif item.kind == "more" then
            show_albums(list_type, offset + 100)
        end
        return true
    end)
end

local function show_playlist(pl)
    if not require_online() then return end
    local conf = Nav.read_config()
    local data, err = with_message(_("Loading playlist…"), function()
        return Nav.get_playlist(conf, pl.id)
    end)
    if not data then
        notify(_("Could not load playlist: ") .. tostring(err), 4)
        return
    end
    local songs = data.entry or {}
    if #songs == 0 then
        notify(_("Playlist is empty."), 3)
        return
    end
    show_track_list(data.name or pl.name or _("Playlist"), songs)
end

local function show_playlists()
    if not require_online() then return end
    local conf = Nav.read_config()
    local lists, err = with_message(_("Loading playlists…"), function()
        return Nav.get_playlists(conf)
    end)
    if not lists then
        notify(_("Could not load playlists: ") .. tostring(err), 4)
        return
    end
    if #lists == 0 then
        notify(_("No playlists found."), 3)
        return
    end
    local items = {}
    for _i, pl in ipairs(lists) do
        items[#items + 1] = {
            text = pl.name or _("Unnamed"),
            mandatory = tostring(pl.songCount or 0) .. " " .. _("tracks"),
            kind = "playlist",
            playlist = pl,
        }
    end
    show_list(_("Navidrome · Playlists"), items, function(item)
        if item.kind == "playlist" then show_playlist(item.playlist) end
        return true
    end)
end

local function show_random()
    if not require_online() then return end
    local conf = Nav.read_config()
    local songs, err = with_message(_("Loading random songs…"), function()
        return Nav.get_random_songs(conf, 50)
    end)
    if not songs then
        notify(_("Could not load random songs: ") .. tostring(err), 4)
        return
    end
    if #songs == 0 then
        notify(_("No songs found."), 3)
        return
    end
    show_track_list(_("Navidrome · Random"), songs)
end

local last_query = ""

local function show_search_results(query)
    if not require_online() then return end
    local conf = Nav.read_config()
    local res, err = with_message(T(_("Searching “%1”…"), query), function()
        local songs, albums = Nav.search(conf, query)
        if not songs then return nil, albums end
        return { songs = songs, albums = albums or {} }
    end)
    if not res then
        notify(_("Search failed: ") .. tostring(err), 4)
        return
    end
    local items = {}
    for _i, album in ipairs(res.albums) do
        local text = album.name or _("Unknown album")
        if album.artist and album.artist ~= "" then
            text = text .. " — " .. album.artist
        end
        items[#items + 1] = {
            text = text,
            mandatory = _("Album"),
            kind = "album",
            album = album,
        }
    end
    for i, song in ipairs(res.songs) do
        local title, artist = song_label(song)
        if artist ~= "" then title = title .. " — " .. artist end
        local dur = format_time(song.duration)
        items[#items + 1] = {
            text = title,
            mandatory = dur ~= "" and dur or nil,
            kind = "track",
            idx = i,
        }
    end
    if #items == 0 then
        notify(_("No results."), 3)
        return
    end
    show_list(_("Navidrome · Search"), items, function(item, menu)
        if item.kind == "album" then
            show_album(item.album)
        elseif item.kind == "track" then
            play_songs(res.songs, item.idx, "Navidrome")
            menu:onClose()
        end
        return true
    end)
end

local function show_search()
    local dialog
    dialog = InputDialog:new{
        title = _("Search Navidrome"),
        description = _("Artist, album or song"),
        input = last_query,
        input_hint = _("e.g. jazz"),
        buttons = {
            {
                {
                    text = _("Cancel"),
                    id = "close",
                    callback = function() UIManager:close(dialog) end,
                },
                {
                    text = _("Search"),
                    is_enter_default = true,
                    callback = function()
                        local query = dialog:getInputText()
                        UIManager:close(dialog)
                        query = (query or ""):gsub("^%s+", ""):gsub("%s+$", "")
                        if query == "" then return end
                        last_query = query
                        show_search_results(query)
                    end,
                },
            },
        },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

local function show_settings(on_saved)
    local conf = Nav.read_config()
    local dialog
    dialog = MultiInputDialog:new{
        title = _("Navidrome settings"),
        fields = {
            { description = _("Server URL"), text = conf.url, hint = "https://host/navidrome" },
            { description = _("Username"), text = conf.user, hint = _("username") },
            { description = _("Password"), text = conf.password, hint = _("password") },
            { description = _("Stream format"), text = conf.format, hint = "mp3" },
            { description = _("Bitrate (kbps)"), text = conf.bitrate, hint = "256" },
        },
        buttons = {
            {
                {
                    text = _("Cancel"),
                    id = "close",
                    callback = function() UIManager:close(dialog) end,
                },
                {
                    text = _("Save & test"),
                    is_enter_default = true,
                    callback = function()
                        local f = dialog:getFields()
                        UIManager:close(dialog)
                        local newconf = {
                            url = Nav.normalize_url(f[1]),
                            user = (f[2] or ""):gsub("^%s+", ""):gsub("%s+$", ""),
                            password = f[3] or "",
                            format = ((f[4] or "mp3"):gsub("%s", ""):lower()),
                            bitrate = ((f[5] or "256"):gsub("%s", "")),
                        }
                        if newconf.format == "" then newconf.format = "mp3" end
                        if newconf.bitrate == "" then newconf.bitrate = "256" end
                        if not Nav.is_configured(newconf) then
                            notify(_("URL, username and password are required."), 3)
                            return
                        end
                        local info, err = with_message(_("Connecting to Navidrome…"), function()
                            local ok, e = Nav.test_connection(newconf)
                            if not ok then return nil, e end
                            return ok
                        end)
                        if info then
                            Nav.write_config(newconf)
                            local ver = (info.type or "Navidrome")
                            if info.serverVersion and info.serverVersion ~= "" then
                                ver = ver .. " " .. info.serverVersion
                            end
                            notify(_("Connected: ") .. ver, 3)
                            if on_saved then on_saved() end
                        else
                            UIManager:show(ConfirmBox:new{
                                text = _("Could not connect:\n") .. tostring(err)
                                    .. _("\n\nSave these settings anyway?"),
                                ok_text = _("Save"),
                                cancel_text = _("Cancel"),
                                ok_callback = function()
                                    Nav.write_config(newconf)
                                    if on_saved then on_saved() end
                                end,
                            })
                        end
                    end,
                },
            },
        },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

local function show_home()
    local conf = Nav.read_config()
    local host = conf.url:match("^%a+://([^/]+)") or conf.url
    local title = host ~= "" and (_("Navidrome · ") .. host) or _("Navidrome")
    local items = {
        { text = _("Albums — Newest"), kind = "albums", list_type = "newest" },
        { text = _("Albums — Recently played"), kind = "albums", list_type = "recent" },
        { text = _("Albums — Most played"), kind = "albums", list_type = "frequent" },
        { text = _("Albums — A to Z"), kind = "albums", list_type = "alphabeticalByName" },
        { text = _("Random songs"), kind = "random" },
        { text = _("Playlists"), kind = "playlists" },
        { text = _("Search"), kind = "search" },
        { text = _("Settings"), kind = "settings" },
    }
    show_list(title, items, function(item)
        if item.kind == "albums" then
            show_albums(item.list_type, 0)
        elseif item.kind == "random" then
            show_random()
        elseif item.kind == "playlists" then
            show_playlists()
        elseif item.kind == "search" then
            show_search()
        elseif item.kind == "settings" then
            show_settings(nil)
        end
        return true
    end)
end

function Navidrome.open(opts)
    opts = opts or {}
    local conf = Nav.read_config()
    if not Nav.is_configured(conf) then
        show_settings(function() show_home() end)
    else
        show_home()
    end
end

return Navidrome
