# pump-controller and home-controller in Home Assistant

How the two lawn/field nodes appear in HA and how to use them. The names
are set in the firmware (2026-12-06; they were HA display-name overrides
on the bench device before), so HA needs no renaming.

## Entities

pump-controller (`pump_controller`). The bench copy uses the same entities
under `bench_pump_controller`.

| Entity id (`<domain>.pump_controller_…`) | Name | What it is |
|---|---|---|
| `switch.…_pump_lawn_all_zones` | Pump Lawn All Zones | Auto, all zones: on = start the timed cycle, off = stop. Shows on while Auto runs. The HA schedule turns this on |
| `button.…_pump_lawn_zone_N_auto` | Pump Lawn Zone N Auto | Auto, one zone, on its timer |
| `switch.…_pump_lawn_zone_N_manual` | Pump Lawn Zone N Manual | the zone's valve: flip to open/close by hand; shows on whenever the valve is open (Auto or Manual) |
| `button.…_pump_lawn_next_zone` | Pump Lawn Next Zone | Auto: skip to the next zone |
| `sensor.…_zone_elapsed` / `_zone_remaining` | Zone Elapsed / Zone Remaining | current Auto zone |
| `sensor.…_zones_elapsed` / `_zones_remaining` | Zones Elapsed / Zones Remaining | current Auto cycle |
| `sensor.…_<line/zone>_total` | Field A Line N Total, Field B Line N Total, Pump Lawn Zone N Total | open time ever, kept on the board |
| `switch.…_field_a_line_N`, `switch.…_field_b_line_N` | Field A Line N, Field B Line N | plain on/off field lines |
| `sensor.…_field_run_limit` | Field Run Limit | the last line the board closed at its run limit (open longer than its Run Duration from HA + 1 h), e.g. `A3 closed after 4.0 h, 06-05 13:00`; `none` since boot. HA sends an ntfy when it changes |
| `sensor.…_rtc_zone_N` | RTC Zone N | last Auto start of zone N |
| `switch.…_winter_lockout` | Winter Lockout | on = nothing on this board can open (lines, zones; Auto, Manual, schedule), kept in flash. HA's Winter mode switch drives it; see "Winter" below |
| `number.…_pump_lawn_zone_N_duration`, `switch.…_pump_lawn_zone_N_enabled` | (config) | Auto run length and in/out of the cycle |

home-controller (`home_controller`): the same with `Home Lawn` for zones
1–4 (`switch.home_controller_home_lawn_all_zones`,
`button.home_controller_home_lawn_zone_N_auto`,
`switch.home_controller_home_lawn_zone_N_manual`, …). It has no field lines.

### When a real board is first flashed with these names

ESPHome derives the entity id from the name, so the renamed entities come
up with new ids; HA's ESPHome integration removes the old ones by itself:

| Old id | New id |
|---|---|
| `switch.…_pump_lawn` | `switch.…_pump_lawn_all_zones` |
| `switch.…_pump_lawn_zone_N` | `switch.…_pump_lawn_zone_N_manual` |
| `button.…_pump_lawn_run_zone_N` | `button.…_pump_lawn_zone_N_auto` |
| `sensor.…_pump_lawn_zone_elapsed` / `_remaining` | `sensor.…_zone_elapsed` / `_remaining` |
| `sensor.…_pump_lawn_total_elapsed` / `_remaining` | `sensor.…_zones_elapsed` / `_remaining` |

Then in HA:
1. Point the schedule automations at the new main switch: "Pump Lawn Zones"
   uses `switch.pump_controller_pump_lawn` (condition and action), and the
   Home Lawn one uses `switch.home_controller_home_lawn`.
2. Irrigation dashboard: swap the zone switches
   (`…_pump_lawn_zone_1/2`, `…_home_lawn_zone_1..4`) for the `_manual` ones.
   (That dashboard was dropped 2026-12-15; the Pump Monitor dashboard uses
   the `_manual` switches.)

## Two modes

**Auto** is the timed controller: **All Zones**, a **Zone N Auto** button, or
the schedule.
- Turn **All Zones** off, or turn off the running **Zone N Manual**, to stop.
- An off sent to a zone that is not open does nothing.
- After a stop, the controller needs about 5 s (`lawn_open_delay`) before it
  takes a new start: **All Zones** turned on in that window flips back off;
  a **Zone N Auto** press in that window starts once the stop finishes. The
  relay itself drops at once (bench 2026-12-06).

**Manual** is the **Zone N Manual** switches. They open the valve directly,
with no timer. Any number can be open at once.
- You can't open one while Auto is running. Stop Auto first.
- While any zone is open by hand, Auto is locked out: All Zones, the Zone N
  Auto buttons, Next and the schedule do nothing.
- Closing the last zone that was opened by hand hands control back to Auto.
- A zone opened by hand stays open through a reboot or OTA flash. The relay
  is held and its state is restored. A power cut drops it for about a
  second.

### Winter

Both boards have a **Winter Lockout** switch (`switch.pump_controller_winter_lockout`,
`switch.home_controller_winter_lockout`; Home Controller's since 2026-12-17).
While it is on, every relay on that board is closed and stays closed: a
**Zone N Manual** flipped on goes straight back off, and **All Zones** or the
schedule counts down with no valve open. It survives reboots and flashes.
HA's **Winter mode** switch turns both on and off together. If a board was
offline at that moment, the Pump Monitor dashboard's winter banner turns
red and names it; flip that board's Winter Lockout by hand.

### Blowout with the compressor

0. Winter mode off (both lockouts go off; the lawn schedules come back on
   too, so turn Winter mode on again when you're done).
1. Turn off the HA schedule.
2. Open **Zone 1 Manual** and blow it out until it runs dry.
3. Open **Zone 2 Manual**, then close **Zone 1 Manual**. Never close the
   last open zone while the compressor is still feeding the line.
4. When you're done, stop the compressor, then close the last zone.

### Fix a sprinkler

Press **Zone N Auto**. When you're done, turn **All Zones** off (or turn off
**Zone N Manual**).

## Totals

`… Total` counts the relay being on, whatever opened it. It is stored in the
board's flash, survives reboots and flashes, and never resets. A power cut
loses at most the last minute. HA's statistics give it per day, week or
season. Volume = line GPM × Total.

## Field B wiring

AO1–AO3 drive High/Low-trigger 5 V relay modules with the jumpers on
**High**. See the `pump-controller.yaml` header and
`testing-files/test-ao-relay.yaml` for why low-trigger modules are not
allowed.

As built 2026-12-07 (Casey):
- Two 5 V modules in the PLC box, jumpers on **High**. VCC/GND come from
  the PLC 5V/GND; nothing else uses that 5V. It is rated 100 mA and each
  relay draws ~47 mA: one line normally, two only for the ~15 s handover.
- Module A IN1/IN2 <- AO1/AO2 (Lines 1/2), module B IN1 <- AO3 (Line 3).
- Relay COM <- 24 VAC hot, NO -> the line's wire. Field splice: white =
  common; red -> orange = Line 1, blue -> brown = Line 2, green -> black =
  Line 3.
- Checked line by line with the white common not connected: each **Field B
  Line N** switch clicks its own relay, as wired. Not yet run on real
  solenoids.
- Later: 12 V modules off the PLC's 12 V (one supply per box), after a
  bench test on AO4 at 100 % and a change to `max_power: 1.0`.
