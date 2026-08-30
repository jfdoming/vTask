# VikunjaKit Agent Guide

This guide applies to the local `VikunjaKit` package. The package isolates the
generated Vikunja client and all wire-format compatibility work from vTask's UI.
The repository-root `AGENTS.md` also applies.

## Public Boundary

- Feature code must see only `VikunjaServing`, `TaskSummary`, `ProjectSummary`,
  `NewTask`, `TaskUpdate`, `InstanceInfo`, and `ServiceError`.
- Generated OpenAPI types are internal implementation details. Do not expose them
  from public signatures or import them into the app target.
- Keep `ServiceError` useful but sanitized. Never surface response bodies,
  authorization data, or generated client-error descriptions.
- Use an ephemeral `URLSession` with no URL cache or cookies.

The service operations are deliberately narrow:

- `validateConnection()`
- `fetchProjects()`
- `fetchTaskQueue(projectIDs:)`
- `createTask(_:inProject:)`
- `updateTask(id:with:)`
- `setTaskCompletion(id:isDone:)`
- `setTaskPinned(id:isPinned:)`

Expand the hand-written domain boundary deliberately before exposing another API
operation.

## OpenAPI Generation

- `openapi.json` is a committed snapshot. Builds must never download a spec.
- Generate Swift at build time with Apple's OpenAPI Generator. Never commit
  generated Swift sources.
- Keep generator, runtime, URLSession transport, and HTTP Types dependencies
  exactly pinned and update `Package.resolved` intentionally.
- Generation remains filtered to these operation IDs unless product scope grows:
  `info`, `token-test`, `projects-list`, `tasks-list`, `tasks-create`, and
  `patch-tasks-read`.
- Generated symbols use internal access and the idiomatic naming strategy.
- If another operation is required, update the filter, add a narrow domain API,
  and add package tests in the same change.

## Known Vikunja v2.4 Wire Compatibility

These behaviors were established against the target instance and are intentional
compatibility rules, not speculative workarounds:

- `/token/test` can return HTTP 401 for an otherwise valid `tk_` API token and can
  use a content type not declared for that response in the snapshot. Connection
  validation tolerates only a 401 from this exact operation; a successful project
  fetch is the authoritative token/project-scope check. Never generalize the 401
  exception.
- The schema declares `subscription.entity` as `Int64`, but the server emits
  strings such as `"project"` and `"task"`. The generator config overrides the
  `Subscription` schema with the hand-written `VikunjaSubscription`. Preserve the
  override unless a newly verified server/schema pair makes it unnecessary.
- Timestamps can include fractional seconds. `VikunjaDateTranscoder` accepts both
  standard and fractional RFC 3339 and encodes the canonical standard form.
- Vikunja's year-1 timestamp sentinel means no due date and maps to `nil`.
- Project listing can append the synthetic Favorites project with ID `-1`. Skip
  exactly that synthetic project; do not broadly ignore other malformed IDs.

Do not silently edit the OpenAPI snapshot to make the live server appear
conformant. Keep compatibility shims small, named, tested, and adjacent to the
generated-client boundary.

## Request and Mapping Rules

- Normalize a server value to a bare HTTPS origin and append `/api/v2` once.
- Authenticate with a Bearer token without logging or echoing it.
- Validate setup with `GET /info`, the narrowly handled `GET /token/test`, and a
  complete project fetch.
- Request projects with permission expansion and exclude archived projects.
- Paginate every collection. Use the lower of the instance's advertised maximum
  and 50 items, and retain the defensive 10,000-page loop cap.
- Fetch tasks with the exact filter
  `(done = false || (done = true && done_at >= now-5m)) && project in
  <sorted numeric IDs>`, then defensively discard any response task outside the
  selected project IDs.
- Cache project permissions for task mapping. A task whose project permission is
  missing must be read-only.
- Project IDs and task IDs must be positive and required titles non-empty, except
  for the explicitly skipped Favorites project ID `-1`.
- Sort task results by due date ascending, undated last, priority descending, then
  ID ascending.
- Create only in the caller-supplied default project with a trimmed title and
  optional due date.
- Update title, project, or optional due date with a field-specific patch so an
  inline edit cannot overwrite concurrent changes to the other fields. Use the
  year-1 timestamp sentinel to clear a due date and the transient
  `subscription: null` compatibility field on every update patch.
- Completion changes are `PATCH /tasks/{id}` with merge-patch `{"done": true}`
  or `{"done": false}` plus the same transient `subscription: null`
  compatibility field used by pinning. Never delete a task for dismissal.
- Pinning is one merge `PATCH /tasks/{id}` containing `is_favorite` and
  `subscription: null`. The null removes Vikunja v2.4's incompatible read-only
  subscription from AutoPatch's transient GET representation before its
  internal validation; it does not alter the stored subscription.
- Reconcile the task returned by completion. A repeating task may immediately be
  open again with a new due date.

## Concurrency

Keep the explicit asynchronous reader/writer gate in `VikunjaService`:

- Reads may coexist when no write is active.
- Writes are serialized.
- A pending or active write defers polling/reads.
- Actor isolation alone is insufficient because URL requests suspend and actors
  are reentrant at suspension points.

Test any change to this coordination with controlled continuations or a stub that
can prove ordering. Avoid timing-only tests.

## Safe Diagnostics

`VikunjaDiagnostics` is payload-free compatibility logging. Allowed fields are a
known context/operation, status code, content type, underlying error type,
sanitized validation field/reason/value-type categories, decoding kind, coding
path, and a whitelisted reason. It must never log:

- Tokens or authorization headers.
- Request or response bodies.
- Task or project titles.
- A generated `ClientError` description or arbitrary localized error text.

When adding diagnostics, test both the useful metadata and the absence of secret
or payload content.

## Package Verification

Run:

```sh
swift test --package-path Packages/VikunjaKit
```

Tests should cover the behavior at the service boundary: bearer middleware, URL
normalization, selective generation assumptions, pagination, filter encoding,
date/sentinel handling, DTO mapping, permissions, create/complete bodies,
repeating-task responses, compatibility shims, error sanitization, and read/write
ordering. Prefer deterministic stub-client tests over live-server tests.

If a live probe is explicitly authorized for diagnosis, use the minimum request,
never persist the supplied token, inspect only what is needed, and translate the
finding into a sanitized deterministic regression test before changing service
code.
