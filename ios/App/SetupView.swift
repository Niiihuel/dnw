import CoreKit
import SwiftUI
import UIKit
import UserNotifications

/// Fase 0: deja listo el teléfono para recibir avisos y muestra cuánto tardan.
struct SetupView: View {
    let model: SetupModel
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            List {
                Section("Este teléfono") {
                    PermissionRow(model: model)
                    WidgetRow(isReady: model.widgetToken != nil)
                    CodeRow(model: model)
                }
                Section("Avisos de prueba") {
                    PushRows(model: model)
                }
            }
            .navigationTitle(Text(verbatim: "dnw"))
            .refreshable { await model.refresh() }
        }
        .task(id: scenePhase) {
            if scenePhase == .active { await model.refresh() }
        }
    }
}

private struct PermissionRow: View {
    let model: SetupModel
    @Environment(\.openURL) private var openURL

    var body: some View {
        switch model.permission {
        case nil:
            ProgressView()
        case .notDetermined:
            Button("Permitir avisos", systemImage: "bell.badge") {
                Task { await model.askPermission() }
            }
        case .denied:
            Label("Los avisos están desactivados", systemImage: "bell.slash")
            Button("Activarlos en Ajustes") {
                if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
            }
        default:
            DoneLabel("Avisos permitidos")
        }
    }
}

private struct WidgetRow: View {
    let isReady: Bool

    var body: some View {
        if isReady {
            DoneLabel("Widget listo")
        } else {
            Label {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Falta poner el widget")
                    Text("Mantené apretada la pantalla de inicio, tocá Editar y después Agregar widget. Buscá “dnw”.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: "square.dashed")
            }
        }
    }
}

private struct CodeRow: View {
    let model: SetupModel

    var body: some View {
        switch model.registration {
        case .waiting:
            Label {
                Text("Pidiéndole el código a Apple. Hace falta internet.")
            } icon: {
                ProgressView()
            }
        case .failed(let reason):
            Label {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Apple no entregó el código")
                    Text(reason)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: "exclamationmark.triangle")
            }
            Button("Reintentar") { model.register() }
        case .ready(let token):
            // El mismo formato que lee server/src/test-push.ts.
            ShareLink(item: [token, model.widgetToken].compactMap(\.self).joined(separator: ".")) {
                Label("Compartir el código de este teléfono", systemImage: "square.and.arrow.up")
            }
        }
    }
}

private struct PushRows: View {
    let model: SetupModel

    var body: some View {
        if let problem = model.problem {
            Label(problem, systemImage: "exclamationmark.triangle")
        } else if model.pushes.isEmpty {
            ContentUnavailableView(
                "Todavía no llegó ninguno",
                systemImage: "bell",
                description: Text("Cuando el servidor mande uno, acá vas a ver cuánto tardó.")
            )
        } else {
            LabeledContent("Llegaron", value: model.pushes.count, format: .number)
            LabeledContent("En el widget en menos de 5 minutos", value: model.pushes.shownOnTime, format: .number)
            ForEach(model.pushes) { push in
                PushRow(push: push)
            }
        }
    }
}

private struct PushRow: View {
    let push: TestPush

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(push.sentAt, format: .dateTime.weekday(.wide).hour().minute().second())
                .font(.headline)
            Text("Llegó en \(push.arrivalDelay.asDelay())")
            if let delay = push.widgetDelay {
                Text("El widget lo tomó en \(delay.asDelay())")
            } else {
                Text("El widget todavía no lo tomó")
            }
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }
}

private struct DoneLabel: View {
    let title: LocalizedStringKey

    init(_ title: LocalizedStringKey) { self.title = title }

    var body: some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        }
    }
}
