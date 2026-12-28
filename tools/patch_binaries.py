#!/usr/bin/env python3
"""Rebuild the patched Kindle PW5 (malbec, FW 5.17.1.0.3) binaries.

This script patches *stock* copies of the binaries dumped from the Kindle and
writes patched output files.  It verifies both the stock and the final md5 so
a different firmware/binary is refused instead of silently corrupted.

Usage:
    python3 tools/patch_binaries.py \
        --audiomgrd /path/to/stock/audiomgrd \
        --libbluetooth /path/to/stock/libbluetooth.so \
        --kinamp /path/to/stock/KinAMP \
        --powerd /path/to/stock/powerd \
        --outdir out/

Useful modes:
    --dry-run   verify stock inputs and compute patched MD5s without writing files
    --verify    check the given files are the expected *patched* binaries

The resulting files are what belong on the device at:
    out/audiomgrd       -> /usr/bin/audiomgrd
    out/libbluetooth.so -> /usr/lib/libbluetooth.so
    out/KinAMP          -> /mnt/us/KinAMP/KinAMP
    out/powerd          -> /usr/bin/powerd
(remember to keep stock backups on the device!)
"""
import argparse
import hashlib
import os
import sys

STOCK_AUDIOMGRD_MD5 = "749d1f61e6ec7359b756b9eac5b4740c"
PATCHED_AUDIOMGRD_MD5 = "3255f775a1c65a9b1f9e151a81d1a3b0"

STOCK_LIBBLUETOOTH_MD5 = "5607a4b1e0bb44ce22f0bfa17a6d17db"
PATCHED_LIBBLUETOOTH_MD5 = "54bc2242507b184920c31b714af77e74"

STOCK_KINAMP_MD5 = "9b5a05bf72a038882a7dfb7cf9fb07bd"
PATCHED_KINAMP_MD5 = "f4b815242d3765537d020550dd70ffcb"

STOCK_POWERD_MD5 = "9d18603a3fd714f4143741e1fdcb522a"
PATCHED_POWERD_MD5 = "f9dbdfc482afc5acc9541ed1ec05b2da"

# KinAMP: replacement Thumb routine at 0x86a0 (74 bytes).  It calls
# system() via the PLT entry at 0x16dc4 with an embedded command string:
#   sh /mnt/us/KinAMP/bt_menu.sh >/dev/null 2>&1 &
# See patches/kinamp_bt_snippet.S for the source.
KINAMP_PATCH_OFFSET = 0x86A0
KINAMP_PATCH_HEX = (
    "10b503a0014b984710bd00bfc46d0100"
    "7368202f6d6e742f75732f4b696e414d502f62745f6d656e752e7368203e2f6465762f6e756c6c20323e2631"
    "0000000000000000000000000000"
)


def md5(data: bytes) -> str:
    return hashlib.md5(data).hexdigest()


def require(data: bytes, expected: str, what: str) -> None:
    got = md5(data)
    if got != expected:
        raise SystemExit(f"{what}: md5 mismatch: got {got}, expected {expected}")


def check_patched(data: bytes, expected: str, what: str) -> None:
    got = md5(data)
    if got != expected:
        raise SystemExit(f"{what}: patched md5 mismatch: got {got}, expected {expected}")


def patch_audiomgrd(data: bytes) -> bytes:
    require(data, STOCK_AUDIOMGRD_MD5, "audiomgrd")
    d = bytearray(data)
    off = 0x5EDC
    if bytes(d[off:off + 4]) != bytes.fromhex("0120a0e3"):
        raise SystemExit("audiomgrd: unexpected bytes at 0x5edc")
    d[off:off + 4] = bytes.fromhex("0220a0e3")  # mov r2, #1 -> mov r2, #2
    out = bytes(d)
    check_patched(out, PATCHED_AUDIOMGRD_MD5, "audiomgrd")
    return out


def patch_libbluetooth(data: bytes) -> bytes:
    require(data, STOCK_LIBBLUETOOTH_MD5, "libbluetooth.so")
    d = bytearray(data)

    # ***The stereo fix***: btif_a2dp_setup_codec hardcodes num_channel=1.
    # (The earlier optional patch at 0xde770 forcing plain SBC Stereo mode was
    # reverted: it made JBL Charge 5 silent; stock negotiation gives WH-CH720N
    # Stereo and JBL Joint Stereo, both preserving L/R.)
    off = 0xDBFE8
    if bytes(d[off:off + 4]) != bytes.fromhex("0130a0e3"):
        raise SystemExit("libbluetooth.so: unexpected bytes at 0xdbfe8")
    d[off:off + 4] = bytes.fromhex("0230a0e3")  # mov r3, #1 -> mov r3, #2

    out = bytes(d)
    check_patched(out, PATCHED_LIBBLUETOOTH_MD5, "libbluetooth.so")
    return out


def patch_kinamp(data: bytes) -> bytes:
    require(data, STOCK_KINAMP_MD5, "KinAMP")
    d = bytearray(data)
    patch = bytes.fromhex(KINAMP_PATCH_HEX)
    d[KINAMP_PATCH_OFFSET:KINAMP_PATCH_OFFSET + len(patch)] = patch
    out = bytes(d)
    check_patched(out, PATCHED_KINAMP_MD5, "KinAMP")
    return out


def patch_powerd(data: bytes) -> bytes:
    """Make powerd's boot-splash/framework-ready check always report ready.

    powerd's pbisplash check queries the Amazon framework LIPC sources
    (com.lab126.kaf frameworkStarted and com.lab126.blanket load).  With the
    framework stopped both are absent, so powerd always thinks the boot splash
    is still showing and ignores the power button (Exit -> Sleep no-ops).
    Replace the helper at 0x14888 with `mov r0, #1; bx lr` ("splash cleared").
    """
    require(data, STOCK_POWERD_MD5, "powerd")
    d = bytearray(data)
    off = 0x14888
    if bytes(d[off:off + 8]) != bytes.fromhex("90119fe50dc0a0e1"):
        raise SystemExit("powerd: unexpected bytes at 0x14888")
    d[off:off + 8] = bytes.fromhex("0100a0e31eff2fe1")  # mov r0,#1; bx lr
    out = bytes(d)
    check_patched(out, PATCHED_POWERD_MD5, "powerd")
    return out


PATCHED = {
    "audiomgrd": PATCHED_AUDIOMGRD_MD5,
    "libbluetooth.so": PATCHED_LIBBLUETOOTH_MD5,
    "KinAMP": PATCHED_KINAMP_MD5,
    "powerd": PATCHED_POWERD_MD5,
}
STOCK = {
    "audiomgrd": STOCK_AUDIOMGRD_MD5,
    "libbluetooth.so": STOCK_LIBBLUETOOTH_MD5,
    "KinAMP": STOCK_KINAMP_MD5,
    "powerd": STOCK_POWERD_MD5,
}


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--audiomgrd")
    ap.add_argument("--libbluetooth")
    ap.add_argument("--kinamp")
    ap.add_argument("--powerd")
    ap.add_argument("--outdir", default="out")
    ap.add_argument("--dry-run", action="store_true",
                    help="verify stock inputs and print expected outputs without writing")
    ap.add_argument("--verify", action="store_true",
                    help="check the supplied files are the expected patched binaries")
    args = ap.parse_args()

    jobs = [
        (args.audiomgrd, "audiomgrd", patch_audiomgrd),
        (args.libbluetooth, "libbluetooth.so", patch_libbluetooth),
        (args.kinamp, "KinAMP", patch_kinamp),
        (args.powerd, "powerd", patch_powerd),
    ]
    selected = [(src, name, fn) for src, name, fn in jobs if src]
    if not selected:
        ap.error("give at least one of --audiomgrd, --libbluetooth, --kinamp, --powerd")

    if args.verify and args.dry_run:
        ap.error("use either --verify or --dry-run, not both")

    if args.verify:
        ok = True
        for src, name, _fn in selected:
            with open(src, "rb") as f:
                got = md5(f.read())
            if got == PATCHED[name]:
                print(f"{name}: OK (patched {got})")
            elif got == STOCK[name]:
                print(f"{name}: FAIL (still stock {got})")
                ok = False
            else:
                print(f"{name}: FAIL (unrecognized md5 {got})")
                ok = False
        sys.exit(0 if ok else 1)

    if not args.dry_run:
        os.makedirs(args.outdir, exist_ok=True)

    for src, name, fn in selected:
        with open(src, "rb") as f:
            stock = f.read()
        out = fn(stock)
        if args.dry_run:
            print(f"{name}: stock {md5(stock)} -> patched {md5(out)} (dry-run, not written)")
            continue
        dst = os.path.join(args.outdir, name)
        with open(dst, "wb") as f:
            f.write(out)
        os.chmod(dst, os.stat(src).st_mode & 0o777)
        print(f"{name}: {md5(out)}  -> {dst}")


if __name__ == "__main__":
    main()
