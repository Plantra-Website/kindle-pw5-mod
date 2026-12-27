# 11 — Memory, zram swap and Chromium headroom

The Kindle PW5 has 512 MB of physical RAM (`MemTotal` ≈ 485,604 kB usable) and
no disk swap. Chromium + Xorg + matchbox-keyboard need more headroom than the
stock configuration leaves, so this mod creates a **512 MiB compressed RAM swap
device (`/dev/zram0`)** in the early boot hook.

## Current configuration (verified on the device)

| Item | Value |
|---|---|
| Swap device | `/dev/zram0` (the only entry in `/proc/swaps`) |
| Swap size | `536870912` bytes = 512 MiB (`/proc/swaps` shows `524284` kB) |
| Swap priority | `-1` (kernel default) |
| zram compression | `lzo` (`/sys/block/zram0/comp_algorithm` shows `[lzo] deflate`) |
| `vm.swappiness` | `60` (kernel default; not changed by this mod) |
| Disk swap | none |

Why not a file on `/mnt/us` or `/mnt/base-us`?
- `/proc/mounts` on the device shows the layers directly:
  `/dev/loop/0 /mnt/base-us vfat rw,noexec,...` and
  `fsp /mnt/us fuse.fsp ...` (`fsp` takes `/mnt/base-us` as its source).
  `/mnt/base-us` is therefore still a FAT/VFAT user partition, not a
  swap-capable Linux filesystem. Linux cannot `swapon` a swap file on VFAT/FAT
  (no sparse-file/swapfile activation support; `swapon` returns `EINVAL`), so
  bypassing FUSE by writing directly into `/mnt/base-us` does not fix it.
  `stat -f /mnt/base-us` also reports `Type: msdos`.
- Writing directly to `/mnt/base-us` also bypasses `fsp`, which is best avoided
  for normal files because it can break coherency/permissions expectations.
- A loop device backed by a file on `/mnt/base-us` (`losetup` + `mkswap` +
  `swapon /dev/loopN`) is theoretically possible, but a terrible swap target:
  every swapped page hits eMMC/flash through VFAT and the loop layer (slow,
  high CPU/write amplification, flash wear), and swap-on-loop under memory
  pressure risks deadlocks. Do not use the 25 GB user partition as pseudo-swap;
  keep it for books/files.
- `/dev/root` (ext3) has only ~16 MB free and `/var/local` ~47 MB free on this
  unit (97% / 95% full). A rootfs swap file would consume flash, risk wearing
  the eMMC, and still be far smaller than zram. Repartitioning eMMC for a real
  swap partition would destroy/resize the user partition and is not worth it.
  zram is the only practical swap on this device.

zram is **compressed swap stored in RAM**, not a reservation: a 512 MiB
`disksize` means the kernel can expose up to 512 MiB of uncompressed swap
pages, but RAM is only consumed as pages are actually swapped in and compressed
(currently `/proc/swaps` shows 0 kB used; `mm_stat` shows only a tiny initial
metadata page). Making `disksize` larger does not immediately use RAM, but as
anonymous pages get compressed into zram they compete with the live working
set and can increase latency/CPU load if the device is thrashing.

## Where it is configured

`/etc/upstart/koreader.conf` (mirrored in `device/etc/upstart/koreader.conf`)
runs as an upstart `task` very early in boot, before the Amazon framework and
before KOReader:

```sh
start on mounted_userstore and started powerd and loaded_touch and display_ready
task
script
    # Enlarge compressed RAM swap for Chromium 112
    swapoff /dev/zram0 2>/dev/null; echo 1 > /sys/block/zram0/reset 2>/dev/null; echo 536870912 > /sys/block/zram0/disksize 2>/dev/null; mkswap /dev/zram0 >/dev/null 2>&1; swapon /dev/zram0 2>/dev/null
    # ... iptables, dropbear loop, RAM saver loop, koreader.sh ...
end script
```

Line-by-line:

| Command | Purpose |
|---|---|
| `swapoff /dev/zram0 2>/dev/null` | Detach any existing swap (safe at boot). |
| `echo 1 > /sys/block/zram0/reset` | Reset the zram device; required before changing `disksize`. |
| `echo 536870912 > /sys/block/zram0/disksize` | Set the uncompressed capacity to 512 MiB. |
| `mkswap /dev/zram0` | Write a fresh swap signature. |
| `swapon /dev/zram0` | Activate the swap device. |

The block is idempotent at boot and runs before the framework/bloat is stopped
and before `reader.lua` starts, so swap is ready when Chromium launches.

## Inspecting / verifying

```sh
cat /proc/swaps
cat /sys/block/zram0/disksize
cat /sys/block/zram0/comp_algorithm
cat /sys/block/zram0/mm_stat
cat /proc/sys/vm/swappiness
grep -E 'MemTotal|MemFree|MemAvailable|SwapTotal|SwapFree' /proc/meminfo
free -m
```

Expected after boot:

```
Filename        Type      Size    Used  Priority
/dev/zram0      partition 524284  0     -1
536870912
[lzo] deflate
```

`mm_stat` columns are: original data size, compressed data size, memory used
total, ... (7 numbers). If swap is used, `compr_data_size` is the RAM consumed
by compressed pages; first and second numbers let you see the compression
ratio.

## Resizing zram (e.g. 1 GiB for bigger browser sessions)

Edit the single `disksize` line in `/etc/upstart/koreader.conf`, keeping the
surrounding reset/mkswap/swapon sequence:

```sh
# 1 GiB = 1073741824 bytes
echo 1073741824 > /sys/block/zram0/disksize 2>/dev/null
```

Then `sync` and `reboot` (or restart the early hook) and verify with
`/proc/swaps` and `free -m`.

To apply a new size live **only when memory is free and no browser is
running** (e.g. from SSH on the running device):

```sh
swapoff /dev/zram0 && \
  echo 1 > /sys/block/zram0/reset && \
  echo 1073741824 > /sys/block/zram0/disksize && \
  mkswap /dev/zram0 && \
  swapon /dev/zram0
```

Warnings:

- `swapoff` must pull every swapped page back into real RAM. If Chromium/X is
  running and memory is tight, `swapoff` can stall, OOM-kill apps or hang the
  device. Resize at boot or with KOReader idle, or just reboot.
- A huge zram disksize does not make RAM free; it only allows more compressed
  swap to accumulate. Watch `MemAvailable`, `SwapFree` and responsiveness.
- `swappiness` is 60. Raising it (`echo 100 > /proc/sys/vm/swappiness`) pushes
  more anonymous pages into zram (helps with big idle Chromium tabs, may add
  latency); lowering it keeps pages in real RAM. It is not persisted by this
  mod — add an init command if you want a different value consistently.
- To disable the zram setup from this hook, remove/comment the zram line in
  `/etc/upstart/koreader.conf`, `sync`, reboot, and confirm `/proc/swaps` is
  empty (or contains only whatever stock firmware configured).

## Chromium-specific memory settings

`browser112/chrome112.sh` reduces memory pressure independently of zram:

- `--disable-dev-shm-usage` — avoids the small `/dev/shm` tmpfs.
- `--renderer-process-limit=1`, `--no-zygote`, `--no-sandbox` — avoids
  spawning many renderer/zygote processes on a 512 MB device.
- `--js-flags='--max-old-space-size=128'` — caps the V8 heap.
- `--disable-gpu` / `--disable-gpu-compositing` — software rendering for the
  8-bit Y8 Xorg visual.
- `--user-data-dir=/root/chrome-profile` inside the chroot (on `/var/local`),
  with downloads symlinked to `/mnt/us/documents/Downloads`.

If Chromium gets killed or freezes while loading heavy pages: check
`free -m`, `/proc/swaps`, `dmesg`/`/var/log/messages` for OOM, then consider
increasing zram to 1 GiB and/or reducing open tabs. There is no disk-backed
swap recommendation for this device.
