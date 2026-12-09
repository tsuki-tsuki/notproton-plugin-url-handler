"""Build the self-contained URL Manager installer disk image."""
from pathlib import Path
import plistlib
import re
import shutil
import subprocess

root = Path(__file__).resolve().parents[1]
version = (root / 'VERSION').read_text().strip()
if not re.fullmatch(r'(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)', version):
    raise SystemExit('VERSION must contain M.m.p')
app = root / 'build/manager-app/NotProton URL Manager.app'
info = plistlib.loads((app / 'Contents/Info.plist').read_bytes())
if info['CFBundleShortVersionString'] != version:
    raise SystemExit('App version does not match VERSION; rebuild the manager first')
subprocess.run(['codesign', '--verify', '--deep', '--strict', str(app)], check=True)
stage = root / 'build/dmg-stage'
if stage.exists():
    shutil.rmtree(stage)
stage.mkdir(parents=True)
shutil.copytree(app, stage / app.name, symlinks=True)
(stage / 'Applications').symlink_to('/Applications', target_is_directory=True)
(stage / 'Read Me.txt').write_text(
    f'NotProton URL Manager {version}\n\n'
    'Drag NotProton URL Manager.app to Applications, then open it.\n'
    'The app bundles the URL callback handler and NotProton plugin.\n'
    'Add a URL scheme, select a discovered game/prefix, then Apply changes.\n'
    'Restart Steam and affected Wine sessions after installation, then enable\n'
    'macOS URL Handler in the target game/shortcut Compatibility page.\n\n'
    'Requires macOS 14+ and NotProton 1.3.0+.\n'
    'This community build is ad-hoc signed and is not notarized.\n'
)
destination = root / f'dist/NotProton-URL-Manager-{version}.dmg'
destination.parent.mkdir(parents=True, exist_ok=True)
subprocess.run(['hdiutil', 'create', '-volname', f'NotProton URL Manager {version}',
                '-srcfolder', str(stage), '-fs', 'HFS+', '-format', 'UDZO', '-ov', str(destination)], check=True)
subprocess.run(['hdiutil', 'verify', str(destination)], check=True)
print(destination)
