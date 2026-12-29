import SwiftUI
import EventKit

@MainActor
final class PlanCalendarSync: ObservableObject {
    private let store = EKEventStore()
    private let defaults = UserDefaults.standard
    @Published var readable = false
    @Published var calendars: [EKCalendar] = []
    @Published var message = ""
    @Published var revision = 0
    @Published var selected = Set(UserDefaults.standard.stringArray(forKey:"plan.cal.read") ?? [])
    @Published var active = UserDefaults.standard.bool(forKey:"plan.cal.active")
    @Published var target = UserDefaults.standard.string(forKey:"plan.cal.target") ?? ""
    @Published var writing = UserDefaults.standard.bool(forKey:"plan.cal.write")
    private var links = UserDefaults.standard.dictionary(forKey:"plan.cal.links") as? [String:String] ?? [:]
    private var unsent = Set(UserDefaults.standard.stringArray(forKey:"plan.cal.pending") ?? []) {
        didSet { defaults.set(Array(unsent),forKey:"plan.cal.pending") }
    }
    private var cache:[String:[PlanEntry]] = [:]
    var sources:[EKSource] {
        guard readable else { return [] }
        return store.sources.filter { source in
            (source.sourceType == .local || source.sourceType == .calDAV) &&
            (source.calendars(for:.event).contains(where:{$0.allowsContentModifications}) ||
             store.defaultCalendarForNewEvents?.source.sourceIdentifier == source.sourceIdentifier)
        }
    }
    var destination:EKCalendar? {
        guard readable, !target.isEmpty, let c = store.calendar(withIdentifier:target),
              c.allowsContentModifications else { return nil }
        return c
    }
    func connect() async {
        do {
            if try await store.requestFullAccessToEvents() {
                active = true
                defaults.set(true,forKey:"plan.cal.active")
                reload()
                message = "已授权。请选择要显示的日历，写入需另外开启。"
            } else { message = "需要在系统设置中为时序允许日历完全访问。仅写入权限无法读取空档。" }
        } catch { message = error.localizedDescription }
    }
    func stop() {
        active = false; writing = false; selected.removeAll()
        defaults.set(false,forKey:"plan.cal.active")
        defaults.set(false,forKey:"plan.cal.write")
        defaults.removeObject(forKey:"plan.cal.read")
        reload()
        message = "已断开，保留双方现有记录。系统权限可在设置中单独关闭。"
    }
    func reload() {
        readable = active && EKEventStore.authorizationStatus(for:.event) == .fullAccess
        calendars = readable ? store.calendars(for:.event).sorted{$0.title<$1.title} : []
        cache.removeAll()
        revision += 1
        if active && !readable { message = "日历授权已失效，暂停同步。" }
    }
    func choose(_ id:String,_ value:Bool) {
        if value { selected.insert(id) } else { selected.remove(id) }
        defaults.set(Array(selected),forKey:"plan.cal.read")
        cache.removeAll(); revision += 1
    }
    func create(_ source:EKSource) {
        guard readable, target.isEmpty else { return }
        let c = EKCalendar(for:.event,eventStore:store)
        c.title = "时序 · 日程"; c.source = source
        c.cgColor = UIColor.systemIndigo.cgColor
        do {
            try store.saveCalendar(c,commit:true)
            target = c.calendarIdentifier
            defaults.set(target,forKey:"plan.cal.target")
            choose(target,true)
            reload()
            message = "已创建专用日历，开启自动写入后新增的安排会同步。"
        } catch { message = "无法创建日历。"+error.localizedDescription }
    }
    func enable(_ flag:Bool) {
        writing = flag
        defaults.set(flag,forKey:"plan.cal.write")
        reload()
    }
    private func marker(_ e: EKEvent) -> String? {
        guard e.url?.scheme == "shixu",e.url?.host == "plan" else { return nil }
        return e.url?.lastPathComponent
    }
    private func locate(_ id:String) -> EKEvent? {
        guard let ref = links[id],let e = store.event(withIdentifier:ref),
              e.calendar.calendarIdentifier == target, marker(e) == id,
              !e.hasRecurrenceRules, !e.hasAttendees else { return nil }
        return e
    }
    private func commitLinks() {
        defaults.set(links,forKey:"plan.cal.links")
        cache.removeAll(); revision += 1
    }
    // 仅更新通过本机映射及来源标记双重核验的单次事件。
    func push(_ items:[PlanEntry],removed:Set<String> = [],manual:Bool = false) {
        let ids = Set(items.map(\.id))
        unsent.formUnion(ids.intersection(Set(links.keys)))
        unsent.subtract(removed)
        guard active,writing else { return }
        guard let cal = destination else { message = "专用日历不可用，已保留本机数据。";return }
        var next = links
        var count = 0
        var skip = 0
        do {
            for id in removed where links[id] != nil {
                guard let e = locate(id) else { skip += 1;continue }
                try store.remove(e,span:.thisEvent,commit:false)
                next.removeValue(forKey:id)
            }
            var staged:[(String,EKEvent)] = []
            for item in items {
                guard let d = PlanDates.instant(item) else { skip += 1; continue }
                let e: EKEvent
                if links[item.id] != nil {
                    guard let linked = locate(item.id) else { skip += 1;continue }
                    e = linked
                } else {
                    e = EKEvent(eventStore:store)
                    e.calendar = cal
                    e.url = URL(string:"shixu://plan/"+item.id)
                }
                e.title = item.title
                e.startDate = d
                e.endDate = d.addingTimeInterval(Double(item.end-item.start)*60)
                if item.imported { e.location = item.detail }
                try store.save(e,span:.thisEvent,commit:false)
                staged.append((item.id,e))
            }
            if !staged.isEmpty || next.count != links.count { try store.commit() }
            for (id,e) in staged {
                if let identifier = e.eventIdentifier { next[id] = identifier; unsent.remove(id); count += 1 } else { skip += 1 }
            }
            links = next
            commitLinks()
            if skip>0 { message = "\(skip) 条关联已变化或无法定位，未强制覆盖。请在两边核对。" }
            else if manual { message = "已写入 \(count) 条日程。" }
            else { message = "" }
        } catch {
            store.reset()
            message = "已保存在本机，日历同步失败。"+error.localizedDescription
        }
    }
    func pull(_ items:[PlanEntry]) -> [PlanEntry] {
        guard readable,writing,destination != nil else { return items }
        var result = items
        var missing = 0
        for i in result.indices where links[result[i].id] != nil {
            if unsent.contains(result[i].id) {missing += 1; continue}
            guard let e = locate(result[i].id), !e.isAllDay, let a = e.startDate, let b = e.endDate,
                  (PlanDates.cal.isDate(a,inSameDayAs:b) && PlanDates.minute(b)>PlanDates.minute(a)) ||
                    b == PlanDates.plus(PlanDates.shift(a,1),0) else {
                missing += 1; continue
            }
            result[i].day = PlanDates.key(a)
            result[i].start = PlanDates.minute(a)
            result[i].end = PlanDates.minute(b) == 0 ? 1440 : PlanDates.minute(b)
            if let title = e.title,!title.isEmpty { result[i].title = title }
        }
        if missing>0 { message = "\(missing) 条未同步、跨日或关联变化，本机保留原记录。" }
        return result
    }
    func rows(_ date:Date, local:[PlanEntry]) -> [PlanEntry] {
        guard readable,!selected.isEmpty else { return [] }
        let key = PlanDates.key(date)
        if let found = cache[key] { return found }
        let sources = calendars.filter {selected.contains($0.calendarIdentifier)}
        guard !sources.isEmpty else {return []}
        let a = PlanDates.cal.startOfDay(for:date), b = PlanDates.shift(a,1)
        let pred = store.predicateForEvents(withStart:a,end:b,calendars:sources)
        var rows:[PlanEntry] = []
        for e in store.events(matching:pred) where e.status != .canceled && e.availability != .free {
            guard let from = e.startDate, let to = e.endDate, to>a,from<b else {continue}
            let start = from <= a ? 0 : PlanDates.minute(from)
            let end = to >= b ? 1440 : PlanDates.minute(to)
            guard start<end else {continue}
            if e.calendar.calendarIdentifier == target, let id = marker(e),links[id] == e.eventIdentifier {
                if local.contains(where:{$0.id == id || ($0.imported && $0.title==e.title && $0.start==start && $0.end==end)}) {continue}
            }
            let uid = "apple-"+e.calendarItemIdentifier+"-"+String(from.timeIntervalSince1970)
            rows.append(PlanEntry(id:uid,day:key,title:e.title ?? "日历事件",detail:"Apple 日历 · "+e.calendar.title,
                                  kind:.life,start:start,end:end,imported:true))
        }
        cache[key] = rows
        return rows
    }
}

struct PlanCalendarSettings: View {
    @ObservedObject var sync:PlanCalendarSync
    let context:PlanContext
    @State private var confirm = ""
    @State private var asking = false
    private var upcoming:[PlanEntry] {
        context.saved.filter{ ($0.done == false) && (PlanDates.instant($0) ?? .distantPast) >= Date() }
    }
    private var courses:[PlanEntry] {
        let first = PlanDates.shift(context.day,1-WeekdayIndex.mondayBased(from:context.day))
        var output:[PlanEntry] = []
        for i in 0...6 {
            for var e in context.entries(PlanDates.shift(first,i)) where e.id.hasPrefix("course-") {
                e.id = "class-"+e.day+"-"+String(e.start)+"-"+String(e.end)+"-"+String(e.title.utf8.map{String(format:"%02x",$0)}.joined().prefix(80))
                output.append(e)
            }
        }
        return output
    }
    var body: some View {
        Form {
            Section {
                Label(sync.readable ? "已连接 Apple 日历" : "接入 Apple 日历",systemImage:"calendar.badge.clock").font(.headline)
                Text("iOS 需要授予日历完全访问才能读取日程。只把勾选的日历显示在时间轴，参与冲突和空档计算。全天忙碌事件占整天，标为空闲的事件不占时间。").font(.footnote)
                if !sync.readable {
                    Button("允许读取日历") { Task { await sync.connect() } }
                    if EKEventStore.authorizationStatus(for:.event) == .denied {
                        Link("打开时序系统设置",destination:URL(string:UIApplication.openSettingsURLString)!)
                    }
                }
            }
            if !sync.message.isEmpty { Text(sync.message).font(.footnote) }
            if sync.readable {
                Section("读取哪些日历") {
                    ForEach(sync.calendars,id:\.calendarIdentifier) { c in
                        Toggle(isOn:Binding(get:{sync.selected.contains(c.calendarIdentifier)},set:{sync.choose(c.calendarIdentifier,$0)})) {
                            VStack(alignment:.leading) {
                                Text(c.title)
                                Text(c.source.title).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Section("写入独立日历") {
                    if sync.target.isEmpty {
                        Text("选一个账户创建「时序 · 日程」。选择 iCloud 后事件将按你的 iCloud 设置跨设备同步。").font(.footnote)
                        ForEach(sync.sources,id:\.sourceIdentifier) { source in
                            Button("在 \(source.title) 中创建") { sync.create(source) }
                        }
                        if sync.sources.isEmpty { Text("暂无可写的本机或 CalDAV 日历账户，请检查系统日历设置。") }
                    } else if let dest = sync.destination {
                        Text(dest.source.title+" / "+dest.title)
                        Toggle("自动同步新建和编辑的安排",isOn:Binding(get:{sync.writing},set:{sync.enable($0)}))
                        Text("同步标题和起止时间。回到时序时读回同一事件的改动。在时序删除会同步删除对应事件。日历侧删除不抹掉本机安排。").font(.footnote)
                        if sync.writing {
                            Button("写入已有的未来安排（\(upcoming.count)）") { confirm = "个人安排";asking = true }.disabled(upcoming.isEmpty)
                            Button("写入所选周的课表（\(courses.count)）") { confirm = "课程";asking = true }.disabled(courses.isEmpty)
                            Text("课表按周复制，附上课地点。调停课后请在系统日历核对旧记录。").font(.caption)
                        }
                    } else { Text("目标日历不可用，已暂停写入。请恢复该日历或检查权限。") }
                }
                Button("立即刷新") { sync.reload() }
                Button("断开日历，保留现有记录",role:.destructive) { sync.stop() }
            }
        }.navigationTitle("Apple 日历")
        .confirmationDialog("写入\(confirm)到时序专用日历？",isPresented:$asking,titleVisibility:.visible) {
            Button("确认写入") { sync.push(confirm == "课程" ? courses : upcoming,manual:true) }
        }
    }
}
