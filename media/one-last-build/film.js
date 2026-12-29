'use strict';
// Art, including the moving horizon, is rendered underneath the optical
// aperture. The Blender notebook plates provide all hardware geometry.
const assets = {
  icon:'icon-light',
  manual:'product-keep-mac-running',
  connected:'product-agent-connected-off',
  ready:'product-agent-ready',
  active:'product-agent-working',
  dark:'product-agent-working-dark'
};
const wood = Array.from({length:112},(_,i)=>[
  (i*203.41)%1960-330,(i*71.647)%240,23+(i*79)%471,i%2,i%5,i%3
]);
const desk = (() => {
  function surface(side,t){
    const y=side?682:674, tint=side?'#f4af6f':'#ffeed1';
    const fill=linear(0,y,0,900,side
      ? [[0,'#806051'],[.11,'#47404a'],[.42,'#293848'],[1,'#0b2132']]
      : [[0,'#ac9687'],[.09,'#efd7ba'],[.46,'#d3c4b3'],[1,'#9b9ba0']]);
    band(-1000,y,3600,1100,fill);
    ctx.save();ctx.beginPath();ctx.rect(-1000,y,3600,1100);ctx.clip();
    bloom(846+18*Math.sin(t*.21),y+46,785,177,tint,side?.48:.76);
    band(-1000,y,3600,2.1,tint,.58);
    for(const [x,dy,length,odd,d,a] of wood){
      band(x,y+dy,length,.5+a*.38,odd?'#0c2032':tint,.017+d*.014);
    }
    ctx.restore();
    // Broad penumbra, a narrow body shadow and the two points of contact.
    if(side){
      bloom(803,744,769,54,'#071929',.73,.62);
      bloom(802,732,670,20,'#030e18',.92,.74);
      for(const x of [304.34,1301.655])bloom(x,729.0,82,6,'#010a12',.95,.72);
    }else{
      bloom(802,791,563,53,'#192938',.59,.66);
      bloom(801,795,498,20,'#0e1e2b',.69,.81);
      for(const x of [421.3,1178.7])bloom(x,795,79,6,'#071421',.74,.64);
    }
  }
  function opening(t,front){
    const push=glide(t,...T.through),idle=smooth(t,-.85,3.8);
    const s=(.963+.068*idle)/(1-.685*push);
    ctx.save();ctx.translate(800,445);ctx.scale(s,s);ctx.translate(-800,-445);
    surface(false,t);
    ctx.save();ctx.clip(pathBox(442,242,716,398,13));
    // A very light grazing reflection gives the glass an edge without
    // displacing the matching distant ridgeline and its sail.
    const soft=1-smooth(t,2.27,3.37);
    if(soft>0){
      band(442,242,716,398,linear(444,242,1149,631,
        [[0,'#fbf8ef45'],[.34,'#ffffff11'],[.6,'#ffffff00'],[1,'#3450641f']]),soft);
    }
    ctx.restore();
    ctx.drawImage(front,0,0,W,H);ctx.restore();
  }
  function side(t,image,sea){
    // The first edge we see already is the 3D lid. As the viewer passes
    // the display, that same physical edge leads us to the hinge. No wipe.
    const enter=glide(t,...T.sideTravel),leave=glide(t,...T.seam);
    const k=move(t,T.seaReveal);
    const mag=lerp(2.40,1,enter)+leave*.61;
    const turn=29.93*(1-glide(t,17.57,18.41))*rad;
    const pivotX=lerp(-696,224.018,glide(t,17.77,19.32));
    const pivotY=lerp(985-108*move(t,T.findBezel),637.72,glide(t,17.98,19.11));
    const seamY=lerp(651.849,sea.horizon+2,leave);
    const atTop=seamY-30.5*mag;
    if(k<1){
      ctx.save();
      const cut=lerp(930,atTop-9,k);
      ctx.beginPath();ctx.rect(0,0,W,cut);ctx.clip();
      if(t<20){
        ctx.translate(pivotX,pivotY);ctx.rotate(turn);ctx.scale(mag,mag);ctx.translate(-224.018,-637.72);
      }else{
        ctx.translate(800,seamY);ctx.scale(mag,mag);ctx.translate(-800,-651.849);
      }
      surface(true,t);
      ctx.drawImage(image,0,0,W,H);ctx.restore();
    }
    if(t>T.glint[0]&&t<T.glint[1]){
      const light=smooth(t,T.glint[0],23.76)*(1-smooth(t,23.89,T.glint[1]));
      const span=lerp(935,117,glide(t,23.69,T.glint[1]));
      const y=lerp(seamY,sea.horizon+2,smooth(t,23.74,24.26));
      bloom(807,y,span,5.7,'#ffd3a0',light*.62,.77);
      band(800-span,y-1.1,span*2,2.2,linear(800-span,0,800+span,0,
        [[0,'#ffb67900'],[.34,'#ffd8a1'],[.56,'#ffe9b3'],[1,'#ffb67900']]),light*.85);
    }
  }
  return {opening,side};
})();
function panelScene(t){
  const track=glide(t,...T.edge);
  nativePanel.paint(t,-732*track);
  titles.timer(t);titles.agent(t);
}
async function renderAt(time){
  const t=clamp(Number(time),0,total-1/FPS);
  if(!Number.isFinite(t))throw Error('Provide a finite time');
  const first=t<T.through[1], side=t>T.findBezel[0]&&t<T.seaReveal[1];
  const book=first?await plate('front'):side?await plate(sideID(t)):null;
  ctx.setTransform(density,0,0,density,0,0);
  ctx.globalAlpha=1;ctx.filter='none';ctx.imageSmoothingEnabled=true;ctx.imageSmoothingQuality='high';
  const sea=shore.paint(t);
  if(first)desk.opening(t,book);
  if(t<3.41)titles.open(t);
  if(side)desk.side(t,book,sea);
  if(t>=T.timerReveal[0]&&t<T.edge[1])panelScene(t);
  if(t>=T.icon[0])titles.end(t);
}
window.renderAt=renderAt;
window.ready=(async()=>{
  for(const [key,file]of Object.entries(assets))media[key]=await load('assets/'+file+'.png');
  await document.fonts.ready;
  await renderAt(Number(query.get('t')||0));
  return true;
})();
