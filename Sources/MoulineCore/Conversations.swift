import Darwin
import Foundation

/// The Claude Code conversations now running, by process id.
func conversations(in table: ProcessTable, home: String = NSHomeDirectory()) -> [pid_t: ProcessTable.Owner] {
    // Claude Code keeps these files for itself: if they change, conversations show up as "claude".
    struct File: Decodable {
        let pid: pid_t
        let sessionId: String
        let name: String?
        let cwd: String?
        let procStart: String?
    }
    let files = FileManager.default
    var owners: [pid_t: ProcessTable.Owner] = [:]
    // One folder per profile: ~/.claude, ~/.claude-work…
    for profile in (try? files.contentsOfDirectory(atPath: home)) ?? [] where profile == ".claude" || profile.hasPrefix(".claude-") {
        let folder = "\(home)/\(profile)/sessions"
        for name in (try? files.contentsOfDirectory(atPath: folder)) ?? [] where name.hasSuffix(".json") {
            // A conversation that closes may remove its file while we read.
            guard let data = files.contents(atPath: "\(folder)/\(name)"), let file = try? JSONDecoder().decode(File.self, from: data),
                let process = table.entries[file.pid], isSame(file.procStart, process.start)
            else { continue }
            owners[file.pid] = .init(
                name: file.name ?? String(file.sessionId.prefix(8)), conversation: file.sessionId,
                folder: file.cwd.map { ($0 as NSString).abbreviatingWithTildeInPath })
        }
    }
    return owners
}

/// macOS gives the numbers of ended programs to new ones: only the same start time proves that this is the conversation.
private func isSame(_ written: String?, _ start: time_t) -> Bool {
    var time = tm()
    guard let written, strptime(written, "%a %b %d %H:%M:%S %Y", &time) != nil else { return true }
    return abs(timegm(&time) - start) <= 2
}
