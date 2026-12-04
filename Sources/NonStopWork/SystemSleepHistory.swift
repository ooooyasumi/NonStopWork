import Darwin
import Foundation

struct SystemSleepHistory {
    private let defaults: UserDefaults
    private let readLastSleep: () -> DateInterval?
    private var preparingAt: Date?
    private var latest: DateInterval?

    init(defaults: UserDefaults, readLastSleep: @escaping () -> DateInterval?) {
        self.defaults = defaults
        self.readLastSleep = readLastSleep
        if let dates = defaults.array(forKey: "latestSystemSleep") as? [Date],
           dates.count == 2, dates[1] > dates[0] {
            latest = DateInterval(start: dates[0], end: dates[1])
        }
        refresh()
    }

    mutating func willSleep(at time: Date) { preparingAt = time }

    @discardableResult
    mutating func refresh(didWakeAt wake: Date? = nil) -> Bool {
        var candidate = readLastSleep()
        if let wake {
            // A paired system notification also works if the kernel record is unavailable or stale.
            if let start = preparingAt, wake > start, candidate.map({ $0.end <= start }) ?? true {
                candidate = DateInterval(start: start, end: wake)
            }
            preparingAt = nil
        }
        guard let candidate, candidate.duration > 0,
              latest.map({ candidate.end > $0.end }) ?? true else { return false }
        latest = candidate
        defaults.set([candidate.start, candidate.end], forKey: "latestSystemSleep")
        return true
    }

    func interrupted(since start: Date?, until end: Date) -> Bool {
        guard let start, end > start, let latest else { return false }
        // A wake at the start of a new timer belongs to the previous interval.
        return latest.end > start && latest.start < end
    }

    static func kernelInterval() -> DateInterval? {
        func timestamp(_ key: String) -> Date? {
            var time = timeval()
            var size = MemoryLayout<timeval>.size
            guard sysctlbyname(key, &time, &size, nil, 0) == 0, size == MemoryLayout<timeval>.size,
                  time.tv_sec > 0, (0..<1_000_000).contains(time.tv_usec) else { return nil }
            return Date(timeIntervalSince1970: Double(time.tv_sec) + Double(time.tv_usec) / 1_000_000)
        }
        guard let start = timestamp("kern.sleeptime"), let end = timestamp("kern.waketime"),
              end > start else { return nil }
        return DateInterval(start: start, end: end)
    }
}
