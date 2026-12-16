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
