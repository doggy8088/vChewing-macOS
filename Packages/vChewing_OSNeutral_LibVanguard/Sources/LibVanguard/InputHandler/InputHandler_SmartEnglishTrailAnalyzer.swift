// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation

// MARK: - 智慧中英輸入自動切換（Smart ZH-EN Auto-Switch）

/// 英數暫存模式的執行期狀態。
public struct SmartEnglishModeState {
  /// 觸發當下的中文組字進度快照，供「連續 BackSpace 取消」時還原。
  public struct ChineseCompositionSnapshot {
    /// 觸發當下的注拼槽內容。
    public var composer: Tekkon.Composer
    /// 觸發當下的輸入鍵序列。
    public var keyTrail: [String]
  }

  /// 最近一次鍵入活動時間（單調時鐘 `ProcessInfo.processInfo.systemUptime`，閒置判定基準）。
  public var lastActivityUptime: TimeInterval
  /// 連續 BackSpace 計數（鍵入其它按鍵時歸零）。
  public var consecutiveBackSpaceCount: Int
  /// 進入英數暫存模式之後，是否已續打並遞交過任何可列印 ASCII 字元。
  /// 一旦為 `true`，連按 3 次 BackSpace 僅視為刪除已續打的英文，不再取消模式並還原觸發前的注音組字進度。
  public var hasCommittedEnglishSinceTrigger: Bool = false
  /// 觸發前的中文組字進度快照。
  public var restoreSnapshot: ChineseCompositionSnapshot
}

/// 智慧中英自動切換的執行期上下文。
public struct SmartEnglishTypingContext {
  /// 自上次組字內容被固化／遞交之後、使用者依序敲下的原始鍵。
  public var keyTrail: [String] = []
  /// `keyTrail` 的拼接字串快取（同步維護，避免每鍵重複 `keyTrail.joined()`）。
  public var trailString: String = ""
  /// 本拍剛剛追加進 `keyTrail` 的鍵（供標點／`_letter_` 併入組字器時可靠對帳移除）。
  public var lastRecordedTrailKey: String?
  /// 緊鄰 `keyTrail` 前方、透過 Shift+字母（`_letter_X`）塞入組字區的大寫前綴（例如 `Docs` 的 `"D"`）。
  /// 供大小寫開頭英文詞辨識；於固化、重置、標點介入、游標移動或退格刪過頭時清空。
  public var leadingCapitalLetters: String = ""
  /// 上次分診時，注拼槽內是否有內容（用來偵測注拼槽被別處清空的時機）。
  public var lastKnownComposerWasNonEmpty: Bool = false
  /// 上次對帳時組字器已承載的鍵數（用以區分「注拼槽成功固化成文進組字器」與「BackSpace 清空注拼槽」）。
  public var lastKnownAssemblerLength: Int = 0
  /// 連續誤鍵計次：序列中每次新增「不合理的中文輸入順序」違規即累計；
  /// 按 BackSpace 或成功成文（組字內容被固化／遞交）時歸零。
  public var consecutiveTypingErrorCount: Int = 0
  /// 上次分析當前序列所得的違規總數（用來計算逐鍵增量）。
  public var analyzedViolationCount: Int = 0
  /// 最近數個「由輸入鍵序列中的按鍵所產生、且已併入組字器」的標點（依輸入順序，記錄組字區的顯示字元）。
  /// 用以在該鍵已自輸入鍵序列移除時，仍能判定該標點其實出自同一批按鍵（轉英時改以半形輸出）。
  public var trailOwnedPunctuations: [String] = []
  /// 英數暫存模式的執行期狀態；`nil` 表示目前不在該模式內。
  public var mode: SmartEnglishModeState?
  /// 單調時鐘提供者（預設採 `ProcessInfo.processInfo.systemUptime`；單元測試可注入決定性時鐘）。
  public var uptimeProvider: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }

  /// 自訂詞彙解析快取（原始偏好字串未變時零切分、零配置）。
  internal var cachedCustomWordsRaw: String = ""
  internal var cachedCustomWords: Set<String> = []
  internal var cachedCustomWordsMinLength: Int = 0
  internal var cachedCustomWordsMaxLength: Int = 0

  /// 追加一鍵至 `keyTrail` 並同步更新 `trailString` 與 `lastRecordedTrailKey`。
  mutating func appendTrailKey(_ key: String) {
    keyTrail.append(key)
    trailString += key
    lastRecordedTrailKey = key
  }

  /// 彈出 `keyTrail` 最後一鍵並同步維護 `trailString`。
  @discardableResult
  mutating func popLastTrailKey() -> String? {
    guard let removed = keyTrail.popLast() else { return nil }
    trailString.removeLast(removed.count)
    return removed
  }

  /// 整批設定 `keyTrail` 並同步重建 `trailString`。
  mutating func setKeyTrail(_ newTrail: [String]) {
    keyTrail = newTrail
    trailString = newTrail.joined()
    lastRecordedTrailKey = nil
  }

  /// 清空 `keyTrail`、`trailString` 與 `lastRecordedTrailKey`。
  mutating func clearKeyTrail() {
    keyTrail.removeAll()
    trailString.removeAll()
    lastRecordedTrailKey = nil
  }
}

/// 輸入鍵序列的中文合理性分析結果。
public struct SmartEnglishTrailAnalysis {
  /// 序列中是否至少有一個當前注音排列可吃的注音鍵。
  public var containsZhuyinKey: Bool = false
  /// 序列中「違規」的累計次數（每個觸發違規的按鍵各計一次）。
  public var violationCount: Int = 0
  /// 序列是否出現「不合理的中文輸入順序」。
  public var containsViolation: Bool { violationCount > 0 }
}

// MARK: - 輸入鍵序列的中文合理性分析

/// 以注音語法模擬輸入鍵序列，判斷其是否為「合理的中文輸入順序」。
///
/// 判定為不合理的情形（任一成立即算）：
/// 1. 無效鍵：該鍵不是當前注音排列可吃的鍵。
/// 2. 破壞性覆寫：聲母槽已被佔用時又鍵入聲母（`cd` ＝ `ㄏ` 尚未成音節就被 `ㄎ` 覆寫）。
/// 3. 順序倒錯：新鍵的槽位次序早於目前音節已填的最後一個槽位（`ls` ＝ 先韻母 `ㄠ` 再聲母 `ㄋ`）。
/// 4. 無解音節：尚未收束的音節（聲介韻）既非合法國語音節、亦非任何合法音節的前綴（`vi` ＝ `ㄒㄛ`）。
///
/// 註一：介母與韻母的同槽覆寫（例如打錯韻母後直接改按正確韻母）屬常見的中文修正行為，
/// 刻意不視為違規，以免誤判。
/// 註二：聲調鍵視為一個音節的收束點；其後的鍵開始新音節。
/// 註三：靜態排列以 128 格 ASCII 查表快取＋`Tekkon.SyllableIndex` 達成每鍵 O(1) 零配置分析；
/// 動態排列以單一 per-syllable `Tekkon.Composer` 追蹤前後四槽變化，正確區分狀態相依韻母、
/// 聲母齶化與大千26 雙擊切換鍵。
enum SmartEnglishTrailAnalyzer {
  // MARK: Internal

  static func analyze(
    keyTrail: [String],
    parser: Tekkon.MandarinParser
  )
    -> SmartEnglishTrailAnalysis {
    guard !keyTrail.isEmpty else { return SmartEnglishTrailAnalysis() }
    if parser.isDynamic {
      return analyzeDynamic(keyTrail: keyTrail, parser: parser)
    }
    if parser.isPinyin {
      return analyzeDynamic(keyTrail: keyTrail, parser: parser)
    }
    return analyzeStatic(keyTrail: keyTrail, parser: parser)
  }

  /// 該靜態注音排列中 `.` 與 `/` 是否皆為韻母鍵（例如大千、精業、偽精業），供 `./`、`..`、`//` 路徑前綴守衛使用。
  static func supportsPathPrefix(parser: Tekkon.MandarinParser) -> Bool {
    guard !parser.isDynamic, !parser.isPinyin else { return false }
    let table = staticTable(for: parser)
    return table[0x2E].slot == .vowel && table[0x2F].slot == .vowel
  }

  /// 該靜態注音排列中 `-` 是否為韻母鍵（例如大千、倚天、神通、偽精業），供 `--` CLI 旗標前綴守衛使用。
  static func supportsCLIFlagPrefix(parser: Tekkon.MandarinParser) -> Bool {
    guard !parser.isDynamic, !parser.isPinyin else { return false }
    let table = staticTable(for: parser)
    return table[0x2D].slot == .vowel
  }

  // MARK: Private

  private enum SlotKind: UInt8, Sendable {
    case invalid = 0
    case consonant = 1
    case semivowel = 2
    case vowel = 3
    case intonation = 4
  }

  private struct StaticKeyEntry: Sendable {
    let slot: SlotKind
    let phonabet: String
  }

  nonisolated private static let staticTableLock = NSLock()
  // 全域可變共享狀態：採 `NSLock` ＋ `nonisolated(unsafe)` 同步（零 Swift Concurrency 依賴，
  // 維持 Swift 5.10 / macOS 10.9 相容性）。
  nonisolated(unsafe) private static var staticTableCache: [Tekkon.MandarinParser: [StaticKeyEntry]] = [:]

  nonisolated private static func staticTable(for parser: Tekkon.MandarinParser) -> [StaticKeyEntry] {
    staticTableLock.lock()
    if let cached = staticTableCache[parser] {
      staticTableLock.unlock()
      return cached
    }
    staticTableLock.unlock()

    var table = [StaticKeyEntry](repeating: .init(slot: .invalid, phonabet: ""), count: 128)
    var probe = Tekkon.Composer("", arrange: parser)
    for code in 0 ..< 128 {
      guard let scalar = Unicode.Scalar(code) else { continue }
      probe.clear()
      _ = probe.receiveKey(fromScalar: scalar)
      guard !probe.isEmpty else { continue }
      if !probe.intonation.isEmpty {
        table[code] = .init(slot: .intonation, phonabet: probe.intonation.value)
      } else if !probe.vowel.isEmpty {
        table[code] = .init(slot: .vowel, phonabet: probe.vowel.value)
      } else if !probe.semivowel.isEmpty {
        table[code] = .init(slot: .semivowel, phonabet: probe.semivowel.value)
      } else if !probe.consonant.isEmpty {
        table[code] = .init(slot: .consonant, phonabet: probe.consonant.value)
      }
    }

    staticTableLock.lock()
    if let existing = staticTableCache[parser] {
      staticTableLock.unlock()
      return existing
    }
    staticTableCache[parser] = table
    staticTableLock.unlock()
    return table
  }

  /// 靜態注音排列（大千、倚天傳統、IBM、神通、精業、偽精業）的 O(1) 查表熱路徑。
  private static func analyzeStatic(
    keyTrail: [String],
    parser: Tekkon.MandarinParser
  )
    -> SmartEnglishTrailAnalysis {
    var result = SmartEnglishTrailAnalysis()
    let table = staticTable(for: parser)
    let syllableIndex = Tekkon.SyllableIndex.shared(parser: parser)
    var consonant = ""
    var semivowel = ""
    var vowel = ""
    var highestFilledSlot = 0 // 聲＝1、介＝2、韻＝3、調＝4。

    @inline(__always)
    func isStemSane() -> Bool {
      guard !consonant.isEmpty || !semivowel.isEmpty || !vowel.isEmpty else { return true }
      return syllableIndex.isPrefix(consonant + semivowel + vowel)
    }

    @inline(__always)
    func flushSyllable() {
      if !isStemSane() { result.violationCount += 1 }
      consonant = ""
      semivowel = ""
      vowel = ""
      highestFilledSlot = 0
    }

    for key in keyTrail {
      var scalarIter = key.unicodeScalars.makeIterator()
      guard let firstScalar = scalarIter.next(), scalarIter.next() == nil,
            firstScalar.value < 128 else {
        result.violationCount += 1
        continue
      }
      let entry = table[Int(firstScalar.value)]
      switch entry.slot {
      case .invalid:
        result.violationCount += 1
      case .intonation:
        result.containsZhuyinKey = true
        // 聲調鍵＝音節收束；重複的聲調（例如連按兩次 `3`）屬既有的聲調覆寫語義，不計為誤鍵。
        flushSyllable()
      case .vowel:
        result.containsZhuyinKey = true
        if vowel == entry.phonabet {
          // 同一韻母鍵連按＝槽位內容不變的死鍵（例如 URL 的 `//` ＝ ㄥㄥ），計為誤鍵。
          result.violationCount += 1
        }
        vowel = entry.phonabet
        highestFilledSlot = max(highestFilledSlot, 3)
      case .semivowel:
        result.containsZhuyinKey = true
        if highestFilledSlot > 2 { result.violationCount += 1 }
        if semivowel == entry.phonabet { result.violationCount += 1 }
        semivowel = entry.phonabet
        highestFilledSlot = max(highestFilledSlot, 2)
      case .consonant:
        result.containsZhuyinKey = true
        if highestFilledSlot >= 1 { result.violationCount += 1 }
        consonant = entry.phonabet
        highestFilledSlot = max(highestFilledSlot, 1)
      }
    }
    // 收尾：序列最後仍未收束的音節。
    if !isStemSane() { result.violationCount += 1 }
    return result
  }

  /// 動態注音排列（大千26、倚天26、許氏、星光、劉氏）的單注拼槽模擬路徑。
  ///
  /// 維護單一 per-syllable `Tekkon.Composer`（僅於聲調鍵收束音節時 `clear()`），
  /// 逐鍵比對 `receiveKey` 前後的聲、介、韻、調四槽變化，藉此正確解析狀態相依韻母、
  /// 動態聲調鍵、引擎內部齶化補正（例如許氏／倚天26 `ㄕ`＋`ㄧ` → `ㄒㄧ`）以及
  /// 大千26 雙擊切換鍵（`qq`、`ww`、`tt`、`uu`、`uuu`、`mm`、`nn` 等）。
  private static func analyzeDynamic(
    keyTrail: [String],
    parser: Tekkon.MandarinParser
  )
    -> SmartEnglishTrailAnalysis {
    var result = SmartEnglishTrailAnalysis()
    let syllableIndex = Tekkon.SyllableIndex.shared(parser: parser)
    var composer = Tekkon.Composer("", arrange: parser)
    var highestFilledSlot = 0
    var lastKey = ""
    var didToggleSameKeyConsonant = false

    @inline(__always)
    func isStemSane() -> Bool {
      let c = composer.consonant.value
      let sv = composer.semivowel.value
      let v = composer.vowel.value
      guard !c.isEmpty || !sv.isEmpty || !v.isEmpty else { return true }
      return syllableIndex.isPrefix(c + sv + v)
    }

    @inline(__always)
    func flushSyllable() {
      if !isStemSane() { result.violationCount += 1 }
      composer.clear()
      highestFilledSlot = 0
      lastKey = ""
      didToggleSameKeyConsonant = false
    }

    for key in keyTrail {
      var scalarIter = key.unicodeScalars.makeIterator()
      guard let scalar = scalarIter.next(), scalarIter.next() == nil,
            composer.inputValidityCheck(charStr: key) else {
        result.violationCount += 1
        lastKey = ""
        didToggleSameKeyConsonant = false
        continue
      }
      result.containsZhuyinKey = true
      let prevC = composer.consonant.value
      let prevSV = composer.semivowel.value
      let prevV = composer.vowel.value
      let prevT = composer.intonation.value

      _ = composer.receiveKey(fromScalar: scalar)

      let newC = composer.consonant.value
      let newSV = composer.semivowel.value
      let newV = composer.vowel.value
      let newT = composer.intonation.value

      let cChanged = newC != prevC
      let svChanged = newSV != prevSV
      let vChanged = newV != prevV
      let tChanged = newT != prevT

      // 1. 聲調收束：含動態聲調鍵（如許氏 d/f/s/j、倚天26 d/f/j/k、大千26 e/r/d/y）
      //    與連帶的 `fixValue`（例如許氏 `m`＋`f` → `ㄢˇ`）。
      if !newT.isEmpty {
        flushSyllable()
        continue
      }

      // 2. 四槽皆無任何變化：同鍵死鍵重擊（例如 `bb`、`aa`），計為違規。
      if !cChanged && !svChanged && !vChanged && !tChanged {
        result.violationCount += 1
        lastKey = key
        didToggleSameKeyConsonant = false
        continue
      }

      // 3. 槽位全部被清空（例如大千26 連按四次 `u` 清空 `ㄧㄚ`），計為違規。
      if newC.isEmpty && newSV.isEmpty && newV.isEmpty {
        result.violationCount += 1
        highestFilledSlot = 0
        lastKey = key
        didToggleSameKeyConsonant = false
        continue
      }

      // 4. 韻母槽寫入（含動態狀態相依韻母、大千26 `ii`/`ll`/`oo`/`pp`/`uu`/`nn` 雙擊切換，
      //    以及伴隨 `commonFix` 的聲母補正）。
      if vChanged, !newV.isEmpty {
        highestFilledSlot = max(highestFilledSlot, 3)
        lastKey = key
        didToggleSameKeyConsonant = false
        continue
      }

      // 5. 介母槽寫入（含伴隨 `commonFix` 的聲母齶化，如 `ㄓ`＋`ㄧ` → `ㄐㄧ`；
      //    大千26 同鍵 `uuu`／`mm` 切換不視為順序倒錯）。
      if svChanged, !newSV.isEmpty {
        let isDachen26SameKeyToggle = parser == .ofDachen26 && key == lastKey
        if highestFilledSlot > 2, !isDachen26SameKeyToggle {
          result.violationCount += 1
        }
        if isDachen26SameKeyToggle, newV.isEmpty {
          highestFilledSlot = 2
        } else {
          highestFilledSlot = max(highestFilledSlot, 2)
        }
        lastKey = key
        didToggleSameKeyConsonant = false
        continue
      }

      // 6. 僅聲母槽變更：若已有任何槽位被填入，除了大千26 合法的同鍵雙擊切換（`qq`/`ww`/`tt`）外，
      //    皆屬聲母覆寫或順序倒錯違規。
      if cChanged, !newC.isEmpty {
        let isDachen26SameKeyConsonantToggle = parser == .ofDachen26
          && highestFilledSlot == 1
          && key == lastKey
          && !didToggleSameKeyConsonant
        if highestFilledSlot >= 1, !isDachen26SameKeyConsonantToggle {
          result.violationCount += 1
          didToggleSameKeyConsonant = false
        } else if isDachen26SameKeyConsonantToggle {
          didToggleSameKeyConsonant = true
        } else {
          didToggleSameKeyConsonant = false
        }
        highestFilledSlot = max(highestFilledSlot, 1)
        lastKey = key
        continue
      }

      // 7. 其餘無法歸類的淨清空變化：保守計一次違規。
      result.violationCount += 1
      lastKey = key
      didToggleSameKeyConsonant = false
    }

    // 收尾：序列最後仍未收束的音節。
    if !isStemSane() { result.violationCount += 1 }
    return result
  }
}
