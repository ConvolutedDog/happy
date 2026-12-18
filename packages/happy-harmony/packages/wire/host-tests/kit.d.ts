// Host-only subset of the API 15 ArkTS kit declaration.
declare module '@kit.ArkTS' {
  export namespace JSON {
    export function parse(text: string): Object | null;
  }
}
