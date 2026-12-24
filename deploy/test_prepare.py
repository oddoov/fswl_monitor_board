import unittest
from pathlib import Path
from prepare import prepare
snippet = Path(__file__).with_name('nginx.inc').read_text()
original = """server {
  listen 80;
  server_name monitor.example.invalid;
  return 301 https://$host$request_uri;
}
server
{
    listen 443 ssl;
    server_name monitor.example.invalid;
    root /srv/web/grades/dist;
    location /api/ {
        proxy_pass http://127.0.0.1:8080;
    }
    location / { try_files $uri $uri/ /index.html; }
}
"""
class ConfigTest(unittest.TestCase):
    def test_repeat(self):
        updated, root = prepare(original,snippet)
        self.assertEqual(root,Path('/srv/web/grades/dist'))
        self.assertEqual(prepare(updated,snippet)[0],updated)
        self.assertEqual(updated.replace('\n'+snippet,''), original)
        self.assertIn('^~ /monitor/',updated)
    def test_conflicts(self):
        for content in (original.replace('/api/','/monitor/'),original.replace('443','80'),original*2):
            with self.assertRaises(ValueError):
                prepare(content,snippet)
