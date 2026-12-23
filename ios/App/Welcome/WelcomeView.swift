import CoreKit
import DesignKit
import SwiftUI

struct WelcomeView: View {
    let session: Session
    @State private var isBusy = false
    @State private var problem: String?
    @State private var isTogether = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    BigHeart(isTogether: isTogether || reduceMotion)
                        .frame(maxWidth: 300)
                        .onAppear { withAnimation(.bouncy(duration: 1.1).delay(0.3)) { isTogether = true } }
                    Text("Un lugar solo para ustedes dos").font(.brand(.largeTitle)).accessibilityAddTraits(.isHeader)
                    Text("Lo que se manden va cifrado. Ni quien cuida el servidor lo puede leer.").foregroundStyle(.moonlight)
                }
                .multilineTextAlignment(.center)
                .padding(26)
                .frame(maxWidth: .infinity)
            }
            .defaultScrollAnchor(.center)
            .scrollBounceBehavior(.basedOnSize)
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 10) {
                    if let problem { Text(problem).font(.callout).foregroundStyle(.sun).multilineTextAlignment(.center) }
                    Button("Crear nuestro espacio", action: create).buttonStyle(.coral)
                    NavigationLink("Tengo un código") { CodeEntryView(session: session, kind: .invitation) }.buttonStyle(.sun)
                    NavigationLink("Ya tenía dnw") { CodeEntryView(session: session, kind: .recovery) }
                        .font(.brand(.subheadline, weight: .bold))
                        .foregroundStyle(.moonlight)
                        .frame(minHeight: 44)
                }
                .disabled(isBusy)
                .padding(.horizontal, 26)
            }
            .foregroundStyle(.white)
            .background { Color.night.ignoresSafeArea() }
        }
        .environment(\.colorScheme, .dark)
    }

    private func create() {
        isBusy = true
        problem = nil
        Task {
            do { try await session.create() } catch { problem = explanation(of: error) }
            isBusy = false
        }
    }
}

/// Las dos mitades del ícono, que se juntan al abrir la app.
private struct BigHeart: View {
    let isTogether: Bool

    var body: some View {
        HeartHalves(left: Palette.faces[0], right: Palette.faces[1])
            .split(isTogether ? 0 : 0.12)
            .aspectRatio(1, contentMode: .fit)
            .accessibilityHidden(true)
    }
}

/// Para escribir el código que pasó la otra persona, o la llave propia.
struct CodeEntryView: View {
    let session: Session
    let kind: Code.Kind
    @State private var text = ""
    @State private var isBusy = false
    @State private var problem: String?
    @FocusState private var isTyping: Bool

    private var code: Code? { Code(kind, typed: text) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(kind == .invitation ? "Escribí el código" : "Escribí tu llave").font(.brand(.largeTitle)).accessibilityAddTraits(.isHeader)
                Text(kind == .invitation
                    ? "Son 8 letras y números. Te lo pasa la otra persona desde su teléfono y sirve 10 minutos."
                    : "Son 24 letras y números. La guardaste cuando empezaste. Si no la tenés, pedile un código a la otra persona y entrá con “Tengo un código”.")
                    .foregroundStyle(.moonlight)
                TextField(kind == .invitation ? "K7P4 MX2Q" : "XXXX XXXX XXXX XXXX XXXX XXXX", text: $text, axis: .vertical)
                    .font(.system(kind == .invitation ? .largeTitle : .title2, design: .monospaced, weight: .bold))
                    .foregroundStyle(.deep)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .keyboardType(.asciiCapable)
                    .focused($isTyping)
                    .padding(18)
                    .background(.white, in: .rect(cornerRadius: 20))
                    .environment(\.colorScheme, .light)
                    .accessibilityIdentifier("código")
                    .onChange(of: text) { problem = nil }
                if let problem { Text(problem).foregroundStyle(.sun) }
            }
            .padding(26)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom) {
            Button(action: enter) { if isBusy { ProgressView().tint(.deep) } else { Text("Entrar") } }
                .buttonStyle(.coral)
                .disabled(code == nil || isBusy)
                .padding(26)
        }
        .foregroundStyle(.white)
        .background { Color.night.ignoresSafeArea() }
        .onAppear { isTyping = true }
    }

    private func enter() {
        guard let code else { return }
        isBusy = true
        Task {
            do {
                switch kind {
                case .invitation: try await session.join(with: code)
                case .recovery: try await session.recover(with: code)
                }
            } catch { problem = explanation(of: error) }
            isBusy = false
        }
    }
}
