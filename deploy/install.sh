#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
site=$(cat site.domain)
if [[ -z $site || $site = *.invalid ]]; then
    echo '请在 deploy/site.local.json 配置实际 HTTPS 域名后重新打包。' >&2
    exit 1
fi
app=/opt/fswl-monitor
unit=/etc/systemd/system/fswl-monitor.service
envfile=/etc/fswl-monitor.env
nginx=/www/server/nginx/sbin/nginx
[[ -x $nginx ]] || nginx="$(command -v nginx)"
[[ $(id -u) == 0 ]] || { echo "请使用管理员部署"; exit 1; }
for tool in systemctl python3 curl install sha256sum; do command -v "$tool" >/dev/null; done
/usr/bin/java -version 2>&1 | grep -E 'version "(1[7-9]|[2-9][0-9])\.' || { echo '请先安装 Java 17+'; exit 1; }
"$nginx" -t
python3 prepare.py
conf=$(cat config.path)
entry=$(cat index.path)
echo "将更新 $conf 和 $entry"
auth=http://127.0.0.1:8080
if [[ -e $envfile ]]; then
    auth=$(sed -n 's/^MONITOR_AUTH_BASE=//p' "$envfile")
    grep -qx 'MONITOR_PREVIEW=false' "$envfile" || { echo '生产环境必须关闭预览'; exit 1; }
fi
[[ $auth =~ ^http://127\.0\.0\.1:[0-9]+$ ]]
curl --max-time 6 -fsS "$auth/api/site-content" | python3 -c 'import json,sys; assert "brandNameZh" in json.load(sys.stdin)'
code=$(curl --max-time 6 -sS -o /dev/null -w "%{http_code}" "$auth/api/auth/permissions")
[[ $code == 401 || $code == 403 ]] || { echo "7dg 权限接口异常 $code"; exit 1; }
if [[ ! -e $unit ]] && curl -s --max-time 2 http://127.0.0.1:8796/ -o /dev/null; then echo '端口 8796 已被使用'; exit 1; fi
backup=/var/backups/fswl-monitor/$(date +%Y%m%d-%H%M%S)-$$
install -d -m 700 "$backup"
cp -p "$conf" "$backup/site.conf"
cp -p "$entry" "$backup/index.html"
cp config.path index.path rollback.sh "$backup/"
if [[ -f $unit ]]; then cp -p "$unit" "$backup/old.service"; fi
if [[ -f $app/fswl-monitor.jar ]]; then cp -p "$app/fswl-monitor.jar" "$backup/old.jar"; fi
if systemctl is-active --quiet fswl-monitor; then touch "$backup/running"; fi
if systemctl is-enabled --quiet fswl-monitor 2>/dev/null; then touch "$backup/enabled"; fi
echo "备份位于 $backup"
restore() {
    trap - ERR INT TERM HUP
    echo '发布失败，恢复上一个版本'
    bash "$backup/rollback.sh"
    exit 1
}
trap restore ERR INT TERM HUP
if ! id fswl-monitor >/dev/null 2>&1; then useradd --system --user-group --home-dir /var/lib/fswl-monitor --shell /sbin/nologin fswl-monitor; fi
install -d -m 755 "$app"
install -d -o fswl-monitor -g fswl-monitor -m 700 /var/lib/fswl-monitor
if [[ ! -e $envfile ]]; then install -m 600 monitor.env "$envfile"; fi
install -m 644 fswl-monitor.jar "$app/next.jar"
mv "$app/next.jar" "$app/fswl-monitor.jar"
install -m 644 fswl-monitor.service "$unit"
systemctl daemon-reload
systemctl enable fswl-monitor
touch "$backup/started-at"
systemctl restart fswl-monitor
for i in {1..30}; do
    if curl -sf --max-time 2 http://127.0.0.1:8796/monitor/ -o /dev/null &&
        find /var/lib/fswl-monitor -name "*.jsonl" -newer "$backup/started-at" -size +0c | grep -q .; then break; fi
    sleep 1
done
systemctl is-active --quiet fswl-monitor
find /var/lib/fswl-monitor -name "*.jsonl" -newer "$backup/started-at" -size +0c | grep -q .
curl -fsS --max-time 5 http://127.0.0.1:8796/monitor/ | grep -q '/monitor/assets/'
[[ $(curl -sS --max-time 5 -o /dev/null -w "%{http_code}" http://127.0.0.1:8796/monitor/api/status) == 401 ]]
cmp "$backup/site.conf" "$conf"
cmp "$backup/index.html" "$entry"
touch "$backup/config-changed"
cat new.conf > "$conf"
"$nginx" -t
"$nginx" -s reload
sleep 2
check=(curl --max-time 8 --resolve "$site:443:127.0.0.1" --noproxy '*' -sS)
"${check[@]}" -f "https://$site/monitor/" | grep -q '/monitor/assets/'
"${check[@]}" -f "https://$site/monitor/7dg-status.js" | grep -q 'fswl-status'
for file in fswl-agent.py fswl-agent.ps1; do
    "${check[@]}" -f "https://$site/monitor/$file" -o "$file"
    grep -Fq "https://$site/monitor/api/" "$file"
done
[[ $("${check[@]}" -o /dev/null -w "%{http_code}" "https://$site/monitor/api/summary") == 401 ]]
cmp "$backup/index.html" "$entry"
cp -p "$entry" "$entry.fswl-$$"
cat new.html > "$entry.fswl-$$"
touch "$backup/index-changed"
mv "$entry.fswl-$$" "$entry"
"${check[@]}" -f "https://$site/" | grep -q '/monitor/7dg-status.js'
trap - ERR INT TERM HUP
echo "已发布 https://$site/monitor/ ，请使用 7dg 管理员账号查看。"
echo "如需回滚，在香港机执行 bash $backup/rollback.sh"
