import SwiftUI

struct PlanRooms: View {
    @Environment(AppModel.self) private var model
    let context:PlanContext
    let edit:(PlanEntry)->Void
    @State private var campus = "02"
    @State private var numbers = Set<Int>()
    @State private var rooms:[FreeClassroom.Entry] = []
    @State private var message = ""
    @State private var loading = false
    @State private var preferred = ""
    private var available:[PeriodTime] {
        let gaps = context.rules.slots(context.entries(context.day),on:context.day)
        return model.periodTimes.filter { period in
            let s = period.startHour*60+period.startMinute, e = period.endHour*60+period.endMinute
            return e>s && period.period<=10 && gaps.contains{$0.lowerBound<=s && $0.upperBound>=e}
        }.sorted{$0.period<$1.period}
    }
    private var selected:[PeriodTime] { available.filter{numbers.contains($0.period)} }
    private var range:Range<Int>? {
        guard let a = selected.first,let b = selected.last,selected.count == numbers.count,
              b.period-a.period+1 == selected.count else {return nil}
        let s = a.startHour*60+a.startMinute, e = b.endHour*60+b.endMinute
        guard context.rules.slots(context.entries(context.day),on:context.day).contains(where:{$0.lowerBound<=s && $0.upperBound>=e}) else{return nil}
        return s..<e
    }
    var body: some View {
        Form {
            Section(PlanDates.key(context.day)+" · 可用节次") {
                if !model.isLoggedIn || model.schedule == nil {
                    Text("请先在时间轴连接教务并同步当前学期课表。")
                } else {
                    Picker("校区",selection:$campus) { Text("东区").tag("02");Text("西区").tag("01") }.pickerStyle(.segmented)
                    if available.isEmpty {Text("今天没有可容纳一整节课的剩余空档。")}
                    ForEach(available,id:\.period) { p in
                        Button {
                            if numbers.contains(p.period) { numbers.remove(p.period) } else { numbers.insert(p.period) }
                        } label: {
                            HStack {
                                Text("第 \(p.period) 节     \(p.startText) – \(p.endText)")
                                Spacer()
                                Image(systemName:numbers.contains(p.period) ? "checkmark.circle.fill" : "circle")
                            }
                        }
                    }
                    if !numbers.isEmpty && range == nil { Text("请选择连续节次，课间也要留空。").font(.footnote) }
                    Button("查询所选时段的空教室") { search() }.disabled(range == nil || loading)
                }
            }.disabled(loading)
            if loading { ProgressView("等待教务返回…") }
            if !message.isEmpty { Text(message).font(.footnote) }
            if let interval = range, !rooms.isEmpty {
                Section("选择教室后可添加自习") {
                    TextField("筛选楼栋或房间",text:$preferred)
                    ForEach(rooms.filter{preferred.isEmpty || ($0.buildingName+$0.room).localizedCaseInsensitiveContains(preferred)}) { r in
                        Button {
                            edit(PlanEntry(day:PlanDates.key(context.day),title:"自习",detail:r.buildingName+" "+r.room,
                                           kind:.study,start:interval.lowerBound,end:interval.upperBound))
                        } label: {
                            HStack { Text(r.buildingName+" "+r.room);Spacer();Text(r.capacityText).font(.caption) }
                        }
                    }
                }
            }
        }.navigationTitle("找自习室")
        .onChange(of:numbers) { _,_ in rooms=[];message="" }
        .onChange(of:campus) { _,_ in rooms=[];message="" }
    }
    private func search() {
        guard let term = model.scheduleTerm,case .active(let week) = EffectiveCourses.phase(model.settings,term:term,now:context.day) else {
            message = "日期不在已同步学期内，请检查校历。";return
        }
        let building = campus+"|"
        let target = PlanDates.key(context.day)
        let periods = numbers.sorted().map{String($0)}.joined(separator:",")
        let termID = "\(term.xnm)-\(term.xnm+1)-\(term.term)-1"
        loading = true;rooms=[];message=""
        Task {
            defer { loading = false }
            do {
                let page = try await Task.detached {
                    try FreeClassroomRepository().fetch(building:building,date:target,week:week,periods:periods,term:termID)
                }.value
                guard page.querySucceeded,Set(page.sections.map(\.period))==numbers,let first = page.sections.first else {
                    message = page.note.isEmpty ? "教务未返回完整节次，请重新登录或稍后重试。" : page.note
                    return
                }
                let valid = first.rooms.filter { room in
                    room.campus == campus && !room.buildingName.isEmpty && page.sections.allSatisfy { sec in sec.rooms.contains { $0.id == room.id } }
                }
                let end = range?.upperBound ?? 1440
                let place = context.entries(context.day).first(where:{$0.kind == .course && $0.start>=end})?.detail ?? ""
                rooms = valid.sorted { a,b in
                    let nearA = place.contains(a.buildingName), nearB = place.contains(b.buildingName)
                    return nearA == nearB ? a.capacity > b.capacity : nearA
                }
                message = rooms.isEmpty ? "教务本次没有返回符合条件的教室。" : "共 \(rooms.count) 间，按下节课地点匹配楼栋优先，再按座位数排列。查询结果不等于预约，现场使用请遵守学校安排。"
            } catch { message = error.localizedDescription }
        }
    }
}

struct PlanTogether: View {
    let context:PlanContext
    let edit:(PlanEntry)->Void
    @State private var incoming = ""
    @State private var minimum = 60
    @State private var offset = 0
    private var day: Date { PlanDates.shift(context.day,offset) }
    private func slots(_ d:Date) -> [Range<Int>] { context.rules.slots(context.entries(d),on:d) }
    private func line(_ d:Date) -> String {
        let s = slots(d).map(PlanTools.text)
        return PlanDates.key(d)+" "+(s.isEmpty ? "无空档" : s.joined(separator:" "))
    }
    private var week: String { (0...6).map{ line(PlanDates.shift(context.day,$0)) }.joined(separator:"\n") }
    private var matched:String? {
        let lines = incoming.components(separatedBy:.newlines)
        if let row = lines.first(where:{$0.hasPrefix(PlanDates.key(day))}) {return row}
        if !incoming.isEmpty && lines.count==1 && PlanNotice.matches(#"\d{4}-\d\d-\d\d"#,incoming).isEmpty { return incoming }
        return nil
    }
    var body: some View {
        Form {
            Section("只分享空档，不包含课程名、地点和账号") {
                Text(line(day)).font(.callout.monospacedDigit()).textSelection(.enabled)
                ShareLink(item:line(day)) { Label("分享这一天",systemImage:"square.and.arrow.up") }
                ShareLink(item:week) { Label("分享从所选日开始的七天",systemImage:"calendar") }
            }
            Section("粘贴对方自愿分享的空档") {
                TextField("例如 14:00–17:30 19:00–21:00",text:$incoming,axis:.vertical).lineLimit(2...7)
                Stepper(PlanDates.key(day),value:$offset,in:0...6)
                Stepper("至少 \(minimum) 分钟",value:$minimum,in:15...240,step:15)
            }
            Section("共同空闲") {
                if let row = matched {
                    StudioStrip(title:"我的空档 · 07:00 – 23:00",ranges:slots(day))
                    StudioStrip(title:"对方空档 · 07:00 – 23:00",ranges:PlanTools.parseSlots(row))
                    let pairs = PlanTools.common(slots(day),PlanTools.parseSlots(row)).filter{$0.count>=minimum}
                    if pairs.isEmpty { Text("请核对时间格式，或尝试缩短时长。") }
                    ForEach(pairs,id:\.self) { r in
                        Button("约在 "+PlanTools.text(r)) {
                            edit(PlanEntry(day:PlanDates.key(day),title:"两个人的时间",kind:.life,start:r.lowerBound,end:r.lowerBound+minimum))
                        }
                    }
                } else { Text("等待所选日期的空档。纯时间行默认按上方日期计算。") }
            }
        }.navigationTitle("两人空档").scrollDismissesKeyboard(.interactively)
    }
}

struct PlanExamList: View {
    @Environment(AppModel.self) private var model
    let context: PlanContext
    let edit:(PlanEntry)->Void
    @State private var page: ScoreRepository.ExamsPage?
    @State private var hint = ""
    @State private var busy = false
    var body: some View {
        List {
            Section("考前规划") {
                Button("手动添加考试") {
                    edit(PlanEntry(day:PlanDates.key(context.day),title:"",kind:.course,start:540,end:660,alert:60,exam:true))
                }
                ForEach(CampusClock.sorted(context.saved.filter{$0.exam == true && !$0.done})) { e in
                    Button { edit(e) } label: {PlanTick(entry:e)}.buttonStyle(.plain)
                }
            }
            Section("从教务导入") {
                if model.isLoggedIn {
                    Button("读取教务考试安排") { fetch() }.disabled(busy)
                    if busy { ProgressView() }
                    if !hint.isEmpty { Text(hint) }
                    if let page {
                        ForEach(Array(page.items.indices),id:\.self) { i in
                            let item = page.items[i]
                            Button {
                                let n = PlanNotice(item.timeText)
                                let fallback = item.startAt>0 ? Date(timeIntervalSince1970:Double(item.startAt)/1000) : context.day
                                let s = n.times.first ?? (item.startAt>0 ? PlanDates.minute(fallback) : 540)
                                let end = n.times.count>1 && n.times[1]>s ? n.times[1] : min(1439,s+120)
                                let key = PlanDates.key(n.date ?? fallback)
                                let old = context.saved.first{$0.exam == true && $0.title == item.course && $0.day == key}
                                edit(old ?? PlanEntry(day:key,title:item.course,detail:item.place,
                                               kind:.course,start:s,end:end,alert:60,exam:true))
                            } label: {
                                VStack(alignment:.leading) {
                                    Text(item.course); Text(item.timeText).font(.caption)
                                }
                            }
                        }
                    }
                    Text("点选后核对日期和起止时间，缺失结束时间默认预留两小时。").font(.caption)
                } else { Text("连接教务后可从学校读取考试。") }
            }
        }.navigationTitle("考试与复习")
    }
    private func fetch() {
        busy=true;hint="";page=nil
        Task {
            let r = await Task.detached { ScoreRepository().fetchExams() }.value
            busy=false
            switch r {
            case .success(let value): page=value; if value.items.isEmpty {hint="未查询到考试。"}
            case .failure(let error): hint=error.errorDescription ?? "请检查教务登录状态。"
            }
        }
    }
}
