import { ownerArchiveContext } from './business-owner-archive.mjs';
import { checkGoogleDriveFolderAccess } from './business-google-drive-access.mjs';
import { googleDriveUploadSessionURL, sendGoogleDriveChunk } from './business-google-drive-upload.mjs';
import { mayManage } from './business-policy.mjs';

const deny = () => { throw new Error('forbidden'); };
const fail = () => { throw new Error('storage-unavailable'); };
const base = 'https://www.googleapis.com/drive/v3/files';
const valid = id => typeof id === 'string' && /^[\w-]{1,128}$/.test(id);
const hash = async bytes => Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256', bytes)),
  x => x.toString(16).padStart(2,'0')).join('');

// This destination is the reviewed owner's private folder only. No team
// capture, legacy manifest entry, RDO event or ACL mutation is created.
export function privateCopy({ transaction, authorize, fetchImpl = fetch, binding }) {
  return async (identity, org, action, digest, bytes) => {
    const context = async tx => {
      const current = await ownerArchiveContext(tx, identity, org, binding);
      const member = await tx.membership(org, identity.uid);
      if (!mayManage(identity, await tx.organization(org), member) || member.revocationState === 'pending') deny();
      return current;
    };
    const current = await transaction(context);
    const { scope } = current;
    const account = await authorize(current);
    if (account.providerAccountId !== scope.accountID || account.ownerPermissionId !== scope.permissionID) deny();
    const headers = {authorization:'Bearer '+account.accessToken};
    const request = (url, options = {}) => fetchImpl(url, {headers, redirect:'manual', signal:AbortSignal.timeout(20000), ...options});
    const check = async () => {
      await checkGoogleDriveFolderAccess({ accessToken:account.accessToken, folderId:scope.folderID,
        expectedParentId:scope.parentID, ownerPermissionId:scope.permissionID, requireWrite:true, fetchImpl });
      await transaction(context);
    };
    await check();
    if (action === 'capability') return { audience:'owner', writable:true };
    if (!/^[a-f0-9]{64}$/.test(digest) || !['verify','confirmed-owner-copy'].includes(action)) deny();
    const key = await hash(new TextEncoder().encode(JSON.stringify([scope.ownerID,scope.folderID,digest])));
    const lookup = async tx => {
      await context(tx);
      return tx.privateCopy(org,key);
    };
    let record = await transaction(lookup);
    const inspect = async () => {
      if (!record) return false;
      if (!valid(record.id) || record.key !== key) deny();
      const response = await request(base+'/'+record.id+'?fields='+encodeURIComponent(
        'id,mimeType,parents,shared,trashed,driveId,ownedByMe,owners(permissionId),size,sha256Checksum,capabilities(canDownload),appProperties'));
      if (response.status === 404) return false;
      if (!response.ok) fail();
      const f = await response.json();
      if (f.id !== record.id || f.sha256Checksum !== digest || Number(f.size) !== record.bytes ||
          f.appProperties?.photomarkPrivateCopy !== key || f.mimeType !== 'image/jpeg' || f.trashed !== false ||
          f.shared !== false || f.driveId || f.ownedByMe !== true || f.capabilities?.canDownload !== true ||
          f.owners?.length !== 1 || f.owners[0].permissionId !== scope.permissionID ||
          f.parents?.length !== 1 || f.parents[0] !== scope.folderID) deny();
      await check();
      return true;
    };
    const receipt = () => ({verified:true,sha256:digest,bytes:record.bytes});
    if (await inspect()) return receipt();
    if (action === 'verify') return {verified:false};
    if (!(bytes instanceof Uint8Array) || bytes.length < 4 || bytes.length > 20000000 ||
        bytes[0] !== 255 || bytes[1] !== 216 || bytes[2] !== 255 || await hash(bytes) !== digest) deny();
    if (!record) {
      const response = await request(base+'/generateIds?count=1&space=drive');
      if (!response.ok) fail();
      const id = (await response.json()).ids?.[0];
      if (!valid(id)) fail();
      record = await transaction(async tx => {
        const prior = await lookup(tx);
        if (prior) return prior;
        const entry = { id, key, bytes:bytes.length };
        await tx.reservePrivateCopy(org,entry);
        return entry;
      });
    }
    if (!valid(record.id) || record.key !== key || record.bytes !== bytes.length) deny();
    await check();
    const start = await request('https://www.googleapis.com/upload/drive/v3/files?uploadType=resumable', {
      method:'POST', headers:{...headers,'content-type':'application/json','x-upload-content-type':'image/jpeg',
        'x-upload-content-length':String(bytes.length)},
      body:JSON.stringify({ id:record.id, name:'Photomark-'+record.id+'.jpg', parents:[scope.folderID],
        mimeType:'image/jpeg', appProperties:{photomarkPrivateCopy:key} })
    });
    if (start.status === 200) {
      const session = googleDriveUploadSessionURL(start.headers.get('location'));
      await check();
      const sent = await sendGoogleDriveChunk({session,offset:0,totalBytes:bytes.length,bytes,fetchImpl});
      if (!sent.complete || sent.fileId !== record.id) fail();
    } else if (start.status !== 409) fail();
    if (!await inspect()) fail();
    return receipt();
  };
}
