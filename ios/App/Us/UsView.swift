import CoreKit
import DesignKit
import SwiftUI
import UserNotifications

/// Quiénes son, cómo se ve la app y cómo volver a entrar.
struct UsView: View {
    private enum Sheet: Identifiable {
        case name, face, together, invite
        var id: Self { self }
    }

    let session: Session
    let space: Space
    @State private var sheet: Sheet?
    @AppStorage(Appearance.key) private var appearance = Appearance.system

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Nosotros").font(.brand(.largeTitle)).foregroundStyle(.ink).accessibilityAddTraits(.isHeader)
                me
                look
                NoticesCard()
                PrivacyCard(lock: session.lock)
                RecoveryCard(space: space)
                again
                ExportCard(space: space)
                DeleteCard(session: session)
            }
            .padding(18)
            .padding(.bottom, 20)
        }
        .sheet(item: $sheet) { sheet in
            if sheet == .invite { InviteView(space: space) { self.sheet = nil } } else { ProfileEditor(space: space, sheet: sheet == .name ? .name : sheet == .face ? .face : .together) }
        }
    }

    private var me: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                FaceView(space.me.profile, isMe: true).frame(width: 72)
                Text(verbatim: space.me.profile?.name ?? "").font(.brand(.title2)).foregroundStyle(.ink)
            }
            ViewThatFits {
                HStack { edits }
                VStack { edits }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .carded()
    }

    @ViewBuilder
    private var edits: some View {
        Button("Nombre") { sheet = .name }.buttonStyle(ChunkyButtonStyle(.sun, isWide: false))
        Button("Cara") { sheet = .face }.buttonStyle(ChunkyButtonStyle(.sun, isWide: false))
        Button("Fecha") { sheet = .together }.buttonStyle(ChunkyButtonStyle(.sun, isWide: false))
    }

    private var look: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Colores").font(.brand(.headline)).foregroundStyle(.ink)
            Picker("Colores", selection: $appearance) {
                ForEach(Appearance.allCases, id: \.self) { Text($0.name) }
            }
            .pickerStyle(.segmented)
        }
        .carded()
    }

    private var again: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(space.partner == nil ? "Falta la otra persona" : "¿Perdió el teléfono y la llave?").font(.brand(.headline)).foregroundStyle(.ink)
            Text("Con un código tuyo entra desde cualquier teléfono y encuentra todo como estaba.").foregroundStyle(.soft)
            Button("Crear un código") { sheet = .invite }.buttonStyle(.onCard)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .carded()
    }
}

/// Las mismas páginas de la presentación, de a una.
private struct ProfileEditor: View {
    enum Page { case name, face, together }

    let space: Space
    let sheet: Page
    @State private var profile: Profile
    @State private var isBusy = false
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    init(space: Space, sheet: Page) {
        self.space = space
        self.sheet = sheet
        profile = space.me.profile ?? Profile(name: "", color: Palette.faces[0])
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button { dismiss() } label: { IconImage(.close) }.buttonStyle(IconButtonStyle()).accessibilityLabel("Cerrar")
            }
            .padding([.horizontal, .top], 18)
            Group {
                switch sheet {
                case .name: NamePage(profile: $profile, action: "Guardar", next: save)
                case .face: FacePage(profile: $profile, action: "Guardar", next: save)
                case .together: TogetherPage(profile: $profile, partner: space.partner?.profile, action: "Guardar", next: save)
                }
            }
            .disabled(isBusy)
            if let problem { Text(problem).font(.footnote).foregroundStyle(.ink).padding() }
        }
        .background { Color.page.ignoresSafeArea() }
        // En esta hoja se dibuja: que arrastrar no la cierre.
        .interactiveDismissDisabled(sheet == .face)
    }

    private func save() {
        isBusy = true
        problem = nil
        Task {
            do {
                try await space.save(profile)
                dismiss()
            } catch { problem = explanation(of: error) }
            isBusy = false
        }
    }
}

private struct NoticesCard: View {
    @State private var status: UNAuthorizationStatus?
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if status == .notDetermined || status == .denied {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Los avisos están apagados").font(.brand(.headline)).foregroundStyle(.ink)
                    Text("No te vas a enterar cuando te llegue un dibujo.").foregroundStyle(.soft)
                    Button("Activarlos") { Task { await turnOn() } }.buttonStyle(.onCard)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .carded()
            }
        }
        .task(id: scenePhase) { await read() }
    }

    private func read() async {
        status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    private func turnOn() async {
        if status == .notDetermined {
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
            await read()
        } else if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
            openURL(url)
        }
    }
}

private struct RecoveryCard: View {
    let space: Space
    @State private var isShown = false
    @State private var isBusy = false
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Tu llave").font(.brand(.headline)).foregroundStyle(.ink)
            Text("Para volver a entrar si perdés el teléfono.").foregroundStyle(.soft)
            if let code = space.recoveryCode {
                if isShown { RecoveryCodeCard(code: code) } else { Button("Mostrar mi llave") { isShown = true }.buttonStyle(.onCard) }
            } else {
                // Entró con un código de la otra persona: la llave vieja se perdió con el otro teléfono.
                Button("Crear una llave nueva", action: renew).buttonStyle(.onCard).disabled(isBusy)
            }
            if let problem { Text(problem).font(.footnote).foregroundStyle(.soft) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .carded()
    }

    private func renew() {
        guard let profile = space.me.profile else { return }
        isBusy = true
        problem = nil
        Task {
            do {
                try await space.save(profile, recovery: Code(.recovery))
                isShown = true
            } catch { problem = explanation(of: error) }
            isBusy = false
        }
    }
}
