-- Enable working "Reboot the device" and "Power off" entries in KOReader's Exit menu on Kindle.
local Device = require("device")
local UIManager = require("ui/uimanager")

local function mark_intentional_shutdown()
    local f = io.open("/var/tmp/koreader_shutdown", "w")
    if f then
        f:write(os.date("%Y-%m-%d %H:%M:%S"))
        f:close()
    end
end

Device.canReboot = function() return true end
Device.reboot = function()
    mark_intentional_shutdown()
    os.execute("sync")
    os.execute("/sbin/reboot")
end

Device.canPowerOff = function() return true end
Device.powerOff = function()
    mark_intentional_shutdown()
    os.execute("sync")
    -- Clear the e-ink screen so the last KOReader status/progress screen doesn't stay visible when off.
    os.execute("if [ -x /var/tmp/fbink ]; then /var/tmp/fbink -q -k -w; else /mnt/us/koreader/fbink -q -k -w; fi 2>/dev/null")
    os.execute("/sbin/poweroff")
end

-- The generic handlers were bound to no-ops at init (canReboot/canPowerOff were false then),
-- so rebind them now that these actions are allowed.
UIManager.event_handlers.Reboot = function(message_text)
    local ConfirmBox = require("ui/widget/confirmbox")
    UIManager:show(ConfirmBox:new{
        text = message_text or "Are you sure you want to reboot the device?",
        ok_text = "Reboot",
        ok_callback = function()
            UIManager:nextTick(UIManager.reboot_action)
        end,
    })
end

UIManager.event_handlers.PowerOff = function(message_text)
    local ConfirmBox = require("ui/widget/confirmbox")
    UIManager:show(ConfirmBox:new{
        text = message_text or "Are you sure you want to power off the device?",
        ok_text = "Power off",
        ok_callback = function()
            UIManager:nextTick(UIManager.poweroff_action)
        end,
    })
end
