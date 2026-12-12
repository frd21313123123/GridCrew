"""Bake and verify GridCrew's editable pit-stop study in Blender 5.

blender -b --factory-startup --python-exit-code 1 -P art_source/build_animation.py
Reads GridCrew.blend. Writes only GridCrew_Animation.blend beside it.
The source animation is self-contained and does not run any code at playback.
"""
import bpy
from math import cos, sin, pi
from mathutils import Vector, Matrix, Quaternion
from pathlib import Path

SRC = Path(__file__).resolve().parent
OUT = SRC / 'GridCrew_Animation.blend'
bpy.ops.wm.open_mainfile(filepath=str(SRC / 'GridCrew.blend'))
scene = bpy.context.scene
V = lambda x, y, z: Vector((x, y, z))
X, Y, Z = V(1, 0, 0), V(0, 1, 0), V(0, 0, 1)
FPS = 24
scene.render.fps = FPS
scene.frame_start, scene.frame_end = 1, 193
scene.render.resolution_x, scene.render.resolution_y = 1600, 900
scene.render.filepath = '//wheel_change_'
scene.name = 'GridCrew | Смена колеса'
scene.camera.data.lens = 53
scene.world.color = (.135, .166, .21)
scene.timeline_markers.clear()
for t, name in [(0, 'Выход бригады'), (1.05, 'На колено'), (1.5, 'Подъём'),
                (1.87, 'Открутить'), (2.43, 'Снять колесо'), (3.4, 'Передать'),
                (4.11, 'Новое колесо'), (4.89, 'Посадить на ступицу'),
                (5.22, 'Затянуть'), (5.91, 'Опустить'), (6.48, 'Отойти'),
                (7.17, 'Выпуск')]:
    scene.timeline_markers.new(name, frame=1+round(t*FPS))

# Retain the original lights and studio, and link only the parts used here.
for obj in list(scene.objects):
    if obj.type == 'MESH' and obj.name != 'Studio floor':
        bpy.data.objects.remove(obj, do_unlink=True)

def collection(name):
    c = bpy.data.collections.new(name)
    scene.collection.children.link(c)
    return c

props = collection('03 | Инструменты и колёса')
rig = collection('04 | Учебный стенд')
animated = []

def part(parent, name, data):
    obj = bpy.data.objects.new(name, bpy.data.meshes[data])
    parent.objects.link(obj)
    obj.rotation_mode = 'QUATERNION'
    animated.append(obj)
    return obj

def mechanic(name):
    group = collection(name)
    out = {}
    for key in ('body', 'helmet', 'thigh', 'shin', 'boot', 'arm', 'forearm','glove'):
        for side in (('',) if key in ('body', 'helmet') else ('.L', '.R')):
            mesh=('gloveGrip' if name.startswith('01') else 'gloveCarry') if key=='glove' else key
            if side=='.L' and key in ('forearm','glove'): mesh+='Left'
            out[key+side] = part(group, name[:2]+' '+key+side, mesh)
    return out

gunner = mechanic('01 | Гайковёрт')
carrier = mechanic('02 | Смена колеса')
used = part(props, '01 | Снятое колесо', 'wheel')
fresh = part(props, '02 | Новое колесо', 'wheel')
wrench = part(props, '03 | Гайковёрт', 'gun')
used.data = used.data.copy()
rubber = bpy.data.materials['gcPit_stripe'].copy()
rubber.name = 'gcPit_previous_compound'
rubber.diffuse_color = (.63, .67, .73, 1)
rubber.node_tree.nodes.get('Principled BSDF').inputs['Base Color'].default_value = rubber.diffuse_color
used.data.materials[used.data.materials.find('gcPit_stripe')] = rubber

def fixture(name, xyz, size, material, round_part=False, parent=None):
    if round_part:
        bpy.ops.mesh.primitive_cylinder_add(vertices=48, radius=size[0], depth=size[1],
                                           rotation=(0, pi/2, 0), location=xyz)
    else:
        bpy.ops.mesh.primitive_cube_add(size=1, location=xyz)
    obj = bpy.context.object
    obj.name = name
    if not round_part:
        obj.dimensions = size
        bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    for c in list(obj.users_collection):
        c.objects.unlink(obj)
    rig.objects.link(obj)
    obj.data.materials.append(bpy.data.materials['gcPit_'+material])
    bevel = obj.modifiers.new('Edges', 'BEVEL')
    bevel.width, bevel.segments = .004, 2
    obj.parent = parent
    return obj

hub = bpy.data.objects.new('Стенд | Подъём ступицы', None)
hub.empty_display_size = .076
hub.rotation_mode = 'QUATERNION'
rig.objects.link(hub)
animated.append(hub)
fixture('Опора', (-.427, 0, .036), (.535, .932, .073), 'carbon')
fixture('Направляющая', (-.464, 0, .159), (.234, .301, .236), 'gunmetal')
fixture('Цилиндр', (-.464, 0, -.089), (.181, .231, .366), 'team', parent=hub)
fixture('Вал', (-.283, 0, 0), (.079, .331), 'alloy', True, hub)
fixture('Тормозной диск', (-.171, 0, 0), (.209, .044), 'gunmetal', True, hub)
fixture('Фланец', (-.107, 0, 0), (.088, .09), 'alloy', True, hub)
fixture('Шпиндель', (-.012, 0, 0), (.037, .129), 'gold', True, hub)
fixture('Суппорт', (-.182, -.17, .044), (.088, .098, .165), 'team', parent=hub)
for i in range(8):
    phi = i*pi/4
    fixture('Крепление диска', (-.054, .068*cos(phi), .068*sin(phi)), (.009, .025), 'carbon', True, hub)
for y in (-.98, 1.95):
    fixture('Разметка', (.949, y, -.001), (6.1, .044, .003), 'safety')
fixture('Метка остановки', (-.729, .485, -.001), (.076, 2.92, .003), 'piping')

def mix(a, b, x):
    return a+(b-a)*x

def ease(t, a, b):
    x = max(0, min(1, (t-a)/(b-a)))
    return x*x*(3-2*x)

def basis(f, u=Z):
    r = f.cross(u).normalized()
    u = u.normalized()
    return Matrix((r, u.cross(r), u)).transposed().to_quaternion()

def aim(f):
    return basis(f, f.cross(Z).cross(f))

def place(obj, p, q=None):
    obj.location = p
    if q is not None:
        if q.dot(obj.rotation_quaternion) < 0:
            q = -q
        obj.rotation_quaternion = q
        obj.keyframe_insert(data_path='rotation_quaternion', frame=frame)
    obj.keyframe_insert(data_path='location', frame=frame)

def joint(a, b, pole, first, second):
    direction = (b-a).normalized()
    dist = max(abs(first-second)+.0001, min((b-a).length, first+second-.0001))
    x = (first**2-second**2+dist**2)/(2*dist)
    tangent = (pole-direction*pole.dot(direction)).normalized()
    return a+direction*x+tangent*max(0, first**2-x*x)**.5

# Mirror the locomotion model used in GE. Bake feet, support intervals,
# upper body counter-rotation and the actual gun pivot, no playback scripts.
strides = {}
def person(parts, feet, forward, low, run, seed, grips, focus):
    f = V(forward.x, forward.y, 0).normalized()
    r = f.cross(Z)
    previous = strides.get(id(parts))
    old, phase, last, planted = previous or (feet, seed, 0, {})
    travel = feet-old
    speed = last + (travel.length*FPS-last)*(1-.493)
    step_length = .976+.402*min(3.92,speed)
    phase += 2*pi*min(2.42,speed/step_length)/FPS
    walk = ease(speed,.035,1.13)
    fast = ease(speed,1.35,3.54)
    travel = travel.normalized() if travel.length > .00001 else f
    sway = sin(phase+.54)
    height = .931-.466*low-(.046+.023*fast)*walk+(.013+.014*fast)*cos(phase*2-.5)*walk
    pulse = sin(2.7*t+seed)
    pelvis = feet+Z*(height+.0035*pulse)+r*(sway*(.03-.014*fast)*walk+.008*pulse*(1-walk)*(1-low))
    lean = .049+(.094*walk+.126*run)*travel.dot(f)+.48*low+.011*pulse
    twist = sin(phase-.42)*(.107+.064*fast)*walk*(1-low)
    chest = f*cos(twist)+r*sin(twist)
    up = Z*cos(lean)+chest*sin(lean)
    body_fwd = chest*cos(lean)-Z*sin(lean)
    place(parts['body'], pelvis, basis(body_fwd, up))
    head = pelvis+up*.667+body_fwd*.028
    place(parts['helmet'], head, aim(f*.48+(focus-head).normalized()*.54-Z*.086))
    for i, side in [(-1, '.L'), (1, '.R')]:
        cycle = (phase/(2*pi)+(.5 if i<0 else 0))%1
        support = .59-.287*fast
        air = max(0,(cycle-support)/(1-support))
        stance = min(1,cycle/support)
        swing = (1-2*stance if cycle<support else -cos(pi*air))*walk
        lift = sin(pi*air)**2*walk
        hip = pelvis+r*(i*.092)
        stride = i*(.071*(1-walk)+low*(.109 if i < 0 else .253))
        angle = lift*(.29+.48*fast)*(1.32-air)+(.61*low if i<0 else 0)
        sole = feet+r*(i*(.145-.036*walk+.056*low))+f*stride+travel*(.5*support*step_length*swing)
        if cycle<support and speed>.21:
            if i in planted:
                slip = (planted[i]-sole).length
                sole = mix(planted[i],sole,max(ease(slip,.09,.33),ease(stance,.8,1)))
            planted[i] = sole
        else:
            planted.pop(i,None)
        toe = f*cos(angle)+r*(i*.124)-Z*sin(angle)
        ankle = sole+Z*(max(.081*cos(angle)+.188*sin(angle),.072*cos(angle)+.212*sin(angle))+(.067+.089*fast)*lift)
        bend = f+r*(i*low*.54)
        if i < 0:
            bend = mix(bend, f*.69-Z, low)
        knee = joint(hip, ankle, bend, .437, .425)
        place(parts['thigh'+side], hip, basis(f, hip-knee))
        place(parts['shin'+side], knee, basis(f, knee-ankle))
        place(parts['boot'+side], ankle, aim(toe))
        shoulder = pelvis+up*.45+r*(i*.198)
        target = grips[(i+1)//2]
        rest = shoulder+r*(i*.058)+f*(.084-swing*.346)-Z*(.617-run*.155)
        grip = rest if target is None else mix(rest, target[0], target[1])
        if (grip-shoulder).length > .655:
            grip = shoulder+(grip-shoulder).normalized()*.655
        pole=r*(i*.39)-f*.67-Z*.51
        length=(.032**2+.083**2)**.5
        elbow=joint(shoulder,grip,pole,.32,.258+length)
        palm=r*(-i)
        toward=(elbow-grip).normalized()
        across=palm-toward*toward.dot(palm)
        if across.length<.05: across=Z.cross(toward)
        across.normalize()
        rot=basis(across*.083-toward*.032,toward*.083+across*.032)
        wrist=grip+toward*length
        place(parts['arm'+side], shoulder, basis(f, shoulder-elbow))
        place(parts['forearm'+side], elbow, basis(f, elbow-wrist))
        place(parts['glove'+side], wrist,rot)
    strides[id(parts)] = (feet, phase, speed, planted)
    return grip

cam = scene.camera
cam.rotation_mode = 'QUATERNION'
animated.append(cam)
for frame in range(1, 194):
    t = (frame-1)/FPS
    e = lambda a, b: ease(t, a, b)
    lift = e(1.34, 1.76)-e(5.83, 6.24)
    center = Z*(.342+.105*lift)
    place(hub, center)
    pull, clear = e(2.42, 2.91), e(2.83, 3.64)
    old_pos = mix(center+X*(.371*pull), V(.932, .991, .34), clear)+Z*(.156*sin(pi*clear))
    bring, push = e(3.77, 4.46), e(4.44, 4.91)
    new_pos = mix(V(.306, .994, .34), center+X*.382, bring)-X*(.382*push)+Z*(.139*sin(pi*bring))
    place(used, old_pos, Quaternion(X, .49*pull+.367*clear))
    place(fresh, new_pos, Quaternion(X, -.537*(1-bring)))
    # First worker approaches, kneels, backs off for the tyre and signals release.
    approach, leave = e(.04, 1.27), e(6.23, 7.59)
    run = sin(pi*approach)+sin(pi*leave)
    low = e(.95, 1.63)-e(5.91, 6.66)
    retreat = e(2.19, 2.64)-e(4.64, 5.065)
    feet = V(2.89-2.067*approach+.739*leave, -.365-.296*retreat-.079*leave, 0)
    contact = e(1.47, 1.8)-e(2.14, 2.408)+e(4.821, 5.163)-e(5.672, 6.053)
    orientation = Quaternion(-X,.062*contact*sin(106*t)) @ aim(V(-1, .22*(1-contact), -.223*(1-contact)))
    engaged = center+X*.151-orientation@V(0,.221,.083)
    grip = mix(feet+V(-.296, .12, 1.007-.499*low), engaged, contact)
    release = e(6.76, 7.21)-e(7.68, 8.19)
    fore = V(-1, .43*low, 0)
    signal = feet+V(-.22, -.31-.213*e(7.19, 7.57), 1.927-.428*e(7.19, 7.57))
    hand = person(gunner, feet, fore, low, run, .59,
           [(mix(grip+V(-.074, -.077, .063), signal, release), max(contact, release)), (grip, 1)], center)
    place(wrench, hand, orientation)
    # The second worker grips the tyre by its sidewall, carries it clear,
    # changes grip, and aligns the fresh tyre with the spindle.
    arrive, back = e(.066, 1.51), e(5.51, 7.36)
    gait = sin(pi*arrive)+sin(pi*back)
    bend = e(1.123, 1.974)-e(5.226, 6.148)
    switch = e(3.55, 3.939)
    work = mix(old_pos, new_pos, switch)
    foot2 = V(2.59-1.947*arrive+.427*clear-.427*bring+1.23*back,
              .556+.863*clear-.863*bring+.286*back, 0)
    focus = mix(-X, (work-foot2).normalized(), bend)
    hold = e(1.72, 2.34)-e(3.467, 3.65)+e(3.716, 3.96)-e(4.971, 5.408)
    person(carrier, foot2, focus, bend, gait, 2.71,
           [(work+V(.135, .127, .158), hold), (work+V(.1, .24, -.064), hold)], work)
    # Follow the hands at the changeover, with a wider entry and exit.
    close = e(.37, 2.09)-e(5.91, 7.496)
    cp = mix(V(3.34, -5.14, 2.46), V(1.42+.37*(t/8), -3.27, 1.488), close)
    interest = mix(V(1.18, .279, .924), V(.46, .22, .624), close)
    place(cam, cp, (interest-cp).to_track_quat('-Z', 'Y'))

scene.frame_set(51)
for area in bpy.context.screen.areas:
    if area.type == 'VIEW_3D':
        space = area.spaces.active
        space.overlay.show_overlays = False
        space.shading.color_type = 'MATERIAL'
        space.region_3d.view_perspective = 'CAMERA'
        space.region_3d.view_camera_zoom = 8
bpy.ops.object.select_all(action='DESELECT')
gunner['body'].select_set(True)
bpy.context.view_layer.objects.active = gunner['body']
names = [ob.name for ob in animated]
old_name, new_name, gun_name = used.name, fresh.name, wrench.name
glove_name, hub_name = gunner['glove.R'].name, hub.name
import sys
sys.path.insert(0, str(SRC))
import portable
portable.prepare_scene()
bpy.context.preferences.filepaths.save_version = 0
bpy.ops.wm.save_as_mainfile(filepath=str(OUT), compress=True)

# Verify the saved file itself, including baked channels and wheel contacts.
bpy.ops.wm.open_mainfile(filepath=str(OUT))
scene = bpy.context.scene
curves = keys = 0
for name in names:
    action = scene.objects[name].animation_data.action
    for layer in action.layers:
        for strip in layer.strips:
            for bag in strip.channelbags:
                for fc in bag.fcurves:
                    assert len(fc.keyframe_points) == scene.frame_end, (name, fc.data_path)
                    curves += 1
                    keys += len(fc.keyframe_points)
assert curves >= len(names)*3 and len(scene.timeline_markers) == 12
for f in range(1, scene.frame_end+1):
    scene.frame_set(f)
    socket = scene.objects[gun_name]
    palm = scene.objects[glove_name].matrix_world @ V(0,.032,-.083)
    assert (palm-socket.location).length < .00005, ('palm', f)
    t = (f-1)/FPS
    if 1.8<=t<=2.14 or 5.163<=t<=5.672:
        tip = socket.matrix_world @ V(0,.221,.083)
        nut = scene.objects[hub_name].location+X*.151
        assert (nut-tip).length < .00005, ('tip', f, (nut-tip).length)
for f, off, on in [(1, False, False), (88, True, False), (132, True, True)]:
    scene.frame_set(f)
    assert (scene.objects[old_name].location.x > .8) == off
    assert (scene.objects[new_name].location.x < .03) == on
    if f == 132:
        assert abs(scene.objects[gun_name].location.x-.37) < .024
print('Verified', len(names), 'objects,', curves, 'channels,', keys, 'keyframes, 12 markers.')
