'use strict';
// Preserve all forty paths of the website's coast. The same headlands,
// sail and tree silhouettes remain in world space throughout the film.
const shore = (() => {
  const {day, dusk} = window.COAST;
  const poses = [
    {view:[-75,-6,1750,740], sun:[841,458,101], disc:'#ffb678',halo:'#ffdfb4',
      sky:['#a4c4db','#cfdfeb','#f7dec5','#f9d6ad','#e6c6ae','#adbfc9'],
      ink:{...day,gull:'#385574',far:'#d9c9b9',ridge:'#a7bccb',light:'#ffce95',water:'#397398',surf:'#b0cfd3'}},
    {view:[-99,-120,1816,1025], sun:[848,496,120], disc:'#ffba86',halo:'#ffd9ab',
      sky:['#c1d9e8','#f4e3d3','#fbdbb5','#ffcf9c','#f0c798','#a7c7d7'],
      ink:{...day,far:'#e1bc9e',ridge:'#adb9be',high:'#758fa6',light:'#ffcd96',water:'#376586',surf:'#a6c8cf'}},
    {view:[-280,-45,1900,955], sun:[699,562,108], disc:'#ffcd84',halo:'#ffdfaa',
      sky:['#b1c8dd','#f3d9c7','#f7bd90','#f9b37e','#e39c77','#ad8b86'],
      ink:{...day,gull:'#3c5269',far:'#eab899',ridge:'#b3a5a4',high:'#868ba1',shade:'#59748a',light:'#ffd292',water:'#385c78',surf:'#8ba2b0',pine:'#102b40'}},
    {view:[-211,-76,1940,985], sun:[802,574,88], disc:'#ffd7a3',halo:'#ffc88c',
      sky:['#486783','#998b94','#cf9786','#ed9c71','#f8b884','#ffca91'],
      ink:{...dusk,cloud:'#f6caad',gull:'#37485d',far:'#c68f83',ridge:'#987e86',high:'#716d80',light:'#f0b091',shade:'#43536a',surf:'#966f6b',water:'#294b61',reflection:'#ffd4a2'}},
    {view:[-107,5,1794,725], sun:[821,461,75], disc:'#ffe5a0',halo:'#ffc46e',
      sky:['#405976','#c27f6c','#f3a166','#fcc283','#e9bb83','#364c5c'],
      ink:{...dusk,cloud:'#ffcd99',gull:'#48506a',far:'#d88872',ridge:'#a96a66',high:'#705670',light:'#fba070',shade:'#4b445a',bluff:'#383e55',cove:'#283551',point:'#1b3047',pine:'#0d2235',surf:'#cb8161',water:'#334960',reflection:'#ffcb7a',boat:'#ffe2ae'}},
    {view:[-72,216,1760,690], sun:[807,708,75], disc:'#ffd194',halo:'#ffa664',
      sky:['#0d253b','#1e415c','#294a68','#84636c','#eeab7b','#31405a'],
      ink:{...dusk,cloud:'#b2a1a1',gull:'#b8b8b8',far:'#775c67',ridge:'#574d62',high:'#42455a',light:'#a27971',surf:'#675163',reflection:'#ffc78b',water:'#18364f',boat:'#e7c7a6'}}
  ];
  const spans = [[2.3,3.98],[7.07,9.33],[12.72,15.78],[17.55,19.74],[20.97,24.39]];
  const paths = window.COAST.paths.map(({ink,opacity,path,tr,group},i)=>{
    const mat=new DOMMatrix();
    for(const [,op,args] of tr.matchAll(/([a-z]+)\(([^)]*)\)/g)){
      const [x,y]=args.trim().split(/[ ,]+/).map(Number);
      if(op==='translate')mat.translateSelf(x,y||0);
      if(op==='scale')mat.scaleSelf(x,y??x);
    }
    const p=new Path2D();p.addPath(new Path2D(path),mat);
    return {ink,opacity,p,group,i};
  });
  const stars=[[72,45,2,.61],[206,105,1.8,.7],[413,216,2.4,.69],[202,270,1.5,.9],[143,322,1.7,.58],[1424,183,2.8,.7],[1210,133,2.5,.57],[1324,287,1.2,.51],[1351,47,1.8,.4],[1145,57,1.6,.7],[1028,235,1.4,.75],[570,66,2,.7],[1340,425,1.9,.68],[312,150,1.9,.8],[1092,163,1.4,.4],[467,92,1.3,.55],[80,166,1.5,.6],[937,35,1.8,.62],[1516,67,1.4,.75],[714,46,1.9,.4],[289,396,1.8,.7],[569,308,1.4,.8],[1237,343,1.8,.4]];
  const positions=[0,.315,.585,.716,.838,1];
  function sample(t){
    const i=spans.findIndex(([a,b])=>t<=b);
    if(i===-1)return poses[5];
    const a=poses[i],b=poses[i+1],u=glide(t,...spans[i]);
    if(u===0)return a;
    const ink={};for(const k in a.ink)ink[k]=mixColor(a.ink[k],b.ink[k],u);
    return {ink,view:lerpList(a.view,b.view,u),sun:lerpList(a.sun,b.sun,u),
      sky:a.sky.map((v,j)=>mixColor(v,b.sky[j],u)),disc:mixColor(a.disc,b.disc,u),halo:mixColor(a.halo,b.halo,u)};
  }
  function sunPosition(t,pose=sample(t)){
    const [x,y,r]=pose.sun;
    return [x+3.1*Math.sin(t*.43),y+9*(t/27-.45)+12*smooth(t,19.9,22.17)+14*smooth(t,24.65,27),r];
  }
  function gulls(t,ink){
    const x=155+t*11.7-207*glide(t,12.43,15.84)-91*glide(t,21.1,24.58);
    const y=215+15*Math.sin(t*.51)-108*glide(t,6.35,8.15)+108*glide(t,13.62,15.51)+156*smooth(t,21.2,25.8);
    ctx.save();ctx.translate(x,y);
    ctx.strokeStyle=ink;ctx.lineCap='round';ctx.globalAlpha*=.82;
    for(const [i,[ox,oy,s,a]] of [[0,0,1,-.28],[56,24,.87,-.25],[-39,32,.7,-.14]].entries()){
      // Joints stay fixed at the breast. The outer wing rolls a little
      // behind the inner joint on each of the two short flaps.
      const beat=t*4.4+i*1.6, drift=t*.84+i*1.77;
      const flex=Math.sin(beat)*Math.pow(.5+.5*Math.cos(t*1.8+i*2.7),2);
      const tip=Math.sin(beat-.52)*Math.pow(.5+.5*Math.cos(t*1.8+i*2.7),2);
      ctx.save();ctx.translate(ox+2.4*Math.cos(drift),oy+3.35*Math.sin(drift));ctx.rotate(a+.058*Math.sin(drift));ctx.scale(s,s);
      ctx.lineWidth=2;ctx.beginPath();ctx.moveTo(-17,-5.7+6*tip);
      ctx.quadraticCurveTo(-7,-8.2+3.5*flex,0,0);ctx.quadraticCurveTo(6,-8.2+3.4*flex,18,-6+6.6*tip);ctx.stroke();ctx.restore();
    }
    ctx.restore();
  }
  function paint(t){
    const p=sample(t), ink=p.ink;
    const [x,y,w,h]=p.view, [sx,sy,sr]=sunPosition(t,p);
    const horizon=y+673*h/820;
    band(0,0,W,H,linear(0,0,0,H,positions.map((v,i)=>[v,p.sky[i]])));
    const night=smooth(t,22,25);
    if(night)for(const [i,[cx,cy,r,o]]of stars.entries())
      ellipse(cx,cy,r,r,'#ffefdb',night*o*(.8+.16*Math.sin(.82*t+1.6*i)));
    bloom(sx,sy,sr*3.1,sr*2.7,p.halo,.85,.39);
    ellipse(sx,sy,sr,sr,linear(0,sy-sr,0,sy+sr,[[0,mixColor(p.disc,'#fffce7',.11)],[1,p.disc]]));
    band(0,y+h-.75,W,Math.max(1,H-y-h+2),ink.pine);
    gulls(t,ink.gull);
    ctx.save();ctx.translate(x,y);ctx.scale(w/1680,h/820);
    const paint = {
      ...ink,
      tide:linear(0,673,0,820,[[0,ink.surf],[.36,ink.water],[1,ink.point]]),
      swell:linear(0,0,1680,0,[[0,hex(ink.bluff,.7)],[.35,hex(ink.surf,0)],[.6,hex(ink.point,.1)],[.85,hex(ink.point,.8)]])
    };
    for(const {ink:name,p:shape,opacity,group,i} of paths){
      ctx.save();ctx.globalAlpha*=opacity;
      if(name==='cloud'){
        const lower=i<2;
        ctx.translate(lower?4.7*t+156*glide(t,20.5,24.8):-2.6*t,lower?3*Math.sin(t*.29):2*Math.cos(t*.56));
      }else if(group==='sail'){
        ctx.translate(686,699);ctx.translate(1.9*Math.sin(t*.91),1.25*Math.sin(t*1.85));
        ctx.rotate(.021*Math.sin(t*1.44+.63));ctx.translate(-686,-699);
      }else if(group==='ripple'){
        const lit=name==='reflection';
        const amp=lit?9.5:5.7,phase=t*(lit?1.32:.79)+i*2.1;
        const aim=lit?((sx-x)*1680/w-882):0;
        if(lit)ctx.globalAlpha*=1-.76*smooth(t,3.55,4.14)*(1-smooth(t,7.63,8.16));
        ctx.translate(aim+amp*Math.sin(phase),.82*Math.cos(phase*1.3));
        ctx.globalAlpha*=.9+.10*Math.sin(phase);
      }
      ctx.fillStyle=paint[name];ctx.fill(shape);ctx.restore();
    }
    ctx.restore();return {horizon,sx,sy,sr};
  }
  return {paint,sunPosition};
})();
