#!/usr/bin/env python3
"""Port datapath screen test (T144): ports_ui of rootfs/opt/menu/menu.sh, run by the image's busybox on a pty, gets keys;
what it sends is replayed into a 24 x 80 screen.
 - after every key the screen is the same as one drawn from scratch (a second run gets Ctrl-L after every key)
 - nothing wraps or scrolls, a key that changes nothing sends nothing, the Admin menu goes on below the screen
 - a lone Esc leaves; what ends up in ports.conf
Prints the bytes sent per key and the time they take at 9600 baud (10 bits per byte).
Needs: $NFX_BUILD/br/target/bin/busybox. MENU=<file> measures another menu.sh without checking it."""
import os, pty, re, select, struct, subprocess, sys, tempfile, termios, fcntl, time
from concurrent.futures import ThreadPoolExecutor
repo = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
bb = os.environ['NFX_BUILD'] + '/br/target/bin/busybox'; menu = os.environ.get('MENU', repo + '/rootfs/opt/menu/menu.sh')
UP, DOWN, ESC, FF = '\x1b[A', '\x1b[B', '\x1b', '\x0c'

class Screen:
    def __init__(s): s.g = [[(' ', 0)] * 80 for _ in range(24)]; s.r = s.c = s.a = 0; s.bad = []
    def feed(s, data):
        for m in re.finditer(r'\x1b\[([0-9;]*)([A-Za-z])|([\s\S])', data):
            p, k, ch = m.groups()
            if k == 'H': v = [int(x or 1) for x in (p or '1;1').split(';')]; s.r, s.c = v[0] - 1, v[1] - 1
            elif k == 'J': s.g = [[(' ', 0)] * 80 for _ in range(24)]
            elif k == 'K': s.g[s.r][s.c:] = [(' ', 0)] * (80 - s.c)
            elif k == 'm': s.a = int(p or 0)
            elif k: s.bad.append('unknown sequence ' + p + k)
            elif ch == '\r': s.c = 0
            elif ch == '\n':
                if s.r == 23: s.bad.append('scrolled'); s.g = s.g[1:] + [[(' ', 0)] * 80]
                else: s.r += 1
            elif s.c > 79: s.bad.append('line wider than 80: ' + s.line(s.r)[:40])
            else: s.g[s.r][s.c] = (ch, s.a); s.c += 1
    def line(s, r): return ''.join(c for c, _ in s.g[r]).rstrip()

class Run:
    def __init__(s, conf):
        s.d = tempfile.mkdtemp(); s.conf = s.d + '/ports.conf'; open(s.conf, 'w').write(conf)
        src = open(menu, encoding='utf-8').read(); f = src[src.index('ports_ui() {'):src.index('\nyes_no() {')]
        for a, b in (("grep -q ' /cfg ' /proc/mounts", 'true'), ('/opt/vf/', repo + '/rootfs/opt/vf/'), ('/run/ports.map', s.d + '/none'), ('/opt/bcm/', repo + '/rootfs/opt/bcm/')): f = f.replace(a, b)
        open(s.d + '/ui.sh', 'w').write(f + '\nports_ui; echo "<LEFT>"\n'); m, sl = pty.openpty()
        fcntl.ioctl(sl, termios.TIOCSWINSZ, struct.pack('HHHH', 24, 80, 0, 0))
        # applets first, as in the image: awk, cut and the rest are busybox's
        os.mkdir(s.d + '/bin'); [os.symlink(bb, s.d + '/bin/' + a) for a in 'awk cut grep wc mv sh cat'.split()]
        os.symlink('/bin/true', s.d + '/bin/sync')   # save calls it once per port: slow on a busy disk
        s.p = subprocess.Popen([bb, 'sh', s.d + '/ui.sh'], stdin=sl, stdout=sl, stderr=sl, close_fds=True, env={'PATH': s.d + '/bin', 'PORTS_CONF': s.conf}); os.close(sl); s.m = m
        s.scr = Screen(); s.out = ''; s.read(0.3, 'costs host CPU')
    def busy(s):   # the shell runs, or waits for a program it started
        try: return open('/proc/%d/stat' % s.p.pid).read().rsplit(')', 1)[1].split()[0] not in 'SZ' or open('/proc/%d/task/%d/children' % (s.p.pid, s.p.pid)).read() != ''
        except OSError: return False
    def read(s, least, text=''):   # until the shell has waited for a key for 0.1 s, however slow the host is
        n = ''; t = time.time(); idle = None
        while time.time() < t + 30:
            if select.select([s.m], [], [], 0.01)[0]:
                try: d = os.read(s.m, 65536).decode()
                except OSError: break
                if not d: break
                n += d; idle = None
            elif s.busy() or text not in n: idle = None
            elif idle is None: idle = time.time()
            elif time.time() > max(t + least, idle + 0.1): break
        else: s.scr.bad.append('the shell was not idle after 30 s')
        s.scr.feed(n); s.out += n; return len(n)
    def key(s, k): os.write(s.m, k.encode()); return s.read(1.5 if k == ESC else 0.05)   # a lone Esc: read -t 1

keys = [('up, first row', UP), ('down', DOWN), ('down', 'j'), ('Space', ' '), ('unknown key', 'x'), ('Enter', '\r'), ('down', DOWN), ('Space', ' '), ('Space back', ' '),
        ('save', 's'), ('down', DOWN), ('save again', 's'), ('Space', ' '), ('all transparent', 't'), ('all transparent again', 't'), ('all vf', 'v'), ('all transparent', 't'), ('save', 'S'), ('all vf', 'V')] \
       + [('down', DOWN)] * 9 + [('down, last row', DOWN), ('down, last row', '\x1bOB'), ('up', '\x1bOA'), ('up', 'k'), ('other escape', '\x1b[C'), ('save', 's'), ('Space', ' ')]
noop = {'up, first row', 'unknown key', 'Enter', 'down, last row', 'other escape', 'all transparent again'}
first = 'ge-0/0/3 transparent\n'; fail = []
if 'MENU' in os.environ: r = Run(first); print('draw', len(r.out)); [print('%-22s %5d B %5.2f s' % (n, b, b / 960)) for n, b in ((n, r.key(k)) for n, k in keys)]; r.p.kill(); sys.exit()

def session(ref):
    r = Run(first); start = len(r.out); res = []
    for n, k in keys:
        b = r.key(k)
        if ref: r.key(FF)
        res.append((n, b, [row[:] for row in r.scr.g]))
    return r, start, res
def leaving(how, want_conf, rowtext):   # from two changed rows: what each way out does
    r = Run(first); r.key(' '); r.key(DOWN); r.key(' '); g = [x[:] for x in r.scr.g]; out = []
    r.key(ESC if how == 'esc' else 'q')
    if 'Unsaved changes' not in r.scr.line(22): out.append(how + ': no prompt in row 23')
    r.key({'esc': 'z'}.get(how, how))
    if how == 'esc':
        if r.scr.g != g: out.append('another key at the prompt: the screen is not as before')
        r.key(' '); r.key(UP); r.key(' '); r.key(ESC)
    if '<LEFT>' not in r.scr.line(22): out.append(how + ': the menu does not go on in row 23: ' + repr(r.scr.line(22)))
    if rowtext not in r.scr.line(21): out.append(how + ': message row: ' + repr(r.scr.line(21)))
    c = open(r.conf).read()
    if sorted(c.split('\n')) != sorted(want_conf.split('\n')): out.append(how + ': ports.conf is ' + repr(c))
    return out + r.scr.bad
with ThreadPoolExecutor(5) as ex:
    A, B = ex.submit(session, False), ex.submit(session, True)
    L = [ex.submit(leaving, *x) for x in (('s', 'ge-0/0/0 transparent\nge-0/0/1 transparent\n' + first, 'Saved.'), ('d', first, ''), ('esc', first, ''))]
    (a, start, ra), (b, _, rb) = A.result(), B.result()
    for x in L: fail += x.result()
print('first drawing: %d B, %.2f s at 9600 baud' % (start, start / 960))
for i, ((n, nb, g), (_, _, h)) in enumerate(zip(ra, rb)):
    bad = []
    if g != h: bad += ['differs from a full drawing in row %d' % (r + 1) for r in range(24) if g[r] != h[r]]
    if n in noop and nb: bad.append('sends something')
    if n in ('down', 'up') and not 0 < nb <= 110: bad.append('an arrow key should cost two rows')
    print('%-22s %5d B %5.2f s %s' % (n, nb, nb / 960, '; '.join(bad))); fail += bad
fail += a.scr.bad + b.scr.bad; a.p.kill(); b.p.kill()
print('\n'.join(a.scr.line(r) for r in range(24)))
print('PASS' if not fail else 'FAIL: ' + '; '.join(fail)); sys.exit(bool(fail))
