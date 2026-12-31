import SwiftUI

struct PanelView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Circle().fill(model.phone == nil ? .secondary : Color.green).frame(width: 9, height: 9)
                Text(status).font(.headline)
            }
            if let p = model.problem {
                Text(p).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            if let offer = model.offer {
                PairingView(offer: offer)
            } else {
                Button { model.sendClipboard() } label: {
                    Text("Отправить буфер на телефон").frame(maxWidth: .infinity)
                }
                .controlSize(.large).buttonStyle(.borderedProminent).disabled(model.phone == nil)
            }
            if !model.note.isEmpty { Text(model.note).font(.callout).foregroundStyle(.secondary) }
            Divider()
            HStack {
                if model.offer == nil {
                    Button(model.pairedName == nil ? "Подключить телефон…" : "Другой телефон…") { model.pair() }
                    if model.pairedName != nil { Button("Забыть") { model.forget() } }
                } else {
                    Button("Отмена") { model.cancelPairing() }
                }
                Spacer()
                Button("Выйти") { NSApp.terminate(nil) }
            }
            .controlSize(.small)
        }
        .padding(14)
        .frame(width: 300)
    }

    private var status: String {
        if let n = model.phone { return "Подключено: \(n)" }
        if let n = model.pairedName { return "Нет связи с \(n)" }
        return "Телефон не сопряжён"
    }
}
