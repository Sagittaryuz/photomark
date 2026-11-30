import { checkGoogleDriveRootAccess } from './business-google-drive-access.mjs';
import { createGoogleDrivePrivateFolder } from './business-google-drive-folder.mjs';

/**
 * Prepare a private Imagens/Photomark/member hierarchy. The caller must first
 * persist distinct creation markers and hold the organization's provisioning
 * lease. No existing folder is renamed, moved or granted access here.
 */
export async function prepareGoogleDriveHierarchy({ accessToken, ownerPermissionId, memberName,
  imagesMarker, photomarkMarker, memberMarker, fetchImpl = fetch,
  checkRoot = checkGoogleDriveRootAccess, createFolder = createGoogleDrivePrivateFolder }) {
  const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
  const markers = [imagesMarker, photomarkMarker, memberMarker];
  if (markers.some(marker => typeof marker !== 'string' || !uuid.test(marker)) ||
      new Set(markers.map(marker => marker.toLowerCase())).size !== markers.length ||
      typeof memberName !== 'string' || !memberName.trim() || memberName.length > 200 ||
      /[\x00-\x1f\x7f/\\]/.test(memberName)) throw new Error('invalid-storage-configuration');

  const root = await checkRoot({ accessToken, ownerPermissionId, fetchImpl });
  const shared = { accessToken, ownerPermissionId, fetchImpl };
  const images = await createFolder({ ...shared, parentId: root.folderId, parentIsRoot: true,
    name: 'Imagens', marker: imagesMarker });
  const photomark = await createFolder({ ...shared, parentId: images.folderId, parentParentId: root.folderId,
    name: 'Photomark', marker: photomarkMarker });
  const member = await createFolder({ ...shared, parentId: photomark.folderId, parentParentId: images.folderId,
    name: memberName.trim(), marker: memberMarker });
  return { rootId: root.folderId, imagesId: images.folderId, parentId: photomark.folderId, folderId: member.folderId };
}
