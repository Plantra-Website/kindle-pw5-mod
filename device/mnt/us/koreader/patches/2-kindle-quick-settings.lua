-- Lazy loader: defer the heavy QuickSettings widget modules until first use.
local Device = require("device")
local UIManager = require("ui/uimanager")
local DataStorage = require("datastorage")

local impl_path = DataStorage:getPatchesDir() .. "/kindle-quicksettings-impl.lua"
local QuickSettings

-- Route every "frontlight dialog" request (menu item, gesture, dispatcher) to
-- the quick settings shade; load the widget implementation on first use.
Device.showLightDialog = function(self)
    if not QuickSettings then
        local ok, mod = pcall(dofile, impl_path)
        if not ok or type(mod) ~= "table" then
            local InfoMessage = require("ui/widget/infomessage")
            UIManager:show(InfoMessage:new{
                text = "Quick settings failed to load:\n" .. tostring(mod),
            })
            return
        end
        QuickSettings = mod
    end
    UIManager:show(QuickSettings:new{})
end
