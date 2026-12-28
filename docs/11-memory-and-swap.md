# 11 — Memory, zram swap and Chromium headroom

**In plain English:** The device has 512 MB RAM, so an early boot hook creates a 512 MiB compressed RAM swap device to give Chromium and X more headroom. A disk-swap fallback works on this kernel but is optional and off by default.

**Risk:** low — configuration-only swap changes; resize only while the browser is closed and memory is free.

## In this document
- **11.1** What this does and current configuration — swap settings
- **11.2** Disk swap — supported locations and optional recipe
- **11.3** Configuring and resizing zram — boot hook, checks, resize
- **11.4** Reference — Chromium memory flags

## 11.1 What this does and current configuration

The Kindle PW5 has 512 MB of physical RAM (`MemTotal` ≈ 485,604 kB usable) and
no disk swap. Chromium + Xorg + matchbox-keyboard need more headroom than the
stock configuration leaves, so this mod creates a **512 MiB compressed RAM swap
device (`/dev/zram0`)** in the early boot zram job.

### 11.1.1 Current configuration (verified on the device)

| Item | Value |
|---|---|
| Swap device | `/dev/zram0` (the only entry in `/proc/swaps`) |
| Swap size | `536870912` bytes = 512 MiB (`/proc/swaps` shows `524284` kB) |
| Swap priority | `-1` (kernel default) |
| zram compression | `lzo` (`/sys/block/zram0/comp_algorithm` shows `[lzo] deflate`) |
| `vm.swappiness` | `60` (kernel default; not changed by this mod) |
| Disk swap | none by default (optional VFAT file on `/mnt/base-us` works on this kernel — see below) |

## 11.2 Disk swap: `/mnt/us` vs `/mnt/base-us` (verified)

`/proc/mounts` on the device shows the layers directly:

```
/dev/loop/0  /mnt/base-us  vfat  rw,noexec,noatime,nodiratime,...
fsp          /mnt/us       fuse.fsp  rw,nosuid,nodev,noatime,...
```

`stat -f /mnt/base-us` reports `Type: msdos` (VFAT). Despite VFAT normally
being considered non-swap-capable, **this PW5 kernel (`4.9.77-lab126`) accepts
a swap file placed directly on `/mnt/base-us`**. Verified live with a 16 MiB
test file (since removed):

- `swapon /mnt/us/swapfile` (through `fsp`/FUSE) → **fails**: `Invalid argument`
  (`swapoff` not applied; FUSE has no swapfile mapping support).
- `dd if=/dev/zero of=/mnt/base-us/swapfile bs=1M count=16` → `mkswap` rc=0 →
  `swapon /mnt/base-us/swapfile` → **rc=0**; `/proc/swaps` listed it as
  `Type: file`, `Priority: -2` (below zram's `-1`, so zram is used first).
- Loop fallback also works if direct `swapon` ever fails on another kernel:
  `losetup /dev/loop/12 <file>` + `mkswap /dev/loop/12` +
  `swapon /dev/loop/12` → rc=0 in testing (pick any free loop device under
  `/dev/loop/`). Clean up with `swapoff` and `losetup -d`.

Why it is **not enabled by default**:

- **Flash wear and speed:** every swapped page goes through eMMC + the
  `/dev/loop/0` + VFAT layers. It is far slower than zram and causes extra
  flash writes/battery use under memory pressure. Use only as an emergency
  overflow after zram, not as the primary swap.
- **FAT32 limits:** no sparse files/`fallocate`; create with `dd` and keep the
  file well under FAT32's 4 GiB single-file limit (512 MiB–1 GiB is sane).
- **Direct path only:** manage the file via `/mnt/base-us`; `/mnt/us` is the
  FUSE view and cannot be used for `swapon`. Direct writes bypass `fsp`'s
  permission layer, and the swap file will be visible in the user store.
- **VFAT permissions:** `chmod 600` is not really enforced on VFAT; this is a
  single-user root device, but be aware swap may contain memory contents.
- `/dev/root` (ext3) has only ~16 MB free and `/var/local` is ~70 MB used /
  ~853 MB free (8% used; measured 2026-12-27); a rootfs swap file is not worth
  it. Repartitioning eMMC for a dedicated swap partition would destroy/resize
  the user partition and is not recommended.

### 11.2.1 Optional `/mnt/base-us` swap file recipe

Only if zram (512 MiB, or raised to 1 GiB) still isn't enough; do it at idle:

```sh
# Create 1 GiB file directly on the VFAT mount (NOT /mnt/us)
dd if=/dev/zero of=/mnt/base-us/swapfile bs=1M count=1024
sync
mkswap /mnt/base-us/swapfile
swapon /mnt/base-us/swapfile       # default priority -2, below zram -1
cat /proc/swaps
```

Persist at boot by adding after the zram line in
`/etc/upstart/koreader.conf` (only if the file exists):

```sh
[ -f /mnt/base-us/swapfile ] && swapon /mnt/base-us/swapfile 2>/dev/null
```

Remove / disable:

```sh
swapoff /mnt/base-us/swapfile
rm -f /mnt/base-us/swapfile
sync
```

Never `swapoff` a disk swap file with Chromium running under memory pressure;
the kernel must fault all its pages back into RAM first.

zram is **compressed swap stored in RAM**, not a reservation: a 512 MiB
`disksize` means the kernel can expose up to 512 MiB of uncompressed swap
pages, but RAM is only consumed as pages are actually swapped in and compressed
(currently `/proc/swaps` shows 0 kB used; `mm_stat` shows only a tiny initial
metadata page). Making `disksize` larger does not immediately use RAM, but as
anonymous pages get compressed into zram they compete with the live working
set and can increase latency/CPU load if the device is thrashing.

## 11.3 Configuring and resizing zram

### 11.3.1 Where it is configured

`/etc/upstart/zram_setup.conf` (mirrored in
`device/etc/upstart/zram_setup.conf`) is now the single zram owner. It runs on
`devcap_ready` and creates the 512 MiB swap when `/dev/zram0` is not already
active; `koreader.conf` no longer touches zram (this removes the overlapping
128/512 MiB setup race):

```sh
# inside the patched zram_setup.conf
set +e
if ! grep -q '^/dev/zram0 ' /proc/swaps 2>/dev/null; then
    swapoff /dev/zram0 2>/dev/null
    echo 1 > /sys/block/zram0/reset 2>/dev/null
    echo 536870912 > /sys/block/zram0/disksize
    mkswap /dev/zram0
    swapon /dev/zram0
fi
```

The early KOReader hook is in `docs/01-fast-boot-and-ssh.md` section 1.3.1.

Line-by-line:

| Command | Purpose |
|---|---|
| `swapoff /dev/zram0 2>/dev/null` | Detach any existing swap (safe at boot). |
| `echo 1 > /sys/block/zram0/reset` | Reset the zram device; required before changing `disksize`. |
| `echo 536870912 > /sys/block/zram0/disksize` | Set the uncompressed capacity to 512 MiB. |
| `mkswap /dev/zram0` | Write a fresh swap signature. |
| `swapon /dev/zram0` | Activate the swap device. |

The guarded block is idempotent at boot and creates swap early; stock fallback
and KOReader both get the same 512 MiB device.

### 11.3.2 Inspecting / verifying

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

### 11.3.3 Resizing zram (e.g. 1 GiB for bigger browser sessions)

Edit the single `disksize` line in `/etc/upstart/zram_setup.conf`, keeping the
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
- To disable the zram setup, remove/comment the creation block in
  `/etc/upstart/zram_setup.conf`, `sync`, reboot, and confirm `/proc/swaps` is
  empty (or contains only whatever stock firmware configured).

## 11.4 Reference: Chromium memory settings

`browser112/chrome112.sh` reduces memory pressure independently of zram:

- `--disable-dev-shm-usage` — avoids the small `/dev/shm` tmpfs.
- `--renderer-process-limit=1`, `--no-zygote`, `--no-sandbox` — avoids
  spawning many renderer/zygote processes on a 512 MB device.
- `--js-flags='--max-old-space-size=128'` — caps the V8 heap.
- `--disable-gpu` / `--disable-gpu-compositing` — software rendering for the
  8-bit Y8 Xorg visual.
- `--user-data-dir=/root/chrome-profile` inside the chroot loop image mounted
  at `/var/local/browser112` (not rootfs `/var/local`; moving it to rootfs was
  tested and reverted), with downloads symlinked to
  `/mnt/us/documents/Downloads`.

If Chromium gets killed or freezes while loading heavy pages: check
`free -m`, `/proc/swaps`, `dmesg`/`/var/log/messages` for OOM, then consider
increasing zram to 1 GiB, reducing open tabs, and only as a last resort adding
the optional `/mnt/base-us` disk swap file above.
