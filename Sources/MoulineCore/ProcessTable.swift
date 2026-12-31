import Darwin
import Foundation

/// Every program at one moment, with the computing it has done.
struct ProcessTable {
    struct Owner: Hashable {
        var name: String
        var conversation: String?
        var folder: String?
    }

    /// A program as a person would name it: `node vitest`, and the folder it works in.
    struct Program: Hashable {
        var name: String
        var folder: String?

        /// Computing by programs that ended between two looks: macOS only keeps their total.
        static let ended = Program(name: "ended commands")
        static let small = Program(name: "small programs")
        static let unnamed = Program(name: "kernel and unnamed")
    }

    struct Entry {
        var parent: pid_t
        var start: time_t
        var path: String
        /// Seconds of computing.
        var time: Double
        /// Seconds of computing by its children that have ended; nil for the programs of the system, which do not tell.
        var endedTime: Double?
        var memory: Int64 = 0
        /// These figures are the last known ones, not the present ones.
        var isStale = false
    }

    var entries: [pid_t: Entry]

    static func current(after earlier: ProcessTable? = nil, systemTimes: [pid_t: Double] = systemTimes()) -> ProcessTable {
        var request = [CTL_KERN, KERN_PROC, KERN_PROC_ALL]
        var size = 0
        guard sysctl(&request, 3, nil, &size, nil, 0) == 0 else { return ProcessTable(entries: [:]) }
        // Some extra room: programs start between the two calls.
        var list = [kinfo_proc](repeating: kinfo_proc(), count: size / MemoryLayout<kinfo_proc>.stride + 200)
        size = list.count * MemoryLayout<kinfo_proc>.stride
        guard sysctl(&request, 3, &list, &size, nil, 0) == 0 else { return ProcessTable(entries: [:]) }

        var entries: [pid_t: Entry] = [:]
        for process in list.prefix(size / MemoryLayout<kinfo_proc>.stride) where process.kp_proc.p_pid > 0 {
            let pid = process.kp_proc.p_pid, start = process.kp_proc.p_un.__p_starttime.tv_sec
            let last = earlier?.entries[pid].flatMap { $0.start == start ? $0 : nil }
            let usage = usage(of: pid), isSystem = last?.endedTime == nil
            // Ended and waiting for its parent to take note, ending right now, or `ps` failed: keep what was last seen.
            // Without it, the whole past of the program or of its children would be counted again.
            guard Int32(process.kp_proc.p_stat) != SZOMB, let time = usage?.time ?? (isSystem ? systemTimes[pid] : nil) else {
                entries[pid] = last
                entries[pid]?.memory = 0
                entries[pid]?.isStale = true
                continue
            }
            var path = path(of: pid)
            // A program updated or deleted while it runs has no path any more, only a short name.
            if path.isEmpty { path = withUnsafeBytes(of: process.kp_proc.p_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) } }
            entries[pid] = Entry(
                parent: process.kp_eproc.e_ppid, start: start, path: path, time: time, endedTime: usage?.endedTime, memory: usage?.memory ?? 0)
        }
        return ProcessTable(entries: entries)
    }

    /// Computing in seconds and memory in bytes, by program, for each conversation, app or tool.
    typealias Shares = [Owner: [Program: (time: Double, memory: Int64)]]

    /// Who computed since `earlier`, and the memory they hold now.
    func shares(
        since earlier: ProcessTable, seconds: Double, conversations: [pid_t: Owner], describe: (pid_t, String) -> Program = ProcessTable.describe,
        responsible: (pid_t) -> pid_t? = ProcessTable.responsible(for:)
    ) -> Shares {
        var shares: Shares = [:]
        func add(_ time: Double, _ memory: Int64, to owner: Owner, _ program: Program) {
            shares[owner, default: [:]][program, default: (0, 0)].time += time
            shares[owner]![program]!.memory += memory
        }
        for (pid, entry) in entries {
            let before = earlier.entries[pid].flatMap { $0.start == entry.start ? $0 : nil }
            let owner = owner(of: pid, conversations, describe, responsible)
            let used = max(0, entry.time - (before?.time ?? 0))
            let isSmall = !Self.isWorthNaming(cores: used / seconds, memoryGB: gigabytes(entry.memory))
            add(used, entry.memory, to: owner, isSmall ? .small : describe(pid, entry.path))
            add(max(0, (entry.endedTime ?? 0) - (before?.endedTime ?? 0)), 0, to: owner, .ended)
        }
        // The computing of an ended program goes to its parent, or higher if the parent ended too: take out what was already counted.
        for (pid, gone) in earlier.entries where entries[pid]?.start != gone.start {
            guard let heir = earlier.line(from: pid).first(where: { entries[$0]?.start == earlier.entries[$0]?.start }),
                let now = entries[heir], let received = now.endedTime
            else { continue }
            let counted = gone.time + (gone.endedTime ?? 0)
            // Killed together with its parent, it left its computing to nobody. One second of margin: the two are measured apart.
            guard now.isStale || counted <= received - (earlier.entries[heir]?.endedTime ?? 0) + 1 else { continue }
            add(-counted, 0, to: owner(of: heir, conversations, describe, responsible), .ended)
        }
        return shares
    }

    /// The same, as written in the history: most computing first, and the programs that do little together.
    static func consumers(_ shares: Shares, seconds: Double, busyCores: Double) -> [Reading.Consumer] {
        var shares = shares.mapValues { $0.mapValues { (time: max(0, $0.time), memory: $0.memory) } }
        let known = shares.values.flatMap(\.values).reduce(0) { $0 + $1.time }, real = busyCores * seconds
        // The rest was done by the kernel, and by programs of the system that ended.
        shares[system, default: [:]][.unnamed] = (max(0, real - known), 0)
        // Never more than the processor did: when `sudo` ends, it hands over the computing of programs already counted by name.
        let ended = shares.values.reduce(0) { $0 + ($1[.ended]?.time ?? 0) }
        if ended > 0, known > real {
            for owner in shares.keys { shares[owner]![.ended]?.time *= max(0, 1 - (known - real) / ended) }
        }

        return shares.map { owner, programs in
            var kept: [Program: (time: Double, memory: Int64)] = [:]
            for (program, share) in programs {
                let isSpecial = [.ended, .unnamed].contains(program)
                let isSmall = !isSpecial && !isWorthNaming(cores: share.time / seconds, memoryGB: gigabytes(share.memory))
                kept[isSmall ? .small : program, default: (0, 0)].time += share.time
                kept[isSmall ? .small : program]!.memory += share.memory
            }
            let list = kept.map {
                Reading.Program(name: $0.name, folder: $0.folder, cores: rounded($1.time / seconds), memoryGB: gigabytes($1.memory))
            }
            .filter { $0.cores > 0 || $0.memoryGB > 0 }
            return Reading.Consumer(
                name: owner.name, conversation: owner.conversation, folder: owner.folder, cores: rounded(list.reduce(0) { $0 + $1.cores }),
                memoryGB: rounded(list.reduce(0) { $0 + $1.memoryGB }),
                programs: list.sorted { ($0.cores, $0.memoryGB, $1.name) > ($1.cores, $1.memoryGB, $0.name) })
        }
        .sorted { ($0.cores, $0.memoryGB, $1.name) > ($1.cores, $1.memoryGB, $0.name) }
    }

    /// Hundreds of programs do next to nothing: they would fill the history and hide the others.
    static func isWorthNaming(cores: Double, memoryGB: Double) -> Bool { cores >= 0.05 || memoryGB >= 1 }

    static let system = Owner(name: "macOS")

    /// This program, then its parent, and so on.
    private func line(from pid: pid_t) -> [pid_t] {
        var line = [pid]
        while let parent = entries[line.last!]?.parent, parent > 1, entries[parent] != nil, !line.contains(parent) { line.append(parent) }
        return line
    }

    /// The Claude Code conversation that started this program, else the app, else the tool and its folder.
    private func owner(
        of pid: pid_t, _ conversations: [pid_t: Owner], _ describe: (pid_t, String) -> Program, _ responsible: (pid_t) -> pid_t?
    ) -> Owner {
        let line = line(from: pid)
        // macOS remembers who started a program after its parents have ended: a server left in the background keeps its conversation.
        let origin = responsible(pid)
        if let conversation = (line + [origin ?? pid]).lazy.compactMap({ conversations[$0] }).first { return conversation }
        if let app = line.lazy.compactMap({ Self.app(entries[$0]!.path) }).first { return Owner(name: app) }
        if let tool = line.last(where: { !Self.isSystem(entries[$0]!.path) }) {
            let program = describe(tool, entries[tool]!.path)
            return Owner(name: program.folder.map { "\(program.name) (\(($0 as NSString).lastPathComponent))" } ?? program.name, folder: program.folder)
        }
        // Virtual machines and web views are programs of macOS, working for an app.
        if let app = origin.flatMap({ entries[$0] }).flatMap({ Self.app($0.path) }) { return Owner(name: app) }
        return Self.system
    }

    private static func app(_ path: String) -> String? {
        if path.contains("/CoreSimulator") { return "Simulator" }
        // Python hides its interpreter in an app of its own.
        guard !isSystem(path), let bundle = path.split(separator: "/").first(where: { $0.hasSuffix(".app") }), bundle != "Python.app"
        else { return nil }
        return String(bundle.dropLast(4))
    }

    private static func isSystem(_ path: String) -> Bool {
        path.isEmpty || (!path.hasPrefix("/usr/local/")
            && ["/System/Library/", "/usr/", "/bin/", "/sbin/", "/Library/Apple/"].contains { path.hasPrefix($0) })
    }

    // MARK: Naming a program

    static func describe(_ pid: pid_t, _ path: String) -> Program {
        let name = (path as NSString).lastPathComponent
        let script = isInterpreter(name) ? script(in: arguments(of: pid)) : nil
        return Program(name: script.map { "\(name) \($0)" } ?? name, folder: folder(of: pid))
    }

    private static func isInterpreter(_ name: String) -> Bool {
        name.wholeMatch(of: /node|bun|deno|[Pp]ython[0-9.]*|ruby|perl|php|java|osascript|(ba|z|da|fi)?sh/) != nil
    }

    /// The script an interpreter runs. Nothing else of the command line is kept: it may hold passwords.
    static func script(in arguments: [String]) -> String? {
        for (index, argument) in arguments.enumerated() {
            if argument.hasPrefix("-") {
                // `-c`, `-lc`, `-e`, `-p`, `-s`, `--eval`, `-`: the next words are code or its arguments, not a name. After `-r`, code or a library.
                let isCode = argument.hasPrefix("--") ? argument.hasPrefix("--eval") || argument.hasPrefix("--print") : ["-", "-r"].contains(argument) || argument.contains { "ceps".contains($0) }
                if isCode { return nil }
                continue
            }
            var word = (argument as NSString).lastPathComponent
            // A program may put a title there, even its whole command line: `next-server (v16)`, `npm run deploy --key a/b`.
            if index == 0, !isInterpreter(word) { word = (String(argument.prefix { $0 != " " }) as NSString).lastPathComponent }
            // Anything but a plain file name may be code: `php -r 'echo 1;'`.
            guard word.wholeMatch(of: /[\w.@+-]+/) != nil else { return nil }
            if !isInterpreter(word) { return String(word.prefix(40)) }
        }
        return nil
    }

    private static func arguments(of pid: pid_t) -> [String] {
        var request = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&request, 3, nil, &size, nil, 0) == 0, size > 4 else { return [] }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&request, 3, &buffer, &size, nil, 0) == 0, size > 4 else { return [] }
        let count = Int(buffer.withUnsafeBytes { $0.load(as: Int32.self) })
        // The number of arguments, the path of the program, zeros, then each argument ended by a zero. Next comes the environment: never read it.
        let words = buffer[4..<size].drop { $0 != 0 }.drop { $0 == 0 }
        return words.split(separator: 0, maxSplits: count, omittingEmptySubsequences: false).prefix(count).map { String(decoding: $0, as: UTF8.self) }
    }

    /// The folder a program works in; nil at the root and in the home folder, which say nothing.
    private static func folder(of pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.stride)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafeBytes(of: &info.pvi_cdir.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let short = (path as NSString).abbreviatingWithTildeInPath
        return ["", "/", "~"].contains(short) ? nil : short
    }

    /// The program macOS holds responsible for this one. Not in Apple's documentation, so its absence is accepted.
    static func responsible(for pid: pid_t) -> pid_t? { responsibility?(pid) }

    private static let responsibility: (@convention(c) (pid_t) -> pid_t)? = unsafeBitCast(
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid"), to: (@convention(c) (pid_t) -> pid_t)?.self)

    // MARK: Reading a program

    private static func path(of pid: pid_t) -> String {
        var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        return length > 0 ? String(decoding: buffer.prefix(Int(length)), as: UTF8.self) : ""
    }

    /// The computing of every program, in seconds. Only `ps` may read those of the system.
    private static func systemTimes() -> [pid_t: Double] {
        let text = String(decoding: (try? output(of: "/bin/ps", "-axo", "pid=,time=")) ?? Data(), as: UTF8.self)
        return text.split(separator: "\n").reduce(into: [:]) { times, line in
            let words = line.split(separator: " ")
            if words.count == 2, let pid = pid_t(words[0]) { times[pid] = seconds(words[1]) }
        }
    }

    /// `75:03.20` is 75 minutes and 3.2 seconds.
    static func seconds(_ text: Substring) -> Double {
        text.split(separator: ":").reduce(0) { $0 * 60 + (Double($1) ?? 0) }
    }

    private static func usage(of pid: pid_t) -> (time: Double, endedTime: Double, memory: Int64)? {
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        guard result == 0 else { return nil }
        return (
            Double(info.ri_user_time + info.ri_system_time) * secondsPerTick,
            Double(info.ri_child_user_time + info.ri_child_system_time) * secondsPerTick, Int64(info.ri_phys_footprint)
        )
    }

    private static let secondsPerTick: Double = {
        var base = mach_timebase_info()
        mach_timebase_info(&base)
        return Double(base.numer) / Double(base.denom) / 1e9
    }()
}
