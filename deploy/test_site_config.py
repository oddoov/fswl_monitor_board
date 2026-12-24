import json
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
from unittest import TestCase
from unittest.mock import patch

from site_config import DEFAULT_DOMAIN, checked_domain, pinned_host, settings
from prepare import prepare
from test_prepare import original, snippet


class SiteConfigTest(TestCase):
    def test_preview_is_isolated(self):
        with TemporaryDirectory() as tmp:
            folder = Path(tmp)
            public = settings(folder)
            self.assertEqual(public['domain'], 'monitor.example.invalid')
            with self.assertRaises(ValueError):
                pinned_host(public, folder)
            path = folder / 'site.local.json'
            path.write_text(json.dumps({'domain': 'panel.example.org'}))
            self.assertEqual(settings(folder)['domain'], 'panel.example.org')
            path.write_text(json.dumps({'domain': 'panel.example.org', 'password': 'example'}))
            with self.assertRaises(ValueError):
                settings(folder)

    def test_domain_inputs(self):
        for domain in ['', None, 'host', 'https://host.example', 'foo .example', 'panel.example:8888',
                       '-opt.test', 'foo..test', 'a'*64+'.net', 'a.test/x', 'a.test\n', '127.0.0.1']:
            with self.subTest(domain=domain), self.assertRaises(ValueError):
                checked_domain(domain)
        self.assertEqual(checked_domain('7dg.site-01.example'), '7dg.site-01.example')

    def test_pinned_host_needs_matching_fingerprint_and_hostname(self):
        with TemporaryDirectory() as tmp:
            folder = Path(tmp)
            path = folder / 'hk.known_hosts'
            config = dict(sshHost='192.0.2.5', sshFingerprint='SHA256:'+'a'*43)
            path.write_text('192.0.2.5 ssh-ed25519 fixture\n')
            with patch.object(subprocess, 'check_output', return_value=('256 '+config['sshFingerprint']+' target').encode()):
                self.assertEqual(pinned_host(config,folder), ('192.0.2.5','ssh-ed25519 fixture'))
                with self.assertRaises(ValueError):
                    pinned_host(dict(config,sshFingerprint='SHA256:'+'b'*43),folder)
                with self.assertRaises(ValueError):
                    pinned_host(dict(config,sshHost='192.0.2.6'),folder)
                path.write_text(path.read_text()*2)
                with self.assertRaises(ValueError):
                    pinned_host(config,folder)

    def test_nginx_only_changes_exact_domain(self):
        other = original.replace(DEFAULT_DOMAIN, 'sub.panel.example.org')
        target = original.replace(DEFAULT_DOMAIN, 'panel.example.org')
        updated, _ = prepare(other + target, snippet, 'panel.example.org')
        self.assertTrue(updated.startswith(other))
        self.assertEqual(updated.count('FUTSU monitor begin'), 1)
        with self.assertRaises(ValueError):
            prepare(other, snippet, 'panel.example.org')
