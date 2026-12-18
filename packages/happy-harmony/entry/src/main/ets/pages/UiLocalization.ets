import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { intl } from '@kit.LocalizationKit';
import { resourceManager } from '@kit.LocalizationKit';

export type Translate = (key: string, ...args: string[]) => string;
export type FormatAge = (at: number, now: number) => string;

export interface LanguageOption {
  id: string;
  label: string;
}

export const LanguageOptions: LanguageOption[] = [
  { id: 'system', label: 'language_system' },
  { id: 'en-US', label: 'language_english' },
  { id: 'zh-CN', label: 'language_chinese_simplified' }
];

export function normalizeLanguage(value: string): string {
  return LanguageOptions.some((option: LanguageOption): boolean => option.id === value) ? value : 'system';
}

function supportedLocale(value: string): string {
  const locale: string = value.replace(/_/g, '-');
  const lower: string = locale.toLowerCase();
  for (const option of LanguageOptions) {
    if (option.id.toLowerCase() === lower && option.id !== 'system') return option.id;
  }
  const language: string = lower.split('-')[0];
  // Avoid selecting the Simplified Chinese catalog on a Traditional Chinese device.
  if (language === 'zh' && /-(hant|hk|tw|mo)(?:-|$)/.test(lower)) return 'en-US';
  for (const option of LanguageOptions) {
    if (option.id.toLowerCase().startsWith(language + '-')) return option.id;
  }
  return 'en-US';
}

// Substitute once: parameters may be user or server text containing literal braces.
export function formatText(pattern: string, args: string[]): string {
  return pattern.replace(/\{(\d+)\}/g, (match: string, index: string): string => args[Number(index)] ?? match);
}

const PreferenceKey: string = 'language';

export class UiLocalization {
  private readonly base: resourceManager.ResourceManager;
  private readonly store: preferences.Preferences | null;
  private active: resourceManager.ResourceManager;
  private selected: string = '';
  private relative: intl.RelativeTimeFormat = new intl.RelativeTimeFormat('en-US');
  private date: intl.DateTimeFormat = new intl.DateTimeFormat('en-US', { month: 'short', day: 'numeric' });
  private fullDate: intl.DateTimeFormat = new intl.DateTimeFormat('en-US', { year: 'numeric', month: 'long', day: 'numeric' });

  constructor(manager: resourceManager.ResourceManager, store: preferences.Preferences | null) {
    this.base = manager;
    this.active = manager;
    this.store = store;
  }

  static open(context: common.Context): UiLocalization {
    let store: preferences.Preferences | null = null;
    try { store = preferences.getPreferencesSync(context, { name: 'happy-ui' }); } catch (_error) {}
    return new UiLocalization(context.resourceManager, store);
  }

  restore(): string {
    try {
      const value: preferences.ValueType | undefined = this.store?.getSync(PreferenceKey, 'system');
      return typeof value === 'string' ? normalizeLanguage(value) : 'system';
    } catch (_error) { return 'system'; }
  }

  async save(value: string): Promise<void> {
    if (this.store === null) throw new Error('language_preference_unavailable');
    const previous: string = this.restore();
    this.store.putSync(PreferenceKey, normalizeLanguage(value));
    try {
      await this.store.flush();
    } catch (_error) {
      try { this.store.putSync(PreferenceKey, previous); } catch (_revertError) {}
      throw new Error('language_preference_unavailable');
    }
  }

  use(value: string, systemLocale: string): void {
    const language: string = normalizeLanguage(value);
    const selection: string = language === 'system' ? `system:${systemLocale}` : language;
    if (selection === this.selected) return;
    try {
      const configuration: resourceManager.Configuration = this.base.getConfigurationSync();
      const locale: string = language === 'system' ? supportedLocale(systemLocale || configuration.locale) : language;
      configuration.locale = locale;
      const resources: resourceManager.ResourceManager = this.base.getOverrideResourceManager(configuration);
      this.relative = new intl.RelativeTimeFormat(locale);
      this.date = new intl.DateTimeFormat(locale, { month: 'short', day: 'numeric' });
      this.fullDate = new intl.DateTimeFormat(locale, { year: 'numeric', month: 'long', day: 'numeric' });
      this.active = resources;
    } catch (_error) {
      // Resource overrides must not prevent the app from opening with its base resources.
      this.active = this.base;
    }
    this.selected = selection;
  }

  text(key: string, ...args: string[]): string {
    try {
      return formatText(this.active.getStringByNameSync(key), args);
    } catch (_error) {
      if (this.active !== this.base) {
        try { return formatText(this.base.getStringByNameSync(key), args); } catch (_fallbackError) {}
      }
      return key;
    }
  }

  age(at: number, now: number): string {
    if (!Number.isFinite(at) || at <= 0) return '';
    const elapsed: number = Math.max(0, now - at);
    if (elapsed < 60000) return this.text('time_just_now');
    if (elapsed < 3600000) return this.relative.format(-Math.floor(elapsed / 60000), 'minute');
    if (elapsed < 86400000) return this.relative.format(-Math.floor(elapsed / 3600000), 'hour');
    return this.date.format(new Date(at));
  }

  day(at: number): string {
    if (!Number.isFinite(at) || at <= 0) return '';
    const date: Date = new Date(at);
    if (!Number.isFinite(date.getTime())) return '';
    const now: Date = new Date();
    if (date.toDateString() === now.toDateString()) return this.text('archive_today');
    now.setDate(now.getDate() - 1);
    if (date.toDateString() === now.toDateString()) return this.text('archive_yesterday');
    return this.fullDate.format(date);
  }
}
