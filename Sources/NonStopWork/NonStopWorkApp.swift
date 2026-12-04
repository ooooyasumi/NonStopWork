import AppKit

@main
enum NonStopWorkApp {
    @MainActor static func main() {
        let app = NSApplication.shared
        let defaults = UserDefaults.standard
        let lid = MacLid()
        let dimming = LidDimming(lid: lid, panel: BuiltInPanel(), defaults: defaults)
        let external = ExternalDisplaySleep(lid: lid, hardware: MacExternalDisplays())
        let session = Session(power: MacPowerSettings(), assertion: Caffeinate(), dimming: dimming,
                              external: external, defaults: defaults)
        let delegate = AppDelegate(session: session, screenTimer: ScreenOffTimer(lid: lid, defaults: defaults))
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
