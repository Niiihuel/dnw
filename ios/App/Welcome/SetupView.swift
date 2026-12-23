import CoreKit
import UserNotifications
import DesignKit
import DrawingKit
import SwiftUI

/// Las páginas de presentación, una pregunta por vez. Lo único obligatorio es el nombre y guardar la llave.
struct SetupView: View {
    enum Step: Int, CaseIterable { case name, face, together, recovery, notices, invite }

    let session: Session
    let space: Space
    @State private var step = Step.name
    @State private var profile: Profile
    @State private var recovery = Code(.recovery)

    init(session: Session, space: Space) {
        self.session = session
        self.space = space
        // Quien entra segundo arranca con otro color y con la fecha que ya puso la otra persona.
        let partner = space.partner?.profile
        let isFirst = partner == nil || partner?.color == Palette.faces[1]
        _profile = State(initialValue: Profile(name: "", color: Palette.faces[isFirst ? 0 : 1], together: partner?.together))
    }

    var body: some View {
        VStack(spacing: 0) {
            if step != .invite {
                HStack {
                    Button { back() } label: { Label { Text("Atrás") } icon: { IconImage(.undo) } }
                        .buttonStyle(IconButtonStyle())
                        // Con el perfil ya guardado no hay nada que corregir atrás.
                        .opacity(step == .name || step.rawValue > Step.recovery.rawValue ? 0 : 1)
                        .disabled(step == .name || step.rawValue > Step.recovery.rawValue)
                    ProgressView(value: Double(step.rawValue + 1), total: Double(Step.allCases.count)).tint(.coral)
                        .accessibilityLabel("Página \(step.rawValue + 1) de \(Step.allCases.count)")
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 8)
            }
            page.transition(.opacity).id(step)
        }
        .background { (step == .invite ? Color.night : Color.page).ignoresSafeArea() }
        .animation(.snappy, value: step)
        .onAppear { session.isSettingUp = true }
    }

    @ViewBuilder
    private var page: some View {
        switch step {
        case .name: NamePage(profile: $profile, action: "Seguir", next: next)
        case .face: FacePage(profile: $profile, action: "Seguir", next: next)
        case .together: TogetherPage(profile: $profile, partner: space.partner?.profile, action: "Seguir", next: next)
        case .recovery: RecoveryPage(code: recovery) {
            try await space.save(profile, recovery: recovery)
            next()
        }
        case .notices: NoticesPage(next: next)
        case .invite: InviteView(space: space, close: next)
        }
    }

    private func next() {
        // Si la otra persona ya está, no hace falta ningún código.
        if step == .invite || (step == .notices && space.partner != nil) {
            session.isSettingUp = false
        } else if let next = Step(rawValue: step.rawValue + 1) {
            step = next
        }
    }

    private func back() {
        if let previous = Step(rawValue: step.rawValue - 1) { step = previous }
    }
}

/// Título, explicación, contenido y los botones siempre a mano.
struct Page<Content: View, Actions: View>: View {
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    /// Donde se dibuja con el dedo no puede haber desplazamiento.
    var scrolls = true
    @ViewBuilder let content: Content
    @ViewBuilder let actions: Actions

    var body: some View {
        if scrolls {
            ScrollView { stack }
                .scrollBounceBehavior(.basedOnSize)
                .scrollDismissesKeyboard(.interactively)
                .safeAreaInset(edge: .bottom) { VStack(spacing: 10) { actions }.padding(22).background(.page) }
        } else {
            VStack(spacing: 0) {
                stack.frame(maxHeight: .infinity, alignment: .top)
                VStack(spacing: 10) { actions }.padding(22)
            }
        }
    }

    private var stack: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(title).font(.brand(.largeTitle)).foregroundStyle(.ink).accessibilityAddTraits(.isHeader)
            Text(detail).foregroundStyle(.soft)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 22)
        .padding(.top, 8)
    }
}

struct NamePage: View {
    @Binding var profile: Profile
    let action: LocalizedStringKey
    let next: () -> Void
    @FocusState private var isTyping: Bool

    private var isReady: Bool { !profile.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        Page(title: "¿Cómo te llamás?", detail: "Así te va a ver la otra persona. Puede ser un apodo.") {
            TextField("Tu nombre", text: $profile.name)
                .font(.brand(.title2))
                .textContentType(.nickname)
                .submitLabel(.done)
                .focused($isTyping)
                .fieldLook()
                .accessibilityIdentifier("nombre")
                // En los widgets entra poco más que eso.
                .onChange(of: profile.name) { _, name in if name.count > 24 { profile.name = String(name.prefix(24)) } }
            OptionalDay(title: "Tu cumpleaños", day: $profile.birthday, start: Day(year: 2000, month: 1, day: 1))
        } actions: {
            Button(action) {
                profile.name = profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
                next()
            }
            .buttonStyle(.coral)
            .disabled(!isReady)
        }
        .onAppear { isTyping = profile.name.isEmpty }
    }
}

struct FacePage: View {
    @Binding var profile: Profile
    let action: LocalizedStringKey
    let next: () -> Void
    @State private var pad: Sketchpad

    init(profile: Binding<Profile>, action: LocalizedStringKey, next: @escaping () -> Void) {
        _profile = profile
        self.action = action
        self.next = next
        let face = profile.wrappedValue.face.flatMap { try? Artwork(data: $0) }
        _pad = State(initialValue: Sketchpad(face ?? Artwork(), color: Painter.ink, thickness: 7))
    }

    var body: some View {
        Page(title: "Dibujate", detail: "Esta va a ser tu cara en la app. Después la podés cambiar.", scrolls: false) {
            ZStack {
                Circle().fill(Color(hex: profile.color))
                if pad.artwork.isEmpty, !pad.isDrawing {
                    Text("Tu cara acá").font(.brand(.title3)).foregroundStyle(.deep).allowsHitTesting(false)
                }
                SketchCanvas(pad: pad)
                    .clipShape(.circle)
                    .accessibilityLabel("Lienzo para dibujar tu cara")
                    .accessibilityAddTraits(.allowsDirectInteraction)
            }
            .aspectRatio(1, contentMode: .fit)
            .frame(maxWidth: 340, maxHeight: .infinity)
            .frame(maxWidth: .infinity)
            ColorRow(colors: Palette.faces, selection: profile.color) { profile.color = $0 }
        } actions: {
            HStack(spacing: 12) {
                Button("Borrar") { pad.clear() }.buttonStyle(.plainChunky).disabled(pad.artwork.isEmpty)
                Button(action) {
                    // Si no dibuja nada, queda la de fábrica.
                    profile.face = pad.artwork.isEmpty ? nil : try? pad.artwork.data()
                    next()
                }
                .buttonStyle(.coral)
            }
        }
    }
}

struct TogetherPage: View {
    @Binding var profile: Profile
    let partner: Profile?
    let action: LocalizedStringKey
    let next: () -> Void

    var body: some View {
        Page(title: "¿Desde cuándo están juntos?", detail: "Para contar los días. La fecha la confirman los dos.") {
            if let partner, let day = partner.together {
                HStack(spacing: 12) {
                    FaceView(partner, isMe: false).frame(width: 44)
                    Text("\(partner.name) puso \(day.date(), format: .dateTime.day().month(.wide).year()).").foregroundStyle(.ink)
                }
                .carded()
            }
            OptionalDay(title: "Desde el", day: $profile.together, start: Day(.now))
        } actions: {
            Button(action, action: next).buttonStyle(.coral)
        }
    }
}

/// Una fecha que se puede dejar sin poner.
private struct OptionalDay: View {
    let title: LocalizedStringKey
    @Binding var day: Day?
    let start: Day

    var body: some View {
        HStack {
            Text(title).font(.brand(.headline)).foregroundStyle(.ink)
            Spacer()
            if let day {
                DatePicker(title, selection: Binding(get: { day.date() }, set: { self.day = Day($0) }), in: ...Date.now, displayedComponents: .date)
                    .labelsHidden()
                Button { self.day = nil } label: { Label { Text("Quitar la fecha") } icon: { IconImage(.close) } }
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.soft)
                    .frame(minWidth: 44, minHeight: 44)
            } else {
                Button("Poner la fecha") { day = start }
                    .font(.brand(.headline))
                    .foregroundStyle(.ink)
                    .frame(minHeight: 44)
                    .underline()
            }
        }
        .carded()
    }
}

struct RecoveryPage: View {
    let code: Code
    /// Guarda la llave en el servidor.
    let save: () async throws -> Void
    @State private var isBusy = false
    @State private var problem: String?

    var body: some View {
        Page(title: "Guardá tu llave", detail: "Si perdés el teléfono, con esto volvés a entrar. Nadie más la tiene: ni quien cuida el servidor. También queda en tu llavero de iCloud.") {
            RecoveryCodeCard(code: code)
        } actions: {
            if let problem { Text(problem).foregroundStyle(.ink).multilineTextAlignment(.center) }
            Button {
                isBusy = true
                problem = nil
                Task {
                    do { try await save() } catch { problem = explanation(of: error) }
                    isBusy = false
                }
            } label: {
                if isBusy { ProgressView().tint(.deep) } else { Text("Ya la guardé") }
            }
            .buttonStyle(.coral)
            .disabled(isBusy)
        }
    }
}

struct RecoveryCodeCard: View {
    let code: Code
    @State private var wasCopied = false

    private var text: String { code.groups.joined(separator: " ") }

    var body: some View {
        VStack(spacing: 14) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(Array(code.groups.enumerated()), id: \.offset) { _, group in
                    Text(verbatim: group)
                        .font(.system(.title3, design: .monospaced, weight: .bold))
                        .minimumScaleFactor(0.5)
                        .lineLimit(1)
                        .foregroundStyle(.deep)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(.paper, in: .rect(cornerRadius: 14))
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Tu llave: \(Text(verbatim: text).speechSpellsOutCharacters())"))
            HStack(spacing: 12) {
                Button {
                    // Sin pasar por el portapapeles de los otros aparatos, y por un minuto.
                    UIPasteboard.general.setItems([["public.utf8-plain-text": text]], options: [.localOnly: true, .expirationDate: Date.now + 60])
                    wasCopied = true
                } label: {
                    Label { Text(wasCopied ? "Copiada" : "Copiar") } icon: { IconImage(wasCopied ? .check : .copy) }
                }
                .buttonStyle(ChunkyButtonStyle(.plain))
                ShareLink(item: text) { Label { Text("Guardar") } icon: { IconImage(.share) } }.buttonStyle(ChunkyButtonStyle(.plain))
            }
        }
        .carded()
    }
}

private struct NoticesPage: View {
    let next: () -> Void

    var body: some View {
        Page(title: "Que no se te pase", detail: "Te avisamos cuando te llega un dibujo, y nada más.") {
            LastDrawingCard(
                image: Painter.preview(of: .sample, pixels: 600).flatMap { UIImage(data: $0) }, author: nil, caption: Text("recién"), isWide: false
            )
            .aspectRatio(1, contentMode: .fit)
            .frame(maxWidth: 260)
            .background(.paper, in: .rect(cornerRadius: 28))
            .clipShape(.rect(cornerRadius: 28))
            .overlay { RoundedRectangle(cornerRadius: 28).strokeBorder(.line, lineWidth: 2) }
            .frame(maxWidth: .infinity)
            .accessibilityHidden(true)
        } actions: {
            Button("Activar los avisos") {
                Task {
                    // iOS pregunta una sola vez. Si dice que no, después se cambia en Ajustes.
                    _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
                    next()
                }
            }
            .buttonStyle(.coral)
            Button("Ahora no", action: next).font(.brand(.headline)).foregroundStyle(.ink).frame(minHeight: 44)
        }
    }
}

extension Artwork {
    /// Para mostrar cómo queda un dibujo antes de que haya uno.
    static let sample = Artwork([.sticker(Sticker(Sticker.builtIn[1].strokes, placement: Placement(size: 0.8)))])
}

struct ColorRow: View {
    let colors: [String]
    let selection: String?
    let pick: (String) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(colors.enumerated()), id: \.element) { index, color in
                Button { pick(color) } label: {
                    Circle()
                        .fill(Color(hex: color))
                        .strokeBorder(.deep.opacity(0.18), lineWidth: 2)
                        .frame(width: 32, height: 32)
                        .padding(5)
                        .overlay { if color == selection { Circle().strokeBorder(.ink, lineWidth: 3) } }
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Color \(index + 1)")
                .accessibilityAddTraits(color == selection ? .isSelected : [])
            }
        }
    }
}

extension View {
    /// El recuadro para escribir.
    func fieldLook() -> some View {
        padding(.horizontal, 16)
            .frame(minHeight: 56)
            .foregroundStyle(.ink)
            .background(.page, in: .rect(cornerRadius: 18))
            .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(.line, lineWidth: 2) }
    }
}
