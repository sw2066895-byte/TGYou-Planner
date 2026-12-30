import SwiftUI

struct StudioArrange:View {
    let context:PlanContext
    @State var target:Date
    @State private var source = ""
    @State private var queue:[StudioTask] = []
    @State private var draft:StudioPlanner.Result?
    @State private var note = ""
    @AppStorage("studio.finals") var finals = false
    private var recent:[PlanEntry] {
        let now = Date()
        let lower = PlanDates.key(PlanDates.shift(now,-7))
        let rows = context.saved.filter{ e in
            guard !e.done,!e.isDue,e.kind != .course,e.day>=lower,let start = PlanDates.instant(e) else {return false}
            let conflicts = context.entries(start).contains{e.conflicts($0)}
            return (start<now || conflicts) && !queue.contains(where:{$0.original?.id == e.id})
        }
        return CampusClock.sorted(rows)
    }
    var body:some View {
        Form {
            Section("用一句话安排一天") {
                DatePicker("安排到",selection:$target,in:PlanDates.cal.startOfDay(for:Date())...,displayedComponents:.date)
                    .onChange(of:target){_,_ in draft=nil}
                TextField("复习三小时，开会45分钟，晚上散步半小时",text:$source,axis:.vertical).lineLimit(2...6)
                Button("拆成任务") {
                    queue += StudioTask.read(source)
                    if let date = PlanNotice(source).date,date>=PlanDates.cal.startOfDay(for:Date()) {target=date}
                    source="";draft=nil;note=""
                }.disabled(source.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                Text("同一天的任务用逗号分隔。可写上午、下午或晚上。固定时间请到日程页添加。").font(.caption)
                Toggle("期末模式 · 先排学习",isOn:$finals).onChange(of:finals){_,_ in draft=nil}
            }
            if !recent.isEmpty {
                DisclosureGroup("顺延未完成或有冲突的安排") {
                    ForEach(recent) { e in
                        Button("移入队列 · "+e.day+" "+e.title) {
                            queue.append(StudioTask(title:e.title,length:e.interval.count,kind:e.kind,original:e))
                            draft=nil
                        }
                    }
                }
            }
            if !queue.isEmpty {
                Section("任务队列 · 左滑移除") {
                    ForEach($queue) { $t in
                        VStack(alignment:.leading) {
                            Text(t.title).bold()
                            if t.original == nil {
                                Picker("类型",selection:$t.kind) {
                                    ForEach(PlanKind.allCases,id:\.self){k in Text(k.rawValue).tag(k)}
                                }.onChange(of:t.kind){_,_ in draft=nil}
                                Stepper(PlanMath.duration(t.length),value:$t.length,in:1...960,step:5)
                                    .onChange(of:t.length){_,_ in draft=nil;t.inferred=false}
                                if t.inferred {Text("未识别时长，暂按 1 小时。").font(.caption).foregroundStyle(.orange)}
                            } else {Text("将移动原安排，不创建副本").font(.caption)}
                            Text("可排 \(PlanMath.clock(t.from))–\(PlanMath.clock(t.until))").font(.caption)
                        }
                    }.onDelete{queue.remove(atOffsets:$0);draft=nil}
                    Button("寻找空档并预览") {draft=generate();note=""}
                }
            }
            if let plan=draft {
                Section("确认后写入时间轴") {
                    ForEach(plan.events){ e in
                        VStack(alignment:.leading){Text(e.title).bold();Text(PlanTools.text(e.interval)).monospacedDigit()}
                    }
                    ForEach(plan.skipped.indices,id:\.self){i in Text("未排入 · "+plan.skipped[i]).foregroundStyle(.orange)}
                    Button("保存这 \(plan.events.count) 项") {commit(plan)}.disabled(plan.events.isEmpty)
                }
            }
            if !note.isEmpty {Text(note)}
        }.scrollDismissesKeyboard(.interactively).navigationTitle("智能排程")
    }
    private func generate()->StudioPlanner.Result {
        StudioPlanner.arrange(queue,date:target,rows:context.entries(target),rules:context.rules,exam:finals)
    }
    private func commit(_ result:StudioPlanner.Result) {
        let check=generate()
        let shape:(PlanEntry)->String = {"\($0.day)|\($0.start)|\($0.end)|\($0.title)|\($0.kind.rawValue)"}
        guard check.events.map(shape)==result.events.map(shape) else {draft=check;note="空档有变化，请核对新方案。";return}
        let ids = Set(context.saved.map(\.id)).intersection(result.events.map(\.id))
        if context.change(result.events,ids) {
            var left = queue
            for e in result.events {
                if let i = left.firstIndex(where:{t in
                    if let old=t.original {return old.id == e.id}
                    return e.title==t.title && t.kind==e.kind && t.length==e.interval.count && t.from<=e.start && e.end<=t.until
                }) {left.remove(at:i)}
            }
            queue=left;draft=nil;note="已保存到 "+PlanDates.key(target)+"，未排入的任务保留在队列。"
        } else {note="保存失败，原日程未变。"}
    }
}

struct StudioPending:View {
    let context:PlanContext
    let edit:(PlanEntry)->Void
    @State private var filter = "全部"
    var body: some View {
        let items = CampusClock.sorted(context.saved.filter{!$0.done && (filter=="全部" || $0.kind.rawValue==filter)})
        return List {
            Picker("筛选",selection:$filter) {
                Text("全部").tag("全部")
                ForEach(PlanKind.allCases,id:\.self){ k in Text(k.rawValue).tag(k.rawValue) }
            }
            Button("添加安排") {edit(PlanEntry(day:PlanDates.key(context.day),title:"",kind:.lab,start:900,end:960))}
            if items.isEmpty {Text("暂无待办")}
            ForEach(items) { e in
                Button {edit(e)} label:{
                    VStack(alignment:.leading,spacing:4) {
                        Text(e.title).bold()
                        Text(e.day+"  "+PlanMath.clock(e.start)+" · "+e.badge).font(.caption)
                        if e.isDue || e.exam == true {Text(e.countdown(Date())).font(.caption).foregroundStyle(.orange)}
                    }
                }.buttonStyle(.plain)
            }
        }.navigationTitle("全部待办")
    }
}

struct StudioAnalysis:View {
    let context:PlanContext
    @State private var offset = 0
    @State private var threshold = 8
    private var first:Date { PlanDates.shift(Date(),1-WeekdayIndex.mondayBased(from:Date())+offset*7) }
    private func data(_ delta:Int)->[[PlanEntry]] {(0..<7).map {context.entries(PlanDates.shift(first,$0+delta))}}
    private func actual(_ rows:[PlanEntry])->Int {rows.compactMap(\.actual).reduce(0,+)}
    private func streak(_ times:[Int])->Int {
        var best=0,run=0
        for n in times {run = n >= threshold*60 ? run+1 : 0;best=max(best,run)}
        return best
    }
    var body:some View {
        let days = data(0), previous = data(-7).flatMap{$0}
        let rows = days.flatMap{$0}
        let total = actual(rows), old = actual(previous)
        let own = rows.filter{!$0.imported}
        let times = days.map{ PlanMath.total($0) }
        let overlap = days.reduce(0){ $0+StudioMetrics.overlap($1) }
        let fragments = days.flatMap{PlanMath.gaps($0)}.filter{$0.count<30}.reduce(0){$0+$1.count}
        return List {
            Section {
                HStack {
                    Button("上周"){offset-=1}
                    Spacer()
                    Button(PlanDates.key(first)+" 起"){offset=0}.foregroundStyle(.primary)
                    Spacer()
                    Button("下周"){offset+=1}
                }.buttonStyle(.borderless)
                Text("实际记录 "+PlanMath.duration(total)).font(.title2.bold())
                Text("上周 "+PlanMath.duration(old)+" · 本周已填 \(own.filter{$0.actual != nil}.count) 项")
                Text("个人任务完成 \(own.filter{$0.done}.count) / \(own.count)").font(.subheadline)
                if !own.isEmpty {ProgressView(value:Double(own.filter{$0.done}.count)/Double(own.count))}
            }
            Section("实际投入 · 本周与上周") {
                ForEach(PlanKind.allCases,id:\.self){ k in
                    let current = actual(rows.filter{$0.kind==k})
                    let before = actual(previous.filter{$0.kind==k})
                    VStack(alignment:.leading,spacing:6) {
                        HStack { Text(k.rawValue);Spacer();Text(PlanMath.duration(current)).bold() }
                        ProgressView(value:Double(current)/Double(max(1,total))).tint(k.color)
                        Text("占比 \(100*current/max(1,total))%    上周 "+PlanMath.duration(before)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Section("计划负荷 · 07:00–23:00") {
                HStack(alignment:.bottom) {
                    ForEach(0..<7,id:\.self){i in
                        VStack {
                            Text(String(format:"%.1f",Double(times[i])/60)).font(.caption2)
                            RoundedRectangle(cornerRadius:7).fill(times[i]>=threshold*60 ? Color.orange:Color.indigo)
                                .frame(height:max(3,CGFloat(times[i])/8))
                            Text(WeekdayIndex.names[i]).font(.caption)
                        }.frame(maxWidth:.infinity)
                    }
                }
                Stepper("高负荷线 \(threshold) 小时",value:$threshold,in:4...15)
                Text("连续高负荷最长 \(streak(times)) 天")
                Text("不足半小时的碎片空档合计 "+PlanMath.duration(fragments))
                Text("学生工作与课业重叠 "+PlanMath.duration(overlap))
            }
            Section("自习表现 · 按起始时段") {
                ForEach([7,12,18],id:\.self){ h in
                    let end = h == 7 ? 12 : h == 12 ? 18 : 23
                    let tasks = own.filter{$0.kind == .study && $0.homework != true && $0.start>=h*60 && $0.start<end*60}
                    HStack { Text("\(h)–\(end) 时");Spacer();Text("完成 \(tasks.filter{$0.done}.count)/\(tasks.count)  ·  "+PlanMath.duration(actual(tasks))) }
                }
                Text("实际投入只统计手动填写的时长。重叠反映计划冲突，完成率只供比较时段。").font(.caption)
            }
        }.navigationTitle("时间分析")
    }
}
