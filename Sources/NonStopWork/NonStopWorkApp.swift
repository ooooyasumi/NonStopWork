import AppKit

@main
enum NonStopWorkApp {
    @MainActor static func main() {
        let app = NSApplication.shared
        let defaults = UserDefaults.standard
        let dimming = LidDimming(lid: MacLid(), panel: BuiltInPanel(), defaults: defaults)
        let session = Session(power: MacPowerSettings(), assertion: Caffeinate(), dimming: dimming, defaults: defaults)
        let delegate = AppDelegate(session: session)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
