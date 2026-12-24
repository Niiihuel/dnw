import CoreKit
import DesignKit
import DrawingKit
import SwiftUI

struct HomeView: View {
    enum Section { case feed, us }

    let session: Session
    let space: Space
    @State private var section = Section.feed
    /// El dibujo que se está haciendo.
    @State private var pad: Sketchpad?

    var body: some View {
        Group {
            switch section {
            case .feed: FeedView(session: session, space: space, draw: draw)
            case .us: UsView(session: session, space: space)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { BottomBar(section: $section, draw: draw) }
        .background { Color.page.ignoresSafeArea() }
        .fullScreenCover(item: $pad) { DrawView(space: space, pad: $0) }
        .onChange(of: session.shown) { if session.shown != nil { section = .feed } }
    }

    private func draw() {
        // Sigue el que quedó a medio hacer.
        pad = Sketchpad(space.draft.flatMap { try? Artwork(data: $0) } ?? Artwork())
    }
}

private struct BottomBar: View {
    @Binding var section: HomeView.Section
    let draw: () -> Void

    var body: some View {
        HStack {
            tab(.feed, "Inicio", .home)
            Button(action: draw) { Label { Text("Dibujar") } icon: { IconImage(.brush) } }
                .buttonStyle(ChunkyButtonStyle(.coral, isWide: false))
                .offset(y: -12)
            tab(.us, "Nosotros", .couple)
        }
        .padding(.horizontal, 18)
        .padding(.top, 6)
        .background(alignment: .top) {
            Color.page.ignoresSafeArea()
            Color.line.frame(height: 2)
        }
        // Tres botones en una fila: la letra más grande no entra, y con dos toques se lee en grande.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private func tab(_ target: HomeView.Section, _ title: LocalizedStringKey, _ icon: Icon) -> some View {
        Button { section = target } label: {
            VStack(spacing: 2) {
                IconImage(icon)
                Text(title).font(.brand(.footnote, weight: .bold)).lineLimit(1)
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
    let draw: () -> Void
    /// `nil` es el último.
    @State private var selected: UUID?
    @State private var isInviting = false
    @State private var isShowingAlbum = false

    private var drawing: Drawing? { space.drawings.first { $0.id == selected } ?? space.drawings.first }

    var body: some View {
        GeometryReader { proxy in
            ScrollViewReader { scroller in
                ScrollView {
                    VStack(spacing: 18) {
                        header(topInset: proxy.safeAreaInsets.top).id("top")
                        VStack(spacing: 18) {
                            if space.connection == .offline { OfflineNote() }
                            if space.partner == nil { MissingPartner { isInviting = true } }
                            if let drawing { DrawingCard(space: space, drawing: drawing).id(drawing.id) } else { FirstDrawing(draw: draw) }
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
        .sheet(isPresented: $isShowingAlbum) { AlbumView(space: space) }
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
                date: timeline.date, distance: 0.8, presence: partner == nil ? 0.35 : 1, topInset: topInset
            )
        }
    }
}

/// Un dibujo grande, con quién lo hizo, para repetirlo y para decir que gustó.
struct DrawingCard: View {
    let space: Space
    let drawing: Drawing
    @State private var artwork: Artwork?
    @State private var take = 0
    @State private var isLoading = false
    @State private var problem: String?

    private var isMine: Bool { drawing.author == space.me.id }
    private var author: Profile? { (isMine ? space.me : space.partner)?.profile }

    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                Color.paper
                if let artwork { ReplayView(artwork).id(take) } else { DrawingImage(space: space, drawing: drawing) }
            }
            .aspectRatio(1, contentMode: .fit)
            .clipShape(.rect(cornerRadius: 28))
            .overlay { RoundedRectangle(cornerRadius: 28).strokeBorder(.line, lineWidth: 2) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Dibujo de \(isMine ? String(localized: "vos") : author?.name ?? "")"))
            .accessibilityAddTraits(.isImage)
            HStack(spacing: 10) {
                FaceView(author, isMe: isMine).frame(width: 44)
                VStack(alignment: .leading, spacing: 1) {
                    if isMine { Text("Vos").font(.brand(.headline)) } else { Text(verbatim: author?.name ?? "").font(.brand(.headline)) }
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
                Button(action: replay) {
                    if isLoading { ProgressView() } else { Label { Text("Ver cómo se dibujó") } icon: { IconImage(.replay) } }
                }
                .buttonStyle(IconButtonStyle())
                .disabled(isLoading)
                love
            }
            if let problem { Text(problem).font(.footnote).foregroundStyle(.soft).frame(maxWidth: .infinity, alignment: .leading) }
        }
    }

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
                Label { Text("Me gusta") } icon: { IconImage(drawing.loved ? .heartFill : .heart) }
            }
            .buttonStyle(IconButtonStyle(isOn: drawing.loved, tint: .coral))
            .accessibilityAddTraits(drawing.loved ? .isSelected : [])
            .sensoryFeedback(.success, trigger: drawing.loved) { _, now in now }
        }
    }

    private func replay() {
        problem = nil
        guard artwork == nil else { return take += 1 }
        isLoading = true
        Task {
            do { artwork = try Artwork(data: await space.document(of: drawing)) } catch { problem = explanation(of: error) }
            isLoading = false
        }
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
                Button { attempt += 1 } label: { Label { Text("Bajar de nuevo") } icon: { IconImage(.offline) } }
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.deep.opacity(0.5))
            }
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
                    .buttonStyle(.plainChunky)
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
            .frame(maxWidth: .infinity)
            .aspectRatio(1.3, contentMode: .fit)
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
