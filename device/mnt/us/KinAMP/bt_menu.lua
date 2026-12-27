-- Bluetooth device picker for KinAMP (replaces the stock pillow pairing wizard).
-- Runs as its own GTK2 process inside the KinAMP X session; lists the devices
-- btfd already knows about and connects/disconnects to one of them.

package.cpath = "/mnt/us/koreader/common/?.so;/mnt/us/koreader/libs/?.so;" .. package.cpath

local ffi = require("ffi")
local lipc = require("libopenlipclua")

ffi.cdef[[
void gtk_init(void *argc, void *argv);
void *gtk_window_new(int type);
void gtk_window_set_title(void *window, const char *title);
void gtk_window_set_default_size(void *window, int width, int height);
void gtk_window_set_position(void *window, int position);
void gtk_window_set_modal(void *window, int modal);
void gtk_window_set_keep_above(void *window, int setting);
void *gtk_vbox_new(int homogeneous, int spacing);
void gtk_box_pack_start(void *box, void *child, int expand, int fill, unsigned int padding);
void gtk_container_add(void *container, void *widget);
void gtk_container_set_border_width(void *container, unsigned int border_width);
void *gtk_label_new(const char *str);
void gtk_label_set_markup(void *label, const char *str);
void *gtk_button_new(void);
void gtk_widget_set_size_request(void *widget, int width, int height);
void gtk_widget_show_all(void *widget);
void gtk_widget_destroy(void *widget);
void gtk_main(void);
void gtk_main_quit(void);
unsigned long g_signal_connect_data(void *instance, const char *detailed_signal,
    void *c_handler, void *data, void *destroy_data, int connect_flags);
]]

-- Preload these globally: without it GTK's text rendering segfaults inside
-- Pango/fontconfig when loaded lazily by LuaJIT (verified on-device).
ffi.load("/usr/lib/libgdk-x11-2.0.so.0", true)
ffi.load("/usr/lib/libpango-1.0.so.0", true)
ffi.load("/usr/lib/libpangocairo-1.0.so.0", true)
ffi.load("/usr/lib/libcairo.so.2", true)
ffi.load("/usr/lib/libfontconfig.so.1", true)
ffi.load("/usr/lib/libfreetype.so.6", true)
local gtk = ffi.load("/usr/lib/libgtk-x11-2.0.so.0", true)
local gobj = ffi.load("/usr/lib/libgobject-2.0.so.0", true)

local BTFD = "com.lab126.btfd"

local function esc(s)
    return tostring(s):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;")
end

local function read_radio_state(h)
    local ok, state = pcall(h.get_int_property, h, BTFD, "BTstate")
    if ok and type(state) == "number" then return state end
    return nil
end

local function read_paired(h)
    local devices = {}
    local ha_in = h.new_hasharray(h)
    local ok, ha_out = pcall(h.access_hash_property, h, BTFD, "ListPaired", ha_in)
    if ok and ha_out then
        local got, t = pcall(ha_out.to_table, ha_out)
        if got and type(t) == "table" then
            for _, v in pairs(t) do
                if type(v) == "table" and v.bd_address then
                    table.insert(devices, {
                        name = tostring(v.bd_name or v.bd_address),
                        mac = tostring(v.bd_address),
                        connected = tonumber(v.is_connected or 0) == 1,
                    })
                end
            end
        end
        if ha_out ~= ha_in then pcall(ha_out.destroy, ha_out) end
    end
    pcall(ha_in.destroy, ha_in)
    table.sort(devices, function(a, b)
        if a.connected ~= b.connected then return a.connected end
        return a.name:lower() < b.name:lower()
    end)
    return devices
end

local function log(msg)
    io.stderr:write("bt_menu: " .. msg .. "\n")
    io.stderr:flush()
end

local function main()
    log("starting")
    gtk.gtk_init(nil, nil)
    log("gtk_init ok")

    local h = lipc.open_no_name()
    log("lipc ok")
    local radio_state = read_radio_state(h)
    local devices = read_paired(h)
    log(string.format("radio=%s devices=%d", tostring(radio_state), #devices))

    local connected_name
    for _, d in ipairs(devices) do
        if d.connected then connected_name = d.name break end
    end

    log("creating window")
    local win = gtk.gtk_window_new(0) -- GTK_WINDOW_TOPLEVEL
    log("window created " .. tostring(win))
    -- Kindle window manager only manages/raises windows whose title is a lab126
    -- layer name. Without the L: prefix the window is hidden and blanket's white
    -- background covers the app. D_N:dialog = dialog layer, centered by the WM.
    gtk.gtk_window_set_title(win, "L:D_N:dialog_ID:com.kbarni.kinamp.bt")
    gtk.gtk_window_set_default_size(win, 900, 640)
    gtk.gtk_window_set_position(win, 1) -- GTK_WIN_POS_CENTER
    gtk.gtk_window_set_keep_above(win, 1)

    log("creating vbox")
    local vbox = gtk.gtk_vbox_new(0, 14)
    gtk.gtk_container_set_border_width(vbox, 28)
    gtk.gtk_container_add(win, vbox)

    local subtitle
    if radio_state == 0 then
        subtitle = "Bluetooth is off"
    elseif connected_name then
        subtitle = "Connected: " .. esc(connected_name)
    else
        subtitle = "Paired devices"
    end
    local title = gtk.gtk_label_new("")
    gtk.gtk_label_set_markup(title, string.format(
        '<span size="xx-large" weight="bold">Bluetooth</span>\n<span size="medium">%s</span>', subtitle))
    log("packing title")
    gtk.gtk_box_pack_start(vbox, title, 0, 0, 4)
    log("title packed")

    local keep = {}
    local chosen
    local closed = false

    local function add_button(markup, width, height, action)
        log("add_button " .. tostring(markup):sub(1, 40))
        local btn = gtk.gtk_button_new()
        local lbl = gtk.gtk_label_new("")
        gtk.gtk_label_set_markup(lbl, markup)
        gtk.gtk_container_add(btn, lbl)
        gtk.gtk_widget_set_size_request(btn, width, height)
        log("  casting callback")
        local cb = ffi.cast("void (*)(void *, void *)", function()
            chosen = action
            gtk.gtk_main_quit()
        end)
        log("  cb ok")
        keep[#keep + 1] = cb
        local hres = gobj.g_signal_connect_data(btn, "clicked", ffi.cast("void *", cb), nil, nil, 0)
        log("  connected " .. tostring(hres))
        gtk.gtk_box_pack_start(vbox, btn, 0, 0, 0)
        return btn
    end

    if radio_state == 0 then
        add_button('<span size="x-large" weight="bold">Turn Bluetooth on</span>', 760, 96,
            function() h.set_string_property(h, BTFD, "BTenable", "1:1") end)
    end

    for _, d in ipairs(devices) do
        local markup
        if d.connected then
            markup = string.format(
                '<span size="x-large" weight="bold">\u{25CF} %s — Connected</span>', esc(d.name))
        else
            markup = string.format('<span size="x-large">%s</span>', esc(d.name))
        end
        add_button(markup, 760, 96, function()
            if d.connected then
                local ok, err = pcall(h.set_string_property, h, BTFD, "Disconnect", d.mac)
                log(string.format("Disconnect %s -> %s %s", d.mac, tostring(ok), tostring(err)))
                return
            end
            -- btfd won't connect a second device while one is active: disconnect
            -- any other connected device first, wait a moment, then connect.
            for _, other in ipairs(devices) do
                if other.connected and other.mac ~= d.mac then
                    local ok, err = pcall(h.set_string_property, h, BTFD, "Disconnect", other.mac)
                    log(string.format("Disconnect %s -> %s %s", other.mac, tostring(ok), tostring(err)))
                    os.execute("sleep 2")
                end
            end
            local ok, err = pcall(h.set_string_property, h, BTFD, "Connect", d.mac)
            log(string.format("Connect %s -> %s %s", d.mac, tostring(ok), tostring(err)))
        end)
    end

    if #devices == 0 and radio_state ~= 0 then
        local empty = gtk.gtk_label_new("")
        gtk.gtk_label_set_markup(empty,
            '<span size="medium">No paired devices. Pair one once from the Kindle\'s own Bluetooth settings.</span>')
        gtk.gtk_box_pack_start(vbox, empty, 0, 0, 10)
    end

    add_button('<span size="large">Close</span>', 760, 64, nil)

    log("connecting destroy")
    local destroy_cb = ffi.cast("void (*)(void *, void *)", function()
        closed = true
        gtk.gtk_main_quit()
    end)
    keep[#keep + 1] = destroy_cb
    gobj.g_signal_connect_data(win, "destroy", ffi.cast("void *", destroy_cb), nil, nil, 0)
    log("destroy connected")

    gtk.gtk_widget_show_all(win)
    log("window shown")
    gtk.gtk_main()
    log("main loop ended")

    if not closed then
        pcall(gtk.gtk_widget_destroy, win)
    end
    if chosen then
        local ok, err = pcall(chosen)
        if not ok then
            log("action failed: " .. tostring(err))
        end
    end
    pcall(h.close, h)
end

main()
