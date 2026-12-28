-- Drive the PW5 frontlight/warmth LED directly via sysfs.
-- powerd's flIntensity/currentAmberLevel LIPC properties no longer reach the
-- fp9966 LED when the Amazon framework is stopped, so go straight to sysfs
-- and persist slider changes to /mnt/us/frontlight.conf.

local Device = require("device")
local KindlePowerD = require("device/kindle/powerd")

local FL_FILE = "/sys/class/backlight/fp9966-bl1/brightness"
local NL_FILE = "/sys/class/backlight/fp9966-bl0/brightness"
local FL_MAX_FILE = "/sys/class/backlight/fp9966-bl1/max_brightness"
local NL_MAX_FILE = "/sys/class/backlight/fp9966-bl0/max_brightness"
local CONF_FILE = "/mnt/us/frontlight.conf"

local function read_num(path)
    local f = io.open(path, "r")
    if not f then return nil end
    local n = f:read("*number")
    f:close()
    return n
end

local function write_num(path, n)
    local f = io.open(path, "w")
    if not f then return false end
    f:write(tostring(n))
    f:close()
    return true
end

local function sysfs_max(path)
    local n = read_num(path)
    if not n or n <= 0 then return 2047 end
    return n
end

local last_saved_warm, last_saved_bright

local function save_frontlight()
    local warm = math.floor((read_num(NL_FILE) or 0) + 0.5)
    local bright = math.floor((read_num(FL_FILE) or 0) + 0.5)
    if warm == last_saved_warm and bright == last_saved_bright then return end
    local f = io.open(CONF_FILE, "w")
    if f then
        f:write(string.format("%d %d\n", warm, bright))
        f:close()
        last_saved_warm, last_saved_bright = warm, bright
    end
end

local function is_our_device(self)
    return self and self.fl_intensity_files and self.fl_intensity_files[1] == FL_FILE
end

local function fl_to_native(self, raw)
    local n = math.floor(raw * self.fl_max / sysfs_max(FL_MAX_FILE) + 0.5)
    if n < self.fl_min then n = self.fl_min end
    if n > self.fl_max then n = self.fl_max end
    return n
end

local function native_to_fl(self, intensity)
    return math.floor(intensity * sysfs_max(FL_MAX_FILE) / self.fl_max + 0.5)
end

local function nl_to_native(self, raw)
    local n = math.floor(raw * self.fl_warmth_max / sysfs_max(NL_MAX_FILE) + 0.5)
    if n < self.fl_warmth_min then n = self.fl_warmth_min end
    if n > self.fl_warmth_max then n = self.fl_warmth_max end
    return n
end

local function native_to_nl(self, warmth)
    return math.floor(warmth * sysfs_max(NL_MAX_FILE) / self.fl_warmth_max + 0.5)
end

local orig_frontlightIntensityHW = KindlePowerD.frontlightIntensityHW
KindlePowerD.frontlightIntensityHW = function(self)
    if not self.device:hasFrontlight() then return 0 end
    if is_our_device(self) then
        return fl_to_native(self, read_num(FL_FILE) or 0)
    end
    return orig_frontlightIntensityHW(self)
end

local orig_setIntensityHW = KindlePowerD.setIntensityHW
KindlePowerD.setIntensityHW = function(self, intensity)
    if is_our_device(self) then
        if self.lipc_handle ~= nil then
            self.lipc_handle:set_int_property("com.lab126.powerd", "flIntensity", intensity)
        end
        write_num(FL_FILE, native_to_fl(self, intensity))
        save_frontlight()
        self:_decideFrontlightState()
        return
    end
    return orig_setIntensityHW(self, intensity)
end

local orig_frontlightWarmthHW = KindlePowerD.frontlightWarmthHW
KindlePowerD.frontlightWarmthHW = function(self)
    if not self.device:hasNaturalLight() then return 0 end
    if is_our_device(self) then
        local raw = read_num(NL_FILE) or 0
        return self:fromNativeWarmth(nl_to_native(self, raw))
    end
    return orig_frontlightWarmthHW(self)
end

local orig_setWarmthHW = KindlePowerD.setWarmthHW
KindlePowerD.setWarmthHW = function(self, warmth)
    if is_our_device(self) then
        if self.lipc_handle ~= nil then
            self.lipc_handle:set_int_property("com.lab126.powerd", "currentAmberLevel", warmth)
        end
        write_num(NL_FILE, native_to_nl(self, warmth))
        save_frontlight()
        return
    end
    return orig_setWarmthHW(self, warmth)
end
