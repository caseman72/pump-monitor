# Pump safety and running scenarios (v3 design)

Started 2026-12-08 (Casey). A working document: the rules and numbers here
get adjusted as the hardware goes in and the season gives data. It
replaces the v2 minimum-flow guard and reflex (PLAN.md section 4), revises
ICE (PLAN.md section 9) and builds on the residual alarm (PLAN.md sections
6-8). PLAN.md keeps the history.

Tags: **[measured]** = on water or the bench, with a date. **[decided]** =
Casey's call. **[proposed]** = a starting value, not yet agreed.
Everything untagged is reasoned.

Hardware and pins: [`docs/pump-monitor-schematic.html`](docs/pump-monitor-schematic.html).

**Priorities [decided 2026-12-09]:** 1. protect the pump, 2. water the
fields (with flexibility: skips, Needs Attention, make-up), 3. analytics
(water ledger, health). Build order (section 10) follows this.

## 1. Principles

1. **Proof, not inference [decided].** v2 commanded the recycle valves
   (CVs) and inferred the rest from pressure, so nobody knew whether a CV
   had actually opened. Flow meters on both CV returns now *prove* that
   water is going back to the pond.
2. **The pump is safe on proven recycle.** With water returning to the
   pond the pump is never truly dead-headed: 4.6 GPM is ~3.5× its thermal
   minimum (~1.3 GPM). A short dead head with the CVs closed is also fine
   (Rick dead-heads their pump daily).
3. **Stopping the pump does not stop flooding [decided].** The canal keeps
   delivering ~100 GPM; with the pump off the pond overflows into the
   ditch and the back field. A stop only picks *where* it floods, so it is
   the last resort.
4. **Who is around decides the response [decided].** Home: Casey fixes
   it. Away but local: Casey drives over. Away and remote: unload, then
   stop the pump.
5. **Every stop unloads first.** Stopping at ~60 psi blew the suction line
   off in the pond (README "Pump Unload"). See section 7.

## 2. Running scenarios

| # | Running | Flow | Pump psi | Control | Protection |
|---|---|---|---|---|---|
| 1 | Nothing (pump on) | 4.6 GPM recycle | 58.8, 3.25 kW **[measured 10-09]** | pump-monitor | proven recycle (mode 3) |
| 2 | One manual C line | 86-99 GPM | 49.7-51.3 **[measured 08-28..31]** | Casey, risers | mode 2 |
| 3 | C to C swap, open-next-then-close | ~180 GPM briefly | 19-22 for 1.5-2 min **[measured]** | Casey | normal, no action |
| 4 | C swap done backwards: close, then open | → 0 GPM field | rises toward dead head | Casey | mode 2 → 3 → 2.5 → 2 |
| 5 | One A line | ~75-80 GPM | 52.8-53.3, 4.45 kW **[measured 10-09]** | pump-controller | mode 1 |
| 6 | One B line | ~76-80 GPM (as-built chart) | ~53, not yet run | pump-controller | mode 1 |
| 7 | Hand-over auto → manual (A + C open) | ~170 GPM, past 5 HP | < 40 | Casey opens riser; HA closes Field A | short; thermal overloads |
| 8 | Lawn zone on top of any of these | + zone GPM | −1.5 to −4 **[measured]** | lawn schedule | included in expected pressure |
| 9 | Lawn zone alone | unmeasured | high | lawn schedule | mode 3 (CVs open) |
| 10 | Field line didn't open | recycle only | ~58.8 | — | mode 1: pump is on proven recycle; alert |
| 11 | Too much flow: broken head, elbow, riser, unlatched pipe | + excess GPM | low | — | section 5 |
| 12 | Valve stuck open | that line's flow | that line's expected | — | section 5 |
| 13 | Pond low | — | suction risk | — | level sender on A2 (planned), alert |
| 14 | Blow-out | air, pump off | — | Casey | transducer isolated |

## 3. Modes [decided, details proposed]

Pressure is the only measure of field flow. The flow meters measure
recycle only.

**Mode 1: automated line(s) running.** The primary CV at 50 %, the
secondary closed **[decided 12-12]**: the meter now shows a failure, so the
second valve no longer has to run just in case. 50 % on one valve = 4.6
GPM, the same as 25 % + 25 % **[measured bucket 10-01]**. A strainer
(50 mesh) sits between each CV and its meter.
- The primary's meter shows flow → normal.
- **The primary shows no flow for 30 s → it goes into ERROR (ntfy "CVn
  strainer"); open the secondary to 50 %; once the secondary shows 30 s of
  flow it becomes primary and the failed CV closes, so its strainer can be
  cleaned [decided 12-12: open, verify, then close - never a moment
  without proven recycle].** No swap back: the new primary runs until it
  fails, so both CVs get used. An errored CV is never opened by the board;
  Casey cleans the strainer and presses **CVn Reset**, which makes it the
  secondary again **[bench-tested 12-12 with fake meter readings]**.
- **Swap Primary CV (on demand) [decided 12-15]**: the same open, verify,
  then close order, so the primary's strainer can be cleaned before it
  fails. The secondary opens to 50 %; after 30 s of flow it becomes
  primary and the old one closes (a clean secondary, no error). No flow →
  the secondary goes into error and the primary stays. With the pump
  stopped or Auto Lines OFF it only changes which CV is primary
  **[simulator-tested 12-15; on the real board only with the pump off:
  primary 1 → 2 → 1, CVs stayed 25/25]**.
- **The secondary then shows no flow too, or is still in error (never
  reset) → both in error; keep running on the field line, alert;
  unload and stop only on a dead head [decided 12-11]**: a valid reading
  ≥ 57 psi for 5 s **[changed 12-12 from 59.4]**: 59.4 came from the fitted
  curve (40 GPM), but the real dead head peaks at 58.3–58.8 **[measured
  10-09]**, so 59.4 would never fire; every line runs ~53. A failed attempt is retried every 2 min. Stopping a pump that the
  field is still cooling would only flood the pond for nothing.
- The dead CV is left where it is (likely still open: a dead meter or a
  clogged strainer, not a closed valve) **[decided 12-11]**. The CVs hold
  their position without power, so recycle proven at the switch to auto
  stays physically there unless someone closes a valve.
- "No flow" = commanded ≥ 25 % but under ~1 GPM for 30 s **[proposed]**.
  Flow is the pulse *rate*, never the input level: a stopped rotor can
  park its magnet on the sensor and hold the DI (and its LED) on with
  no flow **[bench 12-11]**.
- A field line that didn't open is not a pump problem here: the pump
  runs on proven recycle. It is a residual alert (section 4).

**Mode 2: manual line running.** CVs closed.
- Expect the line's estimate (~47-51 psi, ~100 GPM).
- **Pressure rises above the estimate (by ~10 %, 51 → 56) → open the CVs
  to 25 % → mode 3.** Lawn zones are known, so a change they explain is
  not a trigger.
- A rise that stays within the estimate is normal.

**Mode hand-over [decided 12-12, built in PM, bench-tested; supersedes the
pressure-triggered entry into mode 2 below]:** Casey (or an 8 am
automation, later) flips **Auto Lines**; the pressure tells the board
when the valve was actually moved.
- **Going manual:** Auto Lines OFF → nothing moves. Casey opens the C hand
  valve → 5 psi drop for 3 s → the running A/B line is asked off (HA →
  Pump Controller) and the CVs close → mode 2. The overlap lasts seconds,
  far below what trips the starter's heaters. Then the reflex and
  dead-head watch guard the pump.
- **Going auto:** Auto Lines ON → the primary opens at once (C still
  runs, so no dead head). Casey closes the C valve → 5 psi rise for 3 s →
  the next line is asked for → mode 1 (mode 3 until it opens).
- The ask is not pump-critical (HA is needed for the line list anyway):
  lost, it means two lines until the heaters trip, or recycle only.

**Mode 2.5: handing back to the manual line.** From mode 3:
- Pressure drops (someone opened a line) → close one CV, wait until
  pressure is stable, close the other → mode 2.
- Pressure rises again while closing → reopen → mode 3.
- Exit test **[proposed]**: below the estimate + 10 %, steady 30 s, so a
  next line that runs higher than the last does not strand the CVs open.
- Purpose: someone can close the old line *before* opening the next
  (scenario 4) and nothing bad happens.

**Mode 3: recycle only.** The primary at 50 %, same meter rules as mode 1.
Safe to sit here indefinitely.

## 4. Expected pressure and the residual

As PLAN.md sections 6-8: a line table in GPM, expected pressure from the
one pump curve (61.3 − 0.001165 × GPM², **[measured fit 08-25]**),
residual = measured − expected. The flow meters replace the modelled
recycle term with a measured one. Lawn zones are known to HA and the
controllers, so they are part of the expected value.

Near shutoff the curve is flat: at 58.8 psi it reads ~46 GPM when the
truth is 4.6. GPM from pressure is good at 50-100 GPM only; "nothing is
flowing" is decided on pressure (≥ 58) and power (3.25 vs 4.45 kW).

## 5. Too much flow (pressure low)

What a drop means, by the pump curve:

| Running | Drop | Extra flow |
|---|---|---|
| C line, ~51 psi | 5 psi (10 %) | ~+20 GPM |
| C line | 10 psi (20 %) | ~+38 GPM ≈ a riser off (−9 psi **[measured 08-27]**) |
| A line, ~53 psi | 5 psi | ~+30 GPM |

One 5/32 impact head ≈ 5.2 GPM ≈ 1 psi (2026-12-15 fit on the one pump curve). A cracked Falcon elbow showed as flow
cycling 76 ↔ 90 GPM **[measured 09-27]**. ~20 Field A heads are still on
the old elbows and are expected to break (one found broken 12-08,
blow-out suspected); the funny-pipe heads are not.

**Severity = extra gallons until the next changeover** (excess GPM × hours
left). 20 GPM with 1 h left = 1,200 gal: ride it. The same with 23 h left =
27,600 gal: act. Act threshold **[proposed]**: 10,000 gal.

**Manual line:** the controller cannot close a riser. Alert ladder
(section 6); the response depends on presence:

| Casey | Small (≥ 10 % low, under the gallon threshold) | Big (≥ 20 % low, or over the threshold) |
|---|---|---|
| Home | ntfy; at night waits for morning | ntfy + lights; Casey fixes it |
| Away, local | ntfy | ntfy + call; Casey drives over |
| Away, remote | ntfy | unload, stop the pump (pond overflow accepted) |

Time-gate everything well past a C swap (19-22 psi for 1.5-2 min).

**Automated line:** close it and see where the pressure goes:

| After closing the line | Means | Action |
|---|---|---|
| goes to recycle idle (~58.8) | leak on that line | red flag, ntfy, next line |
| stays low | leak upstream: mainline, or a valve stuck open | section 5 manual table by presence |
| lands on another line's expected | that line's valve is stuck open | alert; let it run ~1 h until troubleshooting (Field A 4 h cap still applies) |
| every line in turn flags | something shared | stop the schedule, sit in mode 3, all lines red |

## 6. Alerts [proposed]

| Step | When | How |
|---|---|---|
| 1 | residual out of band 60 s | ntfy (HA) |
| 2 | big, not acknowledged ~10 min | blink the house lights |
| 3 | still not acknowledged | phone call (service not set up yet) |

Acknowledging ("I opened that riser on purpose") cancels the ladder. No
4 am call for something that can wait until morning.

Every automatic action starts alert-only and is enabled one at a time
(PLAN.md section 8 rule).

## 7. Stopping the pump

1. Open the CVs to 100 % and Field A lines A1-A3 (Pump Unload: 52.9 →
   25 psi in 8 s **[measured 10-09]**). The lines are the real unload:
   when both CVs are dead (the recycle-proof case) the CVs do nothing.
   The request is a hard line **[decided 12-11, "Plan B"; HA as a
   simultaneous second path dropped: the boards sit side by side, ~1 ft
   of wire; HA came back 12-12 as the fallback below]**: Pump Monitor
   AO4, 10 V → pump-controller D4. Pump-controller holds A1-A3 open while
   it is on, then puts each line back as it was (capped at 5 min).
   **Fallback [decided 12-12]:** still not under 30 psi 15 s after the hard
   line → also pump-controller's `Unload` switch through HA (cut wire,
   dead AO4/D4). Either request holds the lines; release drops both.
   Wait for a valid reading under 30 psi, **up to 60 s [decided 12-11]**:
   the low point is while the opened lines fill (the switching dip);
   once full, the nozzles push the pressure back up, so longer is not
   better. A dead head itself is fine
   for ~10 min (Casey). If pressure is
   already low, the leak has unloaded the pump: go straight on.
2. Open the ICE loop (REL5, the one relay in the loop).
3. Confirm the pump stops within 120 s; else Pump Shutdown Status =
   Problem. If pressure never got under 30 psi the stop is aborted
   instead (pump left running, also Problem).
4. Close everything.

Built in v3 as the **Pump Shutdown** button (script `pump_stop`), bench
tested 12-08; the unload path is untested with pressure. Callers: Casey's
button, and both meters dead (12-11). Away-remote big leak comes with
step 7.

The pump restarts only by hand (latching starter).

## 8. Weekly rotation [decided parts, rest proposed]

- **Manual C lines Monday-Thursday**: C3, C1, C4, C2, 24 h each **[decided]**.
  Casey swaps them by hand at ~08:00.
- **Automated lines from Thursday's line closing to Monday 08:00**
  **[decided]**. Casey only closes C2; the controller takes it from there.
- **Field A**: 3 h runs. It always pools; the gap lets it settle
  **[decided]**. Never two neighbouring A lines in a row (A1 → A2 is bad).
- **Field B**: ~~4 h runs~~ the same Run Duration as Field A, so all seven
  lines get equal hours, and three runs per block **[decided 12-23]**. B1 7 × #12, B2 8 × #10, B3 7 × #12,
  ~76-80 GPM each (field-b as-built). B2's heads sit over the septic
  drainfield.
- Falcons put down ~2× the water of the old impacts, so the same water
  takes about half the time.

### The automated list [decided 2026-12-08]

**A4 → A1 → B1 → A2 → B2 → A3 → B3**, then again. One pass = 24 h (4 × 3 h
+ 3 × 4 h). Every A run has a B run on each side.

*Set on Pump Monitor's Schedule page since 12-17:* three lists (run, Friday
walk, Field C), dragged into order, then **Apply**. The order lives in HA,
which opens the lines one by one; the Pump Controller holds no order. HA
had been running A1 → A2 → A3 → A4 → B1 → B2 → B3 (breaks the
no-neighbours rule; the page warns about any such order). Since 12-17
(*Reset list* refills these):

- **Walk:** A4 → A1 → B1 → A2 → B2 → A3 → B3 (the list above; A4 first, in
  daylight, so Casey sees it).
- **Run:** B2 → A3 → B3 → A4 → A1 → B1 → A2, the same cycle written from
  where the run starts after the walk (pass 1 in the table below), so A4
  is not read as running at noon. Friday's Schedule Change puts the run
  pointer at the top.
- **Field C:** C3 → C1 → C4 → C2.

Rules the controller follows:

1. **Start:** only from idle (mode 3) and only once HA's schedule says it
   is the automated part of the week. Casey closes C2 → pressure rises →
   CVs open → the list starts. A backwards swap mid-week never starts it.
   Field A can never stack on an open C line (A + C ≈ 170 GPM, past 5 HP).
2. **Walk-through first:** every line ~25 min in list order, so Casey sees
   each one run **[proposed length]**. *Built in HA 12-16:* each A/B line
   has its own Friday walk minutes (default 25) on Pump Monitor's Setup
   page. Schedule Change counts the Ready lines on Friday, Next Auto Line
   marks each opened line a walk run while any are left, and the Auto Line
   Timer runs it for its walk minutes. The walk has its own order, from the
   top (12-17); then the full run hours follow in the run order from where
   its pointer is, except the first full run (below).
   **A4 at night, built 12-17:** an A4 full run starts only between sunset
   and sunrise minus its Run Duration (sun.sun). The first full run after
   the walk starts at the Ready line that brings A4 into the dark soonest
   (all Ready = a 24 h pass, so A4 then lands ~22:00 every night, the B2
   start in the table). If Skips shift it into daylight, A4 is passed over
   (A4 Waiting for Dark on) and runs at the first line change after dark,
   ahead of the order; at sunset with nothing open it starts then. The
   flag clears Friday and Monday. Simulated 12-17 (late June sun, all
   Ready): every line 3 full runs, A4 Fri/Sat/Sun 21:55. A runs set to 3 h
   (were 4 h live). Monday clears it. Not yet run with water.
   **The run is a fixed clock [decided 12-17, Casey], built 12-17:** every
   line in the run order has its slot. A Skip or Error line's slot is
   spent idle for its Run Duration (all auto lines closed, the primary CV
   carries the pump) instead of the list moving up, so one Ready line
   runs once per pass, not back to back. This replaces "the list skips
   the line" below for the full runs; the walk-through still passes over
   Skip and Error lines. Each slot's end is a stored time (Irrigation Run
   Ends), and Pump Controller closes any line open past its Run Duration
   + 1 h by itself. Replayed offline 12-17 (tools/test-irrigation.py).
3. **Hot window** (Sat/Sun 11:00-17:00 **[proposed hours]**) **pauses** the
   running line at 11:00; it resumes for its remaining time at 17:00 and
   the list carries on **[decided 12-08]**. Friday runs straight through
   (Casey is there). Idle costs 3.25 kW vs 4.45 watering **[measured]**;
   the pump cannot be restarted remotely, so idling is the only "off".
4. **End:** Monday 08:00. Whatever has not run goes to the make-up queue.
5. **Hand-over Monday:** the list has finished (make-up slot or idle);
   Casey opens C3 from recycle; mode 2.5 closes the CVs.

With C2 closed at 08:00 Friday, the weekend runs [decided 2026-12-08]:

| Day | Runs |
|---|---|
| Thu | C2 (manual) |
| Fri | 08-11 walk-through (list order, ~25 min each) · 11 B2 · 15 A3 · 18 B3 · 22 **A4** (night) |
| Sat | 01 A1 · 04 B1 · 08 A2 → 11 · *11-17 pause* · 17 B3 · 21 **A4** (night) |
| Sun | 00 A1 · 03 B1 · 07 A2 · 10 B2 → 11 · *11-17 pause* · 17 B2 (last 3 h) · 20 A3 → 23 |
| Mon | 23:00 Sun → 08:00 make-up slot (idle if nothing is flagged) · 08 C3 (Casey) |

- Pass 1 starts at B2, pass 2 at B3: both in list order; chosen so both
  full A4 runs land at night (chickens) **[decided]**. Casey sees A4 run in
  the walk-through.
- Each line: 2 full runs (A 6 h, B 8 h), ~23-30 h apart, + the walk-through.
- **C2 closed early or late [decided 12-08]: keep the clock, push the
  delta into Monday.** Early → more pause before Sat 17:00, same end.
  Late → everything slides; the run caught at 11:00 splits around the
  pause. Example, closed 09:00: Sat A2 09-11, pause, A2 17-18, B3 18-22,
  A4 22-01 … A3 21-00 Sun; the make-up slot becomes Mon 00-08. The
  slot (8-9 h) is the limit; A4 stays at night throughout.

### Lawn zones

- Both slots **07:00 and 19:00 every day**, one controller per day.
  Casey is moving it to **alternating days**: house lawn one day, pump
  lawn the next **[decided]**. "Every other day" should count days from
  a fixed date, not day-of-month odd/even (31 → 1 gives two odd days in a
  row).
- House lawn ~65 min (zones 20/20/15/10), pump lawn ~30 min (15/15) (as
  of 2026-08-31).
- On top of a line each zone sags the pump 1.5-4 psi **[measured]**.
  Worst normal case: C4 + house lawn, 47.8 psi median, 4.98 kW
  **[measured 10-04]**.
- **They are part of the expected pressure.** HA/the controllers know
  when a zone runs, so a drop a lawn zone explains is a check, not a
  fault, and **a lawn zone starting while in mode 3 is not "someone
  opened a line"**: mode 2.5 must ignore it, or the CVs close under a
  lawn zone alone.
- Lawn alone on recycle (Mon 07:00 in the make-up slot, Sat/Sun 07:00
  whenever the list is waiting): unmeasured; safe in mode 3. Measure it
  once.
- **No line change on top of a lawn zone change [decided]:** an
  automated line change that would land when a lawn zone opens or
  changes zones waits 1-2 min. Pump-controller knows its own lawn zones;
  home-controller's need HA to pass the state. **Lawn start times move
  to 07:05 / 19:05 [decided]** so the on-the-hour runs (e.g. Sun 07:00
  A2) never collide; the rule covers shifted runs.
- Casey sometimes closes/opens a C line while a lawn zone (house zone 4,
  mist) runs: fine, the expected pressure includes the zone.
- Overlaps to expect: the Monday 07:00 zone often still runs at the 08:00
  C3 hand-over (house lawn ends ~08:05); Friday 07:00 is on top of C2.

### Line status, skips and make-up [proposed 12-08]

Every line (A1-A4, B1-B3, C1-C4) is either **OK** or **Needs attention**
(red on the HA card).

- **Who sets red:** the system (a leak or residual fault, a valve that did
  not open or close at a change) **or Casey** (a broken head seen on a walk, or
  maintenance planned ahead).
- **Who clears it:** only Casey, from HA. Clearing takes one of two
  buttons:
  - **Fixed, run it:** the time the line missed (capped at one run: A 3 h,
    B 4 h) goes back into the list.
  - **Fixed, skip it:** no time is owed; the line runs at its next normal
    turn.
- **Flags survive restarts.** pump-controller keeps the A/B flags in
  flash; HA keeps the C flags. A reboot never turns a line green.
- **A fixed line that faults again** goes red again. Any time it still
  owes is kept.

**Red line, automated list.** The list skips the line and moves to the
next one at once, so it runs *ahead* of the clock. This mirrors the
late-close rule: the hot window still pauses 11-17, and the gained time
ends up in the Monday slot. Skipping the running line works the same way:
Casey presses *Needs attention* and the next line opens.

**Where owed time goes ("Fixed, run it").** It goes into the next
allowed position after the running line:

- not in the hot window;
- not next to a neighbouring A line;
- not on a manual day.

If the list has already ended, it goes in the Monday 00-08 slot. Time
that does not fit by Monday 08:00 is dropped, because the line runs
twice a week anyway. Because the skip ran the list ahead by the same
time, inserting the line usually puts the list back on the clock.

Example: Saturday, Casey sees a broken head on A2 at 08:20.

| | 08:00 | 08:20 | 11:00 | 17:00 | 18:20 | 21:00 |
|---|---|---|---|---|---|---|
| Plan | A2 | A2 | pause | B3 | B3 | A4 |
| Skip at 08:20 | A2 | **red** → B3 | pause (B3 1:20 left) | B3 | A4 (2:40 ahead) | A4 |
| Fixed 10:00, run it | A2 | B3 | pause | B3 | **A2 2:40** | A4, back on the clock |

If A2 is not fixed by then, its Sunday 07:00 run is skipped too and the
weekend ends 3 h early. Once it is cleared with "Fixed, run it", up to 3 h
of A2 runs in the Monday slot.

**Red line planned ahead (maintenance).** Mark it before Friday. The list
skips it from the walk-through on; nothing is owed unless Casey clears it
with "Fixed, run it".

**Manual days (C lines).** The controller cannot open a C line, so on
Monday to Thursday Casey is the schedule. The system only has to know
which line is open (for the expected pressure).

- **Missed swap** (busy Wednesday): the open C line simply keeps running.
  At 08:30 HA sends a ntfy: "C1 still open, C4 due". The order holds, so
  the next swap opens the line that was due. A day lost this way comes
  out of the weekend: the list still ends Monday 08:00, and the end of
  pass 2 is what gets dropped.
- **Close a C line and leave:** the system recycles (mode 3).
  Alternatively, Casey presses **Run list now**: the automated list
  starts from where it left off, from idle only. It stops when Casey
  presses **Hand back**: the running line closes, the system returns to
  idle, and Casey opens a C line (mode 2.5 closes the CVs). Opening a C
  line while an A or B line runs is never the way back: A + C is past
  5 HP, and it looks like a leak.
- **A red C line** shows red and is skipped in the reminders. Casey
  decides whether that day goes to recycle or to "Run list now".

HA's `input_text.irrigation_schedule` becomes the manual days only (Mon-Thu
C3, C1, C4, C2); the automated list, its position and the A/B flags live in
pump-controller.

## 8b. What Casey sees [proposed 12-08]

**The controller runs the system; Casey answers it.** Everyday use is
one card. Everything else goes on a Service page Casey only opens to fix
something.

**The pump card:**

| Row | Shows | Example |
|---|---|---|
| Status | one sentence: mode, line, time left, what's next | `Watering B3 · 2:10 left · next A4 21:00` / `Recycling` / `Heat pause until 17:00` / `Manual: C1 (C4 due Wed 08:00)` |
| Health | green / yellow / red light + reason | `Red: A2 needs attention (pressure 18 % low)` |
| Pressure | gauge with the expected value marked | `52.9 psi (expected 53.1)` |
| Recycle | CV1 / CV2 flow, green when proven | `2.3 · 2.4 GPM` |
| Pond | level | `78 %` |
| Lines | 11 rows: status colour, this week's in. (gal), next run | `A2 red · 1.4 in · Sun 07:00` |
| This year | field water (gal, AF) · pump hours (watering / recycle) | `3.1 M gal (9.5 AF) · 1,210 h (880 / 330)` |

**Buttons (the only controls):**

- Tap a line → **Needs attention**, or **Fixed, run it** / **Fixed, skip
  it** (§8 line status).
- **Skip this line** = *Needs attention* on the running line.
- **Run list now** / **Hand back** (manual days, §8).
- **Unload & stop**, with a confirm step: the unload-then-stop sequence
  (§7).
- **ICE Reset** after a trip.

**Not on the card, because the controller decides them:**

| Was | Becomes |
|---|---|
| `Valve 1` / `Valve 2` sliders, pulse ± buttons, REL1-4 | modes set the CVs; sliders stay on the Service page |
| `Guard` switch, reflex psi | modes 1/2/2.5/3 replace the guard; switch removed when they land |
| `input_boolean.field_a_line_*`, `auto_open_cv1`, swap-detected automation | the list in pump-controller + mode 2.5 |
| `irrigation_schedule`, day offset | fixed manual days; the missed-swap ntfy replaces fiddling |
| `Closed Heads` | dropped? a couple of closed heads sit inside the ±10 % band; a valve off is a different line |
| Valve timing, pulse position, wiring relay, reflex, trip-failed, volts, RSSI | Service page (diagnostic) |

### What HA has today (read over MCP 12-08, nothing changed)

| Thing | State 12-08 | Verdict |
|---|---|---|
| `ICE Status` / `ICE Tripped` / `ICE Trip Failed` | "TRIP FAILED - pump still running after LOW at 10 psi", latched since the 12-07 23:19 restart; pump off | **Misleading.** A red alarm with no real fault: the ICE relay isn't wired yet, and the pump was simply off. Hide until ICE is wired; then the card's Health row shows it |
| `Irrigation Est Pressure` (template) | 60.2 psi with nothing running | **Stale model**: 4.7 GPM/head and the 60.2 fit; A/B heads helpers set to 16 each. Replaced by the firmware expected psi (PLAN §6) |
| `input_number.field_*_heads` (11), `pump/home_lawn_zone_*_heads` | A/B = 16, C = 18-19.4 | Replaced by the line table GPM; delete with the template |
| `Est Pressure Delta`, `Pump Flow GPM in PSI` | delta clamped ±10; GPM copied onto a psi axis | Graph tricks; replaced by Residual |
| `Pump Flow GPM` → `Pump Water Total` (integration) | unavailable while the pump is off | Right idea (field = curve − recycle), wrong home; becomes the firmware field-gallons counter |
| `input_text.irrigation_schedule`, `Irrigation Lines` / `Lines Next` | old 14-day rotation `C2,B2+B3\|B1,…` | Replaced by the list (pump-controller) + fixed manual days |
| `input_boolean.field_a/b/c_line_*` (11) | all off | A and B are now real pump-controller switches; only C needs "which line is open" (set by mode 2 / the swap) |
| `Valve 1/2 Percent Open` (templates) | 25 / 25 | Duplicates the valve's position; delete when nothing reads them |
| `Valve 1/2 Elapsed / Last Open / Last Close` | still in HA | Gone after the flash; remove the orphans |
| `automation.auto_open_cv1`, `auto_close_cv1`, `irrigation_rotation_line_swap_detected` | swap-detected off | Replaced by modes 2/2.5/3 |
| `script.field_a_test`, badges on the Irrigation view | | Service page |
| `bench_pump_controller_*` (~30) | unavailable | Bench device: delete from HA |
| `pump_controller_field_*_total`, `pump_lawn_zone_*_total` | **hours per line already exist** for A, B and the pump lawn (`total_increasing`, h) | Keep. Add C lines and the house lawn, and gallons alongside |
| `pump_*_energy` (daily / weekly / monthly / yearly / bill) | yearly 60.5 kWh | Keep: the cost ledger |
| `sensor.pump_temp` (SwitchBot) | 46 °F | **Add to the card**: freeze alert for the pump house |
| `binary_sensor.level_sensor_water_level_ok` | | Pond row until the sender lands |

**Status 12-15 (read over MCP):**
- Gone: `input_text.irrigation_schedule`, the line-swap-detected automation and
  the bench device (deleted 12-15, backups in
  `testing-files/deleted-ha-helpers-2026-12-15.md`).
- Kept on purpose: Est Pressure (capped at 58.3) and Est Pressure Delta (Line
  Health reads it), the heads helpers (the line GPM math) and the
  `input_boolean.field_*` markers.
- Deleted 12-15 (Casey): `automation.auto_open_cv1` / `auto_close_cv1` (off and
  unused; on, they would close CV1 whenever no A line is marked, breaking the
  primary-at-50 % recycle rule). YAML in the deletions file above.
- Kept, in use (corrected 12-16; earlier listed as unused): `Pump Flow GPM` →
  `Pump Water Total` → `Field Water This Year`, which the line log reads.
  `Pump Flow GPM in PSI` stays too: it is the GPM line on Pump Monitor's
  in-season chart.
- Deleted 12-16 (Casey): `script.field_a_test`, the 10-09 one-off. It drove
  the Field A valves from HA with the CVs at 25 %, outside v3's primary-at-50 %
  recycle rule. Copy in the deletions file above.
- Deleted 12-15 (Casey): the old Irrigation dashboard (`dashboard-irrigation`,
  Casey's bubble cards). Its Field B buttons still flipped the old
  `input_boolean.field_b_line_*` markers (B1-B3 are Pump Controller valves
  now), its Pump Power and Pond cards were dead, and Pump Monitor covers the
  rest (leg currents stay on the Pump Power device page). Full copy:
  `testing-files/irrigation-dashboard-2026-12-15.yaml`; its Field A card copy
  `ha/field-a-dashboard-card.yaml` and lawn cards `ha/pump-lawn-grid.yaml` /
  `home-lawn-grid.yaml` removed from the repo.
- `sensor.pump_temp`: on the status tile in winter and on the winter chart. No
  freeze alert: the drained pump house went to 26-28 °F on several nights in
  Nov-Dec 2026, so an alert at 32-35 °F would go off most nights.

**Step 1, done 12-08 (flashed with v3 on 12-14):** in `pump-monitor.yaml`
- REL1-4, the pulse buttons and ICE Bypass are now `config`.
- Pulse position, Control Wiring Relay, Guard Reflex and ICE Trip Failed
  are now `diagnostic`.
- HA's device page now leads with Valve 1/2, Guard, Pump Pressure,
  Recycle Flow, Pump Running, ICE Tripped/Status and ICE Reset.
- Entity ids are unchanged, so the cards and automations keep working.

## 9. Open values

| Value | Starting point | Status |
|---|---|---|
| CV "no flow" | < ~1 GPM for 30 s while commanded ≥ 25 % | proposed |
| Mode 2 trigger | estimate + 10 % | decided (Casey) |
| Mode 2.5 exit | below estimate + 10 %, steady 30 s | proposed |
| Alert / call bands | 10 % low / 20 % low | decided (Casey) |
| Act threshold | 10,000 gal until the next change | proposed |
| "Away, local" | radius or HA zone? | open |
| Hot window | 11:00-17:00 | proposed |
| Field B weekly hours | 8 h/line (2 passes) | decided via the list |
| A4 after dark (chickens) | full runs at night, seen in the walk-through | decided; built 12-17: start after sunset, end by sunrise |
| Walk-through length | ~25 min per line, set per line (Setup page) | built 12-16, default 25 |
| Hot window vs a running line | pause at 11, resume at 17 | decided |
| Field A nozzles | keep #12 at 3 h runs, or smaller | open |
| Owed time cap | one run (A 3 h, B 4 h); unfit by Mon 08:00 dropped | proposed |
| Missed C swap reminder | ntfy 08:30 | proposed |
| `Closed Heads` | drop | open |

## 10. Build order [proposed]

Done in v3 (bench-tested 12-09, on the real boards since 12-14; not yet run
with water): Auto Lines
(primary CV 50 % + secondary closed, since 12-12), reflex (≥ 57 psi or
dead transducer → primary 50 %), Pump Shutdown. Recycle proof (modes 1
and 3: primary dead → error, secondary opens and once proven becomes
primary, failed one closes until CVn Reset; both dead → run on, shutdown
only on a dead head)
built 12-11, fully live in firmware; the
physical stop stays off until Casey wires the relay into the pump loop.
Still pressure-only: "running" is fooled by ice in the
transducer line (Nov); add the Shelly kW cross-check (3.25 kW recycle,
4.45 kW on a line, ~0 off) with step 3.

1. ~~Bench one FL-408 on D1 from 10V OUT: does the opto DI count?~~ Yes,
   (12-11/12; interrupt counting with a normal pull-down, no boot code;
   meters on D1/D2, all four D inputs count). Second FL-408 on D2
   bench-tested by Casey 12-13: counts.
2. Mount both meters on the CV outlets, new CAT5, 1" tee box; firmware
   pulse counters; prove recycle at 25 % + 25 % and at 50 % on one
   (water test: after 2027-05-01).
3. ~~Modes 1 and 3 (CV fallback), alert-only.~~ Built 12-11, fully live
   (Casey: the relay is the gate - not wired until everything is proven).
4. ~~Wire the ICE relay; unload-then-stop sequence~~ done in v3 (REL5,
   Pump Shutdown); attended stop under pressure still to do.
5. Line table + expected pressure + residual (PLAN.md sections 6-8),
   alert-only.
6. Mode 2 / 2.5 for the manual lines.
7. Presence-based responses, alert ladder.
8. New weekly schedule in pump-controller and HA (replaces
   `input_text.irrigation_schedule`).
