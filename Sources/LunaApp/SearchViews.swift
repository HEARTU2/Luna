import AppKit
import LunaCore
import SwiftUI

struct SearchResults: View {
    let model: LunaModel

    var body: some View {
        switch model.search {
        case .idle:
            EmptyView()
        case .searching:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Searching the App Store…")
                Spacer()
                Button("Cancel Search", action: model.resetSearch)
            }
            .foregroundStyle(.secondary)
        case .failure(let message):
            HStack {
                Text(message).foregroundStyle(.secondary)
                Spacer()
                Button("Try Again", action: model.submitSearch)
            }
        case .results(let apps, let region):
            VStack(alignment: .leading, spacing: 8) {
                Text("Search Results · \(region.code.uppercased())").font(.headline)
                    .accessibilityAddTraits(.isHeader)
                if apps.isEmpty {
                    Text("No matching iPhone or iPad listings. Check the spelling or change the App Store country.")
                        .foregroundStyle(.secondary)
                } else {
                    CardList(items: apps, content: row)
                }
            }
        }
    }

    private func row(_ app: StoreApp) -> some View {
        HStack(spacing: 12) {
            FocusableDetailsButton {
                model.sheet = .listing(app)
            } label: {
                HStack(spacing: 12) {
                    listingArtwork(for: app, fixture: model.isFixture, size: 48)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(app.name).fontWeight(.medium).lineLimit(1)
                        Text([app.developer, app.version].compactMap { $0 }.joined(separator: " · "))
                            .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                        let facts = [app.details.genre, app.details.price].compactMap { $0 }
                        if !facts.isEmpty {
                            Text(facts.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 12)
                }
                .contentShape(Rectangle())
            }
            .accessibilityLabel("Details for \(app.name)")
            .help("Show details")
            if let installed = model.installedCopy(of: app) {
                Button("Open") { model.open(installed) }
            } else {
                Button("Install") { model.startInstall(app) }
                    .disabled(model.installation.busy || model.installationUnavailable)
                    .help(model.installationHelp)
            }
        }
    }
}

struct ListingDetailView: View {
    let model: LunaModel
    let app: StoreApp
    @State private var availability: AppleCatalog.MacAvailability?
    @State private var checked = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                listingArtwork(for: app, fixture: model.isFixture, size: 72)
                VStack(alignment: .leading, spacing: 4) {
                    Text(app.name).font(.title2.weight(.semibold)).lineLimit(2)
                        .accessibilityAddTraits(.isHeader)
                    if let developer = app.developer { Text(developer).foregroundStyle(.secondary) }
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 6) {
                        row("Availability", macStatus)
                        if let installed = model.installedCopy(of: app) {
                            row("Installed", installed.version ?? "Version unavailable")
                            row("Protection", installed.isProtected ? "Protected" : "Changes allowed with confirmation")
                        }
                        row("Version", app.version)
                        row("Updated", app.details.updated?.formatted(date: .abbreviated, time: .omitted))
                        row("Price", app.details.price)
                        row("Category", app.details.genre)
                        row("Listed size", app.details.listedBytes.map {
                            ByteCountFormatter.string(fromByteCount: $0, countStyle: .file)
                        })
                        row("Requires", app.details.minimumOS.map { "iOS or iPadOS \($0)" })
                    }
                    section("What’s New", app.details.releaseNotes)
                    section("Description", app.details.summary)
                    DisclosureGroup("Technical Details") {
                        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 6) {
                            row("Identifier", app.bundleID)
                            row("Storefront", app.storefront.name)
                            row("Platforms", app.details.platforms)
                            GridRow {
                                Text("Listing").foregroundStyle(.secondary)
                                Link("View on the Web", destination: app.webListingURL)
                            }
                        }
                        .padding(.top, 6)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Button("View in App Store") { model.showInStore(app.storeURL) }
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                if let installed = model.installedCopy(of: app) {
                    Button("Open") {
                        model.open(installed)
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                } else if availability != .nativeMac {
                    Button("Install") { model.startInstall(app) }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.installation.busy || model.installationUnavailable)
                        .help(model.installationHelp)
                }
            }
        }
        .padding(24)
        .frame(width: 520, height: 406)
        .task {
            availability = await model.availability(of: app)
            checked = true
        }
    }

    private var macStatus: String {
        guard checked else { return "Checking…" }
        return switch availability {
        case .listed: "iPhone or iPad version offered on Mac · runtime untested"
        case .nativeMac: "Native Mac listing · use the App Store"
        case .mobileOnly: "Mobile-only listing · runtime untested"
        case .unknown, nil: "Mac availability unconfirmed"
        }
    }

    @ViewBuilder private func row(_ label: String, _ value: String?) -> some View {
        if let value {
            GridRow {
                Text(label).foregroundStyle(.secondary)
                Text(value).textSelection(.enabled)
            }
        }
    }

    @ViewBuilder private func section(_ title: String, _ text: String?) -> some View {
        if let text {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                Text(verbatim: text).textSelection(.enabled)
            }
        }
    }
}

@ViewBuilder @MainActor private func listingArtwork(for app: StoreApp, fixture: Bool, size: CGFloat) -> some View {
    if fixture {
        FixtureArtwork(name: app.name, size: size)
    } else {
        ArtworkView(url: app.details.artworkURL, size: size)
    }
}
