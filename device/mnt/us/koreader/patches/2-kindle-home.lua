-- Kindle-like "Home": when KOReader is set to start with the History view
-- (settings.reader.lua: start_with = "history"), the History cover grid is
-- presented as "Home":
--   * renaming its title from "History (N)" to "Home" / "Recently read"
--   * returning from a book goes back to Home instead of the folder browser
--   * the house icon in the folder browser opens Home (X on Home shows folders)
--   * missing/deleted files and non-book extensions are hidden from Home

local FileManager = require("apps/filemanager/filemanager")
local FileManagerHistory = require("apps/filemanager/filemanagerhistory")
local lfs = require("libs/libkoreader-lfs")
local _ = require("gettext")

-- Do NOT require apps/reader/readerui here: that eagerly loads the whole reader
-- stack even for a start_with = "history" boot. FileManager:onShowingReader()
-- closes the FileManager while a book is open, so returning from a book calls
-- FileManager:showFiles(); wrap that to reopen History/Home when ReaderUI is
-- loaded. (Initial boot is handled by reader.lua's start_with == "history" path.)
local orig_showFiles = FileManager.showFiles
function FileManager:showFiles(path, focused_file, selected_files)
    orig_showFiles(self, path, focused_file, selected_files)
    if G_reader_settings:readSetting("start_with") == "history"
            and package.loaded["apps/reader/readerui"]
            and FileManager.instance and FileManager.instance.history then
        FileManager.instance.history:onShowHist()
    end
end

local function show_home_history(fm)
    if not fm.history.booklist_menu then
        fm.history:onShowHist()
    end
    return true
end

local orig_goHome = FileManager.goHome
function FileManager:goHome()
    if G_reader_settings:readSetting("start_with") == "history" and self.history then
        return show_home_history(self)
    end
    return orig_goHome(self)
end

-- KOReader 2026.07's house button calls FileManager:onHome() ->
-- file_chooser:goHome() (the home folder), bypassing FileManager:goHome().
-- Make the house button reopen History/Home too.
local orig_onHome = FileManager.onHome
function FileManager:onHome()
    if G_reader_settings:readSetting("start_with") == "history" and self.history then
        return show_home_history(self)
    end
    return orig_onHome(self)
end

local orig_getBookListTitle = FileManagerHistory.getBookListTitle
function FileManagerHistory:getBookListTitle(item_table)
    local title, subtitle = orig_getBookListTitle(self, item_table)
    if G_reader_settings:readSetting("start_with") == "history" then
        title = _("Home")
        if subtitle == "" then
            subtitle = _("Recently read")
        end
    end
    return title, subtitle
end

-- Scripts and other non-book files can end up in history (opening kinamp.sh
-- from the browser adds it). Keep them out of the Home grid.
local NON_BOOK_EXTS = {
    sh = true, bak = true, log = true, png = true, jpg = true, jpeg = true,
    gif = true, html = true, htm = true, css = true, js = true, json = true,
    lua = true, conf = true, txt = false,
    tar = true, gz = true, tgz = true, zip = true, xz = true, bz2 = true,
    zst = true, ["7z"] = true, rar = true,
}
local orig_isItemMatch = FileManagerHistory.isItemMatch
function FileManagerHistory:isItemMatch(item)
    local f = item and item.file or ""
    if f == "" then return false end
    local ext = f:match("%.([^./]+)$")
    if ext and NON_BOOK_EXTS[ext:lower()] then
        return false
    end
    -- Hide entries whose file was moved/deleted; otherwise CoverBrowser can
    -- keep showing a stale cached cover on the Home grid.
    if G_reader_settings:readSetting("start_with") == "history"
            and lfs.attributes(f, "mode") ~= "file" then
        return false
    end
    return orig_isItemMatch(self, item)
end
