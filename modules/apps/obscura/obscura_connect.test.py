import importlib.util
import json
from pathlib import Path
import socket
import struct
import tempfile
import threading
import unittest

spec = importlib.util.spec_from_file_location(
    'obscura_connect', Path(__file__).with_name('obscura_connect.py'))
mod = importlib.util.module_from_spec(spec)


def _send_framed(conn, obj):
    raw = json.dumps(obj).encode()
    conn.sendall(struct.pack('>I', len(raw)) + raw)


def _recv_framed(conn):
    raw_len = b''
    while len(raw_len) < 4:
        chunk = conn.recv(4 - len(raw_len))
        if not chunk:
            raise EOFError('unexpected EOF reading length')
        raw_len += chunk
    length = struct.unpack('>I', raw_len)[0]
    buf = b''
    while len(buf) < length:
        chunk = conn.recv(length - len(buf))
        if not chunk:
            raise EOFError('unexpected EOF reading body')
        buf += chunk
    return json.loads(buf)


def _serve(sock_path, responses):
    server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    server.bind(str(sock_path))
    server.listen(4)
    seen = []

    def run():
        try:
            for resp in responses:
                conn, _ = server.accept()
                try:
                    _send_framed(conn, {'version': 'test', 'denied': False})
                    cmd = _recv_framed(conn)
                    seen.append(cmd)
                    conn.sendall(json.dumps(resp).encode())
                    conn.shutdown(socket.SHUT_WR)
                    conn.recv(1)
                finally:
                    conn.close()
        finally:
            server.close()

    thread = threading.Thread(target=run, daemon=True)
    thread.start()
    return thread, seen


class ObscuraConnectTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        spec.loader.exec_module(mod)

    def test_pins_city_and_waits_for_matching_exit(self):
        with tempfile.TemporaryDirectory() as tmp:
            sock = Path(tmp) / 'obscura.sock'
            thread, seen = _serve(sock, [
                {'Ok': None},
                {'Ok': {'version': 'v1', 'vpnStatus': {'connecting': {}}}},
                {'Ok': {'version': 'v2', 'vpnStatus': {'connected': {'exit': {
                    'id': 'mullvad-us-atl-wg-1', 'city_name': 'Atlanta, GA',
                    'city_code': {'country_code': 'us', 'city_code': 'atl'}}}}}},
                {'Ok': {'version': 'v3', 'vpnStatus': {'connected': {'exit': {
                    'id': 'mullvad-us-dal-wg-402', 'city_name': 'Dallas, TX',
                    'city_code': {'country_code': 'us', 'city_code': 'dal'}}}}}},
            ])
            exit_info = mod.connect_city('us', 'dal', (str(sock),))
            thread.join(timeout=5)
            self.assertEqual(exit_info['id'], 'mullvad-us-dal-wg-402')
            self.assertEqual(seen, [
                {'setTunnelArgs': {
                    'args': {'exit': {'city': {'country_code': 'us', 'city_code': 'dal'}}},
                    'active': True,
                }},
                {'getStatus': {'knownVersion': None}},
                {'getStatus': {'knownVersion': 'v1'}},
                {'getStatus': {'knownVersion': 'v2'}},
            ])

    def test_raises_on_daemon_error(self):
        with tempfile.TemporaryDirectory() as tmp:
            sock = Path(tmp) / 'obscura.sock'
            thread, _ = _serve(sock, [{'Err': 'configSaveError'}])
            with self.assertRaisesRegex(RuntimeError, 'configSaveError'):
                mod.connect_city('us', 'dal', (str(sock),))
            thread.join(timeout=5)


if __name__ == '__main__':
    unittest.main()
