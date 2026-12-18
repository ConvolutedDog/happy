#!/usr/bin/env bash
# Build the HAR alone using the real SDK, without touching the shared app/build state.
set -euo pipefail
wire="$(cd "$(dirname "$0")/.." && pwd)"
harmony="$(cd "$wire/../.." && pwd)"
repo="$(cd "$harmony/../.." && pwd)"
sdk="${HARMONY_COMMAND_LINE_TOOLS:?Set HARMONY_COMMAND_LINE_TOOLS to the SDK command-line-tools directory}"
mkdir -p "$repo/.context"
scratch="$(mktemp -d "$repo/.context/wire-har.XXXXXX")"
trap 'rm -rf -- "$scratch"' EXIT
export TMPDIR="$scratch" TEMP="$scratch" TMP="$scratch"
export HVIGOR_USER_HOME="$scratch/hvigor-home"
export npm_config_cache="$scratch/npm-cache"
export DEVECO_SDK_HOME="$sdk/sdk"
export PATH="$sdk/bin:$PATH"

project="$scratch/project"
mkdir -p "$project/packages/wire"
cp -R "$harmony/AppScope" "$harmony/hvigor" "$harmony/hvigorfile.ts" "$harmony/oh-package.json5" "$project/"
cp -R "$wire/src" "$wire/Index.ets" "$wire/README.md" "$wire/build-profile.json5" "$wire/hvigorfile.ts" "$wire/oh-package.json5" "$wire/.ohpmignore" "$project/packages/wire/"
cp -R "$wire/host-tests" "$project/packages/wire/"
node --input-type=module - "$project" <<'JS'
import { writeFileSync } from 'node:fs';
import { join } from 'node:path';
writeFileSync(join(process.argv[2], 'build-profile.json5'), JSON.stringify({
  app: {
    products: [{ name: 'default', compatibleSdkVersion: '5.0.1(13)', runtimeOS: 'HarmonyOS' }],
    buildModeSet: [{ name: 'debug' }],
  },
  modules: [{
    name: 'happy_wire', srcPath: './packages/wire',
    targets: [{ name: 'default', applyToProducts: ['default'] }],
  }],
}));
JS
cd "$project"
"$sdk/bin/hvigorw" --mode module -p module=happy_wire@default -p product=default -p buildMode=debug assembleHar --no-daemon
shopt -s nullglob
archives=(packages/wire/build/default/outputs/default/*.har)
if (( ${#archives[@]} != 1 )); then
  echo "Expected one wire HAR, found ${#archives[@]}" >&2
  exit 1
fi
node --input-type=module - "${archives[0]}" <<'JS'
  import { execFileSync } from "node:child_process";
  import assert from "node:assert/strict";
  import { dirname, join } from "node:path/posix";
  const archive = process.argv[2];
  const entries = execFileSync("tar", ["-tf", archive], { encoding: "utf8" }).trim().split(/\r?\n/);
  const manifestPath = entries.find(p => /(^|\/)oh-package\.json5?$/.test(p));
  assert(manifestPath, "HAR package manifest missing");
  const manifest = execFileSync("tar", ["-xOf", archive, manifestPath], { encoding: "utf8" });
  assert.match(manifest, /"name"\s*:\s*"@happy\/wire"/);
  const main = /"main"\s*:\s*"([^"]+)"/.exec(manifest)?.[1];
  assert(main, "HAR manifest must declare a public entry");
  assert(entries.some(p => p.replace(/^\.\//, "") === join(dirname(manifestPath), main)), "HAR public entry missing");
  assert(!entries.some(p => /(^|\/)host-tests(\/|$)/.test(p)), "Host fixtures must not ship");
  console.log(`WIRE HAR: 1 archive; public entry present; host fixtures excluded (${entries.length} archive entries)`);
JS
