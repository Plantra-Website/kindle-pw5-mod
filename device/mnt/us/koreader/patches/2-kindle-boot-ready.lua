-- Tell the upstart boot hook that KOReader's UI is actually shown and settled
-- (used for the 60 s startup watchdog and RAM-saver start). Mark only after a
-- full-screen FileManager/Reader window is shown, plus a short settle delay.
local UIManager = require("ui/uimanager")
local logger = require("logger")

local function mark_ready()
    local f = io.open("/var/tmp/koreader_ready", "w")
    if f then
        f:write(os.date("%Y-%m-%d %H:%M:%S"))
        f:close()
    end
    logger.info("KOReader UI ready marker written")
end

local orig_show = UIManager.show
local scheduled = false
UIManager.show = function(self, widget, ...)
    local ret = orig_show(self, widget, ...)
    if not scheduled and widget and widget.covers_fullscreen then
        scheduled = true
        -- Let the first full-screen paint and input loop settle.
        UIManager:scheduleIn(1, mark_ready)
    end
    return ret
end
