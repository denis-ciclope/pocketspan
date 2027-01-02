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
                    Text("Send clipboard to phone").frame(maxWidth: .infinity)
                }
                .controlSize(.large).buttonStyle(.borderedProminent).disabled(!model.canSend)
            }
            if !model.note.isEmpty { Text(model.note).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            Divider()
            ForEach(model.modules) { m in
                Toggle(isOn: Binding(get: { m.enabled }, set: { model.setModule(m.id, $0) })) {
                    Text(m.title)
                    if let h = m.hint { Text(h) }
                }
                .toggleStyle(.switch).controlSize(.small)
            }
            Divider()
            Toggle(isOn: Binding(get: { model.opensAtLogin }, set: { model.setOpensAtLogin($0) })) {
                Text("Open at login")
                if let h = model.loginHint { Text(h) }
            }
            .toggleStyle(.switch).controlSize(.small)
            Divider()
            HStack {
                if model.offer == nil {
                    Button(model.pairedName == nil ? "Connect a phone…" : "Another phone…") { model.pair() }
                    if model.pairedName != nil { Button("Forget") { model.forget() } }
                } else {
                    Button("Cancel") { model.cancelPairing() }
                }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
            .controlSize(.small)
        }
        .padding(14)
        .frame(width: 300)
        .onAppear { model.refreshLogin() }
    }

    private var status: LocalizedStringKey {
        if let n = model.phone { return "Connected: \(n)" }
        if let n = model.pairedName { return "No connection to \(n)" }
        return "No phone is paired"
    }
}
