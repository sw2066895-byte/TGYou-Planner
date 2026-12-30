import SwiftUI
import PhotosUI
import Vision
import UserNotifications

@MainActor
enum CampusAlerts {
    static func send(_ id:String,_ title:String,_ body:String) async -> String {
        let center = UNUserNotificationCenter.current()
        guard await ClassReminderScheduler.requestAuthorization() else {return "通知未获授权，可在系统设置中开启。"}
        let content = UNMutableNotificationContent()
        content.title = title; content.body = body; content.sound = .default
        let delay = UNTimeIntervalNotificationTrigger(timeInterval:8,repeats:false)
        do {
            try await center.add(UNNotificationRequest(identifier:id,content:content,trigger:delay))
            return "已安排通知。"
        } catch {return "通知添加失败，请检查系统设置。"}
    }
    static var running = false
    static func checkShipments(force:Bool = false) async {
        let prefs = UserDefaults.standard
        guard !running,prefs.bool(forKey:"plan.ship.watch") else {return}
        let now = Date().timeIntervalSince1970
        guard force || now-prefs.double(forKey:"plan.ship.request")>=1800 else {return}
        running = true
        defer {running = false}
        let model = ExpressModel()
        guard model.connected else {
            prefs.set("请先登录一个快递平台。",forKey:"plan.ship.status")
            return
        }
        let platform = model.platform
        prefs.set(now,forKey:"plan.ship.request")
        await model.refresh(parcelsOnly:true)
        guard prefs.bool(forKey:"plan.ship.watch"),model.connected,!Task.isCancelled else {return}
        guard let items = model.parcels else {
            prefs.set(platform.title+" 本次查件失败，请到平台页核对登录状态。",forKey:"plan.ship.status")
            return
        }
        let key = "plan.ship.last."+platform.rawValue
        let history = Set(prefs.stringArray(forKey:key) ?? [])
        let latest = Set(items.map { StudioSync.digest($0.number.isEmpty ? $0.id : $0.number) })
        let stamp = Date().formatted(.dateTime.month().day().hour().minute())
        var message = "\(platform.title) · \(stamp) 查到 \(items.count) 件待取"
        if !latest.subtracting(history).isEmpty {
            let result = await send("campus.pickup","有新的待取快递","打开时序核对取件地点和取件码。")
            message += "  "+result
        }
        prefs.set(Array(latest),forKey:key)
        prefs.set(message,forKey:"plan.ship.status")
    }
}

struct PlanDelivery:View {
    @AppStorage("studio.bg") private var background = false
    let context:PlanContext
    let edit:(PlanEntry)->Void
    @AppStorage("plan.ship.watch") private var watch = false
    @AppStorage("plan.ship.status") private var status = ""
    @State private var checking = false
    var body:some View {
        List {
            Section("待取包裹") {
                NavigationLink {
                    ExpressView(planImport:{ parcel in
                        edit(CampusClock.pickupDraft(now:Date(),place:parcel.station))
                    })
                } label: { Label("登录平台、查询包裹和取件码",systemImage:"shippingbox") }
                Text("淘宝／菜鸟、拼多多、京东、顺丰。按平台提示登录，实际支持情况以查询结果为准。可从包裹行添加定时提醒。").font(.caption)
                Toggle("回到时序时检查待取包裹",isOn:$watch)
                    .onChange(of:watch) { _,v in
                        if v { check() }
                        else {
                            background = false
                            PowerBackground.schedule()
                            status = ""
                            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers:["campus.pickup"])
                            for p in ExpressPlatform.allCases { UserDefaults.standard.removeObject(forKey:"plan.ship.last."+p.rawValue) }
                        }
                    }
                if watch {
                    Toggle("允许系统安排后台查件",isOn:$background)
                        .onChange(of:background){_,_ in PowerBackground.schedule()}
                    Button("立即检查") {check()}.disabled(checking)
                    if checking {ProgressView()}
                    if !status.isEmpty {Text(status).font(.footnote)}
                }
                Text("检查最近使用的已登录平台，比对包裹标识，首次检查可能提醒已有包裹。自动检查至少间隔 30 分钟，后台时机由系统决定，无法保证及时送达。").font(.caption)
            }
            Section("取件提醒") {
                DisclosureGroup("短信到达时提醒") {
                    Text("在「快捷指令」的自动化中选择信息，条件为内容包含「取件码」，添加动作「时序 · 提醒取快递」。动作不接收短信正文，请先允许通知。").font(.footnote)
                }
                Button("手动定个取件时间") {edit(CampusClock.pickupDraft(now:Date()))}
                NavigationLink("识别取件截图或粘贴短信") {PlanCapture(context:context,edit:edit)}
                ForEach(CampusClock.sorted(context.saved.filter{$0.pickup == true && !$0.done})) { item in
                    Button {edit(item)} label: { Text(item.day+"  "+PlanMath.clock(item.start)+"  "+item.title) }.buttonStyle(.plain)
                }
                Text("默认只填通用标题和站点，取件码请在平台查看。取完后到时间轴勾选完成。").font(.caption)
            }
        }.navigationTitle("快递取件")
    }
    private func check() {
        checking = true
        Task { await CampusAlerts.checkShipments(force:true);checking = false }
    }
}

struct PlanUtilities:View {
    @EnvironmentObject private var studio:Studio
    let context:PlanContext
    let edit:(PlanEntry)->Void
    @Environment(\.openURL) private var openURL
    @AppStorage("plan.power.latest") private var balance = ""
    @AppStorage("plan.power.unit") private var unit = "度"
    @AppStorage("plan.power.date") private var updated = 0.0
    @AppStorage("plan.power.warning") private var limit = 15
    @AppStorage("plan.water.warning") private var waterLimit = 5
    @AppStorage("plan.power.notify") private var alerts = false
    @State private var water = UJingStore().account()
    @State private var photo:PhotosPickerItem?
    @State private var reading = ""
    @State private var inputUnit = "度"
    @State private var status = ""
    @State private var waterStatus = ""
    @State private var busy = false
    @State private var scanning = false
    private func warn(_ id:String,low:Bool) {
        let key = "campus.balance."+id
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers:[key])
        guard low,alerts else {return}
        Task {
            let msg = await CampusAlerts.send(key,id+"余额偏低","请打开时序，核对最近读数和充值渠道。")
            if id == "电费" {status = msg} else {waterStatus = msg}
        }
    }
    var body:some View {
        Form {
            Section("宿舍电费") {
                if let n = Double(balance) {
                    Text(balance+" "+unit).font(.largeTitle.bold().monospacedDigit())
                        .foregroundStyle(n<=Double(limit) ? Color.orange : Color.primary)
                    Text("手动确认于 "+Date(timeIntervalSince1970:updated).formatted(date:.abbreviated,time:.shortened)).font(.caption)
                    if n<=Double(limit) {Label("已到预警线",systemImage:"exclamationmark.triangle").foregroundStyle(.orange)}
                }
                Button("打开企业微信") {
                    openURL(URL(string:"wxwork://")!) { ok in
                        if !ok {status = "请手动打开企业微信，进入工作台。"}
                    }
                }
                Text("工作台 → 校园一卡通 → 电费缴纳。此处没有实时电表权限，截图或输入最新读数后保存。").font(.footnote)
                PhotosPicker(selection:$photo,matching:.images) {Label("识别电费截图",systemImage:"text.viewfinder")}.disabled(scanning)
                if scanning {ProgressView()}
                HStack {
                    TextField("余额或余电",text:$reading).keyboardType(.numbersAndPunctuation)
                    Picker("单位",selection:$inputUnit) { Text("度").tag("度");Text("元").tag("元") }
                        .pickerStyle(.segmented).frame(width:108)
                }
                Button("确认读数和单位并保存") {
                    guard let n = Double(reading),n.isFinite,abs(n)<1000000 else {status = "请输入有效的数字。";return}
                    guard studio.save([StudioRecord(type:"meter",title:"电费",detail:inputUnit,amount:n)]) else {status=studio.error;return}
                    balance = reading;unit = inputUnit;updated = Date().timeIntervalSince1970
                    reading = "";status = "已更新本机记录。"
                    warn("电费",low:n<=Double(limit))
                }.disabled(reading.isEmpty || scanning)
                Stepper("电费预警线 \(limit) \(unit)",value:$limit,in:0...300,step:5)
                if !status.isEmpty { Text(status).font(.footnote) }
            }
            StudioMeter()
            waterSection
            Section {
                Toggle("更新读数时通知低余额",isOn:$alerts)
                    .onChange(of:alerts) { _,v in
                        if !v { UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers:["campus.balance.电费","campus.balance.U净"]) }
                    }
                Text("在这里保存电费或刷新 U净时检查预警线。不会自动扣费。").font(.caption)
                Button("安排下次查余额") {
                    let d = PlanDates.shift(Date(),7)
                    edit(PlanEntry(day:PlanDates.key(d),title:"检查水电余额",kind:.life,start:1140,end:1150,alert:0))
                }
            }
        }.navigationTitle("水电费").scrollDismissesKeyboard(.interactively)
        .onAppear {water = UJingStore().account();inputUnit = unit}
        .onChange(of:photo) {_,p in if let p {scan(p)} }
    }
    private var waterSection:some View {
        Section("U净账户 · 饮水与洗浴") {
            NavigationLink("U净登录与账户服务") { UJingView() }
            if water.loggedIn {
                if water.balanceFen>=0 && water.balanceAt>0 {
                    let low = water.balanceFen<=Int64(waterLimit)*100
                    Text(water.balanceText).font(.title2.bold()).foregroundStyle(low ? Color.orange : Color.primary)
                    Text("最近查询 "+Date(timeIntervalSince1970:Double(water.balanceAt)/1000).formatted(date:.abbreviated,time:.shortened)).font(.caption)
                    if low {Text("已到预警线").foregroundStyle(.orange)}
                }
                Button("刷新 U净余额") {refresh()}.disabled(busy)
                if busy {ProgressView()}
                NavigationLink("饮水设备与订单") {UJingServiceView(destination:.water)}
            }
            Stepper("U净预警线 \(waterLimit) 元",value:$waterLimit,in:0...100)
            if !waterStatus.isEmpty { Text(waterStatus).font(.footnote) }
        }
    }
    private func refresh() {
        let token = water.token
        busy = true;waterStatus = ""
        Task {
            defer {busy = false}
            do {
                let result = try await UJingAPI.balance(token:token,subjectID:UJingAPI.defaultSubjectID)
                let store = UJingStore()
                guard store.account().token == token else {waterStatus = "账号已变更，请重新打开。";return}
                guard result.ok else {waterStatus = "查询失败 \(result.code) "+result.message;return}
                guard let value = UJingModels.balance(result) else {waterStatus = "未能解析本次余额。";return}
                store.updateAccount { a in
                    a.balanceFen = value.totalFen
                    a.balanceAt = Int64(Date().timeIntervalSince1970*1000)
                }
                water = store.account()
                warn("U净",low:water.balanceFen<=Int64(waterLimit)*100)
            } catch {waterStatus = "刷新失败，保留上次读数。请检查网络或登录状态。"}
        }
    }
    private func scan(_ p:PhotosPickerItem) {
        scanning = true;reading = "";status = ""
        Task {
            defer {scanning = false;photo = nil}
            do {
                guard let data = try await p.loadTransferable(type:Data.self) else {throw CocoaError(.fileReadCorruptFile)}
                let text = try await PlanOCR.read(data)
                guard let value = CampusClock.reading(text) else {status = "没找到明确的余额，请手动填写。";return}
                reading = value.0
                if !value.1.isEmpty {inputUnit = value.1}
                status = "识别结果待核对，请确认数字和单位。"
            } catch {status = "图片识别失败，请手动填写。"}
        }
    }
}
