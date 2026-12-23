import Foundation
import Speech

struct SpeechModelStatus: Equatable {
    var isAvailable: Bool
    var localeIdentifier: String?
    var isInstalled: Bool
    var summary: String
}

enum SpeechModelManager {
    static func inspect() async -> SpeechModelStatus {
        guard SpeechTranscriber.isAvailable else {
            return SpeechModelStatus(isAvailable: false, localeIdentifier: nil, isInstalled: false, summary: "此设备不支持系统本机语音转写")
        }
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "zh-CN")) else {
            return SpeechModelStatus(isAvailable: true, localeIdentifier: nil, isInstalled: false, summary: "系统语音模型暂不支持中文")
        }
        let installed = await SpeechTranscriber.installedLocales.map { $0.identifier.replacingOccurrences(of: "-", with: "_") }
        let target = locale.identifier.replacingOccurrences(of: "-", with: "_")
        let isInstalled = installed.contains(target)
        return SpeechModelStatus(
            isAvailable: true,
            localeIdentifier: locale.identifier,
            isInstalled: isInstalled,
            summary: isInstalled ? "中文（\(locale.identifier)）语音资源已就绪" : "中文（\(locale.identifier)）语音资源尚未安装，首次转写时自动下载"
        )
    }

    /// Downloads the system-managed zh-CN speech asset if needed. Returns the resulting status.
    @discardableResult
    static func prepareChineseAssets() async throws -> SpeechModelStatus {
        guard SpeechTranscriber.isAvailable else { return await inspect() }
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "zh-CN")) else {
            return await inspect()
        }
        let transcriber = SpeechTranscriber(
            locale: locale,
            transcriptionOptions: [],
            reportingOptions: [.volatileResults, .fastResults],
            attributeOptions: [.audioTimeRange]
        )
        _ = try? await AssetInventory.reserve(locale: locale)
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }
        return await inspect()
    }
}
