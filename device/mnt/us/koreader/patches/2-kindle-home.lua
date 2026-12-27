-- Kindle-like "Home": when KOReader is set to start with the History view
-- (settings.reader.lua: start_with = "history"), the History cover grid is
-- presented as "Home":
--   * renaming its title from "History (N)" to "Home" / "Recently read"
--   * returning from a book goes back to Home instead of the folder browser
--   * the house icon in the folder browser opens Home (X on Home shows folders)

local ReaderUI = require("apps/reader/readerui")
local FileManager = require("apps/filemanager/filemanager")
local FileManagerHistory = require("apps/filemanager/filemanagerhistory")
local _ = require("gettext")

local orig_showFileManager = ReaderUI.showFileManager
function ReaderUI:showFileManager(file, selected_files)
    orig_showFileManager(self, file, selected_files)
    if G_reader_settings:readSetting("start_with") == "history" then
        if FileManager.instance and FileManager.instance.history then
            FileManager.instance.history:onShowHist()
        end
    end
end

local orig_goHome = FileManager.goHome
function FileManager:goHome()
    if G_reader_settings:readSetting("start_with") == "history" and self.history then
        if not self.history.booklist_menu then
            self.history:onShowHist()
        end
        return true
    end
    return orig_goHome(self)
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
}
local orig_isItemMatch = FileManagerHistory.isItemMatch
function FileManagerHistory:isItemMatch(item)
    local f = item and item.file or ""
    local ext = f:match("%.([^./]+)$")
    if ext and NON_BOOK_EXTS[ext:lower()] then
        return false
    end
    return orig_isItemMatch(self, item)
end
