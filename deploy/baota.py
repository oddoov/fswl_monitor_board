"""Package the checked release for the BaoTa file manager and server terminal."""
import hashlib
from pathlib import Path
import zipfile

ROOT = Path(__file__).resolve().parents[1]
RELEASE = ROOT / "release"
ARCHIVE = RELEASE / "fswl-monitor-hk.tar.gz"

MAIN = '''import hashlib
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import zipfile

if sys.argv[1:] not in ([], ["--check"]):
    sys.exit("用法 python3 fswl-monitor.pyz [--check]")
with zipfile.ZipFile(sys.argv[0]) as package:
    data = package.read("board.tar.gz")
if hashlib.sha256(data).hexdigest() != "@SHA256@":
    sys.exit("安装包校验失败，请重新上传。")
with tempfile.TemporaryDirectory(prefix="fswl-") as workspace:
    bundle = Path(workspace) / "board.tar.gz"
    bundle.write_bytes(data)
    subprocess.check_call(["tar", "-xzf", str(bundle)], cwd=workspace)
    for script in ["install.sh", "rollback.sh"]:
        subprocess.check_call(["bash", "-n", script], cwd=workspace)
    print("安装包校验通过。", flush=True)
    if sys.argv[1:] == ["--check"]:
        sys.exit(0)
    if os.geteuid() != 0 or not sys.platform.startswith("linux"):
        sys.exit("请在目标 Linux 服务器有管理员权限的终端中运行。")
    print("开始检查 7DG 网站和运行环境。", flush=True)
    sys.exit(subprocess.call(["bash", "install.sh"], cwd=workspace))
'''

if __name__ == "__main__":
    data = ARCHIVE.read_bytes()
    digest = hashlib.sha256(data).hexdigest()
    if digest != (RELEASE / "SHA256SUMS").read_text().split()[0]:
        raise SystemExit("原部署包 SHA-256 不匹配")
    with zipfile.ZipFile(RELEASE / "fswl-monitor.pyz", "w") as package:
        package.writestr("__main__.py", MAIN.replace("@SHA256@", digest))
        package.writestr("board.tar.gz", data)
