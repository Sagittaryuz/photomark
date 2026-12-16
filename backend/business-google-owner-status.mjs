import { googleOwnerStorageContext, validateGoogleHierarchyIDs } from './business-google-capture-context.mjs';
import { checkGoogleDriveFolderAccess } from './business-google-drive-access.mjs';

// A status read must never provision a new folder, select a provider or change
// a credential. Verify Drive outside the transaction, then recheck ownership.
export function googleOwnerStatus({ transaction, authorize, fetchImpl = fetch }) {
  return async (identity, organizationId) => {
    const read = () => transaction(tx => googleOwnerStorageContext(tx, identity, organizationId));
    const saved = await read();
    if (saved.state) return { state: saved.state };
    const { storage, folderId, parentId } = saved;
    validateGoogleHierarchyIDs(saved.hierarchy);
    const account = await authorize({ scope: { orgID: organizationId, ownerID: identity.uid }, storage });
    if (account.providerAccountId !== storage.providerAccountId || account.ownerPermissionId !== storage.ownerPermissionId)
      throw new Error('provider-identity-mismatch');
    try {
      await checkGoogleDriveFolderAccess({ accessToken: account.accessToken, folderId, expectedParentId: parentId,
        ownerPermissionId: storage.ownerPermissionId, requireWrite: true, fetchImpl });
    } catch (error) {
      if (['unsafe-google-folder', 'forbidden'].includes(error?.message)) throw new Error('google-folder-restricted');
      throw error;
    }
    const current = await read();
    if (current.folderId !== folderId || current.parentId !== parentId ||
        current.storage.providerAccountId !== storage.providerAccountId ||
        current.storage.ownerPermissionId !== storage.ownerPermissionId ||
        current.org.storageProvider !== saved.org.storageProvider) throw new Error('storage-configuration-changed');
    validateGoogleHierarchyIDs(current.hierarchy);
    return { state: current.org.storageProvider === 'googleDrive' ? 'active' : 'available' };
  };
}
