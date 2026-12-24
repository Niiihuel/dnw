import CoreKit
import DesignKit
import DrawingKit
import PhotosUI
import SwiftUI

struct DrawView: View {
    let easel: Easel
    @State private var isShowingStickers = false
    @State private var isBusy = false
    @State private var problem: String?
    @FocusState private var isWriting: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    private var space: Space { easel.space }
    private var pad: Sketchpad { easel.pad }

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                Button { close() } label: { IconImage(.close) }.buttonStyle(IconButtonStyle()).accessibilityLabel("Cerrar")
                title.font(.brand(.title2)).foregroundStyle(.ink).lineLimit(1).minimumScaleFactor(0.6).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button("Enviar", action: send)
                    .buttonStyle(ChunkyButtonStyle(.coral, isWide: false))
                    .disabled(pad.artwork.isEmpty || isBusy || easel.isTurning)
            }
            if !isWriting { Hint(easel: easel) }
            Board(pad: pad, partner: space.partner?.profile)
                .opacity(easel.isTurning ? 0.4 : 1)
                .overlay { if isBusy { ProgressView().controlSize(.large).tint(.deep) } }
                .frame(maxHeight: .infinity)
            if let problem { Text(problem).font(.footnote).foregroundStyle(.ink) }
            if isShowingStickers { StickerTray(space: space) { add(.sticker($0)) } }
            // Mientras escribe, el teclado se queda con ese lugar.
            if !isWriting { Tools(pad: pad) }
            Extras(pad: pad, isShowingStickers: $isShowingStickers, isWriting: $isWriting, importPhoto: importPhoto)
            ColorRow(colors: Palette.inks, selection: pad.tool == .eraser ? nil : pad.color) { pad.pick(color: $0) }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .background { Color.page.ignoresSafeArea() }
        .animation(.snappy(duration: 0.2), value: isShowingStickers)
        .task(id: pad.revision) {
            guard pad.revision > 0 else { return }
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { easel.saveDraft() }
        }
        .onChange(of: scenePhase) { if scenePhase != .active { easel.saveDraft() } }
        // Al salir de la app la conexión se corta, así del otro lado no parece que sigue acá.
        .task(id: scenePhase == .background) { if scenePhase != .background { await easel.run() } }
        // Mirar cómo dibuja la otra persona no cuenta como usar el teléfono, y la pantalla se apagaría.
        .onAppear { UIApplication.shared.isIdleTimerDisabled = easel.line != nil }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    @ViewBuilder
    private var title: some View {
        switch easel.kind {
        case .own: if let name = space.partner?.profile?.name { Text("Para \(name)") } else { Text("Un dibujo") }
        case .shared: Meeting(space: space, isTogether: easel.line?.state?.partner == true)
        case .left, .right: Text("Tu mitad")
        }
    }

    private func add(_ element: Element) {
        pad.add(element)
        isShowingStickers = false
    }

    private func close() {
        pad.deselect()
        easel.saveDraft()
        dismiss()
    }

    private func send() {
        pad.deselect()
        guard !pad.artwork.isEmpty else { return }
        isBusy = true
        problem = nil
        Task {
            do {
                try await easel.send()
                dismiss()
            } catch {
                problem = String(localized: "No se pudo guardar el dibujo. Fijate si te queda lugar en el teléfono.")
            }
            isBusy = false
        }
    }

    private func importPhoto(_ item: PhotosPickerItem) {
        isBusy = true
        problem = nil
        Task {
            // La primera hace de fondo.
            if let data = try? await item.loadTransferable(type: Data.self), let photo = await load(data, asBackground: pad.artwork.isEmpty) {
                add(.photo(photo))
            } else {
                problem = String(localized: "Esa foto no se pudo abrir. Probá con otra.")
            }
            isBusy = false
        }
    }
}

// Achicarla tarda: afuera del hilo de la pantalla.
@concurrent
private func load(_ data: Data, asBackground: Bool) async -> Photo? {
    Photo(importing: data, asBackground: asBackground)
}

/// Las caras de los dos. Cuando están en la misma hoja, el corazón se une.
private struct Meeting: View {
    let space: Space
    let isTogether: Bool

    var body: some View {
        CoupleView(me: space.me.profile, partner: space.partner?.profile, distance: isTogether ? 0 : 0.85, presence: isTogether ? 1 : 0.5)
            .frame(height: 52)
            .padding(.horizontal, 14)
            .padding(.vertical, 3)
            .background(.night, in: .rect(cornerRadius: 18))
            .animation(.spring(duration: 0.9, bounce: 0.35), value: isTogether)
            .sensoryFeedback(.success, trigger: isTogether) { _, now in now }
            .accessibilityElement()
            .accessibilityLabel("Dibujar juntos")
    }
}

/// Qué está pasando con la otra persona, o qué hay que hacer.
private struct Hint: View {
    let easel: Easel
    /// Al abrir tarda un instante en conectarse: recién después se dice que no hay conexión.
    @State private var isLate = false

    var body: some View {
        if let text {
            text.font(.subheadline).foregroundStyle(.ink).multilineTextAlignment(.center)
                .task(id: easel.line?.state == nil) {
                    isLate = false
                    try? await Task.sleep(for: .seconds(3))
                    if !Task.isCancelled { isLate = true }
                }
        }
    }

    private var text: Text? {
        let name = easel.space.partner?.profile?.name ?? ""
        switch easel.kind {
        case .own: return nil
        case .left: return Text("Dibujá de tu lado. \(name) hace el otro sin ver el tuyo.")
        case .right: return Text("\(name) ya hizo su lado. Al enviar, se ven los dos.")
        case .shared:
            if easel.wasJustSent { return Text("\(name) la mandó al álbum. Esta es una hoja nueva.") }
            return switch easel.line?.state?.partner {
            case true?: Text("\(name) está acá.")
            case false?: Text("Esperando a \(name). Le mandamos un aviso.")
            case nil: isLate ? Text("Sin conexión. Lo que dibujes se junta cuando vuelva.") : Text("Conectando…")
            }
        }
    }
}

/// El papel, con lo dibujado y el marco de lo que está elegido.
private struct Board: View {
    let pad: Sketchpad
    let partner: Profile?

    var body: some View {
        ZStack {
            Color.paper
            if pad.artwork.isEmpty, !pad.isDrawing, pad.partnerStroke == nil {
                HStack(spacing: 0) {
                    if pad.half == .right { Color.clear }
                    Text("Dibujá acá").font(.brand(.title3)).foregroundStyle(.deep.opacity(0.35)).frame(maxWidth: .infinity)
                    if pad.half == .left { Color.clear }
                }
            }
            SketchCanvas(pad: pad)
                .accessibilityLabel("Lienzo para dibujar")
                .accessibilityAddTraits(.allowsDirectInteraction)
            if let half = pad.half {
                HStack(spacing: 0) {
                    if half == .left { Color.clear }
                    Curtain(half == .left ? .right : .left, author: partner, isMe: false)
                    if half == .right { Color.clear }
                }
                .allowsHitTesting(false)
            }
        }
        .clipShape(.rect(cornerRadius: 28))
        .overlay { RoundedRectangle(cornerRadius: 28).strokeBorder(.line, lineWidth: 2).allowsHitTesting(false) }
        .overlay { if let frame = pad.frame { SelectionFrame(pad: pad, placement: frame.placement, width: frame.width, height: frame.height) } }
        .aspectRatio(1, contentMode: .fit)
    }
}

private struct SelectionFrame: View {
    let pad: Sketchpad
    let placement: Placement
    let width, height: Double
    /// Dónde estaba el dedo que agranda.
    @State private var last: CGPoint?

    var body: some View {
        GeometryReader { proxy in
            let side = proxy.size.width
            let center = CGPoint(x: placement.x * side, y: placement.y * side)
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(.coral, style: StrokeStyle(lineWidth: 2.5, dash: [8, 6]))
                .frame(width: width * side, height: height * side)
                .rotationEffect(.radians(placement.angle))
                .position(center)
                .frame(width: side, height: side)
                .clipShape(.rect(cornerRadius: 28))
                .allowsHitTesting(false)
            Button { pad.removeSelection() } label: { Knob(.close) }
                .accessibilityLabel("Quitar")
                .position(corner(-1, side: side))
            Knob(.resize)
                .rotationEffect(.radians(placement.angle))
                .accessibilityElement()
                .accessibilityLabel("Tamaño")
                .accessibilityAdjustableAction { pad.transform(scale: $0 == .increment ? 1.15 : 1 / 1.15) }
                .position(corner(1, side: side))
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .named("board"))
                        .onChanged { stretch(to: $0.location, around: center) }
                        .onEnded { _ in last = nil }
                )
        }
        .coordinateSpace(.named("board"))
    }

    /// Una esquina del marco, sin que se vaya del papel.
    private func corner(_ sign: Double, side: CGFloat) -> CGPoint {
        let (dx, dy) = (sign * width / 2, sign * height / 2)
        let (cosine, sine) = (cos(placement.angle), sin(placement.angle))
        let x = placement.x + dx * cosine - dy * sine
        let y = placement.y + dx * sine + dy * cosine
        return CGPoint(x: CGFloat(min(max(x, 0), 1)) * side, y: CGFloat(min(max(y, 0), 1)) * side)
    }

    private func stretch(to point: CGPoint, around center: CGPoint) {
        if let last { pad.transform(from: [center, last], to: [center, point]) } else { pad.beginMoving() }
        last = point
    }
}

private struct Knob: View {
    private let icon: Icon

    init(_ icon: Icon) { self.icon = icon }

    var body: some View {
        IconImage(icon)
            .scaleEffect(0.75)
            .foregroundStyle(.white)
            .frame(width: 38, height: 38)
            .background(.deep, in: .circle)
            .overlay { Circle().strokeBorder(.white, lineWidth: 3).padding(-3) }
            .frame(width: 48, height: 48)
            .contentShape(.circle)
    }
}

private struct Tools: View {
    let pad: Sketchpad

    var body: some View {
        HStack {
            tool(.move, "Mover", .move)
            Spacer(minLength: 0)
            tool(.marker, "Marcador", .brush)
            Spacer(minLength: 0)
            tool(.pencil, "Lápiz", .pencil)
            Spacer(minLength: 0)
            tool(.highlighter, "Resaltador", .highlighter)
            Spacer(minLength: 0)
            tool(.eraser, "Goma", .eraser)
            Spacer(minLength: 0)
            Menu {
                Button("Borrar todo", role: .destructive) { pad.clear() }.disabled(pad.artwork.isEmpty)
            } label: {
                IconImage(.undo)
            } primaryAction: {
                pad.undo()
            }
            .menuStyle(.button)
            .buttonStyle(IconButtonStyle())
            .accessibilityLabel("Deshacer")
            .disabled(!pad.canUndo && pad.artwork.isEmpty)
        }
    }

    private func tool(_ tool: Sketchpad.Tool, _ name: LocalizedStringKey, _ icon: Icon) -> some View {
        Button { pad.pick(tool) } label: { IconImage(icon) }
            .buttonStyle(IconButtonStyle(isOn: pad.tool == tool))
            .accessibilityLabel(name)
            .accessibilityAddTraits(pad.tool == tool ? .isSelected : [])
    }
}

/// Fotos, textos, stickers y el grosor. Con un texto elegido, el lugar es para escribir.
private struct Extras: View {
    @Bindable var pad: Sketchpad
    @Binding var isShowingStickers: Bool
    @FocusState<Bool>.Binding var isWriting: Bool
    let importPhoto: (PhotosPickerItem) -> Void
    @State private var isPickingPhoto = false
    @State private var photo: PhotosPickerItem?

    var body: some View {
        HStack(spacing: 8) {
            if pad.caption != nil {
                TextField("Escribí algo", text: Binding(get: { pad.caption ?? "" }, set: { pad.caption = $0 }))
                    .font(.brand(.headline))
                    .focused($isWriting)
                    .submitLabel(.done)
                    .onSubmit { pad.deselect() }
                    .fieldLook()
                    .accessibilityIdentifier("texto")
                Button { pad.deselect() } label: { IconImage(.check) }.buttonStyle(IconButtonStyle(isOn: true)).accessibilityLabel("Listo")
            } else {
                Button { isPickingPhoto = true } label: { IconImage(.photo) }.accessibilityLabel("Agregar una foto")
                Button {
                    pad.add(.text(Caption("", color: pad.color, placement: Placement(size: 0.15))))
                    isWriting = true
                } label: {
                    IconImage(.text)
                }
                .accessibilityLabel("Agregar un texto")
                Button { isShowingStickers.toggle() } label: { IconImage(.sticker) }
                    .buttonStyle(IconButtonStyle(isOn: isShowingStickers))
                    .accessibilityLabel("Agregar un sticker")
                Circle().fill(.soft).frame(width: 5).accessibilityHidden(true)
                Slider(value: $pad.thickness, in: 1...12) { Text("Grosor") }.tint(.coral)
                Circle().fill(.soft).frame(width: 14).accessibilityHidden(true)
            }
        }
        .buttonStyle(IconButtonStyle())
        .photosPicker(isPresented: $isPickingPhoto, selection: $photo, matching: .images)
        .onChange(of: photo) {
            guard let photo else { return }
            self.photo = nil
            importPhoto(photo)
        }
    }
}

/// Los de la app, las caras de los dos, y los últimos dibujos.
private struct StickerTray: View {
    let space: Space
    let pick: (Sticker) -> Void
    @State private var own: [Sticker] = []

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                ForEach(Array((Sticker.builtIn + own).enumerated()), id: \.offset) { index, sticker in
                    Button { pick(Sticker(sticker.strokes, placement: Placement(size: 0.42))) } label: { StickerImage(sticker: sticker) }
                        .accessibilityLabel("Sticker \(index + 1)")
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
        }
        .scrollIndicators(.hidden)
        .padding(.horizontal, -16)
        .task {
            let faces = [space.me, space.partner].compactMap { $0?.profile?.face }
            own = faces.compactMap { try? Artwork(data: $0) }.compactMap { Sticker(tracing: $0) }
            for drawing in space.drawings.prefix(6) {
                // Sin conexión aparecen solo los que ya estaban en el teléfono.
                guard let data = try? await space.document(of: drawing), let artwork = try? Artwork(data: data) else { continue }
                // Una mitad que falta contestar no se espía.
                guard !artwork.isWaiting, let sticker = Sticker(tracing: artwork) else { continue }
                own.append(sticker)
            }
        }
    }
}

private struct StickerImage: View {
    let sticker: Sticker

    var body: some View {
        ZStack {
            if let image = Painter.image(of: Artwork([.sticker(Sticker(sticker.strokes, placement: Placement(size: 1)))]), pixels: 180) {
                Image(decorative: image, scale: 1).resizable()
            }
        }
        .frame(width: 60, height: 60)
        .padding(4)
        .background(.paper, in: .rect(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(.line, lineWidth: 2) }
    }
}
