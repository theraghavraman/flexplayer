#!/usr/bin/env python3
"""Execute the real Foundation-only scanner extracted from the Swift source on any Swift host."""
import pathlib, subprocess, tempfile, sys
root = pathlib.Path(__file__).resolve().parents[1]
source = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else root / 'native/macos/Runner/MainFlutterWindow.swift'
s = source.read_text()
a = s[s.index('  private static let mediaExtensions'):s.index('\n  func attach')]
b = s[s.index('  private func expand('):s.index('\n  private func item')].replace('private func expand', 'func expand')
tests = r'''
let fm = FileManager.default
let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try fm.createDirectory(at: root, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: root) }
let scanner = Scanner()
var failures = 0
func check(_ name: String, _ actual: [String], _ expected: [String]) {
  let ok = actual == expected
  print("\(ok ? "PASS" : "FAIL") \(name): \(actual)")
  if !ok { failures += 1 }
}
for n in ["ep2.mp4", "ep10.MP4", "notes.txt", "video space.mkv", "vidéo.mov"] {
  try Data().write(to: root.appendingPathComponent(n))
}
let directory = root.appendingPathComponent("folder.mp4")
try fm.createDirectory(at: directory, withIntermediateDirectories: false)
let names = scanner.expand([root.path]).map { URL(fileURLWithPath: $0).lastPathComponent }
check("natural order and extension filtering", names.filter { $0.hasPrefix("ep") }, ["ep2.mp4", "ep10.MP4"])
check("reject directory disguised as video", names.filter { $0 == "folder.mp4" }, [])
check("reject non-media in directory", names.filter { $0 == "notes.txt" }, [])
check("space and unicode names", names.filter { $0 == "video space.mkv" || $0 == "vidéo.mov" }.sorted(), ["video space.mkv", "vidéo.mov"].sorted())
check("missing path", scanner.expand([root.appendingPathComponent("missing.mp4").path]), [])
check("explicit file", scanner.expand([root.appendingPathComponent("ep2.mp4").path]), [root.appendingPathComponent("ep2.mp4").path])
check("empty folder", scanner.expand([directory.path]), [])
check("no inputs", scanner.expand([]), [])
exit(failures == 0 ? 0 : 1)
'''
with tempfile.TemporaryDirectory() as tmp:
    p = pathlib.Path(tmp)/'test.swift'
    p.write_text('import Foundation\nstruct Scanner {\n'+a+'\n'+b+'\n}\n'+tests)
    sys.exit(subprocess.run(['swift',str(p)]).returncode)
