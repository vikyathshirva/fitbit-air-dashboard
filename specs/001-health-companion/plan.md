# Implementation plan · 001 Health companion

Inputs: spec.md, constitution.md. Outputs: research.md, data-model.md, contracts/, quickstart.md, tasks.md.

## Branch and install strategy

- Work on `health-companion`, branched from `main` at f21f7c3. Installs on the phones come from this branch with the **same bundle id**; switching back is `git checkout main` and one install.
- Everything new is stored under separate keys and files: a SwiftData store `Companion.store` in the App Group container and UserDefaults keys prefixed `companion.`. The `main` app never reads them, so discarding the branch loses nothing the main app owns. (Alternative, deferred: a "Pulse Lab" bundle id so both apps coexist; costs a second App ID and App Group registration on the Personal Team.)
- The web dashboard is not modified except for one additive JS bridge message (set events), guarded so it is a no-op without the native handler.

## Architecture

```
ios/Pulse/
  Companion/
    Factory/
      Intent.swift             food, planCreate, planAdjust, question, other
      Template.swift           protocol: system text, schema, build(context,input), decode
      Templates/*.swift        one file per intent, text in contracts/prompts.md
      Validator.swift          schema decode, bounds, unit normalisation, retry policy
      Context.swift            profile, targets, today, last 7 sessions, plan week (compact JSON)
      PromptLog.swift          local log of requests/replies for debugging, redacted, 7 days
    Providers/
      Provider.swift           protocol: send(Request) async throws -> Response; capabilities (image, pdf)
      ShortcutProvider.swift   x-callback-url round trip through the Shortcuts app
      OpenAIProvider.swift     Responses API with the user's key from the Keychain; image + pdf
      LocalProvider.swift      stub now; MLX small model later (spec 002)
      Attachments.swift        Vision OCR for images, PDFKit text for PDFs, downscaling
    Health/
      HealthStore.swift        HealthKit authorisation, reads (steps, distance, HRV SDNN, resting HR,
                               sleep, workouts, active energy), writes (dietary, workouts)
      Metrics.swift            daily aggregation, 28-day baselines, z-scores
      GTG.swift                readiness score; Sleep.swift sleep score
    Food/
      FoodStore.swift          Meal/FoodItem persistence (SwiftData), targets, day balance
      FoodChatView.swift       chat with cards, attachments, log/edit
      DayView.swift            intake vs burn, remaining, macros
    Train/
      PlanStore.swift          Plan/Day/Exercise/Prescription; SetLog; ExercisePerformance
      TrainView.swift          plan, today's routine, set logging
      SessionLink.swift        receives set events from the web app and matches them to exercises
    Shell/
      RootView.swift           TabView: Monitor (existing WebMonitor), Food, Health, Train
      PlanButton.swift         overlay on the monitor header
      ProviderSettings.swift   provider choice, API key, targets, Health permissions
  ...existing files unchanged
ios/PulseWidgets/
  GTGWidget.swift, FoodWidget.swift (phase 5)
public/app.js                  +1 bridge message: {type:'set', ...} on set start/end (additive)
```

Monitor stays the web view. Tabs are a SwiftUI `TabView` around it; the web view is created once and kept alive across tab switches (it already is a `UIViewRepresentable`; hold it in a `@StateObject` holder so switching tabs does not reload it).

## Prompt factory

Request lifecycle: `Intent.classify(text)` (keyword rules first; a Create ML classifier in phase 2) → `Template.build(context, input, attachments)` → `Provider.send` → `Validator.decode` → on failure, one retry with `"Your previous reply failed validation: <error>. Reply with JSON only."` appended → `Card`.

Every template has: a system block (role, rules, the schema, "JSON only, no prose"), a context block (compact JSON from `Context`), the user block (text + extracted attachment text), and a decoder. Schemas are in contracts/ and are the single source for both the prompt text and the Swift `Decodable` types (kept in sync by a test that decodes each schema's example).

Validator bounds (food): kcal 0–3000 per item; protein+carbs+fat (g) ≤ 1.2 × portion grams when a mass is given; sodium ≤ 10 000 mg; confidence ∈ {high, medium, low}. Out of bounds marks the item "check" rather than dropping it.

Safety: templates forbid diagnosis and dosing; the question template must return `kind: "medical-referral"` for symptoms, medication or conditions, which the app renders as the fixed card. A deny list of condition/medication words on the input routes straight to that card without calling the provider.

## Providers

**ShortcutProvider** (default, uses the ChatGPT subscription):
- URL: `shortcuts://x-callback-url/run-shortcut?name=Pulse%20Ask&input=text&text=<prompt>&x-success=pulseapp://ai/ok&x-error=pulseapp://ai/err&x-cancel=pulseapp://ai/cancel`, with `rid=<uuid>` inside the prompt header and echoed in the reply.
- The "Pulse Ask" shortcut: Receive text → Ask ChatGPT (the text) → return result. Built once by the user from the instructions in quickstart.md, or installed from an iCloud link; `shortcuts sign` on the Mac can produce a shareable file.
- App registers the `pulseapp` URL scheme (`CFBundleURLTypes` in project.yml). Result arrives in `onOpenURL`; the request is matched by `rid`; a 60 s timeout fails the request.
- Prompt size: keep under 8 KB (URL safe); context is compact; attachment text is truncated to 4 KB with a note.
- Images and PDFs: converted to text on device first (OCR, PDF text). If the shortcut action turns out to accept images (spike S2), the image is written to the app's Documents (exposed to Files) and the shortcut reads it by path.

**OpenAIProvider**: Responses API, model configurable (default gpt-4.1-mini for food, gpt-4.1 for plans), JSON schema response format, images as base64 inputs, PDF as file input. Key in Keychain; never logged.

**LocalProvider**: phase 6 (separate spec 002): MLX Swift with a 1–1.5B instruct model + food database matching. Interface identical.

## HealthKit

Read: `stepCount`, `distanceWalkingRunning`, `heartRateVariabilitySDNN`, `restingHeartRate`, `heartRate`, `sleepAnalysis`, `activeEnergyBurned`, `workoutType`. Write: `dietaryEnergyConsumed`, `dietaryProtein`, `dietaryCarbohydrates`, `dietaryFatTotal`, `dietaryFiber`, `dietarySugar`, `dietarySodium`, workouts with HR samples (opt-in). Authorisation requested per tab on first use, not at launch. All reads cached in `HealthSample` rows per day so screens never block on HealthKit.

## Scores

**Daily load** (per day): Edwards points from Pulse sessions when a maximum BPM is set, else minutes × zone weight (Base 1, Z1 2, Z2 3, Z3 4) / 10; Apple Health workouts without Pulse data count minutes × 2 / 10.

**EWMA acute/chronic**: acute λ = 2/(7+1), chronic λ = 2/(28+1), updated daily; ACWR = acute / chronic when chronic > 0 and ≥ 14 days of history.

**Monotony** = mean(load, 7 d) / sd(load, 7 d); **strain** = sum(load, 7 d) × monotony.

**Baselines**: 28-day rolling mean and SD per input; an input counts once it has ≥ 7 days.

**Sub-scores (0–100)**:
- HRV: x = ln(SDNN); z = (mean7(x) − mean28(x)) / sd28(x); score = clamp(50 + 25 z).
- Resting HR: z = (today − mean28) / sd28; score = clamp(50 − 25 z).
- Sleep: duration ratio r = asleep / need (need 7.5 h default, editable); d = clamp(100 r); efficiency e = asleep / inBed; consistency c = 1 if |bedtime − median28 bedtime| ≤ 90 min else 0; score = 0.6 d + 0.3 (100 e) + 10 c.
- Load: ACWR in [0.8, 1.3] → 100; 1.3–1.5 → 100 → 60 linear; > 1.5 → 40; < 0.8 → 70; monotony > 2 → −10.
- Yesterday: −10 if yesterday had > 20 min in Zone 3 or load > 1.5 × 28-day daily mean (applies to the total, today only).
- Check-in (optional): energy and soreness 1–5 → (energy − soreness) × 2.5, ±10 max, to the total.

**GTG** = Σ wᵢ · scoreᵢ / Σ wᵢ over available inputs, weights HRV 0.30, sleep 0.30, load 0.25, RHR 0.15, then the yesterday and check-in adjustments, clamped 0–100. **Confidence** = Σ wᵢ available: ≥ 0.85 High, ≥ 0.55 Medium, else Low. **Band**: ≥ 75 Push, 55–74 Maintain, 40–54 Easy, < 40 Rest. **Reason**: the component furthest from 50, phrased from a fixed table ("HRV below your baseline", "short sleep", "load spiked this week"). With only load available (13 Pro, no watch) the score is shown with Low confidence and the rows explain why.

**Sleep score** is the sleep sub-score above, shown on its own with the night's figures.

Research basis and caveats: research.md.

## Food balance

- Resting energy: Mifflin–St Jeor from kg, cm, age, sex (profile gains cm, age, sex; optional, with "set up" prompts). Burned so far today = BMR × (hours elapsed / 24) + Σ Pulse session kcal above resting (session kcal − BMR × session hours) + steps × 0.00045 × kg (walking estimate) for steps outside sessions. When BMR inputs are missing, burn shows only the session and step parts and says so.
- Target: BMR × activity factor (1.4 default; 1.2–1.9 editable) + goal (−500 default) ; protein 1.6 g/kg.
- Remaining = target − intake; balance = intake − burned (negative is a deficit).

## Train

- Plan contract in contracts/plan.schema.json. A plan is a set of weeks; today's routine is the day whose weekday matches, or the next incomplete day.
- Set linking: the web app posts `{type:'set', phase:'start'|'end', index, peak, duration, toTarget, rest}` through `pulseLive`; `SessionLink` attaches each ended set to the current exercise (the first exercise with remaining prescribed sets, user can re-assign) and opens a quick reps/weight entry. Sets logged by hand outside Sets mode are plain entries.
- Performance per exercise per session: peak BPM, rest to ready, recovery drift, sets completed vs prescribed, weight × reps volume. Trend chart across sessions.
- Plan adjust: template takes the plan plus the last 7 days of performance and returns a list of edits (contracts/plan-adjust.schema.json) applied to a copy; the user confirms the diff.

## Testing

- Unit: validator bounds, every schema example decodes, GTG and sleep fixtures (7 days each), food balance fixture, EWMA/ACWR against hand-computed values, intent classification table.
- Simulator: `FakeProvider` replays canned replies; `-companionDemo` seeds a week of meals, metrics and a plan so each tab can be screenshotted.
- Device checklist per phase in quickstart.md (shortcut round trip, Health permissions, widget).

## Phases

1. Shell + factory + Food (shortcut provider, OCR/PDF text, Health writes, day view).
2. Health reads + Health tab + steps in the header + sessions to Health as workouts.
3. GTG and sleep scores.
4. Plan + Train + set linking + performance.
5. Widgets; OpenAI provider; provider settings polish.
6. (Spec 002) local model tier.
