local pid=arg[1]
local base
for line in io.lines("/proc/"..pid.."/maps") do
  if line:find("libbluetooth.so",1,true) and line:match("^%x+%-%x+ r..p 00000000") then base=tonumber(line:match("^(%x+)"),16) break end
end
local mem=io.open("/proc/"..pid.."/mem","rb")
local function rd(off,n) mem:seek("set", base+off); return mem:read(n) end
local function s16(off) local b=rd(off,2); if not b or #b<2 then return nil end; local a,c=b:byte(1,2); local v=a+c*256; if v>=32768 then v=v-65536 end; return v end
for _,base2 in ipairs({0x205550,0x205588}) do
  io.write(string.format("== 0x%x s16:", base2))
  for o=0,28,2 do io.write(string.format(" +%d=%d", o, s16(base2+o) or 0)) end
  print()
end
