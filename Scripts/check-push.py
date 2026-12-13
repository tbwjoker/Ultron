"""Read the APNs entitlement in a locally signed IPA. Never runs the app."""
import plistlib
import re
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

def inspect(ipa):
    with zipfile.ZipFile(ipa) as z:
        apps=[n for n in z.namelist() if re.fullmatch(r"Payload/[^/]+\.app/Info\.plist",n)]
        if len(apps)!=1 or z.getinfo(apps[0]).file_size>1024*1024:
            raise ValueError()
        name=plistlib.loads(z.read(apps[0]))["CFBundleExecutable"]
        if not re.fullmatch(r"[a-zA-Z0-9_-]+",name):
            raise ValueError()
        binary=apps[0].rsplit("/",1)[0]+"/"+name
        if z.getinfo(binary).file_size>128*1024*1024:
            raise ValueError()
        with tempfile.TemporaryDirectory() as directory:
            path=Path(directory)/"AppBinary"
            path.write_bytes(z.read(binary))
            r=subprocess.run(["/usr/bin/codesign","-d","--entitlements",":-",str(path)],
                             capture_output=True,timeout=15)
        if r.returncode or not r.stdout:
            return "无法确认推送权限。请检查重签后的 IPA。"
        env=plistlib.loads(r.stdout).get("aps-environment")
        if env in ("development","production"):
            return f"签名包含 aps-environment ({env})。仍需核对描述文件和 APNs 服务端授权。"
        return "签名未包含 aps-environment。"
if __name__=="__main__":
    if len(sys.argv)!=2:
        sys.exit("用法 python3 Scripts/check-push.py 已签名.ipa")
    try:
        print(inspect(sys.argv[1]))
    except (ValueError,KeyError,OSError,zipfile.BadZipFile,plistlib.InvalidFileException,subprocess.TimeoutExpired):
        sys.exit("未能读取签名权限。")
