"""Holds the Minecraft port while the server sleeps: answers pings, wakes it for a whitelisted login, stops it once empty.

doorman.py LISTEN_PORT SERVER_PORT CONSOLE_FIFO WHITELIST_JSON IDLE_SECONDS
"""
import asyncio
import json
import struct
import sys
import time

STATUS, LOGIN = 1, 2
LONGEST = 2048  # a handshake or login is under 400 bytes, and anyone can connect
PATIENCE = 10
START = 28  # the game gives up on a login after 30 s
ASLEEP = "Asleep. Join to wake it, about 10 seconds."


def varint(n):
    n &= 0xFFFFFFFF
    out = bytearray()
    while n > 127:
        out.append(n & 127 | 128)
        n >>= 7
    return bytes(out) + bytes([n])


def take_varint(data, at):
    n = 0
    for shift in range(0, 35, 7):
        n |= (data[at] & 127) << shift
        at += 1
        if data[at - 1] < 128:
            return n, at
    raise ValueError("varint too long")


def take_string(data, at):
    size, at = take_varint(data, at)
    return data[at:at + size].decode(), at + size


def packet(kind, body=b""):
    body = varint(kind) + body
    return varint(len(body)) + body


def string(text):
    return varint(len(text.encode())) + text.encode()


async def read_packet(reader):
    """(raw bytes as sent, packet id, body)"""
    head = b""
    while not head or head[-1] > 127:
        if len(head) == 3:
            raise ValueError("length too long")
        head += await reader.readexactly(1)
    size, _ = take_varint(head, 0)
    if not 0 < size <= LONGEST:
        raise ValueError("packet too long")
    data = await reader.readexactly(size)
    kind, at = take_varint(data, 0)
    return head + data, kind, data[at:]


def handshake(body):
    protocol, at = take_varint(body, 0)
    _, at = take_string(body, at)
    return protocol, take_varint(body, at + 2)[0]


def whitelisted(path, name):
    with open(path) as f:
        return name.lower() in {p["name"].lower() for p in json.load(f)}


async def pipe(reader, writer):
    try:
        while data := await reader.read(65536):
            writer.write(data)
            await writer.drain()
    finally:
        writer.close()


class Doorman:
    def __init__(self, server_port, console, whitelist, idle):
        self.server_port, self.console, self.whitelist, self.idle = server_port, console, whitelist, idle
        self.players, self.up, self.empty_since = 0, False, time.monotonic()

    def type(self, line):
        # systemd listens on this pipe and starts the server on the first line written to it.
        with open(self.console, "w") as f:
            f.write(line + "\n")

    async def connect(self):
        try:
            return await asyncio.open_connection("127.0.0.1", self.server_port)
        except OSError:
            return None

    async def wake(self):
        """The server drops whoever connects before its world is up, so ping it until it answers."""
        self.type("list")
        try:
            async with asyncio.timeout(START):
                while True:
                    if server := await self.connect():
                        server[1].write(packet(0, varint(0) + string("localhost") + bytes(2) + varint(STATUS)) + packet(0))
                        try:
                            answered = await server[0].read(1)
                        except OSError:
                            answered = b""
                        server[1].close()
                        if answered:
                            return await self.connect()
                    await asyncio.sleep(0.25)
        except TimeoutError:
            return None

    async def serve(self, reader, writer):
        try:
            async with asyncio.timeout(PATIENCE):
                sent, kind, body = await read_packet(reader)
                protocol, state = handshake(body)
            server = await self.connect()
            if state == STATUS:
                await (self.join(reader, writer, server, sent) if server else self.status(reader, writer, protocol))
                return
            async with asyncio.timeout(PATIENCE):
                login, _, body = await read_packet(reader)
            name, _ = take_string(body, 0)
            if not server:
                if not whitelisted(self.whitelist, name):
                    return await self.refuse(writer, "You are not whitelisted on this server.")
                print("waking the server for", name, flush=True)
                server = await self.wake()
                if not server:
                    return await self.refuse(writer, "The server is still starting. Join again in a moment.")
            self.players += 1
            try:
                await self.join(reader, writer, server, sent + login)
            finally:
                self.players -= 1
                self.empty_since = time.monotonic()
        except (OSError, EOFError, ValueError, IndexError, TimeoutError, struct.error):
            pass
        finally:
            writer.close()

    async def status(self, reader, writer, protocol):
        reply = dict(version=dict(name="asleep", protocol=protocol), players=dict(max=0, online=0), description=dict(text=ASLEEP))
        async with asyncio.timeout(PATIENCE):
            for _ in range(2):
                sent, kind, _ = await read_packet(reader)
                writer.write(packet(0, string(json.dumps(reply))) if kind == 0 else sent)
                await writer.drain()

    async def refuse(self, writer, why):
        writer.write(packet(0, string(json.dumps(dict(text=why)))))
        await writer.drain()

    async def join(self, reader, writer, server, sent):
        server[1].write(sent)
        await asyncio.gather(pipe(reader, server[1]), pipe(server[0], writer), return_exceptions=True)

    async def watch(self, every):
        while True:
            await asyncio.sleep(every)
            server = await self.connect()
            if server:
                server[1].close()
            if server and not self.up:
                self.empty_since = time.monotonic()
            self.up = bool(server)
            if self.up and not self.players and time.monotonic() - self.empty_since > self.idle:
                print("stopping the empty server", flush=True)
                self.type("stop")
                self.empty_since = time.monotonic()


async def main(listen, server_port, console, whitelist, idle):
    door = Doorman(int(server_port), console, whitelist, float(idle))
    async with await asyncio.start_server(door.serve, None, int(listen)):
        await door.watch(min(30, float(idle) / 4))


if __name__ == "__main__":
    asyncio.run(main(*sys.argv[1:]))
