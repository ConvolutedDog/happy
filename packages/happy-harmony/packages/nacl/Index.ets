import nativeNacl, { NaclApi } from 'libhappy_nacl.so';

export const nacl: NaclApi = nativeNacl;
export type { NaclApi, NaclKeyPair } from 'libhappy_nacl.so';
