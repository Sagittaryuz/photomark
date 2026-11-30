import { test } from 'node:test';
import assert from 'node:assert/strict';
import { firestoreTransactions } from './business-firestore.mjs';
import { BusinessService } from './business-service.mjs';

const encoded = value => Object.fromEntries(Object.entries(value).map(([k, v]) => [k,
  typeof v === 'string' ? { stringValue: v } : typeof v === 'boolean' ? { booleanValue: v } : { integerValue: String(v) }]));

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
