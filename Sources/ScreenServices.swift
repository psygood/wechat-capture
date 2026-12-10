import AppKit
import ApplicationServices
import ScreenCaptureKit
import Vision

struct SelectedRegion {
    let rect: CGRect
    let displayID: CGDirectDisplayID
}

struct CaptureTarget {
    let region: SelectedRegion
    let windowID: CGWindowID
    let processID: pid_t
    let windowFrame: CGRect
    let filter: SCContentFilter
    let configuration: SCStreamConfiguration

    static func bind(_ region: SelectedRegion) async throws -> CaptureTarget {
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            throw screenAccessError(error)
        }
        guard let display = content.displays.first(where: { $0.displayID == region.displayID }),
              display.frame.contains(region.rect) else {
            throw CaptureFailure(message: "选区必须完整位于同一块屏幕内，请重新框选。")
        }
        let info = windowInfo()
        let center = CGPoint(x: region.rect.midX, y: region.rect.midY)
        guard let front = info.first(where: {
            windowLayer($0) == 0 && windowBounds($0)?.contains(center) == true
        }), let number = front[kCGWindowNumber as String] as? NSNumber,
              let window = content.windows.first(where: { $0.windowID == number.uint32Value }),
              let app = window.owningApplication,
              app.bundleIdentifier == "com.tencent.xinWeChat" || app.bundleIdentifier == "com.tencent.WeChat",
              window.frame.contains(region.rect) else {
            throw CaptureFailure(message: "请把微信聊天窗口放在前台，并只框选同一个微信窗口内的聊天记录区域。")
        }
        let filter = SCContentFilter(display: display, including: [window])
        let configuration = SCStreamConfiguration()
        configuration.sourceRect = CaptureGeometry.localRect(region.rect, in: display.frame)
        let scale = CGFloat(filter.pointPixelScale)
        configuration.width = max(1, Int((region.rect.width * scale).rounded()))
        configuration.height = max(1, Int((region.rect.height * scale).rounded()))
        configuration.showsCursor = false
        configuration.capturesAudio = false
        configuration.ignoreShadowsDisplay = true
        configuration.shouldBeOpaque = true
        configuration.captureResolution = .best
        return CaptureTarget(region: region, windowID: window.windowID, processID: app.processID,
                             windowFrame: window.frame, filter: filter, configuration: configuration)
    }

    func validate() throws {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == processID else {
            throw CaptureFailure(message: "微信已失去前台焦点，采集已停止。请回到原聊天窗口后重新开始。")
        }
        let info = Self.windowInfo()
        guard let index = info.firstIndex(where: {
            ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value == windowID
        }), let current = Self.windowBounds(info[index]),
              abs(current.minX - windowFrame.minX) < 1,
              abs(current.minY - windowFrame.minY) < 1,
              abs(current.width - windowFrame.width) < 1,
              abs(current.height - windowFrame.height) < 1 else {
            throw CaptureFailure(message: "目标窗口已移动、缩放或关闭，采集已停止。请重新框选。")
        }
        let blocker = info.prefix(index).first { item in
            let pid = (item[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value
            let bundleID = pid.flatMap { NSRunningApplication(processIdentifier: $0)?.bundleIdentifier }
            return Self.blocksRegion(item, ownerBundleID: bundleID, region: region.rect,
                                     displayFrame: CGDisplayBounds(region.displayID))
        }
        if let blocker {
            let owner = blocker[kCGWindowOwnerName as String] as? String ?? "其他应用"
            throw CaptureFailure(message: "“\(owner)”的窗口或弹窗遮挡了选区，采集已停止。请移开遮挡后重新开始。")
        }
    }

    static func blocksRegion(_ item: [String: Any], ownerBundleID: String?,
                             region: CGRect, displayFrame: CGRect) -> Bool {
        guard (item[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1 > 0,
              windowLayer(item) >= 0, let bounds = windowBounds(item) else { return false }
        // Dock can report a screen-sized surface even when most of it is transparent.
        // Keep normal Dock panels and every other overlapping window in the check.
        if ownerBundleID == "com.apple.dock",
           windowLayer(item) == Int(CGWindowLevelForKey(.dockWindow)),
           bounds == displayFrame { return false }
        let intersection = bounds.intersection(region)
        return !intersection.isNull && intersection.width > 4 && intersection.height > 4
    }

    func screenshot() async throws -> CGImage {
        try validate()
        do {
            return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        } catch {
            throw Self.screenAccessError(error)
        }
    }

    static func screenAccessError(_ error: Error) -> Error {
        let failure = error as NSError
        guard failure.domain == SCStreamErrorDomain,
              failure.code == SCStreamError.Code.userDeclined.rawValue else { return error }
        return CaptureFailure(message: "系统未允许当前程序读取屏幕。请在系统设置 → 隐私与安全性 → 屏幕与系统音频录制中授权。\n\n若开关已打开，点击“授权后重启工具”；仍无效时移除旧条目，再用“+”添加当前程序：\n"
            + Bundle.main.bundleURL.path + "\n\n本机截图 API 返回拒绝访问，并非微信窗口选择错误。")
    }

    @MainActor
    func scroll(up: Bool, checkStop: () throws -> Void) async throws {
        try checkStop()
        try validate()
        guard AXIsProcessTrusted() else {
            throw CaptureFailure(message: "辅助功能权限已失效，采集已停止。请重新授权。")
        }
        let point = CGPoint(x: region.rect.midX + CGFloat.random(in: -8...8),
                            y: region.rect.midY + CGFloat.random(in: -8...8))
        let source = CGEventSource(stateID: .hidSystemState)
        guard let move = CGEvent(mouseEventSource: source, mouseType: .mouseMoved,
                                 mouseCursorPosition: point, mouseButton: .left) else {
            throw CaptureFailure(message: "无法创建鼠标移动事件。请检查辅助功能权限。")
        }
        move.post(tap: .cghidEventTap)
        try await Task.sleep(nanoseconds: UInt64(Double.random(in: 0.12...0.30) * 1_000_000_000))

        // Vary the pace while keeping exactly half a screen of total movement.
        for pulse in ScrollRhythm.pulses(distance: Int32(region.rect.height * 0.5)) {
            try checkStop()
            try validate()
            // validate() checks the foreground window and overlapping windows.
            // AX hit-testing is not a prerequisite for delivering wheel events:
            // a custom chat view may not expose an accessible element at this point.
            guard let wheel = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 1,
                                      wheel1: pulse.pixels * (up ? 1 : -1), wheel2: 0, wheel3: 0) else {
                throw CaptureFailure(message: "无法创建鼠标滚动事件。请检查辅助功能权限。")
            }
            wheel.location = point
            wheel.post(tap: .cghidEventTap)
            try await Task.sleep(nanoseconds: UInt64(pulse.delaySeconds * 1_000_000_000))
        }
    }

    static func windowInfo() -> [[String: Any]] {
        (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]]) ?? []
    }

    static func windowBounds(_ info: [String: Any]) -> CGRect? {
        guard let dictionary = info[kCGWindowBounds as String] as? NSDictionary else { return nil }
        return CGRect(dictionaryRepresentation: dictionary)
    }

    static func windowLayer(_ info: [String: Any]) -> Int {
        (info[kCGWindowLayer as String] as? NSNumber)?.intValue ?? -1
    }
}

enum ImageAnalysis {
    static func signature(_ image: CGImage) throws -> FrameSignature {
        let width = 384
        let height = max(64, min(1536, Int(Double(image.height) / Double(image.width) * Double(width))))
        var pixels = [UInt8](repeating: 0, count: width * height)
        // Ignore the scrollbar and a few pixels of border, while retaining chat text.
        let inset = CGFloat(max(1, image.width / 120))
        guard let cropped = image.cropping(to: CGRect(x: inset, y: 2,
              width: CGFloat(image.width) - inset * 2, height: CGFloat(image.height) - 4)) else {
            throw CaptureFailure(message: "截图尺寸无效，请重新框选更大的聊天区域。")
        }
        let success = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .low
            context.draw(cropped, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard success else { throw CaptureFailure(message: "无法比较截图。") }
        return FrameSignature(pixels: pixels)
    }

    static func recognize(_ image: CGImage) throws -> [OCRLine] {
        let pixels = MessagePixels(image)
        let pictures = pixels.pictureMessages()
        let pictureBoxes = pictures.map { pixels.rect($0) }
        let emojis = pixels.emojis().filter { emoji in
            !pictureBoxes.contains { $0.intersects(emoji) }
        }
        let masks = emojis
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        let supported = try request.supportedRecognitionLanguages()
        request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"].filter { supported.contains($0) }
        request.usesLanguageCorrection = true
        request.minimumTextHeight = 0.004
        try VNImageRequestHandler(cgImage: masks.isEmpty ? image : (pixels.masking(masks) ?? image), options: [:]).perform([request])
        var lines = (request.results ?? []).flatMap { observation -> [OCRLine] in
            guard let candidate = observation.topCandidates(1).first else { return [] }
            let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return [] }
            let box = observation.boundingBox
            let inline = emojis.filter {
                abs($0.midY / Double(image.height) - (1-box.midY)) < box.height * 0.8 &&
                $0.midX / Double(image.width) > box.minX && $0.midX / Double(image.width) < box.maxX
            }
            if !inline.isEmpty {
                // Vision can bridge a masked emoji. Character boxes retain the
                // insertion position without guessing it from string length.
                var pieces: [OCRLine] = []
                for index in candidate.string.indices {
                    let end = candidate.string.index(after: index)
                    guard let character = try? candidate.boundingBox(for: index..<end) else { continue }
                    let b = character.boundingBox
                    pieces.append(OCRLine(text: String(candidate.string[index]), confidence: candidate.confidence,
                        x: b.minX, y: 1-b.maxY, width: b.width, height: b.height))
                }
                return pieces
            }
            return [OCRLine(text: text, confidence: candidate.confidence, x: box.minX, y: 1 - box.maxY,
                           width: box.width, height: box.height)]
        }
        lines += emojis.map { box in
            OCRLine(text: "[呲牙]", confidence: 1, x: box.minX / Double(image.width),
                y: box.minY / Double(image.height), width: box.width / Double(image.width),
                height: box.height / Double(image.height))
        }
        // Keep OCR inside each picture attached to its marker, never as separate speech.
        let pictureMessages = pictures.map { picture -> OCRLine in
            let box = pixels.rect(picture)
            let text = lines.filter { box.intersects(pixels.rect($0)) }
                .sorted { $0.y == $1.y ? $0.x < $1.x : $0.y < $1.y }
                .map(\.text).joined(separator: " ")
            return OCRLine(text: text.isEmpty ? "[图片]" : "[图片] " + text,
                confidence: picture.confidence, x: picture.x, y: picture.y,
                width: picture.width, height: picture.height, speaker: picture.speaker)
        }
        lines = lines.filter { line in
            !pictureBoxes.contains { $0.intersects(pixels.rect(line)) }
        }
        lines = pixels.filterQuotes(lines + pictureMessages)
        // First order vertically, then sort each visual row from left to right.
        // Grouping avoids a non-transitive comparator for almost-equal y values.
        let ordered = lines.sorted { $0.y < $1.y }
        var rows: [[OCRLine]] = []
        for line in ordered {
            if let last = rows.last, let first = last.first,
               abs((line.y + line.height / 2) - (first.y + first.height / 2))
                < min(line.height, first.height) * 0.45 {
                rows[rows.count - 1].append(line)
            } else {
                rows.append([line])
            }
        }
        let orderedLines = rows.flatMap { row -> [OCRLine] in
            let sorted = row.sorted { $0.x < $1.x }
            guard sorted.contains(where: { $0.text == "[呲牙]" }), let first = sorted.first else { return sorted }
            var groups: [[OCRLine]] = [[first]]
            for line in sorted.dropFirst() {
                let previous = groups[groups.count-1].last!
                let gap = (line.x-previous.x-previous.width)*Double(image.width)
                if gap > max(line.height,previous.height)*Double(image.height)*1.5 { groups.append([line]) }
                else { groups[groups.count-1].append(line) }
            }
            return groups.map { group in
                let left=group.map(\.x).min()!, top=group.map(\.y).min()!
                let right=group.map { $0.x+$0.width }.max()!, bottom=group.map { $0.y+$0.height }.max()!
                return OCRLine(text: group.map(\.text).joined().trimmingCharacters(in: .whitespaces), confidence: 1,
                    x:left, y:top, width:right-left, height:bottom-top,
                    speaker: group.contains(where: { $0.speaker == .myself }) ? .myself : nil)
            }
        }
        return ChatLayout.assigningSpeakers(ShareCards.collapse(orderedLines))
    }

}
