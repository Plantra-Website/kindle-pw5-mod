# 09 — Navidrome (Subsonic) streaming in KOReader/KinAMP

**In plain English:** Adds a Navidrome/Subsonic browser to KOReader and KinAMP so the Kindle can browse and stream a personal music library over Wi-Fi through the existing stereo Bluetooth player.

**Risk:** low — adds user-space plugin files and a device-local config; no system binaries or rootfs changes.

## In this document
- **9.1** What this does — entry points and features
- **9.2** How it works — architecture, files, config and server notes
- **9.3** Testing and verification — what was checked
- **9.4** Reference — implementation pitfalls

## 9.1 What this does

Added after the main mod work: a Navidrome browser in the existing
`kinamp.koplugin`, so the Kindle can browse and stream the user's Navidrome
library over Wi-Fi into the KinAMP-minimal player and out through Bluetooth
stereo.

### 9.1.1 What you get

Two ways to open it from KOReader:

1. **KOReader menu → Tools → Navidrome music**
2. **KinAMP Player → left title-bar menu → Navidrome library**

The browser has:

- **Albums** — Newest, Recently played, Most played, A to Z (100 per page,
  with "Load more…")
- **Random songs** — 50 random tracks
- **Playlists** — list playlists, then tracks
- **Search** — searches songs and albums (`search3`)
- **Settings** — URL, username, password, stream format (`mp3` or `raw`),
  bitrate; "Save & test" pings the server and follows redirects to resolve the
  canonical base URL

Tap **▶ Play all** or any track: the whole album/playlist/search result list
becomes the KinAMP queue (each entry is its Navidrome `/rest/stream` URL) and
playback starts through the existing `KinAMP-minimal` daemon. Directories are
stacked: pressing back returns to the previous list. Closing the last menu
returns to KOReader.

## 9.2 How it works

Navidrome exposes the Subsonic API under `<base>/rest/<method>.view`. The plugin
uses token auth: every request sends `u=user`, `s=<random salt>`,
`t=md5(password .. salt)`, `v=1.16.1`, `c=KinAMP`, `f=json` (stream URLs omit
`f=json`).

Audio path:

```
Navidrome /rest/stream (MP3 transcode or raw FLAC)
  → KinAMP-minimal (BusyBox wget for https, or direct HTTP; miniaudio decoder)
  → mixer input → audiomgrd → UIPC → libbluetooth SBC → Bluetooth stereo
```

`KinAMP-minimal` already treats any `http://` / `https://` playlist entry as a
stream (see `music_backend.cpp` in KinAMP: `detect_input_type_helper`,
`stream_source_open`), and the existing KinAMP plugin's
`Backend.play_from_index(index, items)` writes the internal `.kinamp_playlist.m3u`
and sends `load ...` / `index N` over the command FIFO. No new player binary was
needed.

### 9.2.1 Files and config

New files in `/mnt/us/koreader/plugins/kinamp.koplugin/`:

- `kinamp_navidrome_api.lua` — config I/O, HTTP(S) client with redirect
  following, Subsonic API calls, stream URL builder, URL→metadata map writer
- `kinamp_navidrome.lua` — KOReader UI (menus, dialogs, settings)

Modified files in the same plugin (copies in `navidrome/` and
`device/mnt/us/koreader/plugins/kinamp.koplugin/`):

- `kinamp_backend.lua` — `get_status()` fills title/artist/album for remote
  stream URLs from `.kinamp_urlmeta.txt`; `saved_entry()` shows the mapped title
  instead of the raw URL when paused/stopped
- `kinamp_player.lua` — "Navidrome library" button in the player menu
- `main.lua` — "Navidrome music" entry in the KOReader Tools menu

Config files on the Kindle (not in the repo):

- `/mnt/us/KinAMP/.navidrome.conf`:

  ```
  url=https://your-navidrome-host/navidrome
  user=admin
  password=...
  format=mp3
  bitrate=256
  ```

  Stored in plain text on `/mnt/us` (vfat). The Settings dialog writes this
  file. **Do not commit it.** `format=raw` sends the original files; `mp3` with
  `bitrate` asks Navidrome to transcode (reliable over the internet and much
  less data than FLAC).

- `/mnt/us/KinAMP/.kinamp_urlmeta.txt` — tab-separated
  `url<TAB>title<TAB>artist<TAB>album` map for the current queue, written by
  the Navidrome module and read by `kinamp_backend.get_status()`.

Original KinAMP plugin backed up at:
`/var/local/koreader-ux-backup/kinamp.koplugin-orig`.

### 9.2.2 Server notes (tested against Navidrome 0.64.2)

- API version: `1.16.1`, `type=navidrome`, `openSubsonic=true`
- Endpoints used: `ping`, `getAlbumList2`, `getAlbum`, `getPlaylists`,
  `getPlaylist`, `getRandomSongs`, `search3`, `stream`
- If the configured URL redirects (for example a vanity hostname redirecting to
  a console path), `test_connection()` follows the redirect and rewrites
  `url=` to the canonical base (`https://host/path`) after "Save & test".
- `stream` with `format=mp3&maxBitRate=256` returns `audio/mpeg`; `format=raw`
  returns e.g. `audio/flac` (supported by the miniaudio decoder).
- BusyBox `wget` on this Kindle does support HTTPS with
  `--no-check-certificate`, which is what `KinAMP-minimal` uses for `https://`
  streams.

## 9.3 Testing and verification

- Headless API test with KOReader's LuaJIT on the Kindle: `ping` (Navidrome
  0.64.2), album list, album tracks, playlists, random songs, search all OK.
- Manual streaming test: generated a playlist of `/rest/stream` URLs, launched
  `startkinamp_koreader.sh --music /tmp/nav_test.m3u` with a temporary runtime
  dir; status reached `state=playing`, `pos=11` after 12 s and the log showed
  `Decoder: Stream format MP3/OGG/FLAC (miniaudio)` / `Stream Init 44100 Hz, 2
  channels`.
- UI mock test (`navidrome/test_ui_mock.lua`): drives every menu branch
  (Albums → album → Play all; Playlists → tracks; Random; Search; Settings
  save) with stubbed KOReader widgets and asserts no error notifications and
  short `mandatory` labels. Passed.
- On-device listening test still depends on Wi-Fi + connected Bluetooth
  headset.

## 9.4 Reference: implementation pitfalls

1. `for _, x in ipairs(...)` shadowed gettext `_()`, causing
   `attempt to call local '_' (a number value)` and crashing KOReader. All
   loops use `_i` now.
2. KOReader's `MenuItem` crashes in `TextWidget:_measureWithXText`
   (`width must be strictly positive`) when the `mandatory` column is wider
   than the menu. Keep `mandatory` short (duration / year / track count);
   put long artist/album names in `text`, which truncates safely.
3. Use `T(_("Playing: %1 — %2"), ...)` (KOReader template), not
   `string.format(_("Playing: %1 — %2"), ...)`; gettext `%1` templates are not
   C format strings.
4. All list callbacks are wrapped in `pcall`; any future Lua error shows a
   "Navidrome error: ..." InfoMessage instead of killing KOReader. The
   InfoMessage is also written to `/mnt/us/koreader/crash.log` as a warning.
