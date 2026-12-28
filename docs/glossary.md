# Glossary

**In plain English:** Quick one-line definitions for the apps, e-ink terms, system services and patching jargon used in the docs. Use it when a term in another document is unfamiliar.

**Risk:** low — reference definitions only.

## In this file
- **Apps and services** — KOReader, KinAMP, Navidrome and related terms
- **Display, X and browser** — Xorg, blanket, e-ink modes, waveform and cleanup terms
- **System and storage** — upstart, LIPC, powerd, zram, rootfs and storage terms
- **Patching and development** — MD5, offsets, patches and chroot

## Apps and services

- **KOReader** — the ebook reader application installed at `/mnt/us/koreader`; the device boots into it.
- **KinAMP** — the Kindle music-player GUI launched on demand from KOReader.
- **KinAMP-minimal** — the headless playback daemon that KinAMP hands off to for music and streaming.
- **Navidrome** — a self-hosted music server exposing the Subsonic API; this repo adds a browser/player for it in KOReader/KinAMP.
- **Subsonic API** — the HTTP music API (endpoints under `/rest/<method>.view`) used to talk to Navidrome.

## Display, X and browser

- **X / Xorg** — the X window server; on this device it runs only on demand for KinAMP and Chromium.
- **blanket** — Amazon's window/layer helper that provides the white background and splash/screensaver windows under X.
- **awesome** — the Kindle window manager; it only manages windows whose title uses the `L:` lab126 layer convention.
- **matchbox-keyboard** — the small on-screen touch keyboard used by the browser.
- **Y8** — the panel's 8-bit `StaticGray` framebuffer/Xorg visual format.
- **Chromium 112** — the source-built armhf Chromium browser in the Ubuntu 18.04 chroot with the Y8 patch.
- **`eink_tune`** — the `LD_PRELOAD` shim that fixes hwtcon update flags and applies the browser's waveform/cleanup policy.
- **hwtcon / `hwtcon_v2`** — the MediaTek e-ink controller driver that accepts `MXCFB_SEND_UPDATE_MTK` ioctls and drives the panel.
- **waveform** — the set of LUT phases that moves e-ink pigment for a refresh; vendor data lives in the active `400_B158...` blob.
- **A2** — fastest 1-bit partial refresh mode (used for large browser updates).
- **AUTO** — partial grayscale refresh mode (used for small UI and periodic cleanup).
- **DU** — direct-update partial grayscale mode, faster than GC16 but slower than A2.
- **GC16** — full grayscale refresh waveform used to clear ghosting/residual charge.
- **waveform profile** — a modified copy of the vendor waveform blob with adjusted frame counts for browser or KOReader use.
- **ghosting / retention / burn-in** — temporary residual image left on e-ink after partial refreshes; cleared by GC16 passes.

## System and storage

- **upstart** — the init/job system (`/etc/upstart/*.conf`, controlled with `/sbin/start`, `/sbin/stop`, `initctl`).
- **LIPC** — Amazon's local inter-process property/message bus used by `powerd`, `btfd`, `blanket`, etc.
- **`powerd`** — Amazon's power/suspend daemon; patched here so the power button works with the framework stopped.
- **`pbisplash`** — the `powerd` boot-splash check that otherwise ignores the power button when Amazon's framework is absent.
- **dropbear** — the small SSH server bundled with KOReader, started early on port 22.
- **rootfs** — the system filesystem (`/etc`, `/usr`, ...); normally read-only until `mntroot rw`. This unit's persistent-writable `system.conf` remount is a **debug-only** convenience (see `docs/01-fast-boot-and-ssh.md` section 1.2.4); normal installs keep stock read-only rootfs.
- **`mntroot rw`** — remounts the rootfs read-write for edits; reverts on reboot unless changed again.
- **zram** — compressed swap stored in RAM (`/dev/zram0`, 512 MiB here).
- **swap** — virtual memory; this device uses zram only by default (optional disk swap on `/mnt/base-us`).
- **fsp / FUSE** — the user-store filesystem layer mounted at `/mnt/us`; FAT-like and not usable for `swapon`.
- **VFAT / `/mnt/base-us`** — the raw user-storage partition; direct swap files work there on this kernel.

## Patching and development

- **MD5** — checksum used to verify stock/patched binaries before and after patching.
- **binary patch** — an in-place byte/instruction change in a firmware binary, automated by `tools/patch_binaries.py`.
- **offset** — byte location in a binary where a patch is applied.
- **build ID / firmware version** — the Kindle software version this repo targets (`5.17.1.0.3`, malbec/juno).
- **chroot** — the Ubuntu 18.04 armhf filesystem image at `/mnt/us/browser112.img` mounted at `/var/local/browser112`.
