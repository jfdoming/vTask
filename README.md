# TaskHUD

TaskHUD is a native macOS 14+ menu-bar overlay for a focused Vikunja task queue. It shows up to three incomplete tasks from selected projects, completes tasks without deleting them, and supports quick creation with an optional deadline.

## Requirements

- macOS 14 or later
- Xcode 16.4 or later
- A Vikunja API v2 server and API token

The token needs these minimum scopes:

- Tasks: `read_all`, `create`, `update`
- Projects: `read_all`

Credentials are stored in the macOS Keychain. The app is sandboxed and only requests outgoing network access; it does not request Accessibility, Input Monitoring, or Screen Recording permission.

## Build and test

Open `TaskHUD.xcodeproj` in Xcode, select the shared `TaskHUD` scheme, and run. From the command line:

```sh
xcodebuild -project TaskHUD.xcodeproj -scheme TaskHUD \
  -skipPackagePluginValidation -configuration Debug build
xcodebuild -project TaskHUD.xcodeproj -scheme TaskHUD \
  -skipPackagePluginValidation test
swift test --package-path Packages/VikunjaKit
```

Xcode may ask you to trust Apple's OpenAPI Generator plug-in the first time the
project is opened. Generation uses only the committed snapshot; builds never
download an API specification and generated Swift remains in build artifacts.

The project uses Xcode file-system synchronized groups. Swift files added under `TaskHUD`, `TaskHUDTests`, or `TaskHUDUITests` are automatically included in their matching targets without editing the project file.

## Architecture

- `TaskHUD/App`: application lifecycle, dependency assembly, and menu-bar commands
- `TaskHUD/Features`: HUD, quick entry, onboarding, and settings views
- `TaskHUD/Platform`: AppKit panel and foreground-application visibility integration
- `TaskHUD/Services`: Keychain credentials and persisted non-secret preferences
- `Packages/VikunjaKit`: the narrow Vikunja API/domain layer and checked-in OpenAPI snapshot

The floating `NSPanel` joins normal and full-screen Spaces but hides according to the visibility policy for excluded or declared game applications. Task data remains in memory in v1; only settings and the panel frame are persisted.
