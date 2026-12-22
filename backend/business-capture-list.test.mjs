import { test } from 'node:test';
import assert from 'node:assert/strict';
import { BusinessService } from './business-service.mjs';
import { storageFingerprint } from './business-storage-identity.mjs';

function fixture() {
  const org = { id: 'org', ownerId: 'owner' };
  const members = new Map(['owner', 'alice', 'bob'].map(uid => [uid, { organizationId: 'org', userId: uid, role: uid === 'owner' ? 'owner' : 'member', active: true }]));
  const records = ['alice', 'bob'].map((authorId, index) => ({ organizationId: 'org', state: 'verified', recordId: `capture-${index}-stamped`, variant: 'stamped',
    captureId: `capture-${index}`, authorId, filename: `${index}.jpg`, createdAt: 1, byteCount: 10, sha256: String(index).repeat(64) }));
  records.push({ ...records[0], recordId: 'capture-0-original', variant: 'original' });
  const tx = { organization: async () => org, membership: async (_, uid) => members.get(uid), verifiedCapturesPage: async () => records };
  return { service: new BusinessService({ verifyToken: async token => token, transaction: action => action(tx) }), members, records, tx, org };
}
const identity = uid => ({ uid, emailVerified: true });

test('owner lists the organization photos and members only their own captures', async () => {
  const { service } = fixture();
  assert.deepEqual((await service.listCaptures(identity('owner'), 'org')).photos.map(photo => photo.authorId), ['alice', 'bob']);
  assert.deepEqual((await service.listCaptures(identity('alice'), 'org')).photos.map(photo => photo.authorId), ['alice']);
  assert.deepEqual((await service.listCaptures(identity('bob'), 'org')).photos.map(photo => photo.authorId), ['bob']);
});

test('uploaded videos are not exposed through photo or RDO listings', async () => {
  const { service, records } = fixture();
  records.push({ ...records[0], recordId: 'video-stamped', captureId: 'video', filename: 'capture-stamped.mov' });
  assert.deepEqual((await service.listCaptures(identity('owner'), 'org')).photos.map(photo => photo.captureId), ['capture-0', 'capture-1']);
  assert.deepEqual((await service.listCaptures(identity('alice'), 'org')).photos.map(photo => photo.captureId), ['capture-0']);
});

test('only the capture author receives its frozen content fingerprint', async () => {
  const { service } = fixture();
  const owner = (await service.listCaptures(identity('owner'), 'org')).photos;
  assert.ok(owner.every(photo => !Object.hasOwn(photo, 'sha256')));
  const alice = (await service.listCaptures(identity('alice'), 'org')).photos;
  assert.equal(alice[0].sha256, '0'.repeat(64));
});

test('each author can verify old and current providers only while their original bindings match', async () => {
  const { service, records, tx, org } = fixture();
  org.storageProvider = 'oneDrive';
  const google = { providerAccountId: 'google-owner', ownerPermissionId: 'google-permission' };
  const microsoft = { providerAccountId: 'microsoft-owner', driveId: 'microsoft-drive' };
  tx.googleDriveCredential = async () => google;
  tx.oneDriveCredential = async () => microsoft;
  Object.assign(records[0], { provider: 'google-drive', remoteItemId: 'google-item', googleMarker: 'marker',
    ownerProviderId: google.providerAccountId, ownerPermissionId: google.ownerPermissionId,
    storageIdentity: await storageFingerprint('googleDrive', google.providerAccountId, 'alice') });
  records.push({ ...records[0], recordId: 'capture-2-stamped', captureId: 'capture-2',
    provider: undefined, remoteItemId: 'microsoft-item', ownerProviderId: microsoft.providerAccountId,
    driveId: microsoft.driveId, storageIdentity: await storageFingerprint('oneDrive', microsoft.driveId, 'alice') });
  const rows = (await service.listCaptures(identity('alice'), 'org')).photos;
  assert.deepEqual(rows.map(row => row.storageProvider), ['googleDrive', 'oneDrive']);
  assert.deepEqual(rows.map(row => row.storageIdentity), [records[0].storageIdentity, records.at(-1).storageIdentity]);
  const ownerView = (await service.listCaptures(identity('owner'), 'org')).photos;
  assert.ok(ownerView.every(row => !Object.hasOwn(row, 'storageIdentity') && !Object.hasOwn(row, 'storageProvider')));
  google.ownerPermissionId = 'different-permission';
  microsoft.driveId = 'different-drive';
  const changed = (await service.listCaptures(identity('alice'), 'org')).photos;
  assert.ok(changed.every(row => !Object.hasOwn(row, 'storageIdentity') && !Object.hasOwn(row, 'storageProvider')));
});

test('revoked, unverified and foreign members cannot list photos', async () => {
  const { service, members } = fixture();
  members.get('alice').active = false;
  await assert.rejects(service.listCaptures(identity('alice'), 'org'), /forbidden/);
  await assert.rejects(service.listCaptures(identity('nobody'), 'org'), /forbidden/);
  await assert.rejects(service.listCaptures({ uid: 'bob', emailVerified: false }, 'org'), /invalid-request/);
  await assert.rejects(service.listCaptures(identity('bob'), 'org', '../bad'), /invalid-request/);
});
