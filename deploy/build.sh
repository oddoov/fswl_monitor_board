#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -x /usr/libexec/java_home ]]; then
    export JAVA_HOME=$(/usr/libexec/java_home -v 17)
    export PATH="$JAVA_HOME/bin:$PATH"
fi
(
    cd frontend
    if [[ ! -x node_modules/.bin/vite ]]; then npm ci; fi
    npm run build
)
(cd backend && mvn -q clean package)
if [[ ! -e deploy/monitor.env ]]; then
    install -m 600 deploy/monitor.env.example deploy/monitor.env
fi
mkdir -p release
if ! grep -qx 'MONITOR_PREVIEW=false' deploy/monitor.env || ! grep -qx 'MONITOR_AGENTS=' deploy/monitor.env; then
    echo '请关闭预览并清空本地 MONITOR_AGENTS。节点密钥应只保存在服务器。' >&2
    exit 1
fi
cp frontend/dist/fswl-agent.py frontend/dist/fswl-agent.ps1 release/
export COPYFILE_DISABLE=1
tar -czf release/fswl-monitor-hk.tar.gz -C "$PWD/backend/target" fswl-monitor.jar \
  -C "$PWD/frontend/dist" site.domain \
  -C "$PWD/deploy" install.sh prepare.py site_config.py fswl-monitor.service nginx.inc rollback.sh monitor.env
shasum -a 256 release/fswl-monitor-hk.tar.gz > release/SHA256SUMS
python3 deploy/baota.py
python3 release/fswl-monitor.pyz --check
