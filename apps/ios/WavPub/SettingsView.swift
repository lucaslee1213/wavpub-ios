import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var settings: SettingsStore
    @State private var speechStatus: SpeechModelStatus?
    @State private var preparingSpeech = false
    @State private var speechNotice: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                appearanceSection

                VStack(alignment: .leading, spacing: 12) {
                    SectionHeading(title: "播放设置", subtitle: "同步到播放器、锁屏和线控。")
                    SkipSettingCard(
                        title: "快退",
                        subtitle: "1–300 秒",
                        systemImage: "arrow.counterclockwise",
                        value: settings.skipBackward,
                        presets: [5, 10, 15, 30, 45, 60]
                    ) { settings.setBackward($0) }

                    SkipSettingCard(
                        title: "快进",
                        subtitle: "1–300 秒",
                        systemImage: "arrow.clockwise",
                        value: settings.skipForward,
                        presets: [10, 15, 30, 45, 60, 90]
                    ) { settings.setForward($0) }

                    Toggle(isOn: $settings.autoTranscribeOnPlay) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("无 VTT 时自动本机逐字稿").font(.subheadline.weight(.bold)).foregroundStyle(Color.wpInk)
                            Text("自动缓存并转写；关闭后可在逐字稿页手动生成。")
                                .font(.caption).foregroundStyle(Color.wpMuted).lineSpacing(2)
                        }
                    }
                    .tint(.wpPurple)
                    .wpCard(padding: 15, radius: 18)
                }

                speechSection
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 32)
        }
        .background(Color.wpBackground)
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            speechStatus = await SpeechModelManager.inspect()
        }
    }

    private var appearanceSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeading(title: "外观", subtitle: "跟随系统，或固定浅色 / 深色。")
            HStack(spacing: 8) {
                ForEach(AppearanceMode.allCases) { mode in
                    let selected = settings.appearance == mode
                    Button {
                        settings.appearance = mode
                    } label: {
                        VStack(spacing: 6) {
                            Image(systemName: mode.icon).font(.headline.weight(.semibold))
                            Text(mode.title).font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(selected ? .white : Color.wpBody)
                        .frame(maxWidth: .infinity)
                        .frame(height: 62)
                        .background(selected ? Color.wpPurple : Color.wpBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(selected ? Color.clear : Color.wpBorder, lineWidth: 0.8))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("外观：\(mode.title)")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .wpCard(padding: 10, radius: 18)
        }
    }

    private var speechSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeading(title: "本机逐字稿", subtitle: "没有 VTT 时，用系统语音模型在本机听写。")
            VStack(alignment: .leading, spacing: 11) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: (speechStatus?.isInstalled ?? false) ? "checkmark.seal.fill" : "waveform.badge.mic")
                        .foregroundStyle((speechStatus?.isInstalled ?? false) ? Color.wpSuccess : Color.wpPurple)
                        .font(.title3)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("系统本机语音模型").font(.subheadline.weight(.bold)).foregroundStyle(Color.wpInk)
                        Text(speechStatus?.summary ?? "正在检查系统语音资源…")
                            .font(.caption).foregroundStyle(Color.wpMuted).lineSpacing(2)
                    }
                }
                if let speechStatus, speechStatus.isAvailable, speechStatus.localeIdentifier != nil, !speechStatus.isInstalled {
                    Button {
                        prepareSpeech()
                    } label: {
                        if preparingSpeech {
                            HStack(spacing: 8) { ProgressView(); Text("正在下载中文语音资源…") }
                        } else {
                            Label("准备中文语音资源", systemImage: "arrow.down.circle")
                        }
                    }
                    .buttonStyle(PillButtonStyle(filled: true))
                    .disabled(preparingSpeech)
                }
                if let speechNotice {
                    Text(speechNotice).font(.caption).foregroundStyle(Color.wpPurpleDeep).lineSpacing(2)
                }
                Text("先缓存本集音频，再分块听写，结果边生成边显示；音频不出设备。iOS 模拟器不支持，请用 iOS 26+ 真机。")
                    .font(.caption2).foregroundStyle(Color.wpFaint).lineSpacing(3)
            }
            .wpCard(padding: 15, radius: 18)
        }
    }

    private func prepareSpeech() {
        guard !preparingSpeech else { return }
        preparingSpeech = true
        speechNotice = nil
        Task {
            defer { preparingSpeech = false }
            do {
                let status = try await SpeechModelManager.prepareChineseAssets()
                speechStatus = status
                speechNotice = status.isInstalled ? "中文语音资源已就绪，可以离线生成逐字稿。" : "资源尚未就绪，首次生成时系统会再次尝试下载。"
            } catch {
                speechNotice = "准备中文语音资源失败：\(error.localizedDescription)"
                speechStatus = await SpeechModelManager.inspect()
            }
        }
    }
}

private struct SkipSettingCard: View {
    let title: String
    let subtitle: String
    let systemImage: String
    let value: Int
    let presets: [Int]
    let onChange: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(Color.wpPurple)
                    .frame(width: 30, height: 30)
                    .background(Color.wpPurpleLight, in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.bold)).foregroundStyle(Color.wpInk)
                    Text(subtitle).font(.caption).foregroundStyle(Color.wpMuted)
                }
                Spacer(minLength: 4)
                HStack(spacing: 4) {
                    Text("\(value) 秒")
                        .font(.subheadline.weight(.heavy).monospacedDigit())
                        .foregroundStyle(Color.wpPurpleDeep)
                        .frame(minWidth: 54, alignment: .trailing)
                    Stepper("", value: Binding(
                        get: { value },
                        set: { onChange(min(300, max(1, $0))) }
                    ), in: 1...300)
                    .labelsHidden()
                }
            }
            FlowLayout(spacing: 6, lineSpacing: 6) {
                ForEach(presets, id: \.self) { preset in
                    Button {
                        onChange(preset)
                    } label: {
                        Text("\(preset) 秒")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(value == preset ? .white : Color.wpBody)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(value == preset ? Color.wpPurple : Color.wpBackground, in: Capsule())
                            .overlay(Capsule().strokeBorder(value == preset ? Color.clear : Color.wpBorder, lineWidth: 0.8))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .wpCard(padding: 15, radius: 18)
    }
}
