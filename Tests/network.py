"""离线检查。仅构造请求对象，不发送请求。"""
from pathlib import Path
import sys, ssl, urllib.request
sys.path.insert(0, str(Path("App/Resources/python").resolve()))
import requests
import urp_bridge
assert urp_bridge._new_session().verify is True
ctx = requests._tls_context(False)
assert ctx.verify_mode == ssl.CERT_REQUIRED and ctx.check_hostname and ctx.get_ca_certs()
opener = requests._build_opener(True, None, False)
assert any(isinstance(x, requests._CampusOnly) for x in opener.handlers)
guard = requests._CampusOnly()
assert guard.default_open(urllib.request.Request("https://jwxs.tiangong.edu.cn/")) is None
for url in ["http://jwxs.tiangong.edu.cn/", "https://example.org/"]:
    try:
        guard.default_open(urllib.request.Request(url))
    except RuntimeError:
        continue
    raise AssertionError("教务域名检查未生效")
print("教务连接离线检查通过")
