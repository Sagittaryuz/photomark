import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createBusinessHandler } from './business-http.mjs';

const request = (path, body, token = 'valid.token') => new Request(`https://example.test${path}`, {
  method: 'POST', headers: { authorization: `Bearer ${token}`, 'content-type': 'application/json',
    'content-length': String(new TextEncoder().encode(body).length) }, body,
});

test('hybrid map migration requires authentication and accepts no caller-supplied layout', async () => {
  let calls = 0;
  const handler = createBusinessHandler({ preAuthLimit: async () => true,
    authenticate: async token => token === 'valid.token' ? { uid: 'owner' } : null,
    rateLimit: async () => true, serviceForIdentity: identity => ({ migrateHybridMapDefault: async (_, org) => {
      assert.equal(identity.uid, 'owner'); assert.equal(org, 'org'); calls++; return { versionId: 'v2' };
    } }) });
  const path = '/v1/organizations/org/profile/hybrid-default';
  assert.equal((await handler(request(path, '{}', 'bad'))).status, 401);
  assert.equal((await handler(request(path, '{"layoutJSON":"{}"}'))).status, 400);
  assert.equal((await handler(request(path, '{}'))).status, 200);
  assert.equal(calls, 1);
});

test('uses the verified identity and never accepts a client-supplied role', async () => {
  const handler = createBusinessHandler({ preAuthLimit: async () => true, authenticate: async token => token === 'valid.token' ? { uid: 'owner' } : null,
    rateLimit: async uid => uid === 'owner', serviceForIdentity: identity => ({
      invite: async (_, org, email) => ({ owner: identity.uid, org, email }),
    }) });
  const result = await handler(request('/v1/organizations/org/invitations', JSON.stringify({ email: 'a@example.com' })));
  assert.equal(result.status, 201);
  assert.equal((await result.json()).owner, 'owner');
  assert.equal((await handler(request('/v1/organizations/org/invitations', JSON.stringify({ email: 'a@example.com', role: 'owner' })))).status, 400);
  assert.equal((await handler(request('/v1/organizations/org/invitations', '{}', 'bad'))).status, 401);
});

test('fails closed when the limiter is unavailable or the body is oversized', async () => {
  let called = false;
  const handler = createBusinessHandler({ preAuthLimit: async () => true, authenticate: async () => ({ uid: 'owner' }),
    rateLimit: async () => { throw new Error('offline'); }, serviceForIdentity: () => { called = true; } });
  assert.equal((await handler(request('/v1/organizations/org/invitations', '{}'))).status, 503);
  assert.equal(called, false);
  const active = createBusinessHandler({ preAuthLimit: async () => true, authenticate: async () => ({ uid: 'owner' }), rateLimit: async () => true, serviceForIdentity: () => ({}) });
  assert.equal((await active(request('/v1/organizations/org/invitations', 'x'.repeat(4097)))).status, 413);
});

test('Microsoft mailbox connection requires authentication and accepts only a credential', async () => {
  let calls = 0;
  const handler = createBusinessHandler({ preAuthLimit: async () => true,
    authenticate: async token => token === 'valid.token' ? { uid: 'owner' } : null,
    rateLimit: async () => true, serviceForIdentity: identity => ({ connectMicrosoftMail: async (_, org, token) => {
      calls++; assert.equal(identity.uid, 'owner'); assert.equal(org, 'org'); assert.equal(token, 'test-token');
      return { connected: true };
    } }) });
  const path = '/v1/organizations/org/mail/microsoft/connect';
  assert.equal((await handler(request(path, '{"refreshToken":"test-token"}', 'bad'))).status, 401);
  assert.equal((await handler(request(path, '{"refreshToken":"test-token","role":"owner"}'))).status, 400);
  assert.equal((await handler(request(path, '{"refreshToken":"test-token"}'))).status, 200);
  assert.equal(calls, 1);
});

test('Google Drive owner connection rejects unauthenticated and extraneous input', async () => {
  let calls = 0;
  const handler = createBusinessHandler({ preAuthLimit: async () => true,
    authenticate: async token => token === 'valid.token' ? { uid: 'owner' } : null,
    rateLimit: async () => true, serviceForIdentity: identity => ({ connectGoogleDrive: async (_, org, token) => {
      calls++; assert.equal(identity.uid, 'owner'); assert.equal(org, 'org'); assert.equal(token, 'test-token');
      return { connected: true };
    } }) });
  const path = '/v1/organizations/org/storage/google-drive/connect';
  assert.equal((await handler(request(path, '{"refreshToken":"test-token"}', 'bad'))).status, 401);
  assert.equal((await handler(request(path, '{"refreshToken":"test-token","role":"owner"}'))).status, 400);
  assert.equal((await handler(request(path, '{"refreshToken":"test-token"}'))).status, 200);
  assert.equal(calls, 1);
});

test('storage selection never accepts paths or a client-supplied role', async () => {
  let calls = 0;
  const handler = createBusinessHandler({ preAuthLimit: async () => true,
    authenticate: async token => token === 'valid.token' ? { uid: 'owner' } : null, rateLimit: async () => true,
    serviceForIdentity: identity => ({ selectOrganizationStorage: async (_, org, provider) => {
      assert.equal(identity.uid, 'owner'); assert.equal(org, 'org'); assert.equal(provider, 'googleDrive'); calls++; return { storageProvider: provider };
    } }) });
  const path = '/v1/organizations/org/storage/select';
  assert.equal((await handler(request(path, '{"storageProvider":"googleDrive"}', 'bad'))).status, 401);
  assert.equal((await handler(request(path, '{"storageProvider":"googleDrive","folderId":"foreign"}'))).status, 400);
  assert.equal((await handler(request(path, '{"storageProvider":"googleDrive"}'))).status, 200);
  assert.equal(calls, 1);
});

test('Google Drive member identity binding accepts no caller-supplied identity or role', async () => {
  let calls = 0;
  const handler = createBusinessHandler({ preAuthLimit: async () => true,
    authenticate: async token => token === 'valid.token' ? { uid: 'member' } : null,
    rateLimit: async () => true, serviceForIdentity: identity => ({ bindGoogleDriveMember: async (_, org, token) => {
      calls++; assert.equal(identity.uid, 'member'); assert.equal(org, 'org'); assert.equal(token, 'provider-token');
      return { linked: true };
    } }) });
  const path = '/v1/organizations/org/storage/google-drive/bind-member';
  assert.equal((await handler(request(path, '{"accessToken":"provider-token"}', 'bad'))).status, 401);
  assert.equal((await handler(request(path, '{"accessToken":"provider-token","email":"other@example.com"}'))).status, 400);
  assert.equal((await handler(request(path, '{"accessToken":"provider-token"}'))).status, 200);
  assert.equal(calls, 1);
});

test('OneDrive connection exposes only allowlisted diagnostics, never provider details', async () => {
  let reason = 'provider-token-unavailable';
  const handler = createBusinessHandler({ preAuthLimit: async () => true,
    authenticate: async () => ({ uid: 'owner' }), rateLimit: async () => true,
    serviceForIdentity: () => ({ connectOneDrive: async () => { throw new Error(reason); } }) });
  const path = '/v1/organizations/org/storage/onedrive/connect';
  const body = JSON.stringify({ refreshToken: 'private-test-token' });
  const expected = await handler(request(path, body));
  assert.equal(expected.status, 503);
  assert.deepEqual(await expected.json(), { error: 'provider-token-unavailable' });
  reason = 'private-test-token';
  const unknown = await handler(request(path, body));
  assert.equal(unknown.status, 503);
  assert.deepEqual(await unknown.json(), { error: 'unavailable' });
});

test('reconciliation requires an authenticated caller and an empty request', async () => {
  let calls = 0;
  const handler = createBusinessHandler({ preAuthLimit: async () => true,
    authenticate: async token => token === 'valid.token' ? { uid: 'member' } : null,
    rateLimit: async () => true, serviceForIdentity: identity => ({
      reconcileCapture: async (_, org, capture, variant) => {
        calls++;
        assert.equal(identity.uid, 'member');
        assert.equal(org, 'org');
        assert.equal(capture, 'capture');
        assert.equal(variant, 'stamped');
        return { state: 'verified', nextOffset: 10 };
      }
    }) });
  const path = '/v1/organizations/org/captures/capture/stamped/reconcile';
  assert.equal((await handler(request(path, '{}', 'bad'))).status, 401);
  assert.equal((await handler(request(path, '{"role":"owner"}'))).status, 400);
  const response = await handler(request(path, '{}'));
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), { state: 'verified', nextOffset: 10 });
  assert.equal(calls, 1);
});

test('Google capture routes stay authenticated and dispatch to the Google service only', async () => {
  const calls = [];
  const handler = createBusinessHandler({ preAuthLimit: async () => true,
    authenticate: async token => token === 'valid.token' ? { uid: 'member' } : null, rateLimit: async () => true,
    serviceForIdentity: identity => {
      assert.equal(identity.uid, 'member');
      const service = {};
      for (const method of ['reserveGoogleCapture', 'startGoogleCaptureUpload', 'sendGoogleCaptureChunk', 'verifyGoogleCapture', 'reconcileGoogleCapture'])
        service[method] = async (...args) => { calls.push([method, ...args]); return { state: 'ok' }; };
      return service;
    } });
  const base = '/v1/organizations/org/google-captures';
  const body = JSON.stringify({ captureId: 'capture', filename: 'photo', byteCount: 1, sha256: 'a', storageIdentity: 'identity' });
  assert.equal((await handler(request(`${base}/reserve`, body, 'bad'))).status, 401);
  assert.equal((await handler(request(`${base}/reserve`, body))).status, 200);
  for (const operation of ['start', 'verify', 'reconcile']) {
    assert.equal((await handler(request(`${base}/capture/stamped/${operation}`, '{"folderId":"foreign"}'))).status, 400);
    assert.equal((await handler(request(`${base}/capture/stamped/${operation}`, '{}'))).status, 200);
  }
  const bytes = new Uint8Array([1, 2, 3]);
  const chunk = new Request(`https://example.test${base}/capture/stamped/chunk`, { method: 'POST',
    headers: { authorization: 'Bearer valid.token', 'content-type': 'application/octet-stream', 'content-length': '3', 'x-upload-offset': '0' }, body: bytes });
  assert.equal((await handler(chunk)).status, 200);
  assert.deepEqual(calls.map(call => call[0]), ['reserveGoogleCapture', 'startGoogleCaptureUpload', 'verifyGoogleCapture', 'reconcileGoogleCapture', 'sendGoogleCaptureChunk']);
  assert.equal(calls[0][7], 'identity');
  assert.equal(calls.at(-1)[5], 0);
  assert.deepEqual(calls.at(-1)[6], bytes);
});

test('an authenticated Google final block finishes one receipt without another client request', async () => {
  let verified = 0, sent = 0, state = 'uploading', fail;
  const retained = [];
  const ctx = { waitUntil: work => retained.push(work) };
  const handler = createBusinessHandler({ preAuthLimit: async () => true, rateLimit: async () => true,
    authenticate: async token => token === 'valid.token' ? { uid: 'owner' } : null,
    serviceForIdentity: identity => ({
      reserveGoogleCapture: async () => ({ captureId: 'capture', variant: 'stamped', state }),
      sendGoogleCaptureChunk: async () => { sent++; return { state, nextOffset: 3 }; },
      sendCaptureChunk: async () => ({ state: 'verifying', nextOffset: 3 }),
      verifyGoogleCapture: async (...args) => {
        assert.equal(identity.uid, 'owner');
        assert.deepEqual(args, [null, 'org', 'capture', 'stamped']);
        verified++;
        if (fail) throw new Error(fail);
        state = 'verified';
        return { state, nextOffset: 3 };
      },
    }) });
  const chunk = (route = 'google-captures', token = 'valid.token') => new Request(
    'https://example.test/v1/organizations/org/' + route + '/capture/stamped/chunk', { method: 'POST',
      headers: { authorization: 'Bearer ' + token, 'content-type': 'application/octet-stream',
        'content-length': '3', 'x-upload-offset': '0' }, body: new Uint8Array([1,2,3]) });
  const reserve = () => request('/v1/organizations/org/google-captures/reserve',
    JSON.stringify({ captureId: 'capture', filename: 'test.jpg', byteCount: 3, sha256: 'a'.repeat(64) }));
  assert.equal((await handler(chunk(undefined, 'invalid'), ctx)).status, 401);
  assert.equal((await (await handler(chunk('captures'), ctx)).json()).state, 'verifying');
  assert.equal(retained.length, 0);
  assert.equal((await (await handler(chunk(), ctx)).json()).state, 'uploading');
  assert.equal(verified, 0);
  state = 'verifying';
  const completed = await handler(chunk(), ctx);
  assert.deepEqual(await completed.json(), { state: 'verified', nextOffset: 3 });
  assert.equal(verified, 1);
  assert.equal(sent, 2);
  // A lost response must not cause another upload or another verification.
  assert.equal((await (await handler(reserve(), ctx)).json()).state, 'verified');
  assert.equal(verified, 1);
  state = 'verifying';
  fail = 'upload-integrity-mismatch';
  const mismatch = await handler(reserve(), ctx);
  assert.equal(mismatch.status, 503);
  assert.deepEqual(await mismatch.json(), { error: 'unavailable' });
  fail = 'forbidden';
  assert.equal((await handler(reserve(), ctx)).status, 403);
  fail = null;
  assert.deepEqual(await (await handler(reserve(), ctx)).json(),
    { captureId: 'capture', variant: 'stamped', state: 'verified' });
  assert.equal(sent, 2);
  assert.equal(verified, 4);
  assert.ok(retained.length > 0);
  await Promise.all(retained);
});

test('owner folder provisioning refuses client supplied identities or folder paths', async () => {
  let calls = 0;
  const handler = createBusinessHandler({ preAuthLimit: async () => true,
    authenticate: async () => ({ uid: 'owner' }), rateLimit: async () => true,
    serviceForIdentity: identity => ({ provisionOwnerFolder: async (_, org) => {
      assert.equal(identity.uid, 'owner'); assert.equal(org, 'org'); calls++; return { ready: true };
    } }) });
  const path = '/v1/organizations/org/storage/onedrive/provision-owner';
  assert.equal((await handler(request(path, '{"folderId":"someone-elses"}'))).status, 400);
  assert.equal((await handler(request(path, '{}'))).status, 200);
  assert.equal(calls, 1);
});

test('Google owner hierarchy accepts no client identities or folder paths', async () => {
  let calls = 0;
  const handler = createBusinessHandler({ preAuthLimit: async () => true,
    authenticate: async token => token === 'valid.token' ? { uid: 'owner' } : null, rateLimit: async () => true,
    serviceForIdentity: identity => ({ provisionGoogleOwnerHierarchy: async (_, org) => {
      assert.equal(identity.uid, 'owner'); assert.equal(org, 'org'); calls++; return { ready: true };
    } }) });
  const path = '/v1/organizations/org/storage/google-drive/provision-owner';
  assert.equal((await handler(request(path, '{}', 'bad'))).status, 401);
  assert.equal((await handler(request(path, '{"folderId":"foreign"}'))).status, 400);
  assert.equal((await handler(request(path, '{}'))).status, 200);
  assert.equal(calls, 1);
});

test('Google member provisioning only accepts a provider token for the signed-in identity', async () => {
  let calls = 0;
  const handler = createBusinessHandler({ preAuthLimit: async () => true,
    authenticate: async token => token === 'valid.token' ? { uid: 'member' } : null, rateLimit: async () => true,
    serviceForIdentity: identity => ({ provisionGoogleMemberStorage: async (_, org, providerToken) => {
      assert.equal(identity.uid, 'member'); assert.equal(org, 'org'); assert.equal(providerToken, 'provider-token'); calls++; return { ready: true };
    } }) });
  const path = '/v1/organizations/org/storage/google-drive/provision-member';
  assert.equal((await handler(request(path, '{"accessToken":"provider-token"}', 'bad'))).status, 401);
  assert.equal((await handler(request(path, '{"accessToken":"provider-token","folderId":"foreign"}'))).status, 400);
  assert.equal((await handler(request(path, '{"accessToken":"provider-token"}'))).status, 200);
  assert.equal(calls, 1);
});

test('member account binding accepts only the provider token, never a supplied identity', async () => {
  let calls = 0;
  const handler = createBusinessHandler({ preAuthLimit: async () => true,
    authenticate: async () => ({ uid: 'member' }), rateLimit: async () => true,
    serviceForIdentity: identity => ({ bindMicrosoftMember: async (_, org, token) => {
      assert.equal(identity.uid, 'member'); assert.equal(org, 'org'); assert.equal(token, 'provider-token'); calls++; return { linked: true };
    } }) });
  const path = '/v1/organizations/org/storage/onedrive/bind-member';
  assert.equal((await handler(request(path, '{"accessToken":"provider-token","id":"other"}'))).status, 400);
  assert.equal((await handler(request(path, '{"accessToken":"provider-token"}'))).status, 200);
  assert.equal(calls, 1);
});

test('member provisioning never accepts client supplied folder or account identities', async () => {
  let calls = 0;
  const handler = createBusinessHandler({ preAuthLimit: async () => true,
    authenticate: async () => ({ uid: 'member' }), rateLimit: async () => true,
    serviceForIdentity: () => ({ provisionMemberFolder: async (_, org, token) => {
      assert.equal(org, 'org'); assert.equal(token, 'provider-token'); calls++; return { ready: true };
    } }) });
  const path = '/v1/organizations/org/storage/onedrive/provision-member';
  assert.equal((await handler(request(path, '{"accessToken":"provider-token","folderId":"other"}'))).status, 400);
  assert.equal((await handler(request(path, '{"accessToken":"provider-token"}'))).status, 200);
  assert.equal(calls, 1);
});

test('capture image route requires authorization and returns a private image stream', async () => {
  const handler = createBusinessHandler({ preAuthLimit: async () => true,
    authenticate: async token => token === 'valid.token' ? { uid: 'member' } : null, rateLimit: async () => true,
    serviceForIdentity: () => ({ readCapture: async (_, org, id, thumbnail) => {
      assert.equal(org, 'org'); assert.equal(id, 'capture'); assert.equal(thumbnail, true);
      return new ReadableStream({ start(controller) { controller.enqueue(new Uint8Array([1, 2])); controller.close(); } });
    } }) });
  const path = '/v1/organizations/org/captures/capture/thumbnail';
  assert.equal((await handler(request(path, '{}', 'bad'))).status, 401);
  assert.equal((await handler(request(path, '{"owner":true}'))).status, 400);
  const response = await handler(request(path, '{}'));
  assert.equal(response.status, 200); assert.equal(response.headers.get('cache-control'), 'private, no-store');
  assert.deepEqual([...new Uint8Array(await response.arrayBuffer())], [1, 2]);
});

test('original route requires authentication and never accepts an identity in the request', async () => {
  let calls = 0;
  const handler = createBusinessHandler({ preAuthLimit: async () => true,
    authenticate: async token => token === 'valid.token' ? { uid: 'author' } : null, rateLimit: async () => true,
    serviceForIdentity: identity => ({ readCapture: async (_, org, id, thumbnail, variant) => {
      assert.equal(identity.uid, 'author'); assert.equal(org, 'org'); assert.equal(id, 'capture');
      assert.equal(thumbnail, false); assert.equal(variant, 'original'); calls++;
      return new ReadableStream({ start(controller) { controller.enqueue(new Uint8Array([1, 2])); controller.close(); } });
    } }) });
  const path = '/v1/organizations/org/captures/capture/original';
  assert.equal((await handler(request(path, '{}', 'bad'))).status, 401);
  assert.equal((await handler(request(path, '{"author":"other"}'))).status, 400);
  const response = await handler(request(path, '{}'));
  assert.equal(response.status, 200); assert.equal(response.headers.get('cache-control'), 'private, no-store');
  assert.equal(response.headers.get('content-type'), 'application/octet-stream');
  assert.deepEqual([...new Uint8Array(await response.arrayBuffer())], [1, 2]);
  assert.equal(calls, 1);
});

test('own capture route accepts only a frozen fingerprint and dispatches author-only read', async () => {
  const digest = 'a'.repeat(64);
  let calls = 0;
  const handler = createBusinessHandler({ preAuthLimit: async () => true,
    authenticate: async () => ({ uid: 'author' }), rateLimit: async () => true,
    serviceForIdentity: () => ({ readCapture: async (_, org, id, thumbnail, variant, sha256) => {
      assert.equal(org, 'org'); assert.equal(id, 'capture'); assert.equal(thumbnail, true);
      assert.equal(variant, 'stamped'); assert.equal(sha256, digest); calls++;
      return new ReadableStream({ start(controller) { controller.close(); } });
    } }) });
  const path = '/v1/organizations/org/captures/capture/own-thumbnail';
  assert.equal((await handler(request(path, '{}'))).status, 400);
  assert.equal((await handler(request(path, JSON.stringify({ sha256: digest, author: 'other' })))).status, 400);
  assert.equal((await handler(request(path, JSON.stringify({ sha256: digest })))).status, 200);
  assert.equal(calls, 1);
});

test('RDO event route authenticates and rate-limits before forwarding, never creates a capture', async () => {
  let n=0;
  const handler = createBusinessHandler({
    preAuthLimit: async () => true,
    authenticate: async token => token === 'valid.token' ? { uid:'owner', emailVerified:true } : null,
    rateLimit: async uid=>uid==='owner',
    serviceForIdentity: ()=>{ throw Error('no capture operation'); },
    notifyRdoPhoto: async (identity,payload)=>{
      assert.equal(identity.uid,'owner'); assert.deepEqual(payload,{photoID:'p',driveFileID:'f',folderID:'folder'});
      n++; return {accepted:true};
    }});
  const payload=JSON.stringify({photoID:'p',driveFileID:'f',folderID:'folder'});
  assert.equal((await handler(request('/v1/rdo/photo-event',payload,'bad'))).status,401);
  assert.equal(n,0);
  assert.deepEqual(await (await handler(request('/v1/rdo/photo-event',payload))).json(),{accepted:true});
  assert.equal(n,1);
});
