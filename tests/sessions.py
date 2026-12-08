"""Two Wine processes in one prefix must share a listener until the last exits."""
import json
import os
from pathlib import Path
import subprocess
import tempfile
import time

binary = Path('build/url-handler').resolve()
def wait_for(predicate):
    deadline = time.monotonic() + 8
    while time.monotonic() < deadline:
        if predicate(): return
        time.sleep(0.05)
    raise AssertionError('condition timed out')

with tempfile.TemporaryDirectory(prefix='npurl-session-', dir='/private/tmp') as tmp:
    root = Path(tmp)
    prefix = root / '42/pfx'
    prefix.mkdir(parents=True)
    (root / 'routes.json').write_text(json.dumps({'example-login': dict(appID='42', launchID='42', launchOnDemand=False)}))
    loader = root / 'wine'
    loader.write_text('#!/bin/sh\nprintf "%s\\n" "$WINEPREFIX" "$@" > "$NP_URL_ROOT/delivered"\n')
    loader.chmod(0o755)
    env = dict(os.environ, NP_URL_ROOT=str(root))
    parents = [subprocess.Popen(['/bin/sleep', '60']) for _ in range(2)]
    helpers = []
    def registrations(): return list((root / 'sessions').glob('42.*'))
    try:
        for parent in parents:
            helpers.append(subprocess.Popen([binary, str(parent.pid), loader, prefix], env=env))
            wait_for(lambda: bool(registrations()))
        time.sleep(0.5)
        assert len(registrations()) == 1, 'duplicate Wine process created competing listeners'
        callback = 'example-login://callback/path?code=a%26b&quoted=%22x%22'
        subprocess.run([binary, '--deliver', callback], env=env, check=True, timeout=5)
        wait_for(lambda: (root / 'delivered').exists())
        assert (root / 'delivered').read_text().splitlines() == [str(prefix), 'start.exe', callback]
        parents[0].terminate(); parents[0].wait(timeout=3)
        time.sleep(1)
        assert len(registrations()) == 1, 'listener stopped while another Wine process was alive'
        subprocess.run([binary, '--deliver', callback], env=env, check=True, timeout=5)
        parents[1].terminate(); parents[1].wait(timeout=3)
        wait_for(lambda: not registrations())
        for helper in helpers: assert helper.wait(timeout=5) == 0
        print('Shared listener, exact callback, owner handoff and final cleanup passed')
    finally:
        for process in parents + helpers:
            if process.poll() is None: process.terminate()
            process.wait(timeout=5)
