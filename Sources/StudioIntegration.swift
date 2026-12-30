import SwiftUI
import AppIntents
import UniformTypeIdentifiers
import CryptoKit
import UserNotifications

@MainActor final class StudioInbox:ObservableObject {
    static let shared = StudioInbox()
    @Published var text = ""
}

struct StudioTextIntent:AppIntent {
    static var title:LocalizedStringResource = "时序 · 提取通知"
    static var openAppWhenRun:Bool = true
    @Parameter(title:"通知文字") var text:String
    @MainActor func perform() async throws -> some IntentResult {
        StudioInbox.shared.text = text
        return .result()
    }
}
struct StudioImageIntent:AppIntent {
    static var title:LocalizedStringResource = "时序 · 识别截图"
    static var openAppWhenRun:Bool = true
    @Parameter(title:"截图", supportedContentTypes:[.image]) var image:IntentFile
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let raw = try await PlanOCR.read(image.data)
        guard !raw.isEmpty else {return .result(dialog:"未识别到文字，请换一张截图。")}
        StudioInbox.shared.text = raw
        return .result(dialog:"请在通知识别页核对文字，再提取时间。")
    }
}
struct StudioPickupIntent:AppIntent {
    static var title:LocalizedStringResource = "时序 · 提醒取快递"
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let result = await CampusAlerts.send("studio.sms."+UUID().uuidString,"有快递待取","请查看收到的取件通知。")
        return .result(dialog:"\(result)")
    }
}

@MainActor enum StudioSync {
    static func digest(_ s:String)->String { Data(SHA256.hash(data:Data(s.utf8))).base64EncodedString() }
    private static var busy = false
    static func homework() async {
        let p = UserDefaults.standard
        let now = Date()
        guard p.bool(forKey:"studio.todo.enabled"),!Task.isCancelled,!busy,
              now.timeIntervalSince1970-p.double(forKey:"studio.todo.check")>=1800 else {return}
        guard XuexitongCookieBridge.hasSession() else {
            p.set("请登录学习通后检查作业。",forKey:"studio.todo.status");return
        }
        busy = true
        defer {busy=false}
        p.set(now.timeIntervalSince1970,forKey:"studio.todo.check")
        do {
            let result = try await CampusWebLists.todos()
            guard !Task.isCancelled,p.bool(forKey:"studio.todo.enabled") else {return}
            let old = p.dictionary(forKey:"studio.todo.history") as? [String:Double] ?? [:]
            var current = [String:Double]()
            var changes = 0
            for item in result.0 {
                let key = digest(item.course+"\n"+item.title)
                let due = CampusClock.remaining(item.remaining,now:now)?.timeIntervalSince1970 ?? 0
                if let prior = old[key] {
                    if abs(prior-due)>1800 {changes += 1}
                } else {changes += 1}
                current[key] = due
            }
            p.set(current,forKey:"studio.todo.history")
            var line = "学习通 · "+now.formatted(.dateTime.month().day().hour().minute())+" 待办 \(result.0.count) 项"
            if changes>0 {
                line += "，新增或变动 \(changes) 项。"
                line += await CampusAlerts.send("studio.todo","学习通作业有更新","请核对作业详情和截止时间。")
            }
            if p.bool(forKey:"studio.todo.enabled") {p.set(line,forKey:"studio.todo.status")}
        } catch {
            if !Task.isCancelled && p.bool(forKey:"studio.todo.enabled") {
                p.set("学习通检查失败，请核对登录状态。",forKey:"studio.todo.status")
            }
        }
    }
}

struct StudioStrip:View {
    let title:String
    let ranges:[Range<Int>]
    var body:some View {
        VStack(alignment:.leading,spacing:6) {
            Text(title).font(.caption)
            GeometryReader { g in
                let u = g.size.width/960
                ZStack(alignment:.leading) {
                    Capsule().fill(Color.secondary.opacity(0.16))
                    ForEach(Array(ranges.enumerated()),id:\.offset) { _,range in
                        let a = max(420,range.lowerBound)
                        let b = min(1380,range.upperBound)
                        if b>a {
                            Capsule().fill(Color.accentColor).frame(width:CGFloat(b-a)*u).offset(x:CGFloat(a-420)*u)
                        }
                    }
                }
            }.frame(height:10).accessibilityLabel(ranges.map(PlanTools.text).joined(separator:"，"))
        }
    }
}

private final class StudioNoRedirect:NSObject,URLSessionTaskDelegate {
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,
                    newRequest request:URLRequest,completionHandler:@escaping (URLRequest?)->Void) {completionHandler(nil)}
}
struct StudioExternal:View {
    @State private var address = ""
    @State private var name = ""
    @State private var token = ""
    @State private var prompt = ""
    @State private var result = ""
    @State private var asking = false
    @State private var busy = false
    private var target:URL? {
        guard let url = URL(string:address),url.scheme=="https",url.host != nil,url.user==nil,url.password==nil,
              url.query==nil,url.fragment==nil,url.path.hasSuffix("/chat/completions") else {return nil}
        return url
    }
    var body:some View {
        Form {
            Section("可选 · 自备兼容服务") {
                Text("使用你信任的服务商提供的完整 HTTPS 地址。对方将收到你在此输入的内容、模型名与密钥，可能计费。不会附带本机日程。请勿填写校园账号、个人身份或其他私密信息。").font(.footnote)
                TextField("https://…/v1/chat/completions",text:$address).keyboardType(.URL)
                TextField("模型名",text:$name)
                SecureField("临时 API 密钥",text:$token)
            }.textInputAutocapitalization(.never).autocorrectionDisabled()
            Section("手动提问") {
                TextField("要整理的内容或问题",text:$prompt,axis:.vertical).lineLimit(3...12)
                Button("核对并发送"){asking=true}.disabled(target==nil || name.isEmpty || prompt.isEmpty || busy)
                if busy {ProgressView()}
                Text(result).textSelection(.enabled)
            }
        }.navigationTitle("外部模型").onDisappear{token=""}
        .confirmationDialog("确认发送到 "+(target?.host ?? "")+"？服务商可能收费。",isPresented:$asking,titleVisibility:.visible) {
            Button("仅发送本次输入"){Task{await send()}}
        }
    }
    @MainActor private func send() async {
        guard let url=target,!busy else{return}
        busy=true;result=""
        let session=URLSession(configuration:.ephemeral,delegate:StudioNoRedirect(),delegateQueue:nil)
        defer {busy=false;session.invalidateAndCancel()}
        do {
            var request=URLRequest(url:url,timeoutInterval:45)
            request.httpMethod="POST"
            request.setValue("application/json",forHTTPHeaderField:"Content-Type")
            if !token.isEmpty {request.setValue("Bearer "+token,forHTTPHeaderField:"Authorization")}
            let payload:[String:Any]=["model":name,"messages":[["role":"user","content":prompt]]]
            request.httpBody=try JSONSerialization.data(withJSONObject:payload)
            let (data,response)=try await session.data(for:request)
            guard let http=response as? HTTPURLResponse,(200...299).contains(http.statusCode),
                  let body=try JSONSerialization.jsonObject(with:data) as? [String:Any],
                  let choices=body["choices"] as? [[String:Any]],let message=choices.first?["message"] as? [String:Any],
                  let answer=message["content"] as? String else {result="请求未成功，请核对地址、密钥与接口格式。";return}
            result=answer
        } catch {result="未能完成请求，请检查配置和网络。"}
    }
}
