import { mayAcceptInvitation, mayInvite, mayManage, mayReadPublishedProfile, mayAccessPhoto } from './business-policy.mjs';
import { validBusinessPhotoName } from './business-onedrive-upload.mjs';
import { storageFingerprint } from './business-storage-identity.mjs';
import { reviewedOwnerReadScope } from './business-owner-archive.mjs';
import { googleCaptureDestination, googleOwnerStorageContext, validateGoogleHierarchyIDs } from './business-google-capture-context.mjs';
import { googleCaptureMarker } from './business-google-capture-marker.mjs';

/**
 * Transactional service. The adapter must verify Firebase ID tokens and load records
 * from trusted storage. No client may supply a membership or occupied-seat count.
 * occupiedSeats must read a shared per-organization counter and addMember must
 * increment that same counter atomically in the enclosing transaction.
 */
export class BusinessService {
  constructor({ verifyToken, transaction, newId, clock, canCreateOrganization, prepareOneDrive, prepareGoogleDrive, prepareGoogleOwnerHierarchy, prepareGoogleMemberStorage, grantGoogleMemberStorage, revokeGoogleMemberStorage, prepareGoogleUpload, processGoogleUploadChunk, verifyGoogleUpload, reconcileGoogleUpload, openGoogleCapture, prepareOwnerFolder, prepareMemberFolder, grantMemberFolder, openCapture, verifyMicrosoftMember, verifyGoogleDriveMember, prepareGoogleMail, prepareMicrosoftMail, prepareMailDelivery, revokeMemberStorage, prepareUpload, processUploadChunk, verifyUpload, reconcileUpload }) {
    this.verifyToken = verifyToken;
    this.transaction = transaction;
    this.reviewedOwnerReadScope = reviewedOwnerReadScope;
    this.newId = newId;
    this.clock = clock;
    this.canCreateOrganization = canCreateOrganization;
    this.prepareOneDrive = prepareOneDrive;
    this.prepareGoogleDrive = prepareGoogleDrive;
    this.prepareGoogleOwnerHierarchy = prepareGoogleOwnerHierarchy;
    this.prepareGoogleMemberStorage = prepareGoogleMemberStorage;
    this.grantGoogleMemberStorage = grantGoogleMemberStorage;
    this.revokeGoogleMemberStorage = revokeGoogleMemberStorage;
    this.prepareGoogleUpload = prepareGoogleUpload;
    this.processGoogleUploadChunk = processGoogleUploadChunk;
    this.verifyGoogleUpload = verifyGoogleUpload;
    this.reconcileGoogleUpload = reconcileGoogleUpload;
    this.openGoogleCapture = openGoogleCapture;
    this.prepareOwnerFolder = prepareOwnerFolder;
    this.prepareMemberFolder = prepareMemberFolder;
    this.grantMemberFolder = grantMemberFolder;
    this.openCapture = openCapture;
    this.verifyMicrosoftMember = verifyMicrosoftMember;
    this.verifyGoogleDriveMember = verifyGoogleDriveMember;
    this.prepareGoogleMail = prepareGoogleMail;
    this.prepareMicrosoftMail = prepareMicrosoftMail;
    this.prepareMailDelivery = prepareMailDelivery;
    this.revokeMemberStorage = revokeMemberStorage;
    this.prepareUpload = prepareUpload;
    this.processUploadChunk = processUploadChunk;
    this.verifyUpload = verifyUpload;
    this.reconcileUpload = reconcileUpload;
  }

  async createOrganization(token, name, contactEmail) {
    const identity = await this.verifyToken(token);
    const displayName = typeof name === 'string' ? name.trim() : '';
    const address = typeof contactEmail === 'string' ? contactEmail.trim().toLowerCase() : '';
    if (!identity?.uid || identity.emailVerified !== true || typeof identity.email !== 'string' || !identity.email || !displayName || displayName.length > 160 ||
        address.length > 254 || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(address)) throw new Error('invalid-request');
    if (typeof this.canCreateOrganization !== 'function' || await this.canCreateOrganization(identity) !== true) throw new Error('forbidden');
    const id = this.newId();
    if (typeof id !== 'string' || !id) throw new Error('invalid-id');
    return this.transaction(async tx => {
      await tx.initializeOrganization({ id, ownerId: identity.uid, name: displayName, contactEmail: address },
        identity.email.trim().toLowerCase(), identity.displayName);
      return { organizationId: id };
    });
  }

  /** Initial organization is idempotent and restricted to the configured verified owner. */
  async ensureOwnerOrganization(token) {
    const identity = await this.verifyToken(token);
    if (!identity?.uid || identity.emailVerified !== true || typeof identity.email !== 'string' ||
        !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(identity.email) || typeof this.canCreateOrganization !== 'function' ||
        await this.canCreateOrganization(identity) !== true) throw new Error('forbidden');
    const raw = new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(`photomark-jmd-hamoa:${identity.uid}`)));
    raw[6] = (raw[6] & 15) | 64; raw[8] = (raw[8] & 63) | 128;
    const hex = Array.from(raw.slice(0, 16), byte => byte.toString(16).padStart(2, '0')).join('');
    const id = `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20)}`;
    return this.transaction(async tx => {
      const indexes = await tx.userOrganizations(identity.uid);
      if (!Array.isArray(indexes) || indexes.length > 500) throw new Error('invalid-index');
      for (const existingId of indexes) {
        const org = await tx.organization(existingId);
        const member = await tx.membership(existingId, identity.uid);
        if (org?.ownerId === identity.uid && org.name?.trim().toLowerCase() === 'jmd hamoa' && member?.active === true && member.role === 'owner') return { organizationId: existingId };
      }
      const reserved = await tx.organization(id);
      if (reserved) {
        const member = await tx.membership(id, identity.uid);
        if (reserved.ownerId === identity.uid && member?.active === true && member.role === 'owner') return { organizationId: id };
        throw new Error('organization-conflict');
      }
      await tx.initializeOrganization({ id, ownerId: identity.uid, name: 'JMD Hamoa', contactEmail: identity.email.trim().toLowerCase() },
        identity.email.trim().toLowerCase(), identity.displayName);
      return { organizationId: id };
    });
  }

  async readOrganization(token, organizationId) {
    const identity = await this.verifyToken(token);
    if (!identity?.uid || typeof organizationId !== 'string' || !organizationId) throw new Error('invalid-request');
    return this.transaction(async tx => {
      const org = await tx.organization(organizationId);
      const member = await tx.membership(organizationId, identity.uid);
      if (!mayReadPublishedProfile(identity, org, member)) throw new Error('forbidden');
      return { id: org.id, name: org.name, photoAssetId: org.photoAssetId ?? '',
        ...(mayManage(identity, org, member) ? { contactEmail: org.contactEmail } : {}) };
    });
  }

  async myOrganizations(token) {
    const identity = await this.verifyToken(token);
    if (!identity?.uid) throw new Error('invalid-request');
    return this.transaction(async tx => {
      const indexes = await tx.userOrganizations(identity.uid);
      if (!Array.isArray(indexes) || indexes.length > 500 || new Set(indexes).size !== indexes.length) throw new Error('invalid-index');
      const organizations = [];
      for (const id of indexes) {
        const org = await tx.organization(id);
        const member = await tx.membership(id, identity.uid);
        if (org?.id === id && mayReadPublishedProfile(identity, org, member)) {
          const latest = await tx.latestProfile(id);
          const storageProvider = org.storageProvider ?? 'oneDrive';
          let captureReady = false, storageIdentity = null, ownerArchiveReady = false;
          if (identity.emailVerified === true && (storageProvider === 'googleDrive' || member.role === 'owner')) {
            try {
              const destination = await googleCaptureDestination(tx, identity, id);
              if (member.role === 'owner') ownerArchiveReady = !!await this.reviewedOwnerReadScope(destination, latest, identity, id);
              if (storageProvider === 'googleDrive') {
                captureReady = true;
                storageIdentity = await storageFingerprint('googleDrive', destination.storage.providerAccountId, identity.uid);
              }
            } catch (error) {
              if (!['forbidden', 'storage-unavailable'].includes(error?.message)) throw error;
            }
          }
          if (storageProvider === 'oneDrive') {
            captureReady = member.storageStatus === 'granted' && typeof member.oneDriveFolderId === 'string' && !!member.oneDriveFolderId &&
              typeof member.oneDriveParentId === 'string' && !!member.oneDriveParentId &&
              typeof member.oneDriveMemberIdentityId === 'string' && !!member.oneDriveMemberIdentityId;
            const storage = captureReady && identity.emailVerified === true ? await tx.oneDriveCredential(id) : null;
            storageIdentity = storage?.driveId ? await storageFingerprint('oneDrive', storage.driveId, identity.uid) : null;
          }
          organizations.push({ id, name: org.name, role: member.role, photoAssetId: org.photoAssetId ?? '', captureReady, profileReady: !!latest, storageProvider,
            ...(ownerArchiveReady ? { ownerArchiveReady } : {}),
            ...(storageIdentity ? { storageIdentity } : {}) });
        }
      }
      return { organizations };
    });
  }

  async listCaptures(token, organizationId, cursor = '') {
    const identity = await this.verifyToken(token);
    if (!identity?.uid || identity.emailVerified !== true || typeof organizationId !== 'string' || !organizationId ||
        typeof cursor !== 'string' || (cursor && !/^[A-Za-z0-9_-]{1,128}$/.test(cursor))) throw new Error('invalid-request');
    return this.transaction(async tx => {
      const org = await tx.organization(organizationId);
      const member = await tx.membership(organizationId, identity.uid);
      if (!mayReadPublishedProfile(identity, org, member)) throw new Error('forbidden');
      const records = await tx.verifiedCapturesPage(organizationId, cursor, 200);
      if (!Array.isArray(records) || records.length > 200 || records.some(record => record.organizationId !== organizationId ||
          record.state !== 'verified' || typeof record.recordId !== 'string' || !record.recordId)) throw new Error('invalid-read');
      // Video is delivered to the author's configured folder but is not a
      // photo/RDO entry. Existing clients can continue to decode only JPEGs.
      const visible = records.filter(record => record.variant === 'stamped' && !/-stamped\.mov$/i.test(record.filename ?? '') && mayAccessPhoto(identity, org, member, record, 'view'));
      const scoped = visible.filter(record => record.authorId === identity.uid && /^[a-f0-9]{64}$/.test(record.storageIdentity ?? '') && record.remoteItemId);
      const google = scoped.some(record => record.provider === 'google-drive') ? await tx.googleDriveCredential(organizationId) : null;
      const oneDrive = scoped.some(record => record.provider == null) ? await tx.oneDriveCredential(organizationId) : null;
      const googleIdentity = google?.providerAccountId && google?.ownerPermissionId
        ? await storageFingerprint('googleDrive', google.providerAccountId, identity.uid) : null;
      const oneDriveIdentity = oneDrive?.driveId && oneDrive?.providerAccountId
        ? await storageFingerprint('oneDrive', oneDrive.driveId, identity.uid) : null;
      const photos = visible.map(record => {
        const { captureId, authorId, filename, createdAt, byteCount, sha256 } = record;
        const own = authorId === identity.uid;
        const googleMatch = own && record.provider === 'google-drive' && record.remoteItemId && record.googleMarker &&
          record.ownerProviderId === google?.providerAccountId && record.ownerPermissionId === google?.ownerPermissionId &&
          !!googleIdentity && record.storageIdentity === googleIdentity;
        const oneDriveMatch = own && record.provider == null && record.remoteItemId &&
          record.ownerProviderId === oneDrive?.providerAccountId && record.driveId === oneDrive?.driveId &&
          !!oneDriveIdentity && record.storageIdentity === oneDriveIdentity;
        return { captureId, authorId, filename, createdAt, byteCount,
          ...(own && /^[a-f0-9]{64}$/.test(sha256 ?? '') ? { sha256 } : {}),
          ...(googleMatch ? { storageProvider: 'googleDrive', storageIdentity: googleIdentity } : {}),
          ...(oneDriveMatch ? { storageProvider: 'oneDrive', storageIdentity: oneDriveIdentity } : {}) };
      });
      return { photos, nextCursor: records.length === 200 ? records[records.length - 1].recordId : '' };
    });
  }

  async readCapture(token, organizationId, captureId, thumbnail, variant = 'stamped', expectedSha256 = null) {
    const identity = await this.verifyToken(token);
    if (!identity?.uid || identity.emailVerified !== true || typeof organizationId !== 'string' || !organizationId ||
        typeof captureId !== 'string' || !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(captureId) ||
        typeof thumbnail !== 'boolean' || !['stamped', 'original'].includes(variant) ||
        (variant === 'original' && thumbnail) ||
        (expectedSha256 !== null && (variant !== 'stamped' || !/^[a-f0-9]{64}$/.test(expectedSha256)))) throw new Error('invalid-request');
    const recordId = `${captureId.toLowerCase()}-${variant}`;
    const context = async tx => {
      const org = await tx.organization(organizationId), member = await tx.membership(organizationId, identity.uid);
      const capture = await tx.capture(organizationId, recordId);
      const google = capture?.provider === 'google-drive';
      const storage = google ? await tx.googleDriveCredential(organizationId) : await tx.oneDriveCredential(organizationId);
      // A raw original is retrievable only by its author, even when an owner
      // or administrator can view the organization's stamped copy.
      if (!mayAccessPhoto(identity, org, member, capture, 'view') || /-(?:stamped|original)\.mov$/i.test(capture?.filename ?? '') ||
          ((variant === 'original' || expectedSha256 !== null) && capture.authorId !== identity.uid) ||
          (expectedSha256 !== null && capture.sha256 !== expectedSha256) ||
          capture.state !== 'verified' || capture.variant !== variant ||
          capture.recordId !== recordId || typeof capture.captureId !== 'string' || capture.captureId.toLowerCase() !== captureId.toLowerCase() || !capture.remoteItemId ||
          capture.ownerProviderId !== storage?.providerAccountId ||
          (google ? capture.ownerPermissionId !== storage?.ownerPermissionId || !capture.googleMarker : capture.driveId !== storage?.driveId)) throw new Error('forbidden');
      return { org, capture, storage, google };
    };
    const original = await this.transaction(context);
    const reader = original.google ? this.openGoogleCapture : this.openCapture;
    if (typeof reader !== 'function') throw new Error('storage-unavailable');
    const body = await reader({ organizationId, ...original, thumbnail });
    if (!(body instanceof ReadableStream)) throw new Error('storage-unavailable');
    try {
      const current = await this.transaction(context);
      if (current.capture.remoteItemId !== original.capture.remoteItemId || current.capture.folderId !== original.capture.folderId ||
          current.capture.sha256 !== original.capture.sha256 || current.google !== original.google ||
          current.storage.providerAccountId !== original.storage.providerAccountId ||
          (current.google ? current.storage.ownerPermissionId !== original.storage.ownerPermissionId : current.storage.driveId !== original.storage.driveId))
        throw new Error('storage-configuration-changed');
    } catch (error) { try { await body.cancel(); } catch {} throw error; }
    return body;
  }

  async updateOrganization(token, organizationId, name, contactEmail, photoAssetId) {
    const identity = await this.verifyToken(token);
    const displayName = typeof name === 'string' ? name.trim() : '';
    const address = typeof contactEmail === 'string' ? contactEmail.trim().toLowerCase() : '';
    if (!identity?.uid || typeof organizationId !== 'string' || !organizationId || !displayName || displayName.length > 160 ||
        address.length > 254 || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(address) ||
        typeof photoAssetId !== 'string' || (photoAssetId && !/^[A-Za-z0-9_-]{1,128}$/.test(photoAssetId))) throw new Error('invalid-request');
    return this.transaction(async tx => {
      const org = await tx.organization(organizationId);
      const member = await tx.membership(organizationId, identity.uid);
      if (!mayManage(identity, org, member)) throw new Error('forbidden');
      if (photoAssetId) {
        const photo = await tx.asset(organizationId, photoAssetId);
        if (!photo || photo.organizationId !== organizationId || photo.assetId !== photoAssetId) throw new Error('invalid-request');
      }
      await tx.updateOrganization(organizationId, { name: displayName, contactEmail: address, photoAssetId });
      return { id: organizationId, name: displayName, contactEmail: address, photoAssetId };
    });
  }

  async invite(token, organizationId, email) {
    const identity = await this.verifyToken(token);
    const address = typeof email === 'string' ? email.trim().toLowerCase() : '';
    if (!identity?.uid || typeof organizationId !== 'string' || !organizationId ||
        address.length > 254 || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(address)) throw new Error('invalid-request');
    const id = this.newId();
    if (typeof id !== 'string' || !id) throw new Error('invalid-id');
    const loadInvitationContext = async tx => {
      const organization = await tx.organization(organizationId);
      const membership = await tx.membership(organizationId, identity.uid);
      const seats = await tx.occupiedSeats(organizationId);
      if (!mayInvite(identity, organization, membership, seats)) throw new Error('forbidden-or-full');
      const provider = organization.mailProvider ?? 'gmail';
      if (!['gmail', 'microsoft'].includes(provider)) throw new Error('mail-not-configured');
      const mail = provider === 'microsoft' ? await tx.microsoftMailCredential(organizationId) : await tx.googleMailCredential(organizationId);
      if (!mail || mail.email !== organization.contactEmail || typeof this.prepareMailDelivery !== 'function') throw new Error('mail-not-configured');
      return { organization, mail, provider };
    };
    const context = await this.transaction(loadInvitationContext);
    const prepared = await this.prepareMailDelivery({ organizationId, organization: context.organization, mail: context.mail, provider: context.provider });
    if (!prepared || typeof prepared.send !== 'function' || !prepared.record || prepared.record.version !== 1 ||
        typeof prepared.record.iv !== 'string' || !prepared.record.iv || typeof prepared.record.ciphertext !== 'string' || !prepared.record.ciphertext ||
        prepared.record.email !== context.organization.contactEmail || prepared.record.providerAccountId !== context.mail.providerAccountId ||
        Object.keys(prepared.record).sort().join(',') !== 'ciphertext,email,iv,providerAccountId,version') throw new Error('invalid-provider-credential');
    const receipt = await this.transaction(async tx => {
      const current = await loadInvitationContext(tx);
      if (current.provider !== context.provider || current.organization.ownerId !== context.organization.ownerId || current.organization.contactEmail !== context.organization.contactEmail ||
          current.mail.ciphertext !== context.mail.ciphertext || current.mail.iv !== context.mail.iv) throw new Error('mail-configuration-changed');
      const invitation = { id, organizationId, email: address, invitedBy: identity.uid, state: 'pending',
        expiresAt: this.clock() + 7 * 24 * 60 * 60 * 1000 };
      await tx.createInvitation(invitation);
      if (context.provider === 'microsoft') await tx.setMicrosoftMailCredential(organizationId, prepared.record);
      else await tx.setGoogleMailCredential(organizationId, prepared.record);
      return { id, expiresAt: invitation.expiresAt };
    });
    await prepared.send({ recipientEmail: address, organizationName: context.organization.name, organizationId, invitationId: id });
    return receipt;
  }

  async listMembers(token, organizationId) {
    const identity = await this.verifyToken(token);
    if (!identity?.uid || typeof organizationId !== 'string' || !organizationId) throw new Error('invalid-request');
    return this.transaction(async tx => {
      const organization = await tx.organization(organizationId);
      const membership = await tx.membership(organizationId, identity.uid);
      if (!mayManage(identity, organization, membership)) throw new Error('forbidden');
      const members = await tx.activeMembers(organizationId);
      if (!Array.isArray(members) || members.length > 500 || members.some(member =>
        member.organizationId !== organizationId || typeof member.userId !== 'string' ||
        !member.userId || (member.active !== true && !(member.active === false && member.revocationState === 'pending')) ||
        !['owner', 'administrator', 'member'].includes(member.role)) || new Set(members.map(member => member.userId)).size !== members.length) {
        throw new Error('invalid-members');
      }
      return { members: members.map(({ userId, role, email, displayName, revocationState }) => ({ userId, role,
        ...(typeof email === 'string' ? { email } : {}), ...(typeof displayName === 'string' ? { displayName } : {}),
        ...(revocationState === 'pending' ? { revocationPending: true } : {}) })) };
    });
  }

  async removeMember(token, organizationId, targetId) {
    const identity = await this.verifyToken(token);
    if (!identity?.uid || typeof organizationId !== 'string' || !organizationId ||
        typeof targetId !== 'string' || !targetId || targetId === identity.uid) throw new Error('invalid-request');
    const marker = this.newId();
    if (typeof marker !== 'string' || !marker) throw new Error('invalid-id');
    const authorize = async tx => {
      const org = await tx.organization(organizationId);
      const actor = await tx.membership(organizationId, identity.uid);
      const target = await tx.membership(organizationId, targetId);
      const googleStorage = await tx.googleMemberStorage(organizationId, targetId);
      const googleCredential = googleStorage ? await tx.googleDriveCredential(organizationId) : null;
      if (!mayManage(identity, org, actor) || !target || target.organizationId !== organizationId ||
          target.userId !== targetId || target.role === 'owner' || !['member', 'administrator'].includes(target.role) ||
          (target.role === 'administrator' && actor.role !== 'owner')) throw new Error('forbidden');
      return { org, target, googleStorage, googleCredential };
    };
    const started = await this.transaction(async tx => {
      const { org, target, googleStorage, googleCredential } = await authorize(tx);
      if (target.active === false && target.revocationState === 'complete') return { complete: true };
      if (target.active === false && target.revocationState === 'pending' && target.revocationId) return { org, target, googleStorage, googleCredential };
      if (target.active !== true) throw new Error('forbidden');
      await tx.beginMemberRevocation(organizationId, targetId, marker);
      return { org, target: { ...target, active: false, revocationState: 'pending', revocationId: marker }, googleStorage, googleCredential };
    });
    if (started.complete) return { complete: true };
    if (started.target.storageStatus === 'provisioning' && started.target.oneDriveGrantLeaseExpiresAt > this.clock()) return { complete: false };
    if (started.target.storageStatus !== 'not-started') {
      if (started.target.storageStatus === 'provisioning' && !started.target.oneDriveFolderId) {
        // A folder cannot be shared before its ID is committed; the provisioning
        // transaction rechecks active membership before that point.
      } else {
      if (typeof this.revokeMemberStorage !== 'function') return { complete: false };
      try {
        if (await this.revokeMemberStorage({ organizationId, organization: started.org, member: started.target }) !== true) return { complete: false };
      } catch { return { complete: false }; }
      }
    }
    let googleResult;
    const google = started.googleStorage;
    if (google && google.status !== 'revoked') {
      if (!['provisioning', 'granted'].includes(google.status)) return { complete: false };
      if (google.status === 'provisioning' && (!Number.isSafeInteger(google.leaseExpiresAt) || google.leaseExpiresAt > this.clock())) return { complete: false };
      if (!google.folderId && google.status !== 'provisioning') return { complete: false };
      if (google.folderId) {
        if (typeof this.revokeGoogleMemberStorage !== 'function' || !started.googleCredential) return { complete: false };
        try {
          googleResult = await this.revokeGoogleMemberStorage({ organizationId, organization: started.org,
            memberStorage: google, storage: started.googleCredential });
          if (!googleResult || googleResult.revoked !== true || !googleResult.ownerCredential ||
              googleResult.ownerCredential.version !== 1 || !googleResult.ownerCredential.iv || !googleResult.ownerCredential.ciphertext ||
              googleResult.ownerCredential.providerAccountId !== google.ownerAccountId ||
              googleResult.ownerCredential.ownerPermissionId !== google.ownerPermissionId ||
              Object.keys(googleResult.ownerCredential).sort().join(',') !== 'ciphertext,iv,ownerPermissionId,providerAccountId,version') return { complete: false };
        } catch { return { complete: false }; }
      }
    }
    return this.transaction(async tx => {
      const { target, googleStorage, googleCredential } = await authorize(tx);
      if (target.active === false && target.revocationState === 'complete') return { complete: true };
      if (target.active !== false || target.revocationState !== 'pending' || target.revocationId !== started.target.revocationId ||
          target.storageStatus !== started.target.storageStatus) throw new Error('revocation-conflict');
      if ((googleStorage?.status ?? null) !== (google?.status ?? null) || (googleStorage?.folderId ?? null) !== (google?.folderId ?? null) ||
          (googleStorage?.leaseId ?? null) !== (google?.leaseId ?? null) || (googleStorage?.leaseExpiresAt ?? null) !== (google?.leaseExpiresAt ?? null) ||
          (googleStorage?.memberPermissionId ?? null) !== (google?.memberPermissionId ?? null) ||
          (googleStorage?.ownerAccountId ?? null) !== (google?.ownerAccountId ?? null) ||
          (googleStorage?.ownerPermissionId ?? null) !== (google?.ownerPermissionId ?? null) ||
          (googleStorage?.parentId ?? null) !== (google?.parentId ?? null)) throw new Error('revocation-conflict');
      if (googleResult && (googleCredential?.providerAccountId !== google.ownerAccountId ||
          googleCredential?.ownerPermissionId !== google.ownerPermissionId)) throw new Error('revocation-conflict');
      const seats = await tx.occupiedSeats(organizationId);
      if (!Number.isInteger(seats) || seats < 2) throw new Error('invalid-seat-counter');
      if (google && google.status !== 'revoked') {
        if (googleResult && googleCredential?.providerAccountId === google.ownerAccountId && googleCredential?.ownerPermissionId === google.ownerPermissionId &&
            googleCredential.ciphertext === started.googleCredential.ciphertext && googleCredential.iv === started.googleCredential.iv)
          await tx.setGoogleDriveCredential(organizationId, googleResult.ownerCredential);
        await tx.setGoogleMemberStorage(organizationId, targetId, { ...google, status: 'revoked', leaseId: '', leaseExpiresAt: 0 });
      }
      await tx.completeMemberRevocation(organizationId, targetId);
      return { complete: true };
    });
  }

  async connectGoogleDrive(token, organizationId, refreshToken) {
    const identity = await this.verifyToken(token);
    if (!identity?.uid || typeof organizationId !== 'string' || !organizationId || typeof refreshToken !== 'string' ||
        !refreshToken || refreshToken.length > 16384 || typeof this.prepareGoogleDrive !== 'function') throw new Error('invalid-request');
    const verifyOwner = async tx => {
      const org = await tx.organization(organizationId);
      const member = await tx.membership(organizationId, identity.uid);
      if (!mayManage(identity, org, member) || member.role !== 'owner' || org.ownerId !== identity.uid) throw new Error('forbidden');
    };
    await this.transaction(verifyOwner);
    const record = await this.prepareGoogleDrive({ organizationId, ownerId: identity.uid, refreshToken });
    if (!record || record.version !== 1 || typeof record.iv !== 'string' || !record.iv ||
        typeof record.ciphertext !== 'string' || !record.ciphertext || typeof record.providerAccountId !== 'string' ||
        !record.providerAccountId || typeof record.ownerPermissionId !== 'string' || !record.ownerPermissionId ||
        Object.keys(record).sort().join(',') !== 'ciphertext,iv,ownerPermissionId,providerAccountId,version') throw new Error('invalid-provider-credential');
    return this.transaction(async tx => {
      await verifyOwner(tx);
      const existing = await tx.googleDriveCredential(organizationId);
      if (existing && (existing.providerAccountId !== record.providerAccountId || existing.ownerPermissionId !== record.ownerPermissionId)) throw new Error('storage-account-change-requires-migration');
      await tx.setGoogleDriveCredential(organizationId, record);
      return { connected: true };
    });
  }

  /** Prepare only the owner's private Google hierarchy; activation and member
   * access are separate operations and must not change existing OneDrive state. */
  async provisionGoogleOwnerHierarchy(token, organizationId) {
    const identity = await this.verifyToken(token);
    if (!identity?.uid || identity.emailVerified !== true || typeof organizationId !== 'string' || !organizationId ||
        typeof this.prepareGoogleOwnerHierarchy !== 'function') throw new Error('invalid-request');
    const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
    const proposals = Array.from({ length: 5 }, () => this.newId());
    if (proposals.some(value => typeof value !== 'string' || !uuid.test(value)) ||
        new Set(proposals.map(value => value.toLowerCase())).size !== proposals.length) throw new Error('invalid-id');
    const getContext = async tx => {
      const org = await tx.organization(organizationId);
      const member = await tx.membership(organizationId, identity.uid);
      const storage = await tx.googleDriveCredential(organizationId);
      const hierarchy = await tx.googleDriveHierarchy(organizationId);
      if (!mayManage(identity, org, member) || member.role !== 'owner' || org.ownerId !== identity.uid) throw new Error('forbidden');
      if (!storage?.providerAccountId || !storage?.ownerPermissionId) throw new Error('storage-unavailable');
      return { org, member, storage, hierarchy };
    };
    const context = await this.transaction(async tx => {
      const current = await getContext(tx);
      const saved = current.hierarchy;
      if (saved && (saved.providerAccountId !== current.storage.providerAccountId ||
          saved.ownerPermissionId !== current.storage.ownerPermissionId || saved.ownerId !== identity.uid)) throw new Error('storage-configuration-changed');
      if (saved?.status === 'ready') {
        validateGoogleHierarchyIDs(saved);
        return { ready: true };
      }
      if (saved && saved.status !== 'provisioning') throw new Error('invalid-storage-configuration');
      if (saved?.leaseExpiresAt > this.clock()) return { pending: true };
      const name = saved?.organizationMarker ? saved.name : current.org.name;
      if (typeof name !== 'string' || !name.trim() || name.length > 200 || /[\x00-\x1f\x7f/\\]/.test(name)) throw new Error('invalid-storage-configuration');
      const markers = [saved?.imagesMarker ?? proposals[0], saved?.photomarkMarker ?? proposals[1],
        saved?.organizationMarker ? saved.memberMarker : proposals[2], saved?.organizationMarker ?? proposals[3]];
      if (markers.some(value => typeof value !== 'string' || !uuid.test(value)) ||
          new Set(markers.map(value => value.toLowerCase())).size !== markers.length) throw new Error('invalid-storage-configuration');
      const leaseExpiresAt = this.clock() + 600000;
      const next = { status: 'provisioning', ownerId: identity.uid, providerAccountId: current.storage.providerAccountId,
        ownerPermissionId: current.storage.ownerPermissionId, name, imagesMarker: markers[0], photomarkMarker: markers[1],
        memberMarker: markers[2], organizationMarker: markers[3], leaseId: proposals[4], leaseExpiresAt };
      await tx.setGoogleDriveHierarchy(organizationId, next);
      return { ...current, hierarchy: next };
    });
    if (context.ready) return { ready: true };
    if (context.pending) return { ready: false };
    const result = await this.prepareGoogleOwnerHierarchy({ organizationId, ...context });
    const validId = value => typeof value === 'string' && /^[A-Za-z0-9_-]{1,256}$/.test(value);
    const keys = ['rootId', 'imagesId', 'photomarkId', 'parentId', 'folderId'];
    if (!result || !keys.every(key => validId(result[key])) || new Set(keys.map(key => result[key])).size !== keys.length ||
        result.providerAccountId !== context.storage.providerAccountId || result.ownerPermissionId !== context.storage.ownerPermissionId ||
        !result.ownerCredential || result.ownerCredential.version !== 1 || !result.ownerCredential.iv || !result.ownerCredential.ciphertext ||
        result.ownerCredential.providerAccountId !== context.storage.providerAccountId || result.ownerCredential.ownerPermissionId !== context.storage.ownerPermissionId ||
        Object.keys(result.ownerCredential).sort().join(',') !== 'ciphertext,iv,ownerPermissionId,providerAccountId,version') throw new Error('invalid-storage-configuration');
    return this.transaction(async tx => {
      const current = await getContext(tx);
      const h = current.hierarchy;
      if (!h || h.status !== 'provisioning' || h.leaseId !== context.hierarchy.leaseId || h.leaseExpiresAt <= this.clock() ||
          h.imagesMarker !== context.hierarchy.imagesMarker || h.photomarkMarker !== context.hierarchy.photomarkMarker ||
          h.memberMarker !== context.hierarchy.memberMarker || h.organizationMarker !== context.hierarchy.organizationMarker || h.name !== context.hierarchy.name ||
          current.storage.providerAccountId !== context.storage.providerAccountId ||
          current.storage.ownerPermissionId !== context.storage.ownerPermissionId) throw new Error('storage-configuration-changed');
      if (current.storage.ciphertext === context.storage.ciphertext && current.storage.iv === context.storage.iv)
        await tx.setGoogleDriveCredential(organizationId, result.ownerCredential);
      await tx.setGoogleDriveHierarchy(organizationId, { ...h, status: 'ready', leaseId: '', leaseExpiresAt: 0,
        rootId: result.rootId, imagesId: result.imagesId, photomarkId: result.photomarkId, parentId: result.parentId, folderId: result.folderId });
      return { ready: true };
    });
  }

  async selectOrganizationStorage(token, organizationId, provider) {
    const identity = await this.verifyToken(token);
    if (!identity?.uid || identity.emailVerified !== true || typeof organizationId !== 'string' || !organizationId ||
        !['oneDrive', 'googleDrive'].includes(provider)) throw new Error('invalid-request');
    return this.transaction(async tx => {
      if (provider === 'googleDrive') {
        const destination = await googleOwnerStorageContext(tx, identity, organizationId);
        if (!destination.folderId) throw new Error('storage-unavailable');
        // An owner reconnect is not a provider change. Avoid upgrading a read
        // lock to a write lock while the gallery is authorizing the same folder.
        if (destination.org.storageProvider === provider) return { storageProvider: provider };
      } else {
        const org = await tx.organization(organizationId);
        const member = await tx.membership(organizationId, identity.uid);
        if (!mayManage(identity, org, member) || member.role !== 'owner' || org.ownerId !== identity.uid) throw new Error('forbidden');
        const storage = await tx.oneDriveCredential(organizationId);
        if (!storage?.providerAccountId || !storage?.driveId || member.storageStatus !== 'granted' ||
            !member.oneDriveFolderId || !member.oneDriveParentId || !member.oneDriveMemberIdentityId) throw new Error('storage-unavailable');
      }
      await tx.updateOrganization(organizationId, { storageProvider: provider });
      return { storageProvider: provider };
    });
  }

  async connectOneDrive(token, organizationId, refreshToken) {
    const identity = await this.verifyToken(token);
    if (!identity?.uid || typeof organizationId !== 'string' || !organizationId ||
        typeof refreshToken !== 'string' || !refreshToken || refreshToken.length > 16384 ||
        typeof this.prepareOneDrive !== 'function') throw new Error('invalid-request');
    const verifyOwner = async tx => {
      const org = await tx.organization(organizationId);
      const member = await tx.membership(organizationId, identity.uid);
      if (!mayManage(identity, org, member) || member.role !== 'owner') throw new Error('forbidden');
    };
    await this.transaction(verifyOwner);
    const record = await this.prepareOneDrive({ organizationId, ownerId: identity.uid, refreshToken });
    if (!record || record.version !== 1 || typeof record.iv !== 'string' || typeof record.ciphertext !== 'string' ||
        typeof record.driveId !== 'string' || typeof record.providerAccountId !== 'string' ||
        Object.keys(record).sort().join(',') !== 'ciphertext,driveId,iv,providerAccountId,version') throw new Error('invalid-provider-credential');
    return this.transaction(async tx => {
      await verifyOwner(tx);
      const existing = await tx.oneDriveCredential(organizationId);
      if (existing && (existing.providerAccountId !== record.providerAccountId || existing.driveId !== record.driveId)) {
        throw new Error('storage-account-change-requires-migration');
      }
      await tx.setOneDriveCredential(organizationId, record);
      return { connected: true };
    });
  }

  async provisionOwnerFolder(token, organizationId) {
    const identity = await this.verifyToken(token);
    if (!identity?.uid || identity.emailVerified !== true || typeof organizationId !== 'string' || !organizationId ||
        typeof this.prepareOwnerFolder !== 'function') throw new Error('invalid-request');
    const proposedMarker = this.newId();
    if (typeof proposedMarker !== 'string' || !/^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(proposedMarker)) throw new Error('invalid-id');
    const getContext = async tx => {
      const org = await tx.organization(organizationId);
      const member = await tx.membership(organizationId, identity.uid);
      const storage = await tx.oneDriveCredential(organizationId);
      if (!mayManage(identity, org, member) || member.role !== 'owner' || org.ownerId !== identity.uid) throw new Error('forbidden');
      if (!storage?.providerAccountId || !storage?.driveId) throw new Error('storage-unavailable');
      return { org, member, storage };
    };
    const context = await this.transaction(async tx => {
      const current = await getContext(tx);
      if (current.member.storageStatus === 'granted') return { ready: true };
      if (!['not-started', 'provisioning'].includes(current.member.storageStatus)) throw new Error('storage-unavailable');
      const marker = current.member.storageStatus === 'provisioning' ? current.member.oneDriveCreationMarker : proposedMarker;
      if (typeof marker !== 'string' || !/^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(marker)) throw new Error('invalid-storage-configuration');
      const email = current.member.storageStatus === 'provisioning' ? current.member.oneDriveProvisionEmail : current.member.email;
      const name = current.member.storageStatus === 'provisioning' ? current.member.oneDriveProvisionName :
        (typeof current.member.displayName === 'string' && current.member.displayName.trim() ? current.member.displayName : email?.split('@')[0]);
      if (typeof email !== 'string' || !email || typeof name !== 'string' || !name) throw new Error('invalid-storage-configuration');
      if (current.member.storageStatus === 'not-started') await tx.setOwnerFolderProvisioning(organizationId, identity.uid, marker, name, email);
      return { ...current, marker, name, email };
    });
    if (context.ready) return { ready: true };
    const result = await this.prepareOwnerFolder({ organizationId, identity, ...context });
    if (!result || typeof result.folderId !== 'string' || !result.folderId || typeof result.parentId !== 'string' || !result.parentId ||
        result.memberIdentityId !== context.storage.providerAccountId || result.driveId !== context.storage.driveId ||
        !result.ownerCredential || result.ownerCredential.version !== 1 || !result.ownerCredential.iv || !result.ownerCredential.ciphertext ||
        result.ownerCredential.providerAccountId !== context.storage.providerAccountId || result.ownerCredential.driveId !== context.storage.driveId) throw new Error('invalid-storage-configuration');
    return this.transaction(async tx => {
      const current = await getContext(tx);
      if (current.member.storageStatus === 'granted') {
        if (current.member.oneDriveFolderId !== result.folderId || current.member.oneDriveParentId !== result.parentId ||
            current.member.oneDriveMemberIdentityId !== result.memberIdentityId) throw new Error('storage-configuration-changed');
        return { ready: true };
      }
      if (current.member.storageStatus !== 'provisioning' || current.member.oneDriveCreationMarker !== context.marker ||
          current.member.oneDriveProvisionName !== context.name || current.member.oneDriveProvisionEmail !== context.email ||
          current.storage.providerAccountId !== context.storage.providerAccountId || current.storage.driveId !== context.storage.driveId) throw new Error('storage-configuration-changed');
      if (current.storage.ciphertext === context.storage.ciphertext && current.storage.iv === context.storage.iv) await tx.setOneDriveCredential(organizationId, result.ownerCredential);
      await tx.setOwnerFolderReady(organizationId, identity.uid, result);
      return { ready: true };
    });
  }

  async bindGoogleDriveMember(token, organizationId, providerToken) {
    const identity = await this.verifyToken(token);
    if (!identity?.uid || identity.emailVerified !== true || typeof organizationId !== 'string' || !organizationId ||
        typeof providerToken !== 'string' || !providerToken || providerToken.length > 16384 ||
        typeof this.verifyGoogleDriveMember !== 'function') throw new Error('invalid-request');
    const check = async tx => {
      const org = await tx.organization(organizationId);
      const member = await tx.membership(organizationId, identity.uid);
      if (!mayReadPublishedProfile(identity, org, member) || member.role !== 'member') throw new Error('forbidden');
      return member;
    };
    await this.transaction(check);
    const provider = await this.verifyGoogleDriveMember(providerToken);
    if (!provider || typeof provider.providerAccountId !== 'string' || !provider.providerAccountId ||
        typeof provider.permissionId !== 'string' || !provider.permissionId || typeof provider.email !== 'string' || !provider.email) throw new Error('provider-identity-mismatch');
    const digest = new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(`google-drive:${provider.providerAccountId}`)));
    const bindingKey = Array.from(digest, byte => byte.toString(16).padStart(2, '0')).join('');
    return this.transaction(async tx => {
      const member = await check(tx);
      const binding = await tx.providerBinding(organizationId, bindingKey);
      if (binding && binding.userId !== identity.uid) throw new Error('provider-account-already-linked');
      if (member.googleDrivePendingIdentityId && (member.googleDrivePendingIdentityId !== provider.providerAccountId ||
          member.googleDrivePendingPermissionId !== provider.permissionId || member.googleDrivePendingEmail !== provider.email)) throw new Error('storage-account-change-requires-migration');
      await tx.setGoogleDriveMemberIdentity(organizationId, identity.uid, provider.providerAccountId, provider.permissionId, provider.email);
      if (!binding) await tx.setProviderBinding(organizationId, bindingKey, identity.uid);
      return { linked: true };
    });
  }

  /** Internal until revocation and upload support for Google are wired. */
  async provisionGoogleMemberStorage(token, organizationId, providerToken) {
    const identity = await this.verifyToken(token);
    if (!identity?.uid || identity.emailVerified !== true || typeof organizationId !== 'string' || !organizationId ||
        typeof providerToken !== 'string' || !providerToken || providerToken.length > 16384 ||
        typeof this.verifyGoogleDriveMember !== 'function' || typeof this.prepareGoogleMemberStorage !== 'function' ||
        typeof this.grantGoogleMemberStorage !== 'function') throw new Error('invalid-request');
    const provider = await this.verifyGoogleDriveMember(providerToken);
    if (!provider?.providerAccountId || !provider?.permissionId || !provider?.email) throw new Error('provider-identity-mismatch');
    const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
    const proposedMarker = this.newId(), leaseId = this.newId();
    if (!uuid.test(proposedMarker) || !uuid.test(leaseId) || proposedMarker.toLowerCase() === leaseId.toLowerCase()) throw new Error('invalid-id');
    const getContext = async tx => {
      const org = await tx.organization(organizationId);
      const member = await tx.membership(organizationId, identity.uid);
      const storage = await tx.googleDriveCredential(organizationId);
      const hierarchy = await tx.googleDriveHierarchy(organizationId);
      const memberStorage = await tx.googleMemberStorage(organizationId, identity.uid);
      if (!mayReadPublishedProfile(identity, org, member) || member.role !== 'member') throw new Error('forbidden');
      if (!storage?.providerAccountId || !storage?.ownerPermissionId || hierarchy?.status !== 'ready' ||
          hierarchy.providerAccountId !== storage.providerAccountId || hierarchy.ownerPermissionId !== storage.ownerPermissionId ||
          typeof hierarchy.parentId !== 'string' || !hierarchy.parentId || typeof hierarchy.imagesId !== 'string' || !hierarchy.imagesId)
        throw new Error('storage-unavailable');
      if (member.googleDrivePendingIdentityId !== provider.providerAccountId || member.googleDrivePendingPermissionId !== provider.permissionId ||
          member.googleDrivePendingEmail !== provider.email || provider.providerAccountId === storage.providerAccountId ||
          provider.permissionId === storage.ownerPermissionId) throw new Error('provider-identity-mismatch');
      return { org, member, storage, hierarchy, memberStorage };
    };
    const acquired = await this.transaction(async tx => {
      const current = await getContext(tx), saved = current.memberStorage;
      if (saved && (saved.providerAccountId !== provider.providerAccountId || saved.memberPermissionId !== provider.permissionId ||
          saved.ownerAccountId !== current.storage.providerAccountId || saved.ownerPermissionId !== current.storage.ownerPermissionId ||
          saved.parentId !== current.hierarchy.parentId || saved.email !== provider.email))
        throw new Error('storage-configuration-changed');
      if (saved?.status === 'granted') {
        if (typeof saved.folderId !== 'string' || !/^[A-Za-z0-9_-]{1,256}$/.test(saved.folderId)) throw new Error('invalid-storage-configuration');
        return { ready: true };
      }
      if (saved && saved.status !== 'provisioning') throw new Error('invalid-storage-configuration');
      if (saved?.leaseExpiresAt > this.clock()) return { pending: true };
      const name = saved?.name ?? (current.hierarchy.photomarkId ? provider.email : `${current.member.displayName?.trim() || provider.email.split('@')[0]} (${provider.email})`);
      const marker = saved?.marker ?? proposedMarker;
      if (typeof name !== 'string' || !name.trim() || name.length > 200 || /[\x00-\x1f\x7f/\\]/.test(name) || !uuid.test(marker))
        throw new Error('invalid-storage-configuration');
      const next = { status: 'provisioning', providerAccountId: provider.providerAccountId, memberPermissionId: provider.permissionId,
        ownerAccountId: current.storage.providerAccountId, ownerPermissionId: current.storage.ownerPermissionId, email: provider.email, parentId: current.hierarchy.parentId,
        name, marker, leaseId, leaseExpiresAt: this.clock() + 600000, ...(saved?.folderId ? { folderId: saved.folderId } : {}) };
      await tx.setGoogleMemberStorage(organizationId, identity.uid, next);
      return { ...current, memberStorage: next };
    });
    if (acquired.ready) return { ready: true };
    if (acquired.pending) return { ready: false };
    const prepared = await this.prepareGoogleMemberStorage({ organizationId, identity, ...acquired, provider });
    if (!prepared || typeof prepared.folderId !== 'string' || !/^[A-Za-z0-9_-]{1,256}$/.test(prepared.folderId) ||
        typeof prepared.shared !== 'boolean' || prepared.providerAccountId !== acquired.storage.providerAccountId ||
        prepared.ownerPermissionId !== acquired.storage.ownerPermissionId ||
        !prepared.ownerCredential || prepared.ownerCredential.version !== 1 || !prepared.ownerCredential.iv || !prepared.ownerCredential.ciphertext ||
        prepared.ownerCredential.providerAccountId !== acquired.storage.providerAccountId || prepared.ownerCredential.ownerPermissionId !== acquired.storage.ownerPermissionId ||
        Object.keys(prepared.ownerCredential).sort().join(',') !== 'ciphertext,iv,ownerPermissionId,providerAccountId,version' ||
        (acquired.memberStorage.folderId && prepared.folderId !== acquired.memberStorage.folderId)) throw new Error('invalid-storage-configuration');
    const committed = await this.transaction(async tx => {
      const current = await getContext(tx), state = current.memberStorage;
      if (!state || state.status !== 'provisioning' || state.leaseId !== leaseId || state.leaseExpiresAt <= this.clock() ||
          state.marker !== acquired.memberStorage.marker || state.parentId !== acquired.hierarchy.parentId ||
          (state.folderId && state.folderId !== prepared.folderId)) throw new Error('storage-configuration-changed');
      if (current.storage.ciphertext === acquired.storage.ciphertext && current.storage.iv === acquired.storage.iv)
        await tx.setGoogleDriveCredential(organizationId, prepared.ownerCredential);
      await tx.setGoogleMemberStorage(organizationId, identity.uid, { ...state, folderId: prepared.folderId });
      return { ...current, memberStorage: { ...state, folderId: prepared.folderId } };
    });
    const verified = await this.verifyGoogleDriveMember(providerToken);
    if (verified?.providerAccountId !== provider.providerAccountId || verified?.permissionId !== provider.permissionId || verified?.email !== provider.email)
      throw new Error('provider-identity-mismatch');
    await this.transaction(async tx => {
      const current = await getContext(tx), state = current.memberStorage;
      if (!state || state.status !== 'provisioning' || state.leaseId !== leaseId || state.leaseExpiresAt <= this.clock() || state.folderId !== prepared.folderId)
        throw new Error('storage-configuration-changed');
    });
    if (await this.grantGoogleMemberStorage({ organizationId, identity, ...committed, provider, prepared }) !== true)
      throw new Error('storage-grant-unconfirmed');
    return this.transaction(async tx => {
      const current = await getContext(tx), state = current.memberStorage;
      if (!state || state.status !== 'provisioning' || state.leaseId !== leaseId || state.leaseExpiresAt <= this.clock() || state.folderId !== prepared.folderId)
        throw new Error('storage-configuration-changed');
      await tx.setGoogleMemberStorage(organizationId, identity.uid, { ...state, status: 'granted', leaseId: '', leaseExpiresAt: 0 });
      return { ready: true };
    });
  }

  async bindMicrosoftMember(token, organizationId, providerToken) {
    const identity = await this.verifyToken(token);
    if (!identity?.uid || identity.emailVerified !== true || typeof organizationId !== 'string' || !organizationId ||
        typeof providerToken !== 'string' || !providerToken || providerToken.length > 16384 ||
        typeof this.verifyMicrosoftMember !== 'function') throw new Error('invalid-request');
    const check = async tx => {
      const org = await tx.organization(organizationId);
      const member = await tx.membership(organizationId, identity.uid);
      if (!mayReadPublishedProfile(identity, org, member) || member.role !== 'member') throw new Error('forbidden');
      return member;
    };
    await this.transaction(check);
    const provider = await this.verifyMicrosoftMember(providerToken);
    if (!provider || typeof provider.providerAccountId !== 'string' || !provider.providerAccountId ||
        typeof provider.email !== 'string' || !provider.email) throw new Error('provider-identity-mismatch');
    const digest = new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(provider.providerAccountId)));
    const bindingKey = Array.from(digest, byte => byte.toString(16).padStart(2, '0')).join('');
    return this.transaction(async tx => {
      const member = await check(tx);
      const binding = await tx.providerBinding(organizationId, bindingKey);
      if (binding && binding.userId !== identity.uid) throw new Error('provider-account-already-linked');
      if (member.storageStatus === 'granted') {
        if (member.oneDriveMemberIdentityId !== provider.providerAccountId) throw new Error('storage-account-change-requires-migration');
        return { linked: true };
      }
      if (member.storageStatus === 'provisioning') {
        if (member.oneDrivePendingIdentityId !== provider.providerAccountId || member.oneDrivePendingEmail !== provider.email) throw new Error('storage-account-change-requires-migration');
        return { linked: true };
      }
      if (member.storageStatus !== 'not-started') throw new Error('storage-configuration-changed');
      if (member.oneDrivePendingIdentityId && (member.oneDrivePendingIdentityId !== provider.providerAccountId || member.oneDrivePendingEmail !== provider.email)) throw new Error('storage-account-change-requires-migration');
      await tx.setMemberProviderIdentity(organizationId, identity.uid, provider.providerAccountId, provider.email);
      if (!binding) await tx.setProviderBinding(organizationId, bindingKey, identity.uid);
      return { linked: true };
    });
  }

  async provisionMemberFolder(token, organizationId, providerToken) {
    const identity = await this.verifyToken(token);
    if (!identity?.uid || identity.emailVerified !== true || typeof organizationId !== 'string' || !organizationId ||
        typeof providerToken !== 'string' || !providerToken || providerToken.length > 16384 ||
        typeof this.verifyMicrosoftMember !== 'function' || typeof this.prepareMemberFolder !== 'function' ||
        typeof this.grantMemberFolder !== 'function') throw new Error('invalid-request');
    const provider = await this.verifyMicrosoftMember(providerToken);
    if (!provider?.providerAccountId || !provider?.email) throw new Error('provider-identity-mismatch');
    const proposedMarker = this.newId(), lease = this.newId();
    const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
    if (!uuid.test(proposedMarker) || !uuid.test(lease)) throw new Error('invalid-id');
    const getContext = async tx => {
      const org = await tx.organization(organizationId);
      const member = await tx.membership(organizationId, identity.uid);
      const storage = await tx.oneDriveCredential(organizationId);
      if (!mayReadPublishedProfile(identity, org, member) || member.role !== 'member') throw new Error('forbidden');
      if (!storage?.providerAccountId || !storage?.driveId) throw new Error('storage-unavailable');
      if (provider.providerAccountId === storage.providerAccountId) throw new Error('provider-identity-mismatch');
      if (member.oneDrivePendingIdentityId !== provider.providerAccountId || member.oneDrivePendingEmail !== provider.email) throw new Error('provider-identity-mismatch');
      return { org, member, storage };
    };
    const acquired = await this.transaction(async tx => {
      const context = await getContext(tx), m = context.member;
      if (m.storageStatus === 'granted') return { ready: true };
      if (!['not-started', 'provisioning'].includes(m.storageStatus)) throw new Error('storage-unavailable');
      if (m.storageStatus === 'provisioning' && (!Number.isSafeInteger(m.oneDriveGrantLeaseExpiresAt) || m.oneDriveGrantLeaseExpiresAt > this.clock())) throw new Error('storage-busy');
      const marker = m.storageStatus === 'provisioning' ? m.oneDriveCreationMarker : proposedMarker;
      const email = m.storageStatus === 'provisioning' ? m.oneDriveProvisionEmail : m.email;
      const name = m.storageStatus === 'provisioning' ? m.oneDriveProvisionName :
        (typeof m.displayName === 'string' && m.displayName.trim() ? m.displayName : email?.split('@')[0]);
      if (!uuid.test(marker) || typeof name !== 'string' || !name || typeof email !== 'string' || !email) throw new Error('invalid-storage-configuration');
      await tx.leaseMemberFolder(organizationId, identity.uid, marker, name, email, lease, this.clock() + 120000);
      return { ...context, marker, name, email };
    });
    if (acquired.ready) return { ready: true };
    const folder = await this.prepareMemberFolder({ organizationId, identity, ...acquired, provider, lease });
    if (!folder || typeof folder.folderId !== 'string' || !folder.folderId || typeof folder.parentId !== 'string' || !folder.parentId ||
        folder.memberIdentityId !== provider.providerAccountId || folder.driveId !== acquired.storage.driveId ||
        !folder.ownerCredential || folder.ownerCredential.version !== 1 || !folder.ownerCredential.iv || !folder.ownerCredential.ciphertext ||
        folder.ownerCredential.providerAccountId !== acquired.storage.providerAccountId || folder.ownerCredential.driveId !== acquired.storage.driveId) throw new Error('invalid-storage-configuration');
    const context = await this.transaction(async tx => {
      const current = await getContext(tx), m = current.member;
      if (m.storageStatus !== 'provisioning' || m.oneDriveGrantLease !== lease || m.oneDriveGrantLeaseExpiresAt <= this.clock() ||
          m.oneDriveCreationMarker !== acquired.marker || current.storage.driveId !== acquired.storage.driveId ||
          current.storage.providerAccountId !== acquired.storage.providerAccountId ||
          (m.oneDriveFolderId && (m.oneDriveFolderId !== folder.folderId || m.oneDriveParentId !== folder.parentId))) throw new Error('storage-configuration-changed');
      if (current.storage.ciphertext === acquired.storage.ciphertext && current.storage.iv === acquired.storage.iv) await tx.setOneDriveCredential(organizationId, folder.ownerCredential);
      await tx.setMemberFolderPendingGrant(organizationId, identity.uid, folder, this.clock() + 120000);
      return current;
    });
    const currentProvider = await this.verifyMicrosoftMember(providerToken);
    if (currentProvider?.providerAccountId !== provider.providerAccountId || currentProvider?.email !== provider.email) throw new Error('provider-identity-mismatch');
    await this.transaction(async tx => {
      const current = await getContext(tx);
      if (current.member.storageStatus !== 'provisioning' || current.member.oneDriveGrantLease !== lease ||
          current.member.oneDriveGrantLeaseExpiresAt <= this.clock() || current.member.oneDriveFolderId !== folder.folderId) throw new Error('storage-configuration-changed');
    });
    const granted = await this.grantMemberFolder({ organizationId, identity, ...context, provider, folder, lease });
    if (granted !== true) throw new Error('storage-grant-unconfirmed');
    return this.transaction(async tx => {
      const current = await getContext(tx), m = current.member;
      if (m.storageStatus !== 'provisioning' || m.oneDriveGrantLease !== lease || m.oneDriveGrantLeaseExpiresAt <= this.clock() ||
          m.oneDriveFolderId !== folder.folderId || m.oneDriveParentId !== folder.parentId || m.oneDriveMemberIdentityId !== provider.providerAccountId) throw new Error('storage-configuration-changed');
      await tx.setMemberFolderReady(organizationId, identity.uid);
      return { ready: true };
    });
  }

  /** Google reservations share the capture index but cannot overwrite a
   * pre-existing OneDrive record, including during a future migration. */
  async reserveGoogleCapture(token, organizationId, captureId, filename, byteCount, sha256, expectedStorageIdentity) {
    const identity = await this.verifyToken(token);
    if (!identity?.uid || identity.emailVerified !== true || !validBusinessPhotoName(filename, captureId, organizationId, 'google-drive') ||
        !Number.isSafeInteger(byteCount) || byteCount < 1 || byteCount > (/-(?:stamped|original)\.mov$/i.test(filename) ? 5 * 1024 ** 3 : 200 * 1024 * 1024) ||
        typeof sha256 !== 'string' || !/^[0-9a-f]{64}$/.test(sha256) ||
        (expectedStorageIdentity !== undefined && (typeof expectedStorageIdentity !== 'string' || !/^[0-9a-f]{64}$/.test(expectedStorageIdentity)))) throw new Error('invalid-request');
    const variant = /-stamped\.(?:jpg|mov)$/i.test(filename) ? 'stamped' : 'original';
    const recordId = `${captureId.toLowerCase()}-${variant}`;
    const marker = await googleCaptureMarker({ organizationId, authorId: identity.uid, captureId, variant });
    return this.transaction(async tx => {
      const destination = await googleCaptureDestination(tx, identity, organizationId);
      if (expectedStorageIdentity !== undefined && await storageFingerprint('googleDrive', destination.storage.providerAccountId, identity.uid) !== expectedStorageIdentity)
        throw new Error('storage-configuration-changed');
      const existing = await tx.capture(organizationId, recordId);
      if (existing) {
        if (existing.provider !== 'google-drive' || existing.authorId !== identity.uid || existing.filename !== filename ||
            existing.byteCount !== byteCount || existing.sha256 !== sha256 || existing.folderId !== destination.folderId ||
            existing.parentId !== destination.parentId || existing.memberProviderId !== destination.memberProviderId ||
            existing.memberPermissionId !== (destination.memberPermissionId ?? '') ||
            existing.ownerProviderId !== destination.storage.providerAccountId || existing.ownerPermissionId !== destination.storage.ownerPermissionId ||
            existing.googleMarker !== marker || (existing.storageIdentity ?? '') !== (expectedStorageIdentity ?? '') ||
            !['reserved', 'uploading', 'verifying', 'verified', 'uncertain'].includes(existing.state))
          throw new Error('capture-conflict');
        return { captureId, variant, state: existing.state };
      }
      await tx.createCapture({ organizationId, captureId, recordId, variant, authorId: identity.uid, filename, byteCount, sha256,
        provider: 'google-drive', folderId: destination.folderId, parentId: destination.parentId,
        memberProviderId: destination.memberProviderId, memberPermissionId: destination.memberPermissionId ?? '',
        ownerProviderId: destination.storage.providerAccountId, ownerPermissionId: destination.storage.ownerPermissionId,
        googleMarker: marker, ...(expectedStorageIdentity ? { storageIdentity: expectedStorageIdentity } : {}), state: 'reserved', createdAt: this.clock() });
      return { captureId, variant, state: 'reserved' };
    });
  }

  async googleCaptureContext(tx, identity, organizationId, captureId, variant) {
    const destination = await googleCaptureDestination(tx, identity, organizationId);
    const recordId = `${captureId.toLowerCase()}-${variant}`;
    const capture = await tx.capture(organizationId, recordId);
    const marker = await googleCaptureMarker({ organizationId, authorId: identity.uid, captureId, variant });
    if (!capture || capture.provider !== 'google-drive' || capture.organizationId !== organizationId || capture.recordId !== recordId ||
        typeof capture.captureId !== 'string' || capture.captureId.toLowerCase() !== captureId.toLowerCase() || capture.variant !== variant || capture.authorId !== identity.uid ||
        capture.folderId !== destination.folderId || capture.parentId !== destination.parentId ||
        capture.memberProviderId !== destination.memberProviderId || capture.memberPermissionId !== (destination.memberPermissionId ?? '') ||
        capture.ownerProviderId !== destination.storage.providerAccountId || capture.ownerPermissionId !== destination.storage.ownerPermissionId ||
        capture.googleMarker !== marker || !validBusinessPhotoName(capture.filename, captureId, organizationId, 'google-drive') ||
        (capture.storageIdentity !== undefined && capture.storageIdentity !== await storageFingerprint('googleDrive', destination.storage.providerAccountId, identity.uid))) throw new Error('forbidden');
    return { ...destination, capture };
  }

  async startGoogleCaptureUpload(token, organizationId, captureId, variant) {
    const identity = await this.verifyToken(token);
    if (!identity?.uid || typeof organizationId !== 'string' || !organizationId || typeof captureId !== 'string' ||
        !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(captureId) ||
        !['original', 'stamped'].includes(variant) || typeof this.prepareGoogleUpload !== 'function') throw new Error('invalid-request');
    const context = await this.transaction(tx => this.googleCaptureContext(tx, identity, organizationId, captureId, variant));
    const capture = context.capture;
    if (capture.state === 'verified') return { state: 'verified', nextOffset: capture.byteCount };
    if (capture.state === 'uploading') {
      if (!Number.isSafeInteger(capture.nextOffset) || capture.nextOffset < 0 || capture.nextOffset >= capture.byteCount ||
          !Number.isSafeInteger(capture.sessionExpiresAt)) throw new Error('upload-result-uncertain');
      return capture.sessionExpiresAt <= this.clock() ? { state: 'uncertain', nextOffset: capture.nextOffset } :
        { state: 'uploading', nextOffset: capture.nextOffset };
    }
    if (capture.state !== 'reserved') throw new Error('upload-result-uncertain');
    const prepared = await this.prepareGoogleUpload({ organizationId, identity, ...context });
    const credential = prepared?.ownerCredential;
    if (!prepared?.session || prepared.session.version !== 1 || !prepared.session.iv || !prepared.session.ciphertext ||
        !Number.isSafeInteger(prepared.expiresAt) || prepared.expiresAt <= this.clock() || !credential || credential.version !== 1 ||
        !credential.iv || !credential.ciphertext || credential.providerAccountId !== context.storage.providerAccountId ||
        credential.ownerPermissionId !== context.storage.ownerPermissionId ||
        Object.keys(credential).sort().join(',') !== 'ciphertext,iv,ownerPermissionId,providerAccountId,version') throw new Error('invalid-upload-session');
    return this.transaction(async tx => {
      const current = await this.googleCaptureContext(tx, identity, organizationId, captureId, variant);
      if (current.capture.state === 'uploading') {
        if (!Number.isSafeInteger(current.capture.nextOffset) || current.capture.nextOffset < 0 || current.capture.nextOffset >= current.capture.byteCount ||
            !Number.isSafeInteger(current.capture.sessionExpiresAt) || current.capture.sessionExpiresAt <= this.clock()) throw new Error('upload-result-uncertain');
        return { state: 'uploading', nextOffset: current.capture.nextOffset };
      }
      if (current.capture.state !== 'reserved' || current.capture.googleMarker !== capture.googleMarker ||
          current.capture.byteCount !== capture.byteCount || current.capture.sha256 !== capture.sha256 ||
          current.storage.ciphertext !== context.storage.ciphertext || current.storage.iv !== context.storage.iv)
        throw new Error('upload-configuration-changed');
      await tx.setGoogleDriveCredential(organizationId, credential);
      await tx.beginCaptureUpload(organizationId, current.capture.recordId, prepared.session, prepared.expiresAt);
      return { state: 'uploading', nextOffset: 0 };
    });
  }

  async sendGoogleCaptureChunk(token, organizationId, captureId, variant, offset, bytes) {
    const identity = await this.verifyToken(token);
    if (!identity?.uid || typeof organizationId !== 'string' || !organizationId || typeof captureId !== 'string' ||
        !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(captureId) ||
        !['original', 'stamped'].includes(variant) || !Number.isSafeInteger(offset) || offset < 0 ||
        !(bytes instanceof Uint8Array) || bytes.length < 1 || bytes.length > 320 * 1024 * 10 ||
        typeof this.processGoogleUploadChunk !== 'function') throw new Error('invalid-request');
    const leaseId = this.newId();
    if (typeof leaseId !== 'string' || !leaseId) throw new Error('invalid-id');
    const acquired = await this.transaction(async tx => {
      const context = await this.googleCaptureContext(tx, identity, organizationId, captureId, variant);
      const capture = context.capture;
      if (capture.state !== 'uploading' || !Number.isSafeInteger(capture.nextOffset) ||
          !Number.isSafeInteger(capture.sessionExpiresAt) || capture.sessionExpiresAt <= this.clock()) throw new Error('upload-result-uncertain');
      if (offset !== capture.nextOffset) return { state: 'uploading', nextOffset: capture.nextOffset };
      const unit = 256 * 1024;
      if (offset % unit !== 0 || offset + bytes.length > capture.byteCount ||
          (offset + bytes.length < capture.byteCount && bytes.length % unit !== 0)) throw new Error('invalid-request');
      if (capture.leaseId && (!Number.isSafeInteger(capture.leaseExpiresAt) || capture.leaseExpiresAt > this.clock())) throw new Error('upload-busy');
      await tx.leaseCaptureChunk(organizationId, capture.recordId, leaseId, this.clock() + 120000);
      return context;
    });
    if (acquired.state === 'uploading') return acquired;
    const result = await this.processGoogleUploadChunk({ organizationId, identity, ...acquired, offset, bytes });
    const credential = result?.ownerCredential;
    if (!result || !['pending', 'uploaded-unverified'].includes(result.state) || !credential || credential.version !== 1 ||
        !credential.iv || !credential.ciphertext || credential.providerAccountId !== acquired.storage.providerAccountId ||
        credential.ownerPermissionId !== acquired.storage.ownerPermissionId ||
        Object.keys(credential).sort().join(',') !== 'ciphertext,iv,ownerPermissionId,providerAccountId,version' ||
        (result.state === 'pending' && (!Number.isSafeInteger(result.nextOffset) || result.nextOffset !== offset + bytes.length || result.nextOffset >= acquired.capture.byteCount)) ||
        (result.state === 'uploaded-unverified' && (typeof result.itemId !== 'string' || !result.itemId || offset + bytes.length !== acquired.capture.byteCount)))
      throw new Error('upload-result-uncertain');
    return this.transaction(async tx => {
      const current = await this.googleCaptureContext(tx, identity, organizationId, captureId, variant);
      if (current.capture.state !== 'uploading' || current.capture.leaseId !== leaseId || current.capture.leaseExpiresAt <= this.clock() ||
          current.capture.nextOffset !== offset || current.capture.sessionCiphertext !== acquired.capture.sessionCiphertext) throw new Error('upload-configuration-changed');
      if (current.storage.ciphertext === acquired.storage.ciphertext && current.storage.iv === acquired.storage.iv)
        await tx.setGoogleDriveCredential(organizationId, credential);
      await tx.completeCaptureChunk(organizationId, current.capture.recordId, result, current.capture.byteCount);
      return result.state === 'pending' ? { state: 'uploading', nextOffset: result.nextOffset } :
        { state: 'verifying', nextOffset: current.capture.byteCount };
    });
  }

  async verifyGoogleCapture(token, organizationId, captureId, variant) {
    const identity = await this.verifyToken(token);
    if (!identity?.uid || typeof organizationId !== 'string' || !organizationId || typeof captureId !== 'string' ||
        !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(captureId) ||
        !['original', 'stamped'].includes(variant) || typeof this.verifyGoogleUpload !== 'function') throw new Error('invalid-request');
    const context = await this.transaction(tx => this.googleCaptureContext(tx, identity, organizationId, captureId, variant));
    if (context.capture.state === 'verified') return { state: 'verified', nextOffset: context.capture.byteCount };
    if (context.capture.state !== 'verifying' || typeof context.capture.remoteItemId !== 'string' || !context.capture.remoteItemId)
      throw new Error('upload-result-uncertain');
    const result = await this.verifyGoogleUpload({ organizationId, identity, ...context });
    const credential = result?.ownerCredential;
    if (result?.verified !== true || !credential || credential.version !== 1 || !credential.iv || !credential.ciphertext ||
        credential.providerAccountId !== context.storage.providerAccountId || credential.ownerPermissionId !== context.storage.ownerPermissionId ||
        Object.keys(credential).sort().join(',') !== 'ciphertext,iv,ownerPermissionId,providerAccountId,version') throw new Error('upload-verification-unavailable');
    return this.transaction(async tx => {
      const current = await this.googleCaptureContext(tx, identity, organizationId, captureId, variant);
      if (current.capture.state === 'verified') return { state: 'verified', nextOffset: current.capture.byteCount };
      if (current.capture.state !== 'verifying' || current.capture.remoteItemId !== context.capture.remoteItemId ||
          current.capture.sha256 !== context.capture.sha256 || current.capture.byteCount !== context.capture.byteCount ||
          current.capture.googleMarker !== context.capture.googleMarker) throw new Error('upload-configuration-changed');
      if (current.storage.ciphertext === context.storage.ciphertext && current.storage.iv === context.storage.iv)
        await tx.setGoogleDriveCredential(organizationId, credential);
      await tx.markCaptureVerified(organizationId, current.capture.recordId, this.clock());
      return { state: 'verified', nextOffset: current.capture.byteCount };
    });
  }

  async reconcileGoogleCapture(token, organizationId, captureId, variant) {
    const identity = await this.verifyToken(token);
    if (!identity?.uid || typeof organizationId !== 'string' || !organizationId || typeof captureId !== 'string' ||
        !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(captureId) ||
        !['original', 'stamped'].includes(variant) || typeof this.reconcileGoogleUpload !== 'function') throw new Error('invalid-request');
    const leaseId = this.newId();
    if (typeof leaseId !== 'string' || !leaseId) throw new Error('invalid-id');
    const acquired = await this.transaction(async tx => {
      const context = await this.googleCaptureContext(tx, identity, organizationId, captureId, variant);
      const capture = context.capture;
      if (capture.state === 'verified') return { state: 'verified', nextOffset: capture.byteCount };
      if (capture.state === 'reserved') return { state: 'reserved', nextOffset: 0 };
      if (capture.state !== 'uploading' || !Number.isSafeInteger(capture.nextOffset) || !Number.isSafeInteger(capture.sessionExpiresAt))
        throw new Error('upload-result-uncertain');
      if (capture.leaseId && (!Number.isSafeInteger(capture.leaseExpiresAt) || capture.leaseExpiresAt > this.clock())) throw new Error('upload-busy');
      await tx.leaseCaptureChunk(organizationId, capture.recordId, leaseId, this.clock() + 120000);
      return context;
    });
    if (acquired.state) return acquired;
    const result = await this.reconcileGoogleUpload({ organizationId, identity, ...acquired });
    const credential = result?.ownerCredential;
    if (!result || !['verified', 'uploading'].includes(result.state) || !credential || credential.version !== 1 ||
        !credential.iv || !credential.ciphertext || credential.providerAccountId !== acquired.storage.providerAccountId ||
        credential.ownerPermissionId !== acquired.storage.ownerPermissionId ||
        Object.keys(credential).sort().join(',') !== 'ciphertext,iv,ownerPermissionId,providerAccountId,version' ||
        (result.state === 'verified' && (typeof result.itemId !== 'string' || !result.itemId)) ||
        (result.state === 'uploading' && (!Number.isSafeInteger(result.nextOffset) || result.nextOffset < acquired.capture.nextOffset ||
          result.nextOffset % (256 * 1024) !== 0 || result.nextOffset > acquired.capture.nextOffset + 320 * 1024 * 10 || result.nextOffset >= acquired.capture.byteCount)))
      throw new Error('upload-result-uncertain');
    return this.transaction(async tx => {
      const current = await this.googleCaptureContext(tx, identity, organizationId, captureId, variant);
      if (current.capture.state !== 'uploading' || current.capture.leaseId !== leaseId || current.capture.leaseExpiresAt <= this.clock() ||
          current.capture.nextOffset !== acquired.capture.nextOffset || current.capture.sessionCiphertext !== acquired.capture.sessionCiphertext)
        throw new Error('upload-configuration-changed');
      if (current.storage.ciphertext === acquired.storage.ciphertext && current.storage.iv === acquired.storage.iv)
        await tx.setGoogleDriveCredential(organizationId, credential);
      await tx.reconcileCapture(organizationId, current.capture.recordId, result, current.capture.byteCount, this.clock());
      return result.state === 'verified' ? { state: 'verified', nextOffset: current.capture.byteCount } :
        { state: 'uploading', nextOffset: result.nextOffset };
    });
  }

  async reserveCapture(token, organizationId, captureId, filename, byteCount, sha256, expectedStorageIdentity) {
    const identity = await this.verifyToken(token);
    if (!identity?.uid || identity.emailVerified !== true || !validBusinessPhotoName(filename, captureId, organizationId) ||
        !Number.isSafeInteger(byteCount) || byteCount < 1 || byteCount > (/-(?:stamped|original)\.mov$/i.test(filename) ? 5 * 1024 ** 3 : 200 * 1024 * 1024) ||
        typeof sha256 !== 'string' || !/^[0-9a-f]{64}$/.test(sha256) ||
        (expectedStorageIdentity !== undefined && (typeof expectedStorageIdentity !== 'string' || !/^[0-9a-f]{64}$/.test(expectedStorageIdentity)))) throw new Error('invalid-request');
    const variant = /-stamped\.(?:jpg|mov)$/i.test(filename) ? 'stamped' : 'original';
    const recordId = `${captureId.toLowerCase()}-${variant}`;
    return this.transaction(async tx => {
      const org = await tx.organization(organizationId);
      const member = await tx.membership(organizationId, identity.uid);
      if (!mayReadPublishedProfile(identity, org, member) || member.storageStatus !== 'granted' ||
          typeof member.oneDriveFolderId !== 'string' || !member.oneDriveFolderId ||
          typeof member.oneDriveParentId !== 'string' || !member.oneDriveParentId ||
          typeof member.oneDriveMemberIdentityId !== 'string' || !member.oneDriveMemberIdentityId) throw new Error('forbidden');
      const ownerStorage = await tx.oneDriveCredential(organizationId);
      if (!ownerStorage?.driveId || !ownerStorage?.providerAccountId) throw new Error('storage-unavailable');
      if (expectedStorageIdentity !== undefined && await storageFingerprint('oneDrive', ownerStorage.driveId, identity.uid) !== expectedStorageIdentity)
        throw new Error('storage-configuration-changed');
      const existing = await tx.capture(organizationId, recordId);
      if (existing) {
        if (existing.authorId !== identity.uid || existing.filename !== filename || existing.byteCount !== byteCount ||
            existing.sha256 !== sha256 || existing.folderId !== member.oneDriveFolderId || existing.driveId !== ownerStorage.driveId ||
            (existing.storageIdentity ?? '') !== (expectedStorageIdentity ?? '') ||
            !['reserved', 'uploading', 'verifying', 'verified', 'uncertain'].includes(existing.state)) throw new Error('capture-conflict');
        return { captureId, variant, state: existing.state };
      }
      await tx.createCapture({ organizationId, captureId, recordId, variant, authorId: identity.uid, filename, byteCount, sha256,
        folderId: member.oneDriveFolderId, parentId: member.oneDriveParentId, memberProviderId: member.oneDriveMemberIdentityId,
        driveId: ownerStorage.driveId, ownerProviderId: ownerStorage.providerAccountId,
        ...(expectedStorageIdentity ? { storageIdentity: expectedStorageIdentity } : {}), state: 'reserved', createdAt: this.clock() });
      return { captureId, variant, state: 'reserved' };
    });
  }

  async captureContext(tx, identity, organizationId, recordId) {
    const org = await tx.organization(organizationId);
    const member = await tx.membership(organizationId, identity.uid);
    const capture = await tx.capture(organizationId, recordId);
    const storage = await tx.oneDriveCredential(organizationId);
    if (identity.emailVerified !== true || !mayReadPublishedProfile(identity, org, member) || member.storageStatus !== 'granted' ||
        !capture || capture.organizationId !== organizationId || capture.recordId !== recordId || capture.authorId !== identity.uid ||
        capture.folderId !== member.oneDriveFolderId || capture.parentId !== member.oneDriveParentId ||
        capture.memberProviderId !== member.oneDriveMemberIdentityId || capture.driveId !== storage?.driveId ||
        capture.ownerProviderId !== storage?.providerAccountId ||
        (capture.storageIdentity !== undefined && capture.storageIdentity !== await storageFingerprint('oneDrive', storage.driveId, identity.uid))) throw new Error('forbidden');
    return { org, member, capture, storage };
  }

  async startCaptureUpload(token, organizationId, captureId, variant) {
    const identity = await this.verifyToken(token);
    if (!identity?.uid || typeof organizationId !== 'string' || typeof captureId !== 'string' ||
        !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(captureId) ||
        !['original', 'stamped'].includes(variant) || typeof this.prepareUpload !== 'function') throw new Error('invalid-request');
    const recordId = `${captureId.toLowerCase()}-${variant}`;
    const context = await this.transaction(tx => this.captureContext(tx, identity, organizationId, recordId));
    if (context.capture.state === 'uploading') {
      if (!Number.isSafeInteger(context.capture.nextOffset) || context.capture.nextOffset < 0 ||
          context.capture.nextOffset >= context.capture.byteCount || !Number.isSafeInteger(context.capture.sessionExpiresAt)) throw new Error('upload-result-uncertain');
      if (context.capture.sessionExpiresAt <= this.clock()) return { state: 'uncertain', nextOffset: context.capture.nextOffset };
      return { state: 'uploading', nextOffset: context.capture.nextOffset };
    }
    if (context.capture.state === 'verified') return { state: 'verified', nextOffset: context.capture.byteCount };
    if (context.capture.state !== 'reserved') throw new Error('upload-result-uncertain');
    const prepared = await this.prepareUpload({ organizationId, identity, ...context });
    if (!prepared || !prepared.session || prepared.session.version !== 1 || !prepared.session.iv || !prepared.session.ciphertext ||
        !Number.isSafeInteger(prepared.expiresAt) || prepared.expiresAt <= this.clock() || !prepared.ownerCredential ||
        prepared.ownerCredential.version !== 1 || !prepared.ownerCredential.iv || !prepared.ownerCredential.ciphertext ||
        prepared.ownerCredential.driveId !== context.storage.driveId || prepared.ownerCredential.providerAccountId !== context.storage.providerAccountId) throw new Error('invalid-upload-session');
    return this.transaction(async tx => {
      const current = await this.captureContext(tx, identity, organizationId, recordId);
      if (current.capture.state === 'uploading') {
        if (!Number.isSafeInteger(current.capture.nextOffset) || current.capture.nextOffset < 0 ||
            current.capture.nextOffset >= current.capture.byteCount || !Number.isSafeInteger(current.capture.sessionExpiresAt) || current.capture.sessionExpiresAt <= this.clock()) throw new Error('upload-result-uncertain');
        return { state: 'uploading', nextOffset: current.capture.nextOffset };
      }
      if (current.capture.state !== 'reserved' || current.storage.ciphertext !== context.storage.ciphertext ||
          current.storage.iv !== context.storage.iv) throw new Error('upload-configuration-changed');
      await tx.setOneDriveCredential(organizationId, prepared.ownerCredential);
      await tx.beginCaptureUpload(organizationId, recordId, prepared.session, prepared.expiresAt);
      return { state: 'uploading', nextOffset: 0 };
    });
  }

  async sendCaptureChunk(token, organizationId, captureId, variant, offset, bytes) {
    const identity = await this.verifyToken(token);
    if (!identity?.uid || typeof organizationId !== 'string' || typeof captureId !== 'string' ||
        !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(captureId) ||
        !['original', 'stamped'].includes(variant) || !Number.isSafeInteger(offset) || offset < 0 ||
        !(bytes instanceof Uint8Array) || bytes.length < 1 || bytes.length > 320 * 1024 * 10 ||
        typeof this.processUploadChunk !== 'function') throw new Error('invalid-request');
    const recordId = `${captureId.toLowerCase()}-${variant}`;
    const leaseId = this.newId();
    if (typeof leaseId !== 'string' || !leaseId) throw new Error('invalid-id');
    const acquired = await this.transaction(async tx => {
      const context = await this.captureContext(tx, identity, organizationId, recordId);
      const capture = context.capture;
      if (capture.state !== 'uploading' || !Number.isSafeInteger(capture.nextOffset) ||
          !Number.isSafeInteger(capture.sessionExpiresAt) || capture.sessionExpiresAt <= this.clock()) throw new Error('upload-result-uncertain');
      if (offset !== capture.nextOffset) return { state: 'uploading', nextOffset: capture.nextOffset };
      const chunkUnit = 320 * 1024;
      if (offset % chunkUnit !== 0 || offset + bytes.length > capture.byteCount ||
          (offset + bytes.length < capture.byteCount && bytes.length % chunkUnit !== 0)) throw new Error('invalid-request');
      if (capture.leaseId && (!Number.isSafeInteger(capture.leaseExpiresAt) || capture.leaseExpiresAt > this.clock())) throw new Error('upload-busy');
      await tx.leaseCaptureChunk(organizationId, recordId, leaseId, this.clock() + 120000);
      return context;
    });
    if (acquired.state === 'uploading') return acquired;
    const result = await this.processUploadChunk({ organizationId, identity, ...acquired, offset, bytes });
    if (!result || !['pending', 'uploaded-unverified'].includes(result.state) ||
        (result.state === 'pending' && (!Number.isSafeInteger(result.nextOffset) || result.nextOffset !== offset + bytes.length || result.nextOffset >= acquired.capture.byteCount)) ||
        (result.state === 'uploaded-unverified' && (typeof result.itemId !== 'string' || !result.itemId || offset + bytes.length !== acquired.capture.byteCount))) throw new Error('upload-result-uncertain');
    return this.transaction(async tx => {
      const current = await this.captureContext(tx, identity, organizationId, recordId);
      if (current.capture.state !== 'uploading' || current.capture.leaseId !== leaseId || current.capture.nextOffset !== offset ||
          current.capture.sessionCiphertext !== acquired.capture.sessionCiphertext) throw new Error('upload-configuration-changed');
      await tx.completeCaptureChunk(organizationId, recordId, result, current.capture.byteCount);
      return result.state === 'pending' ? { state: 'uploading', nextOffset: result.nextOffset } :
        { state: 'verifying', nextOffset: current.capture.byteCount };
    });
  }

  async verifyCapture(token, organizationId, captureId, variant) {
    const identity = await this.verifyToken(token);
    if (!identity?.uid || typeof organizationId !== 'string' || typeof captureId !== 'string' ||
        !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(captureId) ||
        !['original', 'stamped'].includes(variant) || typeof this.verifyUpload !== 'function') throw new Error('invalid-request');
    const recordId = `${captureId.toLowerCase()}-${variant}`;
    const context = await this.transaction(tx => this.captureContext(tx, identity, organizationId, recordId));
    if (context.capture.state === 'verified') return { state: 'verified', nextOffset: context.capture.byteCount };
    if (context.capture.state !== 'verifying' || typeof context.capture.remoteItemId !== 'string' || !context.capture.remoteItemId) throw new Error('upload-result-uncertain');
    const result = await this.verifyUpload({ organizationId, identity, ...context });
    if (!result || result.verified !== true || !result.ownerCredential || result.ownerCredential.version !== 1 ||
        !result.ownerCredential.iv || !result.ownerCredential.ciphertext || result.ownerCredential.driveId !== context.storage.driveId ||
        result.ownerCredential.providerAccountId !== context.storage.providerAccountId) throw new Error('upload-verification-unavailable');
    return this.transaction(async tx => {
      const current = await this.captureContext(tx, identity, organizationId, recordId);
      if (current.capture.state === 'verified') return { state: 'verified', nextOffset: current.capture.byteCount };
      if (current.capture.state !== 'verifying' || current.capture.remoteItemId !== context.capture.remoteItemId ||
          current.capture.sha256 !== context.capture.sha256 || current.capture.byteCount !== context.capture.byteCount) throw new Error('upload-configuration-changed');
      if (current.storage.ciphertext === context.storage.ciphertext && current.storage.iv === context.storage.iv) {
        await tx.setOneDriveCredential(organizationId, result.ownerCredential);
      }
      await tx.markCaptureVerified(organizationId, recordId, this.clock());
      return { state: 'verified', nextOffset: current.capture.byteCount };
    });
  }

  async reconcileCapture(token, organizationId, captureId, variant) {
    const identity = await this.verifyToken(token);
    if (!identity?.uid || typeof organizationId !== 'string' || typeof captureId !== 'string' ||
        !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(captureId) ||
        !['original', 'stamped'].includes(variant) || typeof this.reconcileUpload !== 'function') throw new Error('invalid-request');
    const recordId = `${captureId.toLowerCase()}-${variant}`, leaseId = this.newId();
    if (typeof leaseId !== 'string' || !leaseId) throw new Error('invalid-id');
    const acquired = await this.transaction(async tx => {
      const context = await this.captureContext(tx, identity, organizationId, recordId);
      const capture = context.capture;
      if (capture.state === 'verified') return { state: 'verified', nextOffset: capture.byteCount };
      if (capture.state === 'reserved') return { state: 'reserved', nextOffset: 0 };
      if (capture.state !== 'uploading' || !Number.isSafeInteger(capture.nextOffset) ||
          !Number.isSafeInteger(capture.sessionExpiresAt)) throw new Error('upload-result-uncertain');
      if (capture.leaseId && (!Number.isSafeInteger(capture.leaseExpiresAt) || capture.leaseExpiresAt > this.clock())) throw new Error('upload-busy');
      await tx.leaseCaptureChunk(organizationId, recordId, leaseId, this.clock() + 600000);
      return context;
    });
    if (acquired.state) return acquired;
    const result = await this.reconcileUpload({ organizationId, identity, ...acquired });
    if (!result || !['verified', 'uploading', 'restart'].includes(result.state) || !result.ownerCredential ||
        result.ownerCredential.version !== 1 || !result.ownerCredential.iv || !result.ownerCredential.ciphertext ||
        result.ownerCredential.driveId !== acquired.storage.driveId || result.ownerCredential.providerAccountId !== acquired.storage.providerAccountId ||
        (result.state === 'verified' && (typeof result.itemId !== 'string' || !result.itemId)) ||
        (result.state === 'uploading' && (!Number.isSafeInteger(result.nextOffset) || result.nextOffset < acquired.capture.nextOffset ||
          result.nextOffset % (320 * 1024) !== 0 || result.nextOffset > acquired.capture.nextOffset + 320 * 1024 * 10 || result.nextOffset >= acquired.capture.byteCount)) ||
        (result.state === 'restart' && this.clock() < acquired.capture.sessionExpiresAt + 120000)) throw new Error('upload-result-uncertain');
    return this.transaction(async tx => {
      const current = await this.captureContext(tx, identity, organizationId, recordId);
      if (current.capture.state !== 'uploading' || current.capture.leaseId !== leaseId ||
          current.capture.nextOffset !== acquired.capture.nextOffset || current.capture.sessionCiphertext !== acquired.capture.sessionCiphertext) throw new Error('upload-configuration-changed');
      if (current.storage.ciphertext === acquired.storage.ciphertext && current.storage.iv === acquired.storage.iv) {
        await tx.setOneDriveCredential(organizationId, result.ownerCredential);
      }
      await tx.reconcileCapture(organizationId, recordId, result, current.capture.byteCount, this.clock());
      if (result.state === 'verified') return { state: 'verified', nextOffset: current.capture.byteCount };
      return { state: result.state === 'restart' ? 'reserved' : 'uploading', nextOffset: result.state === 'restart' ? 0 : result.nextOffset };
    });
  }

  async connectMicrosoftMail(token, organizationId, refreshToken) {
    const identity = await this.verifyToken(token);
    if (!identity?.uid || typeof organizationId !== 'string' || !organizationId ||
        typeof refreshToken !== 'string' || !refreshToken || refreshToken.length > 16384 ||
        typeof this.prepareMicrosoftMail !== 'function') throw new Error('invalid-request');
    const readOwner = async tx => {
      const org = await tx.organization(organizationId);
      const member = await tx.membership(organizationId, identity.uid);
      if (!mayManage(identity, org, member) || member.role !== 'owner') throw new Error('forbidden');
      return org;
    };
    const org = await this.transaction(readOwner);
    const record = await this.prepareMicrosoftMail({ organizationId, ownerId: identity.uid, refreshToken });
    if (!record || record.version !== 1 || typeof record.iv !== 'string' || !record.iv ||
        typeof record.ciphertext !== 'string' || !record.ciphertext ||
        typeof record.providerAccountId !== 'string' || !record.providerAccountId || typeof record.email !== 'string' ||
        Object.keys(record).sort().join(',') !== 'ciphertext,email,iv,providerAccountId,version' ||
        record.email !== org.contactEmail) throw new Error('mailbox-mismatch');
    return this.transaction(async tx => {
      const current = await readOwner(tx);
      if (current.contactEmail !== record.email) throw new Error('mailbox-mismatch');
      await tx.setMicrosoftMailCredential(organizationId, record);
      await tx.updateOrganization(organizationId, { mailProvider: 'microsoft' });
      return { connected: true };
    });
  }

  async connectGoogleMail(token, organizationId, refreshToken) {
    const identity = await this.verifyToken(token);
    if (!identity?.uid || typeof organizationId !== 'string' || !organizationId ||
        typeof refreshToken !== 'string' || !refreshToken || refreshToken.length > 16384 ||
        typeof this.prepareGoogleMail !== 'function') throw new Error('invalid-request');
    const readOwner = async tx => {
      const org = await tx.organization(organizationId);
      const member = await tx.membership(organizationId, identity.uid);
      if (!mayManage(identity, org, member) || member.role !== 'owner') throw new Error('forbidden');
      return org;
    };
    const org = await this.transaction(readOwner);
    const record = await this.prepareGoogleMail({ organizationId, ownerId: identity.uid, refreshToken });
    if (!record || record.version !== 1 || typeof record.iv !== 'string' || typeof record.ciphertext !== 'string' ||
        typeof record.providerAccountId !== 'string' || typeof record.email !== 'string' ||
        Object.keys(record).sort().join(',') !== 'ciphertext,email,iv,providerAccountId,version' ||
        record.email !== org.contactEmail) throw new Error('mailbox-mismatch');
    return this.transaction(async tx => {
      const current = await readOwner(tx);
      if (current.contactEmail !== record.email) throw new Error('mailbox-mismatch');
      await tx.setGoogleMailCredential(organizationId, record);
      await tx.updateOrganization(organizationId, { mailProvider: 'gmail' });
      return { connected: true };
    });
  }

  async accept(token, organizationId, invitationId) {
    const identity = await this.verifyToken(token);
    if (!identity?.uid || typeof organizationId !== 'string' || !organizationId ||
        typeof invitationId !== 'string' || !invitationId) throw new Error('invalid-request');
    return this.transaction(async tx => {
      const organization = await tx.organization(organizationId);
      const invitation = await tx.invitation(organizationId, invitationId);
      if (!organization || organization.id !== organizationId || invitation?.organizationId !== organizationId ||
          invitation.id !== invitationId || !mayAcceptInvitation(identity, invitation, this.clock())) throw new Error('invalid-invitation');
      if (typeof invitation.invitedBy !== 'string' || !invitation.invitedBy) throw new Error('invalid-invitation');
      const inviter = await tx.membership(organizationId, invitation.invitedBy);
      if (!mayManage({ uid: invitation.invitedBy }, organization, inviter)) throw new Error('invalid-invitation');
      const existing = await tx.membership(organizationId, identity.uid);
      if (existing?.active) throw new Error('already-member');
      if (existing?.revocationState === 'pending') throw new Error('revocation-pending');
      const seats = await tx.occupiedSeats(organizationId);
      if (!Number.isInteger(seats) || seats < 0 || seats >= 500) throw new Error('full');
      await tx.addMember({ organizationId, userId: identity.uid, role: 'member', active: true, storageStatus: 'not-started',
        email: identity.email.trim().toLowerCase(), ...(identity.displayName ? { displayName: identity.displayName } : {}) });
      await tx.markInvitationAccepted(organizationId, invitationId, identity.uid);
      return { organizationId };
    });
  }

  async publishProfile(token, organizationId, layoutJSON, onlyIfAbsent = false) {
    const identity = await this.verifyToken(token);
    if (!identity?.uid || typeof organizationId !== 'string' || !organizationId ||
        typeof layoutJSON !== 'string' || new TextEncoder().encode(layoutJSON).length > 65536) throw new Error('invalid-request');
    let layout;
    try { layout = JSON.parse(layoutJSON); } catch { throw new Error('invalid-request'); }
    if (!layout || typeof layout !== 'object' || Array.isArray(layout)) throw new Error('invalid-request');
    const versionId = this.newId();
    if (typeof versionId !== 'string' || !versionId) throw new Error('invalid-id');
    return this.transaction(async tx => {
      const org = await tx.organization(organizationId);
      const member = await tx.membership(organizationId, identity.uid);
      if (!mayManage(identity, org, member) || (onlyIfAbsent && member.role !== 'owner')) throw new Error('forbidden');
      if (onlyIfAbsent) {
        const existing = await tx.latestProfile(organizationId);
        if (existing) {
          if (existing.organizationId !== organizationId || typeof existing.versionId !== 'string') throw new Error('invalid-profile');
          return { versionId: existing.versionId };
        }
      }
      await tx.publishProfile({ organizationId, versionId, layoutJSON, mapDefaultVersion: 1, publishedBy: identity.uid, publishedAt: this.clock() });
      return { versionId };
    });
  }

  // Make the requested default a versioned, one-time migration. Reading and
  // publishing within the same transaction prevents replacing concurrent edits.
  async migrateHybridMapDefault(token, organizationId) {
    const identity = await this.verifyToken(token);
    if (!identity?.uid || typeof organizationId !== 'string' || !organizationId) throw new Error('invalid-request');
    return this.transaction(async tx => {
      const org = await tx.organization(organizationId);
      const member = await tx.membership(organizationId, identity.uid);
      if (!mayManage(identity, org, member) || member.role !== 'owner') throw new Error('forbidden');
      const existing = await tx.latestProfile(organizationId);
      if (!existing || existing.organizationId !== organizationId || typeof existing.versionId !== 'string') throw new Error('not-found');
      if (existing.mapDefaultVersion === 1) return { versionId: existing.versionId };
      let profile;
      try { profile = JSON.parse(existing.layoutJSON); } catch { throw new Error('invalid-profile'); }
      if (!profile || typeof profile !== 'object' || Array.isArray(profile) || !profile.layout ||
          typeof profile.layout !== 'object' || Array.isArray(profile.layout)) throw new Error('invalid-profile');
      profile.layout.mapStyle = 'hybrid';
      const values = profile.layout.templateValues;
      if (values && typeof values === 'object' && !Array.isArray(values)) {
        for (const fields of Object.values(values)) {
          if (fields && typeof fields === 'object' && !Array.isArray(fields) && Object.hasOwn(fields, '_mapStyle')) fields._mapStyle = 'hybrid';
        }
      }
      const layoutJSON = JSON.stringify(profile);
      if (new TextEncoder().encode(layoutJSON).length > 65536) throw new Error('invalid-profile');
      const versionId = this.newId();
      if (typeof versionId !== 'string' || !versionId) throw new Error('invalid-id');
      await tx.publishProfile({ organizationId, versionId, layoutJSON, mapDefaultVersion: 1,
        publishedBy: identity.uid, publishedAt: this.clock() });
      return { versionId };
    });
  }

  async readProfile(token, organizationId) {
    const identity = await this.verifyToken(token);
    if (!identity?.uid || typeof organizationId !== 'string' || !organizationId) throw new Error('invalid-request');
    return this.transaction(async tx => {
      const org = await tx.organization(organizationId);
      const member = await tx.membership(organizationId, identity.uid);
      if (!mayReadPublishedProfile(identity, org, member)) throw new Error('forbidden');
      const profile = await tx.latestProfile(organizationId);
      if (!profile || profile.organizationId !== organizationId) throw new Error('not-found');
      return profile;
    });
  }

  async uploadAsset(token, organizationId, mimeType, base64) {
    const identity = await this.verifyToken(token);
    if (!identity?.uid || typeof organizationId !== 'string' || !organizationId ||
        !['image/jpeg', 'image/png'].includes(mimeType) || typeof base64 !== 'string' ||
        base64.length > 349528 || base64.length % 4 !== 0 ||
        !/^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?$/.test(base64)) throw new Error('invalid-request');
    let bytes;
    try { bytes = atob(base64); } catch { throw new Error('invalid-request'); }
    const png = bytes.length >= 8 && [137,80,78,71,13,10,26,10].every((v, i) => bytes.charCodeAt(i) === v);
    const jpeg = bytes.length >= 3 && [255,216,255].every((v, i) => bytes.charCodeAt(i) === v);
    if (bytes.length > 262144 || (mimeType === 'image/png' ? !png : !jpeg)) throw new Error('invalid-request');
    const assetId = this.newId();
    if (typeof assetId !== 'string' || !assetId) throw new Error('invalid-id');
    return this.transaction(async tx => {
      const org = await tx.organization(organizationId);
      const member = await tx.membership(organizationId, identity.uid);
      if (!mayManage(identity, org, member)) throw new Error('forbidden');
      await tx.createAsset({ organizationId, assetId, mimeType, base64, createdBy: identity.uid, createdAt: this.clock() });
      return { assetId };
    });
  }

  async readAsset(token, organizationId, assetId) {
    const identity = await this.verifyToken(token);
    if (!identity?.uid || typeof organizationId !== 'string' || !organizationId || typeof assetId !== 'string' || !assetId) throw new Error('invalid-request');
    return this.transaction(async tx => {
      const org = await tx.organization(organizationId);
      const member = await tx.membership(organizationId, identity.uid);
      if (!mayReadPublishedProfile(identity, org, member)) throw new Error('forbidden');
      const asset = await tx.asset(organizationId, assetId);
      if (!asset || asset.organizationId !== organizationId || asset.assetId !== assetId) throw new Error('not-found');
      return { mimeType: asset.mimeType, base64: asset.base64 };
    });
  }
}
