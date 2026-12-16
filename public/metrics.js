// Analysis derived from heart rate alone: set detection with a heart rate
// rest timer, beat-to-beat variability when the sensor provides R-R intervals,
// cardiac drift, a recovery time constant, and history-wide training balance,
// intensity distribution and trends. Pure functions; no DOM.

// Bluetooth Heart Rate Measurement (0x2A37). Flags: bit0 16-bit value,
// bits1-2 sensor contact, bit3 energy expended present, bit4 R-R intervals.
export function parseHeartRate(bytes) {
  if (!bytes || bytes.byteLength < 2) return null;
  const flags = bytes.getUint8(0);
  const wide = (flags & 1) !== 0;
  if (wide && bytes.byteLength < 3) return null;
  let offset = 1;
  const bpm = wide ? bytes.getUint16(offset, true) : bytes.getUint8(offset);
  offset += wide ? 2 : 1;
  const contactSupported = (flags & 4) !== 0;
  const contact = contactSupported ? (flags & 2) !== 0 : null;
  let energy = null;
  if (flags & 8) {
    if (bytes.byteLength >= offset + 2) energy = bytes.getUint16(offset, true);
    offset += 2;
  }
  const rr = [];
  if (flags & 16) {
    while (bytes.byteLength >= offset + 2) {
      rr.push(bytes.getUint16(offset, true) / 1024);
      offset += 2;
    }
  }
  return { bpm, contact, lostContact: contactSupported && !contact, energy, rr, rrSupported: (flags & 16) !== 0 };
}

// Short-term variability (RMSSD) from the most recent intervals. Only
// meaningful at rest or during a cool-down; the caller decides when to show it.
export function createVariability(windowSeconds = 120) {
  const beats = [];
  let seen = false;
  return {
    add(intervals, time) {
      if (!intervals?.length) return;
      seen = true;
      for (const rr of intervals) {
        // Discard artefacts outside 300–2000 ms.
        if (rr < 0.3 || rr > 2) continue;
        beats.push({ time, rr });
      }
      while (beats.length && time - beats[0].time > windowSeconds) beats.shift();
    },
    read() {
      if (beats.length < 20) return { available: seen, count: beats.length, rmssd: null, sdnn: null };
      let sum = 0;
      let squares = 0;
      let diffs = 0;
      for (let i = 0; i < beats.length; i++) {
        sum += beats[i].rr;
        if (i) diffs += (beats[i].rr - beats[i - 1].rr) ** 2;
      }
      const mean = sum / beats.length;
      for (const beat of beats) squares += (beat.rr - mean) ** 2;
      return {
        available: true,
        count: beats.length,
        rmssd: Math.round(Math.sqrt(diffs / (beats.length - 1)) * 1000),
        sdnn: Math.round(Math.sqrt(squares / beats.length) * 1000),
      };
    },
    reset() {
      beats.length = 0;
    },
  };
}

// Heart rate target to rest down to between sets: about 35% of heart rate
// reserve above resting, or a plain default when the profile is incomplete.
export function restTarget(profile) {
  if (Number.isInteger(profile?.restTarget)) return profile.restTarget;
  if (profile?.resting && profile?.maximum && profile.maximum > profile.resting)
    return Math.round(profile.resting + 0.35 * (profile.maximum - profile.resting));
  return 110;
}

// Set tracking with a heart rate rest timer. Sets are detected
// automatically as a rise from the recent low and end once the rate falls
// from its peak; the user can also start or end a set early by hand. Between
// sets the tracker times the rest and reports when heart rate has fallen to
// the target.
//
// Readiness has two policies. Fixed: ready once heart rate falls to the
// target. Adaptive (the default in the app): the baseline is the heart rate
// each set started from, which drifts up through a session, and you are
// ready once you have recovered a share of the set's rise above it, never
// before a minimum rest and never later than a cap. Rest-interval research
// puts useful rests at about 60–90 s for isolation work and 2–3 minutes for
// heavy compounds, with little gained beyond that and readiness lost when
// you cool down; the cap keeps rests inside that window.
export function createRestTracker(target, options = {}) {
  const rise = options.rise ?? 12;
  const fall = options.fall ?? 6;
  const policy = options.policy ?? (() => ({ adaptive: false }));
  const sets = [];
  let state = 'idle';
  let smooth = null;
  let trough = null;
  let floor = null; // moving baseline: the rate sets start from
  let peakTime = 0;
  let current = null;
  let restStart = null;
  let readyAt = null;
  let ready = false;
  let last = null;
  function targetValue() {
    return typeof target === 'function' ? target() : target;
  }
  function rules() {
    const p = policy() ?? {};
    return {
      adaptive: Boolean(p.adaptive),
      fraction: p.fraction ?? 0.7,
      min: p.min ?? 60,
      cap: p.cap ?? 150,
    };
  }
  // The rate to rest down to for the current set.
  function currentTarget() {
    const r = rules();
    if (!r.adaptive || !current || floor === null) return targetValue();
    const span = Math.max(0, current.peak - floor);
    return Math.max(floor + 2, Math.round(floor + (1 - r.fraction) * span));
  }
  function markReady(time) {
    state = 'ready';
    readyAt = time;
    ready = true;
    if (current && current.toTarget === null) current.toTarget = current.end === null ? 0 : time - current.end;
  }
  function start(time, value) {
    if (current && restStart !== null) current.rest = time - restStart;
    const base = trough ?? last ?? value;
    floor = floor === null ? base : Math.round(floor + 0.5 * (base - floor));
    current = { start: time, end: null, peak: value, rest: null, low: null, toTarget: null, floor };
    sets.push(current);
    state = 'working';
    peakTime = time;
    restStart = readyAt = null;
  }
  function finish(time, value) {
    current.end = time;
    current.low = value;
    state = 'resting';
    restStart = time;
    trough = value;
    if (!rules().adaptive && value <= targetValue()) markReady(time);
  }
  function settle(time, value) {
    // Resting: ready on the heart rate condition after the minimum rest, or at the cap.
    if (state !== 'resting' || restStart === null) return;
    const r = rules();
    const elapsed = time - restStart;
    if (r.adaptive) {
      if (elapsed >= r.cap || (elapsed >= r.min && value !== null && value <= currentTarget())) markReady(time);
    } else if (value !== null && value <= targetValue()) {
      markReady(time);
    }
  }
  return {
    sets,
    // Manual override: begin the next set before the rise is detected.
    beginSet(time) {
      if (state === 'working') return;
      start(time, last ?? 0);
    },
    // Manual override: end the current set before the fall is detected.
    endSet(time) {
      if (state !== 'working') return;
      finish(time, last ?? current.peak);
    },
    // Time-based readiness (the cap) between readings; true once per transition.
    tick(time) {
      settle(time, null);
      return ready;
    },
    add(sample) {
      const { time, bpm } = sample;
      last = bpm;
      if (sample.breakBefore || smooth === null) {
        smooth = bpm;
        if (state !== 'working') trough = bpm;
      }
      smooth += 0.35 * (bpm - smooth);
      const value = Math.round(smooth);
      if (state === 'working') {
        if (value > current.peak) {
          current.peak = value;
          peakTime = time;
        } else if (value <= current.peak - fall && time - peakTime >= 3) {
          finish(time, value);
        }
        return;
      }
      if (trough === null || value < trough) trough = value;
      if (current && (current.low === null || bpm < current.low)) current.low = bpm;
      if (value >= trough + rise) {
        start(time, value);
      } else if (state === 'resting') {
        settle(time, value);
      } else if (state === 'ready' && !rules().adaptive && value > targetValue() + 3) {
        state = 'resting';
      }
    },
    // True once per transition into the ready state.
    takeReady() {
      const flag = ready;
      ready = false;
      return flag;
    },
    read(now) {
      return {
        state,
        target: currentTarget(),
        adaptive: rules().adaptive,
        floor,
        set: sets.length,
        peak: current?.peak ?? null,
        setElapsed: state === 'working' ? now - current.start : null,
        restElapsed: restStart !== null && state !== 'working' ? now - restStart : null,
        readySince: state === 'ready' && readyAt !== null ? now - readyAt : null,
      };
    },
    // The session picture: every set, plus which set peaked highest, which
    // recovered quickest, and how recovery time drifted from first to last.
    summary() {
      const done = sets.filter((set) => set.end !== null);
      const list = done.map((set, i) => ({
        set: i + 1,
        start: set.start,
        peak: set.peak,
        duration: Math.round(set.end - set.start),
        rest: set.rest === null ? null : Math.round(set.rest),
        toTarget: set.toTarget === null ? null : Math.round(set.toTarget),
        drop: set.low === null ? null : set.peak - set.low,
      }));
      const rests = list.filter((entry) => entry.rest !== null).map((entry) => entry.rest);
      const recovered = list.filter((entry) => entry.toTarget !== null);
      const highest = list.reduce((best, entry) => (!best || entry.peak > best.peak ? entry : best), null);
      const quickest = recovered.reduce((best, entry) => (!best || entry.toTarget < best.toTarget ? entry : best), null);
      let recoveryDrift = null;
      if (recovered.length >= 2) {
        const first = recovered[0].toTarget;
        const last = recovered.at(-1).toTarget;
        recoveryDrift = {
          first,
          last,
          percent: first > 0 ? Math.round(((last - first) / first) * 100) : null,
        };
      }
      return {
        count: done.length,
        averagePeak: done.length ? Math.round(done.reduce((sum, set) => sum + set.peak, 0) / done.length) : null,
        averageRest: rests.length ? Math.round(rests.reduce((sum, rest) => sum + rest, 0) / rests.length) : null,
        highest: highest ? { set: highest.set, peak: highest.peak } : null,
        quickest: quickest ? { set: quickest.set, seconds: quickest.toTarget } : null,
        recoveryDrift,
        list,
        peaks: done.map((set) => ({ time: set.start, peak: set.peak })),
      };
    },
    // Forget the sets but keep the smoothed baseline, so a session started
    // mid-effort still sees that effort as a rise.
    reset() {
      sets.length = 0;
      state = 'idle';
      current = null;
      restStart = readyAt = null;
      ready = false;
      floor = null;
      if (smooth !== null) trough = Math.round(smooth);
    },
    clear() {
      this.reset();
      smooth = trough = last = null;
    },
  };
}

// Compare the second half of a session with the first. Needs a steady effort
// and at least `minimumMinutes` of readings to say anything.
export function cardiacDrift(series, minimumMinutes = 20) {
  if (series.length < 2) return null;
  const span = series.at(-1).time - series[0].time;
  if (span < minimumMinutes * 60) return null;
  const middle = series[0].time + span / 2;
  let firstSum = 0, firstCount = 0, secondSum = 0, secondCount = 0;
  for (const sample of series) {
    if (sample.time < middle) {
      firstSum += sample.bpm;
      firstCount++;
    } else {
      secondSum += sample.bpm;
      secondCount++;
    }
  }
  if (!firstCount || !secondCount) return null;
  const first = firstSum / firstCount;
  const second = secondSum / secondCount;
  return {
    percent: Math.round(((second - first) / first) * 1000) / 10,
    first: Math.round(first),
    second: Math.round(second),
    minutes: Math.round(span / 60),
  };
}

// Time constant of an exponential settle from the finish rate. The resting
// level the curve settles towards is unknown, so several candidate floors are
// tried and the one giving the straightest log-linear fit is kept.
export function recoveryTimeConstant(points) {
  if (!points || points.length < 6) return null;
  const start = points[0].bpm;
  const lowest = Math.min(...points.map((point) => point.bpm));
  if (start - lowest < 10) return null;
  let best = null;
  for (let floor = lowest - 1; floor >= lowest - 40; floor--) {
    let sx = 0, sy = 0, sxx = 0, sxy = 0, syy = 0, n = 0;
    for (const point of points) {
      const excess = point.bpm - floor;
      if (excess <= 0 || point.elapsed <= 0) continue;
      const y = Math.log(excess / (start - floor));
      sx += point.elapsed;
      sy += y;
      sxx += point.elapsed ** 2;
      sxy += point.elapsed * y;
      syy += y ** 2;
      n++;
    }
    if (n < 5) continue;
    const slope = (n * sxy - sx * sy) / (n * sxx - sx ** 2);
    if (!(slope < 0)) continue;
    const r = (n * sxy - sx * sy) / Math.sqrt((n * sxx - sx ** 2) * (n * syy - sy ** 2) || 1);
    const fit = r * r;
    if (!best || fit > best.fit) best = { fit, tau: -1 / slope };
  }
  return best ? Math.round(best.tau) : null;
}

function dayStart(ms) {
  const date = new Date(ms);
  date.setHours(0, 0, 0, 0);
  return date.getTime();
}

// Acute (7-day) versus chronic (28-day) daily load. Uses training load when
// the session recorded one, otherwise tracked minutes, so sessions without a
// maximum still count.
export function trainingBalance(history, nowMs = Date.now()) {
  const today = dayStart(nowMs);
  const day = 86400000;
  const acute = new Array(7).fill(0);
  const chronic = new Array(28).fill(0);
  let used = 'load';
  if (!history.some((session) => Number.isFinite(session.load))) used = 'minutes';
  let counted = 0;
  for (const session of history) {
    const age = Math.floor((today - dayStart(session.ended)) / day);
    if (age < 0 || age >= 28) continue;
    const value = used === 'load' ? session.load ?? 0 : (session.tracked ?? 0) / 60;
    chronic[age] += value;
    if (age < 7) acute[age] += value;
    counted++;
  }
  if (!counted) return null;
  const acuteDaily = acute.reduce((a, b) => a + b, 0) / 7;
  const chronicDaily = chronic.reduce((a, b) => a + b, 0) / 28;
  const ratio = chronicDaily > 0 ? acuteDaily / chronicDaily : null;
  // A label needs a real base: at least three sessions and, over the four
  // weeks, an hour a week of tracked time or a comparable load.
  const baseline = used === 'load' ? 20 : 60;
  let status = 'Building history';
  if (ratio !== null && counted >= 3 && chronicDaily * 7 >= baseline) {
    if (ratio > 1.5) status = 'Spike';
    else if (ratio > 1.3) status = 'Pushing';
    else if (ratio >= 0.8) status = 'Steady';
    else status = 'Easing';
  }
  return {
    acute: Math.round(acuteDaily * 7 * 10) / 10,
    chronic: Math.round(chronicDaily * 7 * 10) / 10,
    ratio: ratio === null ? null : Math.round(ratio * 100) / 100,
    status,
    unit: used === 'load' ? 'pts/week' : 'min/week',
    sessions: counted,
  };
}

// Share of time easy, moderate and hard over the last 28 days, mapping the
// user's four ranges as Base + Zone 1 = low, Zone 2 = moderate, Zone 3 = high.
export function intensityDistribution(history, nowMs = Date.now()) {
  const cutoff = nowMs - 28 * 86400000;
  let low = 0, moderate = 0, high = 0, sessions = 0;
  for (const session of history) {
    if (session.ended < cutoff || !Array.isArray(session.times) || session.times.length !== 4) continue;
    low += session.times[0] + session.times[1];
    moderate += session.times[2];
    high += session.times[3];
    sessions++;
  }
  const total = low + moderate + high;
  if (!total) return null;
  const pct = (value) => Math.round((value / total) * 100);
  return { low: pct(low), moderate: pct(moderate), high: pct(high), sessions, minutes: Math.round(total / 60) };
}

export function trends(history, nowMs = Date.now()) {
  const cutoff = nowMs - 30 * 86400000;
  const recent = history.filter((session) => session.ended >= cutoff);
  const highs = recent.map((session) => session.high).filter(Number.isFinite);
  const taus = recent.map((session) => session.tau).filter(Number.isFinite);
  const drifts = recent.map((session) => session.drift).filter(Number.isFinite);
  const average = (list) => (list.length ? Math.round(list.reduce((a, b) => a + b, 0) / list.length) : null);
  return {
    sessions: recent.length,
    maxSeen: highs.length ? Math.max(...highs) : null,
    recentTau: taus.length ? taus[0] : null,
    averageTau: average(taus),
    averageDrift: drifts.length ? Math.round((drifts.reduce((a, b) => a + b, 0) / drifts.length) * 10) / 10 : null,
  };
}

// Compact a per-second series for storage: one point per `step` seconds,
// as [seconds since start, bpm] pairs. Gaps longer than maxGap are kept as a
// null point so a chart can break the line there.
export function compactSeries(series, start, step = 2, gap = 6, limit = 3600) {
  const out = [];
  let lastKept = -Infinity;
  let lastTime = null;
  for (const sample of series) {
    const at = Math.round(sample.time - start);
    if (lastTime !== null && sample.time - lastTime > gap) out.push([Math.round(lastTime - start) + 1, null]);
    lastTime = sample.time;
    if (at - lastKept < step) continue;
    lastKept = at;
    out.push([at, sample.bpm]);
    if (out.length >= limit) break;
  }
  return out;
}
