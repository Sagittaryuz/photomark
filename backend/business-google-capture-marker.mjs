/** Stable opaque marker for one exact organization's author, capture and
 * variant. Original and stamped files must never resolve to the same marker. */
export async function googleCaptureMarker({ organizationId, authorId, captureId, variant }) {
  const segment = value => typeof value === 'string' && /^[A-Za-z0-9_-]{1,128}$/.test(value);
  const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
  if (!segment(organizationId) || !segment(authorId) || typeof captureId !== 'string' || !uuid.test(captureId) ||
      !['original', 'stamped'].includes(variant)) throw new Error('invalid-capture-marker');
  const parts = ['photomark-google-capture-v1', organizationId, authorId, captureId.toLowerCase(), variant];
  const message = parts.map(part => `${new TextEncoder().encode(part).length}:${part}`).join('');
  const bytes = new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(message)));
  bytes[6] = (bytes[6] & 15) | 64;
  bytes[8] = (bytes[8] & 63) | 128;
  const hex = Array.from(bytes.slice(0, 16), byte => byte.toString(16).padStart(2, '0')).join('');
  return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20)}`;
}
