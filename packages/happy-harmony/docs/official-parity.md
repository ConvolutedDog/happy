# Official Happy parity

The native Android client at baseline `26c376a` (`packages/happy-android`)
is the primary reference for mobile workflows, layout and copy. The native iOS client
(`packages/happy-ios`) is a secondary reference for behavior. The old
Harmony MVP is the starting point, not the target. Preserve Harmony-native
navigation, accessibility and system behavior where they differ.

## What counts as complete

A workflow needs the visible entry point and the real behavior behind it,
including empty, offline, failure and retry states. Host fixtures verify
protocol and state transitions; a device or emulator must verify rendering,
navigation, and input. Record the server/client versions for any real
interoperability claims. Do not count mocks or link-only placeholders as
equivalent features.

## Happy CLI (relay accounts)

- [ ] Welcome and connection guide, manual link and camera QR, key recovery,
  account link to another device, and a custom relay that stays selectable.
- [ ] Home and accounts: connection states, per-account server and switching,
  offline cache, flat and project lists, search, archive and resume.
  - [x] Flat/project switching, device/project/worktree grouping, search,
    separate archive list, and session details in the Harmony client.
  - [x] Archived a live Claude Code CLI session on Mate 60. The daemon
    restarted the same session, but the phone did not confirm the resume.
    Confirmation using fresh relay presence passes a host fixture and needs
    to be retested with the device.
  - [ ] Compare the actual row menus, gestures, unread states, worktree tabs,
    new worktrees, fork/duplicate, and all lifecycle outcomes against Android/iOS.
- [ ] Start a session from the phone: select a connected computer and project,
  select a supported harness/configuration and start/send. Handle offline
  machines and failed starts without losing the draft. The Mate 60 test
  passed selecting an online CLI machine, starting from an existing absolute
  project directory, opening the synced chat and receiving a reply. Project
  browsing, worktrees, and the full composer presets remain open.
- [ ] Chat: history, follow/scroll, streaming states, rich Markdown and tools,
  failures and retry, pending permissions and agent questions, abort,
  model/permission choices, attachments, session details and changes.
  - [x] Render pending Claude `AskUserQuestion` choices and submit them through
    the CLI's actual encrypted permission RPC in the host integration fixture.
  - [x] Browse a CLI folder and open a text file on the Mate 60 through the
    encrypted session RPC. Git status, per-file patches, and authenticated
    photo transfer are implemented and covered by host fixtures; the mobile
    diff and photo views still need device coverage.
  - [ ] Verify a live agent question, Codex/Agent forms, rich tool and file
    details, image previews, per-file diffs, attachment transfers, and drafts.
- [ ] System entry points: open supported pairing links from outside the app
  on cold launch and while running, and route them to the correct account
  for confirmation. Verify signed-out and malformed-link behavior separately
  from the in-app paste and scan flows.
  - [x] The Mate 60 delivered a warm terminal Want and a cold account Want
    to the review screen. No fixture link was approved.
  - [ ] External browser/QR dispatch, real pairing approvals, and multi-account
    link routing still need device coverage.
- [ ] Settings: appearance, language, account and backups, notifications and
  version/help. Verify lifecycle and notification taps on a real device.
  - [x] Theme and project grouping changed through Appearance on Mate 60.
- [ ] Tablet and foldable layouts: verify list/detail navigation, state
  preservation across size changes, keyboard insets and large text.

## Happy Agent and Happy Cloud

These are separate official connection modes, not UI switches around a
Happy CLI relay. Scope includes direct pairing, hosted or team sign-in,
server/invite routing, home and chat on those connections, and the exposed
task/project, activity, artifact and team workflows. Voice and account
subscription flows need separate platform integration. None should be
claimed from a functioning relay session.

- [x] Agent direct-link protocol: canonical v1/v2 QR parsing, commitment,
  emoji indices, explicit confirmation, cancellation and daemon proof match
  the official Android vectors. The native HTTPS adapter enforces the linked
  origin and disables redirects; no live Happy Agent pairing is claimed.
- [ ] Direct Agent UI, persisted connections, Tailcat v1 transport, HTTPS device
  pairing, bootstrap/event stream, and conversations.
  - [x] Opened the Agent connection manager and pairing screen on Mate 60.
  - [ ] Complete a real HTTPS handshake and verify persistence, history
    paging, tool rows, text send/echo, and reconnect with the official daemon.
- [ ] Cloud and team sign-in, callback routing, invitations, server creation
  and selection, waitlist, and account switching.
  - [x] Host-tested the in-app GitHub and team QR flows, OAuth callback
    matching/cancellation, audience separation, and admission/profile screens'
    state transitions. Browser and server integration are not yet verified on
    the device.
- [ ] Agent/Cloud home, tasks, projects, files, activity, artifacts,
  collaboration, plugins, pipelines, and workspace administration.

## Device evidence

The Mate 60 opened the signed-in home, settings and the native QR scanner.
Canceling returned to manual pairing. The camera has not decoded a real
pairing code on that device in this run. Account transfer passes host
protocol/credential and UI lifecycle tests; a two-device transfer remains
unverified. The next update was also installed on the same Mate 60; it kept
the relay account, displayed the grouped sessions, accepted the two launch
Wants, and opened a fixture file from a live CLI session. See
[progress](progress.md) for the relay and CLI test setup.

## Reference points

- Android `ui/start/StartScreen.kt` and `ui/start/StartGallery.kt`: first run.
- Android `ui/home/HomeScreen.kt` and `ui/home/NewSessionServices.kt`: relay
  home, connection states and new-session flow.
- Android `ui/chat/ChatScreen.kt` and `ui/theme/HappyColors.kt`: chat and
  light/dark theme.
- iOS `docs/FEATURES.md`: native cross-check and platform-specific features.
