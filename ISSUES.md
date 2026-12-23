# Pump Monitor winter work list

Reviewed December 17, 2026 at `89fe73b`. Covers Pump Monitor, Pump Controller,
Home Controller, and the Home Assistant (HA) dashboard and automations.

**Start with [01](#01-start-a-fresh-timer-when-the-next-run-uses-the-same-line).** Pick one item, read its details below, and check it
off here once its verification passes. Record the commit or test date beside
the checkbox. Keep the numbers stable so notes can refer to them.

The proposed division of work keeps scheduling in HA, pump protection on
Pump Monitor, and watering limits on Pump Controller. Priorities reflect the
review. Hardware changes and new limits are proposals pending validation.

## Checklist

### Critical during automated watering

- [x] [01. Start a fresh timer when the next run uses the same line](#01-start-a-fresh-timer-when-the-next-run-uses-the-same-line) — replay 2026-12-17. Each slot stores its own end, so the same line keeps running with a fresh one. The example differs now: skipped B lines idle their slots (Casey 12-17)
- [ ] [02. End the current run when no next line is eligible](#02-end-the-current-run-when-no-next-line-is-eligible) — fixed and replayed 2026-12-17 (A4 alone, all skipped, last Ready line to Error: lines close, one message, sunset opens A4 once). Open: recycle status on water; an active unload is not respected
- [x] [03. Recover the original run deadline after an HA restart](#03-recover-the-original-run-deadline-after-an-ha-restart) — replay 2026-12-17: restart mid-run, across the deadline, in the swap; reload during a walk. Not done: transition progress, a failed-start check
- [ ] [04. Enforce maximum field run times on Pump Controller](#04-enforce-maximum-field-run-times-on-pump-controller) — flashed 2026-12-17: Run Duration + 1 h (A at most 5 h, B 9 h), counted on the relay, kept in flash; the board's computed limit seen in its log. Open: every bench test below and the water test; no time-remaining entity, no override

### High priority for spring

- [ ] [05. Recover an interrupted unload or shutdown](#05-recover-an-interrupted-unload-or-shutdown) — partly, flashed 2026-12-17: Pump Controller keeps the unload flag and snapshot in flash and carries on after a reboot. Untested. Pump Monitor's shutdown progress: not done
- [ ] [06. Confirm that Pump Controller released the unload](#06-confirm-that-pump-controller-released-the-unload)
- [ ] [07. Distinguish motor operation from pressure](#07-distinguish-motor-operation-from-pressure)
- [ ] [08. Detect declining recycle flow and meter faults](#08-detect-declining-recycle-flow-and-meter-faults)
- [x] [09. Test schedule changes and failures automatically](#09-test-schedule-changes-and-failures-automatically) — 2026-12-17: `./tools/test-irrigation.py`, 14 scenarios incl. all 128 combinations. Not covered: reordered lists, short nights, failed relay commands other than the board offline
- [x] [10. Show offline, unknown, and fault states accurately](#10-show-offline-unknown-and-fault-states-accurately) — mock render 2026-12-17 (one-off node check, not in the repo); live on the dashboard
- [ ] [11. Show the current run, countdown, and next action](#11-show-the-current-run-countdown-and-next-action) — partly, 2026-12-17: a Slot / Ends / Time left row on the status tile, run-limit banner. Open: start time, hand-over precedence, phone and desktop layouts not looked at
- [ ] [12. Preview the effective schedule and flag conflicts](#12-preview-the-effective-schedule-and-flag-conflicts)
- [ ] [13. Add pond level and water balance trends](#13-add-pond-level-and-water-balance-trends)

### Maintenance and reliability

- [ ] [14. Extend Winter Lockout to Home Controller](#14-extend-winter-lockout-to-home-controller) — flashed 2026-12-17, the same lockout as Pump Controller's; on the real board it refused a Manual and an Auto start and came back on after a restart; the Winter mode automation drives both and the banner shows each board. Open: a board offline at the season change is not caught up (banner only); the automation's two-board step has not run yet
- [ ] [15. Separate maintenance and blowout from scheduled watering](#15-separate-maintenance-and-blowout-from-scheduled-watering)
- [ ] [16. Report interrupted and missed lawn runs](#16-report-interrupted-and-missed-lawn-runs)
- [ ] [17. Add a readiness panel and a maintenance page](#17-add-a-readiness-panel-and-a-maintenance-page)
- [ ] [18. Replay recorded pressure traces and controller failures](#18-replay-recorded-pressure-traces-and-controller-failures)
- [ ] [19. Share common lawn firmware between controllers](#19-share-common-lawn-firmware-between-controllers)
- [x] [20. Document deployed behavior and outstanding tests](#20-document-deployed-behavior-and-outstanding-tests) — 2026-12-17: [CURRENT.md](CURRENT.md); `ruby tools/ha-drift.rb` OK

### Commissioning and follow-up

- [ ] [21. Complete attended first-water checks in 2027](#21-complete-attended-first-water-checks-in-2027)
- [ ] [22. Decide how heat pauses and make-up runs should work](#22-decide-how-heat-pauses-and-make-up-runs-should-work)

## Issue details

### 01. Start a fresh timer when the next run uses the same line

At review time, HA had A1–A4 Ready, B1–B3 on Skip, a change time of 8 AM,
25-minute walks, and three-hour A runs. With a simulated 9 PM sunset and a
prompt Friday hand-over, the repo's [rotation macros](ha/irrigation.jinja)
selected the following sequence.

| Start | Run |
|---|---|
| 8:00 AM | Walk A4 |
| 8:25 AM | Walk A1 |
| 8:50 AM | Walk A2 |
| 9:15 AM | Walk A3 |
| 9:40 AM | Full run A3 |

[Next Auto Line](ha/irrigation-scripts.yaml#L90) requests A3 on again.
The [timer](ha/irrigation-automations.yaml#L251) waits for a transition to
`on`. A3 is already on, so the new run can lose its timer and continue
indefinitely.

In a local replay of all 127 nonempty Ready/Skip combinations, 51 selected
the same line across that boundary, 75 changed lines, and one had no eligible
full run. These counts describe selection under the simulated conditions.
They do not measure failures on live equipment.

**Change.** Start a timed run explicitly, even when the relay stays on.
Keep accumulating continuous valve-open time for the independent limit in
[04](#04-enforce-maximum-field-run-times-on-pump-controller).

**Verify.** In the example, A3 stays open at 9:40, the full run ends at
12:40 PM, and the rotation advances once. Repeat with only A1 Ready.

### 02. End the current run when no next line is eligible

The [empty selection branch](ha/irrigation-scripts.yaml#L39) sends a message
and exits without ending the previous run. With only A4 Ready, its daylight
walk can leave it open while the message says it is waiting for dark. The
[sunset trigger](ha/irrigation-automations.yaml#L318) requires all A/B lines
to be off.

**Change.** Handle the end of a run independently of the next selection.
Coordinate the transition to recycle with Pump Monitor, respect an active
unload, and report any unconfirmed transition. Distinguish waiting for dark
from having no Ready lines.

**Verify.** Replay A4 alone, every line skipped, and the last Ready line
entering Error. Check the previous relay, recycle status, notification, and
whether sunset starts A4 exactly once when eligible.

### 03. Recover the original run deadline after an HA restart

The [seven field timers](ha/irrigation-automations.yaml#L251) depend on
`for:` waits. [HA resets those waits on restart or automation reload](https://www.home-assistant.io/triggers/state/).
The [field relays](pump-controller.yaml#L401) restore their state independently.

**Change.** Persist the active line, walk or full run, start, deadline, and
transition progress. At startup and reconnect, compare that record with the
controller. Detect overdue runs, failed starts, and interrupted 15-second
overlaps before advancing the pointer or consuming a walk slot.

**Verify.** Restart halfway through a run, during a swap, and across a
deadline. Reload automations during a walk. The original deadline survives,
no line gets an extra full run, and the pointer advances only once.

### 04. Enforce maximum field run times on Pump Controller

HA's duration helpers allowed up to 24 hours at review time. The
[field switches](pump-controller.yaml#L452) have no independent runtime
limit. A network outage or a forgotten manual opening can leave a line on.
[Field A](docs/fields.md#L63) has a history of pooling and flooding.

**Change.** Evaluate a four-hour continuous limit for A and agree on a
separate B limit. Preserve elapsed time across resets and repeated commands.
Expose time remaining, timeout reason, and any explicit maintenance override.
Define how expiry interacts with unavailable recycle, unload, and an invalid
clock before enabling automatic closure.

**Verify.** Bench-test HA loss, Wi-Fi loss, reboot near expiry, repeated
opens, manual operation, and expiry during unload. Confirm that repeated
commands cannot extend the limit silently. Validate the response with an
attended water test.

### 05. Recover an interrupted unload or shutdown

[Pump Controller](pump-controller.yaml#L679) keeps its pre-unload relay
snapshot in RAM while the relays themselves restore from flash. A reboot
can make temporarily opened A1–A3 look like the original state.
[Pump Monitor](pump-monitor.yaml#L313) also loses its shutdown progress.

**Change.** Define recovery for each phase on both boards. Preserve enough
information to distinguish normal watering from a temporary unload. Surface
an unresolved recovery instead of silently declaring success.

**Verify.** On the bench, reset each board separately and together during
request, pressure wait, loop open, release delay, and release. Repeat with
one A line already open, a lost HA connection, and Winter Lockout active.

### 06. Confirm that Pump Controller released the unload

[Pump Monitor](pump-monitor.yaml#L950) drops its requests and waits three
seconds before reporting release. [Pump Controller](pump-controller.yaml#L721)
honors either the hard line or HA fallback. A lost HA release can leave the
fallback asserted after the hard line drops.

**Change.** Expose requested, active, blocked, released, timed out, and
recovery required. Evaluate a local acknowledgement path between boards.
Define the response to missing confirmation before changing starter behavior.

**Verify.** Simulate a stuck request, lost HA release, lockout, and timeout.
The display must distinguish a release request from confirmed restoration.

### 07. Distinguish motor operation from pressure

[Pump Running](pump-monitor.yaml#L1290) is derived from pressure alone.
Ice previously produced high readings with the motor stopped. A failed
transducer can also make stop confirmation unreliable.

**Change.** Show pressure, sensor validity, and Shelly power independently.
Flag disagreements. Evaluate a local motor-running input with the electrician
so protection can remain independent of HA.

**Verify.** Replay high pressure with zero power, a missing power reading,
and a failed transducer during shutdown. An unknown state must remain
distinguishable from a confirmed stop.

### 08. Detect declining recycle flow and meter faults

The [recycle logic](pump-monitor.yaml#L1367) detects sustained low flow.
It gives little advance warning of restriction, and a low reading alone
doesn't identify the failed part.

**Change.** Calibrate each meter first. Compare measured and expected flow
at known positions, warn on persistent decline, flag unexpected flow through
a closed CV, and distinguish missing meter data from a measured zero.
Start with advisory alerts.

**Verify.** Establish clean-strainer baselines for both CVs. Replay a
gradual decline, a missing signal, and unexpected pulses while closed.
Confirm that a normal swap does not raise a nuisance alert.

### 09. Test schedule changes and failures automatically

An all-Ready simulation misses the Friday failures in [01](#01-start-a-fresh-timer-when-the-next-run-uses-the-same-line) and [02](#02-end-the-current-run-when-no-next-line-is-eligible).

**Change.** Add a repeatable local test harness for the real
[macros](ha/irrigation.jinja), [scripts](ha/irrigation-scripts.yaml), and
[automations](ha/irrigation-automations.yaml). Exercise all 128 Ready/Skip
combinations including none Ready, Error transitions, late Friday starts,
short nights, reordered lists, Monday hand-over, and failed relay commands.

**Verify.** One offline command reports the first failing sequence, expected
deadline, actual relay states, and next pointer. Include tests for same-line
renewal, zero eligible lines, A4 finishing by sunrise, and restart recovery.

### 10. Show offline, unknown, and fault states accurately

The [status tile](ha/gen-pump-monitor-dashboard.rb#L197) treats any Pump
Running value other than `on` as stopped. The
[recycle tile](ha/gen-pump-monitor-dashboard.rb#L358) can show “Pump off”
when the board is unavailable.

**Change.** Display Running, Stopped, Offline, Unknown, and Sensor Fault
explicitly. Apply the same distinction to Winter Lockout and recycle proof.
Use the board's reported proof state and distinguish checking from proven.

**Verify.** Render mock states for a disconnected board, unavailable meter,
missing lockout, pending swap, and failed stop. No missing value should
produce a reassuring status.

### 11. Show the current run, countdown, and next action

The main view should answer what is watering, when it finishes, what comes
next, and whether Casey needs to do anything.

**Change.** Use the deadline from [03](#03-recover-the-original-run-deadline-after-an-ha-restart). Put the active line, walk/full
run, start, finish, time left, and next line above the charts. Keep pressure,
expected pressure, delta, field flow, power, pond, and CV proof visible.
Give pending hand-overs and faults precedence over the normal summary.

**Verify.** Check phone and desktop layouts for watering, manual C,
recycle-only, hand-over, winter, and offline states. The countdown must agree
with the run that actually owns the valve.

### 12. Preview the effective schedule and flag conflicts

The [Schedule page](ha/gen-pump-monitor-dashboard.rb#L530) checks neighbouring
A lines in the saved order. Skipping B lines or moving A4 to darkness can
create different neighbours.

**Change.** Preview the next 12 hours using the scheduler's selection rules,
including walk minutes, per-line durations, Skip/Error, darkness, and
waiting periods. Mark times that depend on a hand valve as estimates.

**Verify.** Compare the preview with the scheduler for all Ready, all B
skipped, and a delayed Friday hand-over. Warnings must follow the runs
that would actually occur.

### 13. Add pond level and water balance trends

The December 16 measurements suggest approximately 95,000 gallons full,
1,530 gallons per inch near full, and 15,600 gallons in the top 11 inches.
The old pond indicator is offline.

**Change.** Calibrate the [planned sender](TODO.md#L1028) inch by inch
relative to the overflow lip. *(12-18: bench ohms per inch measured, table
in the TODO item: 11 steps ~0.84 in apart, switch points measured both ways (they differ
by ~0.4 in), 8 5/16 in of usable travel. Still to do: the check in water
against the lip.)* Display inches low, trend, estimated supply
deficit, and estimated inflow. Mark overflow, out-of-range readings, and
missing data so the display does not imply false precision.

**Verify.** Compare against manual measurements and known watering changes.
Use a season of observations to guide manual weir adjustment before
considering automatic control.

### 14. Extend Winter Lockout to Home Controller

[Winter mode](ha/irrigation-automations.yaml#L447) disables lawn schedules.
Only Pump Controller currently has a local lockout. Home Controller can
restore [hand-opened zones](home-controller.yaml#L65) after reboot.

**Change.** Add a persistent Home Controller lockout under the existing HA
Winter Mode switch. Show each board's acknowledgement independently.

**Verify.** Bench-test automatic, manual, and restored starts while locked.
Test a board being offline during the season change and reconnecting later.

### 15. Separate maintenance and blowout from scheduled watering

Disabling Winter Mode for blowout also re-enables the seasonal schedules.
Manual lawn operation is intentionally preserved through a reboot.

**Change.** Define a maintenance mode that keeps schedules suspended and
makes hand-opened zones obvious. Preserve the existing
[blowout workflow](docs/controllers.md#L73). Define how maintenance exits
and how it interacts with winter lockout and field timeouts.

**Verify.** Bench-test a scheduled start during maintenance, a reboot with
a hand zone open, and exit back to winter. Verify that no automatic timeout
unexpectedly closes a required compressor flow path.

### 16. Report interrupted and missed lawn runs

Both [Home Controller](home-controller.yaml#L65) and
[Pump Controller](pump-controller.yaml#L115) close interrupted automatic
zones on reboot. A start timestamp alone cannot establish completion.

**Change.** Track scheduled, started, completed, skipped, missed, and
interrupted runs. Show the last affected zone and reason. Leave any
make-up decision explicit.

**Verify.** Simulate a reboot mid-cycle, a missed start while offline,
a deliberate skip, and a manual stop. Each should produce a distinct result.

### 17. Add a readiness panel and a maintenance page

**Change.** Show connectivity for all three boards, lockout agreement,
meter calibration, ICE installation, unload verification, pond availability,
and schedule status. Separate manually recorded commissioning checks from
live telemetry. Group CV service controls, raw pulses, calibration, firmware
versions, uptime, and diagnostics on the maintenance page.

**Verify.** With one board offline or an installation check outstanding,
the dashboard identifies the exact gap. Everyday watering controls remain
easy to reach on a phone.

### 18. Replay recorded pressure traces and controller failures

**Change.** Build local fixtures from the [October results](PLAN.md#L664)
and available recorder history. Cover normal A runs, C swaps, cracked elbows,
dead head, recycle-only idle, unloading, and a frozen transducer. Compare the
[logic simulator](docs/pump-logic-simulator.html) with firmware behavior.

**Verify.** Tests assert transitions, timing, alerts, and actions that must
never occur. Label synthetic inputs separately from measured traces.

### 19. Share common lawn firmware between controllers

The two YAML files repeat lawn sequencing, Auto/Hand behavior, RTC stamps,
and totals. Fixing one copy can leave the other behind.

**Change.** Extract shared behavior into ESPHome packages after capturing
the current behavior in tests. Keep relay mappings, zone counts, and field
unload logic specific to each board.

**Verify.** Validate all three configurations with
`CHECK=1 ./upload.sh <config.yaml>`. Compare HA entity IDs and bench-test
Auto, Hand, Next, restart, lockout, and totals on both lawn controllers.

### 20. Document deployed behavior and outstanding tests

The [v2 plan](PLAN.md), [v3 design](SAFETY.md), [measurement history](TODO.md),
and firmware headers mix historical behavior, proposals, and deployed code.

**Change.** Add a short `CURRENT.md` or an equivalent section in the
[README](README.md). Record ownership, deployed versions, physical wiring
status, and the most recent bench and water tests. Link to older decisions.

**Verify.** A reader can tell who owns scheduling, which limits are enforced,
what is wired, and what still needs water testing without reconciling old
plans. Check HA exports with `ruby tools/ha-drift.rb` before committing HA
changes.

### 21. Complete attended first-water checks in 2027

**Change.** Use the [first-water checklist](PLAN.md#L55) alongside the
[v3 operating notes](README.md#auto-lines-and-the-reflex). Include meter
calibration, recycle failover and swap, A/B and C pressure estimates,
actual B rates, C-swap logging, Line Health, run limits, and unload recovery.
Track physical ICE wiring and the AO4 → D4 connection separately.

**Verify.** Record date, firmware revision, configuration, measurements,
result, and remaining limitations for each test. The October 2026 manual
stop used four Field A lines. The v3 unload requests A1–A3. The earlier
result does not establish that the new sequence works under pressure.

### 22. Decide how heat pauses and make-up runs should work

[SAFETY.md](SAFETY.md#L234) describes weekend pauses and owed watering time.
The current automation rotates continuously while Auto Lines is on.

**Change.** After the basic rotation is proven, settle pause hours, remaining
time, make-up limits, and Monday cutoff. Decide how to resolve conflicts
with A4 darkness, neighbouring A runs, and manual C hand-over.

**Verify.** Replay a complete weekend with a late Friday start, a skipped
line, a repaired line, and a pause mid-run. Compare delivered hours per
line with the intended weekly totals and show any time left unserved.
