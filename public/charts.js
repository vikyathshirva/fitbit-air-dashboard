// The history chart plots BPM samples. The separate pulse trace has a synthetic
// shape, with its cadence driven by the displayed BPM.
const tau = 2 * Math.PI;
export const secondsShown = 60;
export const maxGap = 6;
const clamp = (value, low, high) => Math.min(high, Math.max(low, value));

export function zoneFor(bpm, zones) {
  return zones.findLast((zone) => bpm >= zone.start) ?? zones[0];
}

export function formatDuration(seconds) {
  const whole = Math.floor(seconds + 1e-8);
  const pad = (number) => String(number).padStart(2, '0');
  const hours = Math.floor(whole / 3600);
  return (hours ? hours + ':' : '') + pad(Math.floor(whole / 60) % 60) + ':' + pad(whole % 60);
}

// Fraction of heart rate reserve in use. Keep values above 100% visible
// so a maximum below the observed rate can be reviewed.
export function effortPercent(rate, profile) {
  if (!rate || !profile?.resting || !(profile.maximum > profile.resting)) return null;
  return Math.max(0, Math.round((100 * (rate - profile.resting)) / (profile.maximum - profile.resting)));
}

// Edwards TRIMP uses five fixed bands of maximum HR. The three editable
// display zones have no effect on the weighting. Cap the weight at five.
export function loadWeight(rate, maximum) {
  return clamp(Math.floor((rate * 10) / maximum) - 4, 0, 5);
}

// Use the last actual reading within two seconds of each checkpoint.
// The clock runs from the user's end-of-exercise marker, even during gaps.
export const recoveryWindow = 2;
export function createRecovery(start, rate) {
  const points = [{ elapsed: 0, bpm: rate }];
  const checkpoints = [60, 120];
  const changes = [null, null];
  return {
    points,
    add(sample) {
      const elapsed = sample.time - start;
      if (elapsed <= 0 || elapsed > 120 || elapsed < points.at(-1).elapsed) return;
      points.push({ elapsed, bpm: sample.bpm, breakBefore: sample.breakBefore });
      checkpoints.forEach((second, i) => {
        if (elapsed <= second && second - elapsed <= recoveryWindow) changes[i] = rate - sample.bpm;
      });
    },
    read(now) {
      const elapsed = clamp(now - start, 0, 120);
      return {
        elapsed,
        remaining: Math.ceil(120 - elapsed),
        changes: checkpoints.map((second, i) => (elapsed < second ? null : changes[i])),
      };
    },
  };
}

export function drawRecovery(points) {
  const rates = points.map((point) => point.bpm);
  const low = Math.min(...rates);
  const high = Math.max(...rates);
  const span = Math.max(12, high - low);
  const middle = (high + low) / 2;
  let line = '';
  let fill = '';
  let firstX;
  const dots = new Set([0, points.length - 1]);
  points.forEach(({ elapsed, bpm, breakBefore }, i) => {
    const x = (5 + (elapsed / 120) * 350).toFixed(2);
    const y = (42 - ((bpm - middle) / span) * 66).toFixed(2);
    const prev = points[i - 1];
    const next = points[i + 1];
    if (!prev || breakBefore || elapsed - prev.elapsed > maxGap) firstX = x;
    const segment = (firstX === x ? 'M' : 'L') + x + ' ' + y;
    line += segment;
    fill += segment;
    if (!next || next.breakBefore || next.elapsed - elapsed > maxGap) fill += 'V84H' + firstX + 'Z';
    if (elapsed <= 60 && elapsed >= 60 - recoveryWindow && (!next || next.elapsed > 60)) dots.add(i);
  });
  document.getElementById('recovery-area').setAttribute('d', fill);
  document.getElementById('recovery-line').setAttribute('d', line);
  document.getElementById('recovery-points').replaceChildren(
    ...Array.from(dots, (i) => {
      const point = points[i];
      const circle = document.createElementNS('http://www.w3.org/2000/svg', 'circle');
      circle.setAttribute('cx', 5 + (point.elapsed / 120) * 350);
      circle.setAttribute('cy', 42 - ((point.bpm - middle) / span) * 66);
      circle.setAttribute('r', 3.5);
      return circle;
    })
  );
}

// Store elapsed seconds by BPM, independent of the scrolling graph. Editing
// thresholds or supplying a profile mid-session can then update all totals.
export function createSessionTotals(zones) {
  const durations = new Map();
  let latest = null;
  const elapsed = (now) => clamp(now - latest.time, 0, maxGap);

  function pause(now) {
    if (!latest) return;
    durations.set(latest.bpm, (durations.get(latest.bpm) ?? 0) + elapsed(now));
    latest = null;
  }

  return {
    add(sample) {
      pause(sample.time);
      latest = sample;
    },
    pause,
    reset() {
      latest = null;
      durations.clear();
    },
    read(now, profile) {
      const times = zones.map(() => 0);
      let kcal = profile?.kg && profile.resting ? 0 : null;
      let load = profile?.maximum ? 0 : null;
      let weightedRate = 0;
      let tracked = 0;
      function count(duration, rate) {
        tracked += duration;
        weightedRate += rate * duration;
        times[zones.indexOf(zoneFor(rate, zones))] += duration;
        if (load !== null) load += (duration * loadWeight(rate, profile.maximum)) / 60;
        if (kcal !== null) {
          // Wicks et al. (PMID 21364476). Gross energy includes resting
          // expenditure, with a floor of 1 MET at or below resting HR.
          const mets = Math.max(1, 6 * (rate / profile.resting) - 5);
          kcal += (mets * profile.kg * duration) / 3600;
        }
      }
      durations.forEach(count);
      if (latest) count(elapsed(now), latest.bpm);
      const average = tracked > 0 ? Math.round(weightedRate / tracked) : null;
      return { times, kcal, average, tracked, load };
    },
  };
}

function resize(canvas, ratio) {
  const { width, height } = canvas.getBoundingClientRect();
  canvas.width = Math.max(1, Math.round(width * ratio));
  canvas.height = Math.max(1, Math.round(height * ratio));
  return { width, height };
}

// Each sheet is a grid of points. The varying projection of its folds collects
// the particles into bright threads, while the outer layer drifts more freely.
const haloVertex = `#version 300 es
precision highp float;

uniform float clock;
uniform float beat;
uniform float scale;
uniform int columns;
uniform vec3 zoneColor;
out vec3 tint;

float random(float n) {
  return fract(sin(n) * 43758.5453);
}

void main() {
  int row = gl_VertexID / columns;
  int column = gl_VertexID % columns;
  float seed = float(gl_VertexID);
  float layer = float(row / 19);
  float f = float(row % 19) / 18.0;
  float strand = f * 2.0 - 1.0;
  float scatter = random(seed + 44.0);
  float fleck = random(seed + 93.0);
  float dust = step(3.0, layer);
  float phase = layer * 2.0944;
  float t = clock;
  float a = 6.2831853 * (float(column) + 0.35 * sin(f * 5.0 + phase)
          + 0.22 * scatter) / float(columns);
  a += 0.038 * sin(2.0*a - t * .32 + phase) + .012 * strand;
  a += dust * (0.03 * t + scatter);

  float arc = 3.0*a + 0.68*t + phase + .4 * sin(4.0*a - t*.38);
  float flow = .034 * sin(3.0*a - t*.72) + .024 * sin(5.0*a + t*.6)
             + .014 * cos(8.0*a - t*.8);
  float fold = .086 * sin(arc + strand*1.45)
             + .081 * strand * cos(2.0*a - t*.38 + phase)
             + .035 * sin(6.0*a - t*.54 + phase + strand*1.75);
  float spread = (scatter - 0.5) * 2.0;
  float noise = .011 * spread * fleck;
  noise += dust * (spread * (.065 + .34 * pow(fleck, 4.0))
          + .018*sin(t * 1.3 + 25.0 * scatter));
  // One sheet carries the zone color just outside the two red sheets.
  float accent = layer == 1.0 ? max(zoneColor.r, max(zoneColor.g, zoneColor.b)) : 0.0;
  float r = 1.0 + flow + fold + noise + .071 * accent;
  r += beat * (.033 + .009 * sin(arc));
  vec2 position = vec2(cos(a), sin(a)) * r / 1.7;
  gl_Position = vec4(position, 0.0, 1.0);

  float facing = .5 + .5 * sin(arc + strand*1.7);
  float light = .45 + .43 * cos(2.0*a - .35) + .20 * sin(5.0*a+t*.77);
  float rim = smoothstep(.8, 1.0, cos(arc - .9*strand));
  float spark = pow(random(seed+11.0), 9.0);
  float energy = (.21 + .34 * facing + .58 * light + .26 * rim) * (.42+.77*fleck);
  energy *= mix(1.0, .46, dust) * (1.0 + .33*beat);
  tint = (vec3(.97,.028,.079) + vec3(.25,.15,.13)*facing + vec3(.12,.19,.17)*rim
          + vec3(.33,.29,.26)*spark) * energy;
  tint = mix(tint, (zoneColor + vec3(.23 * spark)) * energy * 1.22, accent);
  float size = (1.42 + .47 * facing + .90 * spark) * scale;
  gl_PointSize = max(1.2, size * mix(1.0, .77, dust));
}`;

const haloFragment = `#version 300 es
precision mediump float;
in vec3 tint;
out vec4 color;
void main() {
  float distanceFromCenter = length(gl_PointCoord - 0.5);
  float strength = 1.0 - smoothstep(.115, .50, distanceFromCenter);
  color = vec4(tint * strength, strength);
}`;

function createHalo(canvas, zones) {
  const gl = canvas.getContext('webgl2', {
    alpha: true,
    stencil: false,
    depth: false,
    antialias: false,
    premultipliedAlpha: true,
    powerPreference: 'low-power',
  });
  if (!gl) return createCanvasHalo(canvas);

  const accents = new Map(
    zones.map((zone) => [
      zone,
      zone.start
        ? zone.color
            .slice(1)
            .match(/../g)
            .map((hex) => parseInt(hex, 16) / 255)
        : [0, 0, 0],
    ])
  );
  let shaderProgram;
  let locations;
  let columns;
  function build() {
    shaderProgram = gl.createProgram();
    for (const [type, source] of [
      [gl.VERTEX_SHADER, haloVertex],
      [gl.FRAGMENT_SHADER, haloFragment],
    ]) {
      const shader = gl.createShader(type);
      gl.shaderSource(shader, source);
      gl.compileShader(shader);
      if (!gl.getShaderParameter(shader, gl.COMPILE_STATUS))
        throw new Error(gl.getShaderInfoLog(shader));
      gl.attachShader(shaderProgram, shader);
      gl.deleteShader(shader);
    }
    gl.linkProgram(shaderProgram);
    if (!gl.getProgramParameter(shaderProgram, gl.LINK_STATUS))
      throw new Error(gl.getProgramInfoLog(shaderProgram));
    gl.useProgram(shaderProgram);
    locations = {};
    for (const name of ['clock', 'beat', 'scale', 'columns', 'zoneColor']) {
      locations[name] = gl.getUniformLocation(shaderProgram, name);
    }
    gl.enable(gl.BLEND);
    gl.blendFunc(gl.ONE, gl.ONE);
    gl.clearColor(0, 0, 0, 0);
  }
  function size(ratio) {
    const { width } = resize(canvas, ratio);
    const radius = width / 3.4;
    columns = clamp(Math.round(2.84 * radius), 320, 1000);
    gl.viewport(0, 0, canvas.width, canvas.height);
    gl.uniform1i(locations.columns, columns);
    gl.uniform1f(locations.scale, ratio * clamp(Math.sqrt(radius / 220), 0.7, 1.25));
  }
  build();
  canvas.addEventListener('webglcontextlost', (event) => event.preventDefault());
  canvas.addEventListener('webglcontextrestored', () => {
    build();
    size(Math.min(devicePixelRatio, 2));
  });
  return {
    resize: size,
    draw(time, beat, zone) {
      if (gl.isContextLost()) return;
      gl.clear(gl.COLOR_BUFFER_BIT);
      gl.uniform1f(locations.clock, time);
      gl.uniform1f(locations.beat, beat);
      gl.uniform3fv(locations.zoneColor, accents.get(zone));
      gl.drawArrays(gl.POINTS, 0, columns * 19 * 4);
    },
  };
}

// A lighter renderer for systems where GPU rendering is disabled.
function createCanvasHalo(canvas) {
  const ctx = canvas.getContext('2d');
  let radius;
  return {
    resize(ratio) {
      resize(canvas, ratio);
      radius = canvas.width / 3.4;
    },
    draw(time, beat, zone) {
      ctx.clearRect(0, 0, canvas.width, canvas.height);
      ctx.globalCompositeOperation = 'lighter';
      const center = canvas.width / 2;
      const count = Math.round(clamp(radius * 1.9, 240, 720));
      for (let row = 0; row < 42; row++) {
        const layer = (Math.floor(row / 14) * tau) / 3;
        const strand = (row % 14) / 6.5 - 1;
        const size = Math.max(0.9, radius / 195);
        const colored = zone.start && row >= 14 && row < 28;
        ctx.fillStyle = colored ? zone.color + 'a0' : row % 3 ? '#ff163d88' : '#ff666a91';
        for (let column = 0; column < count; column++) {
          const a = (tau * (column + row * 0.42)) / count;
          const wave = 0.04 * Math.sin(4 * a - 0.7 * time) + 0.02 * Math.sin(7 * a + time);
          const fold =
            0.088 * Math.sin(3 * a + 0.67 * time + layer + 1.42 * strand) +
            0.09 * strand * Math.cos(2 * a - 0.38 * time + layer);
          const r = radius * (1 + wave + fold + 0.032 * beat + (colored ? 0.071 : 0));
          ctx.fillRect(center + r * Math.cos(a), center - r * Math.sin(a), size, size);
        }
      }
    },
  };
}

// A smooth, stylized heartbeat assembled from short, localized pulses. The
// shape repeats once per beat; x is the position within the beat, 0 at the R peak.
function pulseShape(phase, wide = false) {
  const x = phase - Math.floor(phase + 0.5);
  const bell = (center, width) => Math.exp(-(((x - center) / width) ** 2));
  const k = wide ? 1.3 : 1;
  return (
    0.126 * bell(wide ? -0.19 : -0.16, 0.049 * k) -
    0.14 * bell(wide ? -0.04 : -0.037, 0.017 * k) +
    bell(0, 0.0145 * k) -
    0.37 * bell(wide ? 0.036 : 0.034, 0.023 * k) +
    0.23 * bell(wide ? 0.25 : 0.235, 0.077 * k)
  );
}

// Scrolling trace for the browser: the stylized beat glides past, with its
// cadence driven by the displayed BPM.
function createScrollingTrace(canvas, aura) {
  const ctx = canvas.getContext('2d');
  let width, height, radius, center, gradient, beatWidth, amplitude;
  return {
    resize(ratio) {
      ({ width, height } = resize(canvas, ratio));
      ctx.setTransform(ratio, 0, 0, ratio, 0, 0);
      const rect = aura.getBoundingClientRect();
      const separateTrace = matchMedia('(max-aspect-ratio: 9/10)').matches;
      center = height / 2;
      radius = rect.width / 3.4;
      amplitude = Math.min(height * 0.3875, width * 0.09);
      beatWidth = Math.max(
        65,
        Math.min(width * (separateTrace ? 0.273 : 0.17), canvas.parentElement.clientHeight * 0.325)
      );
      const middle = width / 2;
      const stop = (x) => clamp(x / width, 0, 1);
      gradient = ctx.createLinearGradient(0, 0, width, 0);
      gradient.addColorStop(0, '#ff23393a');
      gradient.addColorStop(0.11, '#ff2c40');
      if (!separateTrace) {
        gradient.addColorStop(stop(middle - radius * 1.17), '#ff3b4d');
        gradient.addColorStop(stop(middle - radius * 0.91), '#ff314000');
        gradient.addColorStop(stop(middle + radius * 0.91), '#ff314000');
        gradient.addColorStop(stop(middle + radius * 1.17), '#ff3b4d');
      }
      gradient.addColorStop(0.89, '#ff2c40');
      gradient.addColorStop(1, '#ff23393a');
    },
    draw(phase, running) {
      ctx.clearRect(0, 0, width, height);
      if (!running) return;
      const line = new Path2D();
      const anchor = width / 2 + radius;
      for (let x = 0; x <= width + 1; x += 0.75) {
        const offset = (x - anchor) / beatWidth + phase;
        const wave = pulseShape(offset);
        const variation = 0.95 + 0.08 * Math.sin(1.34 * offset);
        const baseline = 0.011 * Math.sin(18 * offset) + 0.006 * Math.sin(offset * 31.5);
        const y = center - amplitude * (variation * wave + baseline);
        line.lineTo(x, y);
      }
      ctx.lineCap = 'round';
      ctx.lineJoin = 'round';
      ctx.strokeStyle = gradient;
      for (const [weight, opacity] of [
        [13, 0.035],
        [6, 0.09],
        [1.8, 1],
      ]) {
        ctx.lineWidth = weight;
        ctx.globalAlpha = opacity;
        ctx.stroke(line);
      }
      ctx.globalAlpha = 1;
    },
  };
}

// Monitor-style sweep: a bright point draws the beat from left to right at a
// constant speed, with an erase gap ahead of it, and wraps around.
function createTrace(canvas, aura) {
  const ctx = canvas.getContext('2d');
  let width, height, radius, center, gradient, amplitude, pxPerSecond;
  let columns = new Float32Array(0);
  let head = 0;
  let lastPhase = null;
  function clear() {
    columns.fill(NaN);
    head = 0;
    lastPhase = null;
  }
  return {
    resize(ratio) {
      ({ width, height } = resize(canvas, ratio));
      ctx.setTransform(ratio, 0, 0, ratio, 0, 0);
      const rect = aura.getBoundingClientRect();
      const separateTrace = matchMedia('(max-aspect-ratio: 9/10)').matches;
      center = height / 2;
      radius = rect.width / 3.4;
      amplitude = Math.min(height * 0.3875, width * 0.09);
      // Roughly a bedside monitor's 25 mm/s: a resting beat spans about 100 px.
      pxPerSecond = clamp(width / 3.6, 95, 220);
      const middle = width / 2;
      const stop = (x) => clamp(x / width, 0, 1);
      gradient = ctx.createLinearGradient(0, 0, width, 0);
      gradient.addColorStop(0, '#ff23393a');
      gradient.addColorStop(0.06, '#ff2c40');
      if (!separateTrace) {
        gradient.addColorStop(stop(middle - radius * 1.17), '#ff3b4d');
        gradient.addColorStop(stop(middle - radius * 0.91), '#ff314000');
        gradient.addColorStop(stop(middle + radius * 0.91), '#ff314000');
        gradient.addColorStop(stop(middle + radius * 1.17), '#ff3b4d');
      }
      gradient.addColorStop(0.94, '#ff2c40');
      gradient.addColorStop(1, '#ff23393a');
      columns = new Float32Array(Math.max(2, Math.ceil(width)));
      clear();
    },
    draw(phase, running, elapsed) {
      ctx.clearRect(0, 0, width, height);
      if (!running) {
        clear();
        return;
      }
      const length = columns.length;
      if (lastPhase === null) lastPhase = phase;
      const beats = phase - lastPhase;
      const distance = Math.min(elapsed * pxPerSecond, length - 1);
      const steps = Math.max(1, Math.ceil(distance));
      for (let i = 1; i <= steps; i++) {
        const fraction = i / steps;
        const at = lastPhase + beats * fraction;
        const column = Math.floor(head + distance * fraction) % length;
        const baseline = 0.011 * Math.sin(18 * at) + 0.006 * Math.sin(at * 31.5);
        columns[column] = center - amplitude * (pulseShape(at, true) + baseline);
      }
      head = (head + distance) % length;
      lastPhase = phase;
      const gap = Math.round(clamp(width * 0.07, 22, 60));
      const headColumn = Math.floor(head);
      for (let i = 1; i <= gap; i++) columns[(headColumn + i) % length] = NaN;

      const line = new Path2D();
      let pen = false;
      for (let x = 0; x < length; x++) {
        const y = columns[x];
        if (Number.isNaN(y)) {
          pen = false;
          continue;
        }
        if (pen) line.lineTo(x, y);
        else line.moveTo(x, y);
        pen = true;
      }
      ctx.lineCap = 'round';
      ctx.lineJoin = 'round';
      ctx.strokeStyle = gradient;
      for (const [weight, opacity] of [
        [13, 0.035],
        [6, 0.09],
        [1.8, 1],
      ]) {
        ctx.lineWidth = weight;
        ctx.globalAlpha = opacity;
        ctx.stroke(line);
      }
      // The drawing point: a hot white dot with a red halo.
      const headY = columns[headColumn];
      if (!Number.isNaN(headY)) {
        ctx.globalAlpha = 0.5;
        ctx.fillStyle = '#ff3b4d';
        ctx.beginPath();
        ctx.arc(headColumn, headY, 7, 0, tau);
        ctx.fill();
        ctx.globalAlpha = 1;
        ctx.fillStyle = '#ffffff';
        ctx.beginPath();
        ctx.arc(headColumn, headY, 2.6, 0, tau);
        ctx.fill();
      }
      ctx.globalAlpha = 1;
    },
  };
}

function createHistory(canvas, zones, records) {
  const ctx = canvas.getContext('2d');
  let width, height;
  let cursor = null;
  canvas.addEventListener('pointermove', (event) => {
    cursor = event.offsetX;
  });
  canvas.addEventListener('pointerleave', () => {
    cursor = null;
  });
  canvas.addEventListener('pointerup', (event) => {
    if (event.pointerType === 'touch') cursor = null;
  });

  function draw(samples, now, active, peaks = []) {
    const compact = height < 94;
    const bottom = height - (compact ? 22 : 36);
    const top = compact ? 7 : 20;
    if (bottom <= top || width < 80) return;
    const left = width < 400 ? 27 : 34,
      right = width - 15;
    const plotWidth = right - left;
    const xAt = (seconds) => right - ((now - seconds) * plotWidth) / secondsShown;
    const visible = samples.filter((sample) => sample.time >= now - secondsShown);
    // Fit every reading on screen plus the session markers, which may sit off
    // the window. Before a session starts the markers are empty.
    const rates = visible.map((sample) => sample.bpm);
    if (records.low) rates.push(records.low.bpm);
    if (records.high) rates.push(records.high.bpm);
    const low = rates.length ? Math.min(...rates) : 60;
    const high = rates.length ? Math.max(...rates) : 90;
    const mid = Math.round((high + low) / 10) * 5;
    const halfRange = Math.max(mid - low, high - mid);
    const step = Math.max(10, Math.ceil((halfRange + 1) / 5) * 5);
    const floor = Math.max(0, mid - step);
    const yAt = (bpm) => bottom - ((bpm - floor) * (bottom - top)) / (step * 2);

    ctx.clearRect(0, 0, width, height);
    // A vertical gradient with abrupt stops splits even a single jump across
    // several zones. Place the boundary halfway between integer readings.
    const stroke = ctx.createLinearGradient(0, bottom, 0, top);
    let color = zoneFor(floor, zones).color;
    stroke.addColorStop(0, color);
    for (const zone of zones) {
      const offset = (zone.start - 0.5 - floor) / (2 * step);
      if (offset <= 0 || offset >= 1) continue;
      stroke.addColorStop(offset, color);
      color = zone.color;
      stroke.addColorStop(offset, color);
    }
    stroke.addColorStop(1, color);
    const fill = ctx.createLinearGradient(left, 0, right, 0);
    for (const sample of samples) {
      const offset = clamp((xAt(sample.time) - left) / plotWidth, 0, 1);
      fill.addColorStop(offset, zoneFor(sample.bpm, zones).color);
    }
    ctx.save();
    ctx.beginPath();
    ctx.rect(left, 0, plotWidth + 1, bottom + 1);
    ctx.clip();
    ctx.lineWidth = 2;
    ctx.lineJoin = 'round';
    ctx.strokeStyle = stroke;
    const fade = ctx.createLinearGradient(0, top, 0, bottom);
    fade.addColorStop(0, '#00000039');
    fade.addColorStop(0.65, '#00000016');
    fade.addColorStop(1, '#00000000');
    ctx.fillStyle = fade;

    // Never join points across a break in the Bluetooth stream.
    const curve = new Path2D();
    let line;
    let firstX;
    for (let i = 0; i < samples.length; i++) {
      const { time, bpm, breakBefore } = samples[i];
      const x = xAt(time),
        y = yAt(bpm);
      const previous = samples[i - 1];
      const next = samples[i + 1];
      if (!previous || breakBefore || time - previous.time > maxGap) {
        firstX = x;
        line = new Path2D();
        line.moveTo(x, y);
      } else {
        const previousX = xAt(previous.time);
        const half = (x - previousX) * 0.37;
        line.bezierCurveTo(previousX + half, yAt(previous.bpm), x - half, y, x, y);
      }
      if (!next || next.breakBefore || next.time - time > maxGap) {
        if (x === firstX) {
          line.arc(x, y, 1.4, 0, tau);
        }
        curve.addPath(line);
        line.lineTo(x, bottom);
        line.lineTo(firstX, bottom);
        line.closePath();
        ctx.fill(line);
      }
    }
    // Tint the fading area under the curve, leaving gaps transparent.
    ctx.globalCompositeOperation = 'source-in';
    ctx.fillStyle = fill;
    ctx.fillRect(left, top, plotWidth, bottom - top);
    ctx.globalCompositeOperation = 'source-over';
    ctx.stroke(curve);
    ctx.restore();

    ctx.globalCompositeOperation = 'destination-over';
    ctx.font = (width < 400 || compact ? '10px' : '12px') + ' ui-monospace, "SF Mono", Menlo, monospace';
    ctx.textBaseline = 'middle';
    ctx.textAlign = 'left';
    ctx.fillStyle = '#928f95';
    ctx.strokeStyle = '#ffffff13';
    ctx.lineWidth = 1;
    ctx.setLineDash([3, 5]);
    for (let index = 0; index <= 2; index++) {
      const bpm = floor + step * index;
      const y = Math.round(yAt(bpm)) + 0.5;
      ctx.beginPath();
      ctx.moveTo(left, y);
      ctx.lineTo(right, y);
      ctx.stroke();
      if (rates.length && (height > 90 || index !== 1)) ctx.fillText(bpm, 0, y);
    }
    ctx.setLineDash([]);
    const ticks = width > 640 ? 6 : width < 310 ? 2 : 4;
    for (let index = 0; index <= ticks; index++) {
      const x = left + (plotWidth * index) / ticks;
      ctx.textAlign = index === 0 ? 'left' : 'center';
      const seconds = (secondsShown * (ticks - index)) / ticks;
      ctx.fillText(seconds === 0 ? 'Now' : '−' + seconds + 's', x, height - 6);
    }
    ctx.globalCompositeOperation = 'source-over';
    // Detected efforts: a small marker on the top edge at each set start.
    ctx.fillStyle = '#ffffffb3';
    for (const peak of peaks) {
      const x = xAt(peak.time);
      if (x < left || x > right) continue;
      ctx.beginPath();
      ctx.moveTo(x - 4, top - 2);
      ctx.lineTo(x + 4, top - 2);
      ctx.lineTo(x, top + 4);
      ctx.closePath();
      ctx.fill();
    }
    if (!rates.length) return;

    const latest = visible.at(-1);
    if (active && latest && now - latest.time <= maxGap) {
      const currentColor = zoneFor(latest.bpm, zones).color;
      const x = xAt(latest.time),
        y = yAt(latest.bpm);
      for (const [r, color] of [
        [10, currentColor + '33'],
        [4, currentColor],
      ]) {
        ctx.fillStyle = color;
        ctx.beginPath();
        ctx.arc(x, y, r, 0, tau);
        ctx.fill();
      }
    }

    // A chevron at the left edge denotes a record older than the plotted minute.
    function mark(sample, direction) {
      const x = xAt(sample.time);
      const y = yAt(sample.bpm);
      const earlier = x < left;
      const color = zoneFor(sample.bpm, zones).color;
      ctx.save();
      ctx.beginPath();
      if (earlier) {
        ctx.moveTo(left + 5, y - 4);
        ctx.lineTo(left + 1, y);
        ctx.lineTo(left + 5, y + 4);
      } else {
        ctx.arc(x, y, 4.5, 0, tau);
        ctx.fillStyle = '#09090a';
        ctx.fill();
      }
      ctx.lineWidth = 2;
      ctx.strokeStyle = color;
      ctx.stroke();
      if (!compact) {
        ctx.font = '600 12px ui-monospace, "SF Mono", Menlo, monospace';
        ctx.lineJoin = 'round';
        ctx.lineWidth = 4;
        ctx.strokeStyle = '#070708';
        ctx.fillStyle = color;
        const label = (high === low ? '' : direction < 0 ? '↑' : '↓') + sample.bpm;
        const labelX = clamp(x, left + 15, right - 14);
        const labelY = y + direction * 14;
        ctx.strokeText(label, labelX, labelY);
        ctx.fillText(label, labelX, labelY);
      }
      ctx.restore();
    }
    if (records.high) mark(records.high, -1);
    if (records.low && high !== low) mark(records.low, 1);
    if (!visible.length || cursor === null || cursor < left || cursor > right + 10) return;
    const closest = visible.reduce((a, b) =>
      Math.abs(xAt(a.time) - cursor) < Math.abs(xAt(b.time) - cursor) ? a : b
    );
    const x = xAt(closest.time),
      y = yAt(closest.bpm);
    if (Math.abs(x - cursor) > 18) return;
    ctx.fillStyle = '#fff';
    ctx.beginPath();
    ctx.arc(x, y, 3.5, 0, tau);
    ctx.fill();
    const labelX = clamp(x, left + 32, right - 30);
    const labelY = y < 30 ? y + 21 : y - 20;
    ctx.fillStyle = '#f5f3f4';
    ctx.beginPath();
    ctx.roundRect(labelX - 34, labelY - 11, 68, 22, 10);
    ctx.fill();
    ctx.fillStyle = '#161416';
    ctx.fillText(closest.bpm + ' bpm', labelX, labelY);
  }
  return {
    resize(ratio) {
      ({ width, height } = resize(canvas, ratio));
      ctx.setTransform(ratio, 0, 0, ratio, 0, 0);
    },
    draw,
  };
}

export function createMonitor(zones, records, options = {}) {
  const particles = document.getElementById('particles');
  const halo = createHalo(particles, zones);
  // The app shows a monitor sweep; the browser keeps the scrolling trace.
  const trace = (options.sweep ? createTrace : createScrollingTrace)(
    document.getElementById('trace'),
    particles.parentElement
  );
  const history = createHistory(document.getElementById('history'), zones, records);
  const heart = document.querySelector('.heart');
  const reduced = matchMedia('(prefers-reduced-motion: reduce)');
  let lastDraw,
    wasActive,
    lastZone,
    clock = 0,
    phase = 0,
    chartTime = 0;
  function layout() {
    const ratio = Math.min(devicePixelRatio, 2);
    halo.resize(ratio);
    trace.resize(ratio);
    history.resize(ratio);
    lastDraw = undefined;
    chartTime = 0;
  }
  layout();
  new ResizeObserver(layout).observe(document.getElementById('monitor'));
  reduced.addEventListener('change', layout);
  return (now, rate, samples, peaks) => {
    const elapsed = lastDraw === undefined ? 0 : Math.min(0.1, now - lastDraw);
    const active = Boolean(rate);
    const zone = zoneFor(rate, zones);
    const changed = wasActive !== active || lastZone !== zone;
    if (!reduced.matches || lastDraw === undefined || changed) {
      if (!reduced.matches) clock += elapsed;
      if (rate && !reduced.matches) phase = (phase + (elapsed * rate) / 60) % 10000;
      const beat = rate ? Math.exp(-((((phase % 1) - 0.1) / 0.105) ** 2)) : 0;
      halo.draw(clock, beat, zone);
      trace.draw(phase, active, reduced.matches ? 0 : elapsed);
      heart.style.transform = 'scale(' + (1 + 0.18 * beat) + ')';
      lastDraw = now;
    }
    if (now - chartTime > (reduced.matches ? 0.5 : 0.05) || !chartTime || changed) {
      history.draw(samples, now, active, peaks);
      chartTime = now;
    }
    wasActive = active;
    lastZone = zone;
  };
}
