# Every emoticon Zalo can react with, in the manner of each of the thirteen sets. Own drawings:
# a body of the set, and on it an expression put together from the same few eyes, mouths and hands.
# zalo.py <folder>   writes z_<set>_<number>.png; the numbers are Zalo's own order of its emoticons.
import sys, math, os, numpy as np, cv2
from PIL import Image
sys.path.insert(0,os.path.dirname(os.path.abspath(__file__)))
import more as M
from sets import *
HERE=os.path.dirname(os.path.abspath(__file__))
BUNDLE=os.environ.get('FB_BUNDLE','/home/claude/facebook-pv/resources/bundle')   # the seven moving faces of each set, from Facebook VN
def caught(body,**k): return dict(body=body,**k)
M.critter=caught
A2=lambda s:(lambda a:Image.fromarray(np.dstack([a[...,2],a[...,1],a[...,0],a[...,3]]),'RGBa').convert('RGBA'))(arr(s))
def from_pil(c,im): a=np.array(im.convert('RGBa')); put(c,np.dstack([a[...,2],a[...,1],a[...,0],a[...,3]]))

# ------------------------------------------------------------------ bodies
def gloss(c,path,x=-42,y=-76,a=34,b=15,r=-.55): blurred(c,lambda k:fill(k,lambda k:ell(k,x,y,a,b,r),white(.95)),5,path)
CP={'love':(('FFD3DF','FF9DB8','FF6F98','F04A7C'),'B0104A'),'red':(('FFC08A','FF7A3C','F0402A','CE1E1C'),'7A0408'),'blue':(('E2F3FF','A5D4FF','62A8FB','3C80EC'),'10408A'),'green':(('F6FFB4','D6EE6A','9CCB3E','6FA62A'),'3A6A08'),'soot':(('8A8F9A','5A5F6A','383C46','24272F'),'000000')}
CY=(('FFF4A3','FFD23E','FFA421','FB8416'),'E05A00')
def candy(c,m):
    q,d=CP.get(m,CY); fill(c,disc,rad(-40,-52,6,6,16,R*1.2,*[(o,h,1) for o,h in zip((0,.42,.8,1),q)])); inner(c,disc,d,.55,-8,-14,14); inner(c,disc,'FFFFFF',.5,7,12,7)
    blurred(c,lambda k:fill(k,lambda k:ell(k,0,84,70,26),col('FFE98A' if m not in CP else q[0],.6)),13,disc); gloss(c,disc)
MB=lambda k:(k.new_path(),k.move_to(0,-108),k.curve_to(74,-108,116,-54,116,12),k.curve_to(116,76,66,106,0,106),k.curve_to(-66,106,-116,76,-116,12),k.curve_to(-116,-54,-74,-108,0,-108),k.close_path())
MP={'love':('FFDCE8','FFB4CE','FF8DB2','D8246A'),'care':('FFF0D0','FFDCA0','FFC47C','E08A3C'),'haha':('FFF7B0','FFE664','FFD03A','E09A10'),'wow':('D8FBEF','9DEFD6','66DCC0','1FA58A'),'blue':('D6ECFF','A2D2FF','74B6FF','2C78D8'),'red':('FFB9A8','FF8570','FA5C50','B81E24'),'green':('E8FAC0','C4E882','98CC54','4E8A1C'),'soot':('9A98A8','6A6878','46445A','1C1A2C')}
def mochi(c,m):
    t,md,l,e=MP.get(m,MP['haha']); fill(c,MB,lin(0,-108,0,106,(0,t,1),(.55,md,1),(1,l,1))); inner(c,MB,e,.55,0,-12,11); inner(c,MB,'FFFFFF',.7,0,9,7); gloss(c,MB,-46,-72,22,10,-.5)
EP={'love':('FFC0D0','FF7A9C','F0406E','9A0030'),'red':('F23A3A','FF6A3C','FFB04A','B01818'),'blue':('C8E8FF','7EBEFF','4A8CF4','123E9A'),'green':('F2FFA0','C2E45A','86BC3A','3A7008'),'soot':('80869A','4C5264','2C3040','000000')}
def classic(c,m):
    if m in EP: t,md,l,e=EP[m]; q=lin(-50,-R,50,R,(0,t,1),(.45,md,1),(1,l,1))
    else: e='F0602A'; q=lin(-50,-R,50,R,(0,'FFF08A',1),(.4,'FFD552',1),(.75,'FFAE4A',1),(1,'FF8A52',1))
    fill(c,disc,q); inner(c,disc,e,.42,-5,-11,15); inner(c,disc,'FFFFFF',.42,5,10,9); blurred(c,lambda k:fill(k,lambda k:ell(k,-34,-62,46,26,-.5),white(.42)),15,disc)
HD=lambda k:(k.new_path(),k.move_to(-104,-104),k.curve_to(-96,-116,-84,-112,-50,-82),k.curve_to(-18,-92,18,-92,50,-82),k.curve_to(84,-112,96,-116,104,-104),k.curve_to(112,-70,116,-30,116,12),k.curve_to(116,74,64,104,0,104),k.curve_to(-64,104,-116,74,-116,12),k.curve_to(-116,-30,-112,-70,-104,-104),k.close_path())
KP={'love':('FFD8E4','FF9CBC','D03A72'),'wow':('F4F0FF','CFC4F0','7A62C0'),'blue':('DCEBFA','A4C4E8','3C6CB0'),'red':('FFB48E','F2563E','8E1410'),'green':('E4F4B0','A8CC64','4A7A18'),'soot':('8A8496','4E485C','1A1626')}
def cat(c,m):
    t,l,e=KP.get(m,('FFDFA6','FFB65C','C8681A')); fill(c,HD,lin(0,-110,0,104,(0,t,1),(1,l,1)))
    for s in(-1,1): fill(c,lambda k:(k.new_path(),k.move_to(s*92,-88),k.curve_to(s*82,-86,s*70,-78,s*62,-68),k.curve_to(s*78,-62,s*88,-54,s*97,-46),k.curve_to(s*97,-62,s*96,-78,s*92,-88),k.close_path()),col('FF9DB4',.9))
    inner(c,HD,e,.55,-4,-13,12); inner(c,HD,'FFFFFF',.7,4,9,7)
    for x in(-20,0,20): line(c,lambda k:(k.new_path(),k.move_to(x,-80),k.line_to(x*.8,-58 if x else -52)),8,col(e,.55))
    for s in(-1,1):
        for d in(0,14): line(c,lambda k:(k.new_path(),k.move_to(s*92,18+d),k.line_to(s*120,14+d*1.5)),4,col('3A2430',.55))
MOODS={'blue':'sad','red':'angry','green':'haha','soot':'sad'}
def animal(spec):      # the sets that were one animal in seven moods
    def body(c,m):
        spec['body'](c,MOODS.get(m,m) if MOODS.get(m,m) in('love','care','haha','wow','sad','angry') else 'haha')
        if m in('soot','green'):
            a=arr(c.get_target()).astype('float32'); al=a[...,3:]/255; g=a[...,:3].mean(2,keepdims=True); tint=np.array([96,86,84] if m=='soot' else [96,222,176],'float32')/255   # BGR
            a[...,:3]=np.clip(g*tint*(1.25 if m=='soot' else 1.12),0,255*al); s,k=new(); c.save(); c.identity_matrix(); c.set_operator(C.OPERATOR_CLEAR); c.paint(); c.restore(); put(c,a.astype('uint8'))
    return body
YE=('FFE98A','F6A92E','B4600A')
BUN,BEA,STA,GHO=M.bunny(),M.bear(),M.star(),M.ghost()
def s_body(c,m):       # the sticker's flat disc
    f,s2={'love':('FF9CBC','F4709A'),'blue':('7EC4FF','4A98F0'),'red':('FF6A48','E8382A'),'green':('C4E45A','96C034'),'soot':('5A5E6C','3C404C')}.get(m,('FFD23A','FFAE1E')); b=lambda k:circ(k,0,0,98); shadow(c,b,'000000',.35,5,5,stroke=40); line(c,b,40,W); fill(c,b,col(f)); c.save(); b(c); c.clip()
    c.push_group(); c.set_source_rgba(*col(s2)); c.paint(); c.set_operator(C.OPERATOR_CLEAR); c.new_path(); c.arc(-16,-20,104,0,2*PI); c.fill(); c.pop_group_to_source(); c.paint(); c.restore(); line(c,b,9,col('1E1A2A')); fill(c,lambda k:ell(k,-46,-60,17,9,-.7),white(.95))
NC={'love':'FF5AA0','blue':'4AA8FF','red':'FF4A3A','green':'8AF04A','soot':'A8A8C8','wow':'3AF0D0','care':'FFB03A'}
def G(c,q,h,w=8,a=1):
    for sig,ww,al in((12,w*2.0,.6),(5,w*1.4,.8)): blurred(c,lambda k:line(k,q,ww,col(h,al*a)),sig)
    line(c,q,w,col(h)); line(c,q,w*.42,white(.95))
def n_body(c,m): fill(c,disc,rad(0,0,10,0,0,R,(0,'1A1430',.96),(1,'0C0A18',.96))); G(c,lambda k:circ(k,0,0,R-15),NC.get(m,'FFE24A'),7)
def gemmed():
    d=BUNDLE+'/face_11_'
    y=cv2.imread(d+'care_base@3x.png',-1); f=y[...,:3].astype(int); hole=((f[...,0]>f[...,2]-10)&(y[...,3]>200)).astype('uint8'); hole[:52]=0; hole[118:]=0; hole[:,:44]=0; hole[:,222:]=0; hole=cv2.dilate(hole,np.ones((9,9)))
    y[...,:3]=cv2.inpaint(y[...,:3],hole,7,cv2.INPAINT_TELEA); r=cv2.imread(d+'angry_base@3x.png',-1).copy()
    def hue(im,to,sat=1.0,val=1.0): h=cv2.cvtColor(im[...,:3],cv2.COLOR_BGR2HSV).astype('float32'); h[...,0]=(to+(h[...,0]-22)*.8)%180; h[...,1]*=sat; h[...,2]=np.clip(h[...,2]*val,0,255); return np.dstack([cv2.cvtColor(h.clip(0,255).astype('uint8'),cv2.COLOR_HSV2BGR),im[...,3]])
    pick={'red':hue(y,2,1.05,.98),'love':hue(y,166,.75),'blue':hue(y,104,.85),'green':hue(y,42,.95),'soot':hue(y,130,.25,.5)}
    def body(c,m):
        im=pick.get(m,y).astype('float32'); im[...,:3]*=im[...,3:]/255; put(c,im.astype('uint8'))
    return body
def facet(im):         # an object cut from stone: flat facets over its own colours
    a=np.array(im).astype('float32'); rng=np.random.RandomState(5); pts=[(x*26+rng.uniform(-10,10),y*26+rng.uniform(-10,10)) for y in range(-1,12) for x in range(-1,12)]; sd=cv2.Subdiv2D((-100,-100,500,500)); [sd.insert(p) for p in pts]; t=np.zeros((S,S),'float32')
    out=a.copy(); edge=np.zeros((S,S),'uint8')
    for q in sd.getTriangleList():
        p=q.reshape(3,2); m=np.zeros((S,S),'uint8'); cv2.fillConvexPoly(m,np.round(p).astype('int32'),255); s=(m>0)&(a[...,3]>120)
        if s.sum()<6: continue
        k=rng.uniform(.68,1.38); mean=np.median(a[s][:,:3],0); out[s,:3]=np.clip((a[s][:,:3]*.55+mean*.45)*k+(38 if k>1.22 else 0),0,255); cv2.polylines(edge,[np.round(p*8).astype('int32')],True,255,1,cv2.LINE_AA,3)
    e=(edge.astype('float32')/255*.42*(a[...,3]/255))[...,None]; out[...,:3]=out[...,:3]*(1-e)+255*e; return Image.fromarray(out.clip(0,255).astype('uint8'))
def hats():
    d=BUNDLE+'/face_'; t=Image.open(d+'12_sad_base@3x.png').convert('RGBA'); a=np.array(t); m=np.zeros((S,S),'uint8')
    cv2.fillPoly(m,[np.array([(0,0),(263,0),(263,108),(250,112),(236,98),(200,86),(160,80),(120,80),(78,86),(46,98),(28,112),(14,112),(0,100)],'int32')],255); f=a.astype(int); m[(f[...,1]>f[...,0]*.62)&(np.arange(S)[:,None]>72)]=0; m=cv2.morphologyEx(m,cv2.MORPH_OPEN,np.ones((3,3))); a[...,3]=np.minimum(a[...,3],cv2.GaussianBlur(m,(0,0),.8)); tet=Image.new('RGBA',(S,S)); _t=Image.fromarray(a).resize((236,252),Image.LANCZOS); tet.paste(_t,(14,2),_t)
    n=np.array(Image.open(d+'13_haha_base@3x.png').convert('RGBA')); return tet,n
TET,_n=hats()
def noelhat():
    a=_n.copy(); f=a.astype(int); y=np.arange(S)[:,None]*np.ones((1,S)); red=(f[...,0]>f[...,1]+55)&(f[...,1]<110); wht=(abs(f[...,0]-f[...,2])<50)&(f[...,0]>150); k=((red|wht)&(y<128)&(a[...,3]>60)).astype('uint8'); k=cv2.morphologyEx(k,cv2.MORPH_CLOSE,np.ones((5,5))); n,l,st,_=cv2.connectedComponentsWithStats(k); k=(l==1+np.argmax(st[1:,4])).astype('uint8')*255; a[...,3]=np.minimum(a[...,3],cv2.GaussianBlur(k,(0,0),.8)); return Image.fromarray(a)
NOEL=noelhat()
GEM=gemmed()
SETS=[dict(n=1,body=candy,clip=disc,ink='4A2012',dy=0,ex=40,s=1,kind='soft'),dict(n=2,body=mochi,clip=MB,ink='4B2E4F',dy=0,ex=39,s=.95,kind='soft'),dict(n=3,body=classic,clip=disc,ink='1B2743',dy=0,ex=41,s=1,kind='soft'),
 dict(n=4,body=cat,clip=HD,ink='3A2430',dy=8,ex=42,s=.92,kind='soft'),dict(n=5,body=animal(BUN),clip=BUN['clip'],ink='3A2430',dy=28,ex=40,s=.86,kind='soft'),dict(n=6,body=animal(BEA),clip=BEA['clip'],ink='3A2430',dy=8,ex=42,s=.92,kind='soft'),
 dict(n=7,body=animal(STA),clip=STA['clip'],ink='4B2430',dy=8,ex=38,s=.74,kind='soft'),dict(n=8,body=animal(GHO),clip=GHO['clip'],ink='3E3560',dy=-6,ex=39,s=.88,kind='soft'),dict(n=9,body=s_body,clip=lambda k:circ(k,0,0,98),ink='1E1A2A',dy=0,ex=40,s=.84,kind='flat'),
 dict(n=10,body=n_body,clip=disc,ink='FFE24A',dy=0,ex=40,s=.84,kind='neon'),dict(n=11,body=GEM,clip=disc,ink='32188A',dy=0,ex=40,s=.92,kind='gem'),dict(n=12,body=candy,clip=disc,ink='4A2012',dy=30,ex=40,s=.82,kind='soft',hat='tet'),dict(n=13,body=candy,clip=disc,ink='4A2012',dy=30,ex=40,s=.82,kind='soft',hat='noel')]
exec(open(HERE+'/parts.py').read())
if __name__=='__main__':
    out=sys.argv[1]; os.makedirs(out,exist_ok=True); only=[int(x) for x in sys.argv[2].split(',')] if len(sys.argv)>2 and sys.argv[2] else range(1,14); nums=[int(x) for x in sys.argv[3].split(',')] if len(sys.argv)>3 else sorted(E)
    for t in SETS:
        if t['n'] in only:
            for i in nums: make(t,i).save(f"{out}/z_{t['n']}_{i}.png")
