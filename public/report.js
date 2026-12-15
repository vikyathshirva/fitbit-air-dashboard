// Session report: charts and every metric for one saved session, printable
// to PDF and summarised as plain text for review by a person or an AI.
import { formatDuration } from './charts.js';

const zoneColors = ['#ff4054', '#41c6ff', '#45e7a4', '#ffb73e'];
const zoneNames = ['Base', 'Zone 1', 'Zone 2', 'Zone 3'];
const svgNS = 'http://www.w3.org/2000/svg';

function loadSessions() {
  try {
    const list = JSON.parse(localStorage.getItem('pulse:sessions'));
    return Array.isArray(list) ? list : [];
  } catch {
    return [];
  }
}

function el(tag, attrs = {}, text) {
  const node = document.createElementNS(svgNS, tag);
  for (const [key, value] of Object.entries(attrs)) node.setAttribute(key, value);
  if (text !== undefined) node.textContent = text;
  return node;
}

function zoneFor(bpm, starts) {
  let index = 0;
  starts.forEach((start, i) => {
    if (bpm >= start) index = i + 1;
  });
  return index;
}

function rangeLabel(starts, i) {
  if (!i) return '<' + starts[0];
  return starts[i] ? starts[i - 1] + '–' + (starts[i] - 1) : starts[i - 1] + '+';
}

function when(ms) {
  return new Date(ms).toLocaleString(undefined, { weekday: 'short', day: 'numeric', month: 'short', hour: 'numeric', minute: '2-digit' });
}

function tile(container, label, value, unit) {
  const box = document.createElement('dl');
  box.className = 'tile';
  const dt = document.createElement('dt');
  dt.textContent = label;
  const dd = document.createElement('dd');
  dd.textContent = value;
  if (unit) {
    const small = document.createElement('small');
    small.textContent = unit;
    dd.append(small);
  }
  box.append(dt, dd);
  container.append(box);
}

function fact(container, label, value, note) {
  const div = document.createElement('div');
  const dt = document.createElement('dt');
  dt.textContent = label;
  const dd = document.createElement('dd');
  dd.textContent = value;
  if (note) {
    const small = document.createElement('small');
    small.textContent = note;
    dd.append(small);
  }
  div.append(dt, dd);
  container.append(div);
}

function drawHeartRate(session) {
  const svg = document.getElementById('hr-chart');
  const series = session.series ?? [];
  const note = document.getElementById('series-note');
  if (series.length < 2) {
    note.textContent = 'This session was saved before heart rate curves were kept.';
    return;
  }
  const points = series.filter((p) => p[1] !== null);
  const duration = Math.max(60, series.at(-1)[0]);
  const rates = points.map((p) => p[1]);
  const low = Math.max(30, Math.min(...rates) - 8);
  const high = Math.max(...rates) + 8;
  const left = 44, right = 748, top = 14, bottom = 232;
  const x = (t) => left + ((right - left) * t) / duration;
  const y = (bpm) => bottom - ((bottom - top) * (bpm - low)) / (high - low);
  // Zone bands.
  const bounds = [low, ...session.starts, high].map((v) => Math.min(high, Math.max(low, v)));
  for (let i = 0; i < 4; i++) {
    const from = bounds[i], to = bounds[i + 1];
    if (to <= from) continue;
    svg.append(el('rect', { x: left, y: y(to), width: right - left, height: y(from) - y(to), fill: zoneColors[i], opacity: 0.08 }));
    svg.append(el('text', { x: right - 4, y: y(to) + 12, 'text-anchor': 'end', fill: zoneColors[i], 'font-size': 11 }, zoneNames[i]));
  }
  // Axes.
  for (const bpm of [low + 8, Math.round((low + high) / 2), high - 8]) {
    svg.append(el('line', { x1: left, x2: right, y1: y(bpm), y2: y(bpm), stroke: 'currentColor', opacity: 0.12, 'stroke-dasharray': '3 4' }));
    svg.append(el('text', { x: left - 6, y: y(bpm) + 4, 'text-anchor': 'end', fill: 'currentColor', opacity: 0.6, 'font-size': 11 }, Math.round(bpm)));
  }
  const ticks = duration > 1800 ? 6 : 4;
  for (let i = 0; i <= ticks; i++) {
    const t = (duration * i) / ticks;
    svg.append(el('text', { x: x(t), y: 252, 'text-anchor': i === 0 ? 'start' : i === ticks ? 'end' : 'middle', fill: 'currentColor', opacity: 0.6, 'font-size': 11 }, formatDuration(t)));
  }
  // Line, broken at gaps, colored by zone.
  let d = '';
  let pen = false;
  for (const p of series) {
    if (p[1] === null) {
      pen = false;
      continue;
    }
    d += (pen ? 'L' : 'M') + x(p[0]).toFixed(1) + ' ' + y(p[1]).toFixed(1);
    pen = true;
  }
  const gradient = el('linearGradient', { id: 'zone-stroke', x1: 0, x2: 0, y1: bottom, y2: top, gradientUnits: 'userSpaceOnUse' });
  let color = zoneColors[0];
  gradient.append(el('stop', { offset: 0, 'stop-color': color }));
  session.starts.forEach((start, i) => {
    const offset = Math.min(1, Math.max(0, (start - 0.5 - low) / (high - low)));
    gradient.append(el('stop', { offset, 'stop-color': color }));
    color = zoneColors[i + 1];
    gradient.append(el('stop', { offset, 'stop-color': color }));
  });
  gradient.append(el('stop', { offset: 1, 'stop-color': color }));
  const defs = el('defs');
  defs.append(gradient);
  svg.append(defs);
  svg.append(el('path', { d, fill: 'none', stroke: 'url(#zone-stroke)', 'stroke-width': 2, 'stroke-linejoin': 'round' }));
  // Set markers.
  for (const set of session.sets?.list ?? []) {
    if (!Number.isFinite(set.at)) continue;
    const sx = x(set.at);
    svg.append(el('line', { x1: sx, x2: sx, y1: top, y2: bottom, stroke: '#ffb73e', opacity: 0.5, 'stroke-dasharray': '2 3' }));
    svg.append(el('text', { x: sx + 3, y: top + 10, fill: '#ffb73e', 'font-size': 10 }, 'S' + set.set));
  }
  note.textContent = 'One point every two seconds. Gaps are signal losses.';
  const legend = document.getElementById('legend');
  zoneNames.forEach((name, i) => {
    const span = document.createElement('span');
    span.style.setProperty('--c', zoneColors[i]);
    span.textContent = name + ' ' + rangeLabel(session.starts, i);
    legend.append(span);
  });
}

function drawZones(session) {
  const bar = document.getElementById('zone-bar');
  const list = document.getElementById('zone-list');
  const total = session.times.reduce((a, b) => a + b, 0) || 1;
  session.times.forEach((seconds, i) => {
    const part = document.createElement('i');
    part.style.width = (seconds / total) * 100 + '%';
    part.style.background = zoneColors[i];
    bar.append(part);
    const row = document.createElement('div');
    const dt = document.createElement('dt');
    dt.textContent = zoneNames[i] + ' · ' + rangeLabel(session.starts, i);
    const dd = document.createElement('dd');
    dd.textContent = formatDuration(seconds) + ' · ' + Math.round((seconds / total) * 100) + '%';
    row.append(dt, dd);
    list.append(row);
  });
}

function drawSets(session) {
  const sets = session.sets;
  if (!sets?.count) return;
  document.getElementById('sets-card').hidden = false;
  const parts = [];
  if (sets.highest) parts.push('Highest set ' + sets.highest.set + ' at ' + sets.highest.peak + ' bpm');
  if (sets.quickest) parts.push('quickest recovery set ' + sets.quickest.set + ' in ' + formatDuration(sets.quickest.seconds));
  if (sets.recoveryDrift?.percent !== null && sets.recoveryDrift)
    parts.push('recovery ' + (sets.recoveryDrift.percent > 0 ? 'slowed ' : 'quickened ') + Math.abs(sets.recoveryDrift.percent) + '% from first to last set');
  document.getElementById('sets-highlights').textContent = parts.join(' · ');
  const svg = document.getElementById('sets-chart');
  const list = sets.list ?? [];
  const left = 44, right = 748, top = 14, bottom = 170;
  const peaks = list.map((s) => s.peak);
  const low = Math.min(...peaks) - 15, high = Math.max(...peaks) + 5;
  const y = (bpm) => bottom - ((bottom - top) * (bpm - low)) / (high - low);
  const slot = (right - left) / Math.max(1, list.length);
  const ready = list.map((s) => s.toTarget).filter((v) => v !== null);
  const maxReady = Math.max(30, ...ready);
  list.forEach((s, i) => {
    const cx = left + slot * (i + 0.5);
    svg.append(el('rect', { x: cx - slot * 0.28, y: y(s.peak), width: slot * 0.56, height: bottom - y(s.peak), rx: 4, fill: sets.highest?.set === s.set ? '#ff3547' : '#ff3547', opacity: sets.highest?.set === s.set ? 0.9 : 0.45 }));
    svg.append(el('text', { x: cx, y: y(s.peak) - 5, 'text-anchor': 'middle', fill: 'currentColor', 'font-size': 11 }, s.peak));
    if (s.toTarget !== null) {
      const h = (bottom - top) * 0.5 * (s.toTarget / maxReady);
      svg.append(el('rect', { x: cx + slot * 0.3, y: bottom - h, width: slot * 0.12, height: h, rx: 2, fill: '#45e7a4', opacity: sets.quickest?.set === s.set ? 1 : 0.6 }));
    }
    svg.append(el('text', { x: cx, y: 190, 'text-anchor': 'middle', fill: 'currentColor', opacity: 0.6, 'font-size': 11 }, 'Set ' + s.set));
  });
  svg.append(el('text', { x: left, y: top + 2, fill: 'currentColor', opacity: 0.6, 'font-size': 11 }, 'Red: peak bpm · Green: seconds to rest target'));
  const body = document.querySelector('#sets-table tbody');
  for (const s of list) {
    const tr = document.createElement('tr');
    if (sets.highest?.set === s.set || sets.quickest?.set === s.set) tr.className = 'highlight';
    for (const value of [
      'Set ' + s.set + (sets.highest?.set === s.set ? ' ▲' : '') + (sets.quickest?.set === s.set ? ' ⚡' : ''),
      Number.isFinite(s.at) ? formatDuration(s.at) : '—',
      formatDuration(s.duration),
      s.peak + ' bpm',
      s.drop === null ? '—' : '−' + s.drop,
      s.toTarget === null ? 'not reached' : formatDuration(s.toTarget),
      s.rest === null ? '—' : formatDuration(s.rest),
    ]) {
      const td = document.createElement('td');
      td.textContent = value;
      tr.append(td);
    }
    body.append(tr);
  }
}

function drawRecovery(session) {
  const points = session.recovery;
  if (!points || points.length < 2) return;
  document.getElementById('recovery-card').hidden = false;
  const svg = document.getElementById('recovery-chart');
  const left = 44, right = 748, top = 14, bottom = 170;
  const rates = points.map((p) => p[1]);
  const low = Math.min(...rates) - 5, high = Math.max(...rates) + 5;
  const x = (s) => left + ((right - left) * s) / 120;
  const y = (bpm) => bottom - ((bottom - top) * (bpm - low)) / (high - low);
  for (const s of [0, 60, 120]) {
    svg.append(el('line', { x1: x(s), x2: x(s), y1: top, y2: bottom, stroke: 'currentColor', opacity: 0.12, 'stroke-dasharray': '3 4' }));
    svg.append(el('text', { x: x(s), y: 190, 'text-anchor': s === 0 ? 'start' : s === 120 ? 'end' : 'middle', fill: 'currentColor', opacity: 0.6, 'font-size': 11 }, s === 0 ? 'Finish' : s / 60 + ' min'));
  }
  let d = '';
  points.forEach((p, i) => {
    d += (i ? 'L' : 'M') + x(p[0]).toFixed(1) + ' ' + y(p[1]).toFixed(1);
  });
  svg.append(el('path', { d, fill: 'none', stroke: '#ff5362', 'stroke-width': 2, 'stroke-linejoin': 'round' }));
  for (const p of [points[0], points.at(-1)]) svg.append(el('circle', { cx: x(p[0]), cy: y(p[1]), r: 4, fill: '#ff5362' }));
  svg.append(el('text', { x: left, y: top + 2, fill: 'currentColor', opacity: 0.6, 'font-size': 11 }, 'From ' + points[0][1] + ' bpm at the finish'));
  const changes = session.changes ?? [];
  const parts = [];
  if (Number.isFinite(changes[0])) parts.push('1 min: ' + (changes[0] > 0 ? '↓' : '↑') + Math.abs(changes[0]) + ' bpm');
  if (Number.isFinite(changes[1])) parts.push('2 min: ' + (changes[1] > 0 ? '↓' : '↑') + Math.abs(changes[1]) + ' bpm');
  if (Number.isFinite(session.tau)) parts.push('time constant ' + session.tau + ' s');
  document.getElementById('recovery-note').textContent = parts.join(' · ');
}

function describe(session) {
  const lines = [];
  const tracked = Number.isFinite(session.tracked) ? session.tracked : session.times.reduce((a, b) => a + b, 0);
  lines.push('Pulse session · ' + when(session.ended) + ' · ' + (session.mode === 'strength' ? 'strength' : 'cardio') + ' · source ' + (session.source === 'watch' ? 'Apple Watch' : 'Fitbit Air'));
  lines.push('Tracked ' + formatDuration(tracked) + (Number.isFinite(session.average) ? ' · average ' + session.average + ' bpm' : '') + (Number.isFinite(session.high) ? ' · high ' + session.high + ' · low ' + session.low : ''));
  lines.push('Zones (starts ' + session.starts.join('/') + '): ' + session.times.map((s, i) => zoneNames[i] + ' ' + formatDuration(s)).join(', '));
  if (Number.isFinite(session.kcal)) lines.push('Estimated energy ' + Math.round(session.kcal) + ' kcal (includes resting energy)');
  if (Number.isFinite(session.load)) lines.push('Training load ' + session.load.toFixed(1) + ' Edwards points');
  if (Number.isFinite(session.drift)) lines.push('Cardiac drift ' + (session.drift > 0 ? '+' : '') + session.drift + '% (second half vs first half average)');
  if (session.sets?.count) {
    const s = session.sets;
    lines.push('Sets ' + s.count + ' · average peak ' + s.averagePeak + ' bpm' + (s.averageRest !== null ? ' · average rest ' + formatDuration(s.averageRest) : ''));
    if (s.highest) lines.push('Highest heart rate on set ' + s.highest.set + ' (' + s.highest.peak + ' bpm)');
    if (s.quickest) lines.push('Quickest recovery to rest target on set ' + s.quickest.set + ' (' + formatDuration(s.quickest.seconds) + ')');
    if (s.recoveryDrift?.percent !== null && s.recoveryDrift) lines.push('Recovery drift ' + (s.recoveryDrift.percent > 0 ? '+' : '') + s.recoveryDrift.percent + '% (' + formatDuration(s.recoveryDrift.first) + ' → ' + formatDuration(s.recoveryDrift.last) + ' to target)');
    for (const e of s.list ?? []) lines.push('  set ' + e.set + ': ' + formatDuration(e.duration) + ', peak ' + e.peak + (e.drop !== null ? ', drop ' + e.drop : '') + (e.toTarget !== null ? ', ready in ' + formatDuration(e.toTarget) : ', target not reached') + (e.rest !== null ? ', rest ' + formatDuration(e.rest) : ''));
  }
  const changes = session.changes ?? [];
  if (Number.isFinite(changes[0]) || Number.isFinite(changes[1]))
    lines.push('Recovery: 1 min ' + (Number.isFinite(changes[0]) ? changes[0] + ' bpm drop' : 'no data') + ' · 2 min ' + (Number.isFinite(changes[1]) ? changes[1] + ' bpm drop' : 'no data') + (Number.isFinite(session.tau) ? ' · time constant ' + session.tau + ' s' : ''));
  if (Number.isFinite(session.rmssd)) lines.push('HRV (RMSSD, last 2 min) ' + session.rmssd + ' ms');
  if (session.rr === false) lines.push('Sensor sent BPM only, no beat intervals');
  return lines.join('\n');
}

function render(session) {
  document.getElementById('report').hidden = false;
  const tracked = Number.isFinite(session.tracked) ? session.tracked : session.times.reduce((a, b) => a + b, 0);
  document.getElementById('subtitle').textContent = when(session.ended) + ' · ' + (session.mode === 'strength' ? 'Strength session' : 'Cardio session') + ' · ' + (session.source === 'watch' ? 'Apple Watch' : 'Fitbit Air');
  document.title = 'Pulse · ' + when(session.ended);
  const tiles = document.getElementById('tiles');
  tile(tiles, 'Tracked', formatDuration(tracked));
  if (Number.isFinite(session.average)) tile(tiles, 'Average', session.average, 'bpm');
  if (Number.isFinite(session.high)) tile(tiles, 'High · Low', session.high + ' · ' + session.low, 'bpm');
  if (Number.isFinite(session.kcal)) tile(tiles, 'Energy', Math.round(session.kcal), 'kcal');
  if (Number.isFinite(session.load)) tile(tiles, 'Load', session.load.toFixed(1), 'pts');
  if (session.sets?.count) tile(tiles, 'Sets', session.sets.count);
  drawHeartRate(session);
  drawZones(session);
  drawSets(session);
  drawRecovery(session);
  const facts = document.getElementById('facts');
  fact(facts, 'Cardiac drift', Number.isFinite(session.drift) ? (session.drift > 0 ? '+' : '') + session.drift + '%' : session.mode === 'strength' ? 'Cardio sessions only' : 'Needs 20 min at steady effort', 'Second-half average against the first half. Under 5% is normal.');
  fact(facts, 'Recovery time constant', Number.isFinite(session.tau) ? session.tau + ' s' : '—', 'Seconds for the excess rate to fall by about two thirds after a recovery check.');
  fact(facts, 'Heart rate variability', Number.isFinite(session.rmssd) ? session.rmssd + ' ms RMSSD' : session.rr === false ? 'Sensor sends BPM only' : '—', 'Beat-to-beat variation over the last two minutes; meaningful at rest.');
  fact(facts, 'Training load', Number.isFinite(session.load) ? session.load.toFixed(1) + ' pts' : 'Set a maximum BPM', 'Edwards: 1 to 5 points per minute from 50% to 90% of maximum.');
  if (session.sets?.count) fact(facts, 'Average rest', session.sets.averageRest !== null ? formatDuration(session.sets.averageRest) : '—', 'Time between the end of one set and the start of the next.');
  document.getElementById('summary').textContent = describe(session);
}

const params = new URLSearchParams(location.search);
const sessions = loadSessions();
const wanted = Number(params.get('ended'));
const session = sessions.find((s) => s.ended === wanted) ?? (params.has('ended') ? null : sessions[0]);
if (session && Array.isArray(session.times) && Array.isArray(session.starts)) render(session);
else document.getElementById('missing').hidden = false;
document.getElementById('print').addEventListener('click', () => window.print());
document.getElementById('copy').addEventListener('click', async () => {
  try {
    await navigator.clipboard.writeText(document.getElementById('summary').textContent);
    document.getElementById('copy').textContent = 'Copied';
  } catch {
    document.getElementById('copy').textContent = 'Select the text to copy';
  }
});
