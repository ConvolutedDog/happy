// Build the real HAR in isolation, without changing the app build or its lockfiles.
import '../../../../../scripts/test-scratch.mjs';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { cpSync, existsSync, mkdirSync, readdirSync, writeFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import path from 'node:path';

if (!process.env.HAPPY_DEVECO_TOOLS) {
  throw new Error('Set HAPPY_DEVECO_TOOLS to the DevEco command-line-tools directory.');
}
const sdk = path.resolve(process.env.HAPPY_DEVECO_TOOLS);
const work = process.env.TMPDIR;
const cwd = path.join(work, 'isolated-har');
const project = fileURLToPath(new URL('../../../', import.meta.url));
const env = {
  ...process.env,
  ...(process.env.JAVA_HOME && { JAVA_HOME: path.resolve(process.env.JAVA_HOME) }),
  DEVECO_SDK_HOME: path.join(sdk, 'sdk'),
  HVIGOR_USER_HOME: path.join(work, 'hvigor'),
  OHPM_HOME: path.join(work, 'ohpm'),
  npm_config_cache: path.join(work, 'npm'),
};
mkdirSync(cwd);
for (const name of ['AppScope', 'hvigor', 'hvigorfile.ts', 'oh-package.json5']) {
  cpSync(path.join(project, name), path.join(cwd, name), { recursive: true });
}
const module = path.join(cwd, 'packages/nacl');
const owned = fileURLToPath(new URL('../', import.meta.url));
// Copy source only so concurrent production builds or existing caches cannot
// influence the probe.
mkdirSync(module, { recursive: true });
for (const name of ['.ohpmignore', 'CMakeLists.txt', 'Index.ets', 'README.md', 'build-profile.json5', 'hvigorfile.ts',
  'oh-package.json5', 'src', 'test', 'vendor', 'packages']) {
  const source = path.join(owned, name);
  if (name !== 'packages' || existsSync(source)) cpSync(source, path.join(module, name), { recursive: true });
}
writeFileSync(path.join(cwd, 'build-profile.json5'), JSON.stringify({
  app: {
    signingConfigs: [],
    products: [{ name: 'default', compatibleSdkVersion: '5.0.1(13)', runtimeOS: 'HarmonyOS' }],
    buildModeSet: [{ name: 'debug' }],
  },
  modules: [{
    name: 'happy_nacl', srcPath: './packages/nacl',
    targets: [{ name: 'default', applyToProducts: ['default'] }],
  }],
}));

const run = (binary, args) => execFileSync(path.join(sdk, 'bin', binary), args, { cwd, env, stdio: 'inherit' });
run('ohpm', ['install', '--all']);
run('hvigorw', ['assembleHar', '--mode', 'module', '-p', 'module=happy_nacl@default',
  '-p', 'product=default', '-p', 'buildMode=debug', '--no-daemon']);
const output = path.join(module, 'build');
const artifact = readdirSync(output, { recursive: true }).find((name) => name.endsWith('.har'));
assert.ok(artifact, 'expected a HAR build artifact');
const members = execFileSync('tar', ['-tf', path.join(output, artifact)], { cwd, env, encoding: 'utf8' }).split('\n');
for (const abi of ['arm64-v8a', 'x86_64']) assert.ok(members.includes(`package/libs/${abi}/libhappy_nacl.so`), `${abi} library`);
assert.ok(members.includes('package/src/main/cpp/types/libhappy_nacl/index.d.ts'), 'native declarations');
assert.ok(members.includes('package/Index.ets'), 'ArkTS package entry');
const unexpected = members.filter((name) => /(?:libc\+\+|^package\/(?:packages\/|test\/|src\/(?:bridge\.cpp|bridge_c\.c|portable\.h)))/.test(name));
assert.deepEqual(unexpected, [], 'HAR must not contain unrelated sources or the C++ standard library');
console.log(`${artifact}: checked ArkTS entry, declarations and both native ABIs`);
