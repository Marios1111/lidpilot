"""LidPilot coast film | Original notebook, Blender 5.3, millimetres.

Run using the commands in README.md. One physical assembly, a coaxial hinge
and two cameras. The front opening is a real aperture for the coastal matte.
Side frame numbers start at global frame 463. Times are sampled at 25 fps.
"""
from pathlib import Path
import argparse, sys, math, time, json, os
from bisect import bisect_right
from itertools import pairwise
from tempfile import TemporaryDirectory
from math import sin, cos, pi, radians
import bpy
from mathutils import Vector
from bpy_extras.object_utils import world_to_camera_view

HERE=Path(__file__).resolve().parent
sys.dont_write_bytecode=True
sys.path.insert(0,str(HERE))

a=argparse.ArgumentParser()
a.add_argument('--width',type=int,default=1280)
a.add_argument('--samples',type=int,default=5)
a.add_argument('--out',default='previews')
a.add_argument('--frames',default='front,0,38,70,93')
a.add_argument('--blend',action='store_true')
a.add_argument('--gate',action='store_true',help='Use an orthographic film gate aligned with the rotating display')
a.add_argument('--overwrite',action='store_true',help='Replace requested PNGs and sidecars only. Existing editable scenes are protected.')
a.add_argument('--engine',choices=['CYCLES','BLENDER_EEVEE'],default='CYCLES')
a.add_argument('--blur',type=float,default=0.30)
a.add_argument('--denoise',action='store_true')
cfg=a.parse_args(sys.argv[sys.argv.index('--')+1:])
OUT=HERE/cfg.out
OUT.mkdir(exist_ok=True,parents=True)
W,D,DECK=345.,199.6,12.5
Y_REAR=D/2
AXIS=(0.,Y_REAR-2.85,14.95)
LID_LENGTH=AXIS[1]+D/2
LID_REAR=1.94
LID_CY=(-LID_LENGTH+LID_REAR)/2
LID_D=LID_LENGTH+LID_REAR
EDGE=-1.87
# Local frame and lid opening in degrees. The last two beats hold the seal.
HINGE = ((0, 30.), (16, 28.17), (38, 24.50), (47, 22.17), (56, 18.42),
         (69, 10.43), (78, 5.02), (85, 1.66), (90, .26), (93, 0.), (124, 0.))
RATES = [(b-a)/(end-start) for (start,a),(end,b) in pairwise(HINGE)]

def hinge_velocity(k):
    if k == 0 or k == len(RATES):
        return RATES[0] if k == 0 else RATES[-1]
    incoming, outgoing = RATES[k-1:k+1]
    if incoming*outgoing <= 0:
        return 0.
    # The harmonic mean avoids a change of speed at a key.
    return 2. / (1. / incoming + 1. / outgoing)

def angle(frame):
    """Cubic Bézier handles span a third of each hinge interval."""
    if frame <= HINGE[0][0]:
        return HINGE[0][1]
    if frame >= HINGE[-1][0]:
        return HINGE[-1][1]
    k = bisect_right(HINGE, frame, key=lambda beat: beat[0]) - 1
    (start, a), (end, b) = HINGE[k:k+2]
    duration = end - start
    left = a + hinge_velocity(k) * duration / 3.
    right = b - hinge_velocity(k+1) * duration / 3.
    u = (frame-start)/duration
    v = 1.-u
    return a*v**3 + 3.*u*v*(v*left + u*right) + b*u**3

def outputs():
    for part in cfg.frames.split(','):
        if '-' in part:
            lo,hi=part.split('-')
            yield from range(int(lo),int(hi)+1)
        elif part=='front':yield part
        else:yield int(part)

# Refuse collisions before starting any requested render. A stale or incomplete
# pair must never pass as a completed exposure on a later invocation.
shots = {shot: 'front' if shot=='front' else f'side-{shot:03d}' for shot in outputs()}
scene_path = OUT/'LidPilot-Notebook.blend'
if cfg.blend and os.path.lexists(scene_path):
    a.error(f'Editable scene already exists at {scene_path}. Choose a fresh --out.')
for name in shots.values():
    for ext in ('.png','.json'):
        dest = OUT/(name+ext)
        if os.path.lexists(dest) and (not cfg.overwrite or not dest.is_file() or dest.is_symlink()):
            a.error(f'Existing output {dest}. Choose another --out, or use --overwrite for generated plate files.')

bpy.ops.wm.read_factory_settings(use_empty=True)
sc=bpy.context.scene
sc.name='LidPilot | Coast'
sc.unit_settings.system='METRIC'
sc.unit_settings.scale_length=.001
sc.unit_settings.length_unit='MILLIMETERS'
r=sc.render
r.engine=cfg.engine
r.resolution_x=cfg.width
r.resolution_y=cfg.width*9//16
r.resolution_percentage=100
r.image_settings.file_format='PNG'
r.image_settings.color_mode='RGBA'
r.image_settings.color_depth='8'
r.image_settings.compression=18
r.fps=25
r.film_transparent=True
r.use_persistent_data=True
r.threads_mode='FIXED'
r.threads=2
r.dither_intensity=0.35
sc.view_settings.view_transform='AgX'
sc.view_settings.look='AgX - Medium High Contrast'
sc.cycles.samples=cfg.samples
sc.cycles.use_denoising=cfg.denoise
sc.cycles.denoising_quality="FAST"
sc.cycles.denoising_prefilter="FAST"
sc.cycles.use_adaptive_sampling=False
sc.cycles.device='CPU'
sc.cycles.max_bounces=1
sc.cycles.glossy_bounces=1
sc.cycles.diffuse_bounces=0
sc.cycles.transparent_max_bounces=2
sc.cycles.use_animated_seed=False
sc.cycles.use_light_tree=False
sc.cycles.sample_clamp_indirect=1.5
sc.cycles.filter_width=1.22
sc.frame_start=0
sc.frame_end=124
if cfg.engine=='BLENDER_EEVEE':
    sc.eevee.taa_render_samples=cfg.samples

def link(obj):
    sc.collection.objects.link(obj)
    return obj

def empty(name,pos):
    obj=link(bpy.data.objects.new(name,None))
    obj.location=pos
    return obj

hinge=empty('01 • Lid | one fixed axis, parallel to X',AXIS)
deck=empty('02 • Bottom enclosure',(0,0,0))
for i in range(-3,126):
    hinge.rotation_euler.x=-radians(90 if i<=-2 else angle(i))
    hinge.keyframe_insert('rotation_euler',index=0,frame=i)

def mat(name,color,rough=.32,metal=.6,amb=.10):
    m=bpy.data.materials.new(name)
    m.use_nodes=True
    p=m.node_tree.nodes.get('Principled BSDF')
    p.inputs['Base Color'].default_value=(*color,1)
    p.inputs['Roughness'].default_value=rough
    p.inputs['Metallic'].default_value=metal
    p.inputs['Emission Color'].default_value=(*color,1)
    p.inputs['Emission Strength'].default_value=amb
    return m

case=mat('Alloy • slate anodising',(.305,.362,.424),.33,.79,.07)
under=mat('Lower shell • bead blasted',(.135,.172,.226),.40,.64,.06)
shave=mat('Lip • bright mill cut',(.71,.75,.80),.22,.84,.13)
back=mat('Display • machined graphite',(.286,.345,.421),.29,.81,.07)
edge=mat('Seal • vulcanised black',(.012,.017,.024),.52,.04,.12)
rim=mat('Bezel • smoked glass',(.016,.029,.045),.23,.23,.17)
glass=mat('Glass • deep blue-black',(.004,.008,.015),.15,.42,.18)
lens=mat('Lens • blue coated',(.052,.13,.22),.15,.63,.24)
key=mat('Keycaps • charcoal',(.017,.024,.036),.43,.045,.18)
keyrim=mat('Keycaps • satin edge',(.038,.05,.067),.35,.17,.12)
letter=mat('Legends • pearl',(.57,.64,.68),.52,.0,.35)
rubber=mat('Feet • rubber',(.017,.023,.032),.54,.02,.08)
recess=mat('Recess • absolute shadow',(.003,.004,.006),.58,.0,.09)
socket=mat('Ports • dark steel',(.063,.082,.107),.29,.65,.11)
track=mat('Trackpad • etched glass',(.30,.357,.414),.48,.29,.12)
gold=mat('Contacts • warm metal',(.46,.257,.102),.31,.76,.10)
grille=mat('Speaker • graphite',(.053,.068,.086),.44,.37,.11)
well=mat('Well • dark anodising',(.024,.031,.040),.47,.38,.09)

def burnish(m,base,tones):
    """Polished edge vs. body of the bead-blasted profile."""
    nt=m.node_tree; p=nt.nodes['Principled BSDF']
    tc=nt.nodes.new('ShaderNodeTexCoord')
    xyz=nt.nodes.new('ShaderNodeSeparateXYZ')
    ramp=nt.nodes.new('ShaderNodeValToRGB')
    nt.links.new(tc.outputs['Generated'],xyz.inputs[0])
    nt.links.new(xyz.outputs[2],ramp.inputs['Fac'])
    ramp.color_ramp.interpolation='EASE'
    for i,(z,weight) in enumerate(tones):
        entry=ramp.color_ramp.elements[i] if i<2 else ramp.color_ramp.elements.new(z)
        entry.position=z
        entry.color=tuple(v*weight for v in base)+(1.,)
    for pin in ('Base Color','Emission Color'):
        nt.links.new(ramp.outputs['Color'],p.inputs[pin])

burnish(case,(.305,.362,.424),[(0,.67),(1,1.35),(.22,.74),(.79,1.13)])
burnish(under,(.20,.245,.313),[(0,.36),(1,.99),(.58,.68)])
burnish(back,(.286,.345,.421),[(0,.45),(1,1.14),(.32,.68),(.78,1.38)])

def outline(w,d,rad,n=10):
    """CCW closed rounded rectangle without repeated end points."""
    rad=max(.001,min(rad,w*.5-.0001,d*.5-.0001))
    for cx,cy,start in ((w*.5-rad,d*.5-rad,0),(-w*.5+rad,d*.5-rad,1),(-w*.5+rad,-d*.5+rad,2),(w*.5-rad,-d*.5+rad,3)):
        for i in range(n+1):
            t=(start+i/n)*pi/2
            yield (cx+rad*cos(t),cy+rad*sin(t))

def mesh(name,verts,faces,materials,mids=None,parent=deck,smooth=False):
    data=bpy.data.meshes.new(name)
    data.from_pydata(verts,[],faces)
    data.update()
    for m in materials: data.materials.append(m)
    if mids:
        for poly,mi in zip(data.polygons,mids): poly.material_index=mi
    if smooth:
        for p in data.polygons: p.use_smooth=len(p.vertices)==4
    obj=link(bpy.data.objects.new(name,data))
    obj.parent=parent
    return obj

def slab(name,loc,w,d,rad,profile,mats,parent=deck,n=8,orient='top',shear=0.):
    """Extrude a filleted plan through a hand-cut section (z, inset, material to next ring)."""
    verts=[]; faces=[]; mids=[]
    for z,b,m in profile:
        for x,y in outline(w-2*b,d-2*b,max(.001,rad-b),n):
            x+=y*shear
            if orient=='side': c=(-z,-x,y)
            elif orient=='front': c=(x,-z,y)
            else: c=(x,y,z)
            verts.append(c)
    N=4*(n+1)
    faces.append(tuple(reversed(range(N)))); mids.append(0)
    for k in range(len(profile)-1):
        for j in range(N):
            v=k*N+j; nx=k*N+(j+1)%N
            faces.append((v,nx,nx+N,v+N)); mids.append(profile[k][2])
    faces.append(tuple(range(len(verts)-N,len(verts)))); mids.append(profile[-1][2])
    obj=mesh(name,verts,faces,mats,mids,parent,True)
    obj.location=loc
    return obj

def thin(name,loc,w,d,rad,t,material,parent=deck,n=6,orient='top',shear=0.):
    return slab(name,loc,w,d,rad,[(-t*.5,0,0),(t*.5,0,0)],[material],parent,n,orient,shear)

def ring(name,xyz,w,d,rad,i_w,i_d,i_r,z0,z1,material,parent=hinge,n=12,iy=0.):
    vs=[]; fs=[]; N=4*(n+1)
    for wi,di,ri,z,yoff in ((w,d,rad,z0,0),(w,d,rad,z1,0),(i_w,i_d,i_r,z1,iy),(i_w,i_d,i_r,z0,iy)):
        for x,y in outline(wi,di,ri,n): vs.append((x,y+yoff,z))
    for a0,b0 in ((0,1),(1,2),(2,3),(3,0)):
        for j in range(N):
            v=a0*N+j; nx=a0*N+(j+1)%N
            fs.append((v,nx,b0*N+(j+1)%N,b0*N+j))
    obj=mesh(name,vs,fs,[material],parent=parent)
    obj.location=xyz
    return obj

def cyl(name,pos,rad,depth,material,parent=deck,axis='x',N=64):
    pts=[]; faces=[]
    for v in (-depth/2,depth/2):
        for j in range(N):
            x,y=rad*cos(2*pi*j/N),rad*sin(2*pi*j/N)
            pts.append((v,x,y) if axis=='x' else (x,y,v))
    faces.append(tuple(reversed(range(N))))
    for j in range(N):
        k=(j+1)%N
        faces.append((j,k,k+N,j+N))
    faces.append(tuple(range(N,2*N)))
    o=mesh(name,pts,faces,[material],parent=parent,smooth=True)
    o.location=pos
    return o

def cut(target,tools):
    """Drill the aluminium, then fit the connector shells inside the pocket."""
    bpy.ops.object.select_all(action='DESELECT')
    for o in tools: o.select_set(True)
    bpy.context.view_layer.objects.active=tools[0]
    if len(tools)>1: bpy.ops.object.join()
    tool=bpy.context.object
    bpy.ops.object.select_all(action='DESELECT')
    target.select_set(True)
    bpy.context.view_layer.objects.active=target
    mod=target.modifiers.new('Machined voids','BOOLEAN')
    mod.operation='DIFFERENCE'
    mod.solver='MANIFOLD'
    mod.object=tool
    bpy.ops.object.modifier_apply(modifier=mod.name)
    bpy.data.objects.remove(tool,do_unlink=True)

def build_bottom():
    # The sectional profile yields a broad rolled bottom, a tall planar middle,
    # and a narrow highlight along the machined lip. The feet sit at Z = 0.
    slab('Base • rolled lower tray',(0,0,0),W-.08,D-.08,12.5,
        [(1.13,5.2,0),(1.19,3.8,0),(1.39,2.7,0),(1.70,1.89,0),(2.12,1.24,0),(2.70,.69,0),(3.38,.29,0),(4.05,.10,0),(4.8,.04,0),(5.05,.045,0),(5.13,.14,0)],[under],n=14)
    thin('Tray • perimeter joint',(0,0,5.14),W-.47,D-.47,12.30,.18,edge,n=14)
    upper=slab('Base • CNC upper enclosure',(0,0,0),W,D,12.5,
        [(5.17,.145,0),(5.23,.025,0),(5.36,0.,0),(11.79,0.,0),(12.04,.04,0),(12.25,.15,1),(12.42,.34,1),(12.50,.64,0)],[case,shave],n=14)
    cutters=[]
    # Hand access scoop, milled into the front face.
    cutters.append(thin('Scoop bore',(0,-D/2+1.6,13.8),64,9.3,4.55,9.,recess,n=12,orient='front'))
    thin('Front • shadow in lift recess',(0,-D/2+6.075,10.7),62.5,2.87,1.42,.10,under,n=10,orient='front')
    # Recessed keyboard bed and a trackpad seated flush in the palm rest.
    cutters.append(thin('Keyboard pocket',(0,29.3,13.3),285,114,5.6,4.45,recess,n=12))
    cutters.append(thin('Trackpad pocket',(0,-61.8,13.3),119,59.8,5.8,2.7,recess,n=12))
    ports=[(21.,14.1,3.99,1.66),(36.5,8.94,3.56,1.73),(49.25,8.94,3.56,1.73)]
    for k,(dist,w,h,rr) in enumerate(ports):
        coord=(Y_REAR-dist); z=8.67
        cutters.append(thin('Connector bore',(-W/2+.83,coord,z),w+.56,h+.56,rr+.28,3.1,recess,n=10,orient='side'))
        # A stepped bevel, shadowed pocket, and recessed inner pin rail.
        slab('Connector • precision collar',(-W/2,coord,z),w+.525,h+.525,rr+.262,
            [(-1.72,.1,0),(-.32,0.,0),(-.105,0.,0),(-.025,.14,0),(-.024,.34,0)],[socket],n=10,orient='side')
        thin('Connector • inner cavity',(-W/2+.012,coord,z),w-.28,h-.28,rr-.14,.035,recess,n=10,orient='side')
        if k==0:
            thin('Charge • inner bar',(-W/2-.022,coord,z),10.85,1.49,.738,.06,socket,n=7,orient='side')
            for j in range(5): cyl('Charge • brass contact',(-W/2-.061,coord+1.66*(j-2),z),.39,.07,gold,N=20)
        else:
            thin('USB-C • tongue',(-W/2-.04,coord,z),6.58,.70,.34,.12,socket,n=6,orient='side')
    for j in range(16):
        coord=Y_REAR-(66.5+2.28*j)
        cutters.append(thin('Cooling bore',(-W/2+.81,coord,8.77),0.83,3.27,.41,3.,recess,n=5,orient='side',shear=.226))
        thin('Vent • open shadow',(-W/2+.73,coord,8.77),0.91,3.40,.45,.25,recess,n=5,orient='side',shear=.226)
    cut(upper,cutters)
    # Large disconnected boolean faces remain planar.
    for p in upper.data.polygons:
        if len(p.vertices)>4 or abs(p.normal.x)>.99999 or abs(p.normal.z)>.99999: p.use_smooth=False
    for side in (-1,1):
        for y in (-83.5,83.5):
            slab('Foot • elastomer',(side*144.,y,0),32.,13.4,6.65,
                 [(0.,1.05,0),(.09,.44,0),(.24,.17,0),(.62,0.,0),(1.27,0.,0)],[rubber],n=9)
    thin('Keyboard • recessed black bed',(0,29.3,11.50),284.92,113.95,5.59,.77,well,n=12)
    thin('Trackpad • reveal',(0,-61.8,12.091),118.95,59.75,5.78,.23,recess,n=12)
    slab('Trackpad • etched glass',(0,-61.8,0),118.04,58.84,5.40,
         [(12.083,.0,0),(12.29,0.,0),(12.405,.08,1),(12.451,.24,0)],[track,shave],n=12)

def build_keys():
    rowdata=[
        ([1.54]+[1.]*12+[1.25],['esc']+['F'+str(i) for i in range(1,13)]+['']),
        ([1.]*13+[1.65],list('~1234567890-=')+['delete']),
        ([1.47]+[1.]*12+[1.18],['tab']+list('QWERTYUIOP[]')+['/']),
        ([1.82]+[1.]*11+[1.83],['caps']+list("ASDFGHJKL;'")+['return']),
        ([2.31]+[1.]*10+[2.34],['shift']+list('ZXCVBNM,./')+['shift']),
        ([1.,1.,1.12,1.42,5.12,1.42,1.12,1.,1.,1.],['fn','ctrl','option','cmd','','cmd','option','','',''])]
    all_legends=[]
    for row,(widths,letters) in enumerate(rowdata):
        x=-139.92
        cy=77.84 if not row else 61.74-(row-1)*19.31
        H=11.36 if not row else 17.50
        for i,(units,label) in enumerate(zip(widths,letters)):
            width=279.84*units/sum(widths)
            cx=x+width/2
            x+=width
            K=width-1.44
            slab('Key • '+str(row+1)+'-'+str(i+1),(cx,cy,0),K,H,2.2,
                  [(11.71,.10,0),(12.17,.0,0),(12.48,.04,0),(12.70,.13,0),(12.86,.31,0),(12.94,.72,1),(12.955,.95,1)],
                  [keyrim,key],n=4)
            if label:
                curve=bpy.data.curves.new('Key legend','FONT')
                curve.body=label
                curve.align_x='CENTER';curve.align_y='CENTER'
                curve.size=4.90 if len(label)==1 else 2.93
                curve.resolution_u=3
                o=link(bpy.data.objects.new('Legend • '+label,curve))
                o.parent=deck;o.location=(cx,cy,12.97);o.data.materials.append(letter)
                all_legends.append(o)
            if row==0 and i==len(widths)-1:
                cyl('Power key • inset',(cx,cy,12.964),4.37,.029,socket,axis='z',N=32)
                cyl('Power key • cap',(cx,cy,12.987),3.93,.031,key,axis='z',N=32)
    # Physical perforations grouped in single meshes to avoid thousands of objects.
    vs=[]; fs=[]
    for sign in (-1,1):
        for j in range(53):
            for i in range(7):
                x=sign*(148.8+i*1.83+(.915 if j%2 else 0))
                y=-18.7+j*1.84
                k=len(vs)
                for t in range(8):
                    vs.append((x+.48*cos(t*pi/4),y+.48*sin(t*pi/4),12.512))
                fs.append(tuple(range(k,k+8)))
    mesh('Speakers • microperforated grille',vs,fs,[grille])

def build_lid():
    # A continuous profile around an actual opening. The screen plate is
    # removable so artwork can be composed at native resolution in shot 1.
    cy=LID_CY; width=W-.42; depth=LID_D
    sx,sy=W-16.04, LID_D-17.58
    iy=-1.22
    # The sections below are concentric and join tangentially at the outer edge.
    sections=[
      (sx,sy,4.50,EDGE,iy,0),
      (width-1.55,depth-1.55,10.20,EDGE,0.,1),
      (width-.98,depth-.98,10.48,-1.80,0.,1),
      (width-.51,depth-.51,10.72,-1.52,0.,2),
      (width-.18,depth-.18,10.88,-1.25,0.,2),
      (width-.02,depth-.02,10.96,-.79,0.,2),
      (width,depth,10.97,.16,0.,2),
      (width-.14,depth-.14,10.90,.69,0.,2),
      (width-.46,depth-.46,10.74,1.12,0.,2),
      (width-1.02,depth-1.02,10.46,1.45,0.,2),
      (width-1.78,depth-1.78,10.08,1.66,0.,2),
      (width-2.78,depth-2.78,9.58,1.76,0.,2),
      (width-4.02,depth-4.02,8.98,1.79,0.,2),
      (sx,sy,4.50,1.79,iy,0)]
    vs=[];fs=[];mi=[];N=4*17
    for w,d,rad,z,yo,m in sections:
        for x,y in outline(w,d,rad,16): vs.append((x,y+cy+yo,z))
    for k in range(len(sections)):
        for j in range(N):
            v=k*N+j; nx=k*N+(j+1)%N
            fs.append((v,nx,(nx+N)%len(vs),(v+N)%len(vs)));mi.append(sections[k][-1])
    o=mesh('Display • roll-formed lid and black glass aperture',vs,fs,[rim,edge,back],mi,hinge,True)
    for k,p in enumerate(o.data.polygons):
        if k//N in (0,12,13): p.use_smooth=False
    ring('Display • gasket',(0,cy-.65,0),width-1.6,depth-2.90,10.18,width-2.29,depth-3.59,9.835,DECK-AXIS[2],-1.775,edge)
    # Hidden in the hero shot. The black panel is physically present for shot 5.
    panel=thin('Display • black screen',(0,cy+iy,-1.615),sx+.2,sy+.2,4.58,.51,glass,hinge,n=16)
    shell=thin('Display • rear cover',(0,cy+iy,1.274),sx+.125,sy+.125,4.51,1.031,back,hinge,n=16)
    for m,z,radius in ((edge,-1.889,1.83),(socket,-1.909,1.35),(glass,-1.931,1.12),(lens,-1.955,.69)):
        cyl('Camera • optical stack',(0,-LID_LENGTH+3.99,z),radius,.042,m,hinge,axis='z',N=48)
    cyl('Camera • glint',(-.24,-LID_LENGTH+3.71,-1.981),.18,.023,letter,hinge,axis='z',N=20)
    # The clutch lives between the base and screen. The inner sleeves rotate,
    # while the axle and its two end cheeks remain fixed.
    cyl('Clutch • central axle',(0,AXIS[1],AXIS[2]),2.445,W-23.3,edge)
    for sign in (-1,1):
        cyl('Clutch • fixed cheek',(sign*(W/2-9.5),AXIS[1],AXIS[2]),2.44,6.05,case)
        cyl('Clutch • bearing',(sign*(W/2-6.40),AXIS[1],AXIS[2]),2.24,.23,under)
        cyl('Clutch • radial cap',(sign*(W/2-6.26),AXIS[1],AXIS[2]),1.68,.125,socket)
        cyl('Clutch • pivot',(sign*(W/2-6.16),AXIS[1],AXIS[2]),.87,.09,under)
        cyl('Clutch • rotating sleeve',(sign*(W/2-20.2),0,0),2.447,14.8,back,hinge)
    return panel,shell,(sx,sy,cy+iy)

build_bottom()
build_keys()
panel,shell,screen=build_lid()

def camera(name):
    data=bpy.data.cameras.new(name)
    c=link(bpy.data.objects.new(name,data))
    data.clip_start=.1; data.clip_end=35000
    return c

front=camera('A • Through the coast')
side=camera('B • Hinge at sunset')
# Level camera with architectural lens shift, keeping the display square.
fw=743.
lw=926.
fy=658.4
depth=AXIS[1]+EDGE+D/2
distance=depth/(lw/fw-1.)
focal=lw*distance/W
horizon=(fy*lw-765.35*fw)/(lw-fw)
front.location=(0,-D/2-distance,DECK+(fy-horizon)*W/fw)
front.rotation_euler=(pi/2,0,0)
front.data.type='PERSP'
front.data.lens=focal*36/1600
front.data.sensor_width=36
front.data.shift_y=(horizon-450.)/1600.
# Almost perfectly lateral. A tiny pitch reveals the deck edge while retaining
# the approved two-dimensional silhouette and a horizontal closed seam.
scale=1192./D
pitch=radians(.085)
side.data.type='ORTHO'
side.data.ortho_scale=1600/scale
target=Vector((0,.502,277/scale))
side.location=target+Vector((-1200.,0.,1200.*math.tan(pitch)))
side.rotation_euler=(target-Vector(side.location)).to_track_quat('-Z','Y').to_euler()
sc.world=bpy.data.worlds.new('Coast • ambient sky')
sc.world.use_nodes=True
bg=sc.world.node_tree.nodes.get('Background')
# A single broad warm key plus the coast's ambient sky, without fill lamps.
lamp=bpy.data.lights.new('Sun • broad reflection','AREA')
lamp.shape='RECTANGLE'
sun=link(bpy.data.objects.new('Sun • broad reflection',lamp))
def lighting(is_front):
    if is_front:
        bg.inputs[0].default_value=(.53,.669,.856,1.)
        bg.inputs[1].default_value=.60
        sun.location=(-270,222,515)
        lamp.energy=6500000.
        lamp.size=535.;lamp.size_y=403.
        lamp.color=(1.,.845,.666)
    else:
        bg.inputs[0].default_value=(.31,.417,.64,1.)
        bg.inputs[1].default_value=.34
        sun.location=(-51,48,384)
        lamp.energy=1850000.
        lamp.size=416.;lamp.size_y=68.
        lamp.color=(1.,.527,.213)
    sun.rotation_euler=(-Vector(sun.location)).to_track_quat('-Z','Y').to_euler()

def proj(pt):
    v=world_to_camera_view(sc,sc.camera,Vector(pt))
    return [round(1600.*v.x,3), round(900.*(1.-v.y),3)]

def pose(shot):
    f=0 if shot=='front' else int(shot)
    is_front=shot=='front'
    sc.camera=front if is_front else side
    panel.hide_render=shell.hide_render=is_front
    sc.frame_set(-3 if is_front else f)
    r.use_motion_blur=(not is_front and f<93 and cfg.blur>0)
    r.motion_blur_shutter=cfg.blur
    lighting(is_front)
    r.use_border=True
    r.use_crop_to_border=False
    if is_front:
        r.border_min_x=.19; r.border_max_x=.81
        r.border_min_y=.084; r.border_max_y=.776
    else:
        r.border_min_x=.117; r.border_max_x=.893
        r.border_min_y=.173; r.border_max_y=min(1.,(900.-637.72+1190.*sin(radians(angle(max(0,f-1))))+35.)/900.)
    lip=shave.node_tree.nodes.get('Principled BSDF')
    lip.inputs['Emission Color'].default_value=(.71,.75,.80,1.) if is_front else (1.,.53,.168,1.)
    lip.inputs['Emission Strength'].default_value=.13 if is_front else .92
    bpy.context.view_layer.update()
    if is_front:
        sx,sy,cy=screen
        return {'aperture':[proj(hinge.matrix_world @ Vector((x*sx/2,cy+y*sy/2,EDGE))) for x,y in ((-1,-1),(1,-1),(1,1),(-1,1))],
                'hinge':proj(AXIS),'foot_centers':[proj((s*144,-83.5,0)) for s in (-1,1)],
                'nose':[proj((s*W*.5,-D/2,12.5)) for s in (-1,1)],'top':proj(hinge.matrix_world@Vector((0,-LID_LENGTH,0)))}
    return {'angle':round(angle(f),5),'hinge':proj(AXIS),'foot_centers':[proj((-144,v,0)) for v in (83.5,-83.5)],
            'seam':proj((-W*.5,0,12.84)), 'nose':proj((-W*.5,-D/2,12.50)),
            'tip':proj(hinge.matrix_world@Vector((-W*.5,-LID_LENGTH,0)))}

# Each invocation has a fresh render gate and base. Stage both files before
# publishing a frame so failed renders leave earlier manual work intact.
with TemporaryDirectory(dir=OUT, prefix='.notebook-') as scratch:
    work = Path(scratch)
    if cfg.blend:
        pose(38)
        sc.render.use_border=False
        sc.render.filepath='//native/side-###'
        paths=bpy.context.preferences.filepaths
        if 'NONE' in paths.bl_rna.properties['file_preview_type'].enum_items:
            paths.file_preview_type='NONE'
        saved=work/scene_path.name
        bpy.ops.wm.save_as_mainfile(filepath=str(saved), compress=True, copy=True, relative_remap=False)
        # Exclusive publication also protects a scene created during this run.
        scene_path.hardlink_to(saved)

    gate=None
    if cfg.gate and any(shot!='front' for shot in shots):
        from film_gate import Gate, read_png
        gate=Gate(sc,side,camera('B2 • Rotated film gate'),deck,AXIS,pitch,scale)
        plate=work/'fixed-base.png'
        pose(38)
        for obj in sc.objects:
            if obj.parent==hinge:obj.visible_camera=False
        r.use_motion_blur=False
        r.border_max_y=.334
        r.filepath=str(plate)
        bpy.ops.render.render(write_still=True)
        for obj in sc.objects:
            if obj.parent==hinge:obj.visible_camera=True
        gate.base=read_png(plate)

    for shot,fn in shots.items():
        path=work/(fn+'.png')
        sidecar=work/(fn+'.json')
        stamp=time.monotonic()
        report=pose(shot)
        print('PROJECTION',fn,json.dumps(report),flush=True)
        if gate and shot!='front':
            gate_path=work/'lid.png'
            gate.trace(angle(shot),gate_path,bpy)
            gate.assemble(angle(shot),report['hinge'],gate_path,path)
        else:
            r.filepath=str(path)
            bpy.ops.render.render(write_still=True)
        sidecar.write_text(json.dumps(report,indent=2)+'\n')
        for result in (path,sidecar):
            dest=OUT/result.name
            if cfg.overwrite:
                result.replace(dest)
            else:
                dest.hardlink_to(result)
        print('PLATE',fn,round(time.monotonic()-stamp,3),'sec',flush=True)
