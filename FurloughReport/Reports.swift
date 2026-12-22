import DeviceActivity
import ExtensionKit
import SwiftUI

struct RankSlot: Sendable {
    var position: Int
    var item: Recommendation?
    var entry: UsageEntry?
    var count: Int
    var days: Int
}

nonisolated struct RankReport: DeviceActivityReportScene {
    let position: Int
    let content: (RankSlot) -> RankView

    var context: DeviceActivityReport.Context { .rank(position) }

    init(_ position: Int, content: @escaping (RankSlot) -> RankView) {
        self.position = position
        self.content = content
    }

    func makeConfiguration(representing data: DeviceActivityResults<DeviceActivityData>) async -> RankSlot {
        let summary = await UsageCollector.summary(of: data)
        let advice = summary.recommendations
        let item = position <= advice.count ? advice[position - 1] : nil
        return RankSlot(
            position: position,
            item: item,
            entry: item.flatMap { summary.entry(for: $0) },
            count: advice.count,
            days: summary.totalDays
        )
    }
}

extension UsageCollector {
    static func summary(of data: DeviceActivityResults<DeviceActivityData>) async -> UsageSummary {
        (try? await collect(data)) ?? UsageSummary()
    }
}
