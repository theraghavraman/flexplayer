import Cocoa
import FlutterMacOS
import MediaPlayer

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame

    // Host the Flutter view inside a view that accepts files dragged onto the window.
    let dropView = FileDropView(frame: NSRect(origin: .zero, size: windowFrame.size))
    let host = NSViewController()
    host.view = dropView
    host.addChild(flutterViewController)
    flutterViewController.view.frame = dropView.bounds
    flutterViewController.view.autoresizingMask = [.width, .height]
    dropView.addSubview(flutterViewController.view)
    dropView.onDrop = { paths in NativeBridge.shared.open(paths: paths) }

    self.contentViewController = host
    self.setFrame(windowFrame, display: true)
    self.minSize = NSSize(width: 480, height: 320)

    RegisterGeneratedPlugins(registry: flutterViewController)
    NativeBridge.shared.attach(to: flutterViewController, window: self)

    super.awakeFromNib()
  }
}

/// Accepts files and folders dragged onto the player window.
final class FileDropView: NSView {
  var onDrop: (([String]) -> Void)?

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    registerForDraggedTypes([.fileURL])
  }

  required init?(coder: NSCoder) {
    super.init(coder: coder)
    registerForDraggedTypes([.fileURL])
  }

  private func paths(_ info: NSDraggingInfo) -> [String] {
    let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
    let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] ?? []
    return urls.map { $0.path }
  }

  override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    return paths(sender).isEmpty ? [] : .copy
  }

  override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    let dropped = paths(sender)
    if dropped.isEmpty { return false }
    onDrop?(dropped)
    return true
  }
}

/// Bridge between Swift and lib/main.dart: open panels, Finder opens, drops.
final class NativeBridge {
  static let shared = NativeBridge()

  private var channel: FlutterMethodChannel?
  private weak var window: NSWindow?
  private var pending: [[String: String]] = []
  private var dartReady = false

  private static let mediaExtensions: Set<String> = [
    "mkv", "mp4", "m4v", "avi", "mov", "qt", "wmv", "asf", "flv", "f4v", "webm", "mpg", "mpeg",
    "mpe", "m2v", "ts", "m2ts", "mts", "vob", "ogv", "ogm", "3gp", "3g2", "rm", "rmvb", "divx",
    "mxf", "dv", "y4m", "hevc", "h264", "h265", "av1", "ivf", "amv",
    "mp3", "flac", "wav", "aac", "m4a", "m4b", "ogg", "oga", "opus", "wma", "ac3", "eac3", "dts",
    "mka", "ape", "wv", "aiff", "aif", "mpc", "tta",
  ]

  func attach(to controller: FlutterViewController, window: NSWindow) {
    let channel = FlutterMethodChannel(name: "flexplayer/native",
                                       binaryMessenger: controller.engine.binaryMessenger)
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }
    self.channel = channel
    self.window = window
    // Media keys, AirPods, Control Center and the Touch Bar arrive here.
    NowPlaying.shared.send = { [weak channel] command in
      channel?.invokeMethod("mediaCommand", arguments: command)
    }
  }

  func open(paths: [String]) {
    let items = expand(paths).map { item($0) }
    if items.isEmpty { return }
    if dartReady, let channel = channel {
      channel.invokeMethod("openMedia", arguments: items)
    } else {
      pending.append(contentsOf: items)
    }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "getInitialMedia":
      dartReady = true
      result(pending)
      pending.removeAll()
    case "pickMedia":
      choose(folders: true, multiple: true) { urls in
        result(self.expand(urls.map { $0.path }).map { self.item($0) })
      }
    case "pickSubtitle":
      choose(folders: false, multiple: false) { urls in
        result(urls.first.map { self.item($0.path) })
      }
    case "pickFolder":
      let panel = NSOpenPanel()
      panel.canChooseFiles = false
      panel.canChooseDirectories = true
      panel.allowsMultipleSelection = false
      panel.prompt = "Add Folder"
      panel.begin { response in
        result(response == .OK ? panel.url?.path : nil)
      }
    case "secureRead", "secureWrite", "secureDelete":
      let args = call.arguments as? [String: Any] ?? [:]
      guard let key = args["key"] as? String else { result(nil); return }
      switch call.method {
      case "secureRead": result(Keychain.read(key))
      case "secureWrite": result(Keychain.write(key, args["value"] as? String ?? ""))
      default: result(Keychain.delete(key))
      }
    case "setKeepOnTop":
      let on = (call.arguments as? [String: Any])?["on"] as? Bool ?? false
      window?.level = on ? .floating : .normal
      result(true)
    case "mediaSession":
      NowPlaying.shared.update(call.arguments as? [String: Any] ?? [:])
      result(true)
    case "trashFiles":
      // Moves library files to the Trash and answers with the paths that went.
      let paths = (call.arguments as? [String: Any])?["paths"] as? [String] ?? []
      var trashed: [String] = []
      for path in paths {
        do {
          try FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: nil)
          trashed.append(path)
        } catch {
          if !FileManager.default.fileExists(atPath: path) { trashed.append(path) }
        }
      }
      result(trashed)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func choose(folders: Bool, multiple: Bool, completion: @escaping ([URL]) -> Void) {
    let panel = NSOpenPanel()
    panel.canChooseFiles = true
    panel.canChooseDirectories = folders
    panel.allowsMultipleSelection = multiple
    panel.begin { response in
      completion(response == .OK ? panel.urls : [])
    }
  }

  /// Folders become their media files, sorted like Finder ("ep2" before "ep10").
  private func expand(_ paths: [String]) -> [String] {
    var out: [String] = []
    var seen = Set<String>()
    let fm = FileManager.default
    func add(_ path: String) {
      // The same file chosen twice (or inside a chosen folder too) plays once.
      if seen.insert((path as NSString).standardizingPath).inserted { out.append(path) }
    }
    for p in paths {
      var isDir: ObjCBool = false
      guard fm.fileExists(atPath: p, isDirectory: &isDir) else { continue }
      if isDir.boolValue {
        let names = (try? fm.contentsOfDirectory(atPath: p)) ?? []
        names
          .filter { Self.mediaExtensions.contains(($0 as NSString).pathExtension.lowercased()) }
          .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
          .map { (p as NSString).appendingPathComponent($0) }
          .filter { candidate in
            var childIsDir: ObjCBool = false
            return fm.fileExists(atPath: candidate, isDirectory: &childIsDir) && !childIsDir.boolValue
          }
          .filter { Self.isMediaFile($0) }
          .forEach(add)
      } else {
        add(p)
      }
    }
    return out
  }

  /// .ts/.mts/.m2ts are also TypeScript source extensions: inside a folder,
  /// keep them only when the file starts with MPEG transport-stream packets
  /// (0x47 every 188 bytes, or every 192 bytes after a 4-byte timestamp).
  private static func isMediaFile(_ path: String) -> Bool {
    let ext = (path as NSString).pathExtension.lowercased()
    guard ["ts", "mts", "m2ts"].contains(ext) else { return true }
    guard let handle = FileHandle(forReadingAtPath: path) else { return false }
    defer { try? handle.close() }
    let head = [UInt8](handle.readData(ofLength: 400))
    func sync(_ start: Int, _ stride: Int) -> Bool {
      var checked = 0
      var i = start
      while i < head.count {
        if head[i] != 0x47 { return false }
        checked += 1
        i += stride
      }
      return checked >= 2
    }
    return sync(0, 188) || sync(4, 192)
  }

  private func item(_ path: String) -> [String: String] {
    return ["url": path, "name": (path as NSString).lastPathComponent]
  }
}

/// "Now Playing" in Control Center and the menu bar, and the media keys:
/// play/pause, next, previous and scrubbing from Control Center.
final class NowPlaying {
  static let shared = NowPlaying()
  var send: ((String) -> Void)?
  private var registered = false

  func update(_ state: [String: Any]) {
    let center = MPNowPlayingInfoCenter.default()
    guard state["active"] as? Bool == true else {
      center.nowPlayingInfo = nil
      center.playbackState = .stopped
      return
    }
    register()
    let playing = state["playing"] as? Bool ?? false
    func seconds(_ key: String) -> Double { ((state[key] as? NSNumber)?.doubleValue ?? 0) / 1000 }
    center.nowPlayingInfo = [
      MPMediaItemPropertyTitle: state["title"] as? String ?? "FlexPlayer",
      MPMediaItemPropertyArtist: "FlexPlayer",
      MPMediaItemPropertyPlaybackDuration: seconds("duration"),
      MPNowPlayingInfoPropertyElapsedPlaybackTime: seconds("position"),
      MPNowPlayingInfoPropertyPlaybackRate: playing ? ((state["rate"] as? NSNumber)?.doubleValue ?? 1) : 0,
      MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue,
    ]
    center.playbackState = playing ? .playing : .paused
    let commands = MPRemoteCommandCenter.shared()
    commands.nextTrackCommand.isEnabled = state["hasNext"] as? Bool ?? false
    commands.previousTrackCommand.isEnabled = state["hasPrevious"] as? Bool ?? false
  }

  private func register() {
    if registered { return }
    registered = true
    let commands = MPRemoteCommandCenter.shared()
    func on(_ command: MPRemoteCommand, _ name: String) {
      command.isEnabled = true
      command.addTarget { [weak self] _ in
        self?.send?(name)
        return .success
      }
    }
    on(commands.playCommand, "play")
    on(commands.pauseCommand, "pause")
    on(commands.togglePlayPauseCommand, "toggle")
    on(commands.nextTrackCommand, "next")
    on(commands.previousTrackCommand, "previous")
    commands.changePlaybackPositionCommand.isEnabled = true
    commands.changePlaybackPositionCommand.addTarget { [weak self] event in
      guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
      self?.send?("seek:\(Int(event.positionTime * 1000))")
      return .success
    }
  }
}

/// Secrets in the login keychain (generic passwords of service "FlexPlayer").
enum Keychain {
  private static func query(_ key: String) -> [String: Any] {
    [kSecClass as String: kSecClassGenericPassword,
     kSecAttrService as String: "FlexPlayer",
     kSecAttrAccount as String: key]
  }

  static func read(_ key: String) -> String? {
    var q = query(key)
    q[kSecReturnData as String] = true
    q[kSecMatchLimit as String] = kSecMatchLimitOne
    var out: CFTypeRef?
    guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
    return String(data: data, encoding: .utf8)
  }

  static func write(_ key: String, _ value: String) -> Bool {
    SecItemDelete(query(key) as CFDictionary)
    var q = query(key)
    q[kSecValueData as String] = Data(value.utf8)
    q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
    return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
  }

  static func delete(_ key: String) -> Bool {
    let status = SecItemDelete(query(key) as CFDictionary)
    return status == errSecSuccess || status == errSecItemNotFound
  }
}
