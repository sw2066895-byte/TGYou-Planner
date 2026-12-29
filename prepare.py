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
    change(nav, "            ScheduleView()", '''            PlannerHome()
                .tabItem { Label("时间轴", systemImage: "clock") }
                .tag(1)

            ScheduleView()''')
    change(nav, "@State private var selection = 0", "@State private var selection = 1")
    change(nav, """        .task(id: launchComplete && scenePhase == .active) {
            guard launchComplete, scenePhase == .active else { return }
            while !Task.isCancelled {
                await power.refreshIfDue()
                do { try await Task.sleep(for: .seconds(60)) } catch { break }
            }
        }""","")
    home = "App/Sources/Features/Home/HomeView.swift"
    change(home,"                    powerCard\n","")
    change(home,"case 0: FreeClassroomView()", 'case 0: Text("本版本缺少获授权的教室目录，暂不提供查询。")')
    change(home,"case Self.powerDestination: PowerView()", 'case Self.powerDestination: Text("本版本未配置电费服务。")')
    change(home,'("空闲教室",','("教室未接入",')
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
    change("project.yml","      - target: TGYouWidget\n        embed: true\n","")
    change("project.yml","        CODE_SIGN_ENTITLEMENTS: App/Resources/TGYou.entitlements\n","")
    change("project.yml","      - path: App/Resources/PowerClient.txt\n        optional: true", "      - path: App/Resources/NOTICE.txt")
    change("Shared/JsonFileStore.swift",'static let appGroupID = "group.com.hitman.tgyou"','static let appGroupID = "group.org.campusplanner.timeline.ios"')
    info = root / "App/Info.plist"
    d = plistlib.loads(info.read_bytes())
    d["CFBundleDisplayName"] = "时序"
    d.pop("CFBundleURLTypes",None)
    d["NSSupportsLiveActivities"] = False
    info.write_bytes(plistlib.dumps(d))
    here = Path(__file__).resolve().parent
    shutil.copytree(here / "Sources", root / "App/Sources/Features/Planner")
    shutil.copyfile(here / "LICENSE", root / "App/Resources/NOTICE.txt")

if __name__ == "__main__":
    prepare(Path(sys.argv[1]))
