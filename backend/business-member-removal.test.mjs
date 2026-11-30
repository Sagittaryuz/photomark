import { test } from 'node:test';
import assert from 'node:assert/strict';
import { BusinessService } from './business-service.mjs';

function fixture(status) {
  const org = { id: 'org', ownerId: 'owner' };
  const members = new Map([
    ['owner', { organizationId: 'org', userId: 'owner', role: 'owner', active: true }],
    ['member', { organizationId: 'org', userId: 'member', role: 'member', active: true, storageStatus: status }]
  ]);
  let seats = 2;
  let googleStorage;
  let googleCredential = { version: 1, iv: 'iv', ciphertext: 'sealed', providerAccountId: 'owner-google', ownerPermissionId: 'owner-permission' };
  const tx = {
    organization: async () => org, membership: async (_, uid) => members.get(uid), occupiedSeats: async () => seats,
    googleMemberStorage: async () => googleStorage,
    setGoogleMemberStorage: async (_, uid, value) => { assert.equal(uid, 'member'); googleStorage = value; },
    googleDriveCredential: async () => googleCredential,
    setGoogleDriveCredential: async (_, value) => { googleCredential = value; },
    beginMemberRevocation: async (_, uid, revocationId) => { Object.assign(members.get(uid), { active: false, revocationState: 'pending', revocationId }); },
    completeMemberRevocation: async (_, uid) => { members.get(uid).revocationState = 'complete'; seats--; }
  };
  const service = new BusinessService({ verifyToken: async value => value, transaction: action => action(tx), newId: () => 'revoke', clock: () => 100 });
  return { service, members, seats: () => seats, google: () => googleStorage,
    setGoogle: value => { googleStorage = value; }, credential: () => googleCredential };
}

test('removal keeps photos, deactivates the member and releases a seat only once', async () => {
  const { service, members, seats } = fixture('not-started');
  await assert.rejects(service.removeMember({ uid: 'member' }, 'org', 'owner'), /forbidden/);
  assert.deepEqual(await service.removeMember({ uid: 'owner' }, 'org', 'member'), { complete: true });
  assert.equal(members.get('member').active, false);
  assert.equal(seats(), 1);
  assert.deepEqual(await service.removeMember({ uid: 'owner' }, 'org', 'member'), { complete: true });
  assert.equal(seats(), 1);
});

test('Google access is revoked before releasing a seat and no photo is deleted', async () => {
  const { service, setGoogle, google, seats, credential } = fixture('not-started');
  const state = { status: 'granted', folderId: 'folder', parentId: 'parent', ownerAccountId: 'owner-google',
    ownerPermissionId: 'owner-permission', memberPermissionId: 'member-permission', leaseId: '', leaseExpiresAt: 0 };
  setGoogle(state);
  let calls = 0;
  service.revokeGoogleMemberStorage = async ({ memberStorage }) => {
    calls++; assert.deepEqual(memberStorage, state);
    if (calls === 1) throw new Error('network');
    return { revoked: true, ownerCredential: credential() };
  };
  assert.deepEqual(await service.removeMember({ uid: 'owner' }, 'org', 'member'), { complete: false });
  assert.equal(seats(), 2);
  assert.equal(google().status, 'granted');
  assert.deepEqual(await service.removeMember({ uid: 'owner' }, 'org', 'member'), { complete: true });
  assert.equal(google().status, 'revoked');
  assert.equal(google().folderId, 'folder');
  assert.equal(seats(), 1);
  assert.equal(calls, 2);
});

test('Google removal waits for an in-flight grant and confirms private access afterward', async () => {
  const { service, setGoogle, seats, credential } = fixture('not-started');
  setGoogle({ status: 'provisioning', folderId: 'folder', parentId: 'parent', ownerAccountId: 'owner-google',
    ownerPermissionId: 'owner-permission', memberPermissionId: 'member-permission', leaseId: 'lease', leaseExpiresAt: 200 });
  let calls = 0;
  service.revokeGoogleMemberStorage = async () => { calls++; return { revoked: true, ownerCredential: credential() }; };
  assert.deepEqual(await service.removeMember({ uid: 'owner' }, 'org', 'member'), { complete: false });
  assert.equal(calls, 0);
  assert.equal(seats(), 2);
  service.clock = () => 201;
  assert.deepEqual(await service.removeMember({ uid: 'owner' }, 'org', 'member'), { complete: true });
  assert.equal(calls, 1);
  assert.equal(seats(), 1);
});

test('an unknown Google permission state never releases the seat', async () => {
  const { service, setGoogle, seats } = fixture('not-started');
  setGoogle({ status: 'granted', ownerAccountId: 'owner-google', ownerPermissionId: 'owner-permission' });
  assert.deepEqual(await service.removeMember({ uid: 'owner' }, 'org', 'member'), { complete: false });
  assert.equal(seats(), 2);
});

test('provider failure keeps the removal pending and the seat reserved until access is revoked', async () => {
  const { service, members, seats } = fixture('granted');
  service.revokeMemberStorage = async () => { throw new Error('offline'); };
  assert.deepEqual(await service.removeMember({ uid: 'owner' }, 'org', 'member'), { complete: false });
  assert.equal(members.get('member').active, false);
  assert.equal(members.get('member').revocationState, 'pending');
  assert.equal(seats(), 2);
  service.revokeMemberStorage = async () => true;
  assert.deepEqual(await service.removeMember({ uid: 'owner' }, 'org', 'member'), { complete: true });
  assert.equal(seats(), 1);
});

test('removal waits for an in-flight folder grant and then revokes the provider access', async () => {
  const { service, members, seats } = fixture('provisioning');
  Object.assign(members.get('member'), { oneDriveFolderId: 'folder', oneDriveGrantLeaseExpiresAt: 200 });
  let calls = 0;
  service.revokeMemberStorage = async () => { calls++; return true; };
  assert.deepEqual(await service.removeMember({ uid: 'owner' }, 'org', 'member'), { complete: false });
  assert.equal(calls, 0); assert.equal(seats(), 2);
  service.clock = () => 201;
  assert.deepEqual(await service.removeMember({ uid: 'owner' }, 'org', 'member'), { complete: true });
  assert.equal(calls, 1); assert.equal(seats(), 1);
});
