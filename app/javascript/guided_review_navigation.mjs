export function publisherState(tab,url,samePage){
 if(tab.status==='complete'&&samePage(tab.url,url))return 'ready';
 if(tab.status==='complete'&&tab.url)return 'different';
 return 'settling';
}
export async function waitForPublisher(getTab,url,samePage,delay,{attempts=60,stableSamples=3,strict=false}={}){
 let consecutive=0,last=null;
 for(let n=0;n<attempts;n++){
  last=await getTab();
  const state=publisherState(last,url,samePage);
  if(state==='different'&&strict)throw Error('Publisher navigated to a different page: '+last.url);
  consecutive=state==='ready'?consecutive+1:0;
  if(consecutive>=stableSamples)return last;
  if(n+1<attempts)await delay(250);
 }
 throw Error('Publisher did not settle on the requested page (status: '+(last?.status||'unknown')+', URL: '+(last?.url||'unavailable')+'). Retry evidence.');
}
