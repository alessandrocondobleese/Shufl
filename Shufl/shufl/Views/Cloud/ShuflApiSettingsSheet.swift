import SwiftData
import SwiftUI

struct ShuflApiSettingsSheet: View {
    @Environment(ShuflApiClient.self) private var apiClient
    @Environment(\.dismiss) private var dismiss

    @Query(sort: \MatchSession.date, order: .reverse) private var sessions: [MatchSession]
    @Query(sort: \MatchRecord.playedAt, order: .reverse) private var matches: [MatchRecord]

    @State private var telemetryStatus: String? = nil
    @State private var isUploadingTelemetry = false

    var body: some View {
        @Bindable var client = apiClient
        NavigationStack {
            Form {
                Section {
                    Toggle("Enable Graph AI & Meta Service", isOn: $client.isEnabled)
                        .onChange(of: client.isEnabled) {
                            if client.isEnabled {
                                Task { await apiClient.checkHealth() }
                            }
                        }

                    HStack {
                        Text("Status")
                        Spacer()
                        statusBadge
                    }
                } header: {
                    Text("ShuflApi Connection")
                } footer: {
                    Text("Shufl works 100% offline. Connecting to ShuflApi unlocks Neo4j synergies, GraphRAG chat, and meta recommendations.")
                }

                if client.isEnabled {
                    Section("Server Configuration") {
                        Picker("Environment", selection: $client.environmentPreset) {
                            ForEach(ShuflApiEnvironmentPreset.allCases) { preset in
                                Text(preset.localizedName).tag(preset)
                            }
                        }
                        .pickerStyle(.segmented)
                        .onChange(of: client.environmentPreset) {
                            Task { await apiClient.checkHealth() }
                        }

                        if client.environmentPreset == .productionRender {
                            TextField("Render URL", text: $client.productionURLString)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .keyboardType(.URL)
                                .font(.callout.monospaced())
                        } else {
                            TextField("Server URL", text: $client.baseURLString)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .keyboardType(.URL)
                                .font(.callout.monospaced())
                        }

                        TextField("Format Code", text: $client.formatCode)
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()

                        Button {
                            Task { await apiClient.checkHealth() }
                        } label: {
                            Label("Test Connection", systemImage: "antenna.radiowaves.left.and.right")
                        }
                    }

                    Section {
                        Toggle("Share Anonymized Data for Meta", isOn: $client.shareForMeta)

                        LabeledContent("Anonymous Player ID") {
                            Text(String(apiClient.playerID.prefix(8)))
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }

                        Button {
                            Task { await uploadTelemetry() }
                        } label: {
                            HStack {
                                Label("Sync Match History (\(matches.count))", systemImage: "arrow.up.circle")
                                if isUploadingTelemetry {
                                    Spacer()
                                    ProgressView()
                                }
                            }
                        }
                        .disabled(matches.isEmpty || isUploadingTelemetry)

                        if let telemetryStatus {
                            Text(telemetryStatus)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } header: {
                        Text("Privacy & Telemetry")
                    } footer: {
                        Text("Matches marked as Rules Dispute are always excluded from community meta statistics.")
                    }
                }
            }
            .navigationTitle("Graph AI & Server")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .task {
                if apiClient.isEnabled, apiClient.connectionState == .unknown {
                    await apiClient.checkHealth()
                }
            }
        }
    }

    @ViewBuilder
    private var statusBadge: some View {
        switch apiClient.connectionState {
        case .disabled:
            Label("Offline Mode", systemImage: "wifi.slash")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
        case .unknown:
            Text("Not Checked")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .checking:
            ProgressView()
                .controlSize(.small)
        case .connected(let cardsInGraph, let llmProvider):
            Label("\(cardsInGraph) cards · \(llmProvider)", systemImage: "checkmark.circle.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.green)
        case .offline:
            Label("Unreachable", systemImage: "exclamationmark.triangle.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.orange)
        }
    }

    private func uploadTelemetry() async {
        isUploadingTelemetry = true
        telemetryStatus = nil
        defer { isUploadingTelemetry = false }
        do {
            let res = try await apiClient.uploadMatchTelemetry(sessions: sessions, matches: matches)
            telemetryStatus = String(
                localized: "Synced \(res.matchesSaved) matches (\(res.rulesDisputeExcluded) disputed excluded from meta)."
            )
        } catch {
            telemetryStatus = error.localizedDescription
        }
    }
}

#Preview {
    ShuflApiSettingsSheet()
        .environment(ShuflApiClient())
        .modelContainer(for: [MatchSession.self, MatchRecord.self], inMemory: true)
}
