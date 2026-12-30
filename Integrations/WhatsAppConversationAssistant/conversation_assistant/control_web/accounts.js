const el=id=>document.getElementById(id);
const api=createLocalApi();
async function load(){
  if(location.port==='8771'){location.replace('http://127.0.0.1:8768/accounts');return;}
  const data=await api('/api/accounts');
  el('first').textContent='First number · ending in '+data.accounts[0].ending;
  const ending=data.accounts[1].ending;el('second').textContent=ending?'Second number · ending in '+ending:'Add a second number';
  el('add-account').hidden=!!ending;el('open-account').hidden=!ending;
}
let busy=false;
async function openAccount(path,create=false){
  if(busy)return;busy=true;el('result').textContent='Opening the second workspace…';
  try{
    await api('/api/control/'+(create?'add_second_account':'open_second_account'),create?{phone:el('number').value}:{});
    location.assign('http://127.0.0.1:8771/'+path);
  }catch(e){el('result').textContent=e.message;}finally{busy=false;}
}
el('add-account').onsubmit=e=>{e.preventDefault();openAccount('pair',true);};
el('open-second').onclick=()=>openAccount('');el('pair-second').onclick=()=>openAccount('pair');
load().catch(e=>el('result').textContent=e.message);
