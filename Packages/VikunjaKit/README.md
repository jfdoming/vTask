# VikunjaKit

`VikunjaKit` is TaskHUD's narrow Swift 6 client for Vikunja API v2. The checked-in
OpenAPI v2.4.0 snapshot is generated at build time, but generated symbols remain
internal. App code and test fakes depend only on `VikunjaServing` and the public
domain models.

## Authentication

Create an API token in Vikunja and give it these minimum scopes:

- Tasks: `read_all`, `create`, and `update`
- Projects: `read_all`

Pass the token directly to `VikunjaService`; the app is responsible for retrieving
it from Keychain. The package never persists or logs the token. Server origins must
use HTTPS, and `/api/v2` is appended automatically.

```swift
let service = try VikunjaService(
    serverOrigin: "https://tasks.example.test",
    token: tokenFromKeychain
)
let info = try await service.validateConnection()
```

## Regeneration

SwiftPM runs Apple Swift OpenAPI Generator during builds. The generator config
selects only `info`, `token-test`, `projects-list`, `tasks-list`, `tasks-create`,
and `patch-tasks-read`. Do not commit generated Swift or download the OpenAPI
document during a build.
