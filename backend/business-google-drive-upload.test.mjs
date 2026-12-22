import { test } from 'node:test';
import assert from 'node:assert/strict';
import { googleDriveUploadOffset, sendGoogleDriveChunk, startGoogleDriveUpload } from './business-google-drive-upload.mjs';
const session = 'https://www.googleapis.com/upload/drive/v3/files?uploadType=resumable&upload_id=synthetic';
const marker = '11111111-1111-4111-8111-111111111111';
test('starts a marked resumable upload and rejects an untrusted session URL', async () => {
  const args = { accessToken: 'private', folderId: 'folder', name: 'photo.jpg', mimeType: 'image/jpeg', totalBytes: 8, marker };
  const fetchImpl = async (_, options) => {
    assert.equal(JSON.parse(options.body).appProperties.photomarkMarker, marker);
    return { status: 200, headers: new Headers({ location: session }) };
  };
  assert.deepEqual(await startGoogleDriveUpload({ ...args, fetchImpl }), { session });
  await assert.rejects(startGoogleDriveUpload({ ...args, fetchImpl: async () => ({ status: 200, headers: new Headers({ location: 'https://evil.example/upload' }) }) }), /invalid-upload-session/);
});

test('confirms a canonical empty session before accepting a decorated Drive location', async () => {
  const base = { accessToken: 'synthetic', folderId: 'folder', name: 'photo.jpg', mimeType: 'image/jpeg',
    totalBytes: 3, marker: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa' };
  let puts = 0;
  const fixture = (location, status = 308) => async (url, options) => {
    if (options.method === 'POST') return new Response(null, { status: 200, headers: { location } });
    puts++;
    assert.equal(url, session);
    assert.equal(options.method, 'PUT');
    assert.equal(options.headers['content-range'], 'bytes */3');
    assert.equal(options.headers['content-length'], '0');
    assert.equal(options.body, undefined);
    return new Response(null, { status });
  };
  assert.deepEqual(await startGoogleDriveUpload({ ...base, fetchImpl: fixture(session + '&transport=provider') }), { session });
  assert.equal(puts, 1);
  await assert.rejects(startGoogleDriveUpload({ ...base, fetchImpl: fixture(session + '&transport=provider', 404) }), /upload-start-unconfirmed/);
  await assert.rejects(startGoogleDriveUpload({ ...base, fetchImpl: fixture(session + '&upload_id=other') }), /invalid-upload-session/);
  await assert.rejects(startGoogleDriveUpload({ ...base, fetchImpl: fixture(session.replace('www.googleapis.com', 'other.invalid') + '&transport=provider') }), /invalid-upload-session/);
  assert.equal(puts, 2);
});

test('accepts a PNG original without accepting unrelated content types', async () => {
  const args = { accessToken: 'private', folderId: 'folder', name: 'photo.png', mimeType: 'image/png', totalBytes: 8, marker };
  const fetchImpl = async (_, options) => {
    assert.equal(options.headers['x-upload-content-type'], 'image/png');
    return { status: 200, headers: new Headers({ location: session }) };
  };
  assert.deepEqual(await startGoogleDriveUpload({ ...args, fetchImpl }), { session });
  await assert.rejects(startGoogleDriveUpload({ ...args, mimeType: 'video/mp4', fetchImpl }), /invalid-upload-request/);
});

test('starts a resumable QuickTime upload without widening the allowed MIME types', async () => {
  const args = { accessToken: 'private', folderId: 'folder', name: 'capture.mov', mimeType: 'video/quicktime', totalBytes: 600 * 1024 * 1024, marker };
  const fetchImpl = async (_, options) => {
    assert.equal(options.headers['x-upload-content-type'], 'video/quicktime');
    assert.equal(options.headers['x-upload-content-length'], String(args.totalBytes));
    return { status: 200, headers: new Headers({ location: session }) };
  };
  assert.deepEqual(await startGoogleDriveUpload({ ...args, fetchImpl }), { session });
  await assert.rejects(startGoogleDriveUpload({ ...args, mimeType: 'video/mp4', fetchImpl }), /invalid-upload-request/);
});

test('reconciles interrupted uploads without assuming completion', async () => {
  const ask = (status, range, body = {}) => async (_, options) => {
    assert.equal(options.headers['content-range'], 'bytes */524288');
    return { status, headers: new Headers(range ? { range } : {}), json: async () => body };
  };
  const args = { session, totalBytes: 524288 };
  assert.deepEqual(await googleDriveUploadOffset({ ...args, fetchImpl: ask(308, 'bytes=0-262143') }), { state: 'uploading', nextOffset: 262144 });
  assert.deepEqual(await googleDriveUploadOffset({ ...args, fetchImpl: ask(308) }), { state: 'uploading', nextOffset: 0 });
  assert.deepEqual(await googleDriveUploadOffset({ ...args, fetchImpl: ask(404) }), { state: 'expired' });
  assert.deepEqual(await googleDriveUploadOffset({ ...args, fetchImpl: ask(200, null, { id: 'file-id' }) }), { state: 'uploaded', fileId: 'file-id' });
  await assert.rejects(googleDriveUploadOffset({ ...args, fetchImpl: ask(308, 'bytes=0-9999999') }), /upload-status-uncertain/);
});
test('uses acknowledged offset and leaves uncertain failures for reconciliation', async () => {
  const bytes = new Uint8Array(262144);
  const args = { session, offset: 0, totalBytes: 524288, bytes };
  assert.deepEqual(await sendGoogleDriveChunk({ ...args, fetchImpl: async () => ({ status: 308, headers: new Headers({ range: 'bytes=0-131071' }) }) }), { complete: false, nextOffset: 131072 });
  await assert.rejects(sendGoogleDriveChunk({ ...args, fetchImpl: async () => { throw new Error('network details'); } }), error => error.message === 'upload-status-uncertain');
  await assert.rejects(sendGoogleDriveChunk({ ...args, session: 'https://evil.example/' }), /invalid-upload-session/);
  await assert.rejects(sendGoogleDriveChunk({ ...args, bytes: new Uint8Array(9) }), /invalid-upload-chunk/);
});
