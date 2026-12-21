import { test } from 'node:test';
import assert from 'node:assert/strict';
import { BusinessService } from './business-service.mjs';
import { createCredentialVault } from './business-credential-vault.mjs';
import { microsoftBusinessMailCredential } from './business-microsoft-mail-oauth.mjs';
import { microsoftInvitationSender } from './business-microsoft-invitation.mjs';

function fixture(withMail = true) {
  const organization = { id: 'org', ownerId: 'owner', name: 'Equipe', contactEmail: 'owner@example.com' };
  const records = new Map([['owner', { organizationId: 'org', userId: 'owner', role: 'owner', active: true }]]);
  const invites = new Map();
  let profile;
  let asset;
  let storedCredential;
  let storedMail = withMail ? { version: 1, iv: 'iv', ciphertext: 'cipher', providerAccountId: 'id', email: 'owner@example.com' } : undefined;
  let storedMicrosoftMail;
  let storedGoogleDrive;
  let storedGoogleHierarchy;
  const googleMemberStorage = new Map();
  const sent = [];
  const tx = {
    organization: async id => id === 'org' ? organization : null,
    membership: async (_, id) => records.get(id),
    userOrganizations: async id => records.has(id) ? ['org'] : [],
    activeMembers: async () => [...records.values()].filter(item => item.active || item.revocationState === 'pending'),
    occupiedSeats: async () => [...records.values()].filter(x => x.active).length,
    createInvitation: async value => { invites.set(value.id, value); },
    invitation: async (_, id) => invites.get(id),
    addMember: async value => { records.set(value.userId, value); },
    markInvitationAccepted: async (_, id, userId) => { invites.set(id, { ...invites.get(id), state: 'accepted', userId }); },
    publishProfile: async value => { profile = value; },
    latestProfile: async () => profile,
    createAsset: async value => { asset = value; },
    asset: async () => asset,
    updateOrganization: async (_, updates) => { Object.assign(organization, updates); },
    setOneDriveCredential: async (_, value) => { storedCredential = value; },
    oneDriveCredential: async () => storedCredential,
    setGoogleMailCredential: async (_, value) => { storedMail = value; },
    googleMailCredential: async () => storedMail,
    microsoftMailCredential: async () => storedMicrosoftMail,
    setMicrosoftMailCredential: async (_, value) => { storedMicrosoftMail = value; },
    googleDriveCredential: async () => storedGoogleDrive,
    setGoogleDriveCredential: async (_, value) => { storedGoogleDrive = value; },
    googleDriveHierarchy: async () => storedGoogleHierarchy,
    setGoogleDriveHierarchy: async (_, value) => { storedGoogleHierarchy = value; },
    googleMemberStorage: async (_, uid) => googleMemberStorage.get(uid),
    setGoogleMemberStorage: async (_, uid, value) => { googleMemberStorage.set(uid, value); },
  };
  const service = new BusinessService({ verifyToken: async token => token, transaction: fn => fn(tx), newId: () => 'invite', clock: () => 100,
    prepareMailDelivery: async ({ mail }) => ({ record: mail, send: async values => { sent.push(values); } }) });
  return { service, organization, records, invites, sent, storedCredential: () => storedCredential, storedMail: () => storedMail,
    seedProfile: value => { profile = value; },
    storedMicrosoftMail: () => storedMicrosoftMail,
    storedGoogleDrive: () => storedGoogleDrive, storedGoogleHierarchy: () => storedGoogleHierarchy, googleMemberStorage,
    seedGoogleHierarchy: value => { storedGoogleHierarchy = value; },
    replaceMail: value => { storedMail = value; } };
}

test('only owner can bind Google Drive; changing accounts requires migration and preserves the original', async () => {
  const { service, records, storedGoogleDrive } = fixture();
  const record = { version: 1, iv: 'iv', ciphertext: 'sealed', providerAccountId: 'google-id', ownerPermissionId: 'permission-id' };
  service.prepareGoogleDrive = async () => record;
  assert.deepEqual(await service.connectGoogleDrive({ uid: 'owner' }, 'org', 'refresh'), { connected: true });
  records.set('member', { organizationId: 'org', userId: 'member', role: 'member', active: true });
  await assert.rejects(service.connectGoogleDrive({ uid: 'member' }, 'org', 'refresh'), /forbidden/);
  service.prepareGoogleDrive = async () => ({ ...record, providerAccountId: 'other' });
  await assert.rejects(service.connectGoogleDrive({ uid: 'owner' }, 'org', 'refresh'), /storage-account-change-requires-migration/);
  assert.deepEqual(storedGoogleDrive(), record);
});

test('owner can select a ready Google organization without changing its OneDrive credentials', async () => {
  const { service, organization, records, seedGoogleHierarchy, storedCredential } = fixture();
  const google = { version: 1, iv: 'iv', ciphertext: 'sealed', providerAccountId: 'google-owner', ownerPermissionId: 'permission-owner' };
  const oneDrive = { version: 1, iv: 'ms-iv', ciphertext: 'ms-sealed', providerAccountId: 'ms-owner', driveId: 'drive' };
  service.prepareGoogleDrive = async () => google;
  service.prepareOneDrive = async () => oneDrive;
  const owner = { uid: 'owner', emailVerified: true };
  await service.connectOneDrive(owner, 'org', 'one-refresh');
  await service.connectGoogleDrive(owner, 'org', 'google-refresh');
  await assert.rejects(service.selectOrganizationStorage(owner, 'org', 'googleDrive'), /storage-unavailable/);
  seedGoogleHierarchy({ status: 'ready', ownerId: 'owner', providerAccountId: 'google-owner', ownerPermissionId: 'permission-owner',
    parentId: 'parent', imagesId: 'images', folderId: 'owner-folder' });
  records.set('member', { organizationId: 'org', userId: 'member', role: 'member', active: true });
  await assert.rejects(service.selectOrganizationStorage({ uid: 'member', emailVerified: true }, 'org', 'googleDrive'), /forbidden/);
  assert.deepEqual(await service.selectOrganizationStorage(owner, 'org', 'googleDrive'), { storageProvider: 'googleDrive' });
  assert.equal(organization.storageProvider, 'googleDrive');
  assert.deepEqual(storedCredential(), oneDrive);
  const own = (await service.myOrganizations(owner)).organizations[0];
  const member = (await service.myOrganizations({ uid: 'member', emailVerified: true })).organizations[0];
  assert.equal(own.captureReady, true);
  assert.equal(own.storageProvider, 'googleDrive');
  assert.match(own.storageIdentity, /^[0-9a-f]{64}$/);
  assert.equal(member.captureReady, false);
});

test('organization discovery checks the reviewed Google archive even when future captures use OneDrive', async () => {
  const { service, organization, records, seedGoogleHierarchy, seedProfile } = fixture();
  const owner = { uid: 'owner', emailVerified: true };
  organization.storageProvider = 'oneDrive';
  service.prepareGoogleDrive = async () => ({ version: 1, iv: 'iv', ciphertext: 'sealed',
    providerAccountId: 'google-owner', ownerPermissionId: 'permission-owner' });
  await service.connectGoogleDrive(owner, 'org', 'refresh');
  seedGoogleHierarchy({ status: 'ready', ownerId: 'owner', providerAccountId: 'google-owner',
    ownerPermissionId: 'permission-owner', parentId: 'parent', imagesId: 'images', folderId: 'owner-folder' });
  seedProfile({ organizationId: 'org', layoutJSON: '{}' });
  service.reviewedOwnerReadScope = async (destination, profile, user, orgID) =>
    destination.folderId === 'owner-folder' && profile.organizationId === orgID && user.uid === 'owner' ? {} : null;
  const own = (await service.myOrganizations(owner)).organizations[0];
  assert.equal(own.storageProvider, 'oneDrive');
  assert.equal(own.ownerArchiveReady, true);
  records.set('member', { organizationId: 'org', userId: 'member', role: 'member', active: true });
  const other = (await service.myOrganizations({ uid: 'member', emailVerified: true })).organizations[0];
  assert.equal(other.ownerArchiveReady, undefined);
  seedGoogleHierarchy(undefined);
  assert.equal((await service.myOrganizations(owner)).organizations[0].ownerArchiveReady, undefined);
});

test('Google owner provisioning retries with the same markers after an expired lease and preserves OneDrive', async () => {
  const { service, records, storedCredential, storedGoogleHierarchy } = fixture();
  const google = { version: 1, iv: 'iv', ciphertext: 'sealed', providerAccountId: 'google-id', ownerPermissionId: 'permission-id' };
  const oneDrive = { version: 1, iv: 'ms-iv', ciphertext: 'ms-sealed', providerAccountId: 'ms-id', driveId: 'ms-drive' };
  service.prepareGoogleDrive = async () => google;
  service.prepareOneDrive = async () => oneDrive;
  service.newId = () => crypto.randomUUID();
  let now = 100;
  service.clock = () => now;
  Object.assign(records.get('owner'), { email: 'owner@example.com', displayName: 'Marcos' });
  const owner = { uid: 'owner', emailVerified: true };
  await service.connectOneDrive(owner, 'org', 'one-refresh');
  await service.connectGoogleDrive(owner, 'org', 'google-refresh');
  const seen = [];
  service.prepareGoogleOwnerHierarchy = async ({ hierarchy }) => {
    seen.push(hierarchy);
    if (seen.length === 1) throw new Error('network-interrupted');
    return { rootId: 'root', imagesId: 'images', photomarkId: 'photomark', parentId: 'organization-folder', folderId: 'member',
      providerAccountId: 'google-id', ownerPermissionId: 'permission-id', ownerCredential: google };
  };
  await assert.rejects(service.provisionGoogleOwnerHierarchy(owner, 'org'), /network-interrupted/);
  assert.deepEqual(await service.provisionGoogleOwnerHierarchy(owner, 'org'), { ready: false });
  assert.equal(seen.length, 1);
  now += 600001;
  assert.deepEqual(await service.provisionGoogleOwnerHierarchy(owner, 'org'), { ready: true });
  assert.equal(seen.length, 2);
  for (const key of ['imagesMarker', 'photomarkMarker', 'memberMarker', 'organizationMarker', 'name']) assert.equal(seen[0][key], seen[1][key]);
  assert.notEqual(seen[0].leaseId, seen[1].leaseId);
  assert.equal(storedGoogleHierarchy().status, 'ready');
  assert.deepEqual(storedCredential(), oneDrive);
  assert.deepEqual(await service.provisionGoogleOwnerHierarchy(owner, 'org'), { ready: true });
  assert.equal(seen.length, 2);
});

test('Google owner provisioning cannot commit after ownership or lease changes', async () => {
  const { service, records, storedGoogleHierarchy } = fixture();
  const google = { version: 1, iv: 'iv', ciphertext: 'sealed', providerAccountId: 'google-id', ownerPermissionId: 'permission-id' };
  service.prepareGoogleDrive = async () => google;
  service.newId = () => crypto.randomUUID();
  let now = 100;
  service.clock = () => now;
  Object.assign(records.get('owner'), { email: 'owner@example.com', displayName: 'Marcos' });
  const owner = { uid: 'owner', emailVerified: true };
  await service.connectGoogleDrive(owner, 'org', 'refresh');
  records.set('member', { organizationId: 'org', userId: 'member', role: 'member', active: true });
  service.prepareGoogleOwnerHierarchy = async () => { throw new Error('must-not-reach-provider'); };
  await assert.rejects(service.provisionGoogleOwnerHierarchy({ uid: 'member', emailVerified: true }, 'org'), /forbidden/);
  service.prepareGoogleOwnerHierarchy = async () => {
    now += 600001;
    return { rootId: 'root', imagesId: 'images', photomarkId: 'photomark', parentId: 'organization-folder', folderId: 'member',
      providerAccountId: 'google-id', ownerPermissionId: 'permission-id', ownerCredential: google };
  };
  await assert.rejects(service.provisionGoogleOwnerHierarchy(owner, 'org'), /storage-configuration-changed/);
  assert.equal(storedGoogleHierarchy().status, 'provisioning');
});

test('Google member provisioning persists its folder before grant and recovers after interruption', async () => {
  const { service, records, googleMemberStorage, seedGoogleHierarchy } = fixture();
  const google = { version: 1, iv: 'iv', ciphertext: 'sealed', providerAccountId: 'google-owner', ownerPermissionId: 'owner-permission' };
  service.prepareGoogleDrive = async () => google;
  service.newId = () => crypto.randomUUID();
  let now = 100;
  service.clock = () => now;
  await service.connectGoogleDrive({ uid: 'owner' }, 'org', 'refresh');
  seedGoogleHierarchy({ status: 'ready', providerAccountId: 'google-owner', ownerPermissionId: 'owner-permission', parentId: 'parent', imagesId: 'images' });
  const provider = { providerAccountId: 'google-member', permissionId: 'member-permission', email: 'ana@example.com' };
  records.set('ana', { organizationId: 'org', userId: 'ana', role: 'member', active: true, displayName: 'Ana',
    googleDrivePendingIdentityId: provider.providerAccountId, googleDrivePendingPermissionId: provider.permissionId, googleDrivePendingEmail: provider.email });
  service.verifyGoogleDriveMember = async () => provider;
  const seen = [];
  service.prepareGoogleMemberStorage = async ({ memberStorage }) => {
    seen.push(memberStorage);
    return { folderId: 'folder', shared: seen.length > 1, providerAccountId: 'google-owner', ownerPermissionId: 'owner-permission', ownerCredential: google };
  };
  let grants = 0;
  service.grantGoogleMemberStorage = async () => {
    assert.equal(googleMemberStorage.get('ana').folderId, 'folder');
    if (++grants === 1) throw new Error('network-interrupted');
    return true;
  };
  const member = { uid: 'ana', emailVerified: true };
  await assert.rejects(service.provisionGoogleMemberStorage(member, 'org', 'provider-token'), /network-interrupted/);
  assert.equal(googleMemberStorage.get('ana').status, 'provisioning');
  assert.deepEqual(await service.provisionGoogleMemberStorage(member, 'org', 'provider-token'), { ready: false });
  now += 600001;
  assert.deepEqual(await service.provisionGoogleMemberStorage(member, 'org', 'provider-token'), { ready: true });
  assert.equal(seen[0].marker, seen[1].marker);
  assert.equal(seen[1].folderId, 'folder');
  assert.equal(googleMemberStorage.get('ana').status, 'granted');
  assert.equal(grants, 2);
});

test('Google member provisioning does not proceed if the account binding changes', async () => {
  const { service, records, seedGoogleHierarchy } = fixture();
  const google = { version: 1, iv: 'iv', ciphertext: 'sealed', providerAccountId: 'google-owner', ownerPermissionId: 'owner-permission' };
  service.prepareGoogleDrive = async () => google;
  await service.connectGoogleDrive({ uid: 'owner' }, 'org', 'refresh');
  seedGoogleHierarchy({ status: 'ready', providerAccountId: 'google-owner', ownerPermissionId: 'owner-permission', parentId: 'parent', imagesId: 'images' });
  records.set('ana', { organizationId: 'org', userId: 'ana', role: 'member', active: true,
    googleDrivePendingIdentityId: 'google-member', googleDrivePendingPermissionId: 'member-permission', googleDrivePendingEmail: 'ana@example.com' });
  service.verifyGoogleDriveMember = async () => ({ providerAccountId: 'other', permissionId: 'other-permission', email: 'other@example.com' });
  service.prepareGoogleMemberStorage = async () => { throw new Error('unexpected-provider-call'); };
  service.grantGoogleMemberStorage = async () => true;
  service.newId = () => crypto.randomUUID();
  await assert.rejects(service.provisionGoogleMemberStorage({ uid: 'ana', emailVerified: true }, 'org', 'provider-token'), /provider-identity-mismatch/);
});

test('Google member removal during preparation prevents a new provider grant', async () => {
  const { service, records, seedGoogleHierarchy } = fixture();
  const google = { version: 1, iv: 'iv', ciphertext: 'sealed', providerAccountId: 'google-owner', ownerPermissionId: 'owner-permission' };
  service.prepareGoogleDrive = async () => google;
  await service.connectGoogleDrive({ uid: 'owner' }, 'org', 'refresh');
  seedGoogleHierarchy({ status: 'ready', providerAccountId: 'google-owner', ownerPermissionId: 'owner-permission', parentId: 'parent', imagesId: 'images' });
  const provider = { providerAccountId: 'google-member', permissionId: 'member-permission', email: 'ana@example.com' };
  records.set('ana', { organizationId: 'org', userId: 'ana', role: 'member', active: true, displayName: 'Ana',
    googleDrivePendingIdentityId: provider.providerAccountId, googleDrivePendingPermissionId: provider.permissionId, googleDrivePendingEmail: provider.email });
  service.verifyGoogleDriveMember = async () => provider;
  service.newId = () => crypto.randomUUID();
  service.prepareGoogleMemberStorage = async () => {
    records.get('ana').active = false;
    return { folderId: 'folder', shared: false, providerAccountId: 'google-owner', ownerPermissionId: 'owner-permission', ownerCredential: google };
  };
  let grants = 0;
  service.grantGoogleMemberStorage = async () => { grants++; return true; };
  await assert.rejects(service.provisionGoogleMemberStorage({ uid: 'ana', emailVerified: true }, 'org', 'provider-token'), /forbidden/);
  assert.equal(grants, 0);
});

test('only owner can bind a matching verified Microsoft mailbox and failures preserve existing credentials', async () => {
  const { service, records, storedMail, storedMicrosoftMail } = fixture();
  const originalGmail = storedMail();
  const record = { version: 1, iv: 'iv', ciphertext: 'sealed', providerAccountId: 'ms-id', email: 'owner@example.com' };
  service.prepareMicrosoftMail = async () => record;
  assert.deepEqual(await service.connectMicrosoftMail({ uid: 'owner' }, 'org', 'refresh'), { connected: true });
  assert.deepEqual(storedMicrosoftMail(), record);
  assert.deepEqual(storedMail(), originalGmail);
  records.set('member', { organizationId: 'org', userId: 'member', role: 'member', active: true });
  await assert.rejects(service.connectMicrosoftMail({ uid: 'member' }, 'org', 'refresh'), /forbidden/);
  service.prepareMicrosoftMail = async () => ({ ...record, email: 'other@example.com' });
  await assert.rejects(service.connectMicrosoftMail({ uid: 'owner' }, 'org', 'refresh'), /mailbox-mismatch/);
  assert.deepEqual(storedMicrosoftMail(), record);
});

test('invites use the selected Microsoft mailbox without changing the existing Gmail credential', async () => {
  const { service, sent, storedMail } = fixture();
  const originalGmail = storedMail();
  const record = { version: 1, iv: 'iv-ms', ciphertext: 'sealed-ms', providerAccountId: 'ms-id', email: 'owner@example.com' };
  service.prepareMicrosoftMail = async () => record;
  await service.connectMicrosoftMail({ uid: 'owner' }, 'org', 'refresh');
  service.prepareMailDelivery = async ({ provider, mail }) => {
    assert.equal(provider, 'microsoft'); assert.deepEqual(mail, record);
    return { record: mail, send: async values => { sent.push(values); } };
  };
  await service.invite({ uid: 'owner' }, 'org', 'member@example.com');
  assert.equal(sent[0].recipientEmail, 'member@example.com');
  assert.deepEqual(storedMail(), originalGmail);
});

test('does not send an invitation when its mail provider changes during preparation', async () => {
  const { service, invites, sent } = fixture();
  service.prepareMicrosoftMail = async () => ({ version: 1, iv: 'ms-iv', ciphertext: 'ms-cipher', providerAccountId: 'ms-id', email: 'owner@example.com' });
  service.prepareMailDelivery = async ({ mail }) => {
    await service.connectMicrosoftMail({ uid: 'owner' }, 'org', 'refresh');
    return { record: mail, send: async value => { sent.push(value); } };
  };
  await assert.rejects(service.invite({ uid: 'owner' }, 'org', 'member@example.com'), /mail-configuration-changed/);
  assert.equal(sent.length, 0);
  assert.equal(invites.size, 0);
});

test('verified Microsoft credential is encrypted and used to submit an invitation to the intended recipient', async () => {
  const { service, storedMicrosoftMail } = fixture();
  const org = '11111111-1111-4111-8111-111111111111';
  // The fixture uses a trusted fixed organization; adapt the public UUID at the sender boundary.
  const vault = await createCredentialVault(Buffer.from(crypto.getRandomValues(new Uint8Array(32))).toString('base64'));
  let mailRequests = 0;
  const fetchImpl = async (url, options) => {
    if (url.includes('/token')) return { status: 200, json: async () => ({ access_token: 'access', refresh_token: 'rotated', scope: 'Mail.Send User.Read' }) };
    if (url.includes('/me?$select=id,mail')) return { status: 200, json: async () => ({ id: 'ms-id', mail: 'owner@example.com' }) };
    if (url.includes('/me?$select=id')) return { status: 200, json: async () => ({ id: 'ms-id' }) };
    if (url.endsWith('/sendMail')) { mailRequests++; assert.equal(JSON.parse(options.body).message.toRecipients[0].emailAddress.address, 'member@example.com'); return { status: 202 }; }
    throw new Error('unexpected request');
  };
  const exchange = microsoftBusinessMailCredential({ clientId: '12345678-1234-1234-1234-123456789abc', fetchImpl });
  service.prepareMicrosoftMail = async ({ organizationId, ownerId, refreshToken }) => {
    const verified = await exchange(refreshToken);
    const sealed = await vault.seal(organizationId, ownerId, { providerAccountId: verified.providerAccountId, refreshToken: verified.refreshToken }, 'microsoft-mail');
    return { ...sealed, providerAccountId: verified.providerAccountId, email: verified.email };
  };
  await service.connectMicrosoftMail({ uid: 'owner' }, 'org', 'synthetic-refresh');
  assert.ok(!JSON.stringify(storedMicrosoftMail()).includes('synthetic-refresh'));
  const sender = microsoftInvitationSender({ invitationOrigin: 'https://business.example', fetchImpl });
  service.prepareMailDelivery = async ({ mail, provider }) => {
    assert.equal(provider, 'microsoft');
    const saved = await vault.open('org', 'owner', mail, 'microsoft-mail');
    const verified = await exchange(saved.refreshToken);
    return { record: mail, send: ({ recipientEmail, organizationName }) => sender({ accessToken: verified.accessToken,
      expectedAccountId: verified.providerAccountId, recipientEmail, organizationName, organizationId: org,
      invitationId: '22222222-2222-4222-8222-222222222222' }) };
  };
  await service.invite({ uid: 'owner' }, 'org', 'member@example.com');
  assert.equal(mailRequests, 1);
});

test('a verified invited user can join only as member, and cannot reuse invitation', async () => {
  const { service, records, sent } = fixture();
  await service.invite({ uid: 'owner' }, 'org', ' PERSON@example.com ');
  assert.equal(sent[0].recipientEmail, 'person@example.com');
  const recipient = { uid: 'member', email: 'person@example.com', emailVerified: true };
  assert.deepEqual(await service.accept(recipient, 'org', 'invite'), { organizationId: 'org' });
  assert.equal(records.get('member').role, 'member');
  await assert.rejects(service.accept(recipient, 'org', 'invite'), /invalid-invitation/);
});

test('a revoked inviter cannot admit a user and missing mail cannot create an invitation', async () => {
  const { service, records } = fixture();
  await service.invite({ uid: 'owner' }, 'org', 'person@example.com');
  records.get('owner').active = false;
  await assert.rejects(service.accept({ uid: 'member', email: 'person@example.com', emailVerified: true }, 'org', 'invite'), /invalid-invitation/);
  const missing = fixture(false);
  await assert.rejects(missing.service.invite({ uid: 'owner' }, 'org', 'person@example.com'), /mail-not-configured/);
  assert.equal(missing.invites.size, 0);
});

test('a member cannot rejoin while provider access revocation is pending', async () => {
  const { service, records } = fixture();
  await service.invite({ uid: 'owner' }, 'org', 'person@example.com');
  records.set('member', { organizationId: 'org', userId: 'member', role: 'member', active: false, revocationState: 'pending' });
  await assert.rejects(service.accept({ uid: 'member', email: 'person@example.com', emailVerified: true }, 'org', 'invite'), /revocation-pending/);
});

test('an invitation is not sent when the sender changes during preparation', async () => {
  const { service, invites, sent, replaceMail } = fixture();
  service.prepareMailDelivery = async ({ mail }) => {
    replaceMail({ ...mail, ciphertext: 'new-credential' });
    return { record: mail, send: async value => { sent.push(value); } };
  };
  await assert.rejects(service.invite({ uid: 'owner' }, 'org', 'person@example.com'), /mail-configuration-changed/);
  assert.equal(invites.size, 0);
  assert.equal(sent.length, 0);
});

test('only the owner may connect the verified organization sender', async () => {
  const { service, records, storedMail } = fixture(false);
  service.prepareGoogleMail = async () => ({ version: 1, iv: 'iv', ciphertext: 'encrypted', providerAccountId: 'id', email: 'other@example.com' });
  records.set('member', { organizationId: 'org', userId: 'member', role: 'member', active: true });
  await assert.rejects(service.connectGoogleMail({ uid: 'member' }, 'org', 'secret'), /forbidden/);
  await assert.rejects(service.connectGoogleMail({ uid: 'owner' }, 'org', 'secret'), /mailbox-mismatch/);
  assert.equal(storedMail(), undefined);
  service.prepareGoogleMail = async () => ({ version: 1, iv: 'iv', ciphertext: 'encrypted', providerAccountId: 'id', email: 'owner@example.com' });
  assert.deepEqual(await service.connectGoogleMail({ uid: 'owner' }, 'org', 'secret'), { connected: true });
  assert.equal(JSON.stringify(storedMail()).includes('secret'), false);
});

test('only the owner can connect a verified and encrypted OneDrive credential', async () => {
  const { service, records, storedCredential } = fixture();
  let calls = 0;
  service.prepareOneDrive = async () => {
    calls++;
    return { version: 1, iv: 'iv', ciphertext: 'encrypted', driveId: 'drive', providerAccountId: 'account' };
  };
  records.set('member', { organizationId: 'org', userId: 'member', role: 'member', active: true });
  await assert.rejects(service.connectOneDrive({ uid: 'member' }, 'org', 'secret'), /forbidden/);
  assert.equal(calls, 0);
  assert.deepEqual(await service.connectOneDrive({ uid: 'owner' }, 'org', 'secret'), { connected: true });
  assert.equal(JSON.stringify(storedCredential()).includes('secret'), false);
  service.prepareOneDrive = async () => ({ version: 1, iv: 'iv', ciphertext: 'other', driveId: 'another-drive', providerAccountId: 'another' });
  await assert.rejects(service.connectOneDrive({ uid: 'owner' }, 'org', 'secret'), /storage-account-change-requires-migration/);
  assert.equal(storedCredential().ciphertext, 'encrypted');
  service.prepareOneDrive = async () => {
    records.get('owner').active = false;
    return { version: 1, iv: 'iv', ciphertext: 'replacement', driveId: 'drive', providerAccountId: 'account' };
  };
  await assert.rejects(service.connectOneDrive({ uid: 'owner' }, 'org', 'secret'), /forbidden/);
  assert.equal(storedCredential().ciphertext, 'encrypted');
});

test('failed Microsoft verification preserves the existing OneDrive binding', async () => {
  const { service, storedCredential } = fixture();
  service.prepareOneDrive = async () => ({ version: 1, iv: 'iv', ciphertext: 'existing', driveId: 'drive', providerAccountId: 'account' });
  await service.connectOneDrive({ uid: 'owner' }, 'org', 'first-token');
  for (const failure of ['provider-token-unavailable', 'provider-graph-unavailable', 'provider-permission-missing', 'provider-identity-mismatch']) {
    service.prepareOneDrive = async () => { throw new Error(failure); };
    await assert.rejects(service.connectOneDrive({ uid: 'owner' }, 'org', 'replacement-token'), error => error.message === failure);
    assert.equal(storedCredential().ciphertext, 'existing');
    assert.equal(storedCredential().driveId, 'drive');
  }
});

test('organization discovery checks live membership rather than trusting an index', async () => {
  const { service, records } = fixture();
  records.set('member', { organizationId: 'org', userId: 'member', role: 'member', active: true });
  let organizations = (await service.myOrganizations({ uid: 'member' })).organizations;
  assert.deepEqual(organizations.map(x => x.id), ['org']);
  assert.equal(organizations[0].captureReady, false);
  Object.assign(records.get('member'), { storageStatus: 'granted', oneDriveFolderId: 'folder', oneDriveParentId: 'parent', oneDriveMemberIdentityId: 'member-graph' });
  organizations = (await service.myOrganizations({ uid: 'member' })).organizations;
  assert.equal(organizations[0].captureReady, true);
  records.get('member').active = false;
  assert.deepEqual((await service.myOrganizations({ uid: 'member' })).organizations, []);
  assert.deepEqual((await service.myOrganizations({ uid: 'stranger' })).organizations, []);
});

test('only a manager may list active members and their verified email addresses', async () => {
  const { service, records } = fixture();
  records.set('member', { organizationId: 'org', userId: 'member', role: 'member', active: true, email: 'person@example.com' });
  records.set('revoked', { organizationId: 'org', userId: 'revoked', role: 'member', active: false, email: 'old@example.com' });
  records.set('pending', { organizationId: 'org', userId: 'pending', role: 'member', active: false, revocationState: 'pending' });
  const result = await service.listMembers({ uid: 'owner' }, 'org');
  assert.deepEqual(result.members.map(item => item.userId).sort(), ['member', 'owner', 'pending']);
  assert.equal(result.members.find(item => item.userId === 'member').email, 'person@example.com');
  assert.equal(result.members.find(item => item.userId === 'pending').revocationPending, true);
  await assert.rejects(service.listMembers({ uid: 'member' }, 'org'), /forbidden/);
  await assert.rejects(service.listMembers({ uid: 'outsider' }, 'org'), /forbidden/);
});

test('only managers can edit organization data and contact email is withheld from members', async () => {
  const { service, records } = fixture();
  records.set('member', { organizationId: 'org', userId: 'member', role: 'member', active: true });
  const updated = await service.updateOrganization({ uid: 'owner' }, 'org', ' Equipe Nova ', 'TEAM@example.com', '');
  assert.equal(updated.contactEmail, 'team@example.com');
  const memberView = await service.readOrganization({ uid: 'member' }, 'org');
  assert.deepEqual(memberView, { id: 'org', name: 'Equipe Nova', photoAssetId: '' });
  await assert.rejects(service.updateOrganization({ uid: 'member' }, 'org', 'Fraude', 'bad@example.com', ''), /forbidden/);
  await assert.rejects(service.updateOrganization({ uid: 'owner' }, 'org', 'Nome', 'bad@example.com', 'missing'), /invalid-request/);
});

test('organization image is limited to managers for writing and members for reading', async () => {
  const { service, records } = fixture();
  records.set('member', { organizationId: 'org', userId: 'member', role: 'member', active: true });
  const image = 'iVBORw0KGgo=';
  assert.deepEqual(await service.uploadAsset({ uid: 'owner' }, 'org', 'image/png', image), { assetId: 'invite' });
  assert.deepEqual(await service.readAsset({ uid: 'member' }, 'org', 'invite'), { mimeType: 'image/png', base64: image });
  await assert.rejects(service.uploadAsset({ uid: 'member' }, 'org', 'image/png', image), /forbidden/);
  await assert.rejects(service.readAsset({ uid: 'outsider' }, 'org', 'invite'), /forbidden/);
  await assert.rejects(service.uploadAsset({ uid: 'owner' }, 'org', 'image/jpeg', image), /invalid-request/);
});

test('only managers publish layouts; active members can read but not change them', async () => {
  const { service, records } = fixture();
  records.set('member', { organizationId: 'org', userId: 'member', role: 'member', active: true });
  await service.publishProfile({ uid: 'owner' }, 'org', '{"template":"original"}');
  assert.equal((await service.readProfile({ uid: 'member' }, 'org')).layoutJSON, '{"template":"original"}');
  await assert.rejects(service.publishProfile({ uid: 'member' }, 'org', '{}'), /forbidden/);
  await assert.rejects(service.readProfile({ uid: 'outsider' }, 'org'), /forbidden/);
  records.set('member', { ...records.get('member'), active: false });
  await assert.rejects(service.readProfile({ uid: 'member' }, 'org'), /forbidden/);
  await assert.rejects(service.publishProfile({ uid: 'owner' }, 'org', 'invalid'), /invalid-request/);
});

test('ready verified members receive a user-scoped storage pseudonym', async () => {
  const { service, records } = fixture();
  service.prepareOneDrive = async () => ({ version: 1, iv: 'iv', ciphertext: 'sealed', driveId: 'drive-A', providerAccountId: 'provider-A' });
  await service.connectOneDrive({ uid: 'owner' }, 'org', 'token');
  const active = { organizationId: 'org', role: 'member', active: true, storageStatus: 'granted',
    oneDriveFolderId: 'folder', oneDriveParentId: 'parent', oneDriveMemberIdentityId: 'member-graph' };
  records.set('user-A', { ...active, userId: 'user-A' });
  records.set('user-B', { ...active, userId: 'user-B' });
  const first = (await service.myOrganizations({ uid: 'user-A', emailVerified: true })).organizations[0];
  const second = (await service.myOrganizations({ uid: 'user-B', emailVerified: true })).organizations[0];
  assert.equal(first.storageIdentity, 'dec8d46104fcfc5f754c8e94a8afcc5e7d029f413995c47e924270686f8a0234');
  assert.notEqual(first.storageIdentity, second.storageIdentity);
  assert.ok(!JSON.stringify(first).includes('drive-A'));
  assert.equal((await service.myOrganizations({ uid: 'user-A', emailVerified: false })).organizations[0].storageIdentity, undefined);
});

test('initializing a layout never overwrites an existing organization layout', async () => {
  const { service, records } = fixture();
  records.set('admin', { organizationId: 'org', userId: 'admin', role: 'administrator', active: true });
  await service.publishProfile({ uid: 'owner' }, 'org', '{"title":"existing"}');
  await service.publishProfile({ uid: 'owner' }, 'org', '{"title":"replacement"}', true);
  assert.equal((await service.readProfile({ uid: 'owner' }, 'org')).layoutJSON, '{"title":"existing"}');
  await assert.rejects(service.publishProfile({ uid: 'admin' }, 'org', '{}', true), /forbidden/);
});

test('owner migrates legacy shared maps once and later explicit choices persist', async () => {
  const { service, records, seedProfile } = fixture();
  records.set('member', { organizationId: 'org', userId: 'member', role: 'member', active: true });
  records.set('admin', { organizationId: 'org', userId: 'admin', role: 'administrator', active: true });
  const original = { name: 'Equipe', note: 'Preservada', logoName: 'business-asset:logo', layout: {
    mapStyle: 'satellite', templateValues: { visit: { _mapStyle: 'map', title: 'Visita' } } } };
  seedProfile({ organizationId: 'org', versionId: 'old', layoutJSON: JSON.stringify(original), publishedAt: 1 });
  await assert.rejects(service.migrateHybridMapDefault({ uid: 'member' }, 'org'), /forbidden/);
  await assert.rejects(service.migrateHybridMapDefault({ uid: 'admin' }, 'org'), /forbidden/);
  await service.migrateHybridMapDefault({ uid: 'owner' }, 'org');
  const migrated = await service.readProfile({ uid: 'owner' }, 'org');
  const result = JSON.parse(migrated.layoutJSON);
  assert.equal(result.layout.mapStyle, 'hybrid');
  assert.equal(result.layout.templateValues.visit._mapStyle, 'hybrid');
  assert.equal(result.layout.templateValues.visit.title, 'Visita');
  assert.equal(result.logoName, original.logoName);
  assert.equal(result.note, original.note);
  assert.equal(migrated.mapDefaultVersion, 1);
  assert.equal((await service.migrateHybridMapDefault({ uid: 'owner' }, 'org')).versionId, migrated.versionId);
  result.layout.mapStyle = 'satellite';
  await service.publishProfile({ uid: 'owner' }, 'org', JSON.stringify(result));
  await service.migrateHybridMapDefault({ uid: 'owner' }, 'org');
  assert.equal(JSON.parse((await service.readProfile({ uid: 'owner' }, 'org')).layoutJSON).layout.mapStyle, 'satellite');
});

test('a nonmember cannot invite; unverified or mismatched recipients cannot accept', async () => {
  const { service } = fixture();
  await assert.rejects(service.invite({ uid: 'stranger' }, 'org', 'a@example.com'), /forbidden-or-full/);
  await service.invite({ uid: 'owner' }, 'org', 'a@example.com');
  await assert.rejects(service.accept({ uid: 'x', email: 'a@example.com', emailVerified: false }, 'org', 'invite'), /invalid-invitation/);
  await assert.rejects(service.accept({ uid: 'x', email: 'b@example.com', emailVerified: true }, 'org', 'invite'), /invalid-invitation/);
  await assert.rejects(service.accept({ uid: 'x', email: 'a@example.com', emailVerified: true }, 'other', 'invite'), /invalid-invitation/);
});

test('organization creation requires verified identity and a trusted business entitlement', async () => {
  let saved;
  const tx = { initializeOrganization: async value => { saved = value; } };
  const options = { verifyToken: async token => token, transaction: fn => fn(tx), newId: () => 'org', clock: () => 100 };
  const user = { uid: 'owner', email: 'person@example.com', emailVerified: true };
  await assert.rejects(new BusinessService(options).createOrganization(user, 'Empresa', 'business@example.com'), /forbidden/);
  const service = new BusinessService({ ...options, canCreateOrganization: async identity => identity.uid === 'owner' });
  await assert.rejects(service.createOrganization({ ...user, emailVerified: false }, 'Empresa', 'business@example.com'), /invalid-request/);
  assert.deepEqual(await service.createOrganization(user, ' Empresa ', 'BUSINESS@example.com'), { organizationId: 'org' });
  assert.deepEqual(saved, { id: 'org', ownerId: 'owner', name: 'Empresa', contactEmail: 'business@example.com' });
});
