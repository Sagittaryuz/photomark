import test from 'node:test';
import assert from 'node:assert/strict';
import { googleCaptureDestination } from './business-google-capture-context.mjs';

function fixture() {
  const org = { id: 'org', ownerId: 'owner' };
  const members = new Map([
    ['owner', { organizationId: 'org', userId: 'owner', role: 'owner', active: true }],
    ['ana', { organizationId: 'org', userId: 'ana', role: 'member', active: true, googleDrivePendingIdentityId: 'ana-id',
      googleDrivePendingPermissionId: 'ana-permission', googleDrivePendingEmail: 'ana@example.com' }],
  ]);
  const credential = { providerAccountId: 'owner-id', ownerPermissionId: 'owner-permission' };
  const hierarchy = { status: 'ready', ownerId: 'owner', providerAccountId: 'owner-id', ownerPermissionId: 'owner-permission',
    folderId: 'owner-folder', parentId: 'photomark', imagesId: 'images' };
  const memberStorage = { status: 'granted', folderId: 'ana-folder', parentId: 'photomark', ownerAccountId: 'owner-id',
    ownerPermissionId: 'owner-permission', providerAccountId: 'ana-id', memberPermissionId: 'ana-permission', email: 'ana@example.com' };
  const tx = { organization: async () => org, membership: async (_, uid) => members.get(uid),
    googleDriveCredential: async () => credential, googleDriveHierarchy: async () => hierarchy,
    googleMemberStorage: async (_, uid) => uid === 'ana' ? memberStorage : undefined };
  return { tx, members, credential, hierarchy, memberStorage };
}

test('resolves owner and member only to their own trusted folders', async () => {
  const { tx } = fixture();
  const owner = await googleCaptureDestination(tx, { uid: 'owner', emailVerified: true }, 'org');
  const ana = await googleCaptureDestination(tx, { uid: 'ana', emailVerified: true }, 'org');
  assert.equal(owner.folderId, 'owner-folder');
  assert.equal(owner.memberPermissionId, null);
  assert.equal(ana.folderId, 'ana-folder');
  assert.equal(ana.memberPermissionId, 'ana-permission');
});

test('fails closed for removed members, unverified identities and altered destinations', async () => {
  const f = fixture();
  await assert.rejects(googleCaptureDestination(f.tx, { uid: 'ana', emailVerified: false }, 'org'), /invalid-request/);
  f.members.get('ana').active = false;
  await assert.rejects(googleCaptureDestination(f.tx, { uid: 'ana', emailVerified: true }, 'org'), /forbidden/);
  f.members.get('ana').active = true;
  f.memberStorage.parentId = 'other';
  await assert.rejects(googleCaptureDestination(f.tx, { uid: 'ana', emailVerified: true }, 'org'), /forbidden/);
  f.memberStorage.parentId = 'photomark';
  f.credential.providerAccountId = 'other-owner';
  await assert.rejects(googleCaptureDestination(f.tx, { uid: 'ana', emailVerified: true }, 'org'), /storage-unavailable/);
});
