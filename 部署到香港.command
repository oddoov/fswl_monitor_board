#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
trap 'echo "部署未完成。请检查上方错误信息。"; read -r -p "按回车关闭" || true' ERR
bundle=release/fswl-monitor-hk.tar.gz
shasum -a 256 -c release/SHA256SUMS
host="$PWD/deploy/hk.known_hosts"
target=$(python3 -B deploy/site_config.py ssh)
read -r address fingerprint <<< "$target"
domain=$(python3 -B deploy/site_config.py domain)
if [[ $domain = *.invalid || $(tar -xOzf "$bundle" site.domain) != "$domain" ]]; then
    echo '安装包与站点配置不匹配，请核对 deploy/site.local.json 并重新构建。'
    exit 1
fi
digest=$(shasum -a 256 "$bundle" | awk '{print $1}')
echo "目标服务器 $address 的 ED25519 指纹须与云厂商控制台一致。"
echo "请在云厂商控制台执行 ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub"
echo "预期指纹 $fingerprint"
read -r -p "确认指纹一致后输入 yes 继续，其他输入取消： " confirmed
if [[ $confirmed != yes ]]; then echo "已取消，未连接服务器。"; exit 0; fi
echo "正在连接目标主机 ${address}，密码由 SSH 在终端直接读取。"
if ssh -F /dev/null -T -o ConnectTimeout=20 -o ServerAliveInterval=15 -o ServerAliveCountMax=4 \
    -o NumberOfPasswordPrompts=1 -o ForwardAgent=no -o StrictHostKeyChecking=yes -o HostKeyAlgorithms=ssh-ed25519 \
    -o UserKnownHostsFile="$host" -o GlobalKnownHostsFile=/dev/null -o UpdateHostKeys=no \
    "root@$address" "set -eu
    echo 'SSH 登录成功，正在上传部署包。'
    work=\$(mktemp -d)
    trap 'rm -rf -- \"\$work\"' EXIT
    cd \"\$work\"
    cat > board.tar.gz
    echo '$digest  board.tar.gz' | sha256sum -c -
    tar -xzf board.tar.gz
    echo '上传校验通过，开始安装。'
    bash install.sh" < "$bundle"; then
    echo "安装完成。"
else
    status=$?
    if [[ $status == 255 ]]; then
        echo "SSH 连接未完成。若没有显示登录成功，远端安装未开始。"
        echo "若出现 Permission denied，请停止重复输入密码。可用宝塔文件管理上传 release/fswl-monitor.pyz 到 /root/，在有管理员权限的服务器终端运行 python3 /root/fswl-monitor.pyz。"
        echo "若已开始安装后断线，请先确认 fswl-monitor 服务状态再决定是否重试。"
    else
        echo "部署未完成，请检查上面的安装日志。"
    fi
    read -r -p "按回车关闭" || true
    exit "$status"
fi
read -r -p "按回车关闭" || true
