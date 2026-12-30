const get=id=>document.getElementById(id);let revision=null,refreshing=false;
const controlApi=createLocalApi();
let startingBridge=false,bridgeDeadline=0,bridgeError='';
get('start-bridge').onclick=async()=>{
  if(startingBridge||get('start-bridge').disabled)return;
  startingBridge=true;
  bridgeError='';
  get('start-bridge').disabled=true;
  get('start-bridge').textContent='Starting bridge…';
  try{
    const result=await controlApi('/api/control/start_bridge',{});
    if(result.status==='bridge_start_requested')bridgeDeadline=Date.now()+45000;
  }catch(error){bridgeError=error.message;}
  finally{startingBridge=false;await check();}
};
async function check(){try{const response=await fetch('/api/pairing-status',{cache:'no-store'});const value=await response.json();if(!response.ok)throw Error('The local bridge is unavailable');const stopped=value.can_start_bridge===true;
const connecting=value.bridge_service==='starting';
const starting=startingBridge||Date.now()<bridgeDeadline;
get('start-bridge').hidden=!stopped;
get('start-bridge').disabled=starting;
get('start-bridge').textContent=starting?'Starting bridge…':'Start WhatsApp bridge';
get('scan-steps').hidden=stopped||connecting;
get('pair-help').hidden=stopped||connecting;
get('pair-title').textContent=stopped||connecting?'Reconnect WhatsApp':value.connected?'WhatsApp connection':'Scan this QR with your phone';
if(stopped||connecting){
  for(const id of ['refresh-qr','relink-tools','finish-relink'])get(id).hidden=true;
  get('pair-status').textContent=bridgeError||(starting||connecting?'Waiting for WhatsApp to reconnect…':
    'The bridge is stopped. Start it with your existing linked account. Your reply settings will stay the same.');
  return;
}
bridgeDeadline=0;bridgeError='';
get('refresh-qr').disabled=value.state!=='expired_or_unavailable'||refreshing;const recover=value.state==='logged_out'||(value.relink_pending&&!value.connected&&!value.qr_available&&value.state!=='waiting_for_scan');
get('relink-tools').hidden=!recover;get('relink-info').textContent='Your chat archive stays here. Linking pauses automatic replies for all contacts. Use only one sender per chat.';
if(value.second_number||value.preserve_web_controls){
 get('relink-device').textContent=value.second_number?'Get QR for second number':'Get pairing QR';
 get('relink-info').textContent='Use WhatsApp on the phone ending in '+value.expected_ending+'. Your existing reply settings stay in place.';
}
if(value.wrong_number){get('pair-status').textContent='This is a different WhatsApp account. Unlink this device from the phone you scanned with, then pair the expected number.';get('large-qr').hidden=true;get('finish-relink').hidden=true;return;}
get('finish-relink').hidden=!value.relink_pending||!value.connected;
get('refresh-qr').hidden=recover||value.relink_pending;
if(recover){get('large-qr').hidden=true;get('qr-placeholder').hidden=false;get('qr-placeholder').textContent='Device needs linking';get('pair-status').textContent='Request a new QR code for the existing account.';return;}
if(value.connected){get('pair-status').textContent=value.verified?'WhatsApp is linked. The account and selected contacts are verified.':'WhatsApp is linked. Account and contact verification comes next.';get('large-qr').hidden=true;get('qr-placeholder').hidden=false;get('qr-placeholder').textContent='Linked successfully';return;}if(value.qr_available){get('pair-status').textContent='QR ready. Scan it from WhatsApp on your phone.';get('large-qr').hidden=false;get('qr-placeholder').hidden=true;if(revision!==value.revision){revision=value.revision;get('large-qr').src='/api/pairing-qr?revision='+revision;}return;}get('large-qr').hidden=true;get('qr-placeholder').hidden=false;get('qr-placeholder').textContent=value.state==='expired_or_unavailable'?'This QR expired':'Connecting…';get('pair-status').textContent=value.paired?'Linked device detected; connection or account verification is pending.':value.state==='expired_or_unavailable'?'Click “Refresh expired QR” below to get a new code.':'Waiting for the local bridge to generate the QR.';}catch(error){get('pair-status').textContent=error.message;}}
get('refresh-qr').onclick=async()=>{refreshing=true;get('refresh-qr').disabled=true;get('pair-status').textContent='Refreshing the expired pairing attempt…';try{await controlApi('/api/control/refresh_pairing',{});revision=null;await check();}catch(error){get('pair-status').textContent=error.message;}finally{refreshing=false;}};
check();setInterval(check,3000);

async function relink(action,button,data){
  button.disabled=true;refreshing=true;
  try{
    await controlApi('/api/control/'+action,data);
    revision=null;await check();
  }catch(error){get('pair-status').textContent=error.message;}
  finally{refreshing=false;button.disabled=false;}
}
get('relink-device').onclick=()=>relink('relink_device',get('relink-device'),{pause_web_contacts:true});
get('finish-relink').onclick=()=>relink('finish_relink',get('finish-relink'),{});
