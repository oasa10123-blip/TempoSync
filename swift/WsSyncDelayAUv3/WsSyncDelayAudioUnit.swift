import AVFoundation
import AudioToolbox
import Foundation
import os.lock

public final class WsSyncDelayAudioUnit: AUAudioUnit {
    public static let componentDescription = AudioComponentDescription(
        componentType: kAudioUnitType_Effect,
        componentSubType: fourCharCode("WSDL"),
        componentManufacturer: fourCharCode("SDSP"),
        componentFlags: 0,
        componentFlagsMask: 0
    )

    private static let fullStateBlobKey = "ws_sync_delay_state_v1"
    private static let fullStateWsURLKey = "ws_sync_delay_endpoint_v1"

    private var _inputBusses: AUAudioUnitBusArray!
    private var _outputBusses: AUAudioUnitBusArray!
    private var inputBus: AUAudioUnitBus!
    private var outputBus: AUAudioUnitBus!

    private var _parameterTree: AUParameterTree!
    public let wsClient = WsTempoClient()

    private let dspHandle: OpaquePointer
    private let stateLock: UnsafeMutablePointer<os_unfair_lock_s>
    private var state: DelayParametersState
    private var cachedCParams: WsDelayCParams
    private var activeWsBpm: Double

    private var pendingLooperCommand: LooperCommand = .none
    private var looperCommandSeq: UInt32 = 0
    private var lastWsLooperSeq: UInt32 = 0

    private var isSyncingTreeFromState = false
    private var pendingPersistWorkItem: DispatchWorkItem?

    public private(set) var hostSampleRate: Double = 48000.0
    public private(set) var hostBufferFrames: Int = 256

    public var currentStateSnapshot: DelayParametersState {
        os_unfair_lock_lock(stateLock)
        let copy = state
        os_unfair_lock_unlock(stateLock)
        return copy
    }

    public var effectiveBpmSnapshot: Double {
        os_unfair_lock_lock(stateLock)
        let bpm = state.wsSync ? activeWsBpm : state.manualBpm
        os_unfair_lock_unlock(stateLock)
        return bpm
    }

    public var currentDelayMsSnapshot: Double {
        Double(wsdelay_get_current_delay_ms(dspHandle))
    }

    public var detectedMidiSnapshot: Double {
        Double(wsdelay_get_detected_midi(dspHandle))
    }

    public var looperStateSnapshot: LooperState {
        LooperState(rawValue: Int(wsdelay_get_looper_state(dspHandle))) ?? .empty
    }

    public var loopLengthSecondsSnapshot: Double {
        Double(wsdelay_get_loop_length_seconds(dspHandle))
    }

    public var loopProgressSnapshot: Double {
        Double(wsdelay_get_loop_progress(dspHandle))
    }

    public override var shouldBypassEffect: Bool {
        didSet {
            schedulePersist(immediate: true)
            DispatchQueue.main.async { [weak self] in
                self?.onStateDidChange?()
            }
        }
    }

    public override init(
        componentDescription: AudioComponentDescription,
        options: AudioComponentInstantiationOptions = []
    ) throws {
        guard let handle = wsdelay_create() else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(kAudioUnitErr_FailedInitialization))
        }
        self.dspHandle = handle
        self.stateLock = UnsafeMutablePointer<os_unfair_lock_s>.allocate(capacity: 1)
        self.stateLock.initialize(to: os_unfair_lock_s())

        let persisted = SharedConfigStore.loadPluginState()
        self.state = persisted.parameters
        self.activeWsBpm = max(20.0, min(350.0, persisted.lastWsBpm))
        let initBpm = persisted.parameters.wsSync ? self.activeWsBpm : persisted.parameters.manualBpm
        self.cachedCParams = persisted.parameters.toCParams(effectiveBpm: initBpm)

        try super.init(componentDescription: componentDescription, options: options)

        super.shouldBypassEffect = persisted.bypass

        let defaultFormat = AVAudioFormat(standardFormatWithSampleRate: 48000.0, channels: 2)!
        inputBus = try AUAudioUnitBus(format: defaultFormat)
        outputBus = try AUAudioUnitBus(format: defaultFormat)
        inputBus.maximumChannelCount = 2
        outputBus.maximumChannelCount = 2

        _inputBusses = AUAudioUnitBusArray(audioUnit: self, busType: .input, busses: [inputBus])
        _outputBusses = AUAudioUnitBusArray(audioUnit: self, busType: .output, busses: [outputBus])

        setupParameters()
        pushStateToParameterTree(persisted.parameters)
        setupWebSocketBridge()
    }

    deinit {
        persistNow()
        wsClient.stop()
        wsdelay_destroy(dspHandle)
        stateLock.deinitialize(count: 1)
        stateLock.deallocate()
    }

    public override var inputBusses: AUAudioUnitBusArray { _inputBusses }
    public override var outputBusses: AUAudioUnitBusArray { _outputBusses }
    public override var parameterTree: AUParameterTree? {
        get { _parameterTree }
        set { _parameterTree = newValue }
    }

    public override var channelCapabilities: [NSNumber]? {
        [1, 2, 2, 2]
    }

    public override var canProcessInPlace: Bool { false }
    public override var maximumFramesToRender: AUAudioFrameCount {
        didSet {
            hostBufferFrames = Int(maximumFramesToRender)
        }
    }

    public override var fullState: [String: Any]? {
        get {
            var dict = super.fullState ?? [:]
            os_unfair_lock_lock(stateLock)
            let snap = PersistedPluginState(
                parameters: state,
                bypass: shouldBypassEffect,
                lastWsBpm: activeWsBpm,
                updatedAt: Date().timeIntervalSince1970
            )
            os_unfair_lock_unlock(stateLock)
            if let data = try? JSONEncoder().encode(snap) {
                dict[Self.fullStateBlobKey] = data
            }
            dict[Self.fullStateWsURLKey] = wsClient.endpointURL
            return dict
        }
        set {
            super.fullState = newValue
            guard let dict = newValue else { return }

            if let urlStr = dict[Self.fullStateWsURLKey] as? String, !urlStr.isEmpty {
                wsClient.updateEndpoint(urlStr)
            }

            if let data = dict[Self.fullStateBlobKey] as? Data,
               let decoded = try? JSONDecoder().decode(PersistedPluginState.self, from: data) {
                os_unfair_lock_lock(stateLock)
                state = decoded.parameters
                activeWsBpm = max(20.0, min(350.0, decoded.lastWsBpm))
                let effBpm = state.wsSync ? activeWsBpm : state.manualBpm
                cachedCParams = state.toCParams(
                    effectiveBpm: effBpm,
                    looperCommand: pendingLooperCommand,
                    looperCommandSeq: looperCommandSeq
                )
                os_unfair_lock_unlock(stateLock)

                super.shouldBypassEffect = decoded.bypass
                wsdelay_set_params(dspHandle, cachedCParams)
                pushStateToParameterTree(decoded.parameters)
                schedulePersist(immediate: true)
                DispatchQueue.main.async { [weak self] in
                    self?.onStateDidChange?()
                }
            }
        }
    }

    public override var fullStateForDocument: [String: Any]? {
        get { fullState }
        set { fullState = newValue }
    }

    public override func allocateRenderResources() throws {
        try super.allocateRenderResources()
        hostSampleRate = outputBus.format.sampleRate
        hostBufferFrames = Int(maximumFramesToRender)
        wsdelay_prepare(dspHandle, hostSampleRate)
        syncParamsToDSP()
        wsClient.start()
        DispatchQueue.main.async { [weak self] in
            self?.onStateDidChange?()
        }
    }

    public override func deallocateRenderResources() {
        persistNow()
        wsClient.stop()
        wsdelay_reset(dspHandle)
        super.deallocateRenderResources()
    }

    public override var internalRenderBlock: AUInternalRenderBlock {
        let handle = self.dspHandle
        let lock = self.stateLock
        return { [weak self] _, timestamp, frameCount, _, outputData, _, pullInputBlock in
            guard let self, let pullInputBlock else {
                return kAudioUnitErr_NoConnection
            }

            var inputFlags = AudioUnitRenderActionFlags(rawValue: 0)
            let status = pullInputBlock(&inputFlags, timestamp, frameCount, 0, outputData)
            if status != noErr {
                return status
            }

            var localCParams = self.cachedCParams
            if os_unfair_lock_trylock(lock) {
                localCParams = self.cachedCParams
                os_unfair_lock_unlock(lock)
            }
            wsdelay_set_params(handle, localCParams)

            let abl = UnsafeMutableAudioBufferListPointer(outputData)
            guard abl.count >= 1 else { return noErr }

            let frames = Int32(frameCount)
            let outL = abl[0].mData?.assumingMemoryBound(to: Float.self)
            let outR = (abl.count > 1) ? abl[1].mData?.assumingMemoryBound(to: Float.self) : nil

            if let outL {
                wsdelay_process_stereo(handle, outL, outR, outL, outR ?? outL, frames, self.shouldBypassEffect)
            }

            return noErr
        }
    }

    private func setupParameters() {
        let pNote = AUParameterTree.createParameter(withIdentifier: "noteDivision", name: "Note Value", address: DelayParamAddress.noteDivision.rawValue, min: 0, max: 5, unit: .indexed, unitName: nil, flags: [.flag_IsReadable, .flag_IsWritable], valueStrings: NoteDivision.allCases.map(\.shortLabel), dependentParameters: nil)
        let pDot = AUParameterTree.createParameter(withIdentifier: "dotMode", name: "Dot Mode", address: DelayParamAddress.dotMode.rawValue, min: 0, max: 2, unit: .indexed, unitName: nil, flags: [.flag_IsReadable, .flag_IsWritable], valueStrings: DotMode.allCases.map(\.label), dependentParameters: nil)
        let pFb = AUParameterTree.createParameter(withIdentifier: "feedback", name: "Feedback", address: DelayParamAddress.feedback.rawValue, min: 0, max: 95, unit: .percent, unitName: "%", flags: [.flag_IsReadable, .flag_IsWritable], valueStrings: nil, dependentParameters: nil)
        let pLpf = AUParameterTree.createParameter(withIdentifier: "lpfHz", name: "LPF Damp", address: DelayParamAddress.lpfHz.rawValue, min: 500, max: 18000, unit: .hertz, unitName: "Hz", flags: [.flag_IsReadable, .flag_IsWritable], valueStrings: nil, dependentParameters: nil)
        let pHpf = AUParameterTree.createParameter(withIdentifier: "hpfHz", name: "HPF Cut", address: DelayParamAddress.hpfHz.rawValue, min: 20, max: 1000, unit: .hertz, unitName: "Hz", flags: [.flag_IsReadable, .flag_IsWritable], valueStrings: nil, dependentParameters: nil)
        let pStereo = AUParameterTree.createParameter(withIdentifier: "stereoMode", name: "Delay Routing", address: DelayParamAddress.stereoMode.rawValue, min: 0, max: 1, unit: .indexed, unitName: nil, flags: [.flag_IsReadable, .flag_IsWritable], valueStrings: StereoMode.allCases.map(\.label), dependentParameters: nil)
        let pGlide = AUParameterTree.createParameter(withIdentifier: "glideMs", name: "Tempo Glide", address: DelayParamAddress.glideMs.rawValue, min: 5, max: 250, unit: .milliseconds, unitName: "ms", flags: [.flag_IsReadable, .flag_IsWritable], valueStrings: nil, dependentParameters: nil)
        let pWsSync = AUParameterTree.createParameter(withIdentifier: "wsSync", name: "WS Sync", address: DelayParamAddress.wsSync.rawValue, min: 0, max: 1, unit: .boolean, unitName: nil, flags: [.flag_IsReadable, .flag_IsWritable], valueStrings: nil, dependentParameters: nil)
        let pManualBpm = AUParameterTree.createParameter(withIdentifier: "manualBpm", name: "Manual BPM", address: DelayParamAddress.manualBpm.rawValue, min: 40, max: 300, unit: .BPM, unitName: "BPM", flags: [.flag_IsReadable, .flag_IsWritable], valueStrings: nil, dependentParameters: nil)
        let pInputMute = AUParameterTree.createParameter(withIdentifier: "inputMute", name: "CH1 Delay Gate", address: DelayParamAddress.inputMute.rawValue, min: 0, max: 1, unit: .boolean, unitName: nil, flags: [.flag_IsReadable, .flag_IsWritable], valueStrings: nil, dependentParameters: nil)
        let pCh1Dry = AUParameterTree.createParameter(withIdentifier: "ch1Dry", name: "CH1 Dry", address: DelayParamAddress.ch1Dry.rawValue, min: 0, max: 100, unit: .percent, unitName: "%", flags: [.flag_IsReadable, .flag_IsWritable], valueStrings: nil, dependentParameters: nil)
        let pCh1Lvl = AUParameterTree.createParameter(withIdentifier: "ch1Level", name: "CH1 Level", address: DelayParamAddress.ch1Level.rawValue, min: 0, max: 100, unit: .percent, unitName: "%", flags: [.flag_IsReadable, .flag_IsWritable], valueStrings: nil, dependentParameters: nil)
        let pCh2Lvl = AUParameterTree.createParameter(withIdentifier: "ch2Level", name: "CH2 Level", address: DelayParamAddress.ch2Level.rawValue, min: 0, max: 100, unit: .percent, unitName: "%", flags: [.flag_IsReadable, .flag_IsWritable], valueStrings: nil, dependentParameters: nil)
        let pCh1Pan = AUParameterTree.createParameter(withIdentifier: "ch1Pan", name: "CH1 Pan", address: DelayParamAddress.ch1Pan.rawValue, min: -100, max: 100, unit: .pan, unitName: nil, flags: [.flag_IsReadable, .flag_IsWritable], valueStrings: nil, dependentParameters: nil)
        let pCh2Pan = AUParameterTree.createParameter(withIdentifier: "ch2Pan", name: "CH2 Pan", address: DelayParamAddress.ch2Pan.rawValue, min: -100, max: 100, unit: .pan, unitName: nil, flags: [.flag_IsReadable, .flag_IsWritable], valueStrings: nil, dependentParameters: nil)
        let pCh1Mute = AUParameterTree.createParameter(withIdentifier: "ch1Mute", name: "CH1 Mute", address: DelayParamAddress.ch1Mute.rawValue, min: 0, max: 1, unit: .boolean, unitName: nil, flags: [.flag_IsReadable, .flag_IsWritable], valueStrings: nil, dependentParameters: nil)
        let pCh2Mute = AUParameterTree.createParameter(withIdentifier: "ch2Mute", name: "CH2 Mute", address: DelayParamAddress.ch2Mute.rawValue, min: 0, max: 1, unit: .boolean, unitName: nil, flags: [.flag_IsReadable, .flag_IsWritable], valueStrings: nil, dependentParameters: nil)
        let pOutMode = AUParameterTree.createParameter(withIdentifier: "outputMode", name: "Output Mode", address: DelayParamAddress.outputMode.rawValue, min: 0, max: 1, unit: .indexed, unitName: nil, flags: [.flag_IsReadable, .flag_IsWritable], valueStrings: OutputMode.allCases.map(\.label), dependentParameters: nil)
        let pHarmOn = AUParameterTree.createParameter(withIdentifier: "ch2HarmonyEnabled", name: "CH2 Harmony", address: DelayParamAddress.ch2HarmonyEnabled.rawValue, min: 0, max: 1, unit: .boolean, unitName: nil, flags: [.flag_IsReadable, .flag_IsWritable], valueStrings: nil, dependentParameters: nil)
        let pHarmKey = AUParameterTree.createParameter(withIdentifier: "ch2HarmonyKey", name: "Harmony Key", address: DelayParamAddress.ch2HarmonyKey.rawValue, min: 0, max: 11, unit: .indexed, unitName: nil, flags: [.flag_IsReadable, .flag_IsWritable], valueStrings: HarmonyKey.allCases.map(\.displayLabel), dependentParameters: nil)
        let pHarmScale = AUParameterTree.createParameter(withIdentifier: "ch2HarmonyScale", name: "Harmony Scale", address: DelayParamAddress.ch2HarmonyScale.rawValue, min: 0, max: 1, unit: .indexed, unitName: nil, flags: [.flag_IsReadable, .flag_IsWritable], valueStrings: HarmonyScale.allCases.map(\.label), dependentParameters: nil)
        let pHarmIv = AUParameterTree.createParameter(withIdentifier: "ch2HarmonyInterval", name: "Harmony Interval", address: DelayParamAddress.ch2HarmonyInterval.rawValue, min: 0, max: 5, unit: .indexed, unitName: nil, flags: [.flag_IsReadable, .flag_IsWritable], valueStrings: HarmonyInterval.allCases.map(\.label), dependentParameters: nil)
        let pFormant = AUParameterTree.createParameter(withIdentifier: "ch2Formant", name: "CH2 Formant", address: DelayParamAddress.ch2Formant.rawValue, min: -12, max: 12, unit: .relativeSemiTones, unitName: "st", flags: [.flag_IsReadable, .flag_IsWritable], valueStrings: nil, dependentParameters: nil)
        let pHarmMix = AUParameterTree.createParameter(withIdentifier: "ch2HarmonyMix", name: "Harmony Mix", address: DelayParamAddress.ch2HarmonyMix.rawValue, min: 0, max: 100, unit: .percent, unitName: "%", flags: [.flag_IsReadable, .flag_IsWritable], valueStrings: nil, dependentParameters: nil)
        let pCh3Loop = AUParameterTree.createParameter(withIdentifier: "ch3LoopLevel", name: "CH3 Loop Level", address: DelayParamAddress.ch3LoopLevel.rawValue, min: 0, max: 100, unit: .percent, unitName: "%", flags: [.flag_IsReadable, .flag_IsWritable], valueStrings: nil, dependentParameters: nil)
        let pCh3Thru = AUParameterTree.createParameter(withIdentifier: "ch3ThruLevel", name: "CH3 Guitar Thru", address: DelayParamAddress.ch3ThruLevel.rawValue, min: 0, max: 100, unit: .percent, unitName: "%", flags: [.flag_IsReadable, .flag_IsWritable], valueStrings: nil, dependentParameters: nil)
        let pCh3Pan = AUParameterTree.createParameter(withIdentifier: "ch3Pan", name: "CH3 Pan", address: DelayParamAddress.ch3Pan.rawValue, min: -100, max: 100, unit: .pan, unitName: nil, flags: [.flag_IsReadable, .flag_IsWritable], valueStrings: nil, dependentParameters: nil)
        let pCh3Mute = AUParameterTree.createParameter(withIdentifier: "ch3Mute", name: "CH3 Mute", address: DelayParamAddress.ch3Mute.rawValue, min: 0, max: 1, unit: .boolean, unitName: nil, flags: [.flag_IsReadable, .flag_IsWritable], valueStrings: nil, dependentParameters: nil)

        let allParams = [
            pNote, pDot, pFb, pLpf, pHpf, pStereo, pGlide, pWsSync, pManualBpm, pInputMute,
            pCh1Dry, pCh1Lvl, pCh2Lvl, pCh1Pan, pCh2Pan, pCh1Mute, pCh2Mute, pOutMode,
            pHarmOn, pHarmKey, pHarmScale, pHarmIv, pFormant, pHarmMix,
            pCh3Loop, pCh3Thru, pCh3Pan, pCh3Mute
        ]
        _parameterTree = AUParameterTree.createTree(withChildren: allParams)

        _parameterTree.implementorValueObserver = { [weak self] param, value in
            guard let self, !self.isSyncingTreeFromState else { return }
            self.applyAUParam(address: param.address, value: value)
        }

        _parameterTree.implementorValueProvider = { [weak self] param in
            self?.readAUParam(address: param.address) ?? 0
        }
    }

    private func pushStateToParameterTree(_ s: DelayParametersState) {
        guard let tree = _parameterTree else { return }
        isSyncingTreeFromState = true
        defer { isSyncingTreeFromState = false }

        for addr in DelayParamAddress.allCases {
            tree.parameter(withAddress: addr.rawValue)?.value = readParamValue(addr, from: s)
        }
    }

    public var onStateDidChange: (() -> Void)?

    private func setupWebSocketBridge() {
        wsClient.onControlReceived = { [weak self] parsed in
            guard let self else { return }
            os_unfair_lock_lock(self.stateLock)
            if let b = parsed.bpm { self.activeWsBpm = b }
            if self.state.wsSync {
                if let m = parsed.inputMute { self.state.inputMute = m }
                if let m1 = parsed.ch1Mute { self.state.ch1Mute = m1 }
                if let m2 = parsed.ch2Mute { self.state.ch2Mute = m2 }
                if let m3 = parsed.ch3Mute { self.state.ch3Mute = m3 }
                if let h = parsed.harmonyEnabled { self.state.ch2HarmonyEnabled = h }
                if let k = parsed.harmonyKey { self.state.ch2HarmonyKey = k }
                if let sc = parsed.harmonyScale { self.state.ch2HarmonyScale = sc }
                if let iv = parsed.harmonyInterval { self.state.ch2HarmonyInterval = iv }
                if let fmt = parsed.ch2Formant { self.state.ch2Formant = fmt }
                if let mix = parsed.ch2HarmonyMix { self.state.ch2HarmonyMix = mix }

                if let cmd = parsed.looperCommand, cmd != .none {
                    var shouldTrigger = true
                    if let seq = parsed.looperCmdSeq {
                        if seq <= self.lastWsLooperSeq {
                            shouldTrigger = false
                        } else {
                            self.lastWsLooperSeq = seq
                        }
                    }
                    if shouldTrigger {
                        self.pendingLooperCommand = cmd
                        self.looperCommandSeq &+= 1
                        if self.looperCommandSeq == 0 { self.looperCommandSeq = 1 }
                    }
                }
            }
            let snapshotState = self.state
            let bpm = self.state.wsSync ? self.activeWsBpm : self.state.manualBpm
            self.cachedCParams = self.state.toCParams(
                effectiveBpm: bpm,
                looperCommand: self.pendingLooperCommand,
                looperCommandSeq: self.looperCommandSeq
            )
            os_unfair_lock_unlock(self.stateLock)

            self.pushStateToParameterTree(snapshotState)
            self.schedulePersist(immediate: false)
            DispatchQueue.main.async {
                self.onStateDidChange?()
            }
        }
    }

    public func triggerLooper(_ cmd: LooperCommand) {
        guard cmd != .none else { return }
        os_unfair_lock_lock(stateLock)
        pendingLooperCommand = cmd
        looperCommandSeq &+= 1
        if looperCommandSeq == 0 { looperCommandSeq = 1 }
        let bpm = state.wsSync ? activeWsBpm : state.manualBpm
        cachedCParams = state.toCParams(
            effectiveBpm: bpm,
            looperCommand: pendingLooperCommand,
            looperCommandSeq: looperCommandSeq
        )
        let cParams = cachedCParams
        os_unfair_lock_unlock(stateLock)
        // Also apply immediately when audio render isn't running so UI state stays responsive
        wsdelay_set_params(dspHandle, cParams)
        DispatchQueue.main.async { [weak self] in
            self?.onStateDidChange?()
        }
    }

    public func updateState(_ mutate: (inout DelayParametersState) -> Void, syncTree: Bool = true) {
        os_unfair_lock_lock(stateLock)
        mutate(&state)
        let updated = state
        let bpm = state.wsSync ? activeWsBpm : state.manualBpm
        cachedCParams = state.toCParams(
            effectiveBpm: bpm,
            looperCommand: pendingLooperCommand,
            looperCommandSeq: looperCommandSeq
        )
        os_unfair_lock_unlock(stateLock)

        if syncTree {
            pushStateToParameterTree(updated)
        }
        schedulePersist(immediate: false)
        DispatchQueue.main.async {
            self.onStateDidChange?()
        }
    }

    public func resetToDefaults() {
        let fresh = DelayParametersState()
        os_unfair_lock_lock(stateLock)
        state = fresh
        activeWsBpm = 120.0
        cachedCParams = fresh.toCParams(
            effectiveBpm: 120.0,
            looperCommand: pendingLooperCommand,
            looperCommandSeq: looperCommandSeq
        )
        os_unfair_lock_unlock(stateLock)

        super.shouldBypassEffect = false
        pushStateToParameterTree(fresh)
        schedulePersist(immediate: true)
        DispatchQueue.main.async {
            self.onStateDidChange?()
        }
    }

    private func schedulePersist(immediate: Bool) {
        pendingPersistWorkItem?.cancel()
        if immediate {
            persistNow()
            return
        }
        let item = DispatchWorkItem { [weak self] in
            self?.persistNow()
        }
        pendingPersistWorkItem = item
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.15, execute: item)
    }

    private func persistNow() {
        os_unfair_lock_lock(stateLock)
        let snapshot = PersistedPluginState(
            parameters: state,
            bypass: shouldBypassEffect,
            lastWsBpm: activeWsBpm,
            updatedAt: Date().timeIntervalSince1970
        )
        os_unfair_lock_unlock(stateLock)
        SharedConfigStore.savePluginState(snapshot)
    }

    private func syncParamsToDSP() {
        os_unfair_lock_lock(stateLock)
        let bpm = state.wsSync ? activeWsBpm : state.manualBpm
        cachedCParams = state.toCParams(
            effectiveBpm: bpm,
            looperCommand: pendingLooperCommand,
            looperCommandSeq: looperCommandSeq
        )
        let cParams = cachedCParams
        os_unfair_lock_unlock(stateLock)
        wsdelay_set_params(dspHandle, cParams)
    }

    private func applyAUParam(address: AUParameterAddress, value: AUValue) {
        guard let addr = DelayParamAddress(rawValue: address) else { return }
        updateState({ s in
            switch addr {
            case .noteDivision: s.noteDivision = NoteDivision(rawValue: Int(value.rounded())) ?? .eighth
            case .dotMode: s.dotMode = DotMode(rawValue: Int(value.rounded())) ?? .normal
            case .feedback: s.feedback = Double(value)
            case .lpfHz: s.lpfHz = Double(value)
            case .hpfHz: s.hpfHz = Double(value)
            case .stereoMode: s.stereoMode = StereoMode(rawValue: Int(value.rounded())) ?? .stereo
            case .glideMs: s.glideMs = Double(value)
            case .wsSync: s.wsSync = value >= 0.5
            case .manualBpm: s.manualBpm = Double(value)
            case .inputMute: s.inputMute = value >= 0.5
            case .ch1Dry: s.ch1Dry = Double(value)
            case .ch1Level: s.ch1Level = Double(value)
            case .ch2Level: s.ch2Level = Double(value)
            case .ch1Pan: s.ch1Pan = Double(value)
            case .ch2Pan: s.ch2Pan = Double(value)
            case .ch1Mute: s.ch1Mute = value >= 0.5
            case .ch2Mute: s.ch2Mute = value >= 0.5
            case .outputMode: s.outputMode = OutputMode(rawValue: Int(value.rounded())) ?? .splitLR
            case .ch2HarmonyEnabled: s.ch2HarmonyEnabled = value >= 0.5
            case .ch2HarmonyKey: s.ch2HarmonyKey = HarmonyKey(rawValue: Int(value.rounded())) ?? .c
            case .ch2HarmonyScale: s.ch2HarmonyScale = HarmonyScale(rawValue: Int(value.rounded())) ?? .major
            case .ch2HarmonyInterval: s.ch2HarmonyInterval = HarmonyInterval(rawValue: Int(value.rounded())) ?? .thirdUp
            case .ch2Formant: s.ch2Formant = Double(value)
            case .ch2HarmonyMix: s.ch2HarmonyMix = Double(value)
            case .ch3LoopLevel: s.ch3LoopLevel = Double(value)
            case .ch3ThruLevel: s.ch3ThruLevel = Double(value)
            case .ch3Pan: s.ch3Pan = Double(value)
            case .ch3Mute: s.ch3Mute = value >= 0.5
            }
        }, syncTree: false)
    }

    private func readAUParam(address: AUParameterAddress) -> AUValue {
        guard let addr = DelayParamAddress(rawValue: address) else { return 0 }
        let s = currentStateSnapshot
        return readParamValue(addr, from: s)
    }

    private func readParamValue(_ addr: DelayParamAddress, from s: DelayParametersState) -> AUValue {
        switch addr {
        case .noteDivision: return AUValue(s.noteDivision.rawValue)
        case .dotMode: return AUValue(s.dotMode.rawValue)
        case .feedback: return AUValue(s.feedback)
        case .lpfHz: return AUValue(s.lpfHz)
        case .hpfHz: return AUValue(s.hpfHz)
        case .stereoMode: return AUValue(s.stereoMode.rawValue)
        case .glideMs: return AUValue(s.glideMs)
        case .wsSync: return s.wsSync ? 1 : 0
        case .manualBpm: return AUValue(s.manualBpm)
        case .inputMute: return s.inputMute ? 1 : 0
        case .ch1Dry: return AUValue(s.ch1Dry)
        case .ch1Level: return AUValue(s.ch1Level)
        case .ch2Level: return AUValue(s.ch2Level)
        case .ch1Pan: return AUValue(s.ch1Pan)
        case .ch2Pan: return AUValue(s.ch2Pan)
        case .ch1Mute: return s.ch1Mute ? 1 : 0
        case .ch2Mute: return s.ch2Mute ? 1 : 0
        case .outputMode: return AUValue(s.outputMode.rawValue)
        case .ch2HarmonyEnabled: return s.ch2HarmonyEnabled ? 1 : 0
        case .ch2HarmonyKey: return AUValue(s.ch2HarmonyKey.rawValue)
        case .ch2HarmonyScale: return AUValue(s.ch2HarmonyScale.rawValue)
        case .ch2HarmonyInterval: return AUValue(s.ch2HarmonyInterval.rawValue)
        case .ch2Formant: return AUValue(s.ch2Formant)
        case .ch2HarmonyMix: return AUValue(s.ch2HarmonyMix)
        case .ch3LoopLevel: return AUValue(s.ch3LoopLevel)
        case .ch3ThruLevel: return AUValue(s.ch3ThruLevel)
        case .ch3Pan: return AUValue(s.ch3Pan)
        case .ch3Mute: return s.ch3Mute ? 1 : 0
        }
    }
}

private func fourCharCode(_ string: String) -> OSType {
    var result: OSType = 0
    for scalar in string.unicodeScalars.prefix(4) {
        result = (result << 8) + OSType(scalar.value & 0xFF)
    }
    return result
}
