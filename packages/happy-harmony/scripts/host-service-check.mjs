// Strict TypeScript check of service modules, with real wire and SDK declarations. This is not ArkTS codegen.
import { readFileSync, existsSync, readdirSync } from 'node:fs';
import { dirname, resolve, join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
const repo = resolve(dirname(fileURLToPath(import.meta.url)), '../../..');
export const project = resolve(repo, 'packages/happy-harmony');
const root = resolve(project, 'entry/src/main/ets');
const tools = resolve(repo, '.context/harmony-sdk/sdk15/command-line-tools');
const sdk = process.env.HARMONY_SDK_ROOT || resolve(tools, 'sdk/default/openharmony/ets');
const kitRoots = [sdk, resolve(sdk, '../../hms/ets')];
const tsc = process.env.HARMONY_TSC || resolve(tools, 'hvigor/hvigor/node_modules/typescript/lib/typescript.js');
assert.ok(existsSync(tsc) && existsSync(sdk), 'Set HARMONY_TSC and HARMONY_SDK_ROOT from the local SDK.');
export const ts = createRequire(import.meta.url)(tsc);
const aliases = new Map([
  ['@happy/wire', resolve(project, 'packages/wire/Index.ets')],
  ['@happy/nacl', resolve(project, 'packages/nacl/Index.ets')],
  ['libhappy_nacl.so', resolve(project, 'packages/nacl/src/main/cpp/types/libhappy_nacl/index.d.ts')],
]);
function ownFile(name, from) {
  if (aliases.has(name)) return aliases.get(name);
  if (name.startsWith('.')) {
    const base = resolve(dirname(from), name);
    return [base, base + '.ets', base + '.ts', base + '.d.ts'].find(p => /\.ts$|\.ets$/.test(p) && existsSync(p));
  }
}

export function loadHostModules(mocks = new Map()) {
  const cache = new Map();
  function load(filepath) {
    if (cache.has(filepath)) return cache.get(filepath);
    const result = {};
    cache.set(filepath, result);
    const options = { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS };
    const bytes = ts.transpileModule(readFileSync(filepath, 'utf8'), {
      fileName: filepath.replace(/\.ets$/, '.ts'), compilerOptions: options
    }).outputText;
    new Function('exports', 'require', bytes)(result, name => {
      if (mocks.has(name)) return mocks.get(name);
      const file = ownFile(name, filepath);
      if (!file) throw new Error(`Unsupported host import: ${name}`);
      return load(file);
    });
    return result;
  }
  return rel => load(resolve(root, rel + '.ets'));
}

if (process.argv[1] && pathToFileURL(resolve(process.argv[1])).href === import.meta.url) {
  const actual = new Map();
  const virtual = file => {
    const path = file.replace(/\.ets$/, '.ts');
    actual.set(path, file);
    return path;
  };
  const options = { strict: true, noEmit: true, skipLibCheck: true, target: ts.ScriptTarget.ES2020,
    module: ts.ModuleKind.ES2020, moduleResolution: ts.ModuleResolutionKind.NodeJs, lib: ['lib.es2020.d.ts', 'lib.dom.d.ts'], types: [] };
  const host = ts.createCompilerHost(options);
  const get = host.getSourceFile.bind(host);
  host.getSourceFile = (file, language, ...rest) => {
    const real = actual.get(file);
    if (real && real !== file) return ts.createSourceFile(file, readFileSync(real, 'utf8'), language, true);
    return get(file, language, ...rest);
  };
  host.resolveModuleNames = (names, from) => names.map(name => {
    let path = ownFile(name, actual.get(from) ?? from);
    if (!path && name.startsWith('@')) {
      path = kitRoots.flatMap(root => ['kits', 'api', 'component', 'arkts']
        .map(dir => join(root, dir, name + '.d.ts'))).find(existsSync);
    }
    if (!path) return ts.resolveModuleName(name, from, options, host).resolvedModule;
    return { resolvedFileName: virtual(path), extension: path.endsWith('.d.ts') ? ts.Extension.Dts : ts.Extension.Ts };
  });
  const roots = ['service', 'store', 'api'].flatMap(dir => readdirSync(join(root, dir))
    .filter(name => name.endsWith('.ets')).map(name => virtual(join(root, dir, name))));
  const program = ts.createProgram(roots, options, host);
  assert.ok(program.getSourceFiles().some(file => file.fileName.endsWith('/AppServices.ts')), 'AppServices not loaded');
  const diagnostics = ts.getPreEmitDiagnostics(program).filter(d => d.code !== 1196); // ArkTS supports typed catch.
  for (const d of diagnostics) {
    const file = d.file?.fileName;
    const line = file ? d.file.getLineAndCharacterOfPosition(d.start ?? 0).line + 1 : 0;
    console.error(`${(actual.get(file) ?? file ?? '<global>').replace(project + '/', '')}:${line} TS${d.code} ${ts.flattenDiagnosticMessageText(d.messageText, ' ')}`);
  }
  if (diagnostics.length) { console.error(`${diagnostics.length} service diagnostics`); process.exitCode = 1; }
  else console.log('Service TypeScript check passed (real wire and SDK declarations; no ArkTS codegen).');
}
