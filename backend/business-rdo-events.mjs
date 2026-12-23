// A hint, not an authorization to inspect or send a photo. The receiving Dot
// independently checks Drive membership, content, RDO history and receipt.
const id = value => typeof value === 'string' && /^[A-Za-z0-9_-]{1,160}$/.test(value);
const validBridge = value => typeof value === 'string' && /^https:\/\/[a-z0-9-]+\.[a-z0-9-]+\.chatgpt\.site\/webhook\/photo$/.test(value);
export function createRdoNotifier({ ownerEmail, folderID, serviceToken, bridgeURL, fetchImpl = fetch }) {
  return async (identity, payload) => {
    if (identity?.emailVerified !== true || identity?.email?.trim().toLowerCase() !== ownerEmail)
      throw new Error('forbidden');
    if (!id(folderID) || !validBridge(bridgeURL) || typeof serviceToken !== 'string' || !serviceToken)
      throw new Error('rdo-events-unavailable');
    if (!payload || Object.keys(payload).sort().join(',') !== 'driveFileID,folderID,photoID' ||
        !id(payload.photoID) || !id(payload.driveFileID) || payload.folderID !== folderID)
      throw new Error('forbidden');
    const res = await fetchImpl(bridgeURL, {
      method: 'POST', redirect: 'error', signal: AbortSignal.timeout(10000),
      headers: { 'content-type': 'application/json', 'OAI-Sites-Authorization': 'Bearer ' + serviceToken },
      body: JSON.stringify({ photo_id: payload.photoID, drive_file_id: payload.driveFileID })
    });
    if (!res.ok) throw new Error('rdo-events-unavailable');
    const receipt = await res.json();
    if (!receipt || receipt.failed !== 0 || (receipt.accepted ?? 0) + (receipt.duplicate ?? 0) < 1)
      throw new Error('rdo-events-unavailable');
    return { accepted: true };
  };
}
