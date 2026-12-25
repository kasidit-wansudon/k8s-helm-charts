#!/usr/bin/env python3
"""Runs the configuration that charts/php-fpm renders in a real nginx and a real
PHP-FPM on this machine, without a cluster and without containers.

Needs helm, nginx and PHP-FPM 8.0 or newer (PHP_FPM=/path/to/php-fpm).
Uses four ports from BASE_PORT (18080) on.
"""
import concurrent.futures as futures
import json
import os
import re
import signal
import socket
import subprocess
import tempfile
import time
import unittest
import urllib.error
import urllib.request
from pathlib import Path

CHART = Path(__file__).resolve().parent.parent / "charts" / "php-fpm"
HELM = os.environ.get("HELM", "helm")
PHP_FPM = os.environ.get("PHP_FPM", "php-fpm")
BASE = int(os.environ.get("BASE_PORT", "18080"))
SITE, PROBES, FPM, STATUS = range(BASE, BASE + 4)

INDEX = """<?php
if (isset($_POST['text'])) { echo strlen($_POST['text']); exit; }
if (isset($_GET['sleep'])) { echo 'begin '; sleep((int) $_GET['sleep']); echo 'end'; exit; }
echo $_SERVER['SCRIPT_NAME'], ' ', $_SERVER['REQUEST_URI'], ' ', json_encode($_GET);
"""

# What the official images bring along; the file of the chart must win.
IMAGE_POOL = """[www]
listen = 9000
pm = dynamic
pm.max_children = 5
pm.start_servers = 2
pm.min_spare_servers = 1
pm.max_spare_servers = 3
"""


def template(name, **values):
    args = [HELM, "template", "t", str(CHART), "--show-only", f"templates/{name}.yaml",
            "--set-string", "image.repository=app,image.tag=1"]
    for key, value in values.items():
        args += ["--set", f"{key.replace('__', '.')}={value}"]
    return subprocess.run(args, check=True, capture_output=True, text=True).stdout


def render(**values):
    text = template("configmap", **values)
    files = {}
    for name, body in re.findall(r"^  ([\w.]+): \|\n((?:    .*\n|\s*\n)+)", text, re.M):
        files[name] = re.sub(r"^    ", "", body, flags=re.M)
    return files


def get(path, port=SITE, timeout=20, body=None):
    try:
        with urllib.request.urlopen(f"http://127.0.0.1:{port}{path}", body, timeout=timeout) as r:
            return r.status, r.read().decode()
    except urllib.error.HTTPError as e:
        with e:
            return e.code, e.read().decode()


class Pod:
    """nginx and PHP-FPM with the rendered files, moved to free ports and a temporary directory."""

    def __init__(self, **values):
        self.tmp = tempfile.TemporaryDirectory(prefix="php-runtime-")
        root = Path(self.tmp.name)
        self.public = root / "public"
        (self.public / ".well-known").mkdir(parents=True)
        (self.public / "docs").mkdir()
        for name, text in {"index.php": INDEX, "app.css": "body{}", ".env": "SECRET=1",
                           "photo.jpg": "<?php echo 'executed';", ".well-known/security.txt": "contact",
                           "docs/index.html": "docs"}.items():
            (self.public / name).write_text(text)

        conf = subprocess.run(["nginx", "-V"], capture_output=True, text=True).stderr
        etc = Path(re.search(r"--conf-path=(\S+)", conf)[1]).parent
        moves = [("/etc/nginx/conf.d/", f"{root}/conf.d/"), ("/etc/nginx/", f"{etc}/"),
                 ("/var/www/html/public", str(self.public)), (" /tmp/", f" {root}/"),
                 ("/dev/stdout", f"{root}/access.log"), ("/dev/stderr", f"{root}/error.log"),
                 ("listen 8080", f"listen 127.0.0.1:{SITE}"), ("listen 8081", f"listen 127.0.0.1:{PROBES}"),
                 ("127.0.0.1:9000", f"127.0.0.1:{FPM}"), ("127.0.0.1:9001", f"127.0.0.1:{STATUS}")]
        (root / "conf.d").mkdir()
        (root / "fpm.d").mkdir()
        targets = {"nginx.conf": "nginx.conf", "site.conf": "conf.d/default.conf",
                   "probes.conf": "conf.d/probes.conf", "fpm.conf": "fpm.d/zzz-chart.conf"}
        for name, text in render(**values).items():
            for old, new in moves:
                text = text.replace(old, new)
            (root / targets[name]).write_text(text)
        (root / "fpm.d" / "www.conf").write_text(IMAGE_POOL)
        (root / "fpm.conf").write_text(f"[global]\nerror_log = {root}/fpm.log\ninclude = {root}/fpm.d/*.conf\n")

        self.fpm = subprocess.Popen([PHP_FPM, "-n", "-F", "-y", root / "fpm.conf"], stderr=subprocess.DEVNULL)
        self.nginx = subprocess.Popen(["nginx", "-g", "daemon off;", "-c", root / "nginx.conf"], stderr=subprocess.DEVNULL)
        for port in (SITE, PROBES, FPM, STATUS):
            self.wait_for(port)

    def wait_for(self, port):
        for _ in range(100):
            if self.fpm.poll() is not None or self.nginx.poll() is not None:
                break
            with socket.socket() as s:
                if s.connect_ex(("127.0.0.1", port)) == 0:
                    return
            time.sleep(0.05)
        logs = "".join(p.read_text() for p in Path(self.tmp.name).glob("*.log"))
        self.close()
        raise RuntimeError(f"nothing listens on port {port}\n{logs}")

    def stop(self):
        """What the kubelet does after the delay: SIGQUIT to nginx, and to PHP-FPM when its hook has ended."""
        hook = json.loads(re.search(r"preStop:\s+exec:\s+command: (\[.*\])", template("deployment"))[1])
        hook[-1] = hook[-1].replace("/run/nginx/", f"{self.tmp.name}/")
        waiting = subprocess.Popen(hook)
        self.nginx.send_signal(signal.SIGQUIT)
        waiting.wait(timeout=20)
        self.fpm.send_signal(signal.SIGQUIT)

    def close(self):
        for process in (self.nginx, self.fpm):
            if process.poll() is None:
                process.terminate()
            process.wait(timeout=20)
        self.tmp.cleanup()


class PodTest(unittest.TestCase):
    def pod(self, **values):
        pod = Pod(**values)
        self.addCleanup(pod.close)
        return pod

    def test_requests(self):
        self.pod()
        for path, expected in {
            "/": (200, "/index.php / []"),
            "/orders/42?page=2": (200, '/index.php /orders/42?page=2 {"page":"2"}'),
            "/app.css": (200, "body{}"),
            "/docs/": (200, "docs"),
            "/.well-known/security.txt": (200, "contact"),
        }.items():
            with self.subTest(path):
                self.assertEqual(get(path), expected)
        for path in ("/.env", "/.git/config", "/photo.jpg/x.php", "/missing.php"):
            with self.subTest(path):
                self.assertEqual(get(path)[0], 404)
        # The addresses of the probes mean nothing on the public port.
        for path in ("/fpm-status", "/fpm-ping", "/livez"):
            with self.subTest(path):
                self.assertEqual(get(path), (200, f"/index.php {path} []"))

    def test_body_size_is_one_limit(self):
        self.pod(nginx__maxBodySize="9m")
        self.assertEqual(get("/", body=b"text=" + b"x" * 9_000_000), (200, "9000000"))
        # nginx answers without reading the rest, so the client may see a broken pipe instead.
        try:
            self.assertEqual(get("/", body=b"text=" + b"x" * 10_000_000)[0], 413)
        except (urllib.error.URLError, ConnectionError):
            pass

    def test_probe_port_does_not_show_requests(self):
        self.pod()
        self.assertNotIn("request URI", get("/livez?full", PROBES)[1])

    def test_new_configuration_means_new_pods(self):
        before, same, after = (re.search(r"checksum/config: (\w+)", template("deployment", fpm__maxRequests=n))[1]
                               for n in (500, 500, 501))
        self.assertEqual(before, same)
        self.assertNotEqual(before, after)

    def test_number_of_processes(self):
        self.pod(resources__limits__memory="256Mi")
        children = int(re.search(r"^total processes:\s+(\d+)", get("/livez", PROBES)[1], re.M)[1])
        self.assertEqual(children, 3)

    def test_busy_pod_is_alive_but_not_ready(self):
        self.pod(fpm__maxChildren=2)
        self.assertEqual(get("/readyz", PROBES), (200, "pong"))
        with futures.ThreadPoolExecutor() as pool:
            slow = [pool.submit(get, "/?sleep=3") for _ in range(2)]
            time.sleep(0.5)
            self.assertEqual(get("/livez", PROBES, timeout=1)[0], 200)
            with self.assertRaises(TimeoutError):
                get("/readyz", PROBES, timeout=1)
            self.assertEqual([f.result() for f in slow], [(200, "begin end")] * 2)
        self.assertEqual(get("/readyz", PROBES), (200, "pong"))

    def test_accepted_requests_survive_the_stop(self):
        # One process and three requests: two are accepted, but still wait for PHP.
        pod = self.pod(fpm__maxChildren=1)
        with futures.ThreadPoolExecutor() as pool:
            slow = [pool.submit(get, "/?sleep=2") for _ in range(3)]
            time.sleep(0.5)
            stop = pool.submit(pod.stop)
            time.sleep(0.5)
            with self.assertRaises(OSError):
                get("/", timeout=1)
            self.assertEqual([f.result() for f in slow], [(200, "begin end")] * 3)
            stop.result()
        self.assertEqual(pod.nginx.wait(timeout=5), 0)
        self.assertEqual(pod.fpm.wait(timeout=5), 0)

    def test_request_over_the_limit_is_cut_off(self):
        self.pod(requestTimeoutSeconds=2, fpm__maxChildren=1)
        start = time.monotonic()
        self.assertIn(get("/?sleep=15")[0], (502, 504))
        self.assertLess(time.monotonic() - start, 5)
        # Its process is free again, not still asleep.
        self.assertEqual(get("/")[0], 200)
        self.assertLess(time.monotonic() - start, 10)


if __name__ == "__main__":
    unittest.main(verbosity=2)
