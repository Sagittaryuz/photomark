import test from 'node:test';
import assert from 'node:assert/strict';
import { createRdoNotifier } from './business-rdo-events.mjs';

const bridgeURL='https://synthetic-test.owner-test.chatgpt.site/webhook/photo';
const auth={emailVerified:true,email:'test@example.test'};
const payload={photoID:'photo-test',driveFileID:'drive-test',folderID:'folder-test'};
test('only verified owner and configured folder, sends only opaque IDs',async()=>{
 let calls=0;
 const notify=createRdoNotifier({ownerEmail:'test@example.test',folderID:'folder-test',bridgeURL,serviceToken:'synthetic',
  fetchImpl:async(url,opt)=>{
   calls++; assert.equal(url,bridgeURL);
   assert.equal(opt.redirect,'error'); assert.equal(opt.headers['OAI-Sites-Authorization'],'Bearer synthetic');
   assert.deepEqual(JSON.parse(opt.body),{photo_id:'photo-test',drive_file_id:'drive-test'});
   return Response.json({accepted:1,duplicate:0,failed:0});
 }});
 await assert.rejects(()=>notify({...auth,emailVerified:false},payload),/forbidden/);
 await assert.rejects(()=>notify({...auth,email:'other@example.test'},payload),/forbidden/);
 await assert.rejects(()=>notify(auth,{...payload,folderID:'other-folder'}),/forbidden/);
 await assert.rejects(()=>notify(auth,{...payload,privateText:'never forward'}),/forbidden/);
 assert.equal(calls,0); assert.deepEqual(await notify(auth,payload),{accepted:true});assert.equal(calls,1);
});
test('no subscription, endpoint failure and missing config fail explicitly',async()=>{
 const params={ownerEmail:'test@example.test',folderID:'folder-test',bridgeURL,serviceToken:'synthetic'};
 await assert.rejects(()=>createRdoNotifier({...params,serviceToken:''})(auth,payload),/unavailable/);
 await assert.rejects(()=>createRdoNotifier({...params,bridgeURL:'https://evil.test/webhook/photo'})(auth,payload),/unavailable/);
 await assert.rejects(()=>createRdoNotifier({...params,fetchImpl:async()=>Response.json({accepted:0,duplicate:0,failed:0})})(auth,payload),/unavailable/);
 await assert.rejects(()=>createRdoNotifier({...params,fetchImpl:async()=>new Response(null,{status:503})})(auth,payload),/unavailable/);
 assert.deepEqual(await createRdoNotifier({...params,fetchImpl:async()=>Response.json({accepted:0,duplicate:1,failed:0})})(auth,payload),{accepted:true});
});
