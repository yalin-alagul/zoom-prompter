import SwiftUI

/// The floating prompter: live transcript + follow-up suggestions.
struct PrompterPanelView: View {
    @ObservedObject var model: AppModel

    private var statusColor: Color {
        let s = model.status
        if s.hasPrefix("Suggest error") || s.hasPrefix("Add an API key") || s.hasPrefix("No transcript") {
            return .orange
        }
        return .secondary
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header

            if !model.suggestions.isEmpty {
                suggestionsBlock
            }

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(model.transcript.isEmpty ? "Transcript will appear here…" : model.transcript)
                            .font(.system(size: 15))
                            .foregroundColor(model.transcript.isEmpty ? .secondary : .primary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)

                        if !model.partial.isEmpty {
                            Text(model.partial)
                                .font(.system(size: 15))
                                .italic()
                                .foregroundColor(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .padding(.vertical, 4)
                }
                .onChange(of: model.transcript) { _, _ in
                    withAnimation { proxy.scrollTo("bottom", anchor: .bottom) }
                }
            }

            footer
        }
        .padding(14)
        .frame(width: 480, height: 440)
        .background(.regularMaterial)
    }

    private var header: some View {
        HStack {
            Image(systemName: model.isCapturing ? "waveform" : "pause.circle")
                .foregroundColor(model.isCapturing ? .green : .secondary)
            Text("Zoom Prompter")
                .font(.headline)
            Spacer()
            Text(model.status)
                .font(.caption)
                .foregroundColor(statusColor)
                .lineLimit(2)
            Button {
                model.clearTranscript()
            } label: {
                Image(systemName: "trash")
            }
            .help("Clear transcript")
            Button {
                model.hidePanel()
            } label: {
                Image(systemName: "xmark")
            }
            .help("Hide panel")
        }
    }

    private var suggestionsBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Follow-ups", systemImage: "lightbulb")
                .font(.subheadline.weight(.semibold))
                .foregroundColor(.accentColor)
            ForEach(Array(model.suggestions.enumerated()), id: \.offset) { _, s in
                HStack(alignment: .top, spacing: 6) {
                    Text("•")
                    Text(s)
                        .textSelection(.enabled)
                }
                .font(.system(size: 14))
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.accentColor.opacity(0.10))
        .cornerRadius(8)
    }

    private var footer: some View {
        HStack {
            Button(model.isCapturing ? "Stop" : "Start") {
                model.toggle()
            }
            .keyboardShortcut(.defaultAction)
            .disabled(false)

            Button {
                model.suggestNow()
            } label: {
                if model.isSuggesting {
                    ProgressView().controlSize(.small)
                } else {
                    Label("Suggest", systemImage: "sparkles")
                }
            }
            .disabled(model.isSuggesting)

            Spacer()

            Text(model.settings.hasLLM ? "LLM on" : "LLM off")
                .font(.caption2)
                .foregroundColor(.secondary)
        }
    }
}
