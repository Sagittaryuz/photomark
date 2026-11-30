import { checkGoogleDriveFolderAccess } from './business-google-drive-access.mjs';
import { createGoogleDrivePrivateFolder } from './business-google-drive-folder.mjs';

/** Prepare or recover a member folder without sharing it. The caller holds a
 * persisted lease and must commit the returned ID before attempting a grant. */
export async function prepareGoogleMemberFolder({ accessToken, parentId, parentParentId, ownerPermissionId,
  memberPermissionId, name, marker, knownFolderId, allowReadOnlyGrant = false, fetchImpl = fetch }) {
  const validId = value => typeof value === 'string' && /^[A-Za-z0-9_-]{1,256}$/.test(value);
  const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
  if (!validId(parentId) || !validId(parentParentId) || !validId(ownerPermissionId) || !validId(memberPermissionId) ||
      ownerPermissionId === memberPermissionId || typeof allowReadOnlyGrant !== 'boolean' || (knownFolderId !== undefined && !validId(knownFolderId)) ||
      typeof accessToken !== 'string' || !accessToken || accessToken.length > 16384 || typeof name !== 'string' ||
      !name.trim() || name.length > 200 || /[\x00-\x1f\x7f/\\]/.test(name) || typeof marker !== 'string' || !uuid.test(marker))
    throw new Error('invalid-storage-configuration');

  if (!knownFolderId) {
    const result = await createGoogleDrivePrivateFolder({ accessToken, parentId, parentParentId, ownerPermissionId, name, marker, fetchImpl });
    return { folderId: result.folderId, shared: false };
  }

  // Even a persisted ID is not enough: verify it still belongs to this member
  // and parent before considering a previous grant safe to resume.
  const url = new URL(`https://www.googleapis.com/drive/v3/files/${encodeURIComponent(knownFolderId)}`);
  url.searchParams.set('fields', 'id,name,mimeType,parents,appProperties,trashed');
  let folder;
  try {
    const response = await fetchImpl(url.toString(), { headers: { authorization: `Bearer ${accessToken}` },
      redirect: 'manual', signal: AbortSignal.timeout(15000) });
    if (response.status !== 200) throw new Error('upstream');
    folder = await response.json();
  } catch { throw new Error('storage-unavailable'); }
  if (!folder || folder.id !== knownFolderId || folder.name !== name.trim() || folder.mimeType !== 'application/vnd.google-apps.folder' ||
      folder.trashed !== false || !Array.isArray(folder.parents) || folder.parents.length !== 1 || folder.parents[0] !== parentId ||
      folder.appProperties?.photomarkMarker !== marker.toLowerCase()) throw new Error('unsafe-google-folder');
  await checkGoogleDriveFolderAccess({ accessToken, folderId: parentId, expectedParentId: parentParentId, ownerPermissionId, fetchImpl });
  const shared = { accessToken, folderId: knownFolderId, expectedParentId: parentId, ownerPermissionId, fetchImpl };
  try {
    await checkGoogleDriveFolderAccess({ ...shared, memberPermissionId, ...(!allowReadOnlyGrant ? { requiredMemberRole: 'writer' } : {}) });
    return { folderId: knownFolderId, shared: true };
  } catch (error) {
    if (error?.message !== 'unsafe-google-folder') throw error;
  }
  await checkGoogleDriveFolderAccess({ ...shared, requireNoReshare: true });
  return { folderId: knownFolderId, shared: false };
}
