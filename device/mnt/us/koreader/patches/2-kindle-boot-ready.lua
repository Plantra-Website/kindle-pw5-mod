-- Tell the upstart boot hook that KOReader's UI loop is actually running.
-- The hook waits for /var/tmp/koreader_ready and otherwise reboots to the
-- one-shot stock UI fallback.
local UIManager = require("ui/uimanager")

local function mark_ready()
    local f = io.open("/var/tmp/koreader_ready", "w")
    if f then
        f:write(os.date("%Y-%m-%d %H:%M:%S"))
        f:close()
    end
end

UIManager:scheduleIn(5, mark_ready)
