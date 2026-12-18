# Happy for HarmonyOS

Native ArkTS / ArkUI client, bundle name `com.slopus.happy.harmony`. A debug HAP can be built today. Emulator, device, and live-relay status is in [progress](docs/progress.md). Gaps against the official clients are in the [parity checklist](docs/official-parity.md).

## Build

The verified toolchain is the official DevEco command-line tools (HarmonyOS 5.0.2.126, API 14), Java 17, and a Node.js version the toolchain supports. Open `packages/happy-harmony` in DevEco Studio, or from the repository root run:

```bash
export DEVECO_CLI_HOME=/path/to/command-line-tools
export JAVA_HOME=/path/to/java17
bash packages/happy-harmony/scripts/build.sh --with-hars
```

`--with-hars` is optional. By default the script also looks for tools under the workspace path `.context/harmony-sdk/sdk15/command-line-tools`; `sdk15` is a local directory name and does not mean the SDK API version. The HAP and both native ABIs are checked after the build. Artifacts, relative to this directory:

- `entry/build/default/outputs/default/entry-default-unsigned.hap`
- `packages/nacl/build/default/outputs/default/happy_nacl.har`
- `packages/wire/build/default/outputs/default/happy_wire.har`

## Install on an emulator or device

1. Start a phone emulator in DevEco Studio Device Manager, or enable developer mode, USB debugging, and computer authorization on the phone.
2. In **Project Structure → Signing Configs**, enable local debug signing for the `default` product. Signing must match the bundle name and the device. Do not commit certificates, private keys, or local signing config in `build-profile.json5` or `.sign/sign-config.json5`.
3. Select the `entry` run configuration and click **Run** in DevEco. You can also build a signed HAP in DevEco and install it from the path the build prints. The CLI script above produces an unsigned package and does not replace this step.

```bash
hdc list targets
hdc -t "<target-id>" install -r "/path/to/signed.hap"
hdc -t "<target-id>" shell aa start -a EntryAbility -b com.slopus.happy.harmony
```

The first launch should show the welcome screen. Use “Connect my computer” or “Restore an existing account” to enter the account flow. The server can be changed in settings and during account setup. Point a test account at an HTTPS relay, start the official Happy CLI against the same relay, then scan the QR code or paste the pairing link. Scanning uses HarmonyOS system scan; if that is unavailable, the link can still be entered by hand. Remote servers must use HTTPS. Cleartext HTTP is allowed only for loopback addresses. On the phone, loopback means the phone itself.

## Interface language

Open Settings from the welcome screen or the signed-in home, then choose System default, English, or Simplified Chinese. The choice is stored on the device. Unsupported system languages fall back to English. The interface language does not translate chat content. To add a language, see the [localization guide](docs/localization.md).

## Layout

- `entry/`: ArkUI, startup, authentication, Socket.IO, messages, and platform storage and networking.
- `packages/nacl/`: Node-API/C cryptographic primitives.
- `packages/wire/`: protocol parsing and boundary checks, with no network or encryption dependency.
- `scripts/`: local build and host verification. These files are not packaged into the HAP.
