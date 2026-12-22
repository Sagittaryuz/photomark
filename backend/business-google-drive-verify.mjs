import { checkGoogleDriveFolderAccess } from './business-google-drive-access.mjs';

/** Confirm a binary belongs to the expected private member folder and matches its bytes. */
export async function verifyGoogleDriveUpload({ accessToken, fileId, folderId, parentId, ownerPermissionId, memberPermissionId, expectedBytes, expectedSha256, marker, expectedMimeType, allowPrivateFolder = false, fetchImpl = fetch }) {
  const validId = value => typeof value === 'string' && /^[A-Za-z0-9_-]{1,256}$/.test(value);
  if (!validId(fileId) || !Number.isSafeInteger(expectedBytes) || expectedBytes <= 0 ||
      typeof expectedSha256 !== 'string' || !/^[0-9a-f]{64}$/i.test(expectedSha256) ||
      typeof marker !== 'string' || !/^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(marker)) throw new Error('invalid-upload-verification');
  if (typeof allowPrivateFolder !== 'boolean') throw new Error('invalid-upload-verification');
  const folder = { accessToken, folderId, expectedParentId: parentId, ownerPermissionId, fetchImpl };
  try {
    await checkGoogleDriveFolderAccess({ ...folder, memberPermissionId, requiredMemberRole: 'writer' });
  } catch (error) {
    if (!allowPrivateFolder || !memberPermissionId || error?.message !== 'unsafe-google-folder') throw error;
    await checkGoogleDriveFolderAccess({ ...folder, requireNoReshare: true });
  }
  const url = new URL(`https://www.googleapis.com/drive/v3/files/${encodeURIComponent(fileId)}`);
  url.searchParams.set('fields', 'id,mimeType,parents,trashed,size,sha256Checksum,appProperties');
  let file;
  try {
    const response = await fetchImpl(url.toString(), { redirect: 'manual', signal: AbortSignal.timeout(15000), headers: { authorization: `Bearer ${accessToken}` } });
    if (response.status !== 200) throw new Error('upstream');
    file = await response.json();
  } catch { throw new Error('upload-verification-unavailable'); }
  const permittedTypes = ['image/jpeg', 'image/heic', 'image/heif', 'image/png', 'video/quicktime'];
  if (expectedMimeType !== undefined && !permittedTypes.includes(expectedMimeType)) throw new Error('invalid-upload-verification');
  if (!file || file.id !== fileId || file.trashed !== false || !permittedTypes.includes(file.mimeType) ||
      (expectedMimeType !== undefined && file.mimeType !== expectedMimeType) || (expectedMimeType === undefined && file.mimeType === 'video/quicktime') ||
      !Array.isArray(file.parents) || file.parents.length !== 1 || file.parents[0] !== folderId || file.size !== String(expectedBytes) ||
      typeof file.sha256Checksum !== 'string' || file.sha256Checksum.toLowerCase() !== expectedSha256.toLowerCase() ||
      file.appProperties?.photomarkMarker !== marker.toLowerCase()) throw new Error('upload-integrity-mismatch');
  return { verified: true, fileId };
}

/** A missing match remains uncertain; the caller must not immediately start another upload. */
export async function findVerifiedGoogleDriveUpload({ accessToken, folderId, parentId, ownerPermissionId, memberPermissionId, expectedBytes, expectedSha256, marker, expectedMimeType, fetchImpl = fetch }) {
  if (typeof folderId !== 'string' || !/^[A-Za-z0-9_-]{1,256}$/.test(folderId) || typeof marker !== 'string' ||
      !/^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(marker)) throw new Error('invalid-upload-verification');
  await checkGoogleDriveFolderAccess({ accessToken, folderId, expectedParentId: parentId, ownerPermissionId, memberPermissionId, requiredMemberRole: 'writer', fetchImpl });
  const url = new URL('https://www.googleapis.com/drive/v3/files');
  url.searchParams.set('q', `'${folderId}' in parents and trashed = false and appProperties has { key='photomarkMarker' and value='${marker.toLowerCase()}' }`);
  url.searchParams.set('fields', 'nextPageToken,files(id)');
  url.searchParams.set('pageSize', '100');
  let listing;
  try {
    const response = await fetchImpl(url.toString(), { redirect: 'manual', signal: AbortSignal.timeout(15000), headers: { authorization: `Bearer ${accessToken}` } });
    if (response.status !== 200) throw new Error('upstream');
    listing = await response.json();
  } catch { throw new Error('upload-verification-unavailable'); }
  if (!listing || !Array.isArray(listing.files) || listing.nextPageToken || listing.files.length > 1) throw new Error('upload-verification-ambiguous');
  if (!listing.files.length) return { state: 'unconfirmed' };
  const result = await verifyGoogleDriveUpload({ accessToken, fileId: listing.files[0]?.id, folderId, parentId, ownerPermissionId,
    memberPermissionId, expectedBytes, expectedSha256, marker, expectedMimeType, fetchImpl });
  return { state: 'verified', fileId: result.fileId };
}
