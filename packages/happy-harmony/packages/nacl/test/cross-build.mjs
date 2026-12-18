// Builds and inspects both HarmonyOS native ABIs; does not execute Ark/N-API.
import '../../../../../scripts/test-scratch.mjs';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import path from 'node:path';

if (!process.env.HAPPY_OHOS_NATIVE) {
  throw new Error('Set HAPPY_OHOS_NATIVE to the HarmonyOS SDK openharmony/native directory.');
}
const native = path.resolve(process.env.HAPPY_OHOS_NATIVE);
const source = fileURLToPath(new URL('../', import.meta.url));
const readelf = path.join(native, 'llvm', 'bin', 'llvm-readelf');

for (const [abi, machine] of [['arm64-v8a', 'AArch64'], ['x86_64', 'X86-64']]) {
  const build = path.join(process.env.TMPDIR, abi);
  const cmake = process.env.CMAKE ?? 'cmake';
  execFileSync(cmake, [
    '-S', source, '-B', build, `-DCMAKE_TOOLCHAIN_FILE=${path.join(native, 'build/cmake/ohos.toolchain.cmake')}`,
    `-DOHOS_ARCH=${abi}`, '-DOHOS_STL=none', '-DCMAKE_BUILD_TYPE=Release',
  ], { stdio: 'inherit' });
  execFileSync(cmake, ['--build', build], { stdio: 'inherit' });
  const elf = path.join(build, 'libhappy_nacl.so');
  const metadata = execFileSync(readelf, ['-h', '-d', '-Ws', elf], { encoding: 'utf8' });
  assert.match(metadata, new RegExp(`Machine:.*${machine}`));
  assert.match(metadata, /SONAME.*\[libhappy_nacl\.so]/);
  assert.match(metadata, /NEEDED.*\[libace_napi\.z\.so]/);
  assert.doesNotMatch(metadata, /NEEDED.*\[libc\+\+/);
  assert.match(metadata, /INIT_ARRAY/);
  assert.match(metadata, /UND napi_module_register\b/);
  assert.match(metadata, /\b_register_happy_nacl\b/);
  console.log(`${abi}: libhappy_nacl.so with ${machine} ELF and HarmonyOS N-API registration`);
}
