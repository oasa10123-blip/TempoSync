import AVFoundation
import Combine
import Foundation

public enum HostSourceMode: String, CaseIterable, Identifiable {
    case vocalPhrase = "Vocal Phrase Loop"
    case liveInput = "Live Mic / USB Audio"

    public var id: String { rawValue }
}

public struct AudioInputDeviceInfo: Identifiable, Equatable, Hashable {
    public let uid: String
    public let name: String
    public let portType: String
    public let channelCount: Int

    public var id: String { uid }
}

public final class HostAudioEngine: ObservableObject {
    @Published public private(set) var isRunning = false
    @Published public private(set) var sourceMode: HostSourceMode = .vocalPhrase
    @Published public private(set) var statusMessage = "Ready"
    @Published public private(set) var audioUnit: WsSyncDelayAudioUnit?

    // Standalone audio configuration (ignored when hosted as AUv3 inside a DAW)
    @Published public private(set) var availableInputs: [AudioInputDeviceInfo] = []
    @Published public private(set) var selectedInputUID: String? = nil
    @Published public private(set) var preferredSampleRate: Double = 48000.0
    @Published public private(set) var preferredBufferFrames: Int = 256

    // Live hardware negotiated readouts
    @Published public private(set) var actualSampleRate: Double = 48000.0
    @Published public private(set) var actualBufferFrames: Int = 256
    @Published public private(set) var actualLatencyMs: Double = 5.3
    @Published public private(set) var activeInputName: String = "System Default"
    @Published public private(set) var activeOutputName: String = "Speaker / Default"

    public static let supportedSampleRates: [Double] = [44100.0, 48000.0, 96000.0]
    public static let supportedBufferSizes: [Int] = [64, 128, 256, 512, 1024]

    private let engine = AVAudioEngine()
    private var avAudioUnit: AVAudioUnit?
    private var synthNode: AVAudioSourceNode?
    private var inputMixerNode: AVAudioMixerNode?
    private var routeObserver: NSObjectProtocol?
    private var interruptionObserver: NSObjectProtocol?

    public init() {
        let saved = SharedConfigStore.loadStandaloneAudioSettings()
        self.sourceMode = HostSourceMode(rawValue: saved.sourceModeRaw) ?? .vocalPhrase
        self.selectedInputUID = saved.selectedInputUID
        self.preferredSampleRate = Self.supportedSampleRates.contains(saved.preferredSampleRate) ? saved.preferredSampleRate : 48000.0
        self.preferredBufferFrames = Self.supportedBufferSizes.contains(saved.preferredBufferFrames) ? saved.preferredBufferFrames : 256

        AUAudioUnit.registerSubclass(
            WsSyncDelayAudioUnit.self,
            as: WsSyncDelayAudioUnit.componentDescription,
            name: "StudioDSP: TempoSync VST/AUv3",
            version: 1
        )
        observeAudioRouteChanges()
        refreshAudioDevices()
        loadAudioUnit()
    }

    deinit {
        if let routeObserver {
            NotificationCenter.default.removeObserver(routeObserver)
        }
        if let interruptionObserver {
            NotificationCenter.default.removeObserver(interruptionObserver)
        }
    }

    private func observeAudioRouteChanges() {
        routeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] _ in
            self?.refreshAudioDevices()
        }

        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] note in
            guard let self,
                  let info = note.userInfo,
                  let rawType = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: rawType) else { return }
            if type == .began && self.isRunning {
                self.stop()
            } else if type == .ended {
                self.refreshAudioDevices()
            }
        }
    }

    public func refreshAudioDevices() {
        let session = AVAudioSession.sharedInstance()
        let inputs = (session.availableInputs ?? []).map { port in
            AudioInputDeviceInfo(
                uid: port.uid,
                name: port.portName,
                portType: port.portType.rawValue,
                channelCount: max(1, port.channels?.count ?? 1)
            )
        }
        availableInputs = inputs
        updateLiveMetrics(from: session)
    }

    private func updateLiveMetrics(from session: AVAudioSession) {
        let sr = session.sampleRate > 0 ? session.sampleRate : preferredSampleRate
        let bufDur = session.ioBufferDuration > 0 ? session.ioBufferDuration : (Double(preferredBufferFrames) / sr)
        actualSampleRate = sr
        actualLatencyMs = bufDur * 1000.0
        actualBufferFrames = max(32, Int((bufDur * sr).rounded()))

        if let curIn = session.currentRoute.inputs.first {
            activeInputName = curIn.portName
        } else if let selectedUID = selectedInputUID,
                  let match = availableInputs.first(where: { $0.uid == selectedUID }) {
            activeInputName = match.name
        } else {
            activeInputName = availableInputs.first?.name ?? "Built-in / Auto"
        }

        activeOutputName = session.currentRoute.outputs.first?.portName ?? "Default Output"
    }

    private func persistAudioSettings() {
        var cfg = StandaloneAudioSettings()
        cfg.sourceModeRaw = sourceMode.rawValue
        cfg.selectedInputUID = selectedInputUID
        cfg.preferredSampleRate = preferredSampleRate
        cfg.preferredBufferFrames = preferredBufferFrames
        SharedConfigStore.saveStandaloneAudioSettings(cfg)
    }

    private func loadAudioUnit() {
        AVAudioUnit.instantiate(with: WsSyncDelayAudioUnit.componentDescription, options: []) { [weak self] unit, error in
            guard let self else { return }
            if let error {
                DispatchQueue.main.async {
                    self.statusMessage = "AU Init Error: \(error.localizedDescription)"
                }
                return
            }
            guard let unit, let au = unit.auAudioUnit as? WsSyncDelayAudioUnit else { return }
            DispatchQueue.main.async {
                self.avAudioUnit = unit
                self.audioUnit = au
                self.statusMessage = "Engine Ready"
            }
        }
    }

    public func setSourceMode(_ mode: HostSourceMode) {
        guard mode != sourceMode else { return }
        let wasRunning = isRunning
        if wasRunning { stop() }
        sourceMode = mode
        persistAudioSettings()
        if wasRunning { start() }
    }

    public func setPreferredInput(uid: String?) {
        let wasRunning = isRunning
        if wasRunning { stop() }
        selectedInputUID = uid
        persistAudioSettings()
        if wasRunning {
            start()
        } else {
            refreshAudioDevices()
        }
    }

    public func setPreferredSampleRate(_ rate: Double) {
        let wasRunning = isRunning
        if wasRunning { stop() }
        preferredSampleRate = rate
        persistAudioSettings()
        if wasRunning {
            start()
        } else {
            updateLiveMetrics(from: AVAudioSession.sharedInstance())
        }
    }

    public func setPreferredBufferFrames(_ frames: Int) {
        let wasRunning = isRunning
        if wasRunning { stop() }
        preferredBufferFrames = frames
        persistAudioSettings()
        if wasRunning {
            start()
        } else {
            updateLiveMetrics(from: AVAudioSession.sharedInstance())
        }
    }

    public func start() {
        guard let avAudioUnit else {
            statusMessage = "Loading AudioUnit..."
            return
        }

        let session = AVAudioSession.sharedInstance()
        do {
            let category: AVAudioSession.Category = (sourceMode == .liveInput) ? .playAndRecord : .playback
            let options: AVAudioSession.CategoryOptions = (sourceMode == .liveInput)
                ? [.defaultToSpeaker, .allowBluetoothA2DP, .mixWithOthers]
                : [.mixWithOthers]
            try session.setCategory(category, mode: .measurement, options: options)
            try session.setPreferredSampleRate(preferredSampleRate)
            try session.setPreferredIOBufferDuration(Double(preferredBufferFrames) / max(44100.0, preferredSampleRate))

            if sourceMode == .liveInput {
                if let uid = selectedInputUID,
                   let chosenPort = (session.availableInputs ?? []).first(where: { $0.uid == uid }) {
                    try? session.setPreferredInput(chosenPort)
                } else {
                    try? session.setPreferredInput(nil)
                }
            }

            try session.setActive(true)

            if sourceMode == .liveInput, session.maximumInputNumberOfChannels >= 2 {
                try? session.setPreferredInputNumberOfChannels(2)
            }
        } catch {
            statusMessage = "AudioSession error: \(error.localizedDescription)"
            return
        }

        refreshAudioDevices()

        engine.stop()
        engine.reset()
        if let synthNode {
            engine.detach(synthNode)
            self.synthNode = nil
        }
        if let inputMixerNode {
            engine.detach(inputMixerNode)
            self.inputMixerNode = nil
        }

        let outFormat = engine.outputNode.outputFormat(forBus: 0)
        let activeSR = outFormat.sampleRate > 0 ? outFormat.sampleRate : session.sampleRate
        let stereoFormat = AVAudioFormat(standardFormatWithSampleRate: activeSR, channels: 2)!

        if !engine.attachedNodes.contains(avAudioUnit) {
            engine.attach(avAudioUnit)
        }
        engine.connect(avAudioUnit, to: engine.mainMixerNode, format: stereoFormat)

        if sourceMode == .liveInput {
            let hwFormat = engine.inputNode.outputFormat(forBus: 0)
            let mixer = AVAudioMixerNode()
            self.inputMixerNode = mixer
            engine.attach(mixer)
            engine.connect(engine.inputNode, to: mixer, format: hwFormat)
            engine.connect(mixer, to: avAudioUnit, format: stereoFormat)
        } else {
            let sr = stereoFormat.sampleRate
            let vocalNotes: [Double] = [261.63, 293.66, 329.63, 392.0, 329.63, 293.66, 261.63, 220.0]
            let guitarNotes: [Double] = [110.0, 164.81, 220.0, 196.0, 130.81, 164.81, 196.0, 146.83]
            var localVocalPhase = 0.0
            var localGuitarPhase = 0.0
            var localSample = 0
            let node = AVAudioSourceNode(format: stereoFormat) { [weak self] _, _, frameCount, audioBufferList -> OSStatus in
                let bpm = self?.audioUnit?.effectiveBpmSnapshot ?? 120.0
                let stepSamples = max(2048, Int((60.0 / max(20.0, bpm)) * 0.5 * sr))
                let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
                guard abl.count >= 2,
                      let bufL = abl[0].mData?.assumingMemoryBound(to: Float.self),
                      let bufR = abl[1].mData?.assumingMemoryBound(to: Float.self) else { return noErr }

                for i in 0..<Int(frameCount) {
                    let noteIdx = (localSample / stepSamples) % vocalNotes.count
                    let posInStep = localSample % stepSamples
                    let vocalEnv = min(1.0, Double(posInStep) / (0.02 * sr)) * max(0.0, 1.0 - Double(posInStep) / Double(stepSamples))
                    let guitarEnv = min(1.0, Double(posInStep) / (0.006 * sr)) * exp(-Double(posInStep) / (0.18 * sr))

                    localVocalPhase += vocalNotes[noteIdx] / sr
                    if localVocalPhase >= 1.0 { localVocalPhase -= 1.0 }

                    localGuitarPhase += guitarNotes[noteIdx] / sr
                    if localGuitarPhase >= 1.0 { localGuitarPhase -= 1.0 }

                    // Input 1 (L): Vocal melody for CH1 Delay + CH2 Harmony
                    bufL[i] = Float((sin(2 * .pi * localVocalPhase) * 0.65 + sin(4 * .pi * localVocalPhase) * 0.25 + sin(6 * .pi * localVocalPhase) * 0.1) * vocalEnv * 0.45)
                    // Input 2 (R): Guitar pluck for CH3 Looper
                    bufR[i] = Float((sin(2 * .pi * localGuitarPhase) * 0.55 + sin(4 * .pi * localGuitarPhase) * 0.30 + sin(6 * .pi * localGuitarPhase) * 0.15) * guitarEnv * 0.42)
                    localSample += 1
                }
                return noErr
            }
            self.synthNode = node
            engine.attach(node)
            engine.connect(node, to: avAudioUnit, format: stereoFormat)
        }

        do {
            try engine.start()
            isRunning = true
            updateLiveMetrics(from: session)
            statusMessage = sourceMode == .liveInput ? "Live I/O Active" : "Audition Loop Active"
        } catch {
            statusMessage = "Engine Start Error: \(error.localizedDescription)"
        }
    }

    public func stop() {
        engine.stop()
        isRunning = false
        statusMessage = "Stopped"
    }
}
