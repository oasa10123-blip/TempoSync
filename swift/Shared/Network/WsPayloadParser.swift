import Foundation

public struct ParsedWsControl {
    public var bpm: Double?
    public var inputMute: Bool?
    public var ch1Mute: Bool?
    public var ch2Mute: Bool?
    public var ch3Mute: Bool?
    public var harmonyEnabled: Bool?
    public var harmonyKey: HarmonyKey?
    public var harmonyScale: HarmonyScale?
    public var harmonyInterval: HarmonyInterval?
    public var ch2Formant: Double?
    public var ch2HarmonyMix: Double?
    public var looperCommand: LooperCommand?
    public var looperCmdSeq: UInt32?
    public var source: String?

    public var hasAnyUpdate: Bool {
        bpm != nil || inputMute != nil || ch1Mute != nil || ch2Mute != nil || ch3Mute != nil ||
        harmonyEnabled != nil || harmonyKey != nil || harmonyScale != nil ||
        harmonyInterval != nil || ch2Formant != nil || ch2HarmonyMix != nil ||
        looperCommand != nil
    }
}

public enum WsPayloadParser {
    private static let keyNameMap: [String: HarmonyKey] = [
        "c": .c,
        "c#": .cSharp, "db": .cSharp,
        "d": .d,
        "eb": .eb, "d#": .eb,
        "e": .e,
        "f": .f,
        "f#": .fSharp, "gb": .fSharp,
        "g": .g,
        "ab": .ab, "g#": .ab,
        "a": .a,
        "bb": .bb, "a#": .bb,
        "b": .b
    ]

    public static func parse(_ raw: String) -> ParsedWsControl {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var result = ParsedWsControl()
        guard !trimmed.isEmpty else { return result }

        let lower = trimmed.lowercased()
        switch lower {
        case "mute", "close", "input:off":
            result.inputMute = true; return result
        case "unmute", "open", "input:on":
            result.inputMute = false; return result
        case "mute_ch1", "ch1:mute", "ch1:off", "ch1_mute":
            result.ch1Mute = true; return result
        case "unmute_ch1", "ch1:open", "ch1:unmute", "ch1:on", "ch1_open":
            result.ch1Mute = false; return result
        case "mute_ch2", "ch2:mute", "ch2:off", "ch2_mute":
            result.ch2Mute = true; return result
        case "unmute_ch2", "ch2:open", "ch2:unmute", "ch2:on", "ch2_open":
            result.ch2Mute = false; return result
        case "mute_ch3", "ch3:mute", "ch3:off", "ch3_mute":
            result.ch3Mute = true; return result
        case "unmute_ch3", "ch3:open", "ch3:unmute", "ch3:on", "ch3_open":
            result.ch3Mute = false; return result
        case "harmony:on", "harmony_on":
            result.harmonyEnabled = true; return result
        case "harmony:off", "harmony_off":
            result.harmonyEnabled = false; return result
        case "rec", "record", "looper:rec", "ch3:rec":
            result.looperCommand = .rec; return result
        case "play", "looper:play", "ch3:play":
            result.looperCommand = .play; return result
        case "stop", "looper:stop", "ch3:stop":
            result.looperCommand = .stop; return result
        case "dub", "overdub", "looper:dub", "ch3:dub":
            result.looperCommand = .dub; return result
        case "reset", "clear", "looper:reset", "looper:clear", "ch3:reset":
            result.looperCommand = .reset; return result
        default:
            break
        }

        if lower.hasPrefix("key:") {
            let arg = String(trimmed.dropFirst(4))
            let (k, sc) = parseKeyAndScale(arg)
            if let k {
                result.harmonyKey = k
                result.harmonyScale = sc
                return result
            }
        }

        if lower.hasPrefix("interval:") {
            let arg = String(trimmed.dropFirst(9))
            let (iv, en) = parseInterval(arg)
            if iv != nil || en != nil {
                result.harmonyInterval = iv
                result.harmonyEnabled = en
                return result
            }
        }

        if lower.hasPrefix("formant:"), let fmt = Double(trimmed.dropFirst(8).trimmingCharacters(in: .whitespaces)) {
            result.ch2Formant = max(-12.0, min(12.0, fmt))
            return result
        }

        if lower.hasPrefix("looper:"), let cmd = parseLooperCommand(String(trimmed.dropFirst(7))) {
            result.looperCommand = cmd
            return result
        }

        if let num = Double(trimmed), num >= 20.0, num <= 350.0 {
            result.bpm = num
            return result
        }

        guard let data = trimmed.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return result
        }

        let nested = json["data"] as? [String: Any]

        if let bpmVal = extractDouble(json["bpm"] ?? json["tempo"] ?? nested?["bpm"] ?? nested?["tempo"]),
           bpmVal >= 20.0, bpmVal <= 350.0 {
            result.bpm = bpmVal
        }

        if let muteVal = parseBool(json["inputMute"] ?? json["mute"] ?? nested?["inputMute"] ?? nested?["mute"]) {
            result.inputMute = muteVal
        } else if let openVal = parseBool(json["inputOpen"] ?? nested?["inputOpen"]) {
            result.inputMute = !openVal
        }

        if let m1 = parseBool(json["ch1Mute"] ?? json["muteCh1"] ?? nested?["ch1Mute"] ?? nested?["muteCh1"]) {
            result.ch1Mute = m1
        } else if let o1 = parseBool(json["ch1Open"] ?? nested?["ch1Open"]) {
            result.ch1Mute = !o1
        }

        if let m2 = parseBool(json["ch2Mute"] ?? json["muteCh2"] ?? nested?["ch2Mute"] ?? nested?["muteCh2"]) {
            result.ch2Mute = m2
        } else if let o2 = parseBool(json["ch2Open"] ?? nested?["ch2Open"]) {
            result.ch2Mute = !o2
        }

        if let m3 = parseBool(json["ch3Mute"] ?? json["muteCh3"] ?? nested?["ch3Mute"] ?? nested?["muteCh3"]) {
            result.ch3Mute = m3
        } else if let o3 = parseBool(json["ch3Open"] ?? nested?["ch3Open"]) {
            result.ch3Mute = !o3
        }

        let keyRaw = json["harmonyKey"] ?? json["songKey"] ?? json["key"] ?? nested?["harmonyKey"] ?? nested?["key"]
        let (parsedKey, inferredScale) = parseKeyAndScale(keyRaw)
        result.harmonyKey = parsedKey

        let scaleRaw = json["harmonyScale"] ?? json["scale"] ?? nested?["harmonyScale"] ?? nested?["scale"]
        result.harmonyScale = parseScale(scaleRaw) ?? inferredScale

        let ivRaw = json["harmonyInterval"] ?? json["interval"] ?? nested?["harmonyInterval"] ?? nested?["interval"]
        let (parsedIv, ivEnabled) = parseInterval(ivRaw)
        result.harmonyInterval = parsedIv
        result.harmonyEnabled = ivEnabled

        if let harmBool = parseBool(json["harmonyEnabled"] ?? json["ch2Harmony"] ?? json["harmony"] ?? nested?["harmonyEnabled"] ?? nested?["harmony"]) {
            result.harmonyEnabled = harmBool
        }

        if let fmt = extractDouble(json["ch2Formant"] ?? json["formant"] ?? nested?["ch2Formant"] ?? nested?["formant"]) {
            result.ch2Formant = max(-12.0, min(12.0, fmt))
        }

        if let mix = extractDouble(json["ch2HarmonyMix"] ?? json["harmonyMix"] ?? nested?["ch2HarmonyMix"] ?? nested?["harmonyMix"]) {
            result.ch2HarmonyMix = max(0.0, min(100.0, mix))
        }

        let loopRaw = json["looperCommand"] ?? json["looper"] ?? json["cmd"] ?? nested?["looperCommand"] ?? nested?["looper"]
        if let cmd = parseLooperCommand(loopRaw) {
            result.looperCommand = cmd
        }
        if let seq = extractDouble(json["looperCmdSeq"] ?? nested?["looperCmdSeq"]), seq >= 0 {
            result.looperCmdSeq = UInt32(seq)
        }

        if let src = (json["source"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !src.isEmpty {
            result.source = src
        }

        return result
    }

    public static func parseLooperCommand(_ raw: Any?) -> LooperCommand? {
        guard let str = raw as? String else { return nil }
        let s = str.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch s {
        case "rec", "record": return .rec
        case "play", "start": return .play
        case "stop", "pause": return .stop
        case "dub", "overdub": return .dub
        case "reset", "clear": return .reset
        default: return nil
        }
    }

    public static func parseKeyAndScale(_ raw: Any?) -> (HarmonyKey?, HarmonyScale?) {
        if let intVal = raw as? Int {
            return (HarmonyKey(rawValue: intVal), nil)
        }
        if let numVal = raw as? NSNumber {
            let d = numVal.doubleValue
            let rounded = Int(d.rounded())
            if abs(d - Double(rounded)) < 0.001, let k = HarmonyKey(rawValue: rounded) {
                return (k, nil)
            }
        }
        guard let str = raw as? String else { return (nil, nil) }
        var s = str.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().replacingOccurrences(of: " ", with: "")
        guard !s.isEmpty else { return (nil, nil) }

        var inferredScale: HarmonyScale?
        if s.hasSuffix("minor") {
            inferredScale = .minor; s.removeLast(5)
        } else if s.hasSuffix("major") {
            inferredScale = .major; s.removeLast(5)
        } else if s.hasSuffix("min") {
            inferredScale = .minor; s.removeLast(3)
        } else if s.hasSuffix("maj") {
            inferredScale = .major; s.removeLast(3)
        } else if s.hasSuffix("m"), s.count > 1 {
            inferredScale = .minor; s.removeLast(1)
        }

        if !s.isEmpty, s.allSatisfy({ $0.isNumber }), let idx = Int(s), let k = HarmonyKey(rawValue: idx) {
            return (k, inferredScale)
        }
        if let k = keyNameMap[s] {
            return (k, inferredScale)
        }
        return (nil, nil)
    }

    private static func parseScale(_ raw: Any?) -> HarmonyScale? {
        guard let s = (raw as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else { return nil }
        if s == "minor" || s == "min" || s == "m" { return .minor }
        if s == "major" || s == "maj" { return .major }
        return nil
    }

    private static func parseInterval(_ raw: Any?) -> (HarmonyInterval?, Bool?) {
        guard let str = raw as? String else { return (nil, nil) }
        let s = str.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().replacingOccurrences(of: " ", with: "")
        if s == "off" || s == "none" || s == "0" || s == "bypass" {
            return (nil, false)
        }
        switch s {
        case "-8ve", "-8", "-oct", "oct_down", "-12": return (.octDown, true)
        case "-5th", "-5": return (.fifthDown, true)
        case "-3rd", "-3": return (.thirdDown, true)
        case "+3rd", "3rd", "+3", "3": return (.thirdUp, true)
        case "+5th", "5th", "+5", "5": return (.fifthUp, true)
        case "+8ve", "8ve", "+8", "8", "oct_up", "+12": return (.octUp, true)
        default: return (nil, nil)
        }
    }

    private static func parseBool(_ raw: Any?) -> Bool? {
        if let b = raw as? Bool { return b }
        if let n = raw as? NSNumber { return n.intValue != 0 }
        if let s = (raw as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            if ["true", "1", "mute", "muted", "closed", "off"].contains(s) { return true }
            if ["false", "0", "open", "unmute", "on"].contains(s) { return false }
        }
        return nil
    }

    private static func extractDouble(_ raw: Any?) -> Double? {
        if let d = raw as? Double { return d }
        if let n = raw as? NSNumber { return n.doubleValue }
        if let s = raw as? String { return Double(s.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }
}
