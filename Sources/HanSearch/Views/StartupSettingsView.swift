import SwiftUI

struct StartupSettingsView: View {
    @ObservedObject var service: LoginItemService
    var body: some View {
        Toggle(L.text("登入 Mac 時自動啟動"), isOn: Binding(get: { service.requested }, set: { service.setEnabled($0) }))
            .help(L.text(service.statusText))
            .onAppear { service.refresh() }
        // Only surface status text when the user has something to do.
        if service.status == .requiresApproval || !service.error.isEmpty {
            HStack {
                Label(L.text(service.error.isEmpty ? service.statusText : service.error), systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(.orange)
                Spacer()
                Button(L.text("開啟系統登入項目")) { service.openSystemSettings() }
            }
        }
    }
}
