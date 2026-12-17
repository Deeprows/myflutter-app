/* Deeprowss receiver · Basketball schedule.
   Uses the shared matchoraSchedule provider. Matchora's schedule contains a sport
   field, so basketball is filtered into its own page instead of mixing with football. */
(() => {
  'use strict';
  const $ = id => document.getElementById(id);
  const DIRECTORY = 'https://raw.githubusercontent.com/Deeprows/myflutter-app/main/assets/data/api_endpoints.json';
  const DEFAULT_API = 'https://matchora.st/api/v1/schedule?watchable=1';
  let games = [], league = 'All', loading = false, failed = false, lastLoad = 0, timer = null;
  const channelStyle=document.createElement('style');
  channelStyle.textContent='.bb-channel-tray{margin-top:14px;padding:12px;border:1px solid #ffffff24;border-radius:15px;background:#0b111bd9;color:#fff}.bb-channel-tray[hidden]{display:none!important}.bb-channel-heading{font:900 11px system-ui;letter-spacing:.12em;margin-bottom:10px;color:#a9cbe3}.bb-channel-list{display:flex;gap:9px;overflow-x:auto;scrollbar-width:thin;padding-bottom:3px}.bb-channel-option{flex:0 0 155px;min-height:52px;display:flex;align-items:center;gap:9px;padding:9px;border:1px solid #ffffff2b;border-radius:12px;background:#ffffff10;color:#fff;text-align:left;font:750 12px system-ui;cursor:pointer}.bb-channel-option.active{border:2px solid #69bdf2;background:#16334a}.bb-channel-number{display:grid;place-items:center;flex:none;width:28px;height:28px;border-radius:9px;background:#ffffff18;color:#8bd4ff;font-weight:900}';
  document.head.appendChild(channelStyle);

  const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
  const date = ts => new Date(Number(ts) * 1000);
  const fmtTime = ts => date(ts).toLocaleTimeString([], {hour:'2-digit',minute:'2-digit'});
  const fmtDay = ts => date(ts).toLocaleDateString([], {weekday:'long',day:'numeric',month:'short'});
  const isLive = g => g.live === true || /^(LIVE|1H|2H|HT|Q[1-4]|OT|IN|BREAK)$/i.test(String(g.status || ''));
  const isDone = g => g.finished === true || /^(FT|AET|PEN|FINAL|ENDED)$/i.test(String(g.status || ''));
  const statusText = g => {
    const s=String(g.status||'').toUpperCase(), minute=String(g.minute||'').trim();
    if(isLive(g)) return 'LIVE'+(minute ? ' · '+minute : (s!=='LIVE' ? ' · '+s : ''));
    if(isDone(g)) return 'FINISHED';
    return fmtDay(g.kickoff)+' · '+fmtTime(g.kickoff);
  };
  async function providerUrl(){
    try {
      const r=await fetch(DIRECTORY+'?_bb='+Date.now(),{cache:'no-store'});
      if(r.ok){
        const d=await r.json(), p=(Array.isArray(d.providers)?d.providers:[])
          .filter(x=>x&&x.enabled===true&&x.adapter==='matchoraSchedule'&&/^https?:\/\//i.test(x.url||''))
          .sort((a,b)=>(Number(a.priority)||100)-(Number(b.priority)||100))[0];
        if(p)return p.url;
      }
    } catch(_){}
    return DEFAULT_API;
  }
  async function load(force=false){
    if(loading)return;
    if(!force&&Date.now()-lastLoad<45000&&games.length){render();return;}
    loading=true;failed=false;render();
    try{
      const url=await providerUrl();
      const r=await fetch(url+(url.includes('?')?'&':'?')+'_bb='+Date.now(),{cache:'no-store',headers:{Accept:'application/json'}});
      if(!r.ok)throw Error('Schedule HTTP '+r.status);
      const d=await r.json();
      const rows=Array.isArray(d)?d:(Array.isArray(d.events)?d.events:(Array.isArray(d.matches)?d.matches:[]));
      games=rows.filter(g=>g&&/basketball/i.test(String(g.sport||''))&&g.home&&g.away&&g.kickoff)
        .sort((a,b)=>Number(a.kickoff)-Number(b.kickoff));
      lastLoad=Date.now();
    }catch(_){failed=true;}
    finally{loading=false;render();}
  }
  function render(){
    const root=$('bbList');if(!root)return;
    const now=Math.floor(Date.now()/1000);
    const recent=games.filter(g=>!isDone(g)||now-Number(g.kickoff)<4*3600);
    const names=['All',...new Set(recent.map(g=>String(g.league||'Basketball')).sort())];
    if(!names.includes(league))league='All';
    const list=league==='All'?recent:recent.filter(g=>String(g.league||'Basketball')===league);
    $('bbCount').textContent=recent.length+' games';
    $('bbLeagues').innerHTML=names.length>2?names.map(n=>'<button type="button" class="chip'+(league===n?' on':'')+'" data-bbleague="'+esc(n)+'">'+esc(n)+'</button>').join(''):'';
    if(loading&&!games.length){root.innerHTML='<div class="fx-empty">Loading basketball schedule…</div>';return;}
    if(failed&&!games.length){root.innerHTML='<div class="fx-empty">Basketball schedule is temporarily unavailable.<br>Check your connection and refresh.</div>';return;}
    if(!list.length){root.innerHTML='<div class="fx-empty">No live or upcoming basketball games are listed right now.</div>';return;}
    const groups=new Map();
    list.forEach(g=>{
      const key=isLive(g)?'Live now':isDone(g)?'Recently finished':fmtDay(g.kickoff);
      if(!groups.has(key))groups.set(key,[]);
      groups.get(key).push(g);
    });
    root.innerHTML=[...groups.entries()].map(([title,items])=>
      '<div class="fx-day '+(title==='Live now'?'live':'')+'"><h3>'+esc(title)+'</h3><span>'+items.length+' '+(items.length===1?'game':'games')+'</span></div>'+
      '<div class="fx-grid">'+items.map(g=>{
        const id=esc(g.id),home=esc(g.home),away=esc(g.away),score=String(g.score||'').trim();
        const badge=(url,name)=>/^https:\/\//i.test(url||'')?'<img src="'+esc(url)+'" alt="" loading="lazy">':'<span class="bb-initial">'+esc(name.slice(0,1))+'</span>';
        return '<button type="button" class="fxcard '+(isLive(g)?'live':'')+'" data-bbgame="'+id+'">'+
          '<div class="fx-top"><span>'+esc(g.league||'Basketball')+'</span><b class="'+(isLive(g)?'on':'')+'">'+esc(statusText(g))+'</b></div>'+
          '<div class="fx-teams"><div class="fx-team">'+badge(g.home_badge,g.home)+'<b>'+home+'</b></div>'+
          '<strong class="fx-score">'+(score?esc(score):'VS')+'</strong>'+
          '<div class="fx-team">'+badge(g.away_badge,g.away)+'<b>'+away+'</b></div></div>'+
          '<div class="fx-bottom"><span>🏀 Basketball</span><span>'+Number(g.channel_count||0)+' channels</span></div></button>';
      }).join('')+'</div>'
    ).join('');
  }
  function basketballChannels(g){
    const raw=[...(Array.isArray(g.channels)?g.channels:[]),...(Array.isArray(g.streams)?g.streams:[]),...(Array.isArray(g.sources)?g.sources:[])];
    const out=[],seen=new Set();
    raw.forEach((item,i)=>{
      if(typeof item==='string')item={url:item};
      if(!item||typeof item!=='object'||item.dead===true||item.available===false)return;
      const url=String(item.embed_url||item.url||item.stream_url||item.streamUrl||item.player_url||item.playerUrl||item.href||'').trim();
      if(!/^https:\/\//i.test(url)||seen.has(url))return;
      seen.add(url);
      out.push({url,title:String(item.name||item.title||item.label||item.language||item.quality||('Channel '+(i+1)))});
    });
    const main=String(g.embed_url||'').trim();
    if(main&&/^https:\/\//i.test(main)){
      const existing=out.findIndex(x=>x.url===main);
      if(existing>=0)out.unshift(out.splice(existing,1)[0]);
      else out.unshift({url:main,title:'Main stream'});
    }
    return out;
  }
  function openGame(id){
    const g=games.find(x=>String(x.id)===String(id));if(!g)return;
    const channels=basketballChannels(g);
    let embed=channels.length?channels[0].url:String(g.embed_url||'');
    try{const u=new URL(embed||'https://matchora.pro/embed/match/'+encodeURIComponent(g.id));if(u.protocol==='https:'&&/(^|\\.)matchora\\.(st|pro|link)$/.test(u.hostname))embed=u.href;else embed='';}catch(_){embed='';}
    if(!embed)return;
    let modal=$('bbPlayer');
    if(!modal){
      modal=document.createElement('div');modal.id='bbPlayer';modal.className='sheet open';
      modal.innerHTML='<div class="sheet-card bb-player-card"><button type="button" class="sheet-close" id="bbClose" aria-label="Close">✕</button><div class="bb-player-title" id="bbPlayerTitle"></div><iframe id="bbFrame" title="Basketball match player" allow="autoplay; fullscreen; picture-in-picture" allowfullscreen referrerpolicy="strict-origin-when-cross-origin"></iframe><div id="bbChannelTray" class="bb-channel-tray" hidden></div></div>';
      document.body.appendChild(modal);
      modal.addEventListener('click',e=>{if(e.target===modal)closePlayer();});
      $('bbClose').addEventListener('click',closePlayer);
    }
    $('bbPlayerTitle').textContent=g.home+' vs '+g.away;
    const frame=$('bbFrame'),tray=$('bbChannelTray');
    frame.src=embed;modal.classList.add('open');
    if(channels.length>1){
      tray.hidden=false;
      tray.innerHTML='<div class="bb-channel-heading">ALTERNATIVE CHANNELS · '+channels.length+'</div><div class="bb-channel-list">'+channels.map((c,i)=>'<button type="button" class="bb-channel-option'+(c.url===embed?' active':'')+'" data-bbchannel="'+i+'"><span class="bb-channel-number">'+(i+1)+'</span><span>'+esc(c.title)+'</span></button>').join('')+'</div>';
      tray.querySelectorAll('[data-bbchannel]').forEach(btn=>btn.addEventListener('click',()=>{
        const selected=channels[Number(btn.dataset.bbchannel)];if(!selected)return;
        frame.src=selected.url;
        tray.querySelectorAll('.bb-channel-option').forEach(x=>x.classList.toggle('active',x===btn));
      }));
    }else{tray.hidden=true;tray.innerHTML='';}
  }
  function closePlayer(){const m=$('bbPlayer');if(!m)return;const f=$('bbFrame');if(f)f.src='about:blank';m.classList.remove('open');}
  $('bbRefresh')?.addEventListener('click',()=>load(true));
  $('bbLeagues')?.addEventListener('click',e=>{const b=e.target.closest('[data-bbleague]');if(!b)return;league=b.dataset.bbleague;render();});
  $('bbList')?.addEventListener('click',e=>{const b=e.target.closest('[data-bbgame]');if(b)openGame(b.dataset.bbgame);});
  window.addEventListener('deeprowss:view',e=>{
    if(e.detail&&e.detail.name==='basketball'){load();clearInterval(timer);timer=setInterval(()=>{if(document.body.dataset.view==='basketball')load(true);},60000);}
    else {clearInterval(timer);timer=null;}
  });
  window.addEventListener('keydown',e=>{if(e.key==='Escape')closePlayer();});
  if(location.hash==='#basketball')load();
})();
