# Pump Monitor

ESPHome firmware for an irrigation pump node: an **ESP32-C6-DevKitC** seated in
a **Canaduino ESP32 PLC-100 V1**, driving two motorized 1/2" stainless ball
valves and a pump enable relay through the board's relays, and reading a
pressure transducer.

The two valves are the pump's **recycle valves** (CV1, CV2): ½" PEX back
to the pond. **v3 (2026-12-08)**: one switch, **Auto Lines**, says what is
running — ON for the automated Field A / Field B lines (the primary CV
at 50 %, 4.6 GPM; the secondary closed, since 12-12), OFF for the manual Field
C lines (both CVs closed). A pressure **reflex** forces the primary CV to 50 % if the
pump loses its field flow either way. **Pump Shutdown** unloads the pump and then opens the ICE relay. The valve
calibration, pulse controls and raw relays are board-only; HA sees the
CV %, pressure, flow and pump state. Design, status and history are in
[`PLAN.md`](PLAN.md); the v3 safety design (flow meters, modes, leak
response, weekly rotation) is in [`SAFETY.md`](SAFETY.md).

## Hardware

| Component | Detail |
|---|---|
| Controller | ESP32-C6-DevKitC-1 on Canaduino ESP32 PLC-100 V1 |
| Valve 1 | REL1 (close) / REL2 (open) — PCA9557 IO1/IO2 |
| Valve 2 | REL3 (close) / REL4 (open) — PCA9557 IO3/IO4 |
| Pump ICE enable | REL5 (`ice_relay` substitution; REL6 = spare channel, rewire + OTA) → external Songle 2-relay module, NO contact, to go in line with the pump control wiring (**not wired yet**) |
| Pressure | 1–5 V ratiometric transducer, 0–100 psi, on AI1 (GPIO0, ~3:1 divider). Calibrated to the transducer spec (dial gauge read ~8 psi higher; transducer trusted — absolute psi is a reference, the trace shape is what matters) |
| Pump switch | Furnas Class 69 pressure control with auto-off lever, in the 120 VAC starter loop: **Pump → Furnas → ICE relay** in series. Low-pressure cutoff 20 psi handles low pressure (with the starter's thermal overloads behind it). No high-pressure trip since v3: high pressure with the CVs carrying the pump is an intended state (the reflex) |
| Relays | PCA9557 I2C expander @ 0x1A → ULN2003 (IO1..IO6; IO0 unused) |
| I2C | SDA=GPIO6, SCL=GPIO7 (DS3231 RTC @ 0x68 shares the bus) |
| Valves | 1/2" SS motorized ball valve, ~3.55 s travel, internal end-stop switches |
| Power | 12–24 V on the board supply terminals (relay coils from onboard 5 V buck) |
| Pump | Goulds 3656 S-Group 1½ × 2 – 6, 5-15/16" impeller, WEG 5 HP 1-ph 3490 RPM. Pond suction is flooded by only **~1 ft** (the pump sits 1 ft below the pond surface; the intake is 10 ft below the pump but intake depth doesn't add head — the free surface does), so the gauge reads curve-head **+ only ~0.4 psi**. Measured curve at the gauge: **psi = 61.3 − 0.001165 × GPM²** (fit 2026-08-25), so fitted shutoff **~61.3 psi** and **~50 psi @ 100 GPM**; a real dead head peaked at **58.3–58.8 psi** (2026-10-09). The published curve (shutoff ~65, ~52 @ 100 GPM) sits above it and is never reached — measured efficiency is ~49% (see TODO). Pump off reads ~0.1 psi (≈0). 4" irrigation main (150 psi rated), 1¼–1½" lawn lines |

The actuators have internal end-stop limit switches, so driving past full
travel is harmless — the firmware exploits this: open and close drive onto
the end-stops to resync the dead-reckoned position.

![Enclosure build](docs/enclosure.jpeg)

*The build: ESP32 PLC-100 V1.2 on DIN rail in a weatherproof enclosure, 12 V
barrel-jack supply, CAT5 pairs from REL1–REL4 to the valves, REL5/REL6 to the
Songle 2-relay ICE module mounted in the lid, pressure transducer on AI1,
cable glands for the field runs.*

## How positioning works

The valves have no position feedback; position is dead-reckoned by motor
run-time as a **pulse counter 0–16** (17 steps):

| Counter | Ball position |
|---:|---|
| 0 | seated (hard on the end-stop) |
| 1 | breakaway pulse (travel − 3.0 s ≈ 0.55 s) — water-zero, flow ≈ 0 |
| 2 … 15 | +0.2 s of open travel per count |
| 16 | full open (= full travel) |

Every move is **one continuous drive from the current counter to the
target**, open or close, with no re-home: 0 → 8 (the slider's 50%) is
0.55 + 7 × 0.2 = 1.95 s of open drive; 8 → 0 is 1.4 s of close drive plus
the 0.55 s breakaway and the 0.25 s homing margin. **Open (16) and close
(0) drive onto an end-stop** (travel + 0.25 s; the internal limit switch
absorbs the overrun) and reset the counter — that is how dead-reckoning
drift is cleared. Counter and position survive reboots (the ball doesn't
move when the ESP restarts).

Since v3 the **Auto Lines** switch (CV1 50 % / closed), the **reflex** (CV1 50 %)
and **Pump Shutdown** (full open) move the valves; **Valve 1 / Valve 2** (HA
valve entities, position slider) are kept for moving one by hand (the
floor still applies: with Auto Lines ON a close of CV1 stops at 50 %). HA shows each as **CV1 Position / CV2 Position** (counter / 16,
as %). Position 0 drives the ball onto the seat; that only happens with
Auto Lines OFF and the reflex quiet.

A 20 s dead-man timer forces the valve relays off if anything (including a
lost Wi-Fi/HA connection) leaves one energized.

**Reboot behaviour.** All relays are commanded OFF at boot and nothing moves
the ball. Reported positions are seeded at boot from restored globals,
because ESPHome's `Valve::position` is an uninitialized float — without the
seed, a first boot after a flash reports RAM garbage (clamped to 1.0 =
"open"), which is what once looked like "the valves opened on reboot".
Diagnosed 2026-08-23 from the pressure history: no dip at boot, dips only
during the manual closes that followed.

Power-on is also clean: the PCA9557 comes up all-inputs with 100 kΩ
pull-ups, but the ULN2003's built-in input network (2.7 kΩ series + 7.2 kΩ
base-to-ground) holds each driver input at ~0.3–0.45 V — well below the
~1.4 V a Darlington needs — so the relays cannot pull in during boot.
Relays are commanded OFF the moment ESPHome configures the expander.

### Per-valve calibration constant

Full travel time is `valve_travel_s: "3.55"` in the yaml (both valves
measured 3.55 s, Valve 2 on 2026-10-08). Everything scales from it. A
replacement valve of the same model: seat test (drive closed onto the
seat, time open-to-endstop), change the number, OTA. (It was an HA number
entity until v3; it never changed.)

### Season start: re-home the valves

Position is dead-reckoned and the valves sit still for months, so
nothing confirms over a winter that the balls are where the counters say.
Before the first water: pump off, **Auto Lines OFF** (both drive onto the
seat and reset to 0), then **Auto Lines ON** (CV1 to 50 %). Check the jet
into the pond by eye once the pump runs; to check CV2, open it by hand.

## Auto Lines and the reflex

The automated lines are on solenoids (Field A: A1–A3 7 × Falcon #12, A4
8 × #10; Field B: B1/B3 7 × #12, B2 8 × #10; ~75–80 GPM a line, see
[docs/fields.md](docs/fields.md)), and a solenoid can close on its own.
The recycle valves are the pump's flow path when that happens. All of this
runs on pump-monitor from its own transducer and its own valves — no HA,
Wi-Fi or other node involved.

- **Auto Lines** (switch, default ON, restored; was **Guard**). ON = the
  **primary** CV goes to and is held at **pulse 8 = 50 %** (4.6 GPM, the
  same as the old 25 % + 25 %; bucket test 2026-10-01); the **secondary**
  stays closed (Casey 12-12). The primary changes only when it fails and
  the secondary proves flow; there is no swap back, so both CVs get used
  over a season. Primary and errors survive a reboot. A boot with Auto Lines ON
  applies these targets. OFF = both valves close (a manual Field C line
  carries the pump and cannot close by itself). The floor is applied at
  one choke point, the pulse scripts.
  **Mode hand-over (Casey 12-12)**, with the pump running:
  - **OFF → MANUAL PENDING:** nothing moves. Open the Field C hand valve;
    a drop of 5 psi (`handoff_psi`) held 3 s → the running line is asked
    off and the CVs close.
  - **ON → AUTO PENDING:** the primary opens at once (C still carries the
    pump, so no dead head). Close the C valve; a rise of 5 psi held 3 s →
    the next line is asked for.
  - The ask is an HA event, `esphome.pump_monitor_lines` with
    `request: off` / `next`, for whatever owns the line list (not built
    yet). Not pump-critical: with HA down, two lines overlap until the
    starter's heaters trip, or the pump sits on recycle.
  - Flipping back before it happens cancels it; the pump stopping ends it.
    Pump Status shows "MANUAL PENDING: open the Field C line" / "AUTO
    PENDING: close the Field C line". Bench-tested 12-12 with a fake
    pressure number; the event reached HA.
- **Reflex** — the primary CV's 50 % floor is forced even with Auto Lines OFF when
  pressure is ≥ **57 psi** (`reflex_psi`) for 3 s, or the transducer reads
  a fault (no reading, < 0.7 V or > 5.3 V) for 5 s. Starts ~20 s after
  boot. Clears after 60 s of a good reading 2 psi under the threshold;
  clearing moves nothing. Every Field A line runs 52.8–53.3 psi, idle on
  the two valves reads 58.8, and a dead head with both valves closed peaks
  at 58.3–58.8 (2026-10-09). Bench 2026-12-08: OFF with a dead transducer
  held both at the then 25 % floor ("target 0 held at floor 4").
- **Field Flow** (GPM) — pump-curve flow minus recycle, 0 while stopped.
- **Recycle Flow** (GPM) — water back to the pond from the valve
  positions: 0.0923 GPM per % open per valve (measured to 50 % total
  only), 0 while the pump is stopped. The flow meters will replace it.

Proven on water 2026-10-09 with v2 (PLAN.md section 16): a close at the
floor doesn't move; with the guard OFF, both valves closed and the A line
switched off, the reflex opened both to 25 % about 21 s later with nobody
touching anything. The blow-out doesn't involve the reflex: the
transducer sits behind the valve that is closed for it.

## Flow calibration (reference — not used by the firmware)

The firmware positions purely by pulse count (position 50% = half the
travel, not half the flow). This table is kept because it says **where on
the counter the flow actually lives**. On a ~60 psi static supply (city
faucet ≈ the irrigation pump) the installed flow curve of these ball valves
is extremely nonlinear: ~10% of ball travel already passes over half of
max flow, and everything above ~35% travel is plateau. Bucket test
2026-08-17 (30 s holds, constant-transient protocol), converted to pulse
counts at 3.55 s travel:

| Flow % | Ball position (fraction of travel from seat) | ≈ pulse |
|---:|---:|---:|
| 0 (water-zero) | 0.141 | 1 |
| 5 | 0.197 | 2 |
| 10 | 0.225 | 2–3 |
| 15 | 0.254 | 3 |
| 25 | 0.275 | 3 |
| 50 | 0.34 *(provisional)* | 4 |
| 80 | 0.43 *(provisional)* | 6 |
| 95 | 0.53 *(provisional)* | 8 |

So all real control authority is in pulses 1–8; pulses 9–16 add almost no
flow. Anchors ≤25% are solid (trickle-sweep measurements); the 50–95%
anchors came from a sweep with a contaminated blank. Note the valve has
*two* zeros: water stops at ~0.14 of travel (water-zero, pulse 1); the
mechanical seat is further (seat-zero, pulse 0).

## Home Assistant entities (v3)

| Entity | What |
|---|---|
| **Auto Lines** (switch) | ON for Field A / B, OFF for Field C (above) |
| **Pump Shutdown** (button) | unload, then open the ICE loop (below) |
| **CV1 Error**, **CV2 Error** (problem) | that CV showed no flow; the board closed it (once the other proved flow) and will not open it again until its Reset. Clean that strainer. ntfy "CVn strainer problem" / "OK" |
| **CV1 Reset**, **CV2 Reset** (button) | press after cleaning the strainer: clears the error, so the CV is a usable secondary again (the primary stays primary). If recycle is not proven at the time, the board opens it to check it right away |
| **CV1 Position / CV2 Position** (%) | recycle valve positions (0 % = closed) |
| **Primary CV** (1 / 2) | the CV the board opens to 50 %; the other is the closed secondary. Changes when the primary fails (above) or on **Swap Primary CV** |
| **Swap Primary CV** (button) | to clean the primary's strainer without waiting for it to fail. Pump running on the CVs (Auto Lines ON or the reflex): the secondary opens to 50 % and only after 30 s of flow becomes primary, then the old one closes (no flow → the secondary goes into error, the primary stays; the pump stopping cancels it). Pump stopped or Auto Lines OFF: it just becomes primary, and the valves move only with Auto Lines ON (a hand-set 25/25 stays put). Refused while a CV check runs or with the secondary in error |
| **CV1 / CV2 Recycle Flow** (gal/min) | measured by the flow meters on D1/D2 (K = 7.5 Hz per L/min until calibrated against the known CV rate); measurement only |
| CV1 / CV2 Meter Pulses (diagnostic) | raw pulse totals, for calibrating K |
| **Recycle Status** (problem: OK / Problem) | Problem = an open CV's meter shows < 1 GPM for 30 s with the pump running: the primary goes into **error** and the secondary opens to 50 %; once the secondary shows 30 s of flow it becomes primary, the failed one closes, and this is OK again. Secondary already in error (not reset) or it fails too: keep running on the field line; Pump Shutdown only on a dead head (≥ 57 psi for 5 s, retried every 2 min; a real dead head peaks at 58.3–58.8). Pump Status says which. Clears when the flow returns or the pump stops. ntfy: HA automation "Pump Monitor Alert" |
| **Valve 1 / Valve 2** (valve) | move a CV by hand (slider = pulse counter / 16); floor applies |
| **Pump Pressure** (psi), **Pressure Sensor Voltage** (V) | transducer |
| **Field Flow / Recycle Flow** (GPM) | to the fields (pump curve − recycle; 0 unless pressure and the Shelly > 1 kW, and 0 at a dead head ≥ 58.3 psi) / to the pond. HA's Pump Flow GPM → Pump Water Total copies Field Flow |
| **Est Pressure**, **Est Pressure Delta** (psi) | (2026-12-15, moved from HA) expected pressure = `curve_p0 − curve_k·Q²` (the same pump curve Field Flow uses, 61.3 − 0.001165·Q², capped at the measured 58.3 psi shutoff), Q = open lines' GPM + recycle; Delta = Est − Pump, ±10. 0 with the pump off (pressure **and** Shelly > 1 kW); unknown without HA. The open lines come from HA's `sensor.irrigation_status` (one list: A/B, C hand lines, both lawns), imported live and logged ("open lines: …"). Display only, never a safety action |
| **Pump Running** | pressure > 10 psi (5 s hysteresis) |
| **Pump Status** (text) | Running – Auto Lines / manual lines, Stopped, STOPPING…, STOPPED by Pump Shutdown, STOP ABORTED / FAILED, SENSOR FAULT |
| **Pump Shutdown Status** (problem: OK / Problem) | Problem = a shutdown aborted or did not take; back to OK when the pump is next seen stopped |
| Restart, WiFi RSSI, IP, Network, Uptime | diagnostics |

Gone in v3 (board-only or removed): the valves' raw open/close relays, Pulse ± / Pulse Target / Pulse Position, Full Travel
Time, Guard, Guard Reflex Pressure / Guard Reflex, ICE Bypass / Test Mode /
High Trip / Low Trip / Reset / Tripped / Trip Failed / Relay Energized,
Control Wiring Relay, ICE Status (now Pump Status).

### ICE relay and Pump Shutdown

The pump runs on a *latching* starter loop: one break = pump off until a
hand restart. The relay holds the loop closed all the time and opens it
**only for Pump Shutdown** — never for a reboot, a switch or a pressure
reading. Low pressure is the Furnas's job (20 psi) with the starter's
thermal overloads behind it.

- **Pump Shutdown** (PLAN.md section 15; stopping at ~60 psi blew the suction
  line off in the pond):
  1. Both CVs full open, and the **hard line** on: AO4 → pump-controller
     D4 (10 V, ~1 ft inside the PLC box). Fallback: still not under 30 psi
     after 15 s → also pump-controller's **Unload** switch through HA.
     Pump-controller holds Field A lines 1–3 open while it is on, then
     puts each back as it was. The lines are the real unload: with both
     CVs dead the CVs do nothing.
  2. Wait for a **valid** reading < **30 psi** (`stop_psi`; a faulted
     transducer never counts), up to **60 s** (`unload_max_s`). It catches the dip while the
     opened lines fill; once they are full the pressure rises again, so
     waiting longer does not help. Still high → **STOP ABORTED**: the pump is
     left running, the hard line drops (lines back as they were), Pump
     Shutdown Status (Problem).
  3. Open the loop. Pump still running 120 s later → **STOP FAILED**
     (dead relay / module channel / wiring).
  4. Pump stopped: 30 s later the hard line drops (lines back as they
     were); 3 s after that the loop re-closes (the starter keeps the pump
     off until a hand restart) and the CVs go back to Auto Lines. The loop
     stays open until the lines are released, so the pump can't be
     restarted with Field A 1–3 held open.
  - Wiring: Pump Monitor **AO4** → Pump Controller **D4**, and Pump
    Monitor **GND** → Pump Controller **GND** (the input's return).
    Pump Controller's side bench-tested 2026-12-12 (10 V jumper on D4): lines
    1–3 open about 1 s after, and on release each goes back as it was (a
    line already on stays on). Wire not run yet.
  - Bench 2026-12-08: with no pump running it does nothing ("pump is not
    running"). The unload path is untested until an attended stop.
- **Starting the pump**: the starter is HAND–OFF–AUTO. Start in HAND
  (circuit bypassed); once at pressure flip through OFF to AUTO. The blip
  through OFF doesn't trip anything — pressure stays above 20.
- **One relay, no selector (2026-12-08, Casey).** The loop is wired to
  REL5's module channel only; `ice_relay: "5"` in the yaml. If that relay
  or channel dies the pump stops (fail-stop), Casey troubleshoots, moves
  the loop wires to the spare channel (REL6), sets `ice_relay: "6"` and
  OTAs. Bench 2026-12-08: REL5 on at boot, relay at room temperature.
- **Wiring: NO contact, relay energized = loop closed** (decided
  2026-08-18, fail-stop: if the control board loses power it can no longer
  monitor pressure, so the pump stops). `ice_run_energized: "true"`.
  Reboots and OTA do **not** blip the relay: the PCA9557 keeps its
  outputs through an ESP reset, and the local `components/pca9554`
  override preserves them at init instead of ESPHome's stock
  all-outputs-low initialisation.
- **Pressure is the only feedback, and it can lie in winter**: ice in the
  transducer line read up to ~101 psi with the pump off (Nov 2026); the
  old firmware took it for a running pump and latched a false TRIP FAILED.
  Cross-check against the Shelly's kW before trusting "running" in the
  cold. **Fall shutdown step (Casey, Dec 2026): blow the moisture out of
  the transducer line.** There wasn't much water in it. After Casey blew it
  out, the Dec 6 spike was the last one: pump-off pressure has read a flat
  ~0.6 psi through Dec 13.
  **Winter Lockout (2026-12-14):** an iced reading could still trip
  the dead head and fire the unload, so pump-controller has a
  **Winter Lockout** switch (saved in flash). While it is on, no Field A/B
  line or Pump Lawn zone can open from any path (HA, the dashboard, the
  hard line / Unload, the lawn schedule, Hand). That lets the 24 VAC common
  stay connected all winter. HA's Winter mode switch (via the Winter mode
  automation, which must stay on) turns it on and
  off, and with it disables / re-enables the irrigation and lawn
  automations (all but itself). Turn Winter Mode off for the blowout -
  that re-enables the lawn schedule too, so turn it back on after.
  **Home Controller has the same Winter Lockout (2026-12-17)** for its four
  Home Lawn zones; the Winter mode automation drives both boards. The
  dashboard's winter banner is blue only when both boards report it on.
  A board that is offline when Winter mode is switched keeps its old
  setting: the banner names it; flip its Winter Lockout switch by hand.
- The valve dead-man timer and Auto Lines never touch this relay.

### Pump Unload (HA script, superseded by Pump Shutdown)

Delete it once Pump Shutdown is in (the valve entities it drives are kept, so
it still works until then). Stopping the pump at
~60 psi blows the suction line off in the pond. Before a stop, press
**Pump Unload** (`ha/pump-unload.yaml`, an HA script): it
opens all four Field A solenoids and both recycle valves fully, and waits
up to 60 s for the starter to be flipped by hand. Once pressure is gone it
closes the lines 30 s later; if the pump is still running after 60 s it
undoes the line changes. Either way the valves go back to where they were
(25 %). It never stops the pump itself. Used for the season's last
stop on 2026-10-09: 52.9 → 25.0 psi in 8 s, held at 5.8–5.9 kW, suction
stayed on. It moves into the firmware when the ICE relay is wired
(PLAN.md section 15).

The PID pressure loop of v1 (CV2 on `climate: pid`, branch `pid`) was
removed in v2: tuned gains and lessons are in PLAN.md section 17.

## Building & uploading

Secrets never live in the YAML — `upload.sh` parses `secrets.h` and injects
them as ESPHome substitutions:

```sh
cp secrets.example.h secrets.h   # then fill in values
./upload.sh pump-monitor.yaml    # OTA to DEVICE_IP_PUMP_MONITOR from secrets.h
./upload.sh home-controller.yaml # each config resolves its own board
./upload.sh pump-monitor.yaml 192.168.4.1   # explicit device (recovery)
DRY_RUN=1 ./upload.sh pump-controller.yaml  # show the target, flash nothing
CHECK=1 ./upload.sh pump-monitor.yaml     # validate the config only: no board, no secrets.h
```

The config comes first and selects the board (`DEVICE_IP_<CONFIG>`), so
with three boards a config can't land on the wrong one — ESPHome OTA does
not check node names. Note: mDNS may not resolve on your network (it
doesn't on DD-WRT) — use the device IP or the router's DNS name
(`pump-monitor`).

**Flashing rule: no zone running.** This is a PLC driving real equipment
(a pump is ~$10K), not a website — the rule is deliberately simple and only
rests on what has been verified. Before any `./upload.sh`, check the
dashboard: no lawn zone running. Schedule: one controller per day, both
slots — since 2026-12-15 house lawn on even days of the year, pump lawn on
odd (`sensor.lawn_day`, a strict Home/Pump alternation; was Sun/Mon/Wed/Fri
vs Sat/Tue/Thu), each at 07:00 and 19:00 (house ~65 min: zones 20/20/15/10;
pump ~30 min: 15/15) — so avoid ~07:00-08:15 and ~19:00-20:15 every day. No Field A line running
either (they are on solenoids since 2026-10-08). Wait for the cycle to
finish. Also don't flash within a minute of toggling any
relay switch — restored states are flushed to flash on a 60 s interval.

What sits behind the rule (verified vs. inferred):

- **Verified 2026-08-23 (bench, pump-monitor):** the ICE relay holds through a
  Restart — the PCA9557 keeps its outputs across the ESP reset and the local
  `components/pca9554` override preserves them at init. OTA is the same soft
  reset. The CVs are motorised ball valves: unpowered they hold position and
  nothing moves them at boot. So a pump-monitor OTA under load costs a few
  seconds of pressure samples — but the rule above still applies; keep it
  boring.
- **Known loss:** an Auto lawn run (schedule / main switch / Run Zone) does
  not survive a reboot: `on_boot` closes any lawn relay not opened by hand,
  losing the cycle, its timers and that start's RTC stamp.
- **Verified 2026-12-05 (bench copy of pump-controller on the spare PLC, not
  yet on the real boards):** a lawn zone opened by hand (Hand mode, e.g. a
  compressor blowout) held its relay contact through a Restart (continuity
  meter, no drop), and its state plus Field A / Field B line states were
  restored. Line and hand states are written to flash at once, so a power
  cut right after a change restores the new state (ESPHome's default is a
  60 s write delay). A power cut or EN reset still drops the relays for
  about a second.

If Wi-Fi is unreachable the device broadcasts a fallback hotspot
(`Pump-Monitor`, password = `AP_PASSWORD`) — connect and reach it at
192.168.4.1 to recover or OTA.

To rotate the OTA password: set the new value in `OTA_PASSWORD`, add
`#define OTA_OLD_PASSWORD "<current device password>"`, run `./upload.sh <config>`
once (it compiles the new password in while authenticating with the old),
then delete the `OTA_OLD_PASSWORD` line.

## TODO

The v2 roadmap (Pump State, flow and water totals, line table, faults,
the Field A schedule and hand-over) is in [PLAN.md](PLAN.md) section 12.
[TODO.md](TODO.md) is the working list and the measurement history.

## Repo files

- `pump-monitor.yaml` — firmware v3 (two recycle valves, Auto Lines and
  reflex, CV flow meters with the recycle proof, Pump Shutdown with the
  hard-line unload, pressure). On the real board since 2026-12-14 (flashed
  with the pump off). v1 with the PID loop is on branch `pid`
- `valve_math.h` — pulse-counter math shared by both valves
- `components/pca9554/` — local override of ESPHome's expander driver that
  preserves relay states across reboot/OTA (keeps the ICE loop closed)
- `pump-controller.yaml` — 2nd C6/Canaduino board: the 2 pump lawn zones (Auto = the `sprinkler:` controller via its main switch and Run Zone buttons; Hand = the zone switches, plain on/off, restored across reboots, Auto locked out while any is open), the Field A lines on REL3–REL6 and Field B Lines 1–3 on ANALOG OUT AO1–AO3 into High-trigger 5 V relay modules (wired in the PLC box 2026-12-07 and relay-checked with the 24 VAC common disconnected; not yet run on solenoids), a `Total` open-time sensor per line/zone kept in flash, the field **run limit** (2026-12-17: a Field A/B line open longer than its Run Duration from HA (minutes since 12-23) + 1 h is closed by the board itself, counted on the relay and kept in flash; Run Duration capped at A 4 h / B 8 h, which also applies until HA has sent it; a trip shows on `Field Run Limit` and HA notifies; flashed 12-17, a trip not yet exercised), DS3231 RTC as a time source, `RTC Zone N` timestamp sensors stamped at every Auto zone start
- `home-controller.yaml` — the 4 house lawn zones, same Auto/Hand model, totals and Winter Lockout (flashed 2026-12-17)
- `docs/controllers.md` — pump-controller / home-controller in HA: display names, Auto vs Manual, blowout and repair steps, totals
- `ha/` — Home Assistant pieces kept in git: `pump-unload.yaml` (Pump
  Unload script). The 10-09 Field A Test Cycle script was deleted
  2026-12-16 (copy in `testing-files/deleted-ha-helpers-2026-12-15.md`). The
  old Irrigation dashboard was dropped 2026-12-15 (full copy in
  `testing-files/irrigation-dashboard-2026-12-15.yaml`). The **Pump Monitor dashboard**
  (`/pump-monitor`, 2026-12-14): `pump-monitor-dashboard.yaml`
  (generated by `gen-pump-monitor-dashboard.rb`; button-card line
  tiles: tap = Ready / Skip / Error, hold = open/close by hand; a
  last run > 10 % off the table GPM shows amber with the table number;
  Recycle valves tile: primary / secondary, each meter's GPM vs expected,
  Proven / Checking / NOT proven; Swap primary CV in the mode-button row;
  the Winter mode switch picks the pressure chart: in season Pump / Est /
  Delta / GPM, in winter just Pump and the pump house °F (on the psi
  axis via the UI template helper Pump House Temp in PSI, which is only
  available while Winter mode is on),
  `irrigation.jinja` (custom_templates macros: line code ↔ entity,
  GPM from heads × nozzle or a total, rotation), `irrigation-templates.yaml`
  (the `template:` block in configuration.yaml: Irrigation Status,
  Lawn Day and the per-line run log: gallons split by GPM share, C-swap
  correction),
  `irrigation-automations.yaml` (schedule at the Change Time setting,
  Manual/Auto hand-over, auto-line timer (ends each slot of the A/B
  rotation at the time stored in Irrigation Run Ends, so an HA restart or
  reload cannot lose a run's end; a Skip or Error line's slot idles for
  its Run Duration; since 12-23 an A&B block is the walk plus three runs
  per line, then the CVs carry the pump until the next change, and
  **Double run (A&B, then C)** = Next Monday on the Schedule page gives A&B Fri–Sun,
  A&B Mon–Wed, C Thu–Sun, then the normal week), no-flow → Error, C swap
  detection, winter mode, Line Health and C Swap Not Seen alerts, the
  Home/Pump lawn zones and their Reset Skip, Pump Monitor Alert: ntfy on a
  recycle problem, a CV error or a failed Pump Shutdown) and
  `irrigation-scripts.yaml` (next auto
  line, start C line, apply / reset order). The running orders (A/B run,
  Friday walk, Field C) are three Local To-do lists on the Schedule page: drag
  with the list's menu → Reorder items, then Apply (checkboxes hidden with card_mod; a ticked line is
  un-ticked at once by Irrigation Order Untick: ticking means nothing); the per-line run
  and Friday walk minutes are on the Setup page, where each line also shows
  its GPM (heads × the nozzle's rate, read-only; with Nozzle = Total GPM a typed
  Total GPM box shows instead)
- `testing-files/test-ao-relay.yaml` — bench rig and results (2026-12-05) for driving relay modules from the PLC's ANALOG OUT: why Field B needs High-trigger modules, the 49 % = 5 V level, the immediate flash write
- `testing-files/pump-monitor-proof-of-concept.yaml` — single-valve bench-calibration rig this project grew
  out of (still what shipped the calibration data); other bench configs
- `upload.sh` / `secrets.example.h` — secret-free build workflow
- `CURRENT.md` — what is deployed, who owns what, the limits enforced,
  wiring status and what has been tested (start here)
- `ISSUES.md` — the winter 2026-27 work list
- `SAFETY.md` — the v3 safety design: recycle proof, modes, leak
  response, stopping, weekly rotation, build order
- `PLAN.md` — the v2 design: guard, ICE policy, unload, roadmap, the
  2026-10-09 test results, and the PID history
- `PUMP-MONITOR.md` — Casey's 2026-10-04 brain dump that PLAN.md was
  written from (goals, the HA helpers and automations as they were)
- `docs/sprinkler-component-notes.md` — ESPHome sprinkler component reference for the lawn/zone node
- `docs/fields.md` — irrigation field layout and head counts per line/zone
  (source sketches and satellite photos live in the local, gitignored `images/`)
- `TODO.md` — open work and the measurement history
- `tools/gen-bench-pump-monitor.sh` — generates the bench copy
  (`testing-files/bench-pump-monitor.yaml`, gitignored): renamed, unload
  pointed nowhere, Bench Fake Running / Fake High Pressure switches
- `tools/ha-drift.rb` — read-only check that the `ha/` copies (automations
  by id, scripts incl. Pump Unload, irrigation.jinja, the
  templates block, the Pump Monitor
  dashboard) match what machone is running, and that every entity they name
  still exists in HA; prints each difference, exit 1
  if any. Run it before a commit that touches `ha/`
- `tools/test-irrigation.py` — offline replay of the A/B rotation: the real
  `ha/` macros, script and automations against a small model of HA (clock,
  sun, restarts, reloads, a board going offline). `./tools/test-irrigation.py`
  (needs `uv`); `-k name` for one scenario, `--ha DIR` for another copy of
  the files. Run it after any change to the rotation
- `tools/ha_pressure.py` — pulls Pump Pressure history from the HA recorder (read-only over ssh) and prints sustained plateaus, for logging line/zone pressures

## License

MIT
