#!/usr/bin/env python3
"""Build an exhaustive runtime index and an explicitly provisional behavior map.

Name/path rules are triage, never proof of assertion subsumption. Only curated
comparisons and executed fault detections may support retirement proposals.
"""
import argparse
import collections
import csv
import hashlib
import json
import pathlib
import re

SCENARIOS = [
 ("S01","Extract ordered Event URLs through existing DSL","Format independence, exact URLs/order, no invented collection configuration","resource_lists/dynamic_discovery_test.rb","resource_lists/saved_dsl_replay_test.rb","Review semantic overlap; preserve XML/HTML/JSON and nested fetch boundaries"),
 ("S02","Capture complete paginated inventories","Repeated filters, encoded query syntax, observed shards, budgets, terminal proofs","resource_lists/dynamic_discovery_test.rb","resource_lists/numbered_page_query_test.rb","Retain platform/query/terminal failure partitions until separately fault-tested"),
 ("S03","Acquire before correspondence is resolved","Partial inventory, interrupted extraction, equal-Date collisions, unrelated progress","resource_lists/webpage_acquisition_test.rb","resource_lists/coordinated_refresh_test.rb","Retain acquisition independence and no-refetch reconciliation"),
 ("S04","Propose natural correspondence without authorizing merges","Shifted order, overlap, missing counterparts, positional ambiguity","resource_lists/coordinated_refresh_test.rb","resource_lists/pairing_comparison_test.rb","Retain natural proposal versus correspondence distinction"),
 ("S05","Use explicit keys and publisher-backed correspondence","Key collision, unpair decisions, disjoint keys, declared alternates","resource_lists/coordinated_refresh_test.rb","resource_lists/keyed_calendar_review_test.rb","Review happy-path duplication; retain authority/conflict variants"),
 ("S06","Protect RDF owners and reviewed Statements","Cross-site owner, conflicting established identities, manual selections, transaction rechecks","integration/stored_pairing_audit_test.rb","helpers/statements_helper_refresh_test.rb","Retain identity and manual protection at independent consumers"),
 ("S07","Reverse one/two language modes safely","FR/EN default changes, retained inactive pages, ownership and Statement stability","resource_lists/coordinated_refresh_test.rb","resource_lists/language_refresh_parity_test.rb","Migration hold: keep lifecycle and language-specific selection tests"),
 ("S08","Exclude only independently confirmed historical Events","Publisher marker, archive/receipt reversibility, expiry and future recovery","resource_lists/coordinated_refresh_test.rb","resource_lists/historical_exclusion_test.rb","Happy marker overlaps; retain receipt persistence/recovery boundaries"),
 ("S09","Keep missing or uncertain Dates out of permanent exclusions","No Dates, failed probes, ambiguous reviewed Dates, future evidence, archive clusters","resource_lists/coordinated_refresh_test.rb","resource_lists/event_dates_probe_test.rb","Retain negative historical classification conditions"),
 ("S10","Admit only safe network requests and redirects","Private hops, URL normalization, unsupported schemes, SSRF and response guard","integration/resource_list_cache_reentrancy_test.rb","distillator/fetch_guard_test.rb","Retain wire-level guard tests independent of mocked workflow transport"),
 ("S11","Keep last-good data through failed fetches","404 retained body, 503, content challenge, force/freshness, abort-without-write","integration/wringer_contract_distillator_test.rb","distillator/fetch_cache_store_test.rb","Review happy cache-hit overlaps; retain failure/profile/last-good semantics"),
 ("S12","Preserve cache identity and collision safety","URL keys, fragments, one decode, nested writes, model and database races","integration/resource_list_cache_reentrancy_test.rb","distillator/fetch_cache_write_race_test.rb","Two aggregate URL-key copies are retirement candidates; real races retained"),
 ("S13","Fetch rendered and JSON POST variants correctly","Renderer absence, JSON method/body, content profile and backend provenance","integration/distillator_render_js_export_test.rb","distillator/rendered_fetch_test.rb","Migration hold: separate rendering/POST/runtime paths"),
 ("S14","Compare backends and roll back safely","Legacy/native identity differences, Shadow history, failures and read-only rollback","integration/distillator_rollout_rollback_test.rb","distillator/fetch_service_test.rb","Migration hold; similar outputs are not evidence of shared implementations"),
 ("S15","Honor DSL abort and accumulation state","Nested arrays, atomic abort, conditional stop, thread/context reset","integration/statements_helper_scrape_integration_test.rb","dsl/production_accumulation_contract_test.rb","Retain production/differential contracts until old path is formally retired"),
 ("S16","Execute selected DSL/library definitions faithfully","Selectors, URL steps, library shortcuts, placeholders and safe nested operations","integration/statements_helper_scrape_integration_test.rb","dsl/library_expander_test.rb","Review helper duplication only after caller and DSL boundary comparison"),
 ("S17","Compare independently saved Date evidence","ISO validity, no guessed zone, performance multisets and duplicate occurrences","resource_lists/coordinated_refresh_test.rb","resource_lists/saved_event_dates_test.rb","Retain duplicate/invalid Date fingerprint tests"),
 ("S18","Reconcile Price and Location with production policy","Confirmed match=true, Search Exceptions, geography, local lookup, price variants","integration/distillator_manual_link_export_test.rb","helpers/place_selection_policy_test.rb","Retain confirmed/unconfirmed/geographical partitions"),
 ("S19","Publish only eligible resolved Events/Series","Pending identity suppression, required fields, optional values, EventSeries safety","resource_lists/webpage_acquisition_test.rb","services/event_series_export_safety_test.rb","Retain pending-owner and Series failure tests; invalid-Dates policy remains open"),
 ("S20","Preserve exported RDF semantics","RDF identities, graph isomorphism, subevents, language tags, offers, locations","integration/distillator_refresh_then_export_test.rb","distillator/export_invariance_test.rb","Retain frozen golden, production-equivalent and semantic-baseline guards"),
 ("S21","Wait for actual refresh completion before export","Descendant jobs, failed/suspended work, completion versus scheduling timestamps","jobs/consolidated_refresh_completion_test.rb","jobs/adaptive_refresh_test.rb","Retain completion/retry/export gating"),
 ("S22","Pace actual requests across workers","Redirect admission, shared slots, Retry-After, cache hits, logical retry URL","jobs/adaptive_refresh_test.rb","distillator/pacing/transport_test.rb","Retain concurrency/wire-admission tests; mocked jobs do not subsume them"),
 ("S23","Migrate schemas and copies without identity loss","Production-only columns, test-copy isolation, upgrade/rollback and repair","integration/distillator_transition_copy_test.rb","distillator/staging_rollout_repair_test.rb","Migration hold until actual upgrade and published parity acceptance"),
 ("S24","Review diagnostics without granting import authority","Saved previews, operator decisions, stale manifests and invalid inputs","integration/stored_pairing_audit_test.rb","resource_lists/diagnostic_pairing_preview_test.rb","Review preview overlap; keep decision journal/admission differences"),
 ("S25","Assess Website health from qualified evidence","Configuration readiness, saved versus independent inventory, source scope/freshness","controllers/health_controller_test.rb","health/configuration_readiness_test.rb","Retain configuration/evidence provenance versus actual source validity"),
 ("S26","Assess Event and Statement health without inventing history","Logical bilingual resources, current/historical cohorts, invalid/unknown evidence","controllers/health_controller_test.rb","health/pda_saved_evidence_safety_test.rb","Retain read-only and unknown-versus-failed semantics"),
 ("S27","Maintain operator configuration and data selections","Website/Source/Statement CRUD, validation and selection persistence","controllers/websites_controller_test.rb","models/statement_test.rb","Provisional broad bucket: manually review independent CRUD/validation conditions"),
 ("S28","Keep routes API/UI and access contracts usable","Response shape, auth, navigation, filters, pagination, accessible actions","controllers/events_controller_test.rb","queries/events/index_query_test.rb","Review repeated rendering setup; preserve endpoint-specific contracts"),
 ("S29","Inspect and maintain cache operational evidence","Cache index, comparison, diagnostics, freshness/provenance and UI actions","controllers/distillator/cache_controller_test.rb","distillator/cache_compare_test.rb","Review duplicated view assertions without removing stored-evidence cases"),
 ("S30","Resume interrupted jobs idempotently","Advisory locks, repeated imports, interrupted receipts and no partial publication","jobs/refresh_website_job_test.rb","resource_lists/coordinated_refresh_test.rb","Retain locks/retries and crash recovery distinct from successful refresh"),
 ("S31","Replay frozen QA evidence without live side effects","Private snapshots, replay completeness, held/provisional identities, QA isolation","resource_lists/danse_danse_virgin_copy_lifecycle_test.rb","resource_lists/offline_cached_page_audit_test.rb","Migration/data hold: synthetic pass is not published real-data parity"),
 ("S32","Keep test boot schema and documentation guards trustworthy","Disposable database checks, migration readiness, environment and fixture hygiene","scripts/run_local_tests_test.rb","foreign_key_ordered_fixtures_test.rb","Retain test-environment safety; never trade it for fewer tests")
]

# Ordered file rules define a reproducible triage map, not an exhaustive human
# interpretation of 3,452 assertion bodies. Workflow titles refine cross-cutting files.
PATH_RULES = [
 ('S21',r'website_refresh_cycle'),
 ('S32',r'test/(scripts|docs|test_hygiene)/|foreign_key_ordered'),
 ('S22',r'pacing/|fetch_pacing|adaptive_refresh|qa_fetch_pacer'),
 ('S21',r'consolidated_refresh_completion|refresh_cycle|export_graph_to_databus|export_artsdata_task'),
 ('S25',r'health/configuration|health/saved_inventory|health_controller|health/diagnostic'),
 ('S26',r'/health/'),
 ('S18',r'place_selection|search_cckg|search_condenser|format_datatype|joliette_availability|places_controller'),
 ('S20',r'export_invariance|export_normalizer|export_artsdata|refresh_then_export|manual_link_export|graph_diff|serializers/'),
 ('S20',r'jsonld_|json_uri_wrapper|local_graph_generator|rdf_loader|databus_replay'),
 ('S20',r'refresh_rdf_uri_cache'),
 ('S19',r'event_series|effective_selection|default_language_shared'),
 ('S03',r'webpage_acquisition'),
 ('S08',r'historical_exclusion|historical_backlog'),
 ('S09',r'event_dates_probe'),
 ('S17',r'saved_event_dates|fingerprint|snapshot_language_parity|language_refresh_parity'),
 ('S12',r'wringer_url_key|fetch_cache_write_race|cache_reentrancy'),
 ('S11',r'fetch_cache_store|fetch_cache_encoding|wringer_contract|wringer_compat|page_evidence|html_content'),
 ('S10',r'fetch_guard|url_safety|dsl/url_resolver|native_fetch'),
 ('S10',r'fetch_eligibility'),
 ('S13',r'rendered_fetch|render_js_export|json_post|phantomjs|renderers/'),
 ('S29',r'distillator/cache_|cache_link|cache_ui|fresh_wringer_snapshot'),
 ('S29',r'cache_task|webpage_removal_candidate'),
 ('S23',r'rollout_copy|transition_copy|staging_rollout_repair|migration_comparator|production_preflight'),
 ('S14',r'fetch_service|fetch_mode|shadow|rollout|transition_|site_transition|promotion_readiness|p0_transition|p1_|fetch_response_contract|fetch_replay'),
 ('S14',r'capability_map|cohorts/|comparison_refresh_proxy|fetch_recorder|migration_status|statement_parity_check|extracted_parity_comparison|wringer_endpoint|wringer_issue_set|wringer_rules|wringer_system_error'),
 ('S28',r'operator_next_action|website_action_summary|website_index_groups|website_operation_status|website_webpage_summary'),
 ('S16',r'dsl_algorithm_runner|dsl_content_parser|html_absolutizer|html_rewriter|services/wringer_client'),
 ('S15',r'/pipeline/'),
 ('S30',r'preprocessing/|refresh_webpage_statements|refresh_websites_task'),
 ('S23',r'create_test_copy|shared/source_identity'),
 ('S15',r'accumulation|semantic_interpreter|pipeline_interpreter|pipeline_evaluator|dsl_contract|dsl_contract_sentinel'),
 ('S16',r'/dsl/|statements_helper_scrape|statements_helper_refresh|cc_wringer|dsl_library'),
 ('S02',r'pagination|pager|page_query|page_path|page_label|probe_stop|total_evidence|terminal|next_evidence|short_page|algolia|json_page|offset_json|page_observation|signe_laval|observed_url_order'),
 ('S01',r'dynamic_discovery|discovery_snapshot|configured_calendar|link_inventory|saved_dsl_replay|resource_list_shortcuts|qa_copy_uri_list'),
 ('S24',r'stored_pairing_audit|diagnostic_|pairing_audit_table|reviewed_key'),
 ('S05',r'keyed_|paired_event'),
 ('S04',r'pairing_comparison|pairing_preview'),
 ('S31',r'/resource_lists/|qa_shared|qa_fetch_isolation|fixture_helpers|fixture_pack'),
 ('S30',r'test/jobs/'),
 ('S28',r'queries/|harmonized|admin_table|application_helper|structured_data|events_controller|resources_controller|monitoring|dashboard|reports_controller|presenters/'),
 ('S27',r'test/(controllers|models|helpers)/'),
]

WORKFLOW_RULES = [
 ('S07',r'one_to_two|one.*two.*one|reverse|default_language|language.*mode'),
 ('S03',r'acquis|partial_extraction|available_webpages|interrupted_fetch|missing_counterpart.*fetch'),
 ('S19',r'export|publish|provisional'),
 ('S09',r'missing_dates|reviewed_future|dates.*never_exclude|genuine|undated|reviewed_dates'),
 ('S08',r'past|historical|exclu'),
 ('S06',r'conflict|owner|manual|authoritative|repoint'),
 ('S07',r'one_to_two|one.*two.*one|reverse|default_language|language.*mode'),
 ('S30',r'idempoten|repeat|interrupted|atomic|lock|resume'),
 ('S17',r'date|fingerprint'),
 ('S05',r'key|declared|publisher|reciprocal'),
 ('S04',r'natural|order|counterpart|position'),
 ('S24',r'review|manifest|decision|preview|diagnostic'),
 ('S01',r'dsl|xml|html|json|collect|discovery'),
]

def classify(item):
    path=item['file']; method=item['method'].lower()
    if any(p in path for p in ('coordinated_refresh_test','stored_pairing_audit_test','webpage_acquisition_test')):
        for scenario,pattern in WORKFLOW_RULES:
            if re.search(pattern,method): return scenario,'workflow_name_rule'
    for scenario,pattern in PATH_RULES:
        if re.search(pattern,path): return scenario,'path_rule'
    return 'S27','unreviewed_fallback'

def body_groups(tests):
    groups=collections.defaultdict(list)
    for t in tests:
        if t.get('body_sha256'):groups[t['body_sha256']].append(t)
    return [v for v in groups.values() if len(v)>1]

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--inventory',type=pathlib.Path,required=True)
    p.add_argument('--output',type=pathlib.Path,required=True)
    a=p.parse_args(); tests=json.loads(a.inventory.read_text())['tests']
    a.output.mkdir(parents=True,exist_ok=True)
    for t in tests:
        t['scenario'],t['mapping_basis']=classify(t)
        t['related_scenarios']=sorted({s for s,pattern in PATH_RULES if re.search(pattern,t['file'])}-{t['scenario']})
        t['conditions_inferred_from_name']=[word for word in ('missing','invalid','conflict','duplicate','manual','failed','failure','retry','timeout','abort','empty','partial','stale','rollback','preserv','idempoten','block','revers') if word in t['method'].lower()]
        t['decision']='retain_pending_semantic_review'
        t['migration_hold']=bool(re.search(r'legacy|shadow|transition|rollout|parity|replay|production_equivalent|historical_accumulation',t['file']+' '+t['method']))
    retire={
      'Distillator::WringerUrlKeyTest#test_uri_key_exact_outputs_match_rollout_contract_cases',
      'WringerContractDistillatorTest#test_wringer_url-key_contract_exact_cases_match_legacy_outputs',
      'Distillator::CacheIndexQueryTest#test_applies_ruby-derived_hint_filtering_before_pagination',
      'JsonldGeneratorTest#test_convert_multiple_locations_to_subEvents',
      'ResourceLists::PairedEventLinkAuditTest#test_challenge_response_cannot_verify_the_pairing',
      'StatementsControllerTest#test_show_retrieves_trace_after_redirect_and_keeps_session_trace'
    }
    for t in tests:
        if t['id'] in retire:t['decision']='propose_consolidate_aggregate_after_fault_validation'
    fields=['id','file','line','body_end_line','scenario','related_scenarios','mapping_basis','decision','migration_hold','conditions_inferred_from_name','assertion_calls','mock_calls','body_sha256','source_sha256']
    with (a.output/'test-inventory.csv').open('w',newline='') as stream:
        writer=csv.DictWriter(stream,fieldnames=fields,extrasaction='ignore',lineterminator='\n');writer.writeheader()
        for t in tests:writer.writerow({k:('|'.join(v) if isinstance(v,list) else v) for k,v in t.items()})
    counts=collections.Counter(t['scenario'] for t in tests)
    scenarios=[dict(zip(('id','behavior','distinct_failure_conditions','workflow_example','targeted_example','decision'),row),mapped_tests=counts[row[0]]) for row in SCENARIOS]
    # Resolve abbreviated example paths explicitly; do not invent absent links.
    all_files={t['file'] for t in tests}
    for s in scenarios:
        for field in ('workflow_example','targeted_example'):
            suffix=s[field]
            matches=[f for f in all_files if f.endswith('/'+suffix) or f==('test/'+suffix)]
            s[field]=matches[0] if len(matches)==1 else None
    (a.output/'scenario-catalog.json').write_text(json.dumps(scenarios,indent=2)+'\n')
    groups=body_groups(tests)
    duplicates=[{'body_sha256':g[0]['body_sha256'],'test_ids':[t['id'] for t in g],'source_locations':sorted({f"{t['file']}:{t['line']}" for t in g}),'classification':'candidate_only_setup_and_parameter_context_not_compared'} for g in groups]
    (a.output/'structural-overlap.json').write_text(json.dumps(duplicates,indent=2)+'\n')
    manifest={'schema_version':1,'baseline_commit':'c64746f7c2bb9dd3d9909bcb172604b22b85a319','scope':'full previously executed non-browser Rails suite','runtime_test_count':len(tests),'proposed_retained_count':len(tests)-len(retire),'exclude_test_ids':sorted(retire),'disposition':'proposal_only_no_tests_deleted','restriction':'Fault experiments are sampled evidence, not proof of a globally minimal suite. All other tests remain retained.'}
    (a.output/'retained-suite-proposal.json').write_text(json.dumps(manifest,indent=2)+'\n')
    summary={'runtime_tests':len(tests),'runtime_files':len(all_files),'all_tests_have_structural_bodies':all(t.get('body_sha256') for t in tests),'mapping_basis':dict(collections.Counter(t['mapping_basis'] for t in tests)),'scenario_counts':dict(sorted(counts.items())),'structural_overlap_groups':len(groups),'cross_file_identical_body_groups':sum(len({t['file'] for t in g})>1 for g in groups),'migration_hold_tests':sum(t['migration_hold'] for t in tests),'limitations':['Path/name mapping is triage, not manually certified per-assertion subsumption.','Same generated body with different parameters is not a duplicate scenario.','JavaScript, browser, private-data and opt-in requirements contracts are outside the 3452 count and remain protected.']}
    (a.output/'inventory-summary.json').write_text(json.dumps(summary,indent=2)+'\n')
    print(json.dumps(summary))

if __name__=='__main__':main()
