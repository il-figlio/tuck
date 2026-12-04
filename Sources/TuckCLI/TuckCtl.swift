import Foundation
import TuckCore

@main
enum TuckCtl {
    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        do {
            if arguments.first == "doctor" {
                guard arguments == ["doctor"] || arguments == ["doctor", "--json"] else {
                    fputs("Usage: tuckctl doctor [--json]\n", stderr)
                    exit(64)
                }
                let report = HealthDoctor.inspect()
                if arguments.contains("--json") {
                    let encoder = JSONEncoder()
                    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                    encoder.dateEncodingStrategy = .iso8601
                    print(String(decoding: try encoder.encode(report), as: UTF8.self))
                } else {
                    print(report.text)
                }
                exit(report.exitCode)
            }
            let outcome = try run(arguments)
            if outcome.wrote {
                DistributedNotificationCenter.default().postNotificationName(
                    TuckNotify.reload,
                    object: nil,
                    userInfo: nil,
                    deliverImmediately: true
                )
            }
            if !outcome.text.isEmpty { print(outcome.text) }
        } catch {
            let message = (error as? AdjustError)?.description ?? error.localizedDescription
            if arguments.contains("--json") {
                let code = (error as? AgentSettingsError)?.code
                    ?? (error is AdjustError ? "invalid_operation" : "settings_error")
                let payload = ["error": ["code": code, "message": message]]
                if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]) {
                    fputs(String(decoding: data, as: UTF8.self) + "\n", stderr)
                }
            } else {
                fputs(message + "\n", stderr)
            }
            exit(1)
        }
    }

    private static func run(_ args: [String]) throws -> AdjustOutcome {
        switch args {
        case ["capabilities", "--json"]:
            return AdjustOutcome(text: try AgentSettings.capabilities(), wrote: false)
        case ["show", "--json"], ["status", "--json"]:
            return try SettingsStore.withLiveAccess { defaults in
                AdjustOutcome(text: try AgentSettings.show(defaults: defaults, legacy: SettingsStore.legacyDefaults),
                              wrote: false)
            }
        case ["apply", "--json"], ["apply", "--dry-run", "--json"], ["apply", "--json", "--dry-run"]:
            let plan = try readPlan()
            return try SettingsStore.withLiveAccess { defaults in
                try AgentSettings.apply(plan, dryRun: args.contains("--dry-run"), defaults: defaults,
                                        legacy: SettingsStore.legacyDefaults)
            }
        case ["undo", "--json"]:
            return try SettingsStore.withLiveAccess { try AgentSettings.undo(defaults: $0) }
        case ["help"], ["-h"], ["--help"]:
            return AdjustOutcome(text: Adjust.help, wrote: false)
        default:
            if args.contains("--json") || args.contains("--dry-run") {
                throw AdjustError.usage("See tuckctl --help for JSON command syntax.")
            }
            return try SettingsStore.withLiveAccess { defaults in
                _ = SettingsStore.load(defaults: defaults, legacyDefaults: SettingsStore.legacyDefaults)
                return try Adjust.perform(args, defaults: defaults)
            }
        }
    }

    private static func readPlan() throws -> Data {
        let limit = AgentSettings.maxPlanBytes
        var input = Data()
        while let chunk = try FileHandle.standardInput.read(upToCount: limit + 1 - input.count), !chunk.isEmpty {
            input.append(chunk)
            if input.count > limit {
                throw AgentSettingsError.invalidPlan("Plan exceeds \(limit) bytes.")
            }
        }
        return input
    }
}
