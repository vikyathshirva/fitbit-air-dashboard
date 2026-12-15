# Pulse

A single-screen, local heart-rate monitor for the Fitbit Air. Start with `npm start`, then open [Pulse](http://127.0.0.1:4317/) in Chrome on your Mac.

1. On your phone, open **Google Health → Connections → Fitbit Air → Share heart rate → Get started**.
2. Choose **Connect Fitbit** in Pulse, select the band and confirm pairing.
3. When **Live** appears, the number and 60-second graph show Bluetooth readings. Press **F** to toggle full screen and **Esc** to exit.

Preview runs on illustrative data until pairing. The pulse animation is generated from BPM and drawn as a monitor-style sweep. It does not record an electrical ECG or show beat-to-beat rhythm. If the band reports lost contact or stops sending readings for six seconds, Pulse clears the current value and waits for a signal.

The graph legend controls the display ranges. Click it to edit the starting BPM of each zone. The initial settings are red below 100, blue for Zone 1 (100–119), green for Zone 2 (120–139) and amber for Zone 3 (140+). These are example colors and cutoffs, independent of Fitbit's personalized zones. The active zone appears under the digits and adds a matching strand to the red ring.

The numbers on the left show the high and low for the whole session. Each marker follows the most recent matching reading. A left-facing chevron means that reading is older than the minute on screen.

## Time in zones and estimated calories

Each timer in the graph legend covers the entire session. It shows minutes and seconds and adds hours when needed. The last valid reading counts until the next sample, a lost-contact notification or the six-second signal timeout, whichever happens first. While Pulse waits for a signal, time and calories pause. Changing the cutoffs recalculates all four timers for the current session.

Select the flame in the header to enter your weight in kilograms and resting heart rate in BPM. You can do this after you start recording. Pulse estimates calories for the entire session using your current settings. The demo uses illustrative readings and, until you enter your own values, an example weight of 70 kg and resting rate of 65 BPM. The live estimate requires your own inputs.

The estimate includes resting energy. For each interval, Pulse estimates metabolic equivalents (METs) with the [heart rate index equation](https://pubmed.ncbi.nlm.nih.gov/21364476/) and uses a minimum of one MET at or below your resting rate. It then multiplies METs by weight in kg and elapsed hours, following the [Compendium of Physical Activities](https://pacompendium.com/). This is a rough exercise estimate calculated in Pulse. [Individual accuracy varies](https://pmc.ncbi.nlm.nih.gov/articles/PMC7745899/).

## Session insights

Open **Insights** to see your tracked duration and time-weighted average BPM. In the iPhone app, Insights opens as a native sheet with the same metrics, the session control and your history. Preview shows a separate recovery example and uses 190 maximum BPM in the example profile. Pulse never infers your maximum from a session high.

- **Recovery** measures the change from your heart rate at exercise finish to your heart rate [one and two minutes later](https://pubmed.ncbi.nlm.nih.gov/39325720/). Press **R** when exercise ends or select **Start recovery** in Insights. Stay connected for both minutes. You can close the panel while the countdown runs. A down arrow means your rate fell and an up arrow means it rose. Compare similar exercise and cooldown routines. [Wrist readings can lag during transitions](https://pubmed.ncbi.nlm.nih.gov/37917971/).
- **Live effort** shows how much of your [heart rate reserve](https://pubmed.ncbi.nlm.nih.gov/39893599/) you are using. Set resting and known maximum BPM under **Insights → Heart rate profile**. The calculation is 100 × (current BPM − resting BPM) ÷ (maximum BPM − resting BPM). Pulse displays 0% below rest and flags a reading above your entered maximum.
- **Training load** uses [Edwards training impulse](https://doi.org/10.1093/eurheartj/ehaf1018). A known maximum BPM is enough to calculate it. Pulse awards [1 through 5 points per minute](https://pmc.ncbi.nlm.nih.gov/articles/PMC12418198/) starting at 50%, 60%, 70%, 80% and 90% of maximum BPM respectively, prorated for partial minutes. Below 50% the weight is zero. Pulse caps the weight at five. These bands are independent of the three color zones. Use the same maximum to compare sessions.

Recovery uses a clock that keeps running during signal gaps. Each checkpoint, including the finish, needs a reading at that moment or within the preceding two seconds. Missing checkpoints show **No data**. The app does not grade recovery or interpret it as a diagnosis.

## Apple Watch

The Pulse app for iPhone adds a **Fitbit | Watch** switch beside the connect button. Choose **Watch**, then **Connect Watch**. The iPhone launches Pulse on your Apple Watch, which runs a workout session so the watch samples heart rate about once a second and streams each reading to the phone. Everything else works the same: zones, timers, calories, recovery and training load use the watch readings in place of Bluetooth.

The watch app asks for Health access the first time. Pulse reads heart rate only and discards the workout session when you disconnect, so nothing is written to Apple Health. Readings travel over the private phone-to-watch link and never leave your devices. You can also start or stop streaming from the watch itself. If the watch stops sharing, the iPhone shows **Disconnected** with the reason.

Only one source is active at a time. Disconnect before switching between Fitbit and Watch. The switch is hidden in a web browser, where only Bluetooth pairing is available.

## Sets and rest timer

Turn on **Sets** under the digits for a strength session; it stays off otherwise, so walks, swims and runs are never split into efforts, and the choice is remembered. In Sets mode a set is detected as a rise of 12 BPM above the recent low and ends once your rate falls 6 BPM from its peak. If the detector is slow, **Start set** begins the next set early and **End set** ends the current one. A bar then times the rest and fills as your heart rate drops to your rest target. When you reach it the bar turns green, the app beeps, and the iPhone app vibrates and plays a two-note chime, including from the Lock Screen, where a small pill beside the BPM reads Set, Rest or Ready. Each set start is marked on the 60-second chart. A session in Sets mode is saved as a strength session with every set listed: peak BPM, duration, time to reach the rest target and the rest taken. The summary highlights the set with the highest BPM, the quickest recovery, and the recovery drift, how much longer reaching the target took on the last set than the first. Other sessions are cardio sessions and report cardiac drift instead.

The rest target defaults to about 35% of your heart rate reserve above resting, or 110 BPM without a profile. Set your own under **Heart rate profile → Rest target between sets**. Wrist sensors are unreliable while gripping a bar; a chest strap works with Pulse unchanged.

## Analysis

Insights adds a session analysis and a four-week training picture:

- **Cardiac drift** compares the average heart rate of the second half of a session with the first. It needs 20 minutes of readings and a steady effort. Under about 5% is normal; more points to heat, dehydration or fading endurance.
- **Recovery constant** fits the whole two-minute recovery curve to one number, the time for the excess rate to fall by about two thirds. It is steadier than the one- and two-minute drops. Compare similar workouts and cool-downs.
- **Beat intervals** shows whether the sensor sends R-R intervals. When it does, Pulse reports heart rate variability as the RMSSD of the last two minutes, which is meaningful at rest or during a cool-down. Apple Watch sessions do not provide beat intervals.
- **Training balance** compares this week's load with the four-week weekly average: 0.8 to 1.3 is steady, above 1.5 is a spike, below 0.8 is easing. Sessions without a maximum BPM count by minutes instead of load.
- **Intensity mix** is the share of time easy (Base and Zone 1), moderate (Zone 2) and hard (Zone 3) over four weeks.
- **Trends** show the highest rate seen in 30 days, which can flag a wrong maximum, plus average recovery constant and drift.

These describe how your body coped with the work. They do not measure speed, strength or fitness directly and carry no clinical meaning.

## Sessions and history

Connecting shows live heart rate only. Select **Start session** under the digits to begin recording. From then on the zone timers, estimated calories, average, training load and the session high and low accumulate. Select **Pause** to stop the clocks without ending, and **Resume** to continue. Select **End session** to finish, or disconnect, which ends the session for you. The totals stay on screen until the next session starts.

In the iPhone app the screen stays awake while a session records, and a Live Activity on the Lock Screen, in StandBy and in the Dynamic Island shows the current BPM on the active zone's color. Dock the iPhone on its side while charging and StandBy shows the activity as a nightstand monitor: the trace across the full width with the BPM, zone and session time beneath; at night the system dims it and tints it red. Before a session starts the Lock Screen activity shows the last minute of heart rate as a trend; time in each zone replaces it once a session has begun. The activity ends when you disconnect.

There is also a **Pulse widget** you add like any other: small and medium sizes for the Home Screen and the StandBy stack, and rectangular, circular and inline sizes for the Lock Screen. It shows the latest BPM on the zone color, a graph of heart rate over the session so far (the last minute when not recording) with the zone floors marked, the session time and, in Sets mode, the rest state. Widgets redraw only when iOS lets them. While a sensor is connected, the app keeps a silent audio session open, which iOS treats like a music app, and asks for a refresh every 3 seconds even with the phone locked. If nothing else is playing when you connect, Pulse also becomes the Now Playing app, which is what makes iOS honour those refreshes promptly; the Now Playing card then shows your BPM and zone. With music or a podcast running, Pulse mixes in instead and refreshes can lag by a minute or so. Disconnected, it refreshes about every 90 seconds, because background refreshes are otherwise limited to a few dozen a day. The widget always says how long ago its reading was taken; the Live Activity, which StandBy shows on its own while a session runs, updates every second.

Each completed session is saved in this browser. Click the legend and expand **Session history** to review them, newest first. Each entry lists the end time, time in each range with the thresholds that applied, high and low, estimated kcal, training load, recovery changes and the source. Pulse keeps the latest 50 sessions. **Clear history** removes them all. Preview readings and recovery examples are never saved.

## Session reports and PDF export

Every saved session has a report page with the heart rate curve on zone-colored bands, set markers, time in zone, a per-set chart and table for strength sessions, the recovery curve, the analysis figures and a plain-text **Summary for review** you can paste into any assistant to assess the session. On the web, expand a session under **Session history** and choose **Open report**; **Save as PDF** prints it. In the iPhone app, open a session from Insights → History and choose **Report and PDF export**; the PDF goes to the share sheet. Sessions keep one heart rate point every two seconds for this, about 25 KB an hour.

## Local data

Zone settings and the session history are stored in your browser. Weight, resting BPM and maximum BPM are saved only if you check **Remember my details in this browser**. The rolling readings and recovery curve clear on disconnect. Aggregate durations per BPM stay in memory for recalculation until you start a new session or reload. Pulse sends no readings or settings to a server.

The privacy policy for the apps is served at `/privacy`.

Run `npm test` for session calculations and `npm run check` for JavaScript syntax.
