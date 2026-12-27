#!/usr/bin/env python3
"""Rebuild the three patched Kindle PW5 (malbec, FW 5.17.1.0.3) binaries.

This script patches *stock* copies of the binaries dumped from the Kindle and
writes patched output files.  It verifies both the stock and the final md5 so
a different firmware/binary is refused instead of silently corrupted.

Usage:
    python3 tools/patch_binaries.py \
        --audiomgrd /path/to/stock/audiomgrd \
        --libbluetooth /path/to/stock/libbluetooth.so \
        --kinamp /path/to/stock/KinAMP \
        --outdir out/

The resulting files are what belong on the device at:
    out/audiomgrd       -> /usr/bin/audiomgrd
    out/libbluetooth.so -> /usr/lib/libbluetooth.so
    out/KinAMP          -> /mnt/us/KinAMP/KinAMP
(remember to keep stock backups on the device!)
"""
import argparse
import hashlib
import os
import sys

STOCK_AUDIOMGRD_MD5 = "749d1f61e6ec7359b756b9eac5b4740c"
PATCHED_AUDIOMGRD_MD5 = "3255f775a1c65a9b1f9e151a81d1a3b0"

STOCK_LIBBLUETOOTH_MD5 = "5607a4b1e0bb44ce22f0bfa17a6d17db"
PATCHED_LIBBLUETOOTH_MD5 = "57a97331bccddd3f78bc35408207c492"

STOCK_KINAMP_MD5 = "9b5a05bf72a038882a7dfb7cf9fb07bd"
PATCHED_KINAMP_MD5 = "f4b815242d3765537d020550dd70ffcb"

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

    # 1) SBC channel mode -> 2 (Stereo) in the codec-config handler.
    off = 0xDE770
    if bytes(d[off:off + 4]) != bytes.fromhex("0a20dae5"):
        raise SystemExit("libbluetooth.so: unexpected bytes at 0xde770")
    d[off:off + 4] = bytes.fromhex("0220a0e3")  # ldrb r2,[r10,#0xa] -> mov r2,#2

    # 2) ***The stereo fix***: btif_a2dp_setup_codec hardcodes num_channel=1.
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


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--audiomgrd")
    ap.add_argument("--libbluetooth")
    ap.add_argument("--kinamp")
    ap.add_argument("--outdir", default="out")
    args = ap.parse_args()

    if not any((args.audiomgrd, args.libbluetooth, args.kinamp)):
        ap.error("give at least one of --audiomgrd, --libbluetooth, --kinamp")

    os.makedirs(args.outdir, exist_ok=True)
    jobs = [
        (args.audiomgrd, "audiomgrd", patch_audiomgrd),
        (args.libbluetooth, "libbluetooth.so", patch_libbluetooth),
        (args.kinamp, "KinAMP", patch_kinamp),
    ]
    for src, name, fn in jobs:
        if not src:
            continue
        with open(src, "rb") as f:
            stock = f.read()
        out = fn(stock)
        dst = os.path.join(args.outdir, name)
        with open(dst, "wb") as f:
            f.write(out)
        os.chmod(dst, os.stat(src).st_mode & 0o777)
        print(f"{name}: {md5(out)}  -> {dst}")


if __name__ == "__main__":
    main()
