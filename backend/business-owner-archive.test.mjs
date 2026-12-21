import test from 'node:test';
import assert from 'node:assert/strict';
import { ownerArchiveContext, reviewedOwnerScope, scopeDigest, selectLegacy } from './business-owner-archive.mjs';

const profileID = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
const captureID = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
const scope = { orgID:'org', ownerID:'owner', accountID:'account', permissionID:'permission',
  parentID:'parent', folderID:'folder', profileID };
const expected = await scopeDigest(scope);
const owner = { uid:'owner', emailVerified:true };
function records() {
  return {
    organization: async () => ({ id:'org', ownerId:'owner', storageProvider:'googleDrive' }),
    membership: async () => ({ organizationId:'org', userId:'owner', role:'owner', active:true }),
    googleDriveCredential: async () => ({ providerAccountId:'account', ownerPermissionId:'permission' }),
    googleDriveHierarchy: async () => ({ status:'ready', ownerId:'owner', folderId:'folder', parentId:'parent',
      imagesId:'images', providerAccountId:'account', ownerPermissionId:'permission' }),
    googleMemberStorage: async () => null,
    latestProfile: async () => ({ organizationId:'org', layoutJSON:JSON.stringify({ id:profileID }) })
  };
}
const name = captureID + '.1795453274.' + profileID + '.VGVzdA-stamped.jpg';
const file = { id:'file', name, mimeType:'image/jpeg', parents:['folder'], trashed:false, ownedByMe:true,
  shared:false, owners:[{ permissionId:'permission' }], capabilities:{ canDownload:true }, size:'4', sha256Checksum:'a'.repeat(64) };

test('owner needs the entire reviewed binding even when the folder and profile names match', async () => {
  assert.deepEqual((await ownerArchiveContext(records(), owner, 'org', expected)).scope, scope);
  await assert.rejects(ownerArchiveContext(records(), owner, 'org'));
  for (const who of [{ ...owner, emailVerified:false }, { ...owner, uid:'other' }])
    await assert.rejects(ownerArchiveContext(records(), who, 'org', expected));
  for (const [key, changes] of [['membership',{active:false}],['membership',{role:'administrator'}],
    ['googleDriveHierarchy',{folderId:'other'}],['googleDriveCredential',{providerAccountId:'other'}],
    ['latestProfile',{layoutJSON:'{}'}],
    ['latestProfile',{organizationId:'foreign'}]]) {
    const tx=records(), original=await tx[key]();
    tx[key]=async () => ({ ...original, ...changes });
    await assert.rejects(ownerArchiveContext(tx, owner, 'org', expected));
  }
});

test('the reviewed private archive remains with its owner after selecting another provider', async () => {
  const tx = records();
  tx.organization = async () => ({ id:'org', ownerId:'owner', storageProvider:'oneDrive' });
  assert.deepEqual((await ownerArchiveContext(tx, owner, 'org', expected)).scope, scope);
  tx.membership = async () => ({ organizationId:'org', userId:'owner', role:'owner', active:false });
  await assert.rejects(ownerArchiveContext(tx, owner, 'org', expected), /forbidden/);
});

test('both reviewed formats, repeated pages, and conflicts in either order', () => {
  const prefixed={ ...file, name:'30-11-2026 - OneDrive - 16-19-04 - '+name };
  for (const entry of [file,prefixed]) assert.equal(selectLegacy(scope,[entry, entry])[0].id,captureID);
  for (const conflicting of [{ ...file, id:'other' },{ ...file, sha256Checksum:'b'.repeat(64) },
    { ...file, name:name.replace(captureID,profileID) }]) {
    for (const pair of [[file,conflicting],[conflicting,file]]) assert.deepEqual(selectLegacy(scope,pair),[]);
  }
});

test('exclude personal, untagged, shared, moved, deleted and ordinary team files', () => {
  for (const change of [{name:'Padrão.jpg'},{name:name.replace(profileID,captureID)},{name:'untrusted - '+name},
    {name:name.replace('stamped','original')},{parents:['other']},{shared:true},{ownedByMe:false},{trashed:true},
    {owners:[{permissionId:'foreign'}]},{appProperties:{photomarkMarker:'team'}},{sha256Checksum:null},
    {capabilities:{canDownload:false}}]) assert.deepEqual(selectLegacy(scope,[{ ...file,...change }]),[]);
});

import { privateArchiveReader, fingerprint } from './business-owner-reader.mjs';
import { createBusinessHandler } from './business-http.mjs';

// null exercises the current layout. An omitted argument must never inherit
// the deployment's private migration binding when running synthetic tests.
async function fixture(legacyProfileID = null) {
  const state = { pageSize:1, tx:records(), files:[file], grants:[], opened:0, requests:[], snapshot:new Set([await fingerprint(file)]) };
  const account = { providerAccountId:'account', ownerPermissionId:'permission', accessToken:'synthetic' };
  const read = privateArchiveReader({
    transaction: action => action(state.tx), binding:expected, snapshot:state.snapshot, legacyProfileID, authorize:async () => account,
    fetchImpl: async (url, options) => {
      assert.equal(options.method ?? 'GET','GET');
      assert.equal(options.redirect,'manual');
      const u=new URL(url);
      state.requests.push(u.pathname);
      if (u.pathname.endsWith('/folder')) return Response.json({ id:'folder', parents:['parent'],
        mimeType:'application/vnd.google-apps.folder', trashed:false, capabilities:{canListChildren:true} });
      if (u.pathname.endsWith('/permissions')) return Response.json({ permissions:[
        {id:'permission',role:'owner',type:'user'}, ...state.grants] });
      if (u.pathname.endsWith('/files')) {
        const index=Number(u.searchParams.get('pageToken') || 0);
        return Response.json({files:state.files.slice(index,index+state.pageSize), incompleteSearch:!!state.incomplete,
          nextPageToken:index+state.pageSize<state.files.length ? String(index+state.pageSize) : undefined});
      }
      if (u.searchParams.get('alt')==='media' || u.hostname==='lh3.googleusercontent.com') {
        state.opened++;
        state.onRead?.();
        return new Response('jpeg',{headers:{'content-type':'image/jpeg'}});
      }
      if (u.pathname.endsWith('/file')) return Response.json({thumbnailLink:'https://lh3.googleusercontent.com/preview', ...state.files[0]});
      throw Error('unexpected request');
    }
  });
  const handler=createBusinessHandler({ authenticate:async()=>owner, preAuthLimit:async()=>true,rateLimit:async()=>true,
    serviceForIdentity:()=>({}), readArchive:read });
  const request = (operation,body={},auth=true) => {
    const json=JSON.stringify(body);
    return handler(new Request('https://test.invalid/v1/organizations/org/owner-archive/'+operation,
      {method:'POST',body:json,headers:{'content-length':String(json.length),'content-type':'application/json',
        ...(auth?{authorization:'Bearer synthetic'}:{})}}));
  };
  return {state, request, account};
}
const open = { id:captureID, fileID:file.id, sha256:file.sha256Checksum };
test('a synthetic current-layout binding cannot follow a new layout without an explicit migration', async () => {
  const {request,state} = await fixture();
  assert.equal((await request('list')).status, 200);
  state.tx.latestProfile = async () => ({organizationId:'org',layoutJSON:JSON.stringify({id:captureID})});
  assert.equal((await request('list')).status, 403);
  assert.equal((await request('image',open)).status, 403);
  assert.equal(state.opened, 0);
});

test('private list and image routes survive a layout replacement with read-only provider requests', async () => {
  const {request,state}=await fixture(profileID);
  state.tx.latestProfile=async()=>({organizationId:'org',layoutJSON:JSON.stringify({id:captureID})});
  const result=await (await request('list')).json();
  assert.deepEqual(result.photos,[{...open,createdAt:1795453274000,bytes:4}]);
  for(const kind of ['thumbnail','image']){
    const r=await request(kind,open);
    assert.equal(r.status,200);
    assert.match(r.headers.get('cache-control'),/no-store/);
    assert.equal(await r.text(),'jpeg');
  }
  assert.equal(state.opened,2);
  assert.equal((await request('list',{},false)).status,401);
  assert.equal((await request('list',{folderID:'other'})).status,400);
});
test('map locations come only from valid metadata of approved private files', async () => {
  const {state,request}=await fixture();
  const location = { latitude:-17.88, longitude:-51.71 };
  const unapproved = {...file,id:'unreviewed',name:file.name.replace(captureID,profileID),imageMediaMetadata:{location}};
  state.files=[{...file,imageMediaMetadata:{location}},unapproved];
  const response=await (await request('list')).json();
  assert.deepEqual(response.photos.map(photo=>photo.location),[location]);
  assert.equal(state.opened,0);
  state.files=[{...file,imageMediaMetadata:{location:{latitude:91,longitude:0}}}];
  const invalid=await (await request('list')).json();
  assert.equal(invalid.photos.length,1);
  assert.equal(invalid.photos[0].location,undefined);
});

test('zero accessible files, incomplete pages and a collision across pages',async()=>{
  const {state,request}=await fixture();
  state.files=[];
  assert.deepEqual(await (await request('list')).json(),{photos:[]});
  state.files=[file,{...file,id:'other'}];
  assert.deepEqual(await (await request('list')).json(),{photos:[]});
  state.incomplete=true;
  assert.equal((await request('list')).status,503);
});
test('deny forged or replaced files, wrong account, changed ACL and revoked membership',async()=>{
  for(const change of [{parents:['elsewhere']},{shared:true},{sha256Checksum:'b'.repeat(64)},
    {name:name.replace('VGVzdA','QmFk')},{size:'5'},{thumbnailLink:'https://other.invalid/thumb'}]){
    const {state,request}=await fixture();
    state.files=[{...file,...change}];
    assert.equal((await request('thumbnail',open)).status,403);
    assert.equal(state.opened,0);
  }
  for(const change of [s=>{s.tx.membership=async()=>null},s=>s.grants.push({id:'other',role:'reader',type:'user'}),
    s=>{s.files=[{...file,trashed:true}]}]){
    const {state,request}=await fixture();
    state.onRead=()=>change(state);
    assert.notEqual((await request('image',open)).status,200);
    assert.equal(state.opened,1);
  }
  const {account,request,state}=await fixture();
  account.providerAccountId='other';
  assert.equal((await request('list')).status,403);
  assert.equal((await request('image',open)).status,403);
  assert.equal(state.requests.length,0);
});

test('only show the owner menu for the same reviewed scope as the reader', async () => {
  const tx=records(), profile=await tx.latestProfile();
  const destination={ org:await tx.organization(), member:await tx.membership(), storage:await tx.googleDriveCredential(),
    folderId:scope.folderID, parentId:scope.parentID };
  assert.deepEqual(await reviewedOwnerScope(destination,profile,owner,'org',expected),scope);
  for(const [dest,latest,who] of [
    [{...destination,folderId:'other'},profile,owner],
    [{...destination,member:{...destination.member,role:'administrator'}},profile,owner],
    [destination,{...profile,layoutJSON:'not JSON'},owner],
    [destination,{...profile,layoutJSON:'null'},owner],
    [destination,{...profile,layoutJSON:JSON.stringify({id:captureID})},owner],
    [destination,profile,{...owner,uid:'someone-else'}]
  ]) assert.equal(await reviewedOwnerScope(dest,latest,who,'org',expected),null);
});

test('783 approved files survive a layout replacement across pages without changing write access', async()=>{
  const {state,request}=await fixture(profileID);
  state.tx.organization=async()=>({id:'org',ownerId:'owner',storageProvider:'oneDrive'});
  state.tx.latestProfile=async()=>({organizationId:'org',layoutJSON:JSON.stringify({id:captureID})});
  await assert.rejects(ownerArchiveContext(state.tx, owner, 'org', expected), /forbidden/);
  const forged=await fixture(captureID);
  forged.state.tx.latestProfile=state.tx.latestProfile;
  assert.equal((await forged.request('list')).status,403);
  const moved=await fixture(profileID);
  moved.state.tx.latestProfile=state.tx.latestProfile;
  const hierarchy=await moved.state.tx.googleDriveHierarchy();
  moved.state.tx.googleDriveHierarchy=async()=>({...hierarchy,parentId:'other'});
  assert.equal((await moved.request('list')).status,403);
  state.files=Array.from({length:783},(_,index)=>({
    ...file,id:'synthetic_'+String(index).padStart(24,'0'),
    name:name.replace(captureID,'bbbbbbbb-bbbb-4bbb-8bbb-'+String(index).padStart(12,'0'))
  }));
  for (const entry of state.files) state.snapshot.add(await fingerprint(entry));
  state.pageSize=100;
  state.files.push(state.files[0],{...file,id:'unreviewed'});
  const response=await request('list');
  assert.equal(response.status,200);
  const bytes=await response.arrayBuffer();
  assert.ok(bytes.byteLength<400000);
  const {photos}=JSON.parse(new TextDecoder().decode(bytes));
  assert.equal(photos.length,783);
  assert.equal(new Set(photos.map(x=>x.id)).size,783);
  assert.equal(new Set(photos.map(x=>x.fileID)).size,783);
  assert.deepEqual((await (await request('list')).json()).photos,photos);
  assert.equal(state.opened,0);
});
