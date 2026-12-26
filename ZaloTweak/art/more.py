# Six more sets, on the tools of sets.py.
from sets import *
import sets
TEAR=lambda k,x=58,y=24,s=1.0:(k.new_path(),k.save(),k.translate(x,y),k.scale(s,s),k.move_to(0,0),k.curve_to(13,19,19,27,19,38),k.curve_to(19,50,10,57,0,57),k.curve_to(-10,57,-19,50,-19,38),k.curve_to(-19,27,-13,19,0,0),k.close_path(),k.restore())
def like(): return A()['like']
def tear(c,sh='0A3A7A',x=58,y=26,s=1.0):
    t=lambda k:TEAR(k,x,y,s); shadow(c,t,sh,.35,3,3); fill(c,t,lin(0,y,0,y+57*s,(0,'F2FBFF',1),(1,'4FB2FF',1))); fill(c,lambda k:ell(k,x-7*s,y+37*s,4*s,8*s,.2),W)
def smile(c,y,ink,w=6.5,r=9): [line(c,lambda k:(k.new_path(),k.arc(m*r,y,r,0,PI)),w,col(ink)) for m in(-1,1)]
def hug(c,y,s,hand,sh,hx=48):
    h=lambda k:heart(k,0,y,s); shadow(c,h,sh,.45,5,5); fill(c,h,rad(-s*.36,y-s*.5,3,0,y,s*1.4,(0,'FFB2C6',1),(.4,'FF4378',1),(1,'D80A4C',1))); blurred(c,lambda k:fill(k,lambda k:ell(k,-s*.55,y-s*.5,s*.25,s*.13,-.7),white(.9)),2)
    for m in(-1,1): g=lambda k:ell(k,m*hx,y+4,20,16,m*-.5); shadow(c,g,sh,.35,3,3); fill(c,g,lin(0,y-12,0,y+20,(0,hand[0],1),(1,hand[1],1)))
def mouth(c,y,w,h,ink='7A1C34',teeth=False):
    q=lambda k:(k.new_path(),k.move_to(-w,y),k.curve_to(-w*.4,y+6,w*.4,y+6,w,y),k.curve_to(w*1.15,y+h*.6,w*.65,y+h,0,y+h),k.curve_to(-w*.65,y+h,-w*1.15,y+h*.6,-w,y),k.close_path())
    fill(c,q,col(ink)); c.save(); q(c); c.clip(); fill(c,lambda k:ell(k,0,y+h,w*.6,h*.42),col('FF7D9C'))
    if teeth: fill(c,lambda k:k.rectangle(-w,y-4,2*w,h*.34),W)
    c.restore()
def spark(c,x,y,r,ink=('2A1620','4A2838','9A5A78')):
    fill(c,lambda k:ell(k,x,y,r,r*1.16),lin(0,y-r,0,y+r*1.2,(0,ink[0],1),(.6,ink[1],1),(1,ink[2],1))); fill(c,lambda k:ell(k,x-r*.3,y-r*.42,r*.40,r*.42),W); fill(c,lambda k:ell(k,x+r*.36,y+r*.42,r*.2,r*.2),white(.9))
def blush(c,clip,y,a=.7,x=74,h='FF6A8C'): [blurred(c,lambda k:fill(k,lambda k:ell(k,m*x,y,18,11),col(h,a)),4,clip) for m in(-1,1)]

# One animal, seven moods. body(c,mood) draws the head; dy lowers the face on it.
def critter(body,INK='3A2430',dy=0,ex=40,nose=None,hand=('FFF6EA','FFDDB4'),sh='6A3A20',clip=None,extra=None):
    o={'like':like()}
    ln=lambda c,q,w=8:line(c,q,w,col(INK))
    def arcs(c,y): [ln(c,lambda k:(k.new_path(),k.arc(m*ex,y,15,1.12*PI,1.88*PI)),8.5) for m in(-1,1)]
    def start(mood,y=34,a=.7): b,c=new(); body(c,mood); blush(c,clip,y+dy,a); return b,c
    N=nose or (lambda c,y:None)
    b,c=start('love'); p,k_=new()
    for m in(-1,1): h=lambda k:heart(k,m*(ex+1),-4+dy,24); shadow(k_,h,'8A0A3C',.4,3,3); fill(k_,h,lin(0,-28+dy,0,20+dy,(0,'FF5A8C',1),(1,'E8104E',1))); fill(k_,lambda k:ell(k,m*(ex+1)-10,-15+dy,5,3,-.6),white(.95))
    N(k_,22+dy); smile(k_,32+dy,INK); o['love']=(b,p)
    b,c=start('care',12); arcs(c,-12+dy); N(c,2+dy); smile(c,12+dy,INK,6); p,k_=new(); hug(k_,66+dy*.5,38,hand,sh); o['care']=(b,p)
    b,c=start('haha')
    for m in(-1,1): ln(c,lambda k:(k.new_path(),k.move_to(m*(ex+20),-24+dy),k.line_to(m*(ex-10),-9+dy),k.line_to(m*(ex+20),6+dy)),9)
    N(c,14+dy); p,k_=new(); mouth(k_,30+dy,34,44 if dy<10 else 38,teeth=True); o['haha']=(b,p)
    b,c=start('wow'); N(c,26+dy)
    for m in(-1,1): ln(c,lambda k:(k.new_path(),k.move_to(m*(ex+14),-46+dy),k.curve_to(m*(ex+6),-54+dy,m*(ex-6),-54+dy,m*(ex-12),-47+dy)),6.5)
    p,k_=new(); spark(k_,-ex,-8+dy,22); spark(k_,ex,-8+dy,22); fill(k_,lambda k:ell(k,0,52+dy,10,13),col('7A1C34')); o['wow']=(b,p)
    b,c=start('sad',36,.5); spark(c,-ex,0+dy,19); spark(c,ex,0+dy,19); N(c,28+dy)
    for m in(-1,1): ln(c,lambda k:(k.new_path(),k.move_to(m*(ex+20),-32+dy),k.line_to(m*(ex-12),-44+dy)),7)
    ln(c,lambda k:(k.new_path(),k.arc(0,58+dy,13,1.15*PI,1.85*PI)),7); p,k_=new(); tear(k_,y=26+dy*.6); o['sad']=(b,p)
    b,c=start('angry',36,.6); N(c,28+dy); p,k_=new(); spark(k_,-ex,6+dy,17); spark(k_,ex,6+dy,17)
    for m in(-1,1): ln(k_,lambda k:(k.new_path(),k.move_to(m*(ex+24),-28+dy),k.line_to(m*(ex-17),-9+dy)),11)
    ln(k_,lambda k:(k.new_path(),k.arc(0,56+dy,12,1.12*PI,1.88*PI)),7.5); o['angry']=(b,p)
    return o
def pinknose(c,y): fill(c,lambda k:(k.new_path(),k.move_to(-8,y),k.curve_to(-4,y-4,4,y-4,8,y),k.curve_to(8,y+5,3,y+9,0,y+9),k.curve_to(-3,y+9,-8,y+5,-8,y),k.close_path()),col('FF6A8C'))

# 5: thỏ con
def bunny():
    face=lambda k:ell(k,0,32,104,84)
    ear=lambda k,m:ell(k,m*42,-66,25,62,m*.12)
    pal={'love':('FFE3EE','FFB4CE','D85A8C'),'care':('FFFDF7','FFE9CE','C89858'),'haha':('FFFBE0','FFE79A','D09A2C'),'wow':('F0FFF8','B8F0D8','3AA880'),'sad':('EEF6FF','BBD8F8','4A7CC0'),'angry':('FFD0C4','FF8E7C','B03028')}
    def body(c,m):
        t,l,e=pal[m]
        for s in(-1,1):
            q=lambda k:ear(k,s); fill(c,q,lin(0,-128,0,0,(0,t,1),(1,l,1))); inner(c,q,e,.5,-3,-6,7); inner(c,q,'FFFFFF',.7,3,6,5); fill(c,lambda k:ell(k,s*42,-62,12,42,s*.12),lin(0,-104,0,-20,(0,'FFB3C8',1),(1,'FF8FB0',1)))
        shadow(c,face,e,.35,-3,6); fill(c,face,lin(0,-52,0,116,(0,t,1),(1,l,1))); inner(c,face,e,.5,-3,-11,11); inner(c,face,'FFFFFF',.8,3,8,7)
    return critter(body,dy=22,nose=pinknose,hand=('FFFFFF','FFE4EC'),clip=face)
# 6: gấu
def bear():
    face=lambda k:ell(k,0,10,114,100)
    pal={'love':('F0B890','D08858','7A3E1C'),'care':('E8B07A','C07E48','70401C'),'haha':('F6C884','DA9A48','8A5414'),'wow':('FFFFFF','E2E2EA','6A6A80'),'sad':('C8D4E4','92A6C4','3A4E74'),'angry':('E8876A','BE4E38','6A1A10')}
    def body(c,m):
        t,l,e=pal[m]; pan=m=='wow'
        for s in(-1,1):
            q=lambda k:circ(k,s*80,-76,33); fill(c,q,lin(0,-110,0,-40,(0,'4A4454' if pan else t,1),(1,'2A2634' if pan else l,1))); inner(c,q,e,.5,-2,-5,6); fill(c,lambda k:circ(k,s*80,-74,17),col('7A7088' if pan else 'FFD2B0',.9))
        fill(c,face,lin(0,-90,0,110,(0,t,1),(1,l,1))); inner(c,face,e,.55,-4,-12,12); inner(c,face,'FFFFFF',.6,4,9,8)
        if pan: [fill(c,lambda k:ell(k,s*42,-8,31,35,s*.35),col('3A3444')) for s in(-1,1)]
        fill(c,lambda k:ell(k,0,44,44,34),lin(0,10,0,78,(0,'FFF6E8',.95),(1,'F6DDC0',.95)))
    def nose(c,y): fill(c,lambda k:ell(k,0,24,13,9),col('3A2430')); fill(c,lambda k:ell(k,-4,21,4,2.5),white(.8))
    return critter(body,nose=nose,hand=('F2C090','C98850'),clip=face,dy=4)
# 7: ngôi sao
def star():
    def path(k,r=122,q=.60,rnd=26):
        pts=[]
        for i in range(10):
            a=-PI/2+i*PI/5; rr=r if i%2==0 else r*q; pts.append((rr*math.cos(a),6+rr*math.sin(a)))
        k.new_path(); n=len(pts)
        for i in range(n):
            p0,p1,p2=pts[i-1],pts[i],pts[(i+1)%n]; l=lambda a,b,t:(a[0]+(b[0]-a[0])*t,a[1]+(b[1]-a[1])*t)
            a,b=l(p1,p0,.36),l(p1,p2,.36); (k.move_to if i==0 else k.line_to)(*a); k.curve_to(*l(a,p1,.62),*l(b,p1,.62),*b)
        k.close_path()
    pal={'love':('FFB8D8','FF6AA8','C01868'),'care':('FFE0B0','FFA85C','C85A14'),'haha':('FFF6A8','FFCB2E','D07A00'),'wow':('C8FFF0','4EDCC0','0A8A78'),'sad':('CFE4FF','6AA8FF','1A54C0'),'angry':('FFB49A','FF5038','A80E10')}
    def body(c,m):
        t,l,e=pal[m]; shadow(c,path,e,.45,4,7); fill(c,path,lin(0,-112,0,110,(0,t,1),(1,l,1))); inner(c,path,e,.6,-3,-9,9); inner(c,path,'FFFFFF',.85,3,7,6)
        blurred(c,lambda k:fill(k,lambda k:ell(k,-12,-66,9,18,.25),white(.9)),3,path)
    return critter(body,INK='4B2430',ex=30,clip=path,dy=6,hand=('FFF0C0','FFC860'))
# 8: ma nhỏ
def ghost():
    def path(k):
        k.new_path(); k.move_to(-96,92); k.line_to(-96,-6); k.curve_to(-96,-72,-54,-112,0,-112); k.curve_to(54,-112,96,-72,96,-6); k.line_to(96,92)
        for i in range(4): x=96-i*48; k.curve_to(x-4,118,x-20,118,x-24,96); k.curve_to(x-28,84,x-44,84,x-48,92 if i<3 else 92)
        k.close_path()
    pal={'love':('FFF0F8','FFC4E0','D8609C'),'care':('FFF8EC','FFDDB8','D08A48'),'haha':('FFFEE8','FFF0A0','D0A830'),'wow':('F0FFFB','C0F6E6','40B098'),'sad':('F2F7FF','C4DAFF','5A84D8'),'angry':('FFE4DE','FFA898','C8443A')}
    def body(c,m):
        t,l,e=pal[m]; shadow(c,path,e,.4,2,9); fill(c,path,lin(0,-112,0,112,(0,t,1),(1,l,1))); inner(c,path,e,.45,-5,-10,12); inner(c,path,'FFFFFF',.9,4,8,7)
        blurred(c,lambda k:fill(k,lambda k:ell(k,-46,-72,20,11,-.7),white(.95)),4,path)
    return critter(body,INK='3E3560',ex=36,clip=path,dy=-4,hand=('FFFFFF','F0E4F4'))
# 9: nhãn dán, viền trắng nét đậm
def sticker():
    o={}; K='1E1A2A'; blob=lambda k:circ(k,0,0,98)
    def base(c,path,f,sh2):
        shadow(c,path,'000000',.35,5,5,stroke=40); line(c,path,40,W); fill(c,path,col(f)); c.save(); path(c); c.clip(); fill(c,lambda k:(k.rectangle(-S,-S,2*S,2*S),),col(f)); q=lambda k:(k.new_path(),k.arc(-16,-20,104,0,2*PI)); 
        c.push_group(); c.set_source_rgba(*col(sh2)); c.paint(); c.set_operator(C.OPERATOR_CLEAR); q(c); c.fill(); c.pop_group_to_source(); c.paint(); c.restore(); line(c,path,9,col(K))
        fill(c,lambda k:ell(k,-46,-60,17,9,-.7),white(.95))
    ln=lambda c,q,w=10:line(c,q,w,col(K))
    def eye(c,x,y,r=15): fill(c,lambda k:ell(k,x,y,r,r*1.2),col(K)); fill(c,lambda k:ell(k,x-4,y-6,r*.38,r*.38),W)
    b,c=new(); base(c,blob,'7A3CFF','2E7BFF'); p,c=new(); t=lambda k:thumb(k,.80); line(c,t,15,col(K)); fill(c,t,W); o['like']=(b,p)
    b,c=new(); base(c,blob,'FF4F86','E0245E'); p,c=new(); h=lambda k:heart(k,0,6,48); line(c,h,15,col(K)); fill(c,h,W); o['love']=(b,p)
    y1,y2='FFD23A','FFAE1E'
    ck=lambda c,y:[fill(c,lambda k:ell(k,m*64,y,14,9),col('FF7A6A')) for m in(-1,1)]
    b,c=new(); base(c,blob,y1,y2); ck(c,8); [ln(c,lambda k:(k.new_path(),k.arc(m*34,-16,14,1.1*PI,1.9*PI))) for m in(-1,1)]; ln(c,lambda k:(k.new_path(),k.arc(0,-2,14,.12*PI,.88*PI)),8)
    p,c=new(); h=lambda k:heart(k,0,62,38); line(c,h,15,col(K)); fill(c,h,col('FF3D70')); fill(c,lambda k:ell(k,-18,46,8,5,-.7),W); o['care']=(b,p)
    b,c=new(); base(c,blob,y1,y2); ck(c,12); [ln(c,lambda k:(k.new_path(),k.move_to(m*54,-34),k.line_to(m*28,-19),k.line_to(m*54,-4)),11) for m in(-1,1)]
    p,c=new(); m0=lambda k:(k.new_path(),k.move_to(-46,16),k.line_to(46,16),k.curve_to(48,52,26,70,0,70),k.curve_to(-26,70,-48,52,-46,16),k.close_path()); fill(c,m0,col('8A1E38')); c.save(); m0(c); c.clip(); fill(c,lambda k:ell(k,0,72,30,20),col('FF6A88')); fill(c,lambda k:k.rectangle(-60,10,120,18),W); c.restore(); line(c,m0,9,col(K)); o['haha']=(b,p)
    b,c=new(); base(c,blob,y1,y2); ck(c,20); [ln(c,lambda k:(k.new_path(),k.arc(m*36,-44,14,1.15*PI,1.85*PI)),8) for m in(-1,1)]; p,c=new(); eye(c,-36,-16); eye(c,36,-16); q=lambda k:ell(k,0,42,15,20); fill(c,q,col('8A1E38')); line(c,q,9,col(K)); o['wow']=(b,p)
    b,c=new(); base(c,blob,'7EC4FF','4A98F0'); eye(c,-36,-4,14); eye(c,36,-4,14); [ln(c,lambda k:(k.new_path(),k.move_to(m*56,-34),k.line_to(m*26,-46)),8) for m in(-1,1)]; ln(c,lambda k:(k.new_path(),k.arc(0,56,17,1.15*PI,1.85*PI)))
    p,c=new(); t=lambda k:TEAR(k,52,18,.95); line(c,t,13,col(K)); fill(c,t,col('E4F6FF')); o['sad']=(b,p)
    b,c=new(); base(c,blob,'FF6A48','E8382A'); p,c=new(); eye(c,-34,6,13); eye(c,34,6,13); [ln(c,lambda k:(k.new_path(),k.move_to(m*60,-30),k.line_to(m*18,-10)),13) for m in(-1,1)]; ln(c,lambda k:(k.new_path(),k.move_to(-24,50),k.line_to(-10,40),k.line_to(10,50),k.line_to(24,40)),9); o['angry']=(b,p)
    return o
# 10: đèn neon
def neon():
    o={}
    def G(c,q,h,w=8):
        for sig,ww,a in((13,w*2.2,.75),(5,w*1.5,.9)): blurred(c,lambda k:line(k,q,ww,col(h,a)),sig)
        line(c,q,w,col(h)); line(c,q,w*.42,white(.95))
    def ring(c,h): fill(c,disc,rad(0,0,10,0,0,R,(0,'1A1430',.96),(1,'0C0A18',.96))); G(c,lambda k:circ(k,0,0,R-15),h,7)
    b,c=new(); ring(c,'5A6BFF'); p,c=new(); G(c,lambda k:thumb(k,.80),'B06BFF',7); o['like']=(b,p)
    b,c=new(); ring(c,'FF3D9A'); p,c=new(); G(c,lambda k:heart(k,0,8,48),'FF4F7A',8); o['love']=(b,p)
    Y='FFC83A'
    b,c=new(); ring(c,Y); [G(c,lambda k:(k.new_path(),k.arc(m*36,-18,15,1.1*PI,1.9*PI)),Y) for m in(-1,1)]; G(c,lambda k:(k.new_path(),k.arc(0,-4,15,.15*PI,.85*PI)),Y,7); p,c=new(); G(c,lambda k:heart(k,0,52,27),'FF4F8A',7); o['care']=(b,p)
    b,c=new(); ring(c,'FFE24A'); [G(c,lambda k:(k.new_path(),k.move_to(m*56,-38),k.line_to(m*30,-22),k.line_to(m*56,-6)),'FFE24A') for m in(-1,1)]; p,c=new(); G(c,lambda k:(k.new_path(),k.move_to(-44,18),k.line_to(44,18),k.curve_to(44,50,24,66,0,66),k.curve_to(-24,66,-44,50,-44,18),k.close_path()),'FF8A3A',8); o['haha']=(b,p)
    b,c=new(); ring(c,'3AF0D0'); [G(c,lambda k:(k.new_path(),k.arc(m*36,-42,14,1.15*PI,1.85*PI)),'3AF0D0',6) for m in(-1,1)]; p,c=new(); [G(c,lambda k:ell(k,m*36,-14,11,14),'3AF0D0',7) for m in(-1,1)]; G(c,lambda k:ell(k,0,42,15,20),'FF6AD0',7); o['wow']=(b,p)
    b,c=new(); ring(c,'4AA8FF'); [G(c,lambda k:ell(k,m*36,-4,8,10),'4AA8FF',7) for m in(-1,1)]; [G(c,lambda k:(k.new_path(),k.move_to(m*56,-34),k.line_to(m*28,-46)),'4AA8FF',6) for m in(-1,1)]; G(c,lambda k:(k.new_path(),k.arc(-4,62,19,1.15*PI,1.85*PI)),'4AA8FF',7); p,c=new(); G(c,lambda k:TEAR(k,50,18,.8),'8AE8FF',6); o['sad']=(b,p)
    b,c=new(); ring(c,'FF4A3A'); p,c=new(); [G(c,lambda k:ell(k,m*34,8,8,9),'FF7A4A',7) for m in(-1,1)]; [G(c,lambda k:(k.new_path(),k.move_to(m*60,-32),k.line_to(m*20,-12)),'FF4A3A',9) for m in(-1,1)]; G(c,lambda k:(k.new_path(),k.move_to(-22,54),k.curve_to(-10,42,10,42,22,54)),'FF4A3A',8); o['angry']=(b,p)
    return o
SETS=[('candy','Kẹo bóng',A),('mochi','Mochi',shared(B)),('classic','Kiểu Facebook',shared(E_)),('cat','Mèo con',D),('bunny','Thỏ con',bunny),('bear','Gấu con',bear),('star','Ngôi sao',star),('ghost','Ma nhỏ',ghost),('sticker','Nhãn dán',sticker),('neon','Đèn neon',neon)]
if __name__=='__main__':
    import sys
    font=ImageFont.truetype('/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf',46); k=196; WW=1500; HH=330
    sheet=Image.new('RGB',(WW,HH*10+20),(22,23,27)); d=ImageDraw.Draw(sheet)
    for i,(key,name,f) in enumerate(SETS):
        y=i*HH+20; o=f(); d.text((36,y),f'Mẫu {i+1} · {name}',font=font,fill=(255,255,255)); d.rounded_rectangle((20,y+68,WW-20,y+68+232),116,fill=(48,50,58))
        for j,e in enumerate(ORDER): im=merged(o[e],k); sheet.paste(im,(42+j*204,y+68+18),im)
        if len(sys.argv)>1:
            for n,(b,p) in o.items():
                for w,q in(('base',b),('part',p)): q.write_to_png(f'{sys.argv[1]}/face_{i+1}_{n}_{w}@3x.png')
    sheet.save('/home/claude/out/Mau-cam-xuc-10.png'); sheet.crop((0,4*HH,WW,10*HH+20)).resize((1050,1400)).save('/tmp/wrap/last.png')
