// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Dispatch
import Foundation
import Shared

// MARK: - TypingHistoryLogger

/// 「打字履歷」記錄器。
///
/// 用途：把「中文模式下、使用者實際遞交給客體」的每一筆組字結果，以 JSON Lines
/// （每行一筆 JSON）追加寫入單一檔案，供離線詞頻統計與選字策略分析。
///
/// 設計要點：
/// - 由 `UserDef.kRecordTypingHistory` 把守（預設關閉）；呼叫端負責判斷，本類別不讀偏好。
/// - 檔案位置由 `SessionHost.typingHistoryDataURL` 注入；未設定時本類別不做任何事。
/// - JSON 編碼與磁碟寫入皆在專屬序列背景佇列上執行，絕不阻塞主執行緒；
///   同一佇列內重複使用單一 `JSONEncoder` 實例，避免每次遞交重複配置亦無競態。
/// - 不使用 Swift Concurrency（零 `libswift_Concurrency` 參考），維持 macOS 10.9 / Swift 5.10 相容。
/// - 寫入失敗一律靜默（僅留 log），不得干擾打字流程。
/// - 內容不含客體 App 資訊；英數模式或其他無讀音的遞交也一律不記（由呼叫端把守）。
public final class TypingHistoryLogger: @unchecked Sendable {
  // MARK: Lifecycle

  nonisolated private init() {
    let queue = Self.makeQueue()
    queue.setSpecific(key: Self.queueKey, value: Self.queueIdentifier)
    self.queue = queue
  }

  // MARK: Public

  /// 行程共用的記錄器。
  nonisolated public static let shared = TypingHistoryLogger()

  /// 單筆打字履歷記錄。
  #if compiler(>=6.2)
    nonisolated public struct Entry: Codable, Sendable {
      // MARK: Lifecycle

      public init(timestamp: Double, mode: String, reading: String, text: String) {
        self.timestamp = timestamp
        self.mode = mode
        self.reading = reading
        self.text = text
      }

      // MARK: Public

      /// Unix 時間戳（秒）。
      public let timestamp: Double
      /// 輸入模式：`chs` / `cht` / `null`。
      public let mode: String
      /// 讀音：該次組字結果各節點的讀音，以「-」相連。
      public let reading: String
      /// 實際遞交給客體的文字。
      public let text: String

      // MARK: Private

      private enum CodingKeys: String, CodingKey {
        case timestamp = "ts"
        case mode, reading, text
      }
    }
  #else
    public struct Entry: Codable, Sendable {
      // MARK: Lifecycle

      public init(timestamp: Double, mode: String, reading: String, text: String) {
        self.timestamp = timestamp
        self.mode = mode
        self.reading = reading
        self.text = text
      }

      // MARK: Public

      /// Unix 時間戳（秒）。
      public let timestamp: Double
      /// 輸入模式：`chs` / `cht` / `null`。
      public let mode: String
      /// 讀音：該次組字結果各節點的讀音，以「-」相連。
      public let reading: String
      /// 實際遞交給客體的文字。
      public let text: String

      // MARK: Private

      private enum CodingKeys: String, CodingKey {
        case timestamp = "ts"
        case mode, reading, text
      }
    }
  #endif

  /// 記錄一筆打字履歷。
  ///
  /// 實際的 JSON 編碼與磁碟寫入皆派送至專屬序列背景佇列，本呼叫不阻塞呼叫端。
  /// - Parameters:
  ///   - mode: 當前輸入模式。
  ///   - reading: 該次組字結果的讀音。
  ///   - text: 實際遞交給客體的文字。
  ///   - fileURL: 目標檔案；為 nil 或內容不完整時不記錄。
  ///   - timestamp: 時間戳（秒）；預設為當下時間。
  nonisolated public func record(
    mode: Shared.InputMode,
    reading: String,
    text: String,
    to fileURL: URL?,
    timestamp: Double = Date().timeIntervalSince1970
  ) {
    guard let fileURL, !reading.isEmpty, !text.isEmpty else { return }
    let entry = Entry(
      timestamp: timestamp,
      mode: Self.modeTag(for: mode),
      reading: reading,
      text: text
    )
    queue.async {
      self.write(entry: entry, to: fileURL)
    }
  }

  /// 等待背景佇列上所有已排入的寫入作業完成。
  ///
  /// 供單元測試與行程結束前同步收尾使用；輸入事件鏈路不得呼叫。
  /// 若呼叫端已在寫入佇列本身上則直接返回，避免自我死鎖。
  nonisolated public func flush() {
    guard DispatchQueue.getSpecific(key: Self.queueKey) != Self.queueIdentifier else { return }
    queue.sync {}
  }

  /// 將單筆記錄編碼成 JSON 行（不含換行字元）。
  nonisolated public static func encode(_ entry: Entry) -> String? {
    guard let data = try? JSONEncoder().encode(entry) else { return nil }
    return String(data: data, encoding: .utf8)
  }

  /// 輸入模式於記錄當中的標籤。
  nonisolated public static func modeTag(for mode: Shared.InputMode) -> String {
    switch mode {
    case .imeModeCHS: return "chs"
    case .imeModeCHT: return "cht"
    case .imeModeNULL: return "null"
    }
  }

  // MARK: Private

  nonisolated private static let queueKey = DispatchSpecificKey<UInt8>()
  nonisolated private static let queueIdentifier: UInt8 = 1

  /// 專屬序列寫入佇列（所有編碼與檔案 I/O 皆在此佇列上依序執行）。
  nonisolated private let queue: DispatchQueue

  /// 單一快取的 JSONEncoder 實例；一律僅於 `queue` 內存取，無競態亦免於每次遞交重複配置。
  nonisolated private let encoder = JSONEncoder()

  nonisolated private static func makeQueue() -> DispatchQueue {
    #if canImport(Darwin)
      if #available(macOS 10.10, *) {
        return DispatchQueue(label: "org.vChewing.TypingHistoryLogger", qos: .utility)
      }
      return DispatchQueue(label: "org.vChewing.TypingHistoryLogger")
    #else
      return DispatchQueue(label: "org.vChewing.TypingHistoryLogger", qos: .utility)
    #endif
  }

  /// 於序列背景佇列上將單筆記錄編碼並追加寫入目標檔；任何失敗皆只留 log。
  nonisolated private func write(entry: Entry, to fileURL: URL) {
    guard var lineData = try? encoder.encode(entry) else { return }
    lineData.append(0x0A) // '\n'
    let fileManager = FileManager.default
    do {
      let folderURL = fileURL.deletingLastPathComponent()
      if !fileManager.fileExists(atPath: folderURL.path) {
        try fileManager.createDirectory(at: folderURL, withIntermediateDirectories: true)
      }
      if !fileManager.fileExists(atPath: fileURL.path) {
        _ = fileManager.createFile(atPath: fileURL.path, contents: nil)
      }
      let handle = try FileHandle(forWritingTo: fileURL)
      defer { try? handle.closeTheFile() }
      _ = try? handle.seekToEOF()
      try handle.writeData(lineData)
    } catch {
      Self.logWriteFailure("TypingHistory: Unable to append record. Details: \(error)")
    }
  }

  /// 非隔離的偵錯日誌寫出，沿用 `vCLog` 的輸出門檻但避免自背景佇列跨回 MainActor。
  nonisolated private static func logWriteFailure(_ message: String) {
    if OSUtils.isRunningUnitTests {
      let hasTestFilter = ProcessInfo.processInfo.arguments.contains {
        $0.hasPrefix("--filter") || $0.hasPrefix("--skip") || $0.hasPrefix("-XCTest")
      }
      guard hasTestFilter else { return }
    }
    guard OSUtils.defaultsStore.bool(forKey: "_DebugMode") else { return }
    OSUtils.consoleLog("vChewingDebug: \(message)")
  }
}
