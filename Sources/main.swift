import AppKit
import ApplicationServices
import ScreenCaptureKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow!
    private let selector = RegionSelector()
    private var target: CaptureTarget?
    private var captureTask: Task<Void, Never>?
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var lastAccessibilityTrusted = false
    private var statusItem: NSStatusItem!
    private let menuStatus = NSMenuItem(title: "尚未开始", action: nil, keyEquivalent: "")
    private var pendingQuit = false
    private var outputRoot = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("WeChatCaptures", isDirectory: true)
    private var lastOutput: URL?

    private let permissionsLabel = NSTextField(wrappingLabelWithString: "")
    private let selectedLabel = NSTextField(wrappingLabelWithString: "尚未框选。先打开需要采集的微信聊天，再点击框选。")
    private let outputLabel = NSTextField(wrappingLabelWithString: "")
    private let progressLabel = NSTextField(wrappingLabelWithString: "准备就绪")
    private let waitField = NSTextField(string: "2.0")
    private let limitField = NSTextField(string: "2000")
    private let logView = NSTextView()
    private var startButton: NSButton!
    private var stopButton: NSButton!
    private var selectButton: NSButton!
    private var previewButton: NSButton!
    private var folderButton: NSButton!

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMenus()
        buildWindow()
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53, self?.captureTask != nil {
                self?.stopCapture()
                return nil
            }
            return event
        }
        refreshPermissions()
        showWindow()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if window != nil { refreshPermissions() }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if captureTask != nil {
            pendingQuit = true
            stopCapture()
            return .terminateLater
        }
        return .terminateNow
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    private func buildMenus() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "显示采集工具", action: #selector(showWindow), keyEquivalent: "0").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "退出", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)
        NSApp.mainMenu = main
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.title = "聊天采集"
        let statusMenu = NSMenu()
        menuStatus.isEnabled = false
        statusMenu.addItem(menuStatus)
        statusMenu.addItem(withTitle: "停止采集", action: #selector(stopCapture), keyEquivalent: "").target = self
        statusMenu.addItem(withTitle: "显示工具（采集中会先停止）", action: #selector(showWindow), keyEquivalent: "").target = self
        statusMenu.addItem(withTitle: "打开导出目录", action: #selector(openOutput), keyEquivalent: "").target = self
        statusMenu.addItem(.separator())
        statusMenu.addItem(withTitle: "退出", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        statusItem.menu = statusMenu
    }

    private func buildWindow() {
        window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 740, height: 650),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "微信聊天采集 1.16 · 本地 OCR"
        window.minSize = CGSize(width: 680, height: 620)
        window.isReleasedWhenClosed = false
        window.center()
        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 13
        root.translatesAutoresizingMaskIntoConstraints = false
        window.contentView!.addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: window.contentView!.leadingAnchor, constant: 24),
            root.trailingAnchor.constraint(equalTo: window.contentView!.trailingAnchor, constant: -24),
            root.topAnchor.constraint(equalTo: window.contentView!.topAnchor, constant: 22),
            root.bottomAnchor.constraint(equalTo: window.contentView!.bottomAnchor, constant: -20)
        ])
        let title = NSTextField(labelWithString: "把聊天记录，保存为一个文本文件。")
        title.font = .systemFont(ofSize: 23, weight: .semibold)
        root.addArrangedSubview(title)
        root.addArrangedSubview(NSTextField(wrappingLabelWithString:
            "框选微信的聊天记录区域，从当前位置向上滚动并识别中英文；确认到顶后自动停止并保存。采集时保持原窗口和聊天不变。"))
        permissionsLabel.textColor = .secondaryLabelColor
        root.addArrangedSubview(permissionsLabel)
        let permissionButton = button("1. 检查并申请权限", #selector(requestPermissions))
        selectButton = button("2. 框选聊天区域", #selector(selectRegion))
        previewButton = button("预览识别", #selector(preview))
        root.addArrangedSubview(row([permissionButton, selectButton, previewButton,
                                    button("授权后重启工具", #selector(restartApplication))]))
        root.addArrangedSubview(row([
            button("打开屏幕录制设置", #selector(openScreenCaptureSettings)),
            button("打开辅助功能设置", #selector(openAccessibilitySettings))
        ]))
        selectedLabel.textColor = .secondaryLabelColor
        root.addArrangedSubview(selectedLabel)
        waitField.widthAnchor.constraint(equalToConstant: 55).isActive = true
        limitField.widthAnchor.constraint(equalToConstant: 70).isActive = true
        root.addArrangedSubview(row([NSTextField(labelWithString: "页间最短等待（秒）"), waitField,
            NSTextField(labelWithString: "向上滚动页数上限"), limitField]))
        root.addArrangedSubview(NSTextField(wrappingLabelWithString:
            "1 页滚动约半屏；只向上滚动。滚动速度变化，页间等待为设置值的 1–1.5 倍。"))
        folderButton = button("选择导出文件夹", #selector(chooseOutput))
        root.addArrangedSubview(row([folderButton, button("打开导出目录", #selector(openOutput))]))
        outputLabel.stringValue = outputRoot.path
        outputLabel.font = .systemFont(ofSize: 11)
        outputLabel.textColor = .secondaryLabelColor
        root.addArrangedSubview(outputLabel)
        startButton = button("3. 开始采集", #selector(startCapture))
        startButton.bezelColor = .systemGreen
        stopButton = button("停止并保留结果", #selector(stopCapture))
        stopButton.isEnabled = false
        root.addArrangedSubview(row([startButton, stopButton]))
        progressLabel.font = .systemFont(ofSize: 13, weight: .medium)
        root.addArrangedSubview(progressLabel)
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        logView.isEditable = false
        logView.isSelectable = true
        logView.isRichText = false
        logView.font = .systemFont(ofSize: 12)
        logView.autoresizingMask = [.width]
        logView.textContainer?.widthTracksTextView = true
        logView.isHorizontallyResizable = false
        logView.isVerticallyResizable = true
        scroll.documentView = logView
        root.addArrangedSubview(scroll)
        scroll.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 100).isActive = true
        scroll.setContentHuggingPriority(.defaultLow, for: .vertical)
        let footer = NSTextField(wrappingLabelWithString:
            "停止：Esc，或将鼠标移到任一屏幕左上角。\n仅导出一个 TXT，按聊天顺序保存文本：右侧【自己】、左侧【对方】，不保存图片。画面边界为启发式判断，请核对首尾。")
        footer.font = .systemFont(ofSize: 11)
        footer.textColor = .secondaryLabelColor
        root.addArrangedSubview(footer)
        for case let label as NSTextField in root.arrangedSubviews {
            label.widthAnchor.constraint(lessThanOrEqualTo: root.widthAnchor).isActive = true
        }
    }

    private func button(_ title: String, _ action: Selector) -> NSButton {
        let control = NSButton(title: title, target: self, action: action)
        control.bezelStyle = .rounded
        return control
    }

    private func row(_ views: [NSView]) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.spacing = 10
        return stack
    }

    private func refreshPermissions() {
        let trusted = AXIsProcessTrusted()
        permissionsLabel.stringValue = "屏幕录制预检：\(CGPreflightScreenCaptureAccess() ? "已允许" : "未通过，框选时实际检查")    自动滚动权限：\(trusted ? "已允许" : "未生效或未授权")"
        if trusted && (!lastAccessibilityTrusted || globalMonitor == nil) {
            if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
            globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
                if event.keyCode == 53 {
                    Task { @MainActor in self?.stopCapture() }
                }
            }
        }
        lastAccessibilityTrusted = trusted
    }

    @objc private func requestPermissions() {
        if !CGPreflightScreenCaptureAccess() { _ = CGRequestScreenCaptureAccess() }
        if !AXIsProcessTrusted() {
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
        }
        refreshPermissions()
        appendLog(permissionsLabel.stringValue + "\n当前程序：" + Bundle.main.bundleURL.path
            + "\n屏幕录制用于截图，辅助功能只用于自动滚动。打开权限后点“授权后重启工具”；关闭窗口不会退出程序。")
        if !CGPreflightScreenCaptureAccess() {
            openPrivacySettings(anchor: "Privacy_ScreenCapture", name: "屏幕录制")
        } else if !AXIsProcessTrusted() {
            openPrivacySettings(anchor: "Privacy_Accessibility", name: "辅助功能")
        }
    }

    @objc private func openScreenCaptureSettings() {
        openPrivacySettings(anchor: "Privacy_ScreenCapture", name: "屏幕录制")
    }

    @objc private func openAccessibilitySettings() {
        openPrivacySettings(anchor: "Privacy_Accessibility", name: "辅助功能")
    }

    private func openPrivacySettings(anchor: String, name: String) {
        guard let url = URL(string:
            "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?" + anchor),
              NSWorkspace.shared.open(url) else {
            appendLog("无法打开“\(name)”设置。请手动进入：系统设置 → 隐私与安全性 → \(name)。")
            return
        }
        appendLog("已打开“\(name)”设置。请允许 WeChatCapture.app，然后回到工具查看状态。")
    }

    private func requireAccessibility() -> Bool {
        refreshPermissions()
        guard AXIsProcessTrusted() else {
            showError("自动滚动需要“辅助功能”权限，当前进程尚未获得此权限。框选和预览不需要这项权限。\n\n如果开关已打开，请点击“授权后重启工具”。仍无效时，在系统设置 → 隐私与安全性 → 辅助功能中移除旧条目，再用“+”添加当前程序：\n" + Bundle.main.bundleURL.path)
            return false
        }
        return true
    }

    @objc private func restartApplication() {
        guard captureTask == nil else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { [weak self] _, error in
            Task { @MainActor in
                if let error {
                    self?.showError("无法重启：" + error.localizedDescription)
                } else {
                    NSApp.terminate(nil)
                }
            }
        }
    }

    @objc private func selectRegion() {
        guard captureTask == nil else { return }
        refreshPermissions()
        guard let wechat = NSWorkspace.shared.runningApplications.first(where: {
            $0.bundleIdentifier == "com.tencent.xinWeChat" || $0.bundleIdentifier == "com.tencent.WeChat"
        }) else {
            showError("请先打开微信，并进入要采集的聊天或聊天记录窗口。")
            return
        }
        window.orderOut(nil)
        wechat.activate(options: [])
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 400_000_000)
            selector.show { [weak self] region in
                guard let self else { return }
                Task { @MainActor in
                    if let region {
                        do {
                            self.target = try await CaptureTarget.bind(region)
                            self.selectedLabel.stringValue = String(format:
                                "已框选 %.0f × %.0f 点。请先预览识别，确认没有标题、输入框或侧栏。",
                                region.rect.width, region.rect.height)
                        } catch {
                            self.target = nil
                            self.showError(error.localizedDescription)
                        }
                    }
                    self.showWindow()
                }
            }
        }
    }

    @objc private func chooseOutput() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            outputRoot = url
            outputLabel.stringValue = url.path
        }
    }

    @objc private func preview() {
        guard captureTask == nil, let target else {
            if self.target == nil { showError("请先框选聊天区域。") }
            return
        }
        setRunning(true)
        window.orderOut(nil)
        NSRunningApplication(processIdentifier: target.processID)?.activate(options: [])
        captureTask = Task { @MainActor in
            defer { finishTask() }
            do {
                try await Task.sleep(nanoseconds: 800_000_000)
                let image = try await target.screenshot()
                let lines = try await Task.detached { try ImageAnalysis.recognize(image) }.value
                try Task.checkCancellation()
                appendLog("—— 预览识别（未滚动、未保存）——\n" + (lines.isEmpty ? "未识别到文字，请检查选区。" : lines.map(\.transcriptText).joined(separator: "\n")))
                progressLabel.stringValue = "预览完成，共识别 \(lines.count) 行。"
            } catch is CancellationError {
                progressLabel.stringValue = "预览已取消。"
            } catch {
                appendLog(error.localizedDescription)
                progressLabel.stringValue = "预览失败。"
            }
        }
    }

    @objc private func startCapture() {
        guard captureTask == nil, requireAccessibility() else { return }
        guard let target else { showError("请先框选聊天区域。"); return }
        guard let wait = Double(waitField.stringValue), wait.isFinite, (0.4...10).contains(wait),
              let limit = Int(limitField.stringValue), (1...20000).contains(limit) else {
            showError("等待时间请输入 0.4–10 秒，滚动页数上限请输入 1–20000。加载较慢时建议等待 2–3 秒。")
            return
        }
        let options = RunOptions(waitSeconds: wait, maxScrolls: limit, outputRoot: outputRoot)
        let runner = CaptureRunner()
        runner.progress = { [weak self] text in
            self?.progressLabel.stringValue = text
            self?.menuStatus.title = text
        }
        setRunning(true)
        window.orderOut(nil)
        NSRunningApplication(processIdentifier: target.processID)?.activate(options: [])
        captureTask = Task { @MainActor in
            defer { finishTask() }
            do {
                let message = try await runner.run(target: target, options: options)
                progressLabel.stringValue = message
                appendLog(message)
            } catch {
                progressLabel.stringValue = "采集已停止：" + error.localizedDescription
                appendLog(error.localizedDescription)
            }
            if let directory = runner.writer?.directory {
                lastOutput = directory
                appendLog("文本文件：" + (runner.writer?.transcriptURL.path ?? directory.path))
            }
        }
    }

    private func setRunning(_ running: Bool) {
        startButton.isEnabled = !running
        stopButton.isEnabled = running
        selectButton.isEnabled = !running
        previewButton.isEnabled = !running
        folderButton.isEnabled = !running
        waitField.isEnabled = !running
        limitField.isEnabled = !running
        statusItem.button?.title = running ? "采集中 · Esc 停止" : "聊天采集"
    }

    private func finishTask() {
        captureTask = nil
        setRunning(false)
        menuStatus.title = progressLabel.stringValue
        refreshPermissions()
        if pendingQuit {
            NSApp.reply(toApplicationShouldTerminate: true)
        } else {
            showWindow()
        }
    }

    @objc private func stopCapture() { captureTask?.cancel() }

    @objc private func showWindow() {
        if captureTask != nil { stopCapture() }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        refreshPermissions()
    }

    @objc private func openOutput() {
        let url = lastOutput ?? outputRoot
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            NSWorkspace.shared.open(url)
        } catch { showError(error.localizedDescription) }
    }

    private func appendLog(_ message: String) {
        let string = (logView.string.isEmpty ? "" : "\n\n") + message
        logView.textStorage?.append(NSAttributedString(string: string,
            attributes: [.font: NSFont.systemFont(ofSize: 12)]))
        logView.scrollToEndOfDocument(nil)
    }

    private func showError(_ message: String) {
        let alert = NSAlert()
        alert.messageText = "请检查后重试"
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.runModal()
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    withExtendedLifetime(delegate) { app.run() }
}
