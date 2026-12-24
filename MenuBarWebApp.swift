import AppKit
import CoreGraphics
import Foundation
import WebKit

final class TabController: NSObject, NSWindowDelegate, WKNavigationDelegate, WKUIDelegate {
    let window: NSWindow
    let webView: WKWebView
    private weak var appDelegate: AppDelegate?
    private var titleObservation: NSKeyValueObservation?

    init(
        appDelegate: AppDelegate,
        configuration: WKWebViewConfiguration,
        initialURL: URL?,
        frame: NSRect,
        title: String,
        tabbingId: String,
        isPinnedOnTop: Bool,
        autosaveName: String?
    ) {
        self.appDelegate = appDelegate

        self.webView = WKWebView(frame: .zero, configuration: configuration)
        self.webView.allowsBackForwardNavigationGestures = true
        self.webView.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.4 Safari/605.1.15"
        self.webView.autoresizingMask = [.width, .height]

        self.window = NSWindow(
            contentRect: frame,
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        self.window.title = title
        self.window.isReleasedWhenClosed = false
        self.window.tabbingMode = .preferred
        self.window.tabbingIdentifier = tabbingId
        self.window.collectionBehavior = [.moveToActiveSpace, .fullScreenPrimary]
        self.window.level = isPinnedOnTop ? .floating : .normal
        self.window.contentView = self.webView

        super.init()

        self.window.delegate = self
        self.webView.navigationDelegate = self
        self.webView.uiDelegate = self

        if let key = autosaveName {
            self.window.center()
            self.window.setFrameAutosaveName(key)
        }

        self.titleObservation = self.webView.observe(\.title, options: [.new]) { [weak self] wv, _ in
            guard let self = self else { return }
            let t = (wv.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            DispatchQueue.main.async {
                self.window.title = t.isEmpty ? title : t
            }
        }

        if let url = initialURL {
            self.webView.load(URLRequest(url: url))
        }
    }

    deinit {
        titleObservation?.invalidate()
    }

    // Native macOS "+" button on the tab bar calls this responder selector
    @objc func newWindowForTab(_ sender: Any?) {
        appDelegate?.newTabAction()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard let appDelegate = appDelegate else { return true }
        return appDelegate.handleWindowShouldClose(self)
    }

    // Handle Cmd+Click on links -> open in new tab
    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        if navigationAction.navigationType == .linkActivated,
           navigationAction.modifierFlags.contains(.command),
           let url = navigationAction.request.url {
            appDelegate?.openLink(url, inNewTab: true)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    // Handle target="_blank" & window.open -> open in new tab (same-site/Google) or default browser
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        guard let url = navigationAction.request.url else {
            return appDelegate?.createTabWithConfiguration(configuration, initialURL: nil)?.webView
        }
        if appDelegate?.isInAppURL(url) == true {
            return appDelegate?.createTabWithConfiguration(configuration, initialURL: url)?.webView
        } else {
            NSWorkspace.shared.open(url)
            return nil
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var tabs: [TabController] = []
    private var isPinnedOnTop = false

    private var appTitle: String = "WebApp"
    private var homeURL: URL = URL(string: "https://www.youtube.com")!
    private var defaultWidth: CGFloat = 1180
    private var defaultHeight: CGFloat = 760
    private var menuIconName: String = "menubar.png"
    private var menuIconStyle: String = "template"
    private var showInDock: Bool = false

    private var tabbingId: String {
        Bundle.main.bundleIdentifier ?? appTitle
    }

    private var autosaveKey: String {
        "MBWWindowFrame.\(tabbingId)"
    }

    private var activeTab: TabController? {
        if let keyWin = NSApp.keyWindow, let match = tabs.first(where: { $0.window === keyWin }) {
            return match
        }
        if let mainWin = NSApp.mainWindow, let match = tabs.first(where: { $0.window === mainWin }) {
            return match
        }
        return tabs.last
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        loadBundleConfig()
        NSApp.setActivationPolicy(showInDock ? .regular : .accessory)
        setupMainMenu()
        setupStatusItem()
        _ = createTab(initialURL: homeURL, customConfig: nil, makeFront: true)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showActiveWindow()
        return true
    }

    // MARK: - Bundle Config

    private func loadBundleConfig() {
        let info = Bundle.main.infoDictionary ?? [:]
        if let title = info["MBWTitle"] as? String, !title.isEmpty {
            appTitle = title
        } else if let name = info["CFBundleName"] as? String, !name.isEmpty {
            appTitle = name
        }
        if let urlStr = info["MBWUrl"] as? String, let url = URL(string: urlStr) {
            homeURL = url
        }
        if let w = info["MBWWidth"] as? Double, w >= 320 {
            defaultWidth = CGFloat(w)
        }
        if let h = info["MBWHeight"] as? Double, h >= 240 {
            defaultHeight = CGFloat(h)
        }
        if let icon = info["MBWMenuIcon"] as? String, !icon.isEmpty {
            menuIconName = icon
        }
        if let style = info["MBWMenuIconStyle"] as? String, !style.isEmpty {
            menuIconStyle = style.lowercased()
        }
        if let dock = info["MBWShowInDock"] as? Bool {
            showInDock = dock
        }
    }

    // MARK: - Main Menu (Cmd+T, Cmd+W, Cmd+C/V/X/A/Z, Cmd+R, Cmd+[/], Cmd+Q)

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // App Menu
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        let hideItem = NSMenuItem(title: "隐藏 \(appTitle)", action: #selector(hideAllWindowsAction), keyEquivalent: "h")
        hideItem.target = self
        appMenu.addItem(hideItem)
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "退出 \(appTitle)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu

        // File Menu (Tabs!)
        let fileMenuItem = NSMenuItem()
        mainMenu.addItem(fileMenuItem)
        let fileMenu = NSMenu(title: "File")
        let newTabItem = NSMenuItem(title: "新建标签页", action: #selector(newTabAction), keyEquivalent: "t")
        newTabItem.target = self
        fileMenu.addItem(newTabItem)
        let closeTabItem = NSMenuItem(title: "关闭标签页 / 隐藏窗口", action: #selector(closeCurrentTabAction), keyEquivalent: "w")
        closeTabItem.target = self
        fileMenu.addItem(closeTabItem)
        fileMenuItem.submenu = fileMenu

        // Edit Menu
        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu

        // View / Navigation Menu
        let viewMenuItem = NSMenuItem()
        mainMenu.addItem(viewMenuItem)
        let viewMenu = NSMenu(title: "View")
        let reloadItem = NSMenuItem(title: "刷新页面", action: #selector(reloadPage), keyEquivalent: "r")
        reloadItem.target = self
        viewMenu.addItem(reloadItem)
        let backItem = NSMenuItem(title: "后退", action: #selector(goBack), keyEquivalent: "[")
        backItem.target = self
        viewMenu.addItem(backItem)
        let forwardItem = NSMenuItem(title: "前进", action: #selector(goForward), keyEquivalent: "]")
        forwardItem.target = self
        viewMenu.addItem(forwardItem)
        viewMenuItem.submenu = viewMenu

        // Window Menu (Tab switching)
        let winMenuItem = NSMenuItem()
        mainMenu.addItem(winMenuItem)
        let winMenu = NSMenu(title: "Window")
        winMenu.addItem(withTitle: "下一个标签页", action: #selector(NSWindow.selectNextTab(_:)), keyEquivalent: "}")
        winMenu.addItem(withTitle: "上一个标签页", action: #selector(NSWindow.selectPreviousTab(_:)), keyEquivalent: "{")
        winMenu.addItem(NSMenuItem.separator())
        winMenu.addItem(withTitle: "合并所有窗口", action: #selector(NSWindow.mergeAllWindows(_:)), keyEquivalent: "")
        winMenuItem.submenu = winMenu

        NSApp.mainMenu = mainMenu
    }

    // MARK: - Tab Management

    private func makeDefaultWebConfig() -> WKWebViewConfiguration {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.preferences.isElementFullscreenEnabled = true
        config.mediaTypesRequiringUserActionForPlayback = []
        return config
    }

    func isInAppURL(_ url: URL) -> Bool {
        let host = url.host?.lowercased() ?? ""
        let homeHost = homeURL.host?.lowercased() ?? ""
        return host == homeHost
            || host.hasSuffix("." + homeHost)
            || host.contains("google.com")
            || host.contains("youtube.com")
            || host.contains("youtu.be")
    }

    func openLink(_ url: URL, inNewTab: Bool) {
        if isInAppURL(url) {
            if inNewTab {
                _ = createTab(initialURL: url, customConfig: nil, makeFront: true)
            } else {
                activeTab?.webView.load(URLRequest(url: url))
            }
        } else {
            NSWorkspace.shared.open(url)
        }
    }

    func createTabWithConfiguration(_ config: WKWebViewConfiguration, initialURL: URL?) -> TabController? {
        config.preferences.isElementFullscreenEnabled = true
        config.mediaTypesRequiringUserActionForPlayback = []
        return createTab(initialURL: initialURL, customConfig: config, makeFront: true)
    }

    @discardableResult
    private func createTab(initialURL: URL?, customConfig: WKWebViewConfiguration?, makeFront: Bool) -> TabController {
        let config = customConfig ?? makeDefaultWebConfig()
        let anchorWindow = activeTab?.window
        let frame = anchorWindow?.frame ?? NSRect(x: 0, y: 0, width: defaultWidth, height: defaultHeight)

        let tab = TabController(
            appDelegate: self,
            configuration: config,
            initialURL: initialURL,
            frame: frame,
            title: appTitle,
            tabbingId: tabbingId,
            isPinnedOnTop: isPinnedOnTop,
            autosaveName: tabs.isEmpty ? autosaveKey : nil
        )
        tabs.append(tab)

        if let parent = anchorWindow {
            parent.addTabbedWindow(tab.window, ordered: .above)
        }
        if makeFront {
            NSApp.activate()
            tab.window.makeKeyAndOrderFront(nil)
        }
        return tab
    }

    func handleWindowShouldClose(_ tab: TabController) -> Bool {
        if tabs.count > 1 {
            // Stop any playing audio/video in the closing tab
            tab.webView.loadHTMLString("", baseURL: nil)
            tabs.removeAll { $0 === tab }
            return true
        } else {
            // Last tab: hide instead of destroying so background audio keeps playing
            tab.window.orderOut(nil)
            return false
        }
    }

    // MARK: - Menu Bar Status Item

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        guard let button = statusItem.button else { return }
        button.image = buildMenuBarIcon()
        button.toolTip = appTitle
        button.target = self
        button.action = #selector(handleStatusClick(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }

    private func makeTemplateCutout(_ image: NSImage) -> NSImage {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return image
        }
        let w = cg.width
        let h = cg.height
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(
            data: &pixels,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return image }

        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))

        var hasColored = false
        for i in stride(from: 0, to: pixels.count, by: 4) {
            if pixels[i + 3] > 40 {
                let r = Int(pixels[i]), g = Int(pixels[i + 1]), b = Int(pixels[i + 2])
                if abs(r - g) > 25 || abs(g - b) > 25 || abs(r - b) > 25 {
                    hasColored = true
                    break
                }
            }
        }

        for i in stride(from: 0, to: pixels.count, by: 4) {
            let a = Double(pixels[i + 3]) / 255.0
            if a <= 0.01 {
                pixels[i] = 0; pixels[i + 1] = 0; pixels[i + 2] = 0; pixels[i + 3] = 0
                continue
            }
            let r = min(1.0, (Double(pixels[i]) / 255.0) / a)
            let g = min(1.0, (Double(pixels[i + 1]) / 255.0) / a)
            let b = min(1.0, (Double(pixels[i + 2]) / 255.0) / a)
            let lum = 0.299 * r + 0.587 * g + 0.114 * b
            let sat = max(r, max(g, b)) - min(r, min(g, b))

            var outAlpha = a
            if hasColored && sat < 0.12 && lum > 0.75 {
                let punch = min(1.0, max(0.0, (lum - 0.75) / 0.20))
                outAlpha = a * (1.0 - punch)
            }
            pixels[i] = 0
            pixels[i + 1] = 0
            pixels[i + 2] = 0
            pixels[i + 3] = UInt8(max(0, min(255, (outAlpha * 255.0).rounded())))
        }

        guard let outCG = ctx.makeImage() else { return image }
        return NSImage(cgImage: outCG, size: image.size)
    }

    private func buildMenuBarIcon() -> NSImage {
        let targetMax: CGFloat = 18.0
        var src: NSImage?

        if let resPath = Bundle.main.resourcePath {
            let candidate = (resPath as NSString).appendingPathComponent(menuIconName)
            if FileManager.default.fileExists(atPath: candidate) {
                src = NSImage(contentsOfFile: candidate)
            }
        }
        if src == nil {
            src = NSApp.applicationIconImage
        }
        guard let rawImage = src else {
            let fallback = NSImage(systemSymbolName: "globe", accessibilityDescription: appTitle) ?? NSImage()
            fallback.isTemplate = true
            return fallback
        }

        let isTemplateMode = (menuIconStyle == "template")
        let processed = isTemplateMode ? makeTemplateCutout(rawImage) : rawImage

        let s = processed.size
        let w = s.width > 0 ? s.width : targetMax
        let h = s.height > 0 ? s.height : targetMax
        let scale = min(targetMax / w, targetMax / h)
        let drawW = max(1, (w * scale).rounded())
        let drawH = max(1, (h * scale).rounded())

        let resized = NSImage(size: NSSize(width: drawW, height: drawH))
        resized.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .high
        processed.draw(
            in: NSRect(x: 0, y: 0, width: drawW, height: drawH),
            from: NSRect(origin: .zero, size: s),
            operation: .copy,
            fraction: 1.0
        )
        resized.unlockFocus()
        resized.isTemplate = isTemplateMode
        return resized
    }

    @objc private func handleStatusClick(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        let isRightClick = (event?.type == .rightMouseUp) ||
            (event?.modifierFlags.contains(.control) == true)

        if isRightClick {
            showContextMenu(button: sender)
        } else {
            toggleAllWindows()
        }
    }

    private func showContextMenu(button: NSStatusBarButton) {
        let menu = NSMenu()

        let anyVisible = tabs.contains { $0.window.isVisible && !$0.window.isMiniaturized }
        let toggleTitle = anyVisible ? "隐藏 \(appTitle)" : "显示 \(appTitle)"
        let toggleItem = NSMenuItem(title: toggleTitle, action: #selector(toggleAllWindowsAction), keyEquivalent: "")
        toggleItem.target = self
        menu.addItem(toggleItem)

        let newTabItem = NSMenuItem(title: "新建标签页 (⌘T)", action: #selector(newTabAction), keyEquivalent: "")
        newTabItem.target = self
        menu.addItem(newTabItem)

        let pinItem = NSMenuItem(title: "窗口置顶悬浮", action: #selector(togglePinOnTop), keyEquivalent: "")
        pinItem.state = isPinnedOnTop ? .on : .off
        pinItem.target = self
        menu.addItem(pinItem)

        menu.addItem(NSMenuItem.separator())

        let reloadItem = NSMenuItem(title: "刷新当前页 (⌘R)", action: #selector(reloadPage), keyEquivalent: "")
        reloadItem.target = self
        menu.addItem(reloadItem)

        let homeItem = NSMenuItem(title: "返回首页", action: #selector(goHome), keyEquivalent: "")
        homeItem.target = self
        menu.addItem(homeItem)

        let openExtItem = NSMenuItem(title: "在默认浏览器中打开当前页", action: #selector(openInBrowser), keyEquivalent: "")
        openExtItem.target = self
        menu.addItem(openExtItem)

        menu.addItem(NSMenuItem.separator())

        let quitItem = NSMenuItem(title: "退出 \(appTitle) (⌘Q)", action: #selector(quitApp), keyEquivalent: "")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        button.performClick(nil)
        statusItem.menu = nil
    }

    // MARK: - Window Actions

    private func showActiveWindow() {
        NSApp.activate()
        if let target = activeTab {
            if target.window.isMiniaturized {
                target.window.deminiaturize(nil)
            }
            target.window.makeKeyAndOrderFront(nil)
        } else {
            _ = createTab(initialURL: homeURL, customConfig: nil, makeFront: true)
        }
    }

    private func toggleAllWindows() {
        let anyVisible = tabs.contains { $0.window.isVisible && !$0.window.isMiniaturized }
        if anyVisible {
            for tab in tabs {
                tab.window.orderOut(nil)
            }
        } else {
            showActiveWindow()
        }
    }

    @objc private func toggleAllWindowsAction() { toggleAllWindows() }

    @objc private func hideAllWindowsAction() {
        for tab in tabs {
            tab.window.orderOut(nil)
        }
    }

    @objc func newTabAction() {
        _ = createTab(initialURL: homeURL, customConfig: nil, makeFront: true)
    }

    @objc private func closeCurrentTabAction() {
        guard let tab = activeTab else { return }
        tab.window.performClose(nil)
    }

    @objc private func togglePinOnTop() {
        isPinnedOnTop.toggle()
        let level: NSWindow.Level = isPinnedOnTop ? .floating : .normal
        for tab in tabs {
            tab.window.level = level
        }
    }

    @objc private func reloadPage() { activeTab?.webView.reload() }
    @objc private func goBack() { if activeTab?.webView.canGoBack == true { activeTab?.webView.goBack() } }
    @objc private func goForward() { if activeTab?.webView.canGoForward == true { activeTab?.webView.goForward() } }
    @objc private func goHome() { activeTab?.webView.load(URLRequest(url: homeURL)) }

    @objc private func openInBrowser() {
        let target = activeTab?.webView.url ?? homeURL
        NSWorkspace.shared.open(target)
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
