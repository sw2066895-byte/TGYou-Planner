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
    private let accent = Color(red: 0.37, green: 0.28, blue: 0.84)
    private var file: URL { AppPaths.container.appendingPathComponent("personal-timeline-v1.json") }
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
        return list.sorted { $0.start == $1.start ? $0.end < $1.end : $0.start < $1.start }
    }
    private func load() {
        guard FileManager.default.fileExists(atPath:file.path) else { return }
        guard let data = JsonFileStore.read([PlanEntry].self,from:file),
              data.allSatisfy({ $0.start >= 0 && $0.end <= 1440 && $0.end > $0.start }) else {
            blocked = true
            problem = "本机日程读取失败。为保护原记录，已暂停写入。"
            return
        }
        saved = data
        blocked = false
    }
    private func update(_ entry: PlanEntry, remove: Bool = false) -> Bool {
        guard !blocked, !entry.imported else { return false }
        var items = saved.filter { $0.id != entry.id }
        if !remove { items.append(entry) }
        guard JsonFileStore.write(items,to:file) else {
            problem = "日程保存失败，请检查本机可用空间。"
            return false
        }
        saved = items
        return true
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
    var body: some View {
        NavigationStack {
            TimelineView(.everyMinute) { tick in
                let rows = entries(day)
                let free = PlanMath.gaps(rows,from:lower(tick.date))
                ScrollView {
                    VStack(alignment:.leading,spacing:18) {
                        calendarStrip
                        availability(rows,free)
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
                            Button { begin(free) } label: { Label("添加",systemImage:"plus") }
                                .buttonStyle(.borderedProminent).disabled(blocked)
                        }
                        if rows.isEmpty {
                            Button { begin(free) } label: {
                                Label("添加课程、会议或自习",systemImage:"calendar.badge.plus")
                                    .frame(maxWidth:.infinity,minHeight:70)
                            }.buttonStyle(.bordered).disabled(blocked)
                        }
                        ForEach(rows) { item in
                            row(item,conflict:rows.contains(where: { item.conflicts($0) }))
                        }
                        weekly
                        Text("手动安排仅保存在这台设备上，切换教务账号仍可见。课程和固定事务请在原页面修改。")
                            .font(.caption).foregroundStyle(.secondary)
                    }.padding(18)
                }
                .background(Color(uiColor:.systemGroupedBackground))
                .sheet(item:$editor) { e in
                    PlanEditor(entry:e,existing:saved.contains(where:{$0.id==e.id}),
                               others:rows,earliest:lower(tick.date)) { entry, remove in
                        update(entry,remove:remove)
                    }
                }
            }
            .navigationTitle("时间轴").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.topBarLeading) {
                    Button("今天") { day = Date() }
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
            .alert("本机存储",isPresented:Binding(get:{!problem.isEmpty && editor == nil},set:{if !$0 {problem=""}})) {
                Button("知道了") { problem = "" }
            } message: { Text(problem) }
            .onAppear { load() }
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
                        .background(selected ? accent : Color.clear,in: RoundedRectangle(cornerRadius:14))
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
         .background(LinearGradient(colors:[Color(red:0.15,green:0.13,blue:0.34),accent],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:23))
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
                    Text(e.kind.rawValue).font(.caption.bold()).foregroundStyle(e.kind.color)
                    Text(e.title).font(.headline).strikethrough(e.done)
                    if !e.detail.isEmpty { Text(e.detail).font(.footnote).foregroundStyle(.secondary) }
                    if conflict { Label("时间冲突",systemImage:"exclamationmark.triangle").font(.caption.bold()).foregroundStyle(.red) }
                }
                Spacer()
                if e.imported { Image(systemName:"lock").foregroundStyle(.secondary).font(.caption) }
                else {
                    Button {
                        var changed = e
                        changed.done.toggle()
                        _ = update(changed)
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
                let minutes = all.filter { $0.kind == kind }.reduce(0) { $0 + $1.interval.count }
                HStack {
                    Circle().fill(kind.color).frame(width:9,height:9)
                    Text(kind.rawValue)
                    Spacer()
                    Text(PlanMath.duration(minutes)).monospacedDigit()
                }.font(.subheadline).padding(.top,8)
            }
            Text("按条目累计，重叠安排分别计入。上方空档已去重。")
                .font(.caption).foregroundStyle(.secondary).padding(.top,8)
        }.padding(16).background(Color(uiColor:.secondarySystemGroupedBackground),in:RoundedRectangle(cornerRadius:18))
    }
}
