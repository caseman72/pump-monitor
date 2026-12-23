# HA helpers deleted 2026-12-15 (Pump Monitor device page clean-up)

Recovery: recreate as a Template sensor helper (Settings > Helpers > Create helper >
Template > sensor) with the state template below, device = Pump Monitor.

## Valve 1 Percent Open / Valve 2 Percent Open (sensor, %)
Duplicates of the firmware's CV1 Position / CV2 Position. Nothing used them.

    {{ state_attr('valve.pump_monitor_valve_1', 'current_position') }}
    {{ state_attr('valve.pump_monitor_valve_2', 'current_position') }}

## Irrigation Lines / Irrigation Lines Next (sensor)
Built on the old input_text.irrigation_schedule (pre 12-14). Replaced by
sensor.irrigation_status (attributes running / next / next_auto / next_c).
Last users: the disabled automation "Irrigation rotation - line swap detected"
(superseded by "Irrigation C Line Swap") and border highlights on the old
Irrigation dashboard (they fall back to no highlight).

Irrigation Lines:

    {% set t = now() - timedelta(hours=6) %}
    {% set jan4 = as_datetime(t.year ~ '-01-04').date() %}
    {% set week1_monday = jan4 - timedelta(days=jan4.weekday()) %}
    {% set days = states('input_text.irrigation_schedule').split(',') %}
    {% set n = (t.date() - week1_monday).days % (days | length) %}
    {% set halves = days[n].split('|') %}
    {% set pm = 1 if (halves | length > 1 and t.hour >= 12) else 0 %}
    {% set ns = namespace(e=[]) %}
    {% for code in (halves[pm] | trim).split('+') %}
      {% set c = code | trim %}
      {% set ns.e = ns.e + ['input_boolean.field_' ~ (c[0] | lower) ~ '_line_' ~ c[1]] %}
    {% endfor %}
    {{ ns.e | join(',') }}

Irrigation Lines Next: the same first seven lines, then

    {% if halves | length > 1 and pm == 0 %}
      {% set nxt = halves[1] %}
    {% else %}
      {% set nxt = days[(n + 1) % (days | length)].split('|')[0] %}
    {% endif %}
    {% set ns = namespace(e=[]) %}
    {% for code in (nxt | trim).split('+') %}
      {% set c = code | trim %}
      {% set ns.e = ns.e + ['input_boolean.field_' ~ (c[0] | lower) ~ '_line_' ~ c[1]] %}
    {% endfor %}
    {{ ns.e | join(',') }}

## Also deleted 2026-12-15 (Casey)

### automation.irrigation_rotation_line_swap_detected (was disabled)

Built on the deleted sensor.pump_monitor_irrigation_lines; replaced by Irrigation C Line Swap.

```yaml
- id: '1787938685912'
  alias: Irrigation rotation - line swap detected
  description: Pressure < 40 while the pump is running = a line swap in progress.
    Add today's scheduled lines immediately (union with the old line, so Est Pressure
    sees both open pipes during the fill), then once pressure recovers > 48, turn
    off everything running except today's lines.
  triggers:
  - trigger: numeric_state
    entity_id: sensor.pump_monitor_pump_pressure
    below: 40
  conditions:
  - condition: state
    entity_id: binary_sensor.pump_monitor_pump_running
    state: 'on'
  actions:
  - action: input_boolean.turn_on
    target:
      entity_id: '{{ states(''sensor.pump_monitor_irrigation_lines'').split('','')
        }}'
  - wait_template: '{{ states(''sensor.pump_monitor_pump_pressure'') | float(0) >
      48 }}'
    timeout:
      hours: 0
      minutes: 10
      seconds: 0
      milliseconds: 0
    continue_on_timeout: false
  - action: input_boolean.turn_off
    target:
      entity_id: "{{ states.input_boolean\n   | selectattr('entity_id', 'search',
        '^input_boolean\\.field_[abc]_line_\\d+$')\n   | selectattr('state', 'eq',
        'on')\n   | map(attribute='entity_id')\n   | reject('in', states('sensor.pump_monitor_irrigation_lines').split(','))\n
        \  | list }}"
  - delay: 00:05:00
  mode: single
```

### input_text.irrigation_schedule (UI helper)

Name "Irrigation Schedule", icon mdi:calendar-expand-horizontal, text, max 255.
Last value: `C2,B2+B3|B1,C3,C1,B2+B3|B1,C3,C1,C4,C2,C3,C1,C4`

## Also deleted 2026-12-15 (Casey): Auto Open CV1 / Auto Close CV1

Both off, nothing referenced them, Winter mode never turned them on. On, they
would close CV1 whenever no Field A line is marked, breaking the primary-CV-at-50 %
recycle rule (Pump Monitor's Auto Lines owns the CVs now). Live YAML as deleted:

```yaml
- id: '1791053805827'
  alias: Auto Open CV1
  description: ''
  triggers:
  - trigger: switch.turned_on
    target:
      entity_id:
      - input_boolean.field_a_line_1
      - input_boolean.field_a_line_2
      - input_boolean.field_a_line_3
      - input_boolean.field_a_line_4
    options:
      behavior: each
      for: 00:00:00
  conditions:
  - condition: valve.is_closed
    target:
      entity_id: valve.pump_monitor_valve_1
    options:
      behavior: any
      for: 00:00:00
  actions:
  - action: valve.set_valve_position
    metadata: {}
    target:
      entity_id: valve.pump_monitor_valve_1
    data:
      position: 25
  mode: single
- id: '1791054269122'
  alias: Auto Close CV1
  description: ''
  triggers:
  - trigger: switch.turned_off
    target:
      entity_id:
      - input_boolean.field_a_line_1
      - input_boolean.field_a_line_2
      - input_boolean.field_a_line_3
      - input_boolean.field_a_line_4
    options:
      behavior: each
      for: 00:00:00
  conditions:
  - condition: state
    entity_id:
    - input_boolean.field_a_line_1
    - input_boolean.field_a_line_2
    - input_boolean.field_a_line_3
    - input_boolean.field_a_line_4
    state: 'off'
  - condition: not
    conditions:
    - condition: state
      entity_id: valve.pump_monitor_valve_1
      state: closed
  actions:
  - action: valve.close_valve
    metadata: {}
    target:
      entity_id: valve.pump_monitor_valve_1
  mode: single
```

## script.field_a_test (deleted 2026-12-16, Casey)

The 10-09 one-off Field A test (3-1-3-2-4-1-4-2, CVs held at 25 %). It drove
the Field A valves from HA outside the v3 firmware (whose recycle rule is
primary at 50 %), and its notes named two automations that are gone. This is
the repo copy `ha/field-a-test.yaml`, which matched the live script (ha-drift).

```yaml
# Field A Test Cycle - drafted 2026-10-08, run 2026-10-09. See
# PLAN.md sections 14 and 16.
#
# Attended test only. Runs the decided Field A order 3-1-3-2-4-1-4-2 once,
# block_min minutes per line (default 45 = 6 h total; 2 = a 16 min check), next line opened
# and previous closed back to back (no wait: the valves close slowly), with
# CV1 and CV2 held at 25 % as the guard. Ends with
# every Field A line closed and the pump idling on the two CVs.
#
# Stand-in for the pump-controller firmware schedule, which does not exist
# yet. It runs in HA, so it is NOT the unattended design: if HA stops, the
# line that is open simply stays open (relays hold) with the CVs at 25 %.
#
# To stop early: turn the script off. The open line stays open.
#
# Before running: turn OFF the automations "Auto Close CV1" and "Irrigation
# rotation - line swap detected". Either can close CV1 during the test.
#
# To deploy: paste the block below into /config/scripts.yaml on machone and
# reload scripts.

field_a_test:
  alias: Field A Test Cycle
  icon: mdi:sprinkler-variant
  mode: single
  fields:
    block_min:
      name: Minutes per line
      default: 45
      selector:
        number:
          min: 2
          max: 180
  variables:
    block: "{{ block_min | default(45) | int }}"
    order: [3, 1, 3, 2, 4, 1, 4, 2]
    lines:
      - switch.pump_controller_field_a_line_1
      - switch.pump_controller_field_a_line_2
      - switch.pump_controller_field_a_line_3
      - switch.pump_controller_field_a_line_4
  sequence:
    - condition: state
      entity_id: binary_sensor.pump_monitor_pump_running
      state: 'on'
    # The guard, by hand: both recycle valves to 25 % before any solenoid
    # is trusted with the pump.
    - action: valve.set_valve_position
      target:
        entity_id:
          - valve.pump_monitor_valve_1
          - valve.pump_monitor_valve_2
      data:
        position: 25
    - delay: 10
    - repeat:
        for_each: "{{ order }}"
        sequence:
          - variables:
              line: "switch.pump_controller_field_a_line_{{ repeat.item }}"
          # Open the next line, then close the others straight away: the
          # solenoid valves close slowly, which is the overlap.
          - action: switch.turn_on
            target:
              entity_id: "{{ line }}"
            data: {}
          - action: switch.turn_off
            target:
              entity_id: "{{ lines | reject('eq', line) | list }}"
            data: {}
          - delay:
              minutes: "{{ block }}"
    # End of the list: close everything, pump idles on the CVs.
    - action: switch.turn_off
      target:
        entity_id: "{{ lines }}"
```

## input_number.field_a_run_hours / field_b_run_hours (deleted 2026-12-16, Casey)

Replaced by one run-hours helper per line (`input_number.field_a_line_1_run_hours`
... `field_b_line_3_run_hours`, all set to their value, 4 h), which the Auto Line
Timer now reads per line and Pump Monitor's Setup page shows under each line.
Both were 4.0 h when deleted.

```yaml
- id: field_a_run_hours
  name: Field A Run Hours
  icon: mdi:timer-sand
  min: 0.5
  max: 24.0
  step: 0.5
  mode: box
  unit_of_measurement: h
- id: field_b_run_hours
  name: Field B Run Hours
  icon: mdi:timer-sand
  min: 0.5
  max: 24.0
  step: 0.5
  mode: box
  unit_of_measurement: h
```

`field_b_run_hours` was still in HA on 2026-12-23 (4.0 h, used by nothing);
deleted then.

## input_number.field_a_line_1_run_hours ... field_b_line_3_run_hours (deleted 2026-12-23, Casey)

Seven helpers, replaced by `..._run_minutes` (A 30-240, B 30-480, step 5, set to
185), which the rotation, the Setup page and Pump Controller's run limit read.
All were 3.08 h when deleted.

```yaml
- id: field_a_line_1_run_hours   # same for A2-A4; B1-B3 with max: 8
  name: Field A Line 1 Run Hours
  icon: mdi:timer-sand
  min: 0.5
  max: 4
  step: 0.01   # 0.5 until 2026-12-23
  mode: box
  unit_of_measurement: h
```
