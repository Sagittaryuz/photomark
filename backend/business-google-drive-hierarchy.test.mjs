import test from 'node:test';
import assert from 'node:assert/strict';
import { prepareGoogleDriveHierarchy } from './business-google-drive-hierarchy.mjs';

const markers = {
  imagesMarker: '11111111-1111-4111-8111-111111111111',
  photomarkMarker: '22222222-2222-4222-8222-222222222222',
  memberMarker: '33333333-3333-4333-8333-333333333333',
};

test('prepares private hierarchy in order using distinct persisted markers', async () => {
  const calls = [];
  const result = await prepareGoogleDriveHierarchy({ ...markers, accessToken: 'token', ownerPermissionId: 'owner', memberName: ' Ana ',
    checkRoot: async () => ({ folderId: 'root' }),
    createFolder: async args => { calls.push(args); return { folderId: ['images', 'photomark', 'member'][calls.length - 1] }; },
  });
  assert.deepEqual(result, { rootId: 'root', imagesId: 'images', parentId: 'photomark', folderId: 'member' });
  assert.deepEqual(calls.map(({ name, parentId, parentParentId, parentIsRoot, marker }) =>
    ({ name, parentId, parentParentId, parentIsRoot, marker })), [
    { name: 'Imagens', parentId: 'root', parentParentId: undefined, parentIsRoot: true, marker: markers.imagesMarker },
    { name: 'Photomark', parentId: 'images', parentParentId: 'root', parentIsRoot: undefined, marker: markers.photomarkMarker },
    { name: 'Ana', parentId: 'photomark', parentParentId: 'images', parentIsRoot: undefined, marker: markers.memberMarker },
  ]);
});

test('rejects invalid names and repeated markers before calling the provider', async () => {
  let contacted = false;
  const base = { ...markers, accessToken: 'token', ownerPermissionId: 'owner', memberName: 'Ana',
    checkRoot: async () => { contacted = true; return { folderId: 'root' }; } };
  await assert.rejects(prepareGoogleDriveHierarchy({ ...base, memberMarker: markers.imagesMarker }), /invalid-storage-configuration/);
  await assert.rejects(prepareGoogleDriveHierarchy({ ...base, memberName: '../outra' }), /invalid-storage-configuration/);
  assert.equal(contacted, false);
});

test('does not create descendants when an ancestor cannot be verified', async () => {
  let calls = 0;
  await assert.rejects(prepareGoogleDriveHierarchy({ ...markers, accessToken: 'token', ownerPermissionId: 'owner', memberName: 'Ana',
    checkRoot: async () => ({ folderId: 'root' }),
    createFolder: async () => { calls++; throw new Error('unsafe-google-folder'); },
  }), /unsafe-google-folder/);
  assert.equal(calls, 1);
});

test('real folder helpers recover the same hierarchy after an interrupted pass', async () => {
  const mimeType = 'application/vnd.google-apps.folder';
  const files = new Map([['root', { id: 'root', mimeType, trashed: false, capabilities: { canListChildren: true } }]]);
  let created = 0, interrupt = true;
  const fetchImpl = async (input, options = {}) => {
    const url = new URL(input);
    if (url.pathname.endsWith('/permissions')) return { status: 200, json: async () => ({ permissions: [{ id: 'owner', type: 'user', role: 'owner' }] }) };
    if (options.method === 'POST') {
      const body = JSON.parse(options.body);
      if (interrupt && body.name === 'Ana') { interrupt = false; throw new Error('network'); }
      const id = `folder${++created}`;
      const folder = { ...body, id, trashed: false, capabilities: { canListChildren: true } };
      files.set(id, folder);
      return { status: 200, json: async () => folder };
    }
    if (url.pathname === '/drive/v3/files') {
      const query = url.searchParams.get('q');
      const matches = [...files.values()].filter(file => file.parents && query.includes(`'${file.parents[0]}' in parents`) &&
        query.includes(`value='${file.appProperties.photomarkMarker}'`));
      return { status: 200, json: async () => ({ files: matches }) };
    }
    const id = url.pathname.split('/').at(-1);
    return files.has(id) ? { status: 200, json: async () => files.get(id) } : { status: 404 };
  };
  const args = { ...markers, accessToken: 'token', ownerPermissionId: 'owner', memberName: 'Ana', fetchImpl };
  await assert.rejects(prepareGoogleDriveHierarchy(args), /storage-create-unconfirmed/);
  const result = await prepareGoogleDriveHierarchy(args);
  assert.deepEqual(result, { rootId: 'root', imagesId: 'folder1', parentId: 'folder2', folderId: 'folder3' });
  assert.deepEqual(await prepareGoogleDriveHierarchy(args), result);
  assert.equal(created, 3);
});
