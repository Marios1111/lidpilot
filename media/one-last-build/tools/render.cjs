'use strict';
// A file-only driver. No web server or remote requests. The page sees the
// same artwork for static checks and final exports, one frame at a time.
const fs=require('node:fs');
const path=require('node:path');
const {pathToFileURL}=require('node:url');
const {spawn}=require('node:child_process');
const {requireNew,exportMovie}=require('./output.cjs');
const {createHash}=require('node:crypto');
const root=path.resolve(__dirname,'..');
const deps=process.env.LIDPILOT_NODE_LIBS;
const {chromium}=deps?require(path.join(deps,'playwright')):require('playwright');
const chrome=process.env.CHROME || '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
const fps=25, frames=675;
const args=process.argv.slice(2);
const take=(key,fallback)=>{const i=args.indexOf(key);if(i<0)return fallback;
  if(!args[i+1])throw Error('Missing '+key);return args.splice(i,2)[1]};
const mode=args.shift();
const proof=take('--plates','masters');
const scale=Number(take('--scale',mode==='master'?'2':'1'));
const out=take('--out',mode==='stills'?'review/frames':'output');
const dest=path.resolve(root,out);
if(!['review','output'].includes(path.relative(root,dest).split(path.sep)[0]))throw Error('Keep results under review/ or output/.');
if(!['stills','preview','master','events'].includes(mode)) throw Error('Run stills [--plates study|poses|masters] [--out review/list] <seconds…>, events, preview or master.');
if(!['study','poses','masters'].includes(proof))throw Error('Unrecognized plate set');
if(![.5,1,2].includes(scale))throw Error('Use 0.5x, 1x or 2x.');
const movie=['preview','master'].includes(mode);
if(movie&&(args.length||proof!=='masters'||scale!==(mode==='master'?2:1)))throw Error('Video requires all master plates and the native output size.');
const times=args.map(Number);
if(mode==='stills'&&(!times.length||times.some(n=>!Number.isFinite(n)||n<0||n>=27)))throw Error('Still timestamps must be between 0 and 26.999.');
const poseList=[0,38,70,93];
const plateDir=path.join(root,'blender',proof==='study'?'previews':'plates');
const platePath=i=>path.join(plateDir,i==='front'?'front.png':'side-'+String(i).padStart(3,'0')+'.png');
if(movie)for (const i of ['front',...Array.from({length:94},(_,n)=>n)]){
  const file=platePath(i);if(!fs.existsSync(file))throw Error('Missing '+file);
  const bytes=fs.readFileSync(file);
  if(bytes.readUInt32BE(16)!==3840||bytes.readUInt32BE(20)!==2160||bytes[25]!==6||bytes.subarray(-8,-4).toString()!=='IEND')
    throw Error('Expected finished 3840 × 2160 RGBA plate '+file);
}
const fileURI=pathToFileURL(path.join(root,'index.html'));
fileURI.searchParams.set('t',String(mode==='stills'?times[0]:mode==='events'?6:0));
fileURI.searchParams.set('scale',String(scale));
if(proof!=='masters')fileURI.searchParams.set('study',poseList.join(','));
fs.mkdirSync(dest,{recursive:true});
const label=mode==='master'?'LidPilot-4K-silent':'LidPilot-1080p-silent';
const file=path.join(dest,label+'.mp4');
const events=path.join(dest,'events.json');
const stills=times.map(t=>path.join(dest,t.toFixed(2).padStart(5,'0')+'.png'));
if(movie)requireNew(file);
if(movie||mode==='events')requireNew(events);
if(mode==='stills'){
  if(new Set(stills).size!==times.length)throw Error('Two timestamps resolve to the same still name.');
  stills.forEach(requireNew);
}
const loadFrame=async(page,t,type='png')=>{
  const data=await page.evaluate(async({t,type})=>{
    await window.renderAt(t);
    return document.getElementById('c').toDataURL('image/'+type,.97).split(',')[1];
  },{t,type});
  return Buffer.from(data,'base64');
};
const {checkHost}=require('./host.cjs');
const save=async(page,fail,temp)=>{
  await checkHost();
  const ff=spawn('ffmpeg',['-hide_banner','-loglevel','error','-nostdin','-n','-threads','1','-filter_threads','1','-f','image2pipe','-c:v','png',
    '-framerate',String(fps),'-i','pipe:0','-an','-map','0:v:0','-sws_flags','accurate_rnd+full_chroma_int',
    '-vf','scale=iw:ih:out_color_matrix=bt709:out_range=tv,format=yuv420p,setsar=1,setparams=range=tv:color_primaries=bt709:color_trc=bt709:colorspace=bt709',
    '-c:v','libx264','-preset',mode==='master'?'medium':'fast','-threads','2','-crf',mode==='master'?'15':'16',
    '-pix_fmt','yuv420p','-colorspace','bt709','-color_primaries','bt709','-color_trc','bt709','-color_range','tv',
    '-movflags','+faststart','-frames:v',String(frames),temp],{stdio:['pipe','ignore','pipe']});
  let error='';ff.stderr.on('data',d=>error+=d);
  ff.stdin.on('error',e=>error+=e.message);
  ff.on('error',e=>error+=e.message);
  const closed=new Promise(resolve=>ff.once('close',resolve));
  try{
    const start=Date.now();
    for(let i=0;i<frames;i++){
      if(i&&i%100===0)await checkHost();
      if(fail.length)throw Error(fail.join('\n'));
      const b=await loadFrame(page,i/fps);
      if(ff.exitCode!==null||ff.stdin.destroyed)throw Error('Encoder exited '+error);
      await new Promise((resolve,reject)=>ff.stdin.write(b,e=>e?reject(e):resolve()));
      if(i%50===0||i+1===frames)console.log(i+1+'/'+frames,'frames',Math.round((Date.now()-start)/1000)+'s');
    }
    ff.stdin.end();const code=await closed;
    if(code!==0||error)throw Error('ffmpeg '+code+': '+error);
    if(fail.length)throw Error(fail.join('\n'));
  }finally{
    if(ff.exitCode===null&&ff.signalCode===null)ff.kill('SIGTERM');
    await closed;
  }
};
(async()=>{
  const browser=await chromium.launch({executablePath:chrome,headless:true,chromiumSandbox:true,timeout:18000,
    args:['--disable-background-networking','--disable-sync','--disable-component-update','--no-default-browser-check',
    '--no-first-run','--disable-extensions','--host-resolver-rules=MAP * ~NOTFOUND','--disable-quic','--disable-breakpad',
    '--disable-crash-reporter','--no-pings','--mute-audio','--disable-gpu','--force-color-profile=srgb']});
  try{
    const c=await browser.newContext({offline:true,serviceWorkers:'block',acceptDownloads:false,viewport:{width:980,height:560},deviceScaleFactor:1});
    const p=await c.newPage(),fail=[];
    p.on('pageerror',e=>fail.push(e.message.slice(0,200)));
    p.on('request',req=>{if(!/^(?:file|data):/.test(req.url()))fail.push('Unexpected request')});
    p.on('console',msg=>{if(msg.type()==='error')fail.push(msg.text().slice(0,160))});
    await p.exposeFunction('localPicture',async relative=>{
      if(!/^(?:assets\/(?:icon-light|product-[a-z-]+)|blender\/plates\/(?:front|side-\d{3}))\.png$/.test(relative))throw Error('Unexpected image name');
      const where=relative.startsWith('blender/')?path.join(plateDir,path.basename(relative)):path.join(root,relative);
      const data=await fs.promises.readFile(where);
      return 'data:image/png;base64,'+data.toString('base64');
    });
    await p.goto(fileURI.href,{waitUntil:'load'});
    const info=await p.evaluate(async()=>{
      await window.ready;
      const canvas=document.getElementById('c');
      return {duration:window.TOTAL,width:canvas.width,height:canvas.height,events:window.EVENTS};
    });
    if(fail.length)throw Error(fail.join('\n'));
    if(info.duration*fps!==frames||info.width!==1920*scale||info.height!==1080*scale)throw Error('Invalid timeline '+JSON.stringify(info));
    if(mode==='events'||movie)fs.writeFileSync(events,JSON.stringify(info.events,null,2)+'\n',{flag:'wx'});
    if(movie)await exportMovie(file,temp=>save(p,fail,temp));
    if(mode==='stills'){
      for(const [index,t] of times.entries()){const b=await loadFrame(p,t);
        const file=stills[index];
        if(fail.length)throw Error(fail.join('\n'));
        fs.writeFileSync(file,b,{flag:'wx'});console.log(path.relative(root,file),createHash('sha256').update(b).digest('hex').slice(0,12));
      }
    }
    await c.close();
  }finally{await browser.close();}
})().catch(err=>{console.error(err.stack?.slice(0,2300)||err.message);process.exitCode=1;});
