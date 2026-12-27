# Attribution and third-party notices

This repository documents and patches a jailbroken Kindle PW5. It is a
**reference/handoff repo**, not a redistribution of complete applications or
Amazon firmware. Some files here are modified copies of code from other
projects; those files remain under their upstream licenses and copyrights.
Full license texts for the main code-bearing dependencies are in
[`LICENSES/`](LICENSES/).

If you fork or redistribute this repo (or binaries built from it), keep this
file and the `LICENSES/` directory, preserve any upstream notices in the files
you modify, and comply with the licenses below.

## KinAMP — GPL-3.0

- **Project:** KinAMP ("Music player for Kindle"), by `kbarni`
- **Upstream:** https://github.com/kbarni/KinAMP
- **License:** GNU General Public License v3.0 (SPDX: `GPL-3.0`; upstream says
  GPLv3 or later) — see [`LICENSES/GPL-3.0.txt`](LICENSES/GPL-3.0.txt) and
  the upstream `LICENSE` / `README.md`.
- **Files in this repo derived from or part of KinAMP:**
  - `device/mnt/us/koreader/plugins/kinamp.koplugin/` — modified copy of the
    KinAMP KOReader plugin (Navidrome browser, Bluetooth switching/keepalive
    fixes, etc.; see `docs/05-bluetooth-picker.md`, `docs/09-navidrome.md`).
  - `navidrome/` — working copies of the modified plugin modules
    (`kinamp_backend.lua`, `kinamp_bt.lua`, `kinamp_player.lua`,
    `kinamp_navidrome*.lua`, `main.lua`) plus the repo's mock UI test.
  - `device/mnt/us/documents/kinamp.sh` — KinAMP booklet launcher wrapper,
    modified to stop/start KOReader and start X on demand.
  - `device/mnt/us/KinAMP/startkinamp.sh` — KinAMP's launcher script
    (reference copy).
  - `patches/kinamp_bt_snippet.S` and the KinAMP patch in
    `tools/patch_binaries.py` — a patch for the KinAMP binary; the upstream
    KinAMP source is at the URL above.
  - `device/mnt/us/KinAMP/bt_menu.lua` / `bt_menu.sh` — additional Bluetooth
    picker written for this repo alongside the KinAMP plugin.
- **Binaries:** the `KinAMP` / `KinAMP-minimal` binaries are **not** included in
  this repo. If you redistribute a patched KinAMP binary, GPL-3.0 requires you
  to provide the corresponding source (including your modifications) and the
  license text.
- **KinAMP dependencies mentioned in docs:** `miniaudio`
  (https://github.com/mackron/miniaudio), `openlipc` (in the KinAMP repo),
  GStreamer/GTK2 on the device. They are not bundled as source in this repo.

## KOReader — AGPL-3.0

- **Project:** KOReader ebook reader, by KOReader contributors
- **Upstream:** https://github.com/koreader/koreader
- **License:** GNU Affero General Public License v3.0 (SPDX: `AGPL-3.0`) — see
  [`LICENSES/AGPL-3.0.txt`](LICENSES/AGPL-3.0.txt).
- **Files in this repo derived from or modifying KOReader:**
  - `device/mnt/us/koreader/koreader.sh` and
    `device/mnt/us/koreader/koreader.sh.bak-fastboot` — modified KOReader
    launcher script.
  - `device/mnt/us/koreader/patches/2-kindle-*.lua` — KOReader patches for
    History-as-Home, Quick settings, sysfs frontlight and Exit poweroff/reboot.
  - `device/mnt/us/koreader/frontend/ui/elements/filemanager_menu_order.lua`
    and `reader_menu_order.lua` — copies of KOReader menu-order files with
    edits.
  - `device/mnt/us/koreader/plugins/kinamp.koplugin/` and `navidrome/` — run
    inside KOReader and use its APIs (also KinAMP-derived; see above).
  - `device/mnt/us/koreader/settings.reader.lua` and
    `settings/gestures.lua` — configuration data (not KOReader code), included
    for reproducibility.
- KOReader itself and its bundled binaries/libraries (dropbear, FBInk, LuaJIT,
  libopenlipclua, etc.) are **not** redistributed in this repo. Follow the
  upstream notices and AGPL-3.0 source-availability obligations if you convey
  modified KOReader files.

## Chromium — BSD-3-Clause

- **Project:** Chromium, by The Chromium Authors
- **Upstream:** https://chromium.googlesource.com/chromium/src/ (mirror:
  https://github.com/chromium/chromium)
- **License:** BSD 3-Clause — see
  [`LICENSES/Chromium-BSD-3-Clause.txt`](LICENSES/Chromium-BSD-3-Clause.txt).
- **File in this repo:** `browser112/chromium-112-kindle-y8.patch` — a small
  patch against Chromium `112.0.5615.49`
  (`ui/base/x/x11_util.cc`) adding 8-bit StaticGray/Y8 Skia output for the
  Kindle panel. It is derived from Chromium source and carries Chromium's
  BSD-3-Clause terms.
- **Not redistributed:** the Chromium binary, Ubuntu 18.04 armhf chroot, and
  Ubuntu packages are installed separately on the device
  (`/var/local/browser112`). Chromium includes many third-party components;
  see Chromium's `LICENSE` and the package copyright files
  (`/usr/share/doc/.../copyright`) inside your own chroot. The binary patch
  offset documented in `browser112/README.md` applies to a binary you install
  yourself.

## Amazon Kindle firmware and proprietary components

- Kindle PW5 firmware, `powerd`, `audiomgrd`, `libbluetooth.so`, `acsbtfd`,
  `btmanagerd`, `wmt_service`, and stock Kindle components (Xorg/awesome/
  blanket/lxinit/pillow/LIPC services, etc.) are proprietary or vendor-supplied
  software. All rights remain with Amazon and the respective owners.
- **No firmware or stock binaries are distributed in this repo.** The repo
  contains MD5 checksums, byte offsets, patch recipes and documentation that
  operate on binaries dumped from your own device (`tools/patch_binaries.py`).
  Keep stock backups on your device as described in
  `docs/07-verification-and-recovery.md`.
- A few stock/edited configuration or notice snippets are included as
  reference copies because they are part of the documented setup:
  `device/etc/upstart/*`, `device/etc/profile`,
  `device/var/local/koreader-ux-backup/motd.bak`,
  `device/mnt/us/KinAMP/.kinamp.conf`, etc. They remain subject to their
  original owners' terms; replace or remove them if you do not need them.
- `device/etc/upstart/jobman_recovery.conf.disabled` is a disabled
  configuration snippet for the third-party Jobman Kindle recovery helper
  (its binary is not included).

## Runtime components not included in this repo

These run on the Kindle or the build host but are not part of this repository;
consult their own licenses/notices:

| Component | Role | Upstream / notices |
|---|---|---|
| KOReader + bundled dropbear, FBInk, LuaJIT, libopenlipclua | reader, SSH, framebuffer, Lua runtime | KOReader repo / installed `/mnt/us/koreader` files |
| KinAMP / KinAMP-minimal | music player daemon/GUI | https://github.com/kbarni/KinAMP (GPL-3.0) |
| Chromium 112 (Ubuntu 18.04 armhf package) | browser in chroot | Chromium `LICENSE`; package copyright files inside `/var/local/browser112` |
| Xorg, awesome, blanket, lxinit, matchbox-keyboard, GTK2/Pango/Cairo, fontconfig/freetype | X session, WM, on-screen keyboard, GUI toolkit | Kindle firmware and Ubuntu chroot package notices |
| Navidrome | separate music server (Subsonic API) | https://github.com/navidrome/navidrome (not bundled) |

## This repository's original content

The original documentation, configuration scripts, `browser112/` launchers,
`bt_menu`, diagnostic tools and patch notes authored for this repo are licensed
under the **GNU General Public License v3.0 or later** (SPDX:
`GPL-3.0-or-later`) — see the root [`LICENSE`](LICENSE) file.

Third-party-derived files keep their own upstream licenses (see above):
KinAMP-derived files are GPL-3.0-or-later, KOReader-derived files are AGPL-3.0,
and the Chromium patch is BSD-3-Clause. The root GPL-3.0-or-later license does
not override those terms; when combining them, follow both licenses' terms
(GPLv3 §13 permits combining with AGPLv3 works). Keep `ATTRIBUTION.md` and
`LICENSES/` with any fork.

No warranty is provided; modifying a Kindle rootfs and flashing binaries can
brick the device or void warranties. Test on a recoverable device and keep the
stock backups listed in `docs/07-verification-and-recovery.md`.
