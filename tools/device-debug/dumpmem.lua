local pid, off, len, out = arg[1], tonumber(arg[2]), tonumber(arg[3]), arg[4]
local base
for line in io.lines("/proc/"..pid.."/maps") do
  if line:find("libbluetooth.so",1,true) and line:match("^%x+%-%x+ r..p 00000000") then base=tonumber(line:match("^(%x+)"),16) break end
end
local mem=io.open("/proc/"..pid.."/mem","rb"); mem:seek("set", base+off); local data=mem:read(len)
local f=io.open(out,"wb"); f:write(data); f:close(); print("wrote", #data)
