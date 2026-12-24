#!/bin/bash
# Invoked in the selected project. Only staged build products are uploaded.
set -euo pipefail
kind=$1 out=$2 command=$3 web=$4 jar=$5
export COPYFILE_DISABLE=1
if [[ "$kind" = monitor || "$kind" = grades ]]; then
    export JAVA_HOME
    JAVA_HOME=$(/usr/libexec/java_home -v 17)
    export PATH="$JAVA_HOME/bin:$PATH"
fi
case "$kind" in
    monitor)
        bash deploy/build.sh
        shasum -a 256 -c release/SHA256SUMS
        cp release/fswl-monitor-hk.tar.gz "$out/bundle.tgz"
        exit 0 ;;
    grades)
        (cd frontend && { [[ -x node_modules/.bin/vite ]] || npm ci; } && npm run build)
        (cd backend && mvn -q clean package)
        grep -q '/monitor/7dg-status.js' "$web/index.html" || { echo '缺少监控入口，已停止。'; exit 1; } ;;
    web|java|custom)
        /bin/bash -eo pipefail -c "$command" ;;
    *) exit 2 ;;
esac
stage="$out/stage"
mkdir "$stage"
if [[ "$kind" = web || "$kind" = grades || "$kind" = custom ]]; then
    [[ -d "$web" && ! -L "$web" ]] || { echo "构建产物目录不存在或为符号链接 $web"; exit 1; }
    if [[ -n $(find "$web" \( ! -type d ! -type f -o -name '.env*' -o -name '.git' -o -name '*.pem' -o -name '*.key' -o -name 'node_modules' \) -print -quit) ]]; then
        echo '目录中含链接、特殊文件、依赖或敏感配置，请只选择干净的构建输出目录。'
        exit 1
    fi
    dest="$stage/web"
    if [[ "$kind" = custom ]]; then
        [[ -s "$web/install.sh" ]] || { echo '自定义产物目录缺少 install.sh'; exit 1; }
        dest="$stage"
    else
        [[ -s "$web/index.html" ]] || { echo '静态产物目录缺少 index.html'; exit 1; }
    fi
    mkdir -p "$dest"
    cp -R "$web/." "$dest/"
fi
if [[ "$kind" = java || "$kind" = grades ]]; then
    [[ -s "$jar" && -f "$jar" && ! -L "$jar" ]] || { echo "未找到 JAR $jar"; exit 1; }
    cp "$jar" "$stage/app.jar"
fi
tar --exclude=.DS_Store -czf "$out/bundle.tgz" -C "$stage" .
