/** A sign-in callback is never queued for another account or handed to chat/deep-link routing. */
export class OAuthCallbackInbox {
  private listener: ((uri: string) => void) | null = null;

  listen(listener: (uri: string) => void): () => void {
    this.listener = listener;
    return (): void => { if (this.listener === listener) this.listener = null; };
  }

  offer(uri: string | undefined, action?: string): boolean {
    if (typeof uri !== 'string' || (uri !== 'happy://oauth/callback' && !uri.startsWith('happy://oauth/callback?'))) return false;
    if (action !== undefined && action !== '' && action !== 'ohos.want.action.viewData') return true;
    if (uri.length <= 16384 && !/[\u0000-\u0020\u007f#]/.test(uri)) {
      try { this.listener?.(uri); } catch (_error) {}
    }
    return true;
  }
}

export const oauthCallbackInbox: OAuthCallbackInbox = new OAuthCallbackInbox();
