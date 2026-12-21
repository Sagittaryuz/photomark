import { googleCaptureDestination } from './business-google-capture-context.mjs';

// One explicitly reviewed migration. No provider IDs, email or filenames in source.
// A new account, folder, profile or organization requires a separate review.
import { approvedBinding, approvedLegacyProfileID } from './business-owner-snapshot.mjs';
const uuid = '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}';
const pattern = new RegExp('^(?:\\d{2}-\\d{2}-\\d{4} - OneDrive - \\d{2}-\\d{2}-\\d{2} - )?(' +
  uuid + ')\\.(\\d{10})\\.(' + uuid + ')\\.([A-Za-z0-9_-]+)-stamped\\.jpg$', 'i');

export async function scopeDigest(scope) {
  const bytes = new TextEncoder().encode(JSON.stringify([scope.orgID, scope.ownerID, scope.accountID,
    scope.permissionID, scope.parentID, scope.folderID, scope.profileID]));
  return Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256', bytes)), n => n.toString(16).padStart(2, '0')).join('');
}

export async function ownerArchiveContext(tx, identity, orgID, expected = approvedBinding, legacyProfileID = null) {
  if (!expected) throw new Error('forbidden');
  const destination = await googleCaptureDestination(tx, identity, orgID);
  const scope = await reviewedOwnerScope(destination, await tx.latestProfile(orgID), identity, orgID, expected, legacyProfileID);
  if (!scope) throw new Error('forbidden');
  return { scope, storage:destination.storage };
}

// Reuse the destination already verified by googleCaptureDestination in the organization list.
// Corrupt or missing legacy data must never make the regular organization menu unavailable.
export async function reviewedOwnerScope(destination, profile, identity, orgID, expected = approvedBinding, legacyProfileID = null) {
  if (!expected || !identity?.uid || identity.emailVerified !== true) return null;
  const { org, member, storage, folderId, parentId } = destination;
  // The reviewed archive stays in its original Google folder even if future
  // captures use another provider. Its complete owner binding still applies.
  if (org.id !== orgID || member.role !== 'owner' ||
      org.ownerId !== identity.uid || member.revocationState === 'pending' || profile?.organizationId !== orgID) return null;
  let layout;
  try { layout = JSON.parse(profile.layoutJSON); } catch { return null; }
  const validID = new RegExp('^' + uuid + '$', 'i');
  if (typeof layout?.id !== 'string' || !validID.test(layout.id)) return null;
  const archivedProfileID = legacyProfileID ?? layout.id;
  if (typeof archivedProfileID !== 'string' || !validID.test(archivedProfileID)) return null;
  const scope = { orgID, ownerID: identity.uid, accountID: storage.providerAccountId,
    permissionID: storage.ownerPermissionId, parentID: parentId, folderID: folderId, profileID: archivedProfileID.toLowerCase() };
  return await scopeDigest(scope) === expected ? scope : null;
}

// The published layout can be replaced without changing the reviewed archive.
// The same complete binding must still match the owner, account and private folder.
export function reviewedOwnerReadScope(destination, profile, identity, orgID) {
  return reviewedOwnerScope(destination, profile, identity, orgID, approvedBinding, approvedLegacyProfileID);
}

// Collect across ALL pages before resolving conflicts. Only a repeated observation
// of the same Drive object and revision is idempotent. Never choose a duplicate by date.
export function selectLegacy(scope, files) {
  const captures = new Map(), remote = new Map(), conflicts = new Set();
  for (const file of files) {
    const match = typeof file.name === 'string' && pattern.exec(file.name);
    if (!match || match[3].toLowerCase() !== scope.profileID ||
        typeof file.id !== 'string' || !/^[\w-]{1,128}$/.test(file.id) ||
        file.mimeType !== 'image/jpeg' || file.trashed !== false || file.shared !== false || file.ownedByMe !== true ||
        file.owners?.length !== 1 || file.owners[0].permissionId !== scope.permissionID ||
        file.capabilities?.canDownload !== true || file.driveId || file.appProperties?.photomarkMarker ||
        !Array.isArray(file.parents) || file.parents.length !== 1 || file.parents[0] !== scope.folderID ||
        !/^[a-f0-9]{64}$/.test(file.sha256Checksum ?? '') || !/^[1-9]\d{0,7}$/.test(file.size) ||
        Number(file.size) > 80000000) continue;
    const id = match[1].toLowerCase();
    const item = { id, fileID: file.id, name: file.name, bytes: Number(file.size), sha256: file.sha256Checksum,
      createdAt: Number(match[2]) * 1000 };
    const previous = remote.get(file.id);
    if (previous && JSON.stringify(previous) !== JSON.stringify(item)) {
      conflicts.add(previous.id); conflicts.add(id);
    }
    remote.set(file.id, item);
    if (captures.has(id) && captures.get(id).fileID !== file.id) conflicts.add(id);
    captures.set(id, item);
  }
  for (const id of conflicts) captures.delete(id);
  return [...captures.values()].sort((a, b) => a.createdAt - b.createdAt || a.id.localeCompare(b.id));
}
