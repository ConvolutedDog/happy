// From repo root: node --import ./scripts/test-scratch.mjs packages/happy-harmony/scripts/storage-types.mjs
// Checks only the storage modules against the local SDK declarations; not a full ArkTS build.
import { existsSync, readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const repo = fileURLToPath(new URL('../../../', import.meta.url));
const project = path.join(repo, 'packages/happy-harmony');
const cli = process.env.DEVECO_CLI_HOME ?? path.join(repo, '.context/harmony-sdk/sdk15/command-line-tools');
const sdk = process.env.HARMONY_SDK_ROOT ?? path.join(cli, 'sdk/default/openharmony/ets');
const ts = createRequire(import.meta.url)(process.env.HARMONY_TSC ??
  path.join(cli, 'hvigor/hvigor/node_modules/typescript/lib/typescript.js'));
const wire = path.join(project, 'packages/wire/Index.ts');
const ets = path.join(project, 'entry/src/main/ets');
const roots = ['service/NativeAccountStore', 'store/AssetCustody', 'store/AccountCacheFile', 'store/KeyVault']
  .map(name => path.join(ets, name + '.ts'));
const options = { strict: true, noEmit: true, skipLibCheck: true, target: ts.ScriptTarget.ES2020, types: [] };
const host = ts.createCompilerHost(options);
const originalGetSource = host.getSourceFile.bind(host);
host.getSourceFile = (name, language, ...rest) => {
  const source = name.replace(/(?<!\.d)\.ts$/, '.ets');
  if (source !== name && existsSync(source)) return ts.createSourceFile(name, readFileSync(source, 'utf8'), language, true);
  return originalGetSource(name, language, ...rest);
};
const resolved = (name, extension) => ({ resolvedFileName: name, extension });
host.resolveModuleNames = (names, from) => names.map(id => {
  if (id === '@happy/wire') return resolved(wire, ts.Extension.Ts);
  const base = id.startsWith('.') ? path.resolve(path.dirname(from), id) :
    id.startsWith('@kit.') ? path.join(sdk, 'kits', id) : path.join(sdk, 'api', id);
  if (existsSync(base + '.d.ts')) return resolved(base + '.d.ts', ts.Extension.Dts);
  if (existsSync(base + '.ets') || existsSync(base + '.ts')) return resolved(base + '.ts', ts.Extension.Ts);
  return undefined;
});
const program = ts.createProgram(roots, options, host);
const files = roots.map(root => program.getSourceFile(root));
if (files.some(file => !file)) throw new Error('Storage source not found');
const errors = files.flatMap(file => [...program.getSyntacticDiagnostics(file), ...program.getSemanticDiagnostics(file)]);
const kit = program.getSourceFile(path.join(sdk, 'kits/@kit.AssetStoreKit.d.ts'));
if (!kit || !program.getSourceFile(path.join(sdk, 'api/@ohos.security.asset.d.ts'))) {
  throw new Error('Set HARMONY_SDK_ROOT to the SDK ets directory');
}
if (errors.length) {
  console.error(ts.formatDiagnosticsWithColorAndContext(errors, host));
  process.exitCode = 1;
} else {
  console.log('Storage TypeScript interfaces match local SDK declarations (not an ArkTS compilation).');
}
