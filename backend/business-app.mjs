import { privateCopy } from './business-private-copy.mjs';
import { googleOwnerStatus } from './business-google-owner-status.mjs';
import { privateArchiveReader } from './business-owner-reader.mjs';
import { BusinessService } from './business-service.mjs';
import { createBusinessHandler } from './business-http.mjs';
import { firestoreTransactions } from './business-firestore.mjs';

/** Composition root. Dependencies must be created by trusted server configuration. */
export function createBusinessApp({ projectId, authenticate, serverAccessToken, preAuthLimit, canCreateOrganization,
  rateLimit, authorizeArchive, notifyRdoPhoto, fetchImpl = fetch, newId = () => crypto.randomUUID(), clock = () => Date.now(), emulatorOrigin, prepareOneDrive, prepareGoogleDrive, prepareGoogleOwnerHierarchy, prepareGoogleMemberStorage, grantGoogleMemberStorage, revokeGoogleMemberStorage, prepareGoogleUpload, processGoogleUploadChunk, verifyGoogleUpload, reconcileGoogleUpload, openGoogleCapture, prepareOwnerFolder, prepareMemberFolder, grantMemberFolder, openCapture, verifyMicrosoftMember, verifyGoogleDriveMember, prepareGoogleMail, prepareMicrosoftMail, prepareMailDelivery, revokeMemberStorage, prepareUpload, processUploadChunk, verifyUpload, reconcileUpload }) {
  if (typeof authenticate !== 'function' || typeof serverAccessToken !== 'function' ||
      typeof preAuthLimit !== 'function' || typeof rateLimit !== 'function') throw new Error('missing-security-dependency');
  const transaction = firestoreTransactions({ projectId, accessToken: serverAccessToken, fetchImpl, emulatorOrigin });
  const revoke = typeof revokeMemberStorage === 'function' ? args => revokeMemberStorage({ ...args, transaction }) : undefined;
  const revokeGoogle = typeof revokeGoogleMemberStorage === 'function' ? args => revokeGoogleMemberStorage({ ...args, transaction }) : undefined;
  return createBusinessHandler({ authenticate, preAuthLimit, rateLimit, notifyRdoPhoto,
    readGoogleOwnerStatus: googleOwnerStatus({ transaction, authorize: authorizeArchive, fetchImpl }),
    copyPrivate: privateCopy({ transaction, authorize: authorizeArchive, fetchImpl }),
    readArchive: privateArchiveReader({ transaction, authorize: authorizeArchive, fetchImpl }),
    serviceForIdentity: identity => new BusinessService({ verifyToken: async () => identity, transaction, newId, clock, canCreateOrganization, prepareOneDrive, prepareGoogleDrive, prepareGoogleOwnerHierarchy, prepareGoogleMemberStorage, grantGoogleMemberStorage, revokeGoogleMemberStorage: revokeGoogle, prepareGoogleUpload, processGoogleUploadChunk, verifyGoogleUpload, reconcileGoogleUpload, openGoogleCapture, prepareOwnerFolder, prepareMemberFolder, grantMemberFolder, openCapture, verifyMicrosoftMember, verifyGoogleDriveMember, prepareGoogleMail, prepareMicrosoftMail, prepareMailDelivery, revokeMemberStorage: revoke, prepareUpload, processUploadChunk, verifyUpload, reconcileUpload }) });
}
