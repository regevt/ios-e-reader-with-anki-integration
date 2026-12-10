import SwiftUI

struct TransferView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var server: TransferServer?

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                Image(systemName: "wifi")
                    .font(.system(size: 56))
                    .foregroundStyle(.tint)
                    .padding(.top, 32)

                if let server {
                    if let address = server.address, server.isRunning {
                        VStack(spacing: 8) {
                            Text("On a computer on the same Wi-Fi, open:")
                                .foregroundStyle(.secondary)
                            Text(address)
                                .font(.title2.monospaced().weight(.semibold))
                                .textSelection(.enabled)
                            Text("Works in any browser: Linux, Windows, macOS, ChromeOS.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        if let event = server.lastEvent {
                            Label(event, systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                        }
                    } else if let error = server.errorMessage {
                        Text("Couldn't start: \(error)").foregroundStyle(.red)
                    } else {
                        Text("No Wi-Fi connection found. Connect to Wi-Fi and reopen this screen.")
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                Text("Keep this screen open while transferring. The page stops working when you close it.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(24)
            .navigationTitle("Wi-Fi Transfer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
        .onAppear {
            let server = TransferServer(documentsURL: library.documentsURL) { [library] in
                library.scheduleRescan()
            }
            server.start()
            self.server = server
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onDisappear {
            server?.stop()
            UIApplication.shared.isIdleTimerDisabled = false
            Task { await library.scan() }
        }
    }
}
