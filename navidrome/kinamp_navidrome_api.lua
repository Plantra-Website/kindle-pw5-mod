-- Navidrome / Subsonic API client for the KinAMP KOReader plugin.
--
-- Kept free of KOReader UI modules so it can be tested headless with the
-- bundled LuaJIT.  The UI lives in kinamp_navidrome.lua.

local http = require("socket.http")
local https = require("ssl.https")
local url_parser = require("socket.url")
local json = require("dkjson")
local sha2 = require("ffi/sha2")

local Nav = {}

Nav.CONF_PATH = os.getenv("NAVIDROME_CONF") or "/mnt/us/KinAMP/.navidrome.conf"
Nav.META_PATH = os.getenv("NAVIDROME_META") or "/mnt/us/KinAMP/.kinamp_urlmeta.txt"

local API_VERSION = "1.16.1"
local CLIENT_NAME = "KinAMP"

local trim = function(s)
    return (tostring(s or ""):gsub("^\239\187\191", ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

function Nav.normalize_url(u)
    u = trim(u)
    if u == "" then return "" end
    if not u:match("^%a[%w+.-]*://") then u = "https://" .. u end
    u = u:gsub("/+$", "")
    return u
end

function Nav.read_config()
    local conf = { url = "", user = "", password = "", format = "mp3", bitrate = "256" }
    local f = io.open(Nav.CONF_PATH, "r")
    if not f then return conf end
    for line in f:lines() do
        line = line:gsub("\r$", "")
        local k, v = line:match("^([%w_]+)=(.*)$")
        if k then conf[k] = v end
    end
    f:close()
    conf.url = Nav.normalize_url(conf.url)
    if conf.format == "" then conf.format = "mp3" end
    return conf
end

function Nav.write_config(conf)
    local f, err = io.open(Nav.CONF_PATH, "w")
    if not f then return false, err end
    local keys = { "url", "user", "password", "format", "bitrate" }
    for _, k in ipairs(keys) do
        local v = conf[k] or ""
        v = tostring(v):gsub("[\r\n]", " ")
        f:write(k .. "=" .. v .. "\n")
    end
    f:close()
    return true
end

function Nav.is_configured(conf)
    conf = conf or Nav.read_config()
    return conf.url ~= "" and conf.user ~= "" and conf.password ~= ""
end

local function random_hex(nbytes)
    local f = io.open("/dev/urandom", "rb")
    if f then
        local b = f:read(nbytes or 8)
        f:close()
        if b and #b == (nbytes or 8) then
            return (b:gsub(".", function(c) return string.format("%02x", c:byte()) end))
        end
    end
    math.randomseed(os.time() + math.floor(os.clock() * 1000000))
    local out = {}
    for i = 1, (nbytes or 8) do
        out[i] = string.format("%02x", math.random(0, 255))
    end
    return table.concat(out)
end

local function auth_query(conf)
    local salt = random_hex(8)
    local token = sha2.md5(tostring(conf.password or "") .. salt)
    return table.concat({
        "u=" .. url_parser.escape(tostring(conf.user or "")),
        "t=" .. token,
        "s=" .. salt,
        "v=" .. API_VERSION,
        "c=" .. CLIENT_NAME,
    }, "&")
end

local function encode_params(params)
    if not params then return "" end
    local out = {}
    for k, v in pairs(params) do
        if v ~= nil and v ~= "" then
            out[#out + 1] = url_parser.escape(tostring(k)) .. "=" .. url_parser.escape(tostring(v))
        end
    end
    table.sort(out)
    return table.concat(out, "&")
end

local function endpoint_url(conf, method, params, include_json)
    local base = Nav.normalize_url(conf.url)
    local q = auth_query(conf)
    local extra = encode_params(params)
    if include_json ~= false then q = q .. "&f=json" end
    if extra ~= "" then q = q .. "&" .. extra end
    return base .. "/rest/" .. method .. ".view?" .. q
end

local function capped_sink(chunks, max_bytes)
    local received = 0
    return function(chunk)
        if not chunk then return 1 end
        chunks[#chunks + 1] = chunk
        received = received + #chunk
        if received >= max_bytes then return nil, "maxbytes" end
        return 1
    end
end

-- Returns body, final_url, err. Follows redirects manually so http -> https
-- and host changes both work with LuaSocket.
local function http_fetch(link, max_bytes)
    local current = link
    for _ = 1, 5 do
        local parsed = url_parser.parse(current)
        local scheme = parsed and parsed.scheme
        local requester = (scheme == "https" and https) or (scheme == "http" and http)
        if not requester then return nil, nil, "unsupported URL" end

        local chunks = {}
        http.TIMEOUT = 20
        https.TIMEOUT = 20
        local ok, code, headers = requester.request{
            url = current,
            method = "GET",
            headers = {
                ["Accept-Encoding"] = "identity",
                ["User-Agent"] = CLIENT_NAME .. "/2.9",
            },
            sink = capped_sink(chunks, max_bytes or (2 * 1024 * 1024)),
            redirect = false,
        }

        if not ok then
            if code == "maxbytes" then return table.concat(chunks), current end
            return nil, current, tostring(code)
        end
        if code == 200 then return table.concat(chunks), current end
        if code and code >= 300 and code < 400 and headers and headers.location then
            current = url_parser.absolute(current, headers.location)
        else
            return nil, current, "HTTP " .. tostring(code)
        end
    end
    return nil, current, "too many redirects"
end

local function request_api(conf, method, params, max_bytes)
    local link = endpoint_url(conf, method, params, true)
    local body, final_url, err = http_fetch(link, max_bytes or (2 * 1024 * 1024))
    if not body then return nil, nil, err end
    if body == "" then return nil, final_url, "empty response" end
    local ok, data = pcall(json.decode, body)
    if not ok or type(data) ~= "table" then
        return nil, final_url, "invalid JSON response"
    end
    local resp = data["subsonic-response"]
    if type(resp) ~= "table" then
        return nil, final_url, "unexpected API response"
    end
    if resp.status ~= "ok" then
        local e = resp.error
        local msg = (type(e) == "table" and e.message) or "API error"
        if type(e) == "table" and e.code then msg = msg .. " (" .. tostring(e.code) .. ")" end
        return nil, final_url, msg
    end
    return resp, final_url
end

function Nav.api_call(conf, method, params)
    local resp, _final, err = request_api(conf, method, params)
    return resp, err
end

-- Pings the server and resolves redirects (e.g. navidrome.example ->
-- console.example/navidrome). On success returns info table and the resolved
-- base URL in conf.url (caller can write_config).
function Nav.test_connection(conf)
    local resp, final_url, err = request_api(conf, "ping", {})
    if not resp then return nil, err end
    if final_url then
        local base = final_url:match("^(.-)/rest/")
        if base and base ~= "" then conf.url = Nav.normalize_url(base) end
    end
    return {
        type = resp.type or "subsonic",
        serverVersion = resp.serverVersion or "",
        openSubsonic = resp.openSubsonic,
    }
end

function Nav.get_album_list(conf, list_type, size, offset)
    local resp, err = Nav.api_call(conf, "getAlbumList2", {
        type = list_type or "newest",
        size = size or 100,
        offset = offset or 0,
    })
    if not resp then return nil, err end
    return (resp.albumList2 and resp.albumList2.album) or {}
end

function Nav.get_album(conf, id)
    local resp, err = Nav.api_call(conf, "getAlbum", { id = id })
    if not resp then return nil, err end
    return resp.album or {}
end

function Nav.get_playlists(conf)
    local resp, err = Nav.api_call(conf, "getPlaylists", {})
    if not resp then return nil, err end
    return (resp.playlists and resp.playlists.playlist) or {}
end

function Nav.get_playlist(conf, id)
    local resp, err = Nav.api_call(conf, "getPlaylist", { id = id })
    if not resp then return nil, err end
    return resp.playlist or {}
end

function Nav.get_random_songs(conf, size)
    local resp, err = Nav.api_call(conf, "getRandomSongs", { size = size or 50 })
    if not resp then return nil, err end
    return (resp.randomSongs and resp.randomSongs.song) or {}
end

function Nav.search(conf, query)
    local resp, err = Nav.api_call(conf, "search3", {
        query = query,
        songCount = 50,
        albumCount = 20,
        artistCount = 0,
        songOffset = 0,
        albumOffset = 0,
    })
    if not resp then return nil, err end
    local r = resp.searchResult3 or {}
    return r.song or {}, r.album or {}
end

function Nav.stream_url(conf, song)
    if type(song) ~= "table" or not song.id then return nil end
    local params = { id = song.id }
    local fmt = (conf.format or "mp3"):lower()
    if fmt ~= "" and fmt ~= "raw" then
        params.format = fmt
        if conf.bitrate and conf.bitrate ~= "" then params.maxBitRate = conf.bitrate end
    end
    return endpoint_url(conf, "stream", params, false)
end

local function clean_meta(s)
    return tostring(s or ""):gsub("[\t\r\n]", " ")
end

-- Writes the URL -> title/artist/album map read by kinamp_backend.get_status()
-- so the player shows real track info for remote streams.
function Nav.write_url_meta(entries)
    local f = io.open(Nav.META_PATH, "w")
    if not f then return false end
    for _, e in ipairs(entries) do
        f:write(clean_meta(e.url), "\t", clean_meta(e.title), "\t",
            clean_meta(e.artist), "\t", clean_meta(e.album or ""), "\n")
    end
    f:close()
    return true
end

function Nav.read_url_meta(path)
    local f = io.open(Nav.META_PATH, "r")
    if not f then return nil end
    local found
    for line in f:lines() do
        local u, title, artist, album = line:match("^([^\t]*)\t([^\t]*)\t([^\t]*)\t([^\t]*)$")
        if u == path then
            found = { title = title, artist = artist, album = album }
            break
        end
    end
    f:close()
    return found
end

return Nav
