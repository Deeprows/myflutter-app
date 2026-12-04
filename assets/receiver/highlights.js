/* Deeprowss receiver · Replays page (EXE, Android TV and https://deeprowss.pages.dev) */
(() => {
'use strict';
const $=id=>document.getElementById(id);
const REPLAY_API='https://matchora.st/api/v1/replays';
let replayProviders=[];
async function loadReplayProviders(){
 try{
  const r=await fetch('https://raw.githubusercontent.com/Deeprows/myflutter-app/main/assets/data/api_endpoints.json?_r='+Date.now(),{cache:'no-store'});
  if(r.ok){const d=await r.json();replayProviders=(Array.isArray(d.providers)?d.providers:[]).filter(p=>p&&p.enabled===true&&p.adapter==='matchoraReplays'&&/^https?:\\/\\//i.test(p.url||'')).sort((a,b)=>(Number(a.priority)||100)-(Number(b.priority)||100));}
 }catch(_){}
}
const REPLAY_PLAYER='https://matchora.st';
const esc=s=>String(s??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const seconds=v=>Number(v)||0;
const fmtDuration=n=>{n=seconds(n);if(n<=0)return '';const h=Math.floor(n/3600),m=Math.floor(n%3600/60);return h?h+'h '+String(m).padStart(2,'0')+'m':Math.max(1,m)+'m';};
const ymd=d=>{const x=new Date(d);return x.getFullYear()+'-'+String(x.getMonth()+1).padStart(2,'0')+'-'+String(x.getDate()).padStart(2,'0');};
const dateOf=ts=>new Date(seconds(ts)*1000);
const dateLabel=ts=>{const d=dateOf(ts);return isNaN(d)?'':d.toLocaleDateString(undefined,{day:'numeric',month:'short'});};
const timeLabel=ts=>{const d=dateOf(ts);return isNaN(d)||!seconds(ts)?'':d.toLocaleTimeString(undefined,{hour:'2-digit',minute:'2-digit'});};
const sameDay=(a,b)=>a.getFullYear()===b.getFullYear()&&a.getMonth()===b.getMonth()&&a.getDate()===b.getDate();
const dayName=ts=>{const d=dateOf(ts),n=new Date();if(isNaN(d))return 'Earlier';if(sameDay(d,n))return 'Today';const y=new Date(n);y.setDate(y.getDate()-1);if(sameDay(d,y))return 'Yesterday';return d.toLocaleDateString(undefined,{weekday:'long',day:'numeric',month:'long',year:'numeric'});};
const initials=s=>String(s||'?').trim().split(/\s+/).slice(0,2).map(x=>x[0]||'').join('').toUpperCase()||'?';

/* One accent dot per sport so mixed lists are easy to scan. The page's own theme colours everything else. */
const SPORT_DOT={soccer:'#35d07f',football:'#35d07f','american football':'#c98b4b',basketball:'#ff8a3d','ice hockey':'#7cd4ff',hockey:'#7cd4ff',cricket:'#a3e635',snooker:'#2dd4bf',tennis:'#e5f24a',baseball:'#f87171',rugby:'#b78cff',volleyball:'#fbbf24',handball:'#38bdf8',boxing:'#fb7185',mma:'#fb7185'};
const dot=name=>SPORT_DOT[String(name||'').toLowerCase().trim()]||'';
const dotStyle=name=>{const c=dot(name);return c?' style="--d:'+c+'"':'';};

let items=[],next=null,query='',date='',sport=null,loading=false,moreLoading=false,failed=false,debounce=null,generation=0;
const seen=new Set();

function apiUrl(cursor,base=REPLAY_API){const u=new URL(base);if(date)u.searchParams.set('date',date);if(query.trim())u.searchParams.set('q',query.trim());if(cursor)u.searchParams.set('before',cursor);return u.toString();}
async function fetchPage(cursor,gen){
 await loadReplayProviders();
 const sources=replayProviders.length?replayProviders.map(p=>p.url):[REPLAY_API];
 for(const base of sources){
  try{
   const res=await fetch(apiUrl(cursor,base),{headers:{Accept:'application/json'},cache:'no-store'});
   if(!res.ok)continue;
   const json=await res.json();if(!json||!Array.isArray(json.replays))continue;
   if(gen!==generation)return null;
   return {items:json.replays.filter(x=>x&&x.id!=null&&x.home),next:json.next?String(json.next):null};
  }catch(_){}
 }
 throw Error('Replay providers unavailable or returned an unsupported response');
}
async function load(reset=true){
 if(!reset&&(loading||moreLoading||!next))return;
 failed=false;
 if(reset){generation++;items=[];next=null;seen.clear();loading=true;render();}else{moreLoading=true;moreState();}
 const gen=generation;
 try{const page=await fetchPage(reset?null:next,gen);if(!page)return;
  if(reset)items=page.items;else{const ids=new Set(items.map(x=>String(x.id)));items=[...items,...page.items.filter(x=>!ids.has(String(x.id)))];}
  next=page.next;
 }catch(e){if(gen===generation)failed=true;}
 finally{if(gen===generation){loading=false;moreLoading=false;render();setTimeout(fill,60);}}
}
/* if the list is still short on screen (small result set or narrow filter), pull the next page automatically */
function fill(){
 const b=$('hlMore'),v=$('highlightsView');
 if(!b||b.hidden||!next||loading||moreLoading||failed||!v||!v.classList.contains('active'))return;
 if(b.getBoundingClientRect().top<(window.innerHeight||800)+700)load(false);
}

function status(html,retry){const s=$('hlStatus');if(!s)return;s.innerHTML=html?esc(html)+(retry?' <button type="button" id="hlRetry">Try again</button>':''):'';s.hidden=!html;const r=$('hlRetry');if(r)r.addEventListener('click',()=>load(items.length?false:true));}
function moreState(){const b=$('hlMore');if(!b)return;b.hidden=!next&&!moreLoading;b.disabled=moreLoading;b.textContent=moreLoading?'Loading older replays…':'Load older replays';}

function sports(){
 const counts=new Map();items.forEach(r=>{const name=String(r.sport||'').trim();if(name)counts.set(name,(counts.get(name)||0)+1);});
 return [...counts.entries()].sort((a,b)=>{const aa=/soccer|football/i.test(a[0])&&!/american/i.test(a[0])?0:1,bb=/soccer|football/i.test(b[0])&&!/american/i.test(b[0])?0:1;return aa-bb||b[1]-a[1];}).slice(0,10);
}
function renderSports(){
 const host=$('hlSports');if(!host)return;
 const tabs=[['All replays',null,items.length],...sports().map(([n,c])=>[n,n,c])];
 const html=tabs.map(([name,key,count])=>'<button type="button" class="hl-sport'+(sport===key?' active':'')+'" data-sport="'+esc(key??'')+'" aria-pressed="'+(sport===key)+'">'+(key?'<i'+dotStyle(key)+'></i>':'')+'<span>'+esc(name)+'</span><small>'+count+'</small></button>').join('');
 if(host.dataset.sig===html)return;host.dataset.sig=html;
 const had=document.activeElement&&host.contains(document.activeElement)?document.activeElement.dataset.sport:null;
 host.innerHTML=html;
 if(had!==null){const again=[...host.querySelectorAll('[data-sport]')].find(b=>b.dataset.sport===had);if(again)again.focus({preventScroll:true});}
 host.querySelectorAll('[data-sport]').forEach(b=>b.addEventListener('click',()=>{sport=b.dataset.sport||null;render();const a=host.querySelector('.active');if(a&&a.scrollIntoView)a.scrollIntoView({block:'nearest',inline:'center'});}));
}

const PLAY='<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M8 5.2v13.6a1 1 0 0 0 1.5.86l11-6.8a1 1 0 0 0 0-1.72l-11-6.8A1 1 0 0 0 8 5.2z"/></svg>';
function crest(url,name){
 const fb='<span class="rp-crest-fallback">'+esc(initials(name))+'</span>';
 return url?'<img class="rp-crest" src="'+esc(url)+'" alt="" loading="lazy" decoding="async" referrerpolicy="no-referrer" data-fb="'+esc(initials(name))+'">':fb;
}
function team(name,badge){return '<span class="rp-team"><span class="rp-disc">'+crest(badge,name)+'</span><span class="rp-name">'+esc(name)+'</span></span>';}
function card(r,idx,fresh){
 const home=String(r.home||'Home'),away=String(r.away||''),title=away?home+' vs '+away:home;
 const duration=fmtDuration(r.duration),feeds=seconds(r.recordings),time=timeLabel(r.kickoff),when=dateLabel(r.kickoff);
 const league=String(r.league||r.sport||'Match replay');
 const extra=[duration,feeds>1?feeds+' feeds':feeds===1?'1 feed':''].filter(Boolean).join(' · ');
 const meta='<span class="rp-when">'+esc(when?when+(time?' · '+time:''):'Replay')+'</span>'+(extra?'<span class="rp-extra">'+esc(extra)+'</span>':'');
 const leagueIcon=r.league_badge?'<img src="'+esc(r.league_badge)+'" alt="" loading="lazy" decoding="async" referrerpolicy="no-referrer">':'';
 const sportTag=r.sport?'<span class="rp-sport"><i'+dotStyle(r.sport)+'></i>'+esc(r.sport)+'</span>':'';
 const stage=away?team(home,r.home_badge)+'<span class="rp-mid"><i class="rp-vs">VS</i></span>'+team(away,r.away_badge):team(home,r.home_badge);
 return '<button class="rp-card'+(away?'':' solo')+(fresh?' rp-in':'')+'" type="button" data-id="'+esc(r.id)+'" data-replay="'+idx+'" style="--i:'+idx+'" aria-label="Watch replay: '+esc(title)+'">'
  +'<span class="rp-top"><span class="rp-league">'+leagueIcon+'<b>'+esc(league)+'</b></span>'+sportTag+'</span>'
  +'<span class="rp-stage">'+stage+'</span>'
  +'<span class="rp-foot"><span class="rp-meta">'+meta+'</span><span class="rp-watch">'+PLAY+'<em>Watch</em></span></span>'
  +'</button>';
}
function skeletons(n){let h='<div class="rp-day"><div class="rp-grid">';for(let i=0;i<n;i++)h+='<div class="rp-skel" aria-hidden="true"></div>';return h+'</div></div>';}
function emptyState(msg,sub){return '<div class="rp-empty"><svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="12" r="9"/><path d="M10 8.6v6.8a.6.6 0 0 0 .9.5l5.6-3.4a.6.6 0 0 0 0-1l-5.6-3.4a.6.6 0 0 0-.9.5z"/></svg><b>'+esc(msg)+'</b><span>'+esc(sub)+'</span></div>';}

let view=[];
function render(){
 const list=$('hlList'),count=$('hlCount');if(!list)return;
 const focusId=document.activeElement&&document.activeElement.dataset?document.activeElement.dataset.id:null;
 const filtered=items.filter(r=>!sport||String(r.sport||'')===sport);
 view=filtered;
 if(count)count.textContent=filtered.length+(filtered.length===1?' replay':' replays');
 renderSports();
 moreState();
 if(loading&&!items.length){status('');list.innerHTML=skeletons(8);return;}
 if(failed&&!items.length){list.innerHTML='';status('Replays are temporarily unavailable. Check your connection and try again.',true);return;}
 if(failed)status('Could not load more replays.',true);else status('');
 if(!filtered.length){list.innerHTML=emptyState(date?'No replays for this date':'No replays found',date?'Try another day, or tap Newest to see the latest matches.':'Try a different search or sport.');return;}
 const groups=[];let last=null;
 filtered.forEach((r,i)=>{const day=dayName(r.kickoff);if(!last||last.day!==day){last={day,rows:[]};groups.push(last);}last.rows.push([r,i]);});
 list.innerHTML=groups.map(g=>'<section class="rp-day"><div class="rp-day-head"><h3>'+esc(g.day)+'</h3><small>'+g.rows.length+'</small></div><div class="rp-grid">'
   +g.rows.map(([r,i])=>{const id=String(r.id),fresh=!seen.has(id);seen.add(id);return card(r,i,fresh);}).join('')+'</div></section>').join('');
 if(focusId){const again=list.querySelector('[data-id="'+(window.CSS&&CSS.escape?CSS.escape(focusId):focusId)+'"]');if(again)again.focus({preventScroll:true});}
}
function play(r){if(!r||!window.deeprowssPlay)return;const title=r.away?r.home+' vs '+r.away:r.home;window.deeprowssPlay(REPLAY_PLAYER+'/embed/replay/'+encodeURIComponent(r.id),'embed',title);}
function setDate(v){date=v||'';const clear=$('hlClearDate');if(clear)clear.hidden=!date;load(true);}

/* delegated handlers: survive every re-render */
const listEl=$('hlList');
if(listEl){
 listEl.addEventListener('click',e=>{const b=e.target.closest&&e.target.closest('[data-replay]');if(b)play(view[Number(b.dataset.replay)]);});
 listEl.addEventListener('error',e=>{const img=e.target;if(img&&img.tagName==='IMG'&&img.classList.contains('rp-crest')){const s=document.createElement('span');s.className='rp-crest-fallback';s.textContent=img.dataset.fb||'?';img.replaceWith(s);}},true);
}
$('hlSearch')?.addEventListener('input',e=>{query=e.target.value||'';clearTimeout(debounce);debounce=setTimeout(()=>load(true),400);});
$('hlDate')?.addEventListener('change',e=>setDate(e.target.value));
$('hlClearDate')?.addEventListener('click',()=>{const d=$('hlDate');if(d)d.value='';setDate('');});
$('hlRefresh')?.addEventListener('click',()=>load(true));
$('hlMore')?.addEventListener('click',()=>load(false));

/* keep loading older replays as the viewer nears the end of the list */
const moreBtn=$('hlMore');
if(moreBtn&&'IntersectionObserver' in window){
 const root=$('highlightsView');
 new IntersectionObserver(es=>{if(es.some(x=>x.isIntersecting)&&next&&!loading&&!moreLoading&&!failed)load(false);},{root,rootMargin:'0px 0px 700px 0px'}).observe(moreBtn);
}
window.addEventListener('deeprowss:view',e=>{if(e.detail&&e.detail.name==='highlights'&&!items.length&&!loading)load(true);});
if($('hlDate'))$('hlDate').max=ymd(new Date());
if(document.body.dataset.view==='highlights')load(true);
})();
