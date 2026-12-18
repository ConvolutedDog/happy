#!/usr/bin/env bash
# Build the unsigned HarmonyOS debug HAP with official DevEco command-line tools.
set -euo pipefail

if [[ $# -gt 1 || ( $# -eq 1 && "$1" != "--with-hars" ) ]]; then
  printf 'Usage: %s [--with-hars]\n' "$0" >&2
  exit 2
fi

project_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
repo_dir="$(cd -- "$project_dir/../.." && pwd -P)"
sdk_dir="$repo_dir/.context/harmony-sdk"
cli_dir="${DEVECO_CLI_HOME:-$sdk_dir/sdk15/command-line-tools}"

if [[ ! -x "$cli_dir/bin/hvigorw" || ! -x "$cli_dir/bin/ohpm" ]]; then
  printf 'Set DEVECO_CLI_HOME to the official DevEco command-line-tools directory.\n' >&2
  exit 1
fi
cli_dir="$(cd -- "$cli_dir" && pwd -P)"

mkdir -p "$repo_dir/.context"
scratch="$(mktemp -d "$repo_dir/.context/harmony-build.XXXXXXXX")"
trap 'rm -rf -- "$scratch"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
export TMPDIR="$scratch" TEMP="$scratch" TMP="$scratch"
export DEVECO_SDK_HOME="$cli_dir/sdk"
export HVIGOR_USER_HOME="${HVIGOR_USER_HOME:-$scratch/hvigor}"
export npm_config_cache="${npm_config_cache:-$scratch/npm}"
export JAVA_TOOL_OPTIONS="${JAVA_TOOL_OPTIONS:+$JAVA_TOOL_OPTIONS }-Djava.io.tmpdir=\"$scratch\""

local_java="$sdk_dir/temurin17-jre/Contents/Home"
if [[ -z "${JAVA_HOME:-}" && -x "$local_java/bin/java" ]]; then
  export JAVA_HOME="$local_java"
fi
if [[ -n "${JAVA_HOME:-}" ]]; then
  export PATH="$JAVA_HOME/bin:$PATH"
fi
if ! java -version >/dev/null 2>&1; then
  printf 'Set JAVA_HOME to a Java 17 runtime or add Java to PATH for the SDK packager.\n' >&2
  exit 1
fi

cd -- "$project_dir"
HOME="$scratch" "$cli_dir/bin/ohpm" install --all
"$cli_dir/bin/hvigorw" --mode module \
  -p product=default -p module=entry@default -p buildMode=debug \
  -c properties.enableSignTask=false --no-incremental --no-daemon assembleHap

hap="$project_dir/entry/build/default/outputs/default/entry-default-unsigned.hap"
if [[ ! -s "$hap" ]]; then
  printf 'Hvigor did not produce the expected unsigned HAP: %s\n' "$hap" >&2
  exit 1
fi
unzip -tq "$hap"
members="$(unzip -Z1 "$hap")"
for required in ets/modules.abc resources.index libs/arm64-v8a/libhappy_nacl.so libs/x86_64/libhappy_nacl.so; do
  if [[ $'\n'"$members"$'\n' != *$'\n'"$required"$'\n'* ]]; then
    printf 'Debug HAP is missing %s\n' "$required" >&2
    exit 1
  fi
done
printf 'Unsigned debug HAP: %s\n' "$hap"

if [[ ${1:-} == "--with-hars" ]]; then
  for library in nacl wire; do
    "$cli_dir/bin/hvigorw" --mode module \
      -p product=default -p "module=happy_${library}@default" -p buildMode=debug \
      --no-incremental --no-daemon assembleHar
    har="$project_dir/packages/$library/build/default/outputs/default/happy_$library.har"
    if [[ ! -s "$har" ]]; then
      printf 'Hvigor did not produce the expected HAR: %s\n' "$har" >&2
      exit 1
    fi
    printf 'Debug HAR: %s\n' "$har"
  done
fi
