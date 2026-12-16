# Quickstart · 001 Health companion

## Branch

```
git checkout health-companion
cd ios && xcodegen generate
```
Installs from this branch replace the app on the phone (same bundle id). To go back:
```
git checkout main && cd ios && xcodegen generate   # then build and install as usual
```
The main app ignores the companion store, so sessions, profile and zones are untouched either way.

## The "Pulse Ask" shortcut (ChatGPT subscription route)

Create once in the Shortcuts app (iPhone or Mac):
1. New shortcut, name **Pulse Ask**. Turn on "Receive input from" with **Text**.
2. Add **Ask ChatGPT**, text = Shortcut Input. (Optional: turn off "Start new chat" so follow-ups share context.)
3. Add **Stop and Output**, output = the ChatGPT result.
4. Done. The app opens it with `shortcuts://x-callback-url/run-shortcut?name=Pulse%20Ask&input=text&text=…&x-success=pulseapp://ai/ok` and reads the result from the callback.

Spike S2 checks whether Ask ChatGPT accepts an image as input; if it does, step 2 gets a "Get File" from Pulse's folder in Files.

## Simulator

Launch arguments: `-companionDemo` seeds a week of meals, Health samples, a plan and scores; `-fakeProvider` answers requests from canned replies in `PulseTests/Fixtures/`.

## Device checklist per phase

1. Food: log a typed meal via the shortcut; log a nutrition-label photo; log a PDF menu page; edit a portion; delete a meal; confirm in the Health app.
2. Health: steps match the Health app; on the iPhone 12, HRV, resting HR and sleep rows fill; on the 13 Pro they say not available.
3. Scores: GTG shows a band and reason; sleep score appears on the 12.
4. Train: create a plan; run a Sets-mode session with three sets; sets attach to exercises; performance shows peak BPM and rest to ready.
5. Widgets: add GTG and Food widgets; values match the tabs.
