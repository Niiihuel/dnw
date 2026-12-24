import CoreKit
import DesignKit
import SwiftUI

struct RootView: View {
    let session: Session
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            switch session.state {
            case .starting: Color.night.ignoresSafeArea()
            case .outside: WelcomeView(session: session)
            case .inside(let space): InsideView(session: session, space: space)
            case .broken:
                NoticeView(title: "No pudimos abrir tus datos", detail: "Desbloqueá el teléfono y probá de nuevo.") {
                    Button("Probar de nuevo") { session.start() }.buttonStyle(.coral)
                }
            }
        }
        .onOpenURL { session.open($0) }
        .onChange(of: scenePhase, initial: true) { _, phase in session.lock.phaseChanged(to: phase) }
        .task(id: scenePhase) {
            if scenePhase == .active { await session.refresh() }
        }
    }
}

private struct InsideView: View {
    let session: Session
    let space: Space

    var body: some View {
        if space.connection == .closed {
            ClosedView(session: session, space: space)
        } else if !space.isLoaded {
            if space.connection == .offline {
                NoticeView(title: "Sin conexión", detail: "Ya entraste. Falta traer lo que hay en el espacio.") {
                    Button("Probar de nuevo") { Task { await session.refresh() } }.buttonStyle(.coral)
                }
            } else {
                ZStack {
                    Color.night.ignoresSafeArea()
                    ProgressView("Entrando…").tint(.white).foregroundStyle(.white)
                }
            }
        } else if session.isSettingUp || space.me.profile == nil {
            SetupView(session: session, space: space)
        } else {
            HomeView(session: session, space: space)
        }
    }
}

/// Un cartel de pantalla completa, con lo que se puede hacer.
struct NoticeView<Actions: View>: View {
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    @ViewBuilder let actions: Actions

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                CoupleView(me: nil, partner: nil, distance: 0.7).frame(maxWidth: 260)
                Text(title).font(.brand(.title)).accessibilityAddTraits(.isHeader)
                Text(detail).foregroundStyle(.moonlight)
                actions.padding(.top, 12)
            }
            .multilineTextAlignment(.center)
            .foregroundStyle(.white)
            .padding(26)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center)
        .scrollBounceBehavior(.basedOnSize)
        .background { Color.night.ignoresSafeArea() }
    }
}

/// Esta persona entró desde otro teléfono, o pasaron 90 días. Nunca vuelve a entrar sola: dos teléfonos se echarían entre sí.
private struct ClosedView: View {
    let session: Session
    let space: Space
    @State private var problem: String?
    @State private var isBusy = false

    var body: some View {
        NoticeView(title: "Se cerró tu sesión acá", detail: "Entraste desde otro teléfono, o hace mucho que no abrías la app.") {
            if let code = space.recoveryCode {
                Button("Volver a entrar en este") {
                    isBusy = true
                    Task {
                        do { try await session.recover(with: code) } catch { problem = explanation(of: error) }
                        isBusy = false
                    }
                }
                .buttonStyle(.coral)
                .disabled(isBusy)
            }
            Button("Entrar con un código") { session.leave() }.buttonStyle(.sun)
            if let problem { Text(problem).foregroundStyle(.sun) }
        }
    }
}
