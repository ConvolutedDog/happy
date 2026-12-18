import { AbilityConstant, Configuration, UIAbility, Want } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { systemDeepLinkInbox } from '../platform/SystemDeepLinks';
import { oauthCallbackInbox } from '../platform/OAuthCallbackInbox';
import { appRuntimeBackground, startAppRuntime, stopAppRuntime } from '../service/AppRuntime';

export default class EntryAbility extends UIAbility {
  onCreate(want: Want, _launchParam: AbilityConstant.LaunchParam): void {
    startAppRuntime(this.context);
    this.routeLink(want);
  }

  onNewWant(want: Want, _launchParam: AbilityConstant.LaunchParam): void {
    this.routeLink(want);
  }

  private routeLink(want: Want): void {
    if (!oauthCallbackInbox.offer(want.uri, want.action)) systemDeepLinkInbox.offer(want.uri, want.action);
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    windowStage.loadContent('pages/HarmonyHome');
  }

  onConfigurationUpdate(configuration: Configuration): void {
    if (configuration.language !== undefined) AppStorage.setOrCreate('happySystemLocale', configuration.language);
  }

  onBackground(): void {
    appRuntimeBackground(true);
  }

  onForeground(): void {
    appRuntimeBackground(false);
  }

  onDestroy(): void {
    stopAppRuntime();
  }
}
