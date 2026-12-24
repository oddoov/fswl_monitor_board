import importlib.util
import json
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import TestCase
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("probe", Path(__file__).resolve().parents[1]/"agent/fswl-agent.py")
probe = importlib.util.module_from_spec(spec)
spec.loader.exec_module(probe)


class ProbeTest(TestCase):
    def test_linux_samples(self):
        with TemporaryDirectory() as d:
            proc = Path(d)
            (proc/"net").mkdir()
            (proc/"stat").write_text("cpu 20 0 0 80 0 0 0 0 0 0")
            (proc/"meminfo").write_text("MemTotal: 1000 kB\nMemFree: 100 kB\nMemAvailable: 250 kB\n")
            (proc/"uptime").write_text("86400.75 0")
            (proc/"net/dev").write_text("eth0: 100 0 0 0 0 0 0 0 10\nlo: 100 0 0 0 0 0 0 0 10")
            with patch.object(probe.time, "monotonic", side_effect=[5.0,10.0]):
                old = probe.counters(proc)
                (proc/"net/dev").write_text("eth0: 350 0 0 0 0 0 0 0 110\nlo: 9000 0 0 0 0 0 0 0 9999")
                (proc/"stat").write_text("cpu 55 0 0 145 0 0 0 0")
                new = probe.counters(proc)
            m = probe.sample(old,new,proc)
            self.assertEqual([m[k] for k in ("cpu","rx","tx","memory","uptime")],[35.0,50,20,750*1024,86400])
            self.assertEqual(m["os"],"Linux")
            self.assertIsNone(probe.NoRedirect().redirect_request(None))

    def test_reboot_confirmation_requires_a_new_boot(self):
        with TemporaryDirectory() as d:
            marker=Path(d)/"reboot.json"
            marker.write_text(json.dumps({"id":"one","boot":"boot-a","created":1000}))
            with patch.object(probe.time,"time",return_value=1050), patch.object(probe,"report_command") as report:
                probe.confirm_pending("node","secret",marker,"boot-a")
                report.assert_not_called()
                self.assertTrue(marker.exists())
            with patch.object(probe.time,"time",return_value=1050), patch.object(probe,"report_command") as report:
                probe.confirm_pending("node","secret",marker,"boot-b")
                report.assert_called_once_with("node","one","secret","completed")
                self.assertFalse(marker.exists())
            marker.write_text(json.dumps({"id":"two","boot":"boot-b","created":1000}))
            with patch.object(probe.time,"time",return_value=1060), patch.object(probe,"report_command") as report:
                probe.confirm_pending("node","secret",marker,"boot-b")
                report.assert_called_once_with("node","two","secret","failed")
                self.assertFalse(marker.exists())
