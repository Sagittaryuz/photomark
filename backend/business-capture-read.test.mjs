import { test } from 'node:test';
import assert from 'node:assert/strict';
import { BusinessService } from './business-service.mjs';
const captureId = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
function fixture() {
  const org = { id: 'org', ownerId: 'owner' };
  const member = { organizationId: 'org', userId: 'alice', role: 'member', active: true };
  const owner = { organizationId: 'org', userId: 'owner', role: 'owner', active: true };
  const photo = { organizationId: 'org', authorId: 'alice', state: 'verified', variant: 'stamped', recordId: `${captureId}-stamped`,
    captureId, remoteItemId: 'item', folderId: 'folder', driveId: 'drive', ownerProviderId: 'owner-id', sha256: 'hash' };
  const tx = { organization: async () => org, membership: async (_, uid) => uid === 'owner' ? owner : member, capture: async () => photo,
    oneDriveCredential: async () => ({ driveId: 'drive', providerAccountId: 'owner-id' }),
    googleDriveCredential: async () => ({ ownerPermissionId: 'owner-permission', providerAccountId: 'owner-id' }) };
  const service = new BusinessService({ verifyToken: async token => token, transaction: action => action(tx),
    openCapture: async () => new ReadableStream({ start(c) { c.close(); } }) });
  return { service, member, photo };
}
const user = { uid: 'alice', emailVerified: true };

test('only authorized members receive verified capture streams', async () => {
  const { service, photo } = fixture();
  assert.ok(await service.readCapture(user, 'org', captureId, true) instanceof ReadableStream);
  photo.authorId = 'bob';
  await assert.rejects(service.readCapture(user, 'org', captureId, true), /forbidden/);
});

test('Google photos follow member ownership and remain visible to the owner after author removal', async () => {
  const { service, photo } = fixture();
  Object.assign(photo, { provider: 'google-drive', ownerPermissionId: 'owner-permission', googleMarker: 'marker', authorId: 'bob' });
  let opened = 0;
  service.openGoogleCapture = async () => { opened++; return new ReadableStream({ start(c) { c.close(); } }); };
  await assert.rejects(service.readCapture(user, 'org', captureId, false), /forbidden/);
  assert.ok(await service.readCapture({ uid: 'owner', emailVerified: true }, 'org', captureId, false) instanceof ReadableStream);
  assert.equal(opened, 1);
});

test('Google photo stream is cancelled if access is revoked during preparation', async () => {
  const { service, member, photo } = fixture();
  Object.assign(photo, { provider: 'google-drive', ownerPermissionId: 'owner-permission', googleMarker: 'marker' });
  let cancelled = false;
  service.openGoogleCapture = async () => { member.active = false; return new ReadableStream({ cancel() { cancelled = true; } }); };
  await assert.rejects(service.readCapture(user, 'org', captureId, false), /forbidden/);
  assert.equal(cancelled, true);
});

test('revocation while loading a photo prevents the stream from being returned', async () => {
  const { service, member } = fixture();
  let cancelled = false;
  service.openCapture = async () => { member.active = false; return new ReadableStream({ cancel() { cancelled = true; } }); };
  await assert.rejects(service.readCapture(user, 'org', captureId, false), /forbidden/);
  assert.equal(cancelled, true);
});
