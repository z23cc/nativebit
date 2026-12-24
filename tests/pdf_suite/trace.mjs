import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { chromium } from '../../bench/web/node_modules/playwright/index.mjs';
const cases=JSON.parse(execFileSync('swift',['tests/pdf_suite/outline.swift']));
const source=readFileSync('platform/web/text_outlines.mjs','utf8');
const browser=await chromium.launch();
const page=await browser.newPage();
// Sample both directions with spacing <= 1/4096 em.
function points(path,scale){
  let at=0, prev, first;
  const take=()=>[path[at++]/scale,path[at++]/scale];
  const out=[];
  while(at<path.length){
    const op=path[at++];
    if(op===0){prev=first=take(); continue;}
    const controls=op===4?[prev,first]:[prev,...Array.from({length:op},take)];
    let longest=0;
    for(let i=1;i<controls.length;i++){
      longest=Math.max(longest,Math.hypot(controls[i][0]-controls[i-1][0],controls[i][1]-controls[i-1][1]));
    }
    const steps=Math.ceil(longest*(controls.length-1)*4096);
    for(let i=0;i<steps;i++){
      const t=i/steps;
      let p=controls;
      while(p.length>1)p=p.slice(1).map(([x,y],k)=>[p[k][0]*(1-t)+t*x,p[k][1]*(1-t)+t*y]);
      out.push(p[0]);
    }
    prev=controls.at(-1);
  }
  return out;
}
function distance(a,b){
  let worst=0;
  for(const [x,y] of a){
    let best=Infinity;
    for(let i=0;i<b.length;i++){
      const dx=x-b[i][0],dy=y-b[i][1];
      best=Math.min(best,dx*dx+dy*dy);
      if(best<=worst)break;
    }
    worst=Math.max(best,worst);
  }
  return Math.sqrt(worst);
}
try {
  for(const pdf of [false,true]){
    const values=await page.evaluate(async({cases,source,pdf})=>{
      const {connectOutlines}=await import(URL.createObjectURL(new Blob([source],{type:"text/javascript"})));
      const service=connectOutlines();
      return cases.map(({family,char,weight})=>{
        const packed=String.fromCharCode(...new Uint16Array(new Float32Array([1,family.length,64,weight,pdf ? 4 : 0]).buffer));
        const output=service.imports.text_outline(char,family,packed,false);
        return [...new Float32Array(Uint16Array.from({length:output.length},(_,i)=>output.charCodeAt(i)).buffer)].slice(15);
      });
    },{cases,source,pdf});
    for(let i=0;i<cases.length;i++){
      const row=cases[i],a=points(row.path,1),b=points(values[i],64);
      const max=Math.max(distance(a,b),distance(b,a));
      console.log(pdf?'PDF':'screen',row.family,row.char,max.toFixed(6));
      if(pdf&&max>1/250)process.exitCode=1;
    }
  }
}finally{await browser.close();}
