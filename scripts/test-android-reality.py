"""Run the Android TUN tests against loopback-only host fixtures on Windows."""

import argparse
import hashlib
import json
import re
import secrets
import shutil
import socket
import ssl
import subprocess
import tempfile
import threading
import time
import uuid
from contextlib import ExitStack, contextmanager
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlencode


ROOT = Path(__file__).resolve().parent.parent
LOOPBACK = "127.0.0.1"
EMULATOR_HOST = "10.0.2.2"
TEST_DESTINATION = "192.0.2.82"
TLS_NAME = "uni-vpn.test"


@contextmanager
def serve(directory, tls=None):
    handler = partial(SimpleHTTPRequestHandler, directory=directory)

    class FixtureServer(ThreadingHTTPServer):
        def process_request_thread(self, request, address):
            if tls is not None:
                request.settimeout(5)
                try:
                    request = tls.wrap_socket(request, server_side=True)
                except OSError:
                    request.close()
                    return
            super().process_request_thread(request, address)

    with FixtureServer((LOOPBACK, 0), handler) as server:
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            yield server.server_port
        finally:
            server.shutdown()
            thread.join()


def run_xray(executable, *arguments):
    return subprocess.check_output([executable, *arguments], text=True, timeout=10)


def wait_for_listener(process, port):
    deadline = time.monotonic() + 10
    while process.poll() is None and time.monotonic() < deadline:
        try:
            with socket.create_connection((LOOPBACK, port), timeout=0.2):
                return
        except OSError:
            time.sleep(0.1)
    raise RuntimeError("The loopback Xray server did not start.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("device", help="Android emulator ID, for example emulator-5554")
    args = parser.parse_args()
    if not re.fullmatch(r"emulator-[0-9]+", args.device):
        parser.error("Select a dedicated Android emulator.")
    flutter = shutil.which("flutter")
    if flutter is None:
        parser.error("Flutter must be on PATH.")

    package = json.loads((ROOT / "scripts/xray-package.json").read_text(encoding="utf-8"))
    executable = ROOT / "runtime/xray" / package["version"] / "xray.exe"
    with executable.open("rb") as binary:
        if hashlib.file_digest(binary, "sha256").hexdigest() != package["files"]["xray.exe"]:
            raise RuntimeError("The Windows Xray fixture checksum did not match.")

    build = ROOT / "build"
    build.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="android-reality-", dir=build) as temporary, ExitStack() as services:
        work = Path(temporary)
        public = work / "http"
        public.mkdir()
        (public / "uni-vpn-tun.txt").write_text("Uni VPN Android loopback fixture", encoding="ascii")
        cert = work / "tls"
        run_xray(executable, "tls", "cert", "-json=false", f"-domain={TLS_NAME}", f"-file={cert}")
        key = cert.with_suffix(".key")
        # This Xray release labels the generated PKCS#8 fixture as an RSA key.
        key.write_text(key.read_text(encoding="ascii").replace("RSA PRIVATE KEY", "PRIVATE KEY"), encoding="ascii")
        tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        tls.minimum_version = ssl.TLSVersion.TLSv1_3
        tls.set_alpn_protocols(["h2", "http/1.1"])
        tls.load_cert_chain(cert.with_suffix(".crt"), key)

        http_port = services.enter_context(serve(public))
        tls_port = services.enter_context(serve(public, tls))
        keys = dict(line.split(": ", 1) for line in run_xray(executable, "x25519").splitlines())
        client_id = str(uuid.uuid4())
        short_id = secrets.token_hex(8)
        with socket.socket() as reservation:
            reservation.bind((LOOPBACK, 0))
            proxy_port = reservation.getsockname()[1]
        settings = {
            "log": {"loglevel": "info", "access": "none"},
            "inbounds": [{
                "listen": LOOPBACK,
                "port": proxy_port,
                "protocol": "vless",
                "settings": {
                    "decryption": "none",
                    "clients": [{"id": client_id, "flow": "xtls-rprx-vision"}],
                },
                "streamSettings": {
                    "network": "raw",
                    "security": "reality",
                    "realitySettings": {
                        "target": f"{LOOPBACK}:{tls_port}",
                        "serverNames": [TLS_NAME],
                        "privateKey": keys["PrivateKey"],
                        "shortIds": [short_id],
                    },
                },
            }],
            "outbounds": [
                {"tag": "block", "protocol": "blackhole"},
                {
                    "tag": "fixture",
                    "protocol": "freedom",
                    "settings": {
                        "redirect": f"{LOOPBACK}:{http_port}",
                        # Permit only the dedicated loopback HTTP listener.
                        "finalRules": [{
                            "action": "allow",
                            "network": "tcp",
                            "ip": [LOOPBACK],
                            "port": str(http_port),
                        }],
                    },
                },
            ],
            "routing": {"rules": [{
                "type": "field",
                "network": "tcp",
                "ip": [TEST_DESTINATION],
                "port": str(http_port),
                "outboundTag": "fixture",
            }]},
        }
        config = work / "server.json"
        config.write_text(json.dumps(settings), encoding="utf-8")
        query = urlencode({
            "security": "reality",
            "sni": TLS_NAME,
            "pbk": keys["Password (PublicKey)"],
            "sid": short_id,
            "flow": "xtls-rprx-vision",
        })
        defines = work / "flutter.json"
        defines.write_text(json.dumps({
            "UNI_VPN_ANDROID_TUN_TEST": "true",
            "UNI_VPN_ANDROID_HTTP_FIXTURE_PORT": str(http_port),
            "UNI_VPN_ANDROID_REALITY_FIXTURE": f"vless://{client_id}@{EMULATOR_HOST}:{proxy_port}?{query}",
        }), encoding="utf-8")
        with subprocess.Popen([executable, "run", "-c", config], cwd=work) as server:
            try:
                wait_for_listener(server, proxy_port)
                return subprocess.call([
                    flutter, "test", "--no-pub", "integration_test/android_traffic_log_test.dart",
                    "-d", args.device, f"--dart-define-from-file={defines}", "--reporter", "expanded",
                ], cwd=ROOT)
            finally:
                server.terminate()
                try:
                    server.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    server.kill()
                    server.wait()


if __name__ == "__main__":
    raise SystemExit(main())
