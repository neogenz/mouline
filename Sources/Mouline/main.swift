import AppKit
import MoulineCore
import SwiftUI

let arguments = Array(CommandLine.arguments.dropFirst())
let command = Bundle.main.executablePath ?? CommandLine.arguments[0]

func values(after flag: String) -> [String] {
    arguments.firstIndex(of: flag).map { arguments[($0 + 1)...].prefix { !$0.hasPrefix("-") } }.map(Array.init) ?? []
}

if let folder = values(after: "--history").first { MoulineApp.history = History(folder: URL(filePath: folder)) }

if arguments.contains("--report") {
    guard let period = Report.period(values(after: "--report")) else {
        print("Give a day (2026-12-31), a month (2026-12), a year (2026) or two moments (2026-12-31T14:00 2026-12-31T16:00).")
        exit(2)
    }
    print(await Report.text(MoulineApp.history, period), terminator: "")
} else if arguments.contains("--reading") {
    print(String(decoding: try History.encoder(isPretty: true).encode(await Reader().read()), as: UTF8.self))
} else if let path = values(after: "--capture").first {
    let model = Model(history: MoulineApp.history)
    await model.load()
    if let index = values(after: "--hover").first.flatMap({ Int($0) }) { model.hovered = model.readings[index] }
    try capture(model, to: URL(filePath: path), isDark: arguments.contains("--dark"))
} else if arguments.contains(where: { $0.hasPrefix("--") && $0 != "--history" }) {
    print(Guide.text(command: command))
} else if NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "").contains(where: { $0 != .current }) {
    // A second copy would write every reading twice.
    print("\(Texts.appName) is already open. See --help.")
} else {
    MoulineApp.main()
}

/// Draws the panel without showing it and writes it as a PNG.
@MainActor
func capture(_ model: Model, to file: URL, isDark: Bool) throws {
    NSApplication.shared.setActivationPolicy(.prohibited)
    NSApplication.shared.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
    let view = NSHostingView(rootView: Panel(model: model).environment(\.isCapture, true))
    let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
    window.contentView = view
    window.setContentSize(view.fittingSize)
    RunLoop.main.run(until: .now + 0.8)
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width * 2), pixelsHigh: Int(view.bounds.height * 2), bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    bitmap.size = view.bounds.size
    view.cacheDisplay(in: view.bounds, to: bitmap)
    try bitmap.representation(using: .png, properties: [:])!.write(to: file)
}
