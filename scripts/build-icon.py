"""Export the source artwork to the standard macOS icon sizes."""
from pathlib import Path
import shutil
import subprocess
root = Path(__file__).resolve().parents[1]
iconset = root / 'build/URLManager.iconset'
if iconset.exists():
    shutil.rmtree(iconset)
iconset.mkdir(parents=True)
for size in (16, 32, 128, 256, 512):
    for scale in (1, 2):
        pixels = size * scale
        suffix = '@2x' if scale == 2 else ''
        destination = iconset / f'icon_{size}x{size}{suffix}.png'
        subprocess.run(['sips', '-z', str(pixels), str(pixels),
                        str(root / 'assets/URLManagerIcon.png'), '--out', str(destination)],
                       check=True, stdout=subprocess.DEVNULL)
subprocess.run(['iconutil', '-c', 'icns', str(iconset), '-o', str(root / 'build/URLManager.icns')], check=True)
