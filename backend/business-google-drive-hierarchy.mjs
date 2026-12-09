import { checkGoogleDriveRootAccess } from './business-google-drive-access.mjs';
import { createGoogleDrivePrivateFolder } from './business-google-drive-folder.mjs';

/**
 * Prepare a private Imagens/Photomark/member hierarchy. The caller must first
 * persist distinct creation markers and hold the organization's provisioning
 * lease. No existing folder is renamed, moved or granted access here.
 */
export async function prepareGoogleDriveHierarchy({ accessToken, ownerPermissionId, memberName,
  imagesMarker, photomarkMarker, memberMarker, organizationName, organizationMarker, fetchImpl = fetch,
  checkRoot = checkGoogleDriveRootAccess, createFolder = createGoogleDrivePrivateFolder }) {
  const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
  const v2 = organizationMarker !== undefined;
  const validName = value => typeof value === 'string' && !!value.trim() && value.length <= 200 && !/[\x00-\x1f\x7f/\\]/.test(value);
  const markers = [imagesMarker, photomarkMarker, memberMarker, ...(v2 ? [organizationMarker] : [])];
  if (markers.some(marker => typeof marker !== 'string' || !uuid.test(marker)) ||
      new Set(markers.map(marker => marker.toLowerCase())).size !== markers.length ||
      !validName(memberName) || (v2 && !validName(organizationName))) throw new Error('invalid-storage-configuration');

  // drive.file does not require access to metadata of the user's My Drive root.
  // Google resolves the root alias; the new app-owned child must still pass a full ACL check.
  const root = v2 ? { folderId: 'root' } : await checkRoot({ accessToken, ownerPermissionId, fetchImpl });
  const shared = { accessToken, ownerPermissionId, fetchImpl };
  const images = await createFolder({ ...shared, parentId: root.folderId, parentIsRoot: true,
    name: 'Imagens', marker: imagesMarker, ...(v2 ? { implicitRoot: true } : {}) });
  const rootId = v2 ? images.rootId : root.folderId;
  const photomark = await createFolder({ ...shared, parentId: images.folderId, parentParentId: rootId,
    name: 'Photomark', marker: photomarkMarker });
  const org = v2 ? await createFolder({ ...shared, parentId: photomark.folderId, parentParentId: images.folderId,
    name: organizationName.trim(), marker: organizationMarker }) : photomark;
  const member = await createFolder({ ...shared, parentId: org.folderId, parentParentId: v2 ? photomark.folderId : images.folderId,
    name: memberName.trim(), marker: memberMarker });
  return { rootId, imagesId: images.folderId, parentId: org.folderId, folderId: member.folderId,
    ...(v2 ? { photomarkId: photomark.folderId } : {}) };
}
