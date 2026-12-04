import Combine
import CoreGraphics
import Darwin
import Foundation
import IOKit

@MainActor
protocol LidSensing: AnyObject {
    var isClosed: Bool? { get }
    var changes: PassthroughSubject<Void, Never> { get }
}

@MainActor
final class MacLid: LidSensing {
    let changes = PassthroughSubject<Void, Never>()
    private let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
    private var port: IONotificationPortRef?
    private var notification: io_object_t = 0

    var isClosed: Bool? {
        guard root != 0 else { return nil }
        return IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? Bool
    }

    init() {
        guard root != 0, let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        self.port = port
        IONotificationPortSetDispatchQueue(port, .main)
        IOServiceAddInterestNotification(port, root, kIOGeneralInterest, { context, _, _, _ in
            guard let context else { return }
            // The notification port delivers on the main queue. Read the current lid
            // property so delayed or coalesced messages cannot replay stale edges.
            MainActor.assumeIsolated {
                Unmanaged<MacLid>.fromOpaque(context).takeUnretainedValue().changes.send(())
            }
        }, Unmanaged.passUnretained(self).toOpaque(), &notification)
    }

    deinit {
        if notification != 0 { IOObjectRelease(notification) }
        if let port { IONotificationPortDestroy(port) }
        if root != 0 { IOObjectRelease(root) }
    }
}

protocol PanelBrightness {
    func read() -> Float?
    func write(_ value: Float) -> Bool
}

func onlineDisplayIDs() -> [CGDirectDisplayID]? {
    var count: UInt32 = 0
    guard CGGetOnlineDisplayList(0, nil, &count) == .success else { return nil }
    guard count > 0 else { return [] }
    var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
    guard CGGetOnlineDisplayList(count, &ids, &count) == .success else { return nil }
    return Array(ids.prefix(Int(count)))
}

final class BuiltInPanel: PanelBrightness {
    private typealias Get = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias Set = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private let framework: UnsafeMutableRawPointer?
    private let getBrightness: Get?
    private let setBrightness: Set?
    private var lastBuiltIn: CGDirectDisplayID?

    init() {
        let path = "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices"
        let handle = dlopen(path, RTLD_LAZY | RTLD_LOCAL)
        framework = handle
        getBrightness = handle.flatMap { dlsym($0, "DisplayServicesGetBrightness") }
            .map { unsafeBitCast($0, to: Get.self) }
        setBrightness = handle.flatMap { dlsym($0, "DisplayServicesSetBrightness") }
            .map { unsafeBitCast($0, to: Set.self) }
    }

    deinit {
        if let framework { dlclose(framework) }
    }

    private func displayID() -> CGDirectDisplayID? {
        guard let ids = onlineDisplayIDs() else { return nil }
        if let id = ids.first(where: { CGDisplayIsBuiltin($0) != 0 }) {
            lastBuiltIn = id
            return id
        }
        // CoreGraphics can remove the built-in panel from the online list while
        // the lid is closed. Never use the main display as a fallback.
        guard let id = lastBuiltIn, CGDisplayIsOnline(id) == 0 || CGDisplayIsBuiltin(id) != 0 else { return nil }
        return id
    }

    func read() -> Float? {
        guard let getBrightness, setBrightness != nil, let id = displayID() else { return nil }
        var value: Float = 0
        guard getBrightness(id, &value) == 0, (0...1).contains(value) else { return nil }
        return value
    }

    func write(_ value: Float) -> Bool {
        guard let setBrightness, let id = displayID(), (0...1).contains(value) else { return false }
        return setBrightness(id, value) == 0
    }
}
