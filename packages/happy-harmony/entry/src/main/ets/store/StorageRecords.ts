// Typed native store records. These are never persisted unencrypted; they only exist after authenticated decryption.
export interface ServerSettings { readonly version: number; readonly serverUrl: string; readonly accountId: string }
export interface StoredCredential { token: string; secret: string; serverUrl: string; accountId: string }

