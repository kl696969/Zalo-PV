#!/usr/bin/env python3
# add-icons.py <Zalo.app>: puts Packaging/icons into the app and names them in Info.plist as icons to choose from.
import glob, os, plistlib, shutil, sys
app = sys.argv[1]; here = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'icons')
names = sorted({os.path.basename(f)[:-7] for f in glob.glob(here + '/PV_*@3x.png')})
assert names
for f in glob.glob(here + '/PV_*.png'): shutil.copy(f, app)
path = os.path.join(app, 'Info.plist')
with open(path, 'rb') as f: d = plistlib.load(f)
for key in ('CFBundleIcons', 'CFBundleIcons~ipad'):
    if key in d: d[key]['CFBundleAlternateIcons'] = {n: {'CFBundleIconFiles': [n], 'UIPrerenderedIcon': False} for n in names}
with open(path, 'wb') as f: plistlib.dump(d, f, fmt=plistlib.FMT_BINARY)
print(len(names), 'icons')
