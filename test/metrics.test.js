import { test } from 'node:test';
import assert from 'node:assert/strict';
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
} from '../public/metrics.js';

const view = (bytes) => new DataView(Uint8Array.from(bytes).buffer);

test('parses 8-bit and 16-bit readings, contact flags, energy and R-R intervals', () => {
  assert.deepEqual(parseHeartRate(view([0, 72])), {
    bpm: 72, contact: null, lostContact: false, energy: null, rr: [], rrSupported: false,
  });
  // flags: 16-bit, contact supported + detected, energy, RR → 0b00011111
  const packet = parseHeartRate(view([0x1f, 0x2c, 0x01, 0x10, 0x00, 0x00, 0x04, 0x33, 0x03]));
  assert.equal(packet.bpm, 300);
  assert.equal(packet.contact, true);
  assert.equal(packet.energy, 16);
  assert.deepEqual(packet.rr, [1, 0.7998046875]);
  assert.equal(packet.rrSupported, true);
  // contact supported but lost
  assert.equal(parseHeartRate(view([0x04, 80])).lostContact, true);
  assert.equal(parseHeartRate(view([0x01])), null);
});

test('variability reports availability and RMSSD once enough intervals arrive', () => {
  const hrv = createVariability();
  assert.deepEqual(hrv.read(), { available: false, count: 0, rmssd: null, sdnn: null });
  for (let i = 0; i < 30; i++) hrv.add([i % 2 ? 0.9 : 0.95], i);
  const result = hrv.read();
  assert.equal(result.available, true);
  assert.equal(result.count, 30);
  assert.equal(result.rmssd, 50);
  hrv.add([5, 0.1], 31); // artefacts ignored
  assert.equal(hrv.read().count, 30);
});

test('rest target prefers an explicit value, then heart rate reserve, then a default', () => {
  assert.equal(restTarget({ restTarget: 105 }), 105);
  assert.equal(restTarget({ resting: 60, maximum: 180 }), 102);
  assert.equal(restTarget({ resting: 60 }), 110);
  assert.equal(restTarget(null), 110);
});

test('rest tracker detects sets, allows manual overrides, and announces readiness once', () => {
  const tracker = createRestTracker(() => 110);
  let t = 0;
  const feed = (bpm, seconds) => {
    for (let i = 0; i < seconds; i++) tracker.add({ time: t++, bpm });
  };
  feed(95, 10);
  assert.equal(tracker.read(t).state, 'idle');
  feed(140, 15); // auto: a rise above the recent low starts set 1
  assert.equal(tracker.read(t).state, 'working');
  assert.equal(tracker.read(t).set, 1);
  feed(128, 6); // auto: the fall ends it
  assert.equal(tracker.read(t).state, 'resting');
  feed(118, 20);
  assert.equal(tracker.takeReady(), false);
  feed(104, 8); // below target
  assert.equal(tracker.read(t).state, 'ready');
  assert.equal(tracker.takeReady(), true);
  assert.equal(tracker.takeReady(), false);
  tracker.beginSet(t); // manual early start before any rise
  assert.equal(tracker.read(t).state, 'working');
  assert.equal(tracker.read(t).set, 2);
  feed(146, 12);
  tracker.endSet(t); // manual early end while still high
  assert.equal(tracker.read(t).state, 'resting');
  feed(120, 8);
  const summary = tracker.summary();
  assert.equal(summary.count, 2);
  assert.deepEqual(summary.highest, { set: 2, peak: 146 });
  assert.equal(summary.quickest.set, 1);
  assert.ok(summary.list[0].duration >= 15 && summary.list[0].duration <= 19, "duration " + summary.list[0].duration);
  assert.equal(summary.list[1].toTarget, null);
  assert.equal(summary.recoveryDrift, null);
  // A reset during an effort keeps the baseline, so the effort still counts.
  tracker.reset();
  feed(150, 10);
  assert.equal(tracker.read(t).set, 1);
  tracker.clear();
  feed(150, 2);
  assert.equal(tracker.read(t).state, 'idle');
});

test('cardiac drift compares halves and needs enough duration', () => {
  const short = Array.from({ length: 600 }, (_, i) => ({ time: i, bpm: 120 }));
  assert.equal(cardiacDrift(short), null);
  const long = Array.from({ length: 1800 }, (_, i) => ({ time: i, bpm: i < 900 ? 120 : 126 }));
  assert.deepEqual(cardiacDrift(long), { percent: 5, first: 120, second: 126, minutes: 30 });
});

test('recovery time constant fits an exponential settle', () => {
  const points = [];
  for (let s = 0; s <= 120; s += 5) points.push({ elapsed: s, bpm: Math.round(100 + 60 * Math.exp(-s / 40)) });
  const tau = recoveryTimeConstant(points);
  assert.ok(tau >= 33 && tau <= 47, 'tau ' + tau);
  assert.equal(recoveryTimeConstant([{ elapsed: 0, bpm: 150 }, { elapsed: 60, bpm: 148 }]), null);
});

test('training balance and intensity distribution read the saved history', () => {
  const now = Date.UTC(2026, 11, 15, 12);
  const day = 86400000;
  const history = [
    { ended: now - 1 * day, load: 40, tracked: 1800, times: [600, 600, 600, 0] },
    { ended: now - 3 * day, load: 60, tracked: 2400, times: [1200, 600, 600, 0] },
    { ended: now - 10 * day, load: 20, tracked: 1200, times: [600, 300, 300, 0] },
    { ended: now - 20 * day, load: 20, tracked: 1200, times: [0, 0, 600, 600] },
    { ended: now - 40 * day, load: 99, tracked: 9000, times: [9000, 0, 0, 0] },
  ];
  const balance = trainingBalance(history, now);
  assert.equal(balance.sessions, 4);
  assert.equal(balance.acute, 100);
  assert.equal(balance.chronic, 35);
  assert.equal(balance.ratio, 2.86);
  assert.equal(balance.status, 'Spike');
  assert.equal(balance.unit, 'pts/week');
  const minutes = trainingBalance(history.map(({ load, ...rest }) => rest), now);
  assert.equal(minutes.unit, 'min/week');
  assert.equal(minutes.status, 'Building history'); // 27.5 min/week is below the hour baseline
  const small = trainingBalance(history.map((s) => ({ ...s, load: s.load / 10 })), now);
  assert.equal(small.status, 'Building history');
  const mix = intensityDistribution(history, now);
  assert.deepEqual(mix, { low: 59, moderate: 32, high: 9, sessions: 4, minutes: 110 });
  assert.equal(intensityDistribution([], now), null);
});

test('trends summarise the last 30 days', () => {
  const now = Date.now();
  const result = trends([
    { ended: now - 1000, high: 171, tau: 42, drift: 3.2 },
    { ended: now - 5 * 86400000, high: 165, tau: 50, drift: 4.8 },
    { ended: now - 60 * 86400000, high: 190, tau: 20, drift: 9 },
  ], now);
  assert.deepEqual(result, { sessions: 2, maxSeen: 171, recentTau: 42, averageTau: 46, averageDrift: 4 });
});

test('compact series keeps one point per step and marks gaps', () => {
  const series = [];
  for (let i = 0; i < 10; i++) series.push({ time: 100 + i, bpm: 120 + i });
  for (let i = 20; i < 24; i++) series.push({ time: 100 + i, bpm: 130 });
  const out = compactSeries(series, 100);
  assert.deepEqual(out.slice(0, 3), [[0, 120], [2, 122], [4, 124]]);
  assert.deepEqual(out.filter((p) => p[1] === null), [[10, null]]);
  assert.equal(out.at(-1)[1], 130);
});

test('adaptive rest: baseline drifts with each set, ready after a share of the rise, bounded by min and cap', () => {
  const tracker = createRestTracker(() => 100, { policy: () => ({ adaptive: true, fraction: 0.7, min: 60, cap: 150 }) });
  let t = 0;
  const feed = (bpm, seconds) => {
    for (let i = 0; i < seconds; i++) tracker.add({ time: t++, bpm });
  };
  feed(95, 10);
  feed(140, 15); // set 1 from a floor of 95
  feed(130, 5); // the fall ends it
  assert.equal(tracker.read(t).state, 'resting');
  assert.equal(tracker.read(t).target, 95 + Math.round(0.3 * (140 - 95))); // 109, not the fixed 100
  feed(105, 30); // below target but inside the minimum rest
  assert.equal(tracker.read(t).state, 'resting');
  feed(105, 35); // past 60 s of rest
  assert.equal(tracker.read(t).state, 'ready');
  assert.equal(tracker.takeReady(), true);
  // Set 2 starts from a higher trough; the floor moves half way towards it.
  feed(118, 5);
  feed(150, 15);
  assert.equal(tracker.read(t).set, 2);
  feed(140, 5);
  const target2 = tracker.read(t).target;
  assert.ok(target2 > 109, 'target rose with the baseline: ' + target2);
  // Heart rate stays high: the cap makes it ready anyway.
  feed(135, 150);
  assert.equal(tracker.read(t).state, 'ready');
  assert.ok(tracker.summary().list[1].toTarget >= 149);
  // tick() applies the cap between readings.
  const slow = createRestTracker(() => 100, { policy: () => ({ adaptive: true, min: 60, cap: 90 }) });
  let s = 0;
  for (let i = 0; i < 10; i++) slow.add({ time: s++, bpm: 90 });
  for (let i = 0; i < 15; i++) slow.add({ time: s++, bpm: 140 });
  for (let i = 0; i < 5; i++) slow.add({ time: s++, bpm: 130 });
  assert.equal(slow.tick(s + 30), false);
  assert.equal(slow.tick(s + 95), true);
});
