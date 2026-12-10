import AppKit

@MainActor
final class CaptureRunner {
    var progress: (String) -> Void = { _ in }
    private(set) var writer: SessionWriter?

    func run(target: CaptureTarget, options: RunOptions) async throws -> String {
        let session = try SessionWriter(options: options)
        writer = session
        do {
            progress("准备开始；按 Esc 或把鼠标移到屏幕左上角停止。")
            try await wait(3)
            var image = try await target.screenshot()
            var signature = try await fingerprint(image)
            var lines = try await recognize(image)
            try saveSearch(lines, session: session)
            var boundary = BoundaryTracker(required: 3)
            for step in 1...options.maxScrolls {
                try checkStop()
                progress("正在向上采集：已保存 \(session.searchPageCount) 屏，第 \(step) 次滚动")
                try await target.scroll(up: true, checkStop: checkStop)
                try await wait(ScrollRhythm.pause(minimum: options.waitSeconds))
                image = try await target.screenshot()
                let next = try await fingerprint(image)
                let nextLines = try await recognize(image)
                let same = next.isSame(as: signature) || ScrollBoundary.stationary(lines, nextLines)
                let identicalText = TranscriptMerger.samePage(lines, nextLines)
                lines = nextLines
                if !identicalText { try saveSearch(lines, session: session) }
                if boundary.observe(same: same) {
                    progress("连续 3 次未检测到向上移动，暂停滚动并等待历史记录加载…")
                    try await wait(max(3, options.waitSeconds * 2))
                    image = try await target.screenshot()
                    let confirmed = try await fingerprint(image)
                    let confirmedLines = try await recognize(image)
                    let unchanged = confirmed.isSame(as: next) || ScrollBoundary.stationary(lines, confirmedLines)
                    lines = confirmedLines
                    if unchanged {
                        try saveSearch(lines, session: session)
                        return "已到达当前可滚动起点，保存了 \(session.searchPageCount) 屏。边界为画面静止判断，请核对文本首尾。"
                    }
                    try saveSearch(lines, session: session)
                    _ = boundary.observe(same: false)
                    signature = confirmed
                } else {
                    signature = next
                }
            }
            throw CaptureFailure(message: "向上滚动已达到次数上限，尚未确认起点。已保存当前识别内容，请提高上限后重试。")
        } catch {
            let cancelled = error is CancellationError
            let reason = cancelled ? "用户停止采集。" : error.localizedDescription
            let saved = session.hasText ? "已识别的文本已保存在：" : "尚未识别到文本，文件目前为空："
            let message = reason + "\n" + saved + session.transcriptURL.path
            if cancelled { return message }
            throw CaptureFailure(message: message)
        }
    }

    private func saveSearch(_ lines: [OCRLine], session: SessionWriter) throws {
        try session.saveSearch(lines: lines)
    }

    private func recognize(_ image: CGImage) async throws -> [OCRLine] {
        progress("正在识别聊天文字…")
        return try await Task.detached(priority: .userInitiated) {
            try ImageAnalysis.recognize(image)
        }.value
    }

    private func fingerprint(_ image: CGImage) async throws -> FrameSignature {
        try await Task.detached(priority: .userInitiated) {
            try ImageAnalysis.signature(image)
        }.value
    }

    private func checkStop() throws {
        try Task.checkCancellation()
        let mouse = NSEvent.mouseLocation
        for screen in NSScreen.screens {
            let corner = CGRect(x: screen.frame.minX, y: screen.frame.maxY - 12, width: 12, height: 12)
            if corner.contains(mouse) { throw CancellationError() }
        }
    }

    private func wait(_ seconds: Double) async throws {
        let until = Date().addingTimeInterval(seconds)
        while until.timeIntervalSinceNow > 0 {
            try checkStop()
            try await Task.sleep(nanoseconds: 100_000_000)
        }
    }
}
