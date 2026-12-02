import Cocoa
import FlutterMacOS
import GameController
import window_manager

class MainFlutterWindow: NSWindow {
  private var gamepadBridge: MacGamepadBridge?

  override func awakeFromNib() {
    // Full screen is for watching: the menu bar and the title bar hide there, also on a Mac
    // set to keep its menu bar in full screen. This is that system setting, for VyseTV only.
    UserDefaults.standard.set(false, forKey: "AppleMenuBarVisibleInFullscreen")

    let flutterViewController = FlutterViewController()
    // The player: the video is a layer *behind* Flutter's. The window stays
    // opaque (cheaper for WindowServer); Flutter is clear so the video shows.
    self.isOpaque = true
    self.backgroundColor = NSColor.black
    flutterViewController.backgroundColor = NSColor.clear

    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    // The mpv player (Runner/MpvPlayer): video + PiP, and two audio-only
    // cores (music, audiobooks).
    MpvPlayerPlugin.register(with: flutterViewController.registrar(forPlugin: "MpvPlayerPlugin"))
    MpvAudioPlayerPlugin.register(with: flutterViewController.registrar(forPlugin: "MpvAudioPlayerPlugin"))
    MpvAudioPlayerPlugin.registerSecondary(with: flutterViewController.registrar(forPlugin: "MpvAudio2PlayerPlugin"))
    MpvAudioPlayerPlugin.registerListener(with: flutterViewController.registrar(forPlugin: "MpvAudioListenerPlugin"))

    let gamepadRegistrar = flutterViewController.registrar(forPlugin: "VyseGamepadBridge")
    self.gamepadBridge = MacGamepadBridge(messenger: gamepadRegistrar.messenger, window: self)

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
  }
}

private final class MacGamepadBridge {
  private let channel: FlutterMethodChannel
  private weak var window: NSWindow?
  private var leftTriggerDown = false
  private var rightTriggerDown = false

  init(messenger: FlutterBinaryMessenger, window: NSWindow) {
    self.channel = FlutterMethodChannel(name: "vyse/gamepad", binaryMessenger: messenger)
    self.window = window
    if #available(macOS 11.3, *) {
      GCController.shouldMonitorBackgroundEvents = false
    }
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(controllerConnected(_:)),
      name: .GCControllerDidConnect,
      object: nil
    )
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(controllerDisconnected(_:)),
      name: .GCControllerDidDisconnect,
      object: nil
    )
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(windowResignedKey(_:)),
      name: NSWindow.didResignKeyNotification,
      object: window
    )
    for controller in GCController.controllers() {
      bind(controller, notify: false)
    }
  }

  deinit {
    NotificationCenter.default.removeObserver(self)
  }

  @objc private func windowResignedKey(_ notification: Notification) {
    leftTriggerDown = false
    rightTriggerDown = false
    DispatchQueue.main.async { [weak self] in
      self?.channel.invokeMethod("reset", arguments: nil)
    }
  }

  @objc private func controllerConnected(_ notification: Notification) {
    guard let controller = notification.object as? GCController else { return }
    bind(controller, notify: true)
  }

  @objc private func controllerDisconnected(_ notification: Notification) {
    guard let controller = notification.object as? GCController else { return }
    leftTriggerDown = false
    rightTriggerDown = false
    let name = controller.vendorName ?? "Game Controller"
    DispatchQueue.main.async { [weak self] in
      self?.channel.invokeMethod("connection", arguments: ["connected": false, "name": name])
    }
  }

  private func sendButton(_ button: String, down: Bool) {
    DispatchQueue.main.async { [weak self] in
      guard let self = self, NSApp.isActive, self.window?.isKeyWindow == true else { return }
      self.channel.invokeMethod("event", arguments: ["button": button, "down": down])
    }
  }

  private func sendStick(x: Float, y: Float) {
    DispatchQueue.main.async { [weak self] in
      guard let self = self, NSApp.isActive, self.window?.isKeyWindow == true else { return }
      self.channel.invokeMethod("stick", arguments: ["x": Double(x), "y": Double(y)])
    }
  }

  private func bind(_ controller: GCController, notify: Bool) {
    if let pad = controller.extendedGamepad {
      pad.dpad.up.pressedChangedHandler = { [weak self] _, _, pressed in self?.sendButton("up", down: pressed) }
      pad.dpad.down.pressedChangedHandler = { [weak self] _, _, pressed in self?.sendButton("down", down: pressed) }
      pad.dpad.left.pressedChangedHandler = { [weak self] _, _, pressed in self?.sendButton("left", down: pressed) }
      pad.dpad.right.pressedChangedHandler = { [weak self] _, _, pressed in self?.sendButton("right", down: pressed) }
      pad.leftThumbstick.valueChangedHandler = { [weak self] _, x, y in self?.sendStick(x: x, y: y) }
      pad.buttonA.pressedChangedHandler = { [weak self] _, _, pressed in self?.sendButton("a", down: pressed) }
      pad.buttonB.pressedChangedHandler = { [weak self] _, _, pressed in self?.sendButton("b", down: pressed) }
      pad.buttonX.pressedChangedHandler = { [weak self] _, _, pressed in self?.sendButton("x", down: pressed) }
      pad.buttonY.pressedChangedHandler = { [weak self] _, _, pressed in self?.sendButton("y", down: pressed) }
      pad.leftShoulder.pressedChangedHandler = { [weak self] _, _, pressed in self?.sendButton("lb", down: pressed) }
      pad.rightShoulder.pressedChangedHandler = { [weak self] _, _, pressed in self?.sendButton("rb", down: pressed) }
      pad.buttonMenu.pressedChangedHandler = { [weak self] _, _, pressed in self?.sendButton("start", down: pressed) }
      pad.buttonOptions?.pressedChangedHandler = { [weak self] _, _, pressed in self?.sendButton("select", down: pressed) }
      pad.leftTrigger.valueChangedHandler = { [weak self] _, value, _ in
        guard let self = self else { return }
        if !self.leftTriggerDown && value > 0.5 {
          self.leftTriggerDown = true
          self.sendButton("lt", down: true)
        } else if self.leftTriggerDown && value < 0.3 {
          self.leftTriggerDown = false
          self.sendButton("lt", down: false)
        }
      }
      pad.rightTrigger.valueChangedHandler = { [weak self] _, value, _ in
        guard let self = self else { return }
        if !self.rightTriggerDown && value > 0.5 {
          self.rightTriggerDown = true
          self.sendButton("rt", down: true)
        } else if self.rightTriggerDown && value < 0.3 {
          self.rightTriggerDown = false
          self.sendButton("rt", down: false)
        }
      }
    } else if let micro = controller.microGamepad {
      micro.dpad.up.pressedChangedHandler = { [weak self] _, _, pressed in self?.sendButton("up", down: pressed) }
      micro.dpad.down.pressedChangedHandler = { [weak self] _, _, pressed in self?.sendButton("down", down: pressed) }
      micro.dpad.left.pressedChangedHandler = { [weak self] _, _, pressed in self?.sendButton("left", down: pressed) }
      micro.dpad.right.pressedChangedHandler = { [weak self] _, _, pressed in self?.sendButton("right", down: pressed) }
      micro.buttonA.pressedChangedHandler = { [weak self] _, _, pressed in self?.sendButton("a", down: pressed) }
      micro.buttonX.pressedChangedHandler = { [weak self] _, _, pressed in self?.sendButton("x", down: pressed) }
      micro.buttonMenu.pressedChangedHandler = { [weak self] _, _, pressed in self?.sendButton("b", down: pressed) }
    }
    if notify {
      let name = controller.vendorName ?? "Game Controller"
      DispatchQueue.main.async { [weak self] in
        self?.channel.invokeMethod("connection", arguments: ["connected": true, "name": name])
      }
    }
  }
}

// The window's delegate is the window_manager plugin's object, and it leaves one question
// unanswered: what full screen should hide. This answers it the way upstream's own window does:
// the menu bar, the title bar and the Dock all stay out of the way until the pointer goes to
// the edge.
extension WindowManager {
  @objc public func window(
    _ window: NSWindow,
    willUseFullScreenPresentationOptions proposedOptions: NSApplication.PresentationOptions
  ) -> NSApplication.PresentationOptions {
    return [.fullScreen, .autoHideMenuBar, .autoHideToolbar, .autoHideDock]
  }
}
