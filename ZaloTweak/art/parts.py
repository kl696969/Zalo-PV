# The pen, and what it can draw. Coordinates are those of a face of radius 118 round the middle.
HANDS={2:('FFEBC2','FFCB88','D07A34'),4:('FFF2DC','FFD49A','C8681A'),5:('FFFFFF','FFE0EA','D85A8C'),6:('F2C090','C98850','6A3416'),7:('FFF0C0','FFC860','D07A00'),8:('FFFFFF','E4DCF4','6A58A0'),11:('FFE98A','F2A020','8A3A9A')}
HAND=('FFE68A','FFB03C','B4600A')
def cap(k,x0,y0,x1,y1,r,r2=None):
    a=math.atan2(y1-y0,x1-x0); r2=r2 or r; k.new_sub_path(); k.arc(x0,y0,r,a+PI/2,a+1.5*PI); k.arc(x1,y1,r2,a-PI/2,a+PI/2); k.close_path()
def poly(k,pts,q=6):
    n=len(pts); k.new_sub_path()
    for i in range(n):
        x,y=pts[i]; xa,ya=pts[i-1]; xb,yb=pts[(i+1)%n]; la=math.hypot(xa-x,ya-y) or 1; lb=math.hypot(xb-x,yb-y) or 1; m=min(q,la/2.2,lb/2.2); a=(x+(xa-x)*m/la,y+(ya-y)*m/la); b=(x+(xb-x)*m/lb,y+(yb-y)*m/lb)
        (k.line_to if i else k.move_to)(*a); k.curve_to(x+(a[0]-x)*.4,y+(a[1]-y)*.4,x+(b[0]-x)*.4,y+(b[1]-y)*.4,*b)
    k.close_path()
def at(x,y,r,s,q): return lambda k:(k.save(),k.translate(x,y),k.rotate(r),k.scale(s if not isinstance(s,tuple) else s[0],s if not isinstance(s,tuple) else s[1]),q(k),k.restore())
def union(parts):      # one outline round several shapes
    Z=4; sf=C.ImageSurface(C.FORMAT_A8,S*Z,S*Z); k=C.Context(sf); k.scale(Z,Z); k.translate(S/2,S/2)
    for q in parts:
        k.new_path(); k.set_source_rgba(1,1,1,1)
        if isinstance(q,tuple): q[0](k); k.set_line_width(q[1]); k.set_line_cap(C.LINE_CAP_ROUND); k.stroke()
        else: q(k); k.fill()
    sf.flush(); a=np.frombuffer(bytes(sf.get_data()),np.uint8).reshape(S*Z,-1)[:,:S*Z]; a=cv2.GaussianBlur(a,(0,0),2.4); cs,_=cv2.findContours((a>127).astype('uint8'),cv2.RETR_CCOMP,cv2.CHAIN_APPROX_NONE); cs=[c[::3,0].astype(float)/Z-S/2 for c in cs if len(c)>40]
    def path(k):
        for c in cs:
            k.new_sub_path(); [k.line_to(*p) for p in c]; k.close_path()
    return path
class Pen:
    def __init__(p,t,mood,free=False):
        p.t=t; p.kind=t['kind']; p.sf,p.c=new(); p.free=free; p.s=1 if free else t['s']; p.dy=0 if free else t['dy']; p.ex=t['ex']; p.mood=mood; p.main=NC.get(mood,'FFE24A'); p.hand=HAND if free else HANDS.get(t['n'],HAND)
    def T(p,q): return lambda k:(k.save(),k.translate(0,p.dy),k.scale(p.s,p.s),q(k),k.restore())
    def shape(p,q,top,low=None,edge=None,sh=.35,w=5.5,n=None,hi=.55,r=False):
        q=p.T(q); low=low or top; edge=edge or low; s,k=new(); q(k); x0,y0,x1,y1=k.path_extents()
        if p.kind=='flat': line(p.c,q,12,col('1E1A2A')); fill(p.c,q,col(top if r else low)); return
        if p.kind=='neon': fill(p.c,q,col('120E22',.92)); G(p.c,q,n or bright(top,low),w); return
        if sh: shadow(p.c,q,edge,sh,3,4)
        fill(p.c,q,lin(0,y0,0,y1+.1,(0,top,1),(1,low,1)))
        if min(x1-x0,y1-y0)>16: inner(p.c,q,edge,.45,-2,-4,4); inner(p.c,q,'FFFFFF',hi,2,4,3)
    def ln(p,q,w=9,h=None,n=None):
        q=p.T(q)
        if p.kind=='neon': G(p.c,q,n or h or p.main,w*.72); return
        if p.kind=='flat': line(p.c,q,w*1.08,col('1E1A2A') if not h else col(h)); return
        if not h: shadow(p.c,q,'000000',.16,2,3,stroke=w*p.s)
        line(p.c,q,w*p.s,col(h or p.t['ink']))
    def flat(p,q,h,a=1):
        if p.kind=='neon': return
        fill(p.c,p.T(q),col(h,a))
    def shine(p,x,y,a,b,r=0,al=.9):
        if p.kind in('soft','gem'): fill(p.c,p.T(lambda k:ell(k,x,y,a,b,r)),white(al))
def bright(a,b):
    m=np.array([col(a)[:3],col(b)[:3]]).mean(0); m=m/max(m.max(),.05)
    if m.min()>.72: m=np.array([.82,.88,1.0])
    else: m=np.clip((m-m.min()*.75)/(1-m.min()*.75),0,1); m=np.maximum(m,.18)
    return ''.join('%02X'%int(v*255) for v in m)
# ---- eyes
def dot(p,x,y,r=17):
    if p.kind=='neon': p.ln(lambda k:ell(k,x,y,r*.62,r*.8)); return
    if p.kind=='flat': p.flat(lambda k:ell(k,x,y,r*.9,r*1.1),'1E1A2A'); p.flat(lambda k:ell(k,x-r*.25,y-r*.4,r*.35,r*.35),'FFFFFF'); return
    i=p.t['ink']; q=p.T(lambda k:ell(k,x,y,r,r*1.18)); shadow(p.c,q,i,.3,3,3); fill(p.c,q,lin(0,p.dy+(y-r)*p.s,0,p.dy+(y+r*1.3)*p.s,(0,mixh(i,'000000',.45),1),(.6,i,1),(1,mixh(i,'FFB070' if p.kind=='soft' else 'A080FF',.5),1))); p.shine(x-r*.3,y-r*.42,r*.38,r*.38,0,1); p.shine(x+r*.36,y+r*.45,r*.2,r*.2)
def mixh(a,b,t): x,y=col(a)[:3],col(b)[:3]; return ''.join('%02X'%int(255*(u+(v-u)*t)) for u,v in zip(x,y))
def dots(p,y=-12,r=17): [dot(p,m*p.ex,y,r) for m in(-1,1)]
def we(p,x,y,r=27,px=0,py=0,pr=.5,h=1.08):       # a white eye that looks somewhere
    p.shape(lambda k:ell(k,x,y,r,r*h),'FFFFFF','E6ECF8',p.t['ink'] if p.kind!='gem' else '5A3ABA',n='DCE6FF',w=4.5,hi=0); a=r*(1-pr)*.92
    if not pr: return
    if p.kind=='neon': p.ln(lambda k:ell(k,x+px*a,y+py*a,r*pr*.55,r*pr*.55),5); return
    p.flat(lambda k:ell(k,x+px*a,y+py*a,r*pr,r*pr*1.05),'1E1A2A' if p.kind=='flat' else mixh(p.t['ink'],'000000',.25)); p.flat(lambda k:ell(k,x+px*a-r*pr*.32,y+py*a-r*pr*.38,r*pr*.36,r*pr*.36),'FFFFFF')
def wes(p,y=-14,r=27,px=0,py=0,pr=.5): [we(p,m*p.ex*.98,y,r,px,py,pr) for m in(-1,1)]
def hap(p,y=-10,r=17,w=10,sides=(-1,1)): [p.ln(lambda k:(k.new_path(),k.arc(m*p.ex,y,r,1.08*PI,1.92*PI)),w) for m in sides]
def slp(p,y=-14,r=17,w=9,sides=(-1,1)): [p.ln(lambda k:(k.new_path(),k.arc(m*p.ex,y,r,.1*PI,.9*PI)),w) for m in sides]
def bar(p,y=-10,w=9,tilt=0,l=17): [p.ln(lambda k:(k.new_path(),k.move_to(m*(p.ex+l),y-tilt),k.line_to(m*(p.ex-l),y+tilt)),w) for m in(-1,1)]
def squ(p,y=-12,w=10,sides=(-1,1),d=16): [p.ln(lambda k:(k.new_path(),k.move_to(m*(p.ex+20),y-d),k.line_to(m*(p.ex-10),y),k.line_to(m*(p.ex+20),y+d)),w) for m in sides]
def brow(p,yi,yo,w=8,sides=(-1,1),c=6): [p.ln(lambda k:(k.new_path(),k.move_to(m*(p.ex+22),yo),k.curve_to(m*(p.ex+8),(yo+yi)/2-c,m*(p.ex-6),(yo+yi)/2-c,m*(p.ex-18),yi)),w) for m in sides]
def lid(p,x,y,r,f,t='FFD864',l='F0A030'):        # a heavy eyelid over a white eye
    t,l={'green':('D6EE6A','9CCB3E')}.get(p.mood,(p.hand[0],p.hand[1])) if p.kind!='flat' else ('FFD23A','FFD23A')
    c=p.c; q=p.T(lambda k:ell(k,x,y,r+1,(r+1)*1.08)); c.save(); q(c); c.clip(); p.flat(lambda k:k.rectangle(x-r-4,y-r*1.3,2*r+8,r*2.6*f),l); c.restore(); p.ln(lambda k:(k.new_path(),k.move_to(x-r,y-r*1.3+r*2.6*f),k.line_to(x+r,y-r*1.3+r*2.6*f)),7)
# ---- mouths
def smile(p,y=30,w=26,d=20,lw=9.5): p.ln(lambda k:(k.new_path(),k.move_to(-w,y),k.curve_to(-w*.55,y+d*1.3,w*.55,y+d*1.3,w,y)),lw)
def frown(p,y=52,w=22,d=16,lw=9.5): p.ln(lambda k:(k.new_path(),k.move_to(-w,y+d),k.curve_to(-w*.55,y-d*.3,w*.55,y-d*.3,w,y+d)),lw)
def ow(p,x=0,y=48,a=13,b=17): p.shape(lambda k:ell(k,x,y,a,b),'5A1018','A02A3A','3A0010',n='FF6AD0',hi=0,r=True)
def flatm(p,y=48,w=18,x=0,tilt=0): p.ln(lambda k:(k.new_path(),k.move_to(x-w,y+tilt),k.line_to(x+w,y-tilt)),9.5)
def wavy(p,y=50,w=34): p.ln(lambda k:(k.new_path(),k.move_to(-w,y),k.curve_to(-w*.7,y-16,-w*.45,y-16,-w*.2,y),k.curve_to(0,y+13,w*.2,y+13,w*.4,y),k.curve_to(w*.6,y-13,w*.8,y-12,w,y+2)),9)
def grin(p,y=16,w=48,h=56,teeth='top',tongue=True,x=0,bend=5,rot=0):
    m0=lambda k:(k.new_path(),k.move_to(-w,0),k.curve_to(-w*.4,bend,w*.4,bend,w,0),k.curve_to(w*1.16,0,w*1.14,h*.22,w*1.08,h*.36),k.curve_to(w*.9,h*.86,w*.44,h,0,h),k.curve_to(-w*.44,h,-w*.9,h*.86,-w*1.08,h*.36),k.curve_to(-w*1.14,h*.22,-w*1.16,0,-w,0),k.close_path()); q=at(x,y,rot,1,m0)
    p.shape(q,'5A1020','9A2034','3A0010',n='FF8A3A',hi=0,r=True)
    if p.kind=='neon':
        if teeth in('grid','top'): p.ln(at(x,y,rot,1,lambda k:(k.new_path(),k.move_to(-w*.98,h*(.5 if teeth=='grid' else .3)),k.line_to(w*.98,h*(.5 if teeth=='grid' else .3)))),4,n='FFFFFF')
        return
    c=p.c; c.save(); p.T(q)(c); c.clip()
    if tongue: p.flat(at(x,y,rot,1,lambda k:ell(k,0,h*.98,w*.62,h*.40)),'FF6A86')
    if teeth=='top': p.flat(at(x,y,rot,1,lambda k:k.rectangle(-w*1.3,-10,w*2.6,h*.26+10)),'FFFFFF')
    if teeth=='grid':
        p.flat(at(x,y,rot,1,lambda k:k.rectangle(-w*1.3,-10,w*2.6,h+20)),'FFFFFF')
        for u in(-.66,-.33,0,.33,.66): p.ln(at(x,y,rot,1,lambda k:(k.new_path(),k.move_to(u*w*1.1,-4),k.line_to(u*w*1.0,h+4))),3.2,'B8BCD0')
        p.ln(at(x,y,rot,1,lambda k:(k.new_path(),k.move_to(-w*1.2,h*.5),k.curve_to(-w*.5,h*.58,w*.5,h*.58,w*1.2,h*.5))),3.2,'B8BCD0')
    c.restore(); 
    if p.kind=='flat' or teeth=='grid': p.ln(q,6 if p.kind!='flat' else 8)
def scream(p,y=26,w=34,h=44): p.shape(lambda k:(k.new_path(),k.move_to(-w*.7,y),k.curve_to(-w*.3,y-10,w*.3,y-10,w*.7,y),k.curve_to(w*1.2,y+h*.5,w*1.1,y+h,w*.7,y+h),k.curve_to(w*.3,y+h*.86,-w*.3,y+h*.86,-w*.7,y+h),k.curve_to(-w*1.1,y+h,-w*1.2,y+h*.5,-w*.7,y),k.close_path()),'5A1020','A02438','3A0010',n='FF6A5A',hi=0,r=True); p.flat(lambda k:ell(k,0,y+h*.72,w*.55,h*.2),'FF6A86')
def kiss(p,x=0,y=46): p.ln(lambda k:(k.new_path(),k.move_to(x-9,y-15),k.curve_to(x+15,y-15,x+15,y,x-3,y),k.curve_to(x+15,y,x+15,y+16,x-9,y+16)),9)
def omega(p,y=28,r=13): [p.ln(lambda k:(k.new_path(),k.arc(m*r,y,r,0,PI)),9) for m in(-1,1)]
def tongue(p,x=0,y=44,w=17,h=30,rot=0): p.shape(at(x,y,rot,1,lambda k:(k.new_path(),k.move_to(-w,0),k.line_to(w,0),k.curve_to(w*1.15,h*.9,w*.6,h*1.15,0,h*1.15),k.curve_to(-w*.6,h*1.15,-w*1.15,h*.9,-w,0),k.close_path())),'FF8AA0','F2486C','A01038',n='FF5A8A'); p.ln(at(x,y,rot,1,lambda k:(k.new_path(),k.move_to(0,4),k.line_to(0,h*.6))),4,'C0204A')
# ---- the rest of a face
def blu(p,y=26,a=.65,x=None,h='FF4F6A'):
    if p.kind=='neon': return
    x=x or p.ex*1.75
    if p.kind=='flat': [p.flat(lambda k:ell(k,m*min(x,66),y,14,9),'FF7A6A') for m in(-1,1)]; return
    c=p.t['clip']; [blurred(p.c,lambda k:fill(k,p.T(lambda k:ell(k,m*x,y,19,12)),col(h,a)),5,c) for m in(-1,1)]
def tint(p,x,y,a,b,h,al=.6):
    if p.kind in('neon','flat'): return
    blurred(p.c,lambda k:fill(k,p.T(lambda k:ell(k,x,y,a,b)),col(h,al)),10,p.t['clip'])
def drop(p,x,y,s=1.0,rot=0): p.shape(at(x,y,rot,1,lambda k:TEARQ(k,s)),'E8F9FF','3FA0F6','0A50B0',n='6AD8FF',hi=.9)
def TEARQ(k,s): k.new_sub_path(); k.move_to(0,-28*s); k.curve_to(13*s,-8*s,20*s,1*s,20*s,13*s); k.curve_to(20*s,26*s,11*s,33*s,0,33*s); k.curve_to(-11*s,33*s,-20*s,26*s,-20*s,13*s); k.curve_to(-20*s,1*s,-13*s,-8*s,0,-28*s); k.close_path()
def sidetears(p,y=8): [p.shape(at(m*(p.ex*1.95),y,m*.95,1,lambda k:TEARQ(k,.95)),'D8F6FF','35B4F2','0A60B0',n='6AD8FF',hi=.9) for m in(-1,1)]
def star4(p,x,y,r,n='FFFFFF'):
    q=lambda k:(k.new_path(),[k.line_to(x+(r if i%2==0 else r*.22)*math.sin(i*PI/4),y-(r if i%2==0 else r*.22)*math.cos(i*PI/4)) for i in range(8)],k.close_path())
    if p.kind=='neon': p.ln(q,5,n='FFFFFF')
    else: p.flat(q,'FFFFFF')
def shades(p,y=-20,smirk=False):
    for m in(-1,1): p.shape(lambda k:poly(k,[(m*3,y-17),(m*92,y-24),(m*88,y+12),(m*68,y+28),(m*32,y+26),(m*10,y+6)],14),'4A5068','14161F','000000',n='7A8CFF',hi=.35); p.shine(m*46-14,y-8,17,6,-.35,.55)
    p.ln(lambda k:(k.new_path(),k.move_to(-104,y-22),k.line_to(104,y-22)),8,'14161F',n='7A8CFF')
def palm(x,y,r=0,s=1.0,flip=1,n=3): # a closed hand laid on the face: palm, fingers, thumb
    q=[lambda k:ell(k,0,6,30,26)]+[lambda k,i=i:cap(k,-14+i*3,-12+i*13,-40+i*2,-20+i*14,9.5) for i in range(n)]+[lambda k:cap(k,10,-10,16,-34,10)]
    return at(x,y,r,(s*flip,s),union(q))
def hnd(p,q,w=5.5):
    if p.kind in('soft','gem'): shadow(p.c,p.T(q),p.hand[2],.5,2,5,stroke=5); line(p.c,p.T(q),6.5*p.s,col(p.hand[2],.8))
    p.shape(q,*p.hand,sh=0,w=w,n='FFB84A')
def mitt(p,x,y,r=0,s=1.0,f=1): # a fist with four knuckles, seen from the front
    hnd(p,at(x,y,r,(s*f,s),union([lambda k:ell(k,0,4,31,25)]+[lambda k,i=i:ell(k,-21+i*14,-12,9.5,12) for i in range(4)]))); [p.ln(at(x,y,r,(s*f,s),lambda k:(k.new_path(),k.move_to(-14+i*14,-18),k.line_to(-14+i*14,-4))),4,p.hand[2],n='FFB84A') for i in range(3)]
def finger(p,x,y,r=0,s=1.0,f=1): # one finger up, the others folded
    hnd(p,at(x,y,r,(s*f,s),union([lambda k:cap(k,0,6,0,-44,10.5),lambda k:ell(k,2,22,27,24)]))); [p.ln(at(x,y,r,(s*f,s),lambda k:(k.new_path(),k.move_to(10-i,8+i*11),k.line_to(26-i,8+i*11))),4,p.hand[2],n='FFB84A') for i in range(3)]
def hlines(p,x,y,n=3,h=34,g=11): [p.ln(lambda k:(k.new_path(),k.move_to(x+i*g,y+abs(i-1)*4),k.line_to(x+i*g,y+h-abs(i-1)*4)),5) for i in range(n)]
E={}
def face(i,mood='haha'):
    def reg(f): E[i]=(mood,f); return f
    return reg
def thing(i):
    def reg(f): E[i]=(None,f); return f
    return reg
@face(1)
def _(p): blu(p,20); hap(p,-24,16); grin(p,10,58,58,'grid')
@face(2)
def _(p): grin(p,28,42,46); shades(p)
@face(3)
def _(p): blu(p,30); hap(p,-18,18); grin(p,16,48,58); sidetears(p,2)
@face(5)
def _(p): blu(p,18); dots(p,-26,13); brow(p,-54,-50,7); p.ln(lambda k:(k.new_path(),k.move_to(-62,8),k.curve_to(-40,78,40,78,62,8)),4,'B8BCD0') if 0 else None; grin(p,20,52,40,'grid',bend=14)
@face(6)
def _(p): blu(p,18); dots(p,-20,15); brow(p,-52,-48,7); grin(p,20,40,46); q=[lambda k:ell(k,0,12,26,24)]+[lambda k,a=a:cap(k,0,8,46*math.sin(a),8-46*math.cos(a),9.5) for a in(-.45,-.08,.28)]+[lambda k:cap(k,0,14,38,-4,9.5)]; hnd(p,at(-80,62,-.35,.95,union(q)))
@face(7)
def _(p):
    for m in(-1,1):
        we(p,m*p.ex,-14,33,0,0,.0); x=m*p.ex
        p.ln(lambda k:(k.new_path(),k.move_to(x+10,-25),k.curve_to(x+6,-33,x-11,-32,x-11,-22),k.curve_to(x-11,-12,x+11,-15,x+11,-4),k.curve_to(x+11,6,x-7,7,x-11,-2)),6.5,'1FA046',n='5AF08A'); p.ln(lambda k:(k.new_path(),k.move_to(x,-38),k.line_to(x,10)),5,'1FA046',n='5AF08A')
    grin(p,34,30,34)
@face(8)
def _(p): blu(p,24,.45); dots(p,-16,17); smile(p,24,40,26)
@face(9,'love')
def _(p): blu(p,24,.8); wes(p,-16,26,.5,-.8); brow(p,-58,-52,7); p.ln(lambda k:(k.new_path(),k.move_to(-14,42),k.curve_to(-6,54,-3,56,0,48),k.curve_to(3,56,6,54,14,42)),8)
@face(10)
def _(p): blu(p,18,.7); hap(p,-20,18); brow(p,-54,-46,7); q=[lambda k:ell(k,6,8,36,28)]+[lambda k,i=i:cap(k,-10,-10+i*15,-44+i*3,-18+i*15,9.5) for i in range(3)]+[lambda k:cap(k,20,28,44,50,17)]; hnd(p,at(4,46,.1,1,union(q)))
@face(11,'love')
def _(p):
    blu(p,22,.85); slp(p,-16,19)
    for m in(-1,1): [p.ln(lambda k:(k.new_path(),k.move_to(m*p.ex+u*13,1-abs(u)*4),k.line_to(m*p.ex+u*21,12-abs(u)*5)),5.5) for u in(-1,0,1)]
    smile(p,30,12,9,8); [mitt(p,m*46,76,m*-.35,.92,m) for m in(-1,1)]
@face(12,'care')
def _(p): blu(p,16,.85); bar(p,-20,9,-3,18); brow(p,-50,-44,6); smile(p,24,22,15)
@face(13,'love')
def _(p):
    blu(p,28,.5)
    for m in(-1,1): h=lambda k:heart(k,m*(p.ex+3),-18,31,m*.12); p.shape(h,'FF7A9E','E8104E','8A0A3C',n='FF4F8A'); p.shine(m*(p.ex+3)-13,-32,6,4,-.6)
    grin(p,24,38,46)
@face(14)
def _(p): blu(p,18,.6); we(p,-p.ex,-14,28,.4,.1); brow(p,-52,-54,7,(-1,)); squ(p,-16,9,(1,),12); kiss(p,8,38); h=lambda k:heart(k,62,40,24,.25); p.shape(h,'FF7A9E','E8104E','8A0A3C',n='FF4F8A'); p.shine(52,28,5,3,-.6)
@face(15)
def _(p): blu(p,18,.5); squ(p); kiss(p,-4,42)
@face(16,'care')
def _(p): blu(p,16,.8); squ(p,-18,9.5,(-1,1),13); omega(p,18,17)
@face(17)
def _(p): blu(p,16,.5); we(p,-p.ex,-14,28,.3,.2); squ(p,-16,9.5,(1,),13); brow(p,-54,-56,7,(-1,)); smile(p,30,36,14); tongue(p,2,40,17,32)
@face(18)
def _(p): blu(p,16,.6); wes(p,-20,25,0,.1); brow(p,-60,-56,7); smile(p,22,38,22); tongue(p,32,34,15,26,-.75)
@face(19)
def _(p): p.ln(lambda k:(k.new_path(),k.move_to(-16,50),k.curve_to(6,56,28,48,40,30)),9.5); shades(p); star4(p,62,-28,24)
@face(20)
def _(p):
    shades(p); p.ln(lambda k:(k.new_path(),k.move_to(-20,50),k.curve_to(-6,40,8,40,20,48)),9); p.shape(at(42,56,.35,1,lambda k:cap(k,-18,0,20,0,6.5)),'FFFFFF','E0E4EE','5A5A6A',n='E8F0FF',hi=0); p.shape(at(42,56,.35,1,lambda k:cap(k,20,0,24,0,6.5)),'FF9A3A','E8401A','8A1A00',n='FF7A2A',hi=0)
    p.ln(lambda k:(k.new_path(),k.move_to(74,46),k.curve_to(58,30,92,20,76,2),k.curve_to(66,-10,84,-18,82,-30)),7,'E8ECF4',n='C8D4F0')
@face(21)
def _(p): blu(p,18,.7); wes(p,-12,24,.95,.05); [lid(p,m*p.ex*.98,-12,24,.36) for m in(-1,1)] if p.kind!='neon' else bar(p,-22,6); brow(p,-44,-52,8); smile(p,28,46,24)
@face(22)
def _(p): blu(p,14,.4); bar(p,-8,9.5,-7,20); brow(p,-28,-54,9,c=0); grin(p,18,50,42,'grid',bend=12)
@face(24,'haha')
def _(p):
    wes(p,-2,24,0,0); brow(p,-22,-40,10,c=0); flatm(p,48,16,0,5); q=lambda k:poly(k,[(-112,-74),(112,-74),(116,-44),(-116,-44)],6); c=p.c; c.save(); p.t['clip'](c) if p.kind!='neon' else c.rectangle(-140,-140,280,280); c.clip(); p.shape(q,'FF6A5A','D81E2A','7A0010',n='FF4A4A',sh=.3); c.restore()
    p.shape(at(-100,-62,-.5,1,lambda k:poly(k,[(0,-8),(-30,-24),(-24,-2),(-32,16),(0,8)],4)),'FF6A5A','D81E2A','7A0010',n='FF4A4A'); mitt(p,72,72,-.1,.9)
@face(25)
def _(p): wes(p,-20,26,.35,-.85); brow(p,-60,-50,8); flatm(p,38,14,8); hnd(p,at(-26,74,0,1,union([lambda k:cap(k,-6,8,-34,-18,10),lambda k:cap(k,-4,4,34,-8,10.5),lambda k:ell(k,-8,16,28,20)])))
@face(26)
def _(p): we(p,-p.ex,-10,30,.7,.2); we(p,p.ex,-10,24,-.7,.1); p.ln(lambda k:(k.new_path(),k.move_to(-p.ex-26,-52),k.line_to(-p.ex+18,-36)),10); p.ln(lambda k:(k.new_path(),k.move_to(p.ex+26,-64),k.curve_to(p.ex+10,-70,p.ex-6,-64,p.ex-16,-50)),9); ow(p,-6,50,11,9)
@face(27)
def _(p): wes(p,-12,23,-.1,.3); [lid(p,m*p.ex*.98,-12,23,.45) for m in(-1,1)] if p.kind!='neon' else bar(p,-20,6); frown(p,44,14,12); brow(p,-46,-46,6)
@face(28,'care')
def _(p): blu(p,14,.9); bar(p,-10,10,0,20); brow(p,-38,-44,6); ow(p,0,42,9,8)
@face(29)
def _(p): bar(p,-10,10,0,19); brow(p,-26,-50,9,c=0); p.ln(lambda k:(k.new_path(),k.move_to(-24,46),k.curve_to(-8,34,10,38,16,48)),9); hlines(p,72,-62,3,58)
@face(30,'red')
def _(p): blu(p,24,.7); bar(p,-10,10,0,18); brow(p,-30,-46,9,c=0); p.ln(lambda k:(k.new_path(),k.move_to(-14,46),k.curve_to(0,32,22,34,26,48)),9.5); p.shape(at(66,58,0,1,union([lambda k:ell(k,0,0,20,15),lambda k:ell(k,20,-9,14,12),lambda k:ell(k,22,9,12,10)])),'FFFFFF','D6E2F4','6A7AA0',n='DCE8FF')
@face(31)
def _(p): bar(p,-14,9.5,-6,18); brow(p,-32,-48,8,c=0); ow(p,0,44,10,9); finger(p,8,62,-.05,1.0)
@face(32)
def _(p): slp(p,-22,17); brow(p,-54,-44,7); ow(p,34,44,9,12); pray(p,-22,58,-.12,.78)
@face(33)
def _(p): blu(p,16,.4); wes(p,-20,22,.2,.5); [lid(p,m*p.ex*.98,-20,22,.4) for m in(-1,1)] if p.kind!='neon' else bar(p,-28,6); brow(p,-62,-50,7); ow(p,-18,62,8,11); hnd(p,at(34,42,0,1,union([lambda k:cap(k,0,6,-30,-22,9.5),lambda k:ell(k,14,14,30,22),lambda k:cap(k,24,0,40,-14,9)])))
@face(34)
def _(p):
    wes(p,-16,22,0,.4); [lid(p,m*p.ex*.98,-16,22,.4) for m in(-1,1)] if p.kind!='neon' else bar(p,-24,6); brow(p,-34,-54,10,c=0); flatm(p,28,14)
    for m in(-1,1): hnd(p,at(m*34,66,0,(m,1),union([lambda k:cap(k,-8,8,-12,40,9.5),lambda k:ell(k,6,0,28,20)])))
@face(35,'blue')
def _(p): dots(p,-10,18); brow(p,-54,-40,8); frown(p,42,26,18)
@face(36)
def _(p): wes(p,-20,26,-.1,-.85); brow(p,-60,-56,7); p.ln(lambda k:(k.new_path(),k.move_to(-26,60),k.curve_to(-10,36,16,36,34,46)),9.5)
@face(37,'blue')
def _(p): dots(p,-8,16); brow(p,-52,-32,8.5); flatm(p,38,9); mitt(p,-34,74,.25,.85); mitt(p,34,74,-.25,.85,-1)
@face(38,'blue')
def _(p):
    for m in(-1,1): p.shape(lambda k:(k.new_path(),k.move_to(m*16,-36),k.curve_to(m*40,-30,m*66,-16,m*72,8),k.curve_to(m*62,26,m*30,26,m*18,6),k.close_path()),'FFFFFF','E6ECF8',p.t['ink'],n='DCE6FF',hi=0); dot(p,m*36,4,11)
    brow(p,-60,-34,8); frown(p,48,13,11)
@face(39)
def _(p): blu(p,22,.4); squ(p,-16,10); brow(p,-54,-40,7); frown(p,34,28,20); sidetears(p,6)
@face(40,'care')
def _(p):
    blu(p,22,.6)
    for m in(-1,1): dot(p,m*p.ex,-18,28); p.shine(m*p.ex+8,-2,8,7,0,.95); p.shine(m*p.ex-12,-2,5,4,0,.9)
    brow(p,-64,-54,7); ow(p,0,40,8,7); mitt(p,-62,66,.2,.85); mitt(p,62,66,-.2,.85,-1)
@face(41,'soot')
def _(p): [we(p,m*p.ex*.98,-10,29,0,-.1,.42) for m in(-1,1)]; ow(p,0,46,9,7); [p.ln(lambda k:(k.new_path(),k.move_to(-30+i*32,-96),k.curve_to(-46+i*32,-108,-14+i*32,-116,-28+i*32,-128)),6,'8A90A0',n='C8C8E0') for i in range(3)]
@face(42,'red')
def _(p): [we(p,m*(p.ex+4),-20,33,m*.1,.1,.30) for m in(-1,1)]; p.shape(lambda k:(k.new_path(),k.move_to(-36,30),k.curve_to(-10,20,10,20,36,30),k.curve_to(50,56,40,70,28,64),k.curve_to(10,54,-10,54,-28,64),k.curve_to(-40,70,-50,56,-36,30),k.close_path()),'5A1020','8A2034','3A0010',n='FF9A8A',r=True,hi=0); p.flat(lambda k:poly(k,[(-32,32),(32,32),(36,42),(-36,42)],3),'FFFFFF'); drop(p,92,20,.85); drop(p,-94,8,.6)
@face(43,'haha')
def _(p):
    tint(p,0,-34,60,22,'FF5A30',.5); brow(p,-52,-30,9)
    for m in(-1,1): p.shape(lambda k:poly(k,[(m*20,-6),(m*68,-2),(m*70,84),(m*22,92)],8),'BFF4FF','2FC0F0','0A70B0',n='4AD8FF',sh=.2)
    bar(p,-6,10,-6,24); p.shape(lambda k:(k.new_path(),k.move_to(-13,52),k.curve_to(-10,24,10,24,13,52),k.close_path()),'5A1020','8A2034','3A0010',n='FF8A6A',hi=0,r=True)
@face(45,'red')
def _(p): we(p,-p.ex,-10,24,.6,.3); squ(p,-14,10,(1,),13); brow(p,-26,-54,11,c=0); grin(p,22,34,46,'top',x=6,rot=-.12); [p.shape(at(-74+i*-9,34+i*21,1.1-.1*i,1,lambda k:TEARQ(k,.5)),'D8F6FF','35B4F2','0A60B0',n='6AD8FF') for i in range(3)]
@face(46)
def _(p): squ(p,-24,10); brow(p,-58,-50,7); scream(p,14,34,54); mitt(p,-68,60,.3,.85); mitt(p,68,60,-.3,.85,-1)
@face(47)
def _(p):
    squ(p,22,10,(-1,1),12); wavy(p,64,24); sidetears(p,40); p.shape(at(36,-86,-.22,1,lambda k:poly(k,[(0,-10),(96,-10),(96,10),(0,10)],5)),'E0A060','A8642A','5A2E0A',n='FFB060')
    p.shape(at(-2,-66,-.22,1,lambda k:poly(k,[(-38,-44),(38,-44),(38,42),(-38,42)],10)),'C07A40','7A3C14','3A1804',n='FF9A4A'); [p.ln(at(-2,-66,-.22,1,lambda k:(k.new_path(),k.move_to(-38,y),k.line_to(38,y))),5,'E8B070',n='FFC890') for y in(-26,24)]
@face(48)
def _(p): blu(p,18,.4); squ(p,-20,9.5,(-1,1),12); p.ln(lambda k:(k.new_path(),k.move_to(-34,46),k.curve_to(-22,34,-8,36,-4,48)),9); q=[lambda k:ell(k,0,14,24,22)]+[lambda k,a=a:cap(k,0,6,44*math.sin(a),6-44*math.cos(a),8.5) for a in(-.5,-.15,.2,.55)]+[lambda k:cap(k,-4,14,-34,4,8.5)]; u=at(50,26,.55,1.05,union(q)); (p.ln(u,6,n='FF5A4A') if p.kind=='neon' else p.flat(u,'E83A2A',.62))
@face(49)
def _(p): wes(p,-16,27,.4,-.5); brow(p,-62,-50,7); ow(p,-4,48,10,10); q=lambda k:(k.new_path(),k.move_to(64,-86),k.curve_to(64,-120,112,-120,112,-88),k.curve_to(112,-66,90,-68,88,-46)); p.ln(q,22,'8A0A10',n='FF5A5A') if p.kind=='flat' else None; p.ln(q,15,'F0302A',n='FF5A5A'); p.shape(lambda k:circ(k,87,-24,9),'FF6A5A','E8201E','8A0010',n='FF5A5A')
@face(51,'wow')
def _(p): [we(p,m*p.ex,-14,29,0,.1,.32) for m in(-1,1)]; brow(p,-46,-66,9,(-1,),0); brow(p,-66,-60,8,(1,)); p.shape(lambda k:(k.new_path(),k.move_to(-16,34),k.curve_to(-6,26,10,26,18,34),k.curve_to(24,60,18,86,2,86),k.curve_to(-14,86,-22,60,-16,34),k.close_path()),'5A1020','A02438','3A0010',n='FF6AD0',hi=0,r=True); hlines(p,76,-86,3,34)
@face(52)
def _(p):
    blu(p,22,.8); [we(p,m*(p.ex+2),-18,29,0,.05,.42) for m in(-1,1)]; brow(p,-62,-54,7)
    for m in(-1,1): p.shape(at(m*9,30,0,1,lambda k:cap(k,0,-4,m*2,16,6)),'FF5A4A','D81420','7A0010',n='FF3A3A',hi=.3)
    grin(p,52,28,22,'top',tongue=False)
@face(53)
def _(p): [we(p,m*p.ex,-16,28,0,.15,.42) for m in(-1,1)]; brow(p,-60,-50,7); [p.shape(at(0,46,r,1,lambda k:poly(k,[(-34,-10),(34,-10),(34,10),(-34,10)],4)),'FFFFFF','DDE4F0','6A7490',n='E8F0FF',hi=0) for r in(.5,-.5)]
@face(54,'wow')
def _(p): blu(p,20,.6); wes(p,-10,24,.1,.6); brow(p,-54,-38,8); p.shape(lambda k:poly(k,[(0,36),(17,58),(-17,58)],6),'5A1020','A02438','3A0010',n='FF6AD0',hi=0,r=True); drop(p,86,-66,1.0)
@face(55)
def _(p): wes(p,-14,22,-.6,.1); [lid(p,m*p.ex*.98,-14,22,.42) for m in(-1,1)] if p.kind!='neon' else bar(p,-22,6); brow(p,-48,-48,7); flatm(p,44,14,-30); q=[lambda k:ell(k,8,10,34,26)]+[lambda k,i=i:cap(k,-6,-8+i*14,-36+i*3,-18+i*14,9.5) for i in range(3)]+[lambda k:cap(k,24,26,44,46,16)]; hnd(p,at(36,50,.1,1,union(q))); drop(p,88,-58,1.0)
@face(56,'wow')
def _(p): [we(p,m*p.ex,-12,27,-.75,.45,.42) for m in(-1,1)]; brow(p,-58,-40,8); ow(p,-22,54,9,9); hlines(p,-8,24,3,34,12); drop(p,90,-40,.9)
@face(57,'blue')
def _(p): [we(p,m*p.ex,-14,27,-.3 if m<0 else .5,.5,.44) for m in(-1,1)]; brow(p,-60,-42,8); wavy(p,50); hlines(p,70,-84,3,40)
@face(58)
def _(p):
    for m in(-1,1):
        we(p,m*p.ex,-14,31,0,0,0); q=lambda k:(k.new_path(),[k.line_to(m*p.ex+(2+t*3.35)*math.cos(t*1.05),-14+(2+t*3.35)*math.sin(t*1.05)) for t in np.linspace(0,7.2,60)]); p.ln(q,5.5)
    ow(p,0,50,11,12)
@face(59,'green')
def _(p):
    brow(p,-60,-46,8); bar(p,-18,10,-8,20); p.shape(lambda k:(k.new_path(),k.move_to(-36,24),k.curve_to(-12,14,12,14,36,24),k.curve_to(42,60,38,92,46,112),k.curve_to(20,124,-20,124,-46,112),k.curve_to(-38,92,-42,60,-36,24),k.close_path()),'D8FFC8','5AC85A','1A6A2A',n='7AF06A')
    p.ln(lambda k:(k.new_path(),k.move_to(-12,40),k.line_to(-14,98)),5,'FFFFFF',n='C8FFB8'); p.ln(lambda k:(k.new_path(),k.move_to(12,40),k.line_to(16,84)),5,'FFFFFF',n='C8FFB8'); p.ln(lambda k:(k.new_path(),k.move_to(-38,24),k.curve_to(-12,13,12,13,38,24)),9)
@face(60,'green')
def _(p): wes(p,-10,27,0,.5,.42); [lid(p,m*p.ex*.98,-10,27,.46) for m in(-1,1)] if p.kind!='neon' else bar(p,-18,6); brow(p,-58,-42,8); [tint(p,m*p.ex,22,22,9,'6A4A8A',.45) for m in(-1,1)]; frown(p,46,14,12)
@face(61)
def _(p): slp(p,-28,16); brow(p,-60,-52,7); p.shape(lambda k:ell(k,8,30,31,38),'5A1020','A02438','3A0010',n='FF8A5A',hi=0,r=True); p.flat(lambda k:ell(k,8,54,20,12),'FF6A86'); hnd(p,palm(-28,58,.5,1.0)); drop(p,p.ex+38,-24,.45)
@face(62,'blue')
def _(p):
    slp(p,-12,19,10); ow(p,-4,46,11,12); f='DDF6FF'
    for x,y,s in((52,-52,.62),(84,-92,1.0)): q=at(x,y,-.1,s,lambda k:(k.new_path(),k.move_to(-18,-20),k.line_to(20,-20),k.line_to(-18,20),k.line_to(22,20))); p.ln(q,17*max(s,.75),'1A6AC8',n='00000000'[:6]) if p.kind!='neon' else None; p.ln(q,9*max(s,.75),'BFF0FF',n='8AE8FF')
@face(87,'red')
def _(p): blu(p,24,.8); wes(p,-14,26,.55,-.6); brow(p,-60,-44,8); p.shape(lambda k:poly(k,[(0,38),(15,56),(-15,56)],6),'5A1020','8A2034','3A0010',n='FF9A8A',hi=0,r=True); drop(p,88,-58,1.0)
@face(88)
def _(p):
    p.shape(union([lambda k,m=m:ell(k,m*42,-14,48,29,m*-.12) for m in(-1,1)]),'4A4658','17141F','000000',n='A08CFF',hi=.25)
    for m in(-1,1): p.shape(lambda k:(k.new_path(),k.move_to(m*16,-6),k.curve_to(m*32,-22,m*56,-32,m*72,-32),k.curve_to(m*70,-4,m*34,8,m*16,-6),k.close_path()),'FFFFFF','E6ECF8','17141F',n='FFFFFF',hi=0,sh=0,w=4); p.flat(lambda k:circ(k,m*42,-12,7.5),'17141F')
    brow(p,-46,-70,9,c=0); ow(p,0,48,10,11)
@face(89)
def _(p): squ(p,-24,11); brow(p,-44,-62,9,c=0); scream(p,8,38,60); mitt(p,-74,66,.4,.85); mitt(p,74,66,-.4,.85,-1)
# ------------------------------------------------------------------ things and hands, on no face
def pray(p,x,y,r,s):
    for m in(-1,1): hnd(p,at(x,y,r,(m*s,s),union([lambda k:(k.new_path(),k.move_to(1,-78),k.curve_to(15,-84,21,-66,21,-46),k.line_to(26,6),k.curve_to(36,24,44,44,46,62),k.line_to(14,66),k.curve_to(6,50,1,40,1,24),k.close_path()),lambda k:cap(k,12,0,14,-26,9)])))
@thing(82)
def _(p):
    pray(p,0,18,0,1.22)
    for m in(-1,1): p.shape(at(m*38,102,m*-.12,1,lambda k:poly(k,[(-24,-10),(24,-10),(27,14),(-27,14)],6)),'7AB8FF','2A62E0','0A2A80',n='5A9AFF')
    [p.ln(lambda k:(k.new_path(),k.move_to(m*62+m*i*10,-66+i*28),k.line_to(m*82+m*i*12,-80+i*30)),7,'FFC83A') for m in(-1,1) for i in range(2)]
@thing(63)
def _(p):
    p.shape(union([lambda k:ell(k,0,-16,94,86),lambda k:poly(k,[(-54,40),(54,40),(46,106),(-46,106)],16)]),'F4F6FC','B4BACC','4A5068',n='E0E8FF')
    for m in(-1,1): p.shape(lambda k:ell(k,m*40,-4,27,29,m*.15),'4A4E60','14161F','000000',n='FF5A6A',hi=0,sh=0)
    p.shape(lambda k:poly(k,[(0,30),(12,50),(-12,50)],5),'4A4E60','14161F','000000',n='FF5A6A',hi=0,sh=0); [p.ln(lambda k:(k.new_path(),k.move_to(x,78),k.line_to(x,102)),6,'5A6078',n='E0E8FF') for x in(-22,0,22)]; p.ln(lambda k:(k.new_path(),k.move_to(22,-98),k.line_to(10,-78),k.line_to(26,-66),k.line_to(16,-50)),5,'5A6078',n='E0E8FF')
@thing(64)
def _(p):
    p.ln(lambda k:(k.new_path(),k.move_to(46,-34),k.curve_to(104,-46,104,64,46,52)),20,'C8D8EC',n='BFD8FF') ; p.shape(lambda k:poly(k,[(-72,-56),(54,-56),(48,104),(-66,104)],16),'FFD95A','F59A12','9A4A00',n='FFB83A')
    [p.ln(lambda k:(k.new_path(),k.move_to(x,-14),k.line_to(x+(2 if x<0 else -2),80)),9,'FFF0B0',n='FFE08A') for x in(-40,-9,22)]
    p.shape(union([lambda k:ell(k,-58,-60,28,24),lambda k:ell(k,-24,-80,32,27),lambda k:ell(k,18,-78,32,26),lambda k:ell(k,48,-56,24,22),lambda k:k.rectangle(-62,-66,108,28),lambda k:cap(k,-50,-50,-50,-20,12)]),'FFFFFF','E8EEFA','8A98B8',n='F0F6FF')
@thing(65)
def _(p):
    [p.ln(lambda k:(k.new_path(),k.move_to(x,-56),k.curve_to(x-20,-74,x+18,-86,x,-108)),8,'C8D0E0',n='C8D8FF') for x in(-26,8)]
    p.shape(lambda k:ell(k,-6,86,100,24),'FFFFFF','C8D2E6','5A6A8A',n='DCE8FF'); p.ln(lambda k:(k.new_path(),k.move_to(58,-14),k.curve_to(112,-22,104,52,46,46)),15,'E2E8F4',n='DCE8FF'); p.shape(lambda k:(k.new_path(),k.move_to(-78,-30),k.line_to(66,-30),k.curve_to(66,50,40,84,-6,84),k.curve_to(-52,84,-78,50,-78,-30),k.close_path()),'FFFFFF','D0DAEC','5A6A8A',n='DCE8FF'); p.shape(lambda k:ell(k,-6,-30,72,19),'FFFFFF','E8EEF8','5A6A8A',n='DCE8FF',sh=0); p.shape(lambda k:ell(k,-6,-28,60,13),'A8643A','6A3414','3A1804',n='FF9A4A',sh=0,hi=0)
def bloom(p,x,y,s,r=0):
    g=lambda q:at(x,y,r,s,q); p.shape(g(union([lambda k:ell(k,-24,-6,28,38,.25),lambda k:ell(k,24,-6,28,38,-.25),lambda k:ell(k,0,8,36,34)])),'FF6A7A','D0102E','6A0014',n='FF3A5A'); p.shape(g(lambda k:ell(k,0,-22,30,24)),'FF8A94','E82A44','8A0018',n='FF5A74'); p.ln(g(lambda k:(k.new_path(),k.move_to(-14,-24),k.curve_to(-10,-38,14,-36,12,-22),k.curve_to(8,-10,-8,-14,-4,-24))),5,'8A0A20',n='FF9AAA'); p.ln(g(lambda k:(k.new_path(),k.move_to(-44,-14),k.curve_to(-22,10,-4,18,2,38))),5,'8A0A20',n='FF9AAA')
def leaf(p,x,y,r,s): p.shape(at(x,y,r,s,lambda k:(k.new_path(),k.move_to(0,0),k.curve_to(16,-26,50,-26,66,-4),k.curve_to(46,18,16,18,0,0),k.close_path())),'6AE07A','1A9A44','064A1C',n='4AF08A'); p.ln(at(x,y,r,s,lambda k:(k.new_path(),k.move_to(4,-1),k.line_to(52,-4))),4,'0A6A2A',n='4AF08A')
@thing(66)
def _(p): p.ln(lambda k:(k.new_path(),k.move_to(0,-20),k.curve_to(6,30,-4,70,0,114)),11,'1A8A3C',n='4AF08A'); leaf(p,2,62,-.35,1.15); leaf(p,-2,84,PI+.35,1.1); bloom(p,0,-58,1.12)
@thing(67)
def _(p): p.ln(lambda k:(k.new_path(),k.move_to(34,114),k.curve_to(62,20,60,-94,8,-94),k.curve_to(-22,-94,-34,-76,-38,-52)),11,'5A8A3A',n='8AC85A'); leaf(p,54,20,.9,.95); bloom(p,-46,-14,.92,2.75); [p.shape(at(x,y,r,1,lambda k:ell(k,0,0,15,9)),'E86A7A','A81A34','5A0014',n='FF5A74') for x,y,r in((-66,72,.4),(-20,98,-.3))]
@thing(68)
def _(p):
    g=lambda q:at(0,0,.72,1,q); p.shape(g(lambda k:cap(k,56,0,112,0,14)),'D08A4A','8A4A1A','3A1A04',n='FFB060'); p.shape(g(lambda k:poly(k,[(-110,-36),(50,-36),(50,26),(-96,38)],8)),'F2F6FC','A4AEC4','3A4260',n='DCE8FF'); p.ln(g(lambda k:(k.new_path(),k.move_to(-92,26),k.line_to(42,16))),6,'FFFFFF',n='FFFFFF'); p.shape(g(lambda k:circ(k,-88,-18,7)),'5A6480','3A4260',n='DCE8FF',sh=0,hi=0); [p.flat(g(lambda k:circ(k,x,0,4.5)),'FFE0A0') for x in(74,96)]
@thing(69)
def _(p):
    p.ln(lambda k:(k.new_path(),k.move_to(30,-48),k.curve_to(40,-86,66,-90,78,-74)),8,'C89A5A',n='FFC88A'); p.shape(lambda k:circ(k,-10,28,82),'6A6E84','15171F','000000',n='8A9AFF'); p.shape(at(30,-46,.5,1,lambda k:poly(k,[(-22,-14),(22,-14),(22,14),(-22,14)],5)),'7A7E94','2A2C38','000000',n='8A9AFF'); gl=lambda k:ell(k,-42,-8,20,12,-.7); p.shine(-42,-8,20,12,-.7,.75)
    q=lambda k:(k.new_path(),[k.line_to(84+(34 if i%2==0 else 14)*math.sin(i*PI/8),-78-(34 if i%2==0 else 14)*math.cos(i*PI/8)) for i in range(16)],k.close_path()); p.shape(q,'FFF6A0','FF8A1A','C83A00',n='FFC83A')
@thing(70)
def _(p):
    for x in(-48,-16,16,48): p.shape(lambda k:poly(k,[(x-7,-62),(x+7,-62),(x+7,-18),(x-7,-18)],4),'FF9ABC','F0407A','8A0A3C',n='FF7AB0'); p.shape(at(x,-80,0,1,lambda k:TEARQ(k,.5)),'FFF6A0','FF8A1A','C84A00',n='FFC83A')
    p.shape(lambda k:poly(k,[(-92,20),(92,20),(92,96),(-92,96)],16),'FFE2B0','F0A85A','9A5414',n='FFC88A'); p.ln(lambda k:(k.new_path(),k.move_to(-90,62),k.line_to(90,62)),9,'FFFFFF',n='FFFFFF')
    p.shape(union([lambda k:poly(k,[(-96,-26),(96,-26),(96,18),(-96,18)],16)]+[lambda k,i=i:cap(k,-78+i*39,10,-78+i*39,[34,24,40,26,36][i],15) for i in range(5)]),'FFC4DA','FF6FA5','B81A5A',n='FF7AC0'); [p.shape(lambda k:circ(k,x,-22,9),'FF6A6A','D8142A','7A0010',n='FF4A5A') for x in(-66,0,66)]
@thing(72)
def _(p):
    z=[(6,-60),(-14,-22),(12,2),(-10,34),(4,120)]
    for m in(-1,1):
        s_=lambda k:(k.new_path(),[k.line_to(x,y) for x,y in z],k.line_to(m*160,140),k.line_to(m*160,-140),k.line_to(6,-140),k.close_path()); sf=C.ImageSurface(C.FORMAT_A8,S*4,S*4); k=C.Context(sf); k.scale(4,4); k.translate(132,132); heart(k,0,6,98); k.clip(); s_(k); k.fill(); sf.flush(); a=np.frombuffer(bytes(sf.get_data()),np.uint8).reshape(S*4,-1)[:,:S*4]; cs,_=cv2.findContours((a>127).astype('uint8'),cv2.RETR_EXTERNAL,cv2.CHAIN_APPROX_NONE); c0=max(cs,key=len)[::3,0].astype(float)/4-132
        p.shape(at(m*8,0,m*.10,1,lambda k:(k.new_sub_path(),[k.line_to(*q) for q in c0],k.close_path())),'FF7A9A','E0123F','7A0020',n='FF4F7A')
    p.shine(-64,-46,16,9,-.7)
@thing(73)
def _(p):
    p.shape(union([lambda k:ell(k,0,72,100,34),lambda k:ell(k,2,26,74,32),lambda k:ell(k,0,-16,50,28),lambda k:(k.new_path(),k.move_to(-34,-26),k.curve_to(-24,-60,30,-56,10,-104),k.curve_to(58,-86,58,-40,36,-14),k.close_path())]),'B8764A','6E3A1A','341404',n='FFA05A'); [we(p,m*30,20,21,0,.1,.5) for m in(-1,1)]; smile(p,54,28,20)
@thing(74)
def _(p): p.shape(lambda k:poly(k,[(34,-118),(-66,16),(-10,16),(-36,118),(70,-26),(12,-26)],7),'FFF29A','FF9A12','B84A00',n='FFD83A')
def digits(p,q): hnd(p,union(q))
def folds(p,l,w=6): [p.ln(lambda k:(k.new_path(),k.move_to(*a),k.line_to(*b)),w,p.hand[2],n='FFB84A') for a,b in l]
@thing(77)
def _(p): q=lambda k:(k.new_path(),k.move_to(4,44),k.curve_to(-6,-10,-34,-34,-60,-16),k.curve_to(-88,8,-76,56,-24,60)); digits(p,[lambda k:cap(k,20,30,8,-88,15),lambda k:cap(k,42,34,50,-80,15),lambda k:cap(k,56,44,86,-52,14),lambda k:ell(k,24,58,46,44),(q,29),lambda k:k.rectangle(-16,84,74,34)]); folds(p,[((24,-2),(26,24)),((46,4),(44,30))])
@thing(78)
def _(p): digits(p,[lambda k:ell(k,0,56,48,46),lambda k:cap(k,-18,30,-42,-90,16),lambda k:cap(k,18,30,44,-90,16),lambda k:k.rectangle(-34,84,68,34)]); folds(p,[((-14,48),(-14,78)),((10,46),(10,76))]); hnd(p,union([lambda k:cap(k,34,66,-20,52,15)]))
@thing(79)
def _(p):
    digits(p,[lambda k:ell(k,34,34,52,54),lambda k:k.rectangle(60,30,52,44)]); folds(p,[((58,6),(82,2)),((62,26),(88,24))])
    hnd(p,union([lambda k:ell(k,-34,40,44,44),lambda k:cap(k,-30,20,18,-66,14),lambda k:cap(k,-42,18,-4,-72,14),lambda k:cap(k,-54,20,-28,-60,13),lambda k:k.rectangle(-112,34,56,44)])); folds(p,[((-14,12),(8,-34)),((-34,8),(-16,-34))])
@thing(80)
def _(p): digits(p,[lambda k:poly(k,[(-76,-52),(76,-52),(78,40),(44,78),(-52,78),(-78,40)],28)]+[lambda k,i=i:ell(k,-57+i*38,-46,22,28) for i in range(4)]+[lambda k:k.rectangle(-46,70,90,46)]); folds(p,[((-38,-56),(-38,0)),((0,-56),(0,-2)),((38,-56),(38,0))],7); hnd(p,union([lambda k:cap(k,-58,30,24,20,19)]))
@thing(81)
def _(p):
    p.shape(at(-88,2,-.5,1,lambda k:poly(k,[(-26,-36),(20,-36),(20,36),(-26,36)],8)),'7AB8FF','2A62E0','0A2A80',n='5A9AFF'); p.shape(at(88,2,.5,1,lambda k:poly(k,[(-20,-36),(26,-36),(26,36),(-20,36)],8)),'FF9A9A','E0324A','7A0014',n='FF6A7A')
    digits(p,[lambda k:poly(k,[(80,-34),(10,-44),(-30,-10),(-10,16),(26,2),(70,48),(88,22)],18)]); hnd(p,union([lambda k:poly(k,[(-80,-34),(-16,-34),(44,14),(20,60),(-20,62),(-84,26)],20)]+[lambda k,i=i:cap(k,22-i*17,34+i*10,38-i*17,54+i*9,12) for i in range(4)])); folds(p,[((26-i*17,26+i*10),(36-i*17,44+i*10)) for i in range(4)],5); hnd(p,union([lambda k:cap(k,-10,-30,24,-34,15)]))
@thing(83)
def _(p): digits(p,[lambda k:poly(k,[(-48,0),(48,0),(50,64),(30,86),(-34,86),(-50,60)],20),lambda k:cap(k,-28,20,-28,-94,17),lambda k:k.rectangle(-32,78,62,38)]); folds(p,[((-8,2),(-8,34)),((14,2),(14,34)),((34,6),(34,34))]); hnd(p,union([lambda k:cap(k,-36,54,14,48,16)]))
@thing(84)
def _(p): digits(p,[lambda k:poly(k,[(-48,0),(48,0),(50,64),(30,86),(-34,86),(-50,60)],20),lambda k:cap(k,34,20,42,-66,15),lambda k:k.rectangle(-32,78,62,38)]); folds(p,[((-28,2),(-28,34)),((-8,2),(-8,34)),((14,2),(14,34))]); hnd(p,union([lambda k:cap(k,-36,54,14,48,16)]))
@thing(85)
def _(p): digits(p,[lambda k:poly(k,[(-46,0),(48,0),(50,64),(30,88),(-34,88),(-50,60)],20),lambda k:cap(k,-32,20,-32,-86,16),lambda k:cap(k,36,20,46,-68,15),lambda k:cap(k,-36,58,-92,6,16),lambda k:k.rectangle(-32,80,62,36)]); folds(p,[((-10,2),(-10,36)),((14,2),(14,36))]); p.shape(lambda k:heart(k,80,-96,19,.2),'FF7A9E','E8104E','8A0A3C',n='FF4F8A')
@thing(86)
def _(p):
    p.shape(lambda k:cap(k,-94,-92,-94,112,8),'FFF0B0','D89A2A','7A4A00',n='FFD86A'); p.shape(lambda k:(k.new_path(),k.move_to(-86,-92),k.curve_to(-40,-116,0,-66,46,-86),k.curve_to(70,-96,90,-96,108,-88),k.line_to(108,36),k.curve_to(80,26,60,28,40,38),k.curve_to(0,56,-40,10,-86,34),k.close_path()),'FF4A3A','D00A1A','6A0010',n='FF3A3A')
    q=lambda k:(k.new_path(),[k.line_to(10+(38 if i%2==0 else 15)*math.sin(i*PI/5),-26-(38 if i%2==0 else 15)*math.cos(i*PI/5)) for i in range(10)],k.close_path()); p.shape(q,'FFF27A','FFC81A','C86A00',n='FFE24A',sh=.2)
@face(23)       # its mouth is cut out of the body itself
def _(p): dot(p,14,-52,15); p.shine(8,-60,5,5)
def weak(p):
    if p.t['n']==11: return
    for q in(p,):
        t=p.t; bd=candy if t['kind']=='soft' else t['body']
        if t['kind']=='soft':
            fill(p.c,disc,lin(-R,-30,R,34,(0,'FF8A3A',1),(.5,'FF5A4A',1),(1,'E8306A',1))); inner(p.c,disc,'7A0A20',.55,-6,-12,14); inner(p.c,disc,'FFFFFF',.55,6,11,6); gloss(p.c,disc)
            f=at(0,0,0,(.86,-.86),thumb); shadow(p.c,f,'7A0A20',.5,7,6); fill(p.c,f,lin(0,-64,0,64,(0,'FFFFFF',1),(1,'FFE0DC',1)))
        elif t['kind']=='flat': bd(p.c,'red'); f=at(0,0,0,(.8,-.8),thumb); line(p.c,f,15,col('1E1A2A')); fill(p.c,f,W)
        else: bd(p.c,'red'); G(p.c,at(0,0,0,(.8,-.8),thumb),'FF7A5A',7)
E[76]=(None,weak)
def hatted(im,which):
    h=TET if which=='tet' else NOEL; o=im.copy(); o.alpha_composite(h,(0,0) if which=='tet' else (0,0)); return o
def make(t,i):
    mood,f=E[i]; p=Pen(t,mood,mood is None)
    if t['n']==11 and i==76: return Image.open(BUNDLE+'/face_11_like_base@3x.png').convert('RGBA').transpose(Image.FLIP_TOP_BOTTOM)
    f(p)
    if mood is None:
        im=A2(p.sf)
        if i==76: return hatted_ball(im,t)
        if t['kind']=='gem': im=facet(im)
        if t['kind']=='flat':
            a=np.array(im)[...,3]; g=cv2.GaussianBlur(cv2.dilate((a>90).astype('uint8')*255,cv2.getStructuringElement(cv2.MORPH_ELLIPSE,(17,17))),(0,0),1.2); w=Image.new('RGBA',(S,S),(255,255,255,0)); w.putalpha(Image.fromarray(g)); w.alpha_composite(im); im=w
        return im
    b,c=new()
    if t.get('hat'): c.translate(0,24); c.scale(.86,.86)
    t['body'](c,mood) if not t.get('hat') else from_pil2(c,ball_small(t,mood))
    if i==23:     # the bite
        a=arr(b); m=np.full((S,S),255,'uint8'); s=t['s']; cx,cy=132,132+t['dy']; cv2.fillPoly(m,[np.array([(cx-6*s,cy+4*s),(cx+170,cy-62*s),(cx+170,cy+70*s)],'int32')],0,cv2.LINE_AA); a=(a.astype('float32')*(cv2.GaussianBlur(m,(0,0),.8)[...,None]/255)).astype('uint8'); b,c=new(); put(c,a)
    im=A2(b)
    if t.get('hat') and i!=24: im=hatted(im,t['hat'])
    im.alpha_composite(A2(p.sf))
    if t.get('hat') and i==24: im=hatted(im,t['hat'])
    return im
def ball_small(t,mood): s,k=new(); t['body'](k,mood); return A2(s).resize((int(S*.86),)*2,Image.LANCZOS)
def from_pil2(c,im): o=Image.new('RGBA',(S,S)); o.paste(im,((S-im.width)//2,S-im.height-2)); c.save(); c.identity_matrix(); from_pil(c,o); c.restore()
def hatted_ball(im,t):
    if not t.get('hat'): return im
    o=Image.new('RGBA',(S,S)); q=im.resize((int(S*.86),)*2,Image.LANCZOS); o.paste(q,((S-q.width)//2,S-q.height-2)); return hatted(o,t['hat'])
