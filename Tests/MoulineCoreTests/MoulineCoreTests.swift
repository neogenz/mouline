import Foundation
import Testing
@testable import MoulineCore

private let noon = Calendar.current.date(from: DateComponents(year: 2026, month: 1, day: 20, hour: 12))!

private func reading(_ change: (inout Reading) -> Void = { _ in }) -> Reading {
    var reading = Reading(
        date: noon, seconds: 60, bootDate: noon - 500_000, verdict: .normal, heatLevel: 0, speedGHz: 3.2, fullSpeedGHz: 3.23,
        totalCores: 10, allowedCores: 10, busyCores: 2, loadAverage: 3, powerLimitWatts: 255, chipCelsius: 60, fanRPM: 1500,
        fanTargetRPM: 1500, memoryPressure: 1, memoryUsedGB: 16, swapUsedGB: 0, consumers: [])
    change(&reading)
    return reading
}

@Test func verdictNamesTheWorstCauseFirst() {
    #expect(Verdict(reading()) == .normal)
    #expect(Verdict(reading { $0.fanTargetRPM = 0 }) == .normal, "fans stopped without a limit: the Mac is just quiet")
    #expect(Verdict(reading { $0.powerLimitWatts = 30 }) == .normal, "a limit with the fans on is how macOS is meant to work")
    #expect(Verdict(reading { $0.fanTargetRPM = nil; $0.powerLimitWatts = 8 }) == .normal, "unreadable sensor: do not blame the fans")
    #expect(Verdict(reading { $0.busyCores = 8.6 }) == .busy)
    #expect(Verdict(reading { $0.allowedCores = 6; $0.busyCores = 5.5 }) == .busy)
    #expect(Verdict(reading { $0.loadAverage = 20 }) == .busy)
    #expect(Verdict(reading { $0.memoryPressure = 4; $0.loadAverage = 200 }) == .memoryFull)
    #expect(Verdict(reading { $0.heatLevel = 2; $0.speedGHz = 2; $0.memoryPressure = 4 }) == .hot)
    #expect(Verdict(reading { $0.heatLevel = 2; $0.speedGHz = nil }) == .hot, "unreadable speed: trust macOS")
    #expect(Verdict(reading { $0.heatLevel = 2 }) == .normal, "warm, but still at full speed")
    #expect(Verdict(reading { $0.fanTargetRPM = 0; $0.powerLimitWatts = 7.7; $0.heatLevel = 2; $0.loadAverage = 200 }) == .stuckInSleepMode)
    let asleep = reading { $0.fanTargetRPM = 0; $0.powerLimitWatts = 7.7; $0.heatLevel = 2; $0.speedGHz = 1 }
    #expect(Verdict(asleep, isAwake: false) == .normal, "a short wake-up during sleep is meant to be slow")
}

@Suite struct ConsumerTests {
    private typealias Entry = ProcessTable.Entry
    private let website = ProcessTable.Owner(name: "Website", conversation: "abc", folder: "~/site")

    private func consumers(
        _ before: [pid_t: Entry], _ after: [pid_t: Entry], busy: Double? = nil, _ conversations: [pid_t: ProcessTable.Owner] = [:],
        folders: [pid_t: String] = [:], responsible: [pid_t: pid_t] = [:]
    ) -> [Reading.Consumer] {
        let shares = ProcessTable(entries: after).shares(
            since: ProcessTable(entries: before), seconds: 10, conversations: conversations,
            describe: { .init(name: ($1 as NSString).lastPathComponent, folder: folders[$0]) }, responsible: { responsible[$0] })
        let counted = shares.values.flatMap(\.values).reduce(0) { $0 + max(0, $1.time) }
        return ProcessTable.consumers(shares, seconds: 10, busyCores: busy ?? counted / 10)
    }

    private func cores(_ list: [Reading.Consumer]) -> [String: Double] {
        Dictionary(uniqueKeysWithValues: list.map { ($0.name, $0.cores) })
    }

    private func entry(_ parent: pid_t, _ path: String, _ time: Double, ended: Double = 0, start: time_t = 1) -> Entry {
        Entry(parent: parent, start: start, path: path, time: time, endedTime: ended)
    }

    @Test func workGoesToTheConversationThatStartedIt() throws {
        let claude = entry(5, "/Applications/Claude.app/Contents/claude", 0)
        let list = consumers(
            [10: claude, 11: entry(10, "/bin/zsh", 0), 12: entry(11, "/opt/homebrew/bin/node", 100)],
            [10: claude, 11: entry(10, "/bin/zsh", 0), 12: entry(11, "/opt/homebrew/bin/node", 130)], [10: website],
            folders: [12: "~/site/api"])
        let first = try #require(list.first)
        #expect((first.name, first.conversation, first.folder, first.cores) == ("Website", "abc", "~/site", 3))
        #expect(first.programs.first == .init(name: "node", folder: "~/site/api", cores: 3, memoryGB: 0))
        #expect(cores(list)["Claude"] == nil)
    }

    @Test func aServerLeftInTheBackgroundKeepsItsConversation() {
        let list = consumers([:], [10: entry(1, "/opt/claude", 0), 12: entry(1, "/opt/node", 20)], [10: website], responsible: [12: 10])
        #expect(cores(list)["Website"] == 2)
    }

    @Test func endedChildIsNotCountedTwice() throws {
        // Child 12 had done 100 s; it does 10 more, ends, and its parent inherits the 110.
        let list = consumers(
            [11: entry(1, "/opt/homebrew/bin/make", 0), 12: entry(11, "/opt/homebrew/bin/clang", 100)],
            [11: entry(1, "/opt/homebrew/bin/make", 0, ended: 110)])
        #expect(list.first?.name == "make" && list.first?.programs.first == .init(name: "ended commands", folder: nil, cores: 1, memoryGB: 0))
    }

    @Test func endedChildAndParentAreNotCountedTwice() {
        // 12 and its parent 11 end together: 10 inherits their 100 and 5 s from before, and 10 new ones.
        let list = consumers(
            [10: entry(1, "/opt/homebrew/bin/make", 0), 11: entry(10, "/bin/zsh", 5), 12: entry(11, "/opt/homebrew/bin/clang", 100)],
            [10: entry(1, "/opt/homebrew/bin/make", 0, ended: 115)])
        #expect(cores(list)["make"] == 1)
    }

    @Test func aProgramKilledWithItsParentDoesNotEraseTheOtherCommands() {
        // Nobody inherits the 100 s of 12, killed together with its shell. The 50 s come from another command.
        let list = consumers(
            [10: entry(1, "/opt/claude", 0), 11: entry(10, "/bin/zsh", 0), 12: entry(11, "/opt/node", 100)],
            [10: entry(1, "/opt/claude", 0, ended: 50)], [10: website])
        #expect(cores(list)["Website"] == 5)
    }

    @Test func aParentThatEndedTooStillOwesWhatWasCounted() {
        // 11 has ended as well and waits for its own parent: it will hand over the 100 s of 12 at the next look.
        var waiting = entry(10, "/opt/make", 0)
        waiting.isStale = true
        let before: [pid_t: Entry] = [10: entry(1, "/opt/claude", 0), 11: entry(10, "/opt/make", 0), 12: entry(11, "/opt/node", 100)]
        let first = ProcessTable(entries: [10: entry(1, "/opt/claude", 0), 11: waiting])
        let shares = first.shares(since: ProcessTable(entries: before), seconds: 10, conversations: [10: website], responsible: { _ in nil })
        #expect(shares[website]?[.ended]?.time == -100)
    }

    @Test func theSumNeverExceedsWhatTheProcessorDid() {
        // `sudo` ends and hands over 600 s of compilers already counted by name, while the processor did 20 s in all.
        let list = consumers(
            [10: entry(1, "/opt/claude", 0), 12: entry(1, "/opt/node", 0)],
            [10: entry(1, "/opt/claude", 0, ended: 600), 12: entry(1, "/opt/node", 15)], busy: 2, [10: website])
        #expect(cores(list) == ["node": 1.5, "Website": 0.5, "macOS": 0])
    }

    @Test func aParentEndingDuringTheLookKeepsWhatItsChildrenDid() throws {
        // Launchd stands for a program of ours that has just ended: only `ps` still had its time.
        let start = try #require(ProcessTable.current().entries[1]).start
        let last = Entry(parent: 10, start: start, path: "/opt/make", time: 5, endedTime: 1000, memory: 99)
        let entry = try #require(ProcessTable.current(after: ProcessTable(entries: [1: last])).entries[1])
        #expect(entry.path == "/opt/make" && entry.time == 5 && entry.endedTime == 1000 && entry.memory == 0 && entry.isStale)
    }

    @Test func reusedNumberIsANewProgram() {
        let list = consumers([12: entry(1, "/opt/a", 500, start: 1)], [12: entry(1, "/opt/b", 20, start: 9)])
        #expect(cores(list) == ["b": 2, "macOS": 0])
    }

    @Test func appsToolsAndSystemAreNamed() throws {
        let after: [pid_t: Entry] = [
            20: entry(1, "/Applications/Browser.app/Contents/Frameworks/X/Helpers/Browser Helper.app/Contents/MacOS/Browser Helper", 10),
            21: entry(1, "/System/Library/Frameworks/Virtualization.framework/X/com.apple.Virtualization.VirtualMachine", 20),
            22: entry(1, "/bin/zsh", 0), 23: entry(22, "/usr/local/bin/node", 30),
            24: entry(1, "/usr/libexec/trustd", 5), 25: entry(1, "/sbin/launchd", 0),
            26: entry(1, "/Applications/Boxes.app/Contents/MacOS/Boxes", 0),
        ]
        let list = consumers([:], after, busy: 8, folders: [23: "~/work/server"], responsible: [21: 26, 24: 24])
        #expect(cores(list) == ["Browser": 1, "Boxes": 2, "node (server)": 3, "macOS": 2])
        let system = try #require(list.first { $0.name == "macOS" })
        #expect(system.programs.map(\.name) == ["kernel and unnamed", "trustd"] && system.programs.map(\.cores) == [1.5, 0.5])
    }

    @Test func aSystemParentThatDoesNotTellIsLeftAlone() {
        // Child 12 had done 100 s and ends; its parent 11 belongs to the system, which never says what its children did.
        let system = Entry(parent: 1, start: 1, path: "/opt/guard", time: 5)
        let list = consumers([11: system, 12: entry(11, "/opt/scan", 100), 13: entry(11, "/opt/scan", 0)], [11: system, 13: entry(11, "/opt/scan", 0, ended: 20)])
        #expect(cores(list)["guard"] == 2)
    }

    @Test func programsThatDoLittleAreGrouped() {
        let list = consumers([:], [30: entry(1, "/Applications/A.app/a", 0.05), 31: entry(30, "/Applications/A.app/b", 0.05), 32: entry(30, "/bin/c", 5)])
        #expect(list.first { $0.name == "A" }?.programs.map(\.name) == ["c", "small programs"])
    }

    @Test func parentLoopEnds() {
        #expect(cores(consumers([:], [30: entry(31, "/opt/a", 10), 31: entry(30, "/opt/b", 0)]))["b"] == 1)
    }

    @Test func scriptsAreNamedAndCodeIsNeverKept() {
        #expect(ProcessTable.script(in: ["node", "/site/node_modules/.bin/vitest", "--token", "secret"]) == "vitest")
        #expect(ProcessTable.script(in: ["/usr/bin/env", "python3", "tools/build.py"]) == "env")
        #expect(ProcessTable.script(in: ["next-server (v16.1)"]) == "next-server")
        #expect(ProcessTable.script(in: ["npm run deploy --key abc/secret", ""]) == "npm")
        #expect(ProcessTable.script(in: ["/Library/Application Support/node", "server.js"]) == "server.js")
        for code in [["zsh", "-c", "curl secret"], ["zsh", "-lc", "secret"], ["node", "--eval", "secret"], ["node", "--eval=secret"], ["python3", "-", "secret"], ["node", "-p", "secret"], ["bash", "-s", "secret"], ["python3", "print('secret')"], ["node", "-r", "secret/config", "app.js"], ["php", "-r", "echo('secret');"]] {
            #expect(ProcessTable.script(in: code) == nil)
        }
        #expect(ProcessTable.script(in: ["zsh"]) == nil && ProcessTable.script(in: []) == nil)
    }
}

@Suite final class FileTests {
    private let folder = URL.temporaryDirectory.appending(path: "mouline-\(UUID())")
    private var history: History { History(folder: folder) }
    private var files: [String] { get throws { try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() } }

    deinit { try? FileManager.default.removeItem(at: folder) }

    @Test func historyKeepsWhatWasWrittenAndSkipsACutLine() throws {
        let first = reading(), second = reading { $0.date += 86_400; $0.powerLimitWatts = nil; $0.speedGHz = nil }
        try history.append(first)
        let handle = try FileHandle(forWritingTo: folder.appending(path: "2026-01-20.jsonl"))
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("{\"date\":\"2026-".utf8))
        try handle.close()
        let afterCrash = reading { $0.date += 60 }
        try history.append(afterCrash)
        try history.append(second)
        #expect(try files == ["2026-01-20.jsonl", "2026-01-21.jsonl"])
        #expect(history.readings(since: first.date, until: second.date) == [first, afterCrash, second])
        #expect(history.readings(since: first.date + 1, until: second.date - 1) == [afterCrash])
        let text = try String(contentsOf: folder.appending(path: "2026-01-20.jsonl"), encoding: .utf8)
        #expect(text.hasPrefix("{") && text.hasSuffix("}\n") && text.split(separator: "\n", omittingEmptySubsequences: false).count == 4)
    }

    @Test func oldDaysAreCompressedAndStillRead() throws {
        let days = [0, 1, 4].map { day in reading { $0.date += Double(day) * 86_400 } }
        try history.append(days[0])
        try Data().write(to: folder.appending(path: "2020-notes.txt"))
        for day in days.dropFirst() { try history.append(day) }
        #expect(try files == ["2020-notes.txt", "2026-01-20.jsonl.gz", "2026-01-21.jsonl", "2026-01-24.jsonl"])
        #expect(history.readings(since: days[0].date, until: days[2].date) == days)
        let rights = try FileManager.default.attributesOfItem(atPath: folder.path + "/2026-01-20.jsonl.gz")[.posixPermissions] as? Int
        #expect(rights == 0o600, "titles and folders are for this user only")
    }

    @Test func aTripToAnotherTimeZoneLosesNothing() throws {
        // The same moment is already tomorrow further east, still yesterday further west.
        for name in ["2026-01-19.jsonl", "2026-01-21.jsonl", "2026-01-21.jsonl.gz"] {
            try history.append(reading())
            try FileManager.default.moveItem(at: folder.appending(path: "2026-01-20.jsonl"), to: folder.appending(path: name))
        }
        #expect(history.readings(since: noon - 60, until: noon) == [reading(), reading()], "one file per day, compressed or not")
    }

    @Test func linesOfTheFirstVersionAreStillRead() throws {
        // Macs keep such lines for good: if this fails, correct the code, never these lines.
        let states = ["stuckInSleepMode", "hot", "memoryFull", "busy", "normal"]
        let lines = states.map {
            #"{"allowedCores":8,"bootDate":"2026-01-14T09:45:07+01:00","busyCores":6.35,"chipCelsius":66.3,"consumers":[{"conversation":"abc","cores":4,"folder":"~/site","memoryGB":2.5,"name":"Website","programs":[{"cores":4,"folder":"~/site","memoryGB":2.5,"name":"node vitest"}]}],"date":"2026-01-20T12:00:00+01:00","fanRPM":0,"fanTargetRPM":0,"fullSpeedGHz":3.23,"heatLevel":2,"loadAverage":52.5,"memoryPressure":1,"memoryUsedGB":21,"powerLimitWatts":7.6,"seconds":60,"speedGHz":1.06,"swapUsedGB":6.7,"totalCores":10,"verdict":"\#($0)"}"#
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(lines.joined(separator: "\n").utf8).write(to: folder.appending(path: "2026-01-20.jsonl"))
        let read = history.readings(since: noon - 86_400, until: noon + 86_400)
        #expect(read.map(\.verdict.rawValue) == states)
        let old = try JSONSerialization.jsonObject(with: Data(lines[0].utf8)) as! [String: NSObject]
        let new = try JSONSerialization.jsonObject(with: History.encoder().encode(#require(read.first))) as! [String: NSObject]
        for (field, value) in old where !["date", "bootDate"].contains(field) { #expect(new[field] == value, "\(field)") }
    }

    @Test func guideDescribesEveryField() throws {
        history.writeGuide(command: "/A/Mouline")
        let guide = try String(contentsOf: folder.appending(path: "README.md"), encoding: .utf8)
        #expect(guide.contains("\"/A/Mouline\" --report"))
        let consumer = Reading.Consumer(name: "a", conversation: "b", folder: "c", cores: 1, memoryGB: 1, programs: [.init(name: "d", folder: "e", cores: 1, memoryGB: 1)])
        let line = try JSONSerialization.jsonObject(with: History.encoder().encode(reading { $0.consumers = [consumer] })) as! [String: Any]
        for field in Set(line.keys).union((line["consumers"] as! [[String: Any]])[0].keys) { #expect(guide.contains("`\(field)`"), "\(field)") }
        for verdict in Verdict.allCases { #expect(guide.contains("- `\(verdict.rawValue)`")) }
    }

    @Test func onlyRunningConversationsAreNamed() throws {
        let sessions = folder.appending(path: ".claude-work/sessions")
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        let start = "Thu Dec 31 06:58:47 2026"
        for (pid, rest) in [40: #""name":"Website","cwd":"/work/site""#, 41: #""cwd":"/work""#, 42: #""name":"Closed""#] {
            try Data(#"{"pid":\#(pid),"sessionId":"abcdefghij","procStart":"\#(start)",\#(rest)}"#.utf8).write(to: sessions.appending(path: "\(pid).json"))
        }
        let time: time_t = 1_798_700_327
        let table = ProcessTable(entries: [
            40: .init(parent: 1, start: time, path: "", time: 0), 41: .init(parent: 1, start: time, path: "", time: 0),
            42: .init(parent: 1, start: time + 500, path: "", time: 0),
        ])
        #expect(
            conversations(in: table, home: folder.path) == [
                40: .init(name: "Website", conversation: "abcdefghij", folder: "/work/site"),
                41: .init(name: "abcdefgh", conversation: "abcdefghij", folder: "/work"),
            ])
    }

    @Test func reportSaysWhoComputedAndWhen() async throws {
        func conversation(_ name: String, _ id: String, _ cores: Double) -> Reading.Consumer {
            .init(name: name, conversation: id, folder: "~/site", cores: cores, memoryGB: cores, programs: [.init(name: "node vitest", folder: "~/site/api", cores: cores, memoryGB: 1)])
        }
        // One hour with Website, renamed on the way, then one hour with another one, after a restart.
        try history.append(reading { $0.seconds = 1800; $0.busyCores = 4; $0.consumers = [conversation("Untitled", "abc", 4)] })
        try history.append(reading { $0.date += 1800; $0.seconds = 1800; $0.busyCores = 4; $0.verdict = .busy; $0.speedGHz = 1; $0.consumers = [conversation("Website", "abc", 2)] })
        try history.append(reading { $0.date += 86_400; $0.seconds = 3600; $0.busyCores = 1; $0.bootDate = noon + 80_000; $0.consumers = [conversation("Shop", "def", 1)] })
        let text = await Report.text(history, DateInterval(start: noon - 3600, end: noon + 90_000))
        for line in [
            "- Recorded: 2 h 0 min of 26 h 0 min",
            "- Not recorded (Mac asleep or off, or Mouline closed): 2026-01-20 12:30 to 2026-01-21 11:00; 2026-01-21 12:00 to 2026-01-21 13:00; 2026-01-20 11:00 to 2026-01-20 11:30",
            "- States: normal 1 h 30 min, busy 30 min",
            "- Average: 2.6 GHz, 2.5 busy cores",
            "- Restarts: 2026-01-21 10:13",
            "1. Website: 3.00 (60 %), up to 4.0 GB, seen from 2026-01-20 12:00 to 2026-01-20 12:30",
            "   Claude Code conversation abc, opened in ~/site",
            "   - node vitest in ~/site/api: 3.00",
            "2. Shop: 1.00 (20 %), up to 1.0 GB, seen from 2026-01-21 12:00 to 2026-01-21 12:00",
            "| Hour | Recorded | GHz | Busy cores | States | Top three, in core-hours |",
            "| 2026-01-20 12:00 | 1 h 0 min | 2.1 | 4.0 | busy 30 min, normal 30 min | Website 3.00 |",
        ] { #expect(text.contains(line + "\n"), "\(line)") }
        let nothing = await Report.text(history, DateInterval(start: noon - 7200, end: noon - 3600))
        #expect(nothing.hasPrefix("Nothing recorded"))
    }

    @Test func reportAddsUpToolsWithTheSameName() async throws {
        let tools = ["~/a/api", "~/b/api"].map { Reading.Consumer(name: "make (api)", conversation: nil, folder: $0, cores: 1, memoryGB: 1, programs: []) }
        try history.append(reading { $0.seconds = 3600; $0.consumers = tools })
        #expect(await Report.text(history, DateInterval(start: noon - 3600, end: noon + 1)).contains("1. make (api): 2.00 (100 %)"))
    }
}

@Test func reportPeriodsAreUnderstood() throws {
    func period(_ words: String...) -> [Double]? {
        Report.period(words, now: noon).map { [$0.start.timeIntervalSince(noon) / 3600, $0.end.timeIntervalSince(noon) / 3600] }
    }
    #expect(period() == [-24, 0])
    #expect(period("2026-01-19") == [-36, -12])
    #expect(period("2026-01-20") == [-12, 0], "a day that is not over stops now")
    #expect(period("2026-01-20T10:30") == [-1.5, 0] && period("2026-01-20T10:30:00") == [-1.5, 0])
    #expect(period("2026-01-18", "2026-01-19") == [-60, -12], "both days are included")
    #expect(period("2025-12") == [-24 * 50 - 12, -24 * 19 - 12])
    #expect(period("yesterday") == nil && period("2026-01-20", "?") == nil && period("2027") == nil && period("2026-01-20", "2026-01-01") == nil)
}

@Test func curvesAverageAndBreakAtHoles() {
    let list = [(0.0, 1.0), (60, 3), (300, 2), (3600, 4)].map { offset, busy in reading { $0.date += offset; $0.busyCores = busy } }
    let result = points(list, every: 300)
    #expect(result.map(\.busyCores) == [2, 2, 4])
    #expect(result.map(\.segment) == [0, 0, 1])
    let close = points([0, 5, 105, 300].map { offset in reading { $0.date += offset } }, every: 1)
    #expect(close.map(\.segment) == [0, 0, 0, 1], "100 seconds apart on a busy Mac, then a real hole")
    let restart = points([(0.0, 0.0), (64, 2), (192, 600)].map { offset, boot in reading { $0.date += offset; $0.bootDate += boot } }, every: 1)
    #expect(restart.map(\.segment) == [0, 0, 1], "a restart is a hole, however short")
}

@Test func aLiveReadingReplacesTheSavedOneBesideIt() {
    func at(_ offsets: [Double]) -> [Reading] { offsets.map { offset in reading { $0.date += offset } } }
    #expect(merge(at([0, 64, 128, 192]), at([60, 65, 190, 195])) == at([0, 60, 65, 128, 190, 195]), "the panel was closed for two minutes")
}

@Test func curvesStartAtTheEdgeOfThePeriod() {
    let list = [0, 60, 120, 180].map { offset in reading { $0.date += offset } }
    #expect(recent(list, over: 100) == list[1...], "one reading more than the period holds")
    #expect(recent(list, over: 3600) == list[...] && recent([], over: 100).isEmpty)
}

@Test func roundTimesAreWrittenUnderTheCurves() {
    func times(_ period: TimeInterval) -> [Double] { ticks(over: period, until: noon + 160).map { $0.timeIntervalSince(noon) / 60 } }
    #expect(times(300) == [-1, 0, 1, 2])
    #expect(times(1800) == [-20, -10, 0])
    #expect(times(3600) == [-45, -30, -15])
    #expect(times(6 * 3600) == [-240, -120])
    #expect(times(12 * 3600) == [-540, -360, -180])
    #expect(times(86_400) == [-1080, -720, -360])
}

@Test func onlyRealRestartsAreMarked() {
    #expect(restarts([noon - 90_000, noon, noon + 2, noon + 9_000], since: noon - 80_000) == [noon, noon + 9_000])
}

@Test func closingThePanelStopsTheReadings() async throws {
    let reader = Reader()
    _ = try await reader.read()
    let loop = Task {
        try? await Task.sleep(for: .seconds(60))
        return try await reader.read()
    }
    loop.cancel()
    await #expect(throws: CancellationError.self) { try await loop.value }
}

@Test func anEndedProgramItsParentHasNotNotedKeepsItsPath() async throws {
    var pid: pid_t = 0
    var arguments = [strdup("sleep"), strdup("0.3"), nil]
    defer { arguments.forEach { free($0) } }
    #expect(posix_spawn(&pid, "/bin/sleep", nil, nil, &arguments, nil) == 0)
    let alive = ProcessTable.current()
    try await Task.sleep(for: .seconds(1))
    let ended = ProcessTable.current(after: alive), unseen = ProcessTable.current()
    waitpid(pid, nil, 0)
    #expect(ended.entries[pid]?.path == "/bin/sleep" && unseen.entries[pid] == nil)
}

@Test func aFailureOfPsDoesNotCountThePastAgain() throws {
    let first = ProcessTable.current(), second = ProcessTable.current(after: first, systemTimes: [:])
    #expect(try #require(first.entries[1]).time > 0 && second.entries[1]?.time == first.entries[1]?.time)
}

@Test func aProgramDeletedWhileItRunsKeepsItsName() throws {
    let program = URL.temporaryDirectory.appending(path: "mouline-\(UUID())"), source = program.appendingPathExtension("c")
    try Data("#include <unistd.h>\nint main(void) { write(1, \"!\", 1); sleep(5); }".utf8).write(to: source)
    _ = try output(of: "/usr/bin/clang", source.path, "-o", program.path)
    let process = Process(), started = Pipe()
    process.executableURL = program
    process.standardOutput = started
    try process.run()
    defer { process.terminate() }
    _ = try started.fileHandleForReading.read(upToCount: 1)
    for file in [source, program] { try FileManager.default.removeItem(at: file) }
    let path = try #require(ProcessTable.current().entries[process.processIdentifier]?.path)
    #expect(path.hasPrefix("mouline-"))
}

@Test func aCommandThatEndedBeforeTheReadingKeepsItsName() async throws {
    let reader = Reader(), command = Process()
    _ = try await reader.read()
    command.executableURL = URL(filePath: "/usr/bin/yes")
    command.standardOutput = FileHandle.nullDevice
    try command.run()
    try await Task.sleep(for: .seconds(1))
    await reader.lookAround()
    command.terminate()
    command.waitUntilExit()
    let programs = try await reader.read().consumers.flatMap(\.programs)
    #expect(programs.contains { $0.name == "yes" && $0.cores > 0.2 })
}

@Test func thisMacCanBeRead() async throws {
    let reading = try await Reader().read()
    #expect(reading.totalCores > 0 && (1...reading.totalCores).contains(reading.allowedCores))
    #expect(reading.busyCores > 0 && reading.busyCores <= Double(reading.totalCores))
    #expect(!reading.consumers.isEmpty && reading.consumers.allSatisfy { !$0.programs.isEmpty })
    #expect(reading.memoryUsedGB > 1 && reading.bootDate < reading.date)
    #expect(ProcessTable.current().entries[1]?.time ?? 0 > 0, "launchd belongs to the system")
    #expect(Machine.isAwake, "somebody runs the tests")
    #expect(ProcessTable.seconds("75:03.20") == 4503.2)
    if let speed = reading.speedGHz { #expect((0.3...6).contains(speed)) }
    if let speed = reading.fullSpeedGHz { #expect((2...6).contains(speed)) }
}
