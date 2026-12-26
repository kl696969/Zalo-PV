#!/usr/bin/env python3
# Packs the reaction faces (own drawings) into faces.pack, which the dylib carries inside itself.
# pack.py <folder with face_*@3x.png and turn_*.webp> <folder zalo.py wrote>
import glob,io,os,struct,sys
from PIL import Image
src,more=sys.argv[1:3]; here=os.path.dirname(os.path.abspath(__file__)); all={}
def webp(f,side=0,q=88):
    b=io.BytesIO(); i=Image.open(f).convert('RGBA'); i=i.resize((side,side),Image.LANCZOS) if side else i; i.save(b,'WEBP',quality=q,alpha_quality=85,method=6); return b.getvalue()
for f in sorted(glob.glob(src+'/face_*@3x.png')): all[os.path.basename(f)[5:-7]]=webp(f)
for f in sorted(glob.glob(src+'/petal_*@3x.png')): all[os.path.basename(f)[:-7]]=webp(f,0,90)
for f in sorted(glob.glob(src+'/turn_*.webp')): all[os.path.basename(f)[:-5]]=open(f,'rb').read()
for f in sorted(glob.glob(more+'/z_*.png')): all[os.path.basename(f)[:-4]]=webp(f,156,76)
head=b''; body=b''; known={}
for n,d in all.items():      # a thing that is the same in several sets lies there once
    if d not in known: known[d]=len(body); body+=d
    head+=struct.pack('<32sII',n.encode(),known[d],len(d))
open(here+'/faces.pack','wb').write(b'PVA1'+struct.pack('<I',len(all))+head+body); print(len(all),len(known),len(head)+len(body)+8)
