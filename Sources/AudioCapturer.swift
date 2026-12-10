import Foundation
import ScreenCaptureKit
import CoreMedia
import CoreGraphics

/// Captures system audio (the candidate's voice from your Zoom call) via
/// ScreenCaptureKit and hands each audio sample buffer to a handler.
final class AudioCapturer: NSObject, SCStreamOutput, SCStreamDelegate {
    private var stream: SCStream?
    private let handlerQueue = DispatchQueue(label: "zoom-prompter.audio")

    private let sampleRate: Int
    private let channelCount: Int

    /// Called on the handler queue with each audio buffer.
    var onSampleBuffer: ((CMSampleBuffer) -> Void)?
    /// Called on the main thread when the stream stops with an error.
    var onError: ((String) -> Void)?

    init(sampleRate: Int, channelCount: Int) {
        self.sampleRate = sampleRate
        self.channelCount = channelCount
    }

    func requestScreenRecordingPermission() -> Bool {
        if CGPreflightScreenCaptureAccess() { return true }
        return CGRequestScreenCaptureAccess()
    }

    func start() async throws {
        // Pick the main display. Capturing a display is how ScreenCaptureKit
        // exposes system audio (there is no standalone audio-only filter).
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first else {
            throw CapturerError.noDisplay
        }

        let filter = SCContentFilter(display: display, excludingWindows: [])
        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = sampleRate
        config.channelCount = channelCount
        // Video is never consumed; keep the frame tiny so capture stays cheap.
        config.width = 480
        config.height = 270
        config.queueDepth = 4
        config.showsCursor = false

        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: handlerQueue)
        self.stream = stream
        try await stream.startCapture()
    }

    func stop() async {
        try? await stream?.stopCapture()
        stream = nil
    }

    // MARK: SCStreamOutput

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio else { return }
        onSampleBuffer?(sampleBuffer)
    }

    // MARK: SCStreamDelegate

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        let message = error.localizedDescription
        DispatchQueue.main.async { [weak self] in
            self?.onError?(message)
        }
    }
}

enum CapturerError: LocalizedError {
    case noDisplay

    var errorDescription: String? {
        switch self {
        case .noDisplay:
            return "No display found to capture audio from."
        }
    }
}
