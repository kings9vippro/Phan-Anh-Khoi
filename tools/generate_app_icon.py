#!/usr/bin/env python3
"""Original waveform icon; no legacy images or external dependencies."""
import json
from pathlib import Path
import struct
import zlib

root=Path(__file__).resolve().parent.parent/'ios/PhanAnhKhoi/Resources/Assets.xcassets'
icon=root/'AppIcon.appiconset';icon.mkdir(parents=True,exist_ok=True)
def chunk(kind,data):
    return struct.pack('>I',len(data))+kind+data+struct.pack('>I',zlib.crc32(kind+data)&0xffffffff)
rows=bytearray()
for y in range(1024):
    rows.append(0)
    for x in range(1024):
        color=(12,24,30)
        # Five rounded mint sound bars, a new geometric mark.
        for cx,half in ((288,90),(400,180),(512,265),(624,180),(736,90)):
            dx=abs(x-cx);dy=max(0,abs(y-512)-(half-28))
            if dx*dx+dy*dy <=28*28:
                color=(136,230,207);break
        rows.extend(color)
png=b'\x89PNG\r\n\x1a\n'+chunk(b'IHDR',struct.pack('>IIBBBBB',1024,1024,8,2,0,0,0))+chunk(b'IDAT',zlib.compress(rows,9))+chunk(b'IEND',b'')
(icon/'AppIcon.png').write_bytes(png)
(icon/'Contents.json').write_text(json.dumps({'images':[{'filename':'AppIcon.png','idiom':'universal','platform':'ios','size':'1024x1024'}],'info':{'author':'Phan Anh Khôi','version':1}},indent=2)+'\n')
(root/'Contents.json').write_text('{"info":{"author":"Phan Anh Khôi","version":1}}\n')
color=root/'LaunchBackground.colorset';color.mkdir(exist_ok=True)
(color/'Contents.json').write_text(json.dumps({'colors':[{'idiom':'universal','color':{'color-space':'srgb','components':{'red':'0.047','green':'0.094','blue':'0.118','alpha':'1.000'}}}],'info':{'author':'Phan Anh Khôi','version':1}},indent=2)+'\n')
print('Generated original opaque 1024px waveform icon and launch color')
