import SwiftUI

struct PrompterPanelView: View {
    @ObservedObject var model: AppModel
    @State private var showingSavedFollowUps = false
    @State private var showingReferences = false

    private var hasTranscript: Bool {
        !model.compactedSummary.isEmpty || !model.transcript.isEmpty || !model.partial.isEmpty
    }

    private var captureLabel: String {
        if model.isChangingCapture { return "Please wait…" }
        return model.isCapturing ? "Stop" : "Start Listening"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Zoom Prompter", systemImage: "captions.bubble")
                    .font(.headline)
                Spacer()
                Label(model.isCapturing ? "Listening" : "Idle",
                      systemImage: model.isCapturing ? "waveform" : "pause.circle")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(model.isCapturing ? Color.green : Color.secondary)
            }

            Picker("Interview role", selection: Binding(get: { model.interviewRole }, set: model.setInterviewRole)) {
                ForEach(InterviewRole.allCases, id: \.self) { role in
                    Text(role.title).tag(role)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityLabel("Interview role")

            Divider()

            if !model.suggestions.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label(model.interviewRole.resultTitle, systemImage: "sparkles")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                        Spacer()
                        Button("Save") { model.saveSuggestions() }
                            .disabled(model.isSuggesting)
                            .help("Save this draft on this Mac")
                    }

                    ViewThatFits(in: .vertical) {
                        followUpText
                        ScrollView { followUpText }
                    }
                    .frame(maxHeight: 145, alignment: .topLeading)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
            }

            HStack {
                Text("Transcript").font(.subheadline.weight(.semibold))
                Spacer()
                Button(model.isCompacting ? "Compacting…" : "Compact") {
                    model.compactConversation()
                }
                .disabled(model.transcript.isEmpty || model.isCompacting || model.isSuggesting)
                .help("Send finalized transcript text to the suggestion provider and replace it with a summary")

                Button("Clear Chat") {
                    model.clearConversation()
                }
                .disabled(!hasTranscript && model.suggestions.isEmpty && !model.isSuggesting && !model.isCompacting)
                .help("Clear this conversation and its current follow-ups")
            }

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if !hasTranscript {
                            Text(model.isCapturing ? "Waiting for speech from system audio…" : "Start listening to transcribe system audio.")
                                .foregroundStyle(.secondary)
                        }
                        if !model.compactedSummary.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Label("Conversation summary", systemImage: "text.alignleft")
                                    .font(.subheadline.weight(.semibold))
                                Text(model.compactedSummary).textSelection(.enabled)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                        }
                        if !model.transcript.isEmpty {
                            Text(model.transcript).textSelection(.enabled)
                        }
                        if !model.partial.isEmpty {
                            Text(model.partial).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                        Color.clear.frame(height: 1).id("transcript-end")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .defaultScrollAnchor(.bottom)
                .onChange(of: model.transcript) { _, _ in
                    proxy.scrollTo("transcript-end", anchor: .bottom)
                }
                .onChange(of: model.partial) { _, _ in proxy.scrollTo("transcript-end", anchor: .bottom) }
                .padding(12)
                .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
            }

            if let input = model.lastSuggestionInput {
                let action = model.lastRequestWasCompaction ? "Compact" : model.interviewRole.actionTitle
                HStack(alignment: .top) {
                    Text("\(action) input · Conversation \(input.transcriptCharacters.formatted()) of \(input.availableTranscriptCharacters.formatted()) characters · Context \(input.contextCharacters.formatted()) characters")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if !input.references.isEmpty {
                        Spacer(minLength: 4)
                        Button {
                            showingReferences.toggle()
                        } label: {
                            Text("References (\(input.references.count))")
                        }
                        .controlSize(.small)
                        .popover(isPresented: $showingReferences) {
                            ReferenceExcerptsView(input: input)
                        }
                    }
                }
            }

            Text(model.status)
                .font(.caption)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)

            HStack {
                Button(captureLabel) { model.toggle() }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.isChangingCapture)

                Button {
                    model.suggestNow()
                } label: {
                    Label(model.isSuggesting && !model.isAutoSuggesting ? "Generating…" : model.interviewRole.actionTitle, systemImage: "sparkles")
                }
                .disabled(model.isCompacting || (model.isSuggesting && !model.isAutoSuggesting))

                Spacer()

                Button {
                    showingSavedFollowUps.toggle()
                } label: {
                    Label("Saved", systemImage: "bookmark")
                }
                .popover(isPresented: $showingSavedFollowUps) {
                    SavedFollowUpsView(settings: model.settings)
                }

                SettingsLink {
                    Label("Settings", systemImage: "gearshape")
                }
            }
        }
        .padding(16)
        .padding(.top, 22)
        .frame(minWidth: 440, minHeight: 460)
        .background(.regularMaterial)
    }

    private var followUpText: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(model.suggestions.enumerated()), id: \.offset) { _, suggestion in
                Text(suggestion)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

private struct SavedFollowUpsView: View {
    @ObservedObject var settings: SettingsStore

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Saved prompts").font(.headline)
            if settings.savedFollowUps.isEmpty {
                Text("Use Save to keep draft answers or follow-ups here.")
                    .foregroundStyle(.secondary)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(settings.savedFollowUps, id: \.self) { followUp in
                            HStack(alignment: .top) {
                                Text(followUp)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Button {
                                    settings.savedFollowUps.removeAll { $0 == followUp }
                                } label: {
                                    Label("Remove saved prompt", systemImage: "trash")
                                        .labelStyle(.iconOnly)
                                }
                                .help("Remove this saved prompt")
                            }
                        }
                    }
                }
                .frame(maxHeight: 300)
            }
        }
        .padding(14)
        .frame(width: 360)
    }
}


private struct ReferenceExcerptsView: View {
    let input: SuggestionInput.Summary

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("References").font(.headline)
            Text("\(input.referenceCharacters.formatted()) excerpt characters sent")
                .font(.caption)
                .foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(Array(input.references.enumerated()), id: \.offset) { _, excerpt in
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(excerpt.source) · \(excerpt.location)")
                                .font(.subheadline.weight(.semibold))
                            Text(excerpt.text)
                                .font(.callout)
                                .textSelection(.enabled)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .frame(height: 280)
        }
        .padding(14)
        .frame(width: 390)
    }
}
