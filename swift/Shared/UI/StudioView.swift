import Combine
import SwiftUI

public final class StudioViewModel: ObservableObject {
    @Published public var state = DelayParametersState()
    @Published public var activeBpm: Double = 120.0
    @Published public var computedDelayMs: Double = 375.0
    @Published public var bypass: Bool = false
    @Published public var wsStatus: WsConnectionStatus = .disconnected
    @Published public var wsEndpointInput: String = SharedConfigStore.wsEndpointURL
    @Published public var wsSource: String = "Default Studio Clock"
    @Published public var lastPacket: String = "—"
    @Published public var hostAudioBadge: String = "AU Host Audio"
    @Published public var detectedNoteLabel: String = "—"

    // CH3 Guitar Looper live telemetry
    @Published public var looperState: LooperState = .empty
    @Published public var loopLengthSec: Double = 0.0
    @Published public var loopProgress: Double = 0.0

    private weak var audioUnit: WsSyncDelayAudioUnit?
    private var cancellables = Set<AnyCancellable>()

    public init(audioUnit: WsSyncDelayAudioUnit? = nil) {
        let initial = SharedConfigStore.loadPluginState()
        self.state = initial.parameters
        self.activeBpm = initial.parameters.wsSync ? initial.lastWsBpm : initial.parameters.manualBpm
        self.computedDelayMs = initial.parameters.computedDelayMs(bpm: self.activeBpm)
        self.bypass = initial.bypass

        if let au = audioUnit {
            attach(audioUnit: au)
        }
    }

    public func attach(audioUnit: WsSyncDelayAudioUnit) {
        self.audioUnit = audioUnit
        self.wsEndpointInput = audioUnit.wsClient.endpointURL
        syncFromAudioUnit()

        cancellables.removeAll()
        audioUnit.onStateDidChange = { [weak self] in
            self?.syncFromAudioUnit()
        }

        audioUnit.wsClient.$status
            .receive(on: DispatchQueue.main)
            .assign(to: \.wsStatus, on: self)
            .store(in: &cancellables)

        audioUnit.wsClient.$lastSource
            .receive(on: DispatchQueue.main)
            .assign(to: \.wsSource, on: self)
            .store(in: &cancellables)

        audioUnit.wsClient.$lastPacketText
            .receive(on: DispatchQueue.main)
            .assign(to: \.lastPacket, on: self)
            .store(in: &cancellables)
    }

    public func syncFromAudioUnit() {
        guard let au = audioUnit else { return }
        let snap = au.currentStateSnapshot
        let bpm = au.effectiveBpmSnapshot
        self.state = snap
        self.activeBpm = bpm
        self.computedDelayMs = snap.computedDelayMs(bpm: bpm)
        self.bypass = au.shouldBypassEffect

        let khz = au.hostSampleRate / 1000.0
        self.hostAudioBadge = String(format: "Host Audio · %.1f kHz · %d buf", khz, max(32, au.hostBufferFrames))
        refreshLiveMeters()
    }

    public func refreshLiveMeters() {
        guard let au = audioUnit else { return }
        let midi = au.detectedMidiSnapshot
        if midi >= 24.0 && midi <= 108.0 && state.ch2HarmonyEnabled && !state.ch2Mute {
            self.detectedNoteLabel = Self.midiToNoteName(Int(midi.rounded()))
        } else {
            self.detectedNoteLabel = "—"
        }
        let liveDelay = au.currentDelayMsSnapshot
        if liveDelay > 0.5 {
            self.computedDelayMs = liveDelay
        }
        self.looperState = au.looperStateSnapshot
        self.loopLengthSec = au.loopLengthSecondsSnapshot
        self.loopProgress = au.loopProgressSnapshot
    }

    public func mutate(_ change: (inout DelayParametersState) -> Void) {
        guard let au = audioUnit else {
            change(&state)
            computedDelayMs = state.computedDelayMs(bpm: activeBpm)
            return
        }
        au.updateState(change)
    }

    public func sendLooperCommand(_ cmd: LooperCommand) {
        audioUnit?.triggerLooper(cmd)
        refreshLiveMeters()
    }

    public func toggleBypass() {
        guard let au = audioUnit else {
            bypass.toggle()
            return
        }
        au.shouldBypassEffect.toggle()
        bypass = au.shouldBypassEffect
    }

    public func resetDefaults() {
        if let au = audioUnit {
            au.resetToDefaults()
        } else {
            state = DelayParametersState()
            bypass = false
            computedDelayMs = state.computedDelayMs(bpm: activeBpm)
        }
    }

    public func applyWsEndpoint() {
        audioUnit?.wsClient.updateEndpoint(wsEndpointInput)
    }

    private static func midiToNoteName(_ midi: Int) -> String {
        let names = ["C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"]
        let idx = ((midi % 12) + 12) % 12
        let octave = (midi / 12) - 1
        return "\(names[idx])\(octave)"
    }
}

public struct StudioView: View {
    @ObservedObject public var vm: StudioViewModel
    public let isStandalone: Bool

    private let meterTimer = Timer.publish(every: 0.12, on: .main, in: .common).autoconnect()

    private let bgMain = Color(red: 11/255, green: 14/255, blue: 19/255)
    private let bgCard = Color(red: 19/255, green: 24/255, blue: 32/255)
    private let bgWell = Color(red: 13/255, green: 17/255, blue: 23/255)
    private let accentOrange = Color(red: 234/255, green: 88/255, blue: 12/255)
    private let accentCyan = Color(red: 56/255, green: 189/255, blue: 248/255)
    private let accentEmerald = Color(red: 16/255, green: 185/255, blue: 129/255)
    private let borderColor = Color(red: 40/255, green: 48/255, blue: 62/255)

    public init(vm: StudioViewModel, isStandalone: Bool = false) {
        self.vm = vm
        self.isStandalone = isStandalone
    }

    public var body: some View {
        GeometryReader { geo in
            let isWide = geo.size.width >= 660
            ScrollView {
                VStack(spacing: 14) {
                    headerBar
                    guitarLooperSection
                    timingSection
                    mixerSection(isWide: isWide)
                    dspSlidersSection(isWide: isWide)
                    webSocketSection
                }
                .padding(16)
            }
            .background(bgMain.ignoresSafeArea())
            .preferredColorScheme(.dark)
            .onReceive(meterTimer) { _ in
                vm.refreshLiveMeters()
            }
        }
    }

    private var headerBar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(vm.state.wsSync ? (vm.wsStatus == .connected ? Color.green : Color.orange) : Color.gray)
                            .frame(width: 6, height: 6)
                        Text(vm.state.wsSync ? "WS TEMPO" : "MANUAL TEMPO")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                    }
                    Text(String(format: "%.1f BPM", vm.activeBpm))
                        .font(.title2.monospacedDigit().bold())
                        .foregroundStyle(Color.white)
                }

                Divider().frame(height: 32)

                VStack(alignment: .leading, spacing: 2) {
                    Text("CH1 DELAY")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                    Text(String(format: "%.1f ms", vm.computedDelayMs))
                        .font(.title2.monospacedDigit().bold())
                        .foregroundStyle(accentOrange)
                }

                Divider().frame(height: 32)

                VStack(alignment: .leading, spacing: 2) {
                    Text("CH2 PITCH")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                    Text(vm.detectedNoteLabel)
                        .font(.title3.monospaced().bold())
                        .foregroundStyle(accentCyan)
                }

                Spacer()

                Button {
                    vm.mutate { $0.inputMute.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: vm.state.inputMute ? "mic.slash.fill" : "mic.fill")
                        Text(vm.state.inputMute ? "Gate Muted" : "Gate Open")
                    }
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(vm.state.inputMute ? Color.red.opacity(0.24) : bgWell)
                    .foregroundStyle(vm.state.inputMute ? Color.red : Color.white)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(vm.state.inputMute ? Color.red.opacity(0.45) : borderColor, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }

                Button {
                    vm.toggleBypass()
                } label: {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(vm.bypass ? Color.red : Color.green)
                            .frame(width: 7, height: 7)
                        Text(vm.bypass ? "Bypassed" : "Active")
                    }
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 13)
                    .padding(.vertical, 8)
                    .background(vm.bypass ? Color.red.opacity(0.22) : Color.green.opacity(0.18))
                    .foregroundStyle(vm.bypass ? Color.red : Color.green)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(vm.bypass ? Color.red.opacity(0.4) : Color.green.opacity(0.35), lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }

                Button {
                    vm.resetDefaults()
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.caption.weight(.semibold))
                        .padding(8)
                        .background(bgWell)
                        .foregroundStyle(Color.gray)
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(borderColor, lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .accessibilityLabel("Reset Defaults")
            }

            if !isStandalone {
                HStack(spacing: 6) {
                    Image(systemName: "waveform.path.ecg")
                        .font(.caption2)
                        .foregroundStyle(accentCyan)
                    Text(vm.hostAudioBadge)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("IN1: Vocal · IN2: Guitar Looper")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(Color.gray)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(bgWell)
                .clipShape(RoundedRectangle(cornerRadius: 7))
            }
        }
        .padding(14)
        .background(bgCard)
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(borderColor, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private var looperBadgeColor: Color {
        switch vm.looperState {
        case .empty: return Color.gray
        case .recording: return Color.red
        case .playing: return accentEmerald
        case .overdubbing: return accentOrange
        case .stopped: return Color.yellow
        }
    }

    private var guitarLooperSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(looperBadgeColor)
                        .frame(width: 9, height: 9)
                    Text("CH3 · GUITAR LOOPER (INPUT 2)")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(accentEmerald)
                }

                Spacer()

                Text(vm.looperState.badgeLabel)
                    .font(.caption2.monospaced().bold())
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(looperBadgeColor.opacity(0.22))
                    .foregroundStyle(looperBadgeColor)
                    .clipShape(RoundedRectangle(cornerRadius: 6))

                Text(String(format: "%.1f s", vm.loopLengthSec))
                    .font(.caption.monospacedDigit().bold())
                    .foregroundStyle(Color.white)

                Button {
                    vm.mutate { $0.ch3Mute.toggle() }
                } label: {
                    Text(vm.state.ch3Mute ? "CH3 MUTED" : "CH3 ACTIVE")
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(vm.state.ch3Mute ? Color.red.opacity(0.24) : Color.green.opacity(0.2))
                        .foregroundStyle(vm.state.ch3Mute ? Color.red : Color.green)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
            }

            // Loop Progress Bar
            GeometryReader { barGeo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(bgWell)
                    RoundedRectangle(cornerRadius: 4)
                        .fill(looperBadgeColor)
                        .frame(width: max(0, min(barGeo.size.width, barGeo.size.width * vm.loopProgress)))
                }
            }
            .frame(height: 8)

            // 5 Hardware-Style Looper Pedal Buttons: REC · PLAY · STOP · DUB · RESET
            HStack(spacing: 8) {
                looperPedalButton(
                    title: "REC",
                    icon: "record.circle.fill",
                    isActive: vm.looperState == .recording,
                    activeColor: Color.red
                ) { vm.sendLooperCommand(.rec) }

                looperPedalButton(
                    title: "PLAY",
                    icon: "play.fill",
                    isActive: vm.looperState == .playing,
                    activeColor: accentEmerald
                ) { vm.sendLooperCommand(.play) }

                looperPedalButton(
                    title: "STOP",
                    icon: "stop.fill",
                    isActive: vm.looperState == .stopped,
                    activeColor: Color.yellow
                ) { vm.sendLooperCommand(.stop) }

                looperPedalButton(
                    title: "DUB",
                    icon: "plus.circle.fill",
                    isActive: vm.looperState == .overdubbing,
                    activeColor: accentOrange
                ) { vm.sendLooperCommand(.dub) }

                looperPedalButton(
                    title: "RESET",
                    icon: "trash.fill",
                    isActive: false,
                    activeColor: Color.gray
                ) { vm.sendLooperCommand(.reset) }
            }

            HStack(spacing: 14) {
                sliderRow("Loop Playback", value: Binding(
                    get: { vm.state.ch3LoopLevel },
                    set: { v in vm.mutate { $0.ch3LoopLevel = v } }
                ), range: 0...100, format: "%.0f%%", tint: accentEmerald)

                sliderRow("Guitar Thru", value: Binding(
                    get: { vm.state.ch3ThruLevel },
                    set: { v in vm.mutate { $0.ch3ThruLevel = v } }
                ), range: 0...100, format: "%.0f%%", tint: accentEmerald)

                sliderRow("CH3 Pan", value: Binding(
                    get: { vm.state.ch3Pan },
                    set: { v in vm.mutate { $0.ch3Pan = v; $0.outputMode = .panMix } }
                ), range: -100...100, format: "%.0f", tint: accentEmerald)
            }
        }
        .padding(14)
        .background(bgCard)
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(accentEmerald.opacity(0.35), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private func looperPedalButton(
        title: String,
        icon: String,
        isActive: Bool,
        activeColor: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.subheadline.weight(.bold))
                Text(title)
                    .font(.caption2.monospaced().weight(.bold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(isActive ? activeColor.opacity(0.28) : bgWell)
            .foregroundStyle(isActive ? activeColor : Color.white)
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(isActive ? activeColor : borderColor, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 9))
        }
    }

    private var timingSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("CH1 VOCAL DELAY · NOTE DIVISION & ROUTING")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(vm.state.noteDivision.shortLabel) · \(vm.state.dotMode.label) · \(vm.state.stereoMode.label)")
                    .font(.caption2.monospaced())
                    .foregroundStyle(accentOrange)
            }

            HStack(spacing: 6) {
                ForEach(NoteDivision.allCases) { note in
                    let active = vm.state.noteDivision == note
                    Button {
                        vm.mutate { $0.noteDivision = note }
                    } label: {
                        Text(note.shortLabel)
                            .font(.subheadline.monospaced().weight(.bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(active ? accentOrange : bgWell)
                            .foregroundStyle(active ? Color.white : Color.gray)
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(active ? accentOrange : borderColor, lineWidth: 1))
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                }
            }

            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    ForEach(DotMode.allCases) { dot in
                        let active = vm.state.dotMode == dot
                        Button {
                            vm.mutate { $0.dotMode = dot }
                        } label: {
                            Text(dot.label)
                                .font(.caption.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(active ? accentOrange.opacity(0.9) : bgWell)
                                .foregroundStyle(active ? Color.white : Color.gray)
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(active ? accentOrange : borderColor, lineWidth: 1))
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }

                HStack(spacing: 6) {
                    ForEach(StereoMode.allCases) { st in
                        let active = vm.state.stereoMode == st
                        Button {
                            vm.mutate { $0.stereoMode = st }
                        } label: {
                            Text(st.label)
                                .font(.caption.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(active ? Color.white.opacity(0.18) : bgWell)
                                .foregroundStyle(active ? Color.white : Color.gray)
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(active ? Color.white.opacity(0.35) : borderColor, lineWidth: 1))
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
            }
        }
        .padding(14)
        .background(bgCard)
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(borderColor, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    @ViewBuilder
    private func mixerSection(isWide: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("INPUT 1 VOCAL MIXER (CH1 DELAY · CH2 HARMONY)")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                Spacer()
                Picker("Output Mode", selection: Binding(
                    get: { vm.state.outputMode },
                    set: { mode in
                        vm.mutate {
                            $0.outputMode = mode
                            if mode == .splitLR {
                                $0.ch1Pan = -100
                                $0.ch2Pan = -100
                                $0.ch3Pan = 100
                            }
                        }
                    }
                )) {
                    ForEach(OutputMode.allCases) { mode in
                        Text(mode == .splitLR ? "Split (Voc L · Gtr R)" : "Pan Mix").tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 250)
            }

            if isWide {
                HStack(alignment: .top, spacing: 12) {
                    ch1MixerCard
                    ch2HarmonyCard
                }
            } else {
                VStack(spacing: 12) {
                    ch1MixerCard
                    ch2HarmonyCard
                }
            }
        }
        .padding(14)
        .background(bgCard)
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(borderColor, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private var ch1MixerCard: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                HStack(spacing: 6) {
                    Circle().fill(accentOrange).frame(width: 8, height: 8)
                    Text("CH1 · Vocal Delay (IN 1)")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(accentOrange)
                }
                Spacer()
                Button {
                    vm.mutate { $0.ch1Mute.toggle() }
                } label: {
                    Text(vm.state.ch1Mute ? "MUTED" : "ACTIVE")
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(vm.state.ch1Mute ? Color.red.opacity(0.24) : Color.green.opacity(0.2))
                        .foregroundStyle(vm.state.ch1Mute ? Color.red : Color.green)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
            }

            sliderRow("CH1 Dry Vocal", value: Binding(
                get: { vm.state.ch1Dry },
                set: { v in vm.mutate { $0.ch1Dry = v } }
            ), range: 0...100, format: "%.0f%%", tint: accentOrange)

            sliderRow("CH1 Delay Level", value: Binding(
                get: { vm.state.ch1Level },
                set: { v in vm.mutate { $0.ch1Level = v } }
            ), range: 0...100, format: "%.0f%%", tint: accentOrange)

            HStack(spacing: 8) {
                sliderRow("CH1 Pan", value: Binding(
                    get: { vm.state.ch1Pan },
                    set: { v in vm.mutate { $0.ch1Pan = v; $0.outputMode = .panMix } }
                ), range: -100...100, format: "%.0f", tint: accentOrange)

                Button("C") {
                    vm.mutate { $0.ch1Pan = 0; $0.outputMode = .panMix }
                }
                .font(.caption2.monospaced().bold())
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(bgCard)
                .foregroundStyle(Color.gray)
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity)
        .background(bgWell)
        .overlay(RoundedRectangle(cornerRadius: 11).stroke(borderColor.opacity(0.75), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 11))
    }

    private var ch2HarmonyCard: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                HStack(spacing: 6) {
                    Circle().fill(accentCyan).frame(width: 8, height: 8)
                    Text("CH2 · Vocal Harmony (IN 1)")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(accentCyan)
                }
                Spacer()
                Button {
                    vm.mutate { $0.ch2Mute.toggle() }
                } label: {
                    Text(vm.state.ch2Mute ? "MUTED" : "ACTIVE")
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(vm.state.ch2Mute ? Color.red.opacity(0.24) : Color.green.opacity(0.2))
                        .foregroundStyle(vm.state.ch2Mute ? Color.red : Color.green)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
            }

            sliderRow("CH2 Output Level", value: Binding(
                get: { vm.state.ch2Level },
                set: { v in vm.mutate { $0.ch2Level = v } }
            ), range: 0...100, format: "%.0f%%", tint: accentCyan)

            HStack(spacing: 8) {
                sliderRow("CH2 Pan", value: Binding(
                    get: { vm.state.ch2Pan },
                    set: { v in vm.mutate { $0.ch2Pan = v; $0.outputMode = .panMix } }
                ), range: -100...100, format: "%.0f", tint: accentCyan)

                Button("C") {
                    vm.mutate { $0.ch2Pan = 0; $0.outputMode = .panMix }
                }
                .font(.caption2.monospaced().bold())
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(bgCard)
                .foregroundStyle(Color.gray)
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }

            Divider()

            Toggle("Harmony Engine", isOn: Binding(
                get: { vm.state.ch2HarmonyEnabled },
                set: { on in vm.mutate { $0.ch2HarmonyEnabled = on } }
            ))
            .font(.caption.weight(.bold))
            .tint(accentCyan)

            HStack(spacing: 8) {
                Picker("Song Key", selection: Binding(
                    get: { vm.state.ch2HarmonyKey },
                    set: { k in vm.mutate { $0.ch2HarmonyKey = k } }
                )) {
                    ForEach(HarmonyKey.allCases) { k in
                        Text(k.displayLabel).tag(k)
                    }
                }
                .pickerStyle(.menu)
                .tint(accentCyan)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(bgCard)
                .clipShape(RoundedRectangle(cornerRadius: 7))

                Picker("Scale", selection: Binding(
                    get: { vm.state.ch2HarmonyScale },
                    set: { s in vm.mutate { $0.ch2HarmonyScale = s } }
                )) {
                    ForEach(HarmonyScale.allCases) { s in
                        Text(s.label).tag(s)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 145)
            }

            HStack(spacing: 5) {
                ForEach(HarmonyInterval.allCases) { iv in
                    let active = vm.state.ch2HarmonyInterval == iv && vm.state.ch2HarmonyEnabled
                    Button {
                        vm.mutate {
                            $0.ch2HarmonyInterval = iv
                            $0.ch2HarmonyEnabled = true
                        }
                    } label: {
                        Text(iv.label)
                            .font(.caption2.monospaced().weight(.bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(active ? accentCyan : bgCard)
                            .foregroundStyle(active ? Color.black : Color.gray)
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                    }
                }
            }

            HStack(spacing: 8) {
                sliderRow("Formant", value: Binding(
                    get: { vm.state.ch2Formant },
                    set: { v in vm.mutate { $0.ch2Formant = v } }
                ), range: -12...12, format: "%+.1f st", tint: accentCyan)

                Button("0") {
                    vm.mutate { $0.ch2Formant = 0 }
                }
                .font(.caption2.monospaced().bold())
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(bgCard)
                .foregroundStyle(Color.gray)
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }

            sliderRow("Harmony Mix", value: Binding(
                get: { vm.state.ch2HarmonyMix },
                set: { v in vm.mutate { $0.ch2HarmonyMix = v } }
            ), range: 0...100, format: "%.0f%%", tint: accentCyan)
        }
        .padding(12)
        .frame(maxWidth: .infinity)
        .background(bgWell)
        .overlay(RoundedRectangle(cornerRadius: 11).stroke(borderColor.opacity(0.75), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 11))
    }

    @ViewBuilder
    private func dspSlidersSection(isWide: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("DELAY SCULPT & CLOCK")
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)

            if isWide {
                HStack(spacing: 16) {
                    sliderRow("Feedback", value: Binding(
                        get: { vm.state.feedback },
                        set: { v in vm.mutate { $0.feedback = v } }
                    ), range: 0...95, format: "%.1f%%", tint: accentOrange)

                    sliderRow("LPF Damp", value: Binding(
                        get: { vm.state.lpfHz },
                        set: { v in vm.mutate { $0.lpfHz = v } }
                    ), range: 500...18000, format: "%.0f Hz", tint: accentOrange)
                }

                HStack(spacing: 16) {
                    sliderRow("HPF Cut", value: Binding(
                        get: { vm.state.hpfHz },
                        set: { v in vm.mutate { $0.hpfHz = v } }
                    ), range: 20...1000, format: "%.0f Hz", tint: accentOrange)

                    sliderRow("Tempo Glide", value: Binding(
                        get: { vm.state.glideMs },
                        set: { v in vm.mutate { $0.glideMs = v } }
                    ), range: 5...250, format: "%.0f ms", tint: accentOrange)
                }
            } else {
                sliderRow("Feedback", value: Binding(
                    get: { vm.state.feedback },
                    set: { v in vm.mutate { $0.feedback = v } }
                ), range: 0...95, format: "%.1f%%", tint: accentOrange)

                sliderRow("LPF Damp", value: Binding(
                    get: { vm.state.lpfHz },
                    set: { v in vm.mutate { $0.lpfHz = v } }
                ), range: 500...18000, format: "%.0f Hz", tint: accentOrange)

                sliderRow("HPF Cut", value: Binding(
                    get: { vm.state.hpfHz },
                    set: { v in vm.mutate { $0.hpfHz = v } }
                ), range: 20...1000, format: "%.0f Hz", tint: accentOrange)

                sliderRow("Tempo Glide", value: Binding(
                    get: { vm.state.glideMs },
                    set: { v in vm.mutate { $0.glideMs = v } }
                ), range: 5...250, format: "%.0f ms", tint: accentOrange)
            }

            sliderRow("Manual BPM (Disables WS Lock)", value: Binding(
                get: { vm.state.manualBpm },
                set: { v in vm.mutate { $0.manualBpm = v; $0.wsSync = false } }
            ), range: 40...300, format: "%.1f BPM", tint: accentOrange)
        }
        .padding(14)
        .background(bgCard)
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(borderColor, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private var webSocketSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("WEBSOCKET SYNC (BPM · GATE · KEY 0-11 · LOOPER REC/PLAY/STOP/DUB/RESET)")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        Circle()
                            .fill(vm.wsStatus == .connected ? Color.green : Color.orange)
                            .frame(width: 7, height: 7)
                        Text("\(vm.wsStatus.rawValue) · \(vm.wsSource)")
                            .font(.caption2)
                            .foregroundStyle(vm.wsStatus == .connected ? Color.green : Color.orange)
                    }
                }
                Spacer()
                Toggle("WS Sync", isOn: Binding(
                    get: { vm.state.wsSync },
                    set: { on in vm.mutate { $0.wsSync = on } }
                ))
                .labelsHidden()
                .tint(.green)
            }

            HStack(spacing: 8) {
                TextField("ws://192.168.1.x:3000/ws/tempo", text: $vm.wsEndpointInput)
                    .font(.caption.monospaced())
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(10)
                    .background(bgWell)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(borderColor, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 8))

                Button("Connect") {
                    vm.applyWsEndpoint()
                }
                .font(.caption.weight(.bold))
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(accentOrange)
                .foregroundStyle(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            Text("Last Packet: \(vm.lastPacket)")
                .font(.caption2.monospaced())
                .lineLimit(1)
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .background(bgCard)
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(borderColor, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private func sliderRow(
        _ title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        format: String,
        tint: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(String(format: format, value.wrappedValue))
                    .font(.caption2.monospacedDigit().weight(.bold))
                    .foregroundStyle(Color.white)
            }
            Slider(value: value, in: range)
                .tint(tint)
        }
    }
}
