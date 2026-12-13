# JimuFlow connector for Linux (Python 3 standard library only - nothing is installed)
# HARVEST OFFICE - https://harvest-office.com/
# Connects this computer's COM (serial) devices and the ~/JimuFlow folder to your JimuFlow workspace.
# It only does these fixed things: open/configure/send to a COM port and pass received bytes,
# and list/read/write files inside ~/JimuFlow. Nothing else. Stop with Ctrl+C.
# Usage: python3 jimuflow-agent.py <workspace> <connection number> [lang]
import base64, glob, json, os, select, socket, ssl, struct, sys, threading, time

VERSION = '1.0.1'
RELAY = 'wss://relay.harvest-office.com'
MAX_FILE = 6 * 1024 * 1024  # the relay takes up to 8 MB per message (base64 makes files 4/3 larger)
MSG = {
    'ja': {'up': 'JimuFlow に接続しました（機器 {n}）。このウィンドウは開いたままにしてください。止める時は Ctrl+C。', 'lost': '接続が切れました。{s} 秒後につなぎ直します。', 'bad': '接続番号が違うか、期限（10分）が切れています。JimuFlow の画面で新しい1行をコピーしてください。', 'stop': '停止しました。'},
    'en': {'up': 'Connected to JimuFlow ({n} devices). Keep this window open. Press Ctrl+C to stop.', 'lost': 'Connection lost. Reconnecting in {s} seconds.', 'bad': 'The connection number is wrong or has expired (10 minutes). Copy a new line in JimuFlow.', 'stop': 'Stopped.'},
}


def say(lang, key, **v):
    print((MSG.get(lang) or MSG['en'])[key].format(**v), flush=True)


# ---------- WebSocket (RFC 6455, client side) ----------
class WS:
    def __init__(self, url):
        u = url.split('://', 1)
        secure = u[0] == 'wss'
        host_port, _, path = u[1].partition('/')
        host, _, port = host_port.partition(':')
        port = int(port or (443 if secure else 80))
        s = socket.create_connection((host, port), timeout=30)
        if secure:
            s = ssl.create_default_context().wrap_socket(s, server_hostname=host)
        key = base64.b64encode(os.urandom(16)).decode()
        req = f'GET /{path} HTTP/1.1\r\nHost: {host_port}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\nUser-Agent: JimuFlow-agent/{VERSION}\r\n\r\n'
        s.sendall(req.encode())
        head = b''
        while b'\r\n\r\n' not in head:
            b = s.recv(1)
            if not b:
                raise OSError('handshake')
            head += b
        if b' 101 ' not in head.split(b'\r\n', 1)[0]:
            raise OSError('handshake')
        s.settimeout(None)
        self.s = s
        self.lock = threading.Lock()

    def send(self, obj):
        data = json.dumps(obj, separators=(',', ':')).encode()
        self._frame(1, data)

    def _frame(self, op, data):
        n = len(data)
        head = bytes([0x80 | op])
        if n < 126:
            head += bytes([0x80 | n])
        elif n < 65536:
            head += bytes([0x80 | 126]) + struct.pack('>H', n)
        else:
            head += bytes([0x80 | 127]) + struct.pack('>Q', n)
        mask = os.urandom(4)
        body = bytes(b ^ mask[i % 4] for i, b in enumerate(data)) if n < 4096 else _mask(data, mask)
        with self.lock:
            self.s.sendall(head + mask + body)

    def _read(self, n):
        out = b''
        while len(out) < n:
            b = self.s.recv(n - len(out))
            if not b:
                raise OSError('closed')
            out += b
        return out

    def recv(self):
        buf = b''
        while True:
            h = self._read(2)
            op, n = h[0] & 0x0F, h[1] & 0x7F
            if n == 126:
                n = struct.unpack('>H', self._read(2))[0]
            elif n == 127:
                n = struct.unpack('>Q', self._read(8))[0]
            if n > 16 * 1024 * 1024:
                raise OSError('too large')
            data = self._read(n)
            if op == 8:
                raise Closed(struct.unpack('>H', data[:2])[0] if len(data) >= 2 else 0)
            if op == 9:
                self._frame(10, data)
                continue
            if op in (1, 2, 0):
                buf += data
                if h[0] & 0x80:
                    return buf.decode('utf-8', 'replace')

    def close(self):
        try:
            self._frame(8, b'')
            self.s.close()
        except OSError:
            pass


class Closed(OSError):
    def __init__(self, code):
        super().__init__(f'closed {code}')
        self.code = code


def _mask(data, mask):
    m = (mask * (len(data) // 4 + 1))[: len(data)]
    return (int.from_bytes(data, 'big') ^ int.from_bytes(m, 'big')).to_bytes(len(data), 'big')


# ---------- COM (serial) ----------
BAUDS = (1200, 2400, 4800, 9600, 19200, 38400, 57600, 115200, 230400)


def list_ports():
    if sys.platform == 'darwin':
        paths = [p for p in glob.glob('/dev/cu.*') if 'Bluetooth-Incoming' not in p and 'debug-console' not in p and 'wlan-debug' not in p]
    else:
        paths = glob.glob('/dev/ttyUSB*') + glob.glob('/dev/ttyACM*') + [p for p in glob.glob('/dev/ttyS[0-3]') if _uart(p)]
    out = []
    by_id = {}
    for link in glob.glob('/dev/serial/by-id/*'):
        try:
            by_id[os.path.realpath(link)] = os.path.basename(link)[:80]
        except OSError:
            pass
    for p in sorted(set(paths)):
        out.append({'path': p, 'label': by_id.get(p, '')})
    return out


def _uart(p):  # /dev/ttyS0-3 exist on most PCs even without a real port; type 0 = no UART
    try:
        with open(f'/sys/class/tty/{os.path.basename(p)}/type') as f:
            return f.read().strip() not in ('', '0')
    except OSError:
        return False


class Port:
    def __init__(self, path, cfg):
        import termios
        self.path = path
        self.fd = os.open(path, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
        try:
            self.configure(cfg)
        except Exception:
            self.close()
            raise

    def configure(self, cfg):
        import termios
        baud = int(cfg.get('baud') or 9600)
        if baud not in BAUDS:
            raise ValueError('baud')
        a = termios.tcgetattr(self.fd)
        a[0] = 0  # iflag: raw
        a[1] = 0  # oflag: raw
        cflag = termios.CREAD | termios.CLOCAL
        cflag |= termios.CS7 if int(cfg.get('dataBits') or 8) == 7 else termios.CS8
        if int(cfg.get('stopBits') or 1) == 2:
            cflag |= termios.CSTOPB
        parity = cfg.get('parity') or 'none'
        if parity in ('even', 'odd'):
            cflag |= termios.PARENB
            if parity == 'odd':
                cflag |= termios.PARODD
        crtscts = getattr(termios, 'CRTSCTS', 0)
        if cfg.get('flow') == 'hardware' and crtscts:
            cflag |= crtscts
        a[2] = cflag
        a[3] = 0  # lflag: raw
        speed = getattr(termios, f'B{baud}')
        a[4] = a[5] = speed
        a[6][termios.VMIN] = 0
        a[6][termios.VTIME] = 0
        termios.tcsetattr(self.fd, termios.TCSANOW, a)

    def fileno(self):
        return self.fd

    def read(self):
        return os.read(self.fd, 65536)

    def write(self, data):
        view = memoryview(data)
        end = time.time() + 5  # e.g. no CTS with hardware flow control
        while view:
            if time.time() > end:
                raise TimeoutError('write timeout')
            try:
                n = os.write(self.fd, view)
                view = view[n:]
            except BlockingIOError:
                select.select([], [self.fd], [], 0.5)

    def close(self):
        try:
            os.close(self.fd)
        except OSError:
            pass


class FakePort:  # --fake-com (tests only): answers what it receives
    def __init__(self, path, cfg):
        self.path = path
        self.a, self.b = socket.socketpair()

    def configure(self, cfg):
        pass

    def fileno(self):
        return self.a.fileno()

    def read(self):
        return self.a.recv(65536)

    def write(self, data):
        self.b.sendall(b'ECHO ' + bytes(data))

    def close(self):
        pass


# ---------- the connector ----------
class Agent:
    def __init__(self, workspace, number, lang, relay, fake):
        self.workspace, self.number, self.lang, self.relay, self.fake = workspace, number, lang, relay, fake
        self.token = None  # kept in memory only
        self.root = os.path.realpath(os.path.expanduser('~/JimuFlow'))
        os.makedirs(self.root, exist_ok=True)
        self.ports = {}
        self.cfgs = {}  # last settings per port (to reopen after the cable is plugged in again)
        self.ws = None

    def info(self):
        ports = [{'path': '/dev/ttyFAKE0', 'label': 'fake'}] if self.fake else list_ports()
        return {'os': 'mac' if sys.platform == 'darwin' else 'linux', 'host': socket.gethostname()[:60], 'version': VERSION, 'ports': ports, 'folder': '~/JimuFlow'}

    # files: only inside ~/JimuFlow (no absolute paths, no "..", no links outside)
    def path(self, rel):
        rel = str(rel or '')
        if rel.startswith('/') or '\\' in rel or (rel != '' and any(x in ('..', '') for x in rel.split('/'))):
            raise ValueError('bad path')
        p = os.path.realpath(os.path.join(self.root, rel))
        if p != self.root and not p.startswith(self.root + os.sep):
            raise ValueError('bad path')
        return p

    def call(self, fn, a):
        if fn in ('com_open', 'com_config'):
            path = a.get('port')
            if path not in [x['path'] for x in self.info()['ports']]:
                raise ValueError('unknown port')
            p = self.ports.get(path)
            if p and fn == 'com_open':  # open again (the cable may have been plugged in again)
                p.close()
                p = self.ports.pop(path, None) and None
            if p:
                p.configure(a)
            else:
                self.ports[path] = (FakePort if self.fake else Port)(path, a)
            self.cfgs[path] = dict(a)
            return {}
        if fn == 'com_send':
            path = a.get('port')
            p = self.ports.get(path)
            if not p and path in self.cfgs and path in [x['path'] for x in self.info()['ports']]:
                p = self.ports[path] = (FakePort if self.fake else Port)(path, self.cfgs[path])
            if not p:
                raise ValueError('port not open')
            p.write(base64.b64decode(a.get('b64') or ''))
            return {}
        if fn == 'dir_list':
            d = self.path(a.get('path') or '')
            return {'items': [{'name': n, 'kind': 'directory' if os.path.isdir(os.path.join(d, n)) else 'file'} for n in sorted(os.listdir(d))[:2000]]}
        if fn == 'file_read':
            p = self.path(a.get('path'))
            if not os.path.isfile(p):
                return {}
            if os.path.getsize(p) > MAX_FILE:
                raise ValueError('too large')
            with open(p, 'rb') as f:
                return {'b64': base64.b64encode(f.read()).decode()}
        if fn == 'file_write':
            p = self.path(a.get('path'))
            data = base64.b64decode(a.get('b64') or '')
            if len(data) > MAX_FILE:
                raise ValueError('too large')
            os.makedirs(os.path.dirname(p), exist_ok=True)
            with open(p, 'ab' if a.get('append') else 'wb') as f:
                f.write(data)
            return {}
        if fn == 'file_info':
            p = self.path(a.get('path'))
            if not os.path.isfile(p):
                return {}
            st = os.stat(p)
            return {'size': st.st_size, 'at': int(st.st_mtime * 1000)}
        raise ValueError('unknown function')

    def pump(self):  # bytes from COM ports to JimuFlow
        while self.ws:
            ports = list(self.ports.items())
            if not ports:
                time.sleep(0.2)
                continue
            try:
                r, _, _ = select.select([p for _, p in ports], [], [], 0.5)
            except (OSError, ValueError):
                r = []
            for p in r:
                try:
                    b = p.read()
                except BlockingIOError:
                    continue
                except OSError:
                    b = b''
                if not b and not self.fake:  # the device was unplugged: close it (it opens again on the next send)
                    p.close()
                    self.ports.pop(p.path, None)
                    continue
                if b and self.ws:
                    try:
                        self.ws.send({'type': 'bytes', 'port': p.path, 'b64': base64.b64encode(b).decode()})
                    except OSError:
                        pass

    def session(self):
        ws = WS(f'{self.relay}/w/{self.workspace}/agt/ws')
        hello = {'type': 'agt-hello', 'info': self.info()}
        hello.update({'token': self.token} if self.token else {'number': self.number})
        ws.send(hello)
        ws.s.settimeout(30)
        try:
            m = json.loads(ws.recv())
        except Closed as e:
            ws.close()
            if e.code in (4001, 4004):  # wrong or expired number, or removed in JimuFlow
                raise PermissionError('unauthorized')
            raise
        if not isinstance(m, dict) or m.get('type') != 'agt-ready':
            ws.close()
            raise OSError('hello')
        self.token = m.get('token') or self.token
        self.ws = ws
        self.wait = 5
        ws.s.settimeout(75)  # a ping goes every 30 seconds; silence means the line is gone
        threading.Thread(target=self.pump, daemon=True).start()
        threading.Thread(target=self.keepalive, args=(ws,), daemon=True).start()
        say(self.lang, 'up', n=len(m.get('devices') or []))
        while True:
            m = json.loads(ws.recv())
            if not isinstance(m, dict) or m.get('type') != 'call':
                continue
            try:
                ws.send({'type': 'reply', 'rid': m.get('rid'), 'ok': True, 'result': self.call(m.get('fn'), m.get('args') or {})})
            except Exception as e:  # report the error to JimuFlow, keep running (without the home folder path)
                ws.send({'type': 'reply', 'rid': m.get('rid'), 'ok': False, 'error': str(e).replace(self.root, '~/JimuFlow')[:200] or type(e).__name__})

    def keepalive(self, ws):
        while self.ws is ws:
            time.sleep(30)
            try:
                ws.send({'type': 'ping'})
            except OSError:
                return

    def run(self):
        self.wait = 5
        while True:
            try:
                self.session()
            except PermissionError:
                say(self.lang, 'bad')
                return 2
            except (OSError, ValueError):
                pass  # network trouble, relay restart, payment stopped: try again
            finally:
                if self.ws:
                    self.ws.close()
                self.ws = None
            say(self.lang, 'lost', s=self.wait)
            time.sleep(self.wait)
            self.wait = min(self.wait * 2, 60)


def main(argv):
    rm = next((a.split('=', 1)[1] for a in argv if a.startswith('--rm=')), '')
    if rm and os.path.realpath(rm) == os.path.realpath(__file__):  # the one-line command downloaded this file to a temporary place
        try:
            os.remove(rm)
        except OSError:
            pass
    args = [a for a in argv if not a.startswith('--')]
    relay = next((a.split('=', 1)[1] for a in argv if a.startswith('--dev=')), RELAY)
    if len(args) < 2:
        print('usage: python3 jimuflow-agent.py <workspace> <connection number> [lang]')
        return 2
    lang = args[2] if len(args) > 2 else 'en'
    try:
        return Agent(args[0], args[1], lang, relay, '--fake-com' in argv).run()
    except KeyboardInterrupt:
        say(lang, 'stop')
        return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
