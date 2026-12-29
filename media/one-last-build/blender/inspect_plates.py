"""Measure the visible, rendered notebook rather than trusting its animation keys.

Use Blender's bundled Python (with NumPy), ffmpeg, and the final plate folder.
No render or external connection is made.
"""
from pathlib import Path
import json
import math
import subprocess as sp
import sys
if not __debug__:
    raise SystemExit("Plate verification requires assertions. Run Python without -O or -OO.")

import numpy as np

def load(fn):
    b=sp.check_output(['ffmpeg','-v','error','-threads','1','-i',str(fn),'-frames:v','1','-f','rawvideo','-pix_fmt','rgba','pipe:1'])
    return np.frombuffer(b,dtype=np.uint8).reshape((2160,3840,4))

def serial_frames(root):
    # Decode just the alpha. Feed a single ffmpeg process sequentially.
    with sp.Popen(['ffmpeg','-v','error','-threads','1','-filter_threads','1','-framerate','25','-start_number','0','-i',str(root/'side-%03d.png'),
                  '-frames:v','94','-vf','alphaextract','-f','rawvideo','-pix_fmt','gray','pipe:1'],stdout=sp.PIPE) as proc:
        for i in range(94):
            raw=proc.stdout.read(3840*2160)
            assert len(raw)==3840*2160, f'Short frame {i}'
            yield i,np.frombuffer(raw,dtype=np.uint8).reshape((2160,3840))
        assert not proc.wait()

def verify(root):
    expected=[root/f'side-{i:03d}.png' for i in range(94)]
    assert all(p.is_file() for p in expected)
    front=load(root/'front.png')[:,:,3]
    assert np.all(front[625:1500,1100:2740]==0),'opaque pixel in front cutout'
    assert np.all(front[600:1500,1041:1060]==255),'front left bezel missing'
    # Fit the line to the hard upper edge of the moving display. This captures
    # orientation independently of JSON, including the final fraction of a degree.
    x=np.arange(700,2780,2)
    xp=x-x.mean()
    angles=[]; observed=[]; contacts=[]; floor=[]; reference=None
    for i,alpha in serial_frames(root):
        data=json.loads((root/f'side-{i:03d}.json').read_text())
        angles.append(data['angle'])
        coverage=alpha[:,700:2780:2]>127
        top=np.argmax(coverage,axis=0)
        assert np.all(top>15) and np.all(top<1575),(i,top.min(),top.max())
        a=math.degrees(math.atan(-np.sum(xp*top)/np.sum(xp*xp)))
        observed.append(a)
        # The fixed clutch must stay attached to the deck throughout.
        contacts.append(int(alpha[1507:1575,535:545].min()))
        assert alpha[:15].max()==0 and alpha[-15:].max()==0 and alpha[:,:15].max()==0 and alpha[:,-15:].max()==0
        # Both sets of feet and the lower shoulder stay locked to the desk.
        lower=alpha[1610:1790,443:3400]
        if reference is None:reference=lower.copy()
        assert np.array_equal(lower,reference),f'base moved at frame {i}'
        floor.append(1610+int(np.flatnonzero(lower.any(axis=1))[-1]))
        if i==93:
            contact=alpha[1534:1590,550:3331]
            assert contact.min()==255,'visible gap at closure'
    difference=np.abs(np.array(observed)-np.array(angles))
    assert np.max(difference)<.035, (int(np.argmax(difference)),float(np.max(difference)))
    assert np.diff(observed).max()<.002, 'reversal in visible lid motion'
    assert min(contacts)>=250,min(contacts)
    report={
        'plate_dimensions':[3840,2160], 'side_frames':len(observed),
        'first_side_frame_in_film':463,'last_unique_frame_in_film':556,
        'end_hold_frames':31,'opening_aperture_clear':True,
        'peak_angular_degrees_per_second':round(float(-np.diff(observed).min()*25),4),
        'max_rendered_angle_error_degrees':round(float(difference.max()),5),
        'largest_forward_step_degrees':round(float(np.diff(observed).max()),5),
        'min_hinge_contact_alpha':min(contacts),'min_closed_seam_alpha':int(contact.min()),
        'seam_region_pixels':int(contact.size),'floor_y_last_pixel':max(floor),
        'lower_enclosure_locked':True,
        'measured_angles':{str(i):round(float(observed[i]),4) for i in [0,16,38,47,56,69,70,78,85,90,91,92,93]}
    }
    print(json.dumps(report,indent=2))

if __name__=='__main__':verify(Path(sys.argv[1] if len(sys.argv)>1 else 'plates'))
