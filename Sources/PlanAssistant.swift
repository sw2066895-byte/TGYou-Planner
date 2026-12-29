import SwiftUI
import PhotosUI
import Vision
#if canImport(FoundationModels)
import FoundationModels
#endif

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
        .onChange(of:choice) { _,item in
            guard let item else { return }
            busy = true; link = false; source = ""; hint = ""
            Task {
                defer { busy = false }
                do {
                    guard let data = try await item.loadTransferable(type:Data.self) else { throw CocoaError(.fileReadCorruptFile) }
                    let text = try await Task.detached(priority:.userInitiated) {
                        let request = VNRecognizeTextRequest()
                        request.recognitionLevel = .accurate
                        request.recognitionLanguages = ["zh-Hans","en-US"]
                        request.usesLanguageCorrection = true
                        try VNImageRequestHandler(data:data,options:[:]).perform([request])
                        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator:"\n")
                    }.value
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
        let finish = min(1439,second > start && !n.due ? second : start + (n.due ? 10 : 60))
        return Section("识别草稿 · 保存前请核对") {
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
            Text(n.exam ? "考试 · 可生成复习计划" : n.due ? "截止节点 · 可拆分工作" : "学生工作 · 可调整分类")
            Button("核对并编辑") {
                edit(PlanEntry(day:PlanDates.key(day),title:n.title,detail:n.place,kind:n.exam ? .course : .work,
                       start:start,end:finish,alert:15,exam:n.exam,deadline:n.due && !n.exam))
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
            Section("查日程或找空档") {
                TextField("明天下午能开一小时会吗？",text:$question,axis:.vertical)
                Button("查询本机日程") { run() }.disabled(question.isEmpty || thinking)
                ForEach(["明天下午能开一小时会吗？","今天还有什么安排？","后天上午能自习 90 分钟吗？","下周一有课吗？"],id:\.self) { s in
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
        }.navigationTitle("日程助手").scrollDismissesKeyboard(.interactively)
    }
    private func run() {
        suggestions = []; advice = ""
        let q = question.trimmingCharacters(in:.whitespacesAndNewlines)
        let n = PlanNotice(q)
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
