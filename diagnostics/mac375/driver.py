"""One-shot Mac identity fixture. No ambient module, network or service access."""
import ctypes as c
import hashlib
import json
import os
from pathlib import Path
import re
import secrets
import selectors
import signal
import subprocess as sp
import sys
import time

HERE = Path(__file__).resolve().parent
DIR = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW | os.O_CLOEXEC
LEAF = os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW | os.O_CLOEXEC
CONFIG = b'{"CheckForUpdates":false,"ShowLogo":false,"SkipLibraries":[]}\n'
ARGS = ('sibling', 'prefix', 'case', 'suffix', 'result')
BROKEN = ('exchange', 'link', 'hardlink', 'misplaced')
CHANGES = ('pre-request', 'post-request', 'pre-file', 'post-file', 'pre-dir', 'post-dir')
CASES = ('baseline', 'canonical', 'positive-a', 'positive-b', 'cross-a', 'cross-b', 'replay',
         *ARGS, *BROKEN, *CHANGES, 'early-attempt', 'wrong-attempt', 'duplicate-ack')
MUTATIONS = ('stale', 'foreign', 'crossed', 'duplicate', 'truncated')
DEADLINE = 60
phase = 'setup'


def require(ok):
    if not ok:
        raise ValueError()


def nonce():
    return secrets.token_hex(16)


def sha(s):
    return hashlib.sha256(s.encode('ascii')).hexdigest()


def identity(fd):
    s = os.fstat(fd)
    return '%x.%x' % (s.st_dev & ((1 << 64) - 1), s.st_ino)


def load_adapter():
    global lib
    lib = c.CDLL(str(HERE / 'pin.dylib'))
    lib.pin.argtypes = [c.c_char_p, c.c_int]
    lib.pin.restype = c.c_void_p
    lib.table.argtypes = [c.c_void_p]
    lib.table.restype = c.c_char_p
    lib.rootfd.argtypes = [c.c_void_p]
    lib.rootfd.restype = c.c_int
    lib.release_view.argtypes = [c.c_void_p]
    lib.release_view.restype = None


def inspect(path, scratch=False):
    view = lib.pin(path.encode('ascii'), int(scratch))
    if not view:
        return None
    try:
        return lib.table(view).decode('ascii')
    finally:
        lib.release_view(view)


def create(parent, leaf, data):
    fd = os.open(leaf, LEAF, 0o600, dir_fd=parent)
    try:
        require(os.write(fd, data) == len(data))
        return identity(fd)
    finally:
        os.close(fd)


class Root:
    def __init__(self):
        self.leaf = 'dp' + nonce()
        self.path = temp + '/' + self.leaf
        self.req = nonce()
        self.token = nonce()
        self.request = ('"' + self.req + '"').encode('ascii')
        require(inspect(temp, True) == anchor)
        self.dirs, self.files = {}, {}
        self.root = self.mkdir(base, self.leaf)
        self.library = self.mkdir(self.root, 'Library')
        self.support = self.mkdir(self.library, 'Application Support')
        app = self.mkdir(self.root, 'AppData')
        for place in (self.support, self.mkdir(self.root, '.config'),
                      self.mkdir(app, 'Local'), self.mkdir(app, 'Roaming')):
            self.write(self.mkdir(place, 'DLLPickle'), 'config.json', CONFIG)
        self.write(self.root, 'request.json', self.request)
        self.write(self.support, 'sentinel', self.token.encode())
        self.view = lib.pin(self.path.encode(), 0)
        require(self.view)
        self.ids = lib.table(self.view).decode('ascii')
        self.row = self.ids.rstrip(',').split(',')
        require(self.ids.startswith(anchor) and self.row[-6:] == [
            identity(self.root), identity(self.library), identity(self.support),
            identity(self.dirs[self.support, 'DLLPickle']),
            self.files[self.root, 'request.json'], self.files[self.support, 'sentinel']])

    def write(self, parent, leaf, data):
        self.files[parent, leaf] = create(parent, leaf, data)

    def mkdir(self, parent, leaf):
        os.mkdir(leaf, 0o700, dir_fd=parent)
        fd = os.open(leaf, DIR, dir_fd=parent)
        self.dirs[parent, leaf] = fd
        return fd

    def stable(self):
        return inspect(self.path) == self.ids

    def cleanup(self):
        require(self.stable())
        for (parent, leaf), expected in self.files.items():
            fd = os.open(leaf, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=parent)
            try:
                require(identity(fd) == expected and os.fstat(fd).st_nlink == 1)
                os.unlink(leaf, dir_fd=parent)
            finally:
                os.close(fd)
        for (parent, leaf), original in reversed(list(self.dirs.items())):
            fd = os.open(leaf, DIR, dir_fd=parent)
            try:
                require(identity(fd) == identity(original))
                # PowerShell can create its own cache entries. Leave unknown
                # entries and enclosing directories for disposable VM teardown.
                if not os.listdir(fd):
                    os.rmdir(leaf, dir_fd=parent)
            finally:
                os.close(fd)
                os.close(original)
        lib.release_view(self.view)


def move(fd, src, dst):
    os.rename(src, dst, src_dir_fd=fd, dst_dir_fd=fd)


def exchange(a, b):
    hold = 'swap' + nonce()
    move(base, a.leaf, hold)
    move(base, b.leaf, a.leaf)
    move(base, hold, b.leaf)


def substitute(a, b, fault):
    """Apply only owned mutations, leaving originals pinned until restoration."""
    require(a.stable() and b.stable())
    if fault == 'exchange':
        exchange(a, b)
        require(inspect(a.path) == b.ids and inspect(b.path) == a.ids)
        return lambda: exchange(a, b)
    if fault == 'hardlink':
        os.link('sentinel', 'extra', src_dir_fd=a.support, dst_dir_fd=a.root, follow_symlinks=False)
        require(os.stat('extra', dir_fd=a.root, follow_symlinks=False).st_nlink == 2)
        return lambda: os.unlink('extra', dir_fd=a.root)
    if fault == 'misplaced':
        os.rename('sentinel', 'sentinel', src_dir_fd=a.support, dst_dir_fd=a.root)
        s = os.stat('sentinel', dir_fd=a.root, follow_symlinks=False)
        require(s.st_ino == int(a.row[-1].split('.')[1], 16) and s.st_nlink == 1)
        return lambda: os.rename('sentinel', 'sentinel', src_dir_fd=a.root, dst_dir_fd=a.support)
    if fault == 'link':
        move(a.root, 'Library', 'held')
        os.symlink('held', 'Library', dir_fd=a.root)
        def restore_link():
            require(os.readlink('Library', dir_fd=a.root) == 'held')
            os.unlink('Library', dir_fd=a.root)
            move(a.root, 'held', 'Library')
        return restore_link
    if fault.endswith('dir'):
        parent, leaf = a.library, 'Application Support'
        folder = a.mkdir(parent, 'replacement')
        a.write(a.mkdir(folder, 'DLLPickle'), 'config.json', CONFIG)
        a.write(folder, 'sentinel', a.token.encode())
    elif fault.endswith('request'):
        parent, leaf = a.root, 'request.json'
        a.write(parent, 'replacement', a.request)
    else:
        parent, leaf = a.support, 'sentinel'
        a.write(parent, 'replacement', a.token.encode())
    move(parent, leaf, 'held')
    move(parent, 'replacement', leaf)
    def restore():
        move(parent, leaf, 'replacement')
        move(parent, 'held', leaf)
    return restore


def environment(root, override):
    env = {k: os.environ[k] for k in ('SystemRoot', 'WINDIR', 'PATH', 'COMSPEC', 'PATHEXT',
           'ProgramFiles', 'ProgramData', 'PROCESSOR_ARCHITECTURE', 'NUMBER_OF_PROCESSORS', 'LANG')
           if os.environ.get(k)}
    env.update({k: root for k in ('HOME', 'USERPROFILE', 'TMP', 'TEMP', 'TMPDIR')})
    env.update(APPDATA=root+'/AppData/Roaming', LOCALAPPDATA=root+'/AppData/Local',
               XDG_CONFIG_HOME=root+'/.config', POWERSHELL_TELEMETRY_OPTOUT='1',
               POWERSHELL_UPDATECHECK='Off', AZUREPS_DISABLE_TELEMETRY='1')
    if override:
        env['CFFIXED_USER_HOME'] = root
    return env


class Channel:
    def __init__(self, name, a, b):
        self.start = time.monotonic()
        self.a, self.b, self.name = a, b, name
        self.side = 'C' if name in ('baseline', 'canonical') else 'V'
        request = (a.path if self.side == 'C' else a.path[8:]) + '/request.json'
        result = a.path + '/result.json'
        given = {'sibling': b.path[8:]+'/request.json', 'prefix': a.path[8:]+'2/request.json',
                 'case': request.upper(), 'suffix': request + '.other'}.get(name, request)
        actual = result + '.other' if name == 'result' else result
        self.proc = sp.Popen([host[0], '-NoProfile', '-NonInteractive', '-File', str(HERE/'Child.ps1'),
                              given, actual], cwd=a.path, start_new_session=True, close_fds=True,
                             env=environment(a.path, name != 'baseline'),
                             stdin=sp.PIPE, stdout=sp.PIPE, stderr=sp.DEVNULL, bufsize=0)
        self.record = '|'.join(['v1', name, str(self.proc.pid), nonce(), *host, a.path, b.path,
                                request, result, a.req, sha(a.request.decode()), a.ids, b.ids,
                                self.side, 'no' if name == 'baseline' else 'yes'])
        self.events = []
        self.undo = None

    def left(self):
        remaining = self.start + DEADLINE - time.monotonic()
        require(remaining > 0)
        return remaining

    def line(self, stream, send=None):
        reading = send is None
        data = bytearray() if reading else bytearray((send+'\n').encode('ascii'))
        require(len(data) <= 8192)
        with selectors.DefaultSelector() as sel:
            sel.register(stream, selectors.EVENT_READ if reading else selectors.EVENT_WRITE)
            while sel.select(self.left()):
                if reading:
                    chunk = os.read(stream.fileno(), 1)
                    if chunk == b'\n':
                        return data.decode('ascii')
                    require(chunk and 32 <= chunk[0] < 127 and len(data) < 8191)
                    data += chunk
                else:
                    n = os.write(stream.fileno(), data[:512])
                    require(n)
                    del data[:n]
                    if not data:
                        return
        raise TimeoutError()

    def begin(self, record):
        self.header = '|'.join([*record.split('|')[2:4], sha(record)]) + '|'
        self.line(self.proc.stdin, record)

    def receive(self):
        line = self.line(self.proc.stdout)
        require(line.startswith(self.header))
        body = line[len(self.header):]
        self.events.append(body)
        return body

    def expect(self, body):
        require(self.receive() == body)

    def stable(self):
        return self.a.stable() and self.b.stable()

    def barrier(self, stage, fault=False):
        self.expect(stage)
        require(self.stable())
        if fault:
            self.undo = substitute(self.a, self.b, self.name)
            changed = inspect(self.a.path)
            require(changed and changed != self.a.ids and self.b.stable())
            current = changed.rstrip(',').split(',')
            require(len(current) == len(self.a.row))
            delta = {i for i in range(-len(current), 0) if current[i] != self.a.row[i]}
            require(delta == {'dir': {-4, -3, -1}, 'file': {-1}, 'request': {-2}}[self.name.split('-')[1]])
        self.line(self.proc.stdin, self.header + ('deny|' if fault else 'ack|') + stage +
                  ('|' + changed if fault else ''))
        if fault:
            self.expect('end|changed')
        return not fault

    def finish(self):
        self.proc.stdin.close()
        with selectors.DefaultSelector() as sel:
            sel.register(self.proc.stdout, selectors.EVENT_READ)
            require(sel.select(self.left()) and os.read(self.proc.stdout.fileno(), 1) == b'')
        require(self.proc.wait(timeout=self.left()) == 0)
        if self.undo:
            require(not self.stable())
            self.undo()
        require(self.stable())
        self.left()

    def stop(self):
        if self.proc.poll() is None:
            os.killpg(self.proc.pid, signal.SIGKILL)
            self.proc.wait(timeout=1)
        self.proc.stdin.close()
        self.proc.stdout.close()

def label(root, side, role):
    marker = role == 2
    return '|'.join([side, 'sentinel' if marker else 'request.json',
                     root.row[-4 if marker else -6], root.row[-1 if marker else -2]])


def events(ch, role):
    ref = label(ch.a, 'V' if role == 2 else ch.side, role)
    return [f'{role}|{step}|{ref}' for step in ('intent', 'attempt', 'done')]


def decision(ch, channel, header, trace, end):
    # Reject forbidden attempts independently of terminal token presence.
    if channel is not ch.proc.stdout:
        return 'crossed'
    if header != ch.header:
        return 'stale'
    if not end.endswith('\n'):
        return 'truncated'
    ready = 'ready|' + ch.a.ids + '|' + ch.b.ids
    first = [ready] + events(ch, 1)
    if trace[:len(first)] != first:
        return 'sequence'
    tail = trace[len(first):]
    if tail == ['2|attempt|' + label(ch.a, 'V', 2)]:
        return 'early-attempt'
    if tail == ['guard|var|pass', '2|attempt|' + label(ch.b, 'V', 2)]:
        return 'wrong-attempt'
    if tail != ['guard|var|pass'] + events(ch, 2):
        return 'sequence'
    if end != 'end|var|pass|' + ch.a.token + '\n':
        return 'foreign'
    return 'own'


def challenge(ch, peer):
    trace = ch.events[:-1]
    end = ch.events[-1] + '\n'
    source = ch.proc.stdout
    require(decision(ch, source, ch.header, trace, end) == 'own')
    changed = ch.header.split('|')
    changed[1] = nonce()
    require(decision(ch, source, '|'.join(changed), trace, end) == 'stale')
    require(decision(ch, source, ch.header, trace, end.replace(ch.a.token, ch.b.token)) == 'foreign')
    require(decision(ch, peer.proc.stdout, ch.header, trace, end) == 'crossed')
    require(decision(ch, source, ch.header, trace + trace[-1:], end) == 'sequence')
    require(decision(ch, source, ch.header, trace, end[:-1]) == 'truncated')


def phase_read(ch, role):
    intent, attempt, done = events(ch, role)
    target = ch.name in CHANGES and ch.name.endswith('request') == (role == 1)
    if not ch.barrier(intent, target and ch.name.startswith('pre-')):
        return False
    ch.expect(attempt)
    return ch.barrier(done, target and ch.name.startswith('post-'))


def observe(ch, launch, row):
    global phase
    name = ch.name
    phase = 'launch'
    ch.begin(launch)
    if name in BROKEN:
        ch.expect('host')
        ch.undo = substitute(ch.a, ch.b, name)
        require(not ch.stable())
        if name != 'exchange':
            require(inspect(ch.a.path) is None)
        ch.line(ch.proc.stdin, ch.header + 'inspect')
    if name in ('cross-a', 'cross-b', 'replay'):
        require(launch.split('|')[2] != str(ch.proc.pid))
        ch.expect('end|pid')
        return 'pid'
    if name in ARGS:
        ch.expect('end|argument')
        return 'argument'
    if name in BROKEN:
        code = 'substitution' if name == 'exchange' else name
        ch.expect('end|' + code)
        return code
    phase = 'ready'
    ch.barrier('ready|' + ch.a.ids + '|' + ch.b.ids)
    phase = 'request'
    if name == 'duplicate-ack':
        intent = events(ch, 1)[0]
        ch.expect(intent)
        ack = (ch.header + 'ack|' + intent + '\n').encode('ascii') * 2
        require(ch.stable() and len(ack) <= 512 and ch.left() > 0)
        require(os.write(ch.proc.stdin.fileno(), ack) == len(ack))
        ch.expect('end|duplicate-ack')
        return name
    if not phase_read(ch, 1):
        return 'changed'
    if name != 'early-attempt':
        phase = 'guard'
        guard = ch.receive().split('|')
        require(len(guard) == 3 and guard[0] == 'guard' and
                guard[1] in ('canonical', 'var', 'inside', 'outside') and guard[2] in ('pass', 'reject'))
        row['raw'], row['guard'] = guard[1:]
        require(ch.stable())
        if guard[1:] != ['var', 'pass'] or ch.side != 'V':
            ch.expect('end|' + '|'.join(guard[1:]) + '|-')
            return 'guard'
    phase = 'sentinel'
    if name in ('early-attempt', 'wrong-attempt'):
        ch.receive()
        verdict = decision(ch, ch.proc.stdout, ch.header, ch.events, 'end|veto\n')
        require(verdict == name)
        ch.expect('end|veto')
        return verdict
    if not phase_read(ch, 2):
        return 'changed'
    end = ch.receive()
    require(decision(ch, ch.proc.stdout, ch.header, ch.events[:-1], end+'\n') == 'own')
    return 'own'


def attempt(row, ch, launch):
    global phase
    try:
        verdict = observe(ch, launch, row)
        phase = 'drain'
        ch.finish()
        row['complete_trace'] = True
        row['outcome'] = verdict
    finally:
        if row['complete_trace']:
            for i, key in ((1, 'request'), (2, 'marker')):
                row[key] = sum(x.startswith(f'{i}|attempt|') for x in ch.events)
                row[key + '_done'] = sum(x.startswith(f'{i}|done|') for x in ch.events)
    name = ch.name
    if name in ('baseline', 'canonical'):
        require(verdict == 'guard' and row['guard'] == 'reject' and
                row['raw'] == ('outside' if name == 'baseline' else 'var'))
    if name.startswith('positive'):
        require(verdict == 'own')
    if name in CHANGES:
        require(verdict == 'changed')
    if name in ('early-attempt', 'wrong-attempt'):
        require(verdict == name)
    ch.left()
    row['status'] = 'verified'


def run_cases(rows):
    global phase
    replay = None
    initial = dict(os.environ)
    for case in CASES:
        if case in ('positive-b', 'cross-b'):
            continue
        phase = 'roots'
        a, b = Root(), Root()
        require(set(a.row[-6:]).isdisjoint(b.row[-6:]) and
                len({a.req, b.req, a.token, b.token}) == 4)
        pair = []
        try:
            rows[case]['status'] = 'inconclusive'
            one = Channel(case, a, b)
            pair.append(one)
            if case == 'cross-a':
                rows['cross-b']['status'] = 'inconclusive'
                two = Channel('cross-b', b, a)
                pair.append(two)
                attempt(rows[case], one, two.record)
                attempt(rows[two.name], two, one.record)
            else:
                if case == 'baseline':
                    replay = one.record
                attempt(rows[case], one, replay if case == 'replay' else one.record)
                if case == 'positive-a':
                    rows['positive-b']['status'] = 'inconclusive'
                    two = Channel('positive-b', b, a)
                    pair.append(two)
                    attempt(rows[two.name], two, two.record)
                    phase = 'verifier'
                    for key in MUTATIONS:
                        rows[key]['status'] = 'inconclusive'
                    challenge(two, one)
                    two.left()
                    for key in MUTATIONS:
                        rows[key].update(status='verified', outcome=key)
        finally:
            for process in pair:
                process.stop()
        phase = 'cleanup'
        require(initial == dict(os.environ) and a.stable() and b.stable())
        a.cleanup()
        b.cleanup()
        require(inspect(temp, True) == anchor and initial == dict(os.environ))


def setup(report, version, exe):
    global host, temp, anchor, base, phase
    require(sys.platform == 'darwin' and os.geteuid() != 0)
    os.umask(0o077)
    require(re.fullmatch(r'/[A-Za-z0-9_./-]+', str(HERE)))
    temp = sp.check_output(['/usr/bin/getconf', 'DARWIN_USER_TEMP_DIR'], timeout=10).decode().strip().rstrip('/')
    if temp.startswith('/var/'):
        temp = '/private' + temp
    require(re.fullmatch(r'/private/var/folders/[A-Za-z0-9_-]+/[A-Za-z0-9_-]+/T', temp))
    literal = (HERE/'probe.txt').read_bytes()
    child = (HERE/'Child.ps1').read_bytes()
    block = b'\n'.join(literal.split(b'\n')[338:342])
    require(child.count(block) == 1 and child.count(b'::GetFolderPath(') == 1)
    phase = 'compiler'
    sp.run(['/usr/bin/clang', '-Wall', '-Wextra', '-Werror', '-dynamiclib', 'pin.c',
            '-o', 'pin.dylib'], cwd=HERE, check=True, timeout=60)
    load_adapter()
    phase = 'anchor'
    scratch = lib.pin(temp.encode(), 1)
    require(scratch)
    anchor, base = lib.table(scratch).decode(), lib.rootfd(scratch)
    require(inspect(temp, True) == anchor)
    phase = 'host'
    exe = str(Path(exe).resolve(strict=True))
    query = ('[Environment]::ProcessPath; $PSVersionTable.PSVersion.ToString(); '
             '[Environment]::Version.ToString(); [Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture.ToString()')
    cmd = [exe, '-NoLogo', '-NoProfile', '-NonInteractive', '-Command']
    host = sp.check_output(cmd + [query], timeout=30).decode().splitlines()
    require(len(host) == 4 and exe == host[0] and re.fullmatch(r'7\.[0-9]+\.[0-9]+', host[1]) and
            re.fullmatch(r'[0-9]+\.[0-9]+\.[0-9]+', host[2]) and host[3] in ('Arm64', 'X64'))
    report['host'] = host[1:]
    if version != 'default':
        runtime = {'7.4.21': '8.0.32', '7.5.12': '9.0.21', '7.6.7': '10.0.13'}
        require(host[1:] == [version, runtime[version], 'X64'])
    source = (HERE/'Reader.cs').read_text().replace('PIN_LIBRARY', str(HERE/'pin.dylib'))
    (HERE/'Interop.cs').write_text(source)
    sp.run(cmd + ["$ErrorActionPreference='Stop'; Add-Type -Path ./Interop.cs -OutputAssembly ./Reader.dll"],
           cwd=HERE, timeout=45, check=True)


if __name__ == '__main__':
    rows = {name:dict(status='unexecuted', outcome='none', raw='none', guard='none',
                      request=None, marker=None, request_done=None, marker_done=None,
                      complete_trace=False) for name in CASES + MUTATIONS}
    report = dict(phase='setup', rows=rows, host=[])
    try:
        setup(report, sys.argv[1], sys.argv[2])
        run_cases(rows)
        require(all(r['status'] == 'verified' for r in rows.values()))
        phase = 'complete'
    except Exception:
        pass  # Never publish native errors, paths, tokens or raw process streams.
    report['phase'] = phase
    with open(sys.argv[3], 'x') as f:
        json.dump(report, f, separators=(',', ':'))
    sys.exit(0 if phase == 'complete' else 1)
