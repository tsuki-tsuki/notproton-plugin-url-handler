"""Real universal bootstrap + native listener through dyld and FEX-style late loading.
Set NP_URL_TEST_NPLOAD_SOURCE to NotProton/plugin-host/npload.c to test its loader.
"""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import time

binary = Path('build/url-handler').resolve()
library = Path('build/url-handler.dylib').resolve()
def wait_for(predicate):
    deadline = time.monotonic() + 8
    while time.monotonic() < deadline:
        if predicate(): return
        time.sleep(0.05)
    raise AssertionError('condition timed out')

with tempfile.TemporaryDirectory(prefix='npurl-inject-', dir='/private/tmp') as tmp:
    work = Path(tmp)
    source = work / 'wine.c'
    source.write_text(r'''
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/wait.h>
extern char **environ;
int main(int argc, char **argv) {
    if (argc > 1 && !strcmp(argv[1], "start.exe")) {
        for(char **e=environ; *e; ++e)
            if(!strncmp(*e,"DYLD_",5) || !strncmp(*e,"STEAM_DYLD_",11) ||
               !strncmp(*e,"NOTPROTON_PLUGIN_",17) || !strncmp(*e,"NOTPROTON_OVERLAY_",18) ||
               !strncmp(*e,"NP_URL_PLUGIN=",14) || !strncmp(*e,"WINEDLLPATH=",12)) return 8;
        FILE *f=fopen(getenv("DELIVERED"),"w");if(!f)return 9;
        fprintf(f,"%s\n%s\n%s\n",getenv("WINEPREFIX"),argv[1],argv[2]);fclose(f);return 0;
    }
    if (argc > 1) {
        void *h=dlopen(argv[1],RTLD_NOW);if(!h)return 2;
        int (*init)(void)=dlsym(h,"__wine_unix_lib_init");if(init && init())return 3;
    }
    if(getenv("EXPECT_PLUGIN") && !getenv("NP_URL_PLUGIN"))return 7;
    sleep(1);int status;
    if(waitpid(-1,&status,WNOHANG)>0)return 10; /* No unreaped attachment helpers. */
    sleep(59);return 0;
}
''')
    npload = None
    if os.environ.get('NP_URL_TEST_NPLOAD_SOURCE'):
        npload = work / 'npload.so'
        subprocess.run(['cc', '-arch', 'arm64', '-arch', 'x86_64', '-dynamiclib',
                        os.environ['NP_URL_TEST_NPLOAD_SOURCE'], '-o', npload], check=True)
    for arch, suffix in [('arm64', 'aarch64-unix/wine.app/Contents/MacOS/wine'),
                         ('x86_64', 'x86_64-unix/wine')]:
        runner = work / ('runner ' + arch)
        loader = runner / 'lib/wine' / suffix
        loader.parent.mkdir(parents=True)
        subprocess.run(['cc', '-arch', arch, str(source), '-o', loader], check=True)
        for mode in ('dyld', 'late'):
            root = work / f'plugin {arch} {mode}'
            root.mkdir()
            shutil.copy2(binary, root / 'url-handler')
            shutil.copy2(library, root / 'url-handler.dylib')
            prefix = root / '42/pfx'; prefix.mkdir(parents=True)
            (root / 'routes.json').write_text(json.dumps({'example-login': dict(appID='42', launchID='42', launchOnDemand=False)}))
            env = {k:v for k,v in os.environ.items() if not k.startswith(('DYLD_', 'NOTPROTON_', 'STEAM_', 'NP_URL_'))}
            env.update(CX_ROOT=str(runner), WINEPREFIX=str(prefix), DELIVERED=str(root / 'delivered'),
                       WINESERVER='/original/server', WINEDLLPATH='/game/dlls',
                       NOTPROTON_PLUGIN_LIBS=str(root / 'url-handler.dylib'), NOTPROTON_PLUGIN_DLLS='game DLLs',
                       NOTPROTON_PLUGIN_PATCHES='game patches', NOTPROTON_OVERLAY_SHIM='/overlay.dylib',
                       STEAM_DYLD_INSERT_LIBRARIES='/steam-overlay.dylib')
            if mode == 'dyld': env['DYLD_INSERT_LIBRARIES'] = str(root / 'url-handler.dylib')
            command = [str(loader)] + ([str(npload or root / 'url-handler.dylib')] if mode == 'late' else [])
            processes = []
            def registrations(): return list((root / 'sessions').glob('42.*'))
            try:
                disabled = subprocess.Popen(command, env=env); processes.append(disabled)
                time.sleep(0.3)
                assert not registrations(), 'disabled plugin started listener'
                disabled.terminate(); disabled.wait(timeout=3)
                env['NP_URL_PLUGIN'] = '1'
                env['EXPECT_PLUGIN'] = '1'
                first = subprocess.Popen(command, env=env); processes.append(first)
                wait_for(lambda: len(registrations()) == 1)
                second = subprocess.Popen(command, env=env); processes.append(second)
                time.sleep(1.4)
                assert second.poll() is None, "exited attachment helper was not reaped"
                assert len(registrations()) == 1
                first.terminate(); first.wait(timeout=3)
                callback = 'example-login://callback/path?code=a%26b&quote=%22x%22'
                subprocess.run([binary, '--deliver', callback], env=dict(os.environ, NP_URL_ROOT=str(root)), check=True, timeout=5)
                wait_for(lambda: (root / 'delivered').exists())
                assert (root / 'delivered').read_text().splitlines() == [str(prefix), 'start.exe', callback]
                second.terminate(); second.wait(timeout=3)
                wait_for(lambda: not registrations())
                print(f'PASS {arch} {mode}: opt-in, singleton, owner handoff, exact URL, clean child, cleanup', flush=True)
            finally:
                for process in processes:
                    if process.poll() is None: process.terminate()
                    process.wait(timeout=5)
