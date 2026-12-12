"""Rebuild GridCrew's original meshes and press render in Blender 5.

blender -b --factory-startup --python-exit-code 1 -P art_source/build_crew.py -- --preview
Coordinates are metres, Z up, +Y faces the work. Origins are the joint pivots.
Racing suit seams cover the rigid joints. Runtime poses live in crew.lua.
"""
import bpy
import json
import sys
import xml.etree.ElementTree as ET
from math import sin, cos, pi, tau, radians
from pathlib import Path
from mathutils import Vector, Matrix, Euler
from collections import defaultdict

SRC = Path(__file__).resolve().parent
OUT = SRC.parent / 'client/art/gridcrew'
OUT.mkdir(exist_ok=True, parents=True)
bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene
P = {
    # sRGB preview colours, roughness, metallic. Team and stripe are instance tinted.
    'suit': ('374658', .76, .01), 'pad': ('263443', .73, 0),
    'race': ('F14726',.62,0),'soft': ('344052',.77,0),'back': ('101723',.57,0),
    'leather':('303745',.57,0),'seam':('68778B',.69,0),'stitch':('A8B5C5',.57,.04),'rubber':('303442',.77,0),
    'team': ('F14726', .25, .16), 'piping': ('ECE9DC', .42, .12),
    'carbon': ('181A22', .37, .25), 'grip': ('272935', .61, .02),
    'visor': ('386A8A', .095, .83), 'glass': ('66DEF2', .145, .64),
    'iridium': ('925426', .105, .79), 'polar': ('375452', .13, .78),
    'ceramic': ('D6DCE5',.255,.14), 'knit': ('475569',.84,0),
    'heatshield': ('9AA2AD',.49,.48),
    'alloy': ('A8B5C4', .23, .79), 'gunmetal': ('48556A', .315, .76),
    'gold': ('E2A34E', .21, .68), 'safety': ('FFBF14', .52, .03),
    'tire': ('202127', .715, .02), 'sidewall': ('2C2C31', .57, .02),
    'stripe': ('FA4142', .48, .06), 'hose': ('383F48', .55, .08),
}
def linear(s):
    return tuple(((int(s[i:i+2],16)/255+.055)/1.055)**2.4 for i in (0,2,4))+(1.,)

materials = {}
manifest = {}
for name,(colour,rough,metal) in P.items():
    ident = 'gcPit_'+name
    mat = bpy.data.materials.new(ident)
    mat.diffuse_color,mat.roughness,mat.metallic = linear(colour),rough,metal
    shader=mat.node_tree.nodes.get('Principled BSDF')
    shader.inputs['Base Color'].default_value=linear(colour)
    shader.inputs['Metallic'].default_value=metal
    shader.inputs['Roughness'].default_value=rough
    materials[name] = mat
    st = dict(baseColorFactor=[1]*4 if name in ('team','stripe','race') else list(linear(colour)),
              roughnessFactor=rough, metallicFactor=metal)
    if name in ('team','stripe','race'):
        st['instanceDiffuse'] = True
    manifest[ident] = {'name': ident,'mapTo': ident,'class':'Material',
                       'Stages':[st,{},{},{}],'version':1.5}
sys.path.insert(0,str(SRC))
import tailoring, surfaces
tailoring.fabric(OUT,materials,manifest)
surfaces.surfaces(OUT,materials,manifest)
for key in ('team','visor','polar','iridium','ceramic'):
    m=materials[key]
    bsdf=m.node_tree.nodes.get('Principled BSDF')
    gloss=.33 if key=='team' else .62
    rough=.14 if key=='team' else .065
    bsdf.inputs['Coat Weight'].default_value=gloss
    bsdf.inputs['Coat Roughness'].default_value=rough
    manifest[m.name]['Stages'][0].update(clearCoatFactor=gloss,clearCoatRoughnessFactor=rough)
(OUT/'main.materials.json').write_text(json.dumps(manifest,indent=2),encoding='utf8')

def export_shape(obj):
    """Write COLLADA 1.4.1 directly. Blender 5 has no bundled .dae exporter."""
    m = obj.data
    m.calc_loop_triangles()
    add = ET.SubElement
    root = ET.Element('COLLADA',xmlns='http://www.collada.org/2005/11/COLLADASchema',version='1.4.1')
    a = add(root,'asset')
    add(add(a,'contributor'),'authoring_tool').text = 'GridCrew / Blender'
    for tag in ('created','modified'): add(a,tag).text='2026-12-12T00:00:00Z'
    add(a,'unit',meter='1',name='meter')
    add(a,'up_axis').text='Z_UP'
    effects,mats=add(root,'library_effects'),add(root,'library_materials')
    name = 'gcPit_'+obj.name
    g = add(add(root,'library_geometries'),'geometry',id=name+'-mesh',name=name)
    mesh = add(g,'mesh')
    sc = add(add(root,'library_visual_scenes'),'visual_scene',id='Scene',name='Scene')
    node = add(sc,'node',id=name,name=name,type='NODE')
    add(node,'matrix',sid='transform').text='1 0 0 0 0 1 0 0 0 0 1 0 0 0 0 1'
    bind = add(add(add(node,'instance_geometry',url='#'+name+'-mesh'),'bind_material'),'technique_common')
    for mat in m.materials:
        key=mat.name
        fx=add(add(effects,'effect',id=key+'-fx'),'profile_COMMON')
        phong=add(add(fx,'technique',sid='common'),'phong')
        add(add(phong,'diffuse'),'color',sid='diffuse').text=' '.join(map(str,mat.diffuse_color))
        add(add(mats,'material',id=key+'-material',name=key),'instance_effect',url='#'+key+'-fx')
        add(bind,'instance_material',symbol=key+'-material',target='#'+key+'-material')
    def array(key, values, fields):
        id_=name+'-'+key
        src=add(mesh,'source',id=id_)
        add(src,'float_array',id=id_+'-array',count=str(len(values)*len(fields))).text=' '.join(
            ('%.6g'%v) for row in values for v in row)
        acc=add(add(src,'technique_common'),'accessor',source='#'+id_+'-array',count=str(len(values)),stride=str(len(fields)))
        for field in fields: add(acc,'param',name=field,type='float')
    normals={}
    coords={}
    polys=defaultdict(list)
    for tri in m.loop_triangles:
        for j,vi in enumerate(tri.vertices):
            normal=m.vertices[vi].normal if tri.use_smooth else tri.normal
            n=tuple(round(c,5) for c in normal)
            ni=normals.setdefault(n,len(normals))
            co=m.vertices[vi].co
            axis=max(range(3),key=lambda j:abs(tri.normal[j]))
            uv=(round(co[(axis+1)%3]*5,6),round(co[(axis+2)%3]*5,6))
            ti=coords.setdefault(uv,len(coords))
            polys[tri.material_index].extend((vi,ni,ti))
    array('positions',[v.co for v in m.vertices],'XYZ')
    array('normals',list(normals),'XYZ')
    array('uv',list(coords),'ST')
    add(add(mesh,'vertices',id=name+'-vertices'),'input',semantic='POSITION',source='#'+name+'-positions')
    for mi,indices in polys.items():
        tr=add(mesh,'triangles',material=m.materials[mi].name+'-material',count=str(len(indices)//9))
        for i,(sem,arr) in enumerate([('VERTEX','vertices'),('NORMAL','normals'),('TEXCOORD','uv')]):
            entry=add(tr,'input',semantic=sem,source='#'+name+'-'+arr,offset=str(i))
            if sem=='TEXCOORD': entry.set('set','0')
        add(tr,'p').text=' '.join(map(str,indices))
    add(add(root,'scene'),'instance_visual_scene',url='#Scene')
    ET.ElementTree(root).write(OUT/(obj.name+'.dae'),encoding='UTF-8',xml_declaration=True)

def R(x=0,y=0,z=0): return Euler(tuple(map(radians,(x,y,z)))).to_matrix()
I=R()
class Shape:
    def __init__(self):
        self.v,self.f,self.m,self.s=[],[],[],[]
    def add(self,vs,fs,material,smooth=True,origin=(0,0,0),rot=I):
        offset=len(self.v)
        self.v.extend(Vector(origin)+rot@Vector(v) for v in vs)
        self.f.extend(tuple(i+offset for i in f) for f in fs)
        self.m.extend([material]*len(fs))
        self.s.extend([smooth]*len(fs))
    def loft(self,mat,rings,n=16,origin=(0,0,0),rot=I,smooth=True,caps=True):
        # Bottom to top sections: z, radius x, radius y, optional centre y.
        vs=[(r[1]*cos(tau*i/n),r[2]*sin(tau*i/n)+(r[3] if len(r)>3 else 0),r[0]) for r in rings for i in range(n)]
        fs=[]
        for j in range(len(rings)-1):
            for i in range(n):
                a,b=j*n+i,j*n+(i+1)%n
                fs.append((a,b,b+n,a+n))
        if caps: fs.extend([tuple(reversed(range(n))),tuple(range(len(vs)-n,len(vs)))])
        self.add(vs,fs,mat,smooth,origin,rot)
    def orb(self,mat,pos,size,n=16,k=9,rot=I):
        layers=[]
        for i in range(k):
            t=(i/(k-1)-.5)*3.05
            layers.append((size[2]*sin(t),size[0]*cos(t),size[1]*cos(t)))
        self.loft(mat,layers,n,pos,rot)
    def rod(self,mat,a,b,r,n=10):
        a,b=Vector(a),Vector(b)
        axis=b-a
        self.loft(mat,[(0,r*.94,r*.94),(.025*axis.length,r,r),(.975*axis.length,r,r),(axis.length,r*.94,r*.94)],
                  n,a,axis.to_track_quat('Z','Y').to_matrix())
    def box(self,mat,pos,size,rot=I,bevel=.004):
        x,y,z=(s/2 for s in size)
        d=min(x*.7,y*.7,z*.7,bevel)
        vs=[]
        for k,r in [(-z,d*.55),(-z+d,0),(z-d,0),(z,d*.55)]:
            a,b=x-r,y-r
            vs.extend([(a-d,b,k),(-a+d,b,k),(-a,b-d,k),(-a,-b+d,k),
                       (-a+d,-b,k),(a-d,-b,k),(a,-b+d,k),(a,b-d,k)])
        fs=[(j+i,j+(i+1)%8,j+(i+1)%8+8,j+i+8) for j in (0,8,16) for i in range(8)]
        self.add(vs,fs+[tuple(reversed(range(8))),tuple(range(24,32))],mat,False,pos,rot)
    def ring(self,mat,pos,r,t,rot=I,n=28,k=6):
        vs=[]
        fs=[]
        for i in range(n):
            for j in range(k):
                a,b=tau*i/n,tau*j/k
                vs.append(((r+t*cos(b))*cos(a),(r+t*cos(b))*sin(a),t*sin(b)))
                p,q=i*k,(i+1)%n*k
                fs.append((p+j,q+j,q+(j+1)%k,p+(j+1)%k))
        self.add(vs,fs,mat,True,pos,rot)
    def finish(self,name):
        m=bpy.data.meshes.new(name)
        m.from_pydata(self.v,[],self.f)
        keys=list(dict.fromkeys(self.m))
        for key in keys: m.materials.append(materials[key])
        for i,p in enumerate(m.polygons):
            p.material_index,p.use_smooth=keys.index(self.m[i]),self.s[i]
        m.update()
        uvs=m.uv_layers.new(name='GC cloth')
        for face in m.polygons:
            axis=max(range(3),key=lambda i:abs(face.normal[i]))
            for i in face.loop_indices:
                p=m.vertices[m.loops[i].vertex_index].co
                uvs.data[i].uv=(p[(axis+1)%3]*5,p[(axis+2)%3]*5)
        obj=bpy.data.objects.new(name,m)
        scene.collection.objects.link(obj)
        export_shape(obj)
        return obj

body,vest=tailoring.torso(Shape,R)
vest.hide_set(True)
vest.hide_render=True
helmet=tailoring.head(Shape,R)
for name,lens,role in [('helmetAir','iridium','FUEL'),('helmetTech','polar','TECH')]:
    alternate=tailoring.head(Shape,R,name,lens,role)
    alternate.hide_render=True
    alternate.hide_set(True)
arm,forearm,forearmLeft=tailoring.sleeves(Shape,R)
gloves={(s,style):tailoring.glove(Shape,R,s,style)
        for s in (-1,1) for style in ('Grip','Open','Carry')}
thigh,shin,boot=tailoring.trousers(Shape,R)

# The two wheel faces must be open. Closing a loft here conceals the rim
# behind an opaque disc on the entire left side of the car.
def tyre_print(b,side,text,center,radius,h,w,ink):
    font=bpy.data.curves.new('Tyre stencil','FONT')
    font.body=text
    font.align_x='CENTER'
    font.align_y='CENTER'
    font.shear=.19
    font.resolution_u=3
    font.space_character=1.18
    obj=bpy.data.objects.new('Stencil',font)
    scene.collection.objects.link(obj)
    ev=obj.evaluated_get(bpy.context.evaluated_depsgraph_get())
    m=ev.to_mesh()
    v=[p.co for p in m.vertices]
    span=max(p.x for p in v)-min(p.x for p in v)
    size=max(p.y for p in v)-min(p.y for p in v)
    mid=(max(p.y for p in v)+min(p.y for p in v))*.5
    points=[]
    for p in v:
        angle=center+side*p.x*w/(span*radius)
        r=radius+(p.y-mid)*h/size
        points.append((side*.1446,sin(angle)*r,cos(angle)*r))
    m.calc_loop_triangles()
    b.add(points,[tuple(t.vertices) for t in m.loop_triangles],ink,False)
    ev.to_mesh_clear()
    bpy.data.objects.remove(obj,do_unlink=True)
    bpy.data.curves.remove(font)

b=Shape()
ax=R(0,90,0)
b.loft('tire',[(-.061,.227,.227),(-.116,.233,.233),(-.139,.249,.249),(-.143,.286,.286),(-.138,.317,.317),
               (-.124,.334,.334),(-.105,.34,.34),(.105,.34,.34),
               (.124,.334,.334),(.136,.316,.316),(.142,.278,.278),(.135,.249,.249),
               (.116,.233,.233),(.061,.227,.227)],72,rot=ax,caps=False)
b.loft('gunmetal',[(-.139,.232,.232),(-.13,.221,.221),(-.105,.218,.218),
       (.105,.218,.218),(.13,.221,.221),(.139,.232,.232)],60,rot=ax,caps=False)
for s in (-1,1):
    b.ring('sidewall',(s*.138,0,0),.312,.0029,ax,60)
    b.ring('stripe',(s*.143,0,0),.279,.0053,ax,64)
    b.ring('rubber',(s*.141,0,0),.262,.0018,ax,60)
    b.ring('carbon',(s*.131,0,0),.223,.005,ax,60)
    b.ring('alloy',(s*.138,0,0),.232,.0085,ax,48)
    b.rod('carbon',(s*.053,0,0),(s*.074,0,0),.189,48)
    b.ring('gunmetal',(s*.074,0,0),.169,.0075,ax,48)
    b.ring('alloy',(s*.075,0,0),.11,.0025,ax,48)
    tyre_print(b,s,'GRIDCREW',0,.298,.021,.363,'stripe')
    tyre_print(b,s,'M O T O R S P O R T',pi,.297,.015,.387,'piping')
    tyre_print(b,s,'GC  680 / 18',s*pi/2,.253,.010,.143,'stitch')
    b.rod('gold',(s*.123,.207,0),(s*.146,.207,0),.005,8)
    b.rod('back',(s*.146,.207,0),(s*.158,.207,0),.006,8)
    for i in range(10):
        x=i*36
        mat=R(x,0,0)
        mat2=R(x+18,0,0)
        b.rod('alloy',mat2@Vector((s*.128,.058,0)),mat2@Vector((s*.134,.058,0)),.005,6)
        p=mat@Vector((s*.106,.146,0))
        b.box('gunmetal',p,(.038,.169,.029),mat@R(7,0,s*7),.007)
        if i%5!=0:
            b.box('alloy',mat@Vector((s*.126,.146,0)),(.005,.153,.008),mat@R(7,0,s*7))
    for i in range(2):
        for j in range(5):
            mat=R(180*i-8+j*4,0,0)
            b.box('stripe',mat@Vector((s*.145,.298,0)),(.005,.014,.008),mat@R(-20,0,0))
    b.rod('gunmetal',(s*.065,0,0),(s*.132,0,0),.079,18)
    b.rod('gold',(s*.132,0,0),(s*.147,0,0),.043,6)
    b.rod('carbon',(s*.147,0,0),(s*.151,0,0),.026,12)
    b.ring('alloy',(s*.151,0,0),.027,.0018,ax,20)
wheel=b.finish('wheel')

# The same ten spokes, outer diameter and compound stripe when an entire
# field is in view. Three materials, no raised lettering, valve or fillets.
b=Shape()
b.loft('tire',[(-.143,.224,.224),(-.143,.312,.312),(-.115,.34,.34),
                 (.115,.34,.34),(.143,.312,.312),(.143,.224,.224)],28,rot=ax,caps=False)
b.loft('gunmetal',[(-.143,.229,.229),(-.117,.209,.209),(.117,.209,.209),(.143,.229,.229)],
       28,rot=ax,caps=False)
b.loft('gunmetal',[(-.149,.066,.066),(.149,.066,.066)],10,rot=ax)
for s in (-1,1):
    ring=[(s*.144,.270,.270),(s*.144,.289,.289)]
    b.loft('stripe',ring if s<0 else ring[::-1],28,rot=ax,caps=False,smooth=False)
    for i in range(10):
        spoke=[(s*x,y,z) for x in (.083,.119) for y,z in
               ((.052,-.021),(.218,-.007),(.218,.017),(.052,.009))]
        faces=[(3,2,1,0),(4,5,6,7),(0,1,5,4),(1,2,6,5),(2,3,7,6),(3,0,4,7)]
        b.add(spoke,faces if s>0 else [t[::-1] for t in faces],'gunmetal',False,rot=R(i*36,0,0))
road=b.finish('wheelRoad')
road.hide_render=True
road.hide_set(True)

# Impact wrench with the nose socket along +Y. Pivot at the operator's grip.
b=Shape()
b.box('grip',(0,-.013,.002),(.059,.069,.154),R(12),.014)
b.box('team',(0,-.009,.083),(.109,.192,.117),bevel=.024)
b.rod('pad',(0,-.119,.083),(0,-.08,.083),.051,14)
b.rod('gunmetal',(0,.07,.083),(0,.149,.083),.047,14)
b.rod('gold',(0,.149,.083),(0,.182,.083),.023)
b.rod('alloy',(0,.182,.083),(0,.218,.083),.035,12)
b.rod('carbon',(0,.218,.083),(0,.221,.083),.025,6)
b.rod('gold',(0,-.008,-.064),(0,.002,-.107),.014,8)
b.box('safety',(0,.024,.002),(.029,.023,.042))
for i in range(4): b.box('pad',(0,-.066+.014*i,.103),(.112,.007,.036),R(-15))
for sign in (-1,1):
    for z in (.055,.111):
        for y in (-.084,.057):
            b.rod('alloy',(sign*.051,y,z),(sign*.057,y,z),.005,6)
    b.box('back',(sign*.055,.027,.077),(.004,.069,.043))
    for j in range(3): b.box('piping',(sign*.058,.014+j*.013,.077),(.003,.007,.029),R(19))
for y in (.1,.118,.165,.211):
    b.ring('carbon',(0,y,.083),.048 if y<.15 else .033,.003,R(90),16)
for z in (-.049,-.036,-.023,-.01):
    b.ring('back',(0,-.008,z),.033,.002,n=16)
gun=b.finish('gun')
b=Shape()
b.rod('safety',(0,-.077,0),(0,.228,0),.017)
b.rod('grip',(0,-.09,0),(0,.062,0),.021)
b.rod('gunmetal',(0,.206,-.074),(0,.206,.068),.035,12)
b.rod('pad',(0,.206,.061),(0,.206,.097),.043,12)
b.rod('alloy',(0,.206,-.092),(0,.206,-.065),.04,12)
hammer=b.finish('hammer')

# Low-profile trolley jack. Separate lifting saddle is animated vertically.
b=Shape()
for s in (-1,1):
    b.box('team',(s*.114,-.244,.079),(.049,.662,.075),bevel=.008)
    b.rod('gunmetal',(s*.087,-.45,.088),(s*.087,-.052,.065),.025)
    for y in (-.487,.043):
        b.rod('pad',(s*.133,y,.051),(s*.17,y,.051),.051,12)
        b.rod('alloy',(s*.17,y,.051),(s*.173,y,.051),.025,10)
b.box('carbon',(0,-.483,.104),(.23,.193,.098))
b.box('gunmetal',(0,0,.065),(.217,.158,.068))
for k in (-1,1):
    b.rod('gunmetal',(k*.096,-.482,.119),(k*.096,-.463,.16),.024)
    b.rod('alloy',(k*.086,-.487,.133),(k*.121,-.487,.133),.016,10)
    b.rod('gunmetal',(k*.067,-.38,.093),(k*.067,-.078,.08),.025)
    for y in (-.487,.043):
        b.rod('carbon',(k*.17,y,.051),(k*.178,y,.051),.014,6)
        b.ring('rubber',(k*.15,y,.051),.047,.005,R(0,90),20)
b.rod('gold',(0,-.448,.121),(0,-.283,.09),.02)
jack=b.finish('jack')
b=Shape()
b.rod('carbon',(-.096,0,0),(.096,0,0),.027,16)
b.rod('alloy',(0,0,0),(0,0,.775),.021,16)
b.rod('back',(0,0,.09),(0,0,.68),.024,14)
for z in (.085,.69,.723):
    b.ring('race',(0,0,z),.024,.004,n=18)
b.rod('gunmetal',(-.236,0,.775),(.236,0,.775),.018,16)
for k in (-1,1):
    b.rod('rubber',(k*.062,0,.775),(k*.237,0,.775),.026,18)
    for x in (.064,.219): b.ring('team',(k*x,0,.775),.026,.004,R(0,90),16)
lever=b.finish('lever')
b=Shape()
b.rod('alloy',(0,0,-.072),(0,0,.046),.042,14)
b.rod('pad',(0,0,.043),(0,0,.074),.083,16)
saddle=b.finish('saddle')

# GT pneumatic system. The rod retracts into a separate chassis-mounted
# cylinder so its foot never stretches when the car goes up on the jacks.
b=Shape()
b.rod('pad',(0,0,.001),(0,0,.019),.073,18)
b.rod('gunmetal',(0,0,.018),(0,0,.03),.065,18)
b.rod('alloy',(0,0,.029),(0,0,.272),.027,16)
b.rod('gold',(0,0,.031),(0,0,.049),.038,16)
airfoot=b.finish('airfoot')
b=Shape()
b.rod('gunmetal',(0,0,0),(0,0,.191),.048,16)
b.rod('team',(0,0,.027),(0,0,.156),.051,16)
for z in (.012,.167):
    b.ring('alloy',(0,0,z),.048,.006,n=18)
b.rod('gold',(0,0,.19),(0,0,.214),.022,8)
airjack=b.finish('airjack')
b=Shape()
b.rod('grip',(0,-.116,0),(0,.055,0),.032,12)
b.rod('alloy',(0,-.164,0),(0,-.111,0),.021,12)
b.rod('team',(0,.048,0),(0,.121,0),.039,12)
b.rod('gold',(0,.114,0),(0,.171,0),.022,8)
b.rod('gunmetal',(0,.169,0),(0,.193,0),.026,12)
b.rod('safety',(0,.056,-.016),(0,-.082,-.064),.011,10)
for j in range(5): b.ring('gunmetal',(0,-.088+j*.019,0),.031,.003,R(90),16)
airplug=b.finish('airplug')
b=Shape()
b.loft('team',[(0,.11,.11),(.035,.128,.128),(.673,.128,.128),(.737,.112,.112),
               (.787,.066,.066),(.797,.035,.035)],18)
for z in (.041,.619):
    b.ring('carbon',(0,0,z),.127,.012,n=18)
b.rod('gold',(0,0,.79),(0,0,.882),.028,10)
b.rod('alloy',(0,0,.833),(0,.09,.833),.018,10)
b.rod('pad',(0,-.039,.851),(0,.019,.851),.059,16)
b.rod('piping',(0,.019,.851),(0,.027,.851),.046,16)
b.rod('carbon',(0,.028,.851),(.025,.028,.869),.004,8)
b.rod('safety',(0,0,.88),(0,0,.909),.055,12)
b.box('piping',(0,.126,.42),(.136,.008,.229))
for i in range(3): b.box('gunmetal',((i-1)*.032,.134,.419),(.016,.009,.087),R(0,-25,0))
airtank=b.finish('airtank')

b=Shape()
b.rod('gunmetal',(0,-.117,0),(0,.064,0),.055,16)
b.rod('safety',(0,.064,0),(0,.096,0),.058,16)
b.rod('alloy',(0,.096,0),(0,.195,0),.034,16)
b.rod('grip',(0,-.037,-.136),(0,.019,.008),.023,12)
b.rod('pad',(0,-.118,0),(0,-.181,0),.04)
for s in (-1,1):
    for z in (-.069,.069):
        b.rod('team',(s*.034,0,z*.43),(s*.135,0,z),.015)
        b.rod('alloy',(s*.135,0,z*.89),(s*.135,0,z*1.12),.022,12)
        b.rod('gunmetal',(s*.135,0,z*1.12),(s*.135,0,z*1.16),.011,6)
    b.rod('grip',(s*.135,0,.066),(s*.135,0,-.066),.021,16)
    for i in range(-4,5): b.ring('back',(s*.135,0,.012*i),.021,.0017,n=14,k=4)
for j in range(10):
    a=tau*j/10
    b.rod('gunmetal',(.048*sin(a),.089,.048*cos(a)),(.048*sin(a),.098,.048*cos(a)),.0045,6)
for y in (-.136,-.153,-.17,.102,.127,.184):
    b.ring('alloy',(0,y,0),.04 if y<0 else .035,.004,R(90),20)
nozzle=b.finish('nozzle')
b=Shape()
b.loft('team',[(-.27,.14,.136),(-.25,.158,.151),(.204,.158,.151),(.242,.13,.126),(.25,.055,.06)],20)
for z in (-.21,.17): b.ring('alloy',(0,0,z),.154,.009)
for y in (-.082,.071):
    b.rod('grip',(-.08,y,.224),(-.08,y,.312),.015)
    b.rod('grip',(-.08,y,.312),(.08,y,.312),.015)
    b.rod('grip',(.08,y,.312),(.08,y,.224),.015)
b.rod('pad',(0,.122,.18),(0,.229,.234),.043)
b.rod('gold',(0,.229,.234),(0,.3,.253),.037)
b.box('piping',(0,-.151,0),(.137,.01,.129))
b.box('safety',(0,-.161,0),(.087,.01,.087),R(0,45,0))
for j in range(3): b.box('back',((j-1)*.015,-.168,0),(.009,.004,.033),R(0,-22,0))
for k in (-1,1):
    for z in (.17,-.21): b.box('alloy',(k*.157,0,z),(.01,.048,.03))
    b.box('race',(k*.157,0,.01),(.009,.05,.38))
b.rod('grip',(.155,-.056,-.079),(.155,-.056,.079),.019,16)
for s in (-1,1):
    b.rod('alloy',(.155,-.056,s*.079),(.132,-.04,.102*s),.016,12)
b.ring('rubber',(0,.211,.222),.043,.005,R(116),18)
can=b.finish('can')
b=Shape()
b.box('gunmetal',(0,0,.068),(.59,.53,.136),bevel=.02)
b.rod('team',(0,0,.11),(0,0,1.93),.065,16)
b.rod('gunmetal',(0,0,1.9),(0,.81,1.9),.056)
b.rod('alloy',(0,0,1.4),(0,.519,1.9),.029)
b.box('pad',(0,0,1.014),(.32,.23,.47),bevel=.025)
b.box('glass',(0,.122,1.081),(.21,.024,.162))
for x in (-.076,0,.076): b.rod('safety',(x,.11,.909),(x,.135,.909),.019)
for i in range(6):
    for j in range(4):
        if j==2 and i%3==1: continue
        b.box('piping',(-.075+.031*i,.136,1.116-.02*j),(.017,.004,.006))
for k in (-1,1):
    b.rod('alloy',(k*.056,0,.079),(k*.056,0,1.884),.013,10)
    b.box('gunmetal',(k*.163,-.028,1.063),(.028,.126,.25))
    for z in (.212,.45,.72,1.383,1.635):
        b.ring('gunmetal',(0,0,z),.067,.006,n=18)
    for j in (-1,1): b.rod('alloy',(k*.24,j*.196,.13),(k*.24,j*.196,.157),.024,6)
for y in (.22,.457,.65,.76):
    b.ring('carbon',(0,y,1.9),.056,.009,R(90),20)
b.rod('gold',(0,.81,1.79),(0,.81,1.925),.046,16)
b.rod('rubber',(0,.81,1.733),(0,.81,1.791),.038,16)
stand=b.finish('stand')
b=Shape()
b.rod('hose',(0,0,0),(0,0,1),.027,14)
for z in (.22,.5,.78):
    b.loft('rubber',[(z-.017,.027,.027),(z,.029,.029),(z+.017,.027,.027)],12)
line=b.finish('line')

b=Shape()
b.box('carbon',(0,0,0),(1.58,.27,.036),R(-8),.014)
b.box('team',(0,-.113,.072),(1.55,.105,.023),R(-20),.009)
for s in (-1,1):
    b.box('carbon',(s*.788,-.009,.016),(.019,.341,.212),R(-9),.007)
    b.box('team',(s*.799,-.025,.069),(.008,.296,.065),R(-9))
    b.box('gunmetal',(s*.324,.013,-.118),(.023,.096,.244),R(17))
    b.box('pad',(s*.324,.041,-.23),(.07,.162,.026))
wing=b.finish('wing')

# Two-sided release paddle. Its inset is tinted red or green by the crew chief.
b=Shape()
b.rod('grip',(0,0,-.116),(0,0,.097),.021,12)
b.rod('alloy',(0,0,.09),(0,0,.297),.016,12)
b.rod('carbon',(0,-.026,.349),(0,.026,.349),.155,24)
for s in (-1,1):
    b.rod('piping',(0,s*.025,.349),(0,s*.032,.349),.139,24)
    b.rod('team',(0,s*.032,.349),(0,s*.037,.349),.122,24)
paddle=b.finish('paddle')

# A single draw object for spectators at distance, with two distinct poses.
def make_lod(name,kneel):
    shape=Shape()
    z=.47 if kneel else .94
    shape.loft('suit',[(z-.07,.154,.118),(z+.31,.183,.126),(z+.51,.199,.119)],8)
    shape.loft('team',[(z+.33,.191,.129),(z+.48,.213,.13),(z+.54,.11,.09)],8)
    shape.orb('team',(0,.04,z+.674),(.137,.17,.15),10,7)
    # Two draw materials for the entire distant silhouette. With 12 F1
    # teams even a small separate trim material is repeated 264 times.
    shape.orb('suit',(0,.136,z+.675),(.138,.09,.071),10,5)
    shape.loft('suit',[(z+.06,.167,.132),(z+.105,.17,.134)],10)
    shape.loft('suit',[(z+.386,.2,.137),(z+.4,.2,.137)],10)
    shape.box('team',(0,-.126,z+.295),(.239,.012,.042))
    for s in (-1,1):
        knee=(s*.15,.36 if kneel else .055,z-.343 if kneel else .41)
        foot=(s*.18,(-.072 if s<0 else .44) if kneel else s*.12,.083)
        shape.rod('suit',(s*.094,0,z),knee,.099,8)
        shape.rod('suit',knee,foot,.076,8)
        shape.orb('suit',foot,(.08,.14,.084),8,5)
        elbow=(s*.248,.097,z+.198)
        shape.rod('suit',(s*.169,0,z+.435),elbow,.077,8)
        shape.rod('suit',elbow,(s*.143,.341,z+.075),.056,8)
        shape.orb('suit',(s*.151,.35,z+.075),(.053,.081,.052),7,5)
        shape.orb('team',(s*.181,.012,z+.43),(.085,.091,.085),8,5)
        shape.orb('suit',knee,(.083,.095,.089),7,5)
    obj=shape.finish(name)
    obj.hide_render=True
    obj.hide_set(True)
    return obj
make_lod('far',False)
make_lod('far_low',True)

# Arrange linked pivot meshes in an editable studio scene.
def place(o,xyz,rot=I,copy=False):
    if copy:
        o=o.copy()
        scene.collection.objects.link(o)
    o.location=xyz
    o.rotation_euler=rot.to_euler()
    return o
place(body,(0,0,.943))
place(vest,(0,0,.943))
place(helmet,(0,.032,1.61),R(-7))
for s in (-1,1):
    place(thigh,(s*.092,0,.943),R(s*8,s*4,0),s>0)
    place(shin,(s*.124,s*.06,.51),R(s*7,s*3,0),s>0)
    place(boot,(s*.145,s*.114,.081),R(0,0,-s*10),s>0)
    place(arm,(s*.197,0,1.388),R(2,-s*10,0),s>0)
    e=Vector((s*.251,.012,1.078))
    rot=R(26 if s<0 else 76,s*3,s*12)
    place(forearm if s>0 else forearmLeft,e,rot)
    glove=gloves[(s,'Grip' if s>0 else 'Open')]
    glove.hide_set(False)
    glove.hide_render=False
    wrist=e+rot@Vector((0,0,-.258))
    orientation=rot@R(0,0,s*78)
    place(glove,wrist,orientation)
    if s>0: tool=wrist+orientation@Vector((0,.032,-.083))
place(gun,tool,R(4,2,14))
place(wheel,(.71,.11,.34),R(0,0,52))
place(jack,(-.52,.47,0),R(0,0,-45))
place(lever,Vector((-.52,.47,0))+R(0,0,-45)@Vector((0,-.48,.126)),R(25,0,-45))
place(saddle,(-.52,.47,.104))
place(stand,(-1.48,-.74,0))
place(nozzle,(-1.46,-.57,.711),R(-79))
place(can,(1.31,-.42,.27))
place(wing,(.16,-.77,.244))
place(hammer,(.41,.655,.047),R(0,90,75))
place(paddle,(-1.32,-.681,1.108),R(0,19,-15))
place(airfoot,(-.87,.33,0))
place(airjack,(-.87,.33,.174))
place(airplug,(-.044,.57,.046),R(0,-90,59))
place(airtank,(1.035,-.304,0),R(0,0,-12))
line.hide_render=True
line.hide_set(True)

scene.world=bpy.data.worlds.new('Studio')
scene.world.color=(.12,.148,.19)
bpy.ops.mesh.primitive_plane_add(size=200,location=(0,0,-.002))
floor=bpy.context.object
floor.name='Studio floor'
floor.data.materials.append(materials['pad'])
def point_at(o,target):
    o.rotation_euler=(Vector(target)-o.location).to_track_quat('-Z','Y').to_euler()
for pos,energy,size,color in [((3,4,4),460,3,(1,.9,.83)),((-3,2,3),320,2,(.64,.77,1)),
                             ((1,-3,3),850,2,(.7,.91,1))]:
    bpy.ops.object.light_add(type='AREA',location=pos)
    o=bpy.context.object
    o.data.energy,o.data.size,o.data.color=energy,size,color
    point_at(o,(0,0,.8))
bpy.ops.object.camera_add(location=(2.51,5.25,2.38))
scene.camera=bpy.context.object
scene.camera.data.lens=61
point_at(scene.camera,(0,0,.85))
scene.render.resolution_x=1440
scene.render.resolution_y=1000
scene.render.resolution_percentage=100
scene.render.engine='CYCLES'
scene.cycles.samples=20
scene.cycles.use_denoising=True
scene.render.image_settings.file_format='PNG'
scene.render.filepath='//crew_preview.png'
import portable
portable.prepare_scene()
bpy.context.preferences.filepaths.save_version=0
bpy.ops.wm.save_as_mainfile(filepath=str(SRC/'GridCrew.blend'),compress=True)
if '--preview' in sys.argv:
    bpy.ops.render.render(write_still=True)
