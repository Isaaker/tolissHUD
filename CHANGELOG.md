# Changelog

## Unreleased

- Fix: runway apt.dat lookup now reads `Global Scenery/Global Airports` (X-Plane 12 default airports, at the `*GLOBAL_AIRPORTS*` position of `scenery_packs.ini`), de-duplicates the source list and lists every file tried in the debug rows (`APT ok/missing ...`).
- Runway: secondary source `Custom Data/CIFP/<ICAO>.dat` (Navigraph AIRAC) when no apt.dat has the airport. Landing thresholds are paired into runways, width assumed 45 m; status shows `(CIFP)`.

- Runway: when NAV1/NAV2 report no ILS-band frequency (e.g. 116.95), the receiver ident and then — in `auto` only, while the aircraft's own LOC/ILS flags are active — the nearest localizer are used; both are flagged `(ID)` / `(NEAREST)` in the status row. Both candidate frequency datarefs are read and the one inside the ILS band wins.

- Fix: runway layer stuck on `NO ILS FREQ` when the sim reports the NAV frequency in a unit other than 10 kHz; any plausible unit is now normalised (and the raw value shown in the debug rows). Added a fallback dataref.
- Data layer: per-input unit / range / evidence catalogue (`INPUT_META`), sentinel and NaN rejection, per-input state and age in the debug rows and the diagnostic CSV, aircraft-change detection that re-resolves all datarefs.

- Runway: optional projection from the simulator view FOV (`Runway projection: ladder / fov_h / fov_v`, experimental; falls back to the ladder scale when the FOV is unusable).

- Runway: debug rows now compare the geometric LOC/G/S deviation with the simulator's HSI dots; runway hidden while taxiing and above ~15 000 ft AGL.

- **Conformal runway (experimental).** With an ILS tuned on NAV1 / NAV2 (receiver follows the HSI source selector, or can be forced), the HUD now draws the runway rectangle, landing threshold, centreline, the LOC axis with 1 NM ticks, the ILS touchdown point and a glidepath-direction reference, in perspective at the pitch ladder's angular scale. The ILS (position, elevation, true course, glideslope angle) comes from X-Plane's navigation database; runway ends, width and displaced threshold come from the airport's `apt.dat` (Custom Scenery in `scenery_packs.ini` order, then the default file), read in 1 MB pieces per frame; ownship position, true attitude and the pilot eye point (`acf_peX/Y/Z`) are sim datarefs. Projection uses WGS-84 ECEF → local tangent frame with near-plane and window clipping. Missing data hides the symbol and the status row says why. New settings: runway on/off, fill, receiver, range, eye-point projection.
- Each HUD element group now runs in its own protected call with rate-limited error logging, so one failing group no longer blanks the whole HUD; the combiner assembly is isolated too.
- Compatibility guard: if a required FlyWithLua drawing function is missing the HUD disables itself and logs why, instead of raising an error every frame.
- New inputs: geodetic position, true attitude, NAV1/NAV2 frequency, HSI source, pilot eye position.
- Tests: 85+ new offline checks (apt.dat scanner at many chunk sizes and CRLF, ILS decoding, nav lookup, projection geometry, clipping, drawing, failure modes, error isolation, API guard). `TESTING.md` and two further issue templates added.

- Read scalar datarefs with a getter selected from X-Plane's reported type; skip and report unsupported types instead of silently treating a mismatched read as zero.
- Validate loaded preferences against supported boolean, enum and numeric values, and report load/save failures in the FlyWithLua log.

## 2.3.0 — Overhead-unit hardware and eye distance

- Rebuilt the 2D combiner hardware. The glareshield-mounted shoe and struts are gone: an overhead unit (underside with projector window, rear face with vents and identification plate) now sits above the pilot, and the combiner hangs from a hinge bar with pivot blocks, side and lower frame rails and a latch tab. Parts are drawn through a small pinhole model, so the glass is a slight trapezoid whose convergence grows as the combiner gets closer.
- Replaced **Mount stand-off** with **Eye distance (visual cm)**, 45–120, default 70. It scales glass, symbology and hardware together; the default sits further from the pilot's face than before. A saved `size` is kept, so the HUD draws about 14 % smaller at the default distance.
- Deploy / stow now swings the combiner down on its hinge, then fades the symbology in. Hardware and glass are no longer dimmed by the symbology brightness control, and the projector window glows only while data is valid.
- Added a calibration pattern (settings checkbox, not saved): level horizon, bank scale, boresight and glass outline, drawn with the live symbol code.
- Preferences are now versioned (`prefs_version`) with a migration step, written atomically and ended with a marker so interrupted writes are recognised. Migration removes `mount_standoff_cm` and moves the old default hardware opacity (0.72) to the new default (0.92).
- All bearing wraps now use one `wrap180()` / `wrap360()` pair.
- Added an offline Lua test harness (`tests/lua/`) with a FlyWithLua mock, an SVG renderer and 400+ checks, run in CI, and `tools/preview_hud.py` to render a PNG preview without the simulator.

## 2.2.0 — ILS / heading refinement

- Moved the G/S deviation scale inboard to avoid collision with the altitude tape.
- Added selectable ILS deviation source (`auto`, `toliss`, `xplane`) and a display-only gain control so ToLiss and stock X-Plane deviation values can be compared against the PFD.
- Kept LOC and G/S deviation values from the same selected source rather than mixing receivers.
- Added the ToLiss ILS active flag and front-course dataref to the display / diagnostic layer, plus a `CRS - TRK` angular difference readout when groundspeed permits a track estimate.
- Added an ILS course reference marker on the heading / track scale and a numeric front-course readout when available.
- Moved the heading / track scale to the horizon line by default, following the public Airbus A320/A321 HUD technique description; in TRK mode it is centred on the estimated magnetic ground track using drift.
- Added selectable heading-target source (`auto`, `toliss`, `xplane`), a small display offset for calibration, diagnostics for both target sources plus `APHDGreltoTRK`, and a wrapped `HDG T-X` source-difference readout.
- Changed `auto` heading-target priority to the documented X-Plane magnetic heading dial, retaining ToLiss as fallback, to avoid relying by default on an undocumented ToLiss target reference.
- Corrected forced `toliss` ILS source selection so it remains selectable even when the ToLiss LOC / G/S validity flags are currently false.
- Documented the distinction between this screen-space overlay, Airbus conformal approach guidance and later certified HUD functions. Added public Airbus / X-Plane reference links.

## 2.1.0 — Combiner and data-availability improvements

- Changed SPD / ALT / ATT / HDG flag logic to use availability of the corresponding numeric datarefs rather than relying on the ToLiss `Capt*Valid` flags alone.
- Added an optional translucent combiner treatment with clipped corners, a restrained glass tint, perimeter edge, bevel and faint highlight.
- Added separate settings for combiner visibility, tint opacity and edge opacity.
- Renamed the HUD intensity control to **Symbology brightness** to clarify that FlyWithLua bitmap-font text is brightened / dimmed rather than alpha-blended.
- Increased padding around text plates and instrument readout boxes.
- Set an explicit X-Plane 2D graphics state with alpha testing disabled and alpha blending enabled before drawing the HUD.
- Added attribution to Control_TWR while retaining upstream xbard attribution and the original MIT licence.

## 2.0.0 — ToLiss A32X adaptation baseline

- Airbus A319 / A320 / A321-oriented HUD profile based on XPHUD for FlyWithLua v2.0.0.
- Removed the upstream helicopter, weapons / combat and force-trim feature sets from this airliner-focused edition.
- Renamed commands, globals, shared dataref and preferences file to avoid conflicts with the upstream XPHUD script.
