# Current state

As of 2026-12-23. What is deployed, who owns what, which limits are
enforced, what is wired, and what has and has not been tested. The older
documents keep the reasoning and the history: [SAFETY.md](SAFETY.md) (v3
design), [PLAN.md](PLAN.md) (v2, the 2026-10-09 water results),
[TODO.md](TODO.md) (measurements), [ISSUES.md](ISSUES.md) (winter work list).
Update this file whenever a board is flashed or a test is run.

## Who owns what

| Job | Owner | Works without HA / Wi-Fi |
|---|---|---|
| Pump protection: recycle valves, reflex, recycle proof, Pump Shutdown | Pump Monitor (`pump-monitor.yaml`) | yes |
| Watering limits: field run limit, Winter Lockout, holding A1–A3 for an unload | Pump Controller (`pump-controller.yaml`) | yes |
| Winter Lockout for the Home Lawn zones | Home Controller (`home-controller.yaml`) | yes |
| Scheduling: which line, for how long, in what order; notifications | Home Assistant (`ha/`) | no |
| Lawn zones (timed cycles) | Pump Controller, Home Controller; HA starts them | a started cycle finishes |

## The A/B rotation (HA)

The run is a fixed clock (Casey 12-17). Every line in the run order has a
slot of its Run Duration. A Ready line waters for it. A Skip or Error line's
slot is spent idle for the same time: every auto line is closed and the
primary CV carries the pump. So with one Ready line it waters once per pass,
and A4 keeps its place in the night.

- Each slot writes its line (`input_text.irrigation_run_slot`) and its end
  (`input_datetime.irrigation_run_ends`) before a relay moves. The Auto Line
  Timer starts the next slot at that stored time, also after an HA restart,
  an automation reload or Pump Controller coming back.
- A no-flow line is marked Error and closed; the rest of its slot is idle.
- The Friday walk-through passes over Skip and Error lines (no idle slots).
- A4 full runs start only in the dark (unchanged, SAFETY.md section 8).
- After a catch-up the next slot runs its full length from then; the
  rotation does not try to get back to the original clock.

### Blocks (live 2026-12-23; replayed offline, not yet run on water)

- **An A&B block** starts at an 8 AM change: the walk, then three full runs
  per line, then every auto line closes and the CVs carry the pump until the
  next change. Counted in `input_text.irrigation_run_log`; idle (Skip /
  Error) slots count. If only A4 is left in daylight it opens at sunset.
- **Double Run** (`input_boolean.irrigation_double_run`): on = the block running now
  is done twice, then the other one twice, then the normal week; it turns
  itself off. On during A&B: A&B Fri-Sun, A&B Mon-Wed, C Thu-Sun, C Mon-Thu.
  On during C: C Mon-Thu, C Fri-Mon, A&B Tue-Thu, A&B Fri-Sun. Off half way
  = back to the normal week. Winter mode clears it.
- Settings: walk 20 min, every A and B line the same Run
  Duration, 185 min (less water 170, more 195), step 5 min.

## Limits enforced

| Limit | Value | Where | Status |
|---|---|---|---|
| Field A/B line open without a break | Run Duration + 1 h; Run Duration capped at A 4 h, B 8 h (so at most A 5 h, B 9 h); those caps until HA has sent the setting | Pump Controller | flashed 12-17; the limit it computes seen in its log; **a trip has never been exercised** |
| Run Duration setting | in minutes: A 30–240, B 30–480 | HA helpers (`..._run_minutes`) | set 12-23 |
| Unload hold (A1–A3 held open for Pump Monitor) | 300 s, then lines back as they were | Pump Controller | hold and release on the bench 12-12 |
| Winter Lockout: no field line or lawn zone opens | on all winter | Pump Controller, Home Controller | both on 12-17; Home Controller refused a Manual and an Auto start 12-17 |
| Lawn zones | each zone's duration | both controllers | unchanged |

The B cap of 8 h is a starting value, not Casey's decision. A Friday walk
longer than 60 min would let the last walked line reach the limit during
its full run (walk + run on the same line without a break).

Not limited: a line opened during an active unload is not deferred; lawn
zones have no run limit beyond their cycle. A board that is offline when
Winter mode is switched keeps its old lockout setting until flipped by hand
(the dashboard's winter banner names it).

## Deployed

| Piece | Version | Since |
|---|---|---|
| Pump Monitor | v3 | 2026-12-14 (pump off) |
| Pump Controller | run limit reads Run Duration in minutes; unload snapshot kept in flash | 2026-12-23, all lines off, lockout on; limits logged 4.1 h (185 min + 1 h) |
| Home Controller | Winter Lockout (the same as Pump Controller's) | 2026-12-17, all zones off |
| HA: macros, template block, scripts, automations, Pump Monitor dashboard | as in `ha/` | 2026-12-23, `ruby tools/ha-drift.rb` OK |

HA is in Winter mode: the irrigation automations are disabled and the
rotation script does nothing. Canal water 2027-04-15, lines from 2027-05-01.

## Wiring

| Item | Status |
|---|---|
| Field A solenoids A1–A4 (REL3–REL6) | in use since 2026-10-08 |
| Field B relays (AO1–AO3 → High-trigger modules) | wired in the PLC box 12-07, relay-checked; never run on solenoids |
| ICE relay (Pump Monitor REL5) in the pump loop | not wired: Pump Shutdown cannot stop the pump yet |
| Hard line Pump Monitor AO4 → Pump Controller D4 (+ GND) | wire not run; the HA fallback switch is the only unload path |
| CV flow meters (D1/D2) | count on the bench 12-13; not mounted, K not calibrated |
| Pond level | old sensor gone 12-04; fuel sender planned |

## Tested

- **Rotation, offline replay 12-17** (`./tools/test-irrigation.py`, the real
  macros, script and automations against a model of HA): 14 scenarios pass,
  including all 128 Ready/Skip combinations at two hand-over times, restart
  mid-run / across a deadline / in the 15 s swap, a reload during a walk,
  Pump Controller offline at a deadline, A4 alone, every line skipped. The
  same scenarios on the 12-16 files: 13 of 14 fail.
- **Dashboard tiles, mock states 12-17**: offline, unknown, sensor fault,
  missing meter, failed stop, lockout not confirmed, idle slot, overdue,
  run limit, pending swap. A one-off check, not kept in the repo.
- **Pump Controller on the board 12-17**: boots with every line off and the
  lockout on; changing A1's Run Duration in HA changed its logged limit
  (3.5 h → 4.5 h, 3.0 h → 4.0 h).
- Earlier: Pump Controller's unload hold on the bench 12-12; hand-over
  with a fake pressure 12-12; recycle proof with fake meters 12-12; v2 on
  water 2026-10-09 (PLAN.md section 16).

## Not tested yet

- The rotation on the real HA engine with Winter mode off, and on water.
- A run-limit trip: bench (HA lost, Wi-Fi lost, reboot near the limit, a
  second "on" to an open line, expiry during an unload), then on water.
- A reboot in mid-unload (snapshot now in flash); Pump Monitor losing its
  shutdown progress on a reboot is not addressed.
- Everything on the first-water list (PLAN.md, "First water 2027").
