local pid=arg[1]
local base
for line in io.lines("/proc/"..pid.."/maps") do
  if line:find("libbluetooth.so",1,true) and line:match("^%x+%-%x+ r..p 00000000") then base=tonumber(line:match("^(%x+)"),16) break end
end
local mem=io.open("/proc/"..pid.."/mem","rb")
local function rd(off,n) mem:seek("set", base+off); return mem:read(n) end
local function u16(off) local b=rd(off,2); if not b or #b<2 then return nil end; local a,c=b:byte(1,2); return a+c*256 end
local function s16(off) local v=u16(off); if v and v>=32768 then v=v-65536 end; return v end
print("base", string.format("0x%x",base))
local base2=0x205550
local vals={}
for _,o in ipairs({0,2,4,56,58,60,62,64,66,68,70,72}) do print(string.format("+%d: u16=%s s16=%s", o, tostring(u16(base2+o)), tostring(s16(base2+o)))) end
local b=rd(base2, 128)
local function hex(s) return (s:gsub(".", function(c) return string.format("%02x ", c:byte()) end)) end
print("bytes:", hex(b))
