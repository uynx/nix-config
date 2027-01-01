import json, os, socket, struct, subprocess, sys, tempfile, threading, time, unittest

HERE = os.path.dirname(os.path.abspath(__file__))


def free_port():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def packet(kind, body=b""):
    return bytes([len(body) + 1, kind]) + body


def text(s):
    return bytes([len(s)]) + s.encode()


def handshake(state):
    return packet(0, b"\x88\x07" + text("play.example") + struct.pack(">H", 25565) + bytes([state]))  # protocol 904


def login(name):
    return packet(0, text(name) + bytes(16))


class Doorman(unittest.TestCase):
    """The real program between a client and a stand-in server that runs while the console says so, as systemd runs the real one."""

    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.addCleanup(self.dir.cleanup)
        self.console, whitelist = (os.path.join(self.dir.name, n) for n in ("console", "whitelist.json"))
        os.mkfifo(self.console)
        with open(whitelist, "w") as f:
            json.dump([{"uuid": "x", "name": "Uynx"}], f)
        self.port, self.inner, self.typed, self.server = free_port(), free_port(), [], None
        threading.Thread(target=self.systemd, daemon=True).start()
        self.proc = subprocess.Popen([sys.executable, os.path.join(HERE, "doorman.py"), str(self.port), str(self.inner), self.console, whitelist, "2"],
                                     stdout=subprocess.DEVNULL)
        self.addCleanup(self.proc.wait)
        self.addCleanup(self.proc.kill)

    def systemd(self):
        while True:
            with open(self.console) as f:
                for line in f:
                    self.typed.append(line.strip())
                    if line.strip() == "stop":
                        self.server.close()
                        self.server = None
                    elif not self.server:
                        time.sleep(0.5)
                        self.start_server()

    def start_server(self):
        self.server = socket.create_server(("127.0.0.1", self.inner))
        threading.Thread(target=self.echo, args=(self.server,), daemon=True).start()

    def echo(self, server):
        # The real server opens its port before its world and drops whoever connects in between.
        ready = time.time() + 0.7
        while True:
            try:
                c, _ = server.accept()
            except OSError:
                return
            if time.time() < ready:
                c.close()
                continue
            threading.Thread(target=lambda c=c: [c.sendall(b"S" + d) for d in iter(lambda: c.recv(4096), b"")], daemon=True).start()

    def dial(self, data):
        for _ in range(100):
            try:
                c = socket.create_connection(("127.0.0.1", self.port), timeout=5)
                break
            except OSError:
                time.sleep(0.05)
        self.addCleanup(c.close)
        c.sendall(data)
        return c

    def read(self, c, size):
        got = b""
        while len(got) < size and (data := c.recv(4096)):
            got += data
        return got

    def until(self, check, seconds):
        end = time.time() + seconds
        while time.time() < end:
            if check():
                return True
            time.sleep(0.05)
        return False

    def test_a_ping_is_answered_without_waking_the_server(self):
        c = self.dial(handshake(1) + packet(0) + packet(1, b"12345678"))
        got = b""
        while not got.endswith(b"12345678") and (data := c.recv(4096)):
            got += data
        self.assertIn(b"Asleep", got)
        self.assertIn(b'"protocol": 904', got)
        self.assertEqual(self.typed, [])

    def test_a_stranger_is_refused_and_wakes_nothing(self):
        c = self.dial(handshake(2) + login("stranger"))
        self.assertIn(b"not whitelisted", c.recv(4096))
        self.assertEqual(self.typed, [])

    def test_a_player_wakes_the_server_and_it_gets_every_byte_they_sent(self):
        sent = handshake(2) + login("uynx")
        c = self.dial(sent)
        self.assertEqual(self.read(c, len(sent) + 1), b"S" + sent)
        c.sendall(b"hello")
        self.assertEqual(c.recv(4096), b"Shello")

    def test_it_stops_only_after_the_last_player_has_been_gone_a_while(self):
        c = self.dial(handshake(2) + login("uynx"))
        c.recv(4096)
        time.sleep(3.5)
        self.assertNotIn("stop", self.typed)
        c.close()
        left = time.time()
        self.assertTrue(self.until(lambda: "stop" in self.typed, 6))
        self.assertGreater(time.time() - left, 1.9)

    def test_a_server_started_by_hand_gets_the_whole_wait(self):
        time.sleep(2.5)
        self.start_server()
        time.sleep(1.5)
        self.assertEqual(self.typed, [])

    def test_junk_and_oversized_packets_are_dropped(self):
        for junk in (b"\xff\xff\xff\xff\xff", b"GET / HTTP/1.1\r\n\r\n", b"\xff\x7f" + b"x" * 50):
            with self.subTest(junk=junk):
                try:
                    self.assertEqual(self.dial(junk + b"\0" * 200).recv(4096), b"")
                except ConnectionResetError:
                    pass
        self.assertEqual(self.typed, [])


if __name__ == "__main__":
    unittest.main()
