# Repository Instructions

This file governs work in this repository. Read `docs/PRODUCT_SPEC.md` before making product or architecture decisions. Keep the product specification current when an accepted requirement changes.

## Language and communication

- Write source code, identifiers, comments, tests, documentation, commit messages, pull requests, and user facing text in the application in English.
- Keep comments focused on intent, invariants, and non-obvious platform behavior. Prefer clear code over comments that restate it.
- Use plain English in documentation. Record assumptions and unresolved decisions explicitly.

## Product scope

- Deliver a Windows-first desktop client for VLESS + REALITY and visual traffic routing. The user's own VPS must work with an imported connection profile.
- Support direct, block, VLESS proxy, and Windows Zapret actions as specified in `docs/PRODUCT_SPEC.md`.
- Develop the Android milestone with the shared Flutter interface and routing policy. Defer Android Zapret, the local AI assistant, and WARP. Preserve clean extension points without implementing speculative frameworks for them.
- The future Android-to-Windows LAN path must terminate in a local proxy on Windows; Windows Zapret does not support forwarded traffic as a simple network gateway. Validate the final integration on real devices before claiming support.

## Engineering standards

- Keep the domain model and routing policy independent of UI widgets, Xray configuration, and operating system APIs. UI and generated configuration must derive from the same saved policy.
- Define small, explicit interfaces at platform and process boundaries. Validate untrusted input, including subscription content, imported URIs, update metadata, and AI-generated actions if that feature is added later.
- Trace changes and removals through callers, stored state, and distribution artifacts. Keep compatibility paths only for supported consumers. Update producers and independent verifiers together when their shared contract changes.
- Make configuration application atomic: validate first, apply, confirm health, and roll back to the previous working configuration on failure.
- For independent resources, attempt every required cleanup and retain each actionable failure. Keep retries safe after partial success.
- Never silently change the user's routing policy. Explain precedence, fallback, DNS behavior, and the effective route for a queried destination.
- Treat credentials and subscription URLs as secrets. Do not log them, include them in diagnostic exports, or commit them. Store them using an appropriate Windows credential facility.
- Pin and document third-party components and licenses. Verify provenance when acquiring external executable artifacts and verify integrity before installing or executing them. Reassess trust assumptions whenever a change expands privileges or access.
- Prefer small, reviewable changes. Do not add a dependency without explaining its purpose, maintenance status, license, and effect on distribution.
- Preserve accessibility: keyboard navigation, readable labels, visible focus, and a usable non-graph representation of routing rules.

## Tests and evidence

- For optional live proxy integration tests, read the subscription URL from `secrets/subscription-url.txt` when that file exists. It is a local, Git-ignored fixture supplied by the user, not a production default or a required CI dependency. Do not print the URL, embed it in snapshots or reports, send it to unrelated services, or commit a copy. Skip live tests with a clear reason when the file or network access is unavailable; keep deterministic tests runnable without it.
- Add automated tests for meaningful behavior changes and regression fixes. A change that preserves meaningful behavior and leaves requirements unaffected does not need a new test. Cover policy precedence, parsing, validation, config generation, persistence, process lifecycle, failure recovery, and security-sensitive boundaries.
- Use unit tests for pure logic, contract tests for adapters, integration tests for Xray/Zapret and OS-facing components, and end-to-end smoke tests for the installed application. Exercise critical journeys through their real entry points. Cover affected lifecycle transitions, including failure, cancellation, and recovery where applicable.
- Keep a repeatable Windows test environment. Separate tests that require administrator rights, network access, a VPS, or a real Android device, and document how each is run. CI must run deterministic tests; hardware and network tests may run in a documented release gate.
- A passing test is insufficient evidence by itself. For every new or materially changed test, deliberately introduce a small temporary defect in the behavior it claims to protect, run the test and observe the expected failure, restore the code, then run the test again and observe success. Record the defect, failing assertion, and restored result in the pull request or task notes. Never commit the defect. If mutation is impractical, explain why and provide an equivalent independent check.
- Test observable behavior that matters to users or callers. Add an assertion, including to an existing test, only when it protects a requirement or can catch a meaningful regression. Keep each assertion relevant to what the test verifies. Avoid assertions about the presence or absence of incidental details, including details a change removes. Do not weaken assertions, alter fixtures to fit a bug, or mock away the boundary the test is intended to verify.
- Derive expected outcomes from requirements or an independent reference. Name tests for what they actually verify.
- Run the focused tests during development and the relevant full suite before completion. Report the tested revision, commands, relevant environment, and actual coverage. Identify skipped checks and results that still need verification.

## Documentation

- `docs/PRODUCT_SPEC.md` is the product source of truth. Keep acceptance criteria testable and distinguish committed scope from later ideas.
- Maintain a README with setup, supported platforms, architecture overview, development commands, and user installation instructions once implementation begins.
- Record important architecture decisions in short dated ADRs under `docs/adr/`, including alternatives and consequences.
- Document privileges, network behavior, update channels, bundled licenses, and limitations that users need to make informed choices.
- Keep current procedures and acceptance status accurate. Label superseded procedures and test evidence as historical when retaining them.
- Keep a local working plan in `PLAN.md`. It is intentionally ignored by Git; durable decisions belong in tracked documentation.

## Git and collaboration

- Use a dedicated branch for each task, named `feature/<topic>`, `fix/<topic>`, or `docs/<topic>`. Do not develop directly on the default branch after initialization.
- If delegating to a subagent, assign a bounded task and give it an isolated Git worktree and branch. Agents must not switch branches or edit files in another agent's worktree. Integrate changes only after reviewing the diff and running relevant tests.
- Make commits focused and self-contained. Separate unrelated changes that can be reviewed and reverted independently. Use imperative English subjects and explain the reason in the body when it is not obvious. Do not commit generated build outputs, credentials, local plans, or failing tests.
- Before merging, review the diff, confirm documentation and tests match the behavior, and verify the relevant CI and release gates. Resolve conflicts intentionally; do not discard another agent's work to make a merge pass.
