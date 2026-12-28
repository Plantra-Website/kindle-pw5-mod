/* eink_tune.c - libc-free LD_PRELOAD shim for Kindle PW5 (hwtcon_v2 + liblab126IGL).
 *
 * The actual X11->panel update path on PW5 is:
 *   Chromium -> Xorg (fbdev) -> awesome/liblab126IGL -> /dev/fb0 hwtcon_v2 ioctls.
 * Xorg's mtk_drv only sets up the framebuffer; it never submits e-ink updates.
 *
 * This shim, preloaded into lxinit/Xorg/awesome/blanket via /etc/upstart/x.conf:
 *  - Resets hwtcon_v2 update_flags low byte on load. KOReader/FBInk can leave
 *    bit 0 set; hwtcon_v2's store_completed_markers()/complete_markers_avail()
 *    then skip all completions, so MXCFB_WAIT_FOR_ANY_UPDATE_COMPLETE times out
 *    every 2 s and liblab126IGL falls to ~one update per 4 s.
 *  - Optionally overrides AUTO partial updates >= EINK_TUNE_MIN_AREA pixels to a
 *    faster waveform (A2, mode 6, requires EPDC_FLAG_FORCE_MONOCHROME=0x2).
 *    Measured on PW5: AUTO ~292 ms, A2 ~115 ms, DU ~210 ms, DU4 ~905 ms.
 *  - Optional timing/damage trace (EINK_TUNE_LOG=/path).
 *
 * Build (armhf, no libc dependency besides environ/strlen/__aeabi_ldivmod):
 *   arm-linux-gnueabihf-gcc -nostdlib -shared -fPIC -O2 \
 *       -fno-stack-protector -fno-builtin -o eink_tune.so eink_tune.c
 */
#include <stdint.h>

#define SYS_write 4
#define SYS_close 6
#define SYS_ioctl 54
#define SYS_gettimeofday 78
#define SYS_gettid 224
#define SYS_openat 322
#define AT_FDCWD (-100)
#define O_RDWR 2
#define O_WRONLY 1
#define O_CREAT 0100
#define O_APPEND 02000
#define FB_DEV "/dev/fb0"

#define CMD_SEND_UPDATE       0x4060462eu
#define CMD_WAIT_ANY_COMPLETE 0xc0044637u
#define CMD_WAIT_COMPLETE     0xc008462fu
#define CMD_WAIT_SUBMIT       0x40044637u
#define CMD_GET_UPDATE_FLAGS  0xc004463cu
#define CMD_SET_UPDATE_FLAGS  0x4004463bu
#define CMD_PAUSE_1           0x40044633u
#define CMD_PAUSE_0           0x40044635u
#define CMD_GET_PAUSE         0x40044634u
#define CMD_SET_SCHEME        0x40044632u
#define CMD_SET_AUTO_MODE     0x4004462du
#define CMD_GET_WAVE_TYPE     0x80044639u
#define CMD_GET_MAT_TYPE      0x8004463au
#define CMD_GET_TEMP          0x80044638u
#define CMD_SET_PWRDOWN_DELAY 0x40044630u
#define CMD_GET_PANEL         0x80704730u

struct mxcfb_rect { uint32_t top, left, width, height; };
struct mxcfb_alt { uint32_t phys_addr, width, height; struct mxcfb_rect rect; };
struct mxcfb_swipe { uint32_t direction, steps; };
struct mxcfb_update_data_mtk {
    struct mxcfb_rect update_region;
    uint32_t waveform_mode;
    uint32_t update_mode;
    uint32_t update_marker;
    int32_t temp;
    uint32_t flags;
    int32_t dither_mode;
    int32_t quant_bit;
    struct mxcfb_alt alt_buffer_data;
    struct mxcfb_swipe swipe_data;
    uint32_t hist_bw_waveform_mode;
    uint32_t hist_gray_waveform_mode;
    uint32_t ts_pxp;
    uint32_t ts_epdc;
};

struct ktimeval { int32_t tv_sec; int32_t tv_usec; };

extern char **environ;

static int logfd = -2; /* -2 = uninitialised, -1 = disabled */
static int override_wave_partial = -1;
static int override_wave_med = -1;
static int override_wave_full = -1;
static int min_area_override = 0;
static int large_area_override = 400000;
static int reset_flags_on_load = 1;
static int idle_ms = 600;          /* gap after which a burst is paused; must exceed cleanup (AUTO ~330 ms) */
static int clean_every = 24;       /* every Nth fast burst update uses clean_wave */
static int idle_clean = 1;         /* use clean_wave on first update after a pause */
static int clean_wave = 257;       /* AUTO partial grayscale cleanup */
static int union_idle = 1;         /* repaint last fast rect union on idle cleanup */
static int clean_full = 0;         /* expand cleanup updates to full panel */
static int clean_umode = -1;       /* override update_mode on cleanup (-1 = keep) */
static int idle_wave = -1;         /* waveform for idle/union cleanup (-1 = clean_wave) */
static int idle_full = -1;         /* full panel for idle/union cleanup (-1 = clean_full) */
static int idle_umode = -1;        /* update_mode for idle/union cleanup (-1 = clean_umode) */
static int panel_w = 1236, panel_h = 1648;
static uint32_t fast_streak = 0;
static int last_was_fast = 0;
static struct mxcfb_rect last_fast_rect;
static int64_t last_send_us = 0;
static uint32_t flags_or = 0, flags_and = 0xffffffffu;
static int log_all = 0;

static inline long sc3(long n, long a, long b, long c) {
    register long r7 __asm__("r7") = n;
    register long r0 __asm__("r0") = a;
    register long r1 __asm__("r1") = b;
    register long r2 __asm__("r2") = c;
    __asm__ volatile("svc #0" : "+r"(r0) : "r"(r7), "r"(r1), "r"(r2) : "memory");
    return r0;
}
static inline long sc4(long n, long a, long b, long c, long d) {
    register long r7 __asm__("r7") = n;
    register long r0 __asm__("r0") = a;
    register long r1 __asm__("r1") = b;
    register long r2 __asm__("r2") = c;
    register long r3 __asm__("r3") = d;
    __asm__ volatile("svc #0" : "+r"(r0) : "r"(r7), "r"(r1), "r"(r2), "r"(r3) : "memory");
    return r0;
}
static inline long raw_ioctl(int fd, unsigned long req, void *arg) {
    return sc3(SYS_ioctl, fd, (long)req, (long)arg);
}
static int64_t now_us(void) {
    struct ktimeval tv;
    sc3(SYS_gettimeofday, (long)&tv, 0, 0);
    return (int64_t)tv.tv_sec * 1000000LL + tv.tv_usec;
}

static int startswith(const char *s, const char *p) {
    while (*p) { if (*s++ != *p++) return 0; }
    return 1;
}
static int parse_int(const char *s) {
    if (!s) return -1;
    int sign = 1, base = 10;
    if (*s == '-') { sign = -1; s++; }
    if (s[0] == '0' && (s[1] == 'x' || s[1] == 'X')) { base = 16; s += 2; }
    unsigned long v = 0;
    for (; *s; s++) {
        int d;
        if (*s >= '0' && *s <= '9') d = *s - '0';
        else if (base == 16 && *s >= 'a' && *s <= 'f') d = *s - 'a' + 10;
        else if (base == 16 && *s >= 'A' && *s <= 'F') d = *s - 'A' + 10;
        else break;
        v = v * base + (unsigned)d;
    }
    return (int)(sign * (long)v);
}
static const char *env_get(const char *name) {
    if (!environ) return 0;
    unsigned nl = (unsigned)__builtin_strlen(name);
    for (char **e = environ; *e; e++) {
        if (startswith(*e, name) && (*e)[nl] == '=') {
            return *e + nl + 1;
        }
    }
    return 0;
}
static const char *env_get2(const char *a, const char *b) {
    const char *v = env_get(a);
    return v ? v : env_get(b);
}

struct out { char b[768]; unsigned n; };
static void o_str(struct out *o, const char *s) {
    while (*s && o->n < sizeof(o->b) - 1) o->b[o->n++] = *s++;
}
static void o_ch(struct out *o, char c) {
    if (o->n < sizeof(o->b) - 1) o->b[o->n++] = c;
}
static void o_u32(struct out *o, uint32_t v) {
    char t[12]; unsigned i = 0;
    if (v == 0) { o_ch(o, '0'); return; }
    while (v && i < sizeof(t)) { t[i++] = '0' + (v % 10); v /= 10; }
    while (i) o_ch(o, t[--i]);
}
static void o_i32(struct out *o, int32_t v) {
    if (v < 0) { o_ch(o, '-'); o_u32(o, (uint32_t)(-v)); }
    else o_u32(o, (uint32_t)v);
}
static void o_i64(struct out *o, int64_t v) {
    if (v < 0) { o_ch(o, '-'); v = -v; }
    char t[24]; unsigned i = 0;
    if (v == 0) { o_ch(o, '0'); return; }
    while (v && i < sizeof(t)) { t[i++] = '0' + (v % 10); v /= 10; }
    while (i) o_ch(o, t[--i]);
}
static void o_hex(struct out *o, uint32_t v, int digits) {
    static const char hx[] = "0123456789abcdef";
    for (int i = digits - 1; i >= 0; i--) o_ch(o, hx[(v >> (i * 4)) & 0xf]);
}
static void flush_log(struct out *o) {
    if (logfd < 0) return;
    o_ch(o, '\n');
    sc3(SYS_write, logfd, (long)o->b, o->n);
}
static void log_prefix(struct out *o) {
    o->n = 0;
    int64_t t = now_us();
    o_i64(o, t / 1000000); o_ch(o, '.');
    int64_t us = t % 1000000;
    if (us < 100000) o_ch(o, '0');
    if (us < 10000) o_ch(o, '0');
    if (us < 1000) o_ch(o, '0');
    if (us < 100) o_ch(o, '0');
    if (us < 10) o_ch(o, '0');
    o_i64(o, us);
    o_str(o, " tid=");
    o_u32(o, (uint32_t)sc3(SYS_gettid, 0, 0, 0));
    o_ch(o, ' ');
}
static void trace_init(void) {
    if (logfd != -2) return;
    const char *path = env_get2("EINK_TUNE_LOG", "IOCTL_TRACE_LOG");
    if (path && *path) {
        long fd = sc4(SYS_openat, AT_FDCWD, (long)path, O_WRONLY | O_CREAT | O_APPEND, 0666);
        logfd = (fd < 0) ? -1 : (int)fd;
    } else {
        logfd = -1;
    }
    const char *s;
    if ((s = env_get2("EINK_TUNE_WAVE_PARTIAL", "IOCTL_TRACE_WAVE_PARTIAL"))) override_wave_partial = parse_int(s);
    if ((s = env_get2("EINK_TUNE_WAVE_MED", "IOCTL_TRACE_WAVE_MED"))) override_wave_med = parse_int(s);
    if ((s = env_get2("EINK_TUNE_WAVE_FULL", "IOCTL_TRACE_WAVE_FULL"))) override_wave_full = parse_int(s);
    if ((s = env_get2("EINK_TUNE_MIN_AREA", "IOCTL_TRACE_WAVE_MIN_AREA"))) min_area_override = parse_int(s);
    if ((s = env_get2("EINK_TUNE_LARGE_AREA", "IOCTL_TRACE_LARGE_AREA"))) large_area_override = parse_int(s);
    if ((s = env_get2("EINK_TUNE_IDLE_MS", "IOCTL_TRACE_IDLE_MS"))) idle_ms = parse_int(s);
    if ((s = env_get2("EINK_TUNE_CLEAN_EVERY", "IOCTL_TRACE_CLEAN_EVERY"))) clean_every = parse_int(s);
    if ((s = env_get2("EINK_TUNE_IDLE_CLEAN", "IOCTL_TRACE_IDLE_CLEAN"))) idle_clean = parse_int(s);
    if ((s = env_get2("EINK_TUNE_CLEAN_WAVE", "IOCTL_TRACE_CLEAN_WAVE"))) clean_wave = parse_int(s);
    if ((s = env_get2("EINK_TUNE_UNION_IDLE", "IOCTL_TRACE_UNION_IDLE"))) union_idle = parse_int(s);
    if ((s = env_get2("EINK_TUNE_CLEAN_FULL", "IOCTL_TRACE_CLEAN_FULL"))) clean_full = parse_int(s);
    if ((s = env_get2("EINK_TUNE_CLEAN_UMODE", "IOCTL_TRACE_CLEAN_UMODE"))) clean_umode = parse_int(s);
    if ((s = env_get2("EINK_TUNE_IDLE_WAVE", "IOCTL_TRACE_IDLE_WAVE"))) idle_wave = parse_int(s);
    if ((s = env_get2("EINK_TUNE_IDLE_FULL", "IOCTL_TRACE_IDLE_FULL"))) idle_full = parse_int(s);
    if ((s = env_get2("EINK_TUNE_IDLE_UMODE", "IOCTL_TRACE_IDLE_UMODE"))) idle_umode = parse_int(s);
    if ((s = env_get2("EINK_TUNE_PANEL_W", "IOCTL_TRACE_PANEL_W"))) panel_w = parse_int(s);
    if ((s = env_get2("EINK_TUNE_PANEL_H", "IOCTL_TRACE_PANEL_H"))) panel_h = parse_int(s);
    if ((s = env_get2("EINK_TUNE_RESET_FLAGS", "IOCTL_TRACE_RESET_FLAGS"))) reset_flags_on_load = parse_int(s);
    if ((s = env_get2("EINK_TUNE_FLAGS_OR", "IOCTL_TRACE_FLAGS_OR"))) flags_or = (uint32_t)parse_int(s);
    if ((s = env_get2("EINK_TUNE_FLAGS_AND", "IOCTL_TRACE_FLAGS_AND"))) flags_and = (uint32_t)parse_int(s);
    if ((s = env_get2("EINK_TUNE_ALL", "IOCTL_TRACE_ALL"))) log_all = parse_int(s);
}

__attribute__((constructor))
static void eink_tune_ctor(void) {
    trace_init();
    if (!reset_flags_on_load) return;
    long fd = sc4(SYS_openat, AT_FDCWD, (long)FB_DEV, O_RDWR, 0);
    if (fd < 0) return;
    uint32_t flags = 0x80000000u; /* UPDATE_FLAGS_FAST_MODE, low byte 0 (auto-REAGL allowed) */
    long r = raw_ioctl((int)fd, CMD_SET_UPDATE_FLAGS, &flags);
    sc3(SYS_close, fd, 0, 0);
    if (logfd >= 0) {
        struct out o;
        log_prefix(&o);
        o_str(&o, "INIT reset_update_flags rc=");
        o_i32(&o, (int32_t)r);
        flush_log(&o);
    }
}

static int is_known(unsigned long req) {
    switch (req) {
    case CMD_SEND_UPDATE: case CMD_WAIT_ANY_COMPLETE: case CMD_WAIT_COMPLETE:
    case CMD_WAIT_SUBMIT: case CMD_GET_UPDATE_FLAGS: case CMD_SET_UPDATE_FLAGS:
    case CMD_PAUSE_1: case CMD_PAUSE_0: case CMD_GET_PAUSE: case CMD_SET_SCHEME:
    case CMD_SET_AUTO_MODE: case CMD_GET_WAVE_TYPE: case CMD_GET_MAT_TYPE:
    case CMD_GET_TEMP: case CMD_SET_PWRDOWN_DELAY: case CMD_GET_PANEL: return 1;
    default: return 0;
    }
}

static void rect_union_clamped(struct mxcfb_rect *a, const struct mxcfb_rect *b) {
    uint32_t al = a->left, at = a->top;
    uint32_t ar = al + a->width, ab = at + a->height;
    uint32_t bl = b->left, bt = b->top;
    uint32_t br = bl + b->width, bb = bt + b->height;
    uint32_t l = al < bl ? al : bl;
    uint32_t t = at < bt ? at : bt;
    uint32_t r = ar > br ? ar : br;
    uint32_t bo = ab > bb ? ab : bb;
    if (l > (uint32_t)panel_w) l = (uint32_t)panel_w;
    if (t > (uint32_t)panel_h) t = (uint32_t)panel_h;
    if (r > (uint32_t)panel_w) r = (uint32_t)panel_w;
    if (bo > (uint32_t)panel_h) bo = (uint32_t)panel_h;
    if (r < l) r = l;
    if (bo < t) bo = t;
    a->left = l;
    a->top = t;
    a->width = r - l;
    a->height = bo - t;
}

int trace_ioctl(int fd, unsigned long req, ...) __asm__("ioctl");
int trace_ioctl(int fd, unsigned long req, ...) {
    /* fetch third argument from stack/register is handled by va_arg without libc:
       use compiler builtin va_list */
    __builtin_va_list ap;
    __builtin_va_start(ap, req);
    void *arg = __builtin_va_arg(ap, void *);
    __builtin_va_end(ap);
    trace_init();
    if (!is_known(req) && !log_all) return raw_ioctl(fd, req, arg);

    struct out o;
    if (req == CMD_SEND_UPDATE && arg) {
        struct mxcfb_update_data_mtk *u = (struct mxcfb_update_data_mtk *)arg;
        uint32_t ow = u->waveform_mode, of = u->flags;
        uint32_t area = u->update_region.width * u->update_region.height;
        int64_t now = now_us();
        int64_t delta = last_send_us ? (now - last_send_us) : 0;
        int paused = (last_send_us == 0) || (idle_ms <= 0) || (delta >= (int64_t)idle_ms * 1000);
        int cleaned = 0;
        const char *tag = "none";

        if (u->update_mode == 0 && u->waveform_mode == 257u) {
            if (override_wave_partial >= 0 && (min_area_override <= 0 || area >= (uint32_t)min_area_override)) {
                uint32_t fast_wave = (uint32_t)override_wave_partial;
                if (override_wave_med >= 0 && area < (uint32_t)large_area_override)
                    fast_wave = (uint32_t)override_wave_med;
                if (idle_clean && paused) {
                    if (union_idle && last_was_fast) rect_union_clamped(&u->update_region, &last_fast_rect);
                    u->waveform_mode = (uint32_t)clean_wave;
                    cleaned = 1; tag = "clean-idle";
                    last_was_fast = 0; fast_streak = 0;
                } else if (clean_every > 0 && fast_streak + 1 >= (uint32_t)clean_every) {
                    u->waveform_mode = (uint32_t)clean_wave;
                    cleaned = 1; tag = "clean-nth";
                    last_was_fast = 0; fast_streak = 0;
                } else {
                    u->waveform_mode = fast_wave;
                    tag = "fast";
                    fast_streak++;
                    last_was_fast = 1;
                    last_fast_rect = u->update_region;
                }
            } else if (override_wave_partial >= 0 && idle_clean && paused && last_was_fast && union_idle) {
                /* First small partial update after a fast burst: repaint the union
                 * in grayscale so the previously A2-quantized region snaps back. */
                rect_union_clamped(&u->update_region, &last_fast_rect);
                u->waveform_mode = (uint32_t)clean_wave;
                cleaned = 1; tag = "clean-union";
                last_was_fast = 0; fast_streak = 0;
            }
        } else {
            if (u->update_mode != 0) {
                if (override_wave_full >= 0) u->waveform_mode = (uint32_t)override_wave_full;
                last_was_fast = 0; fast_streak = 0;
            }
        }
        if (cleaned) {
            int is_idle = (tag[6] == 'i' || tag[6] == 'u'); /* clean-idle / clean-union */
            int use_wave = (is_idle && idle_wave >= 0) ? idle_wave : -1;
            int use_umode = (is_idle && idle_umode >= 0) ? idle_umode : clean_umode;
            int use_full = (is_idle && idle_full >= 0) ? idle_full : clean_full;
            if (use_wave >= 0) u->waveform_mode = (uint32_t)use_wave;
            if (use_umode >= 0) u->update_mode = (uint32_t)use_umode;
            if (use_full) {
                u->update_region.top = 0;
                u->update_region.left = 0;
                u->update_region.width = (uint32_t)panel_w;
                u->update_region.height = (uint32_t)panel_h;
            }
        }
        u->flags = (u->flags & flags_and) | flags_or;
        if (cleaned) u->flags &= ~0x2u;
        if (u->waveform_mode == 6u) u->flags |= 0x2u; /* A2 needs EPDC_FLAG_FORCE_MONOCHROME */
        last_send_us = now;
        long r;
        int64_t t0 = 0;
        if (logfd >= 0) t0 = now_us();
        r = raw_ioctl(fd, req, arg);
        if (logfd >= 0) {
            int64_t dt = now_us() - t0;
            uint32_t final_area = u->update_region.width * u->update_region.height;
            log_prefix(&o);
            o_str(&o, "SEND rc="); o_i32(&o, (int32_t)r); o_str(&o, " dur_us="); o_i64(&o, dt);
            o_str(&o, " rect="); o_u32(&o, u->update_region.top); o_ch(&o, ',');
            o_u32(&o, u->update_region.left); o_ch(&o, ',');
            o_u32(&o, u->update_region.width); o_ch(&o, ',');
            o_u32(&o, u->update_region.height);
            o_str(&o, " area="); o_u32(&o, final_area);
            o_str(&o, " wave="); o_u32(&o, ow); o_str(&o, "->"); o_u32(&o, u->waveform_mode);
            o_str(&o, " umode="); o_u32(&o, u->update_mode);
            o_str(&o, " marker="); o_u32(&o, u->update_marker);
            o_str(&o, " flags=0x"); o_hex(&o, of, 8); o_str(&o, "->0x"); o_hex(&o, u->flags, 8);
            o_str(&o, " tag="); o_str(&o, tag);
            o_str(&o, " d="); o_i64(&o, delta);
            o_str(&o, " temp="); o_i32(&o, u->temp);
            o_str(&o, " dither="); o_i32(&o, u->dither_mode);
            o_str(&o, " q="); o_i32(&o, u->quant_bit);
            o_str(&o, " swipe="); o_u32(&o, u->swipe_data.direction); o_ch(&o, '/'); o_u32(&o, u->swipe_data.steps);
            flush_log(&o);
        }
        return r;
    }
    if (req == CMD_WAIT_ANY_COMPLETE && arg) {
        uint32_t *m = (uint32_t *)arg;
        int64_t t0 = 0;
        if (logfd >= 0) {
            log_prefix(&o);
            o_str(&o, "WAIT_ANY_BEGIN first="); o_u32(&o, m[0]); o_ch(&o, ','); o_u32(&o, m[1]);
            flush_log(&o);
            t0 = now_us();
        }
        long r = raw_ioctl(fd, req, arg);
        if (logfd >= 0) {
            int64_t dt = now_us() - t0;
            log_prefix(&o);
            o_str(&o, "WAIT_ANY_END rc="); o_i32(&o, (int32_t)r); o_str(&o, " dur_us="); o_i64(&o, dt);
            o_str(&o, " buf=");
            for (int i = 0; i < 8; i++) { if (i) o_ch(&o, ','); o_u32(&o, m[i]); }
            flush_log(&o);
        }
        return r;
    }
    if ((req == CMD_WAIT_COMPLETE || req == CMD_WAIT_SUBMIT) && arg) {
        uint32_t *m = (uint32_t *)arg;
        int64_t t0 = 0;
        if (logfd >= 0) {
            log_prefix(&o);
            o_str(&o, req == CMD_WAIT_COMPLETE ? "WAIT_COMPLETE_BEGIN marker=" : "WAIT_SUBMIT_BEGIN marker=");
            o_u32(&o, m[0]);
            flush_log(&o);
            t0 = now_us();
        }
        long r = raw_ioctl(fd, req, arg);
        if (logfd >= 0) {
            int64_t dt = now_us() - t0;
            log_prefix(&o);
            o_str(&o, req == CMD_WAIT_COMPLETE ? "WAIT_COMPLETE_END rc=" : "WAIT_SUBMIT_END rc=");
            o_i32(&o, (int32_t)r); o_str(&o, " dur_us="); o_i64(&o, dt);
            o_str(&o, " marker="); o_u32(&o, m[0]); o_ch(&o, ','); o_u32(&o, m[1]);
            flush_log(&o);
        }
        return r;
    }
    long r;
    int64_t t0 = 0;
    if (logfd >= 0) t0 = now_us();
    r = raw_ioctl(fd, req, arg);
    if (logfd >= 0) {
        int64_t dt = now_us() - t0;
        log_prefix(&o);
        o_str(&o, "IOCTL cmd=0x"); o_hex(&o, (uint32_t)req, 8);
        o_str(&o, " rc="); o_i32(&o, (int32_t)r);
        o_str(&o, " dur_us="); o_i64(&o, dt);
        o_str(&o, " arg0=0x"); o_hex(&o, arg ? *(uint32_t *)arg : 0, 8);
        flush_log(&o);
    }
    return r;
}
