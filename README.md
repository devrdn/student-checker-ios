# MobileApp

iOS app in SwiftUI.

- Xcode 27.2, iOS SDK 27.2
- Minimum iOS: 18.0, iPhone + iPad
- Swift 6, default actor isolation `MainActor`
- Bundle ID: `com.devrdn.studentchecker`; the Google OAuth client is set up for it in [docs/setup/google-cloud.md](docs/setup/google-cloud.md)

## Structure

```
MobileApp/            app sources and Assets.xcassets
MobileAppTests/       unit tests (Swift Testing)
MobileAppUITests/     UI tests (XCTest)
MobileApp.xcodeproj   project; folders are synced, new files are picked up automatically
```

## Run

Open `MobileApp.xcodeproj` in Xcode, pick an iPhone simulator, press ⌘R.

From the command line:

```bash
xcodebuild build -project MobileApp.xcodeproj -scheme MobileApp \
  -destination 'generic/platform=iOS Simulator'
```

## Test

```bash
xcodebuild test -project MobileApp.xcodeproj -scheme MobileApp \
  -destination 'platform=iOS Simulator,name=iPhone 17'
```

Use any simulator listed by `xcrun simctl list devices available`.

## Signing

To run on a real device, set your Team in Xcode → target MobileApp → Signing & Capabilities, and replace the bundle ID.
