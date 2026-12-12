"""COLLADA 1.4 exporter shared by Blender mesh generators."""
import xml.etree.ElementTree as ET
from collections import defaultdict

def export_shape(obj, output):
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
    ET.ElementTree(root).write(output/(obj.name+'.dae'),encoding='UTF-8',xml_declaration=True)
