# Happy NaCl HAR

The `happy_nacl` module compiles and packages `libhappy_nacl.so` for
`arm64-v8a` and `x86_64`. Register the module at `./packages/nacl` in the
project build profile, add `"@happy/nacl": "file:../packages/nacl"` to the
entry module's dependencies, and import `nacl` from `@happy/nacl`.

The typed API is in `src/main/cpp/types/libhappy_nacl/index.d.ts`. The
exports take `Uint8Array` views and return fresh output arrays. Box and
secretbox use a 24-byte nonce and emit `MAC(16) || ciphertext`. The raw
`boxOpen` / `secretboxOpen` throw `ERR_CRYPTO_INVALID` on bad ciphertext;
map that to `null` at the app's decrypt boundary. For `boxEasy`, map
rejected key agreement to `null` if the caller uses Android-style results.
`boxKeypair()` uses the OS CSPRNG and does not hash a seed. Use
`boxSeedKeypair(seed)` only where the wire expects deterministic
libsodium-style keys. `signVerify(message, signature, publicKey)` returns
`false` on failed verification of correctly sized byte inputs.

The entry crypto adapter owns AES-256-GCM, backup secret encoding, and
protocol wrappers. Its key derivation can use `nacl.hmacSha512(key, message)`:
each child message is exactly `0x00 || UTF8(index)`, with no trailing padding.

## Verification

Run from the repository root:

```sh
node --test packages/happy-harmony/packages/nacl/test/native.test.mjs
CLANG=/usr/bin/clang HAPPY_NACL_UBSAN=1 node --test packages/happy-harmony/packages/nacl/test/native.test.mjs
HAPPY_OHOS_NATIVE=.context/harmony-sdk/sdk15/command-line-tools/sdk/default/openharmony/native \
  node packages/happy-harmony/packages/nacl/test/cross-build.mjs
JAVA_HOME=.context/harmony-sdk/temurin17-jre/Contents/Home \
  HAPPY_DEVECO_TOOLS=.context/harmony-sdk/sdk15/command-line-tools \
  node packages/happy-harmony/packages/nacl/test/har-build.mjs
```

The host tests load the C bridge through Node-API and read the official
Android `happy-ts-vectors.json` directly. They also cover published
known-answer tests, empty messages, typed-array slices and malformed
inputs. Derivation, bundle and session data-key tests compose native
primitives in the host harness; they do not execute the entry adapter.
The cross-build checks ELF architecture, dependencies and registration for
each ABI. The isolated HAR build uses `ohpm install --all`, invokes Hvigor
`assembleHar`, and checks the ArkTS entry, native declarations and both shared
libraries in the resulting archive. These checks do not run the HarmonyOS
loader on a device. Adjust the toolchain paths for other SDK installations.
The scripts use separate ignored `.context/` scratch directories and remove
them when each run exits.
