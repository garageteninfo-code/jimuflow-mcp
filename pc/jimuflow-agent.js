// JimuFlow connector for Mac (JavaScript for Automation - runs with the built-in osascript, nothing is installed)
// HARVEST OFFICE - https://harvest-office.com/
// Connects this Mac's COM (serial) devices and the ~/JimuFlow folder to your JimuFlow workspace.
// It only does these fixed things: open/configure/send to a COM port and pass received bytes,
// and list/read/write files inside ~/JimuFlow. Nothing else. Stop with Ctrl+C.
// Usage: osascript -l JavaScript jimuflow-agent.js <workspace> <connection number> [lang]
ObjC.import('Foundation');

var VERSION = '1.0.1';
var RELAY = 'wss://relay.harvest-office.com';
var MAX_FILE = 6 * 1024 * 1024; // the relay takes up to 8 MB per message (base64 makes files 4/3 larger)
var BAUDS = [1200, 2400, 4800, 9600, 19200, 38400, 57600, 115200, 230400];
var MSG = {
  ja: { up: 'JimuFlow に接続しました（機器 {n}）。このウィンドウは開いたままにしてください。止める時は Ctrl+C。', lost: '接続が切れました。{s} 秒後につなぎ直します。', bad: '接続番号が違うか、期限（10分）が切れています。JimuFlow の画面で新しい1行をコピーしてください。' },
  en: { up: 'Connected to JimuFlow ({n} devices). Keep this window open. Press Ctrl+C to stop.', lost: 'Connection lost. Reconnecting in {s} seconds.', bad: 'The connection number is wrong or has expired (10 minutes). Copy a new line in JimuFlow.' },
};
var O_RDWR = 0x2, O_NONBLOCK = 0x4, O_NOCTTY = 0x20000;
ObjC.bindFunction('open', ['int', ['char *', 'int']]);
ObjC.bindFunction('close', ['int', ['int']]);
ObjC.bindFunction('read', ['long', ['int', 'void *', 'unsigned long']]);
ObjC.bindFunction('write', ['long', ['int', 'void *', 'unsigned long']]);

function say(lang, key, v) {
  var s = (MSG[lang] || MSG.en)[key];
  for (var k in v || {}) s = s.replace('{' + k + '}', String(v[k]));
  console.log(s);
}
function sh(cmd) {
  var t = $.NSTask.alloc.init;
  t.launchPath = '/bin/sh';
  t.arguments = ['-c', cmd];
  var out = $.NSPipe.pipe;
  t.standardOutput = out;
  t.standardError = out;
  t.launch;
  t.waitUntilExit;
  if (t.terminationStatus !== 0) throw new Error('stty failed');
}
function q(s) {
  return "'" + String(s).replace(/'/g, "'\\''") + "'";
}
function b64(data) {
  return data.base64EncodedStringWithOptions(0).js;
}
function unb64(s) {
  return $.NSData.alloc.initWithBase64EncodedStringOptions(String(s || ''), 0);
}

// ---------- COM (serial) ----------
function listPorts() {
  var names = ObjC.deepUnwrap($.NSFileManager.defaultManager.contentsOfDirectoryAtPathError('/dev', null)) || [];
  return names
    .filter(function (n) { return n.indexOf('cu.') === 0 && n.indexOf('Bluetooth-Incoming') < 0 && n.indexOf('debug-console') < 0 && n.indexOf('wlan-debug') < 0; })
    .sort()
    .map(function (n) { return { path: '/dev/' + n, label: '' }; });
}
function Port(path, cfg) {
  this.path = path;
  this.fd = $.open(path, O_RDWR | O_NOCTTY | O_NONBLOCK);
  if (this.fd < 0) throw new Error('cannot open ' + path);
  try {
    this.configure(cfg);
  } catch (e) {
    this.close();
    throw e;
  }
}
// the settings stay while this connector keeps the port open
Port.prototype.configure = function (cfg) {
  var baud = Number(cfg.baud || 9600);
  if (BAUDS.indexOf(baud) < 0) throw new Error('baud');
  // "raw" first: on macOS it resets the character size and parity, so the settings below must come after it
  var a = ['raw', baud, Number(cfg.dataBits) === 7 ? 'cs7' : 'cs8', Number(cfg.stopBits) === 2 ? 'cstopb' : '-cstopb'];
  var p = cfg.parity || 'none';
  a.push(p === 'none' ? '-parenb' : 'parenb', p === 'odd' ? 'parodd' : '-parodd');
  a.push(cfg.flow === 'hardware' ? 'crtscts' : '-crtscts', '-echo', 'clocal', 'cread');
  sh('/bin/stty -f ' + q(this.path) + ' ' + a.join(' '));
};
Port.prototype.write = function (data) {
  var len = Number(data.length), off = 0, tries = 0;
  while (off < len && tries < 500) {
    var n = $.write(this.fd, data.subdataWithRange($.NSMakeRange(off, len - off)).bytes, len - off);
    if (n > 0) off += n;
    else {
      tries++;
      delay(0.01);
    }
  }
  if (off < len) throw new Error('write timeout');
};
Port.prototype.close = function () {
  if (this.fd >= 0) $.close(this.fd);
  this.fd = -1;
};
Port.prototype.read = function () {
  var buf = $.NSMutableData.dataWithLength(65536);
  var n = $.read(this.fd, buf.mutableBytes, 65536);
  return n > 0 ? buf.subdataWithRange($.NSMakeRange(0, n)) : null;
};

// ---------- the connector ----------
function Agent(workspace, number, lang, relay) {
  this.workspace = workspace;
  this.number = number;
  this.lang = lang;
  this.relay = relay;
  this.token = null; // kept in memory only
  this.fm = $.NSFileManager.defaultManager;
  this.root = $('~/JimuFlow').stringByExpandingTildeInPath.js;
  this.fm.createDirectoryAtPathWithIntermediateDirectoriesAttributesError(this.root, true, $(), null);
  this.root = $(this.root).stringByResolvingSymlinksInPath.js;
  this.ports = {};
  this.task = null;
  this.ready = false;
  this.failed = false;
}
Agent.prototype.info = function () {
  return { os: 'mac', host: ($.NSHost.currentHost.localizedName.js || 'Mac').slice(0, 60), version: VERSION, ports: listPorts(), folder: '~/JimuFlow' };
};
// files: only inside ~/JimuFlow (no absolute paths, no "..", no links outside)
Agent.prototype.path = function (rel) {
  rel = String(rel || '');
  if (rel.charAt(0) === '/' || rel.indexOf('\\') >= 0 || (rel !== '' && rel.split('/').some(function (x) { return x === '..' || x === ''; }))) throw new Error('bad path');
  var p = $(this.root + (rel ? '/' + rel : '')).stringByResolvingSymlinksInPath.js;
  if (p !== this.root && p.indexOf(this.root + '/') !== 0) throw new Error('bad path');
  return p;
};
Agent.prototype.call = function (fn, a) {
  var self = this;
  if (fn === 'com_open' || fn === 'com_config') {
    if (!listPorts().some(function (x) { return x.path === a.port; })) throw new Error('unknown port');
    if (this.ports[a.port] && fn === 'com_open') {
      // open again (the cable may have been plugged in again)
      this.ports[a.port].close();
      delete this.ports[a.port];
    }
    if (this.ports[a.port]) this.ports[a.port].configure(a);
    else this.ports[a.port] = new Port(a.port, a);
    return {};
  }
  if (fn === 'com_send') {
    var port = this.ports[a.port];
    if (!port) throw new Error('port not open');
    port.write(unb64(a.b64));
    return {};
  }
  var p, isDir = Ref();
  if (fn === 'dir_list') {
    p = this.path(a.path || '');
    var names = ObjC.deepUnwrap(this.fm.contentsOfDirectoryAtPathError(p, null)) || [];
    return {
      items: names.sort().slice(0, 2000).map(function (n) {
        var d = Ref();
        self.fm.fileExistsAtPathIsDirectory(p + '/' + n, d);
        return { name: n, kind: d[0] ? 'directory' : 'file' };
      }),
    };
  }
  if (fn === 'file_read') {
    p = this.path(a.path);
    if (!this.fm.fileExistsAtPathIsDirectory(p, isDir) || isDir[0]) return {};
    if (Number(this.fm.attributesOfItemAtPathError(p, null).fileSize) > MAX_FILE) throw new Error('too large');
    var data = $.NSData.dataWithContentsOfFile(p);
    if (data.isNil()) throw new Error('read failed');
    return { b64: b64(data) };
  }
  if (fn === 'file_write') {
    p = this.path(a.path);
    var body = unb64(a.b64);
    if (Number(body.length) > MAX_FILE) throw new Error('too large');
    this.fm.createDirectoryAtPathWithIntermediateDirectoriesAttributesError($(p).stringByDeletingLastPathComponent, true, $(), null);
    if (a.append && this.fm.fileExistsAtPath(p)) {
      var h = $.NSFileHandle.fileHandleForWritingAtPath(p);
      if (h.isNil()) throw new Error('write failed');
      h.seekToEndOfFile;
      h.writeData(body);
      h.closeFile;
    } else if (!body.writeToFileAtomically(p, true)) throw new Error('write failed');
    return {};
  }
  if (fn === 'file_info') {
    p = this.path(a.path);
    if (!this.fm.fileExistsAtPathIsDirectory(p, isDir) || isDir[0]) return {};
    var at = this.fm.attributesOfItemAtPathError(p, null);
    return { size: Number(at.fileSize), at: Math.round(at.fileModificationDate.timeIntervalSince1970 * 1000) };
  }
  throw new Error('unknown function');
};
Agent.prototype.send = function (o) {
  if (!this.task) return;
  this.task.sendMessageCompletionHandler($.NSURLSessionWebSocketMessage.alloc.initWithString(JSON.stringify(o)), function () {});
};
Agent.prototype.listen = function () {
  var self = this, task = this.task;
  task.receiveMessageWithCompletionHandler(function (msg, err) {
    if (task !== self.task) return;
    if (err && !err.isNil()) {
      self.failed = true;
      return;
    }
    self.lastRx = Date.now();
    var m;
    try {
      m = JSON.parse(msg.string.js);
    } catch (e) {
      m = {};
    }
    if (!m || typeof m !== 'object') m = {};
    if (!self.ready) {
      if (m.type !== 'agt-ready') {
        self.failed = true;
        return;
      }
      self.ready = true;
      self.token = m.token || self.token;
      say(self.lang, 'up', { n: (m.devices || []).length });
    } else if (m.type === 'call') {
      try {
        self.send({ type: 'reply', rid: m.rid, ok: true, result: self.call(m.fn, m.args || {}) });
      } catch (e) {
        self.send({ type: 'reply', rid: m.rid, ok: false, error: String(e.message || e).split(self.root).join('~/JimuFlow').slice(0, 200) });
      }
    }
    self.listen();
  });
};
Agent.prototype.session = function () {
  var cfg = $.NSURLSessionConfiguration.defaultSessionConfiguration;
  var session = $.NSURLSession.sessionWithConfigurationDelegateDelegateQueue(cfg, $(), $.NSOperationQueue.mainQueue);
  this.lastRx = Date.now();
  var lastPing = Date.now();
  this.task = session.webSocketTaskWithURL($.NSURL.URLWithString(this.relay + '/w/' + this.workspace + '/agt/ws'));
  this.task.maximumMessageSize = 16 * 1024 * 1024;
  this.ready = false;
  this.failed = false;
  this.task.resume;
  var hello = { type: 'agt-hello', info: this.info() };
  if (this.token) hello.token = this.token;
  else hello.number = this.number;
  this.send(hello);
  this.listen();
  var loop = $.NSRunLoop.currentRunLoop;
  while (!this.failed) {
    loop.runModeBeforeDate($.NSDefaultRunLoopMode, $.NSDate.dateWithTimeIntervalSinceNow(0.1));
    // a ping goes every 30 seconds; silence (75 s, or 30 s before the hello is answered) means the line is gone
    if (Date.now() - this.lastRx > (this.ready ? 75000 : 30000)) break;
    if (!this.ready) continue;
    if (Date.now() - lastPing > 30000) {
      lastPing = Date.now();
      this.send({ type: 'ping' });
    }
    for (var path in this.ports) {
      var d = this.ports[path].read();
      if (d) this.send({ type: 'bytes', port: path, b64: b64(d) });
    }
  }
  var wasReady = this.ready;
  var code = Number(this.task.closeCode);
  this.task.cancel;
  this.task = null;
  session.invalidateAndCancel;
  return { ready: wasReady, refused: code === 4001 || code === 4004 };
};
Agent.prototype.run = function () {
  var wait = 5;
  for (;;) {
    var r = this.session();
    if (r.refused) {
      // wrong or expired number, or removed in JimuFlow
      say(this.lang, 'bad');
      return 2;
    }
    if (r.ready) wait = 5; // network trouble, relay restart, payment stopped: try again
    say(this.lang, 'lost', { s: wait });
    delay(wait);
    wait = Math.min(wait * 2, 60);
  }
};

function run(argv) {
  var args = argv.filter(function (a) { return a.indexOf('--') !== 0; });
  var dev = argv.filter(function (a) { return a.indexOf('--dev=') === 0; })[0];
  var rm = argv.filter(function (a) { return a.indexOf('--rm=') === 0; })[0];
  // the one-line command downloaded this file to a temporary place (mktemp: tmp.XXXXXXXXXX)
  if (rm && /\/tmp\.[A-Za-z0-9]+$/.test(rm.slice(5))) $.NSFileManager.defaultManager.removeItemAtPathError(rm.slice(5), null);
  if (args.length < 2) {
    console.log('usage: osascript -l JavaScript jimuflow-agent.js <workspace> <connection number> [lang]');
    return;
  }
  new Agent(args[0], args[1], args[2] || 'en', dev ? dev.slice(6) : RELAY).run();
}
