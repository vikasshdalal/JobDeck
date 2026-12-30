// Shared by local control pages. A rejected token means the action never ran.
function createLocalApi({formatError=value=>value.replaceAll('_',' '),onSession=()=>{}}={}){
  async function controlToken(){
    const response=await fetch('/api/session',{cache:'no-store',credentials:'same-origin',redirect:'error'});
    const session=await response.json();
    if(!response.ok)throw Error(formatError(session.error||'local_service_unavailable'));
    if(typeof session.csrf!=='string'||!session.csrf||session.csrf.length>128){
      throw Error('Local controls could not reconnect. Reload the page and try again.');
    }
    onSession(session);
    return session.csrf;
  }
  return async function localApi(path,data){
    if(typeof path!=='string'||!path.startsWith('/api/'))throw Error('Local API path required.');
    const writing=data!==undefined,body=writing?JSON.stringify(data):undefined;
    let token=writing?await controlToken():null;
    for(let attempt=0;attempt<2;attempt++){
      const response=await fetch(path,writing?{method:'POST',credentials:'same-origin',redirect:'error',
        headers:{'Content-Type':'application/json','X-CSRF-Token':token},body}:
        {cache:'no-store',credentials:'same-origin',redirect:'error'});
      const value=await response.json();
      if(writing&&attempt===0&&response.status===403&&value.error==='local_control_token_required'){
        token=await controlToken();
        continue;
      }
      // Never replay a network failure, unknown outcome or action-level error.
      if(!response.ok)throw Error(formatError(value.error||'local_service_unavailable'));
      return value;
    }
  };
}
