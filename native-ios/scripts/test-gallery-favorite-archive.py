from pathlib import Path
import subprocess
import tempfile

repo = Path(__file__).resolve().parent.parent / 'Momentra'
archive = (repo / 'GalleryOwnerArchive.swift').read_text(encoding='utf8')
start = archive.index('    static func excludingVerifiedFiles(')
end = archive.index('    static func visible(', start)
exclusion = archive[start:end]
gallery = (repo / 'UnifiedGallery.swift').read_text(encoding='utf8')
start = gallery.index('        let ordinary = GalleryCaptureRow.excludingVerifiedFiles(source,')
end = gallery.index('\n        let history =', start)
projection = gallery[start:end]
code = '''import Foundation
enum Provider { case googleDrive, oneDrive }
struct Catalog { let id: String }
struct Cloud { let provider: Provider; let catalogEntry: Catalog }
struct GalleryItem { enum Source { case cloud(Cloud), capture }; let source: Source }
struct Photo { let fileID: String }
struct GalleryOwnerPhoto { let photo: Photo }
enum Tab { case favorites, captures }
enum GalleryCaptureRow {
''' + exclusion + '''}
func select(_ tab: Tab, source: [GalleryItem], permittedArchive: [GalleryOwnerPhoto], privateRows: [GalleryOwnerPhoto]) -> [GalleryItem] {
''' + projection + '''
    return ordinary
}
let privatePhoto = GalleryOwnerPhoto(photo: Photo(fileID: "same-file"))
let oldFavorite = GalleryItem(source: .cloud(Cloud(provider: .googleDrive, catalogEntry: .init(id: "same-file"))))
let otherAccount = GalleryItem(source: .cloud(Cloud(provider: .oneDrive, catalogEntry: .init(id: "same-file"))))
let permitted = [privatePhoto]
precondition(select(.captures, source: [oldFavorite], permittedArchive: permitted, privateRows: permitted).isEmpty)
precondition(select(.favorites, source: [oldFavorite], permittedArchive: permitted, privateRows: []).count == 1)
precondition(select(.favorites, source: [oldFavorite], permittedArchive: permitted, privateRows: permitted).isEmpty)
precondition(select(.favorites, source: [otherAccount], permittedArchive: permitted, privateRows: permitted).count == 1)
print("PASS: existing favorite stays visible until the matching private row is favorited; provider remains distinct")
'''
with tempfile.TemporaryDirectory(prefix='photomark-favorites-') as folder:
    root = Path(folder)
    source, program = root / 'main.swift', root / ('check.exe' if __import__('os').name == 'nt' else 'check')
    source.write_text(code, encoding='utf8')
    result = subprocess.run(['swiftc', str(source), '-o', str(program)], text=True, capture_output=True)
    if result.returncode:
        print(result.stderr[:5000])
        raise SystemExit(result.returncode)
    result = subprocess.run([str(program)], text=True, capture_output=True)
    print(result.stdout)
    raise SystemExit(result.returncode)
