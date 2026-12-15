# Pulse for iPhone and Apple Watch

Open `Pulse.xcodeproj` in Xcode. Choose the **Pulse** scheme and an iPhone running iOS 17 or later. The iPhone app embeds **PulseWatch** for watchOS 10 or later.

For a device build, set the same signing team on both app targets. If you need a different bundle identifier, change the project setting `PHONE_BUNDLE_ID`. The watch identifier, widget identifier and companion reference derive from that setting.

The app and the **PulseWidgets** extension share live data through the App Group `group.com.vikyathshirva.pulse`, which the Pulse widget needs. Register it once from Xcode: open the project, select the **Pulse** target, **Signing & Capabilities**, and let the App Groups section register the group for your team (click the refresh arrow next to it if it shows a warning), then do the same for **PulseWidgets**. Command-line builds refuse to sign until that is done. To build without the group in the meantime, pass `ENTITLEMENTS_SUFFIX=-nogroups PULSE_CONDITIONS=NO_APP_GROUP` to `xcodebuild`; the Live Activity still works and the widget is left out.

## Run and test

- Press **⌘R** to start the dashboard. Xcode bundles the repository's `public/` directory on each build. It works offline without a development server.
- Press **⌘U** with an iPhone simulator selected to run the dashboard integration test. It uses simulated radio messages with the bundled HTML and JavaScript.
- On a real iPhone, enable **Share heart rate** in Google Health for your Fitbit Air, tap **Connect Fitbit**, then select your sensor. Disconnect before switching sources.
- For Apple Watch, install Pulse on the paired watch, choose **Watch** on the phone and tap **Connect Watch**. Grant Health access when prompted. Check that stopping from either device ends the session.

## Regenerate the project

The project, permission descriptions and entitlements come from `project.yml`. After changing that spec or adding Swift files, run `xcodegen generate` in this directory. The project was generated with XcodeGen 2.49.1. Web edits only need a rebuild.

## Release to the App Store

Publishing needs an Apple Developer Program membership signed in to Xcode; a Personal Team can only install on your own devices. Then:

1. Create the app record in App Store Connect with the bundle identifier `com.vikyathshirva.pulse` (the watch app and widget extension are registered automatically on first upload).
2. Run `ios/release.sh <TEAM_ID>` to archive the Release build with the watch app and widget extension and upload it. `ExportOptions.plist` uses automatic signing and lets App Store Connect manage build numbers.
3. In App Store Connect, set the privacy policy URL to the `/privacy` page of the deployed web dashboard, answer the App Privacy questions as "Data not collected", and add review notes explaining that a Bluetooth heart rate sensor or a paired Apple Watch is required for live readings.

Each target ships a `PrivacyInfo.xcprivacy` declaring no tracking, no collected data and no required-reason APIs, and `ITSAppUsesNonExemptEncryption` is set to false so uploads skip the export compliance prompt.

## Install without the App Store

iOS only runs apps signed by Apple's developer tools, so there is no plain download link. Two routes work:

**TestFlight** (needs the Apple Developer Program): upload with `ios/release.sh`, then share the public TestFlight link from App Store Connect. Up to 10,000 testers, builds last 90 days, the watch app is included. This is the easiest path for friends.

**GitHub Releases plus sideloading** (free for you, more work for them): pushing a tag such as `v1.0.0` runs `.github/workflows/ipa.yml`, which builds an unsigned iPhone IPA and attaches it to a GitHub Release. People install it with [AltStore](https://altstore.io) or Sideloadly, which re-sign the app with their own Apple ID. Limits of a free Apple ID: the app must be refreshed every 7 days, at most three sideloaded apps, and the watch app cannot be installed this way. `public/altstore.json` is an AltStore source; after you deploy the web dashboard, users add `https://<your-domain>/altstore.json` in AltStore and receive updates. Bump the `version` entry there with each tag.
