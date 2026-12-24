import { test } from "node:test";
import assert from "node:assert/strict";
import { connectHardware } from "../hardware.mjs";

function setup(navigator) {
  const app={canvas:{ownerDocument:{defaultView:{navigator}}}};
  let wakes=0;
  const host=connectHardware({...app,wake(){wakes++;}});
  const a=host.imports;
  return {a,wakes:()=>wakes,host,read(h){
    const str=a.hw_read(h);
    if (!str) return null;
    return [str.charCodeAt(0)-16,a.hw_meta(h),Uint8Array.from(str.slice(1),c=>c.charCodeAt(0))];
  }};
}
const tick=()=>new Promise(r=>setImmediate(r));
test("no implicit permission, one wake per batch, preserve releases and report discarded input",async()=>{
  let count=0;
  const p={id:"A",name:"Controller",type:"input",async open(){count++},async close(){count--}};
  const access=Object.assign(new EventTarget(),{inputs:new Map([["A",p]]),outputs:new Map()});
  const requests=[];
  const {a,wakes,read}=setup({async requestMIDIAccess(o){requests.push(o);return access}});
  assert.deepEqual(requests,[]);
  const h=a.hw_start(1);
  await tick();
  assert.deepEqual(requests,[{sysex:false}]);
  assert.equal(new TextDecoder().decode(read(h)[2]),"IA\tController");
  assert.equal(count,0);
  assert.equal(a.hw_send(h,1,"A",1),1);
  await tick();
  assert.equal(read(h)[0],2);
  const now=wakes(), emit=(...bytes)=>p.onmidimessage({data:Uint8Array.from(bytes),timeStamp:performance.now()-35});
  emit(128,0,0);
  for(let i=0;i<260;i++) emit(176,1,i&127);
  emit(144,0,0);
  assert.equal(wakes(),now+1);
  assert.deepEqual(read(h).slice(0,2),[4,6]);
  const first=read(h);
  assert.ok(first[1]>=34);
  assert.equal(first[2][0],128);
  assert.equal(read(h)[2][2],6);
  for(let i=0;i<253;i++) read(h);
  assert.equal(read(h)[2][0],144);
  p.state="disconnected";
  access.dispatchEvent(new Event("statechange"));
  assert.equal(read(h)[0],1);
  assert.equal(read(h)[0],-1);
  a.hw_close(h,0);
  assert.equal(count,0);
  assert.equal(p.onmidimessage,null);
});
test("scheduled output clears before releasing used channels, denied and late grants stay closed",async()=>{
  const turns=[];
  const p={type:"output",id:"O",async open(){},send(b,t){turns.push([[...b],t])},clear(){turns.push("clear")},async close(){turns.push("close")}};
  const access=Object.assign(new EventTarget(),{outputs:new Map([["O",p]]),inputs:new Map()});
  const {a,read}=setup({async requestMIDIAccess({sysex}){if(!sysex)throw Error();return access}});
  const denied=a.hw_start(1);
  await tick();
  assert.equal(read(denied)[0],-2);
  const h=a.hw_start(2);
  await tick();
  a.hw_send(h,2,"O",1);
  await tick();
  const t=performance.now();
  assert.equal(a.hw_send(h,0,"\xF8",1,40),1);
  a.hw_close(h,4);
  assert.ok(turns[0][1]>=t+40);
  assert.deepEqual(turns.slice(1),["clear",[[178,123,0],undefined],"close"]);
  const late=a.hw_start(2);
  a.hw_close(late,0);
  await tick();
  assert.equal(setup({}).a.hw_start(1),0);
});
test("300 state changes share a single current list without losing three MIDI messages",async()=>{
  const p={id:"A",name:"Controller",type:"input",async open(){},async close(){}};
  const a=Object.assign(new EventTarget(),{inputs:new Map([["A",p]]),outputs:new Map()});
  const {a:api,read}=setup({async requestMIDIAccess(){return a}});
  const h=api.hw_start(1);
  await tick();
  read(h);
  api.hw_send(h,1,"A",1);
  await tick(); read(h);
  for(let i=0;i<300;i++) {
    p.name="Changed\n\t"+i;
    a.dispatchEvent(new Event("statechange"));
    if(i<3)p.onmidimessage({data:Uint8Array.of(248),timeStamp:performance.now()});
  }
  assert.equal(new TextDecoder().decode(read(h)[2]),"IA\tChanged  299");
  for(let i=0;i<3;i++) assert.equal(read(h)[0],3);
  assert.equal(read(h),null);
  api.hw_close(h,0);
});
test("HID validates report descriptors and rejects keyboard collections before opening",async()=>{
  const sent=[], report={reportId:7,items:[{reportSize:8,reportCount:2}]};
  const p=Object.assign(new EventTarget(),{
    collections:[{usagePage:65500,usage:2,inputReports:[report],featureReports:[report],outputReports:[report]}],
    vendorId:5,productId:6,async open(){sent.push("open");},async close(){sent.push("close");},
    async sendReport(id,b){ sent.push([id,...b]); },
    async sendFeatureReport(id,b){ sent.push([id,...b]); },
    async receiveFeatureReport(){return new DataView(Uint8Array.of(4,5).buffer);}
  });
  const hid=Object.assign(new EventTarget(),{async getDevices(){return [p]}, async requestDevice(){return [p]}});
  const {a,read}=setup({hid});
  const h=a.hw_start(4);
  await tick();
  assert.equal(new TextDecoder().decode(read(h)[2]),"0\t5\t6\t65500\t2");
  assert.deepEqual(sent,[]);
  a.hw_send(h,1024,"0",1,0); await tick();
  assert.equal(read(h)[0],2);
  assert.equal(a.hw_send(h,12,"\x07",1,0),0);
  assert.equal(a.hw_send(h,12,"\x06",3,0),0);
  for(let op of [12,13]){
    assert.equal(a.hw_send(h,op,"\u0107\u0002",3,0),1);
    await tick();assert.equal(read(h)[0],8);
  }
  assert.equal(a.hw_send(h,14,"\x07",1,0),1);
  await tick();
  assert.deepEqual([...read(h)[2]],[7,4,5]);
  p.dispatchEvent(Object.assign(new Event("inputreport"),{reportId:7,data:new DataView(Uint8Array.of(2,3).buffer)}));
  assert.deepEqual([...read(h)[2]],[7,2,3]);
  a.hw_close(h,0);
  await tick();
  p.collections.push({usagePage:1,usage:6});
  const blocked=a.hw_start(6);
  await tick();read(blocked);
  a.hw_send(blocked,1024,"0",1,0);
  await tick();assert.equal(read(blocked)[0],-2);
  assert.deepEqual(sent,["open",[7,1,2],[7,1,2],"close"]);
});
test("serial grant, controls, batched reads, completion, disconnect and late permission",async()=>{
  let opens=0, grants=0, source;
  const out=[];
  const p={getInfo(){return {usbVendorId:1,usbProductId:45}},async open(o){opens++;out.push(o);},
    async setSignals(o){out.push(o);},async close(){opens--;},
    readable:new ReadableStream({start(c){source=c;}}),writable:new WritableStream({write(b){out.push([...b])}})};
  const serial=Object.assign(new EventTarget(),{async requestPort(){grants++;return p;}});
  const blocked=setup({serial,userActivation:{isActive:false}});
  const denied=blocked.a.hw_start(5);
  assert.equal(blocked.read(denied)[0],-2);
  blocked.a.hw_close(denied,0);
  const {a,read,wakes}=setup({serial});
  assert.equal(grants,0);
  const h=a.hw_start(5);
  await tick();assert.equal(grants,1);read(h);
  a.hw_send(h,1024+1+2+8+64+128,"0",1,1000000);await tick();
  assert.equal(read(h)[0],2);
  assert.deepEqual(out,[{baudRate:1000000,dataBits:8,stopBits:2,parity:"odd",flowControl:"none"},{dataTerminalReady:true,requestToSend:false}]);
  const start=wakes();
  source.enqueue(new Uint8Array(5000));
  source.enqueue(new Uint8Array(2000));await tick();
  assert.equal(wakes(),start+1);
  assert.equal(read(h)[2].length,5000);
  assert.equal(read(h)[2].length,2000);
  assert.equal(a.hw_send(h,11,"\u0201",2,0),1);
  await tick(); assert.equal(read(h)[0],8);assert.deepEqual(out.at(-1),[1,2]);
  source.close();await tick();assert.equal(read(h)[0],-1);
  a.hw_close(h,0);await tick();assert.equal(opens,0);
  const late=a.hw_start(5);
  a.hw_close(late,0);await tick();assert.equal(opens,0);
});
