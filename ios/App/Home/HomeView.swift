import CoreKit
import DesignKit
import DrawingKit
import SwiftUI

struct HomeView: View {
    enum Section { case feed, us }

    let session: Session
    let space: Space
    @State private var section = Section.feed
    @State private var easel: Easel?

    var body: some View {
        Group {
            switch section {
            case .feed: FeedView(session: session, space: space, draw: draw)
            case .us: UsView(session: session, space: space)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { BottomBar(section: $section) { draw(.own) } }
        .background { Color.page.ignoresSafeArea() }
        .fullScreenCover(item: $easel) { DrawView(easel: $0) }
        .onChange(of: session.shown) { if session.shown != nil { section = .feed } }
        .onChange(of: session.isAwaited, initial: true) {
            guard session.isAwaited else { return }
            session.isAwaited = false
            draw(.shared)
        }
    }

    /// Cada cosa sigue como quedó la última vez.
    private func draw(_ kind: Easel.Kind) {
        if case .shared = kind, easel?.line != nil { return }
        easel?.saveDraft()
        easel = Easel(kind, in: space)
    }
}

private struct BottomBar: View {
    @Binding var section: HomeView.Section
    let draw: () -> Void

    var body: some View {
        HStack {
            tab(.feed, "Inicio", .home)
            Button(action: draw) { Label { Text("Dibujar") } icon: { IconImage(.brush) } }
                .buttonStyle(.coral)
                .fixedSize()
                .padding(.top, -14)
            tab(.us, "Nosotros", .couple)
        }
        .padding(.horizontal, 18)
        .padding(.top, 6)
        .background(alignment: .top) { Color.line.frame(height: 2) }
        .background { Color.page.ignoresSafeArea() }
        // Tres botones en una fila: la letra más grande no entra, y con dos toques se lee en grande.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private func tab(_ target: HomeView.Section, _ title: LocalizedStringKey, _ icon: Icon) -> some View {
        Button { section = target } label: {
            VStack(spacing: 2) {
                IconImage(icon)
                Text(title).font(.brand(.footnote, weight: .bold)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(section == target ? .ink : .soft)
            .frame(maxWidth: .infinity, minHeight: 52)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(section == target ? .isSelected : [])
    }
}

private struct FeedView: View {
    let session: Session
    let space: Space
    let draw: (Easel.Kind) -> Void
    /// `nil` es el último.
    @State private var selected: UUID?
    @State private var isInviting = false
    @State private var isShowingAlbum = false
    @State private var isPastTheSky = false
    /// Lo que se eligió dibujar desde el álbum, que primero se tiene que cerrar.
    @State private var next: Easel.Kind?

    private var drawing: Drawing? {
        // Un aviso o un widget pueden traer la mitad de uno que ya está entero.
        space.drawings.first { $0.id == selected || $0.id.twin == selected } ?? space.drawings.first
    }

    var body: some View {
        GeometryReader { proxy in
            ScrollViewReader { scroller in
                ScrollView {
                    VStack(spacing: 18) {
                        header(topInset: proxy.safeAreaInsets.top).id("top")
                        VStack(spacing: 18) {
                            if space.connection == .offline { OfflineNote() }
                            if space.partner == nil { MissingPartner { isInviting = true } }
                            if let drawing {
                                DrawingCard(space: space, drawing: drawing, draw: draw).id(drawing.id)
                            } else {
                                FirstDrawing { draw(.own) }
                            }
                            if space.partner?.profile != nil { ForTwo(draw: draw) }
                            Together(space: space)
                            if space.drawings.count > 1 {
                                AlbumStrip(space: space, selected: drawing?.id, pick: { show($0, with: scroller) }, open: { isShowingAlbum = true })
                            }
                        }
                        .padding(.horizontal, 18)
                    }
                    .padding(.bottom, 28)
                }
                .ignoresSafeArea(edges: .top)
                // El desenfoque de arriba hace falta con texto debajo de la hora, no con el cielo.
                .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y > 220 } action: { isPastTheSky = $1 }
                .scrollEdgeEffectHidden(!isPastTheSky, for: .top)
                .refreshable { await session.refresh() }
                .onChange(of: session.shown, initial: true) {
                    guard let id = session.shown else { return }
                    session.shown = nil
                    show(id, with: scroller)
                }
                // Lo recién dibujado, o lo que acaba de llegar, va primero.
                .onChange(of: space.drawings.first?.id) { show(nil, with: scroller) }
            }
        }
        .sheet(isPresented: $isShowingAlbum) {
            if let next { draw(next) }
            next = nil
        } content: {
            AlbumView(space: space) {
                next = $0
                isShowingAlbum = false
            }
        }
        .fullScreenCover(isPresented: $isInviting) { InviteView(space: space) { isInviting = false } }
    }

    private func show(_ id: UUID?, with scroller: ScrollViewProxy) {
        selected = id
        withAnimation { scroller.scrollTo("top", anchor: .top) }
    }

    private func header(topInset: CGFloat) -> some View {
        TimelineView(.everyMinute) { timeline in
            let partner = space.partner?.profile
            SkyHeader(
                me: .init(name: Text("Vos"), profile: space.me.profile, timeZone: .current),
                partner: .init(name: Text(verbatim: partner?.name ?? "…"), profile: partner, timeZone: partner.flatMap { TimeZone(identifier: $0.timeZone) } ?? .current),
                // Hasta la fase 2 no se sabe a cuánto están.
                date: timeline.date, distance: 0.7, presence: partner == nil ? 0.35 : 1, topInset: topInset
            )
        }
    }
}

/// Un dibujo grande, con quién lo hizo, para repetirlo y para decir que gustó.
struct DrawingCard: View {
    let space: Space
    let drawing: Drawing
    let draw: (Easel.Kind) -> Void
    @State private var artwork: Artwork?
    @State private var take = 0
    @State private var isLoading = false
    @State private var problem: String?
    @AppStorage private var isUncovered: Bool

    init(space: Space, drawing: Drawing, draw: @escaping (Easel.Kind) -> Void) {
        self.space = space
        self.drawing = drawing
        self.draw = draw
        _isUncovered = AppStorage(wrappedValue: false, uncoveredKey(drawing))
    }

    private var isMine: Bool { drawing.author == space.me.id }
    private var author: Profile? { (isMine ? space.me : space.partner)?.profile }
    /// Lo hicieron entre los dos.
    private var isOurs: Bool { space.firstHalf(of: drawing) != nil || Set(artwork?.authors ?? []).count > 1 }
    private var isWaiting: Bool { artwork?.isWaiting ?? false }
    private var isCovered: Bool { !isUncovered && space.firstHalf(of: drawing) != nil }
    private var name: Text { isOurs ? Text("Los dos") : isMine ? Text("Vos") : Text(verbatim: author?.name ?? "") }

    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                Color.paper
                if let artwork, take > 0 { ReplayView(artwork).id(take) } else { DrawingImage(space: space, drawing: drawing) }
            }
            .aspectRatio(1, contentMode: .fit)
            .clipShape(.rect(cornerRadius: 28))
            .overlay { RoundedRectangle(cornerRadius: 28).strokeBorder(.line, lineWidth: 2) }
            .onTapGesture { if isCovered { isUncovered = true } }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(isOurs ? Text("Dibujo de los dos") : Text("Dibujo de \(isMine ? String(localized: "vos") : author?.name ?? "")"))
            .accessibilityAddTraits(.isImage)
            if isCovered {
                Button("Destapar la mitad de \(space.partner?.profile?.name ?? "")") { isUncovered = true }
                    .buttonStyle(.coral)
            } else if isWaiting, !isMine, let artwork {
                Button("Hacer mi mitad") { draw(.right(drawing, artwork)) }.buttonStyle(.coral)
            } else if isWaiting {
                Text("Cuando \(space.partner?.profile?.name ?? "") haga su mitad, se ven las dos.").font(.subheadline).foregroundStyle(.soft)
            }
            HStack(spacing: 10) {
                HStack(spacing: -16) {
                    FaceView(author, isMe: isMine).frame(width: 44)
                    if isOurs { FaceView((isMine ? space.partner : space.me)?.profile, isMe: !isMine).frame(width: 44) }
                }
                VStack(alignment: .leading, spacing: 1) {
                    name.font(.brand(.headline))
                    if drawing.isPending {
                        Text("Sale cuando haya conexión").foregroundStyle(.soft)
                    } else {
                        Text(.currentDate, format: .reference(to: drawing.sentAt)).foregroundStyle(.soft)
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.ink)
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                if !isWaiting {
                    Button(action: replay) {
                        if isLoading { ProgressView() } else { IconImage(.replay) }
                    }
                    .buttonStyle(IconButtonStyle())
                    .accessibilityLabel("Ver cómo se dibujó")
                    .disabled(isLoading || isCovered)
                    love
                }
            }
            if let problem { Text(problem).font(.footnote).foregroundStyle(.soft).frame(maxWidth: .infinity, alignment: .leading) }
        }
        .sensoryFeedback(.success, trigger: isUncovered)
        // Con los trazos se sabe si es de los dos y si falta una mitad. Sin conexión, prueba de nuevo cuando vuelve.
        .task(id: space.connection) { if artwork == nil { artwork = try? await load() } }
    }

    private func load() async throws -> Artwork { try await Artwork(data: space.document(of: drawing)) }

    @ViewBuilder
    private var love: some View {
        if isMine {
            if drawing.loved {
                IconImage(.heartFill).foregroundStyle(.coral).frame(minWidth: 48, minHeight: 48)
                    .accessibilityElement().accessibilityLabel("Le gustó")
            }
        } else {
            Button {
                problem = nil
                Task {
                    do { try await space.love(drawing, !drawing.loved) } catch { problem = explanation(of: error) }
                }
            } label: {
                IconImage(drawing.loved ? .heartFill : .heart)
            }
            .buttonStyle(IconButtonStyle(isOn: drawing.loved, tint: .coral))
            .accessibilityLabel("Me gusta")
            .accessibilityAddTraits(drawing.loved ? .isSelected : [])
            .sensoryFeedback(.success, trigger: drawing.loved) { _, now in now }
        }
    }

    private func replay() {
        problem = nil
        guard artwork == nil else { return take += 1 }
        isLoading = true
        Task {
            do {
                artwork = try await load()
                take += 1
            } catch {
                problem = explanation(of: error)
            }
            isLoading = false
        }
    }
}

/// En este teléfono ya se destapó la mitad de la otra persona.
private func uncoveredKey(_ drawing: Drawing) -> String { "uncovered-\(drawing.id)" }

/// En uno hecho en mitades, tapa la de la otra persona hasta que se la destapa.
private struct Cover: View {
    let space: Space
    let drawing: Drawing
    @AppStorage private var isUncovered: Bool

    init(space: Space, drawing: Drawing) {
        self.space = space
        self.drawing = drawing
        _isUncovered = AppStorage(wrappedValue: false, uncoveredKey(drawing))
    }

    var body: some View {
        // La izquierda es siempre de quien empezó.
        let isLeft = drawing.author == space.me.id
        GeometryReader { proxy in
            let width = proxy.size.width / 2
            Curtain(isLeft ? .left : .right, author: space.partner?.profile, isMe: false)
                .frame(width: width)
                .offset(x: (isLeft ? 0 : width) + (isUncovered ? (isLeft ? -width : width) : 0))
        }
        .animation(.spring(duration: 1, bounce: 0.15), value: isUncovered)
    }
}

/// La imagen de un dibujo: del teléfono si está, y si no, la baja.
struct DrawingImage: View {
    private enum Phase { case loading, ready(UIImage), failed }

    let space: Space
    let drawing: Drawing
    @State private var phase = Phase.loading
    @State private var attempt = 0
    private static let ready = NSCache<NSUUID, UIImage>()

    var body: some View {
        ZStack {
            Color.paper
            switch phase {
            case .loading: ProgressView().tint(.deep)
            case .ready(let image): Image(uiImage: image).resizable().scaledToFit()
            case .failed:
                Button { attempt += 1 } label: { IconImage(.offline) }
                    .foregroundStyle(.deep.opacity(0.5))
                    .accessibilityLabel("Bajar de nuevo")
            }
            if space.firstHalf(of: drawing) != nil { Cover(space: space, drawing: drawing) }
        }
        .task(id: attempt) { await load() }
    }

    private func load() async {
        let key = drawing.id as NSUUID
        if let image = Self.ready.object(forKey: key) { return phase = .ready(image) }
        phase = .loading
        guard let data = try? await space.preview(of: drawing), let image = await UIImage(data: data)?.byPreparingForDisplay() else {
            // Si la vista salió de la pantalla no es un error.
            if !Task.isCancelled { phase = .failed }
            return
        }
        Self.ready.setObject(image, forKey: key)
        phase = .ready(image)
    }
}

/// Lo que se dibuja con la otra persona.
private struct ForTwo: View {
    let draw: (Easel.Kind) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
        VStack(alignment: .leading, spacing: 10) {
            Text("De a dos").font(.brand(.title2)).foregroundStyle(.ink).accessibilityAddTraits(.isHeader)
            layout {
                option("Dibujar juntos", "En la misma hoja, a la vez", .couple) { draw(.shared) }
                option("Mitad y mitad", "Cada uno su lado, sin ver el otro", .halves) { draw(.left) }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func option(_ title: LocalizedStringKey, _ detail: LocalizedStringKey, _ icon: Icon, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                IconImage(icon)
                Text(title)
                Text(detail).font(.footnote).foregroundStyle(.soft)
            }
            .padding(.vertical, 6)
            .frame(maxHeight: .infinity)
        }
        .buttonStyle(.plainChunky)
        .accessibilityLabel(title)
        .accessibilityHint(detail)
    }
}

private struct Together: View {
    let space: Space
    @State private var problem: String?

    var body: some View {
        let (me, partner) = (space.me.profile, space.partner?.profile)
        let today = Day(.now)
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                if let day = me?.together ?? partner?.together {
                    Tile(number: day.days(to: today), caption: "días juntos")
                }
                if let partner, let birthday = partner.birthday {
                    let left = birthday.daysToAnniversary(from: today)
                    if left == 0 { Tile(number: nil, caption: "¡Hoy cumple \(partner.name)!") } else { Tile(number: left, caption: "días para el cumple de \(partner.name)") }
                }
            }
            if let mine = me?.together, let partner, let other = partner.together, mine != other {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Pusieron fechas distintas").font(.brand(.headline)).foregroundStyle(.ink)
                    Text("Vos pusiste \(mine.date(), format: .dateTime.day().month(.wide).year()) y \(partner.name) puso \(other.date(), format: .dateTime.day().month(.wide).year()).")
                        .foregroundStyle(.soft)
                    Button("Usar la de \(partner.name)") {
                        problem = nil
                        Task { do { try await agree(on: other) } catch { problem = explanation(of: error) } }
                    }
                    .buttonStyle(.onCard)
                    if let problem { Text(problem).font(.footnote).foregroundStyle(.soft) }
                }
                .carded()
            }
        }
    }

    private func agree(on day: Day) async throws {
        guard var profile = space.me.profile else { return }
        profile.together = day
        try await space.save(profile)
    }
}

private struct Tile: View {
    let number: Int?
    let caption: LocalizedStringKey

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let number { Text(number, format: .number).font(.brand(.largeTitle)).foregroundStyle(.ink).lineLimit(1).minimumScaleFactor(0.5) }
            Text(caption).font(number == nil ? .brand(.headline) : .subheadline).foregroundStyle(number == nil ? .ink : .soft)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .carded()
        .accessibilityElement(children: .combine)
    }
}

private struct MissingPartner: View {
    let invite: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Falta la otra mitad").font(.brand(.title3)).foregroundStyle(.ink)
            Text("Pasale un código para que entre. Lo que dibujes antes, lo va a ver al llegar.").foregroundStyle(.soft)
            Button("Crear un código", action: invite).buttonStyle(.sun)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .carded()
    }
}

private struct FirstDrawing: View {
    let draw: () -> Void

    var body: some View {
        Button(action: draw) {
            VStack(spacing: 12) {
                IconImage(.brush)
                Text("Todavía no hay dibujos").font(.brand(.title3))
                Text("Tocá acá y mandá el primero.").font(.subheadline)
            }
            .foregroundStyle(.deep)
            .padding(24)
            .frame(maxWidth: .infinity, minHeight: 260)
            .background(.paper, in: .rect(cornerRadius: 28))
            .overlay { RoundedRectangle(cornerRadius: 28).strokeBorder(.line, style: StrokeStyle(lineWidth: 2, dash: [8, 7])) }
        }
        .buttonStyle(.plain)
    }
}

private struct OfflineNote: View {
    var body: some View {
        Label { Text("Sin conexión. Lo que hagas sale solo cuando vuelva.") } icon: { IconImage(.offline) }
            .font(.subheadline)
            .foregroundStyle(.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .carded(padding: 12)
    }
}
