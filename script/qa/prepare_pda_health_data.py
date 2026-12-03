#!/usr/bin/env python3
"""Inspect targeted PostgreSQL COPY streams; never connect to a DB or execute dump SQL."""
import argparse
import collections
import csv
import datetime as dt
import gzip
import hashlib
import json
import pathlib
import re
import subprocess
from html.parser import HTMLParser

def digest(path):
    h=hashlib.sha256()
    with pathlib.Path(path).open("rb") as stream:
        for block in iter(lambda:stream.read(1024*1024),b""): h.update(block)
    return h.hexdigest()

def copy_value(value):
    if value==r"\N": return None
    escapes={"n":"\n","r":"\r","t":"\t","b":"\b","f":"\f","v":"\v"}
    return re.sub(r"\\([0-7]{1,3}|.)",lambda m:chr(int(m[1],8)) if m[1].isdigit() else escapes.get(m[1],m[1]),value)

def table_rows(pg_restore,dump,table):
    with subprocess.Popen([pg_restore,"--data-only","--file=-","--table",table,str(dump)],stdout=subprocess.PIPE,text=True) as process:
        columns=None
        for line in process.stdout:
            if line.startswith("COPY "): columns=line.partition(" (")[2].partition(") FROM stdin;")[0].split(", ")
            elif line.rstrip("\n")==r"\.": columns=None
            elif columns:
                fields=line.rstrip("\n").split("\t")
                if len(fields)!=len(columns): raise ValueError("Invalid COPY field count")
                yield dict(zip(columns,map(copy_value,fields)))
        if process.wait(): raise RuntimeError("pg_restore inspection failed")

def dates(cache):
    try: value=json.loads(cache)
    except (ValueError,TypeError): value=cache
    values=[value] if isinstance(value,str) else value
    if not isinstance(values,list) or not values: return []
    try:
        if not all(isinstance(v,str) and re.fullmatch(r"\d{4}-\d{2}-\d{2}(?:T\d{2}:\d{2}(?::\d{2})?(?:Z|[+-]\d{2}:\d{2})?)?",v) for v in values): return []
        return [dt.datetime.fromisoformat(v).date() for v in values]
    except ValueError: return []

def keep_statement(statement,label):
    # Deselection is not permission to discard an operator's reviewed history.
    return statement["manual"]=="t" or (statement["selected_individual"]=="t" and
        (label in {"Title","Dates","Location","VirtualLocation","Webpage URL List","URI List","RDF Class"} or statement["status"]=="problem"))

class PastMarker(HTMLParser):
    def __init__(self):
        super().__init__()
        self.language=None
        self.past=False
        self.stack=[]
        self.alternates=[]
    def handle_starttag(self,tag,attrs):
        a=dict(attrs)
        if tag=="html": self.language=re.split("[-_]",(a.get("lang") or "").lower())[0]
        if tag=="link" and "alternate" in a.get("rel","").split() and a.get("href") and a.get("hreflang"):
            self.alternates.append({"language":re.split("[-_]",a["hreflang"].lower())[0],"url":a["href"]})
        if a.get("data-tag") in ("evenement_passe","past_event") and self.stack and "info__wrapper" in self.stack[-1][1].get("class","").split(): self.past=True
        if tag not in ("area","base","br","col","embed","hr","img","input","link","meta","param","source","track","wbr"): self.stack.append((tag,a))
    def handle_endtag(self,tag):
        for i in range(len(self.stack)-1,-1,-1):
            if self.stack[i][0]==tag:
                del self.stack[i:]
                break

def prepare(dump,cache_path,as_of,pg_restore,classification_path,sample=8):
    before=digest(dump)
    summary=json.loads(classification_path.with_suffix(".summary.json").read_text())
    if summary["as_of"]!=str(as_of): raise ValueError("Classification date differs")
    if before not in summary["input_sha256"].values() or digest(cache_path) not in summary["input_sha256"].values(): raise ValueError("Classification belongs to other immutable inputs")
    if summary.get("csv_sha256")!=digest(classification_path): raise ValueError("Regenerate audit to bind the CSV checksum before reducing data")
    tables={n:list(table_rows(pg_restore,dump,n)) for n in ("rdfs_classes","properties","websites")}
    site=next(w for w in tables["websites"] if w["seedurl"]=="placedesarts-com")
    classes={r["id"]:r["name"] for r in tables["rdfs_classes"]}
    props={r["id"]:r for r in tables["properties"]}
    pages=[p for p in table_rows(pg_restore,dump,"webpages") if p["website_id"]==site["id"] or p.get("discovery_target_website_id")==site["id"]]
    owners={p["website_id"] for p in pages}|{site["id"]}
    sources={s["id"]:s for s in table_rows(pg_restore,dump,"sources") if s["website_id"] in owners}
    page_ids={p["id"] for p in pages}
    scoped=[s for s in table_rows(pg_restore,dump,"statements") if s["webpage_id"] in page_ids and s["source_id"] in sources and (s["selected_individual"]=="t" or s["manual"]=="t")]
    selected=[s for s in scoped if s["selected_individual"]=="t"]
    by_page=collections.defaultdict(list)
    for s in selected: by_page[s["webpage_id"]].append(s)
    events=[p for p in pages if p["website_id"]==site["id"] and classes[p["rdfs_class_id"]]=="Event"]
    groups=collections.defaultdict(list)
    for p in events: groups[p["rdf_uri"]].append(p)
    current,protected=set(),set()
    for identity,members in groups.items():
        ds=[s for p in members for s in by_page[p["id"]] if props[sources[s["source_id"]]["property_id"]]["label"]=="Dates"]
        if any(v>=as_of for s in ds if s["status"] in ("ok","updated") for v in dates(s["cache"])): current.add(identity)
        if any(s["manual"]=="t" for s in ds) or len({p["language"] for p in members})>1: protected.add(identity)
    with classification_path.open(newline="") as stream: classified=list(csv.DictReader(stream))
    safe_rows=[r for r in classified if r["proposed_classification"]=="Safe to omit from the reduced test dataset"]
    safe={r["rdf_identity"] for r in safe_rows}
    if not safe<=groups.keys(): raise ValueError("Absent classified identity")
    problems={p["rdf_uri"] for p in events if any(s["status"]=="problem" for s in by_page[p["id"]])}
    history=sorted(problems&safe)[:sample]
    buckets=collections.defaultdict(list)
    for r in safe_rows: buckets[(r["console_archive_date"],r["resource_list_membership"])].append(r["rdf_identity"])
    queues=[sorted(set(v)-set(history)) for _,v in sorted(buckets.items())]
    while len(history)<sample and any(queues):
        for q in queues:
            if q and len(history)<sample: history.append(q.pop(0))
    retained=(set(groups)-safe)|current|protected|set(history)
    kept_events=[p for p in events if p["rdf_uri"] in retained]
    kept_urls={p["url"] for p in kept_events}
    original_urls={p["url"] for p in events}
    lists=[p for p in pages if classes[p["rdfs_class_id"]]=="ResourceList"]
    expected=set()
    for p in lists:
        for s in by_page[p["id"]]:
            src=sources[s["source_id"]]
            if src["selected"]=="t" and props[src["property_id"]]["label"]=="Webpage URL List": expected.update(json.loads(s["cache"]))
    kept_ids={p["id"] for p in kept_events}|{p["id"] for p in pages if classes[p["rdfs_class_id"]]!="Event"}
    rows=[]
    for s in scoped:
        label=props[sources[s["source_id"]]["property_id"]]["label"]
        if s["webpage_id"] not in kept_ids or not keep_statement(s,label): continue
        row={k:s[k] for k in ("id","webpage_id","source_id","cache","status","status_origin","manual","selected_individual","cache_refreshed","cache_changed","fetch_provenance","created_at","updated_at") if k in s}
        if label in ("Webpage URL List","URI List") and s["selected_individual"]=="t":
            if s["manual"]=="t": raise ValueError("A reviewed ResourceList requires explicit fixture preparation")
            urlrow=next(x for x in by_page[s["webpage_id"]] if props[sources[x["source_id"]]["property_id"]]["label"]=="Webpage URL List")
            urls,values=json.loads(urlrow["cache"]),json.loads(s["cache"])
            if len(urls)!=len(values): raise ValueError("Misaligned original lists")
            row["cache"]=json.dumps([v for u,v in zip(urls,values) if u in kept_urls],ensure_ascii=False,separators=(",",":"))
        rows.append(row)
    reviewed=[s for s in scoped if s["webpage_id"] in kept_ids and s["manual"]=="t"]
    assert {s["id"] for s in reviewed}<={s["id"] for s in rows},"Reviewed history was dropped"
    originals={s["id"]:s for s in reviewed}
    assert all(all(originals[s["id"]][k]==v for k,v in s.items()) for s in rows if s["id"] in originals),"Reviewed history was modified"
    source_rows=[]
    for s in sources.values():
        if re.search(r"api[_-]?key|access[_-]?token|password|authorization|bearer|AIza|https?://[^/\s]+:[^/\s]+@",s["algorithm_value"],re.I): raise ValueError("Potential sensitive Source configuration needs private review")
        row={k:s[k] for k in ("id","website_id","property_id","language","selected","auto_review","render_js","label","created_at","updated_at","algorithm_value")}
        row["original_algorithm_sha256"]=hashlib.sha256(s["algorithm_value"].encode()).hexdigest()
        source_rows.append(row)
    fields=("id","seedurl","name","graph_name","default_language","distillator_mode","monitorable","schedule_every_days","schedule_time","last_refresh","created_at","updated_at")
    kept_pages=[{k:v for k,v in p.items() if k!="jsonld_output_id"} for p in pages if p["id"] in kept_ids]
    result={"schema_version":1,"as_of":str(as_of),"website_id":site["id"],
        "provenance":{"dump_sha256":before,"cache_sha256":digest(cache_path),"classification_csv_sha256":digest(classification_path),"policy":"omit-only-audited-console-historical-candidates-v1","historical_sample":sample,"no_live_or_synthetic_exclusion_receipts":True},
        "baseline":{"event_pages":len(events),"identities":len(groups),"current_resources":len(current),"temporally_unresolved_without_receipts":len(groups)-len(current),"languages":dict(collections.Counter(p["language"] for p in events)),"expected_urls":len(expected),"missing_urls":sorted(expected-original_urls),"additional_urls":len(original_urls-expected),"selected_statement_statuses":dict(collections.Counter(s["status"] for s in selected))},
        "reduction":{"event_pages":len(kept_events),"omitted_audited_identities":sorted(set(groups)-retained),"retained_audited_historical_sample":sorted(safe&retained),"expected_urls":len(expected&kept_urls),"missing_urls":[],"additional_urls":len(kept_urls-expected),"omitted_current":len(current-retained),"reviewed_statements":len(reviewed),"unselected_reviewed_statements":sum(s["selected_individual"]!="t" for s in reviewed)},
        "tables":{"rdfs_classes":tables["rdfs_classes"],"properties":tables["properties"],"websites":[{k:w[k] for k in fields if k in w} for w in tables["websites"] if w["id"] in owners],"sources":source_rows,"webpages":kept_pages,"statements":rows}}
    assert digest(dump)==before,"Original changed"
    return result

if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__)
    for n in ("dump","cache","classification-csv","output"): p.add_argument("--"+n,type=pathlib.Path,required=True)
    p.add_argument("--as-of",type=dt.date.fromisoformat,default=dt.date(2026,12,3))
    p.add_argument("--pg-restore",default="pg_restore")
    a=p.parse_args()
    if a.output.exists() or a.output.resolve() in (a.dump.resolve(),a.cache.resolve(),a.classification_csv.resolve()): p.error("Output must be a new, separate file")
    result=prepare(a.dump,a.cache,a.as_of,a.pg_restore,a.classification_csv)
    a.output.write_text(json.dumps(result,ensure_ascii=False,sort_keys=True,indent=2)+"\n")
    print(json.dumps({k:result[k] for k in ("provenance","baseline","reduction")}))
