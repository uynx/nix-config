import json
import socket
import struct
import sys

SOCKETS = ('/run/obscura.sock', '/run/obscura-live-groups.sock')


def _read_exact(sock, n):
    buf = b''
    while len(buf) < n:
        chunk = sock.recv(n - len(buf))
        if not chunk:
            raise EOFError('obscura socket closed early')
        buf += chunk
    return buf


def _rpc(sock_paths, cmd):
    last_err = None
    for path in sock_paths:
        try:
            sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
            try:
                sock.connect(path)
                hdr_len = struct.unpack('>I', _read_exact(sock, 4))[0]
                hdr = json.loads(_read_exact(sock, hdr_len))
                if hdr.get('denied'):
                    raise PermissionError(f'denied on {path}')
                body = json.dumps(cmd).encode()
                sock.sendall(struct.pack('>I', len(body)) + body)
                chunks = []
                while True:
                    chunk = sock.recv(65536)
                    if not chunk:
                        break
                    chunks.append(chunk)
                # The daemon waits for client write EOF before releasing the stream.
                sock.shutdown(socket.SHUT_WR)
            finally:
                sock.close()
            resp = json.loads(b''.join(chunks))
            if 'Err' in resp:
                raise RuntimeError(f"obscura error: {resp['Err']}")
            return resp['Ok']
        except PermissionError as err:
            last_err = err
    raise last_err


def connect_city(country, city, sock_paths=SOCKETS):
    _rpc(sock_paths, {
        'setTunnelArgs': {
            'args': {'exit': {'city': {'country_code': country, 'city_code': city}}},
            'active': True,
        },
    })
    known_version = None
    while True:
        status = _rpc(sock_paths, {'getStatus': {'knownVersion': known_version}})
        known_version = status['version']
        connected = status['vpnStatus'].get('connected')
        if connected:
            code = connected['exit']['city_code']
            if code['country_code'] == country and code['city_code'] == city:
                return connected['exit']


def main():
    if len(sys.argv) != 3:
        sys.exit('usage: obscura-connect-city <country> <city>')
    exit_info = connect_city(sys.argv[1], sys.argv[2])
    print(f"connected to {exit_info['id']} in {exit_info['city_name']}")


if __name__ == '__main__':
    main()
