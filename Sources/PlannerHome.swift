import Combine
import EventKit
import SwiftUI

extension PlanKind {
    var color: Color {
        switch self {
        case .course: return .blue
        case .work: return Color(red: 0.89, green: 0.27, blue: 0.35)
        case .lab: return .purple
        case .study: return .orange
        case .life: return .teal
        }
    }
}

@MainActor
struct PlannerHome: View {
    var onLogin: (() -> Void)? = nil
    @Environment(AppModel.self) private var model
    @State private var day = Date()
    @State private var saved: [PlanEntry] = []
    @State private var editor: PlanEntry?
    @State private var problem = ""
    @State private var blocked = false
    @State private var folding = true
    @State private var choosing = false
    private let cal = Calendar(identifier: .gregorian)
    @StateObject private var sync = PlanCalendarSync()
    @Environment(\.scenePhase) private var phase
    @Environment(\.colorScheme) private var scheme
    @State private var feature:PlanFeature?
    @State private var status = ""
    @AppStorage("plan.plot") private var plot = false
    @AppStorage("plan.tint") private var theme = 0
    @AppStorage("plan.lunch") private var lunch = true
    @AppStorage("plan.meals") private var meals = false
    @AppStorage("plan.buffer") private var buffer = 0
    @AppStorage("plan.limit") private var limit = 0
    private var ink: Color {
        if theme == 1 {return Color(red:0.05,green:0.36,blue:0.72)}
        if theme == 2 {return Color(red:0.02,green:0.43,blue:0.38)}
        return Color(red:0.37,green:0.28,blue:0.84)
    }
    private var accent: Color {
        guard scheme == .dark else {return ink}
        if theme == 1 {return Color(red:0.42,green:0.76,blue:1)}
        if theme == 2 {return Color(red:0.37,green:0.88,blue:0.76)}
        return Color(red:0.71,green:0.65,blue:1)
    }
    private var file:URL { PlanSignals.file }
    private var rules:PlanRules { PlanRules(lunch:lunch,buffer:buffer,meals:meals,workLimit:limit) }
    private var context:PlanContext {
        PlanContext(day:day,saved:saved,rules:rules,entries:{entries($0)},change:{change($0,$1)})
    }
    private func key(_ d: Date) -> String {
        let p = cal.dateComponents([.year,.month,.day], from:d)
        return String(format:"%04d-%02d-%02d",p.year ?? 0,p.month ?? 0,p.day ?? 0)
    }
    private func shifted(_ d: Date,_ n: Int) -> Date {
        cal.date(byAdding:.day,value:n,to:d) ?? d
    }
    private var monday: Date { shifted(day,1-WeekdayIndex.mondayBased(from:day,calendar:cal)) }
    private var week: [Date] { (0..<7).map { shifted(monday,$0) } }
    private func entries(_ date: Date) -> [PlanEntry] {
        let k = key(date)
        var list = saved.filter { $0.day == k }
        let weekday = WeekdayIndex.mondayBased(from:date,calendar:cal)
        if model.isLoggedIn {
            for b in model.settings.busyBlocks where b.dayOfWeek == weekday && b.endMin > b.startMin {
                list.append(PlanEntry(id:"busy-\(b.id)",day:k,title:b.title,detail:"固定事务",kind:.life,
                                      start:b.startMin,end:b.endMin,imported:true))
            }
            if case .active(let w) = EffectiveCourses.phase(model.settings,term:model.scheduleTerm,now:date,calendar:cal) {
                let periods = model.periodTimes
                for (i,c) in model.courses(forWeek:w).enumerated() where c.dayOfWeek == weekday {
                    guard let a = periods.first(where:{ $0.period == c.startPeriod }),
                          let b = periods.first(where:{ $0.period == c.endPeriod }) else { continue }
                    let start = a.startHour*60+a.startMinute, end = b.endHour*60+b.endMinute
                    guard end > start else { continue }
                    list.append(PlanEntry(id:"course-\(i)",day:k,title:c.name,detail:c.place,kind:.course,
                                          start:start,end:end,imported:true))
                }
            }
        }
        let external = sync.rows(date,local:list)
        list += external
        return list.sorted { $0.start == $1.start ? $0.end < $1.end : $0.start < $1.start }
    }
    private func load() {
        sync.reload()
        if FileManager.default.fileExists(atPath:file.path) {
            guard let data = JsonFileStore.read([PlanEntry].self,from:file),
                  Set(data.map(\.id)).count == data.count,
                  data.allSatisfy({ $0.start >= 0 && $0.end <= 1440 && $0.end > $0.start }) else {
                blocked = true
                problem = "本机日程读取失败。为保护原记录，已暂停写入。"
                return
            }
            let merged = sync.pull(data)
            if merged == data || JsonFileStore.write(merged,to:file) { saved = merged }
            else { saved = data; problem = "日历更新未能保存，已保留原有数据。" }
        }
        blocked = false
        PlanSignals.refresh(model)
    }
    private func change(_ incoming:[PlanEntry],_ replacing:Set<String>) -> Bool {
        guard !blocked, incoming.allSatisfy({!$0.imported && $0.start >= 0 && $0.end <= 1440 && $0.end > $0.start}) else { return false }
        let items = saved.filter { !replacing.contains($0.id) } + incoming
        guard Set(items.map(\.id)).count == items.count, JsonFileStore.write(items,to:file) else {
            problem = "日程保存失败，请检查本机可用空间。"
            return false
        }
        let changed = incoming.filter { e in
            !saved.contains(where:{ $0.id == e.id && $0.day == e.day && $0.start == e.start && $0.end == e.end && $0.title == e.title })
        }
        saved = items
        sync.push(changed,removed:replacing.subtracting(Set(incoming.map(\.id))))
        PlanSignals.refresh(model)
        return true
    }
    @ViewBuilder private func upcoming(_ now:Date) -> some View {
        let targets = CampusClock.sorted(saved.filter { e in
            guard !e.done, e.exam == true || e.homework == true || e.deadline == true, let start = PlanDates.instant(e) else {return false}
            return start >= now || (e.exam == true && start.addingTimeInterval(Double(e.end-e.start)*60)>now)
        })
        let late = saved.filter{ $0.isDue && !$0.done && (PlanDates.instant($0) ?? .distantFuture)<now }
        if !targets.isEmpty || !late.isEmpty {
            VStack(alignment:.leading,spacing:10) {
                HStack {
                    Text("近期截止与考试").font(.headline)
                    Spacer()
                    if let older = CampusClock.sorted(late).last {
                        Button("逾期 \(late.count) 项") {editor = older}.font(.footnote.bold()).foregroundStyle(.red)
                    }
                }
                ForEach(Array(targets.prefix(3))) { e in
                    Button {editor = e} label: {
                        HStack {
                            Text(e.badge).font(.caption.bold()).foregroundStyle(e.kind.color)
                            Text(e.title).font(.subheadline).lineLimit(1)
                            Spacer()
                            Text(e.countdown(now)).font(.caption.weight(.medium).monospacedDigit()).foregroundStyle(accent)
                        }.padding(.vertical,3)
                    }.buttonStyle(.plain)
                }
            }.padding(14).background(Color(uiColor:.secondarySystemGroupedBackground),in:RoundedRectangle(cornerRadius:16))
        }
    }
    private var tools:some View {
        LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:6),count:4),spacing:14) {
            ForEach([PlanFeature.smart,.calendar,.study,.arrange]) { f in
                Button { feature = f } label: {
                    VStack(spacing:6) {
                        Image(systemName:f.symbol).font(.title3).frame(width:36,height:32)
                            .foregroundStyle(f == .calendar && sync.readable ? .green : accent)
                        Text(f.rawValue).font(.caption).lineLimit(1).minimumScaleFactor(0.75).foregroundStyle(.primary)
                    }.frame(maxWidth:.infinity)
                }.buttonStyle(.plain)
            }
        }.padding(.vertical,12).background(Color(uiColor:.secondarySystemGroupedBackground),in:RoundedRectangle(cornerRadius:18))
    }
    private func begin(_ gaps: [Range<Int>]) {
        let candidate = gaps.first(where:{ $0.count >= 30 }) ?? gaps.first
        let start = candidate?.lowerBound ?? 540
        editor = PlanEntry(day:key(day),title:"",kind:.work,start:start,
                           end:min(candidate?.upperBound ?? 1380,start+60))
    }
    private func lower(_ now: Date) -> Int {
        if cal.isDate(day,inSameDayAs:now) {
            return max(420,cal.component(.hour,from:now)*60 + cal.component(.minute,from:now))
        }
        return day < now ? 1380 : 420
    }
    @StateObject private var studio = Studio()
    @ObservedObject private var inbox = StudioInbox.shared
    @State private var section = 0
    @State private var campus:CampusPage?
    private enum CampusPage:String, Identifiable {
        case profile="学校账号与设置",home="校园信息",schedule="教务周课表",discover="学习工具"
        var id:String {rawValue}
    }
    private func offerNotice() {
        if !inbox.text.isEmpty && editor == nil && feature == nil && campus == nil && !choosing {feature = .notice}
    }
    private var workbench:some View {
        NavigationStack {
            List {
                Section("学生工作") {StudioMenu(group:[.board,.work,.pending,.notice],open:{feature = $0})}
                Section("学业") {StudioMenu(group:[.homework,.exams,.finals,.smart],open:{feature = $0})}
                Section("时间管理") {StudioMenu(group:[.arrange,.analysis,.study,.seat],open:{feature = $0})}
                if !studio.error.isEmpty {Text(studio.error).foregroundStyle(.red)}
            }.navigationTitle("工作台")
        }
    }
    private var account:some View {
        NavigationStack {
            List {
                Section("时序 3.0") {StudioMenu(group:[.settings,.calendar,.analysis,.pair],open:{feature = $0})}
                Section("生活服务") {StudioMenu(group:[.life,.utilities,.parcels,.seat,.study],open:{feature = $0})}
                Section("校园账号") {
                    if let login = onLogin {Button("连接教务课表",action:login)}
                    else {
                        ForEach([CampusPage.profile,.schedule,.home,.discover]) {p in Button(p.rawValue){campus=p}}
                    }
                }
                if !status.isEmpty { Text(status).font(.footnote) }
                if !studio.error.isEmpty {Text(studio.error).foregroundStyle(.red)}
                Text("本机记录在切换校园账号后仍然可见，请勿在共用设备上存入敏感信息。").font(.footnote)
            }.navigationTitle("我的")
        }
    }
    var body:some View {
        TabView(selection:$section) {
            StudioHome(context:context,open:{day=Date();feature=$0},edit:{editor=$0},showSchedule:{day=Date();section=1})
                .tabItem{Label("今日",systemImage:"sun.max.fill")}.tag(0)
            timeline.tabItem{Label("日程",systemImage:"calendar")}.tag(1)
            NavigationStack { PlanAsk(context:context,edit:{editor=$0}) }
                .tabItem{Label("AI 助理",systemImage:"sparkles")}.tag(2)
            workbench.tabItem{Label("工作台",systemImage:"square.grid.2x2.fill")}.tag(3)
            account.tabItem{Label("我的",systemImage:"person.crop.circle.fill")}.tag(4)
        }
        .sheet(item:$campus,onDismiss:{load();offerNotice()}) { page in
            Group {
                switch page {
                case .profile: ProfileView()
                case .home: HomeView()
                case .schedule: ScheduleView()
                case .discover: DiscoverView()
                }
            }.presentationDragIndicator(.visible)
        }
        .sheet(item:$editor,onDismiss:{offerNotice()}) { e in PlanEditor(entry:e,context:context) }
        .sheet(item:$feature,onDismiss:{load();offerNotice()}) { f in PlanHub(route:f,context:context,sync:sync) }
        .onChange(of:inbox.text,initial:true){_,_ in offerNotice()}
        .onChange(of:choosing){_,_ in offerNotice()}
        .environmentObject(studio)
        .tint(accent)
            .alert("本机存储",isPresented:Binding(get:{!problem.isEmpty && editor == nil},set:{if !$0 {problem=""}})) {
                Button("知道了") { problem = "" }
            } message: { Text(problem) }
            .onAppear { load() }
            .task(id:phase) {
                if phase == .active {await CampusAlerts.checkShipments();await StudioSync.homework()}
            }
            .onChange(of:phase) { _,next in if next == .active {load()} }
            .onReceive(NotificationCenter.default.publisher(for:.EKEventStoreChanged)
                .debounce(for:.milliseconds(500),scheduler:RunLoop.main)) { _ in
                    if sync.active {load()}
                }
            .task(id:saved) {
                let result = await PlanSignals.notify(saved)
                if !Task.isCancelled {status = result}
            }
    }
    private var timeline: some View {
        NavigationStack {
            TimelineView(.everyMinute) { tick in
                let rows = entries(day)
                let free = PlanMath.gaps(rows,from:lower(tick.date))
                ScrollView {
                    VStack(alignment:.leading,spacing:18) {
                        calendarStrip
                        availability(rows,free)
                        upcoming(tick.date)
                        tools
                        if !status.isEmpty {Text(status).font(.footnote).foregroundStyle(.orange)}
                        if sync.active && !sync.message.isEmpty {
                            Button(sync.message) {feature = .calendar}.font(.footnote)
                        }
                        if let login = onLogin {
                            Button("本机模式 · 连接教务课表", action:login).font(.subheadline)
                        } else if model.schedule == nil {
                            Text("课表待同步，空档仅按已有安排计算。").font(.footnote)
                        } else if !EffectiveCourses.phase(model.settings,term:model.scheduleTerm,now:day,calendar:cal).isActive {
                            Text("该日期不在当前教学周内，仅展示个人安排和固定事务。").font(.footnote)
                        }
                        HStack {
                            Text("当日安排").font(.title3.bold())
                            Spacer()
                            Button { plot.toggle() } label: { Image(systemName:plot ? "list.bullet":"calendar.day.timeline.left") }
                                .accessibilityLabel(plot ? "切换到列表" : "切换到时间图")
                            Button { begin(rules.slots(rows,on:day)) } label: { Label("添加",systemImage:"plus") }
                                .buttonStyle(.borderedProminent).disabled(blocked)
                        }
                        if !plot && rows.isEmpty {
                            Button { begin(rules.slots(rows,on:day)) } label: {
                                Label("添加课程、会议或自习",systemImage:"calendar.badge.plus")
                                    .frame(maxWidth:.infinity,minHeight:70)
                            }.buttonStyle(.bordered).disabled(blocked)
                        }
                        if plot {
                            PlanPlot(rows:rows,now:cal.isDate(day,inSameDayAs:tick.date) ? PlanDates.minute(tick.date) : nil,
                                edit:{ if !$0.imported && !blocked {editor = $0} },
                                add:{ if !blocked {begin([$0..<min($0+60,1439)])} })
                        } else {
                            ForEach(rows) { item in
                                row(item,conflict:rows.contains(where: { item.conflicts($0) }))
                            }
                        }
                        weekly
                        Text("个人安排保存在本机，切换教务账号仍可见。授权同步后，日历账户也会保存对应事件。带锁的安排请到来源处修改。")
                            .font(.caption).foregroundStyle(.secondary)
                    }.padding(18)
                }
                .background(Color(uiColor:.systemGroupedBackground))
            }
            .navigationTitle("时间轴").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.topBarLeading) {
                    Button("今天") { day = Date() }
                }
                ToolbarItem(placement:.topBarTrailing) {
                    Button { feature = .settings } label: {Image(systemName:"gearshape")}.accessibilityLabel("偏好设置")
                }
                ToolbarItem(placement:.topBarTrailing) {
                    Button { choosing = true } label: { Image(systemName:"calendar") }.accessibilityLabel("选择日期")
                }
            }
            .sheet(isPresented:$choosing) {
                DatePicker("选择日期",selection:$day,displayedComponents:.date)
                    .datePickerStyle(.graphical).padding().presentationDetents([.medium,.large])
                    .onChange(of:day) { _,_ in choosing = false }
            }
        }.tint(accent)
    }

    private var calendarStrip: some View {
        VStack(spacing:10) {
            HStack {
                Text(day.formatted(.dateTime.year().month().day().weekday(.wide)))
                    .font(.headline)
                Spacer()
                Button { day = shifted(day,-7) } label: { Image(systemName:"chevron.left").frame(width:36,height:36) }.accessibilityLabel("上一周")
                Button { day = shifted(day,7) } label: { Image(systemName:"chevron.right").frame(width:36,height:36) }.accessibilityLabel("下一周")
            }
            HStack(spacing:4) {
                ForEach(week,id:\.self) { d in
                    let selected = cal.isDate(d,inSameDayAs:day)
                    Button { day = d } label: {
                        VStack(spacing:7) {
                            Text(WeekdayIndex.names[WeekdayIndex.mondayBased(from:d)-1]).font(.caption)
                            Text("\(cal.component(.day,from:d))").font(.headline)
                            Circle().fill(entries(d).isEmpty ? Color.clear : (selected ? .white : accent)).frame(width:4,height:4)
                        }
                        .frame(maxWidth:.infinity).padding(.vertical,9)
                        .foregroundStyle(selected ? Color.white : Color.primary)
                        .background(selected ? ink : Color.clear,in: RoundedRectangle(cornerRadius:14))
                    }.buttonStyle(.plain)
                }
            }
        }
    }
    private func availability(_ rows:[PlanEntry],_ free:[Range<Int>]) -> some View {
        let total = free.reduce(0) { $0 + $1.count }
        let best = free.max { $0.count < $1.count }
        return VStack(alignment:.leading,spacing:11) {
            Text("07:00 – 23:00   /   剩余空档").font(.caption.weight(.medium))
            Text(PlanMath.duration(total)).font(.system(size:31,weight:.bold,design:.rounded))
            GeometryReader { g in
                let unit = g.size.width / CGFloat(PlanMath.window.count)
                ZStack(alignment:.leading) {
                    Capsule().fill(.white.opacity(0.18))
                    ForEach(rows) { e in
                        let block = e.interval.clamped(to:PlanMath.window)
                        Rectangle().fill(e.kind.color).frame(width:CGFloat(block.count)*unit)
                            .offset(x:CGFloat(block.lowerBound-420)*unit)
                    }
                }.clipShape(Capsule())
            }.frame(height:12)
            HStack {
                ForEach([7,11,15,19,23],id:\.self) { h in
                    if h != 7 { Spacer() }
                    Text(String(format:"%02d",h))
                }
            }.font(.caption2.monospacedDigit())
            if let best {
                Button { begin([best]) } label: {
                    HStack {
                        Text("最长空档  \(PlanMath.clock(best.lowerBound)) – \(PlanMath.clock(best.upperBound))")
                        Spacer()
                        Image(systemName:"plus.circle")
                    }.padding(.vertical,6)
                }.disabled(blocked)
            } else { Text("当日可安排时段已结束或排满").font(.subheadline) }
        }.padding(20).foregroundStyle(.white)
         .background(LinearGradient(colors:[Color(red:0.15,green:0.13,blue:0.34),ink],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:23))
    }
    private func row(_ e:PlanEntry,conflict:Bool) -> some View {
        HStack(alignment:.top,spacing:12) {
            VStack(alignment:.leading,spacing:6) {
                Text(PlanMath.clock(e.start)).font(.subheadline.bold())
                Text(PlanMath.clock(e.end)).font(.caption).foregroundStyle(.secondary)
            }.monospacedDigit().padding(.top,12)
            HStack {
                RoundedRectangle(cornerRadius:3).fill(e.kind.color).frame(width:4)
                VStack(alignment:.leading,spacing:5) {
                    Text(e.pickup == true && e.done ? "已取件" : e.badge).font(.caption.bold()).foregroundStyle(e.kind.color)
                    Text(e.title).font(.headline).strikethrough(e.done)
                    if let owner = e.owner,!owner.isEmpty { Label(owner,systemImage:"person").font(.caption) }
                    if !e.detail.isEmpty { Text(e.detail).font(.footnote).foregroundStyle(.secondary) }
                    if conflict { Label("时间冲突",systemImage:"exclamationmark.triangle").font(.caption.bold()).foregroundStyle(.red) }
                }
                Spacer()
                if e.imported { Image(systemName:"lock").foregroundStyle(.secondary).font(.caption) }
                else {
                    Button {
                        var changed = e
                        changed.done.toggle()
                        if !changed.done {changed.actual = nil}
                        _ = change([changed],[e.id])
                    } label: {
                        Image(systemName:e.done ? "checkmark.circle.fill" : "circle").font(.title2).frame(width:40,height:44)
                    }.accessibilityLabel(e.done ? "恢复待办" : "标记完成").disabled(blocked)
                }
            }.padding(12).background(Color(uiColor:.secondarySystemGroupedBackground),in:RoundedRectangle(cornerRadius:16))
             .contentShape(Rectangle()).onTapGesture { if !e.imported && !blocked { editor = e } }
        }
    }
    private var weekly: some View {
        let all = week.flatMap { entries($0) }
        return DisclosureGroup("本周计划时长",isExpanded:$folding) {
            ForEach(PlanKind.allCases,id:\.self) { kind in
                let group = all.filter { $0.kind == kind }
                let actual = group.compactMap(\.actual)
                let minutes = group.reduce(0) { $0 + $1.interval.count }
                HStack {
                    Circle().fill(kind.color).frame(width:9,height:9)
                    Text(kind.rawValue)
                    Spacer()
                    if !actual.isEmpty {Text("实际 "+PlanMath.duration(actual.reduce(0,+))).font(.caption).foregroundStyle(.secondary)}
                    Text(PlanMath.duration(minutes)).monospacedDigit()
                }.font(.subheadline).padding(.top,8)
            }
            Text("按条目累计计划，实际仅计已填写的投入。Apple 日历的外部事件计入生活。空档已去重。")
                .font(.caption).foregroundStyle(.secondary).padding(.top,8)
        }.padding(16).background(Color(uiColor:.secondarySystemGroupedBackground),in:RoundedRectangle(cornerRadius:18))
    }
}
