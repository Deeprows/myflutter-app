/* Deeprowss receiver · Football replays */
(() => {
'use strict';
const $=id=>document.getElementById(id), ROOT='https://raw.githubusercontent.com/Deeprows/myflutter-app/main/assets/data/';
const esc=s=>String(s??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
let items=[],query='',loading=false;
async function load(){
 if(loading)return;loading=true;const status=$('hlStatus'),list=$('hlList');if(!status||!list){loading=false;return;}
 status.hidden=false;status.textContent=items.length?'Refreshing replays…':'Loading replays…';
 try{const r=await fetch(ROOT+'highlights.json?_='+Date.now(),{cache:'no-store'});if(!r.ok)throw Error('HTTP '+r.status);const d=await r.json();if(!Array.isArray(d))throw Error('Invalid replay list');
 items=d.filter(x=>x&&typeof x.name==='string'&&x.name.trim()&&typeof x.url==='string'&&x.url.trim()).sort((a,b)=>String(b.date||'').localeCompare(String(a.date||'')));render();
 }catch(_){if(!items.length){status.textContent='Could not load replays. Check your connection and try again.';status.hidden=false;}}finally{loading=false;}
}
function render(){
 const list=$('hlList'),status=$('hlStatus'),count=$('hlCount');if(!list||!status)return;
 const q=query.trim().toLowerCase(),found=items.filter(x=>!q||(x.name+' '+(x.date||'')).toLowerCase().includes(q));
 if(count)count.textContent=found.length+(found.length===1?' replay':' replays');
 list.innerHTML=found.map((x,i)=>{const date=x.date?new Date(x.date+'T00:00:00').toLocaleDateString(undefined,{day:'numeric',month:'short',year:'numeric'}):'Match highlights';return '<button class="hl-card" type="button" data-replay="'+i+'"><span class="hl-card-top"><span class="hl-tag">Football replay</span><span class="hl-date">'+esc(date)+'</span></span><span class="hl-title">'+esc(x.name)+'</span><span class="hl-watch">▶ WATCH REPLAY</span></button>';}).join('');
 status.hidden=found.length>0;if(!found.length)status.textContent=items.length?'No replays match your search.':'No replays available yet.';
 list.querySelectorAll('[data-replay]').forEach(b=>b.addEventListener('click',()=>open(found[Number(b.dataset.replay)])));
}
function open(item){
 if(!item||!window.deeprowssPlay)return;let url=String(item.url||'').trim(),kind='embed';
 if(/(?:^|\/)hls-player\/player\.html#/i.test(url)){url=url.slice(url.indexOf('#')+1);kind=/\.m3u8(?:$|\?)/i.test(url)?'hls':(/\.mpd(?:$|\?)/i.test(url)?'dash':'direct');}
 else if(/\.m3u8(?:$|\?)/i.test(url))kind='hls';else if(/\.mpd(?:$|\?)/i.test(url))kind='dash';
 window.deeprowssPlay(url,kind,item.name);
}
$('hlSearch')?.addEventListener('input',e=>{query=e.target.value||'';render();});
$('hlRefresh')?.addEventListener('click',load);
window.addEventListener('deeprowss:view',e=>{if(e.detail&&e.detail.name==='highlights')load();});
if(document.body.dataset.view==='highlights')load();
})();