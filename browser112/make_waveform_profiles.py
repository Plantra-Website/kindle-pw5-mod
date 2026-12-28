#!/usr/bin/env python3
"""Generate scoped waveform profiles from the real PW5 400_B158 waveform blob.

Input: decompressed real .wbf blob (1,702,336 bytes for 400_B158_HLD801_ED068KC5C6_TC).
Outputs gzip copies; no data block bytes are changed, only per-zone/slot frame counts.
"""
import gzip, struct, sys, hashlib

SLOT_INIT=0; SLOT_DU=1; SLOT_GC16=2; SLOT_GL16=3; SLOT_GLR16=4
SLOT_A2=6; SLOT_GCK16=8; SLOT_GLKW16=9; SLOT_GC16_PARTIAL=10
SLOT_GCK16_PARTIAL=11; SLOT_DUNM=12; SLOT_P2SW=13
MILD_SLOTS=[SLOT_DU,SLOT_GC16,SLOT_GL16,SLOT_GLR16,SLOT_GCK16,SLOT_GLKW16,
            SLOT_GC16_PARTIAL,SLOT_GCK16_PARTIAL,SLOT_DUNM]

def off_len(b,z,s):
    off=struct.unpack('>I', b[0xC0+z*64+s*4:0xC0+z*64+s*4+4])[0]
    ln=int.from_bytes(b[0x8C0+z*64+s*4:0x8C0+z*64+s*4+3],'big')
    return off,ln

def frame(b,off,f):
    return b[off+f*256:off+(f+1)*256]

def trailing_zeros(b,off,ln):
    tz=0
    for f in range(ln-1,-1,-1):
        if all(x==0 for x in frame(b,off,f)):
            tz+=1
        else:
            break
    return tz

def set_len(b,z,s,newlen):
    old_off,oldlen=off_len(b,z,s)
    assert old_off and oldlen and 1 <= newlen <= oldlen, (z,s,newlen,oldlen)
    p=0x8C0+z*64+s*4
    b[p:p+3]=newlen.to_bytes(3,'big')

def trim_trailing_zeros(b,z,s):
    off,ln=off_len(b,z,s)
    if not off or not ln: return None
    tz=trailing_zeros(b,off,ln)
    if tz==0 or tz==ln: return None
    newlen=ln-tz
    set_len(b,z,s,newlen)
    return (z,s,ln,newlen)

def make_profiles(src):
    orig=open(src,'rb').read()
    assert len(orig)==1702336, len(orig)
    changes=[]
    # Browser: A2 only. Zone 7 active 9->7; zones 8..19 active 7 unchanged (remove zero hold);
    # colder zones active unchanged (remove zero hold only). Other modes untouched.
    browser=bytearray(orig)
    for z in range(32):
        off,ln=off_len(browser,z,SLOT_A2)
        if not off or not ln: continue
        tz=trailing_zeros(browser,off,ln)
        active=ln-tz
        if active==0: continue
        if z==7:
            newlen=7          # 7 active pulses, no zero hold
            assert active==9, (z,active)
            # verify frames 0..6 are active and 7..8 active + zero trimmed
            for f in range(newlen,ln):
                if f < ln-1:
                    assert not all(x==0 for x in frame(browser,off,f))
            newlen=7
        elif z>=8:
            assert active==7, (z,active)
            newlen=active    # 7 active, no zero hold
        else:
            newlen=active    # cold zones: keep all active pulses, drop zero hold
        if newlen != ln:
            set_len(browser,z,SLOT_A2,newlen)
            changes.append(('browser',z,SLOT_A2,ln,newlen))
    # KOReader: zone 7 A2 9->8 active; other zones A2 zero-hold trim only (active unchanged);
    # plus trailing zero-hold trim on normal mild modes (leave INIT/P2SW/placeholder slots stock).
    koreader=bytearray(orig)
    for z in range(32):
        off,ln=off_len(koreader,z,SLOT_A2)
        if not off or not ln: continue
        tz=trailing_zeros(koreader,off,ln)
        active=ln-tz
        if active==0: continue
        if z==7:
            assert active==9, (z,active)
            newlen=8          # 8 active pulses, no zero hold
        else:
            newlen=active     # zero-hold trim only
        if newlen != ln:
            set_len(koreader,z,SLOT_A2,newlen)
            changes.append(('koreader',z,SLOT_A2,ln,newlen))
    for z in range(32):
        for s in MILD_SLOTS:
            r=trim_trailing_zeros(koreader,z,s)
            if r:
                changes.append(('koreader',)+r)
    return orig,browser,koreader,changes

def write_gz(path,data):
    with gzip.GzipFile(path,'wb',compresslevel=9,mtime=0) as f:
        f.write(data)

def main():
    if len(sys.argv)!=3:
        print('usage: make_waveform_profiles.py <orig.wbf> <outdir>',file=sys.stderr); sys.exit(2)
    src,outdir=sys.argv[1],sys.argv[2]
    orig,browser,koreader,changes=make_profiles(src)
    write_gz(f'{outdir}/400_B158_browser.bin.gz',browser)
    write_gz(f'{outdir}/400_B158_koreader.bin.gz',koreader)
    write_gz(f'{outdir}/400_B158_stock.bin.gz',orig)
    for name,data in [('stock',orig),('browser',browser),('koreader',koreader)]:
        rawp=f'{outdir}/400_B158_{name}.wbf'
        open(rawp,'wb').write(data)
        print(name,'raw_sha256',hashlib.sha256(data).hexdigest())

if __name__=='__main__':
    main()
