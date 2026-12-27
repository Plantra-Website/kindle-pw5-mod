-- Headless UI test for kinamp_navidrome.lua with stubs (run with KOReader luajit)
local shown_menus, notifies, dialogs, backend_plays, writes = {}, {}, {}, {}, {}
local function notify_stub(text) notifies[#notifies+1] = text end

local InfoMessage = {}
function InfoMessage:new(o) o = o or {}; o.__info = true; return o end

local UIManager = {}
function UIManager:show(w) if w.__info then notifies[#notifies+1] = w.text or "" end end
function UIManager:close(w) if w and w.onClose then end end
function UIManager:forceRePaint() end

local Device = { screen = { getWidth = function() return 1236 end, getHeight = function() return 1648 end } }

local Menu = {}
Menu.__index = Menu
function Menu:extend(o)
    o = o or {}
    o.__index = o
    setmetatable(o, { __index = Menu })
    return o
end
function Menu:new(args)
    local self = setmetatable(args or {}, self)
    self.closed = false
    shown_menus[#shown_menus+1] = self
    return self
end
function Menu:onClose() self.closed = true; if self.close_callback then self.close_callback() end end

local InputDialog = {}
function InputDialog:new(o) o = o or {}; o.getInputText = function() return "love" end; o.onShowKeyboard=function() end; dialogs[#dialogs+1] = o; return o end
function InputDialog:onShowKeyboard() end
local MultiInputDialog = {}
function MultiInputDialog:new(o)
    o = o or {}; o.getFields = function() return {"https://example.test/navidrome", "admin", "secret", "mp3", "256"} end; o.onShowKeyboard=function() end
    dialogs[#dialogs+1] = o; return o
end
function MultiInputDialog:onShowKeyboard() end
local ConfirmBox = {}
function ConfirmBox:new(o) o = o or {}; dialogs[#dialogs+1] = o; return o end

local NetworkMgr = {}
function NetworkMgr:isOnline() return true end

local Backend = {}
function Backend.play_from_index(idx, items)
    backend_plays[#backend_plays+1] = { idx = idx, items = items }
    return true
end
function Backend.is_running() return true end
function Backend.wait_until_running(cb) cb(true) end

local Nav = { calls = {} }
function Nav.read_config() return { url="https://example.test/navidrome", user="admin", password="secret", format="mp3", bitrate="256" } end
function Nav.is_configured() return true end
function Nav.normalize_url(u) return u end
function Nav.write_config(c) Nav.saved_config = c; return true end
function Nav.test_connection(c) return { type="navidrome", serverVersion="0.64.2" } end
function Nav.write_url_meta(entries) writes[#writes+1] = entries; return true end
function Nav.stream_url(conf, song) return "https://example.test/stream?id="..tostring(song.id) end
function Nav.get_album_list(conf, t, size, offset)
    Nav.calls[#Nav.calls+1] = "albums"
    return {
        { id="a1", name="Album One", artist="Artist One", year=2020, songCount=10 },
        { id="a2", name="A very long album title that should just truncate in the UI without crashing the menu", artist="Some extremely long artist name that previously crashed KOReader menu rendering with negative width and had to be moved into the main text", year=2024, songCount=1 },
    }
end
function Nav.get_album(conf, id)
    Nav.calls[#Nav.calls+1] = "album"
    return { id=id, name="Album One", artist="Artist One", song = {
        { id="s1", title="Track One", artist="Artist One", duration=198, album="Album One" },
        { id="s2", title="Track Two", artist="Artist Two", duration=273, album="Album One" },
    } }
end
function Nav.get_playlists(conf)
    Nav.calls[#Nav.calls+1] = "playlists"
    return { { id="p1", name="Hopecore", songCount=5 } }
end
function Nav.get_playlist(conf, id)
    Nav.calls[#Nav.calls+1] = "playlist"
    return { id=id, name="Hopecore", entry = {
        { id="s3", title="Playlist Song", artist="Band", duration=100 },
    } }
end
function Nav.get_random_songs(conf, size)
    Nav.calls[#Nav.calls+1] = "random"
    return { { id="s4", title="Random Song", artist="Rand", duration=50 } }
end
function Nav.search(conf, q)
    Nav.calls[#Nav.calls+1] = "search"
    return { { id="s1", title="Love Song", artist="Band", duration=198, album="X" } },
           { { id="a1", name="Love Album", artist="Band" } }
end
function Nav.read_url_meta() return nil end

for name, mod in pairs({
    ["ui/widget/confirmbox"] = ConfirmBox,
    ["ui/widget/infomessage"] = InfoMessage,
    ["ui/widget/inputdialog"] = InputDialog,
    ["ui/widget/menu"] = Menu,
    ["ui/widget/multiinputdialog"] = MultiInputDialog,
    ["ui/network/manager"] = NetworkMgr,
    ["ui/uimanager"] = UIManager,
    ["device"] = Device,
    ["kinamp_backend"] = Backend,
    ["kinamp_navidrome_api"] = Nav,
    ["logger"] = { warn = function() end, dbg = function() end, info = function() end },
    ["gettext"] = function(s) return s end,
    ["ffi/util"] = { template = function(s, ...)
        local args = {...}
        return (s:gsub("%%(%d+)", function(i) return tostring(args[tonumber(i)] or "") end))
    end },
}) do package.preload[name] = function() return mod end end

local NavUI = dofile(arg[1])
assert(type(NavUI.open) == "function", "module did not return Navidrome table")

local function last_menu() return shown_menus[#shown_menus] end
local function assert_no_error_notes()
    for _, n in ipairs(notifies) do
        assert(not n:find("Navidrome error", 1, true), "notification error: "..n)
        assert(not n:find("Could not", 1, true), "notification error: "..n)
        assert(not n:find("failed", 1, true), "notification error: "..n)
    end
end
local function check_menu_mandatory(menu)
    for _, it in ipairs(menu.item_table or {}) do
        if it.mandatory ~= nil then
            assert(type(it.mandatory)=="string" and #it.mandatory > 0, "bad mandatory: "..tostring(it.mandatory))
            assert(#it.mandatory <= 30, "mandatory too long: "..it.mandatory)
        end
    end
end
local function select_first(menu, kind)
    for _, it in ipairs(menu.item_table or {}) do
        if not kind or it.kind == kind then
            return menu:onMenuSelect(it)
        end
    end
    error("no item kind "..tostring(kind))
end

NavUI.open{}
local home = last_menu(); assert(home.title:find("Navidrome"), "home title")
assert(#home.item_table == 8, "home items "..#home.item_table)
-- albums
select_first(home, "albums"); local albums = last_menu(); check_menu_mandatory(albums)
select_first(albums, "album"); local tracks = last_menu(); check_menu_mandatory(tracks)
select_first(tracks, "playall"); assert(#backend_plays == 1, "playall did not call backend")
assert(notifies[#notifies]:find("Playing: ", 1, true), "playing note: "..notifies[#notifies])
assert_no_error_notes()
-- home -> playlists
NavUI.open{}; select_first(last_menu(), "playlists"); local pls = last_menu(); check_menu_mandatory(pls)
select_first(pls, "playlist"); local plt = last_menu(); check_menu_mandatory(plt)
select_first(plt, "track"); assert(#backend_plays == 2, "playlist track did not call backend")
assert_no_error_notes()
-- random
NavUI.open{}; select_first(last_menu(), "random"); local rt = last_menu(); check_menu_mandatory(rt)
select_first(rt, "track"); assert(#backend_plays == 3, "random did not call backend")
-- search dialog
NavUI.open{}; select_first(last_menu(), "search"); local dlg = dialogs[#dialogs]
local search_cb
for _, row in ipairs(dlg.buttons) do for _, b in ipairs(row) do if b.text == "Search" then search_cb = b.callback end end end
assert(search_cb, "search button"); search_cb(); local sr = last_menu(); check_menu_mandatory(sr)
select_first(sr, "track"); assert(#backend_plays == 4, "search track did not call backend")
-- settings dialog save & test
NavUI.open{}; select_first(last_menu(), "settings"); local sd = dialogs[#dialogs]
local save_cb
for _, row in ipairs(sd.buttons) do for _, b in ipairs(row) do if b.text == "Save & test" then save_cb = b.callback end end end
assert(save_cb, "save button"); save_cb(); assert(Nav.saved_config and Nav.saved_config.user == "admin", "config not saved")
-- home settings (configured) works
NavUI.open{}; select_first(last_menu(), "settings")
assert_no_error_notes()
print("UI mock test PASSED; menus="..#shown_menus.." plays="..#backend_plays.." notes="..#notifies)
for _, n in ipairs(notifies) do print(" note:", n) end
