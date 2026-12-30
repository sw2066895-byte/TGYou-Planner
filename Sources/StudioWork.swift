import SwiftUI

struct StudioBoard:View {
    @EnvironmentObject var db:Studio
    let context:PlanContext
    let edit:(PlanEntry)->Void
    @State private var title = ""
    @State private var type = "学生工作"
    @State private var due = Date().addingTimeInterval(86400)
    @State private var notes = ""
    @State private var template = true
    @State private var remove:StudioRecord?
    private var projects:[StudioRecord] {db.list("project").sorted{$0.date<$1.date}}
    var body:some View {
        List {
            Section("进行中的项目") {
                if projects.isEmpty {Text("建立项目后可分工、跟进提交和生成通知。").font(.footnote)}
                ForEach(projects){ p in
                    let tasks = db.list("job",p.id)
                    let count = tasks.filter{$0.done}.count
                    NavigationLink {
                        StudioProject(project:p,context:context,edit:edit)
                    } label:{
                        VStack(alignment:.leading,spacing:7) {
                            Text(p.title).bold()
                            Text(p.detail+"  ·  "+p.date.formatted(date:.abbreviated,time:.shortened)).font(.caption)
                            HStack {ProgressView(value:Double(count)/Double(max(1,tasks.count)));Text("\(count)/\(tasks.count)").font(.caption)}
                        }
                    }.swipeActions {Button("删除",role:.destructive){remove=p}}
                }
            }
            Section("新建项目") {
                TextField("项目名称",text:$title)
                Picker("类别",selection:$type){ForEach(["学生工作","科研竞赛","课程实践"],id:\.self){Text($0)}}
                DatePicker("截止",selection:$due)
                Toggle("使用阶段模板",isOn:$template)
                TextField("粘贴会议纪要，每行生成一个待办，可写成 负责人｜事项",text:$notes,axis:.vertical).lineLimit(3...9)
                Button("生成项目与任务"){create()}.disabled(title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }
            Section("跨项目工作量") {
                let owners = Set(db.list("job").map(\.detail)).sorted()
                ForEach(owners,id:\.self){ owner in
                    let rows=db.list("job").filter{$0.detail==owner}
                    LabeledContent(owner.isEmpty ? "未分配":owner,value:"已完成 \(rows.filter{$0.done}.count) / \(rows.count) 项")
                }
            }
        }.navigationTitle("项目与分工").scrollDismissesKeyboard(.interactively)
            .confirmationDialog("删除项目、分工和提交记录？已加入日程的安排会保留。",isPresented:Binding(get:{remove != nil},set:{if !$0 {remove=nil}}),titleVisibility:.visible,presenting:remove){ p in
                Button("确认删除",role:.destructive){db.delete(p)}
            }
    }
    static func jobs(_ raw:String,project:StudioRecord)->[StudioRecord] {
        raw.components(separatedBy:.newlines).compactMap { row in
            let text=row.trimmingCharacters(in:.whitespacesAndNewlines)
            guard !text.isEmpty else {return nil}
            let parts=text.replacingOccurrences(of:"｜",with:"|").split(separator:"|",maxSplits:1)
            guard let label=parts.last else {return nil}
            return StudioRecord(type:"job",title:String(label),detail:parts.count>1 ? String(parts[0]):"",parent:project.id,date:project.date)
        }
    }
    private func create() {
        let project=StudioRecord(type:"project",title:title,detail:type,date:due)
        let steps = type=="学生工作" ? "发布通知\n分配任务\n收集材料\n检查完整性\n催交与复核\n汇总提交" : "明确目标\n分配任务\n验证结果\n整理报告\n检查与提交"
        let raw = (template ? steps+"\n":"")+notes
        if db.save([project]+Self.jobs(raw,project:project)) {title="";notes=""}
    }
}

struct StudioProject:View {
    let project:StudioRecord
    let context:PlanContext
    let edit:(PlanEntry)->Void
    @EnvironmentObject var db:Studio
    @State private var notes=""
    @State private var teams=""
    @State private var mode=0
    @State private var change:StudioRecord?
    @State private var owner=""
    @State private var label=""
    @State private var notice=""
    @AppStorage("studio.template") private var custom = ""
    private var tasks:[StudioRecord]{db.list("job",project.id).sorted{$0.date<$1.date}}
    private var groups:[StudioRecord]{db.list("team",project.id).sorted{$0.title.localizedStandardCompare($1.title) == .orderedAscending}}
    private var missing:String {groups.filter{!$0.done}.map(\.title).joined(separator:"、")}
    private var summary:String {
        let due=project.date.formatted(date:.abbreviated,time:.shortened)
        let head="【"+project.title+"】"
        let count=groups.filter{$0.done}.count
        let pending=tasks.filter{!$0.done}.map{$0.title+($0.detail.isEmpty ? "" : "（"+$0.detail+"）")}.joined(separator:"、")
        switch mode {
        case 0:return head+"请各负责人于"+due+"前完成材料提交，提交前请核对内容与附件。如有困难请提前反馈，谢谢配合！"
        case 1:return missing.isEmpty ? "当前没有记录到待提交的班级。":head+"请"+missing+"于"+due+"前提交材料，已经提交的同学请联系我核对，谢谢！"
        case 2:return head+"\n任务完成 \(tasks.filter{$0.done}.count)/\(tasks.count) 项，材料收齐 \(count)/\(groups.count) 份。\n待跟进："+(pending.isEmpty ? "无":pending)+"\n待交："+(missing.isEmpty ? "无":missing)
        default:return custom.replacingOccurrences(of:"{项目}",with:project.title).replacingOccurrences(of:"{截止}",with:due).replacingOccurrences(of:"{待交}",with:missing)
        }
    }
    var body: some View {
        List {
            Section("截止 · "+project.date.formatted(date:.abbreviated,time:.shortened)) {
                Button("加入时间轴并设置提醒"){
                    let m=PlanDates.minute(project.date)
                    let day=PlanDates.key(project.date)
                    let old=context.saved.first{$0.group==project.id && $0.day==day}
                    edit(old ?? PlanEntry(day:day,title:project.title,kind:project.detail=="学生工作" ? .work:.lab,start:m,end:min(1440,m+10),alert:1440,deadline:true,group:project.id))
                }
            }
            Section("分工 · 点标题调整负责人和时间") {
                ForEach(tasks){ t in
                    HStack {
                        Button{db.toggle(t)} label:{Image(systemName:t.done ? "checkmark.circle.fill":"circle")}.buttonStyle(.borderless)
                        Button {label=t.title;owner=t.detail;change=t} label:{
                            VStack(alignment:.leading){
                                Text(t.title).strikethrough(t.done)
                                Text((t.detail.isEmpty ? "待分配":t.detail)+" · "+t.date.formatted(date:.abbreviated,time:.shortened)).font(.caption).foregroundStyle(.secondary)
                            }
                        }.buttonStyle(.plain)
                        Spacer()
                        Button {
                            let m=PlanDates.minute(t.date)
                            let old=context.saved.first{$0.group==t.id}
                            edit(old ?? PlanEntry(day:PlanDates.key(t.date),title:t.title,kind:project.detail=="学生工作" ? .work:.lab,start:m,end:min(1440,m+15),owner:t.detail,alert:30,group:t.id))
                        } label:{Image(systemName:"calendar.badge.plus")}.buttonStyle(.borderless)
                    }.swipeActions{Button("删除",role:.destructive){db.delete(t)}}
                }
                TextField("每行一条，负责人｜事项",text:$notes,axis:.vertical)
                Button("从纪要添加"){if db.save(StudioBoard.jobs(notes,project:project)){notes=""}}.disabled(notes.isEmpty)
                Text("加入日程后可单独调整时间，项目勾选与日程完成状态各自保留。").font(.caption)
            }
            Section("班级提交 · \(groups.filter{$0.done}.count)/\(groups.count)") {
                TextField("输入班级，用逗号或换行分开",text:$teams,axis:.vertical)
                Button("加入核对表") {
                    var seen=Set(groups.map(\.title))
                    var rows:[StudioRecord]=[]
                    for group in teams.components(separatedBy:CharacterSet(charactersIn:"\n,，、")) {
                        let name=group.trimmingCharacters(in:.whitespaces)
                        if !name.isEmpty && seen.insert(name).inserted {rows.append(StudioRecord(type:"team",title:name,parent:project.id))}
                    }
                    if db.save(rows){teams=""}
                }.disabled(teams.isEmpty)
                ForEach(groups){ group in
                    Button{db.toggle(group)} label:{Label(group.title,systemImage:group.done ? "checkmark.square.fill":"square")}
                        .swipeActions{Button("移除",role:.destructive){db.delete(group)}}
                }
            }
            Section("文案 · 由你核对后分享") {
                Picker("类别",selection:$mode){Text("通知").tag(0);Text("催交").tag(1);Text("总结").tag(2);Text("模板").tag(3)}.pickerStyle(.segmented)
                if mode==3 {TextField("可用 {项目}、{截止}、{待交}",text:$custom,axis:.vertical)}
                Button("生成可编辑草稿"){notice=summary}
                if !notice.isEmpty {
                    TextField("草稿",text:$notice,axis:.vertical)
                    ShareLink(item:notice)
                }
            }
        }.navigationTitle(project.title).scrollDismissesKeyboard(.interactively)
         .sheet(item:$change){ item in StudioAssignment(entry:item).environmentObject(db)}
    }
}

struct StudioAssignment:View {
    @State var entry:StudioRecord
    @EnvironmentObject var db:Studio
    @Environment(\.dismiss) var dismiss
    var body:some View {
        NavigationStack {
            Form {
                TextField("任务",text:$entry.title)
                TextField("负责人",text:$entry.detail)
                DatePicker("时间",selection:$entry.date)
                Button("保存"){if db.save([entry]){dismiss()}}.disabled(entry.title.isEmpty)
            }.navigationTitle("调整分工")
        }.presentationDetents([.medium])
    }
}

struct StudioFinals:View {
    let context:PlanContext
    let edit:(PlanEntry)->Void
    @EnvironmentObject var db:Studio
    @AppStorage("studio.finals") private var active=false
    @AppStorage("studio.minimum") private var goal=90
    @State private var title=""
    @State private var subject=""
    @State private var mistake=false
    @State private var mastery=0
    private var exams:[PlanEntry]{CampusClock.sorted(context.saved.filter{$0.exam==true && !$0.done && $0.day>=PlanDates.key(Date())})}
    var body:some View {
        let studied=context.saved.filter{$0.day==PlanDates.key(Date()) && $0.kind == .study}.compactMap(\.actual).reduce(0,+)
        return List {
            Section {
                Toggle("期末模式 · 排程优先复习",isOn:$active)
                Stepper("每日自习目标 \(goal) 分钟",value:$goal,in:15...600,step:15)
                ProgressView("已记录 "+PlanMath.duration(studied),value:min(1.0,Double(studied)/Double(goal)))
                Button("补足今日复习时间") {
                    let left=max(1,goal-studied)
                    let gaps=context.rules.slots(context.entries(Date()),on:Date())
                    if let slot=gaps.max(by:{$0.count<$1.count}) {
                        edit(PlanEntry(day:PlanDates.key(Date()),title:"考前复习",kind:.study,start:slot.lowerBound,end:min(slot.upperBound,slot.lowerBound+left),alert:5))
                    }
                }.disabled(studied>=goal || context.rules.slots(context.entries(Date()),on:Date()).isEmpty)
                Text("完成后在日程中填写实际投入，按记录更新目标进度。").font(.caption)
            }
            Section("考试与各科进度") {
                NavigationLink("导入考试与倒排复习"){PlanExamList(context:context,edit:edit)}
                ForEach(exams){ e in
                    let sessions=context.saved.filter{$0.group==e.id}
                    let topics=db.list("topic",e.id)
                    Button{edit(e)} label:{PlanTick(entry:e)}.buttonStyle(.plain)
                    Text("已完成复习 \(sessions.filter{$0.done}.count)/\(sessions.count) 次 · 已掌握 \(topics.filter{$0.amount==2}.count)/\(topics.count)")
                    if !topics.isEmpty {ProgressView(value:topics.reduce(0){$0+$1.amount}/Double(2*topics.count))}
                }
            }
            Section("知识点与错题") {
                Picker("关联考试",selection:$subject){Text("综合").tag("");ForEach(exams){e in Text(e.title).tag(e.id)}}
                TextField("知识点或错因",text:$title,axis:.vertical)
                Toggle("标记为错题",isOn:$mistake)
                Button("加入清单"){db.set(StudioRecord(type:"topic",title:title,detail:mistake ? "错题":"知识点",parent:subject));title=""}.disabled(title.isEmpty)
                ForEach(db.list("topic").filter{subject.isEmpty || $0.parent==subject}){ t in
                    VStack(alignment:.leading,spacing:7) {
                        Text(t.detail+" · "+t.title)
                        Picker("掌握程度",selection:Binding(get:{Int(t.amount)},set:{v in var r=t;r.amount=Double(v);db.set(r)})){
                            Text("未掌握").tag(0);Text("巩固中").tag(1);Text("已掌握").tag(2)
                        }.pickerStyle(.segmented)
                        Button("安排明天复盘"){edit(PlanEntry(day:PlanDates.key(PlanDates.shift(Date(),1)),title:"复盘 · "+t.title,kind:.study,start:1140,end:1170,alert:15))}
                    }.swipeActions{Button("删除",role:.destructive){db.delete(t)}}
                }
            }
        }.navigationTitle("期末复习").scrollDismissesKeyboard(.interactively)
    }
}
