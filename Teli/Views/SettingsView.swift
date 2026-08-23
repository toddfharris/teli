import SwiftUI
import SwiftData

struct SettingsView: View {
    @Environment(\.modelContext) private var context

    @Query private var entries: [RankedEntry]
    @Query private var comparisons: [ComparisonRecord]

    @State private var tmdbKey: String = ""
    @State private var keySaved = false

    private var store: RankingStore { RankingStore(context: context) }

    private var genreMatchedShare: Double {
        guard !comparisons.isEmpty else { return 0 }
        let matched = comparisons.filter(\.wasGenreMatched).count
        return Double(matched) / Double(comparisons.count)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("TMDB API key", text: $tmdbKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Save key") {
                        SecretStore.write(tmdbKey, for: .tmdbAPIKey)
                        keySaved = true
                    }
                    .disabled(tmdbKey.trimmingCharacters(in: .whitespaces).isEmpty)
                } header: {
                    Text("TV & Movie search")
                } footer: {
                    Text("Free from themoviedb.org → Settings → API. Stored in your keychain, never in the project. Album search uses MusicBrainz and needs no key.")
                }

                Section("Your data") {
                    ForEach(MediaList.allCases) { list in
                        LabeledContent(list.displayName) {
                            Text("\(entries.filter { $0.listRaw == list.rawValue }.count) ranked")
                                .foregroundStyle(.secondary)
                        }
                    }
                    LabeledContent("Comparisons logged") {
                        Text("\(comparisons.count)")
                            .foregroundStyle(.secondary)
                    }
                    if !comparisons.isEmpty {
                        LabeledContent("Same-genre comparisons") {
                            Text(genreMatchedShare.formatted(.percent.precision(.fractionLength(0))))
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Section {
                    Button("Recalculate all scores") {
                        for list in MediaList.allCases {
                            store.rebuild(list)
                        }
                    }
                } footer: {
                    Text("Rebuilds ranks and scores from your existing order. Safe to run any time — useful if a list ever looks out of step.")
                }

                Section {
                    LabeledContent("Version", value: "0.1")
                } footer: {
                    Text("Everything lives on this device. Nothing is uploaded anywhere.")
                }
            }
            .navigationTitle("Settings")
            .onAppear {
                tmdbKey = SecretStore.read(.tmdbAPIKey) ?? ""
            }
            .alert("Key saved", isPresented: $keySaved) {
                Button("OK") {}
            } message: {
                Text("TV and movie search is ready to go.")
            }
        }
    }
}
