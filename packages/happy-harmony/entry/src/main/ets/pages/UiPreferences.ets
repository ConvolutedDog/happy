import { common, ConfigurationConstant } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';

export type ThemeChoice = 'system' | 'light' | 'dark';
export type SessionGrouping = 'flat' | 'project';
export type ColorModeSetter = (mode: ConfigurationConstant.ColorMode) => void;

export function themeChoice(value: preferences.ValueType | undefined): ThemeChoice {
  return value === 'dark' || value === 'light' ? value : 'system';
}

export function sessionGrouping(value: preferences.ValueType | undefined): SessionGrouping {
  return value === 'project' ? 'project' : 'flat';
}

export class UiPreferences {
  private readonly store: preferences.Preferences | null;
  private readonly setColorMode: ColorModeSetter;

  constructor(store: preferences.Preferences | null, setColorMode: ColorModeSetter) {
    this.store = store;
    this.setColorMode = setColorMode;
  }

  static open(context: common.Context): UiPreferences {
    let store: preferences.Preferences | null = null;
    try { store = preferences.getPreferencesSync(context, { name: 'happy-appearance' }); } catch (_error) {}
    return new UiPreferences(store, (mode: ConfigurationConstant.ColorMode): void => {
      context.getApplicationContext().setColorMode(mode);
    });
  }

  theme(): ThemeChoice {
    try { return themeChoice(this.store?.getSync('theme', 'system')); }
    catch (_error) { return 'system'; }
  }

  grouping(): SessionGrouping {
    try { return sessionGrouping(this.store?.getSync('grouping', 'flat')); }
    catch (_error) { return 'flat'; }
  }

  archiveVisible(): boolean {
    try { return this.store?.getSync('archiveVisible', 'no') === 'yes'; }
    catch (_error) { return false; }
  }

  applyTheme(value: ThemeChoice): void {
    this.setColorMode(value === 'light' ? ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT : value === 'dark' ?
      ConfigurationConstant.ColorMode.COLOR_MODE_DARK : ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET);
  }

  async saveTheme(value: ThemeChoice): Promise<void> {
    const previous: ThemeChoice = this.theme();
    this.applyTheme(value);
    try { await this.save('theme', value, previous); }
    catch (_error) {
      try { this.applyTheme(previous); } catch (_revertError) {}
      throw new Error('appearance_save_failed');
    }
  }

  async saveGrouping(value: SessionGrouping): Promise<void> {
    await this.save('grouping', value, this.grouping());
  }

  async saveArchiveVisible(value: boolean): Promise<void> {
    await this.save('archiveVisible', value ? 'yes' : 'no', this.archiveVisible() ? 'yes' : 'no');
  }

  private async save(key: string, value: string, previous: string): Promise<void> {
    if (this.store === null) throw new Error('appearance_save_failed');
    this.store.putSync(key, value);
    try { await this.store.flush(); }
    catch (_error) {
      try { this.store.putSync(key, previous); } catch (_revertError) {}
      throw new Error('appearance_save_failed');
    }
  }
}
