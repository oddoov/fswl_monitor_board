#!/bin/bash
# SSH stdin carries the archive. All arguments are passed separately to bash -c.
set -euo pipefail
kind=$1 digest=$2 web=$3 jar=$4 unit=$5 health=$6 domain=${7:-}
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
cd "$work"
cat > bundle.tgz
echo "$digest  bundle.tgz" | sha256sum -c -
echo '传输校验通过'
mkdir unpack
tar -xzf bundle.tgz -C unpack
cd unpack
if [[ "$kind" = monitor || "$kind" = custom ]]; then
    if [[ "$kind" = monitor && "$(cat site.domain)" != "$domain" ]]; then
        echo '安装包与发布台配置的域名不一致，请检查配置并重新构建。'
        exit 1
    fi
    bash install.sh
    exit 0
fi
if [[ -n "$web" ]]; then
    [[ -d "$web" && ! -L "$web" && -s web/index.html ]] || { echo '请核对服务器静态目录。'; exit 1; }
    # A link in the live tree could redirect a write outside the site.
    [[ -z $(find "$web" -type l -print -quit) ]] || { echo '站点目录存在符号链接，已停止。'; exit 1; }
fi
if [[ -n "$jar" ]]; then
    [[ -f "$jar" && ! -L "$jar" && -s app.jar ]] || { echo '请核对现有 JAR 路径。'; exit 1; }
    systemctl is-active --quiet "$unit" || { echo "服务 $unit 未运行，请先检查。"; exit 1; }
    systemctl show -p ExecStart "$unit" | grep -F -- "$jar" >/dev/null || { echo '服务启动路径与 JAR 不匹配。'; exit 1; }
fi
verify_site() {
    [[ $domain =~ ^[a-z0-9.-]+$ && $domain != *.invalid ]] || { echo '请检查站点域名。'; return 1; }
    curl --max-time 10 --resolve "$domain:443:127.0.0.1" --noproxy '*' -fsS "https://$domain/" -o served.html
    cmp -s served.html "$web/index.html" || { echo '配置目录与在线首页不一致。'; return 1; }
}
if [[ "$kind" = grades ]]; then verify_site; fi
backup=$(mktemp -d "$HOME/futsu-backup-$(date +%Y%m%d-%H%M%S)-XXXXXX")
echo "备份位置 $backup"
declare -a changed
count=0
restarted=0
restore() {
    trap - ERR HUP INT TERM
    set +e
    echo '发布异常，尝试恢复原文件。'
    failed=0
    for ((i=count-1;i>=0;i--)); do
        target=${changed[i]}
        if [[ -f "$backup/$i" ]]; then
            cp -p "$backup/$i" "$target.recover-$$" && mv -f "$target.recover-$$" "$target" || failed=1
        else
            rm -f -- "$target" || failed=1
        fi
    done
    if [[ $restarted = 1 ]]; then systemctl restart "$unit" || failed=1; fi
    if [[ $failed = 1 ]]; then echo '恢复不完整，请立即检查备份。'; else echo '已恢复文件，请核对服务及数据库状态。'; fi
    exit 1
}
trap restore ERR HUP INT TERM
replace_file() {
    local src=$1 target=$2
    mkdir -p "$(dirname "$target")"
    if [[ -e "$target" ]]; then
        [[ -f "$target" && ! -L "$target" ]] || return 1
        cp -p "$target" "$backup/$count"
    fi
    printf '%s\t%s\n' "$count" "$target" >> "$backup/paths.txt"
    changed[count]=$target
    count=$((count+1))
    local tmp
    tmp=$(mktemp "$target.next-XXXXXX")
    cp "$src" "$tmp"
    if [[ -f "$target" ]]; then
        chmod --reference="$target" "$tmp"
        chown --reference="$target" "$tmp"
    else
        chmod 644 "$tmp"
    fi
    mv -f "$tmp" "$target"
}
# ERR must also cover commands inside replace_file.
set -E
if [[ -n "$web" ]]; then
    find web -type f ! -path web/index.html -print0 > paths
    while IFS= read -r -d '' f; do replace_file "$f" "$web/${f#web/}"; done < paths
fi
if [[ -n "$jar" ]]; then
    replace_file app.jar "$jar"
    echo "正在重启 $unit"
    restarted=1
    systemctl restart "$unit"
    if [[ -n "$health" ]]; then
        for ((i=0;i<40;i++)); do
            if curl -fs --max-time 3 "$health" -o /dev/null; then break; fi
            sleep 1
        done
        curl -fsS --max-time 5 "$health" -o /dev/null
    else
        sleep 3
    fi
    systemctl is-active --quiet "$unit"
fi
if [[ -n "$web" ]]; then replace_file web/index.html "$web/index.html"; fi
if [[ "$kind" = grades ]]; then verify_site; fi
trap - ERR HUP INT TERM
echo '安装与检查完成'
