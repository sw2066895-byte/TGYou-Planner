import SwiftUI
import EventKit
import EventKitUI

struct PlanContext {
    let day: Date
    let saved: [PlanEntry]
    let rules: PlanRules
    let entries: (Date) -> [PlanEntry]
    let change: ([PlanEntry],Set<String>) -> Bool
}

struct PlanEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var entry: PlanEntry
    let context: PlanContext
    @State private var deleting = false
    @State private var error = false
    @State private var plan = false
    @State private var count = 3
    @State private var length = 45
    @AppStorage("plan.cal.write") private var autoSync = false
    @State private var calendarExport = false
    @State private var extra = 0
    @State private var cadence = 1
    private var repeatRows:[PlanEntry] { existing ? [] : CampusClock.copies(entry,extra:extra,stride:cadence) }
    private var academic:Bool {entry.exam == true || entry.homework == true}
    private var date: Date { PlanDates.day(entry.day) ?? context.day }
    private var others: [PlanEntry] { context.entries(date).filter { $0.id != entry.id } }
    private var existing: Bool { context.saved.contains { $0.id == entry.id } }
    private var children: [PlanEntry] { context.saved.filter { $0.group == entry.id } }
    private var valid: Bool {
        !entry.title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && entry.end > entry.start
    }
    private var clashes: [PlanEntry] { others.filter { entry.conflicts($0) } }
    private var suggestions: [PlanEntry] {
        guard plan && valid && children.isEmpty && (academic || entry.deadline == true) else { return [] }
        return PlanTools.split(entry,count:academic ? count : 4,length:academic ? length : 15,
                               rules:context.rules,entries:{ d in context.entries(d).filter { $0.id != entry.id } })
    }
    private func time(_ path: WritableKeyPath<PlanEntry,Int>) -> Binding<Date> {
        Binding(get:{ PlanDates.plus(date,entry[keyPath:path]) },
                set:{ entry[keyPath:path] = PlanDates.minute($0) })
    }
    private func save(_ remove:Bool,includingChildren:Bool = false) {
        var draft = entry
        draft.title = draft.title.trimmingCharacters(in:.whitespacesAndNewlines)
        if draft.homework == true { draft.end = draft.start + 1 }
        if !draft.done { draft.actual = nil }
        let ids = includingChildren ? Set(children.map(\.id)+[draft.id]) : Set([draft.id])
        let batch = repeatRows.map { x -> PlanEntry in
            var copy = x
            copy.title = draft.title
            return copy
        }
        if context.change(remove ? [] : [draft]+suggestions+batch,ids) { dismiss() } else { error = true }
    }
    var body: some View {
        NavigationStack {
            Form {
                basics
                warnings
                if !existing && entry.kind == .course && entry.exam != true {
                    Section("重复课程") {
                        Picker("频率",selection:$cadence) {Text("每周").tag(1);Text("隔周").tag(2)}.pickerStyle(.segmented)
                        Stepper("共 \(extra+1) 次",value:$extra,in:0...24)
                        if let last = repeatRows.last {
                            Text("到 \(last.day) 为止。各次独立保存，修改时仅改当前一次。").font(.caption)
                            ForEach(repeatRows) { item in
                                if let d = PlanDates.day(item.day),context.entries(d).contains(where:{item.conflicts($0)}) {
                                    Text(item.day+" 有冲突，保存将保留两条安排").font(.caption).foregroundStyle(.orange)
                                }
                            }
                        }
                    }
                }
                if academic || entry.deadline == true { breakdown }
                Section("提醒与日历") {
                    Picker("提前提醒",selection:Binding(get:{entry.alert ?? -1},set:{entry.alert = $0 < 0 ? nil : $0})) {
                        ForEach([-1,0,5,15,30,60,1440],id:\.self) { n in
                            Text(n == -1 ? "不提醒" : n == 0 ? "准时" : n == 1440 ? "1 天" : "\(n) 分钟").tag(n)
                        }
                    }
                    if let n = entry.alert, let d = PlanDates.instant(entry), d.addingTimeInterval(-Double(n)*60) <= Date() {
                        Text("提醒时间已过，此条不会发通知。").font(.footnote).foregroundStyle(.orange)
                    }
                    if autoSync { Text("已开启日历同步。删除安排也会移除关联的日历事件。").font(.caption) } else {
                    Button("添加到系统日历…") { calendarExport = true }.disabled(!valid)
                    Text("仅复制当前安排，需在日历中确认保存。之后两边独立修改。").font(.caption)
                    }
                }
                if existing { completion }
                if error { Text("本机保存失败，原记录未变。").foregroundStyle(.red) }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(existing ? "编辑安排" : "添加安排").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement:.confirmationAction) {
                    Button(clashes.isEmpty ? "保存" : "仍然保存") { save(false) }.disabled(!valid)
                }
                ToolbarItemGroup(placement:.keyboard) {
                    Spacer()
                    Button("收起") { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),to:nil,from:nil,for:nil) }
                }
            }
            .sheet(isPresented:$calendarExport) { PlanCalendar(entry:entry) }
            .confirmationDialog("删除这条安排？",isPresented:$deleting,titleVisibility:.visible) {
                Button("只删除这条",role:.destructive) { save(true) }
                if !children.isEmpty {
                    Button("同时删除关联的 \(children.count) 条安排",role:.destructive) { save(true,includingChildren:true) }
                }
            }
        }
    }
    private var basics: some View {
        Section {
            TextField("安排名称",text:$entry.title,axis:.vertical).lineLimit(1...3)
            Picker("分类",selection:$entry.kind) {
                ForEach(PlanKind.allCases,id:\.self) { k in Text(k.rawValue).tag(k) }
            }
            .onChange(of:entry.kind) { _,k in
                if k != .work { entry.deadline = nil }
                if k != .course { entry.exam = nil; extra = 0 }
                if k != .study { entry.homework = nil }
                if k != .life { entry.pickup = nil }
                plan = false
            }
            if entry.kind == .work {
                TextField("负责人或班级（仅本机记录）",text:Binding(get:{entry.owner ?? ""},set:{entry.owner = $0}))
                Toggle("设为工作截止节点",isOn:Binding(get:{entry.deadline == true},set:{entry.deadline = $0}))
            }
            if entry.kind == .course {
                Toggle("考试倒计时",isOn:Binding(get:{entry.exam == true},set:{entry.exam = $0}))
            }
            if entry.kind == .study {
                Toggle("作业倒计时",isOn:Binding(get:{entry.homework == true},set:{entry.homework = $0; if $0 {entry.end = entry.start+1}}))
            }
            TextField("地点或备注",text:$entry.detail,axis:.vertical)
            DatePicker("日期",selection:Binding(get:{date},set:{entry.day = PlanDates.key($0)}),displayedComponents:.date)
            DatePicker(entry.isDue ? "截止时刻" : "开始",selection:time(\.start),displayedComponents:.hourAndMinute)
                .onChange(of:entry.start) { old,m in
                    if entry.homework == true {entry.end = m + 1}
                    else if entry.isDue || entry.end <= m { entry.end = min(1440,m+max(1,entry.end-old)) }
                }
            if entry.homework == true {
                Text("截止时刻在时间轴占 1 分钟。可在下方提前安排作业时间。").font(.caption)
            } else {
                DatePicker(entry.isDue ? "收尾结束" : "结束",selection:time(\.end),displayedComponents:.hourAndMinute)
            }
            if entry.end <= entry.start { Text("结束时间须晚于开始时间，跨天请拆开记录。").foregroundStyle(.red) }
            else { Text(PlanMath.duration(entry.end-entry.start)).foregroundStyle(.secondary) }
        }
    }
    @ViewBuilder private var warnings: some View {
        let reserved = context.rules.protected(others,day:entry.day)
        let hits = reserved.filter { entry.conflicts($0) }
        if !hits.isEmpty && entry.end > entry.start {
            Section(clashes.isEmpty ? "触及休息或缓冲时间" : "时间冲突") {
                ForEach(hits) { e in
                    let original = others.first(where: { $0.id == e.id }) ?? e
                    Text("\(PlanTools.text(original.interval))  \(e.title)").foregroundStyle(.red)
                }
                let times = PlanMath.suggestions(for:entry,among:reserved,from:PlanDates.beginning(date))
                if times.isEmpty { Text("当日没有足够长的剩余空档。") }
                ForEach(Array(times.prefix(3)),id:\.self) { m in
                    Button("改至 \(PlanMath.clock(m))–\(PlanMath.clock(m+entry.end-entry.start))") {
                        let length = entry.end-entry.start
                        entry.start = m
                        entry.end = m + length
                    }
                }
            }
        }
        if entry.kind == .work && context.rules.workLimit > 0 && valid {
            let total = others.filter{$0.kind == .work}.reduce(entry.end-entry.start){$0+$1.interval.count}
            if total > context.rules.workLimit { Text("当天学生工作合计 \(PlanMath.duration(total))，超过你设定的上限。").foregroundStyle(.orange) }
        }
    }
    private var breakdown: some View {
        Section(academic ? "学习规划" : "学生工作") {
            if children.isEmpty {
                Toggle(entry.homework == true ? "提前安排作业时间" : entry.exam == true ? "自动安排复习" : "拆成通知、跟进、汇总、确认",isOn:$plan)
                if plan {
                    if academic {
                        Stepper("安排 \(count) 天",value:$count,in:1...5)
                        Stepper("每次 \(length) 分钟",value:$length,in:15...120,step:15)
                    }
                    let preview = suggestions
                    if preview.count < (academic ? count : 4) {
                        Text("可用空档不足。只会保存下方列出的安排和主事件。").font(.footnote).foregroundStyle(.orange)
                    }
                    ForEach(preview) { e in
                        VStack(alignment:.leading) {
                            Text(e.title).lineLimit(1)
                            Text(e.day+"  "+PlanTools.text(e.interval)).font(.caption.monospacedDigit())
                        }
                    }
                }
            } else {
                Text("已有 \(children.count) 条关联安排。改期后请单独核对各条时间。")
            }
        }
    }
    private var completion: some View {
        Section {
            Toggle("已完成",isOn:$entry.done)
            if entry.done {
                Toggle("记录实际投入",isOn:Binding(get:{entry.actual != nil},set:{entry.actual = $0 ? max(1,entry.end-entry.start) : nil}))
                if let actual = entry.actual {
                    Stepper("实际 \(PlanMath.duration(actual))",value:Binding(get:{entry.actual ?? 0},set:{entry.actual = $0}),in:0...1440,step:5)
                }
            }
            Button("删除安排",role:.destructive) { deleting = true }
        }
    }
}

struct PlanCalendar: UIViewControllerRepresentable {
    let entry: PlanEntry
    @Environment(\.dismiss) private var dismiss
    final class Coordinator: NSObject, EKEventEditViewDelegate {
        let store = EKEventStore()
        var close: () -> Void
        init(_ close:@escaping ()->Void) { self.close = close }
        func eventEditViewController(_ controller: EKEventEditViewController, didCompleteWith action: EKEventEditViewAction) {
            close()
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator { dismiss() } }
    func makeUIViewController(context: Context) -> EKEventEditViewController {
        let ui = EKEventEditViewController()
        let store = context.coordinator.store
        let event = EKEvent(eventStore:store)
        event.title = entry.title
        event.startDate = PlanDates.instant(entry) ?? Date()
        event.endDate = event.startDate.addingTimeInterval(Double(entry.end-entry.start)*60)
        if let n = entry.alert { event.addAlarm(EKAlarm(relativeOffset:-Double(n)*60)) }
        ui.eventStore = store
        ui.event = event
        ui.editViewDelegate = context.coordinator
        return ui
    }
    func updateUIViewController(_ uiViewController: EKEventEditViewController, context: Context) {}
}
