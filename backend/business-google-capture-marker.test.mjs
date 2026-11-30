import test from 'node:test';
import assert from 'node:assert/strict';
import { googleCaptureMarker } from './business-google-capture-marker.mjs';

const base = { organizationId: 'organization', authorId: 'user', captureId: 'b629f019-6c87-4b95-adcc-c873c96937c5', variant: 'original' };
test('marker is reproducible and separates file variants, users and organizations', async () => {
  const first = await googleCaptureMarker(base);
  assert.match(first, /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/);
  assert.equal(await googleCaptureMarker({ ...base, captureId: base.captureId.toUpperCase() }), first);
  assert.notEqual(await googleCaptureMarker({ ...base, variant: 'stamped' }), first);
  assert.notEqual(await googleCaptureMarker({ ...base, authorId: 'another-user' }), first);
  assert.notEqual(await googleCaptureMarker({ ...base, organizationId: 'other-org' }), first);
});
test('rejects malformed identities before deriving a marker', async () => {
  for (const change of [{ organizationId: '../other' }, { authorId: '' }, { captureId: 'not-a-uuid' }, { variant: 'other' }])
    await assert.rejects(googleCaptureMarker({ ...base, ...change }), /invalid-capture-marker/);
});
