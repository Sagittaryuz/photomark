import { checkGoogleDriveFolderAccess } from './business-google-drive-access.mjs';
import { ownerArchiveContext, selectLegacy } from './business-owner-archive.mjs';
import { approvedLegacyProfileID, reviewed } from './business-owner-snapshot.mjs';

const drive = 'https://www.googleapis.com/drive/v3/files';
const fields = 'id,name,mimeType,parents,trashed,shared,ownedByMe,owners(permissionId),driveId,capabilities(canDownload),size,sha256Checksum,appProperties';
const deny = () => { throw new Error('forbidden'); };
const unavailable = () => { throw new Error('storage-unavailable'); };

export async function fingerprint(file) {
  const bytes = new TextEncoder().encode(JSON.stringify([file.id, file.name, String(file.size)]));
  const hash = await crypto.subtle.digest('SHA-256', bytes);
  return Array.from(new Uint8Array(hash), n => n.toString(16).padStart(2,'0')).join('');
}

// No arbitrary paths, provider credentials or owner selectors from the request.
export function privateArchiveReader({ transaction, authorize, fetchImpl = fetch, snapshot = reviewed, binding, legacyProfileID = approvedLegacyProfileID }) {
  return async (identity, orgID, selection = null) => {
    const context = () => transaction(tx => ownerArchiveContext(tx, identity, orgID, binding, legacyProfileID));
    const current = await context();
    const { scope } = current;
    const account = await authorize(current);
    if (account.providerAccountId !== scope.accountID || account.ownerPermissionId !== scope.permissionID) deny();
    const headers = { authorization: 'Bearer ' + account.accessToken };
    const checkFolder = () => checkGoogleDriveFolderAccess({ accessToken:account.accessToken,
      folderId:scope.folderID, expectedParentId:scope.parentID, ownerPermissionId:scope.permissionID, fetchImpl });
    const get = async url => {
      const result = await fetchImpl(url, { headers, redirect:'manual', signal:AbortSignal.timeout(30000) });
      if (result.status !== 200) unavailable();
      return result;
    };
    await checkFolder();
    if (!selection) {
      const all = [], seen = new Set();
      const query = new URLSearchParams({ q:"'" + scope.folderID + "' in parents and trashed = false and mimeType = 'image/jpeg'",
        fields:'nextPageToken,incompleteSearch,files(' + fields + ',imageMediaMetadata(location(latitude,longitude)))', pageSize:'1000', spaces:'drive' });
      for (;;) {
        const page = await (await get(drive+'?'+query)).json();
        if (page.incompleteSearch || !Array.isArray(page.files) || page.files.length > 1000) unavailable();
        all.push(...page.files);
        if (!page.nextPageToken) break;
        if (typeof page.nextPageToken !== 'string' || seen.has(page.nextPageToken) || seen.size >= 19) unavailable();
        seen.add(page.nextPageToken);
        query.set('pageToken',page.nextPageToken);
      }
      const locations = new Map(all.map(file => [file.id, file.imageMediaMetadata?.location]));
      const photos = [];
      for (const item of selectLegacy(scope,all)) {
        const { id, fileID, bytes, sha256, createdAt } = item;
        if (!snapshot.has(await fingerprint({id:fileID, name:item.name, size:bytes}))) continue;
        const location = locations.get(fileID);
        const latitude = location?.latitude, longitude = location?.longitude;
        const valid = Number.isFinite(latitude) && Math.abs(latitude) <= 90 &&
          Number.isFinite(longitude) && Math.abs(longitude) <= 180;
        photos.push({id,fileID,bytes,sha256,createdAt,...(valid ? {location:{latitude,longitude}} : {})});
      }
      await checkFolder();
      await context();
      return { photos };
    }
    const { id, fileID, sha256, thumbnail } = selection;
    if (typeof fileID !== 'string' || !/^[\w-]{1,128}$/.test(fileID) || typeof thumbnail !== 'boolean') deny();
    const base = drive+'/'+fileID;
    const checkFile = async () => {
      const file = await (await get(base+'?fields='+encodeURIComponent(fields+',thumbnailLink'))).json();
      const [item] = selectLegacy(scope,[file]);
      if (!item || item.id !== id || item.fileID !== fileID || item.sha256 !== sha256 ||
          !snapshot.has(await fingerprint(file))) deny();
      return file;
    };
    const file = await checkFile();
    let url = base+'?alt=media';
    if (thumbnail) {
      const link = new URL(file.thumbnailLink);
      if (link.protocol !== 'https:' || !/^lh[0-9]+\.googleusercontent\.com$/.test(link.hostname) ||
          link.username || link.password || link.port || link.hash) deny();
      url = link.href;
    }
    const response = await get(url);
    try {
      if (!response.body || !/^image\/jpeg(?:\s*;|\s*$)/i.test(response.headers.get('content-type') ?? '')) unavailable();
      await checkFile();
      await checkFolder();
      await context();
      return response.body;
    } catch (error) {
      await response.body?.cancel().catch(() => {});
      throw error;
    }
  };
}
