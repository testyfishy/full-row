import Flutter
import UIKit

/// Tells the app where its bar at the top may go. On iPhone Duo that is beside the clock and battery, not under them.
/// It lies over the whole window, unseen, since UIKit lays it out again whenever that spot changes.
final class BarSpot: UIView {
  private let channel: FlutterMethodChannel
  private var told: [Double] = []

  private init(_ channel: FlutterMethodChannel) {
    self.channel = channel
    super.init(frame: .zero)
    isUserInteractionEnabled = false
    isAccessibilityElement = false
    backgroundColor = .clear
  }

  required init?(coder: NSCoder) { fatalError("made in code only") }

  static func register(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "library/bar", binaryMessenger: messenger)
    var spot: BarSpot?
    channel.setMethodCallHandler { call, answer in
      guard call.method == "watch" else { return answer(FlutterMethodNotImplemented) }
      if spot?.window == nil {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        if let view = (windows.first(where: \.isKeyWindow) ?? windows.first)?.rootViewController?.view {
          let new = BarSpot(channel)
          new.frame = view.bounds
          new.autoresizingMask = [.flexibleWidth, .flexibleHeight]
          view.addSubview(new)
          spot = new
        }
      }
      answer(spot?.read())
    }
  }

  private func read() -> [Double]? {
    guard window != nil else { return nil }
    var known: ObjCBool = false
    let taken = TopBarInsets(self, 48, &known)
    return known.boolValue ? [taken.top, taken.left, taken.right].map { Double($0) } : nil
  }

  private func tell() {
    guard let now = read(), now != told else { return }
    told = now
    channel.invokeMethod("spot", arguments: now)
  }

  override class var requiresConstraintBasedLayout: Bool { true }

  override func updateConstraints() {
    tell()
    super.updateConstraints()
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    tell()
  }

  override func safeAreaInsetsDidChange() {
    super.safeAreaInsetsDidChange()
    setNeedsLayout()
  }
}
