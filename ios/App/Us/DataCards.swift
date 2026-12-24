import CoreKit
import DesignKit
import SwiftUI

/// Qué se ve sin abrir la app, y con qué se abre.
struct PrivacyCard: View {
    let lock: Lock
    @AppStorage(Privacy.hidesContentKey, store: Privacy.store) private var hidesContent = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Privacidad").font(.brand(.headline)).foregroundStyle(.ink)
            Toggle(isOn: Binding { lock.isOn } set: { isOn in
                if isOn { Task { await lock.turnOn() } } else { lock.turnOff() }
            }) { label("Abrir con Face ID", "O con el código de tu iPhone.") }
            if let problem = lock.problem { Text(problem).font(.footnote).foregroundStyle(.soft) }
            Toggle(isOn: $hidesContent) { label("Avisos discretos", "Llegan sin nombre ni dibujo.") }
        }
        .tint(.coral)
        .carded()
    }

    private func label(_ title: LocalizedStringKey, _ detail: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).foregroundStyle(.ink)
            Text(detail).font(.footnote).foregroundStyle(.soft)
        }
    }
}

/// Todo en un archivo, para guardarlo afuera de la app.
struct ExportCard: View {
    let space: Space
    /// Cuánto va, de 0 a 1.
    @State private var progress: Double?
    @State private var file: URL?
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Una copia de todo").font(.brand(.headline)).foregroundStyle(.ink)
            Text("Los dibujos y los datos de los dos en un archivo. Afuera de la app ya no va cifrado: guardalo en un lugar seguro.").foregroundStyle(.soft)
            if let progress {
                ProgressView(value: progress) { Text("Preparando la copia…").foregroundStyle(.soft) }.tint(.coral)
            } else if let file {
                ShareLink(item: file) { Text("Guardar la copia") }.buttonStyle(.plainChunky)
            } else {
                Button("Preparar la copia", action: prepare).buttonStyle(.plainChunky)
            }
            if let problem { Text(problem).font(.footnote).foregroundStyle(.soft) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .carded()
    }

    private func prepare() {
        progress = 0
        problem = nil
        Task {
            do { file = try await copy() } catch { problem = explanation(of: error) }
            progress = nil
        }
    }

    private func copy() async throws -> URL {
        let folder = URL.temporaryDirectory.appending(path: "export", directoryHint: .isDirectory)
        // La de la vez anterior.
        try? FileManager.default.removeItem(at: folder)
        let content = folder.appending(path: "dnw", directoryHint: .isDirectory)
        try await space.export(to: content) { progress = $0 }
        let day = Date.now.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
        let file = folder.appending(path: "dnw \(day).zip")
        try await zip(content, to: file)
        try FileManager.default.removeItem(at: content)
        return file
    }
}

/// iOS comprime una carpeta cuando se la pide «para subir». Ese archivo desaparece al terminar: hay que moverlo ahí mismo.
@concurrent
private func zip(_ folder: URL, to file: URL) async throws {
    var failure: NSError?
    var move = Result<Void, any Error>.success(())
    NSFileCoordinator().coordinate(readingItemAt: folder, options: .forUploading, error: &failure) { zipped in
        move = Result { try FileManager.default.moveItem(at: zipped, to: file) }
    }
    if let failure { throw failure }
    try move.get()
}

struct DeleteCard: View {
    let session: Session
    @State private var isAsking = false
    @State private var isBusy = false
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Borrar mi cuenta").font(.brand(.headline)).foregroundStyle(.ink)
            Text("Se borran tu perfil y tus dibujos, también del otro teléfono. Lo que hizo la otra persona queda.").foregroundStyle(.soft)
            Button("Borrar todo lo mío", role: .destructive) { isAsking = true }.buttonStyle(.plainChunky).disabled(isBusy)
            if let problem { Text(problem).font(.footnote).foregroundStyle(.soft) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .carded()
        .confirmationDialog("¿Borrar tu cuenta?", isPresented: $isAsking, titleVisibility: .visible) {
            Button("Borrar para siempre", role: .destructive, action: delete)
        } message: {
            Text("No se puede deshacer. Si querés quedarte con algo, prepará antes una copia.")
        }
    }

    private func delete() {
        isBusy = true
        problem = nil
        Task {
            do { try await session.deleteAccount() } catch { problem = explanation(of: error) }
            isBusy = false
        }
    }
}
