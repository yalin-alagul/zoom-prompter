import AVFoundation
import CoreMedia
import Foundation
import os

@MainActor
final class DeepgramTranscriber: LiveTranscribing {
    nonisolated static let sampleRate = 48_000

    var onPartial: ((String) -> Void)?
    var onFinal: ((String) -> Void)?
    var onError: ((String) -> Void)?

    private let request: URLRequest
    private var socket: URLSessionWebSocketTask?
    private var sender: Task<Void, Never>?
    private var receiver: Task<Void, Never>?
    private var keepAlive: Task<Void, Never>?
    private let audioInput = OSAllocatedUnfairLock<AsyncThrowingStream<Data, Error>.Continuation?>(initialState: nil)

    init(apiKey: String, vocabulary: String) {
        request = Self.makeRequest(apiKey: apiKey, vocabulary: vocabulary)
    }

    nonisolated static func makeRequest(apiKey: String, vocabulary: String) -> URLRequest {
        var endpoint = URLComponents()
        endpoint.scheme = "wss"
        endpoint.host = "api.deepgram.com"
        endpoint.path = "/v1/listen"
        let options = [
            ("model", "nova-3"), ("language", "en-US"), ("encoding", "linear16"),
            ("sample_rate", String(sampleRate)), ("channels", "1"), ("interim_results", "true"),
            ("smart_format", "true"), ("endpointing", "350"), ("redact_usage", "true")
        ]
        let terms = vocabulary.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let hints = terms.prefix(20).map { URLQueryItem(name: "keyterm", value: String($0.prefix(60))) }
        endpoint.queryItems = options.map { URLQueryItem(name: $0.0, value: $0.1) } + hints
        // Escape literal plus signs so terms such as C++ reach the provider intact.
        endpoint.percentEncodedQuery = endpoint.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        var request = URLRequest(url: endpoint.url!)
        request.setValue("Token \(apiKey)", forHTTPHeaderField: "Authorization")
        return request
    }

    func reset() {
        stop()
        let socket = URLSession.shared.webSocketTask(with: request)
        self.socket = socket
        let (audio, continuation) = AsyncThrowingStream<Data, Error>.makeStream(bufferingPolicy: .bufferingOldest(100))
        audioInput.withLock { $0 = continuation }
        socket.resume()

        sender = Task { [weak self] in
            do {
                for try await packet in audio {
                    try Task.checkCancellation()
                    try await socket.send(.data(packet))
                }
            } catch {
                self?.fail(error, from: socket)
            }
        }

        receiver = Task { [weak self] in
            do {
                while !Task.isCancelled {
                    let message = try await socket.receive()
                    guard let self, self.socket === socket else { return }
                    try self.receive(message)
                }
            } catch {
                self?.fail(error, from: socket)
            }
        }

        keepAlive = Task { [weak self] in
            do {
                while !Task.isCancelled {
                    try await Task.sleep(for: .seconds(3))
                    try await socket.send(.string(#"{"type":"KeepAlive"}"#))
                }
            } catch {
                self?.fail(error, from: socket)
            }
        }
    }

    func stop() {
        let previous = socket
        socket = nil
        sender?.cancel()
        receiver?.cancel()
        keepAlive?.cancel()
        sender = nil
        receiver = nil
        keepAlive = nil
        audioInput.withLock {
            $0?.finish()
            $0 = nil
        }
        previous?.cancel(with: .normalClosure, reason: nil)
    }

    nonisolated func append(_ sampleBuffer: CMSampleBuffer) {
        guard let input = audioInput.withLock({ $0 }) else { return }
        do {
            guard let packet = try Self.pcm16(sampleBuffer) else { return }
            if case .dropped = input.yield(packet) {
                input.finish(throwing: TranscriptionError.audioBacklog)
            }
        } catch {
            input.finish(throwing: error)
        }
    }

    nonisolated static func pcm16(_ sampleBuffer: CMSampleBuffer) throws -> Data? {
        let frames = CMSampleBufferGetNumSamples(sampleBuffer)
        guard frames > 0 else { return nil }
        guard let description = CMSampleBufferGetFormatDescription(sampleBuffer),
              let streamDescription = CMAudioFormatDescriptionGetStreamBasicDescription(description),
              let format = AVAudioFormat(streamDescription: streamDescription),
              format.channelCount == 1, format.sampleRate == Double(sampleRate),
              let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)) else {
            throw TranscriptionError.audioFormat
        }
        pcm.frameLength = AVAudioFrameCount(frames)
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sampleBuffer, at: 0, frameCount: Int32(frames), into: pcm.mutableAudioBufferList
        ) == noErr else { throw TranscriptionError.audioFormat }

        if let integerSamples = pcm.int16ChannelData?[0] {
            return Data(bytes: integerSamples, count: frames * MemoryLayout<Int16>.size)
        }
        guard let floatSamples = pcm.floatChannelData?[0] else { throw TranscriptionError.audioFormat }
        let samples = (0..<frames).map { index -> Int16 in
            let sample = floatSamples[index]
            guard sample.isFinite else { return 0 }
            return Int16((min(1, max(-1, sample)) * 32_767).rounded())
        }
        return samples.withUnsafeBytes { Data($0) }
    }

    func receive(_ message: URLSessionWebSocketTask.Message) throws {
        let data: Data
        switch message {
        case .string(let text): data = Data(text.utf8)
        case .data(let bytes): data = bytes
        @unknown default: return
        }
        let event = try JSONDecoder().decode(Event.self, from: data)
        if event.type == "Error" || event.type == "ConfigureFailure" {
            throw TranscriptionError.provider(event.description ?? event.message ?? "Transcription was rejected.")
        }
        guard event.type == "Results", let text = event.channel?.alternatives.first?.transcript else { return }
        if event.is_final == true {
            onPartial?("")
            if !text.isEmpty { onFinal?(text) }
        } else {
            onPartial?(text)
        }
    }

    private func fail(_ error: Error, from socket: URLSessionWebSocketTask) {
        guard self.socket === socket else { return }
        let status = (socket.response as? HTTPURLResponse)?.statusCode
        let reason = socket.closeReason.flatMap { String(data: $0, encoding: .utf8) }
        stop()
        if status == 401 || status == 403 {
            onError?("Deepgram rejected the API key. Check the key and project access in Settings.")
        } else if let reason, !reason.isEmpty {
            onError?("Deepgram Nova-3: \(reason)")
        } else {
            onError?("Deepgram Nova-3: \(error.localizedDescription)")
        }
    }

    private struct Event: Decodable {
        struct Channel: Decodable {
            struct Alternative: Decodable { let transcript: String }
            let alternatives: [Alternative]
        }
        let type: String
        let is_final: Bool?
        let channel: Channel?
        let description: String?
        let message: String?
    }

    private enum TranscriptionError: LocalizedError {
        case audioFormat
        case audioBacklog
        case provider(String)

        var errorDescription: String? {
            switch self {
            case .audioFormat: return "Could not read mono system audio at 48 kHz."
            case .audioBacklog: return "The connection fell behind the live audio. Start listening again to reconnect."
            case .provider(let message): return message
            }
        }
    }
}
