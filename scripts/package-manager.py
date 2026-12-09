from pathlib import Path
import plistlib, re, shutil, subprocess
root=Path(__file__).resolve().parents[1]
version=(root/'VERSION').read_text().strip()
if not re.fullmatch(r'(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)',version):
    raise SystemExit('VERSION must contain M.m.p')
app=root/'build/manager-app/NotProton URL Manager.app'
if app.exists():shutil.rmtree(app)
mac=app/'Contents/MacOS';resources=app/'Contents/Resources/Payload'
mac.mkdir(parents=True);resources.mkdir(parents=True)
shutil.copy2(root/'build/url-manager',mac/'url-manager')
for name in ['url-handler','url-handler.dylib']:shutil.copy2(root/'build'/name,resources/name)
shutil.copy2(root/'url-handler.conf',resources/'url-handler.conf')
shutil.copy2(root/'build/URLManager.icns',app/'Contents/Resources/AppIcon.icns')
shutil.copy2(root/'build/icon/Assets.car',app/'Contents/Resources/Assets.car')
info=dict(CFBundleIdentifier='org.notproton.url-manager',CFBundleName='NotProton URL Manager',CFBundleDisplayName='NotProton URL Manager',CFBundleExecutable='url-manager',CFBundlePackageType='APPL',CFBundleShortVersionString=version,CFBundleVersion=version,LSMinimumSystemVersion='14.0',NSHighResolutionCapable=True,NSPrincipalClass='NSApplication',CFBundleIconFile='AppIcon.icns',CFBundleIconName='AppIcon')
(app/'Contents/Info.plist').write_bytes(plistlib.dumps(info))
subprocess.run(['codesign','--force','--sign','-','--identifier','org.notproton.url-manager',str(app)],check=True)
print(app)
