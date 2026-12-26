import sys,glob,os
from PIL import Image
d,n,o=sys.argv[1],sys.argv[2],sys.argv[3]; ids=sorted({int(f.split('_')[-1][:-4]) for f in glob.glob(f'{d}/z_{n}_*.png')}); W=12; k=112; sh=Image.new('RGB',(W*k,((len(ids)+W-1)//W)*k),(44,47,56))
for j,i in enumerate(ids): im=Image.open(f'{d}/z_{n}_{i}.png').resize((k-4,)*2,Image.LANCZOS); sh.paste(im,((j%W)*k+2,(j//W)*k+2),im)
sh.save(o)
