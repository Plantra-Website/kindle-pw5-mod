local WidgetContainer = require("ui/widget/container/widgetcontainer")
local _ = require("gettext")

local Browser = WidgetContainer:extend{
    name = "browser112",
}

function Browser:init()
    if self.ui.menu then
        self.ui.menu:registerToMainMenu(self)
    end
end

function Browser:addToMainMenu(menu_items)
    menu_items.browser112 = {
        text = _("Web browser"),
        sorting_hint = "tools",
        callback = function()
            os.execute("setsid /bin/sh /mnt/us/browser112/browser112.sh >/dev/null 2>&1 </dev/null &")
        end,
    }
end

return Browser
