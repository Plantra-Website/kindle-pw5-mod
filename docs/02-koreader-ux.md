# 02 — KOReader UX: Kindle-like Home, Quick settings, settings/gestures

**In plain English:** KOReader is themed to feel more like the stock Kindle: History doubles as Home, a top-right tap opens a Quick settings shade, and the frontlight, poweroff and reboot fixes live in small user patches.

**Risk:** low — changes KOReader patch and settings files only; no system binaries.

## In this document
- **2.1** What changed in KOReader — overview
- **2.2** How the patches work — Home, Quick settings, frontlight, poweroff/reboot
- **2.3** Settings and gestures — reader settings and top-right Quick settings tap
- **2.4** Reference — history cleanup, menu-order notes and plugin note

## 2.1 What changed in KOReader

KOReader version: `v2026.07.1` (upgraded from `v2024.11-227-g9f61c230a_2025-03-09`
on 2026-12-26 per `/mnt/us/koreader/version.log`; the `1-kindle-*`/`2-kindle-*`
patches were kept), installed at `/mnt/us/koreader`. User patches live in
`/mnt/us/koreader/patches/` (copies in `device/mnt/us/koreader/patches/`).
Remove or rename a `.lua` file there to disable it.

The frontlight, poweroff and sleep patches are described in
`docs/03-frontlight-poweroff.md` sections 3.2–3.3 and
`docs/10-sleep-and-powerd.md` section 10.2.

## 2.2 How the patches work

### 2.2.1 `2-kindle-home.lua` — History as Home

The patch deliberately does **not** require `apps/reader/readerui` at boot
(that loaded the whole reader stack even for a History/FileManager start). It
patches FileManager/FileManagerHistory at boot and wraps
`FileManager:showFiles()`; when ReaderUI is loaded later and FileManager is
reopened after closing a book, History/Home is shown again.

When `settings.reader.lua` has `start_with = "history"`:

- History grid is presented as **Home / Recently read** (title override in
  `FileManagerHistory:getBookListTitle`).
- Opening/closing a book returns to Home (History) instead of the folder browser
  (`ReaderUI:showFileManager` → `history:onShowHist()`).
- The house/home button in the file browser opens Home: overrides both
  `FileManager:goHome` and (for KOReader 2026.07+) `FileManager:onHome`;
  KOReader 2026.07's house button calls `onHome()` → `file_chooser:goHome()`,
  which otherwise bypasses `goHome()` and drops you in the home folder. From
  the History/Home screen, `X`/back shows the folder browser.
- Missing/deleted history entries are hidden from Home: `isItemMatch` skips
  entries whose file no longer exists (so stale entries can't keep showing a
  cached CoverBrowser thumbnail) and filters non-book extensions: `sh bak log
  png jpg jpeg gif html htm css js json lua conf tar gz tgz zip xz bz2 zst 7z
  rar` (`.txt` is still allowed). Before this, opening `kinamp.sh` could leave
  it in the grid, and a moved `.tar` backup left a deleted entry with its old
  cached cover (which happened to be the KinAMP mark from inside the KOReader
  backup archive).

### 2.2.2 `2-kindle-quick-settings.lua` — Kindle-style Quick settings shade

Replaces the stock frontlight dialog by overriding `Device.showLightDialog`.
The patch file is now a tiny lazy loader: it loads the full widget implementation
(`kindle-quicksettings-impl.lua`) only on the first call, avoiding ~27 widget
module requires during boot. If loading fails it shows an InfoMessage instead of
throwing a Lua error.

Panel contents (based on KOReader's `frontlightwidget.lua` v2024.11):

- Brightness slider (frontlight) and warmth slider (natural light), only
  shown when the device supports them.
- One-tap quick toggles: **Wi-Fi** (On/Off via `NetworkMgr`), **Night: On/Off**
  (`ToggleNightMode` event), **Refresh screen** (full e-ink refresh).
- Status line with clock and battery.
- Tap outside the panel closes it; tapping the progress bar adjusts brightness.
- Because every "show frontlight dialog" request is routed through
  `Device.showLightDialog`, the menu item, gesture action
  (`show_frontlight_dialog`) and dispatcher all open this panel.

### 2.2.3 `1-kindle-frontlight-sysfs.lua`

Early-priority patch loaded before `require("device")`; see
`docs/03-frontlight-poweroff.md` section 3.2.

### 2.2.4 `2-kindle-exit-reboot.lua`

See `docs/03-frontlight-poweroff.md` section 3.3.

## 2.3 Settings and gestures

### 2.3.1 `settings.reader.lua`

Exact file in `device/mnt/us/koreader/settings.reader.lua` (`device_id` redacted
in the repo copy). Relevant changes from the stock/earlier config:

| Key | Value | Why |
|---|---|---|
| `start_with` | `"history"` | History grid is Home (see `2-kindle-home.lua`) |
| `home_dir` | `"/mnt/us/documents/home"` | Home folder for the file browser |
| `collate` | `"access"` | Recently accessed first |
| `history_filter` | `"all"` | Show books in Home |
| `flash_ui` | `false` | Less e-ink flashing on UI updates |
| `full_refresh_count` | `12` | Full refresh cadence |
| `refresh_on_pages_with_images` | `false` | Avoid unnecessary full refresh in books |
| `filemanagermenu_tab_index` | `4` | Open on the expected file browser tab |
| `footer.all_at_once` | `true` | Footer drawn in one go |
| `footer.progress_style_thin` | `true` | Thin progress bar |
| `footer.book_time_to_read` / `pages_left` | `false` | Cleaner footer |
| `footer.order` | off, page_progress, percentage, chapter_time_to_read, time, battery | Custom footer order |
| `cre_header_*` (author/battery/chapter/clock/page/title) | `0` | Hide CRE running headers |
| `auto_suspend_timeout_seconds` | `600` | Auto-suspend after 10 minutes idle. Requires the patched `powerd` (see `docs/10-sleep-and-powerd.md` section 10.2); Exit → Sleep uses the same verified suspend path. |
| `screensaver_type` | `"readingprogress"` | Sensible sleep screen |
| `SSH_autostart` / `SSH_port` | `false` / `3333` | KOReader's SSH plugin off; our dropbear is on 22 |
| `plugins_disabled` | `calibre`, `cloudstorage`, `exporter`, `hello`, `japanese`, `newsdownloader`, `opds`, `qrclipboard`, `vocabbuilder`, `wallabag` | Unused stock plugins trimmed from boot to save ~0.5–1 s of Lua/network module load; re-enable per-plugin in Plugin management or remove its entry |

The resulting reader footer is a thin bar with page progress, percentage, time
and battery.

### 2.3.2 `settings/gestures.lua`

Top-right corner tap opens Quick settings in both reader and file manager:

```lua
gesture_fm = {
    tap_top_right_corner = { show_frontlight_dialog = true, },
},
gesture_reader = {
    tap_top_right_corner = { show_frontlight_dialog = true, },
}
```

(The stock reader binding on top-right was `toggle_bookmark`; left-bottom
corner toggle frontlight was kept.)

## 2.4 Reference: history cleanup, menu order and plugin note

### 2.4.1 History and folder cleanup

- KOReader's `history.lua` was cleaned to 14 real books (stale entries for
  `kTerm.sh`, `KOReader.sh`, install scripts, etc. removed). The file is
  personal reading data, so it is not copied into this repo; backup of the old
  file: `/var/local/koreader-ux-backup/history.lua` and
  `/var/local/koreader-ux-backup/settings/`.
- Stale `documents/*.sdr` folders created by opening scripts (`kTerm.sdr`,
  `KOReader.sh.sdr`) were moved out of `/mnt/us/documents/` to
  `/var/local/koreader-ux-backup/documents-sdr/`.
- `2-kindle-home.lua` also filters non-book extensions in the Home grid going
  forward, so a script opened from the browser does not clutter Home.

### 2.4.2 Note on kTerm / menu order

Earlier experiments added `"terminal"` to the top of the Tools menu in
`/mnt/us/koreader/frontend/ui/elements/filemanager_menu_order.lua` and
`reader_menu_order.lua` (copies in `device/.../frontend/ui/elements/`). kTerm is
not used in the final workflow; those edits are harmless but can be reverted if
you want the stock Tools menu order.

The base KOReader plugin `/mnt/us/koreader/plugins/kinamp.koplugin/` (floating
background KinAMP player / Bluetooth submenu) pre-existed; its Navidrome
additions and related modifications are documented in
`docs/09-navidrome.md` sections 9.1 and 9.2.1. Its `main.lua` now lazy-loads
`kinamp_player` (widget stack) and `kinamp_backend` on first use, and only
closes an already-loaded Bluetooth handle on exit, so an unused KinAMP install
adds minimal startup cost while Dispatcher action registration and menu entries
remain available.
