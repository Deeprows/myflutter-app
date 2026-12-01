/* Deeprowss receiver · Football replay service */
(() => {
'use strict';
const $=id=>document.getElementById(id);
const REPLAY_API='https://matchora.st/api/v1/replays';
const REPLAY_PLAYER='https://matchora.st';
const esc=s=>String(s??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const seconds=v=>Number(v)||0;
const fmtDuration=n=>{n=seconds(n);if(n<=0)return '';const h=Math.floor(n/3600),m=Math.floor(n%3600/60);return h?h+'h '+String(m).padStart(2,'0')+'m':Math.max(1,m)+'m';};
const ymd=d=>{const x=new Date(d);return x.getFullYear()+'-'+String(x.getMonth()+1).padStart(2,'0')+'-'+String(x.getDate()).padStart(2,'0');};
const dateLabel=ts=>{const d=new Date(seconds(ts)*1000);return isNaN(d)?'':d.toLocaleDateString(undefined,{day:'numeric',month:'short',year:'numeric'});};
const timeDay=ts=>{const d=new Date(seconds(ts)*1000),n=new Date();if(isNaN(d))return 'Earlier';const same=(a,b)=>a.getFullYear()===b.getFullYear()&&a.getMonth()===b.getMonth()&&a.getDate()===b.getDate();if(same(d,n))return 'Today';const y=new Date(n);y.setDate(y.getDate()-1);if(same(d,y))return 'Yesterday';return d.toLocaleDateString(undefined,{weekday:'long',day:'numeric',month:'long',year:'numeric'});};
const initials=s=>String(s||'?').trim().split(/\s+/).slice(0,2).map(x=>x[0]||'').join('').toUpperCase();
let items=[],next=null,query='',date='',sport=null,loading=false,moreLoading=false,debounce=null,generation=0;
function apiUrl(cursor){const u=new URL(REPLAY_API);if(date)u.searchParams.set('date',date);if(query.trim())u.searchParams.set('q',query.trim());if(cursor)u.searchParams.set('before',cursor);return u.toString();}
async function fetchPage(cursor,gen){
 const res=await fetch(apiUrl(cursor),{headers:{Accept:'application/json'},cache:'no-store'});
 if(!res.ok)throw Error('Replay service HTTP '+res.status);
 const json=await res.json();if(!json||!Array.isArray(json.replays))throw Error('Invalid replay response');
 if(gen!==generation)return null;
 return {items:json.replays.filter(x=>x&&x.id!=null&&x.home),next:json.next?String(json.next):null};
}
async function load(reset=true){
 if(!reset&&(loading||moreLoading||!next))return;
 if(reset){generation++;items=[];next=null;render();loading=true;}else{moreLoading=true;}
 const gen=generation;status(reset?'Loading replays…':'Loading older replays…');
 try{const page=await fetchPage(reset?null:next,gen);if(!page)return;
  if(reset)items=page.items;else{const seen=new Set(items.map(x=>String(x.id)));items=[...items,...page.items.filter(x=>!seen.has(String(x.id)))];}
  next=page.next;render();
 }catch(e){if(gen===generation){status(items.length?'Could not refresh replays.':'Replays are temporarily unavailable. Check your connection and try again.');}}
 finally{if(gen===generation){loading=false;moreLoading=false;const b=$('hlMore');if(b){b.hidden=!next;b.disabled=false;b.textContent='Load older replays';}}}
}
function status(t){const s=$('hlStatus');if(s){s.textContent=t;s.hidden=false;}}
function sports(){
 const counts=new Map();items.forEach(r=>{const name=String(r.sport||'').trim();if(name)counts.set(name,(counts.get(name)||0)+1);});
 return [...counts.entries()].sort((a,b)=>{const aa=/soccer|football/i.test(a[0])?0:1,bb=/soccer|football/i.test(b[0])?0:1;return aa-bb||b[1]-a[1];}).slice(0,10);
}
function renderSports(){
 const host=$('hlSports');if(!host)return;const tabs=[['Replays',null,items.length],...sports().map(([n,c])=>[n,n,c])];
 host.innerHTML=tabs.map(([name,key,count])=>'<button type="button" class="hl-sport'+(sport===key?' active':'')+'" data-sport="'+esc(key??'')+'">'+esc(name)+' <small>'+count+'</small></button>').join('');
 host.querySelectorAll('[data-sport]').forEach(b=>b.addEventListener('click',()=>{sport=b.dataset.sport||null;render();}));
}
function crest(url,name){return url?'<img class="hl-crest" src="'+esc(url)+'" alt="" loading="lazy" referrerpolicy="no-referrer" onerror="this.outerHTML=\'<span class=&quot;hl-crest-fallback&quot;>'+esc(initials(name))+'</span>\'">':'<span class="hl-crest-fallback">'+esc(initials(name))+'</span>';}
function render(){
 const list=$('hlList'),count=$('hlCount');if(!list)return;
 const filtered=items.filter(r=>!sport||String(r.sport||'')===sport);
 if(count)count.textContent=filtered.length+(filtered.length===1?' replay':' replays');
 renderSports();
 if(!filtered.length){list.innerHTML='';status(date?'No replays found for this date.':'No replays available for this filter.');return;}
 $('hlStatus').hidden=true;
 let previous='';
 list.innerHTML=filtered.map((r,i)=>{
  const day=timeDay(r.kickoff);let header='';
  if(day!==previous){previous=day;header='<div class="hl-day">'+esc(day)+'</div>';}
  const title=r.away?String(r.home)+' vs '+String(r.away):String(r.home);
  const duration=fmtDuration(r.duration),feeds=seconds(r.recordings);
  const meta=[r.league||'',dateLabel(r.kickoff)].filter(Boolean).join(' · ');
  const extra=[duration,feeds>1?feeds+' feeds':feeds===1?'1 feed':''].filter(Boolean).join(' · ');
  const home=String(r.home||'Home'),away=String(r.away||'');
  const leagueIcon=r.league_badge?'<img class="hl-league-crest" src="'+esc(r.league_badge)+'" alt="" loading="lazy" referrerpolicy="no-referrer">':'';
  const team=(name,badge)=>'<span class="hl-team">'+crest(badge,name)+'<b>'+esc(name)+'</b></span>';
  return header+'<button class="hl-card" type="button" data-replay="'+i+'"><span class="hl-card-head"><span class="hl-league">'+leagueIcon+'<b>'+esc(r.league||r.sport||'Match replay')+'</b></span><span class="hl-date">'+esc(dateLabel(r.kickoff)||'Replay')+'</span></span><span class="hl-matchup">'+team(home,r.home_badge)+'<span class="hl-vs">VS</span>'+(away?team(away,r.away_badge):'<span class="hl-team hl-team-away"><span class="hl-crest-fallback">REPLAY</span><b>Full match</b></span>')+'</span><span class="hl-card-footer"><span class="hl-match-meta">'+esc(String(r.sport||'Replay'))+(duration?' · '+esc(duration):'')+(feeds?' · '+feeds+' feed'+(feeds===1?'':'s'):'')+'</span><span class="hl-watch"><span aria-hidden="true">▶</span> Watch</span></span></button>';
 }).join('');
 list.querySelectorAll('[data-replay]').forEach(b=>b.addEventListener('click',()=>play(filtered[Number(b.dataset.replay)])));
}
function play(r){if(!r||!window.deeprowssPlay)return;const title=r.away?r.home+' vs '+r.away:r.home;window.deeprowssPlay(REPLAY_PLAYER+'/embed/replay/'+encodeURIComponent(r.id),'embed',title);}
function setDate(v){date=v||'';const clear=$('hlClearDate');if(clear)clear.hidden=!date;load(true);}
$('hlSearch')?.addEventListener('input',e=>{query=e.target.value||'';clearTimeout(debounce);debounce=setTimeout(()=>load(true),400);});
$('hlDate')?.addEventListener('change',e=>setDate(e.target.value));
$('hlClearDate')?.addEventListener('click',()=>{const d=$('hlDate');if(d)d.value='';setDate('');});
$('hlRefresh')?.addEventListener('click',()=>load(true));
$('hlMore')?.addEventListener('click',()=>load(false));
window.addEventListener('deeprowss:view',e=>{if(e.detail&&e.detail.name==='highlights'&&!items.length)load(true);});
if($('hlDate'))$('hlDate').max=ymd(new Date());
if(document.body.dataset.view==='highlights')load(true);
})();
