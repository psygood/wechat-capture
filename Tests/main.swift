import AppKit
import Foundation
import ScreenCaptureKit

var failures = 0
var checks = 0
func check(_ condition: @autoclosure () -> Bool, _ name: String) {
    checks += 1
    if !condition() {
        failures += 1
        print("FAIL: " + name)
    }
}

func line(_ text: String, _ y: Double, x: Double = 0.1) -> OCRLine {
    OCRLine(text: text, confidence: 0.98, x: x, y: y, width: 0.4, height: 0.03)
}

check(line("你好", 0.2).transcriptText == "【对方】你好", "label left-side messages")
check(line("收到", 0.2, x: 0.55).transcriptText == "【自己】收到", "label right-side messages")
check(line("昨天 12:30", 0.2, x: 0.3).transcriptText == "昨天 12:30", "centered timestamp has no speaker")
check(line("12:30", 0.2).transcriptText == "【对方】12:30", "time sent as left message still has speaker")
check(OCRLine(text: "右侧较长消息", confidence: 1, x: 0.3, y: 0.2, width: 0.65, height: 0.03)
    .transcriptText == "【自己】右侧较长消息", "right-aligned long line crossing center remains self")
check(line("你好", 0.2).matchKey == line("你好", 0.2, x: 0.55).matchKey,
      "formatting leaves OCR text unchanged for geometric overlap matching")

let cardLines = [
    OCRLine(text: "（ 周末户外活动攻略|3天完", confidence: 1, x: 0.167, y: 0.214, width: 0.742, height: 0.099),
    OCRLine(text: "整日程", confidence: 1, x: 0.168, y: 0.335, width: 0.141, height: 0.082),
    OCRLine(text: "@示例账号|本地生活资讯", confidence: 1, x: 0.171, y: 0.467, width: 0.543, height: 0.071),
    OCRLine(text: "的笔记", confidence: 1, x: 0.171, y: 0.560, width: 0.118, height: 0.071),
    OCRLine(text: "107人分享", confidence: 1, x: 0.168, y: 0.654, width: 0.194, height: 0.071),
    OCRLine(text: "小红书", confidence: 1, x: 0.168, y: 0.791, width: 0.122, height: 0.071)]
let expectedCard = "【自己】分享：周末户外活动攻略|3天完整日程"
let collapsedCard = ChatLayout.assigningSpeakers(ShareCards.collapse(cardLines))
check(collapsedCard.count == 1 && collapsedCard[0].transcriptText == expectedCard,
      "collapse wrapped share title and discard author, count and brand")
let thumbnail = OCRLine(text: "缩略图中的文字", confidence: 1, x: 0.80, y: 0.53, width: 0.10, height: 0.02)
check(ShareCards.collapse(cardLines + [thumbnail]).count == 1, "discard OCR from card thumbnail")
let beforeCard = line("前面的普通聊天", 0.03)
let afterCard = line("后面的普通聊天", 0.94)
let neighbours = ShareCards.collapse([beforeCard] + cardLines + [afterCard])
check(neighbours.count == 3 && neighbours.first?.text == beforeCard.text && neighbours.last?.text == afterCard.text,
      "preserve normal messages before and after share card")
check(ShareCards.collapse([line("小红书", 0.3)]).first?.text == "小红书", "brand mention alone is not a card")
check(ShareCards.collapse(Array(cardLines.dropLast())).count == 5, "incomplete card does not trigger destructive filtering")
let leftCard = cardLines.map { OCRLine(text: $0.text, confidence: $0.confidence, x: $0.x - 0.15,
                                     y: $0.y, width: $0.width, height: $0.height) }
check(ChatLayout.assigningSpeakers(ShareCards.collapse(leftCard)).first?.transcriptText.hasPrefix("【对方】分享：") == true,
      "preserve sender for left share card")
if CommandLine.arguments.count > 2 {
    let sample = NSBitmapImageRep(data: try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2])))!
    let recognizedCard = try ImageAnalysis.recognize(sample.cgImage!)
    check(recognizedCard.count == 1 && recognizedCard[0].transcriptText.hasPrefix("【自己】分享："),
          "actual share screenshot produces one labeled card title")
    print("Share card OCR: " + recognizedCard.map(\.transcriptText).joined(separator: "\n"))
}

check(ScrollRhythm.pulses(distance: 0).isEmpty, "zero distance sends no pulses")
for distance: Int32 in [1, 80, 334, 1000] {
    let pulses = ScrollRhythm.pulses(distance: distance)
    check(pulses.reduce(Int32(0)) { $0 + $1.pixels } == distance,
          "random rhythm preserves exact scroll distance and page overlap")
    check(pulses.allSatisfy { (1...28).contains($0.pixels) && (0.035...0.075).contains($0.delaySeconds) },
          "pulse size and wait stay bounded for cancellation and controlled scrolling")
}
let eased = ScrollRhythm.pulses(distance: 1000)
check(eased.first!.pixels <= 10 && eased.map(\.pixels).max()! >= 20,
      "scroll accelerates beyond the slow initial pulse")
check((0..<100).allSatisfy { _ in (2...3).contains(ScrollRhythm.pause(minimum: 2)) },
      "random page wait never undercuts configured loading time")

let wrapped = ChatLayout.assigningSpeakers([
    OCRLine(text: "这个项目的准备工作还有很多", confidence: 1, x: 0.30, y: 0.2, width: 0.62, height: 0.03),
    OCRLine(text: "需要认真核对", confidence: 1, x: 0.30, y: 0.24, width: 0.18, height: 0.03),
    OCRLine(text: "明天再讨论", confidence: 1, x: 0.08, y: 0.33, width: 0.30, height: 0.03)])
check(wrapped[0].speaker == .myself && wrapped[1].speaker == .myself,
      "short left-of-center continuation inherits right message speaker")
check(wrapped[2].speaker == .other, "next opposite speaker is not joined to wrapped message")
let separate = ChatLayout.assigningSpeakers([
    OCRLine(text: "长消息", confidence: 1, x: 0.30, y: 0.1, width: 0.62, height: 0.03),
    OCRLine(text: "独立消息", confidence: 1, x: 0.30, y: 0.4, width: 0.18, height: 0.03)])
check(separate[1].speaker == .other, "large vertical gap breaks continuation group")
let dated = ChatLayout.assigningSpeakers([line("你好", 0.1, x: 0.55), line("昨天 12:30", 0.2, x: 0.3)])
check(dated[1].speaker == nil && dated[1].transcriptText == "昨天 12:30", "date separator breaks speaker grouping")
check(!TranscriptMerger.samePage([line("好", 0.1)], [line("好", 0.4)]), "same words at new location are not a stationary page")
check(!TranscriptMerger.samePage([line("好", 0.1)], [line("不好", 0.1)]), "changed text is never a duplicate page")
check(!TranscriptMerger.samePage([], []), "blank OCR cannot establish a stationary boundary")
var stationary = TranscriptMerger()
_ = stationary.append(wrapped)
check((0..<100).allSatisfy { _ in stationary.append(wrapped).added.isEmpty }, "100 stationary captures add no duplicate text")

var merger = TranscriptMerger()
let first = merger.append([line("第一条", 0.1), line("第二条", 0.5), line("第三条", 0.8)])
check(first.added.count == 3 && first.overlap == 0, "retain first page")
let second = merger.append([line("第二条", 0.1), line("第三条", 0.4), line("第四条", 0.8)])
check(second.overlap == 2 && second.added.map(\.text) == ["第四条"], "merge consecutive spatially aligned overlap")
check(!second.needsReview, "unambiguous overlap")

var repeats = TranscriptMerger()
check(repeats.append([line("收到", 0.2), line("收到", 0.7)]).added.count == 2, "preserve two real repeated messages on first page")
let repeated = repeats.append([line("收到", 0.2), line("收到", 0.7)])
check(repeated.added.isEmpty, "skip repeated capture of identical page")
var single = TranscriptMerger()
_ = single.append([line("好", 0.7)])
let short = single.append([line("好", 0.2), line("下一条", 0.7)])
check(short.overlap == 0 && short.added.count == 2 && short.needsReview, "preserve ambiguous single short overlap")
var long = TranscriptMerger()
_ = long.append([line("这是一条用于测试的较长聊天消息", 0.7)])
check(long.append([line("这是一条用于测试的较长聊天消息", 0.2), line("后续", 0.7)]).overlap == 1,
      "merge a long line with spatial evidence")
var inconsistent = TranscriptMerger()
_ = inconsistent.append([line("甲", 0.5), line("乙", 0.8)])
check(inconsistent.append([line("甲", 0.1), line("乙", 0.2)]).overlap == 0, "reject inconsistent displacement")
var edited = TranscriptMerger()
_ = edited.append([line("你好世界", 0.7)])
check(edited.append([line("你好世畀", 0.2)]).added.count == 1, "retain OCR variations for review")
var blank = TranscriptMerger()
check(blank.append([]).needsReview, "flag empty OCR for review")
check(blank.append([line("后来出现的内容", 0.4)]).added.count == 1, "retain content after blank OCR")

var boundary = BoundaryTracker(required: 3)
for _ in 0..<2 { check(!boundary.observe(same: true), "no early boundary") }
check(!boundary.observe(same: false) && boundary.unchanged == 0, "reset boundary after new content")
for _ in 0..<2 { _ = boundary.observe(same: true) }
check(boundary.observe(same: true), "boundary after three stationary checks")

let boundaryPage = (0..<5).map { line("这是第\($0)条聊天内容", Double($0)*0.15+0.1) }
var noisyBoundaryPage = boundaryPage
noisyBoundaryPage[2] = line("这是第2条聊天内客",0.4)
check(ScrollBoundary.stationary(boundaryPage,noisyBoundaryPage), "one unstable OCR line does not cause endless scrolling")
let movedBoundaryPage = boundaryPage.map { OCRLine(text:$0.text,confidence:1,x:$0.x,y:$0.y+0.03,width:$0.width,height:$0.height) }
check(!ScrollBoundary.stationary(boundaryPage,movedBoundaryPage), "same text moving on screen is not a boundary")
check(!ScrollBoundary.stationary([],[]), "empty OCR does not prove a boundary")
check(!ScrollBoundary.stationary(boundaryPage,Array(boundaryPage.prefix(2))), "insufficient shared anchors cannot prove a boundary")
check(!ScrollBoundary.stationary(boundaryPage,boundaryPage + [line("加载出的新消息",0.9),line("另一条新消息",0.95)]), "loaded history cancels stationary detection")

let white = FrameSignature(pixels: [UInt8](repeating: 255, count: 10000))
check(white.isSame(as: white), "same image fingerprint")
var changed = white.pixels
for index in 0..<16 { changed[index] = 10 }
check(!white.isSame(as: FrameSignature(pixels: changed)), "small new text changes fingerprint")
check(!FrameSignature(pixels: []).isSame(as: FrameSignature(pixels: [])), "invalid fingerprint never implies end")

check(CaptureGeometry.quartzRect(fromAppKit: CGRect(x: 10, y: 100, width: 300, height: 200), primaryHeight: 900)
      == CGRect(x: 10, y: 600, width: 300, height: 200), "primary display coordinates")
check(CaptureGeometry.quartzRect(fromAppKit: CGRect(x: -1000, y: 1000, width: 300, height: 200), primaryHeight: 900)
      == CGRect(x: -1000, y: -300, width: 300, height: 200), "secondary display above and to left")
check(CaptureGeometry.localRect(CGRect(x: -900, y: -200, width: 300, height: 200),
      in: CGRect(x: -1200, y: -400, width: 1200, height: 900))
      == CGRect(x: 300, y: 200, width: 300, height: 200), "display-local capture coordinates")

let deniedScreen = NSError(domain: SCStreamErrorDomain, code: SCStreamError.Code.userDeclined.rawValue)
let displayFrame = CGRect(x: 0, y: 0, width: 1792, height: 1120)
let chatRegion = CGRect(x: 100, y: 100, width: 500, height: 600)
func windowItem(_ bounds: CGRect, layer: Int = 0, alpha: Double = 1) -> [String: Any] {
    [kCGWindowBounds as String: bounds.dictionaryRepresentation,
     kCGWindowLayer as String: layer, kCGWindowAlpha as String: alpha]
}
let dockSurface = windowItem(displayFrame, layer: Int(CGWindowLevelForKey(.dockWindow)))
check(!CaptureTarget.blocksRegion(dockSurface, ownerBundleID: "com.apple.dock",
                                 region: chatRegion, displayFrame: displayFrame), "ignore screen-sized Dock surface")
check(CaptureTarget.blocksRegion(dockSurface, ownerBundleID: "com.example.overlay",
                                region: chatRegion, displayFrame: displayFrame), "do not exempt other full-screen overlays")
check(CaptureTarget.blocksRegion(windowItem(chatRegion, layer: Int(CGWindowLevelForKey(.dockWindow))),
                                ownerBundleID: "com.apple.dock", region: chatRegion, displayFrame: displayFrame),
      "retain visible Dock panel obstruction")
check(CaptureTarget.blocksRegion(windowItem(displayFrame), ownerBundleID: "com.apple.dock",
                                region: chatRegion, displayFrame: displayFrame), "Dock exemption requires Dock layer")
check(CaptureTarget.blocksRegion(windowItem(CGRect(x: 200, y: 200, width: 100, height: 100)),
                                ownerBundleID: "com.tencent.xinWeChat", region: chatRegion, displayFrame: displayFrame),
      "retain WeChat popup obstruction")
check(!CaptureTarget.blocksRegion(windowItem(chatRegion, alpha: 0), ownerBundleID: "com.example.app",
                                 region: chatRegion, displayFrame: displayFrame), "ignore fully transparent window")
check(!CaptureTarget.blocksRegion(windowItem(CGRect(x: 1000, y: 100, width: 100, height: 100)),
                                 ownerBundleID: "com.example.app", region: chatRegion, displayFrame: displayFrame),
      "ignore windows outside chat region")
check(CaptureTarget.blocksRegion(dockSurface, ownerBundleID: nil,
                                region: chatRegion, displayFrame: displayFrame), "unknown owner remains conservative")
check(CaptureTarget.screenAccessError(deniedScreen).localizedDescription.contains("读取屏幕"),
      "screen denial explains screen permission separately")
let otherCaptureError = NSError(domain: SCStreamErrorDomain, code: SCStreamError.Code.noDisplayList.rawValue)
let preservedCaptureError = CaptureTarget.screenAccessError(otherCaptureError) as NSError
check(preservedCaptureError.domain == otherCaptureError.domain && preservedCaptureError.code == otherCaptureError.code,
      "non-permission capture errors retain their cause")
let otherDomainError = NSError(domain: NSCocoaErrorDomain, code: SCStreamError.Code.userDeclined.rawValue)
check((CaptureTarget.screenAccessError(otherDomainError) as NSError).domain == NSCocoaErrorDomain,
      "permission error mapping checks the error domain")

do {
    let artifacts = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    try FileManager.default.createDirectory(at: artifacts, withIntermediateDirectories: true)
    guard let context = CGContext(data: nil, width: 1200, height: 600, bitsPerComponent: 8,
        bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        fatalError("Cannot create test bitmap")
    }
    context.setFillColor(NSColor.white.cgColor)
    context.fill(CGRect(x: 0, y: 0, width: 1200, height: 600))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    let attributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 38), .foregroundColor: NSColor.black
    ]
    ("今天下午三点开会" as NSString).draw(at: CGPoint(x: 80, y: 460), withAttributes: attributes)
    ("收到，我会准时参加" as NSString).draw(at: CGPoint(x: 80, y: 330), withAttributes: attributes)
    ("Meeting starts at 3 PM" as NSString).draw(at: CGPoint(x: 80, y: 200), withAttributes: attributes)
    NSGraphicsContext.restoreGraphicsState()
    let image = context.makeImage()!
    let signature = try ImageAnalysis.signature(image)
    let sameSignature = try ImageAnalysis.signature(image)
    check(signature.isSame(as: sameSignature), "actual bitmap fingerprint is deterministic")
    let lines = try ImageAnalysis.recognize(image)
    let recognized = lines.map(\.text).joined(separator: "\n")
    print("Synthetic OCR:\n" + recognized)
    check(recognized.contains("今天下午"), "Vision recognizes Chinese first line")
    check(recognized.contains("准时参加"), "Vision recognizes Chinese response")
    check(recognized.contains("Meeting"), "Vision recognizes English")
    check(lines.count >= 3 && lines.first?.text.contains("今天下午") == true, "OCR output follows screen order")

    context.setFillColor(NSColor.white.cgColor)
    context.fill(CGRect(x: 0, y: 0, width: 1200, height: 600))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    ("这个项目的准备工作还有很多" as NSString).draw(at: CGPoint(x: 400, y: 460), withAttributes: attributes)
    ("需要认真核对" as NSString).draw(at: CGPoint(x: 400, y: 410), withAttributes: attributes)
    ("明天再讨论" as NSString).draw(at: CGPoint(x: 80, y: 300), withAttributes: attributes)
    NSGraphicsContext.restoreGraphicsState()
    let wrappedOCR = try ImageAnalysis.recognize(context.makeImage()!)
    check(wrappedOCR.first(where: { $0.text.contains("认真核对") })?.speaker == .myself,
          "actual Vision OCR assigns right-message continuation to self")
    check(wrappedOCR.first(where: { $0.text.contains("明天再讨论") })?.speaker == .other,
          "actual Vision OCR keeps following left reply separate")

    let options = RunOptions(waitSeconds: 1.2, maxScrolls: 20, outputRoot: artifacts)
    let writer = try SessionWriter(options: options)
    check(!writer.hasText, "empty export is not reported as saved content")
    let newer = [line("乙", 0.1), line("丙", 0.4), line("丁", 0.8)]
    let older = [line("甲", 0.1), line("乙", 0.5), line("丙", 0.8)]
    try writer.saveSearch(lines: newer)
    try writer.saveSearch(lines: newer)
    check(writer.searchPageCount == 1, "duplicate search screen is not stored twice")
    check(writer.hasText, "search text is reported as saved content")
    var output = try String(contentsOf: writer.transcriptURL, encoding: .utf8)
    check(output == "【对方】乙\n【对方】丙\n【对方】丁\n", "persist text during search before any forward capture")
    try writer.saveSearch(lines: older)
    output = try String(contentsOf: writer.transcriptURL, encoding: .utf8)
    check(output == "【对方】甲\n【对方】乙\n【对方】丙\n【对方】丁\n", "reverse upward pages into chronological order and merge overlap")
    check(writer.searchPageCount == 2, "upward capture retains two distinct screens")
    try writer.saveSearch(lines: older)
    output = try String(contentsOf: writer.transcriptURL, encoding: .utf8)
    check(output == "【对方】甲\n【对方】乙\n【对方】丙\n【对方】丁\n", "top confirmation keeps one chronological transcript")
    check(writer.searchPageCount == 2, "top confirmation does not add a duplicate page")
    let files = try FileManager.default.contentsOfDirectory(atPath: writer.directory.path)
    check(files == ["聊天记录.txt"], "export exactly one TXT with no images, JSON or per-page files")
    let ocrWriter = try SessionWriter(options: options)
    try ocrWriter.saveSearch(lines: lines)
    let ocrText = try String(contentsOf: ocrWriter.transcriptURL, encoding: .utf8)
    check(ocrText.contains("今天下午") && ocrText.contains("Meeting"), "persist actual Chinese and English OCR as UTF-8")
    check(ocrText == lines.map(\.transcriptText).joined(separator: "\n") + "\n", "preserve OCR line order without invented timestamps")
    print("Test artifacts: " + artifacts.path)
} catch {
    failures += 1
    print("FAIL: integration check: " + error.localizedDescription)
}

if CommandLine.arguments.count > 4 {
    let quote = NSBitmapImageRep(data: try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[3])))!.cgImage!
    let quoteText = try ImageAnalysis.recognize(quote).map(\.transcriptText)
    print("Quote sample: " + quoteText.joined(separator: "\n"))
    check(quoteText.count == 1 && quoteText[0].hasPrefix("【自己】") && !quoteText[0].contains("分享："),
          "real screenshot removes quoted sender, title and continuation")
    let emoji = NSBitmapImageRep(data: try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[4])))!.cgImage!
    let detected = MessagePixels(emoji).emojis()
    print("Emoji regions: \(detected)")
    check(detected.count == 1, "real screenshot detects one grinning WeChat emoji")
    let emojiText = try ImageAnalysis.recognize(emoji).map(\.transcriptText).joined()
    print("Emoji sample: " + emojiText)
    check(emojiText.contains("[呲牙]"), "actual Vision pipeline retains inline emoji")
    check(MessagePixels(quote).emojis().isEmpty, "card thumbnail and avatar are not grinning emoji")
    let scaledContext = CGContext(data: nil, width: emoji.width*2, height: emoji.height*2, bitsPerComponent: 8,
        bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    scaledContext.draw(emoji, in: CGRect(x: 0, y: 0, width: emoji.width*2, height: emoji.height*2))
    check(MessagePixels(scaledContext.makeImage()!).emojis().count == 1, "recognize emoji at doubled display scale")
    scaledContext.setFillColor(NSColor.white.cgColor)
    scaledContext.fill(CGRect(x:0,y:0,width:emoji.width*2,height:emoji.height*2))
    scaledContext.setFillColor(NSColor.yellow.cgColor)
    scaledContext.fillEllipse(in: CGRect(x:30,y:30,width:40,height:40))
    check(MessagePixels(scaledContext.makeImage()!).emojis().isEmpty, "a yellow circle is not labeled as a known emoji")
    let sentenceContext = CGContext(data:nil,width:600,height:100,bitsPerComponent:8,bytesPerRow:0,
        space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
    sentenceContext.setFillColor(NSColor(calibratedRed:158.0/255,green:242.0/255,blue:159.0/255,alpha:1).cgColor)
    sentenceContext.fill(CGRect(x:0,y:0,width:600,height:100))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext:sentenceContext,flipped:false)
    let attrs: [NSAttributedString.Key:Any] = [.font:NSFont.systemFont(ofSize:30),.foregroundColor:NSColor.black]
    ("周末" as NSString).draw(at:CGPoint(x:180,y:30),withAttributes:attrs)
    ("去转转" as NSString).draw(at:CGPoint(x:282,y:30),withAttributes:attrs)
    NSGraphicsContext.restoreGraphicsState()
    sentenceContext.draw(emoji.cropping(to:CGRect(x:15,y:13,width:34,height:35))!,in:CGRect(x:243,y:30,width:34,height:35))
    let sentenceText = try ImageAnalysis.recognize(sentenceContext.makeImage()!).map(\.transcriptText).joined()
    print("Inline emoji: " + sentenceText)
    check(sentenceText == "【自己】周末[呲牙]去转转", "emoji is inserted between the correct surrounding words")

    let quoteContext = CGContext(data: nil, width: quote.width, height: quote.height, bitsPerComponent: 8,
        bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    quoteContext.draw(quote, in: CGRect(x:0,y:0,width:quote.width,height:quote.height))
    quoteContext.setFillColor(NSColor(calibratedWhite:250.0/255,alpha:1).cgColor)
    quoteContext.fill(CGRect(x:692,y:0,width:12,height:quote.height))
    let withoutRule = try ImageAnalysis.recognize(quoteContext.makeImage()!)
    check(withoutRule.count > quoteText.count, "gray text with a colon alone is not discarded")

}

if CommandLine.arguments.count > 5 {
    let photo = NSBitmapImageRep(data:try Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments[5])))!.cgImage!
    let pictureLines = MessagePixels(photo).pictureMessages()
    print("Picture regions: \(pictureLines)")
    check(pictureLines.count == 1 && pictureLines.first?.speaker == .other, "detect incoming photograph using neighboring avatar")
    let text = try ImageAnalysis.recognize(photo).map(\.transcriptText)
    print("Picture OCR: " + text.joined(separator:"\n"))
    check(text.count == 1 && text[0].hasPrefix("【对方】[图片] "), "photo OCR stays in one marked picture message")
    check(text[0].count > "【对方】[图片] ".count, "photo text is retained after its picture marker")
    let mixed = CGContext(data:nil,width:photo.width,height:photo.height+120,bitsPerComponent:8,bytesPerRow:0,
        space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
    mixed.setFillColor(NSColor(calibratedWhite:250.0/255,alpha:1).cgColor)
    mixed.fill(CGRect(x:0,y:0,width:photo.width,height:photo.height+120))
    mixed.draw(photo,in:CGRect(x:0,y:120,width:photo.width,height:photo.height))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext:mixed,flipped:false)
    ("这道题怎么做" as NSString).draw(at:CGPoint(x:158,y:45),withAttributes:[.font:NSFont.systemFont(ofSize:28),.foregroundColor:NSColor.black])
    NSGraphicsContext.restoreGraphicsState()
    let mixedLines = try ImageAnalysis.recognize(mixed.makeImage()!)
    check(mixedLines.contains(where: { $0.text.contains("这道题怎么做") }), "preserve ordinary text adjacent to a picture")
    check(mixedLines.filter { $0.text.hasPrefix("[图片]") }.count == 1, "photo detection remains stable when chat surrounds it")

}

print("\(checks) checks, \(failures) failures")
exit(failures == 0 ? 0 : 1)
