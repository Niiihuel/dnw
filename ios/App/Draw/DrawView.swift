import CoreKit
import DesignKit
import DrawingKit
import PhotosUI
import SwiftUI

struct DrawView: View {
    let space: Space
    let pad: Sketchpad
    @State private var isShowingStickers = false
    @State private var isBusy = false
    @State private var problem: String?
    @FocusState private var isWriting: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                Button { close() } label: { Label { Text("Cerrar") } icon: { IconImage(.close) } }.buttonStyle(IconButtonStyle())
                Group {
                    if let name = space.partner?.profile?.name { Text("Para \(name)") } else { Text("Un dibujo") }
                }
                .font(.brand(.title2)).foregroundStyle(.ink).lineLimit(1).minimumScaleFactor(0.6).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button("Enviar", action: send)
                    .buttonStyle(ChunkyButtonStyle(.coral, isWide: false))
                    .disabled(pad.artwork.isEmpty || isBusy)
            }
            Board(pad: pad)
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
            if !Task.isCancelled { saveDraft() }
        }
        .onChange(of: scenePhase) { if scenePhase != .active { saveDraft() } }
    }

    private func add(_ element: Element) {
        pad.add(element)
        isShowingStickers = false
    }

    private func saveDraft() {
        space.draft = pad.artwork.isEmpty ? nil : try? pad.artwork.data()
    }

    private func close() {
        pad.deselect()
        saveDraft()
        dismiss()
    }

    private func send() {
        pad.deselect()
        guard !pad.artwork.isEmpty else { return }
        isBusy = true
        problem = nil
        Task {
            do {
                let (document, preview) = try await package(pad.artwork)
                try space.send(document: document, preview: preview)
                space.draft = nil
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

// Pintar y comprimir tarda: afuera del hilo de la pantalla.
@concurrent
private func package(_ artwork: Artwork) async throws -> (document: Data, preview: Data) {
    guard let preview = Painter.preview(of: artwork) else { throw CocoaError(.fileWriteUnknown) }
    return (try artwork.data(), preview)
}

@concurrent
private func load(_ data: Data, asBackground: Bool) async -> Photo? {
    Photo(importing: data, asBackground: asBackground)
}

/// El papel, con lo dibujado y el marco de lo que está elegido.
private struct Board: View {
    let pad: Sketchpad

    var body: some View {
        ZStack {
            Color.paper
            if pad.artwork.isEmpty, !pad.isDrawing {
                Text("Dibujá acá").font(.brand(.title3)).foregroundStyle(.deep.opacity(0.35))
            }
            SketchCanvas(pad: pad)
                .accessibilityLabel("Lienzo para dibujar")
                .accessibilityAddTraits(.allowsDirectInteraction)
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
        let (x, y) = (sign * width / 2, sign * height / 2)
        let (cosine, sine) = (cos(placement.angle), sin(placement.angle))
        return CGPoint(
            x: min(max(placement.x + x * cosine - y * sine, 0), 1) * side,
            y: min(max(placement.y + x * sine + y * cosine, 0), 1) * side
        )
    }

    private func stretch(to point: CGPoint, around center: CGPoint) {
        guard let last else {
            last = point
            return pad.beginMoving()
        }
        let before = CGVector(dx: last.x - center.x, dy: last.y - center.y)
        let now = CGVector(dx: point.x - center.x, dy: point.y - center.y)
        pad.transform(scale: hypot(now.dx, now.dy) / max(hypot(before.dx, before.dy), 1), angle: atan2(now.dy, now.dx) - atan2(before.dy, before.dx))
        self.last = point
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
                Label { Text("Deshacer") } icon: { IconImage(.undo) }
            } primaryAction: {
                pad.undo()
            }
            .menuStyle(.button)
            .buttonStyle(IconButtonStyle())
            .disabled(!pad.canUndo && pad.artwork.isEmpty)
        }
    }

    private func tool(_ tool: Sketchpad.Tool, _ name: LocalizedStringKey, _ icon: Icon) -> some View {
        Button { pad.pick(tool) } label: { Label { Text(name) } icon: { IconImage(icon) } }
            .buttonStyle(IconButtonStyle(isOn: pad.tool == tool))
            .accessibilityAddTraits(pad.tool == tool ? .isSelected : [])
    }
}

/// Fotos, textos, stickers y el grosor. Con un texto elegido, el lugar es para escribir.
private struct Extras: View {
    @Bindable var pad: Sketchpad
    @Binding var isShowingStickers: Bool
    @FocusState.Binding var isWriting: Bool
    let importPhoto: (PhotosPickerItem) -> Void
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
                Button { pad.deselect() } label: { Label { Text("Listo") } icon: { IconImage(.check) } }.buttonStyle(IconButtonStyle(isOn: true))
            } else {
                PhotosPicker(selection: $photo, matching: .images) { Label { Text("Agregar una foto") } icon: { IconImage(.photo) } }
                Button {
                    pad.add(.text(Caption("", color: pad.color, placement: Placement(size: 0.15))))
                    isWriting = true
                } label: {
                    Label { Text("Agregar un texto") } icon: { IconImage(.text) }
                }
                Button { isShowingStickers.toggle() } label: { Label { Text("Agregar un sticker") } icon: { IconImage(.sticker) } }
                    .buttonStyle(IconButtonStyle(isOn: isShowingStickers))
                Circle().fill(.soft).frame(width: 5).accessibilityHidden(true)
                Slider(value: $pad.thickness, in: 1...12) { Text("Grosor") }.tint(.coral)
                Circle().fill(.soft).frame(width: 14).accessibilityHidden(true)
            }
        }
        .buttonStyle(IconButtonStyle())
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
            own = faces.compactMap { try? Artwork(data: $0) }.compactMap(Sticker.init(from:))
            for drawing in space.drawings.prefix(6) {
                // Sin conexión aparecen solo los que ya estaban en el teléfono.
                guard let data = try? await space.document(of: drawing), let sticker = (try? Artwork(data: data)).flatMap(Sticker.init(from:)) else { continue }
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
