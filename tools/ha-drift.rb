#!/usr/bin/env ruby
# Read-only check that the repo's HA copies match what machone is running.
#   ruby tools/ha-drift.rb            # host defaults to machone
#   HA_HOST=otherhost ruby tools/ha-drift.rb
# Compares: ha/irrigation-automations.yaml (by id) vs automations.yaml, the
# scripts in ha/irrigation-scripts.yaml and pump-unload.yaml
# (by key) vs scripts.yaml, ha/irrigation.jinja vs
# custom_templates/irrigation.jinja, ha/irrigation-templates.yaml (must appear
# verbatim in configuration.yaml) and ha/pump-monitor-dashboard.yaml vs the
# stored pump-monitor dashboard; and that every entity those files name is in
# HA's entity registry. Prints each difference; exit 1 if any.
require 'yaml'
require 'json'
require 'open3'

HOST = ENV.fetch('HA_HOST', 'machone')
CONF = '~/ha-infrastructure/ha-config'
REPO = File.expand_path('..', __dir__)

def remote(path)
  out, err, st = Open3.capture3('ssh', HOST, "cat #{CONF}/#{path}")
  abort "ssh #{HOST} cat #{path}: #{err.strip}" unless st.success?
  out
end

def local(path) = File.read(File.join(REPO, path))

def load_yaml(text) = YAML.safe_load(text, aliases: true, permitted_classes: [Date, Time]) || {}

# Paths where two values differ, e.g. "actions[0].data.position".
def diffs(a, b, path = '')
  return [] if a == b
  if a.is_a?(Hash) && b.is_a?(Hash)
    (a.keys | b.keys).flat_map { |k| diffs(a[k], b[k], path.empty? ? k.to_s : "#{path}.#{k}") }
  elsif a.is_a?(Array) && b.is_a?(Array) && a.size == b.size
    a.each_index.flat_map { |i| diffs(a[i], b[i], "#{path}[#{i}]") }
  else
    [path.empty? ? '(whole)' : path]
  end
end

problems = []
report = ->(what, list) { list.each { |p| problems << "#{what}: #{p}" } }

live = load_yaml(remote('automations.yaml')).to_h { |a| [a['id'], a] }
load_yaml(local('ha/irrigation-automations.yaml')).each do |a|
  name = "automation #{a['alias']} (#{a['id']})"
  if (l = live[a['id']]) then report.(name, diffs(a, l).first(8))
  else problems << "#{name}: not on #{HOST}"
  end
end

live = load_yaml(remote('scripts.yaml'))
%w[ha/irrigation-scripts.yaml ha/pump-unload.yaml].map { |f| load_yaml(local(f)) }.reduce(:merge).each do |k, s|
  if live.key?(k) then report.("script #{k}", diffs(s, live[k]).first(8))
  else problems << "script #{k}: not on #{HOST}"
  end
end

problems << 'irrigation.jinja differs' unless local('ha/irrigation.jinja') == remote('custom_templates/irrigation.jinja')

conf = remote('configuration.yaml')
tmpl = local('ha/irrigation-templates.yaml')
unless conf.include?(tmpl.strip)
  # Name the first repo line that isn't where configuration.yaml has it.
  start = conf.index(tmpl.lines.find { |l| !l.strip.empty? }.strip)
  bad = if start
          clines = conf[start..].lines
          tlines = tmpl.lines.drop_while { |l| l.strip.empty? }
          i = tlines.each_index.find { |j| tlines[j].strip != clines[j].to_s.strip }
          i ? "line #{i + 1}: #{tlines[i].strip[0, 70]}" : 'trailing text'
        else 'first line not found'
        end
  problems << "irrigation-templates.yaml not verbatim in configuration.yaml (#{bad})"
end

# The dashboard is saved with each line's leading indent stripped (as the
# stage step compacts it), so compare it that way.
squash = ->(o) do
  case o
  when Hash then o.transform_values { |v| squash.(v) }
  when Array then o.map { |v| squash.(v) }
  when String then o.gsub(/\n\s+/, "\n")
  else o
  end
end
dash = JSON.parse(remote('.storage/lovelace.pump_monitor'))['data']['config']
report.('dashboard pump-monitor', diffs(squash.(load_yaml(local('ha/pump-monitor-dashboard.yaml'))), squash.(dash)).first(8))

# Every entity those files name must exist in HA's entity registry (catches a
# deleted or renamed entity behind a card or automation). Service calls
# (switch.turn_on) and ids built in JS or Jinja (`sensor.pump_monitor_cv${i}_...`,
# 'input_boolean.field_' ~ ...) are skipped.
KNOWN_MISSING = {
  'binary_sensor.level_sensor_water_level_ok' => 'old pond float, gone 12-04; Pond cell reads offline until the fuel sender lands'
}.freeze
SERVICES = %w[turn_on turn_off toggle press set_valve_position open_valve close_valve select_option
              increment decrement reset set_value is_on is_off publish reload trigger
              get_items add_item remove_item update_item set_datetime].freeze
ID = /\b(?:sensor|binary_sensor|switch|input_boolean|input_number|input_select|input_text|input_datetime|
        input_button|automation|script|valve|button|number|select|counter|timer|todo)\.[a-z0-9_]+(?![\w$])/x
registry = JSON.parse(remote('.storage/core.entity_registry'))['data']['entities'].map { |e| e['entity_id'] }
files = %w[ha/irrigation-automations.yaml ha/irrigation-scripts.yaml ha/pump-unload.yaml
           ha/irrigation-templates.yaml ha/irrigation.jinja ha/pump-monitor-dashboard.yaml]
files.each do |f|
  ids = local(f).scan(ID).uniq.reject { |i| i.end_with?('_') || SERVICES.include?(i.split('.', 2)[1]) }
  (ids - registry).each do |i|
    if KNOWN_MISSING.key?(i) then puts "note: #{f} names #{i} (#{KNOWN_MISSING[i]})"
    else problems << "#{f}: #{i} is not in HA's entity registry"
    end
  end
end

if problems.empty?
  puts "OK: repo HA copies match #{HOST}"
else
  puts problems
  exit 1
end
