// Node host checks only; never bundled into the HAR. Works on the checked .ets sources.
import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';
import process from 'node:process';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const fixture = name => JSON.parse(fs.readFileSync(path.join(root, 'host-tests', name), 'utf8'));
const sourceDir = 'src';
const files = fs.readdirSync(path.join(root, sourceDir)).filter(n => /\.(?:ets|ts)$/.test(n)).sort();
const main = JSON.parse(fs.readFileSync(path.join(root, 'oh-package.json5'), 'utf8')).main;
const src = name => fs.readFileSync(name === main ? path.join(root, name) : path.join(root, sourceDir, name), 'utf8');
const tsModule = process.env.WIRE_TYPESCRIPT_MODULE;
// TypeScript is CJS with a default export when loaded via createRequire on v6.
const tsRaw = tsModule ? createRequire(import.meta.url)(tsModule) : null;
const ts = tsRaw?.default ?? tsRaw;
if (!ts) throw Error('Set WIRE_TYPESCRIPT_MODULE to the path to an installed typescript/lib/typescript.js.');

// TypeScript rejects .ets roots, so preserve source text in virtual .ts files. Do not
// claim this is the ArkTS compiler: it checks strict TS types and imports against a tiny
// kit declaration only. No ArkTS-specific AST rules, SDK signatures, HAP/HAR build tested.
const entry = '/__wire-check__/' + main.replace(/\.ets$/, '.ts');
const virtualSrc = path.posix.join(path.posix.dirname(entry), sourceDir);
const roots = [entry, ...files.map(name => path.posix.join(virtualSrc, name.replace(/\.ets$/, '.ts')))];
const options = { strict: true, noEmit: true, target: ts.ScriptTarget.ES2022, module: ts.ModuleKind.ESNext, moduleResolution: ts.ModuleResolutionKind.Bundler, skipLibCheck: true, types: [] };
const host = ts.createCompilerHost(options);
const kit = '/__wire-check__/kit.d.ts';
const compileSources = new Map([[entry, src(main)], ...files.map(name => [
    path.posix.join(virtualSrc, name.replace(/\.ets$/, '.ts')), src(name)
])]);
compileSources.set(kit, fs.readFileSync(path.join(root, 'host-tests/kit.d.ts'), 'utf8'));
const originalGetSourceFile = host.getSourceFile.bind(host);
host.getSourceFile = (name, lang, ...args) => compileSources.has(name)
    ? ts.createSourceFile(name, compileSources.get(name), lang, true)
    : originalGetSourceFile(name, lang, ...args);
host.resolveModuleNames = (names, containing) => names.map(name => {
    const file = name.startsWith('.') ? path.posix.resolve(path.posix.dirname(containing), name) + '.ts' : '';
    return compileSources.has(file) ? { resolvedFileName: file, extension: ts.Extension.Ts } : undefined;
});
const program = ts.createProgram([...roots, kit], options, host);
const diagnostics = ts.getPreEmitDiagnostics(program);
for (const d of diagnostics) {
    const location = d.file && d.start !== undefined ? `${d.file.fileName}:${d.file.getLineAndCharacterOfPosition(d.start).line + 1}: ` : '';
    console.info(location + ts.flattenDiagnosticMessageText(d.messageText, '\n'));
}
console.info(`STRICT TYPESCRIPT ${ts.version} HOST CHECK: ${roots.length} modules, ${diagnostics.length} diagnostics`);
if (diagnostics.length) process.exit(1);

const cache = new Map();
function load(name) {
  if (cache.has(name)) return cache.get(name);
  const mod = { exports: {} };
  cache.set(name, mod.exports);
  const require = spec => {
    if (spec === '@kit.ArkTS') return { JSON: { parse: JSON.parse } };
    const match = /^\.\/(?:src\/)?(\w+?)(?:\.ets|\.ts)?$/.exec(spec);
    if (!match) throw Error('Host execution supports parser modules only, not kit: ' + spec);
    const candidate = files.find(file => file.replace(/\.(?:ets|ts)$/, '') === match[1]);
    if (!candidate) throw Error('Cannot resolve wire module ' + spec);
    return load(candidate);
  };
  const code = ts.transpileModule(src(name), { compilerOptions: { target: ts.ScriptTarget.ES2022, module: ts.ModuleKind.CommonJS, strict: true } });
  vm.runInThisContext('(function(exports, require, module){' + code.outputText + '\n})', { filename: name + ' [host transpile]' })(mod.exports, require, mod);
  return mod.exports;
}
const W = load(main);

console.info(`LOADED @happy/wire HAR entry: ${Object.keys(W).length} runtime exports`);

const { verify } = await import('./verify.mjs');
await verify({ load, fixture, assert });
console.info('WIRE BEHAVIOUR: all assertions passed');
