import cairocffi as C, math, os, numpy as np, cv2
from PIL import Image, ImageDraw, ImageFont
S=264; R=118; PI=math.pi
def new(): s=C.ImageSurface(C.FORMAT_ARGB32,S,S); c=C.Context(s); c.translate(S/2,S/2); return s,c
def col(h,a=1): return tuple(int(h[i:i+2],16)/255 for i in(0,2,4))+(a,)
def st(p,stops):
    for o,h,a in stops: p.add_color_stop_rgba(o,*col(h,a))
    return p
def rad(x0,y0,r0,x1,y1,r1,*q): return st(C.RadialGradient(x0,y0,r0,x1,y1,r1),q)
def lin(x0,y0,x1,y1,*q): return st(C.LinearGradient(x0,y0,x1,y1),q)
def circ(c,x,y,r): c.new_sub_path(); c.arc(x,y,r,0,2*PI); c.close_path()
def ell(c,x,y,a,b,rot=0): c.save(); c.translate(x,y); c.rotate(rot); c.scale(a,b); circ(c,0,0,1); c.restore()
def heart(c,x,y,s,rot=0):
    c.save(); c.translate(x,y); c.rotate(rot); c.scale(s,s); c.new_sub_path(); c.move_to(0,.95)
    c.curve_to(-.30,.74,-1.1,.30,-1.1,-.32); c.curve_to(-1.1,-.82,-.76,-1.0,-.52,-1.0); c.curve_to(-.26,-1.0,-.08,-.84,0,-.62)
    c.curve_to(.08,-.84,.26,-1.0,.52,-1.0); c.curve_to(.76,-1.0,1.1,-.82,1.1,-.32); c.curve_to(1.1,.30,.30,.74,0,.95); c.close_path(); c.restore()
def thumb(c,k=1.0):
    c.save(); c.scale(k,k); c.new_path()
    c.move_to(-24,-6); c.curve_to(-9,-18,1,-35,4,-56); c.curve_to(7,-74,22,-77,31,-67); c.curve_to(41,-54,34,-35,28,-20)
    c.line_to(54,-20); c.curve_to(74,-20,78,1,65,8); c.curve_to(76,15,72,31,60,33); c.curve_to(67,43,60,54,49,55)
    c.curve_to(52,66,44,73,33,73); c.line_to(4,73); c.curve_to(-8,73,-16,69,-24,62); c.close_path()
    x,y,w,h,r=-68,-12,34,82,13
    c.new_sub_path(); c.arc(x+w-r,y+r,r,-PI/2,0); c.arc(x+w-r,y+h-r,r,0,PI/2); c.arc(x+r,y+h-r,r,PI/2,PI); c.arc(x+r,y+r,r,PI,1.5*PI); c.close_path(); c.restore()
def arr(s): s.flush(); return np.frombuffer(bytearray(s.get_data()),np.uint8).reshape(S,S,4).copy()
def put(c,a):
    im=C.ImageSurface.create_for_data(bytearray(a.tobytes()),C.FORMAT_ARGB32,S,S); c.save(); c.identity_matrix(); c.set_source_surface(im,0,0); c.paint(); c.restore()
def blurred(c,draw,sig,clip=None):
    s,k=new(); draw(k); a=cv2.GaussianBlur(arr(s),(0,0),sig)
    if clip: c.save(); clip(c); c.clip()
    put(c,a)
    if clip: c.restore()
def shadow(c,path,color,a,dy=6,sig=5,clip=None,dx=0,stroke=0):
    def d(k):
        k.translate(dx,dy); path(k); k.set_source_rgba(*col(color,a))
        if stroke: k.set_line_width(stroke); k.set_line_cap(C.LINE_CAP_ROUND); k.set_line_join(C.LINE_JOIN_ROUND); k.stroke()
        else: k.fill()
    blurred(c,d,sig,clip)
def line(c,path,w,src):
    path(c); c.set_line_cap(C.LINE_CAP_ROUND); c.set_line_join(C.LINE_JOIN_ROUND); c.set_line_width(w)
    c.set_source(src) if not isinstance(src,tuple) else c.set_source_rgba(*src); c.stroke()
def fill(c,path,src): path(c); c.set_source(src) if not isinstance(src,tuple) else c.set_source_rgba(*src); c.fill()
disc=lambda c,r=R:circ(c,0,0,r)
def inner(c,path,color,a,dx,dy,sig):       # a shade along the inside of an edge
    def d(k):
        k.set_source_rgba(*col(color,a)); k.paint(); k.save(); k.translate(dx,dy); path(k); k.set_operator(C.OPERATOR_CLEAR); k.fill(); k.restore()
    blurred(c,d,sig,path)
W=(1,1,1,1)
def white(a): return (1,1,1,a)

# ---------------------------------------------------------------- A: kẹo bóng, mắt long lanh
def A():
    o={}
    def ball(c,stops,deep,glow):
        fill(c,disc,rad(-40,-52,6,6,16,R*1.2,*stops)); inner(c,disc,deep,.55,-8,-14,14); inner(c,disc,'FFFFFF',.5,7,12,7)
        blurred(c,lambda k:fill(k,lambda k:ell(k,0,84,70,26),col(glow,.75)),13,disc)
        blurred(c,lambda k:fill(k,lambda k:ell(k,-42,-76,34,15,-.55),white(.95)),5,disc); fill(c,lambda k:ell(k,-78,-44,7,10,.6),white(.75))
    Y=((0,'FFF4A3',1),(.42,'FFD23E',1),(.8,'FFA421',1),(1,'FB8416',1))
    def face(c,cheek=36,a=.75):
        ball(c,Y,'E05A00','FFE98A')
        for m in(-1,1): blurred(c,lambda k:fill(k,lambda k:ell(k,m*74,cheek,19,13),col('FF4F6A',a)),6,disc)
    def eye(c,x,y,a,b,look=0):
        p=lambda k:ell(k,x,y,a,b); shadow(c,p,'B04A00',.5,4,4)
        fill(c,p,lin(0,y-b,0,y+b,(0,'24100A',1),(.55,'4A2012',1),(1,'B4622A',1)))
        fill(c,lambda k:ell(k,x-a*.28,y-b*.40,a*.42,b*.34),W); fill(c,lambda k:ell(k,x+a*.34,y+b*.36,a*.20,b*.16),white(.9))
    ink=lin(0,-60,0,80,(0,'5A2410',1),(1,'33120A',1)); brow=lin(0,-90,0,-40,(0,'C4661A',1),(1,'9C4710',1))
    def thumbs(c):
        shadow(c,thumb,'10006A',.55,8,7); fill(c,thumb,lin(0,-70,0,74,(0,'FFFFFF',1),(.6,'F3F0FF',1),(1,'C9C4FF',1))); inner(c,thumb,'5B4BE0',.45,-3,-5,4)
    b,c=new(); fill(c,disc,lin(-R,-30,R,34,(0,'9A2BFF',1),(.4,'5A33FF',1),(.75,'1E66FF',1),(1,'0AA0FF',1))); inner(c,disc,'16007A',.6,-6,-12,14); inner(c,disc,'FFFFFF',.55,6,11,6)
    blurred(c,lambda k:fill(k,lambda k:ell(k,0,86,72,26),col('C9B4FF',.85)),13,disc); blurred(c,lambda k:fill(k,lambda k:ell(k,-42,-76,34,15,-.55),white(.95)),5,disc)
    p,c=new(); thumbs(c); o['like']=(b,p)
    b,c=new(); ball(c,((0,'FFB0C8',1),(.42,'FF4F86',1),(.8,'F21E5C',1),(1,'D00A48',1)),'8A0030','FF9ABC')
    p,c=new(); h=lambda k:heart(k,0,6,64); shadow(c,h,'7A0028',.55,8,7); fill(c,h,lin(0,-58,0,66,(0,'FFFFFF',1),(.55,'FFF1F5',1),(1,'FFB7CB',1))); inner(c,h,'FF5A88',.45,-4,-6,6)
    blurred(c,lambda k:fill(k,lambda k:ell(k,-34,-30,15,8,-.7),W),3); o['love']=(b,p)
    b,c=new(); face(c,18,.8)
    for m in(-1,1):
        q=lambda k:(k.new_path(),k.arc(m*40,-10,18,PI*1.1,PI*1.9)); shadow(c,q,'B04A00',.5,4,4,stroke=10); line(c,q,10,ink)
    q=lambda k:(k.new_path(),k.arc(0,4,15,.12*PI,.88*PI)); line(c,q,8,ink)
    p,c=new(); h=lambda k:heart(k,0,72,44); shadow(c,h,'8A2000',.5,6,6); fill(c,h,rad(-16,48,4,0,72,60,(0,'FFB2C6',1),(.4,'FF4378',1),(1,'D80A4C',1))); blurred(c,lambda k:fill(k,lambda k:ell(k,-24,48,11,6,-.7),white(.95)),2.2)
    for m in(-1,1):
        g=lambda k:ell(k,m*50,74,22,17,m*-.6); shadow(c,g,'8A2000',.4,4,4); fill(c,g,rad(m*46,62,2,m*50,76,26,(0,'FFF1A0',1),(.5,'FFC838',1),(1,'F88E18',1)))
    o['care']=(b,p)
    b,c=new(); face(c,24)
    for m in(-1,1):
        q=lambda k:(k.new_path(),k.move_to(m*64,-42),k.line_to(m*32,-22),k.line_to(m*64,-4)); shadow(c,q,'B04A00',.5,4,4,stroke=11); line(c,q,11,ink)
    p,c=new(); m0=lambda k:(k.new_path(),k.move_to(-46,20),k.curve_to(-20,25,20,25,46,20),k.curve_to(54,20,55,30,52,40),k.curve_to(45,72,22,86,0,86),k.curve_to(-22,86,-45,72,-52,40),k.curve_to(-55,30,-54,20,-46,20),k.close_path())
    shadow(c,m0,'B04A00',.5,4,5); fill(c,m0,lin(0,20,0,86,(0,'6A1420',1),(1,'A02030',1))); c.save(); m0(c); c.clip(); fill(c,lambda k:ell(k,0,84,32,24),lin(0,60,0,88,(0,'FF93A4',1),(1,'FF5C78',1))); fill(c,lambda k:k.rectangle(-60,10,120,26),lin(0,18,0,37,(0,'FFFFFF',1),(1,'E8E6F0',1))); c.restore(); inner(c,m0,'3A0010',.6,0,6,5); o['haha']=(b,p)
    b,c=new(); face(c,30,.6)
    for m in(-1,1): line(c,lambda k:(k.new_path(),k.move_to(m*60,-66),k.curve_to(m*50,-80,m*36,-80,m*26,-72)),9,brow)
    p,c=new(); eye(c,-40,-18,20,25); eye(c,40,-18,20,25); m1=lambda k:ell(k,0,52,17,22); shadow(c,m1,'B04A00',.5,4,4); fill(c,m1,lin(0,30,0,74,(0,'5A1018',1),(1,'B03040',1))); o['wow']=(b,p)
    b,c=new(); face(c,34,.5); eye(c,-40,0,19,23); eye(c,40,0,19,23)
    for m in(-1,1): line(c,lambda k:(k.new_path(),k.move_to(m*64,-36),k.curve_to(m*52,-44,m*38,-52,m*26,-60)),9,brow)
    line(c,lambda k:(k.new_path(),k.arc(0,66,17,1.15*PI,1.85*PI)),9,ink)
    p,c=new(); t=lambda k:(k.new_path(),k.move_to(56,22),k.curve_to(70,42,77,51,77,63),k.curve_to(77,76,68,84,56,84),k.curve_to(44,84,35,76,35,63),k.curve_to(35,51,42,42,56,22),k.close_path())
    shadow(c,t,'0A3A7A',.4,4,4); fill(c,t,lin(0,22,0,84,(0,'E4F8FF',1),(.5,'74CFFF',1),(1,'2A8FF5',1))); fill(c,lambda k:ell(k,47,62,5,10,.2),white(.95)); o['sad']=(b,p)
    b,c=new(); ball(c,((0,'FFC08A',1),(.42,'FF7A3C',1),(.8,'F0402A',1),(1,'CE1E1C',1)),'7A0408','FFB06A')
    for m in(-1,1): blurred(c,lambda k:fill(k,lambda k:ell(k,m*74,34,18,12),col('E00030',.55)),6,disc)
    p,c=new(); eye(c,-38,8,18,20); eye(c,38,8,18,20)
    for m in(-1,1):
        q=lambda k:(k.new_path(),k.move_to(m*68,-28),k.curve_to(m*52,-26,m*34,-18,m*20,-6)); shadow(c,q,'7A0408',.5,4,4,stroke=13); line(c,q,13,lin(0,-40,0,0,(0,'7A1410',1),(1,'4A0808',1)))
    line(c,lambda k:(k.new_path(),k.move_to(-17,58),k.curve_to(-9,48,9,48,17,58)),9,ink); o['angry']=(b,p)
    return o

# ---------------------------------------------------------------- B: mochi pastel, mỗi cảm xúc một màu
def B():
    o={}
    body=lambda k:(k.new_path(),k.move_to(0,-108),k.curve_to(74,-108,116,-54,116,12),k.curve_to(116,76,66,106,0,106),k.curve_to(-66,106,-116,76,-116,12),k.curve_to(-116,-54,-74,-108,0,-108),k.close_path())
    INK='4B2E4F'
    def mo(c,top,mid,low,edge,cheek='FF7D9C',a=.8,y=34):
        fill(c,body,lin(0,-108,0,106,(0,top,1),(.55,mid,1),(1,low,1))); inner(c,body,edge,.55,0,-12,11); inner(c,body,'FFFFFF',.7,0,9,7)
        blurred(c,lambda k:fill(k,lambda k:ell(k,-46,-72,22,10,-.5),white(.95)),4,body)
        if a:
            for m in(-1,1): blurred(c,lambda k:fill(k,lambda k:ell(k,m*76,y,18,11),col(cheek,a)),3.5,body)
    def dot(c,x,y,r=12,k2=1.25):
        fill(c,lambda k:ell(k,x,y,r,r*k2),col(INK)); fill(c,lambda k:ell(k,x-r*.3,y-r*.45,r*.42,r*.42),W); fill(c,lambda k:ell(k,x+r*.35,y+r*.5,r*.2,r*.2),white(.85))
    ln=lambda c,q,w=8:line(c,q,w,col(INK))
    b,c=new(); fill(c,body,lin(-116,-40,116,40,(0,'B06BFF',1),(.5,'7A78FF',1),(1,'4FA8FF',1))); inner(c,body,'3A2AC0',.5,0,-12,11); inner(c,body,'FFFFFF',.7,0,9,7); blurred(c,lambda k:fill(k,lambda k:ell(k,-46,-72,22,10,-.5),white(.95)),4,body)
    p,c=new(); shadow(c,lambda k:thumb(k,.98),'3A2AC0',.4,6,5); fill(c,lambda k:thumb(k,.98),W); o['like']=(b,p)
    b,c=new(); h=lambda k:heart(k,0,4,106); fill(c,h,lin(0,-100,0,104,(0,'FFA9C6',1),(.55,'FF7AA8',1),(1,'FF5A90',1))); inner(c,h,'D8246A',.5,0,-12,11); inner(c,h,'FFFFFF',.75,0,9,7); blurred(c,lambda k:fill(k,lambda k:ell(k,-60,-64,20,11,-.6),white(.95)),4,h)
    for m in(-1,1): blurred(c,lambda k:fill(k,lambda k:ell(k,m*66,10,15,10),col('FF2F6E',.55)),3.5,h)
    p,c=new()
    for m in(-1,1): ln(c,lambda k:(k.new_path(),k.arc(m*36,-8,13,1.12*PI,1.88*PI)),8.5)
    ln(c,lambda k:(k.new_path(),k.arc(-8,10,8,0,PI)),6.5); ln(c,lambda k:(k.new_path(),k.arc(8,10,8,0,PI)),6.5); o['love']=(b,p)
    b,c=new(); mo(c,'FFF0D0','FFDCA0','FFC47C','E08A3C',y=14)
    for m in(-1,1): ln(c,lambda k:(k.new_path(),k.arc(m*38,-12,14,1.12*PI,1.88*PI)),8.5)
    ln(c,lambda k:(k.new_path(),k.arc(-7,8,7,0,PI)),6); ln(c,lambda k:(k.new_path(),k.arc(7,8,7,0,PI)),6)
    p,c=new(); h2=lambda k:heart(k,0,66,42); shadow(c,h2,'C06020',.4,5,5); fill(c,h2,lin(0,24,0,106,(0,'FF9BBE',1),(1,'FF4F8A',1))); inner(c,h2,'FFFFFF',.7,0,5,4)
    for m in(-1,1): g=lambda k:ell(k,m*48,68,17,14,m*-.5); shadow(c,g,'C06020',.35,3,3); fill(c,g,lin(0,54,0,82,(0,'FFEBC2',1),(1,'FFCB88',1)))
    o['care']=(b,p)
    b,c=new(); mo(c,'FFF7B0','FFE664','FFD03A','E09A10')
    for m in(-1,1): ln(c,lambda k:(k.new_path(),k.move_to(m*56,-28),k.line_to(m*32,-14),k.line_to(m*56,0)),9)
    p,c=new(); mm=lambda k:(k.new_path(),k.move_to(-30,20),k.curve_to(-10,24,10,24,30,20),k.curve_to(38,20,36,34,32,44),k.curve_to(24,66,-24,66,-32,44),k.curve_to(-36,34,-38,20,-30,20),k.close_path()); fill(c,mm,col('7A2440')); c.save(); mm(c); c.clip(); fill(c,lambda k:ell(k,0,64,20,17),col('FF7D9C')); c.restore(); o['haha']=(b,p)
    b,c=new(); mo(c,'D8FBEF','9DEFD6','66DCC0','1FA58A')
    for m in(-1,1): ln(c,lambda k:(k.new_path(),k.move_to(m*50,-50),k.curve_to(m*44,-58,m*34,-58,m*28,-52)),7)
    p,c=new(); dot(c,-40,-10,14); dot(c,40,-10,14); fill(c,lambda k:ell(k,0,36,11,14),col('7A2440')); o['wow']=(b,p)
    b,c=new(); mo(c,'D6ECFF','A2D2FF','74B6FF','2C78D8',a=.6); dot(c,-40,4,13); dot(c,40,4,13)
    for m in(-1,1): ln(c,lambda k:(k.new_path(),k.move_to(m*56,-28),k.curve_to(m*46,-32,m*36,-38,m*28,-44)),7)
    ln(c,lambda k:(k.new_path(),k.arc(0,46,12,1.15*PI,1.85*PI)),7.5)
    p,c=new(); t=lambda k:(k.new_path(),k.move_to(56,24),k.curve_to(68,42,74,50,74,60),k.curve_to(74,71,66,78,56,78),k.curve_to(46,78,38,71,38,60),k.curve_to(38,50,44,42,56,24),k.close_path()); shadow(c,t,'1A58B0',.35,3,3); fill(c,t,lin(0,24,0,78,(0,'FFFFFF',1),(1,'8CD6FF',1))); fill(c,lambda k:ell(k,49,60,4,8,.2),W); o['sad']=(b,p)
    b,c=new(); mo(c,'FFB9A8','FF8570','FA5C50','B81E24','E0203C',.6)
    p,c=new(); dot(c,-38,8,12); dot(c,38,8,12)
    for m in(-1,1): ln(c,lambda k:(k.new_path(),k.move_to(m*58,-22),k.line_to(m*24,-8)),10)
    ln(c,lambda k:(k.new_path(),k.move_to(-14,42),k.line_to(-5,34),k.line_to(5,42),k.line_to(14,34)),7); o['angry']=(b,p)
    return o

# ---------------------------------------------------------------- C: kính lỏng, trong và phát sáng
def C_():
    o={}
    def bead(c,l,r_,lo):
        fill(c,disc,lin(-R,-40,R,50,(0,l,.96),(1,r_,.96))); inner(c,disc,lo,.75,0,-16,18); inner(c,disc,'FFFFFF',.9,0,7,4); inner(c,disc,'FFFFFF',.45,0,-6,3)
        blurred(c,lambda k:fill(k,lambda k:ell(k,0,88,74,20),white(.62)),11,disc)
        fill(c,lambda k:(ell(k,0,-66,78,38)),lin(0,-106,0,-30,(0,'FFFFFF',.78),(1,'FFFFFF',.04)))
    f=lin(0,-60,0,80,(0,'FFFFFF',1),(1,'EDF2FF',1))
    def L(c,q,w,sh): shadow(c,q,sh,.6,4,4,stroke=w); line(c,q,w,f)
    def F(c,q,sh): shadow(c,q,sh,.6,5,5); fill(c,q,f)
    b,c=new(); bead(c,'9A2BFF','1090FF','2A0AB0'); p,c=new(); F(c,thumb,'1A0A8A'); o['like']=(b,p)
    b,c=new(); bead(c,'FF4FB0','FF3A4A','A00040'); p,c=new(); F(c,lambda k:heart(k,0,8,62),'7A0030'); o['love']=(b,p)
    b,c=new(); bead(c,'FFB03A','FF5A9A','B03A20'); s='8A2A10'
    for m in(-1,1): L(c,lambda k:(k.new_path(),k.arc(m*38,-14,17,1.12*PI,1.88*PI)),10,s)
    L(c,lambda k:(k.new_path(),k.arc(0,2,15,.15*PI,.85*PI)),8.5,s)
    p,c=new(); F(c,lambda k:heart(k,0,66,34),s); o['care']=(b,p)
    b,c=new(); bead(c,'FFD52E','FF8A1E','B05000'); s='8A3A00'
    for m in(-1,1): L(c,lambda k:(k.new_path(),k.move_to(m*62,-40),k.line_to(m*34,-22),k.line_to(m*62,-4)),11,s)
    p,c=new(); F(c,lambda k:(k.new_path(),k.move_to(-50,18),k.line_to(50,18),k.curve_to(54,56,30,78,0,78),k.curve_to(-30,78,-54,56,-50,18),k.close_path()),s); o['haha']=(b,p)
    b,c=new(); bead(c,'2EE6C8','1E9BFF','0A5A9A'); s='06406A'
    for m in(-1,1): L(c,lambda k:(k.new_path(),k.move_to(m*56,-58),k.curve_to(m*48,-70,m*34,-70,m*26,-62)),8.5,s)
    p,c=new(); [F(c,lambda k:ell(k,m*38,-18,15,19),s) for m in(-1,1)]; F(c,lambda k:ell(k,0,46,19,25),s); o['wow']=(b,p)
    b,c=new(); bead(c,'5AB0FF','4A5AF0','1A1A90'); s='101070'
    for m in(-1,1): F(c,lambda k:ell(k,m*38,-4,13,16),s); L(c,lambda k:(k.new_path(),k.move_to(m*60,-34),k.curve_to(m*50,-40,m*38,-46,m*28,-52)),8.5,s)
    L(c,lambda k:(k.new_path(),k.arc(0,66,20,1.15*PI,1.85*PI)),9.5,s)
    p,c=new(); F(c,lambda k:(k.new_path(),k.move_to(56,24),k.curve_to(68,42,74,50,74,60),k.curve_to(74,71,66,78,56,78),k.curve_to(46,78,38,71,38,60),k.curve_to(38,50,44,42,56,24),k.close_path()),s); o['sad']=(b,p)
    b,c=new(); bead(c,'FF7A2A','F01E3C','8A0010'); s='6A0008'
    p,c=new(); [F(c,lambda k:ell(k,m*38,6,13,14),s) for m in(-1,1)]
    for m in(-1,1): L(c,lambda k:(k.new_path(),k.move_to(m*64,-32),k.line_to(m*22,-12)),12,s)
    L(c,lambda k:(k.new_path(),k.move_to(-24,58),k.curve_to(-12,46,12,46,24,58)),10,s); o['angry']=(b,p)
    return o

# ---------------------------------------------------------------- E: mặt vàng cam chuyển màu mềm, nét gọn
def E_():
    o={}
    NV=lambda y0,y1:lin(0,y0,0,y1,(0,'131C33',1),(.55,'22365C',1),(1,'4A74A8',1)); ink=col('1B2743')
    def ball(c,q,edge,glow,ga=.8):
        fill(c,disc,q); inner(c,disc,edge,.42,-5,-11,15); inner(c,disc,'FFFFFF',.42,5,10,9)
        blurred(c,lambda k:fill(k,lambda k:ell(k,-34,-62,46,26,-.5),white(.42)),15,disc); blurred(c,lambda k:fill(k,lambda k:ell(k,6,98,74,22),col(glow,ga)),15,disc)
    def face(c,y=30,a=.55):
        ball(c,lin(-50,-R,50,R,(0,'FFF08A',1),(.4,'FFD552',1),(.75,'FFAE4A',1),(1,'FF8A52',1)),'F0602A','FFC2A0')
        for m in(-1,1): blurred(c,lambda k:fill(k,lambda k:ell(k,m*76,y,20,14),col('FF5A5A',a)),8,disc)
    def eye(c,x,y,a,b):
        p=lambda k:ell(k,x,y,a,b); shadow(c,p,'C85A10',.35,3,4); fill(c,p,NV(y-b,y+b)); fill(c,lambda k:ell(k,x-a*.26,y-b*.40,a*.36,b*.30),W); blurred(c,lambda k:fill(k,lambda k:ell(k,x+a*.18,y+b*.55,a*.5,b*.22),col('9CCBFF',.8)),2,p)
    def L(c,q,w,src=None,sh='C85A10'): shadow(c,q,sh,.35,3,4,stroke=w); line(c,q,w,src or ink)
    br=lin(0,-84,0,-24,(0,'F08A2A',1),(1,'C85A14',1))
    b,c=new(); ball(c,lin(-R,-40,R,40,(0,'8E35FF',1),(.45,'5746FF',1),(1,'1583FF',1)),'1A0A90','B8D4FF',.7)
    p,c=new(); t=lambda k:thumb(k,1.02); shadow(c,t,'12066A',.45,7,7); fill(c,t,lin(0,-72,0,76,(0,'FFFFFF',1),(.65,'FBFAFF',1),(1,'DCD8FF',1))); o['like']=(b,p)
    b,c=new(); ball(c,lin(-70,-R,70,R,(0,'FF8AA8',1),(.45,'FF3F6C',1),(1,'EE1446',1)),'9A0030','FFA0B8')
    p,c=new(); h=lambda k:heart(k,0,8,66); shadow(c,h,'7A0028',.45,7,7); fill(c,h,lin(0,-58,0,70,(0,'FFFFFF',1),(.6,'FFF8FA',1),(1,'FFD0DC',1))); o['love']=(b,p)
    b,c=new(); face(c,14,.6)
    for m in(-1,1): L(c,lambda k:(k.new_path(),k.arc(m*40,-20,18,1.13*PI,1.87*PI)),9.5); L(c,lambda k:(k.new_path(),k.move_to(m*60,-58),k.curve_to(m*50,-66,m*38,-68,m*28,-64)),7.5,br)
    L(c,lambda k:(k.new_path(),k.arc(0,-2,18,.16*PI,.84*PI)),8)
    p,c=new(); h2=lambda k:heart(k,0,66,48,-.08); shadow(c,h2,'9A2A10',.45,5,6); fill(c,h2,lin(-30,18,34,112,(0,'FF86A6',1),(.5,'FF3565',1),(1,'DE0E42',1))); blurred(c,lambda k:fill(k,lambda k:ell(k,-24,42,14,8,-.6),white(.7)),3.5,h2)
    for m in(-1,1):
        g=lambda k:(k.new_path(),k.move_to(m*92,58),k.curve_to(m*76,48,m*52,52,m*34,64),k.curve_to(m*20,74,m*24,92,m*42,92),k.curve_to(m*64,94,m*84,84,m*96,70),k.close_path())
        shadow(c,g,'A03A08',.4,4,4); fill(c,g,lin(0,50,0,94,(0,'FFD968',1),(1,'FF9A4A',1))); inner(c,g,'FFFFFF',.45,0,4,3)
    o['care']=(b,p)
    b,c=new(); face(c,22)
    for m in(-1,1): L(c,lambda k:(k.new_path(),k.arc(m*41,-16,20,1.08*PI,1.92*PI)),11)
    p,c=new(); mo=lambda k:(k.new_path(),k.move_to(-58,18),k.curve_to(-22,26,22,26,58,18),k.curve_to(66,17,67,25,66,33),k.curve_to(60,68,32,88,0,88),k.curve_to(-32,88,-60,68,-66,33),k.curve_to(-67,25,-66,17,-58,18),k.close_path())
    shadow(c,mo,'C85A10',.4,4,5); fill(c,mo,lin(0,18,0,88,(0,'4A0E22',1),(1,'8E1E38',1))); c.save(); mo(c); c.clip()
    fill(c,lambda k:ell(k,0,90,42,28),lin(0,62,0,90,(0,'FF8A9C',1),(1,'FF4F72',1))); fill(c,lambda k:(k.new_path(),k.move_to(-70,10),k.line_to(70,10),k.line_to(62,34),k.curve_to(24,42,-24,42,-62,34),k.close_path()),W); c.restore(); o['haha']=(b,p)
    b,c=new(); face(c,28,.45)
    for m in(-1,1): L(c,lambda k:(k.new_path(),k.move_to(m*62,-62),k.curve_to(m*54,-80,m*36,-82,m*24,-70)),9,br)
    p,c=new(); eye(c,-41,-18,18,24); eye(c,41,-18,18,24); q=lambda k:ell(k,0,50,22,29); shadow(c,q,'C85A10',.4,4,4); fill(c,q,lin(0,20,0,80,(0,'3E0A1C',1),(1,'8E1E38',1))); c.save(); q(c); c.clip(); fill(c,lambda k:ell(k,0,78,18,14),col('FF5F7C')); c.restore(); o['wow']=(b,p)
    b,c=new(); face(c,32,.4); eye(c,-41,-4,17,21); eye(c,41,-4,17,21)
    for m in(-1,1): L(c,lambda k:(k.new_path(),k.move_to(m*66,-38),k.curve_to(m*54,-44,m*38,-54,m*27,-65)),9,br)
    L(c,lambda k:(k.new_path(),k.arc(0,70,23,1.17*PI,1.83*PI)),9.5)
    p,c=new(); t=lambda k:(k.new_path(),k.move_to(60,22),k.curve_to(74,42,82,52,82,65),k.curve_to(82,79,72,88,60,88),k.curve_to(48,88,38,79,38,65),k.curve_to(38,52,46,42,60,22),k.close_path())
    shadow(c,t,'0A3A7A',.4,4,4); fill(c,t,lin(0,22,0,88,(0,'DDF5FF',1),(.5,'62C6FF',1),(1,'1F82F2',1))); inner(c,t,'0A50C0',.4,-2,-4,4); fill(c,lambda k:ell(k,51,64,5,10,.2),white(.95)); o['sad']=(b,p)
    b,c=new(); ball(c,lin(-30,-R,30,R,(0,'F23A3A',1),(.45,'FF6A3C',1),(1,'FFB04A',1)),'B01818','FFD890')
    p,c=new(); eye(c,-39,12,16,17); eye(c,39,12,16,17)
    for m in(-1,1):
        q=lambda k:(k.new_path(),k.move_to(m*70,-26),k.curve_to(m*52,-24,m*34,-15,m*18,0)); shadow(c,q,'8A0E0E',.45,4,4,stroke=13); line(c,q,13,lin(0,-34,0,4,(0,'8A1A14',1),(1,'5A0A0E',1)))
    L(c,lambda k:(k.new_path(),k.move_to(-24,64),k.curve_to(-12,52,12,52,24,64)),10,sh='8A0E0E'); o['angry']=(b,p)
    return o

# ---------------------------------------------------------------- D: mèo con
def D():
    o={}
    head=lambda k:(k.new_path(),k.move_to(-104,-104),k.curve_to(-96,-116,-84,-112,-50,-82),k.curve_to(-18,-92,18,-92,50,-82),k.curve_to(84,-112,96,-116,104,-104),k.curve_to(112,-70,116,-30,116,12),k.curve_to(116,74,64,104,0,104),k.curve_to(-64,104,-116,74,-116,12),k.curve_to(-116,-30,-112,-70,-104,-104),k.close_path())
    INK='3A2430'
    def cat(c,top,low,edge,ear='FF9DB4',a=.75,y=40):
        fill(c,head,lin(0,-110,0,104,(0,top,1),(1,low,1)))
        for m in(-1,1): fill(c,lambda k:(k.new_path(),k.move_to(m*92,-88),k.curve_to(m*82,-86,m*70,-78,m*62,-68),k.curve_to(m*78,-62,m*88,-54,m*97,-46),k.curve_to(m*97,-62,m*96,-78,m*92,-88),k.close_path()),col(ear,.9))
        inner(c,head,edge,.55,-4,-13,12); inner(c,head,'FFFFFF',.7,4,9,7)
        for x in(-20,0,20): line(c,lambda k:(k.new_path(),k.move_to(x,-80),k.line_to(x*.8,-58 if x else -52)),8,col(edge,.55))
        for m in(-1,1): blurred(c,lambda k:fill(k,lambda k:ell(k,m*78,y,18,11),col('FF6A8C',a)),4,head)
        for m in(-1,1):
            for dy in(0,14): line(c,lambda k:(k.new_path(),k.move_to(m*92,18+dy),k.line_to(m*120,14+dy*1.5)),4,col(INK,.55))
    def eye(c,x,y,r=19):
        fill(c,lambda k:ell(k,x,y,r,r*1.16),lin(0,y-r,0,y+r*1.2,(0,'2A1620',1),(.6,'4A2838',1),(1,'9A5A78',1))); fill(c,lambda k:ell(k,x-r*.3,y-r*.42,r*.40,r*.42),W); fill(c,lambda k:ell(k,x+r*.36,y+r*.42,r*.2,r*.2),white(.9))
    ln=lambda c,q,w=8:line(c,q,w,col(INK))
    def nose(c,y=26): fill(c,lambda k:(k.new_path(),k.move_to(-8,y),k.curve_to(-4,y-4,4,y-4,8,y),k.curve_to(8,y+5,3,y+9,0,y+9),k.curve_to(-3,y+9,-8,y+5,-8,y),k.close_path()),col('FF6A8C'))
    def w_(c,y=36): ln(c,lambda k:(k.new_path(),k.arc(-9,y,9,0,PI)),6.5); ln(c,lambda k:(k.new_path(),k.arc(9,y,9,0,PI)),6.5)
    def paw(c,pads,stops,sh):
        q=lambda k:(k.new_path(),k.move_to(-60,66),k.curve_to(-78,40,-70,2,-50,-14),k.curve_to(-60,-50,-34,-70,-16,-52),k.curve_to(-8,-78,26,-78,28,-50),k.curve_to(52,-62,72,-36,58,-8),k.curve_to(78,14,78,50,58,68),k.curve_to(30,84,-34,84,-60,66),k.close_path())
        shadow(c,q,sh,.5,7,6); fill(c,q,lin(0,-70,0,80,*stops)); inner(c,q,sh,.35,-3,-6,6)
        for x,y,a,b,r in((-34,-26,11,14,-.35),(4,-42,11,14,0),(38,-24,11,14,.35)): fill(c,lambda k:ell(k,x,y,a,b,r),col(pads))
        fill(c,lambda k:(k.new_path(),k.move_to(0,2),k.curve_to(22,2,40,24,38,40),k.curve_to(34,56,14,46,0,46),k.curve_to(-14,46,-34,56,-38,40),k.curve_to(-40,24,-22,2,0,2),k.close_path()),col(pads))
    b,c=new(); fill(c,disc,lin(-R,-30,R,34,(0,'9A2BFF',1),(.4,'5A33FF',1),(.75,'1E66FF',1),(1,'0AA0FF',1))); inner(c,disc,'16007A',.6,-6,-12,14); inner(c,disc,'FFFFFF',.55,6,11,6)
    p,c=new(); paw(c,'FF8FB4',((0,'FFFFFF',1),(1,'DCD6FF',1)),'10006A'); o['like']=(b,p)
    or_=('FFDFA6','FFB65C','C8681A')
    b,c=new(); cat(c,'FFD8E4','FF9CBC','D03A72','FF6A98')
    p,c=new()
    for m in(-1,1): h=lambda k:heart(k,m*42,0,24); shadow(c,h,'8A0A3C',.4,3,3); fill(c,h,lin(0,-24,0,24,(0,'FF5A8C',1),(1,'E8104E',1))); fill(c,lambda k:ell(k,m*42-10,-11,5,3,-.6),white(.95))
    nose(c); w_(c); o['love']=(b,p)
    b,c=new(); cat(c,*or_,y=20)
    for m in(-1,1): ln(c,lambda k:(k.new_path(),k.arc(m*42,-6,16,1.12*PI,1.88*PI)),8.5)
    nose(c,8); w_(c,18)
    p,c=new(); h=lambda k:heart(k,0,72,38); shadow(c,h,'8A2A00',.45,5,5); fill(c,h,rad(-14,52,4,0,72,52,(0,'FFB2C6',1),(.4,'FF4378',1),(1,'D80A4C',1)))
    for m in(-1,1): g=lambda k:ell(k,m*46,76,20,16,m*-.5); shadow(c,g,'8A2A00',.35,3,3); fill(c,g,lin(0,60,0,92,(0,'FFF2DC',1),(1,'FFD49A',1)))
    o['care']=(b,p)
    b,c=new(); cat(c,*or_)
    for m in(-1,1): ln(c,lambda k:(k.new_path(),k.move_to(m*62,-22),k.line_to(m*32,-6),k.line_to(m*62,10)),9)
    nose(c,18); p,c=new(); mm=lambda k:(k.new_path(),k.move_to(-34,34),k.curve_to(-12,40,12,40,34,34),k.curve_to(38,62,22,82,0,82),k.curve_to(-22,82,-38,62,-34,34),k.close_path()); fill(c,mm,col('7A1C34')); c.save(); mm(c); c.clip(); fill(c,lambda k:ell(k,0,80,20,18),col('FF7D9C')); c.restore()
    for m in(-1,1): fill(c,lambda k:(k.new_path(),k.move_to(m*26,36),k.line_to(m*20,50),k.line_to(m*13,38),k.close_path()),W)
    o['haha']=(b,p)
    b,c=new(); cat(c,'F4F0FF','CFC4F0','7A62C0'); nose(c,30); p,c=new(); eye(c,-42,-6,24); eye(c,42,-6,24); fill(c,lambda k:ell(k,0,58,10,13),col('7A1C34')); o['wow']=(b,p)
    b,c=new(); cat(c,'DCEBFA','A4C4E8','3C6CB0',a=.55); eye(c,-42,2,20); eye(c,42,2,20); nose(c,34)
    for m in(-1,1): ln(c,lambda k:(k.new_path(),k.move_to(m*62,-32),k.line_to(m*30,-44)),7)
    ln(c,lambda k:(k.new_path(),k.arc(0,64,13,1.15*PI,1.85*PI)),7)
    p,c=new(); t=lambda k:(k.new_path(),k.move_to(58,26),k.curve_to(70,44,76,52,76,62),k.curve_to(76,73,68,80,58,80),k.curve_to(48,80,40,73,40,62),k.curve_to(40,52,46,44,58,26),k.close_path()); shadow(c,t,'0A3A7A',.35,3,3); fill(c,t,lin(0,26,0,80,(0,'F2FBFF',1),(1,'58B8FF',1))); fill(c,lambda k:ell(k,51,62,4,8,.2),W); o['sad']=(b,p)
    b,c=new(); cat(c,'FFB48E','F2563E','8E1410','FF8A7A',.5); nose(c,30)
    p,c=new(); eye(c,-42,8,17); eye(c,42,8,17)
    for m in(-1,1): ln(c,lambda k:(k.new_path(),k.move_to(m*66,-26),k.line_to(m*24,-6)),12)
    ln(c,lambda k:(k.new_path(),k.arc(0,60,12,1.12*PI,1.88*PI)),7.5); o['angry']=(b,p)
    return o

def shared(f):     # the Like of the first set serves them all
    def g(): o=f(); o['like']=A()['like']; return o
    return g
ALL={'A':A,'B':shared(B),'C':shared(E_),'D':D}
ORDER=['like','love','care','haha','wow','sad','angry']
def merged(pair,k):
    s,c=new()
    for q in pair: put(c,arr(q))
    a=arr(s); im=Image.fromarray(np.dstack([a[...,2],a[...,1],a[...,0],a[...,3]]),'RGBa').convert('RGBA'); return im.resize((k,k),Image.LANCZOS)
if __name__=='__main__':
    sets={k:f() for k,f in ALL.items()}
    names={'A':'Mẫu 1 · Kẹo bóng, mắt long lanh','B':'Mẫu 2 · Mochi, mỗi cảm xúc một màu','C':'Mẫu 3 · Kiểu Facebook, làm lại','D':'Mẫu 4 · Mèo con'}
    font=ImageFont.truetype('/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf',50); k=196; WW=1500; HH=390
    sheet=Image.new('RGB',(WW,HH*4+30),(22,23,27)); d=ImageDraw.Draw(sheet)
    for i,n in enumerate('ABCD'):
        y=i*HH+30; d.text((36,y),names[n],font=font,fill=(255,255,255)); d.rounded_rectangle((20,y+84,WW-20,y+84+232),116,fill=(48,50,58))
        for j,e in enumerate(ORDER): im=merged(sets[n][e],k); sheet.paste(im,(42+j*204,y+84+18),im)
    os.makedirs('/home/claude/out',exist_ok=True); sheet.save('/home/claude/out/Mau-cam-xuc.png')
