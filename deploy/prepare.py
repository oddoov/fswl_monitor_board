"""Stage minimal changes to the existing TLS vhost and the live 7DG shell."""
import re
from pathlib import Path

from site_config import DEFAULT_DOMAIN, checked_domain
TAG = '<script defer src="/monitor/7dg-status.js"></script>'
START = '    # FUTSU monitor begin'
END = '    # FUTSU monitor end'


def prepare(config, snippet, domain=DEFAULT_DOMAIN):
    checked_domain(domain)
    # Locate the TLS server by directives, independent of brace indentation.
    starts = list(re.finditer(r'(?m)^[ \t]*server\s*\{', config))
    matches = []
    for i, start in enumerate(starts):
        block = config[start.end():starts[i+1].start() if i+1 < len(starts) else len(config)]
        names = re.findall(r'(?m)^\s*server_name\s+([^;]+);', block)
        if not any(domain in n.split() for n in names):
            continue
        if not re.search(r'(?m)^\s*listen\s+(?:[^;\s]+:)?443(?:\s|;)', block):
            continue
        roots = re.findall(r'(?m)^[ \t]*root\s+([^;\n]+);', block)
        if not roots:
            continue
        root = Path(roots[0].strip(' "\''))
        if not root.is_absolute() or '$' in str(root):
            continue
        matches.append((start.end(), block, root))
    if len(matches) != 1:
        raise ValueError('未找到唯一的 7dg HTTPS 站点和静态目录')
    offset, block, root = matches[0]
    if START in block:
        if block.count(START) != 1 or block.count(END) != 1:
            raise ValueError('监控配置标记不完整')
        config = config.replace(block, block[:block.index(START)] + snippet.strip('\n') + block[block.index(END)+len(END):], 1)
    elif re.search(r'(?m)^\s*location[^\n{]*/monitor\b', block):
        raise ValueError('/monitor/ 已被占用')
    else:
        config = config[:offset] + '\n' + snippet.rstrip() + '\n' + config[offset:]
    return config, root


def main():
    domain = checked_domain(Path("site.domain").read_text(encoding="ascii").strip())
    if domain.endswith('.invalid'):
        raise SystemExit('请使用真实域名构建安装包。')
    candidates = set()
    for folder in ['/www/server/panel/vhost/nginx', '/etc/nginx/sites-enabled', '/etc/nginx/conf.d']:
        for path in Path(folder).glob('*'):
            if not path.is_file() or (folder.endswith('nginx') or folder.endswith('conf.d')) and path.suffix != '.conf':
                continue
            content = path.read_text(errors='replace')
            names = re.findall(r'(?m)^\s*server_name\s+([^;]+);', content)
            if any(domain in line.split() for line in names) and re.search(r'(?m)^\s*listen\s+(?:[^;\s]+:)?443(?:\s|;)', content):
                candidates.add(path.resolve())
    if len(candidates) != 1:
        raise SystemExit('无法唯一定位 7dg 的 HTTPS 配置，未修改站点。')
    conf = candidates.pop()
    new_config, root = prepare(conf.read_text(),Path('nginx.inc').read_text(),domain)
    entry = (root/'index.html').resolve()
    html = entry.read_text()
    if 'id="root"' not in html or '</body>' not in html or '/assets/' not in html:
        raise SystemExit('线上页面不是预期的 7dg 前端，未修改站点。')
    if '/monitor/7dg-status.js' not in html:
        html = html.replace('</body>', '  '+TAG+'\n  </body>', 1)
    Path('new.conf').write_text(new_config)
    Path('new.html').write_text(html)
    Path('config.path').write_text(str(conf))
    Path('index.path').write_text(str(entry))


if __name__ == '__main__':
    main()
