-- Run on the Kindle while KinAMP/a2dp is active, with the BT stack connected:
--   /mnt/us/koreader/luajit verify_bt_stereo.lua $(pidof btmanagerd)
-- Reads the libbluetooth globals in btmanagerd and checks that the PCM
-- feeding config is 48 kHz / 2 channels / 16 bit and SBC channels is 2.
local pid = arg[1]
if not pid then
    print("usage: luajit verify_bt_stereo.lua <btmanagerd-pid>")
    os.exit(2)
end

local base
for line in io.lines("/proc/" .. pid .. "/maps") do
    if line:find("libbluetooth.so", 1, true)
        and line:match("^%x+%-%x+ r..p 00000000") then
        base = tonumber(line:match("^(%x+)"), 16)
        break
    end
end
if not base then
    print("libbluetooth.so not found in /proc/" .. pid .. "/maps")
    os.exit(2)
end

local mem = io.open("/proc/" .. pid .. "/mem", "rb")
local function rd(off, n)
    mem:seek("set", base + off)
    return mem:read(n)
end
local function u16(off)
    local a, b = rd(off, 2):byte(1, 2)
    return a + b * 256
end
local function u8(off)
    return rd(off, 1):byte(1)
end

-- PCM feeding struct and SBC encoder params, offsets from libbluetooth base
local F = 0x205550
local SBC = F + 0x38
local sampling_freq = u16(F + 0x1c)
local num_channel = u16(F + 0x1e)
local bit_per_sample = u8(F + 0x20)
local sbc_rate = u16(SBC + 0)
local sbc_mode = u16(SBC + 2)
local sbc_subbands = u16(SBC + 4)
local sbc_channels = u16(SBC + 6)
local sbc_blocks = u16(SBC + 8)
mem:close()

print(string.format("libbluetooth base: 0x%x", base))
print(string.format("PCM feeding @ +0x%x: sampling_freq=%d num_channel=%d bit_per_sample=%d",
    F, sampling_freq, num_channel, bit_per_sample))
print(string.format("SBC params  @ +0x%x: rate_code=%d mode=%d subbands=%d channels=%d blocks=%d",
    SBC, sbc_rate, sbc_mode, sbc_subbands, sbc_channels, sbc_blocks))

local ok = sampling_freq == 48000 and num_channel == 2 and bit_per_sample == 16
    and sbc_channels == 2
print(ok and "OK: stereo PCM feeding configured" or "FAIL: stereo PCM feeding NOT configured")
os.exit(ok and 0 or 1)
