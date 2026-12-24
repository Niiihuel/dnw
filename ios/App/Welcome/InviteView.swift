import CoreKit
import DesignKit
import SwiftUI

/// El código para que entre la otra persona, y la espera.
struct InviteView: View {
    private enum Phase {
        case loading
        case ready(Code, until: Date)
        case expired
        case failed(String)
    }

    let space: Space
    let close: () -> Void
    @State private var phase = Phase.loading
    @State private var attempt = 0
    /// Ya estaba y pide volver a entrar: no hay cómo darse cuenta de que lo hizo.
    @State private var isReturning: Bool

    init(space: Space, close: @escaping () -> Void) {
        self.space = space
        self.close = close
        isReturning = space.partner != nil
    }

    private var hasJoined: Bool { !isReturning && space.partner != nil }

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                Text(hasJoined ? "Ya están los dos" : "Pasale este código").font(.brand(.largeTitle)).accessibilityAddTraits(.isHeader)
                if !hasJoined { code }
                CoupleView(me: space.me.profile, partner: space.partner?.profile, distance: hasJoined || isReturning ? 0 : 0.7, presence: hasJoined || isReturning ? 1 : 0.35)
                    .frame(maxWidth: 300)
                    .animation(.bouncy(duration: 1.1), value: hasJoined)
                    .padding(.top, 8)
                if hasJoined {
                    if let name = space.partner?.profile?.name { Text("Entró \(name).") } else { Text("Ya entró. Cuando termine de presentarse vas a ver su cara.") }
                } else if !isReturning {
                    Text("Esperando a que entre")
                }
            }
            .multilineTextAlignment(.center)
            .padding(26)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center)
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 10) {
                if hasJoined {
                    Button("Empezar", action: close).buttonStyle(.coral)
                } else {
                    if case .ready(let code, _) = phase {
                        ShareLink("Compartir el código", item: code.groups.joined(separator: " ")).labelStyle(.titleOnly).buttonStyle(.coral)
                    } else if case .loading = phase {} else {
                        Button("Crear otro código") { attempt += 1 }.buttonStyle(.coral)
                    }
                    Button(isReturning ? "Listo" : "Después", action: close).font(.brand(.headline)).frame(minHeight: 44)
                }
            }
            .padding(.horizontal, 26)
        }
        .foregroundStyle(.white)
        .background { Color.night.ignoresSafeArea() }
        .sensoryFeedback(.success, trigger: hasJoined)
        .task(id: attempt) { await wait() }
    }

    @ViewBuilder
    private var code: some View {
        switch phase {
        case .loading:
            ProgressView("Creando el código…").tint(.white).frame(minHeight: 110)
        case .ready(let code, let end):
            Text("Sirve una sola vez. Vence en \(Text(timerInterval: Date.now...max(end, .now), countsDown: true).bold().monospacedDigit()).")
                .foregroundStyle(.moonlight)
            HStack(spacing: 13) {
                ForEach(Array(code.groups.enumerated()), id: \.offset) { _, group in
                    HStack(spacing: 5) {
                        ForEach(Array(group.enumerated()), id: \.offset) { _, symbol in
                            Text(verbatim: String(symbol))
                                .font(.brand(.title))
                                .minimumScaleFactor(0.4)
                                .foregroundStyle(.deep)
                                .frame(maxWidth: .infinity, minHeight: 60)
                                .background(.white, in: .rect(cornerRadius: 12))
                        }
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: code.symbols).speechSpellsOutCharacters())
            .accessibilityIdentifier("código")
        case .expired:
            Text("El código venció. Creá otro cuando estén los dos listos.").foregroundStyle(.moonlight).frame(minHeight: 110)
        case .failed(let reason):
            Text(reason).foregroundStyle(.moonlight).frame(minHeight: 110)
        }
    }

    /// Pide un código y pregunta cada tanto si ya entró, hasta que vence.
    private func wait() async {
        guard !hasJoined else { return }
        phase = .loading
        do {
            let (code, end) = try await space.invite()
            phase = .ready(code, until: end)
            while !hasJoined, Date.now < end {
                try await Task.sleep(for: .seconds(2.5))
                if !isReturning { await space.sync() }
            }
            if !hasJoined { phase = .expired }
        } catch is CancellationError {
            return
        } catch {
            phase = .failed(explanation(of: error))
        }
    }
}
