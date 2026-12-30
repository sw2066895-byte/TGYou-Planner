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
    var owner: String?
    var alert: Int?
    var exam: Bool?
    var deadline: Bool?
    var actual: Int?
    var group: String?
    var homework: Bool?
    var pickup: Bool?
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

enum PlanDates {
    static var cal: Calendar { Calendar(identifier:.gregorian) }
    static func key(_ date: Date) -> String {
        let p = cal.dateComponents([.year,.month,.day], from:date)
        return String(format:"%04d-%02d-%02d",p.year ?? 0,p.month ?? 0,p.day ?? 0)
    }
    static func day(_ s: String) -> Date? {
        let d = s.split(separator:"-").compactMap { Int($0) }
        guard d.count == 3, let date = cal.date(from:DateComponents(year:d[0],month:d[1],day:d[2])),
              key(date) == s else { return nil }
        return date
    }
    static func minute(_ d: Date) -> Int { cal.component(.hour,from:d)*60+cal.component(.minute,from:d) }
    static func instant(_ e:PlanEntry) -> Date? {
        guard let d = day(e.day) else { return nil }
        return cal.date(byAdding:.minute,value:e.start,to:d)
    }
    static func shift(_ d:Date,_ n:Int) -> Date { cal.date(byAdding:.day,value:n,to:d) ?? d }
    static func plus(_ d:Date,_ m:Int) -> Date { cal.date(byAdding:.minute,value:m,to:cal.startOfDay(for:d)) ?? d }
    static func beginning(_ d:Date,now:Date = Date()) -> Int {
        if cal.isDate(d,inSameDayAs:now) { return max(420,minute(now)) }
        return d < now ? 1380 : 420
    }
}

struct PlanRules {
    var lunch: Bool
    var buffer: Int
    var meals: Bool
    var workLimit: Int
    func protected(_ entries:[PlanEntry],day:String) -> [PlanEntry] {
        var result = entries.map { e in
            var item = e
            if e.kind == .work || e.kind == .course {
                item.start = max(0,e.start-buffer)
                item.end = min(1440,e.end+buffer)
            }
            return item
        }
        if lunch { result.append(PlanEntry(day:day,title:"午休",kind:.life,start:780,end:810)) }
        if meals {
            result += [720,1080].map { PlanEntry(day:day,title:"用餐",kind:.life,start:$0,end:$0+30) }
        }
        return result
    }
    func slots(_ entries:[PlanEntry],on date:Date,now:Date = Date()) -> [Range<Int>] {
        PlanMath.gaps(protected(entries,day:PlanDates.key(date)),from:PlanDates.beginning(date,now:now))
    }
}

struct PlanNotice {
    var date:Date?
    var times:[Int] = []
    var place = ""
    var due = false
    var exam = false
    var homework = false
    var parcel = false
    var title = ""
    static func matches(_ pattern:String,_ text:String) -> [[String]] {
        guard let regex = try? NSRegularExpression(pattern:pattern) else { return [] }
        let s = text as NSString
        return regex.matches(in:text,range:NSRange(location:0,length:s.length)).map { m in
            (0..<m.numberOfRanges).map { i in m.range(at:i).location == NSNotFound ? "" : s.substring(with:m.range(at:i)) }
        }
    }
    init(_ input:String,now:Date = Date()) {
        let text = String(input.prefix(5000)).replacingOccurrences(of:"：",with:":")
        let cal = PlanDates.cal
        let year = cal.component(.year,from:now)
        if let g = Self.matches(#"(?<![\d:])(?:(20\d\d)[年./-])?(\d{1,2})[月./-](\d{1,2})(?:日|号)?(?![\d:])"#,text).first,
           let m = Int(g[2]),let d = Int(g[3]) {
            var y = Int(g[1]) ?? year
            if g[1].isEmpty && m < cal.component(.month,from:now)-5 { y += 1 }
            date = PlanDates.day(String(format:"%04d-%02d-%02d",y,m,d))
        } else if text.contains("后天") { date = PlanDates.shift(now,2) }
        else if text.contains("明天") || text.contains("明晚") || text.contains("明早") || text.contains("明日") { date = PlanDates.shift(now,1) }
        else if text.contains("今天") || text.contains("今日") || text.contains("今晚") { date = now }
        else if let g = Self.matches(#"(下|本|这)?(?:周|星期)([一二三四五六日天])"#,text).first,
                let n = Array("一二三四五六日天").firstIndex(where:{String($0)==g[2]}) {
            let delta = min(n,6) - (cal.component(.weekday,from:now)+5)%7
            date = PlanDates.shift(now,delta + ((g[1]=="下" || (g[1].isEmpty && delta<0)) ? 7 : 0))
        }
        var pm = false
        for g in Self.matches(#"(下午|晚上|今晚|明晚|中午|上午|早上|明早)?\s*(?<!\d)([01]?\d|2[0-3])\s*(?::([0-5]\d)|[点时](半|[0-5]?\d分?)?)"#,text) {
            if !g[1].isEmpty { pm = ["下午","晚上","今晚","明晚","中午"].contains(g[1]) }
            var h = Int(g[2]) ?? 0
            if pm && (1...11).contains(h) { h += 12 }
            let minute = Int(g[3]) ?? (g[4]=="半" ? 30 : (Int(g[4].replacingOccurrences(of:"分",with:"")) ?? 0))
            times.append(h*60+minute)
        }
        place = Self.matches(#"(?:地点|位置|教室)\s*:?\s*([^\n，。；, ]{2,28})"#,text).first?[1]
            ?? Self.matches(#"(?:[一二三四五]公教)?\d?[A-Za-z]\d{3,4}"#,text).first?[0] ?? ""
        due = ["截止","截至","之前","前提交","前完成","前上交","前报送","前交"].contains { text.contains($0) }
        exam = text.contains("考试") || text.contains("期末考")
        homework = ["作业","习题","实验报告","课后练习","交报告","学习通任务"].contains { text.contains($0) } && !exam
        parcel = ["取件码","取货码","快递已到","取件通知","包裹已到","凭码取件"].contains { text.contains($0) }
        let lines = text.components(separatedBy:.newlines).map{$0.trimmingCharacters(in:.whitespacesAndNewlines)}.filter{!$0.isEmpty}
        let line = lines.first { s in ["会议","例会","通知","考试","培训","提交","讲座","上交","报送","收集"].contains { s.contains($0) } } ?? lines.first ?? ""
        title = String(line.replacingOccurrences(of:"@全体成员",with:"").prefix(36))
    }
}

enum PlanTools {
    static func common(_ a:[Range<Int>],_ b:[Range<Int>]) -> [Range<Int>] {
        var pairs:[Range<Int>] = []
        for x in a {
            for y in b {
                let l = max(x.lowerBound,y.lowerBound), r = min(x.upperBound,y.upperBound)
                if r>l { pairs.append(l..<r) }
            }
        }
        return pairs.sorted { $0.lowerBound < $1.lowerBound }
    }
    static func text(_ r:Range<Int>) -> String { PlanMath.clock(r.lowerBound)+"–"+PlanMath.clock(r.upperBound) }
    static func parseSlots(_ s:String) -> [Range<Int>] {
        var slots:[Range<Int>] = []
        for p in PlanNotice.matches(#"(?<!\d)([0-2]?\d):([0-5]\d)\s*[-–—~至]\s*([0-2]?\d):([0-5]\d)(?!\d)"#,s) {
            let a=(Int(p[1]) ?? 0)*60+(Int(p[2]) ?? 0), b=(Int(p[3]) ?? 0)*60+(Int(p[4]) ?? 0)
            if a<b && b<=1440 { slots.append(a..<b) }
        }
        return slots
    }
    // 每个日期只取一个学习块，优先分散到考前几天。工作节点优先靠近截止时间。
    static func split(_ target:PlanEntry,count:Int,length:Int,rules:PlanRules,now:Date = Date(),
                      entries:(Date)->[PlanEntry]) -> [PlanEntry] {
        guard let end = PlanDates.day(target.day), count>0, length>0 else {return []}
        var slots:[(String,Int)] = []
        let days = min(60,PlanDates.cal.dateComponents([.day],from:PlanDates.cal.startOfDay(for:now),to:end).day ?? -1)
        guard days>=0 else{return []}
        let studying = target.exam == true || target.homework == true
        for offset in 0...days {
            let d = PlanDates.shift(end,-offset)
            let list = entries(d)
            let limit = offset == 0 ? target.start - (studying ? 60 : 15) : 1320
            let work = list.filter{$0.kind == .work}.reduce(0){$0+$1.interval.count}
            let allowance = rules.workLimit > 0 ? (rules.workLimit-work)/length : count
            let spaces = rules.slots(list,on:d,now:now).reversed()
            var taken = 0
            for space in spaces {
                var cursor = min(space.upperBound,limit)/5*5
                while cursor-length >= max(space.lowerBound,480) && slots.count < count && taken < (studying ? 1 : allowance) {
                    slots.append((PlanDates.key(d),cursor-length))
                    taken += 1
                    cursor -= length + 30
                }
            }
            if slots.count == count {break}
        }
        let names = studying ? ["梳理考点","专项练习","限时模拟","错题复盘","考前回顾"] : ["发布通知","跟进进度","核对汇总","提交确认"]
        return slots.reversed().enumerated().map { i, pair in
            let index = min(names.count-1,i*names.count/max(1,slots.count))
            let name = target.homework == true ? (i == slots.count-1 ? "检查并提交" : "完成作业") : studying ? (i == slots.count-1 ? "考前回顾" : names[index]) : names[max(0,names.count-slots.count+i)]
            return PlanEntry(day:pair.0,title:name+" · "+target.title,detail:target.detail,kind:studying ? .study : .work,
                start:pair.1,end:pair.1+length,owner:target.owner,alert:target.alert,group:target.id)
        }
    }
}

extension PlanEntry {
    var isDue:Bool { homework == true || deadline == true }
    var badge:String {
        if homework == true {return "作业"}
        if exam == true {return "考试"}
        if pickup == true {return "待取件"}
        if deadline == true {return "工作截止"}
        return kind.rawValue
    }
    func countdown(_ now:Date) -> String {
        guard let a = PlanDates.instant(self) else {return "请核对日期"}
        if done {return "已完成"}
        let delta = a.timeIntervalSince(now)
        if delta < 0 {
            if exam == true {return -delta<Double(end-start)*60 ? "考试中" : "已结束"}
            return "已逾期 "+CampusClock.span(-delta)
        }
        return delta == 0 ? "现在" : "还剩 "+CampusClock.span(delta)
    }
}

enum CampusClock {
    static func span(_ seconds:Double) -> String {
        let n = max(1,Int(ceil(seconds/60)))
        if n>=1440 {return "\(n/1440)天 \((n%1440)/60)小时 \(n%60)分"}
        return PlanMath.duration(n)
    }
    static func sorted(_ entries:[PlanEntry]) -> [PlanEntry] {
        entries.sorted { a,b in a.day == b.day ? a.start < b.start : a.day < b.day }
    }
    static func remaining(_ text:String,now:Date) -> Date? {
        if text.contains("剩余") {
            let matches = PlanNotice.matches(#"(\d+(?:\.\d+)?)\s*(天|日|小时|时|分钟|分|秒)"#,text)
            var seconds = 0.0
            for m in matches {
                let unit = ["天":86400,"日":86400,"小时":3600,"时":3600,"分钟":60,"分":60,"秒":1][m[2]] ?? 0
                seconds += (Double(m[1]) ?? 0)*Double(unit)
            }
            if seconds>0 && seconds<366*86400 {return now.addingTimeInterval(seconds)}
            return nil
        }
        let notice = PlanNotice(text,now:now)
        guard let d = notice.date, let m = notice.times.first else {return nil}
        return PlanDates.plus(d,m)
    }
    static func reading(_ text:String) -> (String,String)? {
        let pattern = #"(?:剩余电量|剩余金额|可用余额|剩余电费|电费余额|剩余度数|当前余额|账户余额|钱包余额|余额|余量)[\s:：￥¥]*(-?\d{1,6}(?:\.\d{1,4})?)\s*(度|元|kWh|KWh|kW·h|千瓦时)?"#
        guard let match = PlanNotice.matches(pattern,text).first else {return nil}
        return (match[1],match[2].isEmpty ? "" : match[2]=="元" ? "元" : "度")
    }
    static func pickupDraft(now:Date,place:String = "") -> PlanEntry {
        var when = now.addingTimeInterval(30*60)
        if PlanDates.minute(when)>1365 {when=PlanDates.plus(PlanDates.shift(when,1),540)}
        if PlanDates.minute(when)<420 {when=PlanDates.plus(when,540)}
        let m = PlanDates.minute(when)
        return PlanEntry(day:PlanDates.key(when),title:"去取快递",detail:place,kind:.life,start:m,end:m+15,alert:5,pickup:true)
    }
    static func copies(_ e:PlanEntry,extra:Int,stride:Int) -> [PlanEntry] {
        guard e.kind == .course,e.exam != true,let first = PlanDates.day(e.day),extra>0 else {return []}
        return (1...min(extra,24)).map { i in
            var next = e
            next.day = PlanDates.key(PlanDates.shift(first,7*stride*i))
            next.id = UUID().uuidString
            next.group = e.id
            return next
        }
    }
}

// 只在空档中生成草稿，确认后才交给时间轴保存。
struct StudioTask: Identifiable {
    var id = UUID()
    var title:String
    var length:Int
    var kind:PlanKind
    var from = 420
    var until = 1380
    var original:PlanEntry?
    var inferred = false

    static func read(_ raw:String) -> [Self] {
        let lines = raw.components(separatedBy:CharacterSet(charactersIn:"\n，,；;。、")).prefix(30)
        var output:[Self] = []
        for line in lines {
            var title = String(line.prefix(180)).trimmingCharacters(in:.whitespacesAndNewlines)
            guard !title.isEmpty else {continue}
            let period = title.contains("晚上") || title.contains("晚饭") || title.contains("今晚") || title.contains("明晚")
            let afternoon = title.contains("下午")
            let early = title.contains("早上") || title.contains("上午")
            let token = PlanNotice.matches(#"(\d+(?:\.\d+)?|一|二|两|三|四|五|六|七|八|九|十|半)\s*(?:个)?(小时|分钟|分)(半)?"#,title).first
            var length = 60
            if let m = token {
                let chinese:[String:Double] = ["一":1,"二":2,"两":2,"三":3,"四":4,"五":5,"六":6,"七":7,"八":8,"九":9,"十":10,"半":0.5]
                let value = Double(m[1]) ?? chinese[m[1]] ?? 0
                guard value.isFinite, value>0, value<=1440 else {continue}
                length = Int((value*(m[2]=="小时" ? 60:1)).rounded()) + (m[3]=="半" ? 30:0)
                title = title.replacingOccurrences(of:m[0],with:"")
            }
            for prefix in ["明天","今天","后天","上午","下午","晚上","早上","还想","我要","帮我安排","安排一下"] {
                title = title.replacingOccurrences(of:prefix,with:"")
            }
            title = title.trimmingCharacters(in:.whitespacesAndNewlines)
            if title.isEmpty || title=="帮我" {continue}
            let kind:PlanKind
            if ["工作","例会","通知","团委","材料","开会","组织部"].contains(where:{title.contains($0)}) {kind = .work}
            else if ["数模","建模","竞赛","科研","项目","实验室"].contains(where:{title.contains($0)}) {kind = .lab}
            else if ["吃饭","晚饭","约会","取件","运动","散步","对象","休息"].contains(where:{title.contains($0)}) {kind = .life}
            else {kind = .study}
            output.append(Self(title:title,length:max(1,length),kind:kind,from:period ? 1080 : afternoon ? 720 : 420,
                               until:early ? 720 : afternoon ? 1080 : 1380,inferred:token == nil))
        }
        return output
    }
}

enum StudioPlanner {
    struct Result {
        var events:[PlanEntry] = []
        var skipped:[String] = []
    }
    static func arrange(_ tasks:[StudioTask],date:Date,rows:[PlanEntry],rules:PlanRules,exam:Bool,now:Date = Date()) -> Result {
        var result = Result()
        let key = PlanDates.key(date)
        let ordered = tasks.enumerated().sorted { a,b in
            func rank(_ t:StudioTask) -> Int {
                if exam && t.kind == .work {return 3}
                if t.from != 420 || t.until != 1380 {return 0}
                return t.kind == .study && exam ? 1 : 2
            }
            return rank(a.element) == rank(b.element) ? a.offset<b.offset : rank(a.element)<rank(b.element)
        }
        for pair in ordered {
            let t = pair.element
            guard t.length>0,t.length<=960,t.from<t.until else {result.skipped.append(t.title);continue}
            let all = rows.filter{$0.id != t.original?.id} + result.events
            let used = all.filter{$0.kind == .work}.reduce(0){$0+$1.interval.count}
            if t.kind == .work && rules.workLimit>0 && t.length+used>rules.workLimit {
                result.skipped.append(t.title+"（工作时长上限）");continue
            }
            let buffer = (t.kind == .work || t.kind == .course) ? rules.buffer : 0
            let gaps = rules.slots(all,on:date,now:now)
            var placed = false
            for gap in gaps {
                let a = ((max(t.from,gap.lowerBound+buffer)+4)/5)*5
                guard a+t.length<=min(gap.upperBound-buffer,t.until) else {continue}
                var event = t.original ?? PlanEntry(day:key,title:t.title,kind:t.kind,start:a,end:a+t.length,alert:5)
                event.day = key;event.start = a;event.end = a+t.length
                result.events.append(event);placed = true;break
            }
            if !placed {result.skipped.append(t.title+"（没有足够的连续空档）")}
        }
        result.events.sort{$0.start<$1.start}
        return result
    }
}

struct StudioRecord:Codable,Identifiable,Equatable {
    var id = UUID().uuidString
    var type:String
    var title:String
    var detail = ""
    var parent = ""
    var date = Date()
    var amount = 0.0
    var done = false
}

enum StudioMetrics {
    static func estimate(_ readings:[StudioRecord]) -> Double? {
        let rows = readings.sorted{$0.date>$1.date}
        guard let last = rows.first,last.amount>0 else {return nil}
        var oldest = last
        for r in rows.dropFirst() {
            if r.detail != last.detail || r.amount<oldest.amount || r.amount<0 {break}
            oldest = r
        }
        let hours = last.date.timeIntervalSince(oldest.date)/3600
        let used = oldest.amount-last.amount
        guard hours>=24,used>0 else {return nil}
        return last.amount*hours/(24*used)
    }
    static func overlap(_ entries:[PlanEntry]) -> Int {
        let work = entries.filter{$0.kind == .work}
        let study = entries.filter{$0.kind == .study || $0.kind == .course}
        return PlanMath.total(work)+PlanMath.total(study)-PlanMath.total(work+study)
    }
    static func next(_ date:Date,now:Date) -> Date {
        var p = PlanDates.cal.dateComponents([.month,.day],from:date)
        let y = PlanDates.cal.component(.year,from:now)
        for i in y...y+8 {
            p.year = i
            if let d = PlanDates.cal.date(from:p),d>=PlanDates.cal.startOfDay(for:now),PlanDates.cal.component(.day,from:d)==p.day {return d}
        }
        return date
    }
}
