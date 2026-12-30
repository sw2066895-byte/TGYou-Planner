import SwiftUI
import UserNotifications

@MainActor final class Studio:ObservableObject {
    static var file:URL {PlanSignals.file.deletingLastPathComponent().appendingPathComponent("studio-v1.json")}
    @Published private(set) var records:[StudioRecord] = []
    @Published var error = ""
    private var blocked = false
    init() {
        if FileManager.default.fileExists(atPath:Self.file.path) {
            if let data = JsonFileStore.read([StudioRecord].self,from:Self.file) {records = data}
            else {blocked = true; error = "工作台数据读取失败，暂停写入以保护原文件。"}
        }
    }
    func list(_ type:String,_ parent:String? = nil) -> [StudioRecord] {
        records.filter{$0.type == type && (parent == nil || $0.parent == parent)}
    }
    @discardableResult func save(_ new:[StudioRecord],remove:Set<String> = []) -> Bool {
        let ids = Set(new.map(\.id)).union(remove)
        let all = records.filter{!ids.contains($0.id)} + new
        guard !blocked,JsonFileStore.write(all,to:Self.file) else {error = "工作台保存失败，请检查存储和备份。";return false}
        records = all
        return true
    }
    func set(_ item:StudioRecord) {save([item])}
    func toggle(_ item:StudioRecord) {var r=item;r.done.toggle();set(r)}
    func delete(_ item:StudioRecord) {
        let ids = Set(records.filter{$0.parent == item.id || $0.id == item.id}.map(\.id))
        if save([],remove:ids) { UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers:ids.map{"studio."+String($0)}) }
    }
}

struct StudioMenu:View {
    let group:[PlanFeature]
    let open:(PlanFeature)->Void
    var body:some View {
        ForEach(group) { f in
            Button {open(f)} label:{
                HStack {
                    Image(systemName:f.symbol).font(.headline).frame(width:36,height:36)
                        .background(Color.accentColor.opacity(0.11),in:RoundedRectangle(cornerRadius:11))
                    Text(f.rawValue).foregroundStyle(.primary)
                    Spacer()
                    Image(systemName:"chevron.right").font(.caption).foregroundStyle(.secondary)
                }.contentShape(Rectangle())
            }
        }
    }
}

struct StudioHome:View {
    let context:PlanContext
    let open:(PlanFeature)->Void
    let edit:(PlanEntry)->Void
    let showSchedule:()->Void
    @AppStorage("studio.finals") var finals = false
    @AppStorage("plan.ship.status") var delivery = ""
    @AppStorage("plan.power.latest") var power = ""
    @AppStorage("plan.power.unit") var unit = "度"
    @AppStorage("studio.todo.status") var tasks = ""
    @AppStorage("studio.bg.status") var bgStatus = ""
    @EnvironmentObject var studio:Studio
    var body:some View {
        NavigationStack {
            TimelineView(.everyMinute) { tick in
                dashboard(tick.date)
            }.navigationTitle("今天").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement:.topBarLeading) {
                        Button {open(.settings)} label:{Image(systemName:"gearshape")}.accessibilityLabel("偏好设置")
                    }
                    ToolbarItem(placement:.topBarTrailing) {
                        Button(action:add) {Image(systemName:"plus")}.accessibilityLabel("添加安排")
                    }
                }
        }
    }
    private func add() {
        let now = Date()
        let free = context.rules.slots(context.entries(now),on:now)
        let start = free.first(where:{$0.count>=30})?.lowerBound ?? min(1439,PlanDates.minute(now))
        edit(PlanEntry(day:PlanDates.key(now),title:"",kind:.work,start:start,end:min(start+30,1440)))
    }
    private func dashboard(_ now:Date) -> some View {
        let rows = context.entries(now)
        let minute = PlanDates.minute(now)
        let remaining:[PlanEntry] = rows.filter{!$0.done && $0.end>minute}
        return ScrollView {
            VStack(alignment:.leading,spacing:17) {
                hero(now,remaining:remaining)
                quick
                if finals {
                    Button {open(.finals)} label:{Label("期末模式已开启 · 查看复习进度",systemImage:"graduationcap.fill")}
                }
                deadlines(now)
                upcoming(remaining,all:rows)
                servicePanel
                if !studio.error.isEmpty {Text(studio.error).foregroundStyle(.red)}
            }.padding(18)
        }.background(Color(uiColor:.systemGroupedBackground))
    }
    @ViewBuilder private func upcoming(_ remaining:[PlanEntry],all:[PlanEntry]) -> some View {
        HStack {
            Text("接下来的安排").font(.headline)
            Spacer()
            Button("完整日程",action:showSchedule).font(.subheadline)
        }
        if remaining.isEmpty {Text("今天的剩余时段还没有安排。").foregroundStyle(.secondary)}
        ForEach(Array(remaining.prefix(5))) { e in
            eventCard(e,conflict:all.contains(where:{e.conflicts($0)}))
        }
    }
    private func eventCard(_ e:PlanEntry,conflict:Bool)->some View {
        Button {
            if e.imported {showSchedule()} else {edit(e)}
        } label:{
            HStack {
                Text(PlanMath.clock(e.start)).font(.callout.monospacedDigit().bold())
                Capsule().fill(e.kind.color).frame(width:4,height:36)
                VStack(alignment:.leading,spacing:4) {
                    Text(e.title).font(.headline).lineLimit(2)
                    Text(e.detail.isEmpty ? e.badge : e.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                if conflict {Image(systemName:"exclamationmark.triangle.fill").foregroundStyle(.orange)}
            }.padding(14).background(.regularMaterial,in:RoundedRectangle(cornerRadius:17))
        }.buttonStyle(.plain)
    }
    private var balanceLine:String {
        let water = UJingStore().account()
        let powerText:String = power.isEmpty ? "未记录" : power+unit
        let waterText:String = water.loggedIn ? water.balanceText : "未登录"
        return "电费 "+powerText+"  ·  U净 "+waterText
    }
    private var servicePanel:some View {
        VStack(alignment:.leading,spacing:10) {
            if !tasks.isEmpty {Button(tasks){open(.homework)}}
            if !delivery.isEmpty {Button(delivery){open(.parcels)}}
            if !bgStatus.isEmpty {Button(bgStatus){open(.parcels)}}
            Button {open(.utilities)} label:{Label(balanceLine,systemImage:"bolt")}
            Text("余额为最近记录，点开更新").foregroundStyle(.secondary)
        }.font(.footnote)
    }
    private func hero(_ now:Date,remaining:[PlanEntry]) -> some View {
        let free = context.rules.slots(context.entries(now),on:now)
        let next = remaining.first{$0.kind == .course}
        let total = free.reduce(0){$0+$1.count}
        return VStack(alignment:.leading,spacing:14) {
            HStack {
                Text(now.formatted(.dateTime.month().day().weekday(.wide))).bold()
                Spacer()
                Image(systemName:"sun.max.fill").font(.title2)
            }
            Text("今天还可安排").font(.caption).opacity(0.86)
            Text(PlanMath.duration(total)).font(.system(size:33,weight:.bold,design:.rounded))
            GeometryReader { g in
                let unit = g.size.width/960
                ZStack(alignment:.leading) {
                    Capsule().fill(.white.opacity(0.23))
                    ForEach(free,id:\.self) { x in
                        Capsule().fill(.white).frame(width:unit*CGFloat(x.count)).offset(x:unit*CGFloat(x.lowerBound-420))
                    }
                }
            }.frame(height:8)
            HStack {
                Text("07:00");Spacer();Text("空档已预留休息与缓冲");Spacer();Text("23:00")
            }.font(.caption2)
            Button {open(.smart)} label:{
                HStack {
                    if let next {
                        Text(PlanMath.clock(next.start)+"  "+next.title).bold().lineLimit(1)
                        Spacer()
                        Text(next.detail).lineLimit(1)
                    } else {Text("今天没有剩余课程");Spacer()}
                    Image(systemName:"chevron.right")
                }.font(.subheadline).padding(12).background(.white.opacity(0.14),in:RoundedRectangle(cornerRadius:14))
            }
        }.padding(21).foregroundStyle(.white)
            .background(LinearGradient(colors:[Color(red:0.12,green:0.11,blue:0.32),Color(red:0.34,green:0.25,blue:0.76)],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:26))
    }
    private var quick:some View {
        HStack {
            ForEach([PlanFeature.notice,.arrange,.parcels,.seat]) { f in
                Button {open(f)} label:{
                    VStack(spacing:8) {
                        Image(systemName:f.symbol).font(.title3).frame(width:46,height:42)
                            .background(Color.accentColor.opacity(0.12),in:RoundedRectangle(cornerRadius:15))
                        Text(f.rawValue).foregroundStyle(.primary).font(.caption).lineLimit(1).minimumScaleFactor(0.75)
                    }.frame(maxWidth:.infinity)
                }
            }
        }
    }
    @ViewBuilder private func deadlines(_ now:Date) -> some View {
        let entries = CampusClock.sorted(context.saved.filter{!$0.done && ($0.isDue || $0.exam == true)})
        let future = entries.filter{(PlanDates.instant($0) ?? .distantPast)>=now}
        let late = entries.filter{$0.isDue && (PlanDates.instant($0) ?? .distantFuture)<now}
        if !future.isEmpty || !late.isEmpty {
            VStack(alignment:.leading,spacing:12) {
                Text("近期截止与考试").font(.headline)
                if !late.isEmpty {Button("逾期 \(late.count) 项 · 查看待办"){open(.pending)}.foregroundStyle(.red)}
                ForEach(Array(future.prefix(3))) {e in
                    Button {edit(e)} label:{
                        HStack {
                            Text(e.badge).font(.caption.bold()).foregroundStyle(e.kind.color)
                            Text(e.title).lineLimit(1).foregroundStyle(.primary)
                            Spacer()
                            Text(e.countdown(now)).font(.caption.monospacedDigit())
                        }.font(.subheadline)
                    }
                }
            }.padding().background(.regularMaterial,in:RoundedRectangle(cornerRadius:20))
        }
    }
}

