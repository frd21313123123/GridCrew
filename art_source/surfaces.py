"""Seamless, physically scaled pit equipment finishes, generated in Blender.
The same packed textures and UVs are used by the studio and the game.
No external resources, simulations or downloaded textures are involved.
"""
from pathlib import Path
import bpy
import numpy as np

def surfaces(out,materials,manifest):
    n=512
    y,x=np.mgrid[0:n,0:n]
    rng=np.random.default_rng(8143)
    def noise(sx,sy=None):
        sy=sx if sy is None else sy
        h=rng.normal(size=(n//sy,n//sx))
        u,v=x*h.shape[1]/n,y*h.shape[0]/n
        i,j=u.astype(int),v.astype(int)
        a,b=u-i,v-j
        a,b=a*a*(3-2*a),b*b*(3-2*b)
        p,q=(i+1)%h.shape[1],(j+1)%h.shape[0]
        return (h[j,i]*(1-a)+h[j,p]*a)*(1-b)+(h[q,i]*(1-a)+h[q,p]*a)*b
    def texture(name,values,color=False):
        data=np.clip(values,0,1)
        if data.ndim==2: data=np.repeat(data[...,None],3,axis=-1)
        data=np.dstack((data,np.ones((n,n)))).astype(np.float32)
        img=bpy.data.images.new('GC '+name,n,n,alpha=False)
        img.colorspace_settings.name='Non-Color'
        img.pixels.foreach_set(data.ravel())
        img.file_format='PNG'
        img.filepath_raw=str(out/(name+'.png'))
        img.save()
        if color: img.colorspace_settings.name='sRGB'
        img.pack()
        return img
    def layer(group,names,shade,rough,relief=None):
        imgs={'baseColorMap':texture(group+'.color',shade,True),
              'roughnessMap':texture(group+'.data',rough)}
        if relief is not None:
            dx=np.roll(relief,1,1)-np.roll(relief,-1,1)
            dy=np.roll(relief,1,0)-np.roll(relief,-1,0)
            normal=np.stack([dx,dy,np.ones_like(dy)],axis=-1)
            normal=normal/np.linalg.norm(normal,axis=-1,keepdims=True)
            imgs['normalMap']=texture(group+'.normal',.5+.5*normal)
        for key in names:
            mat=materials[key]
            st=manifest[mat.name]['Stages'][0]
            tree=mat.node_tree
            nodes=tree.nodes
            shader=nodes['Principled BSDF']
            for slot,img in imgs.items():
                st[slot]='/art/gridcrew/'+Path(img.filepath_raw).name
                tex=nodes.new('ShaderNodeTexImage')
                tex.image=img
                tex.interpolation='Linear'
                if slot=='normalMap':
                    normal=nodes.new('ShaderNodeNormalMap')
                    normal.inputs['Strength'].default_value=.82
                    tree.links.new(tex.outputs['Color'],normal.inputs['Color'])
                    tree.links.new(normal.outputs['Normal'],shader.inputs['Normal'])
                    tex.location=(-720,-210)
                    normal.location=(-400,-210)
                elif slot=='roughnessMap':
                    multiply=nodes.new('ShaderNodeMath')
                    multiply.operation='MULTIPLY'
                    multiply.inputs[1].default_value=min(1.,st['roughnessFactor']*1.13)
                    st['roughnessFactor']=multiply.inputs[1].default_value
                    tree.links.new(tex.outputs['Color'],multiply.inputs[0])
                    tree.links.new(multiply.outputs[0],shader.inputs['Roughness'])
                    tex.location=(-720,120)
                    multiply.location=(-400,120)
                else:
                    tint=nodes.new('ShaderNodeMixRGB')
                    tint.blend_type='MULTIPLY'
                    tint.inputs[0].default_value=1
                    tint.inputs[1].default_value=mat.diffuse_color
                    tree.links.new(tex.outputs['Color'],tint.inputs[2])
                    tree.links.new(tint.outputs[0],shader.inputs['Base Color'])
                    tex.location=(-720,460)
                    tint.location=(-400,460)
    # One repeat every 20 cm. Directional groups of yarn, pile and uneven dye.
    yarn=2*np.pi/8
    weave=np.where((x//8+y//8)%4<2,np.cos(yarn*x),np.cos(yarn*y))
    lint=noise(1)
    mottled=.52*noise(64)+.25*noise(16)+.14*noise(4)+.09*lint
    twill=.04*weave+.013*np.cos((x-y)*yarn/4)
    layer('aramid',('suit','soft','back','race','seam'),.937+twill+.049*mottled+.016*lint,
          .91+.047*weave+.09*mottled+.026*lint)
    # Crimped, heat-reflecting outer layer. Fine cross weaving and
    # compressions follow the diagonal rows of top stitching.
    weaveX=np.cos((x+y)*2*np.pi*4/n)
    weaveY=np.cos((x-y)*2*np.pi*4/n)
    quilt=.22*(weaveX+weaveY)-.24*(np.maximum(weaveX,weaveY)>.982)
    foil=.053*noise(4,1)+.076*noise(1,8)+.027*lint
    layer('quilt',('heatshield',),.94+.08*quilt+.36*foil,
          .876+.07*mottled+.11*quilt+foil,quilt+foil*.49)
    # Leather grain and worn high ridges of the gauntlet and boots.
    pebble=noise(4)+.43*noise(2)+.18*lint
    cracks=np.exp(-np.abs(pebble)*5.)
    grain=.048*pebble-.087*cracks+.012*lint
    layer('hide',('leather','grip','pad','rubber'),.925+.06*mottled-.103*cracks+.026*pebble,
          .878+.095*mottled+.107*cracks-.048*pebble,grain)
    # Diagonal carbon tape for equipment and the trim around the visor.
    u,v=x+y,x-y
    floats=(np.floor(u/11.636363636)+np.floor(v/11.636363636))%4<2
    phase=2*np.pi*44/n
    bands=np.where(floats,np.cos(phase*u),np.cos(phase*v))
    filaments=np.where(floats,np.cos(phase*v*3),np.cos(phase*u*3))
    layer('braid',('carbon','hose'),.86+.044*bands+.032*filaments+.063*floats+.016*lint,
          .84-.12*floats+.067*bands+.04*filaments,.043*bands+.009*filaments)
    # Directional burnishing with sparse abrasions, muted on polished shells.
    rub=.32*noise(48,2)+.29*noise(16,1)+.19*lint+.2*mottled
    scuffs=np.clip(noise(32,1)-2.01,0,1)
    layer('machined',('alloy','gunmetal','gold'),.968+.047*rub-.14*scuffs,
          .834+.084*rub+.183*scuffs+.047*mottled,.024*rub-.051*scuffs)
    # Fine black flecks, grey scuffing and tiny rubber pick-up on used tyres.
    fleck=np.clip(noise(2)-1.2,0,1)
    marbles=.34*noise(5,16)+.25*mottled+.13*noise(2)+.28*lint
    layer('slick',('tire','sidewall'),.912+.09*marbles-.113*fleck,
          .866+.072*marbles+.066*fleck,.035*marbles-.044*fleck)
