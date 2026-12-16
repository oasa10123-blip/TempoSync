import AVKit
import SwiftUI

struct ContentView: View {
    @StateObject private var hostEngine = HostAudioEngine()
    @StateObject private var viewModel = StudioViewModel()
    @State private var showAudioSetup = false

    private let barBg = Color(red: 16/255, green: 20/255, blue: 27/255)
    private let chipBg = Color(red: 25/255, green: 31/255, blue: 41/255)
    private let borderColor = Color(red: 43/255, green: 52/255, blue: 68/255)

    var body: some View {
        VStack(spacing: 0) {
            standaloneTopBar
            StudioView(vm: viewModel, isStandalone: true)
        }
        .sheet(isPresented: $showAudioSetup) {
            StandaloneAudioSetupSheet(hostEngine: hostEngine)
        }
        .onChange(of: hostEngine.audioUnit) { newAU in
            if let newAU {
                viewModel.attach(audioUnit: newAU)
            }
        }
        .onAppear {
            if let au = hostEngine.audioUnit {
                viewModel.attach(audioUnit: au)
            }
            hostEngine.refreshAudioDevices()
        }
    }

    private var standaloneTopBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 7) {
                Circle()
                    .fill(hostEngine.isRunning ? Color.green : Color.orange)
                    .frame(width: 8, height: 8)
                Text("TempoSync")
                    .font(.headline.bold())
                    .foregroundStyle(Color.white)
            }

            Picker("Source", selection: Binding(
                get: { hostEngine.sourceMode },
                set: { hostEngine.setSourceMode($0) }
            )) {
                ForEach(HostSourceMode.allCases) { mode in
                    Text(mode == .vocalPhrase ? "Vocal Loop" : "Live Audio").tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 210)

            Spacer()

            Button {
                hostEngine.refreshAudioDevices()
                showAudioSetup = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "slider.horizontal.3")
                    Text(String(format: "%.1f kHz · %d · %.1f ms", hostEngine.actualSampleRate / 1000.0, hostEngine.actualBufferFrames, hostEngine.actualLatencyMs))
                        .font(.caption.monospacedDigit().weight(.semibold))
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
                .background(chipBg)
                .foregroundStyle(Color.white)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(borderColor, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            Button {
                if hostEngine.isRunning {
                    hostEngine.stop()
                } else {
                    hostEngine.start()
                }
            } label: {
                Label(
                    hostEngine.isRunning ? "Stop" : "Start",
                    systemImage: hostEngine.isRunning ? "stop.fill" : "play.fill"
                )
                .font(.caption.weight(.bold))
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(hostEngine.isRunning ? Color.red : Color.orange)
                .foregroundStyle(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(barBg)
        .overlay(
            Rectangle()
                .frame(height: 1)
                .foregroundStyle(borderColor),
            alignment: .bottom
        )
    }
}

private struct StandaloneAudioSetupSheet: View {
    @ObservedObject var hostEngine: HostAudioEngine
    @Environment(\.dismiss) private var dismiss

    private let bgMain = Color(red: 13/255, green: 17/255, blue: 23/255)
    private let bgCard = Color(red: 21/255, green: 27/255, blue: 36/255)
    private let borderColor = Color(red: 43/255, green: 52/255, blue: 68/255)
    private let accentOrange = Color(red: 234/255, green: 88/255, blue: 12/255)
    private let accentCyan = Color(red: 56/255, green: 189/255, blue: 248/255)

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // Input & Output Device Section
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("AUDIO INTERFACE & ROUTING")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("Refresh") {
                                hostEngine.refreshAudioDevices()
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(accentCyan)
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text("Input Source Mode")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Picker("Source", selection: Binding(
                                get: { hostEngine.sourceMode },
                                set: { hostEngine.setSourceMode($0) }
                            )) {
                                ForEach(HostSourceMode.allCases) { mode in
                                    Text(mode.rawValue).tag(mode)
                                }
                            }
                            .pickerStyle(.segmented)
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text("Input Device (Built-in Mic / USB Audio Interface)")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)

                            Picker("Input Device", selection: Binding(
                                get: { hostEngine.selectedInputUID ?? "__auto__" },
                                set: { uid in
                                    hostEngine.setPreferredInput(uid: uid == "__auto__" ? nil : uid)
                                }
                            )) {
                                Text("System Automatic (Recommended)").tag("__auto__")
                                ForEach(hostEngine.availableInputs) { dev in
                                    Text("\(dev.name) (\(dev.channelCount) ch)").tag(dev.uid)
                                }
                            }
                            .pickerStyle(.menu)
                            .tint(accentOrange)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .background(bgMain)
                            .overlay(RoundedRectangle(cornerRadius: 9).stroke(borderColor, lineWidth: 1))
                            .clipShape(RoundedRectangle(cornerRadius: 9))
                        }

                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Output Route")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                Text(hostEngine.activeOutputName)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Color.white)
                            }
                            Spacer()
                            OutputRoutePickerButton()
                                .frame(width: 36, height: 36)
                        }
                        .padding(10)
                        .background(bgMain)
                        .overlay(RoundedRectangle(cornerRadius: 9).stroke(borderColor, lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                    }
                    .padding(14)
                    .background(bgCard)
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(borderColor, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 12))

                    // Sample Rate & Buffer Section
                    VStack(alignment: .leading, spacing: 12) {
                        Text("STANDALONE ENGINE PERFORMANCE")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)

                        VStack(alignment: .leading, spacing: 6) {
                            Text("Sample Rate")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                            HStack(spacing: 8) {
                                ForEach(HostAudioEngine.supportedSampleRates, id: \.self) { rate in
                                    let active = abs(hostEngine.preferredSampleRate - rate) < 1.0
                                    Button {
                                        hostEngine.setPreferredSampleRate(rate)
                                    } label: {
                                        Text(String(format: "%.1f kHz", rate / 1000.0))
                                            .font(.subheadline.monospacedDigit().weight(.bold))
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 10)
                                            .background(active ? accentOrange : bgMain)
                                            .foregroundStyle(active ? Color.white : Color.gray)
                                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(active ? accentOrange : borderColor, lineWidth: 1))
                                            .clipShape(RoundedRectangle(cornerRadius: 8))
                                    }
                                }
                            }
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text("Buffer Size (Frames)")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                            HStack(spacing: 6) {
                                ForEach(HostAudioEngine.supportedBufferSizes, id: \.self) { frames in
                                    let active = hostEngine.preferredBufferFrames == frames
                                    Button {
                                        hostEngine.setPreferredBufferFrames(frames)
                                    } label: {
                                        Text("\(frames)")
                                            .font(.caption.monospacedDigit().weight(.bold))
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 10)
                                            .background(active ? accentCyan : bgMain)
                                            .foregroundStyle(active ? Color.black : Color.gray)
                                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(active ? accentCyan : borderColor, lineWidth: 1))
                                            .clipShape(RoundedRectangle(cornerRadius: 8))
                                    }
                                }
                            }
                        }

                        Divider()

                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Actual Hardware Rate")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                Text(String(format: "%.0f Hz · %d frames (%.1f ms)", hostEngine.actualSampleRate, hostEngine.actualBufferFrames, hostEngine.actualLatencyMs))
                                    .font(.caption.monospacedDigit().weight(.bold))
                                    .foregroundStyle(Color.green)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 2) {
                                Text("Active Input")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                Text(hostEngine.activeInputName)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Color.white)
                            }
                        }

                        Text("หมายเหตุ: ค่า Device / Sample Rate / Buffer นี้ใช้เฉพาะตอนเปิดแบบ Standalone เท่านั้น หากใช้งานเป็นปลั๊กอิน AUv3 ใน AUM / Logic Pro / Cubasis ตัวแอพ Host จะเป็นผู้กำหนด Sample Rate และ Buffer ให้โดยอัตโนมัติ")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(14)
                    .background(bgCard)
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(borderColor, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .padding(16)
            }
            .background(bgMain.ignoresSafeArea())
            .navigationTitle("Standalone Audio Setup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.bold)
                        .foregroundStyle(accentOrange)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

private struct OutputRoutePickerButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.tintColor = .white
        picker.activeTintColor = UIColor(red: 234/255, green: 88/255, blue: 12/255, alpha: 1)
        picker.prioritizesVideoDevices = false
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
