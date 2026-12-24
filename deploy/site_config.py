"""Read machine-local build settings. Only the DNS name belongs in server bundles."""
import json
from pathlib import Path
import plistlib
import re
import subprocess
import sys

HERE = Path(__file__).resolve().parent
DEFAULT_DOMAIN = 'monitor.example.invalid'
LABEL = r'[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?'


def checked_domain(value):
    if (not isinstance(value, str) or len(value) > 253 or
            not re.fullmatch(r'(?:' + LABEL + r'\.)+[a-z]{2,63}', value)):
        raise ValueError('请填写小写域名，不含协议、端口或路径。')
    return value


def settings(folder=HERE):
    path = folder / 'site.local.json'
    config = json.loads(path.read_text(encoding='utf-8')) if path.exists() else {'domain': DEFAULT_DOMAIN}
    fields = {'domain', 'sshHost', 'sshFingerprint', 'gradesRoot'}
    if not isinstance(config, dict) or set(config) - fields or any(not isinstance(v, str) for v in config.values()):
        raise ValueError('请按 deploy/site.example.json 检查本机配置。')
    checked_domain(config.get('domain'))
    return config


def pinned_host(config, folder=HERE):
    host = config.get('sshHost', '')
    fingerprint = config.get('sshFingerprint', '')
    if (not host or len(host) > 253 or not all(re.fullmatch(LABEL, s) for s in host.split('.'))
            or not re.fullmatch(r'SHA256:[a-zA-Z0-9+/]{43}', fingerprint)):
        raise ValueError('请在 deploy/site.local.json 填写 SSH 主机与已从可信控制台核对的 ED25519 指纹。')
    path = folder / 'hk.known_hosts'
    lines = path.read_text(encoding='ascii').splitlines()
    fields = lines[0].split() if len(lines) == 1 else []
    if len(fields) != 3 or fields[:2] != [host, 'ssh-ed25519']:
        raise ValueError('deploy/hk.known_hosts 应只包含目标主机的一行 ED25519 公钥。')
    actual = subprocess.check_output(['ssh-keygen', '-E', 'sha256', '-lf', str(path)]).decode().split()
    if len(actual) < 2 or actual[1] != fingerprint:
        raise ValueError('SSH 主机公钥与预期指纹不符。')
    return host, ' '.join(fields[1:])


def configure_publisher(config, path):
    with path.open('rb') as f:
        plist = plistlib.load(f)
    plist['MonitorDomain'] = config['domain']
    plist['GradesRoot'] = config.get('gradesRoot') or '/www/wwwroot/' + config['domain'] + '/dist'
    if config.get('sshHost') or config.get('sshFingerprint'):
        plist['InitialHost'], plist['InitialHostKey'] = pinned_host(config)
    with path.open('wb') as f:
        plistlib.dump(plist, f)


def main(args):
    config = settings()
    if args == ['domain']:
        print(config['domain'])
    elif args == ['ssh']:
        host, _ = pinned_host(config)
        print(host, config['sshFingerprint'])
    elif len(args) == 2 and args[0] == 'publisher':
        configure_publisher(config, Path(args[1]))
    else:
        raise SystemExit('用法 python3 deploy/site_config.py domain | ssh | publisher Info.plist')


if __name__ == '__main__':
    try:
        main(sys.argv[1:])
    except (OSError, ValueError, subprocess.CalledProcessError) as exc:
        sys.exit('部署配置检查失败，' + str(exc))
