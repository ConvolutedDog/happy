# Happy HarmonyOS NEXT native client (`packages/happy-harmony`) requirements

Version: v1.0 (2026-12-18)
Audience: every AI agent / developer implementing this client
Upstream repository: https://github.com/slopus/happy (baseline is `main` after the fork)

---

## 0. Hard constraints for the implementing agent (read this section first)

1. **Add only one new directory, `packages/happy-harmony/`, in the official repository**, and treat it as a standalone native project beside `packages/happy-android` and `packages/happy-ios`. Do not change functional code in existing directories such as `packages/happy-cli`, `packages/happy-server`, `packages/happy-wire`, `packages/happy-android`, `packages/happy-ios`, or `packages/happy-calls-core`. Any small change that is truly necessary must be justified separately in the report.
2. **Do not consult, copy, paste, or depend on any third-party Harmony port or unfinished project** (for example GitHub `keuby/happy-harmony` and its docs, code, test vectors, or scripts). All design, code, and test data in this project must come directly from the official repository (`slopus/happy` current `main`) or be written independently from official code.
3. **Do not consult the deleted React Native / Expo client** (`packages/happy-app` was removed on 2026-11-05 in commit `e46a907d26`; do not recover it from git history). The current official sources of truth are `packages/happy-wire`, `packages/happy-server`, `packages/happy-cli`, and the native clients `packages/happy-android` / `packages/happy-ios`.
4. When official docs and official code disagree, **follow official code** (`packages/happy-server` route/socket implementation, `packages/happy-wire` schema, `packages/happy-android` native implementation) and record the difference in `packages/happy-harmony/docs/`.
5. Every protocol / encryption behavior must have a **runnable test or a reproducible manual verification procedure**. Do not mark work complete without verification.
6. Logs, test output, and committed content must not contain an account master secret, Bearer token, message plaintext, or user data. Debug logs must be redacted.
7. Do not introduce GMS / HMS / Firebase / any commercial SDK dependency (push is an optional P1 feature; see section 4).
8. After each milestone (see section 9), update `packages/happy-harmony/docs/progress.md` with completed items, how they were verified, remaining risks, and next steps.

---

## 1. Project goal

Build a **native ArkTS/ArkUI client** for HarmonyOS NEXT (pure HarmonyOS, not compatible with Android APKs), covering the core daily workflows of the official Android client:

- Connect to a user-hosted or official Happy Server (relay), including a custom server address;
- Sign in / register with an account secret key, or connect through a pairing link from an already signed-in device;
- View the encrypted session list and decrypt session metadata (project path, host, summary, and so on);
- Open a session and view / decrypt the live Agent conversation (text, thinking, tool calls, file references, and so on);
- Send user messages;
- Show and answer tool permission requests (allow / allow for this session / deny / abort);
- Reconnect after disconnect and sync incrementally.

Server-side end-to-end encryption stays unchanged: **the server sees only ciphertext**, and all encryption and decryption happen on the client.

Expected user environment: a HarmonyOS 5/6+ Huawei phone (the user installs a debug-signed package), a user-hosted `happy-server` (HTTPS), and the `happy` CLI on a computer. Development and debugging happen on a Mac (Apple Silicon) with the DevEco Studio local emulator. Device signing and install are done by the user in DevEco Studio.

---

## 2. Terms and roles

| Term | Meaning |
|---|---|
| Happy Server | `packages/happy-server`, the relay; REST + Socket.IO |
| CLI / agent | `packages/happy-cli`, the `happy claude` / `happy codex` session process on the user's computer |
| account secret (master secret) | 32-byte random key that *is* the account; the backup format is a grouped base32 string `XXXXX-XXXXX-...` |
| bearer token | JWT obtained from `POST /v1/auth`; REST header `Authorization: Bearer <token>`; also used in the Socket.IO handshake |
| session data key | Independent 32-byte AES-256 key per session, wrapped with the account X25519 content key and stored in `session.dataEncryptionKey` |
| update seq | Per-user incrementing update sequence on the server, used for incremental-sync deduplication and resume |

---

## 3. Project and repository constraints

### 3.1 Directory layout (suggested)

```
packages/happy-harmony/
├── AppScope/                       # app-level config, app.json5, icons
├── entry/                          # Stage-model entry module (HAP)
│   └── src/main/
│       ├── module.json5
│       ├── resources/              # strings, colors, icons (copy may reuse happy-i18n)
│       └── ets/
│           ├── entryability/
│           ├── pages/              # login, session list, chat, settings
│           ├── views/ / components/
│           ├── viewmodels/         # or per-page state containers
│           ├── service/            # auth / sync / send / rpc / session
│           ├── api/                # HappyHttp (REST), SocketIoClient (WS)
│           ├── crypto/             # key derivation, PayloadCipher, nacl HAR wrapper
│           ├── store/              # credential secure storage, local cache, outbox
│           ├── model/              # data models / protocol types
│           └── common/             # constants, logging, utilities
├── packages/wire/                  # HAR: ArkTS types and parsers for happy-wire (only what this work needs)
├── packages/nacl/                  # HAR: C/NAPI wrapper around TweetNaCl (or libsodium), producing libnacl.so
├── docs/
│   ├── progress.md                 # single source of truth for progress
│   └── protocol-notes.md           # differences from official code / verification notes
├── scripts/build.sh                # hvigor build wrapper (if needed)
├── build-profile.json5
├── hvigorfile.ts
├── oh-package.json5
└── AGENTS.md                       # module architecture and maintenance notes
```

### 3.2 Relationship to the monorepo

- Do not put an npm `package.json` in `packages/happy-harmony`; use `oh-package.json5`. `pnpm-workspace.yaml` is an explicit list and will not scan it, so the root config does not need to change.
- `packages/happy-wire/src/*.ts`, `packages/happy-i18n/translations/*.json` (copy source), and `docs/*.md` may be read as protocol and copy references. Those are read-only.
- License is MIT. Do not invent copyright headers on new files. If official code is translated or rewritten, note the source path in a file comment or in `docs/`.

### 3.3 Build and signing

- Tools: DevEco Studio (macOS ARM), HarmonyOS SDK, hvigor/ohpm/hdc, local emulator (phone image from Device Manager).
- Debug signing: the user enables automatic signing in DevEco Studio `File > Project Structure > Signing Configs` and signs in with a Huawei account (real-name verification is required, otherwise the debug certificate lasts only 14 days). **`.p12/.cer/.p7b` files, passwords, and `.env.local` produced by signing must never be committed**; add them to `.gitignore`.
- Do not use bundleName `com.ex3ndr.happy` (to avoid colliding with the Android / store package name). Use for example `com.slopus.happy.harmony` or a reverse domain the user specifies.
- Network: equivalent of `network_security_config` — non-localhost addresses must use HTTPS (HarmonyOS forbids cleartext HTTP by default; do not relax cleartext in P0).

---

## 4. Functional scope

### 4.1 P0 / MVP (must complete)

1. **Server configuration**: enter a server URL (default to the official default; see `DEFAULT_SERVER_URL` in `packages/happy-android/app/build.gradle.kts`), probe whether it is a Happy Server (`GET /` response contains `Welcome to Happy Server!`, see `AuthApi.kt:probeServer`), save it, allow edits, and test the connection.
2. **Account sign-in / registration**
   - Paste a secret key to sign in: support the backup format `XXXXX-XXXXX-...` (base32, with confusing-character tolerance 0→O, 1→I, 8→B, 9→G) and raw base64url; after decoding it must be 32 bytes. See `packages/happy-android/crypto/src/main/kotlin/com/slopus/happy/crypto/SecretKeyBackup.kt`.
   - Create an account: generate a random 32-byte secret, exchange it for a token, then show a copyable backup secret.
   - Login protocol: `POST /v1/auth`, body `{publicKey, challenge, signature}`, all **standard base64** (not url-safe). `publicKey` / `signature` come from `crypto_sign_seed_keypair(secret)` and `crypto_sign_detached(challenge, sk)`; `challenge` is 32 random bytes; response `{ token }`.
   - Credentials (token + secret) use HarmonyOS secure storage (Asset Store Kit, or HUKS-encrypted Preferences; document the choice). Sign-out must fully clear local data.
3. **Pair a terminal (CLI)**: paste or scan the link in the CLI QR code, `happy://terminal?<base64url or standard base64 of a 32-byte X25519 public key>` (whitespace / newlines allowed):
   - `GET /v1/auth/request/status?publicKey=<standard base64>` returns `{status, supportsV2}`;
   - if `status == "pending"`, `POST /v1/auth/response` (Bearer) with body `{publicKey, response}`:
     - `supportsV2 == true`: `response = encryptBox(0x00 || contentPublicKey, terminalPk)`;
     - otherwise: `response = encryptBox(secret, terminalPk)`.
   - See `happy-android/.../auth/AccountLinking.kt` and `crypto/AuthCrypto.kt`, `Bundles.kt`.
   - QR scanning may use `@ohos.multimedia.camera` plus QR recognition. If the recognition component is expensive to integrate, P0 may support pasted links first and leave scanning to P1 (keep the UI entry).
4. **Account linking (a new device joins an existing account)** (recommended for P0; if the schedule is tight it may move to P1, but mark that in progress.md):
   - New device: generate an X25519 box keypair, show QR / text `happy:///account?<base64url(pk)>`; poll `POST /v1/auth/account/request {publicKey}` (idempotent) until `state == "authorized"`, then decrypt the 32-byte secret from `response` in `{token, response}` (`decryptBox(response, sk)`).
   - Existing device: parse that link, `encryptBox(secret, newPk)`, then `POST /v1/auth/account/response` (Bearer) `{publicKey, response}`.
5. **Session list**: `GET /v2/sessions?limit=&cursor=&changedSince=` (Bearer), with paging. Unwrap the session data key with the account key, then decrypt `metadata` and show project name (metadata path basename or name), summary, host, and active state. Older sessions without `dataEncryptionKey` are skipped under the upstream rule. Pull-to-refresh and local cache are required; unread / activity indicators may come later.
6. **Chat page (read-only)**:
   - `GET /v3/sessions/:id/messages?after_seq=&limit=` and `before_seq` for older pages;
   - decrypt each `content.c` (base64) and parse the plaintext payload (see 5.5, 5.6): support the modern session-protocol envelope (`role:"session"` + `content` envelope) and the older format (`role:"user"` / `role:"agent"`, at least rendering user text and agent text/output/message). Unknown or undecryptable messages show a placeholder and must not crash;
   - rendering: user message bubbles, assistant markdown (at least basic code blocks / inline code / bold / lists / links), collapsed thinking, tool-call-start/end cards (title, description, in-progress / done), turn state, and file-reference events (filename / size / image placeholder is enough);
   - realtime: receive `new-message` inside `update` over WebSocket and append it; `update-session` refreshes agentState/metadata.
7. **Send a message**:
   - Build the plaintext record as in `MessageSender.kt:userRecord`:
     ```json
     {
       "role": "user",
       "content": { "type": "text", "text": "<user input>" },
       "meta": { "sentFrom": "harmony", "appendSystemPrompt": "<same as MessageSender.SYSTEM_PROMPT>" }
     }
     ```
     (`permissionMode` / `model` and similar optional fields may be omitted in P0. `appendSystemPrompt` must follow the current official implementation, or the decision must be recorded after checking how `packages/happy-cli` parses options.)
   - Encrypt with that session's dataKey (AES-256-GCM, format in 5.4) to base64, `POST /v3/sessions/:id/messages`, body `{ messages: [{ localId, content }] }`. `localId` is a UUID; the server deduplicates on `localId`. On failure, retry from a local outbox (a simple queue is enough). After success, reconcile with the `new-message` echo or a local optimistic message. Sending can be interrupted (`abort`).
8. **Permission approval and abort (RPC)**:
   - Decrypt `session.agentState` (same session data key, AES-GCM; `update-session` events refresh it incrementally) and read `requests: {id: {tool, arguments, createdAt, toolUseId?}}` and `completedRequests`;
   - when a request is pending, show an approval card on the chat page (tool name, argument summary) with Allow / Allow for this session / Deny / Abort;
   - send through Socket.IO `rpc-call` (`RpcClient.kt`, `SessionOps.kt`): `emitWithAck("rpc-call", { method: "<sessionId>:permission", params: encryptToBase64Base(sessionDataKey, paramsJson) })`, where params are:
     ```json
     { "id": "<requestId>", "approved": true/false, "mode": "<optional>", "allowTools": ["..."], "decision": "approved|approved_for_session|denied|abort", "updatedInput": {} }
     ```
     Decrypt the ack `{ ok: true, result: "<base64 ciphertext>" }` with the same dataKey. Failures / timeouts (official 50s) must show a readable error;
   - abort: `rpc-call` method `<sessionId>:abort`, params `{}` (see `SessionOps.kt:abort`). First confirm the current official CLI abort parameter requirements.
9. **Realtime sync engine**:
   - Socket.IO v4 (Engine.IO 4 + Socket.IO 5), **WebSocket text frames only**, URL `<server>/v1/updates/?EIO=4&transport=websocket` (socket.io ignores a path already on the server URL; see `SocketIoProtocol.kt:SocketIoUrl`);
   - handshake: after Engine.IO `0{...}`, send Socket.IO `40` + JSON `{ token, clientType: "user-scoped", happyClient: "harmony/<version>", appState: "active"|"background" }`. Handle `40` / `44` (connect_error) / `41` (disconnect), events `42[...]` / `42<ackId>[...]`, and acks `43<id>[...]`. Reply `3` to server `2` using `pingInterval/pingTimeout`, reconnect on timeout, exponential backoff, then incremental sync after reconnect (sessions `changedSince`, messages `after_seq`);
   - server events: `update` (`{id, seq, body, createdAt}`; `body.t` must at least handle `new-session`, `update-session`, `delete-session`, `new-message`, `new-machine`, `update-machine`, `delete-machine`; unknown types are ignored and trigger one incremental sync) and `ephemeral` (`activity` updates thinking/active; others may be ignored). Deduplicate / order `update` by seq;
   - connection-state UI (connected / reconnecting / disconnected).
10. **Settings page**: current account ID (JWT `sub`, see `AuthRepository.kt:tokenSubject`), server address, connection state, sign out, version. P0 may include “view / copy backup secret” behind a second confirmation.
11. **Errors and offline**: network errors, 401 (expired token → prompt to sign in again), decrypt failure (skip that item and notify), and unreachable server must all have clear UI. Lists and chat need loading / empty / error states.

### 4.2 P1 (later optional, not in MVP acceptance)

- Camera QR recognition; create a session (POST /v1/sessions / related v2); archive / delete a session (`POST /v1/sessions/:id/archive`, `DELETE /v1/sessions/:id`); rename / favorite, and so on;
- model / permission-mode selection (written into `meta` and `update-metadata`);
- file / image send and receive (attachment upload, `file` events, download and decrypt);
- multi-account / multi-server switching; account settings sync (SecretBoxCipher, `/v1/account/settings`);
- push notifications: HMS Push Kit in place of FCM (needs an AppGallery Connect app and server adaptation; outside this repository's P0 scope);
- voice calls, Happy Agent / Rig session-specific UI, artifacts, feed, friends, bots, and similar surfaces are all out of scope.

### 4.3 Explicitly out of scope

- No Android APK compatibility layer, no GMS, no third-party services;
- no decryption of older sessions that have no `dataEncryptionKey`;
- no changes to the server protocol or CLI;
- no implementation of every iOS/Android settings item or commercial feature (subscriptions, Google login, cloud accounts, and so on).

---

## 5. Protocol and encryption (must be byte-compatible with official clients)

The following is a summary. **Read these before implementing**: `docs/protocol.md`, `docs/api.md`, `docs/encryption.md`, `docs/session-protocol.md`, `docs/happy-wire.md`, `docs/realtime-sync-and-rpc.md`, `docs/permission-resolution.md`.

### 5.1 Encoding conventions

- Encrypted bytes on the wire are always **base64 (standard alphabet)** strings unless stated otherwise. Public keys in `happy://` links are stored / transmitted as **unpadded base64url** (parsing also accepts standard base64).
- Timestamps are millisecond numbers. id / seq / version are plaintext.

### 5.2 Key tree (BIP32-style, HMAC-SHA512)

Official implementation: `packages/happy-android/crypto/src/main/kotlin/com/slopus/happy/crypto/KeyDerivation.kt`, `AccountEncryption.kt`.

```
sha512(data)
hmacSha512(key, data)
root(seed, usage)  = HMAC-SHA512(key = utf8("<usage> Master Seed"), data = seed)
                     -> key = first 32 bytes, chainCode = last 32 bytes
child(chainCode, index) = HMAC-SHA512(key = chainCode, data = 0x00 || utf8(index))
                     -> key = first 32 bytes, chainCode = last 32 bytes
deriveKey(master, usage, path) = walk path with child, return the final key
```

Account derivation (master secret = 32 bytes):

| Name | Formula | Use |
|---|---|---|
| contentDataKey | `deriveKey(secret, "Happy EnCoder", ["content"])` | seed for `crypto_box_seed_keypair`, producing contentKeyPair (X25519) |
| contentPublicKey | contentKeyPair.pk | wrap / unwrap each session `dataEncryptionKey`; terminal pairing v2 response carries `0x00 || contentPublicKey` |
| anonId | `hex(deriveKey(secret, "Happy Coder", ["analytics", "id"]))[0..16]` | analytics only; may be ignored |
| providerAccountKey | `deriveKey(secret, "Happy Coder", ["analytics", "provider-account"])` | analytics only; may be ignored |
| masterBlobKey | `deriveKey(secret, "Happy Blobs", ["master"])` | older data / own avatar blobs; unused in P0 |

Session:

- Decode `session.dataEncryptionKey` (base64) = `[0x00] || boxBundle`, where `boxBundle = ephPub(32) || nonce(24) || crypto_box_easy(plaintext=dataKey, nonce, receiverPk=contentPublicKey, senderSk=ephSk)`. Run `decryptBox` with contentKeyPair.sk to obtain the 32-byte **session dataKey**. The format version byte must be 0; otherwise treat it as invalid and skip.
- Blob key (if attachments are needed): `deriveKey(sessionDataKey, "Happy Blobs", ["session"])`.

### 5.3 NaCl primitives (must use C/NAPI or a verified pure implementation, with vector tests)

Required:

- `crypto_box_seed_keypair(seed)`: **libsodium semantics** — SHA-512 the seed first, `sk = SHA512(seed)[0..32]` (clamp is handled by the X25519 implementation), `pk = X25519(sk, basepoint)`. **Note**: TweetNaCl's own `crypto_box_keypair` is not seed derivation. Android `Sodium.kt` and the known-answer tests are the standard and must match.
- `crypto_box_keypair()` (random): ephemeral keys for terminal / account linking.
- `crypto_box_easy` / `crypto_box_open_easy` (X25519 + XSalsa20-Poly1305, output = MAC(16) || ct, libsodium easy format; same concatenation as tweetnacl `box` / `box.open`).
- `crypto_secretbox_easy` / `crypto_secretbox_open_easy` (XSalsa20-Poly1305, 24-byte nonce, output = MAC(16) || ct).
- `crypto_sign_seed_keypair` (Ed25519, sk = 64-byte seed||pk, as defined by official `Sodium.kt`), `crypto_sign_detached`, `crypto_sign_verify_detached`.
- If P1 pairing is implemented: `scalarMult` / `scalarMultBase` (X25519).

Bundle composition (exactly as `Bundles.kt`):

```
encryptBox(data, recipientPk):
  ephemeral = boxKeypair()  // random 32B sk -> pk
  nonce = random(24)
  ct = crypto_box_easy(data, nonce, recipientPk, ephemeral.sk)
  return ephemeral.pk || nonce || ct            // 32 + 24 + ...
decryptBox(bundle, recipientSk):
  ephPk = bundle[0..32]; nonce = bundle[32..56]; ct = bundle[56..]
  return crypto_box_open_easy(ct, nonce, ephPk, recipientSk)
encryptBlob(data, key) = nonce(24) || secretbox_easy(data, nonce, key)
decryptBlob(bundle, key) = secretbox_open_easy(bundle[24..], nonce=bundle[0..24], key)
```

On HarmonyOS, AES-GCM, HMAC-SHA512, random bytes, and SHA-256/512 may use `@ohos.security.cryptoFramework` (NAPI to OpenSSL if needed), but outputs must pass the test vectors below. Prefer compiling TweetNaCl C sources in `packages/nacl` with CMake + NAPI and adding the seed-keypair (libsodium derivation) functions.

### 5.4 Payload encryption format (AES-256-GCM, the only current protocol format)

Official implementation: `PayloadCipher.kt` (`DataKeyCipher`), `Aes256Gcm.kt`.

```
plaintext = UTF-8 bytes of JSON.stringify(payload) (field order / whitespace follow each language serializer; the decrypting side does not canonicalize)
ciphertext = 0x00 || iv(12) || ciphertext || tag(16)
wire = base64(ciphertext) (messages use { t: "encrypted", c: base64 }; metadata/agentState are base64 strings directly)
```

- Applies to session `metadata`, `agentState`, message `content`, machine `metadata` / `daemonState`, artifacts, RPC params/result, and similar fields.
- Decrypt failure (version byte not 0, authentication failure, JSON parse failure) returns null and skips that item; it must not crash.
- Account settings `/v1/account/settings` use `SecretBoxCipher` (key = 32-byte master secret, layout `nonce(24) || secretbox_easy`, base64). P1.

### 5.5 Message ciphertext container and plaintext payload

On the wire, `SessionMessage` is `{ id, seq, localId?, content: { t: "encrypted", c: "<base64>" }, createdAt, updatedAt }`.

After decrypting `c`, the plaintext is `MessageContent` (`packages/happy-wire/src/messages.ts` + `legacyProtocol.ts`):

1) **Modern session protocol**: `{ role: "session", content: <SessionEnvelope>, meta?: MessageMeta }`

SessionEnvelope (`sessionProtocol.ts`, `docs/session-protocol.md`):

```json
{ "id": "cuid2", "time": 1739347200000, "role": "user" | "agent",
  "turn": "cuid2?", "subagent": "cuid2?", "usage"?: {...},
  "ev": { "t": "text|service|tool-call-start|tool-call-end|file|turn-start|turn-end|start|stop", ... } }
```

- `text`: `text` (markdown), `thinking?: boolean` (thinking content is collapsed by default)
- `service`: agent-only service message text
- `tool-call-start`: `call`, `name`, `title`, `description`, `args`
- `tool-call-end`: `call` (paired with start)
- `file`: `ref`, `name`, `size`, `mimeType?`, `image?: {width, height, thumbhash}` (the file must be uploaded before it is referenced; P0 only displays it)
- `turn-start` (no extra fields; envelope `turn` starts a new turn); `turn-end`: `status: "completed"|"failed"|"cancelled"`
- `start`: `title?` (subagent start); `stop` (subagent end)

2) **Older format** (older sessions / some runtimes may still produce it): `{ role: "user", content: { type: "text", text }, localKey?, meta? }` or `{ role: "agent", content: { type: string, ... }, meta? }`. Agent content must at least accept `type: "output"` with `data.type: "message"` and `data.message: string` (see the `happy-wire/README.md` example). Other unknown types show a placeholder.

`MessageMeta`: `sentFrom?`, `expectsAcceptance?`, `queuedWhileBusy?`, `permissionMode?`, `model?`, `modelProviderId?`, `fallbackModel?`, `customSystemPrompt?`, `appendSystemPrompt?`, `allowedTools?`, `disallowedTools?`, `effort?`, `displayText?`.

### 5.6 REST APIs used by the MVP

Common: base `https://<server>`; `Authorization: Bearer <token>`; may send `X-Happy-Client: harmony/<version>` (see `HappyHttp.kt`); CORS is irrelevant.

| Method | Path | Notes |
|---|---|---|
| GET | `/` | plaintext probe containing `Welcome to Happy Server!` |
| POST | `/v1/auth` | `{publicKey, challenge, signature}` → `{token}` (creates the account on first use) |
| POST | `/v1/auth/account/request` | `{publicKey}` → `{state, token?, response?}` (poll while linking a new device) |
| POST | `/v1/auth/account/response` | Bearer `{publicKey, response}` |
| GET | `/v1/auth/request/status?publicKey=` | → `{status: not_found\|pending\|authorized, supportsV2}` |
| POST | `/v1/auth/response` | Bearer `{publicKey, response}` (approve a terminal) |
| GET | `/v2/sessions?limit=&cursor=&changedSince=` | `{sessions:[ApiSession], nextCursor?, hasNext?}`; page limit follows the reference implementation (for example 100) |
| GET | `/v3/sessions/:id/messages?after_seq=&limit=` / `?before_seq=&limit=` | `{messages:[...], hasMore}`; forward / backward paging |
| POST | `/v3/sessions/:id/messages` | `{messages:[{localId, content(base64)}]}`, 1–100 items; returns `{messages:[{id, seq, localId, createdAt, updatedAt}]}`; deduplicates on localId |
| POST | `/v1/sessions/:id/archive` / `DELETE /v1/sessions/:id` | P1 |
| GET/POST | `/v1/account/settings`, `/v1/account/profile` | P1 |

`ApiSession` fields (`SyncApi.kt`): `id, seq, createdAt, updatedAt, active, activeAt, metadata(base64), metadataVersion, agentState?(base64|null), agentStateVersion, dataEncryptionKey(base64|null), projectId?, avatar?`. Common JSON fields after decrypting `metadata`: `path, host, homeDir, name?, os, summary: {text, updatedAt}, machineId, ...` (see `docs/encryption.md`).

Authoritative sources for probe, fields, and error codes: `packages/happy-server/sources/app/api/routes/authRoutes.ts`, `sessionRoutes.ts`, `v3SessionRoutes.ts`, `accountRoutes.ts`.

### 5.7 WebSocket (Socket.IO v4) and realtime events

Authoritative references: `packages/happy-android/app/src/main/kotlin/com/slopus/happy/net/SocketIoProtocol.kt`, `SocketIoClient.kt`, `sync/AccountSync.kt`, `sync/LiveUpdates.kt`, `sync/UpdateTypes.kt`; server `packages/happy-server/sources/app/api/socket.ts`, `routes` / `socket/*`, `docs/protocol.md`.

- Address: `<ws(s)://server>/v1/updates/?EIO=4&transport=websocket` (ignore any path already on the server URL; HTTPS → wss).
- Frames: Engine.IO prefixes `0` open, `1` close, `2` ping, `3` pong, `4` message, `6` noop. After `4`, Socket.IO uses `0` connect, `1` disconnect, `2` event (`2<json>` or with ackId `2<id><json>`), `3` ack (`3<id><json>`), `4` connect_error.
- Handshake payload: `{ "token": "<bearer>", "clientType": "user-scoped", "happyClient": "harmony/<version>", "appState": "active" | "background" }`. After connect, also send the `app-state` event (`{state: ...}`) and update it on foreground / background changes (see around `AccountSync.kt:245`).
- Heartbeat: use the server `pingInterval` / `pingTimeout`; reply `3` to `2`; reconnect on timeout.
- Server → client events:
  - `update`: `{ id, seq, body, createdAt }`; `body.t`: `new-session` (full metadata/agentState/dataEncryptionKey), `update-session` (`id`, `metadata?`, `agentState?` as `{version, value}`), `delete-session`, `new-message` (`sid`, `message`), `new-machine`, `update-machine`, `delete-machine`, `update-account`, `kv-batch-update`, `new-artifact`, and others (ignore unknown types and request incremental sync);
  - `ephemeral`: `activity` (`id`, `active`, `activeAt`, `thinking?`), `machine-activity`, `usage`, `machine-status`.
- Client → server (used by the MVP): `ping` (ack `{}`), `rpc-call` (see 5.8). P1: `update-metadata`, `update-state`, `message`, `session-alive`, `session-end`, `machine-update-metadata`, and others.
- Connect / reconnect: exponential backoff (see `socketIoBackoff`, including jitter). After a successful connect and after reconnect, run incremental sync (sessions `changedSince`, current-session messages `after_seq`). On sign-out / account switch, disconnect and clear in-memory state.

### 5.8 RPC (permission approval, abort)

- Channel: `emitWithAck("rpc-call", { "method": "<sessionId>:<method>", "params": "<base64(DataKeyCipher(sessionDataKey, paramsJson))>" })`. Ack is `{ ok: boolean, result?: "<base64 ciphertext>", error?: string }`; decrypt `result` with the same dataKey. Timeout 50s (official `RPC_ACK_TIMEOUT_MS`).
- `permission` params: `{ id, approved: boolean, mode?, allowTools?: string[], decision?: "approved"|"approved_for_session"|"denied"|"abort", updatedInput?: object }` (see `SessionOps.kt:permission`; the RPC field is `allowTools`. `agentState.completedRequests` contains both `allowTools` and the historical alias `allowedTools`; parsing must accept both).
- `abort` params: `{}` (see `SessionOps.kt:abort`; if the CLI needs a `reason` field, confirm against the actual handlers such as `packages/happy-cli/src/claude/claudeRemoteLauncher.ts`).

---

## 6. Data model, persistence, and security

1. **Credentials**: token and secret live in secure storage. The in-memory AccountEncryption object holds the derived contentKeyPair.
2. **Local cache**: at least cache session metadata (decrypted display fields, or ciphertext plus decrypt-on-demand), each session's fetched message raw ciphertext and seq cursor, and unsent outbox messages. `@ohos.data.relationalStore` (SQLite) or Preferences may be used. Sign-out / server change must clear the cache.
3. **Outbox**: states QUEUED / SENDING / SENT / FAILED; retries with backoff; remove after the server `new-message` echo matches `localId`; restore QUEUED after process restart.
4. **In-memory state**: current account, server URL, connection state, open session, pending permission requests.
5. **Security**: redact logs (never print secret / token / plaintext / keys). Do not write plaintext messages to unencrypted logs or crash reports. Error responses from `/v1/auth` and similar endpoints must not echo sensitive fields.

---

## 7. UI requirements (P0)

Keep the style simple and mobile-first. Dark mode may follow the system in P0; P1 may require more. Screens:

| Screen | Key elements |
|---|---|
| Server settings (first launch / inside settings) | URL field, connection-test button (runs the probe), error text (not a Happy server / unreachable), save |
| Sign-in / registration | “Paste Secret Key to sign in” field (accepts hyphenated backup format, trims surrounding whitespace and newlines), “Create account” (then shows the grouped backup secret and asks the user to copy it), “Connect terminal / pair”, “Scan / paste link”; loading and error text |
| Session list (home) | top bar (server / connection state / settings), pull-to-refresh, rows (name, one-line summary, host / time, active dot; unread may come later), empty state and error retry |
| Chat | top bar (session name, back, connection state), message list (ascending seq; user / assistant bubbles, collapsed thinking, tool cards, file cards, system / service text, unknown placeholder), pull up to load older messages, bottom input + send (sending / failed retry), permission card (pinned or inline in the current turn, must be obvious), abort button |
| Settings | account ID, server address, connection state, sign out, version |

Required interaction: the input is not covered when the keyboard opens; the message list auto-scrolls to the bottom (do not steal scroll while the user is reading history); back navigation works.

---

## 8. Reference implementation index (official repository paths)

**Docs** (required reading): `docs/protocol.md`, `docs/api.md`, `docs/encryption.md`, `docs/session-protocol.md`, `docs/happy-wire.md`, `docs/realtime-sync-and-rpc.md`, `docs/permission-resolution.md`.

**Protocol definitions**: `packages/happy-wire/src/messages.ts`, `sessionProtocol.ts`, `legacyProtocol.ts`, `messageMeta.ts`, `controlMessages.ts`.

**Android reference implementation (Kotlin, currently the newest and most complete)**:

- Crypto: `packages/happy-android/crypto/src/main/kotlin/com/slopus/happy/crypto/` (`KeyDerivation.kt`, `AccountEncryption.kt`, `Bundles.kt`, `PayloadCipher.kt`, `AuthCrypto.kt`, `SecretKeyBackup.kt`, `Sodium.kt`, `Aes256Gcm.kt`, `PairingCrypto.kt`)
- Crypto tests and vectors: `packages/happy-android/crypto/src/test/kotlin/com/slopus/happy/crypto/` (`KnownAnswerTest.kt`, `TsVectorsTest.kt`, `CipherBehaviorTest.kt`, `SecretKeyBackupTest.kt`, `PairingCryptoTest.kt`) and `packages/happy-android/crypto/src/test/resources/happy-ts-vectors.json`; send vectors `packages/happy-android/app/src/test/resources/happy-ts-send-vectors.json`
- Auth: `packages/happy-android/app/src/main/kotlin/com/slopus/happy/auth/` (`AuthApi.kt`, `AuthRepository.kt`, `AccountLinking.kt`)
- Network: `.../net/HappyHttp.kt`, `SocketIoProtocol.kt`, `SocketIoClient.kt`
- Sync and send: `.../sync/SyncApi.kt`, `UpdateTypes.kt`, `LiveUpdates.kt`, `RecordDecoder.kt`, `MessageSync.kt`, `MessageSender.kt`, `SessionOps.kt`, `RpcClient.kt`, `AccountSync.kt`
- Session agent-state parsing: `.../chat/AgentState.kt`

**Server**: `packages/happy-server/sources/app/api/routes/authRoutes.ts`, `sessionRoutes.ts`, `v3SessionRoutes.ts`, `machineRoutes` / `machinesRoutes.ts`, `accountRoutes.ts`; `packages/happy-server/sources/app/api/socket.ts`, `socket/` (`rpcHandler.ts`, `sessionUpdateHandler.ts`, and others); `docs/backend-architecture.md`.

**CLI**: `packages/happy-cli/src/api/` (encryption / types / session client), `src/claude/utils/permissionHandler.ts`, `src/claude/claudeRemoteLauncher.ts`, `src/utils/BasePermissionHandler.ts` (confirm RPC methods and parameters).

**Copy**: `packages/happy-i18n/translations/` (generate by script or pick zh-CN / en strings by hand). Icons and similar assets may be taken from `packages/store-assets` or Android resources when the license allows (MIT).

---

## 9. Milestones and acceptance

Each milestone must provide: a code commit + build artifacts + verification (unit-test output / emulator recording or screenshots / hdc log summary) + open questions. Acceptance items from the previous milestone must not regress.

### M0 — project skeleton and crypto foundation (do this first)

Deliver:

- `packages/happy-harmony` opens in DevEco Studio (ARM) and hvigor builds a debug HAP; it installs and launches on the local emulator and shows a placeholder home;
- `packages/nacl` HAR (CMake/NAPI compile succeeds and exports the primitives in 5.3);
- `packages/wire` HAR (start with the types and parsers this work needs);
- crypto unit tests (host or emulator):
  - port at least these vector tests from official `happy-ts-vectors.json` and `KnownAnswerTest`: key derivation (contentDataKey / contentKeyPair / anonId), box seed keypair, box/secretbox encrypt+decrypt, sign/verify, AES-256-GCM payload encrypt/decrypt (including version-byte layout), dataEncryptionKey unwrap, SecretKeyBackup parsing (including tolerant characters and invalid input);
  - all pass, and a test-result summary is written to `docs/progress.md`.

Acceptance: the HAP installs and launches; crypto tests are green; no keys / plaintext leak into logs.

### M1 — sign-in + session list

Deliver:

- server configuration and probe, secret-key sign-in / account creation (including backup display), sign-out;
- after sign-in, a user-scoped Socket.IO connection with heartbeat / reconnect;
- paged `/v2/sessions` fetch, decrypt, and display; sessions without dataEncryptionKey are skipped and do not crash.

Acceptance (emulator + user-hosted HTTPS `happy-server` + `happy` CLI):

- a valid secret key reaches the list and shows at least 2 real sessions (project name / summary match what Android or the CLI shows);
- disconnect and restore the network: the app reconnects and refreshes;
- a wrong secret key / wrong server address produces a readable error.

### M2 — read-only chat + live stream

Deliver:

- open a session, load history (older pages) and decrypt / render it (modern session-protocol text / thinking / tool calls / file events; basic rendering of the older format);
- append `new-message` live; `update-session` updates agentState/metadata;
- parse `agentState.requests` and show a pending-approval hint in the UI (this stage may display without answering).

Acceptance:

- while chatting with Claude Code / Codex in the CLI, new messages and tool-call cards appear on the emulator chat page within 1–2 seconds;
- after restarting the app, history still displays correctly (local cache or refetch are both acceptable);
- very long sessions page normally with acceptable jank (avoid blocking the UI thread while decrypting large batches; TaskPool / Worker may be used).

### M3 — send + permission approval + abort (MVP complete)

Deliver:

- send from the input (plaintext matches 5.5 / 5.6, encrypted POST `/v3/sessions/:id/messages`, outbox retry and echo reconciliation);
- permission-card answers (allow / allow for this session / deny / abort) take effect through encrypted RPC;
- abort of the current turn takes effect through RPC;
- connection state, send-failure messaging, and 401 handling.

Acceptance (emulator + self-hosted server + CLI + a Claude Code task that needs permission):

- a message sent from the phone is received by the CLI and the Agent replies;
- when a tool permission request fires, the phone shows the approval card; Allow lets the CLI continue; a separate Deny test shows the CLI receiving the denial and continuing / stopping;
- Abort stops the current turn;
- drop the network at send time: the message enters the outbox, is delivered after the network returns, and is not duplicated (the server deduplicates on localId);
- full regression of M1 and M2 acceptance items.

After MVP: update `packages/happy-harmony/README.md` (build, signing, emulator / device run steps), `docs/progress.md`, and add a note on installing the app to a device with hdc.

### M4 — wrap-up (optional after MVP)

- Advance scan, account linking, and P1 items as needed; evaluate tests and risk for each feature separately.

---

## 10. Test and verification environment

- Server: on Mac / Linux, start official `packages/happy-server` according to `packages/happy-server/README.md` and the official self-host docs, with HTTPS (Caddy) or a locally reachable address. Use a dedicated test `HANDY_MASTER_SECRET`.
- CLI: `HAPPY_SERVER_URL=<same server> happy claude` (or `happy codex`). Use the QR code / link shown by the CLI to verify pairing and sign-in.
- Emulator: HarmonyOS phone image from DevEco Studio Device Manager. macOS privacy settings must allow DevEco to use the Hypervisor. First launch is slow.
- Device (final acceptance / personal use): the user signs automatically in DevEco, then Run or `hdc install`. The agent must provide the exact artifact path and install command.
- Unit tests should prefer pure logic (protocol parsing, crypto vectors, outbox state machine). Encrypt / decrypt may be tested with NAPI on the host or emulator.

---

## 11. Delivery and reporting (for the implementing agent)

Each report includes:

1. milestone and requirement numbers; files changed in this step and the new directory layout;
2. how to build (commands) and artifact paths;
3. original test-result summary (pass / fail counts, failure reasons);
4. manual verification steps and results (which step, what input, what was observed);
5. deviations from the official implementation / deferred items (must be listed explicitly, never hidden);
6. risks and suggested next steps.

Forbidden: committing keys / signing files / local path config; introducing third-party frameworks or network requests not listed in this document; writing test-account or test-server passwords into the repository; claiming “done” without verification.

---

## 12. Default decisions (follow these when in doubt; record any change)

- App display name `Happy`; bundleName `com.slopus.happy.harmony` (may change if the user asks).
- Language: follow the system, Chinese first, keep English resources.
- Default server address is the official `DEFAULT_SERVER_URL`. First launch must show a server-configuration entry (or clearly show the current server and allow changing it).
- `meta.sentFrom`: `"harmony"` (if the server / CLI whitelist `sentFrom`, fall back to `"android"` and record it).
- Push, voice, billing, cloud accounts, Google login, attachment upload = out of scope (P1 is also outside this round).
- Older sessions without dataEncryptionKey and older protocol paths = unsupported, skip.

---

(End)
