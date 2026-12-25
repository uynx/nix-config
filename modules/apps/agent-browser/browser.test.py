import os
from pathlib import Path
import re
import subprocess
import tempfile
import time
import unittest

STUBS = {
    'sudo': '#!/bin/sh\n[ "$1" = -E ] && shift\nexec "$@"\n',
    'ip': '#!/bin/sh\nif [ "$1" = link ]; then [ "$VPN" = on ]; exit; fi\nshift 3\nNETNS=1 exec "$@"\n',
    'wg': '#!/bin/sh\nprintf "key\\t%s\\n" "$HS"\n',
    'runuser': '#!/bin/sh\nwhile [ "$1" != -- ]; do shift; done\nshift\nexec "$@"\n',
    'systemctl': '#!/bin/sh\necho "systemctl $*" >> "$TRACE"\n[ "$2" != is-active ] || [ "$4" = "$ACTIVE" ]\n',
    'flock': '#!/bin/sh\necho "flock $*" >> "$TRACE"\n',
    'python3': '#!/bin/sh\necho "python3 netns=${NETNS:-0} $*" >> "$TRACE"\n',
}


def wrapper(name, env):
    source = Path(__file__).with_name('default.nix').read_text()
    body = re.search(r'writeShellScriptBin "%s" \'\'(.*?)\'\';' % name, source, re.S).group(1)
    body = re.sub(r'\$\{[^}]*\}/bin/', '', body).replace('/run/wrappers/bin/', '').replace("''$", '$')
    with tempfile.TemporaryDirectory() as folder:
        root = Path(folder)
        for stub, text in STUBS.items():
            (root / stub).write_text(text)
            (root / stub).chmod(0o755)
        env = dict(os.environ, TRACE=str(root / 'trace'), PATH=folder + ':' + os.environ['PATH'], **env)
        subprocess.run(['sh', '-c', body, name, 'run', 'x.py'], env=env, check=True)
        return (root / 'trace').read_text().splitlines()


def browse(vpn, handshake_age, active=''):
    return wrapper('assistant-browser', {
        'VPN': vpn, 'ACTIVE': active, 'HS': str(int(time.time()) - handshake_age if handshake_age is not None else 0)})


def install(root, *triples):
    script = Path(__file__).with_name('_install-extensions.sh')
    subprocess.run(['sh', str(script), str(root), *map(str, triples)], check=True)


class InstallExtensionsTest(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.TemporaryDirectory()
        self.root = Path(self.folder.name) / 'ext'
        self.src = Path(self.folder.name) / 'src'
        self.src.mkdir()
        (self.src / 'manifest.json').write_text('{}')
        self.src.chmod(0o555)

    def tearDown(self):
        self.src.chmod(0o755)
        self.folder.cleanup()

    def test_copies_a_writable_version_folder(self):
        install(self.root, 'abc', '1.0', self.src)
        dest = self.root / 'abc' / '1.0'
        self.assertTrue((dest / 'manifest.json').is_file())
        (dest / '_metadata').mkdir()

    def test_keeps_an_installed_version_and_what_chromium_wrote(self):
        install(self.root, 'abc', '1.0', self.src)
        (self.root / 'abc' / '1.0' / '_metadata').mkdir()
        install(self.root, 'abc', '1.0', self.src)
        self.assertTrue((self.root / 'abc' / '1.0' / '_metadata').is_dir())

    def test_a_new_version_replaces_the_old_one(self):
        install(self.root, 'abc', '1.0', self.src)
        install(self.root, 'abc', '2.0', self.src, 'def', '3.0', self.src)
        self.assertEqual([p.name for p in (self.root / 'abc').iterdir()], ['2.0'])
        self.assertTrue((self.root / 'def' / '3.0' / 'manifest.json').is_file())

    def test_a_source_without_manifest_fails(self):
        (self.root / 'abc').mkdir(parents=True)
        with self.assertRaises(subprocess.CalledProcessError):
            install(self.root, 'abc', '1.0', self.folder.name + '/missing')


class BrowserRouteTest(unittest.TestCase):
    def test_a_running_browser_is_not_waited_on(self):
        for vpn, unit in (('on', 'personal-assistant-browser-direct'), ('off', 'personal-assistant-browser')):
            trace = browse(vpn, 30, unit)
            self.assertFalse([line for line in trace if line.startswith('flock')], trace)

    def test_live_tunnel_and_host_vpn_off_uses_the_tunnel(self):
        trace = browse('off', 30)
        self.assertIn('systemctl --user start personal-assistant-browser', trace)
        self.assertTrue(trace[-1].startswith('python3 netns=1 '))
        self.assertTrue(trace[-1].endswith('ab.py run x.py'))

    def test_host_vpn_connected_goes_direct(self):
        trace = browse('on', 30)
        self.assertIn('systemctl --user start personal-assistant-browser-direct', trace)
        self.assertTrue(trace[-1].startswith('python3 netns=0 '))

    def test_a_route_switch_waits_for_the_old_browser_to_release_the_lock(self):
        for vpn, old, new in (('on', 'personal-assistant-browser', 'personal-assistant-browser-direct'),
                              ('off', 'personal-assistant-browser-direct', 'personal-assistant-browser')):
            trace = browse(vpn, 30)
            stop, start = trace.index(f'systemctl --user stop {old}'), trace.index(f'systemctl --user start {new}')
            self.assertTrue(trace[stop + 2].startswith('flock -w 60 '))
            self.assertEqual(start, stop + 3)

    def test_dead_tunnel_goes_direct(self):
        for age in (1000, None):
            trace = browse('off', age)
            self.assertIn('systemctl --user stop personal-assistant-browser', trace)
            self.assertTrue(trace[-1].startswith('python3 netns=0 '))


class DirectTest(unittest.TestCase):
    def test_starts_the_browser_unit_before_running_the_script(self):
        trace = wrapper('assistant-browser-direct', {})
        self.assertEqual(trace[0], 'systemctl --user start personal-assistant-browser-direct')
        self.assertTrue(trace[1].startswith('python3 netns=0 '))
        self.assertTrue(trace[1].endswith('ab.py run x.py'))


if __name__ == '__main__':
    unittest.main()
