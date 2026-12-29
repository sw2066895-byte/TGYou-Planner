import Foundation

enum PlanKind: String, Codable, CaseIterable {
    case course = "课程", work = "学生工作", study = "自习", lab = "科研竞赛", life = "生活"
}

struct PlanEntry: Identifiable, Codable, Equatable {
    var id = UUID().uuidString
    var day: String
    var title: String
    var detail = ""
    var kind: PlanKind
    var start: Int
    var end: Int
    var done = false
    var imported = false
    var interval: Range<Int> { start..<end }
    func conflicts(_ b: Self) -> Bool {
        id != b.id && day == b.day && start < b.end && end > b.start
    }
}

enum PlanMath {
    static let window = 420..<1380
    static func clock(_ m: Int) -> String { String(format: "%02d:%02d", m/60, m%60) }
    static func duration(_ m: Int) -> String {
        if m < 60 { return "\(m) 分钟" }
        return "\(m/60) 小时" + (m%60 == 0 ? "" : " \(m%60) 分")
    }
    static func gaps(_ list: [PlanEntry], from: Int = window.lowerBound) -> [Range<Int>] {
        var cursor = max(from, window.lowerBound)
        var result: [Range<Int>] = []
        for e in list.sorted(by: { $0.start < $1.start }) {
            let start = min(window.upperBound,e.start)
            if cursor < start { result.append(cursor..<start) }
            cursor = max(cursor,e.end)
        }
        if cursor < window.upperBound { result.append(cursor..<window.upperBound) }
        return result
    }
    static func total(_ list: [PlanEntry]) -> Int {
        window.count - gaps(list).reduce(0) { $0 + $1.count }
    }
    static func suggestions(for draft: PlanEntry, among list: [PlanEntry], from: Int) -> [Int] {
        let length = draft.end - draft.start
        guard length > 0 else { return [] }
        return gaps(list.filter { $0.id != draft.id && $0.day == draft.day }, from: from)
            .filter { $0.count >= length }
            .map { max($0.lowerBound, min(draft.start, $0.upperBound - length)) }
            .sorted { abs($0 - draft.start) < abs($1 - draft.start) }
    }
}
