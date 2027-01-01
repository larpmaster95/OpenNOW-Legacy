const vm = require("node:vm"), fs = require("node:fs"), assert = require("node:assert/strict");
const { webcrypto, createHmac, createHash, createDecipheriv, randomBytes } = require("node:crypto");
const script = fs.readFileSync("AirLink.html","utf8").split("<script>")[1].split("</script>")[0];
const elements = {}, handlers = {}, frames = [];
const code = "ABCDEFGHJKLMNPQRSTUV";
const emit = (event, opts = {}) => handlers[event]({type:event, preventDefault(){}, ...opts});
const doc = {
  getElementById(id){return elements[id] ??= {classList:{toggle(){}},blur(){}};},
  body:{classList:{toggle(){}},requestPointerLock(){doc.pointerLockElement = this;emit("pointerlockchange");}},
  exitPointerLock(){doc.pointerLockElement = null;emit("pointerlockchange");},
  addEventListener(event,func){handlers[event]=func}
};
class Receiver {
  constructor(url){
    assert.equal(url,"ws://192.168.0.100:49716/");
    const challenge = randomBytes(16);
    this.key = createHash("sha256").update(code).update(challenge).digest();
    this.seq = 0;
    const proof = createHmac("sha256",code).update(challenge).digest();
    setImmediate(()=>this.onmessage({data:Buffer.concat([challenge,proof])}));
  }
  send(frame){
    const iv = Buffer.alloc(12);
    iv.writeBigUInt64BE(BigInt(this.seq++),4);
    const cipher = createDecipheriv("aes-256-gcm",this.key,iv);
    cipher.setAuthTag(Buffer.from(frame).subarray(-16));
    const line=Buffer.concat([cipher.update(Buffer.from(frame).subarray(0,-16)),cipher.final()]).toString();
    frames.push(line);
    if(line==="hello")this.onmessage({data:Uint8Array.of(1)});
  }
  close(){}
}
const ctx = {document:doc,crypto:webcrypto,addEventListener:doc.addEventListener,WebSocket:Receiver, TextEncoder,clearTimeout,clearInterval,setTimeout,setInterval};
ctx.window=ctx;
vm.runInNewContext(script,ctx);
const sleep = n=>new Promise(r=>setTimeout(r,n));
async function submit(secret){
  elements.host.value="192.168.0.100";
  elements.code.value=secret;
  elements.pair.onsubmit({preventDefault(){}});
  await sleep(80);
}
(async ()=>{
  await submit('2222-2222-2222-2222-2222');
  assert.match(elements.msg.textContent,/mismatch/);
  await submit("abcd-efgh-jklm-npqr-stuv");
  emit('keydown',{code:'KeyW'});
  assert.deepEqual(frames,['hello']);
  await elements.capture.onclick();
  emit('keydown',{code:'ShiftLeft'});
  emit('keydown',{code:'KeyW'});
  emit('keydown',{code:'KeyW',repeat:true});
  emit('mousemove',{movementX:18,movementY:-7});
  emit('mousemove',{movementX:3,movementY:4});
  emit('mousedown',{button:2});
  emit('mouseup',{button:2});
  emit('wheel',{deltaY:10});
  emit('keyup',{code:'KeyW'});
  emit('keydown',{code:'F8'});
  emit('keyup',{code:'F8'});
  emit('blur');
  emit('keydown',{code:'KeyA'});
  await sleep(60);
  assert.deepEqual(frames,['hello','k ShiftLeft 1','k KeyW 1','m 21 -3','b 3 1','b 3 0','w -120 0','k KeyW 0','k Escape 1','k Escape 0','reset']);
  await elements.capture.onclick();
  emit('keydown',{code:'Escape'});
  await sleep(400);
  assert.ok(frames.includes('ping'));
  assert.equal(frames.filter(f=>f==='reset').length,2);
  await submit("");
  assert.equal(elements.state.textContent,"Offline");
  console.log('PC Link checks passed', frames);
})().catch(err=>{console.error(err);process.exit(1);});
