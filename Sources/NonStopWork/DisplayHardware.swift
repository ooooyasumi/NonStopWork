import Combine
import CoreGraphics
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

func onlineDisplayIDs() -> [CGDirectDisplayID]? {
    var count: UInt32 = 0
    guard CGGetOnlineDisplayList(0, nil, &count) == .success else { return nil }
    guard count > 0 else { return [] }
    // An attachment between the two queries must not leave an external display uncounted.
    let capacity = count + 1
    var ids = [CGDirectDisplayID](repeating: 0, count: Int(capacity))
    guard CGGetOnlineDisplayList(capacity, &ids, &count) == .success, count < capacity else { return nil }
    return Array(ids.prefix(Int(count)))
}
