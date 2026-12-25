import Carbon
import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    // openhongguo SDK 的 macOS 端：SDK 的 pubspec 没有 macos 平台，不会走
    // 插件注册，所以在这里手动注册 Runner 内实现的同名通道。
    OpenhongguoPlugin.register(with: flutterViewController.registrar(forPlugin: "OpenhongguoPlugin"))

    // macOS 原生标题栏图钉：置顶窗口避免遮挡停播，状态归原生所有。
    WindowPinManager.register(
      with: flutterViewController.registrar(forPlugin: "WindowPinManager"),
      window: self)

    // macOS 小窗播放：把 Flutter 视图搬进独立悬浮窗，与 Windows 的
    // MiniPlayerWindow 同构，通道 apexduanju/mini_player。
    let miniManager = MiniPlayerWindowManager.register(
      with: flutterViewController.registrar(forPlugin: "MiniPlayerWindowManager"),
      window: self,
      controller: flutterViewController)

    // 老板键（issue #159）：Carbon 全局热键 Ctrl+Alt+B，窗口隐藏后仍可
    // 再按恢复；hide/show 作用于当前可见窗口（小窗优先）。
    BossKeyManager.register(
      with: flutterViewController.registrar(forPlugin: "BossKeyManager"),
      window: self,
      miniManager: miniManager)

    super.awakeFromNib()
  }
}

/// macOS 原生标题栏图钉：置顶后窗口不被遮挡，AppKit 不会节流渲染，
/// 画面与声音持续播放。与 Windows 的 caption 图钉（caption_pin.cpp）对齐：
/// 状态归原生所有，Dart 只在退出播放页时经 `apexduanju/window_pin` 通道发
/// `unpin` 复位，避免窗口永久悬浮。
class WindowPinManager: NSObject {
  private weak var window: NSWindow?
  private var button: NSButton?
  private var pinned = false

  static func register(with registrar: FlutterPluginRegistrar, window: NSWindow) {
    let manager = WindowPinManager()
    manager.window = window
    let channel = FlutterMethodChannel(
      name: "apexduanju/window_pin",
      binaryMessenger: registrar.messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "unpin":
        manager.setPinned(false)
        result(nil)
      case "isPinned":
        result(manager.pinned)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    manager.installAccessory()
    // 原生全屏是独立 Space，退出后 floating level 可能丢失，补回来。
    NotificationCenter.default.addObserver(
      manager,
      selector: #selector(handleExitFullScreen),
      name: NSWindow.didExitFullScreenNotification,
      object: window)
  }

  private func installAccessory() {
    guard let window = window, let icon = Self.icon(pinned: false) else { return }
    let button = NSButton(image: icon, target: self, action: #selector(toggle))
    button.isBordered = false
    icon.size = NSSize(width: 16, height: 16)
    let accessory = NSTitlebarAccessoryViewController()
    accessory.view = button
    // 放在标题栏右端，与 Windows caption 图钉位置对应。
    accessory.layoutAttribute = .trailing
    window.addTitlebarAccessoryViewController(accessory)
    self.button = button
    applyState()
  }

  @objc private func toggle() {
    setPinned(!pinned)
  }

  private func setPinned(_ value: Bool) {
    guard pinned != value else { return }
    pinned = value
    window?.level = value ? NSWindow.Level.floating : .normal
    applyState()
  }

  private func applyState() {
    guard let button = button else { return }
    button.image = Self.icon(pinned: pinned)
    button.toolTip = pinned ? "取消置顶" : "窗口置顶"
  }

  private static func icon(pinned: Bool) -> NSImage? {
    NSImage(
      systemSymbolName: pinned ? "pin.fill" : "pin",
      accessibilityDescription: pinned ? "取消置顶" : "窗口置顶")
  }

  @objc private func handleExitFullScreen(_ notification: Notification) {
    if pinned { window?.level = NSWindow.Level.floating }
  }
}

/// 老板键（issue #159）：与 Windows 的 RegisterHotKey 对齐的 macOS 实现。
/// Carbon 的 RegisterEventHotKey 是系统级全局热键，窗口隐藏 / 本应用不
/// 在前台时按下也能回调到这里，再经通道通知 Dart 做暂停/续播切换。
/// hide/show 作用于当前可见窗口：小窗存在时是小窗，否则主窗口——
/// 只藏主窗口时小窗会留在桌面上，老板键就漏了。
class BossKeyManager: NSObject {
  private weak var window: NSWindow?
  private weak var miniManager: MiniPlayerWindowManager?
  private var channel: FlutterMethodChannel?
  private var hotKeyRef: EventHotKeyRef?

  // Carbon 事件回调是 C 函数指针，没有捕获上下文，只能经 refcon 找回
  // manager 实例；manager 由静态强引用保活（与 WindowPinManager 由
  // register 闭包保活同理——这里的闭包不经手事件分发）。
  private static var activeManager: BossKeyManager?
  private static var handlerInstalled = false

  private static let hotKeyHandler: EventHandlerProc = { _, event, userData in
    guard let userData = userData,
          let event = event,
          GetEventKind(event) == kEventHotKeyPressed
    else { return noErr }
    let manager = Unmanaged<BossKeyManager>.fromOpaque(userData).takeUnretainedValue()
    manager.channel?.invokeMethod("bossKeyPressed", arguments: nil)
    return noErr
  }

  static func register(
    with registrar: FlutterPluginRegistrar,
    window: NSWindow,
    miniManager: MiniPlayerWindowManager
  ) {
    let manager = BossKeyManager()
    manager.window = window
    manager.miniManager = miniManager
    let channel = FlutterMethodChannel(
      name: "apexduanju/boss_key",
      binaryMessenger: registrar.messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "register":
        result(manager.registerHotKey())
      case "unregister":
        manager.unregisterHotKey()
        result(nil)
      case "hide":
        manager.setVisible(false)
        result(nil)
      case "show":
        manager.setVisible(true)
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    manager.channel = channel
    activeManager = manager
  }

  private func visibleWindow() -> NSWindow? {
    miniManager?.currentMiniWindow ?? window
  }

  private func setVisible(_ visible: Bool) {
    guard let target = visibleWindow() else { return }
    if visible {
      target.orderFront(nil)
      window?.makeKeyAndOrderFront(nil)
      NSApp.activate(ignoringOtherApps: true)
    } else {
      target.orderOut(nil)
    }
  }

  private func registerHotKey() -> Bool {
    if hotKeyRef != nil { return true }
    if !Self.handlerInstalled {
      var eventType = EventTypeSpec(
        eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
      let status = InstallEventHandler(
        GetApplicationEventTarget(), Self.hotKeyHandler, 1, &eventType,
        Unmanaged.passUnretained(self).toOpaque(), nil)
      if status != noErr { return false }
      Self.handlerInstalled = true
    }
    // 'APEX' 签名 + id 1；键码 kVK_ANSI_B，修饰键 Ctrl+Alt（controlKey|optionKey）。
    let hotKeyId = EventHotKeyID(signature: OSType(0x4150_4558), id: 1)
    var ref: EventHotKeyRef?
    let status = RegisterEventHotKey(
      UInt32(kVK_ANSI_B), UInt32(controlKey | optionKey), hotKeyId,
      GetApplicationEventTarget(), UInt32(0), &ref)
    guard status == noErr, let ref = ref else { return false }
    hotKeyRef = ref
    return true
  }

  private func unregisterHotKey() {
    if let ref = hotKeyRef {
      UnregisterEventHotKey(ref)
      hotKeyRef = nil
    }
  }
}
