// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation

// MARK: - 英數暫存模式分診結果

/// 英數暫存模式分診的明確回傳語意，避免以 `Bool?` 混淆「放行給客體但留在模式內」與「逾時退出」。
enum SmartEnglishModeOutcome {
  /// 按鍵已由英數暫存模式定案（`true`＝消費、`false`＝放行給客體），**絕不**落入中文模式分診。
  case handled(Bool)
  /// 因閒置逾時退出英數暫存模式；本拍按鍵必須以「中文模式下的新按鍵」續審。
  case exitedByTimeout
}

// MARK: - 智慧中英輸入自動切換（Smart ZH-EN Auto-Switch）

/// 該檔案實作「智慧中英輸入自動切換」：使用者常態停留於唯音的中文模式，
/// 唯音自行辨識「這串按鍵其實是英文」並就地轉為英文輸出，不必切換到 ABC。
///
/// 觸發條件（僅在 `.ofEmpty` / `.ofInputting` 狀態、注音鍵盤語境下生效）：
/// - Tab：無條件把當前輸入鍵序列轉為英文並將 Tab 放行給客體（自動完成）。
/// - Space：輸入鍵序列被判定為「不合理的中文輸入順序」時，轉為英文並附帶半形空格。
/// - 路徑／CLI 旗標前綴：`.` 與 `/` 皆為韻母鍵的排列遇 `./`、`..`、`//`，以及 `-` 為韻母鍵的排列遇 `--` 時立即轉英。
/// - 內建／自訂英文單字：序列（或連同緊鄰前方的大寫開頭字母，如 `Docs`、`Git`）恰好拼成大千內建單字或使用者自訂詞彙時立即轉英。
/// - 連續誤鍵：逐鍵累計的誤鍵數達門檻時立即轉英（不必等待 Space／Tab 斷點）。
///
/// 進入「英數暫存模式」後不離開唯音：
/// - 可列印 ASCII 一律原樣遞交（含大寫與空格），並標記「已續打英文」。
/// - BackSpace 放行給客體刪除；尚未續打英文前連續 3 次則取消模式並還原觸發前的注音組字進度。
/// - Enter / Esc 結束模式；閒置逾時自動回到中文模式；方向鍵／功能鍵／快捷鍵放行、刷新活動時間並維持模式。
extension InputHandlerProtocol {
  // MARK: - 常數

  /// 連續 BackSpace 觸發「取消英數暫存模式」所需的次數。
  public static var smartEnglishBackspaceCancellationCount: Int { 3 }

  // MARK: - 狀態查詢

  /// 當前是否處於英數暫存模式。
  public var isSmartEnglishModeActive: Bool { smartEnglishContext.mode != nil }

  /// 當前輸入鍵序列。
  public var smartEnglishKeyTrail: [String] { smartEnglishContext.keyTrail }

  /// 連續誤鍵次數。
  public var smartEnglishConsecutiveTypingErrors: Int { smartEnglishContext.consecutiveTypingErrorCount }

  /// 觸發自動轉英所需的連續誤鍵次數（偏好設定值夾限於 3...8）。
  public var smartEnglishErrorThreshold: Int {
    Swift.min(8, Swift.max(3, prefs.smartEnglishAutoSwitchErrorThreshold))
  }

  /// 閒置逾時秒數（由偏好設定之毫秒值換算；下限 50 ms 以防設定值失效）。
  public var smartEnglishIdleTimeoutSeconds: Double {
    Swift.max(0.05, Double(prefs.smartEnglishAutoSwitchIdleTimeoutMS) / 1000)
  }

  /// 智慧中英自動切換是否適用於當前語境。
  ///
  /// 嚴格以 `typingMode == .bopomofoKeyblock` 作為核心閘門，自動排除磁帶（`.cassette`）、
  /// 雙拼（`.DualPin`）、拼音（`.pinyinKeyblock`）、狂拼（`.pinyinFuriousTyping`）與狂注
  /// （`.zhuyinFuriousTyping`），並排除中英混打與英數模式。
  public var isSmartEnglishAutoSwitchApplicable: Bool {
    guard prefs.smartEnglishAutoSwitchEnabled, let session else { return false }
    guard currentTypingMethod == .vChewingFactory else { return false }
    guard typingMode == .bopomofoKeyblock else { return false }
    guard !prefs.mixedAlphanumericalEnabled else { return false }
    guard !session.isASCIIMode else { return false }
    return true
  }

  // MARK: - 狀態重設

  /// 清空輸入鍵序列（組字內容被遞交、清空或游標移動時呼叫）並歸零連續誤鍵計次、標點歸屬與大寫開頭前綴。
  public func resetSmartEnglishKeyTrail() {
    smartEnglishContext.clearKeyTrail()
    smartEnglishContext.lastKnownComposerWasNonEmpty = false
    smartEnglishContext.lastKnownAssemblerLength = assembler.length
    smartEnglishContext.consecutiveTypingErrorCount = 0
    smartEnglishContext.analyzedViolationCount = 0
    smartEnglishContext.trailOwnedPunctuations.removeAll()
    smartEnglishContext.leadingCapitalLetters.removeAll()
  }

  /// 重設智慧中英自動切換的所有暫態（含進行中的英數暫存模式）。
  public func resetSmartEnglishAutoSwitchState() {
    smartEnglishContext.mode = nil
    resetSmartEnglishKeyTrail()
  }

  // MARK: - 分診入口

  /// 智慧中英自動切換的分診入口（由 `triageInput(event:)` 於 `.ofEmpty` / `.ofInputting` 狀態呼叫）。
  /// - Parameter input: 輸入按鍵訊號。
  /// - Returns: `nil`：不攔截、續走既有分診；`true`：本拍按鍵已被本功能消費；
  ///   `false`：本拍按鍵放行給客體應用、不再分診。
  public func handleSmartEnglishAutoSwitch(input: some InputSignalProtocol) -> Bool? {
    guard isSmartEnglishAutoSwitchApplicable else { return nil }

    // 英數暫存模式中：由模式專屬分診接管。僅 `.exitedByTimeout` 才會把本拍按鍵交由
    // `handleSmartEnglishChineseModeInput` 當作中文模式下的新按鍵處理；方向鍵、翻頁鍵、
    // Home/End/Delete 等鍵皆以 `.handled(false)` 直接放行，絕不誤落入中文分診。
    if smartEnglishContext.mode != nil {
      switch handleSmartEnglishModeInput(input: input) {
      case let .handled(consumed):
        return consumed
      case .exitedByTimeout:
        return handleSmartEnglishChineseModeInput(input: input)
      }
    }

    return handleSmartEnglishChineseModeInput(input: input)
  }

  /// 中文模式下的鍵入分診（含各種自動轉英觸發判定）。
  /// - Parameter input: 輸入按鍵訊號。
  /// - Returns: `nil`：不攔截、續走既有分診；`true`：本拍按鍵已被本功能消費；
  ///   `false`：本拍按鍵放行給客體應用、不再分診。
  func handleSmartEnglishChineseModeInput(input: some InputSignalProtocol) -> Bool? {
    // 清除上一拍的單拍記錄標記。
    smartEnglishContext.lastRecordedTrailKey = nil

    // 對帳：注拼槽若已在別處被固化／清空，序列、標點歸屬與大寫開頭前綴一併失效。
    reconcileSmartEnglishKeyTrail()

    // 九宮格數字鍵盤不記入注音輸入鍵序列，直接交由後續九宮格流程處理。
    if input.isNumericPadKey { return nil }

    // Tab：無條件把輸入鍵序列轉為英文，並將 Tab 放行給客體（自動完成）。
    if input.isTab, !input.isHoldingAny([.command, .control, .option]) {
      guard !smartEnglishContext.keyTrail.isEmpty else { return nil }
      vCLog("SmartEnglish: Tab trigger; trail=\(smartEnglishContext.trailString)")
      triggerSmartEnglishMode(appendingSpace: false)
      return false
    }

    // Space：輸入鍵序列不合理時轉為英文並附帶半形空格。
    if input.isSpace, !input.isHoldingAny([.command, .control, .option]) {
      let analysis = analyzeSmartEnglishKeyTrail()
      // 序列中連一個注音鍵都沒有時（例如單引號類標點）不視為英文，維持既有標點行為。
      if analysis.containsZhuyinKey, analysis.containsViolation {
        let trailJoined = smartEnglishContext.trailString
        vCLog("SmartEnglish: Space trigger; trail=\(trailJoined)")
        triggerSmartEnglishMode(appendingSpace: true)
        return true
      }
    }

    // BackSpace：尚未輸出英文前的退格＝使用者想打中文、只是打錯鍵。
    // - Option+BackSpace／Shift+BackSpace 會清空整個注拼槽或整個詞段，直接重設序列。
    // - 一般 BackSpace：序列非空則退回最後一鍵；序列已空則同步彈出可能被組字器刪除的
    //   `leadingCapitalLetters` 或 `trailOwnedPunctuations`。
    if input.isBackSpace {
      if input.isHoldingAny([.option, .shift]) {
        resetSmartEnglishKeyTrail()
        return nil
      }
      smartEnglishContext.consecutiveTypingErrorCount = 0
      if !smartEnglishContext.keyTrail.isEmpty {
        smartEnglishContext.popLastTrailKey()
      } else {
        pruneSmartEnglishTailOwnershipOnEmptyTrailBackSpace()
      }
      smartEnglishContext.analyzedViolationCount = analyzeSmartEnglishKeyTrail().violationCount
      return nil
    }

    recordSmartEnglishKeyTrailKey(input: input)

    // 路徑／CLI 旗標前綴（依當前排列之韻母鍵守衛，零配置）：
    // `./`、`..`、`//` 或 `--` 一旦出現在序列開頭即立即轉英。
    if isSmartEnglishObviousPathPrefix {
      let trailJoined = smartEnglishContext.trailString
      vCLog("SmartEnglish: path/CLI prefix trigger; trail=\(trailJoined)")
      triggerSmartEnglishMode(appendingSpace: false)
      return true
    }

    // 內建（大千）或使用者自訂英文單字（含緊鄰前方的大寫開頭字母，如 `Docs`、`Git`）：
    // 命中時不必等待誤鍵門檻或斷點鍵即整段轉英。
    if isSmartEnglishMatchedWord(for: input) {
      let trailJoined = smartEnglishContext.trailString
      vCLog("SmartEnglish: word trigger; leading=\(smartEnglishContext.leadingCapitalLetters) trail=\(trailJoined)")
      triggerSmartEnglishMode(appendingSpace: false)
      return true
    }

    // 連續誤鍵達門檻時自動轉英（適用於「所有輸入鍵都是合理按鍵、但輸入順序不合理」的情形）。
    if accountSmartEnglishTypingErrors() { return true }

    return nil
  }

  /// 輸入鍵序列的開頭兩鍵是否為明顯的路徑（`./`、`..`、`//`）或 CLI 長旗標（`--`）前綴。
  ///
  /// 僅在對應字元於當前排列皆屬韻母鍵時生效（由 `SmartEnglishTrailAnalyzer` 之 O(1) 查表把關），
  /// 避開如倚天傳統排列中 `.`/`/` 為聲母、IBM 排列中 `.`/`/` 為聲調鍵的誤觸風險。
  var isSmartEnglishObviousPathPrefix: Bool {
    let trail = smartEnglishContext.keyTrail
    guard trail.count >= 2 else { return false }
    let first = trail[0]
    let second = trail[1]
    if SmartEnglishTrailAnalyzer.supportsPathPrefix(parser: composer.parser),
       (first == "." || first == "/"),
       (second == "." || second == "/") {
      return true
    }
    if SmartEnglishTrailAnalyzer.supportsCLIFlagPrefix(parser: composer.parser),
       first == "-", second == "-" {
      return true
    }
    return false
  }

  /// 內建英文單字：輸入鍵序列恰好拼成其中之一時立即轉英（清單與收錄原則見 `SmartEnglishBuiltInWords`）。
  static var smartEnglishBuiltInWords: Set<String> { SmartEnglishBuiltInWords.all }

  /// 輸入鍵序列（整段，非僅尾端）是否恰好命中大千內建單字或使用者自訂詞彙。
  var isSmartEnglishBuiltInWord: Bool {
    matchesSmartEnglishWord(smartEnglishContext.trailString)
  }

  /// 更新並回傳使用者自訂自動轉英詞彙的快取集合（原始設定字串未變時零切分、零配置）。
  func currentSmartEnglishCustomWords() -> (words: Set<String>, minLength: Int, maxLength: Int) {
    let raw = prefs.smartEnglishAutoSwitchCustomWords
    if raw != smartEnglishContext.cachedCustomWordsRaw {
      let parsed = SmartEnglishBuiltInWords.parseCustomWords(raw)
      smartEnglishContext.cachedCustomWordsRaw = raw
      smartEnglishContext.cachedCustomWords = parsed
      if parsed.isEmpty {
        smartEnglishContext.cachedCustomWordsMinLength = 0
        smartEnglishContext.cachedCustomWordsMaxLength = 0
      } else {
        var minLen = Int.max
        var maxLen = 0
        for word in parsed {
          let count = word.count
          if count < minLen { minLen = count }
          if count > maxLen { maxLen = count }
        }
        smartEnglishContext.cachedCustomWordsMinLength = minLen
        smartEnglishContext.cachedCustomWordsMaxLength = maxLen
      }
    }
    return (
      smartEnglishContext.cachedCustomWords,
      smartEnglishContext.cachedCustomWordsMinLength,
      smartEnglishContext.cachedCustomWordsMaxLength
    )
  }

  /// 檢查小寫候選詞是否命中大千內建詞表或使用者自訂詞表（帶 O(1) 長度早退）。
  func matchesSmartEnglishWord(_ candidate: String) -> Bool {
    let length = candidate.count
    guard length >= 2 else { return false }
    if composer.parser == .ofDachen,
       length >= SmartEnglishBuiltInWords.minLength,
       length <= SmartEnglishBuiltInWords.maxLength,
       SmartEnglishBuiltInWords.all.contains(candidate) {
      return true
    }
    let custom = currentSmartEnglishCustomWords()
    if !custom.words.isEmpty,
       length >= custom.minLength,
       length <= custom.maxLength,
       custom.words.contains(candidate) {
      return true
    }
    return false
  }

  /// 檢查當前 `trailString`（或連同緊鄰前方之 `leadingCapitalLetters`）是否命中內建或自訂詞表。
  func isSmartEnglishMatchedWord(for input: some InputSignalProtocol) -> Bool {
    let trailStr = smartEnglishContext.trailString
    guard !trailStr.isEmpty else { return false }
    // Shift+大寫字母將由後段 `_letter_X` 併入組字區，此拍不以大寫鍵提早觸發詞表比對
    // （保留純大寫縮寫如 `API` / `ASP` 在組字區內的既有行為）。
    if input.isShiftHeld, input.isUpperCaseASCIILetterKey { return false }
    if matchesSmartEnglishWord(trailStr) { return true }
    let leading = smartEnglishContext.leadingCapitalLetters
    if !leading.isEmpty,
       assembler.cursor == assembler.length,
       committableDisplayText(sansReading: true).hasSuffix(leading) {
      let combined = (leading + trailStr).lowercased()
      if matchesSmartEnglishWord(combined) { return true }
    }
    return false
  }

  /// 逐鍵累計「連續誤鍵」次數；達門檻時直接轉為英文輸出。
  /// - Returns: 是否已因而進入英數暫存模式（是的話呼叫端應消費本拍按鍵）。
  func accountSmartEnglishTypingErrors() -> Bool {
    let analysis = analyzeSmartEnglishKeyTrail()
    let delta = analysis.violationCount - smartEnglishContext.analyzedViolationCount
    if delta > 0 { smartEnglishContext.consecutiveTypingErrorCount += delta }
    smartEnglishContext.analyzedViolationCount = analysis.violationCount
    let threshold = smartEnglishErrorThreshold
    guard smartEnglishContext.consecutiveTypingErrorCount >= threshold,
          !smartEnglishContext.keyTrail.isEmpty else { return false }
    let trailJoined = smartEnglishContext.trailString
    vCLog("SmartEnglish: consecutive typing errors reached \(threshold); trail=\(trailJoined)")
    triggerSmartEnglishMode(appendingSpace: false)
    return true
  }

  /// 分析當前輸入鍵序列是否為合理的中文輸入順序。
  func analyzeSmartEnglishKeyTrail() -> SmartEnglishTrailAnalysis {
    SmartEnglishTrailAnalyzer.analyze(
      keyTrail: smartEnglishContext.keyTrail,
      parser: composer.parser
    )
  }
}

// MARK: - 英數暫存模式

extension InputHandlerProtocol {
  /// 英數暫存模式期間的鍵入分診。
  /// - Parameter input: 輸入按鍵訊號。
  /// - Returns: `.handled(Bool)` 表示由本模式定案（不再走中文分診）；`.exitedByTimeout` 表示已逾時退出。
  func handleSmartEnglishModeInput(input: some InputSignalProtocol) -> SmartEnglishModeOutcome {
    guard let session, var mode = smartEnglishContext.mode else {
      smartEnglishContext.mode = nil
      return .exitedByTimeout
    }
    let now = smartEnglishContext.uptimeProvider()

    /// 刷新單調活動時間（預設同時歸零連續 BackSpace 計數），寫回模式狀態之後回傳給定結果。
    func touchAndReturn(
      _ consumed: Bool,
      resetBackSpaces: Bool = true,
      didCommitEnglish: Bool = false
    )
      -> SmartEnglishModeOutcome {
      mode.lastActivityUptime = now
      if resetBackSpaces { mode.consecutiveBackSpaceCount = 0 }
      if didCommitEnglish { mode.hasCommittedEnglishSinceTrigger = true }
      smartEnglishContext.mode = mode
      return .handled(consumed)
    }

    // 閒置逾時：結束模式，並讓本拍按鍵改以中文流程續審。
    if now - mode.lastActivityUptime >= smartEnglishIdleTimeoutSeconds {
      exitSmartEnglishMode(restoreChineseComposition: false)
      return .exitedByTimeout
    }

    // Enter / Esc：結束本段英數輸入（按鍵放行給客體）。
    if input.isEnter || input.isEsc {
      exitSmartEnglishMode(restoreChineseComposition: false)
      return .handled(false)
    }

    // BackSpace（無 Cmd/Ctrl/Option 修飾）：放行給客體刪除；
    // 僅在「進入英數模式後尚未續打任何英文」時，連續 3 次才取消模式並還原中文組字進度。
    if input.isBackSpace, !input.isHoldingAny([.command, .control, .option]) {
      mode.consecutiveBackSpaceCount += 1
      mode.lastActivityUptime = now
      smartEnglishContext.mode = mode
      if !mode.hasCommittedEnglishSinceTrigger,
         mode.consecutiveBackSpaceCount >= Self.smartEnglishBackspaceCancellationCount {
        vCLog("SmartEnglish: three consecutive backspaces; cancel English mode.")
        exitSmartEnglishMode(restoreChineseComposition: true)
      }
      return .handled(false)
    }

    // Command / Control / Option 組合鍵：一律放行給客體快捷鍵、維持模式。
    if input.isHoldingAny([.command, .control, .option]) {
      return touchAndReturn(false)
    }

    // Tab：放行給客體（自動完成）、維持模式。
    if input.isTab {
      return touchAndReturn(false)
    }

    // 可列印 ASCII（排除導航／功能保留鍵，惟保留 Space）：原樣遞交並標記已續打英文，維持模式。
    if input.charCode.isPrintableASCII, !input.text.isEmpty,
       input.isSpace || (!input.isReservedKey && !input.isFunctionKey) {
      let outcome = touchAndReturn(true, didCommitEnglish: true)
      session.switchState(State.ofCommitting(textToCommit: input.text))
      return outcome
    }

    // 其餘（方向鍵、Home、End、PageUp、PageDown、Delete、功能鍵等）：
    // 刷新活動時間並直接放行給客體，絕不落入中文分診。
    return touchAndReturn(false)
  }

  /// 觸發英數暫存模式：遞交既有中文內容與輸入鍵序列（可附加半形空格），再進入模式。
  /// - Parameter appendingSpace: 是否在遞交的英文內容之後附加一個半形空格。
  func triggerSmartEnglishMode(appendingSpace: Bool) {
    guard let session else { return }
    let rawChineseText = committableDisplayText(sansReading: true)
    let chineseText = sanitizedChinesePrefixForSmartEnglish(
      rawChineseText,
      trail: smartEnglishContext.keyTrail
    )
    let englishText = smartEnglishContext.trailString
    let snapshot = SmartEnglishModeState.ChineseCompositionSnapshot(
      composer: composer,
      keyTrail: smartEnglishContext.keyTrail
    )
    composer.clear()
    calligrapher.removeAll()
    assembler.clear()
    smartEnglishContext.clearKeyTrail()
    smartEnglishContext.lastKnownComposerWasNonEmpty = false
    smartEnglishContext.consecutiveTypingErrorCount = 0
    smartEnglishContext.analyzedViolationCount = 0
    smartEnglishContext.trailOwnedPunctuations.removeAll()
    smartEnglishContext.leadingCapitalLetters.removeAll()
    smartEnglishContext.mode = .init(
      lastActivityUptime: smartEnglishContext.uptimeProvider(),
      consecutiveBackSpaceCount: 0,
      hasCommittedEnglishSinceTrigger: false,
      restoreSnapshot: snapshot
    )
    let textToCommit = chineseText + englishText + (appendingSpace ? " " : "")
    guard !textToCommit.isEmpty else { return }
    vCLog("SmartEnglish: commit \(textToCommit.debugDescription) and enter English mode.")
    session.switchState(State.ofCommitting(textToCommit: textToCommit))
  }

  /// 退出英數暫存模式。
  /// - Parameter restoreChineseComposition: 是否還原觸發前的注音組字進度（供連續 BackSpace 取消使用）。
  public func exitSmartEnglishMode(restoreChineseComposition: Bool) {
    guard let mode = smartEnglishContext.mode else { return }
    smartEnglishContext.mode = nil
    // 組字器已於觸發時清空（且觸發時的標點與大寫字母已隨中文前綴遞交），故歸屬一併失效。
    smartEnglishContext.trailOwnedPunctuations.removeAll()
    smartEnglishContext.leadingCapitalLetters.removeAll()
    vCLog("SmartEnglish: exit English mode; restore=\(restoreChineseComposition).")
    guard restoreChineseComposition, let session else { return }
    composer = mode.restoreSnapshot.composer
    smartEnglishContext.setKeyTrail(mode.restoreSnapshot.keyTrail)
    smartEnglishContext.lastKnownComposerWasNonEmpty = !composer.isEmpty
    smartEnglishContext.lastKnownAssemblerLength = assembler.length
    // 同步重算既有序列的違規基準並歸零連續誤鍵計次，避免還原後下一拍中文鍵立即重觸發轉英。
    smartEnglishContext.consecutiveTypingErrorCount = 0
    smartEnglishContext.analyzedViolationCount = analyzeSmartEnglishKeyTrail().violationCount
    guard !isComposerOrCalligrapherEmpty else { return }
    session.switchState(generateStateOfInputting(guarded: true))
  }

  /// 觸發轉英時，自中文前綴尾端處理「其實出自同一批按鍵」的標點。
  ///
  /// 兩道判定（僅在游標位於組字區尾端 `assembler.cursor >= assembler.length` 時施作）：
  /// 1. 前綴尾端若為 `trailOwnedPunctuations` 的連續串（先前由序列中的按鍵產生、且已自序列移除，
  ///    例如 `:` 於併成全形 `：` 時）→ 整段改以半形保留（不殘留全形）；該半形字元若已由序列
  ///    承擔輸出，則整段剔除（不重複）。
  /// 2. 其餘「半形對應字元仍在輸入鍵序列中」的尾端全形字元 → 自前綴剔除（由序列輸出半形）。
  ///
  /// 註：僅在「該字元確實是序列自身產生」、或「其半形對應字元存在於序列中」時才處理，
  /// 故不影響先前正常輸入的中文標點。
  func sanitizedChinesePrefixForSmartEnglish(_ prefix: String, trail: [String]) -> String {
    guard assembler.cursor >= assembler.length else { return prefix }
    let trailJoined = trail.joined()
    var result = prefix
    // 判定 1：序列自產標點者，自前綴尾端整段取出後改寫為半形（或整段剔除）。
    var trailOwnedRun: [String] = []
    for owned in smartEnglishContext.trailOwnedPunctuations.reversed() {
      guard result.hasSuffix(owned) else { break }
      trailOwnedRun.insert(owned, at: 0)
      result.removeLast(owned.count)
    }
    for owned in trailOwnedRun {
      guard let halfWidthOwned = owned.halfWidthFormIfConvertible else {
        result += owned
        continue
      }
      result += trailJoined.contains(halfWidthOwned) ? "" : halfWidthOwned
    }
    // 判定 2：序列自身已承擔輸出者，自前綴剔除。
    while let lastCharacter = result.last {
      let lastString = String(lastCharacter)
      guard let halfWidthForm = lastString.halfWidthFormIfConvertible,
            trailJoined.contains(halfWidthForm) else { break }
      result.removeLast()
    }
    return result
  }

  /// 記錄「剛被併入組字器的內容其實出自輸入鍵序列」，並將該按鍵自輸入鍵序列移除。
  ///
  /// 凡該鍵的輸出已由組字器承擔（標點併入、或 Shift+字母以 `_letter_` 形式塞進組字區），
  /// 該鍵就不該再留在序列中——否則它既會被當成無效注音鍵而計為誤鍵，又會在轉英時重複輸出。
  /// 實機案例：Shift 鍵入 `API` 得到 `APAPI`（前綴已有 `AP`、序列又湊上 `API`）。
  /// 改以本拍記錄之 `lastRecordedTrailKey` 對帳，即使標點使用別名鍵名也能可靠移除該鍵。
  /// - Parameters:
  ///   - insertedKey: 併入組字器的鍵名（例如 `_punctuation_Standard_<`、`_letter_A`）。
  ///   - displayedCharacter: 該鍵在組字區的顯示字元（例如全形 `，`、半形 `A`）。
  func noteSmartEnglishTrailOwnedInsertion(insertedKey: String, displayedCharacter: String?) {
    guard isSmartEnglishAutoSwitchApplicable else { return }
    guard let recordedKey = smartEnglishContext.lastRecordedTrailKey,
          let lastKey = smartEnglishContext.keyTrail.last,
          lastKey == recordedKey else {
      // 若本次插入並非源自剛記錄的序列鍵（例如九宮格數字鍵併入組字區），仍需中斷大寫開頭詞前綴。
      if !insertedKey.hasPrefix("_letter_") {
        smartEnglishContext.leadingCapitalLetters.removeAll()
      }
      return
    }
    smartEnglishContext.lastRecordedTrailKey = nil

    let isAtTail = assembler.cursor == assembler.length
    let violationsBefore = analyzeSmartEnglishKeyTrail().violationCount
    smartEnglishContext.popLastTrailKey()
    let violationsAfter = analyzeSmartEnglishKeyTrail().violationCount
    // 該按鍵先前若曾貢獻誤鍵，一併自連續誤鍵計次中扣除（其輸出已由組字器承擔）。
    let removedViolations = Swift.max(0, violationsBefore - violationsAfter)
    smartEnglishContext.consecutiveTypingErrorCount = Swift.max(
      0, smartEnglishContext.consecutiveTypingErrorCount - removedViolations
    )
    smartEnglishContext.analyzedViolationCount = violationsAfter

    if insertedKey.hasPrefix("_letter_") {
      // Shift+大寫字母：僅於游標位在組字區尾端、且目前 `keyTrail` 為空時記入 `leadingCapitalLetters`，
      // 供後續接打小寫形成大小寫開頭英文詞（如 `Docs`、`Git`、`The`）時辨識。
      if isAtTail, smartEnglishContext.keyTrail.isEmpty {
        let letter = displayedCharacter ?? String(insertedKey.dropFirst("_letter_".count))
        if !letter.isEmpty {
          smartEnglishContext.leadingCapitalLetters += letter
        }
      } else {
        smartEnglishContext.leadingCapitalLetters.removeAll()
      }
    } else {
      // 非 `_letter_` 標點介入：中斷先前的大寫開頭前綴。
      smartEnglishContext.leadingCapitalLetters.removeAll()
      // 僅於游標位在組字區尾端時記錄「序列自產標點」，供轉英時改寫為半形。
      if isAtTail, let displayedCharacter, !displayedCharacter.isEmpty {
        smartEnglishContext.trailOwnedPunctuations.append(displayedCharacter)
      }
    }
    smartEnglishContext.lastKnownAssemblerLength = assembler.length
    vCLog(
      "SmartEnglish: \(insertedKey) owned by trail; key \(lastKey) removed from trail."
    )
  }

  /// 對帳：注拼槽內容若已在別處被固化／清空，輸入鍵序列即失效，連續誤鍵計次、
  /// 標點歸屬與大寫開頭前綴一併歸零（組字內容成功成文＝確為中文打字）。
  func reconcileSmartEnglishKeyTrail() {
    if composer.isEmpty, smartEnglishContext.lastKnownComposerWasNonEmpty {
      vCLog("SmartEnglish: trail invalidated (composer flushed elsewhere); trail=\(smartEnglishContext.trailString)")
      smartEnglishContext.clearKeyTrail()
      smartEnglishContext.consecutiveTypingErrorCount = 0
      smartEnglishContext.analyzedViolationCount = 0
      // 唯有組字器長度實際變動（代表注拼槽已固化成文寫入組字器）或組字器已空時，
      // 才清除標點歸屬與大寫開頭前綴；若只是 BackSpace 刪空注拼槽（例如 `D` + `o` + BackSpace），
      // 仍保留緊鄰前方的 `leadingCapitalLetters` 與 `trailOwnedPunctuations`。
      if assembler.length != smartEnglishContext.lastKnownAssemblerLength || assembler.isEmpty {
        smartEnglishContext.trailOwnedPunctuations.removeAll()
        smartEnglishContext.leadingCapitalLetters.removeAll()
      }
    }
    smartEnglishContext.lastKnownComposerWasNonEmpty = !composer.isEmpty
    smartEnglishContext.lastKnownAssemblerLength = assembler.length
  }

  /// 當 `keyTrail` 已空卻收到一般 BackSpace（代表即將刪除組字器中的既有字元）時，
  /// 同步自尾端彈出對應的 `leadingCapitalLetters` 或 `trailOwnedPunctuations`。
  private func pruneSmartEnglishTailOwnershipOnEmptyTrailBackSpace() {
    guard !smartEnglishContext.leadingCapitalLetters.isEmpty
      || !smartEnglishContext.trailOwnedPunctuations.isEmpty else { return }
    let displayBeforeDelete = committableDisplayText(sansReading: true)
    if !smartEnglishContext.leadingCapitalLetters.isEmpty,
       displayBeforeDelete.hasSuffix(smartEnglishContext.leadingCapitalLetters) {
      smartEnglishContext.leadingCapitalLetters.removeLast()
      return
    }
    if let lastOwned = smartEnglishContext.trailOwnedPunctuations.last,
       displayBeforeDelete.hasSuffix(lastOwned) {
      smartEnglishContext.trailOwnedPunctuations.removeLast()
      return
    }
    // 若組字區尾端已與記錄脫節，直接清空過期歸屬。
    smartEnglishContext.leadingCapitalLetters.removeAll()
    smartEnglishContext.trailOwnedPunctuations.removeAll()
  }

  /// 記錄輸入鍵序列（僅記錄無 Command/Control/Option 修飾、非九宮格鍵盤的可列印 ASCII 鍵；
  /// BackSpace 則回退一格）。
  ///
  /// 註：空格鍵本身是觸發／斷句鍵、永不計入序列。
  func recordSmartEnglishKeyTrailKey(input: some InputSignalProtocol) {
    if input.isBackSpace {
      smartEnglishContext.popLastTrailKey()
      return
    }
    guard !input.isSpace else { return }
    guard !input.isNumericPadKey else { return }
    guard !input.isHoldingAny([.command, .control, .option]) else { return }
    guard input.charCode.isPrintableASCII, !input.text.isEmpty else { return }
    smartEnglishContext.appendTrailKey(input.text)
  }
}

// MARK: - 內部輔助

private extension String {
  /// 該字串的半形對應形式；若該字串本身即無全形變化（例如漢字），則回傳 `nil`。
  var halfWidthFormIfConvertible: String? {
    let halfWidth = applyingTransformFW2HW(reverse: false)
    guard halfWidth != self, !halfWidth.isEmpty else { return nil }
    return halfWidth
  }
}
