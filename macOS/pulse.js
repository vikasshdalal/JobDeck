// Conversation pulse runs only in the native account pane.
const pulse = {id:null, revision:null, serial:0, data:null, busy:false, failed:false};
function pulseRender(){
  const button=$('pulse-open'), body=$('pulse-report'), toggle=$('pulse-toggle');
  const contact=state.data?.contacts.find(c=>c.id===pulse.id);
  button.hidden=!contact;
  if(!contact)return;
  $('pulse-name').textContent=contact.label;
  const report=pulse.data?.report;
  const score=report?.score;
  button.textContent=score!=null?'Pulse  '+score.toFixed(1)+' / 10':report?'Pulse · Building':'Conversation pulse';
  button.classList.toggle('active',!!report);
  toggle.disabled=pulse.busy||!pulse.data;
  toggle.textContent=pulse.data?.enabled?'Turn off':'Enable for this chat';
  $('pulse-refresh').disabled=pulse.busy;
  body.replaceChildren();
  if(pulse.failed||!pulse.data){
    body.append(text('p','pulse-note',pulse.failed?'Could not verify this conversation. Refresh to try again.':'Checking this chat…'));
    return;
  }
  if(!report){
    body.append(text('h3','','See how the conversation flows'),
      text('p','','Analyze this chat’s full captured history on this Mac. See who starts conversations, reply patterns, recurring topics and expressions of warmth or support.'),
      text('p','pulse-note','Optional for each direct chat. No upload, training, messages or changes to replies. Turning it off clears the display and stops analysis. Your existing history stays intact.'));
    return;
  }
  const r=report,c=r.counts;
  const hero=text('div','pulse-hero','');
  const ring=text('div','pulse-ring','');
  const svgNS='http://www.w3.org/2000/svg';
  const svg=document.createElementNS(svgNS,'svg');
  svg.setAttribute('viewBox','0 0 100 100');svg.setAttribute('aria-hidden','true');
  for(const track of [true,false]){
    const circle=document.createElementNS(svgNS,'circle');
    for(const [key,val] of Object.entries({cx:50,cy:50,r:44,pathLength:100,fill:'none',stroke:track?'#1b3a50':'#55ecbd','stroke-width':6,'stroke-dasharray':track?'100 0':((score||0)*10)+' 100'}))
      circle.setAttribute(key,String(val));
    svg.append(circle);
  }
  ring.append(svg,text('strong','',score==null?'—':score.toFixed(1)),text('span','','OUT OF 10'));
  const summary=text('div','pulse-intro','');
  summary.append(text('div','pulse-label','CONVERSATION ENGAGEMENT'),
    text('h3','',score==null?'Building a baseline':r.signals.join(' · ')),
    text('p','',score==null?'A score needs 3 active days, 3 observable openings, 5 reply opportunities and 3 two-way exchanges.':'This score describes participation. It cannot tell you whether someone feels attached, interested romantically or committed.'),
    text('small','',r.records.toLocaleString()+' captured records'+(r.first?'  ·  '+r.first+' – '+r.last:'')));
  hero.append(ring,summary);body.append(hero);
  const tiles=text('div','pulse-tiles','');
  const seconds=r.medianSeconds;
  const response=seconds==null?'—':seconds<60?'<1m':seconds<3600?Math.round(seconds/60)+'m':(seconds/3600).toFixed(1)+'h';
  for(const [name,val] of [['Their texts',c.them||0],['Your side¹',c.you||0],['Days active',r.activeDays],['Median reply',response]]){
    const tile=text('div','','');tile.append(text('strong','',val.toLocaleString()),text('span','',name));tiles.append(tile);
  }
  body.append(tiles);
  const grid=text('div','pulse-grid','');
  function card(name){
    const el=text('section','pulse-card','');el.append(text('h4','',name));grid.append(el);return el;
  }
  const breakdown=card('How the score adds up');
  for(const [title,k,n,w] of r.metrics){
    const row=text('div','pulse-row','');
    row.append(text('span','',title+' · '+w+'%'),text('b','',k+' / '+n));
    const bar=document.createElement('progress');bar.max=n||1;bar.value=k;bar.setAttribute('aria-label',title);
    breakdown.append(row,bar);
  }
  const tone=card('Their tone cues');
  function listing(el,items,empty){
    if(!items.length)el.append(text('p','pulse-note',empty));
    for(const [name,count] of items){
      const row=text('div','pulse-row','');row.append(text('span','',name),text('b','',count.toLocaleString()));el.append(row);
    }
  }
  listing(tone,r.cues,'No matching wording or emoji found.');
  tone.append(text('p','pulse-note',(c.questions||0)+' question cues · '+(c.reactions||0)+' reactions. Counts can overlap.'));
  const interests=card('Likes in their own words');
  listing(interests,r.likes,'No clear likes in the supported categories.');
  interests.append(text('p','pulse-note','Counts phrases like “I enjoy hiking”. A mention alone doesn’t count.'));
  listing(card('Topics they mention'),r.topics,'No matches in the topic list.');
  body.append(grid);
  const recent=c.recent||0, prior=c.prior||0;
  body.append(text('p','pulse-trend',recent+' incoming texts in the last 30 days'+(r.trendAvailable?'  ·  '+prior+' in the previous 30 days':'  ·  Too little history for a 60-day comparison')));
  const info=text('details','pulse-explain','');
  info.append(text('summary','','What counts and what can be missed'),
    text('p','','A six-hour break starts a new conversation. The first captured opening is unknown. Consecutive texts from one side count as one turn. Reply timing runs from the last outgoing text to their next text within six hours. Pending opportunities are excluded.'),
    text('p','','The score combines the four fractions shown above. Depth counts conversations with at least four alternating turns among two-way conversations. Shared days are days both sides wrote, divided by days they wrote. Activity uses the account time zone.'),
    text('p','','¹ Your side excludes '+(c.assisted||0)+' sends identified by Jobdeck receipts, including assisted drafts. Other automation may be unmarked. '+(c.untimed||0)+' texts with missing or future times are excluded from timing. Only available text counts toward the score. Gaps, other languages, sarcasm and quoting can affect results.'));
  body.append(info,text('p','pulse-note','On this Mac only · English and Hinglish phrase matches and emoji can miss context.'));
}

async function pulseLoad(change){
  const id=pulse.id, serial=++pulse.serial;
  if(!id)return;
  pulse.busy=true;pulse.failed=false;
  if(change!==undefined)pulse.data=null;
  pulseRender();
  try{
    const data=change===undefined?await api('/api/pulse?contact='+encodeURIComponent(id)):
      await api('/api/control/pulse',change);
    if(serial!==pulse.serial||id!==state.contact)return;
    pulse.data=data;
  }catch(e){
    if(serial!==pulse.serial)return;
    pulse.data=null;pulse.failed=true;
  }finally{
    if(serial===pulse.serial){pulse.busy=false;pulseRender();}
  }
}
function pulseSync(contact){
  const id=contact&&contact.kind!=='group'&&contact.enrollment!=='pending'?contact.id:null;
  if(id!==pulse.id){
    ++pulse.serial;
    if($('pulse-dialog').open)$('pulse-dialog').close();
    $('pulse-report').replaceChildren();
    $('pulse-name').textContent='';
    pulse.id=id;pulse.data=null;pulse.failed=false;pulse.busy=false;
    pulse.revision=contact?.history_revision;
    $('pulse-open').hidden=!id;
    if(id)pulseLoad();
  }else if(id&&!pulse.busy&&pulse.data?.enabled&&contact.history_revision!==pulse.revision){
    pulse.revision=contact.history_revision;
    pulseLoad();
  }
}
$('pulse-open').onclick=()=>{
  if(!pulse.id||pulse.id!==state.contact)return;
  pulseRender();$('pulse-dialog').showModal();
  if(!pulse.busy && !pulse.data)pulseLoad();
};
$('pulse-refresh').onclick=()=>pulseLoad();
$('pulse-toggle').onclick=()=>{
  if(!pulse.data||pulse.busy||pulse.id!==state.contact)return;
  pulseLoad({contact_id:pulse.id,revision:pulse.data.revision,binding:pulse.data.binding,enabled:!pulse.data.enabled});
};
