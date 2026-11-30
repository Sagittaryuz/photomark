import test from 'node:test';
import assert from 'node:assert/strict';
import { BusinessService } from './business-service.mjs';

const orgId = '11111111-1111-4111-8111-111111111111';
const captureId = '22222222-2222-4222-8222-222222222222';
const name = `23-11-2026 - Google Drive - 18-35-02 - ${captureId}.1795470002.${orgId}.VGVzdGU-stamped.jpg`;
const sha = 'a'.repeat(64);
function fixture() {
  const org = { id: orgId, ownerId: 'owner' };
  const members = new Map([['ana', { organizationId: orgId, userId: 'ana', role: 'member', active: true,
    googleDrivePendingIdentityId: 'ana-id', googleDrivePendingPermissionId: 'ana-permission', googleDrivePendingEmail: 'ana@example.com' }]]);
  const memberStorage = { status: 'granted', folderId: 'ana-folder', parentId: 'parent', ownerAccountId: 'owner-id',
    ownerPermissionId: 'owner-permission', providerAccountId: 'ana-id', memberPermissionId: 'ana-permission', email: 'ana@example.com' };
  const storage = { providerAccountId: 'owner-id', ownerPermissionId: 'owner-permission' };
  const hierarchy = { status: 'ready', ownerId: 'owner', providerAccountId: 'owner-id', ownerPermissionId: 'owner-permission', parentId: 'parent', imagesId: 'images' };
  const captures = new Map();
  const tx = { organization: async () => org, membership: async (_, uid) => members.get(uid),
    googleDriveCredential: async () => storage, googleDriveHierarchy: async () => hierarchy,
    googleMemberStorage: async (_, uid) => uid === 'ana' ? memberStorage : null,
    capture: async (_, id) => captures.get(id), createCapture: async value => captures.set(value.recordId, value) };
  const service = new BusinessService({ verifyToken: async identity => identity, transaction: action => action(tx), clock: () => 100 });
  return { service, captures, members, memberStorage };
}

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
