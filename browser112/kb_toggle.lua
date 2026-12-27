-- Floating on-screen keyboard toggle for browser112.
-- Runs on the host Kindle GTK2 stack (same libraries as KinAMP bt_menu) and
-- talks to `matchbox-keyboard --daemon` via _MB_IM_INVOKER_COMMAND.
local ffi = require("ffi")

ffi.cdef[[
typedef struct _XDisplay Display;
typedef unsigned long Window;
typedef unsigned long Atom;
typedef struct {
    int type;
    unsigned long serial;
    int send_event;
    Display *display;
    Window window;
    Atom message_type;
    int format;
    union { char b[20]; short s[10]; long l[5]; } data;
} XClientMessageEvent;
typedef union _XEvent {
    int type;
    long pad[24];
    XClientMessageEvent xclient;
} XEvent;
Display *XOpenDisplay(const char *name);
Window XDefaultRootWindow(Display *dpy);
Atom XInternAtom(Display *dpy, const char *name, int only_if_exists);
int XSendEvent(Display *dpy, Window win, int propagate, long mask, XEvent *ev);
int XSync(Display *dpy, int discard);
int XCloseDisplay(Display *dpy);

void gtk_init(void *argc, void *argv);
void *gtk_window_new(int type);
void gtk_window_set_title(void *window, const char *title);
void gtk_window_set_default_size(void *window, int w, int h);
void gtk_window_move(void *window, int x, int y);
void gtk_window_set_decorated(void *window, int setting);
void gtk_window_set_keep_above(void *window, int setting);
void gtk_window_set_skip_taskbar_hint(void *window, int setting);
void gtk_window_set_skip_pager_hint(void *window, int setting);
void gtk_window_set_accept_focus(void *window, int setting);
void gtk_window_set_resizable(void *window, int setting);
void *gtk_button_new(void);
void *gtk_label_new(const char *text);
void gtk_label_set_markup(void *label, const char *text);
void gtk_container_add(void *container, void *widget);
void gtk_widget_set_size_request(void *widget, int w, int h);
void gtk_widget_show_all(void *widget);
void gtk_widget_realize(void *widget);
void *gtk_widget_get_window(void *widget);
void gdk_window_set_override_redirect(void *window, int override_redirect);
void gdk_window_move(void *window, int x, int y);
unsigned long g_signal_connect_data(void *instance, const char *signal,
    void *handler, void *data, void *destroy, int flags);
void gtk_main(void);
]]

ffi.load("/usr/lib/libgdk-x11-2.0.so.0", true)
ffi.load("/usr/lib/libpango-1.0.so.0", true)
ffi.load("/usr/lib/libpangocairo-1.0.so.0", true)
ffi.load("/usr/lib/libcairo.so.2", true)
ffi.load("/usr/lib/libfontconfig.so.1", true)
ffi.load("/usr/lib/libfreetype.so.6", true)
local gtk = ffi.load("/usr/lib/libgtk-x11-2.0.so.0", true)
local gobj = ffi.load("/usr/lib/libgobject-2.0.so.0", true)

local function kb_cmd(op)
    local dpy = ffi.C.XOpenDisplay(nil)
    if dpy == nil then return false end
    local root = ffi.C.XDefaultRootWindow(dpy)
    local atom = ffi.C.XInternAtom(dpy, "_MB_IM_INVOKER_COMMAND", 0)
    local ev = ffi.new("XEvent")
    ev.xclient.type = 33 -- ClientMessage
    ev.xclient.window = root
    ev.xclient.message_type = atom
    ev.xclient.format = 32
    ev.xclient.data.l[0] = op
    ffi.C.XSendEvent(dpy, root, 0, 0x180000, ev)
    ffi.C.XSync(dpy, 0)
    ffi.C.XCloseDisplay(dpy)
    return true
end

local arg = rawget(_G, "arg")
local cmd = arg and arg[1]
if cmd == "--show" then kb_cmd(1); return end
if cmd == "--hide" then kb_cmd(2); return end
if cmd == "--toggle" then kb_cmd(3); return end

gtk.gtk_init(nil, nil)
local win = gtk.gtk_window_new(0)
gtk.gtk_window_set_title(win, "L:A_N:application_PC:T_ID:com.lab126.kbtoggle")
gtk.gtk_window_set_default_size(win, 100, 78)
gtk.gtk_window_set_decorated(win, 0)
gtk.gtk_window_set_keep_above(win, 1)
gtk.gtk_window_set_skip_taskbar_hint(win, 1)
gtk.gtk_window_set_skip_pager_hint(win, 1)
gtk.gtk_window_set_accept_focus(win, 0)
gtk.gtk_window_set_resizable(win, 0)
gtk.gtk_widget_realize(win)
local gdkwin = gtk.gtk_widget_get_window(win)
if gdkwin ~= nil then
    gtk.gdk_window_set_override_redirect(gdkwin, 1)
end

local btn = gtk.gtk_button_new()
local lbl = gtk.gtk_label_new("")
gtk.gtk_label_set_markup(lbl, '<span size="x-large" weight="bold">KB</span>')
gtk.gtk_container_add(btn, lbl)
gtk.gtk_widget_set_size_request(btn, 96, 74)
gtk.gtk_container_add(win, btn)

local keep = {}
local cb = ffi.cast("void (*)(void *, void *)", function()
    kb_cmd(3)
end)
keep[#keep + 1] = cb
gobj.g_signal_connect_data(btn, "clicked", ffi.cast("void *", cb), nil, nil, 0)

gtk.gtk_widget_show_all(win)
if gdkwin ~= nil then
    gtk.gdk_window_move(gdkwin, 1134, 1154)
end
kb_cmd(1) -- show keyboard initially
gtk.gtk_main()
