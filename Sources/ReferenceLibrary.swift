import Combine
import Foundation
import PDFKit

struct ReferenceExcerpt: Equatable, Sendable {
    let source: String
    let location: String
    let text: String
}

@MainActor
final class ReferenceLibrary: ObservableObject {
    @Published private(set) var documents: [ReferenceDocument] = []
    @Published private(set) var isUpdating = false
    @Published private(set) var status: String?

    private let index: ReferenceIndex

    init(directory: URL? = nil) {
        let location = directory ?? URL.applicationSupportDirectory
            .appending(path: "ZoomPrompter", directoryHint: .isDirectory)
        index = ReferenceIndex(directory: location)
    }

    func load() async {
        guard !isUpdating else { return }
        isUpdating = true
        defer { isUpdating = false }
        do {
            documents = try await index.documents()
        } catch {
            status = error.localizedDescription
        }
    }

    func importFiles(_ urls: [URL]) async {
        guard !isUpdating else { return }
        isUpdating = true
        defer { isUpdating = false }
        do {
            let result = try await index.importFiles(urls)
            documents = result.documents
            status = result.errors.isEmpty ? nil : result.errors.joined(separator: "\n")
        } catch {
            status = error.localizedDescription
        }
    }

    func remove(_ document: ReferenceDocument) async {
        guard !isUpdating else { return }
        isUpdating = true
        defer { isUpdating = false }
        do {
            documents = try await index.remove(id: document.id)
            status = nil
        } catch {
            status = error.localizedDescription
        }
    }

    func search(_ conversation: String) async throws -> [ReferenceExcerpt] {
        try await index.search(conversation)
    }
}

struct ReferenceDocument: Identifiable, Sendable {
    let id: String
    let name: String
}

private actor ReferenceIndex {
    private struct Passage: Codable {
        let location: String
        let text: String
        let header: String?

        var excerpt: String { header.map { $0 + "\n" + text } ?? text }
    }

    private struct Document: Codable {
        let sourceURL: String
        let name: String
        let passages: [Passage]

        var metadata: ReferenceDocument { ReferenceDocument(id: sourceURL, name: name) }
    }

    private struct IndexedPassage {
        let excerpt: ReferenceExcerpt
        let wordCount: Int
    }

    private static let extensions: Set<String> = [
        "pdf", "txt", "md", "csv", "tsv", "r", "py", "sql", "swift", "json", "yaml", "yml"
    ]
    private static let stopWords: Set<String> = [
        "about", "actually", "again", "also", "and", "are", "but", "can", "could", "did", "does",
        "for", "from", "get", "good", "had", "has", "have", "how", "into", "its", "just", "like",
        "mean", "more", "much", "now", "one", "our", "out", "please", "really", "said", "say",
        "she", "should", "some", "tell", "than", "that", "the", "their", "them", "then", "there",
        "these", "they", "thing", "this", "those", "too", "use", "very", "want", "was", "were",
        "what", "when", "where", "which", "who", "why", "will", "with", "would", "you", "your"
    ]

    private let archive: URL
    private var stored: [Document]?
    private var passages: [IndexedPassage] = []
    private var postings: [String: [Int]] = [:]

    init(directory: URL) {
        archive = directory.appending(path: "reference-library.json")
    }

    func documents() throws -> [ReferenceDocument] {
        try loadIfNeeded()
        return (stored ?? []).map(\.metadata)
    }

    func importFiles(_ urls: [URL]) throws -> (documents: [ReferenceDocument], errors: [String]) {
        try loadIfNeeded()
        var updated = stored ?? []
        var errors: [String] = []
        for url in urls {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            do {
                let isDirectory = try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
                let files = isDirectory
                    ? try FileManager.default.contentsOfDirectory(
                        at: url, includingPropertiesForKeys: [.isRegularFileKey], options: .skipsHiddenFiles
                    ).filter {
                        Self.extensions.contains($0.pathExtension.lowercased())
                            && (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
                    }.sorted { $0.lastPathComponent < $1.lastPathComponent }
                    : [url]
                if files.isEmpty { errors.append("\(url.lastPathComponent): No supported files found.") }
                for file in files {
                    do {
                        try Task.checkCancellation()
                        let doc = try Self.extract(file)
                        updated.removeAll { $0.sourceURL == doc.sourceURL }
                        updated.append(doc)
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        errors.append("\(file.lastPathComponent): \(error.localizedDescription)")
                    }
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                errors.append("\(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        if !urls.isEmpty { try save(updated) }
        return (updated.map(\.metadata), errors)
    }

    func remove(id: String) throws -> [ReferenceDocument] {
        try loadIfNeeded()
        let updated = (stored ?? []).filter { $0.sourceURL != id }
        try save(updated)
        return updated.map(\.metadata)
    }

    func search(_ conversation: String) throws -> [ReferenceExcerpt] {
        try loadIfNeeded()
        try Task.checkCancellation()
        let recent = String(conversation.suffix(1_400))
        let question = recent.split(separator: "?").dropLast(recent.hasSuffix("?") ? 0 : 1).last
        let focus = question?.split(whereSeparator: { $0.isNewline || $0 == "." || $0 == "!" }).last
        let focusedTerms = Set(Self.terms(String(focus ?? "")))
        let recentTerms = Set(Self.terms(String(recent.suffix(650)))).union(focusedTerms)
        var scores: [Int: Double] = [:]
        for term in recentTerms.sorted() {
            guard let matches = postings[term] else { continue }
            let weight = log(1 + Double(passages.count) / Double(matches.count))
            for match in matches {
                scores[match, default: 0] += weight * (focusedTerms.contains(term) ? 2.5 : 1)
            }
        }

        let ranked = scores.sorted {
            let left = $0.value / sqrt(Double(max(25, passages[$0.key].wordCount)))
            let right = $1.value / sqrt(Double(max(25, passages[$1.key].wordCount)))
            return left == right ? $0.key < $1.key : left > right
        }

        var selected: [ReferenceExcerpt] = []
        var sourceCounts: [String: Int] = [:]
        var seen = Set<String>()
        for (id, _) in ranked {
            let excerpt = passages[id].excerpt
            guard sourceCounts[excerpt.source, default: 0] < 3, seen.insert(excerpt.text).inserted else { continue }
            selected.append(excerpt)
            sourceCounts[excerpt.source, default: 0] += 1
            if selected.count == 5 { break }
        }
        return selected
    }

    private func loadIfNeeded() throws {
        guard stored == nil else { return }
        let docs: [Document]
        if FileManager.default.fileExists(atPath: archive.path) {
            docs = try JSONDecoder().decode([Document].self, from: Data(contentsOf: archive))
        } else {
            docs = []
        }
        rebuild(docs)
    }

    private func save(_ docs: [Document]) throws {
        try FileManager.default.createDirectory(at: archive.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(docs).write(to: archive, options: .atomic)
        rebuild(docs)
    }

    private func rebuild(_ docs: [Document]) {
        stored = docs
        passages.removeAll()
        postings.removeAll()
        for doc in docs {
            for passage in doc.passages {
                let terms = Self.terms(passage.text)
                let id = passages.count
                let excerpt = ReferenceExcerpt(source: doc.name, location: passage.location, text: passage.excerpt)
                passages.append(IndexedPassage(excerpt: excerpt, wordCount: terms.count))
                for term in Set(terms) { postings[term, default: []].append(id) }
            }
        }
    }

    private static func terms(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US"))
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
            .filter { ($0.count > 1 || $0 == "p" || $0 == "r") && !stopWords.contains($0) }
    }

    private static func extract(_ url: URL) throws -> Document {
        let ext = url.pathExtension.lowercased()
        guard extensions.contains(ext) else { throw ImportError.unsupported }
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= 20_000_000 else { throw ImportError.tooLarge }
        let passages: [Passage]
        if ext == "pdf" {
            guard let pdf = PDFDocument(url: url), !pdf.isLocked else { throw ImportError.noText }
            passages = (0..<pdf.pageCount).flatMap { page in
                let lines = pdf.page(at: page)?.string?.components(separatedBy: .newlines) ?? []
                return chunks(lines, page: page + 1)
            }
        } else {
            let data = try Data(contentsOf: url)
            guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) else {
                throw ImportError.noText
            }
            let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: .newlines)
            let table = ext == "csv" || ext == "tsv"
            passages = chunks(lines, hasHeader: table)
        }
        guard !passages.isEmpty else { throw ImportError.noText }
        return Document(sourceURL: url.standardizedFileURL.absoluteString, name: url.lastPathComponent, passages: passages)
    }

    private static func chunks(_ lines: [String], page: Int? = nil, hasHeader: Bool = false) -> [Passage] {
        let header = hasHeader ? lines.first.map { String($0.prefix(600)) } : nil
        let capacity = header == nil ? 1_300 : 1_300 - (header?.count ?? 0)
        var result: [Passage] = []
        var buffer = ""
        var firstLine = hasHeader ? 2 : 1
        var lastLine = firstLine

        func flush() {
            let text = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                let range = firstLine == lastLine ? "line \(firstLine)" : "lines \(firstLine)–\(lastLine)"
                result.append(Passage(location: page.map { "page \($0)" } ?? range, text: text, header: header))
            }
            buffer = ""
        }

        for (offset, line) in lines.enumerated().dropFirst(hasHeader ? 1 : 0) {
            let number = offset + 1
            var remaining = line[...]
            while remaining.count > capacity {
                flush()
                firstLine = number
                lastLine = number
                buffer = String(remaining.prefix(capacity))
                flush()
                remaining = remaining.dropFirst(capacity)
            }
            if buffer.count + remaining.count + 1 > capacity { flush() }
            if buffer.isEmpty { firstLine = number } else { buffer.append("\n") }
            lastLine = number
            buffer.append(contentsOf: remaining)
        }
        flush()
        return result
    }

    private enum ImportError: LocalizedError {
        case unsupported, noText, tooLarge

        var errorDescription: String? {
            switch self {
            case .unsupported: return "This file type is unsupported."
            case .noText: return "No readable text found. Scanned PDFs need a text layer."
            case .tooLarge: return "Files must be 20 MB or smaller."
            }
        }
    }
}
