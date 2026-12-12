import test from 'node:test';
import assert from 'node:assert/strict';
import { privateCopy } from './business-private-copy.mjs';
import { scopeDigest } from './business-owner-archive.mjs';
import { createBusinessHandler } from './business-http.mjs';

const profileID='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
const binding=await scopeDigest({orgID:'org',ownerID:'owner',accountID:'account',permissionID:'permission',
  parentID:'parent',folderID:'folder',profileID});
const identity={uid:'owner',emailVerified:true};
const data=Uint8Array.from([255,216,255,224,0,0,255,217]);
const digest=Buffer.from(await crypto.subtle.digest('SHA-256',data)).toString('hex');
function setup() {
  const state={role:'owner',write:true,shared:false,uploads:0};
  const tx={
    organization:async()=>({id:'org',ownerId:'owner',storageProvider:'googleDrive'}),
    membership:async()=>({organizationId:'org',userId:'owner',role:state.role,active:true}),
    googleDriveCredential:async()=>({providerAccountId:'account',ownerPermissionId:'permission'}),
    googleDriveHierarchy:async()=>({status:'ready',ownerId:'owner',folderId:'folder',parentId:'parent',
      imagesId:'images',providerAccountId:'account',ownerPermissionId:'permission'}),
    googleMemberStorage:async()=>null,
    latestProfile:async()=>({organizationId:'org',layoutJSON:JSON.stringify({id:profileID})}),
    privateCopy:async()=>state.receipt,
    reservePrivateCopy:async(org,record)=>{assert.equal(org,'org');assert.ok(!state.receipt);state.receipt=record;}
  };
  const fetchImpl=async(url,options)=>{
    const u=new URL(url);
    if(u.pathname.endsWith('/permissions'))return Response.json({permissions:[{id:'permission',type:'user',role:'owner'},
      ...(state.shared?[{id:'other',type:'user',role:'reader'}]:[])]});
    if(u.pathname.endsWith('/folder'))return Response.json({id:'folder',parents:['parent'],trashed:false,
      mimeType:'application/vnd.google-apps.folder',capabilities:{canListChildren:true,canAddChildren:state.write}});
    if(u.pathname.endsWith('/generateIds'))return Response.json({ids:['reserved']});
    if(u.pathname.endsWith('/reserved'))return state.uploads ? Response.json({id:'reserved',parents:['folder'],mimeType:'image/jpeg',
      size:String(data.length),ownedByMe:true,owners:[{permissionId:'permission'}],shared:false,trashed:false,
      capabilities:{canDownload:true},sha256Checksum:state.bad?'0'.repeat(64):digest,appProperties:{photomarkPrivateCopy:state.receipt.key}})
      : new Response(null,{status:404});
    if(options.method==='POST'){
      const meta=JSON.parse(options.body);
      assert.equal(meta.id,state.receipt.id);assert.deepEqual(meta.parents,['folder']);
      assert.deepEqual(Object.keys(meta.appProperties),['photomarkPrivateCopy']);
      if(state.revoke)state.role='member';
      return new Response(null,{headers:{location:url+'&upload_id=test'}});
    }
    assert.equal(options.method,'PUT');assert.deepEqual(options.body,data);
    state.uploads++;if(state.lost)throw new Error('timeout');
    return Response.json({id:'reserved'});
  };
  state.run=privateCopy({transaction:fn=>fn(tx),binding,fetchImpl,
    authorize:async()=>({providerAccountId:'account',ownerPermissionId:'permission',accessToken:'test'})});
  return state;
}
test('private copies require exact authorized admin destination before any transfer',async()=>{
  const state=setup();
  for(const who of [{...identity,uid:'member'},{...identity,emailVerified:false}])
    await assert.rejects(state.run(who,'org','capability'));
  await assert.rejects(state.run(identity,'another','capability'));
  for(const change of [{role:'member'},{role:'administrator'},{write:false},{shared:true},{revoke:true}]){
    const s=Object.assign(setup(),change);
    await assert.rejects(s.run(identity,'org','confirmed-owner-copy',digest,data));assert.equal(s.uploads,0);
  }
});
test('no implicit copy, idempotent recovery after lost response, corrupt remote denied',async()=>{
  const s=setup();s.lost=true;
  assert.deepEqual(await s.run(identity,'org','capability'),{audience:'owner',writable:true});
  assert.deepEqual(await s.run(identity,'org','verify',digest),{verified:false});
  assert.equal(s.uploads,0);
  await assert.rejects(s.run(identity,'org','confirmed-owner-copy',digest,data));
  assert.equal((await s.run(identity,'org','confirmed-owner-copy',digest,data)).verified,true);
  assert.equal(s.uploads,1);
  s.bad=true;await assert.rejects(s.run(identity,'org','verify',digest));
  s.bad=false;s.shared=true;await assert.rejects(s.run(identity,'org','verify',digest));
});
test('HTTP checks identity and explicit operation; client cannot supply role or folder',async()=>{
  const s=setup();
  const handler=createBusinessHandler({preAuthLimit:async()=>true,rateLimit:async()=>true,authenticate:async()=>identity,
    copyPrivate:s.run,serviceForIdentity:()=>({})});
  const post=(path,body,token=true)=>handler(new Request('https://test.invalid/v1/organizations/org/private-copy/'+path,
    {method:'POST',body,headers:{'X-Photomark-Content-SHA256':digest,...(token?{authorization:'Bearer test'}:{}),'content-length':String(body.length),
      'content-type':typeof body==='string'?'application/json':'application/octet-stream'}}));
  assert.equal((await post('capability','{}',false)).status,401);
  assert.equal((await post('capability','{"role":"owner"}')).status,400);
  assert.equal((await post('verify',data)).status,415);
  assert.equal((await post('confirmed-owner-copy',data)).status,200);
  s.role='member';
  assert.equal((await post('verify','{}')).status,403);
});
