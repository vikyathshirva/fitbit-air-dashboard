# Data model · 001 Health companion

SwiftData models in `Companion.store` (App Group container). Dates are `Date`; energies kcal; masses grams; sodium mg.

## Food

**Meal** — id, loggedAt, kind (breakfast | lunch | dinner | snack | other), sourceText, attachmentNote, provider, requestId, items [FoodItem], healthSampleIds [String], notes.

**FoodItem** — id, name, portionText ("1 wrap", "250 ml"), portionGrams?, kcal, protein, carbs, fat, fibre?, sugar?, sodium?, confidence (high | medium | low), check (Bool, out of bounds), edited (Bool).

**DayTarget** — day (yyyy-mm-dd), kcalTarget, proteinTarget, goalOffset (kcal/day, negative for deficit), activityFactor. One row per day; new days copy the latest.

**ProfileExtra** — age, sex (female | male | unspecified), heightCm, sleepNeedHours (default 7.5). Stored under `companion.profile`, separate from the web app's profile.

## Health

**HealthSample** — day, type (steps | distance | hrvSDNN | restingHR | sleepAsleep | sleepInBed | bedtime | activeEnergy | workoutMinutes), value, source ("Apple Watch", "iPhone", "Pulse", "manual"), fetchedAt. One row per day and type.

**DayMetrics** — day, load, acuteEWMA, chronicEWMA, acwr?, monotony?, strain?, zone3Minutes, sessionKcal, stepKcal, restingKcalSoFar, intakeKcal, protein, carbs, fat.

**GTGScore** — day, score, band (push | maintain | easy | rest), confidence (high | medium | low), components { hrv?, restingHR?, sleep?, load? } each 0–100, adjustments { yesterday, checkIn }, reason, computedAt.

**SleepScore** — day, score, asleepHours, inBedHours, efficiency, bedtime, consistent (Bool), source.

**CheckIn** — day, energy 1–5, soreness 1–5, note.

## Train

**Plan** — id, name, goal, createdAt, provider, requestId, weeks [PlanWeek], active (Bool), sourcePrompt.

**PlanWeek** — index, days [PlanDay].

**PlanDay** — weekday (1–7), focus, exercises [Exercise], completedAt?.

**Exercise** — id, name, order, prescriptions [Prescription], notes, targetZone? (1–3), targetRPE?.

**Prescription** — setIndex, reps (or seconds), loadNote ("moderate", "+2.5 kg"), restSeconds.

**SetLog** — id, exerciseId, planDayId, sessionEnded (links the Pulse session by its `ended` ms), setIndex (Pulse set number when detected), reps?, weightKg?, seconds?, peakBPM?, toTarget?, rest?, drop?, loggedAt, detected (Bool).

**ExercisePerformance** (derived, cached per session) — exerciseId, sessionEnded, setsDone, setsPrescribed, volume (Σ reps × kg), peakBPM, meanToTarget, recoveryDriftPercent.

## Factory

**AIRequest** — id, intent, provider, createdAt, promptBytes, attachmentKinds, status (pending | ok | invalid | failed | cancelled), error?.

**AIResponse** — requestId, receivedAt, raw (redacted of profile numbers), decodedOK, cardType.

Prompt logs are kept 7 days then deleted.

## Settings (UserDefaults, `companion.*`)

provider (shortcut | openai | local), shortcutName ("Pulse Ask"), openaiModelFood, openaiModelPlan, writeMealsToHealth (Bool), writeSessionsToHealth (Bool), healthAuthorised (Bool), lastStepsRefresh.
