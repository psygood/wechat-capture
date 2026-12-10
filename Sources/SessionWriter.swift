import Foundation

final class SessionWriter {
    let directory: URL
    let transcriptURL: URL
    private var searchPages: [[OCRLine]] = []
    private(set) var hasText = false
    var searchPageCount: Int { searchPages.count }

    init(options: RunOptions) throws {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let name = formatter.string(from: Date()) + "-" + UUID().uuidString.prefix(6)
        directory = options.outputRoot.appendingPathComponent(String(name), isDirectory: true)
        transcriptURL = directory.appendingPathComponent("聊天记录.txt")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data().write(to: transcriptURL, options: .atomic)
    }

    func saveSearch(lines: [OCRLine]) throws {
        if let previous = searchPages.last, TranscriptMerger.samePage(previous, lines) { return }
        let candidatePages = searchPages + [lines]
        var merger = TranscriptMerger()
        var text = ""
        // Upward captures arrive newest first. Feed them to the merger in the
        // opposite order so both the text and overlap geometry run oldest first.
        for page in candidatePages.reversed() {
            text += Self.text(merger.append(page).added)
        }
        try text.write(to: transcriptURL, atomically: true, encoding: .utf8)
        searchPages = candidatePages
        hasText = !text.isEmpty
    }

    private static func text(_ lines: [OCRLine]) -> String {
        lines.isEmpty ? "" : lines.map(\.transcriptText).joined(separator: "\n") + "\n"
    }
}
