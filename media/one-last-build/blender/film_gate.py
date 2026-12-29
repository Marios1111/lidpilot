"""Lossless PNG assembly for a rolled orthographic render gate.

The animated geometry, lights, camera rays, shutter, occlusion and reflections
are rendered anew in Blender at each time sample. Rotating the *film gate*
in-plane crops the empty sky from the trace without changing a ray's direction.
The inverse camera roll puts those samples back at the original 4K positions.
"""
import math
from pathlib import Path
import struct
import subprocess
import zlib
import numpy as np
from mathutils import Quaternion, Vector

def read_png(path):
    with open(path,'rb') as f:
        header=f.read(24)
        w,h=struct.unpack('>II',header[16:24])
    blob=subprocess.check_output(['ffmpeg','-v','error','-threads','1','-i',str(path),'-frames:v','1','-f','rawvideo','-pix_fmt','rgba','pipe:1'])
    return np.frombuffer(blob,dtype=np.uint8).reshape((h,w,4))

def save_png(path,image):
    def chunk(name,data):
        n=name+data
        return struct.pack('>I',len(data))+n+struct.pack('>I',zlib.crc32(n))
    h,w,_=image.shape
    p=Path(path).with_suffix('.writing')
    with p.open('wb') as f:
        f.write(b'\x89PNG\r\n\x1a\n')
        f.write(chunk(b'IHDR',struct.pack('>IIBBBBB',w,h,8,6,0,0,0)))
        f.write(chunk(b'sRGB',b'\0'))
        rows=np.zeros((h,w*4+1),np.uint8)
        rows[:,1:]=image.reshape((h,w*4))
        f.write(chunk(b'IDAT',zlib.compress(memoryview(rows),2)))
        f.write(chunk(b'IEND',b''))
    p.replace(path)

class Gate:
    def __init__(self,scene,side,tracking,platform,axle,pitch,scale):
        self.scene=scene;self.original=side;self.camera=tracking
        self.axis=Vector(axle); self.scale=scale
        self.r=scene.render;self.width=self.r.resolution_x;self.height=self.r.resolution_y
        self.res=self.width/1600
        self.ppmm=scale*self.res
        self.w=round(1240*self.res)
        self.h=round(49*self.res)
        self.ox=round(29*self.res)
        self.deck=platform
        self.oy=self.h/2
        tracking.data.type='ORTHO'
        tracking.data.ortho_scale=self.w/self.ppmm
        tracking.rotation_mode='QUATERNION'
        self.base=None

    def trace(self,angle,gate_path,bpy):
        q=math.radians(angle)
        self.r.resolution_x=self.w; self.r.resolution_y=self.h
        self.r.use_border=False
        for obj in self.scene.objects:
            if obj.parent==self.deck: obj.is_holdout=True
        self.scene.camera=self.camera
        self.camera.rotation_quaternion=self.original.rotation_euler.to_quaternion() @ Quaternion((0,0,1),q)
        self.camera.location=self.axis + self.camera.rotation_quaternion @ Vector(((self.w*.5-self.ox)/self.ppmm,0,1200.))
        bpy.context.view_layer.update()
        self.r.filepath=str(gate_path)
        bpy.ops.render.render(write_still=True)
        self.r.resolution_x=self.width; self.r.resolution_y=self.height
        for obj in self.scene.objects:
            if obj.parent==self.deck: obj.is_holdout=False
        self.scene.camera=self.original

    def assemble(self,angle,pivot,temp_name,path):
        src=read_png(temp_name).astype(np.float32)/255
        # The opaque hardware must stay well within the gate on every subframe.
        assert not (src[:2,:,3].any() or src[-2:,:,3].any() or src[:,:2,3].any() or src[:,-2:,3].any())
        src[:,:,:3]*=src[:,:,3:]
        q=math.radians(angle)
        co,si=math.cos(q),math.sin(q)
        px,py=pivot[0]*self.res,pivot[1]*self.res
        # Gather one narrow column per output X within the projected gate.
        xs=np.arange(int(px-self.ox-20),int(px+(self.w-self.ox)*co+30),dtype=np.int32)[None,:]
        dx=xs+.5-px
        mid=np.rint(py-dx*si/co-.5).astype(np.int32)
        band=int(self.h*.5/co+3)
        ys=mid+np.arange(-band,band+1,dtype=np.int32)[:,None]
        dy=ys+.5-py
        u=co*dx-si*dy+self.ox-.5
        v=si*dx+co*dy+self.oy-.5
        valid=(u>=0)&(u<self.w-1)&(v>=0)&(v<self.h-1)&(ys>=0)&(ys<self.height)&(xs>=0)&(xs<self.width)
        x=np.broadcast_to(xs,ys.shape)[valid]; y=ys[valid]
        u=u[valid];v=v[valid]
        i=u.astype(np.int32);j=v.astype(np.int32)
        fu=(u-i).astype(np.float32)[:,None];fv=(v-j).astype(np.float32)[:,None]
        top=src[j,i]*(1-fu)+src[j,i+1]*fu
        bot=src[j+1,i]*(1-fu)+src[j+1,i+1]*fu
        fg=top*(1-fv)+bot*fv
        image=self.base.copy()
        bg=image[y,x].astype(np.float32)/255
        bg[:,:3]*=bg[:,3:]
        merged=fg+bg*(1-fg[:,3:])
        merged[:,:3]/=np.maximum(merged[:,3:],1/65535)
        image[y,x]=np.clip(merged*255+.5,0,255).astype(np.uint8)
        save_png(path,image)
