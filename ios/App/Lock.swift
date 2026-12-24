import CoreKit
import DesignKit
import LocalAuthentication
import SwiftUI

/// El bloqueo opcional con Face ID o con el código del teléfono.
@MainActor @Observable
final class Lock {
    private(set) var isOn: Bool
    private(set) var isLocked: Bool
    /// Por qué no se pudo prender.
    private(set) var problem: LocalizedStringKey?

    /// Va en una ventana propia: una tapa común quedaría por debajo de las hojas abiertas.
    @ObservationIgnored private var window: UIWindow?
    @ObservationIgnored private var isAsking = false
    /// Se pide solo una vez por bloqueo. Si la persona cancela, queda el botón.
    @ObservationIgnored private var hasAsked = false

    init() {
        let isOn = Privacy.store.bool(forKey: Privacy.locksKey)
        self.isOn = isOn
        isLocked = isOn
    }

    func phaseChanged(to phase: ScenePhase) {
        guard isOn else { return }
        switch phase {
        case .background:
            isLocked = true
            hasAsked = false
            cover()
        case .inactive:
            // Lo que se ve al cambiar de app.
            cover()
        case .active:
            guard isLocked else { return uncover() }
            cover()
            guard !hasAsked else { return }
            hasAsked = true
            Task { await unlock() }
        @unknown default:
            break
        }
    }

    func unlock() async {
        guard !isAsking else { return }
        isAsking = true
        defer { isAsking = false }
        switch await ask() {
        case .success: break
        // Le sacaron el código al teléfono: no hay con qué comprobar nada, y para eso hubo que saberlo.
        case .failure(LAError.passcodeNotSet): turnOff()
        case .failure: return
        }
        isLocked = false
        uncover()
    }

    /// Antes de prenderlo se prueba una vez, para no dejar a nadie afuera.
    func turnOn() async {
        problem = nil
        switch await ask() {
        case .success:
            isOn = true
            Privacy.store.set(true, forKey: Privacy.locksKey)
        case .failure(LAError.passcodeNotSet): problem = "Primero ponele un código a tu iPhone, en Ajustes."
        case .failure: break
        }
    }

    func turnOff() {
        isOn = false
        Privacy.store.set(false, forKey: Privacy.locksKey)
    }

    private func ask() async -> Result<Void, any Error> {
        do {
            _ = try await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: String(localized: "Para ver lo de ustedes."))
            return .success(())
        } catch { return .failure(error) }
    }

    private func cover() {
        guard window == nil, let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        let cover = UIWindow(windowScene: scene)
        cover.windowLevel = .alert + 1
        cover.rootViewController = UIHostingController(rootView: LockView(lock: self))
        cover.accessibilityViewIsModal = true
        cover.makeKeyAndVisible()
        window = cover
    }

    private func uncover() {
        window?.isHidden = true
        window = nil
    }
}

private struct LockView: View {
    let lock: Lock

    var body: some View {
        if lock.isLocked {
            NoticeView(title: "Está con llave", detail: "Desbloqueala para ver lo de ustedes.") {
                Button("Desbloquear") { Task { await lock.unlock() } }.buttonStyle(.coral)
            }
        } else {
            Color.night.ignoresSafeArea()
        }
    }
}
