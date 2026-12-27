# 06 — Real stereo Bluetooth audio (the "dual channel" fix)

Symptom before the fix: every file played in **both ears**, even a left-only or
right-only test WAV. The mixer/ring buffers looked stereo, yet the headset got
duplicated left-channel audio.

Final result: left-only WAV plays only in the left ear, right-only only in the
right ear, including on the WH-CH720N (`AA:BB:CC:DD:EE:FF`).

Audio path on this Kindle:

```
KinAMP (GUI or KinAMP-minimal)
  -> mixer input stream "Music" (/dev/shm/mstream<kinamp_pid>_*)
  -> audiomgrd / Mixer_OutputDataTrans
  -> mixer playOut ring (/dev/shm/mstream<audiomgrd_pid>_3718)
  -> UIPC PCM to btmanagerd
  -> /usr/lib/libbluetooth.so: btif_media_aa_read_feeding
  -> SBC encoder -> A2DP -> headset
```

Two separate mono assumptions had to be fixed.

## Patch 1 — `audiomgrd`: 2-channel mixer output

`/usr/bin/audiomgrd` had `Mixer_OutputDataTrans` forcing the output stream to
1 channel. At file offset `0x5edc`:

| | bytes | instruction |
|---|---|---|
| stock | `0120a0e3` | `mov r2, #1` |
| patched | `0220a0e3` | `mov r2, #2` |

- Stock md5: `749d1f61e6ec7359b756b9eac5b4740c`
- Patched md5: `3255f775a1c65a9b1f9e151a81d1a3b0`
- Backups on device: `/mnt/us/audiomgrd.orig`,
  `/var/local/koreader-ux-backup/audiomgrd.orig`; patched copy
  `/mnt/us/audiomgrd.stereo`.

After the patch the logs show 2-channel output and the mixer playOut ring has
real left/right separation, e.g.:

```
Mixer_OutputDataTrans:Audio_HAL: OutputDataTrans:r 48000 n 2 ss 2:blk 7680 max 9600
AudioMgr_Connect:AddNewStream:Add Record ... t playOut r 48000 c 2
```

And the raw UIPC buffer in `btmanagerd` (`libbluetooth` base + `0x205550` +
`0x968`) contained proper interleaved stereo for `test_left_channel.wav`:
`(-147, 0, -94, 0, -40, 0, 13, 0, 67, 0, ...)`.

## Patch 2 — `libbluetooth.so`: the actual both-ears root cause

Even with stereo UIPC input, the SBC feeding path converted it to mono and then
duplicated the left channel into both outputs. The cause is a **hardcoded 1
channel** in the local codec/PCM config built by `btif_a2dp_setup_codec` at
`0xdbf94`:

```
dbfc8: movw r3, #0xbb80        ; 48000 Hz
dbfcc: mov  r2, #5             ; format
dbfd4: strb r2, [r4, #-0x40]!
dbfdc: strh r3, [r11, #-90]    ; sampling_freq
dbfe0: mov  r2, #16
dbfe4: strb r2, [r11, #-0x56]  ; bit_per_sample
dbfe8: mov  r3, #1             ; <-- num_channel = 1 (BUG)
dbfec: strh r3, [r11, #-88]    ; stored at struct offset +4
dbff4: bl   bta_av_co_audio_set_codec
```

At file offset `0xdbfe8` the instruction is `mov r3, #1` (`0130a0e3`); patch it
to `mov r3, #2` (`0230a0e3`).

That config is forwarded by `btif_media_task_audio_feeding_init_req` (`0xdbf28`)
into the `PCM feeding` global struct at **libbluetooth base + `0x205550`**:

| field | offset | expected after fix |
|---|---|---|
| format | `+0x18` (bytes) / log only | 5 |
| sampling_freq (u16) | `+0x1c` | 48000 |
| num_channel (u16) | `+0x1e` | **2** (was 1) |
| bit_per_sample (u8) | `+0x20` | 16 |

`btif_media_aa_read_feeding` (`0xdd044`) checks the input rate against the
codec rate and, at `0xdd280`, compares the SBC channel count (from SBC params at
`F+0x3e`, 2) with the PCM feeding `num_channel` (`F+0x1e`, was 1):

- If they match -> direct `UIPC_Read` into the feed buffer at `F+0x80`
  (rate already 48 kHz, no resampling needed).
- If they differ -> conversion/upsample path: reads UIPC to `F+0x968`, calls
  `bta_av_sbc_init_up_sample(sampling_freq=48000, rate=48000, bits=16, channels=1)`
  at `0x89bcc`, which with `channels == 1` selects
  `bta_av_sbc_up_sample_16m` (`0x896d4`). That "mono to stereo" upsampler writes
  each input sample to both L and R slots with zero-stuffing, turning
  `(-147, 0, -94, 0, ...)` into `(-147, -147, 0, 0, -94, -94, 0, 0, ...)` in
  the destination buffer `F+0xb68` and the copied feed buffer `F+0x80`. Hence
  both ears heard the left channel.

With `num_channel = 2` the direct path is taken for 48 kHz; if resampling is
ever needed it selects the 16-bit stereo upsampler (`bta_av_sbc_up_sample_16s`,
`0x89528`), preserving L/R.

Offsets in the same `libbluetooth.so`:

| Function | Address |
|---|---|
| `btif_a2dp_setup_codec` | `0xdbf94` |
| `btif_media_task_audio_feeding_init_req` | `0xdbf28` |
| `btif_media_aa_read_feeding` | `0xdd044` |
| `bta_av_sbc_init_up_sample` | `0x89bcc` |
| `bta_av_sbc_up_sample` | `0x89c8c` |
| `bta_av_sbc_up_sample_16s` | `0x89528` |
| `bta_av_sbc_up_sample_16m` | `0x896d4` |
| `bta_av_sbc_up_sample_8s` | `0x89860` |
| `bta_av_sbc_up_sample_8m` | `0x89a30` |

### Optional/companion patch: force SBC Stereo mode (`0xde770`)

`libbluetooth.so` stock already defaults to Joint Stereo; during debugging the
SBC encoder was also forced to plain Stereo mode. In the codec-config handler
at `0xde770`:

| | bytes | instruction |
|---|---|---|
| stock | `0a20dae5` | `ldrb r2, [r10, #0xa]` (negotiated mode byte) |
| patched | `0220a0e3` | `mov r2, #2` (Stereo) |

This is stored as SBC mode param at `F+0x3a` = `2`. SBC channel-mode nibble
values: Mono=`0x08`, Dual=`0x04`, Stereo=`0x02`, Joint=`0x01`. The essential
stereo fix is the `0xdbfe8` `num_channel=2` patch; `0xde770` just pins the
encoder to plain Stereo. Both are included in the final `libbluetooth.so`.

Final SBC params at `F+0x38` (`libbluetooth` base + `0x205588`) after fix:

| offset | field | value |
|---|---|---|
| `+0` | rate code | `3` (48 kHz) |
| `+2` | mode | `2` (Stereo, from patch) |
| `+4` | subbands | `8` |
| `+6` | channels | `2` |
| `+8` | blocks | `16` |

## Final libbluetooth.so hashes

- Stock md5: `5607a4b1e0bb44ce22f0bfa17a6d17db`
- Patched md5: `54bc2242507b184920c31b714af77e74`
- Patches: `0xde770` (`0a20dae5` -> `0220a0e3`) and `0xdbfe8`
  (`0130a0e3` -> `0230a0e3`)
- Backups: `/mnt/us/libbluetooth.so.orig` (stock),
  `/var/local/koreader-ux-backup/libbluetooth.so.orig`; patched copies
  `/mnt/us/libbluetooth.so.stereo3`,
  `/var/local/koreader-ux-backup/libbluetooth.so.stereo3`.

Intermediate files `libbluetooth.stereo` / `libbluetooth.so.stereo2` on the
device are history from the investigation; final is `stereo3`.

## Deploy + restart

```sh
mntroot rw
cp /usr/bin/audiomgrd /mnt/us/audiomgrd.orig                 # once
cp /usr/lib/libbluetooth.so /mnt/us/libbluetooth.so.orig     # once
# copy patched audiomgrd and libbluetooth.so into /usr/bin and /usr/lib
sync
/sbin/stop acsbtfd; /sbin/stop btmanagerd; /sbin/stop audiomgrd
sleep 2
/sbin/start btmanagerd; /sbin/start acsbtfd; /sbin/start audiomgrd
sleep 4
pidof btmanagerd acsbtfd audiomgrd
lipc-get-prop -i com.lab126.btfd BTstate
lipc-set-prop -s com.lab126.btfd Connect AA:BB:CC:DD:EE:FF
```

(`stop: Unknown instance: acsbtfd` can appear if acsbtfd restarts via
dependency; just verify the daemons are running and `BTstate` is 1 or 2, then
connect the headset.)

## Test tones and listening check

`tools/make_test_tones.py` generates two 60 s, 44.1 kHz, 16-bit stereo WAVs at
440 Hz:

```sh
python3 tools/make_test_tones.py --outdir tones
scp -P 3344 tones/test_left_channel.wav tones/test_right_channel.wav \
    root@<kindle-ip>:/mnt/us/music/testing/
```

(KinAMP/miniaudio decodes 44.1 kHz stereo and resamples to the mixer's 48 kHz
stereo; the original on-device test files were generated the same way.)

Play `test_left_channel.wav` through KinAMP: the tone must be in the **left
ear only**. Play `test_right_channel.wav`: **right ear only**. While a tone is
playing, confirm the runtime state:

```sh
scp -P 3344 tools/verify_bt_stereo.lua root@<kindle-ip>:/tmp/
ssh -p 3344 root@<kindle-ip> \
  '/mnt/us/koreader/luajit /tmp/verify_bt_stereo.lua $(pidof btmanagerd)'
```

Expected:

```
libbluetooth base: 0xb5c22000          (address varies per boot)
PCM feeding @ +0x205550: sampling_freq=48000 num_channel=2 bit_per_sample=16
SBC params  @ +0x205588: rate_code=3 mode=2 subbands=8 channels=2 blocks=16
OK: stereo PCM feeding configured
```

For raw data inspection, `tools/device-debug/rdenc.lua` and `rdp.lua` read the
struct; `dumpmem.lua` can snapshot 8 KiB from `0x205550` and look at:

- `F+0x968` raw UIPC PCM (should be interleaved L/R with one channel zero for a
  single-sided tone)
- `F+0x80` feed buffer / `F+0xb68` upsample destination (should NOT be
  `x,x,0,0` duplicated after the fix)

## Notes / gotchas

- Bluetooth daemons (`btmanagerd`, `acsbtfd`, `wmt_service`, `audiomgrd`) must
  stay running; do not add them to the RAM-saver stop list in `koreader.conf`.
- `btmanagerd` loads `/usr/lib/libbluetooth.so`; restart `btmanagerd` after
  changing it (stopping/starting `audiomgrd` too is safest; it resets UIPC).
- `libbluetooth.so` offsets are specific to FW **5.17.1.0.3 (malbec)**; always
  verify md5 before patching.
- Auto-reconnect may pick a different paired device first (JBL etc.); use
  `lipc-set-prop -s com.lab126.btfd Connect <MAC>` or the KinAMP picker.


## Update: 0xde770 SBC-mode patch reverted (JBL Charge 5 fix)

The optional `0xde770` patch forcing SBC mode=2 (plain Stereo) was reverted to
stock `ldrb r2,[r10,#0xa]`. With it forced, the JBL Charge 5 connected and
opened A2DP but produced no sound; after restoring stock negotiation JBL plays
(`mode=3` = Joint Stereo, still 2 channels / true stereo) and WH-CH720N keeps
playing (`mode=2` = Stereo). The essential stereo fix remains only the
`0xdbfe8` `num_channel=2` patch.

- Final libbluetooth md5: `54bc2242507b184920c31b714af77e74`
- Backup of previous two-patch build:
  `/var/local/koreader-ux-backup/libbluetooth.so.stereo3-numch2`
- Stock backup unchanged: `/var/local/koreader-ux-backup/libbluetooth.so.orig`
