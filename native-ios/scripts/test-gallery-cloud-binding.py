from pathlib import Path
import tempfile,subprocess
root=Path(__file__).resolve().parent.parent / 'Momentra'
s=(root/'CloudArchiveGallery.swift').read_text(encoding='utf8')
def block(marker):
 i=s.index(marker); a=s.index('{',i); d=0
 for j in range(a,len(s)):
  if s[j]=='{': d+=1
  if s[j]=='}':
   d-=1
   if not d:return s[i:j+1]
 raise RuntimeError(marker)
code='''import Foundation
struct CaptureProfileTag {let name:String; let organizationID:UUID?; let scope:String?}
struct PhotoProfileLookup {var captures:[UUID:CaptureProfileTag]=[:]; var dates:[UUID:Date]=[:]; var verifiedArchiveCopies:[String:UUID]=[:]}
struct Photo {let profile:CaptureProfileTag?}
struct GalleryCloudItem {let captureID:UUID; let photo:Photo; let date:Date?; let id = "one/account/file"
'''+block('func hasVerifiedCopy(lookup:')+'\n'+block('func profileTag(lookup:')+'\n'+block('func captureDate(lookup:')+'''\n}
let id=UUID(), date=Date(timeIntervalSince1970:1000)
var lookup=PhotoProfileLookup(); lookup.captures[id] = .init(name:"Pessoal",organizationID:nil,scope:"local"); lookup.dates[id]=date.addingTimeInterval(-100)
let remote=GalleryCloudItem(captureID:id,photo:.init(profile:nil),date:date)
let ok=remote.profileTag(lookup:lookup)==nil && remote.captureDate(lookup:lookup)==date
print(ok ? "PASS: unknown cloud item does not inherit profile/date" : "FAIL: unknown cloud item inherited profile/date from UUID")
if !ok { exit(1) }
lookup.verifiedArchiveCopies[remote.id]=id
let good=remote.profileTag(lookup:lookup)?.name == "Pessoal" && remote.captureDate(lookup:lookup) == date.addingTimeInterval(-100)
print(good ? "PASS: exact verified copy uses recorded profile and date" : "FAIL: verified copy missing recorded metadata")
if !good { exit(1) }
'''
tmp=Path(tempfile.mkdtemp(prefix='photomark-cloud-scope-')); src=tmp/'fixture.swift'; exe=tmp/'fixture.exe'; src.write_text(code,encoding='utf8')
p=subprocess.run(['swiftc',str(src),'-o',str(exe)],capture_output=True,text=True)
if p.returncode: print(p.stderr[:4000]); raise SystemExit(p.returncode)
p=subprocess.run([str(exe)],capture_output=True,text=True); print(p.stdout); print('test_exit=',p.returncode); raise SystemExit(p.returncode)
