// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import LexiconAssembly
@testable import LibVanguard
import Shared
import Tekkon
import Testing

// MARK: - 智慧中英輸入自動切換（Smart ZH-EN Auto-Switch）相關測試

extension LibVanguardTestsRoot.InputHandlerTests {
  // MARK: - 工具函式

  /// 分診單一按鍵（僅 keyDown，InputHandler 不處理 keyUp）。
  /// - Returns: `triageInput` 的回傳值：true 表示按鍵已被輸入法攔截。
  @discardableResult
  func triageKey(
    _ chars: String,
    keyCode: UInt16? = nil,
    flags: KBEvent.ModifierFlags = []
  )
    -> Bool {
    guard let testHandler else { return false }
    let data = KBEvent.KeyEventData(flags: flags, chars: chars, keyCode: keyCode)
    return testHandler.triageInput(event: data.asEvent)
  }

  /// 清除測試之間可能殘留的智慧中英自動切換狀態與遞交紀錄。
  func resetSmartEnglishTestState() {
    testHandler?.resetSmartEnglishAutoSwitchState()
    testSession?.switchState(.ofAbortion())
    testSession?.recentCommissions.removeAll()
  }

  // MARK: - 序列合理性分析

  @Test
  func test_SES001_TrailAnalysisViolations() throws {
    let parser = Tekkon.MandarinParser.ofDachen
    // `cd` → ㄏ 被 ㄎ 覆寫：破壞性覆寫。
    #expect(SmartEnglishTrailAnalyzer.analyze(keyTrail: ["c", "d"], parser: parser).containsViolation)
    // `ls` → 先韻母 ㄠ 再聲母 ㄋ：順序倒錯。
    #expect(SmartEnglishTrailAnalyzer.analyze(keyTrail: ["l", "s"], parser: parser).containsViolation)
    // `vi` → ㄒㄛ 不是合法音節、亦非任何合法音節的前綴。
    #expect(SmartEnglishTrailAnalyzer.analyze(keyTrail: ["v", "i"], parser: parser).containsViolation)
    // 合理的中文輸入順序不應被判定為違規。
    #expect(!SmartEnglishTrailAnalyzer.analyze(keyTrail: ["s", "u", "3"], parser: parser).containsViolation)
    #expect(!SmartEnglishTrailAnalyzer.analyze(keyTrail: ["c", "l"], parser: parser).containsViolation)
    #expect(!SmartEnglishTrailAnalyzer.analyze(keyTrail: ["s"], parser: parser).containsViolation)
    // 純標點不具任何注音鍵。
    let punctuationOnly = SmartEnglishTrailAnalyzer.analyze(keyTrail: ["'"], parser: parser)
    #expect(!punctuationOnly.containsZhuyinKey)
  }

  // MARK: - Space 觸發

  @Test
  func test_SES002_CDSpaceTriggersEnglish() throws {
    resetSmartEnglishTestState()
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    triageKey("c")
    triageKey("d")
    #expect(!testHandler.isSmartEnglishModeActive)
    let consumed = triageKey(" ")
    #expect(consumed)
    #expect(testHandler.isSmartEnglishModeActive)
    #expect(testSession.recentCommissions.last == "cd ")
    #expect(testHandler.composer.isEmpty)
  }

  @Test
  func test_SES003_LSSpaceTriggersEnglish() throws {
    resetSmartEnglishTestState()
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    triageKey("l")
    triageKey("s")
    #expect(triageKey(" "))
    #expect(testHandler.isSmartEnglishModeActive)
    #expect(testSession.recentCommissions.last == "ls ")
  }

  @Test
  func test_SES004_VISpaceTriggersEnglish() throws {
    resetSmartEnglishTestState()
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    triageKey("v")
    triageKey("i")
    #expect(triageKey(" "))
    #expect(testHandler.isSmartEnglishModeActive)
    #expect(testSession.recentCommissions.last == "vi ")
  }

  @Test
  func test_SES005_PlausibleChineseSequenceIsUnaffected() throws {
    resetSmartEnglishTestState()
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    // `cl` ＝ ㄏㄠ：合理的中文輸入前綴，不應轉為英文。
    triageKey("c")
    triageKey("l")
    #expect(!testHandler.smartEnglishKeyTrail.isEmpty)
    _ = triageKey(" ")
    #expect(!testHandler.isSmartEnglishModeActive)
    #expect(!testSession.recentCommissions.contains("cl "))
  }

  @Test
  func test_SES006_CompletedChineseSyllableIsUnaffected() throws {
    resetSmartEnglishTestState()
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    typeSentence("su3")
    // 完整音節既已固化，序列在下一次分診時即失效（不得把注音鍵誤轉為英文）。
    _ = triageKey(" ")
    #expect(testHandler.smartEnglishKeyTrail.isEmpty)
    #expect(!testHandler.isSmartEnglishModeActive)
    #expect(!testSession.recentCommissions.contains { $0.contains("su3") })
  }

  // MARK: - Tab 觸發

  @Test
  func test_SES007_TabConvertsTrailAndPassesTabThrough() throws {
    resetSmartEnglishTestState()
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    triageKey("g")
    triageKey("i")
    triageKey("t")
    let consumed = triageKey(
      KBEvent.SpecialKey.tab.unicodeScalar.description,
      keyCode: KeyCode.kTab.rawValue
    )
    // Tab 必須放行給客體（自動完成），故 triageInput 應回報 false。
    #expect(!consumed)
    #expect(testHandler.isSmartEnglishModeActive)
    #expect(testSession.recentCommissions.contains("git"))
  }

  // MARK: - 英數暫存模式的鍵入

  @Test
  func test_SES008_EnglishModeKeepsTypingAndFinishesWithEnter() throws {
    resetSmartEnglishTestState()
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    typeSentence("cd ")
    #expect(testHandler.isSmartEnglishModeActive)
    #expect(triageKey("."))
    #expect(triageKey("."))
    #expect(triageKey("/"))
    #expect(testSession.recentCommissions.suffix(3) == [".", ".", "/"])
    let enterConsumed = triageKey(
      KBEvent.SpecialKey.carriageReturn.unicodeScalar.description,
      keyCode: KeyCode.kLineFeed.rawValue
    )
    #expect(!enterConsumed)
    #expect(!testHandler.isSmartEnglishModeActive)
    // 離開英數暫存模式之後，注音輸入照常運作。
    #expect(triageKey("c"))
    #expect(testHandler.composer.consonant.value == "ㄏ")
  }

  @Test
  func test_SES009_EnglishModeConsumesSpace() throws {
    resetSmartEnglishTestState()
    guard let testHandler else {
      Issue.record("Test handler or session is nil.")
      return
    }
    typeSentence("ls ")
    #expect(testHandler.isSmartEnglishModeActive)
    #expect(testHandler.assembler.isEmpty)
  }

  // MARK: - 閒置逾時

  @Test
  func test_SES010_IdleTimeoutReturnsToChineseMode() throws {
    resetSmartEnglishTestState()
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    typeSentence("cd ")
    #expect(testHandler.isSmartEnglishModeActive)
    let countBefore = testSession.recentCommissions.count
    // 模擬閒置逾時（使用單調時鐘，無需真實等待）。
    testHandler.smartEnglishContext.mode?.lastActivityUptime -= 10
    #expect(triageKey("c"))
    #expect(!testHandler.isSmartEnglishModeActive)
    // 本拍按鍵改以中文流程處理：不得再遞交任何英文字元。
    #expect(testSession.recentCommissions.count == countBefore)
    #expect(testHandler.composer.consonant.value == "ㄏ")
  }

  // MARK: - BackSpace 行為

  @Test
  func test_SES011_SingleBackspaceKeepsEnglishMode() throws {
    resetSmartEnglishTestState()
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    typeSentence("cd ")
    #expect(testHandler.isSmartEnglishModeActive)
    let countBefore = testSession.recentCommissions.count
    let consumed = triageKey(
      KBEvent.SpecialKey.backspace.unicodeScalar.description,
      keyCode: KeyCode.kBackSpace.rawValue
    )
    #expect(!consumed)
    #expect(testHandler.isSmartEnglishModeActive)
    #expect(testHandler.smartEnglishContext.mode?.consecutiveBackSpaceCount == 1)
    #expect(testSession.recentCommissions.count == countBefore)
  }

  @Test
  func test_SES012_ThreeBackspacesCancelEnglishModeAndRestoreComposition() throws {
    resetSmartEnglishTestState()
    guard let testHandler else {
      Issue.record("Test handler or session is nil.")
      return
    }
    typeSentence("ls ")
    #expect(testHandler.isSmartEnglishModeActive)
    let backspace = KBEvent.SpecialKey.backspace.unicodeScalar.description
    for _ in 0 ..< 2 {
      triageKey(backspace, keyCode: KeyCode.kBackSpace.rawValue)
    }
    #expect(testHandler.isSmartEnglishModeActive)
    triageKey(backspace, keyCode: KeyCode.kBackSpace.rawValue)
    #expect(!testHandler.isSmartEnglishModeActive)
    // 還原觸發前的注音組字進度：ㄋㄠ。
    #expect(testHandler.composer.consonant.value == "ㄋ")
    #expect(testHandler.composer.vowel.value == "ㄠ")
    #expect(testHandler.smartEnglishKeyTrail == ["l", "s"])
  }

  // MARK: - 偏好設定與邊界

  @Test
  func test_SES013_DisabledPreferenceKeepsLegacyBehavior() throws {
    resetSmartEnglishTestState()
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let originalValue = testHandler.prefs.smartEnglishAutoSwitchEnabled
    testHandler.prefs.smartEnglishAutoSwitchEnabled = false
    defer { testHandler.prefs.smartEnglishAutoSwitchEnabled = originalValue }
    triageKey("c")
    triageKey("d")
    _ = triageKey(" ")
    #expect(!testHandler.isSmartEnglishModeActive)
    #expect(!testSession.recentCommissions.contains("cd "))
  }

  @Test
  func test_SES054_ZhuyinFuriousKeepsItsOwnTypingPipeline() throws {
    resetSmartEnglishTestState()
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let saved = (
      pinyin: testHandler.prefs.furiousTypingEnabled4Pinyin,
      zhuyin: testHandler.prefs.furiousTypingEnabled4Zhuyin
    )
    defer {
      testHandler.prefs.furiousTypingEnabled4Pinyin = saved.pinyin
      testHandler.prefs.furiousTypingEnabled4Zhuyin = saved.zhuyin
      testSession.resetInputHandler(forceComposerCleanup: true)
    }
    testHandler.prefs.furiousTypingEnabled4Pinyin = true
    testHandler.prefs.furiousTypingEnabled4Zhuyin = true
    #expect(testHandler.typingMode == .zhuyinFuriousTyping)

    triageKey(".")
    triageKey("/")
    #expect(!testHandler.isSmartEnglishModeActive)
    #expect(testHandler.smartEnglishKeyTrail.isEmpty)
    #expect(!testSession.recentCommissions.contains("./"))

    // 關閉注音狂打後恢復智慧轉英；拼音狂打開關不影響注音鍵盤。
    testHandler.prefs.furiousTypingEnabled4Zhuyin = false
    testSession.resetInputHandler(forceComposerCleanup: true)
    resetSmartEnglishTestState()
    triageKey(".")
    triageKey("/")
    #expect(testHandler.isSmartEnglishModeActive)
    #expect(testSession.recentCommissions.last == "./")
  }

  @Test
  func test_SES014_PunctuationOnlyTrailIsNotConverted() throws {
    resetSmartEnglishTestState()
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    triageKey("'")
    _ = triageKey(" ")
    #expect(!testHandler.isSmartEnglishModeActive)
    #expect(!testSession.recentCommissions.contains { $0.contains("'") })
  }

  @Test
  func test_SES015_TabWithoutTrailKeepsLegacyBehavior() throws {
    resetSmartEnglishTestState()
    guard let testHandler else {
      Issue.record("Test handler or session is nil.")
      return
    }
    typeSentence("su3")
    _ = triageKey(
      KBEvent.SpecialKey.tab.unicodeScalar.description,
      keyCode: KeyCode.kTab.rawValue
    )
    #expect(!testHandler.isSmartEnglishModeActive)
    // 序列已隨固化失效，Tab 不得把已固化的注音鍵轉為英文。
    #expect(testHandler.smartEnglishKeyTrail.isEmpty)
  }

  @Test
  func test_SES016_ChinesePrefixIsCommittedBeforeEnglish() throws {
    resetSmartEnglishTestState()
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    typeSentence("su3")
    let chinesePrefix = testHandler.assembler.assembledSentence.values.joined()
    triageKey("c")
    triageKey("d")
    #expect(triageKey(" "))
    // 先鍵入的中文內容必須排在英文內容之前。
    #expect(testSession.recentCommissions.last == chinesePrefix + "cd ")
  }

  @Test
  func test_SES017_ModifierCombosPassThroughInEnglishMode() throws {
    resetSmartEnglishTestState()
    guard let testHandler else {
      Issue.record("Test handler or session is nil.")
      return
    }
    typeSentence("cd ")
    #expect(testHandler.isSmartEnglishModeActive)
    // Cmd / Control 組合鍵一律放行給客體快捷鍵、且不結束英數暫存模式。
    #expect(!triageKey("c", flags: [.command]))
    #expect(!triageKey("c", flags: [.control]))
    #expect(testHandler.isSmartEnglishModeActive)
  }

  @Test
  func test_SES018_IdleTimeoutPreferenceIsRespected() throws {
    resetSmartEnglishTestState()
    guard let testHandler else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let originalValue = testHandler.prefs.smartEnglishAutoSwitchIdleTimeoutMS
    defer { testHandler.prefs.smartEnglishAutoSwitchIdleTimeoutMS = originalValue }
    testHandler.prefs.smartEnglishAutoSwitchIdleTimeoutMS = 1_500
    #expect(testHandler.smartEnglishIdleTimeoutSeconds == 1.5)
  }

  @Test
  func test_SES019_TabConvertsEvenPlausibleTrail() throws {
    resetSmartEnglishTestState()
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    // `cl` ＝ ㄏㄠ 屬合理的中文輸入前綴；但 Tab 依規格為無條件轉英。
    triageKey("c")
    triageKey("l")
    let consumed = triageKey(
      KBEvent.SpecialKey.tab.unicodeScalar.description,
      keyCode: KeyCode.kTab.rawValue
    )
    #expect(!consumed)
    #expect(testHandler.isSmartEnglishModeActive)
    #expect(testSession.recentCommissions.contains("cl"))
  }

  @Test
  func test_SES020_RelativePathWithTabIsConverted() throws {
    resetSmartEnglishTestState()
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    // 相對路徑情境：`./con` ＋ Tab。`./` 兩鍵即已自動轉英（見 SES050），
    // 故 Tab 此時只負責放行給客體（自動完成），輸出仍為 `./con`。
    ["."].forEach { _ = triageKey($0) }
    _ = triageKey("/")
    ["c", "o", "n"].forEach { _ = triageKey($0) }
    let consumed = triageKey(
      KBEvent.SpecialKey.tab.unicodeScalar.description,
      keyCode: KeyCode.kTab.rawValue
    )
    #expect(!consumed)
    #expect(testHandler.isSmartEnglishModeActive)
    #expect(testSession.recentCommissions.joined() == "./con")
  }

  @Test
  func test_SES021_FileNamePrefixWithTabIsConverted() throws {
    resetSmartEnglishTestState()
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    // 檔名前綴情境：`conf` ＋ Tab。
    ["c", "o", "n", "f"].forEach { _ = triageKey($0) }
    #expect(testHandler.smartEnglishKeyTrail == ["c", "o", "n", "f"])
    let consumed = triageKey(
      KBEvent.SpecialKey.tab.unicodeScalar.description,
      keyCode: KeyCode.kTab.rawValue
    )
    #expect(!consumed)
    #expect(testHandler.isSmartEnglishModeActive)
    #expect(testSession.recentCommissions.contains("conf"))
  }

  @Test
  func test_SES022_ParentRelativePathWithTabIsConverted() throws {
    resetSmartEnglishTestState()
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    // 上一層相對路徑情境：`../pro` ＋ Tab（`..` 兩鍵即已自動轉英）。
    ["."].forEach { _ = triageKey($0) }
    _ = triageKey(".")
    _ = triageKey("/")
    ["p", "r", "o"].forEach { _ = triageKey($0) }
    let consumed = triageKey(
      KBEvent.SpecialKey.tab.unicodeScalar.description,
      keyCode: KeyCode.kTab.rawValue
    )
    #expect(!consumed)
    #expect(testHandler.isSmartEnglishModeActive)
    #expect(testSession.recentCommissions.joined() == "../pro")
  }

  @Test
  func test_SES023_TabInsideEnglishModeStaysInEnglish() throws {
    resetSmartEnglishTestState()
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    // 英數暫存模式中的 Tab（例如 `cd ` 之後的自動完成）純放行、不遞交任何內容、亦不結束模式。
    typeSentence("cd ")
    #expect(testHandler.isSmartEnglishModeActive)
    let countBefore = testSession.recentCommissions.count
    let consumed = triageKey(
      KBEvent.SpecialKey.tab.unicodeScalar.description,
      keyCode: KeyCode.kTab.rawValue
    )
    #expect(!consumed)
    #expect(testHandler.isSmartEnglishModeActive)
    #expect(testSession.recentCommissions.count == countBefore)
    // Tab 鍵不得被當成 Tab 字元遞交。
    #expect(!testSession.recentCommissions.joined().contains("\t"))
  }

  @Test
  func test_SES024_RelativePathFollowedBySpaceIsConverted() throws {
    resetSmartEnglishTestState()
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    // 路徑後接空格（`./con `）：`./` 兩鍵即轉英，之後的空格屬英數暫存模式的內容。
    _ = triageKey(".")
    _ = triageKey("/")
    ["c", "o", "n"].forEach { _ = triageKey($0) }
    #expect(triageKey(" "))
    #expect(testHandler.isSmartEnglishModeActive)
    #expect(testSession.recentCommissions.joined() == "./con ")
  }

  @Test
  func test_SES025_UpperCasePathSegmentWithTab() throws {
    resetSmartEnglishTestState()
    guard let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    // 含大寫字母的路徑片段（`./Doc`）＋ Tab。
    _ = triageKey(".")
    _ = triageKey("/")
    _ = triageKey("D", flags: [.shift])
    ["o", "c"].forEach { _ = triageKey($0) }
    _ = triageKey(
      KBEvent.SpecialKey.tab.unicodeScalar.description,
      keyCode: KeyCode.kTab.rawValue
    )
    #expect(testSession.recentCommissions.joined() == "./Doc")
  }

  @Test
  func test_SES026_TabIsPassedThroughAsAKeyNotAsACharacter() throws {
    resetSmartEnglishTestState()
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let tab = KBEvent.SpecialKey.tab.unicodeScalar.description
    let tabKeyCode = KeyCode.kTab.rawValue

    // `<Tab>` 的語義：把「真實的 Tab 按鍵」放行給客體（終端機因而觸發自動完成），
    // 而不是把 Tab 字元（`\t`）當成文字遞交。
    ["g", "i", "t"].forEach { _ = triageKey($0) }
    #expect(!triageKey(tab, keyCode: tabKeyCode))
    #expect(testSession.recentCommissions == ["git"])
    #expect(!testSession.recentCommissions.joined().contains("\t"))

    // 英數暫存模式內再按 Tab：同樣只放行、不遞交。
    #expect(!triageKey(tab, keyCode: tabKeyCode))
    #expect(testSession.recentCommissions == ["git"])
    #expect(!testHandler.smartEnglishContext.keyTrail.contains(where: { $0 == "\t" }))

    // Shift+Tab（反向自動完成）：比照辦理。
    testHandler.resetSmartEnglishAutoSwitchState()
    testSession.recentCommissions.removeAll()
    ["p", "r", "o"].forEach { _ = triageKey($0) }
    #expect(!triageKey(tab, keyCode: tabKeyCode, flags: [.shift]))
    #expect(testSession.recentCommissions == ["pro"])
    #expect(!testSession.recentCommissions.joined().contains("\t"))
  }

  // MARK: - 連續誤鍵自動轉英

  @Test
  func test_SES030_ConsecutiveTypingErrorsTriggerEnglish() throws {
    resetSmartEnglishTestState()
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    // 預設門檻 5：`cdcdcd` 每個聲母重複鍵各計一次誤鍵（共 6 次）。
    #expect(testHandler.smartEnglishErrorThreshold == 5)
    ["c", "d", "c", "d", "c"].forEach { _ = triageKey($0) }
    #expect(!testHandler.isSmartEnglishModeActive)
    #expect(testHandler.smartEnglishConsecutiveTypingErrors == 4)
    // 第六鍵達門檻：自動轉英、本拍按鍵被消費、不附加空格。
    #expect(triageKey("d"))
    #expect(testHandler.isSmartEnglishModeActive)
    #expect(testSession.recentCommissions.last == "cdcdcd")
  }

  @Test
  func test_SES031_BackspaceResetsConsecutiveTypingErrors() throws {
    resetSmartEnglishTestState()
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    ["c", "d", "c"].forEach { _ = triageKey($0) }
    #expect(testHandler.smartEnglishConsecutiveTypingErrors == 2)
    // 尚未輸出英文前的 BackSpace＝使用者想打中文、只是打錯鍵：計次歸零。
    _ = triageKey(
      KBEvent.SpecialKey.backspace.unicodeScalar.description,
      keyCode: KeyCode.kBackSpace.rawValue
    )
    #expect(testHandler.smartEnglishConsecutiveTypingErrors == 0)
    #expect(!testHandler.isSmartEnglishModeActive)
    // 退格後序列一併失效、重新累計：`cdcd` 累積 3 次誤鍵，尚未達門檻 5。
    ["c", "d", "c", "d"].forEach { _ = triageKey($0) }
    #expect(testHandler.smartEnglishConsecutiveTypingErrors == 3)
    #expect(!testHandler.isSmartEnglishModeActive)
    _ = triageKey("c")
    #expect(testHandler.smartEnglishConsecutiveTypingErrors == 4)
    #expect(triageKey("d"))
    #expect(testHandler.isSmartEnglishModeActive)
    #expect(testSession.recentCommissions.last == "cdcdcd")
  }

  @Test
  func test_SES032_ErrorThresholdPreferenceIsRespected() throws {
    resetSmartEnglishTestState()
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let originalValue = testHandler.prefs.smartEnglishAutoSwitchErrorThreshold
    defer { testHandler.prefs.smartEnglishAutoSwitchErrorThreshold = originalValue }
    testHandler.prefs.smartEnglishAutoSwitchErrorThreshold = 3
    #expect(testHandler.smartEnglishErrorThreshold == 3)
    ["c", "d", "c"].forEach { _ = triageKey($0) }
    #expect(!testHandler.isSmartEnglishModeActive)
    #expect(triageKey("d"))
    #expect(testHandler.isSmartEnglishModeActive)
    #expect(testSession.recentCommissions.last == "cdcd")
  }

  @Test
  func test_SES033_CompositionCommitResetsConsecutiveTypingErrors() throws {
    resetSmartEnglishTestState()
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    ["c", "d"].forEach { _ = triageKey($0) }
    #expect(testHandler.smartEnglishConsecutiveTypingErrors >= 1)
    #expect(!testHandler.isSmartEnglishModeActive)
    // 成功組字成文（`2u,6` ＝ ㄉㄧㄝˊ）之後，下一拍對帳即歸零。
    typeSentence("2u,6")
    _ = triageKey("c")
    #expect(testHandler.smartEnglishConsecutiveTypingErrors == 0)
    #expect(testHandler.smartEnglishKeyTrail == ["c"])
    #expect(!testHandler.isSmartEnglishModeActive)
    #expect(!testSession.recentCommissions.contains { $0.contains("cd") })
  }

  // MARK: - URL 情境（重複韻母鍵視為誤鍵）

  @Test
  func test_SES040_RepeatedSlashCountsAsTypingError() throws {
    resetSmartEnglishTestState()
    guard let testHandler else {
      Issue.record("Test handler or session is nil.")
      return
    }
    // `/` ＝ ㄥ：連按兩次即槽位內容不變的死鍵，應計為誤鍵。
    let single = SmartEnglishTrailAnalyzer.analyze(keyTrail: [":", "/"], parser: .ofDachen)
    let doubled = SmartEnglishTrailAnalyzer.analyze(keyTrail: [":", "/", "/"], parser: .ofDachen)
    #expect(doubled.violationCount == single.violationCount + 1)
    // 實機（handler）流程亦同：連按第二個相同的韻母鍵使計次增加一次。
    // （此處用 `l` ＝ ㄠ，避免與 §5.1.C 的路徑前綴規則（`//`）互相干涉。）
    _ = triageKey("c")
    _ = triageKey("l")
    let errorsBeforeRepeat = testHandler.smartEnglishConsecutiveTypingErrors
    _ = triageKey("l")
    #expect(testHandler.smartEnglishConsecutiveTypingErrors == errorsBeforeRepeat + 1)
  }

  @Test
  func test_SES041_HTTPSURLWithDefaultThresholdConvertsEnglish() throws {
    resetSmartEnglishTestState()
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    // `https://`：因 `"http"` 已收錄於內建開發詞表，第 4 鍵 `p` 即轉英，後續 `s://` 走英數暫存模式，
    // 完整輸出 `https://`。
    #expect(testHandler.smartEnglishErrorThreshold == 5)
    ["h", "t", "t", "p", "s", ":", "/", "/"].forEach { _ = triageKey($0) }
    #expect(testHandler.isSmartEnglishModeActive)
    #expect(testSession.recentCommissions.joined() == "https://")

    // 非內建詞前綴的 URL（`imap://`）：預設門檻 5，於最後一個 `/`（重複韻母死鍵）達標並整段轉英。
    resetSmartEnglishTestState()
    ["i", "m", "a", "p", ":", "/"].forEach { _ = triageKey($0) }
    #expect(testHandler.smartEnglishConsecutiveTypingErrors == 4)
    #expect(!testHandler.isSmartEnglishModeActive)
    #expect(triageKey("/"))
    #expect(testHandler.isSmartEnglishModeActive)
    #expect(testSession.recentCommissions.last == "imap://")
  }

  @Test
  func test_SES043_FullWidthColonIsNotDuplicatedInEnglishOutput() throws {
    resetSmartEnglishTestState()
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    // 中文模式下 `:` 會被轉成全形 `：` 併入組字器；轉英時必須只輸出半形的原按鍵序列。
    // （`//` 兩鍵即觸發 §5.1.C 的路徑前綴規則；不論走哪條觸發路徑，輸出皆須為半形的 `:`。）
    _ = triageKey(":")
    _ = triageKey("/")
    #expect(testHandler.committableDisplayText(sansReading: true).contains("："))
    _ = triageKey("/")
    #expect(triageKey(" "))
    #expect(testHandler.isSmartEnglishModeActive)
    #expect(testSession.recentCommissions.joined() == ":// ")
  }

  @Test
  func test_SES044_ChinesePrefixSanitizerDropsOnlyTrailOwnedPunctuation() throws {
    resetSmartEnglishTestState()
    guard let testHandler else {
      Issue.record("Test handler or session is nil.")
      return
    }
    // 出自同一批按鍵的全形標點：由序列承擔輸出 → 自前綴移除。
    #expect(testHandler.sanitizedChinesePrefixForSmartEnglish("：", trail: [":", "/"]) == "")
    #expect(
      testHandler.sanitizedChinesePrefixForSmartEnglish("話，", trail: ["<", "u", "/"]) == "話，"
    )
    // 序列中沒有對應的半形字元時，一律保留（例如先前正常輸入的中文標點）。
    #expect(testHandler.sanitizedChinesePrefixForSmartEnglish("：", trail: ["c", "d"]) == "：")
  }

  @Test
  func test_SES042_RepeatedPunctuationQuickPhraseDoesNotSwitch() throws {
    resetSmartEnglishTestState()
    guard let testHandler else {
      Issue.record("Test handler or session is nil.")
      return
    }
    // 快速標點（`,,,,`）不得因重複鍵新規則而誤觸自動轉英。
    typeSentence(",,,,")
    #expect(!testHandler.isSmartEnglishModeActive)
    #expect(testHandler.smartEnglishConsecutiveTypingErrors < testHandler.smartEnglishErrorThreshold)
  }

  // MARK: - 標點情境（標點是正常輸入，永不計為誤鍵）

  @Test
  func test_SES048_PunctuationViaAliasKeyIsNotATypingError() throws {
    resetSmartEnglishTestState()
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    // 實機案例：以 `<` 鍵輸入「，」（該鍵不是注音鍵），原本被計為無效鍵，
    // 導致接著打「終於」（終 ＝ ㄓㄨㄥ）再按空白鍵（一聲）即誤轉英文。
    let originalValue = testHandler.prefs.smartEnglishAutoSwitchErrorThreshold
    defer { testHandler.prefs.smartEnglishAutoSwitchErrorThreshold = originalValue }
    testHandler.prefs.smartEnglishAutoSwitchErrorThreshold = 3
    _ = triageKey("<")
    #expect(testHandler.committableDisplayText(sansReading: true).contains("，"))
    // 標點按鍵既已由組字器承擔輸出，就不該留在輸入鍵序列中、也不該計為誤鍵。
    #expect(testHandler.smartEnglishKeyTrail.isEmpty, "trail=\(testHandler.smartEnglishKeyTrail)")
    #expect(testHandler.smartEnglishConsecutiveTypingErrors == 0)
    ["5", "j", "/"].forEach { _ = triageKey($0) }
    _ = triageKey(" ")
    #expect(!testHandler.isSmartEnglishModeActive)
    #expect(
      !testSession.recentCommissions.contains { $0.contains("<") },
      "commissions=\(testSession.recentCommissions)"
    )
  }

  // MARK: - 路徑／URL 前綴（不需斷點鍵即轉英）

  @Test
  func test_SES050_PathPrefixConvertsWithoutBreakKey() throws {
    resetSmartEnglishTestState()
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    // `./` 只有兩鍵：注音讀作 `.` ＝ ㄡ、`/` ＝ ㄥ（後者覆寫前者，先前的鍵白打），
    // 明顯不是中文輸入順序，故不等誤鍵門檻（預設 5）即整段轉英。
    #expect(testHandler.smartEnglishErrorThreshold == 5)
    _ = triageKey(".")
    #expect(!testHandler.isSmartEnglishModeActive)
    #expect(triageKey("/"))
    #expect(testHandler.isSmartEnglishModeActive)
    #expect(testSession.recentCommissions.last == "./")
    // 之後的字元一律走英數暫存模式。
    _ = triageKey("b")
    #expect(testSession.recentCommissions.last == "b")
  }

  @Test
  func test_SES051_OtherPathPrefixesConvertImmediately() throws {
    resetSmartEnglishTestState()
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    // `..`（相對路徑的上一層）與 `//` 同樣只有兩鍵即轉英。
    for keys in [[".", "."], ["/", "/"]] {
      resetSmartEnglishTestState()
      keys.forEach { _ = triageKey($0) }
      #expect(testHandler.isSmartEnglishModeActive, "keys=\(keys)")
      #expect(
        testSession.recentCommissions.contains(keys.joined()),
        "keys=\(keys) commissions=\(testSession.recentCommissions)"
      )
    }
  }

  @Test
  func test_SES052_PlausibleChineseIsNotHijackedByPathPrefixRule() throws {
    resetSmartEnglishTestState()
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    // `c l k` ＝ ㄏㄠ → ㄏㄜ（改韻母的中文修正行為）：不得因此轉英。
    ["c", "l", "k"].forEach { _ = triageKey($0) }
    #expect(!testHandler.isSmartEnglishModeActive)
    #expect(testHandler.smartEnglishConsecutiveTypingErrors == 0)
    // `.` 之後接聲調鍵（`. 3` ＝ 偶）：屬正常中文輸入，不得轉英。
    resetSmartEnglishTestState()
    _ = triageKey(".")
    _ = triageKey("3")
    #expect(!testHandler.isSmartEnglishModeActive)
    #expect(!testSession.recentCommissions.contains("./"))
  }

  @Test
  func test_SES053_ShiftLettersAreNotDuplicatedByTranslationTrigger() throws {
    resetSmartEnglishTestState()
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    // 實機案例：Shift 鍵入 `API` 得到 `APAPI`（前綴已有 `AP`、序列又湊上 `API`）。
    // 根因：Shift+字母（`upperCaseLetterKeyBehavior == 0`）以 `_letter_X` 塞進組字區，
    // 其輸出既已在中文前綴中，該鍵就不該再留在輸入鍵序列中（否則既計誤鍵、又重複輸出）。
    let originalValue = testHandler.prefs.smartEnglishAutoSwitchErrorThreshold
    defer { testHandler.prefs.smartEnglishAutoSwitchErrorThreshold = originalValue }
    testHandler.prefs.smartEnglishAutoSwitchErrorThreshold = 3
    ["A", "P", "I"].forEach { _ = triageKey($0, flags: [.shift]) }
    #expect(!testHandler.isSmartEnglishModeActive)
    #expect(testHandler.smartEnglishKeyTrail.isEmpty, "trail=\(testHandler.smartEnglishKeyTrail)")
    #expect(testHandler.smartEnglishConsecutiveTypingErrors == 0)
    #expect(testHandler.committableDisplayText(sansReading: true) == "API")
    #expect(
      !testSession.recentCommissions.contains { $0.contains("AP") },
      "commissions=\(testSession.recentCommissions)"
    )
  }

  @Test
  func test_SES049_TrailRecordsNoPunctuationKeysAtAll() throws {
    resetSmartEnglishTestState()
    guard let testHandler else {
      Issue.record("Test handler or session is nil.")
      return
    }
    // 全形標點與其別名鍵（`<`、`[`、`'`……）皆屬正常輸入，逐一驗證不計誤鍵。
    for key in ["<", ">", "[", "]", "'", "\\"] {
      resetSmartEnglishTestState()
      _ = triageKey(key)
      #expect(testHandler.smartEnglishKeyTrail.isEmpty, "key=\(key) trail=\(testHandler.smartEnglishKeyTrail)")
      #expect(
        testHandler.smartEnglishConsecutiveTypingErrors == 0,
        "key=\(key) errors=\(testHandler.smartEnglishConsecutiveTypingErrors)"
      )
      #expect(!testHandler.isSmartEnglishModeActive, "key=\(key)")
    }
  }

  // MARK: - URL 情境（半形輸出保證）

  @Test
  func test_SES045_ColonIsNotResurrectedAfterPunctuationKeyRemoval() throws {
    resetSmartEnglishTestState()
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    // 實機（Ghostty）案例：`:` 已併入組字器為全形 `：`、且已自輸入鍵序列移除，
    // 轉英時仍必須輸出半形的 `://ww`（不得殘留全形、也不得漏掉該冒號）。
    let originalValue = testHandler.prefs.smartEnglishAutoSwitchErrorThreshold
    defer { testHandler.prefs.smartEnglishAutoSwitchErrorThreshold = originalValue }
    testHandler.prefs.smartEnglishAutoSwitchErrorThreshold = 3
    _ = triageKey(":")
    #expect(testHandler.committableDisplayText(sansReading: true).contains("："))
    #expect(testHandler.smartEnglishContext.trailOwnedPunctuations == ["："])
    ["/", "/", "w", "w"].forEach { _ = triageKey($0) }
    #expect(testHandler.isSmartEnglishModeActive)
    // 觸發時遞交的內容與後續英數暫存模式的逐字遞交，接起來必須是半形的 `://ww`。
    let commissions = testSession.recentCommissions.joined()
    #expect(commissions.contains("://ww"), "commissions=\(testSession.recentCommissions)")
    #expect(!commissions.contains("："), "commissions=\(testSession.recentCommissions)")
  }

  @Test
  func test_SES047_IdleExitKeyIsRecordedAsFreshChineseInput() throws {
    resetSmartEnglishTestState()
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    // 實機（Ghostty）案例：`https` 觸發轉英後閒置逾時（> 500 ms），接著敲下的 `:` 會結束
    // 英數暫存模式；該按鍵必須以「中文模式的新按鍵」續審，否則併入組字器的全形 `：`
    // 不會被視為同一批按鍵、轉英時便會殘留全形。
    let originalValue = testHandler.prefs.smartEnglishAutoSwitchErrorThreshold
    defer { testHandler.prefs.smartEnglishAutoSwitchErrorThreshold = originalValue }
    testHandler.prefs.smartEnglishAutoSwitchErrorThreshold = 3
    ["h", "t", "t", "p", "s"].forEach { _ = triageKey($0) }
    #expect(testHandler.isSmartEnglishModeActive)
    #expect(testSession.recentCommissions.joined() == "https")
    testHandler.smartEnglishContext.mode?.lastActivityUptime -= 10
    _ = triageKey(":")
    #expect(!testHandler.isSmartEnglishModeActive)
    #expect(testHandler.committableDisplayText(sansReading: true).contains("："))
    ["/", "/", "w", "w"].forEach { _ = triageKey($0) }
    let commissions = testSession.recentCommissions.joined()
    #expect(commissions.contains("://ww"), "commissions=\(testSession.recentCommissions)")
    #expect(!commissions.contains("："), "commissions=\(testSession.recentCommissions)")
  }

  @Test
  func test_SES046_ChinesePrefixSanitizerConvertsOnlyTrailOwnedPunctuation() throws {
    resetSmartEnglishTestState()
    guard let testHandler else {
      Issue.record("Test handler or session is nil.")
      return
    }
    // 序列已失去該鍵（已由組字器承擔）、且該標點確為序列所產生：改寫為半形，不重複、也不殘留全形。
    testHandler.smartEnglishContext.trailOwnedPunctuations = ["："]
    #expect(testHandler.sanitizedChinesePrefixForSmartEnglish("：", trail: ["/", "/"]) == ":")
    // 序列自產標點的連續串（例如「（，」）依序改寫為半形。
    testHandler.smartEnglishContext.trailOwnedPunctuations = ["（", "，"]
    #expect(testHandler.sanitizedChinesePrefixForSmartEnglish("（，", trail: ["w"]) == "(,")
    // 序列同時保有半形字元時，該自產標點整段剔除（避免重複輸出）。
    testHandler.smartEnglishContext.trailOwnedPunctuations = ["："]
    #expect(testHandler.sanitizedChinesePrefixForSmartEnglish("：", trail: [":", "/"]) == "")
    // 非序列所產生的中文標點（例如使用者自行輸入的 `，`）一律保留原樣。
    testHandler.smartEnglishContext.trailOwnedPunctuations = []
    #expect(testHandler.sanitizedChinesePrefixForSmartEnglish("話，", trail: ["w", "w"]) == "話，")
    #expect(testHandler.sanitizedChinesePrefixForSmartEnglish("：", trail: ["c", "d"]) == "：")
  }

  // MARK: - 內建英文單字（不需斷點鍵即轉英）

  @Test
  func test_SES055_BuiltInWordsConvertOnTheirLastKey() throws {
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let testWords = [
      "vpn", "zoo", "cal", "note", "tea", "fa",
      "git", "asp", "jav", "php", "car", "dot", "llm", "abc", "uni", "zer",
      "oll", "nvm", "mak", "udl", "yaz", "fin", "lin", "cur", "now", "man",
      "mkd", "lea", "ech", "ssh", "cat", "cc1", "cc2", "cms", "cd4", "whi",
      "npm", "kil", "cla", "ope", "agy", "bui",
    ]
    for word in testWords {
      resetSmartEnglishTestState()
      let keys = word.map(\.description)
      // 最後一鍵之前不得轉英——除非較短的前綴本身也在清單內（`note` 會在 `not` 先觸發）。
      let hasListedPrefix = (2 ..< keys.count).contains {
        SmartEnglishBuiltInWords.all.contains(keys.prefix($0).joined())
      }
      keys.dropLast().forEach { _ = triageKey($0) }
      #expect(testHandler.isSmartEnglishModeActive == hasListedPrefix, "word=\(word)")
      // 最後一鍵：本拍按鍵被消費、客體收到的內容恰為該單字（不附空格）、處於英數暫存模式。
      #expect(triageKey(keys.last ?? ""), "word=\(word)")
      #expect(testHandler.isSmartEnglishModeActive, "word=\(word)")
      #expect(testSession.recentCommissions.joined() == word, "commissions=\(testSession.recentCommissions)")
      #expect(testHandler.composer.isEmpty, "word=\(word)")
    }
    // 之後的字元一律走英數暫存模式（字根觸發後，續打字元完整接成目標詞彙）。
    for fullWord in [
      "notebook", "java", "cargo", "dotnet", "unicode", "zerotype", "ollama",
      "make", "yazi", "find", "link", "curl", "mkdir", "leak", "echo",
      "which", "kill", "claude", "opencc", "facebook", "build",
    ] {
      resetSmartEnglishTestState()
      fullWord.map(\.description).forEach { _ = triageKey($0) }
      #expect(testHandler.isSmartEnglishModeActive, "fullWord=\(fullWord)")
      #expect(testSession.recentCommissions.joined() == fullWord, "fullWord=\(fullWord)")
    }
  }

  @Test
  func test_SES056_BuiltInWordCommitsPendingChineseFirst() throws {
    resetSmartEnglishTestState()
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    // `su3` ＝ ㄋㄧˇ 成文後序列失效（於下一鍵對帳時清空），接著打的 `tea` 自成一段序列。
    ["s", "u", "3"].forEach { _ = triageKey($0) }
    let chinesePrefix = testHandler.committableDisplayText(sansReading: true)
    #expect(!chinesePrefix.isEmpty)
    ["t", "e", "a"].forEach { _ = triageKey($0) }
    #expect(testHandler.isSmartEnglishModeActive)
    #expect(testSession.recentCommissions.last == chinesePrefix + "tea")
  }

  @Test
  func test_SES057_BuiltInWordMustBeTheWholeTrail() throws {
    resetSmartEnglishTestState()
    guard let testHandler else {
      Issue.record("Test handler or session is nil.")
      return
    }
    // 單字只出現在序列尾端（`xtea`）：不觸發單字規則（誤鍵數仍低於預設門檻 5）。
    #expect(testHandler.smartEnglishErrorThreshold == 5)
    ["x", "t", "e", "a"].forEach { _ = triageKey($0) }
    #expect(!testHandler.isSmartEnglishModeActive, "trail=\(testHandler.smartEnglishKeyTrail)")
    // 清單外的字（`top` ＝ ㄔㄟ→ㄣ，與正常注音重疊故未收錄）不觸發。
    resetSmartEnglishTestState()
    ["t", "o", "p"].forEach { _ = triageKey($0) }
    #expect(!testHandler.isSmartEnglishModeActive, "trail=\(testHandler.smartEnglishKeyTrail)")
  }

  @Test
  func test_SES058_BuiltInWordsStayClearOfZhuyinOrder() throws {
    let parser = Tekkon.MandarinParser.ofDachen
    // 使用者指定、不受一般收錄條件限制的 15 個例外（其中 `tea` 自身違規即為 2）。
    let userSpecifiedExceptions: Set<String> = [
      "vpn", "zoo", "cal", "tea", "fa",
      "asp", "oll", "nvm", "cur", "cms", "cd4", "kil", "cla", "ope", "bui",
    ]
    let entries = SmartEnglishBuiltInWords.allEntries
    let words = SmartEnglishBuiltInWords.all
    // 零重複字面量。
    #expect(entries.count == words.count)
    #expect(words.count == 897)
    #expect(SmartEnglishBuiltInWords.minLength == 2)
    #expect(SmartEnglishBuiltInWords.maxLength == 9)

    // 保留全部 15 個使用者指定例外詞。
    for exception in userSpecifiedExceptions {
      #expect(words.contains(exception), "missing exception=\(exception)")
    }

    // 新增的 22 個高頻安全開發詞皆須收錄（含 `docs`）。
    let expectedNewDevWords = [
      "auth", "bash", "beta", "brew", "cert", "demo", "docs", "eval",
      "host", "http", "impl", "json", "mock", "null", "nvim", "pull",
      "rust", "spec", "sudo", "uuid", "void", "yarn",
    ]
    for devWord in expectedNewDevWords {
      #expect(words.contains(devWord), "missing devWord=\(devWord)")
      let violations = SmartEnglishTrailAnalyzer.analyze(
        keyTrail: devWord.map(\.description),
        parser: parser
      ).violationCount
      #expect(devWord.count >= 3 && violations >= 2, "devWord=\(devWord) violations=\(violations)")
    }

    // 零前綴遮蔽、全部合規。
    for word in words {
      #expect(word.count >= 3 || word == "fa", "word=\(word)")
      #expect(
        word.allSatisfy { ("a" ... "z").contains($0) || ("0" ... "9").contains($0) },
        "word=\(word)"
      )
      // 不可有任何較短真前綴同列清單內（杜絕永遠不可達的死條目）。
      if word.count > 1 {
        for prefixLen in 1 ..< word.count {
          let prefix = String(word.prefix(prefixLen))
          #expect(!words.contains(prefix), "word=\(word) is shadowed by prefix=\(prefix)")
        }
      }
      guard !userSpecifiedExceptions.contains(word) else { continue }
      // 違規 0–1 次＝按鍵順序即為或近似合理注音，收進清單會攔截正常中文。
      let keys = word.map(\.description)
      let violations = SmartEnglishTrailAnalyzer.analyze(keyTrail: keys, parser: parser).violationCount
      #expect(violations >= 2, "word=\(word) violations=\(violations)")
    }
    // 已知與注音輸入順序高度重疊者（含不安全候選詞 tmux/repo/dump）不得收錄。
    for word in ["top", "jul", "oil", "all", "will", "who", "job", "tmux", "repo", "dump"] {
      #expect(!words.contains(word), "word=\(word)")
    }
  }

  @Test
  func test_SES059_CommonWordConvertsOnItsLastKey() throws {
    resetSmartEnglishTestState()
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    // `the` ＝ ㄔ→ㄘ→ㄍ（違規 2 次、預設門檻 5 不會自動轉）：打完 `e` 即轉英。
    #expect(testHandler.smartEnglishErrorThreshold == 5)
    _ = triageKey("t")
    _ = triageKey("h")
    #expect(!testHandler.isSmartEnglishModeActive)
    #expect(triageKey("e"))
    #expect(testHandler.isSmartEnglishModeActive)
    #expect(testSession.recentCommissions.last == "the")
  }

  // MARK: - docs、大小寫開頭詞（Docs / Git / The）與 CLI `--` 旗標

  @Test
  func test_SES060_DocsWordAndChineseHeDoNotCollide() throws {
    resetSmartEnglishTestState()
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    // `docs`：於最後一鍵 `s` 立即輸出 `docs` 並進入英數暫存模式，續打 `/api` 得 `docs/api`。
    ["d", "o", "c"].forEach { _ = triageKey($0) }
    #expect(!testHandler.isSmartEnglishModeActive)
    #expect(triageKey("s"))
    #expect(testHandler.isSmartEnglishModeActive)
    ["/", "a", "p", "i"].forEach { _ = triageKey($0) }
    #expect(testSession.recentCommissions.joined() == "docs/api")

    // `co` ＋ Space（大千 `ㄏㄟ` 嘿）為合法中文音節，不得誤轉英文。
    resetSmartEnglishTestState()
    _ = triageKey("c")
    _ = triageKey("o")
    _ = triageKey(" ")
    #expect(!testHandler.isSmartEnglishModeActive)
    #expect(!testSession.recentCommissions.joined().contains("co"))

    // 先打中文 `su3` 再接 `docs`：輸出「<中文前綴>docs」。
    resetSmartEnglishTestState()
    typeSentence("su3")
    let chinesePrefix = testHandler.committableDisplayText(sansReading: true)
    #expect(!chinesePrefix.isEmpty)
    ["d", "o", "c", "s"].forEach { _ = triageKey($0) }
    #expect(testHandler.isSmartEnglishModeActive)
    #expect(testSession.recentCommissions.last == chinesePrefix + "docs")
  }

  @Test
  func test_SES061_CapitalizedAndPascalCaseWordsSupport() throws {
    resetSmartEnglishTestState()
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    // `Docs`（Shift+D 接 `ocs`）：保留組字區的 `D` 並追加 `ocs`，輸出 `Docs`（無重複）且進入英數模式。
    _ = triageKey("D", flags: [.shift])
    #expect(!testHandler.isSmartEnglishModeActive)
    #expect(testHandler.smartEnglishContext.leadingCapitalLetters == "D")
    _ = triageKey("o")
    _ = triageKey("c")
    #expect(!testHandler.isSmartEnglishModeActive)
    #expect(triageKey("s"))
    #expect(testHandler.isSmartEnglishModeActive)
    #expect(testSession.recentCommissions.joined() == "Docs")
    // 續打 `/guide` 得 `Docs/guide`。
    ["/", "g", "u", "i", "d", "e"].forEach { _ = triageKey($0) }
    #expect(testSession.recentCommissions.joined() == "Docs/guide")

    // `GitHub`（`Git` 命中後續打 `Hub`）。
    resetSmartEnglishTestState()
    _ = triageKey("G", flags: [.shift])
    _ = triageKey("i")
    #expect(triageKey("t"))
    #expect(testHandler.isSmartEnglishModeActive)
    _ = triageKey("H", flags: [.shift])
    _ = triageKey("u")
    _ = triageKey("b")
    #expect(testSession.recentCommissions.joined() == "GitHub")

    // `The`（Shift+T 接 `he`）。
    resetSmartEnglishTestState()
    _ = triageKey("T", flags: [.shift])
    _ = triageKey("h")
    #expect(triageKey("e"))
    #expect(testHandler.isSmartEnglishModeActive)
    #expect(testSession.recentCommissions.joined() == "The")

    // 中文前綴 + `Docs`（例如 `你Docs`）。
    resetSmartEnglishTestState()
    typeSentence("su3")
    let chinesePrefix = testHandler.committableDisplayText(sansReading: true)
    _ = triageKey("D", flags: [.shift])
    ["o", "c", "s"].forEach { _ = triageKey($0) }
    #expect(testHandler.isSmartEnglishModeActive)
    #expect(testSession.recentCommissions.last == chinesePrefix + "Docs")

    // 大寫字母後若先打出中文音節（固化），`leadingCapitalLetters` 必須清空，後續 `ocs` 不得誤拼成 `Docs`。
    resetSmartEnglishTestState()
    _ = triageKey("D", flags: [.shift])
    typeSentence("su3")
    ["o", "c", "s"].forEach { _ = triageKey($0) }
    #expect(!testHandler.isSmartEnglishModeActive)

    // 大寫字母後按 BackSpace 刪掉它，`leadingCapitalLetters` 同步彈出。
    resetSmartEnglishTestState()
    _ = triageKey("D", flags: [.shift])
    #expect(testHandler.smartEnglishContext.leadingCapitalLetters == "D")
    _ = triageKey(
      KBEvent.SpecialKey.backspace.unicodeScalar.description,
      keyCode: KeyCode.kBackSpace.rawValue
    )
    #expect(testHandler.smartEnglishContext.leadingCapitalLetters.isEmpty)
    ["o", "c", "s"].forEach { _ = triageKey($0) }
    #expect(!testHandler.isSmartEnglishModeActive)

    // 大寫字母後先打 `o` 再 BackSpace（僅刪注拼槽的 `o`），`leadingCapitalLetters` 仍保留，續打 `ocs` 仍觸發 `Docs`。
    resetSmartEnglishTestState()
    _ = triageKey("D", flags: [.shift])
    _ = triageKey("o")
    _ = triageKey(
      KBEvent.SpecialKey.backspace.unicodeScalar.description,
      keyCode: KeyCode.kBackSpace.rawValue
    )
    #expect(testHandler.smartEnglishContext.leadingCapitalLetters == "D")
    ["o", "c", "s"].forEach { _ = triageKey($0) }
    #expect(testHandler.isSmartEnglishModeActive)
    #expect(testSession.recentCommissions.joined() == "Docs")

    // 大寫字母後插入標點，`leadingCapitalLetters` 清空。
    resetSmartEnglishTestState()
    _ = triageKey("D", flags: [.shift])
    _ = triageKey("<")
    #expect(testHandler.smartEnglishContext.leadingCapitalLetters.isEmpty)
  }

  @Test
  func test_SES062_CLIFlagPrefixDoubleDashAndParserGuards() throws {
    resetSmartEnglishTestState()
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    // 大千排列：`-` 為韻母鍵（ㄦ），連打 `--` 立即轉英，`--help` 完整輸出。
    #expect(SmartEnglishTrailAnalyzer.supportsPathPrefix(parser: .ofDachen))
    #expect(SmartEnglishTrailAnalyzer.supportsCLIFlagPrefix(parser: .ofDachen))
    _ = triageKey("-")
    #expect(!testHandler.isSmartEnglishModeActive)
    #expect(triageKey("-"))
    #expect(testHandler.isSmartEnglishModeActive)
    ["h", "e", "l", "p"].forEach { _ = triageKey($0) }
    #expect(testSession.recentCommissions.joined() == "--help")

    // 單一 `-` 接聲調鍵 `3`（ㄦˇ）為正常中文，不得誤觸。
    resetSmartEnglishTestState()
    _ = triageKey("-")
    _ = triageKey("3")
    #expect(!testHandler.isSmartEnglishModeActive)

    // 排列守衛驗證：
    // - 倚天傳統：`.`/`/` 為聲母（ㄔ/ㄕ）不走 `./` 前綴；`-` 為韻母（ㄥ）走 `--`。
    #expect(!SmartEnglishTrailAnalyzer.supportsPathPrefix(parser: .ofETen))
    #expect(SmartEnglishTrailAnalyzer.supportsCLIFlagPrefix(parser: .ofETen))
    // - IBM：`.`/`/` 為聲調鍵，`-` 為聲母（ㄏ）—— 兩者皆停用。
    #expect(!SmartEnglishTrailAnalyzer.supportsPathPrefix(parser: .ofIBM))
    #expect(!SmartEnglishTrailAnalyzer.supportsCLIFlagPrefix(parser: .ofIBM))
    // - 動態排列（許氏／倚天26／大千26）：兩者皆停用。
    for dynamicParser in Tekkon.MandarinParser.allDynamicZhuyinCases {
      #expect(!SmartEnglishTrailAnalyzer.supportsPathPrefix(parser: dynamicParser))
      #expect(!SmartEnglishTrailAnalyzer.supportsCLIFlagPrefix(parser: dynamicParser))
    }
  }

  // MARK: - 使用者自訂詞彙（`kSmartEnglishAutoSwitchCustomWords`）

  @Test
  func test_SES063_CustomWordsParsingCachingAndCrossParserApplication() throws {
    // 1. 解析器單元驗證：逗號／全形逗號／空白／換行分隔、自動轉小寫、長度 ≥ 2、僅收 ASCII 英數字元。
    let parsed = SmartEnglishBuiltInWords.parseCustomWords("MyApp, fooBar，baz99\n\tA c++ 中文, ok")
    #expect(parsed == ["myapp", "foobar", "baz99", "ok"])
    #expect(SmartEnglishBuiltInWords.parseCustomWords("   , \n ").isEmpty)

    resetSmartEnglishTestState()
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let savedCustomWords = testHandler.prefs.smartEnglishAutoSwitchCustomWords
    let savedParser = testHandler.prefs.keyboardParser4Zhuyin
    defer {
      testHandler.prefs.smartEnglishAutoSwitchCustomWords = savedCustomWords
      testHandler.prefs.keyboardParser4Zhuyin = savedParser
      testHandler.ensureKeyboardParser()
      resetSmartEnglishTestState()
    }

    // 2. 大千排列下命中自訂詞（含大小寫開頭 `Myapp`）且快取命中。
    testHandler.prefs.smartEnglishAutoSwitchCustomWords = "MyApp, qz7"
    ["q", "z", "7"].forEach { _ = triageKey($0) }
    #expect(testHandler.isSmartEnglishModeActive)
    #expect(testSession.recentCommissions.joined() == "qz7")
    #expect(testHandler.smartEnglishContext.cachedCustomWords == ["myapp", "qz7"])

    resetSmartEnglishTestState()
    _ = triageKey("M", flags: [.shift])
    ["y", "a", "p", "p"].forEach { _ = triageKey($0) }
    #expect(testHandler.isSmartEnglishModeActive)
    #expect(testSession.recentCommissions.joined() == "Myapp")

    // 3. 切換至倚天傳統排列：大千內建詞（如 `docs`）不套用，但使用者自訂詞（`qz7`）仍生效。
    testHandler.prefs.keyboardParser4Zhuyin = KeyboardParser.ofETen.rawValue
    testHandler.ensureKeyboardParser()
    resetSmartEnglishTestState()
    ["d", "o", "c", "s"].forEach { _ = triageKey($0) }
    #expect(!testHandler.isSmartEnglishModeActive)

    resetSmartEnglishTestState()
    ["q", "z", "7"].forEach { _ = triageKey($0) }
    #expect(testHandler.isSmartEnglishModeActive)
    #expect(testSession.recentCommissions.joined() == "qz7")

    // 4. 清空自訂詞後快取立即失效，不再觸發。
    testHandler.prefs.smartEnglishAutoSwitchCustomWords = ""
    resetSmartEnglishTestState()
    ["q", "z", "7"].forEach { _ = triageKey($0) }
    #expect(!testHandler.isSmartEnglishModeActive)
    #expect(testHandler.smartEnglishContext.cachedCustomWords.isEmpty)
  }

  // MARK: - 動態與非大千注音排列

  @Test
  func test_SES064_DynamicAndNonDachenParsersTrailAnalysisAndIsolation() throws {
    // 1. 倚天傳統（`.ofETen`）：`b`=`ㄅ`, `a`=`ㄚ`, `3`=`ˇ`（把）→ 0 違規；`b`=`ㄅ`, `p`=`ㄆ` → 1 違規。
    let etenValid = SmartEnglishTrailAnalyzer.analyze(keyTrail: ["b", "a", "3"], parser: .ofETen)
    #expect(etenValid.containsZhuyinKey && !etenValid.containsViolation)
    let etenInvalid = SmartEnglishTrailAnalyzer.analyze(keyTrail: ["b", "p"], parser: .ofETen)
    #expect(etenInvalid.containsZhuyinKey && etenInvalid.containsViolation)

    // 2. 許氏（`.ofHsu`）：
    //    - `b`+`m`+`f`（ㄅㄢˇ）、`c`+`e`+`e`+`j`（ㄒㄧㄝˋ，含齶化 `ㄕ`→`ㄒ` 與狀態相依 `e`→`ㄝ`）、
    //      `m`+`f`（ㄢˇ，聲調觸發 `fixValue`）皆為合法中文 → 0 違規。
    //    - `b`+`c`（聲母覆寫）、`o`+`b`（韻母後接聲母）、`q`（無效鍵）→ 違規。
    for validHsu in [["b", "m", "f"], ["c", "e", "e", "j"], ["m", "f"], ["l", "l", "f"], ["g", "u", "f"]] {
      let analysis = SmartEnglishTrailAnalyzer.analyze(keyTrail: validHsu, parser: .ofHsu)
      #expect(analysis.containsZhuyinKey && !analysis.containsViolation, "Hsu valid=\(validHsu) viol=\(analysis.violationCount)")
    }
    for invalidHsu in [["b", "c"], ["o", "b"], ["b", "b"], ["q"]] {
      let analysis = SmartEnglishTrailAnalyzer.analyze(keyTrail: invalidHsu, parser: .ofHsu)
      #expect(analysis.containsViolation, "Hsu invalid=\(invalidHsu)")
    }

    // 3. 倚天26（`.ofETen26`）：
    //    - `g`+`e`（ㄐㄧ，齶化）、`v`+`e`（ㄑㄧ，ㄍ+e 轉 ㄑㄧ）、`b`+`m`+`j`（ㄅㄢˇ）、`m`+`m`（ㄇㄢ）→ 0 違規。
    //    - `g`+`v`（聲母覆寫）、`a`+`b`（韻母後接聲母）、`a`+`a`（死鍵重複）→ 違規。
    for validETen26 in [["g", "e"], ["v", "e"], ["b", "m", "j"], ["m", "m"], ["m", "j"]] {
      let analysis = SmartEnglishTrailAnalyzer.analyze(keyTrail: validETen26, parser: .ofETen26)
      #expect(analysis.containsZhuyinKey && !analysis.containsViolation, "ETen26 valid=\(validETen26) viol=\(analysis.violationCount)")
    }
    for invalidETen26 in [["g", "v"], ["a", "b"], ["a", "a"]] {
      let analysis = SmartEnglishTrailAnalyzer.analyze(keyTrail: invalidETen26, parser: .ofETen26)
      #expect(analysis.containsViolation, "ETen26 invalid=\(invalidETen26)")
    }

    // 4. 大千26（`.ofDachen26`）：
    //    - `q`+`q`+`u`+`u`（ㄅㄚ，同鍵雙擊切換 `qq` 與 `uu`）、`q`+`u`+`u`+`u`（ㄆㄧㄚ）、
    //      `s`+`m`+`m`+`b`（ㄋㄩㄝ）、`n`+`n`（ㄥ）、`c`+`d`（ㄏˋ，d 於有音時為四聲）→ 0 違規。
    //    - `c`+`g`（聲母覆寫 `ㄏ`→`ㄕ`）、`c`+`c`（無變化死鍵）、`q`+`q`+`q`（三擊聲母）→ 違規。
    for validDachen26 in [["q", "q", "u", "u"], ["q", "u", "u", "u"], ["s", "m", "m", "b"], ["n", "n"], ["w", "w", "o", "o"], ["c", "d"]] {
      let analysis = SmartEnglishTrailAnalyzer.analyze(keyTrail: validDachen26, parser: .ofDachen26)
      #expect(analysis.containsZhuyinKey && !analysis.containsViolation, "Dachen26 valid=\(validDachen26) viol=\(analysis.violationCount)")
    }
    for invalidDachen26 in [["c", "g"], ["c", "c"], ["q", "q", "q"]] {
      let analysis = SmartEnglishTrailAnalyzer.analyze(keyTrail: invalidDachen26, parser: .ofDachen26)
      #expect(analysis.containsViolation, "Dachen26 invalid=\(invalidDachen26)")
    }

    // 5. 動態排列（許氏／倚天26／大千26）於 handler 上不套用大千內建詞表。
    guard let testHandler else {
      Issue.record("Test handler is nil.")
      return
    }
    let savedParser = testHandler.prefs.keyboardParser4Zhuyin
    defer {
      testHandler.prefs.keyboardParser4Zhuyin = savedParser
      testHandler.ensureKeyboardParser()
      resetSmartEnglishTestState()
    }
    for parserType in [KeyboardParser.ofETen, .ofHsu, .ofETen26, .ofDachen26] {
      testHandler.prefs.keyboardParser4Zhuyin = parserType.rawValue
      testHandler.ensureKeyboardParser()
      resetSmartEnglishTestState()
      ["t", "h", "e"].forEach { _ = triageKey($0) }
      #expect(!testHandler.isSmartEnglishModeActive, "parser=\(parserType) should not match Dachen built-in word 'the'")
    }
  }

  // MARK: - 3 連 BackSpace 還原修復與續打後不還原

  @Test
  func test_SES065_ThreeBackspaceRestoreRecomputesBaselineAndSkipsAfterCommit() throws {
    resetSmartEnglishTestState()
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let savedThreshold = testHandler.prefs.smartEnglishAutoSwitchErrorThreshold
    defer { testHandler.prefs.smartEnglishAutoSwitchErrorThreshold = savedThreshold }
    testHandler.prefs.smartEnglishAutoSwitchErrorThreshold = 3

    let backspace = KBEvent.SpecialKey.backspace.unicodeScalar.description

    // 情境 A：門檻 3 觸發轉英（`cdcd`，違規 3 次）→ 未續打任何英文前連按 3 次 BackSpace 還原。
    ["c", "d", "c", "d"].forEach { _ = triageKey($0) }
    #expect(testHandler.isSmartEnglishModeActive)
    #expect(testHandler.smartEnglishContext.mode?.hasCommittedEnglishSinceTrigger == false)
    for _ in 0 ..< 3 {
      #expect(!triageKey(backspace, keyCode: KeyCode.kBackSpace.rawValue))
    }
    #expect(!testHandler.isSmartEnglishModeActive)
    // 觸發當下（第 4 鍵 `d` 尚未進注拼槽），注拼槽仍為第 3 鍵 `c`（ㄏ）。
    #expect(testHandler.composer.consonant.value == "ㄏ")
    #expect(testHandler.smartEnglishContext.trailString == "cdcd")
    #expect(testHandler.smartEnglishConsecutiveTypingErrors == 0)
    #expect(testHandler.smartEnglishContext.analyzedViolationCount == 3)
    // 關鍵回歸斷言：還原後接著打合法韻母 `l`（ㄏㄠ），不得因舊違規未同步而立即被踢回英文模式！
    _ = triageKey("l")
    #expect(!testHandler.isSmartEnglishModeActive)
    #expect(testHandler.smartEnglishConsecutiveTypingErrors == 0)
    #expect(testHandler.composer.consonant.value == "ㄏ")
    #expect(testHandler.composer.vowel.value == "ㄠ")

    // 情境 B：觸發轉英後已續打新英文（`docs/guide`）→ 連按 3 次 BackSpace 必須維持英數模式，不得還原舊注音！
    resetSmartEnglishTestState()
    ["d", "o", "c", "s"].forEach { _ = triageKey($0) }
    #expect(testHandler.isSmartEnglishModeActive)
    #expect(testHandler.smartEnglishContext.mode?.hasCommittedEnglishSinceTrigger == false)
    ["/", "g", "u", "i", "d", "e"].forEach { _ = triageKey($0) }
    #expect(testHandler.smartEnglishContext.mode?.hasCommittedEnglishSinceTrigger == true)
    #expect(testSession.recentCommissions.joined() == "docs/guide")
    for _ in 0 ..< 3 {
      #expect(!triageKey(backspace, keyCode: KeyCode.kBackSpace.rawValue))
    }
    #expect(testHandler.isSmartEnglishModeActive)
    #expect(testHandler.composer.isEmpty)
    #expect(testHandler.smartEnglishKeyTrail.isEmpty)
  }

  // MARK: - 英數暫存模式方向鍵／導航鍵與單調時鐘

  @Test
  func test_SES066_EnglishModeNavigationKeysNeverFallThroughAndRefreshMonotonicClock() throws {
    resetSmartEnglishTestState()
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    var fakeUptime: TimeInterval = 1_000.0
    testHandler.smartEnglishContext.uptimeProvider = { fakeUptime }
    defer {
      testHandler.smartEnglishContext.uptimeProvider = { ProcessInfo.processInfo.systemUptime }
    }

    // 進入英數暫存模式（預設閒置逾時 500 ms）。
    typeSentence("cd ")
    #expect(testHandler.isSmartEnglishModeActive)
    #expect(testHandler.smartEnglishContext.mode?.lastActivityUptime == 1_000.0)
    let countAfterTrigger = testSession.recentCommissions.count

    // 推進 0.3 秒後按左／右／Home／End／Delete／PageUp／PageDown：
    // 一律直接放行（false）、刷新單調活動時間、不落入中文分診、不產生 keyTrail。
    let navKeys: [(KBEvent.SpecialKey, KeyCode)] = [
      (.leftArrow, .kLeftArrow),
      (.rightArrow, .kRightArrow),
      (.home, .kHome),
      (.end, .kEnd),
      (.deleteForward, .kWindowsDelete),
      (.pageUp, .kPageUp),
      (.pageDown, .kPageDown),
    ]
    for (specialKey, keyCode) in navKeys {
      fakeUptime += 0.3
      let consumed = triageKey(specialKey.unicodeScalar.description, keyCode: keyCode.rawValue)
      #expect(!consumed, "nav key \(keyCode) should pass through")
      #expect(testHandler.isSmartEnglishModeActive, "nav key \(keyCode) should keep English mode")
      #expect(testHandler.smartEnglishKeyTrail.isEmpty, "nav key \(keyCode) must not fall through to Chinese trail")
      #expect(testHandler.smartEnglishContext.mode?.lastActivityUptime == fakeUptime)
      #expect(testSession.recentCommissions.count == countAfterTrigger)
    }

    // 推進超過閒置門檻（+0.6 秒 > 0.5 秒）後鍵入 `c`：退出英文模式並當作新中文按鍵處理。
    fakeUptime += 0.6
    #expect(triageKey("c"))
    #expect(!testHandler.isSmartEnglishModeActive)
    #expect(testHandler.composer.consonant.value == "ㄏ")
    #expect(testHandler.smartEnglishKeyTrail == ["c"])
  }

  // MARK: - 狀態同步修復（Option+BS、Esc、游標移動、九宮格、標點 BS、別名標點）

  @Test
  func test_SES067_StateSyncFixesOptionBSEscCursorNumpadAndAliasPunctuation() throws {
    resetSmartEnglishTestState()
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }

    // 1. Option+BackSpace：重置 keyTrail、trailString 與連續誤鍵。
    ["c", "d", "c"].forEach { _ = triageKey($0) }
    #expect(testHandler.smartEnglishKeyTrail == ["c", "d", "c"])
    _ = triageKey(
      KBEvent.SpecialKey.backspace.unicodeScalar.description,
      keyCode: KeyCode.kBackSpace.rawValue,
      flags: [.option]
    )
    #expect(testHandler.smartEnglishKeyTrail.isEmpty)
    #expect(testHandler.smartEnglishContext.trailString.isEmpty)
    #expect(testHandler.smartEnglishConsecutiveTypingErrors == 0)

    // 2. Esc（`escToCleanInputBuffer = false`，僅清注拼槽）：透過 `clearComposerAndCalligrapher` 重置序列。
    let savedEscPref = testHandler.prefs.escToCleanInputBuffer
    defer { testHandler.prefs.escToCleanInputBuffer = savedEscPref }
    testHandler.prefs.escToCleanInputBuffer = false
    resetSmartEnglishTestState()
    typeSentence("su3")
    ["c", "d"].forEach { _ = triageKey($0) }
    #expect(testHandler.smartEnglishKeyTrail == ["c", "d"])
    _ = triageKey(
      "\u{1B}",
      keyCode: KeyCode.kEscape.rawValue
    )
    #expect(testHandler.composer.isEmpty)
    #expect(testHandler.smartEnglishKeyTrail.isEmpty)
    #expect(testHandler.smartEnglishContext.trailString.isEmpty)
    #expect(testHandler.smartEnglishConsecutiveTypingErrors == 0)

    // 3. 標點併入後按 BackSpace 刪除：同步彈出 `trailOwnedPunctuations`。
    resetSmartEnglishTestState()
    _ = triageKey(":")
    #expect(testHandler.smartEnglishContext.trailOwnedPunctuations == ["："])
    _ = triageKey(
      KBEvent.SpecialKey.backspace.unicodeScalar.description,
      keyCode: KeyCode.kBackSpace.rawValue
    )
    #expect(testHandler.smartEnglishContext.trailOwnedPunctuations.isEmpty)

    // 4. 游標移動（Left / Home / End）：清理序列、標點歸屬與大寫前綴；游標不在尾端時略過尾端標點改寫。
    resetSmartEnglishTestState()
    typeSentence("su3")
    _ = triageKey(":")
    #expect(testHandler.smartEnglishContext.trailOwnedPunctuations == ["："])
    _ = triageKey(
      KBEvent.SpecialKey.leftArrow.unicodeScalar.description,
      keyCode: KeyCode.kLeftArrow.rawValue
    )
    #expect(testHandler.assembler.cursor < testHandler.assembler.length)
    #expect(testHandler.smartEnglishContext.trailOwnedPunctuations.isEmpty)
    #expect(testHandler.smartEnglishContext.leadingCapitalLetters.isEmpty)
    // 游標位於中間時，`sanitizedChinesePrefixForSmartEnglish` 不得改寫位於組字區最尾端的全形標點。
    #expect(
      testHandler.sanitizedChinesePrefixForSmartEnglish("你：", trail: [":", "/"]) == "你："
    )
    // Home / End 移動游標亦清理暫態。
    testHandler.smartEnglishContext.leadingCapitalLetters = "D"
    _ = triageKey(KBEvent.SpecialKey.home.unicodeScalar.description, keyCode: KeyCode.kHome.rawValue)
    #expect(testHandler.smartEnglishContext.leadingCapitalLetters.isEmpty)
    testHandler.smartEnglishContext.leadingCapitalLetters = "D"
    _ = triageKey(KBEvent.SpecialKey.end.unicodeScalar.description, keyCode: KeyCode.kEnd.rawValue)
    #expect(testHandler.smartEnglishContext.leadingCapitalLetters.isEmpty)

    // 5. 九宮格數字鍵不記入 `keyTrail`（例：`cd` 後按九宮格 `4` 不得拼成內建詞 `cd4`）。
    let savedNumPadBehavior = testHandler.prefs.numPadCharInputBehavior
    defer { testHandler.prefs.numPadCharInputBehavior = savedNumPadBehavior }
    testHandler.prefs.numPadCharInputBehavior = 2
    resetSmartEnglishTestState()
    _ = triageKey("c")
    _ = triageKey("d")
    // KeyCode 86 為 macOS 九宮格數字鍵 `4`（`arrNumpadKeyCodes` 成員）。
    _ = triageKey("4", keyCode: 86, flags: [.numericPad])
    #expect(!testHandler.isSmartEnglishModeActive)
    #expect(testHandler.smartEnglishKeyTrail == ["c", "d"])

    // 6. 別名標點鍵：即使 `insertedKey` 後綴與 `lastKey` 不同，仍能可靠移除本拍記錄的按鍵。
    resetSmartEnglishTestState()
    let aliasSignal = KBEvent.KeyEventData(flags: [], chars: "<").asEvent
    _ = testHandler.handleSmartEnglishChineseModeInput(input: aliasSignal)
    #expect(testHandler.smartEnglishKeyTrail == ["<"])
    #expect(testHandler.smartEnglishConsecutiveTypingErrors == 1)
    testHandler.noteSmartEnglishTrailOwnedInsertion(
      insertedKey: "_punctuation_Standard_alias_comma",
      displayedCharacter: "，"
    )
    #expect(testHandler.smartEnglishKeyTrail.isEmpty)
    #expect(testHandler.smartEnglishConsecutiveTypingErrors == 0)
    #expect(testHandler.smartEnglishContext.trailOwnedPunctuations == ["，"])

    // 7. `typingMode == .bopomofoKeyblock` 閘門：雙拼／磁帶／拼音皆排除。
    let savedPinyin = testHandler.prefs.pinyinTypingEnabled
    let savedDualpin = testHandler.prefs.dualpinEnabledForPinyinTyping
    let savedCassette = testHandler.prefs.cassetteEnabled
    defer {
      testHandler.prefs.pinyinTypingEnabled = savedPinyin
      testHandler.prefs.dualpinEnabledForPinyinTyping = savedDualpin
      testHandler.prefs.cassetteEnabled = savedCassette
      testHandler.ensureKeyboardParser()
    }
    testHandler.prefs.pinyinTypingEnabled = true
    testHandler.prefs.dualpinEnabledForPinyinTyping = true
    testHandler.ensureKeyboardParser()
    #expect(testHandler.typingMode == .DualPin)
    #expect(!testHandler.isSmartEnglishAutoSwitchApplicable)

    testHandler.prefs.dualpinEnabledForPinyinTyping = false
    testHandler.prefs.pinyinTypingEnabled = false
    testHandler.prefs.cassetteEnabled = true
    testHandler.ensureKeyboardParser()
    #expect(testHandler.typingMode == .cassette)
    #expect(!testHandler.isSmartEnglishAutoSwitchApplicable)
    _ = testSession
  }

  // MARK: - 效能基準測試（10,000 次分析）

  @Test
  func test_SES068_TrailAnalyzerPerformanceBenchmark10000Iterations() throws {
    let trails: [[String]] = [
      ["s", "u", "3"],
      ["c", "l", "k"],
      ["d", "o", "c", "s"],
      ["h", "t", "t", "p", "s", ":", "/", "/"],
      ["c", "d", "c", "d", "c", "d"],
    ]
    // 預熱 128 格查表快取與 SyllableIndex。
    _ = SmartEnglishTrailAnalyzer.analyze(keyTrail: trails[0], parser: .ofDachen)

    let start = ProcessInfo.processInfo.systemUptime
    var totalViolations = 0
    for i in 0 ..< 10_000 {
      let analysis = SmartEnglishTrailAnalyzer.analyze(
        keyTrail: trails[i % trails.count],
        parser: .ofDachen
      )
      totalViolations += analysis.violationCount
    }
    let elapsedMS = (ProcessInfo.processInfo.systemUptime - start) * 1_000
    print(String(format: "[SES-BENCH] 10,000 SmartEnglishTrailAnalyzer.analyze iterations: %.2f ms (violations=%d)", elapsedMS, totalViolations))
    #expect(totalViolations > 0)
    // O(1) 靜態查表＋SyllableIndex 應在數十毫秒內完成（保留 2,000 ms 寬鬆門檻以免低負載 CI 誤報）。
    #expect(elapsedMS < 2_000.0, "10,000 iterations took \(elapsedMS) ms")
  }
}
