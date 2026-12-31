import MoulineCore
import SwiftUI

struct MoulineApp: App {
    /// `--history` changes it, to try the app without touching the real readings.
    @MainActor static var history = History()
    @State private var model = Model(history: Self.history)

    var body: some Scene {
        MenuBarExtra {
            Panel(model: model)
        } label: {
            MenuBarLabel(model: model)
        }
        .menuBarExtraStyle(.window)
    }
}

/// Always present in the menu bar, so the readings live here.
private struct MenuBarLabel: View {
    let model: Model

    var body: some View {
        let verdict = model.current?.verdict
        HStack(spacing: 4) {
            // The menu bar ignores `accessibilityLabel`: VoiceOver reads the description of the image.
            Image(nsImage: NSImage(systemSymbolName: (verdict ?? .normal).symbol, accessibilityDescription: Texts.menuBarSpoken(verdict)) ?? NSImage())
            if let word = verdict?.word { Text(word) }
        }
        .task { await model.record() }
    }
}
