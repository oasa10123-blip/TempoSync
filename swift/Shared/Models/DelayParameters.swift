import Foundation
import AudioToolbox

public enum NoteDivision: Int, CaseIterable, Identifiable, Codable {
    case whole = 0
    case half = 1
    case quarter = 2
    case eighth = 3
    case sixteenth = 4
    case thirtySecond = 5

    public var id: Int { rawValue }

    public var shortLabel: String {
        switch self {
        case .whole: return "1/1"
        case .half: return "1/2"
        case .quarter: return "1/4"
        case .eighth: return "1/8"
        case .sixteenth: return "1/16"
        case .thirtySecond: return "1/32"
        }
    }

    public var beats: Double {
        switch self {
        case .whole: return 4.0
        case .half: return 2.0
        case .quarter: return 1.0
        case .eighth: return 0.5
        case .sixteenth: return 0.25
        case .thirtySecond: return 0.125
        }
    }
}

public enum DotMode: Int, CaseIterable, Identifiable, Codable {
    case normal = 0
    case dotted = 1
    case triplet = 2

    public var id: Int { rawValue }

    public var label: String {
        switch self {
        case .normal: return "Normal"
        case .dotted: return "Dot 1.5×"
        case .triplet: return "Triplet"
        }
    }

    public var multiplier: Double {
        switch self {
        case .normal: return 1.0
        case .dotted: return 1.5
        case .triplet: return 2.0 / 3.0
        }
    }
}

public enum StereoMode: Int, CaseIterable, Identifiable, Codable {
    case stereo = 0
    case pingPong = 1

    public var id: Int { rawValue }

    public var label: String {
        self == .stereo ? "Stereo" : "Ping-Pong"
    }
}

public enum OutputMode: Int, CaseIterable, Identifiable, Codable {
    case splitLR = 0
    case panMix = 1

    public var id: Int { rawValue }

    public var label: String {
        self == .splitLR ? "Split L/R (Vocal→L · Guitar→R)" : "Pan Mix (อิสระ)"
    }
}

public enum HarmonyKey: Int, CaseIterable, Identifiable, Codable {
    case c = 0
    case cSharp = 1
    case d = 2
    case eb = 3
    case e = 4
    case f = 5
    case fSharp = 6
    case g = 7
    case ab = 8
    case a = 9
    case bb = 10
    case b = 11

    public var id: Int { rawValue }

    public var shortName: String {
        switch self {
        case .c: return "C"
        case .cSharp: return "C#"
        case .d: return "D"
        case .eb: return "Eb"
        case .e: return "E"
        case .f: return "F"
        case .fSharp: return "F#"
        case .g: return "G"
        case .ab: return "Ab"
        case .a: return "A"
        case .bb: return "Bb"
        case .b: return "B"
        }
    }

    public var displayLabel: String {
        switch self {
        case .c: return "0: C"
        case .cSharp: return "1: C# / Db"
        case .d: return "2: D"
        case .eb: return "3: Eb / D#"
        case .e: return "4: E"
        case .f: return "5: F"
        case .fSharp: return "6: F# / Gb"
        case .g: return "7: G"
        case .ab: return "8: Ab / G#"
        case .a: return "9: A"
        case .bb: return "10: Bb / A#"
        case .b: return "11: B"
        }
    }
}

public enum HarmonyScale: Int, CaseIterable, Identifiable, Codable {
    case major = 0
    case minor = 1

    public var id: Int { rawValue }

    public var label: String {
        self == .major ? "Major" : "Minor"
    }
}

public enum HarmonyInterval: Int, CaseIterable, Identifiable, Codable {
    case octDown = 0
    case fifthDown = 1
    case thirdDown = 2
    case thirdUp = 3
    case fifthUp = 4
    case octUp = 5

    public var id: Int { rawValue }

    public var label: String {
        switch self {
        case .octDown: return "-8ve"
        case .fifthDown: return "-5th"
        case .thirdDown: return "-3rd"
        case .thirdUp: return "+3rd"
        case .fifthUp: return "+5th"
        case .octUp: return "+8ve"
        }
    }
}

public enum LooperState: Int, CaseIterable, Identifiable, Codable {
    case empty = 0
    case recording = 1
    case playing = 2
    case overdubbing = 3
    case stopped = 4

    public var id: Int { rawValue }

    public var badgeLabel: String {
        switch self {
        case .empty: return "EMPTY"
        case .recording: return "REC"
        case .playing: return "PLAY"
        case .overdubbing: return "DUB"
        case .stopped: return "STOP"
        }
    }
}

public enum LooperCommand: Int32, CaseIterable, Codable {
    case none = 0
    case rec = 1
    case play = 2
    case stop = 3
    case dub = 4
    case reset = 5

    public var wsName: String {
        switch self {
        case .none: return "none"
        case .rec: return "rec"
        case .play: return "play"
        case .stop: return "stop"
        case .dub: return "dub"
        case .reset: return "reset"
        }
    }
}

public enum DelayParamAddress: AUParameterAddress, CaseIterable {
    case noteDivision = 0
    case dotMode = 1
    case feedback = 2
    case lpfHz = 3
    case hpfHz = 4
    case stereoMode = 5
    case glideMs = 6
    case wsSync = 7
    case manualBpm = 8
    case inputMute = 9
    case ch1Dry = 10
    case ch1Level = 11
    case ch2Level = 12
    case ch1Pan = 13
    case ch2Pan = 14
    case ch1Mute = 15
    case ch2Mute = 16
    case outputMode = 17
    case ch2HarmonyEnabled = 18
    case ch2HarmonyKey = 19
    case ch2HarmonyScale = 20
    case ch2HarmonyInterval = 21
    case ch2Formant = 22
    case ch2HarmonyMix = 23
    case ch3LoopLevel = 24
    case ch3ThruLevel = 25
    case ch3Pan = 26
    case ch3Mute = 27
}

public struct DelayParametersState: Equatable, Codable {
    public var noteDivision: NoteDivision = .eighth
    public var dotMode: DotMode = .dotted
    public var feedback: Double = 48.0
    public var lpfHz: Double = 7200.0
    public var hpfHz: Double = 110.0
    public var stereoMode: StereoMode = .pingPong
    public var glideMs: Double = 45.0
    public var wsSync: Bool = true
    public var manualBpm: Double = 120.0
    public var inputMute: Bool = false
    // Input 1 -> CH1 Vocal Delay + CH2 Vocal Harmony
    public var ch1Dry: Double = 100.0
    public var ch1Level: Double = 100.0
    public var ch2Level: Double = 100.0
    public var ch1Pan: Double = -100.0
    public var ch2Pan: Double = -100.0
    public var ch1Mute: Bool = false
    public var ch2Mute: Bool = false
    public var outputMode: OutputMode = .splitLR
    public var ch2HarmonyEnabled: Bool = true
    public var ch2HarmonyKey: HarmonyKey = .c
    public var ch2HarmonyScale: HarmonyScale = .major
    public var ch2HarmonyInterval: HarmonyInterval = .thirdUp
    public var ch2Formant: Double = 0.0
    public var ch2HarmonyMix: Double = 50.0
    // Input 2 -> CH3 Guitar Looper
    public var ch3LoopLevel: Double = 100.0
    public var ch3ThruLevel: Double = 100.0
    public var ch3Pan: Double = 100.0
    public var ch3Mute: Bool = false

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        noteDivision = try c.decodeIfPresent(NoteDivision.self, forKey: .noteDivision) ?? .eighth
        dotMode = try c.decodeIfPresent(DotMode.self, forKey: .dotMode) ?? .dotted
        feedback = try c.decodeIfPresent(Double.self, forKey: .feedback) ?? 48.0
        lpfHz = try c.decodeIfPresent(Double.self, forKey: .lpfHz) ?? 7200.0
        hpfHz = try c.decodeIfPresent(Double.self, forKey: .hpfHz) ?? 110.0
        stereoMode = try c.decodeIfPresent(StereoMode.self, forKey: .stereoMode) ?? .pingPong
        glideMs = try c.decodeIfPresent(Double.self, forKey: .glideMs) ?? 45.0
        wsSync = try c.decodeIfPresent(Bool.self, forKey: .wsSync) ?? true
        manualBpm = try c.decodeIfPresent(Double.self, forKey: .manualBpm) ?? 120.0
        inputMute = try c.decodeIfPresent(Bool.self, forKey: .inputMute) ?? false
        ch1Dry = try c.decodeIfPresent(Double.self, forKey: .ch1Dry) ?? 100.0
        ch1Level = try c.decodeIfPresent(Double.self, forKey: .ch1Level) ?? 100.0
        ch2Level = try c.decodeIfPresent(Double.self, forKey: .ch2Level) ?? 100.0
        ch1Pan = try c.decodeIfPresent(Double.self, forKey: .ch1Pan) ?? -100.0
        ch2Pan = try c.decodeIfPresent(Double.self, forKey: .ch2Pan) ?? -100.0
        ch1Mute = try c.decodeIfPresent(Bool.self, forKey: .ch1Mute) ?? false
        ch2Mute = try c.decodeIfPresent(Bool.self, forKey: .ch2Mute) ?? false
        outputMode = try c.decodeIfPresent(OutputMode.self, forKey: .outputMode) ?? .splitLR
        ch2HarmonyEnabled = try c.decodeIfPresent(Bool.self, forKey: .ch2HarmonyEnabled) ?? true
        ch2HarmonyKey = try c.decodeIfPresent(HarmonyKey.self, forKey: .ch2HarmonyKey) ?? .c
        ch2HarmonyScale = try c.decodeIfPresent(HarmonyScale.self, forKey: .ch2HarmonyScale) ?? .major
        ch2HarmonyInterval = try c.decodeIfPresent(HarmonyInterval.self, forKey: .ch2HarmonyInterval) ?? .thirdUp
        ch2Formant = try c.decodeIfPresent(Double.self, forKey: .ch2Formant) ?? 0.0
        ch2HarmonyMix = try c.decodeIfPresent(Double.self, forKey: .ch2HarmonyMix) ?? 50.0
        ch3LoopLevel = try c.decodeIfPresent(Double.self, forKey: .ch3LoopLevel) ?? 100.0
        ch3ThruLevel = try c.decodeIfPresent(Double.self, forKey: .ch3ThruLevel) ?? 100.0
        ch3Pan = try c.decodeIfPresent(Double.self, forKey: .ch3Pan) ?? 100.0
        ch3Mute = try c.decodeIfPresent(Bool.self, forKey: .ch3Mute) ?? false
    }

    public func computedDelayMs(bpm: Double) -> Double {
        let safeBpm = max(20.0, min(350.0, bpm))
        let ms = (60000.0 / safeBpm) * noteDivision.beats * dotMode.multiplier
        return max(1.0, min(4000.0, ms))
    }

    public func toCParams(
        effectiveBpm: Double,
        looperCommand: LooperCommand = .none,
        looperCommandSeq: UInt32 = 0
    ) -> WsDelayCParams {
        WsDelayCParams(
            bpm: Float(max(20.0, min(350.0, effectiveBpm))),
            noteDivision: Int32(noteDivision.rawValue),
            dotMode: Int32(dotMode.rawValue),
            feedback: Float(max(0.0, min(0.95, feedback / 100.0))),
            lpfHz: Float(max(500.0, min(18000.0, lpfHz))),
            hpfHz: Float(max(20.0, min(1000.0, hpfHz))),
            stereoMode: Int32(stereoMode.rawValue),
            glideMs: Float(max(5.0, min(250.0, glideMs))),
            inputMute: inputMute,
            ch1Dry: Float(max(0.0, min(1.0, ch1Dry / 100.0))),
            ch1Level: Float(max(0.0, min(1.0, ch1Level / 100.0))),
            ch2Level: Float(max(0.0, min(1.0, ch2Level / 100.0))),
            ch1Pan: Float(max(-1.0, min(1.0, ch1Pan / 100.0))),
            ch2Pan: Float(max(-1.0, min(1.0, ch2Pan / 100.0))),
            ch1Mute: ch1Mute,
            ch2Mute: ch2Mute,
            outputMode: Int32(outputMode.rawValue),
            ch2HarmonyEnabled: ch2HarmonyEnabled,
            ch2HarmonyKey: Int32(ch2HarmonyKey.rawValue),
            ch2HarmonyScale: Int32(ch2HarmonyScale.rawValue),
            ch2HarmonyInterval: Int32(ch2HarmonyInterval.rawValue),
            ch2FormantSemitones: Float(max(-12.0, min(12.0, ch2Formant))),
            ch2HarmonyMix: Float(max(0.0, min(1.0, ch2HarmonyMix / 100.0))),
            ch3LoopLevel: Float(max(0.0, min(1.0, ch3LoopLevel / 100.0))),
            ch3ThruLevel: Float(max(0.0, min(1.0, ch3ThruLevel / 100.0))),
            ch3Pan: Float(max(-1.0, min(1.0, ch3Pan / 100.0))),
            ch3Mute: ch3Mute,
            looperCommand: looperCommand.rawValue,
            looperCommandSeq: looperCommandSeq
        )
    }
}

public struct PersistedPluginState: Codable, Equatable {
    public var parameters: DelayParametersState = DelayParametersState()
    public var bypass: Bool = false
    public var lastWsBpm: Double = 120.0
    public var updatedAt: TimeInterval = 0

    public init(
        parameters: DelayParametersState = DelayParametersState(),
        bypass: Bool = false,
        lastWsBpm: Double = 120.0,
        updatedAt: TimeInterval = Date().timeIntervalSince1970
    ) {
        self.parameters = parameters
        self.bypass = bypass
        self.lastWsBpm = lastWsBpm
        self.updatedAt = updatedAt
    }
}

public struct StandaloneAudioSettings: Codable, Equatable {
    public var sourceModeRaw: String = "Vocal Phrase Loop"
    public var selectedInputUID: String? = nil
    public var preferredSampleRate: Double = 48000.0
    public var preferredBufferFrames: Int = 256

    public init() {}
}

public enum SharedConfigStore {
    public static let appGroupID = "group.com.studiodsp.wssyncdelay"
    private static let wsURLKey = "ws_endpoint_url"
    private static let pluginStateKey = "temposync_plugin_state_v1"
    private static let standaloneAudioKey = "temposync_standalone_audio_v1"
    public static let defaultWsURL = "ws://192.168.1.100:3000/ws/tempo"

    private static var groupDefaults: UserDefaults? {
        UserDefaults(suiteName: appGroupID)
    }

    public static var wsEndpointURL: String {
        get {
            let groupStr = groupDefaults?.string(forKey: wsURLKey)?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let groupStr, !groupStr.isEmpty {
                return groupStr
            }
            let stdStr = UserDefaults.standard.string(forKey: wsURLKey)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (stdStr?.isEmpty == false) ? stdStr! : defaultWsURL
        }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            UserDefaults.standard.set(trimmed, forKey: wsURLKey)
            groupDefaults?.set(trimmed, forKey: wsURLKey)
        }
    }

    public static func savePluginState(_ pluginState: PersistedPluginState) {
        var stamped = pluginState
        if stamped.updatedAt <= 0 {
            stamped.updatedAt = Date().timeIntervalSince1970
        }
        guard let data = try? JSONEncoder().encode(stamped) else { return }
        UserDefaults.standard.set(data, forKey: pluginStateKey)
        groupDefaults?.set(data, forKey: pluginStateKey)
    }

    public static func loadPluginState() -> PersistedPluginState {
        let stdData = UserDefaults.standard.data(forKey: pluginStateKey)
        let grpData = groupDefaults?.data(forKey: pluginStateKey)

        let stdState = stdData.flatMap { try? JSONDecoder().decode(PersistedPluginState.self, from: $0) }
        let grpState = grpData.flatMap { try? JSONDecoder().decode(PersistedPluginState.self, from: $0) }

        switch (stdState, grpState) {
        case let (s?, g?):
            return (g.updatedAt >= s.updatedAt) ? g : s
        case let (s?, nil):
            return s
        case let (nil, g?):
            return g
        case (nil, nil):
            return PersistedPluginState()
        }
    }

    public static func saveStandaloneAudioSettings(_ settings: StandaloneAudioSettings) {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        UserDefaults.standard.set(data, forKey: standaloneAudioKey)
        groupDefaults?.set(data, forKey: standaloneAudioKey)
    }

    public static func loadStandaloneAudioSettings() -> StandaloneAudioSettings {
        if let data = UserDefaults.standard.data(forKey: standaloneAudioKey),
           let decoded = try? JSONDecoder().decode(StandaloneAudioSettings.self, from: data) {
            return decoded
        }
        if let data = groupDefaults?.data(forKey: standaloneAudioKey),
           let decoded = try? JSONDecoder().decode(StandaloneAudioSettings.self, from: data) {
            return decoded
        }
        return StandaloneAudioSettings()
    }
}
