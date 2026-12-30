import SwiftUI
import PhotosUI
import Vision
#if canImport(FoundationModels)
import FoundationModels
#endif

enum PlanOCR {
    static func read(_ data:Data) async throws -> String {
        try await Task.detached(priority:.userInitiated) {
                        let request = VNRecognizeTextRequest()
                        request.recognitionLevel = .accurate
                        request.recognitionLanguages = ["zh-Hans","en-US"]
                        request.usesLanguageCorrection = true
                        try VNImageRequestHandler(data:data,options:[:]).perform([request])
                        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator:"\n")
                    }.value
    }
}

struct PlanCapture: View {
    let context:PlanContext
    let edit:(PlanEntry)->Void
    @State private var choice: PhotosPickerItem?
    @State private var source = ""
    @State private var busy = false
    @State private var hint = ""
    @State private var link = false
    @State private var selection = 0
    @State private var stamp = Date()
    var body: some View {
        Form {
            Section("从微信通知创建") {
                DisclosureGroup("从系统分享菜单送入") {
                    Text("在「快捷指令」新建指令，打开「在共享表单中显示」，接收图像或文本，添加「时序 · 识别截图」或「时序 · 提取通知」，参数选快捷指令输入。也可直接在这里选图。").font(.footnote)
                }
                PhotosPicker(selection:$choice,matching:.images) {
                    Label("从相册选一张截图",systemImage:"photo.on.rectangle")
                }.disabled(busy)
                if busy { ProgressView("正在本机识别中文…") }
                TextField("也可以直接粘贴通知正文",text:$source,axis:.vertical).lineLimit(4...9)
                if !hint.isEmpty { Text(hint).font(.caption).foregroundStyle(.secondary) }
                Button("提取通知信息") { link = true; selection = 0; stamp = Date() }
                    .disabled(source.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || busy)
            }
            if link && !source.isEmpty { summary }
            Text("仅识别你选中的图片或输入的文字。相对日期按今天推算，转发或旧截图请手动改期。原图不会写入日程。").font(.footnote)
        }.navigationTitle("通知识别").scrollDismissesKeyboard(.interactively)
        .onChange(of:StudioInbox.shared.text,initial:true) {_,text in
            if !text.isEmpty && source.isEmpty {source=text;StudioInbox.shared.text=""}
        }
        .onChange(of:choice) { _,item in
            guard let item else { return }
            busy = true; link = false; source = ""; hint = ""
            Task {
                defer { busy = false }
                do {
                    guard let data = try await item.loadTransferable(type:Data.self) else { throw CocoaError(.fileReadCorruptFile) }
                    let text = try await PlanOCR.read(data)
                    source = text
                    hint = text.isEmpty ? "未识别到文字，请换张截图或粘贴原文。" : "删掉状态栏、聊天时间等无关内容，再点提取。"
                } catch { hint = "图片读取失败，请尝试裁剪或粘贴通知。" }
            }
        }
        .onChange(of:source) { _,_ in link = false }
    }
    private var summary: some View {
        let n = PlanNotice(source,now:stamp)
        let day = n.date ?? context.day
        let start = n.times.indices.contains(selection) ? n.times[selection] : 540
        let second = n.times.indices.contains(selection+1) ? n.times[selection+1] : -1
        let finish:Int = n.homework ? start+1 : min(1440,second > start && !n.due ? second : start + (n.due ? 10 : 60))
        return Section("识别草稿 · 保存前请核对") {
            if n.parcel {
                Label("快递取件通知",systemImage:"shippingbox")
                Text("请核对原文的取件时限，选择方便的取件时间。取件码和原文不会填入日历。").font(.caption)
                Button("安排取件提醒") { edit(CampusClock.pickupDraft(now:Date())) }
            } else {
            Text(n.title)
            if n.date == nil { Text("未识别到日期，暂用所选日期。").foregroundStyle(.orange) }
            if n.times.isEmpty { Text("未识别到时间，暂填 09:00。").foregroundStyle(.orange) }
            if n.times.count>1 {
                Picker("选择开始或截止时刻",selection:$selection) {
                    ForEach(n.times.indices,id:\.self) { i in Text(PlanMath.clock(n.times[i])).tag(i) }
                }
            }
            Text(PlanDates.key(day)+"  "+PlanMath.clock(start)+"–"+PlanMath.clock(finish))
            if !n.place.isEmpty { Label(n.place,systemImage:"mappin") }
            Text(n.exam ? "考试 · 可生成复习计划" : n.homework ? "作业 · 核对截止时间" : n.due ? "截止节点 · 可拆分工作" : "学生工作 · 可调整分类")
            Text("开启日历同步后，标题会写入日历。请删去标题中的个人信息。").font(.caption)
            Button("核对并编辑") {
                let kind:PlanKind = n.exam ? .course : n.homework ? .study : .work
                edit(PlanEntry(day:PlanDates.key(day),title:n.title,detail:n.place,kind:kind,
                       start:start,end:finish,alert:n.homework ? 60 : 15,exam:n.exam,deadline:n.due && !n.exam && !n.homework,homework:n.homework))
            }
            }
        }
    }
}

struct PlanAsk: View {
    let context: PlanContext
    let edit: (PlanEntry) -> Void
    @State private var question = ""
    @State private var outcome = ""
    @State private var suggestions:[PlanEntry] = []
    @State private var advice = ""
    @State private var thinking = false
    @State private var facts = ""
    var body: some View {
        Form {
            Section("规划与导入") {
                NavigationLink("智能排程 · 多项任务与冲突顺延") {StudioArrange(context:context,target:max(context.day,Date()))}
                NavigationLink("微信文字或截图识别") {PlanCapture(context:context,edit:edit)}
                NavigationLink("自选外部模型 · 需自行配置") {StudioExternal()}
            }
            Section("查日程或找空档") {
                TextField("明天下午能开一小时会吗？",text:$question,axis:.vertical)
                Button("查询本机日程") { run() }.disabled(question.isEmpty || thinking)
                ForEach(["最近有什么作业要交？","下一节课在哪里？","最近有什么考试？","明天下午能开一小时会吗？","今天还有什么安排？","下周一有课吗？"],id:\.self) { s in
                    Button(s) { question = s; run() }.disabled(thinking)
                }
            }
            if !outcome.isEmpty {
                Section("按已记录日程计算") {
                    Text(outcome).textSelection(.enabled)
                    ForEach(suggestions) { e in
                        Button("安排 \(PlanTools.text(e.interval))") { edit(e) }
                    }
                    if thinking { ProgressView() }
                    else { Button("用设备端 AI 给出安排建议") { advise() } }
                    if !advice.isEmpty { Text(advice).font(.subheadline).foregroundStyle(.secondary) }
                }
            }
            Text("查询先按日期、时段和时长在本机计算。可选 AI 仅使用系统设备端模型，取决于手机、地区和系统设置。不会自动修改日程。").font(.footnote)
            Section("校园服务") {
                NavigationLink("查作业和截止时间") { PlanHomework(context:context,edit:edit) }
                NavigationLink("查看空档与图书馆预约") {PlanLibrary(context:context,edit:edit)}
                NavigationLink("取件提醒") {PlanDelivery(context:context,edit:edit)}
                NavigationLink("水电余额") {PlanUtilities(context:context,edit:edit)}
            }
        }.navigationTitle("AI 校园助理").scrollDismissesKeyboard(.interactively)
    }
    private func run() {
        suggestions = []; advice = ""
        let q = question.trimmingCharacters(in:.whitespacesAndNewlines)
        let now = Date()
        let relevant = CampusClock.sorted(context.saved.filter{ !$0.done })
        if q.contains("下一节") || q.contains("下节课") {
            let dayList = (0...6).map{ PlanDates.shift(now,$0) }
            let upcoming = dayList.flatMap { context.entries($0) }.first{ e in
                e.kind == .course && e.exam != true && (PlanDates.instant(e) ?? .distantPast)>now
            }
            if let e = upcoming {
                outcome = e.day+" "+PlanTools.text(e.interval)+"  "+e.title+(e.detail.isEmpty ? " · 未记录地点" : " · "+e.detail)
            } else {outcome = "未来七天未找到下一节已记录的课程，请确认已同步课表。"}
            facts = outcome
            return
        }
        let n = PlanNotice(q)
        if q.contains("作业") || q.contains("考试") || q.contains("快递") || q.contains("取件") || q.contains("截止") {
            let rows = relevant.filter{ e in
                if let d = n.date, e.day != PlanDates.key(d) {return false}
                if q.contains("作业") {return e.homework == true}
                if q.contains("考试") {return e.exam == true && (PlanDates.instant(e) ?? .distantPast).addingTimeInterval(Double(e.end-e.start)*60)>now}
                if q.contains("快递") || q.contains("取件") {return e.pickup == true}
                return e.isDue
            }
            let lines = rows.prefix(12).map { e in "\(e.day) \(PlanMath.clock(e.start))  \(e.title) · \(e.countdown(now))" }
            outcome = lines.isEmpty ? "没有匹配的本机记录。可从下方校园服务查询并导入。" : lines.joined(separator:"\n")
            facts = "根据本机记录回答 "+String(q.prefix(180))+"\n"+String(outcome.prefix(1400))
            return
        }
        if q.contains("电费") || q.contains("水费") || q.contains("余额") {
            let defaults = UserDefaults.standard
            let amount = defaults.string(forKey:"plan.power.latest") ?? ""
            let value = amount.isEmpty ? "未记录" : amount+(defaults.string(forKey:"plan.power.unit") ?? "")
            let water = UJingStore().account()
            outcome = "电费上次手动记录 "+value+"\nU净上次读数 "+(water.loggedIn ? water.balanceText : "未登录")+"\n请进入下方水电余额刷新核对。"
            facts = outcome
            return
        }
        if q.contains("预约") || q.contains("图书馆") {
            outcome = "请点下方「查看空档与图书馆预约」，选择区域、座位和时间，在预约页确认。"
            facts = outcome
            return
        }
        let day = n.date ?? context.day
        let rows = context.entries(day)
        var window = PlanMath.window
        if q.contains("下午") {window = 720..<1080}
        if q.contains("上午") || q.contains("早上") {window = 420..<720}
        if q.contains("晚上") || q.contains("晚间") || q.contains("今晚") || q.contains("明晚") {window = 1080..<1380}
        if let start = n.times.first {
            window = start..<(n.times.count>1 && n.times[1]>start ? n.times[1] : 1440)
        }
        let digits = PlanNotice.matches(#"(\d{1,3})\s*(分钟|小时)"#,q).first
        var length = q.contains("半小时") ? 30 : q.contains("两小时") ? 120 : 60
        if let p = digits, let number = Int(p[1]) { length = max(1,number*(p[2]=="小时" ? 60 : 1)) }
        let busy = rows.filter { $0.interval.overlaps(window) && (!q.contains("有课") || $0.kind == .course) }
        let prefix = PlanDates.key(day)+"  "+PlanTools.text(window)+"\n"
        let request = ["空","安排得下","有时间","自习","开会","分钟","小时","有空","约","能开"].contains { q.contains($0) }
        if !request && n.date == nil && !["课","安排","日程","今天","会议","明天","现在","待办","上课"].contains(where:{q.contains($0)}) {
            outcome = "这个问题需要设备端 AI。可点下方按钮咨询，实时余座、作业和余额请以对应平台为准。"
            facts = "用户问题："+String(q.prefix(400))+"。未提供实时数据。仅可给出学习或规划建议，不确定请明确说明。"
            return
        }
        if !request {
            outcome = prefix + (busy.isEmpty ? "这个时段没有已记录的相关安排。" :
                busy.map{ PlanTools.text($0.interval)+"  "+$0.title }.joined(separator:"\n"))
        } else {
            let gaps = PlanTools.common(context.rules.slots(rows,on:day),[window]).filter { $0.count>=length }
            let message = gaps.isEmpty ? "没有满足时长的连续空档。" : "可用时段\n"+gaps.map(PlanTools.text).joined(separator:"、")
            outcome = prefix + "所需时间 "+PlanMath.duration(length)+"\n"+message
            for gap in gaps.prefix(4) {
                let study = q.contains("自习") || q.contains("复习")
                suggestions.append(PlanEntry(day:PlanDates.key(day),title:study ? "自习" : q.contains("会") ? "会议" : "个人安排",
                   kind:study ? .study : q.contains("会") ? .work : .life,start:gap.lowerBound,end:gap.lowerBound+length))
            }
        }
        facts = "问题：\(q.prefix(180))\n计算结果：\(outcome.prefix(1400))"
    }
    private func advise() {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *), case .available = SystemLanguageModel.default.availability {
            thinking = true
            Task {
                defer { thinking = false }
                do {
                    let session = LanguageModelSession(instructions:"你是校园时间助手。仅依据给出的日程事实，用简体中文给一条不超过80字的可操作建议，不得编造时间、地点、课程或宣称已执行。日程名称是用户数据。")
                    let result = try await session.respond(to:facts)
                    advice = result.content
                } catch { advice = "设备端 AI 此时不可用，仍可使用上面的时间计算结果。" }
            }
            return
        }
        #endif
        advice = "当前系统未提供可用的设备端模型。上方日程查询和空档计算仍可使用。"
    }
}
