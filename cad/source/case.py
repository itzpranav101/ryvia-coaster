# makes the four case parts (cadquery, https://cadquery.readthedocs.io)
# it starts from the earlier version of the case in cad/source/earlier and gives it the raised-corner shape
#
#   pip install cadquery
#   python cad/source/case.py            writes into cad/
#   python cad/source/case.py some/folder
import cadquery as cq, numpy as np, math, sys, os
from OCP.Geom import Geom_BSplineSurface
from OCP.TColgp import TColgp_Array2OfPnt
from OCP.TColStd import TColStd_Array1OfReal, TColStd_Array1OfInteger
from OCP.gp import gp_Pnt
from OCP.BRepBuilderAPI import BRepBuilderAPI_MakeFace, BRepBuilderAPI_Sewing, BRepBuilderAPI_MakeSolid
from OCP.TopoDS import TopoDS
HERE=os.path.dirname(os.path.abspath(__file__)); OLD=os.path.join(HERE,'earlier')
OUT=sys.argv[1] if len(sys.argv)>1 else os.path.dirname(HERE); os.makedirs(OUT,exist_ok=True)
old=cq.importers.importStep(OLD+'/1_shell_SILVER_seat-up.step').val()
# ---- cavity outline from the verified shell
ceil=[f for f in old.Faces() if f.geomType()=='PLANE' and f.Area()>5000][0]
cav=cq.Workplane(obj=cq.Solid.extrudeLinear(ceil.outerWire(),[],cq.Vector(0,0,-6)))  # 8.3 -> 2.3
P=np.array([p.toTuple()[:2] for p in cav.val().Edges() and [e.positionAt(t) for e in ceil.outerWire().Edges() for t in np.linspace(0,1,60)]])
ang=np.arctan2(P[:,1],P[:,0]); rad=np.hypot(P[:,0],P[:,1])
def fold(a):
    a=abs(((a+math.pi/4)%(math.pi/2))-math.pi/4); return a   # 0..45 deg
fa=np.array([fold(a) for a in ang]); keep=~((abs(P[:,0])<7.6)&(P[:,1]>40)|(abs(P[:,0])<6)&(P[:,1]<-40))
o=np.argsort(fa[keep]); FA=fa[keep][o]; FR=rad[keep][o]
KH=7
M_=np.array([[math.cos(4*k*t) for k in range(KH)] for t in FA]);co=np.linalg.lstsq(M_,FR,rcond=None)[0]
print('cavity outline fit error',round(float(abs(M_@co-FR).max()),4))
cavr=lambda a:float(sum(co[k]*math.cos(4*k*a) for k in range(KH)))
# ---- outside skin (the B shape in the pictures)
R=42.;q=55.5-R
ss=lambda t:(lambda t:t*t*(3-2*t))(min(max(t,0),1))
def smax(a,b,k):h=max(k-abs(a-b),0)/k;return max(a,b)+h*h*k*.25
def bnd(x,y):ax=abs(x)-q;ay=abs(y)-q;return math.hypot(max(ax,0),max(ay,0))+min(max(ax,ay),0)-R
def h(a,r):c=abs(math.sin(2*a));c=c*c*(1.6-.6*c);return 10.7+(4.5+8*c)*ss((r-42)/(14+5*c))
def f(a,r,z):return smax((z-h(a,r))*.72,bnd(r*math.cos(a),r*math.sin(a)),7)
ZM=8.6; ZB=2.7
def rout(a,z):
    lo,hi=43,70
    for _ in range(50):
        m=(lo+hi)/2
        if f(a,m,z)<0:lo=m
        else:hi=m
    return lo
def ztop(a,r):
    lo,hi=8,30
    for _ in range(50):
        m=(lo+hi)/2
        if f(a,r,m)<0:lo=m
        else:hi=m
    return lo
NV=46
def profile(a):
    rm=rout(a,ZM); rb=cavr(a)+1.35; pts=[]
    for t in np.linspace(0,math.pi/2,300)[:-1]:   # lower edge, elliptic, ends vertical
        pts.append((rb+(rm-rb)*math.sin(t), ZB+(ZM-ZB)*(1-math.cos(t))))
    # over the crown: polar sweep about a point inside
    zc=ZM; rc=47.
    zsweep=[]
    for b in np.linspace(0,math.pi/2,500):
        lo,hi=0,40
        for _ in range(50):
            m=(lo+hi)/2
            if f(a,rc+m*math.cos(b),zc+m*math.sin(b))<0:lo=m
            else:hi=m
        pts.append((rc+lo*math.cos(b),zc+lo*math.sin(b)))
    for r in np.linspace(47,40,200)[1:]: pts.append((r,h(a,r) if r>42 else 10.7))
    # blend h() with the smax surface near r=47 is identical because the rim is >7 away in f; resample by arc length
    p=np.array(pts);d=np.r_[0,np.cumsum(np.hypot(*np.diff(p,axis=0).T))]
    s=np.linspace(0,d[-1],NV); return np.c_[np.interp(s,d,p[:,0]),np.interp(s,d,p[:,1])]
NU=144
G=np.zeros((NU,NV,3))
for i in range(NU):
    a=2*math.pi*i/NU; j_=min(i%36,36-i%36); PR=globals().setdefault('PR',{}); pr=PR[j_] if j_ in PR else PR.setdefault(j_,profile(2*math.pi*j_/NU)); G[i,:,0]=pr[:,0]*math.cos(a);G[i,:,1]=pr[:,0]*math.sin(a);G[i,:,2]=pr[:,1]
# low-pass around the coaster: only smooth 4-fold harmonics survive, so reflections run clean
TH=2*np.pi*np.arange(NU)/NU; F_=np.array([[math.cos(4*k*t) for k in range(9)] for t in TH]); PJ=F_@np.linalg.pinv(F_)
Rg=np.hypot(G[...,0],G[...,1]);R2=PJ@Rg;Z2=PJ@G[...,2]
print('smoothing moved the surface by at most',round(float(max(abs(R2-Rg).max(),abs(Z2-G[...,2]).max())),3))
Z2[:,0]=2.7;Z2[:,-1]=10.7;R2[:,-1]=40
G[...,0]=R2*np.cos(TH)[:,None];G[...,1]=R2*np.sin(TH)[:,None];G[...,2]=Z2
# periodic cubic in u, clamped cubic in v
A=np.zeros((NU,NU))
for i in range(NU):A[i,(i-1)%NU]=1/6;A[i,i]=4/6;A[i,(i+1)%NU]=1/6
Cu=np.linalg.solve(A,G.reshape(NU,-1)).reshape(NU,NV,3)
tv=np.linspace(0,1,NV); kn=np.r_[[0]*4,tv[2:-2],[1]*4]
def basis(i,k,t):
    if k==0:return 1. if (kn[i]<=t<kn[i+1]) or (t==1 and kn[i]<kn[i+1]==1) else 0.
    x=0
    if kn[i+k]>kn[i]:x+=(t-kn[i])/(kn[i+k]-kn[i])*basis(i,k-1,t)
    if kn[i+k+1]>kn[i+1]:x+=(kn[i+k+1]-t)/(kn[i+k+1]-kn[i+1])*basis(i+1,k-1,t)
    return x
B=np.array([[basis(j,3,t) for j in range(NV)] for t in tv])
C=np.einsum('jk,ikd->ijd',np.linalg.inv(B),Cu)
arr=TColgp_Array2OfPnt(1,NU,1,NV)
for i in range(NU):
    for j in range(NV):arr.SetValue(i+1,j+1,gp_Pnt(*map(float,C[(i-1)%NU,j])))
uk=TColStd_Array1OfReal(1,NU+1);um=TColStd_Array1OfInteger(1,NU+1)
for i in range(NU+1):uk.SetValue(i+1,float(i));um.SetValue(i+1,1)
vv=np.unique(kn);vk=TColStd_Array1OfReal(1,len(vv));vm=TColStd_Array1OfInteger(1,len(vv))
for i,x in enumerate(vv):vk.SetValue(i+1,float(x));vm.SetValue(i+1,4 if x in(0,1) else 1)
surf=Geom_BSplineSurface(arr,uk,vk,um,vm,3,3,True,False)
skin=cq.Face(BRepBuilderAPI_MakeFace(surf,1e-6).Face())
rings=[e for e in skin.Edges() if e.BoundingBox().zlen<.02]
rings=sorted({round(e.BoundingBox().zmin,2):e for e in rings}.items())
sew=BRepBuilderAPI_Sewing(1e-3);sew.Add(skin.wrapped)
for z,e in rings:sew.Add(cq.Face.makeFromWires(cq.Wire.assembleEdges([e])).wrapped)
sew.Perform();sh=cq.Shape.cast(sew.SewedShape())
hull=cq.Solid.makeSolid(sh if isinstance(sh,cq.Shell) else sh.Shells()[0])
if hull.Volume()<0: hull=cq.Shape.cast(hull.wrapped.Reversed())
print('hull valid',hull.isValid(),'vol',round(hull.Volume()),'rings',[z for z,_ in rings])
# ---- cut the inside, keep the verified posts
W=cq.Workplane
cavs=cav.val()
posts=old.intersect(cavs)
shell=hull.cut(cavs)
shell=shell.cut(W('XY',origin=(0,0,9.6)).circle(42.3).extrude(5).val())          # disc pocket
for x,y in((-31.75,-31.75),(31.75,-31.75),(31.75,31.75)):
    shell=shell.cut(W('XY',origin=(x,y,8)).circle(1.3).extrude(1.4).val())       # brass inserts
shell=shell.cut(W('XY',origin=(0,0,8.0)).circle(6.25).extrude(2).val())
usb=W('XZ',origin=(0,44,0)).moveTo(0,5.5).rect(14,8).extrude(-20).edges('|Y and >Z').fillet(1.5).val()
btn=W('XZ',origin=(0,-45.5,0)).moveTo(0,6).rect(10.2,3.6).extrude(20).edges('|Y').fillet(1.79).val()
pf=profile(-math.pi/2)[:14]; yc=float(np.interp(3.15,pf[:,1],pf[:,0]))
shell=shell.cut(usb).cut(btn).cut(W('XY',origin=(0,-yc-5,2)).rect(10.2,10).extrude(4).val())
print('lip cut back at',yc)
shell=shell.fuse(posts)
shell=shell.fuse(W('XY',origin=(0,0,8.85)).rect(12.9,1.3).extrude(1.2,both=False).val().intersect(W('XY',origin=(0,0,8)).circle(6.4).extrude(1.55).val()))
shell=shell.fuse(W('XY',origin=(0,0,8.2)).rect(12.9,1.3).extrude(1.0).val().intersect(W('XY',origin=(0,0,8)).circle(6.4).extrude(1.55).val())).clean()
print('shell',shell.ShapeType(),len(shell.Solids()),shell.isValid(),round(shell.Volume()),[round(v,2) for v in(lambda b:(b.xmin,b.xmax,b.ymin,b.ymax,b.zmin,b.zmax))(shell.BoundingBox())])
disc=W('XY',origin=(0,0,9.6)).circle(42).extrude(1.2).edges('>Z').fillet(.3)
cq.exporters.export(W(obj=shell.Solids()[0] if len(shell.Solids())==1 else shell),OUT+'/1_shell_SILVER.step')
cq.exporters.export(disc,OUT+'/2_top-disc_BLACK-infrared.step')
b=cq.importers.importStep(OLD+'/3_button_SILVER_stem-down-face-up.step').val()
for fc in b.Faces():
    x=fc.BoundingBox();print(fc.geomType(),'x %.2f %.2f y %.2f %.2f z %.2f %.2f'%(x.xmin,x.xmax,x.ymin,x.ymax,x.zmin,x.zmax))
print('new front at button height',-rout(-math.pi/2,8.6),[ (z,round(float(np.interp(z,profile(-math.pi/2)[:14,1],profile(-math.pi/2)[:14,0])),2)) for z in(4.2,6,7.8)])
# ---- button: same flange and switch pusher, longer stem, face follows the case 0.4 mm proud
stem=W('XZ',origin=(0,-45.6,0)).moveTo(0,6).rect(9.2,2.6).extrude(20).edges('|Y').fillet(1.29).val()
stem=stem.intersect(hull.moved(cq.Location(cq.Vector(0,-.4,0))))
rear=b.intersect(W('XY',origin=(0,0,0)).box(40,10,40).translate((0,-40.6,0)).val())   # keeps y > -45.6
btn2=rear.fuse(stem).clean()
btn2=btn2.Solids()[0] if len(btn2.Solids())==1 else btn2
B_=btn2.BoundingBox();print('button',len(btn2.Solids()),btn2.isValid(),round(btn2.Volume()),round(B_.ymin,2),round(B_.ymax,2))
cq.exporters.export(W(obj=btn2),OUT+'/3_button_SILVER.step')
import shutil;shutil.copy(OLD+'/2_base_WHITE_floor-down.step',OUT+'/4_base_WHITE.step')
base=cq.importers.importStep(OLD+'/2_base_WHITE_floor-down.step').val()
S=shell.Solids()[0]; dv=disc.val()
# ---- checks
parts={'shell':S,'disc':dv,'button':btn2,'base':base}
ks=list(parts)
for i in range(4):
    for j in range(i+1,4):
        v=parts[ks[i]].intersect(parts[ks[j]]).Volume(); print('overlap',ks[i],ks[j],round(v,3))
print('button clearance to shell',round(btn2.distance(S),3),'disc to rim', 42.3-42)
extra=S.intersect(cavs).cut(old); print('new material inside the board space',round(extra.Volume(),3))
gone=old.intersect(cavs).cut(S); print('missing post material',round(gone.Volume(),3))
