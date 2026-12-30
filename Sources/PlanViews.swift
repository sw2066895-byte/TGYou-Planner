import SwiftUI
import UserNotifications
import WidgetKit

enum PlanFeature:String,CaseIterable,Identifiable {
    case smart = "智能课表", homework = "作业倒计时", exams = "考试倒计时", work = "学生工作"
    case notice = "微信识别", assistant = "AI 校园助理", seat = "图书馆预约", study = "找自习室"
    case parcels = "快递取件", utilities = "水电费", together = "两人空档", calendar = "Apple 日历"
    case arrange = "智能排程"
    case pending = "全部待办"
    case board = "项目与分工"
    case finals = "期末复习"
    case analysis = "时间分析"
    case pair = "双人空间"
    case life = "校园生活"
    case settings = "偏好设置"
    var id:String {rawValue}
    var symbol:String {
        switch self {
        case .smart:return "calendar.day.timeline.left"
        case .homework:return "doc.text"
        case .seat:return "books.vertical"
        case .parcels:return "shippingbox"
        case .utilities:return "bolt.fill"
        case .calendar: return "calendar"
        case .notice:return "text.viewfinder"
        case .work:return "checklist"
        case .exams:return "graduationcap"
        case .assistant:return "sparkles"
        case .study:return "building.2"
        case .together:return "person.2"
        case .arrange:return "wand.and.stars"
        case .pending:return "list.bullet.circle"
        case .board:return "person.3.fill"
        case .finals:return "book.fill"
        case .analysis:return "chart.bar.fill"
        case .pair:return "heart.fill"
        case .life:return "leaf.fill"
        case .settings:return "slider.horizontal.3"
        }
    }
}

struct PlanHub: View {
    let route:PlanFeature
    let context:PlanContext
    @ObservedObject var sync:PlanCalendarSync
    @Environment(\.dismiss) private var dismiss
    @State private var draft:PlanEntry?
    @State private var query = ""
    @State private var showDone = false
    @MainActor @ViewBuilder var pane: some View {
        switch route {
        case .smart: PlanWeek(context:context,edit:{draft = $0})
        case .homework: PlanHomework(context:context,edit:{draft = $0})
        case .seat: PlanLibrary(context:context,edit:{draft = $0})
        case .parcels: PlanDelivery(context:context,edit:{draft = $0})
        case .utilities: PlanUtilities(context:context,edit:{draft = $0})
        case .calendar: PlanCalendarSettings(sync:sync,context:context)
        case .notice: PlanCapture(context:context,edit:{ draft = $0 })
        case .work: work
        case .exams: PlanExamList(context:context,edit:{ draft = $0 })
        case .assistant: PlanAsk(context:context,edit:{ draft = $0 })
        case .study: PlanRooms(context:context,edit:{ draft = $0 })
        case .together: PlanTogether(context:context,edit:{ draft = $0 })
        case .arrange: StudioArrange(context:context,target:max(context.day,Date()))
        case .pending: StudioPending(context:context,edit:{draft = $0})
        case .board: StudioBoard(context:context,edit:{draft = $0})
        case .finals: StudioFinals(context:context,edit:{draft = $0})
        case .analysis: StudioAnalysis(context:context)
        case .pair: StudioPair(context:context,edit:{draft = $0})
        case .life: StudioLife(context:context,edit:{draft = $0})
        case .settings: PlanPreferences()
        }
    }
    var body: some View {
        NavigationStack {
            pane.toolbar {
                ToolbarItem(placement:.confirmationAction) { Button("完成") { dismiss() } }
            }.navigationBarTitleDisplayMode(.inline)
        }.sheet(item:$draft) { e in
            PlanEditor(entry:e,context:context)
        }
    }
    private var work: some View {
        let rows = context.saved.filter { $0.kind == .work && (showDone || !$0.done) && (query.isEmpty || ($0.title+($0.owner ?? "")+$0.detail).localizedCaseInsensitiveContains(query)) }
            .sorted { $0.day == $1.day ? $0.start<$1.start : $0.day<$1.day }
        return List {
            Section {
                Button { draft = PlanEntry(day:PlanDates.key(context.day),title:"",kind:.work,start:1020,end:1030,alert:30,deadline:true) } label: {
                    Label("建立截止节点并拆分任务",systemImage:"plus.circle.fill")
                }
                Toggle("显示已完成",isOn:$showDone)
            }
            Section("共 \(rows.count) 项 · 按日期排序") {
                if rows.isEmpty { Text("没有符合条件的工作安排。").foregroundStyle(.secondary) }
                ForEach(rows) { e in
                    let late = !e.done && (PlanDates.instant(e) ?? .distantFuture) < Date()
                    HStack {
                        Button {
                            var updated = e
                            updated.done.toggle()
                            if !updated.done {updated.actual = nil}
                            _ = context.change([updated],[e.id])
                        } label: {
                            Image(systemName:e.done ? "checkmark.circle.fill":"circle").font(.title2)
                        }.buttonStyle(.borderless).accessibilityLabel(e.done ? "标为待办" : "完成")
                        Button {draft=e} label: {
                            VStack(alignment:.leading,spacing:5) {
                                Text(e.title).strikethrough(e.done)
                                Text(e.day+" "+PlanMath.clock(e.start)+(e.deadline == true ? " 截止" : "")).font(.caption)
                                    .foregroundStyle(late ? Color.red:Color.secondary)
                                if let owner = e.owner,!owner.isEmpty { Label(owner,systemImage:"person").font(.caption) }
                            }
                        }.buttonStyle(.plain)
                    }
                }
            }
        }.searchable(text:$query,prompt:"搜索任务、班级或负责人").navigationTitle("学生工作")
    }
}

struct PlanPreferences: View {
    @AppStorage("plan.tint") var theme = 0
    @AppStorage("plan.lunch") var lunch = true
    @AppStorage("plan.meals") var meals = false
    @AppStorage("plan.buffer") var buffer = 0
    @AppStorage("plan.limit") var limit = 0
    @AppStorage("plan.live") var live = false
    @AppStorage("plan.widget") var shared = false
    var body: some View {
        Form {
            Section("主题色") {
                Picker("配色",selection:$theme) {
                    Text("天工紫").tag(0); Text("海湾蓝").tag(1); Text("松石绿").tag(2)
                }.pickerStyle(.segmented)
            }
            Section("安排建议") {
                Toggle("保留午休 13:00–13:30",isOn:$lunch)
                Toggle("保留 12:00、18:00 各半小时用餐",isOn:$meals)
                Stepper("课程、工作前后各留 \(buffer) 分钟",value:$buffer,in:0...45,step:5)
                Stepper(limit == 0 ? "学生工作不限时" : "每日工作上限 \(PlanMath.duration(limit))",value:$limit,in:0...480,step:30)
                Text("今日可用时间和排程建议会预留休息与缓冲。日程页空档按实际安排计算。").font(.caption)
            }
            Section("桌面、锁屏与灵动岛") {
                if PlanSignals.hasExtension {
                    Toggle("在锁屏与灵动岛显示最近安排",isOn:$live)
                    let hasGroup = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier:AppPaths.appGroupID) != nil
                    if hasGroup {Toggle("将个人安排标题显示在小组件",isOn:$shared)}
                    else { Text("当前签名未提供共享容器。请使用 Apple 日历小组件查看同步的安排。") }
                } else {
                    Text("当前安装包不含扩展。可在 Apple 日历开启自动写入，再将系统日历小组件放在桌面或锁屏。")
                }
                Text("显示在锁屏的日程名称可能被他人看到。").font(.caption)
            }
            Section("本机数据") {
                Text("重装前可导出备份，文件包含个人安排及备注，妥善保管。")
                if FileManager.default.fileExists(atPath:Studio.file.path) {
                    ShareLink(item:Studio.file) {Label("导出工作台、校园与双人记录 JSON",systemImage:"square.and.arrow.up")}
                }
                if FileManager.default.fileExists(atPath:PlanSignals.file.path) {
                    ShareLink(item:PlanSignals.file) {Label("导出个人安排 JSON",systemImage:"square.and.arrow.up")}
                }
            }
        }.navigationTitle("偏好设置")
    }
}

@MainActor
enum PlanSignals {
    static var hasExtension:Bool { Bundle.main.builtInPlugInsURL.map {FileManager.default.fileExists(atPath:$0.appendingPathComponent("TGYouWidget.appex").path)} ?? false }
    // 即便扩展签名可用，主记录也沿用首版本机路径。
    static var file:URL {
        let base = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
        return base.appendingPathComponent("TGYou",isDirectory:true).appendingPathComponent("personal-timeline-v1.json")
    }
    static func snapshot(model:AppModel,items:[PlanEntry],personal:Bool) -> WidgetSnapshot {
        let now = Date()
        let dates = (0...6).map { PlanDates.shift(now,$0) }
        var days:[WidgetSnapshot] = []
        for d in dates {
            let start = PlanDates.cal.startOfDay(for:d)
            var day = WidgetSnapshot(studentName:"",week:0,updatedAt:Int64(start.timeIntervalSince1970*1000),courses:[])
            if model.isLoggedIn,case .active(let week) = EffectiveCourses.phase(model.settings,term:model.scheduleTerm,now:d) {
                day.week = week
                let wd = WeekdayIndex.mondayBased(from:d)
                for c in model.courses(forWeek:week) where c.dayOfWeek==wd {
                    guard let a = model.periodTimes.first(where:{$0.period==c.startPeriod}),
                          let b = model.periodTimes.first(where:{$0.period==c.endPeriod}) else {continue}
                    day.courses.append(.init(name:c.name,place:c.place,timeText:a.startText,periodText:"课程",dayIndex:wd,
                                             start:PlanDates.plus(d,a.startHour*60+a.startMinute),end:PlanDates.plus(d,b.endHour*60+b.endMinute)))
                }
            }
            if personal {
                for e in items where e.day == PlanDates.key(d) && !e.done {
                    day.courses.append(.init(name:e.title,place:e.kind.rawValue,timeText:PlanMath.clock(e.start),periodText:e.kind.rawValue,
                      dayIndex:WeekdayIndex.mondayBased(from:d),start:PlanDates.plus(d,e.start),end:PlanDates.plus(d,e.end)))
                }
            }
            days.append(day)
        }
        var result = days[0]; result.upcomingDays = Array(days.dropFirst())
        return result
    }
    static func refresh(_ model:AppModel) {
        guard hasExtension else {return}
        let items = JsonFileStore.read([PlanEntry].self,from:file) ?? []
        let personal = UserDefaults.standard.bool(forKey:"plan.widget")
        let live = UserDefaults.standard.bool(forKey:"plan.live")
        let summary = snapshot(model:model,items:items,personal:personal)
        WidgetSnapshotStore.save(summary)
        WidgetCenter.shared.reloadAllTimelines()
        let current = live ? snapshot(model:model,items:items,personal:true) : summary
        CourseActivityController.sync(current,enabled:live || (model.isLoggedIn && model.settings.courseLiveActivity))
    }
    static func notify(_ items:[PlanEntry]) async -> String {
        let center = UNUserNotificationCenter.current()
        let old = await center.pendingNotificationRequests()
        guard !Task.isCancelled else {return ""}
        let ids = old.map(\.identifier).filter{$0.hasPrefix("plan|")}
        center.removePendingNotificationRequests(withIdentifiers:ids)
        let future = items.compactMap { e -> (PlanEntry,Date)? in
            guard !e.done,let n=e.alert,let date=PlanDates.instant(e) else {return nil}
            let fire = date.addingTimeInterval(-Double(n)*60)
            return fire>Date() ? (e,fire) : nil
        }.sorted { $0.1<$1.1 }
        guard !future.isEmpty else {return ""}
        guard await ClassReminderScheduler.requestAuthorization() else {return "提醒未获授权，请在系统设置中开启通知。"}
        let limit = min(24,max(0,60-old.count+ids.count))
        for (e,fire) in future.prefix(limit) {
            guard !Task.isCancelled else {return ""}
            let msg = UNMutableNotificationContent()
            msg.title = e.pickup == true ? "快递取件提醒" : e.title
            msg.body = (e.isDue ? "截止 " : "开始 ")+PlanMath.clock(e.start)
            msg.sound = .default
            let parts = Calendar.current.dateComponents([.year,.month,.day,.hour,.minute],from:fire)
            let trigger = UNCalendarNotificationTrigger(dateMatching:parts,repeats:false)
            do { try await center.add(UNNotificationRequest(identifier:"plan|"+e.id,content:msg,trigger:trigger)) }
            catch { return "部分提醒未排入，请检查通知权限。" }
        }
        return future.count > limit ? "已排入最近 \(limit) 条个人提醒，请定期打开时序补排。" : ""
    }
}

struct PlanPlot:View {
    let rows:[PlanEntry]
    let now:Int?
    let edit:(PlanEntry)->Void
    let add:(Int)->Void
    private var low:Int { min(7,(rows.map(\.start).min() ?? 420)/60) }
    private var high:Int { max(23,((rows.map(\.end).max() ?? 1380)+59)/60) }
    private func scale(_ m:Int) -> CGFloat { CGFloat(m-low*60)*1.14 }
    private var lanes:[Int] {
        var ends:[Int] = [], out:[Int] = []
        for e in rows {
            if let i = ends.firstIndex(where: { $0<=e.start }) { ends[i] = e.end; out.append(i) }
            else { out.append(ends.count); ends.append(e.end) }
        }
        return out
    }
    var body: some View {
        GeometryReader { g in
            let assigned = lanes
            let width = (g.size.width-50)/CGFloat((assigned.max() ?? 0)+1)
            ZStack(alignment:.topLeading) {
                Color.clear.contentShape(Rectangle()).onTapGesture { p in
                    add(min(1410,max(0,(Int(p.y/1.14)+low*60)/15*15)))
                }
                ForEach(low...high,id:\.self) { h in
                    HStack {Text(String(format:"%02d:00",h)).font(.caption2.monospacedDigit()).frame(width:42)
                        Rectangle().fill(.secondary.opacity(0.18)).frame(height:1)
                    }.foregroundStyle(.secondary).offset(y:scale(h*60)-7).allowsHitTesting(false)
                }
                ForEach(rows.indices,id:\.self) { i in
                    let e = rows[i]
                    let height = max(7,CGFloat(e.end-e.start)*1.14-2)
                    Button {edit(e)} label: {
                        VStack(alignment:.leading,spacing:3) {
                            Text(e.title).font(.footnote.bold()).strikethrough(e.done).lineLimit(1)
                            if height>42 { Text(PlanTools.text(e.interval)).font(.caption2.monospacedDigit()) }
                            if height>68 && !e.detail.isEmpty {Text(e.detail).font(.caption).lineLimit(1)}
                        }.padding(.horizontal,7).frame(width:max(8,width-3),height:height,alignment:.leading)
                            .clipped().background(e.kind.color.opacity(0.18),in:RoundedRectangle(cornerRadius:7))
                            .overlay(alignment:.leading){Capsule().fill(e.kind.color).frame(width:3)}
                    }.buttonStyle(.plain).offset(x:50+CGFloat(assigned[i])*width,y:scale(e.start))
                }
                if let now, now>=low*60 && now<=high*60 {
                    Rectangle().fill(.red).frame(height:2).offset(y:scale(now)).allowsHitTesting(false)
                }
            }
        }.frame(height:scale(high*60)).padding(.vertical,12)
    }
}
