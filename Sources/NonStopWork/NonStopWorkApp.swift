import AppKit

@main
enum NonStopWorkApp {
    @MainActor static func main() {
        let app = NSApplication.shared
        let defaults = UserDefaults.standard
        let lid = MacLid()
        let displays = LidDisplaySleep(lid: lid, hardware: MacDisplayPower())
        let session = Session(power: MacPowerSettings(), assertion: Caffeinate(), displays: displays, defaults: defaults)
        let delegate = AppDelegate(session: session, screenTimer: ScreenOffTimer(lid: lid, defaults: defaults))
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
