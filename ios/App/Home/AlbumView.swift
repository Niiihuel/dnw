import CoreKit
import DesignKit
import SwiftUI

/// Los últimos, para volver a mirarlos en el inicio.
struct AlbumStrip: View {
    let space: Space
    let selected: UUID?
    let pick: (UUID) -> Void
    let open: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Nuestro álbum").font(.brand(.title2)).foregroundStyle(.ink).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Ver todo", action: open).font(.brand(.headline)).foregroundStyle(.ink).underline().frame(minHeight: 44)
            }
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(space.drawings.prefix(20)) { drawing in
                        Button { pick(drawing.id) } label: { Thumbnail(space: space, drawing: drawing, isSelected: drawing.id == selected).frame(width: 112) }
                    }
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 18)
            }
            .scrollIndicators(.hidden)
            .padding(.horizontal, -18)
        }
    }
}

/// Todos los dibujos. Al tocar uno, se abre grande.
struct AlbumView: View {
    let space: Space
    let draw: (Easel.Kind) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 12)], spacing: 14) {
                    ForEach(space.drawings) { drawing in
                        NavigationLink(value: drawing.id) { Thumbnail(space: space, drawing: drawing, isSelected: false) }
                    }
                }
                .buttonStyle(.plain)
                .padding(18)
            }
            .background { Color.page.ignoresSafeArea() }
            .navigationTitle("Nuestro álbum")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Cerrar") { dismiss() } }
            .navigationDestination(for: UUID.self) { id in
                if let drawing = space.drawings.first(where: { $0.id == id }) {
                    ScrollView { DrawingCard(space: space, drawing: drawing, draw: draw).padding(18) }
                        .background { Color.page.ignoresSafeArea() }
                }
            }
        }
    }
}

private struct Thumbnail: View {
    let space: Space
    let drawing: Drawing
    let isSelected: Bool

    var body: some View {
        let isMine = drawing.author == space.me.id
        VStack(alignment: .leading, spacing: 6) {
            DrawingImage(space: space, drawing: drawing)
                .aspectRatio(1, contentMode: .fit)
                .clipShape(.rect(cornerRadius: 20))
                .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(isSelected ? .coral : .line, lineWidth: isSelected ? 3 : 2) }
                .overlay(alignment: .bottomTrailing) {
                    if drawing.loved { IconImage(.heartFill).scaleEffect(0.7).foregroundStyle(.coral).padding(4) }
                }
            HStack(spacing: 5) {
                FaceView((isMine ? space.me : space.partner)?.profile, isMe: isMine).frame(width: 20)
                if drawing.isPending { IconImage(.pending).scaleEffect(0.7) } else { Text(drawing.sentAt, format: .dateTime.day().month(.abbreviated)) }
            }
            .font(.footnote)
            .foregroundStyle(.soft)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isMine
            ? Text("Tuyo, \(drawing.sentAt, format: .dateTime.day().month(.wide))")
            : Text("De \(space.partner?.profile?.name ?? ""), \(drawing.sentAt, format: .dateTime.day().month(.wide))"))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
