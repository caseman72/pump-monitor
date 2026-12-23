# Generates the pump-monitor dashboard config (JSON) for HA storage mode.
# ruby gen-dashboard.rb > pump-monitor-dashboard.json
require 'json'

TILE_STYLE = [
  { 'background' => 'linear-gradient(145deg, #2a2a2a, #1a1a1a)' },
  { 'border-radius' => '12px' },
  { 'box-shadow' => '0 2px 8px rgba(0,0,0,0.3)' },
  { 'color' => '#ddd' }
]

# --- line tile -------------------------------------------------------------
LINE_JS_HEAD = <<~JS
  const c = variables.code;
  const st = states['sensor.irrigation_status'];
  const a = (st && st.attributes) || {};
  const run = (a.running || []).includes(c);
  const winter = (states['input_boolean.irrigation_winter_mode'] || {}).state === 'on';   // no rotation in winter
  const nxt = !winter && !run && a.next === c;
  const pc = states['input_select.irrigation_next_c_line'];
  const po = (a.order || {}).c || [];   // the Field C order in use (12-17)
  const cur = !winter && c[0] === 'C' && !run && !nxt && po.length > 0 && po[(po.indexOf(pc.state) + po.length - 1) % po.length] === c;
JS

LINE_NAME = <<~JS
  [[[
    const c = variables.code, k = variables.key;
    const g = n => states[n] ? states[n].state : '';
    let sub;
    if (c[0] === 'H' || c[0] === 'P') {
      sub = parseFloat(g('input_number.' + k + '_gpm')).toFixed(1) + ' GPM';
    } else {
      const noz = g('input_select.' + k + '_nozzle');
      const heads = parseFloat(g('input_number.' + k + '_heads'));
      const short = {'5/32 Rainbird': '5/32', 'Falcon #10': '#10', 'Falcon #12': '#12'}[noz];
      sub = short ? `${heads} × ${short}` : parseFloat(g('input_number.' + k + '_gpm')).toFixed(1) + ' GPM total';
    }
    return `<span style="font-size:17px;font-weight:bold;color:#eee;">${variables.label}</span>
            <span style="color:#888;font-size:12px;margin-left:6px;">${sub}</span>`;
  ]]]
JS

LINE_CHIP = <<~JS
  [[[
    #{LINE_JS_HEAD}
    const k = variables.key;
    let s;
    if (c[0] === 'H' || c[0] === 'P') {
      const en = states[variables.status];
      // No stored status for lawn zones: Enabled off (hard) wins, then the lawn's
      // skip count (watering days; Reset Skip counts it down), else Ready.
      const sk = parseInt((states[variables.skip] || {}).state) || 0;
      s = en && en.state === 'off' ? 'Off' : sk > 0 ? 'Skip' : 'Ready';
    } else {
      s = states[variables.status] ? states[variables.status].state : 'Ready';
    }
    const col = {Ready: '#4CAF50', Skip: '#9E9E9E', Off: '#9E9E9E', Error: '#F44336'}[s] || '#999';
    const tag = run ? `<span style="background:#2196F3;color:#fff;display:inline-block;line-height:14px;border-radius:8px;padding:2px 8px;font-size:11px;font-weight:bold;margin-right:4px;">RUNNING</span>`
              : nxt ? `<span style="background:#FF9800;color:#000;display:inline-block;line-height:14px;border-radius:8px;padding:2px 8px;font-size:11px;font-weight:bold;margin-right:4px;">NEXT</span>`
              : cur ? `<span style="border:1px solid #2196F3;color:#2196F3;display:inline-block;line-height:14px;border-radius:8px;padding:1px 8px;font-size:11px;font-weight:bold;margin-right:4px;">CURRENT</span>` : '';
    return `${tag}<span style="border:1px solid ${col};color:${col};display:inline-block;line-height:14px;border-radius:8px;padding:1px 8px;font-size:11px;">${s === 'Error' ? 'ERROR' : s}</span>`;
  ]]]
JS

LINE_INFO = <<~JS
  [[[
    #{LINE_JS_HEAD}
    const log = states['sensor.irrigation_line_log'];
    const L = ((log && log.attributes.lines) || {})[c] || {};
    const cfg = (a.gpm || {})[c];
    const fmtH = h => h >= 1 ? `${Math.floor(h)}h ${String(Math.round((h % 1) * 60)).padStart(2, '0')}m` : `${Math.round(h * 60)}m`;
    const fmtG = g => g >= 100000 ? (g / 1000).toFixed(0) + 'k' : g >= 1000 ? (g / 1000).toFixed(1) + 'k' : Math.round(g).toString();
    const lab = t => `<div style="color:#888;font-size:10px;">${t}</div>`;
    const val = (v, col) => `<div style="color:${col || '#ddd'};font-size:14px;font-weight:bold;">${v}</div>`;
    let c1, c2, c3;
    if (run) {
      const since = L.on ? new Date(L.on) : new Date(states[variables.line].last_changed);
      const h = (Date.now() - since) / 3600000;
      c1 = lab('Running') + val(fmtH(h), '#2196F3');
      c2 = lab('Started') + val(since.toLocaleTimeString('en-US', {hour: 'numeric', minute: '2-digit'}));
      c3 = lab('Est GPM') + val(cfg !== undefined ? cfg.toFixed(1) : '--', '#2196F3');
    } else if (L.last) {
      const d = new Date(L.last);
      c1 = lab('Last run') + val(d.toLocaleDateString('en-US', {month: 'short', day: 'numeric'}));
      c2 = lab('Time') + val(fmtH(L.h || 0));
      // Measured run > 10 % off the table GPM: amber, with the table number
      // (Field B's real rate, a worn nozzle, a closed head).
      const off = L.gpm && !L.est && cfg && Math.abs(L.gpm - cfg) / cfg > 0.1;
      c3 = lab(L.est ? 'GPM (est)' : off ? `GPM (table ${cfg.toFixed(0)})` : 'GPM') + val(L.gpm ? L.gpm.toFixed(1) : (cfg !== undefined ? cfg.toFixed(1) : '--'), off ? '#FF9800' : undefined);
    } else {
      c1 = lab('Last run') + val('—', '#666');
      c2 = lab('Time') + val('—', '#666');
      c3 = lab('Est GPM') + val(cfg !== undefined ? cfg.toFixed(1) : '--');
    }
    const yr = new Date().getFullYear();
    const yh = L.yr === yr ? L.yh || 0 : 0, yg = L.yr === yr ? L.yg || 0 : 0;
    const c4 = lab(yr + '') + val(yh ? `${fmtH(yh)}${yg ? ' · ' + fmtG(yg) + ' gal' : ''}` : '—', yh ? '#ddd' : '#666');
    return `<div style="display:grid;grid-template-columns:1fr 1fr 1fr 1.4fr;text-align:center;padding-top:6px;margin-top:6px;border-top:1px solid #333;">
      <div>${c1}</div><div>${c2}</div><div>${c3}</div><div>${c4}</div></div>`;
  ]]]
JS

LINE_TEMPLATE = {
  'show_name' => false, 'show_state' => false, 'show_icon' => true,
  'icon' => 'mdi:sprinkler-variant',
  'triggers_update' => ['sensor.irrigation_status', 'sensor.irrigation_line_log', 'sensor.pump_monitor_pump_pressure', 'input_select.irrigation_next_c_line', 'input_boolean.irrigation_winter_mode', 'input_number.home_lawn_skip_days', 'input_number.pump_lawn_skip_days'],
  'styles' => {
    'card' => TILE_STYLE + [
      { 'padding' => '10px 12px' },
      { 'border' => "[[[\n#{LINE_JS_HEAD}\nreturn run || cur ? '2px solid #2196F3' : nxt ? '2px dashed #FF9800' : '2px solid transparent';\n]]]" }
    ],
    'grid' => [
      { 'grid-template-areas' => '"i n chip" "info info info"' },
      { 'grid-template-columns' => '40px 1fr auto' },
      { 'align-items' => 'center' }
    ],
    'img_cell' => [{ 'justify-content' => 'flex-start' }, { 'width' => '40px' }],
    'icon' => [
      { 'width' => '30px' },
      { 'color' => "[[[\n#{LINE_JS_HEAD}\nreturn run || cur ? '#2196F3' : nxt ? '#FF9800' : '#777';\n]]]" },
      { 'animation' => "[[[\n#{LINE_JS_HEAD}\nreturn run ? 'rotating 2s linear infinite' : 'none';\n]]]" }
    ],
    'custom_fields' => {
      'n' => [{ 'justify-self' => 'start' }, { 'text-align' => 'left' }],
      'chip' => [{ 'justify-self' => 'end' }, { 'overflow' => 'visible' }, { 'padding' => '2px 0' }, { 'line-height' => '18px' }],
      'info' => [{ 'width' => '100%' }]
    }
  },
  'extra_styles' => "@keyframes rotating { from { transform: rotate(0deg); } to { transform: rotate(360deg); } }",
  'custom_fields' => { 'n' => LINE_NAME, 'chip' => LINE_CHIP, 'info' => LINE_INFO }
}

def key_for(code)
  f, n = code[0], code[1]
  case f
  when 'H' then "home_lawn_zone_#{n}"
  when 'P' then "pump_lawn_zone_#{n}"
  else "field_#{f.downcase}_line_#{n}"
  end
end

def line_entity(code)
  f, n = code[0], code[1]
  case f
  when 'A', 'B' then "switch.pump_controller_field_#{f.downcase}_line_#{n}"
  when 'C' then "input_boolean.field_c_line_#{n}"
  when 'H' then "switch.home_controller_home_lawn_zone_#{n}_manual"
  when 'P' then "switch.pump_controller_pump_lawn_zone_#{n}_manual"
  end
end

def line_card(code)
  f, n = code[0], code[1]
  lawn = %w[H P].include?(f)
  status = lawn ? "switch.#{f == 'H' ? 'home' : 'pump'}_controller_#{key_for(code)}_enabled" : "input_select.#{key_for(code)}_status"
  ent = line_entity(code)
  verb = f == 'C' ? 'Mark' : 'Open / close'
  {
    'type' => 'custom:button-card', 'template' => 'pm_line', 'entity' => ent,
    'variables' => {
      'code' => code, 'key' => key_for(code), 'line' => ent, 'status' => status,
      'label' => lawn ? "Zone #{n}" : "Line #{n}",
      'skip' => lawn ? "input_number.#{f == 'H' ? 'home' : 'pump'}_lawn_skip_days" : nil
    }.compact,
    # tap: Ready / Skip / Error (lawn: zone Enabled). hold: open/close the line itself.
    'tap_action' => { 'action' => 'more-info', 'entity' => status },
    'hold_action' => {
      'action' => 'toggle', 'entity' => ent,
      'confirmation' => { 'text' => "#{verb} #{code} by hand?" + (f == 'H' ? ' (Home Controller solenoids are live.)' : '') }
    },
    'grid_options' => { 'columns' => 12, 'rows' => 'auto' }
  }
end

def heading(text, icon, badges = nil)
  h = { 'type' => 'heading', 'heading' => text, 'heading_style' => 'title', 'icon' => icon }
  h['badges'] = badges if badges
  h
end

def skip_badges(e)
  [
    { 'type' => 'entity', 'entity' => e, 'show_state' => false, 'show_icon' => true, 'icon' => 'mdi:minus',
      'tap_action' => { 'action' => 'perform-action', 'perform_action' => 'input_number.decrement', 'target' => { 'entity_id' => e }, 'data' => {} } },
    { 'type' => 'entity', 'entity' => e, 'show_state' => true, 'show_icon' => false },
    { 'type' => 'entity', 'entity' => e, 'show_state' => false, 'show_icon' => true, 'icon' => 'mdi:plus',
      'tap_action' => { 'action' => 'perform-action', 'perform_action' => 'input_number.increment', 'target' => { 'entity_id' => e }, 'data' => {} } }
  ]
end

# --- status tile -----------------------------------------------------------
STATUS_JS = <<~JS
  [[[
    const s = id => states[id] ? states[id].state : 'unavailable';
    const at = (id, k) => states[id] && states[id].attributes[k];
    // A board that says nothing is Offline / Unknown, never "Stopped" or
    // "Manual" (12-17, ISSUES.md 10): gone() = no word from the entity.
    const gone = v => v === 'unavailable' || v === 'unknown';
    const ps0 = s('sensor.pump_monitor_pump_status');
    const ps = ps0 === 'unavailable' ? 'Pump Monitor offline' : ps0 === 'unknown' ? 'Pump Monitor: no status yet' : ps0;
    const pr = s('binary_sensor.pump_monitor_pump_running');
    const run = pr === 'on';
    const psi = parseFloat(s('sensor.pump_monitor_pump_pressure'));
    const winter = s('input_boolean.irrigation_winter_mode') === 'on';
    const al = s('switch.pump_monitor_auto_lines');
    const auto = al === 'on';
    const psCol = /FAULT|SHUTDOWN|DEAD|ERROR|FAILED|offline/i.test(ps) ? '#F44336' : /PENDING|no status/i.test(ps) ? '#FF9800' : run ? '#4CAF50' : '#999';
    // Pump Running is pressure > 10 psi on the board: with no pressure
    // reading its "off" proves nothing, so that is a Sensor fault.
    const [pumpT, pumpC] = pr === 'unavailable' ? ['Offline', '#F44336'] : pr === 'unknown' ? ['Unknown', '#FF9800']
                         : isNaN(psi) ? ['Sensor fault', '#F44336'] : run ? ['Running', '#4CAF50'] : ['Stopped', '#999'];
    const running = (at('sensor.irrigation_status', 'running') || []);
    const pc = states['input_select.irrigation_next_c_line'];
    const po = (at('sensor.irrigation_status', 'order') || {}).c || [];
    const curC = winter ? '' : po.length ? po[(po.indexOf(pc.state) + po.length - 1) % po.length] : '';
    const next = winter ? 'none' : at('sensor.irrigation_status', 'next') || 'none';
    const sched = at('sensor.irrigation_status', 'schedule') || '';
    const est = at('sensor.irrigation_status', 'est_flow') || 0;
    const kw = parseFloat(s('sensor.pump_power_2')) / 1000;
    const temp = s('sensor.pump_temp');
    const ff = parseFloat(s('sensor.pump_monitor_field_flow'));
    const pond = s('binary_sensor.level_sensor_water_level_ok');
    const lab = t => `<div style="color:#888;font-size:11px;margin-bottom:2px;">${t}</div>`;
    const val = (v, col) => `<div style="color:${col};font-size:18px;font-weight:bold;">${v}</div>`;
    const row = cells => `<div style="display:grid;grid-template-columns:repeat(${cells.length},1fr);text-align:center;padding:8px 0;border-top:1px solid #333;">${cells.map(x => `<div>${x}</div>`).join('')}</div>`;
    // Winter Lockout on both controllers (Home Controller's since 12-17):
    // blue only when both say on; a board that is off or silent is named.
    const lkBad = [['Pump Controller', s('switch.pump_controller_winter_lockout')], ['Home Controller', s('switch.home_controller_winter_lockout')]]
      .filter(([, v]) => v !== 'on').map(([n, v]) => v === 'off' ? `${n} lockout is OFF` : `${n} offline: lockout not confirmed`);
    const banner = winter ? `<div style="background:${lkBad.length ? '#b71c1c' : '#0d47a1'};color:#fff;border-radius:8px;padding:6px 10px;white-space:normal;margin-bottom:8px;text-align:center;font-weight:bold;">❄️ Winter mode — ${lkBad.length ? lkBad.join(', ') : 'lines and lawn zones locked out at both controllers'}</div>` : '';
    // Pump Controller closed a line at its run limit (Run Duration + 1 h) in
    // the last 24 h. The text stays until the board reboots, hence the age.
    const rl = states['sensor.pump_controller_field_run_limit'];
    const limit = rl && !gone(rl.state) && rl.state !== 'none' && Date.now() - new Date(rl.last_changed) < 86400000
      ? `<div style="background:#b71c1c;color:#fff;border-radius:8px;padding:6px 10px;white-space:normal;margin-bottom:8px;text-align:center;font-weight:bold;">⏱️ Run limit: ${rl.state}</div>` : '';
    // The rotation's slot (12-17, ISSUES.md 11): whose it is, when it ends,
    // time left. Written by Irrigation Next Auto Line; '' on Manual days.
    const slot = s('input_text.irrigation_run_slot');
    let rot = '';
    if (!winter && auto && /^[AB]\\d$/.test(slot)) {
      const key = `field_${slot[0].toLowerCase()}_line_${slot[1]}`;
      const stat = s(`input_select.${key}_status`), sw = s(`switch.pump_controller_${key}`);
      const walk = s('input_boolean.irrigation_walk_through_run') === 'on';
      const ends = at('input_datetime.irrigation_run_ends', 'timestamp') * 1000;
      const left = ends - Date.now();
      const hm = ms => { const m = Math.round(Math.abs(ms) / 60000); return m >= 60 ? `${Math.floor(m / 60)}h ${String(m % 60).padStart(2, '0')}m` : `${m}m`; };
      // Open = watering. Not open: a Skip / Error slot idles; a Ready line
      // that is closed (run limit, closed by hand, never opened) is red.
      const [kind, kcol] = sw === 'on' ? [walk ? 'walk' : 'full run', '#2196F3'] : gone(sw) ? ['board offline', '#F44336']
                         : stat === 'Ready' ? ['closed', '#F44336'] : [`idle (${stat})`, '#999'];
      rot = row([lab('Slot') + val(`${slot} <span style="font-size:13px;">${kind}</span>`, kcol),
                 lab('Ends') + val(new Date(ends).toLocaleTimeString('en-US', {hour: 'numeric', minute: '2-digit'}), '#ddd'),
                 left < -60000 ? lab('Overdue') + val(hm(left), '#F44336') : lab('Time left') + val(hm(Math.max(0, left)), '#ddd')]);
    }
    return `${banner}${limit}
      <div style="display:flex;justify-content:space-between;align-items:baseline;padding-bottom:8px;">
        <div style="color:${psCol};font-size:20px;font-weight:bold;text-align:left;">${ps}</div>
        <div style="color:#eee;font-size:30px;font-weight:bold;">${isNaN(psi) ? '--' : psi.toFixed(1)}<span style="font-size:14px;color:#888;"> psi</span></div>
      </div>
      ${rot}
      ${row([lab('Mode') + val(winter ? 'Winter' : gone(al) ? 'Offline' : auto ? 'Auto' : 'Manual', winter ? '#64B5F6' : gone(al) ? '#F44336' : auto ? '#4CAF50' : '#FF9800'),
             lab('Today') + val(winter ? 'none' : sched.replace(/.*\\((.*)\\)/, '$1'), winter ? '#666' : '#ddd'),
             lab('Est flow') + val(est ? est.toFixed(0) + ' GPM' : '—', '#ddd')])}
      ${row([(running.length ? lab('Running') + val(running.join(', '), '#2196F3') : lab('Current (not running)') + val(curC || 'none', curC ? '#64B5F6' : '#666')),
             lab('Next') + val(next, next === 'none' ? '#666' : '#FF9800'),
             lab('Pond') + val(pond === 'on' ? 'OK' : pond === 'off' ? 'LOW' : 'offline', pond === 'on' ? '#4CAF50' : pond === 'off' ? '#F44336' : '#666')])}
      ${row([lab('Pump power') + val(isNaN(kw) ? '--' : kw.toFixed(2) + ' kW', kw > 1 ? '#4CAF50' : '#999'),
             (winter ? lab('Pump house') + val(temp + '°F', parseFloat(temp) <= 40 ? '#2196F3' : '#4CAF50')
                    : lab('Field flow') + val(isNaN(ff) ? '--' : ff.toFixed(0) + ' GPM', ff > 0 ? '#2196F3' : '#999')),
             lab('Pump') + val(pumpT, pumpC)])}`;
  ]]]
JS

status_card = {
  'type' => 'custom:button-card', 'template' => 'pm_tile', 'entity' => 'sensor.pump_monitor_pump_status',
  'triggers_update' => %w[sensor.pump_monitor_pump_status sensor.pump_monitor_pump_pressure binary_sensor.pump_monitor_pump_running
                          input_boolean.irrigation_winter_mode switch.pump_controller_winter_lockout switch.home_controller_winter_lockout switch.pump_monitor_auto_lines sensor.irrigation_status input_select.irrigation_next_c_line sensor.pump_power_2
                          sensor.pump_temp sensor.pump_monitor_field_flow binary_sensor.level_sensor_water_level_ok
                          input_text.irrigation_run_slot input_datetime.irrigation_run_ends input_boolean.irrigation_walk_through_run sensor.pump_controller_field_run_limit],
  'styles' => { 'grid' => [{ 'grid-template-areas' => '"s"' }], 'custom_fields' => { 's' => [{ 'width' => '100%' }] } },
  'custom_fields' => { 's' => STATUS_JS },
  'tap_action' => { 'action' => 'none' },
  'grid_options' => { 'columns' => 'full', 'rows' => 'auto' }
}

def mode_button(name, icon, active_js, action, confirm, cols = 6)
  {
    'type' => 'custom:button-card', 'template' => 'pm_button', 'name' => name, 'icon' => icon,
    # Winter: none lit, and taps do nothing (the CV preset buttons stay usable).
    'variables' => { 'active' => active_js.sub('[[[', "[[[ if (states['input_boolean.irrigation_winter_mode'].state === 'on') return false;"), 'winter_lock' => true, 'center' => true },
    'tap_action' => action.merge('confirmation' => { 'text' => confirm }),
    'grid_options' => { 'columns' => cols, 'rows' => 2 }
  }
end

BUTTON_TEMPLATE = {
  'show_state' => false, 'show_icon' => true, 'section_mode' => true,
  'triggers_update' => %w[switch.pump_monitor_auto_lines input_boolean.irrigation_winter_mode
                          binary_sensor.pump_monitor_cv1_error binary_sensor.pump_monitor_cv2_error binary_sensor.pump_monitor_recycle_status],
  'styles' => {
    'card' => TILE_STYLE + [
      { 'padding' => '8px' }, { 'height' => '100%' },
      { 'border' => "[[[ return variables.active ? '2px solid ' + variables.color : '2px solid transparent'; ]]]" },
      # Greyed and untappable in winter (winter_lock), or while the block_on
      # entity is not 'off' (Swap CV: recycle not proven - the board refuses).
      { 'pointer-events' => "[[[ const b = variables.block_on && (states[variables.block_on] || {}).state !== 'off'; return b || variables.winter_lock && states['input_boolean.irrigation_winter_mode'].state === 'on' ? 'none' : 'auto'; ]]]" },
      { 'opacity' => "[[[ const b = variables.block_on && (states[variables.block_on] || {}).state !== 'off'; return b || variables.winter_lock && states['input_boolean.irrigation_winter_mode'].state === 'on' ? '0.45' : '1'; ]]]" },
      # Centre the mode-button row (12-16). Always five buttons (the Swap CV slot
      # turns into a red Reset on a CV error), each 4 of 24 columns, so the row
      # leaves 4 empty: shift every button by half a button + 4 px. HA's
      # --column-span is 2 only when the section really has 24 columns; on a
      # phone (or a narrow window with the sidebar) it is 1, the buttons sit 3 to
      # a row, and only the second row (Manual, C swapped) shifts, to centre it.
      { 'transform' => "[[[ if (!variables.center) return 'none'; " \
                       "return variables.center === 'row2' ? 'translateX(calc(50% + 4px))' : 'translateX(calc((var(--column-span, 1) - 1) * (50% + 4px)))'; ]]]" }
    ],
    'img_cell' => [{ 'height' => '30px' }], 'icon' => [{ 'width' => '26px' }, { 'height' => '26px' }, { 'color' => "[[[ return variables.active ? variables.color : '#777'; ]]]" }],
    # Long names wrap to a second line on a phone instead of "Swap primar…".
    'name' => [{ 'font-size' => '13px' }, { 'font-weight' => 'bold' }, { 'white-space' => 'normal' }, { 'line-height' => '1.2' },
               { 'color' => "[[[ return variables.active ? variables.color : '#bbb'; ]]]" }]
  }
}

manual_btn = mode_button('Manual · C', 'mdi:hand-back-right',
  "[[[ return states['switch.pump_monitor_auto_lines'].state === 'off'; ]]]",
  { 'action' => 'perform-action', 'perform_action' => 'switch.turn_off', 'target' => { 'entity_id' => 'switch.pump_monitor_auto_lines' } },
  'Switch to Manual? Pump running: open the next Field C valve; once the pressure drops, the auto line closes and the CVs close. Pump stopped: the auto line closes now and the next C line is marked.')
manual_btn['variables'].merge!('color' => '#FF9800', 'center' => 'row2')
auto_btn = mode_button('Auto · A, B', 'mdi:robot',
  "[[[ return states['switch.pump_monitor_auto_lines'].state === 'on'; ]]]",
  { 'action' => 'perform-action', 'perform_action' => 'switch.turn_on', 'target' => { 'entity_id' => 'switch.pump_monitor_auto_lines' } },
  'Switch to Auto? Pump running: close the Field C valve; once the pressure rises, the next A/B line opens and the primary CV goes to 50 %. Pump stopped: the next A/B line opens now.')
auto_btn['variables']['color'] = '#4CAF50'
c_btn = mode_button('C line swapped', 'mdi:swap-horizontal', '[[[ return false; ]]]',
  { 'action' => 'perform-action', 'perform_action' => 'script.irrigation_start_c_line' },
  'Mark the next Field C line as running (for when the swap was not seen)?', 6)
c_btn['variables'].merge!('color' => '#FF9800', 'center' => 'row2')
a_btn = mode_button('Next A/B line', 'mdi:skip-next-circle', '[[[ return false; ]]]',
  { 'action' => 'perform-action', 'perform_action' => 'script.irrigation_next_auto_line' },
  "Start the next A/B slot now and end the current one? (A Skip or Error line's slot idles: nothing opens.)", 6)
a_btn['variables']['color'] = '#4CAF50'
# Swap Primary CV (Casey 12-15): to clean the primary's strainer without
# waiting for it to fail. In the button row after Next A/B line (12-15).
# Hidden while a CV is in error (its Reset shows instead) or recycle is not
# proven - the board refuses then anyway. Not winter-locked: with Auto Lines
# OFF it only changes which CV is primary, nothing moves.
swap_btn = mode_button('Swap primary CV', 'mdi:swap-horizontal-circle', '[[[ return false; ]]]',
  { 'action' => 'perform-action', 'perform_action' => 'button.press', 'target' => { 'entity_id' => 'button.pump_monitor_swap_primary_cv' } },
  'Make the secondary CV the primary? Pump running: it opens and must show 30 s of flow before the old primary closes.', 4)
swap_btn['variables'].merge!('color' => '#03A9F4', 'winter_lock' => false, 'block_on' => 'binary_sensor.pump_monitor_recycle_status')
swap_btn['visibility'] = %w[binary_sensor.pump_monitor_cv1_error binary_sensor.pump_monitor_cv2_error]
                         .map { |e| { 'condition' => 'state', 'entity' => e, 'state' => 'off' } }
# On a CV error the Swap slot is a red Reset for it (Casey 12-16): CV1 first
# if both, then CV2 once CV1 is reset. Exactly one card shows in the slot.
cv_reset_btns = [1, 2].map do |i|
  b = mode_button("Reset CV#{i} error", 'mdi:filter-check', '[[[ return true; ]]]',
    { 'action' => 'perform-action', 'perform_action' => 'button.press', 'target' => { 'entity_id' => "button.pump_monitor_cv#{i}_reset" } },
    "Strainer cleaned? Reset the CV#{i} error.", 4)
  b['variables'] = { 'active' => '[[[ return true; ]]]', 'winter_lock' => false, 'center' => true, 'color' => '#F44336' }
  b['visibility'] = (i == 2 ? [{ 'condition' => 'state', 'entity' => 'binary_sensor.pump_monitor_cv1_error', 'state' => 'off' }] : []) +
                    [{ 'condition' => 'state', 'entity' => "binary_sensor.pump_monitor_cv#{i}_error", 'state' => 'on' }]
  b
end
# Five buttons under the status display, all 4 columns wide (12-16): one row
# of 5 on a wide screen (20 of the section's 24 columns); on a phone the
# section has 12 columns, so 3 + 2 equal buttons (Auto, Next A/B, Swap CV /
# Manual, C swapped) instead of the old 5 + 5 / 4 + 5 / 5 jumble.
[auto_btn, a_btn, swap_btn, manual_btn, c_btn].each { |b| b['grid_options']['columns'] = 4 }

# --- totals + pump tile ------------------------------------------------------
TOTALS_JS = <<~JS
  [[[
    const n = id => parseFloat(states[id] ? states[id].state : NaN);
    const gal = n('sensor.pump_monitor_field_water_this_year');
    const kwh = n('sensor.pump_power_pump_energy_this_year');
    const usd = n('sensor.pump_cost_this_year');
    const rate = n('input_number.electricity_rate');
    const lab = t => `<div style="color:#888;font-size:11px;margin-bottom:2px;">${t}</div>`;
    const val = (v, col) => `<div style="color:${col};font-size:18px;font-weight:bold;">${v}</div>`;
    const sub = t => `<div style="color:#666;font-size:11px;">${t}</div>`;
    return `<div style="color:#ccc;font-size:14px;text-align:center;margin-bottom:6px;">${new Date().getFullYear()} totals</div>
      <div style="display:grid;grid-template-columns:1fr 1fr 1fr;text-align:center;padding:8px 0;border-top:1px solid #333;">
        <div>${lab('Water to the dirt')}${val(isNaN(gal) ? '--' : (gal / 1e6).toFixed(2) + 'M gal', '#2196F3')}${sub('pump curve')}</div>
        <div>${lab('Pump energy')}${val(isNaN(kwh) ? '--' : Math.round(kwh).toLocaleString() + ' kWh', '#FFC107')}${sub('Shelly')}</div>
        <div>${lab('Electricity')}${val(isNaN(usd) ? '--' : '$' + usd.toLocaleString('en-US', {minimumFractionDigits: 2, maximumFractionDigits: 2}), '#4CAF50')}${sub('@ $' + rate.toFixed(3) + '/kWh')}</div>
      </div>`;
  ]]]
JS

CV_JS = <<~JS
  [[[
    const s = id => states[id] ? states[id].state : 'unavailable';
    const lab = t => `<div style="color:#888;font-size:11px;margin-bottom:2px;">${t}</div>`;
    const val = (v, col) => `<div style="color:${col};font-size:18px;font-weight:bold;">${v}</div>`;
    // white-space:normal: with both CVs in error the two "clean strainer"
    // hints ran into each other on one line (12-16); now each wraps in its column.
    const sub = (t, col) => `<div style="color:${col || '#666'};font-size:11px;white-space:normal;">${t}</div>`;
    const gone = v => v === 'unavailable' || v === 'unknown';   // no word from the board (ISSUES.md 10)
    const pr = s('binary_sensor.pump_monitor_pump_running');
    const run = pr === 'on';
    const prim = parseInt(s('sensor.pump_monitor_primary_cv'));
    const flowing = [];
    // Per CV: role (primary / secondary / ERROR), position, and what its meter
    // says. A meter can only be judged with the pump running and the CV open
    // >= 25 % (the board's recycle-proof rule: < 1 GPM for 30 s = error).
    // Expected = 0.0923 GPM per % (bucket 10-01); a strainer filling up shows
    // as the meter falling below it (meter K not calibrated until first water).
    const cv = i => {
      const pos = parseFloat(s(`sensor.pump_monitor_cv${i}_position`));
      const flow = parseFloat(s(`sensor.pump_monitor_cv${i}_recycle_flow`));
      const err = s(`binary_sensor.pump_monitor_cv${i}_error`) === 'on';
      const role = err ? 'ERROR' : isNaN(prim) ? '' : prim === i ? 'primary' : 'secondary';
      const open = pos >= 25;
      let m;
      if (err) m = sub(`clean strainer ${i}, then Reset`, '#F44336');
      else if (gone(pr)) m = sub('no word from the board', '#F44336');
      else if (!run) m = sub('meter idle (pump off)');
      else if (!open) m = sub(isNaN(flow) ? 'closed' : `closed, ${flow.toFixed(1)} GPM`);
      else if (isNaN(flow)) m = sub('no meter reading', '#FF9800');   // missing data is not a measured zero
      else if (flow >= 1) { flowing.push(i); m = sub(`${flow.toFixed(1)} of ${(0.0923 * pos).toFixed(1)} GPM`, '#4CAF50'); }
      else m = sub(`no flow (${flow.toFixed(1)} GPM)`, '#FF9800');   // red only once the board calls it an error
      return lab(`CV${i}${role ? ' · ' + role : ''}`) +
        val(isNaN(pos) ? '--' : pos.toFixed(0) + ' %', err ? '#F44336' : pos > 0 ? '#4CAF50' : '#999') + m;
    };
    const c1 = cv(1), c2 = cv(2);
    // Recycle Status is a problem sensor: on = NOT proven.
    const rs = s('binary_sensor.pump_monitor_recycle_status');
    const bad = rs === 'on';
    const ff = parseFloat(s('sensor.pump_monitor_field_flow'));
    const [rt, rc] = pr === 'unavailable' || rs === 'unavailable' ? ['Offline', '#F44336'] : gone(pr) || gone(rs) ? ['Unknown', '#FF9800']
                   : !run ? ['Pump off', '#999'] : bad ? ['NOT proven', '#F44336'] : flowing.length ? ['Proven', '#4CAF50'] : ['Checking', '#FF9800'];
    return `<div style="color:#ccc;font-size:14px;text-align:center;margin-bottom:6px;">Recycle valves</div>
      <div style="display:grid;grid-template-columns:1fr 1fr 1fr;text-align:center;padding:8px 0;border-top:1px solid #333;">
        <div>${c1}</div><div>${c2}</div>
        <div>${lab('Recycle')}${val(rt, rc)}${sub('field ' + (isNaN(ff) ? '--' : ff.toFixed(0)) + ' GPM')}</div>
      </div>`;
  ]]]
JS

def info_tile(entity, js, triggers)
  {
    'type' => 'custom:button-card', 'template' => 'pm_tile', 'entity' => entity, 'triggers_update' => triggers,
    'styles' => { 'grid' => [{ 'grid-template-areas' => '"s"' }], 'custom_fields' => { 's' => [{ 'width' => '100%' }] } },
    'custom_fields' => { 's' => js }, 'tap_action' => { 'action' => 'more-info' },
    'grid_options' => { 'columns' => 12, 'rows' => 'auto' }
  }
end

totals = info_tile('sensor.pump_cost_this_year', TOTALS_JS,
                   %w[sensor.pump_monitor_field_water_this_year sensor.pump_power_pump_energy_this_year sensor.pump_cost_this_year input_number.electricity_rate])
cvs = info_tile('sensor.pump_monitor_recycle_flow', CV_JS,
                %w[sensor.pump_monitor_cv1_position sensor.pump_monitor_cv2_position sensor.pump_monitor_cv1_recycle_flow sensor.pump_monitor_cv2_recycle_flow
                   binary_sensor.pump_monitor_cv1_error binary_sensor.pump_monitor_cv2_error binary_sensor.pump_monitor_recycle_status sensor.pump_monitor_field_flow
                   sensor.pump_monitor_primary_cv binary_sensor.pump_monitor_pump_running])

def reset_button(i)
  {
    'type' => 'tile', 'entity' => "button.pump_monitor_cv#{i}_reset", 'name' => "Reset CV#{i} error", 'color' => 'red',
    'tap_action' => { 'action' => 'perform-action', 'perform_action' => 'button.press', 'target' => { 'entity_id' => "button.pump_monitor_cv#{i}_reset" },
                      'confirmation' => { 'text' => "Strainer cleaned? Reset the CV#{i} error." } },
    'hide_state' => true, 'grid_options' => { 'columns' => 6, 'rows' => 1 },
    'visibility' => [{ 'condition' => 'state', 'entity' => "binary_sensor.pump_monitor_cv#{i}_error", 'state' => 'on' }]
  }
end


PRESSURE = {
  'type' => 'history-graph', 'hours_to_show' => 30, 'min_y_axis' => -10, 'max_y_axis' => 120, 'expand_legend' => true,
  'entities' => [
    { 'entity' => 'sensor.pump_monitor_pump_pressure', 'name' => 'Pump' },
    { 'entity' => 'sensor.pump_monitor_est_pressure', 'name' => 'Est' },
    { 'entity' => 'sensor.pump_monitor_est_pressure_delta', 'name' => 'Delta' },
    { 'entity' => 'sensor.pump_monitor_pump_flow_psi', 'name' => 'GPM' }
  ],
  'grid_options' => { 'columns' => 'full', 'rows' => 7 },
  'visibility' => [{ 'condition' => 'state', 'entity' => 'input_boolean.irrigation_winter_mode', 'state' => 'off' }]
}

# Winter: just Pump psi and the pump house °F (on the psi axis via the
# Pump House Temp in PSI helper, which is available only in Winter mode).
PRESSURE_WINTER = PRESSURE.merge(
  'entities' => [
    { 'entity' => 'sensor.pump_monitor_pump_pressure', 'name' => 'Pump' },
    { 'entity' => 'sensor.pump_monitor_pump_house_temp_in_psi', 'name' => 'Pump House °F' }
  ],
  'visibility' => [{ 'condition' => 'state', 'entity' => 'input_boolean.irrigation_winter_mode', 'state' => 'on' }]
)

main_sections = [
  { 'type' => 'grid', 'column_span' => 2, 'cards' => [
    heading('Pump Monitor', 'mdi:water-pump'), status_card, auto_btn, a_btn, swap_btn, *cv_reset_btns, manual_btn, c_btn
  ] },
  { 'type' => 'grid', 'column_span' => 2, 'cards' => [heading('Pump Pressure', 'mdi:chart-line'), PRESSURE, PRESSURE_WINTER] },
  { 'type' => 'grid', 'cards' => [heading('Field A', 'mdi:align-vertical-center')] + %w[A1 A2 A3 A4].map { |c| line_card(c) } },
  { 'type' => 'grid', 'cards' => [heading('Field B', 'mdi:pig')] + %w[B1 B2 B3].map { |c| line_card(c) } },
  { 'type' => 'grid', 'cards' => [heading('Field C', 'mdi:forest-outline')] + %w[C1 C2 C3 C4].map { |c| line_card(c) } },
  { 'type' => 'grid', 'cards' => [heading('Totals & CVs', 'mdi:counter'), totals, cvs, reset_button(1), reset_button(2)] },
  { 'type' => 'grid', 'cards' => [heading('Home Lawn', 'mdi:grass', skip_badges('input_number.home_lawn_skip_days'))] + %w[H1 H2 H3 H4].map { |c| line_card(c) } },
  { 'type' => 'grid', 'cards' => [heading('Pump Lawn', 'mdi:pipe-valve', skip_badges('input_number.pump_lawn_skip_days'))] + %w[P1 P2].map { |c| line_card(c) } }
]

# --- setup view --------------------------------------------------------------
# The GPM a line is counted at (Casey 12-17: changing Heads did not move the
# old "GPM (if Total GPM)" box, which is only the typed total). Read-only:
# heads x the nozzle's rate, from Irrigation Status, i.e. irrigation.jinja
# line_gpm - the number the estimates and the run log use. Hidden when the
# Nozzle is "Total GPM": then the typed Total GPM box shows instead.
def gpm_row(k, code)
  { 'type' => 'conditional', 'conditions' => [{ 'condition' => 'state', 'entity' => "input_select.#{k}_nozzle", 'state_not' => 'Total GPM' }], 'row' =>
  { 'type' => 'custom:button-card', 'entity' => 'sensor.irrigation_status', 'name' => 'GPM', 'icon' => 'mdi:water-pump',
    'show_state' => false, 'tap_action' => { 'action' => 'none' },
    'triggers_update' => ['sensor.irrigation_status', "input_number.#{k}_heads"],
    'custom_fields' => { 'st' => <<~JS },
      [[[
        const g = (entity.attributes.gpm || {})['#{code}'];
        if (g === undefined) return '--';
        const h = parseFloat(states['input_number.#{k}_heads'].state);
        return (h > 0 ? `${h} × ${(g / h).toFixed(1)} = ` : '') + g.toFixed(1) + ' gal/min';
      ]]]
    JS
    'styles' => {
      'card' => [{ 'padding' => '0' }, { 'border' => 'none' }, { 'box-shadow' => 'none' }, { 'background' => 'none' }, { 'min-height' => '40px' }],
      'grid' => [{ 'grid-template-areas' => '"i n st"' }, { 'grid-template-columns' => '40px 1fr auto' }, { 'grid-template-rows' => 'min-content' }],
      'icon' => [{ 'width' => '24px' }, { 'color' => 'var(--state-icon-color)' }],
      'name' => [{ 'justify-self' => 'start' }, { 'padding-left' => '16px' }, { 'text-align' => 'left' }],
      'custom_fields' => { 'st' => [{ 'justify-self' => 'end' }, { 'font-weight' => 'bold' }] }
    } } }
end

def field_setup(field, n)
  rows = (1..n).flat_map do |i|
    k = "field_#{field.downcase}_line_#{i}"
    [{ 'type' => 'section', 'label' => "#{field}#{i}" },
     { 'entity' => "input_select.#{k}_status", 'name' => 'Status' },
     { 'entity' => "input_select.#{k}_nozzle", 'name' => 'Nozzle' },
     { 'entity' => "input_number.#{k}_heads", 'name' => 'Heads' },
     gpm_row(k, "#{field}#{i}"),
     { 'type' => 'conditional', 'conditions' => [{ 'condition' => 'state', 'entity' => "input_select.#{k}_nozzle", 'state' => 'Total GPM' }],
       'row' => { 'entity' => "input_number.#{k}_gpm", 'name' => 'Total GPM' } }] +
      # A/B open on the Auto Line Timer: each line its own run hours, and its
      # Friday walk-through minutes (12-16). Field C is moved by hand: neither.
      (field == 'C' ? [] : [{ 'entity' => "input_number.#{k}_run_minutes", 'name' => 'Run Duration' },
                            { 'entity' => "input_number.#{k}_walk_minutes", 'name' => 'Friday walk' }])
  end
  { 'type' => 'grid', 'cards' => [heading("Field #{field}", 'mdi:cog'), { 'type' => 'entities', 'entities' => rows, 'state_color' => true }] }
end

lawn_setup = {
  'type' => 'grid', 'cards' => [
    heading('Lawns (GPM per zone)', 'mdi:grass'),
    { 'type' => 'entities', 'entities' => (1..4).map { |i| { 'entity' => "input_number.home_lawn_zone_#{i}_gpm", 'name' => "Home Zone #{i}" } } +
                                          (1..2).map { |i| { 'entity' => "input_number.pump_lawn_zone_#{i}_gpm", 'name' => "Pump Zone #{i}" } } }
  ]
}

schedule_setup = {
  'type' => 'grid', 'cards' => [
    heading('Rotation & schedule', 'mdi:calendar-sync'),
    { 'type' => 'entities', 'entities' => [
      { 'entity' => 'input_datetime.irrigation_change_time', 'name' => 'Change time (the day turns)' },
      { 'entity' => 'input_boolean.irrigation_double_run', 'name' => 'Double Run' },
      { 'entity' => 'input_select.irrigation_next_c_line', 'name' => 'Next C line (pointer)' },
      # One Next A/B row (Casey 12-17): the walk pointer Mon-Thu (Auto Lines
      # off: Friday starts with the walk) and while walk lines are left, then
      # the run pointer, as the Next A/B line button steps them.
      { 'type' => 'conditional',
        'conditions' => [{ 'condition' => 'or', 'conditions' => [
          { 'condition' => 'state', 'entity' => 'switch.pump_monitor_auto_lines', 'state_not' => 'on' },
          { 'condition' => 'state', 'entity' => 'counter.irrigation_walk_through_lines_left', 'state_not' => '0' }] }],
        'row' => { 'entity' => 'input_select.irrigation_next_walk_line', 'name' => 'Next A/B line (walk pointer)' } },
      { 'type' => 'conditional',
        'conditions' => [{ 'condition' => 'state', 'entity' => 'switch.pump_monitor_auto_lines', 'state' => 'on' },
                         { 'condition' => 'state', 'entity' => 'counter.irrigation_walk_through_lines_left', 'state' => '0' }],
        'row' => { 'entity' => 'input_select.irrigation_next_auto_line', 'name' => 'Next A/B line (run pointer)' } },
      { 'entity' => 'counter.irrigation_walk_through_lines_left', 'name' => 'Walk-through lines left' },

      { 'entity' => 'input_number.electricity_rate', 'name' => 'Electricity rate' },
      { 'entity' => 'input_boolean.irrigation_winter_mode', 'name' => 'Winter mode' },
      { 'entity' => 'switch.pump_monitor_auto_lines', 'name' => 'Auto Lines (Pump Monitor)' }
    ] },
    { 'type' => 'markdown', 'content' => "**Week:** Mon–Thu Field C by hand (Manual) · Fri–Sun Fields A, B on solenoids (Auto). At the change time ({{ today_at(states('input_datetime.irrigation_change_time')).strftime('%-I:%M %p') }}): Mon → Manual, Fri → Auto, Tue–Thu → swap reminder.\n\n**A&B block:** the walk, then three full runs per line, then the CVs carry the pump until the next change.\n\n**Double Run** repeats the block that is running now, then doubles the other one, then the week is normal again and it turns itself off (two weeks in all). On during A&B: A&B Fri–Sun, A&B Mon–Wed, C Thu–Sun, C Mon–Thu. On during C: C Mon–Thu, C Fri–Mon, A&B Tue–Thu, A&B Fri–Sun. C is always by hand, one line a day.{% if is_state('input_boolean.irrigation_double_run', 'on') %}\n\n**Double Run is on:** {{ 'the block running now repeats at its next change' if is_state('input_select.irrigation_double_run_block', 'Off') else 'in the ' ~ states('input_select.irrigation_double_run_block') ~ ' block' }}.{% endif %}\n\n**Friday walk-through:** at the change time every Ready A/B line is counted; each opens for its *Friday walk* minutes, in the walk order, then the full *Run Duration* runs start in the run order. Set *Walk-through lines left* to 0 to skip the rest.\n\n**Rotation** follows the orders set here; Skip / Error lines are passed over. Tap a line tile for Ready / Skip / Error; hold it to open/close the line by hand.\n\n**Wrong C line marked?** Press *C swapped* until the right line shows: with no swap dip since the run began, the run (time and water) moves with it." }
  ]
}

# Running orders (Casey 12-17): drag the lines in HA's to-do card (menu >
# Reorder items), then Apply puts the list in use (script.irrigation_apply_order
# checks it first). HA opens the lines one by one, so there is nothing to send
# to the Pump Controller.
def order_setup(key, title, icon, text)
  btn = ->(name, ic, script, color) do
    { 'type' => 'custom:button-card', 'template' => 'pm_button', 'name' => name, 'icon' => ic,
      'variables' => { 'active' => !color.nil?, 'color' => color || '#777' },
      'tap_action' => { 'action' => 'perform-action', 'perform_action' => script, 'data' => { 'order' => key } },
      'grid_options' => { 'columns' => 6, 'rows' => 2 } }
  end
  { 'type' => 'grid', 'cards' => [
    heading(title, icon),
    { 'type' => 'markdown', 'content' => "**In use:** {{ state_attr('sensor.irrigation_status', 'order').#{key} | join(' → ') }}\n\n#{text}" },
    { 'type' => 'todo-list', 'entity' => "todo.irrigation_#{key}_order", 'hide_create' => true, 'display_order' => 'none',
      # No checkboxes (Casey 12-17): ticking means nothing in an order list.
      'card_mod' => { 'style' => "ha-checkbox {\n  display: none;\n}\n" } },
    btn.('Apply', 'mdi:check-bold', 'script.irrigation_apply_order', '#4CAF50'),
    btn.('Reset list', 'mdi:restore', 'script.irrigation_reset_order', nil)
  ] }
end

order_setups = [
  order_setup('run', 'Run order (Fri–Sun)', 'mdi:order-numeric-ascending',
              "{% set o = state_attr('sensor.irrigation_status', 'order').run %}" \
              "{% set ns = namespace(p=[]) %}{% for c in o %}{% set n = o[loop.index % (o | count)] %}" \
              "{% if c[0] == 'A' and n[0] == 'A' and (c[1] | int - n[1] | int) | abs == 1 %}{% set ns.p = ns.p + [c ~ ' → ' ~ n] %}{% endif %}{% endfor %}" \
              "{% if ns.p %}⚠️ Neighbouring A lines back to back: {{ ns.p | join(', ') }}. Field A pools; put a B run between.\n\n{% endif %}" \
              "🌙 A4 runs only in the dark (sunset → sunrise − its run time){{ ': waiting for dark' if is_state('input_boolean.irrigation_a4_waiting', 'on') }}. " \
              "After the walk the run starts from the top, or at the line that gets A4 to dark sooner if C2 closed early or late.\n\n" \
              "Drag with the list's ⋮ menu → *Reorder items*, then **Apply**. The next line stays ({{ states('input_select.irrigation_next_auto_line') }}); the new order follows it."),
  order_setup('walk', 'Walk order (Friday)', 'mdi:walk',
              "The short Friday walk-through, from the top, so you see each line run (A4 too, in daylight). Then the run order takes over."),
  order_setup('c', 'Field C order (Mon–Thu)', 'mdi:hand-water',
              "The order the swap reminders call the hand lines. Next: {{ state_attr('sensor.irrigation_status', 'next_c') }}.")
]

# HA's own valve-position slider is drawn inverted (inverted: true - 25 % open
# fills ~75 % of the bar), so the CVs get plain preset buttons instead.
def cv_presets(i)
  v = "valve.pump_monitor_valve_#{i}"
  [{ 'type' => 'tile', 'entity' => v, 'name' => "CV#{i}", 'tap_action' => { 'action' => 'none' }, 'grid_options' => { 'columns' => 12 } }] +
    [0, 25, 50, 100].map do |p|
      { 'type' => 'custom:button-card', 'template' => 'pm_button', 'entity' => v, 'name' => "#{p} %", 'show_icon' => false,
        'variables' => { 'active' => "[[[ return Math.round(entity.attributes.current_position) === #{p}; ]]]", 'color' => '#4CAF50' },
        'tap_action' => { 'action' => 'perform-action', 'perform_action' => 'valve.set_valve_position', 'target' => { 'entity_id' => v },
                          'data' => { 'position' => p }, 'confirmation' => { 'text' => "CV#{i} to #{p} %? (only above 40 °F)" } },
        'grid_options' => { 'columns' => 3, 'rows' => 1 } }
    end
end

# The Winter mode automation follows the Winter mode switch and must stay on
# (Casey 12-15). Its own row: a tap explains instead of quietly toggling, and
# it shows red when off (Winter mode would then do nothing).
WINTER_AUTO_ROW = {
  'type' => 'custom:button-card', 'entity' => 'automation.irrigation_winter_mode', 'name' => 'Winter mode automation',
  'icon' => 'mdi:snowflake-alert', 'show_state' => false,
  'custom_fields' => { 'st' => "[[[ return entity.state === 'on' ? 'On' : 'Off'; ]]]" },
  'tap_action' => { 'action' => 'toggle', 'confirmation' => { 'text' =>
    "[[[ return entity.state === 'on' ? 'Use the Winter mode switch to change seasons. Turning this automation off blocks the winter shutdown and spring start-up (Winter mode would do nothing). Turn it off anyway?' : 'Turn the Winter mode automation back on? Then the Winter mode switch works again.'; ]]]" } },
  'hold_action' => { 'action' => 'more-info' },
  'styles' => {
    'card' => [{ 'padding' => '10px 16px' },
               { 'border' => "[[[ return entity.state === 'on' ? '1px solid var(--divider-color)' : '2px solid #F44336'; ]]]" },
               { 'background' => "[[[ return entity.state === 'on' ? 'var(--card-background-color)' : 'rgba(244, 67, 54, 0.15)'; ]]]" }],
    'grid' => [{ 'grid-template-areas' => '"i n st"' }, { 'grid-template-columns' => '40px 1fr auto' }, { 'grid-template-rows' => 'min-content' }],
    'icon' => [{ 'width' => '24px' }, { 'color' => "[[[ return entity.state === 'on' ? '#FFC107' : '#F44336'; ]]]" }],
    'name' => [{ 'justify-self' => 'start' }, { 'font-size' => '14px' }, { 'white-space' => 'normal' }, { 'text-align' => 'left' }],
    'custom_fields' => { 'st' => [{ 'justify-self' => 'end' }, { 'font-size' => '13px' }, { 'font-weight' => 'bold' },
                                  { 'color' => "[[[ return entity.state === 'on' ? '#4CAF50' : '#F44336'; ]]]" }] }
  },
  'grid_options' => { 'columns' => 'full', 'rows' => 1 }
}

automations_setup = {
  'type' => 'grid', 'cards' => [
    heading('Automations', 'mdi:robot'),
    WINTER_AUTO_ROW,
    { 'type' => 'entities', 'state_color' => true, 'entities' => %w[
      automation.irrigation_schedule_8_am automation.irrigation_mode_hand_over automation.irrigation_auto_line_timer
      automation.irrigation_auto_line_no_flow automation.irrigation_c_line_swap automation.irrigation_c_swap_not_seen
      automation.irrigation_line_health
      automation.pump_monitor_alert automation.home_lawn_zones automation.pump_lawn_zones
      automation.home_lawn_zone_reset_skip automation.pump_lawn_zone_reset_skip
    ] },
    heading('Recycle valves (hand set)', 'mdi:valve'),
    *cv_presets(1), *cv_presets(2),
    { 'type' => 'markdown', 'content' => "Move the CVs only above 40 °F (pump house {{ states('sensor.pump_temp') }} °F now)." }
  ]
}

config = {
  'button_card_templates' => {
    'pm_tile' => { 'show_name' => false, 'show_icon' => false, 'show_state' => false,
                   'styles' => { 'card' => TILE_STYLE + [{ 'padding' => '14px' }] } },
    'pm_line' => LINE_TEMPLATE,
    'pm_button' => BUTTON_TEMPLATE
  },
  'views' => [
    { 'title' => 'Pump Monitor', 'path' => 'main', 'icon' => 'mdi:water-pump', 'type' => 'sections', 'max_columns' => 4,
      'sections' => main_sections },
    { 'title' => 'Schedule', 'path' => 'schedule', 'icon' => 'mdi:calendar-clock', 'type' => 'sections', 'max_columns' => 4,
      'sections' => [*order_setups, schedule_setup] },
    { 'title' => 'Setup', 'path' => 'setup', 'icon' => 'mdi:cog', 'type' => 'sections', 'max_columns' => 4,
      'sections' => [field_setup('A', 4), field_setup('B', 3), field_setup('C', 4), lawn_setup, automations_setup] }
  ]
}

puts JSON.pretty_generate(config)
