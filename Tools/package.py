"""Assemble a minimal sideload package from a verified iOS ARM64 build."""
from pathlib import Path
import hashlib, plistlib, struct, zipfile, os

root = Path(__file__).resolve().parent.parent
app = root / 'Rillcut'
exe = root / '.build/local/Rillcut'
binary = exe.read_bytes()
magic,cpu,subtype,mode,ncmds,size,flags,reserved = struct.unpack_from('<8I',binary)
assert (magic,cpu,mode)==(0xfeedfacf,0x100000c,2)
offset = 32
commands = []
dylibs = []
for i in range(ncmds):
    cmd,n = struct.unpack_from('<II',binary,offset)
    assert n >= 8 and n % 8 == 0 and n+offset <= size+32
    commands.append(cmd)
    if cmd == 0x32:
        assert struct.unpack_from('<III',binary,offset+8) == (2,0x110400,0x1b0000)
    if cmd in (0xc,0x80000018,0x8000001f):
        pos = struct.unpack_from('<I',binary,offset+8)[0]+offset
        name = binary[pos:binary.index(0,pos)].decode()
        assert name.startswith(('/usr/lib/','/System/Library/Frameworks/','@rpath/libswift')),name
        dylibs.append(name)
    offset += n
assert offset == size+32 and 0x32 in commands and 0x80000028 in commands and 0x1d not in commands
assert flags & 0x200000 and flags & 1
assert not any(p in binary for p in (b'/Users/',b'/home/',b'/mnt/c/',b'C:' + bytes([92]) + b'Users' + bytes([92])))
print('iOS arm64 min 17.4 SDK 27.0,',len(dylibs),'system dependencies, unsigned')
info = plistlib.loads((app/'Info.plist').read_bytes())
icons = ['AppIcon20x20','AppIcon29x29','AppIcon40x40','AppIcon60x60']
info.update(CFBundleExecutable='Rillcut',CFBundleIdentifier='studio.rillcut.editor',
            CFBundleName='Rillcut',CFBundleShortVersionString='1.0.0',CFBundleVersion='1',
            CFBundleSupportedPlatforms=['iPhoneOS'],UIDeviceFamily=[1],
            MinimumOSVersion='17.4',UIRequiredDeviceCapabilities=['arm64'],
            DTPlatformName='iphoneos',DTSDKName='iphoneos27.0',
            CFBundleIconFiles=icons,CFBundleIcons={'CFBundlePrimaryIcon':{'CFBundleIconFiles':icons,'UIPrerenderedIcon':False}},
            UILaunchScreen={})
files = {'Rillcut':binary,'Info.plist':plistlib.dumps(info,fmt=plistlib.FMT_BINARY),'PkgInfo':b'APPL????',
         'Covers.png':(app/'Covers.png').read_bytes(),'PrivacyInfo.xcprivacy':(app/'PrivacyInfo.xcprivacy').read_bytes()}
assert b'$(' not in files['Info.plist']
for icon in icons:
    for scale in [2,3]:
        filename = f'{icon}@{scale}x.png'
        img = (root/'Tools/AppIcons'/filename).read_bytes()
        edge = int(icon[7:].split('x')[0])*scale
        assert struct.unpack_from('>II',img,16)==(edge,edge) and img[25]==2
        files[filename] = img
out = root/'out'
out.mkdir(exist_ok=True)
target = out / 'Rillcut-1.0.0-1.ipa'
temp = out / 'Rillcut.zip.new'
with zipfile.ZipFile(temp,'w',compression=zipfile.ZIP_DEFLATED,compresslevel=9) as z:
    for path,data in files.items():
        f = zipfile.ZipInfo('Payload/Rillcut.app/'+path,(2026,1,1,0,0,0))
        f.create_system = 3
        f.external_attr = (0o100755 if path=='Rillcut' else 0o100644)<<16
        f.compress_type = zipfile.ZIP_DEFLATED
        z.writestr(f,data)
with zipfile.ZipFile(temp) as z:
    assert z.testzip() is None
    assert z.getinfo('Payload/Rillcut.app/Rillcut').external_attr>>16 == 0o100755
os.replace(temp,target)
print(target.name,target.stat().st_size,hashlib.sha256(target.read_bytes()).hexdigest())
