/* Deeprowss receiver · Basketball schedule.
   Uses the shared matchoraSchedule provider. Matchora's schedule contains a sport
   field, so basketball is filtered into its own page instead of mixing with football. */
(() => {
  'use strict';
  const $ = id => document.getElementById(id);
  const DIRECTORY = 'https://raw.githubusercontent.com/Deeprows/myflutter-app/main/assets/data/api_endpoints.json';
  const DEFAULT_API = 'https://matchora.st/api/v1/schedule?watchable=1';
  let games = [], nflGames = [], collegeGames = [], activeSport = 'basketball', league = 'All', loading = false, failed = false, lastLoad = 0, timer = null;
  const channelStyle=document.createElement('style');
  channelStyle.textContent=`
    #bbPlayer.sheet{position:fixed;inset:0;z-index:99999;display:none;align-items:stretch;justify-content:stretch;padding:0;margin:0;background:#000}
    #bbPlayer.sheet.open{display:flex}
    #bbPlayer .bb-player-card{position:relative;box-sizing:border-box;display:block;width:100vw;height:100vh;height:100dvh;max-width:none;max-height:none;min-height:0;margin:0;padding:0;border:0;border-radius:0;overflow:hidden;background:#000}
    #bbPlayer .bb-player-title{position:absolute;z-index:3;top:12px;left:16px;max-width:calc(100% - 90px);padding:8px 12px;border-radius:10px;background:#0009;color:#fff;font-weight:800;font-size:15px;pointer-events:none}
    #bbPlayer .sheet-close{position:absolute;z-index:8;top:12px;right:12px;float:none;margin:0;width:42px;height:42px;border:1px solid #ffffff55;border-radius:50%;background:#000b;color:#fff;font-size:20px}
    #bbPlayer #bbFrame{position:absolute;inset:0;display:block;width:100%;height:100%;min-height:0;max-height:none;aspect-ratio:auto;border:0;border-radius:0;background:#000}
    #bbPlayer .bb-channel-tray{position:absolute;z-index:7;left:0;right:0;bottom:0;box-sizing:border-box;width:100%;margin:0!important;padding:14px 54px 14px 16px;border:0;border-top:1px solid #ffffff28;border-radius:0;background:linear-gradient(0deg,#05080df2,#101820d9);color:#fff;max-height:132px;opacity:1;transform:translateY(0);transition:opacity .22s ease,transform .22s ease;overflow:visible}
    #bbPlayer .bb-channel-tray.bb-tray-hidden{opacity:0;transform:translateY(110%);pointer-events:none}
    #bbPlayer .bb-channel-tray[hidden]{display:none!important}
    #bbPlayer .bb-channel-heading{font:900 11px system-ui;letter-spacing:.12em;margin:0 0 9px;color:#d9e9f6}
    #bbPlayer .bb-channel-list{display:flex;gap:9px;width:100%;overflow-x:auto;overflow-y:hidden;scrollbar-width:thin;padding:0 0 3px}
    #bbPlayer .bb-channel-option{flex:0 0 clamp(145px,16vw,210px);min-height:48px;display:flex;align-items:center;gap:9px;padding:8px 10px;border:1px solid #ffffff35;border-radius:11px;background:#ffffff16;color:#fff;text-align:left;font:750 12px system-ui;cursor:pointer}
    #bbPlayer .bb-channel-option.active{border:2px solid #69bdf2;background:#16334a}
    #bbPlayer .bb-channel-number{display:grid;place-items:center;flex:none;width:27px;height:27px;border-radius:8px;background:#ffffff18;color:#8bd4ff;font-weight:900}
    #bbPlayer .bb-channel-dismiss{position:absolute;top:10px;right:10px;width:34px;height:34px;border:1px solid #ffffff55;border-radius:50%;background:#111d;color:#fff;font-size:18px;line-height:1;cursor:pointer}
    @media(max-width:520px){#bbPlayer .bb-player-title{top:7px;left:7px;font-size:13px}#bbPlayer .sheet-close{top:7px;right:7px;width:36px;height:36px}#bbPlayer .bb-channel-tray{padding:10px 46px 10px 9px;max-height:112px}#bbPlayer .bb-channel-dismiss{top:8px;right:7px;width:30px;height:30px}}
  `;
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
  async function providerUrl(adapter, fallback){
    try { const r=await fetch(DIRECTORY+'?_bb='+Date.now(),{cache:'no-store'}); if(r.ok){
      const d=await r.json(), p=(Array.isArray(d.providers)?d.providers:[]).filter(x=>x&&x.enabled===true&&x.adapter===adapter&&String(x.url||'').startsWith('https://')).sort((a,b)=>(Number(a.priority)||100)-(Number(b.priority)||100))[0];
      if(p)return p.url;
    }} catch(_){}
    return fallback;
  }
  function stamp(value){
    if(typeof value==='number')return value>100000000000?Math.floor(value/1000):Math.floor(value);
    const n=Date.parse(String(value||''));return Number.isFinite(n)?Math.floor(n/1000):0;
  }
  function normalizeBasketball(g){
    const home=String(g.home||g.home_team||g.homeTeam?.name||g.homeTeam||g.team_home||g.teamOne||'').trim(),away=String(g.away||g.away_team||g.awayTeam?.name||g.awayTeam||g.team_away||g.teamTwo||'').trim();
    const kickoff=stamp(g.kickoff||g.startsAt||g.start_time||g.startTime||g.timestamp||g.date);
    if(!home||!away||!kickoff)return null;
    const channels=Array.isArray(g.channels)?g.channels:(Array.isArray(g.sources)?g.sources:[]);
    return {...g,id:String(g.id||home+'-'+away+'-'+kickoff),home,away,kickoff,league:String(g.league||'Basketball'),sport:'basketball',
      home_badge:String(g.home_badge||g.homeBadge||g.homeLogo||''),away_badge:String(g.away_badge||g.awayBadge||g.awayLogo||''),
      channels,channel_count:Number(g.channel_count||g.channelCount||channels.length||0),embed_url:String(g.embed_url||g.embedUrl||g.url||'')};
  }
  async function load(force=false){
    if(loading)return;
    if(!force&&Date.now()-lastLoad<45000&&(games.length||nflGames.length||collegeGames.length)){render();return;}
    loading=true;failed=false;render();
    try{
      const [matchoraUrl,flyUrl]=await Promise.all([providerUrl('matchoraSchedule',DEFAULT_API),providerUrl('flyembedMatches','https://flyembed-panel.pages.dev/flyembed/matches')]);
      const [mr,fr]=await Promise.all([
        fetch(matchoraUrl+(matchoraUrl.includes('?')?'&':'?')+'_bb='+Date.now(),{cache:'no-store',headers:{Accept:'application/json'}}),
        fetch(flyUrl+(flyUrl.includes('?')?'&':'?')+'_bb='+Date.now(),{cache:'no-store',headers:{Accept:'application/json'}})
      ]);
      if(!mr.ok&&!fr.ok)throw Error('Sports feeds unavailable');
      const md=mr.ok?await mr.json():{},fd=fr.ok?await fr.json():{};
      const rows=Array.isArray(md)?md:(Array.isArray(md.events)?md.events:(Array.isArray(md.matches)?md.matches:(Array.isArray(md.data)?md.data:[])));
      const sportOf=g=>String(g.sport||g.category||g.sport_type||g.sportType||g.league||g.competition||'').toLowerCase();
      games=rows.filter(g=>/basket|nba|wnba/i.test(sportOf(g))&&g.home&&g.away).map(normalizeBasketball).filter(Boolean).sort((a,b)=>a.kickoff-b.kickoff);
      const matches=Array.isArray(fd.matches)?fd.matches:[];
      const parseGrid=test=>matches.filter(g=>test(String(g.league||g.sport||g.category||'').toUpperCase())).map(g=>{
        const date=String(g.date||''),time=String(g.time||''),kickoff=stamp(g.kickoff||g.startsAt||(date&&time?date+'T'+(time.length===5?time+':00':time):''));
        const home=String(g.teamOne||g.home||g.homeTeam?.name||g.homeTeam||'').trim(),away=String(g.teamTwo||g.away||g.awayTeam?.name||g.awayTeam||'').trim(),url=String(g.iframeUrl||g.embedUrl||g.url||'').trim();
        if(!home||!away||!kickoff||!url.startsWith('https://'))return null;
        return {id:'flyembed:'+String(g.id||home+away),home,away,kickoff,league:String(g.league||'American Football'),status:String(g.status||''),
          live:/LIVE|Q[1-4]|HALF/i.test(String(g.status||'')),finished:/FINAL|FT|ENDED/i.test(String(g.status||'')),
          home_badge:String(g.teamOneLogo||''),away_badge:String(g.teamTwoLogo||''),embed_url:url,channels:[{url,name:'Live stream'}],channel_count:1};
      }).filter(Boolean).sort((a,b)=>a.kickoff-b.kickoff);
      nflGames=parseGrid(v=>v.includes('NFL'));
      collegeGames=parseGrid(v=>v.includes('NCAAF')||v.includes('NCAA')||v.includes('COLLEGE'));
      lastLoad=Date.now();
    }catch(_){failed=!(games.length||nflGames.length||collegeGames.length);}
    finally{loading=false;render();}
  }
  function render(){
    const root=$('bbList');if(!root)return;
    const now=Math.floor(Date.now()/1000);
    const source=activeSport==='basketball'?games:activeSport==='nfl'?nflGames:collegeGames;
    const recent=source.filter(g=>!isDone(g)||now-Number(g.kickoff)<4*3600);
    const names=['All',...new Set(recent.map(g=>String(g.league||'Basketball')).sort())];
    if(!names.includes(league))league='All';
    const list=league==='All'?recent:recent.filter(g=>String(g.league||'Basketball')===league);
    $('bbCount').textContent=recent.length+' games';
    const tabs=$('bbSports');if(tabs)tabs.querySelectorAll('[data-bbsport]').forEach(b=>b.classList.toggle('on',b.dataset.bbsport===activeSport));
    $('bbLeagues').innerHTML=names.length>2?names.map(n=>'<button type="button" class="chip'+(league===n?' on':'')+'" data-bbleague="'+esc(n)+'">'+esc(n)+'</button>').join(''):'';
    if(loading&&!games.length&&!nflGames.length&&!collegeGames.length){root.innerHTML='<div class="fx-empty">Loading sports schedules…</div>';return;}
    if(failed&&!recent.length){root.innerHTML='<div class="fx-empty">Sports schedule is temporarily unavailable.<br>Check your connection and refresh.</div>';return;}
    if(!list.length){root.innerHTML='<div class="fx-empty">No live or upcoming '+(activeSport==='basketball'?'basketball':activeSport==='nfl'?'NFL':'American football')+' games are listed right now.</div>';return;}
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
          '<div class="fx-bottom"><span>'+(activeSport==='basketball'?'🏀 Basketball':activeSport==='nfl'?'🏈 NFL':'🏈 American Football')+'</span><span>'+Number(g.channel_count||0)+' channels</span></div></button>';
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
  let trayHideTimer=null;
  function showChannelTray(){
    const tray=$('bbChannelTray');if(!tray||tray.hidden)return;
    tray.classList.remove('bb-tray-hidden');clearTimeout(trayHideTimer);
    trayHideTimer=setTimeout(()=>tray.classList.add('bb-tray-hidden'),6500);
  }
  function hideChannelTray(){
    const tray=$('bbChannelTray');if(!tray||tray.hidden)return;
    tray.classList.add('bb-tray-hidden');clearTimeout(trayHideTimer);
  }
  function bindPlayerWakeEvents(){
    if(window.__bbWakeBound)return;window.__bbWakeBound=true;
    const wake=()=>{if($('bbPlayer')?.classList.contains('open'))showChannelTray();};
    ['pointermove','pointerdown','mousemove','touchstart','keydown','keyup','click'].forEach(type=>window.addEventListener(type,wake,{capture:true,passive:true}));
    window.addEventListener('message',e=>{
      const d=e.data;let v='';
      if(typeof d==='string')v=d.toLowerCase();
      else if(d&&typeof d==='object')v=String(d.event||d.type||d.action||d.command||'').toLowerCase();
      if(/pause|paused|playback.?pause/.test(v))wake();
    });
  }
  function openGame(id){
    const source=activeSport==='basketball'?games:activeSport==='nfl'?nflGames:collegeGames;
    const g=source.find(x=>String(x.id)===String(id));if(!g)return;
    const channels=basketballChannels(g);
    let embed=channels.length?channels[0].url:String(g.embed_url||'');
    try{const u=new URL(embed||'https://matchora.pro/embed/match/'+encodeURIComponent(g.id));if(u.protocol==='https:')embed=u.href;else embed='';}catch(_){embed='';}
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
    frame.onload=()=>{
      try{
        const doc=frame.contentDocument;
        if(doc){
          const wakeFromMedia=()=>showChannelTray();
          doc.addEventListener('pause',wakeFromMedia,true);
          doc.querySelectorAll('video,audio').forEach(media=>media.addEventListener('pause',wakeFromMedia));
        }
      }catch(_){/* Cross-origin player: rely on its postMessage events and receiver remote/mouse input. */}
    };
    frame.src=embed;modal.classList.add('open');
    if(channels.length>1){
      tray.hidden=false;tray.classList.remove('bb-tray-hidden');
      tray.innerHTML='<div class="bb-channel-heading">ALTERNATIVE CHANNELS · '+channels.length+'</div><button type="button" class="bb-channel-dismiss" aria-label="Hide alternative channels" title="Hide channels">✕</button><div class="bb-channel-list">'+channels.map((c,i)=>'<button type="button" class="bb-channel-option'+(c.url===embed?' active':'')+'" data-bbchannel="'+i+'"><span class="bb-channel-number">'+(i+1)+'</span><span>'+esc(c.title)+'</span></button>').join('')+'</div>';
      tray.querySelector('.bb-channel-dismiss').addEventListener('click',e=>{e.stopPropagation();hideChannelTray();});
      tray.querySelectorAll('[data-bbchannel]').forEach(btn=>btn.addEventListener('click',()=>{
        const selected=channels[Number(btn.dataset.bbchannel)];if(!selected)return;
        frame.src=selected.url;
        tray.querySelectorAll('.bb-channel-option').forEach(x=>x.classList.toggle('active',x===btn));
        showChannelTray();
      }));
      bindPlayerWakeEvents();showChannelTray();
    }else{tray.hidden=true;tray.innerHTML='';}
  }
  function closePlayer(){const m=$('bbPlayer');if(!m)return;clearTimeout(trayHideTimer);const f=$('bbFrame');if(f)f.src='about:blank';m.classList.remove('open');}
  $('bbRefresh')?.addEventListener('click',()=>load(true));
  $('bbSports')?.addEventListener('click',e=>{const b=e.target.closest('[data-bbsport]');if(!b)return;activeSport=b.dataset.bbsport;league='All';render();if(activeSport!=='basketball'&&!nflGames.length&&!collegeGames.length)load(true);});
  $('bbLeagues')?.addEventListener('click',e=>{const b=e.target.closest('[data-bbleague]');if(!b)return;league=b.dataset.bbleague;render();});
  $('bbList')?.addEventListener('click',e=>{const b=e.target.closest('[data-bbgame]');if(b)openGame(b.dataset.bbgame);});
  window.addEventListener('deeprowss:view',e=>{
    if(e.detail&&e.detail.name==='basketball'){load();clearInterval(timer);timer=setInterval(()=>{if(document.body.dataset.view==='basketball')load(true);},60000);}
    else {clearInterval(timer);timer=null;}
  });
  window.addEventListener('keydown',e=>{if(e.key==='Escape')closePlayer();});
  if(location.hash==='#basketball')load();
})();
