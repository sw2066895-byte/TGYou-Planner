import SwiftUI
import PhotosUI
import Charts

struct StudioLife: View {
    @EnvironmentObject var db:Studio
    let context:PlanContext
    let edit:(PlanEntry)->Void
    @State private var food=""
    @State private var pick=""
    @State private var amount=""
    @State private var category="餐饮"
    @State private var time=Date()
    @State private var bus=""
    @State private var schedules=""
    @State private var photo:PhotosPickerItem?
    @State private var message=""
    @State private var month=Date()
    @State private var wash=40
    @State private var search=""
    private var spending:[StudioRecord]{db.list("expense").filter{PlanDates.cal.isDate($0.date,equalTo:month,toGranularity:.month)}.sorted{$0.date>$1.date}}
    private let categories=["餐饮","洗衣","电费","饮水","洗浴","出行","其他"]
    private func cost(_ values:[StudioRecord])->String{String(format:"%.2f 元",values.reduce(0){$0+$1.amount})}
    var body:some View {
        List {
            Section("校园账户") {
                NavigationLink("水电余额与预警"){PlanUtilities(context:context,edit:edit)}
                NavigationLink("U净洗衣 · 收藏设备与订单"){UJingServiceView(destination:.washer)}
                NavigationLink("U净洗浴与订单"){UJingServiceView(destination:.shower)}
                Stepper("洗衣剩余 \(wash) 分钟",value:$wash,in:1...150)
                Button("设定取衣提醒") {
                    let d=Date().addingTimeInterval(Double(wash)*60)
                    let m=PlanDates.minute(d)
                    edit(PlanEntry(day:PlanDates.key(d),title:"取衣服",kind:.life,start:m,end:min(m+5,1440),alert:0))
                }
                Text("设备状态需在平台核对。取衣提醒使用你填写的剩余时间。").font(.caption)
            }
            foodSection
            expenses
            traffic
        }.navigationTitle("校园生活").scrollDismissesKeyboard(.interactively)
    }
    private var foodSection:some View {
        Section("食堂 · 今天吃什么") {
            HStack {
                TextField("食堂和档口",text:$food)
                Button("收藏"){db.set(StudioRecord(type:"meal",title:food));food=""}.disabled(food.isEmpty)
            }
            ForEach(db.list("meal")) { m in
                Text(m.title).swipeActions{Button("移除",role:.destructive){db.delete(m)}}
            }
            if !db.list("meal").isEmpty {
                Button("从收藏中随机选一家"){pick=db.list("meal").randomElement()?.title ?? ""}
                if !pick.isEmpty {Text(pick).font(.headline)}
            }
        }
    }
    private var expenses:some View {
        Section("校园消费 · 手动记账") {
            Picker("分类",selection:$category){ForEach(categories,id:\.self){Text($0)}}
            TextField("金额（元）",text:$amount).keyboardType(.decimalPad)
            DatePicker("记账日期",selection:$month,displayedComponents:.date)
            Button("记一笔"){
                guard let n=Double(amount),n.isFinite,n>0,n<1000000 else {message="请检查金额";return}
                db.set(StudioRecord(type:"expense",title:category,date:month,amount:n))
                amount="";message=""
            }
            if !message.isEmpty {Text(message).font(.caption)}
            Text("所选月合计 "+cost(spending)).bold()
            ForEach(categories,id:\.self) { c in
                let rows=spending.filter{$0.title==c}
                if !rows.isEmpty {LabeledContent(c,value:cost(rows))}
            }
            DisclosureGroup("消费明细") {
                ForEach(spending){ e in
                    LabeledContent(PlanDates.key(e.date)+"  "+e.title,value:cost([e]))
                        .swipeActions{Button("删除",role:.destructive){db.delete(e)}}
                }
            }
        }
    }
    private var traffic:some View {
        Section("校园地图与出行") {
            Link("学校地图及交通",destination:URL(string:"https://icc.tiangong.edu.cn/2017/0630/c3353a27582/page.htm")!)
            TextField("教学楼、快递站、食堂",text:$search)
            if let url = URLComponents(string:"https://maps.apple.com/") {
                let destination=Self.mapURL(url,search)
                if let destination {Link("在地图中搜索",destination:destination)}
            }
            TextField("线路与站点",text:$bus)
            DatePicker("乘车日期和时间",selection:$time)
            Button("保存到个人时刻表") {db.set(StudioRecord(type:"bus",title:bus,date:time))}.disabled(bus.isEmpty)
            PhotosPicker(selection:$photo,matching:.images){Label("从时刻表截图提取班次",systemImage:"text.viewfinder")}
                .onChange(of:photo){_,p in
                    guard let p else {return}
                    schedules="识别中"
                    Task {
                        defer {photo=nil}
                        do {
                            guard let data=try await p.loadTransferable(type:Data.self) else {throw CocoaError(.fileReadCorruptFile)}
                            let text=try await PlanOCR.read(data)
                            let list=Set(PlanNotice(text).times).sorted()
                            schedules=list.isEmpty ? "没有识别到时间，请手动录入" : list.map(PlanMath.clock).joined(separator:"  ")
                        } catch {schedules="识别失败，请手动录入"}
                    }
                }
            if !schedules.isEmpty {
                Text(schedules).font(.caption)
                ForEach(PlanNotice(schedules).times,id:\.self){ m in
                    Button("选择 "+PlanMath.clock(m)){time=PlanDates.plus(time,m)}
                }
            }
            ForEach(db.list("bus").sorted{$0.date<$1.date}){ e in
                Button {
                    let m=PlanDates.minute(e.date)
                    edit(PlanEntry(day:PlanDates.key(e.date),title:e.title+" 发车",kind:.life,start:m,end:min(m+5,1440),alert:15))
                } label: {
                    VStack(alignment:.leading){
                        Text(e.title)
                        Text(e.date.formatted(date:.abbreviated,time:.shortened)+" · 添加提醒").font(.caption)
                    }
                }.swipeActions{Button("删除",role:.destructive){db.delete(e)}}
            }
            Text("非实时班次，请按运营方通知核对日期和方向后再添加。").font(.caption)
        }
    }
    static func mapURL(_ parts:URLComponents,_ q:String)->URL? {
        var u=parts;u.queryItems=[URLQueryItem(name:"q",value:"天津工业大学 "+q)];return u.url
    }
}

struct StudioMeter:View {
    @EnvironmentObject var db:Studio
    var body:some View {
        let readings=db.list("meter").sorted{$0.date<$1.date}
        let unit=readings.last?.detail ?? "度"
        let series=Array(readings.filter{$0.detail==unit}.suffix(30))
        return Section("电费趋势 · "+unit) {
            if series.count>=2 {
                Chart(series){ r in
                    LineMark(x:.value("记录时间",r.date),y:.value("余额",r.amount)).symbol(.circle)
                }.frame(height:150).foregroundStyle(Color.indigo)
            }
            if let days=StudioMetrics.estimate(readings) {
                Text(String(format:"按最近消耗速度，读数当时约可用 %.1f 天",days)).bold()
            } else {Text("同单位、间隔至少一天且读数下降后可估算。充值后重新累计。").font(.caption)}
            DisclosureGroup("最近记录") {
                ForEach(Array(readings.suffix(30).reversed())) { r in
                    LabeledContent(r.date.formatted(date:.abbreviated,time:.shortened),value:String(format:"%.2f",r.amount)+r.detail)
                        .swipeActions{Button("移除",role:.destructive){db.delete(r)}}
                }
            }
        }
    }
}

struct StudioPair:View {
    let context:PlanContext
    let edit:(PlanEntry)->Void
    @EnvironmentObject var db:Studio
    @State private var title=""
    @State private var date=Date()
    @State private var choice="愿望"
    @State private var incoming=""
    @AppStorage("studio.fragment.url") private var address=""
    var body:some View {
        List {
            Section("共同时间") {
                NavigationLink("交换空档与约会建议"){PlanTogether(context:context,edit:edit)}
                Text("可在 Apple 日历里共享单独的日历，双方在时序勾选读取。只分享具体活动时，请用编辑页的单次日历复制或下方分享。").font(.footnote)
                DisclosureGroup("选一条安排分享") {
                    ForEach(CampusClock.sorted(context.saved.filter{!$0.done && $0.day>=PlanDates.key(Date())})) {item in
                        ShareLink(item:item.day+" "+PlanTools.text(item.interval)+" "+item.title){Text(item.day+"  "+item.title)}
                    }
                }
            }
            Section("纪念日、愿望与一起自习") {
                Picker("类型",selection:$choice) {ForEach(["愿望","纪念日","自习打卡"],id:\.self){Text($0)}}.pickerStyle(.segmented)
                TextField("写下想记住的事",text:$title)
                DatePicker("日期",selection:$date,displayedComponents:.date)
                Button("记录"){db.set(StudioRecord(type:"pair",title:title,detail:choice,date:date,done:choice=="自习打卡"));title=""}.disabled(title.isEmpty)
                Text("一起自习共 \(db.list("pair").filter{$0.detail=="自习打卡"}.count) 次").font(.footnote)
                ForEach(db.list("pair").sorted{$0.date>$1.date}) {item in pairRow(item)}
            }
            Section("FRAGMENTS 与双人分享") {
                TextField("自己的 FRAGMENTS 网站 https://…",text:$address).keyboardType(.URL).textInputAutocapitalization(.never)
                if let url=URL(string:address),url.scheme=="https",url.host != nil,url.user==nil,url.password==nil {Link("打开双人网站",destination:url)}
                Text("点记录右侧分享按钮复制一条内容，到配套网站解锁后选择「导入时序」。也可在另一台时序中粘贴，双方各自保留副本。").font(.caption)
                TextField("粘贴对方分享的时序记录",text:$incoming,axis:.vertical)
                if let item=Self.parse(incoming) {
                    Text(item.detail+" · "+item.title)
                    Button("确认导入本机"){db.set(item);incoming=""}
                } else if !incoming.isEmpty {Text("请粘贴完整的时序记录。")}
            }
        }.navigationTitle("双人空间").scrollDismissesKeyboard(.interactively)
    }
    private func pairRow(_ r:StudioRecord)->some View {
        let next=StudioMetrics.next(r.date,now:Date())
        let days=PlanDates.cal.dateComponents([.day],from:PlanDates.cal.startOfDay(for:Date()),to:next).day ?? 0
        let text="时序分享\n"+PlanDates.key(r.date)+"\n"+r.detail+"\n"+r.title
        return HStack {
            VStack(alignment:.leading,spacing:6){
                Text(r.title).strikethrough(r.detail=="愿望" && r.done)
                Text(r.detail+" · "+PlanDates.key(r.date)).font(.caption)
                if r.detail=="纪念日" {
                    Button(days==0 ? "今天 · 添加提醒":"还有 \(days) 天 · 添加提醒"){
                        edit(PlanEntry(day:PlanDates.key(next),title:r.title,kind:.life,start:540,end:555,alert:1440))
                    }.buttonStyle(.borderless)
                }
                if r.detail=="愿望" {Button(r.done ? "重新打开":"标为实现"){db.toggle(r)}.buttonStyle(.borderless)}
            }
            Spacer()
            ShareLink(item:text){Image(systemName:"square.and.arrow.up")}.buttonStyle(.borderless)
        }.swipeActions{Button("删除",role:.destructive){db.delete(r)}}
    }
    static func parse(_ raw:String)->StudioRecord? {
        let parts=raw.components(separatedBy:"\n")
        guard parts.count==4,parts[0]=="时序分享",parts[1].count==10,let day=PlanDates.day(parts[1]),
              ["愿望","纪念日","自习打卡"].contains(parts[2]),!parts[3].isEmpty,parts[3].count<=500 else {return nil}
        return StudioRecord(type:"pair",title:parts[3],detail:parts[2],date:day,done:parts[2]=="自习打卡")
    }
}
