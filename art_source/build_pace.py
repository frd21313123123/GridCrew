"""GridCrew radio car: original two-sided illuminated roof board.
Rebuild with blender -b --factory-startup --python-exit-code 1 -P art_source/build_pace.py
Coordinates in metres. +Y is the direction of travel, Z up at the roof.
"""
from pathlib import Path
import math
import json
import sys
import bpy
import bmesh
from mathutils import Matrix

SRC = Path(__file__).resolve().parent
OUT = SRC.parent / 'client/art/gridcrew'
sys.path.insert(0,str(SRC))
from gc_collada import export_shape
from portable import prepare_scene

bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.context.preferences.filepaths.save_version=0
manifest={}
mats={}
def colour(name,rgb,metal=.12,rough=.32,light=None):
    key='gcPace_'+name
    m=bpy.data.materials.new(key)
    m.diffuse_color=(*rgb,1)
    m.roughness=rough
    m.metallic=metal
    mats[name]=m
    stage={'baseColorFactor':list(rgb)+[1],'metallicFactor':metal,'roughnessFactor':rough}
    if light:
        stage.update(emissiveFactor=list(light)+[1])
    manifest[key]={'class':'Material','version':1.5,'name':key,'mapTo':key,'Stages':[stage,{},{},{}]}
colour('graphite',(.018,.023,.034),.42,.27)
colour('rubber',(.009,.011,.014),.02,.76)
colour('shell',(.117,.16,.194),.74,.23)
colour('lens',(.86,.194,.015),.16,.19)
colour('white',(.92,.97,1),.02,.48,(.13,.14,.15))
colour('gold',(.99,.48,.015),.07,.23)
colour('amber',(1,.46,.017),.04,.22,(11,3.8,.11))
colour('pass',(.016,.68,.165),.04,.22,(.08,7,1.56))
(OUT/'pace.materials.json').write_text(json.dumps(manifest,indent=2)+'\n',encoding='utf-8')

pieces=[]
def add(obj,key):
    bpy.context.collection.objects.link(obj)
    obj.data.materials.append(mats[key])
    pieces.append(obj)
def box(key,x,y,z,w,d,h,bevel=.004,angle=0):
    bm=bmesh.new()
    bmesh.ops.create_cube(bm,size=1)
    bmesh.ops.scale(bm,vec=(w,d,h),verts=list(bm.verts))
    if bevel:
        bmesh.ops.bevel(bm,geom=list(bm.edges),offset=min(bevel,w*.45,d*.45,h*.45),segments=3,affect='EDGES')
    if angle:
        bmesh.ops.rotate(bm,cent=(0,0,0),matrix=Matrix.Rotation(math.radians(angle),3,'Y'),verts=list(bm.verts))
    bmesh.ops.translate(bm,vec=(x,y,z),verts=list(bm.verts))
    bm.normal_update()
    mesh=bpy.data.meshes.new(key)
    bm.to_mesh(mesh)
    bm.free()
    add(bpy.data.objects.new(key,mesh),key)
def letters(side):
    curve=bpy.data.curves.new('GC letterforms',type='FONT')
    curve.body='SAFETY  CAR'
    curve.align_x='CENTER'
    curve.align_y='CENTER'
    curve.space_character=1.05
    curve.shear=.16
    curve.resolution_u=5
    curve.offset=.014
    temp=bpy.data.objects.new('Lettering',curve)
    bpy.context.collection.objects.link(temp)
    bpy.context.view_layer.update()
    mesh=bpy.data.meshes.new_from_object(temp.evaluated_get(bpy.context.evaluated_depsgraph_get()))
    bpy.data.objects.remove(temp,do_unlink=True)
    lo=[min(v.co[k] for v in mesh.vertices) for k in (0,1)]
    hi=[max(v.co[k] for v in mesh.vertices) for k in (0,1)]
    for v in mesh.vertices:
        x=(v.co[0]-lo[0])/(hi[0]-lo[0])-.5
        z=(v.co[1]-lo[1])/(hi[1]-lo[1])-.5
        v.co=(-side*x*.575,side*.098,.115+z*.073)
    mesh.update()
    add(bpy.data.objects.new('SAFETY CAR',mesh),'white')
def finish(name,hide=False):
    bpy.ops.object.select_all(action='DESELECT')
    for o in pieces:o.select_set(True)
    active=pieces[0]
    bpy.context.view_layer.objects.active=active
    bpy.ops.object.join()
    active.name=name
    active.data.name=name
    active.data.update()
    export_shape(active,OUT)
    active.hide_render=hide
    active.hide_set(hide)
    print(name,len(active.data.vertices),'vertices')
    pieces.clear()

for sign in (-1,1):
    box('rubber',.379*sign,0,-.013,.139,.174,.075,.016)
    box('shell',.379*sign,0,.026,.097,.126,.069,.015)
box('graphite',0,0,.056,1.125,.216,.037,.018)
box('shell',0,0,.071,1.117,.212,.01)
box('graphite',0,0,.115,1.087,.193,.094,.012)
box('graphite',0,0,.169,1.118,.211,.024,.012)
box('shell',0,0,.181,1.01,.167,.006)
for sign in (-1,1):
    box('lens',.455*sign,0,.115,.203,.203,.084,.013)
    box('shell',.35*sign,0,.115,.015,.201,.089,.006)
    for j in (-1,1):
        for k in range(3):
            box('gold',(.211+k*.044)*sign,.045*j,.185,.022,.066,.005,.001,0)
        box('gold',.321*sign,.097*j,.115,.012,.002,.078,0,15)
        for k in range(5):
            box('gold',(.38+k*.037)*sign,.103*j,.114,.028,.005,.048,.002)
    letters(sign)
finish('paceRoof')
# Two complementary half bars are shown independently. The green permission
# lamp is on the rear board and is not tied to either amber flash pattern.
for sign,name in [(-1,'paceLeft'),(1,'paceRight')]:
    for j in (-1,1):
        for k in range(5):
            box('amber',(.38+k*.037)*sign,.106*j,.114,.034,.005,.063,.002)
    box('amber',.557*sign,0,.114,.005,.153,.058,.002)
    box('amber',.457*sign,0,.18,.157,.128,.004,.002)
    finish(name,True)
for k in range(-2,3):
    box('pass',k*.06,-.107,.169,.054,.008,.018,.002)
finish('pacePass',True)
prepare_scene()
bpy.ops.wm.save_as_mainfile(filepath=str(SRC/'GridCrew_Safety.blend'),compress=True)
