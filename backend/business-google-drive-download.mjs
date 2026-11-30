import { verifyGoogleDriveUpload } from './business-google-drive-verify.mjs';

/** Caller must authorize the requester before and after preparing this stream. */
export async function openGoogleDrivePhoto({ accessToken, fileId, folderId, parentId, ownerPermissionId, memberPermissionId, expectedBytes, expectedSha256, marker, thumbnail = false, fetchImpl = fetch }) {
  if (typeof thumbnail !== 'boolean') throw new Error('invalid-request');
  await verifyGoogleDriveUpload({ accessToken, fileId, folderId, parentId, ownerPermissionId, memberPermissionId, expectedBytes, expectedSha256, marker,
    allowPrivateFolder: true, fetchImpl });
  const base = `https://www.googleapis.com/drive/v3/files/${encodeURIComponent(fileId)}`;
  const headers = { authorization: `Bearer ${accessToken}` };
  const metadataURL = new URL(base);
  metadataURL.searchParams.set('fields', 'id,capabilities(canDownload),thumbnailLink');
  let metadata;
  try {
    const response = await fetchImpl(metadataURL.toString(), { headers, redirect: 'manual', signal: AbortSignal.timeout(15000) });
    if (response.status !== 200) throw new Error('upstream');
    metadata = await response.json();
  } catch { throw new Error('storage-unavailable'); }
  if (metadata?.id !== fileId || metadata.capabilities?.canDownload !== true) throw new Error('storage-unavailable');
  if (thumbnail) {
    let url;
    try { url = new URL(metadata.thumbnailLink); } catch { throw new Error('thumbnail-unavailable'); }
    // Do not send an OAuth bearer credential to a provider-supplied arbitrary
    // URL or follow redirects. Refuse unknown hosts rather than leak a token.
    if (url.protocol !== 'https:' || !/^lh[0-9]+\.googleusercontent\.com$/i.test(url.hostname) ||
        url.username || url.password || url.port || url.hash) throw new Error('thumbnail-unavailable');
    let preview;
    try { preview = await fetchImpl(url.toString(), { headers, redirect: 'manual', signal: AbortSignal.timeout(15000) }); }
    catch { throw new Error('thumbnail-unavailable'); }
    if (preview.status !== 200 || !preview.body || !/^image\/jpeg(?:\s*;|\s*$)/i.test(preview.headers?.get('content-type') ?? ''))
      throw new Error('thumbnail-unavailable');
    return preview.body;
  }
  const contentURL = new URL(base);
  contentURL.searchParams.set('alt', 'media');
  let response;
  try { response = await fetchImpl(contentURL.toString(), { headers, redirect: 'manual', signal: AbortSignal.timeout(30000) }); }
  catch { throw new Error('storage-unavailable'); }
  if (response.status !== 200 || !response.body) throw new Error('storage-unavailable');
  return response.body;
}
