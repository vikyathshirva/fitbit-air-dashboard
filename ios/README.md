# Pulse for iPhone and Apple Watch

Open `Pulse.xcodeproj` in Xcode. Choose the **Pulse** scheme and an iPhone running iOS 17 or later. The iPhone app embeds **PulseWatch** for watchOS 10 or later.

For a device build, set the same signing team on both app targets. If you need a different bundle identifier, change the project setting `PHONE_BUNDLE_ID`. The watch identifier and companion reference derive from that setting.

## Run and test

- Press **⌘R** to start the dashboard. Xcode bundles the repository's `public/` directory on each build. It works offline without a development server.
- Press **⌘U** with an iPhone simulator selected to run the dashboard integration test. It uses simulated radio messages with the bundled HTML and JavaScript.
- On a real iPhone, enable **Share heart rate** in Google Health for your Fitbit Air, tap **Connect Fitbit**, then select your sensor. Disconnect before switching sources.
- For Apple Watch, install Pulse on the paired watch, choose **Watch** on the phone and tap **Connect Watch**. Grant Health access when prompted. Check that stopping from either device ends the session.

## Regenerate the project

The project, permission descriptions and entitlements come from `project.yml`. After changing that spec or adding Swift files, run `xcodegen generate` in this directory. The project was generated with XcodeGen 2.49.1. Web edits only need a rebuild.
