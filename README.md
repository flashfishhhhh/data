# DATAMOSH iOS — GitHub Actions 未簽署 IPA

用 GitHub Actions 免費 macOS Runner 編譯未簽署 `.ipa`，下載回 Windows 後用 Sideloadly 自行簽名側載到 iPhone。不需要在 Windows 安裝 Xcode，也不需要付費 Apple Developer 帳號。

App 本體是 SwiftUI + WKWebView 殼，內嵌最新版 `index.html`（v2.0 模型：v5 Bloom + 參考錯位刪 keyframe），本機 127.0.0.1 server 提供 secure context（WebCodecs / 相機需要）。

## 檔案結構

```
.
├── .github/
│   └── workflows/
│       └── build.yml          # GitHub Actions：push 自動編譯未簽署 IPA
├── DatamoshMobile/
│   ├── DatamoshMobileApp.swift  # SwiftUI App 本體（WKWebView、本機 server、存相簿/分享/手電筒橋接）
│   ├── Info.plist               # 相機/麥克風/相簿權限、方向、全螢幕
│   └── index.html               # DATAMOSH 最新版網頁本體（內嵌資源）
├── project.yml                  # XcodeGen 設定，雲端生成 .xcodeproj
└── README.md
```

## 使用步驟

### 1. 上傳到 GitHub
1. 在 GitHub 建立一個新 repository（public 或 private 都可以；private 免費額度每月有 macOS runner 分鐘數上限，public 免費）。
2. 把這個資料夾的**全部內容**（含隱藏的 `.github` 資料夾）上傳到 repo 根目錄。Windows 上可用 GitHub Desktop，或網頁 Upload files（注意 `.github/workflows/build.yml` 路徑要正確）。
3. Push 到 `main` 分支後，Actions 會自動啟動；也可以在 repo 的 **Actions** 頁籤手動按 **Run workflow**。

### 2. 下載 IPA
1. 等 Actions 的 **Build Unsigned IPA** 跑完變綠勾（約幾分鐘）。
2. 點進該次 run，頁面下方 **Artifacts** 有 `DATAMOSH-unsigned-ipa`，下載後解壓得到 `DATAMOSH-unsigned.ipa`。

### 3. Sideloadly 簽名側載（Windows）
1. 安裝 [Sideloadly](https://sideloadly.io/) 與 iTunes（或 Apple Devices / iCloud，需含驅動）。
2. iPhone 用傳輸線接電腦，手機跳「信任此電腦」按信任。
3. 開 Sideloadly，拖入 `DATAMOSH-unsigned.ipa`，填你的 Apple ID，按 Start。
4. iPhone 上：設定 → 一般 → VPN 與裝置管理 → 信任你的 Apple ID 開發者憑證。
5. 回主畫面開 DATAMOSH，允許相機權限。

### 注意
- 免費 Apple ID 簽名 **7 天過期**，過期 App 打不開，要重新用 Sideloadly 簽一次（資料通常保留）。想免重簽需付費 Apple Developer Program（US$99/年）或 AltStore 自動續簽。
- 免費帳號同時最多側載 3 個 App、每週最多註冊 10 個 App ID。
- Bundle ID 是 `com.beerchatch.datamoshmobile`；Sideloadly 會自動改成你帳號能簽的 ID。
- 本 IPA 未簽署，不能直接安裝，必須經 Sideloadly / AltStore 簽名。
- 更新 App：換掉 `DatamoshMobile/index.html` 後 push，Actions 會重新打包。

## 本機（Mac）編譯（可選）
```sh
brew install xcodegen
xcodegen generate
open DatamoshMobile.xcodeproj
```
