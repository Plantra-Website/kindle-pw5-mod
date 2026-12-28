# 02 — KOReader UX: Kindle-like Home, Quick settings, settings/gestures

KOReader version: `v2026.07.1` (upgraded from `v2024.11-227-g9f61c230a_2025-03-09`
on 2026-12-26 per `/mnt/us/koreader/version.log`; the `2-kindle-*` patches were
kept), installed at `/mnt/us/koreader`. User patches live in
`/mnt/us/koreader/patches/` (copies in `device/mnt/us/koreader/patches/`).
Remove or rename a `.lua` file there to disable it.

The frontlight, poweroff and sleep patches are described in
`docs/03-frontlight-poweroff.md` and `docs/10-sleep-and-powerd.md`.

## Patches

### `2-kindle-home.lua` — History as Home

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

### `2-kindle-quick-settings.lua` — Kindle-style Quick settings shade

Replaces the stock frontlight dialog by overriding:

```lua
Device.showLightDialog = function(self)
    UIManager:show(QuickSettings:new{})
end
```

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

### `2-kindle-frontlight-sysfs.lua`

See `docs/03-frontlight-poweroff.md`.

### `2-kindle-exit-reboot.lua`

See `docs/03-frontlight-poweroff.md`.

## `settings.reader.lua`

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
| `auto_suspend_timeout_seconds` | `600` | Auto-suspend after 10 minutes idle. Requires the patched `powerd` (see `docs/10-sleep-and-powerd.md`); Exit → Sleep uses the same verified suspend path. |
| `screensaver_type` | `"readingprogress"` | Sensible sleep screen |
| `SSH_autostart` / `SSH_port` | `false` / `3333` | KOReader's SSH plugin off; our dropbear is on 22 |

The resulting reader footer is a thin bar with page progress, percentage, time
and battery.

## `settings/gestures.lua`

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

## History and folder cleanup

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

## Note on kTerm / menu order

Earlier experiments added `"terminal"` to the top of the Tools menu in
`/mnt/us/koreader/frontend/ui/elements/filemanager_menu_order.lua` and
`reader_menu_order.lua` (copies in `device/.../frontend/ui/elements/`). kTerm is
not used in the final workflow; those edits are harmless but can be reverted if
you want the stock Tools menu order.

The base KOReader plugin `/mnt/us/koreader/plugins/kinamp.koplugin/` (floating
background KinAMP player / Bluetooth submenu) pre-existed; its Navidrome
additions and related modifications are documented in
`docs/09-navidrome.md`.
