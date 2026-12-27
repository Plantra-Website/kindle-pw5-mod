local pid=arg[1]
local base
for line in io.lines("/proc/"..pid.."/maps") do
  if line:find("libbluetooth.so",1,true) and line:match("^%x+%-%x+ r..p 00000000") then base=tonumber(line:match("^(%x+)"),16) break end
end
print("base", base and string.format("0x%x",base))
local mem=io.open("/proc/"..pid.."/mem","rb")
local function read(off,n) mem:seek("set", base+off); return mem:read(n) end
local function hex(s) return (s:gsub(".", function(c) return string.format("%02x ", c:byte()) end)) end
local b=read(0x20d33c+0xd0, 0x40)
print("bta_av_co_cb+0xd0..:", hex(b))
print("flag at +0xe0:", b:byte(0x11), "caps(+e1..+e7):", hex(b:sub(0x12,0x18)))
