import SwiftUI

@main
struct PythiloApp: App {
    init() { ScriptServices.install() }

    @AppStorage("holiday.appearance") private var holiday = HolidayAppearance.calendar
    @AppStorage("pythilo.appearance") private var appearanceRaw = AppAppearance.system.rawValue

    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(holiday.colorScheme ?? AppAppearance(rawValue: appearanceRaw)?.colorScheme)
                .tint(AppTheme.blue)
        }
    }
}
