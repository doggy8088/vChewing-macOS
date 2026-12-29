// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import Foundation

// MARK: - ClientManagerSupport

/// Client Manager（SwiftUI 與 Cocoa 兩套介面）共用之規則讀寫、驗證與摘要工具。
public enum ClientManagerSupport {
  public static func loadRules() -> [ClientTraitRule] {
    guard let decoded = ClientRuleSet.decode(jsonString: PrefMgr.shared.clientTraitRulesJSON)
    else { return [] }
    return decoded.rules
  }

  public static func saveRules(_ rules: [ClientTraitRule]) {
    let cleaned = rules.filter(\.isValid)
    PrefMgr.shared.clientTraitRulesJSON = ClientRuleSet(rules: cleaned).jsonString()
    SettingsUIHost.shared.refreshClientTraits()
  }

  public static func defaultRule(for bundleIdentifier: String, forcePCB: Bool = true) -> ClientTraitRule {
    ClientTraitRule(
      bundleIdentifier: bundleIdentifier,
      traits: forcePCB
        ? ClientTraits(forcePopupCompositionBuffer: true)
        : ClientTraits()
    )
  }

  public static func normalizedOptionalVersion(_ raw: String) -> String? {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
  }

  public static func localizedValidationMessage(for error: ClientRuleValidationError?) -> String? {
    guard let error else { return nil }
    switch error {
    case .emptyBundleIdentifier: return "i18n:ClientManager.Error.EmptyBundleIdentifier".i18n
    case .invalidMinimumVersion: return "i18n:ClientManager.Error.InvalidMinimumVersion".i18n
    case .invalidMaximumVersion: return "i18n:ClientManager.Error.InvalidMaximumVersion".i18n
    case .minimumExceedsMaximum: return "i18n:ClientManager.Error.MinimumExceedsMaximum".i18n
    }
  }

  public static func versionRangeSummary(
    minimumVersion: String?,
    maximumVersion: String?,
    maximumVersionExclusive: Bool = false
  )
    -> String {
    switch (minimumVersion, maximumVersion) {
    case (nil, nil):
      return "i18n:ClientManager.AllVersions".i18n
    case let (minimum?, nil):
      return "≥ \(minimum)"
    case let (nil, maximum?):
      return maximumVersionExclusive ? "< \(maximum)" : "≤ \(maximum)"
    case let (minimum?, maximum?):
      return maximumVersionExclusive ? "\(minimum)…< \(maximum)" : "\(minimum)…\(maximum)"
    }
  }

  public static func versionRangeSummary(for rule: ClientTraitRule) -> String {
    versionRangeSummary(minimumVersion: rule.minimumVersion, maximumVersion: rule.maximumVersion)
  }

  public static func versionRangeSummary(for match: ClientMatch) -> String {
    versionRangeSummary(
      minimumVersion: match.minimumVersion,
      maximumVersion: match.maximumVersion,
      maximumVersionExclusive: match.maximumVersionIsExclusive
    )
  }

  public static func traitsSummary(for traits: ClientTraits) -> String {
    var items: [String] = []
    if traits.retainMarkedTextOnIntermediateCommit {
      items.append("i18n:ClientManager.Trait.RetainMarkedTextOnIntermediateCommit".i18n)
    }
    if traits.forcePopupCompositionBuffer {
      items.append("i18n:ClientManager.Trait.ForcePCB".i18n)
    }
    if traits.disableSegmentedThickUnderline {
      items.append("i18n:ClientManager.Trait.DisableSegmentedThickUnderline".i18n)
    }
    return items.isEmpty ? "—" : items.joined(separator: "、")
  }

  public static func builtInEntries() -> [ClientCompatibilityEntry] {
    ClientCompatibilityCatalog.entries
  }

  public static func disabledBuiltInRuleIDs() -> Set<String> {
    Set(PrefMgr.shared.clientManagerDisabledBuiltInRuleIDs)
  }

  public static func isBuiltInRuleEnabled(_ ruleID: String) -> Bool {
    !disabledBuiltInRuleIDs().contains(ruleID)
  }

  public static func setBuiltInRule(_ ruleID: String, enabled: Bool) {
    let current = PrefMgr.shared.clientManagerDisabledBuiltInRuleIDs
    let updated: [String]
    if enabled {
      updated = current.filter { $0 != ruleID }
    } else if current.contains(ruleID) {
      updated = current
    } else {
      updated = current + [ruleID]
    }
    if updated != current {
      PrefMgr.shared.clientManagerDisabledBuiltInRuleIDs = updated
    }
    SettingsUIHost.shared.refreshClientTraits()
  }

  public static func upserting(
    _ rule: ClientTraitRule, into rules: [ClientTraitRule], replacingIndex: Int?
  )
    -> [ClientTraitRule] {
    var result = rules
    if let replacingIndex, result.indices.contains(replacingIndex) {
      result[replacingIndex] = rule
    } else {
      result.append(rule)
    }
    return result
  }
}
