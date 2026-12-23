import DesignKit
import SwiftUI

@main
struct DNWApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @AppStorage(Appearance.key) private var appearance = Appearance.system

    var body: some Scene {
        WindowGroup {
            RootView(session: delegate.session)
                .preferredColorScheme(appearance.scheme)
                .tint(.coralShade)
        }
    }
}

enum Appearance: String, CaseIterable {
    case system, light, dark

    static let key = "appearance"

    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    var name: LocalizedStringKey {
        switch self {
        case .system: "Como el teléfono"
        case .light: "Claro"
        case .dark: "Oscuro"
        }
    }
}
