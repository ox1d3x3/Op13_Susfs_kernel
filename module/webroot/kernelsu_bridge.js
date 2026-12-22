// Minimal inlined KernelSU WebUI bridge (based on kernelsu npm package)
// Exposes window.KSU.exec/spawn/toast/fullScreen
let callbackCounter = 0;
function getUniqueCallbackName(prefix) {
  return `${prefix}_callback_${Date.now()}_${callbackCounter++}`;
}
function cleanup(name) { try { delete window[name]; } catch (_) {} }

async function exec(command, options = {}) {
  return new Promise((resolve, reject) => {
    const cb = getUniqueCallbackName("exec");
    window[cb] = (errno, stdout, stderr) => { resolve({ errno, stdout, stderr }); cleanup(cb); };
    try { ksu.exec(command, JSON.stringify(options), cb); }
    catch (e) { reject(e); cleanup(cb); }
  });
}

function Stdio(){ this.listeners = {}; }
Stdio.prototype.on = function(event, listener){
  if(!this.listeners[event]) this.listeners[event]=[];
  this.listeners[event].push(listener);
};
Stdio.prototype.emit = function(event, ...args){
  (this.listeners[event]||[]).forEach(fn=>fn(...args));
};

function ChildProcess(){
  this.listeners={};
  this.stdin=new Stdio();
  this.stdout=new Stdio();
  this.stderr=new Stdio();
}
ChildProcess.prototype.on=function(event,listener){
  if(!this.listeners[event]) this.listeners[event]=[];
  this.listeners[event].push(listener);
};
ChildProcess.prototype.emit=function(event,...args){
  (this.listeners[event]||[]).forEach(fn=>fn(...args));
};

function spawn(command, args = [], options = {}) {
  const child = new ChildProcess();
  const cb = getUniqueCallbackName("spawn");
  window[cb] = child;
  child.on("exit", _ => cleanup(cb));
  try { ksu.spawn(command, JSON.stringify(args), JSON.stringify(options), cb); }
  catch(e){ child.emit("error", e); cleanup(cb); }
  return child;
}

function toast(message){ try { ksu.toast(message); } catch(_) {} }
function fullScreen(isFullScreen){ try { ksu.fullScreen(isFullScreen); } catch(_) {} }

window.KSU = { exec, spawn, toast, fullScreen };
