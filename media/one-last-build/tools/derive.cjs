'use strict';
// A single generation from the picture master, with no soundtrack.
const fs=require('node:fs');
const path=require('node:path');
const {spawn}=require('node:child_process');
const {once}=require('node:events');
const {exportMovie}=require('./output.cjs');
const {health,checkHost}=require('./host.cjs');
const root=path.resolve(__dirname,'..');
const folder=path.resolve(root,process.argv[2]||'output/final');
if(!folder.startsWith(root+path.sep))throw Error('Expected an output folder in the production tree.');
const master=path.join(folder,'LidPilot-4K-silent.mp4');
const final=path.join(folder,'LidPilot-1080p-silent.mp4');
if(!fs.existsSync(master)||fs.existsSync(final))throw Error('A new preview requires the master and a free output path.');
exportMovie(final,async (part)=>{
  await checkHost();
  const ff=spawn('ffmpeg',['-hide_banner','-loglevel','error','-nostdin','-n','-threads','1','-filter_threads','1','-i',master,
    '-map','0:v:0','-an','-sn','-dn','-vf','scale=1920:1080:flags=lanczos+accurate_rnd:in_color_matrix=bt709:out_color_matrix=bt709:out_range=tv,format=yuv420p,setsar=1,setparams=range=tv:color_primaries=bt709:color_trc=bt709:colorspace=bt709',
    '-c:v','libx264','-preset','fast','-threads','2','-crf','15','-color_range','tv','-colorspace','bt709','-color_primaries','bt709','-color_trc','bt709',
    '-fps_mode','passthrough','-movflags','+faststart',part],{stdio:['ignore','ignore','inherit']});
  let paused=false,watchError;
  const timer=setInterval(()=>{
    try{
      const h=health();
      if(h.ok===paused){
        ff.kill(h.ok?'SIGCONT':'SIGSTOP');
        paused=!h.ok;
        console.log(paused?'PAUSED':'RESUMING',h.line);
      }
    }catch(error){watchError=error;if(paused)ff.kill('SIGCONT');ff.kill('SIGTERM');}
  },7000);
  try{
    const [exit]=await once(ff,'close');
    if(watchError)throw watchError;
    if(exit!==0)throw Error('Preview encode failed '+exit);
  }finally{clearInterval(timer);}
}).catch(err=>{console.error(err.message);process.exitCode=1;});
