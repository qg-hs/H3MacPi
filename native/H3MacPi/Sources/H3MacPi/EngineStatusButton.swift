import SwiftUI

// Toolbar-right status chip (design spec section 3): shows readiness with
// an icon + word, not color alone, and opens a popover with the technical
// details (GPU/model) that used to sit directly in the form.
struct EngineStatusButton: View {
    @ObservedObject var viewModel: GenerationViewModel
    @ObservedObject var library: ModelLibrary
    @Binding var showingModelManager: Bool
    @State private var showingPopover = false
    @Environment(\.openWindow) private var openWindow

    private var statusText: String {
        switch viewModel.engineState {
        case .loading: return String(localized: "Preparing the model")
        case .ready: return String(localized: "Ready")
        case .failed: return String(localized: "Model not found")
        }
    }

    private var statusIcon: String {
        switch viewModel.engineState {
        case .loading: return "hourglass"
        case .ready: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        }
    }

    var body: some View {
        Button {
            showingPopover = true
        } label: {
            Label(statusText, systemImage: statusIcon)
                .font(.callout)
        }
        .buttonStyle(.plain)
        .popover(isPresented: $showingPopover, arrowEdge: .bottom) {
            statusDetail
        }
        .accessibilityLabel(statusText)
    }

    private var statusDetail: some View {
        VStack(alignment: .leading, spacing: H3Spacing.sm) {
            Text("System").font(.headline)
            Text(viewModel.deviceLine).font(.body).textSelection(.enabled)
            Divider()
            Text("Model in use").font(.caption).foregroundStyle(.secondary)
            Text(library.activeModel?.name ?? String(localized: "None registered")).font(.body).textSelection(.enabled)
            Text(viewModel.modelDirectory).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            Button("Model Manager…") {
                showingPopover = false
                showingModelManager = true
            }
            .font(.caption)
            Divider()
            Text("API server").font(.caption).foregroundStyle(.secondary)
            Text(viewModel.apiServerStatus).font(.caption).textSelection(.enabled)
            Button("General Settings…") {
                showingPopover = false
                openWindow(id: generalSettingsWindowID)
            }
            .font(.caption)
            if case .failed(let message) = viewModel.engineState {
                Divider()
                Text("Load error").font(.caption).foregroundStyle(.secondary)
                Text(message).font(.caption).foregroundStyle(.red)
                Button("Try Again") { viewModel.loadModel() }
            }
        }
        .padding(H3Spacing.lg)
        .frame(minWidth: 320)
    }
}
