import test from 'node:test';
import assert from 'node:assert/strict';
import { BusinessService } from './business-service.mjs';
import { storageFingerprint } from './business-storage-identity.mjs';

const orgId = '11111111-1111-4111-8111-111111111111';
const captureId = '22222222-2222-4222-8222-222222222222';
const name = `23-11-2026 - Google Drive - 18-35-02 - ${captureId}.1795470002.${orgId}.VGVzdGU-stamped.jpg`;
const sha = 'a'.repeat(64);
test('team video reservations keep the author and account binding and remain idempotent', async () => {
  const { service, captures, members } = fixture();
  const identity = { uid: 'ana', emailVerified: true };
  const video = name.replace('-stamped.jpg', '-stamped.mov');
  const size = 450 * 1024 * 1024;
  const bound = await storageFingerprint('googleDrive', 'owner-id', 'ana');
  assert.deepEqual(await service.reserveGoogleCapture(identity, orgId, captureId, video, size, sha, bound),
    { captureId, variant: 'stamped', state: 'reserved' });
  assert.deepEqual(await service.reserveGoogleCapture(identity, orgId, captureId, video, size, sha, bound),
    { captureId, variant: 'stamped', state: 'reserved' });
  assert.equal(captures.size, 1);
  await assert.rejects(service.reserveGoogleCapture(identity, orgId, captureId, video, size + 1, sha, bound), /capture-conflict/);
  await assert.rejects(service.reserveGoogleCapture(identity, orgId, captureId, video, 5 * 1024 ** 3 + 1, sha, bound), /invalid-request/);
  await assert.rejects(service.reserveGoogleCapture({ uid: 'ana', emailVerified: false }, orgId, captureId, video, size, sha, bound), /invalid-request/);
  members.get('ana').active = false;
  await assert.rejects(service.reserveGoogleCapture(identity, orgId, captureId, video, size, sha, bound), /forbidden/);
});

test('a synthetic team video resumes and is confirmed only after remote verification', async () => {
  const { service, captures, members } = fixture();
  const identity = { uid: 'ana', emailVerified: true };
  const video = name.replace('-stamped.jpg', '-stamped.mov');
  const bound = await storageFingerprint('googleDrive', 'owner-id', 'ana');
  await service.reserveGoogleCapture(identity, orgId, captureId, video, 1, sha, bound);
  service.prepareGoogleUpload = async ({ storage }) => ({
    session: { version: 1, iv: 'iv', ciphertext: 'sealed' }, expiresAt: 1000, ownerCredential: storage
  });
  await service.startGoogleCaptureUpload(identity, orgId, captureId, 'stamped');
  service.processGoogleUploadChunk = async ({ storage }) => ({ state: 'uploaded-unverified', itemId: 'video-file', ownerCredential: storage });
  assert.deepEqual(await service.sendGoogleCaptureChunk(identity, orgId, captureId, 'stamped', 0, new Uint8Array([1])),
    { state: 'verifying', nextOffset: 1 });
  assert.equal(captures.get(`${captureId}-stamped`).state, 'verifying');
  service.verifyGoogleUpload = async () => { throw new Error('upload-integrity-mismatch'); };
  await assert.rejects(service.verifyGoogleCapture(identity, orgId, captureId, 'stamped'), /upload-integrity-mismatch/);
  assert.equal(captures.get(`${captureId}-stamped`).state, 'verifying');
  service.verifyGoogleUpload = async ({ storage }) => ({ verified: true, ownerCredential: storage });
  assert.deepEqual(await service.verifyGoogleCapture(identity, orgId, captureId, 'stamped'), { state: 'verified', nextOffset: 1 });
  assert.deepEqual(await service.reserveGoogleCapture(identity, orgId, captureId, video, 1, sha, bound),
    { captureId, variant: 'stamped', state: 'verified' });
  assert.equal(captures.size, 1);
  members.get('ana').active = false;
  await assert.rejects(service.reserveGoogleCapture(identity, orgId, captureId, video, 1, sha, bound), /forbidden/);
});
function fixture() {
  const org = { id: orgId, ownerId: 'owner' };
  const members = new Map([['ana', { organizationId: orgId, userId: 'ana', role: 'member', active: true,
    googleDrivePendingIdentityId: 'ana-id', googleDrivePendingPermissionId: 'ana-permission', googleDrivePendingEmail: 'ana@example.com' }]]);
  const memberStorage = { status: 'granted', folderId: 'ana-folder', parentId: 'parent', ownerAccountId: 'owner-id',
    ownerPermissionId: 'owner-permission', providerAccountId: 'ana-id', memberPermissionId: 'ana-permission', email: 'ana@example.com' };
  let storage = { version: 1, iv: 'iv', ciphertext: 'sealed', providerAccountId: 'owner-id', ownerPermissionId: 'owner-permission' };
  const hierarchy = { status: 'ready', ownerId: 'owner', providerAccountId: 'owner-id', ownerPermissionId: 'owner-permission', parentId: 'parent', imagesId: 'images' };
  const captures = new Map();
  const tx = { organization: async () => org, membership: async (_, uid) => members.get(uid),
    googleDriveCredential: async () => storage, setGoogleDriveCredential: async (_, value) => { storage = value; }, googleDriveHierarchy: async () => hierarchy,
    googleMemberStorage: async (_, uid) => uid === 'ana' ? memberStorage : null,
    capture: async (_, id) => captures.get(id), createCapture: async value => captures.set(value.recordId, value),
    beginCaptureUpload: async (_, id, session, expiresAt) => Object.assign(captures.get(id), { state: 'uploading', nextOffset: 0,
      sessionVersion: session.version, sessionIv: session.iv, sessionCiphertext: session.ciphertext, sessionExpiresAt: expiresAt }),
    leaseCaptureChunk: async (_, id, leaseId, leaseExpiresAt) => Object.assign(captures.get(id), { leaseId, leaseExpiresAt }),
    completeCaptureChunk: async (_, id, result, size) => Object.assign(captures.get(id), result.state === 'pending' ?
      { state: 'uploading', nextOffset: result.nextOffset, leaseId: '', leaseExpiresAt: 0 } :
      { state: 'verifying', nextOffset: size, remoteItemId: result.itemId, leaseId: '', leaseExpiresAt: 0 }),
    markCaptureVerified: async (_, id, verifiedAt) => Object.assign(captures.get(id), { state: 'verified', verifiedAt }),
    reconcileCapture: async (_, id, result, size, verifiedAt) => Object.assign(captures.get(id), result.state === 'verified' ?
      { state: 'verified', nextOffset: size, remoteItemId: result.itemId, verifiedAt, leaseId: '', leaseExpiresAt: 0 } :
      { state: 'uploading', nextOffset: result.nextOffset, leaseId: '', leaseExpiresAt: 0 }) };
  const service = new BusinessService({ verifyToken: async identity => identity, transaction: action => action(tx), newId: () => 'lease', clock: () => 100 });
  return { service, captures, members, memberStorage, storage: () => storage, setStorage: value => { storage = value; }, hierarchy };
}

test('Google upload cannot move to a different owner account after capture', async () => {
  const { service, captures, setStorage, hierarchy } = fixture();
  const identity = { uid: 'ana', emailVerified: true };
  const expected = await storageFingerprint('googleDrive', 'owner-id', 'ana');
  await service.reserveGoogleCapture(identity, orgId, captureId, name, 123, sha, expected);
  assert.equal(captures.get(`${captureId}-stamped`).storageIdentity, expected);
  setStorage({ version: 1, iv: 'iv', ciphertext: 'sealed', providerAccountId: 'other-owner', ownerPermissionId: 'owner-permission' });
  hierarchy.providerAccountId = 'other-owner';
  await assert.rejects(service.reserveGoogleCapture(identity, orgId, captureId, name, 123, sha, expected), /forbidden|storage-configuration-changed/);
});

test('reserves Google originals and stamped photos separately and idempotently', async () => {
  const { service, captures } = fixture();
  const identity = { uid: 'ana', emailVerified: true };
  assert.deepEqual(await service.reserveGoogleCapture(identity, orgId, captureId, name, 123, sha), { captureId, variant: 'stamped', state: 'reserved' });
  assert.deepEqual(await service.reserveGoogleCapture(identity, orgId, captureId, name, 123, sha), { captureId, variant: 'stamped', state: 'reserved' });
  await service.reserveGoogleCapture(identity, orgId, captureId, name.replace('-stamped.jpg', '-original.heic'), 456, sha);
  assert.equal(captures.size, 2);
  assert.notEqual(captures.get(`${captureId}-stamped`).googleMarker, captures.get(`${captureId}-original`).googleMarker);
  assert.equal(captures.get(`${captureId}-stamped`).folderId, 'ana-folder');
});

test('Google final chunk remains unverified and membership is rechecked after upload', async () => {
  const { service, captures, members } = fixture();
  const identity = { uid: 'ana', emailVerified: true };
  await service.reserveGoogleCapture(identity, orgId, captureId, name, 1, sha);
  service.prepareGoogleUpload = async ({ storage }) => ({ session: { version: 1, iv: 'iv', ciphertext: 'encrypted' }, expiresAt: 1000, ownerCredential: storage });
  await service.startGoogleCaptureUpload(identity, orgId, captureId, 'stamped');
  service.processGoogleUploadChunk = async ({ storage }) => { members.get('ana').active = false; return { state: 'uploaded-unverified', itemId: 'file', ownerCredential: storage }; };
  await assert.rejects(service.sendGoogleCaptureChunk(identity, orgId, captureId, 'stamped', 0, new Uint8Array([1])), /forbidden/);
  assert.equal(captures.get(`${captureId}-stamped`).state, 'uploading');
  members.get('ana').active = true;
  service.clock = () => 120101;
  captures.get(`${captureId}-stamped`).sessionExpiresAt = 200000;
  service.processGoogleUploadChunk = async ({ storage }) => ({ state: 'uploaded-unverified', itemId: 'file', ownerCredential: storage });
  assert.deepEqual(await service.sendGoogleCaptureChunk(identity, orgId, captureId, 'stamped', 0, new Uint8Array([1])), { state: 'verifying', nextOffset: 1 });
  assert.equal(captures.get(`${captureId}-stamped`).state, 'verifying');
});

test('Google capture is marked verified only after integrity and membership checks', async () => {
  const { service, captures, members } = fixture();
  const identity = { uid: 'ana', emailVerified: true };
  await service.reserveGoogleCapture(identity, orgId, captureId, name, 1, sha);
  const record = captures.get(`${captureId}-stamped`);
  Object.assign(record, { state: 'verifying', remoteItemId: 'file' });
  service.verifyGoogleUpload = async () => { throw new Error('upload-integrity-mismatch'); };
  await assert.rejects(service.verifyGoogleCapture(identity, orgId, captureId, 'stamped'), /upload-integrity-mismatch/);
  assert.equal(record.state, 'verifying');
  service.verifyGoogleUpload = async ({ storage }) => { members.get('ana').active = false; return { verified: true, ownerCredential: storage }; };
  await assert.rejects(service.verifyGoogleCapture(identity, orgId, captureId, 'stamped'), /forbidden/);
  assert.equal(record.state, 'verifying');
  members.get('ana').active = true;
  service.verifyGoogleUpload = async ({ storage }) => ({ verified: true, ownerCredential: storage });
  assert.deepEqual(await service.verifyGoogleCapture(identity, orgId, captureId, 'stamped'), { state: 'verified', nextOffset: 1 });
  assert.equal(record.state, 'verified');
});

test('Google reconciliation never restarts an uncertain upload and only accepts a verified file', async () => {
  const { service, captures } = fixture();
  const identity = { uid: 'ana', emailVerified: true };
  await service.reserveGoogleCapture(identity, orgId, captureId, name, 1, sha);
  service.prepareGoogleUpload = async ({ storage }) => ({ session: { version: 1, iv: 'iv', ciphertext: 'encrypted' }, expiresAt: 1000, ownerCredential: storage });
  await service.startGoogleCaptureUpload(identity, orgId, captureId, 'stamped');
  service.reconcileGoogleUpload = async ({ storage }) => ({ state: 'restart', ownerCredential: storage });
  await assert.rejects(service.reconcileGoogleCapture(identity, orgId, captureId, 'stamped'), /upload-result-uncertain/);
  const record = captures.get(`${captureId}-stamped`);
  assert.equal(record.state, 'uploading');
  service.clock = () => 120101;
  service.reconcileGoogleUpload = async ({ storage }) => ({ state: 'verified', itemId: 'file', ownerCredential: storage });
  assert.deepEqual(await service.reconcileGoogleCapture(identity, orgId, captureId, 'stamped'), { state: 'verified', nextOffset: 1 });
  assert.equal(record.remoteItemId, 'file');
});

test('Google non-final chunks must meet provider alignment and cannot overrun', async () => {
  const { service } = fixture();
  const identity = { uid: 'ana', emailVerified: true };
  await service.reserveGoogleCapture(identity, orgId, captureId, name, 300000, sha);
  service.prepareGoogleUpload = async ({ storage }) => ({ session: { version: 1, iv: 'iv', ciphertext: 'encrypted' }, expiresAt: 1000, ownerCredential: storage });
  await service.startGoogleCaptureUpload(identity, orgId, captureId, 'stamped');
  service.processGoogleUploadChunk = async () => { throw new Error('must-not-upload'); };
  await assert.rejects(service.sendGoogleCaptureChunk(identity, orgId, captureId, 'stamped', 0, new Uint8Array(10)), /invalid-request/);
  await assert.rejects(service.sendGoogleCaptureChunk(identity, orgId, captureId, 'stamped', 0, new Uint8Array(300001)), /invalid-request/);
});

test('starts an encrypted Google session only for the bound active member', async () => {
  const { service, captures, members } = fixture();
  const identity = { uid: 'ana', emailVerified: true };
  await service.reserveGoogleCapture(identity, orgId, captureId, name, 123, sha);
  let calls = 0;
  service.prepareGoogleUpload = async ({ storage }) => { calls++; return { session: { version: 1, iv: 'session-iv', ciphertext: 'encrypted' },
    expiresAt: 1000, ownerCredential: storage }; };
  assert.deepEqual(await service.startGoogleCaptureUpload(identity, orgId, captureId, 'stamped'), { state: 'uploading', nextOffset: 0 });
  assert.deepEqual(await service.startGoogleCaptureUpload(identity, orgId, captureId, 'stamped'), { state: 'uploading', nextOffset: 0 });
  assert.equal(calls, 1);
  assert.equal(captures.get(`${captureId}-stamped`).sessionCiphertext, 'encrypted');
  members.get('ana').active = false;
  await assert.rejects(service.startGoogleCaptureUpload(identity, orgId, captureId, 'stamped'), /forbidden/);
});

test('does not commit a Google session if membership changes while preparing it', async () => {
  const { service, captures, members } = fixture();
  const identity = { uid: 'ana', emailVerified: true };
  await service.reserveGoogleCapture(identity, orgId, captureId, name, 123, sha);
  service.prepareGoogleUpload = async ({ storage }) => { members.get('ana').active = false; return {
    session: { version: 1, iv: 'session-iv', ciphertext: 'encrypted' }, expiresAt: 1000, ownerCredential: storage }; };
  await assert.rejects(service.startGoogleCaptureUpload(identity, orgId, captureId, 'stamped'), /forbidden/);
  assert.equal(captures.get(`${captureId}-stamped`).state, 'reserved');
});

test('never overwrites an existing OneDrive record and fails closed after removal', async () => {
  const { service, captures, members } = fixture();
  const identity = { uid: 'ana', emailVerified: true };
  const legacy = { authorId: 'ana', filename: 'legacy-one-drive', state: 'verified' };
  captures.set(`${captureId}-stamped`, legacy);
  await assert.rejects(service.reserveGoogleCapture(identity, orgId, captureId, name, 123, sha), /capture-conflict/);
  assert.equal(captures.get(`${captureId}-stamped`), legacy);
  members.get('ana').active = false;
  await assert.rejects(service.reserveGoogleCapture(identity, orgId, captureId, name, 123, sha), /forbidden/);
});
