import { mayManage, mayReadPublishedProfile } from './business-policy.mjs';

const validId = value => typeof value === 'string' && /^[A-Za-z0-9_-]{1,256}$/.test(value);

export function validateGoogleHierarchyIDs(hierarchy) {
  const keys = ['rootId', 'imagesId', 'parentId', 'folderId', ...(hierarchy.organizationMarker ? ['photomarkId'] : [])];
  if (!keys.every(key => validId(hierarchy[key])) || new Set(keys.map(key => hierarchy[key])).size !== keys.length)
    throw new Error('invalid-storage-configuration');
}

/** Resolve the authorized destination from trusted records, never from a client
 * supplied path. Recheck this context before every upload operation. */
async function recordsFor(tx, identity, organizationId) {
  if (!identity?.uid || identity.emailVerified !== true || typeof organizationId !== 'string' || !organizationId)
    throw new Error('invalid-request');
  return tx.googleDestinationRecords
    ? tx.googleDestinationRecords(organizationId, identity.uid)
    : Promise.all([tx.organization(organizationId), tx.membership(organizationId, identity.uid),
      tx.googleDriveCredential(organizationId), tx.googleDriveHierarchy(organizationId),
      tx.googleMemberStorage(organizationId, identity.uid)]);
}

export async function googleCaptureDestination(tx, identity, organizationId) {
  return resolveDestination(await recordsFor(tx, identity, organizationId), identity, organizationId);
}

// Only the owner settings screen may distinguish an incomplete setup from a
// usable destination. Upload and gallery callers always require a full binding.
export async function googleOwnerStorageContext(tx, identity, organizationId) {
  const records = await recordsFor(tx, identity, organizationId);
  const [org, member, storage, hierarchy] = records;
  if (org?.id !== organizationId || !mayManage(identity, org, member) || member.role !== 'owner' ||
      org.ownerId !== identity.uid || member.revocationState === 'pending') throw new Error('forbidden');
  if (org.storageProvider !== 'googleDrive') {
    if (!storage && !hierarchy) return { state: 'disconnected' };
    if (validId(storage?.providerAccountId) && validId(storage?.ownerPermissionId) &&
        (!hierarchy || (hierarchy.status === 'provisioning' && hierarchy.ownerId === identity.uid &&
          hierarchy.providerAccountId === storage.providerAccountId && hierarchy.ownerPermissionId === storage.ownerPermissionId)))
      return { state: 'linked' };
  }
  return resolveDestination(records, identity, organizationId);
}

function resolveDestination([org, member, storage, hierarchy, memberStorage], identity, organizationId) {
  if (org?.id !== organizationId || !mayReadPublishedProfile(identity, org, member)) throw new Error('forbidden');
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
