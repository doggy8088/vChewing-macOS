// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit
import Arimitsu
import OSFrameworkImpl
import Shared
import Testing

@testable import SettingsUI

// MARK: - ClientManagerBuiltInRuleTests

@Suite(.serialized)
final class ClientManagerBuiltInRuleTests {
  // MARK: Lifecycle

  init() {
    OSUtils.defaultsStore = InMemoryDefaultsStore()
    OSUtils.isRunningUnitTests = true
    UserDef.resetAll()
  }

  deinit {
    OSUtils.isRunningUnitTests = false
  }

  // MARK: Internal

  @Test
  func testBuiltInRuleTogglePersistsAndRefreshesSession() throws {
    let oldHost = SettingsUIHost.shared
    defer { SettingsUIHost.shared = oldHost }
    var refreshCount = 0
    let host = SettingsUIHost()
    host.refreshClientTraits = { refreshCount += 1 }
    SettingsUIHost.shared = host

    let entry = try #require(ClientManagerSupport.builtInEntries().first)
    #expect(entry.id == "#BuiltinRule:ai.opencode.desktop")
    #expect(ClientManagerSupport.isBuiltInRuleEnabled(entry.id))
    let lineEntry = try #require(
      ClientManagerSupport.builtInEntries().first {
        $0.id == "#BuiltinRule:jp.naver.line.mac"
      }
    )
    #expect(ClientManagerSupport.versionRangeSummary(for: lineEntry.match) == "< 26.7.0")
    #expect(lineEntry.traits.forcePopupCompositionBuffer)
    #expect(!lineEntry.traits.retainMarkedTextOnIntermediateCommit)

    ClientManagerSupport.setBuiltInRule(entry.id, enabled: false)
    #expect(!ClientManagerSupport.isBuiltInRuleEnabled(entry.id))
    #expect(PrefMgr.shared.clientManagerDisabledBuiltInRuleIDs == [entry.id])
    #expect(refreshCount == 1)

    ClientManagerSupport.setBuiltInRule(entry.id, enabled: false)
    #expect(PrefMgr.shared.clientManagerDisabledBuiltInRuleIDs == [entry.id])

    ClientManagerSupport.setBuiltInRule(entry.id, enabled: true)
    #expect(ClientManagerSupport.isBuiltInRuleEnabled(entry.id))
    #expect(PrefMgr.shared.clientManagerDisabledBuiltInRuleIDs.isEmpty)
  }

  @Test
  func testCocoaBuiltInRulesSheetHasSwitchColumnAndToggles() throws {
    let oldHost = SettingsUIHost.shared
    defer { SettingsUIHost.shared = oldHost }
    var refreshCount = 0
    let host = SettingsUIHost()
    host.refreshClientTraits = { refreshCount += 1 }
    SettingsUIHost.shared = host

    _ = NSApplication.shared
    let sheet = ClientBuiltInRulesSheetCocoa()
    let window = try #require(sheet.window)
    #expect(window.title == "i18n:ClientManager.BuiltInRules".i18n)
    let content = try #require(window.contentView)
    content.layoutSubtreeIfNeeded()
    let table = sheet.table
    table.layoutSubtreeIfNeeded()
    let entry = try #require(ClientManagerSupport.builtInEntries().first)
    #expect(table.numberOfColumns == 4)
    #expect(table.numberOfRows == ClientManagerSupport.builtInEntries().count)
    let switchColumn = try #require(table.tableColumns.first)
    #expect(switchColumn.width == 44)
    #expect(switchColumn.minWidth == 44)
    #expect(switchColumn.maxWidth == 44)
    let idCell = try #require(table.view(atColumn: 1, row: 0, makeIfNecessary: true))
    let idTexts = Set(Self.allTextFields(in: idCell).map(\.stringValue))
    #expect(idTexts.contains(entry.id))
    #expect(idTexts.contains(entry.match.bundleIdentifier))

    let toggle = try #require(Self.firstSwitch(in: table, row: 0))
    #expect(toggle.isOn)
    #expect(toggle.accessibilityLabelText == entry.id)
    toggle.mouseDown(with: Self.mouseDownEvent())
    #expect(PrefMgr.shared.clientManagerDisabledBuiltInRuleIDs == [entry.id])
    #expect(refreshCount == 1)

    table.layoutSubtreeIfNeeded()
    let refreshedToggle = try #require(Self.firstSwitch(in: table, row: 0))
    #expect(!refreshedToggle.isOn)
    refreshedToggle.mouseDown(with: Self.mouseDownEvent())
    #expect(PrefMgr.shared.clientManagerDisabledBuiltInRuleIDs.isEmpty)
    #expect(refreshCount == 2)
  }

  // MARK: Private

  private static func allTextFields(in view: NSView) -> [NSTextField] {
    var result: [NSTextField] = []
    if let field = view as? NSTextField { result.append(field) }
    for subview in view.subviews {
      result.append(contentsOf: allTextFields(in: subview))
    }
    return result
  }

  private static func firstSwitch(in table: NSTableView, row: Int) -> AKSwitch? {
    guard let cell = table.view(atColumn: 0, row: row, makeIfNecessary: true) else { return nil }
    func search(_ view: NSView) -> AKSwitch? {
      if let toggle = view as? AKSwitch { return toggle }
      for subview in view.subviews {
        if let toggle = search(subview) { return toggle }
      }
      return nil
    }
    return search(cell)
  }

  private static func mouseDownEvent() -> NSEvent {
    NSEvent.mouseEvent(
      with: .leftMouseDown,
      location: .zero,
      modifierFlags: [],
      timestamp: 0,
      windowNumber: 0,
      context: nil,
      eventNumber: 0,
      clickCount: 1,
      pressure: 1
    )!
  }
}
