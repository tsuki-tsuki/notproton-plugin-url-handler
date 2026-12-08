"""Explicit route prefixes must disambiguate sessions sharing one AppID."""
import json, os
from pathlib import Path
import subprocess, tempfile, time
binary = Path('build/url-handler').resolve()
def wait_for(predicate):
    end=time.monotonic()+8
    while time.monotonic()<end:
        if predicate(): return
        time.sleep(.05)
    raise AssertionError('condition timed out')
with tempfile.TemporaryDirectory(prefix='npurl-prefix-',dir='/private/tmp') as tmp:
    root=Path(tmp); prefixes=[root/'one/pfx',root/'two/pfx']
    for p in prefixes:p.mkdir(parents=True)
    def route(prefix=None):
        value=dict(appID='42',launchID='42',launchOnDemand=False)
        if prefix is not None:value['prefix']=str(prefix)
        (root/'routes.json').write_text(json.dumps({'example-login':value}))
    route(prefixes[0])
    loader=root/'wine';loader.write_text('#!/bin/sh\nprintf "%s" "$WINEPREFIX" > "$NP_URL_ROOT/delivered"\n');loader.chmod(0o755)
    env=dict(os.environ,NP_URL_ROOT=str(root),STEAM_COMPAT_APP_ID='42')
    parents=[subprocess.Popen(['/bin/sleep','60']) for _ in prefixes];helpers=[]
    try:
        for parent,prefix in zip(parents,prefixes):
            helpers.append(subprocess.Popen([binary,str(parent.pid),loader,prefix],env=env))
        wait_for(lambda:len(list((root/'sessions').glob('42.*')))==2)
        for prefix in prefixes:
            route(prefix)
            (root/'delivered').unlink(missing_ok=True)
            subprocess.run([binary,'--deliver','example-login://callback'],env=env,check=True,timeout=5)
            wait_for(lambda:(root/'delivered').exists())
            assert (root/'delivered').read_text()==str(prefix)
        route(root/'missing/pfx')
        assert subprocess.run([binary,'--deliver','example-login://callback'],env=env,capture_output=True).returncode!=0
        route()
        assert subprocess.run([binary,'--deliver','example-login://callback'],env=env,capture_output=True).returncode!=0
        parents[1].terminate();parents[1].wait(timeout=3)
        wait_for(lambda:len(list((root/'sessions').glob('42.*')))==1)
        registration=next((root/'sessions').glob('42.*'))
        record=json.loads(registration.read_text());registration.write_text(record['socket'])
        subprocess.run([binary,'--deliver','example-login://legacy'],env=env,check=True,timeout=5)
        route(prefixes[0])
        assert subprocess.run([binary,'--deliver','example-login://callback'],env=env,capture_output=True).returncode!=0
        print('Exact prefix routing, no wrong-prefix fallback, ambiguity and legacy registrations passed')
    finally:
        for p in parents+helpers:
            if p.poll() is None:p.terminate()
            p.wait(timeout=5)
