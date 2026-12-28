from pathlib import Path
import tempfile, subprocess
repo=Path(__file__).resolve().parent.parent / 'Momentra'
s=(repo/'GalleryItem.swift').read_text(encoding='utf8')
start=s.index('struct GalleryItem: Identifiable {')
end=s.index('    /// Removed local profiles remain',start)
code='''import Foundation
struct OriginalFile { let url: URL; let isVideo: Bool; let isProcessed: Bool }
struct PHAsset { enum MediaType {case image, video}; let mediaType: MediaType; let localIdentifier: String; var isFavorite: Bool = false }
struct CaptureProfileTag: Equatable { let id: UUID; let name: String; var organizationID: UUID? = nil; var scope: String? = nil }
enum GalleryOrigin: String { case local, google, oneDrive; var title: String { rawValue } }
enum Provider { case googleDrive, oneDrive }
struct CloudDeliveryPlan { struct Destination: Equatable { let accountHash: String } }
struct GalleryCloudItem { let id: String; let captureID: UUID?; let isOriginal: Bool; let provider: Provider; let destination: CloudDeliveryPlan.Destination; let catalogEntry = "entry"; let accountLabel = "account"; let trashedAt: Date? = nil; let canRestore = false; var favoriteKey: String { id } }
'''+(repo/'GalleryProfileVisibility.swift').read_text(encoding='utf8')+'\n'+s[start:end]+s[s.index('    func isFavorite(in captures:'):s.index('    @MainActor @ViewBuilder func thumbnail()')]+'}\n'
code+='''let capture=UUID(), personal=UUID(), organization=UUID()
let localTag=CaptureProfileTag(id: personal,name:"local",scope:"local")
let orgTag=CaptureProfileTag(id: organization,name:"org",organizationID:organization,scope:"organization")
let local=GalleryItem(source:.capture(.init(url:URL(fileURLWithPath:"/tmp/"+capture.uuidString+".jpg"),isVideo:false,isProcessed:true)),date:nil,profile:localTag)
let cloudSource=GalleryItem.Source.cloud(.init(id:"synthetic",captureID:capture,isOriginal:false,provider:.googleDrive,destination:.init(accountHash:"synthetic-owner")))
let business=GalleryItem(source:cloudSource,date:nil,profile:orgTag)
let unverified=GalleryItem(source:cloudSource,date:nil,profile:nil)
var failures=0
func check(_ condition: Bool,_ name: String) { print("\\(condition ? \"PASS\" : \"FAIL\"): \\(name)"); if !condition { failures += 1 } }
let combined=GalleryItem.grouped([local,business],origin:nil,profile:nil)
check(combined.count == 2 && Set(combined.map(\\.id)).count == 2 && combined.allSatisfy{$0.copies.isEmpty},"different profile and organization stay separate")
let google=GalleryItem.grouped([local,business],origin:.google,profile:nil)
check(google.count == 1 && google.first?.profile?.scope == "organization" && google.first?.copies.isEmpty == true,"provider filter never changes the profile or share source")
let unknown=GalleryItem.grouped([local,unverified],origin:nil,profile:nil)
check(unknown.count == 2 && Set(unknown.map(\\.id)).count == 2 && unknown.allSatisfy{$0.copies.isEmpty},"unverified cloud identity remains separate")
let verified=GalleryItem(source:cloudSource,date:nil,profile:localTag,verifiedCloudCopy:true)
let proper=GalleryItem.grouped([local,verified],origin:nil,profile:nil)
check(proper.count == 1 && proper.first?.copies.count == 1,"verified same-profile copies stay grouped")
let oldKey="photo/" + capture.uuidString + "/processed"
check(combined.allSatisfy{ !$0.isFavorite(in:[oldKey],cloud:[],device:[:]) },"ambiguous old favorite does not cross profiles")
if let p=combined.first(where:{$0.profile?.scope == "local"}),let o=combined.first(where:{$0.profile?.scope == "organization"}) {
 check(p.isFavorite(in:[p.id],cloud:[],device:[:]) && !o.isFavorite(in:[p.id],cloud:[],device:[:]),"new favorite remains in its profile")
} else { check(false,"new favorite remains in its profile") }
let single=GalleryItem.grouped([local],origin:nil,profile:nil)
check(single.count == 1 && single[0].isFavorite(in:[oldKey],cloud:[],device:[:]),"unambiguous legacy favorite remains visible")
if failures > 0 { exit(1) }
'''
tmp=Path(tempfile.mkdtemp(prefix='photomark-identity-regression-')); src=tmp/'fixture.swift'; exe=tmp/'fixture.exe'; src.write_text(code,encoding='utf8')
p=subprocess.run(['swiftc',str(src),'-o',str(exe)],text=True,capture_output=True)
if p.returncode: print(p.stderr[:5000]); raise SystemExit(p.returncode)
p=subprocess.run([str(exe)],text=True,capture_output=True); print(p.stdout); print('test_exit=',p.returncode); raise SystemExit(p.returncode)
