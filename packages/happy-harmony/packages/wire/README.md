# Happy Harmony wire HAR

The public import is `@happy/wire`, backed by `Index.ets` and the `happy_wire` HAR module. It has no network, encryption, or third-party runtime dependency. Protocol models and parsers are ArkTS; `src/JsonObject.ts` supplies only the dynamic-key operations ArkTS cannot express. The app can consume the source package; the standalone HAR check registers that same module in a disposable project.

## Protocol and API notes

- `decodeStandardBytes(text)` requires standard Base64 and exact RFC 4648 padding. `decodeBase64(text, urlSafe)` is the Android-style compatibility decoder for either legal padding form in the chosen alphabet; unused bits must still be zero. `decodeBase64Url(text, true)` checks the padded form, while its default checks the unpadded form. `encodeBase64(bytes, true)` now defaults to unpadded URL-safe encoding. `normalizeBase64Url` accepts either URL-safe padding form and returns unpadded text. REST and Socket.IO ciphertext fields remain opaque strings at the JSON/schema boundary, even when empty.
- `parseJson` accepts JSON primitives and arrays, including literal `null`; object-specific parsers still reject non-objects. `parseAcknowledgedEvent({})` accepts the server’s ping acknowledgment. An empty successful history page is `{messages:[],hasMore:false}`; an empty V2 session page has `nextCursor:null`. `parseRpcAck` preserves absent, `null`, or opaque `result` values and no longer adds a default error string. Callers decide how to present errors and whether to decrypt a result.
- `permissionParams` writes `allowTools` for outgoing RPC. Completed approval history uses Android’s precedence: use valid `allowedTools` (including `[]`), else valid `allowTools`; if neither is valid, `resolvedAllowedTools` and `CompletedPermissionRequest.allowedTools` return `undefined`. Malformed optional fields do not erase an otherwise valid past decision. Missing/invalid permission maps are empty and only literal `true` sets `controlledByUser`. The separate abort RPC uses Android’s `abortParams(isRig)` contract.
- `SessionActivity.thinking` is optional, not silently set to `false` when absent. Provider token tier belongs to `SessionEnvelope.usage.service_tier`; `claudeUuid` and `codexItemId` are optional nonempty strings. Message metadata preserves additive keys for caller compatibility; base `happy-wire` strips unknown meta keys. Subagent IDs are treated as opaque strings by the Harmony reader (unlike happy-wire’s CUID2 refinement).

## Verification

Run from the repository root with Node 22.18+ (import hooks and native TypeScript stripping) and npm. Dependencies and SDK build output stay under ignored `.context/`, with cleanup on exit.

```sh
(
  set -e
  mkdir -p "$PWD/.context"
  scratch=$(mktemp -d "$PWD/.context/wire-verify.XXXXXX")
  trap 'rm -rf -- "$scratch"' EXIT
  export TMPDIR="$scratch" TEMP="$scratch" TMP="$scratch" npm_config_cache="$scratch/cache"
  npm install --prefix "$scratch" --no-audit --no-fund --save-exact \
    typescript@5.9.3 zod@4.4.3 @paralleldrive/cuid2@2.3.1 &&
    WIRE_SCHEMA_NODE_MODULES="$scratch/node_modules" \
      node packages/happy-harmony/packages/wire/host-tests/fixtures.mjs --check &&
    WIRE_TYPESCRIPT_MODULE="$scratch/node_modules/typescript/lib/typescript.js" \
      node packages/happy-harmony/packages/wire/host-tests/check.mjs
)
```

Omit `--check` to regenerate the JSON from the **current** `packages/happy-wire/src` with real Zod/CUID2. Route literals are transcribed from `sessionRoutes.ts`, `v3SessionRoutes.ts`, `authRoutes.ts`, and the `pingHandler.ts`, `sessionUpdateHandler.ts` and `rpcHandler.ts` socket handlers. Agent-state grant cases follow Android’s `chat/AgentState.kt`; RPC choices and abort parameters follow `sync/SessionOps.kt`. These are synthetic inputs, not credentials or real user data.

Baseline: TypeScript 6.0.3 reported 2 compiler-option errors; TypeScript 5.9.3 reached runtime with 102 passing and 20 failing groups. With the repaired harness and wire module, the fixture generator checks 3 messages, 4 update fixtures, 15 valid and 54 invalid envelopes. The host runner reports 10 modules, 0 type diagnostics, 73 runtime exports, and 153 passing groups (0 failed), including `7 × 256` Base64 byte round trips in both alphabets. Host execution uses Node JSON in place of the SDK parser.

With the DevEco command-line tools installed (verified on HarmonyOS 5.0.2.126, API 14):

```sh
HARMONY_COMMAND_LINE_TOOLS=/path/to/command-line-tools \
  bash packages/happy-harmony/packages/wire/host-tests/check-har.sh
```

`assembleHar` compiled successfully and produced one unsigned archive under `packages/wire/build/default/outputs/default/` in the disposable project. The archive check verifies that its `@happy/wire` manifest points to an existing public entry and that host fixtures are excluded. The tested Hvigor version warns on the `0.x` module version; this did not block local packaging. This check does not build the HAP or exercise an emulator/device.
