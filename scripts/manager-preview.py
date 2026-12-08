"""Create non-production fixture data for visual checks. Prints its temporary root."""
from pathlib import Path
import json, tempfile, sys
root=Path(tempfile.mkdtemp(prefix='url-manager-preview-',dir='/private/tmp'))
steam=root/'Steam';apps=steam/'steamapps';apps.mkdir(parents=True)
(apps/'libraryfolders.vdf').write_text('"libraryfolders" { "0" { "path" '+json.dumps(str(steam))+' } }')
for appid,name in [('42','DMM Game Player'),('43','Blue Archive JP'),('44','Stella Sora')]:
 (apps/f'appmanifest_{appid}.acf').write_text(f'"AppState" {{ "appid" "{appid}" "name" "{name}" }}')
 if appid!='44':(apps/f'compatdata/{appid}/pfx').mkdir(parents=True)
support=root/'notproton';bridge=support/'plugins/url-bridge';bridge.mkdir(parents=True)
if len(sys.argv)>1 and sys.argv[1]=='configured':
 routes={'dmmgameplayer':dict(appID='42',launchID='42',launchOnDemand=False,prefix=str(apps/'compatdata/42/pfx')),
         'old-launcher':dict(appID='999',launchID='999',launchOnDemand=False,prefix=str(root/'Offline/pfx'))}
 (bridge/'routes.json').write_text(json.dumps(routes))
print(root)
