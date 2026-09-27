import Foundation

/// An emulator's command-line switches for starting in or out of full screen.
struct EmulatorFullScreenFlags: Equatable, Sendable {
    let name: String
    /// Matched against the lowercased executable path, e.g. "duckstation" in ".../DuckStation.app/Contents/MacOS/DuckStation".
    let match: String
    let on: String
    /// Forces a window when the emulator's own settings say full screen. Nil when the emulator has no such switch.
    let off: String?
}

/// Turns full screen on or off in a launch command by adding or removing the emulator's own switch.
enum EmulatorFullScreen {
    static let known: [EmulatorFullScreenFlags] = [
        EmulatorFullScreenFlags(name: "DuckStation", match: "duckstation", on: "-fullscreen", off: "-nofullscreen"),
        EmulatorFullScreenFlags(name: "PCSX2", match: "pcsx2", on: "-fullscreen", off: "-nofullscreen"),
        EmulatorFullScreenFlags(name: "PPSSPP", match: "ppsspp", on: "--fullscreen", off: "--windowed"),
        EmulatorFullScreenFlags(name: "melonDS", match: "melonds", on: "-f", off: nil),
        EmulatorFullScreenFlags(name: "RetroArch", match: "retroarch", on: "-f", off: nil),
        EmulatorFullScreenFlags(name: "Flycast", match: "flycast", on: "-config window:fullscreen=yes", off: "-config window:fullscreen=no"),
        EmulatorFullScreenFlags(name: "Dolphin", match: "dolphin", on: "-C Dolphin.Display.Fullscreen=True", off: "-C Dolphin.Display.Fullscreen=False"),
        EmulatorFullScreenFlags(name: "Cemu", match: "cemu", on: "-f", off: nil),
        EmulatorFullScreenFlags(name: "Mupen64Plus", match: "mupen64plus", on: "--fullscreen", off: "--windowed"),
    ]

    /// The emulator a command runs, when it's one we know the switches for.
    static func flags(for command: String) -> EmulatorFullScreenFlags? {
        guard let range = executableRange(in: command) else { return nil }
        let executable = command[range].lowercased()
        return known.first { executable.contains($0.match) }
    }

    /// True or false when the command says so, nil when it doesn't mention full screen (the emulator's own setting applies).
    static func state(in command: String) -> Bool? {
        guard let flags = flags(for: command) else { return nil }
        if contains(flags.on, in: command) { return true }
        if let off = flags.off, contains(off, in: command) { return false }
        return nil
    }

    static func setting(_ enabled: Bool, in command: String) -> String {
        guard let flags = flags(for: command), let executable = executableRange(in: command) else { return command }
        // Work on the arguments only, so a flag-like piece of the executable path is never touched.
        var arguments = String(command[executable.upperBound...])
        arguments = removing(flags.on, from: arguments)
        if let off = flags.off {
            arguments = removing(off, from: arguments)
        }
        let flag = enabled ? flags.on : flags.off
        let inserted = flag.map { " " + $0 } ?? ""
        return String(command[..<executable.upperBound]) + inserted + arguments
    }

    /// The executable token, quotes included, after any leading `VAR=value` assignments.
    static func executableRange(in command: String) -> Range<String.Index>? {
        var index = command.startIndex
        let assignment = try! NSRegularExpression(pattern: #"^\s*[A-Za-z_][A-Za-z0-9_]*=("[^"]*"|'[^']*'|\S*)\s+"#)
        while true {
            let rest = String(command[index...])
            guard let match = assignment.firstMatch(in: rest, range: NSRange(rest.startIndex..., in: rest)),
                  let matched = Range(match.range, in: rest)
            else {
                break
            }
            index = command.index(index, offsetBy: rest.distance(from: rest.startIndex, to: matched.upperBound))
        }
        while index < command.endIndex, command[index].isWhitespace {
            index = command.index(after: index)
        }
        guard index < command.endIndex else { return nil }

        if command[index] == "\"" || command[index] == "'" {
            let quote = command[index]
            guard let close = command[command.index(after: index)...].firstIndex(of: quote) else { return nil }
            return index..<command.index(after: close)
        }
        let end = command[index...].firstIndex(where: \.isWhitespace) ?? command.endIndex
        return index..<end
    }

    private static func pattern(for flag: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: #"(?<=^|\s)"# + NSRegularExpression.escapedPattern(for: flag) + #"(?=\s|$)"#)
    }

    private static func contains(_ flag: String, in command: String) -> Bool {
        let arguments = executableRange(in: command).map { String(command[$0.upperBound...]) } ?? command
        return pattern(for: flag).firstMatch(in: arguments, range: NSRange(arguments.startIndex..., in: arguments)) != nil
    }

    private static func removing(_ flag: String, from arguments: String) -> String {
        let regex = try! NSRegularExpression(pattern: #"\s+"# + NSRegularExpression.escapedPattern(for: flag) + #"(?=\s|$)"#)
        return regex.stringByReplacingMatches(in: arguments, range: NSRange(arguments.startIndex..., in: arguments), withTemplate: "")
    }
}
