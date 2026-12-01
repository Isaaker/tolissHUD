# Testing XPHUD ToLiss A32X

Two kinds of test exist. **Offline tests** run without the simulator and guard the logic. **Simulator tests** are what actually decide whether a feature is accurate (`TODO.md` section 11); nothing is "done" without one.

## 1. Offline tests

```
lua5.4 tests/lua/run_tests.lua          # logic, geometry, drawing, preferences
python3 -m unittest discover -s tests   # release tooling
python3 tools/preview_hud.py out.png    # picture of the HUD over a stand-in cockpit scene
```

Without a Lua binary: `pip install lupa`, then run the Lua file through `lupa.lua54`.
The suite uses a FlyWithLua mock (`tests/lua/fwl_mock.lua`) that also fakes the nav database (`sim.nav`) and reads a throw-away X-Plane directory tree. The script itself also parses under LuaJIT 2.1; the harness is still Lua 5.4 only.

## 2. Simulator checks for the conformal runway

Setup: X-Plane 12, ToLiss A320neo, FlyWithLua NG+, the script installed. Switch on **Live HUD dataref readout**; the `RWY ...` rows show receiver, frequency, status, the ILS found, the airport searched and the runway chosen.

| # | Scenario | What to check |
|---|---|---|
| 1 | Cold start on a runway, ILS for that runway tuned | Status `RWY nn`; the drawn runway covers the real runway when looking straight down it (calibrate with the calibration pattern first) |
| 2 | Same, NAV2 tuned, HSI source set to NAV2 | `rx=NAV2`, same result; note whether ToLiss really drives NAV1/NAV2 and the HSI source |
| 3 | 10 NM final, 3° ILS, autopilot LOC/GS | Touchdown point sits under the FPV when on path; LOC axis runs through the runway centre |
| 4 | Fly 300 ft high / low | Touchdown point moves below / above the FPV |
| 5 | Offset 1 NM left / right of the axis | Axis and runway shift the correct way |
| 6 | Runway with a displaced threshold | Dim section before the bold threshold bar |
| 7 | A sloped runway / high-elevation airport | Heights agree with the real runway within a few metres (note the error) |
| 8 | Custom scenery airport (Gateway / payware) | `apt.dat` source in the readout is the custom pack, runway matches the scenery |
| 9 | ILS with the wrong frequency, then VOR | `NO ILS ON FREQ` / nothing drawn |
| 10 | Change eye point in the aircraft (head shift) with *Project from pilot eye point* on/off | Which setting lines up better; record `eye_x/y/z` |

For every run record: X-Plane and ToLiss versions, airport/runway, receiver, readout screenshot, and whether the **`acf_pe*` axis convention** (z aft) and **navaid height units** (metres) assumptions held. Please attach a diagnostic CSV snapshot to bug reports.

## 3. Reporting

Use the issue templates: *Bug report*, *DataRef audit*, *Visual alignment*, *Feature request*. Describe what you saw next to what the ToLiss PFD / the real scene showed; "it looks off" cannot be acted on.
