import Foundation

enum WebReaderJS {
    static let source = #"""
(function(){
if (window.lk) return;
(function(){
  let m=document.querySelector('meta[name=viewport]');
  if(!m){ m=document.createElement('meta'); m.name='viewport'; (document.head||document.documentElement).appendChild(m); }
  m.content='width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no, viewport-fit=cover';
})();
function post(m){ try { window.webkit.messageHandlers.lk.postMessage(m); } catch(e) {} }
const BLOCK = /^(P|DIV|LI|H[1-6]|BLOCKQUOTE|SECTION|ARTICLE|TD|TH|DT|DD|PRE|FIGCAPTION|ASIDE|HEADER|FOOTER|TR|BODY|TABLE|UL|OL)$/;
function blockOf(n){ let e=n.parentElement; while(e && !BLOCK.test(e.tagName)) e=e.parentElement; return e; }
const lk = window.lk = {
  mode:'scroll', page:0, place:0, idx:null, acc:0, as:0, ar:0, rtl:false,
  W(){ return window.innerWidth; },
  H(){ return window.innerHeight; },
  se(){ return document.scrollingElement || document.documentElement; },
  pages(){ if(this.mode!=='paged') return 1; return Math.max(1, Math.round(this.se().scrollWidth / this.W())); },
  fraction(){
    if(this.mode==='paged'){ const n=this.pages(); return n<=1?0:this.page/(n-1); }
    const se=this.se(); const max=se.scrollHeight-this.H(); return max<=0?0:Math.min(1, se.scrollTop/max);
  },
  // The node in the middle of the current page; document order beats column geometry.
  here(){
    if(!document.caretRangeFromPoint) return null;
    // Probe from the top of the page down; an empty area resolves to text elsewhere.
    for(const f of [0.15, 0.3, 0.5]){
      const el=document.elementFromPoint(this.W()/2, this.H()*f);
      if(!el || el===document.body || el===document.documentElement) continue;
      const r=document.caretRangeFromPoint(this.W()/2, this.H()*f);
      if(r) return r.startContainer;
    }
    return null;
  },
  precedes(el, node){ return el===node || el.contains(node) || !!(el.compareDocumentPosition(node) & Node.DOCUMENT_POSITION_FOLLOWING); },
  heading(){
    if(this.tocAnchors){
      const id=this.lastAnchor(this.tocAnchors.map(a=>a.id));
      const e=id && this.tocAnchors.find(a=>a.id===id);
      if(e) return e.title.slice(0,120);
    }
    const node=this.here();
    let best='';
    for(const h of document.querySelectorAll('h1,h2,h3')){
      let before;
      if(node){ before=this.precedes(h, node); }
      else { const r=h.getBoundingClientRect(); before = this.mode==='paged' ? (r.left < this.W()-1) : (r.top < this.H()*0.35); }
      if(!before) break;
      const t=(h.innerText||'').replace(/\s+/g,' ').trim(); if(t) best=t;
    }
    return best.slice(0,120);
  },
  // Of the given element ids, the last one at or before the current page.
  lastAnchor(ids){
    const node=this.here(); if(!node) return null;
    let best=null;
    for(const id of ids){ const el=document.getElementById(id); if(el && this.precedes(el, node)) best=id; }
    return best;
  },
  report(){ this.place=this.fraction(); post({type:'pos', page:this.page, pages:this.pages(), fraction:this.place, heading:this.heading()}); },
  setPage(p){
    const n=this.pages(); this.page=Math.max(0, Math.min(n-1, p));
    this.se().scrollLeft=this.page*this.W(); this.report();
  },
  goFraction(f){
    f=Math.max(0, Math.min(1, f||0));
    if(this.mode==='paged'){ this.setPage(Math.round(f*(this.pages()-1))); }
    else { const se=this.se(); se.scrollTop=f*(se.scrollHeight-this.H()); this.report(); }
  },
  next(){
    if(this.mode==='paged'){ if(this.page>=this.pages()-1) return false; this.setPage(this.page+1); return true; }
    const se=this.se(); if(se.scrollTop+this.H()>=se.scrollHeight-4) return false;
    se.scrollTop+=this.H()*0.92; this.report(); return true;
  },
  prev(){
    if(this.mode==='paged'){ if(this.page<=0) return false; this.setPage(this.page-1); return true; }
    const se=this.se(); if(se.scrollTop<=2) return false;
    se.scrollTop-=this.H()*0.92; this.report(); return true;
  },
  revealRect(r){
    if(this.mode==='paged'){ const x=r.left+this.se().scrollLeft; this.setPage(Math.floor((x+2)/this.W())); }
    else { this.se().scrollTop+=r.top-this.H()*0.2; this.report(); }
  },
  goAnchor(id){
    const el=document.getElementById(id)||document.getElementsByName(id)[0];
    if(el){ this.revealRect(this.contentRect(el)); return true; } return false;
  },
  // The rect of the first visible content at or after el. A heading's box can start at the
  // foot of one page while its picture and text move to the next, and an anchor may be empty.
  contentRect(el){
    const w=document.createTreeWalker(document.body, NodeFilter.SHOW_ELEMENT|NodeFilter.SHOW_TEXT);
    w.currentNode=el; let n=el;
    for(let i=0; n && i<400; i++, n=w.nextNode()){
      if(n.nodeType===3){
        if(!/\S/.test(n.nodeValue)) continue;
        const r=document.createRange(); r.selectNodeContents(n);
        const rc=[...r.getClientRects()].find(x=>x.width>0 && x.height>0); if(rc) return rc;
      } else if(/^(IMG|SVG|VIDEO|HR|IMAGE)$/i.test(n.nodeName)){
        const rc=n.getBoundingClientRect(); if(rc.width>0 && rc.height>0) return rc;
      }
    }
    return el.getBoundingClientRect();
  },
  revealOffset(off){ const r=this.rangeFor(off, off+1); if(r){ this.revealRect(r.getBoundingClientRect()); } else this.report(); },
  apply(css, mode, f, anchor, offset){
    let s=document.getElementById('lk-style');
    if(!s){ s=document.createElement('style'); s.id='lk-style'; (document.head||document.documentElement).appendChild(s); }
    s.textContent=css; this.mode=mode; this.idx=null;
    document.documentElement.classList.toggle('lk-paged', mode==='paged');
    const go=()=>{ if(anchor && this.goAnchor(anchor)) return; if(offset>=0){ this.revealOffset(offset); return; } this.goFraction(f); };
    const run=()=>requestAnimationFrame(()=>requestAnimationFrame(go));
    if(document.fonts && document.fonts.status!=='loaded'){ document.fonts.ready.then(run); } else run();
  },
  buildIndex(){
    if(this.idx) return this.idx;
    const nodes=[]; let text=''; let last=null;
    const root=document.body||document.documentElement;
    const w=document.createTreeWalker(root, NodeFilter.SHOW_TEXT, null);
    let n;
    while((n=w.nextNode())){
      const v=n.nodeValue; if(!v) continue;
      const p=n.parentElement; if(p && p.closest('script,style,title,head')) continue;
      const b=blockOf(n);
      if(last!==null && b!==last && v.trim()) { text+='\n'; }
      if(v.trim()) last=b;
      nodes.push({node:n, start:text.length}); text+=v;
    }
    this.idx={nodes, text}; return this.idx;
  },
  locate(off){
    const ns=this.buildIndex().nodes; if(!ns.length) return null;
    let lo=0, hi=ns.length-1;
    while(lo<hi){ const m=(lo+hi+1)>>1; if(ns[m].start<=off) lo=m; else hi=m-1; }
    const e=ns[lo]; return {node:e.node, offset:Math.max(0, Math.min(e.node.nodeValue.length, off-e.start))};
  },
  rangeFor(s, e){
    const a=this.locate(s), b=this.locate(e); if(!a||!b) return null;
    const r=document.createRange();
    try { r.setStart(a.node, a.offset); r.setEnd(b.node, b.offset); } catch(x) { return null; }
    return r;
  },
  offsetOf(node, off){ const ns=this.buildIndex().nodes; for(const e of ns){ if(e.node===node) return e.start+off; } return -1; },
  selectionInfo(){
    const s=window.getSelection(); if(!s||s.isCollapsed||!s.rangeCount) return null;
    const r=s.getRangeAt(0); let a=-1, b=-1; const t=s.toString();
    if(r.startContainer.nodeType===3) a=this.offsetOf(r.startContainer, r.startOffset);
    if(r.endContainer.nodeType===3) b=this.offsetOf(r.endContainer, r.endOffset);
    if(a<0){ a=this.buildIndex().text.indexOf(t.trim()); b=a<0?-1:a+t.trim().length; }
    if(b<0 && a>=0) b=a+t.length;
    return {text:t, start:a, end:b};
  },
  visibleOffset(){
    const ns=this.buildIndex().nodes; const W=this.W(), H=this.H();
    for(const e of ns){
      if(!e.node.nodeValue.trim()) continue;
      const r=document.createRange(); r.selectNodeContents(e.node);
      for(const rc of r.getClientRects()){
        if(rc.width===0 && rc.height===0) continue;
        if(this.mode==='paged'){ if(rc.right>1 && rc.left<W-1) return e.start; }
        else if(rc.bottom>1 && rc.top<H-1) return e.start;
      }
    }
    return 0;
  },
  textFrom(visible){ const ix=this.buildIndex(); const off=visible?this.visibleOffset():0; return {text:ix.text.slice(off), offset:off}; },
  mark(name, s, e, reveal){
    if(!(window.CSS && CSS.highlights)) return;
    const r=this.rangeFor(s, e); if(!r){ CSS.highlights.delete(name); return; }
    CSS.highlights.set(name, new Highlight(r));
    if(reveal){
      const rc=r.getBoundingClientRect();
      if(this.mode==='paged'){ if(rc.left<0 || rc.left>=this.W()) this.revealRect(rc); }
      else if(rc.top<this.H()*0.05 || rc.bottom>this.H()*0.9) this.revealRect(rc);
    }
  },
  unmark(name){ if(window.CSS && CSS.highlights) CSS.highlights.delete(name); },
  applyHighlights(list){
    if(!(window.CSS && CSS.highlights)) return;
    const g={};
    for(const h of list){ const r=this.rangeFor(h.s, h.e); if(r) (g[h.c]=g[h.c]||[]).push(r); }
    for(const c of ['yellow','green','blue','pink','underline']){
      if(g[c]) CSS.highlights.set('lk-'+c, new Highlight(...g[c])); else CSS.highlights.delete('lk-'+c);
    }
  },
  findNth(q, n){
    const t=this.buildIndex().text.toLowerCase(); const ql=q.toLowerCase();
    let i=-1, k=0, last=-1;
    while(true){ i=t.indexOf(ql, i+1); if(i<0) break; last=i; if(k===n) break; k++; }
    const at=i>=0?i:last; if(at<0) return false;
    this.mark('lk-search', at, at+q.length, true); return true;
  },
  autoScroll(speed){
    cancelAnimationFrame(this.ar); this.as=speed; this.acc=0;
    if(!speed || this.mode!=='scroll') return;
    let last=performance.now();
    const step=(t)=>{
      const dt=Math.min(0.1, (t-last)/1000); last=t; this.acc+=this.as*dt;
      const se=this.se();
      if(this.acc>=1){ const d=Math.floor(this.acc); this.acc-=d; se.scrollTop+=d; }
      if(se.scrollTop+this.H()>=se.scrollHeight-2){ this.report(); post({type:'end'}); return; }
      this.ar=requestAnimationFrame(step);
    };
    this.ar=requestAnimationFrame(step);
  },
  clearSelection(){ const s=window.getSelection(); if(s) s.removeAllRanges(); }
};

let selTimer=null;
document.addEventListener('selectionchange', ()=>{
  clearTimeout(selTimer);
  selTimer=setTimeout(()=>{ const i=lk.selectionInfo(); post(i ? {type:'sel', text:i.text, start:i.start, end:i.end} : {type:'sel', text:''}); }, 280);
});
document.addEventListener('click', (e)=>{
  const a=e.target.closest ? e.target.closest('a[href]') : null;
  if(a){
    const h=a.getAttribute('href')||'';
    if(h.startsWith('#')){
      const id=decodeURIComponent(h.slice(1));
      const el=document.getElementById(id)||document.getElementsByName(id)[0];
      if(el){
        e.preventDefault(); e.stopPropagation();
        const type=(a.getAttribute('epub:type')||a.getAttribute('type')||a.className||'');
        const isNote=/note|footnote|endnote/i.test(type) || a.closest('sup') || (a.innerText||'').trim().length<=4;
        if(isNote){ const box=el.closest('section,aside,li,dd,p,div')||el; post({type:'note', text:(box.innerText||'').trim().slice(0,4000)}); }
        else { lk.goAnchor(id); }
      }
    }
    return;
  }
  if(Date.now()-(lk.touchTapAt||0)<700) return; // already handled on touchend
  const s=window.getSelection(); if(s && !s.isCollapsed) return;
  post({type:'tap', x:e.clientX/lk.W(), y:e.clientY/lk.H()});
}, true);
let tx=0, ty=0, tt=0;
document.addEventListener('touchstart', e=>{ const t=e.changedTouches[0]; tx=t.clientX; ty=t.clientY; tt=Date.now(); }, {passive:true});
document.addEventListener('touchend', e=>{
  const s=window.getSelection(); const hadSel = s && !s.isCollapsed;
  const t=e.changedTouches[0]; const dx=t.clientX-tx, dy=t.clientY-ty;
  // Quick, still tap: report at once instead of waiting for WebKit's delayed click.
  if(!hadSel && Math.abs(dx)<10 && Math.abs(dy)<10 && Date.now()-tt<350){
    const a=e.target.closest ? e.target.closest('a[href]') : null;
    if(!a){ lk.touchTapAt=Date.now(); post({type:'tap', x:t.clientX/lk.W(), y:t.clientY/lk.H()}); }
    return;
  }
  if(lk.mode!=='paged' || hadSel) return;
  if(Math.abs(dx)>40 && Math.abs(dx)>Math.abs(dy)*1.3 && Date.now()-tt<800){ post({type:'swipe', dir: dx<0?'next':'prev'}); }
}, {passive:true});
window.addEventListener('wheel', e=>{
  if(lk.mode!=='paged') return;
  e.preventDefault();
  const now=Date.now(); if(now-(lk.lastWheel||0)<380) return;
  const d=Math.abs(e.deltaX)>Math.abs(e.deltaY)?e.deltaX:e.deltaY; if(Math.abs(d)<6) return;
  lk.lastWheel=now; post({type:'swipe', dir: d>0?'next':'prev'});
}, {passive:false});
document.addEventListener('keydown', e=>{
  if(e.metaKey||e.ctrlKey||e.altKey) return;
  const k=e.key;
  if(k==='ArrowRight'||k==='PageDown'||(k===' '&&!e.shiftKey)){ if(lk.mode==='paged'||k===' '||k==='PageDown'){ e.preventDefault(); post({type:'key', dir:'next'}); } }
  else if(k==='ArrowLeft'||k==='PageUp'||(k===' '&&e.shiftKey)){ if(lk.mode==='paged'||k===' '||k==='PageUp'){ e.preventDefault(); post({type:'key', dir:'prev'}); } }
});
let st=null;
window.addEventListener('scroll', ()=>{ if(lk.mode==='scroll'){ clearTimeout(st); st=setTimeout(()=>lk.report(), 150); } }, {passive:true});
let rt=null;
// By now the page count is already the new one, so go by the place reported before the resize.
window.addEventListener('resize', ()=>{ const f=lk.place; clearTimeout(rt); rt=setTimeout(()=>{ lk.idx=null; lk.goFraction(f); }, 120); });
})();
"""#
}
