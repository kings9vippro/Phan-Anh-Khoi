import SwiftUI

struct ProfileView: View {
    @EnvironmentObject private var player: PlayerStore
    @AppStorage("appearance") private var appearance = "system"
    private var version: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
        return "\(version) (\(build))"
    }
    var body: some View {
        List {
            Section {
                VStack(spacing: 14) {
                    SoundMark(size: 84)
                    Text("app.name")
                        .font(.title2.weight(.semibold))
                        .accessibilityIdentifier("profile.title")
                    Text("profile.subtitle").font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 22)
                .listRowBackground(Color.clear)
            }
            Section("settings.appearance") {
                Picker("settings.theme", selection: $appearance) {
                    Text("settings.system").tag("system")
                    Text("settings.light").tag("light")
                    Text("settings.dark").tag("dark")
                }
                .frame(minHeight: 44)
                .pickerStyle(.menu)
                .accessibilityIdentifier("settings.theme")
                Text("settings.accessibilityHint").font(.caption).foregroundStyle(.secondary)
            }
            Section("settings.storage") {
                LabeledContent("settings.imported", value: ByteCountFormatter.string(fromByteCount: player.storedBytes, countStyle: .file))
                LabeledContent("settings.limit", value: ByteCountFormatter.string(fromByteCount: player.storageLimitBytes, countStyle: .file))
                Text("settings.storageHint").font(.caption).foregroundStyle(.secondary)
            }
            Section("settings.about") {
                LabeledContent("settings.version", value: version).accessibilityIdentifier("settings.version")
                NavigationLink {
                    AcknowledgmentsView()
                } label: {
                    Label("settings.acknowledgments", systemImage: "doc.text").frame(minHeight: 44)
                }
                .accessibilityIdentifier("settings.acknowledgments")
                Text("settings.offline").font(.caption).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("tab.profile")
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
    }
}

private struct AcknowledgmentsView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("app.name").font(.title2.weight(.semibold))
                Text("legal.original")
                Text("legal.license").accessibilityIdentifier("legal.notice")
                NavigationLink {
                    FullLicenseView()
                } label: {
                    Label("legal.fullLicense", systemImage: "doc.plaintext").frame(minHeight: 44)
                }
                .accessibilityIdentifier("legal.fullLicense")
                if let source = URL(string: "https://github.com/kings9vippro/Phan-Anh-Khoi") {
                    Link(destination: source) {
                        Label("legal.source", systemImage: "arrow.up.right.square").frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("legal.source")
                }
                Text("legal.system")
                Text("legal.files")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(24)
            .textSelection(.enabled)
        }
        .navigationTitle("settings.acknowledgments")
        .navigationBarTitleDisplayMode(.inline)
    }
}


private struct FullLicenseView: View {
    @State private var license = ""
    @State private var loading = true
    @State private var failed = false
    var body: some View {
        Group {
            if loading {
                ProgressView().accessibilityLabel(Text("legal.loading"))
            } else if failed {
                ContentUnavailableView("legal.unavailable", systemImage: "doc.text", description: Text("legal.sourceHint"))
            } else {
                ScrollView {
                    Text(verbatim: license)
                        .font(.footnote)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(20)
                        .textSelection(.enabled)
                }
            }
        }
        .navigationTitle("legal.fullLicense")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard let url = Bundle.main.url(forResource: "License", withExtension: "txt") else {
                failed = true; loading = false; return
            }
            do {
                license = try await Task.detached(priority: .utility) {
                    try String(contentsOf: url, encoding: .utf8)
                }.value
            } catch { failed = true }
            loading = false
        }
    }
}
