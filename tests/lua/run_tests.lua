-- Offline tests for xphud_toliss_a32x.lua using the FlyWithLua mock.
--
--   lua5.4 tests/lua/run_tests.lua          (from the repository root)
--
-- Exits non-zero (raises an error) if any check fails.  These tests exercise
-- pure logic and the drawing code path; they do not replace the simulator test
-- matrix in TODO.md section 11.

local here = (arg and arg[0] or "tests/lua/run_tests.lua"):match("^(.*)[/\\]") or "."
here = here .. "/"
local SCRIPT = here .. "../../xphud_toliss_a32x.lua"
local mock = dofile(here .. "fwl_mock.lua")

local passed, failed = 0, 0
local function check(cond, name, detail)
    if cond then
        passed = passed + 1
    else
        failed = failed + 1
        print("FAIL: " .. name .. (detail and (" -- " .. tostring(detail)) or ""))
    end
end
local function close(a, b, eps) return math.abs(a - b) <= (eps or 1e-9) end

-- Scratch directory with the Output/preferences layout the script expects.
local scratch = os.tmpname()
os.remove(scratch)
scratch = scratch .. "_xphud"
assert(os.execute('mkdir -p "' .. scratch .. '/Output/preferences"'))
local PREFS = scratch .. "/Output/preferences/xphud_toliss_a32x.prefs"

local function new_sim(opts)
    opts = opts or {}
    opts.prefs_dir = scratch .. "/"
    local sim = mock.new(opts)
    sim.env.XPHUD_TEST_HOOKS = true
    sim.load(SCRIPT)
    return sim
end
local function write_file(path, text)
    local f = assert(io.open(path, "w")); f:write(text); f:close()
end
local function read_file(path)
    local f = io.open(path, "r"); if not f then return nil end
    local t = f:read("a"); f:close(); return t
end
local function exists(path) local f = io.open(path, "r"); if f then f:close() return true end return false end
local function has_log(sim, needle)
    for _, l in ipairs(sim.logs) do if l:find(needle, 1, true) then return true end end
    return false
end
local function count(calls, kind)
    local n = 0
    for _, c in ipairs(calls) do if kind == nil or c.kind == kind then n = n + 1 end end
    return n
end

-- ---------------------------------------------------------------- loading --
do
    local sim = new_sim()
    check(sim.env.xa32_test ~= nil, "test hooks exposed when requested")
    check(sim.commands["XPHUD_A32X/Toggle"], "toggle command registered")
    check(not has_log(sim, "error"), "no error logged at load", table.concat(sim.logs, " | "))
    local plain = mock.new({ prefs_dir = scratch .. "/" })
    plain.load(SCRIPT)
    check(plain.env.xa32_test == nil, "no test hooks without opt-in")
end

-- ------------------------------------------------------------ angle wraps --
do
    local t = new_sim().env.xa32_test
    for _, case in ipairs({
        { 0, 0, 0 }, { 360, 0, 0 }, { 361, 1, 1 }, { -1, 359, -1 }, { 180, 180, -180 },
        { 179, 179, 179 }, { -180, 180, -180 }, { 540, 180, -180 }, { -361, 359, -1 },
        { 719.5, 359.5, -0.5 },
    }) do
        check(close(t.wrap360(case[1]), case[2]), "wrap360(" .. case[1] .. ")", t.wrap360(case[1]))
        check(close(t.wrap180(case[1]), case[3]), "wrap180(" .. case[1] .. ")", t.wrap180(case[1]))
    end
    -- shortest-angle difference across north
    check(close(t.wrap180(1 - 359), 2), "wrap180 across north (1 - 359)")
    check(close(t.wrap180(359 - 1), -2), "wrap180 across north (359 - 1)")
end

-- ---------------------------------------------------- combiner geometry --
local function point_in_quad(px, py, q)     -- convex quad, either winding
    local sign
    for i = 1, 4 do
        local a, b = q[i], q[(i % 4) + 1]
        local cross = (b[1] - a[1]) * (py - a[2]) - (b[2] - a[2]) * (px - a[1])
        if cross ~= 0 then
            local s = cross > 0
            if sign == nil then sign = s elseif sign ~= s then return false end
        end
    end
    return true
end

do
    local sim = new_sim()
    local t = sim.env.xa32_test
    local DIST = { 45, 55, 60, 70, 85, 100, 120 }
    for _, d in ipairs(DIST) do
        t.cfg.eye_distance_cm = d
        local scale = t.eye_scale()
        for _, size in ipairs({ 300, 600, 1000 }) do
            local S = size * scale
            local g = t.assembly_geometry(960, 540, S, 1)
            -- The glass must enclose the whole symbology area at every distance.
            local safe = {
                { 960 - 0.5 * S, 540 - 0.5 * S }, { 960 + 0.5 * S, 540 - 0.5 * S },
                { 960 + 0.5 * S, 540 + 0.49 * S }, { 960 - 0.5 * S, 540 + 0.49 * S },
            }
            for i, p in ipairs(safe) do
                check(point_in_quad(p[1], p[2], g.glass),
                      string.format("glass encloses symbology corner %d (d=%d size=%d)", i, d, size))
            end
        end
    end

    -- Perspective: lower edge nearer the pilot -> wider than the upper edge, and
    -- the convergence grows as the eye distance shrinks.
    local function taper(d)
        t.cfg.eye_distance_cm = d
        local g = t.assembly_geometry(960, 540, 500, 1)
        local top = g.glass[2][1] - g.glass[1][1]
        local bottom = g.glass[3][1] - g.glass[4][1]
        return bottom / top
    end
    check(taper(70) > 1.02, "deployed glass is a trapezoid (bottom wider)", taper(70))
    check(taper(45) > taper(70) and taper(70) > taper(120), "perspective convergence grows when closer")

    -- Moving the combiner away shrinks the whole assembly.
    t.cfg.eye_distance_cm = 60; local s60 = t.eye_scale()
    t.cfg.eye_distance_cm = 90; local s90 = t.eye_scale()
    check(close(s60, 1.0) and s90 < s60, "eye scale: 1.0 at 60 cm and smaller when further")
    t.cfg.eye_distance_cm = 70
    check(t.eye_scale() < 1.0, "default distance sits further than the 60 cm reference")
    check(t.DEFAULTS.eye_distance_cm == 70, "default eye distance is 70 cm")

    -- Every projected point is finite through the whole deploy swing.
    for _, d in ipairs(DIST) do
        t.cfg.eye_distance_cm = d
        for sw = 0, 1, 0.125 do
            local g = t.assembly_geometry(960, 540, 400, sw)
            for _, p in ipairs(g.glass) do
                check(p[1] == p[1] and p[2] == p[2] and math.abs(p[1]) < 1e6 and math.abs(p[2]) < 1e6,
                      string.format("finite glass corner (d=%d swing=%.3f)", d, sw))
            end
        end
    end
end

-- ------------------------------------------------------------- drawing --
local function max_dark_alpha(calls)       -- strongest alpha among dark (hardware) fills
    local m = 0
    for _, c in ipairs(calls) do
        if c.kind == "tri" and c.r < 0.3 and c.g < 0.3 and c.b < 0.3 and c.a > m then m = c.a end
    end
    return m
end

do
    local sim = new_sim()
    local calls = sim.settle()
    check(count(calls) > 100, "approach scenario draws a populated HUD", count(calls))
    check(count(calls, "text") > 10, "symbology text is drawn")
    check(not has_log(sim, "draw error"), "no draw error", table.concat(sim.logs, " | "))
    local with_hw = count(calls)
    local hw_alpha = max_dark_alpha(calls)

    -- Hardware opacity is independent of the symbology brightness control.
    sim.env.xa32_test.cfg.hud_alpha = 0.2
    local dim = sim.frame(9.0)
    check(close(max_dark_alpha(dim), hw_alpha, 1e-6),
          "hardware opacity unaffected by symbology brightness", max_dark_alpha(dim) .. " vs " .. hw_alpha)
    sim.env.xa32_test.cfg.hud_alpha = 1.0

    sim.env.xa32_test.cfg.show_hardware = false
    local no_hw = count(sim.frame(10.0))
    check(no_hw < with_hw - 40, "disabling hardware removes its primitives", no_hw .. " vs " .. with_hw)
    sim.env.xa32_test.cfg.show_hardware = true

    sim.env.xa32_test.cfg.show_glass = false
    local no_glass = count(sim.frame(11.0))
    check(no_glass < with_hw, "disabling glass removes its primitives")
    sim.env.xa32_test.cfg.show_glass = true

    -- Night profile dims the hardware.
    sim.env.xa32_test.cfg.night_profile = true
    local night = max_dark_alpha(sim.frame(12.0))
    check(night < hw_alpha * 0.6, "night profile dims hardware", night .. " vs " .. hw_alpha)
end

do   -- unpowered aircraft: combiner visible, no symbology text except the unit plate
    local sim = new_sim({ datarefs = {}, strings = {} })
    local calls = sim.settle()
    check(count(calls, "tri") > 50, "unpowered: hardware and glass still drawn")
    check(count(calls, "text") <= 1, "unpowered: no symbology text", count(calls, "text"))
end

do   -- deploy / stow animation
    local sim = new_sim()
    local full = count(sim.settle())
    sim.env.xa32_toggle()                        -- stow
    local mid = sim.frame(8.4)
    check(count(mid) > 0, "stowing animation draws while moving")
    sim.frame(8.4 + 0.8)
    local done = sim.frame(8.4 + 2.0)
    check(count(done) == 0, "nothing drawn once stowed", count(done))
    sim.env.xa32_toggle()                        -- deploy again
    local t0 = 11.0
    local first = sim.frame(t0)
    local early = sim.frame(t0 + 0.15)
    local late = sim.frame(t0 + 3.0)
    check(count(late) == full, "deployed frame matches the original", count(late) .. " vs " .. full)
    check(count(early, "text") < count(late, "text"), "symbology fades in after the combiner swings down")
    check(count(first) <= count(early) + 200, "deploy start is well-formed")
end

do   -- calibration pattern replaces live symbology
    local sim = new_sim()
    sim.settle()
    local live_text = count(sim.frame(9.0), "text")
    sim.env.xa32_test.set_calibration(true)
    local cal = sim.frame(9.5)
    local found = false
    for _, c in ipairs(cal) do
        if c.kind == "text" and tostring(c.args[3]):find("CALIBRATION", 1, true) then found = true end
    end
    check(found, "calibration pattern labelled")
    check(count(cal, "text") < live_text, "calibration replaces live symbology")
    sim.env.xa32_test.set_calibration(false)
end

do   -- small screens do not error
    for _, size in ipairs({ { 1280, 720 }, { 800, 600 }, { 3840, 2160 } }) do
        local sim = new_sim({ width = size[1], height = size[2] })
        local calls = sim.settle()
        check(count(calls) > 100 and not has_log(sim, "draw error"),
              string.format("draws at %dx%d", size[1], size[2]))
    end
end

-- ----------------------------------------------------------- preferences --
do
    os.remove(PREFS)
    local sim = new_sim()
    local t = sim.env.xa32_test
    t.cfg.eye_distance_cm = 88
    t.cfg.theme = "classic"
    t.save_prefs()
    local text = read_file(PREFS)
    check(text and text:find("prefs_version=" .. t.PREFS_VERSION, 1, true), "saved prefs carry a version")
    check(text and text:find("eye_distance_cm=88", 1, true), "saved prefs include eye distance")
    check(text and text:find("# end of preferences", 1, true), "saved prefs end with a marker")
    check(not exists(PREFS .. ".tmp"), "no temporary file left after save")
    check(not (text or ""):find("mount_standoff_cm", 1, true), "retired setting is not written")

    -- round trip
    t.cfg.eye_distance_cm = 70; t.cfg.theme = "green"
    t.load_prefs()
    check(t.cfg.eye_distance_cm == 88 and t.cfg.theme == "classic", "preferences round-trip")

    -- overwriting an existing file works (the Windows rename path)
    t.cfg.eye_distance_cm = 52
    t.save_prefs()
    check((read_file(PREFS) or ""):find("eye_distance_cm=52", 1, true) ~= nil, "second save replaces the file")
    check(not exists(PREFS .. ".tmp"), "no temporary file after overwrite")
end

do   -- legacy (version 1) file is migrated
    write_file(PREFS, "# old\nsize=640\nhardware_alpha=0.72\nmount_standoff_cm=6.5\ntheme=modern\n")
    local sim = new_sim()
    local c = sim.env.xa32_test.cfg
    check(c.size == 640 and c.theme == "modern", "legacy values still applied")
    check(close(c.hardware_alpha, sim.env.xa32_test.DEFAULTS.hardware_alpha), "old default opacity adopts new default", c.hardware_alpha)
    check(c.mount_standoff_cm == nil, "retired key is not loaded")
    check(has_log(sim, "no end marker"), "legacy file without marker is noted")

    write_file(PREFS, "hardware_alpha=0.5\n")
    local sim2 = new_sim()
    check(close(sim2.env.xa32_test.cfg.hardware_alpha, 0.5), "customised opacity survives migration")
end

do   -- validation and recovery
    write_file(PREFS, table.concat({
        "prefs_version=2", "eye_distance_cm=999", "size=nan", "show_glass=maybe", "theme=neon",
        "line_w=3.5", "garbage line", "# end of preferences", "",
    }, "\n"))
    local sim = new_sim()
    local c = sim.env.xa32_test.cfg
    check(c.eye_distance_cm == 120, "out-of-range value clamped", c.eye_distance_cm)
    check(c.size == sim.env.xa32_test.DEFAULTS.size, "invalid number falls back to default")
    check(c.show_glass == true, "invalid boolean falls back to default")
    check(c.theme == "green", "invalid option falls back to default")
    check(c.line_w == 3.5, "valid values next to invalid ones still load")
    check(has_log(sim, "out-of-range preference"), "clamping is logged")
    check(has_log(sim, "invalid numeric preference"), "invalid number is logged")
    check(has_log(sim, "invalid boolean preference"), "invalid boolean is logged")
    check(has_log(sim, "invalid option preference"), "invalid option is logged")

    -- interrupted write: valid prefix still loads
    write_file(PREFS, "prefs_version=2\nline_w=4.5\nsize=7")
    local sim2 = new_sim()
    check(sim2.env.xa32_test.cfg.line_w == 4.5, "valid entries survive a truncated file")
    check(has_log(sim2, "no end marker"), "truncation is noted")

    write_file(PREFS, "prefs_version=99\nline_w=2\n# end of preferences\n")
    local sim3 = new_sim()
    check(has_log(sim3, "newer version"), "newer preference version is noted")
end


-- ------------------------------------------- runway / approach geometry --
do
    -- A small fake X-Plane tree: one custom pack without the airport and the
    -- default apt.dat containing it (plus neighbours that must not leak in).
    local function mkdir(path) assert(os.execute('mkdir -p "' .. path .. '"')) end
    mkdir(scratch .. "/Custom Scenery/PackA/Earth nav data")
    mkdir(scratch .. "/Resources/default scenery/default apt dat/Earth nav data")
    write_file(scratch .. "/Custom Scenery/scenery_packs.ini",
        "I\r\n1000 Version\r\nSCENERY_PACK Custom Scenery/PackA/\r\nSCENERY_PACK_DISABLED Custom Scenery/Off/\r\n"
        .. "SCENERY_PACK *GLOBAL_AIRPORTS*\r\n")
    write_file(scratch .. "/Custom Scenery/PackA/Earth nav data/apt.dat",
        "I\n1100 Test\n\n1 10 0 0 OTHR Other field\n100 30.00 1 0 0.25 1 2 1 18 10.0 10.0 0 0 2 0 0 0 36 10.01 10.0 0 0 2 0 0 0\n99\n")
    local RWY_ROW_09_27 = "100 45.72 1 0 0.25 1 2 1 09 47.00000000 -122.03000000 %s 0.00 2 0 0 0 "
        .. "27 47.00000000 -121.97000000 0.00 0.00 2 0 0 0\n"
    local function write_default_apt(disp, eol)
        local txt = "I\n1100 Version\n\n"
            .. "1 99 0 0 TESX Decoy field\n"
            .. "100 30.00 1 0 0.25 1 2 1 05 47.50 -122.0 0 0 2 0 0 0 23 47.51 -121.99 0 0 2 0 0 0\n"
            .. "1 100 1 0 TEST Test International\n"
            .. "1302 datum_lat 47.0\n"
            .. string.format(RWY_ROW_09_27, disp)
            .. "100 45.72 1 0 0.25 1 2 1 16 46.99 -122.0 0 0 2 0 0 0 34 46.98 -122.0 0 0 2 0 0 0\n"
            .. "110 2 0.25 0 Apron\n"
            .. "1 101 0 0 ZZZZ After field\n"
            .. "100 30.00 1 0 0.25 1 2 1 01 20.0 20.0 0 0 2 0 0 0 19 20.01 20.0 0 0 2 0 0 0\n99\n"
        if eol then txt = txt:gsub("\n", eol) end
        write_file(scratch .. "/Resources/default scenery/default apt dat/Earth nav data/apt.dat", txt)
    end
    write_default_apt("0.00")

    local NAV = {
        { type = 8, lat = 47.0, lon = -121.966, h = 100, freq = 11030, hdg = 90, id = "IXYZ",
          name = "TEST 09 ILS-cat-I" },
        { type = 32, lat = 47.00108, lon = -122.0261, h = 100, freq = 11030, hdg = 300090.0, id = "IXYZ",
          name = "TEST 09 GS" },
        { type = 8, lat = 40.0, lon = -100.0, h = 500, freq = 11030, hdg = 180, id = "IFAR",
          name = "FARX 18 ILS-cat-I" },
        { type = 1, lat = 47.0, lon = -122.0, h = 100, freq = 0, hdg = 0, id = "TEST", name = "Test International" },
    }
    local function approach_refs()
        local r = {}
        for k, v in pairs(mock.SCENARIO_APPROACH) do r[k] = v end
        return r
    end
    local function approach_sim(over)
        local d = approach_refs()
        local H = 100 + 5296 * math.tan(math.rad(3))
        d["sim/flightmodel/position/latitude"] = 47.0
        d["sim/flightmodel/position/longitude"] = -122.0958
        d["sim/flightmodel/position/elevation"] = H
        d["sim/flightmodel/position/true_psi"] = 90
        d["sim/flightmodel/position/true_theta"] = 0
        d["sim/flightmodel/position/true_phi"] = 0
        d["sim/cockpit2/radios/actuators/nav1_frequency_hz"] = 11030
        d["sim/cockpit2/radios/actuators/HSI_source_select_pilot"] = 0
        d["sim/flightmodel/position/local_vx"] = 70; d["sim/flightmodel/position/local_vz"] = 0
        d["sim/flightmodel/position/psi"] = 90
        for k, v in pairs(over or {}) do d[k] = v end
        local sim = new_sim({ datarefs = d, nav = NAV })
        return sim
    end
    local function settle_rwy(sim)
        sim.settle()
        for i = 1, 400 do
            sim.frame(10 + i * 0.05)
            if sim.env.xa32_test.RWY.geo and sim.env.xa32_test.RWY.geo.complete then break end
        end
        return sim.env.xa32_test
    end

    -- the receiver frequency may arrive in another unit; the ILS must still resolve
    for _, raw in ipairs({ 110300, 11030000, 110300000 }) do
        local sim = approach_sim({ ["sim/cockpit2/radios/actuators/nav1_frequency_hz"] = raw })
        local T = settle_rwy(sim)
        check(T.D.nav1_freq == 11030 and T.RWY.geo and T.RWY.geo.complete,
              "ILS resolves when the sim reports the frequency as " .. raw, T.RWY.status)
    end
    -- wrong / unusable frequency on the first dataref: the second candidate in the ILS band wins
    do
        local sim = approach_sim({ ["sim/cockpit2/radios/actuators/nav1_frequency_hz"] = 11695,
                                   ["sim/cockpit/radios/nav1_freq_hz"] = 11030 })
        local T = settle_rwy(sim)
        check(T.D.nav1_freq == 11030 and T.RWY.geo and T.RWY.geo.complete, "ILS-band candidate preferred over a VOR frequency", T.RWY.status)
    end
    -- ToLiss ILS1 as a string: ident or frequency text
    do
        local sim = approach_sim({ ["sim/cockpit2/radios/actuators/nav1_frequency_hz"] = 11695 })
        sim.strings["AirbusFBW/ILS1"] = "IXYZ"
        local T = settle_rwy(sim)
        check(T.RWY.geo and T.RWY.mode == "ident", "ToLiss ILS1 string ident resolves the ILS", T.RWY.status)
        local sim2 = approach_sim({ ["sim/cockpit2/radios/actuators/nav1_frequency_hz"] = 11695 })
        sim2.strings["AirbusFBW/ILS1"] = "110.30"
        local T2 = settle_rwy(sim2)
        check(T2.RWY.geo and T2.RWY.mode == "freq", "ToLiss ILS1 string frequency resolves the ILS", T2.RWY.status)
    end
    -- ident fallback needs an exact ident (a VOR called PDT must not pull in a far ILS)
    do
        local sim = approach_sim({ ["sim/cockpit2/radios/actuators/nav1_frequency_hz"] = 11695 })
        sim.strings["sim/cockpit2/radios/indicators/nav1_nav_id"] = "XY"
        local T = settle_rwy(sim)
        check(not T.RWY.geo, "partial ident does not resolve an ILS", T.RWY.status)
        local sim2 = approach_sim({ ["sim/cockpit2/radios/actuators/nav1_frequency_hz"] = 11695 })
        sim2.strings["sim/cockpit2/radios/indicators/nav1_nav_id"] = "XYZ"
        local T2 = settle_rwy(sim2)
        check(T2.RWY.geo ~= nil, "ident without the leading I matches the ILS ident", T2.RWY.status)
    end
    -- ILS only in standby: hint
    do
        local sim = approach_sim({ ["sim/cockpit2/radios/actuators/nav1_frequency_hz"] = 11695,
                                   ["sim/cockpit2/radios/actuators/nav1_standby_frequency_hz"] = 11030,
                                   ["AirbusFBW/LOConCapt"] = 0, ["AirbusFBW/ILSonCapt"] = 0 })
        sim.settle(); for i = 1, 40 do sim.frame(10 + i * 0.05) end
        local T = sim.env.xa32_test
        check(T.RWY.hint and T.RWY.hint:find("STANDBY"), "ILS in standby only produces a hint", T.RWY.hint)
    end
    -- ToLiss ILS1 dataref as a frequency candidate
    do
        local sim = approach_sim({ ["sim/cockpit2/radios/actuators/nav1_frequency_hz"] = 11695,
                                   ["AirbusFBW/ILS1"] = 110.30 })
        local T = settle_rwy(sim)
        check(T.D.nav1_freq == 11030 and T.RWY.geo and T.RWY.geo.complete, "AirbusFBW/ILS1 used as a frequency candidate", T.RWY.status)
    end
    -- no ILS-band frequency at all: the receiver ident resolves it
    do
        local sim = approach_sim({ ["sim/cockpit2/radios/actuators/nav1_frequency_hz"] = 11695 })
        sim.strings["sim/cockpit2/radios/indicators/nav1_nav_id"] = "IXYZ"
        local T = settle_rwy(sim)
        check(T.RWY.mode == "ident" and T.RWY.geo and T.RWY.geo.complete, "receiver ident fallback resolves the ILS", T.RWY.status .. "/" .. tostring(T.RWY.mode))
        check(T.RWY.status:find("%(ID%)") ~= nil, "ident fallback is flagged in the status", T.RWY.status)
    end
    -- nothing tuned but the aircraft reports an active localizer: nearest ILS, flagged
    do
        local sim = approach_sim({ ["sim/cockpit2/radios/actuators/nav1_frequency_hz"] = 11695,
                                   ["AirbusFBW/LOConCapt"] = 1 })
        local T = settle_rwy(sim)
        check(T.RWY.mode == "nearest" and T.RWY.status:find("NEAREST") ~= nil, "nearest-ILS fallback when LOC is active", T.RWY.status .. "/" .. tostring(T.RWY.mode))
    end
    -- nothing tuned and no LOC: stays off
    do
        local sim = approach_sim({ ["sim/cockpit2/radios/actuators/nav1_frequency_hz"] = 11695,
                                   ["AirbusFBW/LOConCapt"] = 0, ["AirbusFBW/ILSonCapt"] = 0 })
        sim.settle(); for i = 1, 40 do sim.frame(10 + i * 0.05) end
        local T = sim.env.xa32_test
        check(T.RWY.status == "NO ILS FREQ" and not T.RWY.geo, "no ILS, no LOC: runway stays off", T.RWY.status)
    end
    -- pure helpers --------------------------------------------------------
    do
        local T = new_sim().env.xa32_test.RWT
        local ang, brg = T.decode_gs(300122.53125)
        check(close(ang, 3.00, 1e-9) and close(brg, 122.53125, 1e-3), "glideslope heading decoded", ang .. "/" .. brg)
        local a2 = T.decode_gs(275090.0)
        check(close(a2, 2.75, 1e-9), "glideslope 2.75 deg decoded")
        local icao, rwy = T.parse_ils_name("KSEA 16L ILS-cat-I")
        check(icao == "KSEA" and rwy == "16L", "ILS name parsed", tostring(icao) .. tostring(rwy))
        icao, rwy = T.parse_ils_name("LEMD 9 LOC")
        check(icao == "LEMD" and rwy == "09", "single-digit runway normalised")
        check(T.parse_ils_name("garbage") == nil, "unparseable ILS name gives nil")
        local r = T.apt_parse_runway(RWY_ROW_09_27:format("120.0"))
        check(r and close(r.width, 45.72) and r.e[1].num == "09" and close(r.e[1].disp, 120)
              and close(r.e[2].lon, -121.97), "apt.dat runway row parsed")
        check(T.apt_parse_runway("100 bad") == nil, "short runway row rejected")
        -- geodesy: 1 deg of longitude at 47N, and destination round trip
        local e, n = T.geo_en(47, -122, 47, -121)
        check(close(e, 75990, 150) and close(n, 0, 1e-6), "planar east offset at 47N", e)
        local la, lo = T.en_geo(47, -122, 5000, -3000)
        local e2, n2 = T.geo_en(47, -122, la, lo)
        check(close(e2, 5000, 1e-6) and close(n2, -3000, 1e-6), "planar frame round-trips exactly", e2 .. "," .. n2)
        local ecef = T.geo_ecef(0, 0, 0)
        check(close(ecef[1], 6378137, 1e-6) and close(ecef[2], 0, 1e-6), "ECEF of lat 0 / lon 0 is on the equator")
        local la0, lo0 = T.en_geo(47, -122, 0, 0)
        check(la0 == 47 and lo0 == -122, "zero offset returns the origin")
    end

    -- apt.dat scanner: every chunk size, both line endings, no leakage ------
    for _, eol in ipairs({ false, "\r\n" }) do
        write_default_apt("0.00", eol)
        for _, chunk in ipairs({ 5, 17, 64, 333, 1048576 }) do
            local T = new_sim().env.xa32_test
            T.RWT.set_apt_chunk(chunk)
            local job = T.RWT.apt_new_job("TEST", { scratch .. "/Resources/default scenery/default apt dat/Earth nav data/apt.dat" })
            local guard = 0
            while not job.done and guard < 100000 do T.RWT.apt_step(job); guard = guard + 1 end
            local label = string.format("chunk %d %s", chunk, eol and "CRLF" or "LF")
            check(job.done and job.found, "airport found, " .. label)
            check(#job.rows == 2, "only TEST runways collected, " .. label, #job.rows)
            check(job.rows[1] and job.rows[1].e[1].num == "09", "first runway is 09/27, " .. label)
        end
    end
    write_default_apt("0.00")
    do
        local T = new_sim().env.xa32_test
        local list = T.RWT.apt_sources()
        check(#list == 3 and list[1]:find("PackA/Earth nav data/apt.dat", 1, true)
              and list[2]:find("Global Scenery/Global Airports/Earth nav data/apt.dat", 1, true)
              and list[3]:find("default apt dat", 1, true), "apt.dat priority list follows scenery_packs.ini",
              table.concat(list, "|"))
        -- X-Plane 12 layout: the airport lives only in Global Scenery/Global Airports
        os.execute('mkdir -p "' .. scratch .. '/Global Scenery/Global Airports/Earth nav data"')
        write_file(scratch .. "/Global Scenery/Global Airports/Earth nav data/apt.dat",
            "I\n1100 Test\n\n1 667 1 0 LEMD Madrid Barajas\n100 45.00 1 0 0.25 1 2 1 18L 40.50 -3.57 0 0 2 0 0 0 36R 40.52 -3.57 0 0 2 0 0 0\n99\n")
        local jobm = T.RWT.apt_new_job("LEMD", list)
        local g2 = 0
        while not jobm.done and g2 < 100 do T.RWT.apt_step(jobm); g2 = g2 + 1 end
        check(jobm.found and #jobm.rows == 1 and jobm.src:find("Global Airports", 1, true), "airport found in Global Airports apt.dat (XP12)")
        local job = T.RWT.apt_new_job("NOPE", list)
        local guard = 0
        while not job.done and guard < 100 do T.RWT.apt_step(job); guard = guard + 1 end
        check(job.done and not job.found, "unknown airport ends the scan as not found")
        local job2 = T.RWT.apt_new_job("OTHR", list)
        guard = 0
        while not job2.done and guard < 100 do T.RWT.apt_step(job2); guard = guard + 1 end
        check(job2.found and job2.rows[1].e[1].num == "18", "custom scenery pack wins before the default file")
    end

    -- full pipeline: nav database -> apt.dat -> geometry --------------------
    do
        local sim = approach_sim()
        local T = settle_rwy(sim)
        local R = T.RWY
        check(R.ils and R.ils.loc.id == "IXYZ", "nearest ILS on the tuned frequency chosen (not the far one)",
              R.ils and R.ils.loc.id)
        check(R.ils and R.ils.gs and close(R.ils.gs.angle, 3.0, 1e-6), "glideslope paired and decoded")
        check(R.geo and R.geo.complete and R.geo.rwy, "runway geometry resolved", R.status)
        local r = R.geo and R.geo.rwy
        if r then
            check(r.num == "09", "runway end 09 selected", r.num)
            check(close(r.len, 4559, 12), "runway length from apt.dat ends", r.len)
            check(close(r.width, 45.72, 1e-6) and r.disp == 0, "runway width and threshold")
            check(close(r.slope, 0, 1e-9), "equal elevations give a flat runway")
        end
        check(R.rx == 1, "NAV1 receiver used by default")

        -- projection: touchdown point on a 3 deg path, level wings
        local g = R.geo
        local function angles(lat, lon, elev, psi, th, ph, eye)
            local cam = T.RWT.make_camera(lat, lon, elev, psi, th, ph, eye or { 0, 0, 0 })
            local x, y, z = cam(g.td)
            return math.deg(math.atan(y, x)), math.deg(math.atan(z, x)), x
        end
        local H = 100 + 5296 * math.tan(math.rad(3))
        do   -- projection scale: ladder vs simulator FOV
            local D, cfg2 = T.D, T.cfg
            local f0, m0 = D.fov, cfg2.rwy_scale
            cfg2.rwy_scale = "ladder"
            local F1, x1, y1, m1 = T.RWT.rwy_projection(500, 400, 1000, 1920, 1080)
            check(m1 == "ladder" and x1 == 500 and y1 == 400, "ladder mode centres on the HUD")
            cfg2.rwy_scale = "fov_h"; D.fov = 90
            local F2, x2, y2, m2 = T.RWT.rwy_projection(500, 400, 1000, 1920, 1080)
            check(m2 == "fov_h" and close(F2, 960, 1e-6) and x2 == 960 and y2 == 540,
                  "90 deg horizontal FOV on 1920 px gives F = 960 px, centred on the screen", F2)
            cfg2.rwy_scale = "fov_v"; D.fov = 60
            local F3 = T.RWT.rwy_projection(500, 400, 1000, 1920, 1080)
            check(close(F3, 540 / math.tan(math.rad(30)), 1e-6), "vertical FOV uses half the screen height", F3)
            D.fov = nil
            local _, _, _, m4 = T.RWT.rwy_projection(500, 400, 1000, 1920, 1080)
            check(m4 == "ladder", "missing FOV falls back to the ladder scale")
            D.fov = 400
            local _, _, _, m5 = T.RWT.rwy_projection(500, 400, 1000, 1920, 1080)
            check(m5 == "ladder", "implausible FOV falls back to the ladder scale")
            D.fov, cfg2.rwy_scale = f0, m0
        end
        do   -- phase declutter
            local D, f = T.D, T.RWT.rwy_declutter
            local a0, g0 = D.agl, D.gs_kt
            D.agl, D.gs_kt = 0.5, 3
            check(f() == true, "parked / taxiing hides the runway")
            D.agl, D.gs_kt = 0.5, 120
            check(f() == false, "take-off roll keeps the runway")
            D.agl, D.gs_kt = 6000, 250
            check(f() == true, "high altitude hides a merely tuned ILS")
            D.agl, D.gs_kt = 300, 140
            check(f() == false, "approach keeps the runway")
            D.agl = nil
            check(f() == false, "unknown height never hides by guesswork")
            D.agl, D.gs_kt = a0, g0
        end
        do   -- geometric LOC / GS deviation (cross-check for the sim's own dots)
            local d0 = T.RWT.geo_deviation(R.ils, 47.0, -122.0958, H)
            check(d0 and math.abs(d0.loc_deg) < 0.03, "on the extended axis the geometric LOC deviation is ~0", d0 and d0.loc_deg)
            check(d0 and d0.gs_deg and math.abs(d0.gs_deg) < 0.1, "on the 3 deg path the geometric GS deviation is ~0", d0 and d0.gs_deg)
            local la, lo = T.RWT.en_geo(47.0, -122.0958, 0, 200)   -- 200 m north = left of an eastbound course
            local d1 = T.RWT.geo_deviation(R.ils, la, lo, H)
            check(d1 and d1.loc_deg < -0.5, "aircraft left of the course gives a negative LOC deviation", d1 and d1.loc_deg)
            local d2 = T.RWT.geo_deviation(R.ils, 47.0, -122.0958, H + 100)
            check(d2 and d2.gs_deg and d2.gs_deg > 0.5, "aircraft above the path gives a positive GS deviation", d2 and d2.gs_deg)
            local lb, lbo = T.RWT.en_geo(47.0, -122.0958, 12000, 0)  -- well past the antenna
            check(T.RWT.geo_deviation(R.ils, lb, lbo, H) == nil, "no deviation once past the LOC antenna")
            check(T.RWT.geo_deviation(nil, 47, -122, 0) == nil, "no ILS gives no deviation")
        end
        local az, el = angles(47.0, -122.0958, H, 90, 0, 0)
        -- A point due east on the same parallel lies 0.5 * dlon * sin(lat) = 0.0255 deg
        -- off the initial great-circle bearing (meridian convergence): physical, not an error.
        check(math.abs(az) < 0.04, "touchdown point on the nose line in azimuth", az)
        check(math.abs(el - (-3.0238)) < 0.03, "touchdown point 3 deg below the horizon (+curvature)", el)
        local az5, el5 = angles(47.0, -122.0958, H, 90, 5, 0)
        check(math.abs(el5 - (el - 5)) < 0.05, "pitching up 5 deg lowers the point by 5 deg", el5)
        local az2 = angles(47.0, -122.0958, H, 95, 0, 0)
        check(math.abs(az2 - (-5)) < 0.05, "heading right 5 deg puts the point 5 deg left", az2)
        -- roll: same angular distance from the boresight, rotated
        local cam0 = T.RWT.make_camera(47.0, -122.0958, H, 90, 0, 0, { 0, 0, 0 })
        local cam30 = T.RWT.make_camera(47.0, -122.0958, H, 90, 0, 30, { 0, 0, 0 })
        local x0, y0, z0 = cam0(g.td)
        local x3, y3, z3 = cam30(g.td)
        check(close(math.sqrt(y0 * y0 + z0 * z0), math.sqrt(y3 * y3 + z3 * z3), 1e-6), "roll keeps the off-boresight distance")
        check(y3 > 0.01 * x3, "right wing down swings a below-horizon point to the right (world turns anticlockwise)", y3)
        -- eye 2 m higher sees the point lower
        local _, el_hi = angles(47.0, -122.0958, H, 90, 0, 0, { 0, 0, 2 })
        check(el_hi < el, "raising the eye lowers the touchdown point")
        -- a point behind the eye is rejected by the near-plane clip
        local pa, pb = T.RWT.clip_seg_near({ -10, 0, 0 }, { -5, 1, 1 })
        check(pa == nil, "segment wholly behind the eye is dropped")
        pa, pb = T.RWT.clip_seg_near({ -10, 0, 0 }, { 10, 0, 0 })
        check(pa and close(pa[1], 2.0, 1e-9), "segment crossing the eye plane is cut at the near plane")

        -- runway corners are where the apt.dat ends are
        local cam = T.RWT.make_camera(47.0, -122.0958, H, 90, 0, 0, { 0, 0, 0 })
        local xt, yt = cam(r.t_c)
        local xb2 = cam(r.b_c)
        check(close(xb2 - xt, r.land_len, 15), "far end is land_len beyond the threshold", xb2 - xt)
        local _, yl = cam(r.t_l)
        local _, yr = cam(r.t_r)
        check(close(yr - yl, 45.72, 0.5), "threshold bar is runway-width wide", yr - yl)
    end

    -- displaced threshold + slope ------------------------------------------
    do
        write_default_apt("300.00")
        local NAV2 = {}
        for i, n in ipairs(NAV) do NAV2[i] = {}; for k, v in pairs(n) do NAV2[i][k] = v end end
        NAV2[1].h = 107                                  -- localizer 7 m higher than the GS: rising runway
        local d = approach_refs()
        d["sim/flightmodel/position/latitude"] = 47.0; d["sim/flightmodel/position/longitude"] = -122.0958
        d["sim/flightmodel/position/elevation"] = 400; d["sim/flightmodel/position/true_psi"] = 90
        d["sim/flightmodel/position/true_theta"] = 0; d["sim/flightmodel/position/true_phi"] = 0
        d["sim/cockpit2/radios/actuators/nav1_frequency_hz"] = 11030
        local sim = new_sim({ datarefs = d, nav = NAV2 })
        local T = settle_rwy(sim)
        local r = T.RWY.geo and T.RWY.geo.rwy
        check(r and close(r.disp, 300, 1e-9) and close(r.land_len, r.len - 300, 1e-6), "displaced threshold applied", r and r.disp)
        check(r and r.slope > 0.001 and r.slope < 0.004, "gradient from GS and LOC elevations", r and r.slope)
        write_default_apt("0.00")
    end

    -- receiver selection and failure modes -----------------------------------
    do
        local sim = approach_sim({ ["sim/cockpit2/radios/actuators/nav1_frequency_hz"] = 11500,
                                   ["sim/cockpit2/radios/actuators/nav2_frequency_hz"] = 11030,
                                   ["sim/cockpit2/radios/actuators/HSI_source_select_pilot"] = 1 })
        local T = settle_rwy(sim)
        check(T.RWY.rx == 2 and T.RWY.ils and T.RWY.ils.loc.id == "IXYZ", "HSI source NAV2 selects the NAV2 ILS")
        T.cfg.rwy_nav_source = "nav1"
        sim.frame(60)
        check(T.RWY.rx == 1 and T.RWY.ils == nil and T.RWY.status == "NO ILS FREQ", "forced NAV1 (non-ILS frequency) shows no ILS", T.RWY.status)
    end
    do
        local sim = approach_sim({ ["sim/cockpit2/radios/actuators/nav1_frequency_hz"] = 10950 })
        sim.settle()
        for i = 1, 5 do sim.frame(20 + i * 6) end
        check(sim.env.xa32_test.RWY.status == "NO ILS ON FREQ", "tuned frequency without an ILS is reported",
              sim.env.xa32_test.RWY.status)
    end
    do
        os.remove(scratch .. "/Resources/default scenery/default apt dat/Earth nav data/apt.dat")
        local sim = approach_sim()
        local T = settle_rwy(sim)
        check(T.RWY.geo and T.RWY.geo.td and not T.RWY.geo.rwy, "without apt.dat only the ILS axis and touchdown point remain")
        check((T.RWY.status or ""):find("NO AIRPORT DATA", 1, true) ~= nil, "missing airport data is flagged", T.RWY.status)
        local calls = sim.frame(300)
        check(count(calls) > 0 and not has_log(sim, "error"), "HUD keeps drawing without runway data",
              table.concat(sim.logs, " | "))
        -- secondary source: CIFP thresholds when no apt.dat has the airport
        os.execute('mkdir -p "' .. scratch .. '/Custom Data/CIFP"')
        write_file(scratch .. "/Custom Data/CIFP/TEST.dat",
            "RWY:RW09,+0000,      ,00100, ,    , ,   ;N47000000,W122014800,0000;\r\n"
            .. "RWY:RW27,+0000,      ,00100, ,    , ,   ;N47000000,W121581200,0000;\r\n")
        local sim2 = approach_sim()
        local T2 = settle_rwy(sim2)
        check(T2.RWY.geo and T2.RWY.geo.rwy and (T2.RWY.status or ""):find("(CIFP)", 1, true) ~= nil,
              "CIFP thresholds give the runway when no apt.dat has it", T2.RWY.status)
        os.remove(scratch .. "/Custom Data/CIFP/TEST.dat")
        write_default_apt("0.00")
    end
    do   -- CIFP parser on the real LEMD records
        local T = new_sim().env.xa32_test
        os.execute('mkdir -p "' .. scratch .. '/Custom Data/CIFP"')
        write_file(scratch .. "/Custom Data/CIFP/LEMD.dat",
            "RWY:RW14L,-0569,      ,01942, ,    , ,   ;N40294171,W003332833,0000;\n"
            .. "RWY:RW14R,-0618,      ,01995, ,    , ,   ;N40290550,W003343364,0000;\n"
            .. "RWY:RW18L,+0203,      ,01922, ,IML ,3,   ;N40314122,W003333368,1640;\n"
            .. "RWY:RW18R,-0054,      ,01991, ,IMR ,3,   ;N40312240,W003342927,2670;\n"
            .. "RWY:RW32L,+0618,      ,01933, ,MAA ,3,   ;N40274710,W003331402,3045;\n"
            .. "RWY:RW32R,+0569,      ,01886, ,MBB ,3,   ;N40282485,W003321030,1640;\n"
            .. "RWY:RW36L,+0054,      ,01985, ,    , ,   ;N40293332,W003342864,0000;\n"
            .. "RWY:RW36R,-0203,      ,01942, ,    , ,   ;N40300397,W003333315,0000;\n")
        local rows = T.RWT.cifp_rows("LEMD")
        check(rows and #rows == 4, "CIFP LEMD pairs eight thresholds into four runways", rows and #rows)
        if rows then
            local e = rows[1].e
            check(e[1].num == "14L" and e[2].num == "32R" and close(e[1].lat, 40.49492, 1e-4)
                  and close(e[1].lon, -3.55787, 1e-4), "CIFP coordinates decode (DMS with hundredths)")
        end
        check(T.RWT.cifp_rows("NONE") == nil, "missing CIFP file returns nil")
        os.remove(scratch .. "/Custom Data/CIFP/LEMD.dat")
    end

    -- drawing ---------------------------------------------------------------
    do
        local sim = approach_sim()
        local T = settle_rwy(sim)
        local with = sim.frame(400)
        T.cfg.show_rwy = false
        local without = sim.frame(401)
        check(count(with, "line") > count(without, "line") + 20, "runway adds line primitives",
              count(with, "line") .. " vs " .. count(without, "line"))
        check(count(with, "tri") > count(without, "tri"), "runway adds fill triangles")
        T.cfg.show_rwy = true
        T.cfg.rwy_fill = false
        local nofill = sim.frame(402)
        check(count(nofill, "tri") == count(without, "tri"), "fill can be switched off")
        check(not has_log(sim, "error"), "no error while drawing the runway", table.concat(sim.logs, " | "))
        -- a range limit hides everything
        T.cfg.rwy_fill = true
        T.cfg.rwy_range_nm = 1
        local far = sim.frame(403)
        check(count(far, "line") == count(without, "line"), "runway hidden beyond the configured range")
        -- FOV projection mode draws without errors and reports its mode
        T.cfg.rwy_range_nm = 15
        T.cfg.rwy_scale = "fov_h"; sim.datarefs["sim/graphics/view/field_of_view_deg"] = 70
        local fovf = sim.frame(404)
        check(not has_log(sim, "error") and count(fovf, "line") > 0, "fov_h projection draws without errors")
        check(T.RWY.proj == "fov_h", "projection mode reported", T.RWY.proj)
        T.cfg.rwy_scale = "ladder"
    end

    -- clipping -----------------------------------------------------------------
    do
        local T = new_sim().env.xa32_test.RWT
        local win = { 0, 0, 100, 100 }
        local x1, y1, x2, y2 = T.clip_line(win, -50, 50, 150, 50)
        check(x1 == 0 and x2 == 100 and y1 == 50, "line clipped to the window edges")
        check(T.clip_line(win, -50, -50, -10, 200) == nil, "line wholly outside is dropped")
        local ax, ay, bx, by = T.clip_line(win, 10, 10, 90, 90)
        check(ax == 10 and bx == 90, "line inside is untouched")
        local poly = T.clip_poly_rect({ { -50, -50 }, { 150, -50 }, { 150, 150 }, { -50, 150 } }, win)
        local area = 0
        for i = 1, #poly do
            local a, b = poly[i], poly[(i % #poly) + 1]
            area = area + (a[1] * b[2] - b[1] * a[2])
        end
        check(close(math.abs(area) / 2, 10000, 1e-6), "polygon clipped to the window area", area)
        check(#T.clip_poly_rect({ { 200, 200 }, { 300, 200 }, { 300, 300 } }, win) == 0, "polygon outside is dropped")
    end
end

-- Every element group is isolated: an error in one must not blank the others.
do
    local sim = new_sim()
    sim.settle()
    local base = count(sim.frame(9), "line")
    local t = sim.env.xa32_test
    sim.env.draw_circle_boom = true
    local real = sim.env.graphics.draw_circle
    sim.env.graphics.draw_circle = function() error("boom") end
    local calls = sim.frame(9.1)
    sim.env.graphics.draw_circle = real
    check(count(calls, "line") > base * 0.5, "an error in one element group does not blank the HUD", count(calls, "line") .. "/" .. base)
    check(has_log(sim, "error (1)"), "group error is logged")
end

-- Missing drawing API: the HUD disables itself once, quietly.
do
    local sim = mock.new({ prefs_dir = scratch .. "/" })
    sim.env.graphics.draw_triangle = nil
    sim.load(SCRIPT)
    sim.settle()
    check(#sim.frame(9) == 0, "HUD stays off when a required drawing function is missing")
    check(has_log(sim, "required FlyWithLua API missing"), "missing drawing API is logged")
end


-- ---------------------------------------------------- data model / states --
do
    local sim = new_sim()
    local T = sim.env.xa32_test
    sim.settle()
    -- catalogue completeness: every active input has a unit, range and evidence level
    local missing = {}
    for _, e in ipairs(T.INPUTS) do
        local m = T.INPUT_META[e[1]]
        if not (m and m[1] and m[4]) then missing[#missing + 1] = e[1] end
    end
    check(#missing == 0, "every INPUTS key has unit + evidence level in INPUT_META", table.concat(missing, ","))
    for k in pairs(T.INPUT_META) do
        local found = false
        for _, e in ipairs(T.INPUTS) do if e[1] == k then found = true end end
        if not found then check(false, "INPUT_META has no INPUTS entry for " .. k) end
    end
    check(T.STATE.ias == "VALID", "live value is VALID", T.STATE.ias)
    check(T.STATE.hdg_rel_trk == "MISSING", "unresolved path is MISSING", T.STATE.hdg_rel_trk)
    -- a legitimate zero is VALID_ZERO, not invalid
    sim.datarefs["AirbusFBW/LOCvalCapt"] = 0
    sim.frame(500)
    check(T.STATE.loc_val_t == "VALID_ZERO" and T.D.loc_val_t == 0, "0 dots is a valid measurement", T.STATE.loc_val_t)
    -- sentinel / out of range values are rejected, with a reason
    sim.datarefs["AirbusFBW/IASCapt"] = 99999
    sim.frame(501)
    check(T.D.ias == nil and T.STATE.ias == "OUT_OF_RANGE", "99999 kt sentinel rejected", T.STATE.ias)
    check(T.REJECT.ias and T.REJECT.ias:find("range"), "reject reason recorded", T.REJECT.ias)
    sim.datarefs["AirbusFBW/IASCapt"] = 0 / 0
    sim.frame(502)
    check(T.D.ias == nil and T.REJECT.ias == "NaN/inf", "NaN rejected", T.REJECT.ias)
    sim.datarefs["AirbusFBW/IASCapt"] = 142
    sim.frame(503)
    check(T.D.ias == 142 and T.STATE.ias == "VALID", "recovers when the value is sane again")
    -- age telemetry: last-change time only moves when the value changes
    local t0 = T.LAST_CHANGE.ias
    sim.time = sim.time + 5
    sim.frame(504)
    check(T.LAST_CHANGE.ias == t0, "unchanged value keeps its last-change time")
    sim.datarefs["AirbusFBW/IASCapt"] = 143
    sim.time = sim.time + 1
    sim.frame(505)
    check(T.LAST_CHANGE.ias ~= t0, "changed value refreshes the last-change time")
end

-- NAV frequency unit normalisation (10 kHz / kHz / 10 Hz / Hz / MHz all -> 11030)
do
    local sim = new_sim(); local T = sim.env.xa32_test
    for _, raw in ipairs({ 11030, 110300, 11030000, 110300000, 110.3 }) do
        check(T.norm_nav_freq(raw) == 11030, "frequency " .. raw .. " normalises to 11030", T.norm_nav_freq(raw))
    end
    check(T.norm_nav_freq(0) == nil and T.norm_nav_freq(-5) == nil, "zero / negative frequency is not a frequency")
end

-- aircraft change: caches dropped and runway layer restarted
do
    local sim = new_sim()
    local T = sim.env.xa32_test
    sim.strings["sim/aircraft/view/acf_ICAO"] = "A20N"
    sim.strings["sim/aircraft/view/acf_descrip"] = "ToLiss A320neo"
    sim.settle()
    check(T.aircraft_watch() == false, "first sighting is not a change")
    check(T.aircraft_watch() == false, "same aircraft is not a change")
    sim.strings["sim/aircraft/view/acf_ICAO"] = "B738"
    sim.set_time(sim.time + 0.1)                       -- the mock refreshes string bindings with the clock
    check(T.aircraft_watch() == true, "ICAO change detected")
    check(T.aircraft_watch() == false, "change reported once")
    sim.frame(520)
    check(T.STATE.ias ~= nil, "datarefs re-resolve after the change")
end

os.remove(PREFS)
os.remove(PREFS .. ".tmp")
os.execute('rm -rf "' .. scratch .. '"')

print(string.format("lua tests: %d passed, %d failed", passed, failed))
if failed > 0 then error(string.format("%d Lua test(s) failed", failed)) end
