'use strict';
const {execFileSync}=require('node:child_process');
function health(){
  if(process.platform!=='darwin')return {ok:true,line:'Power status is macOS only'};
  const read=flag=>execFileSync('/usr/bin/pmset',['-g',flag],{encoding:'utf8',timeout:4500});
  const battery=read('batt'),thermal=read('therm');
  const percent=Number(battery.match(/(\d+)%/)?.[1]||0);
  const ac=battery.includes("from 'AC Power'");
  const warning=thermal.split('\n').filter(l=>l.trim()&&!l.includes('No ')&&/warning|limit/i.test(l))
    .filter(l=>!/Warning_Level\s*=\s*0|Limit\s*=\s*100/i.test(l));
  return {ok:(ac||percent>35)&&warning.length===0,line:[ac?'AC':'Battery',percent+'%',warning.join(' ')||'No thermal warning'].join(' · ')};
}
async function checkHost(){
  let h=health();
  if(h.ok){console.log(h.line);return;}
  while(!h.ok){console.log('PAUSED',h.line);await new Promise(r=>setTimeout(r,15000));h=health();}
  console.log('Resuming',h.line);
}
module.exports={health,checkHost};
