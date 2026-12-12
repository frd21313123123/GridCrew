"""Parametric fire suit, racing helmet and gauntlets. Called inside Blender.
Sections run along Z. Azimuth zero lies at the front (+Y).
All panels follow the deformed cloth so piping and embroidery sit on its surface.
"""
from math import sin, cos, pi, tau, sqrt, exp, radians
from mathutils import Vector, Matrix
import numpy as np
import bpy

def fabric(out,materials,manifest):
    # Woven twill: diagonal floats, raised warp and weft, stochastic yarn.
    y,x=np.mgrid[0:512,0:512]
    a=x*tau/8
    b=y*tau/8
    w=(np.floor(x/8)+np.floor(y/8))%4<2
    rng=np.random.default_rng(74621)
    n=rng.normal(0,.026,x.shape)
    h=np.where(w,np.cos(a+pi),np.cos(b+pi))*.078+n
    h+=.016*np.sin(3*a)*np.cos(2*b)
    dx=np.roll(h,1,1)-np.roll(h,-1,1)
    dy=np.roll(h,1,0)-np.roll(h,-1,0)
    rgb=np.stack([.5+dx*.53,.5+dy*.53,.5+.5*np.sqrt(np.maximum(0,1-dx**2-dy**2)),np.ones_like(h)],-1)
    img=bpy.data.images.new('GC 2x2 twill',512,512,alpha=False)
    img.colorspace_settings.name='Non-Color'
    img.pixels.foreach_set(rgb.astype(np.float32).reshape(-1))
    img.file_format='PNG'
    img.filepath_raw=str(out/'twill_n.png')
    img.save()
    img.pack()
    for mat in ('suit','race','soft','back','seam'):
        material=materials[mat]
        nodes=material.node_tree.nodes
        links=material.node_tree.links
        tex=nodes.new('ShaderNodeTexImage')
        tex.image=img
        tex.location=(-720,-210)
        normal=nodes.new('ShaderNodeNormalMap')
        normal.location=(-400,-210)
        normal.inputs['Strength'].default_value=.67
        links.new(tex.outputs['Color'],normal.inputs['Color'])
        links.new(normal.outputs['Normal'],nodes['Principled BSDF'].inputs['Normal'])
        manifest[material.name]['Stages'][0]['normalMap']='/art/gridcrew/twill_n.png'

def curve(b,mat,path,r=.0018,n=6):
    pts=[Vector(v) for v in path]
    if len(pts)<2:return
    vs=[]
    up=Vector((0,0,1))
    for j,p in enumerate(pts):
        tangent=(pts[min(j+1,len(pts)-1)]-pts[max(j-1,0)]).normalized()
        if abs(tangent.dot(up))>.997:
            up=Vector((1,0,0)) if abs(tangent.x)<.8 else Vector((0,1,0))
        side=tangent.cross(up).normalized()
        up=side.cross(tangent).normalized()
        for i in range(n):
            a=i*tau/n
            vs.append(p+up*(r*cos(a))+side*(r*sin(a)))
    fs=[(j*n+i,j*n+(i+1)%n,(j+1)*n+(i+1)%n,(j+1)*n+i) for j in range(len(pts)-1) for i in range(n)]
    b.add(vs,fs,mat)
def lerp(a,b,f):return a+(b-a)*f
def gauss(t,s):return exp(-min(60,(t/s)**2))
def seq(a,b,n):return [lerp(a,b,i/n) for i in range(n+1)]
def grid(b,mat,point,cols,rows,flip=False):
    vs=[point(i,j) for j in rows for i in cols]
    w=len(cols)
    fs=[(k,k+w,k+w+1,k+1) for k in range(len(vs)-w) if (k+1)%w!=0]
    b.add(vs,[tuple(reversed(f)) for f in fs] if flip else fs,mat)
class Shell:
    def __init__(self,body,rings,n=38,step=3,material='suit',folds=(),bias=0):
        self.b=body
        self.rings=rings
        self.folds=folds
        self.bias=bias
        self.n=n
        levels=[]
        for i in range(1,len(rings)):
            levels.extend(seq(rings[i-1][0],rings[i][0],step)[:-1])
        levels.append(rings[-1][0])
        verts=[self.point(i*tau/n,z) for z in levels for i in range(n)]
        for j in range(len(levels)-1):
            for i in range(n):
                a=j*n+i
                c=j*n+(i+1)%n
                m=material if type(material)==str else material((i+.5)*tau/n,(levels[j]+levels[j+1])*.5)
                body.f.append(tuple(len(body.v)+k for k in (a,a+n,c+n,c)))
                body.m.append(m)
                body.s.append(True)
        body.f.extend([tuple(range(len(body.v),len(body.v)+n)),tuple(reversed(range(len(body.v)+len(verts)-n,len(body.v)+len(verts))))])
        body.m.extend(['pad','pad'])
        body.s.extend([False,False])
        body.v.extend(verts)
    def dims(self,z):
        j=0
        while j<len(self.rings)-2 and self.rings[j+1][0]<z: j+=1
        r=self.rings
        t=max(0,min(1,(z-r[j][0])/(r[j+1][0]-r[j][0])))
        def get(k,i):
            row=r[max(0,min(len(r)-1,k))]
            return row[i] if len(row)>i else 0
        def hermite(i):
            a,b,c,d=[get(k,i) for k in (j-1,j,j+1,j+2)]
            return b+.5*t*(c-a+t*(2*a-5*b+4*c-d+t*(3*b-a-3*c+d)))
        return [hermite(i) for i in (1,2,3)]
    def point(self,a,z,offset=0):
        u,v,m=self.dims(z)
        r=offset
        if self.folds:
            # Tension ridges tighten near seam lines. Stagger crests around the cylinder.
            r+=.00145*(sin(a*9+z*15)+.37*cos(a*15-z*26))+.0012*cos(5*a+11*z)
            for loc,w,h,ang in self.folds:
                dz=(z-loc)+w*(.91*sin(2*a+ang)+.68*cos(3*a+ang*1.6)+.19*sin(6*a))
                r+=h*(gauss(dz,w)-.63*gauss(dz+.011,w*.83))*(.62+.38*cos(a*3+ang))
        return Vector(((u+r)*sin(a),(v+r)*cos(a)+m+self.bias,z))
    def seam(self,points,mat='seam',radius=.0017,offset=.0012):
        curve(self.b,mat,[self.point(a,z,offset) for a,z in points],radius)
    def band(self,mat,z1,z2,start=0,end=tau,n=36,thick=.002):
        grid(self.b,mat,lambda a,y:self.point(a,lerp(z1(a) if callable(z1) else z1,z2(a) if callable(z2) else z2,y),thick),seq(start,end,n),seq(0,1,3))
    def label(self,text,z,h,mat='piping',a=0,w=None,d=.005):
        # Original lettering is meshed so identifiers stay sharp in close-ups.
        data=bpy.data.curves.new('GC patch','FONT')
        data.body=text
        data.align_x='CENTER'
        data.align_y='CENTER'
        data.resolution_u=3
        data.shear=.16
        data.space_character=1.09
        obj=bpy.data.objects.new('Patch',data)
        bpy.context.scene.collection.objects.link(obj)
        ev=obj.evaluated_get(bpy.context.evaluated_depsgraph_get())
        m=ev.to_mesh()
        if len(m.vertices):
            v=[p.co for p in m.vertices]
            span=max(p.x for p in v)-min(p.x for p in v)
            size=max(p.y for p in v)-min(p.y for p in v)
            length=w or h*span/size
            center=(max(p.y for p in v)+min(p.y for p in v))*.5
            width=self.dims(z)[0]
            m.calc_loop_triangles()
            self.b.add([self.point(a-p.x*length/(span*width),z+(p.y-center)*h/size,d) for p in v],
                       [tuple(tri.vertices) for tri in m.loop_triangles],mat,False)
        ev.to_mesh_clear()
        bpy.data.objects.remove(obj,do_unlink=True)
        bpy.data.curves.remove(data)
def folds(seed,locs):
    return [(z,.009+(.0027*(i%3)),.0045+.0015*(i%4),seed+1.713*i) for i,z in enumerate(locs)]

def torso(Shape,R):
    b=Shape()
    def panel(a,z):
        if z>.436+.034*cos(2*a):return 'race'
        return 'back' if abs(cos(a))<.41 else 'suit'
    shell=Shell(b,[(-.095,.067,.067),(-.079,.12,.089),(-.046,.164,.113),(.003,.179,.127,-.006),
          (.044,.177,.125),(.084,.159,.119),(.122,.157,.117),(.144,.17,.126),(.182,.162,.126),
          (.217,.159,.121),(.269,.164,.125),(.319,.174,.126),(.365,.187,.134,.004),(.405,.202,.139,.009),
          (.447,.205,.129,.006),(.473,.199,.119),(.498,.164,.099),(.53,.095,.075),(.54,.075,.069)],
          52,4,panel,folds(.3,[.013,.051,.131,.157,.178,.204,.241,.287,.311,.416,.47]))
    # Flame resistant balaclava, wrapped neck gusset and fastener
    Shell(b,[(.487,.091,.087),(.51,.095,.087),(.539,.093,.083),(.56,.084,.08),(.608,.076,.073)],28,2,'soft',folds(4,[.51,.539,.56]))
    b.loft('back',[(.502,.108,.107),(.525,.104,.104),(.547,.101,.1),(.551,.093,.091)],36)
    b.loft('race',[(.523,.105,.106),(.542,.103,.103)],36)
    b.loft('piping',[(.516,.109,.108),(.519,.107,.108)],36)
    b.box('leather',(.016,.104,.528),(.091,.011,.036),bevel=.004)
    b.rod('alloy',(.039,.108,.527),(.039,.114,.527),.007,12)
    # Shoulder yoke and contrasting piping, full-length zipper with puller
    shell.band('race',lambda a:.403+.036*cos(a*2),lambda a:.465+.017*cos(a*2),n=52,thick=.0035)
    shell.band('piping',lambda a:.4+.036*cos(a*2),lambda a:.405+.036*cos(a*2),n=52,thick=.005)
    for k in (-1,1):
        shell.seam([(k*(1.106-.11*cos(z*12)),z) for z in seq(.122,.461,38)],'seam',.0029,.0038)
        shell.seam([(pi+k*(1.11-.1*cos(z*12)),z) for z in seq(.122,.459,36)],'race',.0036,.0032)
        shell.seam([(k*.041,z) for z in seq(.105,.517,42)],'back',.0046,.0062)
        # Diagonal zipped pockets, sculpted welt
        line=[(k*(.48+.38*q),.232-.056*q) for q in seq(0,1,16)]
        shell.seam(line,'back',.0085,.0044)
        shell.seam(line,'stitch',.0014,.013)
        b.orb('alloy',shell.point(k*.484,.226,.016),(.0045,.0031,.011),10,5)
        for t in range(3):
            p=shell.point(k*(.455+.075*t),.259,.005)
            b.box('race',p,(.009,.004,.026),R(0,-25,-k*26),.001)
        # Shoulder epaulette tabs
        b.box('back',(k*.158,0,.495),(.095,.071,.016),R(0,k*19,0),.006)
        b.box('race',(k*.158,0,.504),(.084,.054,.007),R(0,k*19,0),.003)
    shell.seam([(0,z) for z in seq(.1,.509,37)],'gunmetal',.0021,.008)
    for z in seq(.127,.48,40):
        b.box('alloy',shell.point(0,z,.009),(.007,.002,.0016),bevel=.0005)
    b.ring('alloy',shell.point(0,.46,.014),.008,.0016,R(90),12,5)
    b.box('alloy',shell.point(0,.447,.014),(.006,.003,.018),bevel=.001)
    # Chest embroidery and arched back print.
    shell.band('back',.348,.408,.157,.819,13,.0045)
    shell.label('GRID',.391,.018,'piping',.49,.082,.009)
    shell.label('CREW',.366,.017,'race',.488,.085,.009)
    shell.label('SERVICE',.379,.013,'piping',-.495,.093,.007)
    for i,c in enumerate(('piping','race','seam')):
        shell.band(c,.344,.357,-.813+i*.204,-.626+i*.204,4,.006)
    shell.label('GRIDCREW',.38,.043,'piping',pi,.288,.008)
    shell.label('P I T   S E R V I C E',.333,.014,'race',pi,.192,.007)
    shell.seam([(a,.358) for a in seq(pi-.728,pi+.728,28)],'race',.0017,.008)
    # Woven belt, buckle and release tongue
    b.loft('leather',[(.062,.172,.127),(.067,.18,.135),(.112,.177,.134),(.117,.168,.126)],44)
    for z in (.071,.11):
        b.ring('seam',(0,0,z),.135,.002,Matrix.Diagonal(Vector((1.34,1,1))),40)
    for k in (-1,1):
        for j in range(2):
            b.box('back',(k*(.103+.061*j),.11-j*.058,.091),(.025,.013,.067),R(0,0,-k*(28+j*36)),.003)
    b.box('gunmetal',(0,.136,.092),(.097,.014,.049))
    b.box('back',(0,.145,.092),(.081,.007,.034))
    b.box('race',(0,.15,.092),(.049,.005,.021))
    # Radio with volume controls, flexible coiled PTT lead and a chest mic
    b.box('back',(.157,-.079,.111),(.062,.066,.147),R(0,0,22),.008)
    b.box('leather',(.162,-.081,.093),(.071,.077,.081),R(0,0,22))
    b.rod('back',(.14,-.098,.177),(.127,-.115,.292),.005)
    for dx in (0,.015):
        b.rod('alloy',(.156+dx,-.069,.18),(.156+dx,-.069,.192),.005,10)
    path=[(.171,-.08,.177),(.19,-.02,.198)]
    path.extend([(.174+.005*cos(t*34*pi),.009+.006*sin(t*34*pi),.205+t*.131) for t in seq(0,1,118)])
    path.extend([(.185,.044,.379),(.158,.088,.425),(.135,.113,.453)])
    curve(b,'carbon',path,.0038)
    b.box('back',(.135,.112,.437),(.046,.029,.064),R(0,-13,-23),.009)
    for j in range(4): b.box('grip',(.14,.126,.433+.006*j),(.029,.006,.003),R(0,0,-20))
    return b.finish('body'),fuel_vest(shell,Shape,R)

def fuel_vest(s,Shape,R):
    """Removable aluminised over-bib, webbing, clips and equipment pouch.

    Reuse the undersuit's drape and pelvis pivot. Only the assigned fuel
    handler wears this layer, including when the game scales the torso.
    """
    b=Shape()
    s.b=b
    def edge(z):
        return 1.058-.406*max(0,(z-.275)/.137)**1.5
    def cloth(t,z):
        hem=.019*gauss(z-.084,.056)
        return s.point(t*edge(z),z,.018+hem+.002*sin(t*25+z*10))
    grid(b,'heatshield',cloth,seq(-1,1,44),seq(.044,.412,48))
    for z in (.044,.412):
        curve(b,'back',[cloth(t,z) for t in seq(-1,1,36)],.0052)
    s.band('back',.301,.388,-.64,.64,28,.025)
    s.label('FUEL',.35,.043,'piping',0,.154,.03)
    s.band('race',.311,.321,-.555,.555,24,.03)
    s.band('back',.25,.285,0,tau,52,.021)
    s.band('race',.254,.26,0,tau,52,.024)
    for k in (-1,1):
        curve(b,'back',[cloth(k,z) for z in seq(.044,.412,40)],.0046)
        curve(b,'stitch',[cloth(k*.967,z) for z in seq(.045,.408,58)],.0014)
        # Rolled webbing over the shoulder and two locking buckles.
        front=[s.point(k*.519,z,.023) for z in seq(.385,.481,12)]
        rear=[s.point(pi-k*(.659-(.489-z)*.573),z,.019) for z in seq(.471,.267,16)]
        loop=front+[(k*.112,.096,.504),(k*.116,.045,.528),(k*.117,0,.534),
                    (k*.116,-.068,.517),(k*.113,-.104,.487)]+rear
        path=[Vector(p) for p in loop]
        grid(b,'pad',lambda t,i:path[i]+Vector((t,0,0)),seq(-.023,.023,4),range(len(path)))
        for side in (-1,1):
            curve(b,'race',[p+Vector((side*.022,0,0)) for p in path],.0031)
            curve(b,'stitch',[p+Vector((side*.017,0,.001)) for p in path],.0012)
        p=s.point(k*.519,.407,.031)
        rot=R(0,0,-k*24)
        b.box('alloy',p,(.059,.011,.041),rot,.005)
        b.box('rubber',p+rot@Vector((0,.006,0)),(.043,.008,.027),rot,.003)
        b.box('safety',p+rot@Vector((0,.01,0)),(.027,.005,.009),rot,.002)
        for z in (.064,.218):
            p=cloth(k*.872,z)
            normal=Vector((.77*k,.65,0))
            b.rod('gunmetal',p-normal*.002,p+normal*.005,.008,12)
            b.rod('alloy',p+normal*.005,p+normal*.006,.004,10)
    # Rear pull tab and segmented grip, belt-mounted case with two latches.
    s.band('back',.293,.406,pi-.688,pi+.688,26,.017)
    s.label('FUEL',.362,.037,'piping',pi,.145,.024)
    for i,ink in enumerate(('race','heatshield','race')):
        a=pi-.495+.33*i
        s.band(ink,.309,.328,a,a+.298,8,.023)
    b.box('leather',(0,-.153,.171),(.196,.061,.118),bevel=.014)
    b.box('back',(0,-.18,.199),(.197,.022,.069),bevel=.009)
    b.box('heatshield',(0,-.193,.207),(.141,.004,.012))
    for k in (-1,1):
        b.box('grip',(.053*k,-.186,.16),(.029,.011,.074),bevel=.003)
        b.box('gunmetal',(.053*k,-.194,.164),(.037,.013,.033),bevel=.004)
        b.box('alloy',(.053*k,-.202,.164),(.022,.002,.013))
    return b.finish('fuelVest')

def head(Shape,R,name='helmet',lensmat='visor',role='GC'):
    b=Shape()
    # Full-face motorsport shell: additional chin depth, tucked lower rim,
    # brow and integrated rear spoiler. Headsets are recessed into the shell.
    rings=[(-.143,.072,.089,.028),(-.137,.098,.132,.034),(-.121,.111,.157,.028),
           (-.092,.121,.159,.023),(-.059,.124,.153,.01),(-.026,.126,.145,.004),
           (.021,.128,.145,-.001),(.05,.124,.141,-.004),(.082,.112,.128,-.008),
           (.112,.089,.1,-.011),(.131,.06,.067,-.01),(.14,.035,.038,-.007),(.144,.003,.003,-.006)]
    s=Shell(b,rings,60,3,'team')
    s.band('carbon',-.141,-.127,n=60,thick=.002)
    s.band('piping',-.125,-.121,n=60,thick=.002)
    for k in (-1,1):
        # Side sweep, cutaway gloss carbon and contrast graphic
        def sweep(t,gap):
            return -.108+.124*max(0,min(1,(abs(t)-.44)/2.54))**1.25+gap
        a1,a2=sorted([.44*k,pi*k])
        for mat,off,w,d in [('back',0,.024,.0021),('piping',.004,.003,.0034),('gunmetal',.029,.008,.0029)]:
            s.band(mat,lambda t:sweep(t,off),lambda t:sweep(t,off+w),a1,a2,38,d)
        for i in range(3):
            s.band('carbon',.056+.013*i,.061+.013*i,*sorted([k*(1.12-.07*i),k*(2.67-.08*i)]),24,.003)
        # Recessed cooling ducts and contrast lips
        for a in (.27,.41,.55):
            s.band('carbon',-.114,-.088,*sorted([a*k,(a+.089)*k]),5,.004)
        s.band('back',.068,.084,*sorted([.23*k,.71*k]),14,.0025)
        s.band('gunmetal',.069,.072,*sorted([.23*k,.71*k]),14,.004)
        b.orb('carbon',(k*.061,-.056,.109),(.014,.047,.013),14,7,R(0,0,k*17))
    # Curved optical shield. Continuous unbroken reflection across the face.
    def lens(a,t,extra=0):
        edge=abs(a/1.43)**3
        z=lerp(-.059+.038*edge,.043-.013*edge,t)+.003*cos(a*3)
        return s.point(a,z,.0085+.011*sin(pi*t)*(1-.59*edge)+extra)
    grid(b,'carbon',lambda a,t:lens(a,t,-.0018),seq(-1.48,1.48,44),seq(-.077,1.083,12))
    grid(b,lensmat,lens,seq(-1.43,1.43,54),seq(0,1,16))
    for j in (0,1):
        curve(b,'rubber',[lens(a,j) for a in seq(-1.43,1.43,52)],.0024)
    for i in (0,1):
        curve(b,'gunmetal',[lens(a,.08+i*.84,.0009) for a in seq(-1.28,1.28,52)],.00048)
    grid(b,'back',lambda a,t:lens(a,t,.001),seq(-1.4,1.4,45),seq(.795,1,4))
    # Raised ribbon and name printed just above the visor.
    s.band('back',.044,.067,-1.27,1.27,42,.003)
    s.label('GRIDCREW',.0555,.014,'piping',0,.136,.0058)
    s.band('carbon',.045,.088,2.52,3.763,24,.0022)
    s.label(role,.069,.021,'piping',pi,.05 if role=='GC' else .095,.006)
    if name!='helmet':
        for k in (-1,1):
            a=k*.66
            s.band('ceramic',.082,.141,a-.093,a+.093,8,.004)
            s.band('ceramic',.082,.141,pi-a-.093,pi-a+.093,8,.004)
    s.label('TECHNICAL',-.051,.013,'piping',pi,.101,.003)
    for k in (-1,1):
        p=lens(1.158*k,.405,.0025)
        vec=Vector((.93*k,.377,0))
        b.rod('alloy',p-vec*.003,p+vec*.003,.0078,14)
        b.rod('pad',p+vec*.003,p+vec*.004,.0046,10)
        # Fastener with washer, inset drive, retention slot.
        for mat,x1,x2,rad,n in [('rubber',.118,.14,.0265,30),('gunmetal',.14,.143,.021,24),
            ('alloy',.143,.145,.012,20),('carbon',.145,.147,.008,6)]:
            b.rod(mat,(k*x1,.014,.006),(k*x2,.014,.006),rad,n)
        b.box('alloy',(k*.148,.014,.006),(.002,.011,.002),R(41),.0004)
        b.rod('back',(k*.095,-.064,-.074),(k*.124,-.064,-.074),.018,16)
        b.rod('gunmetal',(k*.124,-.064,-.074),(k*.134,-.064,-.074),.011,12)
        for i in range(3):
            s.band('pad',-.081+i*.009,-.076+i*.009,*sorted([.754*k,.995*k]),8,.004)
    # Chin grille, lock tab and a braided lead to the intercom.
    s.band('carbon',-.113,-.077,-.218,.218,20,.0035)
    for j in range(4): s.band('gunmetal',-.11+j*.008,-.107+j*.008,-.175,.175,11,.005)
    b.box('carbon',(0,.176,-.068),(.033,.014,.019),R(17),.004)
    b.box('gold',(0,.184,-.065),(.019,.004,.005),R(17),.001)
    for mat,x in [('back',.008),('alloy',.003)]:
        b.rod(mat,(-.122,-.064,-.074),(-.142,-.064,-.074),x)
    curve(b,'rubber',[(-.139,-.064,-.074),(-.144,-.066,-.098),(-.14,-.066,-.119),(-.117,-.063,-.143),(-.073,-.046,-.158)],.0046,9)
    b.box('carbon',(0,-.141,.036),(.16,.019,.012),R(-12))
    if name=='helmetAir':
        # Recessed chin intake with two replaceable ribbed cartridges.
        for k in (-1,1):
            p=Vector((.073*k,.118,-.069))
            f=Vector((.642*k,.762,-.092)).normalized()
            orient=f.to_track_quat('Z','Y').to_matrix()
            for mat,off,end,rad in [('back',-.012,.019,.035),('gunmetal',.019,.024,.036),
                ('rubber',.024,.047,.034),('alloy',.047,.052,.035),('carbon',.052,.054,.03)]:
                b.rod(mat,p+f*off,p+f*end,rad,24)
            for i in range(4):
                b.ring('pad',p+f*(.027+i*.0057),.034,.0017,orient,22,6)
            for i in range(-3,4):
                h=sqrt(.0008-(i*.007)**2)
                b.rod('gunmetal',p+orient@Vector((-h,i*.007,.055)),p+orient@Vector((h,i*.007,.055)),.0016,7)
    s.band('back',-.111,-.1,2.77,3.54,16,.003)
    return b.finish(name)

def sleeves(Shape,R):
    b=Shape()
    s=Shell(b,[(-.337,.031,.034),(-.311,.06,.059),(-.281,.064,.068),(-.259,.067,.067),
          (-.234,.065,.063),(-.21,.067,.071),(-.168,.068,.075),(-.143,.078,.079),(-.087,.076,.084),
          (-.038,.082,.087),(.006,.082,.082),(.042,.069,.069),(.066,.043,.039),(.075,.017,.013)],32,3,
          lambda a,z:'race' if z>-.131 else 'suit',folds(2.42,[-.295,-.267,-.237,-.203,-.166,-.122,-.05,-.01]))
    for z,mat,width in [(-.141,'piping',.009),(-.124,'back',.006),(-.116,'back',.003)]:
        s.band(mat,z,z+width,thick=.005)
    for k in (-1,1):
        s.seam([(k*1.773,z) for z in seq(-.238,.057,23)],'stitch',.0014,.002)
        s.band('back',-.095,-.029,k*pi*.5-.55,k*pi*.5+.55,12,.006)
        s.label('GC',-.06,.032,'piping',k*pi*.5,.052,.009)
        s.seam([(k*pi*.5+a,-.083) for a in seq(-.278,.278,11)],'race',.002,.01)
    b.orb('back',(0,-.04,-.293),(.054,.034,.069),16,9)
    arm=b.finish('arm')
    gloves=[]
    for k in (1,-1):
        b=Shape()
        sleeve=Shell(b,[(-.252,.041,.045),(-.225,.053,.052),(-.192,.052,.054),(-.16,.06,.061),
           (-.12,.064,.064),(-.085,.065,.069),(-.052,.065,.069),(-.023,.066,.065),(.017,.056,.055),(.048,.03,.03)],
           28,3,'suit',folds(3.1,[-.188,-.165,-.129,-.093,-.055,-.032,-.01]))
        for side in (-1,1):
            sleeve.seam([(side*1.41,z) for z in seq(-.178,-.002,21)],'seam',.0021,.002)
        cuff=Shell(b,[(-.279,.039,.037),(-.265,.042,.043),(-.249,.048,.048),(-.221,.056,.057),
                   (-.191,.062,.061),(-.177,.066,.067)],24,2,'leather')
        cuff.band('race',-.216,-.184,thick=.0017)
        cuff.band('piping',-.226,-.221)
        cuff.band('back',-.26,-.235)
        cuff.label('GC',-.2,.018,'back',pi,.033,.004)
        # Wrist bellows overlap the glove independently of sleeve direction.
        b.orb('leather',(0,0,-.254),(.038,.038,.033),18,8)
        for i in range(3):
            cuff.seam([(a,-.25+i*.005) for a in seq(0,tau,28)],'grip',.0018,.0019)
        gloves.append(b.finish('forearm' if k==1 else 'forearmLeft'))
    return (arm,*gloves)

def glove(Shape,R,k,style):
    # Wrist origin, local +Y is the palm and -Z points down the metacarpals.
    # The closed hand encloses a 42 mm tool handle at (0, .032, -.083).
    b=Shape()
    relaxed=style=='Open'
    wide=style=='Carry'
    palm=Shell(b,[(-.089,.032,.014,-.006),(-.081,.047,.021,-.006),
              (-.061,.05,.024,-.006),(-.042,.048,.026,-.003),
              (-.026,.041,.028),(-.007,.036,.03),(.012,.036,.031),(.021,.031,.028)],
              26,3,'leather')
    b.orb('leather',(0,0,.001),(.038,.034,.029),18,8)
    # A ribbed compression cuff keeps the wrist closed through pronation.
    for j in range(3):
        palm.band('grip',-.017+j*.006,-.013+j*.006,n=26,thick=.0018)
    palm.band('race',-.026,-.019,n=26,thick=.0025)
    for side in (-1,1):
        palm.seam([(pi+side*(.46+.33*t),-.074+t*.044) for t in seq(0,1,11)],'stitch',.0009,.0025)
    palm.band('back',-.068,-.031,pi-.686,pi+.686,n=22,thick=.003)
    palm.label('GC',-.048,.014,'piping',pi,.033,.005)
    palm.band('race',-.063,-.059,pi-.313,pi+.313,n=13,thick=.005)
    for j in range(4):
        # Differing phalanx lengths and curl. Individual protectors and
        # articulated ribbing stop at the creases, never span a finger joint.
        x=k*(j-1.5)*.0219
        length=(.957,1,.958,.823)[j]
        spread=k*(j-1.4)*(.011 if relaxed else .004 if wide else .001)
        root=Vector((x,-.007,-.068+.006*(j==3)))
        if relaxed:
            yz=[(-.008,-.085),(-.006,-.117),(.006,-.142),(.021,-.159)]
        elif wide:
            yz=[(-.007,-.087),(.002,-.118),(.021,-.139),(.041,-.141)]
        else:
            yz=[(-.003,-.088),(.012,-.11),(.043,-.114),(.064,-.096)]
        points=[root]
        for i,(y,z) in enumerate(yz):
            points.append(Vector((x+spread*(i+1)/4,y,-.066+(z+.066)*length)))
        curve(b,'soft',points,.0109,10)
        for i,p in enumerate(points[1:]):
            rad=.0113-.0004*i
            b.orb('soft',p,(rad,rad,rad),10,6)
        b.orb('carbon',(x,-.026,-.076+.005*(j==3)),(.0093,.006,.0141),12,7)
        for z in range(3):
            b.box('grip',(x,-.032,-.082+.005*z+.005*(j==3)),(.013,.0035,.0021),bevel=.00065)
        # Identify the index finger and add fireproof thread on the gussets.
        if j==0:
            curve(b,'race',[p+Vector((-.006*k,-.007,0)) for p in points[:3]],.0033)
        curve(b,'seam',[p+Vector((.0097*k,-.002,0)) for p in points],.0012,5)
        for p,q in zip(points[2:-1],points[3:]):
            v=(q-p).normalized()
            b.rod('grip',p+v*.003,p+v*.006,.01165,10)
    thumb=[(k*-.034,.004,-.026),(k*-.049,.021,-.041)]
    thumb+=([(k*-.06,.04,-.063),(k*-.059,.057,-.084)] if relaxed or wide else
             [(k*-.046,.05,-.055),(k*-.024,.063,-.072)])
    curve(b,'leather',thumb,.014,12)
    for p in thumb[1:]:
        b.orb('grip',p,(.014,.014,.014),12,8)
    b.orb('race',(k*-.055,.027,-.045),(.008,.015,.013),12,7)
    curve(b,'seam',[(k*x,y,z) for x,y,z in [(-.041,.011,-.019),(-.059,.024,-.038),(-.06,.035,-.054)]],.0013)
    obj=b.finish('glove'+style+('Left' if k<0 else ''))
    obj.hide_render=True
    obj.hide_set(True)
    return obj

def trousers(Shape,R):
    b=Shape()
    s=Shell(b,[(-.478,.041,.045),(-.453,.066,.075),(-.415,.074,.081),(-.377,.08,.086),(-.332,.079,.086),
       (-.305,.084,.093),(-.246,.085,.097),(-.191,.094,.1),(-.158,.095,.106),(-.078,.097,.116),
       (-.013,.093,.109),(.043,.079,.089),(.067,.041,.054)],32,4,'suit',folds(.7,[-.428,-.383,-.353,-.321,-.295,-.24,-.174,-.108,-.07]))
    for k in (-1,1):
        s.seam([(k*1.38,z) for z in seq(-.398,.007,38)],'seam',.002,.003)
        s.seam([(k*1.73,z) for z in seq(-.349,.008,36)],'race',.0036,.003)
        center=k*1.39
        s.band('soft',-.234,-.113,center-.633,center+.633,14,.009)
        s.band('back',-.155,-.109,center-.639,center+.639,14,.012)
        s.band('race',-.155,-.15,center-.62,center+.62,14,.014)
        s.band('seam',-.228,-.225,center-.61,center+.61,14,.012)
        b.orb('carbon',s.point(center,-.131,.013),(.005,.007,.007),8,6)
    # Moulded inset knee cups with compression ribs.
    b.orb('back',(0,.061,-.414),(.073,.05,.093),22,14)
    b.orb('rubber',(0,.079,-.422),(.065,.037,.078),20,12)
    for z in seq(-.048,.048,7):
        curve(b,'grip',[(x,.079+.037*sqrt(max(.02,1-(z/.078)**2-(x/.065)**2)),-.422+z) for x in seq(-.047,.047,14)],.0028)
    thigh=b.finish('thigh')
    b=Shape()
    s=Shell(b,[(-.407,.044,.052),(-.38,.054,.06),(-.35,.066,.069),(-.324,.071,.074),(-.288,.067,.067,-.007),
       (-.237,.072,.077,-.007),(-.164,.075,.084,-.014),(-.113,.081,.087,-.015),(-.087,.077,.081,-.007),
       (-.052,.071,.076),(-.014,.074,.081),(.024,.068,.071),(.062,.04,.043)],30,4,'suit',folds(1.7,[-.373,-.348,-.318,-.283,-.251,-.147,-.088,-.049,-.024]))
    for k in (-1,1):
        s.seam([(k*1.41,z) for z in seq(-.321,0,31)],'seam',.0021,.002)
        s.seam([(k*1.31,z) for z in seq(-.311,-.06,22)],'stitch',.0009,.002)
    s.band('race',-.347,-.327,thick=.006)
    s.band('piping',-.36,-.355,thick=.005)
    shin=b.finish('shin')
    b=Shape()
    # Leather racing shoes with raised toe guard, individual laces, tread blocks.
    b.loft('rubber',[(-.077,.062,.144,.064),(-.072,.066,.149,.063),(-.058,.068,.149,.064),(-.053,.066,.143,.062)],30)
    for y in seq(-.052,.179,11):
        b.box('back',(0,y,-.078),(.117*sqrt(1-((y-.06)/.152)**2),.016,.006),R(0,0,6),.001)
    b.loft('leather',[(-.062,.066,.148,.064),(-.045,.067,.147,.064),(-.017,.064,.136,.058),
          (.005,.061,.118,.043),(.022,.058,.094,.024),(.061,.055,.067,.002),(.09,.052,.061)],28)
    b.loft('race',[(-.06,.067,.149,.064),(-.054,.068,.15,.064)],32)
    b.loft('back',[(.052,.06,.073),(.076,.056,.073),(.084,.054,.071)],24)
    b.box('soft',(0,.066,.066),(.088,.022,.028),bevel=.004)
    b.box('race',(0,.078,.066),(.049,.003,.012))
    for k in (-1,1):
        for j in range(3):
            b.box('race',(k*.061,.038+.015*j,-.015),(.005,.009,.057),R(-32),.002)
        for i in range(5):
            y=.078+i*.019
            z=.041-i*.011
            b.rod('stitch',(k*-.033,y,z),(k*.033,y+.016,z-.006),.0024,7)
            b.orb('gunmetal',(k*-.032,y,z),(.004,.006,.003),8,4)
        curve(b,'back',[(k*.041,.075,.042),(k*.046,.129,.008),(k*.044,.177,-.022)],.0043)
    b.orb('rubber',(0,.163,-.037),(.048,.051,.021),20,9)
    return thigh,shin,b.finish('boot')
