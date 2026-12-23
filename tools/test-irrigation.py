#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.11"
# dependencies = ["jinja2>=3.1", "pyyaml>=6"]
# ///
"""Offline replay of the Field A/B auto-line rotation (ISSUES.md 09).

    ./tools/test-irrigation.py            # every test; exit 1 on a failure
    ./tools/test-irrigation.py -k restart # tests whose name contains "restart"
    ./tools/test-irrigation.py -v         # also print each test's relay timeline
    ./tools/test-irrigation.py --ha DIR   # read the HA files from DIR, not ha/

Runs the REAL ha/irrigation.jinja macros, the Irrigation Next Auto Line script
and the Mode Hand-over / Schedule Change / Auto Line Timer / Auto Line No Flow
automations against a small model of Home Assistant: a state table, a clock,
the sun, and just the trigger, condition and action kinds those files use.
Anything else in them raises, so a new construct can't pass unnoticed.

It is a MODEL of HA, not HA: it proves the rotation logic, not HA's timing.
Nothing here talks to machone or to a board. First failure prints the
timeline, the relay states, the slot and its deadline, and the pointer.
"""
import ast, re, sys, argparse, itertools
from datetime import datetime, timedelta, time
from pathlib import Path
from zoneinfo import ZoneInfo

import jinja2, yaml

TZ = ZoneInfo('America/Los_Angeles')
UTC = ZoneInfo('UTC')
LINES = ['A1', 'A2', 'A3', 'A4', 'B1', 'B2', 'B3']
SW = {c: f'switch.pump_controller_field_{c[0].lower()}_line_{c[1]}' for c in LINES}
CODE = {v: k for k, v in SW.items()}
AUTOMATIONS = ['Irrigation Mode Hand-over', 'Irrigation Schedule Change',
               'Irrigation Auto Line Timer', 'Irrigation Auto Line No Flow']
SLOT, ENDS = 'input_text.irrigation_run_slot', 'input_datetime.irrigation_run_ends'
LOG = 'input_text.irrigation_run_log'
DOUBLE, BLOCK = 'input_boolean.irrigation_double_run', 'input_select.irrigation_double_run_block'


class Stop(Exception): pass            # `stop:` - ends the whole script / automation run
class ConditionFail(Exception): pass   # a false `condition:` step - ends its own sequence
class Interrupted(Exception): pass     # HA died inside a script `delay:`


def aslist(v): return v if isinstance(v, list) else [v]


def native(s):
    """HA turns a template result into a native type when it reads as one."""
    if not isinstance(s, str): return s
    s = s.strip()
    try: v = ast.literal_eval(s)
    except Exception: return s
    return v if isinstance(v, (bool, int, float, list, dict, tuple, type(None))) else s


def ha_float(v, default=0.0):
    try: return float(v)
    except (TypeError, ValueError): return default


def ha_int(v, default=0):
    try: return int(float(v))
    except (TypeError, ValueError): return default


class HA:
    def __init__(self, ha_dir, start, ready=LINES, sunrise=(5, 30), sunset=(21, 0),
                 a_hours=3.0, b_hours=4.0, walk_min=25, esphome_late=True):
        self.now = self.cursor = start
        self.sunrise, self.sunset = time(*sunrise), time(*sunset)
        self.esphome_late = esphome_late     # on an HA start the board's entities come back 10 s later
        self.up, self.online = True, True    # HA running; Pump Controller reachable
        self.st, self.changed = {}, {}       # entity -> [state, attrs]; entity -> change count
        self.relay = {c: False for c in LINES}   # the real relays on the board
        self.log, self.notes = [], []        # (time, code, on) relay changes; (time, title, message)
        self.pending, self.events, self.seq = [], [], itertools.count()
        self.script_running, self.kill_at_delay = False, False
        self.env = jinja2.Environment(loader=jinja2.FileSystemLoader(str(ha_dir)))
        self.env.globals.update(states=self.states, is_state=self.is_state, state_attr=self.state_attr,
                                now=lambda: self.now, timedelta=timedelta, as_datetime=self.as_datetime)
        self.env.filters.update(float=ha_float, int=ha_int,
                                regex_findall=lambda s, pat: re.findall(pat, s))
        self.env.tests['is_state'] = self.is_state
        self.cache = {}
        load = lambda f: yaml.safe_load((Path(ha_dir) / f).read_text())
        self.scripts = load('irrigation-scripts.yaml')
        self.autos = [a for a in load('irrigation-automations.yaml') if a['alias'] in AUTOMATIONS]
        self.status = next(s for b in load('irrigation-templates.yaml') if 'triggers' not in b
                           for s in b['sensor'] if s['name'] == 'Irrigation Status')
        s = self.st
        for c in LINES:
            k = f'field_{c[0].lower()}_line_{c[1]}'
            s[SW[c]] = ['off', {}]
            s[f'input_boolean.{k}'] = ['off', {}]
            s[f'input_select.{k}_status'] = ['Ready' if c in ready else 'Skip', {}]
            s[f'input_number.{k}_run_minutes'] = [str(round((a_hours if c[0] == 'A' else b_hours) * 60, 1)), {}]
            s[f'input_number.{k}_walk_minutes'] = [str(walk_min), {}]
        for n in '1234':
            s[f'input_boolean.field_c_line_{n}'] = ['off', {}]
            s[f'input_select.field_c_line_{n}_status'] = ['Ready', {}]
        ab, cl = {'options': LINES}, {'options': ['C1', 'C2', 'C3', 'C4']}
        s.update({
            'input_select.irrigation_next_auto_line': ['B2', ab],
            'input_select.irrigation_next_walk_line': ['A4', ab],
            'input_select.irrigation_next_c_line': ['C3', cl],
            'input_text.irrigation_run_order': ['B2,A3,B3,A4,A1,B1,A2', {}],
            'input_text.irrigation_walk_order': ['A4,A1,B1,A2,B2,A3,B3', {}],
            'input_text.irrigation_c_order': ['C3,C1,C4,C2', {}],
            'counter.irrigation_walk_through_lines_left': ['0', {}],
            'input_boolean.irrigation_walk_through_run': ['off', {}],
            'input_boolean.irrigation_a4_waiting': ['off', {}],
            'input_boolean.irrigation_winter_mode': ['off', {}],
            'input_datetime.irrigation_change_time': ['08:00:00', {'timestamp': 28800, 'has_date': False}],
            SLOT: ['', {}],
            LOG: ['', {}],
            DOUBLE: ['off', {}],
            BLOCK: ['Off', {}],
            ENDS: ['1970-01-01 00:00:00', {'timestamp': 0, 'has_date': True}],
            'switch.pump_monitor_auto_lines': ['off', {}],
            'binary_sensor.pump_monitor_pump_running': ['on', {}],
            'sensor.pump_monitor_pump_pressure': ['53.0', {}],
            'sensor.pump_controller_field_run_limit': ['none', {}],
        })

    # ---- state table ----------------------------------------------------
    def sun(self, event, after):
        """Next sunrise / sunset strictly after `after`."""
        t = datetime.combine(after.date(), self.sunrise if event == 'sunrise' else self.sunset, TZ)
        return t if t > after else t + timedelta(days=1)

    def states(self, eid, **_):
        if eid == 'sun.sun':
            return 'above_horizon' if self.sunrise <= self.now.timetz().replace(tzinfo=None) < self.sunset else 'below_horizon'
        if eid.startswith('script.'):
            return 'on' if self.script_running else 'off'
        if eid == 'sensor.irrigation_status':
            return str(self.render(self.status['state']))
        return self.st[eid][0] if eid in self.st else 'unknown'

    def is_state(self, eid, state): return self.states(eid) == state

    def state_attr(self, eid, name):
        if eid == 'sun.sun':
            ev = {'next_setting': 'sunset', 'next_rising': 'sunrise'}[name]
            return self.sun(ev, self.now).astimezone(UTC).isoformat()
        if eid == 'sensor.irrigation_status':
            return self.render(self.status['attributes'][name])
        return self.st[eid][1].get(name) if eid in self.st else None

    @staticmethod
    def as_datetime(v):
        if isinstance(v, datetime): return v
        d = datetime.fromisoformat(v)
        return d if d.tzinfo else d.replace(tzinfo=TZ)

    def set(self, eid, state, **attrs):
        old = self.st[eid][0]
        self.st[eid][1].update(attrs)
        if old == state: return
        self.st[eid][0] = state
        self.changed[eid] = self.changed.get(eid, 0) + 1
        if not self.up: return
        for auto in self.autos:
            for trig in auto['triggers']:
                if trig['trigger'] != 'state' or eid not in aslist(trig['entity_id']): continue
                if 'to' in trig and state not in aslist(trig['to']): continue
                if 'from' in trig and old not in aslist(trig['from']): continue
                if state in aslist(trig.get('not_to', [])) or old in aslist(trig.get('not_from', [])): continue
                tv = {'entity_id': eid, 'from_state': {'state': old}, 'to_state': {'state': state}}
                if 'for' in trig:      # armed by this change only; any later change of the entity cancels it
                    self.pending.append((self.now + self.duration(trig['for']), next(self.seq), auto, trig, tv, self.changed[eid]))
                else:
                    self.fire(auto, trig, tv)

    def relay_set(self, code, on):
        if self.relay[code] != on:
            self.relay[code] = on
            self.log.append((self.now, code, on))
        if self.online: self.set(SW[code], 'on' if on else 'off')

    # ---- templates ------------------------------------------------------
    def render(self, v, vars=None):
        if isinstance(v, dict): return {k: self.render(x, vars) for k, x in v.items()}
        if isinstance(v, list): return [self.render(x, vars) for x in v]
        if not isinstance(v, str) or ('{{' not in v and '{%' not in v): return v
        if v not in self.cache: self.cache[v] = self.env.from_string(v)
        return native(self.cache[v].render(**(vars or {})))

    def duration(self, d, vars=None):
        d = self.render(d, vars)
        return timedelta(**{k: float(x) for k, x in d.items()}) if isinstance(d, dict) else timedelta(seconds=float(d))

    # ---- conditions -----------------------------------------------------
    def check(self, c, vars):
        if isinstance(c, str): return bool(self.render(c, vars))
        for op in ('and', 'or', 'not'):
            if op in c: c = {'condition': op, 'conditions': c[op]}
        kind = c['condition']
        if kind == 'and': return all(self.check(x, vars) for x in c['conditions'])
        if kind == 'or': return any(self.check(x, vars) for x in c['conditions'])
        if kind == 'not': return not any(self.check(x, vars) for x in c['conditions'])
        if kind == 'template': return bool(self.render(c['value_template'], vars))
        if kind == 'trigger': return vars.get('trigger', {}).get('id') in aslist(c['id'])
        if kind == 'state':
            want = [str(x) for x in aslist(c['state'])]
            get = (lambda e: str(self.state_attr(e, c['attribute']))) if 'attribute' in c else self.states
            return all(get(e) in want for e in aslist(c['entity_id']))
        if kind == 'numeric_state':
            ok = True
            for e in aslist(c['entity_id']):
                x = ha_float(self.states(e), None)
                ok &= x is not None and ('above' not in c or x > c['above']) and ('below' not in c or x < c['below'])
            return ok
        if kind == 'time' and set(c) == {'condition', 'weekday'}:
            return self.now.strftime('%a').lower() in c['weekday']
        raise NotImplementedError(f'condition {c}')

    # ---- actions --------------------------------------------------------
    def run(self, seq, vars):
        for step in seq:
            step = {k: v for k, v in step.items() if k not in ('note', 'alias')}
            if 'condition' in step:
                if not self.check(step, vars): raise ConditionFail
            elif 'variables' in step:
                for k, v in step['variables'].items(): vars[k] = self.render(v, vars)
            elif 'if' in step:
                self.sub(step['then'] if all(self.check(c, vars) for c in step['if']) else step.get('else', []), vars)
            elif 'choose' in step:
                for opt in step['choose']:
                    if all(self.check(c, vars) for c in aslist(opt['conditions'])):
                        self.sub(opt['sequence'], vars); break
                else:
                    self.sub(step.get('default', []), vars)
            elif 'stop' in step:
                raise Stop(step['stop'])
            elif 'wait_template' in step:     # only waits that are over at once are modelled
                if not self.render(step['wait_template'], vars): raise NotImplementedError(f'wait {step}')
            elif 'delay' in step:
                if self.kill_at_delay: raise Interrupted
                self.now += self.duration(step['delay'], vars)
            elif 'action' in step:
                data = self.render(step.get('data', {}), vars)
                ents = aslist(self.render(step.get('target', {}).get('entity_id', []), vars))
                self.call(step['action'], ents, data, vars)
            else:
                raise NotImplementedError(f'action {step}')

    def sub(self, seq, vars):
        try: self.run(seq, vars)
        except ConditionFail: pass

    def call(self, action, ents, data, vars):
        dom, svc = action.split('.')
        if dom == 'script':
            return self.script(svc)
        if dom == 'ntfy':
            return self.notes.append((self.now, data['title'], data['message']))
        if action == 'input_datetime.set_datetime':
            t = datetime.fromtimestamp(float(data['timestamp']), TZ)
            return self.set(ents[0], t.strftime('%Y-%m-%d %H:%M:%S'), timestamp=t.timestamp())
        for e in ents:
            if dom == 'switch' and e in CODE:
                if self.online: self.relay_set(CODE[e], svc == 'turn_on')   # a call to an unreachable board is lost
            elif dom in ('switch', 'input_boolean') and svc in ('turn_on', 'turn_off'):
                self.set(e, svc[5:])
            elif action in ('input_select.select_option', 'input_text.set_value'):
                self.set(e, str(data['option'] if dom == 'input_select' else data['value']))
            elif dom == 'counter':
                n = {'decrement': lambda: max(0, int(self.states(e)) - 1), 'reset': lambda: 0,
                     'set_value': lambda: int(data['value'])}[svc]()
                self.set(e, str(n))
            else:
                raise NotImplementedError(f'service {action} on {e}')

    def script(self, name):
        s = self.scripts[name]
        if self.script_running:      # mode: single
            return
        self.script_running = True
        try: self.run(s['sequence'], {})
        except (Stop, ConditionFail): pass
        finally: self.script_running = False

    def fire(self, auto, trig, tv=None):
        if not self.up: return
        vars = {'trigger': {'id': trig.get('id'), 'platform': trig['trigger'], **(tv or {})}}
        if not all(self.check(c, vars) for c in auto.get('conditions', [])): return
        try: self.run(auto['actions'], vars)
        except (Stop, ConditionFail): pass

    # ---- the clock ------------------------------------------------------
    def at(self, t, fn): self.events.append((t, next(self.seq), fn))

    def event(self, t, **data):
        """An esphome.pump_monitor_lines event from Pump Monitor at t."""
        def go():
            for auto in self.autos:
                for trig in auto['triggers']:
                    if trig['trigger'] == 'event' and trig['event_data'] == data: self.fire(auto, trig)
        self.at(t, go)

    def triggers(self, kind):
        return [(a, t) for a in self.autos for t in a['triggers'] if t['trigger'] == kind]

    def time_at(self, trig):
        """When a time trigger next fires (strictly after the cursor), or None."""
        at = trig['at']
        if isinstance(at, str) and at in self.st:
            s, a = self.st[at]
            if a.get('has_date'):
                t = datetime.fromtimestamp(a['timestamp'], TZ)
                return t if t > self.cursor else None
            at = s
        t = datetime.combine(self.cursor.date(), time.fromisoformat(at), TZ)
        return t if t > self.cursor else t + timedelta(days=1)

    def run_until(self, end):
        while True:
            todo = [(t, n, fn) for t, n, fn in self.events]
            todo += [(p[0], p[1], p) for p in self.pending]
            if self.up:
                for a, t in self.triggers('sun'):
                    todo.append((self.sun(t['event'], self.cursor), -1, (a, t)))
                for a, t in self.triggers('time'):
                    if (w := self.time_at(t)): todo.append((w, 0, (a, t)))
            todo = [x for x in todo if x[0] <= end]
            if not todo: break
            t0 = min(x[0] for x in todo)
            self.cursor, self.now = max(self.cursor, t0), max(self.now, t0)
            for t, n, what in sorted((x for x in todo if x[0] == t0), key=lambda x: (x[0], x[1])):
                if callable(what):
                    self.events = [e for e in self.events if e[1] != n]
                    what()
                elif len(what) == 2:
                    self.fire(*what)
                elif what in self.pending:      # a `for:` wait that ran its full time
                    self.pending.remove(what)
                    if self.changed.get(what[4]['entity_id']) == what[5]: self.fire(what[2], what[3], what[4])
        self.cursor, self.now = max(self.cursor, end), max(self.now, end)

    # ---- faults ---------------------------------------------------------
    def reload(self):
        """Automation reload: every `for:` wait is forgotten."""
        self.pending = []

    def board(self, online):
        """Pump Controller drops off / comes back; its relays keep their state."""
        self.online = online
        for c in LINES: self.set(SW[c], ('on' if self.relay[c] else 'off') if online else 'unavailable')

    def restart(self, down=timedelta(minutes=2)):
        """HA restarts now: waits are lost, the board's entities come back around the start."""
        self.up, self.pending, self.script_running = False, [], False
        for c in LINES: self.st[SW[c]][0] = 'unavailable'

        def start():
            self.up = True
            if not self.esphome_late: self.board(self.online)
            for a, t in self.triggers('homeassistant'): self.fire(a, t)
            if self.esphome_late: self.at(self.now + timedelta(seconds=10), lambda: self.board(self.online))
        self.at(self.now + down, start)

    # ---- reading the result ---------------------------------------------
    def opens(self):
        return [(t.strftime('%a %H:%M'), c) for t, c, on in self.log if on]

    def runs(self, code=None):
        """(code, opened, closed-or-None) for every time a relay was on."""
        out, open_at = [], {}
        for t, c, on in self.log:
            if on: open_at[c] = t
            else: out.append((c, open_at.pop(c), t))
        out += [(c, t, None) for c, t in open_at.items()]
        return sorted((r for r in out if code in (None, r[0])), key=lambda r: r[1])

    def dump(self):
        lines = [f'  {t:%a %H:%M:%S}  {c} {"OPEN" if on else "close"}' for t, c, on in self.log[-40:]]
        lines += [f'  {t:%a %H:%M:%S}  ntfy: {title}' for t, title, _ in self.notes[-6:]]
        lines.append(f'  now {self.now:%a %H:%M:%S}; relays on: {[c for c in LINES if self.relay[c]] or "none"}; '
                     f'slot {self.states(SLOT)!r} ends {self.states(ENDS)}; '
                     f'next pointer {self.states("input_select.irrigation_next_auto_line")}, '
                     f'walk {self.states("input_select.irrigation_next_walk_line")} '
                     f'(lines left {self.states("counter.irrigation_walk_through_lines_left")}), '
                     f'A4 waiting {self.states("input_boolean.irrigation_a4_waiting")}')
        return '\n'.join(lines)


# ---- scenarios -------------------------------------------------------------
FRI = datetime(2027, 6, 4, 7, 55, tzinfo=TZ)     # a Friday, 5 minutes before the 8 AM change
HA_DIR = Path(__file__).resolve().parent.parent / 'ha'


def at(day, hhmm, sec=0):
    h, m = map(int, hhmm.split(':'))
    return (FRI + timedelta(days=day)).replace(hour=h, minute=m, second=sec)


def friday(handover='08:00', **kw):
    """Friday morning, pump running on a C line; Casey closes the C valve at `handover`."""
    ha = HA(HA_DIR, FRI, **kw)
    ha.event(at(0, handover, 5), request='next')
    return ha


def weekend(pointer, when, **kw):
    """Mid-weekend, Auto Lines on, walk-through over; the next slot starts at `when` (Saturday)."""
    ha = HA(HA_DIR, at(1, when) - timedelta(minutes=1), **kw)
    ha.st['switch.pump_monitor_auto_lines'][0] = 'on'
    ha.st['input_select.irrigation_next_auto_line'][0] = pointer
    ha.at(at(1, when), lambda: ha.script('irrigation_next_auto_line'))
    return ha


def check(ok, msg):
    if not ok: raise AssertionError(msg)


def invariants(ha, end, ready):
    """What must hold in every replay, whatever the settings."""
    hours = lambda c: float(ha.states(f'input_number.field_{c[0].lower()}_line_{c[1]}_run_minutes')) / 60
    walk = float(ha.states('input_number.field_a_line_1_walk_minutes'))
    for c, on, off in ha.runs():
        check(c in ready, f'{c} is not Ready but opened {on:%a %H:%M}')
        took = ((off or end) - on).total_seconds() / 60
        limit = hours(c) * 60 + walk + 1
        check(took <= limit, f'{c} open {took / 60:.1f} h from {on:%a %H:%M} (run {hours(c)} h + walk {walk:.0f} min allowed)'
              + ('' if off else ' and still open'))
        if c == 'A4' and took > walk + 1:      # a full run: only in the dark, done by sunrise
            daylight = ha.sunrise <= on.timetz().replace(tzinfo=None) < ha.sunset
            check(not daylight and (off or end) <= ha.sun('sunrise', on) + timedelta(seconds=30),
                  f'A4 full run {on:%a %H:%M} - {(off or end):%a %H:%M} is not inside the night ({ha.sunset:%H:%M} - {ha.sunrise:%H:%M})')
    runs = ha.runs()
    for (c1, on1, off1), (c2, on2, _) in zip(runs, runs[1:]):
        check(on2 >= (off1 or end) - timedelta(seconds=16), f'{c1} and {c2} open together for more than the 15 s swap at {on2:%a %H:%M}')
    done = all(ha.states(LOG).split(',').count(c) == 3 for c in LINES)      # three slots each: the rotation is over
    if done and ha.states(SLOT) == '':
        check(not any(ha.relay.values()), 'the rotation is over but a line is open')
    elif ha.is_state('switch.pump_monitor_auto_lines', 'on'):
        check(ha.states(SLOT) in LINES and ha.state_attr(ENDS, 'timestamp') > end.timestamp() - 1,
              'the rotation has stopped: no slot with a deadline ahead')


TESTS = []
def test(fn): TESTS.append(fn); return fn


@test
def issue_01_example_a_lines_ready_b_skipped():
    """ISSUES 01: A1-A4 Ready, B1-B3 Skip, 8 AM, 25 min walks, 3 h A runs, 9 PM sunset."""
    ready = ['A1', 'A2', 'A3', 'A4']
    ha = friday(ready=ready)
    ha.run_until(at(1, '10:00'))
    invariants(ha, ha.now, ready)
    want = [('Fri 08:00', 'A4'), ('Fri 08:25', 'A1'), ('Fri 08:50', 'A2'), ('Fri 09:15', 'A3'),   # the walk
            ('Fri 09:40', 'A2'), ('Fri 16:40', 'A3'), ('Fri 23:40', 'A4'), ('Sat 02:40', 'A1'), ('Sat 09:40', 'A2')]
    check(ha.opens() == want, f'opened {ha.opens()}\n  expected {want} (B2, B3, B1 slots idle for their 4 h)')
    return ha


@test
def issue_01_same_line_keeps_running_with_a_fresh_deadline():
    """The first full run is the line the walk ended on: it stays open, gets its own 3 h, and the pointer moves once."""
    ready = ['A1', 'A2', 'A3', 'A4']
    ha = friday(ready=ready, sunrise=(7, 30), sunset=(16, 30))
    ha.run_until(at(0, '09:41'))
    check(ha.relay['A3'] and ha.states(SLOT) == 'A3' and ha.states(ENDS) == '2027-06-04 12:40:05',
          'A3 should be running its full run until 12:40:05')
    check(ha.states('input_select.irrigation_next_auto_line') == 'B3', 'the pointer should have moved once, to B3')
    ha.run_until(at(0, '20:00'))
    a3 = ha.runs('A3')
    check(len(a3) == 1 and a3[0][2] == at(0, '12:40', 5), f'A3 should run once, 09:15 - 12:40, not {a3}')
    check(ha.opens()[4:] == [('Fri 16:40', 'A4'), ('Fri 19:40', 'A1')], f'after A3: B3 idle, then A4 at 16:40 and A1; got {ha.opens()[4:]}')
    invariants(ha, ha.now, ready)
    return ha


@test
def issue_02_only_a4_ready():
    """ISSUES 02: A4 alone. Its daylight walk ends; it runs once in the night, on time."""
    ha = friday(ready=['A4'])
    ha.run_until(at(0, '12:00'))
    check(not ha.relay['A4'], 'A4 is still open at noon after its 25 min walk')
    ha.run_until(at(1, '07:00'))
    check(ha.opens() == [('Fri 08:00', 'A4'), ('Fri 22:25', 'A4')], f'A4 should open for the walk and once at 22:25; got {ha.opens()}')
    invariants(ha, ha.now, ['A4'])
    return ha


@test
def issue_02_a4_passed_over_in_daylight_opens_at_sunset():
    """A4's slot comes up in daylight: passed over, opened at sunset while the rotation idles, once."""
    ha = weekend('A4', '14:30', ready=['A4'])
    ha.run_until(at(1, '14:31'))
    check(not any(ha.relay.values()) and ha.is_state('input_boolean.irrigation_a4_waiting', 'on'), 'A4 should wait for dark, nothing open')
    ha.run_until(at(2, '08:00'))
    check(ha.opens() == [('Sat 21:00', 'A4')], f'A4 should open once, at sunset; got {ha.opens()}')
    invariants(ha, ha.now, ['A4'])
    return ha


@test
def issue_02_every_line_skipped():
    """Nothing Ready: nothing opens, Casey is told, the rotation keeps its clock."""
    ha = friday(ready=[])
    ha.run_until(at(1, '08:00'))
    check(ha.log == [], f'nothing should open; got {ha.opens()}')
    check(any('No auto line Ready' in title for _, title, _ in ha.notes), 'no "No auto line Ready" notification')
    invariants(ha, ha.now, [])
    return ha


@test
def issue_02_last_ready_line_goes_to_error():
    """The only Ready line takes no water: marked Error, closed, the slot idles."""
    ha = weekend('A1', '10:00', ready=['A1'])
    ha.set('sensor.pump_monitor_pump_pressure', '58.6')
    ha.run_until(at(1, '10:05'))
    check(ha.is_state('input_select.field_a_line_1_status', 'Error'), 'A1 should be marked Error after 3 min at 58.6 psi')
    check(not ha.relay['A1'], 'A1 is still open after it was marked Error')
    ha.run_until(at(2, '10:00'))
    check(ha.opens() == [('Sat 10:00', 'A1')], f'nothing should open after the Error; got {ha.opens()}')
    invariants(ha, ha.now, ['A1'])
    return ha


@test
def issue_03_restart_halfway_through_a_run():
    """HA restarts mid-run: the line still ends at its original deadline, the pointer moves once."""
    for late in (True, False):
        ha = weekend('B2', '10:00', esphome_late=late)
        ha.at(at(1, '12:00'), ha.restart)
        ha.run_until(at(1, '14:01'))
        check(ha.runs('B2') == [('B2', at(1, '10:00'), at(1, '14:00', 15))], f'B2 should run 10:00 - 14:00; got {ha.runs("B2")}')
        check(ha.relay['A3'] and ha.states('input_select.irrigation_next_auto_line') == 'B3', 'A3 should be open, pointer at B3')
        invariants(ha, ha.now, LINES)
    return ha


@test
def issue_03_restart_across_the_deadline():
    """HA is down when the run ends: the change happens once HA and the board are back, once."""
    for late in (True, False):
        ha = weekend('B2', '10:00', esphome_late=late)
        ha.at(at(1, '13:55'), lambda: ha.restart(timedelta(minutes=15)))
        ha.run_until(at(1, '14:12'))
        check(ha.relay == {**{c: False for c in LINES}, 'A3': True}, 'only A3 should be open two minutes after HA came back at 14:10')
        check(ha.states('input_select.irrigation_next_auto_line') == 'B3', 'the pointer should have moved once, to B3')
        ha.run_until(at(2, '10:00'))
        invariants(ha, ha.now, LINES)
    return ha


@test
def issue_03_restart_during_the_swap():
    """HA dies in the 15 s overlap: both lines are open; after the start only the new one is, with no extra run."""
    ha = weekend('B2', '10:00')
    ha.run_until(at(1, '13:59'))
    ha.kill_at_delay = True
    try: ha.run_until(at(1, '14:00'))
    except Interrupted: pass
    ha.kill_at_delay = False
    check(ha.relay['B2'] and ha.relay['A3'], 'B2 and A3 should both be open when HA dies')
    ha.restart()
    ha.run_until(at(1, '14:05'))
    check(ha.relay == {**{c: False for c in LINES}, 'A3': True}, 'only A3 should be open after the restart')
    ha.run_until(at(1, '17:01'))
    check(ha.runs('A3') == [('A3', at(1, '14:00'), at(1, '17:00', 15))], f'A3 should run 14:00 - 17:00, once; got {ha.runs("A3")}')
    check(ha.relay['B3'] and ha.states('input_select.irrigation_next_auto_line') == 'A4', 'B3 should be open, pointer at A4')
    return ha


@test
def issue_03_automation_reload_during_a_walk():
    ha = friday()
    ha.at(at(0, '08:10'), ha.reload)
    ha.run_until(at(0, '08:26'))
    check(not ha.relay['A4'] and ha.relay['A1'], 'the walk should move from A4 to A1 at 08:25 after a reload at 08:10')
    return ha


@test
def board_offline_at_the_deadline():
    """Pump Controller unreachable when the run ends: HA waits, then changes lines once it is back."""
    ha = weekend('B2', '10:00')
    ha.at(at(1, '13:50'), lambda: ha.board(False))
    ha.at(at(1, '14:20'), lambda: ha.board(True))
    ha.run_until(at(1, '14:19'))
    check(ha.states('input_select.irrigation_next_auto_line') == 'A3', 'nothing should move while the board is away')
    ha.run_until(at(1, '14:21'))
    check(ha.relay == {**{c: False for c in LINES}, 'A3': True}, 'only A3 should be open once the board is back')
    check(ha.states('input_select.irrigation_next_auto_line') == 'B3', 'the pointer should have moved once, to B3')
    return ha


@test
def monday_handover_ends_the_rotation():
    ha = weekend('B2', '10:00')
    ha.run_until(at(3, '08:01'))        # Monday 08:00: Auto Lines off, waiting for the C valve
    check(ha.is_state('switch.pump_monitor_auto_lines', 'off'), 'Auto Lines should be off after Monday 08:00')
    ha.event(at(3, '08:20'), request='off')
    ha.run_until(at(4, '08:00'))
    check(not any(ha.relay.values()) and ha.states(SLOT) == '', 'every auto line closed and the slot cleared at the hand-over')
    check(all(t < at(3, '08:00') for t, _, on in ha.log if on), 'no auto line should open after Monday 08:00')
    return ha


@test
def all_ready_weekend_a4_in_the_dark():
    """All seven Ready, Friday 8 AM to Monday: one line at a time, A4 only at night."""
    ha = friday()
    ha.run_until(at(3, '07:59'))
    invariants(ha, ha.now, LINES)
    n = {c: len(ha.runs(c)) for c in LINES}
    check(all(v >= 3 for v in n.values()), f'every line should run at least 3 times by Monday; got {n}')
    return ha


@test
def three_equal_runs_then_stop():
    """Casey 12-23: 20 min walk, one run length for all: three full runs each, then nothing until Monday."""
    for h, starts in ((170 / 60, ('08:00', '09:20', '14:00')), (185 / 60, ('08:00', '09:20', '12:00')), (3.25, ('08:00', '09:20'))):
        for rise, sset in (((5, 50), (20, 10)), ((5, 20), (20, 50)), ((6, 55), (18, 55))):
            for start in starts:
                ha = friday(start, sunrise=rise, sunset=sset, a_hours=h, b_hours=h, walk_min=20)
                ha.run_until(at(3, '07:59'))
                what = f'{h * 60:.0f} min, start {start}, sunset {sset}'
                try:
                    invariants(ha, ha.now, LINES)
                    for c in LINES:
                        took = [round(((off or ha.now) - on).total_seconds() / 3600, 1) for _, on, off in ha.runs(c)]
                        check(abs(sum(took) - 3 * h - 1 / 3) < .15 and len(took) in (3, 4), f'{c} ran {took}')   # 3: the walk ran on into the first run
                    check(ha.states(SLOT) == '' and not any(ha.relay.values()), 'the rotation should be over')
                    check(sum('runs done' in t for _, t, _ in ha.notes) == 1, 'one "Weekend runs done" message')
                except AssertionError as e:
                    e.args = (f'{what}: {e}',); e.ha = ha
                    raise
    return ha


def double_run(arm, blocks, days, off=None, start=-4):
    """Replay from Monday (day -4) with Double Run switched on at `arm` (and off at `off`); Casey opens or closes
    the C valve or swaps C lines each morning to suit `blocks`, one letter (A or C) per day from day `start`."""
    ha = HA(HA_DIR, at(start, '07:55'), a_hours=185 / 60, b_hours=185 / 60, walk_min=20)
    ha.st['switch.pump_monitor_auto_lines'][0] = 'on'         # as on a Sunday
    ha.at(arm, lambda: ha.set(DOUBLE, 'on'))
    if off: ha.at(off, lambda: ha.set(DOUBLE, 'off'))
    before = 'A'
    for d, b in enumerate(blocks, start):
        if b == 'C' and before == 'A': ha.event(at(d, '08:10'), request='off')
        if b == 'C' and before == 'C': ha.at(at(d, '08:20'), lambda: ha.script('irrigation_start_c_line'))
        if b == 'A' and before == 'C': ha.event(at(d, '08:10'), request='next')
        before = b
    c_seen, state = '', []
    for d in range(start, start + len(blocks)):
        ha.run_until(at(d, '10:30'))
        auto = 'on' if blocks[d - start] == 'A' else 'off'
        check(ha.is_state('switch.pump_monitor_auto_lines', auto), f'day {d} ({ha.now:%a}): Auto Lines should be {auto}')
        want = 'Auto (Fields A, B)' if auto == 'on' else 'Manual (Field C)'
        got = str(ha.render(ha.status['attributes']['schedule']))
        check(got.strip() == want, f'day {d} ({ha.now:%a}): schedule says {got}')
        c_seen += next((n for n in '1234' if ha.is_state(f'input_boolean.field_c_line_{n}', 'on')), '-')
        state.append((ha.states(DOUBLE), ha.states(BLOCK)))
    for a, b in days:                                         # every A&B block: equal, complete hours
        for c in LINES:
            h = sum(((off or ha.now) - on).total_seconds() for _, on, off in ha.runs(c) if at(a, '08:00') <= on < at(b, '08:00')) / 3600
            check(abs(h - 3 * 185 / 60 - 1 / 3) < .1, f'A&B block from day {a}: {c} got {h:.1f} h')
    return ha, c_seen, state


@test
def double_run_switched_on_during_ab():
    """A&B, A&B, C, C, then normal A&B; switched on any time in the first A&B block."""
    for arm in (at(0, '08:30'), at(1, '12:00'), at(3, '07:00')):
        ha, c, st = double_run(arm, 'CCCC' + 'AAA' + 'AAA' + 'CCCC' + 'CCCC' + 'AAA' + 'C', [(0, 3), (3, 6), (14, 17)])
        check(c == '3142' + '------' + '3142' + '3142' + '---' + '3', f'C lines by day: {c}')
        check([b for _, b in st] == ['Off'] * 7 + ['A&B Mon-Wed'] * 3 + ['C Thu-Sun'] * 4 + ['Off'] * 8, f'block by day: {st}')
        check(st[13][0] == 'on' and st[14][0] == 'off', 'Double Run should turn itself off on the Monday after C Thu-Sun')
    return ha


@test
def double_run_switched_on_during_c():
    """C, C, A&B, A&B, then normal C; switched on any time in the first C block."""
    for arm in (at(-4, '08:30'), at(-2, '12:00'), at(0, '07:00')):
        ha, c, st = double_run(arm, 'CCCC' + 'CCCC' + 'AAA' + 'AAA' + 'CCCC' + 'AAA' + 'C', [(4, 7), (7, 10), (14, 17)])
        check(c == '3142' + '3142' + '------' + '3142' + '---' + '3', f'C lines by day: {c}')
        check([b for _, b in st] == ['Off'] * 4 + ['C Fri-Mon'] * 4 + ['A&B Tue-Thu'] * 3 + ['Off'] * 11, f'block by day: {st}')
        check(st[10][0] == 'on' and st[11][0] == 'off', 'Double Run should turn itself off on the Friday')
    return ha


@test
def double_run_switched_off_early():
    """Off before the change = a normal week; off half way = back to the normal week at the next change."""
    normal = 'CCCC' + 'AAA' + 'CCCC' + 'AAA' + 'C'
    ha, c, st = double_run(at(1, '12:00'), normal, [(0, 3), (7, 10)], off=at(2, '12:00'))
    check(all(b == 'Off' for _, b in st), f'cancelled before Monday: {st}')
    ha, c, st = double_run(at(1, '12:00'), 'CCCC' + 'AAA' + 'A' + 'CCC' + 'AAA' + 'C', [(0, 3), (7, 10)], off=at(3, '12:00'))
    check(st[8] == ('off', 'Off'), f'off on Monday of the second A&B block: C from Tuesday; {st}')
    ha, c, st = double_run(at(-2, '12:00'), 'CCCC' + 'CCCC' + 'CCC' + 'AAA' + 'C', [(7, 10)], off=at(1, '12:00'))
    check(st[7] == ('off', 'Off'), f'off on Saturday of the second C block: normal from Monday; {st}')
    return ha


@test
def last_a4_run_waits_for_sunset():
    """Only A4 is left and it is daylight: nothing opens until sunset, then A4 runs once and the weekend is done."""
    ha = weekend('B2', '14:30')
    ha.st[LOG][0] = ','.join(c for c in LINES for _ in range(2 if c == 'A4' else 3))
    ha.run_until(at(1, '14:31'))
    check(not any(ha.relay.values()) and ha.is_state('input_boolean.irrigation_a4_waiting', 'on'), 'A4 should wait, nothing open')
    ha.run_until(at(2, '12:00'))
    check(ha.opens() == [('Sat 21:00', 'A4')] and not any(ha.relay.values()), f'A4 once at sunset; got {ha.opens()}')
    return ha


@test
def all_128_ready_skip_combinations():
    """Every Ready/Skip set, a prompt and a late Friday hand-over, 48 h each."""
    bad, first = 0, None
    for mask in range(128):
        ready = [c for i, c in enumerate(LINES) if mask >> i & 1]
        for handover in ('08:00', '18:10'):
            ha = friday(handover, ready=ready)
            try:
                ha.run_until(at(2, '08:00'))
                invariants(ha, ha.now, ready)
                for c in ready:
                    check(ha.runs(c), f'{c} is Ready but never opened in 48 h')
            except AssertionError as e:
                bad += 1
                first = first or (f'{ready or "none"} Ready, hand-over {handover}: {e}', ha)
    if first:
        e = AssertionError(f'{bad} of 256 replays failed; first: {first[0]}')
        e.ha = first[1]
        raise e


def main():
    global HA_DIR
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('-k', default='', help='only tests whose name contains this')
    ap.add_argument('-v', action='store_true', help='print each timeline')
    ap.add_argument('--ha', type=Path, default=HA_DIR, help='directory with the HA files')
    args = ap.parse_args()
    HA_DIR = args.ha
    failed = 0
    for fn in TESTS:
        if args.k not in fn.__name__: continue
        ha = None
        try:
            ha = fn()
            print(f'ok    {fn.__name__}')
            if args.v and ha: print(ha.dump())
        except AssertionError as e:
            failed += 1
            ha = getattr(e, 'ha', None) or next((v for v in reversed(list(sys.exc_info()[2].tb_next.tb_frame.f_locals.values())) if isinstance(v, HA)), None)
            print(f'FAIL  {fn.__name__}: {e}')
            if ha: print(ha.dump())
    print(f'{failed} failed' if failed else 'all passed')
    sys.exit(1 if failed else 0)


if __name__ == '__main__':
    main()
