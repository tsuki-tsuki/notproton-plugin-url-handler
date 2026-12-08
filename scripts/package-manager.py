from pathlib import Path
import plistlib, shutil, subprocess
root=Path(__file__).resolve().parents[1]
app=root/'build/manager-app/NotProton URL Manager.app'
if app.exists():shutil.rmtree(app)
mac=app/'Contents/MacOS';resources=app/'Contents/Resources/Payload'
mac.mkdir(parents=True);resources.mkdir(parents=True)
shutil.copy2(root/'build/url-manager',mac/'url-manager')
for name in ['url-handler','url-handler.dylib']:shutil.copy2(root/'build'/name,resources/name)
shutil.copy2(root/'url-handler.conf',resources/'url-handler.conf')
info=dict(CFBundleIdentifier='org.notproton.url-manager',CFBundleName='NotProton URL Manager',CFBundleDisplayName='NotProton URL Manager',CFBundleExecutable='url-manager',CFBundlePackageType='APPL',CFBundleShortVersionString='1.0.0',CFBundleVersion='1',LSMinimumSystemVersion='14.0',NSHighResolutionCapable=True,NSPrincipalClass='NSApplication')
(app/'Contents/Info.plist').write_bytes(plistlib.dumps(info))
subprocess.run(['codesign','--force','--sign','-','--identifier','org.notproton.url-manager',str(app)],check=True)
print(app)
