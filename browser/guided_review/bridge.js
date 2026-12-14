 window.addEventListener('message',async event=>{
  if(event.source!==window||event.origin!==location.origin||event.data?.channel!=='footlight-guided-request')return;
  const {id,op,args}=event.data;
  try{const result=await chrome.runtime.sendMessage({op,args});window.postMessage({channel:'footlight-guided-result',id,result},location.origin);}
  catch(e){window.postMessage({channel:'footlight-guided-result',id,error:e.message},location.origin);}
 });
