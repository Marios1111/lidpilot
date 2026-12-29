'use strict';
// A 1600 × 900 composition follows the approved art board. One output pixel
// grid for all layers, including the notebook, native captures and type.
const query = new URLSearchParams(location.search);
const W = 1600, H = 900, FPS = 25, FULL = 675;
const total = FULL / FPS;
const canvas = document.getElementById('c');
const density = Number(query.get('scale') || 1) * 1.2;
canvas.width = Math.round(density * W);
canvas.height = Math.round(density * H);
const ctx = canvas.getContext('2d',{alpha:false,willReadFrequently:true,colorSpace:'srgb'});
const T = Object.freeze({
  shots: [0, 3.5, 8, 13.5, 18.5, 23.5, 27],
  open: [-.53,2.38], through: [2.28,3.69],
  timerReveal: [3.27,4.35], timerHeadline: [3.55,7.23], footnote:[4.11,7.46],
  toAgent: [7.28,8.94], scroll: [7.56,8.63], agentTitle:[8.13,12.76],
  agentSubtitle:[8.78,12.61], switchOn:[10.26,10.64],
  toActive:[12.77,14.55], greet:[13.40,13.93], dark:[14.39,15.24],
  findBezel:[14.46,17.92], edge:[17.59,18.33],
  sideFirst:463, sideStop:93, sideTravel:[17.59,19.90],
  seam:[22.14,23.93], seaReveal:[23.11,23.97], glint:[23.36,24.53],
  icon:[23.62,24.47], brand:[23.96,27.5], address:[24.29,27.5],
  dusk:[20.9,25.89]
});
window.TOTAL = total;
window.EVENTS = [
  {name:'Opening on the coast',t:0},
  {name:'Through the notebook',t:T.through[0]},
  {name:'Manual timer',t:3.5},
  {name:'Agent Tasks',t:8},
  {name:'Monitoring on',t:T.switchOn[0]},
  {name:'Active local task',t:13.5},
  {name:'At the hinge',t:18.5},
  {name:'Lid meets the base',t:(T.sideFirst+T.sideStop)/FPS},
  {name:'The evening coast',t:23.5},
  {name:'lidpilot.app',t:T.address[0]}
];
const rad = Math.PI / 180;
const clamp = (x,lo=0,hi=1) => Math.min(hi,Math.max(lo,x));
const lerp = (a,b,f) => a+(b-a)*f;
const prog = (v,a,b) => clamp((v-a)/(b-a));
const ease = p => p*p*(3-2*p);
const smooth = (t,a,b) => ease(prog(t,a,b));
const quint = p=>p*p*p*(10+p*(-15+6*p));
const glide = (t,a,b) => quint(prog(t,a,b));
const settle = (t,a,b) => 1-(1-prog(t,a,b))**3;
const move = (t,pair) => smooth(t,...pair);
const lerpList=(a,b,f)=>a.map((v,i)=>lerp(v,b[i],f));
const pathBox=(x,y,w,h,r)=>{const p=new Path2D();p.roundRect(x,y,w,h,r);return p};
function linear(x0,y0,x1,y1,stops){
  const g=ctx.createLinearGradient(x0,y0,x1,y1);
  for (const [at,color] of stops) g.addColorStop(at,color);
  return g;
}
function ellipse(x,y,rx,ry,c,alpha=1) {
  ctx.save();ctx.globalAlpha*=alpha;ctx.fillStyle=c;
  ctx.beginPath();ctx.ellipse(x,y,rx,ry,0,0,Math.PI*2);ctx.fill();ctx.restore();
}
function bloom(x,y,rx,ry,color,strength,fall=.4) {
  ctx.save();ctx.translate(x,y);ctx.scale(rx,ry);
  const g=ctx.createRadialGradient(0,0,0,0,0,1);
  g.addColorStop(0,color);g.addColorStop(fall,color+'65');g.addColorStop(1,color+'00');
  ctx.globalAlpha*=strength;ctx.fillStyle=g;ctx.fillRect(-1,-1,2,2);ctx.restore();
}
function band(x,y,w,h,color,alpha=1) {
  ctx.save();ctx.globalAlpha*=alpha;ctx.fillStyle=color;ctx.fillRect(x,y,w,h);ctx.restore();
}
const hex = (rgb,a) => rgb+Math.round(clamp(a)*255).toString(16).padStart(2,'0');
const mixColor = (a,b,k) => {
  if (k===0 || a===b) return a;
  if (k===1) return b;
  let out='#';
  for(let i=1;i<7;i+=2)
    out+=Math.round(lerp(parseInt(a.slice(i,i+2),16),parseInt(b.slice(i,i+2),16),k)).toString(16).padStart(2,'0');
  return out;
};
const media = Object.create(null);
const plates = new Map();
async function load(path) {
  const img = new Image();
  img.src=window.localPicture ? await window.localPicture(path) : path;
  try { await img.decode(); } catch(e) { throw new Error('Unable to decode '+path+': '+e.message); }
  return img;
}
async function plate(id) {
  if (plates.has(id)) return plates.get(id);
  const img=await load('blender/plates/'+id+'.png');
  const ratio=img.width/img.height;
  if (Math.abs(ratio-16/9)>.001) throw Error('Wrong plate aspect ratio '+id);
  if (!query.has('study') && (img.width!==3840||img.height!==2160)) throw Error('Expected UHD plate '+id);
  plates.set(id,img);
  if (plates.size>4) plates.delete(plates.keys().next().value);
  return img;
}
function sideID(t){
  let i=clamp(Math.round(t*FPS)-T.sideFirst,0,T.sideStop);
  if(query.has('study')){
    const frames=query.get('study').split(',').map(Number).filter(Number.isInteger);
    if(!frames.length) throw Error('At least one study frame is required');
    i=frames.reduce((a,b)=>Math.abs(i-a)<=Math.abs(i-b)?a:b);
  }
  return 'side-'+String(i).padStart(3,'0');
}
