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
