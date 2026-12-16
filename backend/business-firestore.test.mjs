import { test } from 'node:test';
import assert from 'node:assert/strict';
import { firestoreTransactions } from './business-firestore.mjs';
import { BusinessService } from './business-service.mjs';
import { googleCaptureDestination } from './business-google-capture-context.mjs';

const encoded = value => Object.fromEntries(Object.entries(value).map(([k, v]) => [k,
  typeof v === 'string' ? { stringValue: v } : typeof v === 'boolean' ? { booleanValue: v } : { integerValue: String(v) }]));

function destinationFixture(change = rows => rows) {
  const calls = [];
  const org = 'company', owner = 'owner';
  const storage = { providerAccountId: 'account', ownerPermissionId: 'permission' };
  const docs = {
    '': { id: org, ownerId: owner },
    '/members/owner': { organizationId: org, userId: owner, active: true, role: 'owner' },
    '/private/google-drive': storage,
    '/state/google-drive-hierarchy': { ...storage, status: 'ready', ownerId: owner, parentId: 'parent', imagesId: 'images', folderId: 'folder' },
  };
  const fetchImpl = async (url, options) => {
    const action = url.split(':').at(-1), body = JSON.parse(options.body);
    calls.push({ action, body });
    if (action === 'beginTransaction') return Response.json({ transaction: 'test' });
    if (action !== 'batchGet') return Response.json({});
    assert.equal(body.transaction, 'test');
    return Response.json(change(body.documents.map(name => {
      const doc = docs[name.split('/organizations/company')[1]];
      return doc ? { found: { name, fields: encoded(doc) } } : { missing: name };
    }).reverse()));
  };
  const transaction = firestoreTransactions({ projectId: 'project-123', accessToken: async () => 'test', fetchImpl });
  const read = () => transaction(tx => googleCaptureDestination(tx, { uid: owner, emailVerified: true }, org));
  return { calls, read, docs, transaction };
}

test('Drive destination uses one unordered batch per transaction and rechecks revocation', async () => {
  const { read, docs, calls } = destinationFixture();
  assert.equal((await read()).folderId, 'folder');
  assert.deepEqual(calls.map(c => c.action), ['beginTransaction', 'batchGet', 'commit']);
  assert.equal(new Set(calls[1].body.documents).size, 5);
  docs['/members/owner'].active = false;
  await assert.rejects(read(), /forbidden/);
  assert.equal(calls.at(-1).action, 'rollback');
  assert.equal(calls.filter(c => c.action === 'batchGet').length, 2);
});

test('Drive destination rejects partial, duplicate, ambiguous and cross-organization batch results', async () => {
  for (const change of [
    rows => rows.slice(1),
    rows => [rows[1], ...rows.slice(1)],
    rows => [{ ...rows[0], found: rows[1].found }, ...rows.slice(1)],
    rows => [{ missing: rows[0].missing.replace('/company/', '/other/') }, ...rows.slice(1)],
    rows => [null, ...rows.slice(1)],
    rows => [{ ...rows[0], error: { code: 403 } }, ...rows.slice(1)],
  ]) {
    const { calls, read } = destinationFixture(change);
    await assert.rejects(read(), /invalid-read/);
    assert.equal(calls.at(-1).action, 'rollback');
    assert.ok(!calls.some(c => c.action === 'commit'));
  }
});

test('a consistent pair of foreign records cannot authorize the requested organization', async () => {
  const { read, docs } = destinationFixture();
  docs[''].id = docs['/members/owner'].organizationId = 'other-company';
  await assert.rejects(read(), /forbidden/);
});

test('reselecting Drive verifies the owner and folder without rewriting the organization', async () => {
  const { docs, calls, transaction } = destinationFixture();
  const service = new BusinessService({ transaction, verifyToken: async token => token });
  const owner = { uid: 'owner', emailVerified: true };
  const select = () => service.selectOrganizationStorage(owner, 'company', 'googleDrive');
  docs[''].storageProvider = 'googleDrive';
  assert.deepEqual(await select(), { storageProvider: 'googleDrive' });
  assert.deepEqual(calls.at(-1).body.writes, []);
  assert.deepEqual(calls.map(c => c.action), ['beginTransaction', 'batchGet', 'commit']);
  const member = docs['/members/owner'];
  member.revocationState = 'pending';
  await assert.rejects(select(), /forbidden/);
  delete member.revocationState;
  docs['/state/google-drive-hierarchy'].ownerPermissionId = 'different';
  await assert.rejects(select(), /storage-unavailable/);
  docs['/state/google-drive-hierarchy'].ownerPermissionId = 'permission';
  docs[''].storageProvider = 'oneDrive';
  await select();
  const writes = calls.at(-1).body.writes;
  assert.equal(writes.length, 1);
  assert.deepEqual(writes[0].updateMask.fieldPaths, ['storageProvider']);
  assert.deepEqual(writes[0].update.fields, encoded({ storageProvider: 'googleDrive' }));
});

test('transaction reads trusted state and atomically writes member, counter and invitation', async () => {
  const calls = [];
  const mock = async (url, options) => {
    const body = JSON.parse(options.body); calls.push({ url, body });
    assert.equal(options.headers.authorization, 'Bearer server-token');
    if (url.endsWith(':beginTransaction')) return { ok: true, json: async () => ({ transaction: 'tx' }) };
    if (url.endsWith(':batchGet')) {
      const name = body.documents[0];
      const doc = name.endsWith('/state/seats') ? { count: 5 } : null;
      return { ok: true, json: async () => [doc ? { found: { name, fields: encoded(doc) } } : { missing: name }] };
    }
    return { ok: true, json: async () => ({}) };
  };
  const transact = firestoreTransactions({ projectId: 'project-123', accessToken: async () => 'server-token', fetchImpl: mock });
  await transact(async tx => {
    assert.equal(await tx.occupiedSeats('org'), 5);
    await tx.addMember({ organizationId: 'org', userId: 'user', role: 'member', active: true });
    await tx.markInvitationAccepted('org', 'invite', 'user');
  });
  const commit = calls.find(x => x.url.endsWith(':commit')).body;
  assert.equal(commit.transaction, 'tx');
  assert.equal(commit.writes.length, 4);
  assert.match(commit.writes[1].update.name, /\/users\/user\/organizations\/org$/);
  assert.equal(commit.writes[2].update.fields.count.integerValue, '6');
  assert.deepEqual(commit.writes[3].updateMask.fieldPaths, ['state', 'acceptedBy']);
});

test('invalid paths and interrupted actions roll back without committing', async () => {
  const calls = [];
  const mock = async url => { calls.push(url); return { ok: true, json: async () => ({ transaction: 'tx' }) }; };
  const transact = firestoreTransactions({ projectId: 'project-123', accessToken: async () => 'secret', fetchImpl: mock });
  await assert.rejects(transact(tx => tx.organization('../escape')), /invalid-document-id/);
  assert.equal(calls.some(x => x.endsWith(':commit')), false);
  assert.equal(calls.some(x => x.endsWith(':rollback')), true);
});

test('a concurrent profile update aborts hybrid migration without overwriting it', async () => {
  const calls = [];
  const legacy = { organizationId: 'org', versionId: 'old', layoutJSON: JSON.stringify({
    layout: { mapStyle: 'satellite' }, note: 'Preservada' }), publishedAt: 1 };
  const mock = async (url, options) => {
    const body = JSON.parse(options.body); calls.push({ url, body });
    if (url.endsWith(':beginTransaction')) return { ok: true, json: async () => ({ transaction: 'tx' }) };
    if (url.endsWith(':batchGet')) {
      const name = body.documents[0];
      const doc = name.endsWith('/organizations/org') ? { id: 'org', ownerId: 'owner' } :
        name.endsWith('/members/owner') ? { organizationId: 'org', userId: 'owner', role: 'owner', active: true } :
        name.endsWith('/state/profile') ? { versionId: 'old' } : name.endsWith('/profiles/old') ? legacy : null;
      return { ok: true, json: async () => [doc ? { found: { name, fields: encoded(doc) } } : { missing: name }] };
    }
    if (url.endsWith(':commit')) return { ok: false, status: 409 };
    return { ok: true, json: async () => ({}) };
  };
  const transaction = firestoreTransactions({ projectId: 'project-123', accessToken: async () => 'server-token', fetchImpl: mock });
  const service = new BusinessService({ transaction, verifyToken: async token => token, newId: () => 'new', clock: () => 100 });
  await assert.rejects(service.migrateHybridMapDefault({ uid: 'owner' }, 'org'), /firestore-http-409/);
  const attempted = calls.find(x => x.url.endsWith(':commit')).body;
  assert.equal(attempted.transaction, 'tx');
  assert.equal(attempted.writes.length, 2);
  assert.ok(calls.some(x => x.url.endsWith(':rollback')));
  assert.equal(JSON.parse(legacy.layoutJSON).layout.mapStyle, 'satellite');
});
