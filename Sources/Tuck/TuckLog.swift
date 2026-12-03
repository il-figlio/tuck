import os

enum TuckLog {
    private static let logger = Logger(subsystem: "xyz.roguelitelabs.tuck", category: "runtime")

    static func write(_ message: String) {
        logger.debug("\(message, privacy: .private)")
    }
}
