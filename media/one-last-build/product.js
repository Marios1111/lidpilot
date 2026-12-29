'use strict';
// A single optical window travels down the real native panel. Crop coordinates
// use the same 500-point reference width in every captured native state.
const titles = (() => {
  function type(word,size,style) {
    ctx.font = style==='serif'
      ? 'italic 400 '+size+'px "Iowan Old Style", Palatino, Georgia, serif'
      : (style==='note'?490:600)+' '+size+'px -apple-system, BlinkMacSystemFont, system-ui, sans-serif';
    ctx.letterSpacing = (size*(style==='note'?-.014:style==='serif'?-.037:-.04))+'px';
    ctx.textAlign='left';ctx.textBaseline='alphabetic';
    return ctx.measureText(word).width;
  }
  function text(t,words,x,y,size,range,{italic=999,color='#102338',accent='#305972',style='sans',left=false,delay=0,stagger=.068,gap=.17,blur=7}={}){
    const start=range[0]+delay, end=range[1];
    if(t<start||t>end+1)return;
    const tokens=words.split(' ').map((word,i)=>{
      const face=i>=italic?'serif':style;
      return {word,face,width:type(word,size,face),i};
    });
    let cursor = left?x:x-(tokens.reduce((n,word)=>n+word.width,0)+size*gap*(tokens.length-1))*.5;
    for(const {word,face,width,i} of tokens){
      const inK=settle(t,start+i*stagger,start+i*stagger+.52);
      const outK=smooth(t,end+i*stagger,end+i*stagger+.38),vis=inK*(1-outK);
      if(vis>0){
        ctx.save();type(word,size,face);ctx.globalAlpha*=vis;
        const ink=face==='serif'?accent:color;
        ctx.fillStyle=linear(0,y-size*.4,0,y+size*.12,[[0,ink],[1,mixColor(ink,ink[1]==='f'?'#d9dce2':'#566e7f',.10)]]);
        if(vis<.996 && blur>0) ctx.filter='blur('+(blur*(1-vis)*density).toFixed(2)+'px)';
        ctx.fillText(word,cursor,y+size*.21*(1-inK-outK));ctx.restore();
      }
      cursor+=width+size*gap;
    }
  }
  function open(t){text(t,'One last build.',800,158,129,T.open,{italic:2});}
  function timer(t){
    text(t,'Keep your Mac awake.',800,171,106,T.timerHeadline,{italic:2});
    const opacity=smooth(t,T.footnote[0]-.23,T.footnote[0]+.20)*(1-smooth(t,T.footnote[1],T.footnote[1]+.41));
    if(opacity>0){
      band(0,690,W,210,linear(0,690,0,900,[[0,'#0c223700'],[.62,'#0d293ed1'],[1,'#0d293ed9']]),opacity);
      text(t,'Closed-lid use needs helper approval.',800,838,42,T.footnote,
        {color:'#fff6e8',style:'note',stagger:.034,blur:4,gap:.225});
    }
  }
  function agent(t){
    const x=94-6*smooth(t,8,13.3);
    text(t,'Or use',x,267,97,T.agentTitle,{left:true});
    text(t,'Agent Tasks.',x-4,371,99,T.agentTitle,{left:true,italic:0,delay:.14,accent:'#264e68'});
    const opts={color:'#213d55',left:true,style:'note',stagger:.035,gap:.222,blur:4};
    text(t,'Experimental for local',x+3,454,38,T.agentSubtitle,opts);
    text(t,'Codex and Claude Code tasks.',x+3,504,38,T.agentSubtitle,{...opts,delay:.13});
  }
  function end(t){
    const k=move(t,T.icon);
    if(k){
      ctx.save();ctx.globalAlpha=k;
      const s=lerp(254,270,settle(t,...T.icon));
      ctx.drawImage(media.icon,800-s/2,226-s/2+(1-k)*22,s,s);ctx.restore();
    }
    text(t,'LidPilot',800,462,142,T.brand,{color:'#fffaf1'});
    text(t,'lidpilot.app',800,562,65,T.address,{color:'#ffdfb5',style:'note',blur:4});
  }
  return {open,timer,agent,end};
})();

const nativePanel = (() => {
  // Native width, crop top, crop height. Adjacent states share the exact
  // switch baseline so the eye can stay on the control as the status changes.
  const source = {
    manual: [310,148], ready:[604,130], active:[640,159], dark:[640,159],
    connected:[547,104]
  };
  function artwork(key,dy=0,top=0,bottom=source[key][1],opacity=1){
    const image=media[key], [y,height]=source[key], px=image.width/500;
    if(bottom<=top||opacity<=0)return;
    ctx.save();ctx.globalAlpha*=opacity;
    ctx.drawImage(image,0,(y+top)*px,image.width,(bottom-top)*px,0,top+dy,500,bottom-top);
    ctx.restore();
  }
  function slot(top,bottom,fn){
    if(bottom<=top)return;ctx.save();ctx.beginPath();ctx.rect(-2,top,504,bottom-top);ctx.clip();fn();ctx.restore();
  }
  function switchState(u){
    if(u>=1){artwork('ready');return;}
    if(u<=0){artwork('connected');return;}
    // Compositing the native switch as a rigid moving thumb. It stays
    // inside its original track, and only source pixels are sampled.
    const [from]=source.connected, [to]=source.ready;
    const n=media.connected.width/500;
    const px=(pic,x,y,w,h,dx,dy)=>ctx.drawImage(pic,x*n,y*n,w*n,h*n,dx,dy,w,h);
    artwork('connected',0,0,45);
    px(media.ready,410,to+10,25,36,410,10);
    // The switches use the same native size. Preserve the empty track from
    // both actual states and translate the whole captured macOS thumb.
    ctx.drawImage(media.ready,432*n,(to+11)*n,1*n,34*n,435,11,22,34);
    const shift=18.9*u;
    ctx.save();ctx.clip(pathBox(417.75+shift,16.35,37.8,24.6,12.3));
    px(media.connected,417,from+15,39,28,417+shift,15);ctx.restore();
    const out=smooth(u,0,.49),incoming=smooth(u,.32,1);
    slot(45,180,()=>{
      if(out<1)artwork('connected',-6*out,45,104,1-out);
      if(incoming>0)artwork('ready',8*(1-incoming),45,130,incoming);
    });
  }
  function activeState(t,k){
    if(k<=0){artwork('ready');return;}
    const night=move(t,T.dark);
    if(k>=1){
      if(night===1){artwork('dark');return;}
      artwork('active');
      if(night>0){
        // The coastal shadow passes over identical light/dark native layouts.
        // Each letter is always fully dark on light or light on dark.
        const top=lerp(230,-260,night);
        // Keep the penumbra narrow enough to retain contrast across fine text.
        for(const [dy,opacity] of [[-5,.08],[-3,.24],[-1,.48],[1,.74],[3,.87],[5,1]]){
          const y=top+dy;
          ctx.save();ctx.beginPath();
          ctx.moveTo(-2,y+168);
          ctx.bezierCurveTo(180,y+143,350,y+92,502,y-12);
          ctx.lineTo(502,480);ctx.lineTo(-2,480);ctx.closePath();ctx.clip();
          artwork('dark',0,0,159,opacity);ctx.restore();
        }
      }
      return;
    }
    artwork('ready',0,0,45);
    const out=smooth(k,0,.47),incoming=smooth(k,.32,.94);
    // Keep the shared header and Manage link attached while the rows between
    // them make space for the result. The status has its own short travel.
    slot(45,160,()=>{
      if(out<1)artwork('ready',-6*out,45,99,1-out);
      if(incoming>0)artwork('active',6*(1-incoming),45,127,incoming);
      artwork('ready',29*k,99,130);
    });
  }
  function paint(t,offsetY=0){
    if(t<T.timerReveal[0]||t>T.edge[1])return;
    const show=move(t,T.timerReveal), choose=glide(t,...T.toAgent), roll=glide(t,...T.scroll),
      on=move(t,T.switchOn), work=glide(t,...T.toActive), confirm=move(t,T.greet);
    const tilt=lerp(lerp(-2.20+.87*smooth(t,3.8,7.88),1.65-.67*smooth(t,8.75,13.33),choose),0,work);
    const cx=lerp(lerp(800,1095,choose),800,work);
    const activeWidth=1310+53*smooth(t,14.2,17.92);
    const width=lerp(lerp(1145+34*smooth(t,4.35,7.57),884+18*smooth(t,9,13),choose),activeWidth,work);
    const agentHeight=lerp(source.connected[1],source.ready[1],on);
    const nativeHeight=lerp(lerp(148,agentHeight,roll),159,confirm);
    const scale=width/500;
    const height=scale*nativeHeight;
    const cy=lerp(lerp(444,392,choose),392,work)+offsetY;
    const [sx,sy,sr]=shore.sunPosition(t);
    const q=1-show, x=lerp(sx,cx,show), y=lerp(sy,cy,show);
    const cw=lerp(sr*1.98,width,show),ch=lerp(sr*1.98,height,show);
    const edge=lerp(Math.min(cw,ch)*.5,width*.035,show);
    ctx.save();ctx.translate(x,y);ctx.rotate(tilt*show*rad);
    const mask=pathBox(-cw/2,-ch/2,cw,ch,edge);
    ctx.save();ctx.globalAlpha*=show;ctx.shadowColor='rgba(15,35,52,.28)';
    ctx.shadowBlur=42*density;ctx.shadowOffsetY=20*density;
    ctx.fillStyle='#182a37';ctx.fill(mask);ctx.restore();
    ctx.clip(mask);
    ctx.fillStyle='#f7f7f7';ctx.fillRect(-cw/2,-ch/2,cw,ch);
    const fit=show<1?Math.min(cw/width,ch/height):1;
    ctx.translate(-width*fit/2,-height*fit/2);ctx.scale(scale*fit,scale*fit);
    if(roll===0){artwork('manual');}
    else if(roll<1){
      const limit=nativeHeight*(1-roll);
      slot(-1,limit,()=>artwork('manual',limit-148));
      slot(limit,nativeHeight+1,()=>switchStateAt(limit,on));
      band(16,limit-1,468,1,'#dadada');
    }else if(t<T.greet[0]){switchState(on);}
    else {activeState(t,confirm);}
    if(q>0){
      ctx.fillStyle=mixColor('#ffbc85','#f7f7f7',smooth(show,.28,.69));
      ctx.globalAlpha*=1-smooth(show,.275,.84);ctx.fillRect(-1100,-1100,2700,2400);
    }
    ctx.restore();
  }
  function switchStateAt(y,k){ctx.save();ctx.translate(0,y);switchState(k);ctx.restore()}
  return {paint};
})();
