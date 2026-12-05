#!/usr/bin/env python3
"""Explicit public GET evidence collection; never used by offline DSL replay.
Input JSON: list of absolute publisher-declared URLs. Output immutable body rows
and a separate per-attempt log. Stops a host on access/rate restrictions.
"""
import argparse, datetime, hashlib, json, time, urllib.request, urllib.error, urllib.parse
from pathlib import Path
p=argparse.ArgumentParser()
p.add_argument('--urls',required=True); p.add_argument('--output',required=True)
p.add_argument('--max-requests',type=int,default=65)
a=p.parse_args(); dest=Path(a.output)
if dest.exists(): raise SystemExit('Refusing to overwrite captured evidence')
urls=list(dict.fromkeys(json.loads(Path(a.urls).read_text())))
allowed={'www.amphitheatrecogeco.com','amphitheatrecogeco.com','www.placedesarts.com','placedesarts.com'}
attempts=[]; rows=[]; stopped=set(); last=[0.0]
class Stop(Exception):pass
class Redirect(urllib.request.HTTPRedirectHandler):
 def redirect_request(self,req,fp,code,msg,headers,newurl):
  admit(newurl)
  return super().redirect_request(req,fp,code,msg,headers,newurl)
def admit(url):
 u=urllib.parse.urlsplit(url)
 if u.scheme!='https' or u.hostname not in allowed or u.username or u.password or u.port not in (None,443):raise Stop('Unapproved destination')
 if u.hostname in stopped:raise Stop('Host suspended')
 if len(attempts)>=a.max_requests:raise Stop('Request cap')
 time.sleep(max(0,2-(time.monotonic()-last[0])))
 last[0]=time.monotonic(); attempts.append({'url':url,'at':datetime.datetime.now(datetime.timezone.utc).isoformat()})
opener=urllib.request.build_opener(Redirect())
for url in urls:
 try:
  admit(url)
  req=urllib.request.Request(url,headers={'User-Agent':'Footlight offline acceptance evidence/1.0'})
  try:r=opener.open(req,timeout=20)
  except urllib.error.HTTPError as e:r=e
  body=r.read(5*1024*1024+1)
  if len(body)>5*1024*1024:raise Stop('Body size cap')
  attempts[-1].update(status=r.code,sha256=hashlib.sha256(body).hexdigest(),bytes=len(body),final_url=r.url)
  if r.code in (403,429) or (r.code==503 and r.headers.get('Retry-After')):stopped.add(urllib.parse.urlsplit(r.url).hostname)
  stamp=datetime.datetime.now(datetime.timezone.utc).isoformat()
  rows.append({'uri':urllib.parse.quote_plus(url,safe=''),'html':body.decode('utf-8',errors='replace'),'http_response_code':str(r.code),'scrape_date':stamp,'successful_refresh':stamp if r.code==200 else None,'cache_origin':'controlled_live_read','final_url':r.url})
 except Exception as e:
  if attempts:attempts[-1]['error_class']=type(e).__name__
 dest.parent.mkdir(parents=True,exist_ok=True)
 dest.write_text(json.dumps(rows));dest.chmod(0o600)
 dest.with_suffix('.attempts.json').write_text(json.dumps(attempts,indent=2))
print(json.dumps({'rows':len(rows),'requests':len(attempts),'statuses':{s:sum(r['http_response_code']==s for r in rows)for s in set(r['http_response_code']for r in rows)}}))
