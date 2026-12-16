# Research · 001 Health companion

Decisions with the alternatives considered. Sources are the ones consulted while planning; verify before relying on a number.

## AI provider

**Decision:** ChatGPT through the Shortcuts "Ask ChatGPT" action with an x-callback-url round trip, as the default; OpenAI API key as the second provider; Sign in with ChatGPT when OpenAI opens it to this app; local model later.

- The ChatGPT iOS app exposes Shortcuts actions that run on the user's subscription ([Engadget](https://engadget.com/chatgpt-for-ios-gets-support-for-siri-and-shortcuts-095557134.html), [MacRumors](https://www.macrumors.com/2024/11/25/openai-searchgpt-shortcuts-app/)). Whether the action accepts an image input is unverified: spike S2.
- Sign in with ChatGPT lets Plus/Pro subscribers spend plan allowance inside third-party apps with per-app caps, but developer access is limited and commercial apps need approval ([OpenAI help](https://help.openai.com/en/articles/20001410-sign-in-with-chatgpt), [cookbook](https://developers.openai.com/cookbook/topic/sign-in-with-chatgpt)). The `Provider` protocol leaves room for it.
- Apple's on-device Foundation Models need Apple Intelligence hardware (iPhone 15 Pro and later); neither test phone qualifies, so the local tier means a bundled model (spec 002).

## Structured output

**Decision:** one JSON schema per intent, embedded in the prompt and enforced by the validator; the API provider additionally uses the model's JSON schema mode. Rationale: the shortcut route has no schema mode, so validation in the app is the real guarantee, and it must exist anyway (constitution 3).

## Images and PDFs on a text-only transport

**Decision:** extract text on device: Vision `VNRecognizeTextRequest` for photos (labels, menus, receipts), PDFKit for PDFs. Plate photos without text need a vision-capable provider and are routed to the API provider when configured, otherwise the app asks for a description.

## Storage

**Decision:** SwiftData (iOS 17) in the App Group container for the new entities; UserDefaults `companion.*` for settings; Keychain for the API key. Alternatives: GRDB (extra dependency), plain JSON files (fine for meals, poor for plan/set queries).

## Readiness score basis

The GTG score follows the practice of comparing each marker with the individual's own rolling baseline and combining markers with weights, as consumer readiness scores and the training-monitoring literature do. Anchors used for the design:

- Weekly (7-day) rolling HRV averages are more reliable than single days for guiding training (Plews et al., 2013; Buchheit, 2014 review).
- HRV-guided training studies adjust the day's intensity when HRV falls below the baseline band (Kiviniemi et al., 2007; Vesterinen et al., 2016).
- Exponentially weighted acute and chronic loads are preferred over rolling averages for the acute:chronic ratio (Williams et al., 2017); the ratio itself is contested as a predictor of injury (Impellizzeri et al., 2020), so it is used as a guard band, not a forecast.
- Monotony and strain (Foster, 1998) flag weeks with no easy days.
- Sleep scoring from duration against need, efficiency and regularity follows the components used in consumer sleep scores and the sleep-regularity literature.

Caveats to show in the app: the score is an estimate for training decisions, not a health measurement; it is only as good as the inputs present; with only Pulse sessions (no watch) it mostly reflects load.

## HealthKit on the two phones

- iPhone pedometer steps and distance: both phones.
- HRV (SDNN), resting HR, sleep stages, active energy, watch workouts: only the iPhone 12 paired with the Apple Watch.
- Fitbit does not write to Apple Health on iOS; out of scope.

## Food numbers

- Language-model estimates typically land within 20–30% of reference values for common meals and worse for restaurant dishes; hence editable portions, confidence marks and the bounds in the validator.
- For the local tier, a trimmed USDA FoodData Central subset (a few thousand foods, ~20 MB SQLite) supplies reproducible numbers; the model only parses and matches.
