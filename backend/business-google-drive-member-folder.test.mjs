import test from 'node:test';
import assert from 'node:assert/strict';
import { prepareGoogleMemberFolder } from './business-google-drive-member-folder.mjs';

const marker = '11111111-1111-4111-8111-111111111111';
const args = { accessToken: 'private', parentId: 'parent', parentParentId: 'images', ownerPermissionId: 'owner',
  memberPermissionId: 'member', name: 'Ana (ana@example.com)', marker, knownFolderId: 'folder' };
const owner = { id: 'owner', type: 'user', role: 'owner' };
const member = { id: 'member', type: 'user', role: 'writer' };

function provider({ permissions = [owner], folderMarker = marker } = {}) {
  let writes = 0;
  const fetchImpl = async (input, options = {}) => {
    const url = new URL(input);
    if (options.method === 'POST') { writes++; throw new Error('unexpected-write'); }
    const folderID = url.pathname.split('/').filter(Boolean).at(-1);
    if (folderID === 'permissions') {
      const id = url.pathname.split('/').at(-2);
      return { status: 200, json: async () => ({ permissions: id === 'parent' ? [owner] : permissions }) };
    }
    const base = { id: folderID, mimeType: 'application/vnd.google-apps.folder', trashed: false,
      capabilities: { canListChildren: true }, writersCanShare: false };
    if (folderID === 'parent') return { status: 200, json: async () => ({ ...base, parents: ['images'] }) };
    if (folderID === 'folder') return { status: 200, json: async () => ({ ...base, parents: ['parent'], name: args.name,
      appProperties: { photomarkMarker: folderMarker } }) };
    return { status: 404 };
  };
  return { fetchImpl, writes: () => writes };
}

test('recovers a previously granted member folder without making a new grant', async () => {
  const fake = provider({ permissions: [owner, member] });
  assert.deepEqual(await prepareGoogleMemberFolder({ ...args, fetchImpl: fake.fetchImpl }), { folderId: 'folder', shared: true });
  assert.equal(fake.writes(), 0);
});

test('recovers a private member folder for a later grant', async () => {
  const fake = provider();
  assert.deepEqual(await prepareGoogleMemberFolder({ ...args, fetchImpl: fake.fetchImpl }), { folderId: 'folder', shared: false });
  assert.equal(fake.writes(), 0);
});

test('revocation can inspect an existing read-only grant without accepting it for upload', async () => {
  const fake = provider({ permissions: [owner, { ...member, role: 'reader' }] });
  assert.deepEqual(await prepareGoogleMemberFolder({ ...args, allowReadOnlyGrant: true, fetchImpl: fake.fetchImpl }), { folderId: 'folder', shared: true });
  await assert.rejects(prepareGoogleMemberFolder({ ...args, fetchImpl: fake.fetchImpl }), /unsafe-google-folder/);
});

test('refuses an unexpected member, a read-only grant or a different folder marker', async () => {
  for (const options of [
    { permissions: [owner, { id: 'other', type: 'user', role: 'writer' }] },
    { permissions: [owner, { ...member, role: 'reader' }] },
    { folderMarker: '22222222-2222-4222-8222-222222222222' },
  ]) {
    const fake = provider(options);
    await assert.rejects(prepareGoogleMemberFolder({ ...args, fetchImpl: fake.fetchImpl }), /unsafe-google-folder/);
    assert.equal(fake.writes(), 0);
  }
});
