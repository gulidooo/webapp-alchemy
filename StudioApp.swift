import AppKit
import CoreGraphics
import SwiftUI
import UniformTypeIdentifiers

// MARK: - JSON Config Models (Human & Agent friendly)

struct AppConfigEntry: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var url: String
    var iconPath: String?
    var applyWarmWhite: Bool?
    var iconRatio: Double?
    var menuStyle: String? // "template" (default) or "color"
    var showInDock: Bool?  // false (default) or true
    var width: Int?
    var height: Int?
}

struct AppsConfigFile: Codable {
    var apps: [AppConfigEntry]
}

struct ManagedWebApp: Identifiable, Hashable {
    let id: String // bundle identifier
    let slug: String
    let name: String
    let url: String
    let appPath: String
    let width: Int
    let height: Int
    let menuStyle: String
    let showInDock: Bool
    let applyWarmWhite: Bool
    let iconRatio: Double
    let iconPath: String?
    let icon: NSImage?
    let menuIcon: NSImage?
}

// MARK: - Config Store & Icon/Bundle Builder

enum WebAppBuilder {
    static let bundlePrefix = "com.local.menubar-webapp."
    static let appsDir = (NSHomeDirectory() as NSString).appendingPathComponent("Applications")
    static let configDir = (NSHomeDirectory() as NSString).appendingPathComponent(".config/webapp-alchemy")
    static let iconsDir = (configDir as NSString).appendingPathComponent("icons")
    static let configPath = (configDir as NSString).appendingPathComponent("apps.json")

    static func expandPath(_ raw: String) -> String {
        (raw as NSString).expandingTildeInPath
    }

    static func makeSlug(from name: String) -> String {
        let slugChars = name.lowercased().map { c -> Character in
            (c.isASCII && (c.isLetter || c.isNumber)) ? c : "-"
        }
        var slug = String(slugChars)
            .replacingOccurrences(of: "-+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        if slug.isEmpty {
            slug = String(format: "%x", abs(name.hashValue))
        }
        return slug
    }

    // MARK: JSON Read/Write

    static func loadConfigFile() -> AppsConfigFile {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: configPath)),
              let decoded = try? JSONDecoder().decode(AppsConfigFile.self, from: data) else {
            return AppsConfigFile(apps: [])
        }
        return decoded
    }

    static func saveConfigFile(_ config: AppsConfigFile) throws {
        try FileManager.default.createDirectory(atPath: configDir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(config)
        try data.write(to: URL(fileURLWithPath: configPath), options: .atomic)
    }

    static func upsertConfigEntry(_ entry: AppConfigEntry) throws {
        var cfg = loadConfigFile()
        if let idx = cfg.apps.firstIndex(where: { $0.id == entry.id || $0.name.caseInsensitiveCompare(entry.name) == .orderedSame }) {
            cfg.apps[idx] = entry
        } else {
            cfg.apps.append(entry)
        }
        try saveConfigFile(cfg)
    }

    static func removeConfigEntry(idOrSlug: String, name: String) {
        var cfg = loadConfigFile()
        cfg.apps.removeAll { $0.id == idOrSlug || $0.name.caseInsensitiveCompare(name) == .orderedSame }
        try? saveConfigFile(cfg)
    }

    // MARK: Scan Installed Apps

    static func scanInstalledApps() -> [ManagedWebApp] {
        let fm = FileManager.default
        let cfgMap = Dictionary(uniqueKeysWithValues: loadConfigFile().apps.map { ($0.id, $0) })
        guard let items = try? fm.contentsOfDirectory(atPath: appsDir) else { return [] }
        var result: [ManagedWebApp] = []

        for item in items where item.hasSuffix(".app") {
            let fullPath = (appsDir as NSString).appendingPathComponent(item)
            let plistPath = (fullPath as NSString).appendingPathComponent("Contents/Info.plist")
            guard let dict = NSDictionary(contentsOfFile: plistPath) as? [String: Any],
                  let bid = dict["CFBundleIdentifier"] as? String,
                  bid.hasPrefix(bundlePrefix) else {
                continue
            }
            let slug = String(bid.dropFirst(bundlePrefix.count))
            let cfgEntry = cfgMap[slug]

            let name = (dict["MBWTitle"] as? String)
                ?? (dict["CFBundleDisplayName"] as? String)
                ?? (item as NSString).deletingPathExtension
            let url = (dict["MBWUrl"] as? String) ?? cfgEntry?.url ?? ""
            let width = Int((dict["MBWWidth"] as? Double) ?? Double(cfgEntry?.width ?? 1180))
            let height = Int((dict["MBWHeight"] as? Double) ?? Double(cfgEntry?.height ?? 760))
            let menuStyle = (dict["MBWMenuIconStyle"] as? String) ?? cfgEntry?.menuStyle ?? "template"
            let showInDock = (dict["MBWShowInDock"] as? Bool) ?? cfgEntry?.showInDock ?? false

            let icnsPath = (fullPath as NSString).appendingPathComponent("Contents/Resources/AppIcon.icns")
            let menuPath = (fullPath as NSString).appendingPathComponent("Contents/Resources/menubar.png")
            let appIcon = NSImage(contentsOfFile: icnsPath) ?? NSWorkspace.shared.icon(forFile: fullPath)
            let menuIcon = NSImage(contentsOfFile: menuPath)

            result.append(ManagedWebApp(
                id: bid,
                slug: slug,
                name: name,
                url: url,
                appPath: fullPath,
                width: width,
                height: height,
                menuStyle: menuStyle,
                showInDock: showInDock,
                applyWarmWhite: cfgEntry?.applyWarmWhite ?? true,
                iconRatio: cfgEntry?.iconRatio ?? 0.81,
                iconPath: cfgEntry?.iconPath,
                icon: appIcon,
                menuIcon: menuIcon
            ))
        }
        return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    // MARK: Icon Rendering

    static func makeTemplateCutout(_ image: NSImage) -> NSImage {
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
        let out = NSImage(cgImage: outCG, size: image.size)
        out.isTemplate = true
        return out
    }

    static func renderWarmWhiteIcon(from srcImage: NSImage, ratio: CGFloat = 0.81) -> NSImage? {
        guard let cgSrc = srcImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }

        let size = 1024
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(
            data: nil,
            width: size,
            height: size,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        ctx.interpolationQuality = .high
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)

        let tileSize: CGFloat = 824
        let inset: CGFloat = (CGFloat(size) - tileSize) / 2.0
        let tileRect = CGRect(x: inset, y: inset, width: tileSize, height: tileSize)
        let tilePath = CGPath(roundedRect: tileRect, cornerWidth: 185, cornerHeight: 185, transform: nil)

        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -14),
            blur: 24,
            color: CGColor(colorSpace: colorSpace, components: [0, 0, 0, 0.22])!
        )
        ctx.addPath(tilePath)
        ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [0.976, 0.965, 0.941, 1.0])!)
        ctx.fillPath()
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(tilePath)
        ctx.clip()

        let topColor = CGColor(colorSpace: colorSpace, components: [0.988, 0.984, 0.969, 1.0])!
        let bottomColor = CGColor(colorSpace: colorSpace, components: [0.953, 0.937, 0.902, 1.0])!
        let gradient = CGGradient(colorsSpace: colorSpace, colors: [topColor, bottomColor] as CFArray, locations: [0.0, 1.0])!
        ctx.drawLinearGradient(
            gradient,
            start: CGPoint(x: CGFloat(size) / 2.0, y: tileRect.maxY),
            end: CGPoint(x: CGFloat(size) / 2.0, y: tileRect.minY),
            options: []
        )

        ctx.addPath(tilePath)
        ctx.setStrokeColor(CGColor(colorSpace: colorSpace, components: [0.75, 0.72, 0.67, 0.28])!)
        ctx.setLineWidth(3.0)
        ctx.strokePath()

        let maxDim = tileSize * ratio
        let srcW = CGFloat(cgSrc.width)
        let srcH = CGFloat(cgSrc.height)
        let scale = min(maxDim / max(1, srcW), maxDim / max(1, srcH))
        let drawW = srcW * scale
        let drawH = srcH * scale
        let logoRect = CGRect(
            x: (CGFloat(size) - drawW) / 2.0,
            y: (CGFloat(size) - drawH) / 2.0,
            width: drawW,
            height: drawH
        )

        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -8),
            blur: 18,
            color: CGColor(colorSpace: colorSpace, components: [0, 0, 0, 0.14])!
        )
        ctx.draw(cgSrc, in: logoRect)
        ctx.restoreGState()

        ctx.restoreGState()

        guard let outCG = ctx.makeImage() else { return nil }
        return NSImage(cgImage: outCG, size: NSSize(width: size, height: size))
    }

    static func savePNG(_ image: NSImage, to path: String) throws {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            throw NSError(domain: "WebAppBuilder", code: 1, userInfo: [NSLocalizedDescriptionKey: "无法读取图标像素"])
        }
        let rep = NSBitmapImageRep(cgImage: cg)
        guard let data = rep.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "WebAppBuilder", code: 2, userInfo: [NSLocalizedDescriptionKey: "无法编码 PNG"])
        }
        try data.write(to: URL(fileURLWithPath: path))
    }

    @discardableResult
    static func runTool(_ path: String, _ args: [String]) throws -> String {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = args
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        try proc.run()
        proc.waitUntilExit()
        let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        if proc.terminationStatus != 0 {
            throw NSError(domain: "WebAppBuilder", code: Int(proc.terminationStatus), userInfo: [
                NSLocalizedDescriptionKey: "命令失败 (\(path)): \(out)"
            ])
        }
        return out
    }

    static func runtimeBinaryPath() -> String? {
        if let res = Bundle.main.resourcePath {
            let bundled = (res as NSString).appendingPathComponent("MenuBarWebApp")
            if FileManager.default.isExecutableFile(atPath: bundled) {
                return bundled
            }
        }
        if let execDir = Bundle.main.executableURL?.deletingLastPathComponent().path {
            let sibling = (execDir as NSString).appendingPathComponent("MenuBarWebApp")
            if FileManager.default.isExecutableFile(atPath: sibling) {
                return sibling
            }
        }
        return nil
    }

    // MARK: Build App & Sync JSON

    static func buildApp(
        id: String? = nil,
        name: String,
        urlString: String,
        rawIcon: NSImage?,
        applyWarmWhite: Bool,
        iconRatio: Double,
        menuStyle: String,
        showInDock: Bool = false,
        width: Int,
        height: Int,
        writeToJSON: Bool = true
    ) throws -> String {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var trimmedURL = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedURL.contains("://") {
            trimmedURL = "https://" + trimmedURL
        }
        guard !trimmedName.isEmpty else {
            throw NSError(domain: "WebAppBuilder", code: 10, userInfo: [NSLocalizedDescriptionKey: "请填写应用名称"])
        }
        guard URL(string: trimmedURL)?.host != nil else {
            throw NSError(domain: "WebAppBuilder", code: 11, userInfo: [NSLocalizedDescriptionKey: "请填写有效的网址"])
        }
        guard let runtimeBin = runtimeBinaryPath() else {
            throw NSError(domain: "WebAppBuilder", code: 12, userInfo: [NSLocalizedDescriptionKey: "找不到内置 MenuBarWebApp 运行时二进制"])
        }

        let fm = FileManager.default
        let slug = (id?.isEmpty == false) ? id! : makeSlug(from: trimmedName)
        let bundleId = bundlePrefix + slug
        let appBundle = (appsDir as NSString).appendingPathComponent("\(trimmedName).app")
        let macOSDir = (appBundle as NSString).appendingPathComponent("Contents/MacOS")
        let resDir = (appBundle as NSString).appendingPathComponent("Contents/Resources")

        for running in NSWorkspace.shared.runningApplications where running.bundleIdentifier == bundleId {
            running.terminate()
        }

        try fm.createDirectory(atPath: macOSDir, withIntermediateDirectories: true)
        try fm.createDirectory(atPath: resDir, withIntermediateDirectories: true)

        let destBin = (macOSDir as NSString).appendingPathComponent("MenuBarWebApp")
        if fm.fileExists(atPath: destBin) {
            try fm.removeItem(atPath: destBin)
        }
        try fm.copyItem(atPath: runtimeBin, toPath: destBin)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: destBin)

        var savedIconRelPath: String? = nil
        if let srcIcon = rawIcon {
            try fm.createDirectory(atPath: iconsDir, withIntermediateDirectories: true)
            let savedIconAbs = (iconsDir as NSString).appendingPathComponent("\(slug).png")
            try savePNG(srcIcon, to: savedIconAbs)
            savedIconRelPath = "~/.config/webapp-alchemy/icons/\(slug).png"

            let finalAppIcon = applyWarmWhite ? (renderWarmWhiteIcon(from: srcIcon, ratio: CGFloat(iconRatio)) ?? srcIcon) : srcIcon
            let tmpDir = fm.temporaryDirectory.appendingPathComponent("mbw-build-\(UUID().uuidString)")
            let iconsetDir = tmpDir.appendingPathComponent("AppIcon.iconset")
            try fm.createDirectory(at: iconsetDir, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: tmpDir) }

            let basePng = tmpDir.appendingPathComponent("base.png").path
            try savePNG(finalAppIcon, to: basePng)

            for s in [16, 32, 128, 256, 512] {
                _ = try runTool("/usr/bin/sips", ["-z", "\(s)", "\(s)", basePng, "--out", iconsetDir.appendingPathComponent("icon_\(s)x\(s).png").path])
                let s2 = s * 2
                _ = try runTool("/usr/bin/sips", ["-z", "\(s2)", "\(s2)", basePng, "--out", iconsetDir.appendingPathComponent("icon_\(s)x\(s)@2x.png").path])
            }
            let icnsDest = (resDir as NSString).appendingPathComponent("AppIcon.icns")
            _ = try runTool("/usr/bin/iconutil", ["-c", "icns", iconsetDir.path, "-o", icnsDest])

            let menuDest = (resDir as NSString).appendingPathComponent("menubar.png")
            try savePNG(srcIcon, to: menuDest)
        }

        let plistDict: [String: Any] = [
            "CFBundleExecutable": "MenuBarWebApp",
            "CFBundleIdentifier": bundleId,
            "CFBundleName": trimmedName,
            "CFBundleDisplayName": trimmedName,
            "CFBundleIconFile": "AppIcon",
            "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": "1.0",
            "LSUIElement": !showInDock,
            "NSHighResolutionCapable": true,
            "MBWTitle": trimmedName,
            "MBWUrl": trimmedURL,
            "MBWWidth": Double(width),
            "MBWHeight": Double(height),
            "MBWMenuIcon": "menubar.png",
            "MBWMenuIconStyle": menuStyle,
            "MBWShowInDock": showInDock
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: plistDict, format: .xml, options: 0)
        try plistData.write(to: URL(fileURLWithPath: (appBundle as NSString).appendingPathComponent("Contents/Info.plist")))

        _ = try? runTool("/usr/bin/codesign", ["--force", "--deep", "--sign", "-", "--identifier", bundleId, appBundle])
        _ = try? runTool("/usr/bin/touch", [appBundle])
        _ = try? runTool("/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister", ["-f", appBundle])

        if writeToJSON {
            let entry = AppConfigEntry(
                id: slug,
                name: trimmedName,
                url: trimmedURL,
                iconPath: savedIconRelPath,
                applyWarmWhite: applyWarmWhite,
                iconRatio: (iconRatio * 100).rounded() / 100.0,
                menuStyle: menuStyle,
                showInDock: showInDock,
                width: width,
                height: height
            )
            try upsertConfigEntry(entry)
        }

        return appBundle
    }

    static func syncAllFromJSON() throws -> [String] {
        let cfg = loadConfigFile()
        var built: [String] = []
        for entry in cfg.apps {
            var img: NSImage? = nil
            if let ip = entry.iconPath, !ip.isEmpty {
                if ip.hasPrefix("http://") || ip.hasPrefix("https://"), let u = URL(string: ip) {
                    if let data = try? Data(contentsOf: u) {
                        img = NSImage(data: data)
                    }
                } else {
                    img = NSImage(contentsOfFile: expandPath(ip))
                }
            }
            let path = try buildApp(
                id: entry.id,
                name: entry.name,
                urlString: entry.url,
                rawIcon: img,
                applyWarmWhite: entry.applyWarmWhite ?? true,
                iconRatio: entry.iconRatio ?? 0.81,
                menuStyle: entry.menuStyle ?? "template",
                showInDock: entry.showInDock ?? false,
                width: entry.width ?? 1180,
                height: entry.height ?? 760,
                writeToJSON: false
            )
            built.append(path)
        }
        return built
    }
}

// MARK: - SwiftUI ViewModel

@MainActor
final class StudioViewModel: ObservableObject {
    @Published var apps: [ManagedWebApp] = []
    @Published var selectedAppID: String? = nil

    @Published var name: String = ""
    @Published var url: String = ""
    @Published var iconURLText: String = ""
    @Published var rawIcon: NSImage? = nil
    @Published var applyWarmWhite: Bool = true
    @Published var iconRatio: Double = 0.81
    @Published var menuStyle: String = "template"
    @Published var showInDock: Bool = false
    @Published var widthText: String = "1180"
    @Published var heightText: String = "760"

    @Published var isBusy: Bool = false
    @Published var statusMessage: String = ""
    @Published var statusIsError: Bool = false

    init() {
        refreshList()
    }

    var previewAppIcon: NSImage? {
        guard let src = rawIcon else { return nil }
        if applyWarmWhite {
            return WebAppBuilder.renderWarmWhiteIcon(from: src, ratio: CGFloat(iconRatio)) ?? src
        }
        return src
    }

    var previewMenuIcon: NSImage? {
        guard let src = rawIcon else { return nil }
        if menuStyle == "template" {
            return WebAppBuilder.makeTemplateCutout(src)
        }
        return src
    }

    func refreshList() {
        apps = WebAppBuilder.scanInstalledApps()
    }

    func startNewApp() {
        selectedAppID = nil
        name = ""
        url = ""
        iconURLText = ""
        rawIcon = nil
        applyWarmWhite = true
        iconRatio = 0.81
        menuStyle = "template"
        showInDock = false
        widthText = "1180"
        heightText = "760"
        statusMessage = ""
    }

    func selectExisting(_ app: ManagedWebApp) {
        selectedAppID = app.id
        name = app.name
        url = app.url
        iconURLText = ""
        rawIcon = app.menuIcon ?? app.icon
        applyWarmWhite = app.applyWarmWhite
        iconRatio = app.iconRatio
        menuStyle = app.menuStyle
        showInDock = app.showInDock
        widthText = "\(app.width)"
        heightText = "\(app.height)"
        statusMessage = ""
    }

    func openJSONConfig() {
        let path = WebAppBuilder.configPath
        if !FileManager.default.fileExists(atPath: path) {
            try? WebAppBuilder.saveConfigFile(AppsConfigFile(apps: []))
        }
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
    }

    func syncFromJSON() {
        isBusy = true
        setStatus("正在从 apps.json 同步所有应用…", isError: false)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                let paths = try WebAppBuilder.syncAllFromJSON()
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.isBusy = false
                    self.refreshList()
                    self.setStatus("已从 apps.json 同步 \(paths.count) 个应用", isError: false)
                }
            } catch {
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.isBusy = false
                    self.setStatus(error.localizedDescription, isError: true)
                }
            }
        }
    }

    func pickIconFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .icns, .jpeg, .tiff]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let fileURL = panel.url {
            if let img = NSImage(contentsOf: fileURL) {
                rawIcon = img
                setStatus("已加载图标：\(fileURL.lastPathComponent)", isError: false)
            } else {
                setStatus("无法解析该图片文件", isError: true)
            }
        }
    }

    func downloadIconFromURL() {
        let trimmed = iconURLText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let targetURL = URL(string: trimmed), targetURL.scheme?.hasPrefix("http") == true else {
            setStatus("请输入有效的 http/https 图标链接", isError: true)
            return
        }
        isBusy = true
        setStatus("正在下载图标…", isError: false)

        var req = URLRequest(url: targetURL)
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)", forHTTPHeaderField: "User-Agent")

        URLSession.shared.dataTask(with: req) { [weak self] data, _, err in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.isBusy = false
                if let err = err {
                    self.setStatus("下载失败：\(err.localizedDescription)", isError: true)
                    return
                }
                guard let data = data, let img = NSImage(data: data) else {
                    self.setStatus("下载的内容不是有效图片", isError: true)
                    return
                }
                self.rawIcon = img
                self.setStatus("图标下载成功", isError: false)
            }
        }.resume()
    }

    func build(andLaunch: Bool) {
        let w = max(360, Int(widthText) ?? 1180)
        let h = max(300, Int(heightText) ?? 760)
        isBusy = true
        setStatus("正在生成并写入 apps.json…", isError: false)

        let capturedName = name
        let capturedURL = url
        let capturedIcon = rawIcon
        let capturedWarm = applyWarmWhite
        let capturedRatio = iconRatio
        let capturedStyle = menuStyle
        let capturedDock = showInDock

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                let path = try WebAppBuilder.buildApp(
                    name: capturedName,
                    urlString: capturedURL,
                    rawIcon: capturedIcon,
                    applyWarmWhite: capturedWarm,
                    iconRatio: capturedRatio,
                    menuStyle: capturedStyle,
                    showInDock: capturedDock,
                    width: w,
                    height: h,
                    writeToJSON: true
                )
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.isBusy = false
                    self.refreshList()
                    if let created = self.apps.first(where: { $0.appPath == path }) {
                        self.selectedAppID = created.id
                    }
                    self.setStatus("已生成并同步到 apps.json：\(path)", isError: false)
                    if andLaunch {
                        NSWorkspace.shared.open(URL(fileURLWithPath: path))
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.isBusy = false
                    self.setStatus(error.localizedDescription, isError: true)
                }
            }
        }
    }

    func launchApp(_ app: ManagedWebApp) {
        NSWorkspace.shared.open(URL(fileURLWithPath: app.appPath))
    }

    func revealInFinder(_ app: ManagedWebApp) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: app.appPath)])
    }

    func deleteApp(_ app: ManagedWebApp) {
        for running in NSWorkspace.shared.runningApplications where running.bundleIdentifier == app.id {
            running.terminate()
        }
        _ = try? WebAppBuilder.runTool("/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister", ["-u", app.appPath])
        try? FileManager.default.trashItem(at: URL(fileURLWithPath: app.appPath), resultingItemURL: nil)
        WebAppBuilder.removeConfigEntry(idOrSlug: app.slug, name: app.name)
        if selectedAppID == app.id {
            startNewApp()
        }
        refreshList()
        setStatus("已删除 \(app.name).app 并同步更新 apps.json", isError: false)
    }

    private func setStatus(_ msg: String, isError: Bool) {
        statusMessage = msg
        statusIsError = isError
    }
}

// MARK: - SwiftUI Views

struct ContentView: View {
    @StateObject private var vm = StudioViewModel()
    @State private var isDropTargeted = false

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 225)
                .background(Color(nsColor: .windowBackgroundColor))

            Divider()

            editorPane
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 790, minHeight: 570)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("WebApp Alchemy")
                    .font(.headline)
                Spacer()
                Button(action: vm.refreshList) {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .help("刷新列表")
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)

            Button(action: vm.startNewApp) {
                Label("新建 WebApp", systemImage: "plus.circle.fill")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
            .padding(.horizontal, 12)

            List(selection: Binding(
                get: { vm.selectedAppID },
                set: { newID in
                    if let id = newID, let app = vm.apps.first(where: { $0.id == id }) {
                        vm.selectExisting(app)
                    }
                }
            )) {
                if vm.apps.isEmpty {
                    Text("还没有创建的 WebApp")
                        .foregroundStyle(.secondary)
                        .font(.caption)
                } else {
                    ForEach(vm.apps) { app in
                        HStack(spacing: 10) {
                            if let icon = app.icon {
                                Image(nsImage: icon)
                                    .resizable()
                                    .frame(width: 28, height: 28)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(app.name)
                                    .font(.body.weight(.medium))
                                    .lineLimit(1)
                                Text(app.url)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        .padding(.vertical, 3)
                        .tag(app.id)
                        .contextMenu {
                            Button("打开") { vm.launchApp(app) }
                            Button("在访达中显示") { vm.revealInFinder(app) }
                            Divider()
                            Button("删除", role: .destructive) { vm.deleteApp(app) }
                        }
                    }
                }
            }
            .listStyle(.sidebar)

            Divider()

            VStack(spacing: 6) {
                Button(action: vm.openJSONConfig) {
                    Label("打开 apps.json", systemImage: "curlybraces")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .controlSize(.small)

                Button(action: vm.syncFromJSON) {
                    Label("从 JSON 同步全部", systemImage: "arrow.triangle.2.circlepath")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .controlSize(.small)
                .disabled(vm.isBusy)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
        }
    }

    private var editorPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                headerBar
                previewCard
                formCard
                actionBar

                if !vm.statusMessage.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: vm.statusIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        Text(vm.statusMessage)
                            .textSelection(.enabled)
                    }
                    .font(.caption)
                    .foregroundStyle(vm.statusIsError ? Color.red : Color.green)
                }
            }
            .padding(22)
        }
    }

    private var headerBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(vm.selectedAppID == nil ? "炼制新的 WebApp" : "编辑 \(vm.name)")
                    .font(.title2.bold())
                Text("与 ~/.config/webapp-alchemy/apps.json 双向同步，支持菜单栏模式、暖白底衬与多标签页")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let selID = vm.selectedAppID, let app = vm.apps.first(where: { $0.id == selID }) {
                Button("打开") { vm.launchApp(app) }
                Button("访达") { vm.revealInFinder(app) }
                Button("删除", role: .destructive) { vm.deleteApp(app) }
            }
        }
    }

    private var previewCard: some View {
        HStack(spacing: 22) {
            VStack(spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16)
                        .fill(isDropTargeted ? Color.accentColor.opacity(0.15) : Color.secondary.opacity(0.08))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16)
                                .strokeBorder(isDropTargeted ? Color.accentColor : Color.secondary.opacity(0.25), style: StrokeStyle(lineWidth: 1.5, dash: [5]))
                        )
                    if let img = vm.previewAppIcon {
                        Image(nsImage: img)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                            .padding(8)
                    } else {
                        VStack(spacing: 4) {
                            Image(systemName: "photo.badge.plus")
                                .font(.title2)
                                .foregroundStyle(.secondary)
                            Text("拖入图标")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(width: 96, height: 96)
                .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                    guard let first = providers.first else { return false }
                    _ = first.loadObject(ofClass: URL.self) { url, _ in
                        if let url = url, let img = NSImage(contentsOf: url) {
                            DispatchQueue.main.async { vm.rawIcon = img }
                        }
                    }
                    return true
                }
                Text("应用图标预览")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("顶部菜单栏预览")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)

                menuBarStrip(dark: false)
                menuBarStrip(dark: true)

                HStack(spacing: 8) {
                    Button("选择本地图标…") { vm.pickIconFile() }
                    if vm.rawIcon != nil {
                        Button("清除图标") { vm.rawIcon = nil }
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Spacer()
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
    }

    private func menuBarStrip(dark: Bool) -> some View {
        HStack(spacing: 10) {
            Text(dark ? "深色" : "浅色")
                .font(.caption2)
                .foregroundStyle(dark ? Color.white.opacity(0.6) : Color.black.opacity(0.5))
                .frame(width: 30, alignment: .leading)
            Spacer()
            if let img = vm.previewMenuIcon {
                Image(nsImage: img)
                    .resizable()
                    .renderingMode(vm.menuStyle == "template" ? .template : .original)
                    .foregroundStyle(dark ? Color.white : Color.black)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 17, height: 17)
            } else {
                Image(systemName: "globe")
                    .font(.system(size: 13))
                    .foregroundStyle(dark ? Color.white : Color.black)
            }
            Image(systemName: "wifi")
                .font(.system(size: 11))
                .foregroundStyle(dark ? Color.white.opacity(0.8) : Color.black.opacity(0.8))
            Text("15:40")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(dark ? Color.white.opacity(0.85) : Color.black.opacity(0.85))
        }
        .padding(.horizontal, 10)
        .frame(width: 240, height: 24)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(dark ? Color(white: 0.14) : Color(white: 0.94))
        )
    }

    private var formCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 12) {
                GridRow {
                    Text("应用名称").frame(width: 88, alignment: .trailing)
                    TextField("例如：YouTube / Gmail / Bilibili", text: $vm.name)
                        .textFieldStyle(.roundedBorder)
                }

                GridRow {
                    Text("目标网址").frame(width: 88, alignment: .trailing)
                    TextField("https://www.youtube.com", text: $vm.url)
                        .textFieldStyle(.roundedBorder)
                }

                GridRow {
                    Text("图标链接").frame(width: 88, alignment: .trailing)
                    HStack(spacing: 8) {
                        TextField("可选：粘贴 PNG/JPG 图标链接自动下载", text: $vm.iconURLText)
                            .textFieldStyle(.roundedBorder)
                        Button("下载") { vm.downloadIconFromURL() }
                            .disabled(vm.iconURLText.trimmingCharacters(in: .whitespaces).isEmpty || vm.isBusy)
                    }
                }

                GridRow {
                    Text("暖白底衬").frame(width: 88, alignment: .trailing)
                    HStack(spacing: 14) {
                        Toggle("套用暖白圆角底衬 (#FCFBF7 → #F3EFE6)", isOn: $vm.applyWarmWhite)
                        Spacer()
                    }
                }

                if vm.applyWarmWhite {
                    GridRow {
                        Text("图标占比").frame(width: 88, alignment: .trailing)
                        HStack {
                            Slider(value: $vm.iconRatio, in: 0.55...0.92, step: 0.01)
                            Text("\(Int((vm.iconRatio * 100).rounded()))%")
                                .monospacedDigit()
                                .frame(width: 42, alignment: .trailing)
                        }
                    }
                }

                GridRow {
                    Text("菜单栏样式").frame(width: 88, alignment: .trailing)
                    Picker("", selection: $vm.menuStyle) {
                        Text("黑白自适应").tag("template")
                        Text("彩色原图").tag("color")
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 220)
                }

                GridRow {
                    Text("Dock 显示").frame(width: 88, alignment: .trailing)
                    Toggle("同时在 Dock 中显示图标（关闭则仅驻留菜单栏）", isOn: $vm.showInDock)
                }

                GridRow {
                    Text("默认窗口").frame(width: 88, alignment: .trailing)
                    HStack(spacing: 8) {
                        TextField("1180", text: $vm.widthText)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 80)
                        Text("×")
                            .foregroundStyle(.secondary)
                        TextField("760", text: $vm.heightText)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 80)
                        Text("px")
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
    }

    private var actionBar: some View {
        HStack(spacing: 12) {
            Button(action: { vm.build(andLaunch: true) }) {
                Label(vm.selectedAppID == nil ? "创建并启动" : "更新并启动", systemImage: "play.fill")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(vm.isBusy || vm.name.trimmingCharacters(in: .whitespaces).isEmpty || vm.url.trimmingCharacters(in: .whitespaces).isEmpty)

            Button(action: { vm.build(andLaunch: false) }) {
                Text(vm.selectedAppID == nil ? "仅创建" : "仅更新")
            }
            .controlSize(.large)
            .disabled(vm.isBusy || vm.name.trimmingCharacters(in: .whitespaces).isEmpty || vm.url.trimmingCharacters(in: .whitespaces).isEmpty)

            if vm.isBusy {
                ProgressView().controlSize(.small)
            }
            Spacer()
        }
    }
}

// MARK: - App Delegate (Zero Dock Icon + Exit on Window Close)

final class StudioAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        DispatchQueue.main.async {
            NSApp.activate()
            NSApp.windows.first?.makeKeyAndOrderFront(nil)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return true
    }
}

// MARK: - Entry Point (supports headless `--sync` for CLI/Agents + GUI)

@main
struct MenuBarWebAppStudioEntry {
    static func main() {
        if CommandLine.arguments.contains("--sync") {
            do {
                let paths = try WebAppBuilder.syncAllFromJSON()
                for p in paths {
                    print("Synced: \(p)")
                }
                exit(0)
            } catch {
                fputs("Sync failed: \(error.localizedDescription)\n", stderr)
                exit(1)
            }
        }
        MenuBarWebAppStudioApp.main()
    }
}

struct MenuBarWebAppStudioApp: App {
    @NSApplicationDelegateAdaptor(StudioAppDelegate.self) var appDelegate

    var body: some Scene {
        WindowGroup("WebApp Alchemy") {
            ContentView()
        }
        .windowResizability(.contentMinSize)
    }
}
