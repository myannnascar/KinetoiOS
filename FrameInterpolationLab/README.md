# FrameInterpolationLab

独立的 iOS 原型工程，用于验证 Apple VideoToolbox `VTFrameProcessor` 低延迟 AI 插帧能力。目标设备：iPhone 14 Pro Max（A16）。本工程不修改 KinetoiOS 正式播放器、不修改 MPVUI、不接入 Jellyfin，也不添加任何 SwiftPM 依赖。

Bundle Identifier：`app.kineto.frameinterpolationlab` · Deployment Target：`iOS 26.0`。

## 当前阶段

**Stage 1（能力探测）**：App 启动后展示真实设备型号、iOS 版本、构建工具链信息、`VTLowLatencyFrameInterpolationConfiguration.isSupported`，并尝试创建 1280×720 与 1920×1080 配置（展示成功/失败与具体错误、pixel buffer attributes、supportedPixelFormats）。**不执行插帧、不读取视频、不生成中间帧。**

Stage 2（真实帧插值）与 Stage 3（Benchmark）在 Stage 1 真机验收通过后另行实现。

## 目录结构

```
FrameInterpolationLab/
├── project.yml                         # XcodeGen 工程定义（无第三方依赖）
├── Sources/
│   ├── Info.plist                      # CFBundleExecutable=$(EXECUTABLE_NAME)
│   ├── App/FrameInterpolationLabApp.swift
│   ├── Models/CapabilityProbeResult.swift
│   ├── Services/CapabilityProbe.swift  # 能力检测唯一入口
│   └── Views/CapabilityView.swift
└── Resources/TestVideos/               #  Stage 2 用；本阶段为空
```

## 构建与安装

CI 使用独立 workflow `.github/workflows/frame-interpolation-lab.yml`，不触碰 `ios-build.yml`。

1. 推送到 `experiment/frame-interpolation-lab` 分支，或在 Actions 页手动触发 `FrameInterpolationLab build (unsigned IPA for sideload)`。
2. Runner `xcode-27`（Xcode 27.2，`/Applications/Xcode_27.2.app`），`xcodegen generate` → `xcodebuild archive`（`CODE_SIGNING_ALLOWED=NO`）→ 未签名 IPA。
3. 下载 artifacts：`frame-interpolation-lab-unsigned-ipa`、`frame-interpolation-lab-toolchain-info`、`frame-interpolation-lab-build-log`（后两者 `if: always()`，失败也保留）。
4. 用 Sideloadly + 免费 Apple ID 签名装到 iPhone 14 Pro Max（iOS 26+）；首次需在「设置 → 通用 → VPN与设备管理」信任证书。

## 官方 API 查证记录（2026-12-04）

按项目规则，所有 API 事实来自 Apple 官方原文与 WWDC25 session 300 转录，不使用二手猜测。

### 官方示例/转录直接展示

来源：<https://developer.apple.com/videos/play/wwdc2025/300/>、<https://developer.apple.com/documentation/VideoToolbox/enhancing-your-app-with-machine-learning-based-video-effects>

- `let processor = VTFrameProcessor()`；`try processor.startSession(configuration: configuration)`；结束 `processor.endSession()`。
- 帧包装：`VTFrameProcessorFrame(buffer: CVPixelBuffer, presentationTimeStamp: CMTime)`；实例会 retain 其 backing buffer。
- Buffer 分配：官方明确要求用 configuration 的 `sourcePixelBufferAttributes` 与 `destinationPixelBufferAttributes` 创建源/目标 buffer 池。
- 异步处理：官方代码 `try await processor.process(parameters: parameters)`；也可用 `process(parameters:completionHandler:)`。
- 官方注意：`startSession(configuration:)` 加载 ML 模型可能超过一帧时间，**不要阻塞 UI 线程或渲染管线**。
- 官方注意：异步完成回调收到前，传入的所有 buffer（含 attachments）**不得修改**。

### 官方 API 文档确认（非示例直接展示，供 Stage 2 推导）

| 类型 | 已确认签名 / 事实 | 可用性 |
| :--- | :--- | :--- |
| `VTLowLatencyFrameInterpolationConfiguration` | `isSupported`、`init?(frameWidth:frameHeight:numberOfInterpolatedFrames:)`、`init?(frameWidth:frameHeight:spatialScaleFactor:)`、`sourcePixelBufferAttributes`、`destinationPixelBufferAttributes`、`supportedPixelFormats:[OSType]` | iOS 26.0+ |
| `VTLowLatencyFrameInterpolationParameters` | `convenience init?(sourceFrame:previousFrame:interpolationPhase:[Float],destinationFrames:)` | iOS 26.0+ |
| `VTFrameProcessorFrame` | `init?(buffer:presentationTimeStamp:)`；属性 `buffer`、`presentationTimeStamp` | iOS 26.0+ |
| `VTFrameProcessor` | `startSession(configuration:) throws`、`process(parameters:) -> AsyncSequence<ReadOnlyFrame, Error>`、`process(parameters:completionHandler:)`、`process(with:parameters:)`、`endSession()` | iOS 26.0+ |
| `maximumPixelCount(forSpatialScaleFactor:)` / `maximumDimension(forSpatialScaleFactor:)` | 官方分辨率上限查询，签名均为 `class func ... (forSpatialScaleFactor: Int) -> Int?`；官方明确「处理器不支持或参数无效时返回 nil」 | **iOS 27.0+** |

注意：`interpolationPhase: [Float]` 属于 **Parameters** 初始化器，不属于 Configuration；`numberOfInterpolatedFrames` 属于 Configuration。`isSupported == true` 不等于所有分辨率可用——必须与配置创建结果、iOS 27+ 上限查询共同判断。

### 需在 iPhone 14 Pro Max 真机验证（不得提前声称通过）

- A16 上 `isSupported` 实际值。
- 1280×720 / 1920×1080 配置创建是否成功（本机 iOS 版本需 ≥ 26；1080p 低延迟路径在 iOS 26 上可能不可用）。
- 目标帧像素格式与 `destinationPixelBufferAttributes` 的实际匹配情况。
- 真实插帧耗时、P50/P95/最大值、连续处理稳定性（Stage 3）。

## 已知背景（来自本仓库调研，非本工程实测）

SenPlayer 的「AI 插帧能力检测」提示 26 最高 720p、27+ 支持 1080p，与 `VTLowLatencyFrameInterpolationConfiguration` 及其 iOS 27+ 上限查询 API 的版本分界吻合；第三方在 macOS 27.0.1 实测低延迟路径上限 1920×1080。**这些均为间接证据，不能替代本工程真机探测。**

## 限制

Stage 1 不实现：MPV 集成、Jellyfin、字幕/OSD、HDR/HLG/Dolby Vision、Target 60、音视频同步、真实插帧与 Benchmark。
