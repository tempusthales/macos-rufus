import Foundation

/// One progress event — mirrors the JSONL lines from `rufus_worker.py`.
public struct ProgressEvent: Codable, Sendable, Equatable {
    public var stage: RufusConstants.Stage
    public var status: String?
    public var done: UInt64?
    public var total: UInt64?
    public var percent: Double?
    public var phase: String?
    public var filename: String?
    public var message: String?
    public var split: Bool?
    public var uefi: Bool?
    public var bootNote: String?
    public var elapsed: Double?
    public var logPath: String?

    public init(
        stage: RufusConstants.Stage,
        status: String? = nil,
        done: UInt64? = nil,
        total: UInt64? = nil,
        percent: Double? = nil,
        phase: String? = nil,
        filename: String? = nil,
        message: String? = nil,
        split: Bool? = nil,
        uefi: Bool? = nil,
        bootNote: String? = nil,
        elapsed: Double? = nil,
        logPath: String? = nil
    ) {
        self.stage = stage
        self.status = status
        self.done = done
        self.total = total
        self.percent = percent
        self.phase = phase
        self.filename = filename
        self.message = message
        self.split = split
        self.uefi = uefi
        self.bootNote = bootNote
        self.elapsed = elapsed
        self.logPath = logPath
    }

    /// Fraction 0…1 when enough fields are present.
    public var fractionComplete: Double? {
        if let percent {
            return min(max(percent / 100.0, 0), 1)
        }
        if let done, let total, total > 0 {
            return min(max(Double(done) / Double(total), 0), 1)
        }
        return nil
    }

    public static func start(_ stage: RufusConstants.Stage) -> ProgressEvent {
        ProgressEvent(stage: stage, status: "start")
    }

    public static func done(_ stage: RufusConstants.Stage) -> ProgressEvent {
        ProgressEvent(stage: stage, status: "done")
    }

    public static func error(_ message: String) -> ProgressEvent {
        ProgressEvent(stage: .error, message: message)
    }
}

/// Encode / decode the worker-compatible JSON progress stream (one object per line).
public enum ProgressCodec {
    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return e
    }()

    private static let decoder = JSONDecoder()

    public static func encodeLine(_ event: ProgressEvent) throws -> String {
        let data = try encoder.encode(event)
        guard let line = String(data: data, encoding: .utf8) else {
            throw ProgressCodecError.encodeFailed
        }
        return line
    }

    public static func decodeLine(_ line: String) throws -> ProgressEvent {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = trimmed.data(using: .utf8) else {
            throw ProgressCodecError.decodeFailed
        }
        return try decoder.decode(ProgressEvent.self, from: data)
    }

    public static func decodeLines(_ text: String) throws -> [ProgressEvent] {
        try text
            .split(whereSeparator: \.isNewline)
            .map(String.init)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .map { try decodeLine($0) }
    }
}

public enum ProgressCodecError: Error, Equatable {
    case encodeFailed
    case decodeFailed
}
