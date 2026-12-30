// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
@testable import LibVanguard
import Shared
import Testing

// MARK: - 打字履歷（Typing History）× 真實會話管線

extension LibVanguardTestsRoot.InputHandlerTests.Session {
  /// 產生一份專供本次測試使用的打字履歷暫存檔 URL。
  private func makeTypingHistoryTempURL() -> URL {
    URL(fileURLWithPath: NSTemporaryDirectory())
      .appendingPathComponent("vChewing_typing-history-\(UUID().uuidString).jsonl")
  }

  private func tearDownTypingHistory(from url: URL) {
    TypingHistoryLogger.shared.flush()
    testHandler.prefs.recordTypingHistory = false
    testSession.host.typingHistoryDataURL = { nil }
    try? FileManager.default.removeItem(at: url)
  }

  @Test
  func test_TH01_TypingHistoryRecordsCommittedComposition() throws {
    let tempURL = makeTypingHistoryTempURL()
    defer { tearDownTypingHistory(from: tempURL) }

    resetToAbortionAndClear()
    prepareBasicComposition(sequence: "dk ru4") // 科技
    #expect(testSession.state.displayedText == "科技")

    testHandler.prefs.spaceKeyBehaviorAgainstICB = 0 // 空格鍵用於遞交。
    testHandler.prefs.recordTypingHistory = true
    testSession.host.typingHistoryDataURL = { tempURL }

    testClientProxy.clear()
    press(.spaceEvent)
    #expect(testClientProxy.committedText.hasPrefix("科技"))

    TypingHistoryLogger.shared.flush()

    let content = try String(contentsOf: tempURL, encoding: .utf8)
    let lines = content.split(whereSeparator: \.isNewline).map(String.init)
    #expect(lines.count == 1, "實際內容：\(content)")
    let line = try #require(lines.first)
    let lineData = try #require(line.data(using: .utf8))
    let entry = try JSONDecoder().decode(TypingHistoryLogger.Entry.self, from: lineData)
    #expect(entry.text == "科技")
    #expect(entry.reading == "ㄎㄜ-ㄐㄧˋ")
    #expect(entry.mode == "cht")
    #expect(entry.timestamp > 0)
  }

  @Test
  func test_TH02_TypingHistoryIsOffByDefault() throws {
    let tempURL = makeTypingHistoryTempURL()
    defer { tearDownTypingHistory(from: tempURL) }

    resetToAbortionAndClear()
    prepareBasicComposition(sequence: "dk ru4") // 科技
    #expect(testSession.state.displayedText == "科技")

    testHandler.prefs.spaceKeyBehaviorAgainstICB = 0
    testHandler.prefs.recordTypingHistory = false
    testSession.host.typingHistoryDataURL = { tempURL }

    testClientProxy.clear()
    press(.spaceEvent)
    #expect(testClientProxy.committedText.hasPrefix("科技"))

    TypingHistoryLogger.shared.flush()
    #expect(!FileManager.default.fileExists(atPath: tempURL.path))
  }

  @Test
  func test_TH03_TypingHistoryRapidRecordsPreserveOrderAndCleanJSONL() throws {
    let tempURL = makeTypingHistoryTempURL()
    defer { tearDownTypingHistory(from: tempURL) }

    let totalRecords = 200
    let modes: [Shared.InputMode] = [.imeModeCHT, .imeModeCHS, .imeModeNULL]
    let expectedModeTags = ["cht", "chs", "null"]
    let baseTimestamp = 1_700_000_000.0

    let enqueueStart = ProcessInfo.processInfo.systemUptime
    for index in 0 ..< totalRecords {
      let mode = modes[index % modes.count]
      // 包含引號、反斜線與換行字元，驗證每筆記錄經 JSON 轉義後仍嚴格維持單行 JSONL。
      TypingHistoryLogger.shared.record(
        mode: mode,
        reading: "ㄎㄜ-ㄐㄧˋ-\(index)",
        text: "詞彙\"\(index)\\\n測試",
        to: tempURL,
        timestamp: baseTimestamp + Double(index)
      )
    }
    let enqueueElapsed = ProcessInfo.processInfo.systemUptime - enqueueStart
    // 僅排入背景序列佇列，不應在呼叫執行緒同步阻塞磁碟寫入。
    #expect(enqueueElapsed < 1.0, "排入 \(totalRecords) 筆耗時過長：\(enqueueElapsed) 秒")

    TypingHistoryLogger.shared.flush()

    let content = try String(contentsOf: tempURL, encoding: .utf8)
    #expect(content.hasSuffix("\n"))
    let rawLines = content.components(separatedBy: "\n")
    #expect(rawLines.count == totalRecords + 1)
    #expect(rawLines.last == "")

    let decoder = JSONDecoder()
    for index in 0 ..< totalRecords {
      let line = rawLines[index]
      #expect(!line.isEmpty)
      let lineData = try #require(line.data(using: .utf8))
      let entry = try decoder.decode(TypingHistoryLogger.Entry.self, from: lineData)
      #expect(entry.timestamp == baseTimestamp + Double(index))
      #expect(entry.mode == expectedModeTags[index % expectedModeTags.count])
      #expect(entry.reading == "ㄎㄜ-ㄐㄧˋ-\(index)")
      #expect(entry.text == "詞彙\"\(index)\\\n測試")
    }
  }

  @Test
  func test_TH04_TypingHistorySkipsInvalidInputsAndSurvivesWriteFailure() throws {
    let tempURL = makeTypingHistoryTempURL()
    let tempDirURL = URL(fileURLWithPath: NSTemporaryDirectory())
      .appendingPathComponent("vChewing_typing-history-dir-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDirURL, withIntermediateDirectories: true)
    defer {
      tearDownTypingHistory(from: tempURL)
      try? FileManager.default.removeItem(at: tempDirURL)
    }

    // 1. nil URL、空讀音、空文字皆應略過且不建檔。
    TypingHistoryLogger.shared.record(mode: .imeModeCHT, reading: "ㄎㄜ", text: "科", to: nil)
    TypingHistoryLogger.shared.record(mode: .imeModeCHT, reading: "", text: "科", to: tempURL)
    TypingHistoryLogger.shared.record(mode: .imeModeCHT, reading: "ㄎㄜ", text: "", to: tempURL)
    TypingHistoryLogger.shared.flush()
    #expect(!FileManager.default.fileExists(atPath: tempURL.path))

    // 2. 寫入失敗（目標為既有資料夾）不得拋錯或崩潰，且後續正常寫入仍須成功。
    TypingHistoryLogger.shared.record(
      mode: .imeModeCHT,
      reading: "ㄎㄜ",
      text: "科",
      to: tempDirURL,
      timestamp: 1_700_000_001.0
    )
    TypingHistoryLogger.shared.record(
      mode: .imeModeCHS,
      reading: "ㄎㄜ-ㄐㄧˋ",
      text: "科技",
      to: tempURL,
      timestamp: 1_700_000_002.0
    )
    TypingHistoryLogger.shared.flush()

    let content = try String(contentsOf: tempURL, encoding: .utf8)
    let lines = content.split(whereSeparator: \.isNewline).map(String.init)
    #expect(lines.count == 1)
    let entry = try JSONDecoder().decode(
      TypingHistoryLogger.Entry.self,
      from: #require(lines.first?.data(using: .utf8))
    )
    #expect(entry.mode == "chs")
    #expect(entry.reading == "ㄎㄜ-ㄐㄧˋ")
    #expect(entry.text == "科技")
    #expect(entry.timestamp == 1_700_000_002.0)
  }

  @Test
  func test_TH05_TypingHistoryMultipleSessionCommitsPreserveChronologicalOrder() throws {
    let tempURL = makeTypingHistoryTempURL()
    defer { tearDownTypingHistory(from: tempURL) }

    testHandler.prefs.spaceKeyBehaviorAgainstICB = 0
    testHandler.prefs.recordTypingHistory = true
    testSession.host.typingHistoryDataURL = { tempURL }

    let sequences: [(keys: String, expectedReading: String)] = [
      ("dk ru4", "ㄎㄜ-ㄐㄧˋ"),
      ("5j/ jp6", "ㄓㄨㄥ-ㄨㄣˊ"),
      ("el dk ", "ㄍㄠ-ㄎㄜ"),
    ]

    var expectedTexts: [String] = []
    for item in sequences {
      resetToAbortionAndClear()
      prepareBasicComposition(sequence: item.keys)
      let displayed = testSession.state.displayedText
      #expect(!displayed.isEmpty)
      expectedTexts.append(displayed)
      testClientProxy.clear()
      press(.spaceEvent)
      #expect(testClientProxy.committedText.hasPrefix(displayed))
    }

    // 多次 flush（含佇列已空）應安全冪等。
    TypingHistoryLogger.shared.flush()
    TypingHistoryLogger.shared.flush()

    let content = try String(contentsOf: tempURL, encoding: .utf8)
    let lines = content.split(whereSeparator: \.isNewline).map(String.init)
    #expect(lines.count == sequences.count, "實際內容：\(content)")

    let decoder = JSONDecoder()
    var previousTimestamp = 0.0
    for (index, line) in lines.enumerated() {
      let entry = try decoder.decode(
        TypingHistoryLogger.Entry.self,
        from: #require(line.data(using: .utf8))
      )
      #expect(entry.mode == "cht")
      #expect(entry.reading == sequences[index].expectedReading)
      #expect(entry.text == expectedTexts[index])
      #expect(entry.timestamp >= previousTimestamp)
      previousTimestamp = entry.timestamp
    }
  }

  @Test
  func test_TH06_TypingHistoryConcurrentProducersProduceCleanJSONL() throws {
    let tempURL = makeTypingHistoryTempURL()
    defer { tearDownTypingHistory(from: tempURL) }

    let workerCount = 4
    let perWorker = 50
    let group = DispatchGroup()
    for worker in 0 ..< workerCount {
      group.enter()
      Thread.detachNewThread {
        defer { group.leave() }
        for index in 0 ..< perWorker {
          TypingHistoryLogger.shared.record(
            mode: .imeModeCHT,
            reading: "w\(worker)-\(index)",
            text: "詞-\(worker)-\(index)",
            to: tempURL,
            timestamp: Double(worker * 1_000 + index)
          )
        }
      }
    }
    let finished = group.wait(timeout: .now() + 30)
    #expect(finished == .success)

    TypingHistoryLogger.shared.flush()

    let content = try String(contentsOf: tempURL, encoding: .utf8)
    let rawLines = content.components(separatedBy: "\n")
    #expect(rawLines.count == workerCount * perWorker + 1)
    #expect(rawLines.last == "")

    let decoder = JSONDecoder()
    var seenReadings: Set<String> = []
    var lastIndexByWorker = [Int](repeating: -1, count: workerCount)
    for line in rawLines.dropLast() {
      let entry = try decoder.decode(
        TypingHistoryLogger.Entry.self,
        from: #require(line.data(using: .utf8))
      )
      #expect(seenReadings.insert(entry.reading).inserted)
      let parts = entry.reading.dropFirst().split(separator: "-")
      #expect(parts.count == 2)
      let worker = try #require(Int(parts[0]))
      let index = try #require(Int(parts[1]))
      #expect(index > lastIndexByWorker[worker])
      lastIndexByWorker[worker] = index
    }
    #expect(seenReadings.count == workerCount * perWorker)
  }
}
