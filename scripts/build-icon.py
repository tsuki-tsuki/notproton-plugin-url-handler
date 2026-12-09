"""Compile native macOS icon assets and the backward-compatible ICNS rendition."""
from pathlib import Path
import shutil
import subprocess
root = Path(__file__).resolve().parents[1]
output = root / 'build/icon'
if output.exists():
    shutil.rmtree(output)
output.mkdir(parents=True)
subprocess.run(['xcrun', 'actool', str(root / 'assets/AppIcon.icon'),
                '--compile', str(output), '--platform', 'macosx',
                '--minimum-deployment-target', '14.0', '--app-icon', 'AppIcon',
                '--output-partial-info-plist', str(output / 'partial.plist')], check=True)
shutil.copy2(output / 'AppIcon.icns', root / 'build/URLManager.icns')
