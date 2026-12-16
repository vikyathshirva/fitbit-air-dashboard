# Feature 001 · Health companion

Branch: `health-companion` · Status: draft · Owner: Vikyath

## Summary

Pulse grows from a heart rate monitor into a daily training companion: open
the app and see your heart rate as now; log what you eat by chatting; see the
metrics that matter (HRV, resting heart rate, steps, load, sleep, intake) and
one readiness number, the **GTG score**; import a workout plan from a prompt
and log sets against it, so performance and heart rate line up over weeks.
Every AI request goes through a prompt factory that constrains what comes
back, and ChatGPT runs on the user's own subscription.

## User scenarios

### P1 · Open and monitor (unchanged)
1. I open Pulse and the monitor appears exactly as today.
2. The header also shows today's steps.
3. A **Plan** button sits on top. With a plan it opens today's routine; without one it shows "No plan yet · Create one".

### P1 · Log food by chat
1. I open the **Food** tab and type "chicken shawarma wrap and a mango lassi", or add a photo, a camera shot of a label or menu, or a PDF.
2. Within ~10 s I get item cards: name, portion, kcal, protein, carbs, fat, fibre, sugar, sodium, each with a confidence mark.
3. I fix a portion with a tap, then **Log**. The day view updates: eaten, burned, deficit or surplus, and "you can still eat N kcal today".
4. The meal is written to Apple Health as dietary energy and macros.

### P1 · Health tab and GTG
1. I open **Health** and see the GTG score (0–100, band Push / Maintain / Easy / Rest) with one line explaining it and its confidence.
2. Below: HRV, resting HR, steps, training balance, sleep score, intake vs burn, each with a 7-day trend and what it is measured by.
3. Inputs the phone cannot measure are shown as "not available on this setup", not as zero.

### P2 · Plan and train
1. In **Train** I tap Create plan, describe my goal ("4 days a week, hypertrophy, dumbbells and a bench, 45 min"), and get a structured week back as a plan card.
2. I accept it; today's routine lists exercises with sets, reps and rest.
3. During a Pulse session in Sets mode each set, detected or logged, attaches to the current exercise with reps and weight I enter.
4. After the session each exercise shows peak BPM, rest to ready and recovery drift; over weeks it shows the trend.
5. I can ask for an adjustment ("next week felt too hard") and get a plan-adjust card that changes only what it says.

### P2 · Sleep
1. With a watch, sleep from Apple Health gives a sleep score (duration against need, efficiency, consistency) that feeds the GTG score.
2. Without a watch the sleep row says what is missing and offers a manual bedtime/wake entry.

### P3 · Widgets
1. A GTG widget and a food-balance widget, Home Screen and Lock Screen sizes.

## Functional requirements

| ID | Requirement | Acceptance |
|----|-------------|------------|
| FR-001 | The monitor screen and the Live Activity behave exactly as on `main`. | Existing manual checks pass; no diff in `public/`. |
| FR-002 | Steps today come from HealthKit (phone pedometer), refreshed on foreground and every 60 s while active. | Header shows the same value as the Health app within 1%. |
| FR-003 | A Food chat accepts text, photos, camera and PDF. | Each input type produces item cards or a typed error card. |
| FR-004 | Photos and PDFs that contain text are OCR'd / extracted on device, so text-only providers still work. | A photo of a nutrition label logs the printed values. |
| FR-005 | Every AI reply is validated against its contract schema; invalid replies are retried once with the error, then shown as a failure card. | Fuzz test with 50 malformed replies renders no raw text. |
| FR-006 | Food items are bounded: 0–3000 kcal per item, macros ≤ portion mass, sodium ≤ 10 g. Out-of-bound values are flagged for the user. | Unit tests. |
| FR-007 | Meals persist locally and are written to Apple Health (dietary energy, protein, carbohydrates, fat, fibre, sugar, sodium). Deleting a meal deletes the Health samples. | Health app shows the entries. |
| FR-008 | The day view shows intake, burn, balance against a target, and remaining kcal. Burn = resting energy for the day so far + Pulse session energy + step energy. | Matches the formula in plan.md on a fixture day. |
| FR-009 | Targets: daily kcal and protein, from profile (adds age, sex, height) or set by hand; goal deficit/surplus per day. | Settings sheet; defaults documented. |
| FR-010 | Health tab reads HRV (SDNN), resting HR, sleep, workouts, active energy from HealthKit when present. | Each row states its source or "not available on this setup". |
| FR-011 | GTG score per the algorithm in plan.md, recomputed on foreground and after each session, with a reason and a confidence. | Fixture days produce the expected scores (tests). |
| FR-012 | Sleep score per plan.md; manual entry when no sleep data. | Fixture nights produce the expected scores. |
| FR-013 | A plan is created from a prompt and stored as weeks → days → exercises → prescriptions. | Plan card renders the contract example. |
| FR-014 | Sets from Pulse sessions attach to exercises; manual reps/weight entry per set. | A Sets-mode session with 3 sets shows 3 logged sets under the right exercises. |
| FR-015 | Exercise performance history: peak BPM, rest to ready, recovery drift per session, trend across sessions. | Detail screen with a chart. |
| FR-016 | Provider setting: ChatGPT shortcut (default), OpenAI API key, local model (later). Switching providers changes nothing else. | Same template produces the same card via two providers. |
| FR-017 | All new data lives in its own store and settings keys, so `main` builds ignore it. | Reinstalling `main` keeps sessions, profile and zones. |
| FR-018 | Pulse sessions are written to Apple Health as workouts with heart rate samples (opt-in). | Health app shows the workout. |

## Non-functional

- Performance: new tabs are native SwiftUI; the monitor's frame rate is unaffected (verify with the trace running while the Food tab logs).
- Privacy: the privacy page lists the AI provider path, Health usage and that prompts contain profile and recent sessions. Nothing is uploaded except the AI request the user triggers.
- Offline: logging without a provider queues the text and shows "will ask when online"; Health, plan and metrics screens work offline.
- Accessibility: every card readable by VoiceOver; Dynamic Type up to XXL without clipping.
- App Review: the shortcut route is user-installed automation; the API key route stores the key in the Keychain; health content carries the estimate labels.

## Key entities

Meal, FoodItem, DayTarget, HealthSample (cached HealthKit reads), DayMetrics, GTGScore, SleepScore, Plan, PlanDay, Exercise, Prescription, SetLog, ExercisePerformance, AIRequest, AIResponse, Provider. Defined in data-model.md.

## Success criteria

- Logging a typed meal takes under 15 s end to end on the 13 Pro via the shortcut, under 5 s via the API.
- 20 everyday meals logged by hand against a reference database land within 25% kcal for 16 of them.
- GTG and sleep scores computed for 7 consecutive fixture days match the spec to the point.
- The monitor screen's frame time stays under 16 ms with a session running and the Food tab open (Instruments).
- `git checkout main` + reinstall shows the main app with all sessions intact.

## Assumptions and open questions

- A1: the ChatGPT app's Shortcuts action accepts text and returns text; whether it accepts an image is unknown until spike S2.
- A2: Sign in with ChatGPT is not available to this app yet; the provider interface leaves room for it.
- A3: HRV, sleep and resting HR exist only on the iPhone 12 with the watch; the 13 Pro has steps and Pulse sessions only.
- A4: The Fitbit app does not write to Apple Health on iOS; Fitbit steps are out of scope.
- Q1: Should the branch build use a separate bundle id ("Pulse Lab") so both apps coexist? Default: no, same id, separate stores (see plan.md).
- Q2: Protein target default: 1.6 g/kg; confirm.

## Out of scope

Fitbit cloud data, social features, meal photos recognised without text (needs a vision-capable provider), medication or condition tracking, a chat history that is not tied to a template.
