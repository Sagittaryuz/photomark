import { mayReadPublishedProfile } from './business-policy.mjs';

/** Resolve the authorized destination from trusted records, never from a client
 * supplied path. Recheck this context before every upload operation. */
export async function googleCaptureDestination(tx, identity, organizationId) {
  if (!identity?.uid || identity.emailVerified !== true || typeof organizationId !== 'string' || !organizationId)
    throw new Error('invalid-request');
  const org = await tx.organization(organizationId);
  const member = await tx.membership(organizationId, identity.uid);
  const storage = await tx.googleDriveCredential(organizationId);
  const hierarchy = await tx.googleDriveHierarchy(organizationId);
  const memberStorage = await tx.googleMemberStorage(organizationId, identity.uid);
  const validId = value => typeof value === 'string' && /^[A-Za-z0-9_-]{1,256}$/.test(value);
  if (!mayReadPublishedProfile(identity, org, member)) throw new Error('forbidden');
  if (!validId(storage?.providerAccountId) || !validId(storage?.ownerPermissionId) || hierarchy?.status !== 'ready' ||
      hierarchy.ownerId !== org.ownerId || hierarchy.providerAccountId !== storage.providerAccountId ||
      hierarchy.ownerPermissionId !== storage.ownerPermissionId || !validId(hierarchy.parentId) || !validId(hierarchy.imagesId))
    throw new Error('storage-unavailable');
  if (member.role === 'owner') {
    if (!validId(hierarchy.folderId)) throw new Error('storage-unavailable');
    return { org, member, storage, hierarchy, folderId: hierarchy.folderId, parentId: hierarchy.parentId,
      memberPermissionId: null, memberProviderId: storage.providerAccountId };
  }
  if (member.role !== 'member' || memberStorage?.status !== 'granted' || !validId(memberStorage.folderId) ||
      memberStorage.parentId !== hierarchy.parentId || memberStorage.ownerAccountId !== storage.providerAccountId ||
      memberStorage.ownerPermissionId !== storage.ownerPermissionId || !validId(memberStorage.memberPermissionId) ||
      memberStorage.memberPermissionId === storage.ownerPermissionId || !validId(memberStorage.providerAccountId) ||
      member.googleDrivePendingIdentityId !== memberStorage.providerAccountId ||
      member.googleDrivePendingPermissionId !== memberStorage.memberPermissionId ||
      member.googleDrivePendingEmail !== memberStorage.email) throw new Error('forbidden');
  return { org, member, storage, hierarchy, memberStorage, folderId: memberStorage.folderId, parentId: memberStorage.parentId,
    memberPermissionId: memberStorage.memberPermissionId, memberProviderId: memberStorage.providerAccountId };
}
