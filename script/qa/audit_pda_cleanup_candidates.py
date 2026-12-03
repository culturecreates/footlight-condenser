#!/usr/bin/env python3
"""Audit Console archive-date candidates from immutable evidence, without a DB connection."""
import argparse
import collections
import csv
import datetime as dt
import gzip
import hashlib
import json
import pathlib
import re
from urllib.parse import unquote,urlparse,urljoin
from prepare_pda_health_data import table_rows,dates,PastMarker,digest

def slug(url): return unquote(urlparse(url).path.rstrip("/").split("/")[-1])

def console_rows(text):
    pending=[]
    for line in text.splitlines():
        v=line.strip()
        if not v: continue
        if re.fullmatch(r"\d{4}-\d{2}-\d{2}",v):
            if len(pending)<2 or not re.fullmatch(r"(?:[a-zA-Z0-9_-]|%[A-Fa-f0-9]{2})+",pending[-1]): raise ValueError("Console row has no unambiguous slug")
            yield {"slug":unquote(pending[-1]),"title":pending[-2],"console_archive_date":v}
            pending=[]
        else: pending.append(v)

def classify(*,matched,current,positive,uncertain_review,bilingual):
    if current: return "Retain as current","Usable selected current/future Dates override archive clustering and past markers."
    if matched==1 and positive and not uncertain_review and not bilingual:
        return "Safe to omit from the reduced test dataset","Unique PdA slug, own-language cached HTTP 200 publisher past marker, no selected current/future Dates or uncertain reviewed Dates. Frozen fixture omission only, not a live-site exclusion."
    return "Retain as historically ambiguous or important for regression tests","Historical evidence is unavailable/ambiguous, or reviewed Dates/established bilingual ownership require protection."

def audit(dump,cache,console,pg_restore,as_of):
    provenance={p.name:digest(p) for p in (dump,cache,console)}
    classes={r["id"]:r["name"] for r in table_rows(pg_restore,dump,"rdfs_classes")}
    props={r["id"]:r["label"] for r in table_rows(pg_restore,dump,"properties")}
    website=next(r for r in table_rows(pg_restore,dump,"websites") if r["seedurl"]=="placedesarts-com")
    pages=[r for r in table_rows(pg_restore,dump,"webpages") if r["website_id"]==website["id"] or r.get("discovery_target_website_id")==website["id"]]
    owners={p["website_id"] for p in pages}
    sources={r["id"]:r for r in table_rows(pg_restore,dump,"sources") if r["website_id"] in owners}
    ids={p["id"] for p in pages}
    by_page=collections.defaultdict(list)
    for r in table_rows(pg_restore,dump,"statements"):
        if r["webpage_id"] in ids and r["selected_individual"]=="t" and r["source_id"] in sources: by_page[r["webpage_id"]].append(r)
    events=[p for p in pages if p["website_id"]==website["id"] and classes[p["rdfs_class_id"]]=="Event"]
    by_slug,by_identity=collections.defaultdict(list),collections.defaultdict(list)
    for p in events:
        by_slug[slug(p["url"])].append(p)
        by_identity[p["rdf_uri"].replace("footlight:","http://kg.footlight.io/resource/")].append(p)
    inventory=set()
    for p in pages:
        if classes[p["rdfs_class_id"]]=="ResourceList":
            for s in by_page[p["id"]]:
                src=sources[s["source_id"]]
                if src["selected"]=="t" and props[src["property_id"]]=="Webpage URL List": inventory.update(json.loads(s["cache"]))
    evidence=collections.defaultdict(list)
    csv.field_size_limit(32*1024*1024)
    with gzip.open(cache,"rt",newline="") as stream:
        for r in csv.DictReader(stream):
            url=unquote(r["uri"])
            if urlparse(url).hostname not in ("placedesarts.com","www.placedesarts.com"): continue
            parser=PastMarker();parser.feed(r["html"] or "")
            evidence[slug(url)].append({"url":url,"http_status":r["http_response_code"],"scrape_date":r["scrape_date"],"successful_refresh":r["successful_refresh"],
                "publisher_past_marker":parser.past,"language":parser.language,"html_sha256":hashlib.sha256((r["html"] or "").encode()).hexdigest(),
                "declared_alternates":[{"language":a["language"],"url":urljoin(url,a["url"])} for a in parser.alternates if urlparse(urljoin(url,a["url"])).hostname in ("placedesarts.com","www.placedesarts.com")]})
    all_console=list(console_rows(console.read_text()))
    candidates=[r for r in all_console if r["console_archive_date"] in ("2027-09-04","2027-07-10")]
    result=[]
    for entry in candidates:
        matched=by_slug[entry["slug"]]
        for page in matched or [None]:
            siblings=by_identity[page["rdf_uri"].replace("footlight:","http://kg.footlight.io/resource/")] if page else []
            ds=[s for p in siblings for s in by_page[p["id"]] if props[sources[s["source_id"]]["property_id"]]=="Dates"]
            current=any(v>=as_of for s in ds if s["status"] in ("ok","updated") for v in dates(s["cache"]))
            uncertain=any(s["manual"]=="t" and (not dates(s["cache"]) or s["status"] not in ("ok","updated")) for s in ds)
            ev=evidence[entry["slug"]]
            positive=any(r["publisher_past_marker"] and r["http_status"]=="200" and page and r["language"]==page["language"] for r in ev)
            bilingual=len({p["language"] for p in siblings})>1
            classification,reason=classify(matched=len(matched),current=current,positive=positive,uncertain_review=uncertain,bilingual=bilingual)
            alternates=sorted({a["url"] for r in ev for a in r["declared_alternates"] if page and a["language"]!=page["language"]})
            result.append({"console_slug":entry["slug"],"event_id":page["id"] if page else "","url":page["url"] if page else "","rdf_identity":page["rdf_uri"] if page else "",
                "archive_date":page["archive_date"] if page else "","console_archive_date":entry["console_archive_date"],
                "archive_state_as_of":("archived" if page["archive_date"] and dt.date.fromisoformat(page["archive_date"][:10])<=as_of else "active") if page else "unknown",
                "saved_dates":json.dumps([{k:s[k] for k in ("id","webpage_id","cache","status","manual")} for s in ds],ensure_ascii=False),
                "historical_evidence":json.dumps(ev,ensure_ascii=False),
                "resource_list_membership":"exact_saved_url" if page and page["url"] in inventory else "unique_slug_in_saved_list" if any(slug(u)==entry["slug"] for u in inventory) else "not_in_saved_lists",
                "live_resource_list_membership":"INCONCLUSIVE_offline_snapshot_only",
                "bilingual_counterparts":json.dumps([{k:p[k] for k in ("id","url","language","rdf_uri")} for p in siblings if p!=page]),
                "publisher_declared_counterpart_urls":json.dumps(alternates),"counterpart_acquisition":"Declared URL is not acquired HTML or verified ownership",
                "match_basis":"unique_same_publisher_slug" if len(matched)==1 else "missing_or_ambiguous_slug","proposed_classification":classification,"explanation":reason})
    assert provenance=={p.name:digest(p) for p in (dump,cache,console)},"Input changed"
    summary={"as_of":str(as_of),"input_sha256":provenance,"console_rows":len(all_console),"candidate_rows":len(candidates),
        "archive_groups":dict(collections.Counter(r["console_archive_date"] for r in candidates)),"csv_rows":len(result),
        "classifications":dict(collections.Counter(r["proposed_classification"] for r in result)),
        "missing_dump_matches":sum(not r["event_id"] for r in result),"bilingual_candidates":sum(r["bilingual_counterparts"]!="[]" for r in result),
        "publisher_declared_counterparts":sum(r["publisher_declared_counterpart_urls"]!="[]" for r in result),
        "limitation":"Unique slugs do not grant RDF merge authority; cache/list observations are not current live verification."}
    return result,summary

if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__)
    for n in ("dump","cache","console","output"): p.add_argument("--"+n,type=pathlib.Path,required=True)
    p.add_argument("--pg-restore",default="pg_restore")
    p.add_argument("--as-of",type=dt.date.fromisoformat,default=dt.date(2026,12,3))
    a=p.parse_args()
    if a.output.exists() or a.output.with_suffix(".summary.json").exists(): p.error("Outputs must be new")
    rows,summary=audit(a.dump,a.cache,a.console,a.pg_restore,a.as_of)
    if not rows: raise ValueError("No candidates matched the requested archive-date groups")
    with a.output.open("w",newline="") as stream:
        writer=csv.DictWriter(stream,fieldnames=list(rows[0]));writer.writeheader();writer.writerows(rows)
    summary["csv_sha256"]=digest(a.output)
    a.output.with_suffix(".summary.json").write_text(json.dumps(summary,indent=2)+"\n")
    print(json.dumps(summary))
