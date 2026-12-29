import SwiftUI

struct PlanEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var entry: PlanEntry
    let existing: Bool
    let others: [PlanEntry]
    let earliest: Int
    let commit: (PlanEntry,Bool) -> Bool
    @State private var deleting = false
    @State private var error = false

    private var valid: Bool {
        !entry.title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && entry.end > entry.start
    }
    private var clashes: [PlanEntry] { others.filter { entry.conflicts($0) } }
    private func time(_ path: WritableKeyPath<PlanEntry,Int>) -> Binding<Date> {
        Binding(get: {
            let val = entry[keyPath:path]
            return Calendar.current.date(bySettingHour:val/60,minute:val%60,second:0,of:Date()) ?? Date()
        },set:{ value in
            let calendar = Calendar.current
            entry[keyPath:path] = calendar.component(.hour,from:value)*60 + calendar.component(.minute,from:value)
        })
    }
    private func save(_ remove:Bool) {
        var draft = entry
        draft.title = draft.title.trimmingCharacters(in:.whitespacesAndNewlines)
        if commit(draft,remove) { dismiss() } else { error = true }
    }
    var body: some View {
        NavigationStack {
            Form {
                Section(entry.day) {
                    TextField("安排名称",text:$entry.title)
                    Picker("分类",selection:$entry.kind) {
                        ForEach(PlanKind.allCases,id:\.self) { k in Text(k.rawValue).tag(k) }
                    }
                    TextField("地点、负责人或备注",text:$entry.detail,axis:.vertical)
                    DatePicker("开始",selection:time(\.start),displayedComponents:.hourAndMinute)
                    DatePicker("结束",selection:time(\.end),displayedComponents:.hourAndMinute)
                    if entry.end <= entry.start { Text("结束时间须晚于开始时间，跨天请拆开记录。").foregroundStyle(.red) }
                    else { Text(PlanMath.duration(entry.end-entry.start)).foregroundStyle(.secondary) }
                }
                if !clashes.isEmpty && entry.end > entry.start {
                    Section("时间冲突") {
                        ForEach(clashes) { e in
                            Text("\(PlanMath.clock(e.start))–\(PlanMath.clock(e.end))  \(e.title)").foregroundStyle(.red)
                        }
                        let times = PlanMath.suggestions(for:entry,among:others,from:earliest)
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
                if existing {
                    Section {
                        Toggle("已完成",isOn:$entry.done)
                        Button("删除安排",role:.destructive) { deleting = true }
                    }
                }
                if error { Text("未能保存，原记录未变。请检查存储空间。").foregroundStyle(.red) }
            }
            .navigationTitle(existing ? "编辑安排" : "添加安排").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement:.confirmationAction) {
                    Button(clashes.isEmpty ? "保存" : "仍然保存") { save(false) }.disabled(!valid)
                }
            }
            .confirmationDialog("确定删除这条安排吗？",isPresented:$deleting,titleVisibility:.visible) {
                Button("删除",role:.destructive) { save(true) }
            }
        }
    }
}
