import UserNotifications
import SwiftUI

struct PlanTick: View {
    let entry:PlanEntry
    var body: some View {
        TimelineView(.everyMinute) { clock in
            let at = PlanDates.instant(entry) ?? .distantFuture
            let urgent = at.timeIntervalSince(clock.date) < 86400 && !entry.done
            VStack(alignment:.leading,spacing:4) {
                Text(entry.title).font(.headline).lineLimit(2).strikethrough(entry.done)
                Text(entry.day+"  "+PlanMath.clock(entry.start)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Text(entry.countdown(clock.date)).font(.subheadline.bold().monospacedDigit())
                    .foregroundStyle(urgent ? Color.red : Color.accentColor)
            }
        }
    }
}

struct PlanHomework:View {
    @AppStorage("studio.todo.enabled") private var watch = false
    @AppStorage("studio.todo.status") private var summary = ""
    let context:PlanContext
    let edit:(PlanEntry)->Void
    @State private var items:[StudyTodo] = []
    @State private var stamp = Date()
    @State private var status = ""
    @State private var busy = false
    @State private var done = false
    @State private var unknown:StudyTodo?
    @State private var chosen = Date()
    private var saved:[PlanEntry] { CampusClock.sorted(context.saved.filter{ $0.homework == true && (done || !$0.done) }) }
    private func add(_ item:StudyTodo,at d:Date) {
        let time = PlanDates.minute(d)
        let day = PlanDates.key(d)
        let title = item.title
        let old = context.saved.first { $0.homework == true && $0.day == day && $0.title == title && $0.detail == item.course }
        edit(old ?? PlanEntry(day:day,title:title,detail:item.course,kind:.study,start:time,end:time+1,alert:60,homework:true))
    }
    var body:some View {
        List {
            Section {
                Button {
                    edit(PlanEntry(day:PlanDates.key(context.day),title:"",kind:.study,start:1439,end:1440,alert:60,homework:true))
                } label: { Label("添加作业",systemImage:"plus.circle.fill") }
                NavigationLink("从微信截图或文字提取") {PlanCapture(context:context,edit:edit)}
                Toggle("显示已完成",isOn:$done)
            }
            Section("我的倒计时") {
                if saved.isEmpty {Text("还没有符合条件的作业。").foregroundStyle(.secondary)}
                ForEach(saved) { e in
                    HStack {
                        Button {
                            var updated = e
                            updated.done.toggle()
                            if !updated.done {updated.actual=nil}
                            _ = context.change([updated],[e.id])
                        } label: {Image(systemName:e.done ? "checkmark.circle.fill":"circle").font(.title2)}
                            .buttonStyle(.borderless).accessibilityLabel("切换完成状态")
                        Button {edit(e)} label: {PlanTick(entry:e)}.buttonStyle(.plain)
                    }
                }
                Text("勾选只更新时序，请在课程平台完成提交。").font(.caption)
            }
            Section("从学习通导入") {
                Toggle("打开时序时检查作业变动",isOn:$watch).onChange(of:watch){_,v in
                    if v {Task{await StudioSync.homework()}}
                    else {
                        summary=""
                        UserDefaults.standard.removeObject(forKey:"studio.todo.history")
                        UserDefaults.standard.removeObject(forKey:"studio.todo.check")
                        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers:["studio.todo"])
                    }
                }
                if watch {Text(summary).font(.caption)}
                Text("登录后回到前台检查，至少间隔 30 分钟。按课程、标题和估算截止时间比对，可能漏报或重复提示。请手动确认导入与改期。").font(.caption)
                NavigationLink("登录或打开学习通") {XuexitongView()}
                Button("读取未完成的作业") { fetch() }.disabled(busy)
                if busy {ProgressView()}
                if !status.isEmpty { Text(status).font(.footnote) }
                ForEach(items) { item in
                    VStack(alignment:.leading,spacing:6) {
                        Text(item.title).font(.headline)
                        Text(item.course+"  "+item.remaining).font(.footnote).foregroundStyle(.secondary)
                        if let d = CampusClock.remaining(item.remaining,now:stamp) {
                            Button("核对 "+PlanDates.key(d)+" "+PlanMath.clock(PlanDates.minute(d))) {add(item,at:d)}
                        } else if unknown?.id == item.id {
                            DatePicker("截止时间",selection:$chosen)
                            Button("核对并导入") { add(item,at:chosen) }
                        } else {
                            Button("手动补充截止时间") {unknown = item;chosen = Date()}
                        }
                    }
                }
            }
        }.navigationTitle("作业倒计时")
    }
    private func fetch() {
        busy = true;items = [];status = "";unknown = nil
        Task {
            defer {busy = false}
            do {
                let result = try await CampusWebLists.todos()
                items = result.0; stamp = Date()
                status = items.isEmpty ? "学习通本次未返回待办。" : "剩余时长按读取时刻估算，请核对平台截止时间。导入后改期需手动调整。"
            } catch {status = (error as? ExpressFailure)?.errorDescription ?? "读取失败，请先登录并在学习通核对。"}
        }
    }
}

struct PlanWeek:View {
    @Environment(AppModel.self) private var model
    let context:PlanContext
    let edit:(PlanEntry)->Void
    @State private var offset = 0
    @State private var onlyCourses = false
    private var first:Date {PlanDates.shift(context.day,7*offset+1-WeekdayIndex.mondayBased(from:context.day))}
    private var days:[Date] {(0...6).map {PlanDates.shift(first,$0)}}
    var body: some View {
        List {
            Section {
                HStack {
                    Button {offset -= 1} label:{Image(systemName:"chevron.left")}.accessibilityLabel("上一周")
                    Spacer()
                    Text(first.formatted(.dateTime.month().day())+" – "+PlanDates.shift(first,6).formatted(.dateTime.month().day())).font(.headline)
                    Spacer()
                    Button {offset += 1} label:{Image(systemName:"chevron.right")}.accessibilityLabel("下一周")
                }.buttonStyle(.borderless)
                if model.isLoggedIn && model.schedule != nil {
                    if case .active(let w) = EffectiveCourses.phase(model.settings,term:model.scheduleTerm,now:first) {
                        Text("第 \(w) 教学周 · 含已同步的教务课程")
                    } else { Text("当前周不在已同步学期内。") }
                } else {Text("显示本机安排。返回时间轴连接教务并同步课表后，可合并查看学校课程。").font(.footnote)}
                Toggle("只看课程和考试",isOn:$onlyCourses)
                Button("添加单次、每周或隔周课程") {
                    let date = PlanDates.shift(context.day,offset*7)
                    edit(PlanEntry(day:PlanDates.key(date),title:"",kind:.course,start:480,end:570,alert:15))
                }
            }
            ForEach(days,id:\.self) { d in daySection(d) }
        }.navigationTitle("智能课表")
    }
    private func daySection(_ d:Date) -> some View {
        let all = context.entries(d)
        let rows = onlyCourses ? all.filter{$0.kind == .course} : all
        let best = context.rules.slots(all,on:d).filter{$0.count>=30}.max{$0.count<$1.count}
        return Section(d.formatted(.dateTime.month().day().weekday(.wide))) {
            if rows.isEmpty { Text("没有已记录的相应安排").font(.footnote).foregroundStyle(.secondary) }
            ForEach(rows) { e in
                let conflict = all.contains { e.conflicts($0) }
                Button {edit(e)} label: {
                    HStack {
                        Capsule().fill(e.kind.color).frame(width:4)
                        VStack(alignment:.leading,spacing:4) {
                            Text(PlanTools.text(e.interval)+"  "+e.title).font(.subheadline.bold())
                            if !e.detail.isEmpty {Text(e.detail).font(.caption).foregroundStyle(.secondary)}
                            if conflict {Label("与其他安排重叠",systemImage:"exclamationmark.triangle").foregroundStyle(.red).font(.caption)}
                        }
                        Spacer()
                        if e.imported { Image(systemName:"lock").font(.caption) }
                    }
                }.buttonStyle(.plain).disabled(e.imported)
            }
            if let best {
                Button("空档 "+PlanTools.text(best)+" · 安排自习") {
                    edit(PlanEntry(day:PlanDates.key(d),title:"自习",kind:.study,start:best.lowerBound,end:min(best.upperBound,best.lowerBound+60)))
                }.font(.footnote)
            }
        }
    }
}

struct PlanLibrary:View {
    let context:PlanContext
    let edit:(PlanEntry)->Void
    var body:some View {
        List {
            Section("座位服务") {
                NavigationLink("登录学习通") { XuexitongView() }
                NavigationLink("查看区域与预约座位") { SeatListView() }
                NavigationLink("我的预约 · 添加签到提醒") {
                    MyReservesView(planImport:{ reserve in
                        let a = Date(timeIntervalSince1970:Double(reserve.startMs)/1000)
                        let b = Date(timeIntervalSince1970:Double(reserve.endMs)/1000)
                        let day = PlanDates.key(a)
                        let place = reserve.room+" "+reserve.seatNum
                        let m = PlanDates.minute(a)
                        let old = context.saved.first{$0.day == day && $0.start == m && $0.title == "图书馆自习" && $0.detail == place}
                        edit(old ?? PlanEntry(day:day,title:"图书馆自习",detail:place,kind:.study,start:m,end:PlanDates.minute(b),alert:15))
                    })
                }
                Text("请在预约页确认提交。成功后打开「我的预约」添加提醒。更改或取消预约后请同步修改本机日程。").font(.caption)
                Link("天津工业大学图书馆",destination:URL(string:"https://lib.tiangong.edu.cn/")!)
            }
            ForEach(0..<2,id:\.self) { i in
                let d = PlanDates.shift(Date(),i)
                let gaps = context.rules.slots(context.entries(d),on:d).filter{$0.count>=45}
                Section(i == 0 ? "今天 · 个人空档" : "明天 · 个人空档") {
                    if gaps.isEmpty {Text("无连续 45 分钟空档")}
                    ForEach(gaps,id:\.self) { gap in
                        Text(PlanTools.text(gap)+"   "+PlanMath.duration(gap.count)).monospacedDigit()
                    }
                    Text("这里只核对日程，开放时间和余座请看预约页。").font(.caption).foregroundStyle(.secondary)
                }
            }
        }.navigationTitle("图书馆预约")
    }
}
