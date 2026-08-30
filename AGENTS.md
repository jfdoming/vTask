# vTask Agent Guide

This file is the durable working agreement for agents changing vTask. Read the
nearest `AGENTS.md` before editing; `Packages/VikunjaKit/AGENTS.md` adds rules for
the API package.

## Product Scope

vTask is a sandboxed, native macOS 14+ menu-bar utility. It presents a small
floating queue of incomplete Vikunja tasks without becoming a full task manager.

The v1 feature boundary is intentionally narrow:

- Show open tasks and tasks completed within the past five minutes from
  user-selected projects.
- Complete tasks; never interpret dismissal as deletion.
- Pin tasks as Current using Vikunja's per-user favorite attribute.
- Create a task in a user-selected writable project with a title and optional
  due date/time, defaulting each new entry to the configured default project.
- Edit an incomplete writable task's title, selected project, and optional due
  date/time independently in their existing row positions.
- Hide for declared games and manually excluded applications.
- Run without a Dock icon, global shortcut, notifications, or privacy-sensitive
  permissions.

Do not casually add deletion, snoozing, labels, assignees, reminders,
descriptions, search, saved filters, OIDC, multiple panels, or a persistent task
database. Confirm a product-scope change with the user first.

## Repository Map

- `vTask/App`: lifecycle, dependency assembly, menu-bar commands, and the
  `@MainActor` application model.
- `vTask/Features`: SwiftUI views for the HUD, quick entry, onboarding, and
  settings.
- `vTask/Platform/Panel`: the retained `NSPanel` bridge and window geometry.
- `vTask/Platform/Visibility`: foreground-application monitoring and the pure
  visibility policy.
- `vTask/Services`: Keychain credentials and non-secret preferences.
- `Packages/VikunjaKit`: the hand-written domain/service boundary plus selective
  OpenAPI generation. Follow its local agent guide.
- `vTaskTests`: application, view-model, panel, and visibility unit tests.
- `vTaskUITests`: end-to-end UI coverage using an injected service.

The Xcode project uses file-system synchronized groups. A Swift file added under
`vTask`, `vTaskTests`, or `vTaskUITests` normally belongs to the matching
target without a manual `.pbxproj` edit.

## Architecture and State

- Keep generated OpenAPI types out of app and feature code. App code depends on
  `VikunjaServing` and the narrow domain models only.
- `AppModel` is the central `@MainActor @Observable` UI state owner. Keep UI
  mutations on the main actor.
- Use actors for credential and network/state coordination. Do not add unchecked
  sendability just to silence Swift 6 concurrency diagnostics.
- `AppRuntime` retains the app model and panel controller and wires visibility,
  key-input, and content-size callbacks.
- Tasks are memory-only. Preserve the most recent successful result during a
  transient refresh failure, but show a real unavailable state when the initial
  task load fails.
- The initial setup remains in a loading phase until the first task fetch
  completes. Do not flash an incorrect empty state before data arrives.
- Refresh on launch, every 60 seconds, after mutations, when the HUD becomes
  visible, and from the menu/header command.
- Never overlap a poll with a write. `VikunjaService` has an explicit reader/
  writer gate because actor reentrancy does not serialize work across network
  suspension points.

## HUD Interaction Invariants

- The HUD is 400 points wide and shows no more than three task rows before
  vertical scrolling.
- Keep the header thin in both modes. It contains task count/status, Refresh,
  and collapse/expand; it does not contain Add.
- Expanded task rows show title, project, localized due date, priority, and a
  completion control.
- Collapsed task rows remain visible as compact single-line summaries with an
  abbreviated due date, and only Current tasks appear while collapsed.
- Expanded queues place Current tasks first; preserve the normal task ordering
  within the Current and remaining groups.
- Add is an expanded-only full-width row at the bottom of the task list.
- Quick Entry contains a required title, a writable selected project, and an
  optional due date/time. Each entry starts on the configured default project;
  Return submits and Escape cancels.
- Clicking a writable task's title edits only the title inline; Return or
  clicking elsewhere in the HUD saves, while Escape cancels. Keep the rest of
  the HUD usable during title input. Project and due date each open their own
  popover without replacing or reflowing the row.
- Collapsing cancels Quick Entry or inline title input and clears its draft so
  a hidden text field cannot leave the non-activating panel key-capable.
- Interactive controls need at least a 30-by-30-point hit target. Put
  `contentShape` inside the button label when necessary; otherwise the panel's
  draggable background can steal clicks.
- Show mutation progress on the affected row and reconcile its state only after
  a successful response. Preserve the row and expose a retryable error on
  failure.
- Recently completed writable tasks keep an enabled completion control so the
  user can unmark them during the five-minute recovery window.
- Disable all other mutation controls while a write is active. Read-only tasks
  keep their completion control disabled with an explanatory tooltip.
- Sort Current tasks first, then by due date ascending with undated tasks last;
  break ties by priority descending and ID ascending.

## Panel and Visibility Invariants

- The HUD lives in one retained, borderless, floating, non-activating custom
  `NSPanel` hidden from window cycling and Mission Control.
- Preserve `.canJoinAllSpaces` and `.fullScreenAuxiliary` so the HUD remains over
  full-screen productivity applications.
- The panel becomes key-capable only for onboarding input, Quick Entry, or
  inline task-title input.
- Background dragging is allowed, but drag completion snaps the panel to the
  nearest of eight perimeter anchors with a 12-point screen margin: three along
  the top, two at the side midpoints, and three along the bottom. Persist the
  frame, clamp it to an available display, and re-snap after display changes.
- Content resizing preserves the selected perimeter anchor.
- `VisibilityPolicy` stays pure and testable. Manual hide takes precedence over
  session/screen state, exclusions, and game detection.
- Ignore vTask's own activation so editing or opening Settings does not replace
  the remembered external foreground application.
- A declared game has `LSSupportsGameMode = true` or category
  `public.app-category.games`. Hide globally while it is foreground when
  automatic game hiding is enabled.
- Preserve the HUD over full-screen non-game applications. Do not use private
  APIs to infer live Game Mode state.
- Store exclusions by bundle identifier, with standardized executable/bundle
  path as fallback when no identifier exists.
- Do not request Accessibility, Input Monitoring, or Screen Recording access.

## Security and Persistence

- Accept only a bare HTTPS server origin. The service appends `/api/v2` exactly
  once. The default origin is `https://vikunja.example.com`.
- Store API tokens only as non-synchronizing, device-only generic-password
  Keychain items keyed by normalized server origin.
- Preserve `kSecUseDataProtectionKeychain`,
  `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`, and
  `kSecAttrSynchronizable = false`.
- The app entitlements must include App Sandbox, outgoing network access, and the
  app's own Keychain access group. Do not remove the data-protection Keychain
  option to work around signing or entitlement errors.
- A server-origin change must clear or revalidate credentials before they are
  sent to the new server. Project selections must not silently cross instances.
- Settings are valid only with at least one selected project and a writable
  default creation project within that selected set.
- Store only non-secret preferences and panel geometry in `UserDefaults`.
- Never commit, print, or log API tokens, authorization headers, response bodies,
  or task titles. Treat any temporary user-provided token as ephemeral and never
  place it in source, tests, fixtures, shell history, or documentation.
- Diagnostics may include an operation, status, content type, error class,
  numeric Vikunja error code, sanitized validation field/reason/value-type
  categories, decoding kind/path, or Keychain OSStatus. Do not stringify
  generated client errors: their descriptions can contain request headers and
  response bodies.
- Use normal TLS certificate validation. Do not add certificate bypasses.

## Build and Test

Run focused tests first, then the app suite appropriate to the change:

```sh
swift test --package-path Packages/VikunjaKit
xcodebuild -project vTask.xcodeproj -scheme vTask \
  -destination 'platform=macOS' -only-testing:vTaskTests test \
  DEVELOPMENT_TEAM=YOUR_TEAM_ID
xcodebuild -project vTask.xcodeproj -scheme vTask \
  -skipPackagePluginValidation -configuration Debug build
```

Use one consistent development signing team for the app and test bundles. A
mixed team produces a test-injection error saying the mapped file and process
have different Team IDs. Disabling signing can also conflict with stale signed
products and Keychain entitlements; prefer consistent signing and isolated or
clean DerivedData.

The command-line UI test runner has occasionally stalled while waiting for macOS
test workers to materialize. Record that separately from compile or product
failures; `build-for-testing` is still useful for checking UI-test compilation.

Before handing off a change:

- Run `git diff --check` and inspect the scoped diff.
- Add or update behavior-focused tests for changed logic.
- Verify the HUD still has at most three visible rows and usable hit targets.
- Recheck panel key/non-key transitions if changing Quick Entry or onboarding.
- Recheck visibility precedence if changing application monitoring.
- Recheck Keychain entitlements and safe logging if changing persistence or API
  errors.
- Keep unrelated user changes intact.
