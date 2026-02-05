# Squirrel-TTS 韓文發音輸入法專案

## 專案簡介

這是基於 **Rime 鼠鬚管 (Squirrel)** 修改的 macOS 輸入法，加入了**韓文按鍵發音功能**。
當使用者輸入韓文字母時，會即時播放該字母的發音。

## 專案位置

```
~/projects/squirrel-tts/
```

## 核心功能

### 韓文發音
- 輸入韓文字母（子音、母音、終聲）時自動播放對應發音
- 使用 **AVFoundation (AVAudioPlayer)** 播放 MP3 音檔（原本用 afplay，已改進）
- 自動分解完整音節（如 "가"）為個別字母（ㄱ + ㅏ）
- 只播放新輸入的字母，不重複播放
- 如果音檔不存在，fallback 到 macOS TTS (Yuna 語音)

### 智能推薦系統（2025-02-05 新增）
- 🔥 **文字流**：記錄最近 500 字，智能提取片段推薦
- 📝 **歷史記錄**：記錄提交過的詞組，使用越多次保留越久
- 📋 **剪貼簿**：複製的內容也會記錄並推薦
- 🚫 **智能黑名單**：刪除的錯字不再推薦，但再打一次可解除

## 目錄結構

```
~/squirrel-tts/
├── sources/                      # Swift 源碼
│   ├── SquirrelInputController.swift  # 主要輸入控制器（含發音邏輯）
│   ├── SquirrelApplicationDelegate.swift
│   ├── SquirrelPanel.swift
│   ├── SquirrelView.swift
│   └── ...
├── korean-sounds/                # 韓文發音音檔 (40個)
│   ├── 3131.mp3                  # ㄱ (giyeok)
│   ├── 3132.mp3                  # ㄲ (ssanggiyeok)
│   ├── ...
│   ├── 3163.mp3                  # ㅣ (i)
│   ├── backup/                   # 原始音檔備份
│   └── backup2/                  # 第二次備份 (90 Day Korean 之前)
├── build/                        # 編譯產出
│   └── Build/Products/Release/Squirrel.app
├── Makefile                      # 編譯腳本
├── rebuild-install.sh            # 快速重編譯安裝腳本
└── Squirrel.xcodeproj            # Xcode 專案
```

## 技術架構

### 音訊播放 (AVFoundation)

使用 `AVAudioPlayer` 取代原本的 `Process + afplay`：

```swift
import AVFoundation

private var audioPlayer: AVAudioPlayer?

func speakKorean(text: String) {
    // 1. 停止上一個音檔
    audioPlayer?.stop()
    audioPlayer = nil

    // 2. 播放新音檔
    audioPlayer = try AVAudioPlayer(contentsOf: audioURL)
    audioPlayer?.play()
}
```

**為什麼改用 AVFoundation？**
- 原本用 `Process` 執行 `afplay` 有 race condition 問題
- 快速打字時會導致音檔播放錯誤（總是播第一個音）
- AVAudioPlayer 是同步的，可以立即停止上一個音檔

### 字母分解 (Jamo Extraction)

函數 `extractJamo(from:)` 可以把完整音節分解成個別字母：

```swift
extractJamo(from: "가")  // → [ᄀ, ᅡ] (初聲 + 中聲)
extractJamo(from: "간")  // → [ᄀ, ᅡ, ᆫ] (初聲 + 中聲 + 終聲)
```

**Unicode 範圍：**
- 完整音節：U+AC00 - U+D7AF（如 "가", "나", "다"）
- Combining Jamo：U+1100 - U+11FF（組合用）
- Compatibility Jamo：U+3130 - U+318F（顯示用，音檔命名用這個）

### 發音觸發邏輯

位置：`sources/SquirrelInputController.swift` 的 `rimeUpdate()` 函數

```swift
if schemaId.hasPrefix("hangeul") && !preedit.isEmpty && preedit != lastSpokenKorean {
    let currentJamo = extractJamo(from: preedit)
    let previousJamo = extractJamo(from: lastSpokenKorean)

    if currentJamo.count > previousJamo.count {
        // 新增了字母 → 播放最後一個
        speakKorean(text: String(currentJamo.last!))
    }
    lastSpokenKorean = preedit
}
```

## 音檔命名規則

音檔使用 **Unicode Hangul Compatibility Jamo** 編碼命名：

### 子音 자음 (19個)
| 字母 | 檔名 | 羅馬拼音 |
|------|------|----------|
| ㄱ | 3131.mp3 | giyeok |
| ㄲ | 3132.mp3 | ssanggiyeok |
| ㄴ | 3134.mp3 | nieun |
| ㄷ | 3137.mp3 | digeut |
| ㄸ | 3138.mp3 | ssangdigeut |
| ㄹ | 3139.mp3 | rieul |
| ㅁ | 3141.mp3 | mieum |
| ㅂ | 3142.mp3 | bieup |
| ㅃ | 3143.mp3 | ssangbieup |
| ㅅ | 3145.mp3 | siot |
| ㅆ | 3146.mp3 | ssangsiot |
| ㅇ | 3147.mp3 | ieung |
| ㅈ | 3148.mp3 | jieut |
| ㅉ | 3149.mp3 | ssangjieut |
| ㅊ | 314A.mp3 | chieut |
| ㅋ | 314B.mp3 | kieuk |
| ㅌ | 314C.mp3 | tieut |
| ㅍ | 314D.mp3 | pieup |
| ㅎ | 314E.mp3 | hieut |

### 母音 모음 (21個)
| 字母 | 檔名 | 羅馬拼音 |
|------|------|----------|
| ㅏ | 314F.mp3 | a |
| ㅐ | 3150.mp3 | ae |
| ㅑ | 3151.mp3 | ya |
| ㅒ | 3152.mp3 | yae |
| ㅓ | 3153.mp3 | eo |
| ㅔ | 3154.mp3 | e |
| ㅕ | 3155.mp3 | yeo |
| ㅖ | 3156.mp3 | ye |
| ㅗ | 3157.mp3 | o |
| ㅘ | 3158.mp3 | wa |
| ㅙ | 3159.mp3 | wae |
| ㅚ | 315A.mp3 | oe |
| ㅛ | 315B.mp3 | yo |
| ㅜ | 315C.mp3 | u |
| ㅝ | 315D.mp3 | wo |
| ㅞ | 315E.mp3 | we |
| ㅟ | 315F.mp3 | wi |
| ㅠ | 3160.mp3 | yu |
| ㅡ | 3161.mp3 | eu |
| ㅢ | 3162.mp3 | ui |
| ㅣ | 3163.mp3 | i |

### Unicode 映射

程式內部會自動轉換：

```
Combining Jamo (輸入時) → Compatibility Jamo (音檔名)
U+1100 (ᄀ) → U+3131 (ㄱ) → 3131.mp3
U+1161 (ᅡ) → U+314F (ㅏ) → 314F.mp3
U+11A8 (ᆨ 終聲) → U+3131 (ㄱ) → 3131.mp3
```

## 編譯與安裝

### 新電腦安裝步驟

1. **Clone 專案**
   ```bash
   cd ~/projects
   git clone <repo-url> squirrel-tts
   cd squirrel-tts
   ```

2. **安裝依賴（首次）**
   ```bash
   make deps
   ```

3. **編譯**
   ```bash
   xcodebuild -scheme Squirrel -configuration Release build
   ```

4. **安裝**
   ```bash
   sudo cp -R ~/Library/Developer/Xcode/DerivedData/Squirrel-*/Build/Products/Release/Squirrel.app /Library/Input\ Methods/
   ```

5. **重新載入輸入法**
   ```bash
   /Library/Input\ Methods/Squirrel.app/Contents/MacOS/Squirrel --reload
   ```

6. **複製 Rime 配置**（可選，如果要同步設定）
   ```bash
   cp -R ~/Library/Rime ~/Library/Rime.backup  # 備份原有配置
   # 從備份還原你的 Rime 配置到 ~/Library/Rime/
   ```

### 快速重編譯安裝（一行指令）

```bash
cd ~/projects/squirrel-tts && xcodebuild -scheme Squirrel -configuration Release build && sudo cp -R ~/Library/Developer/Xcode/DerivedData/Squirrel-*/Build/Products/Release/Squirrel.app /Library/Input\ Methods/ && /Library/Input\ Methods/Squirrel.app/Contents/MacOS/Squirrel --reload
```

### 注意事項
- 安裝後如果有問題，需要**登出再登入**
- macOS 會快取輸入法資源，重新登入才會重新載入
- 如果 `--reload` 顯示 `killed` 是正常的（舊進程被終止）
- 編譯產出在 `~/Library/Developer/Xcode/DerivedData/Squirrel-*/Build/Products/Release/`

## 更換音檔

1. 準備新的 MP3 音檔
2. 按照 Unicode 編碼重新命名（見上方表格）
3. 複製到 `~/squirrel-tts/korean-sounds/`
4. 重新編譯安裝
5. 登出再登入

## 音檔來源

目前使用的音檔來自 **90 Day Korean**：
```
https://90daykoreanaudiobytes.s3-us-west-1.amazonaws.com/audio-{name}.mp3
```

例如：
- `audio-giyeok.mp3` → 重命名為 `3131.mp3`
- `audio-a.mp3` → 重命名為 `314F.mp3`

備份音檔在 `korean-sounds/backup/` 和 `korean-sounds/backup2/`

## Rime 配置

Rime 使用者配置位於：
```
~/Library/Rime/
```

主要使用 `hangeul2set` 韓文輸入方案（두벌식 標準鍵盤）。

## 重要函數位置

| 函數 | 位置 | 功能 |
|------|------|------|
| `speakKorean()` | SquirrelInputController.swift | 播放韓文發音 |
| `extractJamo()` | SquirrelInputController.swift | 分解音節為字母 |
| `fallbackToTTS()` | SquirrelInputController.swift | TTS 備援 |
| `jamoToSpeakable()` | SquirrelInputController.swift | 字母轉可發音文字 |
| `rimeUpdate()` | SquirrelInputController.swift | 輸入更新處理 |

## 已知問題與解決方案

| 問題 | 原因 | 解決方案 |
|------|------|----------|
| 安裝後沒聲音 | macOS 快取 | 登出再登入 |
| 總是播同一個音 | 原 afplay 有 race condition | 已改用 AVFoundation |
| 打完整音節沒發音 | 需要分解音節 | 已加入 extractJamo() |
| 組合音節時播放錯誤音 | Swift grapheme cluster 問題 | extractJamo 改用 unicodeScalars |

## 自訂選單項目

選單定義在 `sources/SquirrelInputController.swift` 的 `menu()` 函數。

目前選單項目：
- 重新部署
- 用戶設定
- 檢查新版本...
- ──────────
- 速成（切換到 quick5）
- 注音（切換到 bopomofo_tw）
- 韓文（切換到 hangeul2set）
- 日文（切換到 japanese）

### 新增/修改方案切換

在 `menu()` 函數中新增選單項目，然後加入對應的 `@objc func`：

```swift
// 在 menu() 中
let switchToXXX = NSMenuItem(title: "方案名稱", action: #selector(switchToXXX), keyEquivalent: "")
switchToXXX.target = self
menu.addItem(switchToXXX)

// 新增方法
@objc func switchToXXX() {
  selectSchema("schema_id")  // schema_id 對應 .schema.yaml 檔名
}
```

## 更新歷史

- **2025-01-30**: 初始建立，加入韓文發音功能（使用 afplay）
- **2025-01-31**:
  - 從 90 Day Korean 下載新音檔（40個），替換原有音檔
  - 發現 afplay 有 race condition 問題
  - 改用 AVFoundation (AVAudioPlayer) 播放音檔
  - 新增 extractJamo() 函數分解完整音節
  - 新增終聲（받침）支援
  - **重要修復**：發現 Swift 會將 combining jamo (U+1100-11FF) 組合成 grapheme cluster，
    導致遍歷時 `for char in text` 只能取得組合後的字符。修復方式是改用
    `for scalar in text.unicodeScalars` 直接遍歷 unicode scalars。
    這解決了「組合音節時總是播放第一個字母的音」的問題。
- **2025-02-01**:
  - 自訂選單：移除「日誌」「在線文檔」「同步用戶資料」
  - 新增方案快速切換：速成、注音、韓文、日文
  - 使用 `rimeAPI.select_schema()` 切換方案
- **2025-02-05**:
  - **新增智能推薦系統**
  - 歷史記錄：記錄提交過的詞組，支援剪貼簿內容
  - 智能存續時間：使用次數越多，保留越久（1次=1天, 100次=1年）
  - 智能黑名單：刪除的錯字不再推薦，但再打一次可解除
  - 推薦顯示在候選詞最前面，方便選取
  - **推薦規則優化**：
    - 關閉文字流推薦（🔥）- 提取的片段質量太差
    - 只保留歷史記錄（📝）和剪貼簿（📋）推薦
    - 📝 打字提交需要 ≥ 2 次才推薦（避免誤打）
    - 📋 剪貼簿只要 1 次就推薦
    - 最小長度 3 字
    - 過濾虛詞開頭（的是了有在和我你他她它這那就都也要會能可）
    - 過濾重複模式（ABAB 這種）
    - Backspace 需刪除整個詞才加入黑名單（不是按一下就觸發）

---

## 智能推薦系統

### 檔案位置
| 檔案 | 說明 |
|------|------|
| `~/Library/Rime/input_history.json` | 歷史記錄（詞組 + 使用次數） |
| `~/Library/Rime/blacklist.txt` | 黑名單（刪除的錯字） |
| `~/Library/Rime/text_stream.txt` | 文字流（已停用） |

### 推薦來源
| 圖示 | 來源 | 次數要求 | 狀態 |
|------|------|----------|------|
| 📝 | typed | ≥ 2 次 | ✅ 啟用 |
| 📋 | clipboard | ≥ 1 次 | ✅ 啟用 |
| 🔥 | stream | - | ❌ 已關閉 |

### 過濾條件
| 條件 | 說明 |
|------|------|
| 長度 ≥ 3 字 | 太短的不推薦 |
| 不是純英數 | 純英文/數字不推薦 |
| 無重複模式 | 「ABAB」這種不推薦 |
| 非虛詞開頭 | 「的是了有在和我你他...」開頭不推薦 |
| 不在黑名單 | 被刪除過的不推薦 |

### 智能存續時間
| 使用次數 | 存續時間 |
|---------|---------|
| 1-2 次 | 1 天 |
| 3-9 次 | 7 天 |
| 10-29 次 | 30 天 |
| 30-99 次 | 90 天 |
| 100+ 次 | 1 年 |

### 黑名單機制
```
打「側試」→ 連續按 Backspace 刪除整個詞 → 加入黑名單 🚫
            ↓
之後輸入「側」不會推薦「側試」
            ↓
再打一次「側試」→ 正常提交 → 從兩邊黑名單都移除 ✅
            ↓
以後又會推薦了
```

**注意**：按一下 Backspace 不會觸發黑名單，需要刪除的字數 ≥ 詞組長度

---

💡 **下次對話提示**：跟 Claude 說「讀一下 ~/projects/squirrel-tts/PROJECT-NOTE.md」就能快速了解這個專案！
