#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
nginx=/www/server/nginx/sbin/nginx
[[ -x $nginx ]] || nginx="$(command -v nginx)"
if [[ -f index-changed ]]; then cp -p index.html "$(cat index.path)"; fi
if [[ -f config-changed ]]; then
    cp -p site.conf "$(cat config.path)"
    "$nginx" -t
    "$nginx" -s reload
fi
systemctl disable --now fswl-monitor 2>/dev/null || true
if [[ -f old.jar ]]; then cp -p old.jar /opt/fswl-monitor/fswl-monitor.jar; fi
if [[ -f old.service ]]; then
    cp -p old.service /etc/systemd/system/fswl-monitor.service
elif [[ -f /etc/systemd/system/fswl-monitor.service ]]; then
    mv /etc/systemd/system/fswl-monitor.service unused.service
fi
systemctl daemon-reload
if [[ -f enabled ]]; then systemctl enable fswl-monitor; fi
if [[ -f running ]]; then systemctl start fswl-monitor; fi
echo '站点已恢复。监控历史与配置保留在服务器。'
