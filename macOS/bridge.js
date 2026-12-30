// The only transport exposed to the packaged forms is the current workspace's pipe.
(() => {
  const send = packet => window.webkit.messageHandlers.jobdeck.postMessage(packet);
  let session;
  window.fetch = async (path, options = {}) => {
    if (typeof path !== 'string' || !path.startsWith('/api/')) throw Error('Only local requests are available.');
    try {
      const packet = {path};
      if (options.method === 'POST') {
        if (!session) session = (await send({path:'/api/session'})).csrf;
        packet.token = session;
        packet.body = options.body;
      }
      const value = await send(packet);
      if (path === '/api/session') session = value.csrf;
      return {ok:true,status:200,json:async () => value};
    } catch (e) {
      return {ok:false,status:409,json:async () => ({error:e.message || 'Check the service state before trying again.'})};
    }
  };
  window.jobdeckCopy = text => send({path:'copy',text});
  window.jobdeckExport = text => send({path:'export',text});
})();
document.addEventListener('DOMContentLoaded', () => {
  const settings = document.getElementById('settings');
  if (settings) document.getElementById('service-controls').append(settings);
});
