#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
# Copyright (C) 2026 oddoov | https://github.com/oddoov/fswl_monitor_board
"""FUTSU host metrics for Linux. Run as root once to install; the service is unprivileged."""
import getpass
import json
import os
import platform
import pwd
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path
from urllib.request import build_opener, HTTPRedirectHandler, Request
from urllib.error import HTTPError

BASE = "https://monitor.example.invalid/monitor/api/"
HOME = Path("/opt/fswl-probe")
CONFIG = Path("/etc/fswl-probe.env")
STATE_DIR = Path("/var/lib/fswl-probe")
STATE = STATE_DIR/"reboot.json"
SUDOERS = Path("/etc/sudoers.d/fswl-probe")
UNIT = Path("/etc/systemd/system/fswl-probe.service")
def trusted_program(name, locations):
    for location in locations:
        path=Path(location)
        try:
            info=path.stat()
            if path.is_file() and os.access(str(path),os.X_OK) and info.st_uid==0 and not (info.st_mode & 0o022):
                return str(path.resolve())
        except OSError:
            continue
    raise RuntimeError("找不到安全的系统程序："+name)


SYSTEMCTL = SUDO = VISUDO = USERADD = None
if __name__ == "__main__" and sys.platform.startswith("linux"):
    SYSTEMCTL = trusted_program("systemctl",("/usr/bin/systemctl","/bin/systemctl"))
    SUDO = trusted_program("sudo",("/usr/bin/sudo","/bin/sudo"))
    VISUDO = trusted_program("visudo",("/usr/sbin/visudo","/sbin/visudo","/usr/bin/visudo"))
    USERADD = trusted_program("useradd",("/usr/sbin/useradd","/sbin/useradd","/usr/bin/useradd"))
SERVICE = """[Unit]
Description=FUTSU host metrics
After=network-online.target

[Service]
User=fswl-probe
Group=fswl-probe
EnvironmentFile=/etc/fswl-probe.env
ExecStart=/usr/bin/python3 -I -u /opt/fswl-probe/fswl-agent.py run
Restart=on-failure
RestartSec=15
ProtectHome=yes
ProtectSystem=full
PrivateTmp=yes
NoNewPrivileges=no

[Install]
WantedBy=multi-user.target
"""


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, *args):
        return None


def post(path, token, payload):
    request = Request(BASE + path, data=json.dumps(payload).encode(), headers={
        "Authorization": "Bearer " + token, "Content-Type": "application/json"})
    with build_opener(NoRedirect()).open(request, timeout=8) as response:
        if path == "pair" and response.status == 200:
            return json.loads(response.read(2048).decode())
        if response.status != 204:
            raise ValueError("监控服务返回了意外响应，请确认主面板已更新")


def request(path, token, payload=None):
    data = None if payload is None else json.dumps(payload).encode()
    headers = {"Authorization":"Bearer "+token}
    if data is not None:
        headers["Content-Type"]="application/json"
    req=Request(BASE+path,data=data,headers=headers)
    with build_opener(NoRedirect()).open(req,timeout=8) as response:
        return None if response.status == 204 else json.loads(response.read(2048).decode())


def report_command(node, command_id, control_key, result):
    return request("control/{}/command/{}/complete".format(node,command_id),
                   control_key,{"result":result})


def counters(proc=Path("/proc")):
    ticks = [int(v) for v in (proc/"stat").read_text().splitlines()[0].split()[1:9]]
    network = {}
    for line in (proc/"net/dev").read_text().splitlines():
        if ":" not in line:
            continue
        name, values = line.strip().split(":", 1)
        if name == "lo" or name.startswith(("docker", "veth", "virbr", "br-")):
            continue
        fields = values.split()
        network[name] = (int(fields[0]), int(fields[8]))
    return time.monotonic(), sum(ticks), ticks[3] + ticks[4], network


def sample(old, new, proc=Path("/proc")):
    elapsed, total = new[0]-old[0], new[1]-old[1]
    if elapsed <= 0 or total <= 0:
        raise ValueError("invalid interval")
    cpu = 100 * (1 - (new[2]-old[2])/total)
    info = {}
    for line in (proc/"meminfo").read_text().splitlines():
        key, rest = line.split(":", 1)
        info[key] = int(rest.split()[0])*1024
    available = info.get("MemAvailable", info["MemFree"]+info.get("Cached",0)+info.get("Buffers",0))
    disk = shutil.disk_usage("/")
    shared = new[3].keys() & old[3].keys()

    def rate(i):
        if not shared:
            return None
        return round(sum(max(0,new[3][k][i]-old[3][k][i]) for k in shared)/elapsed)

    return dict(os="Linux", arch=platform.machine(), cores=os.cpu_count() or 1,
                uptime=int(float((proc/"uptime").read_text().split()[0])),
                cpu=round(min(100,max(0,cpu)),1), memory=max(0, info["MemTotal"]-available),
                memoryTotal=info["MemTotal"], disk=disk.used, diskTotal=disk.total, rx=rate(0), tx=rate(1))


def run():
    node, key = os.environ["FSWL_ID"], os.environ["FSWL_KEY"]
    control = os.environ["FSWL_CONTROL_KEY"]
    state = STATE_DIR
    marker = state/"reboot.json"
    state.mkdir(mode=0o700,exist_ok=True)
    boot_id=Path("/proc/sys/kernel/random/boot_id").read_text().strip()
    confirm_pending(node,control,marker,boot_id)
    previous = counters()
    delay = 5
    next_control = 0
    while True:
        time.sleep(delay)
        try:
            current = counters()
            payload = sample(previous, current)
            previous = current
            post("report/" + node, key, payload)
            delay = 5
            confirm_pending(node,control,marker,boot_id)
            if time.monotonic() >= next_control:
                next_control=time.monotonic()+10
                command=request("control/{}/command".format(node),control)
                if command:
                    if command.get("action")!="reboot" or not re.fullmatch(r"[0-9a-f-]{36}",command.get("id","")):
                        raise ValueError("unrecognized control message")
                    marker.write_text(json.dumps({"id":command["id"],"boot":boot_id,"created":int(time.time())}))
                    os.chmod(str(marker),0o600)
                    result=subprocess.run([SUDO,"-n",SYSTEMCTL,"reboot"],
                                          stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
                    if result.returncode != 0:
                        report_command(node,command["id"],control,"failed")
                        marker.unlink()
                        print("重启失败：需要检查 fswl-probe 的 sudo 配置")
                    else:
                        print("已接受固定的系统重启指令")
        except HTTPError as err:
            print("Report failed, HTTP", err.code)
            delay = 60 if err.code in (401,403) else 5
        except (ValueError, OSError, KeyError) as err:
            print("Report failed:", type(err).__name__)
            delay = min(60, delay*2)


def confirm_pending(node, control, marker, boot_id):
    if not marker.exists():
        return
    try:
        previous=json.loads(marker.read_text())
        rebooted=previous["boot"] != boot_id
        overdue=int(time.time())-int(previous["created"]) >= 60
        if not rebooted and not overdue:
            return
        report_command(node,previous["id"],control,"completed" if rebooted else "failed")
        marker.unlink()
    except (HTTPError,OSError,ValueError,KeyError):
        pass


def install():
    if not Path("/run/systemd/system").is_dir() or not Path("/usr/bin/python3").exists():
        sys.exit("需要 systemd 和 /usr/bin/python3")
    if not sys.stdin.isatty():
        sys.exit("请在交互式终端中运行安装程序。")
    if CONFIG.exists() and input("此机已有探针，输入 YES 替换配对：") != "YES":
        return
    for program in (VISUDO,SYSTEMCTL,SUDO,USERADD):
        if not program or not Path(program).exists():
            sys.exit("缺少系统管理程序：{}".format(program))
    sudo_rule="fswl-probe ALL=(root) NOPASSWD: {} reboot\n".format(SYSTEMCTL)
    if Path(SUDOERS).exists() and sudo_rule.strip() not in Path(SUDOERS).read_text():
        sys.exit("/etc/sudoers.d/fswl-probe 已被其他配置占用")
    previous = counters()
    time.sleep(1)
    sample(previous,counters())
    try:
        pwd.getpwnam("fswl-probe")
    except KeyError:
        nologin = next((p for p in ("/usr/sbin/nologin","/sbin/nologin","/bin/false") if Path(p).is_file()),None)
        if not nologin:
            sys.exit("缺少 nologin shell")
        subprocess.check_call([USERADD,"--system","--no-create-home","--shell",nologin,"fswl-probe"])
    HOME.mkdir(mode=0o755,exist_ok=True)
    sudoers = Path(str(SUDOERS)+".new")
    sudoers.write_text(sudo_rule)
    sudoers.chmod(0o440)
    try:
        subprocess.check_call([VISUDO,"-cf",str(sudoers)])
    except subprocess.CalledProcessError:
        if sudoers.exists():
            sudoers.unlink()
        sys.exit("sudo 规则校验失败，未替换现有探针。请检查 visudo 输出。")
    probe_user=pwd.getpwnam("fswl-probe")
    STATE_DIR.mkdir(mode=0o700,parents=True,exist_ok=True)
    STATE_DIR.chmod(0o700)
    os.chown(str(STATE_DIR),probe_user.pw_uid,probe_user.pw_gid)
    code = getpass.getpass("请粘贴面板生成的配对码（输入不显示）：").strip()
    if not re.fullmatch(r"n-[0-9a-f]{20}\.[A-Za-z0-9_-]{24}",code):
        if sudoers.exists(): sudoers.unlink()
        sys.exit("配对码格式错误")
    try:
        result = post("pair",code,{})
        if result["id"] != code.split(".")[0] or not all(re.fullmatch(r"[A-Za-z0-9_-]{43}",result[k]) for k in ("key","controlKey")):
            raise ValueError()
    except HTTPError as err:
        if sudoers.exists(): sudoers.unlink()
        sys.exit("配对失败 HTTP {}。请检查面板版本或重新生成配对码。".format(err.code))
    except (OSError, ValueError, KeyError, TypeError):
        if sudoers.exists(): sudoers.unlink()
        sys.exit("配对失败，请检查 HTTPS 网络和主面板是否已更新。")
    os.umask(0o077)
    conf = CONFIG.with_suffix(".new")
    conf.write_text("FSWL_ID={}\nFSWL_KEY={}\nFSWL_CONTROL_KEY={}\n".format(result["id"],result["key"],result["controlKey"]))
    conf.chmod(0o600)
    conf.replace(CONFIG)
    script = HOME/"fswl-agent.py"
    script.write_bytes(Path(__file__).read_bytes())
    script.chmod(0o644)
    sudoers.replace(SUDOERS)
    UNIT.write_text(SERVICE)
    UNIT.chmod(0o644)
    for cmd in (["daemon-reload"],["enable", UNIT.name],["restart",UNIT.name],["is-active",UNIT.name]):
        subprocess.check_call(["systemctl"]+cmd)
    print("探针已启动，请在面板确认首条数据。查看日志用 journalctl -u fswl-probe -n 20")


def uninstall():
    if UNIT.exists():
        subprocess.check_call(["systemctl","disable","--now",UNIT.name])
        UNIT.unlink()
        subprocess.check_call(["systemctl","daemon-reload"])
    for item in (CONFIG, HOME/"fswl-agent.py",STATE_DIR):
        if item.is_file():
            item.unlink()
        elif item.is_dir():
            shutil.rmtree(str(item))
    if SUDOERS.exists():
        SUDOERS.unlink()
    print("本机探针已卸载。请在面板移除对应节点，撤销上报权限。")


if __name__ == "__main__":
    if not sys.platform.startswith("linux"):
        sys.exit("本安装程序适用于 Linux")
    if sys.argv[1:] == ["run"]:
        run()
    elif os.geteuid() != 0:
        sys.exit("请使用管理员权限安装或卸载。")
    elif sys.argv[1:] == ["uninstall"]:
        uninstall()
    elif not sys.argv[1:]:
        install()
    else:
        sys.exit("用法 python3 fswl-agent.py [uninstall]")
