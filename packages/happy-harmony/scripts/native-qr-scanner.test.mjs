// Verify the wrapper against a mocked system scanner; the camera UI itself needs a device.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { loadHostModules } from './host-service-check.mjs';

const QR_CODE = 11;
const context = {};
const scanned = value => ({ scanType: QR_CODE, originalValue: value });

function setup(t, startScanForResult, available = () => true) {
  const previous = Object.getOwnPropertyDescriptor(globalThis, 'canIUse');
  Object.defineProperty(globalThis, 'canIUse', {
    configurable: true,
    value(capability) {
      assert.equal(capability, 'SystemCapability.Multimedia.Scan.ScanBarcode');
      return available();
    }
  });
  t.after(() => {
    if (previous) Object.defineProperty(globalThis, 'canIUse', previous);
    else delete globalThis.canIUse;
  });
  const load = loadHostModules(new Map([['@kit.ScanKit', {
    scanBarcode: { startScanForResult },
    scanCore: { ScanType: { QR_CODE } }
  }]]));
  return load('platform/NativeQrScanner').scanQrCode;
}

test('opens the system camera in single QR mode and preserves the payload', async t => {
  const payload = '  happy://terminal?fixture  ';
  let call;
  const scanQrCode = setup(t, (hostContext, options) => {
    call = { hostContext, options };
    return Promise.resolve(scanned(payload));
  });
  assert.deepEqual(await scanQrCode(context), { status: 'scanned', value: payload });
  assert.equal(call.hostContext, context);
  assert.deepEqual(call.options, { scanTypes: [QR_CODE], enableMultiMode: false, enableAlbum: false });
});

test('does not open the camera without a host context or capability', async t => {
  let calls = 0;
  let available = true;
  const scanQrCode = setup(t, () => { calls++; }, () => available);
  for (const hostContext of [null, undefined]) {
    assert.deepEqual(await scanQrCode(hostContext), { status: 'unavailable', value: '' });
  }
  available = false;
  assert.deepEqual(await scanQrCode(context), { status: 'unavailable', value: '' });
  assert.equal(calls, 0);
});

test('distinguishes cancellation from failure and discards invalid scanner results', async t => {
  const next = [
    () => Promise.reject({ code: 1000500002, message: 'system detail' }),
    () => { throw new Error('system detail'); },
    () => Promise.resolve({ scanType: QR_CODE - 1, originalValue: 'wrong format' }),
    () => Promise.resolve(scanned(' ')),
    () => Promise.resolve(scanned('happy://account?fixture'))
  ];
  const scanQrCode = setup(t, () => next.shift()());
  for (const status of ['cancelled', 'failed', 'failed', 'failed']) {
    assert.deepEqual(await scanQrCode(context), { status, value: '' });
  }
  assert.deepEqual(await scanQrCode(context), { status: 'scanned', value: 'happy://account?fixture' });
});

test('allows only one system scan at a time and releases the guard afterward', async t => {
  let complete;
  let calls = 0;
  const scanQrCode = setup(t, () => {
    calls++;
    return calls === 1 ? new Promise(resolve => { complete = resolve; }) : Promise.resolve(scanned('second'));
  });
  const first = scanQrCode(context);
  assert.deepEqual(await scanQrCode(context), { status: 'busy', value: '' });
  assert.equal(calls, 1);
  complete(scanned('first'));
  assert.deepEqual(await first, { status: 'scanned', value: 'first' });
  assert.deepEqual(await scanQrCode(context), { status: 'scanned', value: 'second' });
  assert.equal(calls, 2);
});
