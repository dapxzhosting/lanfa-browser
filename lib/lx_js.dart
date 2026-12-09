/// Kumpulan JavaScript yang disuntikkan ke halaman (untuk DevTools).

/// Hook fetch/XHR (document start) untuk panel Jaringan.
const hookJs = r"""(function(){
if(window.__lxHook)return;window.__lxHook=true;
var LOG=window.__lxNet=[];
function add(e){LOG.push(e);if(LOG.length>400)LOG.shift();}
function abs(u){try{return new URL(u,location.href).href;}catch(e){return String(u);}}
var oF=window.fetch;
if(oF){window.fetch=function(input,init){
 var url=(typeof input==='string')?input:((input&&input.url)||'');
 var method=((init&&init.method)||(input&&input.method)||'GET').toUpperCase();
 var rh={};try{var h=(init&&init.headers)||(input&&input.headers);if(h){if(h.forEach){h.forEach(function(v,k){rh[k]=v;});}else{for(var k in h){rh[k]=h[k];}}}}catch(e){}
 var t0=performance.now();var ent={k:'fetch',m:method,u:abs(url),rh:rh,st:0};add(ent);
 return oF.apply(this,arguments).then(function(res){
  ent.st=res.status;ent.d=Math.round(performance.now()-t0);
  var hh={};try{res.headers.forEach(function(v,k){hh[k]=v;});}catch(e){}ent.hh=hh;ent.ct=res.headers.get('content-type')||'';
  if(window.__lxBody&&/json|text|xml|javascript/.test(ent.ct)){try{res.clone().text().then(function(b){ent.body=b.slice(0,60000);});}catch(e){}}
  return res;
 },function(err){ent.st=-1;ent.err=String(err);ent.d=Math.round(performance.now()-t0);throw err;});
};}
var X=XMLHttpRequest.prototype;var oo=X.open,os=X.send,oh=X.setRequestHeader;
X.open=function(m,u){this.__lx={k:'xhr',m:String(m).toUpperCase(),u:abs(u),rh:{},st:0};return oo.apply(this,arguments);};
X.setRequestHeader=function(k,v){if(this.__lx)this.__lx.rh[k]=v;return oh.apply(this,arguments);};
X.send=function(){var x=this,e=x.__lx;if(e){add(e);var t0=performance.now();x.addEventListener('loadend',function(){e.st=x.status;e.d=Math.round(performance.now()-t0);try{var raw=x.getAllResponseHeaders();var hh={};raw.trim().split(/[\r\n]+/).forEach(function(l){var i=l.indexOf(': ');if(i>0)hh[l.slice(0,i).toLowerCase()]=l.slice(i+2);});e.hh=hh;e.ct=hh['content-type']||'';if(window.__lxBody&&(x.responseType===''||x.responseType==='text')){e.body=String(x.responseText).slice(0,60000);}}catch(er){}});}return os.apply(this,arguments);};
})();""";

/// Pemilih elemen: ketuk elemen di halaman -> kirim path ke DevTools.
const inspectJs = r"""(function(){
if(window.__lanfaInsp){return;}
function pth(el){var p=[];while(el&&el!==document.documentElement){var par=el.parentNode;if(!par)break;p.unshift(Array.prototype.indexOf.call(par.childNodes,el));el=par;}return p;}
function onClick(e){
 e.preventDefault();e.stopPropagation();
 document.removeEventListener('click',onClick,true);window.__lanfaInsp=false;
 try{window.flutter_inappwebview.callHandler('LanfaDev',{path:pth(e.target)});}catch(er){}
}
document.addEventListener('click',onClick,true);window.__lanfaInsp=true;
})();""";

/// Helper DOM untuk panel Elemen (window.__lx).
const helperJs = r"""(function(){
if(window.__lx&&window.__lx.v===3)return;
var L=window.__lx={v:3};
function atts(el,max){var at=[];for(var j=0;j<el.attributes.length&&j<max;j++){at.push([el.attributes[j].name,el.attributes[j].value.slice(0,200)]);}return at;}
L.node=function(p){var n=document.documentElement;for(var i=0;i<p.length;i++){n=n&&n.childNodes[p[i]];}return n||null;};
L.root=function(){var d=document.documentElement;return JSON.stringify({tag:'html',a:atts(d,20),n:d.childNodes.length,doctype:document.doctype?('<!DOCTYPE '+document.doctype.name+'>'):''});};
L.kids=function(p){var n=L.node(p);if(!n)return '[]';var out=[];for(var i=0;i<n.childNodes.length;i++){var c=n.childNodes[i];if(c.nodeType===1){out.push({i:i,t:1,tag:c.tagName.toLowerCase(),a:atts(c,20),n:c.childNodes.length});}else if(c.nodeType===3){var s=c.nodeValue.replace(/\s+/g,' ').trim();if(s)out.push({i:i,t:3,s:s.slice(0,300)});}else if(c.nodeType===8){out.push({i:i,t:8,s:c.nodeValue.slice(0,200)});}}return JSON.stringify(out);};
L.unhl=function(){var o=document.getElementById('__lx_hl');if(o)o.remove();};
L.hl=function(p){L.unhl();var el=L.node(p);if(!el||el.nodeType!==1)return;try{el.scrollIntoView({block:'center',inline:'nearest'});}catch(e){}
 var r=el.getBoundingClientRect();var cs=getComputedStyle(el);function n(v){return parseFloat(v)||0;}
 var m={t:n(cs.marginTop),r:n(cs.marginRight),b:n(cs.marginBottom),l:n(cs.marginLeft)};
 var b={t:n(cs.borderTopWidth),r:n(cs.borderRightWidth),b:n(cs.borderBottomWidth),l:n(cs.borderLeftWidth)};
 var d={t:n(cs.paddingTop),r:n(cs.paddingRight),b:n(cs.paddingBottom),l:n(cs.paddingLeft)};
 var o=document.createElement('div');o.id='__lx_hl';o.style.cssText='position:absolute;left:0;top:0;width:0;height:0;pointer-events:none;z-index:2147483647';
 function box(x,y,w,h,c){var e=document.createElement('div');e.style.cssText='position:absolute;left:'+x+'px;top:'+y+'px;width:'+Math.max(w,0)+'px;height:'+Math.max(h,0)+'px;background:'+c;o.appendChild(e);}
 var X=r.left+window.scrollX,Y=r.top+window.scrollY;
 box(X-m.l,Y-m.t,r.width+m.l+m.r,r.height+m.t+m.b,'rgba(246,178,107,.66)');
 box(X,Y,r.width,r.height,'rgba(255,229,153,.66)');
 box(X+b.l,Y+b.t,r.width-b.l-b.r,r.height-b.t-b.b,'rgba(147,196,125,.55)');
 box(X+b.l+d.l,Y+b.t+d.t,r.width-b.l-b.r-d.l-d.r,r.height-b.t-b.b-d.t-d.b,'rgba(111,168,220,.66)');
 document.documentElement.appendChild(o);};
function sel(el){if(el.id)return '#'+el.id;var p=[];while(el&&el.nodeType===1&&p.length<6){var s=el.tagName.toLowerCase();if(el.classList&&el.classList.length)s+='.'+[].slice.call(el.classList).slice(0,2).join('.');p.unshift(s);if(el.id)break;el=el.parentElement;}return p.join(' > ');}
L.selector=function(p){var el=L.node(p);return el&&el.nodeType===1?sel(el):'';};
L.html=function(p){var el=L.node(p);return el&&el.outerHTML?el.outerHTML:'';};
L.setHtml=function(p,h){var el=L.node(p);if(el&&el.nodeType===1){el.outerHTML=h;}return 'ok';};
L.del=function(p){var el=L.node(p);if(el&&el.parentNode){el.parentNode.removeChild(el);}return 'ok';};
L.hide=function(p){var el=L.node(p);if(el&&el.style){el.style.visibility=(el.style.visibility==='hidden')?'':'hidden';}return 'ok';};
L.setStyle=function(p,k,v){var el=L.node(p);if(el&&el.style){el.style.setProperty(k,v,'important');}return 'ok';};
L.setAttr=function(p,k,v){var el=L.node(p);if(el){if(v===null||v===''){el.removeAttribute(k);}else{el.setAttribute(k,v);}}return 'ok';};
function rules(el){var out=[];try{for(var i=0;i<document.styleSheets.length;i++){var sh=document.styleSheets[i];var rs;try{rs=sh.cssRules;}catch(e){continue;}for(var j=0;j<rs.length;j++){var r=rs[j];if(r.type===1){var m=false;try{m=el.matches(r.selectorText);}catch(e){}if(m){var props=[];for(var k=0;k<r.style.length;k++){var nm=r.style[k];props.push([nm,r.style.getPropertyValue(nm),r.style.getPropertyPriority(nm)]);}out.push({s:r.selectorText,p:props,src:sh.href?sh.href.split('/').pop().split('?')[0]:'<style>'});}}}}}catch(e){}return out;}
L.info=function(p){var el=L.node(p);if(!el||el.nodeType!==1)return '{}';var cs=getComputedStyle(el);function n(v){return Math.round((parseFloat(v)||0)*100)/100;}
 var keys=['display','position','top','left','right','bottom','width','height','color','background-color','font-family','font-size','font-weight','line-height','text-align','opacity','overflow','z-index','visibility','flex-direction','justify-content','align-items','cursor','box-sizing'];
 var comp={};keys.forEach(function(k){comp[k]=cs.getPropertyValue(k);});
 var inl=[];for(var i=0;i<el.style.length;i++){var nm=el.style[i];inl.push([nm,el.style.getPropertyValue(nm),el.style.getPropertyPriority(nm)]);}
 var r=el.getBoundingClientRect();
 return JSON.stringify({sel:sel(el),w:n(r.width),h:n(r.height),comp:comp,inline:inl,rules:rules(el).reverse(),
  box:{m:[n(cs.marginTop),n(cs.marginRight),n(cs.marginBottom),n(cs.marginLeft)],b:[n(cs.borderTopWidth),n(cs.borderRightWidth),n(cs.borderBottomWidth),n(cs.borderLeftWidth)],p:[n(cs.paddingTop),n(cs.paddingRight),n(cs.paddingBottom),n(cs.paddingLeft)]}});};
})();""";
