import Foundation
import ServiceManagement
import SwiftUI
import CodexQuotaCore

enum QuotaRefreshInterval: Int, CaseIterable, Hashable, Identifiable {
    case followCodex = 0
    case thirtySeconds = 30
    case oneMinute = 60
    case threeMinutes = 180
    case fiveMinutes = 300
    case tenMinutes = 600

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .followCodex:
            return "跟随 Codex（智能）"
        case .thirtySeconds:
            return "30 秒"
        case .oneMinute:
            return "1 分钟"
        case .threeMinutes:
            return "3 分钟"
        case .fiveMinutes:
            return "5 分钟"
        case .tenMinutes:
            return "10 分钟"
        }
    }

    var fallbackSeconds: UInt64 {
        self == .followCodex ? 30 : UInt64(rawValue)
    }

    var detail: String {
        self == .followCodex ? "有 Codex 通知时立即更新，无通知时 30 秒兜底" : "每次读取间隔：\(title)"
    }
}

@MainActor
final class QuotaStore: ObservableObject {
    @Published private(set) var snapshot: CodexQuotaSnapshot?
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var isUsingCache = false
    @Published private(set) var lastUpdated: Date?
    @Published private(set) var autoRefreshEnabled: Bool
    @Published private(set) var refreshInterval: QuotaRefreshInterval
    @Published private(set) var launchAtLoginEnabled: Bool
    @Published private(set) var launchAtLoginMessage: String?
    @Published private(set) var history: [CodexQuotaHistoryPoint] = []

    private let cacheKey = "codex-quota-menu.last-successful-snapshot"
    private let historyKey = "codex-quota-menu.usage-history"
    private let refreshIntervalKey = "codex-quota-menu.refresh-interval"
    private let client: CodexAppServerClient
    private var pollingTask: Task<Void, Never>?

    init() {
        self.client = CodexAppServerClient()
        self.autoRefreshEnabled = UserDefaults.standard.object(forKey: "codex-quota-menu.auto-refresh") as? Bool ?? true
        let savedInterval = UserDefaults.standard.object(forKey: refreshIntervalKey) as? Int ?? QuotaRefreshInterval.followCodex.rawValue
        self.refreshInterval = QuotaRefreshInterval(rawValue: savedInterval) ?? .followCodex
        self.launchAtLoginEnabled = SMAppService.mainApp.status == .enabled
        self.client.onRateLimitsUpdated = { [weak self] response in
            self?.applyRateLimitsUpdate(response)
        }
        self.client.onAccountUpdated = { [weak self] _ in
            // account/updated only identifies the new account/workspace. It
            // does not carry quota windows, so read the fresh Team/Plus/Free
            // limits immediately instead of waiting for the next poll.
            Task { @MainActor [weak self] in
                await self?.refresh()
            }
        }
        loadHistory()
        loadCachedSnapshot()
        startPolling()
    }

    deinit {
        pollingTask?.cancel()
    }

    var menuBarText: String {
        guard let snapshot else {
            return isLoading ? "Codex …" : "Codex —"
        }

        if snapshot.planType?.lowercased() == "free" {
            let remainingWindow = snapshot.otherWindow ?? snapshot.fiveHour ?? snapshot.weekly
            if let remainingWindow {
                return "Free · \(remainingWindow.remainingPercent)%"
            }
            return "Free"
        }

        var values: [String] = []
        if let fiveHour = snapshot.fiveHour {
            values.append("5h \(fiveHour.remainingPercent)%")
        }
        if let weekly = snapshot.weekly {
            values.append("周 \(weekly.remainingPercent)%")
        }
        if let otherWindow = snapshot.otherWindow {
            values.append("\(otherWindow.shortDisplayTitle) \(otherWindow.remainingPercent)%")
        }

        let summary = values.joined(separator: " · ")
        if snapshot.fiveHour == nil,
           let planType = snapshot.planType?.trimmingCharacters(in: .whitespacesAndNewlines),
           !planType.isEmpty {
            return summary.isEmpty ? planType.capitalized : "\(planType.capitalized) · \(summary)"
        }
        return summary.isEmpty ? "Codex —" : summary
    }

    var chartWindow: CodexRateLimitWindow? {
        snapshot?.fiveHour ?? snapshot?.weekly ?? snapshot?.otherWindow
    }

    var chartPoints: [CodexQuotaHistoryPoint] {
        guard let chartWindow else { return [] }
        return history.filter {
            $0.windowDurationMins == chartWindow.windowDurationMins
                && $0.resetsAt == chartWindow.resetsAt
        }
    }

    func refresh() async {
        guard !isLoading else { return }

        isLoading = true
        errorMessage = nil

        do {
            let newSnapshot = try await client.fetchQuotaSnapshot()
            applySnapshot(newSnapshot)
        } catch {
            errorMessage = error.localizedDescription
        }

        isLoading = false
    }

    func setAutoRefresh(_ enabled: Bool) {
        autoRefreshEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: "codex-quota-menu.auto-refresh")

        pollingTask?.cancel()
        pollingTask = nil
        if enabled {
            startPolling()
        }
    }

    func setRefreshInterval(_ interval: QuotaRefreshInterval) {
        refreshInterval = interval
        UserDefaults.standard.set(interval.rawValue, forKey: refreshIntervalKey)

        pollingTask?.cancel()
        pollingTask = nil
        if autoRefreshEnabled {
            startPolling()
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLoginEnabled = SMAppService.mainApp.status == .enabled
            launchAtLoginMessage = launchAtLoginEnabled == enabled ? nil : "请到系统设置的登录项中确认。"
        } catch {
            launchAtLoginEnabled = SMAppService.mainApp.status == .enabled
            launchAtLoginMessage = error.localizedDescription
        }
    }

    func stop() {
        pollingTask?.cancel()
        pollingTask = nil
        client.stop()
    }

    private func startPolling() {
        guard autoRefreshEnabled, pollingTask == nil else { return }

        pollingTask = Task { [weak self] in
            guard let self else { return }

            await self.refresh()

            while !Task.isCancelled {
                do {
                    let delay = self.refreshInterval.fallbackSeconds * 1_000_000_000
                    try await Task.sleep(nanoseconds: delay)
                } catch {
                    break
                }

                guard !Task.isCancelled, self.autoRefreshEnabled else { break }
                await self.refresh()
            }
        }
    }

    private func applyRateLimitsUpdate(_ response: CodexRateLimitsResponse) {
        guard autoRefreshEnabled,
              let updatedSnapshot = try? CodexQuotaSnapshot(response: response, fetchedAt: Date())
        else {
            return
        }
        applySnapshot(updatedSnapshot)
    }

    private func applySnapshot(_ newSnapshot: CodexQuotaSnapshot) {
        snapshot = newSnapshot
        lastUpdated = newSnapshot.fetchedAt
        isUsingCache = false
        errorMessage = nil
        recordHistory(for: newSnapshot)
        saveCachedSnapshot(newSnapshot)
    }

    private func loadCachedSnapshot() {
        guard let data = UserDefaults.standard.data(forKey: cacheKey),
              let cachedSnapshot = try? JSONDecoder().decode(CodexQuotaSnapshot.self, from: data)
        else {
            return
        }

        snapshot = cachedSnapshot
        lastUpdated = cachedSnapshot.fetchedAt
        isUsingCache = true
    }

    private func saveCachedSnapshot(_ snapshot: CodexQuotaSnapshot) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        UserDefaults.standard.set(data, forKey: cacheKey)
    }

    private func loadHistory() {
        guard let data = UserDefaults.standard.data(forKey: historyKey),
              let savedHistory = try? JSONDecoder().decode([CodexQuotaHistoryPoint].self, from: data)
        else {
            return
        }
        history = savedHistory.sorted { $0.timestamp < $1.timestamp }
    }

    private func recordHistory(for snapshot: CodexQuotaSnapshot) {
        let windows = [snapshot.fiveHour, snapshot.weekly, snapshot.otherWindow].compactMap { $0 }
        guard !windows.isEmpty else {
            return
        }

        var updatedHistory = history
        let minuteBucket = Int64(snapshot.fetchedAt.timeIntervalSince1970 / 60)

        for window in windows {
            let point = CodexQuotaHistoryPoint(
                timestamp: snapshot.fetchedAt,
                usedPercent: window.clampedUsedPercent,
                windowDurationMins: window.windowDurationMins,
                resetsAt: window.resetsAt,
                modelSlug: snapshot.modelSlug
            )

            if let index = updatedHistory.lastIndex(where: {
                $0.windowDurationMins == point.windowDurationMins
                    && $0.resetsAt == point.resetsAt
                    && Int64($0.timestamp.timeIntervalSince1970 / 60) == minuteBucket
            }) {
                updatedHistory[index] = point
            } else {
                updatedHistory.append(point)
            }
        }

        let now = snapshot.fetchedAt
        updatedHistory = updatedHistory.filter { item in
            let duration = TimeInterval(item.windowDurationMins ?? 10080) * 60
            return item.timestamp >= now.addingTimeInterval(-duration)
        }
        history = updatedHistory.sorted { $0.timestamp < $1.timestamp }
        if let data = try? JSONEncoder().encode(history) {
            UserDefaults.standard.set(data, forKey: historyKey)
        }
    }
}
