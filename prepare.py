"""在指定上游工作副本中接入时间轴。只接受固定的代码结构。"""
from pathlib import Path
import sys, shutil, plistlib

def prepare(root):
    def change(rel, before, after):
        p = root / rel
        source = p.read_text(encoding="utf-8")
        if source.count(before) != 1:
            raise RuntimeError(f"上游结构不匹配 {rel} {before[:50]}")
        p.write_text(source.replace(before, after), encoding="utf-8")
    bridge = "App/Resources/python/urp_bridge.py"
    client = "App/Resources/python/requests.py"
    change(bridge, "sess.verify = False", "sess.verify = True")
    change(bridge, "与免证书", "与证书验证")
    change(client, "不校验证书", "校验证书")
    change(client, "import http.cookiejar", "import os\nimport http.cookiejar")
    change(client, "    ctx = ssl.create_default_context()", '''    bundle = os.path.join(os.path.dirname(__file__), "planner-roots.pem")
    ctx = ssl.create_default_context(cafile=bundle)''')
    change(client, "def _build_opener(follow_redirects, cookiejar, unverified):", '''class _CampusOnly(urllib.request.BaseHandler):
    # 默认打开钩子会再次检查重定向目标，检查发生在网络请求之前。
    def default_open(self, req):
        target = urllib.parse.urlsplit(req.full_url)
        if target.scheme != "https" or target.netloc.lower() not in (
            "jwxs.tiangong.edu.cn", "jwxs.tiangong.edu.cn:443"
        ):
            raise RuntimeError("已停止访问非教务 HTTPS 地址，请检查学校设置。")
        return None


def _build_opener(follow_redirects, cookiejar, unverified):''')
    change(client, "handlers = [urllib.request.HTTPCookieProcessor(cookiejar)]",
           "handlers = [_CampusOnly(), urllib.request.HTTPCookieProcessor(cookiejar)]")
    change(client, "context=_tls_context(bool(unverified))","context=_tls_context(False)")
    nav = "App/Sources/Features/Navigation/MainTabView.swift"
    tabs = (root / nav).read_text()
    change(nav, tabs[tabs.index("        TabView(selection:"):tabs.index("        .task(id: launchComplete")], "        PlannerHome()\n")
    change(nav, """        .task(id: launchComplete && scenePhase == .active) {
            guard launchComplete, scenePhase == .active else { return }
            while !Task.isCancelled {
                await power.refreshIfDue()
                do { try await Task.sleep(for: .seconds(60)) } catch { break }
            }
        }""","")
    express = "App/Sources/Features/Express/ExpressView.swift"
    change(express,"struct ExpressView: View {","""struct ExpressView: View {
    var planImport: ((ExpressParcel) -> Void)? = nil""")
    change(express,"""                                    ExpressParcelRow(item: item)
                                }
                            }
                        } else if state.busy""","""                                    ExpressParcelRow(item: item)
                                }
                                if let planImport {
                                    Button { planImport(item) } label: {
                                        Label("安排取件提醒", systemImage:"bell.badge")
                                    }.buttonStyle(.borderless)
                                }
                            }
                        } else if state.busy""")
    reserves = "App/Sources/Features/Seat/MyReservesView.swift"
    change(reserves,"struct MyReservesView: View {","""struct MyReservesView: View {
    var planImport: ((Reserve) -> Void)? = nil""")
    change(reserves,"                    if let scan = reserve.scanAction {","""                    if let planImport, [0,9,1].contains(reserve.status), reserve.startMs > 0,
                       reserve.endMs > reserve.startMs {
                        let a = Date(timeIntervalSince1970:Double(reserve.startMs)/1000)
                        let b = Date(timeIntervalSince1970:Double(reserve.endMs)/1000)
                        if b > Date() && PlanDates.cal.isDate(a,inSameDayAs:b) && PlanDates.minute(b)>PlanDates.minute(a) {
                            Button("添加到时间轴与提醒") {planImport(reserve)}
                        }
                    }
                    if let scan = reserve.scanAction {""")
    seat = "App/Sources/Features/Seat/SeatListView.swift"
    change(seat, "struct SeatListView: View {", """struct SeatListView: View {
    @AppStorage("studio.room") private var lastRoom = "" """ )
    change(seat, "ForEach(rooms) { room in", "ForEach(rooms.sorted { ($0.name == lastRoom ? 0 : 1) < ($1.name == lastRoom ? 0 : 1) }) { room in")
    seat = "App/Sources/Features/Seat/SeatBookingSheet.swift"
    change(seat,'                message = "预约成功：',"""                UserDefaults.standard.set(room.name,forKey:"studio.room")
                UserDefaults.standard.set(seat,forKey:"studio.seat."+room.name)
                message = "预约成功：""")
    change(seat,'                        TextField("座位号", text: $seatNumber)',"""                        if let last = UserDefaults.standard.string(forKey:"studio.seat."+room.name) {
                            Button("上次 "+last) { seatNumber = last }.buttonStyle(.borderless).disabled(busy || loading)
                        }
                        TextField("座位号", text: $seatNumber)""")
    app = root / "App/Sources/TGYouApp.swift"
    source = app.read_text()
    assert source.count("enum PowerBackground {") == 1
    app.write_text(source.split("enum PowerBackground {")[0]+"""enum PowerBackground {
    static let identifier = "org.campusplanner.timeline.ios.refresh"
    static func schedule() {
        let prefs = UserDefaults.standard
        guard prefs.bool(forKey:"plan.ship.watch"),prefs.bool(forKey:"studio.bg") else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier:identifier)
            prefs.removeObject(forKey:"studio.bg.status")
            return
        }
        let request = BGAppRefreshTaskRequest(identifier:identifier)
        request.earliestBeginDate = Date().addingTimeInterval(1800)
        do {
            try BGTaskScheduler.shared.submit(request)
            prefs.removeObject(forKey:"studio.bg.status")
        } catch {prefs.set("后台查件暂不可用，请在前台检查。",forKey:"studio.bg.status")}
    }
    @MainActor static func refresh() async {
        schedule()
        guard !Task.isCancelled,UserDefaults.standard.bool(forKey:"studio.bg") else {return}
        await CampusAlerts.checkShipments()
    }
}
""")
    home = "App/Sources/Features/Home/HomeView.swift"
    change(home,"                    powerCard\n","")
    change(home,"case 0: FreeClassroomView()", 'case 0: Text("请到「时间轴」选择日期，点「找自习室」按空闲节次查询。")')
    change(home,"case Self.powerDestination: PowerView()", 'case Self.powerDestination: Text("本版本未配置电费服务。")')
    change(home,'("空闲教室",','("自习室指引",')
    change("App/Sources/RootView.swift","    @State private var opening = true",'''    @State private var opening = true
    @State private var enteringCampus = false''')
    change("App/Sources/RootView.swift","                if !model.welcome.completed {",'''                if !model.isLoggedIn && !enteringCampus {
                    PlannerHome(onLogin: { enteringCampus = true })
                } else if !model.welcome.completed {''')
    change("App/Sources/RootView.swift","                    LoginView()",'''                    VStack(spacing: 0) {
                        Button("返回本机时间轴") { enteringCampus = false }
                        LoginView()
                    }''')
    change("App/Sources/RootView.swift","        .environment(model)\n        .task",'''        .environment(model)
        .onChange(of: model.isLoggedIn) { _, active in
            if active { enteringCampus = false }
        }
        .task''')
    change("project.yml","PRODUCT_BUNDLE_IDENTIFIER: com.hitman.tgyou\n","PRODUCT_BUNDLE_IDENTIFIER: org.campusplanner.timeline.ios\n")
    change("project.yml","PRODUCT_BUNDLE_IDENTIFIER: com.hitman.tgyou.widget","PRODUCT_BUNDLE_IDENTIFIER: org.campusplanner.timeline.ios.widget")
    change("project.yml","        CODE_SIGN_ENTITLEMENTS: Widget/Resources/TGYouWidget.entitlements\n","")
    project = root / "project.yml"
    project.write_text(project.read_text().replace('"2.1.102"', '"3.0.0"').replace('"247"', '"250"'))
    change(bridge,'        catalog_buildings, _ = _classroom_catalog()','        catalog_buildings = []  # 只展示教务实际返回的可用楼栋')
    change("App/Sources/Features/Reminders/ClassReminderScheduler.swift","planned.prefix(60)","planned.prefix(36)")
    change("App/Sources/Features/AppModel.swift", """        let snapshot = WidgetSnapshotBuilder.weekAhead(schedule: schedule, settings: settings, adjustments: adjustments)
        CourseActivityController.sync(snapshot, enabled: isLoggedIn && settings.courseLiveActivity)
        WidgetSnapshotStore.save(snapshot)
        WidgetCenter.shared.reloadAllTimelines()""","        PlanSignals.refresh(self)")
    change("Widget/Info.plist","<string>TGYou</string>","<string>时序</string>")
    change("App/Sources/Data/CourseActivityController.swift",'title: "即将上课", body: "还有 15 分钟上课"','title: "日程即将开始", body: "还有 15 分钟"')
    change("Widget/Sources/CourseLiveWidget.swift",'"即将上课" : "上课中"','"即将开始" : "进行中"')
    widget = "Widget/Sources/TGYouWidget.swift"
    change(widget,".supportedFamilies([.systemSmall, .systemMedium])",".supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])")
    change(widget,"            ScheduleWidgetView(entry: entry)", "            PlanSmallLock(entry: entry)")
    change(widget,"查看今日课程安排与教学周次","查看今天的课程和个人安排")
    with (root / widget).open("a",encoding="utf-8") as f:
        f.write("""
struct PlanSmallLock: View {
    @Environment(\\.widgetFamily) private var family
    let entry:ScheduleEntry
    var body: some View {
        if family == .accessoryRectangular {
            VStack(alignment:.leading) {
                if let item = entry.snapshot.courses.first {
                    Text(item.timeText+" – "+item.endTimeText).font(.caption.monospacedDigit())
                    Text(item.name).font(.headline).lineLimit(1).privacySensitive()
                    Text(item.place).font(.caption).lineLimit(1).privacySensitive()
                } else {
                    Text(entry.sharedContainerAvailable ? "时序 · 暂无安排" : "时序 · 需要共享权限")
                }
            }.containerBackground(.clear,for:.widget)
        } else {
            ScheduleWidgetView(entry:entry)
        }
    }
}
""")
    change("project.yml","        CODE_SIGN_ENTITLEMENTS: App/Resources/TGYou.entitlements\n","")
    change("project.yml","      - path: App/Resources/PowerClient.txt\n        optional: true", "      - path: App/Resources/NOTICE.txt")
    change("Shared/JsonFileStore.swift",'static let appGroupID = "group.com.hitman.tgyou"','static let appGroupID = "group.org.campusplanner.timeline.ios"')
    info = root / "App/Info.plist"
    d = plistlib.loads(info.read_bytes())
    d["BGTaskSchedulerPermittedIdentifiers"] = ["org.campusplanner.timeline.ios.refresh"]
    d["CFBundleDisplayName"] = "时序"
    d.pop("CFBundleURLTypes",None)
    d["NSSupportsLiveActivities"] = True
    d["NSCalendarsFullAccessUsageDescription"] = "读取选中日历的忙碌时段，计算空档和冲突。开启同步后，将安排写入专用日历并读回修改。"
    d["NSCalendarsWriteOnlyAccessUsageDescription"] = "按照你的选择将日程添加到 Apple 日历。"
    info.write_bytes(plistlib.dumps(d))
    here = Path(__file__).resolve().parent
    shutil.copytree(here / "Sources", root / "App/Sources/Features/Planner")
    shutil.copyfile(here / "LICENSE", root / "App/Resources/NOTICE.txt")

if __name__ == "__main__":
    prepare(Path(sys.argv[1]))
