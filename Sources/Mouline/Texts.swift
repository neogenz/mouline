import Foundation
import MoulineCore
import SwiftUI

/// What the app says of each verdict.
extension Verdict {
    var symbol: String {
        switch self {
        case .stuckInSleepMode: "fan.slash"
        case .hot: "thermometer.high"
        case .memoryFull: "memorychip"
        case .busy: "gauge.with.dots.needle.100percent"
        case .normal: "gauge.with.dots.needle.33percent"
        }
    }

    /// The word in the menu bar; none when all is well.
    var word: String? {
        switch self {
        case .stuckInSleepMode, .hot: say("Slowed", "Ralenti")
        case .memoryFull: say("Memory", "Mémoire")
        case .busy: say("Busy", "Chargé")
        case .normal: nil
        }
    }

    var title: String {
        switch self {
        case .stuckInSleepMode: say("Slowed by mistake", "Ralenti par erreur")
        case .hot: say("Slowed by heat", "Ralenti par la chaleur")
        case .memoryFull: say("Memory full", "Mémoire pleine")
        case .busy: say("Very busy", "Très chargé")
        case .normal: say("All is well", "Tout va bien")
        }
    }

    var color: Color {
        switch self {
        case .stuckInSleepMode, .hot, .memoryFull: Palette.danger
        case .busy: Palette.confirm
        case .normal: Palette.safe
        }
    }

    func detail(_ reading: Reading, isPast: Bool) -> String {
        switch self {
        case .stuckInSleepMode:
            say("macOS stopped the fans.", "macOS a coupé les ventilateurs.")
                + (isPast ? "" : say(" Restart, then type your password right away.", " Redémarre et tape ton mot de passe tout de suite."))
        case .hot: say("macOS slows the Mac down to cool it.", "macOS réduit la vitesse pour refroidir le Mac.")
        case .memoryFull, .busy, .normal:
            ranked(reading.consumers).first.map { say("Using the most: \($0.name).", "Le plus gourmand : \($0.name).") } ?? ""
        }
    }

    /// The biggest first: by memory when memory is what is missing, by computing otherwise.
    func ranked(_ consumers: [Reading.Consumer]) -> [Reading.Consumer] {
        self == .memoryFull ? consumers.sorted { $0.memoryGB > $1.memoryGB } : consumers
    }
}

private func say(_ english: String, _ french: String) -> String { Texts.isFrench ? french : english }

enum Texts {
    static let isFrench = Bundle.preferredLocalizations(from: ["en", "fr"], forPreferences: Locale.preferredLanguages).first == "fr"
    static let locale = Locale(identifier: isFrench ? "fr_FR" : "en_\(Locale.current.region?.identifier ?? "US")")

    static let appName = "Mouline"
    static let firstReading = say("First reading…", "Premier relevé…")
    static let now = say("Now", "Maintenant")
    static let speed = say("Speed", "Vitesse")
    static let busyCores = say("Busy cores", "Cœurs occupés")
    static let chip = say("Chip", "Puce")
    static let fans = say("Fans", "Ventilateurs")
    static let powerLimit = say("Power allowed", "Puissance permise")
    static let memory = say("Memory", "Mémoire")
    static let consumers = say("Who is computing", "Qui calcule")
    static let coresColumn = say("Cores", "Cœurs")
    static let period = say("Period", "Période")
    static let restart = say("Restart", "Redémarrage")
    static let openAtLogin = say("Open at login", "Ouvrir au démarrage")
    static let options = "Options"
    static let showReadings = say("Show readings", "Afficher les relevés")
    static let quit = say("Quit \(appName)", "Quitter \(appName)")
    static let noLimit = say("No limit", "Sans limite")
    static let unknown = "?"
    static let notSaved = say("Readings are no longer saved:", "Les relevés ne s'enregistrent plus :")

    static func menuBarSpoken(_ verdict: Verdict?) -> String {
        let state = verdict?.title ?? firstReading
        return say("\(appName): \(state)", "\(appName) : \(state)")
    }
    static func number(_ value: Double, _ decimals: Int = 1) -> String {
        value.formatted(.number.precision(.fractionLength(decimals)).locale(locale))
    }
    static func gigabytes(_ value: Double) -> String { "\(number(value)) \(say("GB", "Go"))" }
    static func fanSpeed(_ value: Double) -> String { "\(number(value, 0)) \(say("rpm", "tr/min"))" }
    static func outOf(_ value: String) -> String { say("of \(value)", "sur \(value)") }
    static func allowed(_ reading: Reading) -> String {
        guard reading.allowedCores < reading.totalCores else { return outOf("\(reading.totalCores)") }
        return say("\(reading.allowedCores) allowed of \(reading.totalCores)", "\(reading.allowedCores) permis sur \(reading.totalCores)")
    }
    static func swapped(_ value: Double) -> String { "\(number(value)) \(say("on disk", "sur disque"))" }
    static func time(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.wide).hour().minute().locale(locale)).capitalized(with: locale)
    }
    static func duration(_ seconds: Double) -> String { seconds < 3600 ? "\(number(seconds / 60, 0)) min" : "\(number(seconds / 3600, 0)) h" }
    static func chartSpoken(_ title: String, _ seconds: Double, _ values: [Double]) -> String {
        guard let low = values.min(), let high = values.max(), let last = values.last else { return title }
        let period = Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes], width: .wide).locale(locale))
        return say(
            "\(title) over \(period): from \(number(low)) to \(number(high)), \(number(last)) at the end.",
            "\(title) sur \(period) : de \(number(low)) à \(number(high)), \(number(last)) à la fin.")
    }
}
