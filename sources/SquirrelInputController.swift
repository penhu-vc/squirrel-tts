//
//  SquirrelInputController.swift
//  Squirrel
//
//  Created by Leo Liu on 5/7/24.
//

import InputMethodKit
import AVFoundation
import AppKit

// MARK: - 智能历史推荐功能

private enum InputSource: String, Codable {
  case typed = "typed"           // 正常輸入提交
  case intent = "intent"         // 輸入意圖（還沒提交但在組句）
  case clipboard = "clipboard"   // 剪貼簿內容
  case deleted = "deleted"       // 用戶刪除的（黑名單，不再推薦）
  case stream = "stream"         // 從文字流中提取的片段
}

// MARK: - 文字流管理器（記錄最近 500 字）

private struct TextStreamManager {
  private let streamFile = NSHomeDirectory() + "/Library/Rime/text_stream.txt"
  private let blacklistFile = NSHomeDirectory() + "/Library/Rime/blacklist.txt"
  private let maxChars = 500

  // 載入文字流
  func load() -> String {
    guard let data = FileManager.default.contents(atPath: streamFile),
          let text = String(data: data, encoding: .utf8) else {
      return ""
    }
    return text
  }

  // 追加文字到流
  func append(_ text: String) -> String {
    var stream = load()
    stream += text
    // 只保留最後 maxChars 個字
    if stream.count > maxChars {
      let startIndex = stream.index(stream.endIndex, offsetBy: -maxChars)
      stream = String(stream[startIndex...])
    }
    // 保存
    try? stream.write(toFile: streamFile, atomically: true, encoding: .utf8)
    return stream
  }

  // 載入黑名單
  func loadBlacklist() -> Set<String> {
    guard let data = FileManager.default.contents(atPath: blacklistFile),
          let text = String(data: data, encoding: .utf8) else {
      return []
    }
    return Set(text.components(separatedBy: "\n").filter { !$0.isEmpty })
  }

  // 加入黑名單
  func addToBlacklist(_ text: String) {
    var blacklist = loadBlacklist()
    blacklist.insert(text)
    let content = blacklist.joined(separator: "\n")
    try? content.write(toFile: blacklistFile, atomically: true, encoding: .utf8)
  }

  // 從黑名單移除（再次正常提交時解除封鎖）
  func removeFromBlacklist(_ text: String) {
    var blacklist = loadBlacklist()
    blacklist.remove(text)
    let content = blacklist.joined(separator: "\n")
    try? content.write(toFile: blacklistFile, atomically: true, encoding: .utf8)
  }

  // 從文字流中提取符合前綴的片段
  func extractPhrases(matching prefix: String, limit: Int) -> [String] {
    let stream = load()
    let blacklist = loadBlacklist()
    guard !stream.isEmpty && !prefix.isEmpty else { return [] }

    var phrases: [String: Int] = [:]  // 片段 -> 出現次數

    // 找出所有符合前綴的位置
    var searchStart = stream.startIndex
    while let range = stream.range(of: prefix, range: searchStart..<stream.endIndex) {
      // 從匹配位置提取不同長度的片段（2-20 字）
      for length in 2...20 {
        let endOffset = stream.distance(from: stream.startIndex, to: range.lowerBound) + length
        guard endOffset <= stream.count else { break }

        let phraseEnd = stream.index(range.lowerBound, offsetBy: length, limitedBy: stream.endIndex) ?? stream.endIndex
        let phrase = String(stream[range.lowerBound..<phraseEnd])

        // 跳過太短的、等於前綴的、在黑名單的
        if phrase.count > prefix.count && !blacklist.contains(phrase) {
          // 遇到標點符號就截斷
          if let punctIndex = phrase.firstIndex(where: { isPunctuation($0) }) {
            let trimmed = String(phrase[..<punctIndex])
            if trimmed.count > prefix.count && !blacklist.contains(trimmed) {
              phrases[trimmed, default: 0] += 1
            }
            break  // 這個長度之後都會包含標點，跳過
          } else {
            phrases[phrase, default: 0] += 1
          }
        }
      }
      searchStart = stream.index(after: range.lowerBound)
    }

    // 按出現次數和長度排序（優先推薦常用的、適中長度的）
    let sorted = phrases.sorted { a, b in
      if a.value != b.value { return a.value > b.value }
      // 優先推薦 4-8 字的片段
      let aScore = a.key.count >= 4 && a.key.count <= 8 ? 1 : 0
      let bScore = b.key.count >= 4 && b.key.count <= 8 ? 1 : 0
      if aScore != bScore { return aScore > bScore }
      return a.key.count < b.key.count
    }

    return Array(sorted.prefix(limit).map { $0.key })
  }

  private func isPunctuation(_ char: Character) -> Bool {
    let punctuations: Set<Character> = ["，", "。", "、", "；", "：", "！", "？", "「", "」", "（", "）",
                                         ",", ".", ";", ":", "!", "?", "(", ")", "\n", "\r", " "]
    return punctuations.contains(char)
  }
}

private struct InputHistoryItem: Codable {
  let text: String
  var timestamp: Date
  let source: InputSource
  var count: Int  // 使用次數

  init(text: String, timestamp: Date = Date(), source: InputSource = .typed, count: Int = 1) {
    self.text = text
    self.timestamp = timestamp
    self.source = source
    self.count = count
  }

  // 根據使用次數計算存續時間
  func maxAge() -> TimeInterval {
    switch count {
    case 1...2:
      return 1 * 24 * 60 * 60      // 1 天
    case 3...9:
      return 7 * 24 * 60 * 60      // 7 天
    case 10...29:
      return 30 * 24 * 60 * 60     // 30 天
    case 30...99:
      return 90 * 24 * 60 * 60     // 90 天
    default:
      return 365 * 24 * 60 * 60    // 100+ 次 → 1 年（近乎永久）
    }
  }

  // 是否過期
  func isExpired() -> Bool {
    return Date().timeIntervalSince(timestamp) > maxAge()
  }
}

private struct InputHistoryManager {
  private let historyFile = NSHomeDirectory() + "/Library/Rime/input_history.json"
  private let maxItems = 500

  func load() -> [InputHistoryItem] {
    guard let data = FileManager.default.contents(atPath: historyFile) else {
      return []
    }
    do {
      let decoder = JSONDecoder()
      decoder.dateDecodingStrategy = .iso8601
      var items = try decoder.decode([InputHistoryItem].self, from: data)
      // 根據每個 item 的使用次數判斷是否過期
      items = items.filter { !$0.isExpired() }
      return items
    } catch {
      return []
    }
  }

  func save(_ item: InputHistoryItem, existing: [InputHistoryItem]) -> [InputHistoryItem] {
    var items = existing
    var newItem = item

    // 找到相同文本的旧记录，累加次數
    if let existingIndex = items.firstIndex(where: { $0.text == item.text }) {
      let existingItem = items[existingIndex]
      // 累加次數（deleted 類型不累加，直接覆蓋）
      if item.source != .deleted {
        newItem = InputHistoryItem(
          text: item.text,
          timestamp: Date(),
          source: item.source,
          count: existingItem.count + 1
        )
      }
      items.remove(at: existingIndex)
    }

    // 添加新记录到最前面
    items.insert(newItem, at: 0)
    // 根據每個 item 的使用次數判斷是否過期
    items = items.filter { !$0.isExpired() }
    // 限制数量
    if items.count > maxItems {
      items = Array(items.prefix(maxItems))
    }
    // 保存到文件
    do {
      let encoder = JSONEncoder()
      encoder.dateEncodingStrategy = .iso8601
      encoder.outputFormatting = .prettyPrinted
      let data = try encoder.encode(items)
      try data.write(to: URL(fileURLWithPath: historyFile))
    } catch {
      // 忽略保存错误
    }
    return items
  }

  /// 從歷史記錄中移除 .deleted 狀態（解除黑名單）
  func removeDeleted(_ text: String, existing: [InputHistoryItem]) -> [InputHistoryItem] {
    var items = existing.filter { !($0.text == text && $0.source == .deleted) }
    // 保存到文件
    do {
      let encoder = JSONEncoder()
      encoder.dateEncodingStrategy = .iso8601
      encoder.outputFormatting = .prettyPrinted
      let data = try encoder.encode(items)
      try data.write(to: URL(fileURLWithPath: historyFile))
    } catch {
      // 忽略保存错误
    }
    return items
  }

  func getRecommendations(prefix: String, history: [InputHistoryItem], limit: Int) -> [(text: String, source: InputSource)] {
    // 先收集黑名單（deleted 狀態的文字）
    let blacklist = Set(history.filter { $0.source == .deleted }.map { $0.text })

    // 统计每个匹配项的出现次数和來源
    var matchCounts: [String: (count: Int, lastTime: Date, source: InputSource)] = [:]

    for item in history {
      // 跳過黑名單和 deleted 類型
      if item.source == .deleted || blacklist.contains(item.text) {
        continue
      }

      // typed 需要使用 2 次以上才推薦（避免誤打的碎片）
      // clipboard 只要 1 次就推薦（用戶複製的通常是有用的）
      if item.source == .typed && item.count < 2 {
        continue
      }

      // 1. 前缀匹配：历史记录以当前输入开头 → 推薦整個
      if item.text.hasPrefix(prefix) && item.text != prefix {
        let key = item.text
        if let existing = matchCounts[key] {
          matchCounts[key] = (existing.count + 1, max(existing.lastTime, item.timestamp), existing.source)
        } else {
          matchCounts[key] = (1, item.timestamp, item.source)
        }
      }

      // 2. 子字串匹配：在歷史記錄中間找到當前輸入 → 推薦從匹配位置到結尾
      // 例如：歷史「今天天氣很好」，輸入「天氣」→ 推薦「天氣很好」
      if let range = item.text.range(of: prefix), range.lowerBound != item.text.startIndex {
        let substring = String(item.text[range.lowerBound...])
        if substring != prefix && substring.count > prefix.count {
          let key = substring
          if let existing = matchCounts[key] {
            matchCounts[key] = (existing.count + 1, max(existing.lastTime, item.timestamp), existing.source)
          } else {
            matchCounts[key] = (1, item.timestamp, item.source)
          }
        }
      }
    }

    // 過濾掉黑名單中的結果
    let filtered = matchCounts.filter { !blacklist.contains($0.key) }

    // 按出现次数和时间排序
    let sorted = filtered.sorted { a, b in
      if a.value.count != b.value.count {
        return a.value.count > b.value.count
      }
      return a.value.lastTime > b.value.lastTime
    }
    return Array(sorted.prefix(limit).map { (text: $0.key, source: $0.value.source) })
  }
}

final class SquirrelInputController: IMKInputController {
  private static let keyRollOver = 50
  private static var unknownAppCnt: UInt = 0

  private weak var client: IMKTextInput?
  private let rimeAPI: RimeApi_stdbool = rime_get_api_stdbool().pointee
  private var preedit: String = ""
  private var selRange: NSRange = .empty
  private var caretPos: Int = 0
  private var lastModifiers: NSEvent.ModifierFlags = .init()
  private var session: RimeSessionId = 0
  private var schemaId: String = ""
  private var inlinePreedit = false
  private var inlineCandidate = false
  // for chord-typing
  private var chordKeyCodes: [UInt32] = .init(repeating: 0, count: SquirrelInputController.keyRollOver)
  private var chordModifiers: [UInt32] = .init(repeating: 0, count: SquirrelInputController.keyRollOver)
  private var chordKeyCount: Int = 0
  private var chordTimer: Timer?
  private var chordDuration: TimeInterval = 0
  private var currentApp: String = ""
  private var lastSpokenKorean: String = ""  // For real-time Korean TTS
  private var audioPlayer: AVAudioPlayer?  // Use AVFoundation for audio playback

  // 智能历史推荐功能
  private var inputHistory: [InputHistoryItem] = []
  private let historyManager = InputHistoryManager()
  private let textStreamManager = TextStreamManager()  // 文字流管理器
  private var lastHistoryLoad: Date = .distantPast
  private var currentRecommendations: [String] = []
  private var visualHighlight: Int = 0  // 視覺高亮位置（包含推薦）
  private var rimeNumCandidates: Int = 0  // 记录 Rime 原始候选数

  // 輸入意圖追蹤
  private var lastRecordedIntent: String = ""  // 上次記錄的意圖，避免重複
  private var lastIntentRecordTime: Date = .distantPast

  // 剪貼簿追蹤
  private var lastClipboardChangeCount: Int = 0
  private var lastClipboardCheck: Date = .distantPast

  // 提交緩存（用於追蹤刪除）
  private var pendingCommit: (text: String, time: Date)?
  private var backspaceCount: Int = 0  // 追蹤連續刪除的字數

  // 片語選單功能
  private var snippetMenuActive = false
  private var snippetMenuLevel = 0  // 0 = 主選單, 1+ = 子選單
  private var snippetMenuPath: [Int] = []  // 記錄選單路徑

  // 片語選單結構
  private struct SnippetItem {
    let label: String
    let content: String?  // nil 表示這是一個子選單
    let children: [SnippetItem]?
  }

  // 片語選單數據（可以從檔案讀取）
  private lazy var snippetMenu: [SnippetItem] = loadSnippets()

  private func loadSnippets() -> [SnippetItem] {
    // 從檔案讀取，如果檔案不存在就用預設值
    let snippetFile = NSHomeDirectory() + "/Library/Rime/snippets.json"
    if let data = FileManager.default.contents(atPath: snippetFile),
       let json = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
      return parseSnippets(json)
    }
    // 預設片語
    return [
      SnippetItem(label: "📧 Email", content: nil, children: [
        SnippetItem(label: "J7e1f0f", content: "J7e1f0f@gmail.com", children: nil),
        SnippetItem(label: "jeffc375", content: "jeffc375@gmail.com", children: nil),
        SnippetItem(label: "jeff_chio", content: "jeff_chio@hotmail.com", children: nil),
        SnippetItem(label: "bunyuni", content: "bunyuni@icloud.com", children: nil),
      ]),
      SnippetItem(label: "📱 電話", content: "0968096302", children: nil),
      SnippetItem(label: "🏠 地址", content: nil, children: [
        SnippetItem(label: "合宜一路", content: "220新北市板橋區合宜一路121號", children: nil),
        SnippetItem(label: "樂群路", content: "220新北市板橋區樂群路38號", children: nil),
      ]),
    ]
  }

  private func parseSnippets(_ json: [[String: Any]]) -> [SnippetItem] {
    return json.compactMap { item -> SnippetItem? in
      guard let label = item["label"] as? String else { return nil }
      let content = item["content"] as? String
      let childrenJson = item["children"] as? [[String: Any]]
      let children = childrenJson.map { parseSnippets($0) }
      return SnippetItem(label: label, content: content, children: children)
    }
  }

  // swiftlint:disable:next cyclomatic_complexity
  override func handle(_ event: NSEvent!, client sender: Any!) -> Bool {
    guard let event = event else { return false }
    let modifiers = event.modifierFlags
    let changes = lastModifiers.symmetricDifference(modifiers)

    // Return true to indicate the the key input was received and dealt with.
    // Key processing will not continue in that case.  In other words the
    // system will not deliver a key down event to the application.
    // Returning false means the original key down will be passed on to the client.
    var handled = false

    if session == 0 || !rimeAPI.find_session(session) {
      createSession()
      if session == 0 {
        return false
      }
    }

    self.client ?= sender as? IMKTextInput
    if let app = client?.bundleIdentifier(), currentApp != app {
      currentApp = app
      updateAppOptions()
    }

    switch event.type {
    case .flagsChanged:
      if lastModifiers == modifiers {
        handled = true
        break
      }
      // print("[DEBUG] FLAGSCHANGED client: \(sender ?? "nil"), modifiers: \(modifiers)")
      var rimeModifiers: UInt32 = SquirrelKeycode.osxModifiersToRime(modifiers: modifiers)
      // For flags-changed event, keyCode is available since macOS 10.15
      // (#715)
      let rimeKeycode: UInt32 = SquirrelKeycode.osxKeycodeToRime(keycode: event.keyCode, keychar: nil, shift: false, caps: false)

      if changes.contains(.capsLock) {
        // NOTE: rime assumes XK_Caps_Lock to be sent before modifier changes,
        // while NSFlagsChanged event has the flag changed already.
        // so it is necessary to revert kLockMask.
        rimeModifiers ^= kLockMask.rawValue
        _ = processKey(rimeKeycode, modifiers: rimeModifiers)
      }

      // Need to process release before modifier down. Because
      // sometimes release event is delayed to next modifier keydown.
      var buffer = [(keycode: UInt32, modifier: UInt32)]()
      for flag in [NSEvent.ModifierFlags.shift, .control, .option, .command] where changes.contains(flag) {
        if modifiers.contains(flag) { // New modifier
          buffer.append((keycode: rimeKeycode, modifier: rimeModifiers))
        } else { // Release
          buffer.insert((keycode: rimeKeycode, modifier: rimeModifiers | kReleaseMask.rawValue), at: 0)
        }
      }
      for (keycode, modifier) in buffer {
        _ = processKey(keycode, modifiers: modifier)
      }

      lastModifiers = modifiers
      rimeUpdate()

    case .keyDown:
      // ignore Command+X hotkeys.
      if modifiers.contains(.command) {
        // 檢測 Cmd+V 貼上，記錄剪貼簿內容
        if event.keyCode == 9 {  // V key
          checkAndRecordClipboard()
        }
        break
      }

      let keyCode = event.keyCode
      var keyChars = event.charactersIgnoringModifiers
      let capitalModifiers = modifiers.isSubset(of: [.shift, .capsLock])
      if let code = keyChars?.first,
         (capitalModifiers && !code.isLetter) || (!capitalModifiers && !code.isASCII) {
        keyChars = event.characters
      }

      // 處理片語選單
      if snippetMenuActive {
        handled = handleSnippetMenu(keyCode: keyCode, keyChars: keyChars)
        if handled { break }
      }

      // 按 z 開啟片語選單（只在沒有輸入時）
      if let char = keyChars?.first, char == "z" && preedit.isEmpty && !modifiers.contains(.shift) {
        openSnippetMenu()
        handled = true
        break
      }

      // 按 Backspace 且沒有在編輯中 → 追蹤刪除字數
      if keyCode == 51 && preedit.isEmpty, let pending = pendingCommit {
        backspaceCount += 1
        // 只有當刪除的字數 >= 詞組長度時，才認為用戶想刪除整個詞
        // （例如：提交「測試」2字，需要按 2 次 Backspace 才會加入黑名單）
        if backspaceCount >= pending.text.count {
          // 記錄為 deleted（黑名單），以後不再推薦
          let item = InputHistoryItem(text: pending.text, source: .deleted)
          inputHistory = historyManager.save(item, existing: inputHistory)
          // 也加入文字流黑名單
          textStreamManager.addToBlacklist(pending.text)
          pendingCommit = nil
          backspaceCount = 0
        }
      } else if keyCode != 51 {
        // 按了其他鍵（不是 Backspace），重置刪除計數
        backspaceCount = 0
      }

      // 有推薦時的特殊按鍵處理
      if !preedit.isEmpty && !currentRecommendations.isEmpty {
        let totalCandidates = currentRecommendations.count + rimeNumCandidates

        // Tab 或 Down 箭頭：往下移動（包含推薦）
        if keyCode == 48 || keyCode == 125 {  // Tab or Down arrow
          visualHighlight = min(visualHighlight + 1, totalCandidates - 1)
          rimeUpdate()
          handled = true
          break
        }

        // Up 箭頭：往上移動
        if keyCode == 126 {  // Up arrow
          visualHighlight = max(visualHighlight - 1, 0)
          rimeUpdate()
          handled = true
          break
        }

        // 空白鍵：選擇當前高亮的項目（Enter 保留原本行為 = 輸入英文）
        if keyCode == 49 {  // Space only
          if visualHighlight < currentRecommendations.count {
            // 選擇推薦詞
            commit(string: currentRecommendations[visualHighlight])
            rimeAPI.clear_composition(session)
          } else {
            // 選擇 Rime 候選詞（不加入黑名單，用戶只是選了其他詞）
            let rimeIndex = visualHighlight - currentRecommendations.count
            if rimeAPI.select_candidate_on_current_page(session, rimeIndex) {
              // Rime 會處理 commit
            }
          }
          visualHighlight = 0
          rimeUpdate()
          handled = true
          break
        }

        // 數字鍵 1-9：直接選擇對應位置
        if let char = keyChars?.first, let digit = Int(String(char)), digit >= 1 && digit <= 9 {
          let index = digit - 1
          if index < currentRecommendations.count {
            // 選擇推薦詞
            commit(string: currentRecommendations[index])
            rimeAPI.clear_composition(session)
            visualHighlight = 0
            rimeUpdate()
            handled = true
            break
          } else if index < totalCandidates {
            // 選擇 Rime 候選詞（不加入黑名單，用戶只是選了其他詞）
            let rimeIndex = index - currentRecommendations.count
            if rimeAPI.select_candidate_on_current_page(session, rimeIndex) {
              visualHighlight = 0
              rimeUpdate()
              handled = true
              break
            }
          }
        }
      }

      // Enter 鍵：用戶選擇輸入英文原文，不應該把推薦加入黑名單
      // （用戶只是想輸入英文，不代表推薦的中文詞是錯的）

      // translate osx keyevents to rime keyevents
      if let char = keyChars?.first {
        let rimeKeycode = SquirrelKeycode.osxKeycodeToRime(keycode: keyCode, keychar: char,
                                                           shift: modifiers.contains(.shift),
                                                           caps: modifiers.contains(.capsLock))
        if rimeKeycode != 0 {
          let rimeModifiers = SquirrelKeycode.osxModifiersToRime(modifiers: modifiers)
          handled = processKey(rimeKeycode, modifiers: rimeModifiers)
          rimeUpdate()
        }
      }

    default:
      break
    }

    return handled
  }

  func selectCandidate(_ index: Int) -> Bool {
    // 检查是否选择了历史推荐
    if index >= rimeNumCandidates {
      let recIndex = index - rimeNumCandidates
      if recIndex < currentRecommendations.count {
        // 直接提交历史推荐
        commit(string: currentRecommendations[recIndex])
        rimeAPI.clear_composition(session)
        return true
      }
    }
    // 原有逻辑
    let success = rimeAPI.select_candidate_on_current_page(session, index)
    if success {
      rimeUpdate()
    }
    return success
  }

  // swiftlint:disable:next identifier_name
  func page(up: Bool) -> Bool {
    var handled = false
    handled = rimeAPI.change_page(session, up)
    if handled {
      rimeUpdate()
    }
    return handled
  }

  func moveCaret(forward: Bool) -> Bool {
    let currentCaretPos = rimeAPI.get_caret_pos(session)
    guard let input = rimeAPI.get_input(session) else { return false }
    if forward {
      if currentCaretPos <= 0 {
        return false
      }
      rimeAPI.set_caret_pos(session, currentCaretPos - 1)
    } else {
      let inputStr = String(cString: input)
      if currentCaretPos >= inputStr.utf8.count {
        return false
      }
      rimeAPI.set_caret_pos(session, currentCaretPos + 1)
    }
    rimeUpdate()
    return true
  }

  override func recognizedEvents(_ sender: Any!) -> Int {
    // print("[DEBUG] recognizedEvents:")
    return Int(NSEvent.EventTypeMask.Element(arrayLiteral: .keyDown, .flagsChanged).rawValue)
  }

  override func activateServer(_ sender: Any!) {
    self.client ?= sender as? IMKTextInput
    // print("[DEBUG] activateServer:")
    var keyboardLayout = NSApp.squirrelAppDelegate.config?.getString("keyboard_layout") ?? ""
    if keyboardLayout == "last" || keyboardLayout == "" {
      keyboardLayout = ""
    } else if keyboardLayout == "default" {
      keyboardLayout = "com.apple.keylayout.ABC"
    } else if !keyboardLayout.hasPrefix("com.apple.keylayout.") {
      keyboardLayout = "com.apple.keylayout.\(keyboardLayout)"
    }
    if keyboardLayout != "" {
      client?.overrideKeyboard(withKeyboardNamed: keyboardLayout)
    }
    preedit = ""

    // 輸入法激活時檢查剪貼簿
    checkClipboardPeriodically()
  }

  override init!(server: IMKServer!, delegate: Any!, client: Any!) {
    self.client = client as? IMKTextInput
    // print("[DEBUG] initWithServer: \(server ?? .init()) delegate: \(delegate ?? "nil") client:\(client ?? "nil")")
    super.init(server: server, delegate: delegate, client: client)
    createSession()
  }

  override func deactivateServer(_ sender: Any!) {
    // print("[DEBUG] deactivateServer: \(sender ?? "nil")")
    hidePalettes()
    commitComposition(sender)

    // 離開輸入法時，把緩存記錄到歷史（用戶沒刪除，表示正確）
    if let pending = pendingCommit {
      let item = InputHistoryItem(text: pending.text, source: .typed)
      inputHistory = historyManager.save(item, existing: inputHistory)
      pendingCommit = nil
    }

    client = nil
  }

  override func hidePalettes() {
    NSApp.squirrelAppDelegate.panel?.hide()
    super.hidePalettes()
  }

  /*!
   @method
   @abstract   Called when a user action was taken that ends an input session.
   Typically triggered by the user selecting a new input method
   or keyboard layout.
   @discussion When this method is called your controller should send the
   current input buffer to the client via a call to
   insertText:replacementRange:.  Additionally, this is the time
   to clean up if that is necessary.
   */
  override func commitComposition(_ sender: Any!) {
    self.client ?= sender as? IMKTextInput
    // print("[DEBUG] commitComposition: \(sender ?? "nil")")
    //  commit raw input
    if session != 0 {
      if let input = rimeAPI.get_input(session) {
        commit(string: String(cString: input))
        rimeAPI.clear_composition(session)
      }
    }
  }

  override func menu() -> NSMenu! {
    let deploy = NSMenuItem(title: NSLocalizedString("Deploy", comment: "Menu item"), action: #selector(deploy), keyEquivalent: "`")
    deploy.target = self
    deploy.keyEquivalentModifierMask = [.control, .option]
    let setting = NSMenuItem(title: NSLocalizedString("Settings...", comment: "Menu item"), action: #selector(openRimeFolder), keyEquivalent: "")
    setting.target = self
    let update = NSMenuItem(title: NSLocalizedString("Check for updates...", comment: "Menu item"), action: #selector(checkForUpdates), keyEquivalent: "")
    update.target = self

    // 切換 Rime 方案（直接列出）
    let switchToQuick5 = NSMenuItem(title: "速成", action: #selector(switchToQuick5), keyEquivalent: "")
    switchToQuick5.target = self
    let switchToBopomofo = NSMenuItem(title: "注音", action: #selector(switchToBopomofo), keyEquivalent: "")
    switchToBopomofo.target = self
    let switchToHangeul = NSMenuItem(title: "韓文", action: #selector(switchToHangeul), keyEquivalent: "")
    switchToHangeul.target = self
    let switchToJapanese = NSMenuItem(title: "日文", action: #selector(switchToJapanese), keyEquivalent: "")
    switchToJapanese.target = self

    let menu = NSMenu()
    menu.addItem(deploy)
    menu.addItem(setting)
    menu.addItem(update)
    menu.addItem(NSMenuItem.separator())
    menu.addItem(switchToQuick5)
    menu.addItem(switchToBopomofo)
    menu.addItem(switchToHangeul)
    menu.addItem(switchToJapanese)

    return menu
  }

  @objc func deploy() {
    NSApp.squirrelAppDelegate.deploy()
  }

  @objc func syncUserData() {
    NSApp.squirrelAppDelegate.syncUserData()
  }

  @objc func openLogFolder() {
    NSApp.squirrelAppDelegate.openLogFolder()
  }

  @objc func openRimeFolder() {
    NSApp.squirrelAppDelegate.openRimeFolder()
  }

  @objc func checkForUpdates() {
    NSApp.squirrelAppDelegate.checkForUpdates()
  }

  @objc func openWiki() {
    NSApp.squirrelAppDelegate.openWiki()
  }

  @objc func switchToQuick5() {
    selectSchema("quick5")
  }

  @objc func switchToBopomofo() {
    selectSchema("bopomofo_tw")
  }

  @objc func switchToHangeul() {
    selectSchema("hangeul2set")
  }

  @objc func switchToJapanese() {
    selectSchema("japanese")
  }

  private func selectSchema(_ schemaId: String) {
    if session == 0 {
      session = rimeAPI.create_session()
    }
    if session != 0 {
      _ = rimeAPI.select_schema(session, schemaId)
      rimeUpdate()
    }
  }

  deinit {
    destroySession()
  }
}

private extension SquirrelInputController {

  func onChordTimer(_: Timer) {
    // chord release triggered by timer
    var processedKeys = false
    if chordKeyCount > 0 && session != 0 {
      // simulate key-ups
      for i in 0..<chordKeyCount {
        let handled = rimeAPI.process_key(session, Int32(chordKeyCodes[i]), Int32(chordModifiers[i] | kReleaseMask.rawValue))
        if handled {
          processedKeys = true
        }
      }
    }
    clearChord()
    if processedKeys {
      rimeUpdate()
    }
  }

  func updateChord(keycode: UInt32, modifiers: UInt32) {
    // print("[DEBUG] update chord: {\(chordKeyCodes)} << \(keycode)")
    for i in 0..<chordKeyCount where chordKeyCodes[i] == keycode {
      return
    }
    if chordKeyCount >= Self.keyRollOver {
      // you are cheating. only one human typist (fingers <= 10) is supported.
      return
    }
    chordKeyCodes[chordKeyCount] = keycode
    chordModifiers[chordKeyCount] = modifiers
    chordKeyCount += 1
    // reset timer
    if let timer = chordTimer, timer.isValid {
      timer.invalidate()
    }
    chordDuration = 0.1
    if let duration = NSApp.squirrelAppDelegate.config?.getDouble("chord_duration"), duration > 0 {
      chordDuration = duration
    }
    chordTimer = Timer.scheduledTimer(withTimeInterval: chordDuration, repeats: false, block: onChordTimer)
  }

  func clearChord() {
    chordKeyCount = 0
    if let timer = chordTimer {
      if timer.isValid {
        timer.invalidate()
      }
      chordTimer = nil
    }
  }

  func createSession() {
    let app = client?.bundleIdentifier() ?? {
      SquirrelInputController.unknownAppCnt &+= 1
      return "UnknownApp\(SquirrelInputController.unknownAppCnt)"
    }()
    print("createSession: \(app)")
    currentApp = app
    session = rimeAPI.create_session()
    schemaId = ""

    if session != 0 {
      updateAppOptions()
    }
  }

  func updateAppOptions() {
    if currentApp == "" {
      return
    }
    if let appOptions = NSApp.squirrelAppDelegate.config?.getAppOptions(currentApp) {
      for (key, value) in appOptions {
        print("set app option: \(key) = \(value)")
        rimeAPI.set_option(session, key, value)
      }
    }
  }

  func destroySession() {
    // print("[DEBUG] destroySession:")
    if session != 0 {
      _ = rimeAPI.destroy_session(session)
      session = 0
    }
    clearChord()
  }

  func processKey(_ rimeKeycode: UInt32, modifiers rimeModifiers: UInt32) -> Bool {
    // TODO add special key event preprocessing here

    // with linear candidate list, arrow keys may behave differently.
    if let panel = NSApp.squirrelAppDelegate.panel {
      if panel.linear != rimeAPI.get_option(session, "_linear") {
        rimeAPI.set_option(session, "_linear", panel.linear)
      }
      // with vertical text, arrow keys may behave differently.
      if panel.vertical != rimeAPI.get_option(session, "_vertical") {
        rimeAPI.set_option(session, "_vertical", panel.vertical)
      }
    }

    let handled = rimeAPI.process_key(session, Int32(rimeKeycode), Int32(rimeModifiers))
    // print("[DEBUG] rime_keycode: \(rimeKeycode), rime_modifiers: \(rimeModifiers), handled = \(handled)")

    // TODO add special key event postprocessing here

    if !handled {
      let isVimBackInCommandMode = rimeKeycode == XK_Escape || ((rimeModifiers & kControlMask.rawValue != 0) && (rimeKeycode == XK_c || rimeKeycode == XK_C || rimeKeycode == XK_bracketleft))
      if isVimBackInCommandMode && rimeAPI.get_option(session, "vim_mode") &&
          !rimeAPI.get_option(session, "ascii_mode") {
        rimeAPI.set_option(session, "ascii_mode", true)
        // print("[DEBUG] turned Chinese mode off in vim-like editor's command mode")
      }
    } else {
      let isChordingKey = switch Int32(rimeKeycode) {
      case XK_space...XK_asciitilde, XK_Control_L, XK_Control_R, XK_Alt_L, XK_Alt_R, XK_Shift_L, XK_Shift_R:
        true
      default:
        false
      }
      if isChordingKey && rimeAPI.get_option(session, "_chord_typing") {
        updateChord(keycode: rimeKeycode, modifiers: rimeModifiers)
      } else if (rimeModifiers & kReleaseMask.rawValue) == 0 {
        // non-chording key pressed
        clearChord()
      }
    }

    return handled
  }

  func rimeConsumeCommittedText() {
    var commitText = RimeCommit.rimeStructInit()
    if rimeAPI.get_commit(session, &commitText) {
      if let text = commitText.text {
        commit(string: String(cString: text))
      }
      _ = rimeAPI.free_commit(&commitText)
    }
  }

  // swiftlint:disable:next cyclomatic_complexity
  func rimeUpdate() {
    // 頻繁檢查剪貼簿（每 5 秒一次）
    checkClipboardPeriodically()

    rimeConsumeCommittedText()

    var status = RimeStatus_stdbool.rimeStructInit()
    if rimeAPI.get_status(session, &status) {
      // enable schema specific ui style
      // swiftlint:disable:next identifier_name
      if let schema_id = status.schema_id, schemaId == "" || schemaId != String(cString: schema_id) {
        schemaId = String(cString: schema_id)
        NSApp.squirrelAppDelegate.loadSettings(for: schemaId)
        // inline preedit
        if let panel = NSApp.squirrelAppDelegate.panel {
          inlinePreedit = (panel.inlinePreedit && !rimeAPI.get_option(session, "no_inline")) || rimeAPI.get_option(session, "inline")
          inlineCandidate = panel.inlineCandidate && !rimeAPI.get_option(session, "no_inline")
          // if not inline, embed soft cursor in preedit string
          rimeAPI.set_option(session, "soft_cursor", !inlinePreedit)
        }
      }
      _ = rimeAPI.free_status(&status)
    }

    var ctx = RimeContext_stdbool.rimeStructInit()
    if rimeAPI.get_context(session, &ctx) {
      // update preedit text
      let preedit = ctx.composition.preedit.map({ String(cString: $0) }) ?? ""

      // Real-time TTS for Korean input - speak every character change
      if schemaId.hasPrefix("hangeul") && !preedit.isEmpty && preedit != lastSpokenKorean {
        // Extract all jamo from preedit (decompose syllables)
        let currentJamo = extractJamo(from: preedit)
        let previousJamo = extractJamo(from: lastSpokenKorean)

        // Find newly added jamo
        if currentJamo.count > previousJamo.count {
          // New jamo was added - speak the last one
          if let newJamo = currentJamo.last {
            speakKorean(text: String(Character(newJamo)))
          }
        } else if currentJamo.count == previousJamo.count && currentJamo != previousJamo {
          // Jamo changed (e.g., replaced) - speak the last one
          if let newJamo = currentJamo.last {
            speakKorean(text: String(Character(newJamo)))
          }
        }
        lastSpokenKorean = preedit
      } else if preedit.isEmpty && schemaId.hasPrefix("hangeul") {
        lastSpokenKorean = ""
      }

      let start = String.Index(preedit.utf8.index(preedit.utf8.startIndex, offsetBy: Int(ctx.composition.sel_start)), within: preedit) ?? preedit.startIndex
      let end = String.Index(preedit.utf8.index(preedit.utf8.startIndex, offsetBy: Int(ctx.composition.sel_end)), within: preedit) ?? preedit.startIndex
      let caretPos = String.Index(preedit.utf8.index(preedit.utf8.startIndex, offsetBy: Int(ctx.composition.cursor_pos)), within: preedit) ?? preedit.startIndex

      if inlineCandidate {
        var candidatePreview = ctx.commit_text_preview.map { String(cString: $0) } ?? ""
        let endOfCandidatePreview = candidatePreview.endIndex
        if inlinePreedit {
          // 左移光標後的情形：
          // preedit:             ^已選某些字[xiang zuo yi dong]|guangbiao$
          // commit_text_preview: ^已選某些字向左移動$
          // candidate_preview:   ^已選某些字[向左移動]|guangbiao$
          // 繼續翻頁至指定更短字詞的情形：
          // preedit:             ^已選某些字[xiang zuo]yidong|guangbiao$
          // commit_text_preview: ^已選某些字向左yidong$
          // candidate_preview:   ^已選某些字[向左]yidong|guangbiao$
          // 光標移至當前段落最左端的情形：
          // preedit:             ^已選某些字|[xiang zuo yi dong guang biao]$
          // commit_text_preview: ^已選某些字向左移動光標$
          // candidate_preview:   ^已選某些字|[向左移動光標]$
          // 討論：
          // preedit 與 commit_text_preview 中“已選某些字”部分一致
          // 因此，選中範圍即正在翻譯的碼段“向左移動”中，兩者的 start 值一致
          // 光標位置的範圍是 start ..= endOfCandidatePreview
          if caretPos >= end && caretPos < preedit.endIndex {
            // 從 preedit 截取光標後未翻譯的編碼“guangbiao”
            candidatePreview += preedit[caretPos...]
          }
        } else {
          // 翻頁至指定更短字詞的情形：
          // preedit:             ^已選某些字[xiang zuo]yidong|guangbiao$
          // commit_text_preview: ^已選某些字向左yidongguangbiao$
          // candidate_preview:   ^已選某些字[向左???]|$
          // 光標移至當前段落最左端，繼續翻頁至指定更短字詞的情形：
          // preedit:             ^已選某些字|[xiang zuo]yidongguangbiao$
          // commit_text_preview: ^已選某些字向左yidongguangbiao$
          // candidate_preview:   ^已選某些字|[向左]???$
          // FIXME: add librime APIs to support preview candidate without remaining code.
        }
        // preedit can contain additional prompt text before start:
        // ^(prompt)[selection]$
        let start = min(start, candidatePreview.endIndex)
        // caret can be either before or after the selected range.
        let caretPos = caretPos <= start ? caretPos : endOfCandidatePreview
        show(preedit: candidatePreview,
             selRange: NSRange(location: start.utf16Offset(in: candidatePreview),
                               length: candidatePreview.utf16.distance(from: start, to: candidatePreview.endIndex)),
             caretPos: caretPos.utf16Offset(in: candidatePreview))
      } else {
        if inlinePreedit {
          show(preedit: preedit, selRange: NSRange(location: start.utf16Offset(in: preedit), length: preedit.utf16.distance(from: start, to: end)), caretPos: caretPos.utf16Offset(in: preedit))
        } else {
          // TRICKY: display a non-empty string to prevent iTerm2 from echoing
          // each character in preedit. note this is a full-shape space U+3000;
          // using half shape characters like "..." will result in an unstable
          // baseline when composing Chinese characters.
          show(preedit: preedit.isEmpty ? "" : "　", selRange: NSRange(location: 0, length: 0), caretPos: 0)
        }
      }

      // update candidates
      let numCandidates = Int(ctx.menu.num_candidates)
      rimeNumCandidates = numCandidates  // 记录 Rime 原始候选数
      var candidates = [String]()
      var comments = [String]()
      for i in 0..<numCandidates {
        let candidate = ctx.menu.candidates[i]
        candidates.append(candidate.text.map { String(cString: $0) } ?? "")
        comments.append(candidate.comment.map { String(cString: $0) } ?? "")
      }
      var labels = [String]()
      // swiftlint:disable identifier_name
      if let select_keys = ctx.menu.select_keys {
        labels = String(cString: select_keys).map { String($0) }
      } else if let select_labels = ctx.select_labels {
        let pageSize = Int(ctx.menu.page_size)
        for i in 0..<pageSize {
          labels.append(select_labels[i].map { String(cString: $0) } ?? "")
        }
      }
      // swiftlint:enable identifier_name
      let page = Int(ctx.menu.page_no)
      let lastPage = ctx.menu.is_last_page

      // 智能历史推荐：每 30 秒重新加载历史
      if Date().timeIntervalSince(lastHistoryLoad) > 30 {
        inputHistory = historyManager.load()
        lastHistoryLoad = Date()
      }

      // 获取当前输入的前缀（commit_text_preview 或组合文本）
      let currentInput = ctx.commit_text_preview.map { String(cString: $0) } ?? ""

      // 匹配推荐（最多 3 个，只在第一页且输入长度 >= 2 时显示）
      // 推薦插入到最前面，用 1234 選取
      currentRecommendations = []

      // 移除英數並分割：「測試123結果」→ ["測試", "結果"]
      func splitByRemovingEnglishAndNumbers(_ text: String) -> [String] {
        var result: [String] = []
        var current = ""
        for scalar in text.unicodeScalars {
          let isEnglishOrNumber = (scalar >= "a" && scalar <= "z") ||
                                   (scalar >= "A" && scalar <= "Z") ||
                                   (scalar >= "0" && scalar <= "9")
          if isEnglishOrNumber {
            // 遇到英數，結束當前片段
            if !current.isEmpty {
              result.append(current)
              current = ""
            }
          } else {
            current.append(Character(scalar))
          }
        }
        if !current.isEmpty {
          result.append(current)
        }
        return result
      }

      // 檢查是否「純」英文或數字
      func isPureEnglishOrNumber(_ text: String) -> Bool {
        text.unicodeScalars.allSatisfy { scalar in
          (scalar >= "a" && scalar <= "z") ||
          (scalar >= "A" && scalar <= "Z") ||
          (scalar >= "0" && scalar <= "9") ||
          scalar == " " || scalar == "_" || scalar == "-" || scalar == "."
        }
      }

      // 檢測重複模式：「ABAB」「ABCABC」這種
      func hasRepeatPattern(_ text: String) -> Bool {
        let len = text.count
        if len < 4 { return false }
        // 檢查是否由重複的子串組成
        for subLen in 2...(len / 2) {
          let sub = String(text.prefix(subLen))
          var repeated = ""
          while repeated.count < len {
            repeated += sub
          }
          if repeated.prefix(len) == text.prefix(len) {
            return true
          }
        }
        return false
      }

      // 最小推薦長度：3 字
      let minRecommendLength = 3

      // 過濾虛詞開頭（這些開頭的詞通常沒有推薦價值）
      let uselessPrefixes: [Character] = ["的", "是", "了", "有", "在", "和", "我", "你", "他", "她", "它", "這", "那", "就", "都", "也", "要", "會", "能", "可"]
      func startsWithUselessPrefix(_ text: String) -> Bool {
        guard let first = text.first else { return false }
        return uselessPrefixes.contains(first)
      }

      if !currentInput.isEmpty && currentInput.count >= 2 && page == 0 {
        var addedTexts: Set<String> = []  // 避免重複
        var tempRecs: [(text: String, icon: String)] = []

        // 載入黑名單用於檢查分割後的片段
        let localBlacklist = textStreamManager.loadBlacklist()

        // 1. 從歷史記錄中獲取推薦（優先顯示）
        let recommendations = historyManager.getRecommendations(
          prefix: currentInput,
          history: inputHistory,
          limit: 4  // 多取一些，因為會被分割過濾
        )
        for rec in recommendations {
          // 根據來源顯示不同標記
          let icon: String
          switch rec.source {
          case .typed:
            icon = "📝"
          case .clipboard:
            icon = "📋"
          case .intent, .deleted, .stream:
            continue
          }
          // 分割英數，找匹配的片段
          let parts = splitByRemovingEnglishAndNumbers(rec.text)
          for part in parts {
            // 檢查黑名單（分割後再檢查一次）
            if localBlacklist.contains(part) { continue }
            // 過濾：長度 >= 3、不是純英數、沒有重複模式、不是虛詞開頭
            if part.hasPrefix(currentInput) && part.count >= minRecommendLength &&
               !isPureEnglishOrNumber(part) && !hasRepeatPattern(part) &&
               !startsWithUselessPrefix(part) {
              if !candidates.contains(part) && !addedTexts.contains(part) {
                tempRecs.append((text: part, icon: icon))
                addedTexts.insert(part)
              }
            }
          }
        }

        // 2. 文字流推薦已關閉（提取的片段質量太差，容易產生碎片）
        // 只使用歷史記錄推薦（📝 用戶實際提交過的完整詞組）

        // 限制最多 3 個推薦，插入到最前面
        let maxRecs = min(3, tempRecs.count)
        for i in (0..<maxRecs).reversed() {
          let rec = tempRecs[i]
          candidates.insert(rec.text, at: 0)
          comments.insert(rec.icon, at: 0)
          currentRecommendations.insert(rec.text, at: 0)
        }
        // 重建標籤：1, 2, 3, 4...（推薦 + Rime 候選一起編號）
        labels = (1...candidates.count).map { String($0) }
      }

      let selRange = NSRange(location: start.utf16Offset(in: preedit), length: preedit.utf16.distance(from: start, to: end))
      // 如果有推薦，用 visualHighlight；否則用 Rime 的 highlight
      let displayHighlight = currentRecommendations.isEmpty ? Int(ctx.menu.highlighted_candidate_index) : visualHighlight
      showPanel(preedit: inlinePreedit ? "" : preedit, selRange: selRange, caretPos: caretPos.utf16Offset(in: preedit),
                candidates: candidates, comments: comments, labels: labels, highlighted: displayHighlight,
                page: page, lastPage: lastPage)
      _ = rimeAPI.free_context(&ctx)
    } else {
      hidePalettes()
    }
  }

  func commit(string: String) {
    guard let client = client else { return }
    // print("[DEBUG] commitString: \(string)")
    client.insertText(string, replacementRange: .empty)
    preedit = ""
    lastSpokenKorean = ""  // Reset for next input
    lastRecordedIntent = ""  // 重置意圖追蹤，開始新句子
    visualHighlight = 0  // 重置視覺高亮
    backspaceCount = 0  // 重置刪除計數
    hidePalettes()
    // Note: Real-time TTS already spoke the syllables, no need to repeat on commit

    // 追加到文字流（記錄最近 500 字）
    _ = textStreamManager.append(string)

    // 緩存機制：先把舊緩存記錄到歷史，再把新提交放入緩存
    if let pending = pendingCommit {
      // 舊緩存正式記錄（用戶沒刪除它，表示是正確的）
      let item = InputHistoryItem(text: pending.text, source: .typed)
      inputHistory = historyManager.save(item, existing: inputHistory)
      // 從兩邊黑名單都移除（如果之前誤刪過，現在解除封鎖）
      textStreamManager.removeFromBlacklist(pending.text)
      inputHistory = historyManager.removeDeleted(pending.text, existing: inputHistory)
    }

    // 新提交放入緩存（等待確認）
    if string.count > 1 {
      pendingCommit = (text: string, time: Date())
    } else {
      pendingCommit = nil
    }
  }

  // MARK: - 輸入意圖追蹤

  private func trackInputIntent(_ preview: String) {
    // 清理常見誤輸入
    var cleaned = preview
    // 移除末尾的數字（常見誤按）
    while let last = cleaned.last, last.isNumber {
      cleaned.removeLast()
    }
    // 移除末尾的標點符號誤輸入
    let trailingPunctuation: Set<Character> = ["，", "。", "、", "；", "：", ",", ".", ";", ":"]
    while let last = cleaned.last, trailingPunctuation.contains(last) {
      cleaned.removeLast()
    }

    // 只記錄有意義的內容（長度 >= 3）
    guard cleaned.count >= 3 else { return }

    // 避免重複記錄相同或相似的意圖
    // 如果新意圖是上次意圖的延續（前綴相同），更新而不是新增
    let now = Date()
    if cleaned.hasPrefix(lastRecordedIntent) || lastRecordedIntent.hasPrefix(cleaned) {
      // 只有長度更長才更新
      if cleaned.count > lastRecordedIntent.count {
        lastRecordedIntent = cleaned
        lastIntentRecordTime = now
        let item = InputHistoryItem(text: cleaned, source: .intent)
        inputHistory = historyManager.save(item, existing: inputHistory)
      }
    } else {
      // 全新的意圖
      lastRecordedIntent = cleaned
      lastIntentRecordTime = now
      let item = InputHistoryItem(text: cleaned, source: .intent)
      inputHistory = historyManager.save(item, existing: inputHistory)
    }
  }

  // MARK: - 推薦黑名單

  /// 把當前顯示的推薦詞全部加入黑名單（用戶沒選它們）
  private func blacklistUnselectedRecommendations() {
    for rec in currentRecommendations {
      // 加入文字流黑名單
      textStreamManager.addToBlacklist(rec)
      // 也加入歷史黑名單（標記為 deleted）
      let item = InputHistoryItem(text: rec, source: .deleted)
      inputHistory = historyManager.save(item, existing: inputHistory)
    }
  }

  // MARK: - 剪貼簿追蹤

  private func checkAndRecordClipboard() {
    let pasteboard = NSPasteboard.general

    // 檢查剪貼簿是否有變化
    guard pasteboard.changeCount != lastClipboardChangeCount else { return }
    lastClipboardChangeCount = pasteboard.changeCount

    // 讀取剪貼簿文字
    guard let clipboardText = pasteboard.string(forType: .string) else { return }

    // 只記錄有意義的內容（長度 2-100，避免太短或太長）
    let trimmed = clipboardText.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.count >= 2 && trimmed.count <= 100 {
      let item = InputHistoryItem(text: trimmed, source: .clipboard)
      inputHistory = historyManager.save(item, existing: inputHistory)
    }
  }

  // 定期檢查剪貼簿（在輸入法激活時）
  private func checkClipboardPeriodically() {
    let now = Date()
    // 每 5 秒最多檢查一次
    guard now.timeIntervalSince(lastClipboardCheck) > 5 else { return }
    lastClipboardCheck = now
    checkAndRecordClipboard()
  }

  // MARK: - 片語選單功能

  private func openSnippetMenu() {
    snippetMenuActive = true
    snippetMenuLevel = 0
    snippetMenuPath = []
    showSnippetMenu()
  }

  private func closeSnippetMenu() {
    snippetMenuActive = false
    snippetMenuLevel = 0
    snippetMenuPath = []
    hidePalettes()
  }

  private func getCurrentSnippetItems() -> [SnippetItem] {
    var items = snippetMenu
    for index in snippetMenuPath {
      if index < items.count, let children = items[index].children {
        items = children
      }
    }
    return items
  }

  private func showSnippetMenu() {
    let items = getCurrentSnippetItems()
    var candidates: [String] = []
    var comments: [String] = []
    var labels: [String] = []

    for (index, item) in items.enumerated() {
      candidates.append(item.label)
      if item.children != nil {
        comments.append("▶")  // 表示有子選單
      } else {
        comments.append("")
      }
      labels.append("\(index + 1)")
    }

    // 顯示選單標題
    let title = snippetMenuPath.isEmpty ? "〔片語選單〕" : "〔片語選單 - 返回請按 Esc〕"

    if let panel = NSApp.squirrelAppDelegate.panel {
      guard let client = client else { return }
      var inputPos = NSRect()
      client.attributes(forCharacterIndex: 0, lineHeightRectangle: &inputPos)
      panel.position = inputPos
      panel.inputController = self
      panel.update(preedit: title, selRange: NSRange(location: 0, length: 0), caretPos: 0,
                   candidates: candidates, comments: comments, labels: labels,
                   highlighted: 0, page: 0, lastPage: true, update: true)
    }
  }

  private func handleSnippetMenu(keyCode: UInt16, keyChars: String?) -> Bool {
    // Esc 鍵 - 返回上層或關閉
    if keyCode == 53 {  // Esc
      if snippetMenuPath.isEmpty {
        closeSnippetMenu()
      } else {
        snippetMenuPath.removeLast()
        showSnippetMenu()
      }
      return true
    }

    // 數字鍵 1-9 選擇
    if let char = keyChars?.first, let num = Int(String(char)), num >= 1 && num <= 9 {
      let items = getCurrentSnippetItems()
      let index = num - 1
      if index < items.count {
        let item = items[index]
        if let children = item.children, !children.isEmpty {
          // 進入子選單
          snippetMenuPath.append(index)
          showSnippetMenu()
        } else if let content = item.content {
          // 輸出內容
          closeSnippetMenu()
          guard let client = client else { return true }
          client.insertText(content, replacementRange: .empty)
        }
      }
      return true
    }

    // 其他按鍵關閉選單
    closeSnippetMenu()
    return false
  }

  func speakKorean(text: String) {
    guard let char = text.first else { return }

    // Get the audio file path based on Unicode code point
    let soundsDir = NSHomeDirectory() + "/squirrel-tts/korean-sounds"
    var filename: String?

    if let scalar = char.unicodeScalars.first {
      let value = scalar.value
      // Map combining jamo to compatibility jamo for audio lookup
      let mappedValue: UInt32
      if value >= 0x1100 && value <= 0x1112 {
        // Initial consonants: map 1100-1112 to 3131-314E
        let consonantMap: [UInt32: UInt32] = [
          0x1100: 0x3131, 0x1101: 0x3132, 0x1102: 0x3134, 0x1103: 0x3137,
          0x1104: 0x3138, 0x1105: 0x3139, 0x1106: 0x3141, 0x1107: 0x3142,
          0x1108: 0x3143, 0x1109: 0x3145, 0x110A: 0x3146, 0x110B: 0x3147,
          0x110C: 0x3148, 0x110D: 0x3149, 0x110E: 0x314A, 0x110F: 0x314B,
          0x1110: 0x314C, 0x1111: 0x314D, 0x1112: 0x314E
        ]
        mappedValue = consonantMap[value] ?? value
      } else if value >= 0x1161 && value <= 0x1175 {
        // Vowels: map 1161-1175 to 314F-3163
        let vowelMap: [UInt32: UInt32] = [
          0x1161: 0x314F, 0x1162: 0x3150, 0x1163: 0x3151, 0x1164: 0x3152,
          0x1165: 0x3153, 0x1166: 0x3154, 0x1167: 0x3155, 0x1168: 0x3156,
          0x1169: 0x3157, 0x116A: 0x3158, 0x116B: 0x3159, 0x116C: 0x315A,
          0x116D: 0x315B, 0x116E: 0x315C, 0x116F: 0x315D, 0x1170: 0x315E,
          0x1171: 0x315F, 0x1172: 0x3160, 0x1173: 0x3161, 0x1174: 0x3162,
          0x1175: 0x3163
        ]
        mappedValue = vowelMap[value] ?? value
      } else if value >= 0x11A8 && value <= 0x11C2 {
        // Final consonants (받침): map 11A8-11C2 to compatibility jamo
        let finalMap: [UInt32: UInt32] = [
          0x11A8: 0x3131, 0x11A9: 0x3132, 0x11AB: 0x3134, 0x11AE: 0x3137,
          0x11AF: 0x3139, 0x11B7: 0x3141, 0x11B8: 0x3142, 0x11BA: 0x3145,
          0x11BB: 0x3146, 0x11BC: 0x3147, 0x11BD: 0x3148, 0x11BE: 0x314A,
          0x11BF: 0x314B, 0x11C0: 0x314C, 0x11C1: 0x314D, 0x11C2: 0x314E
        ]
        mappedValue = finalMap[value] ?? value
      } else {
        mappedValue = value
      }
      filename = String(format: "%X.mp3", mappedValue)
    }

    guard let audioFile = filename else { return }
    let audioPath = soundsDir + "/" + audioFile
    let audioURL = URL(fileURLWithPath: audioPath)

    // Stop any currently playing audio immediately
    audioPlayer?.stop()
    audioPlayer = nil

    // Check if file exists, play it with AVAudioPlayer
    if FileManager.default.fileExists(atPath: audioPath) {
      do {
        audioPlayer = try AVAudioPlayer(contentsOf: audioURL)
        audioPlayer?.prepareToPlay()
        audioPlayer?.play()
      } catch {
        // Fallback to TTS if audio playback fails
        fallbackToTTS(char)
      }
    } else {
      // Fallback to TTS if audio file not found
      fallbackToTTS(char)
    }
  }

  private func fallbackToTTS(_ char: Character) {
    let speakableText = self.jamoToSpeakable(char)
    DispatchQueue.global(qos: .utility).async {
      let task = Process()
      task.launchPath = "/usr/bin/say"
      task.arguments = ["-v", "Yuna", speakableText]
      task.standardOutput = FileHandle.nullDevice
      task.standardError = FileHandle.nullDevice
      do {
        try task.run()
        task.waitUntilExit()
      } catch {}
    }
  }

  // Extract individual jamo from a string (decompose syllables into jamo)
  func extractJamo(from text: String) -> [UnicodeScalar] {
    var result: [UnicodeScalar] = []

    // Iterate over unicode scalars directly, not characters (grapheme clusters)
    // This is important because Rime outputs combining jamo (U+1100-U+11FF)
    // which Swift combines into grapheme clusters
    for scalar in text.unicodeScalars {
      let value = scalar.value

      // Skip spaces
      if value == 0x0020 { continue }

      if value >= 0xAC00 && value <= 0xD7AF {
        // Complete syllable - decompose into jamo
        let syllableIndex = value - 0xAC00
        let initialIndex = syllableIndex / 588
        let medialIndex = (syllableIndex % 588) / 28
        let finalIndex = syllableIndex % 28

        // Initial consonant (초성)
        let initialJamo: [UInt32] = [
          0x1100, 0x1101, 0x1102, 0x1103, 0x1104, 0x1105, 0x1106, 0x1107,
          0x1108, 0x1109, 0x110A, 0x110B, 0x110C, 0x110D, 0x110E, 0x110F,
          0x1110, 0x1111, 0x1112
        ]
        if let initial = Unicode.Scalar(initialJamo[Int(initialIndex)]) {
          result.append(initial)
        }

        // Medial vowel (중성)
        let medialJamo: [UInt32] = [
          0x1161, 0x1162, 0x1163, 0x1164, 0x1165, 0x1166, 0x1167, 0x1168,
          0x1169, 0x116A, 0x116B, 0x116C, 0x116D, 0x116E, 0x116F, 0x1170,
          0x1171, 0x1172, 0x1173, 0x1174, 0x1175
        ]
        if let medial = Unicode.Scalar(medialJamo[Int(medialIndex)]) {
          result.append(medial)
        }

        // Final consonant (종성) - only if present
        if finalIndex > 0 {
          let finalJamo: [UInt32] = [
            0, 0x11A8, 0x11A9, 0x11AA, 0x11AB, 0x11AC, 0x11AD, 0x11AE,
            0x11AF, 0x11B0, 0x11B1, 0x11B2, 0x11B3, 0x11B4, 0x11B5, 0x11B6,
            0x11B7, 0x11B8, 0x11B9, 0x11BA, 0x11BB, 0x11BC, 0x11BD, 0x11BE,
            0x11BF, 0x11C0, 0x11C1, 0x11C2
          ]
          if let final = Unicode.Scalar(finalJamo[Int(finalIndex)]) {
            result.append(final)
          }
        }
      } else if (value >= 0x1100 && value <= 0x11FF) ||
                (value >= 0x3130 && value <= 0x318F) {
        // Already jamo - add directly
        result.append(scalar)
      }
    }

    return result
  }

  func jamoToSpeakable(_ char: Character) -> String {
    // Map Jamo to pronounceable syllables
    let jamoMap: [Character: String] = [
      // Consonants (자음) - use CV syllable form
      "ㄱ": "그", "ㄴ": "느", "ㄷ": "드", "ㄹ": "르", "ㅁ": "므",
      "ㅂ": "브", "ㅅ": "스", "ㅇ": "응", "ㅈ": "즈", "ㅊ": "츠",
      "ㅋ": "크", "ㅌ": "트", "ㅍ": "프", "ㅎ": "흐",
      // Double consonants
      "ㄲ": "끄", "ㄸ": "뜨", "ㅃ": "쁘", "ㅆ": "쓰", "ㅉ": "쯔",
      // Vowels (모음) - use 아 as base
      "ㅏ": "아", "ㅓ": "어", "ㅗ": "오", "ㅜ": "우", "ㅡ": "으", "ㅣ": "이",
      "ㅐ": "애", "ㅔ": "에", "ㅑ": "야", "ㅕ": "여", "ㅛ": "요", "ㅠ": "유",
      "ㅒ": "얘", "ㅖ": "예", "ㅘ": "와", "ㅙ": "왜", "ㅚ": "외",
      "ㅝ": "워", "ㅞ": "웨", "ㅟ": "위", "ㅢ": "의",
      // Combining Jamo (U+1100-U+11FF)
      "\u{1100}": "그", "\u{1102}": "느", "\u{1103}": "드", "\u{1105}": "르", "\u{1106}": "므",
      "\u{1107}": "브", "\u{1109}": "스", "\u{110B}": "응", "\u{110C}": "즈", "\u{110E}": "츠",
      "\u{110F}": "크", "\u{1110}": "트", "\u{1111}": "프", "\u{1112}": "흐",
      "\u{1161}": "아", "\u{1165}": "어", "\u{1169}": "오", "\u{116E}": "우", "\u{1173}": "으", "\u{1175}": "이",
    ]
    return jamoMap[char] ?? String(char)
  }

  func show(preedit: String, selRange: NSRange, caretPos: Int) {
    guard let client = client else { return }
    // print("[DEBUG] showPreeditString: '\(preedit)'")
    if self.preedit == preedit && self.caretPos == caretPos && self.selRange == selRange {
      return
    }

    self.preedit = preedit
    self.caretPos = caretPos
    self.selRange = selRange

    // print("[DEBUG] selRange.location = \(selRange.location), selRange.length = \(selRange.length); caretPos = \(caretPos)")
    let start = selRange.location
    let attrString = NSMutableAttributedString(string: preedit)
    if start > 0 {
      let attrs = mark(forStyle: kTSMHiliteConvertedText, at: NSRange(location: 0, length: start))! as! [NSAttributedString.Key: Any]
      attrString.setAttributes(attrs, range: NSRange(location: 0, length: start))
    }
    let remainingRange = NSRange(location: start, length: preedit.utf16.count - start)
    let attrs = mark(forStyle: kTSMHiliteSelectedRawText, at: remainingRange)! as! [NSAttributedString.Key: Any]
    attrString.setAttributes(attrs, range: remainingRange)
    client.setMarkedText(attrString, selectionRange: NSRange(location: caretPos, length: 0), replacementRange: .empty)
  }

  // swiftlint:disable:next function_parameter_count
  func showPanel(preedit: String, selRange: NSRange, caretPos: Int, candidates: [String], comments: [String], labels: [String], highlighted: Int, page: Int, lastPage: Bool) {
    // print("[DEBUG] showPanelWithPreedit:...:")
    guard let client = client else { return }
    var inputPos = NSRect()
    client.attributes(forCharacterIndex: 0, lineHeightRectangle: &inputPos)
    if let panel = NSApp.squirrelAppDelegate.panel {
      panel.position = inputPos
      panel.inputController = self
      panel.update(preedit: preedit, selRange: selRange, caretPos: caretPos, candidates: candidates, comments: comments, labels: labels,
                   highlighted: highlighted, page: page, lastPage: lastPage, update: true)
    }
  }
}

// Extension to check if a character is Korean
extension Character {
  var isKorean: Bool {
    guard let scalar = unicodeScalars.first else { return false }
    // Korean Hangul range: AC00-D7AF (syllables), 1100-11FF (jamo), 3130-318F (compatibility jamo)
    let value = scalar.value
    return (value >= 0xAC00 && value <= 0xD7AF) ||
           (value >= 0x1100 && value <= 0x11FF) ||
           (value >= 0x3130 && value <= 0x318F)
  }
}
