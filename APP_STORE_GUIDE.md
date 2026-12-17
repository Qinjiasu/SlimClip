# SlimClip · Mac 编译与 App Store 上架指南

> 目标：在一台装了 Xcode 的 Mac 上，用 30 分钟把这份工程跑起来，并提交到**海外区 App Store**（不勾中国大陆，因此不需要 ICP 备案）。
>
> 工程定位：iOS 17+ / SwiftUI 原生 / 100% 本地离线处理 / 无后端、无账号、无追踪。
> 三个功能：视频压缩、实况照片转视频或 GIF、照片元数据（GPS）抹除。
> 变现：每日 2 次免费 + Pro 不限次（$0.99 一次性买断，无订阅）。

---

## 0. 你会得到什么

```
SlimClip/
├── project.yml                     ← XcodeGen 工程定义（iOS 17.0，Swift 5.9）
├── APP_STORE_GUIDE.md              ← 本文件
├── README.md
├── docs/
│   ├── privacy-policy.html         ← 中英双语隐私政策（可直接 GitHub Pages）
│   └── support.html                ← 中英双语支持页 + FAQ
├── Resources/
│   ├── Assets.xcassets/            ← AppIcon（1024×1024，无 alpha）+ AccentColor + 启动底色
│   └── SlimClip.storekit           ← 本地内购测试配置（Xcode 直接跑通内购）
└── Sources/
    ├── SlimClipApp.swift           ← App 入口，注入 StoreManager / UsageQuotaManager
    ├── Models/
    │   └── UsageQuotaManager.swift ← 每日 2 次免费额度，本地零点重置，Pro 不限
    ├── Services/
    │   ├── StoreManager.swift      ← StoreKit 2：购买 / 恢复 / Transaction.updates 监听
    │   ├── VideoCompressor.swift   ← AVAssetExportSession 三档压缩 + 进度 + 体积对比
    │   ├── LivePhotoConverter.swift← PHAssetResource 导出实况视频 + ImageIO 合成 GIF
    │   ├── PrivacyScrubber.swift   ← ImageIO 读取并抹除 GPS/相机/时间等 EXIF
    │   └── PhotoLibraryService.swift← 相册「仅添加」权限、缩略图、保存
    ├── Support/                    ← 临时文件管理、错误文案、链接、Transferable
    └── Views/                      ← 3 个功能页 + 付费墙 + 设置 + 设计组件
```

代码总量约 2,600 行，无第三方依赖、无占位伪代码，所有功能都是真实实现。

---

## 1. 前置条件

| 项目 | 要求 |
|---|---|
| Mac | macOS 13 Ventura 或更新 |
| Xcode | 15.0 或更新（App Store 免费下载） |
| 开发者账号 | Apple Developer Program，**$99/年**（个人或公司均可） |
| 真机 | 建议一台 iPhone（模拟器没有真实相册和实况照片） |
| Homebrew | 用于安装 XcodeGen（可选，也可手动下载 XcodeGen 二进制） |

```bash
# 没装 Homebrew 的话
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"

# 安装 XcodeGen（用来把 project.yml 变成 .xcodeproj）
brew install xcodegen

# 首次安装 Xcode 后，接受许可并安装命令行工具
sudo xcodebuild -license accept
xcode-select -p
```

> 为什么用 XcodeGen：工程文件（`.xcodeproj`）是一堆容易冲突的 XML，`project.yml` 才是可读的源码。
> 你以后加文件、改设置只改 `project.yml`，重新 `xcodegen generate` 即可。

---

## 2. 生成 Xcode 工程

```bash
cd /path/to/SlimClip          # 解压后的 SlimClip 目录（有 project.yml 的这一层）
xcodegen generate
open SlimClip.xcodeproj
```

生成成功会看到 `SlimClip.xcodeproj`。**以后要打开的是 `.xcodeproj`，不是文件夹。**

---

## 3. 签名、Bundle ID、真机跑起来

1. Xcode 左侧点项目名 `SlimClip` → `TARGETS: SlimClip` → **Signing & Capabilities**
2. 勾选 **Automatically manage signing**
3. **Team** 选你的开发者账号
4. **Bundle Identifier** 改成你自己的，例如 `com.yourname.slimclip`
   - 默认是 `com.qgg.slimclip`，全世界只能有一个人用，注册前先改成你的。
   - 改完记得同步 `project.yml` 里的 `PRODUCT_BUNDLE_IDENTIFIER`，否则下次重新生成会被覆盖。
5. 顶部选择你的 iPhone（不是模拟器）→ ▶️ Run
6. 首次运行 iPhone 会提示「不受信任的开发者」：设置 › 通用 › VPN与设备管理 › 信任你的证书

跑起来后建议按这个顺序自测一遍（真机、Airplane Mode 打开，验证确实不联网）：

- [ ] 压缩：选一段 4K 视频 → Balanced → 看到进度和「体积减少 X%」→ 存储到照片 → 分享菜单能弹出
- [ ] 实况：Live 标签选一张实况照片 → 首次会弹「允许访问相册」→ 允许 → Video 导出能播放 → 再选 GIF，存进相册是动的
- [ ] 隐私：选一张带定位的照片 → 看到 GPS 坐标 → 抹除 → 结果里 GPS 消失、照片方向正常
- [ ] 额度：连续用 3 次，第 3 次应弹出付费墙（每天 2 次）
- [ ] 设置：清除临时文件、隐私政策链接能打开

---

## 4. 在 Xcode 里测试内购（不用真扣钱）

工程已经把 `Resources/SlimClip.storekit` 挂到了 Scheme 的 Run 上，正常情况直接 ▶️ 就能买。

如果没生效，手动设一次：
**Product › Scheme › Edit Scheme… › Run › Options › StoreKit Configuration** → 选 `SlimClip.storekit`。

本地测试要点：

| 场景 | 预期 |
|---|---|
| 点「Unlock forever · $0.99」 | 弹出系统购买框（本地假购买，不扣款）→ Pro 立即解锁，顶部胶囊变 PRO |
| 杀掉 App 再开 | 权益仍在（StoreKit 本地凭据） |
| 设置 › 恢复购买 | 显示已购买，不会报错 |
| 想重来 | Xcode 菜单 **Debug › StoreKit › Manage Transactions…** → 删除交易 |

商品 ID 必须三处一致（这是最容易出错的地方）：

| 商品 | Product ID | 类型 | 本地价 |
|---|---|---|---|
| 买断 | `com.qgg.slimclip.pro.lifetime` | 非消耗型 | $0.99 一次 |

> 如果你改了 Bundle ID，商品 ID 可以不改（内购 ID 不要求带 Bundle ID），但建议保持一致好管理。

---

## 5. 已填好的真实信息（无需再改）

| # | 位置 | 现在的内容 |
|---|---|---|
| 1 | `project.yml` → `PRODUCT_BUNDLE_IDENTIFIER` | `com.qgg.slimclip` |
| 2 | `Sources/Support/AppLinks.swift` | 隐私/支持 URL、X 主页、支持邮箱 |
| 3 | `docs/*.html` | 支持邮箱 `gegesuiyuan@gmail.com` |
| 4 | App Store Connect | 隐私政策 URL、支持 URL 用下面两个地址 |

`AppLinks.swift` 里的链接：

```swift
static let privacyPolicy = URL(string: "https://qinjiasu.github.io/SlimClip/privacy-policy.html")!
static let support       = URL(string: "https://qinjiasu.github.io/SlimClip/support.html")!
static let terms         = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!
static let xProfile      = URL(string: "https://x.com/Qgg1688")!
```

第三条是 Apple 标准 EULA，不用改（除非你自己写用户协议）。

---

## 6. 把 `docs/` 放到 GitHub Pages（免费、免备案）

App Store 要求隐私政策必须有一个**能公开访问的网址**，GitHub Pages 是最省事的做法。

这份工程已经推到公开仓库 `Qinjiasu/SlimClip`，Pages 的来源设为 `main` 分支的 `/docs` 目录：

```bash
# 已在 GitHub 上完成：仓库 Qinjiasu/SlimClip（public）+ Pages(main /docs)
# 以后更新页面只需：
cd ios-apps/SlimClip
git add docs
git commit -m "docs: 更新隐私/支持页"
git push
```

一两分钟后访问：

- `https://qinjiasu.github.io/SlimClip/privacy-policy.html`
- `https://qinjiasu.github.io/SlimClip/support.html`

能打开、中文不乱码、手机上排版正常，就可以填进 App Store Connect 了。

> 国内访问 GitHub Pages 可能不稳定，但审核是苹果海外团队在访问，没问题。

---

## 7. 在 App Store Connect 创建 App

1. 打开 [App Store Connect](https://appstoreconnect.apple.com)
2. **我的 App › + › 新建 App**
   - 平台：iOS
   - 名称：`SlimClip`（若被占用，用 `SlimClip - Shrink Videos` 之类）
   - 主要语言：English (U.S.)
   - Bundle ID：选你在第 3 步注册的那个
   - SKU：`slimclip-001`（随便，不对外）
3. 进入 App › **App 信息**
   - 类别：主类别 `Photo & Video`，次类别 `Utilities`
   - 内容版权：不含第三方内容
   - 年龄分级：4+（问卷里全部选「无」）

> Bundle ID 需要先在 [developer.apple.com › Identifiers](https://developer.apple.com/account/resources/identifiers/list) 注册一次（App IDs › + › App），勾选 In-App Purchase 能力。

---

## 8. 创建一个内购商品（$0.99 买断）

App Store Connect › 你的 App › **App 内购买项目 › +**

### 8.1 非消耗型一次性买断

- 类型：**非消耗型项目（Non-Consumable）**
- 参考名称：`Pro Lifetime`
- 产品 ID：`com.qgg.slimclip.pro.lifetime`
- 价格：**$0.99**（选美国区这个价格点，其他地区由 Apple 自动换算）
- 显示名称：`SlimClip Pro Lifetime`
- 描述：`Unlimited video compression, Live Photo to GIF, and metadata scrubbing. One payment, yours for good.`

只建这一个商品：没有订阅组、没有月付，付费墙上也没有任何“自动续费”条款需要解释，审核和用户理解都最简单。

商品要上传一张 **审核截图**（Review Screenshot，用付费墙页面截图即可，640×920 以上）。

建好后状态是「准备提交」，等 App 版本一起提交审核；审核通过后才会变成「已批准」。

---

## 9. 填写 App 信息（重点：隐私、加密、地区）

### 9.1 App 隐私（App Privacy）

问卷里对「是否收集数据」选 **No**（我们不收集任何数据）：

| 问题 | 回答 |
|---|---|
| Do you or your third-party partners collect data from this app? | **No** |
| 追踪（Tracking） | **No** |
| 相册内容 | 仅在你选择时于本机读取，不上传、不存储于服务器 → 不申报为「收集」 |

隐私政策 URL 填第 6 步的地址。

### 9.2 出口合规（Export Compliance）

工程的 `Info.plist` 已经写入 `ITSAppUsesNonExemptEncryption = false`，提交时不会问你加密问题。
如果还是被问：选「App 只使用标准 HTTPS/OS 提供的加密」，属于豁免。

### 9.3 地区（避免 ICP 备案）

App › **价格与销售范围（Pricing and Availability）**：

- 价格：Free（App 本身免费，收入来自内购）
- **国家或地区：全选，然后取消勾选「中国大陆（China mainland）」**

> 只要不上架中国大陆，就不需要 ICP 备案号；Apple 只对大陆区要求备案。港澳台、日韩、欧美、东南亚都可以上。

### 9.4 版本信息文案（可直接用）

**副标题（30 字符内）**
```
Shrink videos, erase marks
```

**推广文本（170 字符内）**
```
Compress 4K videos, erase watermarks from photos and videos, turn Live Photos into GIFs, and remove GPS and camera metadata. Everything runs on your iPhone — no upload, no account, no tracking.
```

**描述**
```
SlimClip is the pocket toolkit for photos and videos that take up too much space — and reveal too much about you.

• VIDEO COMPRESSION
Shrink 4K and HD videos with three honest presets: High (1080p), Balanced (720p) and Tiny (480p). See the exact before/after size, then save or share the copy. Your original is never touched.

• LIVE PHOTO → VIDEO OR GIF
Every Live Photo hides a three-second clip. Export it as a normal video, or turn it into a looping GIF that plays anywhere.

• WATERMARK ERASE (1.1.0)
Brush over a logo on a photo, or drag a box over a date stamp on a video, and SlimClip rebuilds the pixels from what surrounds them — smart fill, blur or mosaic. Videos are cleaned frame by frame and keep their audio and orientation. The fill runs entirely on the iPhone with our own code: no model download, no server.

• PRIVACY SCRUB
See exactly what your photos carry — GPS coordinates, camera and lens model, serial numbers, capture date — then remove it all in one tap. The photo stays upright and keeps its colours.

• 100% ON DEVICE
No account. No servers. No analytics. No ads. Turn on Airplane Mode and everything still works, because nothing ever leaves your iPhone.

• DAY / NIGHT
One tap on the sun / moon button flips the whole app between light and dark, or set it to follow iOS.

FREE: 2 runs per day across all tools, watermark erase included.
PRO: unlimited runs for a one-time $0.99 unlock — no subscription, nothing renews, and every future tool is included.

Privacy policy: https://qinjiasu.github.io/SlimClip/privacy-policy.html
```

**关键词（100 字符内，逗号分隔，不要重复 App 名）**
```
compress video,resize video,shrink video,watermark remover,remove watermark,erase logo,gif maker,live photo,remove exif,gps remover,metadata,privacy
```

**支持 URL**：第 6 步的 `support.html`
**营销 URL**（可选）：同上或留空
**版权**：`2026 QGG`

---

## 10. 截图（必须，且影响转化）

需要 **6.9 英寸**（iPhone 16 Pro Max / 15 Pro Max）一组，尺寸 1320×2868 或 1290×2796；再补 **6.5 英寸**（1284×2778 / 1242×2688）可选。

最快做法：Xcode 里跑模拟器 → 切到对应机型 → 每个 Tab 截一张 → `Cmd+S` 存桌面。

建议 5 张，按这个顺序（首图决定点击率）：

1. 压缩结果页：大标题 `Make 4K videos 80% smaller`，配体积对比条
2. 三个档位的选择卡：`1080p / 720p / 480p — you pick`
3. 实况转 GIF：`Your Live Photos deserve a second life`
4. 隐私页：勾掉 GPS 的对比图：`Your photos are telling people where you live`
5. 全屏一句话：`No upload. No account. No tracking.`（渐变底 + 图标）

> 截图上的文字直接画在系统截图外面（用 Figma / Canva / Keynote 都行），不要 P 假界面。

---

## 11. 审核备注模板（复制到 App Review Information › Notes）

```
SlimClip is a fully offline photo/video utility. There is no account and no login — please use the app directly.

What to test:
1) Compress tab → Choose a video → pick any video → tap "Compress video".
2) Live tab → Choose a Live Photo → export as Video or GIF.
3) Privacy tab → Choose a photo → the app lists GPS/camera/date metadata → "Remove metadata".

Free tier: 2 runs per day, shared across the three tools, reset at local midnight. Pro removes the limit.
Pro is a single In-App Purchase: com.qgg.slimclip.pro.lifetime (non-consumable, $0.99 one-time).
It is a lifetime unlock with no subscription, so nothing renews and there is nothing to cancel.
StoreKit testing is configured in the project.

Privacy: photo access is used only for the item the user selects; saving uses "Add Photos Only".
All processing happens on-device with AVFoundation / Photos / ImageIO. No data is collected, no server is used,
and the app works in Airplane Mode.

Note: the app is iPhone-only and portrait-only by design.
```

---

### 11.1 1.1.0 的审核备注补充（去水印 + 日夜切换 + 分享）

```
About the new Watermark Erase feature (1.1.0):
- It is a generic pixel editor. The user paints over an area of their own photo (or boxes
  an area of their own video) and the app rebuilds those pixels from the surrounding image
  with code that ships inside the app. There is no model download, no server call, and no
  library of third-party content.
- The app does not fetch, download or re-host any third-party video or photo, and it does
  not implement any site-specific "remove logo from TikTok/YouTube" workflow. Guideline
  5.2.3 is not implicated: the user's own media is edited locally.
- Output is always a new file; the original is never modified.

Sharing: every result screen has an optional Share button (system share sheet) and Settings
has a "Share SlimClip" row. Sharing unlocks nothing — no feature, no runs, no discount — so
there is no incentivised sharing (Guideline 3.2.2 / 5.1.1 do not apply). The one-time
suggestion after the first save can be dismissed with "Maybe later" and never returns.

Day / night: a manual light/dark switch plus a "Follow system" option; the app respects the
system setting by default.
```

---

## 12. TestFlight 与提交

```bash
# 1) Xcode: 顶部设备选 "Any iOS Device (arm64)"
# 2) Product › Archive
# 3) Organizer 弹出 → Distribute App › App Store Connect › Upload
# 4) 回 App Store Connect › TestFlight，等 5–15 分钟处理完
```

1. 先在 TestFlight 用**沙盒账号**买一次 $0.99 买断，确认扣款流程、恢复购买都正常（沙盒不真扣钱）
2. App 版本页里选中刚上传的 Build
3. 确认内购商品已经挂到该版本（App 内购买项目区域会自动带出）
4. 点 **提交审核**（Add for Review → Submit）
5. 一般 24–48 小时出结果

---

## 13. 常见拒审原因与处理

| 拒审理由 | 原因 | 处理 |
|---|---|---|
| **2.1 App Completeness** | 审核员点付费墙或某个按钮崩溃/无响应 | 提交前把第 3 步的自测清单在真机跑一遍 |
| **3.1.1 In-App Purchase** | 内购商品没提交审核，或付费墙没有价格/恢复按钮 | 本工程付费墙两者都有；确认商品随版本一起提交 |
| **4.2 Minimum Functionality** | 被认为太简单 | 强调三合一工具 + 本地处理 + 体积对比，附截图；一般不会被拒 |
| **5.1.1 Data Collection** | 隐私问卷与实际不符 | 本 App 无任何收集，全部选 No 即可 |
| **2.5.1 私有 API** | 用了私有方法 | 本工程只用公开 API（Photos/AVFoundation/ImageIO/StoreKit 2） |
| **手表/HD 图标缺失** | 图标缺少尺寸 | 已用单尺寸 1024 图标（Xcode 15 只需这一张），无 alpha 通道 |
| **Guideline 1.2 用户内容** | 无 | 本 App 不产生用户内容分享，无社交功能 |
| **中国大陆 ICP** | 勾了中国大陆 | 按 9.3 取消勾选即可 |

---

## 14. 排错

| 现象 | 原因与解决 |
|---|---|
| `zsh: command not found: xcodegen` | `brew install xcodegen`；Apple Silicon 记得 `eval "$(/opt/homebrew/bin/brew shellenv)"` |
| 打开工程报 `No such file or directory` | 打开的是文件夹，要点 `SlimClip.xcodeproj` |
| 报错 `Signing for "SlimClip" requires a development team` | Signing & Capabilities 里选 Team；或 Bundle ID 被别人占用，换一个 |
| 运行后付费墙一直显示 `$0.99`（硬编码回退价） | 说明 StoreKit 配置没挂上：Edit Scheme › Run › Options › StoreKit Configuration |
| 真机点购买没弹窗 | 检查商品 ID 是否与 `.storekit` / App Store Connect 完全一致（大小写、点号） |
| `Products couldn't be loaded` | 在 Xcode 里用 StoreKit 配置时不该出现；真机上出现说明商品还没「已批准」，先用 TestFlight 沙盒测 |
| 视频导出失败 | 换 Balanced 档；部分 HEVC 4K 素材用 1080p 预设会失败，属系统限制 |
| 实况照片提示「not a Live Photo」 | 相册权限被拒或只给了「仅添加」；到 iOS 设置 › SlimClip › 照片 里允许「完全访问」或「选中的照片」，再选一张真·实况照片 |
| GIF 存进相册是静态的 | iOS 相册支持动图；如果是在别的 App 里看不动，用「分享」导出文件再发 |
| 编译有 `exportAsynchronously` 弃用警告 | iOS 18 SDK 的提示，不影响上架；等以后换新 async 导出 API 即可 |
| 中文界面 | 当前 UI 是英文（面向海外区）；要中文可在 `Sources` 里把文案换成中文，或加 `Localizable.strings` |

---

## 15. 上架后的两个小动作

1. **定价策略**：$0.99 一次性买断是低价工具类的常规打法，转化率高、没有订阅取消投诉，也不需要在商店页做订阅披露。想提高客单，后续可在同一商品上升价（老用户不受影响），或另加一个高价 Pro+ 版本；本工程付费墙的价格全部从 StoreKit 实时读取，改价无需改代码。
2. **ASO**：标题保持 `SlimClip`，副标题塞关键词（`Shrink videos, strip GPS`），截图第一张必须一句话说清价值。

---

## 16. 想改代码时看哪里

| 想改 | 文件 |
|---|---|
| 免费次数（默认 2 次/天） | `Sources/Models/UsageQuotaManager.swift` → `dailyFreeLimit` |
| 三档压缩画质 | `Sources/Services/VideoCompressor.swift` → `CompressionPreset` |
| GIF 帧数 / 尺寸 | `Sources/Services/LivePhotoConverter.swift` → `makeGIF(frameLimit:maxPixel:)` |
| 抹除哪些元数据 | `Sources/Services/PrivacyScrubber.swift` → `inspect(url:)` |
| 付费墙文案与价格显示 | `Sources/Views/PaywallView.swift`（价格从 StoreKit 实时读取） |
| X 引流入口（@Qgg1688） | `Sources/Support/AppLinks.swift` → `xProfile`（设置页「Follow」分组常驻） |
| 配色 / 圆角 | `Sources/Views/Theme.swift` |
| 工程设置（版本号、设备、权限文案） | `project.yml` → 改完重新 `xcodegen generate` |

> 加新文件后：`xcodegen generate` 会自动收进工程，不需要手动拖进 Xcode。

---

## 17. 已知限制（诚实说明）

- UI 目前只有英文（海外区发行需要）；中文本地化可以后面加。
- 压缩在 App 进入后台时可能被系统中断（长视频请保持前台）。
- 没有批量处理、没有历史记录（这些都是 Pro 的下一步卖点）。
- 实况照片导出依赖「照片」权限；若用户只给「有限访问」，选不到的照片无法处理。
- `AVAssetExportSession` 的进度是系统估算，接近 100% 时会短暂停顿，属正常。

---

**祝上架顺利。** 遇到报错，把 Xcode 的红字（Issue Navigator 里完整的 error 行）发回来，我可以直接定位到文件行号。
