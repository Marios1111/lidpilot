"""Decode the exported silent film and check every frame plus six source holds."""
from pathlib import Path
import json
import subprocess as sp
import sys
import hashlib

if not __debug__:
    raise SystemExit("Film verification requires assertions. Run Python without -O or -OO.")

import numpy as np
from PIL import Image, ImageDraw, ImageFont

root=Path(__file__).resolve().parents[1]
def verify(src):
    src=(root/src).resolve()
    assert src.is_relative_to(root) and src.is_file()
    out=root/'review'
    out.mkdir(exist_ok=True)
    report=out/(src.parent.name+'-'+src.stem)
    probe=json.loads(sp.check_output(['ffprobe','-v','error','-threads','1','-select_streams','v:0',
      '-show_entries','stream=codec_name,width,height,avg_frame_rate,duration,nb_frames,pix_fmt,color_space,color_transfer,color_primaries:frame=best_effort_timestamp_time',
      '-print_format','json',str(src)]))
    tracks=json.loads(sp.check_output(['ffprobe','-v','error','-show_entries','stream=codec_type','-print_format','json',str(src)]))['streams']
    assert tracks==[{'codec_type':'video'}],tracks
    v=probe['streams'][0]
    assert v['codec_name']=='h264' and v['pix_fmt']=='yuv420p' and v['avg_frame_rate']=='25/1'
    assert v['color_space']==v['color_transfer']==v['color_primaries']=='bt709'
    assert int(v['nb_frames'])==675 and abs(float(v['duration'])-27)<1e-5
    assert (v['width'],v['height'])==((3840,2160) if '4K' in src.name else (1920,1080))
    stamps=np.array([float(f['best_effort_timestamp_time']) for f in probe['frames']])
    assert len(stamps)==675 and np.max(np.abs(stamps-np.arange(675)/25))<1e-5
    width,height=480,270
    shot=[1.48,5.64,11.56,15.80,20.04,25.56]
    compare={round(t*25):out/'references'/f'{t:05.2f}.png' for t in shot}
    heading=[0,37,69,75,79,85,96,108,140,183,198,202,214,238,261,283,333,344,360,374,406,438,448,454,463,473,489,501,521,536,546,556,565,582,590,608,625,650,674]
    changes=[]
    saved={}
    errors={}
    repeated=[]
    low_detail=[]
    last=None
    hashes={}
    fingerprints=[]
    with sp.Popen(['ffmpeg','-hide_banner','-v','error','-nostdin','-threads','1','-filter_threads','1','-i',str(src),'-an',
      '-vf',f'scale={width}:{height}:flags=area:in_color_matrix=bt709,format=rgb24','-fps_mode','passthrough',
      '-threads','1','-f','rawvideo','-'],stdout=sp.PIPE) as pipe:
        for i in range(675):
            raw=pipe.stdout.read(width*height*3)
            assert len(raw)==width*height*3,(i,len(raw))
            frame=np.frombuffer(raw,np.uint8).reshape((height,width,3))
            fingerprint=hashlib.sha256(raw).digest()
            if fingerprint in hashes: repeated.append((i,hashes[fingerprint]))
            hashes[fingerprint]=i
            if frame.std()<7: low_detail.append(i)
            if i in heading: saved[i]=Image.fromarray(frame)
            fingerprints.append(frame[::5,::5].copy())
            if i in compare:
                ref=np.asarray(Image.open(compare[i]).convert('RGB').resize((width,height),Image.Resampling.LANCZOS))
                errors[i]=round(float(np.abs(ref.astype(np.int16)-frame).mean()),4)
            if last is not None:changes.append(float(np.abs(frame.astype(np.int16)-last).mean()))
            last=frame
        assert not pipe.stdout.read(1) and pipe.wait()==0
    peaks=np.argsort(np.asarray(changes))[::-1][:12]
    result={'file':src.name,'tracks':tracks,'video':v,'frames_checked':len(stamps),
            'all_timestamps_exact_25fps':True,'duplicate_downsampled_frames':repeated,
            'low_detail_frames':low_detail,'mean_abs_rgb_difference_vs_source_out_of_255':errors,
            'largest_successive_changes':[(round((i+1)/25,2),round(changes[i],2)) for i in peaks]}
    report.with_suffix('.json').write_text(json.dumps(result,indent=2)+'\n')
    print(json.dumps(result))
    try:font=ImageFont.truetype('/System/Library/Fonts/Supplemental/Arial.ttf',15)
    except OSError:font=ImageFont.load_default()
    for n in range(0,len(heading),15):
        frames=heading[n:n+15]
        sheet=Image.new('RGB',(3*(width+8)+8,((len(frames)+2)//3)*(height+32)+6),'#0c2235')
        draw=ImageDraw.Draw(sheet)
        for j,k in enumerate(frames):
            x=8+(j%3)*(width+8);y=6+(j//3)*(height+32)
            sheet.paste(saved[k],(x,y));draw.text((x+1,y+height+3),f'{k/25:.2f} s',fill='#e2eef8',font=font)
        sheet.save(str(report)+f'-{n//15+1}.jpg',quality=93,subsampling=0)
    assert not repeated and not low_detail
    assert len(errors)==6 and max(errors.values())<4, errors
    return np.asarray(fingerprints)

if __name__=='__main__':
    args=sys.argv[1:]
    if len(args) not in [1,2]: raise SystemExit('Pass the master path and, optionally, the HD review path')
    primary=verify(args[0])
    if len(args)==2:
        secondary=verify(args[1])
        diff=np.abs(primary.astype(np.int16)-secondary).mean(axis=(1,2,3))
        comparison={'frames':len(diff),'common_grid':'96x54 RGB per frame after area reduction to 480x270',
            'mean_error_out_of_255':round(float(diff.mean()),4),'max_frame_mean_error_out_of_255':round(float(diff.max()),4),
            'peak_frame_index':int(diff.argmax())}
        print(json.dumps(comparison))
        (root/'review'/'master-to-preview.json').write_text(json.dumps(comparison,indent=2)+'\n')
        assert len(diff)==675 and float(diff.max())<4
