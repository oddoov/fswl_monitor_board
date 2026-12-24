"""Run against the integration test server with synthetic /proc values."""
import os
import sys
from pathlib import Path
from tempfile import TemporaryDirectory
from test_agent import probe

probe.BASE = "http://127.0.0.1:{}/monitor/api/".format(int(sys.argv[1]))
with TemporaryDirectory() as d:
    directory = Path(d)
    (directory/"meminfo").write_text("MemTotal: 4194304 kB\nMemFree: 65536 kB\nMemAvailable: 2097152 kB\n")
    (directory/"uptime").write_text("123456 0")
    data = probe.sample((0, 0, 0, {"eth0": (0, 0)}), (5, 100, 65, {"eth0": (4450, 1330)}), directory)
    registration = probe.post("pair", os.environ["FSWL_TEST_CODE"], {})
    probe.post("report/" + registration["id"], registration["key"], data)
