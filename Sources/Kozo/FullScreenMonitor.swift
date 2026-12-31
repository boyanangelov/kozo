import AppKit

/// Reports which displays are currently showing a full-screen Space.
///
/// There is no public API for this, so it asks the window server through two private SkyLight
/// calls (no permissions needed). If a future macOS drops them, no display counts as full screen.
final class FullScreenMonitor {
    private typealias ConnectionFn = @convention(c) () -> Int32
    private typealias SpacesFn = @convention(c) (Int32) -> Unmanaged<CFArray>?

    private static let fullScreenSpaceType = 4

    private let onChange: (Set<CGDirectDisplayID>) -> Void
    private let connection: ConnectionFn?
    private let managedDisplaySpaces: SpacesFn?

    init(onChange: @escaping (Set<CGDirectDisplayID>) -> Void) {
        self.onChange = onChange
        let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
        connection = dlsym(skyLight, "CGSMainConnectionID").map { unsafeBitCast($0, to: ConnectionFn.self) }
        managedDisplaySpaces = dlsym(skyLight, "CGSCopyManagedDisplaySpaces").map { unsafeBitCast($0, to: SpacesFn.self) }

        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.spacesChanged() }
        }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.spacesChanged() }
    }

    func evaluate() {
        onChange(fullScreenDisplays())
    }

    private func spacesChanged() {
        evaluate()
        // Check once more after the transition animation, in case the state lagged the notification.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in self?.evaluate() }
    }

    private func fullScreenDisplays() -> Set<CGDirectDisplayID> {
        guard let connection, let managedDisplaySpaces,
              let displays = managedDisplaySpaces(connection())?.takeRetainedValue() as? [[String: Any]]
        else { return [] }

        let fullScreen = displays.filter {
            ($0["Current Space"] as? [String: Any])?["type"] as? Int == Self.fullScreenSpaceType
        }
        let identifiers = Set(fullScreen.compactMap { $0["Display Identifier"] as? String })

        return Set(NSScreen.screens.compactMap(\.displayID).filter { id in
            // With "Displays have separate Spaces" off, the single entry is called "Main".
            if identifiers.contains("Main") { return true }
            guard let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return false }
            return identifiers.contains(CFUUIDCreateString(nil, uuid) as String)
        })
    }
}
