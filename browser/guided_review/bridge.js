window.addEventListener('message',async event=>{
  if(event.source!==window||event.origin!==location.origin||event.data?.channel!=='footlight-guided-request')return;
  const {id,op,args}=event.data;
  try{
    const response=await chrome.runtime.sendMessage({op,args});
    if(!response||response.error)throw Error(response?.error||'No extension response');
    window.postMessage({channel:'footlight-guided-result',id,result:response.result},location.origin);
  }catch(e){window.postMessage({channel:'footlight-guided-result',id,error:e.message},location.origin);}
});
