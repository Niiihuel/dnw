import SwiftUI

@main
struct DNWApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup {
            SetupView(model: delegate.model)
        }
    }
}
