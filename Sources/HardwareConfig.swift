import Foundation

/// Presets for writing tempo & feed tuning.
enum TuningPreset: String, CaseIterable, Codable {
    case steady = "稳妥"
    case standard = "标准"
    case fast = "高速"
    case custom = "自定义"
}

/// Single source of truth for real-machine tuning parameters.
/// Default values reflect the verified 3-line real-machine run (28.33 s).
struct HardwareTuning: Codable, Equatable {
    // MARK: - Tunable hardware defaults (verified real-machine values)
    static let defaultPenDrop: Double = 5.0       // mm (allowed 0.5 ... 8.0)
    static let defaultWriteFeed: Double = 3000    // mm/min (allowed 600 ... 6000)
    static let defaultTravelFeed: Double = 4200   // mm/min (allowed 600 ... 6000)
    static let defaultDownFeed: Double = 3000     // mm/min (allowed 300 ... 6000)
    static let defaultUpFeed: Double = 4800       // mm/min (allowed 300 ... 8000)
    static let defaultOrientation: PaperOrientation = .flipY
    static let defaultParkAtLastStroke: Bool = true

    static let storageKey = "Luobi.HardwareTuning.v3"

    var preset: TuningPreset
    var penDrop: Double
    var writeFeed: Double
    var travelFeed: Double
    var downFeed: Double
    var upFeed: Double
    var orientationRaw: String
    var parkAtLastStroke: Bool

    var orientation: PaperOrientation {
        get { PaperOrientation(rawValue: orientationRaw) ?? Self.defaultOrientation }
        set { orientationRaw = newValue.rawValue }
    }

    static var defaultConfig: HardwareTuning {
        HardwareTuning(
            preset: .standard,
            penDrop: defaultPenDrop,
            writeFeed: defaultWriteFeed,
            travelFeed: defaultTravelFeed,
            downFeed: defaultDownFeed,
            upFeed: defaultUpFeed,
            orientationRaw: defaultOrientation.rawValue,
            parkAtLastStroke: defaultParkAtLastStroke
        )
    }

    mutating func normalize() {
        penDrop = ((penDrop.clamped(0.5, 8.0)) * 10).rounded() / 10
        writeFeed = writeFeed.clamped(600, 6000).rounded()
        travelFeed = travelFeed.clamped(600, 6000).rounded()
        downFeed = downFeed.clamped(300, 6000).rounded()
        upFeed = upFeed.clamped(300, 8000).rounded()
        if PaperOrientation(rawValue: orientationRaw) == nil {
            orientationRaw = Self.defaultOrientation.rawValue
        }
    }

    mutating func applyPreset(_ p: TuningPreset) {
        preset = p
        switch p {
        case .steady:
            writeFeed = 2400; travelFeed = 3600; downFeed = 2400; upFeed = 3600
        case .standard:
            writeFeed = 3000; travelFeed = 4200; downFeed = 3000; upFeed = 4800
        case .fast:
            writeFeed = 3600; travelFeed = 4800; downFeed = 3600; upFeed = 5400
        case .custom:
            break
        }
        normalize()
    }

    var writingTempo: WritingTempo {
        switch preset {
        case .steady: return .fluid
        case .standard, .fast, .custom: return .fast
        }
    }

    var customFeeds: CustomFeeds {
        CustomFeeds(
            write: writeFeed,
            travel: travelFeed,
            down: downFeed,
            up: upFeed
        ).clamped()
    }

    static func load(from defaults: UserDefaults = .standard) -> HardwareTuning {
        guard let data = defaults.data(forKey: storageKey),
              var cfg = try? JSONDecoder().decode(HardwareTuning.self, from: data) else {
            return .defaultConfig
        }
        cfg.normalize()
        return cfg
    }

    func save(to defaults: UserDefaults = .standard) {
        var copy = self
        copy.normalize()
        if let data = try? JSONEncoder().encode(copy) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }
}
