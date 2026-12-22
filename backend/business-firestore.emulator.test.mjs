import { test } from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { firestoreTransactions } from './business-firestore.mjs';
import { BusinessService } from './business-service.mjs';
import { createBusinessApp } from './business-app.mjs';
import { createFirebaseVerifier } from './business-firebase-identity.mjs';
import { generateKeyPair, SignJWT } from 'jose';
import { createBusinessWorker } from './business-worker.mjs';
import { storageFingerprint } from './business-storage-identity.mjs';

test('owner Drive reconnect with simultaneous gallery reads confirms the same destination without rewriting it', { skip: !process.env.FIRESTORE_EMULATOR_HOST }, async () => {
  const emulatorOrigin = 'http://' + process.env.FIRESTORE_EMULATOR_HOST, projectId = 'demo-photomark-business';
  const accessToken = async () => 'owner';
  const transaction = firestoreTransactions({ projectId, accessToken, emulatorOrigin });
  const org = randomUUID(), uid = 'owner-' + randomUUID();
  const identity = { uid, emailVerified: true, email: 'owner@example.com' };
  const hierarchy = { status: 'ready', ownerId: uid, providerAccountId: 'google-owner', ownerPermissionId: 'owner-permission',
    rootId: 'root', imagesId: 'images', photomarkId: 'photomark', parentId: 'company', folderId: 'private', organizationMarker: randomUUID() };
  await transaction(async tx => {
    await tx.initializeOrganization({ id: org, ownerId: uid, name: 'Test', storageProvider: 'googleDrive' }, identity.email);
    await tx.setGoogleDriveHierarchy(org, hierarchy);
    await tx.setOneDriveCredential(org, { version: 1, providerAccountId: 'ms', driveId: 'drive', iv: 'ms-iv', ciphertext: 'sealed' });
  });
  const limit = { limit: async () => ({ success: true }) };
  const writes = [], driveReads = [];
  const worker = createBusinessWorker({ PHOTOMARK_FIREBASE_PROJECT_ID: projectId, BUSINESS_OWNER_EMAIL: identity.email,
    BUSINESS_GOOGLE_CLIENT_ID: '123456-example.apps.googleusercontent.com', BUSINESS_CREDENTIAL_KEY: Buffer.alloc(32, 10).toString('base64'),
    BUSINESS_IP_LIMIT: limit, BUSINESS_UID_LIMIT: limit }, {
    authenticate: async () => identity, emulatorOrigin, serverAccessToken: accessToken,
    fetchImpl: async (url, opts) => {
      if (url.startsWith(emulatorOrigin + '/')) {
        if (url.endsWith(':commit')) writes.push(...JSON.parse(opts.body).writes);
        return fetch(url, opts);
      }
      if (url === 'https://oauth2.googleapis.com/token') return Response.json({ access_token: 'synthetic',
        scope: 'https://www.googleapis.com/auth/drive.file' });
      if (url === 'https://openidconnect.googleapis.com/v1/userinfo')
        return Response.json({ email_verified: true, sub: 'google-owner', email: identity.email });
      const { hostname, pathname } = new URL(url);
      assert.equal(hostname, 'www.googleapis.com');
      assert.equal(opts.method ?? 'GET', 'GET');
      if (pathname === '/drive/v3/about') return Response.json({ user: { permissionId: 'owner-permission', me: true, emailAddress: identity.email } });
      driveReads.push(pathname);
      if (pathname === '/drive/v3/files/private') return Response.json({ id: 'private', parents: ['company'], trashed: false,
        mimeType: 'application/vnd.google-apps.folder', capabilities: { canAddChildren: true, canListChildren: true } });
      assert.equal(pathname, '/drive/v3/files/private/permissions');
      return Response.json({ permissions: [{ id: 'owner-permission', type: 'user', role: 'owner' }] });
    }
  });
  const request = async (path, data = {}) => {
    const body = JSON.stringify(data);
    const response = await worker(new Request('https://example.test/v1/organizations/' + path, {
      method: 'POST', body, headers: { authorization: 'Bearer synthetic', 'content-type': 'application/json',
        'content-length': String(body.length), 'cf-connecting-ip': '127.0.0.1' } }));
    assert.equal(response.status, 200, path);
    return response.json();
  };
  const drive = org + '/storage/google-drive/';
  assert.deepEqual(await request(drive + 'connect', { refreshToken: 'synthetic' }), { connected: true });
  assert.equal(writes.length, 1);
  assert.ok(writes[0].update.name.endsWith('/private/google-drive'));
  writes.length = 0;
  assert.deepEqual(await request(drive + 'provision-owner'), { ready: true });
  const select = () => request(org + '/storage/select', { storageProvider: 'googleDrive' });
  const [first, second, menu, status] = await Promise.all([select(), select(), request('mine'), request(drive + 'status')]);
  assert.deepEqual(first, { storageProvider: 'googleDrive' });
  assert.deepEqual(second, first);
  assert.equal(menu.organizations[0].captureReady, true);
  assert.deepEqual(status, { state: 'active' });
  assert.deepEqual(driveReads, ['/drive/v3/files/private', '/drive/v3/files/private/permissions']);
  assert.deepEqual(writes, []);
  assert.deepEqual(await transaction(tx => tx.googleDriveHierarchy(org)), hierarchy);
  assert.equal((await transaction(tx => tx.oneDriveCredential(org))).providerAccountId, 'ms');
});

test('owner Microsoft mailbox binding and sender selection commit atomically', { skip: !process.env.FIRESTORE_EMULATOR_HOST }, async () => {
  const origin = `http://${process.env.FIRESTORE_EMULATOR_HOST}`, projectId = 'demo-photomark-business';
  const transaction = firestoreTransactions({ projectId, accessToken: async () => 'owner', emulatorOrigin: origin });
  const owner = `owner-${randomUUID()}`, org = randomUUID();
  await transaction(tx => tx.initializeOrganization({ id: org, ownerId: owner, name: 'Equipe', contactEmail: 'owner@example.com' }, 'owner@example.com'));
  const credential = { version: 1, iv: 'iv', ciphertext: 'sealed', providerAccountId: 'ms-id', email: 'owner@example.com' };
  const service = new BusinessService({ transaction, verifyToken: async token => token, prepareMicrosoftMail: async () => credential });
  assert.deepEqual(await service.connectMicrosoftMail({ uid: owner }, org, 'synthetic-refresh'), { connected: true });
  const saved = await transaction(async tx => ({ org: await tx.organization(org), mail: await tx.microsoftMailCredential(org) }));
  assert.equal(saved.org.mailProvider, 'microsoft');
  assert.deepEqual(saved.mail, credential);
});

test('Google Drive binding preserves an existing OneDrive credential', { skip: !process.env.FIRESTORE_EMULATOR_HOST }, async () => {
  const origin = `http://${process.env.FIRESTORE_EMULATOR_HOST}`, projectId = 'demo-photomark-business';
  const transaction = firestoreTransactions({ projectId, accessToken: async () => 'owner', emulatorOrigin: origin });
  const owner = `owner-${randomUUID()}`, org = randomUUID();
  await transaction(tx => tx.initializeOrganization({ id: org, ownerId: owner, name: 'Equipe', contactEmail: 'owner@example.com' }, 'owner@example.com'));
  const oneDrive = { version: 1, iv: 'iv1', ciphertext: 'sealed-one', providerAccountId: 'ms-id', driveId: 'drive' };
  await transaction(tx => tx.setOneDriveCredential(org, oneDrive));
  const googleDrive = { version: 1, iv: 'iv2', ciphertext: 'sealed-google', providerAccountId: 'google-id', ownerPermissionId: 'permission-id' };
  const service = new BusinessService({ transaction, verifyToken: async token => token, prepareGoogleDrive: async () => googleDrive });
  assert.deepEqual(await service.connectGoogleDrive({ uid: owner }, org, 'synthetic-refresh'), { connected: true });
  const saved = await transaction(async tx => ({ one: await tx.oneDriveCredential(org), google: await tx.googleDriveCredential(org) }));
  assert.deepEqual(saved.one, oneDrive);
  assert.deepEqual(saved.google, googleDrive);
  service.prepareGoogleDrive = async () => ({ ...googleDrive, providerAccountId: 'different-account', ownerPermissionId: 'different-permission' });
  await assert.rejects(service.connectGoogleDrive({ uid: owner }, org, 'synthetic-refresh'), /storage-account-change-requires-migration/);
  const preserved = await transaction(async tx => ({ one: await tx.oneDriveCredential(org), google: await tx.googleDriveCredential(org) }));
  assert.deepEqual(preserved.one, oneDrive);
  assert.deepEqual(preserved.google, googleDrive);
});

test('Google capture reservation and verification commit through Firestore transactions', { skip: !process.env.FIRESTORE_EMULATOR_HOST }, async () => {
  const origin = `http://${process.env.FIRESTORE_EMULATOR_HOST}`, projectId = 'demo-photomark-business';
  const transaction = firestoreTransactions({ projectId, accessToken: async () => 'owner', emulatorOrigin: origin });
  const owner = `owner-${randomUUID()}`, org = randomUUID(), capture = randomUUID();
  const credential = { version: 1, iv: 'iv', ciphertext: 'sealed', providerAccountId: 'google-owner', ownerPermissionId: 'owner-permission' };
  await transaction(tx => tx.initializeOrganization({ id: org, ownerId: owner, name: 'Equipe', contactEmail: 'owner@example.com' }, 'owner@example.com'));
  await transaction(tx => tx.setGoogleDriveCredential(org, credential));
  await transaction(tx => tx.setGoogleDriveHierarchy(org, { status: 'ready', ownerId: owner, providerAccountId: 'google-owner',
    ownerPermissionId: 'owner-permission', parentId: 'parent', imagesId: 'images', folderId: 'owner-folder' }));
  const identity = { uid: owner, emailVerified: true };
  const service = new BusinessService({ transaction, verifyToken: async token => token, clock: Date.now, newId: randomUUID,
    prepareGoogleUpload: async ({ storage }) => ({ session: { version: 1, iv: 'iv', ciphertext: 'session' }, expiresAt: Date.now() + 60000, ownerCredential: storage }),
    processGoogleUploadChunk: async ({ bytes, storage }) => ({ state: 'uploaded-unverified', itemId: bytes.length === 123 ? 'remote-item' : '', ownerCredential: storage }),
    verifyGoogleUpload: async ({ storage }) => ({ verified: true, ownerCredential: storage }) });
  const name = `23-11-2026 - Google Drive - 18-35-02 - ${capture}.1795470002.${org}.VGVzdGU-stamped.jpg`;
  const fingerprint = await storageFingerprint('googleDrive', 'google-owner', owner);
  assert.equal((await service.reserveGoogleCapture(identity, org, capture, name, 123, 'a'.repeat(64), fingerprint)).state, 'reserved');
  assert.equal((await service.startGoogleCaptureUpload(identity, org, capture, 'stamped')).state, 'uploading');
  assert.equal((await service.sendGoogleCaptureChunk(identity, org, capture, 'stamped', 0, new Uint8Array(123))).state, 'verifying');
  assert.equal((await service.verifyGoogleCapture(identity, org, capture, 'stamped')).state, 'verified');
  const saved = await transaction(tx => tx.capture(org, `${capture}-stamped`));
  assert.equal(saved.storageIdentity, fingerprint);
  assert.equal(saved.remoteItemId, 'remote-item');
  assert.deepEqual(await service.selectOrganizationStorage(identity, org, 'googleDrive'), { storageProvider: 'googleDrive' });
  await transaction(tx => tx.setOneDriveCredential(org, { version: 1, iv: 'iv', ciphertext: 'sealed-one', providerAccountId: 'ms-owner', driveId: 'one-drive' }));
  await transaction(tx => tx.setOwnerFolderReady(org, owner, { folderId: 'one-folder', parentId: 'one-parent', memberIdentityId: 'ms-owner' }));
  assert.deepEqual(await service.selectOrganizationStorage(identity, org, 'oneDrive'), { storageProvider: 'oneDrive' });
  await assert.rejects(transaction(tx => tx.updateOrganization(org, { storageProvider: 'unexpected' })), /invalid-organization-update/);
  assert.equal((await transaction(tx => tx.organization(org))).storageProvider, 'oneDrive');
  service.openGoogleCapture = async ({ capture: record }) => new ReadableStream({ start(controller) {
    controller.enqueue(new TextEncoder().encode(record.remoteItemId)); controller.close();
  } });
  assert.equal(await new Response(await service.readCapture(identity, org, capture, false)).text(), 'remote-item');
  const member = `member-${randomUUID()}`;
  await transaction(async tx => {
    await tx.occupiedSeats(org);
    await tx.addMember({ organizationId: org, userId: member, role: 'member', active: true, storageStatus: 'not-started' });
  });
  const otherIdentity = { uid: member, emailVerified: true };
  assert.deepEqual((await service.listCaptures(otherIdentity, org)).photos, []);
  assert.deepEqual((await service.listCaptures(identity, org)).photos.map(photo => photo.captureId), [capture]);
  await assert.rejects(service.readCapture(otherIdentity, org, capture, false), /forbidden/);
});

for (const mediaExtension of ['jpg', 'mov']) test(`Google HTTP retry confirms an interrupted ${mediaExtension} receipt without retransmitting bytes`, { skip: !process.env.FIRESTORE_EMULATOR_HOST }, async () => {
  const origin = `http://${process.env.FIRESTORE_EMULATOR_HOST}`, projectId = 'demo-photomark-business';
  const transaction = firestoreTransactions({ projectId, accessToken: async () => 'owner', emulatorOrigin: origin });
  const owner = 'owner-' + randomUUID(), org = randomUUID(), capture = randomUUID();
  const account = { providerAccountId: 'owner-drive', ownerPermissionId: 'permission' };
  await transaction(async tx => {
    await tx.initializeOrganization({ id: org, ownerId: owner, name: 'Equipe', contactEmail: 'owner@example.com' }, 'owner@example.com');
    await tx.setGoogleDriveCredential(org, { ...account, version: 1, iv: 'iv', ciphertext: 'sealed' });
    await tx.setGoogleDriveHierarchy(org, { ...account, status: 'ready', ownerId: owner, parentId: 'parent', imagesId: 'images', folderId: 'folder' });
  });
  let transfers = 0, checks = 0, user = owner;
  const limit = { limit: async () => ({ success: true }) };
  const worker = createBusinessWorker({ PHOTOMARK_FIREBASE_PROJECT_ID: projectId, BUSINESS_OWNER_EMAIL: 'owner@example.com',
    BUSINESS_IP_LIMIT: limit, BUSINESS_UID_LIMIT: limit }, {
    authenticate: async () => ({ uid: user, emailVerified: true }), serverAccessToken: async () => 'owner', emulatorOrigin: origin,
    prepareGoogleUpload: async ({ storage }) => ({ session: { version: 1, iv: 'iv', ciphertext: 'session' },
      expiresAt: Date.now() + 60000, ownerCredential: storage }),
    processGoogleUploadChunk: async ({ storage }) => {
      transfers++;
      return { state: 'uploaded-unverified', itemId: 'remote-item', ownerCredential: storage };
    },
    verifyGoogleUpload: async ({ capture, storage }) => {
      assert.equal(capture.remoteItemId, 'remote-item');
      if (++checks === 1) throw new Error('upload-verification-unavailable');
      return { verified: true, ownerCredential: storage };
    },
  });
  const retained = [];
  const send = async (route, data) => {
    const chunk = data instanceof Uint8Array, body = chunk ? data : JSON.stringify(data);
    return worker(new Request('https://business.test/v1/organizations/' + org + '/google-captures/' + route, {
      method: 'POST', headers: { authorization: 'Bearer token', 'cf-connecting-ip': '127.0.0.1',
        'content-length': String(Buffer.byteLength(body)), ...(chunk ? { 'content-type': 'application/octet-stream', 'x-upload-offset': '0' }
          : { 'content-type': 'application/json' }) }, body,
    }), { waitUntil: work => retained.push(work) });
  };
  const reservation = { captureId: capture, filename: `23-11-2026 - Google Drive - 18-35-02 - ${capture}.1795470002.${org}.VGVzdGU-stamped.${mediaExtension}`,
    byteCount: 3, sha256: 'a'.repeat(64), storageIdentity: await storageFingerprint('googleDrive', account.providerAccountId, owner) };
  const record = () => transaction(tx => tx.capture(org, capture + '-stamped'));
  assert.equal((await (await send('reserve', reservation)).json()).state, 'reserved');
  assert.equal((await (await send(capture + '/stamped/start', {})).json()).state, 'uploading');
  assert.equal((await send(capture + '/stamped/chunk', new Uint8Array([1,2,3]))).status, 503);
  assert.equal((await record()).state, 'verifying');
  assert.equal((await record()).remoteItemId, 'remote-item');
  user = 'other-user';
  assert.equal((await send('reserve', reservation)).status, 403);
  user = owner;
  assert.equal((await send('reserve', { ...reservation, sha256: 'b'.repeat(64) })).status, 403);
  const mismatch = await send('reserve', { ...reservation, storageIdentity: '0'.repeat(64) });
  assert.equal(mismatch.status, 403);
  assert.deepEqual(await mismatch.json(), { error: 'operation-not-allowed' });
  assert.equal(checks, 1);
  for (let i = 0; i < 2; i++) {
    assert.deepEqual(await (await send('reserve', reservation)).json(), { captureId: capture, variant: 'stamped', state: 'verified' });
  }
  await Promise.all(retained);
  assert.equal(retained.length, 2);
  assert.equal((await record()).state, 'verified');
  assert.equal(transfers, 1);
  assert.equal(checks, 2);
});

test('pagination continues past a full page of other members photos without exposing them', { skip: !process.env.FIRESTORE_EMULATOR_HOST }, async () => {
  const origin = `http://${process.env.FIRESTORE_EMULATOR_HOST}`, projectId = 'demo-photomark-business';
  const transaction = firestoreTransactions({ projectId, accessToken: async () => 'owner', emulatorOrigin: origin });
  const owner = `owner-${randomUUID()}`, member = `member-${randomUUID()}`, org = randomUUID();
  await transaction(tx => tx.initializeOrganization({ id: org, ownerId: owner, name: 'Equipe', contactEmail: 'owner@example.com' }, 'owner@example.com'));
  await transaction(async tx => {
    await tx.occupiedSeats(org);
    await tx.addMember({ organizationId: org, userId: member, role: 'member', active: true, storageStatus: 'not-started' });
  });
  const root = `projects/${projectId}/databases/(default)/documents`;
  const s = stringValue => ({ stringValue });
  const writes = Array.from({ length: 205 }, (_, index) => {
    const id = `photo-${String(index).padStart(3, '0')}-stamped`;
    return { update: { name: `${root}/organizations/${org}/captures/${id}`, fields: {
      organizationId: s(org), recordId: s(id), captureId: s(id), state: s('verified'), variant: s('stamped'),
      authorId: s(index < 200 ? owner : member), filename: s('photo.jpg'),
      createdAt: { integerValue: String(index) }, byteCount: { integerValue: '1' }
    } } };
  });
  const seeded = await fetch(`${origin}/v1/${root}:commit`, { method: 'POST', headers: { authorization: 'Bearer owner', 'content-type': 'application/json' }, body: JSON.stringify({ writes }) });
  assert.equal(seeded.status, 200);
  const service = new BusinessService({ transaction, verifyToken: async token => token });
  const identity = { uid: member, emailVerified: true };
  const first = await service.listCaptures(identity, org);
  assert.deepEqual(first.photos, []);
  assert.equal(first.nextCursor, 'photo-199-stamped');
  const second = await service.listCaptures(identity, org, first.nextCursor);
  assert.equal(second.photos.length, 5);
  assert.ok(second.photos.every(photo => photo.authorId === member));
  assert.equal(second.nextCursor, '');
});

test('verified Google account cannot be bound to two members of an organization', { skip: !process.env.FIRESTORE_EMULATOR_HOST }, async () => {
  const origin = `http://${process.env.FIRESTORE_EMULATOR_HOST}`, projectId = 'demo-photomark-business';
  const transaction = firestoreTransactions({ projectId, accessToken: async () => 'owner', emulatorOrigin: origin });
  const owner = `owner-${randomUUID()}`, org = randomUUID(), first = `first-${randomUUID()}`, second = `second-${randomUUID()}`;
  await transaction(tx => tx.initializeOrganization({ id: org, ownerId: owner, name: 'Equipe', contactEmail: 'owner@example.com' }, 'owner@example.com'));
  for (const uid of [first, second]) await transaction(async tx => {
    await tx.occupiedSeats(org);
    await tx.addMember({ organizationId: org, userId: uid, role: 'member', active: true, storageStatus: 'not-started' });
  });
  const service = new BusinessService({ transaction, verifyToken: async token => token,
    verifyGoogleDriveMember: async () => ({ providerAccountId: 'google-account', permissionId: 'permission-id', email: 'person@example.com' }) });
  assert.deepEqual(await service.bindGoogleDriveMember({ uid: first, emailVerified: true }, org, 'synthetic-access'), { linked: true });
  await assert.rejects(service.bindGoogleDriveMember({ uid: second, emailVerified: true }, org, 'synthetic-access'), /provider-account-already-linked/);
  const secondMember = await transaction(tx => tx.membership(org, second));
  assert.equal(secondMember.googleDrivePendingIdentityId, undefined);
});

test('authorized owner bootstrap creates JMD Hamoa once and preserves it', { skip: !process.env.FIRESTORE_EMULATOR_HOST }, async () => {
  const origin = `http://${process.env.FIRESTORE_EMULATOR_HOST}`, projectId = 'demo-photomark-business';
  const transaction = firestoreTransactions({ projectId, accessToken: async () => 'owner', emulatorOrigin: origin });
  const uid = `owner-${randomUUID()}`, identity = { uid, email: 'owner@example.com', emailVerified: true };
  const service = new BusinessService({ transaction, verifyToken: async token => token,
    canCreateOrganization: async user => user.email === 'owner@example.com' });
  const first = await service.ensureOwnerOrganization(identity);
  const second = await service.ensureOwnerOrganization(identity);
  assert.equal(second.organizationId, first.organizationId);
  const org = await transaction(tx => tx.organization(first.organizationId));
  assert.equal(org.name, 'JMD Hamoa'); assert.equal(org.ownerId, uid);
  await assert.rejects(service.ensureOwnerOrganization({ ...identity, email: 'other@example.com' }), /forbidden/);
});

test('capture listing respects member ownership in the Firestore query flow', { skip: !process.env.FIRESTORE_EMULATOR_HOST }, async () => {
  const origin = `http://${process.env.FIRESTORE_EMULATOR_HOST}`, projectId = 'demo-photomark-business', org = randomUUID();
  const root = `${origin}/v1/projects/${projectId}/databases/(default)/documents`, s = stringValue => ({ stringValue });
  const write = async (path, fields) => {
    const res = await fetch(`${root}/${path}`, { method: 'PATCH', headers: { authorization: 'Bearer owner', 'content-type': 'application/json' }, body: JSON.stringify({ fields }) });
    assert.equal(res.ok, true);
  };
  await write(`organizations/${org}`, { id: s(org), ownerId: s('owner') });
  for (const uid of ['owner', 'alice', 'bob']) await write(`organizations/${org}/members/${uid}`,
    { organizationId: s(org), userId: s(uid), role: s(uid === 'owner' ? 'owner' : 'member'), active: { booleanValue: true } });
  for (const [index, author] of ['alice', 'bob'].entries()) {
    const recordId = `photo-${index}-stamped`;
    await write(`organizations/${org}/captures/${recordId}`, { organizationId: s(org), recordId: s(recordId), state: s('verified'), variant: s('stamped'),
      captureId: s(`photo-${index}`), authorId: s(author), filename: s(`${index}.jpg`), createdAt: { integerValue: '1' }, byteCount: { integerValue: '10' } });
  }
  const transaction = firestoreTransactions({ projectId, accessToken: async () => 'owner', emulatorOrigin: origin });
  const service = new BusinessService({ transaction, verifyToken: async token => token });
  assert.equal((await service.listCaptures({ uid: 'owner', emailVerified: true }, org)).photos.length, 2);
  assert.deepEqual((await service.listCaptures({ uid: 'alice', emailVerified: true }, org)).photos.map(p => p.authorId), ['alice']);
  assert.deepEqual((await transaction(tx => tx.verifiedCapturesPage(org, 'photo-0-stamped', 200))).map(p => p.authorId), ['bob']);
});

test('member folder provisioning persists binding and ready state transactionally', { skip: !process.env.FIRESTORE_EMULATOR_HOST }, async () => {
  const origin = `http://${process.env.FIRESTORE_EMULATOR_HOST}`, projectId = 'demo-photomark-business', org = randomUUID();
  const root = `${origin}/v1/projects/${projectId}/databases/(default)/documents`, s = stringValue => ({ stringValue });
  const write = async (path, fields) => {
    const res = await fetch(`${root}/${path}`, { method: 'PATCH', headers: { authorization: 'Bearer owner', 'content-type': 'application/json' }, body: JSON.stringify({ fields }) });
    assert.equal(res.ok, true);
  };
  await write(`organizations/${org}`, { id: s(org), ownerId: s('owner') });
  await write(`organizations/${org}/members/member`, { organizationId: s(org), userId: s('member'), role: s('member'),
    active: { booleanValue: true }, storageStatus: s('not-started'), email: s('member@example.com') });
  await write(`organizations/${org}/private/onedrive`, { version: { integerValue: '1' }, iv: s('iv'), ciphertext: s('cipher'),
    providerAccountId: s('graph-owner'), driveId: s('drive') });
  const transaction = firestoreTransactions({ projectId, accessToken: async () => 'owner', emulatorOrigin: origin });
  const service = new BusinessService({ transaction, verifyToken: async token => token, newId: randomUUID, clock: () => 100,
    verifyMicrosoftMember: async () => ({ providerAccountId: 'graph-member', email: 'ms@example.com' }),
    prepareMemberFolder: async ({ storage }) => ({ driveId: 'drive', parentId: 'parent', folderId: 'folder', memberIdentityId: 'graph-member', ownerCredential: storage }),
    grantMemberFolder: async () => true });
  const identity = { uid: 'member', emailVerified: true };
  assert.deepEqual(await service.bindMicrosoftMember(identity, org, 'token'), { linked: true });
  assert.deepEqual(await service.provisionMemberFolder(identity, org, 'token'), { ready: true });
  const member = await transaction(tx => tx.membership(org, 'member'));
  assert.equal(member.storageStatus, 'granted'); assert.equal(member.oneDriveFolderId, 'folder');
  assert.equal(member.oneDriveMemberIdentityId, 'graph-member');
});

test('owner folder provisioning commits its recovery marker and verified binding', { skip: !process.env.FIRESTORE_EMULATOR_HOST }, async () => {
  const origin = `http://${process.env.FIRESTORE_EMULATOR_HOST}`;
  const projectId = 'demo-photomark-business', org = randomUUID();
  const transaction = firestoreTransactions({ projectId, accessToken: async () => 'owner', emulatorOrigin: origin });
  const identity = { uid: 'owner', email: 'owner@example.com', emailVerified: true };
  const service = new BusinessService({ transaction, verifyToken: async token => token, newId: () => org, clock: () => 100,
    canCreateOrganization: async () => true, prepareOwnerFolder: async ({ storage, marker, name, email }) => {
      assert.match(marker, /^[0-9a-f-]{36}$/);
      assert.equal(name, 'owner');
      assert.equal(email, identity.email);
      return { driveId: 'drive', folderId: 'folder', parentId: 'parent', memberIdentityId: 'graph-owner', ownerCredential: storage };
    } });
  await service.createOrganization(identity, 'Equipe', identity.email);
  await transaction(tx => tx.setOneDriveCredential(org, { version: 1, iv: 'iv', ciphertext: 'cipher', providerAccountId: 'graph-owner', driveId: 'drive' }));
  assert.deepEqual(await service.provisionOwnerFolder(identity, org), { ready: true });
  const member = await transaction(tx => tx.membership(org, identity.uid));
  assert.equal(member.storageStatus, 'granted');
  assert.equal(member.oneDriveFolderId, 'folder');
  assert.equal(member.oneDriveCreationMarker, org);
  assert.equal(member.oneDriveProvisionEmail, identity.email);
});

test('isolated worker creates a verified owner organization with an emulator', { skip: !process.env.FIRESTORE_EMULATOR_HOST }, async () => {
  const origin = `http://${process.env.FIRESTORE_EMULATOR_HOST}`;
  const projectId = 'demo-photomark-business';
  const env = { PHOTOMARK_FIREBASE_PROJECT_ID: projectId, BUSINESS_OWNER_EMAIL: 'owner@example.com',
    BUSINESS_IP_LIMIT: { limit: async () => ({ success: true }) }, BUSINESS_UID_LIMIT: { limit: async () => ({ success: true }) } };
  let identity = { uid: 'owner', email: 'owner@example.com', emailVerified: true };
  const worker = createBusinessWorker(env, { authenticate: async () => identity, serverAccessToken: async () => 'owner', emulatorOrigin: origin });
  const request = body => { const text = JSON.stringify(body); return new Request('https://business.test/v1/organizations', {
    method: 'POST', body: text, headers: { authorization: 'Bearer token', 'content-type': 'application/json',
      'content-length': String(Buffer.byteLength(text)), 'cf-connecting-ip': '127.0.0.1' } }); };
  const response = await worker(request({ name: 'Equipe', contactEmail: 'contact@example.com' }));
  assert.equal(response.status, 201);
  const { organizationId } = await response.json();
  const root = `${origin}/v1/projects/${projectId}/databases/(default)/documents/organizations/${organizationId}`;
  const member = await fetch(`${root}/members/owner`, { headers: { authorization: 'Bearer owner' } });
  assert.equal((await member.json()).fields.role.stringValue, 'owner');
  identity = { ...identity, email: 'other@example.com' };
  assert.equal((await worker(request({ name: 'Equipe', contactEmail: 'contact@example.com' }))).status, 403);
});

test('organization bootstrap creates owner and seat counter atomically', { skip: !process.env.FIRESTORE_EMULATOR_HOST }, async () => {
  const origin = `http://${process.env.FIRESTORE_EMULATOR_HOST}`;
  const projectId = 'demo-photomark-business';
  const org = `org-${randomUUID()}`;
  const transaction = firestoreTransactions({ projectId, accessToken: async () => 'owner', emulatorOrigin: origin });
  const service = new BusinessService({ transaction, verifyToken: async token => token, newId: () => org, clock: () => 100, canCreateOrganization: async () => true });
  const identity = { uid: 'owner', email: 'owner@example.com', emailVerified: true };
  assert.deepEqual(await service.createOrganization(identity, 'Equipe', 'business@example.com'), { organizationId: org });
  const root = `${origin}/v1/projects/${projectId}/databases/(default)/documents/organizations/${org}`;
  const result = await fetch(`${root}/members/owner`, { headers: { authorization: 'Bearer owner' } });
  assert.equal((await result.json()).fields.role.stringValue, 'owner');
  await assert.rejects(service.createOrganization(identity, 'Outra', 'business@example.com'));
});

test('Firestore emulator commits a real invitation and member transaction', { skip: !process.env.FIRESTORE_EMULATOR_HOST }, async () => {
  const origin = `http://${process.env.FIRESTORE_EMULATOR_HOST}`;
  const projectId = 'demo-photomark-business';
  const root = `${origin}/v1/projects/${projectId}/databases/(default)/documents`;
  const org = `org-${randomUUID()}`;
  const write = async (path, fields) => {
    const res = await fetch(`${root}/${path}`, { method: 'PATCH', headers: { authorization: 'Bearer owner', 'content-type': 'application/json' }, body: JSON.stringify({ fields }) });
    assert.equal(res.ok, true, `seed failed: ${res.status}`);
  };
  const s = stringValue => ({ stringValue });
  await write(`organizations/${org}`, { id: s(org), ownerId: s('owner'), name: s('Equipe'), contactEmail: s('org@example.com') });
  await write(`organizations/${org}/members/owner`, { organizationId: s(org), userId: s('owner'), role: s('owner'), active: { booleanValue: true } });
  await write(`organizations/${org}/state/seats`, { count: { integerValue: '1' } });
  await write(`organizations/${org}/private/gmail`, { version: { integerValue: '1' }, iv: s('iv'), ciphertext: s('cipher'), providerAccountId: s('google'), email: s('org@example.com') });
  const transaction = firestoreTransactions({ projectId, accessToken: async () => 'owner', emulatorOrigin: origin });
  const service = new BusinessService({ transaction, verifyToken: async token => token, newId: () => 'test-invite', clock: () => 100,
    prepareMailDelivery: async ({ mail }) => ({ record: mail, send: async () => {} }) });
  await service.invite({ uid: 'owner' }, org, 'member@example.com');
  await service.accept({ uid: 'member', email: 'member@example.com', emailVerified: true }, org, 'test-invite');
  await service.publishProfile({ uid: 'owner' }, org, '{"template":"original"}');
  const logo = 'iVBORw0KGgo=';
  await service.uploadAsset({ uid: 'owner' }, org, 'image/png', logo);
  assert.equal((await service.readAsset({ uid: 'member' }, org, 'test-invite')).base64, logo);
  assert.equal((await service.readProfile({ uid: 'member' }, org)).layoutJSON, '{"template":"original"}');
  await assert.rejects(service.publishProfile({ uid: 'member' }, org, '{}'), /forbidden/);
  const res = await fetch(`${root}/organizations/${org}/state/seats`, { headers: { authorization: 'Bearer owner' } });
  assert.equal((await res.json()).fields.count.integerValue, '2');
  await assert.rejects(service.accept({ uid: 'member', email: 'member@example.com', emailVerified: true }, org, 'test-invite'), /invalid-invitation/);
});

test('authenticated HTTP invitation and acceptance use the transactional database', { skip: !process.env.FIRESTORE_EMULATOR_HOST }, async () => {
  const origin = `http://${process.env.FIRESTORE_EMULATOR_HOST}`;
  const projectId = 'demo-photomark-business';
  const root = `${origin}/v1/projects/${projectId}/databases/(default)/documents`;
  const org = `org-${randomUUID()}`;
  const s = stringValue => ({ stringValue });
  const write = async (path, fields) => {
    const res = await fetch(`${root}/${path}`, { method: 'PATCH', headers: { authorization: 'Bearer owner', 'content-type': 'application/json' }, body: JSON.stringify({ fields }) });
    assert.equal(res.ok, true);
  };
  await write(`organizations/${org}`, { id: s(org), ownerId: s('owner') });
  await write(`organizations/${org}/members/owner`, { organizationId: s(org), userId: s('owner'), role: s('owner'), active: { booleanValue: true } });
  await write(`organizations/${org}/state/seats`, { count: { integerValue: '1' } });
  await write(`organizations/${org}`, { id: s(org), ownerId: s('owner'), name: s('Equipe'), contactEmail: s('org@example.com') });
  await write(`organizations/${org}/private/gmail`, { version: { integerValue: '1' }, iv: s('iv'), ciphertext: s('encrypted-mail'), providerAccountId: s('google'), email: s('org@example.com') });
  const keys = await generateKeyPair('RS256');
  const seconds = 1800000000;
  const authenticate = createFirebaseVerifier({ projectId, now: () => seconds * 1000, resolveKey: async () => keys.publicKey });
  let allowRevocation = false;
  const app = createBusinessApp({ projectId, authenticate, serverAccessToken: async () => 'owner', emulatorOrigin: origin,
    preAuthLimit: async () => true, rateLimit: async () => true, newId: () => 'invite', clock: () => 100,
    prepareOneDrive: async () => ({ version: 1, iv: 'iv', ciphertext: 'encrypted', providerAccountId: 'account', driveId: 'drive' }),
    prepareGoogleMail: async () => ({ version: 1, iv: 'iv', ciphertext: 'encrypted-mail', providerAccountId: 'google', email: 'org@example.com' }),
    prepareMailDelivery: async ({ mail }) => ({ record: mail, send: async () => {} }),
    revokeMemberStorage: async () => allowRevocation });
  const token = async (uid, email) => new SignJWT({ auth_time: seconds - 1, email, email_verified: true })
    .setProtectedHeader({ alg: 'RS256', kid: 'key1' }).setIssuer(`https://securetoken.google.com/${projectId}`)
    .setAudience(projectId).setSubject(uid).setIssuedAt(seconds - 1).setExpirationTime(seconds + 60).sign(keys.privateKey);
  const req = (path, access, object) => {
    const body = JSON.stringify(object);
    return new Request(`https://test.invalid${path}`, { method: 'POST', body, headers: { authorization: `Bearer ${access}`,
      'content-type': 'application/json', 'content-length': String(Buffer.byteLength(body)) } });
  };
  const base = `/v1/organizations/${org}/invitations`;
  const ownerToken = await token('owner', 'owner@example.com');
  const memberToken = await token('member', 'member@example.com');
  assert.equal((await app(req(base, ownerToken, { email: 'member@example.com' }))).status, 201);
  assert.equal((await app(req(`${base}/invite/accept`, memberToken, {}))).status, 200);
  assert.equal((await app(req(`${base}/invite/accept`, memberToken, {}))).status, 403);
  const mine = await app(req('/v1/organizations/mine', memberToken, {}));
  assert.equal(mine.status, 200);
  assert.ok((await mine.json()).organizations.some(item => item.id === org && item.role === 'member'));
  const membersPath = `/v1/organizations/${org}/members/list`;
  const membersResponse = await app(req(membersPath, ownerToken, {}));
  assert.equal(membersResponse.status, 200);
  const members = (await membersResponse.json()).members;
  assert.deepEqual(members.map(member => member.userId).sort(), ['member', 'owner']);
  assert.equal(members.find(member => member.userId === 'member').email, 'member@example.com');
  assert.equal((await app(req(membersPath, memberToken, {}))).status, 403);
  const storagePath = `/v1/organizations/${org}/storage/onedrive/connect`;
  assert.equal((await app(req(storagePath, memberToken, { refreshToken: 'token-private' }))).status, 403);
  assert.equal((await app(req(storagePath, ownerToken, { refreshToken: 'token-private' }))).status, 200);
  const saved = await fetch(`${root}/organizations/${org}/private/onedrive`, { headers: { authorization: 'Bearer owner' } });
  const persisted = await saved.json();
  assert.equal(persisted.fields.ciphertext.stringValue, 'encrypted');
  assert.equal(JSON.stringify(persisted).includes('token-private'), false);
  const asset = `/v1/organizations/${org}/assets`;
  assert.equal((await app(req(`${asset}/upload`, ownerToken, { mimeType: 'image/png', base64: 'iVBORw0KGgo=' }))).status, 201);
  const logo = await app(req(`${asset}/invite/read`, memberToken, {}));
  assert.equal((await logo.json()).base64, 'iVBORw0KGgo=');
  const settings = `/v1/organizations/${org}/settings`;
  assert.equal((await app(req(`${settings}/update`, ownerToken, { name: 'Equipe', contactEmail: 'org@example.com', photoAssetId: 'invite' }))).status, 200);
  const memberSettings = await (await app(req(`${settings}/read`, memberToken, {}))).json();
  assert.equal(memberSettings.name, 'Equipe');
  assert.equal(memberSettings.photoAssetId, 'invite');
  assert.equal(memberSettings.contactEmail, undefined);
  assert.equal((await app(req(`${settings}/update`, memberToken, { name: 'Alterado', contactEmail: 'x@example.com', photoAssetId: '' }))).status, 403);
  const mailPath = `/v1/organizations/${org}/mail/gmail/connect`;
  assert.equal((await app(req(mailPath, memberToken, { refreshToken: 'mail-private' }))).status, 403);
  assert.equal((await app(req(mailPath, ownerToken, { refreshToken: 'mail-private' }))).status, 200);
  const savedMail = await fetch(`${root}/organizations/${org}/private/gmail`, { headers: { authorization: 'Bearer owner' } });
  assert.equal((await savedMail.json()).fields.ciphertext.stringValue, 'encrypted-mail');
  const profile = `/v1/organizations/${org}/profile`;
  const layoutJSON = '{"logoName":"business-asset:invite"}';
  assert.equal((await app(req(`${profile}/publish`, ownerToken, { layoutJSON }))).status, 201);
  assert.equal((await app(req(`${profile}/publish`, memberToken, { layoutJSON }))).status, 403);
  const current = await app(req(`${profile}/read`, memberToken, {}));
  assert.equal((await current.json()).layoutJSON, layoutJSON);
  const count = await fetch(`${root}/organizations/${org}/state/seats`, { headers: { authorization: 'Bearer owner' } });
  assert.equal((await count.json()).fields.count.integerValue, '2');
  const removal = `/v1/organizations/${org}/members/member/remove`;
  assert.equal((await app(req(removal, memberToken, {}))).status, 403);
  assert.deepEqual(await (await app(req(removal, ownerToken, {}))).json(), { complete: true });
  assert.deepEqual(await (await app(req(removal, ownerToken, {}))).json(), { complete: true });
  const after = await fetch(`${root}/organizations/${org}/state/seats`, { headers: { authorization: 'Bearer owner' } });
  assert.equal((await after.json()).fields.count.integerValue, '1');
  const memberOrgs = await (await app(req('/v1/organizations/mine', memberToken, {}))).json();
  assert.equal(memberOrgs.organizations.some(item => item.id === org), false);
  await write(`organizations/${org}/members/member2`, { organizationId: s(org), userId: s('member2'), role: s('member'),
    active: { booleanValue: true }, storageStatus: s('granted') });
  await write(`organizations/${org}/state/seats`, { count: { integerValue: '2' } });
  const pendingRemoval = `/v1/organizations/${org}/members/member2/remove`;
  assert.equal((await app(req(pendingRemoval, ownerToken, {}))).status, 202);
  const pendingMembers = (await (await app(req(membersPath, ownerToken, {}))).json()).members;
  assert.equal(pendingMembers.find(item => item.userId === 'member2').revocationPending, true);
  allowRevocation = true;
  assert.deepEqual(await (await app(req(pendingRemoval, ownerToken, {}))).json(), { complete: true });
  const finalCount = await fetch(`${root}/organizations/${org}/state/seats`, { headers: { authorization: 'Bearer owner' } });
  assert.equal((await finalCount.json()).fields.count.integerValue, '1');
});

test('capture reservation binds the authenticated member and protects idempotency', { skip: !process.env.FIRESTORE_EMULATOR_HOST }, async () => {
  const origin = `http://${process.env.FIRESTORE_EMULATOR_HOST}`;
  const projectId = 'demo-photomark-business';
  const root = `${origin}/v1/projects/${projectId}/databases/(default)/documents`;
  const org = randomUUID(), capture = randomUUID();
  const s = stringValue => ({ stringValue });
  const write = async (path, fields) => {
    const response = await fetch(`${root}/${path}`, { method: 'PATCH', headers: { authorization: 'Bearer owner', 'content-type': 'application/json' }, body: JSON.stringify({ fields }) });
    assert.equal(response.status, 200);
  };
  await write(`organizations/${org}`, { id: s(org), ownerId: s('owner'), name: s('Equipe') });
  for (const uid of ['member-a', 'member-b']) {
    await write(`organizations/${org}/members/${uid}`, { organizationId: s(org), userId: s(uid), role: s('member'), active: { booleanValue: true },
      storageStatus: s('granted'), oneDriveFolderId: s(`folder-${uid}`), oneDriveParentId: s('parent'), oneDriveMemberIdentityId: s(`graph-${uid}`) });
  }
  await write(`organizations/${org}/private/onedrive`, { driveId: s('drive'), providerAccountId: s('owner-graph'),
    version: { integerValue: '1' }, iv: s('iv'), ciphertext: s('cipher') });
  const app = createBusinessApp({ projectId, emulatorOrigin: origin, serverAccessToken: async () => 'owner',
    authenticate: async token => ({ uid: token, emailVerified: true }), preAuthLimit: async () => true, rateLimit: async () => true,
    prepareUpload: async ({ storage }) => ({ session: { version: 1, iv: 'session-iv', ciphertext: 'encrypted-session' },
      expiresAt: Date.now() + 60000, ownerCredential: { ...storage, iv: 'new-iv', ciphertext: 'new-cipher' } }),
    processUploadChunk: async ({ bytes }) => { assert.equal(bytes.length, 123); return { state: 'uploaded-unverified', itemId: 'remote-item' }; },
    verifyUpload: async ({ storage }) => ({ verified: true, ownerCredential: storage }) });
  const filename = `23-11-2026 - OneDrive - 18-35-02 - ${capture}.1795470002.${org}.VGVzdGU-stamped.jpg`;
  const payload = { captureId: capture, filename, byteCount: 123, sha256: 'a'.repeat(64) };
  const request = (uid, bodyValue) => {
    const body = JSON.stringify(bodyValue);
    return new Request(`https://test.invalid/v1/organizations/${org}/captures/reserve`, { method: 'POST', body,
      headers: { authorization: `Bearer ${uid}`, 'content-type': 'application/json', 'content-length': String(Buffer.byteLength(body)) } });
  };
  assert.equal((await app(request('member-a', payload))).status, 200);
  assert.equal((await app(request('member-a', payload))).status, 200);
  assert.equal((await app(request('member-b', payload))).status, 403);
  const record = await fetch(`${root}/organizations/${org}/captures/${capture}-stamped`, { headers: { authorization: 'Bearer owner' } });
  const fields = (await record.json()).fields;
  assert.equal(fields.authorId.stringValue, 'member-a');
  assert.equal(fields.folderId.stringValue, 'folder-member-a');
  const startBody = '{}';
  const start = uid => new Request(`https://test.invalid/v1/organizations/${org}/captures/${capture}/stamped/start`, { method: 'POST', body: startBody,
    headers: { authorization: `Bearer ${uid}`, 'content-type': 'application/json', 'content-length': String(startBody.length) } });
  const started = await app(start('member-a'));
  assert.deepEqual(await started.json(), { state: 'uploading', nextOffset: 0 });
  assert.deepEqual(await (await app(start('member-a'))).json(), { state: 'uploading', nextOffset: 0 });
  assert.equal((await app(start('member-b'))).status, 403);
  const chunk = uid => new Request(`https://test.invalid/v1/organizations/${org}/captures/${capture}/stamped/chunk`, { method: 'POST', body: new Uint8Array(123),
    headers: { authorization: `Bearer ${uid}`, 'content-type': 'application/octet-stream', 'content-length': '123', 'x-upload-offset': '0' } });
  assert.equal((await app(chunk('member-b'))).status, 403);
  assert.deepEqual(await (await app(chunk('member-a'))).json(), { state: 'verifying', nextOffset: 123 });
  const after = await fetch(`${root}/organizations/${org}/captures/${capture}-stamped`, { headers: { authorization: 'Bearer owner' } });
  assert.equal((await after.json()).fields.state.stringValue, 'verifying');
  const verify = uid => new Request(`https://test.invalid/v1/organizations/${org}/captures/${capture}/stamped/verify`, { method: 'POST', body: startBody,
    headers: { authorization: `Bearer ${uid}`, 'content-type': 'application/json', 'content-length': String(startBody.length) } });
  assert.equal((await app(verify('member-b'))).status, 403);
  assert.deepEqual(await (await app(verify('member-a'))).json(), { state: 'verified', nextOffset: 123 });

  // A queued capture must never be redirected when the organization changes accounts.
  const pendingCapture = randomUUID();
  const pending = { ...payload, captureId: pendingCapture,
    filename: `23-11-2026 - OneDrive - 18-35-02 - ${pendingCapture}.1795470002.${org}.VGVzdGU-stamped.jpg`,
    storageIdentity: await storageFingerprint('oneDrive', 'drive', 'member-a') };
  assert.equal((await app(request('member-a', pending))).status, 200);
  await write(`organizations/${org}/private/onedrive`, { driveId: s('different-drive'), providerAccountId: s('new-owner'),
    version: { integerValue: '1' }, iv: s('iv'), ciphertext: s('cipher') });
  assert.notEqual((await app(request('member-a', pending))).status, 200);
  const pendingStart = new Request(`https://test.invalid/v1/organizations/${org}/captures/${pendingCapture}/stamped/start`,
    { method: 'POST', body: '{}', headers: { authorization: 'Bearer member-a', 'content-type': 'application/json', 'content-length': '2' } });
  assert.notEqual((await app(pendingStart)).status, 200);
  const saved = await fetch(`${root}/organizations/${org}/captures/${pendingCapture}-stamped`, { headers: { authorization: 'Bearer owner' } });
  assert.equal((await saved.json()).fields.state.stringValue, 'reserved');
});
