import AVFoundation
import Flutter
import GameController
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var gamepadBridge: IosGamepadBridge?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // The player: a playback session (activated by the player when it starts),
    // and multichannel content so AirPods can offer Spatial Audio on 5.1/7.1.
    do {
      try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)  // same as upstream
      try AVAudioSession.sharedInstance().setSupportsMultichannelContent(true)
    } catch {
      MpvLog.error("Failed to configure the audio session: \(error)")
    }
    application.beginReceivingRemoteControlEvents()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    // The mpv player (Runner/MpvPlayer): video + PiP, and two audio-only cores
    // (music, audiobooks).
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "MpvPlayerPlugin") {
      MpvPlayerPlugin.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "MpvAudioPlayerPlugin") {
      MpvAudioPlayerPlugin.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "MpvAudio2PlayerPlugin") {
      MpvAudioPlayerPlugin.registerSecondary(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "MpvAudioListenerPlugin") {
      MpvAudioPlayerPlugin.registerListener(with: registrar)
    }
    // VyseTV: music and audiobooks on the lock screen and in Control Center (NowPlayingCenter)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "VyseNowPlaying") {
      NowPlayingCenter.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "VyseGamepadBridge") {
      self.gamepadBridge = IosGamepadBridge(messenger: registrar.messenger())
    }
  }
}

private final class IosGamepadBridge {
  private let channel: FlutterMethodChannel
  private var leftTriggerDown = false
  private var rightTriggerDown = false

  init(messenger: FlutterBinaryMessenger) {
    self.channel = FlutterMethodChannel(name: "vyse/gamepad", binaryMessenger: messenger)
    if #available(iOS 14.5, *) {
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
      selector: #selector(appWillResignActive(_:)),
      name: UIApplication.willResignActiveNotification,
      object: nil
    )
    for controller in GCController.controllers() {
      bind(controller, notify: false)
    }
  }

  deinit {
    NotificationCenter.default.removeObserver(self)
  }

  @objc private func appWillResignActive(_ notification: Notification) {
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
      guard UIApplication.shared.applicationState == .active else { return }
      self?.channel.invokeMethod("event", arguments: ["button": button, "down": down])
    }
  }

  private func sendStick(x: Float, y: Float) {
    DispatchQueue.main.async { [weak self] in
      guard UIApplication.shared.applicationState == .active else { return }
      self?.channel.invokeMethod("stick", arguments: ["x": Double(x), "y": Double(y)])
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
