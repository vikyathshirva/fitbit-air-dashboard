import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  createRecovery,
  createSessionTotals,
  effortPercent,
  formatDuration,
  loadWeight,
  maxGap,
} from '../public/charts.js';

function zoneList() {
  return [0, 100, 120, 140].map((start) => ({ start }));
}

test('elapsed time follows the last valid rate, not the sample or redraw frequency', () => {
  const session = createSessionTotals(zoneList());
  session.add({ time: 0, bpm: 99 });
  session.add({ time: 1.25, bpm: 100 });
  session.add({ time: 2.5, bpm: 119 });
  session.add({ time: 3.75, bpm: 120 });
  session.add({ time: 4, bpm: 140 });
  session.add({ time: 6, bpm: 99 });
  const expected = { times: [2.25, 2.5, 0.25, 2], kcal: null, average: 115, tracked: 7, load: null };
  assert.deepEqual(session.read(7), expected);
  assert.deepEqual(session.read(7), expected);
  session.pause(7);
  session.pause(9);
  assert.deepEqual(session.read(100), expected);
});

test('stale and lost signals pause both totals even when the page is in the background', () => {
  const session = createSessionTotals(zoneList());
  const profile = { kg: 60, resting: 60 };
  session.add({ time: 1, bpm: 120 });
  assert.deepEqual(session.read(100).times, [0, 0, maxGap, 0]);
  session.add({ time: 200, bpm: 120 });
  session.pause(202);
  assert.deepEqual(session.read(300).times, [0, 0, maxGap + 2, 0]);
  assert.equal(session.read(300, profile).kcal, ((maxGap + 2) * 7) / 60);
  session.reset();
  assert.deepEqual(session.read(350, profile), {
    times: [0, 0, 0, 0],
    kcal: 0,
    average: null,
    tracked: 0,
    load: null,
  });
});

test('recalculates the entire session after editing thresholds or calorie inputs', () => {
  const zones = zoneList();
  const session = createSessionTotals(zones);
  for (let time = 0; time < 180; time += 5) {
    session.add({ time, bpm: time < 60 ? 60 : 120 });
  }
  assert.deepEqual(session.read(180), {
    times: [60, 0, 120, 0],
    kcal: null,
    average: 100,
    tracked: 180,
    load: null,
  });
  // 60 kg, one minute at 1 MET and two at 7 METs.
  const profile = { kg: 60, resting: 60 };
  assert.equal(session.read(180, profile).kcal, 15);
  zones[2].start = 125;
  assert.deepEqual(session.read(180, profile), {
    times: [60, 120, 0, 0],
    kcal: 15,
    average: 100,
    tracked: 180,
    load: null,
  });
  assert.equal(session.read(180, { kg: 72, resting: 60 }).kcal, 18);
});

test('at or below resting heart rate the gross estimate includes a resting baseline', () => {
  const session = createSessionTotals(zoneList());
  session.add({ time: 0, bpm: 55 });
  assert.equal(session.read(5, { kg: 72, resting: 75 }).kcal, 0.1);
});

test('session clocks display completed seconds and continue beyond one hour', () => {
  assert.equal(formatDuration(0), '00:00');
  assert.equal(formatDuration(59.9), '00:59');
  assert.equal(formatDuration(60), '01:00');
  assert.equal(formatDuration(3600), '1:00:00');
  assert.equal(formatDuration(36612.5), '10:10:12');
});

test('effort uses personal reserve and handles missing or inconsistent inputs', () => {
  const profile = { resting: 60, maximum: 180 };
  assert.equal(effortPercent(120, profile), 50);
  assert.equal(effortPercent(50, profile), 0);
  assert.equal(effortPercent(192, profile), 110);
  assert.equal(effortPercent(null, profile), null);
  assert.equal(effortPercent(120, { maximum: 192 }), null);
  assert.equal(effortPercent(120, { resting: 60, maximum: 60 }), null);
});

test('Edwards weights apply to actual time independent of custom display ranges', () => {
  const rates = [99, 100, 119, 120, 140, 160, 180, 200, 201];
  assert.deepEqual(
    rates.map((rate) => loadWeight(rate, 200)),
    [0, 1, 1, 2, 3, 4, 5, 5, 5]
  );
  const zones = zoneList();
  const session = createSessionTotals(zones);
  for (let time = 0; time < 120; time += 5) session.add({ time, bpm: time < 60 ? 120 : 170 });
  const profile = { maximum: 200 };
  const result = session.read(120, profile);
  assert.equal(result.kcal, null);
  assert.equal(result.average, 145);
  assert.ok(Math.abs(result.load - 6) < 1e-10);
  zones[2].start = 130;
  assert.equal(session.read(500, profile).tracked, 121);
  assert.equal(session.read(120, profile).load, result.load);
  assert.equal(session.read(120).load, null);
});

test('recovery uses the finish marker, latest fresh checkpoint readings, and real elapsed time', () => {
  const check = createRecovery(20, 155);
  check.add({ time: 78, bpm: 134 });
  check.add({ time: 79.8, bpm: 130 });
  assert.deepEqual(check.read(79.9).changes, [null, null]);
  check.add({ time: 80.2, bpm: 127 });
  assert.deepEqual(check.read(80).changes, [25, null]);
  check.add({ time: 140, bpm: 119 });
  check.add({ time: 141, bpm: 100 });
  assert.deepEqual(check.read(142), { elapsed: 120, remaining: 0, changes: [25, 36] });
});

test('recovery reports a missed checkpoint and retains a rise in heart rate', () => {
  const check = createRecovery(0, 110);
  check.add({ time: 57.9, bpm: 105 });
  check.add({ time: 119, bpm: 114, breakBefore: true });
  assert.deepEqual(check.read(120).changes, [null, -4]);
});
