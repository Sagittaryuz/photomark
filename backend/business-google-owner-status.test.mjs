import assert from 'node:assert/strict';
import test from 'node:test';
import { googleOwnerStatus } from './business-google-owner-status.mjs';
import { createBusinessHandler } from './business-http.mjs';

function fixture() {
  const owner = { uid: 'owner', emailVerified: true };
  const org = { id: 'company', ownerId: 'owner', storageProvider: 'googleDrive' };
  const member = { userId: 'owner', role: 'owner', active: true, organizationId: 'company' };
  const credential = { providerAccountId: 'account', ownerPermissionId: 'owner-permission' };
  const hierarchy = { ...credential, status: 'ready', ownerId: 'owner', rootId: 'root', imagesId: 'images',
    photomarkId: 'photomark', organizationMarker: 'marker', parentId: 'company-folder', folderId: 'private-folder' };
  const folder = { id: hierarchy.folderId, mimeType: 'application/vnd.google-apps.folder', parents: [hierarchy.parentId],
    trashed: false, capabilities: { canListChildren: true, canAddChildren: true } };
  const acl = { permissions: [{ id: credential.ownerPermissionId, type: 'user', role: 'owner' }] };
  const records = [org, member, credential, hierarchy, null];
  const account = { ...credential, accessToken: 'synthetic-token' };
  const calls = [];
  const f = { owner, org, member, credential, hierarchy, folder, acl, records, account, calls };
  const readGoogleOwnerStatus = googleOwnerStatus({
    transaction: fn => fn({ googleDestinationRecords: async () => {
      calls.push('read');
      return structuredClone(records);
    } }),
    authorize: async ({ scope, storage }) => {
      assert.deepEqual(scope, { orgID: 'company', ownerID: owner.uid });
      assert.deepEqual(storage, credential);
      calls.push('authorize');
      if (f.error) throw f.error;
      return account;
    },
    fetchImpl: async (url, options) => {
      assert.equal(options.method ?? 'GET', 'GET');
      assert.equal(options.redirect, 'manual');
      const path = new URL(url);
      assert.equal(path.origin, 'https://www.googleapis.com');
      assert.equal(path.searchParams.has('alt'), false);
      if (path.pathname === '/drive/v3/files/private-folder') {
        assert.match(path.searchParams.get('fields'), /canAddChildren/);
        calls.push('folder');
        return Response.json(folder);
      }
      assert.equal(path.pathname, '/drive/v3/files/private-folder/permissions');
      calls.push('acl');
      f.beforeReturn?.();
      return Response.json(acl);
    }
  });
  const handler = createBusinessHandler({ authenticate: async t => t === 'test' ? owner : null,
    preAuthLimit: async () => true, rateLimit: async () => true,
    serviceForIdentity: () => ({}), readGoogleOwnerStatus });
  f.request = async (data = {}, company = 'company', token = 'test') => {
    const body = JSON.stringify(data);
    const res = await handler(new Request('https://business.example/v1/organizations/' + company + '/storage/google-drive/status',
      { method: 'POST', headers: { authorization: 'Bearer ' + token, 'content-type': 'application/json',
        'content-length': String(body.length) }, body }));
    assert.equal(res.headers.get('cache-control'), 'no-store');
    return [res.status, await res.json()];
  };
  return f;
}

test('owner status checks the exact private writable folder, without selecting or provisioning anything', async () => {
  const f = fixture();
  assert.deepEqual(await f.request(), [200, { state: 'active' }]);
  assert.deepEqual(f.calls, ['read', 'authorize', 'folder', 'acl', 'read']);
  f.org.storageProvider = 'oneDrive';
  assert.deepEqual(await f.request(), [200, { state: 'available' }]);
  assert.equal(f.org.storageProvider, 'oneDrive');
  f.calls.length = 0;
  f.records[3] = null;
  assert.deepEqual(await f.request(), [200, { state: 'linked' }]);
  f.records[2] = null;
  assert.deepEqual(await f.request(), [200, { state: 'disconnected' }]);
  f.org.storageProvider = 'googleDrive';
  assert.equal((await f.request())[0], 503);
  assert.deepEqual(f.calls, ['read', 'read', 'read']);
});

test('status refuses anonymous access, client paths and a foreign or revoked user before Google', async () => {
  const f = fixture();
  assert.equal((await f.request({}, 'company', 'invalid'))[0], 401);
  for (const key of ['ownerId', 'folderId', 'storageProvider', 'accessToken']) {
    assert.equal((await f.request({ [key]: 'other' }))[0], 400);
  }
  assert.equal((await f.request({}, 'foreign'))[0], 403);
  for (const role of ['member', 'administrator']) {
    const m = fixture();
    m.member.role = role;
    m.org.ownerId = 'someone';
    assert.equal((await m.request())[0], 403);
    assert.deepEqual(m.calls, ['read']);
  }
  f.member.revocationState = 'pending';
  assert.equal((await f.request())[0], 403);
  f.owner.emailVerified = false;
  assert.equal((await f.request())[0], 403);
  assert.ok(f.calls.every(action => action === 'read'));
});

test('status rejects identity drift, an ambiguous hierarchy, an ACL change and a read-only folder', async () => {
  for (const change of [
    f => f.account.providerAccountId = 'other', f => f.account.ownerPermissionId = 'other',
    f => f.hierarchy.ownerId = 'other', f => f.hierarchy.imagesId = f.hierarchy.parentId,
    f => f.hierarchy.providerAccountId = 'other', f => f.hierarchy.ownerPermissionId = 'other'
  ]) {
    const f = fixture(); change(f);
    assert.equal((await f.request())[0], 503);
    assert.ok(!f.calls.includes('folder'));
  }
  for (const change of [
    f => f.folder.parents = ['other'], f => f.folder.trashed = true,
    f => f.folder.capabilities.canAddChildren = false, f => f.acl.nextPageToken = 'more',
    f => f.acl.permissions.push({ type: 'anyone', role: 'reader', id: 'reader' })
  ]) {
    const f = fixture(); change(f);
    assert.deepEqual(await f.request(), [403, { error: 'google-folder-restricted' }]);
  }
});

test('status discards stale responses and keeps provider failures private', async () => {
  for (const change of [
    f => f.member.active = false, f => f.org.storageProvider = 'oneDrive',
    f => f.hierarchy.folderId = 'replacement', f => f.hierarchy.parentId = 'other',
    f => { f.records[2].providerAccountId = f.records[3].providerAccountId = 'other'; }
  ]) {
    const f = fixture(); f.beforeReturn = () => change(f);
    assert.notEqual((await f.request())[0], 200);
    assert.equal(f.calls.at(-1), 'read');
  }
  const f = fixture(); f.error = new Error('provider details are private');
  assert.deepEqual(await f.request(), [503, { error: 'unavailable' }]);
});
