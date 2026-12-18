# Localization

Settings opens from both the welcome screen and the signed-in home, and offers **System default**, **English** and **Simplified Chinese**. The choice is saved on the device, independently of the account. For an unsupported system locale, the app uses English. Chat messages, session names and other server-provided content are not translated.

Application code uses English resource identifiers. The default English catalog is `entry/src/main/resources/base/element/string.json`; the Simplified Chinese catalog is `entry/src/main/resources/zh_CN/element/string.json`. Native localization supplies dates and relative times.

To add a language:

1. Copy the default catalog into the new HarmonyOS locale-qualified resource directory. Translate values and leave keys unchanged. Keep placeholders such as `{0}`; they may be reordered.
2. Register the BCP 47 locale and its label key in `LanguageOptions` (`entry/src/main/ets/pages/UiLocalization.ets`). Add the label to the existing catalogs as well. If the language has multiple scripts, check the system-locale matching rules.
3. Run `node --import ./scripts/test-scratch.mjs packages/happy-harmony/scripts/uiSmoke.mjs` from the repository root and build the HAP. Extend catalog checks to cover the new locale. On a device, test the picker before and after sign-in, persistence after restart, and fallback when following an unsupported system locale.
