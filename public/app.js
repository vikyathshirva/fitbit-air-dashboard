import {
  createMonitor,
  createRecovery,
  createSessionTotals,
  drawRecovery,
  effortPercent,
  formatDuration,
  maxGap,
  recoveryWindow,
  secondsShown,
  zoneFor,
} from './charts.js';
import {
  cardiacDrift,
  compactSeries,
  createRestTracker,
  createVariability,
  intensityDistribution,
  parseHeartRate,
  recoveryTimeConstant,
  restTarget,
  trainingBalance,
  trends,
} from './metrics.js';

const monitor = document.getElementById('monitor');
const pair = document.getElementById('pair');
const sourcePicker = document.getElementById('source');
const sourceKey = 'pulse:source';
let source = 'fitbit';
const status = document.getElementById('status');
const fullscreen = document.getElementById('fullscreen');
const message = document.getElementById('message');
const output = document.getElementById('bpm');
const graph = document.getElementById('history');
const seconds = () => performance.now() / 1000;
const zones = [
  { name: 'Base', start: 0, color: '#ff4054' },
  { name: 'Zone 1', start: 100, color: '#41c6ff' },
  { name: 'Zone 2', start: 120, color: '#45e7a4' },
  { name: 'Zone 3', start: 140, color: '#ffb73e' },
];
const records = { high: null, low: null };
const draw = createMonitor(zones, records, { sweep: true });
const zoneText = document.getElementById('active-zone');
const ranges = document.getElementById('ranges');
const settings = document.getElementById('zone-settings');
const zoneError = document.getElementById('zone-error');
const zoneKey = 'pulse:zone-starts';
const totals = createSessionTotals(zones);
const profileKey = 'pulse:calorie-profile';
const summaryKey = 'pulse:last-session';
const burn = document.getElementById('burn');
const energy = document.getElementById('kcal');
const calorieSettings = document.getElementById('calorie-settings');
const weight = document.getElementById('weight');
const resting = document.getElementById('resting');
const maximum = document.getElementById('maximum');
const restInput = document.getElementById('rest-target');
const restModeInput = document.getElementById('rest-mode');
const restCapInput = document.getElementById('rest-cap');
const profileError = document.getElementById('profile-error');
const remember = document.getElementById('remember');
const historyBox = document.getElementById('session-history');
const historyKey = 'pulse:sessions';
const historyLimit = 50;
const record = document.getElementById('record');
let recording = false;
let paused = false;
let recordingStart = 0;
const pause = document.getElementById('pause');
const restBar = document.getElementById('rest');
const setsButton = document.getElementById('sets');
const modeButton = document.getElementById('sets-mode');
const strengthKey = 'pulse:strength';
let strength = false; // Sets mode: auto-detect sets and time the rest
const inStrength = () => strength || rest.sets.length > 0;
const restLabel = document.getElementById('rest-label');
const variability = createVariability();
const rest = createRestTracker(() => restTarget(profile), {
  policy: () => ({
    adaptive: profile?.restMode !== 'fixed',
    fraction: 0.7,
    min: profile?.restMin ?? 60,
    cap: profile?.restCap ?? 150,
  }),
});
const series = []; // one reading per second while recording, for drift
let lastSeriesTime = -Infinity;
let rrSupported = null; // unknown until the first Bluetooth packet
let historyCache = null;
let audio = null;
const insights = document.getElementById('insights');
const panel = document.getElementById('insights-panel');
const recoveryAction = document.getElementById('recovery-action');
const demoProfile = { kg: 70, resting: 65, maximum: 190 };
const demoRecovery = createRecovery(0, 147);
[
  144, 141, 139, 135, 136, 132, 130, 127, 126, 123, 121, 119, 120, 117, 115, 112, 113, 111, 110, 106,
  107, 106, 105, 104,
].forEach((bpm, i) => demoRecovery.add({ time: (i + 1) * 5, bpm }));
let recovery = null;
let previousCheck = null;
let plottedPoint = null;
let profile = null;
let lastUpdate = -Infinity;
let timerFields = [];

// Five columns of dots, with a rounded corner on the wide strokes.
const glyphs = {
  0: ['01110', '10001', '10001', '10001', '10001', '10001', '01110'],
  1: ['00100', '01100', '00100', '00100', '00100', '00100', '01110'],
  2: ['01110', '10001', '00001', '00010', '00100', '01000', '11111'],
  3: ['11110', '00001', '00001', '01110', '00001', '00001', '11110'],
  4: ['00010', '00110', '01010', '10010', '11111', '00010', '00010'],
  5: ['11111', '10000', '10000', '11110', '00001', '10001', '01110'],
  6: ['01110', '10000', '10000', '11110', '10001', '10001', '01110'],
  7: ['11111', '00001', '00010', '00100', '01000', '01000', '01000'],
  8: ['01110', '10001', '10001', '01110', '10001', '10001', '01110'],
  9: ['01110', '10001', '10001', '01111', '00001', '00001', '01110'],
  '-': ['00000', '00000', '00000', '01110', '00000', '00000', '00000'],
};

function digit(character) {
  const grid = document.createElement('span');
  grid.className = 'digit';
  grid.setAttribute('aria-hidden', 'true');
  for (const value of glyphs[character].join('')) {
    grid.append(document.createElement(value === '1' ? 'i' : 'span'));
  }
  return grid;
}

const preview = [
  98, 96, 94, 95, 92, 89, 91, 94, 97, 99, 104, 108, 107, 109, 113, 116, 118, 121, 120, 123, 126, 127,
  125, 126, 124, 124, 126, 130, 132, 134, 137, 141, 143, 142, 144, 147, 146, 144, 143, 139, 137, 136,
  130, 127, 126, 122, 120, 118, 115, 114, 116, 115, 113, 110, 111, 109, 108, 105, 104, 106, 108, 109,
  111, 114, 115, 113, 110, 107, 103, 100, 98, 96, 96, 97, 98,
];
let state = 'preview';
let bpm;
let session;
let messageTimer;
const samples = [];
const previewStart = seconds();
let nextPreview = 0;

function loadLocal(key) {
  try {
    return JSON.parse(localStorage.getItem(key));
  } catch {
    return null;
  }
}

function validStarts(starts) {
  return (
    Array.isArray(starts) &&
    starts.length === zones.length - 1 &&
    starts.every((start, i) => Number.isInteger(start) && start <= 999 && start > (starts[i - 1] ?? 0))
  );
}

function setStarts(starts) {
  if (!validStarts(starts)) return false;
  starts.forEach((start, i) => {
    zones[i + 1].start = start;
  });
  return true;
}

function rangeLabel(starts, i) {
  if (!i) return '<' + starts[0];
  return starts[i] ? starts[i - 1] + '–' + (starts[i] - 1) : starts[i - 1] + '+';
}

function renderTotals(now) {
  lastUpdate = now;
  const demo = state === 'preview' && !profile;
  const inputs = demo ? demoProfile : profile;
  const metrics = totals.read(now, inputs);
  const { times, kcal } = metrics;
  timerFields.forEach((field, i) => {
    const label = formatDuration(times[i]);
    if (field.textContent === label) return;
    field.textContent = label;
    field.dateTime = 'PT' + Math.floor(times[i] + 1e-8) + 'S';
  });
  const value = kcal === null ? 'Set up calories' : 'Est. ' + Math.round(kcal) + ' kcal';
  if (energy.textContent !== value) energy.textContent = value;
  const title = demo
    ? 'Preview estimate · Set up your live calories'
    : kcal !== null
    ? 'Estimated session calories including rest · Edit your details'
    : 'Enter your weight and resting heart rate to estimate calories';
  if (burn.title !== title) burn.title = title;
  renderRest(now);
  renderInsights(now, metrics, inputs);
}

function changeLabel(drop) {
  if (drop === null) return 'No data';
  return (drop > 0 ? '↓ ' : drop < 0 ? '↑ ' : '') + Math.abs(drop) + ' bpm';
}

function updateText(id, value) {
  const field = document.getElementById(id);
  if (field.textContent !== value) field.textContent = value;
}

function canStartRecovery(now) {
  return state === 'live' && bpm && now - samples.at(-1).time <= recoveryWindow;
}

// One model feeds both the web dialog and the native sheet in the iOS app.
function insightsModel(now, metrics, inputs) {
  const previewing = state === 'preview';
  const check = previewing ? demoRecovery : recovery;
  const result = check?.read(previewing ? 120 : now);
  const running = Boolean(result?.remaining);
  const countdown = running ? formatDuration(result.remaining) : '';
  let note = '';
  if (previewing && !profile) note = 'Example profile · 65 resting BPM and 190 max BPM';
  else if (!inputs?.maximum)
    note = inputs?.resting
      ? 'Add your maximum BPM to see training load and live effort.'
      : 'Add maximum BPM for load. Live effort also needs resting BPM.';
  else if (!inputs.resting) note = 'Add your resting BPM to see live effort.';
  else if (records.high?.bpm > inputs.maximum)
    note = 'A reading exceeded your maximum. Check your profile and the sensor fit.';
  const ready = canStartRecovery(now);
  let help;
  if (previewing)
    help = 'When connected, select Start recovery here or press R as you finish exercising.';
  else if (running)
    help = bpm
      ? 'Current heart rate · ' + bpm + ' bpm. You can close this panel while the timer runs.'
      : 'Waiting for signal. The clock continues. Missed checkpoints show “No data”.';
  else if (check)
    help = 'Arrows show the change from your finish BPM. Compare similar workouts and cooldowns.';
  else if (!ready) help = 'A fresh heart rate reading is needed to start recovery.';
  else
    help =
      'Start as you finish exercising, or press R. Stay connected for two minutes and use a consistent cooldown.';
  return {
    state: status.textContent,
    previewing,
    recording,
    tracked: formatDuration(metrics.tracked),
    average: metrics.average,
    effort: effortPercent(bpm, inputs),
    load: metrics.load === null ? null : Number(metrics.load.toFixed(1)),
    kcal: metrics.kcal === null ? null : Math.round(metrics.kcal),
    profileSummary: profile?.maximum ? profile.maximum + ' max BPM' : 'Set up',
    note,
    running,
    countdown,
    recovery: {
      status: previewing ? 'Example' : running ? countdown + ' left' : check ? 'Finished' : '2 min',
      help,
      actionLabel: running ? 'Cancel check' : check ? 'Start another check' : 'Start recovery',
      actionEnabled: running || ready,
      actionVisible: !previewing,
      hasData: Boolean(check),
      finish: check ? check.points[0].bpm : null,
      afterOne: check ? (result.elapsed < 60 ? '—' : changeLabel(result.changes[0])) : '',
      afterTwo: check ? (result.elapsed < 120 ? '—' : changeLabel(result.changes[1])) : '',
      points: check ? check.points : [],
    },
    session: sessionButtonModel(),
    analysis: analysisModel(now, check),
  };
}

// Set detection, variability, drift and the history-wide training picture.
function analysisModel(now, check) {
  const connected = state === 'live' || state === 'waiting';
  const restState = rest.read(now);
  const saved = history();
  return {
    rr: source === 'watch' && connected ? false : rrSupported,
    rrSource: source,
    hrv: variability.read(),
    strength: inStrength(),
    drift: inStrength() ? null : cardiacDrift(series),
    sets: rest.summary(),
    rest: strength && connected && restState.state !== 'idle' ? restState : null,
    tau: check ? recoveryTimeConstant(check.points) : null,
    balance: trainingBalance(saved),
    mix: intensityDistribution(saved),
    trends: trends(saved),
  };
}

function restText(info) {
  const target = info.target + ' bpm';
  if (info.state === 'working')
    return 'Set ' + info.set + ' · ' + formatDuration(info.setElapsed) + (info.peak ? ' · ' + info.peak + ' bpm' : '');
  if (info.state === 'resting')
    return 'Rest ' + formatDuration(info.restElapsed) + ' · ' + (bpm ?? '—') + ' → ' + target;
  if (info.state === 'ready') return 'Ready for set ' + (info.set + 1) + ' · ' + formatDuration(info.restElapsed);
  return '';
}

function shortClock(seconds) {
  const whole = Math.max(0, Math.floor(seconds));
  return Math.floor(whole / 60) + ':' + String(whole % 60).padStart(2, '0');
}

// A small ring beside the set buttons: red while a set runs, amber filling as
// heart rate falls to the rest target, green with a tick when ready.
function renderRest(now) {
  const info = rest.read(now);
  const connected = state === 'live' || state === 'waiting';
  const show = strength && connected && info.state !== 'idle';
  restBar.hidden = !show;
  if (!show) return;
  restBar.dataset.state = info.state;
  restBar.title = restText(info);
  const fraction = restProgress(info);
  let label = '';
  if (info.state === 'working') label = 'Set ' + info.set;
  else if (info.state === 'resting') label = 'Rest ' + shortClock(info.restElapsed);
  else label = 'Ready';
  if (restLabel.textContent !== label) restLabel.textContent = label;
  restBar.style.setProperty('--progress', fraction.toFixed(3));
}

// How far heart rate has come down from the set's peak towards the target.
function restProgress(info) {
  if (info.state !== 'resting') return 1;
  if (!info.peak || !bpm) return 0;
  return Math.min(1, Math.max(0, (info.peak - bpm) / Math.max(1, info.peak - info.target)));
}

function readyCue() {
  if (nativeLive) {
    // The app vibrates and plays the chime itself, including from the Lock Screen.
    nativeLive.post({ type: 'haptic', kind: 'ready' });
    return;
  }
  if (!audio) return;
  try {
    const oscillator = audio.createOscillator();
    const gain = audio.createGain();
    oscillator.frequency.value = 880;
    gain.gain.value = 0.0001;
    oscillator.connect(gain).connect(audio.destination);
    const at = audio.currentTime;
    gain.gain.exponentialRampToValueAtTime(0.18, at + 0.01);
    gain.gain.exponentialRampToValueAtTime(0.0001, at + 0.28);
    oscillator.start(at);
    oscillator.stop(at + 0.3);
  } catch {
    // Audio is a convenience only.
  }
}

function renderInsights(now, metrics, inputs) {
  // The header label needs only the recovery countdown; the full model, with
  // its history-wide analysis, is built only while a panel is showing.
  const previewing = state === 'preview';
  const result = (previewing ? demoRecovery : recovery)?.read(previewing ? 120 : now);
  const running = Boolean(result?.remaining);
  insights.toggleAttribute('data-running', running);
  updateText('insights-label', running ? formatDuration(result.remaining) : 'Insights');
  if (!nativeInsights?.open && !panel.open) return;
  const model = insightsModel(now, metrics, inputs);
  if (nativeInsights?.open) {
    if (now - lastInsightsPost < 0.25) return;
    lastInsightsPost = now;
    const latest = model.recovery.points.at(-1) ?? null;
    if (latest === lastPointsSent) delete model.recovery.points;
    else lastPointsSent = latest;
    nativeInsights.post({ type: 'update', model });
    return;
  }
  if (!panel.open) return;

  updateText('insights-state', model.state);
  updateText('tracked', model.tracked);
  updateText('session-average', String(model.average ?? '—'));
  updateText('load', model.load === null ? '—' : model.load.toFixed(1));
  updateText('effort', String(model.effort ?? '—'));
  updateText('profile-summary', model.profileSummary);
  updateText('insights-note', model.note);
  document.getElementById('insights-note').hidden = !model.note;

  const { recovery: check } = model;
  document.getElementById('recovery-data').hidden = !check.hasData;
  if (check.hasData) {
    if (plottedPoint !== check.points.at(-1)) {
      drawRecovery(check.points);
      plottedPoint = check.points.at(-1);
    }
    updateText('finish-rate', check.finish + ' bpm');
    updateText('after-one', check.afterOne);
    updateText('after-two', check.afterTwo);
  }
  renderAnalysis(model.analysis);
  updateText('recovery-status', check.status);
  recoveryAction.hidden = !check.actionVisible;
  recoveryAction.disabled = !check.actionEnabled;
  updateText('recovery-action', check.actionLabel);
  updateText('recovery-help', check.help);
}

function renderAnalysis(analysis) {
  const { sets, drift, tau, hrv, balance, mix, trends: trend } = analysis;
  updateText(
    'sets-summary',
    !analysis.strength
      ? 'Off · turn on Sets for a strength session'
      : sets.count
      ? sets.count + ' · peak ' + sets.averagePeak + ' · rest ' + (sets.averageRest === null ? '—' : formatDuration(sets.averageRest))
      : 'Waiting for the first set'
  );
  updateText('set-highlights', setHighlights(sets));
  updateText('drift', drift ? (drift.percent > 0 ? '+' : '') + drift.percent + '% over ' + drift.minutes + ' min' : analysis.strength ? 'Cardio sessions only' : '—');
  updateText('tau', tau ? tau + ' s' : '—');
  let beat = 'Not provided by this source';
  if (analysis.rr === null) beat = 'Waiting for the first reading';
  else if (analysis.rr) beat = hrv.rmssd !== null ? 'RMSSD ' + hrv.rmssd + ' ms' : 'Beat intervals received · collecting';
  updateText('hrv', beat);
  updateText(
    'balance',
    balance ? balance.status + (balance.ratio !== null ? ' · ratio ' + balance.ratio.toFixed(2) : '') : '—'
  );
  updateText('balance-detail', balance ? 'This week ' + balance.acute + ' · 4-week average ' + balance.chronic + ' ' + balance.unit : '');
  for (const key of ['low', 'moderate', 'high']) {
    const bar = document.getElementById('mix-' + key);
    bar.style.width = (mix ? mix[key] : 0) + '%';
    updateText('mix-' + key + '-value', mix ? mix[key] + '%' : '—');
  }
  updateText(
    'trends',
    trend.sessions
      ? trend.sessions + ' sessions · max seen ' + (trend.maxSeen ?? '—') + ' bpm' + (trend.averageTau ? ' · recovery ' + trend.averageTau + ' s' : '') + (trend.averageDrift !== null ? ' · drift ' + trend.averageDrift + '%' : '')
      : 'No sessions in the last 30 days'
  );
}

function setHighlights(sets) {
  if (!sets?.count) return '';
  const parts = [];
  if (sets.highest) parts.push('Highest set ' + sets.highest.set + ' at ' + sets.highest.peak + ' bpm');
  if (sets.quickest) parts.push('quickest recovery set ' + sets.quickest.set + ' in ' + formatDuration(sets.quickest.seconds));
  if (sets.recoveryDrift?.percent !== null && sets.recoveryDrift)
    parts.push('recovery ' + (sets.recoveryDrift.percent > 0 ? 'slowed ' : 'quickened ') + Math.abs(sets.recoveryDrift.percent) + '% from set 1 to ' + sets.count);
  return parts.join(' · ');
}

function openInsights() {
  if (nativeInsights) {
    const now = seconds();
    const demo = state === 'preview' && !profile;
    nativeInsights.open = true;
    lastPointsSent = null;
    lastInsightsPost = now;
    nativeInsights.post({
      type: 'open',
      model: insightsModel(now, totals.read(now, demo ? demoProfile : profile), demo ? demoProfile : profile),
      history: historyForNative(),
    });
    return;
  }
  if (!panel.open) panel.showModal();
  renderTotals(seconds());
}

function startRecovery() {
  const now = seconds();
  if (!canStartRecovery(now) || recovery?.read(now).remaining) {
    openInsights();
    return;
  }
  previousCheck = recovery;
  recovery = createRecovery(now, bpm);
  openInsights();
}

function toggleRecovery() {
  if (recovery?.read(seconds()).remaining) {
    recovery = previousCheck;
    previousCheck = null;
    renderTotals(seconds());
  } else startRecovery();
}

insights.addEventListener('click', openInsights);
document.getElementById('close-insights').addEventListener('click', () => panel.close());
recoveryAction.addEventListener('click', toggleRecovery);

// Native wrapper only: the iOS app injects window.pulseInsights before this module runs.
const nativeInsights = window.pulseInsights ?? null;
let lastInsightsPost = -Infinity;
let lastPointsSent = null;
nativeInsights?.addEventListener('action', (event) => {
  switch (event.detail) {
    case 'closed':
      nativeInsights.open = false;
      break;
    case 'recovery':
      toggleRecovery();
      break;
    case 'session':
      toggleRecording();
      break;
    case 'pause':
      togglePause();
      break;
    case 'set':
      toggleSet();
      break;
    case 'strength':
      setStrength(!strength);
      break;
    case 'profile':
      nativeInsights.open = false;
      editProfile(false);
      break;
    case 'clearHistory':
      clearHistory();
      break;
    default:
      break;
  }
});

// ---- Sessions: recording starts and ends explicitly while connected ----
function sessionButtonModel() {
  const connected = state === 'live' || state === 'waiting';
  return {
    visible: connected,
    recording,
    paused,
    label: recording ? 'End session' : 'Start session',
    pauseLabel: paused ? 'Resume' : 'Pause',
    strength,
    setActive: rest.read(seconds()).state === 'working',
    setLabel: rest.read(seconds()).state === 'working' ? 'End set' : 'Start set',
  };
}

// Sets mode: sets are detected from the heart rate, and the rest timer runs
// between them. Off by default so walks and runs are never split into
// efforts. The last choice is remembered.
function setStrength(on) {
  strength = Boolean(on);
  rest.clear();
  try {
    localStorage.setItem(strengthKey, strength ? '1' : '0');
  } catch {
    // Preference lasts until reload.
  }
  renderSessionButton();
  renderTotals(seconds());
  postLive(seconds(), true);
}
modeButton.addEventListener('click', () => setStrength(!strength));

// Manual override: start the next set before the rise is detected, or end
// the current one early.
function toggleSet() {
  const now = seconds();
  if (!strength || !(state === 'live' || state === 'waiting')) return;
  if (rest.read(now).state === 'working') rest.endSet(now);
  else rest.beginSet(now);
  if (rest.takeReady()) readyCue();
  renderSessionButton();
  renderTotals(now);
  postLive(now, true);
}
setsButton.addEventListener('click', toggleSet);

function renderSessionButton() {
  const model = sessionButtonModel();
  record.hidden = !model.visible;
  record.toggleAttribute('data-recording', model.recording);
  record.querySelector('span').textContent = model.label;
  pause.hidden = !(model.visible && model.recording);
  pause.querySelector('span').textContent = model.pauseLabel;
  pause.toggleAttribute('data-paused', model.paused);
  modeButton.hidden = !model.visible;
  modeButton.setAttribute('aria-pressed', String(model.strength));
  setsButton.hidden = !(model.visible && model.strength);
  setsButton.toggleAttribute('data-active', model.setActive);
  setsButton.querySelector('span').textContent = model.setLabel;
}

function pauseRecording() {
  if (!recording || paused) return;
  const now = seconds();
  totals.pause(now);
  paused = true;
  renderSessionButton();
  renderTotals(now);
  postLive(now, true);
}

function resumeRecording() {
  if (!recording || !paused) return;
  paused = false;
  renderSessionButton();
  renderTotals(seconds());
  postLive(seconds(), true);
}

function togglePause() {
  if (paused) resumeRecording();
  else pauseRecording();
}
pause.addEventListener('click', togglePause);

// ---- Live snapshot for the native app: screen wake lock and the Live Activity ----
const nativeLive = window.pulseLive ?? null;
let lastLivePost = -Infinity;
// One BPM per second for the last minute, 0 where there was no reading, plus
// the beat count at the newest entry: the Lock Screen and StandBy trace is
// redrawn from these with every update so its sweep stays aligned.
const traceSeconds = 60;
const liveTrace = [];
let liveBeats = 0;
let liveTick = 0;
let lastTracePush = -Infinity;
function pushLiveTrace(now) {
  if (now - lastTracePush < 1) return;
  lastTracePush = now;
  const value = state === 'live' && bpm ? Math.round(bpm) : 0;
  liveTrace.push(value);
  if (liveTrace.length > traceSeconds) liveTrace.shift();
  liveBeats += value / 60;
  liveTick += 1;
}
function postLive(now, force = false) {
  if (!nativeLive) return;
  pushLiveTrace(now);
  if (!force && now - lastLivePost < 1) return;
  lastLivePost = now;
  const connected = state === 'live' || state === 'waiting' || state === 'pairing';
  const metrics = totals.read(now, profile);
  const zone = bpm ? zoneFor(bpm, zones) : null;
  nativeLive.post({
    type: 'live',
    source,
    bpm: state === 'live' ? bpm : null,
    state: status.textContent,
    connected,
    zoneName: zone?.start ? zone.name : '',
    zoneColor: zone?.color ?? zones[0].color,
    zones: zones.map((item, i) => ({
      name: item.name,
      color: item.color,
      range: rangeLabel(
        zones.slice(1).map((entry) => entry.start),
        i
      ),
      seconds: metrics.times[i],
    })),
    recording,
    paused,
    tracked: metrics.tracked,
    kcal: metrics.kcal,
    rest: restForLive(now),
    strength,
    maximum: profile?.maximum ?? null,
    restMode: profile?.restMode ?? 'adaptive',
    restCap: profile?.restCap ?? 150,
    restTarget: restTarget(profile),
    trace: liveTrace.slice(),
    beats: Math.round(liveBeats * 1000) / 1000,
    tick: liveTick,
    history: liveHistory(now),
  });
}

// The session so far as at most 120 points for the widget's trend graph.
function liveHistory(now) {
  if (!recording || !series.length) return null;
  const span = Math.max(60, now - recordingStart);
  const step = Math.max(2, Math.ceil(span / 120));
  return { span: Math.round(span), points: compactSeries(series, recordingStart, step, 6, 120) };
}

function restForLive(now) {
  const info = rest.read(now);
  if (!strength || !(state === 'live' || state === 'waiting') || info.state === 'idle') return null;
  return {
    state: info.state,
    set: info.set,
    peak: info.peak,
    target: info.target,
    elapsed: info.restElapsed === null ? null : Math.round(info.restElapsed),
    progress: Math.round(restProgress(info) * 100) / 100,
  };
}

function startRecording() {
  if (recording || !sessionButtonModel().visible) return;
  const now = seconds();
  totals.reset();
  resetRecords();
  rest.reset();
  series.length = 0;
  lastSeriesTime = -Infinity;
  recording = true;
  paused = false;
  recordingStart = now;
  renderSessionButton();
  renderTotals(now);
  postLive(now, true);
}

function endRecording(now = seconds()) {
  if (!recording) return;
  totals.pause(now);
  saveSession(now);
  recording = false;
  paused = false;
  renderSessionButton();
  renderTotals(now);
  postLive(now, true);
}

function toggleRecording() {
  if (recording) endRecording();
  else startRecording();
}
record.addEventListener('click', toggleRecording);

// ---- History: completed sessions stay in this browser ----
function validSummary(saved) {
  return (
    validStarts(saved?.starts) &&
    Number.isFinite(saved.ended) &&
    Array.isArray(saved.times) &&
    saved.times.length === zones.length &&
    saved.times.every((time) => Number.isFinite(time) && time >= 0)
  );
}

function loadHistory() {
  let list = loadLocal(historyKey);
  if (!Array.isArray(list)) list = [];
  // Earlier versions kept a single summary under another key.
  const legacy = loadLocal(summaryKey);
  if (legacy) {
    list.unshift(legacy);
    try {
      localStorage.removeItem(summaryKey);
      localStorage.setItem(historyKey, JSON.stringify(list));
    } catch {
      // The legacy entry still shows for this page load.
    }
  }
  return list.filter(validSummary).slice(0, historyLimit);
}

function storeHistory(list) {
  historyCache = null;
  try {
    localStorage.setItem(historyKey, JSON.stringify(list));
    return true;
  } catch {
    return false;
  }
}

function history() {
  historyCache ??= loadHistory();
  return historyCache;
}

function saveSession(now) {
  const { times, kcal, average, load, tracked } = totals.read(now, profile);
  if (!times.some((time) => time > 0)) return;
  const result = recovery?.read(now);
  const changes = result?.elapsed >= 60 ? result.changes : previousCheck?.read(now).changes;
  const summary = {
    ended: Date.now(),
    started: Date.now() - Math.round((now - recordingStart) * 1000),
    source,
    starts: zones.slice(1).map((zone) => zone.start),
    times,
    tracked,
    kcal,
    average,
    load,
    changes,
    high: records.high?.bpm ?? null,
    low: records.low?.bpm ?? null,
    mode: inStrength() ? 'strength' : 'cardio',
    drift: inStrength() ? null : cardiacDrift(series)?.percent ?? null,
    sets: inStrength()
      ? {
          ...rest.summary(),
          peaks: undefined,
          list: rest
            .summary()
            .list.slice(0, 80)
            .map((entry) => ({ ...entry, start: undefined, at: Math.round(entry.start - recordingStart) })),
        }
      : null,
    series: compactSeries(series, recordingStart),
    recovery: (result?.elapsed >= 60 ? recovery : previousCheck)?.points.map((point) => [
      Math.round(point.elapsed),
      point.bpm,
    ]) ?? null,
    tau: recoveryTimeConstant((result?.elapsed >= 60 ? recovery : previousCheck)?.points),
    rmssd: variability.read().rmssd,
    rr: rrSupported,
  };
  const list = [summary, ...history()].slice(0, historyLimit);
  if (!storeHistory(list)) notify('Session totals are available here until you reconnect or reload.');
  nativeInsights?.post({ type: 'history', history: historyForNative() });
}

function clearHistory() {
  historyCache = null;
  try {
    localStorage.removeItem(historyKey);
    localStorage.removeItem(summaryKey);
    historyBox.hidden = true;
  } catch {
    settings.close();
    notify('The browser could not clear the session history.');
  }
  nativeInsights?.post({ type: 'history', history: historyForNative() });
}

function sessionZones(saved) {
  return zones.map((zone, i) => ({
    name: zone.name,
    range: rangeLabel(saved.starts, i) + ' BPM',
    color: zone.color,
    seconds: saved.times[i],
  }));
}

function historyForNative() {
  return history().map((saved) => ({
    ended: saved.ended,
    started: Number.isFinite(saved.started) ? saved.started : null,
    source: saved.source ?? null,
    tracked: Number.isFinite(saved.tracked)
      ? saved.tracked
      : saved.times.reduce((sum, time) => sum + time, 0),
    average: Number.isFinite(saved.average) ? saved.average : null,
    kcal: Number.isFinite(saved.kcal) ? saved.kcal : null,
    load: Number.isFinite(saved.load) ? saved.load : null,
    changes: [0, 1].map((i) => (Number.isFinite(saved.changes?.[i]) ? saved.changes[i] : null)),
    high: Number.isFinite(saved.high) ? saved.high : null,
    low: Number.isFinite(saved.low) ? saved.low : null,
    mode: saved.mode ?? null,
    starts: saved.starts,
    series: Array.isArray(saved.series) ? saved.series : null,
    recovery: Array.isArray(saved.recovery) ? saved.recovery : null,
    drift: Number.isFinite(saved.drift) ? saved.drift : null,
    sets: saved.sets?.count ? saved.sets : null,
    tau: Number.isFinite(saved.tau) ? saved.tau : null,
    rmssd: Number.isFinite(saved.rmssd) ? saved.rmssd : null,
    zones: sessionZones(saved),
  }));
}

function formatEnded(ended) {
  return new Date(ended).toLocaleString(undefined, {
    day: 'numeric',
    month: 'short',
    hour: 'numeric',
    minute: '2-digit',
  });
}

function showHistory() {
  const list = history();
  historyBox.open = false;
  historyBox.hidden = !list.length;
  document.getElementById('history-count').textContent = list.length ? String(list.length) : '';
  const container = document.getElementById('history-list');
  container.replaceChildren(
    ...list.map((saved) => {
      const item = document.createElement('li');
      const entry = document.createElement('details');
      const heading = document.createElement('summary');
      const when = document.createElement('span');
      when.textContent = formatEnded(saved.ended);
      const brief = document.createElement('small');
      const tracked = Number.isFinite(saved.tracked)
        ? saved.tracked
        : saved.times.reduce((sum, time) => sum + time, 0);
      brief.textContent =
        formatDuration(tracked) +
        (Number.isFinite(saved.average) ? ' · ' + saved.average + ' bpm avg' : '') +
        (Number.isFinite(saved.kcal) ? ' · ' + Math.round(saved.kcal) + ' kcal' : '');
      heading.append(when, brief);
      const totalsList = document.createElement('dl');
      function row(name, value) {
        const label = document.createElement('dt');
        const result = document.createElement('dd');
        label.textContent = name;
        result.textContent = value;
        totalsList.append(label, result);
      }
      sessionZones(saved).forEach((zone) =>
        row(zone.name + ' · ' + zone.range, formatDuration(zone.seconds))
      );
      if (Number.isFinite(saved.high) && Number.isFinite(saved.low))
        row('High · Low', saved.high + ' · ' + saved.low + ' bpm');
      if (Number.isFinite(saved.load)) row('Training load', saved.load.toFixed(1) + ' pts');
      if (saved.sets?.count) {
        row('Sets', saved.sets.count + ' · peak ' + saved.sets.averagePeak + ' · rest ' + (Number.isFinite(saved.sets.averageRest) ? formatDuration(saved.sets.averageRest) : '—'));
        if (saved.sets.highest) row('Highest set', 'Set ' + saved.sets.highest.set + ' · ' + saved.sets.highest.peak + ' bpm');
        if (saved.sets.quickest) row('Quickest recovery', 'Set ' + saved.sets.quickest.set + ' · ' + formatDuration(saved.sets.quickest.seconds));
        if (saved.sets.recoveryDrift?.percent !== null && saved.sets.recoveryDrift)
          row('Recovery drift', (saved.sets.recoveryDrift.percent > 0 ? '+' : '') + saved.sets.recoveryDrift.percent + '% · ' + formatDuration(saved.sets.recoveryDrift.first) + ' → ' + formatDuration(saved.sets.recoveryDrift.last));
        for (const entry of saved.sets.list ?? [])
          row('Set ' + entry.set, formatDuration(entry.duration) + ' · peak ' + entry.peak + (entry.toTarget === null ? '' : ' · ready in ' + formatDuration(entry.toTarget)) + (entry.rest === null ? '' : ' · rest ' + formatDuration(entry.rest)));
      }
      if (Number.isFinite(saved.drift)) row('Cardiac drift', (saved.drift > 0 ? '+' : '') + saved.drift + '%');
      if (Number.isFinite(saved.tau)) row('Recovery constant', saved.tau + ' s');
      if (Number.isFinite(saved.rmssd)) row('HRV (RMSSD)', saved.rmssd + ' ms');
      for (const i of [0, 1]) {
        if (Number.isFinite(saved.changes?.[i]))
          row('Recovery · ' + (i + 1) + ' min', changeLabel(saved.changes[i]));
      }
      if (saved.mode) row('Mode', saved.mode === 'strength' ? 'Strength' : 'Cardio');
      const link = document.createElement('a');
      link.href = '/report.html?ended=' + saved.ended;
      link.target = '_blank';
      link.rel = 'noreferrer';
      link.className = 'report-link';
      link.textContent = 'Open report';
      const reportRow = document.createElement('dt');
      reportRow.append(link);
      totalsList.append(reportRow, document.createElement('dd'));
      if (saved.source) row('Source', saved.source === 'watch' ? 'Apple Watch' : 'Fitbit Air');
      entry.append(heading, totalsList);
      item.append(entry);
      return item;
    })
  );
}

document.getElementById('clear-history').addEventListener('click', clearHistory);

// Native wrapper only: the iOS app injects window.pulseSettings before this module runs.
const nativeSettings = window.pulseSettings ?? null;

function editProfile(requireCalories) {
  if (nativeSettings) {
    nativeSettings.post({
      type: 'profile',
      profile: {
        kg: profile?.kg ?? null,
        resting: profile?.resting ?? null,
        maximum: profile?.maximum ?? null,
        restTarget: profile?.restTarget ?? null,
        restDefault: restTarget({ resting: profile?.resting, maximum: profile?.maximum }),
        restMode: profile?.restMode ?? 'adaptive',
        restCap: profile?.restCap ?? 150,
        remember: Boolean(profile && loadLocal(profileKey)),
        requireCalories,
        hasProfile: Boolean(profile),
        demoHint: state === 'preview' && !profile,
      },
    });
    return;
  }
  weight.value = profile?.kg ?? '';
  resting.value = profile?.resting ?? '';
  maximum.value = profile?.maximum ?? '';
  restInput.value = profile?.restTarget ?? '';
  restModeInput.value = profile?.restMode ?? 'adaptive';
  restCapInput.value = profile?.restCap ?? 150;
  weight.required = resting.required = requireCalories;
  profileError.hidden = true;
  remember.checked = Boolean(profile && loadLocal(profileKey));
  document.getElementById('demo-profile').hidden = state !== 'preview' || Boolean(profile);
  document.getElementById('clear-profile').hidden = !profile;
  calorieSettings.showModal();
  if (!requireCalories) maximum.focus();
}
burn.addEventListener('click', () => editProfile(true));
document.getElementById('edit-metrics').addEventListener('click', () => editProfile(false));

function validProfile(inputs) {
  if (!inputs || !(inputs.kg || inputs.resting || inputs.maximum || inputs.restTarget)) return false;
  const rateValid = (rate) => rate == null || (Number.isInteger(rate) && rate >= 1 && rate <= 300);
  return (
    (inputs.kg == null || (Number.isFinite(inputs.kg) && inputs.kg >= 1 && inputs.kg <= 999)) &&
    rateValid(inputs.resting) &&
    rateValid(inputs.maximum) &&
    rateValid(inputs.restTarget) &&
    (inputs.restMode == null || inputs.restMode === 'adaptive' || inputs.restMode === 'fixed') &&
    (inputs.restCap == null || (Number.isInteger(inputs.restCap) && inputs.restCap >= 30 && inputs.restCap <= 600)) &&
    (!inputs.resting || !inputs.maximum || inputs.resting < inputs.maximum)
  );
}

function applyProfile(next) {
  profile = next;
  calorieSettings.close();
  try {
    if (profile && remember.checked) localStorage.setItem(profileKey, JSON.stringify(profile));
    else localStorage.removeItem(profileKey);
  } catch {
    notify('The browser could not update your saved calorie settings.');
  }
  renderTotals(seconds());
}

document.getElementById('cancel-profile').addEventListener('click', () => calorieSettings.close());
document.getElementById('clear-profile').addEventListener('click', () => applyProfile(null));
function profileError_(inputs) {
  if (validProfile(inputs)) return '';
  return inputs.maximum ? 'Maximum BPM must exceed resting BPM.' : 'Enter at least one value.';
}

document.getElementById('calorie-form').addEventListener('submit', (event) => {
  event.preventDefault();
  const inputs = {
    kg: weight.valueAsNumber || null,
    resting: resting.valueAsNumber || null,
    maximum: maximum.valueAsNumber || null,
    restTarget: restInput.valueAsNumber || null,
    restMode: restModeInput.value === 'fixed' ? 'fixed' : 'adaptive',
    restCap: restCapInput.valueAsNumber || 150,
  };
  const error = profileError_(inputs);
  if (error) {
    profileError.textContent = error;
    profileError.hidden = false;
    return;
  }
  applyProfile(inputs);
});

if (nativeSettings) {
  nativeSettings.handlers.saveProfile = (values) => {
    const inputs = {
      kg: Number.isFinite(values?.kg) ? values.kg : null,
      resting: Number.isFinite(values?.resting) ? values.resting : null,
      maximum: Number.isFinite(values?.maximum) ? values.maximum : null,
      restTarget: Number.isFinite(values?.restTarget) ? values.restTarget : null,
      restMode: values?.restMode === 'fixed' ? 'fixed' : 'adaptive',
      restCap: Number.isFinite(values?.restCap) ? values.restCap : 150,
    };
    const error = profileError_(inputs);
    if (error) return error;
    remember.checked = Boolean(values.remember);
    applyProfile(inputs);
    return '';
  };
  nativeSettings.handlers.clearProfile = () => {
    applyProfile(null);
    return '';
  };
  nativeSettings.handlers.saveZones = (starts) => saveZones(starts);
  // Partial update from the native coach: merge into the current profile, keep the rest.
  nativeSettings.handlers.updateProfile = (values) => {
    const inputs = {
      kg: profile?.kg ?? null,
      resting: profile?.resting ?? null,
      maximum: profile?.maximum ?? null,
      restTarget: profile?.restTarget ?? null,
      restMode: profile?.restMode ?? 'adaptive',
      restCap: profile?.restCap ?? 150,
    };
    for (const key of ['kg', 'resting', 'maximum', 'restTarget', 'restCap']) {
      if (Number.isFinite(values?.[key])) inputs[key] = values[key];
    }
    if (values?.restMode === 'fixed' || values?.restMode === 'adaptive') inputs.restMode = values.restMode;
    const error = profileError_(inputs);
    if (error) return error;
    remember.checked = true;
    applyProfile(inputs);
    return '';
  };
}

function coloredItem(tag, zone) {
  const item = document.createElement(tag);
  item.style.setProperty('--color', zone.color);
  const swatch = document.createElement('i');
  swatch.className = 'swatch';
  item.append(swatch, zone.name);
  return item;
}

function renderLegend() {
  const starts = zones.slice(1).map((zone) => zone.start);
  ranges.replaceChildren(
    ...zones.map((zone, i) => {
      const item = coloredItem('span', zone);
      item.className = 'range';
      const range = document.createElement('small');
      range.textContent = rangeLabel(starts, i);
      const duration = document.createElement('time');
      duration.title = 'Session time in ' + zone.name;
      item.append(range, duration);
      return item;
    })
  );
  timerFields = ranges.querySelectorAll('time');
  renderTotals(seconds());
  updateZone();
  renderRecord('high');
  renderRecord('low');
}

function updateZone() {
  const current = bpm ? zoneFor(bpm, zones) : null;
  zoneText.textContent = current?.start ? current.name : '';
  zoneText.style.color = current?.color ?? '';
  zones.forEach((zone, i) => {
    const item = ranges.children[i];
    if (zone === current) item.setAttribute('aria-current', 'true');
    else item.removeAttribute('aria-current');
  });
}

document.getElementById('legend').addEventListener('click', () => {
  if (nativeSettings) {
    nativeSettings.post({ type: 'zones', zones });
    return;
  }
  zoneError.hidden = true;
  showHistory();
  document.getElementById('zone-fields').replaceChildren(
    ...zones.slice(1).map((zone) => {
      const label = coloredItem('label', zone);
      const input = document.createElement('input');
      Object.assign(input, { type: 'number', min: 1, max: 999, required: true, value: zone.start });
      const unit = document.createElement('small');
      unit.textContent = 'BPM';
      label.append(input, unit);
      return label;
    })
  );
  settings.showModal();
});
document.getElementById('cancel').addEventListener('click', () => settings.close());
function saveZones(starts) {
  if (!setStarts(starts)) return 'Each zone must start at a higher BPM than the one before it.';
  renderLegend();
  try {
    localStorage.setItem(zoneKey, JSON.stringify(starts));
  } catch {
    notify('These zone settings will last until you reload this page.');
  }
  return '';
}

document.getElementById('zones').addEventListener('submit', (event) => {
  event.preventDefault();
  const starts = Array.from(settings.querySelectorAll('input'), (input) => input.valueAsNumber);
  const error = saveZones(starts);
  if (error) {
    zoneError.textContent = error;
    zoneError.hidden = false;
    return;
  }
  settings.close();
});

function renderRecord(key) {
  const sample = records[key];
  const field = document.getElementById(key);
  field.textContent = sample?.bpm ?? '—';
  field.parentElement.style.setProperty('--color', sample ? zoneFor(sample.bpm, zones).color : '');
}

function resetRecords() {
  records.high = records.low = null;
  renderRecord('high');
  renderRecord('low');
}
function resetHistory() {
  samples.length = 0;
  resetRecords();
}

// On a tie the marker follows the latest occurrence.
function addSample(sample) {
  samples.push(sample);
  recovery?.add(sample);
  if ((!recording || paused) && state !== 'preview') return;
  totals.add(sample);
  if (!records.high || sample.bpm >= records.high.bpm) {
    records.high = sample;
    renderRecord('high');
  }
  if (!records.low || sample.bpm <= records.low.bpm) {
    records.low = sample;
    renderRecord('low');
  }
}

function displayRate(value) {
  if (value === bpm && output.childElementCount) return;
  bpm = value;
  updateZone();
  const digits = value ? String(value) : '--';
  output.classList.toggle('wide', digits.length >= 3);
  output.replaceChildren(...Array.from(digits, digit));
  const source = state === 'preview' ? 'Preview' : 'Live';
  output.setAttribute(
    'aria-label',
    value ? source + ' · ' + value + ' beats per minute' : 'Waiting for heart rate'
  );
}

function changeState(next) {
  state = next;
  monitor.dataset.state = next;
  status.textContent = {
    idle: 'Not connected',
    preview: 'Preview',
    pairing: 'Connecting',
    waiting: 'Waiting for signal',
    live: 'Live',
    disconnected: 'Disconnected',
  }[state];
  document.title = 'Pulse · ' + status.textContent;
  const active = next === 'live' || next === 'waiting';
  const usingWatch = source === 'watch';
  pair.disabled = next === 'pairing';
  pair.toggleAttribute('data-connected', active);
  pair.querySelector('span').textContent = active
    ? 'Disconnect'
    : next === 'pairing'
    ? 'Connecting…'
    : compactHeader.matches && watch
    ? 'Connect'
    : usingWatch
    ? 'Connect Watch'
    : 'Connect Fitbit';
  pair.title = active
    ? 'Disconnect heart rate'
    : usingWatch
    ? watch?.available === false
      ? 'Install Pulse on your Apple Watch, then connect'
      : 'Start a heart rate session on your Apple Watch'
    : 'Enable Share heart rate in Google Health, then select your Fitbit Air';
  sourcePicker.toggleAttribute('data-locked', active || next === 'pairing');
  for (const input of sourcePicker.querySelectorAll('input')) input.disabled = active || next === 'pairing';
  graph.setAttribute(
    'aria-label',
    (state === 'preview' ? 'Preview' : 'Session') + ' heart rate over the last 60 seconds'
  );
  if (!['live', 'preview'].includes(next)) displayRate(null);
  renderSessionButton();
  renderTotals(seconds());
  postLive(seconds(), true);
}

function notify(text) {
  clearTimeout(messageTimer);
  message.textContent = text;
  message.hidden = !text;
  if (text)
    messageTimer = setTimeout(() => {
      message.hidden = true;
    }, 8000);
}

function trimHistory(now) {
  // Keep the point just before the left edge to clip the curve cleanly.
  while (samples.length > 1 && now - samples[1].time > secondsShown) samples.shift();
  if (samples.length === 1 && now - samples[0].time > secondsShown) samples.pop();
}
// The native app skips the illustrative preview and waits for a connection.
function showIdle() {
  totals.reset();
  resetHistory();
  changeState('idle');
}
function restoreStart(before) {
  if (before === 'preview') showPreview();
  else if (before === 'idle') showIdle();
}
function showPreview() {
  totals.reset();
  resetHistory();
  changeState('preview');
  nextPreview = Math.floor(seconds() - previewStart) - secondsShown;
  updatePreview(seconds());
  renderTotals(seconds());
}
function updatePreview(now) {
  const elapsed = now - previewStart;
  nextPreview = Math.max(nextPreview, Math.floor(elapsed) - secondsShown);
  while (nextPreview <= elapsed) {
    const index = (nextPreview + secondsShown) % preview.length;
    addSample({ time: previewStart + nextPreview, bpm: preview[index] });
    nextPreview++;
  }
  displayRate(samples.at(-1).bpm);
}

function receiveHeart(event) {
  if (event.target !== session?.characteristic) return;
  const packet = parseHeartRate(event.target.value);
  if (!packet) return;
  rrSupported = packet.rrSupported;
  if (packet.rr.length) variability.add(packet.rr, seconds());
  acceptReading(packet.bpm, packet.lostContact);
}

function receiveWatch(event) {
  if (session?.source !== 'watch') return;
  const { bpm: value, contact } = event.detail ?? {};
  acceptReading(Number.isInteger(value) ? value : 0, contact === false);
}

function acceptReading(value, lostContact) {
  if (!value || lostContact) {
    totals.pause(seconds());
    changeState('waiting');
    return;
  }
  const resumed = state !== 'live';
  if (resumed) {
    changeState('live');
    notify('');
  }
  const time = seconds();
  trimHistory(time);
  addSample({ time, bpm: value, breakBefore: resumed });
  if (strength) {
    rest.add({ time, bpm: value, breakBefore: resumed });
    // Cue from the data path so it also fires while the page is in the background.
    if (rest.takeReady()) readyCue();
  }
  if (recording && !paused && time - lastSeriesTime >= 1) {
    series.push({ time, bpm: value });
    if (series.length > 6 * 3600) series.shift();
    lastSeriesTime = time;
  }
  displayRate(value);
  postLive(time);
}

function stopSession() {
  const current = session;
  const now = seconds();
  totals.pause(now);
  if (recording) endRecording(now);
  rest.clear();
  variability.reset();
  rrSupported = null;
  recovery = previousCheck = plottedPoint = null;
  session = undefined;
  if (current?.source === 'watch') {
    watch.removeEventListener('reading', receiveWatch);
    watch.removeEventListener('lost', watchLost);
    watch.stop();
  } else {
    current?.characteristic?.removeEventListener('characteristicvaluechanged', receiveHeart);
    current?.device?.removeEventListener('gattserverdisconnected', connectionLost);
    if (current?.device?.gatt?.connected) current.device.gatt.disconnect();
  }
  resetHistory();
  changeState('disconnected');
}
function connectionLost(event) {
  if (event.target !== session?.device) return;
  stopSession();
  notify('Connection lost. Turn on Share heart rate in Google Health to reconnect.');
}
function watchLost(event) {
  if (session?.source !== 'watch') return;
  stopSession();
  notify(event.detail?.message || 'Your Apple Watch stopped sharing heart rate.');
}

// Native wrapper only: the iOS app injects window.pulseWatch before this module runs.
const watch = window.pulseWatch ?? null;
// With the source picker shown, narrow headers have no room for the source name on the button.
const compactHeader = matchMedia('(max-width: 620px)');
compactHeader.addEventListener('change', () => changeState(state));

function selectSource(next) {
  source = next === 'watch' && watch ? 'watch' : 'fitbit';
  for (const input of sourcePicker.querySelectorAll('input')) input.checked = input.value === source;
  try {
    localStorage.setItem(sourceKey, source);
  } catch {
    // Selection lasts until reload.
  }
  changeState(state);
}

async function connectFitbit(before) {
  if (!navigator.bluetooth?.requestDevice) {
    notify('Open Pulse in Chrome on your Mac to pair over Bluetooth.');
    return;
  }
  totals.reset();
  changeState('pairing');
  resetHistory();
  let attempt;
  try {
    const device = await navigator.bluetooth.requestDevice({ filters: [{ services: ['heart_rate'] }] });
    attempt = { source: 'fitbit', device };
    session = attempt;
    device.addEventListener('gattserverdisconnected', connectionLost);
    const server = await device.gatt.connect();
    const service = await server.getPrimaryService('heart_rate');
    const measurement = await service.getCharacteristic('heart_rate_measurement');
    if (session !== attempt) return;
    attempt.characteristic = measurement;
    measurement.addEventListener('characteristicvaluechanged', receiveHeart);
    changeState('waiting');
    await measurement.startNotifications();
  } catch (error) {
    if (session !== attempt) return;
    stopSession();
    restoreStart(before);
    if (error.name === 'NotFoundError') {
      notify(
        'In Google Health, go to Connections → Fitbit Air → Share heart rate. Then select the band here.'
      );
    } else {
      notify('Pairing failed. Check Bluetooth access and enable Share heart rate on your Fitbit Air.');
    }
  }
}

async function connectWatch(before) {
  if (!watch) {
    notify('Apple Watch is available in the Pulse app for iPhone.');
    return;
  }
  totals.reset();
  changeState('pairing');
  resetHistory();
  const attempt = { source: 'watch' };
  session = attempt;
  watch.addEventListener('reading', receiveWatch);
  watch.addEventListener('lost', watchLost);
  try {
    await watch.start();
    if (session !== attempt) return;
    changeState('waiting');
  } catch (error) {
    if (session !== attempt) return;
    stopSession();
    restoreStart(before);
    notify(error.message || 'Could not reach your Apple Watch. Open Pulse on the watch and try again.');
  }
}

async function togglePairing() {
  if (state === 'pairing') return;
  notify('');
  try {
    audio ??= new (window.AudioContext || window.webkitAudioContext)();
  } catch {
    audio = null;
  }
  if (session) {
    stopSession();
    return;
  }
  const before = state;
  if (source === 'watch') await connectWatch(before);
  else await connectFitbit(before);
}

sourcePicker.hidden = !watch;
sourcePicker.addEventListener('change', (event) => {
  if (session) {
    selectSource(source);
    notify('Disconnect before switching the heart rate source.');
    return;
  }
  selectSource(event.target.value);
});
watch?.addEventListener('availability', () => changeState(state));

pair.addEventListener('click', togglePairing);
window.addEventListener('pagehide', () => {
  if (session) stopSession();
});

fullscreen.hidden = !document.fullscreenEnabled;
async function toggleFullscreen() {
  try {
    if (document.fullscreenElement) await document.exitFullscreen();
    else await monitor.requestFullscreen();
  } catch {
    notify('Full screen is unavailable in this window.');
  }
}
fullscreen.addEventListener('click', toggleFullscreen);
document.addEventListener('fullscreenchange', () => {
  const label = document.fullscreenElement ? 'Exit full screen' : 'Enter full screen';
  fullscreen.setAttribute('aria-label', label);
  fullscreen.title = label + ' (F)';
});
document.addEventListener('keydown', (event) => {
  if (
    event.repeat ||
    event.metaKey ||
    event.ctrlKey ||
    event.altKey ||
    settings.open ||
    calorieSettings.open
  )
    return;
  const key = event.key.toLowerCase();
  if (key === 'r' && state === 'live') startRecovery();
  if (key === 'f' && !panel.open && document.fullscreenEnabled) toggleFullscreen();
});

function animate() {
  const now = seconds();
  if (state === 'preview') updatePreview(now);
  if (state === 'live' && now - samples.at(-1).time > maxGap) {
    totals.pause(now);
    changeState('waiting');
  }
  if (strength && (state === 'live' || state === 'waiting') && rest.tick(now) && rest.takeReady()) readyCue();
  if (
    (state === 'live' || state === 'preview' || recovery || nativeInsights?.open) &&
    now - lastUpdate >= 0.1
  )
    renderTotals(now);
  trimHistory(now);
  draw(now, bpm, samples, rest.summary().peaks);
  requestAnimationFrame(animate);
}

const savedProfile = loadLocal(profileKey);
if (validProfile(savedProfile)) profile = savedProfile;
setStarts(loadLocal(zoneKey));
renderLegend();
if (watch) showIdle();
else showPreview();
try {
  selectSource(localStorage.getItem(sourceKey));
  strength = localStorage.getItem(strengthKey) === '1';
} catch {
  selectSource('fitbit');
}
renderSessionButton();
// The native companion keeps a copy of the history for its day balance, and
// shows today's steps from Apple Health in the header when it has them.
nativeInsights?.post({ type: 'history', history: historyForNative() });
window.__pulseSteps = (count) => {
  const field = document.getElementById('steps');
  if (!field) return;
  field.textContent = Number(count).toLocaleString() + ' steps';
  field.hidden = !(count > 0);
};
requestAnimationFrame(animate);
