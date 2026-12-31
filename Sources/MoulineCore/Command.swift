import Foundation

/// Runs a tool of macOS and gives what it prints.
func output(of tool: String, _ arguments: String...) throws -> Data {
    let process = Process(), pipe = Pipe()
    process.executableURL = URL(filePath: tool)
    process.arguments = arguments
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    try process.run()
    // The end of what it prints is its own end. `waitUntilExit` could wait for ever, and the readings would stop without a word.
    let printed = pipe.fileHandleForReading
    defer { try? printed.close() }
    return try printed.readToEnd() ?? Data()
}
