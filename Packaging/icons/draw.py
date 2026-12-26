import cairocffi as C, math, random, numpy as np, cv2, sys
from PIL import Image, ImageFilter
S=1024; P=math.pi; rng=random.Random(7)
def new(): s=C.ImageSurface(C.FORMAT_ARGB32,S,S); return s,C.Context(s)
def col(h,a=1): return tuple(int(h[i:i+2],16)/255 for i in(0,2,4))+(a,)
def toimg(s): s.flush(); a=np.frombuffer(bytes(s.get_data()),np.uint8).reshape(S,S,4).astype('float32').copy(); m=np.maximum(a[...,3:],1)/255; a[...,:3]=np.clip(a[...,:3]/m,0,255); return Image.fromarray(a[...,[2,1,0,3]].astype('uint8'))
def mesh(cs):                                    # a soft field from colours at four corners and blobs
    g=np.array([[[int(h[i:i+2],16) for i in(0,2,4)] for h in r] for r in cs],'float32'); return cv2.resize(g,(S,S),interpolation=cv2.INTER_CUBIC).clip(0,255)
def blob(a,x,y,r,h,o):
    yy,xx=np.mgrid[0:S,0:S].astype('float32'); m=np.exp(-(((xx-x)**2+(yy-y)**2)/(2*(r*.5)**2)))[...,None]*o; return a*(1-m)+np.array([int(h[i:i+2],16) for i in(0,2,4)],'float32')*m
def img(a): return Image.fromarray(a.clip(0,255).astype('uint8')).convert('RGBA')
def fpath(c,cx=512,cy=512,k=1.0):                # a speech bubble of the mod's own with a Z cut out of it
    c.save(); c.translate(cx,cy-14); c.scale(k,k); c.new_path()
    r=300; a0,a1=2.62,2.02                        # the tail leaves the ring between these two angles, down on the left
    c.arc(0,0,r,a0,a1+2*P)
    c.curve_to(-160,300,-196,342,-262,352); c.curve_to(-286,354,-294,336,-278,320); c.curve_to(-250,286,-244,214,r*math.cos(a0),r*math.sin(a0)); c.close_path()
    pts=[(-128,-150),(134,-150),(134,-84),(-28,84),(134,84),(134,152),(-134,152),(-134,86),(28,-82),(-128,-82)]; q=20
    for n in range(len(pts)):                    # the corners rounded
        x,y=pts[n]; xa,ya=pts[n-1]; xb,yb=pts[(n+1)%len(pts)]; la=math.hypot(xa-x,ya-y); lb=math.hypot(xb-x,yb-y); m=min(q,la/3,lb/3)
        p=(x+(xa-x)*m/la,y+(ya-y)*m/la); e=(x+(xb-x)*m/lb,y+(yb-y)*m/lb); (c.line_to if n else c.move_to)(*p); c.curve_to(x+(p[0]-x)*.4,y+(p[1]-y)*.4,x+(e[0]-x)*.4,y+(e[1]-y)*.4,*e)
    c.close_path(); c.restore()
def mask(path): s,c=new(); c.set_fill_rule(C.FILL_RULE_EVEN_ODD); path(c); c.set_source_rgb(1,1,1); c.fill(); return toimg(s).getchannel('A')
def paint(src,m): o=Image.new('RGBA',(S,S)); o.paste(src,(0,0),m); return o
def lin(stops,x0=0,y0=0,x1=0,y1=S): s,c=new(); g=C.LinearGradient(x0,y0,x1,y1); [g.add_color_stop_rgba(o,*col(h)) for o,h in stops]; c.set_source(g); c.paint(); return toimg(s)
def glow(m,h,sig,a): b=m.filter(ImageFilter.GaussianBlur(sig)).point(lambda v:min(255,int(v*a))); o=Image.new('RGBA',(S,S),tuple(int(h[i:i+2],16) for i in(0,2,4))+(0,)); o.putalpha(b); return o
def shift(im,dx,dy): o=Image.new(im.mode,im.size); o.paste(im,(dx,dy)); return o
def inner(m,h,dx,dy,sig,a):                      # light or shade along the inside of an edge
    inv=shift(m,dx,dy).point(lambda v:255-v).filter(ImageFilter.GaussianBlur(sig)); e=Image.fromarray((np.array(inv).astype('float32')*np.array(m)/255*a).clip(0,255).astype('uint8')); o=Image.new('RGBA',(S,S),tuple(int(h[i:i+2],16) for i in(0,2,4))+(0,)); o.putalpha(e); return o
F=lambda k=1.0,cx=505,cy=512:mask(lambda c:fpath(c,cx,cy,k))
def star(c,x,y,r,a=1): c.set_source_rgba(1,1,1,a); c.new_path(); [c.line_to(x+(r if i%2==0 else r*.14)*math.sin(i*P/4),y-(r if i%2==0 else r*.14)*math.cos(i*P/4)) for i in range(8)]; c.close_path(); c.fill()
def comp(*l): o=l[0].copy(); [o.alpha_composite(x) for x in l[1:]]; return o
def glass():
    a=mesh([['5B2BFF','2E6BFF'],['FF4FA0','18C8FF']]); a=blob(a,250,820,520,'FF7A5A',.8); a=blob(a,840,220,460,'63E6FF',.8); a=blob(a,500,480,420,'8A5CFF',.6); bg=img(a); m=F(1.08); soft=bg.filter(ImageFilter.GaussianBlur(36)); lens=Image.blend(soft,Image.new('RGBA',(S,S),(255,255,255,255)),.50)
    return comp(bg,shift(glow(m,'1A0A60',34,.75),0,26),paint(lens,m),inner(m,'FFFFFF',10,14,7,1.0),inner(m,'FFFFFF',-8,-10,6,.75),inner(m,'5030C0',-16,-26,26,.35))
def gold():
    a=mesh([['2A2A30','141418'],['0A0A0C','1C1A18']]); a=blob(a,520,430,560,'4A3A1A',.55); bg=img(a); m=F(1.08); g=lin([(0,'FFF6C8'),(.22,'F6CE62'),(.42,'B97A16'),(.52,'FFE89A'),(.72,'D99A2A'),(1,'8A5208')],260,150,760,880); s,c=new()
    for i in range(3): c.set_source_rgba(*col('E8B850',.34-.09*i)); c.set_line_width(5-i); c.arc(512,512,430+i*26,0,2*P); c.stroke()
    star(c,742,258,64); star(c,300,742,38,.9); return comp(bg,toimg(s) if False else ring3(s),shift(glow(m,'000000',26,.9),0,20),paint(g,m),inner(m,'FFFFFF',5,7,3,.95),inner(m,'5A3200',-7,-9,5,.8),stars(((742,250,66),(306,760,40))))
def ring3(s): return toimg(s)
def stars(l): s,c=new(); [star(c,*q) for q in l]; i=toimg(s); return comp(i.filter(ImageFilter.GaussianBlur(9)),i)
def neon():
    a=mesh([['1B0B3A','0B1030'],['12062A','2A0A40']]); a=blob(a,300,300,420,'5A1AB0',.45); a=blob(a,760,760,460,'0A5AB0',.45); bg=img(a); s,c=new(); c.set_source_rgba(.4,.5,1,.10); c.set_line_width(3)
    for y in range(64,1024,96): c.move_to(0,y); c.line_to(S,y); [(c.move_to(((y//96)%2)*96+x*192,y),c.line_to(((y//96)%2)*96+x*192,y+96)) for x in range(6)]; c.stroke()
    def tube(h,w,k): s,c=new(); fpath(c,505,512,k); c.set_line_join(C.LINE_JOIN_ROUND); c.set_line_width(w); c.set_source_rgba(*col(h)); c.stroke(); return toimg(s)
    o=comp(bg,toimg(s))
    for h,k in(('FF2E9A',1.16),('27D8FF',.98)): t=tube(h,20,k); o=comp(o,t.filter(ImageFilter.GaussianBlur(60)),t.filter(ImageFilter.GaussianBlur(24)),t.filter(ImageFilter.GaussianBlur(9)),t,tube('FFFFFF',7,k))
    return o
def aurora():
    a=mesh([['0A1440','0A2A5A'],['06122E','0A1C44']])
    for x,y,r,h,o in((220,300,430,'20E8A0',.75),(520,240,380,'2AC8FF',.7),(820,340,420,'A050FF',.8),(400,520,360,'18B890',.45),(720,560,340,'FF5AC8',.4)): a=blob(a,x,y,r,h,o)
    bg=img(a); s,c=new(); [(c.set_source_rgba(1,1,1,rng.uniform(.3,.95)),c.arc(rng.uniform(0,S),rng.uniform(0,620),rng.uniform(1.6,4.6),0,2*P),c.fill()) for _ in range(70)]
    for h,base,amp in(('0C2350',800,120),('071634',880,90)): c.new_path(); c.move_to(0,S); [c.line_to(x,base-amp*abs(math.sin(x*.0061+amp))-amp*.35*math.sin(x*.017)) for x in range(0,S+16,16)]; c.line_to(S,S); c.close_path(); c.set_source_rgb(*col(h)[:3]); c.fill()
    m=F(1.06); return comp(bg,toimg(s),glow(m,'9AFFE8',46,.95),shift(glow(m,'041030',14,.6),0,10),paint(lin([(0,'FFFFFF'),(1,'C8F4FF')]),m),inner(m,'5AB0E8',-6,-10,10,.5))
def sunset():
    a=np.array(lin([(0,'2A1464'),(.32,'8A2A8A'),(.55,'FF5A6A'),(.70,'FFB04A'),(1,'FFD880')]).convert('RGB')).astype('float32'); bg=img(a); s,c=new(); g=C.LinearGradient(0,250,0,770); g.add_color_stop_rgba(0,*col('FFF3A0')); g.add_color_stop_rgba(1,*col('FF5A7A')); c.arc(512,510,300,0,2*P); c.set_source(g); c.fill(); sun=toimg(s); s,c=new(); g=C.LinearGradient(0,690,0,S); g.add_color_stop_rgba(0,*col('5A1A70')); g.add_color_stop_rgba(1,*col('1A0A3C')); c.rectangle(0,700,S,324); c.set_source(g); c.fill()
    for i in range(9): c.set_source_rgba(*col('FFB870',.75-.07*i)); w=280-i*22+(i%2)*36; c.rectangle(512-w,722+i*32,2*w,7); c.fill()
    m=F(1.02); return comp(bg,sun.filter(ImageFilter.GaussianBlur(50)),sun,toimg(s),shift(glow(m,'3A0A50',26,.8),0,18),paint(lin([(0,'FFFFFF'),(1,'FFE9DC')]),m),inner(m,'FF8A8A',-6,-10,10,.5))
def ruby(): 
    from PIL import ImageEnhance
    return None
def festive(bgc,bl,parts,fc,edge,extra=None):
    a=mesh(bgc); [a:=blob(a,*b) for b in bl]; bg=img(a); m=F(1.0,505,520); L=[bg]+([extra] if extra else [])+[shift(glow(m,'2A0008',28,.85),0,20),paint(lin(fc,260,150,760,880),m),inner(m,'FFFFFF',5,7,4,.9),inner(m,edge,-7,-10,7,.6)]
    for im,x,y,w,r in parts: im=im.rotate(r,Image.BICUBIC,expand=True); k=w/im.width; im=im.resize((w,int(im.height*k)),Image.LANCZOS); t=Image.new('RGBA',(S,S)); t.paste(im,(x,y),im); sh=Image.new('RGBA',(S,S),(30,0,10,0)); sh.putalpha(t.getchannel('A').filter(ImageFilter.GaussianBlur(12)).point(lambda v:int(v*.5))); L+=[shift(sh,0,14),t]
    return comp(*L)
def cut(x0,y0,x1,y1,poly=None,hsv=None):
    sys.path.insert(0,'/tmp'); import fest; q=fest.a[y0:y1,x0:x1].copy()
    if poly: pm=np.zeros(q.shape[:2],'uint8'); cv2.fillPoly(pm,[np.array([(x-x0,y-y0) for x,y in poly],'int32')],255); q[...,3]=np.minimum(q[...,3],cv2.GaussianBlur(pm,(0,0),.8))
    if hsv: q[...,3]=(q[...,3]*hsv(q[...,0].astype(int),q[...,1].astype(int),q[...,2].astype(int))).astype('uint8')
    i=Image.fromarray(q); i=i.crop(i.getchannel('A').point(lambda v:255 if v>40 else 0).getbbox()); return i.resize((i.width*2,i.height*2),Image.LANCZOS)
def tet():
    notblue=lambda r,g,b:~((b>r+25)&(b>g))
    branch=cut(0,0,335,200,[(0,200),(0,180),(40,152),(5,158),(3,90),(38,92),(38,64),(62,64),(62,84),(80,84),(80,60),(102,60),(102,92),(122,96),(121,66),(139,62),(138,42),(106,50),(106,16),(138,18),(139,38),(150,36),(160,10),(192,12),(222,20),(240,2),(254,4),(250,34),(264,50),(264,30),(288,30),(288,46),(330,28),(330,74),(296,72),(298,92),(268,92),(262,70),(262,102),(232,106),(210,117),(184,112),(180,96),(172,100),(172,116),(146,114),(126,118),(126,136),(108,146),(100,160),(74,160),(20,198)],notblue); fl=cut(255,255,340,335,None,lambda r,g,b:~((b>r+25)&(b>g))&(b<170)); s,c=new()
    for i in range(5): c.set_source_rgba(*col('FFD56A',.20-.02*i)); c.set_line_width(4); c.arc(512,520,300+i*52,0,2*P); c.stroke()
    return festive([['FF4A3A','E01A28'],['C40A20','8A0418']],[(512,420,560,'FF6A4A',.5)],[(branch,-14,-6,640,0),(fl,770,770,230,-10)],[(0,'FFF6C8'),(.3,'FFD45A'),(.55,'F0A820'),(.7,'FFE69A'),(1,'D8860C')],'8A4000',toimg(s))
def noel():
    hat=[(66,520),(80,506),(100,490),(125,471),(150,458),(180,447),(210,442),(240,442),(262,447),(280,459),(288,468),(292,440),(280,413),(262,396),(240,390),(222,390),(190,374),(150,360),(120,356),(80,366),(40,388),(16,430),(16,470),(24,496),(2,515),(2,540),(25,558),(50,558),(68,540)]
    h=cut(0,356,296,560,hat,lambda r,g,b:~((b>r+60)&(b>g+40))); s,c=new()
    for _ in range(80): x,y,r=rng.uniform(0,S),rng.uniform(0,860),rng.uniform(4,15); c.set_source_rgba(1,1,1,rng.uniform(.35,.95)); c.arc(x,y,r,0,2*P); c.fill()
    c.set_source_rgb(.93,.97,1); c.new_path(); c.move_to(0,S); [c.line_to(x,880-46*math.sin(x*.0052+.6)-14*math.sin(x*.02)) for x in range(0,S+16,16)]; c.line_to(S,S); c.fill(); gift=None
    o=festive([['1A7A54','0C5A40'],['0A4632','06301F']],[(512,420,560,'2AB078',.5)],[(h,300,70,480,0)],[(0,'FFFFFF'),(1,'E2EDF8')],'6A90B8',toimg(s)); return o
def facets():                                    # flat cuts of a stone, each its own blue
    g=random.Random(11); pts=[(x*128+g.uniform(-46,46),y*128+g.uniform(-46,46)) for y in range(-1,10) for x in range(-1,10)]; sd=cv2.Subdiv2D((-400,-400,2000,2000)); [sd.insert(p) for p in pts]; s,c=new(); cs=['EAF6FF','BFE2FF','8CC4FF','5C9BFF','A9B8FF','7F7CFF','D6EEFF','3F74E8']
    for t in sd.getTriangleList(): h=g.choice(cs); gr=C.LinearGradient(t[0],t[1],t[4],t[5]); gr.add_color_stop_rgba(0,*col(h)); gr.add_color_stop_rgba(1,*[min(1,v*1.22) for v in col(h)[:3]],1); c.new_path(); c.move_to(t[0],t[1]); c.line_to(t[2],t[3]); c.line_to(t[4],t[5]); c.close_path(); c.set_source(gr); c.fill_preserve(); c.set_source_rgba(1,1,1,.55); c.set_line_width(2.4); c.stroke()
    return toimg(s)
def diamond():
    a=mesh([['2A0E6A','0E1A5A'],['12083A','3A0E6A']]); a=blob(a,512,500,520,'7A3AFF',.65); bg=img(a); m=F(1.06); return comp(bg,glow(m,'9A7AFF',70,.9),shift(glow(m,'080020',20,.7),0,16),paint(facets(),m),inner(m,'FFFFFF',5,7,4,.95),inner(m,'2A2A90',-8,-10,8,.7),stars(((760,250,84),(262,640,46),(650,800,50))))
def plain():                                     # the mod's two colours
    a=mesh([['FFA53A','FF7A1A'],['FF6A00','FF4A00']]); bg=img(a); m=F(1.1); return comp(bg,shift(glow(m,'8A2A00',30,.5),0,18),paint(lin([(0,'FFFFFF'),(1,'FFF1E4')]),m))
def ocean():
    a=mesh([['12B8FF','0A6CFF'],['0A4CE8','0830B0']]); a=blob(a,240,200,460,'6AF0FF',.6); bg=img(a); s,c=new(); [(c.set_source_rgba(1,1,1,.07+.05*(i%3)),c.arc(x,y,r,0,2*P),c.fill()) for i,(x,y,r) in enumerate(((150,840,120),(880,180,90),(900,800,170),(110,230,60),(720,930,60)))]; m=F(1.1)
    return comp(bg,toimg(s),shift(glow(m,'041A60',34,.7),0,22),paint(lin([(0,'FFFFFF'),(1,'DCEBFF')]),m),inner(m,'5A8AE8',-6,-10,10,.5))
ALL=[('Cam',plain),('Bien_Xanh',ocean),('Liquid_Glass',glass),('Vang_Den',gold),('Neon',neon),('Cuc_Quang',aurora),('Hoang_Hon',sunset),('Tet',tet),('Noel',noel),('Kim_Cuong',diamond)]
if __name__=='__main__':
    import os; here=os.path.dirname(os.path.abspath(__file__)); sh=Image.new('RGB',(5*300+20,2*300+20),(20,21,25)); mk=Image.new('L',(840,840)); from PIL import ImageDraw; ImageDraw.Draw(mk).rounded_rectangle((0,0,839,839),190,fill=255); mk=mk.resize((280,280),Image.LANCZOS)
    for i,(n,f) in enumerate(ALL):
        o=f().convert('RGB'); sh.paste(o.resize((280,280),Image.LANCZOS),(20+i%5*300,20+i//5*300),mk)
        for t,w in(('@2x',120),('@3x',180),('@2x~ipad',152)): o.resize((w,w),Image.LANCZOS).quantize(256,dither=Image.FLOYDSTEINBERG).save(f'{here}/PV_{n}{t}.png',optimize=False)
    sh.save('/tmp/icons.png')
