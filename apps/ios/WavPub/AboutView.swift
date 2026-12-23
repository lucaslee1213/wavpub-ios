import SwiftUI

struct AboutView: View {
    private var version: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                profile
                infoCard
                linkCard
                Text("非声湃官方客户端；公开上架前需取得声湃许可并接入官方 API。")
                    .font(.caption2)
                    .foregroundStyle(Color.wpFaint)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 32)
        }
        .background(Color.wpBackground)
        .navigationTitle("关于")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var profile: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(LinearGradient(colors: [.wpPurple, Color(hex: "#8a76d6")], startPoint: .topLeading, endPoint: .bottomTrailing))
                Image(systemName: "waveform")
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 76, height: 76)
            .shadow(color: Color.wpPurple.opacity(0.25), radius: 12, x: 0, y: 6)
            VStack(alignment: .leading, spacing: 4) {
                Text("声湃").font(.title2.weight(.heavy)).foregroundStyle(Color.wpInk)
                Text("发现值得听的中文播客").font(.footnote).foregroundStyle(Color.wpMuted)
                Text("版本 \(version)").font(.caption2).foregroundStyle(Color.wpFaint)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 4)
    }

    private var infoCard: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("关于这个客户端").font(.headline.weight(.bold)).foregroundStyle(Color.wpInk)
            infoRow(icon: "square.grid.2x2", title: "首页、单集详情与分类", detail: "内容来自 wav.pub 公开页面。")
            infoRow(icon: "magnifyingglass", title: "搜索", detail: "调用声湃自带搜索，按意思匹配节目与单集。")
            infoRow(icon: "waveform", title: "播放与逐字稿", detail: "音频和 VTT 由设备直接访问 RSS；无 VTT 时用系统语音模型在本机转写。")
            infoRow(icon: "internaldrive", title: "本地数据", detail: "缓存音频、逐字稿和登录令牌只保存在此设备。")
            infoRow(icon: "person.crop.circle", title: "账号同步", detail: "复用声湃网页版登录与收听接口，同步进度、已听完状态和待播。")
        }
        .wpCard(padding: 16)
    }

    private func infoRow(icon: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color.wpPurple)
                .frame(width: 22)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.footnote.weight(.semibold)).foregroundStyle(Color.wpInk)
                Text(detail).font(.caption).foregroundStyle(Color.wpMuted).lineSpacing(2)
            }
        }
    }

    private var linkCard: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("协议与帮助").font(.headline.weight(.bold)).foregroundStyle(Color.wpInk)
            FlowLayout(spacing: 8, lineSpacing: 8) {
                linkButton("用户协议", url: "https://wav.pub/legal/listener-terms-v1")
                linkButton("隐私保护协议", url: "https://wav.pub/legal/listener-privacy-v1")
                linkButton("版权条款", url: "https://wav.pub/copyright/podcast-license-v2")
                linkButton("帮助中心", url: "https://wav.pub/help")
                linkButton("打开 wav.pub", url: "https://wav.pub/")
            }
        }
        .wpCard(padding: 16)
    }

    private func linkButton(_ title: String, url: String) -> some View {
        Button {
            if let url = URL(string: url) { InAppBrowser.present(url) }
        } label: {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(Color.wpBody)
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(Color.wpBackground, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.wpBorder, lineWidth: 0.8))
        }
        .buttonStyle(.plain)
    }
}
