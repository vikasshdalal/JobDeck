const $=id=>document.getElementById(id);
const state={csrf:'',data:null,contact:null,history:null,request:0,statusRequest:0,offset:0,query:'',snapshot:null,pending:false,hasNewer:false};
const labels={no_new_unanswered_message:'Up to date',owner_or_assistant_already_replied:'Already replied',daily_or_target_generation_limit:'Reply needs attention',availability_or_commitment_needs_owner:'Plans need your input',needs_owner:'Needs your input',uncertain_needs_reconciliation:'Send outcome needs review',pending_headless_verification:'Pending verification',not_checked:'Not checked yet',paused_or_recent_input:'Skipped during Mac activity',ready_for_generation_no_send_rehearsal:'Read-only check passed'};
function text(tag,cls,value){const node=document.createElement(tag);if(cls)node.className=cls;node.textContent=value;return node;}
function automationBadge(contact){const info=(!state.statusUnavailable&&contact.automation)||{state:'offline',label:'Status unavailable',reason:'Refresh to check automation.'};const badge=text('span','automation-indicator automation-'+info.state,info.label);badge.title=info.reason;badge.setAttribute('aria-label',info.label+'. '+info.reason);return badge;}
function human(value){return labels[value]||value?.replaceAll('_',' ')||'—';}
function when(value){return value?new Date(value).toLocaleString([],{month:'short',day:'numeric',hour:'numeric',minute:'2-digit'}):'Not checked';}
function checkinWhen(value){return value?new Date(value).toLocaleString([],{month:'short',day:'numeric',hour:'numeric',minute:'2-digit',timeZone:'America/Toronto'})+' Toronto time':'Not available';}
function checkinWindow(detail){
  if(detail.window_label)return detail.window_label;
  let start=detail.window_start_hour,end=detail.window_end_hour;
  if(!Number.isInteger(start)||!Number.isInteger(end)||start<0||start>23||end<1||end>24||start>=end){start=9;end=21;}
  const hour=value=>((value%12)||12)+(value%24<12?' a.m.':' p.m.');
  return hour(start)+' to '+hour(end)+' Toronto (no nudges at or after '+hour(end)+')';
}
function greetingStatus(contact){
  const labels={morning:'Morning',night:'Night'};
  const states={
    sent:'Sent',away_active:'Away mode',waiting_for_text:'Waiting for text',
    waiting_for_recent_contact:'No incoming text in 48 hours',waiting_after_resume:'Waiting for new activity',
    recent_activity:'Recent activity',waiting_for_response:'Two unanswered check-ins',
    greeting_already_present:'Already greeted',reply_first:'Reply takes priority',
    scheduled_message_nearby:'Another message scheduled',checkin_capture_unverified:'Connection unverified',
    contact_daily_send_limit_reached:'Daily limit reached',daily_or_target_generation_limit:'Daily limit reached',
    routine_skipped_this_window:'No suitable draft',already_attempted:'Already attempted',
    uncertain_needs_reconciliation:'Send unconfirmed',opt_out:'Contact opted out'
  };
  return Object.entries(labels).flatMap(([kind,label])=>{
    const result=contact.greeting_history?.[kind];
    if(!contact.preferences?.rhythm?.[kind]||!result)return [];
    return [label+' '+result.day+' · '+(states[result.status]||human(result.status))];
  }).join('  /  ');
}
function checkinSummary(contact,data){
  if(state.statusUnavailable)return 'Nudge timing unavailable. Refresh to check the current schedule.';
  const routine=contact.preferences?.rhythm;
  if(routine){
    const labels=[routine.morning?'Morning':null,routine.night?'Good night':null,routine.idle?'6h follow-up':null].filter(Boolean);
    if(!labels.length)return 'Daily greetings and follow-ups off';
    const summary=(data.paused||contact.paused?'Paused · ':'')+labels.join(' · ')+' | Awake '+routine.wake+' – '+routine.sleep+' · '+routine.zone;
    return [summary,greetingStatus(contact)].filter(Boolean).join('  /  ');
  }
  const detail=contact.checkin;
  const paused=data.paused||contact.paused;
  if(contact.last_reason==='space_requested'){
    return (paused?'Nudges paused. ':'')+'The next worker check will refresh nudge timing.';
  }
  if(!detail&&!paused&&contact.automation?.state==='enabled'&&contact.last_status==='paused_or_needs_owner'&&contact.last_reason==='owner_pause'){
    return 'Automation resumed. The next worker check will refresh nudge timing.';
  }
  if(!detail)return (paused?'Nudges paused. ':'')+(contact.last_reason?'Nudge status: '+human(contact.last_reason):'');
  const lastActivity=detail.timing_mode==='last_activity_hourly';
  let summary=paused?'Nudges paused. ':'';
  if(detail.timing_mode)summary+='Timing mode: '+(lastActivity?'hourly checks against last sent or received message':human(detail.timing_mode))+'. ';
  summary+='Check window: '+checkinWindow(detail)+'. ';
  if(detail.context_block_reason)summary+='Nudge blocked: '+human(detail.context_block_reason)+'. ';
  if(lastActivity)summary+='Last sent or received message: '+checkinWhen(detail.last_activity_at)+'. Three-hour threshold: '+checkinWhen(detail.timer_due_at)+'. ';
  else summary+='Earliest timer: '+checkinWhen(detail.timer_due_at)+'. ';
  summary+='Next hourly check: '+checkinWhen(detail.next_check_at)+'. Last eligibility check: '+checkinWhen(detail.eligibility_checked_at)+'. ';
  if(paused&&lastActivity)summary+='On resume, timing is checked against the actual last sent or received message. ';
  summary+=(detail.capture_continuity_verified?'Capture continuity verified. ':'Capture continuity not yet verified. ')+'The check window, spacing and fresh safety checks still apply; a due timer does not guarantee a nudge.';
  return summary;
}
function messageBody(m){
  const reasons={disappearing_message:'Disappearing message omitted from this archive for privacy. View it in WhatsApp.',view_once_message:'View-once message omitted for privacy. View it in WhatsApp.',privacy_metadata_unavailable:'Privacy-marked message omitted. View it in WhatsApp.',decrypt_failed:'This linked device could not decrypt the message. View it in WhatsApp.',not_delivered_to_linked_device:'Message content was not delivered to this linked device. View it in WhatsApp.',unsupported_message_type:'This message format is not captured yet. View it in WhatsApp.',content_not_captured:'Message content was not captured. View it in WhatsApp.',empty_text:'No readable text was supplied to this linked device. View it in WhatsApp.'};
  if(m.kind==='deleted')return 'Message deleted in WhatsApp';
  if(m.kind==='reaction')return m.text?'Reacted '+m.text:'Removed a reaction';
  if(reasons[m.capture_reason])return reasons[m.capture_reason];
  const media={image:'Image',video:'Video',gif:'GIF',sticker:'Sticker',audio:'Audio message',document:'Document'};
  if(media[m.kind])return media[m.kind]+(m.text?' · Caption: '+m.text:' · Content is not stored in this archive. View it in WhatsApp.');
  return m.text||m.excerpt||'Message content was not captured. The older capture did not record why. View it in WhatsApp.';
}
function toast(value){$('toast').textContent=value;$('toast').style.display='block';clearTimeout(toast.timer);toast.timer=setTimeout(()=>$('toast').style.display='none',5500);}
const api=createLocalApi({formatError:human,onSession:session=>{state.csrf=session.csrf;}});
async function action(name,data={}){try{const result=await api('/api/control/'+name,data);toast(human(result.status));await refresh();return result;}catch(error){toast(error.message);}}
function assistantControl(data=state.data){
  if(!data||state.statusUnavailable)return {kind:'unavailable',heading:'Unavailable',label:'Status unavailable',disabled:true};
  const pairing=data.pairing||{};
  if(pairing.can_start_bridge || pairing.bridge_service==='starting'){
    return {kind:'offline',heading:'Waiting for WhatsApp',label:'Start assistant',disabled:true};
  }
  if(state.verifyingAccount)return {kind:'verify',heading:'Verifying WhatsApp',label:'Verifying linked account…',disabled:true};
  if(pairing.wrong_number)return {kind:'setup',heading:'Check linked account',label:'Open WhatsApp setup',disabled:false};
  if(pairing.relink_pending&&pairing.paired&&pairing.connected){
    return {kind:'verify',heading:'Verification required',label:'Verify linked account',disabled:false};
  }
  if(!data.ready_to_start)return {kind:'setup',heading:pairing.connected?'Verification required':'Waiting for connection',
    label:pairing.connected?'Open WhatsApp verification':'Connect WhatsApp',disabled:false};
  if(data.service.running&&!data.paused&&!data.stop_requested){
    return {kind:'running',heading:'Ready',label:'Assistant running',disabled:true};
  }
  if(data.service.running && data.stop_requested){
    return {kind:'stopping',heading:'Stopping',label:'Stopping assistant…',disabled:true};
  }
  if(!data.service.running)return {kind:'start',heading:'Stopped',label:'Start assistant',disabled:false};
  return {kind:'resume',heading:'Paused',label:'Resume auto replies',disabled:false};
}
async function verifyLinkedAccount(){
  if(state.verifyingAccount||assistantControl().kind!=='verify')return false;
  state.verifyingAccount=true;renderStatus();
  try{
    await api('/api/control/finish_relink',{});
    await refresh();
    toast('Linked account verified. Existing reply settings were kept.');
    return !state.statusUnavailable&&state.data.ready_to_start;
  }catch(error){toast('Account verification could not finish: '+error.message);return false;}
  finally{state.verifyingAccount=false;renderStatus();}
}
async function refresh(){const request=++state.statusRequest;try{
  const data=await api('/api/status');if(request!==state.statusRequest)return;
  state.data=data;state.statusUnavailable=false;renderStatus();
  if(!state.contact&&data.contacts.length){
    const requested=globalThis.location ? new URLSearchParams(globalThis.location.search).get('contact') : null;
    await selectContact(data.contacts.find(c=>c.id===requested)?.id || data.contacts[0].id);return;
  }
  const current=data.contacts.find(c=>c.id===state.contact);
  if(current&&state.history&&current.history_revision>state.history.snapshot){
    state.hasNewer=true;renderHistoryControls();
    if(!state.pending&&!state.offset&&!state.query&&$('messages').scrollTop<=40)await history({latest:true,automatic:true});
  }
}catch(error){if(request!==state.statusRequest)return;state.statusUnavailable=true;$('checkin-status').textContent='Nudge timing unavailable. Refresh to check the current schedule.';$('global-state').textContent='Unavailable';$('worker-heading').textContent='Unavailable';$('start').disabled=true;
  $('bridge-state').textContent='Unavailable';
  $('bridge-state').className=$('global-state').className='badge';
  $('start-bridge').disabled=true;
  $('service-help').hidden=false;
  $('service-help').textContent='Unable to check services. Refresh to try again.';$('verify-contact').disabled=true;document.querySelectorAll('.automation-indicator').forEach(badge=>{badge.className='automation-indicator automation-offline';badge.textContent='Status unavailable';badge.title='Could not refresh automation status.';badge.setAttribute('aria-label','Automation status unavailable. Could not refresh status.');});document.querySelectorAll('.automation-reason').forEach(node=>{node.textContent='Could not refresh automation status. Last known state may be out of date.';});toast(error.message);}}
function renderServices(data,control){
  if(state.statusUnavailable){
    $('bridge-state').textContent=$('global-state').textContent='Unavailable';
    $('start-bridge').disabled=$('start').disabled=true;
    return;
  }
  const pairing=data.pairing||{};
  const busy=Boolean(state.serviceAction);
  const connecting=pairing.bridge_service==='starting';
  if(pairing.connected || (!pairing.can_start_bridge && !connecting))state.bridgeDeadline=0;
  if(data.service.running)state.assistantDeadline=0;
  const bridgeStarting=state.serviceAction==='start_bridge'||Date.now()<state.bridgeDeadline;
  const assistantStarting=state.serviceAction==='start_assistant'||Date.now()<state.assistantDeadline;
  const bridgeLabel=pairing.connected?'Connected':bridgeStarting?'Starting':
    pairing.can_start_bridge?'Stopped':pairing.state==='connecting'?'Connecting':'Needs linking';
  const workerLabel=assistantStarting?'Starting':data.stop_requested&&data.service.running?'Stopping':
    !data.service.running?'Stopped':data.paused?'Paused':data.ready_to_start?'Running':control.heading;
  $('bridge-state').textContent=bridgeLabel;
  $('bridge-state').className=pairing.connected?'badge online':'badge';
  $('global-state').textContent=workerLabel;
  $('global-state').className=workerLabel==='Running'?'badge online':'badge';
  $('start-bridge').hidden=!pairing.can_start_bridge && !bridgeStarting;
  $('start-bridge').disabled=busy||bridgeStarting||!pairing.can_start_bridge;
  $('start-bridge').textContent=bridgeStarting?'Starting bridge…':'Start WhatsApp bridge';
  $('start').hidden=control.kind==='running'||(control.kind==='offline'&&data.service.running);
  $('start').disabled=control.disabled||busy||assistantStarting;
  $('start').textContent=assistantStarting?'Starting assistant…':control.label;
  $('pause').hidden=data.paused||data.stop_requested;
  $('stop').hidden=!data.service.running||data.stop_requested;
  $('pause').disabled=$('stop').disabled=busy;
  const help=state.serviceError || (bridgeStarting?'Waiting for WhatsApp to connect…':
    pairing.can_start_bridge?(data.service.running&&!data.paused?
      'Starting the bridge reconnects the saved account. Enabled automatic replies can continue.':
      'Start the bridge first. Paused replies stay paused.'):
    connecting?'Waiting for the saved WhatsApp connection…':
    assistantStarting?'Waiting for the assistant to start…':
    control.kind==='start'?'Starting the assistant enables automatic replies. Paused contacts and safety holds stay in place.':
    control.kind==='stopping'?'Finishing the current cycle. Start will be available when it ends.':'');
  $('service-help').textContent=help;
  $('service-help').hidden=!help;
}
async function serviceAction(name){
  if(state.serviceAction||!state.data)return;
  state.serviceAction=name;
  state.serviceError='';
  renderServices(state.data,assistantControl());
  try{
    const result=await api('/api/control/'+name,{});
    if(result.status==='bridge_start_requested')state.bridgeDeadline=Date.now()+45000;
    if(result.status==='assistant_start_requested')state.assistantDeadline=Date.now()+45000;
    toast(human(result.status));
  }catch(error){
    state.serviceError=error.message;
    toast(error.message);
  }finally{
    state.serviceAction=null;
    await refresh();
  }
}
function renderStatus(){const data=state.data;const control=assistantControl(data);if(data.account_hint)$('account-identity').textContent='WhatsApp · ending in '+data.account_hint;if(data.account_slot===2)$('schedules-link').href='http://127.0.0.1:8768/schedules';renderServices(data,control);$('total-records').textContent=data.total_records+' captured records';$('interval').textContent=data.interval_seconds<60?data.interval_seconds+' seconds':data.interval_seconds/60+(data.interval_seconds===60?' minute':' minutes');$('last-cycle').textContent=when(data.last_tick_at);$('sends').textContent=data.total_sent;$('uncertain').textContent=data.total_uncertain;$('worker-heading').textContent=control.heading;$('worker-note').textContent=control.kind==='verify'?'WhatsApp is connected. Verify the linked account and existing contacts to finish reconnecting. Existing pauses and safety holds are kept.':data.pairing?.can_start_bridge?'Start the saved bridge above. Your link, schedules and reply preferences stay in place.':data.desktop_note;const pairing=data.pairing||{}; $('pairing-box').hidden=!pairing.qr_available; $('pairing-state').textContent=pairing.connected?(pairing.verified?'Linked account and selected contacts verified.':'Linked account connected. Verification is next.'):pairing.qr_available?'Scan this QR with WhatsApp on your phone.':pairing.state==='connecting'?'Connecting to WhatsApp…':human(pairing.state)||'Pairing not started'; if(pairing.qr_available&&state.pairRevision!==pairing.revision){state.pairRevision=pairing.revision;$('pairing-qr').src='/api/pairing-qr?revision='+pairing.revision;if(!state.qrShown){state.qrShown=true;setTimeout(()=>$('pairing-box').scrollIntoView({behavior:'smooth',block:'center'}),200);}}$('contacts').replaceChildren();for(const contact of data.contacts){const button=text('button','contact'+(contact.id===state.contact?' selected':''),'');button.type='button';const avatar=text('span','avatar',contact.label.split(' ').slice(0,2).map(p=>p[0]).join(''));const content=text('div','','');content.append(text('div','contact-label',contact.label),automationBadge(contact),text('div','contact-activity',contact.last_activity_at?'Last message: '+when(contact.last_activity_at):'No dated messages'),text('div','contact-sub','Last cycle: '+human(contact.last_status)));if(contact.kind==='group')content.append(text('div','contact-sub',contact.address_hint));button.append(avatar,content);button.onclick=()=>selectContact(contact.id);$('contacts').append(button);}const current=data.contacts.find(c=>c.id===state.contact);if(current){const group=current.kind==='group';$('verify-contact').textContent=group?'Verify group':'Verify contact';$('contact-title').textContent=current.label;$('import-studio').disabled=current.enrollment==='pending'||!!current.hold;$('reply-settings').disabled=!current.preferences;$('sync-history').disabled=current.enrollment==='pending'||!data.ready_to_start;$('sync-history').title=data.ready_to_start?'Fetch available messages from the linked phone':'Link and verify WhatsApp to sync new messages';const checkin=current.checkin;$('checkin-status').textContent=checkinSummary(current,data);$('contact-state').replaceChildren(automationBadge(current),text('span','automation-reason',state.statusUnavailable?'Could not refresh automation status. Last known state may be out of date.':current.automation?.reason||'Automation status unavailable.'),text('span','', 'Last cycle: '+human(current.last_status)+' · '+current.records+' records · '+current.address_hint));$('verify-contact').hidden=current.enrollment!=='pending';$('verify-contact').disabled=state.statusUnavailable||!!state.verifyingAccount||(!data.ready_to_start&&control.kind!=='verify');$('verify-contact').title=data.ready_to_start?(group?'Verify this group on the linked account':'Check this number, then confirm the intended person'):'Verify the linked account first';$('cancel-contact').hidden=current.enrollment!=='pending';$('contact-pause').disabled=current.enrollment==='pending'||!!current.hold||current.uncertain>0;$('contact-pause').textContent=(current.paused?'Resume ':'Pause ')+(group?'group':'contact');}}
let draftEditor = null;
function updateDraftButtons() {
  const open = draftEditor;
  $('original-wording').hidden=!open?.draft;
  $('original-reply').textContent=open?.draft?.original || '';
  $('restore-reply').disabled=!open?.draft || open.busy;
  $('generate-draft').disabled = !open || open.busy || !open.message;
  $('save-draft').disabled = !open || open.busy || !open.draft || !$('draft-body').value.trim();
  const contact=state.data?.contacts.find(c=>c.id===open?.contact);
  const canSend=!state.statusUnavailable && state.data?.ready_to_start && contact?.automation?.state==='enabled';
  $('send-draft').disabled=!open?.draft || open.busy || open.sent || !canSend || $('draft-body').value!==open.draft.text;
  $('send-draft').title=canSend?'Send the saved wording to the latest unanswered message':'Requires an active, verified web sender for this contact';
  $('copy-draft').disabled = !open || !$('draft-body').value.trim();
}
function openReplyEditor(contact, message, saved=null) {
  draftEditor = {contact, message, draft:saved, busy:false};
  $('draft-for').textContent = 'Reply to ' + (state.data.contacts.find(c => c.id===contact)?.label || 'contact');
  $('draft-source').textContent = saved?.source_text || message?.text || 'Original message is outside this history page.';
  $('draft-body').readOnly=false;
  $('draft-body').value = saved?.text || '';
  $('draft-feedback').textContent = saved ? 'Saved draft' : 'Uses this contact’s captured history through the selected message.';
  updateDraftButtons();
  $('draft-dialog').showModal();
}
function closeReplyEditor() {
  draftEditor=null;
  $('draft-dialog').close();
}
$('restore-reply').onclick=()=>{if(draftEditor?.draft){$('draft-body').value=draftEditor.draft.original;updateDraftButtons();}};
$('close-draft').onclick=closeReplyEditor;
$('draft-dialog').oncancel=()=>{draftEditor=null;};
$('draft-body').oninput=updateDraftButtons;
$('copy-draft').onclick=async()=>{
  try { await navigator.clipboard.writeText($('draft-body').value); toast('Reply copied'); }
  catch { $('draft-body').select(); toast('Press Command+C to copy the selected reply'); }
};
async function writeDraft(edit) {
  const open=draftEditor;
  if(!open || open.busy || (edit && !open.draft) || (!edit && !open.message)) return;
  open.busy=true;
  $('draft-body').readOnly=true;
  $('draft-feedback').textContent=edit?'Saving…':'Writing a reply…';
  updateDraftButtons();
  try {
    const result=edit ? await api('/api/control/edit_web_draft',{contact_id:open.contact,
      draft_id:open.draft.draft_id,revision:open.draft.revision,text:$('draft-body').value})
      : await api('/api/control/original_draft',{contact_id:open.contact,message_id:open.message.id,
        revision:open.message.revision || 0});
    if(draftEditor===open) {
      open.draft=result;
      $('draft-body').value=result.text;
      $('draft-feedback').textContent='Saved for this contact';
    }
    if(state.contact===open.contact) await history();
  } catch(error) {
    if(draftEditor===open) $('draft-feedback').textContent=error.message;
  } finally {
    open.busy=false;
    if(draftEditor===open) { $('draft-body').readOnly=false; updateDraftButtons(); }
  }
}
$('generate-draft').onclick=()=>writeDraft(false);
$('save-draft').onclick=()=>writeDraft(true);
$('send-draft').onclick=async()=>{
  const open=draftEditor;
  if(!open?.draft || $('send-draft').disabled)return;
  open.busy=true;$('draft-body').readOnly=true;updateDraftButtons();
  try{
    await api('/api/control/send_web_draft',{contact_id:open.contact,draft_id:open.draft.draft_id,revision:open.draft.revision});
    open.sent=true;
    if(draftEditor===open)$('draft-feedback').textContent='WhatsApp accepted your reply.';
    if(state.contact===open.contact)await history({latest:true});
  }catch(error){if(draftEditor===open)$('draft-feedback').textContent=error.message;}
  finally{open.busy=false;if(draftEditor===open){$('draft-body').readOnly=false;updateDraftButtons();}}
};
function renderHistoryControls(){
  const data=state.history;
  $('history-prev').disabled=state.pending||!data||!data.offset;
  $('history-next').disabled=state.pending||!data||data.offset+data.messages.length>=data.total;
  $('history-latest').disabled=state.pending||!state.contact;
  $('history-latest').textContent=(state.hasNewer?'New captures available · ':'')+(state.query?'Latest matches':'Latest messages');
  $('history-latest').className=state.hasNewer?'primary':'quiet';
  $('history-range').textContent=data?(data.total?`${data.offset+1}–${data.offset+data.messages.length} of ${data.total} · newest first`:'0 messages'):'Loading…';
}
async function selectContact(id){
  clearTimeout(searchTimer);++state.request;state.contact=id;state.offset=0;state.snapshot=null;state.history=null;state.query='';state.hasNewer=false;
  $('search').value='';$('messages').replaceChildren();$('drafts').replaceChildren();$('events').replaceChildren();
  renderStatus();await history();
}
async function history({latest=false,automatic=false,offset=state.offset}={}){
  if(!state.contact)return;
  const id=state.contact,query=state.query,request=++state.request;
  const snapshot=latest?null:state.snapshot; if(latest)offset=0;
  state.pending=true;renderHistoryControls();
  try{
    const data=await api('/api/history?contact='+encodeURIComponent(id)+'&q='+encodeURIComponent(query)+'&offset='+offset+(snapshot===null?'':'&snapshot='+snapshot));
    if(id!==state.contact||query!==state.query||request!==state.request)return;
    // A reader may have scrolled while the automatic request was in flight.
    if(automatic&&$('messages').scrollTop>40){state.hasNewer=true;return;}
    const previousScroll=state.history&&state.offset===(data.offset||0)&&!latest?$('messages').scrollTop:0;
    state.history=data;state.offset=data.offset||0;state.snapshot=data.snapshot??null;
    const revision=state.data?.contacts.find(c=>c.id===id)?.history_revision;
    state.hasNewer=!!data.has_newer_changes||(revision!=null&&data.snapshot!=null&&revision>data.snapshot);
    const box=$('messages');box.replaceChildren();
    $('coverage').textContent=data.total+' captured records';
    $('history-note').textContent=data.note||'This contact will have a history after verification and capture.';
    let day='';for(const m of data.messages){const date=m.timestamp?new Date(m.timestamp).toLocaleDateString([],{weekday:'short',month:'short',day:'numeric'}):'Source time unavailable';if(date!==day){box.append(text('div','day',date));day=date;}const message=text('article','message '+m.direction,'');if(m.speaker)message.append(text('div','meta',m.speaker));if(m.quote)message.append(text('div','quote',m.quote));message.append(text('div','body',messageBody(m)));message.append(text('div','meta',(m.timestamp?new Date(m.timestamp).toLocaleTimeString([],{hour:'numeric',minute:'2-digit'}):'Observed '+when(m.observed_at))+(m.capture_reason==='disappearing_retained'?' · Disappearing message retained in local history':'')+(m.revision?' · revised capture':'')));if(m.direction==='incoming'&&m.kind==='text'&&m.text){
      const compose=text('button','draft-link','Draft reply');compose.type='button';
      compose.onclick=()=>openReplyEditor(id,m,(data.web_drafts||[]).find(d=>d.reply_to===m.id && d.source_revision===m.revision));message.append(compose);
    }box.append(message);}if(!data.messages.length)box.append(text('div','empty',state.query?'No matching captured messages':'No captured messages yet'));box.scrollTop=previousScroll;$('drafts').replaceChildren();for(const saved of data.web_drafts||[]){
      const card=text('div','draft',saved.text);const edit=text('button','draft-link','Edit draft');
      edit.onclick=()=>openReplyEditor(id,data.messages.find(m=>m.id===saved.reply_to && m.revision===saved.source_revision),saved);card.append(edit);$('drafts').append(card);
    }for(const draft of data.drafts.slice().reverse()){const card=text('div','draft',draft.text);card.append(text('div','small muted',when(draft.timestamp)));$('drafts').append(card);}if(!data.drafts.length&&!(data.web_drafts||[]).length)$('drafts').append(text('p','small muted','No saved drafts'));$('events').replaceChildren();for(const event of data.events.slice().reverse()){const card=text('div','event',human(event.kind));if(event.reason)card.append(text('div','small muted',human(event.reason)));card.append(text('small','',when(event.timestamp)));$('events').append(card);}
  }catch(error){if(request===state.request)toast(error.message);}
  finally{if(request===state.request){state.pending=false;renderHistoryControls();}}
}
let importContact=null;
$('import-studio').onclick=()=>{
  importContact=state.data.contacts.find(c=>c.id===state.contact);
  if(!importContact)return;
  $('import-form').reset();
  $('import-title').textContent='Import chat for '+importContact.label;
  $('import-label').textContent='This export has no contact name. Type '+importContact.label+' to confirm whose chat this is.';
  $('import-status').textContent='';
  $('import-dialog').showModal();
};
$('import-form').onsubmit=async event=>{
  event.preventDefault();
  const contact=importContact,file=$('import-file').files[0],label=$('import-confirmation').value.trim();
  if(!contact||!file)return;
  if(label!==contact.label){$('import-status').textContent='Enter the selected contact’s exact name.';return;}
  if(file.size>7500000){$('import-status').textContent='Choose an export under 7.5 MB.';return;}
  $('import-submit').disabled=true;
  try{
    const rows=JSON.parse(await file.text());
    const result=await api('/api/control/import_studio_chat',{contact_id:contact.id,confirmed_label:label,rows});
    if(importContact===contact){$('import-dialog').close();toast(result.added+' new messages imported');}
    if(state.contact===contact.id)await history({latest:true});
    await refresh();
  }catch(error){if(importContact===contact)$('import-status').textContent=error.message;}
  finally{$('import-submit').disabled=false;}
};
const routineFlags=['morning','night','idle'];
function readRhythm(){
  const result={zone:$('rhythm-zone').value,wake:$('rhythm-wake').value,sleep:$('rhythm-sleep').value};
  for(const key of routineFlags)result[key]=$('rhythm-'+key).checked;
  return result;
}
function rhythmPreview(){
  const rule=readRhythm(), count=routineFlags.filter(k=>rule[k]).length;
  $('rhythm-badge').textContent=count?' · '+count+' on':' · Off';
  $('rhythm-preview').textContent=count ?
    'Awake '+rule.wake+' – '+rule.sleep+' · '+rule.zone+'. This is the only check-in timer for this chat. Save to apply.' :
    'All three options are off. Changing this schedule replaces older nudges. Regular replies are unchanged.';
}
function showRhythm(current){
  const panel=$('rhythm-panel');
  panel.hidden=current.kind==='group';
  panel.open=false;
  if(panel.hidden)return;
  const rule=current.preferences.rhythm||{};
  $('rhythm-history').textContent=greetingStatus(current);
  const zone=rule.zone||Intl.DateTimeFormat().resolvedOptions().timeZone||'UTC';
  const zones=typeof Intl.supportedValuesOf==='function'?Intl.supportedValuesOf('timeZone'):[];
  const list=$('rhythm-zone');
  list.replaceChildren();
  for(const z of new Set([zone,'UTC','America/Toronto','Asia/Kolkata',...zones])){
    const option=document.createElement('option');
    option.value=z;option.textContent=z.replaceAll('_',' ');list.append(option);
  }
  list.value=zone;
  $('rhythm-wake').value=rule.wake||'07:00';
  $('rhythm-sleep').value=rule.sleep||'23:00';
  for(const k of routineFlags)$('rhythm-'+k).checked=!!rule[k];
  panel.onchange=()=>{preferencesContact.hadRhythm=true;rhythmPreview();};
  rhythmPreview();
}

let preferencesContact=null;
let voiceEditor=null;
function voiceCatalog(){return state.data?.voice_profiles||{revision:0,default_profile_id:null,profiles:[]};}
function fillVoiceProfiles(selected='default'){
  const catalog=voiceCatalog(),fallback=catalog.profiles.find(p=>p.id===catalog.default_profile_id);
  $('voice-profile').replaceChildren();
  for(const [value,label] of [['default',fallback?'Use default · '+fallback.name:'Use default voice'],['none','Contact style only'],...catalog.profiles.map(p=>[p.id,p.name])]){
    const option=document.createElement('option');option.value=value;option.textContent=label;$('voice-profile').append(option);
  }
  $('voice-profile').value=selected;
  $('voice-profile-hint').textContent='Your selected voice is the baseline. Contact tones and extra guidance build on it.';
}
function openVoiceEditor(create=false){
  const catalog=voiceCatalog(),selected=$('voice-profile').value;
  const id=selected==='default'?catalog.default_profile_id:selected;
  const profile=create?null:catalog.profiles.find(p=>p.id===id)||catalog.profiles[0];
  voiceEditor={id:profile?.id||null,revision:catalog.revision,contact:preferencesContact};
  $('voice-title').textContent=profile?'Edit '+profile.name:'New voice profile';
  $('voice-name').value=profile?.name||'My voice';$('voice-guidance').value=profile?.guidance||'';
  $('voice-examples').value=(profile?.examples||[]).join('\n');$('voice-default').checked=!!profile&&profile.id===catalog.default_profile_id;
  const measures=profile?.writing_profile||{};
  $('voice-measurements').textContent=measures.median_words?('Learned pattern: typically '+measures.median_words+'–'+Math.max(measures.median_words,measures.upper_quartile_words||measures.median_words)+' words; '+Math.round((measures.emoji_message_share||0)*100)+'% of sampled messages use an emoji. Add guidance to refine this style.'):'Add guidance and your own examples to define this voice.';
  $('voice-status').textContent='';$('voice-dialog').showModal();
}
$('edit-voice-profile').onclick=()=>openVoiceEditor();$('new-voice-profile').onclick=()=>openVoiceEditor(true);
$('voice-form').onsubmit=async event=>{
  event.preventDefault();const editor=voiceEditor;if(!editor||$('voice-save').disabled)return;
  $('voice-save').disabled=true;
  try{
    const result=await api('/api/control/voice_profile_save',{id:editor.id,revision:editor.revision,name:$('voice-name').value,guidance:$('voice-guidance').value,examples:$('voice-examples').value.split('\n').map(s=>s.trim()).filter(Boolean),is_default:$('voice-default').checked});
    await refresh();
    if(voiceEditor===editor){$('voice-dialog').close();if(preferencesContact===editor.contact)fillVoiceProfiles(result.profile_id);}
    toast('Voice profile saved. Save reply settings to select it for this contact.');
  }catch(error){if(voiceEditor===editor)$('voice-status').textContent=error.message;}
  finally{$('voice-save').disabled=false;}
};
const contactPriorities=[
  ['empathy','Emotional intelligence'],['respect','Respect'],['maturity','Maturity'],
  ['listen','Listening first'],['reassure','Reassurance'],['direct','Direct answers'],
  ['humor','Light humour'],['warmth','Warmth']
];
function readExpectations(){
  return {
    priorities:Array.from($('expect-grid').querySelectorAll('input')).filter(node=>node.checked).map(node=>node.value),
    values:$('expect-values').value.trim(),avoid:$('expect-avoid').value.trim(),closeness:$('expect-closeness').value
  };
}
function expectationSummary(){
  const e=readExpectations();
  const active=e.values||e.avoid||e.priorities.length||e.closeness!=='context';
  $('expect-badge').textContent=active?' · Personalized':' · Optional';
  $('expect-count').textContent=e.priorities.length+' priorities selected';
  $('expect-clear').disabled=!active;
}
function showExpectations(info={}){
  $('expect-grid').replaceChildren();
  for(const [key,title] of contactPriorities){
    const label=document.createElement('label'),input=document.createElement('input');
    input.type='checkbox';input.value=key;input.checked=(info.priorities||[]).includes(key);
    input.onchange=expectationSummary;
    label.append(input,text('span','',title));$('expect-grid').append(label);
  }
  $('expect-values').value=info.values||'';
  $('expect-avoid').value=info.avoid||'';
  $('expect-closeness').value=info.closeness||'context';
  expectationSummary();
}
$('expect-values').oninput=$('expect-avoid').oninput=$('expect-closeness').onchange=expectationSummary;
$('expect-clear').onclick=()=>showExpectations();
$('reply-settings').onclick=()=>{
  const current=state.data.contacts.find(c=>c.id===state.contact);
  if(!current?.preferences)return;
  preferencesContact={id:current.id,revision:current.preferences.revision};
  showRhythm(current);
  preferencesContact.hadRhythm=!!current.preferences.rhythm;
  preferencesContact.direct=current.kind!=='group';
  $('expect-panel').hidden=!preferencesContact.direct;
  $('expect-panel').open=false;
  showExpectations(preferencesContact.direct ? current.preferences.expectations : {});
  fillVoiceProfiles(current.preferences.voice_profile_id||'default');
  $('preferences-title').textContent=current.label+' · Reply settings';
  $('tones').replaceChildren();
  for(const tone of (state.data.tone_options||[])){
    const label=document.createElement('label'),select=document.createElement('select');label.textContent=tone;select.dataset.tone=tone;
    for(const [value,title] of [['0','Off'],['1','1'],['2','2'],['3','3']]){const option=document.createElement('option');option.value=value;option.textContent=title;select.append(option);}
    select.value=String(current.preferences.tones?.[tone]||0);label.append(select);$('tones').append(label);
  }
  $('tone-note').value=current.preferences.tone_note||'';
  $('daily-limit').value=current.preferences.daily_limit;
  $('daily-usage').textContent=current.daily_usage+' automatic send attempts today (Toronto time).';
  $('reply-delay').value=current.preferences.delay_seconds;
  $('learn-style').checked=current.preferences.learn_style;
  $('preferences-status').textContent='';
  $('preferences-dialog').showModal();
};
$('preferences-form').onsubmit=async event=>{
  event.preventDefault();
  const selected=preferencesContact;
  if(!selected)return;
  try {
    const routine=selected.direct?readRhythm():null;
    const custom=routine && (selected.hadRhythm || routineFlags.some(k=>routine[k]));
    await api('/api/control/reply_preferences',{contact_id:selected.id,revision:selected.revision,
      ...(custom?{rhythm:routine}:{}),
      ...(selected.direct?{expectations:readExpectations()}:{}),
      voice_profile_id:$('voice-profile').value,
      daily_limit:Number($('daily-limit').value),delay_seconds:Number($('reply-delay').value),learn_style:$('learn-style').checked,tone_note:$('tone-note').value,tones:Object.fromEntries(Array.from($('tones').querySelectorAll('select'),s=>[s.dataset.tone,Number(s.value)]).filter(([,v])=>v>0))});
    if(selected===preferencesContact)$('preferences-dialog').close();
    toast('Reply settings saved');await refresh();
  } catch(error) { if(selected===preferencesContact)$('preferences-status').textContent=error.message; }
};
$('sync-history').onclick=async()=>{
  const id=state.contact;if(!id)return;
  $('sync-history').disabled=true;
  try {
    const result=await api('/api/control/sync_contact',{contact_id:id});
    if(state.contact===id){toast(result.new_messages+' new messages · '+result.total+' captured');await history({latest:true});}
  } catch(error){toast(error.message);}
  finally{await refresh();}
};
$('start-bridge').onclick=()=>{
  if(!state.statusUnavailable&&state.data?.pairing?.can_start_bridge&&!$('start-bridge').disabled)return serviceAction('start_bridge');
};
$('pause').onclick=()=>serviceAction('pause');
$('stop').onclick=()=>serviceAction('stop');
$('start').onclick=async()=>{
  const control=assistantControl();
  if(control.disabled)return;
  if(control.kind==='verify')return verifyLinkedAccount();
  if(control.kind==='setup'){globalThis.location.assign('/pair');return;}
  if(control.kind==='start')return serviceAction('start_assistant');
  if(control.kind==='resume')return serviceAction('resume');
};$('refresh').onclick=async()=>{await refresh();if(!state.pending)await history();};let introductionOnOpen;
$('settings').onclick=()=>{
  introductionOnOpen=state.data?.assistant_introduction;
  const mode=$('assistant-mode-setting');
  mode.checked=introductionOnOpen?.assistant_mode===true;
  mode.disabled=typeof introductionOnOpen?.assistant_mode!=='boolean';
  const introduction=$('assistant-introduction-setting');
  introduction.checked=introductionOnOpen?.enabled===true;
  const updateIntroduction=()=>{introduction.disabled=!introductionOnOpen||mode.checked;};
  mode.onchange=updateIntroduction;
  updateIntroduction();
  $('interval-input').value=String(state.data?.interval_seconds||180);
  $('read-receipts-setting').checked=state.data?.read_receipts?.enabled===true;
  $('read-receipts-setting').disabled=state.data?.pairing?.read_receipts_supported!==true;
  $('settings-dialog').showModal();
};
let groupRequest = 0;
let contactChoices = null, choicesRequest = 0, addingContact = false;
const accountLabel = account => (account.slot === 1 ? 'First' : 'Second') + ' account · ending in ' + account.ending;
function addOption(select, value, label) {
  const option = text('option', '', label);
  option.value = value;
  select.append(option);
}
function showSavedContacts(selected = '') {
  const picker = $('add-saved');
  picker.replaceChildren();
  addOption(picker, '', 'Enter a new contact');
  const query = $('contact-search').value.trim().toLocaleLowerCase();
  const digits = /^[+\d ().-]+$/.test(query) && query.replace(/\D/g,'');
  for (const {label, address} of contactChoices?.contacts || []) {
    if (!query || label.toLocaleLowerCase().includes(query) || (digits && address.includes(digits))) {
      addOption(picker, address, label + ' · ' + address);
    }
  }
  picker.value = selected;
  if (picker.selectedIndex < 0) picker.selectedIndex = 0;
  if (query) picker.options[0].textContent = picker.options.length === 1 ? 'No match · Enter manually' : 'Choose from ' + (picker.options.length - 1) + ' matches';
}
async function loadContactChoices() {
  const request = ++choicesRequest;
  contactChoices = null;
  $('contact-search').value = '';
  $('sync-contacts').disabled = true;
  $('sync-info').textContent = 'Loading this account…';
  const account = $('add-account');
  account.replaceChildren();
  addOption(account, 'current', 'This account');
  account.value = 'current';
  showSavedContacts();
  $('add-contact-status').textContent = 'Loading contacts and accounts…';
  try {
    const choices = await api('/api/control/contact_choices', {});
    if (request !== choicesRequest) return;
    contactChoices = choices;
    $('sync-contacts').disabled = false;
    const current = choices.accounts.find(c=>c.slot===choices.current);
    $('sync-info').textContent = 'Sync from ' + (current ? accountLabel(current) : 'this account') + '. Syncing won’t add conversations.';
    account.replaceChildren();
    for (const item of choices.accounts) addOption(account, String(item.slot), accountLabel(item));
    if (choices.accounts.length > 1) addOption(account, 'both', 'Both accounts');
    account.value = String(choices.current);
    showSavedContacts();
    $('add-contact-status').textContent = '';
  } catch (error) {
    if (request === choicesRequest) $('add-contact-status').textContent = 'Contact list unavailable. You can enter a number for this account. ' + error.message;
  }
}
$('contact-search').oninput = () => showSavedContacts($('add-saved').value);
$('sync-contacts').onclick = async () => {
  const request = choicesRequest;
  const button = $('sync-contacts');
  button.disabled = true;
  $('sync-info').textContent = 'Refreshing this number’s WhatsApp contacts…';
  try {
    const result = await api('/api/control/sync_contacts', {});
    if (request !== choicesRequest) return;
    contactChoices.contacts = result.contacts;
    showSavedContacts($('add-saved').value);
    $('sync-info').textContent = (result.fresh ? 'Synced ' : 'Using linked-device cache for ') + result.count +
      ' contacts. Only numbers available to this linked account appear.';
    $('contact-search').focus();
  } catch (error) {
    if (request === choicesRequest) $('sync-info').textContent = 'Couldn’t sync. ' + error.message + '. You can still enter a number.';
  } finally {
    if (request === choicesRequest) button.disabled = false;
  }
};
$('add-saved').onchange = () => {
  const match = contactChoices?.contacts.find(c => c.address === $('add-saved').value);
  $('add-name').value = match?.label || '';
  $('add-phone').value = match?.address || '';
  $('add-contact-status').replaceChildren();
};
function contactInput() {
  return {label:$('add-name').value.trim(), address:$('add-phone').value.trim()};
}
$('add-name').oninput = $('add-phone').oninput = () => {
  $('add-saved').value = '';
  $('add-contact-status').replaceChildren();
};
$('save-shared-contact').onclick = async () => {
  if (addingContact || !$('add-name').reportValidity() || !$('add-phone').reportValidity()) return;
  const button = $('save-shared-contact');
  addingContact = true;
  $('add-form').inert = true;
  button.disabled = true;
  try {
    const saved = await api('/api/control/save_shared_contact', contactInput());
    if (contactChoices) {
      const contacts = contactChoices.contacts.filter(c => c.address !== saved.address);
      contactChoices.contacts = [...contacts, saved].sort((a,b) => a.label.localeCompare(b.label) || a.address.localeCompare(b.address));
      showSavedContacts(saved.address);
    }
    $('add-contact-status').textContent = 'Contact saved for both accounts.';
  } catch (error) { $('add-contact-status').textContent = error.message; }
  finally { button.disabled = false; $('add-form').inert = false; addingContact = false; }
};
async function addToAccounts() {
  const target = $('add-account').value;
  const contact = contactInput();
  if (!contactChoices || target === 'current') return action('add_contact', contact);
  const accounts = contactChoices.accounts.filter(account => target === 'both' || target === String(account.slot));
  if (!accounts.length) throw Error('Choose an automation account.');
  const status = $('add-contact-status');
  status.textContent = 'Checking the selected accounts…';
  const results = await Promise.all(accounts.map(async account => {
    try {
      const result = await api('/api/control/request_account_contact', {slot:account.slot, ...contact});
      return {account, result};
    } catch (error) { return {account, error}; }
  }));
  status.replaceChildren();
  for (const {account, result, error} of results) {
    const row = text('div', '', accountLabel(account) + ' · ');
    if (error) row.append(text('span', '', error.message));
    else {
      const link = text('a', '', result.status === 'already_enrolled' ? 'Open existing conversation' : 'Open for verification');
      link.href = account.url + '?contact=' + encodeURIComponent(result.contact_id);
      row.append(link);
    }
    status.append(row);
  }
  const local = results.find(row => row.account.slot === contactChoices.current && row.result);
  if (local) await refresh();
  if (local && results.length === 1) return local.result;
}
async function updateAddFields() {
  const request = ++groupRequest;
  const group = $('add-kind').value === 'group';
  $('add-contact-fields').hidden = group;
  $('add-name').disabled = $('add-phone').disabled = group;
  $('add-group-fields').hidden = !group;
  $('add-group').disabled = true;
  $('add-submit').disabled = group;
  if (!group) return;
  const picker = $('add-group');
  picker.replaceChildren();
  $('group-list-status').textContent = 'Loading groups…';
  try {
    const {groups} = await api('/api/control/list_groups', {});
    if (request !== groupRequest) return;
    const placeholder = text('option', '', 'Choose a group');
    placeholder.value = '';
    picker.append(placeholder);
    for (const {address, label} of groups) {
      const option = text('option', '', label + ' · ' + address.split('@')[0]);
      option.value = address;
      picker.append(option);
    }
    picker.value = '';
    picker.disabled = groups.length === 0;
    $('group-list-status').textContent = groups.length ? 'Choose the group that should receive replies.' : 'No groups are available to post to on this account.';
  } catch (error) {
    if (request === groupRequest) $('group-list-status').textContent = 'Could not load groups. Check the linked account and try Refresh groups.';
  }
}
$('add-kind').onchange = updateAddFields;
$('load-groups').onclick = updateAddFields;
$('add-group').onchange = () => { $('add-submit').disabled = !$('add-group').value; };
$('add').onclick = () => {
  if (addingContact) return;
  $('add-name').value = $('add-phone').value = '';
  $('add-kind').value = 'contact';
  updateAddFields();
  $('add-dialog').showModal();
  return loadContactChoices();
};
document.querySelectorAll('[data-close]').forEach(button=>button.onclick=()=>$(button.dataset.close).close());$('settings-form').onsubmit=async event=>{
  event.preventDefault();
  try{
    const seconds=Number($('interval-input').value);
    if(seconds!==state.data.interval_seconds)await api('/api/control/interval',{seconds});
    const receipts=$('read-receipts-setting');
    if(!receipts.disabled&&receipts.checked!==(state.data.read_receipts?.enabled===true)){
      await api('/api/control/read_receipts',{enabled:receipts.checked});
    }
    const introduction=$('assistant-introduction-setting');
    const mode=$('assistant-mode-setting');
    if(introductionOnOpen&&(introduction.checked!==introductionOnOpen.enabled||
       (!mode.disabled&&mode.checked!==introductionOnOpen.assistant_mode))){
      introductionOnOpen=await api('/api/control/assistant_introduction',{
        enabled:introduction.checked,revision:introductionOnOpen.revision,
        ...(!mode.disabled&&{assistant_mode:mode.checked})
      });
    }
    await refresh();
    $('settings-dialog').close();
    toast('Settings saved');
  }catch(error){toast(error.message);}
};
$('add-form').onsubmit = async event => {
  event.preventDefault();
  const group = $('add-kind').value === 'group';
  if (addingContact || (group && !$('add-group').value)) return;
  addingContact = true;
  $('add-form').inert = true;
  try {
    const result = group ? await action('add_group', {address:$('add-group').value}) : await addToAccounts();
    if (result) {
      $('add-dialog').close();
      await selectContact(result.contact_id);
    }
  } catch (error) { $('add-contact-status').textContent = error.message; }
  finally { addingContact = false; $('add-form').inert = false; }
};
$('contact-pause').onclick=()=>{const c=state.data.contacts.find(c=>c.id===state.contact);if(c)action('contact_pause',{contact_id:c.id,paused:!c.paused});};$('storage-path').onclick=()=>navigator.clipboard.writeText(state.data.archive_root).then(()=>toast('Storage location copied')).catch(()=>toast(state.data.archive_root));$('copy-contact-path').onclick=()=>{const c=state.data.contacts.find(c=>c.id===state.contact);if(c?.path)navigator.clipboard.writeText(c.path).then(()=>toast('Chat file path copied')).catch(()=>toast(c.path));else toast('A file will be created after contact verification');};$('download').onclick=()=>{if(!state.history)return;const blob=new Blob([JSON.stringify({contact:state.contact,coverage:state.history.coverage,messages:state.history.messages},null,2)],{type:'application/json'});const a=document.createElement('a');a.href=URL.createObjectURL(blob);a.download=state.contact+'-captured-history.json';a.click();setTimeout(()=>URL.revokeObjectURL(a.href),1000);};let searchTimer;$('search').oninput=()=>{clearTimeout(searchTimer);++state.request;state.pending=false;state.query=$('search').value;state.offset=0;state.snapshot=null;state.history=null;state.hasNewer=false;$('messages').replaceChildren();renderHistoryControls();searchTimer=setTimeout(()=>history(),250);};
api('/api/session').then(session=>{state.csrf=session.csrf;return refresh();}).catch(error=>toast(error.message));setInterval(refresh,10000);
setInterval(()=>{
  if(!state.serviceAction && (Date.now()<state.bridgeDeadline || Date.now()<state.assistantDeadline ||
      (state.data?.stop_requested && state.data.service.running)))refresh();
},2500);

$('verify-contact').onclick=async()=>{
  if($('verify-contact').disabled)return;
  const contactId=state.contact;
  if(!state.data.ready_to_start&&!(await verifyLinkedAccount()))return;
  if(state.contact!==contactId)return;
  const result=await action('verify_contact',{contact_id:contactId});
  if(!result)return;
  state.verification=result;$('verify-label').textContent=result.label;$('verify-number').textContent=result.address;
  const group=result.kind==='group';
  $('verify-help').textContent=group?'Check the group name and ID. Automatic replies will be visible to everyone in this group.':'Check the exact number against the intended person in WhatsApp.';
  $('verify-consent').textContent=group?'I select this group and authorize OpenAI processing of group text and captions for replies. Visual previews are analyzed on this Mac.':'I select this recipient and authorize OpenAI processing of chat text and captions for replies. Visual previews are analyzed on this Mac.';
  $('verify-identity').checked=false;$('verify-dialog').showModal();
};
$('verify-form').onsubmit=async event=>{event.preventDefault();const v=state.verification;if(!v)return;const result=await action('confirm_contact',{contact_id:v.contact_id,label:v.label,address:v.address,confirmation_token:v.confirmation_token,confirmed_identity:$('verify-identity').checked});if(result){$('verify-dialog').close();state.verification=null;await selectContact(v.contact_id);}};
$('cancel-contact').onclick=async()=>{const result=await action('cancel_contact',{contact_id:state.contact});if(result){state.contact=null;await refresh();}};

$('history-prev').onclick=()=>{if(!state.pending&&state.history?.offset)return history({offset:Math.max(0,state.offset-(state.history.page_size||200))});};
$('history-next').onclick=()=>{if(!state.pending&&state.history&&state.offset+state.history.messages.length<state.history.total)return history({offset:state.offset+(state.history.page_size||200)});};
$('history-latest').onclick=()=>{if(!state.pending)return history({latest:true});};
