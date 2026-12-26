import SwiftUI

private struct ThirdPartyNotice: Identifiable {
    let id: String
    let title: String
    let usage: String
    let version: String
    let licenseName: String
    let resourceName: String

    static let included = [
        ThirdPartyNotice(
            id: "fast-font",
            title: "Fast-Font — Fast Serif",
            usage: "Optional reading font asset",
            version: "Source snapshot aeae0775d9251365eae3b133cbf26ce0366f6108",
            licenseName: "MIT License",
            resourceName: "Fast-Font-MIT"
        ),
        ThirdPartyNotice(
            id: "jellyfin-sdk",
            title: "Jellyfin Swift SDK",
            usage: "Server API client",
            version: "Revision 185ef233c05bd889dbb9d9fa49ceb34b1dd16b43 (2.0.0)",
            licenseName: "Mozilla Public License 2.0",
            resourceName: "Jellyfin-Swift-SDK-MPL-2.0"
        ),
        ThirdPartyNotice(
            id: "localmusic",
            title: "LocalMusic",
            usage: "Selective adaptation of its AVFoundation metadata reader",
            version: "Source snapshot d6717dc7fa5ad86eb12fbfdac6b216aecb40c87d",
            licenseName: "Mozilla Public License 2.0",
            resourceName: "Jellyfin-Swift-SDK-MPL-2.0"
        ),
        ThirdPartyNotice(
            id: "readium",
            title: "Readium Swift Toolkit",
            usage: "EPUB and comic publication parsing and navigation",
            version: "Revision e20d5cfc847c2cfa02aaf7be409848b504bd46ca",
            licenseName: "BSD 3-Clause License",
            resourceName: "Readium-BSD-3-Clause"
        ),
        ThirdPartyNotice(
            id: "unrarkit",
            title: "UnrarKit",
            usage: "Read-only CBR/RAR comic extraction",
            version: "Revision 20b280e062395b559097e734d3af3500e5b78da9 (2.11)",
            licenseName: "BSD 2-Clause License",
            resourceName: "UnrarKit-BSD-2-Clause"
        ),
        ThirdPartyNotice(
            id: "unrar",
            title: "UnRAR source license",
            usage: "RAR archive extraction terms bundled by UnrarKit",
            version: "Bundled with UnrarKit revision 20b280e062395b559097e734d3af3500e5b78da9",
            licenseName: "UnRAR License",
            resourceName: "UnRAR-Extraction-License"
        )
    ]
}

struct ThirdPartyNoticesView: View {
    var body: some View {
        List(ThirdPartyNotice.included) { notice in
            NavigationLink {
                ThirdPartyLicenseDetailView(notice: notice)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(notice.title).font(.headline)
                    Text(notice.usage).font(.subheadline).foregroundStyle(.secondary)
                    Text(notice.licenseName).font(.caption).foregroundStyle(.secondary)
                }
                .padding(.vertical, 3)
            }
        }
        .scrollContentBackground(.hidden)
        .background(MediaPalette.background)
        .navigationTitle("Open-source notices")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct ThirdPartyLicenseDetailView: View {
    let notice: ThirdPartyNotice

    private var licenseText: String {
        guard let url = Bundle.main.url(forResource: notice.resourceName, withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return "The bundled license text could not be loaded. Please check the app's included third-party notices."
        }
        return text
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(notice.title).font(.title2.bold())
                Text(notice.usage).font(.subheadline).foregroundStyle(.secondary)
                Text(notice.version).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                Text(notice.licenseName).font(.headline)
                Text(licenseText)
                    .font(.system(.footnote, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(20)
        }
        .background(MediaPalette.background)
        .navigationTitle("License")
        .navigationBarTitleDisplayMode(.inline)
    }
}
