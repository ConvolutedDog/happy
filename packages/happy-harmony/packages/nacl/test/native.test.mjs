// Standalone host Node-API verification (not a Harmony device test).
import '../../../../../scripts/test-scratch.mjs';
import test from 'node:test';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';
import { execFileSync } from 'node:child_process';
import { readFileSync, existsSync } from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';

const here = path.dirname(fileURLToPath(import.meta.url));
const require = createRequire(import.meta.url);
function loadNative() {
  if (process.env.HAPPY_NACL_NODE) return require(path.resolve(process.env.HAPPY_NACL_NODE));
  const headers = [
    process.env.HAPPY_NODE_NAPI_INCLUDE,
    path.resolve(path.dirname(process.execPath), '../include/node'),
    '/opt/homebrew/include/node', '/usr/local/include/node', '/usr/include/node',
  ].find((dir) => dir && existsSync(path.join(dir, 'node_api.h')));
  if (!headers) throw new Error('Node-API headers unavailable; set HAPPY_NODE_NAPI_INCLUDE.');
  const output = path.join(process.env.TMPDIR, 'happy_nacl.node');
  const linker = process.platform === 'darwin' ? ['-bundle', '-undefined', 'dynamic_lookup'] : ['-shared'];
  const sanitizer = process.env.HAPPY_NACL_UBSAN === '1' ? ['-fsanitize=undefined', '-fno-sanitize-recover=all'] : [];
  execFileSync(process.env.CLANG ?? 'clang', [
    '-std=c11', '-O2', '-fPIC', '-Wall', '-Wextra', '-Werror', '-DHAPPY_NAPI_HOST',
    '-I', headers, ...sanitizer, ...linker, path.join(here, '../src/bridge.c'),
    path.join(here, '../vendor/tweetnacl/tweetnacl.c'), '-o', output,
  ], { stdio: 'inherit' });
  return require(output);
}
const nacl = loadNative();
const android = JSON.parse(readFileSync(new URL(
  '../../../../happy-android/crypto/src/test/resources/happy-ts-vectors.json', import.meta.url,
), 'utf8'));
const plain=s=>new Uint8Array(Buffer.from(s,'hex'));
const hex=b=>Buffer.from(b).toString('hex');
const filled=(n,v=0x42)=>new Uint8Array(n).fill(v);
const empty = new Uint8Array();
const utf8 = (text) => new TextEncoder().encode(text);
const join = (...parts) => new Uint8Array(Buffer.concat(parts));
const invalid = { code: 'ERR_CRYPTO_INVALID' };
const invalidType = { name: 'TypeError', code: 'ERR_INVALID_ARG_TYPE' };

// Keep failures attributable without dumping fixture keys or plaintext.
const same = (actual, expected, label) => {
  assert.ok(actual instanceof Uint8Array, `${label}: expected Uint8Array`);
  assert.ok(Buffer.from(actual).equals(Buffer.from(expected)), `${label}: byte mismatch`);
};
const sameHex = (actual, expected, label) => same(actual, plain(expected), label);
function vectors(group, check) {
  test(`Android ${group} vectors (${android[group].length})`, () => {
    for (const [index, vector] of android[group].entries()) check(vector, `${group}[${index}]`);
  });
}

test('sha512 NIST short and incremental-equivalent inputs',()=>{
 assert.equal(hex(nacl.sha512(new Uint8Array())), 'cf83e1357eefb8bdf1542850d66d8007d620e4050b5715dc83f4a921d36ce9ce47d0d13c5d85f2b0ff8318d2877eec2f63b931bd47417a81a538327af927da3e');
 assert.equal(hex(nacl.sha512(new TextEncoder().encode('abc'))), 'ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f');
 assert.equal(hex(nacl.sha512(new Uint8Array(129).fill(0xaa))), crypto.createHash('sha512').update(Buffer.alloc(129,0xaa)).digest('hex'));
});
test('secretbox classic NaCl vector 1',()=>{
 const msg=plain('be075fc53c81f2d5cf141316ebeb0c7b5228c52a4c62cbd44b66849b64244ffce5ecbaaf33bd751a1ac728d45e6c61296cdc3c01233561f41db66cce314adb310e3be8250c46f06dceea3a7fa1348057e2f6556ad6b1318a024a838f21af1fde048977eb48f59ffd4924ca1c60902e52f0a089bc76897040e082f937763848645e0705');
 const cipher=plain('f3ffc7703f9400e52a7dfb4b3d3305d98e993b9f48681273c29650ba32fc76ce48332ea7164d96a4476fb8c531a1186ac0dfc17c98dce87b4da7f011ec48c97271d2c20f9b928fe2270d6fb863d51738b48eeee314a7cc8ab932164548e526ae90224368517acfeabd6bb3732bc0e9da99832b61ca01b6de56244a9e88d5f9b37973f622a43d14a6599b1f654cb45a74e355a5');
 const k=plain('1b27556473e985d462cd51197a9a46c76009549eac6474f206c4ee0844f68389'), n=plain('69696ee955b62b73cd62bda875fc73d68219e0036b7a0b37');
 assert.equal(hex(nacl.secretboxEasy(msg,n,k)),hex(cipher));
 assert.deepEqual(nacl.secretboxOpen(cipher,n,k),msg);
 assert.throws(()=>nacl.secretboxOpen(Uint8Array.from([cipher[0]^1,...cipher.slice(1)]),n,k),e=>e.code==='ERR_CRYPTO_INVALID');
 assert.throws(()=>nacl.secretboxOpen(cipher,n,filled(32)),e=>e.code==='ERR_CRYPTO_INVALID');
 assert.throws(()=>nacl.secretboxOpen(new Uint8Array(15),n,k),e=>e.code==='ERR_CRYPTO_INVALID');
});
test('X25519 RFC 7748 and NaCl first key from Android KnownAnswerTest', () => {
  const alice = plain('77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a');
  const bob = plain('5dab087e624a8a4b79e17f8b83800ee66f3bb1292618b6fd1c2f8b27ff88e0eb');
  const alicePublic = nacl.scalarMultBase(alice), bobPublic = nacl.scalarMultBase(bob);
  sameHex(alicePublic, '8520f0098930a754748b7ddcb43ef75a0dbf3a0d26381af4eba4a98eaa9b4e6a', 'Alice public key');
  sameHex(bobPublic, 'de9edb7d7b7dc1b4d35b61c2ece435373f8343c85b78674dadfc7e146f882b4f', 'Bob public key');
  const shared = nacl.scalarMult(alice, bobPublic);
  sameHex(shared, '4a5d9d5ba4ce2de1728e3bf480350f25e07e21c947d19e3376f09b3c1e161742', 'RFC shared secret');
  same(nacl.scalarMult(bob, alicePublic), shared, 'reciprocal agreement');
  const nonce = filled(24, 91);
  const ct = nacl.boxEasy(empty, nonce, bobPublic, alice);
  same(ct, nacl.secretboxEasy(empty, nonce, plain('1b27556473e985d462cd51197a9a46c76009549eac6474f206c4ee0844f68389')), 'NaCl HSalsa20 key');
  assert.equal(ct.length, 16);
  same(nacl.boxOpen(ct, nonce, alicePublic, bob), empty, 'empty box');
  ct[0] ^= 1;
  assert.throws(() => nacl.boxOpen(ct, nonce, alicePublic, bob), invalid);
});
test('Ed25519 RFC 8032 test 3: seed, keypair, detached sign and verification',()=>{
 const seed=plain('c5aa8df43f9f837bedb7442f31dcb7b166d38535076f094b85ce3a2e0b4458f7');
 const pk='fc51cd8e6218a1a38da47ed00230f0580816ed13ba3303ac5deb911548908025';
 const sig='6291d657deec24024827e69c3abe01a30ce548a284743a445e3680d7db5ac3ac18ff9b538d16f290ae67f760984dc6594a7c15e9716ed28dc027beceea1ec40a';
 const msg=plain('af82'); const keys=nacl.signSeedKeypair(seed);
 assert.equal(keys.secretKey.byteLength,64); assert.equal(hex(keys.publicKey),pk);
 assert.equal(hex(keys.secretKey),hex(seed)+pk);
 assert.equal(hex(nacl.signDetached(msg,keys.secretKey)),sig);
 assert.equal(nacl.signVerify(msg,plain(sig),keys.publicKey),true);
 assert.equal(nacl.signVerify(plain('af83'),plain(sig),keys.publicKey),false);
 assert.equal(nacl.signVerify(msg,plain(sig.replace(/^../,'00')),keys.publicKey),false);
});
test('Node Buffer and typed-array subarray views, including empty messages',()=>{
 const msg=Buffer.from('hello Harmony');const m=Buffer.concat([Buffer.from([0]),msg,Buffer.from([0])]).subarray(1,-1);
 const n=Buffer.from(filled(24,3)),k=Buffer.from(filled(32,5));
 const c=nacl.secretboxEasy(m,n,k);assert.equal(c.byteLength,msg.byteLength+16);
 const out=nacl.secretboxOpen(c,n,k);assert.ok(out instanceof Uint8Array);assert.equal(Buffer.from(out).toString(),msg.toString());
 for(const inner of [new Uint8Array(0),Buffer.alloc(0)]) assert.equal(nacl.secretboxOpen(nacl.secretboxEasy(inner,n,k),n,k).byteLength,0);
 assert.throws(()=>nacl.secretboxEasy(new Uint16Array(32),n,k),invalidType);
});

test('Ed25519 RFC 8032 test 1 from Android KnownAnswerTest', () => {
  const seed = plain('9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60');
  const pair = nacl.signSeedKeypair(seed);
  sameHex(pair.publicKey, 'd75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a', 'public key');
  const sig = nacl.signDetached(empty, pair.secretKey);
  sameHex(sig, 'e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e065224901555fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b', 'empty signature');
  assert.equal(nacl.signVerify(empty, sig, pair.publicKey), true);

  // S + group order verifies under the old TweetNaCl implementation.
  const malleated = sig.slice();
  const order = plain('edd3f55c1a631258d69cf7a2def9de1400000000000000000000000000000010');
  for (let i = 0, carry = 0; i < order.length; i++) {
    const sum = malleated[32 + i] + order[i] + carry;
    malleated[32 + i] = sum & 255;
    carry = sum >>> 8;
  }
  assert.equal(nacl.signVerify(empty, malleated, pair.publicKey), false);
  const identity = new Uint8Array(32);
  identity[0] = 1;
  assert.equal(nacl.signVerify(empty, join(identity, new Uint8Array(32)), identity), false);
});

test('RFC 4231 HMAC-SHA512 from Android KnownAnswerTest and long keys', () => {
  sameHex(nacl.hmacSha512(utf8('Jefe'), plain('7768617420646f2079612077616e7420666f72206e6f7468696e673f')), '164b7a7bfcf819e2e395fbe73b56e0a387bd64222e831fd610270cd7ea2505549758bf75c05a994a6d034f65f8f0e6fdcaeab1a34d4a6b4b636e070a38bce737', 'RFC case 2');
  sameHex(nacl.hmacSha512(filled(20, 0x0b), plain('4869205468657265')), '87aa7cdea5ef619d4ff0b4241a1d6cb02379f4e2ce4ec2787ad0b30545e17cdedaa833b7d6b8a702038b274eaea3f4e4be9d914eeb61f1702e696c203a126854', 'RFC case 1');
  sameHex(nacl.hmacSha512(filled(20, 0xaa), filled(50, 0xdd)), 'fa73b0089d56a284efb0f0756c890be9b1b5dbdd8ee81a3655f83e33b2279d39bf3e848279a722c806b485a47e67c807b946a337bee8942674278859e13292fb', 'RFC case 3');
  for (const key of [empty, filled(128), filled(129)]) {
    const message = filled(321);
    same(nacl.hmacSha512(key, message), crypto.createHmac('sha512', key).update(message).digest(), `key length ${key.length}`);
  }
});

test('view boundaries apply to every argument, including zero-length slices', () => {
  const view = (value) => join(filled(7), value, filled(15, 0x43)).subarray(7, 7 + value.length);
  const msg = filled(57), seed = filled(32, 3), nonce = filled(24, 4), key = filled(32, 5);
  const messageView = view(msg), nonceView = view(nonce), keyView = view(key);
  const ct = nacl.secretboxEasy(messageView, nonceView, keyView);
  same(ct, nacl.secretboxEasy(msg, nonce, key), 'encrypt subarray');
  same(nacl.secretboxOpen(view(ct), nonceView, keyView), msg, 'open subarray');
  same(nacl.sha512(view(empty)), nacl.sha512(empty), 'hash empty subarray');
  same(nacl.hmacSha512(keyView, messageView), nacl.hmacSha512(key, msg), 'HMAC subarrays');
  const pair = nacl.signSeedKeypair(view(seed));
  const sig = nacl.signDetached(view(empty), view(pair.secretKey));
  assert.equal(nacl.signVerify(view(empty), view(sig), view(pair.publicKey)), true);
  const box = nacl.boxSeedKeypair(view(seed));
  same(box.secretKey, nacl.boxSeedKeypair(seed).secretKey, 'box seed subarray');
  const boxed = nacl.boxEasy(view(empty), nonceView, view(box.publicKey), view(box.secretKey));
  same(nacl.boxOpen(view(boxed), nonceView, view(box.publicKey), view(box.secretKey)), empty, 'box empty subarray');
  same(messageView, msg, 'message not mutated');
  same(nonceView, nonce, 'nonce not mutated');
  same(keyView, key, 'key not mutated');
  same(nacl.sha512(messageView), nacl.sha512(msg), 'result independent of source');
});

test('rejects invalid types, sizes, detached buffers, bad MAC and low-order points', () => {
  const key = filled(32), nonce = filled(24), sig = filled(64);
  for (const value of [null, 0, '00', {}, [], key.buffer, new DataView(key.buffer), new Int8Array(32), new Uint8ClampedArray(32), new Uint16Array(32), new Uint8Array(new SharedArrayBuffer(32))]) {
    assert.throws(() => nacl.sha512(value), invalidType);
  }
  const detached = new Uint8Array(32);
  structuredClone(detached.buffer, { transfer: [detached.buffer] });
  assert.throws(() => nacl.sha512(detached), invalidType);
  const arity = { name: 'TypeError', code: 'ERR_INVALID_ARG_COUNT' };
  assert.throws(() => nacl.sha512(), arity);
  assert.throws(() => nacl.sha512(empty, empty), arity);
  assert.throws(() => nacl.boxKeypair(empty), arity);
  for (const call of [
    () => nacl.boxSeedKeypair(filled(31)), () => nacl.signSeedKeypair(filled(33)),
    () => nacl.scalarMult(filled(33), key), () => nacl.scalarMultBase(filled(31)),
    () => nacl.boxEasy(empty, filled(23), key, key), () => nacl.boxOpen(filled(15), nonce, key, key),
    () => nacl.secretboxEasy(empty, nonce, filled(31)), () => nacl.secretboxOpen(filled(15), nonce, key),
    () => nacl.signDetached(empty, key), () => nacl.signVerify(empty, key, key),
    () => nacl.signVerify(empty, sig, filled(31)),
  ]) assert.throws(call, invalid);
  const ct = nacl.secretboxEasy(filled(32), nonce, key);
  assert.throws(() => nacl.secretboxOpen(ct, filled(24, 0), key), invalid);
  assert.throws(() => nacl.secretboxOpen(ct.subarray(0, -1), nonce, key), invalid);
  for (const p of [new Uint8Array(32), join(Uint8Array.of(1), new Uint8Array(31))]) {
    assert.throws(() => nacl.scalarMult(key, p), invalid);
    assert.throws(() => nacl.boxEasy(empty, nonce, p, key), invalid);
    assert.throws(() => nacl.boxOpen(ct, nonce, p, key), invalid);
  }
});

test('OS randomness and unseeded box keypairs', () => {
  same(nacl.random(0), empty, 'empty random request');
  const first = nacl.random(512), second = nacl.random(512);
  assert.equal(first.length, 512);
  assert.equal(second.length, 512);
  assert.ok(!Buffer.from(first).equals(Buffer.from(second)), 'random outputs differ');
  for (const length of [-1, 0.5, '32', Infinity, NaN, 2 ** 32]) {
    assert.throws(() => nacl.random(length), invalid);
  }
  const sender = nacl.boxKeypair(), receiver = nacl.boxKeypair();
  same(sender.publicKey, nacl.scalarMultBase(sender.secretKey), 'random public key');
  assert.ok(!Buffer.from(sender.secretKey).equals(Buffer.from(receiver.secretKey)), 'random secret keys differ');
  const message = filled(33), nonce = nacl.random(24);
  const ct = nacl.boxEasy(message, nonce, receiver.publicKey, sender.secretKey);
  same(nacl.boxOpen(ct, nonce, sender.publicKey, receiver.secretKey), message, 'random box');
  assert.throws(() => nacl.boxOpen(ct, nonce, sender.publicKey, sender.secretKey), invalid);
});

// Compose the native primitives using the Android KeyDerivation/Bundles
// layouts. This covers the crypto inputs to the app adapter, not its code.
const keyTreeRoot = (seed, usage) => nacl.hmacSha512(utf8(`${usage} Master Seed`), seed);
const keyTreeChild = (state, index) => nacl.hmacSha512(state.subarray(32), join(Uint8Array.of(0), utf8(index)));
const derive = (seed, usage, path) => path.reduce(keyTreeChild, keyTreeRoot(seed, usage)).subarray(0, 32);
const wrap = (message, nonce, recipientPk, ephemeralSk) => join(
  nacl.scalarMultBase(ephemeralSk), nonce, nacl.boxEasy(message, nonce, recipientPk, ephemeralSk),
);
const unwrap = (bundle, sk) => nacl.boxOpen(bundle.subarray(56), bundle.subarray(32, 56), bundle.subarray(0, 32), sk);

vectors('deriveKey', (v, label) => {
  let state = keyTreeRoot(plain(v.seedHex), v.usage);
  sameHex(state.subarray(0, 32), v.rootKeyHex, `${label} root`);
  sameHex(state.subarray(32), v.rootChainCodeHex, `${label} root chain`);
  v.path.forEach((index, i) => {
    state = keyTreeChild(state, index);
    sameHex(state.subarray(0, 32), v.children[i].keyHex, `${label} child ${i}`);
    sameHex(state.subarray(32), v.children[i].chainCodeHex, `${label} child chain ${i}`);
  });
  sameHex(state.subarray(0, 32), v.keyHex, `${label} key`);
});

vectors('sign', (v, label) => {
  const pair = nacl.signSeedKeypair(plain(v.seedHex)), message = plain(v.messageHex);
  sameHex(pair.publicKey, v.publicKeyHex, `${label} public key`);
  sameHex(pair.secretKey, v.secretKeyHex, `${label} secret key`);
  const sig = nacl.signDetached(message, pair.secretKey);
  sameHex(sig, v.signatureHex, `${label} signature`);
  assert.equal(nacl.signVerify(message, sig, pair.publicKey), true, label);
});

for (const group of ['boxSeedKeypair', 'accountLink']) {
  vectors(group, (v, label) => {
    const seed = plain(v.seedHex), pair = nacl.boxSeedKeypair(seed);
    sameHex(pair.publicKey, v.publicKeyHex, `${label} public key`);
    sameHex(pair.secretKey, v.secretKeyHex, `${label} secret key`);
    same(pair.secretKey, crypto.createHash('sha512').update(seed).digest().subarray(0, 32), `${label} raw SHA-512 prefix`);
  });
}

vectors('boxBeforeNm', (v, label) => {
  const nonce = filled(24), message = filled(19);
  const fromBox = nacl.boxEasy(message, nonce, plain(v.publicKeyHex), plain(v.secretKeyHex));
  same(fromBox, nacl.secretboxEasy(message, nonce, plain(v.sharedKeyHex)), label);
});

vectors('secretbox', (v, label) => {
  const message = plain(v.messageHex), nonce = plain(v.nonceHex), key = plain(v.keyHex);
  sameHex(nacl.secretboxEasy(message, nonce, key), v.ciphertextHex, `${label} seal`);
  same(nacl.secretboxOpen(plain(v.ciphertextHex), nonce, key), message, `${label} open`);
});

vectors('encryptBox', (v, label) => {
  sameHex(wrap(plain(v.dataHex), plain(v.nonceHex), plain(v.recipientPublicKeyHex), plain(v.ephemeralSecretKeyHex)), v.bundleHex, `${label} bundle`);
  sameHex(unwrap(plain(v.bundleHex), plain(v.recipientSecretKeyHex)), v.dataHex, `${label} plaintext`);
});

vectors('encryptBlob', (v, label) => {
  const nonce = plain(v.nonceHex), key = plain(v.keyHex), bundle = plain(v.bundleHex);
  same(join(nonce, nacl.secretboxEasy(plain(v.dataHex), nonce, key)), bundle, `${label} bundle`);
  sameHex(nacl.secretboxOpen(bundle.subarray(24), bundle.subarray(0, 24), key), v.dataHex, `${label} plaintext`);
});

vectors('secretBoxJson', (v, label) => {
  const nonce = plain(v.nonceHex), key = plain(v.secretHex), bundle = Buffer.from(v.bundleBase64, 'base64');
  const message = utf8(v.json);
  same(join(nonce, nacl.secretboxEasy(message, nonce, key)), bundle, `${label} bundle`);
  same(nacl.secretboxOpen(bundle.subarray(24), bundle.subarray(0, 24), key), message, `${label} plaintext`);
});

vectors('accountEncryption', (v, label) => {
  const master = plain(v.masterSecretHex);
  const contentSeed = derive(master, 'Happy EnCoder', ['content']);
  const content = nacl.boxSeedKeypair(contentSeed);
  const wire = Buffer.from(v.wrappedDataKeyBase64, 'base64');
  sameHex(content.publicKey, v.contentPublicKeyHex, `${label} content public key`);
  sameHex(derive(master, 'Happy Coder', ['analytics', 'id']).subarray(0, 8), v.anonId, `${label} anon ID`);
  sameHex(derive(master, 'Happy Coder', ['analytics', 'provider-account']), v.providerAccountKeyHex, `${label} provider key`);
  sameHex(derive(master, 'Happy Blobs', ['master']), v.masterBlobKeyHex, `${label} master blob key`);
  sameHex(derive(plain(v.dataKeyHex), 'Happy Blobs', ['session']), v.blobKeyHex, `${label} session blob key`);
  assert.equal(wire[0], 0, label);
  const sealed = wrap(plain(v.dataKeyHex), plain(v.nonceHex), content.publicKey, plain(v.ephemeralSecretKeyHex));
  same(join(Uint8Array.of(0), sealed), wire, `${label} wrapped data key`);
  sameHex(unwrap(wire.subarray(1), content.secretKey), v.dataKeyHex, `${label} unwrapped data key`);
});

vectors('authChallenge', (v, label) => {
  const pair = nacl.signSeedKeypair(plain(v.secretHex)), message = plain(v.challengeHex);
  sameHex(pair.publicKey, v.publicKeyHex, `${label} public key`);
  const sig = nacl.signDetached(message, pair.secretKey);
  sameHex(sig, v.signatureHex, `${label} signature`);
  assert.equal(nacl.signVerify(message, sig, pair.publicKey), true, label);
});
