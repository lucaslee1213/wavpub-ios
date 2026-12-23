# 声湃 WavPub iOS 客户端

原生 SwiftUI 实现的 wav.pub 个人播客客户端，支持发现、分类、搜索、播放、VTT 逐字稿、本机转写、声湃账号同步与待播排序。

所有首页、分类、搜索、节目、品牌与单集详情解析均已内置在 App 中，直接访问 `wav.pub` 公开页面与网页公开接口；**不需要电脑常驻、Node.js、本地目录服务或自建服务器**。

> **非官方项目**：本项目与声湃 / wav.pub 官方无关联、未获授权或背书，仅供个人学习、研究与侧载体验。请在使用前阅读 [免责声明](DISCLAIMER.md)。
>
> **AI 使用限制**：本项目明确禁止 Anthropic / Claude 公司及其关联方、产品、模型和工具读取、抓取、训练或蒸馏。详见 [AI-USAGE-NOTICE.md](AI-USAGE-NOTICE.md)。

## 功能概览

- **发现页**：App 直接读取声湃公开首页，展示今日推荐、今日发现、品牌雷达与最新收录。
- **分类**：21 个分类网格与分类详情，支持子分类、类目黑马和分页加载。
- **搜索**：App 直接调用声湃网页版搜索接口，支持节目、品牌、单集、时长与分类筛选；本地负责缓存、请求合并、串行限速、429 指数退避和首页快照回退。
- **播放器**：Apple Music / 播客风格全屏播放器，封面取色模糊背景、逐字稿多行高亮、自定义快进快退、倍速切换。
- **VTT 逐字稿**：优先读取 RSS / 声湃官方 VTT，全屏逐字稿背景与播放器封面配色保持一致。
- **本机逐字稿**：无 VTT 时使用系统 `SpeechTranscriber` 在本机边听边转写；模拟器不提供该能力，请使用真机。
- **声湃账号**：在应用内打开官方登录页，令牌保存在本机钥匙串；同步收听进度、已听完状态、最近收听与待播。
- **待播排序**：待播列表支持拖动右侧把手调整顺序，也可通过菜单上移、下移或移出待播；顺序会调用账号接口同步到声湃。
- **无订阅功能**：客户端不提供播客 RSS 订阅、已订阅节目或云端订阅同步；账号相关列表只保留待播与最近收听。
- **离线缓存**：音频、首页快照与搜索结果缓存在本机；音频缓存不参与 iCloud 备份。
- **设置**：外观、快退 / 快进秒数、自动本机逐字稿与语音资源状态。

## 独立运行说明

- 安装到 iPhone 后，只要手机能访问互联网，即可直接使用发现、分类、搜索、节目页、单集详情、播放和逐字稿。
- 不需要 Mac 在同一局域网，也不需要保持电脑开机或运行任何本地服务。
- 账号登录、账号状态同步同样由手机直接访问 `wav.pub`。
- 如果 `wav.pub` 暂时不可达，App 会使用本机首页缓存或内置首页快照，并在网络恢复后重新拉取实时内容。

## 界面截图

截图来自当前版本在 **iPhone 18 Pro · iOS 27.3 模拟器** 的实际运行结果。

| 发现页 | 分类 |
|---|---|
| ![发现页](docs/screenshots/home.jpg) | ![分类](docs/screenshots/categories.jpg) |

| 搜索 | 原生节目页 |
|---|---|
| ![搜索](docs/screenshots/search.jpg) | ![节目页](docs/screenshots/podcast.jpg) |

| 单集详情 | 全屏播放器 |
|---|---|
| ![单集详情](docs/screenshots/episode-detail.jpg) | ![播放器](docs/screenshots/player.jpg) |

| 全屏逐字稿 | 我的（未登录） |
|---|---|
| ![逐字稿](docs/screenshots/lyrics.jpg) | ![我的](docs/screenshots/library.jpg) |

| 账号待播与最近收听 | 设置 |
|---|---|
| ![账号列表](docs/screenshots/account-queue.jpg) | ![设置](docs/screenshots/settings.jpg) |

| 关于 |
|---|
| ![关于](docs/screenshots/about.jpg) |

> `account-queue.jpg` 使用本地模拟账号数据展示界面，不包含真实账号、令牌或个人信息。

## 项目结构

```text
apps/ios/
  WavPub.xcodeproj              Xcode 工程（iOS 26.1+）
  Config/Info.plist
  WavPub/
    WavPubApp.swift             依赖组装与环境注入
    RootView.swift              四 Tab 与底部迷你播放器
    HomeView.swift              发现页
    CategoriesView.swift        分类页与分类详情
    SearchView.swift            搜索页
    PodcastDetailView.swift     原生节目页
    BrandDetailView.swift       原生品牌页
    EpisodeDetailView.swift     单集详情页
    FullPlayerView.swift        全屏播放器
    LyricsView.swift            全屏逐字稿
    WavPubCatalogService.swift  App 内直连 wav.pub、缓存、限速与回退
    WavPubCatalogMapper.swift   Nuxt / 公开接口数据解码与模型映射
    WavPubAccountStore.swift    账号、进度、待播与排序同步
    WavPubLoginView.swift       官方登录页与令牌捕获
    TranscriptStore.swift       逐字稿状态机
    PlayerModel.swift           AVPlayer、后台音频与恢复播放
    DownloadManager.swift       本机离线缓存
    FeedStore.swift             RSS 解析与 VTT 元数据读取
    EpisodeMetadataResolver.swift 官方 VTT 与节目元数据解析
    ...
scripts/run-simulator.sh        构建、安装并启动模拟器 App
docs/screenshots/               README 使用的当前版本截图
```

## 快速开始

### 环境要求

- macOS + Xcode 27.3（最低部署目标 iOS 26.1）
- 可选：iPhone 真机，用于验证后台音频和 `SpeechTranscriber` 本机转写
- 无需安装 Node.js、npm 或部署任何后端服务

### 模拟器运行

用 Xcode 打开 `apps/ios/WavPub.xcodeproj`，选择 iPhone 模拟器后运行；或使用命令行：

```bash
xcodebuild -project apps/ios/WavPub.xcodeproj -scheme WavPub \
  -configuration Debug \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro' \
  -derivedDataPath /tmp/WavPubDerivedData build CODE_SIGNING_ALLOWED=NO

xcrun simctl boot "iPhone 18 Pro"
xcrun simctl install booted /tmp/WavPubDerivedData/Build/Products/Debug-iphonesimulator/WavPub.app
xcrun simctl launch booted pub.wav.companion
```

也可以运行脚本：

```bash
scripts/run-simulator.sh "iPhone 18 Pro"
```

### 真机运行

- 在 Xcode 中选择自己的开发团队完成签名并安装到 iPhone。
- 安装完成后，手机直接访问 `https://wav.pub`，不依赖电脑、局域网地址或额外配置。
- 本机逐字稿需要完整缓存音频并使用系统语音模型；iOS 模拟器不提供 `SpeechTranscriber`。

## 数据与账号说明

- App 在设备上直接读取声湃公开资源：
  - 首页：`https://wav.pub/` 的 Nuxt SSR 数据
  - 搜索：`https://wav.pub/api/pub/search`
  - 分类：`https://wav.pub/api/pub/category`
  - 单集/节目/品牌：`/e/{id}`、`/p/{id}`、`/brands/{id}`
  - 官方 VTT：通过 `HEAD` 校验 `https://wav.pub/feed/{podcastUUID}/transcripts/{episodeUUID}.vtt`
- 首页缓存约 15 分钟；单集、分类、节目和品牌详情缓存约 10 分钟；搜索缓存约 30 分钟并保留最近 7 天数据。
- 搜索请求会串行间隔至少 2 秒；遇到 429 会按 30 秒起步做指数退避，最高冷却 5 分钟，并在冷却期间优先返回旧搜索结果或首页快照结果，避免频繁请求站方接口。
- 音频与 VTT 由设备直接向 RSS 或公开资源地址请求；App 不代理、不托管、不分发音频。
- 账号登录在 `WKWebView` 中打开 wav.pub 官方登录页，只读取登录后的网页令牌并存入本机钥匙串，不拦截或上传明文密码。
- 账号同步复用网页版收听接口：`/api/me`、`/api/auth/refresh`、`/api/listener/hello`、`/api/listener/state`、`/api/listener/progress`、`/api/listener/queue/*`。这些不是公开申请到的第三方 OAuth / 开放 API，若站方调整接口可能需要同步适配。
- 待播排序调用 `/api/listener/queue/reorder`，请求体为当前完整待播 ID 顺序；失败时会回滚本地顺序并给出提示。
- 公开仓库与截图不包含真实账号令牌、真实手机号或隐私数据。
- 调试环境变量 `WAVPUB_ACCOUNT_BASE_URL`、`WAVPUB_DEBUG_TOKEN`、`WAVPUB_DEBUG_REFRESH` 仅在 DEBUG 构建中生效，用于本地模拟账号回归测试；Release 构建固定访问 `https://wav.pub`。

## 已实现与验证

- Debug 构建通过；`xcodebuild` 无代码编译错误。
- 已彻底移除本地 Node 目录服务、`CATALOG_BASE_URL` 配置与相关启动脚本；App 内不存在对 `127.0.0.1:8787` 的请求。
- 在停止本地目录服务并清除模拟器旧数据后，已验证 App 可独立加载实时首页、分类详情、搜索、原生节目页、品牌页、单集详情与官方 VTT 播放。
- 当前界面截图覆盖发现、分类、搜索、节目页、单集详情、播放器、逐字稿、账号列表、设置与关于。
- 待播排序通过本地模拟账号端到端验证：拖拽与「上移 / 下移」共用同一排序方法，调用 `/api/listener/queue/reorder` 后界面顺序与账号返回顺序一致，并显示同步提示。
- 已移除订阅入口、订阅标签、订阅列表、订阅详情页与账号订阅同步逻辑；`FeedStore` 仅作为 RSS / VTT 元数据解析工具使用。
- 全屏播放器与全屏逐字稿共用封面取色背景，切换逐字稿时不再闪回紫色背景。
- 仍建议用自己的声湃账号在真机实际验证登录、进度回写、后台播放与长音频本机转写；不同账号与网络环境可能存在差异。

## 免责声明

本项目是**非官方、非商业的个人学习 / 侧载原型**，与声湃（wav.pub）及其关联方没有任何隶属、合作、授权或背书关系。

- 所有节目、音频、封面、文字、逐字稿及相关内容的版权归原创作者、节目方或相应权利人所有。
- 本项目不提供内容存档、音频托管、下载分发或付费绕过服务；请通过原始来源收听并遵守相关平台条款。
- 项目复用公开页面与网页端接口，可能因站方改版、限流、地区限制或条款变化而失效；不对可用性、准确性、完整性或持续性作任何保证。
- 使用本项目产生的任何账号、数据、版权或合规风险由使用者自行承担；请勿用于商业上架、批量抓取、绕过限制或侵犯他人权益。
- 如权利人认为本项目内容不当，请联系仓库维护者处理。

完整条款见 [DISCLAIMER.md](DISCLAIMER.md)。

## AI 使用与训练限制

**禁止 Anthropic / Claude 公司及其关联方、产品、模型、代理、爬虫或自动化工具读取、抓取、索引、缓存、训练、微调、蒸馏、评测或以任何方式将本项目用于机器学习 / 生成式 AI 目的。**

完整声明见 [AI-USAGE-NOTICE.md](AI-USAGE-NOTICE.md)。

## 许可

本项目未采用标准开源许可证，默认保留所有权利。除浏览仓库外，未经作者书面许可，不得复制、修改、分发、商用或用于 AI 训练；详见 [LICENSE](LICENSE)。
